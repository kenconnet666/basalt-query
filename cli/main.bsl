//*
basalt-migrate：迁移的命令行。
    basalt-migrate up     --db <网址> [--dir migrations] [--out-of-order]
    basalt-migrate status --db <网址> [--dir migrations]
网址：sqlite:文件路径（sqlite::memory:）、postgres://用户:密码@主机:端口/库、mysql://用户:密码@主机:端口/库；主机写 IP 或 localhost。
退出码：0 成功（up 打印跑了几个；status 打印还有几个没跑）、1 迁移有问题（校验和对不上等）、2 用法不对、3 连不上 / 执行出错。
*//

import std.core.mem;
import std.core.fmt;
import std.core.c;
import std.io;
import std.io.process;
import sqlite;
import postgres;
import mysql;
import migrate;
import query.sqlite as query_sqlite;
import query.postgres as query_postgres;
import query.mysql as query_mysql;

const Url = struct {
    scheme: []const u8,
    user: []const u8 = "",
    password: []const u8 = "",
    host: []const u8 = "127.0.0.1",
    port: u16 = 0,
    path: []const u8 = ""
};

fn parse_url(s: []const u8) ?Url {
    if (starts(s, "sqlite:")) return .{ .scheme = "sqlite", .path = s[7..] };
    var scheme: []const u8 = "";
    var rest: []const u8 = s;
    if (starts(s, "postgres://")) {
        scheme = "postgres";
        rest = s[11..];
    } else if (starts(s, "mysql://")) {
        scheme = "mysql";
        rest = s[8..];
    } else {
        return null;
    }
    var u = Url{ .scheme = scheme, .port = if (scheme == "postgres") 5432 else 3306 };
    const slash = find(rest, '/') ?? return null;
    u.path = rest[slash + 1 ..];
    var auth = rest[0..slash];
    if (find(auth, '@')) |at| {
        const cred = auth[0..at];
        auth = auth[at + 1 ..];
        if (find(cred, ':')) |k| {
            u.user = cred[0..k];
            u.password = cred[k + 1 ..];
        } else {
            u.user = cred;
        }
    }
    if (find(auth, ':')) |k| {
        u.host = auth[0..k];
        var port: u32 = 0;
        for ch in auth[k + 1 ..] {
            if (ch < '0' or ch > '9') return null;
            port = port * 10 + (ch - '0') as u32;
        }
        u.port = port as u16;
    } else if (auth.len != 0) {
        u.host = auth;
    }
    if (u.host == "localhost") u.host = "127.0.0.1";
    return u;
}

fn starts(s: []const u8, p: []const u8) bool {
    return s.len >= p.len and s[0..p.len] == p;
}

fn find(s: []const u8, ch: u8) ?usize {
    for x, i in s, [0..) {
        if (x == ch) return i;
    }
    return null;
}

fn usage() u8 {
    io.println("usage: basalt-migrate <up|status> --db <url> [--dir migrations] [--out-of-order]");
    io.println("  url: sqlite:<path> | postgres://user:pass@host:port/db | mysql://user:pass@host:port/db");
    return 2;
}

fn report(r: migrate.Report, up: bool) u8 {
    if (r.problem) |p| {
        io.println($"migration problem at version {r.problem_version}: {#tag_name(p)}");
        return 1;
    }
    if (up) io.println($"applied {r.applied} migration(s)") else io.println($"{r.applied} migration(s) pending");
    return 0;
}

pub fn main() void {
    const a = mem.c_allocator();
    var args = process.args(a) catch process.exit(3);
    const code = run(a, args.list);
    args.deinit(a);
    if (code != 0) process.exit(code);
}

fn run(a: mem.Allocator, argv: []const []const u8) u8 {
    if (argv.len < 2 or (argv[1] != "up" and argv[1] != "status")) return usage();
    const up = argv[1] == "up";
    var db_url: []const u8 = "";
    var dir: []const u8 = "migrations";
    var opts = migrate.Options{};
    var i: usize = 2;
    while (i < argv.len) {
        const arg = argv[i];
        if (arg == "--db" and i + 1 < argv.len) {
            db_url = argv[i + 1];
            i += 2;
        } else if (arg == "--dir" and i + 1 < argv.len) {
            dir = argv[i + 1];
            i += 2;
        } else if (arg == "--out-of-order") {
            opts.out_of_order = true;
            i += 1;
        } else {
            return usage();
        }
    }
    const u = parse_url(db_url) ?? return usage();
    const files = migrate.load_dir(a, dir, u.scheme) catch |e| {
        io.println($"can't read '{dir}': {#error_name(e)}");
        return 3;
    };
    return run_db(a, u, files, opts, up) catch |e| {
        io.println($"failed: {#error_name(e)}");
        return 3;
    };
}

fn run_db(a: mem.Allocator, u: Url, files: []const migrate.Migration, opts: migrate.Options, up: bool) !u8 {
    if (u.scheme == "sqlite") {
        var db = try sqlite.Db.open(c.dupe_z(a, u.path));
        defer db.close();
        var m = query_sqlite.Migrator{ .a = a, .db = &db };
        return report(
            if (up) try migrate.up(query_sqlite.Migrator, a, &m, files, opts)
                else try migrate.status(query_sqlite.Migrator, a, &m, files, opts),
            up
        );
    }
    const addr = io.Address.parse(fmt.alloc_print(a, $"{u.host}:{u.port}")) ?? return error.bad_address;
    if (u.scheme == "postgres") {
        var conn = try postgres.Conn.connect(a, io.blocking(), addr, .{
            .user = u.user,
            .password = u.password,
            .database = u.path
        });
        defer conn.close();
        var m = query_postgres.Migrator{ .a = a, .conn = &conn };
        return report(
            if (up) try migrate.up(query_postgres.Migrator, a, &m, files, opts)
                else try migrate.status(query_postgres.Migrator, a, &m, files, opts),
            up
        );
    }
    var conn = try mysql.Conn.connect(a, io.blocking(), addr, .{
        .user = u.user,
        .password = u.password,
        .database = u.path
    });
    defer conn.close();
    var m = query_mysql.Migrator{ .a = a, .conn = &conn };
    return report(
        if (up) try migrate.up(query_mysql.Migrator, a, &m, files, opts)
            else try migrate.status(query_mysql.Migrator, a, &m, files, opts),
        up
    );
}
