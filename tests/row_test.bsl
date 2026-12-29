//*
选成自己的结构体（@query.Row）：函数的返回类型写得出来。分组、字段写乱了先后、套着的、走关系的、嵌套的列表里、视图里、连进来的那一边。
*//
import std.core.mem;
import std.core.testing;
import query;
import query.{col};

const Author = query.table("row_author").fields(.{
    .id = col.bigint().pk(),
    .name = col.text().length(50),
    .city = col.text().length(50).nullable(),
});
const Book = query.table("row_book").fields(.{
    .id = col.bigint().pk(),
    .author_id = col.bigint(),
    .title = col.text().length(50),
    .shelf = col.text().length(50),
    .stars = col.int(),
});

const App = query.Schema(.{ Author, Book }, .{
    .Author = .{ .books = query.many(Book, .{ .to = .author_id }) },
    .Book = .{ .author = query.one(Author, .{ .from = .author_id, .required = true }) },
});

@query.Row
const ShelfCount = struct { shelf: []const u8, n: i64, most: i32 = 0 };

@query.Row
const Who = struct { name: []const u8, city: ?[]const u8 };

@query.Row
const Card = struct { id: i64, by: Who, title: []const u8 };

@query.Row
const Line = struct { title: []const u8, stars: i64 }; // stars 列是 i32：照普通的写法变宽

const card = query.view(App, Book, |b| => Card{
    .title = b.title, .id = b.id, .by = Who{ .city = b.author.city, .name = b.author.name }
});

// 有名字的返回类型
fn shelves(db: *const $S) ![]ShelfCount {
    return db.from(Book)
        .group_by(|b| => b.shelf)
        .select(|g| => ShelfCount{ .n = g.count(), .most = g.max(|b| => b.stars) ?? 0, .shelf = g.key })
        .order_by(|x| => x.shelf)
        .to_list();
}

fn rows(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, arena.allocator(), &conn, .{});
    for E in .{ Author, Book } {
        try db.drop_table(E);
        try db.create_table(E);
    }
    try db.insert(Author)
        .values(&.{ .{ .id = 1, .name = "liu", .city = "yq" }, .{ .id = 2, .name = "qian", .city = null } })
        .execute();
    try db.insert(Book).values(&.{
        .{ .id = 1, .author_id = 1, .title = "san", .shelf = "sf", .stars = 5 },
        .{ .id = 2, .author_id = 1, .title = "ball", .shelf = "sf", .stars = 4 },
        .{ .id = 3, .author_id = 2, .title = "wei", .shelf = "novel", .stars = 3 },
    }).execute();

    const all = try shelves(&db);
    try #expect(all.len == 2 and all[0].shelf == "novel" and all[1].n == 2 and all[1].most == 5);

    const cards: []const Card = try db.from(Book).order_by(|b| => b.id).select(card).to_list();
    try #expect(cards.len == 3 and cards[0].title == "san" and cards[0].by.city ?? "" == "yq");
    try #expect(cards[2].by.name == "qian" and cards[2].by.city == null and cards[2].id == 3);

    const one = (try db.from(Book)
        .where(|b| => b.id == 2)
        .select(|b| => Line{ .stars = b.stars, .title = b.title })
        .first()).!;
    try #expect(one.title == "ball" and one.stars == 4);

    // 当其中一项、嵌套的列表里
    const people = try db.from(Author).order_by(|a| => a.id).select(|a| => .{
        .who = Who{ .name = a.name, .city = a.city },
        .books = a.books.order_by(|b| => b.id).select(|b| => Line{ .title = b.title, .stars = b.stars }),
    }).to_list();
    try #expect(people[0].who.name == "liu" and people[0].books.items.len == 2);
    const lines: []const Line = people[0].books.items;
    try #expect(lines[1].title == "ball" and lines[0].stars == 5);

    // 连接；再在上面接着查
    const joined = try db.from(Book)
        .left_join(db.from(Author), |b, a| => b.author_id == a.id)
        .select(|b, a| => Card{ .id = b.id, .title = b.title, .by = Who{ .name = a.name ?? "", .city = a.city } })
        .where(|x| => x.title != "san" and x.by.name != "nobody") // 套着的字段照样能筛
        .order_by_desc(|x| => x.id)
        .to_list();
    const plain = try db.from(Book).select(|b| => .{ .id = b.id, .by = .{ .title = b.title, .stars = b.stars } })
        .where(|x| => x.by.stars > 3)
        .order_by(|x| => x.by.title)
        .to_list();
    try #expect(plain.len == 2 and plain[0].by.title == "ball");
    try #expect(joined.len == 2 and joined[0].by.name == "qian" and joined[1].title == "ball");
}

test "选成自己的结构体" for d in dbs {
    switch (d) { .sqlite => try rows(Sqlite), .postgres => try rows(Postgres), .mysql => try rows(Mysql) }
}
