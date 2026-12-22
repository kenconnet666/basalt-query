import std.core.testing;
import std.core.mem;
import sqlite;
import migrate;
import .migrator.{Migrator};

test "迁移：按版本跑、重跑不重复、改了历史报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    var m = Migrator{ .a = a, .db = &db };
    const v1 = migrate.load(
        a, "V1__create_users.sql", "create table users(id integer primary key, name text);", "sqlite"
    ).!;
    const v2 = migrate.load(a, "V2__add_age.sql", "alter table users add column age integer;", "sqlite").!;
    const files = [_]migrate.Migration{ v2, v1 };
    const r1 = try migrate.up(Migrator, a, &m, files[0..], .{});
    try #expect(r1.applied == 2 and r1.problem == null);
    try db.exec("insert into users(name, age) values ('ada', 36)");
    const r2 = try migrate.up(Migrator, a, &m, files[0..], .{});
    try #expect(r2.applied == 0 and r2.problem == null);
    // 改了已经跑过的文件
    const changed = migrate.load(
        a, "V1__create_users.sql", "create table users(id integer primary key, name text, x int);", "sqlite"
    ).!;
    const files2 = [_]migrate.Migration{ changed, v2 };
    const r3 = try migrate.up(Migrator, a, &m, files2[0..], .{});
    try #expect(r3.applied == 0 and r3.problem.! == .checksum_mismatch and r3.problem_version == 1);
}

test "迁移：出错的文件整个回滚、没有历史记录" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    var m = Migrator{ .a = a, .db = &db };
    const v1 = migrate.load(a, "V1__ok.sql", "create table t(id integer);", "sqlite").!;
    const bad = migrate.load(a, "V2__bad.sql", "create table u(id integer); insert into nope values (1);", "sqlite").!;
    const files = [_]migrate.Migration{ v1, bad };
    var failed = false;
    _ = migrate.up(Migrator, a, &m, files[0..], .{}) catch {
        failed = true;
        return;
    };
    try #expect(false);
}
