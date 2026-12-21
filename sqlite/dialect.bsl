//*
SQLite 的方言：引号、占位符 ?、函数映射、能力表（3.39 起有 RIGHT / FULL JOIN，3.35 起有 RETURNING）、OFFSET 前面必须有 LIMIT。
*//

import query.{Dialect, Func, TxOptions};

fn func_name(f: Func) ?[]const u8 {
    return switch (f) {
        .lower => "lower",
        .upper => "upper",
        .length => "length",
        .octet_length => "octet_length",
        .trim => "trim",
        .ltrim => "ltrim",
        .rtrim => "rtrim",
        .coalesce => "coalesce",
        .abs => "abs",
        .least => "min", // SQLite 的 min / max 给两个以上参数时是标量函数
        .greatest => "max",
        .count => "count",
        .sum => "sum",
        .min => "min",
        .max => "max",
        .avg => "avg",
        .substr => "substr", // 从 1 数、按字符
        .year, .month, .day, .hour, .minute, .second, .add_days, .to_days, .concat => null, // 日期、拼接：func_sql 的模板
    };
}

pub const sqlite_dialect = Dialect{
    .name = "sqlite",
    .placeholder = .question,
    .quote_open = '"',
    .quote_close = '"',
    .caps = .{ .full_join = true, .right_join = true, .returning = true, .window = true },
    .func_name = func_name,
    .offset_needs_limit = true,
    .begin = sqlite_begin,
    .func_sql = sqlite_func_sql,
    .row_lock = .write_back, // 没有行锁：同一时刻只有一个写者，UPDATE 一下就拿到写锁
};

// 日期存成 ISO 文本：strftime 取一部分、date(…, 'N days') 加天数、julianday 算天数（2440587.5 是 1970-01-01）
fn sqlite_func_sql(f: Func) ?[]const u8 {
    return switch (f) {
        .year => "CAST(strftime('%Y', $1) AS INTEGER)",
        .month => "CAST(strftime('%m', $1) AS INTEGER)",
        .day => "CAST(strftime('%d', $1) AS INTEGER)",
        .hour => "CAST(strftime('%H', $1) AS INTEGER)",
        .minute => "CAST(strftime('%M', $1) AS INTEGER)",
        .second => "CAST(strftime('%S', $1) AS INTEGER)",
        .add_days => "date($1, ($2) || ' days')",
        .to_days => "CAST(julianday($1) - 2440587.5 AS INTEGER)",
        .concat => "($1 || $2)",
        else => null,
    };
}

// SQLite 的事务本来就是串行化的，隔离级别、只读不用设；IMMEDIATE：一开始就拿写锁，不在第一次写时才升级（升级会撞上 SQLITE_BUSY）
fn sqlite_begin(o: TxOptions) [3][]const u8 {
    return .{ if (o.read_only) "begin" else "begin immediate", "", "" };
}
