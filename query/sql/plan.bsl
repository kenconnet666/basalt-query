//*
和方言无关的 SQL 语法树 Plan（docs/design.md 第 1 节）：查询（语言侧的 #QueryExpr，或者直接手写这些节点）先变成它，方言再把它渲染成 SQL 文本 + 参数。
节点都放在调用的人给的分配器里（一般是每个查询一个 arena，用完整个放掉）。
别名（t0、t1 …）由造 Plan 的一方定（语言侧翻译时按出现的先后编号）；select 的列不写别名时按 c0、c1 … 自动加（auto_alias）。
*//

import ..run.intercept.{StatementKind, Active, Toggle};
import ..run.crypt.{DataKey, EncCol};
import ..model.attrs.{SqlFn, incoming_sql};
import .dialect.{ColType};
import .tables.{TableAt};
import std.core.collections.{List};
import std.core.mem;
import sql;
import ..model.meta.{Meta, FieldMeta};

/// 参数的值：驱动的统一抽象里的（sql.Value，绑定时按类型走驱动）
pub const Value = sql.Value;

/// 表；sub 不是 null 时是派生表 `(SELECT …) alias`（name 不用）
pub const TableRef = struct {
    name: []const u8,
    of: ?*const Meta = null, // 哪个实体的表：分了表的按规则写成几张（shard.bsl）
    alias: []const u8 = "",
    sub: ?*const Select = null,
    cte: ?*const CteDef = null, // 起了名字的查询（WITH）：表写成 name，定义由顶层的 SELECT 收到 WITH 里
    at: ?*const TableAt = null, // 只这一处换的表名、schema、提示（盖在会话的对照表上）；派生表、CTE 不用
    slot: u8 = 0, // 子查询直接读的源（Tree.frees）：换成的表是 Select.slots 的第 slot - 1 个（0 是没有）
    json_array: ?*const JsonGet = null, // JSON 数组的元素当表（每个元素一行，列叫 value）：SQLite json_each、PG jsonb_array_elements、MySQL JSON_TABLE
};

/// 列：table 是表的别名（没有别名的单表查询留空）
pub const Col = struct { table: []const u8 = "", name: []const u8 };

pub const BinOp = enum { eq, ne, lt, le, gt, ge, and_, or_, add, sub, mul, div, idiv, mod }; // idiv：两边都是整数的除法，去掉小数（同内存里的）

pub const Expr = union(enum) {
    col: Col,
    value: Value, // 渲染成占位符（值进参数列表，不拼进文本）
    lit: Value, // 查询里写的数、布尔的字面量：直接写进 SQL 文本（编译期就定的常量，没有注入的问题）——GROUP BY 和 SELECT 里同一个式子的文本才一样
    param: u32, // 第 i 个运行时的参数（Select.bound[i]）：编译期翻好的 Plan 里参数的值还没有，渲染时才取
    hook: *const Hook, // 拦截器的条件：编译期翻好的 Plan 里在每个表引用处留一个，渲染时按这条语句生效的拦截器展开（intercept.bsl）
    bin: *const Bin,
    not: *const Expr,
    is_null: *const Expr,
    is_not_null: *const Expr,
    call: *const Call, // 中性函数（白名单，方言映射）
    in_list: *const InList,
    like: *const Like,
    exists: *const Exists,
    subquery: *const Select, // 标量子查询
    case_expr: *const Case, // CASE WHEN … THEN … ELSE … END（查询里的 if (c) a else b）
    case_on: *const CaseOn, // CASE x WHEN v1 THEN r1 … ELSE e END（按主键批量 UPDATE）
    in_sub: *const InSub, // x IN (子查询)：子查询是 Select.subs 里的第 idx 个（运行时的查询，带它自己的参数）
    json_get: *const JsonGet, // JSON 列里一个路径上的值（查询里的 p.settings.level），按叶子的类型取
    json_edit: *const JsonEditExpr, // 改 JSON 的一部分（update_json）：json_set / jsonb_set / JSON_SET 这些，按方言写
    as_bytes: *const Expr, // 二进制列（.store = .bytes）和值比：文本的值按二进制送（PG 的 bytea 要 \x 写法）
    seal: *const Seal, // 确定性加密的列和值比：值按那一列的密钥加密成密文再比（渲染时才有密钥）
    sealed_like: *const SealedLike, // 能搜索的加密列上的 contains / starts_with / ends_with
    window: *const Window, // 函数(值) OVER (PARTITION BY … ORDER BY …)：query.win 的窗口函数、嵌套投影的每个父行取前 n 条
    count_star, // COUNT(*)
    having_key: *const Expr, // HAVING 里用到的、是表达式的分组键：MySQL 的 HAVING 只认分组的列和聚合，写成 MIN(键)。套在更大的算式里选出来的也一样
    scoped: *const Scoped, // 从另一条查询并进来的条件、排序：里面的参数、IN 子查询、子查询的源是那条查询自己的
    db_default, // INSERT 的值：用库里的默认值（DEFAULT；方言的 VALUES 里不认时这一行不写这一列，render.insert）
};

pub const Bin = struct { op: BinOp, lhs: Expr, rhs: Expr };

pub const Scoped = struct { expr: Expr, bound: []const Value, subs: []const Select, slots: []const TableAt };

/// sel 里的式子拿到别的查询里用：连着它的参数；没有这些的原样
pub fn scoped(a: mem.Allocator, e: Expr, sel: *const Select) Expr {
    if (sel.bound.len == 0 and sel.subs.len == 0 and sel.slots.len == 0) return e;
    const x = mem.create(a, Scoped);
    x.* = .{ .expr = e, .bound = sel.bound, .subs = sel.subs, .slots = sel.slots };
    return .{ .scoped = x };
}

/// 按主键筛：cols 是主键的列（table 是表的别名，空的不加），rows 是一个个主键的各列的值——一列的是 IN，复合主键是各组的 AND 再 OR，一个都没有是 FALSE
pub fn keys_cond(a: mem.Allocator, table: []const u8, cols: []const []const u8, rows: []const []const Value) Expr {
    if (rows.len == 0) return .{ .lit = .{ .boolean = false } };
    if (cols.len == 1) {
        const items = mem.alloc(a, Expr, rows.len);
        for r, i in rows, [0..) { items[i] = .{ .value = r[0] }; }
        return if (rows.len == 1) bin(a, .eq, col_at(table, cols[0]), items[0])
            else in_list(a, col_at(table, cols[0]), items, false);
    }
    var any: ?Expr = null;
    for r in rows {
        var all: ?Expr = null;
        for c, i in cols, [0..) {
            const eq = bin(a, .eq, col_at(table, c), .{ .value = r[i] });
            all = if (all) |x| bin(a, .and_, x, eq) else eq;
        }
        any = if (any) |x| bin(a, .or_, x, all.!) else all.!;
    }
    return any.!;
}

// 列：表的别名空着时不加
fn col_at(table: []const u8, c: []const u8) Expr {
    return if (table.len == 0) col_ref(c) else col_of(table, c);
}

/// 只看参数的条件按这次的参数值折掉（空值过滤，对照 easy-query 的 where(条件, …) / 条件为空时不加）：
/// `参数 == null`、`参数 != null`、bool 的参数在运行时就有值——折成 TRUE / FALSE，再化简 and / or / not：
/// `.where(|u| => name == null or u.name == name)` 在 name 是 null 时整个条件没了；条件折成 TRUE 时给 null（不写 WHERE）
pub fn fold_params(a: mem.Allocator, e: Expr, bound: []const Value) ?Expr {
    const f = fold(a, e, bound);
    if (f == .lit and f.lit == .boolean and f.lit.boolean) return null;
    return f;
}

fn fold(a: mem.Allocator, e: Expr, bound: []const Value) Expr {
    switch (e) {
        .param => |i| {
            if (i < bound.len and bound[i] == .boolean) return .{ .lit = bound[i] };
            return e;
        },
        .is_null => |x| {
            if (x.* == .param and x.param < bound.len) return .{ .lit = .{ .boolean = bound[x.param] == .null_ } };
            return e;
        },
        .is_not_null => |x| {
            if (x.* == .param and x.param < bound.len) return .{ .lit = .{ .boolean = bound[x.param] != .null_ } };
            return e;
        },
        .not => |x| {
            const v = fold(a, x.*, bound);
            if (truth(v)) |t| return .{ .lit = .{ .boolean = !t } };
            return not(a, v);
        },
        .bin => |b| {
            if (b.op != .and_ and b.op != .or_) return e;
            const l = fold(a, b.lhs, bound);
            const r = fold(a, b.rhs, bound);
            const absorb = b.op == .or_; // or 里有 TRUE、and 里有 FALSE：整个就是它
            if (truth(l)) |t| return if (t == absorb) l else r;
            if (truth(r)) |t| return if (t == absorb) r else l;
            return bin(a, b.op, l, r);
        },
        else => return e,
    }
}

// 折出来的常量真假（不是常量给 null）
fn truth(e: Expr) ?bool {
    if (e == .lit and e.lit == .boolean) return e.lit.boolean;
    return null;
}

/// 要加密的值（参数或字面量）：key 是密钥名、ad 是附加数据（表.列）
pub const Seal = struct { key: []const u8, ad: []const u8, value: Expr, search: bool = false }; // search：列带着片段的指纹（.searchable()）

/// 能搜索的加密列上的 contains（pre、post 都是真）/ starts_with / ends_with：对片段的指纹 LIKE，渲染时才有密钥
pub const SealedLike = struct { col: Expr, key: []const u8, ad: []const u8, value: Expr, pre: bool, post: bool };

pub const Case = struct { cond: Expr, then: Expr, otherwise: Expr };

/// JSON 列里一个路径上的值：kind 是叶子的类型（1 文本、2 整数、3 浮点、4 布尔、0 别的：按文本）
pub const JsonGet = struct { col: Expr, path: []const []const u8, kind: i64 = 0 };

pub fn json_get(a: mem.Allocator, c: Expr, path: []const []const u8, kind: i64) Expr {
    const n = mem.create(a, JsonGet);
    n.* = .{ .col = c, .path, .kind };
    return .{ .json_get = n };
}

/// base 这份 JSON 上改一处：set 换值、remove 删掉、append 往数组后面加；value 是 JSON 文本（remove 没有）
pub const JsonOp = enum { set, remove, append, merge };
pub const JsonEditExpr = struct { base: Expr, op: JsonOp, path: []const []const u8, value: []const u8 = "" };

pub const CaseOn = struct { subject: Expr, whens: []const Expr, thens: []const Expr, otherwise: Expr };

/// 框：ROWS / RANGE BETWEEN 两个边界（none 是不写、用数据库默认的）
pub const FrameKind = enum { none, rows, range };
pub const BoundKind = enum { unbounded_preceding, preceding, current_row, following, unbounded_following };
pub const FrameBound = struct { kind: BoundKind = .current_row, n: u32 = 0 };
pub const Frame = struct { kind: FrameKind = .none, from: FrameBound = .{}, to: FrameBound = .{} };

/// 窗口函数：函数的模板（@SqlFn）和它的参数、分区、排序、框
pub const Window = struct {
    sql: SqlFn,
    args: []const Expr = &.{},
    partition: []const Expr = &.{},
    order: []const Order = &.{},
    frame: Frame = .{}
};

/// 拦截器的占位：这张表（别名）是哪个实体、哪种语句
pub const Hook = struct {
    meta: *const Meta,
    alias: []const u8,
    kind: StatementKind = .select,
    skip: []const []const u8 = &.{}, // 这里关掉的拦截器（关系上的 skip_interceptors）
};

/// 中性的函数名（每个方言自己映射成 SQL，没有的是错误）
/// 两个值的 least / greatest（查询里的 x.min(y) / x.max(y)）和聚合的 min / max 是不同的函数；octet_length 是字节数（同内存里的 s.len）
/// collate（query.text.collate）：第二个参数是排序规则的名字（编译期的文字）
/// date_text（query.dates.format）：第二个参数是格式（编译期的文字），渲染时换成方言的写法
/// 日期截断（query.dates）：trunc_* 是 Date → Date，ts_trunc_* 是 DateTime → DateTime
/// 日期的：year … second 取一部分（Date / DateTime 的同名字段），add_days(d, n)、to_days(d)（1970-01-01 起的天数）同 std.core.time.Date 的方法
pub const Func = enum {
    lower, upper, length, octet_length, trim, ltrim, rtrim, coalesce, abs, least, greatest, year, month, day, hour,
    minute, second, add_days, to_days, add_months, ts_add_seconds, ts_add_months, ts_seconds_between, ts_time_of_day,
    day_of_year,
    weekday, substr, concat, sqrt, floor, ceil, round, exp, ln, log2, log10, sin, cos, tan, asin, acos, atan, power,
    atan2, trunc_num, trunc_year, trunc_quarter, trunc_month, trunc_week, trunc_day, ts_trunc_year, ts_trunc_quarter,
    ts_trunc_month, ts_trunc_week, ts_trunc_day, ts_trunc_hour, ts_trunc_minute, ts_trunc_second, date_text, collate,
    count, sum, min, max, avg,
    count_distinct, sum_distinct, avg_distinct, join_text, join_text_distinct, cast_int, cast_float, cast_text,
    cast_decimal
}; // cast_*：查询里的 x as 类型

/// native：@SqlFn 的函数，func 不用；order：join_text 拼的先后（写进聚合的括号里）
pub const Call = struct { func: Func, args: []const Expr, native: ?SqlFn = null, order: []const Order = &.{} };

/// x IN (…)：items 空时渲染成常量（IN → 1 = 0，NOT IN → 1 = 1）
/// x IN (a, b, …)；sel 不是 null 时是 x IN (SELECT …)（items 不用）
pub const InList = struct { expr: Expr, items: []const Expr, negate: bool = false, sel: ?*const Select = null };

/// 包含 / 以……开头 / 以……结尾（pre、post：前后还能有别的），照字面、分大小写地找；SQL 里写成 LIKE 还是 GLOB 看方言。找什么三选一：
/// 参数（渲染时才有值；值是 null 时整个是 NULL）、一个表达式（另一列：c.path.starts_with(d.path)）、写死的文字
pub const Like = struct {
    expr: Expr,
    text: []const u8 = "",
    param: ?u32 = null,
    pat: ?Expr = null,
    pre: bool = false,
    post: bool = false,
    negate: bool = false
};

pub const Exists = struct { sel: Select, negate: bool = false };

pub const JoinKind = enum { inner, left, right, full };

pub const Join = struct { kind: JoinKind, table: TableRef, on: Expr };

pub const SelectItem = struct {
    expr: Expr,
    alias: []const u8 = "",
    enc: ?EncCol = null,
    json: bool = false,
    array: bool = false
}; // array：数组列（读出后拆开）；enc：@Encrypted 的列（读出后解密）；json：JSON 列（读出后解析成字段的类型）

pub const Order = struct { expr: Expr, desc: bool = false };

pub const Select = struct {
    items: []const SelectItem,
    from: TableRef,
    outer_params: bool = false, // 当派生表时里面的 param(i) 取外层的参数（groupJoin 的分组语句是同一条查询翻出来的）
    joins: []const Join = &.{},
    where: ?Expr = null,
    group: []const Expr = &.{},
    group_mode: GroupMode = .plain, // ROLLUP / CUBE（query.grouping）
    having: ?Expr = null,
    order: []const Order = &.{},
    limit: ?u64 = null,
    offset: ?u64 = null,
    auto_alias: bool = false, // 没写别名的列按 c0、c1 … 加
    lock: LockMode = .none, // FOR UPDATE（顶层的 SELECT 才有）
    distinct_rows: bool = false, // SELECT DISTINCT
    distinct_on: []const Expr = &.{}, // SELECT DISTINCT ON (…)（PostgreSQL）：每组只要排在最前面的一行
    hint: []const u8 = "", // SELECT 后面的 /*+ … */（MySQL 的优化器提示、PostgreSQL 的 pg_hint_plan）
    unions: []const SetOp = &.{}, // 后面接的 UNION / UNION ALL（成员各带自己的参数）
    keys: []const DataKey = &.{}, // 会话上的数据密钥（确定性加密的列当条件时，值要加密）
    subs: []const Select = &.{}, // x in 子查询 用到的子查询（Expr.in_sub 按下标指过来；各带自己的参数）
    bound: []const Value = &.{}, // param(i) 的值：编译期翻好的 Plan 在运行时填上这一项
    slots: []const TableAt = &.{}, // 子查询直接读的源换成的表（TableRef.slot 指过来）
    ic: ?*const Active = null, // 生效的拦截器（会话在运行时填上；没有时只有内置的 softDelete）
    toggle: Toggle = .{}, // 这条查询自己的开关（no_interceptor / with_deleted），会话叠在它前面
    as_kind: ?StatementKind = null, // 拦截器的条件按哪种语句展开（按条件改之前先读那些行：按 update 展开，读到的就是要改的）
};

/// WITH 里的一项（q.cte(a, "big") / query.recursive(a, "seq", 锚点, |s| => …) 给的）：计划好的查询（带着它自己的参数）、列名；
/// 递归的有 step（UNION ALL 接在锚点后面，它的 from 是这一项自己）。它依赖的别的 CTE 在 sel 的 from / join 里
pub const CteDef = struct {
    name: []const u8,
    sel: Select,
    names: []const []const u8,
    step: ?Select = null,
    rows: ?GivenRows = null, // 内存里的一串行（db.values）：不看 sel
};

/// 内存里的一串行：每列的类型、一行挨一行的值
pub const GivenRows = struct { types: []const ColType, values: []const Value };

/// 分组的方式：普通的 GROUP BY，或者带小计、总计的 ROLLUP / CUBE（query.grouping）
pub const GroupMode = enum { plain, rollup, cube };

pub const InSub = struct { expr: Expr, idx: u32, negate: bool = false };

/// UNION（all：UNION ALL）的一个成员
pub const SetOp = struct { all: bool, sel: *const Select };

/// 读的时候锁行（事务里用）：FOR UPDATE、碰到锁着的立即报错（NOWAIT）、跳过锁着的（SKIP LOCKED）
pub const LockMode = enum { none, update, update_nowait, update_skip_locked, share, no_key_update, key_share }; // 最后两种只有 PostgreSQL：不挡只引用这一行主键的外键检查

/// 写入：INSERT 一条语句多行（行里每个值是 Expr：参数、函数、默认值……）
/// rows 里的值可以是 Expr.db_default（用库里的默认值）
pub const Insert = struct {
    table: []const u8,
    columns: []const []const u8,
    rows: []const []const Expr,
    ic: ?*const Active = null,
    max_packet: usize = 0,
    clash: ?*const Clash = null
}; // ic：会话上换的表名；max_packet：一条语句大约最多几个字节（0 是照方言的）

/// 插入撞上已有的行时怎么办：ON CONFLICT (target) DO UPDATE SET … WHERE … / ON DUPLICATE KEY UPDATE …
pub const Clash = struct {
    alias: []const u8, // 式子里已有的那一行的别名：写成表名
    target: []const []const u8, // 照哪几列的唯一约束算撞上（列名）；MySQL 按所有的唯一键，不用
    sets: []const Assign, // 空的是什么也不改
    where: ?Expr = null, // 不满足的不改
    bound: []const Value = &.{},
    subs: []const Select = &.{},
    slots: []const TableAt = &.{}
};

pub const Assign = struct {
    column: []const u8, value: Expr,
    scale: ?u32 = null // 定了小数点后几位的列（col.decimal(d64, 10, 2)）、值是库里算出来的：SQLite 不管位数，要替它收
};

/// UPDATE … FROM（改的条件要连别的表时）：from 的表和它的连接
pub const FromClause = struct { table: TableRef, joins: []const Join = &.{} };

pub const Update = struct {
    table: TableRef,
    sets: []const Assign,
    from: ?FromClause = null,
    where: ?Expr = null,
    bound: []const Value = &.{},
    subs: []const Select = &.{},
    slots: []const TableAt = &.{},
    ic: ?*const Active = null
};

pub const Delete = struct {
    table: TableRef,
    where: ?Expr = null,
    bound: []const Value = &.{},
    subs: []const Select = &.{},
    slots: []const TableAt = &.{},
    ic: ?*const Active = null
}; // bound、subs、slots：同 Select 的

// ---------------------------------------------------------------- 构造的小帮手（节点放在分配器里）

pub fn col_ref(name: []const u8) Expr {
    return .{ .col = .{ .name = name } };
}

pub fn col_of(table: []const u8, name: []const u8) Expr {
    return .{ .col = .{ .table = table, .name = name } };
}

/// 字段 f 的列当值用（选、比、排）；table 空的不加别名。库里转换的列套上 read
pub fn read_col(a: mem.Allocator, table: []const u8, f: *const FieldMeta) Expr {
    const c = col_at(table, f.column);
    return if (f.read) |r| native_call(a, r, c) else c;
}

/// 写进字段 f 的值：库里转换的列套上 write
pub fn write_value(a: mem.Allocator, f: *const FieldMeta, v: Expr) Expr {
    return if (f.write) |w| native_call(a, w, v) else v;
}

/// 插入时写进字段 f 的值：@InsertSql 的列是那段 SQL
pub fn insert_value(a: mem.Allocator, f: *const FieldMeta, v: Expr) Expr {
    return if (f.insert) |x| native_call(a, x, v) else write_value(a, f, v);
}

/// 要插入的那一行里的 x（query.incoming）
pub fn incoming_of(a: mem.Allocator, x: Expr) Expr {
    return native_call(a, .{ .sql = incoming_sql }, x);
}

/// x 套进一段 SQL 模板（$1 是它）
pub fn native_call(a: mem.Allocator, f: SqlFn, x: Expr) Expr {
    const n = mem.create(a, Call);
    n.* = .{ .func = .lower, .args = mem.dupe(a, Expr, &.{x}), .native = f }; // native 给了，func 不用
    return .{ .call = n };
}

pub fn int_lit(v: i64) Expr {
    return .{ .value = .{ .int = v } };
}

pub fn text_lit(v: []const u8) Expr {
    return .{ .value = .{ .text = v } };
}

pub fn bin(a: mem.Allocator, op: BinOp, lhs: Expr, rhs: Expr) Expr {
    const n = mem.create(a, Bin);
    n.* = .{ .op = op, .lhs = lhs, .rhs = rhs };
    return .{ .bin = n };
}

/// CASE subject WHEN whens[i] THEN thens[i] … ELSE otherwise END
pub fn case_on(a: mem.Allocator, subject: Expr, whens: []const Expr, thens: []const Expr, otherwise: Expr) Expr {
    const n = mem.create(a, CaseOn);
    n.* = .{ .subject, .whens, .thens, .otherwise };
    return .{ .case_on = n };
}

/// CASE WHEN cond THEN then ELSE otherwise END
pub fn case_when(a: mem.Allocator, cond: Expr, then: Expr, otherwise: Expr) Expr {
    const n = mem.create(a, Case);
    n.* = .{ .cond, .then, .otherwise };
    return .{ .case_expr = n };
}

pub fn not(a: mem.Allocator, x: Expr) Expr {
    const n = mem.create(a, Expr);
    n.* = x;
    return .{ .not = n };
}

pub fn is_null(a: mem.Allocator, x: Expr) Expr {
    const n = mem.create(a, Expr);
    n.* = x;
    return .{ .is_null = n };
}

pub fn is_not_null(a: mem.Allocator, x: Expr) Expr {
    const n = mem.create(a, Expr);
    n.* = x;
    return .{ .is_not_null = n };
}

pub fn call(a: mem.Allocator, f: Func, args: []const Expr) Expr {
    const n = mem.create(a, Call);
    n.* = .{ .func = f, .args = mem.dupe(a, Expr, args) };
    return .{ .call = n };
}

/// 拼文字的聚合：按 order 的先后
pub fn text_agg(a: mem.Allocator, f: Func, x: Expr, sep: []const u8, order: []const Order) Expr {
    const n = mem.create(a, Call);
    n.* = .{ .func = f, .args = mem.dupe(a, Expr, &.{ x, .{ .lit = .{ .text = sep } } }), .order };
    return .{ .call = n };
}

pub fn in_list(a: mem.Allocator, x: Expr, items: []const Expr, negate: bool) Expr {
    const n = mem.create(a, InList);
    n.* = .{ .expr = x, .items = mem.dupe(a, Expr, items), .negate = negate };
    return .{ .in_list = n };
}

pub fn exists(a: mem.Allocator, sel: Select, negate: bool) Expr {
    const n = mem.create(a, Exists);
    n.* = .{ .sel = sel, .negate = negate };
    return .{ .exists = n };
}

pub fn subquery(a: mem.Allocator, sel: Select) Expr {
    const n = mem.create(a, Select);
    n.* = sel;
    return .{ .subquery = n };
}

/// LIKE 的模式里 \ % _ 是特殊字符：要字面匹配就先转义（ESCAPE '\'）
pub fn escape_like(a: mem.Allocator, s: []const u8) []const u8 {
    var n: usize = 0;
    for ch in s {
        n += if (ch == '\\' or ch == '%' or ch == '_') 2 else 1;
    }
    const out = mem.alloc(a, u8, n);
    var i: usize = 0;
    for ch in s {
        if (ch == '\\' or ch == '%' or ch == '_') {
            out[i] = '\\';
            i += 1;
        }
        out[i] = ch;
        i += 1;
    }
    return out;
}

/// 找的文字 s 写成模式：特殊字符照字面，前后按 pre / post 加通配符。LIKE 的（配 ESCAPE '\'）特殊的是 \ % _；GLOB 的是 * ? [，各放进一对方括号
pub fn like_pattern(a: mem.Allocator, s: []const u8, pre: bool, post: bool, glob: bool) []const u8 {
    var out = List(u8).init(a);
    const any: u8 = if (glob) '*' else '%';
    if (pre) out.push(any);
    if (!glob) out.append_slice(escape_like(a, s)) else for ch in s {
        if (ch == '*' or ch == '?' or ch == '[') out.append_slice(&.{ '[', ch, ']' }) else out.push(ch);
    };
    if (post) out.push(any);
    return out.to_owned_slice();
}

fn like(a: mem.Allocator, l: Like) Expr {
    const n = mem.create(a, Like);
    n.* = l;
    return .{ .like = n };
}

/// 找的是运行时的参数（x.starts_with(f.title.!)）
pub fn like_param(a: mem.Allocator, x: Expr, param: u32, pre: bool, post: bool) Expr {
    return like(a, .{ .expr = x, .param = param, .pre, .post });
}

/// 找的是一个表达式（另一列）
pub fn like_expr(a: mem.Allocator, x: Expr, pat: Expr, pre: bool, post: bool) Expr {
    return like(a, .{ .expr = x, .pat = pat, .pre, .post });
}

/// 包含、以……开头、以……结尾：s 照字面匹配
pub fn contains(a: mem.Allocator, x: Expr, s: []const u8) Expr {
    return like(a, .{ .expr = x, .text = s, .pre = true, .post = true });
}

pub fn starts_with(a: mem.Allocator, x: Expr, s: []const u8) Expr {
    return like(a, .{ .expr = x, .text = s, .post = true });
}

pub fn ends_with(a: mem.Allocator, x: Expr, s: []const u8) Expr {
    return like(a, .{ .expr = x, .text = s, .pre = true });
}

/// 式子（计划里的任何一块）用没用到别名是 alias 的那张表的列。按类型一层层走，加了新的 Expr 不用来这里补
pub fn reads(x: $T, alias: []const u8) bool {
    return finds(x, alias, "");
}

/// x 里用没用到 alias 那张表的 column 列（要插入的那一行里的不算：query.incoming）
pub fn reads_col(x: Expr, alias: []const u8, column: []const u8) bool {
    return finds(x, alias, column);
}

// column 空的是哪一列都算
fn finds(x: $T, alias: []const u8, column: []const u8) bool {
    if (T == Col) return x.table == alias and (column.len == 0 or x.name == column);
    if (T == Hook) return x.alias == alias;
    if (T == Call) if (column.len != 0) if (x.native) |n| if (n.sql == incoming_sql) return false;
    if (T == Meta or T == Active or T == CteDef or T == TableAt or T == Value) return false; // 和列没关系的
    const kind = comptime #type_kind(T);
    if (kind == .optional) return if (x) |v| finds(v, alias, column) else false;
    if (kind == .slice) {
        for *v in x { if (finds(v, alias, column)) return true; }
        return false;
    }
    if (kind == .pointer)
        return if (comptime #type_name(T).starts_with("*const fn") or #type_name(T).starts_with("*fn")) false
            else finds(x.*, alias, column);
    if (kind == .struct_) {
        for f in #fields(T) { if (finds(#field(x, f.name), alias, column)) return true; }
        return false;
    }
    if (kind == .union_) {
        for f in #fields(T) {
            if (f.type == void) continue;
            if (#tag_name(x) == f.name) return finds(#field(x, f.name), alias, column);
        }
    }
    return false;
}
