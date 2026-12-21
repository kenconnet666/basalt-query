//*
照驱动的统一契约（sql.Conn，basalt-sql-drive 的 sql 包）跑 ORM：渲染好的 SQL 交给驱动、结果按位置解码、写入按实体的元数据生成语句。
三个数据库的适配包各用自己的连接类型和方言展开一份，编译期就定下来、没有间接调用：

    pub const exec = query.Adapter(sqlite.Db, sqlite_dialect);
    const rows = try exec.to_list(a, &db, q);          // LINQ 写的查询

数据库之间的差别都在驱动和方言里：参数怎么绑、影响的行数和新行的主键从哪来（`C.returning`：PostgreSQL 写 INSERT … RETURNING，
SQLite / MySQL 看 Exec.last_insert_id）、SQL 怎么写。
*//

import std.core.mem;
import std.core.time;
import std.core.fmt;
import std.core.collections.{List, HashMap};
import sql;
import .dialect.{Dialect};
import .render.{Rendered, select, quote_ident};
import .render;
import .meta.{MetaOf, PkType, RelTarget};
import .write.{update_set_stmt, update_many_stmts, update_only_stmt, update_json_stmt, JsonEdit, UpsertOptions, SaveOptions, Saved, pk_field, unlink_stmt, entity_items, WriteCtx, insert_stmts, upsert_stmts, update_stmt, update_where_stmt, delete_stmt, delete_plan, hard_delete_stmt, delete_where_stmt, row_select, key_select, values_of};
import .nested.{fetch_nested};
import .plan.{SelectItem, Select, Assign, col, col_of, int, bin};
import .translate.{hook_of, enc_ad};
import .tx.{TxHooks, TxOptions};
import .source.{Page, Opt, field_names_any};
import sql.{value_of};
import .intercept.{Interceptor, Active, Toggle, Values, WriteEvent};
import .crypt.{DataKey, ColXform, Decrypting, EncCol};
import .attrs.{Auto};
import .decode.{decode_row, decode_keyed, decode_keyed2};
import .ddl.{create_table_stmts, drop_table_stmt};

pub fn Adapter(C: type, comptime d: Dialect) type {
    return struct {
        pub const dialect = d;

        /// 全部结果行（文本字段拷进 a）
        pub fn all(a: mem.Allocator, conn: *C, r: Rendered, Row: type) ![]Row {
            return sql.all(a, conn, r.sql, r.params, Row);
        }

        /// 原生 SQL 的查询：text 里的 ? 依次换成 args（值是参数、切片展开、query.Ident 是加引号的标识符），结果解码成 Row
        pub fn sql_query(a: mem.Allocator, conn: *C, text: []const u8, args: $Args, Row: type) ![]Row {
            return all(a, conn, try render.raw(a, d, text, args), Row);
        }

        /// 原生 SQL 的写（没有结果行）：同 sql_query 的写法
        pub fn sql_exec(a: mem.Allocator, conn: *C, text: []const u8, args: $Args) !sql.Exec {
            return run(a, conn, try render.raw(a, d, text, args));
        }

        /// 按实体建表（query/ddl.bsl：列的类型按字段的类型、可空的字段可以是 NULL、@Pk @Auto 是自增主键）
        pub fn create_table(a: mem.Allocator, conn: *C, E: type) !void {
            for st in try create_table_stmts(E, a, d) { _ = try run(a, conn, st); }
        }

        /// 删表（DROP TABLE IF EXISTS）
        pub fn drop_table(a: mem.Allocator, conn: *C, E: type) !void {
            _ = try run(a, conn, drop_table_stmt(E, a, d));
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
            hooks: ?*TxHooks = null, // 在事务里：WriteEvent.after_commit 登记到这里

            /// 开事务：返回的 Tx 用 defer 收尾（没提交就回滚），tx.session 是带着这个事务的会话（tx.bsl）
            pub fn begin(self: *const Session, a: mem.Allocator, opts: TxOptions) !Tx {
                if (self.hooks != null) return error.already_in_transaction; // 嵌套用 tx.savepoint()
                for st in d.begin(opts) {
                    if (st.len != 0) try self.conn.command(st);
                }
                const h = mem.create(a, TxHooks);
                h.* = TxHooks.init(a, null);
                var s = self.*;
                s.hooks = h;
                return .{ .a, .session = s, .hooks = h };
            }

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

            // 按条件改之前：条件对上的那些行（拦截器要 wants_before 时才读；同一个条件、同一个事务里先读再改）
            fn before_where(self: *const Session, a: mem.Allocator, E: type, sel: Select, w: WriteCtx) ![]const Values {
                if (!w.ic.!.wants_before()) return &.{};
                const meta = MetaOf(E).get();
                const items = mem.alloc(a, SelectItem, meta.fields.len);
                for f, i in meta.fields, [0..) {
                    items[i] = .{ .expr = col_of(sel.from.alias, f.column), .enc = if (f.enc_key.len != 0) EncCol{ .key = f.enc_key, .ad = enc_ad(a, meta, &f) } else null, .json = f.json };
                }
                var rsel = sel;
                rsel.items = items;
                rsel.lock = .none;
                rsel.ic = w.ic;
                rsel.as_kind = .update; // 拦截器的条件按改的语句展开：读到的就是要改的那些行
                const old = try all_decrypted(a, self.conn, try select(a, d, rsel), E, rsel.items, self.keys);
                var out = List(Values).init(a);
                for r in old { out.push(values_of(E, a, r)); }
                return out.to_owned_slice();
            }

            // 执行一条写的语句，报给拦截器的 on_execute（SQL、参数、改了几行、用了多久、出错了没有）
            fn exec(self: *const Session, a: mem.Allocator, w: WriteCtx, r: Rendered) !sql.Exec {
                const t0 = time.Instant.now();
                const res = run(a, self.conn, r) catch |e| {
                    if (w.ic) |ic| ic.on_execute(&.{ .sql = r.sql, .params = r.params, .elapsed_ns = time.Instant.now().since(t0).ns, .failed = e });
                    return e;
                };
                if (w.ic) |ic| ic.on_execute(&.{ .sql = r.sql, .params = r.params, .affected = res.affected, .elapsed_ns = time.Instant.now().since(t0).ns });
                return res;
            }

            fn event(self: *const Session, w: WriteCtx, ev: WriteEvent) !void {
                var x = ev;
                x.values = w.seen.!.items;
                x.hooks = self.hooks;
                try w.ic.!.after_write(&x);
            }

            pub fn to_list(self: *const Session, a: mem.Allocator, q: $Q) ![]Q.Row {
                return fetch_in(a, self.conn, q, self, self.keys);
            }

            /// 一行一行读（带拦截器的条件、加密的列解密）
            pub fn stream(self: *const Session, a: mem.Allocator, q: $Q) !RowStream(C.Rows, Q.Row) {
                return stream_in(a, self.conn, q, self, self.keys);
            }

            /// 聚合（同 easy-query 的 count / any / sum / min / max / avg）：直接给值
            pub fn count(self: *const Session, a: mem.Allocator, q: $Q) !i64 {
                return self.single(a, q.count());
            }

            pub fn any(self: *const Session, a: mem.Allocator, q: $Q) !bool {
                return self.single(a, q.any());
            }

            pub fn sum(self: *const Session, a: mem.Allocator, q: $Q) !Opt(Q.Row) {
                return self.single(a, q.sum());
            }

            pub fn min(self: *const Session, a: mem.Allocator, q: $Q) !Opt(Q.Row) {
                return self.single(a, q.min());
            }

            pub fn max(self: *const Session, a: mem.Allocator, q: $Q) !Opt(Q.Row) {
                return self.single(a, q.max());
            }

            pub fn avg(self: *const Session, a: mem.Allocator, q: $Q) !?f64 {
                return self.single(a, q.avg());
            }

            /// 查询计划（带拦截器的条件）：见 Adapter.explain
            pub fn explain(self: *const Session, a: mem.Allocator, q: $Q) ![]const []const u8 {
                return explain_in(a, self.conn, q, self);
            }

            /// 分页带总行数（带拦截器的条件）：见 Adapter.page
            pub fn page(self: *const Session, a: mem.Allocator, q: $Q, index: u64, size: u64) !Page(Q.Row) {
                return page_in(a, self.conn, q, index, size, self, self.keys);
            }

            /// 第一行（只取一行），没有是 null
            pub fn first(self: *const Session, a: mem.Allocator, q: $Q) !?Q.Row {
                const rows = try self.to_list(a, q.take(1));
                return if (rows.len > 0) rows[0] else null;
            }

            /// 第一行，没有报 no_rows
            pub fn first_or_error(self: *const Session, a: mem.Allocator, q: $Q) !Q.Row {
                return (try self.first(a, q)) ?? return error.no_rows;
            }

            /// 正好一行：没有报 no_rows，多于一行报 many_rows（取两行看；聚合的查询本来就一行）
            pub fn single(self: *const Session, a: mem.Allocator, q: $Q) !Q.Row {
                return only_row(Q.Row, try self.to_list(a, if (q.tree.agg != .none) q else q.take(2)));
            }

            /// 按主键取一行（带拦截器的条件、加密的列解密），没有是 null
            pub fn find(self: *const Session, a: mem.Allocator, E: type, key: PkType(E)) !?E {
                const w = try self.wctx(a, .{});
                return find_in(a, self.conn, E, key, w);
            }

            /// 按主键取一行，没有报 no_rows
            pub fn find_or_error(self: *const Session, a: mem.Allocator, E: type, key: PkType(E)) !E {
                return (try self.find(a, E, key)) ?? return error.no_rows;
            }

            /// 按结果行的一个字段当键收成表（同一个键后来的盖掉先来的）
            pub fn to_map(self: *const Session, a: mem.Allocator, q: $Q, comptime key: []const u8) !HashMap(FieldType(Q.Row, key), Q.Row) {
                return map_by(a, Q.Row, try self.to_list(a, q), key);
            }

            pub fn insert(self: *const Session, a: mem.Allocator, E: type, rows: []const E) !void {
                const w = try self.wctx(a, .{});
                var n: u64 = 0;
                for st in try insert_stmts(E, a, d, rows, w) { n += (try self.exec(a, w, st)).affected; }
                try self.event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = n, .rows = rows.len });
            }

            pub fn insert_one(self: *const Session, a: mem.Allocator, E: type, row: E) !PkType(E) {
                const w = try self.wctx(a, .{});
                const id = try insert_one_in(a, self.conn, E, row, w);
                try self.event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = 1, .rows = 1 });
                return id;
            }

            /// 插一行、读回整行（库里的默认值、@Default 的值、自增的主键；加密的列解密）
            pub fn insert_returning(self: *const Session, a: mem.Allocator, E: type, row: E) !E {
                const w = try self.wctx(a, .{});
                const id = try insert_one_in(a, self.conn, E, row, w);
                try self.event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = 1, .rows = 1 });
                return reload(a, self.conn, E, id, w);
            }

            /// 存一个父行和它一个一对多关系（rel）的子行（对照 easy-query-ts 的 db.save）：
            /// 父行的 @Auto 主键是 0 就插（读回主键），不然按主键改（没改到行就插）；子行的外键写成父行的键，按 opts.key（默认主键）对上库里已有的——
            /// 对上的改、没对上的插，库里有、列表里没有的按 opts.removed 处理。不在事务里时自己开一个：哪一步出错整个回滚
            pub fn save(self: *const Session, a: mem.Allocator, P: type, parent: P, comptime rel: []const u8, children: []const RelTarget(P, rel), comptime opts: SaveOptions) !Saved(P, RelTarget(P, rel)) {
                if (self.hooks == null) {
                    var tx = try self.begin(a, .{});
                    defer tx.rollback();
                    const r = try tx.session.save(a, P, parent, rel, children, opts);
                    try tx.commit();
                    return r;
                }
                const Child = RelTarget(P, rel);
                comptime {
                    if (#field(P.relations, rel).kind != .has_many) #compile_error("save: the relation must be has_many");
                    if (#field(P.relations, rel).to.len != 1) #compile_error("save: the relation needs a single foreign key column (to)");
                    // 移除的子行写 NULL：外键要可空（不然只能 keep / delete，不替你猜）
                    if (opts.removed == .unlink and !field_is_optional(RelTarget(P, rel), #field(P.relations, rel).to[0])) #compile_error("save: removed = .unlink writes NULL into the foreign key, but it can't be null; use .keep or .delete");
                }
                const fk = comptime #field(P.relations, rel).to[0];
                const ppk = comptime pk_field(P);
                const pkey = comptime if (#field(P.relations, rel).from.len == 1) #field(P.relations, rel).from[0] else ppk;
                const cpk = comptime pk_field(Child);
                const key = comptime if (opts.key.len != 0) opts.key else cpk;
                // 父行
                var p = parent;
                var is_new = false;
                if (#type_kind(#TypeOf(#field(p, ppk))) == .int) is_new = #field(p, ppk) == 0;
                if (is_new) {
                    p = try self.insert_returning(a, P, p);
                } else if (try self.update(a, P, p) == 0) {
                    try self.insert(a, P, &.{p});
                }
                const parent_key = #field(p, pkey);
                // 库里已有的子行
                const w = try self.wctx(a, .{});
                const cmeta = MetaOf(Child).get();
                const fk_col = (cmeta.field(fk) ?? return error.no_such_field).column;
                const sel = Select{ .items = entity_items(a, cmeta), .from = .{ .name = cmeta.table }, .where = bin(a, .and_, bin(a, .eq, col(fk_col), .{ .value = value_of(parent_key) }), hook_of(a, cmeta, "")), .ic = w.ic };
                const existing = try all_decrypted(a, self.conn, try select(a, d, sel), Child, sel.items, self.keys);
                const used = mem.alloc(a, bool, existing.len);
                for *u in used { u.* = false; }
                var out = List(Child).init(a);
                for c in children {
                    var x = c;
                    #field(x, fk) = parent_key;
                    var hit: ?usize = null;
                    for e, i in existing, [0..) {
                        if (!used[i] and #field(e, key) == #field(x, key)) {
                            hit = i;
                            break;
                        }
                    }
                    if (hit) |i| {
                        used[i] = true;
                        #field(x, cpk) = #field(existing[i], cpk); // 按业务键对上的：用库里那行的主键改
                        _ = try self.update(a, Child, x);
                        out.push(x);
                    } else {
                        if (#type_kind(#TypeOf(#field(x, cpk))) == .int and #field(x, cpk) != 0 and key != cpk) #field(x, cpk) = 0; // 业务键没对上：当新行插（主键让库里生成）
                        out.push(try self.insert_returning(a, Child, x));
                    }
                }
                for e, i in existing, [0..) {
                    if (used[i]) continue;
                    switch (opts.removed) {
                        .keep => {},
                        .delete => _ = try self.delete(a, Child, e),
                        .unlink => _ = (try self.exec(a, w, try unlink_stmt(Child, a, d, fk, e, w))).affected,
                    }
                }
                return .{ .parent = p, .children = out.to_owned_slice() };
            }

            /// 删一行和它拥有的子行（对照 easy-query 的 remove(E, key, { include })）：owned 里列的一对多关系的子行先按外键删
            /// （@SoftDelete 的照常是逻辑删除），再删这一行；这一行不在给 false。不在事务里时自己开一个：哪一步出错整个回滚
            pub fn remove(self: *const Session, a: mem.Allocator, E: type, key: PkType(E), comptime owned: []const []const u8) !bool {
                if (self.hooks == null) {
                    var tx = try self.begin(a, .{});
                    defer tx.rollback();
                    const r = try tx.session.remove(a, E, key, owned);
                    try tx.commit();
                    return r;
                }
                const meta = MetaOf(E).get();
                const pk_col = (meta.field(comptime pk_field(E)) ?? return error.no_primary_key).column;
                const w = try self.wctx(a, .{});
                const sel = Select{ .items = entity_items(a, meta), .from = .{ .name = meta.table }, .where = bin(a, .and_, bin(a, .eq, col(pk_col), .{ .value = value_of(key) }), hook_of(a, meta, "")), .ic = w.ic };
                const rows = try all_decrypted(a, self.conn, try select(a, d, sel), E, sel.items, self.keys);
                if (rows.len == 0) return false;
                for rel in comptime owned {
                    comptime {
                        if (#field(E.relations, rel).kind != .has_many) #compile_error("remove: owned children come through has_many relations");
                        if (#field(E.relations, rel).to.len != 1) #compile_error("remove: the relation needs a single foreign key column (to)");
                    }
                    const Child = RelTarget(E, rel);
                    const cmeta = MetaOf(Child).get();
                    const fk_col = (cmeta.field(comptime #field(E.relations, rel).to[0]) ?? return error.no_such_field).column;
                    const pkey = comptime if (#field(E.relations, rel).from.len == 1) #field(E.relations, rel).from[0] else pk_field(E);
                    const csel = Select{ .items = &.{}, .from = .{ .name = cmeta.table }, .where = bin(a, .eq, col(fk_col), .{ .value = value_of(#field(rows[0], pkey)) }), .ic = w.ic };
                    const n = (try self.exec(a, w, try delete_where_stmt(a, d, cmeta, csel, w))).affected;
                    try self.event(w, .{ .kind = .delete, .table = cmeta.table, .affected = n });
                }
                _ = try self.delete(a, E, rows[0]);
                return true;
            }

            pub fn upsert(self: *const Session, a: mem.Allocator, E: type, rows: []const E, opts: UpsertOptions = .{}) !void {
                const w = try self.wctx(a, .{});
                var n: u64 = 0;
                for st in try upsert_stmts(E, a, d, rows, w, opts) { n += (try self.exec(a, w, st)).affected; }
                try self.event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = n, .rows = rows.len });
            }

            /// 按主键改一行、不管 @Version（不带版本条件、版本列不动；对照 easy-query 的 ignoreVersion：管理员强改、数据修复）
            pub fn update_ignoring_version(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                var w = try self.wctx(a, .{});
                w.ignore_version = true;
                const before = try self.before_of(a, E, row, w);
                const n = (try self.exec(a, w, try update_stmt(E, a, d, row, w))).affected;
                try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n, .before = before });
                return n;
            }

            pub fn update(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                const w = try self.wctx(a, .{});
                const before = try self.before_of(a, E, row, w);
                const n = (try self.exec(a, w, try update_stmt(E, a, d, row, w))).affected;
                try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n, .before = before });
                return n;
            }

            /// 按主键只改这几个字段（update_only_stmt），返回改了几行
            pub fn update_only(self: *const Session, a: mem.Allocator, E: type, row: E, comptime fields: []const []const u8) !u64 {
                const w = try self.wctx(a, .{});
                const n = (try self.exec(a, w, try update_only_stmt(E, a, d, row, fields, w))).affected;
                try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n });
                return n;
            }

            /// 按主键批量改（同一组列合成一条 CASE … WHEN 的语句；有 @Version 的一行一条），返回改了几行
            pub fn update_many(self: *const Session, a: mem.Allocator, E: type, rows: []const E) !u64 {
                const w = try self.wctx(a, .{});
                var n: u64 = 0;
                for st in try update_many_stmts(E, a, d, rows, w) { n += (try self.exec(a, w, st)).affected; }
                try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n });
                return n;
            }

            pub fn delete(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                const w = try self.wctx(a, .{});
                const before = try self.before_of(a, E, row, w);
                const dp = try delete_plan(E, a, d, row, w);
                const n = (try self.exec(a, w, dp.r)).affected;
                try self.event(w, .{ .kind = .delete, .table = MetaOf(E).get().table, .affected = n, .soft = dp.soft, .before = before });
                return n;
            }

            pub fn hard_delete(self: *const Session, a: mem.Allocator, E: type, row: E) !u64 {
                const w = try self.wctx(a, .{});
                const before = try self.before_of(a, E, row, w);
                const n = (try self.exec(a, w, try hard_delete_stmt(E, a, d, row, w))).affected;
                try self.event(w, .{ .kind = .delete, .table = MetaOf(E).get().table, .affected = n, .before = before });
                return n;
            }

            /// 按条件删、改：WriteEvent.before 不给（要读的行数事先不知道）
            pub fn delete_where(self: *const Session, a: mem.Allocator, q: $Q) !u64 {
                try q.check_bulk();
                const sel = try q.plan(a);
                const w = try self.wctx(a, sel.toggle);
                const n = (try self.exec(a, w, try delete_where_stmt(a, d, q.metas[0](), sel, w))).affected;
                try self.event(w, .{ .kind = .delete, .table = sel.from.name, .affected = n });
                return n;
            }

            /// 按条件改 JSON 列的几处（update_json_stmt），返回改了几行
            pub fn update_json(self: *const Session, a: mem.Allocator, E: type, comptime field: []const u8, edits: []const JsonEdit, q: $Q) !u64 {
                try q.check_bulk();
                const sel = try q.plan(a);
                const w = try self.wctx(a, sel.toggle);
                const n = (try self.exec(a, w, try update_json_stmt(E, a, d, field, edits, sel, w))).affected;
                try self.event(w, .{ .kind = .update, .table = sel.from.name, .affected = n });
                return n;
            }

            /// 按条件改、值是表达式（见 Adapter.update_set）
            pub fn update_set(self: *const Session, a: mem.Allocator, E: type, q: $Q) !u64 {
                comptime set_fields_check(E, Q.Row);
                try q.check_bulk();
                const sel = try q.plan(a);
                const w = try self.wctx(a, sel.toggle);
                const before = try self.before_where(a, E, sel, w);
                const n = (try self.exec(a, w, try update_set_stmt(E, a, d, comptime field_names_any(Q.Row), sel, w))).affected;
                try self.event(w, .{ .kind = .update, .table = sel.from.name, .affected = n, .before = before });
                return n;
            }

            pub fn update_where(self: *const Session, a: mem.Allocator, E: type, sets: $S, q: $Q) !u64 {
                try q.check_bulk();
                const sel = try q.plan(a);
                const w = try self.wctx(a, sel.toggle);
                const before = try self.before_where(a, E, sel, w);
                const n = (try self.exec(a, w, try update_where_stmt(E, a, d, sets, sel, w))).affected;
                try self.event(w, .{ .kind = .update, .table = sel.from.name, .affected = n, .before = before });
                return n;
            }
        };

        /// 事务（Session.begin、Tx.savepoint 给的）：commit 以后才做 after_commit 登记的事；没提交就 rollback（放在 defer 里）
        pub const Tx = struct {
            a: mem.Allocator,
            session: Session,
            hooks: *TxHooks,
            depth: u32 = 0, // 0 是最外层；> 0 是第几层 savepoint
            name: []const u8 = "",
            closed: bool = false,
            next_savepoint: u32 = 0,

            /// 嵌套：SAVEPOINT。返回的 Tx 提交 = RELEASE，回滚 = ROLLBACK TO（只回到这里，外层照常）
            pub fn savepoint(self: *Tx) !Tx {
                if (self.closed) return error.tx_closed;
                self.next_savepoint += 1;
                const name = fmt.alloc_print(self.a, $"bsl_sp_{self.depth + 1}_{self.next_savepoint}");
                try self.command($"savepoint {name}");
                const h = mem.create(self.a, TxHooks);
                h.* = TxHooks.init(self.a, self.hooks);
                var s = self.session;
                s.hooks = h;
                return .{ .a = self.a, .session = s, .hooks = h, .depth = self.depth + 1, .name };
            }

            /// 提交：最外层 COMMIT 以后做 after_commit 登记的事（都做完再报第一个错误）；savepoint 是 RELEASE，要做的事交给外一层
            pub fn commit(self: *Tx) !void {
                if (self.closed) return error.tx_closed;
                self.closed = true;
                if (self.depth == 0) {
                    try self.session.conn.command("commit");
                    return self.hooks.run_commit();
                }
                try self.command($"release savepoint {self.name}");
                self.hooks.merge_up();
            }

            /// 回滚：没提交过才做（放在 defer 里）；错误吞掉，回滚以后做 after_rollback 登记的事
            pub fn rollback(self: *Tx) void {
                if (self.closed) return;
                self.closed = true;
                if (self.depth == 0) {
                    self.session.conn.command("rollback") catch {};
                } else {
                    self.command($"rollback to savepoint {self.name}") catch {};
                }
                self.hooks.run_rollback();
            }

            pub fn after_commit(self: *Tx, f: Fn() !void) void {
                self.hooks.after_commit(f);
            }

            pub fn after_rollback(self: *Tx, f: Fn() !void) void {
                self.hooks.after_rollback(f);
            }

            /// 锁住主键是 key 的那一行直到事务结束，返回这一行在不在：并发改同一行的事务在这里排队（聚合根先锁再读改写）。
            /// 有行锁的库 SELECT … FOR UPDATE；SQLite 把主键写回自己（UPDATE 拿写锁）。不经拦截器、不动版本列
            pub fn lock(self: *Tx, E: type, key: PkType(E)) !bool {
                if (self.closed) return error.tx_closed;
                const meta = MetaOf(E).get();
                if (meta.pk.len != 1) return error.lock_needs_single_pk;
                const pk = (meta.field(meta.pk[0]) ?? return error.no_primary_key).column;
                const where = bin(self.a, .eq, col(pk), .{ .value = value_of(key) });
                switch (d.row_lock) {
                    .for_update => {
                        const r = try select(self.a, d, .{ .items = &.{.{ .expr = int(1) }}, .from = .{ .name = meta.table }, .where = where });
                        const rows = try all(self.a, self.session.conn, .{ .sql = fmt.alloc_print(self.a, $"{r.sql} FOR UPDATE"), .params = r.params }, i64);
                        return rows.len > 0;
                    },
                    .write_back => {
                        const assigns = [_]Assign{.{ .column = pk, .value = col(pk) }};
                        const r = try render.update(self.a, d, .{ .table = .{ .name = meta.table }, .sets = assigns[0..], .where = where });
                        return (try run(self.a, self.session.conn, r)).affected > 0;
                    },
                }
            }

            fn command(self: *Tx, text: fmt.Interp) !void {
                try self.session.conn.command(fmt.alloc_print(self.a, text));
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

        /// 存一个父行和它一个一对多关系的子行（见 Session.save）：没有拦截器的会话上做
        pub fn save(a: mem.Allocator, conn: *C, P: type, parent: P, comptime rel: []const u8, children: []const RelTarget(P, rel), comptime opts: SaveOptions) !Saved(P, RelTarget(P, rel)) {
            const s = session(conn, .{});
            return s.save(a, P, parent, rel, children, opts);
        }

        /// 插一行、读回整行（库里的默认值、@Default 的值、自增的主键）。按主键再读一次：三家写法一样，加密的列也照常解密
        pub fn insert_returning(a: mem.Allocator, conn: *C, E: type, row: E) !E {
            const id = try insert_one_in(a, conn, E, row, .{});
            return reload(a, conn, E, id, .{});
        }

        fn reload(a: mem.Allocator, conn: *C, E: type, id: PkType(E), w: WriteCtx) !E {
            const sel = try key_select(E, a, id, w);
            const rows = try all_decrypted(a, conn, try select(a, d, sel), E, sel.items, w.keys);
            if (rows.len == 0) return error.no_row_returned;
            return rows[0];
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
            const pkf = comptime pk_field(E);
            if (comptime !pk_is_auto(E)) return #field(row, pkf); // 主键是写进去的（不是 @Auto）：就是它
            if (#type_kind(PkType(E)) == .int) {
                if (#field(row, pkf) != 0) return #field(row, pkf); // @Auto 但写了值
            }
            return (r.last_insert_id ?? return error.no_insert_id) as PkType(E);
        }

        /// 按主键改一行，返回改了几行（@Version 的实体版本对不上是 0）
        pub fn update(a: mem.Allocator, conn: *C, E: type, row: E) !u64 {
            return (try run(a, conn, try update_stmt(E, a, d, row))).affected;
        }

        /// 按主键只改这几个字段（别的列不动），返回改了几行
        pub fn update_only(a: mem.Allocator, conn: *C, E: type, row: E, comptime fields: []const []const u8) !u64 {
            return (try run(a, conn, try update_only_stmt(E, a, d, row, fields))).affected;
        }

        /// 按主键批量改（同一组列合成一条 CASE … WHEN 的语句），返回改了几行
        pub fn update_many(a: mem.Allocator, conn: *C, E: type, rows: []const E) !u64 {
            var n: u64 = 0;
            for st in try update_many_stmts(E, a, d, rows) { n += (try run(a, conn, st)).affected; }
            return n;
        }

        /// 按主键删一行（@SoftDelete 的实体是标记删除），返回删了几行
        pub fn delete(a: mem.Allocator, conn: *C, E: type, row: E) !u64 {
            return (try run(a, conn, try delete_stmt(E, a, d, row))).affected;
        }

        /// 写一行或几行：主键已经有就改成这一行的值
        pub fn upsert(a: mem.Allocator, conn: *C, E: type, rows: []const E, opts: UpsertOptions = .{}) !void {
            for st in try upsert_stmts(E, a, d, rows, .{}, opts) { _ = try run(a, conn, st); }
        }

        /// 真删（不管有没有 @SoftDelete），返回删了几行
        pub fn hard_delete(a: mem.Allocator, conn: *C, E: type, row: E) !u64 {
            return (try run(a, conn, try hard_delete_stmt(E, a, d, row))).affected;
        }

        /// 按条件批量删除：条件取一个查询的 where（选什么无所谓），返回删了几行
        pub fn delete_where(a: mem.Allocator, conn: *C, q: $Q) !u64 {
            try q.check_bulk();
            const sel = try q.plan(a);
            return (try run(a, conn, try delete_where_stmt(a, d, q.metas[0](), sel))).affected;
        }

        /// 按条件改 JSON 列的几处（json_set / jsonb_set / JSON_SET，一条 UPDATE），返回改了几行
        pub fn update_json(a: mem.Allocator, conn: *C, E: type, comptime field: []const u8, edits: []const JsonEdit, q: $Q) !u64 {
            try q.check_bulk();
            const sel = try q.plan(a);
            return (try run(a, conn, try update_json_stmt(E, a, d, field, edits, sel))).affected;
        }

        /// 按条件批量更新：sets 是要改的字段（`.{ .price = … }`），条件取一个查询的 where；返回改了几行
        pub fn update_where(a: mem.Allocator, conn: *C, E: type, sets: $S, q: $Q) !u64 {
            try q.check_bulk();
            const sel = try q.plan(a);
            return (try run(a, conn, try update_where_stmt(E, a, d, sets, sel))).affected;
        }

        /// 按条件改、值是表达式：`update_set(a, conn, User, from u in users where u.name == "alice" select .{ .age = u.age + 1, .name = "alice2" })`——
        /// select 的字段名是要改的字段（实体里要有），值是 SET 的表达式（这张表自己的列、参数、函数）；给改了几行
        pub fn update_set(a: mem.Allocator, conn: *C, E: type, q: $Q) !u64 {
            comptime set_fields_check(E, Q.Row);
            try q.check_bulk();
            const sel = try q.plan(a);
            return (try run(a, conn, try update_set_stmt(E, a, d, comptime field_names_any(Q.Row), sel))).affected;
        }

        /// 嵌套投影要的（fetch_nested）：方言，和“每行解码成 Row 再读后面的键列”
        pub const Ops = struct {
            pub const dialect = d;

            pub fn rows(a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type) ![]sql.Keyed(Row, Key) {
                var cur = try conn.cursor(r.sql, r.params);
                defer cur.deinit();
                var out = List(sql.Keyed(Row, Key)).init(a);
                while (try cur.next()) {
                    out.push(try decode_keyed(a, Row, Key, &cur));
                }
                return out.to_owned_slice();
            }

            /// 同 rows，外键后面再读一列子行自己的主键（两层的嵌套投影）
            pub fn rows2(a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type, Own: type) ![]sql.Keyed2(Row, Key, Own) {
                var cur = try conn.cursor(r.sql, r.params);
                defer cur.deinit();
                var out = List(sql.Keyed2(Row, Key, Own)).init(a);
                while (try cur.next()) {
                    out.push(try decode_keyed2(a, Row, Key, Own, &cur));
                }
                return out.to_owned_slice();
            }
        };

        /// 跑一个 LINQ 写出来的查询（query.Query(R, K)；有嵌套投影的再发子查询拼回）
        pub fn to_list(a: mem.Allocator, conn: *C, q: $Q) ![]Q.Row {
            return fetch_in(a, conn, q, null, &.{});
        }

        // s：会话（拦截器）；null 时只有内置的 softDelete（按这条查询的开关）
        /// 一行一行读（驱动的游标是流式的：大结果集不用一次装进内存）。嵌套投影不行（要先读完父行的键）
        pub fn stream(a: mem.Allocator, conn: *C, q: $Q) !RowStream(C.Rows, Q.Row) {
            return stream_in(a, conn, q, null, &.{});
        }

        fn stream_in(a: mem.Allocator, conn: *C, q: $Q, s: ?*const Session, keys: []const DataKey) !RowStream(C.Rows, Q.Row) {
            comptime {
                if (Q.has_nested) #compile_error("stream: a query with a nested projection is read with fetch");
            }
            var sel = try q.plan(a);
            const ic = mem.create(a, Active);
            ic.* = if (s) |x| .{ .list = x.interceptors, .toggle = x.toggle.then(sel.toggle) } else .{ .toggle = sel.toggle };
            try ic.check();
            sel.ic = ic;
            sel.keys = keys; // 确定性加密的列当条件时，值按会话的密钥加密
            const r = try select(a, d, sel);
            const cols = mem.alloc(a, ColXform, sel.items.len);
            for it, i in sel.items, [0..) { cols[i] = .{ .enc = it.enc, .json = it.json }; }
            const t0 = time.Instant.now();
            return .{ .a, .cur = try conn.cursor(r.sql, r.params), .cols, .keys, .single_json = sel.items.len == 1 and sel.items[0].json, .report = if (s != null) ic else null, .r, .t0 };
        }

        fn fetch_in(a: mem.Allocator, conn: *C, q: $Q, s: ?*const Session, keys: []const DataKey) ![]Q.Row {
            var sel = try q.plan(a);
            const ic = try active(a, s, sel.toggle);
            if (Q.has_nested) return fetch_nested(Ops, a, conn, q, ic);
            sel.ic = ic;
            sel.keys = keys; // 确定性加密的列当条件时，值按会话的密钥加密
            return read_sel(a, conn, sel, Q.Row, keys, if (s != null) ic else null);
        }

        // 会话上的拦截器叠上这条查询自己的开关
        fn active(a: mem.Allocator, s: ?*const Session, t: Toggle) !*Active {
            const ic = mem.create(a, Active);
            ic.* = if (s) |x| .{ .list = x.interceptors, .toggle = x.toggle.then(t) } else .{ .toggle = t };
            try ic.check();
            return ic;
        }

        // 渲染、执行、解码一条 SELECT；report 不是 null（会话上的读）时报给拦截器的 on_execute
        fn read_sel(a: mem.Allocator, conn: *C, sel: Select, Row: type, keys: []const DataKey, report: ?*const Active) ![]Row {
            const r = try select(a, d, sel);
            const ic = report ?? return all_decrypted(a, conn, r, Row, sel.items, keys);
            const t0 = time.Instant.now();
            const rows = all_decrypted(a, conn, r, Row, sel.items, keys) catch |e| {
                ic.on_execute(&.{ .sql = r.sql, .params = r.params, .elapsed_ns = time.Instant.now().since(t0).ns, .failed = e });
                return e;
            };
            ic.on_execute(&.{ .sql = r.sql, .params = r.params, .rows = rows.len, .elapsed_ns = time.Instant.now().since(t0).ns });
            return rows;
        }

        /// 查询计划（对照 easy-query 的 explain）：方言能看的（Dialect.explain）在 SELECT 前面加 EXPLAIN …，结果拆成一行一行的文字（拷进 a）；
        /// 方言不支持报 explain_unsupported。只看主查询（嵌套投影的子查询不算）
        pub fn explain(a: mem.Allocator, conn: *C, q: $Q) ![]const []const u8 {
            return explain_in(a, conn, q, null);
        }

        fn explain_in(a: mem.Allocator, conn: *C, q: $Q, s: ?*const Session) ![]const []const u8 {
            const pre = d.explain ?? return error.explain_unsupported;
            var sel = try q.plan(a);
            sel.ic = try active(a, s, sel.toggle);
            sel.keys = if (s) |x| x.keys else &.{}; // 确定性加密的列当条件时，值按会话的密钥加密
            const r = try select(a, d, sel);
            var cur = try conn.cursor(fmt.alloc_print(a, $"{pre}{r.sql}"), r.params);
            defer cur.deinit();
            var out = List([]const u8).init(a);
            while (try cur.next()) {
                const text = try sql.read_column([]const u8, &cur, d.explain_col);
                var start: usize = 0;
                for ch, i in text, [0..) {
                    if (ch != '\n') continue;
                    if (i > start) out.push(mem.dupe(a, u8, text[start..i]));
                    start = i + 1;
                }
                if (text.len > start) out.push(mem.dupe(a, u8, text[start..]));
            }
            return out.to_owned_slice();
        }

        /// 分页（对照 easy-query 的 toPageResult）：第 index 页（从 1 数）、每页 size 行，带上不分页时一共几行。
        /// 总数另发一条 COUNT(*)（不要排序；分组、去重、UNION 的包成派生表再数）；查询自己的 take / skip 不算数。聚合查询不能分页
        pub fn page(a: mem.Allocator, conn: *C, q: $Q, index: u64, size: u64) !Page(Q.Row) {
            return page_in(a, conn, q, index, size, null, &.{});
        }

        fn page_in(a: mem.Allocator, conn: *C, q: $Q, index: u64, size: u64, s: ?*const Session, keys: []const DataKey) !Page(Q.Row) {
            if (index == 0 or size == 0) return error.page_out_of_range;
            var csel = try q.plan_count(a);
            const ic = try active(a, s, csel.toggle);
            csel.ic = ic;
            csel.keys = keys; // 确定性加密的列当条件时，值按会话的密钥加密
            const n = try read_sel(a, conn, csel, i64, keys, if (s != null) ic else null);
            const total: u64 = if (n.len > 0) n[0] as u64 else 0;
            if ((index - 1) * size >= total) return .{ .total, .rows = &.{} }; // 超出最后一页：不再查
            return .{ .total, .rows = try fetch_in(a, conn, q.skip((index - 1) * size).take(size), s, keys) };
        }

        // 结果里有 @Encrypted 的列：游标外面包一层，读那几列时先解密（会话上没有那把密钥报 key_missing）；没有就照常
        fn all_decrypted(a: mem.Allocator, conn: *C, r: Rendered, Row: type, items: []const SelectItem, keys: []const DataKey) ![]Row {
            // 一律经包装的游标读：加密的列解密、JSON 列解析（直接交给驱动的话，结构体类型的列在编译期就过不去）
            const cols = mem.alloc(a, ColXform, items.len);
            for it, i in items, [0..) { cols[i] = .{ .enc = it.enc, .json = it.json }; }
            var cur = try conn.cursor(r.sql, r.params);
            defer cur.deinit();
            var dr = Decrypting(C.Rows){ .inner = &cur, .a = a, .cols, .keys };
            var out = List(Row).init(a);
            if (items.len == 1 and items[0].json) { // 只选了一个 JSON 列（select p.settings）：行类型本身是结构体，但它是一列
                while (try cur.next()) out.push(try sql.read_column(Row, &dr, 0));
                return out.to_owned_slice();
            }
            while (try cur.next()) out.push(try decode_row(a, Row, &dr));
            return out.to_owned_slice();
        }

        /// 聚合（同 easy-query 的 count / any / sum / min / max / avg）：直接给值——count、any 是 i64 / bool，sum / min / max 是 ?值（没有行时 null），avg 是 ?f64
        pub fn count(a: mem.Allocator, conn: *C, q: $Q) !i64 {
            return single(a, conn, q.count());
        }

        pub fn any(a: mem.Allocator, conn: *C, q: $Q) !bool {
            return single(a, conn, q.any());
        }

        pub fn sum(a: mem.Allocator, conn: *C, q: $Q) !Opt(Q.Row) {
            return single(a, conn, q.sum());
        }

        pub fn min(a: mem.Allocator, conn: *C, q: $Q) !Opt(Q.Row) {
            return single(a, conn, q.min());
        }

        pub fn max(a: mem.Allocator, conn: *C, q: $Q) !Opt(Q.Row) {
            return single(a, conn, q.max());
        }

        pub fn avg(a: mem.Allocator, conn: *C, q: $Q) !?f64 {
            return single(a, conn, q.avg());
        }

        /// 第一行（只取一行，LIMIT 1；同 easy-query 的 first / firstOrNull），没有是 null
        pub fn first(a: mem.Allocator, conn: *C, q: $Q) !?Q.Row {
            const rows = try to_list(a, conn, q.take(1));
            return if (rows.len > 0) rows[0] else null;
        }

        /// 第一行，没有报 no_rows（同 firstOrThrow / firstNotNull）
        pub fn first_or_error(a: mem.Allocator, conn: *C, q: $Q) !Q.Row {
            return (try first(a, conn, q)) ?? return error.no_rows;
        }

        /// 正好一行（同 single / singleNotNull）：没有报 no_rows，多于一行报 many_rows（LIMIT 2 看有没有第二行）。
        /// 聚合的查询（collect count、q.count()……）本来就一行：照原样跑
        pub fn single(a: mem.Allocator, conn: *C, q: $Q) !Q.Row {
            return only_row(Q.Row, try to_list(a, conn, if (q.tree.agg != .none) q else q.take(2)));
        }

        /// 按主键取一行（同 find / findOrNull；@SoftDelete 已删的不算），没有是 null
        pub fn find(a: mem.Allocator, conn: *C, E: type, key: PkType(E)) !?E {
            return find_in(a, conn, E, key, .{});
        }

        /// 按主键取一行，没有报 no_rows（同 findOrThrow / findNotNull）
        pub fn find_or_error(a: mem.Allocator, conn: *C, E: type, key: PkType(E)) !E {
            return (try find(a, conn, E, key)) ?? return error.no_rows;
        }

        fn find_in(a: mem.Allocator, conn: *C, E: type, key: PkType(E), w: WriteCtx) !?E {
            const sel = try key_select(E, a, key, w);
            const rows = try all_decrypted(a, conn, try select(a, d, sel), E, sel.items, w.keys);
            return if (rows.len > 0) rows[0] else null;
        }

        /// 只渲染、不执行（同 toSQL / ToQueryString）：SQL 和参数；嵌套投影只给主查询那一条
        pub fn to_sql(a: mem.Allocator, q: $Q) !Rendered {
            var sel = try q.plan(a);
            sel.ic = try active(a, null, sel.toggle);
            return select(a, d, sel);
        }

        /// 按结果行的一个字段当键收成表（同 toMap / ToDictionary；同一个键后来的盖掉先来的）：用完 deinit(a)
        pub fn to_map(a: mem.Allocator, conn: *C, q: $Q, comptime key: []const u8) !HashMap(FieldType(Q.Row, key), Q.Row) {
            return map_by(a, Q.Row, try to_list(a, conn, q), key);
        }
    };
}

// single 的判断：0 行 no_rows、多于 1 行 many_rows
fn only_row(Row: type, rows: []Row) !Row {
    if (rows.len == 0) return error.no_rows;
    if (rows.len > 1) return error.many_rows;
    return rows[0];
}

/// 结构体 Row 的字段 name 的类型（fetch_map 的键）
pub fn FieldType(Row: type, comptime name: []const u8) type {
    for f in #fields(Row) {
        if (f.name == name) return f.type;
    }
    #compile_error("fetch_map: the row has no such field");
}

fn map_by(a: mem.Allocator, Row: type, rows: []Row, comptime key: []const u8) HashMap(FieldType(Row, key), Row) {
    var out = HashMap(FieldType(Row, key), Row){};
    for r in rows {
        out.put(a, #field(r, key), r);
    }
    return out;
}

// 主键是不是 @Auto（库里生成）
fn pk_is_auto(E: type) bool {
    for f in #fields(E) {
        if (f.name == pk_field(E)) return #attr(f, Auto) != null;
    }
    return false;
}

// 实体的字段 name 是不是可空的（编译期）
fn field_is_optional(T: type, comptime name: []const u8) bool {
    for f in #fields(T) {
        if (f.name == name) return #type_kind(f.type) == .optional;
    }
    return false;
}

// update_set：select 的行是结构体、每个字段实体里都有
fn set_fields_check(E: type, Row: type) void {
    if (#type_kind(Row) != .struct_) #compile_error("update_set: select the fields to set: select .{ .age = u.age + 1 }");
    for f in #fields(Row) {
        if (!#has_field(E, f.name)) #compile_error("update_set: the entity has no such field");
    }
}

/// 一行一行读的结果（stream 给的）：next() 读下一行并解码（文本拷进 a），没有了是 null；用完 deinit（defer）
pub fn RowStream(Rows: type, Row: type) type {
    return struct {
        a: mem.Allocator,
        cur: Rows,
        cols: []const ColXform,
        keys: []const DataKey,
        single_json: bool, // 只选了一个 JSON 列：行类型本身是结构体，按一列读
        report: ?*const Active = null, // 会话上的读：读完（deinit）时报给拦截器的 on_execute（SQL、参数、读了几行、从开始到读完用了多久）
        r: Rendered = .{ .sql = "", .params = &.{} },
        t0: time.Instant = undefined,
        n: usize = 0,
        failed: ?anyerror = null,

        pub fn next(self: *Self) !?Row {
            const more = self.cur.next() catch |e| {
                self.failed = e;
                return e;
            };
            if (!more) return null;
            self.n += 1;
            var dr = Decrypting(Rows){ .inner = &self.cur, .a = self.a, .cols = self.cols, .keys = self.keys }; // 每一行现做：包装里指着游标，不放进结构体（结构体按值返回，指针会失效）
            if (self.single_json) return try sql.read_column(Row, &dr, 0);
            return try decode_row(self.a, Row, &dr);
        }

        pub fn deinit(self: *Self) void {
            self.cur.deinit();
            if (self.report) |ic| ic.on_execute(&.{ .sql = self.r.sql, .params = self.r.params, .rows = self.n, .elapsed_ns = time.Instant.now().since(self.t0).ns, .failed = self.failed });
        }
    };
}
