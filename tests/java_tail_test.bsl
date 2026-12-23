//*
Java 版零散的几条：库里的现在时刻、按表名映射连着关系一起读归档表、改不到的大字段、SQL 片段当条件和列、自连三次再拼文字。
*//
import std.core.testing;
import std.core.mem;
import std.core.time.{DateTime};
import query;
import query.dates;
import query.{col};

const long_ago = DateTime{ .year = 2020, .month = 1, .day = 1, .hour = 0, .minute = 0, .second = 0 };

const User = query.table("jtl_user").fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(40) });
const Post = query.table("jtl_post").fields(.{
    .id = col.text().length(32).pk(),
    .user_id = col.text().length(32),
    .title = col.text().length(100),
});
const Topic = query.table("jtl_topic").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.text().length(200).insert_only(), // 大字段：整行改的时候不写，要改就点名改
    .created_at = col.datetime(),
});
const App = query.Schema(.{ User, Post, Topic }, .{
    .User = .{ .posts = query.many(Post, .{ .to = .user_id }) },
});

// DateTimeFunctionsTest.testConstant：库的钟；条件、select、按条件改里都能写
fn clock(db: *const $S) !void {
    _ = try db.insert(Topic).values(&.{
        .{ .id = "1", .stars = 1, .title = "1", .created_at = long_ago },
        .{ .id = "2", .stars = 2, .title = "2", .created_at = long_ago }
    }).execute();
    const got = (try db.from(Topic)
        .where(|t| => t.id == "1")
        .select(|t| => .{ .at = dates.now(), .old = t.created_at < dates.now() })
        .first()).!;
    const off = got.at.to_unix() - dates.now().to_unix();
    try #expect(off > -120 and off < 120 and got.old);
    try #expect(try db.from(Topic)
        .where(|t| => t.id == "2")
        .select(|t| => .{ .created_at = dates.now() })
        .update() == 1);
    const late = try db.from(Topic).where(|t| => t.created_at > long_ago and t.created_at <= dates.now()).to_list();
    try #expect(late.len == 1 and late[0].id == "2");
}

// UpdateTest.updateTest29：整行改不写大字段
fn large(db: *const $S) !void {
    try #expect(try db.update(Topic)
        .entity(.{ .id = "1", .stars = 5, .title = "xx", .created_at = long_ago })
        .execute() == 1);
    const t = try db.find_or_error(Topic, "1");
    try #expect(t.stars == 5 and t.title == "1");
}

// TableNameMappingLiveTest：换了表名的会话，条件里的关系、跟着读的关系都读归档表
fn archive(db: *const $S) !void {
    const old = db.with_table(User, .{ .name = "jtl_user_old" }).with_table(Post, .{ .name = "jtl_post_old" });
    try old.drop_table(User);
    try old.drop_table(Post);
    try old.create_table(User);
    try old.create_table(Post);
    _ = try db.insert(User).value(.{ .id = "hot1", .name = "hot" }).execute();
    _ = try db.insert(Post).value(.{ .id = "hp1", .user_id = "hot1", .title = "hot post" }).execute();
    _ = try old.insert(User).values(&.{ .{ .id = "old1", .name = "a" }, .{ .id = "old2", .name = "b" } }).execute();
    _ = try old.insert(Post).values(&.{
        .{ .id = "op1", .user_id = "old1", .title = "old one" }, .{ .id = "op2", .user_id = "old1", .title = "old two" }
    }).execute();
    const rows = try old.from(User).where(|u| => u.posts.any(|p| => p.title.starts_with("old")))
        .select(|u| => .{ .id = u.id, .posts = u.posts.order_by(|p| => p.id).select(|p| => p.id) })
        .to_list();
    try #expect(rows.len == 1
        and rows[0].id == "old1"
        and rows[0].posts.items.len == 2
        and rows[0].posts.items[1] == "op2");
    const now = try db.from(User).select(|u| => .{ .id = u.id, .posts = u.posts }).to_list();
    try #expect(now.len == 1
        and now[0].id == "hot1"
        and now[0].posts.items.len == 1
        and now[0].posts.items[0].id == "hp1");
    try old.drop_table(User);
    try old.drop_table(Post);
}

@query.SqlFn(.{ .sql = "($1 = $2)" })
fn same_text(a: []const u8, b: []const u8) bool {
    return a == b;
}

@query.SqlFn(.{ .sql = "CAST($1 AS CHAR(10))", .sqlite = "CAST($1 AS TEXT)", .postgres = "CAST($1 AS TEXT)" })
fn as_text(n: i32) []const u8 {
    _ = n;
    #panic("only in a query");
}

// QueryNativeSQLTest.testNativeSQL1：Java 的 sqlSegment，这里是挂了 SQL 的函数：当条件、当列、换个名字
fn segments(db: *const $S) !void {
    const hit = try db.from(Topic).where(|t| => same_text(t.title, "2")).to_list();
    try #expect(hit.len == 1 and hit[0].id == "2");
    const stars = try db.from(Topic).order_by(|t| => t.id).select(|t| => .{ .title = as_text(t.stars) }).to_list();
    try #expect(stars.len == 2 and stars[0].title == "5" and stars[1].title == "2");
}

// UpdateTest.aaaa：自己连自己三次，拼出一列
fn joined(db: *const $S) !void {
    const all = db.from(Topic);
    const rows = try all.left_join(all, |a, _| => a.stars > 0)
        .where(|a, x| => a.id == x.id)
        .left_join(all, |a, _, c| => a.id == c.id)
        .left_join(all, |a, _, _, d| => a.id == d.id and d.stars == 5)
        .where(|_, x, _, _| => x.stars >= 2)
        .order_by(|a, _, _, _| => a.id)
        .select(|a, _, _, d| => .{ .id = a.id, .source = $"1{d.title ?? "-"}1" })
        .to_list();
    try #expect(rows.len == 2 and rows[0].source == "111" and rows[1].source == "1-1");
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    try db.drop_tables();
    try db.create_tables(.{});
    try clock(&db);
    try large(&db);
    try archive(&db);
    try segments(&db);
    try joined(&db);
}

test "Java 零散几条：库里的现在时刻、归档表连着关系读、不改大字段、SQL 片段、自连三次" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
