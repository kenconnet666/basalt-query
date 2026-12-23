//*
运行时一张表写成哪一张（对照 easy-query 的 asTable / asSchema / asTableLink / asTableSegment，easy-query-ts 的 inSchema / withTableLink / tableHint）：
    db.with_table(Blog, .{ .name = "t_blog_2024" })      // 这个会话上 Blog 都是这张表：查询、导航、子查询、写入、建表
    db.in_schema("archive")                              // 每张表都在另一个 schema（MySQL 的库、SQLite ATTACH 进来的库）
    db.from(Blog).as_table("t_blog_2023")                // 只这一处引用（同一个实体的两张分表连在一起时用）
    db.from(Blog).of_sql("select … where star > ?", .{5 as i32}) // 这一处读的是一段原生 SQL
写 SQL 时才换：会话上的对照表按先后一条条盖上去，最后是那一处引用自己的。拦截器、事件里的表名还是实体的。
名字里的点分开 schema 和表：query.table("audit.t_log") 是 "audit"."t_log"。
*//

import std.core.mem;
import std.core.collections.{List};
import .dialect.{Dialect};
import .plan.{TableRef};

/// 表在哪：空的一项不改
pub const TableAt = struct {
    name: []const u8 = "",
    schema: []const u8 = "",
    link: []const u8 = "", // 表名后面的 @链接（Oracle 的 db link）
    raw: ?*const RawSource = null, // 不是表，是一段查询：(…) 别名
    query: ?*const TableRef = null, // 不是表，是另一条查询（派生表、CTE）：子查询直接读一条查询时
    hint: []const u8 = "", // 跟在别名后面的一段 SQL（USE INDEX (…)、INDEXED BY …）：原样写进去

    pub fn empty(self: *const TableAt) bool {
        return self.name.len == 0
            and self.schema.len == 0
            and self.link.len == 0
            and self.hint.len == 0
            and self.raw == null
            and self.query == null;
    }

    /// t 写了的盖住这一份的；名字带着 schema（"audit.t_log"）时拆开
    pub fn over(self: TableAt, t: TableAt) TableAt {
        var out = self;
        if (t.name.len != 0) {
            out.name = t.name;
            for ch, i in t.name, [0..) {
                if (ch != '.') continue;
                out.schema = t.name[0..i];
                out.name = t.name[i + 1 ..];
                break;
            }
        }
        if (t.schema.len != 0) out.schema = t.schema;
        if (t.link.len != 0) out.link = t.link;
        if (t.hint.len != 0) out.hint = t.hint;
        if (t.raw != null) out.raw = t.raw;
        if (t.query != null) out.query = t.query;
        return out;
    }
};

/// 当表用的一段原生 SQL：? 依次是 args（写法见 render.bsl 的 raw）
pub const RawSource = struct { text: []const u8, args: []const RawArg };

/// 会话上的一条：实体的表 table（空的是每一张）换到 at
pub const TableMap = struct { table: []const u8 = "", at: TableAt };

/// 实体的表 table 在这份对照表下是哪一张
pub fn table_at(maps: []const TableMap, table: []const u8) TableAt {
    var out = (TableAt{}).over(.{ .name = table });
    for m in maps {
        if (m.table.len == 0 or m.table == table) out = out.over(m.at);
    }
    return out;
}

/// 写出来："schema"."表"@链接（提示不在这里：它跟在别名后面）
pub fn push_table(out: *List(u8), d: *const Dialect, t: TableAt) void {
    if (t.schema.len != 0) {
        push_ident(out, d, t.schema);
        out.push('.');
    }
    push_ident(out, d, t.name);
    if (t.link.len != 0) {
        out.push('@');
        out.append_slice(t.link);
    }
}

pub fn table_sql(a: mem.Allocator, d: Dialect, t: TableAt) []const u8 {
    var out = List(u8).init(a);
    push_table(&out, &d, t);
    return out.to_owned_slice();
}

/// 标识符加方言的引号，引号字符翻倍
pub fn push_ident(out: *List(u8), d: *const Dialect, name: []const u8) void {
    out.push(d.quote_open);
    for ch in name {
        if (ch == d.quote_close) out.push(ch);
        out.push(ch);
    }
    out.push(d.quote_close);
}

/// 链接不加引号，只认字母、数字、_ $ # 和点
pub fn valid_link(s: []const u8) bool {
    for c in s {
        const ok = (c >= 'a' and c <= 'z')
            or (c >= 'A' and c <= 'Z')
            or (c >= '0' and c <= '9')
            or c == '_'
            or c == '$'
            or c == '#'
            or c == '.';
        if (!ok) return false;
    }
    return true;
}

import std.core.testing;
import .dialect.{ansi};

test "表名：对照表按先后盖、名字里的点是 schema、引用处的最后" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const maps = [_]TableMap{
        .{ .at = .{ .schema = "archive" } },
        .{ .table = "t_blog", .at = .{ .name = "t_blog_2024" } },
        .{ .table = "t_user", .at = .{ .schema = "hot", .link = "far" } }
    };
    try #expect(table_sql(a, ansi, table_at(&maps, "t_blog")) == "\"archive\".\"t_blog_2024\"");
    try #expect(table_sql(a, ansi, table_at(&maps, "t_user")) == "\"hot\".\"t_user\"@far");
    try #expect(table_sql(a, ansi, table_at(&.{}, "audit.t_log")) == "\"audit\".\"t_log\"");
    try #expect(table_sql(a, ansi, table_at(&maps, "audit.t_log")) == "\"archive\".\"t_log\"");
    try #expect(table_sql(
        a,
        ansi,
        table_at(&maps, "t_blog").over(.{ .name = "t_blog_1" })
    ) == "\"archive\".\"t_blog_1\"");
    try #expect(valid_link("remote_db") and !valid_link("bad link"));
}
