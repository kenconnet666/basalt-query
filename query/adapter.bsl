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
import .write.{WriteCtx, insert_stmts, upsert_stmts, update_stmt, update_where_stmt, delete_stmt, delete_plan, hard_delete_stmt, delete_where_stmt, row_select, values_of};
import .nested.{fetch_nested, own_key};
import .plan.{SelectItem};
import .intercept.{Interceptor, Active, Toggle, Values, WriteEvent};
import .crypt.{DataKey, EncCol, Decrypting};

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

        /// 会话：拦截器（intercept.bsl：tenant、touch、自己写的）和数据密钥（@Encrypted）都挂在上面，读写都经它
        pub fn session(conn: *C, opts: SessionOptions) Session {
            return .{ .conn, .interceptors = opts.interceptors, .keys = opts.keys };
        }

        pub const Session = struct {
            conn: *C,
            interceptors: []const Interceptor = &.{},
            keys: []const DataKey = &.{},
            toggle: Toggle = .{},

            /// 这个会话之后的语句按 t 开关拦截器（叠在原来的开关上；返回新的一份，原来的不变）
            pub fn with_interceptors(self: *const Session, t: Toggle) Session {
                var s = self.*;
                s.toggle = s.toggle.then(t);
                return s;
            }

            fn active(self: *const Session, a: mem.Allocator, t: Toggle) !*const Active {
                const x = mem.create(a, Active);
                x.* = .{ .list = self.interceptors, .toggle = self.toggle.then(t) };
                try x.check();
                return x;
            }

            // 写入要的：生效的拦截器、密钥，和记下写了什么的地方（WriteEvent.values）
            fn wctx(self: *const Session, a: mem.Allocator, t: Toggle) !WriteCtx {
                const seen = mem.create(a, List(Values));
                seen.* = List(Values).init(a);
                return .{ .ic = try self.active(a, t), .keys = self.keys, .seen = seen };
            }

            // 有拦截器要改之前的整行：按主键读出来（读不到是空的）
            fn before_of(self: *const Session, a: mem.Allocator, E: type, row: E, w: WriteCtx) ![]const Values {
                if (!w.ic.!.wants_before()) return &.{};
                const sel = try row_select(E, a, row, w);
                const old = try all_decrypted(a, self.conn, try select(a, d, sel), E, sel.items, self.keys);
                var out = List(Values).init(a);
                for r in old { out.push(values_of(E, a, r)); }
                return out.to_owned_slice();
            }

            fn event(w: WriteCtx, ev: WriteEvent) !void {
                var x = ev;
                x.values = w.seen.!.items;
                try w.ic.!.after_write(&x);
            }

            pub fn fetch(self: *const Session, a: mem.Allocator, q: $Q) ![]Q.Row {
                return fetch_in(a, self.conn, q, self, self.keys);
            }

            pub fn scalar(self: *const Session, a: mem.Allocator, q: $Q) !Q.Row {
                return (try self.fetch(a, q))[0];
            }

            pub fn fetch_one(self: *const Session, a: mem.Allocator, q: $Q) !?Q.Row {
                const rows = try self.fetch(a, q);
                return if (rows.len > 0) rows[0] else null;
            }

            pub fn insert(self: *const Session, a: mem.Allocator, E: type, rows: []const E) !void {
                const w = try self.wctx(a, .{});
                var n: u64 = 0;
                for st in try insert_stmts(E, a, d, rows, w) { n += (try run(a, self.conn, st)).affected; }
                try event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = n, .rows = rows.len });
            }

            pub fn insert_one(self: *const Session, a: mem.Allocator, E: type, row: E) !PkType(E) {
                const w = try self.wctx(a, .{});
                const id = try insert_one_in(a, self.conn, E, row, w);
                try event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = 1, .rows = 1 });
                return id;
            }

            pub fn upsert(self: *const Session, a: mem.Allocator, E: type, rows: []const E) !void {
                const w = try self.wctx(a, .{});
                var n: u64 = 0;
                for st in try upsert_stmts(E, a, d, rows, w) { n += (try run(a, self.conn, st)).affected; }
                try event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = n, .rows = rows.len });
            }

            pub fn update(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                const w = try self.wctx(a, .{});
                const before = try self.before_of(a, E, row, w);
                const n = (try run(a, self.conn, try update_stmt(E, a, d, row, w))).affected;
                try event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n, .before = before });
                return n;
            }

            pub fn delete(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                const w = try self.wctx(a, .{});
                const before = try self.before_of(a, E, row, w);
                const dp = try delete_plan(E, a, d, row, w);
                const n = (try run(a, self.conn, dp.r)).affected;
                try event(w, .{ .kind = .delete, .table = MetaOf(E).get().table, .affected = n, .soft = dp.soft, .before = before });
                return n;
            }

            pub fn hard_delete(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                const w = try self.wctx(a, .{});
                const before = try self.before_of(a, E, row, w);
                const n = (try run(a, self.conn, try hard_delete_stmt(E, a, d, row, w))).affected;
                try event(w, .{ .kind = .delete, .table = MetaOf(E).get().table, .affected = n, .before = before });
                return n;
            }

            /// 按条件删、改：WriteEvent.before 不给（要读的行数事先不知道）
            pub fn delete_where(self: *const Session, a: mem.Allocator, q: $Q) !u64 {
                const sel = try q.plan(a);
                const w = try self.wctx(a, sel.toggle);
                const n = (try run(a, self.conn, try delete_where_stmt(a, d, sel, w))).affected;
                try event(w, .{ .kind = .delete, .table = sel.from.name, .affected = n });
                return n;
            }

            pub fn update_where(self: *const Session, a: mem.Allocator, E: type, sets: $S, q: $Q) !u64 {
                const sel = try q.plan(a);
                const w = try self.wctx(a, sel.toggle);
                const n = (try run(a, self.conn, try update_where_stmt(E, a, d, sets, sel, w))).affected;
                try event(w, .{ .kind = .update, .table = sel.from.name, .affected = n });
                return n;
            }
        };

        /// 会话的选项
        pub const SessionOptions = struct { interceptors: []const Interceptor = &.{}, keys: []const DataKey = &.{} };

        /// 写入（实体的 INSERT，一条语句写几行，参数超过方言的上限时拆成几条）
        pub fn insert(a: mem.Allocator, conn: *C, E: type, rows: []const E) !void {
            for st in try insert_stmts(E, a, d, rows) { _ = try run(a, conn, st); }
        }

        /// 写一行，返回新行的主键（要求实体恰好一个主键列；RETURNING 或者自增列的新值）
        pub fn insert_one(a: mem.Allocator, conn: *C, E: type, row: E) !PkType(E) {
            return insert_one_in(a, conn, E, row, .{});
        }

        fn insert_one_in(a: mem.Allocator, conn: *C, E: type, row: E, w: WriteCtx) !PkType(E) {
            const stmts = try insert_stmts(E, a, d, &.{row}, w);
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
            return fetch_in(a, conn, q, null, &.{});
        }

        // s：会话（拦截器）；null 时只有内置的 softDelete（按这条查询的开关）
        fn fetch_in(a: mem.Allocator, conn: *C, q: $Q, s: ?*const Session, keys: []const DataKey) ![]Q.Row {
            var sel = try q.plan(a);
            const ic = mem.create(a, Active);
            ic.* = if (s) |x| .{ .list = x.interceptors, .toggle = x.toggle.then(sel.toggle) } else .{ .toggle = sel.toggle };
            try ic.check();
            if (Q.has_nested) return fetch_nested(Ops, a, conn, q, ic);
            sel.ic = ic;
            return all_decrypted(a, conn, try select(a, d, sel), Q.Row, sel.items, keys);
        }

        // 结果里有 @Encrypted 的列：游标外面包一层，读那几列时先解密（会话上没有那把密钥报 key_missing）；没有就照常
        fn all_decrypted(a: mem.Allocator, conn: *C, r: Rendered, Row: type, items: []const SelectItem, keys: []const DataKey) ![]Row {
            var any = false;
            for it in items { any = any or it.enc != null; }
            if (!any) return all(a, conn, r, Row);
            const cols = mem.alloc(a, ?EncCol, items.len);
            for it, i in items, [0..) { cols[i] = it.enc; }
            var cur = try conn.cursor(r.sql, r.params);
            defer cur.deinit();
            var dr = Decrypting(C.Rows){ .inner = &cur, .a = a, .cols, .keys };
            var out = List(Row).init(a);
            while (try cur.next()) out.push(sql.own(a, Row, try sql.decode(Row, &dr)));
            return out.to_owned_slice();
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
