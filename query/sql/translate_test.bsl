// 查询表达式树 → Plan → SQL：手写树（编译器那边造的树长这样），对着 easy-query-ts 的写法比 SQL
import std.core.testing;
import std.core.mem;
import ..model.attrs.{Encrypted, Pk, Table};
import ..model.meta.{Meta, MetaOf};
import ..model.relations.{belongs_to, has_many};
import ..model.schema.{many_to_many};

const Company = struct {
    id: i64,
    name: []const u8,
};

const User = struct {
    @Pk id: i64,
    name: []const u8,
    age: ?i32,
    company_id: ?i64,

    pub const relations = comptime .{
        .company = belongs_to(Company, .{ .from = &.{"company_id"}, .to = &.{"id"} }),
    };
};

fn user_meta() *const Meta { return MetaOf(User).get(); }

test "where + order_by + 分页；参数运行时取" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    // users.where(|u| => u.age >= @p0 and u.name.contains("a")).order_by_desc(|u| => u.name).select(u.id, u.name).take(5)
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0 u
        .{ .kind = .field, .a = 0, .s = "age" }, // 1
        .{ .kind = .param, .n = 0 }, // 2
        .{ .kind = .bin, .op = .ge, .a = 1, .b = 2 }, // 3
        .{ .kind = .field, .a = 0, .s = "name" }, // 4
        .{ .kind = .contains, .a = 4, .s = "a" }, // 5
        .{ .kind = .field, .a = 0, .s = "id" }, // 6
    };
    const tree = Tree{
        .nodes = nodes[0..],
        .vars = &.{.{ .name = "u", .meta = user_meta }},
        .wheres = &.{ 3, 5 },
        .orders = &.{.{ .node = 4, .desc = true }},
        .select = &.{ 6, 4 },
        .limit = 5,
    };
    const sel = try translate(a, &tree, &.{.{ .int = 18 }});
    const x = try select(a, ansi, sel);
    try #expect(x.sql == "SELECT t0.\"id\" AS \"c0\", t0.\"name\" AS \"c1\" FROM \"users\" t0 WHERE t0.\"age\" >= ? AND t0.\"name\" LIKE ? ESCAPE '\\' ORDER BY t0.\"name\" DESC LIMIT 5");
    try #expect(x.params.len == 2 and x.params[0].int == 18);
}

test "导航 u.company.name：LEFT JOIN，同一条只连一次" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    // where u.company.name == "x" and u.company.id > 1
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0
        .{ .kind = .field, .a = 0, .s = "company" }, // 1
        .{ .kind = .field, .a = 1, .s = "name" }, // 2
        .{ .kind = .text, .s = "x" }, // 3
        .{ .kind = .bin, .op = .eq, .a = 2, .b = 3 }, // 4
        .{ .kind = .field, .a = 1, .s = "id" }, // 5
        .{ .kind = .int, .n = 1 }, // 6
        .{ .kind = .bin, .op = .gt, .a = 5, .b = 6 }, // 7
        .{ .kind = .field, .a = 0, .s = "id" }, // 8
    };
    const tree = Tree{
        .nodes = nodes[0..],
        .vars = &.{.{ .name = "u", .meta = user_meta }},
        .wheres = &.{ 4, 7 },
        .select = &.{8}
    };
    const x = try select(a, ansi, try translate(a, &tree, &.{}));
    try #expect(x.sql == "SELECT t0.\"id\" AS \"c0\" FROM \"users\" t0 LEFT JOIN \"companys\" t1 ON t0.\"company_id\" = t1.\"id\" WHERE t1.\"name\" = ? AND t1.\"id\" > 1"); // 数的字面量直接写进文本
}

test "不认识的成员是错误" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const nodes = [_]Node{ .{ .kind = .var_, .n = 0 }, .{ .kind = .field, .a = 0, .s = "nope" } };
    const tree = Tree{ .nodes = nodes[0..], .vars = &.{.{ .name = "u", .meta = user_meta }}, .select = &.{1} };
    _ = translate(a, &tree, &.{}) catch return; // 报错才对
    try #expect(false);
}

const Post = struct {
    id: i64,
    user_id: i64,
    title: []const u8,
};

const Author = struct {
    @Pk id: i64,
    name: []const u8,

    pub const relations = comptime .{
        .posts = has_many(Post, .{ .to = &.{"user_id"} }),
    };
};

fn author_meta() *const Meta { return MetaOf(Author).get(); }

test "has_many 的 any / count：相关子查询" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    // authors.where(|u| => u.posts.any(|p| => p.title == "x") and u.posts.count() > 1).select(|u| => u.name)
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0 u
        .{ .kind = .var_, .n = 1 }, // 1 p
        .{ .kind = .field, .a = 1, .s = "title" }, // 2
        .{ .kind = .text, .s = "x" }, // 3
        .{ .kind = .bin, .op = .eq, .a = 2, .b = 3 }, // 4
        .{ .kind = .exists, .n = 1, .a = 0, .s = "posts", .b = 5 }, // 5 （条件在 4，+1）
        .{ .kind = .count, .n = 2, .a = 0, .s = "posts" }, // 6
        .{ .kind = .int, .n = 1 }, // 7
        .{ .kind = .bin, .op = .gt, .a = 6, .b = 7 }, // 8
        .{ .kind = .bin, .op = .and_, .a = 5, .b = 8 }, // 9
        .{ .kind = .field, .a = 0, .s = "name" }, // 10
    };
    const tree = Tree{
        .nodes = nodes[0..],
        .vars = &.{.{ .name = "u", .meta = author_meta }},
        .wheres = &.{9},
        .select = &.{10}
    };
    const x = try select(a, ansi, try translate(a, &tree, &.{}));
    try #expect(x.sql == "SELECT t0.\"name\" AS \"c0\" FROM \"authors\" t0 WHERE EXISTS (SELECT 1 FROM \"posts\" t1 WHERE t1.\"user_id\" = t0.\"id\" AND t1.\"title\" = ?) AND (SELECT COUNT(*) AS \"v\" FROM \"posts\" t2 WHERE t2.\"user_id\" = t0.\"id\") > 1");
}

const Tag = struct { @Pk id: i64, label: []const u8 };

const PostTag = struct { post_id: i64, tag_id: i64 };

@Table(.{ .name = "articles" })
const Article = struct {
    @Pk id: i64,
    title: []const u8,

    pub const relations = comptime .{
        .tags = many_to_many(Tag, .{ .through = PostTag, .through_from = .post_id, .through_to = .tag_id }),
    };
};

fn article_meta() *const Meta { return MetaOf(Article).get(); }

test "many_to_many 的 any：从中间表出发连目标表的相关子查询" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    // articles.where(|a| => a.tags.any(|t| => t.label == "x")).select(|a| => a.title)
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0 a
        .{ .kind = .var_, .n = 1 }, // 1 t
        .{ .kind = .field, .a = 1, .s = "label" }, // 2
        .{ .kind = .text, .s = "x" }, // 3
        .{ .kind = .bin, .op = .eq, .a = 2, .b = 3 }, // 4
        .{ .kind = .exists, .n = 1, .a = 0, .s = "tags", .b = 5 }, // 5
        .{ .kind = .field, .a = 0, .s = "title" }, // 6
    };
    const tree = Tree{
        .nodes = nodes[0..],
        .vars = &.{.{ .name = "a", .meta = article_meta }},
        .wheres = &.{5},
        .select = &.{6}
    };
    const x = try select(a, ansi, try translate(a, &tree, &.{}));
    try #expect(x.sql == "SELECT t0.\"title\" AS \"c0\" FROM \"articles\" t0 WHERE EXISTS (SELECT 1 FROM \"post_tags\" t1 INNER JOIN \"tags\" t2 ON t2.\"id\" = t1.\"tag_id\" WHERE t1.\"post_id\" = t0.\"id\" AND t2.\"label\" = ?)");
}

// 编译期翻：参数留 Expr.param 占位，运行时把 Select.bound 填上再渲染；SQL 和参数要和运行时翻译的一样
const ct_nodes = [_]Node{
    .{ .kind = .var_, .n = 0 }, // 0 u
    .{ .kind = .field, .a = 0, .s = "age" }, // 1
    .{ .kind = .param, .n = 0 }, // 2
    .{ .kind = .bin, .op = .ge, .a = 1, .b = 2 }, // 3
    .{ .kind = .field, .a = 0, .s = "name" }, // 4
    .{ .kind = .field, .a = 0, .s = "company" }, // 5
    .{ .kind = .field, .a = 5, .s = "name" }, // 6
    .{ .kind = .param, .n = 1 }, // 7
    .{ .kind = .bin, .op = .eq, .a = 6, .b = 7 }, // 8
};
const ct_tree = Tree{
    .nodes = ct_nodes[0..],
    .vars = &.{.{ .name = "u", .meta = user_meta }},
    .wheres = &.{ 3, 8 },
    .orders = &.{.{ .node = 4, .desc = true }},
    .select = &.{4},
    .limit = 5,
};

fn plan_at_compile_time() Select {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    return translate_sym(fb.allocator(), &ct_tree) catch #panic("translate failed");
}

const ct_plan: Select = comptime plan_at_compile_time();

test "编译期翻出的 Plan：param 占位，运行时填参数，渲染的 SQL 和参数同运行时翻译的一样" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const vals = [_]Value{ .{ .int = 18 }, .{ .text = "acme" } };
    var sel = ct_plan;
    sel.bound = &vals;
    const x1 = try select(a, ansi, sel);
    const rt = try translate(a, &ct_tree, &vals);
    const x2 = try select(a, ansi, rt);
    try #expect(x1.sql == x2.sql);
    try #expect(x1.params.len == 2 and x1.params[0].int == 18 and x1.params[1].text == "acme");
    try #expect(x1.params.len == x2.params.len);
    // 同一个编译期的 Plan 换一组参数
    const vals2 = [_]Value{ .{ .int = 40 }, .null_ };
    sel.bound = &vals2;
    const x3 = try select(a, ansi, sel);
    try #expect(x3.params[0].int == 40);
}

const Secretive = struct {
    @Pk id: i64,
    @Encrypted ssn: []const u8,
};

fn secretive_meta() *const Meta { return MetaOf(Secretive).get(); }

test "@Encrypted：直接选出来的加密列标成要解密（附加数据是 表.列）；当条件、排序用报 encrypted_column_in_sql" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const nodes = [_]Node{
        .{ .kind = .var_, .n = 0 }, // 0 s
        .{ .kind = .field, .a = 0, .s = "ssn" }, // 1
        .{ .kind = .text, .s = "x" }, // 2
        .{ .kind = .bin, .op = .eq, .a = 1, .b = 2 }, // 3 s.ssn == "x"
        .{ .kind = .field, .a = 0, .s = "id" }, // 4
    };
    const vars = [_]Var{.{ .name = "s", .meta = secretive_meta }};
    const ok_tree = Tree{ .nodes = nodes[0..], .vars = vars[0..], .select = &.{ 4, 1 } };
    const sel = try translate(a, &ok_tree, &.{});
    try #expect(sel.items[0].enc == null
        and sel.items[1].enc.!.key == "default"
        and sel.items[1].enc.!.ad == "secretives.ssn");
    const in_where = Tree{ .nodes = nodes[0..], .vars = vars[0..], .wheres = &.{3}, .select = &.{4} };
    try #expect(if (translate(a, &in_where, &.{})) |_| false else |e| e == error.encrypted_column_in_sql);
    const in_order = Tree{ .nodes = nodes[0..], .vars = vars[0..], .orders = &.{.{ .node = 1 }}, .select = &.{4} };
    try #expect(if (translate(a, &in_order, &.{})) |_| false else |e| e == error.encrypted_column_in_sql);
}
