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
import std.core.collections.{List, HashMap, Set};
import sql;
import ..sql.dialect.{Dialect};
import ..sql.render.{Rendered, select, returning};
import ..sql.tables.{TableAt, TableMap};
import ..sql.render;
import ..model.meta.{
    Meta, MetaOf, is_sharded, PkType, RelTarget, RelThrough, OwnedRow, owned_field, LinkKey, FieldType, rel_of, RelName,
    KeyOf, key_values, pk_count
};
import ..model.entity.{Field, tag_names};
import .tree.{TreeNode, build_tree};
import .table_request.{TableRequest, TableOptions, TablePage, columns_of, plan_table};
import ..funcs.text.{ColMethods};
import .write.{
    split_where, next_version, insert_select_stmt, fields_by_null, delete_where_plan, update_set_stmt,
    still_same, update_many_stmts, update_only_stmt, update_json_stmt, JsonEdit, UpsertOptions, UpsertSets, SaveOptions,
    Saved,
    LinkOptions, LinksSaved,
    pk_field,
    unlink_stmt, entity_items, WriteCtx, insert_stmts, upsert_stmts, update_stmt, update_where_stmt, delete_plan,
    hard_delete_stmt, delete_where_stmt, row_select, key_select, values_of, pk_columns, update_fields_stmt,
    changed_fields
};
import .nested.{fetch_nested};
import ..sql.plan.{Expr, read_col, SelectItem, Select, Assign, col_ref, col_of, int_lit, bin, keys_cond, Value};
import ..sql.translate.{hook_of, enc_ad, Tree};
import .tx.{TxHooks, TxOptions};
import .source.{
    Cte, Page, Opt, field_names_any, Src, Query, Nested, GroupSrc, GroupSrcs, Levels, LeftQuery, SubPlan, FreeAt,
    Shapes, AllOf, all_of, appended, given_rows, recursive
};
import sql.{value_of};
import .intercept.{Interceptor, Active, Toggle, Values, WriteEvent, ExecEvent, soft_delete_name};
import .crypt.{DataKey, ColXform, Decrypting, EncCol, json_only};
import ..model.attrs.{Auto, Default, Version, Table};
import .decode.{decode_row, decode_keyed, decode_keyed2};
import ..ddl.ddl.{create_table_stmts, drop_table_stmts, create_tables_stmts, drop_tables_stmts};
import ..ddl.sync.{SyncPlan, SyncOptions, DbCol, DbFkCol};
import ..ddl.sync;

pub fn Adapter(C: type, comptime d: Dialect) type {
    return struct {
        pub const dialect = d;

        // 全部结果行（文本字段拷进 a）
        fn all_rendered(a: mem.Allocator, conn: *C, r: Rendered, Row: type) ![]Row {
            return sql.all(a, conn, r.sql, r.params, Row);
        }

        // 没有结果行的语句（insert / update / delete / DDL），给影响的行数和新行的 id
        fn run_rendered(conn: *C, r: Rendered) !sql.Exec {
            return conn.execute(r.sql, r.params);
        }

        /// 会话：拦截器（intercept.bsl：tenant、touch、自己写的）和数据密钥（@Encrypted）都挂在上面，读写都经它
        pub fn session(Sch: type, @arena a: mem.Allocator, conn: *C, opts: SessionOptions = .{}) SessionOf(Sch) {
            return .{
                .a,
                .conn,
                .interceptors = opts.interceptors,
                .keys = opts.keys,
                .max_rows = opts.max_rows,
                .max_packet = opts.max_packet,
                .hard_delete = opts.hard_delete
            };
        }

        /// 会话的类型：Sch 是关系图（query.Schema(…)：db.from(User) 的导航、save / remove 的关系按它找；query.NoSchema 时读实体上的 relations）
        pub fn SessionOf(Sch: type) type {
            return struct {
                const Session = SessionOf(Sch);

                @arena a: mem.Allocator, // 这个会话的分配器：读出来的行、渲染的 SQL 都拷进它（通常是一次请求的 arena）
                conn: *C,
                interceptors: []const Interceptor = &.{},
                keys: []const DataKey = &.{},
                toggle: Toggle = .{},
                tables: []const TableMap = &.{}, // 换的表名、schema（with_table / in_schema / table_link）
                hooks: ?*TxHooks = null, // 在事务里：WriteEvent.after_commit 登记到这里
                max_packet: usize = 0,
                max_rows: u64 = 0, // 护栏（SessionOptions 的说明）
                limit: sql.Limit = .{}, // 每条语句最多跑多久、看着哪个取消的开关（with_timeout / with_canceler）
                writes_off: bool = false, // read_only()：写报 read_only_session
                given: ?[]const []const u8 = null, // insert(E).value(.{ … }) 写了哪几个字段（write.bsl 的 WriteCtx）
                dry: ?*List(Rendered) = null, // dry_run(&out)：写语句记进去、不发
                hard_delete: HardDelete = .allow,

                /// 开事务：返回的 Tx 用 defer 收尾（没提交就回滚），tx.session 是带着这个事务的会话（tx.bsl）
                @also_called("transaction", "start_transaction", "begin_transaction")
                pub fn begin(self: *const Session, opts: TxOptions = .{}) !Tx {
                    const a = self.a;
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

                /// 这个会话之后实体 E 换成另一张结构一样的表（对照 easy-query 的 asTable / asSchema / asTableLink）：查询、导航、子查询、写入、建表都换。
                /// `db.with_table(Blog, .{ .name = "t_blog_2024" })`、`.{ .schema = "hot" }`；只换一处引用的写在源上（from(Blog).as_table(…)）
                pub fn with_table(self: Session, E: type, at: TableAt) Session {
                    return self.mapped(.{ .table = MetaOf(E).get().table, .at });
                }

                /// 每张表都在另一个 schema（MySQL 是另一个库、SQLite 是 ATTACH 进来的库）：按租户分库、归档库
                pub fn in_schema(self: Session, schema: []const u8) Session {
                    return self.mapped(.{ .at = .{ .schema } });
                }

                /// 每张表的名字后面加 @链接（Oracle 的 db link）
                pub fn table_link(self: Session, link: []const u8) Session {
                    return self.mapped(.{ .at = .{ .link } });
                }

                fn mapped(self: Session, m: TableMap) Session {
                    const all = mem.alloc(self.a, TableMap, self.tables.len + 1);
                    for t, i in self.tables, [0..) { all[i] = t; }
                    all[self.tables.len] = m;
                    var s = self;
                    s.tables = all;
                    return s;
                }

                /// 只读的会话（对照 easy-query 的 readonly）：照常查询、开事务，写（insert / update / delete / 按条件写 / sql_exec）报 read_only_session
                pub fn read_only(self: *const Session) Session {
                    var s = self.*;
                    s.writes_off = true;
                    return s;
                }

                /// 只看不写的会话（对照 easy-query 的 toSQL）：insert / update / delete / save 照常写，语句记进 out、不发给数据库，
                /// 都算改了 0 行（别配 expect_rows），拦截器收不到写完的通知；查询照常发。要读回新行的（return_id 这些）报 dry_run_returns_nothing
                ///     var stmts = List(Rendered).init(a);
                ///     _ = try db.dry_run(&stmts).update(Post).entity(p).execute();
                pub fn dry_run(self: *const Session, out: *List(Rendered)) Session {
                    var s = self.*;
                    s.dry = out;
                    return s;
                }

                /// 这个会话之后的每条语句最多跑 ms 毫秒（从发出去到读完；0 是不限）：到了叫数据库停下它、报 timed_out，连接照常能用。
                /// 在事务里报了错，照常回滚（开始、提交、回滚这些不受限制）
                pub fn with_timeout(self: *const Session, ms: u32) Session {
                    var s = self.*;
                    s.limit.within_ms = ms;
                    return s;
                }

                /// 能从别的线程停的会话：`var stop = sql.Canceler{};`，那边 `stop.cancel()` 以后，正在跑的语句在数据库里停下、报 canceled，
                /// 之后的语句不再发出去、也报 canceled（用户关了页面、服务要退出）。stop 要活到不再用这个会话
                pub fn with_canceler(self: *const Session, stop: *const sql.Canceler) Session {
                    var s = self.*;
                    s.limit.canceler = stop;
                    return s;
                }

                /// 最近一次失败时数据库自己的说明（报的错只有编号）；下一条语句之前有效
                pub fn error_message(self: *const Session) []const u8 {
                    return self.conn.error_message();
                }

                // 要跑语句的连接：先告诉它这个会话的限制
                fn armed(self: *const Session) *C {
                    self.conn.set_limit(self.limit);
                    return self.conn;
                }

                /// 换一张关系图（对照 easy-query 的 mount）：同一个连接、事务、拦截器和密钥，关系按 G2 找——
                /// 在事务里 `tx.session.with_schema(query.Merge(Accounts, Content))` 写的也在这个事务里
                pub fn with_schema(self: *const Session, G2: type) SessionOf(G2) {
                    return .{
                        .a = self.a,
                        .conn = self.conn,
                        .interceptors = self.interceptors,
                        .keys = self.keys,
                        .toggle = self.toggle,
                        .tables = self.tables,
                        .hooks = self.hooks,
                        .limit = self.limit,
                        .max_rows = self.max_rows,
                        .max_packet = self.max_packet,
                        .hard_delete = self.hard_delete,
                        .writes_off = self.writes_off,
                        .dry = self.dry
                    };
                }

                /// 链式查询的起点（同 easy-query-ts 的 db.queryable(E)）：`db.from(User).where(|u| => …).order_by(|u| => …).select(|u| => …).to_list()`；
                /// 子句由编译器拼成查询、编译期翻成 SQL 计划（basalt 的 query_chain.bsl），出口接在链后面（Bound）
                @also_called("queryable", "query_of", "table", "select")
                pub fn from(self: *const Session, E: type) From(Src(Sch, E, false, &.{})) {
                    return .{ .s = self.*, .src = .{} };
                }

                /// 一条已经写好的查询值（Query）接上这个会话：出口方法在返回的 Bound 上
                pub fn query(self: *const Session, q: $Q) Bound(Q) {
                    return .{ .s = self.*, .q = q };
                }

                /// 内存里的一串行当一张表用（一行一个结构体，列就是它的字段；起了名字的结构体上面写 @query.Row）：
                /// 补齐没有数据的月份、拿一批外部的编号来对。
                /// 写成 WITH 名字 AS (VALUES …)，值都走参数；一条查询里用几串时名字要不一样
                ///
                ///     const months = db.values("months", &[_]Month{ .{ .at = 1 }, .{ .at = 2 } });
                ///     const rows = try months.left_join(sales, |m, s| => m.at == s.month)
                ///         .select(|m, s| => .{ .at = m.at, .total = if (s) |x| x.total else 0 }).to_list();
                @also_called("rows", "from_rows", "from_list", "from_values", "inline_values", "unnest", "as_queryable")
                pub fn values(self: *const Session, name: []const u8, items: []const $T) Bound(AllOf(Sch, T)) {
                    return self.query(all_of(given_rows(Sch, self.a, name, items)));
                }

                /// 按实体建表（query/ddl/ddl.bsl：列的类型按字段的类型、可空的字段可以是 NULL、@Pk @Auto 是自增主键、索引、值对象）
                pub fn create_table(self: *const Session, E: type) !void {
                    for st in try create_table_stmts(E, self.a, d, self.tables) {
                        _ = try run_rendered(self.armed(), st);
                    }
                }

                /// 建 Schema 里的全部表（按列的先后）；foreign_keys 时多对一 / 一对多的关系写成外键（被引用的表要列在前面）。
                /// 空库用；已经有这些表的（程序第二次起来）报错——那种用 sync_tables：缺哪张表、哪一列就补哪个
                @also_called("create_all")
                pub fn create_tables(self: *const Session, opts: CreateTables = .{}) !void {
                    for st in try create_tables_stmts(Sch, self.a, d, opts.foreign_keys, self.tables) {
                        _ = try run_rendered(self.armed(), st);
                    }
                }

                /// code-first 同步的计划（只算不跑）：没有的表、列，改过名的列；不自动改的差异列在 differences。见 query.sync
                pub fn plan_sync(self: *const Session, opts: SyncOptions = .{}) !SyncPlan {
                    return sync.plan_sync(Sch, self.a, d, opts, TableReader{ .s = self }, self.tables);
                }

                /// 库跟着 Schema 走：没有的表、列建出来，已经一样的什么都不做——程序每次起来调一遍就行。返回做了什么（plan_sync 的计划）
                @also_called("ensure_created", "create_tables_if_not_exists", "migrate")
                @discardable
                pub fn sync_tables(self: *const Session, opts: SyncOptions = .{}) !SyncPlan {
                    const plan = try self.plan_sync(opts);
                    for st in plan.statements { _ = try run_rendered(self.armed(), st); }
                    return plan;
                }

                // plan_sync 读库里的一张表（方言的 columns_sql、indexes_sql 这几条）
                const TableReader = struct {
                    s: *const Session,
                    pub fn columns(self: TableReader, table: []const u8) ![]const DbCol {
                        const Row = struct {
                            name: []const u8,
                            nullable: []const u8,
                            type_name: []const u8,
                            comment: ?[]const u8
                        };
                        const rows = try self.s.sql_query(d.columns_sql, .{table}, Row);
                        const out = mem.alloc(self.s.a, DbCol, rows.len);
                        for r, i in rows, [0..) {
                            out[i] = .{
                                .name = r.name,
                                .nullable = r.nullable == "YES",
                                .type_name = r.type_name,
                                .comment = r.comment ?? ""
                            };
                        }
                        return out;
                    }

                    pub fn comment(self: TableReader, table: []const u8) ![]const u8 {
                        const rows = try self.s.sql_query(d.table_comment_sql, .{table}, ?[]const u8);
                        return if (rows.len > 0) rows[0] ?? "" else "";
                    }

                    pub fn indexes(self: TableReader, table: []const u8) ![]const []const u8 {
                        return self.s.sql_query(d.indexes_sql, .{table}, []const u8);
                    }

                    pub fn foreign_keys(self: TableReader, table: []const u8) ![]const DbFkCol {
                        return self.s.sql_query(d.foreign_keys_sql, .{table}, DbFkCol);
                    }
                };

                /// 删 Schema 里的全部表（倒着删，先删引用别人的）
                pub fn drop_tables(self: *const Session) !void {
                    for st in drop_tables_stmts(Sch, self.a, d, self.tables) { _ = try run_rendered(self.armed(), st); }
                }

                /// 删表（DROP TABLE IF EXISTS）
                pub fn drop_table(self: *const Session, E: type) !void {
                    for st in drop_table_stmts(E, self.a, d, self.tables) { _ = try run_rendered(self.armed(), st); }
                }

                /// 原生 SQL 的查询：text 里的 ? 依次换成 args（值是参数、切片展开、query.Ident 是加引号的标识符），结果解码成 Row
                @also_called("raw", "query_raw", "raw_query", "execute_query", "native_query")
                pub fn sql_query(self: *const Session, text: []const u8, args: $Args, Row: type) ![]Row {
                    return all_rendered(self.a, self.armed(), try render.raw(self.a, d, text, args), Row);
                }

                /// 原生 SQL 的写（没有结果行）：同 sql_query 的写法
                @also_called("execute", "exec", "execute_raw", "run_sql", "execute_sql")
                @discardable
                pub fn sql_exec(self: *const Session, text: []const u8, args: $Args) !sql.Exec {
                    return self.run(try render.raw(self.a, d, text, args));
                }

                /// 渲染好的语句（Rendered）：有结果行的全部读成 Row（文本拷进会话的分配器）
                pub fn all(self: *const Session, r: Rendered, Row: type) ![]Row {
                    return all_rendered(self.a, self.armed(), r, Row);
                }

                /// 渲染好的语句：没有结果行的（insert / update / delete / DDL），给影响的行数和新行的 id
                pub fn run(self: *const Session, r: Rendered) !sql.Exec {
                    if (self.writes_off) return error.read_only_session;
                    if (self.kept(r)) return .{};
                    return run_rendered(self.armed(), r);
                }

                fn active(self: *const Session, a: mem.Allocator, t: Toggle) !*const Active {
                    const x = mem.create(a, Active);
                    x.* = .{ .list = self.interceptors, .toggle = self.toggle.then(t), .tables = self.tables };
                    try x.check();
                    return x;
                }

                // 写入要的：生效的拦截器、密钥，和记下写了什么的地方（WriteEvent.values）
                fn wctx(self: *const Session, a: mem.Allocator, t: Toggle) !WriteCtx {
                    const seen = mem.create(a, List(Values));
                    seen.* = List(Values).init(a);
                    return .{
                        .ic = try self.active(a, t),
                        .keys = self.keys,
                        .seen = seen,
                        .max_packet = self.max_packet,
                        .given = self.given
                    };
                }

                // 有拦截器要改之前的整行：按主键读出来（读不到是空的）
                fn before_of(self: *const Session, a: mem.Allocator, E: type, row: E, w: WriteCtx) ![]const Values {
                    if (!w.ic.!.wants_before()) return &.{};
                    const sel = try row_select(E, a, row, w);
                    const old = try all_decrypted(a, self.armed(), try select(a, d, sel), E, sel.items, self.keys);
                    var out = List(Values).init(a);
                    for r in old { out.push(values_of(E, a, r)); }
                    return out.to_owned_slice();
                }

                // 按条件改之前：条件对上的那些行（拦截器要 wants_before 时才读；同一个条件、同一个事务里先读再改）
                fn before_where(
                    self: *const Session, a: mem.Allocator, E: type, sel: Select, w: WriteCtx
                ) ![]const Values {
                    if (!w.ic.!.wants_before()) return &.{};
                    const meta = MetaOf(E).get();
                    const items = mem.alloc(a, SelectItem, meta.fields.len);
                    for f, i in meta.fields, [0..) {
                        items[i] = .{
                            .expr = read_col(a, sel.from.alias, &f),
                            .enc = if (f.enc_key.len != 0) EncCol{ .key = f.enc_key, .ad = enc_ad(a, meta, &f) }
                                else null,
                            .json = f.json,
                            .array = f.array
                        };
                    }
                    var rsel = sel;
                    rsel.items = items;
                    rsel.lock = .none;
                    rsel.ic = w.ic;
                    rsel.as_kind = .update; // 拦截器的条件按改的语句展开：读到的就是要改的那些行
                    const old = try all_decrypted(a, self.armed(), try select(a, d, rsel), E, rsel.items, self.keys);
                    var out = List(Values).init(a);
                    for r in old { out.push(values_of(E, a, r)); }
                    return out.to_owned_slice();
                }

                // 执行一条写的语句，报给拦截器的 on_execute（SQL、参数、改了几行、用了多久、出错了没有）
                // dry_run 的会话：记下来就行，不发
                fn kept(self: *const Session, r: Rendered) bool {
                    const out = self.dry ?? return false;
                    out.push(r);
                    return true;
                }

                fn exec(self: *const Session, w: WriteCtx, r: Rendered) !sql.Exec {
                    if (self.writes_off) return error.read_only_session;
                    if (self.kept(r)) return .{};
                    const watch = Watch(C).start(self.armed(), w.ic, r);
                    const res = run_rendered(self.conn, r) catch |e| return watch.failed(e);
                    watch.done(res.affected, 0);
                    return res;
                }

                fn event(self: *const Session, w: WriteCtx, ev: WriteEvent) !void {
                    if (self.dry != null) return;
                    var x = ev;
                    x.values = w.seen.!.items;
                    x.hooks = self.hooks;
                    try w.ic.!.after_write(&x);
                }

                /// 按主键取一行（带拦截器的条件、加密的列解密），没有是 null
                @also_called("get_by_id", "find_by_id", "find_by_pk", "find_one", "get")
                pub fn find(self: *const Session, E: type, key: KeyOf(E)) !?E {
                    const a = self.a;
                    const w = try self.wctx(a, .{});
                    return find_in(a, self.armed(), E, key, w);
                }

                /// 按主键取一行，没有报 no_rows
                @also_called("get_one", "find_unique_or_throw", "find_or_fail")
                pub fn find_or_error(self: *const Session, E: type, key: KeyOf(E)) !E {
                    return (try self.find(E, key)) ?? return error.no_rows;
                }

                /// 写实体（同 easy-query-ts 的 db.insert(E) / Java 的 insertable）：`db.insert(User).values(&rows).execute()`、
                /// `.value(row).return_id()`、`.return_entity()`、`.on_conflict(.{ … })`（upsert）；选项都在 Insert 上
                @also_called("add", "create", "insert_into")
                pub fn insert(self: *const Session, E: type) Insert(E) {
                    return .{ .s = self.* };
                }

                /// 按主键改实体（同 db.update(E).entity(row) / updatable）：`db.update(User).entity(row).execute()`、`.entities(&rows)`（批量）、
                /// `.only(&.{ .name })`、`.ignore_version()`；按条件改是 `db.from(User).where(…).set(…)`
                pub fn update(self: *const Session, E: type) Update(E, &.{}) {
                    return .{ .s = self.* };
                }

                /// 按主键删实体（同 db.delete(E).entity(row) / deletable）：`db.delete(User).entity(row).execute()`、`.hard()`；按条件删是 `db.from(User).where(…).delete()`
                pub fn delete(self: *const Session, E: type) Delete(E) {
                    return .{ .s = self.* };
                }

                // ---- 写实体的实现（构建器调；t 是这条语句的拦截器开关）

                fn insert_rows(self: *const Session, E: type, rows: []const E, t: Toggle) !u64 {
                    const a = self.a;
                    const w = try self.wctx(a, t);
                    var n: u64 = 0;
                    for st in try insert_stmts(E, a, d, rows, w) { n += (try self.exec(w, st)).affected; }
                    try self.event(w, .{
                        .kind = .insert,
                        .table = MetaOf(E).get().table,
                        .affected = n,
                        .rows = rows.len
                    });
                    return n;
                }

                fn insert_id(self: *const Session, E: type, row: E, t: Toggle) !PkType(E) {
                    const a = self.a;
                    const w = try self.wctx(a, t);
                    const ids = try self.insert_ids_in(E, &.{row}, w);
                    if (ids.len == 0) return error.no_row_returned;
                    try self.event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = 1, .rows = 1 });
                    return ids[0];
                }

                fn insert_ids(self: *const Session, E: type, rows: []const E, t: Toggle) ![]PkType(E) {
                    const w = try self.wctx(self.a, t);
                    const ids = try self.insert_ids_in(E, rows, w);
                    try self.event(w, .{
                        .kind = .insert, .table = MetaOf(E).get().table, .affected = ids.len, .rows = rows.len
                    });
                    return ids;
                }

                // 插几行，照行的次序给主键：有 RETURNING 的方言让库还回来；没有的从自增列的新值推——一条语句里插的几行是挨着分的
                fn insert_ids_in(self: *const Session, E: type, rows: []const E, w: WriteCtx) ![]PkType(E) {
                    const a = self.a;
                    const meta = MetaOf(E).get();
                    var out = List(PkType(E)).init(a);
                    if (meta.shard != null and rows.len > 1) { // 分了表的按表分开插，次序会乱：一行一条
                        for r in rows { out.append_slice(try self.insert_ids_in(E, &.{r}, w)); }
                        return out.to_owned_slice();
                    }
                    const stmts = try insert_stmts(E, a, d, rows, w);
                    if (C.returning) {
                        if (meta.pk.len != 1) return error.no_single_primary_key;
                        const f = meta.field(meta.pk[0]) ?? return error.no_single_primary_key;
                        const items = [_]SelectItem{.{ .expr = col_ref(f.column) }};
                        for st in stmts { out.append_slice(try self.returned(w, st, PkType(E), &items)); }
                        return out.to_owned_slice();
                    }
                    const pkf = comptime pk_field(E);
                    if (comptime !pk_is_auto(E)) { // 主键是写进去的（不是 @Auto）：就是它
                        for st in stmts { _ = try self.exec(w, st); }
                        for r in rows { out.push(#field(r, pkf)); }
                        return out.to_owned_slice();
                    }
                    var given: usize = 0; // @Auto 但写了值的
                    if (#type_kind(PkType(E)) == .int) { for r in rows { if (#field(r, pkf) != 0) given += 1; } }
                    if (given != 0 and given != rows.len) return error.some_rows_have_ids; // 分不清哪些是库给的
                    for st in stmts {
                        const r = try self.exec(w, st);
                        if (given != 0) continue;
                        if (self.dry != null) return error.dry_run_returns_nothing;
                        const id = r.last_insert_id ?? return error.no_insert_id;
                        const n = r.affected as i64;
                        const first = if (d.first_insert_id) id else id - n + 1;
                        for k in [0..n) { out.push((first + k) as PkType(E)); }
                    }
                    if (given != 0) { for r in rows { out.push(#field(r, pkf)); } }
                    return out.to_owned_slice();
                }

                // 写并把动到的行读回来（RETURNING items）：和 exec 一样看只读、限时，报给拦截器的 on_execute
                fn returned(
                    self: *const Session, w: WriteCtx, r0: Rendered, Row: type, items: []const SelectItem
                ) ![]Row {
                    if (self.writes_off) return error.read_only_session;
                    const r = try returning(self.a, d, r0, items);
                    if (self.kept(r)) return error.dry_run_returns_nothing;
                    const watch = Watch(C).start(self.armed(), w.ic, r);
                    const rows = all_decrypted(
                        self.a, self.conn, r, Row, items, self.keys
                    ) catch |e| return watch.failed(e);
                    watch.done(0, rows.len);
                    return rows;
                }

                // 插一行、读回整行（库里的默认值、@Default 的值、自增的主键；加密的列解密）
                fn insert_entity(self: *const Session, E: type, row: E, t: Toggle) !E {
                    const a = self.a;
                    const w = try self.wctx(a, t);
                    const ids = try self.insert_ids_in(E, &.{row}, w);
                    if (ids.len == 0) return error.no_row_returned;
                    const id = ids[0];
                    try self.event(w, .{ .kind = .insert, .table = MetaOf(E).get().table, .affected = 1, .rows = 1 });
                    return reload(a, self.armed(), E, id, w);
                }

                /// 存一个父行和它一个一对多（一对一：最多一行）关系的子行（对照 easy-query-ts 的 db.save）：
                /// 父行的 @Auto 主键是 0 就插（读回主键），不然按主键改（没改到行就插）；子行的外键写成父行的键，按 opts.key（默认主键）对上库里已有的——
                /// 对上的改、没对上的插，库里有、列表里没有的按 opts.removed 处理。不在事务里时自己开一个：哪一步出错整个回滚
                pub fn save(
                    self: *const Session, P: type, parent: P, comptime which: RelName(Sch, P),
                    children: []const RelTarget(Sch, P, #tag_name(which)), comptime opts: SaveOptions
                ) !Saved(P, RelTarget(Sch, P, #tag_name(which))) {
                    return try self.save_named(P, parent, #tag_name(which), children, opts);
                }

                fn save_named(
                    self: *const Session, P: type, parent: P, comptime rel: []const u8,
                    children: []const RelTarget(Sch, P, rel), comptime opts: SaveOptions
                ) !Saved(P, RelTarget(Sch, P, rel)) {
                    if (self.hooks == null) {
                        var tx = try self.begin(.{});
                        defer tx.rollback();
                        const r = try tx.session.save_named(P, parent, rel, children, opts);
                        try tx.commit();
                        return r;
                    }
                    const ppk = comptime pk_field(P);
                    // 父行
                    var p = parent;
                    var is_new = false;
                    if (#type_kind(#TypeOf(#field(p, ppk))) == .int) is_new = #field(p, ppk) == 0;
                    if (is_new) {
                        p = try self.insert_entity(P, p, .{});
                    } else if (try self.update_row(P, p, .{}, null, false) == 0) {
                        _ = try self.insert_rows(P, &.{p}, .{});
                    }
                    return .{ .parent = p, .children = try self.sync_children(P, p, rel, children, opts) };
                }

                /// 只存子行、不动父行（save 的后一半）：父行按主键 key 从库里读（没有是 no_rows），子行的外键写成它的键——关系的 from 不是主键时取那一列的值；
                /// 对上、插、删的规矩同 save
                pub fn save_children(
                    self: *const Session, P: type, key: KeyOf(P), comptime which: RelName(Sch, P),
                    children: []const RelTarget(Sch, P, #tag_name(which)), comptime opts: SaveOptions
                ) ![]RelTarget(Sch, P, #tag_name(which)) {
                    if (self.hooks == null) {
                        var tx = try self.begin(.{});
                        defer tx.rollback();
                        const r = try tx.session.save_children(P, key, which, children, opts);
                        try tx.commit();
                        return r;
                    }
                    return try self.sync_children(P, try self.find_or_error(P, key), #tag_name(which), children, opts);
                }

                // 父行 parent 在 rel 上的子行改成 children（在事务里调）
                fn sync_children(
                    self: *const Session, P: type, parent: P, comptime rel: []const u8,
                    children: []const RelTarget(Sch, P, rel), comptime opts: SaveOptions
                ) ![]RelTarget(Sch, P, rel) {
                    const a = self.a;
                    const Child = RelTarget(Sch, P, rel);
                    comptime {
                        if (rel_of(Sch, P, rel).kind == .many_to_many)
                            #compile_error("save: a many_to_many relation has a link table: save the targets, then db.save_links");
                        // 移除的子行写 NULL：外键要可空（不然只能 keep / delete，不替你猜）
                        if (opts.removed == .unlink
                                and !field_is_optional(RelTarget(Sch, P, rel), owned_field(Sch, P, rel)))
                            #compile_error("save: removed = .unlink writes NULL into the foreign key, but it can't be null; use .keep or .delete");
                    }
                    const fk = comptime owned_field(Sch, P, rel);
                    if (comptime (rel_of(Sch, P, rel).kind == .has_one)) {
                        if (children.len > 1) return error.many_rows;
                    }
                    const ppk = comptime pk_field(P);
                    const pkey = comptime if (rel_of(Sch, P, rel).from.len == 1) rel_of(Sch, P, rel).from[0] else ppk;
                    const cpk = comptime pk_field(Child);
                    const key = comptime if (opts.key.len != 0) opts.key else cpk;
                    const parent_key = #field(parent, pkey);
                    const w = try self.wctx(a, .{});
                    const existing = try self.owned_rows(Child, fk, parent_key, w); // 库里已有的子行
                    const used = mem.alloc(a, bool, existing.len);
                    for *u in used { u.* = false; }
                    var out = List(Child).init(a);
                    for c in children {
                        var x = c;
                        #field(x, fk) = parent_key;
                        var hit: ?usize = null;
                        var keyed = true;
                        if (comptime key == cpk) {
                            if (#type_kind(#TypeOf(#field(x, cpk))) == .int) keyed = #field(x, cpk) != 0;
                        } // 0：主键让库里生成
                        if (keyed) { // 同一个键给了两行：留哪一行说不清
                            for o in out.items {
                                if (#field(o, key) == #field(x, key)) return error.duplicate_save_key;
                            }
                        }
                        for e, i in existing, [0..) {
                            if (!used[i] and #field(e, key) == #field(x, key)) {
                                hit = i;
                                break;
                            }
                        }
                        if (hit) |i| {
                            used[i] = true;
                            #field(x, cpk) = #field(existing[i], cpk); // 按业务键对上的：用库里那行的主键改
                            _ = try self.update_row(Child, x, .{}, null, false);
                            out.push(x);
                        } else {
                            if (comptime (key == cpk and pk_count(Child) == 1
                                and (opts.adopt or #type_kind(PkType(Child)) == .int))) {
                                if (keyed and try self.find(Child, #field(x, cpk)) != null) {
                                    if (!opts.adopt) return error.owned_by_another;
                                    _ = try self.update_row(Child, x, .{}, null, false);
                                    out.push(x);
                                    continue;
                                }
                            }
                            if (#type_kind(#TypeOf(#field(x, cpk))) == .int and #field(x, cpk) != 0 and key != cpk)
                                #field(x, cpk) = 0; // 业务键没对上：当新行插（主键让库里生成）
                            out.push(try self.insert_entity(Child, x, .{}));
                        }
                    }
                    for e, i in existing, [0..) {
                        if (used[i]) continue;
                        switch (opts.removed) {
                            .keep => {},
                            .delete => _ = try self.delete_row(Child, e, .{}, false),
                            .unlink => _ = (try self.exec(w, try unlink_stmt(Child, a, d, fk, e, w))).affected,
                        }
                    }
                    return out.to_owned_slice();
                }

                // 表 C 里 field 列是 key 的行
                fn owned_rows(self: *const Session, C: type, comptime field: []const u8, key: $K, w: WriteCtx) ![]C {
                    const a = self.a;
                    const meta = MetaOf(C).get();
                    const column = (meta.field(field) ?? return error.no_such_field).column;
                    const sel = Select{
                        .items = entity_items(a, meta),
                        .from = .{ .name = meta.table, .of = meta },
                        .where = bin(
                            a, .and_, bin(a, .eq, col_ref(column), .{ .value = value_of(key) }), hook_of(a, meta, "")
                        ),
                        .ic = w.ic
                    };
                    return all_decrypted(a, self.armed(), try select(a, d, sel), C, sel.items, self.keys);
                }

                /// 多对多：把主键是 key 的行连到 targets（目标在中间表里的键）：没连着的往中间表插一行，连着的不动，
                /// 不在 targets 里的按 opts.removed 留着（默认）或者断开。目标的行自己先存好；这一行不在是 no_rows
                pub fn save_links(
                    self: *const Session, P: type, key: KeyOf(P), comptime which: RelName(Sch, P),
                    targets: []const LinkKey(Sch, P, #tag_name(which)), comptime opts: LinkOptions
                ) !LinksSaved {
                    if (self.hooks == null) {
                        var tx = try self.begin(.{});
                        defer tx.rollback();
                        const r = try tx.session.save_links(P, key, which, targets, opts);
                        try tx.commit();
                        return r;
                    }
                    const rel = #tag_name(which);
                    const Link = RelThrough(Sch, P, rel);
                    const mine = comptime owned_field(Sch, P, rel);
                    const theirs = comptime rel_of(Sch, P, rel).through_to[0];
                    const pkey = comptime if (rel_of(Sch, P, rel).from.len == 1) rel_of(Sch, P, rel).from[0]
                        else pk_field(P);
                    comptime {
                        if (opts.removed == .unlink)
                            #compile_error("save_links: removed is .keep or .delete (which deletes the link row)");
                        for f in #fields(Link) {
                            const made = f.name == mine or f.name == theirs or #type_kind(f.type) == .optional
                                or #attr(f, Auto) != null or #attr(f, Default) != null;
                            if (!made)
                                #compile_error("save_links: the link table's column '"
                                    ++ f.name
                                    ++ "' needs a value; save the link rows through a has_many relation to it");
                        }
                    }
                    const parent_key = #field(try self.find_or_error(P, key), pkey);
                    const linked = try self.owned_rows(Link, mine, parent_key, try self.wctx(self.a, .{}));
                    var fresh = List(Link).init(self.a);
                    defer fresh.deinit();
                    for t in targets {
                        var known = false;
                        for x in linked { known = known or #field(x, theirs) == t; }
                        for x in fresh.items { known = known or #field(x, theirs) == t; }
                        if (known) continue;
                        var x: Link = undefined;
                        for f in #fields(Link) {
                            #field(x, f.name) = if (comptime f.name == mine) parent_key
                                else if (comptime f.name == theirs) t
                                else if (comptime #type_kind(f.type) == .optional) null
                                else #zero(f.type);
                        }
                        fresh.push(x);
                    }
                    var done = LinksSaved{};
                    if (fresh.items.len != 0) {
                        var s = self.*; // 两个外键以外的没写：有 default 的补上
                        s.given = &.{ mine, theirs };
                        done.added = try s.insert_rows(Link, fresh.items, .{});
                    }
                    if (comptime opts.removed == .delete) {
                        for x in linked {
                            var kept = false;
                            for t in targets { kept = kept or #field(x, theirs) == t; }
                            if (!kept) done.removed += try self.delete_row(Link, x, .{}, false);
                        }
                    }
                    return done;
                }

                /// 删一行和它拥有的子行（对照 easy-query 的 remove(E, key, { include })）：owned 里列的关系的子行（多对多的是中间表的行）先按外键删
                /// （@SoftDelete 的照常是逻辑删除），再删这一行；这一行不在给 false。不在事务里时自己开一个：哪一步出错整个回滚
                pub fn remove(
                    self: *const Session, E: type, key: KeyOf(E), comptime owned: []const RelName(Sch, E)
                ) !bool {
                    return try self.remove_named(E, key, comptime tag_names(owned));
                }

                fn remove_named(
                    self: *const Session, E: type, key: KeyOf(E), comptime owned: []const []const u8
                ) !bool {
                    const a = self.a;
                    if (self.hooks == null) {
                        var tx = try self.begin(.{});
                        defer tx.rollback();
                        const r = try tx.session.remove_named(E, key, owned);
                        try tx.commit();
                        return r;
                    }
                    const meta = MetaOf(E).get();
                    const w = try self.wctx(a, .{});
                    const kc = keys_cond(
                        a,
                        "",
                        try pk_columns(a, meta),
                        mem.dupe(a, []const Value, &.{key_values(E, a, key)})
                    );
                    const sel = Select{
                        .items = entity_items(a, meta),
                        .from = .{ .name = meta.table, .of = meta },
                        .where = bin(a, .and_, kc, hook_of(a, meta, "")),
                        .ic = w.ic
                    };
                    const rows = try all_decrypted(a, self.armed(), try select(a, d, sel), E, sel.items, self.keys);
                    if (rows.len == 0) return false;
                    for rel in comptime owned {
                        const Child = OwnedRow(Sch, E, rel);
                        const cmeta = MetaOf(Child).get();
                        const fk_col = (cmeta.field(comptime owned_field(
                            Sch, E, rel
                        )) ?? return error.no_such_field).column;
                        const pkey = comptime if (rel_of(Sch, E, rel).from.len == 1) rel_of(Sch, E, rel).from[0]
                            else pk_field(E);
                        const csel = Select{
                            .items = &.{},
                            .from = .{ .name = cmeta.table, .of = cmeta },
                            .where = bin(a, .eq, col_ref(fk_col), .{ .value = value_of(#field(rows[0], pkey)) }),
                            .ic = w.ic
                        };
                        var n: u64 = 0;
                        for one in split_where(a, csel, w) {
                            n += (try self.exec(w, try delete_where_stmt(a, d, cmeta, one, w))).affected;
                        }
                        try self.event(w, .{ .kind = .delete, .table = cmeta.table, .affected = n });
                    }
                    _ = try self.delete_row(E, rows[0], .{}, false);
                    return true;
                }

                fn upsert_rows(
                    self: *const Session, E: type, rows: []const E, opts: UpsertOptions, t: Toggle,
                    how: ?UpsertSets = null
                ) !u64 {
                    const a = self.a;
                    const w = try self.wctx(a, t);
                    var n: u64 = 0;
                    for st in try upsert_stmts(E, a, d, rows, w, opts, how) { n += (try self.exec(w, st)).affected; }
                    try self.event(w, .{
                        .kind = .insert,
                        .table = MetaOf(E).get().table,
                        .affected = n,
                        .rows = rows.len
                    });
                    return n;
                }

                // 按主键改一行；ignore_version：不带版本条件、版本列不动（对照 easy-query 的 ignoreVersion：管理员强改、数据修复）
                fn update_row(
                    self: *const Session, E: type, row: E, t: Toggle, also: ?Expr, ignore_version: bool
                ) !u64 {
                    const a = self.a;
                    var w = try self.wctx(a, t);
                    w.also = also;
                    w.ignore_version = ignore_version;
                    const before = try self.before_of(a, E, row, w);
                    const n = (try self.exec(w, try update_stmt(E, a, d, row, w))).affected;
                    try self.event(w, .{
                        .kind = .update,
                        .table = MetaOf(E).get().table,
                        .affected = n,
                        .before = before
                    });
                    return n;
                }

                // 按主键只改这几个字段（update_only_stmt）
                fn update_fields(
                    self: *const Session, E: type, row: E, comptime fields: []const []const u8, t: Toggle, also: ?Expr
                ) !u64 {
                    const a = self.a;
                    var w = try self.wctx(a, t);
                    w.also = also;
                    const n = (try self.exec(w, try update_only_stmt(E, a, d, row, fields, w))).affected;
                    try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n });
                    return n;
                }

                fn update_picked(
                    self: *const Session, E: type, row: E, names: []const []const u8, t: Toggle, also: ?Expr
                ) !u64 {
                    const a = self.a;
                    var w = try self.wctx(a, t);
                    w.also = also;
                    const n = (try self.exec(w, try update_fields_stmt(E, a, d, row, names, w))).affected;
                    try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n });
                    return n;
                }

                // 按主键批量改（同一组列合成一条 CASE … WHEN 的语句；有 @Version 的一行一条）
                fn update_rows(self: *const Session, E: type, rows: []const E, t: Toggle) !u64 {
                    const a = self.a;
                    const w = try self.wctx(a, t);
                    var n: u64 = 0;
                    for st in try update_many_stmts(E, a, d, rows, w) { n += (try self.exec(w, st)).affected; }
                    try self.event(w, .{ .kind = .update, .table = MetaOf(E).get().table, .affected = n });
                    return n;
                }

                // 按主键删一行：@SoftDelete 的是标记删除；hard 时真删
                fn delete_row(self: *const Session, E: type, row: E, t: Toggle, hard: bool) !u64 {
                    const a = self.a;
                    const w = try self.wctx(a, t);
                    const before = try self.before_of(a, E, row, w);
                    if (hard) {
                        const n = (try self.exec(w, try hard_delete_stmt(E, a, d, row, w))).affected;
                        try self.event(w, .{
                            .kind = .delete,
                            .table = MetaOf(E).get().table,
                            .affected = n,
                            .before = before
                        });
                        return n;
                    }
                    const dp = try delete_plan(E, a, d, row, w);
                    const n = (try self.exec(w, dp.r)).affected;
                    try self.event(w, .{
                        .kind = .delete,
                        .table = MetaOf(E).get().table,
                        .affected = n,
                        .soft = dp.soft,
                        .before = before
                    });
                    return n;
                }

                /// 读的出口要的：会话上的拦截器和开关
                fn reads(self: *const Session) Reads {
                    return .{
                        .interceptors = self.interceptors,
                        .toggle = self.toggle,
                        .keys = self.keys,
                        .tables = self.tables,
                        .in_tx = self.hooks != null
                    };
                }

                /// db.from(E) 给的：链式查询的数据源（带着会话）。编译器在它上面认 Entity / run_query（同 query.Source），
                /// 翻译时调的 param / rel / shape / left / nest / group_by 这些转给里面的源；run_query 给带着会话的 Bound
                pub fn From(S: type) type {
                    return struct {
                        s: Session,
                        src: S,

                        pub const Entity = S.Entity;
                        pub const Methods = ColMethods;
                        pub const Base = S.Base;
                        pub const Schema = S.Schema;
                        pub const skips = S.skips;
                        pub const optional = S.optional;

                        pub fn meta() *const Meta {
                            return S.meta();
                        }

                        /// 这张表上关掉一个拦截器（只在这条查询的这个源上）
                        pub fn skipping(self: From(S), comptime name: []const u8) From(Src(
                            S.Schema, S.Base, S.optional, comptime appended(S.skips, name)
                        )) {
                            return .{ .s = self.s, .src = self.src.skipping(name) };
                        }

                        pub fn own_table(self: From(S)) FreeAt {
                            return self.src.own_table();
                        }

                        /// 只这一处引用换表名、schema、@链接、加提示：说明在 Src（query/run/source.bsl）
                        pub fn as_table(self: From(S), name: []const u8) From(S) {
                            return .{ .s = self.s, .src = self.src.as_table(name) };
                        }

                        /// 读一段原生 SQL 的结果：`db.from(Blog).of_sql("select * from t_blog where star > ?", .{5 as i32}).where(…)`
                        pub fn of_sql(self: From(S), text: []const u8, args: $Args) From(S) {
                            return .{ .s = self.s, .src = self.src.of_sql(self.s.a, text, args) };
                        }

                        pub fn in_schema(self: From(S), schema: []const u8) From(S) {
                            return .{ .s = self.s, .src = self.src.in_schema(schema) };
                        }

                        pub fn table_link(self: From(S), link: []const u8) From(S) {
                            return .{ .s = self.s, .src = self.src.table_link(link) };
                        }

                        pub fn table_hint(self: From(S), comptime hint: []const u8) From(S) {
                            return .{ .s = self.s, .src = self.src.table_hint(hint) };
                        }

                        pub fn left(self: From(S)) From(Src(S.Schema, S.Base, true, S.skips)) {
                            return .{ .s = self.s, .src = self.src.left() };
                        }

                        pub fn rel(self: From(S), comptime name: []const u8) Src(
                            S.Schema,
                            RelTarget(S.Schema, S.Base, name),
                            false,
                            &.{}
                        ) {
                            return self.src.rel(name);
                        }

                        pub fn shape(self: From(S)) Shapes(Entity) {
                            return self.src.shape();
                        }

                        pub fn nest(self: From(S), f: Fn(Entity) $R) Nested(R, S.Base) {
                            return self.src.nest(f);
                        }

                        pub fn grouped_by(self: From(S), f: Fn(Entity) $K) Grouped(GroupSrc(S.Schema, S.Base, K)) {
                            return .{ .s = self.s, .src = self.src.grouped_by(f) };
                        }

                        // join 以后的 group_by
                        pub fn group_join(
                            self: From(S), joins: *const $J, f: $F
                        ) Grouped(GroupSrcs(S.Schema, S.Base, S, J, #return_type(F))) {
                            return .{ .s = self.s, .src = self.src.group_join(joins, f) };
                        }

                        pub fn param(self: From(S), v: $T) Value {
                            return self.src.param(v);
                        }

                        pub fn run_query(
                            self: From(S),
                            comptime tree: Tree,
                            params: []const Value,
                            f: Fn(Entity) $R,
                            subs: []const SubPlan = &.{},
                            frees: []const FreeAt = &.{}
                        ) Bound(Query(S.Schema, R, S.Base)) {
                            return .{ .s = self.s, .q = self.src.run_query(tree, params, f, subs, frees) };
                        }

                        pub fn run_join(
                            self: From(S),
                            comptime tree: Tree,
                            params: []const Value,
                            joins: *const $J,
                            f: $F,
                            subs: []const SubPlan = &.{},
                            frees: []const FreeAt = &.{}
                        ) Bound(Query(S.Schema, #return_type(F), S.Base)) {
                            return .{ .s = self.s, .q = self.src.run_join(tree, params, joins, f, subs, frees) };
                        }
                    };
                }

                /// From.grouped_by 给的：分组以后的源（编译器翻 group_by 以后的子句时用），run_query 给带着会话的 Bound
                pub fn Grouped(G: type) type {
                    return struct {
                        s: Session,
                        src: G,

                        pub const Entity = G.Entity;
                        pub const Methods = ColMethods;

                        pub fn meta() *const Meta {
                            return G.meta();
                        }

                        pub fn param(self: Grouped(G), v: $T) Value {
                            return self.src.param(v);
                        }

                        pub fn run_query(
                            self: Grouped(G), comptime tree: Tree, params: []const Value, f: Fn(Entity) $R
                        ) Bound(Query(G.Schema, R, G.Base)) {
                            return .{ .s = self.s, .q = self.src.run_query(tree, params, f) };
                        }
                    };
                }

                /// 会话上的一条查询（链式查询、Session.query 给的）：会话的一份拷贝和查询本身，按值传，所以能连着写 `db.from(User).where(…).to_list()`。
                /// 读的出口（同 easy-query 的 toList / firstOrNull / singleOrNull / count / any / sum / toPageResult / toMap / toSQL）和按条件写的出口
                /// （同 EF Core 的 ExecuteDelete / ExecuteUpdate：delete、update、set、update_json）。读到的行、渲染的 SQL 都拷进会话的分配器
                pub fn Bound(Q: type) type {
                    if (#type_kind(Q) != .struct_ or !#has_decl(Q, "Row"))
                        #compile_error("db.query takes a query value (db.from(User).where(…), kept in a variable); SQL text is db.sql_query(text, .{ args… }, Row)");
                    return struct {
                        s: Session,
                        q: Q,
                        expect: ?u64 = null, // expect_rows(n)：按条件写改到的行数不是 n 报 unexpected_rows
                        keep_version: bool = false, // ignore_version()
                        version: ?Value = null, // with_version(v)：按条件改时带上版本条件、写下一个版本

                        /// 按条件改带乐观锁（对照 easy-query 的 withVersion）：条件加上 版本列 = v，版本列写下一个版本；一行都没改到报 optimistic_lock_failed
                        pub fn with_version(self: Bound(Q), v: VersionType(Q.Target)) Bound(Q) {
                            var b = self;
                            b.version = value_of(v);
                            return b;
                        }

                        /// 按条件改时不管乐观锁：版本列不动（默认照样换下一个版本，拿着旧版本的人就改不到了）
                        pub fn ignore_version(self: Bound(Q)) Bound(Q) {
                            var b = self;
                            b.version = null;
                            b.keep_version = true;
                            return b;
                        }

                        // with_version：计划的条件加上版本、写入时版本列写下一个
                        fn versioned(self: Bound(Q), sel: *Select, w: *WriteCtx) !void {
                            w.ignore_version = self.keep_version;
                            const v = self.version ?? return;
                            const meta = MetaOf(Q.Target).get();
                            if (meta.version < 0) return error.no_version_column;
                            const vc = bin(
                                self.s.a,
                                .eq,
                                col_of(sel.from.alias, meta.fields[meta.version as usize].column),
                                .{ .value = v }
                            );
                            sel.where = if (sel.where) |x| bin(self.s.a, .and_, x, vc) else vc;
                            w.version_to = next_version(Q.Target, v);
                        }

                        fn lock_checked(self: Bound(Q), n: u64) !u64 {
                            if (self.version != null and n == 0) return error.optimistic_lock_failed;
                            return expected(self.expect, n);
                        }

                        // ---- 存下来的查询接着写链（const q = db.from(Post).where(…); q.where(…)）：编译器看到 Entity 和 run_query，把它当派生表

                        pub const Entity = Q.Entity;
                        pub const Methods = ColMethods;
                        pub const Row = Q.Row;
                        pub const Schema = Q.Schema;
                        pub const skips = Q.skips;

                        pub fn meta() *const Meta {
                            return Q.meta();
                        }

                        pub fn param(self: Bound(Q), v: $T) Value {
                            return self.q.param(v);
                        }

                        pub fn rel(self: Bound(Q), comptime name: []const u8) Src(
                            Q.Schema,
                            RelTarget(Q.Schema, Q.Row, name),
                            false,
                            &.{}
                        ) {
                            return self.q.rel(name);
                        }

                        /// left join 进来时（编译器包一下）：当派生表连
                        pub fn left(self: Bound(Q)) LeftQuery(Bound(Q)) {
                            return .{ .q = self };
                        }

                        pub fn grouped_by(self: Bound(Q), f: Fn(Entity) $K) Grouped(GroupSrc(Q.Schema, Q.Row, K)) {
                            var src = self.q.grouped_by(f);
                            src.sub = self.as_sub();
                            return .{ .s = self.s, .src };
                        }

                        pub fn group_join(
                            self: Bound(Q), joins: *const $J, f: $F
                        ) Grouped(GroupSrcs(Q.Schema, Q.Row, Q, J, #return_type(F))) {
                            var src = self.q.group_join(joins, f);
                            src.sub = self.as_sub();
                            return .{ .s = self.s, .src };
                        }

                        pub fn run_query(
                            self: Bound(Q),
                            comptime tree: Tree,
                            params: []const Value,
                            f: Fn(Entity) $R,
                            subs: []const SubPlan = &.{},
                            frees: []const FreeAt = &.{}
                        ) Bound(Query(Q.Schema, R, Q.Row)) {
                            var q = self.q.run_query(tree, params, f, subs, frees);
                            q.sub = self.as_sub(); // 内层带着 UNION、自己的源也是查询的，在这里当场计划好
                            return .{ .s = self.s, .q };
                        }

                        pub fn run_join(
                            self: Bound(Q),
                            comptime tree: Tree,
                            params: []const Value,
                            joins: *const $J,
                            f: $F,
                            subs: []const SubPlan = &.{},
                            frees: []const FreeAt = &.{}
                        ) Bound(Query(Q.Schema, #return_type(F), Q.Row)) {
                            var q = self.q.run_join(tree, params, joins, f, subs, frees);
                            q.sub = self.as_sub();
                            return .{ .s = self.s, .q };
                        }

                        // ---- 运行时的修饰（转给查询值；子句由编译器拼好了，这些接在后面）
                        fn with_q(self: Bound(Q), q: Q) Bound(Q) {
                            var b = self;
                            b.q = q;
                            return b;
                        }

                        /// 按主键筛（对照 easy-query 的 whereKey / whereKeys）：复合主键给 .{ .tenant_id = …, .id = … }；一组主键是 IN（复合的是 OR），空的一行都不匹配
                        pub fn where_key(self: Bound(Q), key: KeyOf(Q.Target)) Bound(Q) {
                            return self.with_q(self.q.where_key(self.s.a, key));
                        }

                        pub fn where_keys(self: Bound(Q), keys: []const KeyOf(Q.Target)) Bound(Q) {
                            return self.with_q(self.q.where_keys(self.s.a, keys));
                        }

                        /// 按键填充一对多（对照 easy-query 的 fillMany）：收齐 parents 的 pkey，这条查询按 key IN (…) 读一次，按 key 分给每个父行——
                        /// 结果和 parents 一一对齐（没有的是空切片），子行的次序照查询的 order_by。不要求声明关系，查询可以是别的库的会话；
                        /// 查询的行要带着 key 这个字段（select 了投影的要选上它），不能带 take（分到每个父行以前就截了）
                        pub fn fill_many(
                            self: Bound(Q), comptime key: Field(Q.Target), parents: []const $P, comptime pkey: Field(P)
                        ) ![][]Q.Row {
                            const k = #tag_name(key);
                            const rows = try self.fill_rows(k, parents, #tag_name(pkey));
                            const out = mem.alloc(self.s.a, []Q.Row, parents.len);
                            var lists = mem.alloc(self.s.a, List(Q.Row), rows.index.len());
                            for *l in lists { l.* = List(Q.Row).init(self.s.a); }
                            for r in rows.rows {
                                if (key_base(#field(r, k))) |rk| {
                                    if (rows.index.get(rk)) |i| lists[i].push(r);
                                }
                            }
                            for p, i in parents, [0..) {
                                const at = if (key_base(#field(p, #tag_name(pkey)))) |pk| rows.index.get(pk) else null;
                                out[i] = if (at) |j| lists[j].items else &.{};
                            }
                            return out;
                        }

                        /// 按键填充一对一 / 多对一（fillOne）：同 fill_many，每个父行一行或 null（有几行取第一行）
                        pub fn fill_one(
                            self: Bound(Q), comptime key: Field(Q.Target), parents: []const $P, comptime pkey: Field(P)
                        ) ![]?Q.Row {
                            const many = try self.fill_many(key, parents, pkey);
                            const out = mem.alloc(self.s.a, ?Q.Row, parents.len);
                            for m, i in many, [0..) { out[i] = if (m.len > 0) m[0] else null; }
                            return out;
                        }

                        // fill_many 的读：父行的键去重（顺带记下每个键的序号），按 IN 读一次
                        fn fill_rows(
                            self: Bound(Q), comptime k: []const u8, parents: []const $P, comptime pk: []const u8
                        ) !FillRows(Q.Row, KeyBase(FieldType(P, pk))) {
                            if (!#has_field(Q.Row, k))
                                #compile_error("fill_many / fill_one: the query's rows need the key field '"
                                    ++ k
                                    ++ "' (select it in the projection)");
                            if (self.q.tree.limit != null) return error.fill_with_take;
                            const K = KeyBase(FieldType(P, pk));
                            var index: HashMap(K, usize) = .{};
                            var vals = List(sql.Value).init(self.s.a);
                            defer vals.deinit(); // where_in 拷了一份
                            for p in parents {
                                const v = key_base(#field(p, pk)) ?? continue;
                                if (index.contains(v)) continue;
                                index.put(self.s.a, v, index.len());
                                vals.push(value_of(v));
                            }
                            if (vals.items.len == 0) return .{ .rows = &.{}, .index };
                            const rows = try self.with_q(self.q.where_in(self.s.a, k, vals.items)).to_list();
                            return .{ .rows, .index };
                        }

                        /// 某个节点的全部下级（对照 easy-query 的 descendantsOf，递归 CTE）：含它自己；之后照常 where、select、to_tree
                        pub fn descendants_of(
                            self: Bound(Q), comptime key: Field(Q.Target), comptime parent: Field(Q.Target), at: $K
                        ) Bound(Q) {
                            return self.with_q(self.q.descendants_of(#tag_name(key), #tag_name(parent), at, true));
                        }

                        /// 某个节点的全部上级（ancestorsOf）：含它自己
                        pub fn ancestors_of(
                            self: Bound(Q), comptime key: Field(Q.Target), comptime parent: Field(Q.Target), at: $K
                        ) Bound(Q) {
                            return self.with_q(self.q.ancestors_of(#tag_name(key), #tag_name(parent), at, true));
                        }

                        /// 前面的条件挑出来的那些行，连着它们的全部下级（对照 easy-query 的 asTreeCTE）：
                        /// `db.from(Dept).where(|d| => d.name == "研发").with_descendants(.id, .parent_id).to_list()`；只要两层写
                        /// `.with_descendants(.id, .parent_id, .{ .levels = 2 })`。条件只管从哪些行出发；数据里可能成环时写 levels
                        @also_called("subtree", "with_children", "connect_by", "tree_of", "as_tree_cte")
                        pub fn with_descendants(
                            self: Bound(Q),
                            comptime key: Field(Q.Target),
                            comptime parent: Field(Q.Target),
                            how: Levels = .{}
                        ) Bound(Q) {
                            return self.with_q(self.q.with_tree(
                                #tag_name(key), #tag_name(parent), true, how.levels, null
                            ));
                        }

                        /// 同 with_descendants，往下走时只走进 inside 挑得出的行（挑不出的那一行和它下面的都不要；对照 asTreeCTE 的
                        /// setChildFilter）：`roots.with_descendants_in(db.from(Dept).where(|d| => !d.closed), .id, .parent_id, .{})`。起点不受它管
                        pub fn with_descendants_in(
                            self: Bound(Q), inside: $B, comptime key: Field(Q.Target),
                            comptime parent: Field(Q.Target), how: Levels = .{}
                        ) Bound(Q) {
                            const step = mem.create(self.s.a, SubPlan);
                            step.* = inside.as_sub();
                            return self.with_q(self.q.with_tree(
                                #tag_name(key), #tag_name(parent), true, how.levels, step
                            ));
                        }

                        /// 同上，往上：它们和全部上级
                        pub fn with_ancestors(
                            self: Bound(Q),
                            comptime key: Field(Q.Target),
                            comptime parent: Field(Q.Target),
                            how: Levels = .{}
                        ) Bound(Q) {
                            return self.with_q(self.q.with_tree(
                                #tag_name(key), #tag_name(parent), false, how.levels, null
                            ));
                        }

                        /// 最多取前 n 行（LIMIT）；在它后面再写条件是对着这 n 行筛
                        @also_called("limit", "top", "fetch_first")
                        pub fn take(self: Bound(Q), n: u64) Bound(Q) {
                            return self.with_q(self.q.take(n));
                        }

                        /// 跳过前 n 行（OFFSET）
                        @also_called("offset")
                        pub fn skip(self: Bound(Q), n: u64) Bound(Q) {
                            return self.with_q(self.q.skip(n));
                        }

                        /// UNION ALL / UNION：后面接上另一条查询的结果（两条选的行类型一样；成员里不能有排序、分页；接了以后写的 take / skip / page 管整条）
                        pub fn union_all(self: Bound(Q), other: $Q2) Bound(Q) {
                            return self.with_q(self.q.union_all(self.s.a, other));
                        }

                        pub fn union_distinct(self: Bound(Q), other: $Q2) Bound(Q) {
                            return self.with_q(self.q.union_distinct(self.s.a, other));
                        }

                        /// 起个名字（WITH 名字 AS (…)）：返回的能当数据源、join 进来，见 Query.cte
                        pub fn cte(self: Bound(Q), name: []const u8) !Cte(Q.Schema, Q.Row) {
                            return self.q.cte(self.s.a, name);
                        }

                        /// 自己写一步步怎么走的递归查询（WITH RECURSIVE）；一棵树的全部下级用 with_descendants。这条查询是起点；接着在返回的 CTE 上用 step 说怎么接着走一步（它的源就是
                        /// 这个 CTE 自己），直到走不出新的行。树带着第几层：
                        ///
                        ///     const down = try depts.where(|d| => d.id == 2).select(|d| => .{ .deep = 0 as i64, .id = d.id }).recursive("down");
                        ///     try down.step(db.a, down.join(depts, |x, d| => d.pid == x.id).select(|x, d| => .{ .deep = x.deep + 1, .id = d.id }));
                        ///
                        /// 两边选的行要一样；返回的同 cte：当数据源、join 进来
                        pub fn recursive(self: Bound(Q), name: []const u8) !Cte(Q.Schema, Q.Row) {
                            return recursive(self.s.a, name, self.q); // 模块里的那个：带 self 的方法排在模块的名字后面
                        }

                        /// SELECT DISTINCT
                        @also_called("distinct", "unique")
                        pub fn distinct_rows(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.distinct_rows());
                        }

                        /// 回收站：@SoftDelete 已删的也读出来
                        pub fn with_deleted(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.with_deleted());
                        }

                        pub fn no_interceptor(self: Bound(Q), name: []const u8) Bound(Q) {
                            return self.with_q(self.q.no_interceptor(name));
                        }

                        pub fn use_interceptor(self: Bound(Q), name: []const u8) Bound(Q) {
                            return self.with_q(self.q.use_interceptor(name));
                        }

                        pub fn with_interceptors(self: Bound(Q), t: Toggle) Bound(Q) {
                            return self.with_q(self.q.with_interceptors(t));
                        }

                        pub fn for_update(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.for_update());
                        }

                        pub fn for_share(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.for_share());
                        }

                        pub fn for_no_key_update(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.for_no_key_update());
                        }

                        pub fn for_key_share(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.for_key_share());
                        }

                        /// 这几个字段一样的只要第一行（PostgreSQL 的 DISTINCT ON）：`.order_by_desc(|p| => p.id).distinct_on(&.{.user_id})` 是每个人最新的一篇
                        pub fn distinct_on(self: Bound(Q), comptime keys: []const Field(Q.Target)) Bound(Q) {
                            return self.with_q(self.q.distinct_on(comptime tag_names(keys)));
                        }

                        pub fn optimizer_hint(self: Bound(Q), comptime hint: []const u8) Bound(Q) {
                            return self.with_q(self.q.optimizer_hint(hint));
                        }

                        pub fn for_update_nowait(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.for_update_nowait());
                        }

                        pub fn for_update_skip_locked(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.for_update_skip_locked());
                        }

                        /// 按条件写时明确要整张表（没写 where 的 delete / update 要它）
                        pub fn all(self: Bound(Q)) Bound(Q) {
                            return self.with_q(self.q.all());
                        }

                        pub fn shape(self: Bound(Q)) Shapes(Q.Row) {
                            return self.q.shape();
                        }

                        /// 子查询直接读这条查询（first.any(|b| => …)）：换成它的派生表
                        pub fn own_table(self: Bound(Q)) FreeAt {
                            return .{ .sub = self.as_sub() };
                        }

                        /// x in 子查询：子查询的计划（编译器在外层查询里取它）
                        pub fn as_sub(self: Bound(Q)) SubPlan {
                            return SubPlan.of(self.s.a, &self.q);
                        }

                        /// 按条件写（delete / update / set / update_json）改到的行数要正好是 n，不是报 unexpected_rows（同 expectRows）
                        pub fn expect_rows(self: Bound(Q), n: u64) Bound(Q) {
                            var b = self;
                            b.expect = n;
                            return b;
                        }

                        /// 全部结果行（有嵌套投影的再发子查询拼回）
                        @also_called(
                            "find_many", "get_all", "fetch", "fetch_all", "execute", "run", "exec", "get", "list",
                            "to_array", "all_rows"
                        )
                        pub fn to_list(self: Bound(Q)) ![]Q.Row {
                            if (self.s.max_rows != 0 and self.q.tree.limit == null and self.q.tree.agg == .none) { // 护栏：没写 take 的读超了就报错（多取一行看超没超）
                                const rows = try fetch_in(
                                    self.s.a, self.s.armed(), self.q.take(self.s.max_rows + 1), self.s.reads(),
                                    self.s.keys
                                );
                                if (rows.len > self.s.max_rows) return error.too_many_rows;
                                return rows;
                            }
                            return fetch_in(self.s.a, self.s.armed(), self.q, self.s.reads(), self.s.keys);
                        }

                        /// 列表页的请求（对照 easy-query 的 Queryable.table）：表头筛选 filter.列、关键字 search.列、排序、条件树、分页，
                        /// 列只认结果行的字段（白名单），opts 再收窄能筛、能排的列；带了 total 时不再数行数。见 query.table_request
                        pub fn table(self: Bound(Q), req: TableRequest, opts: TableOptions = .{}) !TablePage(Q.Row) {
                            comptime {
                                if (#type_kind(Q.Row) != .struct_ or Q.has_nested)
                                    #compile_error("table: the rows must be a struct without nested projections");
                            }
                            const a = self.s.a;
                            const cols = columns_of(Q.Row, a);
                            const p = try plan_table(a, try self.q.plan(a), cols.names, cols.kinds, req, opts);
                            const s = self.s.reads();
                            var total: u64 = req.total ?? 0;
                            if (req.total == null) {
                                var csel = p.count;
                                const ic = try active(a, s, csel.toggle);
                                csel.ic = ic;
                                csel.keys = self.s.keys;
                                const n = try read_sel(a, self.s.armed(), csel, i64, self.s.keys, ic);
                                total = if (n.len > 0) n[0] as u64 else 0;
                            }
                            var rsel = p.rows;
                            const ic = try active(a, s, rsel.toggle);
                            rsel.ic = ic;
                            rsel.keys = self.s.keys;
                            const rows = try read_sel(a, self.s.armed(), rsel, Q.Row, self.s.keys, ic);
                            return .{ .rows, .total, .page = req.page, .size = req.page_size };
                        }

                        /// 读出来按 key / parent 挂成树（对照 easy-query 的 toTree）：父节点不在结果里的是根；有环报 tree_cycle
                        pub fn to_tree(
                            self: Bound(Q), comptime key: Field(Q.Row), comptime parent: Field(Q.Row)
                        ) ![]TreeNode(Q.Row) {
                            return build_tree(self.s.a, Q.Row, try self.to_list(), #tag_name(key), #tag_name(parent));
                        }

                        /// 一行一行读（驱动的游标是流式的：大结果集不用一次装进内存）。嵌套投影不行（要先读完父行的键）；用完 deinit（defer）
                        @also_called("iterate", "cursor", "iter", "as_iterator")
                        pub fn stream(self: Bound(Q)) !RowStream(C, Q.Row) {
                            return stream_in(self.s.a, self.s.armed(), self.q, self.s.reads(), self.s.keys);
                        }

                        /// 第一行（LIMIT 1），没有是 null
                        @also_called(
                            "find_first", "first_or_default", "first_or_null", "first_or_none", "fetch_one", "find_one",
                            "get_one", "one_or_none", "one"
                        )
                        pub fn first(self: Bound(Q)) !?Q.Row {
                            const rows = try self.s.query(self.q.take(1)).to_list();
                            return if (rows.len > 0) rows[0] else null;
                        }

                        /// 第一行，没有报 no_rows
                        pub fn first_or_error(self: Bound(Q)) !Q.Row {
                            return (try self.first()) ?? return error.no_rows;
                        }

                        /// 正好一行：没有报 no_rows，多于一行报 many_rows（LIMIT 2 看有没有第二行）；聚合的查询本来就一行，照原样跑
                        @also_called("single_or_default", "sole")
                        pub fn single(self: Bound(Q)) !Q.Row {
                            return only_row(
                                Q.Row,
                                try self.s.query(if (self.q.tree.agg != .none) self.q else self.q.take(2)).to_list()
                            );
                        }

                        /// 聚合：count、any 是 i64 / bool，sum / min / max 是 ?值（没有行时 null），avg 是 ?f64
                        @also_called("length", "size", "count_rows")
                        pub fn count(self: Bound(Q)) !i64 {
                            return self.s.query(self.q.count()).single();
                        }

                        @also_called("exists", "exist")
                        pub fn any(self: Bound(Q)) !bool {
                            return self.s.query(self.q.any()).single();
                        }

                        pub fn sum(self: Bound(Q)) !Opt(Q.Row) {
                            return self.s.query(self.q.sum()).single();
                        }

                        pub fn min(self: Bound(Q)) !Opt(Q.Row) {
                            return self.s.query(self.q.min()).single();
                        }

                        pub fn max(self: Bound(Q)) !Opt(Q.Row) {
                            return self.s.query(self.q.max()).single();
                        }

                        pub fn avg(self: Bound(Q)) !?f64 {
                            return self.s.query(self.q.avg()).single();
                        }

                        pub fn count_distinct(self: Bound(Q)) !i64 {
                            return self.s.query(self.q.count_distinct()).single();
                        }

                        /// 分页：第 index 页（从 1 数）、每页 size 行，带上不分页时一共几行（总数另发一条 COUNT(*)；查询自己的 take / skip 不算数）
                        @also_called("paginate", "to_page_result", "find_and_count")
                        pub fn page(self: Bound(Q), index: u64, size: u64) !Page(Q.Row) {
                            return page_in(self.s.a, self.s.armed(), self.q, index, size, self.s.reads(), self.s.keys);
                        }

                        /// 按结果行的一个字段当键收成表（同一个键后来的盖掉先来的）：用完 deinit(a)
                        pub fn to_map(
                            self: Bound(Q), comptime key: Field(Q.Row)
                        ) !HashMap(FieldType(Q.Row, #tag_name(key)), Q.Row) {
                            return map_by(self.s.a, Q.Row, try self.to_list(), #tag_name(key));
                        }

                        /// 选出来的值收成集合（去掉重复的，没有先后）：`.select(|u| => u.dept).to_set()`，用完 deinit(a)。
                        /// 只要“有没有”时比 to_list 再自己去重省事；要在库里去重、还要先后的用 distinct_rows()
                        pub fn to_set(self: Bound(Q)) !Set(Q.Row) {
                            var out = Set(Q.Row){};
                            for r in try self.to_list() { _ = out.put(self.s.a, r); }
                            return out;
                        }

                        /// 查询计划（方言能看的在 SELECT 前面加 EXPLAIN …），结果拆成一行一行的文字；不支持报 explain_unsupported
                        pub fn explain(self: Bound(Q)) ![]const []const u8 {
                            return explain_in(self.s.a, self.s.armed(), self.q, self.s.reads());
                        }

                        /// 只渲染、不执行（同 toSQL / ToQueryString）：SQL 和参数（带会话的拦截器的条件）；嵌套投影只给主查询那一条
                        pub fn to_sql(self: Bound(Q)) !Rendered {
                            var sel = try self.q.plan(self.s.a);
                            sel.ic = try active(self.s.a, self.s.reads(), sel.toggle);
                            sel.keys = self.s.keys;
                            return select(self.s.a, d, sel);
                        }

                        /// 按条件删除（表达式删除：条件取查询的 where，选什么无所谓）：@SoftDelete 的实体同按主键删一样是标记删除；返回删了几行
                        @also_called("remove", "delete_many", "execute_delete")
                        @discardable
                        pub fn delete(self: Bound(Q)) !u64 {
                            if (self.s.hard_delete == .forbid and !has_soft_delete(Q.Target))
                                return error.hard_delete_forbidden; // 要真删写 .hard_delete()
                            return self.delete_as(u64);
                        }

                        /// 同 delete，把删掉的那些行读回来（一条语句：RETURNING）。@SoftDelete 的实体给标记以后的样子；没有 RETURNING 的库（MySQL）是编译错误
                        pub fn delete_returning(self: Bound(Q)) ![]Q.Target {
                            if (self.s.hard_delete == .forbid and !has_soft_delete(Q.Target))
                                return error.hard_delete_forbidden;
                            return self.delete_as([]Q.Target);
                        }

                        // Out：u64 是删了几行，[]E 是删掉的那些行
                        fn delete_as(self: Bound(Q), Out: type) !Out {
                            const a = self.s.a;
                            try self.q.check_bulk();
                            const sel = try self.q.plan(a);
                            const w = try self.s.wctx(a, sel.toggle);
                            var got = Touched(Q.Target, Out).init(a);
                            var soft = false;
                            for one in split_where(a, sel, w) {
                                const dp = try delete_where_plan(Q.Target, a, d, one, w);
                                try got.run(&self.s, w, dp.r);
                                soft = dp.soft;
                            }
                            try self.s.event(w, .{ .kind = .delete, .table = sel.from.name, .affected = got.n, .soft });
                            _ = try expected(self.expect, got.n);
                            return got.out();
                        }

                        /// 查到的行直接在库里插进 E（INSERT … SELECT，一条语句）：select 的字段名、类型对着 E 的字段，编译期检查；返回插了几行。
                        /// `db.from(Post).where(|p| => p.year < 2024).select(|p| => .{ .id = p.id, .title = p.title }).insert_into(OldPost)`
                        @discardable
                        pub fn insert_into(self: Bound(Q), E: type) !u64 {
                            comptime {
                                if (Q.has_nested)
                                    #compile_error("insert_into: a query with a nested projection can't be inserted");
                                insert_fields_check(E, Q.Row);
                                if (is_sharded(E))
                                    #compile_error("insert_into: one statement can't spread rows over a sharded entity's tables");
                            }
                            const a = self.s.a;
                            const sel = try self.q.plan(a);
                            const w = try self.s.wctx(a, sel.toggle);
                            const n = (try self.s.exec(
                                w, try insert_select_stmt(E, a, d, comptime field_names_any(Q.Row), sel, w)
                            )).affected;
                            try self.s.event(w, .{
                                .kind = .insert,
                                .table = MetaOf(E).get().table,
                                .affected = n,
                                .rows = n as usize
                            });
                            return expected(self.expect, n);
                        }

                        /// 按条件真删（不管 @SoftDelete）
                        @discardable
                        pub fn hard_delete(self: Bound(Q)) !u64 {
                            var b = self;
                            b.q = self.q.no_interceptor(soft_delete_name);
                            return b.delete_as(u64);
                        }

                        /// 按条件改、值是表达式：`db.from(User).where(|u| => u.vip).select(|u| => .{ .score = u.score + 10 }).update()`；改成给的值用 `.set(.{ … })`。
                        /// select 的字段名是要改的字段（实体里要有），值是 SET 的表达式（这张表自己的列、参数、函数）；返回改了几行
                        @discardable
                        pub fn update(self: Bound(Q)) !u64 {
                            return self.change(u64, self.computed());
                        }

                        /// 同 update，把改过的那些行读回来（改完的样子，一条语句：RETURNING）；没有 RETURNING 的库（MySQL）是编译错误
                        pub fn update_returning(self: Bound(Q)) ![]Q.Target {
                            return self.change([]Q.Target, self.computed());
                        }

                        fn computed(_: Bound(Q)) SetComputed(Q.Target) {
                            comptime set_fields_check(Q.Target, Q.Row);
                            comptime shard_key_kept(Q.Target, Q.Row);
                            return .{ .names = comptime field_names_any(Q.Row) };
                        }

                        // 按条件改的公共部分。Out：u64 是改了几行，[]E 是改过的那些行；how 给一条语句
                        fn change(self: Bound(Q), Out: type, how: $H) !Out {
                            const E = Q.Target;
                            const a = self.s.a;
                            try self.q.check_bulk();
                            var sel = try self.q.plan(a);
                            var w = try self.s.wctx(a, sel.toggle);
                            try self.versioned(&sel, &w);
                            const before = try self.s.before_where(a, E, sel, w);
                            var got = Touched(E, Out).init(a);
                            for one in split_where(a, sel, w) { try got.run(&self.s, w, try how.stmt(a, one, w)); }
                            try self.s.event(w, .{
                                .kind = .update,
                                .table = sel.from.name,
                                .affected = got.n,
                                .before = before
                            });
                            _ = try self.lock_checked(got.n);
                            return got.out();
                        }

                        /// 按条件改成给的值，照原来的值算的（库存减二）写 .select(|p| => .{ .stock = p.stock - 2 }).update()。
                        /// `db.from(User).where(|u| => u.age < 18).set(.{ .status = "minor" })`；返回改了几行
                        @also_called("update_many", "execute_update", "update_set")
                        @discardable
                        pub fn set(self: Bound(Q), @like(Q.Target) sets: $S) !u64 {
                            comptime shard_key_kept(Q.Target, S);
                            return self.change(u64, SetValues(Q.Target, S){ .sets });
                        }

                        /// 同 set，把改过的那些行读回来（改完的样子，一条语句：RETURNING）；没有 RETURNING 的库（MySQL）是编译错误
                        pub fn set_returning(self: Bound(Q), @like(Q.Target) sets: $S) ![]Q.Target {
                            comptime shard_key_kept(Q.Target, S);
                            return self.change([]Q.Target, SetValues(Q.Target, S){ .sets });
                        }

                        /// 按条件改 JSON 列 field 的几处（json_set / jsonb_set / JSON_SET，一条 UPDATE），返回改了几行
                        pub fn update_json(
                            self: Bound(Q), comptime which: Field(Q.Target), edits: []const JsonEdit
                        ) !u64 {
                            return self.change(u64, SetJson(Q.Target, comptime #tag_name(which)){ .edits });
                        }
                    };
                }

                // 按条件写时一条条语句的结果合起来。Out 是 u64：动了几行；是 []E：动到的那些行（语句后面接 RETURNING）
                fn Touched(E: type, Out: type) type {
                    const reads_back = Out != u64;
                    if (reads_back and !d.caps.returning)
                        #compile_error("this database has no RETURNING: in a transaction, read the rows with .lock(.update) first, then write");
                    return struct {
                        n: u64 = 0,
                        rows: List(E),

                        fn init(a: mem.Allocator) Self {
                            return .{ .rows = List(E).init(a) };
                        }

                        fn run(self: *Self, s: *const Session, w: WriteCtx, r: Rendered) !void {
                            if (reads_back) {
                                self.rows.append_slice(try s.returned(w, r, E, entity_items(s.a, MetaOf(E).get())));
                                self.n = self.rows.len();
                            } else {
                                self.n += (try s.exec(w, r)).affected;
                            }
                        }

                        fn out(self: *Self) Out {
                            return if (reads_back) self.rows.to_owned_slice() else self.n;
                        }
                    };
                }

                // 按条件改的三种 SET：给的值、select 里的表达式、JSON 列的几处
                fn SetValues(E: type, S: type) type {
                    return struct {
                        sets: S,

                        fn stmt(self: *const Self, a: mem.Allocator, one: Select, w: WriteCtx) !Rendered {
                            return update_where_stmt(E, a, d, self.sets, one, w);
                        }
                    };
                }

                fn SetComputed(E: type) type {
                    return struct {
                        names: []const []const u8,

                        fn stmt(self: *const Self, a: mem.Allocator, one: Select, w: WriteCtx) !Rendered {
                            return update_set_stmt(E, a, d, self.names, one, w);
                        }
                    };
                }

                fn SetJson(E: type, comptime field: []const u8) type {
                    return struct {
                        edits: []const JsonEdit,

                        fn stmt(self: *const Self, a: mem.Allocator, one: Select, w: WriteCtx) !Rendered {
                            return update_json_stmt(E, a, d, field, self.edits, one, w);
                        }
                    };
                }

                // 按条件改分了表的实体：不能改分片键（行不会搬到别的表）
                fn shard_key_kept(E: type, S: type) void {
                    comptime {
                        if (is_sharded(E)) {
                            for f in #fields(S) {
                                if (f.name == #attr(E, Table).!.shard.!.key)
                                    #compile_error("'"
                                        ++ f.name
                                        ++ "' is the sharding key: changing it doesn't move the row to another table; delete the row and insert it again");
                            }
                        }
                    }
                }

                // 按条件写、构建器的 expect_rows：改到的行数要正好是 n
                fn expected(expect: ?u64, n: u64) !u64 {
                    if (expect) |x| {
                        if (n != x) return error.unexpected_rows;
                    }
                    return n;
                }

                /// db.insert(E) 给的：要写的行和选项，execute / return_id / return_entity 执行
                pub fn Insert(E: type) type {
                    return struct {
                        s: Session,
                        rows: []const E = &.{},
                        toggle: Toggle = .{},
                        expect: ?u64 = null,

                        /// 要写的几行（一条语句写几行，参数超过方言的上限时拆成几条）
                        @also_called("rows", "entities")
                        pub fn values(self: Insert(E), rows: []const E) Insert(E) {
                            var x = self;
                            x.rows = rows;
                            return x;
                        }

                        /// 写一行（拷进会话的分配器）：`.value(.{ .name = "ada", .likes = 0 })`——写了的照写的，没写的才用列的默认值；
                        /// 交来的是整个实体的变量、或者 values 的几行时分不出写没写，0、空串、null 当没写
                        @also_called("row", "entity")
                        pub fn value(self: Insert(E), @like(E) row: $R) Insert(E) {
                            var x = self;
                            x.rows = mem.dupe(self.s.a, E, &.{whole_row(E, row)});
                            x.s.given = given_fields(E, R);
                            return x;
                        }

                        /// 主键（或 opts.conflict 那几列）已经有这一行时怎么办（upsert：ON CONFLICT / ON DUPLICATE KEY）：接着 execute 是改成
                        /// 这次给的值；要照原来的值算的写 select（见 OnConflict）
                        @also_called(
                            "on_conflict_do_update", "on_duplicate_key_update", "upsert", "or_update", "do_update"
                        )
                        pub fn on_conflict(self: Insert(E), opts: OnConflict(E)) Conflicting(E) {
                            return .{ .ins = self, .opts, .src = .{} };
                        }

                        /// 这条语句关掉一个拦截器（按名字）/ 打开一个 / 按 t 开关
                        pub fn no_interceptor(self: Insert(E), name: []const u8) Insert(E) {
                            var x = self;
                            x.toggle.add_skip(name);
                            return x;
                        }

                        pub fn use_interceptor(self: Insert(E), name: []const u8) Insert(E) {
                            var x = self;
                            x.toggle.add_use(name);
                            return x;
                        }

                        pub fn with_interceptors(self: Insert(E), t: Toggle) Insert(E) {
                            var x = self;
                            x.toggle = x.toggle.then(t);
                            return x;
                        }

                        pub fn expect_rows(self: Insert(E), n: u64) Insert(E) {
                            var x = self;
                            x.expect = n;
                            return x;
                        }

                        /// 写，返回影响的行数
                        @also_called("save", "run", "exec")
                        @discardable
                        pub fn execute(self: Insert(E)) !u64 {
                            return expected(self.expect, try self.s.insert_rows(E, self.rows, self.toggle));
                        }

                        /// 写一行，返回新行的主键（RETURNING 或者自增列的新值；要求实体恰好一个主键列）
                        @also_called(
                            "returning_id", "insert_id", "last_insert_id", "execute_insert_id", "insert_one",
                            "insert_get_id",
                            "returning_key", "execute_returning_key"
                        )
                        pub fn return_id(self: Insert(E)) !PkType(E) {
                            if (self.rows.len != 1) return error.returning_needs_one_plain_row;
                            return self.s.insert_id(E, self.rows[0], self.toggle);
                        }

                        /// 写几行，照行的次序返回每行的主键（对照 Java 的 executeRows(true)）；太多拆成几条语句也一样
                        @also_called("returning_ids")
                        pub fn return_ids(self: Insert(E)) ![]PkType(E) {
                            return self.s.insert_ids(E, self.rows, self.toggle);
                        }

                        /// 写一行，读回整行（库里的默认值、@Default 的值、自增的主键；加密的列解密）
                        @also_called("returning", "returning_all", "return_row", "execute_insert_entity")
                        pub fn return_entity(self: Insert(E)) !E {
                            if (self.rows.len != 1) return error.returning_needs_one_plain_row;
                            return self.s.insert_entity(E, self.rows[0], self.toggle);
                        }
                    };
                }

                /// insert(E).on_conflict 给的：撞上已有的行时怎么办。直接 execute 是改成这次给的值（opts 能挑列、能不改）；
                /// 照原来的值算的接着写 select，和按条件改一样（b 是已有的那一行，query.incoming(b.x) 是这次给的）；前面能加 where，不满足的不改
                /// （MySQL 从左往右赋值：后面的式子用到前面改过的列，看到的是新值；条件看的列自己会排到最后）：
                ///     try db.insert(Book).value(row).on_conflict(.{ .conflict = &.{.isbn} })
                ///         .where(|b| => b.year <= query.incoming(b.year))
                ///         .select(|b| => .{ .copies = b.copies + query.incoming(b.copies) }).execute();
                pub fn Conflicting(E: type) type {
                    return struct {
                        ins: Insert(E),
                        opts: OnConflict(E),
                        src: S,

                        const S = Src(Sch, E, false, &.{});
                        pub const Entity = S.Entity;
                        pub const Methods = ColMethods;
                        pub const Base = S.Base;
                        pub const Schema = S.Schema;
                        pub const skips = S.skips;
                        pub const optional = S.optional;

                        pub fn meta() *const Meta {
                            return S.meta();
                        }

                        pub fn own_table(self: Self) FreeAt {
                            return self.src.own_table();
                        }

                        pub fn rel(self: Self, comptime name: []const u8) Src(
                            Sch,
                            RelTarget(Sch, E, name),
                            false,
                            &.{}
                        ) {
                            return self.src.rel(name);
                        }

                        pub fn shape(self: Self) Shapes(Entity) {
                            return self.src.shape();
                        }

                        pub fn param(self: Self, v: $T) Value {
                            return self.src.param(v);
                        }

                        pub fn run_query(
                            self: Self,
                            comptime tree: Tree,
                            params: []const Value,
                            f: Fn(Entity) $R,
                            subs: []const SubPlan = &.{},
                            frees: []const FreeAt = &.{}
                        ) Merging(E, Query(Sch, R, E)) {
                            return .{ .on = self, .q = self.src.run_query(tree, params, f, subs, frees) };
                        }

                        /// 写，返回影响的行数：没撞上的插入，撞上的改成这次给的值（opts.merge 只改这几列，.ignore 什么也不改）
                        @also_called("save", "run", "exec", "update")
                        @discardable
                        pub fn execute(self: Self) !u64 {
                            return expected(
                                self.ins.expect,
                                try self.ins.s.upsert_rows(
                                    E, self.ins.rows, self.opts.named(self.ins.s.a), self.ins.toggle
                                )
                            );
                        }

                        pub fn expect_rows(self: Self, n: u64) Self {
                            var x = self;
                            x.ins.expect = n;
                            return x;
                        }
                    };
                }

                /// on_conflict(…) 后面写了 where / select 的
                pub fn Merging(E: type, Q: type) type {
                    return struct {
                        on: Conflicting(E),
                        q: Q,

                        /// 写，返回影响的行数：没撞上的插入，撞上的照 select 的式子改（没写 select 的改成这次给的值），where 不满足的不动
                        @also_called("save", "run", "exec", "update")
                        @discardable
                        pub fn execute(self: Self) !u64 {
                            const whole = comptime Q.Row == E;
                            comptime {
                                if (!whole) {
                                    set_fields_check(E, Q.Row);
                                    shard_key_kept(E, Q.Row);
                                }
                            }
                            const ins = &self.on.ins;
                            const how = UpsertSets{
                                .names = comptime if (whole) &.{} else field_names_any(Q.Row),
                                .sel = try self.q.plan(ins.s.a)
                            };
                            return expected(
                                ins.expect,
                                try ins.s.upsert_rows(
                                    E, ins.rows, self.on.opts.named(ins.s.a), ins.toggle.then(how.sel.toggle), how
                                )
                            );
                        }

                        pub fn expect_rows(self: Self, n: u64) Self {
                            var x = self;
                            x.on.ins.expect = n;
                            return x;
                        }

                        pub fn no_interceptor(self: Self, name: []const u8) Self {
                            var x = self;
                            x.on.ins.toggle.add_skip(name);
                            return x;
                        }

                        pub fn use_interceptor(self: Self, name: []const u8) Self {
                            var x = self;
                            x.on.ins.toggle.add_use(name);
                            return x;
                        }
                    };
                }

                /// db.update(E) 给的：按主键改的行和选项；fields 不空时只改这几个字段（only）
                @instead("set", "where", "filter", "db.from(T).where(|x| => …).set(.{ … })")
                pub fn Update(E: type, comptime fields: []const []const u8) type {
                    return struct {
                        s: Session,
                        rows: []const E = &.{},
                        ignore_ver: bool = false,
                        toggle: Toggle = .{},
                        expect: ?u64 = null,
                        picked: ?[]const []const u8 = null, // changes 算出来的、变了的字段（运行时的）
                        nulls: ?bool = null, // not_null / only_null：只写不空的（false）、只写空的（true）
                        also: ?Expr = null, // matching 带的条件

                        /// 只改 before 到 after 之间变了的字段（对照 easy-query 的 changes(before, after)）：没变的不发语句（改了 0 行）；
                        /// 有 @Version 的按 before 的版本定位、写下一个版本（before 旧了改不到，配 expect_rows(1) 报错）；主键变了报 primary_key_changed
                        pub fn changes(self: Update(E, fields), before: E, after: E) !Update(E, fields) {
                            comptime {
                                if (fields.len != 0)
                                    #compile_error("changes: the changed fields are picked from before / after; drop only(…)");
                            }
                            var x = self;
                            x.picked = try changed_fields(E, self.s.a, before, after);
                            var row = after;
                            for f in #fields(E) {
                                if (#attr(f, Version) != null) #field(row, f.name) = #field(before, f.name);
                            }
                            x.rows = mem.dupe(self.s.a, E, &.{row});
                            return x;
                        }

                        /// 改一行（拷进会话的分配器）
                        pub fn entity(self: Update(E, fields), row: E) Update(E, fields) {
                            var x = self;
                            x.rows = mem.dupe(self.s.a, E, &.{row});
                            return x;
                        }

                        /// 改几行：要写的列一样的合成一条 CASE … WHEN 的语句（有 @Version、only、ignore_version 的一行一条）
                        pub fn entities(self: Update(E, fields), rows: []const E) Update(E, fields) {
                            var x = self;
                            x.rows = rows;
                            return x;
                        }

                        /// 只改这几个字段（别的列不动；字段名编译期核对）
                        pub fn only(
                            self: Update(E, fields), comptime names: []const Field(E)
                        ) Update(E, comptime tag_names(names)) {
                            return .{
                                .s = self.s,
                                .rows = self.rows,
                                .ignore_ver = self.ignore_ver,
                                .toggle = self.toggle,
                                .expect = self.expect,
                                .also = self.also
                            };
                        }

                        /// 只改这一行里不是 null 的字段（对照 easy-query-ts 的 columns: 'notNull'：打补丁，没给的不动）；每行各看各的
                        pub fn not_null(self: Update(E, fields)) Update(E, fields) {
                            comptime {
                                if (fields.len != 0)
                                    #compile_error("not_null: the written fields are picked from each row; drop only(…)");
                            }
                            var x = self;
                            x.nulls = false;
                            return x;
                        }

                        /// 只把这一行里是 null 的字段清空（columns: 'null'）
                        pub fn only_null(self: Update(E, fields)) Update(E, fields) {
                            comptime {
                                if (fields.len != 0)
                                    #compile_error("only_null: the written fields are picked from each row; drop only(…)");
                            }
                            var x = self;
                            x.nulls = true;
                            return x;
                        }

                        /// 除了主键，这几列在库里也还是 old 里的值才改（对照 Java 的 whereColumns）：没有 @Version 的表也能防止盖掉别人的改动，
                        /// 配 expect_rows(1) 改不到就报错。一次一行
                        ///     (try db.update(Post).changes(before, after)).matching(&.{ .title }, before).expect_rows(1).execute()
                        pub fn matching(
                            self: Update(E, fields), comptime names: []const Field(E), old: E
                        ) Update(E, fields) {
                            var x = self;
                            x.also = still_same(E, self.s.a, comptime tag_names(names), old);
                            return x;
                        }

                        /// 不管 @Version：不带版本条件、版本列不动（管理员强改、数据修复）
                        pub fn ignore_version(self: Update(E, fields)) Update(E, fields) {
                            var x = self;
                            x.ignore_ver = true;
                            return x;
                        }

                        pub fn no_interceptor(self: Update(E, fields), name: []const u8) Update(E, fields) {
                            var x = self;
                            x.toggle.add_skip(name);
                            return x;
                        }

                        pub fn use_interceptor(self: Update(E, fields), name: []const u8) Update(E, fields) {
                            var x = self;
                            x.toggle.add_use(name);
                            return x;
                        }

                        pub fn with_interceptors(self: Update(E, fields), t: Toggle) Update(E, fields) {
                            var x = self;
                            x.toggle = x.toggle.then(t);
                            return x;
                        }

                        pub fn expect_rows(self: Update(E, fields), n: u64) Update(E, fields) {
                            var x = self;
                            x.expect = n;
                            return x;
                        }

                        /// 改，返回改了几行（@Version 的实体版本对不上的行不算）
                        @also_called("save", "run", "exec")
                        @discardable
                        pub fn execute(self: Update(E, fields)) !u64 {
                            if (self.also != null and self.rows.len > 1) return error.matching_needs_one_row;
                            var n: u64 = 0;
                            if (self.picked) |names| { // changes：只改变了的；没变的不发语句
                                if (names.len != 0) {
                                    for r in self.rows {
                                        n += try self.s.update_picked(E, r, names, self.toggle, self.also);
                                    }
                                }
                            } else if (self.nulls) |want| {
                                for r in self.rows {
                                    const names = fields_by_null(E, self.s.a, r, want);
                                    if (names.len != 0)
                                        n += try self.s.update_picked(E, r, names, self.toggle, self.also);
                                }
                            } else if (comptime fields.len != 0) {
                                for r in self.rows {
                                    n += try self.s.update_fields(E, r, fields, self.toggle, self.also);
                                }
                            } else if (self.rows.len > 1 and !self.ignore_ver) {
                                n = try self.s.update_rows(E, self.rows, self.toggle);
                            } else {
                                for r in self.rows {
                                    n += try self.s.update_row(E, r, self.toggle, self.also, self.ignore_ver);
                                }
                            }
                            return expected(self.expect, n);
                        }
                    };
                }

                /// db.delete(E) 给的：按主键删的行和选项
                @instead("where", "filter", "db.from(T).where(|x| => …).delete()")
                pub fn Delete(E: type) type {
                    return struct {
                        s: Session,
                        rows: []const E = &.{},
                        really: bool = false, // hard()：真删
                        toggle: Toggle = .{},
                        expect: ?u64 = null,

                        pub fn entity(self: Delete(E), row: E) Delete(E) {
                            var x = self;
                            x.rows = mem.dupe(self.s.a, E, &.{row});
                            return x;
                        }

                        pub fn entities(self: Delete(E), rows: []const E) Delete(E) {
                            var x = self;
                            x.rows = rows;
                            return x;
                        }

                        /// 真删：不管 @SoftDelete
                        pub fn hard(self: Delete(E)) Delete(E) {
                            var x = self;
                            x.really = true;
                            return x;
                        }

                        pub fn no_interceptor(self: Delete(E), name: []const u8) Delete(E) {
                            var x = self;
                            x.toggle.add_skip(name);
                            return x;
                        }

                        pub fn use_interceptor(self: Delete(E), name: []const u8) Delete(E) {
                            var x = self;
                            x.toggle.add_use(name);
                            return x;
                        }

                        pub fn with_interceptors(self: Delete(E), t: Toggle) Delete(E) {
                            var x = self;
                            x.toggle = x.toggle.then(t);
                            return x;
                        }

                        pub fn expect_rows(self: Delete(E), n: u64) Delete(E) {
                            var x = self;
                            x.expect = n;
                            return x;
                        }

                        /// 删，返回删了几行（@SoftDelete 的是标记删除）
                        @also_called("run", "exec")
                        @discardable
                        pub fn execute(self: Delete(E)) !u64 {
                            if (self.s.hard_delete == .forbid and !self.really and !has_soft_delete(E))
                                return error.hard_delete_forbidden; // 要真删写 .hard()
                            var n: u64 = 0;
                            for r in self.rows { n += try self.s.delete_row(E, r, self.toggle, self.really); }
                            return expected(self.expect, n);
                        }
                    };
                }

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
                    @also_called("deinit", "close", "end", "abort", "cancel")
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
                    pub fn lock(self: *Tx, E: type, key: KeyOf(E)) !bool {
                        if (self.closed) return error.tx_closed;
                        const meta = MetaOf(E).get();
                        const ic = Active{ .tables = self.session.tables }; // 只要换的表名，不经拦截器
                        const where = keys_cond(
                            self.a,
                            "",
                            try pk_columns(self.a, meta),
                            mem.dupe(self.a, []const Value, &.{key_values(E, self.a, key)})
                        );
                        const sel = Select{
                            .items = &.{.{ .expr = int_lit(1) }},
                            .from = .{ .name = meta.table, .of = meta },
                            .where = where,
                            .ic = &ic
                        };
                        for one in split_where(self.a, sel, .{ .ic = &ic }) { // 分了表的：一张张找
                            switch (d.row_lock) {
                                .for_update => {
                                    const r = try select(self.a, d, one);
                                    const rows = try all_rendered(
                                        self.a,
                                        self.session.armed(),
                                        .{ .sql = fmt.alloc_print(self.a, $"{r.sql} FOR UPDATE"), .params = r.params },
                                        i64
                                    );
                                    if (rows.len > 0) return true;
                                },
                                .write_back => {
                                    const pk = (try pk_columns(self.a, meta))[0]; // 拿锁的写：主键写回它自己
                                    const assigns = [_]Assign{.{ .column = pk, .value = col_ref(pk) }};
                                    const r = try render.update(self.a, d, .{
                                        .table = one.from,
                                        .sets = assigns[0..],
                                        .where = where,
                                        .ic = &ic
                                    });
                                    if ((try run_rendered(self.session.armed(), r)).affected > 0) return true;
                                },
                            }
                        }
                        return false;
                    }

                    /// 按名字拿一把锁，事务结束自动放（PostgreSQL 的 advisory lock）：同名的事务一个个来（定时任务只让一个实例跑、
                    /// 没有行可锁的互斥）。wait 是 false 时拿不到马上给 false，不等。别的库报 unsupported：锁一行用 lock
                    pub fn advisory_lock(self: *Tx, name: []const u8, wait: bool) !bool {
                        if (self.closed) return error.tx_closed;
                        if (d.advisory_lock_sql.len == 0) return error.unsupported;
                        if (!wait) return (try self.session.sql_query(d.advisory_try_lock_sql, .{name}, bool))[0];
                        _ = try self.session.sql_query(d.advisory_lock_sql, .{name}, []const u8);
                        return true;
                    }

                    /// 给频道发一条通知（PostgreSQL 的 NOTIFY）：提交时才送出，回滚了不送；收的一边用驱动的 listen / wait_notification。
                    /// 别的库报 unsupported：提交以后做事用 after_commit
                    pub fn notify(self: *Tx, channel: []const u8, payload: []const u8) !void {
                        if (self.closed) return error.tx_closed;
                        if (d.notify_sql.len == 0) return error.unsupported;
                        _ = try self.session.sql_query(d.notify_sql, .{ channel, payload }, []const u8);
                    }

                    fn command(self: *Tx, text: fmt.Interp) !void {
                        try self.session.conn.command(fmt.alloc_print(self.a, text));
                    }
                };
            };
        }

        // 读的出口要的会话的部分（拦截器、开关、数据密钥）：不随关系图变，辅助函数不必跟着泛型
        const Reads = struct {
            interceptors: []const Interceptor,
            toggle: Toggle,
            keys: []const DataKey,
            tables: []const TableMap,
            in_tx: bool
        };

        /// 会话的选项
        /// max_packet：一条插入语句大约最多几个字节，多出来的行拆成后面的语句（0 照方言的：MySQL 4 MB，别的不限；服务器的 max_allowed_packet 更小时要给）
        /// 会话的选项。护栏（对照 easy-query 的 maxRows / hardDelete）：max_rows 不是 0 时没写 take 的 to_list 超了报 too_many_rows
        /// （take、page、first 不受限）；hard_delete = .forbid 时没有逻辑删除的实体要显式 .hard() / .hard_delete() 才删，不然报 hard_delete_forbidden
        pub const SessionOptions = struct {
            interceptors: []const Interceptor = &.{},
            keys: []const DataKey = &.{},
            max_rows: u64 = 0,
            max_packet: usize = 0,
            hard_delete: HardDelete = .allow
        };

        pub const HardDelete = enum { allow, forbid };

        fn reload(a: mem.Allocator, conn: *C, E: type, id: PkType(E), w: WriteCtx) !E {
            const sel = try key_select(E, a, id, w);
            const rows = try all_decrypted(a, conn, try select(a, d, sel), E, sel.items, w.keys);
            if (rows.len == 0) return error.no_row_returned;
            return rows[0];
        }

        /// 嵌套投影要的（fetch_nested）：方言，和“每行解码成 Row 再读后面的键列”
        pub const Ops = struct {
            pub const dialect = d;

            /// report 不是 null（会话上的读）时报给拦截器的 on_execute，和普通的读一样
            pub fn rows(
                a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type, report: ?*const Active
            ) ![]sql.Keyed(Row, Key) {
                const watch = Watch(C).start(conn, report, r);
                const out = keyed_rows(a, conn, r, Row, Key) catch |e| return watch.failed(e);
                watch.done(0, out.len);
                return out;
            }

            /// 同 rows，外键后面再读一列子行自己的主键（两层的嵌套投影）
            pub fn rows2(
                a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type, Own: type, report: ?*const Active
            ) ![]sql.Keyed2(Row, Key, Own) {
                const watch = Watch(C).start(conn, report, r);
                const out = keyed_rows2(a, conn, r, Row, Key, Own) catch |e| return watch.failed(e);
                watch.done(0, out.len);
                return out;
            }

            fn keyed_rows(a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type) ![]sql.Keyed(Row, Key) {
                var cur = try conn.cursor(r.sql, r.params);
                defer cur.deinit();
                var out = List(sql.Keyed(Row, Key)).init(a);
                while (try cur.next()) {
                    out.push(try decode_keyed(a, Row, Key, &cur));
                }
                return out.to_owned_slice();
            }

            fn keyed_rows2(
                a: mem.Allocator, conn: *C, r: Rendered, Row: type, Key: type, Own: type
            ) ![]sql.Keyed2(Row, Key, Own) {
                var cur = try conn.cursor(r.sql, r.params);
                defer cur.deinit();
                var out = List(sql.Keyed2(Row, Key, Own)).init(a);
                while (try cur.next()) {
                    out.push(try decode_keyed2(a, Row, Key, Own, &cur));
                }
                return out.to_owned_slice();
            }
        };

        fn stream_in(a: mem.Allocator, conn: *C, q: $Q, s: ?Reads, keys: []const DataKey) !RowStream(C, Q.Row) {
            comptime {
                if (Q.has_nested) #compile_error("stream: a query with a nested projection is read with fetch");
            }
            var sel = try q.plan(a);
            const ic = try active(a, s, sel.toggle);
            sel.ic = ic;
            sel.keys = keys; // 确定性加密的列当条件时，值按会话的密钥加密
            const r = try select(a, d, sel);
            try locks_hold(&sel, ic);
            const cols = mem.alloc(a, ColXform, sel.items.len);
            for it, i in sel.items, [0..) { cols[i] = .{ .enc = it.enc, .json = it.json, .array = it.array }; }
            const watch = Watch(C).start(conn, if (s != null) ic else null, r);
            return .{
                .a,
                .cur = conn.cursor(r.sql, r.params) catch |e| return watch.failed(e),
                .cols,
                .keys,
                .single_json = sel.items.len == 1 and sel.items[0].json,
                .watch
            };
        }

        fn fetch_in(a: mem.Allocator, conn: *C, q: $Q, s: ?Reads, keys: []const DataKey) ![]Q.Row {
            var sel = try q.plan(a);
            const ic = try active(a, s, sel.toggle);
            if (Q.has_nested) return fetch_nested(Ops, a, conn, q, ic, if (s != null) ic else null);
            sel.ic = ic;
            sel.keys = keys; // 确定性加密的列当条件时，值按会话的密钥加密
            return read_sel(a, conn, sel, Q.Row, keys, if (s != null) ic else null);
        }

        // 会话上的拦截器叠上这条查询自己的开关
        fn active(a: mem.Allocator, s: ?Reads, t: Toggle) !*Active {
            const ic = mem.create(a, Active);
            ic.* = if (s) |x| .{
                .list = x.interceptors,
                .toggle = x.toggle.then(t),
                .tables = x.tables,
                .in_tx = x.in_tx
            }
                else .{ .toggle = t };
            try ic.check();
            return ic;
        }

        // 不在事务里锁行没有用：语句一完锁就放了。报错，不悄悄地当没锁（同 easy-query）
        fn locks_hold(sel: *const Select, ic: *const Active) !void {
            if (sel.lock != .none and !ic.in_tx) return error.lock_needs_transaction;
        }

        // 渲染、执行、解码一条 SELECT；report 不是 null（会话上的读）时报给拦截器的 on_execute
        fn read_sel(
            a: mem.Allocator, conn: *C, sel: Select, Row: type, keys: []const DataKey, report: ?*const Active
        ) ![]Row {
            const r = try select(a, d, sel);
            const ic = report ?? return all_decrypted(a, conn, r, Row, sel.items, keys);
            try locks_hold(&sel, ic);
            const watch = Watch(C).start(conn, ic, r);
            const rows = all_decrypted(a, conn, r, Row, sel.items, keys) catch |e| return watch.failed(e);
            watch.done(0, rows.len);
            return rows;
        }

        fn explain_in(a: mem.Allocator, conn: *C, q: $Q, s: ?Reads) ![]const []const u8 {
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

        fn page_in(
            a: mem.Allocator, conn: *C, q: $Q, index: u64, size: u64, s: ?Reads, keys: []const DataKey
        ) !Page(Q.Row) {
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
        fn all_decrypted(
            a: mem.Allocator, conn: *C, r: Rendered, Row: type, items: []const SelectItem, keys: []const DataKey
        ) ![]Row {
            // 一律经包装的游标读：加密的列解密、JSON 列解析（直接交给驱动的话，结构体类型的列在编译期就过不去）
            const cols = mem.alloc(a, ColXform, items.len);
            for it, i in items, [0..) { cols[i] = .{ .enc = it.enc, .json = it.json, .array = it.array }; }
            var cur = try conn.cursor(r.sql, r.params);
            defer cur.deinit();
            var dr = Decrypting(C.Rows){ .inner = &cur, .a = a, .cols, .keys };
            var out = List(Row).init(a);
            if (comptime json_only(Row)) {
                if (items.len == 1 and items[0].json) { // 只选了一个 JSON 列（select p.settings）：行类型本身是结构体，但它是一列。文字、数走下面：要拷出来
                    while (try cur.next()) out.push(try sql.read_column(Row, &dr, 0));
                    return out.to_owned_slice();
                }
            }
            while (try cur.next()) out.push(try decode_row(a, Row, &dr));
            return out.to_owned_slice();
        }

        fn find_in(a: mem.Allocator, conn: *C, E: type, key: KeyOf(E), w: WriteCtx) !?E {
            const sel = try key_select(E, a, key, w);
            const rows = try all_decrypted(a, conn, try select(a, d, sel), E, sel.items, w.keys);
            return if (rows.len > 0) rows[0] else null;
        }
    };
}

// single 的判断：0 行 no_rows、多于 1 行 many_rows
fn only_row(Row: type, rows: []Row) !Row {
    if (rows.len == 0) return error.no_rows;
    if (rows.len > 1) return error.many_rows;
    return rows[0];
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
// 版本列的类型（with_version 的参数）；没有版本列时是 i64（执行时报 no_version_column）
fn VersionType(E: type) type {
    for f in #fields(E) {
        if (#attr(f, Version) != null) return f.type;
    }
    return i64;
}

// insert_into：选的每个字段 E 里都有、类型一样（整数之间不分宽窄）；可空的值不能进不可空的字段
fn insert_fields_check(E: type, Row: type) void {
    if (#type_kind(Row) != .struct_)
        #compile_error("insert_into: select the columns to insert: select(|p| => .{ .id = p.id, … })");
    for f in #fields(Row) {
        if (!#has_field(E, f.name))
            #compile_error("insert_into: " ++ #type_name(E) ++ " has no field '" ++ f.name ++ "'");
        const T = FieldType(E, f.name);
        const both = #type_kind(Bare(T)) == .int and #type_kind(Bare(f.type)) == .int;
        if (Bare(T) != Bare(f.type) and !both)
            #compile_error("insert_into: '" ++ f.name ++ "' has a different type in " ++ #type_name(E));
        if (#type_kind(f.type) == .optional and #type_kind(T) != .optional)
            #compile_error("insert_into: '"
                ++ f.name
                ++ "' may be null but the field in "
                ++ #type_name(E)
                ++ " is not optional: give a default with '??'");
    }
}

fn Bare(T: type) type {
    return if (#type_kind(T) == .optional) #elem(T) else T;
}

/// 撞上已有的行时怎么办（on_conflict 的参数；字段名编译期核对）
pub fn OnConflict(E: type) type {
    return struct {
        /// 照哪几个字段判断撞上（要有唯一约束）；空是主键。MySQL 的 ON DUPLICATE KEY 按所有唯一键，这一项不用
        conflict: []const Field(E) = &.{},
        /// 撞上时改哪些字段；空是主键、@Auto 以外的全部。照原来的值算的写在 select 里，不用它
        merge: []const Field(E) = &.{},
        /// 撞上就什么也不做
        @also_called("do_nothing", "skip", "on_conflict_do_nothing") ignore: bool = false,
        /// 这次给的这个字段比已有的大才改（版本号、时间戳）
        only_if_newer: ?Field(E) = null,

        fn named(self: *const Self, a: mem.Allocator) UpsertOptions {
            const names = |xs: []const Field(E)| => {
                const out = mem.alloc(a, []const u8, xs.len);
                for *o, x in out, xs { o.* = #tag_name(x); }
                return out as []const []const u8;
            };
            return .{
                .conflict = names(self.conflict), .merge = names(self.merge), .ignore = self.ignore,
                .only_if_newer = if (self.only_if_newer) |x| #tag_name(x) else ""
            };
        }
    };
}

fn set_fields_check(E: type, Row: type) void {
    if (#type_kind(Row) != .struct_)
        #compile_error("update_set: select the fields to set: select .{ .age = u.age + 1 }");
    for f in #fields(Row) {
        if (!#has_field(E, f.name)) #compile_error("update_set: the entity has no such field");
    }
}

// 一条语句从发出去到报给拦截器的 on_execute（ic 是 null 的不报：没绑会话的查询）
fn Watch(C: type) type {
    return struct {
        conn: *C,
        ic: ?*const Active,
        r: Rendered,
        t0: time.Instant,

        fn start(conn: *C, ic: ?*const Active, r: Rendered) Self {
            return .{ .conn, .ic, .r, .t0 = time.Instant.now() };
        }

        // affected：写的改了几行；rows：读到几行
        fn done(self: *const Self, affected: u64, rows: usize) void {
            self.report(.{ .sql = self.r.sql, .params = self.r.params, .affected, .rows });
        }

        // 报了再把错误原样给回来
        fn failed(self: *const Self, e: anyerror) anyerror {
            self.report(.{
                .sql = self.r.sql, .params = self.r.params, .failed = e, .message = self.conn.error_message()
            });
            return e;
        }

        fn report(self: *const Self, ev: ExecEvent) void {
            const ic = self.ic ?? return;
            var x = ev;
            x.elapsed_ns = time.Instant.now().since(self.t0).ns;
            ic.on_execute(&x);
        }
    };
}

/// 一行一行读的结果（stream 给的）：next() 读下一行并解码（文本拷进 a），没有了是 null；用完 deinit（defer）
pub fn RowStream(C: type, Row: type) type {
    return struct {
        a: mem.Allocator,
        cur: C.Rows,
        cols: []const ColXform,
        keys: []const DataKey,
        single_json: bool, // 只选了一个 JSON 列：行类型本身是结构体，按一列读
        watch: Watch(C), // 读完（deinit）时报：读了几行、从开始到读完用了多久
        n: usize = 0,
        failed: ?anyerror = null,

        pub fn next(self: *Self) !?Row {
            const more = self.cur.next() catch |e| {
                self.failed = e;
                return e;
            };
            if (!more) return null;
            self.n += 1;
            var dr = Decrypting(C.Rows){ .inner = &self.cur, .a = self.a, .cols = self.cols, .keys = self.keys }; // 每一行现做：包装里指着游标，不放进结构体（结构体按值返回，指针会失效）
            if (comptime json_only(Row)) { if (self.single_json) return try sql.read_column(Row, &dr, 0); } // 文字、数走下面：要拷出来
            return try decode_row(self.a, Row, &dr);
        }

        pub fn deinit(self: *Self) void {
            self.cur.deinit();
            if (self.failed) |e| _ = self.watch.failed(e) else self.watch.done(0, self.n);
        }
    };
}

// 实体有没有逻辑删除的列（@SoftDelete / col.….soft_delete()）
fn has_soft_delete(E: type) bool {
    return MetaOf(E).get().soft_delete >= 0;
}

// fill_many 读到的子行和父行键的序号
fn FillRows(Row: type, K: type) type {
    return struct { rows: []Row, index: HashMap(K, usize) };
}

// 键的类型去掉一层可选（?i64 的父键和 i64 的子键对得上）
fn KeyBase(T: type) type {
    return if (#type_kind(T) == .optional) #elem(T) else T;
}

fn key_base(v: $T) ?KeyBase(T) {
    return v;
}

/// db.create_tables 的选项
pub const CreateTables = struct { foreign_keys: bool = false };
