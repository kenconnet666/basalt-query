//*
数组列（PostgreSQL 的 text[]、integer[] ……；`col.array(T)`，字段是 []const T）：值按数组的文本写进去、读出来再拆开，元素照它自己的类型转。
文本的写法：{a,"b,c",NULL}——有逗号、花括号、引号、反斜杠、空白、空串、或者就是 NULL 这四个字母的元素加双引号，里面的 " 和 \\ 前面加反斜杠；
不带引号的 NULL 是空值。只有一维的。
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import std.core.text.ascii;
import sql;
import sql.{Value, value_of, parse_text};

/// 一串值 → 数组的文本
pub fn array_text(a: mem.Allocator, xs: []const $T) []const u8 {
    var out = List(u8).init(a);
    out.push('{');
    for x, i in xs, [0..) {
        if (i != 0) out.push(',');
        push_element(&out, a, value_of(x));
    }
    out.push('}');
    return out.to_owned_slice();
}

/// 参数里的一串值（Value.many）→ 数组的文本
pub fn many_text(a: mem.Allocator, m: sql.Many) []const u8 {
    var out = List(u8).init(a);
    out.push('{');
    for i in [0..m.len) {
        if (i != 0) out.push(',');
        push_element(&out, a, m.get(i));
    }
    out.push('}');
    return out.to_owned_slice();
}

fn push_element(out: *List(u8), a: mem.Allocator, v: Value) void {
    const s: []const u8 = switch (v) {
        .null_ => return out.append_slice("NULL"),
        .int => |x| fmt.alloc_print(a, $"{x}"),
        .float => |x| fmt.alloc_print(a, $"{x}"),
        .wide_float => |x| fmt.alloc_print(a, $"{x}"),
        .boolean => |x| if (x) "t" else "f",
        .text => |x| x,
        .date => |x| fmt.alloc_print(a, $"{x}"),
        .time => |x| fmt.alloc_print(a, $"{x}"),
        .datetime => |x| fmt.alloc_print(a, $"{x}"),
        .uuid => |x| fmt.alloc_print(a, $"{x}"),
        .dec => |x| fmt.alloc_print(a, $"{x}"),
        .big => |x| x.text(a),
        .bytes, .many => #panic("query: this element type doesn't go in an array column"),
    };
    var quote = s.len == 0 or ascii.eql_ignore_case(s, "NULL");
    for ch in s {
        if (ch == ',' or ch == '{' or ch == '}' or ch == '"' or ch == '\\' or ch <= ' ') quote = true;
    }
    if (!quote) return out.append_slice(s);
    out.push('"');
    for ch in s {
        if (ch == '"' or ch == '\\') out.push('\\');
        out.push(ch);
    }
    out.push('"');
}

/// 数组的文本 → 元素（拷进 a）：格式不对报 bad_array，多维的报 multi_dimensional_array
pub fn parse_array(E: type, a: mem.Allocator, text: []const u8) ![]E {
    if (text.len < 2 or text[0] != '{' or text[text.len - 1] != '}') return error.bad_array;
    var out = List(E).init(a);
    const end = text.len - 1;
    var i: usize = 1;
    while (i < end) {
        var s: []const u8 = "";
        var quoted = false;
        if (text[i] == '{') return error.multi_dimensional_array;
        if (text[i] == '"') {
            quoted = true;
            var buf = List(u8).init(a);
            i += 1;
            while (i < end and text[i] != '"') {
                if (text[i] == '\\') i += 1;
                if (i >= end) return error.bad_array;
                buf.push(text[i]);
                i += 1;
            }
            if (i >= end) return error.bad_array;
            i += 1;
            s = buf.to_owned_slice();
        } else {
            const start = i;
            while (i < end and text[i] != ',') i += 1;
            s = mem.dupe(a, u8, text[start..i]);
        }
        if (!quoted and s == "NULL") {
            if (#type_kind(E) == .optional) out.push(null) else return error.unexpected_null;
        } else {
            out.push(try element(E, s));
        }
        if (i < end) {
            if (text[i] != ',') return error.bad_array;
            i += 1;
        }
    }
    return out.to_owned_slice();
}

fn element(E: type, s: []const u8) !E {
    if (#type_kind(E) == .optional) return try element(#elem(E), s);
    if (E == []const u8) return s;
    return try parse_text(E, s);
}

import std.core.testing;

test "数组的文本：引号、反斜杠、逗号、NULL 和文字 \"NULL\"、空串来回" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const xs = try parse_array(?[]const u8, a, "{a,\"b,c\",\"x\\\"y\",\"back\\\\slash\",NULL,\"NULL\",\"\"}");
    try #expect(xs.len == 7
        and xs[1].! == "b,c"
        and xs[2].! == "x\"y"
        and xs[3].! == "back\\slash"
        and xs[4] == null
        and xs[5].! == "NULL"
        and xs[6].! == "");
    try #expect(array_text(a, xs as []const ?[]const u8)
        == "{a,\"b,c\",\"x\\\"y\",\"back\\\\slash\",NULL,\"NULL\",\"\"}");
    try #expect((try parse_array(i32, a, "{}")).len == 0 and (try parse_array(i32, a, "{1,-2}"))[1] == -2);
    if (parse_array(i32, a, "{{1,2},{3,4}}")) |_| try #expect(false)
    else |e| try #expect(e == error.multi_dimensional_array);
    if (parse_array(i32, a, "{1,NULL}")) |_| try #expect(false) else |e| try #expect(e == error.unexpected_null);
}
