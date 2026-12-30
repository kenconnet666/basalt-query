//*
可空的关系和列：关系和 null 比（没有上级的、没指派人的），if (关系) |p| … else …、if (列) |v| … else … 翻成 CASE（2026-12-30）。三个库各跑一遍。
*//
import std.core.mem;
import std.core.testing;
import query;
import query.{col};
import .db.{Mysql, Postgres, Sqlite, dbs};

const Person = query.table("nl_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .nick = col.text().nullable(),
    .boss_id = col.bigint().nullable()
});

const Task = query.table("nl_tasks").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
    .points = col.int().nullable(),
    .owner_id = col.bigint().nullable()
});

const App = query.Schema(.{ Person, Task }, .{
    .Person = .{ .boss = query.one(Person, .{ .from = .boss_id }), .tasks = query.many(Task, .{ .to = .owner_id }) },
    .Task = .{ .owner = query.one(Person, .{ .from = .owner_id }) },
});

fn nulls(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    try db.drop_tables();
    try db.create_tables();
    defer db.drop_tables() catch {};
    try db.insert(Person).values(&.{
        .{ .id = 1, .name = "ann", .nick = "安", .boss_id = null },
        .{ .id = 2, .name = "bob", .nick = null, .boss_id = 1 },
        .{ .id = 3, .name = "cy", .nick = null, .boss_id = 2 }
    }).execute();
    try db.insert(Task).values(&.{
        .{ .id = 1, .title = "a", .points = 3, .owner_id = 3 },
        .{ .id = 2, .title = "b", .points = null, .owner_id = null },
        .{ .id = 3, .title = "c", .points = 8, .owner_id = 1 }
    }).execute();

    const free = try db.from(Task).where(|t| => t.owner == null).select(|t| => t.id).to_list();
    try #expect(free.eql(&.{2}));
    const taken = try db.from(Task)
        .where(|t| => t.owner != null and t.owner.boss == null)
        .select(|t| => t.id)
        .to_list();
    try #expect(taken.eql(&.{3}));

    const rows = try db.from(Task).order_by(|t| => t.id).select(|t| => .{
        .who = if (t.owner) |p| p.name else "没人",
        .over = if (t.owner.boss) |b| $"{b.name} > {t.owner.name}" else "-",
        .twice = if (t.points) |n| n * 2 else -1,
        .called = if (t.owner.nick) |n| n else "?",
    }).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].who == "cy" and rows[0].over == "bob > cy" and rows[0].twice == 6 and rows[0].called == "?");
    try #expect(rows[1].who == "没人" and rows[1].over == "-" and rows[1].twice == -1);
    try #expect(rows[2].who == "ann" and rows[2].over == "-" and rows[2].twice == 16 and rows[2].called == "安");

    // 条件、排序里也行；捕获的是外面的参数（可能没给）一样
    const least: ?i32 = 5;
    const big = try db.from(Task).where(|t| => if (t.points) |n| n > 5 else false).select(|t| => t.id).to_list();
    try #expect(big.eql(&.{3}));
    const some = try db.from(Task).where(|t| => if (least) |n| t.points > n else true).select(|t| => t.id).to_list();
    try #expect(some.eql(&.{3}));
    const order = try db.from(Person).order_by(|p| => if (p.nick) |n| n else p.name).select(|p| => p.id).to_list();
    try #expect(order.len == 3 and order[2] == 1);
}

test "关系、可空的列和 null 比，if (x) |v| 翻成 CASE" for d in dbs {
    switch (d) { .sqlite => try nulls(Sqlite), .postgres => try nulls(Postgres), .mysql => try nulls(Mysql) }
}
