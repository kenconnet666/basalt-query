// Plan → SQL → 真 SQLite（:memory:）→ 结构体：端到端
import std.core.testing;
import std.core.mem;
import std.core.json;
import std.core.fmt;
import std.core.time;
import sqlite;
import query;
import query.{col};
import query.{Select, col_ref, int_lit, text_lit, bin, Pk, Auto, SoftDelete, has_many, DataKey, Column};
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

// 链式的查询：where、order_by、select 在 SQL 数据源上翻成节点树，经 translate / render / SQLite 跑
const Person = struct { id: i64, name: []const u8, age: ?i32 };

test "查询：where、order_by、select，参数取外面的变量" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    try db.exec("insert into persons(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");

    const persons = query.Source(Person){};
    const min_age: i32 = 21;
    const q = persons.where(|p| => p.age >= min_age and p.name != "dee")
        .order_by_desc(|p| => p.name)
        .select(|p| => .{ .name = p.name, .age = p.age });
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
    const q1 = authors.where(|u| => u.posts.any(|p| => p.title == title))
        .order_by(|u| => u.name)
        .select(|u| => .{ .name = u.name });
    const orm = session(App, a, &db);
    const r1 = try orm.query(q1).to_list();
    try #expect(r1.len == 2 and r1[0].name == "ada" and r1[1].name == "bob");
    const q2 = authors.where(|u| => u.posts.count() > 1).select(|u| => .{ .name = u.name });
    const r2 = try orm.query(q2).to_list();
    try #expect(r2.len == 1 and r2[0].name == "ada");
}

const Tag = struct { @Pk id: i64, label: []const u8 };

const PostTag = query.table("post_tags").fields(.{ .post_id = col.bigint(), .tag_id = col.bigint() });

const Article = query.table("articles").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
});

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

const Order = query.table("orders")
    .fields(.{ .id = col.bigint(), .user_id = col.bigint(), .total = col.bigint() });

const Buyer = query.table("buyers").fields(.{ .id = col.bigint().pk(), .name = col.text() });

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
    const q = buyers.join(orders, |b, o| => b.id == o.user_id)
        .where(|b, o| => o.total >= min_total)
        .order_by(|b, o| => o.total)
        .select(|b, o| => .{ .name = b.name, .total = o.total });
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
    const q = buyers.left_join(orders, |b, o| => b.id == o.user_id)
        .order_by(|b, o| => b.name)
        .select(|b, o| => .{ .name = b.name, .total = o.total });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 4);
    try #expect(rows[0].name == "ada" and rows[0].total.! == 10);
    try #expect(rows[2].name == "bob" and rows[2].total.! == 5);
    try #expect(rows[3].name == "cy" and rows[3].total == null);
}

const OrderTag = query.table("order_tags").fields(.{ .order_id = col.bigint(), .label = col.text() });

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
    const q = buyers.right_join(orders, |b, o| => b.id == o.user_id)
        .order_by(|b, o| => o.total)
        .select(|b, o| => .{ .name = b.name, .total = o.total });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2
        and rows[0].name.! == "ada"
        and rows[0].total == 10
        and rows[1].name == null
        and rows[1].total == 99);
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
    const q = buyers.join(orders, |b, o| => b.id == o.user_id)
        .left_join(tags, |b, o, t| => o.id == t.order_id)
        .order_by(|b, o, t| => b.name)
        .select(|b, o, t| => .{ .name = b.name, .label = t.label });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2
        and rows[0].name == "ada"
        and rows[0].label.! == "gift"
        and rows[1].name == "bob"
        and rows[1].label == null);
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
    const q = authors.order_by(|u| => u.name)
        .select(|u| => .{
            .name = u.name,
            .posts = u.posts.order_by(|p| => p.title).select(|p| => .{ .title = p.title })
        });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].name == "ada"
        and rows[0].posts.items.len == 2
        and rows[0].posts.items[0].title == "a-second"
        and rows[0].posts.items[1].title == "z-first");
    try #expect(rows[1].name == "bob" and rows[1].posts.items.len == 1 and rows[1].posts.items[0].title == "only");
    try #expect(rows[2].name == "cy" and rows[2].posts.items.len == 0);
    // 每个父行最多 n 条（ROW_NUMBER() OVER (PARTITION BY 外键)）：ada 只要排在前面的一篇
    const top1 = try orm.query(authors.order_by(|u| => u.name)
        .select(|u| => .{
            .name = u.name,
            .posts = (u.posts.order_by_desc(|p| => p.title).select(|p| => .{ .title = p.title })).take(1)
        }))
        .to_list();
    try #expect(top1[0].posts.items.len == 1
        and top1[0].posts.items[0].title == "z-first"
        and top1[1].posts.items.len == 1
        and top1[2].posts.items.len == 0);
    const n: u64 = 2;
    const top2 = try orm.query(authors.order_by(|u| => u.name)
        .select(|u| => .{
            .name = u.name,
            .posts = (u.posts.order_by(|p| => p.title).select(|p| => .{ .title = p.title })).take(n)
        }))
        .to_list();
    try #expect(top2[0].posts.items.len == 2 and top2[0].posts.items[0].title == "a-second");
}

test "查询：group_by（GROUP BY、HAVING、g.key、g.count()、g.sum(|x| => …)）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table orders(id integer primary key, user_id integer, total integer)");
    try db.exec("insert into orders(user_id, total) values (1, 10), (1, 20), (1, 5), (2, 7), (3, 50), (3, 1)");
    const orders = query.Source(Order){};
    const min_n: i64 = 2;
    const q = orders.where(|o| => o.total > 0)
        .group_by(|o| => o.user_id)
        .where(|g| => g.count() >= min_n)
        .order_by_desc(|g| => g.key)
        .select(|g| => .{
            .user = g.key,
            .n = g.count(),
            .sum = g.sum(|x| => x.total),
            .biggest = g.max(|x| => x.total)
        });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].user == 3 and rows[0].n == 2 and rows[0].sum == 51 and rows[0].biggest == 50);
    try #expect(rows[1].user == 1 and rows[1].n == 3 and rows[1].sum == 35 and rows[1].biggest == 20);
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
    const q = orders.join(buyers, |o, b| => o.user_id == b.id)
        .group_by(|o, b| => b.name)
        .order_by(|g| => g.key)
        .select(|g| => .{ .name = g.key, .n = g.count(), .total = g.sum(|x, _y| => x.total) });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].name == "ada" and rows[0].n == 2 and rows[0].total == 30);
    try #expect(rows[1].name == "bob" and rows[1].n == 1 and rows[1].total == 5);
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
    const q = articles.order_by(|r| => r.title)
        .select(|r| => .{
            .title = r.title,
            .tags = r.tags.order_by(|t| => t.label).select(|t| => .{ .label = t.label })
        });
    const orm = session(App, a, &db);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].title == "a1"
        and rows[0].tags.items.len == 2
        and rows[0].tags.items[0].label == "x"
        and rows[0].tags.items[1].label == "y");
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
    const q = items.where(|i| => i.price >= floor)
        .order_by(|i| => i.price)
        .select(|i| => .{ .name = i.name, .price = i.price, .sale = i.sale });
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
    const id1 = try orm.insert(Gadget)
        .value(.{ .id = 0, .name = "tea", .price = .{ .cents = 1250 }, .note = null })
        .return_id();
    const id2 = try orm.insert(Gadget)
        .value(.{ .id = 0, .name = "mug", .price = .{ .cents = 800 }, .note = "blue" })
        .return_id();
    try #expect(id1 == 1 and id2 == 2);
    _ = try orm.insert(Gadget)
        .values(&.{
            .{ .id = 0, .name = "pot", .price = .{ .cents = 4200 }, .note = null },
            .{ .id = 0, .name = "jar", .price = .{ .cents = 300 }, .note = null }
        })
        .execute();
    const gadgets = query.Source(Gadget){};
    const all_rows = try orm.query(gadgets.order_by(|g| => g.id)
        .select(|g| => .{ .id = g.id, .name = g.name, .price = g.price, .note = g.note }))
        .to_list();
    try #expect(all_rows.len == 4 and all_rows[1].note.! == "blue" and all_rows[2].price.cents == 4200);
    // 更新：按主键，改了价格和备注
    const changed = try orm.update(Gadget)
        .entity(.{ .id = id2, .name = "mug", .price = .{ .cents = 999 }, .note = null })
        .execute();
    try #expect(changed == 1);
    const one = (try orm.query(gadgets.where(|g| => g.id == id2).select(|g| => .{ .price = g.price, .note = g.note }))
        .first()).!;
    try #expect(one.price.cents == 999 and one.note == null);
    // 删除
    try #expect((try orm.delete(Gadget)
        .entity(.{ .id = id1, .name = "", .price = .{ .cents = 0 }, .note = null })
        .execute()) == 1);
    try #expect((try orm.delete(Gadget)
        .entity(.{ .id = 99, .name = "", .price = .{ .cents = 0 }, .note = null })
        .execute()) == 0); // 没有这一行：0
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
    _ = try orm.insert(Gadget)
        .values(&.{
            .{ .id = 1, .name = "tea", .price = .{ .cents = 100 }, .note = null },
            .{ .id = 2, .name = "mug", .price = .{ .cents = 200 }, .note = "x" }
        })
        .on_conflict(.{})
        .execute();
    _ = try orm.insert(Gadget)
        .values(&.{
            .{ .id = 2, .name = "mug2", .price = .{ .cents = 250 }, .note = null },
            .{ .id = 3, .name = "pot", .price = .{ .cents = 300 }, .note = null }
        })
        .on_conflict(.{})
        .execute();
    const rows = try orm.query(gadgets.order_by(|g| => g.id)
        .select(|g| => .{ .id = g.id, .name = g.name, .price = g.price, .note = g.note }))
        .to_list();
    try #expect(rows.len == 3
        and rows[1].name == "mug2"
        and rows[1].price.cents == 250
        and rows[1].note == null
        and rows[2].id == 3);
    // 按条件批量删：价格大于等于 250 的两行
    const floor = Money{ .cents = 250 };
    const n = try orm.query(gadgets.where(|g| => g.price >= floor).select(|g| => g.id)).delete();
    try #expect(n == 2);
    const left = try orm.query(gadgets.select(|g| => g.name)).to_list();
    try #expect(left.len == 1 and left[0] == "tea");
    // 按条件批量更新：价格小于 1000 的都把备注改成 "cheap"、价格改成 1
    _ = try orm.insert(Gadget)
        .values(&.{
            .{ .id = 10, .name = "a", .price = .{ .cents = 10 }, .note = null },
            .{ .id = 11, .name = "b", .price = .{ .cents = 20 }, .note = null },
            .{ .id = 12, .name = "c", .price = .{ .cents = 5000 }, .note = null }
        })
        .on_conflict(.{})
        .execute();
    const top = Money{ .cents = 1000 };
    const cheap: ?[]const u8 = "cheap";
    const changed = try orm.query(gadgets.where(|g| => g.price < top).select(|g| => g.id))
        .set(.{ .note = cheap, .price = Money{ .cents = 1 } });
    try #expect(changed == 3); // tea（100）、a、b
    const notes = try orm.query(gadgets.order_by(|g| => g.id)
        .select(|g| => .{ .id = g.id, .note = g.note, .price = g.price }))
        .to_list();
    try #expect(notes.len == 4
        and notes[0].note.! == "cheap"
        and notes[0].price.cents == 1
        and notes[3].note == null
        and notes[3].price.cents == 5000);
    // 带 order_by / take：只动排在前面的几行（最贵的一行删掉；最便宜的两行改备注）
    const zero = Money{ .cents = 0 };
    try #expect(try orm.query((gadgets.where(|g| => g.price > zero)
        .order_by_desc(|g| => g.price)
        .select(|g| => g.id)).take(1))
        .delete() == 1);
    const after = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => g.id)).to_list();
    try #expect(after.len == 3 and after[2] == 11);
    const two: ?[]const u8 = "two";
    try #expect(try orm.query((gadgets.where(|g| => g.price > zero).order_by(|g| => g.id).select(|g| => g.id)).take(2))
        .set(.{ .note = two }) == 2);
    const tagged = try orm.query(gadgets.where(|g| => g.note == two).select(|g| => g.id)).to_list();
    try #expect(tagged.len == 2);
    // 没写 where：不加 all() 报错（少写一句条件不会删光、改光）；加了才是整张表
    if (orm.query(gadgets.select(|g| => g.id)).delete()) |_| try #expect(false)
    else |e| try #expect(e == error.no_where_condition);
    if (orm.query(gadgets.select(|g| => g.id)).set(.{ .note = cheap })) |_| try #expect(false)
    else |e| try #expect(e == error.no_where_condition);
    try #expect((try orm.query(gadgets.select(|g| => g.id)).to_list()).len == 3);
    try #expect(try orm.query((gadgets.select(|g| => g.id)).all()).set(.{ .note = cheap }) == 3);
    try #expect(try orm.query((gadgets.select(|g| => g.id)).all()).delete() == 3);
}

// 行为属性：@SoftDelete / @Version / @Default / @OnUpdate / @InsertOnly
fn clock() i64 {
    return 1700000000;
}

const Note = query.table("notes").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .author = col.text().insert_only(),
    .created = col.bigint().default(clock),
    .touched = col.bigint().on_update(clock),
    .rev = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
});

test "行为属性：软删除读不到、乐观锁冲突返回 0 行、@Default / @OnUpdate / @InsertOnly" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table notes(id integer primary key autoincrement, title text, author text, created integer, touched integer, rev integer, deleted integer)");
    const orm = session(App, a, &db);
    const id1 = try orm.insert(Note)
        .value(.{ .id = 0, .title = "one", .author = "ada", .touched = 0, .rev = 0, .deleted = false })
        .return_id();
    const id2 = try orm.insert(Note)
        .value(.{ .id = 0, .title = "two", .author = "bob", .created = 77, .touched = 0, .rev = 0, .deleted = false })
        .return_id();
    const notes = query.SourceIn(App, Note){};
    // @Default：created 没写用函数的值、写了用写的
    const made = try orm.query(notes.order_by(|n| => n.id).select(|n| => .{ .id = n.id, .created = n.created }))
        .to_list();
    try #expect(made.len == 2 and made[0].created == 1700000000 and made[1].created == 77);
    // update：@InsertOnly 的 author 不改、@OnUpdate 的 touched 写函数的值、@Version 的 rev 加一
    try #expect((try orm.update(Note)
        .entity(.{
            .id = id1,
            .title = "one!",
            .author = "MALLORY",
            .created = 0,
            .touched = 0,
            .rev = 0,
            .deleted = false
        })
        .execute()) == 1);
    const after = (try orm.query(notes.where(|n| => n.id == id1)
        .select(|n| => .{ .title = n.title, .author = n.author, .touched = n.touched, .rev = n.rev }))
        .first()).!;
    try #expect(after.title == "one!" and after.author == "ada" and after.touched == 1700000000 and after.rev == 1);
    // 乐观锁：用旧版本（rev = 0）再改一次 → 没更新到行
    try #expect((try orm.update(Note)
        .entity(.{ .id = id1, .title = "stale", .author = "", .created = 0, .touched = 0, .rev = 0, .deleted = false })
        .execute()) == 0);
    // 软删除：delete 不真删、读不到了
    try #expect((try orm.delete(Note)
        .entity(.{ .id = id2, .title = "", .author = "", .created = 0, .touched = 0, .rev = 0, .deleted = false })
        .execute()) == 1);
    const live = try orm.query(notes.order_by(|n| => n.id).select(|n| => n.title)).to_list();
    try #expect(live.len == 1 and live[0] == "one!");
    var raw = try db.prepare("select count(*) from notes");
    defer raw.finalize();
    _ = try raw.step();
    try #expect((try raw.row(i64)) == 2); // 行还在表里
    // 真删
    try #expect((try orm.delete(Note)
        .entity(.{ .id = id2, .title = "", .author = "", .created = 0, .touched = 0, .rev = 1, .deleted = false })
        .hard()
        .execute()) == 1);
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
    const has = try orm.query(authors.where(|u| => u.posts.any(|p| => p.title == "dead2")).select(|u| => u.name))
        .to_list();
    try #expect(has.len == 0);
    // join：已删的文章不参与
    const joined = try orm.query(authors.join(posts, |u, p| => u.id == p.author_id)
        .order_by(|u, p| => p.id)
        .select(|u, p| => .{ .name = u.name, .title = p.title }))
        .to_list();
    try #expect(joined.len == 1 and joined[0].title == "live");
    // 回收站：with_deleted() 把已删的也读出来（条件、排序、take 照常）
    const all_posts = try orm.query((posts.order_by(|p| => p.id).select(|p| => p.title)).with_deleted()).to_list();
    try #expect(all_posts.len == 3 and all_posts[1] == "dead");
    const dead = try orm.query((posts.where(|p| => p.gone == true)
        .order_by(|p| => p.id)
        .select(|p| => p.title)).with_deleted()
        .take(1))
        .to_list();
    try #expect(dead.len == 1 and dead[0] == "dead");
    const total = try orm.query((posts.select(|p| => p.id)).with_deleted()).count();
    try #expect(total == 3);
    // 嵌套投影：ada 的 posts 里只有没删的、bob 的是空
    const nested = try orm.query(authors.order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .posts = u.posts.select(|p| => .{ .title = p.title }) }))
        .to_list();
    try #expect(nested.len == 2
        and nested[0].posts.items.len == 1
        and nested[0].posts.items[0].title == "live"
        and nested[1].posts.items.len == 0);
    // 关系上关掉 softDelete：沿 all_posts 读时已删的也算（根表照常过滤）
    const two = try orm.query(authors.where(|u| => u.all_posts.count() == 2).select(|u| => u.name)).to_list();
    try #expect(two.len == 1 and two[0] == "ada");
    const everything = try orm.query(authors.order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .posts = u.all_posts.select(|p| => .{ .title = p.title }) }))
        .to_list();
    try #expect(everything[0].posts.items.len == 2 and everything[1].posts.items.len == 1);
    // 只在一张表上关：根表 posts.skipping("softDelete") 读到已删的；join 的那张表关掉，另一张照常
    const all3 = try orm.query(posts.skipping("softDelete").order_by(|p| => p.id).select(|p| => p.title)).to_list();
    try #expect(all3.len == 3 and all3[1] == "dead");
    const joined_all = try orm.query(authors.join(posts.skipping("softDelete"), |u, p| => u.id == p.author_id)
        .order_by(|u, p| => p.id)
        .select(|u, p| => .{ .name = u.name, .title = p.title }))
        .to_list();
    try #expect(joined_all.len == 3 and joined_all[2].title == "dead2");
    const joined_live = try orm.query(authors.join(posts, |u, p| => u.id == p.author_id)
        .select(|u, p| => .{ .name = u.name, .title = p.title }))
        .to_list();
    try #expect(joined_live.len == 1);
}

const FnPerson = query.table("fn_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .nick = col.text().nullable(),
    .score = col.bigint(),
});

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
    const ci = try orm.query(people.where(|p| => p.name.to_lower_ascii(a).contains("bob")).select(|p| => p.id))
        .to_list();
    try #expect(ci.len == 1 and ci[0] == 2);
    try #expect((try orm.query(people.where(|p| => p.name.contains("%")).select(|p| => p.id)).to_list()).len == 0);
    // 截取（按字符，从 0 数、左闭右开，同 s[i..j]）和拼接（fmt.alloc_print 的插值）
    const cut = try orm.query(people.order_by(|p| => p.id)
        .select(|p| => .{
            .head = p.name[0..2],
            .rest = p.name[1..],
            .label = fmt.alloc_print(a, $"{p.name}#{p.id}!")
        }))
        .to_list();
    try #expect(cut[1].head == "Bo" and cut[1].rest == "ob" and cut[1].label == "Bob#2!" and cut[2].label == "Cy#3!");
    const by_head = try orm.query(people.where(|p| => p.name[0..1] == "C").select(|p| => p.id)).to_list();
    try #expect(by_head.len == 1 and by_head[0] == 3);
    const mid = try orm.query(people.where(|p| => (if (p.nick == null) 0 else 1) == 1).select(|p| => p.id)).to_list();
    try #expect(mid.len == 1 and mid[0] == 2);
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
    const big = try orm.query(orders.where(|o| => at_least(o, floor)).order_by(|o| => o.total).select(|o| => o.total))
        .to_list();
    try #expect(big.len == 3 and big[0] == 10 and big[2] == 50);
    const mine = try orm.query(orders.where(|o| => of_user(o, 3)).order_by(|o| => o.total).select(|o| => o.total))
        .to_list();
    try #expect(mine.len == 2 and mine[0] == 1 and mine[1] == 50);
}

const ScopedOrder = query.table("scoped_orders").fields(.{
    .id = col.bigint().pk().auto(),
    .tenant_id = col.bigint(),
    .dept = col.bigint(),
    .total = col.bigint(),
    .deleted_by = col.text().nullable(),
});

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
    const ics = [_]query.Interceptor{
        &tenant as query.Interceptor, &dept as query.Interceptor, &audit as query.Interceptor
    };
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
    try #expect(try t1.query(orders.where(|o| => o.total > 15).select(|o| => o)).set(.{ .total = 0 }) == 1);
    // 审计：insert 1、update 0、delete 0、delete 1、update_where 1
    try #expect(audit.n == 5 and audit.log[0] == 1 and audit.log[3] == 1 and audit.log[4] == 1);
    // 没有这个名字的拦截器：报错
    const orm = session(App, a, &db);
    if (t1.query((orders.select(|o| => o.total)).no_interceptor("tenat")).to_list()) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_interceptor);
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
    _ = try s.insert(ScopedOrder)
        .values(&.{
            .{ .id = 0, .tenant_id = 1, .dept = 1, .total = 10 },
            .{ .id = 0, .tenant_id = 1, .dept = 1, .total = 20 }
        })
        .execute();
    try #expect(ch.inserted == 2);
    var row = (try s.query(orders.where(|o| => o.total == 10).select(|o| => o)).to_list())[0];
    row.total = 15;
    try #expect(try s.update(ScopedOrder).entity(row).execute() == 1);
    try #expect(ch.total_before == 10 and ch.total_after == 15);
    try #expect(try s.delete(ScopedOrder).entity(row).execute() == 1);
    try #expect(ch.deleted_soft);
    // 按条件改：改之前的整行也交给要的拦截器——和改的语句一样展开拦截器的条件（这里 Audit 只过滤读：逻辑删除了的那行也改到了，也在改之前的行里）
    try #expect(try s.query(orders.where(|o| => o.total > 0).select(|o| => o.id)).set(.{ .dept = 2 }) == 2);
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

const RetDoc = query.table("ret_docs").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .status = col.text().auto(), // 库里的默认值
    .created = col.bigint().default(clock),
});

const UpUser = query.table("up_users")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.bigint() });

const SvPost = query.table("sv_posts")
    .fields(.{
        .id = col.bigint().pk().auto(),
        .user_id = col.bigint().nullable(),
        .title = col.text(),
        .amount = col.bigint()
    });

const SvUser = query.table("sv_users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
});

const Settings = struct { theme: []const u8, level: i64, tags: []const []const u8 };
const JProfile = struct { name: []const u8, level: i64 };
const JProf = struct { profile: JProfile }; // 合并以后读原文看 profile（Settings 里没有这个字段）

const Pref = query.table("j_prefs").fields(.{
    .id = col.bigint().pk(),
    .settings = col.json(Settings),
    .extra = col.json(Settings).nullable(),
});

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
    _ = try orm.insert(Pref)
        .values(&.{
            .{ .id = 1, .settings = .{ .theme = "light", .level = 1, .tags = tags[0..] }, .extra = null },
            .{
                .id = 2,
                .settings = .{ .theme = "dark", .level = 2, .tags = &.{} },
                .extra = .{ .theme = "x", .level = 9, .tags = &.{} }
            }
        })
        .execute();
    // 整行读回来：JSON 列解析成结构体，可空的 NULL 是 null
    const rows = try orm.query(prefs.order_by(|p| => p.id).select(|p| => p)).to_list();
    try #expect(rows.len == 2
        and rows[0].settings.theme == "light"
        and rows[0].settings.tags.len == 2
        and rows[0].settings.tags[1] == "y"
        and rows[0].extra == null);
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
    try #expect(try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id))
        .update_json(.settings, edits[0..]) == 1);
    const edited = try orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.settings)).to_list();
    try #expect(edited[0].level == 7
        and edited[0].theme == "it's \"b\""
        and edited[0].tags.len == 3
        and edited[0].tags[2] == "z");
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
    if (orm.query(prefs.where(|p| => p.id == 1).select(|p| => p.id)).update_json(.settings, bad[0..])) |_|
        try #expect(false)
    else |_| {}
    // JSON 数组：个数、按下标取元素（下标是整数字面量），条件里也能用
    const tg = try orm.query(prefs.where(|p| => p.settings.tags.count() > 0)
        .order_by(|p| => p.id)
        .select(|p| => .{
            .id = p.id,
            .n = p.settings.tags.count(),
            .first = p.settings.tags[0],
            .third = p.settings.tags[2]
        }))
        .to_list();
    try #expect(tg.len >= 1 and tg[0].id == 1 and tg[0].n == 3 and tg[0].first == "x" and tg[0].third == "z");
    const by_first = try orm.query(prefs.where(|p| => p.settings.tags[2] == "z").select(|p| => p.id)).to_list();
    try #expect(by_first.len == 1 and by_first[0] == 1);
}

const NavUser = query.table("nav_users").fields(.{ .id = col.bigint().pk(), .name = col.text() });

const NavOrder = query.table("nav_orders").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .total = col.bigint(),
    .note = col.text(),
});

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
    _ = try s.insert(UpUser)
        .values(&.{ .{ .id = 1, .name = "a", .age = 1 }, .{ .id = 2, .name = "b", .age = 2 } })
        .execute();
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

const PersonEnc = query.table("people_enc").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .ssn = col.text().encrypted("default"),
    .note = col.text().encrypted("notes").nullable(),
});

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
    _ = try s.insert(PersonEnc)
        .values(&.{
            .{ .id = 0, .name = "ada", .ssn = "111-11", .note = null },
            .{ .id = 0, .name = "bob", .ssn = "222-22", .note = "vip" }
        })
        .execute();
    const people = query.SourceIn(App, PersonEnc){};
    const rows = try s.query(people.order_by(|p| => p.name).select(|p| => p)).to_list();
    try #expect(rows.len == 2
        and rows[0].ssn == "111-11"
        and rows[0].note == null
        and rows[1].ssn == "222-22"
        and rows[1].note.! == "vip");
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
    if (orm.query(people.select(|p| => p)).to_list()) |_| try #expect(false)
    else |e| try #expect(e == error.key_missing);
    if (orm.insert(PersonEnc).values(&.{.{ .id = 0, .name = "cy", .ssn = "x", .note = null }}).execute()) |_|
        try #expect(false)
    else |e| try #expect(e == error.key_missing);
}

const DnCompany = query.table("dn_companies").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
});

const DnUser = query.table("dn_users").fields(.{
    .id = col.bigint().pk(),
    .company_id = col.bigint().nullable(),
    .name = col.text(),
    .age = col.bigint(),
});

const DnPost = query.table("dn_posts").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .title = col.text(),
});

const DnComment = query.table("dn_comments")
    .fields(.{ .id = col.bigint().pk(), .post_id = col.bigint(), .body = col.text() });

const MmUser = query.table("mm_users").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
});

const MmRole = query.table("mm_roles").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
});

const MmUserRole = query.table("mm_user_roles")
    .fields(.{ .user_id = col.bigint(), .role_id = col.bigint() });

// 复合外键：(tenant_id, member_id) 对 (tenant_id, id)
const MmMember = query.table("mm_members").fields(.{
    .tenant_id = col.bigint(),
    .id = col.bigint().pk(),
    .name = col.text(),
});

const MmNote = query.table("mm_notes")
    .fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .member_id = col.bigint(), .body = col.text() });

const DetPerson = query.table("det_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .email = col.text().encrypted("default").deterministic(),
});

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
    _ = try s.insert(DetPerson)
        .values(&.{
            .{ .id = 1, .name = "ada", .email = "a@x" },
            .{ .id = 2, .name = "bob", .email = "b@x" },
            .{ .id = 3, .name = "cy", .email = "a@x" }
        })
        .execute();
    const orm = session(App, a, &db);
    // 库里是密文，同一个值密文一样
    const raw = try orm.all(.{ .sql = "select email from det_people order by id", .params = &.{} }, []const u8);
    try #expect(raw[0].starts_with("enc1:") and raw[0] == raw[2] and raw[0] != raw[1]);
    const people = query.SourceIn(App, DetPerson){};
    const same = try s.query(people.where(|p| => p.email == "a@x")
        .order_by(|p| => p.id)
        .select(|p| => .{ .id = p.id, .email = p.email }))
        .to_list();
    try #expect(same.len == 2 and same[0].id == 1 and same[1].id == 3 and same[1].email == "a@x");
    const who = "b@x";
    const others = try s.query(people.where(|p| => p.email != who).order_by(|p| => p.id).select(|p| => p.id)).to_list();
    try #expect(others.len == 2 and others[0] == 1 and others[1] == 3);
    try #expect(try s.query(people.where(|p| => p.email == who).select(|p| => p.id)).count() == 1);
    // 没有密钥：渲染时报错
    if (orm.query(people.where(|p| => p.email == "a@x").select(|p| => p.id)).to_list()) |_| try #expect(false)
    else |_| {}
}

const VerDoc = query.table("ver_docs").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
    .secret = col.text().encrypted("default"),
    .version = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
});

const ExtRow = query.table("ext_rows")
    .fields(.{ .id = col.bigint().pk(), .amount = col.of(d64), .big = col.bigint() });

test "十进制列（d64）：往返、和十进制的值比；64 位整数原样往返（SQLite 没有十进制：按 REAL 存、比，算式和求和不精确）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table ext_rows(id integer primary key, amount numeric, big integer)");
    const orm = session(App, a, &db);
    _ = try orm.insert(ExtRow)
        .values(&.{ .{ .id = 1, .amount = 10.50, .big = 9007199254740993 }, .{ .id = 2, .amount = 0.25, .big = 1 } })
        .execute();
    const exts = query.Source(ExtRow){};
    const back = try orm.query(exts.order_by(|e| => e.id).select(|e| => e)).to_list();
    try #expect(back[0].amount == 10.5 and back[0].big == 9007199254740993 and back[1].amount == 0.25);
    const lim: d64 = 5;
    try #expect(try orm.query(exts.where(|e| => e.amount > lim).select(|e| => e.id)).count() == 1);
    try #expect(try orm.query(exts.where(|e| => e.big == 9007199254740993).select(|e| => e.id)).count() == 1);
}

const GadgetKind = enum { tool, toy };

const CfGadget = query.table("t_cf_gadget").fields(.{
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
});

const GLine = query.table("t_gline").indexes(&.{
    .{ .name = "t_gline_lower_sku_idx", .expressions = &.{"lower(sku)"} },
    .{ .name = "t_gline_live_idx", .columns = &.{"sku"}, .where = "qty > 0" },
}).fields(.{
    .id = col.bigint().pk(),
    .sku = col.text().length(40),
    .qty = col.bigint(),
    .price = col.bigint(),
    .total = col.bigint().generated("qty * price"),
});

const Meters = distinct f64;
const Level = distinct i32;

const Kinds = query.table("t_kinds").fields(.{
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
});

const PostAddress = struct { city: []const u8, @Column(.{ .name = "postcode" }) zip: ?[]const u8 };

const Customer = query.table("t_customer").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .home = col.embed(PostAddress),
    .work = col.embed(PostAddress).prefix("w_").nullable(),
});

// 这个文件的实体之间的关系
pub const App = query.Schema(.{
    Article, Note, FnPerson, ScopedOrder, RetDoc, SvUser, Pref, NavOrder, PersonEnc, DnCompany, DnUser, DnPost, MmUser,
    MmRole, MmMember, DetPerson, VerDoc, CfGadget, GLine, Kinds, Customer
},
    .{
        .Article = .{ .tags = query.many_to_many(Tag, .{
            .through = PostTag,
            .through_from = .post_id,
            .through_to = .tag_id
        }) },
        .SvUser = .{ .posts = query.many(SvPost, .{ .to = .user_id }) },
        .NavOrder = .{ .user = query.one(NavUser, .{ .from = .user_id }) },
        .DnCompany = .{ .users = query.many(DnUser, .{ .to = .company_id }) },
        .DnUser = .{
            .company = query.one(DnCompany, .{ .from = .company_id }),
            .posts = query.many(DnPost, .{ .to = .user_id }),
            .latest_post = query.one_of_many(DnPost, .{ .to = .user_id, .order_by = .id, .descending = true })
        },
        .DnPost = .{
            .comments = query.many(DnComment, .{ .to = .post_id }),
            .user = query.one(DnUser, .{ .from = .user_id }),
            .latest_comment = query.one_of_many(DnComment, .{ .to = .post_id, .order_by = .id, .descending = true })
        },
        .MmUser = .{ .roles = query.many_to_many(MmRole, .{
            .through = MmUserRole,
            .through_from = .user_id,
            .through_to = .role_id
        }) },
        .MmRole = .{ .users = query.many_to_many(MmUser, .{
            .through = MmUserRole,
            .through_from = .role_id,
            .through_to = .user_id
        }) },
        .MmMember = .{ .notes = query.many(MmNote, .{
            .from = query.keys(.tenant_id, .id),
            .to = query.keys(.tenant_id, .member_id)
        }) },
    });

const Prefs = struct { theme: []const u8, @Column(.{ .store = .json }) tags: []const []const u8 };

const Profile = query.table("t_profile").fields(.{ .id = col.bigint().pk(), .prefs = col.embed(Prefs) });

test "值对象的子字段带存法（JSON 列）：整个写、按条件只改这一个子字段，都照声明的存法写" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    const orm = session(App, a, &db);
    try orm.create_table(Profile);
    _ = try orm.insert(Profile)
        .values(&.{.{ .id = 1, .prefs = .{ .theme = "dark", .tags = &.{ "a", "b" } } }})
        .execute();
    const ps = query.SourceIn(App, Profile){};
    const two: []const []const u8 = &.{ "x", "y", "z" };
    try #expect(try orm.query(ps.where(|p| => p.id == 1)).set(.{ .prefs = .{ .tags = two } }) == 1);
    const got = (try orm.find(Profile, 1)).!;
    try #expect(got.prefs.theme == "dark" and got.prefs.tags.len == 3 and got.prefs.tags[2] == "z");
}

test const Shot = query.table("shots")
    .fields(.{ .id = col.bigint().pk().auto(), .photo = col.bytes().nullable(), .at = col.text() });

test "选出来的“有没有值”只看行头，不把整块照片读出来；条件里的照旧是 IS NOT NULL" {
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const S = query.Schema(.{Shot}, .{});
    const db = session(S, arena.allocator(), &conn);
    try db.sync_tables();
    try db.insert(Shot).values(&.{ .{ .photo = "\x00\xff", .at = "b" }, .{ .photo = null, .at = "a" } }).execute();
    const q = db.from(Shot)
        .order_by(|s| => s.at)
        .select(|s| => .{ .at = s.at, .has = s.photo != null, .none = s.photo == null });
    const text = (try q.to_sql()).sql;
    try #expect(text.contains("typeof(t0.\"photo\") <> 'null' AS ")
        and text.contains("typeof(t0.\"photo\") = 'null' AS "));
    const rows = try q.to_list();
    try #expect(rows.len == 2 and !rows[0].has and rows[0].none and rows[1].has and !rows[1].none);
    const w = db.from(Shot).where(|s| => s.photo != null);
    try #expect((try w.to_sql()).sql.contains("IS NOT NULL") and try w.count() == 1);
}
