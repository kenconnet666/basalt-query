// postgres 方言：引号、占位符、OFFSET、函数名（只看渲染出的 SQL，不连数据库）
import std.core.testing;
import std.core.mem;
import std.core.time;
import query;
import query.{Select, col_ref, int_lit, text_lit, bin};
import .dialect.{postgres_dialect};

test "postgres：引号和占位符" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{.{ .expr = col_ref("name") }},
        .from = .{ .name = "users", .alias = "" },
        .where = bin(a, .and_, bin(a, .gt, col_ref("age"), int_lit(18)), bin(a, .ne, col_ref("name"), text_lit("dee"))),
        .limit = 5,
        .offset = 10,
    };
    const x = try query.select(a, postgres_dialect, sel);
    try #expect(x.sql == "SELECT \"name\" FROM \"users\" WHERE \"age\" > $1 AND \"name\" <> $2 LIMIT 5 OFFSET 10");
    try #expect(x.params.len == 2);
}

test "postgres：函数映射" {
    try #expect(postgres_dialect.func_name(.length).! == "char_length");
    try #expect(postgres_dialect.func_name(.coalesce).! == "coalesce");
}

test "postgres：日期函数的参数写明类型（不带类型的 $1 + 7 会当整数认）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const day = query.Expr{ .value = .{ .date = time.Date.of(2026, 1, 1) } };
    const x = try query.select(a, postgres_dialect, Select{
        .items = &.{
            .{ .expr = query.call(a, .add_days, &.{ day, col_ref("n") }) },
            .{ .expr = query.call(a, .to_days, &.{day}) },
        },
        .from = .{ .name = "t", .alias = "" },
        .where = bin(a, .eq, col_ref("day"), day),
    });
    try #expect(x.sql.contains("(CAST($1 AS DATE) + CAST(\"n\" AS INTEGER))"));
    try #expect(x.sql.contains("(CAST($2 AS DATE) - DATE '1970-01-01')") and x.sql.ends_with("\"day\" = $3"));
}
