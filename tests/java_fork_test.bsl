//*
对照 Java 版 fork/live 里几份（NullSafe、Window、TableNameMapping）、SQLiteTest.testDDL2、M8Test1、QueryTest8、UpdateTest2.update1：
空值也算相等的比较、累计和、归档表连同关系一起换、两个主键和没有主键的表、查询套查询再连、按子查询的最大值改。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col, win};

const User = query.Entity(query.table("jf_user").fields(.{
    .id = col.text().length(32).pk(), .name = col.text().length(100).nullable(),
}));
const Post = query.Entity(query.table("jf_post").fields(.{
    .id = col.text().length(32).pk(),
    .user_id = col.text().length(32),
    .title = col.text().length(200),
    .amount = col.bigint(),
}));
const Pair = query.Entity(query.table("jf_pair").fields(.{
    .id1 = col.text().length(32).pk(), .id2 = col.text().length(32).pk(), .note = col.text().length(32),
}));
const Loose = query.Entity(query.table("jf_loose").fields(.{ .a = col.text().length(32), .b = col.int() }));

const App = query.Schema(.{ User, Post, Pair, Loose }, .{
    .User = .{ .posts = query.many(Post, .{ .to = .user_id }) },
    .Post = .{ .user = query.one(User, .{ .from = .user_id }) },
});

fn seed(db: *const $S) !void {
    _ = try db.insert(User).values(&.{
        .{ .id = "u1", .name = "a" }, .{ .id = "u2", .name = null }, .{ .id = "u3", .name = "" },
    }).execute();
    _ = try db.insert(Post).values(&.{
        .{ .id = "p1", .user_id = "u1", .title = "t1", .amount = 10 },
        .{ .id = "p2", .user_id = "u1", .title = "t2", .amount = 20 },
        .{ .id = "p3", .user_id = "u1", .title = "t3", .amount = 30 },
        .{ .id = "p4", .user_id = "u2", .title = "t4", .amount = 5 },
    }).execute();
}

// NullSafeLiveTest.nullMatchesNullAndEmptyBecomesNull
fn null_safe(db: *const $S) !void {
    const users = db.from(User);
    const none = try users.where(|u| => u.name == null).select(|u| => u.id).to_list();
    try #expect(none.len == 1 and none[0] == "u2");
    const empty = try users.where(|u| => (u.name ?? "") == "").order_by(|u| => u.id).select(|u| => u.id).to_list();
    try #expect(empty.len == 2 and empty[0] == "u2" and empty[1] == "u3");
}

// WindowLiveTest.runningTotalRowNumberAndNtile
fn windows(db: *const $S) !void {
    const rows = try db.from(Post).order_by(|p| => p.id).select(|p| => .{
        .id = p.id,
        .total = win.sum(
            p.amount, win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .current_row)
        ),
        .rn = win.row_number(win.over().order_by_desc(p.amount)),
        .tile = win.ntile(2, win.over().order_by(p.amount)),
    }).to_list();
    const totals = [_]i64{ 10, 30, 60, 5 };
    const numbers = [_]i64{ 3, 2, 1, 4 };
    const tiles = [_]i64{ 1, 2, 2, 1 };
    try #expect(rows.len == 4);
    for r, i in rows, [0..) { try #expect(r.total == totals[i] and r.rn == numbers[i] and r.tile == tiles[i]); }
}

// QueryTest8.test1：只取几行的查询连别的表，选成一行，再连
fn chained(db: *const $S) !void {
    const top = db.from(Post)
        .order_by_desc(|p| => p.amount)
        .take(3)
        .select(|p| => .{ .id = p.id, .user_id = p.user_id });
    const named = top.join(db.from(User), |p, u| => p.user_id == u.id)
        .select(|p, u| => .{ .id = p.id, .owner = u.id, .name = u.name });
    const rows = try named.join(db.from(Post), |x, q| => x.id == q.id).order_by(|x, q| => q.id)
        .select(|x, q| => .{ .title = q.title, .name = x.name })
        .to_list();
    try #expect(rows.len == 3 and rows[0].title == "t1" and rows[2].title == "t3" and rows[2].name.! == "a");
}

// UpdateTest2.update1、M8Test1.testQuery：条件里是同一张表的子查询；整行再带别的表的一列
fn mixed(db: *const $S) !void {
    const posts = db.from(Post);
    const newest = posts.order_by_desc(|p| => p.id).take(1).select(|p| => p.id);
    try #expect(try posts.where(|p| => p.id in newest).set(.{ .title = "最后" }) == 1);
    try #expect((try db.find(Post, "p4")).!.title == "最后");
    const rows = try posts.order_by(|p| => p.id).select(|p| => .{ .post = p, .owner = p.user.name }).to_list();
    try #expect(rows.len == 4 and rows[1].post.amount == 20 and rows[1].owner.! == "a" and rows[3].owner == null);
}

// SQLiteTest.testDDL2、M8Test1.testNoKeyCodeFirst：建、删、再建；两个主键的按两个值找
fn keys(db: *const $S) !void {
    for _ in [0..2) {
        try db.drop_table(Pair);
        try db.drop_table(Loose);
        try db.create_table(Pair);
        try db.create_table(Loose);
    }
    _ = try db.insert(Pair).values(&.{
        .{ .id1 = "1", .id2 = "1", .note = "x" }, .{ .id1 = "1", .id2 = "2", .note = "y" },
    }).execute();
    try #expect((try db.find(Pair, .{ .id1 = "1", .id2 = "2" })).!.note == "y");
    _ = try db.insert(Loose).values(&.{ .{ .a = "同", .b = 1 }, .{ .a = "同", .b = 1 } }).execute();
    try #expect(try db.from(Loose).count() == 2 and try db.from(Loose).distinct_rows().count() == 1);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    for E in .{ User, Post } {
        try db.drop_table(E);
        try db.create_table(E);
    }
    try seed(&db);
    try null_safe(&db);
    try windows(&db);
    try chained(&db);
    try mixed(&db);
    try keys(&db);
}

test "Java fork/live、SQLiteTest、M8Test1 几条：空值相等、累计和、查询套查询再连、按子查询改、两个主键和没有主键的表" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
