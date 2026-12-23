//*
对照 Java 版 search/EasySearchBaseOpTests、EasySearchBaseOpExtraTests、EasySearchBaseCommonTests：100 个用户（user_100 … user_199，建的日子从五天前起十个一天，
五个里一个有删除时间），同样的参数，比条数。参数的约定见 docs/design.md 的“列表页的请求”。
*//
import std.core.testing;
import std.core.mem;
import std.core.fmt;
import std.core.time.{DateTime};
import query;
import query.{col};

const Person = query.Entity(query.table("jq_user").fields(.{
    .user_id = col.text().length(32).pk(),
    .user_name = col.text().length(50),
    .create_time = col.datetime(),
    .delete_time = col.datetime().nullable()
}));
const Extra = query.Entity(query.table("jq_user_ext")
    .fields(.{ .user_id = col.text().length(32).pk(), .mobile = col.text().length(32) }));
const Site = query.Schema(.{ Person, Extra }, .{});

const today = DateTime{ .year = 2025, .month = 6, .day = 15, .hour = 10, .minute = 0, .second = 0 };

fn days(n: i64) DateTime {
    return DateTime.from_unix(today.to_unix() + n * 86400);
}

fn seed(db: *const $S, a: mem.Allocator) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    var people: [100]Person = undefined;
    var extras: [100]Extra = undefined;
    for i in [0..100) {
        const id = fmt.alloc_print(a, $"{100 + i}");
        const at = i as i64 / 10;
        people[i] = .{
            .user_id = id,
            .user_name = fmt.alloc_print(a, $"user_{id}"),
            .create_time = days(at - 5),
            .delete_time = if (i % 5 == 0) days(at - 2) else null
        };
        extras[i] = .{ .user_id = id, .mobile = fmt.alloc_print(a, $"mobile_{i}") };
    }
    try #expect(try db.insert(Person).values(&people).execute() == 100);
    try #expect(try db.insert(Extra).values(&extras).execute() == 100);
}

const Pair = [2][]const u8;

fn found(db: *const $S, a: mem.Allocator, pairs: []const Pair) !u64 {
    return (try db.from(Person).table(try query.parse_search_request(a, pairs, .{}))).total;
}

fn one(db: *const $S, a: mem.Allocator, field: []const u8, op: []const u8, value: []const u8) !u64 {
    return found(db, a, &.{ .{ field, value }, .{ fmt.alloc_print(a, $"{field}-op"), op } });
}

fn between(db: *const $S, a: mem.Allocator, op: []const u8, lo: i64, hi: i64) !u64 {
    return found(db, a, &.{
        .{ "create_time-1", try days(lo).to_text(a, "yyyy-MM-dd HH:mm:ss") },
        .{ "create_time-2", try days(hi).to_text(a, "yyyy-MM-dd HH:mm:ss") },
        .{ "create_time-op", op }
    });
}

fn operators(db: *const $S, a: mem.Allocator) !void {
    const Case = struct { field: []const u8, op: []const u8, value: []const u8, want: u64 };
    const cases = [_]Case{
        .{ .field = "user_id", .op = "eq", .value = "100", .want = 1 },
        .{ .field = "user_id", .op = "ne", .value = "100", .want = 99 },
        .{ .field = "user_id", .op = "lt", .value = "105", .want = 5 },
        .{ .field = "user_id", .op = "le", .value = "105", .want = 6 },
        .{ .field = "user_id", .op = "gt", .value = "195", .want = 4 },
        .{ .field = "user_id", .op = "ge", .value = "195", .want = 5 },
        .{ .field = "user_id", .op = "lt", .value = "100", .want = 0 },
        .{ .field = "user_id", .op = "lt", .value = "199", .want = 99 },
        .{ .field = "user_id", .op = "gt", .value = "300", .want = 0 },
        .{ .field = "user_id", .op = "eq", .value = "999", .want = 0 },
        .{ .field = "user_id", .op = "ge", .value = "100", .want = 100 },
        .{ .field = "user_name", .op = "lml", .value = "user_10", .want = 10 },
        .{ .field = "user_name", .op = "nlml", .value = "user_10", .want = 90 },
        .{ .field = "user_name", .op = "lmr", .value = "1", .want = 10 },
        .{ .field = "user_name", .op = "nlmr", .value = "00", .want = 99 },
        .{ .field = "user_name", .op = "lk", .value = "0", .want = 19 },
        .{ .field = "user_name", .op = "nl", .value = "0", .want = 81 },
        .{ .field = "user_name", .op = "lk", .value = "", .want = 100 },
        .{ .field = "delete_time", .op = "inn", .value = "false", .want = 80 },
        .{ .field = "delete_time", .op = "inn", .value = "true", .want = 20 }
    };
    for c in cases { try #expect(try one(db, a, c.field, c.op, c.value) == c.want); }
    for op in ([_][]const u8{ "in", "ni" }) {
        const n = try found(db, a, &.{
            .{ "user_id", "101" },
            .{ "user_id", "102" },
            .{ "user_id", "103" },
            .{ "user_id-op", op }
        });
        try #expect(n == (if (op == "in") 3 else 97));
    }
    const Range = struct { op: []const u8, want: u64 };
    const ranges = [_]Range{
        .{ .op = "rc", .want = 20 },
        .{ .op = "ro", .want = 10 },
        .{ .op = "roc", .want = 20 },
        .{ .op = "rco", .want = 10 },
        .{ .op = "nrc", .want = 80 },
        .{ .op = "nro", .want = 90 },
        .{ .op = "nroc", .want = 80 },
        .{ .op = "nrco", .want = 90 }
    };
    for r in ranges { try #expect(try between(db, a, r.op, -6, -4) == r.want); }
    try #expect(try between(db, a, "roc", -5, -5) == 0);
}

// 几个条件一起、连了表的、默认的排序、写错的
fn together(db: *const $S, a: mem.Allocator) !void {
    try #expect(try found(db, a, &.{
        .{ "user_id", "195" }, .{ "user_id-op", "ge" }, .{ "user_name", "5" }, .{ "user_name-op", "lmr" }
    }) == 1);
    try #expect(try found(db, a, &.{
        .{ "user_id-1", "105" },
        .{ "user_id-2", "195" },
        .{ "user_id-op", "ro" },
        .{ "delete_time", "false" },
        .{ "delete_time-op", "inn" }
    }) == 72);
    try #expect(try found(db, a, &.{
        .{ "delete_time", "true" },
        .{ "delete_time-op", "inn" },
        .{ "user_name", "user_150" }
    }) == 1);
    const joined = db.from(Person).join(db.from(Extra), |p, x| => p.user_id == x.user_id)
        .select(|p, x| => .{
            .user_id = p.user_id,
            .user_name = p.user_name,
            .create_time = p.create_time,
            .delete_time = p.delete_time,
            .mobile = x.mobile
        });
    try #expect((try joined.table(try query.parse_search_request(
        a,
        &.{ .{ "user_id", "100" }, .{ "mobile", "mobile_0" } },
        .{}
    ))).total == 1);
    const picked = try joined.table(try query.parse_search_request(
        a,
        &.{
            .{ "user_id", "105" },
            .{ "user_id", "101" },
            .{ "user_id", "103" },
            .{ "user_id-1", "120" },
            .{ "user_id-2", "121" },
            .{ "user_id-op", "in" },
            .{ "user_name", "user_" },
            .{ "user_name-op", "lk" },
            .{ "delete_time", "false" },
            .{ "delete_time-op", "inn" },
            .{ "mobile", "mobile_" }, .{ "mobile-op", "lml" }, .{ "sort", "user_id:asc" }
        },
        .{}
    ));
    try #expect(picked.total == 3 and picked.rows[0].user_id == "101" and picked.rows[2].user_id == "121"); // 105、120 有删除时间
    const nine = try joined.table(try query.parse_search_request(
        a, &.{ .{ "mobile", "mobile_9" }, .{ "mobile-op", "lml" }, .{ "sort", "create_time:asc" } }, .{}
    ));
    try #expect(nine.total == 11 and nine.rows[0].create_time < nine.rows[1].create_time);
    // 什么都没给；没给 sort 时用默认的
    try #expect((try joined.table(try query.parse_search_request(a, &.{}, .{}))).total == 100);
    const newest = try joined.table(try query.parse_search_request(
        a,
        &.{ .{ "delete_time", "true" }, .{ "delete_time-op", "inn" } },
        .{ .default_sort = &.{ "create_time:desc", "user_id" } }
    ));
    try #expect(newest.total == 20 and newest.rows[0].user_id == "190" and newest.rows[1].user_id == "195");
    if (one(db, a, "user_id", "invalid_op", "100")) |_| try #expect(false) else |_| {}
    if (one(db, a, "create_time", "gt", "{}")) |_| try #expect(false) else |_| {}
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(Site, a, &conn, .{});
    try seed(&db, a);
    try operators(&db, a);
    try together(&db, a);
}

test "Java EasySearch：每种比法、区间的开和闭、几个条件一起、连了表的、排序、写错的报错" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
