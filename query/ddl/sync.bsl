//*
code-first 同步（对照 easy-query 的 planSync / syncTables）：按 Schema 里的实体比对库里的表，算出要跑的语句和不自动改的差异。

    const plan = try db.plan_sync(.{});       // .{ statements, differences }：只算不跑
    _ = try db.sync_tables(.{ .foreign_keys = true });   // 跑 statements，返回同一份计划

会做的：库里没有的表建出来（带索引、注释；foreign_keys 时带外键），写了 `query.table("新名").renamed_from("旧名")` 而库里只有旧表的改名（数据、索引留着，接着比列）；没有的索引（按名字比）和外键（foreign_keys 时，按列和被引用的表比）补上；没有的列——字段写了 `.renamed_from("旧名")` 而库里有旧名的列就
RENAME COLUMN（数据留着），不然可空或者有库里默认值（db_default）的 ADD COLUMN。
只列出来、不改的（differences）：NOT NULL 又没有默认值的新列（表里有数据时加不上）、类型对不上（按类型的大类比：整数 / 浮点 / 文本 / 布尔 /
日期 / 日期时间 / 十进制 / 二进制 / JSON / UUID，各家写法不同不算）、可空对不上、表和列的注释对不上、库里有实体里没有的列、
SQLite 上已有的表缺的外键（它只能在建表时写）。只比当前的 schema：表换到别的 schema 时报 sync_in_another_schema。删列、改类型由人来做；库里多出来的索引、外键不报（常是 DBA 加的）。
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import ..sql.dialect.{Dialect};
import ..sql.render.{Rendered, quote_ident};
import ..sql.tables.{TableMap, table_at};
import ..sql.shard.{shard_maps};
import ..model.meta.{MetaOf};
import .ddl.{
    create_table_stmts_with, create_index_stmt, index_name, indexes_of, column_def, column_type_name, foreign_keys_of,
    foreign_key_clause, ForeignKey
};
import ..model.attrs.{Table, RenamedFrom, Embed, DbDefault, Comment};

/// 库里一张表的一列：名字、可空、类型（各家的写法原样）、注释（没有是空串）
pub const DbCol = struct { name: []const u8, nullable: bool, type_name: []const u8, comment: []const u8 = "" };

/// 库里外键的一列：同一条外键的列 key 一样、挨着、按先后
pub const DbFkCol = struct { key: []const u8, column: []const u8, table: []const u8 };

pub const SyncOptions = struct { foreign_keys: bool = false };

/// 同步的计划：要跑的语句、不自动改的差异（一条一句话，给人看）
pub const SyncPlan = struct { statements: []const Rendered, differences: []const []const u8 };

/// 比对 G 里的每个实体。reader 按表名读库里的这张表：columns（空的是没有这张表）、comment、indexes（名字）、foreign_keys
pub fn plan_sync(
    G: type,
    a: mem.Allocator,
    d: Dialect,
    opts: SyncOptions,
    reader: $R,
    tables: []const TableMap = &.{}
) !SyncPlan {
    var stmts = List(Rendered).init(a);
    var diffs = List([]const u8).init(a);
    for e in #fields(#TypeOf(G.list)) {
        const E = #field(G.list, e.name);
        if (#TypeOf(E) != type)
            #compile_error("plan_sync: a merged schema (query.Merge) isn't supported; sync each part");
        for maps in shard_maps(a, MetaOf(E).get(), tables) {
            try plan_table(G, E, a, d, opts, reader, tables, maps, &stmts, &diffs);
        } // 分了表的：每张都对
    }
    return .{ .statements = stmts.to_owned_slice(), .differences = diffs.to_owned_slice() };
}

// 一张表：maps 是它的对照表（分了表的换成那一张）；tables 是会话的（外键指的表按它）
fn plan_table(
    G: type, E: type, a: mem.Allocator, d: Dialect, opts: SyncOptions, reader: $R, tables: []const TableMap,
    maps: []const TableMap, stmts: *List(Rendered), diffs: *List([]const u8)
) !void {
    const at = table_at(maps, MetaOf(E).get().table);
    if (at.schema.len != 0 or at.link.len != 0) return error.sync_in_another_schema;
    const table = at.name;
    var cols = try reader.columns(table);
    var in_db = table; // 库里现在叫什么：要改名的，注释、索引、外键还按旧名字读
    const old = if (#attr(E, Table)) |t| t.renamed_from else "";
    if (cols.len == 0 and old.len != 0 and table == MetaOf(E).get().table) { // 分了表的、会话上换过名字的不管
        cols = try reader.columns(old);
        if (cols.len != 0) {
            in_db = old;
            stmts.push(.{
                .sql = fmt.alloc_print(a, $"ALTER TABLE {quote_ident(a, d, old)} RENAME TO {quote_ident(a, d, table)}"),
                .params = &.{}
            });
        }
    }
    if (cols.len == 0) { // 没有这张表：建
        stmts.append_slice(try create_table_stmts_with(
            E,
            a,
            d,
            if (opts.foreign_keys) try foreign_keys_of(G, E, a, tables) else &.{},
            maps
        ));
        return;
    }
    plan_columns(E, a, d, table, cols, stmts, diffs);
    if (d.comments != .none and table_comment(E) != try reader.comment(in_db))
        diffs.push(fmt.alloc_print(a, $"{table}: table comment differs"));
    const want = indexes_of(E, a);
    if (want.len > 0) { // 在列以后：可能建在刚加的列上
        const have = try reader.indexes(in_db);
        for ix in want {
            if (!contains(have, index_name(a, MetaOf(E).get(), ix, maps)))
                stmts.push(try create_index_stmt(a, d, MetaOf(E).get(), ix, maps));
        }
    }
    if (opts.foreign_keys)
        plan_foreign_keys(
            a, d, table, try foreign_keys_of(G, E, a, tables), try reader.foreign_keys(in_db), stmts, diffs
        );
}

fn plan_foreign_keys(
    a: mem.Allocator, d: Dialect, table: []const u8, want: []const ForeignKey, have: []const DbFkCol,
    stmts: *List(Rendered), diffs: *List([]const u8)
) void {
    for fk in want {
        if (has_foreign_key(have, fk)) continue;
        const clause = foreign_key_clause(a, d, fk);
        if (d.add_foreign_key) {
            stmts.push(.{
                .sql = fmt.alloc_print(a, $"ALTER TABLE {quote_ident(a, d, table)} ADD {clause}"),
                .params = &.{}
            });
        } else {
            diffs.push(fmt.alloc_print(
                a,
                $"{table}: {clause} is missing; {d.name} can't add a foreign key to an existing table (rebuild the table)"
            ));
        }
    }
}

// 库里有没有一条列（按先后）和被引用的表都一样的
fn has_foreign_key(have: []const DbFkCol, fk: ForeignKey) bool {
    var i: usize = 0;
    while (i < have.len) {
        var n: usize = 1;
        while (i + n < have.len and have[i + n].key == have[i].key) n += 1;
        var same = n == fk.columns.len and eq_ci(have[i].table, fk.table.name);
        for c, k in have[i .. i + n], [0..) { same = same and eq_ci(c.column, fk.columns[k]); }
        if (same) return true;
        i += n;
    }
    return false;
}

fn table_comment(E: type) []const u8 {
    if (#attr(E, Table)) |t| return t.comment;
    return "";
}

fn plan_columns(
    E: type, a: mem.Allocator, d: Dialect, table: []const u8, cols: []const DbCol, stmts: *List(Rendered),
    diffs: *List([]const u8)
) void {
    const m = MetaOf(E).get();
    const tq = quote_ident(a, d, table);
    var used = List([]const u8).init(a); // 实体对上了的库里的列（剩下的是库里多出来的）
    defer used.deinit();
    for f in #fields(E) {
        if (#attr(f, Embed) != null) continue; // 值对象展开的列：还没做
        const fm = m.field(f.name) ?? continue;
        if (find(cols, fm.column)) |c| {
            used.push(c.name);
            const want = family(column_type_name(E, f.name, d));
            const have = family(c.type_name);
            const coarse = d.date_text == .date_format and want == have and want in .{ .datetime, .time }
                and second_digits(c.type_name) != second_digits(column_type_name(E, f.name, d));
            if (want != have and want != .other and have != .other or coarse)
                diffs.push(fmt.alloc_print(
                    a,
                    $"{table}.{fm.column}: type is {c.type_name} in the database, the entity wants {column_type_name(E, f.name, d)}"
                ));
            if (!is_pk(m.pk, f.name) and c.nullable != fm.nullable)
                diffs.push(fmt.alloc_print(
                    a,
                    $"{table}.{fm.column}: {if (c.nullable) "nullable" else "NOT NULL"} in the database, {if (fm.nullable) "nullable" else "NOT NULL"} in the entity"
                ));
            const comment = if (#attr(f, Comment)) |cm| cm.text else "";
            if (d.comments != .none and c.comment != comment)
                diffs.push(fmt.alloc_print(a, $"{table}.{fm.column}: comment differs"));
        } else if (renamed(f)) |old| {
            if (find(cols, old)) |c| { // 改过名字：库里还是旧名字
                used.push(c.name);
                stmts.push(.{
                    .sql = fmt.alloc_print(
                        a, $"ALTER TABLE {tq} RENAME COLUMN {quote_ident(a, d, old)} TO {quote_ident(a, d, fm.column)}"
                    ),
                    .params = &.{}
                });
            } else {
                add_column(
                    E, f.name, a, d, tq, fm.nullable or #attr(f, DbDefault) != null, table, fm.column, stmts, diffs
                );
            }
        } else {
            add_column(E, f.name, a, d, tq, fm.nullable or #attr(f, DbDefault) != null, table, fm.column, stmts, diffs);
        }
    }
    for c in cols {
        if (!contains(used.items, c.name) and !has_embed(E))
            diffs.push(fmt.alloc_print(a, $"{table}.{c.name}: in the database but not in the entity"));
    }
}

// 新列：可空或者有库里默认值的 ADD COLUMN；NOT NULL 又没有默认值的只列出来（表里有行时加不上）
fn add_column(
    E: type, comptime name: []const u8, a: mem.Allocator, d: Dialect, tq: []const u8, can_add: bool, table: []const u8,
    column: []const u8, stmts: *List(Rendered), diffs: *List([]const u8)
) void {
    if (!can_add) {
        diffs.push(fmt.alloc_print(
            a,
            $"{table}.{column}: missing; a NOT NULL column without a default isn't added automatically (make it nullable, give it db_default, or add it by hand)"
        ));
        return;
    }
    stmts.push(.{
        .sql = fmt.alloc_print(a, $"ALTER TABLE {tq} ADD COLUMN {column_def(E, name, a, d)}"),
        .params = &.{}
    });
}

// 带值对象的实体（展开的列还没比）：不报库里多出来的列
fn has_embed(E: type) bool {
    for f in #fields(E) {
        if (#attr(f, Embed) != null) return true;
    }
    return false;
}

fn renamed(comptime f: $F) ?[]const u8 {
    if (#attr(f, RenamedFrom)) |r| return r.from;
    return null;
}

fn find(cols: []const DbCol, name: []const u8) ?DbCol {
    for c in cols {
        if (eq_ci(c.name, name)) return c;
    }
    return null;
}

fn contains(xs: []const []const u8, x: []const u8) bool {
    for y in xs {
        if (eq_ci(y, x)) return true;
    }
    return false;
}

fn is_pk(pk: []const []const u8, name: []const u8) bool {
    for k in pk {
        if (k == name) return true;
    }
    return false;
}

// 列名比较不分大小写（MySQL 的 information_schema、PostgreSQL 没加引号的名字）
fn eq_ci(x: []const u8, y: []const u8) bool {
    if (x.len != y.len) return false;
    for c, i in x, [0..) {
        if (lower(c) != lower(y[i])) return false;
    }
    return true;
}

fn lower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

/// 类型的大类：各家的写法（INTEGER / int8 / bigint(20)、TEXT / varchar / character varying……）归到一类再比
pub const Family = enum { int, float, text, boolean, date, time, datetime, decimal, bytes, json, uuid, other };

// MySQL 的 datetime(6)：秒的小数存几位，光写 datetime 是 0
fn second_digits(t: []const u8) u8 {
    const at = t.index_of("(") ?? return 0;
    return if (at + 1 < t.len and t[at + 1] >= '0' and t[at + 1] <= '6') t[at + 1] - '0' else 0;
}

pub fn family(t0: []const u8) Family {
    var buf: [64]u8 = undefined;
    const n = if (t0.len < buf.len) t0.len else buf.len;
    for i in [0..n) { buf[i] = lower(t0[i]); }
    const t = buf[0..n];
    if (t.starts_with("tinyint(1)") or t.starts_with("bool")) return .boolean;
    if (t.contains("int") or t == "serial" or t == "bigserial") return .int;
    if (t.contains("uuid") or t == "binary(16)") return .uuid;
    if (t.contains("json")) return .json;
    if (t.contains("char") or t.contains("text") or t.contains("clob")) return .text;
    if (t.contains("real") or t.contains("float") or t.contains("double")) return .float;
    if (t.contains("dec") or t.contains("numeric")) return .decimal;
    if (t.contains("timestamp") or t.contains("datetime")) return .datetime;
    if (t == "date") return .date;
    if (t.starts_with("time")) return .time; // time(6)、time without time zone
    if (t.contains("blob") or t.contains("bytea") or t.contains("binary")) return .bytes;
    return .other;
}

test "MySQL 的 datetime 存几位小数秒" {
    try #expect(second_digits("datetime") == 0
        and second_digits("DATETIME(6)") == 6
        and second_digits("datetime(3)") == 3);
}
