//*
按实体建表、删表（code-first，对照 easy-query-ts 的 createTables / dropTables）：编译期按实体的字段定每一列的类型（ColType），
各方言的 Dialect.type_name 给自己的类型名；可空的字段（?T）可以是 NULL，别的 NOT NULL；`@Pk @Auto` 是各家的自增主键，
多列主键写 PRIMARY KEY (…)；`@Column(.{ .length = n })` 是 VARCHAR(n)、`.unique = true` 加 UNIQUE。JSON 列（.store = .json）是各家的 JSON 类型。

    try create_table(a, &conn, Gadget);   // CREATE TABLE "t_gadget" ("id" … PRIMARY KEY, "name" VARCHAR(40) NOT NULL UNIQUE, …)
    try drop_table(a, &conn, Gadget);     // DROP TABLE IF EXISTS "t_gadget"

值对象（@Embed）的字段展开成各列。库里的默认值（`col.….db_default("CURRENT_TIMESTAMP")`）是 DEFAULT (…)；
注释（列的 `.comment("…")`、表的 `query.table(…).comment("…")`）：MySQL 写在列上和表后，PostgreSQL 另外几条 COMMENT ON，SQLite 没有。
还没做：同步（比对库里的表再改）、外键。
*//

import std.core.mem;
import std.core.fmt;
import std.core.time.{Date, DateTime};
import std.core.bytes.{Uuid};
import std.core.collections.{List};
import sql.{is_decimal};
import .meta.{MetaOf, Meta, EmbedOf, is_embed, FieldType};
import .dialect.{Dialect, ColType};
import .render.{Rendered, quote_ident};
import .model.attrs.{Table, Pk, Auto, Column, Encrypted, Embed, Generated, Index, DbDefault, Comment};

/// CREATE TABLE（按实体的字段，次序同字段）
pub fn create_table_stmt(E: type, a: mem.Allocator, d: Dialect) Rendered {
    const meta = MetaOf(E).get();
    var out = List(u8).init(a);
    out.append_slice("CREATE TABLE ");
    out.append_slice(quote_ident(a, d, meta.table));
    out.append_slice(" (");
    var pks = List([]const u8).init(a);
    defer pks.deinit();
    var inline_pk = false; // 单列的自增主键：主键写在列上
    var first = true;
    for f in #fields(E) {
        if (#attr(f, Embed) != null) { // 值对象：它的每个字段一列（值对象可空时每列都可空）
            embed_columns(&out, a, d, meta, E, f.name, &first);
            continue;
        }
        if (meta.field(f.name)) |fm| {
            if (!first) out.append_slice(", ");
            first = false;
            out.append_slice(quote_ident(a, d, fm.column));
            out.push(' ');
            const is_pk = #attr(f, Pk) != null or (meta.pk.len == 1 and meta.pk[0] == f.name);
            const col_attr: Column = if (#attr(f, Column)) |c| c else .{};
            if (#attr(f, Generated)) |g| { // 生成列：类型 + GENERATED ALWAYS AS (…) STORED（三家都认 STORED）
                const ct = comptime col_type(f.type, if (#attr(f, Column)) |c| c else Column{}, false);
                out.append_slice(d.type_name(ct));
                out.append_slice(" GENERATED ALWAYS AS (");
                out.append_slice(g.sql);
                out.append_slice(") STORED");
            } else if (is_pk and #attr(f, Auto) != null and meta.pk.len == 1) {
                out.append_slice(d.auto_pk);
                inline_pk = true;
            } else {
                type_of_column(&out, a, d, comptime col_type(f.type, if (#attr(f, Column)) |c| c else Column{}, #attr(f, Encrypted) != null), col_attr, is_pk);
                if (#type_kind(f.type) != .optional) out.append_slice(" NOT NULL");
                if (col_attr.unique) out.append_slice(" UNIQUE");
                if (#attr(f, DbDefault)) |dd| {
                    out.append_slice(" DEFAULT (");
                    out.append_slice(dd.sql);
                    out.push(')');
                }
                if (is_pk) pks.push(fm.column);
            }
            if (#attr(f, Comment)) |cm| {
                if (d.comments == .on_column) {
                    out.append_slice(" COMMENT ");
                    out.append_slice(sql_text(a, cm.text));
                }
            }
        }
    }
    if (!inline_pk and pks.items.len != 0) {
        out.append_slice(", PRIMARY KEY (");
        for c, i in pks.items, [0..) {
            if (i != 0) out.append_slice(", ");
            out.append_slice(quote_ident(a, d, c));
        }
        out.push(')');
    }
    out.push(')');
    if (#attr(E, Table)) |t| {
        if (t.comment.len != 0 and d.comments == .on_column) {
            out.append_slice(" COMMENT = ");
            out.append_slice(sql_text(a, t.comment));
        }
    }
    return .{ .sql = out.to_owned_slice(), .params = &.{} };
}

// 注释的文字写成 SQL 的字符串字面量：单引号写两个（MySQL 默认的 sql_mode 里反斜杠也转义，也写两个）
fn sql_text(a: mem.Allocator, s: []const u8) []const u8 {
    var out = List(u8).init(a);
    out.push('\'');
    for c in s {
        if (c == '\'' or c == '\\') out.push(c);
        out.push(c);
    }
    out.push('\'');
    return out.to_owned_slice();
}

// PostgreSQL 的注释：COMMENT ON TABLE / COLUMN …（建表以后）
fn comment_stmts(E: type, out: *List(Rendered), a: mem.Allocator, d: Dialect) void {
    if (d.comments != .statement) return;
    const meta = MetaOf(E).get();
    const tq = quote_ident(a, d, meta.table);
    if (#attr(E, Table)) |t| {
        if (t.comment.len != 0) out.push(.{ .sql = fmt.alloc_print(a, $"COMMENT ON TABLE {tq} IS {sql_text(a, t.comment)}"), .params = &.{} });
    }
    for f in #fields(E) {
        if (#attr(f, Comment)) |cm| {
            if (meta.field(f.name)) |fm| out.push(.{ .sql = fmt.alloc_print(a, $"COMMENT ON COLUMN {tq}.{quote_ident(a, d, fm.column)} IS {sql_text(a, cm.text)}"), .params = &.{} });
        }
    }
}

/// 建表和它的索引（构建链的 query.table(…).indexes(…)，或者实体上的 `pub const indexes`）：一条 CREATE TABLE、每个索引一条 CREATE INDEX
pub fn create_table_stmts(E: type, a: mem.Allocator, d: Dialect) ![]const Rendered {
    var out = List(Rendered).init(a);
    out.push(create_table_stmt(E, a, d));
    comment_stmts(E, &out, a, d);
    const meta = MetaOf(E).get();
    if (#attr(E, Table)) |t| {
        for ix in t.indexes {
            out.push(try create_index_stmt(a, d, meta, ix));
        }
    }
    if (#has_decl(E, "indexes")) {
        for ix in E.indexes {
            out.push(try create_index_stmt(a, d, meta, ix));
        }
    }
    return out.to_owned_slice();
}

/// CREATE [UNIQUE] INDEX 名字 ON 表 (列… | ((表达式))…) [WHERE 条件]
pub fn create_index_stmt(a: mem.Allocator, d: Dialect, meta: *const Meta, ix: Index) !Rendered {
    if (ix.where != null and !d.partial_index) return error.partial_index_unsupported;
    if ((ix.columns.len == 0) == (ix.expressions.len == 0)) return error.index_needs_columns_or_expressions;
    var out = List(u8).init(a);
    out.append_slice(if (ix.unique) "CREATE UNIQUE INDEX " else "CREATE INDEX ");
    out.append_slice(quote_ident(a, d, ix.name));
    out.append_slice(" ON ");
    out.append_slice(quote_ident(a, d, meta.table));
    out.append_slice(" (");
    for c, i in ix.columns, [0..) {
        if (i != 0) out.append_slice(", ");
        const fm = meta.field(c) ?? return error.no_such_field;
        out.append_slice(quote_ident(a, d, fm.column));
    }
    for e, i in ix.expressions, [0..) {
        if (i != 0) out.append_slice(", ");
        out.append_slice("((");
        out.append_slice(e);
        out.append_slice("))");
    }
    out.push(')');
    if (ix.where) |w| {
        out.append_slice(" WHERE ");
        out.append_slice(w);
    }
    return .{ .sql = out.to_owned_slice(), .params = &.{} };
}

// 实体 E 的值对象字段 name 的各列
fn embed_columns(out: *List(u8), a: mem.Allocator, d: Dialect, meta: *const Meta, E: type, comptime name: []const u8, first: *bool) void {
    if (comptime is_embed(E, name)) {
        for sf in #fields(EmbedOf(FieldType(E, name))) {
            const fm = meta.field(name ++ "." ++ sf.name).!;
            if (!first.*) out.append_slice(", ");
            first.* = false;
            out.append_slice(quote_ident(a, d, fm.column));
            out.push(' ');
            const c: Column = if (#attr(sf, Column)) |x| x else .{};
            type_of_column(out, a, d, comptime col_type(sf.type, if (#attr(sf, Column)) |x| x else Column{}, false), c, false);
            if (!fm.nullable) out.append_slice(" NOT NULL");
            if (c.unique) out.append_slice(" UNIQUE");
        }
    }
}

// 一列的类型名：文本列写了 length 是 VARCHAR(n)，当键 / 唯一的文本用方言的 text_key（MySQL 的 TEXT 不能当键），别的照方言的类型名
fn type_of_column(out: *List(u8), a: mem.Allocator, d: Dialect, ct: ColType, c: Column, is_key: bool) void {
    if (ct == .text and c.length != 0) {
        out.append_slice(fmt.alloc_print(a, $"VARCHAR({c.length})"));
    } else if (ct == .text and (is_key or c.unique)) {
        out.append_slice(d.text_key);
    } else {
        out.append_slice(d.type_name(ct));
    }
}

/// DROP TABLE IF EXISTS
pub fn drop_table_stmt(E: type, a: mem.Allocator, d: Dialect) Rendered {
    return .{ .sql = fmt.alloc_print(a, $"DROP TABLE IF EXISTS {quote_ident(a, d, MetaOf(E).get().table)}"), .params = &.{} };
}

// 字段的类型 → 列的类型（编译期）
fn col_type(T: type, c: Column, encrypted: bool) ColType {
    if (#type_kind(T) == .optional) return col_type(#elem(T), c, encrypted);
    if (encrypted) return .text; // 加密的列存密文
    switch (c.store) {
        .json => return .json,
        .text => return .text,
        .int => return .bigint,
        .bytes => return .bytes,
        .default => {},
    }
    if (T == bool) return .bool_;
    if (T == Date) return .date;
    if (T == DateTime) return .datetime;
    if (T == Uuid) return .uuid;
    if (comptime is_decimal(T)) return .decimal;
    if (#type_kind(T) == .int) {
        const b = #bits(T);
        const s = #is_signed(T);
        if (b <= 31 or (b == 32 and s)) return .int;
        if (b <= 63 or (b == 64 and s)) return .bigint;
        if (b <= 64) return .uint64;
        if (b <= 128) return .int128;
        if (b <= 256) return .int256;
        #compile_error("query: an integer wider than 256 bits doesn't map to a column (give the type a DbType hook)");
    }
    if (#type_kind(T) == .float) return if (#bits(T) > 64) .wide_float else .float;
    if (#type_kind(T) == .enum_) return .text; // 成员名
    if (T == []const u8 or T == []u8) return .text;
    if (#has_decl(T, "DbType")) return col_type(T.DbType, c, false);
    if (#type_kind(T) == .struct_ or #type_kind(T) == .slice) return .json; // 结构体、别的切片：JSON 列
    return .text;
}
