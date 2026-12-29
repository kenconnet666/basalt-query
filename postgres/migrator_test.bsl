import std.core.testing;
import std.core.mem;
import std.io;
import postgres;
import migrate;
import .migrator.{Migrator};

fn open_conn(a: mem.Allocator) ?postgres.Conn {
    return postgres.Conn.connect(a, io.blocking(), io.Address.localhost(55432), .{
        .user = "basalt",
        .password = "basalt",
        .database = "basalt"
    }) catch null;
}

fn reset(c: *postgres.Conn, sql: []const u8) !void {
    var r = try c.query(sql);
    r.deinit();
}

test "迁移：按版本跑、重跑不重复、改了历史报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = open_conn(testing.allocator()) ?? return;
    defer db.close();
    try reset(&db, "drop table if exists sh_a; drop table if exists users");
    var m = Migrator{ .a = a, .conn = &db, .history = "sh_a" };
    const v1 = migrate.load(
        a, "V1__create_users.sql", "create table users(id bigserial primary key, name text);", "sqlite"
    ).!;
    const v2 = migrate.load(a, "V2__add_age.sql", "alter table users add column age integer;", "sqlite").!;
    const files = [_]migrate.Migration{ v2, v1 };
    const r1 = try migrate.up(Migrator, a, &m, files[0..], .{});
    try #expect(r1.applied == 2 and r1.problem == null);
    var ins = try db.query("insert into users(name, age) values ('ada', 36)");
    ins.deinit();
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
    var db = open_conn(testing.allocator()) ?? return;
    defer db.close();
    try reset(&db, "drop table if exists sh_b; drop table if exists t; drop table if exists u");
    var m = Migrator{ .a = a, .conn = &db, .history = "sh_b" };
    const v1 = migrate.load(a, "V1__ok.sql", "create table t(id integer);", "sqlite").!;
    const bad = migrate.load(a, "V2__bad.sql", "create table u(id integer); insert into nope values (1);", "sqlite").!;
    const files = [_]migrate.Migration{ v1, bad };
    if (migrate.up(Migrator, a, &m, files[0..], .{})) |_| try #expect(false) else |_| {}
    // 头一个文件照样在；出错的那个连它前半截建的表都没留下（同名的还能建），历史里也没有它
    const past = try m.applied(a);
    try #expect(past.len == 1 and past[0].version == 1);
    try reset(&db, "create table u(id integer); drop table t");
}
