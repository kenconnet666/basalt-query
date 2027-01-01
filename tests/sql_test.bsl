//*
SQL 的写法：各方言的文本逐条对照（不连库），再在三个库上真的跑一遍。
对应 easy-query-ts 的 mysql / pg 的 sql.test.ts、group-ordinal.test.ts、sqlite.sql.test.ts。期望值照它的语义，写法按我们的（列的别名、排序写 ASC、LIKE 写 ESCAPE）。
*//
import std.core.testing;
import std.core.mem;
import std.core.time.{DateTime};
import query;
import query.{col};
import query.text;
import query.mysql.{mysql_dialect};
import query.postgres.{postgres_dialect};
import query.sqlite.{sqlite_dialect};

const SqUser = query.table("t_user")
    .fields(.{
        .id = col.bigint().pk(),
        .name = col.text(),
        .age = col.int().nullable(),
        .company_id = col.bigint().nullable(),
        .created_at = col.datetime()
    });
const SqCompany = query.table("t_company").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const SqPost = query.table("t_post")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text() });
const SqApp = query.Schema(.{ SqCompany, SqUser, SqPost }, .{ .SqUser = .{ .company = query.one(
    SqCompany,
    .{ .from = .company_id }
) } });

// 一条查询在方言 d 下的文本和参数
fn sql_of(a: mem.Allocator, d: query.Dialect, q: $Q) !query.Rendered {
    return query.select(a, d, try q.plan(a));
}

test "MySQL 的文本：反引号、LIKE 的转义、只有 OFFSET 时补 LIMIT、行锁、提示、COLLATE；没有的报不支持" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const users = query.SourceIn(SqApp, SqUser){};
    const posts = query.Source(SqPost){};
    const s = try sql_of(
        a,
        mysql_dialect,
        users.where(|u| => u.name.starts_with("a_") and u.company.name == "acme").select(|u| => .{ .id = u.id })
    );
    try #expect(s.sql == "SELECT t0.`id` AS `c0` FROM `t_user` t0 LEFT JOIN `t_company` t1 ON t0.`company_id` = t1.`id` WHERE t0.`name` LIKE ? ESCAPE '\\\\' AND t1.`name` = ?");
    try #expect(s.params[0].text == "a\\_%" and s.params[1].text == "acme");
    try #expect((try sql_of(
        a,
        mysql_dialect,
        users.select(|u| => u.id).skip(5)
    )).sql.ends_with(" LIMIT 18446744073709551615 OFFSET 5"));
    try #expect((try sql_of(
        a,
        mysql_dialect,
        users.where(|u| => u.id == 1).select(|u| => u.id).for_update()
    )).sql.ends_with(" FOR UPDATE"));
    const hinted = try sql_of(
        a,
        mysql_dialect,
        posts.where(|p| => text.matches(p.title, "^o") and text.collate(p.title, "utf8mb4_bin") == "x")
            .select(|p| => p.id)
            .for_share()
            .optimizer_hint("MAX_EXECUTION_TIME(1000)")
    );
    try #expect(hinted.sql.starts_with("SELECT /*+ MAX_EXECUTION_TIME(1000) */ t0.`id` AS `c0` FROM `t_post` t0 WHERE ")
        and hinted.sql.ends_with("(t0.`title` COLLATE utf8mb4_bin) = ? FOR SHARE"));
    if (sql_of(a, mysql_dialect, posts.select(|p| => p.id).distinct_on(&.{"user_id"}))) |_| try #expect(false)
    else |e| try #expect(e == error.unsupported);
    if (sql_of(a, mysql_dialect, posts.select(|p| => p.id).for_no_key_update())) |_| try #expect(false)
    else |e| try #expect(e == error.unsupported);
}

test "PostgreSQL 的文本：占位符编号、DISTINCT ON 的键排在 ORDER BY 最前面、COLLATE、各种锁" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const users = query.Source(SqUser){};
    const posts = query.Source(SqPost){};
    const ages = [_]i32{ 1, 2 };
    const s = try sql_of(
        a,
        postgres_dialect,
        users.where(|u| => u.name == "a" and u.age in ages[0..]).select(|u| => .{ .id = u.id })
    );
    try #expect(s.sql == "SELECT t0.\"id\" AS \"c0\" FROM \"t_user\" t0 WHERE t0.\"name\" = $1 AND t0.\"age\" IN ($2, $3)"
        and s.params.len == 3);
    const d = try sql_of(
        a,
        postgres_dialect,
        posts.order_by_desc(|p| => p.id).select(|p| => text.collate(p.title, "C")).distinct_on(&.{"user_id"})
    );
    try #expect(d.sql == "SELECT DISTINCT ON (t0.\"user_id\") (t0.\"title\" COLLATE \"C\") AS \"c0\" FROM \"t_post\" t0 ORDER BY t0.\"user_id\" ASC, t0.\"id\" DESC");
    try #expect((try sql_of(a, postgres_dialect, posts.select(|p| => p.id).for_share())).sql.ends_with(" FOR SHARE"));
    try #expect((try sql_of(
        a,
        postgres_dialect,
        posts.select(|p| => p.id).for_no_key_update()
    )).sql.ends_with(" FOR NO KEY UPDATE"));
    try #expect((try sql_of(
        a,
        postgres_dialect,
        posts.select(|p| => p.id).for_key_share()
    )).sql.ends_with(" FOR KEY SHARE"));
    try #expect((try sql_of(
        a,
        postgres_dialect,
        posts.select(|p| => p.id).optimizer_hint("SeqScan(t0)")
    )).sql.starts_with("SELECT /*+ SeqScan(t0) */ "));
}

test "SQLite 的文本：参数按列的类型写、原生 SQL 展开切片和标识符" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const from = DateTime{ .year = 2026, .month = 1, .day = 1, .hour = 0, .minute = 0, .second = 0 };
    const s = try sql_of(
        a,
        sqlite_dialect,
        query.Source(SqUser){}.where(|u| => u.created_at >= from).select(|u| => u.id)
    );
    try #expect(s.params.len == 1 and s.params[0].datetime.to_unix() == from.to_unix());
    const names = [_][]const u8{ "a", "b" };
    const none: ?i64 = null;
    const raw = try query.raw(a, sqlite_dialect, "SELECT ? FROM ? WHERE name IN (?) AND age > ?", .{
        1 as i64,
        query.Ident{ .name = "t_user" },
        names[0..],
        none
    });
    try #expect(raw.sql == "SELECT ? FROM \"t_user\" WHERE name IN (?, ?) AND age > ?"
        and raw.params.len == 4
        and raw.params[3] == .null_);
}

test "时刻：MySQL 的分组键里写成字面量，换成 UTC；取秒不进位、秒差只看整秒" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const cut = try DateTime.parse("2026-01-01T08:00:00.25+08:00");
    const late = query.Source(SqUser){}.group_by(|u| => u.created_at > cut).select(|g| => g.count());
    try #expect((try sql_of(a, mysql_dialect, late)).sql.contains("> '2026-01-01 00:00:00.250000'"));
    const second = query.Source(SqUser){}.select(|u| => u.created_at.second);
    try #expect((try sql_of(a, postgres_dialect, second)).sql.contains("floor(EXTRACT(SECOND FROM"));
    const since = query.Source(SqUser){}.select(|u| => cut.seconds_until(u.created_at));
    try #expect((try sql_of(a, mysql_dialect, since)).sql.contains("TO_SECONDS("));
}

const SqDoc = query.table("t_gdoc").indexes(&.{
    .{ .name = "t_gdoc_attrs_gin", .columns = &.{"attrs"}, .using = "gin" },
    .{ .name = "t_gdoc_live", .columns = &.{"qty"}, .where = "qty > 0" },
}).fields(.{
    .id = col.bigint().pk(),
    .attrs = col.json([]const []const u8),
    .qty = col.int(),
    .total = col.int().generated("qty * 2"),
    .code = col.text().db_type("VARCHAR(20)")
});
const SqTag = query.table("t_gtags")
    .indexes(&.{.{ .name = "t_gtags_sku", .columns = &.{"sku"}, .using = "hash" }})
    .fields(.{ .id = col.bigint().pk(), .sku = col.text().length(20) });

test "建表的文本：索引的种类（PG 在列前、MySQL 在列后、SQLite 没有）、部分索引、生成列、照写的类型" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const pg = try query.create_table_stmts(SqDoc, a, postgres_dialect);
    try #expect(pg[0].sql.contains("GENERATED ALWAYS AS (qty * 2) STORED")
        and pg[0].sql.contains("\"code\" VARCHAR(20) NOT NULL"));
    try #expect(pg[1].sql == "CREATE INDEX \"t_gdoc_attrs_gin\" ON \"t_gdoc\" USING gin (\"attrs\")"
        and pg[2].sql.ends_with(" WHERE qty > 0"));
    if (query.create_table_stmts(SqDoc, a, mysql_dialect)) |_| try #expect(false)
    else |e| try #expect(e == error.index_kind_unsupported);
    if (query.create_table_stmts(SqTag, a, sqlite_dialect)) |_| try #expect(false)
    else |e| try #expect(e == error.index_kind_unsupported);
    try #expect((try query.create_table_stmts(SqTag, a, mysql_dialect))[1].sql
        == "CREATE INDEX `t_gtags_sku` ON `t_gtags` (`sku`) USING hash");
}

const SqTagged = query.table("t_tagged")
    .fields(.{ .id = col.bigint().pk(), .tags = col.array([]const u8), .scores = col.array(?i32).nullable() });

test "数组列的文本：元素的类型加 []；别的库建表报不支持" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const pg = try query.create_table_stmts(SqTagged, a, postgres_dialect);
    try #expect(pg[0].sql.contains("\"tags\" TEXT[] NOT NULL") and pg[0].sql.contains("\"scores\" INTEGER[]"));
    if (query.create_table_stmts(SqTagged, a, sqlite_dialect)) |_| try #expect(false)
    else |e| try #expect(e == error.array_columns_unsupported);
    if (query.create_table_stmts(SqTagged, a, mysql_dialect)) |_| try #expect(false)
    else |e| try #expect(e == error.array_columns_unsupported);
}

test "多行插入按一条语句的字节数拆（max_allowed_packet）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const long = "x".repeat(a, 800);
    var rows: [10]SqPost = undefined;
    for *r, i in &rows, [0..) { r.* = .{ .id = i as i64, .user_id = 1, .title = long }; }
    const small = try query.insert_stmts(SqPost, a, mysql_dialect, rows[0..], .{ .max_packet = 3000 });
    try #expect(small.len == 5); // 预算 2250 字节、每行约 880：两行一条
    var n: usize = 0;
    for s in small { n += s.params.len; }
    try #expect(n == 30 and (try query.insert_stmts(SqPost, a, mysql_dialect, rows[0..])).len == 1);
}

fn forms_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, arena.allocator(), &conn, .{ .max_packet = 200 });
    try D.setup(
        &conn,
        "drop table if exists sq_posts; create table sq_posts(id bigint primary key, user_id bigint not null, title varchar(40) not null)"
    );
    _ = try db.insert(SqLive)
        .values(&.{
            .{ .id = 1, .user_id = 1, .title = "b" },
            .{ .id = 2, .user_id = 1, .title = "B" },
            .{ .id = 3, .user_id = 2, .title = "a" }
        })
        .execute();
    try #expect(try db.from(SqLive).count() == 3); // 拆成几条也都插进去
    // 规则的名字是字面量，各家不同
    if (comptime D.kind == .sqlite)
        try #expect((try db.from(SqLive)
            .where(|p| => text.collate(p.title, "NOCASE") == "b")
            .select(|p| => p.id)
            .to_list()).len == 2);
    if (comptime D.kind == .postgres) {
        const sorted = try db.from(SqLive).order_by(|p| => text.collate(p.title, "C")).select(|p| => p.title).to_list();
        try #expect(sorted[0] == "B" and sorted[1] == "a");
    }
    if (comptime D.kind == .mysql)
        try #expect((try db.from(SqLive)
            .where(|p| => text.collate(p.title, "utf8mb4_bin") == "b")
            .select(|p| => p.id)
            .to_list()).len == 1);
    const latest = db.from(SqLive)
        .order_by_desc(|p| => p.id)
        .select(|p| => .{ .id = p.id, .user = p.user_id })
        .distinct_on(&.{ .user_id });
    if (comptime D.kind == .postgres) {
        const rows = try latest.to_list();
        try #expect(rows.len == 2 and rows[0].id == 2 and rows[1].id == 3 and try latest.count() == 2);
        const pg = try latest.page(1, 1);
        try #expect(pg.total == 2 and pg.rows.len == 1);
        var tx = try db.begin(.{}); // 锁行要在事务里
        defer tx.rollback();
        try #expect((try tx.session.from(SqLive).select(|p| => p.id).for_no_key_update().to_list()).len == 3);
    } else if (latest.to_list()) |_| try #expect(false) else |e| try #expect(e == error.unsupported);
    // 修饰直接写在数据源上、写在子句中间都行
    try #expect((try db.from(SqLive).optimizer_hint("MAX_EXECUTION_TIME(1000)").to_list()).len == 3);
    try #expect((try db.from(SqLive)
        .optimizer_hint("MAX_EXECUTION_TIME(1000)")
        .where(|p| => p.id > 1)
        .select(|p| => p.id)
        .to_list()).len == 2);
}

const SqLive = query.table("sq_posts")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text() });

test "真库上：按包大小拆的插入、COLLATE、DISTINCT ON、锁强度、优化器提示" for d in dbs {
    switch (d) {
        .sqlite => try forms_case(Sqlite),
        .postgres => try forms_case(Postgres),
        .mysql => try forms_case(Mysql),
    }
}

const PbRow = query.table("pb_rows")
    .fields(.{ .id = col.bigint().pk(), .n = col.bigint(), .title = col.text() });

fn group_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, arena.allocator(), &conn, .{});
    try D.setup(
        &conn,
        "drop table if exists pb_rows; create table pb_rows(id bigint primary key, n bigint not null, title text not null)"
    );
    _ = try db.insert(PbRow)
        .values(&.{
            .{ .id = 1, .n = 1, .title = "a" },
            .{ .id = 2, .n = 11, .title = "b" },
            .{ .id = 3, .n = 12, .title = "c" }
        })
        .execute();
    const size: i64 = 10;
    const g = try db.from(PbRow)
        .group_by(|r| => r.n > size)
        .order_by(|g| => g.key)
        .select(|g| => .{ .big = g.key, .n = g.count() })
        .to_list();
    try #expect(g.len == 2 and g[1].n == 2);
    const h = try db.from(PbRow)
        .group_by(|r| => r.n + size)
        .order_by(|g| => g.key)
        .select(|g| => .{ .k = g.key, .n = g.count() })
        .to_list();
    try #expect(h.len == 3 and h[0].k == 11);
    const low: []const u8 = "it's low\\";
    const t = try db.from(PbRow)
        .group_by(|r| => .{ .level = if (r.n > size) "high" else low, .odd = r.n % 2 })
        .where(|g| => g.count() > 0 and g.key.level != "none")
        .order_by(|g| => g.key.level)
        .then_by(|g| => g.key.odd)
        .select(|g| => .{ .level = g.key.level, .n = g.count() })
        .to_list();
    try #expect(t.len == 3 and t[0].level == "high" and t[2].level == low);
}

test "分组键带参数、文字常量：SELECT、HAVING、ORDER BY 里再用同一个键" for d in dbs {
    switch (d) {
        .sqlite => try group_case(Sqlite),
        .postgres => try group_case(Postgres),
        .mysql => try group_case(Mysql)
    }
}

@query.Row
const GivenRow = struct { id: i64, name: ?[]const u8 = null };

test "内存里的一串行（db.values）的文本：三家的 VALUES，PostgreSQL 的参数说清类型，一行没有时列还在" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const rows = query.given_rows(SqApp, a, "ids", &[_]GivenRow{ .{ .id = 7, .name = "x" }, .{ .id = 9 } });
    const q = rows.where(|r| => r.id > 7).select(|r| => r.id);
    const lite = try sql_of(a, sqlite_dialect, q);
    try #expect(lite.sql.contains("WITH \"ids\"(\"id\", \"name\") AS (VALUES (?, ?), (?, ?)) SELECT"));
    try #expect(lite.params.len == 4
        and lite.params[0].int == 7
        and lite.params[1].text == "x"
        and lite.params[3] == .null_);
    try #expect((try sql_of(a, mysql_dialect, q)).sql.contains("AS (VALUES ROW(?, ?), ROW(?, ?)) SELECT"));
    try #expect((try sql_of(a, postgres_dialect, q)).sql.contains(
        "AS (VALUES (CAST($1 AS BIGINT), CAST($2 AS TEXT)), (CAST($3 AS BIGINT), CAST($4 AS TEXT))) SELECT"
    ));
    const empty = query.given_rows(SqApp, a, "ids", &[_]GivenRow{});
    const none = empty.select(|r| => r.id);
    try #expect((try sql_of(a, postgres_dialect, none)).sql.contains(
        "AS (SELECT CAST($1 AS BIGINT), CAST($2 AS TEXT) FROM (SELECT 1 AS one) AS eq_none WHERE 1 = 0) SELECT"
    ));
}
