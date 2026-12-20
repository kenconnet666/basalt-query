//*
和方言无关的 SQL 语法树 Plan（docs/design.md 第 1 节）：查询（语言侧的 #QueryExpr，或者直接手写这些节点）先变成它，方言再把它渲染成 SQL 文本 + 参数。
节点都放在调用的人给的分配器里（一般是每个查询一个 arena，用完整个放掉）。
*//

import std.core.mem;

/// 参数的值（绑定时按类型走驱动）
pub const Value = union(enum) {
    null_: void,
    int: i64,
    float: f64,
    text: []const u8,
    boolean: bool,
};

pub const Col = struct { table: []const u8 = "", name: []const u8 };

pub const BinOp = enum { eq, ne, lt, le, gt, ge, and_, or_, add, sub, mul, div, like };

pub const Expr = union(enum) {
    col: Col,
    value: Value, // 渲染成占位符（值进参数列表，不拼进文本）
    bin: *const Bin,
    not: *const Expr,
    is_null: *const Expr,
    is_not_null: *const Expr,
    call: *const Call, // 中性函数（白名单，方言映射）
};

pub const Bin = struct { op: BinOp, lhs: Expr, rhs: Expr };

/// 中性的函数名（每个方言自己映射成 SQL，没有的是错误）
pub const Func = enum { lower, upper, length, coalesce, abs, count, sum, min, max, avg };

pub const Call = struct { func: Func, args: []const Expr };

pub const SelectItem = struct { expr: Expr, alias: []const u8 = "" };

pub const Order = struct { expr: Expr, desc: bool = false };

pub const Select = struct {
    items: []const SelectItem,
    from: []const u8,
    where: ?Expr = null,
    order: []const Order = &.{},
    limit: ?u64 = null,
    offset: ?u64 = null,
};

// 构造的小帮手（节点放在分配器里）
pub fn col(name: []const u8) Expr {
    return .{ .col = .{ .name = name } };
}

pub fn int(v: i64) Expr {
    return .{ .value = .{ .int = v } };
}

pub fn text(v: []const u8) Expr {
    return .{ .value = .{ .text = v } };
}

pub fn bin(a: mem.Allocator, op: BinOp, lhs: Expr, rhs: Expr) Expr {
    const n = mem.create(a, Bin);
    n.* = .{ .op = op, .lhs = lhs, .rhs = rhs };
    return .{ .bin = n };
}

pub fn call(a: mem.Allocator, f: Func, args: []const Expr) Expr {
    const n = mem.create(a, Call);
    n.* = .{ .func = f, .args = mem.dupe(a, Expr, args) };
    return .{ .call = n };
}
