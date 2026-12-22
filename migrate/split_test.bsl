import std.core.testing;
import std.core.mem;

test "按 ; 拆；去首尾空白；末尾没有 ; 也算一条" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const r = split_statements(a, "create table a(id int);\n\n insert into a values (1) ;\nselect 1");
    try #expect(r.len == 3
        and r[0] == "create table a(id int)"
        and r[1] == "insert into a values (1)"
        and r[2] == "select 1");
}

test "字符串、反引号、注释里的 ; 不拆" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const r = split_statements(
        a,
        "insert into t values ('a;b', 'it''s;');\n-- 注释里的 ; 不算\ninsert into `x;y` values (1); /* a; b */ select 2;"
    );
    try #expect(r.len == 3);
    try #expect(r[0] == "insert into t values ('a;b', 'it''s;')");
    try #expect(r[2] == "/* a; b */ select 2");
}

test "只有注释和空白的片段不要" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    try #expect(split_statements(a, "  ;\n-- 只有注释\n; /* x */ ;").len == 0);
}
