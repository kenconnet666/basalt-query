//*
对照 Java 版 mysql8 的 M8PCABTest、M8IncludeLimitTest、M8IncludeOrderTest：连同一对多关系一起取——
隔着中间一层直接到下一层（城市 → 楼，不经过区）、每个父行只取前几个孩子、孩子排好序、父行分页。
它按 DTO 上的注解决定取什么，我们写在 select 里。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col};

const Province = query.Entity(query.table("ji_province")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50) }));
const City = query.Entity(query.table("ji_city").fields(.{
    .id = col.text().length(32).pk(),
    .pid = col.text().length(32),
    .name = col.text().length(50),
}));
const Area = query.Entity(query.table("ji_area").fields(.{
    .id = col.text().length(32).pk(),
    .cid = col.text().length(32),
    .name = col.text().length(50),
}));
const Build = query.Entity(query.table("ji_build").fields(.{
    .id = col.text().length(32).pk(),
    .aid = col.text().length(32),
    .name = col.text().length(50),
}));
const License = query.Entity(query.table("ji_license").fields(.{
    .id = col.text().length(32).pk(),
    .build_id = col.text().length(32),
    .no = col.text().length(50),
}));
const Topic = query.Entity(query.table("ji_topic")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50) }));
const Child = query.Entity(query.table("ji_child").fields(.{
    .id = col.text().length(32).pk(),
    .topic_id = col.text().length(32),
    .order = col.int(),
}));

const App = query.Schema(.{ Province, City, Area, Build, License, Topic, Child }, .{
    .Province = .{ .cities = query.many(City, .{ .to = .pid }) },
    .City = .{
        .areas = query.many(Area, .{ .to = .cid }),
        .builds = query.path(Build, query.via(.areas, .builds)), // 隔着区
    },
    .Area = .{ .builds = query.many(Build, .{ .to = .aid }) },
    .Build = .{ .license = query.one(License, .{ .to = .build_id }) },
    .Topic = .{ .children = query.many(Child, .{ .to = .topic_id }) },
});

fn seed(db: *const $S) !void {
    for E in .{ Province, City, Area, Build, License, Topic, Child } {
        try db.drop_table(E);
        try db.create_table(E);
    }
    _ = try db.insert(Province).values(&.{ .{ .id = "p1", .name = "浙江" }, .{ .id = "p2", .name = "没有市" } }).execute();
    _ = try db.insert(City).values(&.{
        .{ .id = "c1", .pid = "p1", .name = "绍兴" }, .{ .id = "c2", .pid = "p1", .name = "杭州" },
    }).execute();
    _ = try db.insert(Area).values(&.{
        .{ .id = "a1", .cid = "c1", .name = "越城" }, .{ .id = "a2", .cid = "c1", .name = "柯桥" },
        .{ .id = "a3", .cid = "c2", .name = "西湖" }, .{ .id = "a4", .cid = "c2", .name = "上城" },
    }).execute();
    _ = try db.insert(Build).values(&.{
        .{ .id = "b1", .aid = "a1", .name = "一号楼" }, .{ .id = "b2", .aid = "a2", .name = "二号楼" },
        .{ .id = "b3", .aid = "a3", .name = "三号楼" },
    }).execute();
    _ = try db.insert(License).values(&.{
        .{ .id = "l1", .build_id = "b1", .no = "NO1" }, .{ .id = "l3", .build_id = "b3", .no = "NO3" },
    }).execute();
    _ = try db.insert(Topic).values(&.{
        .{ .id = "t1", .name = "三个" }, .{ .id = "t2", .name = "没有" }, .{ .id = "t3", .name = "一个" },
    }).execute();
    _ = try db.insert(Child).values(&.{
        .{ .id = "c3", .topic_id = "t1", .order = 3 }, .{ .id = "c1", .topic_id = "t1", .order = 1 },
        .{ .id = "c2", .topic_id = "t1", .order = 2 }, .{ .id = "c6", .topic_id = "t3", .order = 1 },
    }).execute();
}

// M8PCABTest.testFlat、testFlat1、testFlat2：省 → 市 → 楼（隔着区）→ 证的编号
fn flat(db: *const $S) !void {
    const rows = try db.from(Province).order_by(|p| => p.id).select(|p| => .{
        .name = p.name,
        .cities = p.cities.order_by(|c| => c.id).select(|c| => .{
            .name = c.name,
            .builds = c.builds.order_by(|b| => b.id).select(|b| => .{ .id = b.id, .license = b.license.id, .no = b.license.no }),
        }),
    }).to_list();
    try #expect(rows.len == 2 and rows[0].cities.items.len == 2 and rows[1].cities.items.len == 0);
    const one = rows[0].cities.items[0].builds.items;
    try #expect(one.len == 2 and one[0].id == "b1" and one[0].no.! == "NO1" and one[0].license.! == "l1");
    try #expect(one[1].id == "b2" and one[1].no == null);
    try #expect(rows[0].cities.items[1].builds.items.len == 1);
}

// M8IncludeLimitTest（分区编号、UNION ALL 两种做法结果一样，我们只有一种）、M8IncludeOrderTest
fn first_few(db: *const $S) !void {
    const topics = db.from(Topic).order_by(|t| => t.id).select(|t| => .{
        .id = t.id,
        .children = t.children.order_by(|c| => c.order).take(2).select(|c| => c.id),
    });
    const all = try topics.to_list();
    try #expect(all.len == 3 and all[1].children.items.len == 0);
    try #expect(all[0].children.items.len == 2
        and all[0].children.items[0] == "c1"
        and all[0].children.items[1] == "c2");
    try #expect(all[2].children.items.len == 1 and all[2].children.items[0] == "c6");
    const page = try topics.skip(2).take(1).to_list(); // 父行分页：只取这一页的孩子
    try #expect(page.len == 1 and page[0].id == "t3" and page[0].children.items.len == 1);
    const sorted = try db.from(Topic).where(|t| => t.id == "t1")
        .select(|t| => .{ .up = t.children.order_by(|c| => c.order).select(|c| => c.order),
            .down = t.children.order_by_desc(|c| => c.order).select(|c| => c.order) })
        .to_list();
    try #expect(sorted[0].up.items.len == 3 and sorted[0].up.items[0] == 1 and sorted[0].up.items[2] == 3);
    try #expect(sorted[0].down.items[0] == 3 and sorted[0].down.items[2] == 1);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    try seed(&db);
    try flat(&db);
    try first_few(&db);
}

test "Java M8PCABTest、M8IncludeLimitTest、M8IncludeOrderTest：隔一层取、每个父行只取前几个、孩子的顺序、父行分页" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
