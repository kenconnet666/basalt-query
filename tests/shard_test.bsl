//*
分表（query.by_mod / by_month，query/sql/shard.bsl）：建表、插入按行分、查询按条件裁剪、按条件改删一张张跑，在三个真库上各跑一遍。
对应 easy-query-ts 的 suite.ts：table sharding。
*//
import std.core.testing;
import std.core.mem;
import std.core.time.{Date, DateTime};
import query;
import query.{col};

const ShardLog = query.Entity(query.table("t_shard_log")
    .sharding(query.by_mod("user_id", 3))
    .indexes(&.{.{ .name = "ix_shard_msg", .columns = &.{"msg"} }})
    .fields(.{
        .id = col.bigint().pk(),
        .user_id = col.bigint(),
        .msg = col.text().length(50),
    }));

fn mid_march() Date {
    return .{ .year = 2026, .month = 3, .day = 15 };
}

const ShardOrder = query.Entity(query.table("t_shard_order")
    .sharding(query.by_month("at", .{ .year = 2026, .month = 1, .day = 1 }).until(mid_march))
    .fields(.{
        .id = col.bigint().pk(),
        .at = col.datetime(),
        .amount = col.bigint(),
    }));

// 两个用例并行跑，各用各的表
const ModApp = query.Schema(.{ShardLog}, .{});

const ShardNote = query.Entity(query.table("t_shard_note").sharding(query.by_mod("user_id", 2)).fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .msg = col.text(),
}));

const MonthApp = query.Schema(.{ ShardNote, ShardOrder }, .{
    .ShardNote = .{ .orders = query.many(ShardOrder, .{ .to = .id }) },
});

fn day(month: u8, d: u8) DateTime {
    return .{ .year = 2026, .month = month, .day = d, .hour = 8, .minute = 0, .second = 0 };
}

fn midnight(month: u8, d: u8) DateTime {
    return .{ .year = 2026, .month = month, .day = d, .hour = 0, .minute = 0, .second = 0 };
}

fn mod_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(ModApp, arena.allocator(), &conn, .{});
    try db.drop_tables();
    try db.create_tables(.{});
    try #expect((try db.plan_sync(.{})).statements.len == 0); // 三张表都在
    var rows: [6]ShardLog = undefined;
    for *r, i in &rows, [1..) {
        r.* = .{ .id = i as i64, .user_id = i as i64, .msg = if (i % 2 == 0) "even" else "odd" };
    }
    try #expect(try db.insert(ShardLog).values(&rows).execute() == 6);
    try #expect((try db.sql_query("select count(*) from t_shard_log_0", .{}, i64))[0] == 2); // 3、6
    // 等于：只查一张；IN：两张
    const one = db.from(ShardLog).where(|l| => l.user_id == 4);
    const one_sql = (try one.to_sql()).sql;
    try #expect(one_sql.contains("t_shard_log_1") and !one_sql.contains("UNION"));
    try #expect((try one.first_or_error()).id == 4);
    const ids = [_]i64{ 1, 2 };
    const two = db.from(ShardLog).where(|l| => l.user_id in ids[0..]).order_by(|l| => l.id);
    try #expect((try two.to_sql()).sql.count("UNION ALL") == 1);
    try #expect((try two.to_list()).len == 2);
    // 没有条件：全部表，排序、计数、分页、分组都在库里
    try #expect(try db.from(ShardLog).count() == 6);
    const page = try db.from(ShardLog).order_by_desc(|l| => l.id).page(2, 4);
    try #expect(page.total == 6 and page.rows.len == 2 and page.rows[0].id == 2 and page.rows[1].id == 1);
    const groups = try db.from(ShardLog)
        .group_by(|l| => l.msg)
        .order_by(|g| => g.key)
        .select(|g| => .{ .msg = g.key, .n = g.count() })
        .to_list();
    try #expect(groups.len == 2 and groups[0].msg == "even" and groups[0].n == 3);
    // 按主键（不是分片键）：全部表里找；按行改、删从行里取分片键
    var row = try db.find_or_error(ShardLog, 5);
    row.msg = "five";
    try #expect(try db.update(ShardLog).entity(row).execute() == 1);
    for *r in &rows { r.msg = "all"; }
    try #expect(try db.update(ShardLog).entities(&rows).execute() == 6);
    try #expect(try db.from(ShardLog).where(|l| => l.msg == "all").count() == 6);
    try #expect(try db.delete(ShardLog).entity(rows[0]).execute() == 1);
    try #expect(try db.insert(ShardLog).values(&rows).on_conflict(.{}).execute() >= 1
        and try db.from(ShardLog).count() == 6);
    // 点名一张
    try #expect(try db.from(ShardLog).as_table("t_shard_log_2").count() == 2);
    // 事务里锁一行
    var tx = try db.begin(.{});
    defer tx.rollback();
    try #expect(try tx.lock(ShardLog, 5) and !try tx.lock(ShardLog, 50));
    tx.rollback();
    // 条件里再读同一个实体：读的是全部的表
    try #expect(try db.from(ShardLog)
        .where(|l| => l.user_id == 1 and db.from(ShardLog).any(|x| => x.id == 6))
        .set(.{ .msg = "saw six" }) == 1);
    try db.drop_tables();
}

fn month_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(MonthApp, arena.allocator(), &conn, .{});
    try db.drop_tables();
    try db.create_tables(.{});
    try #expect((try db.plan_sync(.{})).statements.len == 0);
    _ = try db.insert(ShardOrder).values(&.{
        .{ .id = 1, .at = day(1, 10), .amount = 10 },
        .{ .id = 2, .at = day(2, 3), .amount = 20 },
        .{ .id = 3, .at = day(2, 20), .amount = 30 },
        .{ .id = 4, .at = day(3, 5), .amount = 40 },
    }).execute();
    const from = midnight(2, 1);
    const to = midnight(3, 1);
    const feb = db.from(ShardOrder).where(|o| => o.at >= from and o.at < to);
    const feb_sql = (try feb.to_sql()).sql;
    try #expect(feb_sql.contains("t_shard_order_202602") and !feb_sql.contains("UNION")); // 不含 3 月 1 日 0 点：不看三月的表
    try #expect((try feb.select(|o| => o.amount).sum()).! == 50);
    const mid = day(2, 15);
    const later = db.from(ShardOrder).where(|o| => o.at >= mid).order_by(|o| => o.id);
    try #expect((try later.to_sql()).sql.count("UNION ALL") == 1 and (try later.to_list()).len == 2);
    // 分片键落在没有表的月份：查不到，不报错；插进去报错
    const july = day(7, 1);
    try #expect(try db.from(ShardOrder).where(|o| => o.at == july).count() == 0);
    if (db.insert(ShardOrder).value(.{ .id = 9, .at = july, .amount = 1 }).execute()) |_| try #expect(false)
    else |e| try #expect(e == error.no_shard_table);
    // 按条件改、删：只碰裁剪出的表，行数合计
    try #expect(try db.from(ShardOrder)
        .where(|o| => o.at >= from)
        .select(|o| => .{ .amount = o.amount + 1 })
        .update() == 3);
    try #expect((try db.from(ShardOrder).select(|o| => o.amount).sum()).! == 103);
    try #expect(try db.from(ShardOrder).where(|o| => o.amount > 20).delete() == 3);
    try #expect(try db.from(ShardOrder).count() == 1);
    // 连接、关系：另一边也分了表
    _ = try db.insert(ShardNote).value(.{ .id = 1, .user_id = 7, .msg = "a" }).execute();
    const joined = try db.from(ShardNote)
        .select(|l| => .{ .msg = l.msg, .n = l.orders.count(), .ids = l.orders.select(|o| => o.id) })
        .to_list();
    try #expect(joined.len == 1 and joined[0].n == 1 and joined[0].ids.items.len == 1 and joined[0].ids.items[0] == 1);
    try db.drop_tables();
}

test "按取模分表：插入按行分、等于和 IN 只查那几张、全部表的排序分页分组在库里、按行改删、锁行" for d in dbs {
    switch (d) {
        .sqlite => try mod_case(Sqlite),
        .postgres => try mod_case(Postgres),
        .mysql => try mod_case(Mysql),
    }
}

test "按月分表：范围裁剪、没有表的月份、按条件改删合计行数、两边都分了表的关系" for d in dbs {
    switch (d) {
        .sqlite => try month_case(Sqlite),
        .postgres => try month_case(Postgres),
        .mysql => try month_case(Mysql),
    }
}
