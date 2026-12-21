//*
实体的写入语句（insert / update / delete）：按实体的元数据（meta.bsl）和值生成 Plan 再渲染成 SQL；字段的值走 `value_of`
（所以类型钩子 DbType / to_db、Date、Uuid 照常）。执行在各数据库的适配包里（`query.sqlite` 等的 `insert` / `insert_one` / `update` / `delete`）。

    const stmts = try write.insert_stmts(User, a, dialect, &.{ada, bob});   // INSERT INTO "users" ("name", "age") VALUES (?, ?), (?, ?)
    const one = try write.update_stmt(User, a, dialect, ada);               // UPDATE "users" SET "name" = ?, "age" = ? WHERE "id" = ?
    const del = try write.delete_stmt(User, a, dialect, ada);               // DELETE FROM "users" WHERE "id" = ?

约定：`@Auto` 的字段（数据库自己生成：自增主键、默认的时间戳）insert 时不写；update 不改主键和 `@Auto` 的字段，按主键定位那一行
（没有主键是 error.no_primary_key）。
*//

import std.core.mem;
import std.core.collections.{List};
import .attrs.{Pk, Auto};
import .dialect.{Dialect};
import .meta.{MetaOf};
import .plan.{Expr, Insert, Update, Delete, Assign, BinOp, col, bin};
import .render.{Rendered, insert, update, delete};
import .source.{value_of};

/// INSERT：每行一个值列表；`@Auto` 的字段不写。一条语句放不下（参数个数超过方言的上限）时拆成几条
pub fn insert_stmts(E: type, a: mem.Allocator, d: Dialect, rows: []const E) ![]Rendered {
    const meta = MetaOf(E).get();
    var columns = List([]const u8).init(a);
    var k: usize = 0;
    for f in #fields(E) {
        if (#attr(f, Auto) == null) columns.push(meta.fields[k].column);
        k += 1;
    }
    var out = List([]const Expr).init(a);
    for row in rows {
        var vals = List(Expr).init(a);
        for f in #fields(E) {
            if (#attr(f, Auto) == null) vals.push(.{ .value = value_of(#field(row, f.name)) });
        }
        out.push(vals.to_owned_slice());
    }
    return insert(a, d, .{ .table = meta.table, .columns = columns.to_owned_slice(), .rows = out.to_owned_slice() });
}

// WHERE 主键列 = 这一行的主键值（多列主键用 AND 连起来）
fn pk_where(E: type, a: mem.Allocator, row: E) !Expr {
    const meta = MetaOf(E).get();
    if (meta.pk.len == 0) return error.no_primary_key;
    var where: ?Expr = null;
    for name in meta.pk {
        const m = meta.field(name) ?? return error.no_primary_key;
        var v: Expr = .{ .value = .null_ };
        for f in #fields(E) {
            if (f.name == name) v = .{ .value = value_of(#field(row, f.name)) };
        }
        const eq = bin(a, .eq, col(m.column), v);
        where = if (where) |w| bin(a, .and_, w, eq) else eq;
    }
    return where.!;
}

/// UPDATE：除主键和 `@Auto` 的字段都写成这一行的值，按主键定位
pub fn update_stmt(E: type, a: mem.Allocator, d: Dialect, row: E) !Rendered {
    const meta = MetaOf(E).get();
    var sets = List(Assign).init(a);
    var k: usize = 0;
    for f in #fields(E) {
        var is_pk = false;
        for name in meta.pk { if (name == f.name) is_pk = true; }
        if (!is_pk and #attr(f, Auto) == null) sets.push(.{ .column = meta.fields[k].column, .value = .{ .value = value_of(#field(row, f.name)) } });
        k += 1;
    }
    if (sets.items.len == 0) return error.nothing_to_update;
    return update(a, d, .{ .table = .{ .name = meta.table }, .sets = sets.to_owned_slice(), .where = try pk_where(E, a, row) });
}

/// DELETE：按这一行的主键
pub fn delete_stmt(E: type, a: mem.Allocator, d: Dialect, row: E) !Rendered {
    const meta = MetaOf(E).get();
    return delete(a, d, .{ .table = .{ .name = meta.table }, .where = try pk_where(E, a, row) });
}
