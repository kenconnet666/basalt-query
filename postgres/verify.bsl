//*
实体和 PostgreSQL 表结构的只读对照：读 information_schema.columns（当前 schema），交给 query.compare_columns。
    const issues = try postgres.verify(a, &conn, User);
*//

import std.core.mem;
import std.core.collections.{List};
import postgres;
import query;
import query.{Rendered, Value, MetaOf, DbColumn, Issue};
import .exec.{all};

pub fn verify(a: mem.Allocator, conn: *postgres.Conn, E: type) ![]const Issue {
    const m = MetaOf(E).get();
    const Row = struct { column_name: []const u8, is_nullable: []const u8 };
    const rows = try all(a, conn, Rendered{ .sql = "select column_name, is_nullable from information_schema.columns where table_schema = current_schema() and table_name = $1 order by ordinal_position", .params = &.{.{ .text = m.table }} }, Row);
    var cols = List(DbColumn).init(a);
    for r in rows {
        cols.push(.{ .name = r.column_name, .nullable = r.is_nullable == "YES" });
    }
    return query.compare_columns(a, m, cols.to_owned_slice());
}
