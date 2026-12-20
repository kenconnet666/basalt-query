//*
经 basalt-postgres 跑渲染好的查询：参数转成文本协议（Value → ?[]const u8）、按位置解码成 Row（std.db.decode）、文本拷进分配器。
    const rows = try all(a, &conn, rendered, Row);
    const rows = try fetch(a, &conn, q);            // LINQ 写的查询
*//

import std.core.mem;
import std.core.fmt;
import postgres;
import std.db;
import query;
import query.{Value, Rendered};
import .dialect.{postgres_dialect};

// Value → 文本协议的参数（拷进 a；NULL 是 null）
fn param_texts(a: mem.Allocator, params: []const Value) []const ?[]const u8 {
    const out = mem.alloc(a, ?[]const u8, params.len);
    for v, i in params, [0..) {
        out[i] = switch (v) {
            .null_ => null,
            .int => |x| fmt.alloc_print(a, $"{x}"),
            .float => |x| fmt.alloc_print(a, $"{x}"),
            .text => |x| mem.dupe(a, u8, x),
            .boolean => |x| mem.dupe(a, u8, if (x) "t" else "f"),
            .date => |x| fmt.alloc_print(a, $"{x}"),
            .datetime => |x| fmt.alloc_print(a, $"{x}"),
            .uuid => |x| fmt.alloc_print(a, $"{x}"),
        };
    }
    return out;
}

/// 全部结果行（文本字段拷进 a）
pub fn all(a: mem.Allocator, conn: *postgres.Conn, r: Rendered, Row: type) ![]Row {
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    defer res.deinit();
    const out = mem.alloc(a, Row, res.rows());
    for i in [0..res.rows()) {
        out[i] = query.own_row(a, Row, try res.decode(Row, i));
    }
    return out;
}

/// 没有结果的语句（insert / update / delete / DDL）
pub fn run(a: mem.Allocator, conn: *postgres.Conn, r: Rendered) !void {
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    res.deinit();
}

/// 嵌套投影要的（query.fetch_nested）：方言，和“每行解码成 Row 再读后面的键列”
pub const Ops = struct {
    pub const dialect = postgres_dialect;

    pub fn rows(a: mem.Allocator, conn: *postgres.Conn, r: Rendered, Row: type, Key: type) ![]db.Keyed(Row, Key) {
        var res = try conn.query_params(r.sql, param_texts(a, r.params));
        defer res.deinit();
        const out = mem.alloc(a, db.Keyed(Row, Key), res.rows());
        for i in [0..res.rows()) {
            const kr = try res.decode_keyed(Row, Key, i);
            out[i] = .{ .row = query.own_row(a, Row, kr.row), .key = query.own_key(a, Key, kr.key) };
        }
        return out;
    }
};

/// 跑一个 LINQ 写出来的查询（query.Query(R, K)；有嵌套投影的再发子查询拼回）
pub fn fetch(a: mem.Allocator, conn: *postgres.Conn, q: $Q) ![]Q.Row {
    if (Q.has_nested) return query.fetch_nested(Ops, a, conn, q);
    const sel = try q.plan(a);
    return all(a, conn, try query.select(a, postgres_dialect, sel), Q.Row);
}

/// 聚合查询（collect count / sum / min / max / avg）的值：结果就一行一列
pub fn scalar(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !Q.Row {
    const rows = try fetch(a, conn, q);
    return rows[0];
}

/// collect first 的值：第一行，没有行是 null
pub fn fetch_one(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !?Q.Row {
    const rows = try fetch(a, conn, q);
    return if (rows.len > 0) rows[0] else null;
}
