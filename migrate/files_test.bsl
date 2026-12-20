import std.core.testing;
import std.core.mem;

test "文件名：版本、描述、方言、可重复" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const p = parse_name(a, "V001__create_users.sql").!;
    try #expect(p.kind == .versioned and p.version == 1 and p.description == "create users" and p.dialect == null);
    const q = parse_name(a, "V10__add_index.postgres.sql").!;
    try #expect(q.version == 10 and q.dialect.! == "postgres" and q.description == "add index");
    const r = parse_name(a, "R__views.sql").!;
    try #expect(r.kind == .repeatable and r.version == 0);
    try #expect(parse_name(a, "readme.md") == null);
    try #expect(parse_name(a, "V1_x.sql") == null);
    try #expect(parse_name(a, "Vx__y.sql") == null);
}

test "只挑本方言的覆盖版本" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    try #expect(load(a, "V1__x.mysql.sql", "select 1", "postgres") == null);
    try #expect(load(a, "V1__x.postgres.sql", "select 1", "postgres") != null);
    try #expect(load(a, "V1__x.sql", "select 1", "sqlite") != null);
}

test "校验和：换行不影响、内容变了就变" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const x = checksum_of(a, "create table t(id int);\r\nselect 1;\r\n");
    const y = checksum_of(a, "create table t(id int);\nselect 1;\n");
    const z = checksum_of(a, "create table t(id int);\nselect 2;\n");
    try #expect(x[0..] == y[0..]);
    try #expect(x[0..] != z[0..]);
    // SHA-256("abc")
    const abc = checksum_of(a, "abc");
    try #expect(abc[0..] == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
}
