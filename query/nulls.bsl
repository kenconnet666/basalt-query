//*
空值也能比的相等（对照 easy-query-ts 的 eqNullSafe）：SQL 里 `a = b` 碰到 NULL 是“未知”（where 里当 false），内存里 `null == null` 是 true；
要两边一样就写 `nulls.same(a, b)`。查询里编译器（selfhost/front/sema/query_sql.bsl）认出这个模块（单元前缀 query.nulls）的调用，
按方言翻：SQLite `a IS b`、PostgreSQL `a IS NOT DISTINCT FROM b`、MySQL `a <=> b`。

    import query.nulls;
    from u in users where nulls.same(u.age, age) select u      // age 是 null 时找 age 为 NULL 的行

普通的 `==` 照旧翻成 `=`（能用索引；`x == null` 是 IS NULL）。
*//

/// a 和 b 相等，都是 null 也算相等
pub fn same(a: $T, b: T) bool {
    if (#type_kind(T) == .optional) { // 可空的：先看是不是 null（按类型的分支编译期剪掉）
        if (a == null) return b == null;
        if (b == null) return false;
        return a == b; // 上面判过 null：这里两边都是值
    }
    return a == b;
}

test "same：内存里就是 ==，null 和 null 相等" {
    const x: ?i32 = null;
    const y: ?i32 = 3;
    try #expect(same(x, null) and !same(x, y) and same(y, 3));
}
