//*
SQL 的数据源（编译器的查询改写要的接口，basalt 仓库 selfhost/front/sema/query_sql.bsl）：
    const users = query.Source(User){};
    const q = users.where(|u| => u.age >= min_age).order_by(|u| => u.name).select(|u| => u.name);   // Query(G, []const u8)
    const rows = try sqlite.to_list(a, &db, q);                                        // [][]const u8

编译器看到数据源类型有 `Entity` 和 `run_query`，就把 where / order_by / select 翻成 Tree 字面量（常量），范围变量以外的表达式用 `param` 转成 Value，
最后调 `源.run_query(&树, &参数们, |u| => 选的值)`；结果类型 R 从那个 lambda 来（只用它的类型，不会被调用）。
*//

import std.core.mem;
import ..funcs.grouping.{Subtotals};
import ..funcs.text.{ColMethods};
import std.core.collections.{List};
import std.core.io;
import std.core.json;
import ..sql.plan.{
    Hook, scoped,
    Order, Value, Select, SelectItem, TableRef, LockMode, SetOp, Join, CteDef, InList, Expr, fold_params, keys_cond,
    bin, col_of
};
import .write.{pk_columns};
import ..ddl.ddl.{col_type};
import ..sql.dialect.{ColType};
import sql.{value_of};
import ..model.meta.{Meta, MetaIn, RelTarget, KeyOf, NestedKey, key_values};
import ..model.schema.{NoSchema};
import ..model.attrs.{Row as RowShape, SqlView, Table};
import ..sql.render.{raw_args};
import ..sql.tables.{TableAt, RawSource};
import ..sql.translate.{
    translate_sym, apply_agg, derived_agg, limited_union, plan_nested, check_tree, Tree, Var, Agg, count_rows, any_rows,
    alias_name
};

const MetaFn = *const fn () *const Meta;

/// 一个编译好的查询：树是常量，参数的值是运行时的；渲染成 SQL 之前先 plan 成 Select。
/// 查询值是**借用**的（用户 2026-12-24 定）：参数、连接进来的源、`in` 的子查询、子查询直接读的源都指回写这条链的
/// 函数，所以它只在那个函数里有效——返回出去、存到外面编译器报 S031。要复用：投影声明成视图（view），条件写成函数，
/// 或者当场执行、返回结果。这样查询值小（以前按值装着十七份子查询的计划、每份里又有按张数定长的表，共 55 KB），
/// 连几张表、几个子查询也不用设上限
@instead("to_list", "to_array", "all", "fetch", "execute", "run", "db.query(q).to_list()")
@instead("first", "first_or_null", "find_one", "db.query(q).first()")
@instead("count", "db.query(q).count()")
pub fn Query(G: type, R: type, E: type) type {
    return struct {
        pub const Schema = G; // 关系图：这条查询当派生表时，lambda 里的导航按它找
        pub const Row = R;
        pub const Key = NestedKey(E); // 嵌套投影的父键 / 外键列的类型（实体的主键类型；复合主键是包着各主键字段的 Composite）
        pub const Target = E; // 查询的根实体（from 的源；按条件改、删改的就是它的表）
        pub const has_nested = comptime has_nested_field(R); // 结果行里有没有嵌套投影的占位字段（Nested）
        tree: Tree,
        base: *const Select, // tree 在编译期翻好的 Plan（参数是占位；指着编译期的数据）；take / skip / 聚合在运行时作用在它上面
        toggle: Toggle = .{}, // 这条查询的拦截器开关（no_interceptor / use_interceptor / with_deleted）
        whole_table: bool = false, // all()：按条件删、改时明确要整张表
        lock: LockMode = .none, // for_update()：读的时候锁行
        unions: ?*const SetMember = null, // union_all / union_distinct 接上的查询：最后接的那个，往前一个个连着（在给的分配器里，借用）
        nunions: usize = 0, // 接了几个（不设上限）
        cut_member: bool = false, // 接 UNION 以前就写了 take / skip（只截第一个成员，SQL 里没这种写法）；接了以后写的管整条
        subqs: []const SubPlan = &.{}, // x in 子查询 的子查询（run_query 的最后一个参数给的切片，借用）
        sub: ?SubPlan = null, // 数据源是另一条查询（posts.select(…).where(…)）：内层的计划，plan 时当派生表
        params: []const Value,
        metas: []const MetaFn, // 范围变量的实体元数据（编译期的）：第 0 个是 from 的，后面是显式 join 的
        late: Late = .{}, // 运行时才定的：按键筛、树、去重、换的表名

        /// 成员放在 a 里（数量不限；会话上的查询用会话的分配器，不用给：db.from(…).union_all(另一条)）。
        /// UNION ALL：后面接上另一条查询的结果（两条查询选的行类型一样；成员里不能有 order_by / take / skip；接了以后写的 take / skip 管整条，要排序先 cte 起名再查）
        pub fn union_all(self: Query(G, R, E), a: mem.Allocator, other: $Q2) Query(G, R, E) {
            return self.set_op(a, other, true);
        }

        /// UNION：同 union_all，去掉重复的行（union 是 basalt 的关键字）
        pub fn union_distinct(self: Query(G, R, E), a: mem.Allocator, other: $Q2) Query(G, R, E) {
            return self.set_op(a, other, false);
        }

        fn set_op(self: Query(G, R, E), a: mem.Allocator, other: $Q2, all: bool) Query(G, R, E) {
            comptime {
                if (Q2.Row != R) #compile_error("union: both queries must select the same row type");
            }
            var q = self;
            if (q.nunions == 0 and (q.tree.limit != null or q.tree.offset != null)) q.cut_member = true;
            const m = mem.create(a, SetMember);
            m.* = .{ .sub = other.as_sub(), .all, .prev = q.unions };
            q.unions = m;
            q.nunions += 1;
            return q;
        }

        // 这条查询当别的查询的一部分（派生表、UNION 的成员）：编译期的计划、自己的参数、take / skip
        pub fn shape(self: Query(G, R, E)) Shapes(R) {
            _ = self;
            return .{};
        }

        pub fn own_table(self: Query(G, R, E)) FreeAt {
            return .{ .sub = self.as_sub() };
        }

        /// 这条查询当视图：只留下类型（query.view 的声明，编译器接上的；自己不用写）
        pub fn as_view(self: Query(G, R, E)) View(G, E, R) {
            _ = self;
            return .{};
        }

        pub fn as_sub(self: Query(G, R, E)) SubPlan {
            return .{
                .base = self.base,
                .params = self.params,
                .toggle = self.toggle,
                .limit = self.tree.limit,
                .offset = self.tree.offset,
                .agg = self.tree.agg,
                .bounded = self.bounded(),
                .whole = (comptime R == E) and self.tree.select.len == 0 and self.tree.nested.len == 0,
                .names = comptime source_columns(G, R),
                .late = self.late,
                .meta = self.metas[0],
                .has_unions = self.nunions != 0,
                .nested_source = self.sub != null
                    or self.late.joined.has_sub
                    or self.subqs.len != 0
                    or self.reads_queries()
            };
        }

        // 子查询直接读的源里有查询（first.any(|b| => …) 的 first 是一条查询）
        fn reads_queries(self: *const Query(G, R, E)) bool {
            for f in self.late.frees { if (f.sub != null) return true; }
            return false;
        }

        /// 起个名字（WITH 名字 AS (…)，对照 easy-query 的 db.with）：当数据源、join 进来时写成名字，定义提到语句最前面；
        /// 现在就计划好（带着它自己的源、join 的查询），所以 CTE 能一层层建在别的 CTE 上。a 要活到用完它的查询执行完
        pub fn cte(self: Query(G, R, E), a: mem.Allocator, name: []const u8) !Cte(G, R) {
            comptime {
                if (#type_kind(R) != .struct_) #compile_error("a CTE selects named columns: select .{ .n = … }");
                if (has_nested) #compile_error("a query with a nested projection can't be a CTE");
            }
            const def = mem.create(a, CteDef);
            def.* = .{ .name = name, .sel = try self.plan(a), .names = comptime source_columns(G, R) };
            return .{ .def = def };
        }

        /// 读的时候锁住读到的行直到事务结束（SELECT … FOR UPDATE）。不在事务里报 lock_needs_transaction：语句一完锁就放了；
        /// SQLite 没有行锁，报 unsupported
        pub fn for_update(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.lock = .update;
            return q;
        }

        /// 共享锁（FOR SHARE）：别的事务还能读、能再加共享锁，改不了这些行，直到这个事务结束
        pub fn for_share(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.lock = .share;
            return q;
        }

        /// 改这些行、但不动主键（PostgreSQL 的 FOR NO KEY UPDATE）：别的事务还能插入引用这一行的子行；别的库报 unsupported
        pub fn for_no_key_update(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.lock = .no_key_update;
            return q;
        }

        /// 只保证这些行的主键不变（PostgreSQL 的 FOR KEY SHARE）；别的库报 unsupported
        pub fn for_key_share(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.lock = .key_share;
            return q;
        }

        /// 根实体的这几个字段一样的只要第一行（PostgreSQL 的 DISTINCT ON）：哪一行在前按 order_by（这几个字段自动排在最前面）；别的库报 unsupported
        pub fn distinct_on(self: Query(G, R, E), comptime fields: []const []const u8) Query(G, R, E) {
            var q = self;
            q.late.distinct_on = fields;
            return q;
        }

        /// 优化器提示：SELECT 后面的 /*+ … */（MySQL；PostgreSQL 要装 pg_hint_plan）。原样写进语句，所以只收编译期的字符串
        pub fn optimizer_hint(self: Query(G, R, E), comptime hint: []const u8) Query(G, R, E) {
            comptime {
                if (hint.contains("*/")) #compile_error("optimizer_hint: the hint can't contain '*/'");
            }
            var q = self;
            q.late.hint = hint;
            return q;
        }

        /// 去掉重复的结果行（SELECT DISTINCT）
        pub fn distinct_rows(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.late.dedupe = true;
            return q;
        }

        /// 同 for_update，碰到别的事务锁着的行立即报错（NOWAIT），不排队
        pub fn for_update_nowait(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.lock = .update_nowait;
            return q;
        }

        /// 同 for_update，跳过别的事务锁着的行（SKIP LOCKED）：几个工作者从同一张表领任务
        pub fn for_update_skip_locked(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.lock = .update_skip_locked;
            return q;
        }

        /// 按条件删、改（delete_where / update_where）时明确要整张表：查询里没写 where 的不加 all() 报 no_where_condition，
        /// 免得少写一句条件就删光、改光
        pub fn all(self: Query(G, R, E)) Query(G, R, E) {
            var q = self;
            q.whole_table = true;
            return q;
        }

        /// 按条件删、改之前：没写 where（也没 take、where_key）又没 all() 是错误
        pub fn check_bulk(self: *const Query(G, R, E)) !void {
            if (!self.bounded()) return error.no_where_condition;
        }

        // take(n)、where_key 也算；存下来接着写的看里面那条
        fn bounded(self: *const Query(G, R, E)) bool {
            return self.tree.wheres.len != 0 or self.whole_table or self.tree.limit != null or self.late.keys != null
                or (if (self.sub) |*s| s.bounded else false);
        }

        /// 按主键筛一行（对照 easy-query 的 whereKey）：复合主键给 .{ .tenant_id = …, .id = … }
        pub fn where_key(self: Query(G, R, E), a: mem.Allocator, key: KeyOf(E)) Query(G, R, E) {
            return self.where_keys(a, &.{key});
        }

        /// 按一组主键筛（whereKeys）：一列的主键是 IN，复合主键是各组的 OR；空的一行都不匹配
        pub fn where_keys(self: Query(G, R, E), a: mem.Allocator, keys: []const KeyOf(E)) Query(G, R, E) {
            var q = self;
            const rows = mem.alloc(a, []const Value, keys.len);
            for k, i in keys, [0..) { rows[i] = key_values(E, a, k); }
            q.late.keys = rows;
            return q;
        }

        /// 根实体的 field 在这组值里（fill_many / fill_one 按父行的键读子行用）；空的一行都不匹配
        pub fn where_in(
            self: Query(G, R, E), a: mem.Allocator, comptime field: []const u8, values: []const Value
        ) Query(G, R, E) {
            var q = self;
            const rows = mem.alloc(a, []const Value, values.len);
            for v, i in values, [0..) { rows[i] = mem.dupe(a, Value, &.{v}); }
            q.late.keys = rows;
            q.late.key_field = field;
            return q;
        }

        /// 某个节点的全部下级（对照 easy-query 的 descendantsOf）：key / parent 是根实体的字段，self_too 时含它自己；之后照常 where、select、to_tree
        pub fn descendants_of(
            self: Query(G, R, E), comptime key: []const u8, comptime parent: []const u8, at: $K, self_too: bool
        ) Query(G, R, E) {
            var q = self;
            q.late.tree_of = .{ .key = key, .parent = parent, .at = value_of(at), .down = true, .self_too = self_too };
            return q;
        }

        /// 某个节点的全部上级（ancestorsOf）
        pub fn ancestors_of(
            self: Query(G, R, E), comptime key: []const u8, comptime parent: []const u8, at: $K, self_too: bool
        ) Query(G, R, E) {
            var q = self;
            q.late.tree_of = .{ .key = key, .parent = parent, .at = value_of(at), .down = false, .self_too = self_too };
            return q;
        }

        /// 前面的条件挑出来的那些行，连着它们的全部下级（down 是 false 时是上级）；levels：最多几层。条件只管从哪些行出发
        pub fn with_tree(
            self: Query(G, R, E), comptime key: []const u8, comptime parent: []const u8, down: bool, levels: ?u32,
            step: ?*const SubPlan
        ) Query(G, R, E) {
            var q = self;
            q.late.tree_of = .{
                .key = key,
                .parent = parent,
                .at = .null_,
                .down,
                .self_too = true,
                .whole = true,
                .levels,
                .step
            };
            return q;
        }

        /// 最多 n 行（LIMIT）
        pub fn take(self: Query(G, R, E), n: u64) Query(G, R, E) {
            var q = self;
            q.tree.limit = n;
            return q;
        }

        /// 回收站：@SoftDelete 已删的行也读出来（关掉这条查询上的内置拦截器 softDelete）
        pub fn with_deleted(self: Query(G, R, E)) Query(G, R, E) {
            return self.no_interceptor(soft_delete_name);
        }

        /// 这条查询关掉一个拦截器（按名字；受保护的也能这样关）
        pub fn no_interceptor(self: Query(G, R, E), name: []const u8) Query(G, R, E) {
            var q = self;
            q.toggle.add_skip(name);
            return q;
        }

        /// 这条查询打开一个拦截器（默认关着的也打开）
        pub fn use_interceptor(self: Query(G, R, E), name: []const u8) Query(G, R, E) {
            var q = self;
            q.toggle.add_use(name);
            return q;
        }

        /// 这条查询按 t 开关拦截器（Toggle.skip_all() 全关：受保护的还在）
        pub fn with_interceptors(self: Query(G, R, E), t: Toggle) Query(G, R, E) {
            var q = self;
            q.toggle = q.toggle.then(t);
            return q;
        }

        /// 跳过前 n 行（OFFSET）
        pub fn skip(self: Query(G, R, E), n: u64) Query(G, R, E) {
            var q = self;
            q.tree.offset = n;
            return q;
        }

        fn with_vars(self: *const Query(G, R, E), a: mem.Allocator) Tree {
            var t = self.tree;
            const vars = mem.alloc(a, Var, self.metas.len);
            for i in [0..self.metas.len) {
                const at = self.late.table_at(i);
                vars[i] = .{
                    .name = "",
                    .meta = self.metas[i],
                    .at = if (at.empty()) null else &mem.dupe(a, TableAt, &.{at})[0]
                };
            }
            t.vars = vars;
            return t;
        }

        /// 聚合（查询值上的 .count() / .sum() / .min() / .max() / .avg()）：结果只有一行一列。count 是 i64；sum / min / max 是选的值的类型（没有行时是 null，所以是 ?）；avg 是 ?f64
        pub fn count(self: Query(G, R, E)) Query(G, i64, E) {
            return self.aggregate(i64, .count);
        }

        pub fn sum(self: Query(G, R, E)) Query(G, Opt(R), E) {
            return self.aggregate(Opt(R), .sum);
        }

        pub fn min(self: Query(G, R, E)) Query(G, Opt(R), E) {
            return self.aggregate(Opt(R), .min);
        }

        pub fn max(self: Query(G, R, E)) Query(G, Opt(R), E) {
            return self.aggregate(Opt(R), .max);
        }

        pub fn avg(self: Query(G, R, E)) Query(G, ?f64, E) {
            return self.aggregate(?f64, .avg);
        }

        /// 不同的值有几个（COUNT(DISTINCT 值)，NULL 不算）：没有行时是 0
        pub fn count_distinct(self: Query(G, R, E)) Query(G, i64, E) {
            return self.aggregate(i64, .count_distinct);
        }

        /// 有没有行（用 scalar 取）：SELECT COUNT(*) > 0 FROM (… LIMIT 1) x，碰到第一行就停
        pub fn any(self: Query(G, R, E)) Query(G, bool, E) {
            return self.aggregate(bool, .any);
        }

        /// collect first：只要第一行（LIMIT 1）；用 fetch_one 取
        pub fn first(self: Query(G, R, E)) Query(G, R, E) {
            return self.take(1);
        }

        // UNION 的成员：各自的计划带上自己的参数；成员（包括第一条）不能有排序、分页、聚合
        fn union_parts(self: *const Query(G, R, E), a: mem.Allocator, first: Select) ![]const SetOp {
            if (first.order.len != 0 or self.cut_member) return error.union_member_ordered;
            const out = mem.alloc(a, SetOp, self.nunions);
            // 连着的是从最后接的往前：倒着填
            var at = self.unions;
            var i = self.nunions;
            while (at) |m| : (at = m.prev) {
                i -= 1;
                const u = m.sub;
                if (u.base.order.len != 0 or u.limit != null or u.offset != null or u.agg != .none or u.has_unions)
                    return error.union_member_ordered;
                const p = mem.create(a, Select);
                p.* = try u.plan(a);
                out[i] = .{ .all = m.all, .sel = p };
            }
            return out;
        }

        fn aggregate(self: Query(G, R, E), R2: type, kind: Agg) Query(G, R2, E) {
            var out: Query(G, R2, E) = undefined;
            for f in #fields(Query(G, R, E)) { #field(out, f.name) = #field(self, f.name); } // 只有结果行的类型变，别的一样不落
            out.tree.agg = kind;
            return out;
        }

        // ---- 查询值当数据源：posts.select(|p| => .{ … }).where(|t| => …).select(…)（编译器看到 Entity 和 run_query 就当 SQL 源）

        pub const Entity = R;
        pub const Methods = ColMethods;
        pub const skips: []const []const u8 = &.{};

        /// 外层查询的范围变量是内层的结果行：字段就是列（派生表里按字段名起了别名）
        pub fn meta() *const Meta {
            return MetaIn(G, R).get();
        }

        pub fn param(self: Query(G, R, E), v: $T) Value {
            _ = self;
            return value_of(v);
        }

        /// left join 进来时（编译器包一下）：范围变量是 ?行，带着这条查询的计划
        pub fn left(self: Query(G, R, E)) LeftQuery(Query(G, R, E)) {
            return .{ .q = self };
        }

        /// 结果行是实体时（整行的查询）沿它的关系导航：给 lambda 里的字段推类型
        pub fn rel(self: Query(G, R, E), comptime name: []const u8) Src(G, RelTarget(G, R, name), false, &.{}) {
            _ = self;
            return .{};
        }

        /// (查询).group_by(…)：分组的源是这条查询（派生表）
        pub fn grouped_by(self: Query(G, R, E), f: Fn(R) $K2) GroupSrc(G, R, K2) {
            _ = f;
            return .{ .sub = self.as_sub() };
        }

        /// (查询).join(另一个源, …).group_by(|x, o| => …)：第一张是这条查询的派生表
        pub fn group_join(
            self: Query(G, R, E), joins: *const $J, f: $F
        ) GroupSrcs(G, R, Query(G, R, E), J, #return_type(F)) {
            _ = f;
            return .{ .sub = self.as_sub(), .joined = Joined.of(joins) };
        }

        pub fn run_query(
            self: Query(G, R, E),
            comptime tree: Tree,
            params: []const Value,
            f: Fn(R) $R2,
            subs: []const SubPlan = &.{},
            frees: []const FreeAt = &.{}
        ) Query(G, R2, R) {
            _ = f;
            comptime {
                if (has_nested) #compile_error("a query with a nested projection can't be the source of another query");
                const code = tree_problem(tree, &.{Query(G, R, E).meta});
                if (code != 0) #compile_error(problem_message(code));
            }
            return with_subs(
                Query(G, R2, R),
                .{
                    .tree = tree,
                    .base = comptime base_plan(tree, &.{Query(G, R, E).meta}),
                    .params = params,
                    .metas = comptime &.{Query(G, R, E).meta},
                    .sub = self.as_sub()
                },
                subs,
                frees
            );
        }

        /// (查询).join(另一个源, |x, o| => …)：这条查询是派生表，接着连
        pub fn run_join(
            self: Query(G, R, E),
            comptime tree: Tree,
            params: []const Value,
            joins: *const $J,
            f: $F,
            subs: []const SubPlan = &.{},
            frees: []const FreeAt = &.{}
        ) Query(G, #return_type(F), R) {
            _ = f;
            return joined_query(G, R, Query(G, R, E), self.as_sub(), tree, params, joins, subs, frees, #return_type(F));
        }

        // 子查询直接读的源各换成了什么
        fn slots(self: *const Query(G, R, E), a: mem.Allocator) ![]const TableAt {
            const out = mem.alloc(a, TableAt, self.late.frees.len);
            for f, i in self.late.frees, [0..) {
                out[i] = f.at;
                const sub = f.sub ?? continue; // 读的是一条查询：当派生表
                const t = mem.create(a, TableRef);
                t.* = try sub.derived(a, "");
                out[i] = .{ .query = t };
            }
            return out;
        }

        pub fn plan(self: *const Query(G, R, E), a: mem.Allocator) !Select {
            var sel = try self.late.settle(a, self.base.*, self.params, self.toggle, self.metas[0]);
            sel.lock = if (self.tree.agg == .none) self.lock else .none; // 数一数、求和不带锁：PostgreSQL 不许聚合锁行
            sel.slots = try self.slots(a);
            if (self.sub) |s| {
                if (!try s.merge(a, &sel, self.tree.agg == .none)) sel.from = try s.derived(a, sel.from.alias);
            }
            if (self.late.joined.has_sub) { // join 进来的查询：那张表换成派生表（别名同第 k 个范围变量）
                const joins = mem.dupe(a, Join, sel.joins);
                for k in [0..self.late.joined.len) {
                    const js = self.late.joined.item(k).sub ?? continue;
                    const alias = alias_name(a, k + 1);
                    for *j in joins {
                        if (j.table.alias == alias) j.table = try js.derived(a, alias);
                    }
                }
                sel.joins = joins;
            }
            if (self.nunions != 0) sel.unions = try self.union_parts(a, sel);
            if (self.subqs.len != 0) { // x in 子查询：各自的计划带上自己的参数
                const subs = mem.alloc(a, Select, self.subqs.len);
                for *u, i in self.subqs, [0..) {
                    if (u.agg != .none) return error.unsupported_subquery;
                    subs[i] = try u.plan(a);
                }
                sel.subs = subs;
            }
            if (self.tree.agg == .any) {
                if (self.tree.nested.len > 0) return error.unsupported_aggregate;
                var whole = sel; // 查询自己的 take / skip 算数（skip 10 以后还有没有）
                whole.limit = self.tree.limit;
                whole.offset = self.tree.offset;
                return any_rows(
                    a,
                    if (self.nunions != 0 and (whole.limit != null or whole.offset != null)) limited_union(a, whole)
                        else whole
                );
            }
            if (self.tree.agg != .none) {
                // take / skip 再聚合：SQL 里 LIMIT 在聚合之后，结果和想的不一样（count 还是全部）——不悄悄丢掉，要的话先当源：q.take(n).select(…) 再聚合
                if (self.tree.limit != null or self.tree.offset != null) return error.aggregate_with_limit;
                if (self.late.dedupe or self.late.distinct_on.len != 0 or self.nunions != 0 or sel.group.len > 0)
                    return derived_agg(a, sel, self.tree.agg, self.tree.select.len == 0); // 去重、UNION、分组以后再聚合：派生表
                return apply_agg(a, sel, self.tree.agg, self.tree.select.len == 0, self.tree.nested.len > 0);
            }
            sel.limit = self.tree.limit;
            sel.offset = self.tree.offset;
            return if (self.nunions != 0 and (sel.limit != null or sel.offset != null)) limited_union(a, sel) else sel;
        }

        /// 分页的总行数那一条（不管 take / skip）：见 translate.count_rows
        pub fn plan_count(self: *const Query(G, R, E), a: mem.Allocator) !Select {
            if (self.tree.agg != .none) return error.page_of_aggregate;
            var c = self.*;
            c.tree.limit = null;
            c.tree.offset = null;
            return count_rows(a, try c.plan(a));
        }

        /// 范围变量 owner（主查询是 0，两层的是外一层嵌套投影的变量号）的行里字段 name 对应的嵌套投影是树里的第几项
        pub fn nested_index(self: *const Query(G, R, E), name: []const u8, owner: i64) ?usize {
            for t, i in self.tree.nested, [0..) {
                const o = self.tree.nodes[t.owner];
                if (t.field == name and o.kind == .var_ and o.n == owner) return i;
            }
            return null;
        }

        /// 第 ti 个嵌套投影的子查询（keys 是主查询读到的父键）
        pub fn plan_nested(self: *const Query(G, R, E), a: mem.Allocator, ti: usize, keys: []const Value) !Select {
            const t = self.with_vars(a);
            var sel = try plan_nested(a, &t, ti, keys, self.params);
            sel.slots = try self.slots(a);
            return sel;
        }
    };
}

/// select 里的导航、子查询、关系上的聚合在 lambda 里的替身，只为推结果的类型（值是 SQL 算的，这些方法不会真的跑）：
/// 编译器把 u.company.name 换成 源.rel("company").shape().nav_of(|c| => c.name)，u.posts.max(|p| => p.score) 换成 …max_of(…)。
/// 没有行时是 null 的都是 ?R。每个源（表、查询、CTE）都用 shape() 给出这一份；E 是它的一行
pub fn Shapes(E: type) type {
    return struct {
        pub fn nav_of(_: Self, f: Fn(E) $R) Opt(R) { _ = f; return null; }
        /// 一路都是 required 的关系（INNER JOIN）：不可空
        pub fn nav_req_of(_: Self, f: Fn(E) $R) R { _ = f; return undefined; }
        pub fn sum_of(_: Self, f: Fn(E) $R) Opt(R) { _ = f; return null; }
        pub fn sum_distinct_of(_: Self, f: Fn(E) $R) Opt(R) { _ = f; return null; }
        pub fn min_of(_: Self, f: Fn(E) $R) Opt(R) { _ = f; return null; }
        pub fn max_of(_: Self, f: Fn(E) $R) Opt(R) { _ = f; return null; }
        pub fn avg_of(_: Self, f: Fn(E) $R) ?f64 { _ = f; return null; }
        pub fn avg_distinct_of(_: Self, f: Fn(E) $R) ?f64 { _ = f; return null; }
        pub fn join_text_of(_: Self, f: Fn(E) $R) ?[]const u8 { _ = f; return null; }
        pub fn join_text_distinct_of(_: Self, f: Fn(E) $R) ?[]const u8 { _ = f; return null; }
    };
}

/// 起了名字的查询（Query.cte / recursive 给的）：当数据源（big.where(…)）、join 进来（.join(totals, |u, t| => …)）时写成名字
pub fn Cte(G: type, R: type) type {
    return struct {
        def: *CteDef,
        pub const Schema = G; // 结果行是实体时关系照样按它找
        pub const Row = R;
        pub const Entity = R;
        pub const Methods = ColMethods;
        pub const skips: []const []const u8 = &.{};

        pub fn meta() *const Meta {
            return MetaIn(G, R).get();
        }

        pub fn param(self: Cte(G, R), v: $T) Value {
            _ = self;
            return value_of(v);
        }

        pub fn shape(self: Cte(G, R)) Shapes(R) {
            _ = self;
            return .{};
        }

        pub fn own_table(self: Cte(G, R)) FreeAt {
            return .{ .sub = self.as_sub() };
        }

        /// 递归的部分（recursive 给的 CTE 上；WITH RECURSIVE 里 UNION ALL 后面那一段）：next 的数据源就是这个 CTE 自己，
        /// 每一轮拿上一轮的行再走一步，直到走不出新的行。当场计划好（next 借着的东西这时都还在），两边选的行要一样
        pub fn step(self: Cte(G, R), a: mem.Allocator, next: $Q2) !void {
            comptime {
                if (Q2.Row != R)
                    #compile_error("recursive: the recursive part selects the same row type as the anchor");
            }
            self.def.step = try next.plan(a);
        }

        pub fn as_sub(self: Cte(G, R)) SubPlan {
            return .{
                .base = &self.def.sel,
                .params = &.{},
                .names = self.def.names,
                .meta = Cte(G, R).meta,
                .cte = self.def
            };
        }

        /// 结果行是实体时沿它的关系导航：给 lambda 里的字段推类型
        pub fn rel(self: Cte(G, R), comptime name: []const u8) Src(G, RelTarget(G, R, name), false, &.{}) {
            _ = self;
            return .{};
        }

        pub fn left(self: Cte(G, R)) LeftQuery(Cte(G, R)) {
            return .{ .q = self };
        }

        pub fn grouped_by(self: Cte(G, R), f: Fn(R) $K2) GroupSrc(G, R, K2) {
            _ = f;
            return .{ .sub = self.as_sub() };
        }

        pub fn group_join(
            self: Cte(G, R), joins: *const $J, f: $F
        ) GroupSrcs(G, R, Cte(G, R), J, #return_type(F)) {
            _ = f;
            return .{ .sub = self.as_sub(), .joined = Joined.of(joins) };
        }

        /// (查询).join(另一个源, |x, o| => …)：这条查询是派生表，接着连
        pub fn run_join(
            self: Cte(G, R),
            comptime tree: Tree,
            params: []const Value,
            joins: *const $J,
            f: $F,
            subs: []const SubPlan = &.{},
            frees: []const FreeAt = &.{}
        ) Query(G, #return_type(F), R) {
            _ = f;
            return joined_query(G, R, Cte(G, R), self.as_sub(), tree, params, joins, subs, frees, #return_type(F));
        }

        pub fn run_query(
            self: Cte(G, R),
            comptime tree: Tree,
            params: []const Value,
            f: Fn(R) $R2,
            subs: []const SubPlan = &.{},
            frees: []const FreeAt = &.{}
        ) Query(G, R2, R) {
            _ = f;
            comptime {
                const code = tree_problem(tree, &.{Cte(G, R).meta});
                if (code != 0) #compile_error(problem_message(code));
            }
            return with_subs(
                Query(G, R2, R),
                .{
                    .tree = tree,
                    .base = comptime base_plan(tree, &.{Cte(G, R).meta}),
                    .params = params,
                    .metas = comptime &.{Cte(G, R).meta},
                    .sub = self.as_sub()
                },
                subs,
                frees
            );
        }
    };
}

/// 递归的 CTE（WITH RECURSIVE，对照 easy-query 的 withRecursive）：锚点 UNION ALL 递归部分，递归部分的源是它自己。
/// 分两步写，都在同一个函数里（2026-12-24 改：以前递归部分是一个返回查询的 lambda——查询值借着写它的函数，
/// lambda 返回以后它连接的源、参数就不在了）：
///
///     const seq = try query.recursive(a, "seq", companies.where(|c| => c.id == 1).select(|c| => .{ .n = c.id }));
///     try seq.step(a, seq.where(|x| => x.n < 5).select(|x| => .{ .n = x.n + 1 }));
pub fn recursive(a: mem.Allocator, name: []const u8, anchor: $Q) !Cte(Q.Schema, Q.Row) {
    const def = mem.create(a, CteDef);
    def.* = .{ .name = name, .sel = try anchor.plan(a), .names = comptime source_columns(Q.Schema, Q.Row) };
    return .{ .def = def };
}

/// 内存里的一串行当 CTE（db.values）：列是 T 的字段
pub fn given_rows(G: type, a: mem.Allocator, name: []const u8, items: []const $T) Cte(G, T) {
    if (#type_kind(T) != .struct_) #compile_error("db.values takes structs, a field for each column: '.{ .id = x }'");
    if (!#is_anon(T) and #attr(T, RowShape) == null and #attr(T, Table) == null) // 起了名字的结构体平常是一列 JSON
        #compile_error($"db.values: say that '{#type_name(T)}' is a row, a column for each field: '@query.Row' on the line above it");
    const width = comptime #fields(T).len;
    const values = mem.alloc(a, Value, items.len * width);
    for *x, i in items, [0..) {
        for f, k in #fields(T), [0..) { values[i * width + k] = value_of(#field(x, f.name)); }
    }
    const def = mem.create(a, CteDef);
    def.* = .{
        .name = name, .sel = .{ .items = &.{}, .from = .{ .name = "" } }, .names = comptime source_columns(G, T),
        .rows = .{ .types = comptime column_types(T), .values }
    };
    return .{ .def = def };
}

fn column_types(T: type) []const ColType {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const out = mem.alloc(fb.allocator(), ColType, #fields(T).len);
    for f, i in #fields(T), [0..) { out[i] = col_type(f.type, .{}, false); }
    return out;
}

/// 整行选出来的查询：CTE 接上会话用（db.values）
pub fn all_of(c: $C) AllOf(C.Schema, C.Row) {
    return c.select(|x| => x);
}

pub fn AllOf(G: type, T: type) type {
    return Query(G, T, T);
}

/// left join 进来的查询（Query.left() 给的）：范围变量是 ?行；元数据、计划同那条查询
pub fn LeftQuery(Q: type) type {
    return struct {
        q: Q,
        pub const Entity = ?Q.Row;
        pub const Methods = ColMethods;
        pub const skips: []const []const u8 = &.{};

        pub fn meta() *const Meta {
            return Q.meta();
        }

        pub fn as_sub(self: LeftQuery(Q)) SubPlan {
            return self.q.as_sub();
        }
    };
}

/// 分页的结果（page 给的）：这一页的行和不分页时一共几行
pub fn Page(Row: type) type {
    return struct {
        total: u64,
        @also_called("items", "data", "results", "content", "list")
        rows: []Row,
    };
}

/// 可空化：已经是 ?T 的不再套一层（sum / min / max 在没有行时是 null）
pub fn Opt(T: type) type {
    if (#type_kind(T) == .optional) return T;
    return ?T;
}

/// 嵌套投影的占位类型（select 里 `.posts = u.posts.select(|p| => …)` 在结果行里的字段）：items 是子查询的结果；
/// E 是子行的实体（子行下面还有一层时按它的主键拼孙行）。写成 JSON 就是一个数组（"tags": ["a", "b"]），没有 items 那一层。
/// 行自己起了名字（@Row struct）时字段这么写：tags: query.Nested([]const u8, Tag)
pub fn Nested(R: type, E: type) type {
    return struct {
        pub const Item = R;
        pub const Entity = E;
        pub const is_nested = true;
        items: []const R = &.{},

        pub fn json_write(self: Self, w: io.Writer, opts: json.Options) !void {
            try json.write_with(w, self.items, opts);
        }

        pub fn json_parse(p: *json.Parser) !Self {
            return .{ .items = try p.read([]const R) };
        }
    };
}

/// Nested(R, E) 的 R、E（类型函数：循环里的 f.type 不能直接点出里面的类型）
pub fn ItemOf(N: type) type {
    return N.Item;
}

pub fn EntityOf(N: type) type {
    return N.Entity;
}

pub fn has_nested_field(R: type) bool {
    if (#type_kind(R) != .struct_) return false;
    for f in #fields(R) {
        if (#has_decl(f.type, "is_nested")) return true;
    }
    return false;
}

/// 组里的和、最大最小是什么类型：组里至少有一行，值本身不可空的就不可空；键是 rollup / cube 的例外（空表上那一行总计）
pub fn SumOf(K: type, R: type) type {
    if (#type_kind(K) == .struct_) { if (#attr(K, Subtotals) != null) return Opt(R); }
    return R;
}

/// 平均是小数，可空不可空同上
pub fn AvgOf(K: type, R: type) type {
    return if (#type_kind(SumOf(K, R)) == .optional) ?f64 else f64;
}

/// 分组以后的 g（只为了在 lambda 里推类型：key 字段、聚合方法；翻译在 translate 里，这些函数体从不运行）
pub fn GroupView(E: type, K: type) type {
    return struct {
        key: K,

        /// 组里几行；给了条件是满足条件的几行（COUNT(CASE WHEN 条件 THEN 1 END)）
        pub fn count(self: GroupView(E, K), f: ?Fn(E) bool = null) i64 {
            _ = self;
            _ = f;
            return 0;
        }

        /// 组里不同的值有几个（COUNT(DISTINCT 值)，NULL 不算）
        pub fn count_distinct(self: GroupView(E, K), f: Fn(E) $R) i64 {
            _ = self;
            _ = f;
            return 0;
        }

        /// 组里的文字拼成一段（GROUP_CONCAT / string_agg）：sep 是字符串字面量；空的组是 null
        pub fn join_text(self: GroupView(E, K), f: Fn(E) $R, sep: []const u8) ?[]const u8 {
            _ = self;
            _ = f;
            _ = sep;
            return null;
        }

        pub fn join_text_distinct(self: GroupView(E, K), f: Fn(E) $R, sep: []const u8) ?[]const u8 {
            _ = self;
            _ = f;
            _ = sep;
            return null;
        }

        /// 组里不同的值的和、平均（SUM(DISTINCT 值)）
        pub fn sum_distinct(self: GroupView(E, K), f: Fn(E) $R) SumOf(K, R) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn avg_distinct(self: GroupView(E, K), f: Fn(E) $R) AvgOf(K, R) {
            _ = self;
            _ = f;
            return undefined;
        }

        /// 组里的和、最小、最大、平均。组里至少有一行：值本身不可空的，它们也不可空（同内存里的 Group）
        pub fn sum(self: GroupView(E, K), f: Fn(E) $R) SumOf(K, R) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn min(self: GroupView(E, K), f: Fn(E) $R) SumOf(K, R) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn max(self: GroupView(E, K), f: Fn(E) $R) SumOf(K, R) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn avg(self: GroupView(E, K), f: Fn(E) $R) AvgOf(K, R) {
            _ = self;
            _ = f;
            return undefined;
        }
    };
}

/// group_by 返回的源：Entity 是 GroupView，run_query 收 select 的 lambda（参数是 g）
pub fn GroupSrc(G: type, E: type, K: type) type {
    return struct {
        pub const Schema = G;
        sub: ?SubPlan = null, // 分组的是一条查询 / CTE（big.group_by(…)）：plan 时当派生表
        at: TableAt = .{},
        pub const Entity = GroupView(E, K);
        pub const Methods = ColMethods;
        pub const Base = E; // 分组前的实体（查询的根实体）

        pub fn meta() *const Meta {
            return MetaIn(G, E).get();
        }

        pub fn param(self: GroupSrc(G, E, K), v: $T) Value {
            _ = self;
            return value_of(v);
        }

        pub fn run_query(
            self: GroupSrc(G, E, K), comptime tree: Tree, params: []const Value, f: Fn(Entity) $R
        ) Query(G, R, E) {
            _ = f;
            comptime {
                const code = tree_problem(tree, &.{GroupSrc(G, E, K).meta});
                if (code != 0) #compile_error(problem_message(code));
            }
            return .{
                .tree = tree,
                .base = comptime base_plan(tree, &.{GroupSrc(G, E, K).meta}),
                .params = params,
                .metas = comptime &.{GroupSrc(G, E, K).meta},
                .sub = self.sub,
                .late = .{ .first = self.at }
            };
        }
    };
}

/// join 以后分组的 g：聚合的 lambda 收各个范围变量（g.sum(|o, b| => o.total)），参数的类型由编译器给
pub fn GroupRows(K: type) type {
    return struct {
        key: K,

        /// 组里几行
        pub fn count(self: GroupRows(K)) i64 {
            _ = self;
            return 0;
        }

        /// g.count(|o, b| => 条件)：满足条件的几行（COUNT(CASE WHEN 条件 THEN 1 END)）
        pub fn count_if(self: GroupRows(K), f: $F) i64 {
            _ = self;
            _ = f;
            return 0;
        }

        /// 组里不同的值有几个（COUNT(DISTINCT 值)，NULL 不算）
        pub fn count_distinct(self: GroupRows(K), f: $F) i64 {
            _ = self;
            _ = f;
            return 0;
        }

        /// 组里不同的值的和、平均（SUM(DISTINCT 值)）
        pub fn sum_distinct(self: GroupRows(K), f: $F) SumOf(K, #return_type(F)) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn avg_distinct(self: GroupRows(K), f: $F) AvgOf(K, #return_type(F)) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn sum(self: GroupRows(K), f: $F) SumOf(K, #return_type(F)) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn min(self: GroupRows(K), f: $F) SumOf(K, #return_type(F)) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn max(self: GroupRows(K), f: $F) SumOf(K, #return_type(F)) {
            _ = self;
            _ = f;
            return undefined;
        }

        pub fn avg(self: GroupRows(K), f: $F) AvgOf(K, #return_type(F)) {
            _ = self;
            _ = f;
            return undefined;
        }

        /// 组里的值拼成一段文字（GROUP_CONCAT / string_agg）
        pub fn join_text(self: GroupRows(K), f: $F, sep: []const u8) ?[]const u8 {
            _ = self;
            _ = f;
            _ = sep;
            return null;
        }

        pub fn join_text_distinct(self: GroupRows(K), f: $F, sep: []const u8) ?[]const u8 {
            _ = self;
            _ = f;
            _ = sep;
            return null;
        }
    };
}

/// group_join 返回的源：S 是 from 的数据源的类型（表或者一条查询），E 是它的行，J 是连接的源的元组
pub fn GroupSrcs(G: type, E: type, S: type, J: type, K: type) type {
    return struct {
        sub: ?SubPlan = null, // 第一张是一条查询 / CTE：plan 时当派生表
        first: TableAt = .{}, // from 的那张表换成哪一张
        joined: Joined = .{}, // 连接进来的各个源（指回调用处，借用）
        pub const Entity = GroupRows(K);
        pub const Schema = G;
        pub const Base = E;
        pub const Methods = ColMethods;

        pub fn meta() *const Meta {
            return S.meta();
        }

        pub fn param(self: GroupSrcs(G, E, S, J, K), v: $T) Value {
            _ = self;
            return value_of(v);
        }

        pub fn run_query(
            self: GroupSrcs(G, E, S, J, K), comptime tree: Tree, params: []const Value, f: Fn(Entity) $R
        ) Query(G, R, E) {
            _ = f;
            comptime {
                const code = tree_problem(tree, Tables(S, J).metas);
                if (code != 0) #compile_error(problem_message(code));
            }
            return .{
                .tree = tree,
                .base = comptime base_plan(tree, Tables(S, J).metas, Tables(S, J).skips),
                .params = params,
                .metas = Tables(S, J).metas,
                .sub = self.sub,
                .late = .{ .first = self.first, .joined = self.joined }
            };
        }
    };
}

// 开头的源是一条查询（或 CTE）、后面还连着别的：两边的派生表 plan 时各自换上
fn joined_query(
    G: type, R: type, S: type, first: SubPlan, comptime tree: Tree, params: []const Value, joins: *const $J,
    subs: []const SubPlan,
    frees: []const FreeAt, Out: type
) Query(G, Out, R) {
    comptime {
        const code = tree_problem(tree, Tables(S, J).metas);
        if (code != 0) #compile_error(problem_message(code));
    }
    return with_subs(
        Query(G, Out, R),
        .{
            .tree = tree,
            .base = comptime base_plan(tree, Tables(S, J).metas, Tables(S, J).skips),
            .params = params,
            .metas = Tables(S, J).metas,
            .sub = first,
            .late = .{ .joined = Joined.of(joins) }
        },
        subs,
        frees
    );
}

// 连接进来的各个源：指回调用处的那个元组（编译器交来的是它的地址；查询值借着它，同参数），用到时按下标取——
// 表给“换成哪一张”，查询 / CTE 给它的计划（plan 时当派生表）。以前按“最多几张表”定长拷进查询值，现在不设张数的上限
pub const Joined = struct {
    at: ?*const anyopaque = null,
    get: ?*const fn (*const anyopaque, usize) FreeAt = null,
    len: usize = 0,
    has_sub: bool = false, // 里面有查询 / CTE

    pub fn of(joins: *const $J) Joined {
        return .{ .at = joins, .get = JoinedOf(J).get, .len = #fields(J).len, .has_sub = comptime joins_sub(J) };
    }

    /// 第 k 个连接的源（范围变量 k + 1）
    pub fn item(self: *const Joined, k: usize) FreeAt {
        const f = self.get ?? return .{};
        return f(self.at.!, k);
    }
};

fn JoinedOf(J: type) type {
    return struct {
        pub fn get(p: *const anyopaque, k: usize) FreeAt {
            const joins = p as *const J;
            for f, i in #fields(J), [0..) {
                if (i == k) return ref_of(#field(joins.*, f.name));
            }
            return .{};
        }
    };
}

fn joins_sub(J: type) bool {
    for f in #fields(J) { if (#has_method(f.type, "as_sub")) return true; }
    return false;
}

// 一个连接进来的源是什么：查询、CTE 给它的计划，表给换成的那张
fn ref_of(o: $O) FreeAt {
    if (comptime #has_method(O, "as_sub")) return .{ .sub = o.as_sub() };
    if (comptime #has_method(O, "own_table")) return o.own_table();
    return .{};
}

// from 的源 S 和连接的源的元组 J：各个范围变量的元数据、关掉的拦截器
fn Tables(S: type, J: type) type {
    return struct {
        pub const metas: []const MetaFn = comptime table_metas(S, J);
        pub const skips: []const []const []const u8 = comptime table_skips(S, J);
    };
}

fn table_metas(S: type, J: type) []const MetaFn {
    var out: [#fields(J).len + 1]MetaFn = undefined;
    out[0] = S.meta;
    for f, i in #fields(J), [0..) { out[i + 1] = f.type.meta; }
    const all = out;
    return &all;
}

fn table_skips(S: type, J: type) []const []const []const u8 {
    var out: [#fields(J).len + 1][]const []const u8 = undefined;
    out[0] = S.skips;
    for f, i in #fields(J), [0..) { out[i + 1] = f.type.skips; }
    const all = out;
    return &all;
}

pub const FreeAt = struct { at: TableAt = .{}, sub: ?SubPlan = null };

// 按它筛的那个字段的列；库里转换的列不能当键（要比的是转换以后的值）
fn one_key(a: mem.Allocator, m: *const Meta, field: []const u8) ?[]const []const u8 {
    const f = m.field(field) ?? return null;
    return if (f.read == null) mem.dupe(a, []const u8, &.{f.column}) else null;
}

// 查询上运行时才定的那几样：编译期翻好的计划里没有，自己 plan 和当别的查询的一部分时都要落上去
const Late = struct {
    keys: ?[]const []const Value = null, // where_key / where_keys：按主键筛（各主键的各列的值）
    key_field: []const u8 = "", // 空：keys 是主键的值；不空：keys 是根实体这个字段的一组值（fill_many 的 IN）
    tree_of: ?TreeOf = null, // descendants_of / ancestors_of：一个递归 CTE 的条件
    dedupe: bool = false, // distinct_rows()：SELECT DISTINCT
    distinct_on: []const []const u8 = &.{}, // 根实体的字段
    hint: []const u8 = "",
    frees: []const FreeAt = &.{}, // 子查询直接读的源各换成了什么（run_* 最后一个参数给的切片，借用）
    first: TableAt = .{}, // from 的那张表换成哪一张（源上的 as_table 这些）
    joined: Joined = .{}, // 连接进来的各个源

    // 第 i 个范围变量的表换成哪一张
    fn table_at(self: *const Late, i: usize) TableAt {
        return if (i == 0) self.first else self.joined.item(i - 1).at;
    }

    fn settle(
        self: *const Late, a: mem.Allocator, base: Select, params: []const Value, toggle: Toggle, meta: MetaFn
    ) !Select {
        var sel = base;
        sel.bound = params;
        sel.toggle = toggle;
        sel.distinct_rows = self.dedupe;
        sel.hint = self.hint;
        if (self.distinct_on.len != 0) { // 键要排在 ORDER BY 最前面；已经在里面的不重复写
            const keys = mem.alloc(a, Expr, self.distinct_on.len);
            var order = List(Order).init(a);
            for n, i in self.distinct_on, [0..) {
                const c = (meta().field(n) ?? return error.unknown_field).column;
                keys[i] = col_of(sel.from.alias, c);
                var one = Order{ .expr = keys[i] };
                for o in sel.order {
                    if (o.expr == .col and o.expr.col.name == c and o.expr.col.table == sel.from.alias) one = o;
                }
                order.push(one);
            }
            for o in sel.order {
                var is_key = false;
                for k in keys {
                    if (o.expr == .col and o.expr.col.name == k.col.name and o.expr.col.table == k.col.table)
                        is_key = true;
                }
                if (!is_key) order.push(o);
            }
            sel.distinct_on = keys;
            sel.order = order.to_owned_slice();
        }
        const slots = mem.alloc(a, TableAt, self.frees.len);
        for f, i in self.frees, [0..) { slots[i] = f.at; }
        sel.slots = slots;
        if (sel.where) |w| sel.where = fold_params(a, w, params); // 空值过滤：只看参数的条件按这次的值折掉
        if (sel.having) |h| sel.having = fold_params(a, h, params);
        self.place(a, &sel);
        if (self.tree_of) |tf| {
            const cond = try tree_cond(a, meta(), &sel, tf);
            sel.where = if (tf.whole) cond else and_cond(a, sel.where, cond);
        }
        if (self.keys) |rows| {
            const m = meta();
            const cols = if (self.key_field.len == 0) try pk_columns(a, m)
                else one_key(a, m, self.key_field) ?? return error.unknown_field;
            sel.where = and_cond(a, sel.where, keys_cond(a, sel.from.alias, cols, rows));
        }
        return sel;
    }

    // 第 k 个范围变量的表（别名 tk）换过的写进计划
    fn place(self: *const Late, a: mem.Allocator, sel: *Select) void {
        for k in [0 .. self.joined.len + 1) {
            const t = self.table_at(k);
            if (t.empty()) continue;
            const at = mem.create(a, TableAt);
            at.* = t;
            if (k == 0) {
                sel.from.at = at;
                continue;
            }
            const alias = alias_name(a, k);
            const joins = mem.dupe(a, Join, sel.joins);
            for *j in joins { if (j.table.alias == alias) j.table.at = at; }
            sel.joins = joins;
        }
    }
};

/// UNION 接上的一个成员：它的计划、是 ALL 还是去重、前一个成员
pub const SetMember = struct { sub: SubPlan, all: bool, prev: ?*const SetMember = null };

/// 当数据源的那条内层查询：编译期翻好的计划、它自己的参数和 take / skip；外层 plan 时变成派生表 (SELECT … AS 字段名) t0
pub const SubPlan = struct {
    base: *const Select, // 编译期翻好的（CTE 的是定义里那份）
    params: []const Value,
    toggle: Toggle = .{},
    limit: ?u64 = null,
    offset: ?u64 = null,
    agg: Agg = .none,
    names: []const []const u8, // 内层结果行的字段名：派生表的列名
    late: Late = .{},
    meta: MetaFn, // 根实体
    has_unions: bool = false, // 它自己还接了 UNION
    nested_source: bool = false, // 它自己的源、join、IN 里也有查询：这里带不上那一层，要先 cte(a, 名字)
    whole: bool = false, // 选的就是根实体的整行
    bounded: bool = false, // 有条件，或者明说了要整张表：接着写的改、删不算没有条件
    cte: ?*const CteDef = null, // 起了名字的查询：表写成名字，定义进 WITH
    ready: ?*const Select = null, // 会话上的查询（手里有分配器）带着 UNION、套着别的查询时：当场计划好的整条
    broken: ?anyerror = null, // 那时计划不出来：用到时报

    /// 会话上的查询 q 当别的查询的一部分：上面那几样（UNION、自己的源也是查询）没有名字也带得上
    pub fn of(a: mem.Allocator, q: *const $Q) SubPlan {
        var s = q.as_sub();
        if (!s.has_unions and !s.nested_source) return s;
        if (q.plan(a)) |sel| {
            const p = mem.create(a, Select);
            p.* = sel;
            s.ready = p;
        } else |e| {
            s.broken = e;
        }
        return s;
    }

    // 这条查询自己的计划（不带聚合、UNION）
    fn plan(self: *const SubPlan, a: mem.Allocator) !Select {
        if (self.broken) |e| return e;
        if (self.ready) |s| return s.*;
        if (self.nested_source or self.has_unions) return error.nested_derived_needs_cte; // 不在会话上的查询值：先 q.cte(a, "名字")
        var sel = try self.late.settle(a, self.base.*, self.params, self.toggle, self.meta);
        sel.limit = self.limit;
        sel.offset = self.offset;
        return sel;
    }

    // 存下来的查询接着写（const own = db.from(Post).where(…); own.where(…).update()）：里面只有条件和排序、选的是整行，就并进外层，
    // 和一口气写下来的一样（能改、能删，也不多套一层）；并不了的给 false，当派生表
    fn merge(self: *const SubPlan, a: mem.Allocator, out: *Select, ordered: bool) !bool {
        if (!self.whole or self.cte != null or self.agg != .none) return false;
        const in = try self.plan(a);
        const t = &in.from;
        if (t.sub != null or t.cte != null or t.slot != 0 or t.json_array != null or t.alias != out.from.alias)
            return false;
        if (in.joins.len != 0 or in.group.len != 0 or in.unions.len != 0 or in.distinct_rows or in.distinct_on.len != 0)
            return false;
        if (in.limit != null or in.offset != null or in.having != null or in.hint.len != 0 or in.lock != .none)
            return false;
        for j in out.joins { if (j.kind != .inner and j.kind != .left) return false; } // 右连接：里面的条件要先于连接
        const rest = if (out.where) |w| without_hook(a, w, t.alias) else null; // 根表的拦截器里外各有一个：留里面的
        const own = if (in.where) |w| scoped(a, w, &in) else null;
        out.where = if (own) |w| (if (rest) |x| bin(a, .and_, w, x) else w) else rest;
        out.from = in.from;
        out.toggle = in.toggle.then(out.toggle);
        if (ordered and out.order.len == 0 and out.group.len == 0) { // 外层没说怎么排：照里面的
            const order = mem.dupe(a, Order, in.order);
            for *o in order { o.expr = scoped(a, o.expr, &in); }
            out.order = order;
        }
        return true;
    }

    fn derived(self: SubPlan, a: mem.Allocator, alias: []const u8) !TableRef {
        if (self.cte) |c| return .{ .name = c.name, .alias, .cte = c };
        if (self.agg != .none) return error.aggregate_as_source; // 聚合只剩一行一列，当数据源没有意义
        var inner = try self.plan(a);
        if (inner.items.len != self.names.len) return error.derived_columns_mismatch;
        const items = mem.alloc(a, SelectItem, inner.items.len);
        for it, i in inner.items, [0..) {
            items[i] = .{ .expr = it.expr, .alias = self.names[i], .enc = it.enc };
        }
        inner.items = items;
        const p = mem.create(a, Select);
        p.* = inner;
        return .{ .name = "", .alias, .sub = p };
    }
};

// 编译期：xs 后面接上 x（skipping 的名字表）
pub fn appended(xs: []const []const u8, x: []const u8) []const []const u8 {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const out = mem.alloc(fb.allocator(), []const u8, xs.len + 1);
    for v, i in xs, [0..) { out[i] = v; }
    out[xs.len] = x;
    return out;
}

// run_* 收到的子查询（x in 子查询）、子查询直接读的源换成的表记进 Query
fn with_subs(Q: type, q: Q, subs: []const SubPlan, frees: []const FreeAt) Q {
    var out = q;
    out.late.frees = frees;
    out.subqs = subs;
    return out;
}

// 结果行的字段名：结构体的字段；一列的结果（select p.id）是一个名字 v
pub fn field_names_any(T: type) []const []const u8 {
    if (#type_kind(T) == .struct_) return field_names(T);
    return &.{"v"};
}

// 这一行当数据源时派生表的列名：和外层按元数据找的列一一对上（选出来的整个实体、值对象展开成各列，改过名的列用列名）
fn source_columns(G: type, T: type) []const []const u8 {
    if (#type_kind(T) != .struct_) return &.{"v"};
    const m = MetaIn(G, T).get();
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const out = mem.alloc(fb.allocator(), []const u8, m.fields.len);
    for f, i in m.fields, [0..) { out[i] = f.column; }
    return out;
}

// 结构体的字段名（在编译期调：分配落在编译期的格子上，同 base_plan）
pub fn field_names(T: type) []const []const u8 {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const out = mem.alloc(fb.allocator(), []const u8, #fields(T).len);
    for f, i in #fields(T), [0..) { out[i] = f.name; }
    return out;
}

/// with_descendants / with_ancestors 的选项
pub const Levels = struct { levels: ?u32 = null }; // 最多走几层，1 是直接的下级 / 上级

/// descendants_of / ancestors_of 的说法
pub const TreeOf = struct {
    key: []const u8,
    parent: []const u8,
    at: Value, // 从哪个节点起；whole 时不用
    down: bool,
    self_too: bool,
    whole: bool = false, // 从查询自己的条件挑出来的那些行起
    levels: ?u32 = null, // 最多走几层
    step: ?*const SubPlan = null // 每一层只走进这条查询挑得出的行（同一个实体的）；不给就都走
};

// 根表的 key IN (WITH RECURSIVE eq_tree(k, p) AS (从 at 那一行起，往下按 parent = k、往上按 key = p 一层层连) SELECT k FROM eq_tree)
fn tree_cond(a: mem.Allocator, m: *const Meta, base: *const Select, tf: TreeOf) !Expr {
    const root = base.from;
    const alias = root.alias;
    const kc = (m.field(tf.key) ?? return error.no_such_field).column;
    const pc = (m.field(tf.parent) ?? return error.no_such_field).column;
    const def = mem.create(a, CteDef);
    const self_ref = TableRef{ .name = "eq_tree", .alias = "eq_t2", .cte = def };
    const zero: Expr = .{ .lit = .{ .int = 0 } };
    const one: Expr = .{ .lit = .{ .int = 1 } };
    // 走的每一步都按这张表上的拦截器来：删掉的那一层不过去，它下面的也就到不了
    const live = if (base.where) |w| hook_on(w, root.alias) else null;
    // 起点：一个节点，或者查询自己的条件（连着它用到的连接、参数）挑出来的行
    var start = Select{
        .items = &.{},
        .from = .{ .name = m.table, .of = m, .alias = "eq_t0", .at = root.at },
        .where = and_hook(a, bin(a, .eq, col_of("eq_t0", kc), .{ .value = tf.at }), live, "eq_t0")
    };
    var from_alias: []const u8 = "eq_t0";
    if (tf.whole) {
        start = base.*;
        start.order = &.{};
        start.limit = null;
        start.offset = null;
        from_alias = root.alias;
    }
    const near = if (tf.levels) |n| bin(a, .lt, col_of("eq_t2", "d"), .{ .lit = .{ .int = n as i64 } }) else null;
    const deep = tf.levels != null;
    start.items = mem.dupe(a, SelectItem, &.{
        .{ .expr = col_of(from_alias, kc) }, .{ .expr = col_of(from_alias, pc) }, .{ .expr = zero }
    })[0..if (deep) 3 else 2];
    // 每一层：表上的行连到上一层；给了 step 的从那条查询挑得出的行里连（它自己的条件、连接、参数都在）
    var step = Select{
        .items = &.{},
        .from = .{ .name = m.table, .of = m, .alias = "eq_t1", .at = root.at },
        .where = and_hook(a, near, live, "eq_t1")
    };
    if (tf.step) |s| {
        step = try s.plan(a);
        if (step.limit != null or step.offset != null) return error.tree_step_with_take;
        if (s.meta() != m) return error.tree_step_of_another_entity;
        step.order = &.{};
        if (near) |n| step.where = and_cond(a, step.where, n);
    }
    const at_step = step.from.alias;
    const link = if (tf.down) bin(a, .eq, col_of(at_step, pc), col_of("eq_t2", "k"))
        else bin(a, .eq, col_of(at_step, kc), col_of("eq_t2", "p"));
    step.items = mem.dupe(a, SelectItem, &.{
        .{ .expr = col_of(at_step, kc) }, .{ .expr = col_of(at_step, pc) },
        .{ .expr = bin(a, .add, col_of("eq_t2", "d"), one) }
    })[0..if (deep) 3 else 2];
    const joins = mem.alloc(a, Join, step.joins.len + 1);
    for j, i in step.joins, [0..) { joins[i] = j; }
    joins[^1] = .{ .kind = .inner, .table = self_ref, .on = link };
    step.joins = joins;
    def.* = .{
        .name = "eq_tree",
        .names = if (deep) &.{ "k", "p", "d" } else &.{ "k", "p" },
        .sel = start,
        .step,
    };
    const sub = mem.create(a, Select);
    sub.* = .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = col_of("eq_t3", "k") }}),
        .from = .{ .name = "eq_tree", .alias = "eq_t3", .cte = def }
    };
    const l = mem.create(a, InList);
    l.* = .{ .expr = col_of(alias, kc), .items = &.{}, .sel = sub };
    const in: Expr = .{ .in_list = l };
    if (tf.self_too) return in;
    return bin(a, .and_, in, bin(a, .ne, col_of(alias, kc), .{ .value = tf.at }));
}

// 条件的 AND 链里，叫 alias 的那张表的拦截器占位
fn hook_on(w: Expr, alias: []const u8) ?*const Hook {
    return switch (w) {
        .scoped => |x| hook_on(x.expr, alias),
        .hook => |h| if (h.alias == alias) h else null,
        .bin => |b| if (b.op == .and_) hook_on(b.lhs, alias) ?? hook_on(b.rhs, alias) else null,
        else => null,
    };
}

// AND 链里去掉那个占位；去掉以后没有了是 null
fn without_hook(a: mem.Allocator, w: Expr, alias: []const u8) ?Expr {
    switch (w) {
        .hook => |h| return if (h.alias == alias) null else w,
        .bin => |b| {
            if (b.op != .and_) return w;
            const l = without_hook(a, b.lhs, alias) ?? return without_hook(a, b.rhs, alias);
            const r = without_hook(a, b.rhs, alias) ?? return l;
            return bin(a, .and_, l, r);
        },
        else => return w,
    }
}

// 那个占位换到 alias 上，接在 w 后面
fn and_hook(a: mem.Allocator, w: ?Expr, h: ?*const Hook, alias: []const u8) ?Expr {
    const x = h ?? return w;
    const own = mem.create(a, Hook);
    own.* = x.*;
    own.alias = alias;
    return and_cond(a, w, .{ .hook = own });
}

fn and_cond(a: mem.Allocator, w: ?Expr, x: Expr) Expr {
    return if (w) |y| bin(a, .and_, y, x) else x;
}

pub fn Source(E: type) type {
    return Src(NoSchema, E, false, &.{});
}

/// 关系图 G（query.Schema(…)）下实体 E 的数据源（不经会话：编译期翻成查询、交给适配包跑）
pub fn SourceIn(G: type, E: type) type {
    return Src(G, E, false, &.{});
}

/// 视图：可复用的投影（对照 easy-query-ts 的 defineView；用户 2026-12-24 定：视图写成交给 ORM 的 lambda）。
/// lambda 里和 select 里一样写——列、导航、关系上的聚合、嵌套的列表、别的视图都行：
///
///     const post_card = query.view(App, Post, |p| => .{ .title = p.title, .author = p.user.name });
///     const author = query.view(App, User, |u| => .{ .name = u.name, .posts = u.posts.select(post_card) });
///
///     db.from(Post).select(post_card)                                      // 整个 select 就是它
///     db.from(User).where(|u| => u.age > 18).select(author)
///     db.from(Post).select(|p| => .{ .id = p.id, .card = post_card(p) })    // 当其中一项（视图里有嵌套的列表时不行：列表只能在 select 的最外层）
///
/// 声明在文件顶层、函数里都行；lambda 里只能用它的参数、字面量、自己模块里的函数和别的视图（它会被原样贴进用到它的查询里）。
/// 查出来的一行的类型是 `#TypeOf(post_card).Row`。视图的值不占地方，只是带着类型。
/// 第三个参数写的是 lambda，编译器把它接成 select（见 SqlView）；ViewShape 只是占个位置
@SqlView
pub fn view(G: type, E: type, shape: ViewShape) SourceIn(G, E) {
    _ = shape;
    return .{};
}

pub const ViewShape = struct {};

/// 视图的类型（query.view(…) 的值）：Row 是查出来的一行的类型，Entity 是它对着的实体
pub fn View(G: type, E: type, R: type) type {
    return struct {
        pub const Schema = G;
        pub const Entity = E;
        pub const Row = R;
    };
}

// opt：这个范围变量可空（left join 的右边、right join 的左边）：lambda 里它是 ?Entity，用 `源.left()` 得到；
// skip：这张表上关掉的拦截器（`源.skipping("softDelete")`），只作用于这个范围变量的那张表
pub fn Src(G: type, E: type, comptime opt: bool, comptime skip: []const []const u8) type {
    return struct {
        pub const Schema = G; // 关系图（query.Schema(…)）：编译器和元数据按它找关系
        pub const Entity = if (opt) ?E else E;
        pub const Methods = ColMethods;
        pub const Base = E; // 实体本身（Entity 在可空的源里是 ?E）
        at: TableAt = .{}, // 这一处引用的表换成哪一张

        /// 实体的元数据
        pub fn meta() *const Meta {
            return MetaIn(G, E).get();
        }

        /// 同一个源，但在 lambda 里是 ?实体（left join 的连接变量、right join 前面的变量）
        pub const skips = skip;
        pub const optional = opt; // 可空的源（left join 的右边）

        /// 只在这张表上关掉拦截器 name（对照 easy-query-ts 的“只在一张 join 的表上关”）：`join u in users.skipping("softDelete") on …`
        pub fn skipping(
            self: Src(G, E, opt, skip), comptime name: []const u8
        ) Src(G, E, opt, comptime appended(skip, name)) {
            return .{ .at = self.at };
        }

        pub fn own_table(self: Src(G, E, opt, skip)) FreeAt {
            return .{ .at = self.at };
        }

        /// 只这一处引用读另一张结构一样的表（对照 easy-query 的 asTable）：分表、按月的日志；整个会话都换用 db.with_table
        pub fn as_table(self: Src(G, E, opt, skip), name: []const u8) Src(G, E, opt, skip) {
            return .{ .at = self.at.over(.{ .name }) };
        }

        /// 这一处读的不是表，是一段原生 SQL（对照 easy-query 的 queryable(sql, E, args)）：结果里要有实体的那几列。
        /// 之后照常 where、连接、分页、当子查询；会话上的软删除这些照样加在外面。? 的写法同 db.sql_query，对不上的执行时报
        pub fn of_sql(self: Src(G, E, opt, skip), a: mem.Allocator, text: []const u8, args: $A) Src(G, E, opt, skip) {
            const r = mem.create(a, RawSource);
            r.* = .{ .text, .args = raw_args(a, args) };
            return .{ .at = self.at.over(.{ .raw = r }) };
        }

        /// 这张表在另一个 schema（asSchema）
        pub fn in_schema(self: Src(G, E, opt, skip), schema: []const u8) Src(G, E, opt, skip) {
            return .{ .at = self.at.over(.{ .schema }) };
        }

        /// 表名后面加 @链接（asTableLink）
        pub fn table_link(self: Src(G, E, opt, skip), link: []const u8) Src(G, E, opt, skip) {
            return .{ .at = self.at.over(.{ .link }) };
        }

        /// 跟在别名后面的一段 SQL（asTableSegment）：`USE INDEX (idx_time)`（MySQL）、`INDEXED BY idx`（SQLite）；原样写进语句，所以只收编译期的字符串
        pub fn table_hint(self: Src(G, E, opt, skip), comptime hint: []const u8) Src(G, E, opt, skip) {
            return .{ .at = self.at.over(.{ .hint }) };
        }

        pub fn left(self: Src(G, E, opt, skip)) Src(G, E, true, skip) {
            return .{ .at = self.at };
        }

        /// 一对多的关系当子查询的数据源（select 里的嵌套投影用）：rel("posts") 是 posts 的目标实体的源
        pub fn rel(self: Src(G, E, opt, skip), comptime name: []const u8) Src(G, RelTarget(G, E, name), false, &.{}) {
            _ = self;
            return .{};
        }

        pub fn shape(self: Src(G, E, opt, skip)) Shapes(Entity) {
            _ = self;
            return .{};
        }

        /// 嵌套投影的占位：结果行里这个字段的类型是 Nested(子查询每行的类型)，值由适配器的第二条查询填
        pub fn nest(self: Src(G, E, opt, skip), f: Fn(Entity) $R) Nested(R, E) {
            _ = self;
            _ = f;
            return .{};
        }

        /// group_by(|o| => 键)：分组以后的源（lambda 里 g 是 GroupView：g.key、g.count()、g.sum(|x| => …) 的类型从这来；运行时不构造）
        pub fn grouped_by(self: Src(G, E, opt, skip), f: Fn(Entity) $K) GroupSrc(G, E, K) {
            _ = f;
            return .{ .at = self.at };
        }

        /// join 以后的 group_by：各个范围变量上分组（聚合的 lambda 也收这几个）
        pub fn group_join(
            self: Src(G, E, opt, skip), joins: *const $J, f: $F
        ) GroupSrcs(G, E, Src(G, E, opt, skip), J, #return_type(F)) {
            _ = f;
            return .{ .first = self.at, .joined = Joined.of(joins) };
        }

        /// 参数转 Value：整数、浮点、布尔、文本，可选的 null 是 SQL 的 NULL
        pub fn param(self: Src(G, E, opt, skip), v: $T) Value {
            _ = self;
            return value_of(v);
        }

        pub fn run_query(
            self: Src(G, E, opt, skip),
            comptime tree: Tree,
            params: []const Value,
            f: Fn(Entity) $R,
            subs: []const SubPlan = &.{},
            frees: []const FreeAt = &.{}
        ) Query(G, R, E) {
            _ = f;
            comptime {
                const code = tree_problem(tree, &.{Src(G, E, opt, skip).meta});
                if (code != 0) #compile_error(problem_message(code));
            }
            return with_subs(
                Query(G, R, E),
                .{
                    .tree = tree,
                    .base = comptime base_plan(tree, &.{Src(G, E, opt, skip).meta}, &.{skip}),
                    .params = params,
                    .metas = comptime &.{Src(G, E, opt, skip).meta},
                    .late = .{ .first = self.at }
                },
                subs,
                frees
            );
        }

        /// join(另一个源, |u, o| => u.x == o.y)，能接着连：joins 是各个连接的源，f 收全部范围变量（可空的源里是 ?实体）
        pub fn run_join(
            self: Src(G, E, opt, skip),
            comptime tree: Tree,
            params: []const Value,
            joins: *const $J,
            f: $F,
            subs: []const SubPlan = &.{},
            frees: []const FreeAt = &.{}
        ) Query(G, #return_type(F), E) {
            _ = f;
            comptime {
                const code = tree_problem(tree, Tables(Src(G, E, opt, skip), J).metas);
                if (code != 0) #compile_error(problem_message(code));
            }
            return with_subs(
                Query(G, #return_type(F), E),
                .{
                    .tree = tree,
                    .base = comptime base_plan(
                        tree, Tables(Src(G, E, opt, skip), J).metas, Tables(Src(G, E, opt, skip), J).skips
                    ),
                    .params = params,
                    .metas = Tables(Src(G, E, opt, skip), J).metas,
                    .late = .{ .first = self.at, .joined = Joined.of(joins) }
                },
                subs,
                frees
            );
        }
    };
}

// 编译期翻不了的原因（编译错误里就是这句）
fn plan_failed(e: anyerror) noreturn {
    if (e == error.encrypted_column_in_sql)
        #panic("query: an encrypted column can't be used like this: comparing it with == / != needs .deterministic(), contains / starts_with / ends_with need .searchable(), sorting and joining don't work");
    #panic(switch (e) {
        error.not_a_value => "query: a whole row isn't a value in SQL: take one of its columns, or compare it with null",
        error.embedded_not_a_value => "query: a whole value object isn't one value in SQL: take one of its fields",
        error.unsupported_navigation => "query: a relation to many rows has no single value here: use any(…), count(), sum(…), select(…) on it",
        error.nested_needs_single_pk => "query: this needs an entity whose primary key is one column",
        error.unknown_member => "query: a name in this query is neither a column nor a relation of its entity",
        else => "query: translating the query failed at compile time"
    });
}

// 树在编译期翻成 Plan（参数留 Expr.param 占位）：跑的是和运行时同一个 translate，只是分配器是个占位（解释器把分配落在求值的格子上）
fn base_plan(tree: Tree, metas: []const MetaFn, skips: []const []const []const u8 = &.{}) *const Select {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const vars = mem.alloc(fb.allocator(), Var, metas.len);
    for m, i in metas, [0..) { vars[i] = .{ .name = "", .meta = m, .skip = if (i < skips.len) skips[i] else &.{} }; }
    var t = tree;
    t.vars = vars;
    const out = mem.create(fb.allocator(), Select);
    out.* = translate_sym(fb.allocator(), &t) catch |e| plan_failed(e);
    return out;
}

// 编译期校验出错时的消息（tree_problem 给的码）；#compile_error 放在调用处的 comptime 块里：写在普通函数里一分析就会触发
fn problem_message(code: u8) []const u8 {
    if (code == 1) return "this query names a field or relation its entity doesn't have";
    if (code == 2) return "this query takes a field of something that is not an entity";
    if (code == 4)
        return "this query navigates a relation in a way SQL can't (use any / count for one-to-many and many-to-many)";
    if (code == 5)
        return "this query uses a whole embedded value object (@Embed) as one value: compare or select its fields (c.home.city), or select the whole entity";
    if (code == 6)
        return "this query adds or subtracts a date that isn't recognized as one here: 'a.days_until(b)' is the days between two dates, 'd.add_days(n)' a later one; or bring the date out in a select first and compute with it in the next";
    return "this query doesn't match its entities";
}

/// 编译期校验一棵树：对着实体的元数据查字段名、关系名（translate.check_tree，不分配）；给 0 是对得上，别的是哪一类对不上（调用处的 comptime 块按它报编译错误）
fn tree_problem(tree: Tree, metas: []const MetaFn) u8 {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const vars = mem.alloc(fb.allocator(), Var, metas.len);
    for m, i in metas, [0..) { vars[i] = .{ .name = "", .meta = m }; }
    var t = tree;
    t.vars = vars;
    return check_tree(&t);
}
