// 差分测试：同一份数据、同一条查询，一次对内存数组（语言自己的 LINQ 展开成循环）、一次对 MySQL（翻成 SQL），结果必须一样。
// 这是“内存和 SQL 语义对齐”（basalt 仓库 docs/query.md 第 5 节）的守门：where 里的 NULL、联接的配对、分组聚合的口径都在这里比。
import std.core.testing;
import std.core.mem;
import std.core.seq;
import std.core.fmt;
import std.core.collections.{List};
import std.io;
import mysql;
import query;
import query.{col};

const Person = query.Entity(query.table("diff_people")
    .fields(.{ .id = col.bigint(), .name = col.text(), .age = col.int().nullable(), .city = col.text() }));

const Order = query.Entity(query.table("diff_orders")
    .fields(.{ .id = col.bigint(), .user_id = col.bigint(), .total = col.bigint() }));

const people = [_]Person{
    .{ .id = 1, .name = "ada", .age = 36, .city = "london" },
    .{ .id = 2, .name = "bob", .age = null, .city = "paris" },
    .{ .id = 3, .name = "cy", .age = 20, .city = "london" },
    .{ .id = 4, .name = "dee", .age = 52, .city = "rome" },
    .{ .id = 5, .name = "eve", .age = 36, .city = "paris" },
};

const orders = [_]Order{
    .{ .id = 1, .user_id = 1, .total = 10 },
    .{ .id = 2, .user_id = 1, .total = 20 },
    .{ .id = 3, .user_id = 3, .total = 5 },
    .{ .id = 4, .user_id = 4, .total = 70 },
    .{ .id = 5, .user_id = 4, .total = 30 },
    .{ .id = 6, .user_id = 4, .total = 1 },
};

// 连真库（没有容器就返回 null，测试跳过）并重建两张表、灌同一份数据
fn open_conn(a: mem.Allocator) ?mysql.Conn {
    var conn = mysql.Conn.connect(a, io.blocking(), io.Address.localhost(53306), .{
        .user = "basalt",
        .password = "basalt",
        .database = "basalt"
    }) catch return null;
    var r0 = conn.query("drop table if exists diff_people") catch return null;
    r0.deinit();
    var r0b = conn.query("drop table if exists diff_orders") catch return null;
    r0b.deinit();
    var r2 = conn.query("create table diff_people(id bigint primary key, name varchar(40), age int, city varchar(40))")
        catch return null;
    r2.deinit();
    var r3 = conn.query("create table diff_orders(id bigint primary key, user_id bigint, total bigint)")
        catch return null;
    r3.deinit();
    var r4 = conn.query("insert into diff_people values (1,'ada',36,'london'),(2,'bob',null,'paris'),(3,'cy',20,'london'),(4,'dee',52,'rome'),(5,'eve',36,'paris')")
        catch return null;
    r4.deinit();
    var r5 = conn.query("insert into diff_orders values (1,1,10),(2,1,20),(3,3,5),(4,4,70),(5,4,30),(6,4,1)")
        catch return null;
    r5.deinit();
    return conn;
}

// 一个值的文本：结构体 / 元组逐字段（空值写 null、整数不分有无符号和宽度），所以内存和 SQL 两边类型略有不同（usize / i64、i64 / ?i64）也能比
fn show(a: mem.Allocator, v: $T) []const u8 {
    if (#type_kind(T) == .optional) {
        if (v) |x| return show(a, x);
        return "null";
    } else if (#type_kind(T) == .struct_) {
        var out = List(u8).init(a);
        out.push('(');
        var first = true;
        for f in #fields(T) {
            if (!first) out.append_slice(", ");
            first = false;
            out.append_slice(show(a, #field(v, f.name)));
        }
        out.push(')');
        return out.to_owned_slice();
    }
    return fmt.alloc_print(a, $"{v}");
}

// 一行一个，按行文本接起来，两边比
fn lines(a: mem.Allocator, rows: $S) []const u8 {
    var out = List(u8).init(a);
    for r in rows {
        out.append_slice(show(a, r));
        out.push('\n');
    }
    return out.to_owned_slice();
}

// 按行排序后再比（SQL 对 order_by 键相同的几行不定先后）
fn sorted_lines(a: mem.Allocator, rows: $S) []const u8 {
    var items = List([]const u8).init(a);
    defer items.deinit();
    for r in rows { items.push(show(a, r)); }
    var i: usize = 1;
    while (i < items.items.len) : (i += 1) {
        var j = i;
        while (j > 0 and mem.less(items.items[j], items.items[j - 1])) : (j -= 1) {
            const tmp = items.items[j];
            items.items[j] = items.items[j - 1];
            items.items[j - 1] = tmp;
        }
    }
    var out = List(u8).init(a);
    for l in items.items {
        out.append_slice(l);
        out.push('\n');
    }
    return out.to_owned_slice();
}

fn diff_1(a: mem.Allocator, conn: *mysql.Conn) !void {
    const src = query.Source(Person){};
    const min_age: i32 = 21;
    // 年龄 >= 21：age 是 NULL 的（bob）两边都不算
    const m1 = lines(
        a,
        seq.items(people[0..])
            .filter(|p| => if (p.age) |v| v >= min_age else false)
            .order_by(a, |p| => p.name)
            .map(|p| => p.name)
            .collect(a).items
    );
    const orm = session(query.NoSchema, a, conn);
    const s1 = lines(
        a,
        try orm.query(src.where(|p| => p.age >= min_age).order_by(|p| => p.name).select(|p| => p.name)).to_list()
    );
    try #expect(m1 == s1);
    // 多键排序：年龄降序、再按名字
    const m2 = lines(
        a,
        seq.items(people[0..])
            .filter(|p| => p.age != null)
            .order_by_desc(a, |p| => p.name)
            .map(|p| => .{ p.name, p.age })
            .collect(a).items
    );
    const s2 = lines(
        a,
        try orm.query(src.where(|p| => p.age != null).order_by_desc(|p| => p.name).select(|p| => .{ p.name, p.age }))
            .to_list()
    );
    try #expect(m2 == s2);
    // 字符串条件
    const m3 = lines(
        a,
        seq.items(people[0..])
            .filter(|p| => p.city == "london" or p.name == "eve")
            .order_by(a, |p| => p.id)
            .map(|p| => p.id)
            .collect(a).items
    );
    const s3 = lines(
        a,
        try orm.query(src.where(|p| => p.city == "london" or p.name == "eve").order_by(|p| => p.id).select(|p| => p.id))
            .to_list()
    );
    try #expect(m3 == s3);
}

fn diff_2(a: mem.Allocator, conn: *mysql.Conn) !void {
    const ps = query.Source(Person){};
    const os = query.Source(Order){};
    const m1 = lines(
        a,
        seq.items(people[0..])
            .join(a, orders[0..], |p| => p.id, |o| => o.user_id)
            .order_by(a, |r| => r.b.id)
            .map(|r| => .{ r.a.name, r.b.total })
            .collect(a).items
    );
    const orm = session(query.NoSchema, a, conn);
    const s1 = lines(
        a,
        try orm.query(ps.join(os, |p, o| => p.id == o.user_id)
            .order_by(|p, o| => o.id)
            .select(|p, o| => .{ p.name, o.total }))
            .to_list()
    );
    try #expect(m1 == s1);
    // left join：没订单的人也在（o 是 null）
    const m2 = sorted_lines(
        a,
        seq.items(people[0..])
            .left_join(a, orders[0..], |p| => p.id, |o| => o.user_id)
            .order_by(a, |r| => r.a.id)
            .map(|r| => .{ r.a.name, if (r.b) |o| o.total else null })
            .collect(a).items
    );
    const s2 = sorted_lines(
        a,
        try orm.query(ps.left_join(os, |p, o| => p.id == o.user_id)
            .order_by(|p, o| => p.id)
            .select(|p, o| => .{ p.name, o.total }))
            .to_list()
    );
    try #expect(m2 == s2);
}

fn diff_3(a: mem.Allocator, conn: *mysql.Conn) !void {
    const os = query.Source(Order){};
    const m1 = lines(
        a,
        seq.items(orders[0..])
            .order_by(a, |o| => o.user_id)
            .group_by(a, |o| => o.user_id)
            .map(|g| => .{ .user = g.key, .n = g.count(), .sum = g.sum(|x| => x.total) })
            .collect(a).items
    );
    const orm = session(query.NoSchema, a, conn);
    const s1 = lines(
        a,
        try orm.query(os.group_by(|o| => o.user_id)
            .order_by(|g| => g.key)
            .select(|g| => .{ .user = g.key, .n = g.count(), .sum = g.sum(|x| => x.total) }))
            .to_list()
    );
    try #expect(m1 == s1);
    // HAVING：订单数大于 1 的
    const m2 = lines(
        a,
        seq.items(orders[0..])
            .order_by(a, |o| => o.user_id)
            .group_by(a, |o| => o.user_id)
            .filter(|g| => g.count() > 1)
            .map(|g| => .{ g.key, g.max(|x| => x.total) })
            .collect(a).items
    );
    const s2 = lines(
        a,
        try orm.query(os.group_by(|o| => o.user_id)
            .where(|g| => g.count() > 1)
            .order_by(|g| => g.key)
            .select(|g| => .{ g.key, g.max(|x| => x.total) }))
            .to_list()
    );
    try #expect(m2 == s2);
}

// 三组检查在一个测试里依次跑：它们共用同两张表（测试是并行跑的，各自重建会互相踩）
test "差分：内存查询和真 MySQL 的结果一致（where / join / left join / 分组聚合）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open_conn(testing.allocator()) ?? return;
    defer conn.close();
    try diff_1(a, &conn);
    try diff_2(a, &conn);
    try diff_3(a, &conn);
}
