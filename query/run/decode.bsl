//*
结果行解码（ORM 自己的一份，同驱动的 sql.decode_owned）：按字段的次序一列一列读，文本拷进 a。比驱动多认实体：
select 里整个实体（`.user = u`、`.company = u.company`、嵌套投影的 `select p`）编译器展开成它的每一列，这里按字段接着读回那个实体；
`?实体`（多对一的导航，LEFT JOIN 没配上）看主键那一列，是 NULL 就整个是 null。
实体 = 标了 @Table 的结构体（JSON 列的类型是普通的结构体：照旧是一列、按 JSON 读）；实体里的值对象（@Embed）按它的字段接着读，
可空的值对象每列都是 NULL 时是 null。
*//

import std.core.mem;
import sql;
import ..model.attrs.{Row as RowShape, Table};
import ..model.meta.{EmbedOf, payload_width, embed_width, is_embed, FieldType};
import .write.{pk_field};

/// 一行
pub fn decode_row(a: mem.Allocator, Row: type, src: $S) !Row {
    var i: i32 = 0;
    return read_at(a, Row, src, &i);
}

/// 一行，再读紧跟的一列键（嵌套投影的外键）
pub fn decode_keyed(a: mem.Allocator, Row: type, Key: type, src: $S) !sql.Keyed(Row, Key) {
    var i: i32 = 0;
    const row = try read_at(a, Row, src, &i);
    const key = try read_at(a, Key, src, &i);
    return .{ .row = row, .key = key };
}

/// 一行，再读外键和这一行自己的主键（两层的嵌套投影）
pub fn decode_keyed2(a: mem.Allocator, Row: type, Key: type, Own: type, src: $S) !sql.Keyed2(Row, Key, Own) {
    var i: i32 = 0;
    const row = try read_at(a, Row, src, &i);
    const key = try read_at(a, Key, src, &i);
    const own = try read_at(a, Own, src, &i);
    return .{ .row = row, .key = key, .own = own };
}

// 从第 i 列起读一个 T：结构体（没写类型的、实体）按字段接着读；?实体看主键；嵌套投影的占位不占列；别的一列
fn read_at(a: mem.Allocator, T: type, src: $S, i: *i32) !T {
    if (#has_decl(T, "is_composite_key")) { // 嵌套投影的复合键：一个字段一列
        var key: T = undefined;
        for f in #fields(T.Fields) { #field(key.v, f.name) = try read_at(a, f.type, src, i); }
        return key;
    }
    if (comptime is_flat(T)) {
        var out: T = undefined;
        for f in #fields(T) {
            if (#has_decl(f.type, "is_nested")) {
                #field(out, f.name) = .{};
            } else {
                #field(out, f.name) = try read_field(a, T, f.name, src, i);
            }
        }
        return out;
    }
    if (#type_kind(T) == .optional) {
        if (comptime is_entity(#elem(T))) { // ?实体：主键那一列是 NULL 就是没有
            const E = #elem(T);
            const pkf = comptime pk_field(E);
            var off: i32 = 0;
            var missing = false;
            for f in #fields(E) {
                if (f.name == pkf) {
                    const P = if (#type_kind(f.type) == .optional) f.type else ?f.type;
                    missing = (try sql.read_column(P, src, i.* + off)) == null;
                    break;
                }
                off += field_width(E, f.name);
            }
            if (missing) {
                i.* += width(E);
                return null;
            }
            return try read_at(a, E, src, i);
        }
    }
    defer i.* += 1;
    if (T == []u8 or T == []const u8) return mem.dupe(a, u8, try src.column([]const u8, i.*)); // 文本：拷进 a（驱动给的只到下一行前有效）
    if (T == ?[]u8 or T == ?[]const u8) {
        const s = (try src.column(?[]const u8, i.*)) ?? return null;
        return mem.dupe(a, u8, s);
    }
    return sql.own(a, T, try sql.read_column(T, src, i.*));
}

// 结构体 Owner 的字段 name：值对象（@Embed）按子字段读，别的照 read_at
fn read_field(a: mem.Allocator, Owner: type, comptime name: []const u8, src: $S, i: *i32) !FieldType(Owner, name) {
    if (comptime is_embed(Owner, name)) {
        return try read_embed(a, FieldType(Owner, name), src, i);
    } else {
        return try read_at(a, FieldType(Owner, name), src, i);
    }
}

// 结构体 Owner 的字段 name 占几列
fn field_width(Owner: type, comptime name: []const u8) i32 {
    if (comptime is_embed(Owner, name)) {
        return embed_width(FieldType(Owner, name)) as i32;
    } else {
        return width(FieldType(Owner, name));
    }
}

// 值对象（@Embed 的字段）：子字段一列一列读；可空的每列都是 NULL 时是 null
fn read_embed(a: mem.Allocator, T: type, src: $S, i: *i32) !T {
    if (comptime #type_kind(EmbedOf(T)) == .union_) return try read_variants(a, T, src, i);
    if (comptime #type_kind(T) == .optional) {
        const E = #elem(T);
        if (try all_null(E, src, i.*)) {
            i.* += embed_width(E) as i32;
            return null;
        }
        return try read_embed(a, E, src, i);
    } else {
        var out: T = undefined;
        for sf in #fields(T) {
            #field(out, sf.name) = try read_field(a, T, sf.name, src, i); // 子字段又是值对象的接着按它的子字段读
        }
        return out;
    }
}

// 值对象 E 从第 at 列起的每一列（里面的值对象的也算）是不是都是 NULL
fn all_null(E: type, src: $S, at: i32) !bool {
    var off: i32 = 0;
    for sf in #fields(E) {
        if (!(try sub_null(E, sf.name, src, at + off))) return false;
        off += field_width(E, sf.name);
    }
    return true;
}

fn sub_null(E: type, comptime name: []const u8, src: $S, at: i32) !bool {
    if (comptime is_embed(E, name)) {
        return try all_null(EmbedOf(FieldType(E, name)), src, at);
    } else {
        const F = FieldType(E, name);
        const P = if (#type_kind(F) == .optional) F else ?F;
        return (try sql.read_column(P, src, at)) == null;
    }
}

// 多态的值对象：先读标签，再读这个变体的各列，别的变体的跳过；标签是 NULL 时是 null（字段可空的话）。
// 库里的标签不是任何一个变体报 unknown_variant（别的程序写的、变体改过名）
fn read_variants(a: mem.Allocator, T: type, src: $S, i: *i32) !T {
    const U = EmbedOf(T);
    const tag = try sql.read_column(?[]const u8, src, i.*);
    const name: ?[]const u8 = if (tag) |t| mem.dupe(a, u8, t) else null; // 驱动给的只到读下一列以前有效
    i.* += 1;
    var out: ?U = null;
    for v in #fields(U) {
        if ((name ?? "") == v.name) {
            if (comptime #type_kind(v.type) == .struct_) {
                out = #union_init(U, v.name, try read_payload(a, v.type, src, i));
            } else {
                out = #union_init(U, v.name);
            }
        } else {
            i.* += payload_width(v.type) as i32;
        }
    }
    if (#type_kind(T) == .optional) {
        if (name == null) return null;
    } else if (name == null) {
        return error.unexpected_null;
    }
    return out ?? return error.unknown_variant;
}

fn read_payload(a: mem.Allocator, P: type, src: $S, i: *i32) !P {
    var p: P = undefined;
    for sf in #fields(P) { #field(p, sf.name) = try read_at(a, sf.type, src, i); }
    return p;
}

// T 占几列（同 read_at 的走法）
fn width(T: type) i32 {
    if (comptime is_flat(T)) {
        var n: i32 = 0;
        for f in #fields(T) {
            if (!#has_decl(f.type, "is_nested")) n += field_width(T, f.name);
        }
        return n;
    }
    if (#type_kind(T) == .optional) {
        if (comptime is_entity(#elem(T))) return width(#elem(T));
    }
    return 1;
}

// 按字段接着读的结构体：没写类型的（select 里的 .{ … }，视图展开出来的也是它）、标了 @Row 的、实体
fn is_flat(T: type) bool {
    if (#is_anon(T)) return true;
    return is_entity(T) or (#type_kind(T) == .struct_ and #attr(T, RowShape) != null);
}

fn is_entity(T: type) bool {
    if (#type_kind(T) != .struct_ or #is_anon(T)) return false;
    return #attr(T, Table) != null;
}
