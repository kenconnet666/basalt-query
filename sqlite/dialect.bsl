//*
SQLite 的方言：引号、占位符 ?、函数映射、能力表（3.39 起有 RIGHT / FULL JOIN，3.35 起有 RETURNING）、OFFSET 前面必须有 LIMIT。
*//

import query.{Dialect, Func};

fn func_name(f: Func) ?[]const u8 {
    return switch (f) {
        .lower => "lower",
        .upper => "upper",
        .length => "length",
        .coalesce => "coalesce",
        .abs => "abs",
        .count => "count",
        .sum => "sum",
        .min => "min",
        .max => "max",
        .avg => "avg",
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
};
