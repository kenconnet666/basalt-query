//*
经 basalt-sqlite 跑渲染好的查询：绑参数（Value 按类型绑）、按位置解码成 Row（std.db.decode）、文本拷进分配器（SQLite 给的切片只到下一次 step 前有效）。
    const rows = try all(a, &db, rendered, Row);
*//

import std.core.collections.{List};
import std.core.mem;
import std.core.c;
import sqlite;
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
        }
    }
}

/// 全部结果行（文本字段拷进 a）
pub fn all(a: mem.Allocator, db: *sqlite.Db, r: Rendered, Row: type) ![]Row {
    const sql = c.dupe_z(a, r.sql);
    var st = try db.prepare(sql);
    defer st.finalize();
    try bind_values(&st, r.params);
    var out = List(Row).init(a); // 放在调用的人给的分配器（一般是 arena）里，整个放掉
    _ = &out;
    while (try st.next(Row)) |row| {
        out.push(own(a, Row, row));
    }
    return out.items;
}

/// 没有结果的语句（insert / update / delete）
pub fn run(a: mem.Allocator, db: *sqlite.Db, r: Rendered) !void {
    const sql = c.dupe_z(a, r.sql);
    var st = try db.prepare(sql);
    defer st.finalize();
    try bind_values(&st, r.params);
    _ = try st.step();
}

// 把行里指着 SQLite 缓冲的文本拷进 a
fn own(a: mem.Allocator, Row: type, row: Row) Row {
    var out = row;
    for f in #fields(Row) {
        if (f.type == []const u8) {
            #field(out, f.name) = mem.dupe(a, u8, #field(row, f.name));
        } else if (f.type == ?[]const u8) {
            if (#field(row, f.name)) |s| #field(out, f.name) = mem.dupe(a, u8, s);
        }
    }
    return out;
}

/// 跑一个 LINQ 写出来的查询（query.Query(R)）：plan → 渲染成 SQLite 的 SQL → 跑 → 解码成 R
pub fn fetch(a: mem.Allocator, db: *sqlite.Db, q: $Q) ![]Q.Row {
    const sel = try q.plan(a);
    return all(a, db, try query.select(a, sqlite_dialect, sel), Q.Row);
}
