//*
PostgreSQL 专属的函数（对照 easy-query-ts 的 Pg.*）：只能写在查询里，别的方言执行时报 error.unsupported。

    import query.postgres.pg;
    db.from(User).where(|u| => pg.has_key(u.attrs, "vip") and pg.search(u.bio, "easy -jdbc"))

这里没有的自己声明一个（@query.SqlFn），写法一样。几个键里有一个 / 全都有：pg.has_key(x, "a") or pg.has_key(x, "b")、… and …。
全文检索的配置是 'simple'（只按空白和标点分词）；别的配置要和表达式索引写得一样才走索引，照 search 自己声明一个。
*//

import query.{SqlFn};

/// jsonb 列包含 part（JSON 文本）：`col @> part`
@SqlFn(.{ .postgres = "($1)::jsonb @> ($2)::jsonb" })
pub fn json_contains(doc: $T, part: []const u8) bool {
    _ = doc;
    _ = part;
    #panic("only in a query");
}

/// jsonb 列被 whole（JSON 文本）包含：`col <@ whole`
@SqlFn(.{ .postgres = "($1)::jsonb <@ ($2)::jsonb" })
pub fn json_contained_by(doc: $T, whole: []const u8) bool {
    _ = doc;
    _ = whole;
    #panic("only in a query");
}

/// 顶层有这个键（不写 ? 运算符：和占位符分不清）
@SqlFn(.{ .postgres = "jsonb_exists(($1)::jsonb, $2)" })
pub fn has_key(doc: $T, key: []const u8) bool {
    _ = doc;
    _ = key;
    #panic("only in a query");
}

/// JSONPath 找得到值，如 `$.items[*] ? (@.qty > 2)`
@SqlFn(.{ .postgres = "jsonb_path_exists(($1)::jsonb, CAST($2 AS jsonpath))" })
pub fn path_exists(doc: $T, path: []const u8) bool {
    _ = doc;
    _ = path;
    #panic("only in a query");
}

/// JSONPath 谓词为真，如 `$.level > 2`
@SqlFn(.{ .postgres = "($1)::jsonb @@ CAST($2 AS jsonpath)" })
pub fn path_match(doc: $T, path: []const u8) bool {
    _ = doc;
    _ = path;
    #panic("only in a query");
}

/// 数组列里有 x：`x = ANY(列)`
@SqlFn(.{ .postgres = "$2 = ANY($1)" })
pub fn has(xs: $A, x: $E) bool {
    _ = xs;
    _ = x;
    #panic("only in a query");
}

/// 数组列里 want 的全都有：`列 @> want`
@SqlFn(.{ .postgres = "$1 @> $2" })
pub fn has_all(xs: $A, want: $W) bool {
    _ = xs;
    _ = want;
    #panic("only in a query");
}

/// 数组列里 want 的有一个就行：`列 && want`
@SqlFn(.{ .postgres = "$1 && $2" })
pub fn has_any(xs: $A, want: $W) bool {
    _ = xs;
    _ = want;
    #panic("only in a query");
}

/// 数组列有几个元素（空数组是 0）
@SqlFn(.{ .postgres = "cardinality($1)::bigint" })
pub fn array_len(xs: $A) i64 {
    _ = xs;
    #panic("only in a query");
}

/// 全文检索（websearch_to_tsquery 的写法：`a b`、`"a b"`、`a or b`、`-a`）
@SqlFn(.{ .postgres = "to_tsvector('simple', $1) @@ websearch_to_tsquery('simple', $2)" })
pub fn search(text: []const u8, words: []const u8) bool {
    _ = text;
    _ = words;
    #panic("only in a query");
}

/// 全文检索的相关度，排序用
@SqlFn(.{ .postgres = "ts_rank(to_tsvector('simple', $1), websearch_to_tsquery('simple', $2))::float8" })
pub fn search_rank(text: []const u8, words: []const u8) f64 {
    _ = text;
    _ = words;
    #panic("only in a query");
}
