//*
对照 Java 版 LogicDeleteTest：标记列（bool）和删除时间（空的是没删，连同谁删的一起写），读、改、删都只看没删的，with_deleted / hard 绕过去。
LogicDelTopic、LogicDelTopicCustom 各 100 行。
*//
import std.core.testing;
import std.core.mem;
import std.core.fmt;
import std.core.time.{DateTime};
import query;
import query.{col};

const Topic = query.Entity(query.table("jl_topic").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.text().length(50),
    .deleted = col.boolean().soft_delete()
}));
// 删的时间和谁删的
const Timed = query.Entity(query.table("jl_topic_custom").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .topic_id = col.text().length(32),
    .deleted_at = col.datetime().nullable().soft_delete(),
    .deleted_user = col.text().length(32).nullable()
}));
const Site = query.Schema(.{ Topic, Timed }, .{
    .Topic = .{ .timed = query.many(Timed, .{ .to = .topic_id }) }
});

const ByWhom = struct {
    who: []const u8,

    pub fn name(_: *ByWhom) []const u8 {
        return "who";
    }

    pub fn delete_as(self: *ByWhom, set: *query.Values) void {
        if (set.has("deleted_at")) set.set("deleted_user", .{ .text = self.who });
    }
};

fn seed(db: *const $S, a: mem.Allocator) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    var topics: [100]Topic = undefined;
    var timed: [100]Timed = undefined;
    for i in [0..100) {
        const id = fmt.alloc_print(a, $"{i}");
        topics[i] = .{ .id, .stars = i as i32 + 100, .title = fmt.alloc_print(a, $"标题{i}"), .deleted = false };
        timed[i] = .{
            .id,
            .stars = i as i32,
            .topic_id = fmt.alloc_print(a, $"{i / 10}"),
            .deleted_at = null,
            .deleted_user = null
        };
    }
    try #expect(try db.insert(Topic).values(&topics).execute() == 100
        and try db.insert(Timed).values(&timed).execute() == 100);
}

// Test1 … Test6
fn by_flag(db: *const $S) !void {
    const q = try db.from(Topic).to_sql();
    try #expect(q.sql.contains("WHERE") and try db.from(Topic).count() == 100);
    try #expect(!(try db.from(Topic).with_deleted().to_sql()).sql.contains("WHERE"));
    try #expect(try db.from(Topic).where(|t| => t.id == "111").delete() == 0);
    try #expect(try db.from(Topic).where(|t| => t.id == "1").delete() == 1);
    try #expect(try db.from(Topic).where(|t| => t.id == "1").delete() == 0); // 已经删了
    try #expect(try db.from(Topic).count() == 99 and try db.from(Topic).with_deleted().count() == 100);
    try #expect((try db.find(Topic, "1")) == null);
    const gone = (try db.from(Topic).with_deleted().where(|t| => t.id == "1").first()).!;
    try #expect(gone.deleted and gone.title == "标题1");
    // 改：删了的改不到，with_deleted 才改得到
    try #expect(try db.from(Topic).where(|t| => t.id == "1").set(.{ .title = "x" }) == 0);
    try #expect(try db.from(Topic).with_deleted().where(|t| => t.id == "1").set(.{ .title = "x" }) == 1);
    try #expect(try db.from(Topic).where(|t| => t.id == "111xx").hard_delete() == 0);
    try #expect(try db.from(Topic).where(|t| => t.id == "1").hard_delete() == 1
        and try db.from(Topic).with_deleted().count() == 99);
}

// Test7 … Test10：没删是空的；删了记下时间和谁
fn by_time(db: *const $S) !void {
    const q = try db.from(Timed).where(|t| => t.id == "1").to_sql();
    try #expect(q.sql.contains("IS NULL") and !(try db.from(Timed).with_deleted().to_sql()).sql.contains("IS NULL"));
    try #expect(try db.from(Timed).count() == 100);
    var one = (try db.from(Timed).where(|t| => t.id == "1").first()).!;
    one.stars += 1;
    try #expect(try db.update(Timed).entity(one).execute() == 1);
    try #expect(try db.delete(Timed).entity(one).execute() == 1 and (try db.find(Timed, "1")) == null);
    const gone = (try db.from(Timed).with_deleted().where(|t| => t.id == "1").first()).!;
    try #expect(gone.deleted_user.! == "easy-query" and gone.stars == 2);
    try #expect(#abs(gone.deleted_at.!.to_unix() - DateTime.now_utc().to_unix()) < 60);
    one.id = "11xx";
    try #expect(try db.delete(Timed).entity(one).execute() == 0);
    // 按条件删也一样；关系上、数数、判断都不算删了的
    try #expect(try db.from(Timed).where(|t| => t.stars >= 20 and t.stars < 30).delete() == 10);
    try #expect(try db.from(Topic).where(|t| => t.timed.any(|x| => true)).count() == 9);
    const counts = try db.from(Topic)
        .where(|t| => t.id == "0" or t.id == "2" or t.id == "3")
        .order_by(|t| => t.id)
        .select(|t| => .{ .id = t.id, .n = t.timed.count() })
        .to_list();
    try #expect(counts.len == 3 and counts[0].n == 9 and counts[1].n == 0 and counts[2].n == 10);
    // 找回来：把时间写空
    try #expect(try db.from(Timed)
        .with_deleted()
        .where(|t| => t.id == "1")
        .set(.{ .deleted_at = null as ?DateTime, .deleted_user = null as ?[]const u8 }) == 1);
    try #expect(try db.from(Timed).count() == 90);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    var who = ByWhom{ .who = "easy-query" };
    const db = D.session(Site, a, &conn, .{ .interceptors = &.{&who as query.Interceptor} });
    try seed(&db, a);
    try by_time(&db);
    try by_flag(&db);
}

test "Java LogicDeleteTest：标记列、删除时间和谁删的；读改删只看没删的，关系上也是；真删、找回来" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
