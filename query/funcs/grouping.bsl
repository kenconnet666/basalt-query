//*
小计和总计（对照 easy-query-ts 的 rollup / cube）：SQL 数据源的查询里（@SqlGroup）分组写成 GROUP BY ROLLUP(…) / CUBE(…)。

    import query.grouping;
    posts.group_by(|p| => grouping.rollup(.{ .user = p.user_id, .kind = p.kind }))
        .select(|g| => .{ .user = g.key.user, .kind = g.key.kind, .n = g.count() })

结果里多出小计、总计的行，那些行上没参与分组的键是 null——所以 g.key 的每一列都是可空的（rollup / cube 的返回类型就是这样）。
rollup(a, b)：(a, b)、(a)、()；cube(a, b)：(a, b)、(a)、(b)、()。
PostgreSQL 都有；MySQL 只有 rollup（写成 GROUP BY a, b WITH ROLLUP）；SQLite 都没有：渲染时报不支持。
*//

import ..model.attrs.{SqlGroup};

/// 键里有小计的记号：空表上也有一行总计，那行的 SUM 是 NULL（g.sum 因此可空；普通的分组至少有一行，不会）
pub const Subtotals = struct {};

/// 键的每一列都变成可空的（小计、总计的行上是 null）
pub fn Nullable(K: type) type {
    comptime var fs: [#fields(K).len]#StructField = undefined;
    for f, i in #fields(K), [0..) {
        fs[i] = .{ .name = f.name, .type = if (#type_kind(f.type) == .optional) f.type else ?f.type };
    }
    return #Struct(&fs, #attr_set(.{Subtotals{}}));
}

/// GROUP BY ROLLUP(…)：逐级小计再加总计（只在 SQL 数据源的查询里有意义；这里给类型）
@SqlGroup(.{ .mode = "rollup" })
pub fn rollup(k: $K) Nullable(K) {
    return all_null(K, k);
}

/// GROUP BY CUBE(…)：键的每种组合都小计（只在 SQL 数据源的查询里有意义；这里给类型）
@SqlGroup(.{ .mode = "cube" })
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
