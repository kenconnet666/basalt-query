//*
SQLite 的迁移 Backend（query.migrate 的 Backend 接口）：历史表 schema_history，每个迁移文件一个事务（SQLite 的 DDL 能回滚）。
库级锁：SQLite 同一时刻只有一个写者，begin 就是写锁；lock 只设忙等待 30 秒，unlock 什么都不做。
    var m = sqlite.Migrator{ .a = a, .db = &db };
    const report = try migrate.up(sqlite.Migrator, a, &m, files, .{});
*//

import sql;
import std.core.mem;
import std.core.fmt;
import std.core.c;
import sqlite;
import migrate.{Migration, Applied};

pub const Migrator = struct {
    a: mem.Allocator,
    db: *sqlite.Db,
    history: []const u8 = "schema_history",

    pub fn ensure_history(self: *Migrator) !void {
        try self.db.exec(c.dupe_z(
            self.a,
            fmt.alloc_print(
                self.a,
                $"create table if not exists {self.history}(kind text not null, version integer not null, description text not null, checksum text not null, applied_at text not null, duration_ms integer not null, success integer not null)"
            )
        ));
    }

    pub fn applied(self: *Migrator, a: mem.Allocator) ![]Applied {
        const Row = struct {
            kind: []const u8,
            version: i64,
            description: []const u8,
            checksum: []const u8,
            success: i64
        };
        const rows = try sql.all(
            a,
            self.db,
            fmt.alloc_print(
                a, $"select kind, version, description, checksum, success from {self.history} order by rowid"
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
                .success = r.success != 0
            };
            for ch, j in r.checksum, [0..) {
                if (j < 64) out[i].checksum[j] = ch;
            }
        }
        return out;
    }

    // 写锁就是 begin；别的连接占着写锁时等最多 30 秒，不立刻报 busy
    pub fn lock(self: *Migrator) !void {
        try self.db.exec("pragma busy_timeout = 30000");
    }

    pub fn unlock(self: *Migrator) void {
        _ = self;
    }

    pub fn apply(self: *Migrator, m: Migration) !void {
        try self.db.begin();
        self.db.exec(c.dupe_z(self.a, m.sql)) catch |e| {
            self.db.rollback();
            return e;
        };
        var st = try self.db.prepare(c.dupe_z(
            self.a,
            fmt.alloc_print(
                self.a,
                $"insert into {self.history}(kind, version, description, checksum, applied_at, duration_ms, success) values (?, ?, ?, ?, datetime('now'), 0, 1)"
            )
        ));
        defer st.finalize();
        try st.run(.{ if (m.kind == .repeatable) "R" else "V", m.version as i64, m.description, m.checksum[0..] });
        try self.db.commit();
    }
};
