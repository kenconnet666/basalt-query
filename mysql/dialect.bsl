//*
MySQL 的方言：反引号、占位符 ?、length 用 char_length（length 在 MySQL 里是字节数）、没有 FULL JOIN、没有 RETURNING（MariaDB 有，另做）；
8.0 起有窗口函数和 CTE；OFFSET 前面必须有 LIMIT。一条语句最多 65535 个绑定参数。
*//

import query.{Dialect, Func, ColType, TxOptions, isolation_sql};

fn func_name(f: Func) ?[]const u8 {
    return switch (f) {
        .lower => "lower",
        .upper => "upper",
        .length => "char_length",
        .octet_length => "length",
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
        .trunc_num => null, // func_sql：TRUNCATE(x, 0)
        .year, .month, .day, .hour, .minute, .second, .add_days, .to_days, .add_months, .ts_add_seconds, .ts_add_months,
        .ts_seconds_between, .ts_time_of_day, .day_of_year, .weekday, .concat => null, // 日期、拼接、空值也能比的相等：func_sql 的模板
        .trunc_year, .trunc_quarter, .trunc_month, .trunc_week, .trunc_day, .ts_trunc_year, .ts_trunc_quarter,
        .ts_trunc_month, .ts_trunc_week, .ts_trunc_day, .ts_trunc_hour, .ts_trunc_minute, .ts_trunc_second, .date_text,
        .collate => null, // 日期截断：func_sql 的模板
    };
}

pub const mysql_dialect = Dialect{
    .int_div = " DIV ",
    .name = "mysql",
    .row_word = "ROW",
    .comments = .on_column,
    .columns_sql = "select column_name, is_nullable, column_type, column_comment from information_schema.columns where table_schema = database() and table_name = ? order by ordinal_position",
    .table_comment_sql = "select table_comment from information_schema.tables where table_schema = database() and table_name = ?",
    .indexes_sql = "select distinct index_name from information_schema.statistics where table_schema = database() and table_name = ?",
    .foreign_keys_sql = "select constraint_name, column_name, referenced_table_name from information_schema.key_column_usage where table_schema = database() and table_name = ? and referenced_table_name is not null order by constraint_name, ordinal_position",
    .add_foreign_key = true,
    .first_insert_id = true,
    .placeholder = .question,
    .quote_open = '`',
    .quote_close = '`',
    .caps = .{ .row_locks = true },
    .grouping = .mysql,
    .type_name = mysql_type_name,
    .auto_pk = "BIGINT AUTO_INCREMENT PRIMARY KEY",
    .text_key = "VARCHAR(255)",
    .partial_index = false,
    .explain = "EXPLAIN FORMAT=TREE ", // 8.0.16 起：一行一列、多行的文字（表格那种 EXPLAIN 每列一个字段，不好统一）
    .no_limit = "18446744073709551615", // 只有 OFFSET 时：MySQL 不认 LIMIT -1（官方文档的写法）
    .like_escape = "'\\\\'", // '\\'：MySQL 的字符串里反斜杠要写两个
    .func_name = func_name,
    .offset_needs_limit = true,
    .max_params = 65535,
    .conflict = .on_duplicate_key,
    .begin = mysql_begin,
    .func_sql = mysql_func_sql,
    .json_style = .mysql,
    .date_text = .date_format,
    .backslash_escapes = true,
    .group_params_inline = true,
    .wrap_subqueries = true,
    .having_expressions = false,
    .index_using = .after_columns,
    .max_packet = 4 << 20, // 服务器默认 64 MB（8.0），常被调小；会话的 max_packet 能改
};

fn mysql_func_sql(f: Func) ?[]const u8 {
    return switch (f) {
        .trunc_num => "truncate($1, 0)",
        .round => "(sign($1) * floor(abs($1) + 0.5))", // 远离 0（同 #round）：近似值的 ROUND 看 C 库（多半是五成双）
        .join_text_distinct => "GROUP_CONCAT(DISTINCT $1 ORDER BY $1 SEPARATOR $2)",
        .join_text => "GROUP_CONCAT($1$o SEPARATOR $2)",
        .year => "YEAR($1)",
        .month => "MONTH($1)",
        .day => "DAYOFMONTH($1)",
        .hour => "HOUR($1)",
        .minute => "MINUTE($1)",
        .second => "SECOND($1)",
        .add_days => "DATE_ADD($1, INTERVAL $2 DAY)",
        .add_months, .ts_add_months => "DATE_ADD($1, INTERVAL $2 MONTH)",
        .ts_add_seconds => "DATE_ADD($1, INTERVAL $2 SECOND)",
        .ts_seconds_between => "(TO_SECONDS($2) - TO_SECONDS($1))", // 两边都只看整秒（TIMESTAMPDIFF 连小数一起减）
        .ts_time_of_day => "TIME($1)",
        .day_of_year => "DAYOFYEAR($1)",
        .weekday => "WEEKDAY($1)", // 星期一是 0
        .to_days => "DATEDIFF($1, '1970-01-01')",
        .concat => "CONCAT($1, $2)",
        .cast_int => "CAST($1 AS SIGNED)",
        .cast_float => "CAST($1 AS DOUBLE)", // 8.0.17 起
        .cast_text => "CAST($1 AS CHAR)",
        .cast_decimal => "CAST($1 AS DECIMAL(38, 10))", // 不写精度是 DECIMAL(10, 0)：小数会丢
        // 日期截断：没有 date_trunc；周从星期一起（WEEKDAY 是星期一为 0）
        .trunc_year => "MAKEDATE(YEAR($1), 1)",
        .trunc_quarter => "(MAKEDATE(YEAR($1), 1) + INTERVAL (QUARTER($1) - 1) QUARTER)",
        .trunc_month => "DATE_SUB(DATE($1), INTERVAL DAYOFMONTH($1) - 1 DAY)",
        .trunc_week => "DATE_SUB(DATE($1), INTERVAL WEEKDAY($1) DAY)",
        .trunc_day => "DATE($1)",
        .ts_trunc_year => "CAST(MAKEDATE(YEAR($1), 1) AS DATETIME)",
        .ts_trunc_quarter => "CAST((MAKEDATE(YEAR($1), 1) + INTERVAL (QUARTER($1) - 1) QUARTER) AS DATETIME)",
        .ts_trunc_month => "CAST(DATE_SUB(DATE($1), INTERVAL DAYOFMONTH($1) - 1 DAY) AS DATETIME)",
        .ts_trunc_week => "CAST(DATE_SUB(DATE($1), INTERVAL WEEKDAY($1) DAY) AS DATETIME)",
        .ts_trunc_day => "CAST(DATE($1) AS DATETIME)",
        .ts_trunc_hour => "CAST(DATE_FORMAT($1, '%Y-%m-%d %H:00:00') AS DATETIME)",
        .ts_trunc_minute => "CAST(DATE_FORMAT($1, '%Y-%m-%d %H:%i:00') AS DATETIME)",
        .ts_trunc_second => "CAST(DATE_FORMAT($1, '%Y-%m-%d %H:%i:%s') AS DATETIME)",
        else => null,
    };
}

// 隔离级别用 SET TRANSACTION 设在下一个事务上（要在 START TRANSACTION 之前），只读写在 START TRANSACTION 上
fn mysql_begin(o: TxOptions) [3][]const u8 {
    return .{ isolation_sql(o.isolation), "", if (o.read_only) "start transaction read only" else "start transaction" };
}

fn mysql_type_name(t: ColType) []const u8 {
    return switch (t) {
        .int => "INT",
        .bigint => "BIGINT",
        .uint64 => "BIGINT UNSIGNED",
        .int128 => "DECIMAL(39, 0)",
        .int256 => "DECIMAL(65, 0)", // DECIMAL 最多 65 位：超过 10^65 的值库里报错（不悄悄截断）
        .float => "DOUBLE",
        .wide_float => "VARCHAR(64)", // f80 / f128：DOUBLE 只有 f64 的精度、DECIMAL 放不下它的范围，存最短的十进制文本
        .bool_ => "BOOLEAN",
        .text => "TEXT",
        .decimal => "DECIMAL(38, 10)",
        .date => "DATE",
        .time => "TIME(6)",
        .datetime => "DATETIME(6)", // 光写 DATETIME 只到秒，还四舍五入：刚写的一行会比现在晚
        .uuid => "CHAR(36)",
        .json => "JSON",
        .bytes => "BLOB",
    };
}
