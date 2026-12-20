//*
实体和 SQLite 表结构的只读对照：读 PRAGMA table_info，交给 query.compare_columns（对不上的列成清单，放测试里断言为空）。
    const issues = try sqlite.verify(a, &db, User);
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import sqlite;
import query;
import query.{Rendered, MetaOf, DbColumn, Issue};
import .exec.{all};

pub fn verify(a: mem.Allocator, db: *sqlite.Db, E: type) ![]const Issue {
    const m = MetaOf(E).get();
    const Row = struct { cid: i64, name: []const u8, type_: []const u8, notnull: i64, dflt: ?[]const u8, pk: i64 };
    const rows = try all(a, db, Rendered{ .sql = fmt.alloc_print(a, $"pragma table_info(\"{m.table}\")"), .params = &.{} }, Row);
    var cols = List(DbColumn).init(a);
    for r in rows {
        cols.push(.{ .name = r.name, .nullable = r.notnull == 0 });
    }
    return query.compare_columns(a, m, cols.to_owned_slice());
}
