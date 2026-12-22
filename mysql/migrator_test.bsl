import std.core.testing;
import std.core.mem;
import std.io;
import mysql;
import migrate;
import .migrator.{Migrator};

fn open_conn(a: mem.Allocator) ?mysql.Conn {
    return mysql.Conn.connect(a, io.blocking(), io.Address.localhost(53306), .{
        .user = "basalt",
        .password = "basalt",
        .database = "basalt"
    }) catch null;
}

fn reset(a: mem.Allocator, c: *mysql.Conn, sql: []const u8) !void {
    for stmt in migrate.split_statements(a, sql) {
        var r = try c.query(stmt);
        r.deinit();
    }
}

test "迁移：按版本跑、重跑不重复、改了历史报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = open_conn(testing.allocator()) ?? return;
    defer db.close();
    try reset(a, &db, "drop table if exists sh_my_a; drop table if exists users");
    var m = Migrator{ .a = a, .conn = &db, .history = "sh_my_a" };
    const v1 = migrate.load(
        a, "V1__create_users.sql", "create table users(id bigint primary key auto_increment, name text);", "mysql"
    ).!;
    const v2 = migrate.load(a, "V2__add_age.sql", "alter table users add column age integer;", "mysql").!;
    const files = [_]migrate.Migration{ v2, v1 };
    const r1 = try migrate.up(Migrator, a, &m, files[0..], .{});
    try #expect(r1.applied == 2 and r1.problem == null);
    var ins = try db.query("insert into users(name, age) values ('ada', 36)");
    ins.deinit();
    const r2 = try migrate.up(Migrator, a, &m, files[0..], .{});
    try #expect(r2.applied == 0 and r2.problem == null);
    // 改了已经跑过的文件
    const changed = migrate.load(
        a, "V1__create_users.sql", "create table users(id bigint primary key, name text, x int);", "mysql"
    ).!;
    const files2 = [_]migrate.Migration{ changed, v2 };
    const r3 = try migrate.up(Migrator, a, &m, files2[0..], .{});
    try #expect(r3.applied == 0 and r3.problem.! == .checksum_mismatch and r3.problem_version == 1);
}

test "迁移：DDL 不能回滚：出错的文件留下 success = false，下次 plan 报 failed_before" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = open_conn(testing.allocator()) ?? return;
    defer db.close();
    try reset(a, &db, "drop table if exists sh_my_b; drop table if exists t; drop table if exists u");
    var m = Migrator{ .a = a, .conn = &db, .history = "sh_my_b" };
    const v1 = migrate.load(a, "V1__ok.sql", "create table t(id integer);", "mysql").!;
    const bad = migrate.load(a, "V2__bad.sql", "create table u(id integer); insert into nope values (1);", "mysql").!;
    const files = [_]migrate.Migration{ v1, bad };
    _ = migrate.up(Migrator, a, &m, files[0..], .{}) catch {
        const again = try migrate.up(Migrator, a, &m, files[0..], .{});
        try #expect(again.applied == 0 and again.problem.! == .failed_before and again.problem_version == 2);
        return;
    };
    try #expect(false);
}
