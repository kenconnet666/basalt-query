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
        .where = bin(a, .and_, contains(a, col_of("t0", "name"), "a_b"), bin(a, .or_, is_null(a, age), bin(a, .lt, age, int(18)))),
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
        .items = &.{.{ .expr = int(1) }},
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
        .joins = &.{.{ .kind = .left, .table = .{ .name = "t_company", .alias = "t1" }, .on = bin(a, .eq, col_of("t1", "id"), col_of("t0", "company_id")) }},
        .where = bin(a, .and_, bin(a, .eq, col_of("t1", "name"), text("acme")), exists(a, exists_sel, false)),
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
    const sel = Select{ .items = &.{.{ .expr = col_of("t0", "id") }}, .from = user("t0"), .where = in_list(a, col_of("t0", "id"), &.{}, false), .auto_alias = true };
    try #expect((try r(a, sel)).sql == "SELECT t0.\"id\" AS \"c0\" FROM \"t_user\" t0 WHERE 1 = 0");
    const sel2 = Select{ .items = &.{.{ .expr = col_of("t0", "id") }}, .from = user("t0"), .where = in_list(a, col_of("t0", "id"), &.{}, true), .auto_alias = true };
    try #expect((try r(a, sel2)).sql == "SELECT t0.\"id\" AS \"c0\" FROM \"t_user\" t0 WHERE 1 = 1");
}

test "引号字符翻倍、函数映射" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{.{ .expr = call(a, .lower, &.{col("we\"ird")}) }},
        .from = .{ .name = "t" },
    };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT lower(\"we\"\"ird\") FROM \"t\"");
}

test "IN 列表的参数" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{ .items = &.{.{ .expr = col("id") }}, .from = .{ .name = "t" }, .where = in_list(a, col("id"), &.{ int(1), int(2), int(3) }, false) };
    const x = try r(a, sel);
    try #expect(x.sql == "SELECT \"id\" FROM \"t\" WHERE \"id\" IN (?, ?, ?)");
    try #expect(x.params.len == 3 and x.params[2].int == 3);
}
