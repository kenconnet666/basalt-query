// 实体的写入语句：按元数据和值生成 INSERT / UPDATE / DELETE
import std.core.testing;
import std.core.mem;
import std.core.fmt;
import ..model.attrs.{Auto, Default, InsertOnly, OnUpdate, Pk, SoftDelete, Version};
import ..sql.dialect.{ansi};
import ..funcs.writes;
import .source.{Source};
import sql.{Value};

const Money = struct {
    cents: i64,
    pub const DbType = i64;
    pub fn from_db(x: i64) Money {
        return .{ .cents = x };
    }
    pub fn to_db(self: Money) i64 {
        return self.cents;
    }
};

const Product = struct {
    @Pk @Auto id: i64,
    name: []const u8,
    price: Money,
    note: ?[]const u8,
};

const Link = struct {
    @Pk a: i64,
    @Pk b: i64,
    tag: []const u8,
};

const Bare = struct { @Pk id: i64 };

test "INSERT：@Auto 的字段不写、值按类型钩子转、多行一条语句" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const rows = [_]Product{
        .{ .id = 0, .name = "tea", .price = .{ .cents = 1250 }, .note = null },
        .{ .id = 0, .name = "mug", .price = .{ .cents = 800 }, .note = "blue" },
    };
    const stmts = try insert_stmts(Product, a, ansi, &rows);
    try #expect(stmts.len == 1);
    try #expect(stmts[0].sql == "INSERT INTO \"products\" (\"name\", \"price\", \"note\") VALUES (?, ?, NULL), (?, ?, ?)");
    try #expect(stmts[0].params.len == 5 and stmts[0].params[0].text == "tea" and stmts[0].params[1].int == 1250);
    try #expect(stmts[0].params[4].text == "blue");
}

test "批量 UPDATE：同一组列合成一条 CASE 主键 WHEN … 的语句，WHERE 主键 IN (…)" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const rows = [_]Product{
        .{ .id = 1, .name = "a", .price = .{ .cents = 1 }, .note = null },
        .{ .id = 2, .name = "b", .price = .{ .cents = 2 }, .note = "x" }
    };
    const st = try update_many_stmts(Product, a, ansi, rows[0..]);
    try #expect(st.len == 1);
    try #expect(st[0].sql == "UPDATE \"products\" SET \"name\" = CASE \"id\" WHEN ? THEN ? WHEN ? THEN ? ELSE \"name\" END, \"price\" = CASE \"id\" WHEN ? THEN ? WHEN ? THEN ? ELSE \"price\" END, \"note\" = CASE \"id\" WHEN ? THEN NULL WHEN ? THEN ? ELSE \"note\" END WHERE \"id\" IN (?, ?)");
}

test "UPDATE：除主键和 @Auto 的都写、按主键定位；多列主键用 AND" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const p = Product{ .id = 7, .name = "tea", .price = .{ .cents = 99 }, .note = null };
    const u = try update_stmt(Product, a, ansi, p);
    try #expect(u.sql == "UPDATE \"products\" SET \"name\" = ?, \"price\" = ?, \"note\" = NULL WHERE \"id\" = ?");
    try #expect(u.params.len == 3 and u.params[2].int == 7);
    const l = Link{ .a = 1, .b = 2, .tag = "x" };
    const lu = try update_stmt(Link, a, ansi, l);
    try #expect(lu.sql == "UPDATE \"links\" SET \"tag\" = ? WHERE \"a\" = ? AND \"b\" = ?");
    try #expect(lu.params.len == 3 and lu.params[1].int == 1 and lu.params[2].int == 2);
}

fn update_fails(a: mem.Allocator) bool {
    _ = update_stmt(Bare, a, ansi, .{ .id = 1 }) catch return true;
    return false;
}

test "DELETE：按主键；只有主键没有别的字段时 UPDATE 是 nothing_to_update" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const d = try delete_stmt(Product, a, ansi, .{ .id = 3, .name = "", .price = .{ .cents = 0 }, .note = null });
    try #expect(d.sql == "DELETE FROM \"products\" WHERE \"id\" = ?" and d.params[0].int == 3);
    try #expect(update_fails(a));
}

test "UPSERT：ON CONFLICT（ansi）；没有可改的列时 DO NOTHING；MySQL 风格" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const p = Product{ .id = 5, .name = "tea", .price = .{ .cents = 10 }, .note = null };
    const s1 = try upsert_stmts(Product, a, ansi, &.{p});
    try #expect(s1.len == 1);
    try #expect(s1[0].sql == "INSERT INTO \"products\" (\"id\", \"name\", \"price\", \"note\") VALUES (?, ?, ?, NULL) ON CONFLICT (\"id\") DO UPDATE SET \"name\" = excluded.\"name\", \"price\" = excluded.\"price\", \"note\" = excluded.\"note\"");
    try #expect(s1[0].params[0].int == 5);
    const s2 = try upsert_stmts(Bare, a, ansi, &.{.{ .id = 1 }});
    try #expect(s2[0].sql == "INSERT INTO \"bares\" (\"id\") VALUES (?) ON CONFLICT (\"id\") DO NOTHING");
    var my = ansi;
    my.conflict = .on_duplicate_key;
    my.quote_open = '`';
    my.quote_close = '`';
    const s3 = try upsert_stmts(Product, a, my, &.{p});
    try #expect(s3[0].sql == "INSERT INTO `products` (`id`, `name`, `price`, `note`) VALUES (?, ?, ?, NULL) AS new ON DUPLICATE KEY UPDATE `name` = new.`name`, `price` = new.`price`, `note` = new.`note`");
}

test "UPSERT：照原来的值算、带条件（ansi、MySQL 一列一列判，条件看的那一列排最后）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const p = Product{ .id = 5, .name = "tea", .price = .{ .cents = 10 }, .note = null };
    const least: i64 = 3;
    const q = Source(Product){};
    const sel = try q.where(|x| => x.id > least and x.name != writes.incoming(x.name))
        .select(|x| => .{ .name = writes.incoming(x.name), .note = x.note ?? writes.incoming(x.note) ?? "none" })
        .plan(a);
    const how = UpsertSets{ .names = &.{ "name", "note" }, .sel };
    const s1 = try upsert_stmts(Product, a, ansi, &.{p}, .{}, .{}, how);
    try #expect(s1[0].sql.ends_with("ON CONFLICT (\"id\") DO UPDATE SET \"name\" = excluded.\"name\", \"note\" = coalesce(coalesce(\"products\".\"note\", excluded.\"note\"), ?) WHERE \"products\".\"id\" > ? AND \"products\".\"name\" <> excluded.\"name\""));
    try #expect(s1[0].params.len == 5 and s1[0].params[4].int == 3);
    var my = ansi;
    my.conflict = .on_duplicate_key;
    my.quote_open = '`';
    my.quote_close = '`';
    const s2 = try upsert_stmts(Product, a, my, &.{p}, .{}, .{}, how);
    const judged = "IF(`products`.`id` > ? AND `products`.`name` <> new.`name`, ";
    try #expect(s2[0].sql.ends_with(fmt.alloc_print(
        a,
        $" AS new ON DUPLICATE KEY UPDATE `note` = {judged}coalesce(coalesce(`products`.`note`, new.`note`), ?), `products`.`note`), `name` = {judged}new.`name`, `products`.`name`)"
    )));
}

// 行为属性：@Default / @OnUpdate / @InsertOnly / @Version / @SoftDelete
fn stamp() Value {
    return .{ .int = 1700000000 };
}

const Doc = struct {
    @Pk @Auto id: i64,
    title: []const u8,
    @InsertOnly created_by: []const u8,
    @Default(.{ .by = stamp }) created_at: i64,
    @OnUpdate(.{ .by = stamp }) updated_at: i64,
    @Version rev: u32,
    @SoftDelete deleted: bool,
};

test "行为属性：INSERT 的 @Default（0 就调函数）、UPDATE 不写 @InsertOnly、@OnUpdate 写函数的值、@Version 写旧值 + 1 并带旧版本条件" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const fresh = Doc{
        .id = 0,
        .title = "t",
        .created_by = "ada",
        .created_at = 0,
        .updated_at = 0,
        .rev = 0,
        .deleted = false
    };
    const ins = try insert_stmts(Doc, a, ansi, &.{fresh});
    try #expect(ins[0].sql == "INSERT INTO \"docs\" (\"title\", \"created_by\", \"created_at\", \"updated_at\", \"rev\", \"deleted\") VALUES (?, ?, ?, ?, ?, ?)");
    try #expect(ins[0].params[2].int == 1700000000); // created_at 是 0：用 @Default 的函数
    const given = Doc{
        .id = 0,
        .title = "t",
        .created_by = "ada",
        .created_at = 42,
        .updated_at = 0,
        .rev = 0,
        .deleted = false
    };
    const ins2 = try insert_stmts(Doc, a, ansi, &.{given});
    try #expect(ins2[0].params[2].int == 42); // 给了值就用给的
    const row = Doc{
        .id = 7,
        .title = "u",
        .created_by = "ada",
        .created_at = 5,
        .updated_at = 5,
        .rev = 3,
        .deleted = false
    };
    const u = try update_stmt(Doc, a, ansi, row);
    try #expect(u.sql == "UPDATE \"docs\" SET \"title\" = ?, \"created_at\" = ?, \"updated_at\" = ?, \"rev\" = ?, \"deleted\" = ? WHERE \"id\" = ? AND \"rev\" = ? AND \"deleted\" = ?");
    try #expect(u.params[2].int == 1700000000
        and u.params[3].int == 4
        and u.params[5].int == 7
        and u.params[6].int == 3);
}

test "行为属性：@SoftDelete 的实体 delete 变成 UPDATE（deleted = true、版本 + 1），hard_delete 才真删" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const row = Doc{
        .id = 7,
        .title = "u",
        .created_by = "ada",
        .created_at = 5,
        .updated_at = 5,
        .rev = 3,
        .deleted = false
    };
    const d = try delete_stmt(Doc, a, ansi, row);
    try #expect(d.sql == "UPDATE \"docs\" SET \"rev\" = ?, \"deleted\" = ? WHERE \"id\" = ? AND \"rev\" = ? AND \"deleted\" = ?");
    try #expect(d.params[0].int == 4 and d.params[1].boolean and d.params[2].int == 7 and d.params[3].int == 3);
    const h = try hard_delete_stmt(Doc, a, ansi, row);
    try #expect(h.sql == "DELETE FROM \"docs\" WHERE \"id\" = ? AND \"rev\" = ?");
}
