//*
ORM 自己会写的列：default、on_update、version / version_by——按主键改、批量改、按条件改（set、表达式、JSON）写的一样。
对应 easy-query-ts 的 write-regressions.test.ts（$onUpdate on rows read back）、changes.test.ts（自定义版本规则）。
*//
import std.core.testing;
import std.core.mem;
import std.core.time.{DateTime};
import std.core.bytes.{Uuid};
import query;
import query.{col};

const refreshed = DateTime{ .year = 2026, .month = 1, .day = 2, .hour = 3, .minute = 4, .second = 5 };
const old = DateTime{ .year = 2020, .month = 1, .day = 1, .hour = 0, .minute = 0, .second = 0 };

fn now() DateTime {
    return refreshed;
}

threadlocal var serial: usize = 0;
const revs = [_][]const u8{ "r0", "r1", "r2", "r3", "r4", "r5" };

fn next_rev() []const u8 {
    serial += 1;
    return revs[serial - 1];
}

const Meta = struct { tags: []const []const u8 };
const CoNote = query.table("co_notes").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
    .meta = col.json(Meta),
    .created_at = col.datetime().default(now),
    .updated_at = col.datetime().on_update(now),
    .rev = col.bigint().version(),
});
const CoDoc = query.table("co_docs")
    .fields(.{ .id = col.bigint().pk(), .body = col.text(), .rev = col.text().version_by(next_rev) });

fn same(x: DateTime, y: DateTime) bool {
    return x.to_unix() == y.to_unix();
}

fn columns_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, a, &conn, .{});
    db.drop_table(CoNote) catch {};
    try db.create_table(CoNote);
    // 没写的列：default 调函数，版本从 0 起
    _ = try db.insert(CoNote)
        .values(&.{
            .{ .id = 1, .title = "a", .meta = .{ .tags = &.{} }, .updated_at = old },
            .{ .id = 2, .title = "b", .meta = .{ .tags = &.{} }, .updated_at = old, .created_at = old }
        })
        .execute();
    const one = try db.find_or_error(CoNote, 1);
    try #expect(same(one.created_at, refreshed) and same(one.updated_at, old) and one.rev == 0);
    try #expect(same((try db.find_or_error(CoNote, 2)).created_at, old)); // 给了的照给的

    // 读出来改了再写：不把旧的 updated_at 写回去
    var row = one;
    row.title = "a!";
    try #expect(try db.update(CoNote).entity(row).execute() == 1);
    const after = try db.find_or_error(CoNote, 1);
    try #expect(after.title == "a!" and same(after.updated_at, refreshed) and after.rev == 1);

    // 按条件改：updated_at 和版本照样写，拿着旧版本的人改不到
    try #expect(try db.from(CoNote).where(|n| => n.id == 2).set(.{ .title = "b2" }) == 1);
    const two = try db.find_or_error(CoNote, 2);
    try #expect(same(two.updated_at, refreshed) and two.rev == 1 and two.title == "b2");
    try #expect(try db.from(CoNote).select(|n| => .{ .title = "all" }).all().update() == 2);
    try #expect((try db.find_or_error(CoNote, 1)).rev == 2 and (try db.find_or_error(CoNote, 2)).rev == 2);
    try #expect(try db.update(CoNote).entity(two).execute() == 0); // two 的版本是 1，库里已经是 2
    try #expect(try db.from(CoNote)
        .where(|n| => n.id == 1)
        .update_json(.meta, &.{query.JsonEdit.append(a, &.{"tags"}, "x")}) == 1);
    const edited = try db.find_or_error(CoNote, 1);
    try #expect(edited.rev == 3 and edited.meta.tags.len == 1);
    // 明确给的照给的
    try #expect(try db.from(CoNote).where(|n| => n.id == 1).set(.{ .updated_at = old, .rev = 9 }) == 1);
    const given = try db.find_or_error(CoNote, 1);
    try #expect(same(given.updated_at, old) and given.rev == 9);
    // with_version 对着写
    try #expect(try db.from(CoNote).where(|n| => n.id == 1).with_version(9).set(.{ .title = "v" }) == 1);
    try #expect((try db.find_or_error(CoNote, 1)).rev == 10);

    // 自己定的版本：插入时第一个，每次改换下一个
    serial = 0;
    db.drop_table(CoDoc) catch {};
    try db.create_table(CoDoc);
    _ = try db.insert(CoDoc).value(.{ .id = 1, .body = "a" }).execute();
    const before = try db.find_or_error(CoDoc, 1);
    try #expect(before.rev == "r0");
    var changed = before;
    changed.body = "b";
    try #expect(try (try db.update(CoDoc).changes(before, changed)).execute() == 1);
    try #expect((try db.find_or_error(CoDoc, 1)).rev == "r1");
    try #expect(try db.from(CoDoc).where(|d| => d.id == 1).set(.{ .body = "c" }) == 1);
    try #expect((try db.find_or_error(CoDoc, 1)).rev == "r2");
    try #expect(try db.from(CoDoc).where(|d| => d.id == 1).with_version("r2").set(.{ .body = "d" }) == 1);
    try #expect((try db.find_or_error(CoDoc, 1)).rev == "r3");
    try #expect(try db.update(CoDoc).entity(before).execute() == 0);
}

test "自己会写的列：default / on_update / 版本，按主键改和按条件改一样" for d in dbs {
    switch (d) {
        .sqlite => try columns_case(Sqlite),
        .postgres => try columns_case(Postgres),
        .mysql => try columns_case(Mysql),
    }
}

const CoBatch = query.table("co_batch")
    .fields(.{ .id = col.bigint().pk(), .title = col.text(), .updated_at = col.datetime().on_update(now) });

fn batch_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, arena.allocator(), &conn, .{});
    db.drop_table(CoBatch) catch {};
    try db.create_table(CoBatch);
    _ = try db.insert(CoBatch)
        .values(&.{ .{ .id = 1, .title = "a", .updated_at = old }, .{ .id = 2, .title = "b", .updated_at = old } })
        .execute();
    const rows = try db.from(CoBatch).order_by(|n| => n.id).to_list();
    for *r in rows { r.title = "z"; }
    try #expect(try db.update(CoBatch).entities(rows).execute() == 2);
    for r in try db.from(CoBatch).to_list() { try #expect(r.title == "z" and same(r.updated_at, refreshed)); }
}

test "批量改：on_update 的列不写回读出来的旧值" for d in dbs {
    switch (d) {
        .sqlite => try batch_case(Sqlite),
        .postgres => try batch_case(Postgres),
        .mysql => try batch_case(Mysql),
    }
}

// 对应 easy-query-ts 的 sql-convert.test.ts：库里存成十六进制，读出来是原文
const hex_read = query.SqlFn{
    .sqlite = "CAST(unhex($1) AS TEXT)",
    .postgres = "convert_from(decode($1, 'hex'), 'UTF8')",
    .mysql = "CONVERT(UNHEX($1) USING utf8mb4)"
};
const hex_write = query.SqlFn{
    .sqlite = "hex($1)",
    .postgres = "upper(encode(convert_to($1, 'UTF8'), 'hex'))",
    .mysql = "HEX($1)"
};
const CvContact = query.table("cv_contacts")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .phone = col.text().sql_convert(hex_read, hex_write) });
const CvRaw = query.table("cv_contacts").fields(.{ .id = col.bigint().pk(), .phone = col.text() });

fn convert_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists cv_contacts; create table cv_contacts(id bigint primary key, name varchar(40) not null, phone varchar(80) not null)"
    );
    const db = D.session(query.NoSchema, a, &conn, .{});
    _ = try db.insert(CvContact)
        .values(&.{ .{ .id = 1, .name = "a", .phone = "138-0000" }, .{ .id = 2, .name = "b", .phone = "139-1111" } })
        .execute();
    try #expect((try db.find_or_error(CvRaw, 1)).phone == "3133382D30303030");
    try #expect((try db.find_or_error(CvContact, 1)).phone == "138-0000");
    // 条件、排序、select、列表请求用的都是转换以后的
    const hit = try db.from(CvContact)
        .where(|c| => c.phone.starts_with("139"))
        .select(|c| => .{ .name = c.name, .phone = c.phone })
        .to_list();
    try #expect(hit.len == 1 and hit[0].name == "b" and hit[0].phone == "139-1111");
    const first = (try db.from(CvContact).order_by_desc(|c| => c.phone).first()).!;
    try #expect(first.id == 2);
    const page = try db.from(CvContact).table(try query.parse_table_request(a, &.{.{ "search.phone", "0000" }}));
    try #expect(page.total == 1 and page.rows[0].phone == "138-0000");
    // 各种写：按条件、表达式、按主键、批量、upsert
    try #expect(try db.from(CvContact).where(|c| => c.phone == "138-0000").set(.{ .phone = "137-2222" }) == 1);
    try #expect(try db.from(CvContact).where(|c| => c.id == 1).select(|c| => .{ .phone = c.name }).update() == 1);
    try #expect((try db.find_or_error(CvContact, 1)).phone == "a" and (try db.find_or_error(CvRaw, 1)).phone == "61");
    const rows = try db.from(CvContact).order_by(|c| => c.id).to_list();
    for *r in rows { r.phone = "电话"; }
    try #expect(try db.update(CvContact).entities(rows).execute() == 2);
    _ = try db.insert(CvContact).value(.{ .id = 2, .name = "b", .phone = "x'y" }).on_conflict(.{}).execute();
    try #expect((try db.find_or_error(CvContact, 1)).phone == "电话"
        and (try db.find_or_error(CvContact, 2)).phone == "x'y");
    try #expect((try db.insert(CvContact).value(.{ .id = 3, .name = "c", .phone = "4" }).return_entity()).phone == "4");
}

test "库里转换的列（sql_convert）：写入套 write，读出、条件、排序、列表请求套 read" for d in dbs {
    switch (d) {
        .sqlite => try convert_case(Sqlite),
        .postgres => try convert_case(Postgres),
        .mysql => try convert_case(Mysql),
    }
}

// 插入时某列写一段 SQL（对照 easy-query 的 GeneratedKeySQLColumnGenerator、insertable 的 columnConfigure）：
// code 的 $1 是给的值；seq 是库里生成的主键，模板里不用给的值
const IsItem = query.table("is_items").fields(.{
    .id = col.bigint().pk().insert_sql(.{ .sql = "$1 + 100" }),
    .code = col.text().length(40).insert_sql(.{ .sql = "upper($1)" }),
    .n = col.int().nullable().insert_sql(.{ .sql = "coalesce($1, 7)" }),
});
const IsSeq = query.table("is_seqs").fields(.{
    .id = col.text().length(20).pk().auto().insert_sql(.{
        .sqlite = "'k' || (2 * 3)", .postgres = "'k' || (2 * 3)", .mysql = "concat('k', 2 * 3)"
    }),
    .name = col.text().length(20),
});

fn insert_sql_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, a, &conn, .{});
    for E in .{ IsItem, IsSeq } {
        try db.drop_table(E);
        try db.create_table(E);
    }
    try #expect(try db.insert(IsItem)
        .values(&.{ .{ .id = 1, .code = "ab", .n = 5 }, .{ .id = 2, .code = "cd" } })
        .execute() == 2);
    const rows = try db.from(IsItem).order_by(|x| => x.id).to_list();
    try #expect(rows.len == 2 and rows[0].id == 101 and rows[0].code == "AB" and rows[0].n == 5);
    try #expect(rows[1].id == 102 and rows[1].code == "CD" and rows[1].n == 7);
    // 改的时候写的就是值
    try #expect(try db.update(IsItem).entity(.{ .id = 101, .code = "xy", .n = null }).execute() == 1);
    const after = try db.find_or_error(IsItem, 101);
    try #expect(after.code == "xy" and after.n == null);
    // 主键由表达式生成：不用给
    _ = try db.insert(IsSeq).value(.{ .name = "one" }).execute();
    try #expect((try db.find_or_error(IsSeq, "k6")).name == "one");
}

test "插入时某列写一段 SQL（insert_sql）：主键、文本、可空的列，库里算出来的主键；改的时候照旧写值" for d in dbs {
    switch (d) {
        .sqlite => try insert_sql_case(Sqlite),
        .postgres => try insert_sql_case(Postgres),
        .mysql => try insert_sql_case(Mysql),
    }
}

const EbGeo = struct { zone: i64 };
const EbAddr = struct { province: []const u8, city: []const u8, @query.Embed geo: EbGeo };
const EbShop = query.table("eb_shops")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .address = col.embed(EbAddr) });

fn embed_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, a, &conn, .{});
    db.drop_table(EbShop) catch {};
    try db.create_table(EbShop);
    _ = try db.insert(EbShop)
        .values(&.{
            .{ .id = 1, .name = "a", .address = .{ .province = "zj", .city = "hz", .geo = .{ .zone = 3 } } },
            .{ .id = 2, .name = "b", .address = .{ .province = "js", .city = "nj", .geo = .{ .zone = 1 } } },
            .{ .id = 3, .name = "c", .address = .{ .province = "gd", .city = "sz", .geo = .{ .zone = 2 } } }
        })
        .execute();
    const page = try db.from(EbShop)
        .table(try query.parse_table_request(a, &.{
            .{ "sort", "-address.city" },
            .{ "filter.address.province", "js" },
            .{ "filter.address.province", "zj" }
        }));
    try #expect(page.total == 2
        and page.rows.len == 2
        and page.rows[0].address.city == "nj"
        and page.rows[1].address.city == "hz"
        and page.rows[1].name == "a");
    // 值对象里的值对象：路径接着往下写
    const zoned = try db.from(EbShop)
        .table(try query.parse_table_request(a, &.{
            .{ "sort", "-address.geo.zone" },
            .{ "filter.address.geo.zone", "2" },
            .{ "filter.address.geo.zone", "3" }
        }));
    try #expect(zoned.total == 2 and zoned.rows[0].name == "a" and zoned.rows[1].address.geo.zone == 2);
    if (db.from(EbShop).table(try query.parse_table_request(a, &.{.{ "sort", "address" }}))) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_column);
}

test "列表请求：按值对象的路径筛、排（address.city、里面的值对象 address.geo.zone）" for d in dbs {
    switch (d) {
        .sqlite => try embed_case(Sqlite),
        .postgres => try embed_case(Postgres),
        .mysql => try embed_case(Mysql),
    }
}

const TkLevel = enum { low, mid, high };
const TkToken = query.table("tk_tokens")
    .fields(.{ .id = col.uuid().pk(), .owner = col.uuid().nullable(), .hits = col.of(u32), .level = col.of(TkLevel) });
const TkApp = query.Schema(.{TkToken}, .{});

// 对应 easy-query-ts 的 suite：stores uuids and enums …（枚举我们存成员名，不建库里的枚举类型）
fn token_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(TkApp, a, &conn, .{});
    db.drop_tables() catch {};
    try db.create_tables(.{});
    const id = try Uuid.parse("0192f3a4-1b2c-7d8e-9f01-23456789abcd");
    const owner = try Uuid.parse("0192F3A4-1B2C-7D8E-9F01-23456789ABCE"); // 大写写的，读回来一样
    _ = try db.insert(TkToken)
        .values(&.{
            .{ .id, .owner, .hits = 4000000000, .level = .high },
            .{ .id = owner, .owner = null, .hits = 0, .level = .low }
        })
        .execute();
    const rows = try db.from(TkToken).order_by_desc(|t| => t.hits).to_list();
    try #expect(rows.len == 2
        and rows[0].id == id
        and rows[0].owner.! == owner
        and rows[0].hits == 4000000000
        and rows[0].level == .high
        and rows[1].owner == null);
    try #expect((try db.find_or_error(TkToken, id)).owner.! == owner);
    try #expect(try db.from(TkToken).where(|t| => t.owner == owner).count() == 1);
    try #expect(try db.from(TkToken).where(|t| => t.level == TkLevel.low).count() == 1);
    const ids = [_]Uuid{ id, owner };
    try #expect(try db.from(TkToken).where(|t| => t.id in ids[0..]).count() == 2);
    const plan = try db.plan_sync(.{});
    try #expect(plan.statements.len == 0 and plan.differences.len == 0);
}

test "UUID 和枚举：写入、按主键读、当条件（== 和 in）、同步没有差异" for d in dbs {
    switch (d) {
        .sqlite => try token_case(Sqlite),
        .postgres => try token_case(Postgres),
        .mysql => try token_case(Mysql),
    }
}

const RtNote = query.table("rt_notes").fields(.{
    .id = col.int().pk(),
    .owner = col.text().length(20),
    .secret = col.text().encrypted("pii").nullable(),
    .size = col.int(),
    .seen = col.int().version()
});
const RtDraft = query.table("rt_drafts")
    .fields(.{ .id = col.int().pk(), .title = col.text().length(20), .gone = col.boolean().soft_delete() });
const RtApp = query.Schema(.{ RtNote, RtDraft }, .{});

fn key_of(b: u8) [32]u8 {
    var k: [32]u8 = undefined;
    for *x in &k { x.* = b; }
    return k;
}

// 对应 Java 版 fork/dialect/ReturningSqlTest：UPDATE / DELETE … RETURNING（PostgreSQL、SQLite）
fn returning_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const keys = [_]query.DataKey{.{ .name = "pii", .key = comptime key_of(7) }};
    const db = D.session(RtApp, arena.allocator(), &conn, .{ .keys = &keys });
    db.drop_tables() catch {};
    try db.create_tables(.{});
    _ = try db.insert(RtNote).values(&.{
        .{ .id = 1, .owner = "amy", .secret = "密", .size = 1, .seen = 1 },
        .{ .id = 2, .owner = "amy", .secret = null, .size = 2, .seen = 1 },
        .{ .id = 3, .owner = "bob", .secret = "x", .size = 3, .seen = 1 }
    }).execute();
    // 给的值、表达式：读回来是改完的样子，加密的列解开，版本列加过一
    const amy = db.from(RtNote).where(|n| => n.owner == "amy");
    const set = try amy.set_returning(.{ .size = 10 });
    try #expect(set.len == 2 and set[0].size == 10 and set[1].size == 10 and set[0].seen == 2);
    for n in set { try #expect(if (n.id == 1) n.secret.! == "密" else n.secret == null); }
    const more = try db.from(RtNote)
        .where(|n| => n.size > 5)
        .select(|n| => .{ .size = n.size + n.id })
        .update_returning();
    try #expect(more.len == 2 and more[0].size + more[1].size == 23);
    try #expect((try db.from(RtNote).where(|n| => n.id == 99).set_returning(.{ .size = 0 })).len == 0);
    // 只动排在前面的一行
    const first = try db.from(RtNote).order_by_desc(|n| => n.id).take(1).delete_returning();
    try #expect(first.len == 1 and first[0].owner == "bob" and first[0].secret.! == "x");
    try #expect(try db.from(RtNote).count() == 2);
    // 软删除：标记以后的样子；行还在
    _ = try db.insert(RtDraft).values(&.{.{ .id = 1, .title = "t", .gone = false }}).execute();
    const gone = try db.from(RtDraft).where(|x| => x.id == 1).delete_returning();
    try #expect(gone.len == 1 and gone[0].gone and try db.from(RtDraft).count() == 0);
}

test "按条件改、删，把那些行读回来（RETURNING）：给的值、表达式、只动前几行、软删除、加密的列" for d in dbs {
    switch (d) {
        .sqlite => try returning_case(Sqlite),
        .postgres => try returning_case(Postgres),
        .mysql => {}, // 没有 RETURNING：写了是编译错误
    }
}
