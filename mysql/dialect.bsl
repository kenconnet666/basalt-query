//*
MySQL 的方言：反引号、占位符 ?、length 用 char_length（length 在 MySQL 里是字节数）、没有 FULL JOIN、没有 RETURNING（MariaDB 有，另做）；
8.0 起有窗口函数和 CTE；OFFSET 前面必须有 LIMIT。一条语句最多 65535 个绑定参数。
*//

import query.{Dialect, Func};

fn func_name(f: Func) ?[]const u8 {
    return switch (f) {
        .lower => "lower",
        .upper => "upper",
        .length => "char_length",
        .coalesce => "coalesce",
        .abs => "abs",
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
};
