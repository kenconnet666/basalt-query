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
        .count_distinct, .sum_distinct, .avg_distinct => null, // render 自己写 COUNT(DISTINCT x)
        .join_text, .join_text_distinct => null, // func_sql 的模板：GROUP_CONCAT / string_agg
        .cast_int, .cast_float, .cast_text, .cast_decimal => null, // func_sql 的模板：CAST(x AS 各家的类型名)
        .substr => "substr", // 从 1 数、按字符
        .sqrt => "sqrt",
        .floor => "floor",
        .ceil => "ceil",
        .round => "round", // 远离 0（同 #round）
        .exp => "exp",
        .ln => "ln",
        .log10 => "log10",
        .sin => "sin",
        .cos => "cos",
        .tan => "tan",
        .asin => "asin",
        .acos => "acos",
        .atan => "atan",
        .power => "pow",
        .atan2 => "atan2",
        .log2 => "log2",
        .trunc_num => "trunc",
        .year, .month, .day, .hour, .minute, .second, .add_days, .to_days, .add_months, .ts_add_seconds, .ts_add_months,
        .ts_seconds_between, .ts_time_of_day, .day_of_year, .weekday, .concat => null, // 日期、拼接、空值也能比的相等：func_sql 的模板
        .trunc_year, .trunc_quarter, .trunc_month, .trunc_week, .trunc_day, .ts_trunc_year, .ts_trunc_quarter,
        .ts_trunc_month, .ts_trunc_week, .ts_trunc_day, .ts_trunc_hour, .ts_trunc_minute, .ts_trunc_second, .date_text,
        .collate => null, // 日期截断：func_sql 的模板
    };
}

pub const sqlite_dialect = Dialect{
    .name = "sqlite",
    .default_in_values = false,
    .attached_schemas = true,
    .date_text = .strftime,
    .placeholder = .question,
    .quote_open = '"',
    .quote_close = '"',
    .caps = .{ .returning = true },
    .func_name = func_name,
    .offset_needs_limit = true,
    .comma_only_distinct = true,
    .text_decimals = true,
    .explain = "EXPLAIN QUERY PLAN ", // 结果是 id、parent、notused、detail：读 detail
    .explain_col = 3,
    .begin = sqlite_begin,
    .func_sql = sqlite_func_sql,
    .glob = true,
    .null_by_type = true,
    .row_lock = .write_back, // 没有行锁：同一时刻只有一个写者，UPDATE 一下就拿到写锁
};

// 日期存成 ISO 文本：strftime 取一部分、date(…, 'N days') 加天数、julianday 算天数（2440587.5 是 1970-01-01）
fn sqlite_func_sql(f: Func) ?[]const u8 {
    return switch (f) {
        .join_text_distinct => "group_concat(DISTINCT $1)",
        .join_text => "group_concat($1, $2$o)",
        .year => "CAST(strftime('%Y', $1) AS INTEGER)",
        .month => "CAST(strftime('%m', $1) AS INTEGER)",
        .day => "CAST(strftime('%d', $1) AS INTEGER)",
        .hour => "CAST(strftime('%H', $1) AS INTEGER)",
        .minute => "CAST(strftime('%M', $1) AS INTEGER)",
        .second => "CAST(strftime('%S', $1) AS INTEGER)",
        .add_days => "date($1, ($2) || ' days')",
        .add_months => "date($1, ($2) || ' months', 'floor')", // floor（3.46 起）：没有那一天时取月底，和 PG、MySQL、内存里一样（不写是往后溢出：1-31 加一个月是 3-03）
        .ts_add_seconds => "strftime('%Y-%m-%dT%H:%M:%SZ', $1, ($2) || ' seconds')", // 写成库里存的样子（ISO、Z）
        .ts_add_months => "strftime('%Y-%m-%dT%H:%M:%SZ', $1, ($2) || ' months', 'floor')",
        .ts_seconds_between => "(CAST(strftime('%s', $2) AS INTEGER) - CAST(strftime('%s', $1) AS INTEGER))",
        .ts_time_of_day => "strftime('%H:%M:%S', $1)", // 同 TIME 列存的样子，直接比
        .day_of_year => "CAST(strftime('%j', $1) AS INTEGER)",
        .weekday => "((CAST(strftime('%w', $1) AS INTEGER) + 6) % 7)", // 星期一是 0
        .to_days => "CAST(julianday($1) - 2440587.5 AS INTEGER)",
        .concat => "($1 || $2)",
        .cast_int => "CAST($1 AS INTEGER)",
        .cast_float => "CAST($1 AS REAL)",
        .cast_text => "CAST($1 AS TEXT)",
        .cast_decimal => "CAST($1 AS NUMERIC)",
        // 日期截断：日期是 ISO 文本；周从星期一起（%w 是星期日为 0）；ts_ 的写成库里存的样子（T、Z），不然和值比永远不相等
        .trunc_year => "strftime('%Y-01-01', $1)",
        .trunc_quarter => "printf('%s-%02d-01', strftime('%Y', $1), ((CAST(strftime('%m', $1) AS INTEGER) - 1) / 3) * 3 + 1)",
        .trunc_month => "strftime('%Y-%m-01', $1)",
        .trunc_week => "date($1, '-' || ((CAST(strftime('%w', $1) AS INTEGER) + 6) % 7) || ' days')",
        .trunc_day => "date($1)",
        .ts_trunc_year => "(strftime('%Y-01-01', $1) || 'T00:00:00Z')",
        .ts_trunc_quarter => "(printf('%s-%02d-01', strftime('%Y', $1), ((CAST(strftime('%m', $1) AS INTEGER) - 1) / 3) * 3 + 1) || 'T00:00:00Z')",
        .ts_trunc_month => "(strftime('%Y-%m-01', $1) || 'T00:00:00Z')",
        .ts_trunc_week => "(date($1, '-' || ((CAST(strftime('%w', $1) AS INTEGER) + 6) % 7) || ' days') || 'T00:00:00Z')",
        .ts_trunc_day => "(date($1) || 'T00:00:00Z')",
        .ts_trunc_hour => "strftime('%Y-%m-%dT%H:00:00Z', $1)",
        .ts_trunc_minute => "strftime('%Y-%m-%dT%H:%M:00Z', $1)",
        .ts_trunc_second => "strftime('%Y-%m-%dT%H:%M:%SZ', $1)",
        else => null,
    };
}

// SQLite 的事务本来就是串行化的，隔离级别、只读不用设；IMMEDIATE：一开始就拿写锁，不在第一次写时才升级（升级会撞上 SQLITE_BUSY）
fn sqlite_begin(o: TxOptions) [3][]const u8 {
    return .{ if (o.read_only) "begin" else "begin immediate", "", "" };
}
