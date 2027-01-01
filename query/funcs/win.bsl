//*
窗口函数（对照 easy-query-ts 的 win.rowNumber / win.sum / win.lag、linq2db 的 Sql.Ext.RowNumber().Over()…）：只在 SQL 数据源的查询里用，
每个函数是一段 SQL 模板（@SqlFn），最后一个参数是窗口（Over，@SqlWindow）时编译器翻成 `函数(值) OVER (PARTITION BY … ORDER BY …)`；自己的库也能照样加。

    import query.win;
    posts.order_by(|p| => p.id).select(|p| => .{
        .rn = win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.id)),   // 每个用户里按 id 倒序的序号
        .running = win.sum(p.amount, win.over().partition_by(p.user_id).order_by(p.id)), // 累计（有 order_by 时默认的框是到当前行）
        .prev = win.lag(p.title, win.over().order_by(p.id)),                            // 前一行的值（没有是 null）
        .total = win.count(win.over()),                                                  // 全部的行数
    })

partition_by / order_by 可以连着写几个（按写的先后）；框写 `.rows(.unbounded_preceding, .current_row)`、`.rows(.{ .preceding = 2 }, .current_row)`、
`.range(…)`（不写是数据库默认的：有 order_by 时 RANGE 到当前行）。内存里没有“整个结果集”，调到这些函数会停下（只在查询里写）。
*//

import ..model.attrs.{SqlFn, SqlWindow};

/// 窗口：分区和排序（win.over() 开始，接着 partition_by / order_by / order_by_desc / then_by / then_by_desc，再是框 rows / range）
@SqlWindow
pub const Over = struct {
    pub fn partition_by(self: Over, key: $K) Over {
        _ = key;
        return self;
    }

    pub fn order_by(self: Over, key: $K) Over {
        _ = key;
        return self;
    }

    pub fn order_by_desc(self: Over, key: $K) Over {
        _ = key;
        return self;
    }

    /// 排序再加一个键（接着写 order_by 也一样）；几个键也能一次写：order_by(.{ m.year, m.month })
    pub fn then_by(self: Over, key: $K) Over {
        _ = key;
        return self;
    }

    pub fn then_by_desc(self: Over, key: $K) Over {
        _ = key;
        return self;
    }

    /// 框：ROWS BETWEEN from AND to（按行数）
    pub fn rows(self: Over, from: Bound, to: Bound) Over {
        _ = from;
        _ = to;
        return self;
    }

    /// 框：RANGE BETWEEN from AND to（按排序键的值；preceding / following 的 n 是值的差）
    pub fn range(self: Over, from: Bound, to: Bound) Over {
        _ = from;
        _ = to;
        return self;
    }
};

/// 框的边界
pub const Bound = union(enum) {
    unbounded_preceding,
    preceding: u32,
    current_row,
    following: u32,
    unbounded_following,
};

pub fn over() Over {
    return .{};
}

fn only_in_queries() noreturn {
    #panic("query.win: window functions are only for queries on a SQL source");
}

/// 窗口里的序号（从 1 起）：每人里分数从高到低，win.row_number(win.over().partition_by(p.user_id).order_by_desc(p.score))
@SqlFn(.{ .sql = "ROW_NUMBER()" })
pub fn row_number(o: Over) i64 {
    _ = o;
    only_in_queries();
}

/// 排名（并列的同名次，后面跳号）
@SqlFn(.{ .sql = "RANK()" })
pub fn rank(o: Over) i64 {
    _ = o;
    only_in_queries();
}

/// 排名（并列的同名次，后面不跳号）
@SqlFn(.{ .sql = "DENSE_RANK()" })
pub fn dense_rank(o: Over) i64 {
    _ = o;
    only_in_queries();
}

/// 窗口里的行数（COUNT(*) OVER (…)）
@SqlFn(.{ .sql = "COUNT(*)" })
pub fn count(o: Over) i64 {
    _ = o;
    only_in_queries();
}

/// 窗口里的和（有 order_by 时是累计）：win.sum(p.amount, win.over().order_by(p.at))
@SqlFn(.{ .sql = "SUM($1)" })
pub fn sum(v: $T, o: Over) T {
    _ = v;
    _ = o;
    only_in_queries();
}

@SqlFn(.{ .sql = "AVG($1)" })
pub fn avg(v: $T, o: Over) ?f64 {
    _ = v;
    _ = o;
    only_in_queries();
}

@SqlFn(.{ .sql = "MIN($1)" })
pub fn min(v: $T, o: Over) T {
    _ = v;
    _ = o;
    only_in_queries();
}

@SqlFn(.{ .sql = "MAX($1)" })
pub fn max(v: $T, o: Over) T {
    _ = v;
    _ = o;
    only_in_queries();
}

/// 窗口里往前数第 n 行的值（没有那一行是 null）：win.lag(p.title, win.over().order_by(p.id)) 是前一行，
/// win.lag(m.total, win.over().order_by(m.month), 12) 是去年同月（n 是字面量；缺了月份的先补齐，不然数错位）
@SqlFn(.{ .sql = "LAG($1, $2)" })
pub fn lag(v: $T, o: Over, n: i64 = 1) ?T {
    _ = v;
    _ = o;
    _ = n;
    only_in_queries();
}

/// 窗口的框里第一行的值
@SqlFn(.{ .sql = "FIRST_VALUE($1)" })
pub fn first_value(v: $T, o: Over) T {
    _ = v;
    _ = o;
    only_in_queries();
}

/// 窗口的框里最后一行的值。默认的框只到当前行（就是当前行自己）：要整个分区的最后一行写 .rows(.unbounded_preceding, .unbounded_following)
@SqlFn(.{ .sql = "LAST_VALUE($1)" })
pub fn last_value(v: $T, o: Over) T {
    _ = v;
    _ = o;
    only_in_queries();
}

/// 窗口的框里第 n 行的值（n 从 1 数、是字面量；框里没有那么多行时是 null）。默认的框只到当前行：要看整个分区写 .rows(.unbounded_preceding, .unbounded_following)
@SqlFn(.{ .sql = "NTH_VALUE($1, $2)" })
pub fn nth_value(v: $T, n: i64, o: Over) ?T {
    _ = v;
    _ = n;
    _ = o;
    only_in_queries();
}

/// 窗口里往后数第 n 行的值（没有那一行是 null），不写 n 是后一行
@SqlFn(.{ .sql = "LEAD($1, $2)" })
pub fn lead(v: $T, o: Over, n: i64 = 1) ?T {
    _ = v;
    _ = o;
    _ = n;
    only_in_queries();
}

/// 把窗口分成 n 组（尽量一样大），给第几组（从 1 起）
@SqlFn(.{ .sql = "NTILE($1)" })
pub fn ntile(n: i64, o: Over) i64 {
    _ = n;
    _ = o;
    only_in_queries();
}

/// 相对排名：(排名 - 1) / (行数 - 1)，只有一行时是 0
@SqlFn(.{ .sql = "PERCENT_RANK()" })
pub fn percent_rank(o: Over) f64 {
    _ = o;
    only_in_queries();
}

/// 累积分布：排在当前行前面和并列的行占几成（0 到 1）
@SqlFn(.{ .sql = "CUME_DIST()" })
pub fn cume_dist(o: Over) f64 {
    _ = o;
    only_in_queries();
}
