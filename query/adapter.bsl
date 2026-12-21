//*
照驱动的统一契约（sql.Conn，basalt-sql-drive 的 sql 包）跑 ORM：渲染好的 SQL 交给驱动、结果按位置解码、写入按实体的元数据生成语句。
三个数据库的适配包各用自己的连接类型和方言展开一份，编译期就定下来、没有间接调用：

    pub const exec = query.Adapter(sqlite.Db, sqlite_dialect);
    const rows = try exec.fetch(a, &db, q);          // LINQ 写的查询

数据库之间的差别都在驱动和方言里：参数怎么绑、影响的行数和新行的主键从哪来（`C.returning`：PostgreSQL 写 INSERT … RETURNING，
SQLite / MySQL 看 Exec.last_insert_id）、SQL 怎么写。
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import sql;
import .dialect.{Dialect};
import .render.{Rendered, select, quote_ident};
import .meta.{MetaOf, PkType};
import .write.{insert_stmts, upsert_stmts, update_stmt, update_where_stmt, delete_stmt, hard_delete_stmt, delete_where_stmt};
import .nested.{fetch_nested, own_key};
import .plan.{ScopeValue};

pub fn Adapter(C: type, comptime d: Dialect) type {
    return struct {
        pub const dialect = d;

        /// 全部结果行（文本字段拷进 a）
        pub fn all(a: mem.Allocator, conn: *C, r: Rendered, Row: type) ![]Row {
            return sql.all(a, conn, r.sql, r.params, Row);
        }

        /// 没有结果行的语句（insert / update / delete / DDL），给影响的行数和新行的 id
        pub fn run(a: mem.Allocator, conn: *C, r: Rendered) !sql.Exec {
            _ = a;
            return conn.execute(r.sql, r.params);
        }

        /// 带作用域的会话：`@Scope` 的实体的读写都带上 scope 里的值（key → 值，例如 `&.{ .{ .key = "tenant", .value = .{ .int = 7 } } }`）。
        /// 下面不带作用域的那些函数碰到 `@Scope` 的实体报 `error.scope_missing`（不会悄悄读写到别的租户）
        pub fn scoped(conn: *C, scope: []const ScopeValue) Scoped {
            return .{ .conn, .scope };
        }

        pub const Scoped = struct {
            conn: *C,
            scope: []const ScopeValue,

            pub fn fetch(self: *const Scoped, a: mem.Allocator, q: $Q) ![]Q.Row {
                return fetch_in(a, self.conn, q, self.scope);
            }

            pub fn scalar(self: *const Scoped, a: mem.Allocator, q: $Q) !Q.Row {
                return (try fetch_in(a, self.conn, q, self.scope))[0];
            }

            pub fn fetch_one(self: *const Scoped, a: mem.Allocator, q: $Q) !?Q.Row {
                const rows = try fetch_in(a, self.conn, q, self.scope);
                return if (rows.len > 0) rows[0] else null;
            }

            pub fn insert(self: *const Scoped, a: mem.Allocator, E: type, rows: []const E) !void {
                for st in try insert_stmts(E, a, d, rows, self.scope) { _ = try run(a, self.conn, st); }
            }

            pub fn insert_one(self: *const Scoped, a: mem.Allocator, E: type, row: E) !PkType(E) {
                return insert_one_in(a, self.conn, E, row, self.scope);
            }

            pub fn update(self: *const Scoped, a: mem.Allocator, E: type, row: E) !u64 {
                return (try run(a, self.conn, try update_stmt(E, a, d, row, self.scope))).affected;
            }

            pub fn delete(self: *const Scoped, a: mem.Allocator, E: type, row: E) !u64 {
                return (try run(a, self.conn, try delete_stmt(E, a, d, row, self.scope))).affected;
            }

            pub fn hard_delete(self: *const Scoped, a: mem.Allocator, E: type, row: E) !u64 {
                return (try run(a, self.conn, try hard_delete_stmt(E, a, d, row, self.scope))).affected;
            }

            pub fn delete_where(self: *const Scoped, a: mem.Allocator, q: $Q) !u64 {
                var sel = try q.plan(a);
                sel.scope = self.scope;
                return (try run(a, self.conn, try delete_where_stmt(a, d, sel))).affected;
            }

            pub fn update_where(self: *const Scoped, a: mem.Allocator, E: type, sets: $S, q: $Q) !u64 {
                var sel = try q.plan(a);
                sel.scope = self.scope;
                return (try run(a, self.conn, try update_where_stmt(E, a, d, sets, sel))).affected;
            }
        };

        /// 写入（实体的 INSERT，一条语句写几行，参数超过方言的上限时拆成几条）
        pub fn insert(a: mem.Allocator, conn: *C, E: type, rows: []const E) !void {
            for st in try insert_stmts(E, a, d, rows) { _ = try run(a, conn, st); }
        }

        /// 写一行，返回新行的主键（要求实体恰好一个主键列；RETURNING 或者自增列的新值）
        pub fn insert_one(a: mem.Allocator, conn: *C, E: type, row: E) !PkType(E) {
            return insert_one_in(a, conn, E, row, &.{});
        }

        fn insert_one_in(a: mem.Allocator, conn: *C, E: type, row: E, scope: []const ScopeValue) !PkType(E) {
            const stmts = try insert_stmts(E, a, d, &.{row}, scope);
            if (C.returning) {
                const meta = MetaOf(E).get();
                if (meta.pk.len != 1) return error.no_single_primary_key;
                const pk_col = (meta.field(meta.pk[0]) ?? return error.no_single_primary_key).column;
                const text = fmt.alloc_print(a, $"{stmts[0].sql} RETURNING {quote_ident(a, d, pk_col)}");
                return (try sql.one(a, conn, text, stmts[0].params, PkType(E))) ?? return error.no_row_returned;
            }
            const r = try run(a, conn, stmts[0]);
            return (r.last_insert_id ?? return error.no_insert_id) as PkType(E);
        }

        /// 按主键改一行，返回改了几行（@Version 的实体版本对不上是 0）
        pub fn update(a: mem.Allocator, conn: *C, E: type, row: E) !u64 {
            return (try run(a, conn, try update_stmt(E, a, d, row))).affected;
        }

        /// 按主键删一行（@SoftDelete 的实体是标记删除），返回删了几行
        pub fn delete(a: mem.Allocator, conn: *C, E: type, row: E) !u64 {
            return (try run(a, conn, try delete_stmt(E, a, d, row))).affected;
        }

        /// 写一行或几行：主键已经有就改成这一行的值
        pub fn upsert(a: mem.Allocator, conn: *C, E: type, rows: []const E) !void {
            for st in try upsert_stmts(E, a, d, rows) { _ = try run(a, conn, st); }
        }

        /// 真删（不管有没有 @SoftDelete），返回删了几行
        pub fn hard_delete(a: mem.Allocator, conn: *C, E: type, row: E) !u64 {
            return (try run(a, conn, try hard_delete_stmt(E, a, d, row))).affected;
        }

        /// 按条件批量删除：条件取一个查询的 where（选什么无所谓），返回删了几行
        pub fn delete_where(a: mem.Allocator, conn: *C, q: $Q) !u64 {
            const sel = try q.plan(a);
            return (try run(a, conn, try delete_where_stmt(a, d, sel))).affected;
        }

        /// 按条件批量更新：sets 是要改的字段（`.{ .price = … }`），条件取一个查询的 where；返回改了几行
        pub fn update_where(a: mem.Allocator, conn: *C, E: type, sets: $S, q: $Q) !u64 {
            const sel = try q.plan(a);
            return (try run(a, conn, try update_where_stmt(E, a, d, sets, sel))).affected;
        }

        /// 嵌套投影要的（fetch_nested）：方言，和“每行解码成 Row 再读后面的键列”
        pub const Ops = struct {
            pub const dialect = d;

            pub fn rows(a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type) ![]sql.Keyed(Row, Key) {
                var cur = try conn.cursor(r.sql, r.params);
                defer cur.deinit();
                var out = List(sql.Keyed(Row, Key)).init(a);
                while (try cur.next()) {
                    const kr = try sql.decode_keyed(Row, Key, &cur);
                    out.push(.{ .row = sql.own(a, Row, kr.row), .key = own_key(a, Key, kr.key) });
                }
                return out.to_owned_slice();
            }
        };

        /// 跑一个 LINQ 写出来的查询（query.Query(R, K)；有嵌套投影的再发子查询拼回）
        pub fn fetch(a: mem.Allocator, conn: *C, q: $Q) ![]Q.Row {
            return fetch_in(a, conn, q, &.{});
        }

        fn fetch_in(a: mem.Allocator, conn: *C, q: $Q, scope: []const ScopeValue) ![]Q.Row {
            if (Q.has_nested) return fetch_nested(Ops, a, conn, q, scope);
            var sel = try q.plan(a);
            sel.scope = scope;
            return all(a, conn, try select(a, d, sel), Q.Row);
        }

        /// 聚合查询（collect count / sum / min / max / avg）的值：结果就一行一列
        pub fn scalar(a: mem.Allocator, conn: *C, q: $Q) !Q.Row {
            const rows = try fetch(a, conn, q);
            return rows[0];
        }

        /// collect first 的值：第一行，没有行是 null
        pub fn fetch_one(a: mem.Allocator, conn: *C, q: $Q) !?Q.Row {
            const rows = try fetch(a, conn, q);
            return if (rows.len > 0) rows[0] else null;
        }
    };
}
