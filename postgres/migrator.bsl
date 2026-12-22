//*
PostgreSQL 的迁移 Backend（query.migrate 的 Backend 接口）：历史表 schema_history；每个迁移文件一个事务（PG 的 DDL 能回滚）；
库级锁用 pg_advisory_lock（同一个库里多个实例同时迁移，后来的等着）。
    var m = postgres.Migrator{ .a = a, .conn = &conn };
    const report = try migrate.up(postgres.Migrator, a, &m, files, .{});
*//

import sql;
import std.core.mem;
import std.core.fmt;
import postgres;
import migrate.{Migration, Applied};

const lock_key = "7312090611"; // advisory lock 的键：固定的数（basalt-query 的迁移）

pub const Migrator = struct {
    a: mem.Allocator,
    conn: *postgres.Conn,
    history: []const u8 = "schema_history", // 历史表名（同一个库里几套迁移互不干扰）

    fn exec(self: *Migrator, text: []const u8) !void {
        var r = try self.conn.query(text);
        r.deinit();
    }

    pub fn ensure_history(self: *Migrator) !void {
        try self.exec(fmt.alloc_print(
            self.a,
            $"create table if not exists {self.history}(kind text not null, version bigint not null, description text not null, checksum text not null, applied_at timestamptz not null default now(), duration_ms bigint not null, success boolean not null)"
        ));
    }

    pub fn applied(self: *Migrator, a: mem.Allocator) ![]Applied {
        const Row = struct {
            kind: []const u8,
            version: i64,
            description: []const u8,
            checksum: []const u8,
            success: bool
        };
        const rows = try sql.all(
            a,
            self.conn,
            fmt.alloc_print(
                a,
                $"select kind, version, description, checksum, success from {self.history} order by applied_at, version"
            ),
            &.{},
            Row
        );
        const out = mem.alloc(a, Applied, rows.len);
        for r, i in rows, [0..) {
            out[i] = .{
                .kind = if (r.kind == "R") .repeatable else .versioned,
                .version = r.version as u64,
                .description = r.description,
                .checksum = undefined,
                .success = r.success
            };
            for ch, j in r.checksum, [0..) {
                if (j < 64) out[i].checksum[j] = ch;
            }
        }
        return out;
    }

    pub fn lock(self: *Migrator) !void {
        try self.exec("select pg_advisory_lock(" ++ lock_key ++ ")");
    }

    pub fn unlock(self: *Migrator) void {
        self.exec("select pg_advisory_unlock(" ++ lock_key ++ ")") catch {};
    }

    pub fn apply(self: *Migrator, m: Migration) !void {
        try self.exec("begin");
        self.exec(m.sql) catch |e| {
            self.exec("rollback") catch {};
            return e;
        };
        var r = self.conn.query_args(
            fmt.alloc_print(
                self.a,
                $"insert into {self.history}(kind, version, description, checksum, duration_ms, success) values ($1, $2, $3, $4, 0, true)"
            ),
            .{ if (m.kind == .repeatable) "R" else "V", m.version as i64, m.description, m.checksum[0..] }
        ) catch |e| {
            self.exec("rollback") catch {};
            return e;
        };
        r.deinit();
        try self.exec("commit");
    }
};
