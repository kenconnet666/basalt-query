import std.core.testing;
import std.core.mem;
import std.core.fmt;
import std.io;
import std.io.fs;
import std.io.process;

fn put(a: mem.Allocator, dir: []const u8, name: []const u8, sql: []const u8) !void {
    try fs.write_file(io.blocking(), fmt.alloc_print(a, $"{dir}/{name}"), sql);
}

test "读目录：方言覆盖盖掉通用、别的方言和不是迁移的文件跳过" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const dir = fmt.alloc_print(a, $"{try process.temp_dir(a)}/basalt_migrate_dir_test");
    try fs.make_dir_path(dir);
    defer io.blocking().delete_tree(a, dir) catch {};
    try put(a, dir, "V1__create.sql", "create table t(id int);");
    try put(a, dir, "V2__idx.sql", "generic");
    try put(a, dir, "V2__idx.postgres.sql", "pg only");
    try put(a, dir, "V2__idx.mysql.sql", "mysql only");
    try put(a, dir, "R__views.sql", "create view v as select 1");
    try put(a, dir, "README.md", "not a migration");
    const files = try load_dir(a, dir, "postgres");
    try #expect(files.len == 3);
    var v2: ?Migration = null;
    for f in files {
        if (f.kind == .versioned and f.version == 2) v2 = f;
    }
    try #expect(v2.!.sql == "pg only");
    const sqlite = try load_dir(a, dir, "sqlite");
    var g: ?Migration = null;
    for f in sqlite {
        if (f.kind == .versioned and f.version == 2) g = f;
    }
    try #expect(g.!.sql == "generic");
}

test "同一个版本两份通用的：duplicate_version" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const dir = fmt.alloc_print(a, $"{try process.temp_dir(a)}/basalt_migrate_dup_test");
    try fs.make_dir_path(dir);
    defer io.blocking().delete_tree(a, dir) catch {};
    try put(a, dir, "V1__a.sql", "a");
    try put(a, dir, "V1__b.sql", "b");
    _ = load_dir(a, dir, "sqlite") catch return;
    try #expect(false);
}
