//*
MySQL 的方言：反引号、占位符 ?、length 用 char_length（length 在 MySQL 里是字节数）、没有 FULL JOIN、没有 RETURNING（MariaDB 有，另做）；
8.0 起有窗口函数和 CTE；OFFSET 前面必须有 LIMIT。一条语句最多 65535 个绑定参数。
*//

import query.{Dialect, Func, TxOptions, isolation_sql};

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
    };
}

pub const mysql_dialect = Dialect{
    .name = "mysql",
    .placeholder = .question,
    .quote_open = '`',
    .quote_close = '`',
    .caps = .{ .right_join = true, .window = true },
    .func_name = func_name,
    .offset_needs_limit = true,
    .max_params = 65535,
    .conflict = .on_duplicate_key,
    .begin = mysql_begin,
};

// 隔离级别用 SET TRANSACTION 设在下一个事务上（要在 START TRANSACTION 之前），只读写在 START TRANSACTION 上
fn mysql_begin(o: TxOptions) [3][]const u8 {
    return .{ isolation_sql(o.isolation), "", if (o.read_only) "start transaction read only" else "start transaction" };
}
