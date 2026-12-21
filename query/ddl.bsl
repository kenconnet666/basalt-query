//*
按实体建表、删表（code-first，对照 easy-query-ts 的 createTables / dropTables）：编译期按实体的字段定每一列的类型（ColType），
各方言的 Dialect.type_name 给自己的类型名；可空的字段（?T）可以是 NULL，别的 NOT NULL；`@Pk @Auto` 是各家的自增主键，
多列主键写 PRIMARY KEY (…)；`@Column(.{ .length = n })` 是 VARCHAR(n)、`.unique = true` 加 UNIQUE。JSON 列（.store = .json）是各家的 JSON 类型。

    try create_table(a, &conn, Gadget);   // CREATE TABLE "t_gadget" ("id" … PRIMARY KEY, "name" VARCHAR(40) NOT NULL UNIQUE, …)
    try drop_table(a, &conn, Gadget);     // DROP TABLE IF EXISTS "t_gadget"

还没做：同步（比对库里的表再改）、索引、外键、注释、生成列；嵌入（@Embed）的字段。
*//

import std.core.mem;
import std.core.fmt;
import std.core.time.{Date, DateTime};
import std.core.bytes.{Uuid};
import std.core.collections.{List};
import sql.{is_decimal};
import .meta.{MetaOf};
import .dialect.{Dialect, ColType};
import .render.{Rendered, quote_ident};
import .attrs.{Pk, Auto, Column, Encrypted, Embed};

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
        comptime {
            if (#attr(f, Embed) != null) #compile_error("create_table: embedded fields (@Embed) aren't supported yet");
        }
        if (meta.field(f.name)) |fm| {
            if (!first) out.append_slice(", ");
            first = false;
            out.append_slice(quote_ident(a, d, fm.column));
            out.push(' ');
            const is_pk = #attr(f, Pk) != null or (meta.pk.len == 1 and meta.pk[0] == f.name);
            const col_attr: Column = if (#attr(f, Column)) |c| c else .{};
            if (is_pk and #attr(f, Auto) != null and meta.pk.len == 1) {
                out.append_slice(d.auto_pk);
                inline_pk = true;
            } else {
                const ct = comptime col_type(f.type, if (#attr(f, Column)) |c| c else Column{}, #attr(f, Encrypted) != null);
                if (ct == .text and col_attr.length != 0) {
                    out.append_slice(fmt.alloc_print(a, $"VARCHAR({col_attr.length})"));
                } else if (ct == .text and (is_pk or col_attr.unique)) {
                    out.append_slice(d.text_key); // 当键的文本：MySQL 的 TEXT 不能当键，要 VARCHAR
                } else {
                    out.append_slice(d.type_name(ct));
                }
                if (#type_kind(f.type) != .optional) out.append_slice(" NOT NULL");
                if (col_attr.unique) out.append_slice(" UNIQUE");
                if (is_pk) pks.push(fm.column);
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
    return .{ .sql = out.to_owned_slice(), .params = &.{} };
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
    if (#type_kind(T) == .int) return if (#bits(T) <= 32 and #is_signed(T)) .int else .bigint;
    if (#type_kind(T) == .float) return .float;
    if (#type_kind(T) == .enum_) return .text; // 成员名
    if (T == []const u8 or T == []u8) return .text;
    if (#has_decl(T, "DbType")) return col_type(T.DbType, c, false);
    if (#type_kind(T) == .struct_ or #type_kind(T) == .slice) return .json; // 结构体、别的切片：JSON 列
    return .text;
}
