//*
PostgreSQL 的方言：双引号、占位符 $1、length 用 char_length（按字符数）、全套 JOIN、RETURNING、窗口函数；OFFSET 前面不需要 LIMIT。
一条语句最多 65535 个绑定参数（协议里是 u16）。
*//

import query.{Dialect, Func, ansi_func_sql};

fn func_name(f: Func) ?[]const u8 {
    return switch (f) {
        .lower => "lower",
        .upper => "upper",
        .length => "char_length",
        .octet_length => "octet_length",
        .trim => "trim",
        .ltrim => "ltrim",
        .rtrim => "rtrim",
        .coalesce => "coalesce",
        .abs => "abs",
        .least => "least",
        .greatest => "greatest",
        .count => "count",
        .sum => "sum",
        .min => "min",
        .max => "max",
        .avg => "avg",
        .count_distinct => null, // render 自己写 COUNT(DISTINCT x)
        .cast_int, .cast_float, .cast_text, .cast_decimal => null, // func_sql 的模板：CAST(x AS 各家的类型名)
        .substr => "substr", // 从 1 数、按字符
        .year, .month, .day, .hour, .minute, .second, .add_days, .to_days, .concat, .same => null, // 日期、拼接、空值也能比的相等：func_sql 的模板
        .trunc_year, .trunc_quarter, .trunc_month, .trunc_week, .trunc_day, .ts_trunc_year, .ts_trunc_quarter, .ts_trunc_month, .ts_trunc_week, .ts_trunc_day, .ts_trunc_hour => null, // 日期截断：func_sql 的模板
    };
}

pub const postgres_dialect = Dialect{
    .name = "postgres",
    .placeholder = .dollar_n,
    .quote_open = '"',
    .quote_close = '"',
    .caps = .{ .full_join = true, .right_join = true, .returning = true, .window = true, .row_locks = true },
    .func_name = func_name,
    .offset_needs_limit = false,
    .func_sql = ansi_func_sql,
    .json_style = .postgres,
    .explain = "EXPLAIN ", // 一列 QUERY PLAN，一行一段
    .grouping = .standard,
    .max_params = 65535,
};
