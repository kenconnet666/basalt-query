//*
MySQL 的迁移 Backend（query.migrate 的 Backend 接口）：历史表 schema_history；库级锁用 GET_LOCK。
**MySQL 的 DDL 会隐式提交，没法回滚**：一个文件拆成一条条语句顺序跑，中途出错时已经跑完的语句留在库里，历史表里记一行
success = false（plan 看到它就报 failed_before、停下，等人手工收拾后删掉这行再跑）。不假装能回滚。
    var m = mysql.Migrator{ .a = a, .conn = &conn };
    const report = try migrate.up(mysql.Migrator, a, &m, files, .{});
*//

import sql;
import std.core.mem;
import std.core.fmt;
import mysql;
import migrate.{Migration, Applied, split_statements};

const lock_name = "basalt_query_migrate";

pub const Migrator = struct {
    a: mem.Allocator,
    conn: *mysql.Conn,
    history: []const u8 = "schema_history",

    fn exec(self: *Migrator, text: []const u8) !void {
        var r = try self.conn.query(text);
        r.deinit();
    }

    pub fn ensure_history(self: *Migrator) !void {
        try self.exec(fmt.alloc_print(
            self.a,
            $"create table if not exists {self.history}(id bigint primary key auto_increment, kind varchar(1) not null, version bigint not null, description varchar(255) not null, checksum varchar(64) not null, applied_at timestamp not null default current_timestamp, duration_ms bigint not null, success boolean not null)"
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
            fmt.alloc_print(a, $"select kind, version, description, checksum, success from {self.history} order by id"),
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
        try self.exec("select get_lock('" ++ lock_name ++ "', 60)");
    }

    pub fn unlock(self: *Migrator) void {
        self.exec("select release_lock('" ++ lock_name ++ "')") catch {};
    }

    fn record(self: *Migrator, m: Migration, ok: bool) !void {
        var r = try self.conn.query_args(
            fmt.alloc_print(
                self.a,
                $"insert into {self.history}(kind, version, description, checksum, duration_ms, success) values (?, ?, ?, ?, 0, ?)"
            ),
            .{ if (m.kind == .repeatable) "R" else "V", m.version as i64, m.description, m.checksum[0..], ok }
        );
        r.deinit();
    }

    pub fn apply(self: *Migrator, m: Migration) !void {
        for stmt in split_statements(self.a, m.sql) {
            self.exec(stmt) catch |e| {
                self.record(m, false) catch {};
                return e;
            };
        }
        try self.record(m, true);
    }
};
