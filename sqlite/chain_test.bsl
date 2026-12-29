// 链式查询（用户 2026-12-21 定：去掉 from … select，改成 easy-query-ts 式的链；编译器把子句链拼成查询、编译期翻成 SQL 计划）
import std.core.testing;
import std.diag;
import std.core.collections.{List};
import std.core.json;
import std.core.mem;
import sqlite;
import query;
import query.{col, Row};

const ChUser = query.table("ch_users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .age = col.int(),
    .dept = col.text(),
});

const ChPost = query.table("ch_posts").fields(.{
    .id = col.bigint().pk().auto(),
    .user_id = col.bigint(),
    .title = col.text(),
    .published = col.boolean(),
});

fn seed(db: *const A.SessionOf(App)) !void {
    try db.create_table(ChUser);
    try db.create_table(ChPost);
    _ = try db.insert(ChUser).values(&.{
        .{ .id = 0, .name = "ada", .age = 36, .dept = "eng" },
        .{ .id = 0, .name = "bob", .age = 17, .dept = "ops" },
        .{ .id = 0, .name = "cy", .age = 52, .dept = "eng" },
    }).execute();
    _ = try db.insert(ChPost).values(&.{
        .{ .id = 0, .user_id = 1, .title = "a1", .published = true },
        .{ .id = 0, .user_id = 1, .title = "a2", .published = false },
        .{ .id = 0, .user_id = 3, .title = "c1", .published = true },
    }).execute();
}

test "链式：where / order_by / then_by / select、出口、join、group_by、嵌套投影、按条件写" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    const min_age: i32 = 18;
    const adults = try db.from(ChUser)
        .where(|u| => u.age >= min_age)
        .order_by(|u| => u.dept)
        .then_by_desc(|u| => u.age)
        .select(|u| => u.name)
        .to_list();
    try #expect(adults.len == 2 and adults[0] == "cy" and adults[1] == "ada");

    const n = try db.from(ChUser).where(|u| => u.dept == "eng").count();
    try #expect(n == 2);
    const first = (try db.from(ChUser)
        .order_by(|u| => u.age)
        .select(|u| => .{ .name = u.name, .age = u.age })
        .first()).!;
    try #expect(first.name == "bob" and first.age == 17);
    const whole = try db.from(ChUser).where(|u| => u.name == "cy").to_list(); // 没写 select：整行
    try #expect(whole.len == 1 and whole[0].age == 52);

    // join：lambda 的参数是两个范围变量
    const pairs = try db.from(ChUser)
        .join(db.from(ChPost), |u, p| => u.id == p.user_id)
        .where(|u, p| => p.published)
        .order_by(|u, p| => p.title)
        .select(|u, p| => .{ .who = u.name, .what = p.title })
        .to_list();
    try #expect(pairs.len == 2 and pairs[0].who == "ada" and pairs[1].what == "c1");

    // group_by：后面的 lambda 的参数是分组
    const by_dept = try db.from(ChUser)
        .group_by(|u| => u.dept)
        .order_by(|g| => g.key)
        .select(|g| => .{ .dept = g.key, .n = g.count(), .oldest = g.max(|x| => x.age) })
        .to_list();
    try #expect(by_dept.len == 2 and by_dept[0].dept == "eng" and by_dept[0].n == 2 and by_dept[0].oldest.! == 52);

    // 空值过滤：只看参数的条件按这次的值折掉（参数是 null / false 时那一截条件没了，SQL 里也不写）
    const no_name: ?[]const u8 = null;
    const ada: ?[]const u8 = "ada";
    try #expect(try db.from(ChUser).where(|u| => no_name == null or u.name == no_name).count() == 3);
    try #expect(try db.from(ChUser).where(|u| => ada == null or u.name == ada).count() == 1);
    const only_adults = false;
    try #expect(try db.from(ChUser).where(|u| => !only_adults or u.age >= 18).count() == 3);
    const sql_all = try db.from(ChUser).where(|u| => no_name == null or u.name == no_name).to_sql();
    try #expect(!sql_all.sql.contains("WHERE"));
    const sql_one = try db.from(ChUser).where(|u| => ada == null or u.name == ada).to_sql();
    try #expect(sql_one.sql.contains("WHERE") and !sql_one.sql.contains("NULL"));

    // 关系上的链：嵌套投影
    const with_posts = try db.from(ChUser)
        .where(|u| => u.dept == "eng")
        .order_by(|u| => u.id)
        .select(|u| => .{
            .name = u.name,
            .titles = u.posts.where(|p| => p.published).order_by(|p| => p.title).select(|p| => p.title)
        })
        .to_list();
    try #expect(with_posts.len == 2
        and with_posts[0].titles.items.len == 1
        and with_posts[0].titles.items[0] == "a1"
        and with_posts[1].titles.items[0] == "c1");

    // 按条件写：表达式更新、改成给的值、删除
    try #expect(try db.from(ChUser).where(|u| => u.dept == "ops").select(|u| => .{ .age = u.age + 1 }).update() == 1);
    try #expect(try db.from(ChUser).where(|u| => u.age < 20).set(.{ .dept = "intern" }) == 1);
    const bob = (try db.from(ChUser).where(|u| => u.dept == "intern").first()).!;
    try #expect(bob.name == "bob" and bob.age == 18);
    try #expect(try db.from(ChPost).where(|p| => !p.published).delete() == 1);
    try #expect(try db.from(ChPost).where(|p| => p.user_id > 0).count() == 2);
}

// 这个文件的实体之间的关系
pub const App = query.Schema(.{ ChUser, ChPost }, .{
    .ChUser = .{ .posts = query.many(ChPost, .{ .to = .user_id }) },
    .ChPost = .{ .user = query.one(ChUser, .{ .from = .user_id }) },
});

// ---------------------------------------------------------------- 分组走关系

const Sale = query.table("sales").fields(.{ .id = col.bigint().pk().auto(), .who = col.text(), .fee = col.int() });
const SaleLine = query.table("sale_lines")
    .fields(.{ .id = col.bigint().pk().auto(), .sale_id = col.bigint(), .n = col.int() });
const Till = query.Schema(.{ Sale, SaleLine }, .{ .SaleLine = .{ .sale = query.one(Sale, .{ .from = .sale_id }) } });

test "分组的键走关系：按订单上的人汇总，多列的键、组里的聚合也走得了" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Till, arena.allocator(), &conn);
    try db.create_tables(.{});
    try db.insert(Sale)
        .values(&.{ .{ .who = "ann", .fee = 3 }, .{ .who = "bob", .fee = 4 }, .{ .who = "ann", .fee = 5 } })
        .execute();
    try db.insert(SaleLine).values(&.{
        .{ .sale_id = 1, .n = 2 }, .{ .sale_id = 2, .n = 7 }, .{ .sale_id = 3, .n = 5 }, .{ .sale_id = 1, .n = 1 }
    }).execute();
    const by = try db.from(SaleLine)
        .group_by(|l| => l.sale.who)
        .order_by(|g| => g.key)
        .select(|g| => .{ .who = g.key, .n = g.sum(|l| => l.n), .top = g.max(|l| => l.sale.fee) })
        .to_list();
    try #expect(by.len == 2 and by[0].who.! == "ann" and by[0].n == 8 and by[0].top.! == 5);
    try #expect(by[1].who.! == "bob" and by[1].n == 7 and by[1].top.! == 4);
    const two = try db.from(SaleLine)
        .group_by(|l| => .{ .who = l.sale.who, .big = l.n > 2 })
        .select(|g| => .{ .who = g.key.who, .big = g.key.big, .c = g.count() })
        .to_list();
    try #expect(two.len == 3);
}

@inline(.never)
fn dirty(n: usize) usize { // 用掉一段栈：查询里的参数要是已经交还了，这里就盖掉
    var xs: [512]usize = undefined;
    for *x, i in &xs, [0..) { x.* = n + i; }
    return xs[n % 512];
}

@inline(.never)
fn search(db: *const A.SessionOf(App), min: ?i32, dept: ?[]const u8, word: ?[]const u8) ![]const []const u8 {
    var q = db.from(ChUser).order_by(|u| => u.id);
    if (min) |least| {
        const age = least + 1; // 里层块的变量：值拷进查询，出了块照样能用
        q = q.where(|u| => u.age >= age);
    }
    _ = dirty(1);
    if (dept != null) q = q.where(|u| => u.dept == dept);
    _ = dirty(2);
    if (word) |w| q = q.where(|u| => u.name.contains(w));
    _ = dirty(3);
    return q.select(|u| => u.name).to_list();
}

test "带条件一步步拼 where：每种组合的条件都在、参数都对（release 档参数的存储曾经收早了）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, arena.allocator(), &conn);
    try seed(&db);
    try #expect((try search(&db, null, null, null)).len == 3);
    try #expect((try search(&db, 17, null, null)).len == 2);
    try #expect((try search(&db, null, "ops", null))[0] == "bob");
    const both = try search(&db, 40, "eng", null);
    try #expect(both.len == 1 and both[0] == "cy");
    const all = try search(&db, 17, "eng", "d");
    try #expect(all.len == 1 and all[0] == "ada");
    try #expect((try search(&db, 60, "eng", "d")).len == 0);
}

const Member = query.table("ch_members").fields(.{
    .id = col.bigint().pk().auto(),
    .email = col.text().unique(),
});
const Club = query.Schema(.{Member}, .{});

test "主键、唯一约束重了报 unique_violation，数据库的说明附在错误上；sync_tables 再跑一次不动已有的表" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Club, arena.allocator(), &conn);
    try db.sync_tables();
    try db.insert(Member).value(.{ .email = "a@x" }).execute();
    try #expect((try db.sync_tables(.{})).statements.len == 0);
    try #expect_error(error.unique_violation, db.insert(Member).value(.{ .email = "a@x" }).execute());
    var buf: [100]u8 = undefined;
    try #expect(diag.error_said(&buf) == "UNIQUE constraint failed: ch_members.email");
    try #expect((try db.from(Member).count()) == 1);
}

const Note = query.table("ch_notes").fields(.{
    .id = col.bigint().pk().auto(),
    .text = col.text().default(|| => "没写"),
    .stars = col.int().default(|| => 5),
    .tag = col.text().nullable(),
});
const Notes = query.Schema(.{Note}, .{});

test "insert(E).value(.{ … })：写了 0、空串的照写，没写的才用列的默认值" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Notes, arena.allocator(), &conn);
    try db.sync_tables();
    const zero = try db.insert(Note).value(.{ .text = "", .stars = 0 }).return_entity();
    try #expect(zero.stars == 0 and zero.text == "" and zero.tag == null);
    const left = try db.insert(Note).value(.{ .tag = "x" }).return_entity();
    try #expect(left.stars == 5 and left.text == "没写" and left.tag.! == "x");
    const some: i32 = 0;
    try db.insert(Note).value(.{ .stars = some }).execute();
    try #expect((try db.from(Note).where(|n| => n.stars == 0).count()) == 2);
    // 整个实体的变量分不出写没写：0 当没写
    const row = Note{ .stars = 0, .text = "y" };
    try #expect((try db.insert(Note).value(row).return_entity()).stars == 5);
}

const Phase = enum { draft, live, closed };
const Level = enum(i32) { low = 1, high = 5, pub const DbType = i32; }; // 没有值是 0 的成员
const Task = query.table("ch_tasks").fields(.{
    .id = col.bigint().pk().auto(),
    .phase = col.of(Phase).default(|| => .live),
    .shown = col.boolean().default(|| => true),
    .tries = col.int().db_default("3"),
    .kind = col.of(Phase).db_default("'closed'"),
    .cost = col.decimal(d64, 12, 2).default(|| => 1.5),
    .level = col.of(Level).default(|| => .high),
});
const Tasks = query.Schema(.{Task}, .{});

fn add_task(db: *const Session(Tasks), shown: bool) !i64 { // 会话的类型写得出来：能当参数
    return db.insert(Task).value(.{ .shown }).return_id();
}

test "定了两位小数的列：库里算出来的也收成两位（PostgreSQL、MySQL 自己收，SQLite 不管）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Tasks, arena.allocator(), &conn);
    try db.sync_tables();
    const id = try db.insert(Task).value(.{ .cost = 0.25 }).return_id();
    try db.from(Task).where(|t| => t.id == id).select(|t| => .{ .cost = t.cost * 0.9 }).update();
    try #expect((try db.from(Task).where(|t| => t.id == id).select(|t| => t.cost).first_or_error()) == 0.23);
}

const Taking = query.table("takings").fields(.{
    .id = col.bigint().pk().auto(), .n = col.int(), .shop = col.text()
});

test "一次写几个排序键：order_by(|x| => .{ 头一个, 第二个 })，后面还能接 then_by" {
    const Takings = query.Schema(.{Taking}, .{});
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Takings, a, &conn);
    try db.sync_tables();
    try db.insert(Taking)
        .values(&.{ .{ .n = 2, .shop = "b" }, .{ .n = 1, .shop = "b" }, .{ .n = 9, .shop = "a" } })
        .execute();
    const shown: Fn([]const Taking) []const u8 = |rows| => {
        var out = List(u8).init(a);
        for s in rows { out.print($"{s.shop}{s.n} "); }
        return out.items;
    };
    try #expect(shown(try db.from(Taking).order_by(|x| => .{ x.shop, x.n }).to_list()) == "a9 b1 b2 ");
    try #expect(shown(try db.from(Taking).order_by_desc(|x| => .{ x.shop, x.n }).to_list()) == "b2 b1 a9 ");
    try #expect(shown(try db.from(Taking)
        .order_by(|x| => .{x.shop})
        .then_by_desc(|x| => x.n)
        .to_list()) == "a9 b2 b1 ");
}

test "布尔、枚举的列也能有默认值：没写到的才补；库的默认值没写到时由库给；写了 false、第一个成员的照写" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Tasks, arena.allocator(), &conn);
    try db.sync_tables();
    const all = try db.insert(Task).value(.{ .cost = 2 }).return_entity();
    try #expect(all.phase == .live and all.shown and all.tries == 3 and all.kind == .closed and all.cost == 2
        and all.level == .high);
    const own = try db.insert(Task)
        .value(.{ .phase = .draft, .shown = false, .tries = 0, .kind = .draft })
        .return_entity();
    try #expect(own.phase == .draft and !own.shown and own.tries == 0 and own.kind == .draft and own.cost == 1.5);
    // 整个实体的：布尔、枚举照写的来
    const row = Task{ .phase = .draft, .shown = false, .tries = 1, .kind = .live, .level = .low };
    const back = try db.insert(Task).value(row).return_entity();
    try #expect(back.phase == .draft and !back.shown and back.kind == .live and back.cost == 1.5);
    const id = try add_task(&db, false);
    try #expect((try db.from(Task).where(|t| => t.id == id and !t.shown and t.phase == .live).count()) == 1);
}

const Shelf = query.table("ch_shelves").fields(.{ .id = col.bigint().pk().auto(), .name = col.text() });
const Label = query.table("ch_labels").fields(.{ .shelf_id = col.bigint().pk(), .text = col.text().pk() });
const Shop = query.Schema(.{ Shelf, Label }, .{ .Shelf = .{ .labels = query.many(Label, .{ .to = .shelf_id }) } });

@Row
const ShelfRow = struct { name: []const u8, labels: query.Nested([]const u8, Label) };

test "子列表写成 JSON 是数组（没有 items 那一层），读得回来；有名字的行、一页的结果也是" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Shop, a, &conn);
    try db.sync_tables();
    const id = try db.insert(Shelf).value(.{ .name = "a" }).return_id();
    for text in [_][]const u8{ "x", "y" } { try db.insert(Label).value(.{ .shelf_id = id, .text }).execute(); }
    try db.insert(Shelf).value(.{ .name = "b" }).execute();
    const q = db.from(Shelf).order_by(|s| => s.id);
    const page = try q.select(|s| => .{ .name = s.name, .labels = s.labels.select(|l| => l.text) }).page(1, 10);
    const text = try json.to_text(a, page);
    try #expect(text == "{\"total\":2,\"rows\":[{\"name\":\"a\",\"labels\":[\"x\",\"y\"]},{\"name\":\"b\",\"labels\":[]}]}");
    const rows = try q.select(|s| => ShelfRow{ .name = s.name, .labels = s.labels.select(|l| => l.text) }).to_list();
    const back = try json.parse([]const ShelfRow, a, try json.to_text(a, rows), .{});
    try #expect(back.len == 2 and back[0].labels.items.len == 2 and back[0].labels.items[1] == "y");
}
