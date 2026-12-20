// postgres 方言：引号、占位符、OFFSET、函数名（只看渲染出的 SQL，不连数据库）
import std.core.testing;
import std.core.mem;
import query;
import query.{Select, col, int, text, bin};
import .dialect.{postgres_dialect};

test "postgres：引号和占位符" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const sel = Select{
        .items = &.{ .{ .expr = col("name") } },
        .from = .{ .name = "users", .alias = "" },
        .where = bin(a, .and_, bin(a, .gt, col("age"), int(18)), bin(a, .ne, col("name"), text("dee"))),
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
