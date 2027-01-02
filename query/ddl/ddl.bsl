//*
按实体建表、删表（code-first，对照 easy-query-ts 的 createTables / dropTables）：编译期按实体的字段定每一列的类型（ColType），
各方言的 Dialect.type_name 给自己的类型名；可空的字段（?T）可以是 NULL，别的 NOT NULL；`@Pk @Auto` 是各家的自增主键，
多列主键写 PRIMARY KEY (…)；`@Column(.{ .length = n })` 是 VARCHAR(n)、`.unique = true` 加 UNIQUE。JSON 列（.store = .json）是各家的 JSON 类型。

    try create_table(a, &conn, Gadget);   // CREATE TABLE "t_gadget" ("id" … PRIMARY KEY, "name" VARCHAR(40) NOT NULL UNIQUE, …)
    try drop_table(a, &conn, Gadget);     // DROP TABLE IF EXISTS "t_gadget"

值对象（@Embed）的字段展开成各列。库里的默认值（`col.….db_default("CURRENT_TIMESTAMP")`）是 DEFAULT (…)；
注释（列的 `.comment("…")`、表的 `query.table(…).comment("…")`）：MySQL 写在列上和表后，PostgreSQL 另外几条 COMMENT ON，SQLite 没有。
外键：`db.create_tables(.{ .foreign_keys = true })` 按 Schema 列的先后建全部的表，多对一（我这边的 from → 对方的键）和
一对多（对方的 to → 我这边的键）的关系写成 FOREIGN KEY … REFERENCES；被引用的表要列在前面（编译错误提示），`db.drop_tables()` 倒着删。
同步（比对库里的表再改）见 query/ddl/sync.bsl。
每个函数最后的 tables 是会话上换的表名（query/sql/tables.bsl）：建到换过的表上，不动原来的。
*//

import std.core.mem;
import std.core.fmt;
import std.core.hash;
import std.core.text.ascii;
import std.core.time.{Date, DateTime, TimeOfDay};
import std.core.bytes.{Uuid};
import std.core.collections.{List};
import sql.{is_decimal};
import ..model.meta.{MetaOf, MetaIn, Meta, EmbedOf, is_embed, FieldType, RelationsOf, rel_of, RelTarget};
import ..sql.dialect.{Dialect, ColType};
import ..sql.render.{Rendered, quote_ident};
import ..sql.tables.{TableAt, TableMap, table_at, table_sql};
import ..sql.shard.{shard_maps};
import ..model.attrs.{Table, Pk, Auto, Column, Encrypted, Embed, Generated, Index, DbDefault, InsertSql, Comment};

/// CREATE TABLE（按实体的字段，次序同字段）
pub fn create_table_stmt(E: type, a: mem.Allocator, d: Dialect, tables: []const TableMap = &.{}) Rendered {
    return create_table_with(E, a, d, &.{}, tables);
}

/// 同 create_table_stmt，表的定义后面再接外键
pub fn create_table_with(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    fks: []const ForeignKey,
    tables: []const TableMap = &.{}
) Rendered {
    const meta = MetaOf(E).get();
    var out = List(u8).init(a);
    out.append_slice("CREATE TABLE ");
    out.append_slice(table_sql(a, d, table_at(tables, meta.table)));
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
                out.append_slice(if (col_attr.db_type.len != 0) col_attr.db_type else d.type_name(ct));
                out.append_slice(" GENERATED ALWAYS AS (");
                out.append_slice(g.sql);
                out.append_slice(") STORED");
            } else if (is_pk and #attr(f, Auto) != null and #attr(f, InsertSql) == null and meta.pk.len == 1) { // insert_sql 的键不是自增
                out.append_slice(d.auto_pk);
                inline_pk = true;
            } else {
                type_of_column(
                    &out,
                    a,
                    d,
                    comptime col_type(f.type, if (#attr(f, Column)) |c| c else Column{}, #attr(f, Encrypted) != null),
                    col_attr,
                    is_pk
                );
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
    for fk in fks {
        out.append_slice(", ");
        out.append_slice(foreign_key_clause(a, d, fk));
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
fn comment_stmts(E: type, out: *List(Rendered), a: mem.Allocator, d: Dialect, tables: []const TableMap) void {
    if (d.comments != .statement) return;
    const meta = MetaOf(E).get();
    const tq = table_sql(a, d, table_at(tables, meta.table));
    if (#attr(E, Table)) |t| {
        if (t.comment.len != 0)
            out.push(.{
                .sql = fmt.alloc_print(a, $"COMMENT ON TABLE {tq} IS {sql_text(a, t.comment)}"),
                .params = &.{}
            });
    }
    for f in #fields(E) {
        if (#attr(f, Comment)) |cm| {
            if (meta.field(f.name)) |fm|
                out.push(.{
                    .sql = fmt.alloc_print(
                        a, $"COMMENT ON COLUMN {tq}.{quote_ident(a, d, fm.column)} IS {sql_text(a, cm.text)}"
                    ),
                    .params = &.{}
                });
        }
    }
}

/// 建表和它的索引（构建链的 query.table(…).indexes(…)，或者实体上的 `pub const indexes`）：一条 CREATE TABLE、每个索引一条 CREATE INDEX
pub fn create_table_stmts(E: type, a: mem.Allocator, d: Dialect, tables: []const TableMap = &.{}) ![]const Rendered {
    var out = List(Rendered).init(a);
    for maps in shard_maps(a, MetaOf(E).get(), tables) {
        out.append_slice(try create_table_stmts_with(E, a, d, &.{}, maps));
    }
    return out.to_owned_slice();
}

/// Schema G 里的全部表按列的先后建（foreign_keys 时带外键）：被引用的表要列在前面
pub fn create_tables_stmts(
    G: type,
    a: mem.Allocator,
    d: Dialect,
    foreign_keys: bool,
    tables: []const TableMap = &.{}
) ![]const Rendered {
    var out = List(Rendered).init(a);
    for e in #fields(#TypeOf(G.list)) {
        const E = #field(G.list, e.name);
        if (#TypeOf(E) != type)
            #compile_error("create_tables: a merged schema (query.Merge) isn't supported; create the tables of each part");
        for maps in shard_maps(a, MetaOf(E).get(), tables) {
            out.append_slice(try create_table_stmts_with(
                E,
                a,
                d,
                if (foreign_keys) try foreign_keys_of(G, E, a, tables) else &.{},
                maps
            ));
        }
    }
    return out.to_owned_slice();
}

/// Schema G 里的全部表倒着删（先删引用别人的）
pub fn drop_tables_stmts(G: type, a: mem.Allocator, d: Dialect, tables: []const TableMap = &.{}) []const Rendered {
    var out = List(Rendered).init(a);
    for e in #fields(#TypeOf(G.list)) { out.append_slice(drop_table_stmts(#field(G.list, e.name), a, d, tables)); }
    out.items.reverse();
    return out.to_owned_slice();
}

/// 一条外键：这张表的列、被引用的表和它的列（都是库里的名字）
pub const ForeignKey = struct { columns: []const []const u8, table: TableAt, refs: []const []const u8 };

// 实体 E 的外键：它自己的多对一（from → 目标的 to / 主键），和别的实体的一对多指向它的（它这边的 to → 那个实体的 from / 主键）；同样的列只一条
pub fn foreign_keys_of(G: type, E: type, a: mem.Allocator, tables: []const TableMap = &.{}) ![]const ForeignKey {
    var out = List(ForeignKey).init(a);
    const me = MetaOf(E).get();
    for f in #fields(RelationsOf(G, E)) {
        comptime check_order(
            G, RelTarget(G, E, f.name), E, f.name,
            rel_of(G, E, f.name).kind == .belongs_to and rel_of(G, E, f.name).from.len > 0 and !rel_of(G, E, f.name).on
        );
        if (comptime (rel_of(G, E, f.name).kind == .belongs_to
            and rel_of(G, E, f.name).from.len > 0
            and !rel_of(G, E, f.name).on)) {
            const rm = MetaIn(G, E).get().rel(f.name) ?? return error.unknown_member; // 运行时的关系元数据（from / to 是普通的切片）
            try push_fk(&out, a, me, rm.from, MetaOf(RelTarget(G, E, f.name)).get(), rm.to, tables);
        }
    }
    for o in #fields(#TypeOf(G.list)) {
        const O = #field(G.list, o.name);
        for f in #fields(RelationsOf(G, O)) {
            comptime check_order(
                G, O, E, f.name,
                (rel_of(G, O, f.name).kind == .has_many or rel_of(G, O, f.name).kind == .has_one)
                    and rel_of(G, O, f.name).to.len > 0
                    and !rel_of(G, O, f.name).on
                    and RelTarget(G, O, f.name) == E
            );
            if (comptime ((rel_of(G, O, f.name).kind == .has_many or rel_of(G, O, f.name).kind == .has_one)
                and rel_of(G, O, f.name).to.len > 0
                and !rel_of(G, O, f.name).on
                and RelTarget(G, O, f.name) == E)) {
                const rm = MetaIn(G, O).get().rel(f.name) ?? return error.unknown_member;
                try push_fk(&out, a, me, rm.to, MetaOf(O).get(), rm.from, tables);
            }
        }
    }
    return out.to_owned_slice();
}

// 同样的列只一条；refs 没写是对方的主键
fn push_fk(
    out: *List(ForeignKey), a: mem.Allocator, me: *const Meta, cols: []const []const u8, them: *const Meta,
    refs: []const []const u8, tables: []const TableMap
) !void {
    if (them.shard != null) return; // 指向分了表的实体：外键只能指一张表，不建
    const columns = try column_names(a, me, cols);
    for fk in out.items {
        if (same_names(fk.columns, columns)) return;
    }
    out.push(.{
        .columns,
        .table = table_at(tables, them.table),
        .refs = try column_names(a, them, if (refs.len > 0) refs else them.pk)
    });
}

// 字段名 → 列名
fn column_names(a: mem.Allocator, m: *const Meta, names: []const []const u8) ![]const []const u8 {
    const out = mem.alloc(a, []const u8, names.len);
    for n, i in names, [0..) { out[i] = (m.field(n) ?? return error.no_such_field).column; }
    return out;
}

fn same_names(x: []const []const u8, y: []const []const u8) bool {
    if (x.len != y.len) return false;
    for n, i in x, [0..) {
        if (n != y[i]) return false;
    }
    return true;
}

/// FOREIGN KEY (列…) REFERENCES 表 (列…)
pub fn foreign_key_clause(a: mem.Allocator, d: Dialect, fk: ForeignKey) []const u8 {
    const them: TableAt = if (d.attached_schemas) .{ .name = fk.table.name } else fk.table;
    return fmt.alloc_print(
        a,
        $"FOREIGN KEY ({quoted_list(a, d, fk.columns)}) REFERENCES {table_sql(a, d, them)} ({quoted_list(a, d, fk.refs)})"
    );
}

fn quoted_list(a: mem.Allocator, d: Dialect, names: []const []const u8) []const u8 {
    var out = List(u8).init(a);
    for n, i in names, [0..) {
        if (i != 0) out.append_slice(", ");
        out.append_slice(quote_ident(a, d, n));
    }
    return out.to_owned_slice();
}

// 被引用的 Ref 要列在 E 前面（自己引用自己可以）；applies 是这个关系真的要建外键（编译期的条件一起传进来，不在分支里调）
fn check_order(G: type, Ref: type, E: type, comptime rel: []const u8, comptime applies: bool) void {
    if (comptime (applies and Ref != E and list_index(G, Ref) > list_index(G, E)))
        #compile_error("create_tables: relation '"
            ++ rel
            ++ "' makes "
            ++ #type_name(E)
            ++ " reference "
            ++ #type_name(Ref)
            ++ "; list "
            ++ #type_name(Ref)
            ++ " before "
            ++ #type_name(E)
            ++ " in query.Schema");
}

// T 在 Schema 的列表里排第几（不在是很大的数）
fn list_index(G: type, T: type) usize {
    var i: usize = 0;
    var at: usize = 1 << 30;
    for e in #fields(#TypeOf(G.list)) {
        if (#field(G.list, e.name) == T and at == 1 << 30) at = i;
        i += 1;
    }
    return at;
}

/// 同 create_table_stmts，表的定义后面再接外键
pub fn create_table_stmts_with(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    fks: []const ForeignKey,
    tables: []const TableMap = &.{}
) ![]const Rendered {
    if (!d.caps.arrays and has_array(E)) return error.array_columns_unsupported;
    var out = List(Rendered).init(a);
    out.push(create_table_with(E, a, d, fks, tables));
    comment_stmts(E, &out, a, d, tables);
    for ix in indexes_of(E, a) { out.push(try create_index_stmt(a, d, MetaOf(E).get(), ix, tables)); }
    return out.to_owned_slice();
}

fn has_array(E: type) bool {
    for f in #fields(E) {
        if (#attr(f, Column)) |c| {
            if (c.store == .array) return true;
        }
    }
    return false;
}

/// 实体的索引：构建链上的（query.table(…).indexes(…)）和实体上的 `pub const indexes`
pub fn indexes_of(E: type, a: mem.Allocator) []const Index {
    var out = List(Index).init(a);
    if (#attr(E, Table)) |t| out.append_slice(t.indexes);
    if (#has_decl(E, "indexes")) {
        for ix in E.indexes { out.push(ix); }
    }
    for *ix in out.items { if (ix.name.len == 0) ix.name = named(a, table_at(&.{}, MetaOf(E).get().table).name, ix); }
    return out.to_owned_slice();
}

/// 没写名字的索引叫什么：ix_issues_project_id_number，唯一的是 ux_ 打头；照表达式建的、太长的（PostgreSQL 最多 63 字节、MySQL 64 个字）
/// 后面换成内容的哈希——同一个索引每回是同一个名字，同步时才认得出库里已经有了
fn named(a: mem.Allocator, table: []const u8, ix: *const Index) []const u8 {
    var name = fmt.alloc_print(a, $"{if (ix.unique) "ux" else "ix"}_{table}");
    for c in ix.columns { name = fmt.alloc_print(a, $"{name}_{c}"); }
    if (ix.expressions.len == 0 and name.len <= 60) return name;
    var whole = name;
    for x in ix.expressions { whole = fmt.alloc_print(a, $"{whole}|{x}"); }
    return fmt.alloc_print(a, $"{name[0..#min(name.len, 48)]}_{hash.crc32(whole):08x}"); // 一直是同一个数：不用 #hash，它哪天换了算法名字就变了
}

/// 索引在库里的名字：SQLite、PostgreSQL 的索引名一个 schema 里不能重，表换了名字（分表）索引也跟着换——名字里的原表名换成新的，没有原表名的接在后面
pub fn index_name(a: mem.Allocator, meta: *const Meta, ix: Index, tables: []const TableMap) []const u8 {
    const old = table_at(&.{}, meta.table).name;
    const now = table_at(tables, meta.table).name;
    if (old == now) return ix.name;
    return if (ix.name.contains(old)) ix.name.replace(a, old, now) else fmt.alloc_print(a, $"{ix.name}_{now}");
}

/// CREATE [UNIQUE] INDEX 名字 ON 表 (列… | ((表达式))…) [WHERE 条件]
pub fn create_index_stmt(
    a: mem.Allocator,
    d: Dialect,
    meta: *const Meta,
    ix: Index,
    tables: []const TableMap = &.{}
) !Rendered {
    if (ix.where != null and !d.partial_index) return error.partial_index_unsupported;
    if ((ix.columns.len == 0) == (ix.expressions.len == 0)) return error.index_needs_columns_or_expressions;
    var out = List(u8).init(a);
    out.append_slice(if (ix.unique) "CREATE UNIQUE INDEX " else "CREATE INDEX ");
    const at = table_at(tables, meta.table);
    out.append_slice(table_sql(a, d, .{
        .name = index_name(a, meta, ix, tables),
        .schema = if (d.attached_schemas) at.schema else ""
    }));
    out.append_slice(" ON ");
    out.append_slice(table_sql(a, d, if (d.attached_schemas) .{ .name = at.name } else at));
    if (ix.using.len != 0) {
        for ch in ix.using {
            if (!((ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or ch == '_'))
                return error.index_kind_unsupported;
        }
        const both = ascii.eql_ignore_case(ix.using, "btree") or ascii.eql_ignore_case(ix.using, "hash");
        if (d.index_using == .none or (d.index_using == .after_columns and !both)) return error.index_kind_unsupported;
        if (d.index_using == .before_columns) {
            out.append_slice(" USING ");
            out.append_slice(ix.using);
        }
    }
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
    if (ix.using.len != 0 and d.index_using == .after_columns) {
        out.append_slice(" USING ");
        out.append_slice(ix.using);
    }
    if (ix.where) |w| {
        out.append_slice(" WHERE ");
        out.append_slice(w);
    }
    return .{ .sql = out.to_owned_slice(), .params = &.{} };
}

// 实体 E 的值对象字段 name 的各列
fn embed_columns(
    out: *List(u8), a: mem.Allocator, d: Dialect, meta: *const Meta, E: type, comptime name: []const u8, first: *bool
) void {
    if (comptime #type_kind(EmbedOf(FieldType(E, name))) == .union_) { // 多态：标签一列，每个变体的字段各一列（都可空）
        const tag = meta.field(name).!;
        column_head(out, a, d, tag.column, first);
        type_of_column(out, a, d, .text, .{}, false);
        if (!tag.nullable) out.append_slice(" NOT NULL");
        for v in #fields(EmbedOf(FieldType(E, name))) {
            variant_columns(out, a, d, meta, v.type, name ++ "." ++ v.name, first);
        }
    } else if (comptime is_embed(E, name)) {
        struct_columns(out, a, d, meta, EmbedOf(FieldType(E, name)), name, first);
    }
}

// 值对象 V（在 path 上）的各列；子字段又是值对象的接着展开
fn struct_columns(
    out: *List(u8), a: mem.Allocator, d: Dialect, meta: *const Meta, V: type, comptime path: []const u8, first: *bool
) void {
    for sf in #fields(V) { sub_column(out, a, d, meta, V, sf, path ++ "." ++ sf.name, first); }
}

fn sub_column(
    out: *List(u8), a: mem.Allocator, d: Dialect, meta: *const Meta, V: type, comptime sf: $F,
    comptime path: []const u8, first: *bool
) void {
    if (comptime is_embed(V, sf.name)) return struct_columns(out, a, d, meta, EmbedOf(sf.type), path, first);
    const fm = meta.field(path).!;
    column_head(out, a, d, fm.column, first);
    const c: Column = if (#attr(sf, Column)) |x| x else .{};
    type_of_column(
        out, a, d, comptime col_type(sf.type, if (#attr(sf, Column)) |x| x else Column{}, false), c, false
    );
    if (!fm.nullable) out.append_slice(" NOT NULL");
    if (c.unique) out.append_slice(" UNIQUE");
}

fn variant_columns(
    out: *List(u8), a: mem.Allocator, d: Dialect, meta: *const Meta, P: type, comptime path: []const u8, first: *bool
) void {
    if (comptime #type_kind(P) == .struct_) {
        for sf in #fields(P) {
            column_head(out, a, d, meta.field(path ++ "." ++ sf.name).!.column, first);
            const c: Column = if (#attr(sf, Column)) |x| x else .{};
            type_of_column(
                out,
                a,
                d,
                comptime col_type(sf.type, if (#attr(sf, Column)) |x| x else Column{}, false),
                c,
                false
            );
        }
    }
}

fn column_head(out: *List(u8), a: mem.Allocator, d: Dialect, column: []const u8, first: *bool) void {
    if (!first.*) out.append_slice(", ");
    first.* = false;
    out.append_slice(quote_ident(a, d, column));
    out.push(' ');
}

// 一列的类型名：文本列写了 length 是 VARCHAR(n)，当键 / 唯一的文本用方言的 text_key（MySQL 的 TEXT 不能当键），别的照方言的类型名
fn type_of_column(out: *List(u8), a: mem.Allocator, d: Dialect, ct: ColType, c: Column, is_key: bool) void {
    defer if (c.store == .array and c.db_type.len == 0) out.append_slice("[]"); // 元素的类型后面加 []
    if (c.db_type.len != 0) {
        out.append_slice(c.db_type);
    } else if (ct == .text and c.length != 0) {
        out.append_slice(fmt.alloc_print(a, $"VARCHAR({c.length})"));
    } else if (ct == .decimal and c.precision != 0 and !d.text_decimals) { // SQLite 的小数存成文本
        out.append_slice(fmt.alloc_print(a, $"NUMERIC({c.precision}, {c.scale})"));
    } else if (ct == .text and (is_key or c.unique)) {
        out.append_slice(d.text_key);
    } else {
        out.append_slice(d.type_name(ct));
    }
}

/// 一列的定义（ALTER TABLE … ADD COLUMN 用）：列名 类型 [NOT NULL] [UNIQUE] [DEFAULT (…)] [COMMENT '…']
pub fn column_def(E: type, comptime name: []const u8, a: mem.Allocator, d: Dialect) []const u8 {
    const meta = MetaOf(E).get();
    var out = List(u8).init(a);
    for f in #fields(E) {
        if (f.name == name) {
            const fm = meta.field(f.name).!;
            const col_attr: Column = if (#attr(f, Column)) |c| c else .{};
            out.append_slice(quote_ident(a, d, fm.column));
            out.push(' ');
            type_of_column(
                &out,
                a,
                d,
                comptime col_type(f.type, if (#attr(f, Column)) |c| c else Column{}, #attr(f, Encrypted) != null),
                col_attr,
                false
            );
            if (#type_kind(f.type) != .optional) out.append_slice(" NOT NULL");
            if (col_attr.unique) out.append_slice(" UNIQUE");
            if (#attr(f, DbDefault)) |dd| {
                out.append_slice(" DEFAULT (");
                out.append_slice(dd.sql);
                out.push(')');
            }
            if (#attr(f, Comment)) |cm| {
                if (d.comments == .on_column) {
                    out.append_slice(" COMMENT ");
                    out.append_slice(sql_text(a, cm.text));
                }
            }
        }
    }
    return out.to_owned_slice();
}

/// 实体一列在这个方言里的类型名（code-first 同步比类型用）
pub fn column_type_name(E: type, comptime name: []const u8, d: Dialect) []const u8 {
    for f in #fields(E) {
        if (f.name == name) {
            const c: Column = if (#attr(f, Column)) |x| x else .{};
            return if (c.db_type.len != 0) c.db_type
                else d.type_name(comptime col_type(
                    f.type,
                    if (#attr(f, Column)) |x| x else Column{},
                    #attr(f, Encrypted) != null
                ));
        }
    }
    return "";
}

/// DROP TABLE IF EXISTS
/// 删一个实体的表：分了表的每张一条
pub fn drop_table_stmts(E: type, a: mem.Allocator, d: Dialect, tables: []const TableMap = &.{}) []const Rendered {
    var out = List(Rendered).init(a);
    for maps in shard_maps(a, MetaOf(E).get(), tables) { out.push(drop_table_stmt(E, a, d, maps)); }
    return out.to_owned_slice();
}

pub fn drop_table_stmt(E: type, a: mem.Allocator, d: Dialect, tables: []const TableMap = &.{}) Rendered {
    return .{
        .sql = fmt.alloc_print(a, $"DROP TABLE IF EXISTS {table_sql(a, d, table_at(tables, MetaOf(E).get().table))}"),
        .params = &.{}
    };
}

// 字段的类型 → 列的类型（编译期）
pub fn col_type(T: type, c: Column, encrypted: bool) ColType {
    if (#type_kind(T) == .optional) return col_type(#elem(T), c, encrypted);
    if (encrypted) return .text; // 加密的列存密文
    switch (c.store) {
        .json => return .json,
        .text => return .text,
        .int => return .bigint,
        .bytes => return .bytes,
        .array => return if (#type_kind(T) == .slice) col_type(#elem(T), .{}, false) else .text,
        .default => {},
    }
    if (T == bool) return .bool_;
    if (T == Date) return .date;
    if (T == TimeOfDay) return .time;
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
    if (#type_kind(T) == .enum_) { // 成员名；写了 DbType 的是成员的数值
        if (#has_decl(T, "DbType")) return col_type(T.DbType, c, false);
        return .text;
    }
    if (T == []const u8 or T == []u8) return .text;
    if (#has_decl(T, "DbType")) return col_type(T.DbType, c, false);
    if (#type_kind(T) == .struct_ or #type_kind(T) == .slice) return .json; // 结构体、别的切片：JSON 列
    return .text;
}
