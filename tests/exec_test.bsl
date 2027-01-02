//*
三个库上都一样的读、写、建表（db.bsl：每条用例写一次，三个库各跑一遍）。
*//
import std.core.testing;
import std.core.mem;
import std.core.json;
import std.core.fmt;
import std.core.time;
import std.core.bytes;
import std.thread;
import query;
import query.text;
import query.{col};
import query.win;
import query.dates;
import query.nulls;
import query.grouping;
import query.{DataKey, Column, Embed};

const VerRow = query.table("ver_t")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.int().nullable() });

fn case_1(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists ver_t");
    try D.setup(&conn, "create table ver_t(id bigint primary key, name text, age integer)");
    // name 是 []const u8（NOT NULL），库里的 name 可空：对不上；age ?i32 对得上
    const issues = try D.verify(a, &conn, VerRow);
    try #expect(issues.len == 1 and issues[0].field == "name" and issues[0].what == .nullable_mismatch);
}

test "verify：实体和表结构对照" for d in dbs {
    switch (d) {
        .sqlite => try case_1(Sqlite),
        .postgres => try case_1(Postgres),
        .mysql => try case_1(Mysql),
    }
}

const Event = query.table("events_t")
    .fields(.{
        .id = col.of(bytes.Uuid).pk(),
        .title = col.text(),
        .day = col.of(time.Date),
        .at = col.of(time.DateTime).nullable()
    });

fn case_2(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const events = query.Source(Event){};
    const orm = D.session(App, a, &conn, .{});
    try orm.drop_table(Event);
    try orm.create_table(Event);
    _ = try orm.insert(Event).values(&.{
        .{
            .id = try bytes.Uuid.parse("550e8400-e29b-41d4-a716-446655440000"),
            .title = "launch",
            .day = .{ .year = 2026, .month = 12, .day = 20 },
            .at = .{ .year = 2026, .month = 12, .day = 20, .hour = 10, .minute = 0, .second = 0 }
        },
        .{
            .id = try bytes.Uuid.parse("11111111-1111-4111-8111-111111111111"),
            .title = "review",
            .day = .{ .year = 2026, .month = 12, .day = 25 },
            .at = null
        },
    }).execute();
    const since = time.Date{ .year = 2026, .month = 12, .day = 22 };
    const q = events.where(|e| => e.day >= since).select(|e| => .{ .id = e.id, .title = e.title, .at = e.at });
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 1 and rows[0].title == "review" and rows[0].at == null and rows[0].id.version() == 4);
    const target = try bytes.Uuid.parse("550e8400-e29b-41d4-a716-446655440000");
    const q2 = events.where(|e| => e.id == target).select(|e| => .{ .title = e.title, .day = e.day, .at = e.at });
    const r3 = try orm.query(q2).to_list();
    try #expect(r3.len == 1 and r3[0].title == "launch" and r3[0].day.day == 20 and r3[0].at.!.hour == 10);
}

test "查询：Date / DateTime / Uuid 字段和参数" for d in dbs {
    switch (d) {
        .sqlite => try case_2(Sqlite),
        .postgres => try case_2(Postgres),
        .mysql => try case_2(Mysql),
    }
}

const PostN = query.table("posts_n")
    .fields(.{ .id = col.bigint(), .author_id = col.bigint(), .title = col.text() });

const AuthorN = query.table("authors_n").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
});

fn case_3(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const setup = [_][]const u8{
        "drop table if exists posts_n", "drop table if exists authors_n",
        "create table authors_n(id bigint primary key, name text)",
        "create table posts_n(id bigint primary key, author_id bigint, title text)",
        "insert into authors_n values (1, 'ada'), (2, 'bob'), (3, 'cy')",
        "insert into posts_n values (1, 1, 'z-first'), (2, 1, 'a-second'), (3, 2, 'only'), (4, 9, 'orphan')"
    };
    for sql in setup {
        try D.setup(&conn, sql);
    }
    const authors = query.SourceIn(App, AuthorN){};
    const q = authors.order_by(|u| => u.name)
        .select(|u| => .{
            .name = u.name,
            .posts = u.posts.order_by(|p| => p.title).select(|p| => .{ .title = p.title })
        });
    const orm = D.session(App, a, &conn, .{});
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].name == "ada"
        and rows[0].posts.items.len == 2
        and rows[0].posts.items[0].title == "a-second"
        and rows[0].posts.items[1].title == "z-first");
    try #expect(rows[1].posts.items.len == 1
        and rows[1].posts.items[0].title == "only"
        and rows[2].posts.items.len == 0);
    // 每个父行最多 n 条（ROW_NUMBER() OVER (PARTITION BY 外键)）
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

test "查询：嵌套投影（一对多的子列表，两条查询）" for d in dbs {
    switch (d) {
        .sqlite => try case_3(Sqlite),
        .postgres => try case_3(Postgres),
        .mysql => try case_3(Mysql),
    }
}

const PersonA = query.table("persons_a")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.int().nullable() });

fn case_4(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const setup = [_][]const u8{
        "drop table if exists persons_a", "create table persons_a(id bigint primary key, name text, age integer)",
        "insert into persons_a values (1, 'ada', 36), (2, 'bob', null), (3, 'cy', 20), (4, 'dee', 52)"
    };
    for sql in setup {
        try D.setup(&conn, sql);
    }
    const persons = query.Source(PersonA){};
    const min_age: i32 = 21;
    const orm = D.session(App, a, &conn, .{});
    try #expect((try orm.query(persons.where(|p| => p.age >= min_age).select(|p| => p.id).count()).single()) == 2);
    try #expect((try orm.query(persons.select(|p| => p.age).sum()).single()).! == 108);
    try #expect((try orm.query(persons.select(|p| => p.age).max()).single()).! == 52);
    try #expect((try orm.query(persons.select(|p| => p.age).avg()).single()).! == 36.0);
    try #expect((try orm.query(persons.where(|p| => p.age > 100).select(|p| => p.age).sum()).single()) == null);
    const f = try orm.query(persons.order_by_desc(|p| => p.name).select(|p| => .{ .name = p.name }).first()).first();
    try #expect(f.!.name == "dee");
    const names = try orm.query(persons.order_by(|p| => p.name).select(|p| => p.name)).to_list();
    try #expect(names.len == 4 and names[0] == "ada" and names[3] == "dee");
}

test "查询：聚合 count / sum / min / max / avg / first，和一列的结果" for d in dbs {
    switch (d) {
        .sqlite => try case_4(Sqlite),
        .postgres => try case_4(Postgres),
        .mysql => try case_4(Mysql),
    }
}

const OrderG = query.table("orders_g")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .total = col.bigint() });

fn case_5(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const setup = [_][]const u8{
        "drop table if exists orders_g", "create table orders_g(id bigint primary key, user_id bigint, total bigint)",
        "insert into orders_g values (1, 1, 10), (2, 1, 20), (3, 1, 5), (4, 2, 7), (5, 3, 50), (6, 3, 1)"
    };
    for sql in setup {
        try D.setup(&conn, sql);
    }
    const orders = query.Source(OrderG){};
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
    const orm = D.session(App, a, &conn, .{});
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 2);
    try #expect(rows[0].user == 3 and rows[0].n == 2 and rows[0].sum == 51 and rows[0].biggest == 50);
    try #expect(rows[1].user == 1 and rows[1].n == 3 and rows[1].sum == 35 and rows[1].biggest == 20);
}

test "查询：group_by（GROUP BY、HAVING、g.key、聚合）" for d in dbs {
    switch (d) {
        .sqlite => try case_5(Sqlite),
        .postgres => try case_5(Postgres),
        .mysql => try case_5(Mysql),
    }
}

const TagN = query.table("tags_n").fields(.{ .id = col.bigint().pk(), .label = col.text() });

const PostTagN = query.table("post_tags_n").fields(.{ .post_id = col.bigint(), .tag_id = col.bigint() });

const ArticleN = query.table("articles_n").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
});

fn case_6(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const setup = [_][]const u8{
        "drop table if exists post_tags_n", "drop table if exists tags_n", "drop table if exists articles_n",
        "create table articles_n(id bigint primary key, title text)",
        "create table tags_n(id bigint primary key, label text)",
        "create table post_tags_n(post_id bigint, tag_id bigint)",
        "insert into articles_n values (1, 'a1'), (2, 'a2'), (3, 'a3')",
        "insert into tags_n values (1, 'x'), (2, 'y'), (3, 'z')",
        "insert into post_tags_n values (1, 1), (1, 2), (2, 2), (9, 3)"
    };
    for sql in setup {
        try D.setup(&conn, sql);
    }
    const articles = query.SourceIn(App, ArticleN){};
    const q = articles.order_by(|r| => r.title)
        .select(|r| => .{
            .title = r.title,
            .tags = r.tags.order_by(|t| => t.label).select(|t| => .{ .label = t.label })
        });
    const orm = D.session(App, a, &conn, .{});
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 3);
    try #expect(rows[0].tags.items.len == 2
        and rows[0].tags.items[0].label == "x"
        and rows[0].tags.items[1].label == "y");
    try #expect(rows[1].tags.items.len == 1 and rows[1].tags.items[0].label == "y" and rows[2].tags.items.len == 0);
}

test "查询：多对多的嵌套投影" for d in dbs {
    switch (d) {
        .sqlite => try case_6(Sqlite),
        .postgres => try case_6(Postgres),
        .mysql => try case_6(Mysql),
    }
}

// 类型钩子（文本协议）：Money 在库里是 bigint（分）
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

const HookItem = query.table("hook_items_t")
    .fields(.{
        .id = col.bigint().pk(),
        .name = col.text(),
        .price = col.of(Money),
        .sale = col.of(Money).nullable()
    });

fn case_7(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists hook_items_t; create table hook_items_t(id bigserial primary key, name text, price bigint, sale bigint)"
    );
    try D.setup(
        &conn,
        "insert into hook_items_t(name, price, sale) values ('tea', 1250, 900), ('mug', 800, null), ('pot', 4200, 3900)"
    );
    const items = query.Source(HookItem){};
    const floor = Money{ .cents = 1000 };
    const orm = D.session(App, a, &conn, .{});
    const rows = try orm.query(items.where(|i| => i.price >= floor)
        .order_by(|i| => i.price)
        .select(|i| => .{ .name = i.name, .price = i.price, .sale = i.sale }))
        .to_list();
    try #expect(rows.len == 2
        and rows[0].price.cents == 1250
        and rows[0].sale.!.cents == 900
        and rows[1].name == "pot");
    const prices = try orm.query(items.order_by(|i| => i.price).select(|i| => i.price)).to_list();
    try #expect(prices.len == 3 and prices[0].cents == 800);
    const sales = try orm.query(items.where(|i| => i.name == "mug").select(|i| => i.sale)).to_list();
    try #expect(sales.len == 1 and sales[0] == null);
}

test "类型钩子：参数、字段、单列、可选的 NULL" for d in dbs {
    switch (d) {
        .sqlite => try case_7(Sqlite),
        .postgres => try case_7(Postgres),
        .mysql => try case_7(Mysql),
    }
}

const GadgetUp = query.table("gadgets_up").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .price = col.of(Money),
    .note = col.text().nullable(),
});

fn case_8(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists gadgets_up; create table gadgets_up(id bigserial primary key, name text, price bigint, note text)"
    );
    const gadgets_up = query.SourceIn(App, GadgetUp){};
    // upsert：id 1、2 是新的，再 upsert id 2 改了价格、id 3 新增
    const orm = D.session(App, a, &conn, .{});
    _ = try orm.insert(GadgetUp)
        .values(&.{
            .{ .id = 1, .name = "tea", .price = .{ .cents = 100 }, .note = null },
            .{ .id = 2, .name = "mug", .price = .{ .cents = 200 }, .note = "x" }
        })
        .on_conflict(.{})
        .execute();
    _ = try orm.insert(GadgetUp)
        .values(&.{
            .{ .id = 2, .name = "mug2", .price = .{ .cents = 250 }, .note = null },
            .{ .id = 3, .name = "pot", .price = .{ .cents = 300 }, .note = null }
        })
        .on_conflict(.{})
        .execute();
    const rows = try orm.query(gadgets_up.order_by(|g| => g.id)
        .select(|g| => .{ .id = g.id, .name = g.name, .price = g.price, .note = g.note }))
        .to_list();
    try #expect(rows.len == 3
        and rows[1].name == "mug2"
        and rows[1].price.cents == 250
        and rows[1].note == null
        and rows[2].id == 3);
    // 按条件批量删：价格大于等于 250 的两行
    const floor = Money{ .cents = 250 };
    const n = try orm.query(gadgets_up.where(|g| => g.price >= floor).select(|g| => g.id)).delete();
    try #expect(n == 2);
    const left = try orm.query(gadgets_up.select(|g| => g.name)).to_list();
    try #expect(left.len == 1 and left[0] == "tea");
    // 按条件批量更新：价格小于 1000 的都把备注改成 "cheap"、价格改成 1
    _ = try orm.insert(GadgetUp)
        .values(&.{
            .{ .id = 10, .name = "a", .price = .{ .cents = 10 }, .note = null },
            .{ .id = 11, .name = "b", .price = .{ .cents = 20 }, .note = null },
            .{ .id = 12, .name = "c", .price = .{ .cents = 5000 }, .note = null }
        })
        .on_conflict(.{})
        .execute();
    const top = Money{ .cents = 1000 };
    const cheap: ?[]const u8 = "cheap";
    const changed = try orm.query(gadgets_up.where(|g| => g.price < top).select(|g| => g.id))
        .set(.{ .note = cheap, .price = Money{ .cents = 1 } });
    try #expect(changed == 3); // tea（100）、a、b
    const notes = try orm.query(gadgets_up.order_by(|g| => g.id)
        .select(|g| => .{ .id = g.id, .note = g.note, .price = g.price }))
        .to_list();
    try #expect(notes.len == 4
        and notes[0].note.! == "cheap"
        and notes[0].price.cents == 1
        and notes[3].note == null
        and notes[3].price.cents == 5000);
    // 带 orderby / take：只动排在前面的几行（主键 IN 派生表）
    const zero = Money{ .cents = 0 };
    try #expect(try orm.query((gadgets_up.where(|g| => g.price > zero)
        .order_by_desc(|g| => g.price)
        .select(|g| => g.id)).take(1))
        .delete() == 1);
    const after = try orm.query(gadgets_up.order_by(|g| => g.id).select(|g| => g.id)).to_list();
    try #expect(after.len == 3 and after[2] == 11);
    const two: ?[]const u8 = "two";
    try #expect(try orm.query((gadgets_up.where(|g| => g.price > zero)
        .order_by(|g| => g.id)
        .select(|g| => g.id)).take(2))
        .set(.{ .note = two }) == 2);
}

test "写入：upsert（没有就插、有就改）和 delete_where（按 LINQ 条件批量删）" for d in dbs {
    switch (d) {
        .sqlite => try case_8(Sqlite),
        .postgres => try case_8(Postgres),
        .mysql => try case_8(Mysql),
    }
}

// 行为属性：@SoftDelete / @Version / @Default / @OnUpdate / @InsertOnly（真库）
fn clock() i64 {
    return 1700000000;
}

const Note = query.table("beh_notes").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .author = col.text().insert_only(),
    .created = col.bigint().default(clock),
    .touched = col.bigint().on_update(clock),
    .rev = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
});

fn case_9(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists beh_notes; create table beh_notes(id bigserial primary key, title text, author text, created bigint, touched bigint, rev bigint, deleted boolean)"
    );
    const orm = D.session(App, a, &conn, .{});
    const id1 = try orm.insert(Note)
        .value(.{ .id = 0, .title = "one", .author = "ada", .touched = 0, .rev = 0, .deleted = false })
        .return_id();
    const id2 = try orm.insert(Note)
        .value(.{ .id = 0, .title = "two", .author = "bob", .created = 77, .touched = 0, .rev = 0, .deleted = false })
        .return_id();
    const notes = query.SourceIn(App, Note){};
    const made = try orm.query(notes.order_by(|n| => n.id).select(|n| => .{ .id = n.id, .created = n.created }))
        .to_list();
    try #expect(made.len == 2 and made[0].created == 1700000000 and made[1].created == 77);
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
    try #expect((try orm.update(Note)
        .entity(.{ .id = id1, .title = "stale", .author = "", .created = 0, .touched = 0, .rev = 0, .deleted = false })
        .execute()) == 0);
    try #expect((try orm.delete(Note)
        .entity(.{ .id = id2, .title = "", .author = "", .created = 0, .touched = 0, .rev = 0, .deleted = false })
        .execute()) == 1);
    const live = try orm.query(notes.order_by(|n| => n.id).select(|n| => n.title)).to_list();
    try #expect(live.len == 1 and live[0] == "one!");
    // 回收站：with_deleted() 把已删的也读出来
    const all_notes = try orm.query((notes.order_by(|n| => n.id).select(|n| => n.title)).with_deleted()).to_list();
    try #expect(all_notes.len == 2 and all_notes[1] == "two");
    try #expect((try orm.delete(Note)
        .entity(.{ .id = id2, .title = "", .author = "", .created = 0, .touched = 0, .rev = 1, .deleted = false })
        .hard()
        .execute()) == 1);
}

test "行为属性：软删除读不到、乐观锁冲突返回 0 行、@Default / @OnUpdate / @InsertOnly" for d in dbs {
    switch (d) {
        .sqlite => try case_9(Sqlite),
        .postgres => try case_9(Postgres),
        .mysql => try case_9(Mysql),
    }
}

const ScopedOrder = query.table("scoped_orders").fields(.{
    .id = col.bigint().pk().auto(),
    .tenant_id = col.bigint(),
    .total = col.bigint(),
    .deleted_by = col.text().nullable(),
});

// 删除改成记下删除人、读时过滤掉；写入后数一下
const MarkDeleted = struct {
    who: []const u8,
    writes: u64 = 0,
    pub fn name(self: *MarkDeleted) []const u8 {
        _ = self;
        return "markDeleted";
    }
    pub fn filter(self: *MarkDeleted, f: *query.Filter) void {
        _ = self;
        if (f.kind == .select) {
            if (f.col("deleted_by")) |c| f.add(query.is_null(f.a, c));
        }
    }
    pub fn delete_as(self: *MarkDeleted, set: *query.Values) void {
        set.set("deleted_by", .{ .text = self.who });
    }
    pub fn after_write(self: *MarkDeleted, ev: *const query.WriteEvent) !void {
        self.writes += ev.affected;
    }
};

fn case_10(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists scoped_orders; create table scoped_orders(id bigserial primary key, tenant_id bigint, total bigint, deleted_by text)"
    );
    try D.setup(&conn, "insert into scoped_orders(tenant_id, total) values (1, 10), (1, 20), (2, 30)");
    const orders = query.SourceIn(App, ScopedOrder){};
    var tenant = query.Tenant{ .field = "tenant_id", .value = .{ .int = 1 } };
    var mark = MarkDeleted{ .who = "ada" };
    const ics = [_]query.Interceptor{ &tenant as query.Interceptor, &mark as query.Interceptor };
    const t1 = D.session(App, a, &conn, .{ .interceptors = ics[0..] });
    _ = try t1.insert(ScopedOrder).values(&.{.{ .id = 0, .tenant_id = 99, .total = 5 }}).execute();
    const mine = try t1.query(orders.order_by(|o| => o.total).select(|o| => o.total)).to_list();
    try #expect(mine.len == 3 and mine[0] == 5 and mine[2] == 20);
    try #expect(try t1.update(ScopedOrder).entity(.{ .id = 3, .tenant_id = 2, .total = 0 }).execute() == 0);
    try #expect((try t1.query((orders.select(|o| => o.total)).no_interceptor("tenant")).to_list()).len == 4);
    // MySQL8Test5 的 interceptorTest1 … 6：关了再开还在，关别的不影响，全关也关不掉受保护的
    const totals = orders.select(|o| => o.total);
    try #expect((try t1.query(totals.no_interceptor("tenant").use_interceptor("tenant")).to_list()).len == 3);
    try #expect((try t1.query(totals.use_interceptor("tenant").no_interceptor("tenant")).to_list()).len == 4);
    try #expect((try t1.query(totals.no_interceptor("markDeleted")).to_list()).len == 3);
    try #expect((try t1.query(totals.with_interceptors(query.Toggle.skip_all())).to_list()).len == 3); // 租户是受保护的
    const ten = (try t1.query(orders.where(|o| => o.total == 10).select(|o| => o)).to_list())[0];
    try #expect(try t1.delete(ScopedOrder).entity(ten).execute() == 1);
    try #expect((try t1.query(orders.select(|o| => o.total)).to_list()).len == 2);
    const raw = t1.with_interceptors(query.Toggle.skipping("markDeleted"));
    const gone = try raw.query(orders.where(|o| => o.total == 10).select(|o| => o)).to_list();
    try #expect(gone.len == 1 and gone[0].deleted_by.! == "ada");
    const orm = D.session(App, a, &conn, .{});
    try #expect(mark.writes == 2); // insert 1、update 0、delete 1
    try #expect((try orm.query(orders.select(|o| => o.total)).to_list()).len == 4);
}

test "拦截器：租户只碰本租户的行、按名字关掉；delete_as 改成逻辑删除；after_write" for d in dbs {
    switch (d) {
        .sqlite => try case_10(Sqlite),
        .postgres => try case_10(Postgres),
        .mysql => try case_10(Mysql),
    }
}

// 事务的测试单独一张表（测试并行跑，不和别的测试抢 scoped_orders）
const TxOrder = query.table("tx_orders").fields(.{
    .id = col.bigint().pk().auto(),
    .total = col.bigint(),
});

fn case_11(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn, "drop table if exists tx_orders; create table tx_orders(id bigserial primary key, total bigint)"
    );
    const orders = query.SourceIn(App, TxOrder){};
    const s = D.session(App, a, &conn, .{});
    var tx = try s.begin(.{ .isolation = .serializable });
    defer tx.rollback();
    _ = try tx.session.insert(TxOrder).values(&.{.{ .id = 0, .total = 30 }}).execute();
    var sp = try tx.savepoint();
    _ = try sp.session.insert(TxOrder).values(&.{.{ .id = 0, .total = 40 }}).execute();
    sp.rollback();
    const ids = try tx.session.query(orders.select(|o| => o.id)).to_list();
    try #expect(ids.len == 1);
    try #expect(try tx.lock(TxOrder, ids[0]));
    try #expect(!try tx.lock(TxOrder, ids[0] + 1000));
    try tx.commit();
    var ro = try s.begin(.{ .read_only = true });
    try #expect((try ro.session.query(orders.select(|o| => o.total)).to_list()).len == 1);
    try ro.commit();
    var undo = try s.begin(.{});
    _ = try undo.session.insert(TxOrder).values(&.{.{ .id = 0, .total = 50 }}).execute();
    undo.rollback();
    const left = try s.query(orders.select(|o| => o.total)).to_list();
    try #expect(left.len == 1 and left[0] == 30);
}

test "事务：隔离级别、savepoint 只回到自己、回滚不留下、lock（SELECT … FOR UPDATE）" for d in dbs {
    switch (d) {
        .sqlite => try case_11(Sqlite),
        .postgres => try case_11(Postgres),
        .mysql => try case_11(Mysql),
    }
}

const FnPerson = query.table("fn_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .nick = col.text().nullable(),
    .score = col.bigint(),
});

fn case_12(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists fn_people; create table fn_people(id bigint primary key, name text, nick text, score bigint)"
    );
    try D.setup(
        &conn, "insert into fn_people values (1, '  Ada ', null, -7), (2, 'Bob', 'bobby', 12), (3, 'Cy', null, 30)"
    );
    const people = query.SourceIn(App, FnPerson){};
    const orm = D.session(App, a, &conn, .{});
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
}

test "查询：?? / if / % / 字符串和数的方法翻成 SQL（COALESCE、CASE、trim、len、lower、abs、least / greatest）" for d in dbs {
    switch (d) {
        .sqlite => try case_12(Sqlite),
        .postgres => try case_12(Postgres),
        .mysql => try case_12(Mysql),
    }
}

const Word = query.table("like_words")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .part = col.text() });

fn same_ids(got: []const i64, want: []const i64) !void {
    try #expect(got.eql(want));
}

fn case_like(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists like_words");
    try D.setup(&conn, "create table like_words(id bigint primary key, name varchar(40), part varchar(40))");
    const db = D.session(App, a, &conn, .{});
    const rows = [_]Word{
        .{ .id = 1, .name = "100% sure", .part = "100%" }, .{ .id = 2, .name = "100 percent", .part = "100%" },
        .{ .id = 3, .name = "a_b.c", .part = "a_b" }, .{ .id = 4, .name = "axb.c", .part = "a_b" },
        .{ .id = 5, .name = "back\\slash", .part = "back\\" }, .{ .id = 6, .name = "[x]*?!", .part = "[x]*?!" },
        .{ .id = 7, .name = "xyz", .part = "[x]*?!" }, .{ .id = 8, .name = "Zoo", .part = "" }
    };
    _ = try db.insert(Word).values(rows[0..]).execute();
    const word = db.from(Word).order_by(|w| => w.id);
    // 找的是另一列：里面的 % _ \ * ? [ ! 都照字面
    try same_ids(try word.where(|w| => w.name.starts_with(w.part)).select(|w| => w.id).to_list(), &.{ 1, 3, 5, 6, 8 });
    try same_ids(try word.where(|w| => w.name.contains(w.part)).select(|w| => w.id).to_list(), &.{ 1, 3, 5, 6, 8 });
    // 写死的、参数里的也是
    const star: []const u8 = "]*?";
    try same_ids(try word.where(|w| => w.name.contains("]*?")).select(|w| => w.id).to_list(), &.{6});
    try same_ids(try word.where(|w| => w.name.contains(star)).select(|w| => w.id).to_list(), &.{6});
    try same_ids(try word.where(|w| => w.name.ends_with("_b.c")).select(|w| => w.id).to_list(), &.{3});
    // 分大小写（MySQL 看列的排序规则，默认的不分，和它的 = 一样）
    if (comptime D != Mysql) {
        try same_ids(try word.where(|w| => w.name.starts_with("zoo")).select(|w| => w.id).to_list(), &.{});
        try same_ids(try word.where(|w| => w.name.starts_with("Zoo")).select(|w| => w.id).to_list(), &.{8});
    }
}

test "contains / starts_with / ends_with：要找的里面的通配符照字面（写死的、参数、另一列），分大小写" for d in dbs {
    switch (d) {
        .sqlite => try case_like(Sqlite),
        .postgres => try case_like(Postgres),
        .mysql => try case_like(Mysql),
    }
}

const DayRow = query.table("dates_t")
    .fields(.{ .id = col.bigint().pk(), .title = col.text(), .day = col.of(time.Date) });

fn case_13(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists dates_t");
    try D.setup(&conn, "create table dates_t(id bigint primary key, title text, day date)");
    try D.setup(&conn, "insert into dates_t values (1, 'launch', '2026-12-20'), (2, 'review', '2027-02-25')");
    const days_t = query.Source(DayRow){};
    const orm = D.session(App, a, &conn, .{});
    const rows = try orm.query(days_t.order_by(|e| => e.day)
        .select(|e| => .{
            .y = e.day.year,
            .m = e.day.month,
            .d = e.day.day,
            .next = e.day.add_days(10),
            .n = e.day.to_days()
        }))
        .to_list();
    try #expect(rows.len == 2 and rows[0].y == 2026 and rows[0].m == 12 and rows[0].d == 20);
    try #expect(rows[0].next.year == 2026
        and rows[0].next.day == 30
        and rows[1].next.month == 3
        and rows[1].next.day == 7);
    const days = (time.Date{ .year = 2026, .month = 12, .day = 20 }).to_days();
    try #expect(rows[0].n == days);
    const in_2027 = try orm.query(days_t.where(|e| => e.day.year == 2027).select(|e| => e.title)).to_list();
    try #expect(in_2027.len == 1 and in_2027[0] == "review");
    const late = try orm.query(days_t.where(|e| => e.day.add_days(-30).month == 1).select(|e| => e.title)).to_list();
    try #expect(late.len == 1 and late[0] == "review");
    // 两个日期差几天：to_days 相减（基准日在外面算好当参数）
    const base_day = (time.Date{ .year = 2026, .month = 12, .day = 18 }).to_days();
    const diffs = try orm.query(days_t.order_by(|e| => e.day)
        .select(|e| => .{ .diff = e.day.to_days() - base_day, .plus = e.day.add_days(30).month }))
        .to_list();
    try #expect(diffs[0].diff == 2 and diffs[0].plus == 1 and diffs[1].plus == 3);
}

test "查询：日期的年月日、add_days、to_days 翻成 SQL" for d in dbs {
    switch (d) {
        .sqlite => try case_13(Sqlite),
        .postgres => try case_13(Postgres),
        .mysql => try case_13(Mysql),
    }
}

const WinPost = query.table("win_posts")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text(), .amount = col.float() });

fn rolls_up(orm: $S, posts: query.Source(WinPost)) !void {
    const rolled = try orm.query(posts.group_by(|p| => grouping.rollup(.{ .u = p.user_id }))
        .select(|g| => .{ .u = g.key.u, .n = g.count(), .money = g.sum(|p| => p.amount) }))
        .to_list();
    var grand: i64 = 0;
    var money: f64 = 0;
    for r in rolled {
        if (r.u != null) { money += r.money.!; continue; } // 带小计的和是可空的：空表上那行总计是 null
        grand = r.n;
        money -= r.money.!;
    }
    try #expect(rolled.len == 3 and grand == 4 and #abs(money) < 0.001);
}

// 键的每种组合都小计——(u, big) 3 组、(u) 2 组、(big) 2 组、总计 1 行
fn cubes(orm: $S, posts: query.Source(WinPost)) !void {
    const cubed = try orm.query(posts.group_by(|p| => grouping.cube(.{ .u = p.user_id, .big = p.amount > 100.0 }))
        .select(|g| => .{ .u = g.key.u, .big = g.key.big, .n = g.count() }))
        .to_list();
    try #expect(cubed.len == 8);
}

fn case_14(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists win_posts");
    try D.setup(
        &conn, "create table win_posts(id bigint primary key, user_id bigint, title text, amount double precision)"
    );
    try D.setup(
        &conn,
        "insert into win_posts values (1, 1, 'orm tips', 10.5), (2, 1, 'sql 100%', 2000), (3, 2, 'orm_v2', 1.25), (4, 2, 'last', 3)"
    );
    const posts = query.Source(WinPost){};
    const orm = D.session(App, a, &conn, .{});
    const rows = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .id = p.id,
        .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.id)),
        .running = win.sum(p.amount, win.over().partition_by(p.user_id).order_by(p.id)),
        .prev = win.lag(p.title, win.over().order_by(p.id)),
        .total = win.count(win.over()),
        .any = win.lag(p.id, win.over()), // 不排序也行：次序由库定
        .two_back = win.lag(p.id, win.over().order_by(p.user_id).then_by(p.id), 2), // 隔两行
        .next2 = win.lead(p.id, win.over().order_by(.{ p.user_id, p.id }), 2), // 几个键一起写
    })).to_list();
    try #expect(rows.len == 4);
    try #expect(rows[0].rn == 2 and rows[1].rn == 1 and rows[2].rn == 2 and rows[3].rn == 1);
    try #expect(rows[0].running == 10.5
        and rows[1].running == 2010.5
        and rows[2].running == 1.25
        and rows[3].running == 4.25);
    try #expect(rows[0].prev == null and rows[1].prev.! == "orm tips" and rows[3].prev.! == "orm_v2");
    try #expect(rows[0].total == 4 and rows[3].total == 4);
    try #expect(rows[1].two_back == null
        and rows[3].two_back.! == 2
        and rows[0].next2.! == 3
        and rows[2].next2 == null);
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
    const by_amount = posts.select(|p| => .{
        .id = p.id,
        .user_id = p.user_id,
        .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.amount))
    });
    const best = try orm.query(by_amount.where(|t| => t.rn == 1).order_by(|t| => t.id).select(|t| => t.id)).to_list();
    try #expect(best.len == 2 and best[0] == 2 and best[1] == 4);
    try #expect(try orm.query(by_amount.where(|t| => t.rn == 1).select(|t| => t.id)).count() == 2);
    const ranked_page = try orm.query(by_amount.order_by(|t| => t.id).select(|t| => t.id)).page(2, 3);
    try #expect(ranked_page.total == 4 and ranked_page.rows.len == 1 and ranked_page.rows[0] == 4);
    const first_two = try orm.query((posts.order_by(|p| => p.id).select(|p| => .{ .id = p.id })).take(2)
        .order_by_desc(|t| => t.id)
        .select(|t| => t.id))
        .to_list();
    try #expect(first_two.len == 2 and first_two[0] == 2 and first_two[1] == 1);
    // 聚合和 take / skip 一起：报错（不悄悄数全部）；要的话先当源再聚合
    if (orm.query((posts.order_by(|p| => p.id).select(|p| => p.id)).take(2)).count()) |_| try #expect(false)
    else |e| try #expect(e == error.aggregate_with_limit);
    try #expect(try orm.query((posts.order_by(|p| => p.id).select(|p| => .{ .id = p.id })).take(2).select(|x| => x.id))
        .count() == 2);
    // CTE：起了名字的查询（WITH），一个建在另一个上面；递归的（WITH RECURSIVE）也能和实体 join
    const big_cte = try (posts.where(|p| => p.amount > 1.0)
        .select(|p| => .{ .user_id = p.user_id, .amount = p.amount })).cte(a, "big");
    const totals = try (big_cte.group_by(|b| => b.user_id)
        .select(|g| => .{ .user_id = g.key, .total = g.sum(|x| => x.amount) })).cte(a, "totals");
    const tot = try orm.query(totals.order_by(|t| => t.user_id)
        .select(|t| => .{ .user_id = t.user_id, .total = t.total }))
        .to_list();
    try #expect(tot.len == 2 and tot[0].total == 2010.5 and tot[1].total == 4.25);
    const seq = try query.recursive(a, "seq", posts.where(|p| => p.id == 1).select(|p| => .{ .n = p.id }));
    try seq.step(a, seq.where(|x| => x.n < 5).select(|x| => .{ .n = x.n + 1 }));
    const ns = try orm.query(seq.order_by(|s| => s.n).select(|s| => s.n)).to_list();
    try #expect(ns.len == 5 and ns[0] == 1 and ns[4] == 5);
    const hit = try orm.query(posts.join(seq, |p, s| => p.id == s.n).order_by(|p, s| => p.id).select(|p, s| => p.id))
        .to_list();
    try #expect(hit.len == 4);
    // 多列的分组键：g.key.u、g.key.big 一列一列地取
    const by2 = try orm.query(posts.group_by(|p| => .{ .u = p.user_id, .big = p.amount > 100.0 })
        .order_by(|g| => g.key.u)
        .then_by(|g| => g.key.big)
        .select(|g| => .{ .u = g.key.u, .big = g.key.big, .n = g.count() }))
        .to_list();
    try #expect(by2.len == 3 and by2[0].u == 1 and !by2[0].big and by2[1].big and by2[2].u == 2 and by2[2].n == 2);
    // ROLLUP：每个用户一行，再加一行总计（键是 null）；SQLite 没有，MySQL 没有 CUBE：报错
    if (comptime D.kind == .sqlite) {
        try #expect_error(
            error.unsupported,
            orm.query(posts.group_by(|p| => grouping.rollup(.{ .u = p.user_id }))
                .select(|g| => .{ .u = g.key.u, .n = g.count() }))
                .to_list()
        );
    } else {
        try rolls_up(orm, posts);
    }
    if (comptime D.kind == .postgres) try cubes(orm, posts)
    else try #expect_error(
        error.unsupported,
        orm.query(posts.group_by(|p| => grouping.cube(.{ .u = p.user_id }))
            .select(|g| => .{ .u = g.key.u, .n = g.count() }))
            .to_list()
    );
    // 分页带总行数：第 2 页每页 3 行只剩 1 行；超出最后一页是空的；分组的总数数的是组（包成派生表）；去重的也是
    const second = try orm.query(posts.where(|p| => p.id > 0).order_by(|p| => p.id).select(|p| => p.id)).page(2, 3);
    try #expect(second.total == 4 and second.rows.len == 1 and second.rows[0] == 4);
    const past = try orm.query(posts.order_by(|p| => p.id).select(|p| => p.id)).page(3, 3);
    try #expect(past.total == 4 and past.rows.len == 0);
    const groups = try orm.query(posts.group_by(|p| => p.user_id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .user = g.key, .n = g.count() }))
        .page(1, 1);
    try #expect(groups.total == 2 and groups.rows.len == 1 and groups.rows[0].user == 1 and groups.rows[0].n == 2);
    const users = try orm.query((posts.order_by(|p| => p.user_id).select(|p| => p.user_id)).distinct_rows())
        .page(1, 10);
    try #expect(users.total == 2 and users.rows.len == 2);
    if (orm.query(posts.select(|p| => p.id)).page(0, 3)) |_| try #expect(false)
    else |e| try #expect(e == error.page_out_of_range);
    // 查询计划：方言的 EXPLAIN，拆成一行一行的文字（全表扫描）
    const plan_lines = try orm.query(posts.where(|p| => p.amount > 1.0).select(|p| => p.title)).explain();
    var scans = false;
    for line in plan_lines {
        if (line.contains("Scan") or line.contains("SCAN") or line.contains("scan")) scans = true; // PostgreSQL、SQLite、MySQL 各自的写法
    }
    try #expect(plan_lines.len > 0 and scans);
    // 框：前一行到当前行的和、当前行到最后的和
    const framed = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .moving = win.sum(p.amount, win.over().order_by(p.id).rows(.{ .preceding = 1 }, .current_row)),
        .rest = win.sum(p.amount, win.over().order_by(p.id).rows(.current_row, .unbounded_following)),
    })).to_list();
    try #expect(framed[0].moving == 10.5
        and framed[1].moving == 2010.5
        and framed[2].moving == 2001.25
        and framed[3].moving == 4.25);
    try #expect(framed[0].rest == 2014.75 and framed[2].rest == 4.25 and framed[3].rest == 3);
    // 第一行、最后一行的值（最后一行要框到分区的末尾）
    const ends = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .first = win.first_value(p.title, win.over().partition_by(p.user_id).order_by(p.id)),
        .last = win.last_value(
            p.title, win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .unbounded_following)
        ),
    })).to_list();
    try #expect(ends[0].first == "orm tips"
        and ends[1].first == "orm tips"
        and ends[0].last == "sql 100%"
        and ends[2].last == "last");
    // 框里第 n 行的值（没有那么多行是 null）
    const nths = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .second = win.nth_value(
            p.title, 2,
            win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .unbounded_following)
        ),
        .third = win.nth_value(
            p.title, 3,
            win.over().partition_by(p.user_id).order_by(p.id).rows(.unbounded_preceding, .unbounded_following)
        ),
    })).to_list();
    try #expect(nths[0].second.! == "sql 100%" and nths[2].second.! == "last" and nths[0].third == null);
    // 分两组、相对排名、累积分布
    const tiles = try orm.query(posts.order_by(|p| => p.id).select(|p| => .{
        .half = win.ntile(2, win.over().order_by(p.id)),
        .pct = win.percent_rank(win.over().order_by(p.id)),
        .cume = win.cume_dist(win.over().order_by(p.id)),
    })).to_list();
    try #expect(tiles[0].half == 1
        and tiles[3].half == 2
        and tiles[0].pct == 0
        and tiles[3].pct == 1
        and tiles[1].cume == 0.5);
    // 查询值当数据源（派生表）：每个用户最新的一篇；直接写在 from 里、内外两层都有参数
    const ranked = posts.select(|p| => .{
        .id = p.id,
        .user_id = p.user_id,
        .title = p.title,
        .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.id))
    });
    const latest = try orm.query(ranked.where(|t| => t.rn == 1).order_by(|t| => t.user_id).select(|t| => t.title))
        .to_list();
    try #expect(latest.len == 2 and latest[0] == "sql 100%" and latest[1] == "last");
    const min_amount: f64 = 2;
    const top: i64 = 1;
    const big = try orm.query((posts.where(|p| => p.amount >= min_amount)
        .select(|p| => .{ .id = p.id, .amount = p.amount })).where(|t| => t.id > top)
        .order_by(|t| => t.id)
        .select(|t| => t.id))
        .to_list();
    try #expect(big.len == 2 and big[0] == 2 and big[1] == 4);
    // 去重：两个用户；去重以后数一数、加一加（派生表）
    const uids = try orm.query((posts.order_by(|p| => p.user_id).select(|p| => p.user_id)).distinct_rows()).to_list();
    try #expect(uids.len == 2 and uids[0] == 1 and uids[1] == 2);
    try #expect(try orm.query((posts.select(|p| => p.user_id)).distinct_rows()).count() == 2);
    try #expect((try orm.query((posts.select(|p| => p.user_id)).distinct_rows()).sum()).! == 3);
    if (comptime D.kind == .sqlite) { // 没有行锁
        try #expect_error(error.unsupported, orm.query((posts.select(|p| => p.id)).for_share()).to_list());
        return;
    }
    // 共享锁：事务里 FOR SHARE
    const sess = D.session(App, a, &conn, .{});
    var tx = try sess.begin(.{});
    defer tx.rollback();
    try #expect((try tx.session.query((posts.where(|p| => p.id == 1).select(|p| => p.id)).for_share())
        .to_list()).len == 1);
    try tx.commit();
}

test "窗口函数：row_number、累计的 sum、lag、count（query.win）" for d in dbs {
    switch (d) {
        .sqlite => try case_14(Sqlite),
        .postgres => try case_14(Postgres),
        .mysql => try case_14(Mysql),
    }
}

const RetDoc = query.table("ret_docs").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .status = col.text().auto(), // 库里的默认值
    .created = col.bigint().default(clock),
});

fn case_15(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists ret_docs");
    try D.setup(
        &conn,
        "create table ret_docs(id bigserial primary key, title text, status varchar(20) not null default 'draft', created bigint)"
    );
    const orm = D.session(App, a, &conn, .{});
    const d1 = try orm.insert(RetDoc).value(.{ .id = 0, .title = "t" }).return_entity();
    try #expect(d1.id >= 1 and d1.title == "t" and d1.status == "draft" and d1.created == 1700000000);
    const d2 = try orm.insert(RetDoc).value(.{ .id = 0, .title = "u", .status = "", .created = 5 }).return_entity();
    try #expect(d2.id == d1.id + 1 and d2.created == 5);
}

test "insert_returning：读回整行（自增主键、库里的默认值、@Default 的值）" for d in dbs {
    switch (d) {
        .sqlite => try case_15(Sqlite),
        .postgres => try case_15(Postgres),
        .mysql => try case_15(Mysql),
    }
}

const UpStock = query.table("up_stock").fields(.{
    .id = col.bigint().pk().auto(), .sku = col.text().unique(), .n = col.bigint(), .seen = col.bigint(),
    .note = col.text().nullable()
});

// 撞上已有的行时照原来的值算：on_conflict 后面接 where / select，b 是已有的那一行，query.incoming 是这次给的
fn upsert_computes(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists up_stock");
    try D.setup(
        &conn,
        "create table up_stock(id bigserial primary key, sku varchar(40) not null unique, n bigint not null, seen bigint not null, note varchar(40))"
    );
    const db = D.session(App, a, &conn, .{});
    const all = db.from(UpStock).order_by(|x| => x.sku);
    const add = |rows: []const UpStock| => db.insert(UpStock).values(rows).on_conflict(.{ .conflict = &.{ .sku } })
        .select(|x| => .{ .n = x.n + query.incoming(x.n) }).execute();
    _ = try add(&.{
        .{ .id = 0, .sku = "a", .n = 5, .seen = 1, .note = null },
        .{ .id = 0, .sku = "b", .n = 1, .seen = 1, .note = null }
    });
    _ = try add(&.{
        .{ .id = 0, .sku = "a", .n = 3, .seen = 9, .note = null },
        .{ .id = 0, .sku = "c", .n = 7, .seen = 1, .note = "x" }
    });
    const one = try all.to_list();
    try #expect(one.len == 3
        and one[0].n == 8
        and one[0].seen == 1
        and one[1].n == 1
        and one[2].n == 7
        and one[2].note.! == "x");

    // 程序里的值也行；没给的列（note）不动
    const times: i64 = 10;
    try db.insert(UpStock)
        .value(.{ .sku = "a", .n = 1, .seen = 0, .note = "new" })
        .on_conflict(.{ .conflict = &.{ .sku } })
        .select(|x| => .{ .n = x.n * times + query.incoming(x.n), .note = x.note ?? "none" }).execute();
    try #expect((try all.to_list())[0].n == 81 and (try all.to_list())[0].note.! == "none");

    // where：不满足的不改（MySQL 一列一列判：条件看的那一列排在最后，不然先改了它、后面几列就判错）
    const newer = |sku: []const u8, n: i64, seen: i64| => db.insert(UpStock)
        .value(.{ .sku, .n, .seen })
        .on_conflict(.{ .conflict = &.{ .sku } })
        .where(|x| => x.seen < query.incoming(x.seen))
        .select(|x| => .{ .seen = query.incoming(x.seen), .n = query.incoming(x.n) }).execute();
    _ = try newer("a", 100, 1);
    _ = try newer("b", 200, 2);
    _ = try newer("d", 300, 0);
    const two = try all.to_list();
    try #expect(two.len == 4 and two[0].n == 81 and two[1].n == 200 and two[1].seen == 2 and two[3].n == 300);

    // 只写 where：满足的整行改成这次给的
    try db.insert(UpStock).value(.{ .sku = "b", .n = 1, .seen = 1 }).on_conflict(.{ .conflict = &.{ .sku } })
        .where(|x| => x.n < query.incoming(x.n)).execute();
    try db.insert(UpStock).value(.{ .sku = "c", .n = 9, .seen = 9 }).on_conflict(.{ .conflict = &.{ .sku } })
        .where(|x| => x.n < query.incoming(x.n)).execute();
    const three = try all.to_list();
    try #expect(three[1].n == 200 and three[2].n == 9 and three[2].seen == 9 and three[2].note == null);

    // 条件看了两列、两列都要改：MySQL 怎么排都不对，报错，不悄悄写坏
    const both = db.insert(UpStock).value(.{ .sku = "c", .n = 10, .seen = 10 }).on_conflict(.{ .conflict = &.{ .sku } })
        .where(|x| => x.seen < query.incoming(x.seen) and x.n < 100)
        .select(|x| => .{ .seen = query.incoming(x.seen), .n = x.n + 1 }).execute();
    if (comptime D.kind == .mysql) (try #expect_error(error.on_conflict_reads_what_it_sets, both))
    else {
        _ = try both;
        try #expect((try all.to_list())[2].n == 10);
    }
    // 改什么说了两遍
    try #expect_error(error.on_conflict_says_it_twice, db.insert(UpStock).value(.{ .sku = "c", .n = 1, .seen = 1 })
        .on_conflict(.{ .conflict = &.{ .sku }, .merge = &.{ .n } }).select(|x| => .{ .n = x.n }).execute());
}

test "upsert：照原来的值算（库存累加）、带条件、只写条件" for d in dbs {
    switch (d) {
        .sqlite => try upsert_computes(Sqlite),
        .postgres => try upsert_computes(Postgres),
        .mysql => try upsert_computes(Mysql),
    }
}

const UpUser = query.table("up_users")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.bigint() });

fn case_16(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn, "drop table if exists up_users; create table up_users(id bigint primary key, name text, age bigint)"
    );
    const users = query.Source(UpUser){};
    const orm = D.session(App, a, &conn, .{});
    _ = try orm.insert(UpUser)
        .values(&.{ .{ .id = 1, .name = "alice", .age = 30 }, .{ .id = 2, .name = "bob", .age = 40 } })
        .on_conflict(.{})
        .execute();
    // merge 指定的字段：只改 name，age 不动
    _ = try orm.insert(UpUser)
        .values(&.{.{ .id = 1, .name = "alice2", .age = 99 }})
        .on_conflict(.{ .merge = &.{ .name } })
        .execute();
    // ignore：冲突就什么也不做
    _ = try orm.insert(UpUser)
        .values(&.{.{ .id = 2, .name = "ignored", .age = 1 }})
        .on_conflict(.{ .ignore = true })
        .execute();
    const after = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .age = u.age })).to_list();
    try #expect(after[0].name == "alice2" and after[0].age == 30 and after[1].name == "bob" and after[1].age == 40);
    // only_if_newer：新行的 age 不比现有的大就不改
    _ = try orm.insert(UpUser)
        .values(&.{.{ .id = 1, .name = "older", .age = 20 }})
        .on_conflict(.{ .only_if_newer = .age })
        .execute();
    _ = try orm.insert(UpUser)
        .values(&.{.{ .id = 2, .name = "bob2", .age = 41 }})
        .on_conflict(.{ .only_if_newer = .age })
        .execute();
    const last = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .age = u.age })).to_list();
    try #expect(last[0].name == "alice2" and last[0].age == 30 and last[1].name == "bob2" and last[1].age == 41);
    // update_many：同一组列合成一条语句改几行
    const many = [_]UpUser{ .{ .id = 1, .name = "m1", .age = 50 }, .{ .id = 2, .name = "m2", .age = 60 } };
    try #expect(try orm.update(UpUser).entities(many[0..]).execute() == 2);
    const after_many = try orm.query(users.order_by(|u| => u.id).select(|u| => .{ .name = u.name, .age = u.age }))
        .to_list();
    try #expect(after_many[0].name == "m1"
        and after_many[0].age == 50
        and after_many[1].name == "m2"
        and after_many[1].age == 60);
    // 只有 skip：MySQL 要补一个很大的 LIMIT（不认 LIMIT -1）
    const rest = try orm.query((users.order_by(|u| => u.id).select(|u| => u.id)).skip(1)).to_list();
    try #expect(rest.len == 1 and rest[0] == 2);
    if (comptime D.kind == .sqlite) { // 没有行锁
        try #expect_error(error.unsupported, orm.query((users.select(|u| => u.id)).for_update()).to_list());
        return;
    }
    // 不在事务里锁了也白锁，报错；数一数、有没有不带锁，照常
    const locked = users.where(|u| => u.id == 1).for_update();
    try #expect_error(error.lock_needs_transaction, orm.query(locked).to_list());
    try #expect_error(error.lock_needs_transaction, orm.query(locked).first());
    try #expect(try orm.query(locked).count() == 1 and try orm.query(locked).any());
    // 子查询里不带锁，只有最外面的带
    const with_posts = try orm.query(users.where(|u| => users.any(|v| => v.id > u.id)).for_update()).to_sql();
    const by_list = try orm.query(users.where(|u| => u.id in (users.select(|v| => v.id))).for_update()).to_sql();
    for q in ([_][]const u8{ with_posts.sql, by_list.sql }) {
        try #expect(q.ends_with(" FOR UPDATE") and q.count("FOR UPDATE") == 1);
    }
    // 行锁：conn 的事务锁住 1 号；另一个连接 SKIP LOCKED 跳过它、NOWAIT 立即报错
    const s1 = D.session(App, a, &conn, .{});
    var holder = try s1.begin(.{});
    defer holder.rollback();
    _ = try holder.session.query((users.where(|u| => u.id == 1).select(|u| => u.id)).for_update()).to_list();
    var conn2 = D.open(testing.allocator()) ?? return;
    defer conn2.close();
    const s2 = D.session(App, a, &conn2, .{});
    var other = try s2.begin(.{});
    defer other.rollback();
    const free = try other.session.query((users.order_by(|u| => u.id).select(|u| => u.id)).for_update_skip_locked())
        .to_list();
    try #expect(free.len == 1 and free[0] == 2);
    if (other.session.query((users.where(|u| => u.id == 1).select(|u| => u.id)).for_update_nowait()).to_list()) |_|
        try #expect(false)
    else |_| {}
    other.rollback();
    holder.rollback();
}

test "upsert 的选项：merge 指定字段、ignore、only_if_newer（照 easy-query-ts 的用例）" for d in dbs {
    switch (d) {
        .sqlite => try case_16(Sqlite),
        .postgres => try case_16(Postgres),
        .mysql => try case_16(Mysql),
    }
}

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

fn case_17(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists sv_posts; drop table if exists sv_users; create table sv_users(id bigserial primary key, name text); create table sv_posts(id bigserial primary key, user_id bigint, title varchar(40) unique, amount bigint)"
    );
    const posts = query.Source(SvPost){};
    // 新的父行：插进去、读回主键，子行的 user_id 跟上
    const kids = [_]SvPost{
        .{ .id = 0, .user_id = null, .title = "p1", .amount = 1 },
        .{ .id = 0, .user_id = null, .title = "p2", .amount = 2 }
    };
    const orm = D.session(App, a, &conn, .{});
    const r1 = try orm.save(SvUser, .{ .id = 0, .name = "dave" }, .posts, kids[0..], .{});
    try #expect(r1.parent.id != 0
        and r1.children.len == 2
        and r1.children[0].user_id.! == r1.parent.id
        and r1.children[1].id != 0);
    const uid = r1.parent.id;
    // 按主键对上：改 p1，p2 不在列表里，删掉
    const keep1 = [_]SvPost{.{ .id = r1.children[0].id, .user_id = null, .title = "p1x", .amount = 10 }};
    _ = try orm.save(SvUser, .{ .id = uid, .name = "dave2" }, .posts, keep1[0..], .{ .removed = .delete });
    const t1 = try orm.query(posts.where(|p| => p.user_id == uid).order_by(|p| => p.id).select(|p| => p.title))
        .to_list();
    try #expect(t1.len == 1 and t1[0] == "p1x");
    // 按业务键（title）对上：p1x 改金额、fresh 是新的；列表里没有的留着
    const by_title = [_]SvPost{
        .{ .id = 0, .user_id = null, .title = "fresh", .amount = 5 },
        .{ .id = 0, .user_id = null, .title = "p1x", .amount = 99 }
    };
    _ = try orm.save(SvUser, .{ .id = uid, .name = "dave2" }, .posts, by_title[0..], .{ .key = "title" });
    const t2 = try orm.query(posts.where(|p| => p.user_id == uid)
        .order_by(|p| => p.title)
        .select(|p| => .{ .title = p.title, .amount = p.amount }))
        .to_list();
    try #expect(t2.len == 2 and t2[0].title == "fresh" and t2[1].title == "p1x" and t2[1].amount == 99);
    // 断开：列表里只有 fresh，p1x 的 user_id 写成 NULL（行还在）
    const only_fresh = [_]SvPost{.{ .id = 0, .user_id = null, .title = "fresh", .amount = 6 }};
    _ = try orm.save(SvUser, .{ .id = uid, .name = "dave2" }, .posts, only_fresh[0..], .{
        .key = "title",
        .removed = .unlink
    });
    const t3 = try orm.query(posts.where(|p| => p.title == "p1x").select(|p| => .{ .user_id = p.user_id })).to_list();
    try #expect(t3.len == 1 and t3[0].user_id == null);
    // 出错（title 唯一，两个子行重名）：整个回滚，父行也没插进去
    const users = query.SourceIn(App, SvUser){};
    const dup = [_]SvPost{
        .{ .id = 0, .user_id = null, .title = "same", .amount = 1 },
        .{ .id = 0, .user_id = null, .title = "same", .amount = 2 }
    };
    if (orm.save(SvUser, .{ .id = 0, .name = "eve" }, .posts, dup[0..], .{})) |_| try #expect(false) else |_| {}
    try #expect((try orm.query(users.where(|u| => u.name == "eve").select(|u| => u.id)).to_list()).len == 0);
}

test "save：父行和子行一起存（新的读回主键、子行外键跟上）、按主键 / 业务键对上、删掉 / 断开 / 留着列表里没有的、出错整个回滚" for d in dbs {
    switch (d) {
        .sqlite => try case_17(Sqlite),
        .postgres => try case_17(Postgres),
        .mysql => try case_17(Mysql),
    }
}

const Stamp = query.table("stamps").fields(.{ .id = col.bigint().pk(), .at = col.of(time.DateTime) });

// 同一刻：写成哪个时区的都一样，写进去、当条件比、排序都按时刻
test "带偏移的时刻：和 UTC 写的同一刻相等，先后按时刻" for d in dbs {
    switch (d) {
        .sqlite => try case_same_instant(Sqlite),
        .postgres => try case_same_instant(Postgres),
        .mysql => try case_same_instant(Mysql),
    }
}

fn case_same_instant(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    for sq in [_][]const u8{
        "drop table if exists stamps", "create table stamps(id bigint primary key, at timestamp)"
    } {
        try D.setup(&conn, sq);
    }
    const db = D.session(App, arena.allocator(), &conn, .{});
    const noon = time.DateTime.from_unix(1772600767); // 2026-03-04T05:06:07Z
    _ = try db.insert(Stamp).values(&.{
        .{ .id = 1, .at = noon.in_offset(8 * 3600) }, .{ .id = 2, .at = noon.add_hours(1) },
        .{ .id = 3, .at = noon.add_hours(-1).in_offset(-5 * 3600) },
    }).execute();
    const same = try db.from(Stamp).where(|s| => s.at == noon).to_list();
    try #expect(same.len == 1 and same[0].id == 1 and same[0].at == noon);
    const later = try db.from(Stamp).where(|s| => s.at > noon.in_offset(9 * 3600)).to_list();
    try #expect(later.len == 1 and later[0].id == 2);
    const sorted = try db.from(Stamp).order_by(|s| => s.at).select(|s| => s.id).to_list();
    try #expect(sorted.eql(&.{ 3, 1, 2 }));
    const times = try db.from(Stamp).order_by(|s| => s.at).select(|s| => s.at).to_list(); // 只选一列时刻：是一个值，不是一行
    try #expect(times.len == 3 and times[1] == noon);
}

const Shop = query.table("shops").fields(.{
    .id = col.bigint().pk(), .opens = col.time(), .shuts = col.time().nullable(),
});

test "一天里的时刻：TIME 列建表、写、当条件比、排序、读回来" for d in dbs {
    switch (d) {
        .sqlite => try case_time_of_day(Sqlite),
        .postgres => try case_time_of_day(Postgres),
        .mysql => try case_time_of_day(Mysql),
    }
}

fn case_time_of_day(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.Schema(.{ Shop, Stamp }, .{}), arena.allocator(), &conn, .{});
    try D.setup(&conn, "drop table if exists shops");
    try D.setup(&conn, "drop table if exists stamps");
    try db.create_tables();
    const nine = time.TimeOfDay.of(9, 30);
    _ = try db.insert(Shop).values(&.{
        .{ .id = 1, .opens = nine + .from_ms(500), .shuts = null },
        .{ .id = 2, .opens = nine, .shuts = .of(23, 59, 59) },
        .{ .id = 3, .opens = .{}, .shuts = nine },
    }).execute();
    const open = try db.from(Shop).where(|s| => s.opens >= nine).order_by(|s| => s.opens).to_list();
    try #expect(open.len == 2 and open[0].id == 2 and open[0].shuts == time.TimeOfDay.of(23, 59, 59));
    try #expect(open[1].opens == nine + .from_ms(500) and open[1].shuts == null);
    const at = try db.from(Shop).where(|s| => s.shuts == nine).select(|s| => s.opens).to_list();
    try #expect(at.len == 1 and at[0] == time.TimeOfDay{});
    try #expect(try db.from(Shop).where(|s| => s.opens < s.shuts).count() == 2);
    const parts = try db.from(Shop).where(|s| => s.opens.hour >= 9).order_by(|s| => s.id)
        .select(|s| => .{ .h = s.opens.hour, .m = s.opens.minute, .s = s.opens.second }).to_list();
    try #expect(parts.len == 2 and parts[0].h == 9 and parts[0].m == 30 and parts[0].s == 0);

    // 时刻里的那一段：每天这个时间以后的
    try D.setup(&conn, "drop table if exists stamps");
    try D.setup(
        &conn,
        "create table stamps(id bigint primary key, at " ++ (if (D == Mysql) "datetime(6)"
            else if (D == Sqlite) "text"
            else "timestamptz") ++ ")"
    );
    const day = time.Date{ .year = 2026, .month = 12, .day = 31 };
    _ = try db.insert(Stamp).values(&.{
        .{ .id = 1, .at = nine.on(day) }, .{ .id = 2, .at = time.TimeOfDay.of(8).on(day) },
        .{ .id = 3, .at = time.TimeOfDay.of(20, 15).on(day.add_days(-40)) },
    }).execute();
    const late = try db.from(Stamp).where(|s| => s.at.time_of_day() >= nine).order_by(|s| => s.at.time_of_day())
        .select(|s| => .{ .id = s.id, .t = s.at.time_of_day() }).to_list();
    try #expect(late.len == 2 and late[0].id == 1 and late[0].t == nine and late[1].t == time.TimeOfDay.of(20, 15));
}

// 不满一秒的：PostgreSQL、MySQL 存到微秒，SQLite 存到秒；取秒、秒差、当分组键的比较三家都和内存里一样
test "时刻的小数秒：存得下、取秒不进位、秒差只看整秒、写进 SQL 的字面量对得上" for d in dbs {
    switch (d) {
        .sqlite => try case_under_a_second(Sqlite, "text"),
        .postgres => try case_under_a_second(Postgres, "timestamptz"),
        .mysql => try case_under_a_second(Mysql, "datetime(6)"),
    }
}

fn case_under_a_second(D: type, comptime column: []const u8) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists stamps");
    try D.setup(&conn, "create table stamps(id bigint primary key, at " ++ column ++ ")");
    const db = D.session(App, arena.allocator(), &conn, .{});
    const base = try time.DateTime.parse("2026-03-04T05:06:59.7Z");
    const rows = [_]time.DateTime{ base, base + .from_ms(400), base + .from_ns(1_500_000_000) }; // 59.7、00.1、01.2
    for at, i in rows, [1..) { _ = try db.insert(Stamp).values(&.{.{ .id = i as i64, .at }}).execute(); }

    const back = try db.from(Stamp).order_by(|s| => s.at).select(|s| => s.at).to_list();
    try #expect(back.len == 3);
    for got, want in back, rows { try #expect(got == if (D == Sqlite) want.start_of(.second) else want); }
    try #expect((try db.from(Stamp).where(|s| => s.at == base).to_list()).len == 1);

    const parts = try db.from(Stamp).order_by(|s| => s.id)
        .select(|s| => .{ .second = s.at.second, .since = base.seconds_until(s.at) }).to_list();
    for x, at in parts, rows { try #expect(x.second == at.second and x.since == base.seconds_until(at)); }

    const cut = base.in_offset(8 * 3600);
    const halves = try db.from(Stamp).group_by(|s| => s.at > cut).order_by(|g| => g.key)
        .select(|g| => .{ .late = g.key, .n = g.count() }).to_list();
    try #expect(halves.len == 2 and halves[0].n == 1 and halves[1].n == 2);
}

const TruncDay = query.table("trunc_days")
    .fields(.{ .id = col.bigint().pk(), .title = col.text(), .day = col.of(time.Date) });

fn case_18(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const setup = [_][]const u8{
        "drop table if exists trunc_days", "create table trunc_days(id bigint primary key, title text, day date)",
        "insert into trunc_days values (1, 'launch', '2026-12-20'), (2, 'review', '2027-02-25')",
        "drop table if exists stamps", "create table stamps(id bigint primary key, at timestamp)",
        "insert into stamps values (1, '2026-01-02 03:04:05')"
    };
    for sq in setup {
        try D.setup(&conn, sq);
    }
    const days_q = query.Source(TruncDay){};
    // 2026-12-20 是星期日、2027-02-25 是星期四
    const orm = D.session(App, a, &conn, .{});
    const r = try orm.query(days_q.order_by(|e| => e.day).select(|e| => .{
        .y = dates.trunc_date(e.day, .year),
        .q = dates.trunc_date(e.day, .quarter),
        .m = dates.trunc_date(e.day, .month),
        .w = dates.trunc_date(e.day, .week),
        .d = dates.trunc_date(e.day, .day),
    })).to_list();
    try #expect(r[0].y.month == 1 and r[0].y.day == 1 and r[0].q.month == 10 and r[1].q.month == 1 and r[0].m.day == 1);
    try #expect(r[0].w.month == 12
        and r[0].w.day == 14
        and r[1].w.month == 2
        and r[1].w.day == 22
        and r[1].d.day == 25);
    // 和内存里算的一样
    const mem_w = dates.trunc_date(.{ .year = 2026, .month = 12, .day = 20 }, .week);
    try #expect(mem_w.day == r[0].w.day);
    const dec = time.Date{ .year = 2026, .month = 12, .day = 1 };
    const in_dec = try orm.query(days_q.where(|e| => dates.trunc_date(e.day, .month) == dec).select(|e| => e.title))
        .to_list();
    try #expect(in_dec.len == 1 and in_dec[0] == "launch");
    // DateTime：截到月、到小时
    const stamps = query.Source(Stamp){};
    const s = try orm.query(stamps.select(|x| => .{ .m = dates.trunc(x.at, .month), .h = dates.trunc(x.at, .hour) }))
        .to_list();
    try #expect(s.len == 1
        and s[0].m.month == 1
        and s[0].m.day == 1
        and s[0].m.hour == 0
        and s[0].h.hour == 3
        and s[0].h.minute == 0
        and s[0].h.day == 2);
    // 按格式写成文字（对应 easy-query 的 createTime().format("yyyy-MM-dd")）：和内存里算的一样；条件、分组键、排序里都行
    const f = try orm.query(stamps.select(|x| => .{
        .full = dates.format(a, x.at, "yyyy-MM-dd HH:mm:ss"),
        .cn = dates.format(a, x.at, "yyyy年MM月dd日 HH时mm分ss秒"),
        .odd = dates.format(a, x.at, "'100%'yyyy''MM\\\"dd'T'HH"),
    })).to_list();
    const at = time.DateTime{ .year = 2026, .month = 1, .day = 2, .hour = 3, .minute = 4, .second = 5 };
    try #expect(f[0].full == "2026-01-02 03:04:05"
        and f[0].cn == dates.format(a, at, "yyyy年MM月dd日 HH时mm分ss秒")
        and f[0].odd == dates.format(a, at, "'100%'yyyy''MM\\\"dd'T'HH"));
    const months = [_][]const u8{ "2026/12", "2027/01" };
    const by_month = try orm.query(days_q.where(|e| => dates.format(a, e.day, "yyyy/MM") in months[0..])
        .select(|e| => e.title))
        .to_list();
    try #expect(by_month.len == 1 and by_month[0] == "launch");
    const groups = try orm.query(days_q.group_by(|e| => dates.format(a, e.day, "yyyy"))
        .order_by(|g| => g.key)
        .select(|g| => .{ .year = g.key, .n = g.count() }))
        .to_list();
    try #expect(groups.len == 2 and groups[0].year == "2026" and groups[1].year == "2027" and groups[1].n == 1);
    try #expect(try orm.query(days_q.where(|e| => dates.format(a, e.day, "yyyy-MM-dd").starts_with("2027")))
        .count() == 1);
}

test "日期截断：query.dates 的 trunc_date / trunc（年、季度、月、周、日、小时）" for d in dbs {
    switch (d) {
        .sqlite => try case_18(Sqlite),
        .postgres => try case_18(Postgres),
        .mysql => try case_18(Mysql),
    }
}

const NsUser = query.table("ns_users")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .age = col.bigint().nullable() });

fn case_19(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists ns_users; create table ns_users(id bigint primary key, name text, age bigint); insert into ns_users values (1, 'alice', 30), (2, 'bob', null), (3, 'carol', 25)"
    );
    const users = query.Source(NsUser){};
    const none: ?i64 = null;
    const orm = D.session(App, a, &conn, .{});
    const n1 = try orm.query(users.where(|u| => nulls.same(u.age, none)).order_by(|u| => u.id).select(|u| => u.name))
        .to_list();
    try #expect(n1.len == 1 and n1[0] == "bob");
    const thirty: ?i64 = 30;
    const n2 = try orm.query(users.where(|u| => nulls.same(u.age, thirty)).order_by(|u| => u.id).select(|u| => u.name))
        .to_list();
    try #expect(n2.len == 1 and n2[0] == "alice");
    // 和自己比：same 连 NULL 也相等；普通的 == 碰到 NULL 得不到 bob
    const n3 = try orm.query(users.where(|u| => nulls.same(u.age, u.age)).order_by(|u| => u.id).select(|u| => u.name))
        .to_list();
    try #expect(n3.len == 3);
    const n4 = try orm.query(users.where(|u| => u.age == u.age).order_by(|u| => u.id).select(|u| => u.name)).to_list();
    try #expect(n4.len == 2 and n4[1] == "carol");
    // x in 切片（运行时的一串值，渲染时展开成几个占位符）、not in、空的；x in 区间
    const want = [_]i64{ 1, 3 };
    const picked = try orm.query(users.where(|u| => u.id in want[0..]).order_by(|u| => u.id).select(|u| => u.name))
        .to_list();
    try #expect(picked.len == 2 and picked[0] == "alice" and picked[1] == "carol");
    const rest = try orm.query(users.where(|u| => u.id not in want[0..]).select(|u| => u.name)).to_list();
    try #expect(rest.len == 1 and rest[0] == "bob");
    // 直接列出几个值：同普通代码的 x == a or x == b；一个都没列是假的
    const bob = "bob";
    const listed = try orm.query(users.where(|u| => u.name in .{ bob, "carol", "nobody" })
        .order_by(|u| => u.id)
        .select(|u| => u.name))
        .to_list();
    try #expect(listed.len == 2 and listed[1] == "carol");
    try #expect((try orm.query(users.where(|u| => u.id not in .{ 1, 3 }).select(|u| => u.id)).to_list()).len == 1);
    try #expect((try orm.query(users.where(|u| => u.id in .{ 1, in [3..9] }).select(|u| => u.id)).to_list()).len == 2); // 列出的里面有一段
    const empty: []const i64 = &.{};
    try #expect((try orm.query(users.where(|u| => u.id in empty).select(|u| => u.id)).to_list()).len == 0);
    try #expect((try orm.query(users.where(|u| => u.id in [2..3]).order_by(|u| => u.id).select(|u| => u.id))
        .to_list()).len == 2);
    const half = try orm.query(users.where(|u| => u.id in [1..3)).order_by(|u| => u.id).select(|u| => u.id)).to_list();
    try #expect(half.len == 2 and half[1] == 2);
    // UNION ALL / UNION：两条查询的成员各带自己的参数；成员里有 orderby 报错
    const first_id: i64 = 1;
    const from_id: i64 = 2;
    const one = users.where(|u| => u.id == first_id).select(|u| => .{ .name = u.name });
    const later = users.where(|u| => u.id >= from_id).select(|u| => .{ .name = u.name });
    const both = try orm.query(one.union_all(a, later)).to_list();
    try #expect(both.len == 3);
    try #expect((try orm.query(one.union_all(a, one)).to_list()).len == 2);
    const once = try orm.query(one.union_distinct(a, one)).to_list();
    try #expect(once.len == 1 and once[0].name == "alice");
    const sorted = users.order_by(|u| => u.id).select(|u| => .{ .name = u.name });
    if (orm.query(sorted.union_all(a, later)).to_list()) |_| try #expect(false)
    else |e| try #expect(e == error.union_member_ordered);
    // 原生 SQL：? 换成方言的占位符、切片展开、Ident 是加引号的标识符；字符串里的 ? 不算；空的列表、个数对不上报错
    const raw_ids = [_]i64{ 1, 3 };
    const raw_names = try orm.sql_query(
        "select name from ns_users where id in (?) and name <> ? order by id",
        .{ raw_ids[0..], "x" },
        []const u8
    );
    try #expect(raw_names.len == 2 and raw_names[0] == "alice" and raw_names[1] == "carol");
    const changed = try orm.sql_exec("update ? set age = ? where id = ?", .{
        query.Ident{ .name = "ns_users" },
        40 as i64,
        1 as i64
    });
    try #expect(changed.affected == 1);
    const quoted = try orm.sql_query("select name from ns_users where name = 'a?b' or id = ?", .{2 as i64}, []const u8);
    try #expect(quoted.len == 1 and quoted[0] == "bob");
    const nothing: []const i64 = &.{};
    if (orm.sql_query("select name from ns_users where id in (?)", .{nothing}, []const u8)) |_| try #expect(false)
    else |e| try #expect(e == error.empty_list);
    if (orm.sql_query("select name from ns_users where id = ? and age = ?", .{1 as i64}, []const u8)) |_|
        try #expect(false)
    else |e| try #expect(e == error.placeholder_count);
}

test "空值也能比的相等：query.nulls 的 same（IS / IS NOT DISTINCT FROM / <=>）" for d in dbs {
    switch (d) {
        .sqlite => try case_19(Sqlite),
        .postgres => try case_19(Postgres),
        .mysql => try case_19(Mysql),
    }
}

const Settings = struct { theme: []const u8, level: i64, tags: []const []const u8 };
const JProfile = struct { name: []const u8, level: i64 };
const JProf = struct { profile: JProfile }; // 合并以后读原文看 profile（Settings 里没有这个字段）

const Pref = query.table("j_prefs").fields(.{
    .id = col.bigint().pk(),
    .settings = col.json(Settings),
    .extra = col.json(Settings).nullable(),
});

fn case_20(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn, "drop table if exists j_prefs; create table j_prefs(id bigint primary key, settings jsonb, extra jsonb)"
    );
    const prefs = query.SourceIn(App, Pref){};
    const tags = [_][]const u8{ "x", "y" };
    const orm = D.session(App, a, &conn, .{});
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
    var first = rows[0];
    first.settings.level = 5;
    try #expect(try orm.update(Pref).entity(first).execute() == 1);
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
    // 有没有第 n 个（对应 jsonHas）：写 count() > n，空数组也算得出；空数组直接取下标读不成（元素不可空），报错、不会悄悄给空串
    const has = try orm.query(prefs.order_by(|p| => p.id)
        .select(|p| => .{ .n = p.settings.tags.count(), .has = p.settings.tags.count() > 2 }))
        .to_list();
    try #expect(has.len == 2 and has[0].has and has[1].n == 0 and !has[1].has);
    if (orm.query(prefs.where(|p| => p.id == 2).select(|p| => p.settings.tags[0])).to_list()) |_| try #expect(false)
    else |_| {}
}

test "JSON 列：@Column(.{ .store = .json }) 写成 JSON 文本、读回来解析成结构体（整行、直接选、按主键改、可空）" for d in dbs {
    switch (d) {
        .sqlite => try case_20(Sqlite),
        .postgres => try case_20(Postgres),
        .mysql => try case_20(Mysql),
    }
}

const NavUser = query.table("nav_users").fields(.{ .id = col.bigint().pk(), .name = col.text() });

const NavOrder = query.table("nav_orders").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .total = col.bigint(),
    .note = col.text(),
});

fn case_21(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists nav_orders; drop table if exists nav_users; create table nav_users(id bigint primary key, name text); create table nav_orders(id bigint primary key, user_id bigint, total bigint, note text); insert into nav_users values (1, 'ada'), (2, 'bob'); insert into nav_orders values (1, 1, 10, 'a'), (2, 2, 20, 'b'), (3, 2, 30, 'c')"
    );
    const orders = query.SourceIn(App, NavOrder){};
    // update_only：只改 note，total 不动
    const orm = D.session(App, a, &conn, .{});
    try #expect(try orm.update(NavOrder)
        .entity(.{ .id = 1, .user_id = 1, .total = 999, .note = "changed" })
        .only(&.{ .note })
        .execute() == 1);
    const o1 = try orm.query(orders.where(|o| => o.id == 1).select(|o| => .{ .total = o.total, .note = o.note }))
        .to_list();
    try #expect(o1[0].total == 10 and o1[0].note == "changed");
    // x in 子查询：子查询存在变量里、直接写在 in 后面；not in；再聚合
    const nav_users = query.Source(NavUser){};
    const bob_name = "bob";
    const bobs = nav_users.where(|u| => u.name == bob_name).select(|u| => u.id);
    const of_bob = try orm.query(orders.where(|o| => o.user_id in bobs).order_by(|o| => o.id).select(|o| => o.id))
        .to_list();
    try #expect(of_bob.len == 2 and of_bob[0] == 2 and of_bob[1] == 3);
    const not_bob = try orm.query(orders.where(|o| => o.user_id not in bobs).select(|o| => o.id)).to_list();
    try #expect(not_bob.len == 1 and not_bob[0] == 1);
    const of_ada = try orm.query(orders.where(|o| => o.user_id in (nav_users.where(|u| => u.name == "ada")
        .select(|u| => u.id)))
        .select(|o| => o.id))
        .to_list();
    try #expect(of_ada.len == 1 and of_ada[0] == 1);
    try #expect(try orm.query(orders.where(|o| => o.user_id in bobs).select(|o| => o.id)).count() == 2);
    // 两个 from：cross join（条件写在 where 里）；不带条件是每一对
    const pairs = try orm.query(orders.cross_join(nav_users)
        .where(|o, u| => o.user_id == u.id)
        .order_by(|o, u| => o.id)
        .select(|o, u| => .{ .id = o.id, .name = u.name }))
        .to_list();
    try #expect(pairs.len == 3 and pairs[0].name == "ada" and pairs[2].name == "bob");
    try #expect(try orm.query(orders.cross_join(nav_users).select(|o, u| => o.id)).count() == 6);
    // 条件里有导航（多对一的 LEFT JOIN）：只改、只删 bob 的订单
    const bob = "bob";
    try #expect(try orm.query(orders.where(|o| => o.user.name == bob).select(|o| => o.id))
        .set(.{ .total = 0 }) == 2);
    const totals = try orm.query(orders.order_by(|o| => o.id).select(|o| => o.total)).to_list();
    try #expect(totals[0] == 10 and totals[1] == 0 and totals[2] == 0);
    try #expect(try orm.query(orders.where(|o| => o.user.name == bob).select(|o| => o.id)).delete() == 2);
    try #expect((try orm.query(orders.select(|o| => o.id)).to_list()).len == 1);
}

test "update_only 只改给的列；按条件改、删的条件里有导航（连表放进主键 IN 的子查询）" for d in dbs {
    switch (d) {
        .sqlite => try case_21(Sqlite),
        .postgres => try case_21(Postgres),
        .mysql => try case_21(Mysql),
    }
}

const JItem = struct { sku: []const u8, qty: i64 };
const JBody = struct { items: []const JItem };

const JOrder = query.table("j_orders").fields(.{ .id = col.bigint().pk(), .body = col.json(JBody) });

fn case_22(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists j_orders; create table j_orders(id bigint primary key, body jsonb)");
    const jorders = query.Source(JOrder){};
    const items1 = [_]JItem{ .{ .sku = "A1", .qty = 1 }, .{ .sku = "B2", .qty = 5 } };
    const items2 = [_]JItem{.{ .sku = "A1", .qty = 3 }};
    const orm = D.session(App, a, &conn, .{});
    _ = try orm.insert(JOrder)
        .values(&.{
            .{ .id = 1, .body = .{ .items = items1[0..] } },
            .{ .id = 2, .body = .{ .items = items2[0..] } },
            .{ .id = 3, .body = .{ .items = &.{} } }
        })
        .execute();
    // 数组里有某个元素满足条件（字符串、整数各一个）
    const a1 = try orm.query(jorders.where(|o| => o.body.items.any(|i| => i.sku == "A1"))
        .order_by(|o| => o.id)
        .select(|o| => o.id))
        .to_list();
    try #expect(a1.len == 2 and a1[0] == 1 and a1[1] == 2);
    const big: i64 = 5;
    const many = try orm.query(jorders.where(|o| => o.body.items.any(|i| => i.qty >= big)).select(|o| => o.id))
        .to_list();
    try #expect(many.len == 1 and many[0] == 1);
    // 数组里有几个
    const none = try orm.query(jorders.where(|o| => o.body.items.count() == 0).select(|o| => o.id)).to_list();
    try #expect(none.len == 1 and none[0] == 3);
}

test "按 JSON 数组的元素过滤：o.body.items.any(|i| => …) / count()（json_each / jsonb_array_elements / JSON_TABLE）" for d in dbs {
    switch (d) {
        .sqlite => try case_22(Sqlite),
        .postgres => try case_22(Postgres),
        .mysql => try case_22(Mysql),
    }
}

const PersonEnc = query.table("people_enc").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .ssn = col.text().encrypted("default"),
});

fn filled_key(b: u8) [32]u8 {
    var k: [32]u8 = undefined;
    for *x in k[0..] { x.* = b; }
    return k;
}

fn case_23(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn, "drop table if exists people_enc; create table people_enc(id bigserial primary key, name text, ssn text)"
    );
    const keys = [_]DataKey{.{ .name = "default", .key = filled_key(3) }};
    const s = D.session(App, a, &conn, .{ .keys = keys[0..] });
    _ = try s.insert(PersonEnc)
        .values(&.{ .{ .id = 0, .name = "ada", .ssn = "111-11" }, .{ .id = 0, .name = "bob", .ssn = "222-22" } })
        .execute();
    const people = query.SourceIn(App, PersonEnc){};
    const rows = try s.query(people.order_by(|p| => p.name).select(|p| => p)).to_list();
    const orm = D.session(App, a, &conn, .{});
    try #expect(rows.len == 2 and rows[0].ssn == "111-11" and rows[1].ssn == "222-22");
    const raw = try orm.all(.{ .sql = "select ssn from people_enc order by id", .params = &.{} }, []const u8);
    try #expect(raw[0].starts_with("enc1:"));
    if (orm.query(people.select(|p| => p)).to_list()) |_| try #expect(false)
    else |e| try #expect(e == error.key_missing);
}

test "@Encrypted：会话带密钥，写入加密、读出解密；库里存的是密文；没有密钥报 key_missing" for d in dbs {
    switch (d) {
        .sqlite => try case_23(Sqlite),
        .postgres => try case_23(Postgres),
        .mysql => try case_23(Mysql),
    }
}

// 事务里先改 1 号，再改 other 号且要正好改到一行（easy-query 的 expectRows：basalt 里是 if + return error，defer 的 rollback 兜住）
fn bump_then_expect(s: $Ses, users: $U, other: i64) !void {
    var tx = try s.begin(.{});
    defer tx.rollback();
    _ = try tx.session.query(users.where(|u| => u.id == 1).select(|u| => .{ .age = 8 as i64 })).update();
    if (try tx.session.query(users.where(|u| => u.id == other).select(|u| => .{ .age = 9 as i64 })).update() != 1)
        return error.not_exactly_one;
    try tx.commit();
}

// 先存多对一的目标（公司），再存父行和第一层（用户和帖子），再用帖子带回的主键存第二层（评论）；一个事务里，哪一步出错整个回滚
fn save_tree(s: $Ses) !void {
    var tx = try s.begin(.{});
    defer tx.rollback();
    const co = try tx.session.insert(DnCompany).value(.{ .id = 3, .name = "initech" }).return_entity();
    const saved = try tx.session.save(
        DnUser,
        .{ .id = 5, .company_id = co.id, .name = "erin", .age = 1 },
        .posts,
        &.{.{ .id = 10, .user_id = 0, .title = "p1" }},
        .{}
    );
    _ = try tx.session.save(
        DnPost,
        saved.children[0],
        .comments,
        &.{ .{ .id = 10, .post_id = 0, .body = "c1" }, .{ .id = 11, .post_id = 0, .body = "c2" } },
        .{}
    );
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

// 视图：可复用的投影（更多的在后面“视图（query.view）”那条用例）
const dn_post_card = query.view(App, DnPost, |p| => .{ .title = p.title, .uid = p.user_id });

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

fn case_24(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists dn_comments; drop table if exists dn_posts; drop table if exists dn_users; drop table if exists dn_companies; create table dn_companies(id bigint primary key, name text); create table dn_users(id bigint primary key, company_id bigint, name text, age bigint); create table dn_posts(id bigint primary key, user_id bigint, title text); create table dn_comments(id bigint primary key, post_id bigint, body text); insert into dn_companies values (1, 'acme'), (2, 'globex'); insert into dn_users values (1, 1, 'alice', 30), (2, 2, 'bob', 17), (3, null, 'carol', 40); insert into dn_posts values (1, 1, 'hi'), (2, 2, 'yo'); insert into dn_comments values (1, 1, 'nice'), (2, 1, 'thanks')"
    );
    const users = query.SourceIn(App, DnUser){};
    const companies = query.SourceIn(App, DnCompany){};
    // (成年且叫 alice) 或者没有公司（可空的导航：LEFT JOIN 出来是 NULL）
    const orm = D.session(App, a, &conn, .{});
    try #expect(try orm.query(users.where(|u| => (u.age >= 18 and u.name == "alice") or u.company.id == null)
        .select(|u| => u.id))
        .count() == 2);
    try #expect(try orm.query(users.where(|u| => !(u.age >= 18)).select(|u| => u.id)).count() == 1);
    // 公司里有人的帖子有评论：any 里再 any（相关子查询套相关子查询）
    const with_comments = try orm.query(companies.where(|c| => c.users.any(|u| => u.posts.any(|p| => p.comments.any(|m| => m.id > 0))))
        .select(|c| => c.name))
        .to_list();
    try #expect(with_comments.len == 1 and with_comments[0] == "acme");
    const with_posts = try orm.query(companies.where(|c| => c.users.any(|u| => u.posts.count() > 0))
        .order_by(|c| => c.id)
        .select(|c| => c.name))
        .to_list();
    try #expect(with_posts.len == 2);
    // 可空的导航、带条件的聚合、关系上的 max、套着的对象
    const stats = try orm.query(users.order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .company = u.company.name,
        .stats = .{
            .posts = u.posts.count(),
            .hi = u.posts.count(|p| => p.title == "hi"),
            .max = u.posts.max(|p| => p.title)
        },
    })).to_list();
    try #expect(stats.len == 3 and stats[0].company.! == "acme" and stats[2].company == null);
    try #expect(stats[0].stats.posts == 1
        and stats[0].stats.hi == 1
        and stats[1].stats.hi == 0
        and stats[2].stats.posts == 0);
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
    const all_h = try orm.query(users.where(|u| => u.posts.all(|p| => p.title.starts_with("h")))
        .order_by(|u| => u.id)
        .select(|u| => u.name))
        .to_list();
    try #expect(all_h.len == 2 and all_h[0] == "alice" and all_h[1] == "carol");
    const distinct_titles = try orm.query(users.order_by(|u| => u.id)
        .select(|u| => .{ .n = u.posts.count_distinct(|p| => p.title), .every = u.posts.all(|p| => p.id > 0) }))
        .to_list();
    try #expect(distinct_titles.len == 3
        and distinct_titles[0].n == 1
        and distinct_titles[2].n == 0
        and distinct_titles[2].every);
    // 标量子查询：关系里排好序的第一行 / 第 i 行的一个值（没有是 null）；也能放在 where 里
    const firsts = try orm.query(dn_posts.order_by(|p| => p.id).select(|p| => .{
        .first = (p.comments.order_by(|c| => c.id).select(|c| => c.body)).first(),
        .second = (p.comments.order_by(|c| => c.id).select(|c| => c.body)).at(1),
    })).to_list();
    try #expect(firsts.len == 2
        and firsts[0].first.! == "nice"
        and firsts[0].second.! == "thanks"
        and firsts[1].first == null);
    const latest = try orm.query(users.order_by(|u| => u.id)
        .select(|u| => .{ .latest = (u.posts.order_by_desc(|p| => p.id).select(|p| => p.title)).first() }))
        .to_list();
    try #expect(latest[0].latest.! == "hi" and latest[1].latest.! == "yo" and latest[2].latest == null);
    const yo = try orm.query(users.where(|u| => (u.posts.order_by(|p| => p.id).select(|p| => p.title)).first() == "yo")
        .select(|u| => u.name))
        .to_list();
    try #expect(yo.len == 1 and yo[0] == "bob");
    // one_of_many：一对多里排序取第一行，当一对一读（LEFT JOIN，ON 里挑那一行的主键）；select、where 都能用
    const latest_c = try orm.query(dn_posts.order_by(|p| => p.id)
        .select(|p| => .{ .id = p.id, .last = p.latest_comment.body }))
        .to_list();
    try #expect(latest_c.len == 2 and latest_c[0].last.! == "thanks" and latest_c[1].last == null);
    const by_latest = try orm.query(users.where(|u| => u.latest_post.title == "yo").select(|u| => u.name)).to_list();
    try #expect(by_latest.len == 1 and by_latest[0] == "bob");
    const latest_u = try orm.query(users.order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .latest = u.latest_post.title }))
        .to_list();
    try #expect(latest_u[0].latest.! == "hi" and latest_u[2].latest == null);
    // include：整行带上关联的行——整个实体（展开成列再读回）、多对一的导航（没配上是 null）、一对多的列表（select p 是整行）
    const inc = try orm.query(users.where(|u| => u.id <= 3)
        .order_by(|u| => u.id)
        .select(|u| => .{ .user = u, .company = u.company, .posts = u.posts.order_by(|p| => p.id).select(|p| => p) }))
        .to_list();
    try #expect(inc.len == 3
        and inc[0].user.name == "alice"
        and inc[0].user.age == 30
        and inc[0].company.!.name == "acme"
        and inc[1].company.!.name == "globex"
        and inc[2].company == null);
    try #expect(inc[0].posts.items.len == 1
        and inc[0].posts.items[0].title == "hi"
        and inc[0].posts.items[0].user_id == 1
        and inc[2].posts.items.len == 0);
    // 出口方法：first / first_or_error / single / find / find_or_error / to_sql / fetch_map
    try #expect((try orm.query(users.order_by(|u| => u.id).select(|u| => u.name)).first()).! == "alice");
    try #expect((try orm.query(users.where(|u| => u.id < 0).select(|u| => u.name)).first()) == null);
    if (orm.query(users.where(|u| => u.id < 0).select(|u| => u.name)).first_or_error()) |_| try #expect(false)
    else |e| try #expect(e == error.no_rows);
    try #expect((try orm.query(users.where(|u| => u.name == "bob").select(|u| => u.id)).single()) == 2);
    if (orm.query(users.select(|u| => u.id)).single()) |_| try #expect(false)
    else |e| try #expect(e == error.many_rows);
    try #expect((try orm.find(DnUser, 3)).!.name == "carol" and (try orm.find(DnUser, 99)) == null);
    if (orm.find_or_error(DnUser, 99)) |_| try #expect(false) else |e| try #expect(e == error.no_rows);
    const shown = try orm.query(users.where(|u| => u.age > 18).select(|u| => u.name)).to_sql();
    try #expect(shown.sql.starts_with("SELECT") and shown.sql.contains("> 18"));
    var by_name = try orm.query(users.where(|u| => u.id <= 3).select(|u| => .{ .name = u.name, .age = u.age }))
        .to_map(.name);
    defer by_name.deinit(a);
    try #expect(by_name.get("bob").!.age == 17 and by_name.get("nobody") == null);
    var ages = try orm.query(users.select(|u| => u.age >= 18)).to_set(); // 收成集合：只剩不一样的
    defer ages.deinit(a);
    try #expect(ages.len() == 2 and ages.contains(true) and ages.contains(false));
    // 视图：整个 select、嵌套投影里、另一个对象里都能用
    const cards = try orm.query(dn_posts.order_by(|p| => p.id).select(|p| => dn_post_card(p))).to_list();
    try #expect(cards.len == 2 and cards[0].title == "hi" and cards[1].uid == 2);
    const with_cards = try orm.query(users.where(|u| => u.id <= 3)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .posts = u.posts.order_by(|p| => p.id).select(|p| => dn_post_card(p)) }))
        .to_list();
    try #expect(with_cards[0].posts.items[0].title == "hi" and with_cards[2].posts.items.len == 0);
    const mixed = try orm.query(dn_posts.where(|p| => p.id == 2)
        .select(|p| => .{ .card = dn_post_card(p), .id = p.id }))
        .to_list();
    try #expect(mixed.len == 1 and mixed[0].card.title == "yo" and mixed[0].id == 2);
    // 拦截器的过滤：根表、导航连进来的表（条件进 ON：帖子都在，bob 的帖子作者是 null）、关系上的 count、嵌套投影都带上
    var adults = Adults{};
    const adult_ics = [_]query.Interceptor{&adults as query.Interceptor};
    const grown = D.session(App, a, &conn, .{ .interceptors = adult_ics[0..] });
    try #expect(try grown.query(users.select(|u| => u.id)).count() == 2);
    try #expect(try grown.query((users.select(|u| => u.id)).no_interceptor("adults")).count() == 3);
    const authors = try grown.query(dn_posts.order_by(|p| => p.id).select(|p| => .{ .author = p.user.name })).to_list();
    try #expect(authors.len == 2 and authors[0].author.! == "alice" and authors[1].author == null);
    const per_co = try grown.query(companies.order_by(|c| => c.id)
        .select(|c| => .{ .n = c.users.count(), .names = c.users.order_by(|u| => u.id).select(|u| => u.name) }))
        .to_list();
    try #expect(per_co[0].n == 1
        and per_co[0].names.items.len == 1
        and per_co[1].n == 0
        and per_co[1].names.items.len == 0);
    // 函数库：转换、nullif（if … null）、文字模板（插值）、带 NULL 的 max / min（?? 写明）、不以 … 开头
    const fx = try orm.query(users.where(|u| => u.name == "alice").select(|u| => .{
        .dbl = u.age as f64,
        .nulled = if (u.age == 30) null else u.age,
        .kept = if (u.age == 31) null else u.age,
        .label = $"用户 {u.name}，{u.age} 岁",
        .hi = u.age.max(40),
        .lo = u.age.min(20),
    })).to_list();
    try #expect(fx[0].dbl == 30.0
        and fx[0].nulled == null
        and fx[0].kept.! == 30
        and fx[0].label == "用户 alice，30 岁"
        and fx[0].hi == 40
        and fx[0].lo == 20);
    const not_a = try orm.query(users.where(|u| => !u.name.starts_with("a") and !u.name.ends_with("ol"))
        .order_by(|u| => u.id)
        .select(|u| => u.name))
        .to_list();
    try #expect(not_a.len == 1 and not_a[0] == "bob");
    // 显式连接：三张表、条件在连进来的表上、数一数、分页
    const dn_comments = query.Source(DnComment){};
    const three = users.join(dn_posts, |u, p| => u.id == p.user_id)
        .join(dn_comments, |u, p, c| => p.id == c.post_id)
        .where(|u, p, c| => u.name == "alice" and c.body.contains("n"))
        .order_by(|u, p, c| => c.id)
        .select(|u, p, c| => .{ .title = p.title, .body = c.body });
    const three_rows = try orm.query(three).to_list();
    try #expect(three_rows.len == 2 and three_rows[0].body == "nice" and three_rows[1].body == "thanks");
    try #expect(try orm.query(three).count() == 2);
    try #expect((try orm.query(three).page(1, 1)).total == 2);
    // 连进来的表上的导航
    const owners = try orm.query(users.join(dn_posts, |u, p| => u.id == p.user_id)
        .where(|u, p| => p.user.name == "bob")
        .select(|u, p| => .{ .title = p.title, .owner = p.user.name }))
        .to_list();
    try #expect(owners.len == 1 and owners[0].owner.! == "bob");
    // 自连接：同公司的不同用户
    try D.setup(&conn, "insert into dn_users values (4, 1, 'dave', 20)");
    const pairs = try orm.query(users.join(users, |x, y| => x.company_id == y.company_id)
        .where(|x, y| => x.id != y.id)
        .order_by(|x, y| => x.id)
        .select(|x, y| => .{ .a = x.name, .b = y.name }))
        .to_list();
    try #expect(pairs.len == 2 and pairs[0].a == "alice" and pairs[0].b == "dave");
    // 连一个分组的派生表
    const per_user = dn_posts.group_by(|p| => p.user_id).select(|g| => .{ .user_id = g.key, .posts = g.count() });
    const with_stats = try orm.query(users.left_join(per_user, |u, st| => u.id == st.user_id)
        .order_by(|u, st| => u.id)
        .select(|u, st| => .{ .name = u.name, .posts = st.posts ?? 0 }))
        .to_list();
    try #expect(with_stats.len == 4 and with_stats[0].posts == 1 and with_stats[2].posts == 0);
    // 值是表达式的按条件改：age = age + 1
    try #expect(try orm.query(users.where(|u| => u.name == "alice")
        .select(|u| => .{ .age = u.age + 1, .name = "alice2" }))
        .update() == 1);
    const alice2 = try orm.query(users.where(|u| => u.id == 1).select(|u| => .{ .name = u.name, .age = u.age }))
        .to_list();
    try #expect(alice2[0].name == "alice2" and alice2[0].age == 31);
    // 条件里是一对多的 any：只改有 "yo" 帖子的人
    try #expect(try orm.query(users.where(|u| => u.posts.any(|p| => p.title == "yo")).select(|u| => u.id))
        .set(.{ .age = 99 }) == 1);
    // 改到的行数不对：报错、整个事务回滚
    const dn_s = D.session(App, a, &conn, .{});
    try bump_then_expect(dn_s, users, 1);
    if (bump_then_expect(dn_s, users, -1)) |_| try #expect(false) else |e| try #expect(e == error.not_exactly_one);
    const after = try orm.query(users.where(|u| => u.id == 1).select(|u| => u.age)).to_list();
    try #expect(after[0] == 9);
    // 存一棵：公司 → 用户和帖子 → 帖子的评论
    try save_tree(dn_s);
    const erin = try orm.query(users.where(|u| => u.id == 5)
        .select(|u| => .{
            .company = u.company.name,
            .with_comments = u.posts.count(|p| => p.comments.any(|c| => c.id > 0))
        }))
        .to_list();
    try #expect(erin.len == 1 and erin[0].company.! == "initech" and erin[0].with_comments == 1);
    // 删一行和它拥有的子行：帖子 1 和它的两条评论；再删一次给 false
    try #expect(try dn_s.remove(DnPost, 1, &.{ .comments }));
    try #expect(!(try dn_s.remove(DnPost, 1, &.{ .comments })));
    try #expect(try orm.query(dn_comments.where(|c| => c.post_id == 1).select(|c| => c.id)).count() == 0);
    try #expect(try orm.query(dn_comments.select(|c| => c.id)).count() == 2);
}

test "条件的组合（and / or / !、可空的导航）；导航套导航的子查询（any 里再 any）" for d in dbs {
    switch (d) {
        .sqlite => try case_24(Sqlite),
        .postgres => try case_24(Postgres),
        .mysql => try case_24(Mysql),
    }
}

const LkUser = query.table("lk_users").fields(.{ .id = col.bigint().pk(), .age = col.bigint() });

// 一个线程：自己的连接，事务里先锁 1 号行、再读、睡一会儿、写回 age + 1（不锁的话几个线程读到同一个值，加的数会丢）
fn BumpLocked(D: type) type {
    return struct {
        pub fn run() !void {
            var arena = mem.Arena.init(mem.c_allocator());
            defer arena.deinit();
            const a = arena.allocator();
            var conn = D.open(mem.c_allocator()) ?? return error.no_database;
            defer conn.close();
            const s = D.session(App, a, &conn, .{});
            var tx = try s.begin(.{});
            defer tx.rollback();
            if (!try tx.lock(LkUser, 1)) return error.missing_row;
            const users = query.Source(LkUser){};
            const age = (try tx.session.query(users.where(|u| => u.id == 1).select(|u| => u.age)).to_list())[0];
            thread.sleep(time.Duration.from_ms(5));
            _ = try tx.session.query(users.where(|u| => u.id == 1).select(|u| => .{ .age = age + 1 })).update();
            try tx.commit();
        }
    };
}

// 表连得多的查询单独一个函数、用自己的表：查询值大（几十 KB 一条），都堆在 case_24 里栈不够；
// 各条用例在 MySQL / PostgreSQL 上是同一个库、并行跑，表名不能和别的用例一样
const MtUser = query.table("mt_users")
    .fields(.{ .id = col.bigint().pk(), .name = col.text().length(40), .age = col.bigint() });

const MtPost = query.table("mt_posts")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text().length(40) });

const MtApp = query.Schema(.{ .MtUser = MtUser, .MtPost = MtPost }, .{ .MtUser = .{ .posts = query.many(MtPost, .{
    .from = .id,
    .to = .user_id
}) } });

fn case_61(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(MtApp, a, &conn, .{});
    orm.drop_table(MtPost) catch {};
    orm.drop_table(MtUser) catch {};
    try orm.create_table(MtUser);
    try orm.create_table(MtPost);
    _ = try orm.insert(MtUser)
        .values(&.{ .{ .id = 1, .name = "alice", .age = 30 }, .{ .id = 2, .name = "bob", .age = 17 } })
        .execute();
    _ = try orm.insert(MtPost)
        .values(&.{ .{ .id = 1, .user_id = 1, .title = "hi" }, .{ .id = 2, .user_id = 2, .title = "yo" } })
        .execute();
    const users = query.SourceIn(MtApp, MtUser){};
    // 连四十张表（不设上限：连接的源指回这里，不按张数拷进查询值；原来最多十张）：同一张表自己连自己，用不到的表写 _
    const forty = try orm.query(users
        .join(users, |t, q| => t.id == q.id)
        .join(users, |t, _, q| => t.id == q.id)
        .join(users, |t, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id)
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .join(
            users,
            |t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.id == q.id
        )
        .where(|t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => t.name == "alice"
            and q.age == 30)
        .select(|t, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, q| => .{
            .first = t.name,
            .last = q.name
        }))
        .to_list();
    try #expect(forty.len == 1 and forty[0].first == "alice" and forty[0].last == "alice");
    // 六个 in 子查询、连进来五条查询（原来各最多四个）
    const ids = users.where(|u| => u.age > 0).select(|u| => u.id);
    const picked = try orm.query(users
        .where(|u| => u.id in ids and u.id in ids and u.id in ids and u.id in ids and u.id in ids and u.id in ids)
        .order_by(|u| => u.id)
        .select(|u| => u.name))
        .to_list();
    try #expect(picked.len == 2 and picked[0] == "alice");
    const adults = users.where(|u| => u.age >= 18).select(|u| => .{ .id = u.id, .name = u.name });
    const five = try orm.query(users.join(adults, |u, a1| => u.id == a1.id)
        .join(adults, |u, _, a2| => u.id == a2.id)
        .join(adults, |u, _, _, a3| => u.id == a3.id)
        .join(adults, |u, _, _, _, a4| => u.id == a4.id)
        .join(adults, |u, _, _, _, _, a5| => u.id == a5.id)
        .select(|u, _, _, _, _, a5| => .{ .name = u.name, .again = a5.name }))
        .to_list();
    try #expect(five.len == 1 and five[0].name == "alice" and five[0].again == "alice");
    // 查询值的大小：借用以后是几 KB（原来 55 KB）
    try #expect(#size_of(#TypeOf(ids)) < 8192);
    // 连六张表、select 里再套列表：嵌套列表的变量号和表的号分开排（原来表到第五张就和它撞上）
    const six = try orm.query(users
        .join(users, |t, q| => t.id == q.id)
        .join(users, |t, _, q| => t.id == q.id)
        .join(users, |t, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, q| => t.id == q.id)
        .join(users, |t, _, _, _, _, q| => t.id == q.id)
        .where(|t, _, _, _, _, q| => t.name == "alice")
        .select(|t, _, _, _, _, q| => .{
            .name = q.name,
            .posts = t.posts.order_by(|p| => p.id).select(|p| => p.title)
        }))
        .to_list();
    try #expect(six.len == 1 and six[0].name == "alice" and six[0].posts.items.len == 1);
    // 一个 select 里套五个列表（原来最多四个）
    const lists = try orm.query(users.where(|u| => u.name == "alice").select(|u| => .{
        .a = u.posts.select(|p| => p.title),
        .b = u.posts.select(|p| => p.id),
        .c = u.posts.where(|p| => p.id < 0).select(|p| => p.id),
        .d = u.posts.select(|p| => .{ .id = p.id, .title = p.title }),
        .e = u.posts.order_by_desc(|p| => p.id).select(|p| => p.user_id),
    })).to_list();
    try #expect(lists.len == 1
        and lists[0].a.items.len == 1
        and lists[0].b.items.len == 1
        and lists[0].c.items.len == 0
        and lists[0].d.items[0].id == lists[0].b.items[0]
        and lists[0].e.items[0] == 1);
    // UNION 的成员不设上限（原来最多四个）：循环里接二十个——ALL 的是二十一行，去重的还是那一行
    const just = users.where(|u| => u.name == "alice").select(|u| => u.name);
    var every = just;
    var once = just;
    for _ in [0..20) {
        every = every.union_all(a, just);
        once = once.union_distinct(a, just);
    }
    try #expect((try orm.query(every).to_list()).len == 21);
    const single = try orm.query(once).to_list();
    try #expect(single.len == 1 and single[0] == "alice");
    // 成员不放在查询值里了：查询值又小了一截
    try #expect(#size_of(#TypeOf(just)) < 2048);
    try orm.drop_table(MtPost);
    try orm.drop_table(MtUser);
}

test "不设上限的：连四十张表、六个 in 子查询、连五条查询；六张表加嵌套列表（变量号不相撞）；一个 select 里五个列表；二十个 UNION 成员" for d in dbs {
    switch (d) {
        .sqlite => try case_61(Sqlite),
        .postgres => try case_61(Postgres),
        .mysql => try case_61(Mysql),
    }
}

// 视图：query.view(关系图, 实体, lambda)——可复用的投影。顶层声明的、函数里声明的；lambda 里写导航、关系上的聚合、
// 嵌套的列表、别的视图；整个 select 是它（select(视图)、select(|p| => 视图(p))）、嵌套的列表里、当其中一项
const VwCompany = query.table("vw_companies").fields(.{ .id = col.bigint().pk(), .name = col.text().length(40) });

const VwUser = query.table("vw_users")
    .fields(.{ .id = col.bigint().pk(), .company_id = col.bigint().nullable(), .name = col.text().length(40) });

const VwPost = query.table("vw_posts")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text().length(40) });

const VwComment = query.table("vw_comments")
    .fields(.{
        .id = col.bigint().pk(),
        .post_id = col.bigint(),
        .user_id = col.bigint(),
        .body = col.text().length(40)
    });

const VwApp = query.Schema(.{ VwCompany, VwUser, VwPost, VwComment }, .{
    .VwCompany = .{ .users = query.many(VwUser, .{ .to = .company_id }) },
    .VwUser = .{
        .company = query.one(VwCompany, .{ .from = .company_id }),
        .posts = query.many(VwPost, .{ .to = .user_id })
    },
    .VwPost = .{
        .user = query.one(VwUser, .{ .from = .user_id }),
        .comments = query.many(VwComment, .{ .to = .post_id })
    },
    .VwComment = .{ .by = query.one(VwUser, .{ .from = .user_id }) },
});

// 平的列加导航（多对一：LEFT JOIN 出来的列）
const post_line = query.view(VwApp, VwPost, |p| => .{ .title = p.title, .author = p.user.name, .uid = p.user_id });

const comment_card = query.view(VwApp, VwComment, |c| => .{ .body = c.body, .by = c.by.name });

// 嵌套的列表里再用别的视图；关系上的聚合
const post_card = query.view(VwApp, VwPost, |p| => .{
    .title = p.title,
    .replies = p.comments.count(),
    .comments = p.comments.order_by(|c| => c.id).select(comment_card),
});

// 三层：人 → 帖子 → 评论
const author_card = query.view(VwApp, VwUser, |u| => .{
    .name = u.name,
    .company = u.company.name,
    .hi = u.posts.count(|p| => p.title == "hi"),
    .posts = u.posts.order_by(|p| => p.id).select(post_card),
});

fn case_62(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(VwApp, a, &conn, .{});
    orm.drop_table(VwComment) catch {};
    orm.drop_table(VwPost) catch {};
    orm.drop_table(VwUser) catch {};
    orm.drop_table(VwCompany) catch {};
    try orm.create_table(VwCompany);
    try orm.create_table(VwUser);
    try orm.create_table(VwPost);
    try orm.create_table(VwComment);
    _ = try orm.insert(VwCompany).values(&.{.{ .id = 1, .name = "acme" }}).execute();
    _ = try orm.insert(VwUser)
        .values(&.{
            .{ .id = 1, .company_id = 1, .name = "alice" },
            .{ .id = 2, .company_id = null, .name = "bob" }
        })
        .execute();
    _ = try orm.insert(VwPost)
        .values(&.{
            .{ .id = 1, .user_id = 1, .title = "hi" },
            .{ .id = 2, .user_id = 1, .title = "again" },
            .{ .id = 3, .user_id = 2, .title = "yo" }
        })
        .execute();
    _ = try orm.insert(VwComment)
        .values(&.{
            .{ .id = 1, .post_id = 1, .user_id = 2, .body = "nice" },
            .{ .id = 2, .post_id = 1, .user_id = 1, .body = "thanks" }
        })
        .execute();
    const posts = query.SourceIn(VwApp, VwPost){};
    const users = query.SourceIn(VwApp, VwUser){};
    // 整个 select 就是视图：直接给、写成 lambda 都一样
    const lines = try orm.query(posts.order_by(|p| => p.id).select(post_line)).to_list();
    try #expect(lines.len == 3 and lines[0].title == "hi" and lines[0].author.! == "alice" and lines[2].uid == 2);
    const same = try orm.query(posts.where(|p| => p.id == 3).select(|p| => post_line(p))).to_list();
    try #expect(same.len == 1 and same[0].author.! == "bob");
    // 当其中一项（平的视图）
    const mixed = try orm.query(posts.where(|p| => p.id == 2).select(|p| => .{ .id = p.id, .line = post_line(p) }))
        .to_list();
    try #expect(mixed.len == 1 and mixed[0].id == 2 and mixed[0].line.title == "again");
    // 视图里套列表、列表里是另一个视图（它里面又有导航）
    const cards = try orm.query(posts.order_by(|p| => p.id).select(post_card)).to_list();
    try #expect(cards.len == 3
        and cards[0].replies == 2
        and cards[0].comments.items.len == 2
        and cards[0].comments.items[0].body == "nice"
        and cards[0].comments.items[0].by.! == "bob"
        and cards[1].comments.items.len == 0);
    // 三层：人 → 帖子 → 评论；前面照常接 where / order_by
    const authors = try orm.query(users.where(|u| => u.id <= 2).order_by(|u| => u.id).select(author_card)).to_list();
    try #expect(authors.len == 2
        and authors[0].name == "alice"
        and authors[0].company.! == "acme"
        and authors[0].hi == 1
        and authors[0].posts.items.len == 2
        and authors[0].posts.items[0].comments.items.len == 2
        and authors[0].posts.items[0].comments.items[1].by.! == "alice"
        and authors[1].company == null
        and authors[1].posts.items[0].title == "yo");
    // 函数里声明的视图；嵌套的列表里直接给视图
    const brief = query.view(VwApp, VwPost, |p| => .{ .id = p.id, .title = p.title });
    const with_posts = try orm.query(users.order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .posts = u.posts.order_by(|p| => p.id).select(brief) }))
        .to_list();
    try #expect(with_posts.len == 2
        and with_posts[0].posts.items[1].title == "again"
        and with_posts[1].posts.items[0].id == 3);
    // 行的类型能拿来声明变量
    const first: #TypeOf(post_line).Row = lines[0];
    try #expect(first.title == "hi");
    try orm.drop_table(VwComment);
    try orm.drop_table(VwPost);
    try orm.drop_table(VwUser);
    try orm.drop_table(VwCompany);
}

test "视图（query.view）：导航、关系上的聚合、嵌套的列表、视图套视图；顶层和函数里声明的" for d in dbs {
    switch (d) {
        .sqlite => try case_62(Sqlite),
        .postgres => try case_62(Postgres),
        .mysql => try case_62(Mysql),
    }
}

fn case_25(D: type) !void {
    if (comptime D.kind == .sqlite) return; // 没有行锁，写事务本来就一个一个来；内存库也只有一条连接
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists lk_users; create table lk_users(id bigint primary key, age bigint); insert into lk_users values (1, 30)"
    );
    var t1 = try thread.spawn(mem.c_allocator(), .{}, BumpLocked(D).run, .{});
    defer t1.deinit();
    var t2 = try thread.spawn(mem.c_allocator(), .{}, BumpLocked(D).run, .{});
    defer t2.deinit();
    var t3 = try thread.spawn(mem.c_allocator(), .{}, BumpLocked(D).run, .{});
    defer t3.deinit();
    try t1.join();
    try t2.join();
    try t3.join();
    const users = query.Source(LkUser){};
    const orm = D.session(App, a, &conn, .{});
    try #expect((try orm.query(users.where(|u| => u.id == 1).select(|u| => u.age)).to_list())[0] == 33);
    const s = D.session(App, a, &conn, .{});
    var tx = try s.begin(.{});
    defer tx.rollback();
    try #expect(!(try tx.lock(LkUser, -1)));
}

test "lock：几个事务一起改同一行时排队（先锁再读再写，加的数一个不丢）；没有的行给 false" for d in dbs {
    switch (d) {
        .sqlite => try case_25(Sqlite),
        .postgres => try case_25(Postgres),
        .mysql => try case_25(Mysql),
    }
}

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

fn case_26(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists mm_user_roles; drop table if exists mm_users; drop table if exists mm_roles; drop table if exists mm_notes; drop table if exists mm_members; create table mm_users(id bigint primary key, name text); create table mm_roles(id bigint primary key, name text); create table mm_user_roles(user_id bigint, role_id bigint); create table mm_members(tenant_id bigint, id bigint, name text); create table mm_notes(id bigint primary key, tenant_id bigint, member_id bigint, body text); insert into mm_users values (1, 'alice'), (2, 'bob'), (3, 'carol'); insert into mm_roles values (1, 'admin'), (2, 'dev'), (3, 'ops'); insert into mm_user_roles values (1, 1), (1, 2), (2, 2); insert into mm_members values (1, 1, 'm1'), (1, 2, 'm2'), (2, 1, 'm3'); insert into mm_notes values (1, 1, 1, 'a'), (2, 1, 1, 'b'), (3, 2, 1, 'c'), (4, 1, 2, 'd')"
    );
    const users = query.SourceIn(App, MmUser){};
    const roles = query.SourceIn(App, MmRole){};
    const orm = D.session(App, a, &conn, .{});
    const devs = try orm.query(users.where(|u| => u.roles.any(|r| => r.name == "dev"))
        .order_by(|u| => u.id)
        .select(|u| => u.name))
        .to_list();
    try #expect(devs.len == 2 and devs[0] == "alice" and devs[1] == "bob");
    const not_admin = try orm.query(users.where(|u| => !u.roles.any(|r| => r.name == "admin"))
        .order_by(|u| => u.id)
        .select(|u| => u.name))
        .to_list();
    try #expect(not_admin.len == 2 and not_admin[0] == "bob" and not_admin[1] == "carol");
    const trees = try orm.query(users.order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .n = u.roles.count(),
        .roles = u.roles.order_by(|r| => r.name).select(|r| => .{ .name = r.name }),
        .first = (u.roles.order_by_desc(|r| => r.name).select(|r| => r.name)).first(),
    })).to_list();
    try #expect(trees.len == 3 and trees[0].n == 2 and trees[2].n == 0);
    try #expect(trees[0].roles.items.len == 2
        and trees[0].roles.items[0].name == "admin"
        and trees[0].first.! == "dev");
    try #expect(trees[2].roles.items.len == 0 and trees[2].first == null);
    const by_role = try orm.query(roles.order_by(|r| => r.id)
        .select(|r| => .{ .name = r.name, .users = r.users.order_by(|u| => u.id).select(|u| => u.name) }))
        .to_list();
    try #expect(by_role.len == 3 and by_role[1].users.items.len == 2 and by_role[2].users.items.len == 0);
    // 复合外键：m1 和 m3 的 id 一样、租户不同，只比 id 会把租户 2 的笔记算给 m1
    const members = query.SourceIn(App, MmMember){};
    const counts = try orm.query(members.order_by(|m| => m.tenant_id)
        .then_by(|m| => m.id)
        .select(|m| => .{ .name = m.name, .n = m.notes.count(), .any_c = m.notes.any(|x| => x.body == "c") }))
        .to_list();
    try #expect(counts.len == 3 and counts[0].n == 2 and counts[1].n == 1 and counts[2].n == 1);
    try #expect(!counts[0].any_c and counts[2].any_c);
}

test "多对多：经过中间表的 any / 没有 / count、列表和第一个、反过来也行；复合外键每一列都对上" for d in dbs {
    switch (d) {
        .sqlite => try case_26(Sqlite),
        .postgres => try case_26(Postgres),
        .mysql => try case_26(Mysql),
    }
}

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

fn case_27(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn, "drop table if exists det_people; create table det_people(id bigint primary key, name text, email text)"
    );
    const keys = [_]DataKey{.{ .name = "default", .key = det_key() }};
    const s = D.session(App, a, &conn, .{ .keys = keys[0..] });
    _ = try s.insert(DetPerson)
        .values(&.{
            .{ .id = 1, .name = "ada", .email = "a@x" },
            .{ .id = 2, .name = "bob", .email = "b@x" },
            .{ .id = 3, .name = "cy", .email = "a@x" }
        })
        .execute();
    const orm = D.session(App, a, &conn, .{});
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

test "@Encrypted(.{ .deterministic = true })：同一个值密文一样，能在 == / != 里和值比（值按同样的方法加密）" for d in dbs {
    switch (d) {
        .sqlite => try case_27(Sqlite),
        .postgres => try case_27(Postgres),
        .mysql => try case_27(Mysql),
    }
}

const DocStatus = enum { draft, published };

const EnDoc = query.table("en_docs")
    .fields(.{ .id = col.bigint().pk(), .status = col.of(DocStatus), .prev = col.of(DocStatus).nullable() });

fn case_28(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn, "drop table if exists en_docs; create table en_docs(id bigint primary key, status text, prev text)"
    );
    const orm = D.session(App, a, &conn, .{});
    _ = try orm.insert(EnDoc)
        .values(&.{ .{ .id = 1, .status = .published, .prev = .draft }, .{ .id = 2, .status = .draft, .prev = null } })
        .execute();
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

test "枚举列：存成员名的文本、读回成员；条件里和 .published / 变量比；库里是不认识的值读时报 bad_value" for d in dbs {
    switch (d) {
        .sqlite => try case_28(Sqlite),
        .postgres => try case_28(Postgres),
        .mysql => try case_28(Mysql),
    }
}

const VerDoc = query.table("ver_docs").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
    .secret = col.text().encrypted("default"),
    .version = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
});

fn ver_key() [32]u8 {
    var k: [32]u8 = undefined;
    for *x in k[0..] { x.* = 9; }
    return k;
}

fn case_29(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists ver_docs; create table ver_docs(id bigint primary key, title text, secret text, version bigint, deleted boolean)"
    );
    const keys = [_]DataKey{.{ .name = "default", .key = ver_key() }};
    const s = D.session(App, a, &conn, .{ .keys = keys[0..] });
    _ = try s.insert(VerDoc)
        .values(&.{
            .{ .id = 1, .title = "a", .secret = "sa", .version = 0, .deleted = false },
            .{ .id = 2, .title = "b", .secret = "sb", .version = 0, .deleted = false }
        })
        .execute();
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
    // 按条件改写了 ignore_version()：不换版本
    try #expect(try s.query(docs.where(|d| => d.id == 1).select(|d| => .{ .title = "a1" }))
        .ignore_version()
        .update() == 1);
    // 不管版本的按主键改：带的版本是 41 也改得到，版本列不动
    var forced = v1[0];
    forced.title = "a2";
    forced.version = 41;
    try #expect(try s.update(VerDoc).entity(forced).ignore_version().execute() == 1);
    const after = try s.query(docs.where(|d| => d.id == 1).select(|d| => .{ .title = d.title, .version = d.version }))
        .to_list();
    try #expect(after[0].title == "a2" and after[0].version == 1);
    // 删除带版本条件：版本不对删不到；对了是逻辑删除，顺带换版本
    var stale = v1[1];
    stale.version = 7;
    try #expect(try s.delete(VerDoc).entity(stale).execute() == 0);
    try #expect(try s.delete(VerDoc).entity(v1[1]).execute() == 1);
    const gone = try s.query((docs.where(|d| => d.id == 2)
        .select(|d| => .{ .deleted = d.deleted, .version = d.version })).with_deleted())
        .to_list();
    try #expect(gone.len == 1 and gone[0].deleted and gone[0].version == 2);
}

test "@Version：批量改每行带旧版本（加密的列照常加密）、拿着旧版本改不到；写了不管版本的改不换版本；删除带版本条件，逻辑删除也换版本" for d in dbs {
    switch (d) {
        .sqlite => try case_29(Sqlite),
        .postgres => try case_29(Postgres),
        .mysql => try case_29(Mysql),
    }
}

const ExtRow = query.table("ext_rows")
    .fields(.{ .id = col.bigint().pk(), .amount = col.of(d64), .big = col.bigint() });

fn case_30(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists ext_rows; create table ext_rows(id bigint primary key, amount numeric(18,2), big bigint)"
    );
    const orm = D.session(App, a, &conn, .{});
    _ = try orm.insert(ExtRow)
        .values(&.{ .{ .id = 1, .amount = 0.10, .big = 9007199254740993 }, .{ .id = 2, .amount = 0.20, .big = 2 } })
        .execute();
    const exts = query.Source(ExtRow){};
    const back = try orm.query(exts.order_by(|e| => e.id).select(|e| => e)).to_list();
    try #expect(back[0].amount == 0.1 and back[0].big == 9007199254740993 and back[1].amount == 0.2);
    const lim: d64 = 0.15;
    try #expect(try orm.query(exts.where(|e| => e.amount > lim).select(|e| => e.id)).count() == 1);
    const total = try orm.query(exts.select(|e| => e.amount)).sum();
    try #expect(if (comptime D.kind == .sqlite) total.! > 0.2999 and total.! < 0.3001 else total.! == 0.3); // SQLite 没有十进制：按 REAL 算
    try #expect((try orm.query(exts.select(|e| => e.amount)).max()).! == 0.2);
    const step: d64 = 1.05;
    const rows = try orm.query(exts.order_by(|e| => e.id)
        .select(|e| => .{ .doubled = e.amount * 2, .shifted = e.amount + step, .next = e.big + 1 }))
        .to_list();
    try #expect(rows[0].next == 9007199254740994);
    if (comptime D.kind != .sqlite)
        try #expect(rows[0].doubled == 0.2 and rows[0].shifted == 1.15 and rows[1].shifted == 1.25);
    try #expect((try orm.query(exts.select(|e| => e.big)).sum()).! == 9007199254740995);
}

test "十进制列（d64）：往返、和十进制的值比、精确的算式和求和（0.10 + 0.20 是 0.30）；64 位整数原样往返" for d in dbs {
    switch (d) {
        .sqlite => try case_30(Sqlite),
        .postgres => try case_30(Postgres),
        .mysql => try case_30(Mysql),
    }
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

fn case_31(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    try orm.drop_table(CfGadget);
    try orm.create_table(CfGadget);
    defer orm.drop_table(CfGadget) catch {};
    const seen = time.DateTime.from_unix(1772600767); // 2026-03-04T05:06:07Z
    const tags = [_][]const u8{ "a", "b" };
    _ = try orm.insert(CfGadget)
        .values(&.{.{
            .id = 0,
            .name = "widget",
            .price = 12.50,
            .qty = 3,
            .active = true,
            .kind = .toy,
            .born = null,
            .seen_at = seen,
            .tags = tags[0..],
            .photo = null
        }})
        .execute();
    const gadgets = query.SourceIn(App, CfGadget){};
    const rows = try orm.query(gadgets.select(|g| => g)).to_list();
    try #expect(rows.len == 1
        and rows[0].id > 0
        and rows[0].name == "widget"
        and rows[0].price == 12.5
        and rows[0].qty == 3
        and rows[0].active);
    try #expect(rows[0].kind == .toy
        and rows[0].born == null
        and rows[0].seen_at.to_unix() == seen.to_unix()
        and rows[0].tags.len == 2
        and rows[0].tags[1] == "b"
        and rows[0].photo == null);
    // 唯一约束：同名的插不进去
    if (orm.insert(CfGadget)
            .values(&.{.{
                .id = 0,
                .name = "widget",
                .price = 1,
                .qty = 0,
                .active = false,
                .kind = .tool,
                .born = null,
                .seen_at = seen,
                .tags = &.{},
                .photo = null
            }})
            .execute()) |_|
        try #expect(false)
    else |_| {}
}

test "按实体建表（code-first）：各种类型的列往返、可空的列、自增主键、唯一约束；删表" for d in dbs {
    switch (d) {
        .sqlite => try case_31(Sqlite),
        .postgres => try case_31(Postgres),
        .mysql => try case_31(Mysql),
    }
}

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

fn case_32(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    try orm.drop_table(GLine);
    if (comptime D.kind == .mysql) {
        if (orm.create_table(GLine)) |_| try #expect(false) else |e| try #expect(e == error.partial_index_unsupported);
        return;
    }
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

test "生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）" for d in dbs {
    switch (d) {
        .sqlite => try case_32(Sqlite),
        .postgres => try case_32(Postgres),
        .mysql => try case_32(Mysql),
    }
}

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

fn case_33(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(Kinds) catch {};
    try orm.create_table(Kinds);
    defer orm.drop_table(Kinds) catch {};
    const raw = [_]u8{ 0, 1, 2, 254, 255 };
    const one: i256 = 1;
    const big_y: i256 = -(one << 200); // 61 位十进制：MySQL 的 DECIMAL(65, 0) 放得下
    const third80: f80 = 1.0 / 3.0;
    const third128: f128 = 1.0 / 3.0; // 比 f64 多出来的精度要原样回来
    _ = try orm.insert(Kinds).values(&.{
        .{
            .id = 1,
            .a = -5,
            .b = 200,
            .c = -30000,
            .e = 4000000000,
            .f = 1.5,
            .g = 2.5 as Meters,
            .lv = 7 as Level,
            .h = raw[0..],
            .h2 = null,
            .u = 18446744073709551615,
            .w = -170141183460469231731687303715884105728,
            .x = 340282366920938463463374607431768211455,
            .y = big_y,
            .fh = 0.1,
            .fb = 0.1,
            .fx = third80,
            .fq = third128
        },
        .{
            .id = 2,
            .a = 127,
            .b = 0,
            .c = 1,
            .e = 0,
            .f = -0.25,
            .g = 0.5 as Meters,
            .lv = null,
            .h = "",
            .h2 = raw[1..3],
            .u = 5,
            .w = 12,
            .x = 0,
            .y = null,
            .fh = -2,
            .fb = 65280,
            .fx = -1e4000,
            .fq = null
        },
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
    try #expect(rows[0].u == 18446744073709551615
        and rows[0].w == -170141183460469231731687303715884105728
        and rows[0].x == 340282366920938463463374607431768211455
        and rows[0].y.! == big_y);
    try #expect(rows[1].u == 5 and rows[1].w == 12 and rows[1].x == 0 and rows[1].y == null);
    try #expect(rows[0].fh == 0.1 and rows[0].fb == 0.1 and rows[0].fx == third80 and rows[0].fq.! == third128);
    try #expect(rows[1].fh == -2 and rows[1].fb == 65280 and rows[1].fx == -1e4000 and rows[1].fq == null);
    const u_lim: u64 = 9300000000000000000;
    try #expect(try orm.query(ks.where(|k| => k.u > u_lim).select(|k| => k.id)).count() == 1);
    const w_max: u64 = 18446744073709551615;
    try #expect(try orm.query(ks.where(|k| => k.u == w_max).select(|k| => k.id)).count() == 1);
    // SQLite 没有比 i64 宽的整数：比 i64 还小的负数存成文本，文本排在所有整数后面，和整数比大小不对（文档里写着）；放得进 i64 的照常
    if (comptime D.kind != .sqlite)
        try #expect(try orm.query(ks.where(|k| => k.w < 0).select(|k| => k.id)).count() == 1);
    try #expect(try orm.query(ks.where(|k| => k.w > 0 and k.w < 100).select(|k| => k.id)).count() == 1);
    const blob = raw[0..];
    try #expect(try orm.query(ks.where(|k| => k.h == blob).select(|k| => k.id)).count() == 1);
}

test "各种类型：小整数、无符号、宽整数（u64 / i128 / u128 / i256 的边界值）、f16 / bf16 / f32 / f80 / f128、distinct、二进制（带 0 字节）建表、写入、读回、当条件" for d in dbs {
    switch (d) {
        .sqlite => try case_33(Sqlite),
        .postgres => try case_33(Postgres),
        .mysql => try case_33(Mysql),
    }
}

const PostAddress = struct { city: []const u8, @Column(.{ .name = "postcode" }) zip: ?[]const u8 };

const Customer = query.table("t_customer").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .home = col.embed(PostAddress),
    .work = col.embed(PostAddress).prefix("w_").nullable(),
});

fn case_34(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(Customer) catch {};
    try orm.create_table(Customer);
    defer orm.drop_table(Customer) catch {};
    _ = try orm.insert(Customer).values(&.{
        .{
            .id = 1,
            .name = "ada",
            .home = .{ .city = "Paris", .zip = "75001" },
            .work = .{ .city = "Lyon", .zip = null }
        },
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
    const pairs = try orm.query(cs.order_by_desc(|c| => c.home.city).select(|c| => .{ .n = c.name, .zip = c.home.zip }))
        .to_list();
    try #expect(pairs[0].n == "bob" and pairs[1].zip.! == "75001");
    var bob = rows[1];
    bob.work = .{ .city = "Milan", .zip = "20100" };
    try #expect(try orm.update(Customer).entity(bob).execute() == 1);
    const again = (try orm.find(Customer, 2)).!;
    try #expect(again.work.!.city == "Milan" and again.work.!.zip.! == "20100" and again.home.city == "Rome");
    // 按条件只改值对象的几个子字段：写了哪几个改哪几个，别的子字段不动
    try #expect(try orm.query(cs.where(|c| => c.id == 1)).set(.{ .home = .{ .zip = "75002" } }) == 1);
    try #expect(try orm.query(cs.where(|c| => c.home.city == "Rome"))
        .set(.{ .work = .{ .city = "Turin" }, .name = "rob" }) == 1);
    const part = try orm.query(cs.order_by(|c| => c.id).select(|c| => c)).to_list();
    try #expect(part[0].home.city == "Paris" and part[0].home.zip.! == "75002" and part[0].work.!.city == "Lyon");
    try #expect(part[1].name == "rob" and part[1].work.!.city == "Turin" and part[1].work.!.zip.! == "20100");
    // 整个值对象照旧：给全了的每列都写，null 的每列都是 NULL
    try #expect(try orm.query(cs.where(|c| => c.id == 2))
        .set(.{ .work = null, .home = PostAddress{ .city = "Bari", .zip = "70100" } }) == 1);
    const whole = (try orm.find(Customer, 2)).!;
    try #expect(whole.work == null and whole.home.city == "Bari" and whole.home.zip.! == "70100");
}

test "值对象（@Embed）：展开成带前缀的列，建表、写入、读回、按字段查、更新；可空的值对象每列都是 NULL 时读回 null" for d in dbs {
    switch (d) {
        .sqlite => try case_34(Sqlite),
        .postgres => try case_34(Postgres),
        .mysql => try case_34(Mysql),
    }
}

const Geo = struct { lat: f64, lng: ?f64 };

const Place = struct { city: []const u8, @Embed geo: Geo, @Embed(.{ .prefix = "x" }) alt: ?Geo };

const Venue = query.table("t_venue").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .at = col.embed(Place),
    .old = col.embed(Place).prefix("o_").nullable(),
});

fn case_48(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(Venue) catch {};
    try orm.create_table(Venue);
    defer orm.drop_table(Venue) catch {};
    // 列：at_city、at_geo_lat、at_geo_lng、at_xlat、at_xlng；o_city、o_geo_lat、o_geo_lng、o_xlat、o_xlng（里层的前缀接在外层的后面）
    _ = try orm.insert(Venue).values(&.{
        .{
            .id = 1,
            .name = "hall",
            .at = .{ .city = "Oslo", .geo = .{ .lat = 59.5, .lng = 10.75 }, .alt = .{ .lat = 1.5, .lng = null } },
            .old = .{ .city = "Bergen", .geo = .{ .lat = 60.25, .lng = null }, .alt = null }
        },
        .{
            .id = 2,
            .name = "barn",
            .at = .{ .city = "Rome", .geo = .{ .lat = 41.5, .lng = 12.5 }, .alt = null },
            .old = null
        },
    }).execute();
    const vs = query.SourceIn(App, Venue){};
    const rows = try orm.query(vs.order_by(|v| => v.id).select(|v| => v)).to_list();
    try #expect(rows.len == 2
        and rows[0].at.city == "Oslo"
        and rows[0].at.geo.lat == 59.5
        and rows[0].at.geo.lng.! == 10.75);
    try #expect(rows[0].at.alt.!.lat == 1.5 and rows[0].at.alt.!.lng == null);
    try #expect(rows[0].old.!.city == "Bergen" and rows[0].old.!.geo.lat == 60.25 and rows[0].old.!.alt == null);
    try #expect(rows[1].at.alt == null and rows[1].old == null and rows[1].at.geo.lng.! == 12.5);
    // 里层的字段当条件、排序、投影
    const north = try orm.query(vs.where(|v| => v.at.geo.lat > 50.0).select(|v| => v.name)).to_list();
    try #expect(north.len == 1 and north[0] == "hall");
    const no_alt = try orm.query(vs.where(|v| => v.at.alt.lat == null).select(|v| => v.id)).to_list();
    try #expect(no_alt.len == 1 and no_alt[0] == 2);
    const pairs = try orm.query(vs.order_by(|v| => v.at.geo.lat)
        .select(|v| => .{ .n = v.name, .lng = v.at.geo.lng, .was = v.old.geo.lat }))
        .to_list();
    try #expect(pairs[0].n == "barn" and pairs[0].lng.! == 12.5 and pairs[0].was == null and pairs[1].was.! == 60.25);
    // 按条件只改里层的一个字段；里层整个写、写成 null
    try #expect(try orm.query(vs.where(|v| => v.id == 1)).set(.{ .at = .{ .geo = .{ .lng = 11.0 } } }) == 1);
    try #expect(try orm.query(vs.where(|v| => v.at.geo.lat < 50.0))
        .set(.{ .at = .{ .alt = Geo{ .lat = 2.5, .lng = 3.5 } } }) == 1);
    try #expect(try orm.query(vs.where(|v| => v.id == 1))
        .set(.{ .at = .{ .alt = null }, .old = .{ .city = "Voss" } }) == 1);
    const after = try orm.query(vs.order_by(|v| => v.id).select(|v| => v)).to_list();
    try #expect(after[0].at.geo.lat == 59.5 and after[0].at.geo.lng.! == 11.0 and after[0].at.alt == null);
    try #expect(after[0].old.!.city == "Voss" and after[0].old.!.geo.lat == 60.25);
    try #expect(after[1].at.alt.!.lat == 2.5 and after[1].at.alt.!.lng.! == 3.5 and after[1].at.city == "Rome");
    // 按主键改整行
    var barn = after[1];
    barn.old = .{ .city = "Pisa", .geo = .{ .lat = 43.5, .lng = 10.5 }, .alt = .{ .lat = 0.5, .lng = null } };
    barn.at.geo.lat = 42.0;
    try #expect(try orm.update(Venue).entity(barn).execute() == 1);
    const again = (try orm.find(Venue, 2)).!;
    try #expect(again.at.geo.lat == 42.0 and again.old.!.geo.lng.! == 10.5 and again.old.!.alt.!.lat == 0.5);
}

test "值对象里的值对象（@Embed 的字段）：列的前缀一层层接上，建表、写入、读回、按里层的字段查、只改里层的字段" for d in dbs {
    switch (d) {
        .sqlite => try case_48(Sqlite),
        .postgres => try case_48(Postgres),
        .mysql => try case_48(Mysql),
    }
}

const JtPost = query.table("jt_posts")
    .fields(.{
        .id = col.bigint().pk().auto(),
        .user_id = col.bigint().nullable(),
        .title = col.text(),
        .amount = col.bigint()
    });
const JtUser = query.table("jt_users").fields(.{ .id = col.bigint().pk().auto(), .name = col.text() });

fn case_35(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists jt_posts; drop table if exists jt_users; create table jt_users(id bigserial primary key, name text); create table jt_posts(id bigserial primary key, user_id bigint, title varchar(40) unique, amount bigint)"
    );
    const orm = D.session(App, a, &conn, .{});
    _ = try orm.insert(JtUser).values(&.{ .{ .id = 0, .name = "u1" }, .{ .id = 0, .name = "u2" } }).execute();
    _ = try orm.insert(JtPost)
        .values(&.{
            .{ .id = 0, .user_id = 1, .title = "a", .amount = 1 },
            .{ .id = 0, .user_id = 1, .title = "b", .amount = 2 },
            .{ .id = 0, .user_id = 2, .title = "c", .amount = 3 }
        })
        .execute();
    const groups = try orm.from(JtPost)
        .group_by(|p| => p.user_id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .t = g.join_text(|p| => p.title, "|") })
        .to_list();
    try #expect(groups.len == 2 and (groups[0].t.! == "a|b" or groups[0].t.! == "b|a") and groups[1].t.! == "c"); // 组里的先后没写排序时不定
    const users = try orm.from(JtUser)
        .order_by(|u| => u.id)
        .select(|u| => .{ .t = u.posts.join_text(|p| => p.title, "'") })
        .to_list();
    try #expect(users[0].t.! == "a'b" or users[0].t.! == "b'a");
    try #expect(users[1].t.! == "c");
    // groupJoin：同一个关系上的几个聚合共用一个分组的 LEFT JOIN，结果和相关子查询一样
    const gj = try orm.from(JtUser)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .n = u.posts.group_join().count(),
            .big = u.posts.group_join().count(|p| => p.amount > 1),
            .total = u.posts.group_join().sum(|p| => p.amount)
        })
        .to_list();
    try #expect(gj.len == 2
        and gj[0].n == 2
        and gj[0].big == 1
        and gj[0].total.! == 3
        and gj[1].n == 1
        and gj[1].total.! == 3);
    // 列表请求（table）：派生表加条件、排序、分页，另数总数
    const tp = try orm.from(JtPost)
        .select(|p| => .{ .title = p.title, .amount = p.amount })
        .table(try query.parse_table_request(a, &.{
            .{ "filter.amount", "1" },
            .{ "filter.amount", "3" },
            .{ "sort", "-amount" },
            .{ "pageSize", "1" },
            .{ "page", "2" }
        }));
    try #expect(tp.rows.len == 1 and tp.rows[0].title == "a" and tp.total == 2);
}

test "拼文字（join_text）：组里、关系上；分隔符带单引号" for d in dbs {
    switch (d) {
        .sqlite => try case_35(Sqlite),
        .postgres => try case_35(Postgres),
        .mysql => try case_35(Mysql),
    }
}

fn day_after(d: time.Date) time.Date { return d.add_days(1); }

const DtEv = query.table("dt_events")
    .fields(.{ .id = col.bigint().pk().auto(), .at = col.datetime(), .day = col.date() });

fn case_36(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    _ = orm.drop_table(DtEv) catch {};
    try orm.create_table(DtEv);
    const t0 = try time.DateTime.parse("2026-01-31T03:04:05Z");
    _ = try orm.insert(DtEv)
        .values(&.{.{ .id = 0, .at = t0, .day = .{ .year = 2026, .month = 1, .day = 31 } }})
        .execute();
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
    try #expect(try orm.from(DtEv)
        .where(|e| => e.at.add_hours(1) > e.at and e.day.add_months(1).day_of_year() > 31)
        .count() == 1);
    // 时间落在哪天：按天分组、接着算日期、和日期的列比
    _ = try orm.insert(DtEv).values(&.{
        .{ .id = 0, .at = t0.add_hours(20), .day = t0.date() }, .{ .id = 0, .at = t0.add_hours(21), .day = t0.date() }
    }).execute();
    const daily = try orm.from(DtEv).group_by(|e| => e.at.date())
        .select(|g| => .{ .day = g.key, .n = g.count() }).order_by(|r| => r.day).to_list();
    try #expect(daily.len == 2 and daily[0].day == t0.date() and daily[0].n == 2 and daily[1].day.month == 2);
    try #expect(try orm.from(DtEv).where(|e| => e.at.date() == e.day).count() == 2);
    const next = try orm.from(DtEv)
        .select(|e| => .{ .d = e.at.date().add_days(1), .n = e.at.date().to_days() })
        .to_list();
    try #expect(next[0].d.day == 1 and next[0].n == t0.date().to_days());
    // 日期的 - 和 +（2026-12-30：以前 SQLite 上是两段文字相减，悄悄得 0）
    const new_year = time.Date.of(2026, 1, 1);
    const gap: i64 = 3;
    const math = try orm.from(DtEv).order_by(|e| => e.at).select(|e| => .{
        .since = e.at.date() - new_year,
        .left = new_year.add_years(1) - e.day,
        .apart = e.at.date() - e.day,
        .week = e.day + 7,
        .before = e.day - gap,
        .soon = e.at + time.Duration.from_minutes(90),
        .ago = e.at - time.Duration.from_hours(1),
    }).to_list();
    try #expect(math[0].since == 30 and math[0].left == 335 and math[0].apart == 0 and math[2].apart == 1);
    try #expect(math[0].week == time.Date.of(2026, 2, 7) and math[0].before == time.Date.of(2026, 1, 28));
    try #expect(math[0].soon == t0.add_minutes(90) and math[0].ago == t0.add_hours(-1));
    try #expect(try orm.from(DtEv).where(|e| => (e.at.date() + 1) - e.day >= 2).count() == 1);
    // 日期在外面、天数是列；if 的结果接着算；算出来的日期取年月日（随机对拍撞到的几种，tools/fuzz_expr.py）
    const odd = try orm.from(DtEv).order_by(|e| => e.at).select(|e| => .{
        .plus = new_year.add_days(e.id), .minus = (new_year - e.id) - e.day,
        .until = new_year.days_until(e.day), .secs = t0.seconds_until(e.at),
        .either = (if (e.day > new_year) e.day else new_year) - new_year,
        .month = e.at.add_days(1).month, .year = (new_year.add_days(e.id) - 30).year,
        .shift = t0.add_hours(e.id * 24).date().day,
    }).to_list();
    try #expect(odd[0].plus == new_year + 1 and odd[0].minus == -31 and odd[0].until == 30);
    try #expect(odd[0].secs == 0 and odd[1].secs == 20 * 3600 and odd[0].either == 30);
    try #expect(odd[0].month == 2 and odd[0].year == 2025 and odd[0].shift == 1);
    const spread = try orm.from(DtEv).group_by(|e| => e.at.date()).order_by(|g| => g.key)
        .select(|g| => .{
            .n = g.key - new_year,
            .month = g.key.month,
            .wd = g.key.weekday(),
            .latest = g.max(|e| => e.at)
        })
        .to_list();
    try #expect(spread.len == 2
        and spread[0].n == 30
        and spread[1].n == 31
        and spread[1].month == 2
        and spread[1].wd == 6);
    try #expect(spread[1].latest == t0.add_hours(21));
    // 组里的最大最小、截断、窗口函数、自己的函数给的日期：一样当日期算
    const whole = try orm.from(DtEv).group_by(|e| => e.day).select(|g| => .{
        .secs = g.min(|e| => e.at).seconds_until(g.max(|e| => e.at)),
        .days = g.max(|e| => e.at).date() - g.min(|e| => e.day),
    }).to_list();
    try #expect(whole.len == 1 and whole[0].secs == 21 * 3600 and whole[0].days == 1);
    const cut = try orm.from(DtEv).order_by(|e| => e.at).select(|e| => .{
        .into = e.day - dates.trunc_date(e.day, .week), .week = e.day - e.day.start_of(.week),
        .month = dates.trunc(e.at, .month).date() - new_year, .hour = e.at.start_of(.hour).minute,
        .next = day_after(e.day) - new_year,
        .gap = e.at.date() - (win.lag(e.at.date(), win.over().order_by(e.at)) ?? e.at.date()),
    }).to_list();
    try #expect(cut[0].into == 5 and cut[0].week == 5 and cut[0].month == 0 and cut[2].month == 31);
    try #expect(cut[0].hour == 0 and cut[0].next == 31 and cut[0].gap == 0 and cut[1].gap == 0 and cut[2].gap == 1);
    const late = try orm.from(DtEv).group_by(|e| => e.at.date() - e.day).order_by(|g| => g.key)
        .select(|g| => .{ .late = g.key, .n = g.count() }).to_list();
    try #expect(late.len == 2 and late[0].late == 0 and late[0].n == 2 and late[1].late == 1 and late[1].n == 1);
}

test "日期函数（对照 date functions）：加时分秒 / 月 / 年、差、星期、一年里第几天，条件里也能用" for d in dbs {
    switch (d) {
        .sqlite => try case_36(Sqlite),
        .postgres => try case_36(Postgres),
        .mysql => try case_36(Mysql),
    }
}

const TmMenu = query.table("tm_menus")
    .fields(.{ .id = col.bigint().pk(), .parent_id = col.bigint().nullable(), .name = col.text() });

fn case_37(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(TmMenu) catch {};
    try orm.create_table(TmMenu);
    _ = try orm.insert(TmMenu).values(&.{
        .{ .id = 1, .parent_id = null, .name = "root" },
        .{ .id = 2, .parent_id = 1, .name = "a" },
        .{ .id = 3, .parent_id = 2, .name = "a1" },
        .{ .id = 4, .parent_id = 1, .name = "b" },
    }).execute();
    const trees = try orm.from(TmMenu).where(|m| => m.id > 0).order_by(|m| => m.id).to_tree(.id, .parent_id);
    try #expect(trees.len == 1 and trees[0].children.len == 2 and trees[0].children[0].children[0].node.name == "a1");
    const below = try orm.from(TmMenu)
        .where(|m| => m.id > 0)
        .order_by(|m| => m.id)
        .select(|m| => m.name)
        .descendants_of(.id, .parent_id, 2 as i64)
        .to_list();
    try #expect(below.len == 2 and below[0] == "a" and below[1] == "a1");
    const above = try orm.from(TmMenu)
        .where(|m| => m.id > 0)
        .order_by(|m| => m.id)
        .select(|m| => m.name)
        .ancestors_of(.id, .parent_id, 3 as i64)
        .to_list();
    try #expect(above.len == 3 and above[0] == "root");
    // 从一批行出发（asTreeCTE）：条件只管从哪里起；限几层；往上；接着排序、分页、数、当子查询
    const from_a = orm.from(TmMenu)
        .where(|m| => m.name == "a" or m.name == "b")
        .order_by(|m| => m.id)
        .select(|m| => m.name);
    const tree = try from_a.with_descendants(.id, .parent_id, .{}).to_list();
    try #expect(tree.len == 3 and tree[0] == "a" and tree[1] == "a1" and tree[2] == "b");
    const root = orm.from(TmMenu).where(|m| => m.parent_id == null).order_by(|m| => m.id);
    try #expect((try root.with_descendants(.id, .parent_id, .{ .levels = 1 }).to_list()).len == 3
        and (try root.with_descendants(.id, .parent_id, .{ .levels = 0 }).to_list()).len == 1
        and try root.with_descendants(.id, .parent_id, .{}).count() == 4
        and (try root.with_descendants(.id, .parent_id, .{}).skip(1).take(2).to_list())[1].id == 3);
    // 往下走时挑着走（setChildFilter）：a 不要，它下面的 a1 也就到不了
    const skip_a = root.with_descendants_in(orm.from(TmMenu).where(|m| => m.name != "a"), .id, .parent_id, .{});
    const two_down = root.with_descendants_in(
        orm.from(TmMenu).where(|m| => m.name != "a1"),
        .id,
        .parent_id,
        .{ .levels = 1 }
    );
    try #expect(try skip_a.count() == 2 and try two_down.count() == 3);
    try #expect((try root.with_descendants_in(orm.from(TmMenu).where(|m| => m.name == "x"), .id, .parent_id, .{})
        .to_list()).len == 1); // 起点不受它管
    // 树接着用（QueryTest19 的 tree7 … tree12、testToTreeList…）：连自己和别的表、分组、放进 IN、直接当子查询、选成别的样子再挂成树
    const whole = root.with_descendants(.id, .parent_id, .{});
    const with_up = try whole.left_join(orm.from(TmMenu), |m, p| => m.parent_id == p.id).order_by(|m, p| => m.id)
        .select(|m, p| => .{ .name = m.name, .up = p.name }).to_list();
    try #expect(with_up.len == 4 and with_up[0].up == null and with_up[2].name == "a1" and with_up[2].up.! == "a");
    const sizes = try whole.group_by(|m| => m.parent_id)
        .select(|g| => .{ .parent = g.key, .n = g.count() })
        .order_by_desc(|x| => x.n)
        .then_by(|x| => x.parent)
        .to_list();
    try #expect(sizes.len == 3 and sizes[0].parent.! == 1 and sizes[0].n == 2);
    const under_a = orm.from(TmMenu).where(|m| => m.name == "a").with_descendants(.id, .parent_id, .{});
    try #expect(try orm.from(TmMenu).where(|m| => m.id in under_a.select(|x| => x.id)).count() == 2);
    try #expect(try orm.from(TmMenu).where(|m| => !under_a.any(|x| => x.id == m.id)).count() == 2);
    try #expect((try orm.from(TmMenu)
        .where(|m| => m.name in .{ "a", "b" })
        .order_by(|m| => m.id)
        .with_descendants(.id, .parent_id, .{})
        .to_tree(.id, .parent_id)).len == 2);
    const slim = try whole.select(|m| => .{ .id = m.id, .parent_id = m.parent_id, .title = $"{m.id}-{m.name}" })
        .to_tree(.id, .parent_id);
    try #expect(slim.len == 1
        and slim[0].node.title == "1-root"
        and slim[0].children.len == 2
        and slim[0].children[0].children[0].node.title == "3-a1");
    const up = orm.from(TmMenu).where(|m| => m.name == "a1").order_by(|m| => m.id).select(|m| => m.id);
    try #expect((try up.with_ancestors(.id, .parent_id, .{}).to_list()).len == 3
        and (try up.with_ancestors(.id, .parent_id, .{ .levels = 1 }).to_list())[0] == 2);
}

// 中间一层删了：往下、往上都到那里为止；回收站一起看就全在（QueryTest19 的 tree10、tree11）
const TmDept = query.table("tm_depts")
    .fields(.{
        .id = col.bigint().pk(),
        .parent_id = col.bigint().nullable(),
        .deleted = col.boolean().soft_delete()
    });

fn cut_tree(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(TmDept) catch {};
    try orm.create_table(TmDept);
    _ = try orm.insert(TmDept).values(&.{
        .{ .id = 1, .parent_id = null, .deleted = false }, .{ .id = 2, .parent_id = 1, .deleted = false },
        .{ .id = 3, .parent_id = 2, .deleted = false }, .{ .id = 4, .parent_id = 1, .deleted = false }
    }).execute();
    const all = orm.from(TmDept);
    _ = try all.where(|x| => x.id == 2).delete();
    const root = all.where(|x| => x.id == 1);
    try #expect(try root.with_descendants(.id, .parent_id, .{}).count() == 2
        and try root.with_descendants(.id, .parent_id, .{ .levels = 5 }).count() == 2);
    try #expect(try all.where(|x| => x.id == 3).with_ancestors(.id, .parent_id, .{}).count() == 1);
    try #expect(try all.where(|x| => x.id > 0).descendants_of(.id, .parent_id, 1 as i64).count() == 2);
    try #expect(try all.where(|x| => x.id > 0).descendants_of(.id, .parent_id, 2 as i64).count() == 0);
    try #expect(try all.with_deleted().where(|x| => x.id == 1).with_descendants(.id, .parent_id, .{}).count() == 4);
}

test "树：删掉的那一层不过去" for d in dbs {
    switch (d) {
        .sqlite => try cut_tree(Sqlite),
        .postgres => try cut_tree(Postgres),
        .mysql => try cut_tree(Mysql),
    }
}

test "挂成树、全部下级 / 上级（递归 CTE）" for d in dbs {
    switch (d) {
        .sqlite => try case_37(Sqlite),
        .postgres => try case_37(Postgres),
        .mysql => try case_37(Mysql),
    }
}

const TpDept = query.table("tp_depts")
    .fields(.{ .id = col.bigint().pk(), .path = col.text(), .name = col.text() });

fn tp_under(d: TpDept, c: TpDept) bool {
    return c.path.starts_with(d.path) and c.id != d.id;
}

fn tp_parent(d: TpDept, p: TpDept) bool {
    return d.path.starts_with(p.path) and p.path.len == d.path.len - 2;
}

fn case_38(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(TpDept) catch {};
    try orm.create_table(TpDept);
    _ = try orm.insert(TpDept).values(&.{
        .{ .id = 1, .path = "/1/", .name = "root" },
        .{ .id = 2, .path = "/1/2/", .name = "dev" },
        .{ .id = 3, .path = "/1/2/3/", .name = "web" },
        .{ .id = 4, .path = "/4/", .name = "other" },
    }).execute();
    const rows = try orm.from(TpDept)
        .order_by(|d| => d.id)
        .select(|d| => .{ .n = d.subs.count(), .up = d.parent.name })
        .to_list();
    try #expect(rows[0].n == 2 and rows[1].n == 1 and rows[3].n == 0);
    try #expect(rows[0].up == null and rows[1].up.! == "root" and rows[2].up.! == "dev");
}

test "任意条件的关系（many_on / one_on）：路径左匹配的下级、上一级" for d in dbs {
    switch (d) {
        .sqlite => try case_38(Sqlite),
        .postgres => try case_38(Postgres),
        .mysql => try case_38(Mysql),
    }
}

const MfNum = query.table("mf_nums").fields(.{ .id = col.bigint().pk(), .x = col.float() });

fn mf_near(a: f64, b: f64) bool {
    return (a - b).abs() < 1e-9;
}

fn case_39(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(MfNum) catch {};
    try orm.create_table(MfNum);
    _ = try orm.insert(MfNum).values(&.{.{ .id = 1, .x = 10.5 }}).execute();
    const r = try orm.from(MfNum)
        .select(|m| => .{
            .sqrt = #sqrt(m.x * 4),
            .floor = #floor(m.x),
            .ceil = #ceil(m.x),
            .round = #round(m.x),
            .trunc = #trunc(-m.x),
            .pow = #pow(m.x, 2),
            .ln = #log(m.x),
            .log2 = #log2(m.x - 2.5),
            .log10 = #log10(m.x * 10),
            .atan2 = #atan2(m.x, m.x)
        })
        .single();
    try #expect(mf_near(r.sqrt, #sqrt(42.0))
        and r.floor == 10
        and r.ceil == 11
        and r.round == 11
        and r.trunc == -10
        and mf_near(r.pow, 110.25));
    try #expect(mf_near(r.ln, #log(10.5))
        and mf_near(r.log2, 3)
        and mf_near(r.log10, #log10(105.0))
        and mf_near(r.atan2, 0.7853981633974483));
}

test "数学函数：#sqrt / #floor / #ceil / #round / #trunc / #pow / #log / #log2 / #log10 / #atan2" for d in dbs {
    switch (d) {
        .sqlite => try case_39(Sqlite),
        .postgres => try case_39(Postgres),
        .mysql => try case_39(Mysql),
    }
}

const DdNote = query.table("dd_notes").comment("工单").fields(.{
    .id = col.bigint().pk(),
    .title = col.text().comment("标题"),
    .state = col.text().db_default("'draft'"),
});

fn case_40(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const stmts = try query.create_table_stmts(DdNote, a, D.dialect);
    try #expect(stmts[0].sql.contains("DEFAULT ('draft')"));
    // 注释：PostgreSQL 单独的语句，MySQL 写在建表里，SQLite 没有
    if (comptime D.kind == .postgres)
        try #expect(stmts.len == 3
            and stmts[1].sql.contains("COMMENT ON TABLE")
            and stmts[2].sql.contains("COMMENT ON COLUMN"));
    if (comptime D.kind == .mysql)
        try #expect(stmts.len == 1
            and stmts[0].sql.contains("COMMENT '标题'")
            and stmts[0].sql.contains("COMMENT = '工单'"));
    if (comptime D.kind == .sqlite) try #expect(stmts.len == 1 and !stmts[0].sql.contains("COMMENT"));
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = D.session(App, a, &conn, .{});
    orm.drop_table(DdNote) catch {};
    try orm.create_table(DdNote);
    try D.setup(&conn, "insert into dd_notes(id, title) values (1, 'a')");
    try #expect((try orm.find(DdNote, 1)).!.state == "draft");
}

test "建表：库里的默认值（db_default）、表和列的注释" for d in dbs {
    switch (d) {
        .sqlite => try case_40(Sqlite),
        .postgres => try case_40(Postgres),
        .mysql => try case_40(Mysql),
    }
}

const FkCompany = query.table("fk_companies").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const FkUser = query.table("fk_users")
    .fields(.{ .id = col.bigint().pk(), .company_id = col.bigint().nullable(), .name = col.text() });
const FkPost = query.table("fk_posts")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text() });
// 被引用的表列在前面：公司 → 用户 → 帖子
const FkApp = query.Schema(.{ FkCompany, FkUser, FkPost }, .{
    .FkUser = .{
        .company = query.one(FkCompany, .{ .from = .company_id }),
        .posts = query.many(FkPost, .{ .to = .user_id })
    },
});

fn case_41(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    if (comptime D.kind == .sqlite) try D.setup(&conn, "pragma foreign_keys = on"); // SQLite 默认不查外键
    const db = D.session(FkApp, a, &conn, .{});
    db.drop_tables() catch {};
    try db.create_tables(.{ .foreign_keys = true });
    _ = try db.insert(FkCompany).values(&.{.{ .id = 1, .name = "acme" }}).execute();
    _ = try db.insert(FkUser).values(&.{.{ .id = 1, .company_id = 1, .name = "ada" }}).execute();
    if (db.insert(FkPost).values(&.{.{ .id = 1, .user_id = 9, .title = "x" }}).execute()) |_| try #expect(false)
    else |_| {}
    _ = try db.insert(FkPost).values(&.{.{ .id = 1, .user_id = 1, .title = "ok" }}).execute();
    try db.drop_tables(); // 先删帖子再删用户、公司
}

test "外键：create_tables(.{ .foreign_keys = true })、引用不存在的行报错、drop_tables 倒着删" for d in dbs {
    switch (d) {
        .sqlite => try case_41(Sqlite),
        .postgres => try case_41(Postgres),
        .mysql => try case_41(Mysql),
    }
}

const SyA1 = query.table("sy_sync_a").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const SyA2 = query.table("sy_sync_a")
    .fields(.{ .id = col.bigint().pk(), .title = col.text().renamed_from("name"), .note = col.text().nullable() });
const SyA3 = query.table("sy_sync_a").fields(.{ .id = col.bigint().pk(), .title = col.bigint() });
const SyB = query.table("sy_sync_b").renamed_from("sy_sync_a")
    .indexes(&.{.{ .name = "ix_sy_abc", .columns = &.{"abc"} }})
    .fields(.{ .id = col.bigint().pk(), .title = col.text().renamed_from("name"), .abc = col.int().nullable() });
const SyS4 = query.Schema(.{SyB}, .{});
const SyS1 = query.Schema(.{SyA1}, .{});
const SyS2 = query.Schema(.{SyA2}, .{});
const SyS3 = query.Schema(.{SyA3}, .{});

fn case_42(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const v1 = D.session(SyS1, a, &conn, .{});
    v1.drop_table(SyA1) catch {};
    const created = try v1.sync_tables(.{});
    try #expect(created.statements.len == 1 and created.differences.len == 0);
    const again = try v1.plan_sync(.{});
    try #expect(again.statements.len == 0 and again.differences.len == 0);
    _ = try v1.insert(SyA1).values(&.{.{ .id = 1, .name = "kept" }}).execute();
    // 表改了名，同时改列名、加列、加索引（MigrationTest.createTableSQLTest2、3）；再改回来接着测
    const v4 = D.session(SyS4, a, &conn, .{});
    v4.drop_table(SyB) catch {};
    const p4 = try v4.sync_tables(.{});
    try #expect(p4.statements.len == 4 and p4.differences.len == 0 and p4.statements[0].sql.contains("RENAME TO"));
    try #expect((try v4.find(SyB, 1)).!.title == "kept");
    const p4b = try v4.plan_sync(.{});
    try #expect(p4b.statements.len == 0 and p4b.differences.len == 0);
    try v4.drop_table(SyB);
    _ = try v1.sync_tables(.{});
    _ = try v1.insert(SyA1).values(&.{.{ .id = 1, .name = "kept" }}).execute();
    const v2 = D.session(SyS2, a, &conn, .{});
    const p2 = try v2.sync_tables(.{});
    try #expect(p2.statements.len == 2 and p2.differences.len == 0);
    try #expect((try v2.find(SyA2, 1)).!.title == "kept");
    const p2b = try v2.plan_sync(.{});
    try #expect(p2b.statements.len == 0 and p2b.differences.len == 0);
    const v3 = D.session(SyS3, a, &conn, .{});
    const p3 = try v3.plan_sync(.{});
    try #expect(p3.statements.len == 0 and p3.differences.len == 2);
    try v1.drop_table(SyA1);
}

test "code-first 同步：建表、再比没事；表和列改名 RENAME、可空的新列 ADD；类型变了、库里多的列只列出来" for d in dbs {
    switch (d) {
        .sqlite => try case_42(Sqlite),
        .postgres => try case_42(Postgres),
        .mysql => try case_42(Mysql),
    }
}

// 同步补索引、外键、注释：旧版本什么都没有，新版本的子表多一列（带索引）、按标题的索引、引用父表的外键、注释
const SxCo = query.table("sx_co").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const SxItem1 = query.table("sx_item")
    .fields(.{ .id = col.bigint().pk(), .co_id = col.bigint(), .title = col.text().length(40) });
const SxItem2 = query.table("sx_item").comment("条目").indexes(&.{
    .{ .name = "sx_item_title_idx", .columns = &.{"title"} },
    .{ .name = "sx_item_rank_idx", .columns = &.{"rank_no"} },
}).fields(.{
    .id = col.bigint().pk(),
    .co_id = col.bigint(),
    .title = col.text().length(40).comment("标题"),
    .rank_no = col.int().nullable()
});
const SxOld = query.Schema(.{ SxCo, SxItem1 }, .{});
const SxNew = query.Schema(.{ SxCo, SxItem2 }, .{ .SxItem2 = .{ .co = query.one(SxCo, .{ .from = .co_id }) } });

fn case_43(D: type) !void {
    if (comptime D.kind == .sqlite) return; // 加不了外键、没有注释：SQLite 的同步在 sqlite/exec_test.bsl
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const old = D.session(SxOld, a, &conn, .{});
    old.drop_tables() catch {};
    try old.create_tables(.{});
    const now = D.session(SxNew, a, &conn, .{});
    const plan = try now.sync_tables(.{ .foreign_keys = true });
    // 加列、两个索引、外键
    try #expect(plan.statements.len == 4
        and plan.statements[0].sql.contains("ADD COLUMN")
        and plan.statements[1].sql.contains("CREATE INDEX"));
    try #expect(plan.statements[3].sql.contains("ADD FOREIGN KEY"));
    try #expect(plan.differences.len == 2
        and plan.differences[0].contains("title: comment differs")
        and plan.differences[1].contains("table comment differs"));
    const again = try now.plan_sync(.{ .foreign_keys = true });
    try #expect(again.statements.len == 0 and again.differences.len == 2);
    try #expect((try now.plan_sync(.{})).differences.len == 2); // 不要外键时不比外键
    try now.drop_tables();
    _ = try now.sync_tables(.{ .foreign_keys = true });
    const fresh = try now.plan_sync(.{ .foreign_keys = true });
    try #expect(fresh.statements.len == 0 and fresh.differences.len == 0);
    try now.drop_tables();
}

test "code-first 同步：已有的表补上索引（含建在新列上的）、外键；注释对不上只列出来；从头建的再比没事" for d in dbs {
    switch (d) {
        .sqlite => try case_43(Sqlite),
        .postgres => try case_43(Postgres),
        .mysql => try case_43(Mysql),
    }
}

// 库里的默认值：可空的字段是 null 时不写，库里填
const DvRow = query.table("dv_rows").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .state = col.text().length(20).nullable().db_default("'draft'"),
    .score = col.int().nullable().db_default("7"),
    .note = col.text().nullable(),
});

fn case_44(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    db.drop_table(DvRow) catch {};
    try db.create_table(DvRow);
    const rows = [_]DvRow{
        .{ .id = 0, .title = "a", .state = null, .score = null, .note = null },
        .{ .id = 0, .title = "b", .state = null, .score = null, .note = "n" },
        .{ .id = 0, .title = "c", .state = "open", .score = null, .note = null },
        .{ .id = 0, .title = "d", .state = null, .score = 1, .note = null },
    };
    // 一条，用默认值的写 DEFAULT；SQLite 的 VALUES 里不能写 DEFAULT，按给了哪些列分几条
    try #expect((try query.insert_stmts(DvRow, a, D.dialect, &rows)).len == (if (comptime D.kind == .sqlite) 3 else 1));
    try #expect(try db.insert(DvRow).values(&rows).execute() == 4);
    const got = try db.from(DvRow).order_by(|x| => x.id).to_list();
    try #expect(got.len == 4
        and got[0].title == "a"
        and got[0].state.! == "draft"
        and got[0].score.! == 7
        and got[0].note == null
        and got[1].note.! == "n");
    try #expect(got[2].state.! == "open"
        and got[2].score.! == 7
        and got[3].title == "d"
        and got[3].state.! == "draft"
        and got[3].score.! == 1);
    const one = try db.insert(DvRow)
        .value(.{ .id = 0, .title = "e", .state = null, .score = null, .note = null })
        .return_entity();
    try #expect(one.id > 0 and one.state.! == "draft" and one.score.! == 7);
    _ = try db.insert(DvRow)
        .value(.{ .id = one.id, .title = "e2", .state = null, .score = 3, .note = null })
        .on_conflict(.{})
        .execute();
    const again = (try db.find(DvRow, one.id)).!;
    try #expect(again.title == "e2" and again.state.! == "draft" and again.score.! == 3);
    try db.drop_table(DvRow);
}

test "插入时库里的默认值生效（对照 inserts rows grouped by the columns they set）：null 的字段用默认值，没有默认值的照常是 NULL；upsert、return_entity 一样" for d in dbs {
    switch (d) {
        .sqlite => try case_44(Sqlite),
        .postgres => try case_44(Postgres),
        .mysql => try case_44(Mysql),
    }
}

const TfUser = query.table("tf_users")
    .fields(.{ .id = col.bigint().pk().auto(), .name = col.text().length(40) });

/// 自己写的方言函数：只有 PostgreSQL 有写法
@query.SqlFn(.{ .postgres = "MD5($1)" })
fn md5(s: []const u8) []const u8 {
    _ = s;
    #panic("only in a query");
}

fn matches_regex(db: $S) !void {
    const ab = try db.from(TfUser)
        .where(|u| => text.matches(u.name, "^(a|b)"))
        .order_by(|u| => u.name)
        .select(|u| => u.name)
        .to_list();
    try #expect(ab.len == 2 and ab[0] == "alice" and ab[1] == "bob");
    try #expect(try db.from(TfUser).where(|u| => text.matches(u.name, "^A")).count() == 0
        and try db.from(TfUser).where(|u| => text.matches_nocase(u.name, "^A")).count() == 1);
}

fn hashes(db: $S) !void {
    try #expect((try db.from(TfUser)
        .where(|u| => u.name == "bob")
        .select(|u| => md5(u.name))
        .first()).! == "9f9d51bc70ef21ca5c14f307980a29d8");
    const word: []const u8 = "bob"; // 参数里没有列：也是库里算，不跑占位的体
    try #expect(try db.from(TfUser).where(|u| => md5(u.name) == md5(word)).count() == 1
        and try db.from(TfUser).where(|u| => u.name == md5(word)).count() == 0);
    try #expect((try db.from(TfUser)
        .order_by(|u| => u.id)
        .select(|u| => .{ .h = md5(word) })
        .first()).!.h == "9f9d51bc70ef21ca5c14f307980a29d8");
}

fn case_45(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    db.drop_table(TfUser) catch {};
    try db.create_table(TfUser);
    _ = try db.insert(TfUser)
        .values(&.{ .{ .id = 0, .name = "alice" }, .{ .id = 0, .name = "bob" }, .{ .id = 0, .name = "carol" } })
        .execute();
    const w = "CA";
    const row = (try db.from(TfUser).where(|u| => u.name == "alice").select(|u| => .{
        .left = u.name.pad_start(a, 7, '*'),
        .right = u.name.pad_end(a, 7, '-'),
        .long = u.name.pad_start(a, 3, '*'),
        .swapped = u.name.replace(a, "ali", "ALI"),
        .twice = u.name.repeat(a, 2),
        .at = u.name.index_of("ice"),
        .missing = u.name.index_of("zzz"),
        .before = u.name.compare("bob"),
        .same = u.name.compare("alice"),
        .head = text.left(u.name, 2),
        .tail = text.right(u.name, 3),
        .all = text.right(u.name, 100),
    }).first()).!;
    try #expect(row.left == "**alice"
        and row.right == "alice--"
        and row.long == "alice"
        and row.swapped == "ALIce"
        and row.twice == "alicealice");
    try #expect(row.at.! == 2
        and row.missing == null
        and row.before == -1
        and row.same == 0
        and row.head == "al"
        and row.tail == "ice"
        and row.all == "alice");
    const loose = try db.from(TfUser)
        .where(|u| => text.contains_nocase(u.name, w) or text.starts_with_nocase(u.name, "BO"))
        .order_by(|u| => u.name)
        .select(|u| => u.name)
        .to_list();
    try #expect(loose.len == 2 and loose[0] == "bob" and loose[1] == "carol");
    try #expect((try db.from(TfUser)
        .where(|u| => text.ends_with_nocase(u.name, "ICE") and !text.contains_nocase(u.name, "%"))
        .to_list()).len == 1);
    // 正则：SQLite 没有，报错；md5 只写了 PostgreSQL 的模板
    if (comptime D.kind != .sqlite) try matches_regex(db);
    if (comptime D.kind == .sqlite) {
        if (db.from(TfUser).where(|u| => text.matches(u.name, "^a")).count()) |_| try #expect(false)
        else |e| try #expect(e == error.unsupported);
    }
    if (comptime D.kind == .postgres) try hashes(db);
    if (comptime D.kind != .postgres) {
        if (db.from(TfUser).where(|u| => md5(u.name) == w).count()) |_| try #expect(false)
        else |e| try #expect(e == error.unsupported);
    }
    try db.drop_table(TfUser);
}

test "文字函数：标准库的字符串方法和 query.text（对照 runs string functions、likes ignoring case、uses dialect functions）；正则和自写的方言函数没有写法的方言报错" for d in dbs {
    switch (d) {
        .sqlite => try case_45(Sqlite),
        .postgres => try case_45(Postgres),
        .mysql => try case_45(Mysql),
    }
}

const PgDoc = query.table("pf_docs")
    .fields(.{ .id = col.bigint().pk(), .body = col.text().length(200), .attrs = col.json(Settings) });

// 这个文件的实体之间的关系
pub const App = query.Schema(.{
    PgDoc, DdNote, MfNum, TpDept, JtUser, JtPost, AuthorN, ArticleN, GadgetUp, Note, ScopedOrder, TxOrder, FnPerson,
    RetDoc, SvUser, Pref, NavOrder, PersonEnc, DnCompany, DnUser, DnPost, MmUser, MmRole, MmMember, DetPerson, VerDoc,
    CfGadget, GLine, Kinds, Customer, CkMember, CkNote, CkDept
},
    .{
        .TpDept = .{ .subs = query.many_on(TpDept, tp_under), .parent = query.one_on(TpDept, tp_parent) },
        .JtUser = .{ .posts = query.many(JtPost, .{ .to = .user_id }) },
        .AuthorN = .{ .posts = query.many(PostN, .{ .to = .author_id }) },
        .ArticleN = .{ .tags = query.many_to_many(TagN, .{
            .through = PostTagN,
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
        .CkMember = .{
            .notes = query.many(CkNote, .{
                .from = query.keys(.tenant_id, .id),
                .to = query.keys(.tenant_id, .member_id)
            }),
            .tags = query.many_to_many(CkTag, .{
                .through = CkMemberTag,
                .through_from = query.keys(.tenant_id, .member_id),
                .through_to = query.keys(.tenant_id, .tag_id)
            }),
            .lines = query.path(CkLine, query.via(.notes, .lines)) // 隔着笔记
        },
        .CkNote = .{ .lines = query.many(CkLine, .{ .to = .note_id }) },
        .CkDept = .{ .staff = query.many(CkStaff, .{
            .from = query.keys(.tenant_id, .code),
            .to = query.keys(.tenant_id, .dept_code)
        }) },
    });

// 关系接在非主键的列上：书按作者名字挂
const KnAuthor = query.table("kn_authors")
    .fields(.{ .id = col.bigint().pk().auto(), .name = col.text().length(40) });

const KnBook = query.table("kn_books")
    .fields(.{ .id = col.bigint().pk().auto(), .author_name = col.text().length(40), .title = col.text().length(40) });

const KnChapter = query.table("kn_chapters")
    .fields(.{ .id = col.bigint().pk().auto(), .book_id = col.bigint(), .title = col.text().length(40) });

const KnApp = query.Schema(.{ .KnAuthor = KnAuthor, .KnBook = KnBook, .KnChapter = KnChapter }, .{
    .KnAuthor = .{
        .books = query.many(KnBook, .{ .from = .name, .to = .author_name }),
        .chapters = query.path(KnChapter, query.via(.books, .chapters)) // 隔着书；第一段（books）接在名字上，不是主键
    },
    .KnBook = .{ .chapters = query.many(KnChapter, .{ .to = .book_id }) },
});

fn case_46(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(KnApp, a, &conn, .{});
    db.drop_table(KnBook) catch {};
    db.drop_table(KnAuthor) catch {};
    try db.create_table(KnAuthor);
    try db.create_table(KnBook);
    _ = try db.insert(KnAuthor).values(&.{ .{ .id = 0, .name = "jia" }, .{ .id = 0, .name = "yi" } }).execute();
    _ = try db.insert(KnBook)
        .values(&.{
            .{ .id = 0, .author_name = "jia", .title = "old" },
            .{ .id = 0, .author_name = "yi", .title = "other" }
        })
        .execute();
    const id = (try db.from(KnAuthor).where(|x| => x.name == "jia").select(|x| => x.id).first()).!;
    // 只给主键：author_name 从库里那行取；留着原来的
    const made = try db.save_children(KnAuthor, id, .books, &.{.{ .id = 0, .author_name = "", .title = "new" }}, .{});
    try #expect(made.len == 1 and made[0].id != 0 and made[0].author_name == "jia");
    const titles = try db.from(KnBook)
        .where(|b| => b.author_name == "jia")
        .order_by(|b| => b.id)
        .select(|b| => b.title)
        .to_list();
    try #expect(titles.len == 2 and titles[0] == "old" and titles[1] == "new" and try db.from(KnBook).count() == 3);
    // 按业务键对上、列表里没有的删掉；别的作者的书不动
    _ = try db.save_children(KnAuthor, id, .books, &.{.{ .id = 0, .author_name = "", .title = "new" }}, .{
        .key = "title",
        .removed = .delete
    });
    try #expect(try db.from(KnBook).where(|b| => b.author_name == "jia").count() == 1
        and try db.from(KnBook).count() == 2);
    if (db.save_children(KnAuthor, id + 1000, .books, &.{}, .{ .removed = .delete })) |_| try #expect(false)
    else |e| try #expect(e == error.no_rows);
    try #expect(try db.from(KnBook).count() == 2);
    // 直达关系的嵌套列表，第一段接在父表不是主键的列上（作者的名字）：连回父表、按父行的主键拼回（原来报 nested_needs_single_pk）
    db.drop_table(KnChapter) catch {};
    try db.create_table(KnChapter);
    const book_ids = try db.from(KnBook)
        .order_by(|b| => b.id)
        .select(|b| => .{ .id = b.id, .who = b.author_name })
        .to_list();
    for b in book_ids {
        _ = try db.insert(KnChapter)
            .values(&.{
                .{ .id = 0, .book_id = b.id, .title = if (b.who == "jia") "j1" else "y1" },
                .{ .id = 0, .book_id = b.id, .title = if (b.who == "jia") "j2" else "y2" }
            })
            .execute();
    }
    const shelves = try db.from(KnAuthor)
        .order_by(|x| => x.id)
        .select(|x| => .{ .name = x.name, .chapters = x.chapters.order_by(|c| => c.id).select(|c| => c.title) })
        .to_list();
    try #expect(shelves.len == 2 and shelves[0].name == "jia" and shelves[1].name == "yi");
    try #expect(shelves[0].chapters.items.len == 2
        and shelves[0].chapters.items[0] == "j1"
        and shelves[0].chapters.items[1] == "j2");
    try #expect(shelves[1].chapters.items.len == 2 and shelves[1].chapters.items[0] == "y1");
    // 每个父行取前一条也行
    const firsts = try db.from(KnAuthor)
        .order_by(|x| => x.id)
        .select(|x| => .{
            .name = x.name,
            .chapters = x.chapters.order_by_desc(|c| => c.id).take(1).select(|c| => c.title)
        })
        .to_list();
    try #expect(firsts[0].chapters.items.len == 1
        and firsts[0].chapters.items[0] == "j2"
        and firsts[1].chapters.items[0] == "y2");
    try db.drop_table(KnChapter);
    try db.drop_table(KnBook);
    try db.drop_table(KnAuthor);
}

test "save_children：只给父行的主键，关联列从库里的行取；不动父行、别的父行的子行" for d in dbs {
    switch (d) {
        .sqlite => try case_46(Sqlite),
        .postgres => try case_46(Postgres),
        .mysql => try case_46(Mysql),
    }
}

const NpUser = query.table("np_users")
    .fields(.{
        .id = col.bigint().pk().auto(),
        .name = col.text().length(40),
        .age = col.int().nullable(),
        .city = col.text().length(40).nullable()
    });

fn case_47(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(App, a, &conn, .{});
    db.drop_table(NpUser) catch {};
    try db.create_table(NpUser);
    const one = try db.insert(NpUser).value(.{ .id = 0, .name = "alice", .age = 20, .city = "oslo" }).return_entity();
    // only_null：只清空是 null 的，name 不动
    try #expect(try db.update(NpUser)
        .entity(.{ .id = one.id, .name = "ignored", .age = null, .city = "ignored" })
        .only_null()
        .execute() == 1);
    const x = try db.find_or_error(NpUser, one.id);
    try #expect(x.name == "alice" and x.age == null and x.city.! == "oslo");
    // not_null：打补丁，null 的不动
    try #expect(try db.update(NpUser)
        .entity(.{ .id = one.id, .name = "bob", .age = 7, .city = null })
        .not_null()
        .execute() == 1);
    const y = try db.find_or_error(NpUser, one.id);
    try #expect(y.name == "bob" and y.age.! == 7 and y.city.! == "oslo");
    // 没有要写的：不发语句
    try #expect(try db.update(NpUser).entity(y).only_null().execute() == 0);
    try db.drop_table(NpUser);
}

test "更新时挑列：not_null 只写不空的、only_null 只清空是 null 的，都没有就不发语句" for d in dbs {
    switch (d) {
        .sqlite => try case_47(Sqlite),
        .postgres => try case_47(Postgres),
        .mysql => try case_47(Mysql),
    }
}

// 复合主键的父行（租户 + 编号）、复合外键的子行；子行下面还有一层
const CkMember = query.table("ck_members").fields(.{
    .tenant_id = col.bigint().pk(),
    .id = col.bigint().pk(),
    .name = col.text(),
});

const CkNote = query.table("ck_notes")
    .fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .member_id = col.bigint(), .body = col.text() });

const CkLine = query.table("ck_lines")
    .fields(.{ .id = col.bigint().pk(), .note_id = col.bigint(), .text = col.text() });

// 多对多：两头都是复合主键（租户 + 编号），中间表里租户那一列两边共用
const CkTag = query.table("ck_tags")
    .fields(.{ .tenant_id = col.bigint().pk(), .id = col.bigint().pk(), .name = col.text() });

const CkMemberTag = query.table("ck_member_tags").fields(.{
    .tenant_id = col.bigint().pk(),
    .member_id = col.bigint().pk(),
    .tag_id = col.bigint().pk(),
});

// 关系接在不是主键的两列上（租户 + 部门代号）
const CkDept = query.table("ck_depts")
    .fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .code = col.text().length(20) });

const CkStaff = query.table("ck_staff").fields(.{
    .id = col.bigint().pk(),
    .tenant_id = col.bigint(),
    .dept_code = col.text().length(20),
    .name = col.text(),
});

fn case_60(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists ck_member_tags; drop table if exists ck_tags; drop table if exists ck_lines; drop table if exists ck_notes; drop table if exists ck_members; drop table if exists ck_staff; drop table if exists ck_depts; create table ck_members(tenant_id bigint, id bigint, name text, primary key (tenant_id, id)); create table ck_notes(id bigint primary key, tenant_id bigint, member_id bigint, body text); create table ck_lines(id bigint primary key, note_id bigint, text text); create table ck_depts(id bigint primary key, tenant_id bigint, code varchar(20)); create table ck_staff(id bigint primary key, tenant_id bigint, dept_code varchar(20), name text); insert into ck_members values (1, 1, 'm1'), (1, 2, 'm2'), (2, 1, 'm3'), (2, 3, 'm4'); insert into ck_notes values (1, 1, 1, 'a'), (2, 1, 1, 'b'), (3, 2, 1, 'c'), (4, 1, 2, 'd'); insert into ck_lines values (1, 1, 'a1'), (2, 1, 'a2'), (3, 3, 'c1'); insert into ck_depts values (1, 1, 'dev'), (2, 2, 'dev'), (3, 1, 'ops'); insert into ck_staff values (1, 1, 'dev', 'ann'), (2, 2, 'dev', 'bo'), (3, 1, 'dev', 'cy'), (4, 2, 'ops', 'di'); create table ck_tags(tenant_id bigint, id bigint, name text, primary key (tenant_id, id)); create table ck_member_tags(tenant_id bigint, member_id bigint, tag_id bigint, primary key (tenant_id, member_id, tag_id)); insert into ck_tags values (1, 1, 'red'), (1, 2, 'blue'), (2, 1, 'green'); insert into ck_member_tags values (1, 1, 1), (1, 1, 2), (1, 2, 2), (2, 1, 1)"
    );
    const orm = D.session(App, a, &conn, .{});
    // 复合主键：m1 和 m3 的编号一样、租户不同，子行按两列拼回各自的父行
    const members = query.SourceIn(App, CkMember){};
    const trees = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{
        .name = m.name,
        .notes = m.notes.order_by(|n| => n.id).select(|n| => n.body),
    })).to_list();
    try #expect(trees.len == 4 and trees[0].name == "m1" and trees[2].name == "m3");
    try #expect(trees[0].notes.items.len == 2 and trees[0].notes.items[0] == "a" and trees[0].notes.items[1] == "b");
    try #expect(trees[1].notes.items.len == 1 and trees[1].notes.items[0] == "d");
    try #expect(trees[2].notes.items.len == 1 and trees[2].notes.items[0] == "c");
    try #expect(trees[3].notes.items.len == 0);
    // 每个父行只取第一条（按父键的两列分组）
    const firsts = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{
        .name = m.name,
        .notes = m.notes.order_by_desc(|n| => n.id).take(1).select(|n| => n.body),
    })).to_list();
    try #expect(firsts[0].notes.items.len == 1 and firsts[0].notes.items[0] == "b");
    try #expect(firsts[2].notes.items.len == 1 and firsts[2].notes.items[0] == "c" and firsts[3].notes.items.len == 0);
    // 子行下面还有一层：笔记的行按笔记自己的主键拼回
    const deep = try orm.query(members.where(|m| => m.id == 1).order_by(|m| => m.tenant_id).select(|m| => .{
        .name = m.name,
        .notes = m.notes.order_by(|n| => n.id).select(|n| => .{
            .body = n.body,
            .lines = n.lines.order_by(|l| => l.id).select(|l| => l.text),
        }),
    })).to_list();
    try #expect(deep.len == 2 and deep[0].notes.items.len == 2 and deep[1].notes.items.len == 1);
    try #expect(deep[0].notes.items[0].lines.items.len == 2 and deep[0].notes.items[1].lines.items.len == 0);
    try #expect(deep[1].notes.items[0].lines.items.len == 1 and deep[1].notes.items[0].lines.items[0] == "c1");
    // 多对多、两头都是复合主键：租户 1 的 1 号和租户 2 的 1 号各有各的标签（编号一样的 red / green 不串）
    const tagged = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{
        .name = m.name,
        .tags = m.tags.order_by(|t| => t.id).select(|t| => t.name),
    })).to_list();
    try #expect(tagged.len == 4 and tagged[0].tags.items.len == 2 and tagged[0].tags.items[0] == "red");
    try #expect(tagged[0].tags.items[1] == "blue"
        and tagged[1].tags.items.len == 1
        and tagged[1].tags.items[0] == "blue");
    try #expect(tagged[2].tags.items.len == 1 and tagged[2].tags.items[0] == "green" and tagged[3].tags.items.len == 0);
    // 每个父行只取一个、带条件
    const one = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{
        .name = m.name,
        .tags = m.tags.where(|t| => t.name != "red").order_by_desc(|t| => t.id).take(1).select(|t| => t.name),
    })).to_list();
    try #expect(one[0].tags.items.len == 1 and one[0].tags.items[0] == "blue" and one[2].tags.items[0] == "green");
    // 直达关系（隔着笔记到笔记的行）：第一段是复合外键，行按父行的两列拼回
    const reach = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{
        .name = m.name,
        .lines = m.lines.order_by(|l| => l.id).select(|l| => l.text),
    })).to_list();
    try #expect(reach[0].lines.items.len == 2 and reach[0].lines.items[0] == "a1" and reach[0].lines.items[1] == "a2");
    try #expect(reach[1].lines.items.len == 0 and reach[2].lines.items.len == 1 and reach[2].lines.items[0] == "c1");
    // 直达关系上每个父行取前一条（复合键分区）：最新的那行
    const last = try orm.query(members.order_by(|m| => m.tenant_id).then_by(|m| => m.id).select(|m| => .{
        .name = m.name,
        .lines = m.lines.order_by_desc(|l| => l.id).take(1).select(|l| => l.text),
    })).to_list();
    try #expect(last[0].lines.items.len == 1 and last[0].lines.items[0] == "a2");
    try #expect(last[1].lines.items.len == 0 and last[2].lines.items.len == 1 and last[2].lines.items[0] == "c1");
    // 关系接在不是主键的两列上：两个租户都有 dev，各算各的
    const depts = query.SourceIn(App, CkDept){};
    const staff = try orm.query(depts.order_by(|d| => d.id).select(|d| => .{
        .code = d.code,
        .names = d.staff.order_by(|s| => s.id).select(|s| => s.name),
    })).to_list();
    try #expect(staff.len == 3 and staff[0].names.items.len == 2 and staff[0].names.items[1] == "cy");
    try #expect(staff[1].names.items.len == 1 and staff[1].names.items[0] == "bo" and staff[2].names.items.len == 0);
}

test "嵌套投影：复合主键的父行、复合外键（每一列都对上）、每个父行取前几条、再套一层；多对多两头都是复合主键、直达关系的第一段是复合外键；关系接在不是主键的两列上" for d in dbs {
    switch (d) {
        .sqlite => try case_60(Sqlite),
        .postgres => try case_60(Postgres),
        .mysql => try case_60(Mysql),
    }
}

@query.Row
const Given = struct {
    id: i64, name: []const u8, ok: bool, price: d64, day: time.Date, at: time.DateTime, note: ?[]const u8 = null,
    rate: f64 = 0
};

fn case_given(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(&conn, "drop table if exists given_sales");
    try D.setup(&conn, "create table given_sales(id bigint primary key, month bigint, total bigint)");
    try D.setup(&conn, "insert into given_sales values (1, 1, 10), (2, 1, 5), (3, 3, 7)");
    const orm = D.session(App, a, &conn, .{});
    // 各种类型的列来回一趟
    const day = time.Date.of(2029, 2, 28);
    const rows = try orm.values("given", &[_]Given{
        .{ .id = 1, .name = "a'b", .ok = true, .price = 1.50, .day, .at = day.at(8, 30, 0), .note = "x", .rate = 0.5 },
        .{ .id = 2, .name = "", .ok = false, .price = -3, .day = day.add_days(1), .at = day.at(0, 0, 0) }
    }).where(|g| => g.id > 0).order_by_desc(|g| => g.id).to_list();
    try #expect(rows.len == 2 and rows[0].id == 2 and rows[1].name == "a'b" and rows[1].ok and !rows[0].ok);
    try #expect(rows[1].price == 1.5 and rows[0].day == time.Date.of(2029, 3, 1) and rows[1].at == day.at(8, 30, 0));
    try #expect(rows[0].note == null and rows[1].note.! == "x" and rows[1].rate == 0.5);
    // 补齐没有数据的月份：连过来的是一条查询，没连上的那行是 null
    @query.Row
    const Month = struct { n: i64 };
    const sums = query.Source(GivenSale){}.group_by(|s| => s.month)
        .select(|g| => .{ .month = g.key, .total = g.sum(|s| => s.total), .many = g.count() });
    const months = orm.values("months", &[_]Month{ .{ .n = 1 }, .{ .n = 2 }, .{ .n = 3 } });
    const filled = try months.left_join(sums, |m, s| => m.n == s.month)
        .select(|m, s| => .{ .n = m.n, .total = if (s) |x| x.total else 0, .none = s == null })
        .order_by(|r| => r.n).to_list();
    try #expect(filled.len == 3 and filled[0].total == 15 and filled[1].total == 0 and filled[2].total == 7);
    try #expect(!filled[0].none and filled[1].none);
    // 一行都没有；参数里的值接着算
    try #expect(try orm.values("months", &[_]Month{}).count() == 0);
    try #expect((try orm.values("months", &[_]Month{ .{ .n = 4 }, .{ .n = 6 } }).select(|m| => m.n * 2).sum()).! == 20);
}

const GivenSale = query.table("given_sales")
    .fields(.{ .id = col.bigint().pk(), .month = col.bigint(), .total = col.bigint() });

test "内存里的一串行当表用（db.values）：各种类型来回一样、左连查询补齐缺的、一行没有也行" for d in dbs {
    switch (d) {
        .sqlite => try case_given(Sqlite),
        .postgres => try case_given(Postgres),
        .mysql => try case_given(Mysql),
    }
}
