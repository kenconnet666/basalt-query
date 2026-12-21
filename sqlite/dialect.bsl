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
    .row_lock = .write_back, // 没有行锁：同一时刻只有一个写者，UPDATE 一下就拿到写锁
};

// SQLite 的事务本来就是串行化的，隔离级别、只读不用设；IMMEDIATE：一开始就拿写锁，不在第一次写时才升级（升级会撞上 SQLITE_BUSY）
fn sqlite_begin(o: TxOptions) [3][]const u8 {
    return .{ if (o.read_only) "begin" else "begin immediate", "", "" };
}
