//*
MySQL 专属的函数（对照 easy-query-ts 的 MySQL.*）：只能写在查询里，别的方言执行时报 error.unsupported。

    import query.mysql.my;
    db.from(User).where(|u| => my.json_contains_at(u.attrs, "\"vip\"", "$.tags") and my.search(u.bio, "easy"))

这里没有的自己声明一个（@query.SqlFn），写法一样。几个路径有一个 / 都有：my.has_path(x, "$.a") or my.has_path(x, "$.b")、… and …。
全文检索要列上有 FULLTEXT 索引；几列一起的照 search 声明一个收几个参数的：`MATCH($1, $2) AGAINST($3)`。
*//

import query.{SqlFn};

/// 文档包含 part（JSON 文本）
@SqlFn(.{ .mysql = "JSON_CONTAINS($1, $2)" })
pub fn json_contains(doc: $T, part: []const u8) bool {
    _ = doc;
    _ = part;
    #panic("only in a query");
}

/// path 处包含 part（JSON 文本），如 `json_contains_at(u.attrs, "\"vip\"", "$.tags")`
@SqlFn(.{ .mysql = "JSON_CONTAINS($1, $2, $3)" })
pub fn json_contains_at(doc: $T, part: []const u8, path: []const u8) bool {
    _ = doc;
    _ = part;
    _ = path;
    #panic("only in a query");
}

/// 有共同的元素或键值对（8.0.17 起）
@SqlFn(.{ .mysql = "JSON_OVERLAPS($1, $2)" })
pub fn json_overlaps(doc: $T, other: []const u8) bool {
    _ = doc;
    _ = other;
    #panic("only in a query");
}

/// JSON 数组里有这个值（8.0.17 起）
@SqlFn(.{ .mysql = "$2 MEMBER OF($1)" })
pub fn has_member(doc: $T, value: $V) bool {
    _ = doc;
    _ = value;
    #panic("only in a query");
}

/// 有这个路径，如 `$.a.b`
@SqlFn(.{ .mysql = "JSON_CONTAINS_PATH($1, 'one', $2)" })
pub fn has_path(doc: $T, path: []const u8) bool {
    _ = doc;
    _ = path;
    #panic("only in a query");
}

/// 全文检索（自然语言）
@SqlFn(.{ .mysql = "MATCH($1) AGAINST($2 IN NATURAL LANGUAGE MODE)" })
pub fn search(text: []const u8, words: []const u8) bool {
    _ = text;
    _ = words;
    #panic("only in a query");
}

/// 全文检索（布尔写法：`+a -b "a b" c*`）
@SqlFn(.{ .mysql = "MATCH($1) AGAINST($2 IN BOOLEAN MODE)" })
pub fn search_boolean(text: []const u8, words: []const u8) bool {
    _ = text;
    _ = words;
    #panic("only in a query");
}

/// 全文检索的相关度，排序用
@SqlFn(.{ .mysql = "MATCH($1) AGAINST($2 IN NATURAL LANGUAGE MODE)" })
pub fn search_rank(text: []const u8, words: []const u8) f64 {
    _ = text;
    _ = words;
    #panic("only in a query");
}
