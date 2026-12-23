//*
对照 Java 版放 JSON 的列：mysql8 / pgsql 的 JsonTest、Json2Test，fork 的 JsonValueConverter、MySQL / PostgreSQL 的 JSON 条件和改一部分。
它按路径取（asJSONObject().getField("code")），我们的列有类型，直接写 t.extra.code，三个库一个写法。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col};

const Extra = struct {
    code: []const u8 = "",
    success: bool = false,
    age: i32 = 0,
    level: ?i32 = null,
    tags: []const []const u8 = &.{},
};
const Person = struct { name: []const u8, zip: i32 = 0 };

const Doc = query.Entity(query.table("jj_doc").fields(.{
    .id = col.text().length(32).pk(),
    .name = col.text().length(50),
    .extra = col.json(Extra),
    .people = col.json([]const Person),
    .spare = col.json(Extra).nullable(),
}));

const App = query.Schema(.{Doc}, .{});

fn seed(db: *const $S) !void {
    try db.drop_table(Doc);
    try db.create_table(Doc);
    const docs = [_]Doc{
        .{
            .id = "1",
            .name = "one",
            .extra = .{ .code = "200", .success = true, .age = 18, .level = 1, .tags = &.{ "a", "vip" } },
            .people = &.{ .{ .name = "Jack", .zip = 310000 }, .{ .name = "Rose" } },
            .spare = null,
        },
        .{
            .id = "2",
            .name = "two",
            .extra = .{ .code = "500", .age = 30 },
            .people = &.{},
            .spare = .{ .code = "x" },
        },
    };
    try #expect(try db.insert(Doc).values(docs[0..]).execute() == 2);
}

// JsonTest.testJsonField … testJsonField6（三份）：路径上的文本、布尔、整数当条件，也能选出来；数组第几个的字段
fn paths(db: *const $S) !void {
    const docs = db.from(Doc);
    const ok = try docs.where(|t| => t.extra.code == "200" and t.extra.success == true).to_list();
    try #expect(ok.len == 1 and ok[0].extra.code == "200" and ok[0].people.len == 2);
    const flags = try docs.where(|t| => t.extra.success).select(|t| => .{ .success = t.extra.success }).to_list();
    try #expect(flags.len == 1 and flags[0].success);
    const both = try docs.order_by(|t| => t.id).select(|t| => t.extra.success).to_list();
    try #expect(both.len == 2 and both[0] and !both[1]);
    try #expect(try docs.where(|t| => !t.extra.success).count() == 1);
    try #expect((try docs.where(|t| => t.extra.age == 18).to_list()).len == 1);
    try #expect((try docs.where(|t| => t.people[0].name == "Jack").to_list()).len == 1);
}

// Json2Test.testJsonField7：选成别的形状，JSON 列照样是结构体；JsonValueConverter（读写、NULL）
fn shapes(db: *const $S) !void {
    const rows = try db.from(Doc).where(|t| => t.people[0].name == "Jack")
        .select(|t| => .{ .id = t.id, .extra = t.extra, .people = t.people, .spare = t.spare })
        .to_list();
    try #expect(rows.len == 1 and rows[0].extra.tags.len == 2 and rows[0].people[1].name == "Rose");
    try #expect(rows[0].people[0].zip == 310000 and rows[0].spare == null);
    const spare = try db.from(Doc).where(|t| => t.spare != null).select(|t| => t.spare).to_list();
    try #expect(spare.len == 1 and spare[0].!.code == "x");
}

// DialectEntrySqlTest 的 JSON 条件、MySQLJsonSqlTest.containsPath：有没有这个元素、有没有这个键
fn predicates(db: *const $S) !void {
    const docs = db.from(Doc);
    try #expect(try docs.where(|t| => t.extra.tags.any(|x| => x == "vip")).count() == 1);
    const wanted = [_][]const u8{ "b", "vip" };
    try #expect(try docs.where(|t| => t.extra.tags.any(|x| => x in wanted[0..])).count() == 1);
    try #expect(try docs.where(|t| => t.people.any(|p| => p.name == "Rose" and p.zip == 0)).count() == 1);
    try #expect(try docs.where(|t| => t.extra.level != null).count() == 1);
    try #expect(try docs.where(|t| => t.extra.level != null and t.spare?.code != null).count() == 0);
}

// MySQLJsonLiveTest、PgSQLM4LiveTest.jsonbEditRoundTrip：一条 UPDATE 换值、数组后面加、删键、合并
fn edits(db: *const $S, a: mem.Allocator) !void {
    const changes = [_]query.JsonEdit{
        query.JsonEdit.set(a, &.{"level"}, 3 as i64), query.JsonEdit.append(a, &.{"tags"}, "b"),
        query.JsonEdit.set(a, &.{"old"}, true), query.JsonEdit.remove(&.{"old"}),
        query.JsonEdit.merge(a, &.{}, .{ .success = false }),
    };
    try #expect(try db.from(Doc).where(|t| => t.id == "1").update_json(.extra, changes[0..]) == 1);
    const now = (try db.find(Doc, "1")).!.extra;
    try #expect(now.level == 3 and now.tags.len == 3 and now.tags[2] == "b" and !now.success and now.code == "200");
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    try seed(&db);
    try paths(&db);
    try shapes(&db);
    try predicates(&db);
    try edits(&db, a);
    try db.drop_table(Doc);
}

test "Java JsonTest：按路径取文本、布尔、整数，数组的元素；选成别的形状；元素、键在不在；改一部分" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
