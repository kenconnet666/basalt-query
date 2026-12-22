//*
列表页的请求 → 查询（对照 easy-query 的 parseTableRequest / Queryable.table，Java 版的 whereObject / orderByObject）：

    GET /orders?page=2&pageSize=20&sort=-amount,name&total=368&filter.status=draft&filter.status=paid&search.supplier=启航&keyword=泵

    const req = try query.parse_table_request(a, try query.query_pairs(a, url_query));
    const page = try db.from(Order)
        .where(|o| => kw == null or o.title.contains(kw.!))        // 查询栏的条件由使用方写（req.param("keyword")）
        .select(|o| => .{ .id = o.id, .status = o.status, .supplier = o.supplier.name, .amount = o.amount })
        .table(req);                                                // .{ rows, total, page, size }

表头的多选筛选（filter.列：值在其中）、关键字筛选（search.列：文字包含）、排序（sort：减号或 desc 是倒序）、
条件树（condition：FilterBar 的高级筛选，JSON 的 all / any / not / 比较）只认结果里的列——列名是结果行的字段名
（没有 select 时是实体的字段），相当于白名单，请求碰不到结果以外的列。值按列的类型读（数字列的 "30" 是 30、读不成报 bad_value）。
前端已知总数时（只翻页、换排序）带上 total，不再数行数。
实现：查询的计划当派生表（列名是结果行的字段名），外面加条件、排序、分页；数行数另发一条 COUNT(*)。
和 easy-query 不同的：日期时间列上“只写了日期按整天算”的时区用固定的偏移（day_offset_minutes），不按时区名。
*//

import std.core.mem;
import std.core.fmt;
import std.core.json;
import std.core.time;
import std.core.bytes;
import std.core.decimal;
import std.core.collections.{List};
import .plan.{Value, Expr, Select, SelectItem, Order, bin, col_of, in_list, not, is_null, is_not_null, contains, starts_with, ends_with};
import .translate.{count_rows};

/// 每页条数的上限：超过时报错，不悄悄少给（同 Spring Data 的 max-page-size）
pub const max_page_size: u64 = 2000;

pub const Sort = struct { key: []const u8, desc: bool = false };
/// 表头的多选筛选 filter.列：值在其中
pub const Filter = struct { key: []const u8, values: []const []const u8 };
/// 表头的关键字筛选 search.列：文字包含
pub const Search = struct { key: []const u8, text: []const u8 };
/// 其余参数（查询栏的条件）：原样交给使用方
pub const Param = struct { key: []const u8, values: []const []const u8 };

/// 条件树里比较的方式（同组件库 ConditionBuilder 的 ConditionOp）
pub const Op = enum { eq, ne, gt, gte, lt, lte, between, one_of, not_in, contains, not_contains, starts_with, ends_with, exists, empty, is_null, not_null };

/// 条件树：比较一个字段，或用 all（全部满足）/ any（任一满足）/ not（不满足）组合
pub const Cond = union(enum) {
    all: []const Cond,
    any: []const Cond,
    negate: *const Cond, // JSON 里是 not
    leaf: Leaf,
};

/// 比较一个字段：value 是 JSON 里的值（between / in 是数组）
pub const Leaf = struct { field: []const u8, op: Op, value: json.Value = .nil };

/// 解析后的列表请求
pub const TableRequest = struct {
    page: u64 = 1, // 从 1 开始
    page_size: u64 = 10,
    sorts: []const Sort = &.{},
    total: ?u64 = null, // 前端已知的总数：有它时不再数行数
    filters: []const Filter = &.{},
    searches: []const Search = &.{},
    cond: ?Cond = null,
    params: []const Param = &.{},
    day_offset_minutes: i32 = 0, // 日期时间列上只写了日期的区间按整天算：一天从这个偏移（比 UTC 早几分钟）的零点开始

    /// 查询栏的参数：第一个值（没有是 null）
    pub fn param(self: *const TableRequest, key: []const u8) ?[]const u8 {
        for p in self.params {
            if (p.key == key and p.values.len > 0) return p.values[0];
        }
        return null;
    }
};

/// 一页的结果
pub fn TablePage(Row: type) type {
    return struct { rows: []Row, total: u64, page: u64, size: u64 };
}

/// 地址栏的查询串（不带 ?）拆成键值对：& 分开，+ 是空格，%XX 解码
pub fn query_pairs(a: mem.Allocator, text: []const u8) ![]const [2][]const u8 {
    var out = List([2][]const u8).init(a);
    var it = text.split("&");
    while (it.next()) |part| {
        if (part.len == 0) continue;
        const eq = part.index_of("=");
        const k = if (eq) |i| part[0..i] else part;
        const v = if (eq) |i| part[i + 1 ..] else "";
        out.push(.{ try url_decode(a, k), try url_decode(a, v) });
    }
    return out.to_owned_slice();
}

fn url_decode(a: mem.Allocator, s: []const u8) ![]const u8 {
    if (s.index_of("%") == null and s.index_of("+") == null) return s;
    var out = List(u8).init(a);
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == '+') {
            out.push(' ');
        } else if (c == '%' and i + 2 < s.len) {
            out.push(fmt.parse_int(u8, s[i + 1 .. i + 3], 16) catch return error.bad_query_string);
            i += 2;
        } else if (c == '%') {
            return error.bad_query_string;
        } else {
            out.push(c);
        }
        i += 1;
    }
    return out.to_owned_slice();
}

/// 键值对 → 列表请求：page / pageSize（默认 1、10，超过 max_page_size 报 page_size_too_large）、sort、total、
/// filter.列（空白的值去掉）、search.列（去掉前后空白，空的不算）、condition（JSON），其余进 params
pub fn parse_table_request(a: mem.Allocator, pairs: []const [2][]const u8) !TableRequest {
    var req = TableRequest{};
    var filters = List(Filter).init(a);
    var searches = List(Search).init(a);
    var params = List(Param).init(a);
    for p in pairs {
        const k = p[0];
        const v = p[1];
        if (k == "page") {
            req.page = positive(v) ?? return error.bad_page;
        } else if (k == "pageSize" or k == "page_size") {
            req.page_size = positive(v) ?? return error.bad_page_size;
            if (req.page_size > max_page_size) return error.page_size_too_large;
        } else if (k == "total") {
            if (v.len != 0) req.total = fmt.parse_int(u64, v, 10) catch return error.bad_total;
        } else if (k == "sort") {
            req.sorts = parse_sort(a, v);
        } else if (k == "condition") {
            if (v.len != 0) {
                const tree = json.parse(json.Value, a, v, .{}) catch return error.condition_not_json;
                req.cond = try cond_of(a, tree);
            }
        } else if (k.starts_with("filter.")) {
            const t = v.trim();
            if (t.len != 0) append_to(Filter, a, &filters, k["filter.".len..], v);
        } else if (k.starts_with("search.")) {
            const t = v.trim();
            if (t.len != 0 and find(Search, searches.items, k["search.".len..]) == null) searches.push(.{ .key = k["search.".len..], .text = t });
        } else {
            append_to(Param, a, &params, k, v);
        }
    }
    req.filters = filters.to_owned_slice();
    req.searches = searches.to_owned_slice();
    req.params = params.to_owned_slice();
    return req;
}

fn positive(s: []const u8) ?u64 {
    const n = fmt.parse_int(u64, s, 10) catch return null;
    return if (n == 0) null else n;
}

fn find(T: type, xs: []const T, key: []const u8) ?usize {
    for x, i in xs, [0..) {
        if (x.key == key) return i;
    }
    return null;
}

// 同名的键收成一项的几个值
fn append_to(T: type, a: mem.Allocator, list: *List(T), key: []const u8, v: []const u8) void {
    if (find(T, list.items, key)) |i| {
        const old = list.items[i].values;
        const vs = mem.alloc(a, []const u8, old.len + 1);
        for x, j in old, [0..) { vs[j] = x; }
        vs[old.len] = v;
        list.items[i].values = vs;
        return;
    }
    list.push(.{ .key = key, .values = mem.dupe(a, []const u8, &.{v}) });
}

/// 排序参数：'-amount,name' 或 'amount desc, name asc'
pub fn parse_sort(a: mem.Allocator, text: []const u8) []const Sort {
    var out = List(Sort).init(a);
    var it = text.split(",");
    while (it.next()) |raw| {
        const item = raw.trim();
        if (item.len == 0) continue;
        const sp = item.index_of(" ");
        const name = if (sp) |i| item[0..i] else item;
        const dir = if (sp) |i| item[i + 1 ..].trim() else "";
        if (name.starts_with("-")) {
            out.push(.{ .key = name[1..], .desc = true });
        } else {
            out.push(.{ .key = name, .desc = dir == "desc" or dir == "DESC" or dir == "descend" });
        }
    }
    return out.to_owned_slice();
}

/// JSON 的条件树 → Cond（{ all: [...] } / { any: [...] } / { not: … } / { field, op, value }）
pub fn cond_of(a: mem.Allocator, v: json.Value) !Cond {
    if (v != .object) return error.bad_condition;
    if (v.get("all")) |xs| return .{ .all = try conds_of(a, xs) };
    if (v.get("any")) |xs| return .{ .any = try conds_of(a, xs) };
    if (v.get("not")) |x| {
        const p = mem.create(a, Cond);
        p.* = try cond_of(a, x);
        return .{ .negate = p };
    }
    const field = v.get("field") ?? return error.bad_condition;
    const op = v.get("op") ?? return error.bad_condition;
    if (field != .string or op != .string) return error.bad_condition;
    return .{ .leaf = .{ .field = field.string, .op = op_of(op.string) ?? return error.unknown_condition_op, .value = v.get("value") ?? .nil } };
}

fn conds_of(a: mem.Allocator, v: json.Value) ![]const Cond {
    if (v != .array) return error.bad_condition;
    const out = mem.alloc(a, Cond, v.array.len);
    for x, i in v.array, [0..) { out[i] = try cond_of(a, x); }
    return out;
}

fn op_of(s: []const u8) ?Op {
    const names = [_][]const u8{ "eq", "ne", "gt", "gte", "lt", "lte", "between", "in", "notIn", "contains", "notContains", "startsWith", "endsWith", "exists", "empty", "isNull", "notNull" };
    const ops = [_]Op{ .eq, .ne, .gt, .gte, .lt, .lte, .between, .one_of, .not_in, .contains, .not_contains, .starts_with, .ends_with, .exists, .empty, .is_null, .not_null };
    for n, i in names, [0..) {
        if (n == s) return ops[i];
    }
    return null;
}

// ---------------------------------------------------------------- 结果列

/// 结果列的类型：怎么从文字读值、能不能做关键字筛选
pub const Kind = enum { text, int, float, boolean, date, datetime, decimal, uuid, other };

/// 结果行 Row 的列：名字和类型（编译期）
pub fn Columns(Row: type) type {
    return struct {
        pub const names = comptime names_of(Row);
        pub const kinds = comptime kinds_of(Row);
    };
}

fn names_of(Row: type) [#fields(Row).len][]const u8 {
    comptime var out: [#fields(Row).len][]const u8 = undefined;
    comptime {
        for f, i in #fields(Row), [0..) { out[i] = f.name; }
    }
    return out;
}

fn kinds_of(Row: type) [#fields(Row).len]Kind {
    comptime var out: [#fields(Row).len]Kind = undefined;
    comptime {
        for f, i in #fields(Row), [0..) { out[i] = kind_of(f.type); }
    }
    return out;
}

fn kind_of(T0: type) Kind {
    const T = if (#type_kind(T0) == .optional) #elem(T0) else T0;
    if (T == []const u8) return .text;
    if (T == time.Date) return .date;
    if (T == time.DateTime) return .datetime;
    if (T == bytes.Uuid) return .uuid;
    if (comptime decimal_type(T)) return .decimal;
    return switch (#type_kind(T)) {
        .int => .int,
        .float => .float,
        .bool => .boolean,
        else => .other,
    };
}

fn decimal_type(T: type) bool {
    return T == d64 or T == d128;
}

// 名字 → 第几列；不在结果里报 unknown_column
fn column_index(names: []const []const u8, key: []const u8) !usize {
    for n, i in names, [0..) {
        if (n == key) return i;
    }
    return error.unknown_column;
}

/// 地址栏里的文字按列的类型读成值：文本原样；布尔认 true / false / 1 / 0；数字、日期、日期时间、十进制、UUID 照各自的写法，读不成报 bad_value
pub fn value_of_text(kind: Kind, s: []const u8) !Value {
    return switch (kind) {
        .text => .{ .text = s },
        .int => .{ .int = fmt.parse_int(i64, s, 10) catch return error.bad_value },
        .float => .{ .float = fmt.parse_float(f64, s) catch return error.bad_value },
        .boolean => if (s == "true" or s == "1") Value{ .boolean = true } else if (s == "false" or s == "0") Value{ .boolean = false } else error.bad_value,
        .date => .{ .date = time.Date.parse(s) catch return error.bad_value },
        .datetime => .{ .datetime = time.DateTime.parse(s) catch return error.bad_value },
        .decimal => .{ .dec = decimal.parse(d128, s) ?? return error.bad_value },
        .uuid => .{ .uuid = bytes.Uuid.parse(s) catch return error.bad_value },
        .other => error.not_filterable, // 嵌套的对象、JSON 列：不能按文字筛
    };
}

// JSON 里的值按列的类型读：文字交给 value_of_text，数字按列是整数 / 浮点 / 十进制
fn value_of_json(a: mem.Allocator, kind: Kind, v: json.Value) !Value {
    return switch (v) {
        .string => |s| value_of_text(kind, s),
        .integer => |n| switch (kind) {
            .int => Value{ .int = n },
            .float => Value{ .float = n as f64 },
            .decimal => Value{ .dec = n as d128 },
            .text => Value{ .text = fmt.alloc_print(a, $"{n}") },
            else => error.bad_value,
        },
        .float => |x| switch (kind) {
            .float => Value{ .float = x },
            .decimal => Value{ .dec = decimal.parse(d128, fmt.alloc_print(a, $"{x}")) ?? return error.bad_value },
            else => error.bad_value,
        },
        .boolean => |b| if (kind == .boolean) Value{ .boolean = b } else error.bad_value,
        else => error.bad_value,
    };
}

/// 列表请求在 inner（查询的计划）外面加上：结果列当派生表 x，条件、排序、分页。count 是数行数的那条（不带排序、分页）
pub const Planned = struct { rows: Select, count: Select };

pub fn plan_table(a: mem.Allocator, inner0: Select, names: []const []const u8, kinds: []const Kind, req: TableRequest) !Planned {
    if (req.page == 0 or req.page_size == 0) return error.bad_page;
    if (req.page_size > max_page_size) return error.page_size_too_large;
    if (inner0.items.len != names.len) return error.table_columns_mismatch; // 值对象展开成几列、嵌套投影：结果列和字段对不上
    var inner = inner0;
    const named = mem.alloc(a, SelectItem, inner.items.len);
    for it, i in inner.items, [0..) {
        named[i] = it;
        named[i].alias = names[i];
    }
    inner.items = named;
    const sub = mem.create(a, Select);
    sub.* = inner;
    const outer_items = mem.alloc(a, SelectItem, names.len);
    for n, i in names, [0..) {
        outer_items[i] = .{ .expr = col_of("x", n), .enc = inner.items[i].enc, .json = inner.items[i].json };
    }
    var where: ?Expr = null;
    for f in req.filters {
        const i = try column_index(names, f.key);
        const vals = mem.alloc(a, Expr, f.values.len);
        for v, j in f.values, [0..) { vals[j] = .{ .value = try value_of_text(kinds[i], v.trim()) }; }
        where = and_(a, where, if (vals.len == 1) bin(a, .eq, col_of("x", names[i]), vals[0]) else in_list(a, col_of("x", names[i]), vals, false));
    }
    for s in req.searches {
        const i = try column_index(names, s.key);
        if (kinds[i] != .text) return error.not_searchable; // 只有文本列能做关键字筛选
        where = and_(a, where, contains(a, col_of("x", names[i]), s.text));
    }
    if (req.cond) |c| where = and_(a, where, try cond_expr(a, c, names, kinds, req.day_offset_minutes));
    const order = mem.alloc(a, Order, req.sorts.len);
    for s, i in req.sorts, [0..) {
        order[i] = .{ .expr = col_of("x", names[try column_index(names, s.key)]), .desc = s.desc };
    }
    var rows = Select{ .items = outer_items, .from = .{ .name = "", .alias = "x", .sub = sub }, .where = where, .order = order, .toggle = inner.toggle };
    const count = count_rows(a, rows);
    rows.limit = req.page_size;
    rows.offset = (req.page - 1) * req.page_size;
    return .{ .rows, .count };
}

fn and_(a: mem.Allocator, x: ?Expr, y: Expr) Expr {
    return if (x) |v| bin(a, .and_, v, y) else y;
}

fn cond_expr(a: mem.Allocator, c: Cond, names: []const []const u8, kinds: []const Kind, offset_min: i32) !Expr {
    switch (c) {
        .all => |xs| {
            var out: ?Expr = null;
            for x in xs { out = and_(a, out, try cond_expr(a, x, names, kinds, offset_min)); }
            return out ?? .{ .lit = .{ .boolean = true } };
        },
        .any => |xs| {
            var out: ?Expr = null;
            for x in xs {
                const e = try cond_expr(a, x, names, kinds, offset_min);
                out = if (out) |o| bin(a, .or_, o, e) else e;
            }
            return out ?? .{ .lit = .{ .boolean = false } };
        },
        .negate => |x| return not(a, try cond_expr(a, x.*, names, kinds, offset_min)),
        .leaf => |l| {
            const i = column_index(names, l.field) catch return error.unknown_column;
            const col = col_of("x", names[i]);
            const k = kinds[i];
            return switch (l.op) {
                .eq => bin(a, .eq, col, .{ .value = try value_of_json(a, k, l.value) }),
                .ne => bin(a, .ne, col, .{ .value = try value_of_json(a, k, l.value) }),
                .gt => bin(a, .gt, col, .{ .value = try value_of_json(a, k, l.value) }),
                .gte => bin(a, .ge, col, .{ .value = try value_of_json(a, k, l.value) }),
                .lt => bin(a, .lt, col, .{ .value = try value_of_json(a, k, l.value) }),
                .lte => bin(a, .le, col, .{ .value = try value_of_json(a, k, l.value) }),
                .one_of, .not_in => {
                    if (l.value != .array) return error.bad_value;
                    const vals = mem.alloc(a, Expr, l.value.array.len);
                    for v, j in l.value.array, [0..) { vals[j] = .{ .value = try value_of_json(a, k, v) }; }
                    return in_list(a, col, vals, l.op == .not_in);
                },
                .contains => contains(a, col, try text_of(a, l.value)),
                .not_contains => not(a, contains(a, col, try text_of(a, l.value))),
                .starts_with => starts_with(a, col, try text_of(a, l.value)),
                .ends_with => ends_with(a, col, try text_of(a, l.value)),
                .is_null => is_null(a, col),
                .not_null => is_not_null(a, col),
                .exists => if (k == .text) bin(a, .and_, is_not_null(a, col), bin(a, .ne, col, .{ .value = .{ .text = "" } })) else is_not_null(a, col),
                .empty => if (k == .text) bin(a, .or_, is_null(a, col), bin(a, .eq, col, .{ .value = .{ .text = "" } })) else is_null(a, col),
                .between => {
                    if (l.value != .array or l.value.array.len != 2) return error.bad_value;
                    return range_of(a, col, k, l.value.array[0], l.value.array[1], offset_min);
                },
            };
        },
    }
}

fn text_of(a: mem.Allocator, v: json.Value) ![]const u8 {
    return switch (v) {
        .string => |s| s,
        .integer => |n| fmt.alloc_print(a, $"{n}"),
        else => error.bad_value,
    };
}

/// 一列在两个值之间（含两端），任一端为空（null、空字符串）时不限；日期时间列上只写了日期的一端按整天算
/// （起端是那天的零点，止端是“早于后一天的零点”；零点按 offset_min 的偏移）
fn range_of(a: mem.Allocator, col: Expr, k: Kind, lo: json.Value, hi: json.Value, offset_min: i32) !Expr {
    var out: ?Expr = null;
    if (!blank(lo)) {
        const v = if (day_only(k, lo)) Value{ .datetime = try day_start(lo.string, 0, offset_min) } else try value_of_json(a, k, lo);
        out = and_(a, out, bin(a, .ge, col, .{ .value = v }));
    }
    if (!blank(hi)) {
        if (day_only(k, hi)) {
            out = and_(a, out, bin(a, .lt, col, .{ .value = .{ .datetime = try day_start(hi.string, 1, offset_min) } }));
        } else {
            out = and_(a, out, bin(a, .le, col, .{ .value = try value_of_json(a, k, hi) }));
        }
    }
    return out ?? .{ .lit = .{ .boolean = true } };
}

fn blank(v: json.Value) bool {
    return v == .nil or (v == .string and v.string.len == 0);
}

fn day_only(k: Kind, v: json.Value) bool {
    return k == .datetime and v == .string and v.string.len == 10;
}

// 某一天（加 plus 天）在偏移 offset_min 下的零点，换成 UTC
fn day_start(s: []const u8, plus: i64, offset_min: i32) !time.DateTime {
    const d = (time.Date.parse(s) catch return error.bad_value).add_days(plus);
    return time.DateTime.from_unix(d.to_days() * 86400 - (offset_min as i64) * 60);
}
