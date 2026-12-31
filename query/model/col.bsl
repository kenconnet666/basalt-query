//*
列的入口（构建链的头，同 easy-query-ts 的 col.int() / col.string() ……）：`query.col.text().length(50).unique()`，后面接 ColT 的设定（entity.bsl）。
basalt 的类型名（i64、bool……）不能当函数名：整数是 int / bigint / of(T)。
*//

import std.core.time.{Date, DateTime, TimeOfDay};
import std.core.bytes.{Uuid};

/// i32
@also_called("integer", "int32", "i32", "serial")
pub fn int() ColT(i32) {
    return .{};
}

/// i64
@also_called("int64", "big_integer", "big_int", "long", "i64", "bigserial")
pub fn bigint() ColT(i64) {
    return .{};
}

/// f64
@also_called("double", "real", "float64", "f64")
pub fn float() ColT(f64) {
    return .{};
}

@also_called("bool", "bit")
pub fn boolean() ColT(bool) {
    return .{};
}

/// 文本（[]const u8）
@also_called("string", "varchar", "char", "nvarchar", "str")
pub fn text() ColT([]const u8) {
    return .{};
}

/// 二进制（[]const u8，库里是 BLOB / BYTEA）
@also_called("blob", "bytea", "binary")
pub fn bytes() ColT([]const u8) {
    return .{ .store = .bytes };
}

pub fn date() ColT(Date) {
    return .{};
}

/// 一天里的时刻（TimeOfDay）：PostgreSQL 的 TIME、MySQL 的 TIME(6)；SQLite 存成 09:30:00 这样的文字
@also_called("local_time", "time_only", "time_of_day")
pub fn time() ColT(TimeOfDay) {
    return .{};
}

/// 时刻，存 UTC：PostgreSQL 的 TIMESTAMPTZ、MySQL 的 DATETIME(6) 到微秒；SQLite 存成文字、到秒（小数秒的文字比不出先后）
@also_called("timestamp", "timestamptz", "date_time")
pub fn datetime() ColT(DateTime) {
    return .{};
}

@also_called("guid")
pub fn uuid() ColT(Uuid) {
    return .{};
}

/// 十进制（d64 / d128 …）。钱这样要定位数的写上：col.decimal(d64, 12, 2) 是一共 12 位、小数点后 2 位（同后面接 .digits(12, 2)）
@also_called("numeric", "money")
pub fn decimal(T: type, total: u32 = 0, scale: u32 = 0) ColT(T) {
    const c = ColT(T){};
    return if (total == 0) c else c.digits(total, scale);
}

/// 结构体 / 切片存成 JSON 列
@also_called("jsonb")
pub fn json(T: type) ColT(T) {
    return .{ .store = .json };
}

/// 值对象：展开成带前缀的几列（.prefix("h_")，默认 字段名_）
@also_called("embedded", "owned")
pub fn embed(T: type) ColT(T) {
    return .{ .is_embed = true };
}

/// 别的类型：枚举（col.of(State)）、distinct、带 DbType 的、宽的整数 / 浮点……
@also_called("enum_", "enumeration", "enum_type", "custom")
pub fn of(T: type) ColT(T) {
    return .{};
}

/// 数组列（只有 PostgreSQL；别的库建表报 array_columns_unsupported）：字段是 []const T，条件用 query.postgres.pg 的 has / has_all / has_any / array_len
@also_called("list")
pub fn array(T: type) ColT([]const T) {
    return .{ .store = .array };
}

/// 按存法给（.text / .int / .json / .bytes）。枚举要存整数的写在枚举里：`pub const DbType = i32;`，列用 col.of
pub fn stored(T: type, comptime s: Store) ColT(T) {
    if (comptime (s == .int and #type_kind(T) == .enum_))
        #compile_error("an enum stored as its number: put 'pub const DbType = i32;' in the enum and use col.of");
    return .{ .store = s };
}
