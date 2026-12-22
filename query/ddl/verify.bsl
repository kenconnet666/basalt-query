//*
实体和数据库表结构的只读对照（docs/design.md 第 6 节末尾）：不改表（不做 code-first），只报对不上的地方，放在测试里用：
实体里有、表里没有的表 / 列，可空和 NOT NULL 对不上。表里多出来的列不管（实体可以只映射一部分）。
这里是纯逻辑（拿到表的列清单就比）；读列清单在各数据库的适配包里（`sqlite.verify` 读 PRAGMA table_info 等）。
*//

import std.core.mem;
import std.core.collections.{List};
import ..model.meta.{Meta};

/// 数据库里一张表的一列
pub const DbColumn = struct { name: []const u8, nullable: bool };

pub const Problem = enum { missing_table, missing_column, nullable_mismatch };

pub const Issue = struct {
    table: []const u8,
    field: []const u8, // missing_table 时是空的
    what: Problem,
};

/// cols 是库里这张表的列（空表示表不存在）
pub fn compare_columns(a: mem.Allocator, m: *const Meta, cols: []const DbColumn) []const Issue {
    var out = List(Issue).init(a);
    if (cols.len == 0) {
        out.push(.{ .table = m.table, .field = "", .what = .missing_table });
        return out.to_owned_slice();
    }
    for f in m.fields {
        var found: ?DbColumn = null;
        for c in cols {
            if (c.name == f.column) found = c;
        }
        const c = found ?? {
            out.push(.{ .table = m.table, .field = f.name, .what = .missing_column });
            continue;
        };
        var is_pk = false;
        for k in m.pk {
            if (k == f.name) is_pk = true;
        }
        // 主键列在有的库里不报 NOT NULL（SQLite 的 integer primary key），不比可空
        if (!is_pk and c.nullable != f.nullable)
            out.push(.{ .table = m.table, .field = f.name, .what = .nullable_mismatch });
    }
    return out.to_owned_slice();
}
