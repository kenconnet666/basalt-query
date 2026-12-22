//*
实体和 MySQL 表结构的只读对照：读 information_schema.columns（当前库），交给 query.compare_columns。
    const issues = try mysql.verify(a, &conn, User);
*//

import std.core.mem;
import std.core.collections.{List};
import mysql;
import query;
import sql;
import query.{MetaOf, DbColumn, Issue};

pub fn verify(a: mem.Allocator, conn: *mysql.Conn, E: type) ![]const Issue {
    const m = MetaOf(E).get();
    const Row = struct { column_name: []const u8, is_nullable: []const u8 };
    const rows = try sql.all(
        a,
        conn,
        "select column_name, is_nullable from information_schema.columns where table_schema = database() and table_name = ? order by ordinal_position",
        &.{.{ .text = m.table }},
        Row
    );
    var cols = List(DbColumn).init(a);
    for r in rows {
        cols.push(.{ .name = r.column_name, .nullable = r.is_nullable == "YES" });
    }
    return query.compare_columns(a, m, cols.to_owned_slice());
}
