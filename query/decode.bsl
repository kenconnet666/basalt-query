//*
结果行解码（ORM 自己的一份，同驱动的 sql.decode_owned）：按字段的次序一列一列读，文本拷进 a。比驱动多认实体：
select 里整个实体（`.user = u`、`.company = u.company`、嵌套投影的 `select p`）编译器展开成它的每一列，这里按字段接着读回那个实体；
`?实体`（多对一的导航，LEFT JOIN 没配上）看主键那一列，是 NULL 就整个是 null。
实体 = 标了 @Table 的结构体（JSON 列的类型是普通的结构体：照旧是一列、按 JSON 读）。
*//

import std.core.mem;
import sql;
import .attrs.{Table, View};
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
    if (comptime is_flat(T)) {
        var out: T = undefined;
        for f in #fields(T) {
            if (#has_decl(f.type, "is_nested")) {
                #field(out, f.name) = .{};
            } else {
                #field(out, f.name) = try read_at(a, f.type, src, i);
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
                off += width(f.type);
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

// T 占几列（同 read_at 的走法）
fn width(T: type) i32 {
    if (comptime is_flat(T)) {
        var n: i32 = 0;
        for f in #fields(T) {
            if (!#has_decl(f.type, "is_nested")) n += width(f.type);
        }
        return n;
    }
    if (#type_kind(T) == .optional) {
        if (comptime is_entity(#elem(T))) return width(#elem(T));
    }
    return 1;
}

// 按字段接着读的结构体：没写类型的（select 里的 .{ … }）、实体、视图（@View）
fn is_flat(T: type) bool {
    if (#is_anon(T)) return true;
    if (#type_kind(T) != .struct_) return false;
    return is_entity(T) or #attr(T, View) != null;
}

fn is_entity(T: type) bool {
    if (#type_kind(T) != .struct_ or #is_anon(T)) return false;
    return #attr(T, Table) != null;
}
