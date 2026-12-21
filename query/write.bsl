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
import .attrs.{Auto, Default, OnUpdate, InsertOnly, Version, SoftDelete};
import .dialect.{Dialect};
import .meta.{MetaOf};
import .plan.{Expr, Assign, Value, col, bin, ScopeValue};
import .render.{Rendered, insert, update, delete, quote_ident};
import .plan.{Select};
import sql.{value_of};

fn with_default(T: type, v: T, by: *const fn () i64) T {
    if (#type_kind(T) == .int) return if (v == 0) (by() as T) else v; // 按字段类型判断的条件会被剪掉：别的类型的字段不查这一句
    return v;
}

// 版本列的下一个值（整数的旧值 + 1）
fn bumped(T: type, v: T) Value {
    if (#type_kind(T) == .int) return value_of(v + 1);
    return value_of(v);
}

/// INSERT：每行一个值列表；`@Auto` 的字段不写。一条语句放不下（参数个数超过方言的上限）时拆成几条
pub fn insert_stmts(E: type, a: mem.Allocator, d: Dialect, rows: []const E, scope: []const ScopeValue = &.{}) ![]Rendered {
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
            if (#attr(f, Auto) == null) {
                var v = #field(row, f.name);
                if (#attr(f, Default)) |dflt| v = with_default(f.type, v, dflt.by); // @Default(.{ .by = 函数 })：值是 0（没给）就调函数
                if (meta.scope >= 0 and f.name == meta.fields[meta.scope as usize].name) {
                    vals.push(.{ .scope = meta.scope_key }); // @Scope 的列：用会话作用域的值（行里写的不算）
                } else {
                    vals.push(.{ .value = value_of(v) });
                }
            }
        }
        out.push(vals.to_owned_slice());
    }
    return insert(a, d, .{ .table = meta.table, .columns = columns.to_owned_slice(), .rows = out.to_owned_slice(), .scope });
}

/// UPSERT：INSERT 加冲突子句——主键已经有这一行就改成这一行的值（除主键和 `@Auto` 的字段）。和 insert 不同，主键由调用的人给
/// （`@Auto` 的主键也写进去）；没有别的可改的列时冲突就什么也不做
pub fn upsert_stmts(E: type, a: mem.Allocator, d: Dialect, rows: []const E) ![]Rendered {
    const meta = MetaOf(E).get();
    if (meta.pk.len == 0) return error.no_primary_key;
    // @Scope 的实体：主键冲突时会改到别的作用域里同主键的行，各方言的冲突子句又没法都带条件——不支持
    if (meta.scope >= 0) return error.scope_upsert_unsupported;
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
    return delete(a, d, .{ .table = sel.from, .where = sel.where, .bound = sel.bound, .scope = sel.scope });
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
    return update(a, d, .{ .table = sel.from, .sets = assigns.to_owned_slice(), .where = sel.where, .bound = sel.bound, .scope = sel.scope });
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

// 主键条件，有 @Version 的实体再加一个“版本还是读出来时那个”：update / delete 没更新到行（返回 0）就是别人先改过了；
// @Scope 的实体再加“作用域那一列 = 会话作用域的值”（别的租户的同主键行碰不到）
fn row_where(E: type, a: mem.Allocator, row: E) !Expr {
    var w = try pk_where(E, a, row);
    const meta = MetaOf(E).get();
    if (meta.scope >= 0) w = bin(a, .and_, w, bin(a, .eq, col(meta.fields[meta.scope as usize].column), .{ .scope = meta.scope_key }));
    if (meta.version >= 0) {
        const vcol = meta.fields[meta.version as usize].column;
        for f in #fields(E) {
            if (#attr(f, Version) != null) w = bin(a, .and_, w, bin(a, .eq, col(vcol), .{ .value = value_of(#field(row, f.name)) }));
        }
    }
    return w;
}

/// UPDATE：除主键、`@Auto`、`@InsertOnly` 的字段都写成这一行的值；`@OnUpdate(.{ .by = f })` 的字段写 f() 的值，`@Version` 的字段写旧值 + 1；
/// 按主键定位（有 `@Version` 的再带上旧的版本：返回的影响行数是 0 就是别人先改过了）
pub fn update_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, scope: []const ScopeValue = &.{}) !Rendered {
    const meta = MetaOf(E).get();
    var sets = List(Assign).init(a);
    var k: usize = 0;
    for f in #fields(E) {
        var is_pk = false;
        for name in meta.pk { if (name == f.name) is_pk = true; }
        const is_scope = meta.scope >= 0 and k == meta.scope as usize; // 作用域那一列不改（行不会挪到别的租户）
        if (!is_pk and !is_scope and #attr(f, Auto) == null and #attr(f, InsertOnly) == null) {
            const v = #field(row, f.name);
            if (#attr(f, Version) != null) {
                sets.push(.{ .column = meta.fields[k].column, .value = .{ .value = bumped(f.type, v) } });
            } else if (#attr(f, OnUpdate)) |ou| {
                sets.push(.{ .column = meta.fields[k].column, .value = .{ .value = .{ .int = ou.by() } } });
            } else {
                sets.push(.{ .column = meta.fields[k].column, .value = .{ .value = value_of(v) } });
            }
        }
        k += 1;
    }
    if (sets.items.len == 0) return error.nothing_to_update;
    return update(a, d, .{ .table = .{ .name = meta.table }, .sets = sets.to_owned_slice(), .where = try row_where(E, a, row), .scope });
}

/// DELETE：按这一行的主键（有 `@Version` 的再带上旧的版本）。实体有 `@SoftDelete` 的字段时不真删：改成 UPDATE 把那一列写成“已删除”
/// （bool 写 true，整数写 1）；要真删用 hard_delete_stmt
pub fn delete_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, scope: []const ScopeValue = &.{}) !Rendered {
    const meta = MetaOf(E).get();
    if (meta.soft_delete >= 0) return soft_delete_stmt(E, a, d, row, scope);
    return delete(a, d, .{ .table = .{ .name = meta.table }, .where = try row_where(E, a, row), .scope });
}

/// 真删：不管有没有 `@SoftDelete`
pub fn hard_delete_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, scope: []const ScopeValue = &.{}) !Rendered {
    const meta = MetaOf(E).get();
    return delete(a, d, .{ .table = .{ .name = meta.table }, .where = try row_where(E, a, row), .scope });
}

fn soft_delete_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, scope: []const ScopeValue) !Rendered {
    const meta = MetaOf(E).get();
    var sets = List(Assign).init(a);
    for f in #fields(E) {
        if (#attr(f, SoftDelete) != null) sets.push(.{ .column = meta.fields[meta.soft_delete as usize].column, .value = .{ .value = deleted_value(f.type) } });
        if (#attr(f, Version) != null) sets.push(.{ .column = meta.fields[meta.version as usize].column, .value = .{ .value = bumped(f.type, #field(row, f.name)) } });
    }
    return update(a, d, .{ .table = .{ .name = meta.table }, .sets = sets.to_owned_slice(), .where = try row_where(E, a, row), .scope });
}

// “已删除”的值：bool 是 true，整数是 1
fn deleted_value(T: type) Value {
    if (#type_kind(T) == .bool) return .{ .boolean = true };
    return .{ .int = 1 };
}
