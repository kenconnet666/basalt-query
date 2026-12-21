//*
小计和总计（对照 easy-query-ts 的 rollup / cube）：SQL 数据源的查询里编译器（selfhost/front/sema/query_sql.bsl）认出这个模块（单元前缀 query.grouping）
的调用，分组写成 GROUP BY ROLLUP(…) / CUBE(…)。

    import query.grouping;
    from p in posts group p by grouping.rollup(.{ .user = p.user_id, .kind = p.kind }) into g
        select .{ .user = g.key.user, .kind = g.key.kind, .n = g.count() }

结果里多出小计、总计的行，那些行上没参与分组的键是 null——所以 g.key 的每一列都是可空的（rollup / cube 的返回类型就是这样）。
rollup(a, b)：(a, b)、(a)、()；cube(a, b)：(a, b)、(a)、(b)、()。
PostgreSQL 都有；MySQL 只有 rollup（写成 GROUP BY a, b WITH ROLLUP）；SQLite 都没有：渲染时报不支持。
*//

/// 键的每一列都变成可空的（小计、总计的行上是 null）
pub fn Nullable(K: type) type {
    comptime var fs: [#fields(K).len]#StructField = undefined;
    for f, i in #fields(K), [0..) {
        fs[i] = .{ .name = f.name, .type = if (#type_kind(f.type) == .optional) f.type else ?f.type };
    }
    return #Struct(&fs);
}

/// GROUP BY ROLLUP(…)：逐级小计再加总计（只在 SQL 数据源的查询里有意义；这里给类型）
pub fn rollup(k: $K) Nullable(K) {
    return all_null(K, k);
}

/// GROUP BY CUBE(…)：键的每种组合都小计（只在 SQL 数据源的查询里有意义；这里给类型）
pub fn cube(k: $K) Nullable(K) {
    return all_null(K, k);
}

fn all_null(K: type, k: K) Nullable(K) {
    _ = k;
    var out: Nullable(K) = undefined;
    for f in #fields(K) {
        #field(out, f.name) = null;
    }
    return out;
}
