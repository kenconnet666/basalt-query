// Plan → SQL（ANSI 方言）：写法和期望值照 easy-query-ts 的 sqlite.sql.test.ts 移植（docs/tests.md），区别只在方言的细节
import std.core.testing;
import std.core.mem;

fn user(alias: []const u8) TableRef {
    return .{ .name = "t_user", .alias = alias };
}

fn r(a: mem.Allocator, sel: Select) !Rendered {
    return select(a, ansi, sel);
}

// 对应 easy-query-ts: renders conditions, skipping falsy entries（条件、排序、分页；LIKE 的转义、IS NULL / OR 的括号）
test "条件、排序、分页" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const age = col_of("t0", "age");
    const sel = Select{
        .items = &.{ .{ .expr = col_of("t0", "id") }, .{ .expr = col_of("t0", "name") }, .{ .expr = age } },
        .from = user("t0"),
        .where = bin(
            a, .and_, contains(a, col_of("t0", "name"), "a_b"),
            bin(a, .or_, is_null(a, age), bin(a, .lt, age, int_lit(18)))
        ),
        .order = &.{ .{ .expr = col_of("t0", "created_at"), .desc = true }, .{ .expr = col_of("t0", "id") } },
        .limit = 10,
        .offset = 20,
        .auto_alias = true,
    };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT t0.\"id\" AS \"c0\", t0.\"name\" AS \"c1\", t0.\"age\" AS \"c2\" FROM \"t_user\" t0 WHERE t0.\"name\" LIKE ? ESCAPE '\\' AND (t0.\"age\" IS NULL OR t0.\"age\" < ?) ORDER BY t0.\"created_at\" DESC, t0.\"id\" ASC LIMIT 10 OFFSET 20");
    try #expect(x.params.len == 2 and x.params[0].text == "%a\\_b%" and x.params[1].int == 18);
}

// 对应 easy-query-ts: joins a many-to-one navigation once and renders many-navigations as correlated subqueries
test "导航：LEFT JOIN 和相关子查询（EXISTS、COUNT）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const posts_of_user = bin(a, .eq, col_of("t2", "user_id"), col_of("t0", "id"));
    const exists_sel = Select{
        .items = &.{.{ .expr = int_lit(1) }},
        .from = .{ .name = "t_post", .alias = "t2" },
        .where = bin(a, .and_, posts_of_user, starts_with(a, col_of("t2", "title"), "orm")),
    };
    const count_sel = Select{
        .items = &.{.{ .expr = .count_star }},
        .from = .{ .name = "t_post", .alias = "t3" },
        .where = bin(a, .eq, col_of("t3", "user_id"), col_of("t0", "id")),
    };
    const sel = Select{
        .items = &.{
            .{ .expr = col_of("t0", "id") },
            .{ .expr = col_of("t1", "name") },
            .{ .expr = subquery(a, count_sel) },
        },
        .from = user("t0"),
        .joins = &.{.{
            .kind = .left,
            .table = .{ .name = "t_company", .alias = "t1" },
            .on = bin(a, .eq, col_of("t1", "id"), col_of("t0", "company_id"))
        }},
        .where = bin(a, .and_, bin(a, .eq, col_of("t1", "name"), text_lit("acme")), exists(a, exists_sel, false)),
        .auto_alias = true,
    };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT t0.\"id\" AS \"c0\", t1.\"name\" AS \"c1\", (SELECT COUNT(*) AS \"v\" FROM \"t_post\" t3 WHERE t3.\"user_id\" = t0.\"id\") AS \"c2\" FROM \"t_user\" t0 LEFT JOIN \"t_company\" t1 ON t1.\"id\" = t0.\"company_id\" WHERE t1.\"name\" = ? AND EXISTS (SELECT 1 FROM \"t_post\" t2 WHERE t2.\"user_id\" = t0.\"id\" AND t2.\"title\" LIKE ? ESCAPE '\\')");
    try #expect(x.params.len == 2 and x.params[0].text == "acme" and x.params[1].text == "orm%");
}

// 对应 easy-query-ts: treats empty in-lists as constant conditions
test "空的 IN 是常量条件" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{.{ .expr = col_of("t0", "id") }},
        .from = user("t0"),
        .where = in_list(a, col_of("t0", "id"), &.{}, false),
        .auto_alias = true
    };
    try #expect((try r(a, sel)).sql == "SELECT t0.\"id\" AS \"c0\" FROM \"t_user\" t0 WHERE 1 = 0");
    const sel2 = Select{
        .items = &.{.{ .expr = col_of("t0", "id") }},
        .from = user("t0"),
        .where = in_list(a, col_of("t0", "id"), &.{}, true),
        .auto_alias = true
    };
    try #expect((try r(a, sel2)).sql == "SELECT t0.\"id\" AS \"c0\" FROM \"t_user\" t0 WHERE 1 = 1");
}

test "引号字符翻倍、函数映射" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{.{ .expr = call(a, .lower, &.{col_ref("we\"ird")}) }},
        .from = .{ .name = "t" },
    };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT lower(\"we\"\"ird\") FROM \"t\"");
}

test "IN 列表的参数" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{.{ .expr = col_ref("id") }},
        .from = .{ .name = "t" },
        .where = in_list(a, col_ref("id"), &.{ int_lit(1), int_lit(2), int_lit(3) }, false)
    };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT \"id\" FROM \"t\" WHERE \"id\" IN (?, ?, ?)");
    try #expect(x.params.len == 3 and x.params[2].int == 3);
}

// 对应 easy-query-ts: renders updates with expressions
test "UPDATE 带表达式" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const u = Update{
        .table = user("t0"),
        .sets = &.{
            .{ .column = "age", .value = bin(a, .add, col_of("t0", "age"), int_lit(1)) },
            .{ .column = "name", .value = text_lit("x") }
        },
        .where = bin(a, .eq, col_of("t0", "name"), text_lit("alice")),
    };
    const x = try update(a, ansi, u);
    try #expect(x.sql == "UPDATE \"t_user\" AS t0 SET \"age\" = t0.\"age\" + ?, \"name\" = ? WHERE t0.\"name\" = ?");
}

// 对应 easy-query-ts: inserts rows grouped by the columns they set（分组是语言侧的事：每组一条 Insert）
test "INSERT 多行" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const ins = Insert{
        .table = "t_user",
        .columns = &.{ "name", "created_at" },
        .rows = &.{ &.{ text_lit("a"), int_lit(0) }, &.{ text_lit("c"), int_lit(0) } }
    };
    const xs = try insert(a, ansi, ins);
    try #expect(xs.len == 1 and xs[0].sql == "INSERT INTO \"t_user\" (\"name\", \"created_at\") VALUES (?, ?), (?, ?)");
}

// VALUES 里不认 DEFAULT 的方言（SQLite）按“写了哪些列”拆，先后不变；全用默认值的是 DEFAULT VALUES；别的方言一条、写 DEFAULT
test "INSERT 用库里的默认值" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const ins = Insert{
        .table = "t",
        .columns = &.{ "x", "y" },
        .rows = &.{ &.{ int_lit(1), .db_default }, &.{ .db_default, .db_default }, &.{ int_lit(2), int_lit(3) } }
    };
    const one = try insert(a, ansi, ins);
    try #expect(one.len == 1
        and one[0].sql == "INSERT INTO \"t\" (\"x\", \"y\") VALUES (?, DEFAULT), (DEFAULT, DEFAULT), (?, ?)");
    var d = ansi;
    d.default_in_values = false;
    const xs = try insert(a, d, ins);
    try #expect(xs.len == 3
        and xs[0].sql == "INSERT INTO \"t\" (\"x\") VALUES (?)"
        and xs[1].sql == "INSERT INTO \"t\" DEFAULT VALUES"
        and xs[2].params.len == 2);
}

// 对应 easy-query-ts: splits big inserts into statements that stay below the bind-parameter limit（每行 2 个参数、上限 32766：40000 行是 3 条）
test "大 INSERT 按参数上限拆" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const rows = mem.alloc(a, []const Expr, 40000);
    const one = [_]Expr{ text_lit("u"), int_lit(0) };
    for *row in rows { row.* = &one; }
    const xs = try insert(a, ansi, .{ .table = "t_user", .columns = &.{ "name", "created_at" }, .rows = rows });
    try #expect(xs.len == 3);
    try #expect(xs[0].params.len == 32766 and xs[1].params.len == 32766 and xs[2].params.len == 14468);
}

// 对应 easy-query-ts: reports an over-long in-list before it reaches the database
test "太长的 IN 在发出去之前报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const items = mem.alloc(a, Expr, 40000);
    for *x in items {
        x.* = int_lit(1);
    }
    const sel = Select{
        .items = &.{.{ .expr = col_ref("id") }},
        .from = .{ .name = "t" },
        .where = in_list(a, col_ref("id"), items, false)
    };
    _ = select(a, ansi, sel) catch |e| {
        try #expect(e == error.too_many_params);
        return;
    };
    try #expect(false);
}

// 对应 easy-query-ts: renders explicit joins in call order with their ON conditions
test "显式 join 按调用的先后" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{
            .{ .expr = col_of("t0", "name") },
            .{ .expr = col_of("t1", "title") },
            .{ .expr = col_of("t2", "body") }
        },
        .from = user("t0"),
        .joins = &.{
            .{
                .kind = .inner,
                .table = .{ .name = "t_post", .alias = "t1" },
                .on = bin(a, .eq, col_of("t1", "user_id"), col_of("t0", "id"))
            },
            .{
                .kind = .left,
                .table = .{ .name = "t_comment", .alias = "t2" },
                .on = bin(a, .eq, col_of("t2", "post_id"), col_of("t1", "id"))
            },
        },
        .auto_alias = true,
    };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT t0.\"name\" AS \"c0\", t1.\"title\" AS \"c1\", t2.\"body\" AS \"c2\" FROM \"t_user\" t0 INNER JOIN \"t_post\" t1 ON t1.\"user_id\" = t0.\"id\" LEFT JOIN \"t_comment\" t2 ON t2.\"post_id\" = t1.\"id\"");
}
