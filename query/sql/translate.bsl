//*
查询表达式树 → Plan（docs/design.md 第 3 节）：语言把链式的查询检查完以后，按平铺的节点数组交给这里（编译期的常量）；
这里按实体的元数据（meta.bsl）把 u.name 查成列、u.company.name 按关系展开成 LEFT JOIN，造出 Select。
参数的值（param 节点）运行时才有，所以 translate 也能在运行时调：节点和变量是常量，只有 params 是现取的。

    const sel = try translate(a, tree, params);     // Plan 的 Select，再交给 render.select
*//

import std.core.collections.{List};
import std.core.mem;
import std.core.fmt;
import ..model.attrs.{SqlFn};
import .tables.{TableAt};
import .plan.{
    read_col, Call, GroupMode, InSub, Seal, SealedLike, JsonGet, Hook, Value, Expr, Select, SelectItem, TableRef, Order,
    Join, JoinKind, BinOp, Func, col_of, int_lit, bin, not, is_null, is_not_null, call, contains, starts_with,
    ends_with, like_param, like_expr, exists, subquery, in_list
};
import ..model.meta.{Meta, RelMeta, FieldMeta};
import ..run.crypt.{EncCol};

pub const NodeKind = enum {
    var_, // n = 变量号
    field, // a = 基（var_ 或 field），s = 名字：列，或者关系（接着再 field）
    int, // n
    float_lit, // f
    text, // s；b = 1 是存数值的枚举的成员，n 是它的数值（和普通的列比时用 n，JSON 里的字段还是名字）
    boolean, // n（0 / 1）
    null_,
    param, // n = 参数号（运行时的值）
    bin, // op，a，b
    not, // a
    is_null, // a
    is_not_null, // a
    call, // func，a（第一个参数），b（第二个参数；没有就 = a）
    contains, // a，s（要找的字面文本）
    starts_with,
    ends_with,
    exists, // 一对多的关系里有没有满足条件的：n = 内层范围变量号，a = 关系的基（实体），s = 关系名，b = 条件的节点号 + 1（0 是没有条件）
    count, // 同上，数一数有几个（标量子查询）
    group_key, // group_by 以后的 g.key：就是 GROUP BY 的那个键表达式（Tree.group）
    window, // query.win 的窗口函数：n = Tree.windows 里的下标
    in_sub, // x in 子查询：a = 值，n = 子查询的下标（运行时交给 run_query 的），b = 1 是 not in
    in_many, // x in ids（运行时的切片）：a = 值，b = 一串值的参数，n = 1 是 not in
    native, // 带 @SqlFn 的函数：sql 是各方言的模板，args 是参数的节点号 + 1（没用到的是 0）
    substr, // s[i..j]：a = 字符串，b = 开始（从 1 数），n = 长度的节点号 + 1（0 是到结尾）
    cond, // if (c) x else y：a = 条件，b = 成立时的值，n = 不成立时的值（节点号）
    scalar_sub, // 标量子查询：n = Tree.scalars 里的下标
    rel_agg, // 关系上的聚合 u.posts.sum(|p| => …) / min / max / avg：func，n / a / s 同 exists，b = 值的节点号 + 1（标量子查询）
    agg, // group 以后的聚合 g.count() / sum(f) / min(f) / max(f) / avg(f)：func 是 count / sum / min / max / avg，a 是 f 的函数体（count 没有）
};

pub const Node = struct {
    kind: NodeKind,
    a: u32 = 0,
    b: u32 = 0,
    n: i64 = 0,
    f: f64 = 0,
    s: []const u8 = "",
    s2: []const u8 = "", // join_text 的分隔符
    w: u32 = 0, // any / count / 聚合前面的 where：条件的节点号 + 1（u.posts.where(…).sum(…)）
    rows: u32 = 0, // any / count / 聚合前面排好、取了几行（u.posts.order_by(…).take(2).any(…)）：Tree.rows 的下标 + 1
    g: u8 = 0, // 1：关系上的聚合写了 group_join()（同一个关系上的几个聚合共用一个分组的 LEFT JOIN）
    op: BinOp = .eq,
    func: Func = .lower,
    sql: SqlFn = .{},
    args: []const u32 = &.{},
};

/// 关系上固定的条件（query.many(Post, .{ .to = .user_id, .where = big_post })）：owner 实体的 rel 关系用到时，var_ 绑到目标表，cond 并进条件
pub const RelFilter = struct { owner: []const u8, rel: []const u8, var_: u32, cond: u32, owner_var: u32 = 0 }; // owner_var：many_on / one_on 的主人那一行的变量（0 是没有）

/// 范围变量（lambda 的参数 u）：第 0 个是开头的源，后面的是 join
pub const Var = struct {
    name: []const u8,
    meta: *const fn () *const Meta,
    skip: []const []const u8 = &.{},
    at: ?*const TableAt = null
}; // skip：这张表上关掉的拦截器；at：换成的表（嵌套投影连回父表时用）

pub const OrderTerm = struct { node: u32, desc: bool = false };

/// 显式 join：var_ 是新的范围变量号（第 1 个起），on 是条件的节点号
pub const JoinTerm = struct { var_: u32, kind: JoinKind = .inner, on: u32 };

/// 嵌套投影（select 里的子查询，`.posts = u.posts.select(|p| => …)`）：主查询只多选父键，这一项另发一条按外键 IN (父键…) 的子查询，再拼回 field 这个字段
pub const NestedTerm = struct {
    field: []const u8, // 结果行里的字段名
    owner: u32, // 关系的基（实体）的节点号：现在只认第 0 个范围变量
    rel: []const u8, // 一对多的关系名
    var_: u32, // 子查询的范围变量号
    select: []const u32,
    wheres: []const u32 = &.{},
    orders: []const OrderTerm = &.{},
    limit: u32 = 0, // (from …).take(n)：每个父行最多 n 条，n 的节点号 + 1（0 是不限）
};

/// 窗口函数（query.win）：模板和参数同 native 节点（参数是节点号 + 1，0 是模板没用到的），分区、排序按写的先后
pub const WindowTerm = struct {
    sql: SqlFn,
    args: []const u32 = &.{},
    partition: []const u32 = &.{},
    orders: []const OrderTerm = &.{},
    frame: Frame = .{}, // .rows(…) / .range(…)：编译期就知道的边界
};

/// 整个查询的聚合（.count() / .sum() / .min() / .max() / .avg()）：结果只有一行一列；none 是普通查询
pub const Agg = enum { none, count, sum, min, max, avg, any, count_distinct }; // any：有没有行（any_rows，不走 apply_agg）

const RelatedKind = enum { exists, count, agg, scalar };

/// 关系上的相关子查询的说法（Tr.related）
const Related = struct {
    owner: u32, // 关系的基（实体）的节点号
    rel: []const u8,
    var_: u32, // 内层的范围变量号
    kind: RelatedKind,
    func: Func = .count, // agg 的聚合函数
    value: u32 = 0, // agg / scalar 的值的节点号 + 1
    conds: []const u32 = &.{},
    orders: []const OrderTerm = &.{},
    offset: u64 = 0, // scalar：第几行
    sep: []const u8 = "", // join_text 的分隔符
    rows: RowsTerm = .{}, // 先取哪几行；取了一段（cut）的在派生表里取
    grouped: bool = false, // group_join()：顶层的 count / 聚合改成分组的 LEFT JOIN
};

/// 标量子查询 u.posts.where(…).order_by(…).select(|p| => 值).first() / .at(i)：scalar_sub 节点按下标指过来
pub const ScalarTerm = struct {
    owner: u32, // 关系的基（实体）的节点号
    rel: []const u8,
    var_: u32, // 内层的范围变量号
    value: u32,
    wheres: []const u32 = &.{},
    orders: []const OrderTerm = &.{},
    offset: u64 = 0, // at(i) 的 i（字面量）
};

/// 关系上先筛、排好、取一段，再判断、数、聚合：u.posts.where(…).order_by(…).skip(1).take(2).join_text(…)。变量是用它的那个节点的 n
pub const RowsTerm = struct {
    wheres: []const u32 = &.{},
    orders: []const OrderTerm = &.{},
    limit: ?u64 = null, // null 是不限
    offset: u64 = 0,

    fn cut(self: *const RowsTerm) bool {
        return self.limit != null or self.offset != 0;
    }
};

/// 子查询直接读的源（posts.any(|p| => p.user_id == u.id)，不靠关系）：exists / count / rel_agg 节点的 s、标量子查询的 rel 是空的时候，a / owner 是这里的下标
pub const Free = struct { meta: *const fn () *const Meta, skip: []const []const u8 = &.{} };

pub const Tree = struct {
    nodes: []const Node,
    vars: []const Var = &.{}, // 字面量里不写：run_query 用数据源的实体填
    joins: []const JoinTerm = &.{},
    nested: []const NestedTerm = &.{},
    rel_filters: []const RelFilter = &.{}, // 用到的关系上固定的条件（编译器内联好的）
    windows: []const WindowTerm = &.{}, // query.win 的窗口函数（window 节点按下标指过来）
    frees: []const Free = &.{},
    scalars: []const ScalarTerm = &.{}, // 标量子查询（scalar_sub 节点按下标指过来）
    rows: []const RowsTerm = &.{},
    /// group_by(|o| => 键)：键的节点号 + 1（0 是没分组）；分组以后的 where 是 having，order_by / select 里的 g.key、g.count() 等是 group_key / agg 节点
    group: u32 = 0,
    group_keys: []const u32 = &.{}, // 多列的键（group p by .{ .a = …, .b = … }）：各列的节点号；group_key 节点的 n 是第几列 + 1
    group_mode: GroupMode = .plain, // grouping.rollup / cube
    having: []const u32 = &.{},
    wheres: []const u32 = &.{},
    orders: []const OrderTerm = &.{},
    /// 选的列；空就是第 0 个变量的全部列
    select: []const u32 = &.{},
    limit: ?u64 = null,
    offset: ?u64 = null,
    agg: Agg = .none,
};

// 一条链解出来的东西：一列，或者一个实体（还能接着取字段）
const Place = union(enum) {
    column: Expr,
    entity: Entity,
    json: JsonPlace, // JSON 列，或者它里面的一个路径（p.settings.profile）
    embed: EmbedPlace, // 值对象（@Embed 的字段）：接着取它的字段（c.home.city）。整个实体的 select 由编译器展开成它的每个字段；单独选整个值对象是错
};

const EmbedPlace = struct { alias: []const u8, meta: *const Meta, path: []const u8, tag: ?*const FieldMeta = null }; // tag：多态的标签列（p.method == .card 比的就是它）

const JsonPlace = struct { col: Expr, path: []const []const u8 = &.{} };

const Entity = struct { alias: []const u8, meta: *const Meta };

// 子查询里绑定的内层范围变量
const InnerVar = struct { var_: u32, ent: Entity = undefined, json: ?JsonPlace = null }; // json：JSON 数组的 any / count 里的元素

const Tr = struct {
    a: mem.Allocator,
    tree: *const Tree,
    params: []const Value,
    joins: List(Join),
    // 已经展开过的关系：基的别名 + 关系名 → 目标的别名（同一条导航只连一次）
    seen: List(Seen),
    bound: List(InnerVar), // 子查询里绑定的内层范围变量
    next_alias: usize,
    as_number: bool = false, // 正在和普通的列比：存数值的枚举的成员写数值
    symbolic: bool = false, // 参数不取值、留 Expr.param(i) 的占位（编译期翻：运行时的值还没有）
    // @Encrypted 的列只能直接选出来（读后解密）：翻选择项的时候置上 allow_enc，碰到的加密列记在 enc_seen；别处碰到报错
    allow_enc: bool = false,
    enc_seen: ?EncCol = null,
    in_key: bool = false, // 正在翻分组键
    key_inside: bool = false, // 分组键不是单独选出来 / 排序，而是在 HAVING 或者更大的算式里
    det_search: bool = false, // det_hit 的那一列带着片段的指纹（.searchable()）
    det_ok: bool = false, // 正在翻 == / != 的一边、而且就是一个字段：确定性加密的列可以出现（值的那一边加密）
    det_hit: ?EncCol = null,
    groups: [8]GroupJoin = undefined, // group_join() 的分组 LEFT JOIN（同一行的同一个关系一个）
    ngroups: usize = 0,
    bytes_hit: bool = false, // 刚翻译的那一边是二进制列（== / != 的另一边的值按二进制送）
    array_seen: bool = false, // 碰到数组列（直接选出来的读出后拆开）
    json_seen: bool = false, // 直接选出来的是 JSON 列（读出后解析）

    fn place(self: *Tr, n: u32) !Place {
        const node = self.tree.nodes[n];
        switch (node.kind) {
            .var_ => {
                for bd in self.bound.items {
                    if (bd.var_ == node.n as u32) {
                        if (bd.json) |j| return .{ .json = j };
                        return .{ .entity = bd.ent };
                    }
                }
                const i = node.n as usize;
                return .{ .entity = .{ .alias = alias_name(self.a, i), .meta = self.tree.vars[i].meta() } };
            },
            .field => {
                const base = switch (try self.place(node.a)) {
                    .entity => |e| e,
                    .embed => |em| { // 值对象的一个字段：fields 里叫 路径.字段
                        const f = em.meta.embedded_field(em.path, node.s) ?? {
                            const path = fmt.alloc_print(self.a, $"{em.path}.{node.s}"); // 多态的一个变体：接着取它的字段
                            if (!em.meta.embedded(path)) return error.unknown_member;
                            return .{ .embed = .{ .alias = em.alias, .meta = em.meta, .path = path } };
                        };
                        return self.field_place(.{ .alias = em.alias, .meta = em.meta }, f);
                    },
                    .column => return error.not_an_entity,
                    .json => |j| { // JSON 列里接着取：路径多一段
                        const path = mem.alloc(self.a, []const u8, j.path.len + 1);
                        for p, i in j.path, [0..) { path[i] = p; }
                        path[j.path.len] = node.s;
                        return .{ .json = .{ .col = j.col, .path = path } };
                    },
                };
                if (base.meta.whole(node.s)) |w| return .{ .entity = .{ .alias = base.alias, .meta = w } };
                if (base.meta.embedded(node.s))
                    return .{ .embed = .{
                        .alias = base.alias,
                        .meta = base.meta,
                        .path = node.s,
                        .tag = base.meta.field(node.s)
                    } };
                if (base.meta.field(node.s)) |f| return self.field_place(base, f);
                if (base.meta.rel(node.s)) |r| return .{ .entity = try self.navigate(base, r) };
                return error.unknown_member;
            },
            else => return error.not_a_place,
        }
    }

    // 实体（或值对象）的一个字段所在的位置
    fn field_place(self: *Tr, base: Entity, f: *const FieldMeta) !Place {
        if (f.bytes) self.bytes_hit = true;
        if (f.array) self.array_seen = true;
        if (f.json) return .{ .json = .{ .col = col_of(base.alias, f.column) } }; // JSON 列：后面可能接着取路径；取值时再看
        if (f.enc_key.len != 0) { // 加密的列：每次密文不同，当条件、排序、联接、算式都没意义
            if (!self.allow_enc and f.enc_det and self.det_ok) { // 确定性的：== / != 和值比
                self.det_hit = .{ .key = f.enc_key, .ad = enc_ad(self.a, base.meta, f) };
                self.det_search = f.enc_search;
                return .{ .column = col_of(base.alias, f.column) };
            }
            if (!self.allow_enc) return error.encrypted_column_in_sql;
            self.enc_seen = .{ .key = f.enc_key, .ad = enc_ad(self.a, base.meta, f) };
        }
        return .{ .column = read_col(self.a, base.alias, f) };
    }

    // 沿一个关系走一步：belongs_to / has_one 连一张表（LEFT JOIN，只连一次）；has_many 要用 exists / count，不能这样走
    fn navigate(self: *Tr, base: Entity, r: *const RelMeta) !Entity {
        if (r.kind == .path) { // 直达：一段段走（段段都要是多对一 / 一对一；JOIN 和直接点导航的共用）
            var cur = base;
            for seg in r.path {
                cur = try self.navigate(cur, cur.meta.rel(seg) ?? return error.unknown_member);
            }
            return cur;
        }
        if (r.kind == .has_many or r.kind == .many_to_many) return error.unsupported_navigation;
        for s in self.seen.items {
            if (s.base == base.alias and s.of == base.meta and s.rel == r.name)
                return .{ .alias = s.alias, .meta = r.target() };
        }
        const target = r.target();
        const alias = alias_name(self.a, self.next_alias);
        self.next_alias += 1;
        var on: ?Expr = null;
        var i: usize = 0;
        const n = r.from.len.max(r.to.len); // 没写的一边是它自己的主键（belongs_to 的 to、has_one 的 from）
        while (i < n) {
            const l = col_of(base.alias, column_of(base.meta, if (r.from.len > i) r.from[i] else base.meta.pk[i]));
            const rr = col_of(alias, column_of(target, if (r.to.len > i) r.to[i] else target.pk[i]));
            const eq = bin(self.a, .eq, l, rr);
            on = if (on) |o| bin(self.a, .and_, o, eq) else eq;
            i += 1;
        }
        if (r.kind == .one_of_many) { // 只连排序取第一行的那一行：目标的主键 = (SELECT 主键 FROM 目标 x WHERE 外键 = 父键 ORDER BY … LIMIT 1)
            if (target.pk.len != 1) return error.nested_needs_single_pk;
            const pick = alias_name(self.a, self.next_alias);
            self.next_alias += 1;
            var cond: ?Expr = null;
            i = 0;
            while (i < n) {
                const eq = bin(
                    self.a, .eq, col_of(pick, column_of(target, if (r.to.len > i) r.to[i] else target.pk[i])),
                    col_of(base.alias, column_of(base.meta, if (r.from.len > i) r.from[i] else base.meta.pk[i]))
                );
                cond = if (cond) |c| bin(self.a, .and_, c, eq) else eq;
                i += 1;
            }
            cond = and_live(self.a, cond, hook_skipping(self.a, target, pick, r.skip_interceptors));
            cond = and_live(self.a, cond, try self.filter_cond(base, r.name, .{ .alias = pick, .meta = target })); // 关系上的条件在取之前过滤（不是取到那条再筛）
            // 排序一样时按主键（升序）定下一条；已经按主键排的不重复写
            var tie = true;
            for f in r.order_by {
                if (f == target.pk[0]) tie = false;
            }
            const order = mem.alloc(self.a, Order, r.order_by.len + (if (tie) 1 else 0));
            for f, k in r.order_by, [0..) {
                order[k] = .{ .expr = col_of(pick, column_of(target, f)), .desc = r.descending };
            }
            if (tie) order[r.order_by.len] = .{ .expr = col_of(pick, column_of(target, target.pk[0])) };
            const sel = Select{
                .items = mem.dupe(self.a, SelectItem, &.{.{ .expr = col_of(pick, column_of(target, target.pk[0])) }}),
                .from = .{ .name = target.table, .of = target, .alias = pick },
                .where = cond,
                .order = order,
                .limit = 1
            };
            const eq = bin(self.a, .eq, col_of(alias, column_of(target, target.pk[0])), subquery(self.a, sel));
            on = if (on) |o| bin(self.a, .and_, o, eq) else eq;
        }
        if (r.kind != .one_of_many)
            on = and_live(self.a, on, try self.filter_cond(base, r.name, .{ .alias = alias, .meta = target })); // 关系上固定的条件进 ON（不满足时导航是空的，不把主表的行滤掉）；one_of_many 的在取的子查询里
        self.joins.push(.{
            .kind = if (r.required) .inner else .left,
            .table = .{ .name = target.table, .of = target, .alias = alias },
            .on = and_live(self.a, on, hook_skipping(self.a, target, alias, r.skip_interceptors)).!
        });
        self.seen.push(.{ .base = base.alias, .of = base.meta, .rel = r.name, .alias = alias });
        return .{ .alias = alias, .meta = target };
    }

    // 选出来的、排序的一项
    fn item(self: *Tr, n: u32) !Expr {
        self.key_inside = self.tree.group != 0 and self.tree.nodes[n].kind != .group_key;
        defer self.key_inside = false;
        return self.expr(n);
    }

    // g.key 用在 HAVING 里、或者套在别的算式里（g.key / 2）：键不是一列、又不带小计（小计行的键是 NULL，不等于 MIN）时标出来，MySQL 要换个写法
    fn used_key(self: *Tr, n: u32) !Expr {
        const e = try self.key(n);
        if (!self.key_inside or e == .col or self.tree.group_mode != .plain) return e;
        const p = mem.create(self.a, Expr);
        p.* = e;
        return .{ .having_key = p };
    }

    // 分组键：里面的文字常量写成字面量（占位符每出现一次一个，PG / MySQL 认不出 SELECT 里的和 GROUP BY 里的是同一个式子）
    fn key(self: *Tr, n: u32) !Expr {
        const saved = self.in_key;
        self.in_key = true;
        defer self.in_key = saved;
        return self.expr(n);
    }

    fn in_json(self: *Tr, n: u32) bool {
        const kind = self.tree.nodes[n].kind;
        return (kind == .field or kind == .var_) and (self.place(n) catch return false) == .json;
    }

    // 二元运算；== / != 的一边是确定性加密的列时，另一边的值加密了再比
    // 同一种值的两个（a ?? b、if 的两支）：枚举的成员照另一边写成名字还是数
    fn alike(self: *Tr, x: u32, y: u32) ![]const Expr {
        const number = self.as_number;
        self.as_number = !self.in_json(x) and !self.in_json(y);
        defer self.as_number = number;
        const l = try self.expr(x);
        return mem.dupe(self.a, Expr, &.{ l, try self.expr(y) });
    }

    fn bin_node(self: *Tr, node: Node) !Expr {
        if (node.op != .eq and node.op != .ne)
            return bin(self.a, node.op, try self.expr(node.a), try self.expr(node.b));
        const number = self.as_number;
        self.as_number = !self.in_json(node.a) and !self.in_json(node.b);
        defer self.as_number = number;
        self.det_ok = self.tree.nodes[node.a].kind == .field;
        self.det_hit = null;
        self.bytes_hit = false;
        const l = try self.expr(node.a);
        const lh = self.det_hit;
        const ls = self.det_search;
        const lb = self.bytes_hit and self.tree.nodes[node.a].kind == .field;
        self.det_ok = self.tree.nodes[node.b].kind == .field;
        self.det_hit = null;
        self.bytes_hit = false;
        const r = try self.expr(node.b);
        const rh = self.det_hit;
        const rb = self.bytes_hit and self.tree.nodes[node.b].kind == .field;
        self.det_ok = false;
        self.det_hit = null;
        self.bytes_hit = false;
        if (lh) |h| return bin(self.a, node.op, l, try seal_side(self.a, h, r, ls));
        if (rh) |h| return bin(self.a, node.op, try seal_side(self.a, h, l, self.det_search), r);
        if (lb) return bin(self.a, node.op, l, bytes_side(self.a, r));
        if (rb) return bin(self.a, node.op, bytes_side(self.a, l), r);
        return bin(self.a, node.op, l, r);
    }

    // 一对多关系的 any / count：相关子查询（EXISTS (select 1 …) / (select count(*) …)），关联条件是 目标.to = 基.from（from 空就是基的主键）
    fn sub(self: *Tr, n: u32, count: bool) !Expr {
        const node = self.tree.nodes[n];
        if (try self.json_rows(node)) |rows| { // JSON 数组上只有 any / count
            if (node.kind == .rel_agg or node.rows != 0) return error.unsupported_navigation;
            return self.json_sub(n, rows, count);
        }
        var rd = Related{
            .owner = node.a,
            .rel = node.s,
            .var_ = node.n as u32,
            .kind = if (node.kind == .rel_agg) .agg else if (count) .count else .exists,
            .func = node.func,
            .sep = node.s2,
            .grouped = node.g == 1
        };
        if (node.b != 0) {
            if (node.kind == .rel_agg) rd.value = node.b else rd.conds = mem.dupe(self.a, u32, &.{node.b - 1});
        }
        if (node.w != 0) { // 前面的 where（不和别的聚合合成一个分组的连接）
            rd.conds = if (rd.conds.len != 0) mem.dupe(self.a, u32, &.{ node.w - 1, rd.conds[0] })
                else mem.dupe(self.a, u32, &.{node.w - 1});
            rd.grouped = false;
        }
        if (node.rows != 0) {
            rd.rows = self.tree.rows[node.rows - 1];
            rd.grouped = false;
        }
        return self.related(rd);
    }

    // 标量子查询 u.posts.select(|p| => 值).first() / .at(i)：(SELECT 值 FROM 目标 WHERE 外键 = 父键 … ORDER BY … LIMIT 1 OFFSET i)
    fn scalar_sub(self: *Tr, n: u32) !Expr {
        const term = self.tree.scalars[self.tree.nodes[n].n as usize];
        return self.related(.{
            .owner = term.owner,
            .rel = term.rel,
            .var_ = term.var_,
            .kind = .scalar,
            .value = term.value + 1,
            .conds = term.wheres,
            .orders = term.orders,
            .offset = term.offset
        });
    }

    // 一对多 / 多对多关系上的相关子查询（any、count、聚合、标量子查询共用）：内层的变量绑到目标表，外键等于父键，再加条件、拦截器的条件；
    // 条件里的导航连的表放进子查询自己的 FROM
    fn related(self: *Tr, rd: Related) !Expr {
        if (rd.rel.len == 0) return self.over_free(rd);
        const base = switch (try self.place(rd.owner)) {
            .entity => |e| e,
            else => return error.not_an_entity,
        };
        const r = base.meta.rel(rd.rel) ?? return error.unknown_member;
        // group_join()：顶层（不在别的子查询里）的一对多上的 count / 聚合改成分组的 LEFT JOIN
        if (rd.grouped
                and (rd.kind == .count or (rd.kind == .agg and !is_text_agg(rd.func)))
                and r.kind == .has_many
                and !r.on
                and r.to.len > 0
                and self.bound.items.len == 0) {
            if (try self.grouped_agg(base, r, rd)) |e| return e;
        }
        if (r.kind != .has_many and r.kind != .many_to_many and r.kind != .path) return error.unsupported_navigation;
        const target = r.target();
        // many_to_many：子查询从中间表出发，再连上目标表（EXISTS (select 1 from 中间表 t1 join 目标 t2 on … where t1.through_from = 基.from …)）
        const mid_alias = alias_name(self.a, self.next_alias);
        const alias = if (r.kind == .many_to_many) alias_name(self.a, self.next_alias + 1) else mid_alias;
        self.next_alias += if (r.kind == .many_to_many) 2 else 1;
        self.bound.push(.{ .var_ = rd.var_, .ent = .{ .alias = alias, .meta = target } });
        const joins_at = self.joins.items.len; // 子查询里的导航连的表放进子查询自己的 FROM，出来时从外层的列表里拿走
        const seen_at = self.seen.items.len;
        var cond: ?Expr = null;
        var mid_join: ?Join = null;
        var i: usize = 0;
        if (r.kind == .path) {
            cond = try self.path_cond(base, r, alias, target);
        } else if (r.kind == .many_to_many) {
            const mid = r.through.!();
            var on: ?Expr = null;
            while (i < r.through_to.len) {
                const eq = bin(
                    self.a, .eq, col_of(alias, column_of(target, if (r.to.len > i) r.to[i] else target.pk[i])),
                    col_of(mid_alias, column_of(mid, r.through_to[i]))
                );
                on = if (on) |o| bin(self.a, .and_, o, eq) else eq;
                i += 1;
            }
            mid_join = .{
                .kind = .inner,
                .table = .{ .name = target.table, .of = target, .alias = alias },
                .on = on.!
            };
            i = 0;
            while (i < r.through_from.len) {
                const eq = bin(
                    self.a, .eq, col_of(mid_alias, column_of(mid, r.through_from[i])),
                    col_of(base.alias, column_of(base.meta, if (r.from.len > i) r.from[i] else base.meta.pk[i]))
                );
                cond = if (cond) |c| bin(self.a, .and_, c, eq) else eq;
                i += 1;
            }
        } else {
            while (i < r.to.len) {
                const l = col_of(alias, column_of(target, r.to[i]));
                const rr = col_of(base.alias, column_of(base.meta, if (r.from.len > i) r.from[i] else base.meta.pk[i]));
                const eq = bin(self.a, .eq, l, rr);
                cond = if (cond) |c| bin(self.a, .and_, c, eq) else eq;
                i += 1;
            }
        }
        const fixed = try self.filter_cond(base, r.name, .{ .alias = alias, .meta = target }); // 关系上固定的条件
        const from_table: TableRef = if (r.kind == .many_to_many) .{
            .name = r.through.!().table,
            .of = r.through.!(),
            .alias = mid_alias
        }
            else .{ .name = target.table, .of = target, .alias = alias };
        return self.sub_select(rd, .{
            .target = target,
            .alias = alias,
            .from = from_table,
            .mid = mid_join,
            .link = cond,
            .fixed = fixed,
            .skip = r.skip_interceptors,
            .joins_at = joins_at,
            .seen_at = seen_at
        });
    }

    // 不靠关系的子查询：读 Tree.frees 里的那张表，和外层的行怎么对上全在条件里
    fn over_free(self: *Tr, rd: Related) !Expr {
        const f = self.tree.frees[rd.owner];
        const target = f.meta();
        const alias = alias_name(self.a, self.next_alias);
        self.next_alias += 1;
        self.bound.push(.{ .var_ = rd.var_, .ent = .{ .alias = alias, .meta = target } });
        return self.sub_select(rd, .{
            .target = target,
            .alias = alias,
            .from = .{ .name = target.table, .of = target, .alias = alias, .slot = #trunc(u8, rd.owner + 1) },
            .skip = f.skip,
            .joins_at = self.joins.items.len,
            .seen_at = self.seen.items.len
        });
    }

    // 子查询读哪张表、怎么连上外层
    const Reads = struct {
        target: *const Meta,
        alias: []const u8, // 目标表的别名
        from: TableRef,
        mid: ?Join = null, // 多对多：from 是中间表，这是连上目标表的那个连接
        link: ?Expr = null, // 和外层的行对上的条件
        fixed: ?Expr = null, // 关系上固定的条件
        skip: []const []const u8 = &.{},
        cut: bool = false, // 读的是取好的一段：拦截器的条件在里面了
        joins_at: usize, // 进来以前连了几张表、走过几个导航：子查询里多出来的归它自己
        seen_at: usize,
    };

    // 拼出子查询；内层的变量（bound 的最后一个）在这里出栈
    fn sub_select(self: *Tr, rd: Related, rs: Reads) !Expr {
        if (rd.rows.cut()) return self.sub_select_cut(rd, rs);
        var cond = rs.link;
        for w in rd.rows.wheres { cond = and_live(self.a, cond, try self.expr(w)); }
        for w in rd.conds { cond = and_live(self.a, cond, try self.expr(w)); }
        cond = and_live(self.a, cond, rs.fixed);
        const item: Expr = switch (rd.kind) {
            .exists => int_lit(1),
            .count => .count_star,
            .agg => if (is_text_agg(rd.func)) text_agg(
                self.a,
                rd.func, try self.expr(rd.value - 1), rd.sep, try self.orders(rd.rows.orders)
            )
                else call(self.a, rd.func, &.{try self.expr(rd.value - 1)}), // SELECT max(值) FROM 目标 WHERE 外键 = 父键
            .scalar => try self.expr(rd.value - 1),
        };
        const order = try self.orders(rd.orders);
        if (!rs.cut) cond = and_live(self.a, cond, hook_skipping(self.a, rs.target, rs.alias, rs.skip)); // 拦截器的条件（@SoftDelete 的“没删”、tenant……）：多对多时目标是 alias 那张表
        const nav_joins = self.joins.items[rs.joins_at..]; // 条件里的导航连的表
        var all_joins = List(Join).init(self.a);
        if (rs.mid) |j| all_joins.push(j);
        for j in nav_joins {
            all_joins.push(j);
        }
        var sel = Select{
            .items = mem.dupe(self.a, SelectItem, &.{.{ .expr = item }}),
            .from = rs.from,
            .joins = all_joins.to_owned_slice(),
            .where = cond,
            .order
        };
        if (rd.kind == .scalar) {
            sel.limit = 1;
            if (rd.offset != 0) sel.offset = rd.offset;
        }
        self.joins.items = self.joins.items[0..rs.joins_at];
        self.seen.items = self.seen.items[0..rs.seen_at];
        self.bound.items = self.bound.items[0 .. self.bound.items.len - 1];
        return if (rd.kind == .exists) exists(self.a, sel, false) else subquery(self.a, sel);
    }

    fn orders(self: *Tr, terms: []const OrderTerm) ![]const Order {
        const out = mem.alloc(self.a, Order, terms.len);
        for *x, o in out, terms { x.* = .{ .expr = try self.expr(o.node), .desc = o.desc }; }
        return out;
    }

    // 先取一段再聚合：(SELECT 聚合 FROM (SELECT 目标的全部列 FROM 目标 WHERE 外键 = 父键 … ORDER BY … LIMIT n OFFSET k) x WHERE 条件)。
    // 内层的变量先绑目标表（筛、排），再绑派生表（条件、值）；拼文字的先后在外面按同样的键再写一遍（派生表的次序不作数）
    fn sub_select_cut(self: *Tr, rd: Related, rs: Reads) !Expr {
        var where = rs.link;
        for w in rd.rows.wheres { where = and_live(self.a, where, try self.expr(w)); }
        where = and_live(self.a, where, rs.fixed);
        const order = try self.orders(rd.rows.orders);
        where = and_live(self.a, where, hook_skipping(self.a, rs.target, rs.alias, rs.skip));
        var joins = List(Join).init(self.a);
        if (rs.mid) |j| joins.push(j);
        for j in self.joins.items[rs.joins_at..] { joins.push(j); }
        self.joins.items = self.joins.items[0..rs.joins_at];
        self.seen.items = self.seen.items[0..rs.seen_at];
        const items = mem.alloc(self.a, SelectItem, rs.target.fields.len);
        for *it, *f in items, rs.target.fields { it.* = .{ .expr = col_of(rs.alias, f.column), .alias = f.column }; }
        const inner = mem.create(self.a, Select);
        inner.* = .{
            .items, .from = rs.from, .joins = joins.to_owned_slice(), .where, .order, .limit = rd.rows.limit,
            .offset = if (rd.rows.offset != 0) rd.rows.offset else null, .outer_params = true
        };
        const x = alias_name(self.a, self.next_alias);
        self.next_alias += 1;
        self.bound.items[^1].ent.alias = x;
        var rest = rd;
        rest.rows = .{ .orders = rd.rows.orders };
        return self.sub_select(rest, .{
            .target = rs.target,
            .alias = x,
            .from = .{ .name = "", .alias = x, .sub = inner },
            .cut = true,
            .joins_at = rs.joins_at,
            .seen_at = rs.seen_at
        });
    }

    // 对照 easy-query 的 groupJoin：同一行的同一个关系上的聚合共用一个
    //   LEFT JOIN (SELECT 外键 AS g0…, 聚合 AS a0… FROM 目标 WHERE 拦截器、关系上的条件 GROUP BY 外键) gN ON gN.g0 = 基.键
    // 聚合自己的条件（count(|p| => 条件)）进 CASE；count 没有匹配的行时是 COALESCE(…, 0)。分组满了（8 个）给 null：照旧走相关子查询
    fn grouped_agg(self: *Tr, base: Entity, r: *const RelMeta, rd: Related) !?Expr {
        const target = r.target();
        var gi: usize = self.ngroups;
        for g, i in self.groups[0..self.ngroups], [0..) {
            if (g.owner == base.alias and g.rel == r.name) gi = i;
        }
        if (gi == self.ngroups) {
            if (self.ngroups == self.groups.len) return null;
            const ga = alias_name(self.a, self.next_alias);
            const ta = alias_name(self.a, self.next_alias + 1);
            self.next_alias += 2;
            var keys = List(SelectItem).init(self.a);
            var group = List(Expr).init(self.a);
            var on: ?Expr = null;
            for c, i in r.to, [0..) {
                const k = col_of(ta, column_of(target, c));
                const name = fmt.alloc_print(self.a, $"g{i}");
                keys.push(.{ .expr = k, .alias = name });
                group.push(k);
                const eq = bin(
                    self.a, .eq, col_of(ga, name),
                    col_of(base.alias, column_of(base.meta, if (r.from.len > i) r.from[i] else base.meta.pk[i]))
                );
                on = if (on) |o| bin(self.a, .and_, o, eq) else eq;
            }
            var where = try self.filter_cond(base, r.name, .{ .alias = ta, .meta = target });
            where = and_live(self.a, where, hook_skipping(self.a, target, ta, r.skip_interceptors));
            const sub = mem.create(self.a, Select);
            sub.* = .{
                .items = keys.to_owned_slice(),
                .from = .{ .name = target.table, .of = target, .alias = ta },
                .where = where,
                .group = group.to_owned_slice(),
                .outer_params = true
            };
            self.joins.push(.{ .kind = .left, .table = .{ .name = "", .alias = ga, .sub = sub }, .on = on.! });
            self.groups[gi] = .{
                .owner = base.alias,
                .rel = r.name,
                .alias = ga,
                .target_alias = ta,
                .sub = sub,
                .nkeys = r.to.len
            };
            self.ngroups += 1;
        }
        const g = &self.groups[gi];
        self.bound.push(.{ .var_ = rd.var_, .ent = .{ .alias = g.target_alias, .meta = target } });
        defer self.bound.items = self.bound.items[0 .. self.bound.items.len - 1];
        const joins_at = self.joins.items.len; // 条件、值里的导航连的表进分组的语句
        var cond: ?Expr = null;
        for w in rd.conds {
            const extra = try self.expr(w);
            cond = if (cond) |c| bin(self.a, .and_, c, extra) else extra;
        }
        const value: Expr = if (rd.kind == .count) int_lit(1) else try self.expr(rd.value - 1);
        const arg = if (cond) |c| case_when(self.a, c, value, .{ .lit = .null_ }) else value;
        const agg: Expr = if (rd.kind == .count) (if (cond == null) .count_star else call(self.a, .count, &.{arg}))
            else call(self.a, rd.func, &.{arg});
        if (self.joins.items.len > joins_at) {
            var js = List(Join).init(self.a);
            for j in g.sub.joins {
                js.push(j);
            }
            for j in self.joins.items[joins_at..] {
                js.push(j);
            }
            g.sub.joins = js.to_owned_slice();
            self.joins.items = self.joins.items[0..joins_at];
        }
        const name = fmt.alloc_print(self.a, $"a{g.sub.items.len - g.nkeys}");
        var items = List(SelectItem).init(self.a);
        for it in g.sub.items {
            items.push(it);
        }
        items.push(.{ .expr = agg, .alias = name });
        g.sub.items = items.to_owned_slice();
        const out = col_of(g.alias, name);
        return if (rd.kind == .count) call(self.a, .coalesce, &.{ out, int_lit(0) }) else out;
    }

    // 关系上固定的条件：owner 的 rel 有的话，它的变量绑到 ent（目标表的这个别名）翻出来；没有给 null
    fn filter_cond(self: *Tr, owner: Entity, rel: []const u8, ent: Entity) !?Expr {
        for f in self.tree.rel_filters {
            if (f.owner != owner.meta.name or f.rel != rel) continue;
            const mark = self.bound.items.len;
            defer self.bound.items = self.bound.items[0..mark];
            self.bound.push(.{ .var_ = f.var_, .ent = ent });
            if (f.owner_var != 0) self.bound.push(.{ .var_ = f.owner_var, .ent = owner }); // many_on / one_on：主人那一行
            return try self.expr(f.cond);
        }
        return null;
    }

    // 直达关系的条件：EXISTS (SELECT 1 FROM 第一段 s0 [JOIN 中间表] JOIN 第二段 s1 ON … WHERE s0 连着父行 AND 最后一段的主键 = 目标 t 的主键)；
    // 经几条路到同一行只算一次（外层从目标表出发，路径只当条件）。中间各段的拦截器条件、各段自己固定的条件照常
    fn path_cond(self: *Tr, base: Entity, r: *const RelMeta, t_alias: []const u8, target: *const Meta) !Expr {
        const a = self.a;
        var cur = base;
        var from: ?TableRef = null;
        var joins = List(Join).init(a);
        var where: ?Expr = null;
        for seg in r.path {
            const s = cur.meta.rel(seg) ?? return error.unknown_member;
            if (s.kind == .path) return error.unsupported_navigation;
            const nt = s.target();
            const na = alias_name(a, self.next_alias);
            self.next_alias += 1;
            if (s.kind == .many_to_many) {
                const mid = s.through.!();
                const ma = alias_name(a, self.next_alias);
                self.next_alias += 1;
                var up: ?Expr = null; // 中间表连着上一段
                for c, k in s.through_from, [0..) {
                    up = and_live(
                        a, up,
                        bin(
                            a, .eq, col_of(ma, column_of(mid, c)),
                            col_of(cur.alias, column_of(cur.meta, if (s.from.len > k) s.from[k] else cur.meta.pk[k]))
                        )
                    );
                }
                var down: ?Expr = null; // 这一段的表连着中间表
                for c, k in s.through_to, [0..) {
                    down = and_live(
                        a, down,
                        bin(
                            a, .eq, col_of(na, column_of(nt, if (s.to.len > k) s.to[k] else nt.pk[k])),
                            col_of(ma, column_of(mid, c))
                        )
                    );
                }
                if (from == null) {
                    from = .{ .name = mid.table, .of = mid, .alias = ma };
                    where = and_live(a, where, up);
                } else {
                    joins.push(.{
                        .kind = .inner,
                        .table = .{ .name = mid.table, .of = mid, .alias = ma },
                        .on = up.!
                    });
                }
                joins.push(.{ .kind = .inner, .table = .{ .name = nt.table, .of = nt, .alias = na }, .on = down.! });
            } else {
                var on: ?Expr = null; // 外键那一边没写的是自己的主键（同 navigate）
                const n = s.from.len.max(s.to.len);
                for k in [0..n) {
                    on = and_live(
                        a, on,
                        bin(
                            a, .eq,
                            col_of(cur.alias, column_of(cur.meta, if (s.from.len > k) s.from[k] else cur.meta.pk[k])),
                            col_of(na, column_of(nt, if (s.to.len > k) s.to[k] else nt.pk[k]))
                        )
                    );
                }
                if (from == null) {
                    from = .{ .name = nt.table, .of = nt, .alias = na };
                    where = and_live(a, where, on);
                } else {
                    joins.push(.{ .kind = .inner, .table = .{ .name = nt.table, .of = nt, .alias = na }, .on = on.! });
                }
            }
            where = and_live(a, where, hook_skipping(a, nt, na, s.skip_interceptors));
            // 这一段自己的条件（query.many(Post, .{ …, .where = published })）：经直达关系走过它也算。段都是内连接，放 WHERE 和放 ON 一样
            where = and_live(a, where, try self.filter_cond(cur, s.name, .{ .alias = na, .meta = nt }));
            cur = .{ .alias = na, .meta = nt };
        }
        if (cur.meta != target) return error.unsupported_navigation; // 走到的不是声明的目标
        for p in target.pk {
            where = and_live(
                a, where, bin(a, .eq, col_of(cur.alias, column_of(target, p)), col_of(t_alias, column_of(target, p)))
            );
        }
        const sel = Select{
            .items = mem.dupe(a, SelectItem, &.{.{ .expr = int_lit(1) }}),
            .from = from.!,
            .joins = joins.to_owned_slice(),
            .where = where
        };
        return exists(a, sel, false);
    }

    // any / count 的那一串是 JSON 里的数组时它在哪：JSON 列里的一个路径，或者整列就是数组（t.people.any(…)）
    fn json_rows(self: *Tr, node: Node) !?JsonPlace {
        if (node.s.len == 0) return null;
        switch (try self.place(node.a)) {
            .json => |j| {
                const path = mem.alloc(self.a, []const u8, j.path.len + 1);
                for p, i in j.path, [0..) { path[i] = p; }
                path[j.path.len] = node.s;
                return .{ .col = j.col, .path = path };
            },
            .entity => |e| {
                const f = e.meta.field(node.s) ?? return null;
                return if (f.json) .{ .col = col_of(e.alias, f.column) } else null;
            },
            else => return null,
        }
    }

    // JSON 数组的 any / count（对照 easy-query-ts 的 jsonSome）：数组的元素当表，lambda 的参数是元素（元素的 JSON 在 alias.value 里）——
    //   EXISTS (SELECT 1 FROM json_each(t0.body, '$.items') t3 WHERE json_extract(t3.value, '$.sku') = ?)，PG / MySQL 换成 jsonb_array_elements / JSON_TABLE
    fn json_sub(self: *Tr, n: u32, rows: JsonPlace, count: bool) !Expr {
        const node = self.tree.nodes[n];
        const a = self.a;
        const alias = alias_name(a, self.next_alias);
        self.next_alias += 1;
        const src = mem.create(a, JsonGet);
        src.* = .{ .col = rows.col, .path = rows.path };
        const mark = self.bound.items.len;
        self.bound.push(.{ .var_ = node.n as u32, .json = .{ .col = col_of(alias, "value") } });
        defer self.bound.items = self.bound.items[0..mark];
        var cond: ?Expr = null;
        if (node.b != 0) cond = try self.expr(node.b - 1);
        const sel = mem.create(a, Select);
        sel.* = .{
            .items = mem.dupe(a, SelectItem, &.{.{ .expr = if (count) .count_star else int_lit(1) }}),
            .from = .{ .name = "", .alias = alias, .json_array = src },
            .where = cond
        };
        if (count) return .{ .subquery = sel };
        return exists(a, sel.*, false);
    }

    // JSON 列（路径是空的）或者它里面一个路径上的值（按叶子的类型 kind 取）
    fn json_value(self: *Tr, j: JsonPlace, kind: i64) Expr {
        if (j.path.len != 0) {
            if (kind == 0 and self.allow_enc) self.json_seen = true; // 路径的叶子是对象 / 数组（t.extra.profile）：选出来的是 JSON 文本，读出后解析
            return json_get(self.a, j.col, j.path, kind);
        }
        if (self.allow_enc) self.json_seen = true; // 直接选出整个 JSON 列：读出后解析
        return j.col;
    }

    // @SqlFn 的参数：节点号 + 1，0 是模板没用到的（内存里才要的分配器）
    fn native_args(self: *Tr, ids: []const u32) ![]const Expr {
        const args = mem.alloc(self.a, Expr, ids.len);
        for *x, id in args, ids { x.* = if (id == 0) .{ .lit = .null_ } else try self.expr(id - 1); }
        return args;
    }

    // 窗口函数：参数、分区、排序各自翻
    fn window(self: *Tr, k: usize) !Expr {
        if (k >= self.tree.windows.len) return error.unknown_window;
        const term = self.tree.windows[k];
        const part = mem.alloc(self.a, Expr, term.partition.len);
        for n, i in term.partition, [0..) {
            part[i] = try self.expr(n);
        }
        const ord = mem.alloc(self.a, Order, term.orders.len);
        for o, i in term.orders, [0..) {
            ord[i] = .{ .expr = try self.expr(o.node), .desc = o.desc };
        }
        const w = mem.create(self.a, Window);
        w.* = .{
            .sql = term.sql,
            .args = try self.native_args(term.args),
            .partition = part,
            .order = ord,
            .frame = term.frame
        };
        return .{ .window = w };
    }

    // 和 null 比的那一边：关系（t.assignee == null：没指派人）、连过来的整行，看它的主键——LEFT JOIN 没连上时是空的；
    // 连过来的是一条查询（选出来的行没有主键）时看头一个不可空的列；别的就是它的值
    fn maybe_row(self: *Tr, n: u32) !Expr {
        if (self.tree.nodes[n].kind not in .{ .field, .var_ }) return self.expr(n);
        return switch (try self.place(n)) {
            .entity => |e| {
                if (e.meta.pk.len != 0) return col_of(e.alias, column_of(e.meta, e.meta.pk[0]));
                for f in e.meta.fields { if (!f.nullable) return col_of(e.alias, f.column); }
                return error.not_a_value;
            },
            else => self.expr(n),
        };
    }

    fn expr(self: *Tr, n: u32) !Expr {
        const node = self.tree.nodes[n];
        const a = self.a;
        return switch (node.kind) {
            .var_ => switch (try self.place(n)) {
                .json => |j| json_get(a, j.col, j.path, node.b as i64), // JSON 数组的一个元素，本身就是个值（b 是它的类型，同字段的 n）
                else => error.not_a_value,
            },
            .field => switch (try self.place(n)) {
                .column => |c| c,
                .entity => error.not_a_value,
                .embed => |em| if (em.tag) |t| read_col(self.a, em.alias, t) else error.embedded_not_a_value, // 整个值对象不是一个值：比较、排序、单独选写它的字段（c.home.city），要整个就选整个实体
                .json => |j| self.json_value(j, node.n),
            },
            .int => .{ .lit = .{ .int = node.n } },
            .float_lit => .{ .lit = .{ .float = node.f } },
            .text => if (node.b == 1 and self.as_number) .{ .value = .{ .int = node.n } }
                else if (self.in_key) .{ .lit = .{ .text = node.s } }
                else .{ .value = .{ .text = node.s } },
            .boolean => .{ .lit = .{ .boolean = node.n != 0 } },
            .null_ => .{ .value = .null_ },
            .param => if (self.symbolic) .{ .param = node.n as u32 }
                else .{ .value = if (self.params.len == 0) .null_ else self.params[node.n as usize] }, // 编译期校验时没有参数的值（params 是空的）：当 null
            .bin => try self.bin_node(node),
            .not => not(a, try self.expr(node.a)),
            .is_null => is_null(a, try self.maybe_row(node.a)),
            .is_not_null => is_not_null(a, try self.maybe_row(node.a)),
            .call => if (node.func == .coalesce) call(a, .coalesce, try self.alike(node.a, node.b))
                else call(a, node.func, if (node.a == node.b) &.{try self.expr(node.a)} else &.{
                    try self.expr(node.a), try self.expr(node.b)
                }),
            .contains, .starts_with, .ends_with => try like_of(self, node),
            .group_key => try self.used_key(if (node.n == 0) self.tree.group - 1
                else self.tree.group_keys[(node.n - 1) as usize]),
            .window => try self.window(node.n as usize),
            .in_sub => blk_in_sub(a, try self.expr(node.a), node.n as u32, node.b == 1),
            .in_many => in_list(a, try self.expr(node.a), mem.dupe(a, Expr, &.{try self.expr(node.b)}), node.n == 1),
            .native => {
                const c = mem.create(a, Call);
                c.* = .{ .func = .lower, .args = try self.native_args(node.args), .native = node.sql };
                return .{ .call = c };
            },
            .substr => call(a, .substr, if (node.n == 0) &.{ try self.expr(node.a), try self.expr(node.b) } else &.{
                try self.expr(node.a), try self.expr(node.b), try self.expr((node.n - 1) as u32)
            }),
            .cond => blk_cond(a, try self.expr(node.a), try self.alike(node.b, node.n as u32)),
            .agg => if (node.func == .count and node.n == 1) call(a, .count, &.{case_when(
                a,
                try self.expr(node.a),
                .{ .lit = .{ .int = 1 } },
                .{ .lit = .null_ }
            )})
                else if (node.func == .count) .count_star
                else if (is_text_agg(node.func)) text_agg(a, node.func, try self.expr(node.a), node.s2, &.{})
                else call(a, node.func, &.{try self.expr(node.a)}),
            .exists => try self.sub(n, false),
            .count, .rel_agg => try self.sub(n, true),
            .scalar_sub => try self.scalar_sub(n),
        };
    }
};

fn is_text_agg(f: Func) bool {
    return f == .join_text or f == .join_text_distinct;
}

const Seen = struct { base: []const u8, of: *const Meta, rel: []const u8, alias: []const u8 };

// group_join() 的一个分组的 LEFT JOIN：基的别名 + 关系名 → 派生表的别名、里面目标表的别名、派生表（聚合一个个加进它的选择项）
const GroupJoin = struct {
    owner: []const u8,
    rel: []const u8,
    alias: []const u8,
    target_alias: []const u8,
    sub: *Select,
    nkeys: usize
};

/// 加密列的附加数据：表.列（写入加密、读出解密用同一个：密文挪到别的列解不开）
// 确定性加密的列在 == / != 的一边（就是一个字段）、另一边是值（参数、字面量）：值包成 Expr.seal，渲染时按同样的方法加密
fn seal_side(a: mem.Allocator, h: EncCol, e: Expr, search: bool) !Expr {
    if (e != .param and e != .value) return error.encrypted_column_in_sql; // 和别的列、算式比：没有意义
    const s = mem.create(a, Seal);
    s.* = .{ .key = h.key, .ad = h.ad, .value = e, .search };
    return .{ .seal = s };
}

// 二进制列在 == / != 的一边、另一边是值（参数、字面量）：包成 Expr.as_bytes，渲染时文本的值按二进制送；别的（列、算式）不动
fn bytes_side(a: mem.Allocator, e: Expr) Expr {
    if (e != .param and e != .value) return e;
    const p = mem.create(a, Expr);
    p.* = e;
    return .{ .as_bytes = p };
}

pub fn enc_ad(a: mem.Allocator, meta: *const Meta, f: *const FieldMeta) []const u8 {
    return fmt.alloc_print(a, $"{meta.table}.{f.column}");
}

/// 拦截器的占位（plan.Hook）：渲染时按这条语句生效的拦截器展开成这张表上的条件（内置的“没删”、tenant、用户的 filter）
pub fn hook_of(a: mem.Allocator, meta: *const Meta, alias: []const u8) Expr {
    return hook_skipping(a, meta, alias, &.{});
}

// 沿关系 r 读目标表：关系上关掉的拦截器记在占位上
fn hook_skipping(a: mem.Allocator, meta: *const Meta, alias: []const u8, skip: []const []const u8) Expr {
    const h = mem.create(a, Hook);
    h.* = .{ .meta = meta, .alias = alias, .skip = skip };
    return .{ .hook = h };
}

// 条件 w 再加上“没删”（有就 AND 上）
fn and_live(a: mem.Allocator, w: ?Expr, live: ?Expr) ?Expr {
    const l = live ?? return w;
    return if (w) |x| bin(a, .and_, x, l) else l;
}

const small_aliases = [_][]const u8{
    "t0", "t1", "t2", "t3", "t4", "t5", "t6", "t7", "t8", "t9", "t10", "t11", "t12", "t13", "t14", "t15"
};

pub fn alias_name(a: mem.Allocator, i: usize) []const u8 {
    if (i < small_aliases.len) return small_aliases[i]; // 常见的那几个不拼：编译期翻译查询时每取一次范围变量都要它
    var buf = List(u8).init(a);
    buf.push('t');
    var digits: [20]u8 = undefined;
    var n: usize = 0;
    var v = i;
    if (v == 0) {
        digits[0] = '0';
        n = 1;
    }
    while (v > 0) {
        digits[n] = '0' + (v % 10) as u8;
        n += 1;
        v /= 10;
    }
    while (n > 0) {
        n -= 1;
        buf.push(digits[n]);
    }
    return buf.to_owned_slice();
}

/// 聚合：只剩一列（count 是 COUNT(*)，别的包在选的第一个值外面）
fn agg_items(a: mem.Allocator, items: List(SelectItem), agg: Agg, no_select: bool) !List(SelectItem) {
    var e: Expr = .count_star;
    if (agg != .count) {
        if (no_select) return error.aggregate_needs_a_value;
        e = call(a, agg_func(agg), &.{items.items[0].expr});
    }
    var out = List(SelectItem).init(a);
    out.push(.{ .expr = e });
    return out;
}

// 聚合对应的函数（count 是 COUNT(*)，不走这里）
fn agg_func(agg: Agg) Func {
    return switch (agg) {
        .sum => .sum,
        .min => .min,
        .max => .max,
        .count_distinct => .count_distinct,
        else => .avg,
    };
}

/// 在翻好的 Plan（没聚合）上加聚合：Query.sum() / count() 这些在运行时调，Plan 是编译期翻好的，聚合在这里套上去
/// （选的值包进聚合函数，排序和分页不要；嵌套投影的父键仍跟在后面）。no_select：树里没写 select（只有 count 行）
pub fn apply_agg(a: mem.Allocator, base: Select, agg: Agg, no_select: bool, nested: bool) !Select {
    var items = List(SelectItem).init(a);
    for it in base.items { items.push(it); }
    var out = try agg_items(a, items, agg, no_select);
    if (nested) out.push(base.items[base.items.len - 1]);
    var s = base;
    s.items = out.to_owned_slice();
    s.order = &.{};
    s.limit = null;
    s.offset = null;
    return s;
}

/// distinct_rows()、UNION、分组以后再聚合：那条查询当派生表，外面聚合——SELECT COUNT(*) / SUM(x.c0) … FROM (SELECT [DISTINCT] … AS c0, …) x
/// （分组的：group_by(…).count() 是有几组，不是每组一行）
pub fn derived_agg(a: mem.Allocator, base: Select, agg: Agg, no_select: bool) !Select {
    if (no_select and agg != .count) return error.aggregate_needs_a_value;
    var inner = base;
    inner.order = &.{};
    inner.lock = .none;
    const items = mem.alloc(a, SelectItem, base.items.len);
    for it, i in base.items, [0..) {
        items[i] = .{ .expr = it.expr, .alias = fmt.alloc_print(a, $"c{i}") };
    }
    inner.items = items;
    const p = mem.create(a, Select);
    p.* = inner;
    var e: Expr = .count_star;
    if (agg != .count) {
        e = call(a, agg_func(agg), &.{col_of("x", "c0")});
    }
    return .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = e }}),
        .from = .{ .name = "", .alias = "x", .sub = p },
        .bound = base.bound,
        .ic = base.ic,
        .toggle = base.toggle,
        .subs = base.subs,
        .slots = base.slots
    };
}

/// 整条 UNION 只取一段：LIMIT 写在成员上没有意义，把 UNION 包成派生表在外面截——SELECT x.c0 AS c0, … FROM (… UNION …) x LIMIT n
pub fn limited_union(a: mem.Allocator, base: Select) Select {
    var inner = base;
    inner.limit = null;
    inner.offset = null;
    const named = mem.alloc(a, SelectItem, base.items.len);
    const items = mem.alloc(a, SelectItem, base.items.len);
    for it, i in base.items, [0..) {
        const c = fmt.alloc_print(a, $"c{i}");
        named[i] = .{ .expr = it.expr, .alias = c };
        items[i] = it;
        items[i].expr = col_of("x", c);
        items[i].alias = c;
    }
    inner.items = named;
    const p = mem.create(a, Select);
    p.* = inner;
    return .{
        .items,
        .from = .{ .name = "", .alias = "x", .sub = p },
        .limit = base.limit,
        .offset = base.offset,
        .bound = base.bound,
        .ic = base.ic,
        .toggle = base.toggle,
        .subs = base.subs,
        .slots = base.slots
    };
}

/// 分页的总行数：SELECT COUNT(*)，不要排序、分页、锁；分组、去重、UNION 的先包成派生表再数（列起名 c0、c1…：派生表里不能有重名的列）
pub fn count_rows(a: mem.Allocator, base: Select) Select {
    var inner = base;
    inner.order = &.{};
    inner.limit = null;
    inner.offset = null;
    inner.lock = .none;
    if (base.group.len == 0 and !base.distinct_rows and base.distinct_on.len == 0 and base.unions.len == 0) {
        inner.items = mem.dupe(a, SelectItem, &.{.{ .expr = .count_star }});
        return inner;
    }
    const items = mem.alloc(a, SelectItem, base.items.len);
    for it, i in base.items, [0..) {
        items[i] = .{ .expr = it.expr, .alias = fmt.alloc_print(a, $"c{i}") };
    }
    inner.items = items;
    const p = mem.create(a, Select);
    p.* = inner;
    return .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = .count_star }}),
        .from = .{ .name = "", .alias = "x", .sub = p },
        .bound = base.bound,
        .ic = base.ic,
        .toggle = base.toggle,
        .subs = base.subs,
        .slots = base.slots
    };
}

/// 有没有行（对照 easy-query 的 any）：SELECT COUNT(*) > 0 FROM (原来的查询只要 1 行) x——碰到第一行就停，不数全部；
/// 没有排序、锁；分组、去重、UNION 的列起名 c0…（派生表里不能有重名的列），UNION 的不改 LIMIT
pub fn any_rows(a: mem.Allocator, base: Select) Select {
    var inner = base;
    inner.order = &.{};
    inner.lock = .none;
    if (base.unions.len == 0) inner.limit = if ((base.limit ?? 1) == 0) 0 else 1; // take(0) 的还是没有行；offset 照原来的
    if (base.group.len == 0 and !base.distinct_rows and base.distinct_on.len == 0 and base.unions.len == 0) {
        inner.items = mem.dupe(a, SelectItem, &.{.{ .expr = int_lit(1) }});
    } else {
        const items = mem.alloc(a, SelectItem, base.items.len);
        for it, i in base.items, [0..) {
            items[i] = .{ .expr = it.expr, .alias = fmt.alloc_print(a, $"c{i}") };
        }
        inner.items = items;
    }
    const p = mem.create(a, Select);
    p.* = inner;
    return .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = bin(a, .gt, .count_star, int_lit(0)) }}),
        .from = .{ .name = "", .alias = "x", .sub = p },
        .bound = base.bound,
        .ic = base.ic,
        .toggle = base.toggle,
        .subs = base.subs,
        .slots = base.slots
    };
}

/// 参数留占位（Expr.param）的翻译：编译期跑，结果是常量的 Plan；运行时把 Select.bound 填上参数的值再渲染
pub fn translate_sym(a: mem.Allocator, tree: *const Tree) !Select {
    return translate_with(a, tree, &.{}, true);
}

pub fn translate(a: mem.Allocator, tree: *const Tree, params: []const Value) !Select {
    return translate_with(a, tree, params, false);
}

// x.contains(s) / starts_with / ends_with：s 是字面的（n = 0）照拼好的模式；是外面的变量（n = 1，b 是参数的节点）时
// 编译期翻留参数的占位（渲染时转义加 %），运行时翻直接拿值拼
fn like_of(t: *Tr, node: Node) !Expr {
    const a = t.a;
    if (t.tree.nodes[node.a].kind == .field) { // 能搜索的加密列：比指纹；只是确定性的不行
        t.det_ok = true;
        t.det_hit = null;
        const c = try t.expr(node.a);
        t.det_ok = false;
        const hit = t.det_hit;
        t.det_hit = null;
        if (hit) |h| {
            if (!t.det_search) return error.encrypted_column_in_sql;
            const v = if (node.n == 1) try t.expr(node.b) else Expr{ .value = .{ .text = node.s } };
            if (v != .param and v != .value) return error.encrypted_column_in_sql;
            const s = mem.create(a, SealedLike);
            s.* = .{
                .col = c,
                .key = h.key,
                .ad = h.ad,
                .value = v,
                .pre = node.kind != .starts_with,
                .post = node.kind != .ends_with
            };
            return .{ .sealed_like = s };
        }
    }
    const x = try t.expr(node.a);
    if (node.n == 1 and t.tree.nodes[node.b].kind != .param)
        return like_expr(a, x, try t.expr(node.b), node.kind != .starts_with, node.kind != .ends_with); // 模式是另一列
    const text = if (node.n != 1) node.s else blk_text(t, node) ?? return Expr{ .lit = .null_ };
    if (node.n == 1 and t.symbolic)
        return like_param(a, x, t.tree.nodes[node.b].n as u32, node.kind != .starts_with, node.kind != .ends_with);
    return if (node.kind == .contains) contains(a, x, text)
        else if (node.kind == .starts_with) starts_with(a, x, text)
        else ends_with(a, x, text);
}

// 模式的参数在这次翻译里的文本（编译期翻没有值：给 ""，反正留的是占位）
fn blk_text(t: *Tr, node: Node) ?[]const u8 {
    const arg = t.tree.nodes[node.b];
    if (arg.kind != .param) return null;
    if (t.symbolic) return "";
    const v = if (t.params.len == 0) Value.null_ else t.params[arg.n as usize];
    return if (v == .text) v.text else null;
}

fn translate_with(a: mem.Allocator, tree: *const Tree, params: []const Value, symbolic: bool) !Select {
    var t = Tr{
        .symbolic = symbolic,
        .a = a,
        .tree = tree,
        .params = params,
        .joins = List(Join).init(a),
        .seen = List(Seen).init(a),
        .bound = List(InnerVar).init(a),
        .next_alias = tree.vars.len
    };
    // 变量的别名是 t0、t1 …；变量里第 1 个起是显式 join 的表（它们的 on 另行处理，这一步只有 from + 导航）
    const root = tree.vars[0].meta();
    // 显式 join 先连：后面的条件、排序、导航都可能用到它们的列；别名是 t{变量号}
    // 连进来的表上拦截器的条件进它的 ON（left join 不因此丢主表的行）；right join 的右表是保留的那一边，它的条件进 WHERE
    var kept: ?Expr = null;
    for jt in tree.joins {
        const m = tree.vars[jt.var_ as usize].meta();
        const hook = hook_skipping(a, m, alias_name(a, jt.var_ as usize), tree.vars[jt.var_ as usize].skip);
        const nav_at = t.seen.items.len;
        const on = try t.expr(jt.on);
        for s in t.seen.items[nav_at..] { // 连进来的表自己的导航：要先有它才能连，写不进它的 ON
            if (s.base == alias_name(a, jt.var_ as usize)) return error.unsupported_navigation;
        }
        if (jt.kind == .right) kept = and_live(a, kept, hook);
        t.joins.push(.{
            .kind = jt.kind,
            .table = .{ .name = m.table, .of = m, .alias = alias_name(a, jt.var_ as usize) },
            .on = if (jt.kind == .right) on else and_live(a, on, hook).!
        });
    }
    var items = List(SelectItem).init(a);
    if (tree.select.len == 0) {
        for *f in root.fields {
            items.push(.{
                .expr = read_col(a, "t0", f),
                .enc = if (f.enc_key.len != 0) EncCol{ .key = f.enc_key, .ad = enc_ad(a, root, f) } else null,
                .json = f.json,
                .array = f.array
            });
        }
    } else {
        for n in tree.select {
            t.allow_enc = tree.nodes[n].kind == .field; // 只有直接选一列时可以是加密的列
            t.enc_seen = null;
            t.json_seen = false;
            t.array_seen = false;
            const e = try t.item(n);
            items.push(.{ .expr = e, .enc = t.enc_seen, .json = t.json_seen, .array = t.array_seen and e == .col });
            t.allow_enc = false;
        }
    }
    if (tree.agg != .none) items = try agg_items(a, items, tree.agg, tree.select.len == 0);
    if (tree.nested.len > 0) { // 嵌套投影要的父键：紧跟在选的列后面（解码时读成 Key；复合主键是几列）
        for p in root.pk { items.push(.{ .expr = col_of("t0", column_of(root, p)) }); }
    }
    var where: ?Expr = null;
    for n in tree.wheres {
        const e = try t.expr(n);
        where = if (where) |w| bin(a, .and_, w, e) else e;
    }
    // 根表上拦截器的条件（@SoftDelete 的“没删”、tenant：with_deleted / no_interceptor 关掉它）：一般在 WHERE；
    // 有 right join 时放进第一个 right join 的 ON（留在 WHERE 会把只有右表的行滤掉，对照 easy-query 的 tenant；
    // easy-query 把右表自己的条件也放进 ON，右表是保留的那一边、这样滤不掉别的租户的行，这里放 WHERE）
    const root_hook = hook_skipping(a, root, "t0", tree.vars[0].skip);
    var moved = false;
    for *j in t.joins.items[0..tree.joins.len] {
        if (j.kind == .right and !moved) {
            j.on = and_live(a, j.on, root_hook).!;
            moved = true;
        }
    }
    if (!moved) where = and_live(a, where, root_hook);
    where = and_live(a, where, kept);
    var group = List(Expr).init(a);
    var having: ?Expr = null;
    if (tree.group != 0) {
        if (tree.group_keys.len == 0) group.push(try t.key(tree.group - 1));
        for k in tree.group_keys {
            group.push(try t.key(k));
        }
        t.key_inside = true;
        defer t.key_inside = false;
        for n in tree.having {
            const e = try t.expr(n);
            having = if (having) |h| bin(a, .and_, h, e) else e;
        }
    }
    var order = List(Order).init(a);
    if (tree.agg == .none) {
        for o in tree.orders {
            order.push(.{ .expr = try t.item(o.node), .desc = o.desc });
        }
    }
    return .{
        .items = items.to_owned_slice(),
        .from = .{ .name = root.table, .of = root, .alias = "t0" },
        .joins = t.joins.to_owned_slice(),
        .where = where,
        .group = group.to_owned_slice(),
        .group_mode = tree.group_mode,
        .having = having,
        .order = order.to_owned_slice(),
        .limit = if (tree.agg == .none) tree.limit else null,
        .offset = if (tree.agg == .none) tree.offset else null,
        .auto_alias = true,
    };
}

/// 第 ti 个嵌套投影的子查询：select 子查询的列 + 外键（解码时读成 Key），where 外键 IN (keys) 再加子查询自己的条件。
/// keys：一个个父键的各列的值连在一起（复合主键一个父键占几个）
pub fn plan_nested(a: mem.Allocator, tree: *const Tree, ti: usize, keys: []const Value, params: []const Value) !Select {
    const term = tree.nested[ti];
    var t = Tr{
        .a = a,
        .tree = tree,
        .params = params,
        .joins = List(Join).init(a),
        .seen = List(Seen).init(a),
        .bound = List(InnerVar).init(a),
        .next_alias = tree.vars.len
    };
    const owner = tree.nodes[term.owner];
    if (owner.kind != .var_) return error.unsupported_nested_owner;
    const root = try var_meta(tree, owner.n); // 关系的基：主查询的实体，或者外一层嵌套投影的目标实体（两层）
    const r = root.rel(term.rel) ?? return error.unknown_member;
    if (r.kind == .path) return plan_nested_path(a, &t, root, r, term, keys);
    if (r.kind != .has_many and r.kind != .many_to_many) return error.unsupported_navigation;
    const m2m = r.kind == .many_to_many;
    // 外键列（按关系的 from 的次序）：一对多是目标表里的 to；多对多是中间表里指向父键的 through_from（几列的一一对上）
    if (m2m and r.through_from.len != (if (r.from.len != 0) r.from.len else root.pk.len))
        return error.nested_needs_single_pk;
    if (!r.on and !m2m and (r.to.len == 0 or (r.from.len != 0 and r.from.len != r.to.len)))
        return error.nested_needs_single_pk;
    const target = r.target();
    const mid = if (m2m) r.through.!() else target;
    const mid_alias = alias_name(a, t.next_alias);
    const alias = if (m2m) alias_name(a, t.next_alias + 1) else mid_alias; // 目标表的别名
    t.next_alias += if (m2m) 2 else 1;
    t.bound.push(.{ .var_ = term.var_, .ent = .{ .alias = alias, .meta = target } });
    var items = List(SelectItem).init(a);
    for n in term.select {
        items.push(.{ .expr = try t.expr(n) });
    }
    const fks = mem.alloc(a, Expr, if (r.on) 0 else if (m2m) r.through_from.len else r.to.len);
    if (m2m) {
        for c, i in r.through_from, [0..) { fks[i] = col_of(mid_alias, column_of(mid, c)); }
    } else if (!r.on) {
        for c, i in r.to, [0..) { fks[i] = col_of(alias, column_of(target, c)); }
    }
    // 父键（和主查询多选的那几列一一对应：父表的主键，按主键的次序）
    const key = mem.alloc(a, Expr, root.pk.len);
    var parent_join: ?Join = null;
    if (r.on or !same_columns(r.from, root.pk)) {
        // many_on（条件任意、没有外键列）：连回父表，条件就是 ON；关系的 from 不是父表的主键（按编号这类列关联，一列或几列）：
        // 连回父表、每一列都对上。两种都按父行的主键分组（父行的键还是主键）；
        // 文本的关联键是空串、全空白的不算（对照 easy-query 的关系选项：这样的父行没有子行）
        const pa = alias_name(a, t.next_alias);
        t.next_alias += 1;
        var on: ?Expr = null;
        if (r.on) {
            on = (try t.filter_cond(.{ .alias = pa, .meta = root }, r.name, .{
                .alias = alias,
                .meta = target
            })) ?? return error.unsupported_navigation;
        } else {
            for c, i in r.from, [0..) {
                const fcol = col_of(pa, column_of(root, c));
                var eq = bin(a, .eq, fcol, fks[i]);
                if ((root.field(c) ?? return error.unknown_member).text)
                    eq = bin(a, .and_, eq, bin(a, .ne, call(a, .trim, &.{fcol}), .{ .lit = .{ .text = "" } }));
                on = if (on) |x| bin(a, .and_, x, eq) else eq;
            }
        }
        parent_join = .{
            .kind = .inner,
            .table = .{
                .name = root.table,
                .of = root,
                .alias = pa,
                .at = if (owner.n < tree.vars.len as i64) tree.vars[owner.n as usize].at else null
            },
            .on = on.!
        };
        for p, i in root.pk, [0..) { key[i] = col_of(pa, column_of(root, p)); }
    } else { // from 就是父表的主键（次序不论；没写 from 的也是）：子表里对应的列按主键的次序排
        for p, pi in root.pk, [0..) {
            var at: usize = if (r.from.len == 0) pi else 0;
            for c, i in r.from, [0..) { if (c == p) at = i; }
            key[pi] = fks[at];
        }
    }
    for k in key { items.push(.{ .expr = k }); }
    if (nested_children(tree, term.var_)) { // 子行下面还有一层：再选子行自己的主键（解码成 Keyed2 的 own，孙行按它拼回）
        for p in target.pk { items.push(.{ .expr = col_of(alias, column_of(target, p)) }); }
    }
    var where: Expr = keys_match(a, key, keys);
    for n in term.wheres {
        where = bin(a, .and_, where, try t.expr(n));
    }
    if (!r.on)
        where = and_live(
            a,
            where,
            try t.filter_cond(.{ .alias = "", .meta = root }, r.name, .{ .alias = alias, .meta = target })
        ).!; // 关系上固定的条件
    where = and_live(a, where, hook_skipping(a, target, alias, r.skip_interceptors)).!; // 子查询的目标表上拦截器的条件
    var order = List(Order).init(a);
    for o in term.orders {
        order.push(.{ .expr = try t.expr(o.node), .desc = o.desc });
    }
    // 多对多：从中间表出发、连上目标表（on 目标.to = 中间.through_to，几列的每一列都对上；没写 to 的是目标的主键）；
    // 条件里的导航连的表跟在后面
    var all_joins = List(Join).init(a);
    if (m2m) {
        if (r.through_to.len != (if (r.to.len != 0) r.to.len else target.pk.len)) return error.nested_needs_single_pk;
        var on: ?Expr = null;
        for c, i in r.through_to, [0..) {
            const eq = bin(
                a, .eq, col_of(alias, column_of(target, if (r.to.len != 0) r.to[i] else target.pk[i])),
                col_of(mid_alias, column_of(mid, c))
            );
            on = if (on) |x| bin(a, .and_, x, eq) else eq;
        }
        all_joins.push(.{
            .kind = .inner,
            .table = .{ .name = target.table, .of = target, .alias = alias },
            .on = on ?? return error.nested_needs_single_pk
        });
    }
    if (parent_join) |pj| all_joins.push(pj);
    for j in t.joins.items {
        all_joins.push(j);
    }
    if (term.limit != 0)
        return per_parent_limit(
            a,
            try t.expr(term.limit - 1),
            items.items,
            key,
            .{ .name = mid.table, .of = mid, .alias = mid_alias },
            all_joins.to_owned_slice(),
            where,
            order.to_owned_slice(),
            &.{}
        );
    return .{
        .items = items.to_owned_slice(),
        .from = .{ .name = mid.table, .of = mid, .alias = mid_alias },
        .joins = all_joins.to_owned_slice(),
        .where = where,
        .order = order.to_owned_slice(),
        .auto_alias = true,
    };
}

// a、b 是同一组列（次序不论）；a 空着（没写 from）算是
fn same_columns(a: []const []const u8, b: []const []const u8) bool {
    if (a.len == 0) return true;
    if (a.len != b.len) return false;
    for x in a {
        var found = false;
        for y in b { found = found or x == y; }
        if (!found) return false;
    }
    return true;
}

// 父键在 keys 里：keys 是一个个父键的各列的值连在一起（一个父键 key.len 个）。一列的是 IN，几列的是各组的 AND 再 OR
fn keys_match(a: mem.Allocator, key: []const Expr, keys: []const Value) Expr {
    if (key.len == 1) {
        const values = mem.alloc(a, Expr, keys.len);
        for k, i in keys, [0..) { values[i] = .{ .value = k }; }
        return in_list(a, key[0], values, false);
    }
    var any: ?Expr = null;
    var at: usize = 0;
    while (at + key.len <= keys.len) {
        var all: ?Expr = null;
        for k, i in key, [0..) {
            const eq = bin(a, .eq, k, .{ .value = keys[at + i] });
            all = if (all) |x| bin(a, .and_, x, eq) else eq;
        }
        any = if (any) |x| bin(a, .or_, x, all.!) else all.!;
        at += key.len;
    }
    return any ?? .{ .lit = .{ .boolean = false } };
}

// 直达关系的嵌套投影：从第一段往前一段段连到目标（第一段要是一对多 / 多对多：它指向父行的那一列当外键，IN 父行的键），
// 选目标的列 + 外键；经几条路到同一行只要一行（DISTINCT）。第一段接在父表不是主键的列上时连回父表、每一列都对上，
// 父行的键还是主键（同普通的一对多）
fn plan_nested_path(
    a: mem.Allocator, t: *Tr, root: *const Meta, r: *const RelMeta, term: NestedTerm, keys: []const Value
) !Select {
    var cur_meta = root;
    var cur_alias: []const u8 = "";
    var from: ?TableRef = null;
    var joins = List(Join).init(a);
    var fks: []Expr = &.{}; // 第一段里指向父键的列，按那一段的 from 的次序（没写 from 的按父表主键的次序）
    var first_from: []const []const u8 = &.{};
    var fixed: ?Expr = null; // 路上各段自己固定的条件（段都是内连接，放 WHERE 就行）
    for seg, si in r.path, [0..) {
        const s = cur_meta.rel(seg) ?? return error.unknown_member;
        if (s.kind == .path) return error.unsupported_navigation;
        const nt = s.target();
        const na = alias_name(a, t.next_alias);
        t.next_alias += 1;
        if (si == 0) { // 第一段：外键在它这边（一对多的 to、多对多中间表的 through_from；几列的一一对上）
            first_from = s.from;
            const width = if (s.from.len != 0) s.from.len else root.pk.len; // 这一段按父表的几列接
            if (s.kind == .has_many) {
                if (s.to.len != width) return error.nested_needs_single_pk;
                from = .{ .name = nt.table, .of = nt, .alias = na };
                fks = mem.alloc(a, Expr, s.to.len);
                for c, i in s.to, [0..) { fks[i] = col_of(na, column_of(nt, c)); }
            } else if (s.kind == .many_to_many) {
                if (s.through_from.len != width or s.through_to.len != (if (s.to.len != 0) s.to.len else nt.pk.len))
                    return error.nested_needs_single_pk;
                const mid = s.through.!();
                const ma = alias_name(a, t.next_alias);
                t.next_alias += 1;
                from = .{ .name = mid.table, .of = mid, .alias = ma };
                fks = mem.alloc(a, Expr, s.through_from.len);
                for c, i in s.through_from, [0..) { fks[i] = col_of(ma, column_of(mid, c)); }
                var on: ?Expr = null;
                for c, i in s.through_to, [0..) {
                    on = and_live(
                        a, on,
                        bin(
                            a, .eq, col_of(na, column_of(nt, if (s.to.len != 0) s.to[i] else nt.pk[i])),
                            col_of(ma, column_of(mid, c))
                        )
                    );
                }
                joins.push(.{
                    .kind = .inner,
                    .table = .{ .name = nt.table, .of = nt, .alias = na },
                    .on = on ?? return error.nested_needs_single_pk
                });
            } else {
                return error.unsupported_navigation; // 第一段是多对一：按父行的键取不了，直接点导航
            }
        } else if (s.kind == .many_to_many) {
            const mid = s.through.!();
            const ma = alias_name(a, t.next_alias);
            t.next_alias += 1;
            var up: ?Expr = null;
            for c, k in s.through_from, [0..) {
                up = and_live(
                    a, up,
                    bin(
                        a, .eq, col_of(ma, column_of(mid, c)),
                        col_of(cur_alias, column_of(cur_meta, if (s.from.len > k) s.from[k] else cur_meta.pk[k]))
                    )
                );
            }
            var down: ?Expr = null;
            for c, k in s.through_to, [0..) {
                down = and_live(
                    a, down,
                    bin(
                        a, .eq, col_of(na, column_of(nt, if (s.to.len > k) s.to[k] else nt.pk[k])),
                        col_of(ma, column_of(mid, c))
                    )
                );
            }
            joins.push(.{ .kind = .inner, .table = .{ .name = mid.table, .of = mid, .alias = ma }, .on = up.! });
            joins.push(.{ .kind = .inner, .table = .{ .name = nt.table, .of = nt, .alias = na }, .on = down.! });
        } else {
            var on: ?Expr = null;
            const n = s.from.len.max(s.to.len);
            for k in [0..n) {
                on = and_live(
                    a, on,
                    bin(
                        a, .eq,
                        col_of(cur_alias, column_of(cur_meta, if (s.from.len > k) s.from[k] else cur_meta.pk[k])),
                        col_of(na, column_of(nt, if (s.to.len > k) s.to[k] else nt.pk[k]))
                    )
                );
            }
            joins.push(.{ .kind = .inner, .table = .{ .name = nt.table, .of = nt, .alias = na }, .on = on.! });
        }
        fixed = and_live(
            a, fixed,
            try t.filter_cond(.{ .alias = cur_alias, .meta = cur_meta }, s.name, .{ .alias = na, .meta = nt })
        );
        cur_meta = nt;
        cur_alias = na;
    }
    t.bound.push(.{ .var_ = term.var_, .ent = .{ .alias = cur_alias, .meta = cur_meta } });
    var items = List(SelectItem).init(a);
    for n in term.select {
        items.push(.{ .expr = try t.expr(n) });
    }
    // 父键：和主查询多选的那几列一一对应（父表的主键，按主键的次序）
    const key = mem.alloc(a, Expr, root.pk.len);
    if (first_from.len == 0 or same_columns(first_from, root.pk)) {
        if (fks.len != root.pk.len) return error.nested_needs_single_pk;
        for p, pi in root.pk, [0..) {
            var at: usize = if (first_from.len == 0) pi else 0;
            for c, i in first_from, [0..) { if (c == p) at = i; }
            key[pi] = fks[at];
        }
    } else {
        // 第一段接在父表不是主键的列上（按编号、名字这类列关联）：连回父表、每一列都对上，父行的键取父表的主键；
        // 文本的关联键是空串、全空白的不算（同普通的一对多）
        const owner = t.tree.nodes[term.owner];
        const pa = alias_name(a, t.next_alias);
        t.next_alias += 1;
        var on: ?Expr = null;
        for c, i in first_from, [0..) {
            const fcol = col_of(pa, column_of(root, c));
            var eq = bin(a, .eq, fcol, fks[i]);
            if ((root.field(c) ?? return error.unknown_member).text)
                eq = bin(a, .and_, eq, bin(a, .ne, call(a, .trim, &.{fcol}), .{ .lit = .{ .text = "" } }));
            on = if (on) |x| bin(a, .and_, x, eq) else eq;
        }
        joins.push(.{
            .kind = .inner,
            .table = .{
                .name = root.table,
                .of = root,
                .alias = pa,
                .at = if (owner.n < t.tree.vars.len as i64) t.tree.vars[owner.n as usize].at else null
            },
            .on = on ?? return error.nested_needs_single_pk
        });
        for p, i in root.pk, [0..) { key[i] = col_of(pa, column_of(root, p)); }
    }
    for k in key { items.push(.{ .expr = k }); }
    var where: Expr = keys_match(a, key, keys);
    for n in term.wheres {
        where = bin(a, .and_, where, try t.expr(n));
    }
    where = and_live(a, where, hook_skipping(a, cur_meta, cur_alias, r.skip_interceptors)).!;
    where = and_live(a, where, fixed).!;
    var order = List(Order).init(a);
    for o in term.orders {
        order.push(.{ .expr = try t.expr(o.node), .desc = o.desc });
    }
    for j in t.joins.items {
        joins.push(j);
    }
    if (term.limit != 0) { // 每个父行取前 n 条：几条路到同一行的先并成一行再数（按目标的主键认是不是同一行）
        const same = mem.alloc(a, Expr, cur_meta.pk.len);
        for p, i in cur_meta.pk, [0..) { same[i] = col_of(cur_alias, column_of(cur_meta, p)); }
        return per_parent_limit(
            a, try t.expr(term.limit - 1), items.items, key, from.!, joins.to_owned_slice(), where,
            order.to_owned_slice(), same
        );
    }
    // SELECT DISTINCT 的排序只能按选出来的列（PostgreSQL、MySQL 都这么要求）：排序的式子跟在最后一起选，解码时不读它们。
    // 它们都由目标行定下来（目标自己的列、往“一”那头连过去的列），不会让同一行变成几行
    for o in order.items { items.push(.{ .expr = o.expr }); }
    return .{
        .items = items.to_owned_slice(),
        .from = from.!,
        .joins = joins.to_owned_slice(),
        .where = where,
        .order = order.to_owned_slice(),
        .auto_alias = true,
        .distinct_rows = true
    };
}

// 范围变量 n 的实体：0 是主查询的；嵌套投影的变量是它那一项的关系的目标（外一层的再往上找）
fn var_meta(tree: *const Tree, n: i64) !*const Meta {
    if (n == 0) return tree.vars[0].meta();
    for term in tree.nested {
        if (term.var_ as i64 != n) continue;
        const owner = tree.nodes[term.owner];
        if (owner.kind != .var_ or owner.n == n) return error.unsupported_nested_owner;
        const base = try var_meta(tree, owner.n);
        const r = base.rel(term.rel) ?? return error.unknown_member;
        return r.target();
    }
    return error.unsupported_nested_owner;
}

/// 范围变量 v（嵌套投影的）下面还有没有嵌套投影
pub fn nested_children(tree: *const Tree, v: u32) bool {
    for term in tree.nested {
        const owner = tree.nodes[term.owner];
        if (owner.kind == .var_ and owner.n == v as i64) return true;
    }
    return false;
}

// 每个父行最多 n 条（参照 easy-query-ts 的 per-parent limit、linq2db 的做法）：子查询里按外键分区编号，外面只要编号 <= n 的
//   SELECT x.c0, …, x.ck FROM (SELECT …, fk AS ck, ROW_NUMBER() OVER (PARTITION BY fk ORDER BY …) AS rn FROM … WHERE …) x WHERE x.rn <= n ORDER BY x.rn
// （三家都有窗口函数：SQLite 3.25 起、MySQL 8 起）
// same 不空（直达关系：同一个父行经几条路到同一个子行，连出来是几行）：里面 SELECT DISTINCT，编号换成
// DENSE_RANK() OVER (… ORDER BY 排序, same)——排序的式子都由子行定下来、最后按 same（子行的主键）分先后，
// 所以同一个子行的几行编号一样、DISTINCT 并成一行，不同的子行编号不一样：数的是去重以后的前 n 条
fn per_parent_limit(
    a: mem.Allocator, n: Expr, items: []const SelectItem, fk: []const Expr, from: TableRef, joins: []const Join,
    where: Expr, order: []const Order, same: []const Expr
) Select {
    const inner_items = mem.alloc(a, SelectItem, items.len + 1);
    const outer_items = mem.alloc(a, SelectItem, items.len);
    for it, i in items, [0..) {
        const name = fmt.alloc_print(a, $"c{i}");
        inner_items[i] = .{ .expr = it.expr, .alias = name, .enc = it.enc };
        outer_items[i] = .{ .expr = col_of("x", name), .enc = it.enc };
    }
    const by = mem.alloc(a, Order, order.len + same.len);
    for o, i in order, [0..) { by[i] = o; }
    for e, i in same, [0..) { by[order.len + i] = .{ .expr = e }; }
    const w = mem.create(a, Window);
    w.* = .{
        .sql = .{ .sql = if (same.len != 0) "DENSE_RANK()" else "ROW_NUMBER()" }, .partition = mem.dupe(a, Expr, fk),
        .order = by
    };
    inner_items[items.len] = .{ .expr = .{ .window = w }, .alias = "rn" };
    const inner = mem.create(a, Select);
    inner.* = .{ .items = inner_items, .from = from, .joins = joins, .where = where, .distinct_rows = same.len != 0 };
    return .{
        .items = outer_items,
        .from = .{ .name = "", .alias = "x", .sub = inner },
        .where = bin(a, .le, col_of("x", "rn"), n),
        .order = mem.dupe(a, Order, &.{.{ .expr = col_of("x", "rn") }}),
        .auto_alias = true,
    };
}

fn column_of(m: *const Meta, name: []const u8) []const u8 {
    if (m.field(name)) |f| return f.column;
    return name;
}

// ---------------------------------------------------------------- 编译期校验（不分配）

// 一个节点解出来的：meta 有值是个实体（可以接着取字段），meta 空且 code 是 0 是一列；code 不是 0 是出错（见 check_tree）
// json：是 JSON 列（或它里面的路径），接着取字段不算错；embed 不空：是这个实体（meta）的值对象，接着取它的字段
// 范围变量的号分段（编译器 selfhost/front/sema/query_expr.bsl 里同名的常量）：0 起是各张表和 any / count 的 lambda 参数，
// 1 << 16 起是嵌套投影的内层变量，filter_var_base 起是关系上固定的条件的变量。别名另排（next_alias），号多大不影响出的 SQL
const filter_var_base: usize = 1 << 17;

const Resolved = struct {
    meta: ?*const Meta,
    code: u8,
    json: bool = false,
    embed: []const u8 = "",
    variant: []const u8 = "",
    tagged: bool = false,
    date: bool = false
}; // variant：多态的值对象里的一个变体；tagged：多态的值对象本身（它的标签能当值用）；date：日期、时刻的列

fn resolve(tree: *const Tree, n: u32) Resolved {
    const node = tree.nodes[n];
    if (node.kind == .var_) {
        const v = node.n as usize;
        if (v < tree.vars.len) return .{ .meta = tree.vars[v].meta(), .code = 0 };
        if (v >= filter_var_base) return .{ .meta = null, .code = 0, .json = true }; // 关系上固定的条件的变量：条件函数在声明时查过了，这里不查
        return inner_row(tree, n, node.n);
    }
    if (node.kind == .field) {
        const base = resolve(tree, node.a);
        if (base.code != 0) return base;
        if (base.json) return .{ .meta = null, .code = 0, .json = true }; // JSON 列里接着取路径：字段名不查（JSON 里有什么编译期不知道）
        const m = base.meta ?? return .{ .meta = null, .code = 2 };
        if (base.embed.len != 0) { // 值对象的字段
            if (base.variant.len != 0) {
                const vf = m.variant_field(base.embed, base.variant, node.s) ?? return .{ .meta = null, .code = 1 };
                return .{ .meta = null, .code = 0, .json = vf.json };
            }
            if (base.tagged)
                return if (m.has_variant(base.embed, node.s)) .{
                    .meta = m,
                    .code = 0,
                    .embed = base.embed,
                    .variant = node.s
                }
                    else .{ .meta = null, .code = 1 };
            const f = m.embedded_field(base.embed, node.s) ?? {
                const inner = m.embedded_in(base.embed, node.s) ?? return .{ .meta = null, .code = 1 };
                return .{ .meta = m, .code = 0, .embed = inner }; // 值对象里的值对象：接着取它的字段
            };
            return .{ .meta = null, .code = 0, .json = f.json, .date = f.date };
        }
        if (m.whole(node.s)) |w| return .{ .meta = w, .code = 0 };
        if (m.embedded(node.s)) return .{ .meta = m, .code = 0, .embed = node.s, .tagged = m.field(node.s) != null };
        if (m.field(node.s)) |f| return .{ .meta = null, .code = 0, .json = f.json, .date = f.date };
        if (m.rel(node.s)) |r| {
            if (r.kind == .has_many or r.kind == .many_to_many) return .{ .meta = null, .code = 4 };
            if (r.kind == .path and !path_to_one(m, r)) return .{ .meta = null, .code = 4 };
            return .{ .meta = r.target(), .code = 0 };
        }
        return .{ .meta = null, .code = 1 };
    }
    return .{ .meta = null, .code = 2 };
}

// 直达关系是不是段段都是多对一 / 一对一（能像多对一一样点列）
fn path_to_one(m: *const Meta, r: *const RelMeta) bool {
    var cur = m;
    for seg in r.path {
        const s = cur.rel(seg) ?? return false;
        if (s.kind == .has_many or s.kind == .many_to_many or s.kind == .path) return false;
        cur = s.target();
    }
    return true;
}

// 节点 at 用的内层变量 v 是哪个子查询的一行。并排的子查询用同一个编号；子查询里面的节点都排在它自己前面，所以往后找最近的那个就是
fn inner_row(tree: *const Tree, at: u32, v: i64) Resolved {
    for node in tree.nodes[at + 1 ..] {
        if (is_sub(node.kind) and node.n == v) return rows_read(tree, node.s, node.a);
        if (node.kind != .scalar_sub) continue;
        const term = &tree.scalars[node.n as usize];
        if (term.var_ as i64 == v) return rows_read(tree, term.rel, term.owner);
    }
    for term in tree.nested { if (term.var_ as i64 == v) return rows_read(tree, term.rel, term.owner); } // 嵌套投影：编号各不相同
    return .{ .meta = null, .code = 2 };
}

fn is_sub(k: NodeKind) bool {
    return k == .exists or k == .count or k == .rel_agg;
}

// 子查询读的是什么：节点 owner 的关系 rel，或者（rel 是空的）Tree.frees 的第 owner 个；JSON 列里的数组给 json
fn rows_read(tree: *const Tree, rel: []const u8, owner: u32) Resolved {
    if (rel.len == 0) return .{ .meta = tree.frees[owner].meta(), .code = 0 };
    const from = resolve(tree, owner);
    if (from.code != 0 or from.json) return from;
    const m = from.meta ?? return .{ .meta = null, .code = 2 };
    if (m.field(rel)) |f| { if (f.json) return .{ .meta = null, .code = 0, .json = true }; } // 整列就是 JSON 数组
    const r = m.rel(rel) ?? return .{ .meta = null, .code = 1 };
    if (r.kind != .has_many and r.kind != .many_to_many and r.kind != .path) return .{ .meta = null, .code = 4 };
    return .{ .meta = r.target(), .code = 0 };
}

/// 编译期校验一棵树（tree.vars 已经填好各范围变量的实体）：字段名、关系名、导航的方式对不对。不分配，编译期能跑。
/// 0 是对得上；1 字段或关系名不存在；2 在不是实体的东西上取字段；4 一对多 / 多对多的关系不能直接导航（用 any / count）；
/// 5 整个值对象（@Embed）当一个值用；6 日期当数加减乘除（编译器没认出它是日期：认得的早换成 add_days、to_days 相减了。
/// 不拦的话 SQLite 上是两段文字相减，悄悄得 0）
pub fn check_tree(tree: *const Tree) u8 {
    for term in tree.nested { // 没用到内层的列也要查：关系名、是不是一对多
        const r = rows_read(tree, term.rel, term.owner);
        if (r.code != 0) return r.code;
    }
    for term in tree.scalars {
        const r = rows_read(tree, term.rel, term.owner);
        if (r.code != 0) return r.code;
    }
    // 节点只走一遍（编译期每条查询都跑，步数要省）：子查询读的东西不对先报，字段的问题记第一个、走完再报
    var bad: u8 = 0;
    for node, i in tree.nodes, [0..) {
        if (node.kind == .field) {
            if (bad != 0) continue;
            const r = resolve(tree, i as u32);
            if (r.code != 0) {
                bad = r.code;
            } else if (r.embed.len != 0 and !(r.tagged and r.variant.len == 0) and !taken_further(tree, i as u32)) {
                bad = 5; // 整个值对象当一个值用（比较、单独选）
            }
        } else if (is_sub(node.kind)) {
            const r = rows_read(tree, node.s, node.a);
            if (r.code != 0) return r.code;
        } else if (node.kind == .bin and node.op in .{ .add, .sub, .mul, .div, .idiv, .mod }) {
            if (bad == 0 and (is_date(tree, node.a) or is_date(tree, node.b))) bad = 6;
        }
    }
    return bad;
}

// 节点 n 算出来是不是日期、时刻
fn is_date(tree: *const Tree, n: u32) bool {
    const node = &tree.nodes[n];
    return switch (node.kind) {
        .field => resolve(tree, n).date,
        .call => switch (node.func) {
            .add_days, .add_months, .ts_add_seconds, .ts_add_months, .trunc_year, .trunc_quarter, .trunc_month,
            .trunc_week, .trunc_day, .ts_trunc_year, .ts_trunc_quarter, .ts_trunc_month, .ts_trunc_week, .ts_trunc_day,
            .ts_trunc_hour, .ts_trunc_minute, .ts_trunc_second => true,
            .coalesce, .least, .greatest => is_date(tree, node.a),
            else => false,
        },
        .agg => node.func in .{ .min, .max } and is_date(tree, node.a),
        .rel_agg => node.func in .{ .min, .max } and node.b != 0 and is_date(tree, node.b - 1),
        .cond => is_date(tree, node.b),
        .group_key => is_date(tree, if (node.n == 0) tree.group - 1 else tree.group_keys[(node.n - 1) as usize]),
        .window => {
            const w = &tree.windows[node.n as usize];
            return w.args.len != 0 and w.args[0] != 0 and is_date(tree, w.args[0] - 1); // win.lag(e.day, …)
        },
        else => false,
    };
}

// 有别的字段节点以节点 n 为底（c.home 后面接着 .city）
fn taken_further(tree: *const Tree, n: u32) bool {
    for node in tree.nodes {
        if (node.kind == .field and node.a == n) return true;
    }
    return false;
}

fn blk_cond(a: mem.Allocator, c: Expr, xs: []const Expr) Expr {
    return case_when(a, c, xs[0], xs[1]);
}

fn blk_in_sub(a: mem.Allocator, e: Expr, idx: u32, negate: bool) Expr {
    const n = mem.create(a, InSub);
    n.* = .{ .expr = e, .idx = idx, .negate = negate };
    return .{ .in_sub = n };
}
