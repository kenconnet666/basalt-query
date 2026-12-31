//*
实体的元数据（表名、列、主键、关系）：在编译期读属性和 relations，造成一份放在只读段里的常量表，运行时的翻译（translate）按名字查它。
    const m = MetaOf(User).meta;       // m.table、m.fields、m.pk、m.rels
关系的目标实体用函数取（`rel.target()`）：两个实体互相引用时常量表不会无限展开。
值对象（`@Embed` 的结构体字段）展开成它的每个字段：fields 里叫 `字段.子字段`（home.city），列是前缀 + 子字段的列（前缀默认 `字段_`：home_city）。
*//

import std.core.mem;
import std.core.time.{Date, DateTime, TimeOfDay};
import std.core.collections.{List};
import sql.{Value, value_of};
import ..sql.shard.{Shard};
import .attrs.{Row as RowShape, SqlFn, SqlConvert, Table, Pk, Column, SoftDelete, Version, Embed, DbDefault, InsertSql};
import .relations.{Kind, Relation};
import .schema.{NoSchema, in_graph};

pub const FieldMeta = struct {
    name: []const u8,
    column: []const u8,
    nullable: bool,
    enc_key: []const u8 = "",
    json: bool = false,
    enc_det: bool = false,
    enc_search: bool = false,
    bytes: bool = false,
    text: bool = false,
    date: bool = false, // Date / DateTime / TimeOfDay（可空的也算）：加减不是数的加减（translate.check_tree）
    db_default: bool = false,
    array: bool = false,
    read: ?SqlFn = null,
    write: ?SqlFn = null,
    insert: ?SqlFn = null,
    scale: ?u32 = null // 定了位数的小数列（digits）：小数点后几位
}; // read / write：@SqlConvert，读写时套的 SQL；insert：@InsertSql，只在插入时套 // db_default：建表时有库里的默认值（插入时值是 null 就用它）；text：值是文本（[]const u8、?[]const u8）；enc_key：@Encrypted 的密钥名（空的不加密）；json：@Column(.{ .store = .json })，存成 JSON 文本；bytes：.store = .bytes，二进制

pub const RelMeta = struct {
    name: []const u8,
    kind: Kind,
    /// 目标实体的元数据
    target: *const fn () *const Meta,
    from: []const []const u8,
    to: []const []const u8,
    through: ?*const fn () *const Meta,
    through_from: []const []const u8,
    through_to: []const []const u8,
    skip_interceptors: []const []const u8 = &.{}, // 沿这个关系读目标表时关掉的拦截器
    order_by: []const []const u8 = &.{}, // one_of_many：按这几个字段排序取第一行
    descending: bool = false,
    path: []const []const u8 = &.{}, // path：沿着这几个关系走到目标
    on: bool = false, // many_on / one_on：只按条件连
    required: bool = false, // INNER JOIN
};

/// 结果行里选出来的整个实体（select 的 .bank = b）：这一行当数据源时，x.bank 就是 meta 说的那个实体（列名带前缀 bank__）
pub const Whole = struct { name: []const u8, meta: *const fn () *const Meta };

pub const Meta = struct {
    name: []const u8 = "", // 实体的类型名（关系上固定的条件按 实体名.关系名 找）
    table: []const u8,
    pk: []const []const u8,
    fields: []const FieldMeta,
    rels: []const RelMeta,
    wholes: []const Whole = &.{},
    // fields 里有没有值对象的字段（名字是 路径.字段）：没有的实体 embedded 不用一个个字段看——翻译查询时每取一次字段都问，
    // 编译期的步数里占过一成多（--comptime-profile 量的）。手工造的 Meta 不写就当有
    embeds: bool = true,
    soft_delete: i32 = -1, // @SoftDelete 的字段（fields 里的下标）；没有是 -1
    soft_null: bool = false, // 它是删除的时间：空的才是没删
    version: i32 = -1, // @Version 的字段（fields 里的下标）；没有是 -1
    shard: ?Shard = null, // 分成几张表的规则（query.table(…).sharding(…)）

    pub fn field(self: *const Meta, name: []const u8) ?*const FieldMeta {
        for *f in self.fields {
            if (f.name == name) return f;
        }
        return null;
    }

    /// 值对象 path 的字段 name（fields 里叫 path.name；不拼字符串，编译期的校验也能用）
    pub fn embedded_field(self: *const Meta, path: []const u8, name: []const u8) ?*const FieldMeta {
        for *f in self.fields {
            if (f.name.len == path.len + 1 + name.len
                    and f.name[path.len] == '.'
                    and f.name[0..path.len] == path
                    and f.name[path.len + 1 ..] == name)
                return f;
        }
        return null;
    }

    /// 值对象 path 里的值对象 name：fields 里有 path.name.… 时给 "path.name"（fields 里那个名字的前一段：不拼字符串，编译期的校验也能用）
    pub fn embedded_in(self: *const Meta, path: []const u8, name: []const u8) ?[]const u8 {
        const n = path.len + 1 + name.len;
        for *f in self.fields {
            if (f.name.len > n
                    and f.name[n] == '.'
                    and f.name[path.len] == '.'
                    and f.name[0..path.len] == path
                    and f.name[path.len + 1 .. n] == name)
                return f.name[0..n];
        }
        return null;
    }

    /// 多态的值对象（带标签的联合）path 的变体 variant 的字段 name（fields 里叫 path.variant.name；不拼字符串）
    pub fn variant_field(self: *const Meta, path: []const u8, variant: []const u8, name: []const u8) ?*const FieldMeta {
        for *f in self.fields {
            if (f.name.len != path.len + variant.len + name.len + 2 or !under(f.name, path, variant)) continue;
            if (f.name[path.len + variant.len + 2 ..] == name) return f;
        }
        return null;
    }

    /// 多态的值对象 path 有没有这个变体（没有字段的变体查不出来：它没有列）
    pub fn has_variant(self: *const Meta, path: []const u8, variant: []const u8) bool {
        for *f in self.fields { if (under(f.name, path, variant)) return true; }
        return false;
    }

    /// name 是值对象（@Embed 的字段）：fields 里有 name.子字段
    pub fn embedded(self: *const Meta, name: []const u8) bool {
        if (!self.embeds) return false;
        for *f in self.fields {
            if (f.name.len > name.len and f.name[name.len] == '.' and f.name[0..name.len] == name) return true;
        }
        return false;
    }

    pub fn whole(self: *const Meta, name: []const u8) ?*const Meta {
        for w in self.wholes { if (w.name == name) return w.meta(); }
        return null;
    }

    pub fn rel(self: *const Meta, name: []const u8) ?*const RelMeta {
        for *r in self.rels {
            if (r.name == name) return r;
        }
        return null;
    }
};

fn any_embedded(fields: []const FieldMeta) bool {
    for *f in fields { if (f.name.index_of(".") != null) return true; }
    return false;
}

/// 实体 E 的元数据，关系读实体上的 relations（没有关系图时；有图的经 MetaIn(G, E)）
pub fn MetaOf(E: type) type {
    return MetaIn(NoSchema, E);
}

/// 实体 E 在关系图 G（query.Schema(…)）下的元数据：列、主键同 MetaOf，关系按 G 的图（导航到的目标也按 G）
pub fn MetaIn(G: type, E: type) type {
    if (#type_kind(E) != .struct_)
        #compile_error("query: a source's rows must be a struct; sort and filter before 'select' picks a single column");
    return struct {
        const n = comptime leaf_count(E);
        const fields_arr: [n]FieldMeta = comptime build_fields(E, n);
        const pk_info: PkInfo(#fields(E).len) = comptime build_pk(E);
        const rels_arr: [comptime rel_count(G, E)]RelMeta = comptime build_rels(G, E);
        const wholes_arr: [comptime whole_count(E)]Whole = comptime build_wholes(G, E);
        pub const meta: Meta = .{
            .name = comptime #type_name(E),
            .table = comptime table_name(E),
            .pk = pk_info.names[0..pk_info.count],
            .fields = fields_arr[0..],
            .embeds = comptime any_embedded(fields_arr[0..]),
            .rels = rels_arr[0..],
            .wholes = wholes_arr[0..],
            .soft_delete = comptime attr_field_index(E, SoftDelete),
            .soft_null = comptime soft_by_time(E),
            .version = comptime attr_field_index(E, Version),
            .shard = comptime shard_rule(E),
        };

        pub fn get() *const Meta {
            return &meta;
        }
    };
}

// 分片键有没有这个字段在 .fields(…) 里查过了
fn shard_rule(E: type) ?Shard {
    if (#attr(E, Table)) |t| return t.shard;
    return null;
}

/// 实体分了表没有（编译期）
pub fn is_sharded(E: type) bool {
    if (#attr(E, Table)) |t| return t.shard != null;
    return false;
}

fn PkInfo(comptime N: usize) type {
    return struct { names: [N][]const u8, count: usize };
}

// 结构体名转蛇形再加 s：User → users、OrderItem → order_items、Category → categorys（要别的在构建链上写 query.table(…)）
fn default_table(comptime name: []const u8) []const u8 {
    comptime var out: []const u8 = "";
    comptime {
        for ch, i in name, [0..) {
            if (ch >= 'A' and ch <= 'Z') {
                if (i != 0) out = out ++ "_";
                const one = [1]u8{ch + 32};
                out = out ++ one[0..];
            } else {
                const one = [1]u8{ch};
                out = out ++ one[0..];
            }
        }
    }
    return out ++ "s";
}

// 带属性 A 的那个字段在 Meta.fields 里的下标（值对象占它的字段数那么多个）；没有是 -1
// 标记列记的是删除的时间；时间列不能是空的就没法说“没删”
fn soft_by_time(E: type) bool {
    for f in #fields(E) {
        if (comptime (#attr(f, SoftDelete) != null)) {
            if (comptime (f.type == DateTime or f.type == Date))
                #compile_error(#type_name(E)
                    ++ "."
                    ++ f.name
                    ++ ": a @SoftDelete time must be optional (?DateTime): null means not deleted");
            return f.type == ?DateTime or f.type == ?Date;
        }
    }
    return false;
}

fn attr_field_index(E: type, A: type) i32 {
    comptime var r: i32 = -1;
    comptime {
        var i: i32 = 0;
        for f in #fields(E) {
            if (#attr(f, A)) |_| r = i;
            i += if (#attr(f, Embed) != null) embed_width(f.type) as i32 else 1;
        }
    }
    return r;
}

// name 是 path.variant.什么
fn under(name: []const u8, path: []const u8, variant: []const u8) bool {
    const n = path.len + variant.len + 1;
    return name.len > n
        and name[path.len] == '.'
        and name[n] == '.'
        and name[0..path.len] == path
        and name[path.len + 1 .. n] == variant;
}

/// 值对象字段的结构体（?Address 的 Address）；多态的是带标签的联合（一列标签，再是每个变体的字段各一列）
pub fn EmbedOf(T: type) type {
    return if (#type_kind(T) == .optional) #elem(T) else T;
}

/// 结构体 Row 的字段 name 的类型（to_map 的键、按字段名挑分支时取字段的类型）
pub fn FieldType(Row: type, comptime name: []const u8) type {
    for f in #fields(Row) {
        if (f.name == name) return f.type;
    }
    #compile_error("the struct has no such field");
}

/// 实体 E 的字段 name 是不是值对象（@Embed）。按字段挑分支时写 `if (comptime is_embed(E, name))`：它只看实例的参数，分支按实例剪掉
/// （直接写 `#attr(f, Embed) != null` 的分支照样要类型检查）
pub fn is_embed(E: type, name: []const u8) bool {
    for f in #fields(E) {
        if (f.name == name) return #attr(f, Embed) != null;
    }
    return false;
}

/// 值对象占几列：它的字段数（字段又是值对象的——写了 @Embed——接着数它的）。对任何类型都成立（不是结构体的是 1）：按字段的属性挑的分支照样要类型检查，
/// 只有按类型参数（`if (comptime …(T))`）分的才按实例剪掉，所以和值对象的结构有关的辅助函数都写成对任何类型都成立的
pub fn embed_width(T: type) usize {
    if (comptime #type_kind(EmbedOf(T)) == .struct_) {
        comptime var n: usize = 0;
        comptime {
            for sf in #fields(EmbedOf(T)) { n += if (#attr(sf, Embed) != null) embed_width(sf.type) else 1; }
        }
        return n;
    } else if (comptime #type_kind(EmbedOf(T)) == .union_) {
        comptime var n: usize = 1;
        comptime {
            for v in #fields(EmbedOf(T)) { n += payload_width(v.type); }
        }
        return n;
    } else {
        return 1;
    }
}

/// 多态的一个变体占几列：载荷是结构体时是它的字段数，没有载荷的 0
pub fn payload_width(P: type) usize {
    if (comptime #type_kind(P) == .struct_) {
        return #fields(P).len;
    } else {
        return 0;
    }
}

// Meta.fields 有几项：值对象是它的字段数，别的一个
fn leaf_count(E: type) usize {
    comptime var n: usize = 0;
    comptime {
        for f in #fields(E) {
            if (#attr(f, Embed) != null) n += embed_width(f.type)
            else if (comptime is_whole(f.type)) n += leaf_count(EmbedOf(f.type))
            else n += 1;
        }
    }
    return n;
}

// 结果行 Row 的字段 name 是整个实体：派生表里它的列叫 name__列。关系、关系上固定的条件都是那个实体的；拦截器里层加过了
fn WholeIn(G: type, Row: type, comptime name: []const u8) type {
    return struct {
        const E = EmbedOf(FieldType(Row, name));
        const n = comptime leaf_count(E);
        const fields_arr: [n]FieldMeta = comptime whole_fields(
            E, n, name, #type_kind(FieldType(Row, name)) == .optional
        );
        const M = MetaIn(G, E);
        pub const meta: Meta = .{
            .name = comptime #type_name(E),
            .table = comptime table_name(E),
            .pk = M.meta.pk,
            .fields = fields_arr[0..],
            .embeds = comptime any_embedded(fields_arr[0..]),
            .rels = M.meta.rels,
        };

        pub fn get() *const Meta {
            return &meta;
        }
    };
}

fn whole_fields(E: type, comptime n: usize, comptime name: []const u8, comptime nullable: bool) [n]FieldMeta {
    comptime var fs = build_fields(E, n);
    comptime {
        for i in [0..n) {
            fs[i].column = name ++ "__" ++ fs[i].column;
            fs[i].nullable = fs[i].nullable or nullable;
            fs[i].db_default = false;
            fs[i].read = null; // 库里的转换里层做过了
            fs[i].write = null;
        }
    }
    return fs;
}

fn whole_count(E: type) usize {
    comptime var n: usize = 0;
    comptime { for f in #fields(E) { if (comptime is_whole(f.type)) n += 1; } }
    return n;
}

fn build_wholes(G: type, E: type) [comptime whole_count(E)]Whole {
    comptime var out: [comptime whole_count(E)]Whole = undefined;
    comptime {
        var i: usize = 0;
        for f in #fields(E) {
            if (comptime is_whole(f.type)) {
                out[i] = .{ .name = f.name, .meta = WholeIn(G, E, f.name).get };
                i += 1;
            }
        }
    }
    return out;
}

// 结果行里占着挨着的几列的：选出来的整个实体（select 的 .blog = b；也可以是 ?实体）、套着的一行（.by = .{ … }、.by = Who{ … }）
fn is_whole(T: type) bool {
    if (#type_kind(EmbedOf(T)) != .struct_) return false;
    return #is_anon(EmbedOf(T)) or #attr(EmbedOf(T), Table) != null or #attr(EmbedOf(T), RowShape) != null;
}

// 一个值对象的各列（定长：值对象至多 64 个字段）
const Leaves = struct { fields: [64]FieldMeta, n: usize };

// 值对象 V（在 name 上，列的前缀 prefix）的各列：名字是 name.子字段，列是前缀 + 子字段的列（子字段可以写 @Column 改列名、存法）；
// 子字段又是值对象（写了 @Embed，结构体）的接着展开：名字 name.子字段.它的子字段，前缀接上它的（@Embed 的 prefix，默认 子字段_）。
// 外面哪一层可空，里面每列都可空
fn struct_leaves(V: type, comptime name: []const u8, comptime prefix: []const u8, comptime nullable: bool) Leaves {
    comptime var out: Leaves = undefined;
    out.n = 0;
    comptime {
        if (embed_width(V) > 64) #compile_error("@Embed: a value object has at most 64 fields");
        for sf in #fields(V) {
            if (#attr(sf, Encrypted) != null)
                #compile_error("@Embed: encrypted fields inside a value object aren't supported");
            if (#attr(sf, Pk) != null) #compile_error("@Embed: the primary key can't be inside a value object");
            if (#attr(sf, Embed) != null) {
                if (#type_kind(EmbedOf(sf.type)) != .struct_)
                    #compile_error("@Embed: a value object inside a value object is a struct");
                const inner = struct_leaves(
                    EmbedOf(sf.type), name ++ "." ++ sf.name, comptime embed_prefix(V, sf.name, prefix),
                    nullable or #type_kind(sf.type) == .optional
                );
                for lf in inner.fields[0..inner.n] {
                    out.fields[out.n] = lf;
                    out.n += 1;
                }
                continue;
            }
            var col: []const u8 = sf.name;
            var json = false;
            var bytes = false;
            if (#attr(sf, Column)) |c| {
                if (c.name.len != 0) col = c.name;
                json = c.store == .json;
                bytes = c.store == .bytes;
            }
            out.fields[out.n] = .{
                .name = name ++ "." ++ sf.name,
                .column = prefix ++ col,
                .nullable = nullable or #type_kind(sf.type) == .optional,
                .json,
                .bytes
            };
            out.n += 1;
        }
    }
    return out;
}

// Owner 的值对象字段 name 的列的前缀：外面的前缀 outer 接上它自己的（@Embed 的 prefix，默认 name_）
fn embed_prefix(Owner: type, comptime name: []const u8, comptime outer: []const u8) []const u8 {
    comptime var out: []const u8 = outer ++ name ++ "_";
    comptime {
        for pf in #fields(Owner) {
            if (pf.name == name) {
                if (#attr(pf, Embed)) |em| {
                    if (em.prefix) |p| out = outer ++ p;
                }
            }
        }
    }
    return out;
}

// 实体 E 的值对象字段 name（类型 T）→ FieldMeta：列的前缀是 @Embed 的 prefix（默认 name_）；值对象可空时每列都可空
fn embed_leaves(E: type, T: type, comptime name: []const u8) Leaves {
    comptime var out: Leaves = undefined;
    out.n = 0;
    if (comptime #type_kind(EmbedOf(T)) == .struct_) {
        comptime {
            out = struct_leaves(EmbedOf(T), name, comptime embed_prefix(E, name, ""), #type_kind(T) == .optional);
        }
    } else if (comptime #type_kind(EmbedOf(T)) == .union_) {
        comptime {
            if (embed_width(T) > 64)
                #compile_error("embed(): a tagged union has at most 63 fields in all its variants");
            var tag_column: []const u8 = name;
            for pf in #fields(E) {
                if (pf.name == name) {
                    if (#attr(pf, Column)) |c| {
                        if (c.name.len != 0) tag_column = c.name;
                    }
                }
            }
            out.fields[0] = .{
                .name = name,
                .column = tag_column,
                .nullable = #type_kind(T) == .optional,
                .text = true
            };
            out.n = 1;
            for v in #fields(EmbedOf(T)) { // 列是 字段_变体_子字段；写了 .prefix(p) 是 p + 子字段（几个变体的子字段不能重名）
                if (v.type != void and #type_kind(v.type) != .struct_)
                    #compile_error("embed(): the payload of a variant is a struct (or none)");
                const own = variant_leaves(E, v.type, name, v.name);
                for lf in own.fields[0..own.n] {
                    for old in out.fields[0..out.n] {
                        if (old.column == lf.column)
                            #compile_error("embed(): two variants have a field that maps to the column '"
                                ++ lf.column
                                ++ "'; leave out .prefix(…) or rename one with @Column");
                    }
                    out.fields[out.n] = lf;
                    out.n += 1;
                }
            }
        }
    }
    return out;
}

// 一个变体的各列：表里都可空（别的变体的行没有它们）
fn variant_leaves(E: type, P: type, comptime name: []const u8, comptime variant: []const u8) Leaves {
    comptime var out: Leaves = undefined;
    out.n = 0;
    if (comptime #type_kind(P) == .struct_) {
        comptime {
            var prefix: []const u8 = name ++ "_" ++ variant ++ "_";
            for pf in #fields(E) {
                if (pf.name == name) {
                    if (#attr(pf, Embed)) |em| {
                        if (em.prefix) |p| prefix = p;
                    }
                }
            }
            for sf in #fields(P) {
                var col: []const u8 = sf.name;
                var json = false;
                var bytes = false;
                if (#attr(sf, Column)) |c| {
                    if (c.name.len != 0) col = c.name;
                    json = c.store == .json;
                    bytes = c.store == .bytes;
                }
                out.fields[out.n] = .{
                    .name = name ++ "." ++ variant ++ "." ++ sf.name,
                    .column = prefix ++ col,
                    .nullable = true,
                    .json,
                    .bytes
                };
                out.n += 1;
            }
        }
    }
    return out;
}

// 表名：Table 属性给的，不然从结构体名算
fn table_name(E: type) []const u8 {
    if (#attr(E, Table)) |t| {
        if (t.name.len != 0) return t.name;
    }
    return default_table(#type_name(E));
}

fn build_fields(E: type, comptime n: usize) [n]FieldMeta {
    comptime var fs: [n]FieldMeta = undefined;
    comptime {
        var i: usize = 0;
        for f in #fields(E) {
            if (comptime is_embed(E, f.name)) { // 值对象：每个子字段一列，名字是 字段.子字段，列是前缀（默认 字段_）+ 子字段的列
                if (#type_kind(EmbedOf(f.type)) != .struct_ and #type_kind(EmbedOf(f.type)) != .union_)
                    #compile_error("embed() takes a struct (a value object) or a tagged union");
                const leaves = embed_leaves(E, f.type, f.name);
                for lf in leaves.fields[0..leaves.n] {
                    fs[i] = lf;
                    i += 1;
                }
                continue;
            }
            if (comptime is_whole(f.type)) { // 这一行当别的查询的源：p.blog.title 是派生表的列 blog__title。库里的转换里层做过了
                const own = whole_fields(
                    EmbedOf(f.type), comptime leaf_count(EmbedOf(f.type)), f.name, #type_kind(f.type) == .optional
                );
                for lf in own {
                    fs[i] = lf;
                    fs[i].name = f.name ++ "." ++ lf.name;
                    i += 1;
                }
                continue;
            }
            var column: []const u8 = f.name;
            var json = false;
            var bytes = false;
            if (#attr(f, Column)) |c| {
                if (c.name.len != 0) column = c.name;
                json = c.store == .json;
                bytes = c.store == .bytes;
            }
            const enc_key: []const u8 = if (#attr(f, Encrypted)) |e| e.key else "";
            if (enc_key.len != 0 and f.type != []const u8 and f.type != ?[]const u8)
                #compile_error("@Encrypted goes on a text field ([]const u8 or ?[]const u8)");
            const enc_det = if (#attr(f, Encrypted)) |e| e.deterministic else false;
            const enc_search = if (#attr(f, Encrypted)) |e| e.searchable else false;
            const array = if (#attr(f, Column)) |c| c.store == .array else false;
            fs[i] = .{
                .name = f.name,
                .column = column,
                .array,
                .nullable = #type_kind(f.type) == .optional,
                .enc_key,
                .json,
                .enc_det,
                .enc_search,
                .bytes,
                .text = f.type == []const u8 or f.type == ?[]const u8,
                .date = f.type in .{ Date, ?Date, DateTime, ?DateTime, TimeOfDay, ?TimeOfDay },
                .db_default = #attr(f, DbDefault) != null,
                .read = if (#attr(f, SqlConvert)) |cv| cv.read else null,
                .write = if (#attr(f, SqlConvert)) |cv| cv.write else null,
                .insert = if (#attr(f, InsertSql)) |x| x.sql else null,
                .scale = if (#attr(f, Column)) |c| (if (c.precision != 0) c.scale else null) else null
            };
            i += 1;
        }
    }
    return fs;
}

fn build_pk(E: type) PkInfo(#fields(E).len) {
    comptime var out: PkInfo(#fields(E).len) = undefined;
    out.count = 0;
    comptime {
        for f in #fields(E) {
            if (#attr(f, Pk)) |_| {
                out.names[out.count] = f.name;
                out.count += 1;
            }
        }
        if (out.count == 0) {
            for f in #fields(E) {
                if (f.name == "id") {
                    out.names[0] = "id";
                    out.count = 1;
                }
            }
        }
    }
    return out;
}

// 实体 E 的关系那一组（匿名结构体：一个关系一个字段）：G 的图里有它的那一项，不然实体上的 relations（旧写法），都没有是空的
pub fn RelationsOf(G: type, E: type) type {
    if (comptime in_graph(G, E)) return #TypeOf(#field(G.graph, #type_name(E)));
    if (!#has_decl(E, "relations")) return struct {};
    return #TypeOf(E.relations);
}

/// 实体 E 在 G 里的关系名当枚举（`db.save(Post, p, .comments, …)`、`db.remove(Post, 1, &.{.comments})` 的参数类型）
pub fn RelName(G: type, E: type) type {
    comptime var es: [comptime rel_count(G, E)]#EnumField = undefined;
    comptime {
        for f, i in #fields(RelationsOf(G, E)), [0..) {
            es[i] = .{ .name = f.name, .value = i as i64 };
        }
    }
    return #Enum(&es);
}

fn rel_count(G: type, E: type) usize {
    return #fields(RelationsOf(G, E)).len;
}

/// 实体 E 叫 name 的关系（只在编译期有）
pub fn rel_of(G: type, E: type, comptime name: []const u8) Relation {
    if (comptime in_graph(G, E)) return #field(#field(G.graph, #type_name(E)), name);
    return #field(E.relations, name);
}

// 关系里的类型（Relation 只存在于编译期，取类型要走类型函数）
pub fn RelTarget(G: type, E: type, comptime name: []const u8) type {
    return rel_of(G, E, name).target;
}

/// 多对多的中间表
pub fn RelThrough(G: type, E: type, comptime name: []const u8) type {
    return rel_of(G, E, name).through.!;
}

/// 关系上归 E 的行在哪张表：一对多、一对一是对方，多对多是中间表
pub fn OwnedRow(G: type, E: type, comptime name: []const u8) type {
    if (comptime (rel_of(G, E, name).kind == .many_to_many)) return RelThrough(G, E, name);
    return RelTarget(G, E, name);
}

/// 那张表上指着 E 的列
pub fn owned_field(G: type, E: type, comptime name: []const u8) []const u8 {
    comptime {
        const k = rel_of(G, E, name).kind;
        if ((k != .has_many and k != .has_one and k != .many_to_many) or rel_of(G, E, name).on)
            #compile_error("relation '"
                ++ name
                ++ "' owns no rows: save and remove work on has_many, one-to-one and many_to_many");
        const n = if (k == .many_to_many) rel_of(G, E, name).through_from.len else rel_of(G, E, name).to.len;
        if (n != 1) #compile_error("relation '" ++ name ++ "': save and remove need a single foreign key column");
    }
    if (comptime (rel_of(G, E, name).kind == .many_to_many)) return comptime rel_of(G, E, name).through_from[0];
    return comptime rel_of(G, E, name).to[0];
}

/// 中间表上指着目标的那一列的类型（db.save_links 收的键）
pub fn LinkKey(G: type, E: type, comptime name: []const u8) type {
    if (rel_of(G, E, name).kind != .many_to_many) #compile_error("save_links: the relation must be many_to_many");
    if (rel_of(G, E, name).through_to.len != 1)
        #compile_error("save_links: the relation needs a single link column (through_to)");
    for f in #fields(RelThrough(G, E, name)) {
        if (f.name == rel_of(G, E, name).through_to[0])
            return if (#type_kind(f.type) == .optional) #elem(f.type) else f.type;
    }
    #compile_error("save_links: no such link column");
}

// T 有没有叫 name 的字段（name 是编译期跑出来的值，#has_field 要常量）
fn has_field_named(T: type, name: []const u8) bool {
    for f in #fields(T) {
        if (f.name == name) return true;
    }
    return false;
}

// 取 T 的元数据的函数；函数体在用到时才分析，两个实体互相引用时 MetaIn 不会互相等着对方展开
fn Getter(G: type, T: type) type {
    return struct {
        fn get() *const Meta {
            return MetaIn(G, T).get();
        }
    };
}

// 直达关系（query.path(T, query.via(.a, .b))）的定义检查：一段段找导航，走到的实体要是 T（对照 easy-query 的定义时核对）
fn check_path(G: type, E: type, comptime name: []const u8) void {
    const End = PathEnd(G, E, name, rel_of(G, E, name).path);
    if (End != RelTarget(G, E, name))
        #compile_error("relation '" ++ name ++ "' ends at " ++ #type_name(End) ++ ", not " ++ #type_name(RelTarget(
            G, E, name
        )));
}

// 从 Cur 沿 segs 一段段走到的实体
fn PathEnd(G: type, Cur: type, comptime name: []const u8, comptime segs: []const []const u8) type {
    if (segs.len == 0) return Cur;
    if (!#has_field(RelationsOf(G, Cur), segs[0]))
        #compile_error("relation '" ++ name ++ "': " ++ #type_name(Cur) ++ " has no navigation '" ++ segs[0] ++ "'");
    return PathEnd(G, RelTarget(G, Cur, segs[0]), name, segs[1..]);
}

fn getter(G: type, T: type) *const fn () *const Meta {
    return Getter(G, T).get;
}

fn build_rels(G: type, E: type) [comptime rel_count(G, E)]RelMeta {
    comptime var out: [comptime rel_count(G, E)]RelMeta = undefined;
    comptime {
        for f, i in #fields(RelationsOf(G, E)), [0..) {
            const r = rel_of(G, E, f.name);
            for c in r.from {
                if (!has_field_named(E, c))
                    #compile_error("relation '" ++ f.name ++ "': '" ++ c ++ "' isn't a field of the entity (from)");
            }
            for c in r.to {
                if (!has_field_named(RelTarget(G, E, f.name), c))
                    #compile_error("relation '" ++ f.name ++ "': '" ++ c ++ "' isn't a field of its target (to)");
            }
            if (has_field_named(E, f.name)) #compile_error("relation '" ++ f.name ++ "' has the same name as a field");
            if (r.from.len != 0 and r.to.len != 0 and r.from.len != r.to.len)
                #compile_error("relation '"
                    ++ f.name
                    ++ "': a composite key needs as many 'from' columns as 'to' columns");
            // 没写 from / to 的那一边按主键连：没有主键就连不上（对照 easy-query 的定义检查）
            if (comptime rel_of(G, E, f.name).kind == .path) check_path(G, E, f.name); // 直达关系：每一段是前一段的实体上的导航，终点是声明的目标
            // 一对一 / 一对多 / 多对多 / one_of_many：我这边默认是主键；多对一、多对多：对方默认是主键
            if (!r.on and r.kind != .path) {
                if (r.from.len == 0 and r.kind != .belongs_to and build_pk(E).count == 0)
                    #compile_error("relation '" ++ f.name ++ "' needs 'from' or a primary key on the entity");
                if (r.to.len == 0
                        and (r.kind == .belongs_to or r.kind == .many_to_many)
                        and build_pk(RelTarget(G, E, f.name)).count == 0)
                    #compile_error("relation '" ++ f.name ++ "' needs 'to' or a primary key on its target");
            }
            if (comptime rel_of(G, E, f.name).kind == .many_to_many) { // 检查时就定：别的关系不展开中间表
                const Mid = RelThrough(G, E, f.name);
                for c in r.through_from {
                    if (!has_field_named(Mid, c))
                        #compile_error("relation '"
                            ++ f.name
                            ++ "': '"
                            ++ c
                            ++ "' isn't a field of the link entity (through_from)");
                }
                for c in r.through_to {
                    if (!has_field_named(Mid, c))
                        #compile_error("relation '"
                            ++ f.name
                            ++ "': '"
                            ++ c
                            ++ "' isn't a field of the link entity (through_to)");
                }
                if (r.through_from.len == 0 or r.through_to.len == 0)
                    #compile_error("relation '" ++ f.name ++ "': many_to_many needs through_from and through_to");
            }
            out[i] = .{
                .name = f.name,
                .kind = r.kind,
                .target = getter(G, RelTarget(G, E, f.name)),
                .from = r.from,
                .to = r.to,
                .through = if (comptime rel_of(G, E, f.name).kind == .many_to_many) getter(G, RelThrough(G, E, f.name))
                    else null, // 检查时就定：别的关系不展开中间表
                .through_from = r.through_from,
                .through_to = r.through_to,
                .skip_interceptors = r.skip_interceptors,
                .order_by = r.order_by,
                .descending = r.descending,
                .path = r.path,
                .on = r.on,
                .required = r.required,
            };
        }
    }
    return out;
}

/// 实体的主键（find / remove / lock / where_key 收它）：一列的是那个字段的类型，复合主键是各主键字段组成的结构体
/// （`db.find(Member, .{ .tenant_id = 1, .id = 7 })`；Query 上的 Key 是嵌套投影的父键（一列），少写一列是编译错误）
pub fn KeyOf(E: type) type {
    if (pk_count(E) <= 1) return PkType(E);
    comptime var fs: [comptime pk_count(E)]#StructField = undefined;
    comptime {
        var i: usize = 0;
        for f in #fields(E) {
            if (#attr(f, Pk) != null) {
                fs[i] = .{ .name = f.name, .type = f.type };
                i += 1;
            }
        }
    }
    return #Struct(&fs);
}

/// 标了主键的字段有几个
pub fn pk_count(E: type) usize {
    var n: usize = 0;
    for f in #fields(E) {
        if (#attr(f, Pk) != null) n += 1;
    }
    return n;
}

/// 嵌套投影里一行的键（父键、外键）：一列主键的就是那个字段的类型；复合主键包一层 Composite（能当 HashMap 的键、解码时一个字段一列）
pub fn NestedKey(E: type) type {
    if (comptime pk_count(E) <= 1) return PkType(E);
    return Composite(KeyOf(E));
}

/// 几列的键：v 是各列的值（K 是 KeyOf 造的结构体）；能比、能哈希
pub fn Composite(K: type) type {
    return struct {
        pub const is_composite_key = true;
        pub const Fields = K;
        v: K,

        pub fn hash(self: Composite(K)) u64 {
            var h: u64 = 0;
            for f in #fields(K) { h = (h *% 0x9e3779b97f4a7c15) ^ #hash(#field(self.v, f.name)); }
            return h;
        }

        pub fn operator==(a: Composite(K), b: Composite(K)) bool {
            for f in #fields(K) { if (#field(a.v, f.name) != #field(b.v, f.name)) return false; }
            return true;
        }
    };
}

/// 一个主键的各列的值（按主键字段的先后）
pub fn key_values(E: type, a: mem.Allocator, key: KeyOf(E)) []const Value {
    if (comptime pk_count(E) <= 1) return mem.dupe(a, Value, &.{value_of(key)});
    var out = List(Value).init(a);
    for f in #fields(KeyOf(E)) { out.push(value_of(#field(key, f.name))); }
    return out.to_owned_slice();
}

/// 实体的主键字段的类型（第一个 @Pk，没标的话叫 id 的，再没有就 i64）：嵌套投影的父键列读成它
pub fn PkType(E: type) type {
    for f in #fields(E) {
        if (#attr(f, Pk)) |_| return f.type;
    }
    for f in #fields(E) {
        if (f.name == "id") return f.type;
    }
    return i64;
}
