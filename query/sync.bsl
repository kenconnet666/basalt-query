//*
code-first 同步（对照 easy-query 的 planSync / syncTables）：按 Schema 里的实体比对库里的表，算出要跑的语句和不自动改的差异。

    const plan = try db.plan_sync(.{});       // .{ statements, differences }：只算不跑
    _ = try db.sync_tables(.{ .foreign_keys = true });   // 跑 statements，返回同一份计划

会做的：库里没有的表建出来（带索引、注释；foreign_keys 时带外键）；没有的列——字段写了 `.renamed_from("旧名")` 而库里有旧名的列就
RENAME COLUMN（数据留着），不然可空或者有库里默认值（db_default）的 ADD COLUMN。
只列出来、不改的（differences）：NOT NULL 又没有默认值的新列（表里有数据时加不上）、类型对不上（按类型的大类比：整数 / 浮点 / 文本 / 布尔 /
日期 / 日期时间 / 十进制 / 二进制 / JSON / UUID，各家写法不同不算）、可空对不上、库里有实体里没有的列。删列、改类型由人来做。
还没做：索引、外键、注释的比对（只在建表时写）。
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import .dialect.{Dialect};
import .render.{Rendered, quote_ident};
import .meta.{MetaOf};
import .ddl.{create_table_stmts_with, column_def, column_type_name, foreign_keys_of};
import .model.attrs.{RenamedFrom, Embed, DbDefault};

/// 库里一张表的一列：名字、可空、类型（各家的写法原样）
pub const DbCol = struct { name: []const u8, nullable: bool, type_name: []const u8 };

pub const SyncOptions = struct { foreign_keys: bool = false };

/// 同步的计划：要跑的语句、不自动改的差异（一条一句话，给人看）
pub const SyncPlan = struct { statements: []const Rendered, differences: []const []const u8 };

/// G 里的每个实体：read(表名) 给库里这张表的列（空的是没有这张表）
pub fn plan_sync(G: type, a: mem.Allocator, d: Dialect, opts: SyncOptions, reader: $R) !SyncPlan {
    var stmts = List(Rendered).init(a);
    var diffs = List([]const u8).init(a);
    for e in #fields(#TypeOf(G.list)) {
        const E = #field(G.list, e.name);
        if (#TypeOf(E) != type) #compile_error("plan_sync: a merged schema (query.Merge) isn't supported; sync each part");
        const cols = try reader.columns(MetaOf(E).get().table);
        try plan_table(G, E, a, d, opts, cols, &stmts, &diffs);
    }
    return .{ .statements = stmts.to_owned_slice(), .differences = diffs.to_owned_slice() };
}

fn plan_table(G: type, E: type, a: mem.Allocator, d: Dialect, opts: SyncOptions, cols: []const DbCol, stmts: *List(Rendered), diffs: *List([]const u8)) !void {
    const m = MetaOf(E).get();
    if (cols.len == 0) { // 没有这张表：建
        stmts.append_slice(try create_table_stmts_with(E, a, d, if (opts.foreign_keys) try foreign_keys_of(G, E, a, d) else &.{}));
        return;
    }
    const tq = quote_ident(a, d, m.table);
    var used = List([]const u8).init(a); // 实体对上了的库里的列（剩下的是库里多出来的）
    defer used.deinit();
    for f in #fields(E) {
        if (#attr(f, Embed) != null) continue; // 值对象展开的列：还没做
        const fm = m.field(f.name) ?? continue;
        if (find(cols, fm.column)) |c| {
            used.push(c.name);
            const want = family(column_type_name(E, f.name, d));
            const have = family(c.type_name);
            if (want != have and want != .other and have != .other) diffs.push(fmt.alloc_print(a, $"{m.table}.{fm.column}: type is {c.type_name} in the database, the entity wants {column_type_name(E, f.name, d)}"));
            if (!is_pk(m.pk, f.name) and c.nullable != fm.nullable) diffs.push(fmt.alloc_print(a, $"{m.table}.{fm.column}: {if (c.nullable) "nullable" else "NOT NULL"} in the database, {if (fm.nullable) "nullable" else "NOT NULL"} in the entity"));
        } else if (renamed(f)) |old| {
            if (find(cols, old)) |c| { // 改过名字：库里还是旧名字
                used.push(c.name);
                stmts.push(.{ .sql = fmt.alloc_print(a, $"ALTER TABLE {tq} RENAME COLUMN {quote_ident(a, d, old)} TO {quote_ident(a, d, fm.column)}"), .params = &.{} });
            } else {
                add_column(E, f.name, a, d, tq, fm.nullable or #attr(f, DbDefault) != null, m.table, fm.column, stmts, diffs);
            }
        } else {
            add_column(E, f.name, a, d, tq, fm.nullable or #attr(f, DbDefault) != null, m.table, fm.column, stmts, diffs);
        }
    }
    for c in cols {
        if (!contains(used.items, c.name) and !has_embed(E)) diffs.push(fmt.alloc_print(a, $"{m.table}.{c.name}: in the database but not in the entity"));
    }
}

// 新列：可空或者有库里默认值的 ADD COLUMN；NOT NULL 又没有默认值的只列出来（表里有行时加不上）
fn add_column(E: type, comptime name: []const u8, a: mem.Allocator, d: Dialect, tq: []const u8, can_add: bool, table: []const u8, column: []const u8, stmts: *List(Rendered), diffs: *List([]const u8)) void {
    if (!can_add) {
        diffs.push(fmt.alloc_print(a, $"{table}.{column}: missing; a NOT NULL column without a default isn't added automatically (make it nullable, give it db_default, or add it by hand)"));
        return;
    }
    stmts.push(.{ .sql = fmt.alloc_print(a, $"ALTER TABLE {tq} ADD COLUMN {column_def(E, name, a, d)}"), .params = &.{} });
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
pub const Family = enum { int, float, text, boolean, date, datetime, decimal, bytes, json, uuid, other };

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
    if (t.contains("blob") or t.contains("bytea") or t.contains("binary")) return .bytes;
    return .other;
}
