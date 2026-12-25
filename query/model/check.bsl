//*
写库以前按实体的声明把值查一遍（对照 easy-query-ts 的 validators）：文本多长（.length(n)）、小数几位（.digits(总位数, 小数位)）、
自己加的规则（.rule(…)，标准库 std.core.fmt.schema 的）、该给的给了没有；值对象一层层查进去。类型本来就管住的（枚举、整数、日期、JSON 列的形状）不用查。

    var bad: [8]query.Invalid = undefined;
    const n = query.check(User, &form, &bad);              // 要插入的：实体自己，或者只有几个字段的表单
    const m = query.check_patch(User, &patch, &bad);       // 要改的：null 是没给，跳过
    for x in bad[0..#min(n, bad.len)] { … x.field … x.reason … }

表单是任意的结构体，字段按名字对到实体的字段（没有这个字段是编译错误）。字段的类型不必和实体一样：实体上不可空的写成 ?T，就是“可能没给”。
给的数是一共几处不对，前面的记进 bad。字段名写全（值对象里的是 address.city），reason 默认是英文；要自己写话的看 kind 和 limit。
*//

import std.core.fmt;
import sql.{is_decimal};

/// 一处不对
pub const Invalid = struct {
    field: []const u8,
    kind: Kind,
    limit: u32 = 0, // 最多几个字、几位
    reason: []const u8,

    /// 没给（不可空、库里也不会填）、太长、小数点后太多、整数部分太长、不合 .rule 的
    pub const Kind = enum { required, too_long, decimal_places, integer_digits, rule };
};

/// 要插入的一行或者一份表单
pub fn check(E: type, value: *const $V, bad: []Invalid) usize {
    var out = Found{ .bad };
    walk(E, V, value, "", false, &out);
    return out.n;
}

/// 要改的几列：null 是没给
pub fn check_patch(E: type, value: *const $V, bad: []Invalid) usize {
    var out = Found{ .bad };
    walk(E, V, value, "", true, &out);
    return out.n;
}

const Found = struct {
    bad: []Invalid,
    n: usize = 0,

    fn add(self: *Found, x: Invalid) void {
        if (self.n < self.bad.len) self.bad[self.n] = x;
        self.n += 1;
    }
};

fn walk(E: type, V: type, value: *const V, comptime path: []const u8, comptime patch: bool, out: *Found) void {
    if (comptime #type_kind(V) != .struct_)
        #compile_error("query.check: the value must be a struct with the entity's fields");
    for f in #fields(V) {
        if (comptime !#has_field(E, f.name)) #compile_error("query.check: the entity has no field '" ++ f.name ++ "'");
        for ef in #fields(E) {
            if (comptime ef.name == f.name) one(E, ef, f.type, &#field(value.*, f.name), path ++ f.name, patch, out);
        }
    }
}

// 实体的字段 ef，给的值是 v
fn one(
    E: type, comptime ef: #StructField, T: type, v: *const T, comptime path: []const u8, comptime patch: bool,
    out: *Found
) void {
    if (comptime #type_kind(T) == .optional) {
        if (v.*) |*x| return one(E, ef, #elem(T), x, path, patch, out);
        if (comptime patch or #type_kind(ef.type) == .optional or filled(ef)) return;
        return out.add(.{ .field = path, .kind = .required, .reason = "required" });
    }
    const Want = Plain(ef.type);
    if (comptime #attr(ef, Embed) != null) { // 值对象：列都在它里面（变体的那种由类型管住）
        if (comptime #type_kind(Want) == .struct_ and #type_kind(T) == .struct_)
            walk(Want, T, v, path ++ ".", patch, out);
        return;
    }
    const c = comptime #attr(ef, Column) ?? Column{};
    if (comptime c.length != 0 and T == []const u8) {
        if (chars_over(v.*, c.length as usize))
            out.add(.{
                .field = path, .kind = .too_long, .limit = c.length,
                .reason = comptime $"must be at most {c.length} characters"
            });
    }
    if (comptime c.precision != 0 and is_decimal(T)) {
        const whole = comptime c.precision - c.scale;
        const n = digits_of(T, v.*);
        if (n[1] > c.scale as usize)
            out.add(.{
                .field = path, .kind = .decimal_places, .limit = c.scale,
                .reason = comptime $"must have at most {c.scale} decimal places"
            });
        if (n[0] > whole as usize)
            out.add(.{
                .field = path, .kind = .integer_digits, .limit = whole,
                .reason = comptime $"must have at most {whole} integer digits"
            });
    }
    if (comptime #attr(ef, Rule)) |r| {
        if (comptime T != Want)
            #compile_error("query.check: '" ++ path ++ "' has a rule, so its type must match the entity's");
        if (r.reason(v as *const anyopaque)) |why| out.add(.{ .field = path, .kind = .rule, .reason = why });
    }
}

fn Plain(T: type) type {
    return if (#type_kind(T) == .optional) #elem(T) else T;
}

// 没给时库或者 ORM 会填的
fn filled(comptime f: #StructField) bool {
    return #attr(f, Auto) != null or #attr(f, Version) != null or #attr(f, SoftDelete) != null
        or #attr(f, Default) != null or #attr(f, OnUpdate) != null or #attr(f, DbDefault) != null
        or #attr(f, Generated) != null;
}

// 码点数比 most 多：库里的 VARCHAR(n) 数的是字，不是字节
fn chars_over(s: []const u8, most: usize) bool {
    if (s.len <= most) return false;
    var n: usize = 0;
    for ch in s { if (ch & 0xc0 != 0x80) n += 1; }
    return n > most;
}

// 小数点前几位（0.5 是 0 位）、后几位（末尾的 0 不算：1.500 是 1 位）
fn digits_of(T: type, v: T) [2]usize {
    var buf: [128]u8 = undefined;
    const s = fmt.buf_print(&buf, $"{v}") catch return .{ 0, 0 };
    var int: usize = 0;
    var frac: usize = 0;
    var last: usize = 0; // 最后一个不是 0 的小数位
    var point = false;
    for ch in s {
        if (ch == '.') { point = true; continue; }
        if (ch < '0' or ch > '9') continue;
        if (point) {
            frac += 1;
            if (ch != '0') last = frac;
        } else if (int != 0 or ch != '0') int += 1;
    }
    return .{ int, last };
}
