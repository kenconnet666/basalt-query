//*
经 basalt-sqlite 跑渲染好的查询：绑参数（Value 按类型绑）、按位置解码成 Row（std.db.decode）、文本拷进分配器（SQLite 给的切片只到下一次 step 前有效）。
    const rows = try all(a, &db, rendered, Row);
*//

import std.core.collections.{List};
import std.core.mem;
import sqlite;
import std.db;
import query;
import query.{Value, Rendered};



fn bind_values(st: *sqlite.Stmt, params: []const Value) !void {
    for v, i in params, [0..) {
        const at = (i + 1) as i32;
        switch (v) {
            .null_ => {
                const none: ?i64 = null;
                try st.bind(at, none);
            },
            .int => |x| try st.bind(at, x),
            .float => |x| try st.bind(at, x),
            .text => |x| try st.bind(at, x),
            .boolean => |x| try st.bind(at, x),
            .date => |x| try st.bind(at, x),
            .datetime => |x| try st.bind(at, x),
            .uuid => |x| try st.bind(at, x),
        }
    }
}

/// 全部结果行（文本字段拷进 a）
pub fn all(a: mem.Allocator, conn: *sqlite.Db, r: Rendered, Row: type) ![]Row {
    var lease = try conn.lease(r.sql); // 语句缓存：同样的 SQL 文本不再重新 prepare（参数每次重绑）
    defer lease.done();
    const st = lease.stmt();
    try bind_values(st, r.params);
    var out = List(Row).init(a); // 放在调用的人给的分配器（一般是 arena）里，整个放掉
    while (try st.step()) { // 不用 next：行类型是 ?T（一列可空的结果）时它的 ?Row 是 ??T
        out.push(query.own_row(a, Row, try st.row(Row)));
    }
    return out.to_owned_slice();
}

/// 没有结果的语句（insert / update / delete）
pub fn run(a: mem.Allocator, conn: *sqlite.Db, r: Rendered) !void {
    _ = a;
    var lease = try conn.lease(r.sql);
    defer lease.done();
    const st = lease.stmt();
    try bind_values(st, r.params);
    _ = try st.step();
}

/// 写入（实体的 INSERT / UPDATE / DELETE，query.write）：insert 一次写几行，update / delete 按主键，后两个返回影响的行数
pub fn insert(a: mem.Allocator, conn: *sqlite.Db, E: type, rows: []const E) !void {
    for st in try query.insert_stmts(E, a, sqlite_dialect, rows) { try run(a, conn, st); }
}

/// 写一行，返回新行的主键（SQLite 的 last_insert_rowid；主键不是整数自增的实体用 insert）
pub fn insert_one(a: mem.Allocator, conn: *sqlite.Db, E: type, row: E) !query.PkType(E) {
    try insert(a, conn, E, &.{row});
    return conn.last_insert_rowid() as query.PkType(E);
}

pub fn update(a: mem.Allocator, conn: *sqlite.Db, E: type, row: E) !u64 {
    try run(a, conn, try query.update_stmt(E, a, sqlite_dialect, row));
    return conn.changes() as u64;
}

pub fn delete(a: mem.Allocator, conn: *sqlite.Db, E: type, row: E) !u64 {
    try run(a, conn, try query.delete_stmt(E, a, sqlite_dialect, row));
    return conn.changes() as u64;
}

/// 写一行或几行：主键已经有就改成这一行的值（主键由调用的人给；ON CONFLICT … DO UPDATE）
pub fn upsert(a: mem.Allocator, conn: *sqlite.Db, E: type, rows: []const E) !void {
    for st in try query.upsert_stmts(E, a, sqlite_dialect, rows) { try run(a, conn, st); }
}

/// 真删（不管有没有 @SoftDelete），返回删了几行
pub fn hard_delete(a: mem.Allocator, conn: *sqlite.Db, E: type, row: E) !u64 {
    try run(a, conn, try query.hard_delete_stmt(E, a, sqlite_dialect, row));
    return conn.changes() as u64;
}

/// 按条件批量删除：条件取一个查询的 where（选什么无所谓），返回删了几行
pub fn delete_where(a: mem.Allocator, conn: *sqlite.Db, q: $Q) !u64 {
    const sel = try q.plan(a);
    try run(a, conn, try query.delete_where_stmt(a, sqlite_dialect, sel));
    return conn.changes() as u64;
}

/// 按条件批量更新：sets 是要改的字段（`.{ .price = … }`），条件取一个查询的 where；返回改了几行
pub fn update_where(a: mem.Allocator, conn: *sqlite.Db, E: type, sets: $S, q: $Q) !u64 {
    const sel = try q.plan(a);
    try run(a, conn, try query.update_where_stmt(E, a, sqlite_dialect, sets, sel));
    return conn.changes() as u64;
}

/// 嵌套投影要的（query.fetch_nested）：方言，和“每行解码成 Row 再读后面的键列”
pub const Ops = struct {
    pub const dialect = sqlite_dialect;

    pub fn rows(a: mem.Allocator, d: *sqlite.Db, r: Rendered, Row: type, Key: type) ![]db.Keyed(Row, Key) {
        var lease = try d.lease(r.sql);
        defer lease.done();
        const st = lease.stmt();
        try bind_values(st, r.params);
        var out = List(db.Keyed(Row, Key)).init(a);
        while (try st.step()) {
            const kr = try db.decode_keyed(Row, Key, st);
            out.push(.{ .row = query.own_row(a, Row, kr.row), .key = query.own_key(a, Key, kr.key) });
        }
        return out.to_owned_slice();
    }
};

/// 跑一个 LINQ 写出来的查询（query.Query(R, K)）：plan → 渲染成 SQLite 的 SQL → 跑 → 解码成 R（有嵌套投影的再发子查询拼回）
pub fn fetch(a: mem.Allocator, conn: *sqlite.Db, q: $Q) ![]Q.Row {
    if (Q.has_nested) return query.fetch_nested(Ops, a, conn, q);
    const sel = try q.plan(a);
    return all(a, conn, try query.select(a, sqlite_dialect, sel), Q.Row);
}

/// 聚合查询（collect count / sum / min / max / avg）的值：结果就一行一列
pub fn scalar(a: mem.Allocator, conn: *sqlite.Db, q: $Q) !Q.Row {
    const rows = try fetch(a, conn, q);
    return rows[0];
}

/// collect first 的值：第一行，没有行是 null
pub fn fetch_one(a: mem.Allocator, conn: *sqlite.Db, q: $Q) !?Q.Row {
    const rows = try fetch(a, conn, q);
    return if (rows.len > 0) rows[0] else null;
}
