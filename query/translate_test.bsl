// 查询表达式树 → Plan → SQL：手写树（编译器那边造的树长这样），对着 easy-query-ts 的写法比 SQL
import std.core.testing;
import std.core.mem;

const Company = struct {
    id: i64,
    name: []const u8,
};

const User = struct {
    @Pk id: i64,
    name: []const u8,
    age: ?i32,
    company_id: ?i64,

    pub const relations = comptime .{
        .company = belongs_to(Company, .{ .from = &.{"company_id"}, .to = &.{"id"} }),
    };
};

fn user_meta() *const Meta { return MetaOf(User).get(); }

test "where + orderby + 分页；参数运行时取" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    // from u in users where u.age >= @p0 and u.name.contains("a") orderby u.name desc select u.id, u.name limit 5
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0 u
        .{ .kind = .field, .a = 0, .s = "age" }, // 1
        .{ .kind = .param, .n = 0 }, // 2
        .{ .kind = .bin, .op = .ge, .a = 1, .b = 2 }, // 3
        .{ .kind = .field, .a = 0, .s = "name" }, // 4
        .{ .kind = .contains, .a = 4, .s = "a" }, // 5
        .{ .kind = .field, .a = 0, .s = "id" }, // 6
    };
    const tree = Tree{
        .nodes = nodes[0..],
        .vars = &.{.{ .name = "u", .meta = user_meta }},
        .wheres = &.{ 3, 5 },
        .orders = &.{.{ .node = 4, .desc = true }},
        .select = &.{ 6, 4 },
        .limit = 5,
    };
    const sel = try translate(a, &tree, &.{.{ .int = 18 }});
    const x = try select(a, ansi, sel);
    try #expect(x.sql == "SELECT t0.\"id\" AS \"c0\", t0.\"name\" AS \"c1\" FROM \"users\" t0 WHERE t0.\"age\" >= ? AND t0.\"name\" LIKE ? ESCAPE '\\' ORDER BY t0.\"name\" DESC LIMIT 5");
    try #expect(x.params.len == 2 and x.params[0].int == 18);
}

test "导航 u.company.name：LEFT JOIN，同一条只连一次" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    // where u.company.name == "x" and u.company.id > 1
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0
        .{ .kind = .field, .a = 0, .s = "company" }, // 1
        .{ .kind = .field, .a = 1, .s = "name" }, // 2
        .{ .kind = .text, .s = "x" }, // 3
        .{ .kind = .bin, .op = .eq, .a = 2, .b = 3 }, // 4
        .{ .kind = .field, .a = 1, .s = "id" }, // 5
        .{ .kind = .int, .n = 1 }, // 6
        .{ .kind = .bin, .op = .gt, .a = 5, .b = 6 }, // 7
        .{ .kind = .field, .a = 0, .s = "id" }, // 8
    };
    const tree = Tree{ .nodes = nodes[0..], .vars = &.{.{ .name = "u", .meta = user_meta }}, .wheres = &.{ 4, 7 }, .select = &.{8} };
    const x = try select(a, ansi, try translate(a, &tree, &.{}));
    try #expect(x.sql == "SELECT t0.\"id\" AS \"c0\" FROM \"users\" t0 LEFT JOIN \"companys\" t1 ON t0.\"company_id\" = t1.\"id\" WHERE t1.\"name\" = ? AND t1.\"id\" > ?");
}

test "不认识的成员是错误" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const nodes = [_]Node{ .{ .kind = .var_, .n = 0 }, .{ .kind = .field, .a = 0, .s = "nope" } };
    const tree = Tree{ .nodes = nodes[0..], .vars = &.{.{ .name = "u", .meta = user_meta }}, .select = &.{1} };
    _ = translate(a, &tree, &.{}) catch return; // 报错才对
    try #expect(false);
}
