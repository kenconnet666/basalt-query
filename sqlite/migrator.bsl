//*
SQLite 的迁移 Backend（query.migrate 的 Backend 接口）：历史表 schema_history，每个迁移文件一个事务（SQLite 的 DDL 能回滚）。
库级锁：SQLite 同一时刻只有一个写者，begin 就是写锁，所以 lock / unlock 什么都不做。
    var m = sqlite.Migrator{ .a = a, .db = &db };
    const report = try migrate.up(sqlite.Migrator, a, &m, files, .{});
*//

import std.core.mem;
import std.core.c;
import sqlite;
import query.{Rendered};
import migrate.{Migration, Applied};
import .exec.{all};

pub const Migrator = struct {
    a: mem.Allocator,
    db: *sqlite.Db,

    pub fn ensure_history(self: *Migrator) !void {
        try self.db.exec("create table if not exists schema_history(kind text not null, version integer not null, description text not null, checksum text not null, applied_at text not null, duration_ms integer not null, success integer not null)");
    }

    pub fn applied(self: *Migrator, a: mem.Allocator) ![]Applied {
        const Row = struct { kind: []const u8, version: i64, description: []const u8, checksum: []const u8, success: i64 };
        const rows = try all(a, self.db, Rendered{ .sql = "select kind, version, description, checksum, success from schema_history order by rowid", .params = &.{} }, Row);
        const out = mem.alloc(a, Applied, rows.len);
        for r, i in rows, [0..) {
            out[i] = .{ .kind = if (r.kind == "R") .repeatable else .versioned, .version = r.version as u64, .description = r.description, .checksum = undefined, .success = r.success != 0 };
            for ch, j in r.checksum, [0..) {
                if (j < 64) out[i].checksum[j] = ch;
            }
        }
        return out;
    }

    pub fn lock(self: *Migrator) void {
        _ = self;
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
        var st = try self.db.prepare("insert into schema_history(kind, version, description, checksum, applied_at, duration_ms, success) values (?, ?, ?, ?, datetime('now'), 0, 1)");
        defer st.finalize();
        try st.run(.{ if (m.kind == .repeatable) "R" else "V", m.version as i64, m.description, m.checksum[0..] });
        try self.db.commit();
    }
};
