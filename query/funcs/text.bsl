//*
查询里的文字函数。标准库的字符串方法照写，编译器按数据源的 Methods（下面的 ColMethods）翻成各方言的 SQL：

    db.from(Post).select(|p| => .{ .t = p.title.replace(a, "orm", "ORM"), .at = p.title.index_of("tips"), .no = p.code.pad_start(a, 6, '0') })

标准库没有的在这个模块里，内存里和查询里都能调：

    import query.text;
    db.from(User).where(|u| => text.contains_nocase(u.name, word) or text.matches(u.name, "^(a|b)"))

SQL 按字符数，标准库的 index_of 按字节数：有非 ASCII 的文字时位置不一样（和查询里的 s[i..j] 一样按字符）。
*//

import std.heap;
import std.core.{fmt, mem, regex};
import ..model.attrs.{SqlFn, SqlCall};

/// 按库里的排序规则比较、排序（COLLATE）：`text.collate(p.title, "C") == "x"`、`.order_by(|p| => text.collate(p.title, "utf8mb4_bin"))`。
/// 规则的名字各家不同（PostgreSQL 的 "C"、MySQL 的 "utf8mb4_bin"、SQLite 的 "NOCASE"），是字符串字面量；内存里原样给回来（按字节比）
@SqlCall(.{ .func = "collate" })
pub fn collate(s: []const u8, comptime rule: []const u8) []const u8 {
    _ = rule;
    return s;
}

/// 逗号分隔的一列（"1,5,12"）里有没有 item（整项相等，不是子串）；项的前后不能有空格。能拆成中间表的别这样存：走不了索引
@SqlFn(.{
    .sqlite = "INSTR(',' || $1 || ',', ',' || $2 || ',') > 0",
    .postgres = "STRPOS(',' || $1 || ',', ',' || $2 || ',') > 0",
    .mysql = "FIND_IN_SET($2, $1) > 0"
})
pub fn csv_has(list: []const u8, item: $T) bool {
    var buf: [80]u8 = undefined;
    const want: []const u8 = if (comptime T == []const u8) item else fmt.buf_print(&buf, $"{item}") catch return false;
    var it = list.split(",");
    while (it.next()) |x| {
        if (x == want) return true;
    }
    return false;
}

/// 有几个字（一个汉字算一个）；s.len 是字节数，和内存里一样
@SqlFn(.{ .sqlite = "LENGTH($1)", .sql = "CHAR_LENGTH($1)" })
pub fn char_count(s: []const u8) i64 {
    return chars(s) as i64;
}

/// 前 n 个字符（不够长的原样）
@SqlFn(.{ .sql = "SUBSTR($1, 1, $2)" })
pub fn left(s: []const u8, n: i64) []const u8 {
    return s[0..char_at(s, if (n > 0) n as usize else 0)];
}

/// 后 n 个字符（不够长的原样）
@SqlFn(.{
    .sqlite = "CASE WHEN $2 <= 0 THEN '' WHEN $2 >= LENGTH($1) THEN $1 ELSE SUBSTR($1, LENGTH($1) - $2 + 1) END",
    .postgres = "RIGHT($1, GREATEST($2, 0)::int)",
    .mysql = "RIGHT($1, $2)"
})
pub fn right(s: []const u8, n: i64) []const u8 {
    const have = chars(s);
    const want = if (n > 0) n as usize else 0;
    return s[char_at(s, if (want < have) have - want else 0)..];
}

/// 包含 / 开头 / 结尾，不分大小写（SQLite 只折叠 ASCII 的大小写，同内存里的）；要找的里面的 % _ 不是通配符
@SqlFn(.{
    .sqlite = "INSTR(LOWER($1), LOWER($2)) > 0",
    .postgres = "STRPOS(LOWER($1), LOWER($2)) > 0",
    .mysql = "LOCATE(LOWER($2), LOWER($1)) > 0"
})
pub fn contains_nocase(s: []const u8, part: []const u8) bool {
    if (part.len > s.len) return false;
    for i in [0 .. s.len - part.len + 1) {
        if (same_nocase(s[i .. i + part.len], part)) return true;
    }
    return false;
}

@SqlFn(.{
    .sqlite = "SUBSTR(LOWER($1), 1, LENGTH($2)) = LOWER($2)",
    .postgres = "STARTS_WITH(LOWER($1), LOWER($2))",
    .mysql = "LEFT(LOWER($1), CHAR_LENGTH($2)) = LOWER($2)"
})
pub fn starts_with_nocase(s: []const u8, part: []const u8) bool {
    return part.len <= s.len and same_nocase(s[0..part.len], part);
}

@SqlFn(.{
    .sqlite = "LENGTH($2) = 0 OR SUBSTR(LOWER($1), -LENGTH($2)) = LOWER($2)",
    .postgres = "RIGHT(LOWER($1), LENGTH($2)) = LOWER($2)",
    .mysql = "RIGHT(LOWER($1), CHAR_LENGTH($2)) = LOWER($2)"
})
pub fn ends_with_nocase(s: []const u8, part: []const u8) bool {
    return part.len <= s.len and same_nocase(s[s.len - part.len ..], part);
}

/// 正则（SQLite 没有：渲染时报 unsupported）。各家的正则方言有差别，用常见的写法；写错的正则在内存里不匹配
@SqlFn(.{ .postgres = "$1 ~ $2", .mysql = "REGEXP_LIKE($1, $2, 'c')" })
pub fn matches(s: []const u8, pattern: []const u8) bool {
    var re = regex.compile(heap.gpa(), pattern) catch return false;
    defer re.deinit();
    return re.is_match(s);
}

/// 正则，不分大小写
@SqlFn(.{ .postgres = "$1 ~* $2", .mysql = "REGEXP_LIKE($1, $2, 'i')" })
pub fn matches_nocase(s: []const u8, pattern: []const u8) bool {
    _ = s;
    _ = pattern;
    #panic("text.matches_nocase works in a query only");
}

/// 标准库的字符串、数的方法（std.core.text.str、std.core.math.num）在各方言里怎么写：$1 是字符串本身，$2 起是方法的参数（分配器是 $2 时不用它）。
/// 签名和标准库的一样：条件里的调用照它查参数的个数和类型
pub const ColMethods = struct {
    @SqlFn(.{ .sql = "REPLACE($1, $3, $4)" })
    pub fn replace(s: []const u8, a: mem.Allocator, old: []const u8, new: []const u8) []const u8 {
        return s.replace(a, old, new);
    }

    @SqlFn(.{ .sqlite = "REPLACE(HEX(ZEROBLOB($3)), '00', $1)", .sql = "REPEAT($1, $3)" })
    pub fn repeat(s: []const u8, a: mem.Allocator, n: usize) []const u8 {
        return s.repeat(a, n);
    }

    @SqlFn(.{
        .sqlite = "NULLIF(INSTR($1, $2), 0) - 1",
        .postgres = "NULLIF(STRPOS($1, $2), 0) - 1",
        .mysql = "NULLIF(LOCATE($2, $1), 0) - 1"
    })
    pub fn index_of(s: []const u8, needle: []const u8) ?usize {
        return s.index_of(needle);
    }

    @SqlFn(.{ .sql = "SIGN($1)" })
    pub fn sign(x: $T) T {
        return x.sign();
    }

    // PostgreSQL 的 ROUND 带位数的只收 numeric
    @SqlFn(.{ .postgres = "ROUND(CAST($1 AS NUMERIC), CAST($2 AS INTEGER))", .sql = "ROUND($1, $2)" })
    pub fn round_to(x: $T, digits: i32) T {
        return x.round_to(digits);
    }

    @SqlFn(.{ .sql = "CASE WHEN $1 < $2 THEN -1 WHEN $1 > $2 THEN 1 WHEN $1 = $2 THEN 0 END" })
    pub fn compare(s: []const u8, other: []const u8) i32 {
        return s.compare(other);
    }

    // 够长的原样，不截断（LPAD / RPAD 会截）；fill 是一个字符的码点
    @SqlFn(.{
        .sqlite = "SUBSTR(REPLACE(HEX(ZEROBLOB($3)), '00', CHAR($4)), 1, $3 - LENGTH($1)) || $1",
        .postgres = "REPEAT(CHR($4), ($3 - LENGTH($1))::int) || $1",
        .mysql = "CONCAT(REPEAT(CHAR($4 USING utf8mb4), $3 - CHAR_LENGTH($1)), $1)"
    })
    pub fn pad_start(s: []const u8, a: mem.Allocator, width: usize, fill: u8) []const u8 {
        return s.pad_start(a, width, fill);
    }

    @SqlFn(.{
        .sqlite = "$1 || SUBSTR(REPLACE(HEX(ZEROBLOB($3)), '00', CHAR($4)), 1, $3 - LENGTH($1))",
        .postgres = "$1 || REPEAT(CHR($4), ($3 - LENGTH($1))::int)",
        .mysql = "CONCAT($1, REPEAT(CHAR($4 USING utf8mb4), $3 - CHAR_LENGTH($1)))"
    })
    pub fn pad_end(s: []const u8, a: mem.Allocator, width: usize, fill: u8) []const u8 {
        return s.pad_end(a, width, fill);
    }
};

fn chars(s: []const u8) usize {
    var n: usize = 0;
    for c in s {
        if ((c & 0xC0) != 0x80) n += 1; // 不是 10xxxxxx 的字节各起一个字符
    }
    return n;
}

// 第 n 个字符从哪个字节开始（没有那么多给 s.len）
fn char_at(s: []const u8, n: usize) usize {
    var k: usize = 0;
    for c, i in s, [0..) {
        if ((c & 0xC0) == 0x80) continue;
        if (k == n) return i;
        k += 1;
    }
    return s.len;
}

fn same_nocase(x: []const u8, y: []const u8) bool {
    for c, i in x, [0..) {
        if (lower(c) != lower(y[i])) return false;
    }
    return true;
}

fn lower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

test "逗号分隔的列：整项相等" {
    try #expect(csv_has("1,5,12", 5 as i64)
        and csv_has("1,5,12", 12 as i64)
        and !csv_has("1,5,12", 2 as i64)
        and csv_has("a,b", "b" as []const u8)
        and !csv_has("", 1 as i64));
}

test "内存里的文字函数：按字符取前后几个、不分大小写、正则" {
    try #expect(left("数据库", 2) == "数据"
        and right("数据库", 1) == "库"
        and left("ab", 9) == "ab"
        and right("ab", 9) == "ab"
        and right("ab", 0) == "");
    try #expect(contains_nocase("Hello", "ELL") and !contains_nocase("Hello", "xyz") and contains_nocase("a", ""));
    try #expect(starts_with_nocase("Hello", "hE") and ends_with_nocase("Hello", "LO") and !ends_with_nocase("o", "lo"));
    try #expect(matches("alice", "^(a|b)") and !matches("carol", "^(a|b)"));
}
