//*
语句限时和取消（db.with_timeout、db.with_canceler）：数据库里真的停下，连接、事务照常能用。
对应 easy-query-ts 的 server-side cancellation（PostgreSQL、MySQL 的 live.test.ts）和 stops waiting when the signal is aborted（suite.ts）。
*//
import std.core.testing;
import std.core.mem;
import std.core.time;
import std.thread;
import query;
import query.{col};
import sql;

const LmItem = query.Entity(query.table("lm_items").fields(.{ .id = col.bigint().pk(), .name = col.text() }));

fn stop_soon(c: *sql.Canceler) void {
    thread.sleep(time.Duration.from_ms(200));
    c.cancel();
}

// 跑到 e 为止：别的结果都不对
fn expect_stopped(r: $T, want: anyerror) !void {
    if (r) |_| try #expect(false) else |e| try #expect(e == want);
}

fn limits_case(D: type) !void {
    const slow: []const u8 = switch (D.kind) {
        .sqlite => "with recursive n(i) as (select 1 union all select i + 1 from n) select count(*) from n",
        .postgres => "select length(pg_sleep(20)::text)",
        .mysql => "select sleep(20)",
    };
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, arena.allocator(), &conn, .{});
    db.drop_table(LmItem) catch {};
    try db.create_table(LmItem);
    _ = try db.insert(LmItem).values(&.{ .{ .id = 1, .name = "a" }, .{ .id = 2, .name = "b" } }).execute();

    const started = time.Instant.now();
    const quick = db.with_timeout(200);
    try expect_stopped(quick.sql_query(slow, .{}, ?i64), error.timed_out);
    const patient = db.with_timeout(60000);
    try #expect(try patient.from(LmItem).count() == 2); // 没到点的不影响

    // 在事务里被别的线程停下：事务照常回滚，连接接着用
    var stop = sql.Canceler{};
    const watched = db.with_canceler(&stop);
    try #expect((try watched.from(LmItem).to_list()).len == 2);
    try stopped_in_tx(watched, &stop, slow);
    try #expect(started.elapsed().ms() < 10000 and try db.from(LmItem).count() == 2);

    // 已经取消了：查、写、流都不发
    try expect_stopped(watched.from(LmItem).to_list(), error.canceled);
    try expect_stopped(watched.from(LmItem).stream(), error.canceled);
    try expect_stopped(watched.insert(LmItem).value(.{ .id = 3, .name = "c" }).execute(), error.canceled);
    try #expect(try db.from(LmItem).count() == 2);
}

fn stopped_in_tx(db: $S, stop: *sql.Canceler, slow: []const u8) !void {
    var tx = try db.begin(.{});
    defer tx.rollback();
    _ = try tx.session.from(LmItem).where(|i| => i.id == 1).delete();
    var t = try thread.spawn(testing.allocator(), .{}, stop_soon, .{stop});
    defer t.join();
    try expect_stopped(tx.session.sql_query(slow, .{}, ?i64), error.canceled);
}

test "语句限时、取消：数据库里停下，报 timed_out / canceled，事务能回滚、连接照常能用" for d in dbs {
    switch (d) {
        .sqlite => try limits_case(Sqlite),
        .postgres => try limits_case(Postgres),
        .mysql => try limits_case(Mysql),
    }
}
