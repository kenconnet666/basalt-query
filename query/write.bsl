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
import .render.{Rendered, insert, update, delete, quote_ident};
import .plan.{Select};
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

/// UPSERT：INSERT 加冲突子句——主键已经有这一行就改成这一行的值（除主键和 `@Auto` 的字段）。和 insert 不同，主键由调用的人给
/// （`@Auto` 的主键也写进去）；没有别的可改的列时冲突就什么也不做
pub fn upsert_stmts(E: type, a: mem.Allocator, d: Dialect, rows: []const E) ![]Rendered {
    const meta = MetaOf(E).get();
    if (meta.pk.len == 0) return error.no_primary_key;
    var columns = List([]const u8).init(a);
    var updates = List([]const u8).init(a); // 冲突时要改的列
    var k: usize = 0;
    for f in #fields(E) {
        var is_pk = false;
        for name in meta.pk { if (name == f.name) is_pk = true; }
        if (is_pk or #attr(f, Auto) == null) columns.push(meta.fields[k].column);
        if (!is_pk and #attr(f, Auto) == null) updates.push(meta.fields[k].column);
        k += 1;
    }
    var out = List([]const Expr).init(a);
    for row in rows {
        var vals = List(Expr).init(a);
        for f in #fields(E) {
            var is_pk = false;
            for name in meta.pk { if (name == f.name) is_pk = true; }
            if (is_pk or #attr(f, Auto) == null) vals.push(.{ .value = value_of(#field(row, f.name)) });
        }
        out.push(vals.to_owned_slice());
    }
    const stmts = try insert(a, d, .{ .table = meta.table, .columns = columns.to_owned_slice(), .rows = out.to_owned_slice() });
    const update_cols = updates.to_owned_slice();
    var tail = List(u8).init(a);
    switch (d.conflict) {
        .on_conflict => {
            tail.append_slice(" ON CONFLICT (");
            for name, i in meta.pk, [0..) {
                if (i != 0) tail.append_slice(", ");
                tail.append_slice(quote_ident(a, d, (meta.field(name) ?? return error.no_primary_key).column));
            }
            if (update_cols.len == 0) {
                tail.append_slice(") DO NOTHING");
            } else {
                tail.append_slice(") DO UPDATE SET ");
                for c, i in update_cols, [0..) {
                    if (i != 0) tail.append_slice(", ");
                    const q = quote_ident(a, d, c);
                    tail.append_slice(q);
                    tail.append_slice(" = excluded.");
                    tail.append_slice(q);
                }
            }
        },
        .on_duplicate_key => {
            tail.append_slice(" AS new ON DUPLICATE KEY UPDATE ");
            if (update_cols.len == 0) {
                const q = quote_ident(a, d, (meta.field(meta.pk[0]) ?? return error.no_primary_key).column);
                tail.append_slice(q);
                tail.append_slice(" = ");
                tail.append_slice(q); // 没有别的可改：主键 = 主键，等于什么也不做
            } else {
                for c, i in update_cols, [0..) {
                    if (i != 0) tail.append_slice(", ");
                    const q = quote_ident(a, d, c);
                    tail.append_slice(q);
                    tail.append_slice(" = new.");
                    tail.append_slice(q);
                }
            }
        },
    }
    const suffix = tail.to_owned_slice();
    const res = mem.alloc(a, Rendered, stmts.len);
    for st, i in stmts, [0..) {
        var sql = List(u8).init(a);
        sql.append_slice(st.sql);
        sql.append_slice(suffix);
        res[i] = .{ .sql = sql.to_owned_slice(), .params = st.params };
    }
    return res;
}

/// 按条件批量删除：条件取一个查询（from … where … select …）的 where（选什么无所谓，只用 where）；查询里有 join 就不行
/// （error.delete_needs_a_single_table）。sel 是 Query.plan 给的
pub fn delete_where_stmt(a: mem.Allocator, d: Dialect, sel: Select) !Rendered {
    if (sel.joins.len != 0 or sel.group.len != 0) return error.delete_needs_a_single_table;
    return delete(a, d, .{ .table = sel.from, .where = sel.where, .bound = sel.bound });
}

/// 按条件批量 UPDATE：sets 是要改的字段（匿名结构体，字段名要是实体的字段：`.{ .price = Money{ .cents = 0 }, .note = null }`），
/// 条件取一个查询的 where（选什么无所谓）；查询里有 join 就不行（error.update_needs_a_single_table）
pub fn update_where_stmt(E: type, a: mem.Allocator, d: Dialect, sets: $S, sel: Select) !Rendered {
    comptime {
        for f in #fields(S) {
            if (!#has_field(E, f.name)) #compile_error("update_where: the entity has no such field");
        }
        if (#fields(S).len == 0) #compile_error("update_where: nothing to set");
    }
    if (sel.joins.len != 0 or sel.group.len != 0) return error.update_needs_a_single_table;
    const meta = MetaOf(E).get();
    var assigns = List(Assign).init(a);
    for f in #fields(S) {
        const m = meta.field(f.name) ?? return error.no_such_field;
        assigns.push(.{ .column = m.column, .value = .{ .value = value_of(#field(sets, f.name)) } });
    }
    return update(a, d, .{ .table = sel.from, .sets = assigns.to_owned_slice(), .where = sel.where, .bound = sel.bound });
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
