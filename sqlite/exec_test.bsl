// Plan → SQL → 真 SQLite（:memory:）→ 结构体：端到端
import std.core.testing;
import std.core.mem;
import std.core.json;
import std.core.fmt;
import std.core.time;
import std.core.bytes;
import sqlite;
import query;
import query.{col};
import query.win;
import query.dates;
import query.nulls;
import query.grouping;
import query.{Select, col_ref, int_lit, text_lit, bin, View, Pk, Auto, SoftDelete, has_many, DataKey, Column};
import .dialect.{sqlite_dialect};

const Row = struct { name: []const u8, age: ?i64 };

test "端到端：建表、插入、按条件查" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table users(id integer primary key, name text, age integer)");
    try db.exec("insert into users(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");

    const age = col_ref("age");
    const sel = Select{
        .items = &.{ .{ .expr = col_ref("name") }, .{ .expr = age } },
        .from = .{ .name = "users" },
        .where = bin(a, .and_, bin(a, .gt, age, int_lit(18)), bin(a, .ne, col_ref("name"), text_lit("dee"))),
        .order = &.{.{ .expr = age, .desc = true }},
    };
    const orm = session(App, a, &db);
    const rows = try orm.all(try query.select(a, sqlite_dialect, sel), Row);
    try #expect(rows.len == 2);
    try #expect(rows[0].name == "ada" and rows[0].age.! == 36);
    try #expect(rows[1].name == "cy" and rows[1].age.! == 20);
}

test "分页和空值" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table users(id integer primary key, name text, age integer)");
    try db.exec("insert into users(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");
    const sel = Select{
        .items = &.{ .{ .expr = col_ref("name") }, .{ .expr = col_ref("age") } },
        .from = .{ .name = "users" },
        .order = &.{.{ .expr = col_ref("name") }},
        .limit = 2,
        .offset = 1,
    };
    const orm = session(App, a, &db);
    const rows = try orm.all(try query.select(a, sqlite_dialect, sel), Row);
    try #expect(rows.len == 2 and rows[0].name == "bob" and rows[0].age == null and rows[1].name == "cy");
}

// 用 LINQ 写：from … where … orderby … select 在 SQL 数据源上翻成节点树，经 translate / render / SQLite 跑
const Person = struct { id: i64, name: []const u8, age: ?i32 };

test "LINQ：from where orderby select，参数取外面的变量" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    try db.exec("insert into persons(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");

    const persons = query.Source(Person){};
    const min_age: i32 = 21;
    const q = persons.where(|p| => p.age >= min_age and p.name != "dee").order_by_desc(|p| => p.name).select(|p| => .{ .name = p.name, .age = p.age });
    const orm = session(App, a, &db);
    const names = try orm.query(q).to_list();
    try #expect(names.len == 1 and names[0].name == "ada" and names[0].age.! == 36);
}

test "LINQ：take / skip 分页" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    try db.exec("insert into persons(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");
    const persons = query.Source(Person){};
    const q = persons.order_by(|p| => p.name).select(|p| => .{ .name = p.name });
    const orm = session(App, a, &db);
    const page = try orm.query(q.skip(1).take(2)).to_list();
    try #expect(page.len == 2 and page[0].name == "bob" and page[1].name == "cy");
}

const Post = struct { id: i64, author_id: i64, title: []const u8 };

const Author = struct {
    @Pk id: i64,
    name: []const u8,

    pub const relations = comptime .{
        .posts = has_many(Post, .{ .to = &.{"author_id"} }),
    };
};

test "LINQ：has_many 的 any / count（相关子查询）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table authors(id integer primary key, name text)");
    try db.exec("create table posts(id integer primary key, author_id integer, title text)");
    try db.exec("insert into authors(name) values ('ada'), ('bob'), ('cy')");
    try db.exec("insert into posts(author_id, title) values (1, 'x'), (1, 'y'), (2, 'x'), (3, 'z')");
    const authors = query.Source(Author){};
    const title = "x";
    const q1 = authors.where(|u| => u.posts.any(|p| => p.title == title)).order_by(|u| => u.name).select(|u| => .{ .name = u.name });
    const orm = session(App, a, &db);
    const r1 = try orm.query(q1).to_list();
    try #expect(r1.len == 2 and r1[0].name == "ada" and r1[1].name == "bob");
    const q2 = authors.where(|u| => u.posts.count() > 1).select(|u| => .{ .name = u.name });
    const r2 = try orm.query(q2).to_list();
    try #expect(r2.len == 1 and r2[0].name == "ada");
}

test "verify：实体和表结构对照" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    // Person.name 是 []const u8（NOT NULL），库里的 name 可空：对不上；age ?i32 对得上；id 是主键不比
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    const issues = try verify(a, &db, Person);
    try #expect(issues.len == 1 and issues[0].field == "name" and issues[0].what == .nullable_mismatch);
    // 没有 authors 表
    const none = try verify(a, &db, Author);
    try #expect(none.len == 1 and none[0].what == .missing_table);
}

const Tag = struct { @Pk id: i64, label: []const u8 };

const PostTag = query.Entity(query.table("post_tags").fields(.{ .post_id = col.bigint(), .tag_id = col.bigint() }));

const Article = query.Entity(query.table("articles").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
}));

test "LINQ：many_to_many 的 any / count" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table articles(id integer primary key, title text)");
    try db.exec("create table tags(id integer primary key, label text)");
    try db.exec("create table post_tags(post_id integer, tag_id integer)");
    try db.exec("insert into articles(title) values ('a1'), ('a2'), ('a3')");
    try db.exec("insert into tags(label) values ('x'), ('y')");
    try db.exec("insert into post_tags values (1, 1), (1, 2), (2, 2)");
    const articles = query.SourceIn(App, Article){};
    const q1 = articles.where(|r| => r.tags.any(|t| => t.label == "x")).select(|r| => .{ .title = r.title });
    const orm = session(App, a, &db);
    const r1 = try orm.query(q1).to_list();
    try #expect(r1.len == 1 and r1[0].title == "a1");
    const q2 = articles.where(|r| => r.tags.count() >= 1).order_by(|r| => r.title).select(|r| => .{ .title = r.title });
    const r2 = try orm.query(q2).to_list();
    try #expect(r2.len == 2 and r2[0].title == "a1" and r2[1].title == "a2");
}

const Order = query.Entity(query.table("orders").fields(.{ .id = col.bigint(), .user_id = col.bigint(), .total = col.bigint() }));

const Buyer = query.Entity(query.table("buyers").fields(.{ .id = col.bigint().pk(), .name = col.text() }));

test "LINQ：显式 join（内连接），两个实体的列一起选" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table buyers(id integer primary key, name text)");
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into buyers(name) values ('ada'), ('bob')");
    try db.exec("insert into orders(user_id, total) values (1, 10), (1, 20), (2, 5), (9, 99)");
    const buyers = query.Source(Buyer){};
    const orders = query.Source(Order){};
    const min_total: i64 = 6;
    const q = buyers.join(orders, |b, o| => b.id == o.user_id).where(|b, o| => o.total >= min_total).order_by(|b, o| => o.total).select(|b, o| => .{ .name = b.name, .total = o.total });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2 and rows[0].name == "ada" and rows[0].total == 10 and rows[1].total == 20);
}

test "LINQ：left join 到 SQL 源，没配上的是 null（select 里 o.x 照 o?.x）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table buyers(id integer primary key, name text)");
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into buyers(name) values ('ada'), ('bob'), ('cy')");
    try db.exec("insert into orders(user_id, total) values (1, 10), (1, 20), (2, 5)");
    const buyers = query.Source(Buyer){};
    const orders = query.Source(Order){};
    const q = buyers.left_join(orders, |b, o| => b.id == o.user_id).order_by(|b, o| => b.name).select(|b, o| => .{ .name = b.name, .total = o.total });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 4);
    try #expect(rows[0].name == "ada" and rows[0].total.! == 10);
    try #expect(rows[2].name == "bob" and rows[2].total.! == 5);
    try #expect(rows[3].name == "cy" and rows[3].total == null);
}

const Event = query.Entity(query.table("events").fields(.{ .id = col.of(bytes.Uuid).pk(), .title = col.text(), .day = col.of(time.Date), .at = col.of(time.DateTime).nullable() }));

test "LINQ：Date / DateTime / Uuid 字段和参数" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table events(id text primary key, title text, day text, at text)");
    try db.exec("insert into events values ('550e8400-e29b-41d4-a716-446655440000', 'launch', '2026-12-20', '2026-12-20T10:00:00Z'), ('11111111-1111-4111-8111-111111111111', 'review', '2026-12-25', null)");
    const events = query.Source(Event){};
    const since = time.Date{ .year = 2026, .month = 12, .day = 22 };
    const q = events.where(|e| => e.day >= since).select(|e| => .{ .id = e.id, .title = e.title, .at = e.at });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 1 and rows[0].title == "review" and rows[0].at == null and rows[0].id.version() == 4);
    const target = try bytes.Uuid.parse("550e8400-e29b-41d4-a716-446655440000");
    const q2 = events.where(|e| => e.id == target).select(|e| => .{ .title = e.title, .day = e.day, .at = e.at });
    const r2 = try orm.query(q2).to_list();
    try #expect(r2.len == 1 and r2[0].title == "launch" and r2[0].day.day == 20 and r2[0].at.!.hour == 10);
}

test "LINQ：日期的年月日、add_days、to_days 翻成 SQL" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table events(id text primary key, title text, day text, at text)");
    try db.exec("insert into events values ('550e8400-e29b-41d4-a716-446655440000', 'launch', '2026-12-20', '2026-12-20T10:30:00Z'), ('11111111-1111-4111-8111-111111111111', 'review', '2027-02-25', null)");
    const events = query.Source(Event){};
    const orm = session(App, a, &db);
    const rows = try orm.query(events.order_by(|e| => e.day).select(|e| => .{ .y = e.day.year, .m = e.day.month, .d = e.day.day, .next = e.day.add_days(10), .n = e.day.to_days() })).to_list();
    try #expect(rows.len == 2 and rows[0].y == 2026 and rows[0].m == 12 and rows[0].d == 20);
    try #expect(rows[0].next.year == 2026 and rows[0].next.day == 30 and rows[1].next.month == 3 and rows[1].next.day == 7);
    const days = (time.Date{ .year = 2026, .month = 12, .day = 20 }).to_days();
    try #expect(rows[0].n == days);
    const in_2027 = try orm.query(events.where(|e| => e.day.year == 2027).select(|e| => e.title)).to_list();
    try #expect(in_2027.len == 1 and in_2027[0] == "review");
    const late = try orm.query(events.where(|e| => e.day.add_days(-30).month == 1).select(|e| => e.title)).to_list();
    try #expect(late.len == 1 and late[0] == "review");
    // 两个日期差几天：to_days 相减（基准日在外面算好当参数）
    const base_day = (time.Date{ .year = 2026, .month = 12, .day = 18 }).to_days();
    const diffs = try orm.query(events.order_by(|e| => e.day).select(|e| => .{ .diff = e.day.to_days() - base_day, .plus = e.day.add_days(30).month })).to_list();
    try #expect(diffs[0].diff == 2 and diffs[0].plus == 1 and diffs[1].plus == 3);
}

const OrderTag = query.Entity(query.table("order_tags").fields(.{ .order_id = col.bigint(), .label = col.text() }));

test "LINQ：right join 到 SQL 源，左边没配上的是 null" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table buyers(id integer primary key, name text)");
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into buyers(name) values ('ada'), ('bob')");
    try db.exec("insert into orders(user_id, total) values (1, 10), (9, 99)");
    const buyers = query.Source(Buyer){};
    const orders = query.Source(Order){};
    const q = buyers.right_join(orders, |b, o| => b.id == o.user_id).order_by(|b, o| => o.total).select(|b, o| => .{ .name = b.name, .total = o.total });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2 and rows[0].name.! == "ada" and rows[0].total == 10 and rows[1].name == null and rows[1].total == 99);
}

test "LINQ：join 和 left join 组合" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table buyers(id integer primary key, name text)");
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("create table order_tags(order_id integer, label text)");
    try db.exec("insert into buyers(name) values ('ada'), ('bob')");
    try db.exec("insert into orders(user_id, total) values (1, 10), (2, 5)");
    try db.exec("insert into order_tags values (1, 'gift')");
    const buyers = query.Source(Buyer){};
    const orders = query.Source(Order){};
    const tags = query.Source(OrderTag){};
    const q = buyers.join(orders, |b, o| => b.id == o.user_id).left_join(tags, |b, o, t| => o.id == t.order_id).order_by(|b, o, t| => b.name).select(|b, o, t| => .{ .name = b.name, .label = t.label });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2 and rows[0].name == "ada" and rows[0].label.! == "gift" and rows[1].name == "bob" and rows[1].label == null);
}

test "LINQ：嵌套投影（一对多的子列表，两条查询）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table authors(id integer primary key, name text)");
    try db.exec("create table posts(id integer primary key, author_id integer, title text)");
    try db.exec("insert into authors(name) values ('ada'), ('bob'), ('cy')");
    try db.exec("insert into posts(author_id, title) values (1, 'z-first'), (1, 'a-second'), (2, 'only'), (9, 'orphan')");
    const authors = query.Source(Author){};
    const q = authors.order_by(|u| => u.name).select(|u| => .{ .name = u.name, .posts = u.posts.order_by(|p| => p.title).select(|p| => .{ .title = p.title }) });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].name == "ada" and rows[0].posts.items.len == 2 and rows[0].posts.items[0].title == "a-second" and rows[0].posts.items[1].title == "z-first");
    try #expect(rows[1].name == "bob" and rows[1].posts.items.len == 1 and rows[1].posts.items[0].title == "only");
    try #expect(rows[2].name == "cy" and rows[2].posts.items.len == 0);
    // 每个父行最多 n 条（ROW_NUMBER() OVER (PARTITION BY 外键)）：ada 只要排在前面的一篇
    const top1 = try orm.query(authors.order_by(|u| => u.name).select(|u| => .{ .name = u.name, .posts = (u.posts.order_by_desc(|p| => p.title).select(|p| => .{ .title = p.title })).take(1) })).to_list();
    try #expect(top1[0].posts.items.len == 1 and top1[0].posts.items[0].title == "z-first" and top1[1].posts.items.len == 1 and top1[2].posts.items.len == 0);
    const n: u64 = 2;
    const top2 = try orm.query(authors.order_by(|u| => u.name).select(|u| => .{ .name = u.name, .posts = (u.posts.order_by(|p| => p.title).select(|p| => .{ .title = p.title })).take(n) })).to_list();
    try #expect(top2[0].posts.items.len == 2 and top2[0].posts.items[0].title == "a-second");
}

test "LINQ：聚合 collect count / sum / min / max / avg / first，和一列的结果（select p.name）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    try db.exec("insert into persons(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");
    const persons = query.Source(Person){};
    const min_age: i32 = 21;
    const orm = session(App, a, &db);
    const n = try orm.query(persons.where(|p| => p.age >= min_age).select(|p| => p.id).count()).single();
    try #expect(n == 2);
    try #expect((try orm.query(persons.select(|p| => p.age).sum()).single()).! == 108);
    try #expect((try orm.query(persons.select(|p| => p.age).min()).single()).! == 20);
    try #expect((try orm.query(persons.select(|p| => p.age).max()).single()).! == 52);
    try #expect((try orm.query(persons.select(|p| => p.age).avg()).single()).! == 36.0);
    // 没有行：sum 是 null，count 是 0
    try #expect((try orm.query(persons.where(|p| => p.age > 100).select(|p| => p.age).sum()).single()) == null);
    try #expect((try orm.query(persons.where(|p| => p.age > 100).select(|p| => p.id).count()).single()) == 0);
    // first：第一行，没有行是 null
    const f = try orm.query(persons.order_by_desc(|p| => p.name).select(|p| => .{ .name = p.name }).first()).first();
    try #expect(f.!.name == "dee");
    try #expect((try orm.query(persons.where(|p| => p.age > 100).select(|p| => .{ .name = p.name }).first()).first()) == null);
    // 一列的结果：行类型就是那一列的类型
    const names = try orm.query(persons.order_by(|p| => p.name).select(|p| => p.name)).to_list();
    try #expect(names.len == 4 and names[0] == "ada" and names[3] == "dee");
}

test "LINQ：group … into g（GROUP BY、HAVING、g.key、g.count()、g.sum(|x| => …)）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into orders(user_id, total) values (1, 10), (1, 20), (1, 5), (2, 7), (3, 50), (3, 1)");
    const orders = query.Source(Order){};
    const min_n: i64 = 2;
    const q = orders.where(|o| => o.total > 0).group_by(|o| => o.user_id).where(|g| => g.count() >= min_n).order_by_desc(|g| => g.key).select(|g| => .{ .user = g.key, .n = g.count(), .sum = g.sum(|x| => x.total), .biggest = g.max(|x| => x.total) });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].user == 3 and rows[0].n == 2 and rows[0].sum.! == 51 and rows[0].biggest.! == 50);
    try #expect(rows[1].user == 1 and rows[1].n == 3 and rows[1].sum.! == 35 and rows[1].biggest.! == 20);
}

test "LINQ：join 以后 group（聚合的 lambda 收两个范围变量）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table buyers(id integer primary key, name text)");
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into buyers(name) values ('ada'), ('bob')");
    try db.exec("insert into orders(user_id, total) values (1, 10), (1, 20), (2, 5), (9, 99)");
    const buyers = query.Source(Buyer){};
    const orders = query.Source(Order){};
    const q = orders.join(buyers, |o, b| => o.user_id == b.id).group_by(|o, b| => b.name).order_by(|g| => g.key).select(|g| => .{ .name = g.key, .n = g.count(), .total = g.sum(|x, _y| => x.total) });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].name == "ada" and rows[0].n == 2 and rows[0].total.! == 30);
    try #expect(rows[1].name == "bob" and rows[1].n == 1 and rows[1].total.! == 5);
}

test "LINQ：多对多的嵌套投影（中间表出发连目标表，一条 IN 查询）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table articles(id integer primary key, title text)");
    try db.exec("create table tags(id integer primary key, label text)");
    try db.exec("create table post_tags(post_id integer, tag_id integer)");
    try db.exec("insert into articles(title) values ('a1'), ('a2'), ('a3')");
    try db.exec("insert into tags(label) values ('x'), ('y'), ('z')");
    try db.exec("insert into post_tags values (1, 1), (1, 2), (2, 2), (9, 3)");
    const articles = query.SourceIn(App, Article){};
    const q = articles.order_by(|r| => r.title).select(|r| => .{ .title = r.title, .tags = r.tags.order_by(|t| => t.label).select(|t| => .{ .label = t.label }) });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].title == "a1" and rows[0].tags.items.len == 2 and rows[0].tags.items[0].label == "x" and rows[0].tags.items[1].label == "y");
    try #expect(rows[1].title == "a2" and rows[1].tags.items.len == 1 and rows[1].tags.items[0].label == "y");
    try #expect(rows[2].tags.items.len == 0);
}

// 类型钩子：用户自己的类型。库里存什么是 DbType（分，整数），写靠 to_db、读靠 from_db
const Money = struct {
    cents: i64,
    pub const DbType = i64;
    pub fn from_db(x: i64) !Money {
        if (x < 0) return error.bad_value; // 金额不能是负的
        return .{ .cents = x };
    }
    pub fn to_db(self: Money) i64 {
        return self.cents;
    }
};

const Item = struct {
    @Pk id: i64,
    name: []const u8,
    price: Money,
    sale: ?Money,
};

test "类型钩子：条件里的参数、选出来的字段、可选字段（NULL 是 null）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table items(id integer primary key, name text, price integer, sale integer)");
    try db.exec("insert into items(name, price, sale) values ('tea', 1250, 900), ('mug', 800, null), ('pot', 4200, 3900)");

    const items = query.Source(Item){};
    const floor = Money{ .cents = 1000 };
    const q = items.where(|i| => i.price >= floor).order_by(|i| => i.price).select(|i| => .{ .name = i.name, .price = i.price, .sale = i.sale });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].name == "tea" and rows[0].price.cents == 1250 and rows[0].sale.!.cents == 900);
    try #expect(rows[1].name == "pot" and rows[1].price.cents == 4200);
    // 一列的结果也走钩子
    const prices = try orm.query(items.order_by(|i| => i.price).select(|i| => i.price)).to_list();
    try #expect(prices.len == 3 and prices[0].cents == 800 and prices[2].cents == 4200);
    // 可选的钩子字段是 NULL
    const sales = try orm.query(items.where(|i| => i.name == "mug").select(|i| => i.sale)).to_list();
    try #expect(sales.len == 1 and sales[0] == null);
}

// 写入：insert / insert_one / update / delete（实体的值 → 语句）
const Gadget = struct {
    @Pk @Auto id: i64,
    name: []const u8,
    price: Money,
    note: ?[]const u8,
};

test "写入：insert_one 返回新主键、update / delete 返回影响的行数、读回来对" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table gadgets(id integer primary key autoincrement, name text, price integer, note text)");
    const orm = session(App, a, &db);
    const id1 = try orm.insert(Gadget).value(.{ .id = 0, .name = "tea", .price = .{ .cents = 1250 }, .note = null }).return_id();
    const id2 = try orm.insert(Gadget).value(.{ .id = 0, .name = "mug", .price = .{ .cents = 800 }, .note = "blue" }).return_id();
    try #expect(id1 == 1 and id2 == 2);
    _ = try orm.insert(Gadget).values(&.{ .{ .id = 0, .name = "pot", .price = .{ .cents = 4200 }, .note = null }, .{ .id = 0, .name = "jar", .price = .{ .cents = 300 }, .note = null } }).execute();
    const gadgets = query.Source(Gadget){};
    const all_rows = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => .{ .id = g.id, .name = g.name, .price = g.price, .note = g.note })).to_list();
    try #expect(all_rows.len == 4 and all_rows[1].note.! == "blue" and all_rows[2].price.cents == 4200);
    // 更新：按主键，改了价格和备注
    const changed = try orm.update(Gadget).entity(.{ .id = id2, .name = "mug", .price = .{ .cents = 999 }, .note = null }).execute();
    try #expect(changed == 1);
    const one = (try orm.query(gadgets.where(|g| => g.id == id2).select(|g| => .{ .price = g.price, .note = g.note })).first()).!;
    try #expect(one.price.cents == 999 and one.note == null);
    // 删除
    try #expect((try orm.delete(Gadget).entity(.{ .id = id1, .name = "", .price = .{ .cents = 0 }, .note = null }).execute()) == 1);
    try #expect((try orm.delete(Gadget).entity(.{ .id = 99, .name = "", .price = .{ .cents = 0 }, .note = null }).execute()) == 0); // 没有这一行：0
    const left = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => g.name)).to_list();
    try #expect(left.len == 3 and left[0] == "mug");
}

test "写入：upsert（没有就插、有就改）和 delete_where（按 LINQ 条件批量删）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table gadgets(id integer primary key autoincrement, name text, price integer, note text)");
    const gadgets = query.Source(Gadget){};
    // upsert：id 1、2 是新的，再 upsert id 2 改了价格、id 3 新增
    const orm = session(App, a, &db);
    _ = try orm.insert(Gadget).values(&.{ .{ .id = 1, .name = "tea", .price = .{ .cents = 100 }, .note = null }, .{ .id = 2, .name = "mug", .price = .{ .cents = 200 }, .note = "x" } }).on_conflict(.{}).execute();
    _ = try orm.insert(Gadget).values(&.{ .{ .id = 2, .name = "mug2", .price = .{ .cents = 250 }, .note = null }, .{ .id = 3, .name = "pot", .price = .{ .cents = 300 }, .note = null } }).on_conflict(.{}).execute();
    const rows = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => .{ .id = g.id, .name = g.name, .price = g.price, .note = g.note })).to_list();
    try #expect(rows.len == 3 and rows[1].name == "mug2" and rows[1].price.cents == 250 and rows[1].note == null and rows[2].id == 3);
    // 按条件批量删：价格大于等于 250 的两行
    const floor = Money{ .cents = 250 };
    const n = try orm.query(gadgets.where(|g| => g.price >= floor).select(|g| => g.id)).delete();
    try #expect(n == 2);
    const left = try orm.query(gadgets.select(|g| => g.name)).to_list();
    try #expect(left.len == 1 and left[0] == "tea");
    // 按条件批量更新：价格小于 1000 的都把备注改成 "cheap"、价格改成 1
    _ = try orm.insert(Gadget).values(&.{ .{ .id = 10, .name = "a", .price = .{ .cents = 10 }, .note = null }, .{ .id = 11, .name = "b", .price = .{ .cents = 20 }, .note = null }, .{ .id = 12, .name = "c", .price = .{ .cents = 5000 }, .note = null } }).on_conflict(.{}).execute();
    const top = Money{ .cents = 1000 };
    const cheap: ?[]const u8 = "cheap";
    const changed = try orm.query(gadgets.where(|g| => g.price < top).select(|g| => g.id)).set(.{ .note = cheap, .price = Money{ .cents = 1 } });
    try #expect(changed == 3); // tea（100）、a、b
    const notes = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => .{ .id = g.id, .note = g.note, .price = g.price })).to_list();
    try #expect(notes.len == 4 and notes[0].note.! == "cheap" and notes[0].price.cents == 1 and notes[3].note == null and notes[3].price.cents == 5000);
    // 带 orderby / take：只动排在前面的几行（最贵的一行删掉；最便宜的两行改备注）
    const zero = Money{ .cents = 0 };
    try #expect(try orm.query((gadgets.where(|g| => g.price > zero).order_by_desc(|g| => g.price).select(|g| => g.id)).take(1)).delete() == 1);
    const after = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => g.id)).to_list();
    try #expect(after.len == 3 and after[2] == 11);
    const two: ?[]const u8 = "two";
    try #expect(try orm.query((gadgets.where(|g| => g.price > zero).order_by(|g| => g.id).select(|g| => g.id)).take(2)).set(.{ .note = two }) == 2);
    const tagged = try orm.query(gadgets.where(|g| => g.note == two).select(|g| => g.id)).to_list();
    try #expect(tagged.len == 2);
    // 没写 where：不加 all() 报错（少写一句条件不会删光、改光）；加了才是整张表
    if (orm.query(gadgets.select(|g| => g.id)).delete()) |_| try #expect(false) else |e| try #expect(e == error.no_where_condition);
    if (orm.query(gadgets.select(|g| => g.id)).set(.{ .note = cheap })) |_| try #expect(false) else |e| try #expect(e == error.no_where_condition);
    try #expect((try orm.query(gadgets.select(|g| => g.id)).to_list()).len == 3);
    try #expect(try orm.query((gadgets.select(|g| => g.id)).all()).set(.{ .note = cheap }) == 3);
    try #expect(try orm.query((gadgets.select(|g| => g.id)).all()).delete() == 3);
}

// 行为属性：@SoftDelete / @Version / @Default / @OnUpdate / @InsertOnly
fn clock() i64 {
    return 1700000000;
}

const Note = query.Entity(query.table("notes").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .author = col.text().insert_only(),
    .created = col.bigint().default(clock),
    .touched = col.bigint().on_update(clock),
    .rev = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
}));

test "行为属性：软删除读不到、乐观锁冲突返回 0 行、@Default / @OnUpdate / @InsertOnly" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table notes(id integer primary key autoincrement, title text, author text, created integer, touched integer, rev integer, deleted integer)");
    const orm = session(App, a, &db);
    const id1 = try orm.insert(Note).value(.{ .id = 0, .title = "one", .author = "ada", .created = 0, .touched = 0, .rev = 0, .deleted = false }).return_id();
    const id2 = try orm.insert(Note).value(.{ .id = 0, .title = "two", .author = "bob", .created = 77, .touched = 0, .rev = 0, .deleted = false }).return_id();
    const notes = query.SourceIn(App, Note){};
    // @Default：created 是 0 用函数的值、给了值用给的
    const made = try orm.query(notes.order_by(|n| => n.id).select(|n| => .{ .id = n.id, .created = n.created })).to_list();
    try #expect(made.len == 2 and made[0].created == 1700000000 and made[1].created == 77);
    // update：@InsertOnly 的 author 不改、@OnUpdate 的 touched 写函数的值、@Version 的 rev 加一
    try #expect((try orm.update(Note).entity(.{ .id = id1, .title = "one!", .author = "MALLORY", .created = 0, .touched = 0, .rev = 0, .deleted = false }).execute()) == 1);
    const after = (try orm.query(notes.where(|n| => n.id == id1).select(|n| => .{ .title = n.title, .author = n.author, .touched = n.touched, .rev = n.rev })).first()).!;
    try #expect(after.title == "one!" and after.author == "ada" and after.touched == 1700000000 and after.rev == 1);
    // 乐观锁：用旧版本（rev = 0）再改一次 → 没更新到行
    try #expect((try orm.update(Note).entity(.{ .id = id1, .title = "stale", .author = "", .created = 0, .touched = 0, .rev = 0, .deleted = false }).execute()) == 0);
    // 软删除：delete 不真删、读不到了
    try #expect((try orm.delete(Note).entity(.{ .id = id2, .title = "", .author = "", .created = 0, .touched = 0, .rev = 0, .deleted = false }).execute()) == 1);
    const live = try orm.query(notes.order_by(|n| => n.id).select(|n| => n.title)).to_list();
    try #expect(live.len == 1 and live[0] == "one!");
    var raw = try db.prepare("select count(*) from notes");
    defer raw.finalize();
    _ = try raw.step();
    try #expect((try raw.row(i64)) == 2); // 行还在表里
    // 真删
    try #expect((try orm.delete(Note).entity(.{ .id = id2, .title = "", .author = "", .created = 0, .touched = 0, .rev = 1, .deleted = false }).hard().execute()) == 1);
}

// 软删除的读侧：已删的行在 any / count 的子查询、嵌套投影、join、导航里都不算
const SPost = struct { @Pk id: i64, author_id: i64, title: []const u8, @SoftDelete gone: bool };

const SAuthor = struct {
    @Pk id: i64,
    name: []const u8,

    pub const relations = comptime .{
        .posts = has_many(SPost, .{ .to = &.{"author_id"} }),
        .all_posts = has_many(SPost, .{ .to = &.{"author_id"}, .skip_interceptors = &.{"softDelete"} }), // 关系上关掉：已删的也算
    };
};

test "软删除的读侧：any / count / 嵌套投影 / join 都只看没删的" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table s_authors(id integer primary key, name text)");
    try db.exec("create table s_posts(id integer primary key, author_id integer, title text, gone integer)");
    try db.exec("insert into s_authors values (1, 'ada'), (2, 'bob')");
    // ada：一篇没删一篇已删；bob：只有一篇已删
    try db.exec("insert into s_posts values (1, 1, 'live', 0), (2, 1, 'dead', 1), (3, 2, 'dead2', 1)");
    const authors = query.Source(SAuthor){};
    const posts = query.Source(SPost){};
    // 直接查：已删的读不到
    const orm = session(App, a, &db);
    const titles = try orm.query(posts.order_by(|p| => p.id).select(|p| => p.title)).to_list();
    try #expect(titles.len == 1 and titles[0] == "live");
    // count：ada 是 1、bob 是 0（已删的不算）
    const one = try orm.query(authors.where(|u| => u.posts.count() == 1).select(|u| => u.name)).to_list();
    try #expect(one.len == 1 and one[0] == "ada");
    const none = try orm.query(authors.where(|u| => u.posts.count() == 0).select(|u| => u.name)).to_list();
    try #expect(none.len == 1 and none[0] == "bob");
    // any：bob 没有没删的文章
    const has = try orm.query(authors.where(|u| => u.posts.any(|p| => p.title == "dead2")).select(|u| => u.name)).to_list();
    try #expect(has.len == 0);
    // join：已删的文章不参与
    const joined = try orm.query(authors.join(posts, |u, p| => u.id == p.author_id).order_by(|u, p| => p.id).select(|u, p| => .{ .name = u.name, .title = p.title })).to_list();
    try #expect(joined.len == 1 and joined[0].title == "live");
    // 回收站：with_deleted() 把已删的也读出来（条件、排序、take 照常）
    const all_posts = try orm.query((posts.order_by(|p| => p.id).select(|p| => p.title)).with_deleted()).to_list();
    try #expect(all_posts.len == 3 and all_posts[1] == "dead");
    const dead = try orm.query((posts.where(|p| => p.gone == true).order_by(|p| => p.id).select(|p| => p.title)).with_deleted().take(1)).to_list();
    try #expect(dead.len == 1 and dead[0] == "dead");
    const total = try orm.query((posts.select(|p| => p.id)).with_deleted()).count();
    try #expect(total == 3);
    // 嵌套投影：ada 的 posts 里只有没删的、bob 的是空
    const nested = try orm.query(authors.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .posts = u.posts.select(|p| => .{ .title = p.title }) })).to_list();
    try #expect(nested.len == 2 and nested[0].posts.items.len == 1 and nested[0].posts.items[0].title == "live" and nested[1].posts.items.len == 0);
    // 关系上关掉 softDelete：沿 all_posts 读时已删的也算（根表照常过滤）
    const two = try orm.query(authors.where(|u| => u.all_posts.count() == 2).select(|u| => u.name)).to_list();
    try #expect(two.len == 1 and two[0] == "ada");
    const everything = try orm.query(authors.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .posts = u.all_posts.select(|p| => .{ .title = p.title }) })).to_list();
    try #expect(everything[0].posts.items.len == 2 and everything[1].posts.items.len == 1);
    // 只在一张表上关：根表 posts.skipping("softDelete") 读到已删的；join 的那张表关掉，另一张照常
    const all3 = try orm.query(posts.skipping("softDelete").order_by(|p| => p.id).select(|p| => p.title)).to_list();
    try #expect(all3.len == 3 and all3[1] == "dead");
    const joined_all = try orm.query(authors.join(posts.skipping("softDelete"), |u, p| => u.id == p.author_id).order_by(|u, p| => p.id).select(|u, p| => .{ .name = u.name, .title = p.title })).to_list();
    try #expect(joined_all.len == 3 and joined_all[2].title == "dead2");
    const joined_live = try orm.query(authors.join(posts, |u, p| => u.id == p.author_id).select(|u, p| => .{ .name = u.name, .title = p.title })).to_list();
    try #expect(joined_live.len == 1);
}

const FnPerson = query.Entity(query.table("fn_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .nick = col.text().nullable(),
    .score = col.bigint(),
}));

test "LINQ：?? / if / % / 字符串和数的方法翻成 SQL（COALESCE、CASE、trim、len、lower、abs、least / greatest）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table fn_people(id integer primary key, name text, nick text, score integer)");
    try db.exec("insert into fn_people values (1, '  Ada ', null, -7), (2, 'Bob', 'bobby', 12), (3, 'Cy', null, 30)");
    const people = query.SourceIn(App, FnPerson){};
    const orm = session(App, a, &db);
    const rows = try orm.query(people.order_by(|p| => p.id).select(|p| => .{
        .shown = p.nick ?? p.name,
        .level = if (p.score >= 10) "high" else "low",
        .odd = p.score % 2,
        .clean = p.name.trim(),
        .bytes = p.name.len,
        .lower = p.name.to_lower_ascii(a),
        .dist = p.score.abs(),
        .capped = p.score.min(20),
        .floor = p.score.max(0),
    })).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].shown == "  Ada " and rows[1].shown == "bobby");
    try #expect(rows[0].level == "low" and rows[2].level == "high");
    try #expect(rows[1].odd == 0 and rows[2].odd == 0);
    try #expect(rows[0].clean == "Ada" and rows[0].bytes == 6 and rows[1].lower == "bob");
    try #expect(rows[0].dist == 7 and rows[2].capped == 20 and rows[0].floor == 0);
    // 条件里也能用
    const trimmed = try orm.query(people.where(|p| => p.name.trim() == "Ada").select(|p| => p.id)).to_list();
    try #expect(trimmed.len == 1 and trimmed[0] == 1);
    // 不分大小写地找：先转小写再 contains（lower(name) LIKE '%bob%'）；LIKE 的通配符照字面找
    const ci = try orm.query(people.where(|p| => p.name.to_lower_ascii(a).contains("bob")).select(|p| => p.id)).to_list();
    try #expect(ci.len == 1 and ci[0] == 2);
    try #expect((try orm.query(people.where(|p| => p.name.contains("%")).select(|p| => p.id)).to_list()).len == 0);
    // 截取（按字符，从 0 数、左闭右开，同 s[i..j]）和拼接（fmt.alloc_print 的插值）
    const cut = try orm.query(people.order_by(|p| => p.id).select(|p| => .{ .head = p.name[0..2], .rest = p.name[1..], .label = fmt.alloc_print(a, $"{p.name}#{p.id}!") })).to_list();
    try #expect(cut[1].head == "Bo" and cut[1].rest == "ob" and cut[1].label == "Bob#2!" and cut[2].label == "Cy#3!");
    const by_head = try orm.query(people.where(|p| => p.name[0..1] == "C").select(|p| => p.id)).to_list();
    try #expect(by_head.len == 1 and by_head[0] == 3);
    const mid = try orm.query(people.where(|p| => (if (p.nick == null) 0 else 1) == 1).select(|p| => p.id)).to_list();
    try #expect(mid.len == 1 and mid[0] == 2);
}

const WinPost = query.Entity(query.table("win_posts").fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text(), .amount = col.float() }));

test "窗口函数：row_number、累计的 sum、lag、count（query.win，照 easy-query-ts 的用例）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table win_posts(id integer primary key, user_id integer, title text, amount real)");
    try db.exec("insert into win_posts values (1, 1, 'orm tips', 10.5), (2, 1, 'sql 100%', 2000), (3, 2, 'orm_v2', 1.25), (4, 2, 'last', 3)");
    const posts = query.Source(WinPost){};
    const orm = session(App, a, &db);
    const rows = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .id = p.id,
        .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.id)),
        .running = win.sum(p.amount, win.over().partition_by(p.user_id).order_by(p.id)),
        .prev = win.lag(p.title, win.over().order_by(p.id)),
        .total = win.count(win.over()),
    })).to_list();
    try #expect(rows.len == 4);
    try #expect(rows[0].rn == 2 and rows[1].rn == 1 and rows[2].rn == 2 and rows[3].rn == 1);
    try #expect(rows[0].running == 10.5 and rows[1].running == 2010.5 and rows[2].running == 1.25 and rows[3].running == 4.25);
    try #expect(rows[0].prev == null and rows[1].prev.! == "orm tips" and rows[3].prev.! == "orm_v2");
    try #expect(rows[0].total == 4 and rows[3].total == 4);
    // 一行一行读（游标是流式的）
    var st = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{ .id = p.id, .title = p.title })).stream();
    defer st.deinit();
    var n: usize = 0;
    var ids: i64 = 0;
    while (try st.next()) |r| {
        n += 1;
        ids += r.id;
        if (n == 1) try #expect(r.title == "orm tips");
    }
    try #expect(n == 4 and ids == 10);
    // QUALIFY：窗口函数的结果放进派生表再过滤、数、分页；派生表里的 take 在外层排序之前生效
    const by_amount = posts.select(|p| => .{ .id = p.id, .user_id = p.user_id, .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.amount)) });
    const best = try orm.query(by_amount.where(|t| => t.rn == 1).order_by(|t| => t.id).select(|t| => t.id)).to_list();
    try #expect(best.len == 2 and best[0] == 2 and best[1] == 4);
    try #expect(try orm.query(by_amount.where(|t| => t.rn == 1).select(|t| => t.id)).count() == 2);
    const ranked_page = try orm.query(by_amount.order_by(|t| => t.id).select(|t| => t.id)).page(2, 3);
    try #expect(ranked_page.total == 4 and ranked_page.rows.len == 1 and ranked_page.rows[0] == 4);
    const first_two = try orm.query((posts.order_by(|p| => p.id).select(|p| => .{ .id = p.id })).take(2).order_by_desc(|t| => t.id).select(|t| => t.id)).to_list();
    try #expect(first_two.len == 2 and first_two[0] == 2 and first_two[1] == 1);
    // 聚合和 take / skip 一起：报错（不悄悄数全部）；要的话先当源再聚合
    if (orm.query((posts.order_by(|p| => p.id).select(|p| => p.id)).take(2)).count()) |_| try #expect(false) else |e| try #expect(e == error.aggregate_with_limit);
    try #expect(try orm.query((posts.order_by(|p| => p.id).select(|p| => .{ .id = p.id })).take(2).select(|x| => x.id)).count() == 2);
    // CTE：起了名字的查询（WITH），一个建在另一个上面；递归的（WITH RECURSIVE）也能和实体 join
    const big_cte = try (posts.where(|p| => p.amount > 1.0).select(|p| => .{ .user_id = p.user_id, .amount = p.amount })).cte(a, "big");
    const totals = try (big_cte.group_by(|b| => b.user_id).select(|g| => .{ .user_id = g.key, .total = g.sum(|x| => x.amount) })).cte(a, "totals");
    const tot = try orm.query(totals.order_by(|t| => t.user_id).select(|t| => .{ .user_id = t.user_id, .total = t.total })).to_list();
    try #expect(tot.len == 2 and tot[0].total.! == 2010.5 and tot[1].total.! == 4.25);
    const seq = try query.recursive(a, "seq", posts.where(|p| => p.id == 1).select(|p| => .{ .n = p.id }), |s| => s.where(|x| => x.n < 5).select(|x| => .{ .n = x.n + 1 }));
    const ns = try orm.query(seq.order_by(|s| => s.n).select(|s| => s.n)).to_list();
    try #expect(ns.len == 5 and ns[0] == 1 and ns[4] == 5);
    const hit = try orm.query(posts.join(seq, |p, s| => p.id == s.n).order_by(|p, s| => p.id).select(|p, s| => p.id)).to_list();
    try #expect(hit.len == 4);
    // 多列的分组键：g.key.u、g.key.big 一列一列地取
    const by2 = try orm.query(posts.group_by(|p| => .{ .u = p.user_id, .big = p.amount > 100.0 }).order_by(|g| => g.key.u).then_by(|g| => g.key.big).select(|g| => .{ .u = g.key.u, .big = g.key.big, .n = g.count() })).to_list();
    try #expect(by2.len == 3 and by2[0].u == 1 and !by2[0].big and by2[1].big and by2[2].u == 2 and by2[2].n == 2);
    // SQLite 没有 ROLLUP / CUBE：报错
    if (orm.query(posts.group_by(|p| => grouping.rollup(.{ .u = p.user_id })).select(|g| => .{ .u = g.key.u, .n = g.count() })).to_list()) |_| try #expect(false) else |_| {}
    // 分页带总行数：第 2 页每页 3 行只剩 1 行；超出最后一页是空的；分组的总数数的是组（包成派生表）；去重的也是
    const pg = try orm.query(posts.where(|p| => p.id > 0).order_by(|p| => p.id).select(|p| => p.id)).page(2, 3);
    try #expect(pg.total == 4 and pg.rows.len == 1 and pg.rows[0] == 4);
    const past = try orm.query(posts.order_by(|p| => p.id).select(|p| => p.id)).page(3, 3);
    try #expect(past.total == 4 and past.rows.len == 0);
    const groups = try orm.query(posts.group_by(|p| => p.user_id).order_by(|g| => g.key).select(|g| => .{ .user = g.key, .n = g.count() })).page(1, 1);
    try #expect(groups.total == 2 and groups.rows.len == 1 and groups.rows[0].user == 1 and groups.rows[0].n == 2);
    const users = try orm.query((posts.order_by(|p| => p.user_id).select(|p| => p.user_id)).distinct_rows()).page(1, 10);
    try #expect(users.total == 2 and users.rows.len == 2);
    if (orm.query(posts.select(|p| => p.id)).page(0, 3)) |_| try #expect(false) else |e| try #expect(e == error.page_out_of_range);
    // 查询计划：方言的 EXPLAIN，拆成一行一行的文字（全表扫描）
    const plan_lines = try orm.query(posts.where(|p| => p.amount > 1.0).select(|p| => p.title)).explain();
    var scans = false;
    for line in plan_lines {
        if (line.contains("SCAN")) scans = true;
    }
    try #expect(plan_lines.len > 0 and scans);
    // 框：前一行到当前行的和、当前行到最后的和
    const framed = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .moving = win.sum(p.amount, win.over().order_by(p.id).rows(.{ .preceding = 1 }, .current_row)),
        .rest = win.sum(p.amount, win.over().order_by(p.id).rows(.current_row, .unbounded_following)),
    })).to_list();
    try #expect(framed[0].moving == 10.5 and framed[1].moving == 2010.5 and framed[2].moving == 2001.25 and framed[3].moving == 4.25);
    try #expect(framed[0].rest == 2014.75 and framed[2].rest == 4.25 and framed[3].rest == 3);
    // 第一行、最后一行的值（最后一行要框到分区的末尾）
    const ends = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .first = win.first_value(p.title, win.over().partition_by(p.user_id).order_by(p.id)),
        .last = win.last_value(p.title, win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .unbounded_following)),
    })).to_list();
    try #expect(ends[0].first == "orm tips" and ends[1].first == "orm tips" and ends[0].last == "sql 100%" and ends[2].last == "last");
    // 框里第 n 行的值（没有那么多行是 null）
    const nths = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .second = win.nth_value(p.title, 2, win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .unbounded_following)),
        .third = win.nth_value(p.title, 3, win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .unbounded_following)),
    })).to_list();
    try #expect(nths[0].second.! == "sql 100%" and nths[2].second.! == "last" and nths[0].third == null);
    // 查询值当数据源（派生表）：每个用户最新的一篇
    const ranked = posts.select(|p| => .{ .id = p.id, .user_id = p.user_id, .title = p.title, .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.id)) });
    const latest = try orm.query(ranked.where(|t| => t.rn == 1).order_by(|t| => t.user_id).select(|t| => t.title)).to_list();
    try #expect(latest.len == 2 and latest[0] == "sql 100%" and latest[1] == "last");
    // 直接写在 from 里，内外两层都有参数
    const min_amount: f64 = 2;
    const top: i64 = 1;
    const big = try orm.query((posts.where(|p| => p.amount >= min_amount).select(|p| => .{ .id = p.id, .amount = p.amount })).where(|t| => t.id > top).order_by(|t| => t.id).select(|t| => t.id)).to_list();
    try #expect(big.len == 2 and big[0] == 2 and big[1] == 4);
    // 去重：两个用户；去重以后数一数、加一加（派生表）
    const uids = try orm.query((posts.order_by(|p| => p.user_id).select(|p| => p.user_id)).distinct_rows()).to_list();
    try #expect(uids.len == 2 and uids[0] == 1 and uids[1] == 2);
    try #expect(try orm.query((posts.select(|p| => p.user_id)).distinct_rows()).count() == 2);
    try #expect((try orm.query((posts.select(|p| => p.user_id)).distinct_rows()).sum()).! == 3);
    if (orm.query((posts.select(|p| => p.id)).for_share()).to_list()) |_| try #expect(false) else |e| try #expect(e == error.unsupported);
}

// 可复用的条件（设计文档 5.3）：体只是一句 return 的函数，查询里调它时内联翻成 SQL
fn at_least(row: $R, min: i64) bool {
    comptime {
        if (!#has_field(R, "total")) #compile_error("at_least needs a total field");
    }
    return row.total >= min;
}

fn of_user(row: $R, id: i64) bool {
    return row.user_id == id and at_least_one(row);
}

fn at_least_one(row: $R) bool {
    return row.total > 0;
}

test "LINQ：where 里调用户的函数（体是一句 return 的内联成 SQL；实参可以是变量）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into orders(user_id, total) values (1, 10), (1, 20), (1, 5), (2, 7), (3, 50), (3, 1)");
    const orders = query.Source(Order){};
    const floor: i64 = 10;
    const orm = session(App, a, &db);
    const big = try orm.query(orders.where(|o| => at_least(o, floor)).order_by(|o| => o.total).select(|o| => o.total)).to_list();
    try #expect(big.len == 3 and big[0] == 10 and big[2] == 50);
    const mine = try orm.query(orders.where(|o| => of_user(o, 3)).order_by(|o| => o.total).select(|o| => o.total)).to_list();
    try #expect(mine.len == 2 and mine[0] == 1 and mine[1] == 50);
}

const ScopedOrder = query.Entity(query.table("scoped_orders").fields(.{
    .id = col.bigint().pk().auto(),
    .tenant_id = col.bigint(),
    .dept = col.bigint(),
    .total = col.bigint(),
    .deleted_by = col.text().nullable(),
}));

// 自己写的拦截器：只看某个部门（默认关着，use_interceptor 才生效）
const DeptScope = struct {
    dept: i64,
    pub fn name(self: *DeptScope) []const u8 {
        _ = self;
        return "dept";
    }
    pub fn enabled(self: *DeptScope) bool {
        _ = self;
        return false;
    }
    pub fn filter(self: *DeptScope, f: *query.Filter) void {
        f.eq("dept", .{ .int = self.dept });
    }
};

// 自己写的拦截器：删除改成记下删除人（逻辑删除），读时过滤掉删了的；写入后记一笔审计
const Audit = struct {
    who: []const u8,
    log: [16]u64 = undefined,
    n: usize = 0,
    pub fn name(self: *Audit) []const u8 {
        _ = self;
        return "audit";
    }
    pub fn filter(self: *Audit, f: *query.Filter) void {
        _ = self;
        if (f.kind == .select) {
            if (f.col("deleted_by")) |c| f.add(query.is_null(f.a, c));
        }
    }
    pub fn delete_as(self: *Audit, set: *query.Values) void {
        set.set("deleted_by", .{ .text = self.who });
    }
    pub fn after_write(self: *Audit, ev: *const query.WriteEvent) !void {
        if (self.n < 16) {
            self.log[self.n] = ev.affected;
            self.n += 1;
        }
    }
};

test "拦截器：租户（受保护）、自己写的条件和逻辑删除、审计；会话和语句上的开关" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table scoped_orders(id integer primary key, tenant_id integer, dept integer, total integer, deleted_by text)");
    try db.exec("insert into scoped_orders(tenant_id, dept, total) values (1, 7, 10), (1, 8, 20), (2, 7, 30), (2, 8, 40)");
    const orders = query.SourceIn(App, ScopedOrder){};
    var tenant = query.Tenant{ .field = "tenant_id", .value = .{ .int = 1 } };
    var dept = DeptScope{ .dept = 7 };
    var audit = Audit{ .who = "ada" };
    const ics = [_]query.Interceptor{ &tenant as query.Interceptor, &dept as query.Interceptor, &audit as query.Interceptor };
    const t1 = session(App, a, &db, .{ .interceptors = ics[0..] });
    const mine = try t1.query(orders.order_by(|o| => o.total).select(|o| => o.total)).to_list();
    try #expect(mine.len == 2 and mine[0] == 10 and mine[1] == 20);
    // 默认关着的 dept：语句上打开
    const d7 = try t1.query((orders.select(|o| => o.total)).use_interceptor("dept")).to_list();
    try #expect(d7.len == 1 and d7[0] == 10);
    // 全关：受保护的租户还在
    const quiet = t1.with_interceptors(query.Toggle.skip_all());
    const all_off = try quiet.query(orders.select(|o| => o.total)).to_list();
    try #expect(all_off.len == 2);
    // 按名字关租户：所有租户的
    const every = try t1.query((orders.select(|o| => o.total)).no_interceptor("tenant")).to_list();
    try #expect(every.len == 4);
    // insert：租户用会话的（行里写的不算）
    _ = try t1.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 99, .dept = 7, .total = 5 }}).execute();
    try #expect((try t1.query(orders.select(|o| => o.total)).to_list()).len == 3);
    // 按主键改、删别的租户的行：碰不到
    const theirs = ScopedOrder{ .id = 3, .tenant_id = 2, .dept = 7, .total = 0 };
    try #expect(try t1.update(ScopedOrder).entity(theirs).execute() == 0);
    try #expect(try t1.delete(ScopedOrder).entity(theirs).execute() == 0);
    // 删除改成记删除人；读不到了，关掉 audit 能读到
    const first = (try t1.query(orders.where(|o| => o.total == 10).select(|o| => o)).to_list())[0];
    try #expect(try t1.delete(ScopedOrder).entity(first).execute() == 1);
    try #expect((try t1.query(orders.select(|o| => o.total)).to_list()).len == 2);
    const gone = try t1.query((orders.where(|o| => o.total == 10).select(|o| => o)).no_interceptor("audit")).to_list();
    try #expect(gone.len == 1 and gone[0].deleted_by.! == "ada");
    // 按条件：只改本租户的
    try #expect(try t1.query(orders.where(|o| => o.total > 15).select(|o| => o)).set(.{ .total = 0 as i64 }) == 1);
    // 审计：insert 1、update 0、delete 0、delete 1、update_where 1
    try #expect(audit.n == 5 and audit.log[0] == 1 and audit.log[3] == 1 and audit.log[4] == 1);
    // 没有这个名字的拦截器：报错
    const orm = session(App, a, &db);
    if (t1.query((orders.select(|o| => o.total)).no_interceptor("tenat")).to_list()) |_| try #expect(false) else |e| try #expect(e == error.unknown_interceptor);
    // 不经会话：没有拦截器，所有租户
    try #expect((try orm.query(orders.select(|o| => o.total)).to_list()).len == 5);
}

// 审计：要改之前的整行，记下“哪一列从什么改成了什么”
const Changes = struct {
    total_before: i64 = -1,
    total_after: i64 = -1,
    before_rows: usize = 0, // 按条件改时改之前的行数
    inserted: usize = 0,
    deleted_soft: bool = false,
    pub fn name(self: *Changes) []const u8 {
        _ = self;
        return "changes";
    }
    pub fn wants_before(self: *Changes) bool {
        _ = self;
        return true;
    }
    pub fn after_write(self: *Changes, ev: *const query.WriteEvent) !void {
        switch (ev.kind) {
            .insert => self.inserted += ev.values.len,
            .update => {
                self.before_rows = ev.before.len;
                if (ev.before.len == 1) self.total_before = ev.before[0].get("total").!.int;
                if (ev.get(0, "total")) |v| self.total_after = v.int; // 按条件改的只带改了的列
            },
            .delete => self.deleted_soft = ev.soft and ev.get(0, "deleted_by") != null,
        }
    }
};

test "拦截器：after_write 拿到写了什么（明文）和改之前的整行" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table scoped_orders(id integer primary key, tenant_id integer, dept integer, total integer, deleted_by text)");
    const orders = query.SourceIn(App, ScopedOrder){};
    var ch = Changes{};
    var mark = Audit{ .who = "bob" };
    const ics = [_]query.Interceptor{ &ch as query.Interceptor, &mark as query.Interceptor };
    const s = session(App, a, &db, .{ .interceptors = ics[0..] });
    _ = try s.insert(ScopedOrder).values(&.{ .{ .id = 0, .tenant_id = 1, .dept = 1, .total = 10 }, .{ .id = 0, .tenant_id = 1, .dept = 1, .total = 20 } }).execute();
    try #expect(ch.inserted == 2);
    var row = (try s.query(orders.where(|o| => o.total == 10).select(|o| => o)).to_list())[0];
    row.total = 15;
    try #expect(try s.update(ScopedOrder).entity(row).execute() == 1);
    try #expect(ch.total_before == 10 and ch.total_after == 15);
    try #expect(try s.delete(ScopedOrder).entity(row).execute() == 1);
    try #expect(ch.deleted_soft);
    // 按条件改：改之前的整行也交给要的拦截器——和改的语句一样展开拦截器的条件（这里 Audit 只过滤读：逻辑删除了的那行也改到了，也在改之前的行里）
    try #expect(try s.query(orders.where(|o| => o.total > 0).select(|o| => o.id)).set(.{ .dept = 2 as i64 }) == 2);
    try #expect(ch.before_rows == 2);
}

// 写入以后登记“提交以后才做”：数一下真正做了几次
const Notify = struct {
    a: mem.Allocator,
    sent: *u32,
    pub fn name(self: *Notify) []const u8 {
        _ = self;
        return "notify";
    }
    pub fn after_write(self: *Notify, ev: *const query.WriteEvent) !void {
        const sent = self.sent;
        try ev.after_commit(#fn_box(self.a, [sent] || => {
            sent.* += 1;
        }));
    }
};

test "事务：提交、回滚、savepoint 只回到自己、提交以后 / 回滚以后要做的事、拦截器登记的提交以后的事、lock" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table scoped_orders(id integer primary key, tenant_id integer, dept integer, total integer, deleted_by text)");
    const orders = query.SourceIn(App, ScopedOrder){};
    var sent: u32 = 0;
    var notify = Notify{ .a, .sent = &sent };
    const ics = [_]query.Interceptor{&notify as query.Interceptor};
    const db_s = session(App, a, &db, .{ .interceptors = ics[0..] });
    var committed: u32 = 0;
    var rolled: u32 = 0;
    const pc = &committed;
    const pr = &rolled;
    // 提交：写进去了；提交以后做的事做了，回滚以后的没做；拦截器登记的也在提交以后才做
    var tx1 = try db_s.begin(.{});
    defer tx1.rollback();
    _ = try tx1.session.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 1, .dept = 1, .total = 10 }}).execute();
    tx1.after_commit(#fn_box(a, [pc] || => {
        pc.* += 1;
    }));
    tx1.after_rollback(#fn_box(a, [pr] || => {
        pr.* += 1;
    }));
    try #expect(sent == 0);
    try tx1.commit();
    try #expect(committed == 1 and rolled == 0 and sent == 1);
    try #expect((try db_s.query(orders.select(|o| => o.total)).to_list()).len == 1);
    // 已经在事务里再 begin：报错（嵌套用 savepoint）
    if (tx1.session.begin(.{})) |_| try #expect(false) else |e| try #expect(e == error.already_in_transaction);
    // 回滚：没写进去；回滚以后的做了，提交以后的、拦截器登记的没做
    var tx2 = try db_s.begin(.{});
    _ = try tx2.session.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 1, .dept = 1, .total = 20 }}).execute();
    tx2.after_commit(#fn_box(a, [pc] || => {
        pc.* += 1;
    }));
    tx2.after_rollback(#fn_box(a, [pr] || => {
        pr.* += 1;
    }));
    tx2.rollback();
    tx2.rollback(); // 第二次什么也不做
    try #expect(committed == 1 and rolled == 1 and sent == 1);
    try #expect((try db_s.query(orders.select(|o| => o.total)).to_list()).len == 1);
    if (tx2.commit()) |_| try #expect(false) else |e| try #expect(e == error.tx_closed);
    // savepoint：回滚只回到它（它登记的提交以后的事也不做），外层提交了
    var tx3 = try db_s.begin(.{});
    defer tx3.rollback();
    _ = try tx3.session.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 1, .dept = 1, .total = 30 }}).execute();
    var sp = try tx3.savepoint();
    _ = try sp.session.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 1, .dept = 1, .total = 40 }}).execute();
    sp.rollback();
    var sp2 = try tx3.savepoint();
    _ = try sp2.session.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 1, .dept = 1, .total = 50 }}).execute();
    try sp2.commit(); // RELEASE：登记的事交给外层，外层提交以后才做
    try #expect(sent == 1);
    // lock：在的行 true、不在的 false（SQLite 把主键写回自己）
    try #expect(try tx3.lock(ScopedOrder, 1));
    try #expect(!try tx3.lock(ScopedOrder, 999));
    try tx3.commit();
    try #expect(sent == 3); // tx3 的 30 和 sp2 的 50；sp 回滚了的 40 不算
    const totals = try db_s.query(orders.order_by(|o| => o.total).select(|o| => o.total)).to_list();
    try #expect(totals.len == 3 and totals[1] == 30 and totals[2] == 50);
}

const RetDoc = query.Entity(query.table("ret_docs").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .status = col.text().auto(), // 库里的默认值
    .created = col.bigint().default(clock),
}));

test "insert_returning：读回整行（自增主键、库里的默认值、@Default 的值）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table ret_docs(id integer primary key, title text, status text not null default 'draft', created integer)");
    const orm = session(App, a, &db);
    const d1 = try orm.insert(RetDoc).value(.{ .id = 0, .title = "t", .status = "", .created = 0 }).return_entity();
    try #expect(d1.id == 1 and d1.title == "t" and d1.status == "draft" and d1.created == 1700000000);
    const d2 = try orm.insert(RetDoc).value(.{ .id = 0, .title = "u", .status = "", .created = 5 }).return_entity();
    try #expect(d2.id == 2 and d2.created == 5);
}

const UpUser = query.Entity(query.table("up_users").fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.bigint() }));

test "upsert 的选项：merge 指定字段、ignore、only_if_newer（照 easy-query-ts 的用例）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table up_users(id integer primary key, name text, age integer)");
    const users = query.Source(UpUser){};
    const orm = session(App, a, &db);
    _ = try orm.insert(UpUser).values(&.{ .{ .id = 1, .name = "alice", .age = 30 }, .{ .id = 2, .name = "bob", .age = 40 } }).on_conflict(.{}).execute();
    // merge 指定的字段：只改 name，age 不动
    _ = try orm.insert(UpUser).values(&.{.{ .id = 1, .name = "alice2", .age = 99 }}).on_conflict(.{ .merge = &.{"name"} }).execute();
    // ignore：冲突就什么也不做
    _ = try orm.insert(UpUser).values(&.{.{ .id = 2, .name = "ignored", .age = 1 }}).on_conflict(.{ .ignore = true }).execute();
    const after = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .age = u.age })).to_list();
    try #expect(after[0].name == "alice2" and after[0].age == 30 and after[1].name == "bob" and after[1].age == 40);
    // only_if_newer：新行的 age 不比现有的大就不改
    _ = try orm.insert(UpUser).values(&.{.{ .id = 1, .name = "older", .age = 20 }}).on_conflict(.{ .only_if_newer = "age" }).execute();
    _ = try orm.insert(UpUser).values(&.{.{ .id = 2, .name = "bob2", .age = 41 }}).on_conflict(.{ .only_if_newer = "age" }).execute();
    const last = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .age = u.age })).to_list();
    try #expect(last[0].name == "alice2" and last[0].age == 30 and last[1].name == "bob2" and last[1].age == 41);
    // update_many：同一组列合成一条语句改几行
    const many = [_]UpUser{ .{ .id = 1, .name = "m1", .age = 50 }, .{ .id = 2, .name = "m2", .age = 60 } };
    try #expect(try orm.update(UpUser).entities(many[0..]).execute() == 2);
    const after_many = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .age = u.age })).to_list();
    try #expect(after_many[0].name == "m1" and after_many[0].age == 50 and after_many[1].name == "m2" and after_many[1].age == 60);
    // SQLite 没有行锁：for_update 报错（不悄悄当普通查询）
    if (orm.query((users.select(|u| => u.id)).for_update()).to_list()) |_| try #expect(false) else |e| try #expect(e == error.unsupported);
    const rest = try orm.query((users.order_by(|u| => u.id).select(|u| => u.id)).skip(1)).to_list();
    try #expect(rest.len == 1 and rest[0] == 2);
}

const SvPost = query.Entity(query.table("sv_posts").fields(.{ .id = col.bigint().pk().auto(), .user_id = col.bigint().nullable(), .title = col.text(), .amount = col.bigint() }));

const SvUser = query.Entity(query.table("sv_users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
}));

test "save：父行和子行一起存（新的读回主键、子行外键跟上）、按主键 / 业务键对上、删掉 / 断开 / 留着列表里没有的、出错整个回滚" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table sv_users(id integer primary key, name text)");
    try db.exec("create table sv_posts(id integer primary key, user_id integer, title text unique, amount integer)");
    const posts = query.Source(SvPost){};
    // 新的父行：插进去、读回主键，子行的 user_id 跟上
    const kids = [_]SvPost{ .{ .id = 0, .user_id = null, .title = "p1", .amount = 1 }, .{ .id = 0, .user_id = null, .title = "p2", .amount = 2 } };
    const orm = session(App, a, &db);
    const r1 = try orm.save(SvUser, .{ .id = 0, .name = "dave" }, .posts, kids[0..], .{});
    try #expect(r1.parent.id != 0 and r1.children.len == 2 and r1.children[0].user_id.! == r1.parent.id and r1.children[1].id != 0);
    const uid = r1.parent.id;
    // 按主键对上：改 p1，p2 不在列表里，删掉
    const keep1 = [_]SvPost{.{ .id = r1.children[0].id, .user_id = null, .title = "p1x", .amount = 10 }};
    _ = try orm.save(SvUser, .{ .id = uid, .name = "dave2" }, .posts, keep1[0..], .{ .removed = .delete });
    const t1 = try orm.query(posts.where(|p| => p.user_id == uid).order_by(|p| => p.id).select(|p| => p.title)).to_list();
    try #expect(t1.len == 1 and t1[0] == "p1x");
    // 按业务键（title）对上：p1x 改金额、fresh 是新的；列表里没有的留着
    const by_title = [_]SvPost{ .{ .id = 0, .user_id = null, .title = "fresh", .amount = 5 }, .{ .id = 0, .user_id = null, .title = "p1x", .amount = 99 } };
    _ = try orm.save(SvUser, .{ .id = uid, .name = "dave2" }, .posts, by_title[0..], .{ .key = "title" });
    const t2 = try orm.query(posts.where(|p| => p.user_id == uid).order_by(|p| => p.title).select(|p| => .{ .title = p.title, .amount = p.amount })).to_list();
    try #expect(t2.len == 2 and t2[0].title == "fresh" and t2[1].title == "p1x" and t2[1].amount == 99);
    // 断开：列表里只有 fresh，p1x 的 user_id 写成 NULL（行还在）
    const only_fresh = [_]SvPost{.{ .id = 0, .user_id = null, .title = "fresh", .amount = 6 }};
    _ = try orm.save(SvUser, .{ .id = uid, .name = "dave2" }, .posts, only_fresh[0..], .{ .key = "title", .removed = .unlink });
    const t3 = try orm.query(posts.where(|p| => p.title == "p1x").select(|p| => .{ .user_id = p.user_id })).to_list();
    try #expect(t3.len == 1 and t3[0].user_id == null);
    // 出错（title 唯一，两个子行重名）：整个回滚，父行也没插进去
    const users = query.SourceIn(App, SvUser){};
    const dup = [_]SvPost{ .{ .id = 0, .user_id = null, .title = "same", .amount = 1 }, .{ .id = 0, .user_id = null, .title = "same", .amount = 2 } };
    if (orm.save(SvUser, .{ .id = 0, .name = "eve" }, .posts, dup[0..], .{})) |_| try #expect(false) else |_| {}
    try #expect((try orm.query(users.where(|u| => u.name == "eve").select(|u| => u.id)).to_list()).len == 0);
}

const Stamp = query.Entity(query.table("stamps").fields(.{ .id = col.bigint().pk(), .at = col.of(time.DateTime) }));

const TruncDay = query.Entity(query.table("trunc_days").fields(.{ .id = col.bigint().pk(), .title = col.text(), .day = col.of(time.Date) }));

test "日期截断：query.dates 的 trunc_date / trunc（年、季度、月、周、日、小时）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table trunc_days(id integer primary key, title text, day text)");
    try db.exec("insert into trunc_days values (1, 'launch', '2026-12-20'), (2, 'review', '2027-02-25')");
    try db.exec("create table stamps(id integer primary key, at text)");
    try db.exec("insert into stamps values (1, '2026-01-02T03:04:05Z')");
    const days_q = query.Source(TruncDay){};
    // 2026-12-20 是星期日、2027-02-25 是星期四
    const orm = session(App, a, &db);
    const r = try orm.query(days_q.order_by(|e| => e.day).select(|e| => .{
        .y = dates.trunc_date(e.day, .year),
        .q = dates.trunc_date(e.day, .quarter),
        .m = dates.trunc_date(e.day, .month),
        .w = dates.trunc_date(e.day, .week),
        .d = dates.trunc_date(e.day, .day),
    })).to_list();
    try #expect(r[0].y.month == 1 and r[0].y.day == 1 and r[0].q.month == 10 and r[1].q.month == 1 and r[0].m.day == 1);
    try #expect(r[0].w.month == 12 and r[0].w.day == 14 and r[1].w.month == 2 and r[1].w.day == 22 and r[1].d.day == 25);
    // 和内存里算的一样
    const mem_w = dates.trunc_date(.{ .year = 2026, .month = 12, .day = 20 }, .week);
    try #expect(mem_w.day == r[0].w.day);
    const dec = time.Date{ .year = 2026, .month = 12, .day = 1 };
    const in_dec = try orm.query(days_q.where(|e| => dates.trunc_date(e.day, .month) == dec).select(|e| => e.title)).to_list();
    try #expect(in_dec.len == 1 and in_dec[0] == "launch");
    // DateTime：截到月、到小时
    const stamps = query.Source(Stamp){};
    const s = try orm.query(stamps.select(|x| => .{ .m = dates.trunc(x.at, .month), .h = dates.trunc(x.at, .hour) })).to_list();
    try #expect(s.len == 1 and s[0].m.month == 1 and s[0].m.day == 1 and s[0].m.hour == 0 and s[0].h.hour == 3 and s[0].h.minute == 0 and s[0].h.day == 2);
}

const NsUser = query.Entity(query.table("ns_users").fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.bigint().nullable() }));

test "空值也能比的相等：query.nulls 的 same（IS / IS NOT DISTINCT FROM / <=>）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table ns_users(id integer primary key, name text, age integer)");
    try db.exec("insert into ns_users values (1, 'alice', 30), (2, 'bob', null), (3, 'carol', 25)");
    const users = query.Source(NsUser){};
    const none: ?i64 = null;
    const orm = session(App, a, &db);
    const n1 = try orm.query(users.where(|u| => nulls.same(u.age, none)).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(n1.len == 1 and n1[0] == "bob");
    const thirty: ?i64 = 30;
    const n2 = try orm.query(users.where(|u| => nulls.same(u.age, thirty)).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(n2.len == 1 and n2[0] == "alice");
    // 和自己比：same 连 NULL 也相等；普通的 == 碰到 NULL 得不到 bob
    const n3 = try orm.query(users.where(|u| => nulls.same(u.age, u.age)).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(n3.len == 3);
    const n4 = try orm.query(users.where(|u| => u.age == u.age).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(n4.len == 2 and n4[1] == "carol");
    // x in 切片（运行时的一串值，渲染时展开成几个占位符）、not in、空的；x in 区间
    const want = [_]i64{ 1, 3 };
    const picked = try orm.query(users.where(|u| => u.id in want[0..]).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(picked.len == 2 and picked[0] == "alice" and picked[1] == "carol");
    const rest = try orm.query(users.where(|u| => u.id not in want[0..]).select(|u| => u.name)).to_list();
    try #expect(rest.len == 1 and rest[0] == "bob");
    const empty: []const i64 = &.{};
    try #expect((try orm.query(users.where(|u| => u.id in empty).select(|u| => u.id)).to_list()).len == 0);
    try #expect((try orm.query(users.where(|u| => u.id in [2..3]).order_by(|u| => u.id).select(|u| => u.id)).to_list()).len == 2);
    const half = try orm.query(users.where(|u| => u.id in [1..3)).order_by(|u| => u.id).select(|u| => u.id)).to_list();
    try #expect(half.len == 2 and half[1] == 2);
    // UNION ALL / UNION：两条查询的成员各带自己的参数；成员里有 orderby 报错
    const first_id: i64 = 1;
    const from_id: i64 = 2;
    const one = users.where(|u| => u.id == first_id).select(|u| => .{ .name = u.name });
    const later = users.where(|u| => u.id >= from_id).select(|u| => .{ .name = u.name });
    const both = try orm.query(one.union_all(later)).to_list();
    try #expect(both.len == 3);
    try #expect((try orm.query(one.union_all(one)).to_list()).len == 2);
    const once = try orm.query(one.union_distinct(one)).to_list();
    try #expect(once.len == 1 and once[0].name == "alice");
    const sorted = users.order_by(|u| => u.id).select(|u| => .{ .name = u.name });
    if (orm.query(sorted.union_all(later)).to_list()) |_| try #expect(false) else |e| try #expect(e == error.union_member_ordered);
    // 原生 SQL：? 换成方言的占位符、切片展开、Ident 是加引号的标识符；字符串里的 ? 不算；空的列表、个数对不上报错
    const raw_ids = [_]i64{ 1, 3 };
    const raw_names = try orm.sql_query("select name from ns_users where id in (?) and name <> ? order by id", .{ raw_ids[0..], "x" }, []const u8);
    try #expect(raw_names.len == 2 and raw_names[0] == "alice" and raw_names[1] == "carol");
    const changed = try orm.sql_exec("update ? set age = ? where id = ?", .{ query.Ident{ .name = "ns_users" }, 40 as i64, 1 as i64 });
    try #expect(changed.affected == 1);
    const quoted = try orm.sql_query("select name from ns_users where name = 'a?b' or id = ?", .{2 as i64}, []const u8);
    try #expect(quoted.len == 1 and quoted[0] == "bob");
    const nothing: []const i64 = &.{};
    if (orm.sql_query("select name from ns_users where id in (?)", .{nothing}, []const u8)) |_| try #expect(false) else |e| try #expect(e == error.empty_list);
    if (orm.sql_query("select name from ns_users where id = ? and age = ?", .{1 as i64}, []const u8)) |_| try #expect(false) else |e| try #expect(e == error.placeholder_count);
}

const Settings = struct { theme: []const u8, level: i64, tags: []const []const u8 };
const JProfile = struct { name: []const u8, level: i64 };
const JProf = struct { profile: JProfile }; // 合并以后读原文看 profile（Settings 里没有这个字段）

const Pref = query.Entity(query.table("j_prefs").fields(.{
    .id = col.bigint().pk(),
    .settings = col.json(Settings),
    .extra = col.json(Settings).nullable(),
}));

test "JSON 列：@Column(.{ .store = .json }) 写成 JSON 文本、读回来解析成结构体（整行、直接选、按主键改、可空）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table j_prefs(id integer primary key, settings text, extra text)");
    const prefs = query.SourceIn(App, Pref){};
    const tags = [_][]const u8{ "x", "y" };
    const orm = session(App, a, &db);
    _ = try orm.insert(Pref).values(&.{ .{ .id = 1, .settings = .{ .theme = "light", .level = 1, .tags = tags[0..] }, .extra = null }, .{ .id = 2, .settings = .{ .theme = "dark", .level = 2, .tags = &.{} }, .extra = .{ .theme = "x", .level = 9, .tags = &.{} } } }).execute();
    // 整行读回来：JSON 列解析成结构体，可空的 NULL 是 null
    const rows = try orm.query(prefs.order_by(|p| => p.id).select(|p| => p)).to_list();
    try #expect(rows.len == 2 and rows[0].settings.theme == "light" and rows[0].settings.tags.len == 2 and rows[0].settings.tags[1] == "y" and rows[0].extra == null);
    try #expect(rows[1].extra.!.level == 9);
    // 直接选这一列
    const only = try orm.query(prefs.where(|p| => p.id == 2).select(|p| => p.settings)).to_list();
    try #expect(only.len == 1 and only[0].theme == "dark");
    // 按主键改
    var r0 = rows[0];
    r0.settings.level = 5;
    try #expect(try orm.update(Pref).entity(r0).execute() == 1);
    const again = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.settings)).to_list();
    try #expect(again[0].level == 5 and again[0].theme == "light");
    // 查询里取 JSON 里的字段：条件（按整数比）、选出来（文本）
    const five: i64 = 5;
    const lv = try orm.query(prefs.where(|p| => p.settings.level >= five).select(|p| => p.id)).to_list();
    try #expect(lv.len == 1 and lv[0] == 1);
    const themes = try orm.query(prefs.order_by(|p| => p.id).select(|p| => p.settings.theme)).to_list();
    try #expect(themes.len == 2 and themes[0] == "light" and themes[1] == "dark");
    // 路径的叶子是数组 / 对象：选出来的 JSON 文本读出后解析成它的类型
    const tag_lists = try orm.query(prefs.order_by(|p| => p.id).select(|p| => p.settings.tags)).to_list();
    try #expect(tag_lists.len == 2 and tag_lists[0].len == 2 and tag_lists[0][1] == "y" and tag_lists[1].len == 0);
    // 改 JSON 的一部分（一条 UPDATE）：换值（字符串按 JSON 写，带引号的也对）、数组后面加、先加一个键再删掉
    const edits = [_]query.JsonEdit{
        query.JsonEdit.set(a, &.{"level"}, 7 as i64),
        query.JsonEdit.set(a, &.{"theme"}, "it's \"b\""),
        query.JsonEdit.append(a, &.{"tags"}, "z"),
        query.JsonEdit.set(a, &.{"note"}, "tmp"),
    };
    try #expect(try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id)).update_json(.settings, edits[0..]) == 1);
    const edited = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.settings)).to_list();
    try #expect(edited[0].level == 7 and edited[0].theme == "it's \"b\"" and edited[0].tags.len == 3 and edited[0].tags[2] == "z");
    const drop = [_]query.JsonEdit{query.JsonEdit.remove(&.{"note"})};
    _ = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id)).update_json(.settings, drop[0..]);
    const raw = try orm.all(.{ .sql = "select settings from j_prefs where id = 1", .params = &.{} }, []const u8);
    try #expect(raw.len == 1 and !raw[0].contains("note") and raw[0].contains("level"));
    // 合并：整个文档合并一个对象（同名的键换掉，别的不动）；某个路径上的对象合并
    const merge_root = [_]query.JsonEdit{query.JsonEdit.merge(a, &.{}, .{ .theme = "merged", .level = 11 as i64 })};
    _ = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id)).update_json(.settings, merge_root[0..]);
    const merged = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.settings)).to_list();
    try #expect(merged[0].theme == "merged" and merged[0].level == 11 and merged[0].tags.len == 3);
    const nested = [_]query.JsonEdit{
        query.JsonEdit.set(a, &.{"profile"}, .{ .name = "a", .level = 1 as i64 }),
        query.JsonEdit.merge(a, &.{"profile"}, .{ .level = 2 as i64 }),
    };
    _ = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id)).update_json(.settings, nested[0..]);
    const raw2 = try orm.all(.{ .sql = "select settings from j_prefs where id = 1", .params = &.{} }, []const u8);
    const prof = try json.parse(JProf, a, raw2[0], .{});
    try #expect(prof.profile.name == "a" and prof.profile.level == 2);
    // 路径里只认字母、数字、下划线
    const bad = [_]query.JsonEdit{query.JsonEdit.remove(&.{"x'; drop"})};
    if (orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id)).update_json(.settings, bad[0..])) |_| try #expect(false) else |_| {}
    // JSON 数组：个数、按下标取元素（下标是整数字面量），条件里也能用
    const tg = try orm.query(prefs.where(|p| => p.settings.tags.count() > 0).order_by(|p| => p.id).select(|p| => .{ .id = p.id, .n = p.settings.tags.count(), .first = p.settings.tags[0], .third = p.settings.tags[2] })).to_list();
    try #expect(tg.len >= 1 and tg[0].id == 1 and tg[0].n == 3 and tg[0].first == "x" and tg[0].third == "z");
    const by_first = try orm.query(prefs.where(|p| => p.settings.tags[2] == "z").select(|p| => p.id)).to_list();
    try #expect(by_first.len == 1 and by_first[0] == 1);
}

const NavUser = query.Entity(query.table("nav_users").fields(.{ .id = col.bigint().pk(), .name = col.text() }));

const NavOrder = query.Entity(query.table("nav_orders").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .total = col.bigint(),
    .note = col.text(),
}));

test "update_only 只改给的列；按条件改、删的条件里有导航（连表放进主键 IN 的子查询）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table nav_users(id integer primary key, name text)");
    try db.exec("create table nav_orders(id integer primary key, user_id integer, total integer, note text)");
    try db.exec("insert into nav_users values (1, 'ada'), (2, 'bob')");
    try db.exec("insert into nav_orders values (1, 1, 10, 'a'), (2, 2, 20, 'b'), (3, 2, 30, 'c')");
    const orders = query.SourceIn(App, NavOrder){};
    // update_only：只改 note，total 不动
    const orm = session(App, a, &db);
    try #expect(try orm.update(NavOrder).entity(.{ .id = 1, .user_id = 1, .total = 999, .note = "changed" }).only(&.{ .note }).execute() == 1);
    const o1 = try orm.query(orders.where(|o| => o.id == 1).select(|o| => .{ .total = o.total, .note = o.note })).to_list();
    try #expect(o1[0].total == 10 and o1[0].note == "changed");
    // x in 子查询：子查询存在变量里、直接写在 in 后面；not in；再聚合
    const nav_users = query.Source(NavUser){};
    const bob_name = "bob";
    const bobs = nav_users.where(|u| => u.name == bob_name).select(|u| => u.id);
    const of_bob = try orm.query(orders.where(|o| => o.user_id in bobs).order_by(|o| => o.id).select(|o| => o.id)).to_list();
    try #expect(of_bob.len == 2 and of_bob[0] == 2 and of_bob[1] == 3);
    const not_bob = try orm.query(orders.where(|o| => o.user_id not in bobs).select(|o| => o.id)).to_list();
    try #expect(not_bob.len == 1 and not_bob[0] == 1);
    const of_ada = try orm.query(orders.where(|o| => o.user_id in (nav_users.where(|u| => u.name == "ada").select(|u| => u.id))).select(|o| => o.id)).to_list();
    try #expect(of_ada.len == 1 and of_ada[0] == 1);
    try #expect(try orm.query(orders.where(|o| => o.user_id in bobs).select(|o| => o.id)).count() == 2);
    // 两个 from：cross join（条件写在 where 里）；不带条件是每一对
    const pairs = try orm.query(orders.cross_join(nav_users).where(|o, u| => o.user_id == u.id).order_by(|o, u| => o.id).select(|o, u| => .{ .id = o.id, .name = u.name })).to_list();
    try #expect(pairs.len == 3 and pairs[0].name == "ada" and pairs[2].name == "bob");
    try #expect(try orm.query(orders.cross_join(nav_users).select(|o, u| => o.id)).count() == 6);
    // 条件里有导航（多对一的 LEFT JOIN）：只改、只删 bob 的订单
    const bob = "bob";
    try #expect(try orm.query(orders.where(|o| => o.user.name == bob).select(|o| => o.id)).set(.{ .total = 0 as i64 }) == 2);
    const totals = try orm.query(orders.order_by(|o| => o.id).select(|o| => o.total)).to_list();
    try #expect(totals[0] == 10 and totals[1] == 0 and totals[2] == 0);
    try #expect(try orm.query(orders.where(|o| => o.user.name == bob).select(|o| => o.id)).delete() == 2);
    try #expect((try orm.query(orders.select(|o| => o.id)).to_list()).len == 1);
}

const JItem = struct { sku: []const u8, qty: i64 };
const JBody = struct { items: []const JItem };

const JOrder = query.Entity(query.table("j_orders").fields(.{ .id = col.bigint().pk(), .body = col.json(JBody) }));

test "按 JSON 数组的元素过滤：o.body.items.any(|i| => …) / count()（json_each / jsonb_array_elements / JSON_TABLE）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table j_orders(id integer primary key, body text)");
    const jorders = query.Source(JOrder){};
    const items1 = [_]JItem{ .{ .sku = "A1", .qty = 1 }, .{ .sku = "B2", .qty = 5 } };
    const items2 = [_]JItem{.{ .sku = "A1", .qty = 3 }};
    const orm = session(App, a, &db);
    _ = try orm.insert(JOrder).values(&.{ .{ .id = 1, .body = .{ .items = items1[0..] } }, .{ .id = 2, .body = .{ .items = items2[0..] } }, .{ .id = 3, .body = .{ .items = &.{} } } }).execute();
    // 数组里有某个元素满足条件（字符串、整数各一个）
    const a1 = try orm.query(jorders.where(|o| => o.body.items.any(|i| => i.sku == "A1")).order_by(|o| => o.id).select(|o| => o.id)).to_list();
    try #expect(a1.len == 2 and a1[0] == 1 and a1[1] == 2);
    const big: i64 = 5;
    const many = try orm.query(jorders.where(|o| => o.body.items.any(|i| => i.qty >= big)).select(|o| => o.id)).to_list();
    try #expect(many.len == 1 and many[0] == 1);
    // 数组里有几个
    const none = try orm.query(jorders.where(|o| => o.body.items.count() == 0).select(|o| => o.id)).to_list();
    try #expect(none.len == 1 and none[0] == 3);
}

// 执行钩子：记下看到的语句
const Spy = struct {
    count: usize = 0,
    reads: usize = 0,
    writes: u64 = 0,
    failed: usize = 0,
    last_sql: []const u8 = "",
    pub fn name(self: *Spy) []const u8 {
        _ = self;
        return "spy";
    }
    pub fn on_execute(self: *Spy, ev: *const query.ExecEvent) void {
        self.count += 1;
        self.reads += ev.rows;
        self.writes += ev.affected;
        if (ev.failed != null) self.failed += 1;
        self.last_sql = ev.sql;
    }
};

// 一行一行读完、把 id 加起来（deinit 在 defer 里：读完才报给 on_execute）
fn sum_streamed(s: $Ses, users: $U) !i64 {
    var st = try s.query(users.order_by(|u| => u.id).select(|u| => u.id)).stream();
    defer st.deinit();
    var seen: i64 = 0;
    while (try st.next()) |id| seen += id;
    return seen;
}

test "执行钩子：会话的每条语句报给拦截器的 on_execute（SQL、读了几行、改了几行、出错；stream 读完时报）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table up_users(id integer primary key, name text, age integer)");
    const users = query.Source(UpUser){};
    var spy = Spy{};
    const ics = [_]query.Interceptor{&spy as query.Interceptor};
    const s = session(App, a, &db, .{ .interceptors = ics[0..] });
    _ = try s.insert(UpUser).values(&.{ .{ .id = 1, .name = "a", .age = 1 }, .{ .id = 2, .name = "b", .age = 2 } }).execute();
    try #expect(spy.count == 1 and spy.writes == 2 and spy.last_sql.starts_with("INSERT"));
    const got = try s.query(users.select(|u| => u.id)).to_list();
    try #expect(got.len == 2 and spy.count == 2 and spy.reads == 2 and spy.last_sql.starts_with("SELECT"));
    // 出错的语句也报（主键冲突）
    if (s.insert(UpUser).values(&.{.{ .id = 1, .name = "dup", .age = 0 }}).execute()) |_| try #expect(false) else |_| {}
    try #expect(spy.count == 3 and spy.failed == 1);
    // 一行一行读（在事务里也一样）：读完（deinit）时报，带着读到的行数
    var tx = try s.begin(.{});
    defer tx.rollback();
    const seen = try sum_streamed(tx.session, users);
    try #expect(seen == 3 and spy.count == 4 and spy.reads == 4 and spy.last_sql.starts_with("SELECT"));
    try tx.commit();
}

const PersonEnc = query.Entity(query.table("people_enc").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .ssn = col.text().encrypted("default"),
    .note = col.text().encrypted("notes").nullable(),
}));

fn filled_key(b: u8) [32]u8 {
    var k: [32]u8 = undefined;
    for *x in k[0..] { x.* = b; }
    return k;
}

test "@Encrypted：会话带密钥，写入加密、读出解密（整行、投影、按主键改）；库里存的是密文；没有密钥报 key_missing" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table people_enc(id integer primary key, name text, ssn text, note text)");
    const keys = [_]DataKey{ .{ .name = "default", .key = filled_key(1) }, .{ .name = "notes", .key = filled_key(2) } };
    const s = session(App, a, &db, .{ .keys = keys[0..] });
    _ = try s.insert(PersonEnc).values(&.{ .{ .id = 0, .name = "ada", .ssn = "111-11", .note = null }, .{ .id = 0, .name = "bob", .ssn = "222-22", .note = "vip" } }).execute();
    const people = query.SourceIn(App, PersonEnc){};
    const rows = try s.query(people.order_by(|p| => p.name).select(|p| => p)).to_list();
    try #expect(rows.len == 2 and rows[0].ssn == "111-11" and rows[0].note == null and rows[1].ssn == "222-22" and rows[1].note.! == "vip");
    const orm = session(App, a, &db);
    // 库里是密文
    const raw = try orm.all(.{ .sql = "select ssn from people_enc order by id", .params = &.{} }, []const u8);
    try #expect(raw[0].starts_with("enc1:") and raw[0] != raw[1]);
    // 投影里直接选加密列也解密
    const pairs = try s.query(people.order_by(|p| => p.name).select(|p| => .{ .n = p.name, .s = p.ssn })).to_list();
    try #expect(pairs[1].n == "bob" and pairs[1].s == "222-22");
    // 按主键改加密列
    var bob = rows[1];
    bob.ssn = "333-33";
    try #expect(try s.update(PersonEnc).entity(bob).execute() == 1);
    const again = try s.query(people.where(|p| => p.name == "bob").select(|p| => p.ssn)).to_list();
    try #expect(again[0] == "333-33");
    // insert_returning：读回来的加密列已经解密
    const cy = try s.insert(PersonEnc).value(.{ .id = 0, .name = "cy", .ssn = "444-44", .note = null }).return_entity();
    try #expect(cy.id == 3 and cy.ssn == "444-44");
    // 没有密钥：读写都报错
    if (orm.query(people.select(|p| => p)).to_list()) |_| try #expect(false) else |e| try #expect(e == error.key_missing);
    if (orm.insert(PersonEnc).values(&.{.{ .id = 0, .name = "cy", .ssn = "x", .note = null }}).execute()) |_| try #expect(false) else |e| try #expect(e == error.key_missing);
}

// 事务里先改 1 号，再改 other 号且要正好改到一行（easy-query 的 expectRows：basalt 里是 if + return error，defer 的 rollback 兜住）
fn bump_then_expect(s: $Ses, users: $U, other: i64) !void {
    var tx = try s.begin(.{});
    defer tx.rollback();
    _ = try tx.session.query(users.where(|u| => u.id == 1).select(|u| => .{ .age = 8 as i64 })).update();
    if (try tx.session.query(users.where(|u| => u.id == other).select(|u| => .{ .age = 9 as i64 })).update() != 1) return error.not_exactly_one;
    try tx.commit();
}

// 先存多对一的目标（公司），再存父行和第一层（用户和帖子），再用帖子带回的主键存第二层（评论）；一个事务里，哪一步出错整个回滚
fn save_tree(s: $Ses) !void {
    var tx = try s.begin(.{});
    defer tx.rollback();
    const co = try tx.session.insert(DnCompany).value(.{ .id = 3, .name = "initech" }).return_entity();
    const saved = try tx.session.save(DnUser, .{ .id = 5, .company_id = co.id, .name = "erin", .age = 1 }, .posts, &.{.{ .id = 10, .user_id = 0, .title = "p1" }}, .{});
    _ = try tx.session.save(DnPost, saved.children[0], .comments, &.{ .{ .id = 10, .post_id = 0, .body = "c1" }, .{ .id = 11, .post_id = 0, .body = "c2" } }, .{});
    try tx.commit();
}

// 只看成年人：dn_users 上加 age >= 18（别的表不加）——根表、连进来的表（条件进 ON）、子查询、嵌套投影都带上
const Adults = struct {
    pub fn name(self: *Adults) []const u8 {
        _ = self;
        return "adults";
    }
    pub fn filter(self: *Adults, f: *query.Filter) void {
        _ = self;
        if (f.table() != "dn_users") return;
        const c = f.col("age") ?? return;
        f.add(query.bin(f.a, .ge, c, .{ .value = .{ .int = 18 } }));
    }
};

// 视图：可复用的投影（@View 的结构体 + 体是一句 return 的函数；编译器内联、展开成各列）
@View
const PostCard = struct { title: []const u8, uid: i64 };

fn post_card(p: DnPost) PostCard {
    return .{ .title = p.title, .uid = p.user_id };
}

const DnCompany = query.Entity(query.table("dn_companies").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const DnUser = query.Entity(query.table("dn_users").fields(.{
    .id = col.bigint().pk(),
    .company_id = col.bigint().nullable(),
    .name = col.text(),
    .age = col.bigint(),
}));

const DnPost = query.Entity(query.table("dn_posts").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .title = col.text(),
}));

const DnComment = query.Entity(query.table("dn_comments").fields(.{ .id = col.bigint().pk(), .post_id = col.bigint(), .body = col.text() }));

test "条件的组合（and / or / !、可空的导航）；导航套导航的子查询（any 里再 any）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table dn_companies(id integer primary key, name text)");
    try db.exec("create table dn_users(id integer primary key, company_id integer, name text, age integer)");
    try db.exec("create table dn_posts(id integer primary key, user_id integer, title text)");
    try db.exec("create table dn_comments(id integer primary key, post_id integer, body text)");
    try db.exec("insert into dn_companies values (1, 'acme'), (2, 'globex')");
    try db.exec("insert into dn_users values (1, 1, 'alice', 30), (2, 2, 'bob', 17), (3, null, 'carol', 40)");
    try db.exec("insert into dn_posts values (1, 1, 'hi'), (2, 2, 'yo')");
    try db.exec("insert into dn_comments values (1, 1, 'nice'), (2, 1, 'thanks')");
    const users = query.SourceIn(App, DnUser){};
    const companies = query.SourceIn(App, DnCompany){};
    // (成年且叫 alice) 或者没有公司（可空的导航：LEFT JOIN 出来是 NULL）
    const orm = session(App, a, &db);
    try #expect(try orm.query(users.where(|u| => (u.age >= 18 and u.name == "alice") or u.company.id == null).select(|u| => u.id)).count() == 2);
    try #expect(try orm.query(users.where(|u| => !(u.age >= 18)).select(|u| => u.id)).count() == 1);
    // 公司里有人的帖子有评论：any 里再 any（相关子查询套相关子查询）
    const with_comments = try orm.query(companies.where(|c| => c.users.any(|u| => u.posts.any(|p| => p.comments.any(|m| => m.id > 0)))).select(|c| => c.name)).to_list();
    try #expect(with_comments.len == 1 and with_comments[0] == "acme");
    const with_posts = try orm.query(companies.where(|c| => c.users.any(|u| => u.posts.count() > 0)).order_by(|c| => c.id).select(|c| => c.name)).to_list();
    try #expect(with_posts.len == 2);
    // 可空的导航、带条件的聚合、关系上的 max、套着的对象
    const stats = try orm.query(users.order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .company = u.company.name,
        .stats = .{ .posts = u.posts.count(), .hi = u.posts.count(|p| => p.title == "hi"), .max = u.posts.max(|p| => p.title) },
    })).to_list();
    try #expect(stats.len == 3 and stats[0].company.! == "acme" and stats[2].company == null);
    try #expect(stats[0].stats.posts == 1 and stats[0].stats.hi == 1 and stats[1].stats.hi == 0 and stats[2].stats.posts == 0);
    try #expect(stats[0].stats.max.! == "hi" and stats[2].stats.max == null);
    // 两层的嵌套投影：用户 → 帖子（带作者的导航）→ 评论；一层一条 IN 子查询
    const trees = try orm.query(users.order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .posts = u.posts.order_by_desc(|p| => p.id).select(|p| => .{
            .title = p.title,
            .author = p.user.name,
            .comments = p.comments.order_by(|c| => c.id).select(|c| => .{ .body = c.body }),
        }),
    })).to_list();
    try #expect(trees.len == 3 and trees[0].posts.items.len == 1 and trees[2].posts.items.len == 0);
    const first_post = trees[0].posts.items[0];
    try #expect(first_post.title == "hi" and first_post.author.! == "alice" and first_post.comments.items.len == 2);
    try #expect(first_post.comments.items[0].body == "nice" and first_post.comments.items[1].body == "thanks");
    try #expect(trees[1].posts.items[0].comments.items.len == 0);
    // 查询是值：同一个基查询数一数、再加条件、整行读，互不影响
    const dn_posts = query.SourceIn(App, DnPost){};
    const base = dn_posts.where(|p| => p.title.starts_with("h") or p.title.starts_with("y")).select(|p| => p);
    try #expect(try orm.query(base).count() == 2);
    const of_bob = try orm.query(base.where(|p| => p.user.name == "bob").select(|p| => p.id)).to_list();
    try #expect(of_bob.len == 1 and of_bob[0] == 2);
    try #expect((try orm.query(base).to_list()).len == 2);
    try #expect(try orm.query(base).any());
    try #expect(!(try orm.query(base.where(|p| => p.title == "none").select(|p| => p.id)).any()));
    try #expect(try orm.query(base.skip(1)).any() and !(try orm.query(base.skip(2)).any()));
    // 关系上的 all（没有相关的行也算满足：NOT EXISTS (… AND NOT 条件)）、count_distinct
    const all_h = try orm.query(users.where(|u| => u.posts.all(|p| => p.title.starts_with("h"))).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(all_h.len == 2 and all_h[0] == "alice" and all_h[1] == "carol");
    const distinct_titles = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .n = u.posts.count_distinct(|p| => p.title), .every = u.posts.all(|p| => p.id > 0) })).to_list();
    try #expect(distinct_titles.len == 3 and distinct_titles[0].n == 1 and distinct_titles[2].n == 0 and distinct_titles[2].every);
    // 标量子查询：关系里排好序的第一行 / 第 i 行的一个值（没有是 null）；也能放在 where 里
    const firsts = try orm.query(dn_posts.order_by(|p| => p.id).select(|p| => .{
        .first = (p.comments.order_by(|c| => c.id).select(|c| => c.body)).first(),
        .second = (p.comments.order_by(|c| => c.id).select(|c| => c.body)).at(1),
    })).to_list();
    try #expect(firsts.len == 2 and firsts[0].first.! == "nice" and firsts[0].second.! == "thanks" and firsts[1].first == null);
    const latest = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .latest = (u.posts.order_by_desc(|p| => p.id).select(|p| => p.title)).first() })).to_list();
    try #expect(latest[0].latest.! == "hi" and latest[1].latest.! == "yo" and latest[2].latest == null);
    const yo = try orm.query(users.where(|u| => (u.posts.order_by(|p| => p.id).select(|p| => p.title)).first() == "yo").select(|u| => u.name)).to_list();
    try #expect(yo.len == 1 and yo[0] == "bob");
    // one_of_many：一对多里排序取第一行，当一对一读（LEFT JOIN，ON 里挑那一行的主键）；select、where 都能用
    const latest_c = try orm.query(dn_posts.order_by(|p| => p.id).select(|p| => .{ .id = p.id, .last = p.latest_comment.body })).to_list();
    try #expect(latest_c.len == 2 and latest_c[0].last.! == "thanks" and latest_c[1].last == null);
    const by_latest = try orm.query(users.where(|u| => u.latest_post.title == "yo").select(|u| => u.name)).to_list();
    try #expect(by_latest.len == 1 and by_latest[0] == "bob");
    const latest_u = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .latest = u.latest_post.title })).to_list();
    try #expect(latest_u[0].latest.! == "hi" and latest_u[2].latest == null);
    // include：整行带上关联的行——整个实体（展开成列再读回）、多对一的导航（没配上是 null）、一对多的列表（select p 是整行）
    const inc = try orm.query(users.where(|u| => u.id <= 3).order_by(|u| => u.id).select(|u| => .{ .user = u, .company = u.company, .posts = u.posts.order_by(|p| => p.id).select(|p| => p) })).to_list();
    try #expect(inc.len == 3 and inc[0].user.name == "alice" and inc[0].user.age == 30 and inc[0].company.!.name == "acme" and inc[1].company.!.name == "globex" and inc[2].company == null);
    try #expect(inc[0].posts.items.len == 1 and inc[0].posts.items[0].title == "hi" and inc[0].posts.items[0].user_id == 1 and inc[2].posts.items.len == 0);
    // 出口方法：first / first_or_error / single / find / find_or_error / to_sql / fetch_map
    try #expect((try orm.query(users.order_by(|u| => u.id).select(|u| => u.name)).first()).! == "alice");
    try #expect((try orm.query(users.where(|u| => u.id < 0).select(|u| => u.name)).first()) == null);
    if (orm.query(users.where(|u| => u.id < 0).select(|u| => u.name)).first_or_error()) |_| try #expect(false) else |e| try #expect(e == error.no_rows);
    try #expect((try orm.query(users.where(|u| => u.name == "bob").select(|u| => u.id)).single()) == 2);
    if (orm.query(users.select(|u| => u.id)).single()) |_| try #expect(false) else |e| try #expect(e == error.many_rows);
    try #expect((try orm.find(DnUser, 3)).!.name == "carol" and (try orm.find(DnUser, 99)) == null);
    if (orm.find_or_error(DnUser, 99)) |_| try #expect(false) else |e| try #expect(e == error.no_rows);
    const shown = try orm.query(users.where(|u| => u.age > 18).select(|u| => u.name)).to_sql();
    try #expect(shown.sql.starts_with("SELECT") and shown.sql.contains("> 18"));
    var by_name = try orm.query(users.where(|u| => u.id <= 3).select(|u| => .{ .name = u.name, .age = u.age })).to_map(.name);
    defer by_name.deinit(a);
    try #expect(by_name.get("bob").!.age == 17 and by_name.get("nobody") == null);
    // 视图：整个 select、嵌套投影里、另一个对象里都能用
    const cards = try orm.query(dn_posts.order_by(|p| => p.id).select(|p| => post_card(p))).to_list();
    try #expect(cards.len == 2 and cards[0].title == "hi" and cards[1].uid == 2);
    const with_cards = try orm.query(users.where(|u| => u.id <= 3).order_by(|u| => u.id).select(|u| => .{ .name = u.name, .posts = u.posts.order_by(|p| => p.id).select(|p| => post_card(p)) })).to_list();
    try #expect(with_cards[0].posts.items[0].title == "hi" and with_cards[2].posts.items.len == 0);
    const mixed = try orm.query(dn_posts.where(|p| => p.id == 2).select(|p| => .{ .card = post_card(p), .id = p.id })).to_list();
    try #expect(mixed.len == 1 and mixed[0].card.title == "yo" and mixed[0].id == 2);
    // 拦截器的过滤：根表、导航连进来的表（条件进 ON：帖子都在，bob 的帖子作者是 null）、关系上的 count、嵌套投影都带上
    var adults = Adults{};
    const adult_ics = [_]query.Interceptor{&adults as query.Interceptor};
    const grown = session(App, a, &db, .{ .interceptors = adult_ics[0..] });
    try #expect(try grown.query(users.select(|u| => u.id)).count() == 2);
    try #expect(try grown.query((users.select(|u| => u.id)).no_interceptor("adults")).count() == 3);
    const authors = try grown.query(dn_posts.order_by(|p| => p.id).select(|p| => .{ .author = p.user.name })).to_list();
    try #expect(authors.len == 2 and authors[0].author.! == "alice" and authors[1].author == null);
    const per_co = try grown.query(companies.order_by(|c| => c.id).select(|c| => .{ .n = c.users.count(), .names = c.users.order_by(|u| => u.id).select(|u| => u.name) })).to_list();
    try #expect(per_co[0].n == 1 and per_co[0].names.items.len == 1 and per_co[1].n == 0 and per_co[1].names.items.len == 0);
    // 函数库：转换、nullif（if … null）、文字模板（插值）、带 NULL 的 max / min（?? 写明）、不以 … 开头
    const fx = try orm.query(users.where(|u| => u.name == "alice").select(|u| => .{
        .dbl = u.age as f64,
        .nulled = if (u.age == 30) null else u.age,
        .kept = if (u.age == 31) null else u.age,
        .label = $"用户 {u.name}，{u.age} 岁",
        .hi = u.age.max(40),
        .lo = u.age.min(20),
    })).to_list();
    try #expect(fx[0].dbl == 30.0 and fx[0].nulled == null and fx[0].kept.! == 30 and fx[0].label == "用户 alice，30 岁" and fx[0].hi == 40 and fx[0].lo == 20);
    const not_a = try orm.query(users.where(|u| => !u.name.starts_with("a") and !u.name.ends_with("ol")).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(not_a.len == 1 and not_a[0] == "bob");
    // 显式连接：三张表、条件在连进来的表上、数一数、分页
    const dn_comments = query.Source(DnComment){};
    const three = users.join(dn_posts, |u, p| => u.id == p.user_id).join(dn_comments, |u, p, c| => p.id == c.post_id).where(|u, p, c| => u.name == "alice" and c.body.contains("n")).order_by(|u, p, c| => c.id).select(|u, p, c| => .{ .title = p.title, .body = c.body });
    const three_rows = try orm.query(three).to_list();
    try #expect(three_rows.len == 2 and three_rows[0].body == "nice" and three_rows[1].body == "thanks");
    try #expect(try orm.query(three).count() == 2);
    try #expect((try orm.query(three).page(1, 1)).total == 2);
    // 连进来的表上的导航
    const owners = try orm.query(users.join(dn_posts, |u, p| => u.id == p.user_id).where(|u, p| => p.user.name == "bob").select(|u, p| => .{ .title = p.title, .owner = p.user.name })).to_list();
    try #expect(owners.len == 1 and owners[0].owner.! == "bob");
    // 自连接：同公司的不同用户
    try db.exec("insert into dn_users values (4, 1, 'dave', 20)");
    const pairs = try orm.query(users.join(users, |x, y| => x.company_id == y.company_id).where(|x, y| => x.id != y.id).order_by(|x, y| => x.id).select(|x, y| => .{ .a = x.name, .b = y.name })).to_list();
    try #expect(pairs.len == 2 and pairs[0].a == "alice" and pairs[0].b == "dave");
    // 连一个分组的派生表
    const per_user = dn_posts.group_by(|p| => p.user_id).select(|g| => .{ .user_id = g.key, .posts = g.count() });
    const with_stats = try orm.query(users.left_join(per_user, |u, st| => u.id == st.user_id).order_by(|u, st| => u.id).select(|u, st| => .{ .name = u.name, .posts = st.posts ?? 0 })).to_list();
    try #expect(with_stats.len == 4 and with_stats[0].posts == 1 and with_stats[2].posts == 0);
    // 值是表达式的按条件改：age = age + 1
    try #expect(try orm.query(users.where(|u| => u.name == "alice").select(|u| => .{ .age = u.age + 1, .name = "alice2" })).update() == 1);
    const alice2 = try orm.query(users.where(|u| => u.id == 1).select(|u| => .{ .name = u.name, .age = u.age })).to_list();
    try #expect(alice2[0].name == "alice2" and alice2[0].age == 31);
    // 条件里是一对多的 any：只改有 "yo" 帖子的人
    try #expect(try orm.query(users.where(|u| => u.posts.any(|p| => p.title == "yo")).select(|u| => u.id)).set(.{ .age = 99 as i64 }) == 1);
    // 改到的行数不对：报错、整个事务回滚
    const dn_s = session(App, a, &db);
    try bump_then_expect(dn_s, users, 1);
    if (bump_then_expect(dn_s, users, -1)) |_| try #expect(false) else |e| try #expect(e == error.not_exactly_one);
    const after = try orm.query(users.where(|u| => u.id == 1).select(|u| => u.age)).to_list();
    try #expect(after[0] == 9);
    // 存一棵：公司 → 用户和帖子 → 帖子的评论
    try save_tree(dn_s);
    const erin = try orm.query(users.where(|u| => u.id == 5).select(|u| => .{ .company = u.company.name, .with_comments = u.posts.count(|p| => p.comments.any(|c| => c.id > 0)) })).to_list();
    try #expect(erin.len == 1 and erin[0].company.! == "initech" and erin[0].with_comments == 1);
    // 删一行和它拥有的子行：帖子 1 和它的两条评论；再删一次给 false
    try #expect(try dn_s.remove(DnPost, 1, &.{ .comments }));
    try #expect(!(try dn_s.remove(DnPost, 1, &.{ .comments })));
    try #expect(try orm.query(dn_comments.where(|c| => c.post_id == 1).select(|c| => c.id)).count() == 0);
    try #expect(try orm.query(dn_comments.select(|c| => c.id)).count() == 2);
}

const MmUser = query.Entity(query.table("mm_users").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const MmRole = query.Entity(query.table("mm_roles").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const MmUserRole = query.Entity(query.table("mm_user_roles").fields(.{ .user_id = col.bigint(), .role_id = col.bigint() }));

// 复合外键：(tenant_id, member_id) 对 (tenant_id, id)
const MmMember = query.Entity(query.table("mm_members").fields(.{
    .tenant_id = col.bigint(),
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const MmNote = query.Entity(query.table("mm_notes").fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .member_id = col.bigint(), .body = col.text() }));

test "多对多：经过中间表的 any / 没有 / count、列表和第一个、反过来也行；复合外键每一列都对上" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table mm_users(id bigint primary key, name text)");
    try db.exec("create table mm_roles(id bigint primary key, name text)");
    try db.exec("create table mm_user_roles(user_id bigint, role_id bigint)");
    try db.exec("create table mm_members(tenant_id bigint, id bigint, name text)");
    try db.exec("create table mm_notes(id bigint primary key, tenant_id bigint, member_id bigint, body text)");
    try db.exec("insert into mm_users values (1, 'alice'), (2, 'bob'), (3, 'carol')");
    try db.exec("insert into mm_roles values (1, 'admin'), (2, 'dev'), (3, 'ops')");
    try db.exec("insert into mm_user_roles values (1, 1), (1, 2), (2, 2)");
    try db.exec("insert into mm_members values (1, 1, 'm1'), (1, 2, 'm2'), (2, 1, 'm3')");
    try db.exec("insert into mm_notes values (1, 1, 1, 'a'), (2, 1, 1, 'b'), (3, 2, 1, 'c'), (4, 1, 2, 'd')");
    const users = query.SourceIn(App, MmUser){};
    const roles = query.SourceIn(App, MmRole){};
    const orm = session(App, a, &db);
    const devs = try orm.query(users.where(|u| => u.roles.any(|r| => r.name == "dev")).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(devs.len == 2 and devs[0] == "alice" and devs[1] == "bob");
    const not_admin = try orm.query(users.where(|u| => !u.roles.any(|r| => r.name == "admin")).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(not_admin.len == 2 and not_admin[0] == "bob" and not_admin[1] == "carol");
    const trees = try orm.query(users.order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .n = u.roles.count(),
        .roles = u.roles.order_by(|r| => r.name).select(|r| => .{ .name = r.name }),
        .first = (u.roles.order_by_desc(|r| => r.name).select(|r| => r.name)).first(),
    })).to_list();
    try #expect(trees.len == 3 and trees[0].n == 2 and trees[2].n == 0);
    try #expect(trees[0].roles.items.len == 2 and trees[0].roles.items[0].name == "admin" and trees[0].first.! == "dev");
    try #expect(trees[2].roles.items.len == 0 and trees[2].first == null);
    const by_role = try orm.query(roles.order_by(|r| => r.id).select(|r| => .{ .name = r.name, .users = r.users.order_by(|u| => u.id).select(|u| => u.name) })).to_list();
    try #expect(by_role.len == 3 and by_role[1].users.items.len == 2 and by_role[2].users.items.len == 0);
    // 复合外键：m1 和 m3 的 id 一样、租户不同，只比 id 会把租户 2 的笔记算给 m1
    const members = query.SourceIn(App, MmMember){};
    const counts = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{ .name = m.name, .n = m.notes.count(), .any_c = m.notes.any(|x| => x.body == "c") })).to_list();
    try #expect(counts.len == 3 and counts[0].n == 2 and counts[1].n == 1 and counts[2].n == 1);
    try #expect(!counts[0].any_c and counts[2].any_c);
}

const DetPerson = query.Entity(query.table("det_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .email = col.text().encrypted("default").deterministic(),
}));

fn det_key() [32]u8 {
    var k: [32]u8 = undefined;
    for *x in k[0..] { x.* = 7; }
    return k;
}

test "@Encrypted(.{ .deterministic = true })：同一个值密文一样，能在 == / != 里和值比（值按同样的方法加密）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table det_people(id integer primary key, name text, email text)");
    const keys = [_]DataKey{.{ .name = "default", .key = det_key() }};
    const s = session(App, a, &db, .{ .keys = keys[0..] });
    _ = try s.insert(DetPerson).values(&.{ .{ .id = 1, .name = "ada", .email = "a@x" }, .{ .id = 2, .name = "bob", .email = "b@x" }, .{ .id = 3, .name = "cy", .email = "a@x" } }).execute();
    const orm = session(App, a, &db);
    // 库里是密文，同一个值密文一样
    const raw = try orm.all(.{ .sql = "select email from det_people order by id", .params = &.{} }, []const u8);
    try #expect(raw[0].starts_with("enc1:") and raw[0] == raw[2] and raw[0] != raw[1]);
    const people = query.SourceIn(App, DetPerson){};
    const same = try s.query(people.where(|p| => p.email == "a@x").order_by(|p| => p.id).select(|p| => .{ .id = p.id, .email = p.email })).to_list();
    try #expect(same.len == 2 and same[0].id == 1 and same[1].id == 3 and same[1].email == "a@x");
    const who = "b@x";
    const others = try s.query(people.where(|p| => p.email != who).order_by(|p| => p.id).select(|p| => p.id)).to_list();
    try #expect(others.len == 2 and others[0] == 1 and others[1] == 3);
    try #expect(try s.query(people.where(|p| => p.email == who).select(|p| => p.id)).count() == 1);
    // 没有密钥：渲染时报错
    if (orm.query(people.where(|p| => p.email == "a@x").select(|p| => p.id)).to_list()) |_| try #expect(false) else |_| {}
}

const DocStatus = enum { draft, published };

const EnDoc = query.Entity(query.table("en_docs").fields(.{ .id = col.bigint().pk(), .status = col.of(DocStatus), .prev = col.of(DocStatus).nullable() }));

test "枚举列：存成员名的文本、读回成员；条件里和 .published / 变量比；库里是不认识的值读时报 bad_value" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table en_docs(id integer primary key, status text, prev text)");
    const orm = session(App, a, &db);
    _ = try orm.insert(EnDoc).values(&.{ .{ .id = 1, .status = .published, .prev = .draft }, .{ .id = 2, .status = .draft, .prev = null } }).execute();
    const raw = try orm.all(.{ .sql = "select status from en_docs order by id", .params = &.{} }, []const u8);
    try #expect(raw[0] == "published" and raw[1] == "draft");
    const docs = query.Source(EnDoc){};
    const rows = try orm.query(docs.order_by(|d| => d.id).select(|d| => d)).to_list();
    try #expect(rows[0].status == .published and rows[0].prev.! == .draft and rows[1].prev == null);
    const pub_ids = try orm.query(docs.where(|d| => d.status == .published).select(|d| => d.id)).to_list();
    try #expect(pub_ids.len == 1 and pub_ids[0] == 1);
    const want: DocStatus = .draft;
    try #expect((try orm.query(docs.where(|d| => d.status == want).select(|d| => d.id)).to_list())[0] == 2);
    // 库里被写进了不认识的值：读的时候报错，不悄悄当成哪个成员
    _ = try orm.sql_exec("update en_docs set status = ? where id = ?", .{ "weird", 1 as i64 });
    if (orm.query(docs.select(|d| => d)).to_list()) |_| try #expect(false) else |e| try #expect(e == error.bad_value);
}

const VerDoc = query.Entity(query.table("ver_docs").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
    .secret = col.text().encrypted("default"),
    .version = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
}));

fn ver_key() [32]u8 {
    var k: [32]u8 = undefined;
    for *x in k[0..] { x.* = 9; }
    return k;
}

test "@Version：批量改每行带旧版本（加密的列照常加密）、拿着旧版本改不到；表达式改、不管版本的改不换版本；删除带版本条件，逻辑删除也换版本" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table ver_docs(id integer primary key, title text, secret text, version integer, deleted integer)");
    const keys = [_]DataKey{.{ .name = "default", .key = ver_key() }};
    const s = session(App, a, &db, .{ .keys = keys[0..] });
    _ = try s.insert(VerDoc).values(&.{ .{ .id = 1, .title = "a", .secret = "sa", .version = 0, .deleted = false }, .{ .id = 2, .title = "b", .secret = "sb", .version = 0, .deleted = false } }).execute();
    const docs = query.SourceIn(App, VerDoc){};
    const v0 = try s.query(docs.order_by(|d| => d.id).select(|d| => d)).to_list();
    // 批量改：两行都改到，版本加一，加密的列读回来是新的明文
    var edited = [_]VerDoc{ v0[0], v0[1] };
    edited[0].title = "a!";
    edited[0].secret = "new a";
    edited[1].title = "b!";
    edited[1].secret = "new b";
    try #expect(try s.update(VerDoc).entities(edited[0..]).execute() == 2);
    const v1 = try s.query(docs.order_by(|d| => d.id).select(|d| => d)).to_list();
    try #expect(v1[0].title == "a!" and v1[0].secret == "new a" and v1[0].version == 1 and v1[1].secret == "new b");
    // 还拿着版本 0：两行都没改到（调用的人按 0 行处理：别人先改过了）
    try #expect(try s.update(VerDoc).entities(v0).execute() == 0);
    // 表达式的按条件改：不换版本
    try #expect(try s.query(docs.where(|d| => d.id == 1).select(|d| => .{ .title = "a1" })).update() == 1);
    // 不管版本的按主键改：带的版本是 41 也改得到，版本列不动
    var forced = v1[0];
    forced.title = "a2";
    forced.version = 41;
    try #expect(try s.update(VerDoc).entity(forced).ignore_version().execute() == 1);
    const after = try s.query(docs.where(|d| => d.id == 1).select(|d| => .{ .title = d.title, .version = d.version })).to_list();
    try #expect(after[0].title == "a2" and after[0].version == 1);
    // 删除带版本条件：版本不对删不到；对了是逻辑删除，顺带换版本
    var stale = v1[1];
    stale.version = 7;
    try #expect(try s.delete(VerDoc).entity(stale).execute() == 0);
    try #expect(try s.delete(VerDoc).entity(v1[1]).execute() == 1);
    const gone = try s.query((docs.where(|d| => d.id == 2).select(|d| => .{ .deleted = d.deleted, .version = d.version })).with_deleted()).to_list();
    try #expect(gone.len == 1 and gone[0].deleted and gone[0].version == 2);
}

const ExtRow = query.Entity(query.table("ext_rows").fields(.{ .id = col.bigint().pk(), .amount = col.of(d64), .big = col.bigint() }));

test "十进制列（d64）：往返、和十进制的值比；64 位整数原样往返（SQLite 没有十进制：按 REAL 存、比，算式和求和不精确）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table ext_rows(id integer primary key, amount numeric, big integer)");
    const orm = session(App, a, &db);
    _ = try orm.insert(ExtRow).values(&.{ .{ .id = 1, .amount = 10.50, .big = 9007199254740993 }, .{ .id = 2, .amount = 0.25, .big = 1 } }).execute();
    const exts = query.Source(ExtRow){};
    const back = try orm.query(exts.order_by(|e| => e.id).select(|e| => e)).to_list();
    try #expect(back[0].amount == 10.5 and back[0].big == 9007199254740993 and back[1].amount == 0.25);
    const lim: d64 = 5;
    try #expect(try orm.query(exts.where(|e| => e.amount > lim).select(|e| => e.id)).count() == 1);
    try #expect(try orm.query(exts.where(|e| => e.big == 9007199254740993).select(|e| => e.id)).count() == 1);
}

const GadgetKind = enum { tool, toy };

const CfGadget = query.Entity(query.table("t_cf_gadget").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text().length(40).unique(),
    .price = col.of(d64),
    .qty = col.int(),
    .active = col.boolean(),
    .kind = col.of(GadgetKind),
    .born = col.of(time.Date).nullable(),
    .seen_at = col.of(time.DateTime),
    .tags = col.json([]const []const u8),
    .photo = col.text().nullable(),
}));

test "按实体建表（code-first）：各种类型的列往返、可空的列、自增主键、唯一约束；删表" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    const orm = session(App, a, &db);
    try orm.drop_table(CfGadget);
    try orm.create_table(CfGadget);
    defer orm.drop_table(CfGadget) catch {};
    const seen = time.DateTime.from_unix(1772600767); // 2026-03-04T05:06:07Z
    const tags = [_][]const u8{ "a", "b" };
    _ = try orm.insert(CfGadget).values(&.{.{ .id = 0, .name = "widget", .price = 12.50, .qty = 3, .active = true, .kind = .toy, .born = null, .seen_at = seen, .tags = tags[0..], .photo = null }}).execute();
    const gadgets = query.SourceIn(App, CfGadget){};
    const rows = try orm.query(gadgets.select(|g| => g)).to_list();
    try #expect(rows.len == 1 and rows[0].id > 0 and rows[0].name == "widget" and rows[0].price == 12.5 and rows[0].qty == 3 and rows[0].active);
    try #expect(rows[0].kind == .toy and rows[0].born == null and rows[0].seen_at.to_unix() == seen.to_unix() and rows[0].tags.len == 2 and rows[0].tags[1] == "b" and rows[0].photo == null);
    // 唯一约束：同名的插不进去
    if (orm.insert(CfGadget).values(&.{.{ .id = 0, .name = "widget", .price = 1, .qty = 0, .active = false, .kind = .tool, .born = null, .seen_at = seen, .tags = &.{}, .photo = null }}).execute()) |_| try #expect(false) else |_| {}
}

const GLine = query.Entity(query.table("t_gline").indexes(&.{
    .{ .name = "t_gline_lower_sku_idx", .expressions = &.{"lower(sku)"} },
    .{ .name = "t_gline_live_idx", .columns = &.{"sku"}, .where = "qty > 0" },
}).fields(.{
    .id = col.bigint().pk(),
    .sku = col.text().length(40),
    .qty = col.bigint(),
    .price = col.bigint(),
    .total = col.bigint().generated("qty * price"),
}));

test "生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    const orm = session(App, a, &db);
    try orm.drop_table(GLine);
    try orm.create_table(GLine);
    defer orm.drop_table(GLine) catch {};
    _ = try orm.insert(GLine).values(&.{.{ .id = 1, .sku = "A1", .qty = 3, .price = 5, .total = 999 }}).execute();
    try #expect((try orm.find(GLine, 1)).!.total == 15);
    const lines = query.SourceIn(App, GLine){};
    try #expect(try orm.query(lines.where(|l| => l.id == 1).select(|l| => .{ .qty = 4 as i64 })).update() == 1);
    var row = (try orm.find(GLine, 1)).!;
    try #expect(row.total == 20);
    row.price = 10;
    try #expect(try orm.update(GLine).entity(row).execute() == 1);
    try #expect((try orm.find(GLine, 1)).!.total == 40);
}

const Meters = distinct f64;
const Level = distinct i32;

const Kinds = query.Entity(query.table("t_kinds").fields(.{
    .id = col.bigint().pk(),
    .a = col.of(i8),
    .b = col.of(u8),
    .c = col.of(i16),
    .e = col.of(u32),
    .f = col.of(f32),
    .g = col.of(Meters),
    .lv = col.of(Level).nullable(),
    .h = col.bytes(),
    .h2 = col.bytes().nullable(),
    .u = col.of(u64),
    .w = col.of(i128),
    .x = col.of(u128),
    .y = col.of(i256).nullable(),
    .fh = col.of(f16),
    .fb = col.of(bf16),
    .fx = col.of(f80),
    .fq = col.of(f128).nullable(),
}));

test "各种类型：小整数、无符号、宽整数（u64 / i128 / u128 / i256 的边界值）、f16 / bf16 / f32 / f80 / f128、distinct、二进制（带 0 字节）建表、写入、读回、当条件" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    const orm = session(App, a, &db);
    orm.drop_table(Kinds) catch {};
    try orm.create_table(Kinds);
    defer orm.drop_table(Kinds) catch {};
    const raw = [_]u8{ 0, 1, 2, 254, 255 };
    const one: i256 = 1;
    const big_y: i256 = -(one << 200); // 61 位十进制：MySQL 的 DECIMAL(65, 0) 放得下
    const third80: f80 = 1.0 / 3.0;
    const third128: f128 = 1.0 / 3.0; // 比 f64 多出来的精度要原样回来
    _ = try orm.insert(Kinds).values(&.{
        .{ .id = 1, .a = -5, .b = 200, .c = -30000, .e = 4000000000, .f = 1.5, .g = 2.5 as Meters, .lv = 7 as Level, .h = raw[0..], .h2 = null, .u = 18446744073709551615, .w = -170141183460469231731687303715884105728, .x = 340282366920938463463374607431768211455, .y = big_y, .fh = 0.1, .fb = 0.1, .fx = third80, .fq = third128 },
        .{ .id = 2, .a = 127, .b = 0, .c = 1, .e = 0, .f = -0.25, .g = 0.5 as Meters, .lv = null, .h = "", .h2 = raw[1..3], .u = 5, .w = 12, .x = 0, .y = null, .fh = -2, .fb = 65280, .fx = -1e4000, .fq = null },
    }).execute();
    const ks = query.SourceIn(App, Kinds){};
    const rows = try orm.query(ks.order_by(|k| => k.id).select(|k| => k)).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].a == -5 and rows[0].b == 200 and rows[0].c == -30000 and rows[0].e == 4000000000);
    try #expect(rows[0].f == 1.5 and rows[0].g == 2.5 as Meters and rows[0].lv.! == 7 as Level);
    try #expect(rows[0].h == raw[0..] and rows[0].h2 == null);
    try #expect(rows[1].a == 127 and rows[1].lv == null and rows[1].h.len == 0 and rows[1].h2.! == raw[1..3]);
    const lim: Meters = 1.0;
    try #expect(try orm.query(ks.where(|k| => k.g > lim).select(|k| => k.id)).count() == 1);
    try #expect(try orm.query(ks.where(|k| => k.e > 3000000000).select(|k| => k.id)).count() == 1);
    try #expect(rows[0].u == 18446744073709551615 and rows[0].w == -170141183460469231731687303715884105728 and rows[0].x == 340282366920938463463374607431768211455 and rows[0].y.! == big_y);
    try #expect(rows[1].u == 5 and rows[1].w == 12 and rows[1].x == 0 and rows[1].y == null);
    try #expect(rows[0].fh == 0.1 and rows[0].fb == 0.1 and rows[0].fx == third80 and rows[0].fq.! == third128);
    try #expect(rows[1].fh == -2 and rows[1].fb == 65280 and rows[1].fx == -1e4000 and rows[1].fq == null);
    const u_lim: u64 = 9300000000000000000;
    try #expect(try orm.query(ks.where(|k| => k.u > u_lim).select(|k| => k.id)).count() == 1);
    const w_max: u64 = 18446744073709551615;
    try #expect(try orm.query(ks.where(|k| => k.u == w_max).select(|k| => k.id)).count() == 1);
    // SQLite 没有比 i64 宽的整数：比 i64 还小的负数存成文本，文本又排在所有整数后面，和整数比大小不对（文档里写着）；放得进 i64 的照常
    try #expect(try orm.query(ks.where(|k| => k.w > 0 and k.w < 100).select(|k| => k.id)).count() == 1);
    const blob = raw[0..];
    try #expect(try orm.query(ks.where(|k| => k.h == blob).select(|k| => k.id)).count() == 1);
}

const PostAddress = struct { city: []const u8, @Column(.{ .name = "postcode" }) zip: ?[]const u8 };

const Customer = query.Entity(query.table("t_customer").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .home = col.embed(PostAddress),
    .work = col.embed(PostAddress).prefix("w_").nullable(),
}));

test "值对象（@Embed）：展开成带前缀的列，建表、写入、读回、按字段查、更新；可空的值对象每列都是 NULL 时读回 null" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    const orm = session(App, a, &db);
    orm.drop_table(Customer) catch {};
    try orm.create_table(Customer);
    defer orm.drop_table(Customer) catch {};
    _ = try orm.insert(Customer).values(&.{
        .{ .id = 1, .name = "ada", .home = .{ .city = "Paris", .zip = "75001" }, .work = .{ .city = "Lyon", .zip = null } },
        .{ .id = 2, .name = "bob", .home = .{ .city = "Rome", .zip = null }, .work = null },
    }).execute();
    const cs = query.SourceIn(App, Customer){};
    const rows = try orm.query(cs.order_by(|c| => c.id).select(|c| => c)).to_list();
    try #expect(rows.len == 2 and rows[0].home.city == "Paris" and rows[0].home.zip.! == "75001");
    try #expect(rows[0].work.!.city == "Lyon" and rows[0].work.!.zip == null);
    try #expect(rows[1].home.city == "Rome" and rows[1].home.zip == null and rows[1].work == null);
    const rome = try orm.query(cs.where(|c| => c.home.city == "Rome").select(|c| => c.name)).to_list();
    try #expect(rome.len == 1 and rome[0] == "bob");
    const no_work = try orm.query(cs.where(|c| => c.work.city == null).select(|c| => c.id)).to_list();
    try #expect(no_work.len == 1 and no_work[0] == 2);
    const pairs = try orm.query(cs.order_by_desc(|c| => c.home.city).select(|c| => .{ .n = c.name, .zip = c.home.zip })).to_list();
    try #expect(pairs[0].n == "bob" and pairs[1].zip.! == "75001");
    var bob = rows[1];
    bob.work = .{ .city = "Milan", .zip = "20100" };
    try #expect(try orm.update(Customer).entity(bob).execute() == 1);
    const again = (try orm.find(Customer, 2)).!;
    try #expect(again.work.!.city == "Milan" and again.work.!.zip.! == "20100" and again.home.city == "Rome");
}

const DtEv = query.Entity(query.table("dt_events").fields(.{ .id = col.bigint().pk().auto(), .at = col.datetime(), .day = col.date() }));

test "日期函数（对照 date functions）：加时分秒 / 月 / 年、差、星期、一年里第几天，条件里也能用" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const orm = session(App, a, &conn);
    _ = orm.drop_table(DtEv) catch {};
    try orm.create_table(DtEv);
    const t0 = try time.DateTime.parse("2026-01-31T03:04:05Z");
    _ = try orm.insert(DtEv).values(&.{.{ .id = 0, .at = t0, .day = .{ .year = 2026, .month = 1, .day = 31 } }}).execute();
    const rows = try orm.from(DtEv).select(|e| => .{
        .later = e.at.add_hours(2).add_minutes(30),
        .months = e.at.add_months(2),
        .doy = e.at.day_of_year(),
        .wd = e.day.weekday(),
        .dm = e.day.add_years(1),
        .secs = e.at.seconds_until(e.at.add_minutes(90)),
        .days = e.day.days_until(e.day.add_days(10)),
    }).to_list();
    try #expect(rows.len == 1);
    const r = rows[0];
    try #expect(r.later.hour == 5 and r.later.minute == 34);
    try #expect(r.months.month == 3 and r.months.day == 31);
    try #expect(r.doy == 31 and r.wd == 5); // 2026-01-31 是星期六（星期一是 0）
    try #expect(r.dm.year == 2027 and r.secs == 5400 and r.days == 10);
    try #expect(try orm.from(DtEv).where(|e| => e.at.add_hours(1) > e.at and e.day.add_months(1).day_of_year() > 31).count() == 1);
}

// 这个文件的实体之间的关系
pub const App = query.Schema(.{ Article, Note, FnPerson, ScopedOrder, RetDoc, SvUser, Pref, NavOrder, PersonEnc, DnCompany, DnUser, DnPost, MmUser, MmRole, MmMember, DetPerson, VerDoc, CfGadget, GLine, Kinds, Customer }, .{
    .Article = .{ .tags = query.many_to_many(Tag, .{ .through = PostTag, .through_from = .post_id, .through_to = .tag_id }) },
    .SvUser = .{ .posts = query.many(SvPost, .{ .to = .user_id }) },
    .NavOrder = .{ .user = query.one(NavUser, .{ .from = .user_id }) },
    .DnCompany = .{ .users = query.many(DnUser, .{ .to = .company_id }) },
    .DnUser = .{ .company = query.one(DnCompany, .{ .from = .company_id }), .posts = query.many(DnPost, .{ .to = .user_id }), .latest_post = query.one_of_many(DnPost, .{ .to = .user_id, .order_by = .id, .descending = true }) },
    .DnPost = .{ .comments = query.many(DnComment, .{ .to = .post_id }), .user = query.one(DnUser, .{ .from = .user_id }), .latest_comment = query.one_of_many(DnComment, .{ .to = .post_id, .order_by = .id, .descending = true }) },
    .MmUser = .{ .roles = query.many_to_many(MmRole, .{ .through = MmUserRole, .through_from = .user_id, .through_to = .role_id }) },
    .MmRole = .{ .users = query.many_to_many(MmUser, .{ .through = MmUserRole, .through_from = .role_id, .through_to = .user_id }) },
    .MmMember = .{ .notes = query.many(MmNote, .{ .from = query.keys(.tenant_id, .id), .to = query.keys(.tenant_id, .member_id) }) },
});
