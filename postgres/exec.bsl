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

/// 写入（实体的 INSERT / UPDATE / DELETE，query.write）：insert 一次写几行，update / delete 按主键，后两个返回影响的行数
pub fn insert(a: mem.Allocator, conn: *postgres.Conn, E: type, rows: []const E) !void {
    for st in try query.insert_stmts(E, a, postgres_dialect, rows) { try run(a, conn, st); }
}

/// 写一行，返回新行的主键（INSERT … RETURNING 主键列；要求实体恰好一个主键列）
pub fn insert_one(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !query.PkType(E) {
    const meta = query.MetaOf(E).get();
    if (meta.pk.len != 1) return error.no_single_primary_key;
    const pk_col = (meta.field(meta.pk[0]) ?? return error.no_single_primary_key).column;
    const stmts = try query.insert_stmts(E, a, postgres_dialect, &.{row});
    const sql = fmt.alloc_print(a, $"{stmts[0].sql} RETURNING \"{pk_col}\"");
    var res = try conn.query_params(sql, param_texts(a, stmts[0].params));
    defer res.deinit();
    return db.parse_text(query.PkType(E), res.get(0, 0));
}

// 命令标签（"UPDATE 3"、"DELETE 0"）最后的数：影响的行数
fn affected(tag: []const u8) u64 {
    var n: u64 = 0;
    var mult: u64 = 1;
    var i = tag.len;
    while (i > 0 and tag[i - 1] >= '0' and tag[i - 1] <= '9') {
        i -= 1;
        n += (tag[i] - '0') as u64 * mult;
        mult *= 10;
    }
    return n;
}

pub fn update(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !u64 {
    const r = try query.update_stmt(E, a, postgres_dialect, row);
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    defer res.deinit();
    return affected(res.tag);
}

pub fn delete(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !u64 {
    const r = try query.delete_stmt(E, a, postgres_dialect, row);
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    defer res.deinit();
    return affected(res.tag);
}

/// 写一行或几行：主键已经有就改成这一行的值（主键由调用的人给；ON CONFLICT … DO UPDATE）
pub fn upsert(a: mem.Allocator, conn: *postgres.Conn, E: type, rows: []const E) !void {
    for st in try query.upsert_stmts(E, a, postgres_dialect, rows) { try run(a, conn, st); }
}

/// 真删（不管有没有 @SoftDelete），返回删了几行
pub fn hard_delete(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !u64 {
    const r = try query.hard_delete_stmt(E, a, postgres_dialect, row);
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    defer res.deinit();
    return affected(res.tag);
}

/// 按条件批量删除：条件取一个查询的 where（选什么无所谓），返回删了几行
pub fn delete_where(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !u64 {
    const sel = try q.plan(a);
    const r = try query.delete_where_stmt(a, postgres_dialect, sel);
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    defer res.deinit();
    return affected(res.tag);
}

/// 按条件批量更新：sets 是要改的字段（`.{ .price = … }`），条件取一个查询的 where；返回改了几行
pub fn update_where(a: mem.Allocator, conn: *postgres.Conn, E: type, sets: $S, q: $Q) !u64 {
    const sel = try q.plan(a);
    const r = try query.update_where_stmt(E, a, postgres_dialect, sets, sel);
    var res = try conn.query_params(r.sql, param_texts(a, r.params));
    defer res.deinit();
    return affected(res.tag);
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
