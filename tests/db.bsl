//*
同一条用例在三个库上各跑一遍：用例写成收 D 的函数，D 是下面三个里的一个（连接、适配器、方言）。连不上的库跳过（容器没起）。

    fn counts(D: type) !void {
        var arena = mem.Arena.init(testing.allocator());
        defer arena.deinit();
        var conn = D.open(testing.allocator()) ?? return;
        defer conn.close();
        const db = D.session(App, arena.allocator(), &conn, .{});
        …
        if (comptime D.kind == .mysql) …          // 哪个库不一样就写在哪一行
    }

    test "数行数" for d in dbs {
        switch (d) { .sqlite => try counts(Sqlite), .postgres => try counts(Postgres), .mysql => try counts(Mysql) }
    }

表用 db.create_tables / create_table 建；要手写 DDL 的用 D.setup：照 PostgreSQL 写，类型的名字按库换。
*//

import std.core.mem;
import std.io;
import sqlite;
import postgres;
import mysql;
import query.sqlite as query_sqlite;
import query.postgres as query_postgres;
import query.mysql as query_mysql;
import query.{Issue};

pub const Kind = enum { sqlite, postgres, mysql };
pub const dbs = [_]Kind{ .sqlite, .postgres, .mysql };

pub const Sqlite = struct {
    pub const Conn = sqlite.Db;
    pub const A = query_sqlite.A;
    pub const kind = Kind.sqlite;
    pub const dialect = query_sqlite.sqlite_dialect;

    pub fn open(_: mem.Allocator) ?Conn {
        return sqlite.Db.open(":memory:") catch null;
    }

    pub fn session(Sch: type, a: mem.Allocator, conn: *Conn, opts: A.SessionOptions) A.SessionOf(Sch) {
        return A.session(Sch, a, conn, opts);
    }

    pub fn verify(a: mem.Allocator, conn: *Conn, E: type) ![]const Issue {
        return query_sqlite.verify(a, conn, E);
    }

    pub fn setup(conn: *Conn, ddl: []const u8) !void {
        return run_all(conn, ddl, &.{
            .{ "bigserial primary key", "integer primary key autoincrement" },
            .{ "jsonb", "text" }
        });
    }
};

pub const Postgres = struct {
    pub const Conn = postgres.Conn;
    pub const A = query_postgres.A;
    pub const kind = Kind.postgres;
    pub const dialect = query_postgres.postgres_dialect;

    pub fn open(a: mem.Allocator) ?Conn {
        return postgres.Conn.connect(a, io.blocking(), io.Address.localhost(55432), .{
            .user = "basalt",
            .password = "basalt",
            .database = "basalt"
        }) catch null;
    }

    pub fn session(Sch: type, a: mem.Allocator, conn: *Conn, opts: A.SessionOptions) A.SessionOf(Sch) {
        return A.session(Sch, a, conn, opts);
    }

    pub fn verify(a: mem.Allocator, conn: *Conn, E: type) ![]const Issue {
        return query_postgres.verify(a, conn, E);
    }

    pub fn setup(conn: *Conn, ddl: []const u8) !void {
        return run_all(conn, ddl, &.{});
    }
};

pub const Mysql = struct {
    pub const Conn = mysql.Conn;
    pub const A = query_mysql.A;
    pub const kind = Kind.mysql;
    pub const dialect = query_mysql.mysql_dialect;

    pub fn open(a: mem.Allocator) ?Conn {
        return mysql.Conn.connect(a, io.blocking(), io.Address.localhost(53306), .{
            .user = "basalt",
            .password = "basalt",
            .database = "basalt"
        }) catch null;
    }

    pub fn session(Sch: type, a: mem.Allocator, conn: *Conn, opts: A.SessionOptions) A.SessionOf(Sch) {
        return A.session(Sch, a, conn, opts);
    }

    pub fn verify(a: mem.Allocator, conn: *Conn, E: type) ![]const Issue {
        return query_mysql.verify(a, conn, E);
    }

    pub fn setup(conn: *Conn, ddl: []const u8) !void {
        return run_all(conn, ddl, &.{
            .{ "bigserial primary key", "bigint primary key auto_increment" },
            .{ "double precision", "double" },
            .{ "jsonb", "json" },
            .{ "uuid primary key", "char(36) primary key" }, .{ "timestamptz", "datetime null" },
        });
    }
};

// 几条语句（; 分开，字符串里不许有 ;）换好类型的名字一条条执行
fn run_all(conn: $C, ddl: []const u8, names: []const [2][]const u8) !void {
    var arena = mem.Arena.init(mem.c_allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var it = ddl.split(";");
    while (it.next()) |one| {
        var text = one.trim();
        if (text.len == 0) continue;
        for n in names { text = text.replace(a, n[0], n[1]); }
        try conn.command(text);
    }
}
