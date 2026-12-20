//*
结果行的小工具：驱动给的文本 / 字节切片只到下一次取行或者结果放掉前有效，这里把一行里的这类字段拷进调用的人给的分配器。
各数据库的执行适配（sqlite / postgres / mysql）共用。
*//

import std.core.mem;

pub fn own_row(a: mem.Allocator, Row: type, row: Row) Row {
    if (Row == []const u8) return mem.dupe(a, u8, row); // 一列的结果（select p.name）
    if (Row == ?[]const u8) return if (row) |s| mem.dupe(a, u8, s) else null;
    if (#type_kind(Row) != .struct_) return row;
    var out = row;
    for f in #fields(Row) {
        if (f.type == []const u8) {
            #field(out, f.name) = mem.dupe(a, u8, #field(row, f.name));
        } else if (f.type == ?[]const u8) {
            if (#field(row, f.name)) |s| #field(out, f.name) = mem.dupe(a, u8, s);
        }
    }
    return out;
}
