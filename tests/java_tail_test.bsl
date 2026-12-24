//*
Java 版零散的几条：库里的现在时刻、按表名映射连着关系一起读归档表、改不到的大字段、SQL 片段当条件和列、自连三次再拼文字、
树往下往上走时带着第几层、拦截器一条语句只问一次。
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
const Dept = query.table("jtl_dept").fields(.{ .id = col.int().pk(), .pid = col.int(), .name = col.text().length(40) });
const App = query.Schema(.{ User, Post, Topic, Dept }, .{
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
    // QueryTest3.testOrder1：排序里也能用
    const by_text = try db.from(Topic).order_by_desc(|t| => as_text(t.stars)).select(|t| => t.id).to_list();
    try #expect(by_text.len == 2 and by_text[0] == "1");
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

// pgsql/QueryCteTest.tree7、MySQL8Test5.testSysDeptCTE：Java 的 asTreeCTE 能把第几层当一列（setDeepColumnName）。
// 这里树的条件（with_descendants）只管挑行；要层数就自己写递归的查询：起点是 0，每走一步加一
fn trees(db: *const $S) !void {
    _ = try db.insert(Dept).values(&.{
        .{ .id = 2, .pid = 0, .name = "总部B" }, .{ .id = 21, .pid = 2, .name = "研发中心" },
        .{ .id = 22, .pid = 2, .name = "市场中心" }, .{ .id = 211, .pid = 21, .name = "abc-算法部" },
        .{ .id = 222, .pid = 22, .name = "abc-渠道部" }, .{ .id = 3, .pid = 0, .name = "别的" }
    }).execute();
    const depts = db.from(Dept);
    // 往下：从总部起
    const down = try depts.where(|d| => d.id == 2)
        .select(|d| => .{ .deep = 0 as i64, .id = d.id, .pid = d.pid, .name = d.name })
        .recursive("jtl_down");
    try down.step(db.a, down.join(depts, |x, d| => d.pid == x.id)
        .select(|x, d| => .{ .deep = x.deep + 1, .id = d.id, .pid = d.pid, .name = d.name }));
    const below = try db.query(down.order_by(|x| => x.id).select(|x| => .{ .id = x.id, .deep = x.deep })).to_list();
    try #expect(below.len == 5 and below[0].id == 2 and below[0].deep == 0);
    try #expect(below[1].id == 21 and below[1].deep == 1 and below[4].id == 222 and below[4].deep == 2);
    // 往上：从两个叶子起，到根是第 2 层（同一个上级从两条路上各来一次）
    const names = [_][]const u8{ "abc-算法部", "abc-渠道部" };
    const up = try depts.where(|d| => d.name in names)
        .select(|d| => .{ .deep = 0 as i64, .id = d.id, .pid = d.pid, .name = d.name })
        .recursive("jtl_up");
    try up.step(db.a, up.join(depts, |x, d| => d.id == x.pid)
        .select(|x, d| => .{ .deep = x.deep + 1, .id = d.id, .pid = d.pid, .name = d.name }));
    const above = try db.query(up.order_by(|x| => x.id)
        .then_by(|x| => x.deep)
        .select(|x| => .{ .id = x.id, .deep = x.deep }))
        .to_list();
    try #expect(above.len == 6 and above[0].id == 2 and above[0].deep == 2 and above[1].id == 2);
    try #expect(above[2].id == 21 and above[2].deep == 1 and above[5].id == 222 and above[5].deep == 0);
}

// M8BankTest.testaa1：按条件改、删、数，一条语句里拦截器的条件只问一次
const Counter = struct {
    calls: usize = 0,

    pub fn name(_: *Counter) []const u8 {
        return "counter";
    }

    pub fn filter(self: *Counter, f: *query.Filter) void {
        _ = f;
        self.calls += 1;
    }
};

fn counted(D: type, conn: *D.Conn, a: mem.Allocator) !void {
    var n = Counter{};
    const db = D.session(App, a, conn, .{ .interceptors = &.{&n as query.Interceptor} });
    _ = try db.from(Topic).where(|t| => t.id == "no such").set(.{ .stars = 1 });
    try #expect(n.calls == 1);
    _ = try db.from(Topic).where(|t| => t.id == "no such").delete();
    try #expect(n.calls == 2);
    try #expect(try db.from(Topic).where(|t| => t.id == "no such").count() == 0 and n.calls == 3);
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
    try trees(&db);
    try counted(D, &conn, a);
}

test "Java 零散几条：库里的现在时刻、归档表连着关系读、不改大字段、SQL 片段、自连三次、树带着第几层" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
