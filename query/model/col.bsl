//*
列的入口（构建链的头，同 easy-query-ts 的 col.int() / col.string() ……）：`query.col.text().length(50).unique()`，后面接 ColT 的设定（entity.bsl）。
basalt 的类型名（i64、bool……）不能当函数名：整数是 int / bigint / of(T)。
*//

import std.core.time.{Date, DateTime};
import std.core.bytes.{Uuid};

/// i32
pub fn int() ColT(i32) {
    return .{};
}

/// i64
pub fn bigint() ColT(i64) {
    return .{};
}

/// f64
pub fn float() ColT(f64) {
    return .{};
}

pub fn boolean() ColT(bool) {
    return .{};
}

/// 文本（[]const u8）
pub fn text() ColT([]const u8) {
    return .{};
}

/// 二进制（[]const u8，库里是 BLOB / BYTEA）
pub fn bytes() ColT([]const u8) {
    return .{ .store = .bytes };
}

pub fn date() ColT(Date) {
    return .{};
}

pub fn datetime() ColT(DateTime) {
    return .{};
}

pub fn uuid() ColT(Uuid) {
    return .{};
}

/// 十进制（d64 / d128 …）
pub fn decimal(T: type) ColT(T) {
    return .{};
}

/// 结构体 / 切片存成 JSON 列
pub fn json(T: type) ColT(T) {
    return .{ .store = .json };
}

/// 值对象：展开成带前缀的几列（.prefix("h_")，默认 字段名_）
pub fn embed(T: type) ColT(T) {
    return .{ .is_embed = true };
}

/// 别的类型：枚举、distinct、带 DbType 的、宽的整数 / 浮点……
pub fn of(T: type) ColT(T) {
    return .{};
}

/// 数组列（只有 PostgreSQL；别的库建表报 array_columns_unsupported）：字段是 []const T，条件用 query.postgres.pg 的 has / has_all / has_any / array_len
pub fn array(T: type) ColT([]const T) {
    return .{ .store = .array };
}

/// 按存法给（.text / .int / .json / .bytes）。枚举要存整数的写在枚举里：`pub const DbType = i32;`，列用 col.of
pub fn stored(T: type, comptime s: Store) ColT(T) {
    if (comptime (s == .int and #type_kind(T) == .enum_))
        #compile_error("an enum stored as its number: put 'pub const DbType = i32;' in the enum and use col.of");
    return .{ .store = s };
}
