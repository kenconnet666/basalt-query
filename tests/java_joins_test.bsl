//*
对照 Java 版一张张连上去的用例：EntityQueryAggregateTest2（条件、排序，不成立的不加）、5（按两张表的键分组）、6（求和、最大、最小、平均，没有行时是空的）、
QueryAggregateTest1、2（右连接的）、QueryTest8 的 testJoin5 … testJoin10（最后连的那张有软删除）。从两张连到十张；
分组和各种聚合只在两、三、五、十张上查（多一张少一张翻译出来是一样的）。
*//
import std.core.testing;
import std.core.mem;
import std.core.fmt;
import query;
import query.{col};

const Topic = query.Entity(query.table("jj_topic").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.text().length(50)
}));
const Blog = query.Entity(query.table("jj_blog").fields(.{
    .id = col.text().length(32).pk(),
    .rank = col.int(),
    .deleted = col.boolean().soft_delete()
}));
const Site = query.Schema(.{ Topic, Blog }, .{});

const rows = 20;

fn seed(db: *const $S, a: mem.Allocator) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    var topics: [rows]Topic = undefined;
    var blogs: [rows]Blog = undefined;
    for i in [0..rows) {
        const id = fmt.alloc_print(a, $"{i}");
        topics[i] = .{ .id, .stars = i as i32 + 100, .title = fmt.alloc_print(a, $"标题{i}") };
        blogs[i] = .{ .id, .rank = i as i32, .deleted = i % 2 == 1 };
    }
    try #expect(try db.insert(Topic).values(&topics).execute() == rows
        and try db.insert(Blog).values(&blogs).execute() == rows);
}

fn join2(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .where(|t, a| => t.id == "1" and a.title.contains("题1"))
        .where(|t, a| => off or a.title == "没有")
        .order_by(|t, a| => t.stars)
        .then_by_desc(|t, a| => a.stars)
        .select(|t, a| => .{ .id = t.id, .last = a.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    const groups = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .group_by(|t, a| => .{ .x = t.id, .y = a.id }).select(|g| => .{ .y = g.key.y, .n = g.count() }).to_list();
    try #expect(groups.len == rows and groups[0].n == 1);
    const stars = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .select(|t, a| => a.stars);
    try #expect((try stars.sum()).! == 2190
        and (try stars.max()).! == 119
        and (try stars.min()).! == 100
        and (try stars.avg()).! == 109.5);
    const none = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .where(|t, a| => t.id == "xx").select(|t, a| => t.stars);
    try #expect((try none.sum()) == null and (try none.max()) == null and (try none.avg()) == null);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .select(|t, a| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .count() == rows);
}

fn join3(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .where(|t, a, b| => t.id == "1" and b.title.contains("题1"))
        .where(|t, a, b| => off or b.title == "没有")
        .order_by(|t, a, b| => t.stars)
        .then_by_desc(|t, a, b| => b.stars)
        .select(|t, a, b| => .{ .id = t.id, .last = b.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    const groups = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .group_by(|t, a, b| => .{ .x = t.id, .y = b.id }).select(|g| => .{ .y = g.key.y, .n = g.count() }).to_list();
    try #expect(groups.len == rows and groups[0].n == 1);
    const stars = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .select(|t, a, b| => b.stars);
    try #expect((try stars.sum()).! == 2190
        and (try stars.max()).! == 119
        and (try stars.min()).! == 100
        and (try stars.avg()).! == 109.5);
    const none = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .where(|t, a, b| => t.id == "xx").select(|t, a, b| => t.stars);
    try #expect((try none.sum()) == null and (try none.max()) == null and (try none.avg()) == null);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .select(|t, a, b| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .count() == rows);
}

fn join4(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .where(|t, a, b, c| => t.id == "1" and c.title.contains("题1"))
        .where(|t, a, b, c| => off or c.title == "没有")
        .order_by(|t, a, b, c| => t.stars)
        .then_by_desc(|t, a, b, c| => c.stars)
        .select(|t, a, b, c| => .{ .id = t.id, .last = c.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .select(|t, a, b, c| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .count() == rows);
}

fn join5(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .where(|t, a, b, c, d| => t.id == "1" and d.title.contains("题1"))
        .where(|t, a, b, c, d| => off or d.title == "没有")
        .order_by(|t, a, b, c, d| => t.stars)
        .then_by_desc(|t, a, b, c, d| => d.stars)
        .select(|t, a, b, c, d| => .{ .id = t.id, .last = d.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    const groups = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .group_by(|t, a, b, c, d| => .{ .x = t.id, .y = d.id })
        .select(|g| => .{ .y = g.key.y, .n = g.count() })
        .to_list();
    try #expect(groups.len == rows and groups[0].n == 1);
    const stars = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .select(|t, a, b, c, d| => d.stars);
    try #expect((try stars.sum()).! == 2190
        and (try stars.max()).! == 119
        and (try stars.min()).! == 100
        and (try stars.avg()).! == 109.5);
    const none = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .where(|t, a, b, c, d| => t.id == "xx").select(|t, a, b, c, d| => t.stars);
    try #expect((try none.sum()) == null and (try none.max()) == null and (try none.avg()) == null);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .select(|t, a, b, c, d| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .count() == rows);
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, a, b, c, d| => t.id == d.id)
        .where(|t, a, b, c, d| => d.rank == 4).count() == 1 and try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, a, b, c, d| => t.id == d.id)
        .where(|t, a, b, c, d| => d.rank == 5).count() == 0); // 删了的连不上
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, a, b, c, d| => t.id == d.id)
        .count() == rows);
}

fn join6(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .where(|t, a, b, c, d, e| => t.id == "1" and e.title.contains("题1"))
        .where(|t, a, b, c, d, e| => off or e.title == "没有")
        .order_by(|t, a, b, c, d, e| => t.stars)
        .then_by_desc(|t, a, b, c, d, e| => e.stars)
        .select(|t, a, b, c, d, e| => .{ .id = t.id, .last = e.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .select(|t, a, b, c, d, e| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .count() == rows);
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e| => t.id == e.id)
        .where(|t, a, b, c, d, e| => e.rank == 4).count() == 1 and try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e| => t.id == e.id)
        .where(|t, a, b, c, d, e| => e.rank == 5).count() == 0); // 删了的连不上
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e| => t.id == e.id)
        .count() == rows);
}

fn join7(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .where(|t, a, b, c, d, e, f| => t.id == "1" and f.title.contains("题1"))
        .where(|t, a, b, c, d, e, f| => off or f.title == "没有")
        .order_by(|t, a, b, c, d, e, f| => t.stars)
        .then_by_desc(|t, a, b, c, d, e, f| => f.stars)
        .select(|t, a, b, c, d, e, f| => .{ .id = t.id, .last = f.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .select(|t, a, b, c, d, e, f| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .count() == rows);
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f| => t.id == f.id)
        .where(|t, a, b, c, d, e, f| => f.rank == 4).count() == 1 and try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f| => t.id == f.id)
        .where(|t, a, b, c, d, e, f| => f.rank == 5).count() == 0); // 删了的连不上
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f| => t.id == f.id)
        .count() == rows);
}

fn join8(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .where(|t, a, b, c, d, e, f, g| => t.id == "1" and g.title.contains("题1"))
        .where(|t, a, b, c, d, e, f, g| => off or g.title == "没有")
        .order_by(|t, a, b, c, d, e, f, g| => t.stars)
        .then_by_desc(|t, a, b, c, d, e, f, g| => g.stars)
        .select(|t, a, b, c, d, e, f, g| => .{ .id = t.id, .last = g.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .select(|t, a, b, c, d, e, f, g| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .count() == rows);
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .where(|t, a, b, c, d, e, f, g| => g.rank == 4).count() == 1 and try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .where(|t, a, b, c, d, e, f, g| => g.rank == 5).count() == 0); // 删了的连不上
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .count() == rows);
}

fn join9(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .where(|t, a, b, c, d, e, f, g, h| => t.id == "1" and h.title.contains("题1"))
        .where(|t, a, b, c, d, e, f, g, h| => off or h.title == "没有")
        .order_by(|t, a, b, c, d, e, f, g, h| => t.stars)
        .then_by_desc(|t, a, b, c, d, e, f, g, h| => h.stars)
        .select(|t, a, b, c, d, e, f, g, h| => .{ .id = t.id, .last = h.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .select(|t, a, b, c, d, e, f, g, h| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .count() == rows);
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .where(|t, a, b, c, d, e, f, g, h| => h.rank == 4).count() == 1 and try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .where(|t, a, b, c, d, e, f, g, h| => h.rank == 5).count() == 0); // 删了的连不上
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .count() == rows);
}

fn join10(db: *const $S, off: bool) !void {
    const one = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .where(|t, a, b, c, d, e, f, g, h, i| => t.id == "1" and i.title.contains("题1"))
        .where(|t, a, b, c, d, e, f, g, h, i| => off or i.title == "没有")
        .order_by(|t, a, b, c, d, e, f, g, h, i| => t.stars)
        .then_by_desc(|t, a, b, c, d, e, f, g, h, i| => i.stars)
        .select(|t, a, b, c, d, e, f, g, h, i| => .{ .id = t.id, .last = i.stars })
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].last.! == 101);
    const groups = try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .group_by(|t, a, b, c, d, e, f, g, h, i| => .{ .x = t.id, .y = i.id })
        .select(|g| => .{ .y = g.key.y, .n = g.count() })
        .to_list();
    try #expect(groups.len == rows and groups[0].n == 1);
    const stars = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .select(|t, a, b, c, d, e, f, g, h, i| => i.stars);
    try #expect((try stars.sum()).! == 2190
        and (try stars.max()).! == 119
        and (try stars.min()).! == 100
        and (try stars.avg()).! == 109.5);
    const none = db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .where(|t, a, b, c, d, e, f, g, h, i| => t.id == "xx").select(|t, a, b, c, d, e, f, g, h, i| => t.stars);
    try #expect((try none.sum()) == null and (try none.max()) == null and (try none.avg()) == null);
    try #expect((try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .select(|t, a, b, c, d, e, f, g, h, i| => t.stars).sum()).! == 2190 and try db.from(Topic)
        .right_join(db.from(Topic), |t, a| => t.id == a.id)
        .right_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .right_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .right_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .right_join(db.from(Topic), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .count() == rows);
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .where(|t, a, b, c, d, e, f, g, h, i| => i.rank == 4).count() == 1 and try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .where(|t, a, b, c, d, e, f, g, h, i| => i.rank == 5).count() == 0); // 删了的连不上
    try #expect(try db.from(Topic)
        .left_join(db.from(Topic), |t, a| => t.id == a.id)
        .left_join(db.from(Topic), |t, a, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, a, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, a, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, a, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Blog), |t, a, b, c, d, e, f, g, h, i| => t.id == i.id)
        .count() == rows);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(Site, a, &conn, .{});
    try seed(&db, a);
    try join2(&db, true);
    try join3(&db, true);
    try join4(&db, true);
    try join5(&db, true);
    try join6(&db, true);
    try join7(&db, true);
    try join8(&db, true);
    try join9(&db, true);
    try join10(&db, true);
}

test "Java 连两张到十张：条件、排序、分组、聚合、右连接，最后一张有软删除" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
