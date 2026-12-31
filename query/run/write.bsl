//*
实体的写入语句（insert / update / delete）：按实体的元数据（meta.bsl）和值生成 Plan 再渲染成 SQL；字段的值走 `value_of`
（所以类型钩子 DbType / to_db、Date、Uuid 照常）。执行在各数据库的适配包里（`query.sqlite` 等的 `insert` / `insert_one` / `update` / `delete`）。

    const stmts = try write.insert_stmts(User, a, dialect, &.{ada, bob});   // INSERT INTO "users" ("name", "age") VALUES (?, ?), (?, ?)
    const one = try write.update_stmt(User, a, dialect, ada);               // UPDATE "users" SET "name" = ?, "age" = ? WHERE "id" = ?
    const del = try write.delete_stmt(User, a, dialect, ada);               // DELETE FROM "users" WHERE "id" = ?

约定：`@Auto` 的字段（数据库自己生成：自增主键、默认的时间戳）insert 时不写；update 不改主键和 `@Auto` 的字段，按主键定位那一行
（没有主键是 error.no_primary_key）。

拦截器（intercept.bsl，会话给的 WriteCtx.ic）：insert 的每一行、update 的 set 先摊成“字段 → 值”（Values）交给 before_insert / before_update，
delete 先问 delete_as（内置的 softDelete 也在这里：改成 UPDATE）；按主键的 update / delete 的条件再 AND 上拦截器的 filter（statement.kind
是 update / delete）。@Encrypted 的列在拦截器之后加密（拦截器看到、改的都是明文）。
*//

import std.core.mem;
import std.core.time.{Date, DateTime};
import std.core.collections.{List};
import ..model.attrs.{
    Auto, Generated, Default, DbDefault, OnUpdate, InsertOnly, InsertSql, Version, SoftDelete, Encrypted, Pk, Column,
    Store
};
import std.core.io;
import std.core.json;
import std.core.collections.{RawList};
import .crypt.{DataKey, EncCol, find_key, seal, seal_det, seal_searchable};
import ..sql.translate.{enc_ad, hook_of};
import .intercept.{Active, Values};
import .arrays.{array_text};
import .source.{field_names};
import ..sql.dialect.{Dialect};
import ..model.entity.{blank, has_blank};
import ..model.meta.{MetaOf, Meta, EmbedOf, FieldType, is_embed, KeyOf, key_values};
import ..sql.plan.{
    read_col, write_value, insert_value, Expr, Assign, Value, InList, JsonOp, JsonEditExpr, col_ref, col_of, bin,
    in_list, case_on,
    keys_cond, is_null, reads, reads_col, incoming_of, Join, Clash
};
import ..sql.render.{Rendered, select, insert, update, delete, quote_ident};
import ..sql.tables.{table_sql, table_at, TableAt};
import ..sql.shard.{Prune, shard_of, shard_table, with_map};
import ..sql.plan.{Select, SelectItem};
import sql.{value_of};

// 字段的值 → Value：@Column(.{ .store = .json }) 的写成 JSON 文本、.store = .bytes 的是二进制（null 都是 NULL），别的走 value_of（类型钩子照常）
// 值对象（@Embed）不是一个值：拆成各列由 set_field 写；按字段名找主键、版本的循环会把它实例化，但走不到
fn field_value(E: type, comptime name: []const u8, a: mem.Allocator, x: $T) Value {
    const st = comptime store_of(E, name);
    if (comptime is_embed(E, name)) {
        unreachable;
    } else if (st == .array) {
        const v = if (#type_kind(T) == .optional) (x ?? return .null_) else x;
        return .{ .text = array_text(a, v) };
    } else if (st == .json or st == .bytes) {
        const v = if (#type_kind(T) == .optional) (x ?? return .null_) else x;
        return if (st == .json) .{ .text = json_text(a, v) } else .{ .bytes = v };
    } else {
        return value_of(x);
    }
}

// 一个字段的值写进 Values：值对象（@Embed）拆成它的每个子字段（名字是 字段.子字段），null 的值对象每列都是 NULL；别的照 field_value
fn set_field(E: type, v: *Values, comptime name: []const u8, a: mem.Allocator, x: $T) void {
    if (comptime is_embed(E, name)) return set_embed(EmbedOf(FieldType(E, name)), v, name, a, x);
    v.set(name, field_value(E, name, a, x));
}

// D 是值对象声明的类型，x 是给的值：D 自己（可空的 null 是每列都 NULL），或者只写了几个子字段的匿名结构体
// （按条件改：`.set(.{ .home = .{ .zip = "75002" } })` 只改 zip，别的子字段不动；里面的值对象一样：`.home = .{ .geo = .{ .lat = 1 } }`）。子字段的存法（JSON、二进制）照 D 上写的，
// 写了 D 没有的子字段是编译错误。对任何类型都成立（见 meta.embed_width）：不是结构体的照一列写
fn set_embed(D: type, v: *Values, comptime name: []const u8, a: mem.Allocator, x: $T) void {
    if (comptime #type_kind(D) == .union_) {
        set_variants(v, name, a, x);
    } else if (comptime #type_kind(D) != .struct_) {
        v.set(name, value_of(x));
    } else if (comptime #type_kind(T) == .optional) {
        if (x) |y| return set_embed(D, v, name, a, y);
        null_under(v, name);
    } else if (comptime #type_kind(T) == .struct_) {
        comptime {
            for sf in #fields(T) {
                if (!#has_field(D, sf.name)) #compile_error("the value object has no such field");
            }
        }
        for sf in #fields(T) { set_sub(D, v, name ++ "." ++ sf.name, sf.name, a, #field(x, sf.name)); }
    } else {
        null_under(v, name); // 字面量 null
    }
}

// 值对象 D 的子字段 sub（在 path 上）：又是值对象的接着拆，别的照 D 上写的存法写一列
fn set_sub(D: type, v: *Values, comptime path: []const u8, comptime sub: []const u8, a: mem.Allocator, x: $T) void {
    if (comptime is_embed(D, sub)) return set_embed(EmbedOf(FieldType(D, sub)), v, path, a, x);
    v.set(path, field_value(D, sub, a, x));
}

// 值对象 name 的每一列（里面的值对象的也算）都写 NULL
fn null_under(v: *Values, name: []const u8) void {
    for *f in v.meta.fields {
        if (f.name.len > name.len and f.name[name.len] == '.' and f.name[0..name.len] == name) v.set(f.name, .null_);
    }
}

// 多态的值对象：标签列写变体的名字，这个变体的各列写载荷，别的变体的各列写 NULL；null 的全是 NULL
fn set_variants(v: *Values, comptime name: []const u8, a: mem.Allocator, x: $T) void {
    if (comptime #type_kind(T) == .optional) {
        if (x) |y| return set_variants(v, name, a, y);
        v.set(name, .null_);
        for f in #fields(EmbedOf(T)) { clear_variant(v, f.type, name, f.name); }
    } else if (comptime #type_kind(T) == .union_) {
        v.set(name, .{ .text = #tag_name(x) });
        for f in #fields(T) {
            if (#tag_name(x) == f.name) {
                if (comptime #type_kind(f.type) == .struct_) set_payload(v, name, f.name, a, #field(x, f.name));
            } else {
                clear_variant(v, f.type, name, f.name);
            }
        }
    }
}

fn set_payload(v: *Values, comptime name: []const u8, comptime variant: []const u8, a: mem.Allocator, x: $P) void {
    for sf in #fields(P) {
        v.set(name ++ "." ++ variant ++ "." ++ sf.name, field_value(P, sf.name, a, #field(x, sf.name)));
    }
}

fn clear_variant(v: *Values, P: type, comptime name: []const u8, comptime variant: []const u8) void {
    if (comptime #type_kind(P) == .struct_) {
        for sf in #fields(P) { v.set(name ++ "." ++ variant ++ "." ++ sf.name, .null_); }
    }
}

fn store_of(E: type, name: []const u8) Store {
    for f in #fields(E) {
        if (f.name == name) {
            if (#attr(f, Column)) |c| return c.store;
        }
    }
    return .default;
}

fn is_json_field(E: type, name: []const u8) bool {
    return store_of(E, name) == .json;
}

// 值写成紧凑的 JSON 文本（std.core.fmt.json 按编译期反射写）
fn json_text(a: mem.Allocator, v: $T) []const u8 {
    var out: RawList(u8) = .{};
    var lw = io.ListWriter{ .list = &out, .a = a };
    json.write(lw.writer(), v) catch #panic("query: writing a JSON column ran out of memory");
    return out.to_owned_slice(a);
}

fn not_given(T: type, v: T) bool {
    switch (#type_kind(T)) {
        .int, .float, .decimal => return v == 0,
        .slice => return v.len == 0,
        .optional => return v == null,
        .struct_ => {
            for f in #fields(T) {
                if (!not_given(f.type, #field(v, f.name))) return false;
            }
            return true;
        },
        else => return false,
    }
}

// 版本列的下一个值：自己定的规则，或者整数的旧值 + 1
fn bumped(T: type, v: T, at: Version) Value {
    if (at.next) |next| return next();
    if (#type_kind(T) == .int) return value_of(v + 1);
    return .null_; // 没有规则的只能是整数（这个函数对每个字段都会实例化：别的类型走不到这里）
}

/// with_version(v) 以后版本列写什么
pub fn next_version(E: type, v: Value) Value {
    for f in #fields(E) {
        if (#attr(f, Version)) |at| {
            if (at.next) |next| return next();
        }
    }
    return if (v == .int) .{ .int = v.int + 1 } else .null_;
}

// 按条件改时 ORM 自己会写的列（按主键改的在 update_values）：@OnUpdate、自己定规则的版本写进 v；整数的版本是 列 + 1（每行各加各的），另给出来。
// given 是这次明确写的字段，照给的
fn own_columns(
    E: type, a: mem.Allocator, meta: *const Meta, v: *Values, given: []const []const u8, alias: []const u8, w: WriteCtx
) ?Assign {
    var bump: ?Assign = null;
    for f in #fields(E) {
        if (given.contains(f.name)) continue;
        if (#attr(f, OnUpdate)) |ou| v.set(f.name, ou.by());
        if (#attr(f, Version)) |at| {
            if (w.version_to != null or w.ignore_version) continue; // with_version：finish_values 写
            if (at.next) |next| {
                v.set(f.name, next());
            } else {
                const c = (meta.field(f.name) ?? continue).column;
                bump = .{ .column = c, .value = bin(a, .add, col_of(alias, c), .{ .lit = .{ .int = 1 } }) };
            }
        }
    }
    return bump;
}

// SET 的列：given 的那些以外，ORM 自己会写的和拦截器补的
fn push_own_sets(
    E: type, a: mem.Allocator, meta: *const Meta, sets: *List(Assign), given: []const []const u8, sel: Select,
    w: WriteCtx
) !void {
    var v = Values.init(a, meta);
    const bump = own_columns(E, a, meta, &v, given, sel.from.alias, w);
    const act = active_of(w);
    act.before_update(&v);
    try finish_values(a, meta, &v, w);
    for vn, i in v.names.items, [0..) {
        if (given.contains(vn)) continue; // 明确写了的为准
        const fm = meta.field(vn) ?? return error.no_such_field;
        sets.push(.{ .column = fm.column, .value = write_value(a, fm, .{ .value = v.values.items[i] }) });
    }
    if (bump) |b| sets.push(b);
}

/// 写入要的：生效的拦截器（会话给；没有时只有内置的 softDelete）、数据密钥（@Encrypted）
pub const WriteCtx = struct {
    ic: ?*const Active = null,
    keys: []const DataKey = &.{},
    seen: ?*List(Values) = null, // 给了就记下写了什么（拦截器处理完、加密之前的明文；WriteEvent.values）
    also: ?Expr = null, // 按行写时除了主键（和版本）再带的条件（still_same）
    ignore_version: bool = false, // 不管 @Version（按主键改的不带版本条件，都不动版本列；对照 easy-query 的 ignoreVersion）
    max_packet: usize = 0, // 一条插入语句大约最多几个字节（0 照方言的）
    given: ?[]const []const u8 = null, // 插入时明确写了的字段（insert(E).value(.{ … })）：写了 0 就是 0；null 是分不出来
    version_to: ?Value = null, // 按条件改的 with_version(v)：版本列写成它（下一个版本）
};

// 记下这份值（明文），再加密
fn finish_values(a: mem.Allocator, meta: *const Meta, v: *Values, w: WriteCtx) !void {
    if (w.version_to) |nv| {
        if (meta.version < 0) return error.no_version_column;
        v.set(meta.fields[meta.version as usize].name, nv);
    }
    if (w.seen) |s| s.push(v.clone());
    try seal_values(a, meta, v, w.keys);
}

fn active_of(w: WriteCtx) Active {
    if (w.ic) |x| return x.*;
    return .{};
}

// @Encrypted 的列：Values 里的明文加密成存进去的文本（没有这把密钥报 key_missing）
fn seal_values(a: mem.Allocator, meta: *const Meta, v: *Values, keys: []const DataKey) !void {
    for n, i in v.names.items, [0..) {
        const fm = meta.field(n) ?? continue;
        if (fm.enc_key.len == 0) continue;
        switch (v.values.items[i]) {
            .null_ => {},
            .text => |t| {
                const key = find_key(keys, fm.enc_key) ?? return error.key_missing;
                v.values.items[i] = .{ .text = if (fm.enc_search) seal_searchable(a, key, enc_ad(a, meta, fm), t)
                    else if (fm.enc_det) seal_det(a, key, enc_ad(a, meta, fm), t)
                    else seal(a, key, enc_ad(a, meta, fm), t) };
            },
            else => return error.encrypted_needs_text,
        }
    }
}

/// insert(E).value(.{ … }) 只写了几个字段的，补成一整行：没写的用实体里的默认值（自增的主键、可空的、有 default 的这些）；必须写的没写是编译错误
pub fn whole_row(T: type, row: $S) T {
    if (S == T) return row;
    if (#type_kind(T) == .optional) return whole_row(#elem(T), row);
    if (#type_kind(T) != .struct_ or #type_kind(S) != .struct_) return row;
    var out: T = undefined;
    for f in #fields(T) {
        if (comptime #has_field(S, f.name)) #field(out, f.name) = whole_row(f.type, #field(row, f.name))
        else if (comptime #has_default(T, f.name)) #field(out, f.name) = f.default
        else if (comptime (filled_in(f) and has_blank(f.type))) #field(out, f.name) = blank(f.type)
        else if (comptime ((#attr(f, Default) != null or #attr(f, DbDefault) != null) and S != T))
            #field(out, f.name) = stand_in(f.type) // 枚举、自己的类型：先占个位，写的时候换成默认的
        else #compile_error("the row doesn't give '" ++ f.name ++ "', and that column has no default");
    }
    return out;
}

// 没写到、写的时候会换成默认值的列先放什么：枚举不一定有值是 0 的成员，放头一个
fn stand_in(T: type) T {
    if (comptime #type_kind(T) == .enum_) return #fields(T)[0].value as T;
    return #zero(T);
}

// 库或者 ORM 会填的列：直接写 struct 的实体没给字段默认值，也可以不写
fn filled_in(comptime f: #StructField) bool {
    return #attr(f, Auto) != null
        or #attr(f, Default) != null
        or #attr(f, DbDefault) != null
        or #attr(f, Version) != null
        or #attr(f, SoftDelete) != null
        or #attr(f, OnUpdate) != null
        or #attr(f, Generated) != null;
}

/// 写了哪几个字段；整个的 E 分不出来，是 null
pub fn given_fields(E: type, S: type) ?[]const []const u8 {
    return if (S == E) null else comptime names_in(S);
}

fn names_in(S: type) []const []const u8 {
    var names: [#fields(S).len][]const u8 = undefined;
    for f, i in #fields(S), [0..) { names[i] = f.name; }
    const all = names;
    return &all;
}

// 一行要写的值：@Auto 以外的字段（@Default 补上；with_pk 时主键即使是 @Auto 也写），交给 before_insert，再加密
fn insert_values(E: type, a: mem.Allocator, meta: *const Meta, row: E, w: WriteCtx, with_pk: bool) !Values {
    var v = Values.init(a, meta);
    for f in #fields(E) {
        var is_pk = false;
        for name in meta.pk { if (name == f.name) is_pk = true; }
        const made_here = #attr(f, Auto) != null and #attr(f, InsertSql) == null; // 库自己生成的；写了 insert_sql 的由我们写
        if ((!made_here and #attr(f, Generated) == null) or (with_pk and is_pk)) { // 生成列由数据库算，不写
            const x = #field(row, f.name);
            if (if (w.given) |names| !names.contains(f.name) else not_given(f.type, x)) { // 没给值：@Default 的函数、自己定规则的版本的第一个
                if (#attr(f, Default)) |dflt| {
                    v.set(f.name, dflt.by());
                    continue;
                }
                if (w.given != null and #attr(f, DbDefault) != null) { // 明知道没写：让库用它自己的默认值
                    v.set(f.name, .null_);
                    continue;
                }
                if (#attr(f, Version)) |at| {
                    if (at.next) |next| {
                        v.set(f.name, next());
                        continue;
                    }
                }
            }
            set_field(E, &v, f.name, a, x);
        }
    }
    const act = active_of(w);
    act.before_insert(&v);
    try finish_values(a, meta, &v, w);
    return v;
}

// 分了表的：几行按分片键（补完默认值以后的）落在的表分组，各带自己的对照表；没分的是一组
const TableRows = struct { vs: []const Values, w: WriteCtx };

fn by_table(a: mem.Allocator, meta: *const Meta, vs: []const Values, w: WriteCtx) ![]const TableRows {
    const at = table_at(active_of(w).tables, meta.table);
    const s = shard_of(meta, at) ?? return mem.dupe(a, TableRows, &.{.{ .vs, .w }});
    const names = mem.alloc(a, []const u8, vs.len);
    for v, i in vs, [0..) { names[i] = try shard_table(a, s, at.name, v.get(s.key) ?? .null_); }
    var out = List(TableRows).init(a);
    for n, i in names, [0..) {
        if (seen_before(names, i)) continue;
        var own = List(Values).init(a);
        for v, k in vs, [0..) { if (names[k] == n) own.push(v); }
        out.push(.{ .vs = own.to_owned_slice(), .w = on_table(a, w, meta, n) });
    }
    return out.to_owned_slice();
}

fn seen_before(names: []const []const u8, i: usize) bool {
    for n in names[0..i] { if (n == names[i]) return true; }
    return false;
}

// 这条语句里实体的表写成 name
fn on_table(a: mem.Allocator, w: WriteCtx, meta: *const Meta, name: []const u8) WriteCtx {
    const act = mem.create(a, Active);
    act.* = active_of(w);
    act.tables = with_map(a, act.tables, meta.table, name);
    var out = w;
    out.ic = act;
    return out;
}

// 分了表的：row 在哪张表（分片键从行里取）；没分的原样
fn row_ctx(E: type, a: mem.Allocator, w: WriteCtx, row: E) !WriteCtx {
    const meta = MetaOf(E).get();
    const at = table_at(active_of(w).tables, meta.table);
    const s = shard_of(meta, at) ?? return w;
    for f in #fields(E) {
        if (f.name == s.key)
            return on_table(a, w, meta, try shard_table(a, s, at.name, field_value(E, f.name, a, #field(row, f.name))));
    }
    return error.bad_shard_key;
}

/// 按条件写：分了表的按条件裁剪，一张表一条（from 点名那一张；条件里的子查询照常读全部的表）；没分的就是 sel
pub fn split_where(a: mem.Allocator, sel: Select, w: WriteCtx) []const Select {
    const one = mem.dupe(a, Select, &.{sel});
    const m = sel.from.of ?? return one;
    var at = table_at(active_of(w).tables, sel.from.name);
    if (sel.from.at) |x| at = at.over(x.*);
    const s = shard_of(m, at) ?? return one;
    var p = Prune.init(a, m, s, sel.from.alias, sel.bound);
    if (sel.where) |c| p.see(a, c);
    var out = List(Select).init(a);
    for name in p.tables(a, at.name) {
        var x = sel;
        x.from.at = &mem.dupe(a, TableAt, &.{at.over(.{ .name })})[0];
        out.push(x);
    }
    return out.to_owned_slice();
}

const InsertRows = struct { columns: []const []const u8, names: []const []const u8, rows: []const []const Expr };

// 几行的值 → INSERT 的列和值：列按第一行的顺序（拦截器补的列也在里面），后面的行按名字取，没有的写 NULL；
// 列在库里有默认值（db_default）而值是 null 的，用库里的默认值（要真的存 NULL：插入以后再改）
fn insert_rows(a: mem.Allocator, meta: *const Meta, vs: []const Values) !InsertRows {
    var columns = List([]const u8).init(a);
    for n in vs[0].names.items { columns.push((meta.field(n) ?? return error.no_such_field).column); }
    var out = List([]const Expr).init(a);
    for v in vs {
        var vals = List(Expr).init(a);
        for n in vs[0].names.items {
            const x = v.get(n) ?? .null_;
            const fm = meta.field(n) ?? return error.no_such_field;
            vals.push(if (x == .null_ and fm.db_default) .db_default else insert_value(a, fm, .{ .value = x }));
        }
        out.push(vals.to_owned_slice());
    }
    return .{ .columns = columns.to_owned_slice(), .names = vs[0].names.items, .rows = out.to_owned_slice() };
}

/// INSERT：每行一个值列表；`@Auto` 的字段不写。一条语句放不下（参数个数超过方言的上限）时拆成几条
pub fn insert_stmts(E: type, a: mem.Allocator, d: Dialect, rows: []const E, w: WriteCtx = .{}) ![]Rendered {
    const meta = MetaOf(E).get();
    if (rows.len == 0) return &.{};
    var vs = List(Values).init(a);
    defer vs.deinit();
    for row in rows { vs.push(try insert_values(E, a, meta, row, w, false)); }
    var out = List(Rendered).init(a);
    for g in try by_table(a, meta, vs.items, w) {
        const ir = try insert_rows(a, meta, g.vs);
        out.append_slice(try insert(a, d, .{
            .table = meta.table,
            .columns = ir.columns,
            .rows = ir.rows,
            .ic = g.w.ic,
            .max_packet = w.max_packet
        }));
    }
    return out.to_owned_slice();
}

/// INSERT INTO E (列…) SELECT …（对照 easy-query 的 queryable.select(…).into）：names 是查询选的字段（实体里的同名字段）。
/// 拦截器的 before_insert 照常：它写的列（租户）成了每行一样的值，查询也选了那一列时以它为准，fill 的只在查询没选时补。
/// 加密的列不行（值不经过程序，没法加密）；@Default、版本这些要写的在 select 里写明
pub fn insert_select_stmt(
    E: type, a: mem.Allocator, d: Dialect, names: []const []const u8, sel: Select, w: WriteCtx
) !Rendered {
    const meta = MetaOf(E).get();
    if (sel.items.len != names.len) return error.derived_columns_mismatch;
    var v = Values.init(a, meta);
    const from_query = "\x00"; // 占位：这一列的值从查询来
    for n, i in names, [0..) {
        const fm = meta.field(n) ?? return error.no_such_field;
        if (fm.enc_key.len != 0 or sel.items[i].enc != null) return error.encrypted_insert_select;
        v.set(n, .{ .text = from_query });
    }
    const act = active_of(w);
    act.before_insert(&v);
    var columns = List([]const u8).init(a);
    defer columns.deinit();
    var items = List(SelectItem).init(a);
    for n, i in v.names.items, [0..) {
        const fm = meta.field(n) ?? return error.no_such_field;
        const x = v.values.items[i];
        if (x == .text and x.text.ptr == from_query.ptr) {
            for s, k in names, [0..) { if (s == n) items.push(.{ .expr = insert_value(a, fm, sel.items[k].expr) }); }
        } else {
            if (fm.enc_key.len != 0) return error.encrypted_insert_select;
            items.push(.{ .expr = insert_value(a, fm, .{ .value = x }) });
        }
        columns.push(fm.column);
    }
    var from = sel;
    from.items = items.to_owned_slice();
    from.auto_alias = true;
    from.ic = w.ic;
    from.keys = w.keys;
    const r = try select(a, d, from);
    var head = List(u8).init(a);
    head.append_slice("INSERT INTO ");
    head.append_slice(table_sql(a, d, act.table(meta.table)));
    head.append_slice(" (");
    for c, i in columns.items, [0..) {
        if (i != 0) head.append_slice(", ");
        head.append_slice(quote_ident(a, d, c));
    }
    head.append_slice(") ");
    head.append_slice(r.sql);
    return .{ .sql = head.to_owned_slice(), .params = r.params };
}

/// upsert 的选项（对照 easy-query-ts 的 onConflict().merge() / ignore()、merge 的 onlyIf）
pub const UpsertOptions = struct {
    /// 冲突时改哪些字段（字段名）；空是主键、@Auto 以外的全部
    merge: []const []const u8 = &.{},
    /// 冲突就什么也不做（不改）。返回的行数：SQLite、PG 不算撞上的；MySQL 撞上的也算 1 行（按找到的行数，不用 INSERT IGNORE：它连截断、外键的错误也吞掉）
    ignore: bool = false,
    /// 按哪些字段判断冲突（要有唯一约束）；空是主键。MySQL 的 ON DUPLICATE KEY 按所有唯一键，这一项不用
    conflict: []const []const u8 = &.{},
    /// 新行的这个字段比现有的大才改（版本号、时间戳）：SQLite / PG 是 DO UPDATE … WHERE 表.列 < excluded.列，
    /// MySQL 没有带条件的 upsert，每一列写成 IF(表.列 < new.列, new.c, c)，判断的那一列最后赋值
    only_if_newer: []const u8 = "",
};

/// 撞上时照式子改（on_conflict 后面写了 where / select）：names 是 select 的字段名（要改的字段），空的是照 UpsertOptions 改；
/// sel 是那条查询的计划：表就是要写的表，条件不满足的不改
pub const UpsertSets = struct { names: []const []const u8, sel: Select };

/// UPSERT：INSERT 加冲突子句——主键（或 opts.conflict）已经有这一行就改成这一行的值（除主键和 `@Auto` 的字段，或者 opts.merge 的那些）。
/// 和 insert 不同，主键由调用的人给（`@Auto` 的主键也写进去；opts.conflict 是别的唯一列时照 insert，不写）；没有可改的列、opts.ignore 时冲突就什么也不做。
/// 拦截器的 before_insert 照常；冲突时的更新不带拦截器的条件
pub fn upsert_stmts(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    rows: []const E,
    w: WriteCtx = .{},
    opts: UpsertOptions = .{},
    how: ?UpsertSets = null
) ![]Rendered {
    const meta = MetaOf(E).get();
    if (meta.pk.len == 0) return error.no_primary_key;
    if (rows.len == 0) return &.{};
    var vs = List(Values).init(a);
    defer vs.deinit();
    // 照主键判断撞上的，主键由调用的人给；照别的唯一列判断的，@Auto 的主键同平常的插入，交给库生成
    var by_pk = opts.conflict.len == 0;
    for name in meta.pk { by_pk = by_pk or opts.conflict.contains(name); }
    for row in rows { vs.push(try insert_values(E, a, meta, row, w, by_pk)); }
    var out = List(Rendered).init(a);
    for g in try by_table(a, meta, vs.items, w) { out.append_slice(try upsert_group(E, a, d, g.vs, g.w, opts, how)); }
    return out.to_owned_slice();
}

fn upsert_group(
    E: type, a: mem.Allocator, d: Dialect, vs: []const Values, w: WriteCtx, opts: UpsertOptions, how: ?UpsertSets
) ![]Rendered {
    const meta = MetaOf(E).get();
    const ir = try insert_rows(a, meta, vs);
    const alias = if (how) |h| h.sel.from.alias else "t0"; // 式子里已有的那一行
    const newer: []const u8 = if (opts.only_if_newer.len != 0) (meta.field(opts.only_if_newer)
        ?? return error.no_such_field).column
        else "";
    var sets = List(Assign).init(a);
    if (how != null and how.names.len != 0) {
        if (opts.merge.len != 0 or opts.ignore or newer.len != 0) return error.on_conflict_says_it_twice; // 改什么写在 select 里、什么时候改写在 where 里
        if (how.names.len != how.sel.items.len) return error.update_set_columns_mismatch;
        for n, i in how.names, [0..) {
            const fm = meta.field(n) ?? return error.no_such_field;
            if (fm.enc_key.len != 0) return error.update_set_encrypted;
            sets.push(.{ .column = fm.column, .value = write_value(a, fm, how.sel.items[i].expr), .scale = fm.scale });
        }
        try push_own_sets(E, a, meta, &sets, how.names, how.sel, w);
    } else if (!opts.ignore) {
        if (opts.merge.len != 0) {
            for n in opts.merge {
                sets.push(as_incoming(a, alias, (meta.field(n) ?? return error.no_such_field).column));
            }
        } else {
            for n, i in ir.names, [0..) { // 主键和 @Auto 以外的
                var auto = meta.pk.contains(n);
                for f in #fields(E) {
                    if (f.name == n and (#attr(f, Auto) != null or #attr(f, Generated) != null)) auto = true;
                }
                if (!auto) sets.push(as_incoming(a, alias, ir.columns[i]));
            }
        }
    }
    var where: ?Expr = if (how) |h| without_hooks(a, h.sel.where) else null; // 冲突时的更新不带拦截器的条件
    if (newer.len != 0) {
        const now = col_of(alias, newer);
        const later = bin(a, .lt, now, incoming_of(a, now));
        where = if (where) |x| bin(a, .and_, x, later) else later;
    }
    if (how) |h| {
        if (h.sel.joins.len != 0
                or h.sel.order.len != 0
                or h.sel.limit != null
                or h.sel.offset != null
                or h.sel.group.len != 0)
            return error.on_conflict_sees_one_row;
    }
    if (d.conflict == .on_duplicate_key) if (where) |x| try judged_last(&sets, x, alias);
    var target = List([]const u8).init(a);
    for name in if (opts.conflict.len != 0) opts.conflict else meta.pk {
        target.push((meta.field(name) ?? return error.no_such_field).column);
    }
    const none = Select{ .items = &.{}, .from = .{ .name = meta.table } };
    const from = if (how) |*h| &h.sel else &none;
    return insert(a, d, .{
        .table = meta.table,
        .columns = ir.columns,
        .rows = ir.rows,
        .ic = w.ic,
        .max_packet = w.max_packet,
        .clash = &Clash{
            .alias, .target = target.to_owned_slice(), .sets = sets.to_owned_slice(), .where,
            .bound = from.bound, .subs = from.subs, .slots = from.slots
        }
    });
}

// 这一列改成要插入的那一行里的
fn as_incoming(a: mem.Allocator, alias: []const u8, column: []const u8) Assign {
    return .{ .column, .value = incoming_of(a, col_of(alias, column)) };
}

// 去掉拦截器的占位（软删除、租户的条件），别的照旧；全是占位的是 null
fn without_hooks(a: mem.Allocator, e0: ?Expr) ?Expr {
    const e = e0 ?? return null;
    if (e == .hook) return null;
    if (e != .bin or e.bin.op != .and_) return e;
    const l = without_hooks(a, e.bin.lhs) ?? return without_hooks(a, e.bin.rhs);
    const r = without_hooks(a, e.bin.rhs) ?? return l;
    return bin(a, .and_, l, r);
}

// MySQL 没有带条件的 upsert，一列一列地判，从左往右赋值：条件看的那一列放在最后，判前面几列时它还是旧值。看了两列都要改的，怎么排都不对
fn judged_last(sets: *List(Assign), where: Expr, alias: []const u8) !void {
    var last: ?usize = null;
    for s, i in sets.items, [0..) {
        if (!reads_col(where, alias, s.column)) continue;
        if (last != null) return error.on_conflict_reads_what_it_sets;
        last = i;
    }
    sets.push(sets.remove(last ?? return));
}

/// 按条件批量删除：条件取一个查询的 where（选什么无所谓，只用 where）；查询里有 join 就不行
/// 条件里可以有导航（连表放进主键 IN 的子查询里）；分组的不行（error.delete_needs_a_single_table）。sel 是 Query.plan 给的（条件里带着拦截器的占位）
pub fn delete_where_stmt(a: mem.Allocator, d: Dialect, meta: *const Meta, sel: Select, w: WriteCtx = .{}) !Rendered {
    if (sel.group.len != 0) return error.delete_needs_a_single_table;
    return delete(a, d, .{
        .table = sel.from,
        .where = try bulk_where(a, meta, sel),
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots,
        .ic = w.ic ?? bare(a, sel)
    });
}

/// 按条件删除（db.from(E).where(…).delete()）：实体有 @SoftDelete（而且软删除这个拦截器开着）时同按主键删一样改成更新——标记列写成已删除、
/// @Version 的列加一，拦截器的 delete_as 补的列也写；不然是 DELETE。条件取查询的 where（带 order_by / take 时只动排在前面的）
pub fn delete_where_plan(E: type, a: mem.Allocator, d: Dialect, sel: Select, w: WriteCtx = .{}) !Deleted {
    if (sel.group.len != 0) return error.delete_needs_a_single_table;
    const meta = MetaOf(E).get();
    const act = active_of(w);
    var v = Values.init(a, meta);
    if (meta.soft_delete >= 0 and act.soft_delete_on()) {
        for f in #fields(E) {
            if (#attr(f, SoftDelete) != null) v.set(f.name, deleted_value(f.type));
        }
    }
    act.delete_as(&v);
    const ic = w.ic ?? bare(a, sel);
    if (v.len() == 0)
        return .{
            .r = try delete(a, d, .{
                .table = sel.from,
                .where = try bulk_where(a, meta, sel),
                .bound = sel.bound,
                .subs = sel.subs,
                .slots = sel.slots,
                .ic
            }),
            .soft = false
        };
    try finish_values(a, meta, &v, w);
    var sets = List(Assign).init(a);
    sets.append_slice(try assigns_of(a, meta, &v));
    if (meta.version >= 0) { // 版本列照常加一：读过这些行的人按旧版本改会对不上
        const vcol = meta.fields[meta.version as usize].column;
        sets.push(.{ .column = vcol, .value = bin(a, .add, col_of(sel.from.alias, vcol), .{ .lit = .{ .int = 1 } }) });
    }
    return .{
        .r = try update(a, d, .{
            .table = sel.from,
            .sets = sets.to_owned_slice(),
            .where = try bulk_where(a, meta, sel),
            .bound = sel.bound,
            .subs = sel.subs,
            .slots = sel.slots,
            .ic
        }),
        .soft = true
    };
}

// 按条件删、改的条件：查询带了 order_by / take / skip 时只动排在前面的那几行——
// `主键 IN (SELECT k FROM (SELECT 主键 AS k … ORDER BY … LIMIT n) x)`：各家都认的写法
// （PostgreSQL 的 DELETE 没有 LIMIT；MySQL 不许 IN 子查询里有 LIMIT、也不许直接读正在改的表，套一层派生表就行）
// 条件里有导航（多对一的 LEFT JOIN、显式 join）时同样：连表放进子查询里，外面按主键改（UPDATE / DELETE 本身不带 JOIN，三家写法不一样）
fn bulk_where(a: mem.Allocator, meta: *const Meta, sel: Select) !?Expr {
    if (sel.from.sub != null or sel.from.cte != null) return error.not_a_table; // 取好的一段、分好组的：不是表里的行
    if (sel.limit == null and sel.offset == null and sel.order.len == 0 and sel.joins.len == 0) return sel.where;
    if (meta.pk.len != 1) return error.limited_write_needs_single_pk;
    const pk = (meta.field(meta.pk[0]) ?? return error.no_primary_key).column;
    const inner = mem.create(a, Select);
    inner.* = .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = col_of(sel.from.alias, pk), .alias = "k" }}),
        .from = sel.from,
        .joins = sel.joins,
        .where = sel.where,
        .order = sel.order,
        .limit = sel.limit,
        .offset = sel.offset,
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots
    };
    const outer = mem.create(a, Select);
    outer.* = .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = col_of("x", "k"), .alias = "k" }}),
        .from = .{ .name = "", .alias = "x", .sub = inner },
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots
    };
    const l = mem.create(a, InList);
    l.* = .{ .expr = col_of(sel.from.alias, pk), .items = &.{}, .sel = outer };
    return .{ .in_list = l };
}

/// 改 JSON 列的一处（update_json）：路径是几段键（只认字母、数字、下划线），值写成 JSON（字符串、数字、结构体都按 JSON 写进去）
pub const JsonEdit = struct {
    op: JsonOp,
    path: []const []const u8,
    value: []const u8 = "", // JSON 文本

    /// 路径上换成 v（没有就加上）
    pub fn set(a: mem.Allocator, path: []const []const u8, v: $T) JsonEdit {
        return .{ .op = .set, .path, .value = json_text(a, v) };
    }

    /// 路径上的数组后面加一个 v
    pub fn append(a: mem.Allocator, path: []const []const u8, v: $T) JsonEdit {
        return .{ .op = .append, .path, .value = json_text(a, v) };
    }

    /// 把对象 v 合并进路径上的对象（路径空是整个文档）：同名的键换成 v 的。嵌套的对象 SQLite / MySQL 递归合并（RFC 7396 的 merge patch），
    /// PostgreSQL 的 || 只合并一层——只合并一层的对象三家一样
    pub fn merge(a: mem.Allocator, path: []const []const u8, v: $T) JsonEdit {
        return .{ .op = .merge, .path, .value = json_text(a, v) };
    }

    /// 删掉路径上的成员
    pub fn remove(path: []const []const u8) JsonEdit {
        return .{ .op = .remove, .path };
    }
};

/// 按条件改 JSON 列 field 的几处（一条 UPDATE：编辑一层层套在列上）；条件取一个查询的 where（同 update_where）
pub fn update_json_stmt(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    comptime field: []const u8,
    edits: []const JsonEdit,
    sel: Select,
    w: WriteCtx = .{}
) !Rendered {
    comptime {
        if (!is_json_field(E, field))
            #compile_error("update_json: the field must be a JSON column (@Column(.{ .store = .json }))");
    }
    if (sel.group.len != 0) return error.update_needs_a_single_table;
    if (edits.len == 0) return error.nothing_to_update;
    const meta = MetaOf(E).get();
    const c = (meta.field(field) ?? return error.no_such_field).column;
    var e: Expr = col_of(sel.from.alias, c);
    for ed in edits {
        const j = mem.create(a, JsonEditExpr);
        j.* = .{ .base = e, .op = ed.op, .path = ed.path, .value = ed.value };
        e = .{ .json_edit = j };
    }
    var sets = List(Assign).init(a);
    sets.push(.{ .column = c, .value = e });
    try push_own_sets(E, a, meta, &sets, &.{field}, sel, w);
    return update(a, d, .{
        .table = sel.from,
        .sets = sets.to_owned_slice(),
        .where = try bulk_where(a, meta, sel),
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots,
        .ic = w.ic ?? bare(a, sel)
    });
}

/// 按主键只改 fields 这几个字段（对照 easy-query-ts 按策略挑列写）：别的列不动；@Version 的照常加一、带旧版本的条件，@OnUpdate 的照常写；
/// 交给拦截器的 before_update（它补的列也写）
pub fn update_only_stmt(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    row: E,
    comptime fields: []const []const u8,
    w: WriteCtx = .{}
) !Rendered {
    comptime {
        for n in fields {
            var found = false;
            for f in #fields(E) {
                if (f.name == n) found = true;
            }
            if (!found) #compile_error("update_only: the entity has no such field");
        }
    }
    return update_fields_stmt(E, a, d, row, fields, w);
}

/// 同 update_only_stmt，要改的字段是运行时的名字（changes 算出来的）
pub fn update_fields_stmt(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    row: E,
    fields: []const []const u8,
    w: WriteCtx = .{}
) !Rendered {
    const meta = MetaOf(E).get();
    var v = Values.init(a, meta);
    for f in #fields(E) {
        var picked = false;
        for n in fields { if (n == f.name) picked = true; }
        const x = #field(row, f.name);
        if (#attr(f, Version)) |at| {
            v.set(f.name, bumped(f.type, x, at));
        } else if (#attr(f, OnUpdate)) |ou| {
            v.set(f.name, ou.by());
        } else if (picked) {
            set_field(E, &v, f.name, a, x);
        }
    }
    const act = active_of(w);
    act.before_update(&v);
    try finish_values(a, meta, &v, w);
    return update(a, d, .{
        .table = .{ .name = meta.table, .of = meta },
        .sets = try assigns_of(a, meta, &v),
        .where = try row_where(E, a, row, w),
        .ic = (try row_ctx(E, a, w, row)).ic
    });
}

/// 两行之间变了的字段（对照 easy-query 的 changes(before, after)）：按值比（文本比内容、结构体 / 可空 / 切片逐个比）；
/// 主键、版本列不算（版本按 before 的定位、写下一个）；主键变了报 primary_key_changed
pub fn changed_fields(E: type, a: mem.Allocator, before: E, after: E) ![]const []const u8 {
    var out = List([]const u8).init(a);
    for f in #fields(E) {
        const same = deep_eq(f.type, #field(before, f.name), #field(after, f.name));
        if (#attr(f, Pk) != null) {
            if (!same) return error.primary_key_changed;
        } else if (#attr(f, Version) == null and !same) {
            out.push(f.name);
        }
    }
    return out.to_owned_slice();
}

/// 这一行里空的（nulls）或者不空的字段（对照 easy-query-ts 的 columns: 'null' / 'notNull'）；主键和写不了的（@Auto、@InsertOnly、@Generated）、
/// 自己会写的（@Version、@OnUpdate）不算
pub fn fields_by_null(E: type, a: mem.Allocator, row: E, nulls: bool) []const []const u8 {
    var out = List([]const u8).init(a);
    const pk = MetaOf(E).get().pk;
    for f in #fields(E) {
        if (#attr(f, Auto) != null
                or #attr(f, InsertOnly) != null
                or #attr(f, Generated) != null
                or #attr(f, Version) != null
                or #attr(f, OnUpdate) != null)
            continue;
        var empty = false;
        if (#type_kind(f.type) == .optional) empty = #field(row, f.name) == null;
        if (empty == nulls and !pk.contains(f.name)) out.push(f.name);
    }
    return out.to_owned_slice();
}

// 按值相等：文本、切片逐个元素；结构体逐个字段；可空的都空或者都有且相等
fn deep_eq(T: type, x: T, y: T) bool {
    switch (#type_kind(T)) {
        .optional => {
            if (x) |xv| {
                if (y) |yv| return deep_eq(#TypeOf(xv), xv, yv);
                return false;
            }
            return y == null;
        },
        .slice => {
            if (x.len != y.len) return false;
            for e, i in x, [0..) {
                if (!deep_eq(#TypeOf(e), e, y[i])) return false;
            }
            return true;
        },
        .struct_ => {
            for f in #fields(T) {
                if (!deep_eq(f.type, #field(x, f.name), #field(y, f.name))) return false;
            }
            return true;
        },
        .union_ => {
            if (#tag_name(x) != #tag_name(y)) return false;
            for f in #fields(T) {
                if (#tag_name(x) != f.name) continue;
                if (comptime f.type == void) return true
                else return deep_eq(f.type, #field(x, f.name), #field(y, f.name));
            }
            return true;
        },
        else => return x == y,
    }
}

/// 按条件批量 UPDATE：sets 是要改的字段（匿名结构体，字段名要是实体的字段：`.{ .price = Money{ .cents = 0 }, .note = null }`），
/// 条件取一个查询的 where（选什么无所谓；可以有导航）；分组的不行（error.update_needs_a_single_table）。set 交给 before_update
pub fn update_where_stmt(E: type, a: mem.Allocator, d: Dialect, sets: $S, sel: Select, w: WriteCtx = .{}) !Rendered {
    comptime {
        for f in #fields(S) {
            if (!#has_field(E, f.name)) #compile_error("update_where: the entity has no such field");
        }
        if (#fields(S).len == 0) #compile_error("update_where: nothing to set");
    }
    if (sel.group.len != 0) return error.update_needs_a_single_table;
    const meta = MetaOf(E).get();
    var v = Values.init(a, meta);
    for f in #fields(S) { set_field(E, &v, f.name, a, #field(sets, f.name)); }
    const bump = own_columns(E, a, meta, &v, comptime field_names(S), sel.from.alias, w);
    const act = active_of(w);
    act.before_update(&v);
    try finish_values(a, meta, &v, w);
    var assigns = List(Assign).init(a);
    assigns.append_slice(try assigns_of(a, meta, &v));
    if (bump) |b| assigns.push(b);
    return update(a, d, .{
        .table = sel.from,
        .sets = assigns.to_owned_slice(),
        .where = try bulk_where(a, meta, sel),
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots,
        .ic = w.ic ?? bare(a, sel)
    });
}

/// 按条件改、值是表达式（对照 easy-query 的 update().set(u => ({ age: u.age.plus(1) }))）：sel 是 `….where(…).select(|u| => .{ .age = u.age + 1 })` 的计划，
// SET 的值用到了连进来的表（.kind = c.bank.name）：UPDATE 自己不带 JOIN（三家写法不一样），换成一个取值的子查询——
// `(SELECT t1.name FROM (SELECT 1 AS one) o LEFT JOIN bank t1 ON t1.id = t0.bank_id)`。前面垫一行：没连上时式子照样算（b.name ?? "无"）
fn from_relation(a: mem.Allocator, e: Expr, sel: Select) Expr {
    var need = List(Join).init(a);
    var i = sel.joins.len;
    while (i > 0) { // 从后往前：后面的连接用到的前面那几张也要
        i -= 1;
        const j = sel.joins[i];
        var used = reads(e, j.table.alias);
        for *x in need.items { used = used or reads(x.on, j.table.alias); }
        if (used) need.insert(0, j);
    }
    if (need.len() == 0) return e;
    const one = mem.create(a, Select);
    one.* = .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = .{ .lit = .{ .int = 1 } }, .alias = "one" }}),
        .from = .{ .name = "" }
    };
    const q = mem.create(a, Select);
    q.* = .{
        .items = mem.dupe(a, SelectItem, &.{.{ .expr = e }}),
        .from = .{ .name = "", .alias = "o", .sub = one },
        .joins = need.to_owned_slice(),
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots
    };
    return .{ .subquery = q };
}

/// names 是 select 的字段名（要改的字段），值翻成 SET 的表达式（UPDATE t t0 SET age = t0.age + 1 …）；拦截器补的值（@Version、@OnUpdate、before_update 设的）接在后面。
/// 加密的列不能这样改（表达式过不了加密）；值里、条件里都能走多对一的关系（值是取值的子查询，条件照 update_where 放进主键 IN 的子查询）
pub fn update_set_stmt(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    names: []const []const u8,
    sel: Select,
    w: WriteCtx = .{}
) !Rendered {
    if (sel.group.len != 0) return error.update_needs_a_single_table;
    if (names.len != sel.items.len) return error.update_set_columns_mismatch;
    const meta = MetaOf(E).get();
    var sets = List(Assign).init(a);
    for n, i in names, [0..) {
        const fm = meta.field(n) ?? return error.no_such_field;
        if (fm.enc_key.len != 0) return error.update_set_encrypted;
        sets.push(.{
            .column = fm.column, .value = write_value(a, fm, from_relation(a, sel.items[i].expr, sel)),
            .scale = fm.scale
        });
    }
    try push_own_sets(E, a, meta, &sets, names, sel, w);
    return update(a, d, .{
        .table = sel.from,
        .sets = sets.to_owned_slice(),
        .where = try bulk_where(a, meta, sel),
        .bound = sel.bound,
        .subs = sel.subs,
        .slots = sel.slots,
        .ic = w.ic ?? bare(a, sel)
    });
}

// 没有会话时：只有内置的 softDelete，按这条查询自己的开关
fn bare(a: mem.Allocator, sel: Select) *const Active {
    const x = mem.create(a, Active);
    x.* = .{ .toggle = sel.toggle };
    return x;
}

fn assigns_of(a: mem.Allocator, meta: *const Meta, v: *const Values) ![]const Assign {
    if (v.len() == 0) return error.nothing_to_update;
    var out = List(Assign).init(a);
    for n, i in v.names.items, [0..) {
        const fm = meta.field(n) ?? return error.no_such_field;
        out.push(.{ .column = fm.column, .value = write_value(a, fm, .{ .value = v.values.items[i] }) });
    }
    return out.to_owned_slice();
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
            if (f.name == name) v = .{ .value = field_value(E, f.name, a, #field(row, f.name)) };
        }
        const eq = bin(a, .eq, col_ref(m.column), v);
        where = if (where) |w| bin(a, .and_, w, eq) else eq;
    }
    return where.!;
}

// 主键条件，有 @Version 的实体再加一个“版本还是读出来时那个”：update / delete 没更新到行（返回 0）就是别人先改过了；
// 再 AND 上拦截器的占位（tenant 这类：别的租户的同主键行碰不到）
// ctx.ignore_version 时不带版本条件；ctx.also 是使用方另外带的（matching）
fn row_where(E: type, a: mem.Allocator, row: E, ctx: WriteCtx) !Expr {
    var w = try pk_where(E, a, row);
    const meta = MetaOf(E).get();
    if (meta.version >= 0 and !ctx.ignore_version) {
        const vcol = meta.fields[meta.version as usize].column;
        for f in #fields(E) {
            if (#attr(f, Version) != null)
                w = bin(
                    a,
                    .and_,
                    w,
                    bin(a, .eq, col_ref(vcol), .{ .value = field_value(E, f.name, a, #field(row, f.name)) })
                );
        }
    }
    if (ctx.also) |x| w = bin(a, .and_, w, x);
    return bin(a, .and_, w, hook_of(a, meta, ""));
}

/// 这几列还是 old 里的值（null 是 IS NULL）：按行写时除了主键另带的条件
pub fn still_same(E: type, a: mem.Allocator, comptime fields: []const []const u8, old: E) Expr {
    const meta = MetaOf(E).get();
    var out: ?Expr = null;
    for f in #fields(E) {
        if (comptime (!fields.contains(f.name))) continue;
        if (comptime (#attr(f, Encrypted) != null))
            #compile_error("matching: '" ++ f.name ++ "' is encrypted; its stored text can't be compared");
        const col = col_ref((meta.field(f.name) ?? continue).column);
        const v = field_value(E, f.name, a, #field(old, f.name));
        const one = if (v is .null_) is_null(a, col) else bin(a, .eq, col, .{ .value = v });
        out = if (out) |w| bin(a, .and_, w, one) else one;
    }
    return out.!;
}

/// UPDATE：除主键、`@Auto`、`@InsertOnly` 的字段都写成这一行的值；`@OnUpdate(.{ .by = f })` 的字段写 f() 的值，`@Version` 的字段写旧值 + 1；
/// 再交给 before_update。按主键定位（有 `@Version` 的再带上旧的版本：返回的影响行数是 0 就是别人先改过了）
pub fn update_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, w: WriteCtx = .{}) !Rendered {
    const meta = MetaOf(E).get();
    var v = try update_values(E, a, meta, row, w);
    return update(a, d, .{
        .table = .{ .name = meta.table, .of = meta },
        .sets = try assigns_of(a, meta, &v),
        .where = try row_where(E, a, row, w),
        .ic = (try row_ctx(E, a, w, row)).ic
    });
}

// 按主键改一行要写的值：主键、@Auto、@InsertOnly 以外的字段（@Version 写旧值 + 1、@OnUpdate 写函数的值），交给 before_update，再加密
fn update_values(E: type, a: mem.Allocator, meta: *const Meta, row: E, w: WriteCtx) !Values {
    var v = Values.init(a, meta);
    for f in #fields(E) {
        var is_pk = false;
        for name in meta.pk { if (name == f.name) is_pk = true; }
        if (!is_pk and #attr(f, Auto) == null and #attr(f, InsertOnly) == null and #attr(f, Generated) == null) {
            const x = #field(row, f.name);
            if (#attr(f, Version)) |at| {
                if (!w.ignore_version) v.set(f.name, bumped(f.type, x, at)); // 不管版本时版本列不动
            } else if (#attr(f, OnUpdate)) |ou| {
                v.set(f.name, ou.by());
            } else {
                set_field(E, &v, f.name, a, x);
            }
        }
    }
    const act = active_of(w);
    act.before_update(&v);
    try finish_values(a, meta, &v, w);
    return v;
}

/// 按主键批量 UPDATE（对照 easy-query-ts 的批量更新：同一组要写的列合成一条语句）：
///   UPDATE t SET c = CASE pk WHEN ? THEN ? … ELSE c END, … WHERE pk IN (?, …) AND 拦截器的条件
/// 要写的列一样的行一组（拦截器的 before_update 可能让它们不一样），一组太大（参数超过方言的上限）再拆。
/// 有 @Version 的实体一行一条（每行各自带旧版本、各自看改到没有）；多列主键也一行一条
pub fn update_many_stmts(E: type, a: mem.Allocator, d: Dialect, rows: []const E, w: WriteCtx = .{}) ![]Rendered {
    const meta = MetaOf(E).get();
    var out = List(Rendered).init(a);
    if (rows.len > 0 and shard_of(meta, table_at(active_of(w).tables, meta.table)) != null) { // 分了表的：一张表一组
        const names = mem.alloc(a, []const u8, rows.len);
        for row, i in rows, [0..) { names[i] = table_at(active_of(try row_ctx(E, a, w, row)).tables, meta.table).name; }
        for n, i in names, [0..) {
            if (seen_before(names, i)) continue;
            var own = List(E).init(a);
            defer own.deinit();
            for row, k in rows, [0..) { if (names[k] == n) own.push(row); }
            out.append_slice(try update_many_stmts(E, a, d, own.items, on_table(a, w, meta, n)));
        }
        return out.to_owned_slice();
    }
    if (meta.version >= 0 or meta.pk.len != 1) {
        for row in rows { out.push(try update_stmt(E, a, d, row, w)); }
        return out.to_owned_slice();
    }
    const pk_name = meta.pk[0];
    const pk_col = (meta.field(pk_name) ?? return error.no_primary_key).column;
    // 每行要写的值和它的主键
    const vals = mem.alloc(a, Values, rows.len);
    const keys = mem.alloc(a, Value, rows.len);
    for row, i in rows, [0..) {
        vals[i] = try update_values(E, a, meta, row, w);
        for f in #fields(E) {
            if (f.name == pk_name) keys[i] = field_value(E, f.name, a, #field(row, f.name));
        }
    }
    const done = mem.alloc(a, bool, rows.len);
    for *x in done { x.* = false; }
    for i in [0..rows.len) {
        if (done[i]) continue;
        // 和第 i 行写一样的列的那些行
        var group = List(usize).init(a);
        defer group.deinit();
        for j in [i..rows.len) {
            if (!done[j] and same_names(&vals[i], &vals[j])) {
                group.push(j);
                done[j] = true;
            }
        }
        const names = vals[i].names.items;
        if (names.len == 0) return error.nothing_to_update;
        const per_row = names.len * 2 + 1; // 每行占的参数：每列 WHEN 主键 THEN 值，加 IN 里的主键
        const chunk = ((d.max_params as usize) / per_row).max(1);
        var start: usize = 0;
        while (start < group.items.len) {
            const end = (start + chunk).min(group.items.len);
            const part = group.items[start..end];
            const sets = mem.alloc(a, Assign, names.len);
            for n, k in names, [0..) {
                const whens = mem.alloc(a, Expr, part.len);
                const thens = mem.alloc(a, Expr, part.len);
                for r, m in part, [0..) {
                    whens[m] = .{ .value = keys[r] };
                    thens[m] = write_value(
                        a,
                        meta.field(n) ?? return error.no_such_field,
                        .{ .value = vals[r].values.items[k] }
                    );
                }
                const c = (meta.field(n) ?? return error.no_such_field).column;
                sets[k] = .{ .column = c, .value = case_on(a, col_ref(pk_col), whens, thens, col_ref(c)) };
            }
            const ins = mem.alloc(a, Expr, part.len);
            for r, m in part, [0..) { ins[m] = .{ .value = keys[r] }; }
            const where = bin(a, .and_, in_list(a, col_ref(pk_col), ins, false), hook_of(a, meta, ""));
            out.push(try update(a, d, .{
                .table = .{ .name = meta.table, .of = meta },
                .sets = sets,
                .where = where,
                .ic = w.ic
            }));
            start = end;
        }
    }
    return out.to_owned_slice();
}

// 两份值写的是不是同一组列（同样的先后）
fn same_names(x: *const Values, y: *const Values) bool {
    if (x.names.items.len != y.names.items.len) return false;
    for n, i in x.names.items, [0..) {
        if (n != y.names.items[i]) return false;
    }
    return true;
}

/// 一次 delete 生成的语句，和它是不是改成了 UPDATE（逻辑删除）
pub const Deleted = struct { r: Rendered, soft: bool };

/// DELETE：按这一行的主键（有 `@Version` 的再带上旧的版本）。内置的 softDelete 开着、实体有 `@SoftDelete` 的字段时不真删：改成 UPDATE
/// 把那一列写成“已删除”（bool 写 true，整数写 1）；拦截器的 delete_as 往里放了列的也改成 UPDATE（删除人、删除时间）
pub fn delete_plan(E: type, a: mem.Allocator, d: Dialect, row: E, w: WriteCtx = .{}) !Deleted {
    const meta = MetaOf(E).get();
    const act = active_of(w);
    var v = Values.init(a, meta);
    if (meta.soft_delete >= 0 and act.soft_delete_on()) {
        for f in #fields(E) {
            if (#attr(f, SoftDelete) != null) v.set(f.name, deleted_value(f.type));
            if (#attr(f, Version)) |at| v.set(f.name, bumped(f.type, #field(row, f.name), at));
        }
    }
    act.delete_as(&v);
    if (v.len() == 0)
        return .{
            .r = try delete(a, d, .{
                .table = .{ .name = meta.table, .of = meta },
                .where = try row_where(E, a, row, w),
                .ic = (try row_ctx(E, a, w, row)).ic
            }),
            .soft = false
        };
    try finish_values(a, meta, &v, w);
    return .{
        .r = try update(a, d, .{
            .table = .{ .name = meta.table, .of = meta },
            .sets = try assigns_of(a, meta, &v),
            .where = try row_where(E, a, row, w),
            .ic = (try row_ctx(E, a, w, row)).ic
        }),
        .soft = true
    };
}

/// 按主键（和拦截器的条件）读出这一行现在的样子：所有列，加密的列标上要解密（WriteEvent.before）
pub fn row_select(E: type, a: mem.Allocator, row: E, w: WriteCtx = .{}) !Select {
    const meta = MetaOf(E).get();
    return .{
        .items = entity_items(a, meta),
        .from = .{ .name = meta.table, .of = meta },
        .where = try row_where(E, a, row, w),
        .ic = w.ic
    };
}

/// 按主键读一整行（insert_returning：插进去以后读回库里的默认值、@Default 的值，加密的列解密）；带拦截器的条件
pub fn key_select(E: type, a: mem.Allocator, key: KeyOf(E), w: WriteCtx = .{}) !Select {
    const meta = MetaOf(E).get();
    const rows = mem.dupe(a, []const Value, &.{key_values(E, a, key)});
    const where = bin(a, .and_, keys_cond(a, "", try pk_columns(a, meta), rows), hook_of(a, meta, ""));
    return .{ .items = entity_items(a, meta), .from = .{ .name = meta.table, .of = meta }, .where = where, .ic = w.ic };
}

/// 主键的列名（按主键字段的先后）
pub fn pk_columns(a: mem.Allocator, meta: *const Meta) ![]const []const u8 {
    if (meta.pk.len == 0) return error.no_primary_key;
    const out = mem.alloc(a, []const u8, meta.pk.len);
    for p, i in meta.pk, [0..) { out[i] = (meta.field(p) ?? return error.no_primary_key).column; }
    return out;
}

// 实体的全部列（按字段的先后，解码成 E），加密的列标上要解密
pub fn entity_items(a: mem.Allocator, meta: *const Meta) []const SelectItem {
    var items = List(SelectItem).init(a);
    for *f in meta.fields {
        items.push(.{
            .expr = read_col(a, "", f),
            .enc = if (f.enc_key.len != 0) EncCol{ .key = f.enc_key, .ad = enc_ad(a, meta, f) } else null,
            .json = f.json,
            .array = f.array
        });
    }
    return items.to_owned_slice();
}

/// save 的选项（对照 easy-query-ts 的 db.save(…, { include: { posts: { key, removed } } })）
pub const SaveOptions = struct {
    /// 子行按哪个字段对上库里已有的（业务键）；空是子实体的主键
    key: []const u8 = "",
    /// 库里有、这次列表里没有的子行：keep 留着、delete 删掉（@SoftDelete 照常是逻辑删除）、unlink 把外键写成 NULL（外键要可空）
    removed: Removed = .keep,
    /// 按主键对上的是别的父行的子行：默认不许（自增主键的报 owned_by_another，自己给主键的撞上唯一约束），true 时改归这个父行
    adopt: bool = false,
};

pub const Removed = enum { keep, delete, unlink };

/// save_links 的选项：库里连着、这次列表里没有的目标 keep 留着、delete 断开（删中间表的那一行）
pub const LinkOptions = struct { removed: Removed = .keep };

/// save_links 连上、断开了几个
pub const LinksSaved = struct { added: u64 = 0, removed: u64 = 0 };

/// save 的结果：存好的父行（新插的带上主键）和子行（新插的带上主键、外键都是父行的）
pub fn Saved(P: type, C: type) type {
    return struct { parent: P, children: []C };
}

/// 实体的主键字段名（编译期；没标 @Pk 时是 id）
pub fn pk_field(T: type) []const u8 {
    for f in #fields(T) {
        if (#attr(f, Pk) != null) return f.name;
    }
    return "id";
}

/// UPDATE 子表 SET 外键 = NULL WHERE 主键 = …（save 的 removed = .unlink）；带拦截器的条件
pub fn unlink_stmt(
    E: type,
    a: mem.Allocator,
    d: Dialect,
    comptime fk: []const u8,
    row: E,
    w: WriteCtx = .{}
) !Rendered {
    const meta = MetaOf(E).get();
    const col_name = (meta.field(fk) ?? return error.no_such_field).column;
    const sets = mem.dupe(a, Assign, &.{.{ .column = col_name, .value = .{ .value = .null_ } }});
    return update(a, d, .{
        .table = .{ .name = meta.table, .of = meta },
        .sets = sets,
        .where = try row_where(E, a, row, w),
        .ic = (try row_ctx(E, a, w, row)).ic
    });
}

/// 一行实体的所有字段 → Values（WriteEvent.before）
pub fn values_of(E: type, a: mem.Allocator, row: E) Values {
    var v = Values.init(a, MetaOf(E).get());
    for f in #fields(E) { set_field(E, &v, f.name, a, #field(row, f.name)); }
    return v;
}

pub fn delete_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, w: WriteCtx = .{}) !Rendered {
    return (try delete_plan(E, a, d, row, w)).r;
}

/// 真删：不管 `@SoftDelete`、delete_as（拦截器的条件照常：别的租户的行删不到）
pub fn hard_delete_stmt(E: type, a: mem.Allocator, d: Dialect, row: E, w: WriteCtx = .{}) !Rendered {
    const meta = MetaOf(E).get();
    return delete(a, d, .{
        .table = .{ .name = meta.table, .of = meta },
        .where = try row_where(E, a, row, w),
        .ic = (try row_ctx(E, a, w, row)).ic
    });
}

// “已删除”的值：bool 是 true，整数是 1，时间是现在（UTC）
fn deleted_value(T: type) Value {
    if (T == ?DateTime) return value_of(DateTime.now_utc());
    if (T == ?Date) return value_of(DateTime.now_utc().date());
    if (#type_kind(T) == .bool) return .{ .boolean = true };
    return .{ .int = 1 };
}
