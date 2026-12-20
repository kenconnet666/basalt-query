// Plan → SQL（ANSI 方言）：引号、占位符、参数、分页
import std.core.testing;
import std.core.mem;

test "select / where / order / limit" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const age = col("age");
    const sel = Select{
        .items = &.{ .{ .expr = col("name") }, .{ .expr = age, .alias = "years" } },
        .from = "users",
        .where = bin(a, .and_, bin(a, .gt, age, int(18)), bin(a, .like, col("name"), text("a%"))),
        .order = &.{ .{ .expr = col("name") }, .{ .expr = age, .desc = true } },
        .limit = 10,
        .offset = 20,
    };
    const r = try select_sql(a, sel);
    try #expect(r.sql == "SELECT \"name\", \"age\" AS \"years\" FROM \"users\" WHERE ((\"age\" > ?) AND (\"name\" LIKE ?)) ORDER BY \"name\", \"age\" DESC LIMIT 10 OFFSET 20");
    try #expect(r.params.len == 2 and r.params[0].int == 18 and r.params[1].text == "a%");
}

test "引号字符翻倍、函数映射" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{.{ .expr = call(a, .lower, &.{col("we\"ird")}) }},
        .from = "t",
    };
    const r = try select_sql(a, sel);
    try #expect(r.sql == "SELECT lower(\"we\"\"ird\") FROM \"t\"");
}

fn select_sql(a: mem.Allocator, sel: Select) !Rendered {
    return select(a, ansi, sel);
}
