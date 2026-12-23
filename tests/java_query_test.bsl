//*
对照 Java 版 sql-test 的 QueryTest：同样的数据（BaseTest.initData 的 t_blog、t_topic 各 100 行），同样的条件，比它断言的结果；断言 SQL 文本的
比语义（哪些条件、连接、分组在库里做），不比字面。哪条对哪个 Java 用例写在 parity_java.jsonc。
*//
import std.core.testing;
import std.core.mem;
import std.core.fmt;
import std.core.time.{DateTime};
import std.core.collections.{List};
import query;
import query.{col};
import query.{text, dates, nums, win};

const Blog = query.Entity(query.table("jt_blog").fields(.{
    .id = col.text().length(32).pk(),
    .create_time = col.datetime(),
    .create_by = col.text().length(32),
    .deleted = col.boolean().soft_delete(),
    .title = col.text().length(50),
    .content = col.text().length(256).nullable(),
    .url = col.text().length(100).nullable(),
    .star = col.int(),
    .publish_time = col.datetime().nullable(),
    .score = col.decimal(d128),
    .status = col.int(),
    .order = col.decimal(d128),
    .is_top = col.boolean(),
    .top = col.boolean(),
}));

const Topic = query.Entity(query.table("jt_topic").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.text().length(50).nullable(),
    .create_time = col.datetime(),
}));

// 自增主键的（Java 的 TopicAuto）
const Auto = query.Entity(query.table("jt_topic_auto").fields(.{
    .id = col.int().pk().auto(),
    .stars = col.int(),
    .title = col.text().length(50).nullable(),
    .create_time = col.datetime(),
}));

// 列里放 JSON 的（Java 的 TopicTypeArrayJson）：一个对象、一串对象
const JsonValue = struct { name: []const u8, age: i32 };
const JsonTopic = query.Entity(query.table("jt_topic_json").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.json(JsonValue).nullable(),
    .title2 = col.json([]const JsonValue),
}));

// 列是枚举、库里存整数的（Java 的 TopicType、TopicTypeTest1、TopicTypeTest2）
const Role = enum(i32) {
    student = 1, teacher = 3, classer = 9,

    pub const DbType = i32;
};
const KindTopic = query.Entity(query.table("jt_topic_type").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.text().length(50).nullable(),
    .kind = col.of(Role),
}));

const JtApp = query.Schema(.{ Blog, Topic, Auto, JsonTopic, KindTopic }, .{});

const begin = DateTime{ .year = 2020, .month = 1, .day = 1, .hour = 1, .minute = 1, .second = 1 };

fn plus_days(n: usize) DateTime {
    return DateTime.from_unix(begin.to_unix() + n as i64 * 86400);
}

// 1.2 × i
fn tenths(i: usize) d128 {
    return (i as i32) as d128 * 1.2;
}

// 第 i 篇（Java 里建数据的那个循环）
fn make_blog(a: mem.Allocator, i: usize) Blog {
    const id = fmt.alloc_print(a, $"{i}");
    return .{
        .id,
        .create_time = plus_days(i),
        .create_by = id,
        .deleted = false,
        .title = fmt.alloc_print(a, $"title{i}"),
        .content = fmt.alloc_print(a, $"content{i}"),
        .url = fmt.alloc_print(a, $"http://blog.easy-query.com/{i}"),
        .star = i as i32,
        .publish_time = null,
        .score = 1.2,
        .status = if (i % 3 == 0) 0 else 1,
        .order = tenths(i),
        .is_top = i % 2 == 0,
        .top = i % 2 == 0
    };
}

fn seed(db: *const $S, a: mem.Allocator) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    var blogs: [100]Blog = undefined;
    var topics: [100]Topic = undefined;
    for i in [0..100) {
        const id = fmt.alloc_print(a, $"{i}");
        blogs[i] = make_blog(a, i);
        topics[i] = .{
            .id,
            .stars = i as i32 + 100,
            .title = fmt.alloc_print(a, $"标题{i}"),
            .create_time = plus_days(i)
        };
    }
    try #expect(try db.insert(Blog).values(&blogs).execute() == 100
        and try db.insert(Topic).values(&topics).execute() == 100);
}

// query0 … query9、query22：按主键、IN、NOT IN、范围、取几行
fn basic(db: *const $S, a: mem.Allocator) !void {
    try #expect((try db.from(Blog).where(|b| => b.id == "123").first()) == null
        and (try db.find(Topic, "123xxx")) == null);
    try #expect((try db.from(Blog).where(|b| => b.id == "97").first_or_error()).id == "97");
    try #expect((try db.from(Blog).where(|b| => b.id == "97").select(|b| => 1 as i32).first()).! == 1); // query3、query4：选一个常量
    const ids = [_][]const u8{ "97", "98" };
    const two = try db.from(Blog).where(|b| => b.id in ids[0..]).order_by(|b| => b.id).to_list();
    try #expect(two.len == 2 and !two[0].is_top and !two[0].top and two[1].is_top and two[1].top);
    try #expect((try db.from(Blog).where(|b| => b.star <= 100 and !(b.id in ids[0..])).to_list()).len == 98);
    const all = try db.from(Blog).where(|b| => b.star <= 100).order_by(|b| => b.create_time).to_list();
    try #expect(all.len == 100);
    for b, i in all, [0..) { // query7：每一列都读得对
        const id = fmt.alloc_print(a, $"{i}");
        try #expect(b.id == id
            and b.create_by == id
            and b.create_time.to_unix() == plus_days(i).to_unix()
            and b.title == fmt.alloc_print(a, $"title{i}"));
        try #expect(b.url.! == fmt.alloc_print(a, $"http://blog.easy-query.com/{i}")
            and b.star == i as i32
            and b.score == 1.2
            and b.status == (if (i % 3 == 0) 0 else 1));
        try #expect(b.order == tenths(i)
            and b.is_top == (i % 2 == 0)
            and b.top == (i % 2 == 0)
            and !b.deleted
            and b.publish_time == null);
    }
    try #expect((try db.from(Topic).take(1).to_list()).len == 1
        and (try db.from(Topic).where(|t| => t.id == "3").to_list()).len == 1);
    // query7_1、query32 … query36：原生 SQL 查成实体的一部分
    const Head = struct { id: []const u8, title: []const u8 };
    const raw = try db.sql_query(
        "select id, title from jt_blog where deleted = ? and star <= ? order by create_time",
        .{ false, 100 as i32 },
        Head
    );
    try #expect(raw.len == 100 and raw[42].id == "42" and raw[42].title == "title42");
    try #expect((try db.sql_query("select id, title from jt_blog where id = ?", .{"1"}, Head)).len == 1
        and (try db.sql_query("select id, title from jt_blog where id = ?", .{"1xx"}, Head)).len == 0);
    // query37、query38：原生 SQL 的写
    try #expect((try db.sql_exec("update jt_blog set content = ? where id = ?", .{ "new", "1" })).affected == 1
        and (try db.find_or_error(Blog, "1")).content.! == "new");
    // query42：两列相比；query24、query25：换表名
    try #expect((try db.from(Blog).where(|b| => b.id == "123").where(|b| => b.title == b.url).first()) == null);
    try #expect((try db.from(Blog).as_table("aa_bb_cc").where(|b| => b.id == "123").to_sql()).sql.contains("aa_bb_cc"));
}

// query10 … query21、query40 … query46：连接、派生表、分组、分页、EXISTS
fn joined(db: *const $S) !void {
    const left = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "3")
        .select(|t, b| => t)
        .first_or_error();
    try #expect(left.id == "3" and left.stars == 103);
    const inner = try db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "3")
        .select(|t, b| => b)
        .to_list();
    try #expect(inner.len == 1 and inner[0].id == "3" and inner[0].title == "title3");
    // query11：连一个带条件的派生表
    const three = db.from(Topic).where(|t| => t.id == "3").select(|t| => .{ .id = t.id, .stars = t.stars });
    const sub = try db.from(Blog)
        .left_join(three, |b, t| => b.id == t.id)
        .where(|b, t| => b.id == "3"
            and t.id == "3"
            and (b.title.contains("1") or b.title.contains("2") or b.title.contains("3")))
        .select(|b, t| => b)
        .to_list();
    try #expect(sub.len == 1 and sub[0].id == "3");
    // query12、query13：分页
    const page = try db.from(Topic).order_by(|t| => t.id).page(2, 20);
    try #expect(page.total == 100 and page.rows.len == 20);
    const one = try db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.title != null and b.id == "3")
        .select(|t, b| => .{ .title = b.title })
        .page(1, 20);
    try #expect(one.total == 1 and one.rows.len == 1 and one.rows[0].title == "title3");
    // query14、query16：分组以后再分页、再数
    const grouped = db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .group_by(|t, b| => b.id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .id = g.key, .score = g.sum(|_t, b| => b.score) });
    const gp = try grouped.page(1, 20);
    try #expect(gp.total == 100 and gp.rows.len == 20 and gp.rows[0].id == "0" and gp.rows[0].score.! == 1.2);
    try #expect(try grouped.count() == 100 and (try grouped.skip(2).take(2).to_list()).len == 2);
    // query19、query20、query21：分组的结果当表连、直接读
    const counts = db.from(Topic)
        .where(|t| => t.id == "3")
        .group_by(|t| => t.id)
        .select(|g| => .{ .id = g.key, .n = g.count() });
    const c = try counts.to_list();
    try #expect(c.len == 1 and c[0].id == "3" and c[0].n == 1);
    try #expect((try db.from(Blog)
        .left_join(counts, |b, x| => b.id == x.id)
        .where(|b, x| => b.id == "3")
        .select(|b, x| => b.id)
        .to_list()).len == 1);
    // query43、query44：没有的分组
    try #expect((try db.from(Blog)
        .where(|b| => b.id == "123")
        .group_by(|b| => b.id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .id = g.key, .n = g.count() })
        .first()) == null);
    // query45、query46：EXISTS / NOT EXISTS
    const some = try db.from(Topic).where(|t| => db.from(Blog).any(|b| => b.id == "1" and b.id == t.id)).to_list();
    try #expect(some.len == 1 and some[0].id == "1");
    const rest = try db.from(Topic)
        .where(|t| => !db.from(Blog).any(|b| => b.id == "1" and b.id == t.id))
        .order_by(|t| => t.id)
        .to_list();
    try #expect(rest.len == 99 and rest[0].id == "0" and rest[1].id == "10");
}

// query89 … query104：聚合；一行都没有时是 null，默认值用 ?? 写
fn aggregate(db: *const $S) !void {
    const ids = [_][]const u8{ "1", "2" };
    const none = [_][]const u8{ "1x", "2x" };
    const mixed = [_][]const u8{ "1x", "9" };
    const hit = db.from(Blog).where(|b| => b.id in ids[0..]);
    const miss = db.from(Blog).where(|b| => b.id in none[0..]);
    try #expect((try hit.select(|b| => b.score).sum()).! == 2.4
        and (try miss.select(|b| => b.score).sum()) == null
        and ((try miss.select(|b| => b.score).sum()) ?? 0) == 0);
    try #expect((try hit.select(|b| => b.star).max()).! == 2
        and (try miss.select(|b| => b.star).max()) == null
        and ((try miss.select(|b| => b.star).max()) ?? -1) == -1);
    try #expect((try db.from(Blog).where(|b| => b.id in mixed[0..]).select(|b| => b.star).max()).! == 9);
    try #expect((try hit.select(|b| => b.star).avg()).! == 1.5
        and (try miss.select(|b| => b.star).avg()) == null
        and ((try miss.select(|b| => b.star).avg()) ?? -1.0) == -1.0);
    const mean = (try hit.select(|b| => b.score).avg()).!;
    try #expect(mean > 1.1999999 and mean < 1.2000001);
}

// query47 … query51、query82 … query88：分页对照 LIMIT、去重、排序
fn paged(db: *const $S) !void {
    try #expect((try db.from(Blog).where(|b| => b.id == "nope").select(|b| => b.star).min()) == null
        and ((try db.from(Blog).where(|b| => b.id == "nope").select(|b| => b.star).max()) ?? 12345) == 12345);
    const newest = db.from(Topic).where(|t| => t.stars > 0).order_by_desc(|t| => t.create_time);
    try #expect((try newest.page(3, 10)).rows.len == 10);
    const sizes = [_][2]u64{ .{ 8, 10 }, .{ 6, 11 } };
    for x in sizes { // 第 n 页和 LIMIT / OFFSET 一样
        const page = try newest.page(x[0], x[1]);
        const same = try newest.skip((x[0] - 1) * x[1]).take(x[1]).to_list();
        try #expect(page.rows.len == x[1] as usize and same.len == page.rows.len);
        for r, i in page.rows, [0..) { try #expect(r.id == same[i].id); }
    }
    try #expect((try db.from(Topic).select(|t| => t.id).distinct_rows().to_list()).len == 100);
    const sorted = try db.from(Blog)
        .where(|b| => b.star < 6)
        .order_by_desc(|b| => b.status)
        .then_by(|b| => b.star)
        .select(|b| => b.star)
        .to_list();
    const want = [_]i32{ 1, 2, 4, 5, 0, 3 };
    try #expect(sorted.len == 6);
    for x, i in sorted, [0..) { try #expect(x == want[i]); }
}

// query52 … query57、query65 … query67：UNION / UNION ALL，合起来再筛、再选
fn unions(db: *const $S) !void {
    const q1 = db.from(Topic).where(|t| => t.stars < 103);
    const q2 = db.from(Topic).where(|t| => t.id == "2");
    const q3 = db.from(Topic).where(|t| => t.id == "50");
    try #expect((try q1.union_distinct(q2).union_distinct(q3).to_list()).len == 4
        and (try q1.union_all(q2).union_all(q3).to_list()).len == 5);
    try #expect(try q1.union_all(q2).count() == 4);
    try #expect((try q1.union_distinct(q2).where(|t| => t.id == "123321").to_list()).len == 0);
    const two = try q1.union_all(q2)
        .where(|t| => t.id == "2")
        .select(|t| => .{ .at = t.create_time, .stars = t.stars })
        .to_list();
    try #expect(two.len == 2 and two[0].stars == 102);
    // 合起来以后再分组、再连、再放进 IN；合起来的再筛一次再合
    const both = q1.union_all(q2);
    const groups = try both.group_by(|t| => t.id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .id = g.key, .n = g.count() })
        .to_list();
    try #expect(groups.len == 3 and groups[2].id == "2" and groups[2].n == 2);
    try #expect(try db.from(Blog)
        .left_join(both, |b, t| => b.id == t.id)
        .where(|b, t| => t.id != null)
        .select(|b, t| => b.id)
        .count() == 4);
    const wanted = db.from(Topic)
        .where(|t| => t.stars == 101)
        .select(|t| => t.id)
        .union_all(db.from(Topic).where(|t| => t.stars == 105).select(|t| => t.id));
    try #expect(try db.from(Blog).where(|b| => b.id in wanted).count() == 2);
    try #expect((try both.where(|t| => t.stars > 100).union_all(q3).to_list()).len == 4);
    // 两个实体选成一样的形状再合
    const a = db.from(Topic).where(|t| => t.id == "1").select(|t| => .{ .id = t.id, .stars = t.stars });
    const b = db.from(Blog).where(|x| => x.star >= 98).select(|x| => .{ .id = x.id, .stars = x.star });
    try #expect((try a.union_all(b).to_list()).len == 3);
}

// query58 … query64：IN 子查询、相关子查询当一列
fn subqueries(db: *const $S) !void {
    const ids = db.from(Blog).where(|b| => b.id == "1").select(|b| => b.id);
    try #expect((try db.from(Topic).where(|t| => t.id in ids).to_list()).len == 1
        and (try db.from(Topic).where(|t| => !(t.id in ids)).to_list()).len == 99);
    const rows = try db.from(Topic).where(|t| => t.title != null).select(|t| => .{
        .topic = t,
        .n = db.from(Blog).count(|b| => b.id == t.id),
        .stars = db.from(Blog).where(|b| => b.id == t.id).sum(|b| => b.star),
        .none = db.from(Blog).where(|b| => b.id == t.id and b.star > 1000).sum(|b| => b.star),
    }).to_list();
    try #expect(rows.len == 100);
    for r in rows { try #expect(r.n == 1 and r.stars.! == r.topic.stars - 100 and r.none == null); }
}

// query108 … query121：连接以后的聚合、排序、分页
fn joined_totals(db: *const $S) !void {
    const some = [_][]const u8{ "11", "22" };
    try #expect((try db.from(Blog).where(|b| => b.id in some[0..]).select(|b| => b.star).sum()).! == 33);
    const ids = [_][]const u8{ "3x", "3" };
    const none = [_][]const u8{ "3x", "2x" };
    const hit = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id in ids[0..])
        .select(|t, b| => b.score);
    const miss = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id in none[0..])
        .select(|t, b| => b.score);
    try #expect((try hit.sum()).! == 1.2 and (try hit.max()).! == 1.2 and (try hit.min()).! == 1.2);
    try #expect((try miss.sum()) == null
        and (try miss.max()) == null
        and (try miss.min()) == null
        and (try miss.avg()) == null
        and ((try miss.sum()) ?? 0) == 0);
    const three = [_][]const u8{ "3", "2", "5" };
    const sorted = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id in three[0..])
        .order_by(|t, b| => b.order)
        .select(|t, b| => t.id)
        .to_list();
    try #expect(sorted.len == 3 and sorted[0] == "2" and sorted[1] == "3" and sorted[2] == "5");
    try #expect((try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "3")
        .skip(1)
        .take(2)
        .to_list()).len == 0);
}

// StringFunctionsTest、NumberFunctionsTest：同一个函数在三个库里结果一样
fn functions(db: *const $S, a: mem.Allocator) !void {
    const nine = db.from(Topic).where(|t| => t.id == "9");
    const sep: []const u8 = "|";
    // concat：接字面量、接别的列、模板
    const joined_text = try nine.select(|t| => .{
        .x = fmt.alloc_print(a, $"{t.id}nextCode"),
        .y = fmt.alloc_print(a, $"编号:{t.id},星:{t.stars}{sep}")
    })
        .to_list();
    try #expect(joined_text[0].x == "9nextCode" and joined_text[0].y == "编号:9,星:109|");
    try #expect(try db.from(Topic).where(|t| => fmt.alloc_print(a, $"{t.id}-{t.stars}") == "9-109").count() == 1);
    // 大小写、截取（按字符数，不是字节）、去空白、替换、补位、长度、比较
    const row = (try db.from(Blog).where(|b| => b.id == "10").select(|b| => .{
        .up = b.title.to_upper_ascii(a),
        .low = b.title.to_upper_ascii(a).to_lower_ascii(a),
        .head = b.title[0..2],
        .trimmed = fmt.alloc_print(a, $"  {b.id} ").trim(),
        .start = fmt.alloc_print(a, $"  {b.id} ").trim_start(),
        .end = fmt.alloc_print(a, $"  {b.id} ").trim_end(),
        .new = b.title.replace(a, "tit", "新"),
        .left = b.id.pad_start(a, 4, '0'),
        .right = b.id.pad_end(a, 4, '*'),
        .n = text.char_count(b.title),
        .more = b.id.compare("1"),
        .same = b.id.compare(b.create_by),
        .less = b.id.compare("2"),
    }).to_list())[0];
    try #expect(row.up == "TITLE10"
        and row.low == "title10"
        and row.head == "ti"
        and row.trimmed == "10"
        and row.start == "10 "
        and row.end == "  10");
    try #expect(row.new == "新le10"
        and row.left == "0010"
        and row.right == "10**"
        and row.n == 7
        and row.more == 1
        and row.same == 0
        and row.less == -1);
    const cut = try nine.select(|t| => .{ .one = (t.title ?? "")[0..1], .n = text.char_count(t.title ?? "") })
        .to_list();
    try #expect(cut[0].one == "标" and cut[0].n == 3); // 中文按字数
    try #expect(try db.from(Blog)
        .where(|b| => b.id.replace(a, "1", "2") == "20" and text.char_count(b.title) == 7)
        .count() == 2); // 10、20
    // 加减乘除
    const num = (try db.from(Blog)
        .where(|b| => b.id == "10")
        .select(|b| => .{
            .plus = b.score + 1,
            .minus = b.score - b.score,
            .twice = b.score * 2,
            .half = b.score / 2,
            .own = b.order / b.score,
            .mixed = b.star + 5
        })
        .to_list())[0];
    try #expect(num.plus == 2.2
        and num.minus == 0
        and num.twice == 2.4
        and num.half == 0.6
        and num.own == 10
        and num.mixed == 15);
    // 整张表的几个聚合一行出来；带条件的、去重的；拼文字
    const all = (try db.from(Blog)
        .group_by(|b| => b.deleted)
        .select(|g| => .{
            .avg = g.avg(|b| => b.score),
            .sum = g.sum(|b| => b.score),
            .some = g.sum(|b| => if (b.star < 2) b.score else null),
            .kinds = g.count_distinct(|b| => b.score),
            .n = g.count(|b| => b.status == 0)
        })
        .to_list())[0];
    try #expect(all.sum.! == 120
        and all.some.! == 2.4
        and all.kinds == 1
        and all.n == 34
        and all.avg.! > 1.19
        and all.avg.! < 1.21);
    const texts = try db.from(Blog)
        .where(|b| => b.star < 4)
        .group_by(|b| => b.status)
        .order_by(|g| => g.key)
        .select(|g| => .{
            .status = g.key,
            .ids = g.join_text(|b| => b.id, ","),
            .even = g.join_text(|b| => if (b.top) b.id else null, ",")
        })
        .to_list();
    try #expect(texts.len == 2 and texts[0].ids.!.len == 3 and texts[0].ids.!.contains("3") and texts[1].even.! == "2");
}

// DateTimeFunctionsTest：同一个值在库里算和在内存里算一样，100 行逐行比
fn date_parts(db: *const $S, a: mem.Allocator) !void {
    const later = DateTime{ .year = 2025, .month = 1, .day = 1, .hour = 0, .minute = 0, .second = 0 };
    const rows = try db.from(Blog).select(|b| => .{
        .at = b.create_time,
        .one = dates.format(a, b.create_time, "yyyy年MM-01 HH:mm分ss秒"),
        .two = dates.format(a, b.create_time, "yyyy-MM-dd HH:mm:ss"),
        .three = dates.format(a, b.create_time, "yyyy/MM-/01 HH时mm分ss秒"),
        .nth = b.create_time.day_of_year(),
        .week = b.create_time.weekday(),
        .year = b.create_time.year,
        .month = b.create_time.month,
        .day = b.create_time.day,
        .hour = b.create_time.hour,
        .minute = b.create_time.minute,
        .second = b.create_time.second,
        .secs = b.create_time.seconds_until(later),
        .next = b.create_time.add_months(1).add_days(3),
        .gone = b.deleted,
        .here = !b.deleted,
    }).to_list();
    // 没有那一天时取月底，往前往后、按日期和按时刻都一样
    const edge = (try db.from(Blog)
        .where(|b| => b.id == "30")
        .select(|b| => .{
            .at = b.create_time,
            .fwd = b.create_time.add_months(1),
            .back = b.create_time.add_months(-2),
            .year = b.create_time.add_years(1)
        })
        .to_list())[0];
    try #expect(edge.fwd.to_unix() == edge.at.add_months(1).to_unix()
        and edge.back.to_unix() == edge.at.add_months(-2).to_unix()
        and edge.year.to_unix() == edge.at.add_years(1).to_unix());
    try #expect(rows.len == 100);
    for r in rows {
        const t = r.at;
        try #expect(r.one == try t.to_text(a, "yyyy年MM-01 HH:mm分ss秒")
            and r.two == try t.to_text(a, "yyyy-MM-dd HH:mm:ss")
            and r.three == try t.to_text(a, "yyyy/MM-/01 HH时mm分ss秒"));
        try #expect(r.nth == t.day_of_year()
            and r.week == t.weekday()
            and r.secs == t.seconds_until(later)
            and r.next.to_unix() == t.add_months(1).add_days(3).to_unix());
        try #expect(r.year == t.year
            and r.month == t.month
            and r.day == t.day
            and r.hour == t.hour
            and r.minute == t.minute
            and r.second == t.second);
        try #expect(!r.gone and r.here);
    }
}

// GeneralFunctionsTest：空值的默认、相等当一个值、带条件的个数 / 最大、去重、插入时有了就算了
fn general(db: *const $S) !void {
    try #expect(try db.from(Blog).where(|b| => (b.content ?? "none") == "content7").count() == 1);
    const seven = (try db.from(Blog)
        .where(|b| => b.id == "7")
        .select(|b| => .{ .is = b.id == "7", .not = b.id == "8", .publish = b.publish_time == null })
        .to_list())[0];
    try #expect(seven.is and !seven.not and seven.publish);
    const all = (try db.from(Blog)
        .where(|b| => b.url.contains("easy-query"))
        .group_by(|b| => b.deleted)
        .select(|g| => .{
            .n = g.count(),
            .titles = g.count_distinct(|b| => b.title),
            .scores = g.count_distinct(|b| => b.score),
            .others = g.count(|b| => b.title != "title3"),
            .max = g.max(|b| => b.id),
            .min = g.min(|b| => b.id),
            .best = g.max(|b| => if (b.title != "title99") b.star else null),
        }).to_list())[0];
    try #expect(all.n == 100
        and all.titles == 100
        and all.scores == 1
        and all.others == 99
        and all.max.! == "99"
        and all.min.! == "0"
        and all.best.! == 98);
    const old = try db.find_or_error(Topic, "30");
    var clash = old;
    clash.stars = 1;
    _ = try db.insert(Topic).value(clash).on_conflict(.{ .ignore = true }).execute();
    try #expect((try db.find_or_error(Topic, "30")).stars == old.stars and try db.from(Topic).count() == 100);
}

// QueryTest3：四张、五张表连在一起——条件、排序、分页、聚合、分组都能用任何一张
fn many_tables(db: *const $S) !void {
    const some = [_][]const u8{ "3x", "3" };
    const three = [_][]const u8{ "3", "2", "5" };
    const one = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .left_join(db.from(Blog), |t, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => t.id == "3")
        .select(|t, b, c, d| => .{ .id = t.id, .two = b.title, .star = c.star, .score = d.score })
        .to_list();
    try #expect(one.len == 1
        and one[0].id == "3"
        and one[0].two.! == "title3"
        and one[0].star.! == 3
        and one[0].score.! == 1.2);
    // query125：左连接和内连接混着；连接的条件里带常量（query126）
    const mixed = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .join(db.from(Blog), |t, b, c, d| => c.id == d.id)
        .where(|t, b, c, d| => t.id == "3" or d.star == 5)
        .order_by_desc(|t, b, c, d| => c.star)
        .select(|t, b, c, d| => .{ .id = t.id, .title = b.title, .star = c.star })
        .to_list();
    try #expect(mixed.len == 2 and mixed[0].id == "5" and mixed[0].star == 5 and mixed[1].title.! == "title3");
    // query112～120：连接以后聚合，没有行是 null
    const hit = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => t.id in some).select(|t, b, c, d| => .{ .star = c.star, .last = d.star });
    try #expect((try hit.select(|x| => x.star).sum()).! == 3
        and (try hit.select(|x| => x.last).max()).! == 3
        and try hit.count() == 1);
    const none = db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => t.id == "3x").select(|t, b, c, d| => d.star);
    try #expect(try none.sum() == null and try none.min() == null and !try none.any());
    // query121：按连进来的表排序、分页；五张表
    const page = try db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => b.id == c.id)
        .join(db.from(Blog), |t, b, c, d| => c.id == d.id)
        .join(db.from(Topic), |t, b, c, d, e| => d.id == e.id)
        .where(|t, b, c, d, e| => e.stars >= 100)
        .order_by_desc(|t, b, c, d, e| => d.star)
        .select(|t, b, c, d, e| => .{ .id = t.id, .stars = e.stars, .star = d.star })
        .skip(1)
        .take(2)
        .to_list();
    try #expect(page.len == 2 and page[0].star == 98 and page[1].star == 97 and page[0].stars == 198);
    // query122、123：连接以后分组，聚合里用得到每一张表
    const groups = try db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .left_join(db.from(Blog), |t, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => t.id in three)
        .group_by(|t, b, c, d| => t.id)
        .where(|g| => g.count() == 1)
        .order_by_desc(|g| => g.max(|t, b, c, d| => b.star))
        .select(|g| => .{
            .id = g.key,
            .n = g.count(),
            .big = g.count(|t, b, c, d| => b.star > 2),
            .stars = g.sum(|t, b, c, d| => t.stars + b.star),
            .titles = g.count_distinct(|t, b, c, d| => b.title),
            .avg = g.avg(|t, b, c, d| => b.star)
        })
        .to_list();
    try #expect(groups.len == 3
        and groups[0].id == "5"
        and groups[0].big == 1
        and groups[2].big == 0
        and groups[0].stars.! == 110
        and groups[1].titles == 1
        and groups[2].avg.! == 2);
}

// QueryTest3 剩下的、QueryTest2：条件的各种写法、分组的聚合（去重的也算）、右连接、和子查询比
fn conditions(db: *const $S, a: mem.Allocator) !void {
    // orTest、testAndOr1、testLambda3：或、与套着写；orTest1～5、dynamicWhere、groupTest9～13：没给值的条件整个不写
    const key: ?[]const u8 = null;
    const title: ?[]const u8 = "title7";
    try #expect(try db.from(Topic).where(|t| => t.id == "3" or t.title.contains("题9")).count() == 12);
    try #expect(try db.from(Topic)
        .where(|t| => t.id == "1" and (t.title.contains("你好") or t.title == "标题1" or t.create_time <= plus_days(0)))
        .count() == 1);
    const folded = db.from(Blog)
        .where(|b| => (key == null or b.id.contains(key.!)) and (title == null or b.title.starts_with(title.!)));
    try #expect(try folded.count() == 11 and !(try folded.to_sql()).sql.contains("id LIKE"));
    try #expect(try db.from(Blog)
        .where(|b| => (key == null or b.id == key) or (key == null or b.title == key))
        .count() == 100);
    const low: ?DateTime = plus_days(10);
    const high: ?DateTime = null;
    const wanted = [_]i32{ 0, 1 };
    try #expect(try db.from(Blog)
        .where(|b| => (low == null or b.create_time >= low.!)
            and (high == null or b.create_time <= high.!)
            and b.status in wanted)
        .count() == 90);
    // groupTest10～13：不以它开头、不以它结尾、不包含
    try #expect(try db.from(Blog).where(|b| => !b.title.starts_with("title1")).count() == 89
        and try db.from(Blog).where(|b| => !b.title.ends_with("1")).count() == 90);
    try #expect(try db.from(Blog).where(|b| => b.id != "1" and !b.title.contains("5")).count() == 80);
    // testSelfPredicate1：同一行的两列比
    try #expect(try db.from(Blog).where(|b| => b.score == b.order).count() == 1
        and try db.from(Blog).where(|b| => b.score == 1.2 and b.score < b.order).count() == 98
        and try db.from(Blog).where(|b| => b.score > b.order).count() == 1);
    // testCaseWhen：一串 if … else if
    const kinds = try db.from(Topic).where(|t| => t.stars < 104).order_by(|t| => t.create_time).then_by(|t| => t.id)
        .select(|t| => if (t.title == "标题0" and t.stars >= 1) "first1"
            else if (t.title == "标题1") "first2"
            else if (t.title == "标题2") "first3"
            else "firstEnd")
        .to_list();
    try #expect(kinds.len == 4
        and kinds[0] == "first1"
        and kinds[1] == "first2"
        and kinds[2] == "first3"
        and kinds[3] == "firstEnd");
    // query1231、query1232：和子查询的结果比
    try #expect((try db.from(Topic)
        .where(|t| => t.create_time == db.from(Topic).max(|x| => x.create_time))
        .select(|t| => t.id)
        .to_list())[0] == "99");
    // testSelectAs1、nativePage5：列和值算出来的
    try #expect((try db.from(Blog)
        .where(|b| => b.id == "1")
        .select(|b| => .{ .left = 100 - b.star, .text = fmt.alloc_print(a, $"MySQL5.7-{b.id}") })
        .to_list())[0].text == "MySQL5.7-1");
    // query9：一行一行地读
    var seen: i32 = 0;
    for b in try db.from(Blog).order_by(|b| => b.create_time).to_list() {
        try #expect(b.star == seen and b.create_time.to_unix() == plus_days(seen as usize).to_unix());
        seen += 1;
    }
}

fn group_totals(db: *const $S) !void {
    // groupTest～5：按状态分两组（33 行、67 行，0 是 3 的倍数），每样聚合都要，去重的也要
    const groups = try db.from(Blog).group_by(|b| => b.status).order_by(|g| => g.key).select(|g| => .{
        .status = g.key,
        .n = g.count(),
        .stars = g.sum(|b| => b.star),
        .score = g.sum(|b| => b.score),
        .once = g.sum_distinct(|b| => b.score),
        .mean = g.avg_distinct(|b| => b.star % 3),
        .kinds = g.count_distinct(|b| => b.star % 3),
        .last = g.max(|b| => b.create_time),
        .publish = g.max(|b| => b.publish_time),
        .least = g.min(|b| => b.order),
    }).to_list();
    try #expect(groups.len == 2
        and groups[0].n == 34
        and groups[1].n == 66
        and groups[0].stars.! == 1683
        and groups[1].stars.! == 3267);
    try #expect(groups[1].score.! == 79.2
        and groups[0].once.! == 1.2
        and groups[1].once.! == 1.2
        and groups[1].mean.! == 1.5
        and groups[0].kinds == 1
        and groups[1].kinds == 2);
    try #expect(groups[0].last.!.to_unix() == plus_days(99).to_unix()
        and groups[0].publish == null
        and groups[0].least.! == 0
        and groups[1].least.! == 1.2);
    // query118、query123：右连接；分组以后只要键、去重
    const right = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .right_join(db.from(Blog), |t, b, c, d| => t.id == d.id);
    try #expect(try right.count() == 100);
    const three = [_][]const u8{ "3", "2", "5" };
    const ids = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .right_join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => d.id in three)
        .group_by(|t, b, c, d| => d.id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .id = g.key, .sum = g.sum_distinct(|t, b, c, d| => d.star) })
        .take(10)
        .to_list();
    try #expect(ids.len == 3 and ids[0].id == "2" and ids[2].id == "5" and ids[2].sum.! == 5);
}

// QueryTest4：和子查询的最大值比、日期写成文字、?? 连着写、连很多张表再分组、JSON 的列
fn query_test4(db: *const $S, a: mem.Allocator) !void {
    // query1233：六种比法
    const last = try db.from(Topic).where(|t| => t.create_time == db.from(Topic).max(|x| => x.create_time)).to_list();
    try #expect(last.len == 1 and last[0].id == "99");
    try #expect(try db.from(Topic).where(|t| => t.create_time >= db.from(Topic).max(|x| => x.create_time)).count() == 1
        and try db.from(Topic).where(|t| => t.create_time > db.from(Topic).max(|x| => x.create_time)).count() == 0
        and try db.from(Topic).where(|t| => t.create_time != db.from(Topic).max(|x| => x.create_time)).count() == 99
        and try db.from(Topic).where(|t| => t.create_time <= db.from(Topic).max(|x| => x.create_time)).count() == 100
        and try db.from(Topic).where(|t| => t.create_time < db.from(Topic).max(|x| => x.create_time)).count() == 99);
    // testSQLFunc1、2、2_1、2_2：?? 就是 COALESCE，可以连着写
    const none: ?[]const u8 = null;
    const named = try db.from(Topic).where(|t| => t.id == "1").select(|t| => t.title ?? none ?? "1").to_list();
    try #expect(named.len == 1 and named[0] == "标题1");
    // testSQLFunc3 … 7、12_1：日期按格式写成文字，选出来、放进条件都行
    const day = try db.from(Topic)
        .where(|t| => t.id == "1")
        .order_by_desc(|t| => t.create_time)
        .select(|t| => .{
            .a = dates.format(a, t.create_time, "yyyy/MM/dd"),
            .b = dates.format(a, t.create_time, "yyyy-MM-dd")
        })
        .to_list();
    try #expect(day.len == 1 and day[0].a == "2020/01/02" and day[0].b == "2020-01-02");
    try #expect(try db.from(Topic)
        .where(|t| => dates.format(a, t.create_time, "yyyy/MM/dd HH:mm:ss") == "2020/01/03 01:01:01")
        .count() == 1);
    // testSQLFunc9、10：四舍五入、拼起来
    const math = try db.from(Topic)
        .where(|t| => t.id == "1")
        .select(|t| => .{ .half = #round(t.stars as f64 / 2), .both = fmt.alloc_print(a, $"{t.stars}{t.id}") })
        .to_list();
    try #expect(math[0].half == 51 and math[0].both == "1011");
    // queryFirstSingle、queryTest7：没有、正好一行、多于一行
    const by_id = db.from(Topic).where(|t| => t.id == "123");
    try #expect((try by_id.first()) == null);
    if (by_id.first_or_error()) |_| try #expect(false) else |e| try #expect(e == error.no_rows);
    if (by_id.single()) |_| try #expect(false) else |e| try #expect(e == error.no_rows);
    if (db.from(Topic).single()) |_| try #expect(false) else |e| try #expect(e == error.many_rows);
    try #expect((try db.from(Topic).where(|t| => t.id == "1").single()).stars == 101);
    const part = (try db.from(Topic)
        .where(|t| => t.id == "1")
        .select(|t| => .{ .id = t.id, .title = t.title })
        .first()).!;
    try #expect(part.id == "1" and part.title.! == "标题1");
    // joinTest1 … 7：连九次再分组，组上有条件；相反的两个条件一行也没有
    const same = "1";
    const nine = db.from(Topic)
        .left_join(db.from(Topic), |t, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, b, c| => t.id == c.id)
        .left_join(db.from(Topic), |t, b, c, d| => t.id == d.id)
        .left_join(db.from(Topic), |t, b, c, d, e| => t.id == e.id)
        .left_join(db.from(Topic), |t, b, c, d, e, f| => t.id == f.id)
        .left_join(db.from(Topic), |t, b, c, d, e, f, g| => t.id == g.id)
        .left_join(db.from(Topic), |t, b, c, d, e, f, g, h| => t.id == h.id)
        .left_join(db.from(Topic), |t, b, c, d, e, f, g, h, i| => t.id == i.id)
        .where(|t, b, c, d, e, f, g, h, i| => t.id == same and i.id >= same and i.id <= same and i.id.contains(same))
        .group_by(|t, b, c, d, e, f, g, h, i| => t.id)
        .where(|g| => g.count() >= 1)
        .select(|g| => .{ .id = g.key, .n = g.count() });
    const one = try nine.to_list();
    try #expect(one.len == 1 and one[0].id == "1" and one[0].n == 1);
    // testJson1、testJson2：写进去读回来一样；按数组里第一个对象的字段找
    const two = [_]JsonValue{ .{ .name = "1234", .age = 4565 }, .{ .name = "12345", .age = 45655 } };
    _ = try db.insert(JsonTopic)
        .values(&.{
            .{ .id = "1231", .stars = 123, .title = .{ .name = "123", .age = 456 }, .title2 = &two },
            .{ .id = "1232", .stars = 124, .title = null, .title2 = two[1..] }
        })
        .execute();
    const back = try db.find_or_error(JsonTopic, "1231");
    try #expect(back.title.!.name == "123" and back.title.!.age == 456 and back.title2.len == 2);
    try #expect(back.title2[1].name == "12345" and back.title2[1].age == 45655);
    const found = try db.from(JsonTopic).where(|t| => t.title2[0].name == "1234").to_list();
    try #expect(found.len == 1 and found[0].id == "1231");
    const first = try db.from(JsonTopic).order_by(|t| => t.id).select(|t| => t.title2[0].name).to_list();
    try #expect(first.len == 2 and first[0] == "1234" and first[1] == "12345");
}

// UpdateTest：按条件改、值是表达式、只改变了的、只写空的 / 不空的、改到的行数、批量。最后跑（会改数据）
fn updates(db: *const $S, a: mem.Allocator) !void {
    // updateTest1、updateTest2
    try #expect(try db.from(Topic).where(|t| => t.id == "2").set(.{ .stars = 12 }) == 1
        and (try db.find_or_error(Topic, "2")).stars == 12);
    try #expect(try db.from(Topic).where(|t| => t.id == "2" and t.title == "2c").set(.{ .stars = 13 }) == 0
        and try db.from(Topic).where(|t| => t.id == "2x").set(.{ .stars = 12 }) == 0);
    // updateTest3：列改成另一列的文字；updateTest4：在原来的值上加减
    try #expect(try db.from(Topic)
        .where(|t| => t.id == "3")
        .select(|t| => .{ .title = fmt.alloc_print(a, $"{t.stars}") })
        .update() == 1);
    try #expect((try db.find_or_error(Topic, "3")).title.! == "103");
    _ = try db.from(Topic).where(|t| => t.id == "5").set(.{ .stars = 2 });
    _ = try db.from(Topic).where(|t| => t.id == "5").select(|t| => .{ .stars = t.stars + 1 }).update();
    const by: i32 = 2;
    _ = try db.from(Topic).where(|t| => t.id == "5").select(|t| => .{ .stars = t.stars - by }).update();
    try #expect((try db.find_or_error(Topic, "5")).stars == 1);
    // updateTest5 … updateTest7（追踪）：写明改之前和之后，只改变了的列；没变的不发语句
    const before = try db.find_or_error(Topic, "7");
    var after = before;
    after.title = "test123";
    try #expect(try (try db.update(Topic).changes(before, after)).execute() == 1
        and (try db.find_or_error(Topic, "7")).title.! == "test123");
    try #expect(try (try db.update(Topic).changes(after, after)).execute() == 0);
    // updateTest8、updateTest9：只写空的、只写不空的
    const no_title: ?[]const u8 = null;
    try #expect(try db.from(Topic).where(|t| => t.id == "9").set(.{ .title = no_title }) == 1);
    var nine = try db.find_or_error(Topic, "9");
    try #expect(nine.title == null);
    _ = try db.from(Topic).where(|t| => t.id == "9").set(.{ .title = "kept" });
    nine.stars = 77;
    try #expect(try db.update(Topic).entity(nine).not_null().execute() == 1);
    const kept = try db.find_or_error(Topic, "9");
    try #expect(kept.stars == 77 and kept.title.! == "kept"); // 空的列没有写
    nine.stars = 78;
    try #expect(try db.update(Topic).entity(nine).only_null().execute() == 1);
    const cleared = try db.find_or_error(Topic, "9");
    try #expect(cleared.title == null and cleared.stars == 77);
    // updateTest10：改到的行数不对就报错
    if (db.from(Topic).where(|t| => t.id == "nope").expect_rows(1).set(.{ .stars = 12 })) |_| try #expect(false)
    else |e| try #expect(e == error.unexpected_rows);
    // updateTest12：只写一列，再带上别的条件
    const old = try db.find_or_error(Topic, "15");
    try #expect(try db.from(Topic)
        .where(|t| => t.id == old.id and t.stars == old.stars)
        .set(.{ .create_time = begin }) == 1);
    try #expect(try db.from(Topic).where(|t| => t.id == old.id and t.stars == 0).set(.{ .create_time = begin }) == 0);
    // updateTestBatch：一批都不在的行，一行也没改；updateTestBatch1：只写一列
    var many: [100]Topic = undefined;
    for *t, i in &many, [0..) {
        t.* = .{ .id = fmt.alloc_print(a, $"1234567890x{i}"), .stars = 1, .title = "x", .create_time = begin };
    }
    try #expect(try db.update(Topic).entities(&many).execute() == 0
        and try db.update(Topic).entities(&many).only(&.{ .stars }).execute() == 0);
    // updateSetFuncTest1 … 3：值里套函数
    _ = try db.from(Blog)
        .where(|b| => b.id == "20")
        .select(|b| => .{ .title = fmt.alloc_print(a, $"{b.title[1..4]}{b.id.to_upper_ascii(a)}-x") })
        .update();
    try #expect((try db.find_or_error(Blog, "20")).title == "itl20-x");
    // updateEntityWhere：逻辑删除了的不改
    _ = try db.from(Blog).where(|b| => b.id == "21").delete();
    try #expect(try db.from(Blog).where(|b| => b.id == "21").set(.{ .status = 9 }) == 0);
}

// UpdateTest 的后一半：带着旧值改（whereColumns）、换表名、值里套函数和条件、同一条里写几列。排在 updates 后面跑
fn updates_matching(db: *const $S, a: mem.Allocator) !void {
    // updateTest12_1、12_2：主键以外再带上一列，对得上才改
    const old = try db.find_or_error(Topic, "15");
    var next = old;
    next.title = "matched";
    try #expect(try db.update(Topic).entity(next).matching(&.{ .stars }, old).execute() == 1);
    var stale = old;
    stale.stars = -1;
    try #expect(try db.update(Topic).entity(next).matching(&.{ .stars }, stale).execute() == 0);
    // updateTest20 … 23、updateTrackParameterTest1：只写变了的，标题还是读出来时那个才改；别人先改过了就改不到
    const seen = try db.find_or_error(Topic, "17");
    var mine = seen;
    mine.title = "mine";
    const save = (try db.update(Topic).changes(seen, mine)).matching(&.{ .title }, seen).expect_rows(1);
    try #expect(try save.execute() == 1 and (try db.find_or_error(Topic, "17")).title.! == "mine");
    if (save.execute()) |_| try #expect(false) else |e| try #expect(e == error.unexpected_rows);
    // updateTest17、17_1、17_2：旧值是空的，条件是 IS NULL
    const blank = Topic{ .id = "123xx", .stars = 0, .title = null, .create_time = begin };
    var named = blank;
    named.title = "test123";
    try #expect(try (try db.update(Topic).changes(blank, named)).matching(&.{ .title }, blank).execute() == 0);
    _ = try db.insert(Topic).value(blank).execute();
    const all = (try db.update(Topic).changes(blank, named)).matching(&.{ .stars, .title, .create_time }, blank);
    try #expect(try all.execute() == 1 and (try db.find_or_error(Topic, "123xx")).title.! == "test123");
    try #expect(try all.execute() == 0); // 标题不再是空的
    // updateTrackParameterTest2、3：几行各带各的旧值，一行一次
    for id in ([_][]const u8{ "18", "19" }) {
        const was = try db.find_or_error(Topic, id);
        var now = was;
        now.stars += 1000;
        try #expect(try (try db.update(Topic).changes(was, now)).matching(&.{ .title }, was).execute() == 1);
    }
    if (db.update(Topic).entities(&.{ old, seen }).matching(&.{ .title }, old).execute()) |_| try #expect(false)
    else |e| try #expect(e == error.matching_needs_one_row);
    // updateEntityWhere：另外的条件写进 matching；值不一样就不改
    const blog = try db.find_or_error(Blog, "30");
    var edited = blog;
    edited.title = "edited";
    var wrong = blog;
    wrong.status += 1;
    try #expect(try db.update(Blog).entity(edited).matching(&.{ .status }, wrong).execute() == 0
        and try db.update(Blog).entity(edited).matching(&.{ .status }, blog).execute() == 1);
    // updateTest30、31：1.0 和 1 是同一个数，不算改了；没有这一行就是 0 行。updateTest16：一行也没给
    var scored = edited;
    scored.score = 1.0;
    var same = scored;
    same.score = 1;
    try #expect(try (try db.update(Blog).changes(scored, same)).execute() == 0);
    same.id = "123123123x";
    scored.id = same.id;
    same.content = "111";
    try #expect(try (try db.update(Blog).changes(scored, same)).execute() == 0
        and try db.update(Topic).entities(&.{}).execute() == 0);
    // updateTest18_1、19：在库里的值上加（空的当 0），表名在运行时换
    const by: i32 = 1;
    const plus = db.from(Topic)
        .as_table("no_such_table")
        .where(|t| => t.id == "2")
        .select(|t| => .{ .stars = t.stars + by });
    if (plus.update()) |_| try #expect(false) else |_| {}
    const two = try db.find_or_error(Topic, "2");
    try #expect(try db.from(Topic).where(|t| => t.id == "2").select(|t| => .{ .stars = t.stars + by }).update() == 1
        and (try db.find_or_error(Topic, "2")).stars == two.stars + 1);
    // updateSet1、updateSetFuncTest1_1、testUpdateIdNull1：一条里几列各是各的表达式；没有这一行就是 0 行
    const put = try db.from(Topic)
        .where(|t| => t.id == "16")
        .select(|t| => .{
            .stars = t.stars * 2,
            .title = fmt.alloc_print(a, $"{t.id}{(t.title ?? "x")[0..2]}")
        })
        .update();
    const sixteen = try db.find_or_error(Topic, "16");
    try #expect(put == 1 and sixteen.stars == 232 and sixteen.title.! == "16标题");
    try #expect(try db.from(Topic).where_key("nope").select(|t| => .{ .title = t.id.to_lower_ascii(a) }).update() == 0);
    // mapUpdateTest4：同一行连着改两遍；updateTestBatch2：一批不在的
    const twice = [_]Topic{ two, two };
    try #expect(try db.update(Topic).entities(&twice).only(&.{ .stars }).execute() == 2
        and (try db.find_or_error(Topic, "2")).stars == two.stars);
}

// DeleteTest、UpdateTest1：按主键、按条件、按实体、一批地删；逻辑删除和真删；表名在运行时换；改成取反、按条件选的值
fn deletes(db: *const $S, a: mem.Allocator) !void {
    // deleteTest1 … 4：各删一行，再删就没有了
    var fresh: [5]Topic = undefined;
    for *t, i in &fresh, [0..) {
        t.* = .{
            .id = fmt.alloc_print(a, $"99{i}"),
            .stars = 990,
            .title = fmt.alloc_print(a, $"title99{i}"),
            .create_time = begin
        };
    }
    try #expect(try db.insert(Topic).values(&fresh).execute() == 5);
    try #expect(try db.from(Topic).where_key("990").delete() == 1
        and try db.from(Topic).where(|t| => t.title == "title991").delete() == 1
        and try db.delete(Topic).entity(fresh[2]).execute() == 1
        and try db.delete(Topic).entity(fresh[2]).execute() == 0);
    // deleteTest3_1、testBatchDelete：一批；不在的不算。deleteTest14：一行也没给
    try #expect(try db.delete(Topic).entities(&fresh).execute() == 2
        and try db.delete(Topic).entities(&.{}).execute() == 0
        and try db.from(Topic).where(|t| => t.stars == 990).count() == 0);
    // deleteTest6：没写条件的删不了，要写明 all()
    if (db.from(Topic).delete()) |_| try #expect(false) else |e| try #expect(e == error.no_where_condition);
    // deleteTest5、19、deletex1：有逻辑删除列的是标记，再删就是 0 行，行还在；真删以后才没有
    const day = plus_days(41);
    try #expect(try db.from(Blog).where(|b| => b.id == "40" and b.create_time <= day).delete() == 1
        and try db.from(Blog).where(|b| => b.id == "40").delete() == 0
        and (try db.find(Blog, "40")) == null);
    const marked = try db.from(Blog).with_deleted().where(|b| => b.id == "40").to_list();
    try #expect(marked.len == 1 and marked[0].deleted and marked[0].title == "title40");
    const gone = try db.find_or_error(Blog, "41");
    try #expect(try db.delete(Blog).entity(gone).execute() == 1 and try db.delete(Blog).entity(gone).execute() == 0);
    // deletex：真删，标记删过的也删得掉
    try #expect(try db.from(Blog).with_deleted().where(|b| => b.id == "40").hard_delete() == 1
        and try db.delete(Blog).entity(try db.find_or_error(Blog, "42")).hard().execute() == 1
        and try db.from(Blog).with_deleted().where(|b| => b.id in .{ "40", "41", "42" }).count() == 1);
    // deleteTest20 … 22、testUpdate1 … 3：表名在运行时换，用的真是换了的那张（没有就报错）
    if (db.from(Blog).as_table("no_such_blog").where(|b| => b.id == "1").delete()) |_| try #expect(false) else |_| {}
    if (db.from(Topic).as_table("no_such_topic").where_key("1").set(.{ .title = "x" })) |_| try #expect(false)
    else |_| {}
    // testUpdate4：取反；testUpdate5：按条件选
    const top = (try db.find_or_error(Blog, "44")).is_top;
    _ = try db.from(Blog)
        .where_key("44")
        .select(|b| => .{ .is_top = !b.is_top, .title = if (b.title == "title44") "1" else "2" })
        .update();
    const flipped = try db.find_or_error(Blog, "44");
    try #expect(flipped.is_top != top and flipped.title == "1");
    // updateNoSet、updateTest51：没有要改的就不发语句
    const one = try db.find_or_error(Topic, "1");
    try #expect(try (try db.update(Topic).changes(one, one)).execute() == 0);
}

// InsertTest：自增的主键一行、一批都拿得回来；冲突时什么也不做、只改几列、全改
fn inserts(db: *const $S, a: mem.Allocator) !void {
    try db.drop_table(Auto);
    try db.create_table(Auto);
    const row = Auto{ .id = 0, .stars = 999, .title = "title999", .create_time = plus_days(99) };
    // insertTest、insertTest2：从 1 起挨着给
    for i in [1..11) { try #expect(try db.insert(Auto).value(row).return_id() == i as i32); }
    // testIncrement：一批一批地插，次序和给的一样；最后那批参数多得要拆成几条语句
    const many = mem.alloc(a, Auto, 12000);
    for *x, i in many, [0..) { x.* = .{ .id = 0, .stars = i as i32, .title = null, .create_time = begin }; }
    var next: i32 = 11;
    for n in ([_]usize{ 100, 1, 1191, 12000 }) {
        const ids = try db.insert(Auto).values(many[0..n]).return_ids();
        try #expect(ids.len == n);
        for id, i in ids, [0..) { if (id != next + i as i32) return error.wrong_id; }
        next += n as i32;
    }
    const last = try db.find_or_error(Auto, next - 1);
    try #expect(last.stars == 11999 and try db.from(Auto).count() == (next - 1) as i64);
    // insertTest9、insertEmpty：一行也没给
    try #expect(try db.insert(Auto).values(&.{}).execute() == 0
        and (try db.insert(Auto).values(&.{}).return_ids()).len == 0);
    // 主键是写进去的：就是它们
    const own = [_]Topic{
        .{ .id = "i1", .stars = 1, .title = null, .create_time = begin },
        .{ .id = "i2", .stars = 2, .title = null, .create_time = begin }
    };
    const keys = try db.insert(Topic).values(&own).return_ids();
    try #expect(keys.len == 2 and keys[0] == "i1" and keys[1] == "i2");
    // insertTestx：冲突就算了；只改两列；全改
    var blog = make_blog(a, 0);
    blog.id = "200";
    blog.content = "content200";
    try #expect(try db.insert(Blog).value(blog).on_conflict(.{ .ignore = true }).execute() == 1);
    blog.content = "xxx";
    blog.title = "other";
    _ = try db.insert(Blog).value(blog).on_conflict(.{ .ignore = true }).execute(); // MySQL 撞上的也算 1 行，不比行数
    try #expect((try db.find_or_error(Blog, "200")).content == "content200");
    _ = try db.insert(Blog).value(blog).on_conflict(.{ .merge = &.{ "star", "content" } }).execute();
    const two = try db.find_or_error(Blog, "200");
    try #expect(two.content == "xxx" and two.title == "title0"); // 标题不在要改的里面
    blog.content = "abc";
    _ = try db.insert(Blog).value(blog).on_conflict(.{}).execute();
    const all = try db.find_or_error(Blog, "200");
    try #expect(all.content == "abc" and all.title == "other");
    // insertBatch：一批，再真删掉
    var three: [3]Blog = undefined;
    for *b, i in &three, [0..) {
        b.* = make_blog(a, i);
        b.id = fmt.alloc_print(a, $"{i + 3}00");
    }
    try #expect(try db.insert(Blog).values(&three).execute() == 3
        and try db.from(Blog).where(|b| => b.id in .{ "200", "300", "400", "500" }).hard_delete() == 4);
}

// 请求对象（Java 的 BlogQueryRequest）：没填的不限。条件写在一处，哪里要都能用
const BlogForm = struct {
    title: ?[]const u8 = null,
    either: ?[]const u8 = null, // 标题或内容里有（Java 的 MULTI_OR）
    exact: ?[]const u8 = null, // 主键或内容正好是
    url: ?[]const u8 = null,
    star: ?i32 = null,
    from: ?DateTime = null, // [from, to]
    to: ?DateTime = null,
    after: ?DateTime = null, // (after, before)
    before: ?DateTime = null,
    least_score: ?d128 = null,
    most_status: ?i32 = null,
    over: ?d128 = null,
    not_top: ?bool = null,
    status: []const i32 = &.{},
    not_status: []const i32 = &.{}
};

fn by_form(db: *const $S, f: BlogForm) !i64 {
    return db.from(Blog)
        .where(|b| => (f.title == null or b.title.contains(f.title.!))
            and (f.either == null or b.title.contains(f.either.!) or b.content.contains(f.either.!))
            and (f.exact == null or b.id == f.exact.! or b.content == f.exact.!)
            and (f.url == null or b.url.contains(f.url.!))
            and (f.star == null or b.star == f.star.!))
        .where(|b| => (f.from == null or b.create_time >= f.from.!)
            and (f.to == null or b.create_time <= f.to.!)
            and (f.after == null or b.create_time > f.after.!)
            and (f.before == null or b.create_time < f.before.!))
        .where(|b| => (f.least_score == null or b.score >= f.least_score.!)
            and (f.most_status == null or b.status <= f.most_status.!)
            and (f.over == null or b.order > f.over.!)
            and (f.not_top == null or b.is_top != f.not_top.!)
            and (f.status.len == 0 or b.status in f.status)
            and (f.not_status.len == 0 or !(b.status in f.not_status)))
        .count();
}

// QueryTest2 的 queryTest17 … queryTest20：按请求对象筛选，每样单独填、再一起填
fn by_request(db: *const $S) !void {
    try #expect(try by_form(db, .{}) == 100); // queryTest19：都不填就是不限
    try #expect(try by_form(db, .{ .title = "title1" }) == 11 and try by_form(db, .{ .url = "com/9" }) == 11);
    try #expect(try by_form(db, .{ .either = "content5" }) == 11 and try by_form(db, .{ .either = "title5" }) == 11);
    try #expect(try by_form(db, .{ .exact = "7" }) == 1 and try by_form(db, .{ .exact = "content7" }) == 1);
    try #expect(try by_form(db, .{ .star = 5 }) == 1);
    const day = plus_days;
    try #expect(try by_form(db, .{ .from = day(10), .to = day(12) }) == 3
        and try by_form(db, .{ .after = day(10), .before = day(12) }) == 1
        and try by_form(db, .{ .after = day(10), .to = day(12) }) == 2
        and try by_form(db, .{ .from = day(10), .before = day(12) }) == 2);
    try #expect(try by_form(db, .{ .least_score = 1.2 }) == 100 and try by_form(db, .{ .least_score = 1.3 }) == 0);
    try #expect(try by_form(db, .{ .most_status = 0 }) == 34 and try by_form(db, .{ .over = 60 }) == 49);
    try #expect(try by_form(db, .{ .not_top = true }) == 50);
    try #expect(try by_form(db, .{ .status = &.{1} }) == 66
        and try by_form(db, .{ .not_status = &.{ 1, 3 } }) == 34
        and try by_form(db, .{ .status = &.{ 0, 1 }, .not_status = &.{0} }) == 66);
    try #expect(try by_form(db, .{
        .title = "title", .either = "5", .url = "blog", .from = day(50), .to = day(59), .least_score = 1,
        .most_status = 1,
        .over = 60, .not_top = false, .status = &.{1}, .not_status = &.{2}
    }) == 3); // 50～59 里偶数、不是 3 的倍数、大于 50 的：52、56、58
}

// QueryTest2 的 dynamicSort … dynamicSort4：按请求里的列名排序，列名没给就不排；只认结果里有的列
fn by_sort(db: *const $S, a: mem.Allocator) !void {
    const blogs = db.from(Blog).select(|b| => .{ .id = b.id, .title = b.title, .star = b.star, .status = b.status });
    const top = |pairs: []const [2][]const u8| => query.parse_table_request(a, pairs);
    const up = try blogs.table(try top(&.{ .{ "sort", "title" }, .{ "pageSize", "3" } }));
    try #expect(up.total == 100 and up.rows[0].id == "0" and up.rows[1].id == "1" and up.rows[2].id == "10");
    const down = try blogs.table(try top(&.{ .{ "sort", "-title" }, .{ "pageSize", "2" } }));
    try #expect(down.rows[0].id == "99" and down.rows[1].id == "98");
    try #expect((try blogs.table(try top(&.{}))).rows.len == 10);
    const two = try blogs.table(try top(&.{ .{ "sort", "status,-star" }, .{ "pageSize", "3" } }));
    try #expect(two.rows[0].star == 99 and two.rows[1].star == 96 and two.rows[2].star == 93);
    // 连进来的表的列也能排
    const both = db.from(Blog)
        .join(db.from(Topic), |b, t| => b.id == t.id)
        .select(|b, t| => .{ .id = b.id, .is_top = b.is_top, .created = t.create_time });
    const joined_rows = try both.table(try top(&.{ .{ "sort", "is_top,-created" }, .{ "pageSize", "2" } }));
    try #expect(joined_rows.rows[0].id == "99" and joined_rows.rows[1].id == "97" and joined_rows.total == 100);
    if (blogs.table(try top(&.{.{ "sort", "url" }}))) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_column);
}

// QueryTest2 的 query123、query123x、query126、query12x、queryMultiFrom1
fn joined_limits(db: *const $S) !void {
    const three = [_][]const u8{ "3", "2", "5" };
    const rows = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .select(|t, b, c| => .{ .id = t.id, .title = b.title, .star = c.star, .stars = t.stars, .order = c.order });
    const one = rows.where(|r| => r.id == "3");
    try #expect((try one.skip(1).take(2).to_list()).len == 0 and (try one.take(1).to_list()).len == 1);
    // 分组以后按别的表的列排：标准 SQL 里那一列要聚合
    const some = rows.where(|r| => r.id in three[0..]);
    const sorted = try some.group_by(|r| => r.id)
        .order_by(|g| => g.min(|r| => r.order))
        .select(|g| => g.key)
        .take(10)
        .to_list();
    try #expect(sorted.len == 3 and sorted[0] == "2" and sorted[1] == "3" and sorted[2] == "5");
    const back = try some.group_by(|r| => r.id)
        .order_by_desc(|g| => g.max(|r| => r.stars))
        .select(|g| => g.key)
        .to_list();
    try #expect(back[0] == "5" and back[2] == "2" and try some.group_by(|r| => r.id).select(|g| => g.key).count() == 3);
    const page = try db.from(Topic).where(|t| => t.create_time <= plus_days(200)).order_by(|t| => t.stars).page(1, 20);
    try #expect(page.total == 100 and page.rows.len == 20 and page.rows[19].stars == 119);
    try #expect(try db.from(Topic).cross_join(db.from(Topic)).where(|x, y| => x.id == "1").count() == 100);
}

// QueryTest5 的 joinTest1 … joinTest7（十张到四张表自连接，一长串条件，分组、HAVING）、joinTest1_x、joinTestx、groupTest5_2、test1
fn ten_tables(db: *const $S) !void {
    const all = db.from(Topic);
    const kept = all.left_join(all, |a, b| => a.id == b.id)
        .left_join(all, |a, b, c| => a.id == c.id)
        .left_join(all, |a, b, c, d| => a.id == d.id)
        .left_join(all, |a, b, c, d, e| => a.id == e.id)
        .left_join(all, |a, b, c, d, e, f| => a.id == f.id)
        .left_join(all, |a, b, c, d, e, f, g| => a.id == g.id)
        .left_join(all, |a, b, c, d, e, f, g, h| => a.id == h.id)
        .left_join(all, |a, b, c, d, e, f, g, h, i| => a.id == i.id)
        .left_join(all, |a, b, c, d, e, f, g, h, i, j| => a.id == j.id)
        .where(|a, b, c, d, e, f, g, h, i, j| => a.id >= "1" and a.id <= "19" and a.id != "15"
            and a.id.contains("1") and !a.id.contains("7") and a.id.starts_with("1") and !a.id.ends_with("8")
            and a.create_time > begin and j.stars < 200)
        .select(|a, b, c, d, e, f, g, h, i, j| => .{ .id = a.id, .stars = a.stars, .third = c.stars, .last = j.stars });
    const rows = try kept.group_by(|r| => r.id)
        .where(|g| => g.count() >= 1) // 分组以后的 where 是 HAVING
        .order_by(|g| => g.key)
        .select(|g| => .{ .id = g.key, .n = g.count(), .stars = g.sum(|r| => r.third),
            .mean = g.avg(|r| => r.last) })
        .to_list();
    const want = [_][]const u8{ "1", "10", "11", "12", "13", "14", "16", "19" };
    try #expect(rows.len == want.len);
    for r, i in rows, [0..) { try #expect(r.id == want[i] and r.n == 1); }
    try #expect(rows[0].stars.! == 101 and rows[7].mean.! == 119);
    try #expect((try kept.select(|r| => r.stars).sum()).! == 896 and (try kept.select(|r| => r.last).avg()).! == 112);
    // joinTest1_1 …、joinTestx1：表不在，是数据库报的错
    if (all.join(all.as_table("jt_missing"), |a, b| => a.id == b.id).count()) |_| try #expect(false) else |_| {}
    // joinTestx：连接、分组、去重以后再数
    try #expect(try all.join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => b.title != "")
        .group_by(|t, b| => b.id)
        .select(|g| => .{ .id = g.key, .score = g.sum(|t, b| => b.score) })
        .distinct_rows()
        .count() == 100);
    // test1：原生 SQL 一个数
    const One = struct { n: i64 };
    const n = try db.sql_query("select 1 as n", .{}, One);
    try #expect(n.len == 1 and n[0].n == 1);
}

// QueryTest3：连接的条件里带常量、右连接，空的条件不写，选一列、按条件选值，流式读，按主键
fn query_test3(db: *const $S, a: mem.Allocator) !void {
    // query124_5、orTest5：条件都没给值
    const key = "";
    const flag = false;
    const wide = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .left_join(db.from(Blog), |t, b, c| => t.id == c.id)
        .left_join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => key.len == 0 or t.id == key)
        .select(|t, b, c, d| => t.id);
    try #expect(try wide.count() == 100 and (try wide.skip(1).take(2).to_list()).len == 2);
    const page = try db.from(Blog)
        .where(|b| => !flag or b.title.contains("123") or b.id.contains("123"))
        .order_by(|b| => b.star)
        .page(1, 10);
    try #expect(page.rows.len == 10 and page.total == 100);
    // query126：左连接多一个条件（写在连进来的那张表上：先筛再左连，和写在 ON 里一样），右连接在最后
    const right = db.from(Topic)
        .left_join(db.from(Blog).where(|b| => b.id == "3"), |t, b| => t.id == b.id)
        .join(db.from(Blog), |t, b, c| => t.id == c.id)
        .right_join(db.from(Blog), |t, b, c, d| => t.id == d.id)
        .where(|t, b, c, d| => t.id == "3")
        .select(|t, b, c, d| => .{ .id = t.id, .title = b.title, .star = c.star, .last = d.id });
    const one = try right.to_list();
    try #expect(one.len == 1 and one[0].title.! == "title3" and one[0].star.! == 3 and one[0].last == "3");
    try #expect((try right.skip(1).take(2).to_list()).len == 0);
    // testProperty3、testProperty3_1、testSample、queryToList1
    try #expect((try db.from(Topic).where(|t| => t.id == "3" or t.title.contains("你好")).first()).!.id == "3");
    try #expect(try db.from(Topic).where(|t| => (t.title ?? "1") == "标题7" or t.title.contains("你好")).count() == 1);
    try #expect((try db.from(Topic)
        .where(|t| => t.title.contains("someTitle"))
        .order_by(|t| => t.create_time)
        .then_by(|t| => t.id)
        .to_list()).len == 0 and (try db.from(Topic).to_list()).len == 100);
    // propertyCaseWhen
    const named = try db.from(Topic)
        .where(|t| => t.stars < 103)
        .order_by(|t| => t.stars)
        .select(|t| => .{
            .id = t.id, .word = if (t.title == "标题0") "111" else if (t.title == "标题1") "222" else "333"
        })
        .to_list();
    try #expect(named.len == 3 and named[0].word == "111" and named[1].word == "222" and named[2].word == "333");
    // queryBasic1、queryBasic2：只选一列
    const ids = try db.from(Topic).where(|t| => t.id == "1").select(|t| => t.id).to_list();
    const stars = try db.from(Topic).where(|t| => t.id == "1").select(|t| => t.stars).to_list();
    try #expect(ids.len == 1 and ids[0] == "1" and stars.len == 1 and stars[0] == 101);
    // dynamicWhere1：填了几样、一行都对不上
    try #expect(try by_form(db, .{ .either = "标题", .to = plus_days(500), .over = 1, .status = &.{ 1, 2 } }) == 0
        and try by_form(db, .{ .either = "标题", .to = plus_days(500), .status = &.{ 1, 2 } }) == 0);
    // query9_x、query9_1：流式读，一行一行都对
    var rows = try db.from(Blog).where(|b| => b.star <= 100).order_by(|b| => b.create_time).stream();
    defer rows.deinit();
    var i: usize = 0;
    while (try rows.next()) |b| : (i += 1) {
        try #expect(b.id == fmt.alloc_print(a, $"{i}")
            and b.star == i as i32
            and b.create_time.to_unix() == plus_days(i).to_unix());
        try #expect(b.title == fmt.alloc_print(a, $"title{i}") and b.order == tenths(i) and b.is_top == (i % 2 == 0));
    }
    try #expect(i == 100);
    // testGenericKey … testGenericKey2：按主键取、再分页
    const keyed = db.from(Topic).where_key("1");
    try #expect((try keyed.take(1).to_list())[0].id == "1");
    const small = try keyed.select(|t| => .{ .id = t.id, .title = t.title }).page(1, 2);
    try #expect(small.total == 1 and small.rows[0].id == "1");
    // orderTest1、orderTest2：几列各排各的方向；没有的列报错
    const sorted = db.from(Blog).select(|b| => .{ .id = b.id, .title = b.title });
    const by_two = try query.parse_table_request(a, &.{ .{ "sort", "id,-title" }, .{ "pageSize", "3" } });
    try #expect((try sorted.table(by_two)).rows[2].id == "10");
    if (sorted.table(try query.parse_table_request(a, &.{.{ "sort", "id1,-title" }}))) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_column);
}

// QueryTest 剩下的：原生 SQL 当表接着查、选成别的形状、换表名、合起来、枚举列、条件排序、平均
fn query_test_rest(db: *const $S, a: mem.Allocator) !void {
    // query7_2、query33：原生 SQL 读成整个实体，每一列都对
    const all = try db.sql_query(
        "select * from jt_blog where deleted = ? and star <= ? order by create_time",
        .{ false, 100 as i32 },
        Blog
    );
    try #expect(all.len == 100);
    for b, i in all, [0..) {
        try #expect(b.id == fmt.alloc_print(a, $"{i}") and b.create_time.to_unix() == plus_days(i).to_unix()
            and b.star == i as i32
            and b.score == 1.2
            and b.order == tenths(i)
            and b.is_top == (i % 2 == 0)
            and !b.deleted);
    }
    // query30、query31：原生 SQL 当表，再筛、再选、连接、分页、当子查询；参数的先后不乱
    const some = db.from(Blog).of_sql("select * from jt_blog where star >= ? and star < ?", .{ 10 as i32, 20 as i32 });
    try #expect((try some.where(|b| => b.id == "123").first()) == null);
    try #expect((try some.where(|b| => b.id == "12")
        .select(|b| => .{ .id = b.id, .content = b.content })
        .first()).!.content.! == "content12");
    const top = try some.where(|b| => b.star != 15 and b.title.contains("1")).order_by_desc(|b| => b.star).page(2, 4);
    try #expect(top.total == 9 and top.rows.len == 4 and top.rows[0].id == "14");
    try #expect(try db.from(Topic).join(some, |t, b| => t.id == b.id).where(|t, b| => t.stars > 117).count() == 2
        and try db.from(Topic).left_join(some, |t, b| => t.id == b.id).where(|t, b| => b.id == null).count() == 90
        and try db.from(Topic).where(|t| => t.stars < 113 and t.id in some.select(|b| => b.id)).count() == 3);
    if (db.from(Blog).of_sql("select * from jt_blog where id = ?", .{}).count()) |_| try #expect(false)
    else |e| try #expect(e == error.placeholder_count);
    if (some.where(|b| => b.id == "12").delete()) |_| try #expect(false) else |_| {} // 不是表，不能写
    // query11_2、query11_3：左连接一个带条件的查询，再开窗
    const three = db.from(Topic).where(|t| => t.id == "3");
    const ranked = try db.from(Blog)
        .left_join(three, |b, t| => b.id == t.id)
        .where(|b, t| => b.id != "" and b.id == "3")
        .select(|b, t| => .{ .id = b.id, .rank = win.rank(win.over().order_by_desc(t.stars)) })
        .to_list();
    try #expect(ranked.len == 1 and ranked[0].id == "3" and ranked[0].rank == 1);
    // query16_1_1 … 3：按“空的当空串”分组，再数、再取一段
    const by_content = db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => b.title != "")
        .group_by(|t, b| => b.content ?? "")
        .order_by(|g| => g.key)
        .select(|g| => .{ .id = g.key, .score = g.sum(|_t, b| => b.score) });
    const part = try by_content.skip(1).take(2).to_list(); // 第 1 篇的前面改成了 new
    try #expect(try by_content.count() == 100
        and part.len == 2
        and part[0].id == "content10"
        and part[0].score.! == 1.2);
    // query17、query27、query39、query72 … query79：只选几列、改名字、两张表各拿一些
    const slim = db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "3")
        .select(|t, b| => .{
            .created = b.create_time,
            .title = b.title,
            .my_url = b.url,
            .status1 = b.status,
            .score = b.order,
            .id = t.id
        });
    const one = (try slim.first()).!;
    try #expect(try slim.count() == 1 and one.title == "title3" and one.my_url.! == "http://blog.easy-query.com/3"
        and one.status1 == 0 and one.score == tenths(3) and one.id == "3");
    try #expect(!(try slim.to_sql()).sql.contains("deleted\" AS") and (try slim.skip(2).take(2).to_list()).len == 0);
    // query26：连接的两边各换各的表名
    const moved = try db.from(Topic).as_table("t_topic_123")
        .join(db.from(Blog).as_table("x_t_blog"), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "3")
        .select(|t, b| => b)
        .to_sql();
    try #expect(moved.sql.contains("t_topic_123") and moved.sql.contains("x_t_blog") and !moved.sql.contains("jt_"));
    // query40：排了序的再数，COUNT 那条不带 ORDER BY
    const newest = db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .order_by_desc(|t, b| => b.create_time)
        .select(|t, b| => .{ .at = b.create_time, .id = b.id });
    const page = try newest.page(1, 20);
    try #expect(try newest.count() == 100 and page.total == 100 and page.rows.len == 20 and page.rows[0].id == "99");
    // query56、query65、query66：几条合起来（有的带连接、有的改了列名），再接一条不去重的，合完再筛
    const q1 = db.from(Topic)
        .where(|t| => t.id == "7")
        .select(|t| => .{ .id = t.id, .stars = t.stars, .abc = t.title });
    const q2 = db.from(Topic)
        .where(|t| => t.create_time >= plus_days(98))
        .select(|t| => .{ .id = t.id, .stars = t.stars, .abc = t.title });
    const q3 = db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => b.content != null and t.stars < 102)
        .select(|t, b| => .{ .id = t.id, .stars = t.stars, .abc = t.title });
    try #expect((try q1.union_distinct(q2).union_distinct(q3).to_list()).len == 5
        and (try q1.union_distinct(q2).union_distinct(q3).union_all(q1).to_list()).len == 6
        and (try q1.union_distinct(q2).union_distinct(q3).where(|t| => t.id == "123321").to_list()).len == 0
        and (try q1.union_distinct(q2).union_distinct(q3).where(|t| => t.abc == "标题99").to_list()).len == 1);
    // query68：空的列给个默认值
    const shown = try db.from(Blog)
        .where(|b| => b.id == "5")
        .select(|b| => .{ .id = b.id, .at = b.publish_time ?? begin })
        .first();
    try #expect(shown.!.at.to_unix() == begin.to_unix());
    // query69、query70、query70_1：枚举存整数，读回来、放进条件、选出来都是枚举
    try #expect(try db.insert(KindTopic)
        .values(&.{
            .{ .id = "123", .stars = 123, .title = "title123", .kind = .teacher },
            .{ .id = "124", .stars = 124, .title = null, .kind = .classer }
        })
        .execute() == 2);
    try #expect((try db.find_or_error(KindTopic, "123")).kind == .teacher
        and (try db.from(KindTopic)
            .where(|t| => t.kind == .classer or t.kind in .{ .student, .classer })
            .select(|t| => t.kind)
            .to_list())[0] == .classer);
    try #expect((try db.sql_query("select kind from jt_topic_type where id = ?", .{"124"}, i32))[0] == 9);
    try #expect(try db.from(KindTopic).where_key("123").delete() == 1 and (try db.find(KindTopic, "123")) == null);
    // query81：换到没有的表，去重再数：库报的错传出来
    if (db.from(Blog).as_table("t_12345").where(|b| => b.id == "2").distinct_rows().count()) |_| try #expect(false)
    else |_| {}
    // query84 … query88_1：条件成立才排的一段：没成立的不接
    for down in ([_]bool{ false, true }) {
        const base = db.from(Blog).where(|b| => b.star < 4);
        const sorted = if (down) try base.order_by_desc(|b| => b.status).then_by_desc(|b| => b.id).to_list()
            else try base.order_by(|b| => b.status).then_by(|b| => b.id).to_list();
        try #expect(sorted.len == 4
            and sorted[0].id == (if (down) "2" else "0")
            and sorted[3].id == (if (down) "0" else "2"));
    }
    // query99、query103、query104、query120：平均；没有行时是 null
    const ids = [_][]const u8{ "1", "2" };
    const none = [_][]const u8{ "3x", "2x", "5x" };
    const few = [_][]const u8{ "3", "2", "5" };
    try #expect((try db.from(Blog).where(|b| => b.id in ids[0..]).select(|b| => b.star).avg()).! == 1.5
        and ((try db.from(Blog).where(|b| => b.id in none[0..]).select(|b| => b.star).avg()) ?? 0) == 0);
    for keys, k in ([_][]const []const u8{ few[0..], none[0..] }), [0..) {
        const both = db.from(Topic)
            .left_join(db.from(Blog), |t, b| => t.id == b.id)
            .where(|t, b| => t.id in keys)
            .select(|t, b| => .{ .star = b.star, .score = b.score });
        const star = try both.select(|x| => x.star).avg();
        const score = try both.select(|x| => x.score).avg();
        try #expect(if (k == 0) #abs(star.! - 10.0 / 3) < 0.0001 and #abs(score.! - 1.2) < 0.000001
            else star == null and score == null);
    }
}

// QueryTest7：空、空白的判断，循环拼条件，一条里把各种比法用一遍，组上的各种聚合当条件
fn query_test7(db: *const $S) !void {
    const blogs = db.from(Blog);
    // testEmpty1、testEmpty2、testBank1、testBank2
    try #expect(try blogs.where(|b| => b.url != null and b.url != "").count() == 100
        and try blogs.where(|b| => b.url == null or b.url == "").count() == 0
        and try blogs.where(|b| => b.url != null and (b.url ?? "").trim() != "").count() == 100
        and try blogs.where(|b| => b.url == null or (b.url ?? "").trim() == "").count() == 0);
    // testQuery9：几个词都要有（标题或主键里）——给的词不定时，每个词一截
    const words = [_]?[]const u8{ "1", "标题", null };
    const some = db.from(Topic)
        .where(|t| => (words[0] == null or t.id.contains(words[0].!) or t.title.contains(words[0].!))
            and (words[1] == null or t.id.contains(words[1].!) or t.title.contains(words[1].!))
            and (words[2] == null or t.id.contains(words[2].!) or t.title.contains(words[2].!)));
    try #expect(try some.count() == 19);
    // joinTest1 … 7：一条里把各种比法用一遍
    const all = db.from(Topic)
        .join(db.from(Topic), |t, b| => t.id == b.id)
        .join(db.from(Topic), |t, b, c| => t.id == c.id)
        .where(|t, b, c| => t.id == "1" and t.id != "2" and t.id >= "1" and t.id > "0" and t.id <= "1" and t.id < "2")
        .where(|t, b, c| => t.id.contains("1") and !t.id.contains("3") and t.id.starts_with("1") and t.id.ends_with("1")
            and !t.id.starts_with("3") and !t.id.ends_with("3") and t.create_time > begin)
        .group_by(|t, b, c| => t.id) // 分组前排序没有意义，是编译错误（原件照写不误）
        .where(|g| => g.count() >= 1)
        .select(|g| => .{ .id = g.key, .stars = g.count() });
    const got = try all.to_list();
    try #expect(got.len == 1 and got[0].id == "1" and got[0].stars == 1);
    // testQuery10 … testQuery18：组上的条件
    const least: d128 = 1;
    const by_id = db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => b.title != "")
        .group_by(|t, b| => b.id)
        .where(|g| => g.count() >= 1
            and g.sum(|t, b| => b.score) > least
            and g.min(|t, b| => b.id) >= "1"
            and g.max(|t, b| => b.id) >= "1"
            and g.count_distinct(|t, b| => b.id) >= 1 and g.avg(|t, b| => b.score) >= 1.0)
        .select(|g| => .{ .id = g.key, .score = g.sum(|t, b| => b.score) });
    try #expect(try by_id.count() == 99); // 只有 "0" 比 "1" 小
    const limit: d128 = 60; // 算出来的值和十进制的参数比（SQLite 的参数是按文本绑的，以前恒为假）
    try #expect(try blogs.where(|b| => b.order * 2 > limit).count() == 74
        and try blogs.where(|b| => b.order + b.score in .{ limit, limit + 1.2 }).count() == 2);
}

// 一个库上建一次数据、依次跑完（几条测试并行跑会抢同一批表）
// QueryTest12：排序的几种写法、连接后选整行、聚合和算式、条件表达式、子查询拼成一段再找、软删除只对一张表关
fn query_test12(db: *const $S, a: mem.Allocator) !void {
    // orderTest1、testAny1：几个键、按格式写出来的日期、空值排最后
    const byday = try db.from(Topic)
        .order_by_desc(|t| => dates.format(a, t.create_time, "yyyy-MM"))
        .then_by(|t| => t.stars)
        .to_list();
    try #expect(byday.len == 100 and byday[0].stars == 191 and byday[99].stars == 130);
    const nulls_last = try db.from(Topic)
        .order_by(|t| => t.title == null)
        .then_by(|t| => t.title)
        .then_by_desc(|t| => t.create_time)
        .to_list();
    try #expect(nulls_last[0].id == "0"
        and try db.from(Topic).where(|t| => t.title == "标题1").order_by(|t| => t.id).any());
    const picked = [_][]const u8{ "11", "88" };
    // testJoinSelect、testMap1、testMap2：选左边整行、右边整行（没配上是 null）、整行再带一列
    const right = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id and b.star < 50)
        .where(|t, b| => t.id in picked[0..])
        .order_by(|t, b| => t.id).select(|t, b| => b).to_list();
    try #expect(right.len == 2 and right[0].!.title == "title11" and right[1] == null);
    const left = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "11")
        .select(|t, b| => t)
        .to_list();
    try #expect(left.len == 1 and left[0].title.! == "标题11");
    const wide = try db.from(Blog).left_join(db.from(Topic), |b, t| => b.id == t.id).where(|b, t| => b.id == "7")
        .select(|b, t| => .{ .blog = b, .xx = t.create_time }).to_list();
    try #expect(wide[0].blog.star == 7 and wide[0].xx.!.to_unix() == plus_days(7).to_unix());
    // testDraft21：连一条分组的查询，键是子串，拼起来的一列
    const heads = db.from(Blog)
        .group_by(|b| => (b.content ?? "")[0..8])
        .select(|g| => .{ .head = g.key, .ids = g.join_text(|b| => b.id, ",") });
    const with_heads = try db.from(Blog)
        .left_join(heads, |b, h| => b.content == h.head)
        .where(|b, h| => h.head != null)
        .select(|b, h| => .{ b.id, h.ids })
        .to_list();
    try #expect(with_heads.len == 10); // content0 … content9 正好八个字
    // testOr26、testNum1 … testNum6
    try #expect((try db.from(Blog).where(|b| => b.id == "50" or b.create_time <= plus_days(3)).to_list()).len == 5);
    const zero = try db.from(Blog)
        .group_by(|b| => b.deleted)
        .select(|g| => .{ .d = (g.sum(|b| => b.score) ?? 0) - (g.sum(|b| => b.score) ?? 0), .n = g.count() })
        .to_list();
    try #expect(zero.len == 1 and zero[0].n == 100 and zero[0].d == 0);
    const math = try db.from(Blog)
        .where(|b| => #floor(b.score) == 1)
        .order_by(|b| => b.star)
        .select(|b| => b.star as d128 * b.score + b.score)
        .to_list();
    try #expect(math.len == 100 and #abs(math[2] - 3.6) < 0.001 and #abs(math[99] - 120) < 0.001); // SQLite 没有十进制
    // testNum7、testNum8、testOrSub1：标题在不在子查询拼出来的那一段里
    const posts = db.from(Blog);
    const listed = try db.from(Blog)
        .where(|b| => text.csv_has(posts.where(|x| => x.star < 3).join_text(|x| => x.title, ","), b.title)
            or b.score > 5)
        .to_list();
    try #expect(listed.len == 3);
    // testSelectPropTypeColumn1 … 12：CASE 当值、当条件，聚合里的 CASE
    const cases = try db.from(Blog).group_by(|b| => b.status).order_by(|g| => g.key).select(|g| => .{
        .status = g.key,
        .even = g.sum(|b| => if (b.is_top) 1 as i64 else 0),
        .low = g.min(|b| => if (b.score == 1) 1 as i32 else 0)
    }).to_list();
    try #expect(cases.len == 2 and cases[0].even.! == 17 and cases[1].even.! == 33 and cases[0].low.! == 0);
    const same = try db.from(Blog)
        .where(|b| => (b.url ?? "yy") == (if (b.title == b.id or b.title.contains("e12")) b.url ?? "xx" else "2"))
        .select(|b| => .{ .id = b.id, .v = if (b.id == "12") b.score else b.order }).to_list();
    try #expect(same.len == 1 and same[0].id == "12" and same[0].v == 1.2);
    const middle = try db.from(Blog).where(|b| => b.title[1..3] == "it").count();
    try #expect(middle == 100);
    // testDoc18 … 20：拼起来再找
    try #expect(try db.from(Blog).where(|b| => fmt.alloc_print(a, $",{b.id},").contains(",2,")).count() == 1);
    // testDoc15：连接的条件里有常量、有 or
    const some = try db.from(Blog)
        .join(
            db.from(Topic),
            |b, t| => b.id == "12" and b.id == t.id and (b.title.contains("123") or t.title.contains("12"))
        )
        .where(|b, t| => b.title.contains("12")).to_list();
    try #expect(some.len == 1);
    // testLogicDeleteRecentlyTable、testDoc12、testDoc13：只有一边看得见删掉的
    _ = try db.from(Blog).where_key("5").delete();
    const seen = db.from(Blog).skipping("softDelete"); // 只关这张表的；with_deleted() 是整条查询
    const mixed = try seen.left_join(db.from(Blog), |x, y| => x.id == y.id)
        .where(|x, y| => x.id == "5")
        .select(|x, y| => .{ .own = x.id, .other = y.id })
        .to_list();
    try #expect(mixed.len == 1 and mixed[0].other == null);
    try #expect(try db.from(Blog).where(|b| => b.id in seen.select(|x| => x.id)).count() == 99);
    try #expect(try seen.where(|b| => b.id in posts.select(|x| => x.id)).count() == 99);
    _ = try db.from(Blog).with_deleted().where(|b| => b.id == "5").set(.{ .deleted = false });
}

// QueryTest18：默认值、去重以后分页和数数、窗口函数的结果再筛、按范围（一头是空的那一截折掉）、流式一批批读、连自己做累计
fn query_test18(db: *const $S, a: mem.Allocator) !void {
    // test1_0 … test2、test9、test10
    try #expect((try db.from(Topic).where(|t| => t.stars < 0).first()) == null);
    const formatted = try db.from(Topic).where(|t| => dates.format(a, t.create_time, "yyyy/MM/dd") == "2020/01/03")
        .select(|t| => .{
            .title = fmt.alloc_print(a, $"{t.stars}"),
            .alias = t.title ?? "",
            .again = t.stars as []const u8,
            .n = t.id as i32
        })
        .to_list();
    try #expect(formatted.len == 1
        and formatted[0].title == "102"
        and formatted[0].again == "102"
        and formatted[0].n == 2
        and formatted[0].alias == "标题2");
    // test14 … test18、textDistinct、testCount：去重以后分页、数
    const page = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .select(|t, b| => .{ t.id, t.stars, b.create_time })
        .distinct_rows()
        .page(1, 2);
    try #expect(page.total == 100 and page.rows.len == 2);
    const parity = try db.from(Blog).select(|b| => b.status).distinct_rows().page(1, 5);
    try #expect(parity.total == 2
        and parity.rows.len == 2
        and try db.from(Blog).select(|b| => b.id).distinct_rows().count() == 100);
    try #expect(try db.from(Blog).select(|b| => b.id).distinct_rows().any());
    // testPartitionBy1：窗口函数和整行一起选出来，再按它筛
    const ranked = db.from(Blog)
        .select(|b| => .{
            .id = b.id,
            .star = b.star,
            .rn = win.row_number(win.over().partition_by(b.status).order_by_desc(b.star))
        });
    const tops = try ranked.where(|r| => r.star > 1 and r.rn == 1).order_by(|r| => r.star).to_list();
    try #expect(tops.len == 2 and tops[0].star == 98 and tops[1].star == 99);
    // test125：按一列加小时
    try #expect(try db.from(Blog).where(|b| => b.create_time.add_hours(b.star) > plus_days(98)).count() == 5);
    try #expect(try db.from(Blog).where(|b| => b.star == 4 and b.title[1..b.title.len] == "itle4").count() == 1);
    // test1111、Sum、Sum1：连接以后分组；连自己，比它晚的加起来
    const later = try db.from(Blog)
        .left_join(db.from(Blog), |x, y| => x.create_time < y.create_time)
        .where(|x, y| => x.star >= 97)
        .group_by(|x, y| => dates.format(a, x.create_time, "yyyyMMdd")).order_by(|g| => g.key)
        .select(|g| => .{ .day = g.key, .total = g.sum(|x, y| => y.star), .n = g.count(|x, y| => y.id != "") })
        .to_list();
    try #expect(later.len == 3
        and later[0].total.! == 197
        and later[1].total.! == 99
        and later[2].total == null
        and later[2].n == 0);
    // rangeTest1 … rangeTest3：哪一头是 null 哪一头就不管
    const cases = [_][3]?i64{ .{ 10, 20, 11 }, .{ null, 20, 21 }, .{ 10, null, 90 }, .{ null, null, 100 } };
    for x in cases {
        const lo = if (x[0]) |d| plus_days(d as usize) else null;
        const hi = if (x[1]) |d| plus_days(d as usize) else null;
        const n = try db.from(Blog)
            .where(|b| => (lo == null or b.create_time >= lo.!) and (hi == null or b.create_time <= hi.!))
            .count();
        try #expect(n == x[2].!);
        try #expect(try db.from(Blog)
            .where(|b| => (lo == null or (b.publish_time ?? b.create_time) > lo.!)
                and (hi == null or (b.publish_time ?? b.create_time) < hi.!))
            .count()
            == n - (if (lo != null) 1 else 0) - (if (hi != null) 1 else 0));
    }
    // testChunk1 … 3、testStreamChunk1：游标一行行读，自己攒成一批
    var st = try db.from(Blog).order_by(|b| => b.create_time).then_by(|b| => b.id).stream();
    defer st.deinit();
    var seen: usize = 0;
    while (try st.next()) |b| {
        try #expect(b.star == seen as i32);
        seen += 1;
    }
    try #expect(seen == 100);
    // testUpdate：SET 里的 CASE；test1xa：求和的默认值
    try #expect(try db.from(Topic)
        .where(|t| => t.id == "3")
        .select(|t| => .{ .stars = if (t.stars - 200 < 0) 0 else t.stars - 200 })
        .update() == 1);
    try #expect((try db.find(Topic, "3")).!.stars == 0
        and ((try db.from(Topic).where(|t| => t.stars < 0).select(|t| => t.stars).sum()) ?? 0) == 0);
    _ = try db.from(Topic).where(|t| => t.id == "3").set(.{ .stars = 103 });
}

// pgsql/QueryTest 的 testPartitionBy1 … 16：整行和窗口函数的值一起选出来，再按两边一起筛
fn windows(db: *const $S) !void {
    const w = db.from(Blog).where(|b| => b.create_time > plus_days(0)).select(|b| => .{
        .blog = b,
        .rn = win.row_number(win.over().partition_by(b.title).order_by(b.create_time)),
        .rank = win.rank(win.over().partition_by(b.status).order_by(b.star)),
        .dense = win.dense_rank(win.over().partition_by(b.status).order_by(b.star)),
        .sum = win.sum(b.star, win.over().partition_by(b.title).order_by(b.create_time)),
        .avg = win.avg(b.star, win.over().partition_by(b.title).order_by(b.create_time)),
        .max = win.max(b.star, win.over().partition_by(b.title).order_by(b.create_time)),
        .min = win.min(b.star, win.over().partition_by(b.title).order_by(b.create_time)),
        .count = win.count(win.over().partition_by(b.title).order_by(b.create_time))
    });
    const rows = try w.where(|p| => p.blog.star > 1 and p.rn < 2 and p.sum < 4 and p.max < 4)
        .order_by(|p| => p.blog.star)
        .to_list();
    try #expect(rows.len == 2
        and rows[0].blog.id == "2"
        and rows[0].blog.title == "title2"
        and rows[1].blog.score == 1.2);
    try #expect(rows[0].sum == 2
        and rows[0].max == 2
        and rows[0].min == 2
        and rows[0].count == 1
        and rows[1].rank == 1
        and rows[0].dense == 2);
    const two = try w.where(|p| => p.rank <= 2 and p.avg > 1)
        .order_by(|p| => p.blog.star)
        .select(|p| => .{ .rank = p.rank, .id = p.blog.id })
        .to_list();
    try #expect(two.len == 3 and two[0].id == "2" and two[1].id == "3" and two[2].id == "6");
}

// MyTest1（和 MyTest2 一样，只是结果类型叫 Tuple）：日期差的正负、分组的键再算、选好再分组再排、子查询当一列
fn my_test1(db: *const $S) !void {
    // testDraft1 … testDraft9
    const lengths = try db.from(Blog)
        .where(|b| => text.char_count(b.title) == 6)
        .group_by(|b| => b.status)
        .order_by(|g| => g.key)
        .select(|g| => .{ .key = g.key, .longest = g.max(|b| => text.char_count(b.content ?? "")), .n = g.count() })
        .to_list();
    try #expect(lengths.len == 2 and lengths[0].n == 4 and lengths[1].n == 6 and lengths[0].longest.! == 8);
    const at = DateTime{ .year = 2022, .month = 1, .day = 2, .hour = 3, .minute = 4, .second = 5 };
    const upd = DateTime{ .year = 2022, .month = 2, .day = 3, .hour = 4, .minute = 5, .second = 6 };
    _ = try db.insert(Topic).values(&.{.{ .id = "zz9", .stars = 1, .title = "z", .create_time = at }}).execute();
    const d = (try db.from(Topic)
        .where(|t| => t.id == "zz9" and t.create_time.add_years(1) <= upd.add_years(1))
        .select(|t| => .{
            .days = t.create_time.seconds_until(upd) / 86400, .secs = t.create_time.seconds_until(upd),
            .mins = t.create_time.seconds_until(upd) / 60,
            .hours = t.create_time.seconds_until(upd) / 3600,
            .back = t.create_time.add_days(1).seconds_until(t.create_time),
            .plus = t.create_time.add_seconds(3), .weekday = t.create_time.weekday()
        }).first()).!;
    try #expect(d.days == 32 and d.hours == 769 and d.mins == 46141 and d.secs == 2768461 and d.back == -86400);
    try #expect(d.plus.second == 8 and d.weekday == at.weekday());
    _ = try db.from(Topic).where(|t| => t.id == "zz9").delete();
    // 整数除整数去掉小数，三个库和内存里一样；有一边是小数的照旧
    const two = 2;
    const q = (try db.from(Topic).where(|t| => t.id == "3" and t.stars / 2 == 51).select(|t| => .{
        .half = t.stars / 2, .by = t.stars / two, .neg = -t.stars / 2, .chain = (t.stars + two) / 2 / 2,
        .real = (t.stars as f64) / 2.0
    }).first()).!;
    try #expect(q.half == 51 and q.by == 51 and q.neg == -51 and q.chain == 26 and q.real == 51.5);
    // 算式的括号照写的来
    const m = (try db.from(Topic).where(|t| => t.id == "3" and (t.stars - two) * 2 == 202).select(|t| => .{
        .mul = (t.stars + 1) * 2, .sub = t.stars - (t.stars - 5), .div = 1000 / (t.stars / 10),
        .cmp = (t.stars > 5) == (t.stars > 6),
        .days = t.create_time.add_days(t.stars - 100).day, .none = (t.title == null) == false
    }).first()).!;
    try #expect(m.mul == 208 and m.sub == 5 and m.div == 100 and m.cmp and m.none);
    const g2 = try db.from(Topic).group_by(|t| => t.stars / 10).order_by(|g| => g.key)
        .select(|g| => .{ .k = g.key, .twice = g.key / 2, .n = g.count() / 3, .top = g.max(|t| => t.stars) }).to_list();
    try #expect(g2.len == 10 and g2[1].k == 11 and g2[1].twice == 5 and g2[1].n == 3 and g2[1].top.! == 119);
    // testExists、testSelect10：另一张表的子查询当条件、当一列
    const blogs = db.from(Blog);
    const both = try db.from(Topic)
        .where(|t| => t.title.!.contains("9")
            and blogs.any(|b| => b.id == t.id)
            and t.create_time.seconds_until(begin) / 86400 <= 0)
        .order_by(|t| => t.stars).select(|t| => .{
            .id = t.id,
            .blog = blogs.where(|b| => b.id == t.id).select(|b| => b.title).first(),
            .n = blogs.count(|b| => b.id == t.id)
        }).to_list();
    try #expect(both.len == 19 and both[0].blog.! == "title9" and both[0].n == 1);
    // testSelect6 … testSelect9、testGroup11 … ：选好一层再分组、分好再排
    const heads = db.from(Topic)
        .where(|t| => t.create_time <= plus_days(60))
        .select(|t| => .{ .title = t.title ?? "", .head = t.id[0..1] });
    const per = try heads.group_by(|x| => x.head)
        .select(|g| => .{ .head = g.key, .n = g.count(), .kinds = g.count_distinct(|x| => x.title) })
        .order_by_desc(|x| => x.n).then_by(|x| => x.head).to_list();
    try #expect(per.len == 10
        and per[0].n == 11
        and per[0].head == "1"
        and per[6].head == "0"
        and per[6].n == 1
        and per[0].kinds == 11);
    // testGroup15 …：分组以后几种聚合一起要，HAVING 按聚合筛
    const rich = try db.from(Topic)
        .group_by(|t| => t.id[0..1])
        .where(|g| => g.count() > 1 and g.min(|t| => t.stars) >= 105)
        .order_by(|g| => g.key)
        .select(|g| => .{
            .head = g.key,
            .top = g.max(|t| => t.title),
            .low = g.min(|t| => t.stars as d128),
            .ids = g.join_text(|t| => t.id, ",")
        })
        .to_list();
    try #expect(rich.len == 5
        and rich[0].head == "5"
        and rich[0].top.! == "标题59"
        and rich[0].low.! == 105
        and rich[0].ids.!.len == 1 + 10 * 3);
    // testGroup19 … testGroup22：连接以后按两个键分组，键是算出来的
    const pair = try db.from(Topic).left_join(blogs, |t, b| => t.id == b.id).where(|t, b| => b?.score != null)
        .group_by(|t, b| => .{ .head = t.id[0..1], .even = (b?.star ?? 0) % 2 })
        .where(|g| => g.count() >= 1)
        .order_by(|g| => g.key.head)
        .then_by(|g| => g.key.even)
        .select(|g| => .{
            .head = g.key.head,
            .even = g.key.even,
            .plus = g.key.even + 1,
            .n = g.count(|t, b| => b?.title != null)
        })
        .to_list();
    var total: i64 = 0;
    for x in pair { total += x.n; }
    try #expect(total == try db.from(Topic).where(|t| => blogs.any(|b| => b.id == t.id)).count());
    try #expect(pair.len == 19 and pair[0].head == "0" and pair[0].n == 1 and pair[1].plus == pair[1].even + 1);
}

// QueryTest23：去重以后分页、两层子查询里用外层的列、拼起来比、找位置、照字面找 %、数学函数
fn query_test23(db: *const $S, a: mem.Allocator) !void {
    // fetcherOrder、testAddMulty：(score + star) / order，在库里算和在内存里算一样
    const rows = try db.from(Blog)
        .where(|b| => b.order != 0)
        .select(|b| => .{
            .score = b.score,
            .star = b.star,
            .order = b.order,
            .v = (b.score + b.star as d128) / b.order
        })
        .to_list();
    try #expect(rows.len == 99);
    for r in rows {
        const gap = r.v - (r.score + r.star as d128) / r.order;
        try #expect(gap < 0.0001 and gap > -0.0001);
    }
    // testPageDistinct1–3：去重以后数、取一页
    const kinds = db.from(Blog)
        .where(|b| => b.id == "123" or b.id != "")
        .select(|b| => .{ .status = b.status, .top = b.top })
        .distinct_rows();
    const page = try kinds.page(1, 3);
    try #expect(page.total == 4 and page.rows.len == 3 and (try kinds.to_list()).len == 4);
    // testAdd、testaaa：子查询里分组、用外层的列
    const topics = db.from(Topic);
    try #expect(try db.from(Blog)
        .where(|b| => b.star < 5 and topics.any(|t| => b.id == t.id and t.stars > 102))
        .count() == 2);
    try #expect(try topics.where(|t| => t.id in db.from(Blog).where(|b| => b.star < 3).select(|b| => b.id))
        .count() == 3);
    // testConcat、testConcat3、testQueryConcat
    try #expect(try db.from(Blog)
        .where(|b| => $"你好:{b.title}我叫{b.star}你好吗?我今年{b.star}岁了" == "你好:title7我叫7你好吗?我今年7岁了")
        .count() == 1);
    try #expect(try db.from(Blog).where(|b| => b.title == $"{b.id}*{b.content}").count() == 0);
    try #expect(try db.from(Blog).where(|b| => b.title == $"title{b.star}" and $"{b.star}" == b.id).count() == 100); // 两边都是列
    // testLt、testIndexOf：% 是普通的字
    _ = try db.from(Blog).where(|b| => b.id == "8").select(|b| => .{ .title = "涨了30%吗" }).update();
    try #expect(try db.from(Blog).where(|b| => b.title.contains("30%")).count() == 1);
    const at = try db.from(Blog)
        .where(|b| => b.title.index_of("30%") != null)
        .select(|b| => b.title.index_of("30%"))
        .to_list();
    try #expect(at.len == 1 and at[0].! == 2);
    _ = try db.from(Blog).where(|b| => b.id == "8").select(|b| => .{ .title = "title8" }).update();
    // testOrderSQL1：按条件排
    const first = (try db.from(Blog)
        .order_by(|b| => if (b.title == "title5") 1 else if (b.title == "title2") 2 else 3)
        .then_by(|b| => b.star)
        .take(3)
        .to_list());
    try #expect(first[0].star == 5 and first[1].star == 2 and first[2].star == 0);
    // testMath、testMathx1、testMathx2
    const math = try db.from(Topic).select(|t| => .{
        .x = t.stars as f64 / 7.0 - 20, .sign = (t.stars - 150).sign(), .floor = #floor(t.stars as f64 / 7.0 - 20),
        .ceil = #ceil(t.stars as f64 / 7.0 - 20),
        .round = #round(t.stars as f64 / 7.0), .log = #log(t.stars as f64), .log10 = #log10(t.stars as f64),
        .exp = #exp(t.stars as f64 / 100), .sin = #sin(t.stars as f64),
        .stars = t.stars
    }).to_list();
    for m in math {
        const n = m.stars as f64;
        try #expect(m.sign == (m.stars - 150).sign()
            and m.floor == #floor(m.x)
            and m.ceil == #ceil(m.x)
            and m.round == #round(n / 7));
        try #expect(#abs(m.log - #log(n)) < 1e-9
            and #abs(m.log10 - #log10(n)) < 1e-9
            and #abs(m.exp - #exp(n / 100)) < 1e-9
            and #abs(m.sin - #sin(n)) < 1e-9);
    }
    // testaaa1：HAVING 里去重数
    try #expect((try db.from(Blog)
        .group_by(|b| => b.status)
        .where(|g| => g.count_distinct(|b| => b.star) > 40)
        .select(|g| => g.key)
        .to_list()).len == 1);
    _ = a;
}

// QueryTest24：数字当文字找、范围缺一头、条件当布尔选出来、枚举取最大最小、先右连再左连
fn query_test24(db: *const $S, a: mem.Allocator) !void {
    const blogs = db.from(Blog);
    // testContains … testContains4
    const no_text: []const u8 = "";
    const one: []const u8 = "1";
    try #expect(try blogs.where(|b| => $"{b.star}".contains("9")
        and $"{b.star}".starts_with("9")
        and $"{b.star}".ends_with("9"))
        .count() == 2); // 9、99
    try #expect(try blogs.where(|b| => (no_text.len == 0 or $"{b.star}".contains(no_text))
        and (one.len == 0 or $"{b.star}".starts_with(one)))
        .count() == 11);
    try #expect(try blogs.where(|b| => b.title.contains(b.id)
        and b.title[1..6].contains("itle")
        and (b.content ?? "1").contains("content"))
        .count() == 99); // 1 号的 content 前面改成了 new
    try #expect(try blogs.where(|b| => b.title.contains(b.content ?? "")).count() == 0);
    // test11 … test25：两段范围取或，一头没给就不管那头
    const from = begin;
    const to = plus_days(50);
    for q in ([_][2]?DateTime{ .{ from, to }, .{ null, to }, .{ from, null }, .{ null, null } }) {
        const lo = q[0];
        const hi = q[1];
        const closed = try blogs.where(|b| => ((lo == null or b.create_time >= lo.!)
            and (hi == null or b.create_time <= hi.!))
            or b.star in [90..95])
            .count();
        const open = try blogs.where(|b| => b.star in [90..95)
            or ((lo == null or b.create_time >= lo.!) and (hi == null or b.create_time < hi.!)))
            .count();
        try #expect(closed == (if (hi == null) 100 else 57) and open == (if (hi == null) 100 else 55));
    }
    // aaa：连接以后取最大
    const newest = try db.from(Topic).left_join(blogs, |t, b| => t.id == b.id).select(|t, b| => b?.create_time).max();
    try #expect(newest.!.to_unix() == plus_days(99).to_unix());
    // test26 … test29：条件当布尔选出来
    const flags = try blogs.where(|b| => b.create_time.add_days(1) > begin and (b.create_time < plus_days(60)) == true)
        .order_by(|b| => b.star)
        .select(|b| => .{
            .month = dates.format(a, b.create_time, "yyyy-MM"),
            .feb = dates.format(a, b.create_time, "yyyy-MM").starts_with("2020-02"),
            .both = b.create_time < plus_days(3) and b.title == "title1"
        })
        .to_list();
    try #expect(flags.len == 60 and flags[1].both and !flags[2].both);
    for f in flags { try #expect(f.feb == f.month.starts_with("2020-02")); }
    // test123：写的语句先看一眼，不发
    var stmts = List(query.Rendered).init(a);
    defer stmts.deinit();
    const dry = db.dry_run(&stmts);
    const topic = Topic{ .id = "123x", .stars = 1, .title = "title123", .create_time = begin };
    try #expect(try dry.insert(Topic).values(&.{topic}).execute() == 0
        and try dry.update(Topic).entity(topic).execute() == 0);
    _ = try dry.from(Topic).where(|t| => t.stars > 1).select(|t| => .{ .stars = t.stars + 1 }).update();
    _ = try dry.delete(Topic).entity(topic).execute();
    try #expect(stmts.items.len == 4
        and stmts.items[0].sql.starts_with("INSERT INTO")
        and stmts.items[1].sql.starts_with("UPDATE")
        and stmts.items[1].params.len == 4);
    try #expect(stmts.items[2].sql.contains(" + ") and stmts.items[3].sql.starts_with("DELETE"));
    try #expect((try db.find(Topic, "123x")) == null and try dry.from(Topic).count() == 100); // 查询照常
    // testx13 … testx15、testEnum：枚举的最大、最小（库里存整数）
    _ = try db.insert(KindTopic)
        .values(&.{
            .{ .id = "z1", .stars = 1, .title = null, .kind = .student },
            .{ .id = "z2", .stars = 2, .title = null, .kind = .classer }
        })
        .execute();
    const kinds = db.from(KindTopic).where(|k| => k.id in .{ "z1", "z2" });
    try #expect((try kinds.select(|k| => k.kind).max()).! == .classer
        and (try kinds.select(|k| => k.kind).min()).! == .student);
    _ = try kinds.delete();
    // testx17、testx18：not 括住几个条件
    try #expect(try blogs.where(|b| => !(b.title.starts_with("title1") and b.create_time > plus_days(5)))
        .count() == 90);
    try #expect(try blogs.where(|b| => !(b.title.starts_with("title1") or b.create_time > plus_days(5))).count() == 5);
    // testdraft1、testJoinParameterCount：先右连再左连
    const tri = try db.from(Topic)
        .right_join(blogs, |t, b| => t.id == b.id)
        .left_join(db.from(Topic), |t, b, c| => t?.stars == c.stars)
        .where(|t, b, c| => b.score != 0 and c?.stars != null)
        .order_by(|t, b, c| => b.star)
        .select(|t, b, c| => .{ .head = (t?.title ?? "")[0..2], .same = c?.id })
        .take(1)
        .to_list();
    try #expect(tri[0].head == "标题" and tri[0].same.! == "0");
}

// QueryTest11、QueryTest26：条件先写好再当子查询、取一段再连再选再连、枚举带默认值、个数和列比、逗号分隔的列
fn query_test11(db: *const $S, a: mem.Allocator) !void {
    const topics = db.from(Topic);
    const blogs = db.from(Blog);
    // testx、testx6、testx7、testx8、testx10
    const first = blogs.where(|b| => b.id == "1");
    try #expect(try topics.where(|t| => first.where(|b| => b.id == t.id).any()).count() == 1);
    try #expect(try topics.where(|t| => !first.where(|b| => b.id == t.id).any()).count() == 99);
    // 取好的一段、分好组的、起了名字的也行；数个数、取一个值一样
    const top3 = blogs.order_by_desc(|b| => b.star).take(3);
    const per = blogs.group_by(|b| => b.status).select(|g| => .{ .status = g.key, .n = g.count() });
    try #expect(try topics.where(|t| => top3.any(|b| => b.id == t.id) and first.count() == 1).count() == 3);
    const seen = (try topics.where(|t| => t.id == "98").select(|t| => .{
        .n = top3.count(|b| => b.id == t.id),
        .title = top3.where(|b| => b.id == t.id).select(|b| => b.title).first(),
        .most = per.max(|p| => p.n)
    }).first()).!;
    try #expect(seen.n == 1 and seen.title.! == "title98" and seen.most.! == 66);
    // 回收站里的：里面说了不管软删除，外面不再滤掉
    _ = try blogs.where(|b| => b.id == "7").delete();
    const binned = blogs.with_deleted().where(|b| => b.deleted);
    try #expect(try topics.where(|t| => binned.any(|b| => b.id == t.id)).count() == 1);
    try #expect(try topics.join(binned, |t, b| => t.id == b.id).count() == 1);
    _ = try blogs.with_deleted().where(|b| => b.id == "7").select(|b| => .{ .deleted = false }).update();
    const ids = blogs.where(|b| => b.star in [3..5]).select(|b| => b.id);
    try #expect(try topics.where(|t| => t.id in ids).count() == 3
        and try topics.where(|t| => !(t.id in ids)).count() == 97);
    const page = try topics.join(blogs, |t, b| => t.id == b.id).where(|t, b| => b.title != "").group_by(|t, b| => b.id)
        .order_by(|g| => g.key).select(|g| => .{ .id = g.key, .score = g.sum(|t, b| => b.score) }).page(1, 20);
    try #expect(page.total == 100 and page.rows.len == 20 and page.rows[0].score.! == 1.2);
    // testx9：取一段再连、选好再连
    const some = topics.order_by(|t| => t.stars).take(10).select(|t| => .{ .id = t.id, .stars = t.stars });
    const one = some.join(blogs, |t, b| => t.id == b.id).select(|t, b| => .{ .url = t.id, .title = b.title });
    const two = try one.join(blogs, |x, b| => x.url == b.id)
        .order_by(|x, b| => b.star)
        .select(|x, b| => .{ .id = x.url, .content = x.title, .star = b.star })
        .to_list();
    try #expect(two.len == 10 and two[9].id == "9" and two[9].content == "title9" and two[9].star == 9);
    // testx5、testx23、testx24：子查询的和、个数，当一列、和列比、和常量比
    const sums = try topics.where(|t| => t.stars < 103).order_by(|t| => t.stars).select(|t| => .{
        .id = t.id, .star = blogs.where(|b| => b.id == t.id).sum(|b| => b.star), .n = blogs.count(|b| => b.id == t.id)
    }).to_list();
    try #expect(sums.len == 3 and sums[2].star.! == 2 and sums[2].n == 1);
    try #expect(try blogs.where(|b| => b.star == topics.count(|t| => t.id == b.id)).count() == 1 // 1 号
        and try blogs.where(|b| => 0 == topics.count(|t| => t.id == b.id)).count() == 0);
    // testx15 … testx18：两个外面的时刻比、一头加减几个月
    const end = plus_days(90);
    try #expect(try topics.where(|t| => begin <= t.create_time and t.create_time <= end.add_months(-1)).count() == 60
        and try topics.where(|t| => end <= end.add_months(-3)).count() == 0
        and try topics.where(|t| => end >= end.add_months(-3)).count() == 100);
    // testx20：三个聚合合成一份
    const t1 = topics.where(|t| => t.stars < 110)
        .group_by(|t| => "type1")
        .select(|g| => .{ .kind = g.key, .n = g.count() });
    const t2 = topics.where(|t| => t.stars < 120)
        .group_by(|t| => "type2")
        .select(|g| => .{ .kind = g.key, .n = g.count() });
    const t3 = topics.where(|t| => t.stars < 130)
        .group_by(|t| => "type3")
        .select(|g| => .{ .kind = g.key, .n = g.count() });
    const all = try t1.union_all(t2).union_all(t3).to_list();
    try #expect(all.len == 3 and all[0].n + all[1].n + all[2].n == 60);
    const whole = try topics.group_by(|t| => 1 as i32)
        .select(|g| => .{ .n = g.count(), .one = g.key, .top = g.max(|t| => t.stars) })
        .to_list();
    try #expect(whole.len == 1 and whole[0].n == 100 and whole[0].one == 1 and whole[0].top.! == 199);
    try #expect((try topics.where(|t| => t.stars < 0)
        .group_by(|t| => true)
        .select(|g| => g.count())
        .to_list()).len == 0);
    // testx21：按年、月分组再排
    const months = try blogs.group_by(|b| => .{ .y = b.create_time.year, .m = b.create_time.month })
        .order_by(|g| => g.key.y)
        .then_by_desc(|g| => g.key.m)
        .select(|g| => .{ .y = g.key.y, .m = g.key.m, .n = g.count() }).to_list();
    try #expect(months.len == 4 and months[0].m == 4 and months[3].m == 1 and months[3].n == 31);
    // testx11 … testx13、testx27、testx28：枚举当整数、在几个里、没有时的默认值
    _ = try db.insert(KindTopic)
        .values(&.{
            .{ .id = "1", .stars = 1, .title = null, .kind = .student },
            .{ .id = "2", .stars = 2, .title = null, .kind = .classer }
        })
        .execute();
    const mine = db.from(KindTopic).where(|k| => k.id in .{ "1", "2" });
    try #expect((try mine.order_by(|k| => k.id).select(|k| => k.kind as i32).to_list())[1] == 9);
    try #expect(try mine.where(|k| => k.kind as i32 in db.from(KindTopic)
        .where(|x| => x.id == "2")
        .select(|x| => x.kind as i32))
        .count() == 1);
    const wanted = [_]Role{ .classer, .teacher };
    try #expect(try mine.where(|k| => k.kind in wanted[0..]).count() == 1);
    try #expect(try topics.where(|t| => t.stars < 105)
        .left_join(mine, |t, k| => t.id == k.id)
        .where(|t, k| => (k?.kind ?? .teacher) == .teacher)
        .count() == 3);
    try #expect(try topics.where(|t| => t.stars < 105)
        .left_join(mine, |t, k| => t.id == k.id)
        .where(|t, k| => (k?.kind ?? .teacher) in wanted[0..])
        .count() == 4);
    const kinds = try topics.where(|t| => t.stars < 103)
        .left_join(mine, |t, k| => t.id == k.id)
        .order_by(|t, k| => t.stars)
        .select(|t, k| => .{
            .kind = k?.kind ?? .teacher,
            .odd = if (t.stars == 101) .classer else k?.kind ?? .student
        })
        .to_list();
    try #expect(kinds[0].kind == .teacher
        and kinds[2].kind == .classer
        and kinds[1].kind == .student
        and kinds[1].odd == .classer
        and kinds[0].odd == .student);
    _ = try mine.delete();
    // testx14、testx22、testx26：取一截再判断；布尔取反
    try #expect(try topics.where(|t| => t.id[0..1] == "1" and t.id[0..1].trim() != "" and t.id.len != 0).count() == 11
        and try blogs.where(|b| => (!b.deleted) == false).count() == 0);
    const row = (try blogs.where(|b| => b.id == "12")
        .select(|b| => .{
            .same = b.id == "12",
            .other = b.id[0..1] == b.title.to_lower_ascii(a),
            .text = b.content ?? b.title[1..2]
        })
        .first()).!;
    try #expect(row.same and !row.other and row.text == "content12");
    // testFindInSet、testSetConstant、joiningTest、switchCase
    _ = try topics.where(|t| => t.id == "4").select(|t| => .{ .title = "103,104" }).update();
    try #expect(try blogs.where(|b| => b.id in topics.where(|t| => text.csv_has(t.title ?? "", 104))
        .select(|t| => t.id))
        .count() == 1);
    _ = try topics.where(|t| => t.id == "4").select(|t| => .{ .title = "标题4" }).update();
    const same = try topics.select(|t| => .{ .id = "123" }).to_list();
    try #expect(same.len == 100 and same[50].id == "123");
    const glued = try blogs.where(|b| => b.star < 3).group_by(|b| => b.deleted).select(|g| => .{
        .low = g.join_text(|b| => if (b.score == 0) $"{b.content}{b.url}" else null, "|"),
        .high = g.join_text(|b| => if (b.score == 1.2) $"{b.id}{b.top}" else null, "|")
    }).to_list();
    try #expect(glued[0].low == null and glued[0].high.!.count("|") == 2);
    const turned = try blogs.where(|b| => b.star < 5)
        .order_by(|b| => if (b.star == 3) b.title else if (b.star == 1) "a" else "z")
        .then_by(|b| => b.star)
        .select(|b| => b.star)
        .to_list();
    try #expect(turned[0] == 1 and turned[1] == 3 and turned[2] == 0);
}

// 计算属性：一句 return 的函数，条件、排序、分组、连接里都能用
fn weight(b: Blog) i32 { return b.star * 2 + 1; }
fn short_title(b: Blog) []const u8 { return b.title[0..6]; }

// pgsql/QueryTest19、QueryTest15、QueryTest27：聚合之间的算式、随机排、计算属性、派生表上的或、连同一张表几次
fn query_test27(db: *const $S, a: mem.Allocator) !void {
    const blogs = db.from(Blog);
    const topics = db.from(Topic);
    // testItem：100 - (和 + 和) * 100 / 和，留三位；除数是 0 时是 null
    const rates = try blogs.group_by(|b| => b.status).order_by(|g| => g.key).select(|g| => .{
        .kind = g.key,
        .rate = (100 - ((g.sum(|b| => b.score)
            ?? 0) + (g.sum(|b| => b.order) ?? 0)) * 100 / (g.sum(|b| => if (b.star == 0) null
            else b.star as d128) ?? 1)).round_to(3),
        .none = if (g.sum(|b| => b.star) == 0) null else g.count()
    }).to_list();
    for r in rates {
        var score: d128 = 0;
        var order: d128 = 0;
        var star: d128 = 0;
        for b in try blogs.where(|b| => b.status == r.kind).to_list() {
            score += b.score;
            order += b.order;
            star += b.star as d128;
        }
        const gap = r.rate - (100 - (score + order) * 100 / star);
        try #expect(gap < 0.001 and gap > -0.001 and r.none.! >= 34);
    }
    // testRandom、updateTable：随机排、随机抽
    const mixed = try topics.order_by(|t| => nums.random()).select(|t| => t.stars).to_list();
    var sorted = true;
    for i in [1..mixed.len) { sorted = sorted and mixed[i - 1] < mixed[i]; }
    try #expect(mixed.len == 100 and !sorted);
    for x in try topics.take(20).select(|t| => nums.random()).to_list() { try #expect(x >= 0 and x < 1); }
    // test1 … test6：计算属性
    try #expect(try blogs.where(|b| => weight(b) > 100 and weight(b) in [101..111]).count() == 6);
    try #expect((try blogs.order_by_desc(|b| => weight(b))
        .take(1)
        .select(|b| => .{ .w = weight(b), .t = short_title(b) })
        .first()).!.w == 199);
    const heads = try blogs.where(|b| => weight(b) < 200)
        .group_by(|b| => short_title(b))
        .select(|g| => .{ .head = g.key, .n = g.count(), .top = g.max(|b| => weight(b)) })
        .order_by_desc(|x| => x.n)
        .then_by(|x| => x.head)
        .to_list();
    try #expect(heads.len == 10 and heads[0].head == "title1" and heads[0].n == 11 and heads[0].top.! == 39);
    try #expect(try blogs.join(topics, |b, t| => weight(b) == t.stars - 100)
        .where(|b, t| => short_title(b) == "title4")
        .order_by(|b, t| => weight(b))
        .count() == 11);
    // testSubqueryAnonymous、testDerivedTable1 … 4、testMapChain：选好再筛，条件带着或
    const view = blogs.left_join(blogs, |b, t| => b.id == t.id)
        .select(|b, t| => .{ .score = b.score, .status = t.status, .order = b.order * 10, .top = b.top });
    try #expect(try view.where(|o| => o.status == 0 and o.order == 36).count() == 1);
    try #expect(try view.where(|o| => o.status == 0 or o.order == 12).count() == 35);
    // testaaaa54、testaaaa541：先筛再连两次自己
    const own = blogs.where(|b| => b.title.contains("title1"));
    try #expect(try own.left_join(blogs, |a, b| => a.title == b.title)
        .left_join(blogs, |a, b, c| => c.id == b.id)
        .where(|a, b, c| => c.star != null)
        .count() == 11);
    // tes123txxx、testa、test123：日期写成文字再比
    try #expect(try topics.where(|t| => dates.format(a, t.create_time, "yyyy年MM月dd日") == "2020年01月02日")
        .count() == 1);
    const months = try topics.where(|t| => dates.format(a, t.create_time, "yyyy-MM") >= "2020-02"
        and dates.format(a, t.create_time, "yyyy-MM") <= "2020-03")
        .group_by(|t| => dates.format(a, t.create_time, "yyyy-MM"))
        .order_by(|g| => g.key)
        .select(|g| => .{ .month = g.key, .n = g.count() })
        .to_list();
    try #expect(months.len == 2 and months[0].month == "2020-02" and months[0].n == 29 and months[1].n == 31);
    // testOrderCase、testCaseWhenLazy
    const by_case = try topics.where(|t| => t.stars < 104)
        .order_by(|t| => if (t.stars >= 103) 2 else if (t.stars <= 101) 3 else 4)
        .then_by(|t| => t.stars)
        .select(|t| => .{ .s = t.stars, .is = if (t.title == "标题3") "1" else "2" })
        .to_list();
    try #expect(by_case[0].s == 103 and by_case[0].is == "1" and by_case[1].s == 100 and by_case[3].s == 102);
    // testJoining … testJoining4：拼好的再连
    const glued = blogs.group_by(|b| => b.title)
        .select(|g| => .{ .title = g.key, .all = g.join_text(|b| => b.content, ",") });
    try #expect(try blogs.left_join(glued, |b, j| => b.content == j.all)
        .where(|b, j| => j.title == "title5")
        .count() == 1);
    // testCountSubQueryCount
    try #expect(try blogs.where(|b| => b.star <= topics.count(|t| => t.stars == b.star + 100)).count() == 2);
    // concat1：原生 SQL 读一列
    try #expect((try db.sql_query("select ? as aa", .{"ab"}, []const u8))[0] == "ab");
}

// GenericWithDatabaseTest、QueryTest19：写到别的表和 schema、只写变了的、自增自减；原生 SQL 当表再连再分组；文字当数、拼起来比大小
fn writes_elsewhere(db: *const $S, a: mem.Allocator) !void {
    var stmts = List(query.Rendered).init(a);
    defer stmts.deinit();
    const dry = db.dry_run(&stmts);
    const row = Topic{ .id = "123", .stars = 1, .title = null, .create_time = begin };
    const other = dry.with_table(Topic, .{ .name = "abc", .schema = "xcv" });
    _ = try other.insert(Topic).values(&.{row}).execute();
    _ = try other.update(Topic).entity(row).execute();
    _ = try other.delete(Topic).entity(row).execute();
    _ = try other.from(Topic)
        .where(|t| => t.id == "123")
        .select(|t| => .{ .title = "123", .stars = t.stars - 2 })
        .update();
    try #expect(stmts.items.len == 4);
    for s in stmts.items {
        try #expect(s.sql.contains("abc") and s.sql.contains("xcv") and !s.sql.contains("jt_topic"));
    }
    // 只写不空的、只写空的；一列也没有就不发
    stmts.clear();
    _ = try dry.update(Topic).entity(row).not_null().execute();
    _ = try dry.update(Topic).entity(row).only_null().execute();
    try #expect(stmts.items.len == 2
        and !stmts.items[0].sql.contains("title")
        and stmts.items[1].sql.contains("title")
        and !stmts.items[1].sql.contains("stars"));
    // updateTest24 … updateTest29：在原来的值上加减，几列一起
    const one = db.from(Blog).where(|b| => b.id == "20");
    const was = (try one.first()).!;
    try #expect(try one.select(|b| => .{ .star = b.star + 2, .score = b.score + 2, .status = b.status - 1 })
        .update() == 1);
    const now = (try one.first()).!;
    try #expect(now.star == was.star + 2 and now.score == was.score + 2 and now.status == was.status - 1);
    try #expect(try one.select(|b| => .{ .star = b.star - 2, .score = b.score - 2, .status = b.status + 1 })
        .update() == 1);
    try #expect(try db.from(Blog).where_key("20").select(|b| => .{ .star = b.star * 1 }).update() == 1);
    // 存下来的查询接着写：条件、排序并进去（不套派生表），参数各是各的；能改能删；回收站、排序都跟着
    const low = 90;
    const high = 97;
    const few = db.from(Blog).where(|b| => b.star > low and b.id in .{ "91", "95", "99" }).order_by_desc(|b| => b.star);
    const fewer = few.where(|b| => b.star < high or b.id == "nope");
    try #expect(!(try fewer.to_sql()).sql.contains("(SELECT"));
    const got = try fewer.select(|b| => b.star).to_list();
    try #expect(got.len == 2 and got[0] == 95 and got[1] == 91 and try fewer.where(|b| => b.star != 95).count() == 1);
    try #expect(try fewer.join(db.from(Topic), |b, t| => b.id == t.id and t.stars > 100 + low).count() == 2);
    const by_status = try fewer.group_by(|b| => b.status).select(|g| => g.count()).to_list();
    try #expect(by_status.len == 1 and by_status[0] == 2);
    try #expect(try fewer.select(|b| => .{ .content = "改过" }).update() == 2
        and try db.from(Blog).where(|b| => b.content == "改过").count() == 2);
    try #expect(try fewer.where(|b| => b.star == 95).delete() == 1
        and try fewer.count() == 1
        and try few.with_deleted().count() == 3);
    _ = try db.from(Blog).with_deleted().where(|b| => b.id == "95").select(|b| => .{ .deleted = false }).update();
    // 取几行、去重按写的先后：先取三行再筛，和存成变量再写一样
    const head = db.from(Blog).order_by(|b| => b.star).take(3);
    try #expect(try db.from(Blog).order_by(|b| => b.star).take(3).where(|b| => b.star >= 2).count() == 1
        and try head.where(|b| => b.star >= 2).count() == 1);
    try #expect((try db.from(Blog)
        .order_by(|b| => b.star)
        .take(3)
        .order_by_desc(|b| => b.star)
        .select(|b| => b.star)
        .to_list())[0] == 2);
    try #expect((try db.from(Blog).distinct_rows().select(|b| => b.status).to_list()).len == 100
        and (try db.from(Blog).select(|b| => b.status).distinct_rows().to_list()).len == 2);
    if (few.take(2).where(|b| => b.star > 0).delete()) |_| try #expect(false)
    else |e| try #expect(e == error.not_a_table);
    if (db.from(Blog).order_by(|b| => b.star).select(|b| => .{ .star = 0 as i32 }).update()) |_| try #expect(false)
    else |e| try #expect(e == error.no_where_condition);
    // queryLargeColumnTest14：不许真删的会话；明说 hard 的照删，软删除的不受影响
    var careful = db.*;
    careful.hard_delete = .forbid;
    if (careful.delete(Topic).entity(row).execute()) |_| try #expect(false)
    else |e| try #expect(e == error.hard_delete_forbidden);
    if (careful.from(Topic).where(|t| => t.id == "123").delete()) |_| try #expect(false)
    else |e| try #expect(e == error.hard_delete_forbidden);
    try #expect(try careful.delete(Topic).entity(row).hard().execute() == 0
        and try careful.from(Blog).where(|b| => b.id == "nope").delete() == 0);
    // testUnion1：一段原生 SQL 当表，连上别的、分组
    const states = db.from(Topic)
        .of_sql(
            "select id, stars, title, create_time from jt_topic where stars < ? union all select id, stars, title, create_time from jt_topic where stars > ?",
            .{ 102 as i32, 197 as i32 }
        );
    const seen = try states.left_join(db.from(Blog), |s, b| => s.id == b.id and b.star > 50)
        .group_by(|s, b| => b?.star == null)
        .order_by(|g| => g.count())
        .select(|g| => .{ .none = g.key, .n = g.count(), .text = $"{g.count(|s, b| => b?.star != null)} 个" })
        .to_list();
    try #expect(seen.len == 2
        and seen[0].n == 2
        and seen[1].n == 2
        and (seen[0].text == "2 个" or seen[1].text == "2 个"));
    // testaaa、aaa、testNow、testConcat
    const said = try db.from(Topic)
        .where(|t| => t.stars == 103)
        .select(|t| => .{
            .id = t.id,
            .all = db.from(Blog)
                .where(|b| => b.id == t.id and b.create_time < plus_days(500))
                .join_text(|b| => b.content, "->")
        })
        .to_list();
    try #expect(said[0].all.! == "content3");
    try #expect(try db.from(Topic).where(|t| => t.id as i64 + 1 == 43).count() == 1
        and (try db.from(Topic).select(|t| => t.id as i64).max()).! == 99);
    try #expect(try db.from(Blog).where(|b| => $"{b.title},{b.id}" >= $"{b.title},{b.id}").count() == 100);
}

// 博客左连一个每个主题一行的来源（派生表、起了名字的）
fn one_topic(db: *const $S, per: $Q) !void {
    const rows = try db.from(Blog).left_join(per, |b, x| => b.id == x.id)
        .where(|b, x| => b.id != "" and x.id == "3")
        .select(|b, x| => .{ .id = b.id, .n = x.n })
        .to_list();
    try #expect(rows.len == 1 and rows[0].id == "3" and rows[0].n.! == 1);
}

// QueryTest20：分组筛过再按聚合排、整行 / 几列 / 换名字、默认值、连接条件写几条、连分好组的（直接连、起了名字的）、连筛过的
fn query_test20(db: *const $S) !void {
    const mine = db.from(Blog).where(|b| => b.content.contains("content1")); // 10 … 19：1 号的前面改过了
    const totals = try mine.group_by(|b| => b.title)
        .where(|g| => g.sum(|b| => b.star) < 13)
        .select(|g| => .{
            .title = g.key,
            .stars = g.sum(|b| => b.star),
            .last = g.max(|b| => b.create_time),
            .n = g.count()
        })
        .order_by_desc(|x| => x.last)
        .to_list();
    try #expect(totals.len == 3 and totals[0].title == "title12" and totals[2].title == "title10");
    try #expect(totals[0].stars == 12 and totals[0].n == 1 and totals[0].last.! == plus_days(12));
    const same = try mine.select(|b| => b).order_by(|b| => b.star).to_list();
    try #expect((try mine.to_list()).len == 10
        and same.len == 10
        and same[0].id == "10"
        and same[9].url.!.ends_with("/19"));
    const some = try mine.where(|b| => b.title == "title12")
        .select(|b| => .{ .id = b.id, .star = b.star, .status = b.status })
        .to_list();
    try #expect(some.len == 1 and some[0].id == "12" and some[0].star == 12 and some[0].status == 0);
    try #expect((try mine.where(|b| => b.title == "title12")
        .select(|b| => b.url ?? "123")
        .to_list())[0].ends_with("/12"));
    const topic = try db.from(Topic)
        .left_join(db.from(Blog).where(|b| => b.title.contains("234")), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "3")
        .select(|t, b| => .{ .topic = t, .title = b.title, .next = (b.star ?? 0) + 1 })
        .to_list();
    try #expect(topic.len == 1 and topic[0].topic.stars == 103 and topic[0].title == null and topic[0].next == 1);
    const per = db.from(Topic)
        .where(|t| => t.id == "3")
        .group_by(|t| => t.id)
        .select(|g| => .{ .id = g.key, .n = g.count() });
    try one_topic(db, per);
    try one_topic(db, try per.cte("jt_per_topic"));
    const with = try db.from(Blog).left_join(db.from(Topic).where(|t| => t.id == "3"), |b, t| => b.id == t.id)
        .where(|b, t| => b.id == "3" and t.id == "3")
        .select(|b, t| => .{ .blog = b.title, .topic = t.title })
        .to_list();
    try #expect(with.len == 1 and with[0].blog == "title3" and with[0].topic.! == "标题3");
    // QueryTest21 的 testWhereGroup … testWhereGroup6、typeTest、caseWhenTest1、2：组里只数、只加一部分；分支的值当条件
    const parts = try mine.group_by(|b| => b.is_top)
        .select(|g| => .{
            .top = g.key,
            .big = g.count(|b| => b.star >= 15),
            .kinds = g.count_distinct(|b| => if (b.star >= 15) b.status else null),
            .score = g.sum(|b| => if (b.star >= 15) b.score else null),
            .once = g.sum_distinct(|b| => if (b.star >= 15) b.score else null)
        })
        .order_by(|x| => x.top)
        .to_list();
    try #expect(parts.len == 2 and parts[0].big == 3 and parts[1].big == 2 and parts[0].kinds == 2);
    try #expect(parts[0].score.!.round_to(1) == 3.6 and parts[1].score.!.round_to(1) == 2.4 and parts[0].once.! == 1.2);
    const picked = try db.from(Topic)
        .where(|t| => (if (t.title == "标题3") 1 else if (t.title == "标题4" and t.stars == 104) t.stars else 3) == 104)
        .select(|t| => .{ .id = t.id, .kind = if (t.title == "标题4") "1" else "2" })
        .to_list();
    try #expect(picked.len == 1 and picked[0].id == "4" and picked[0].kind == "1");
    // QueryTest25：按条件给的次序排（几支都是常量）、分组选几列再筛、选好的列接着筛、EXISTS 当一列
    const ordered = try db.from(Topic)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .left_join(db.from(Blog), |t, b, c| => t.id == c.id)
        .order_by(|t, b, c| => if (b.title.contains("23")) 1
            else if (b.content.contains("45")) 2
            else if (b.title.contains("61")) 3
            else 5)
        .then_by(|t, b, c| => t.stars)
        .select(|t, b, c| => t.id)
        .to_list();
    try #expect(ordered.len == 100
        and ordered[0] == "23"
        and ordered[1] == "45"
        and ordered[2] == "61"
        and ordered[3] == "0");
    const tuples = try db.from(Topic).group_by(|t| => .{ .id = t.id, .title = t.title })
        .select(|g| => .{ .id = g.key.id, .n = g.count(), .stars = g.sum(|t| => t.stars) })
        .where(|x| => x.id == "12")
        .to_list();
    try #expect(tuples.len == 1 and tuples[0].n == 1 and tuples[0].stars == 112);
    const maps = try mine.select(|b| => .{ .aa = b.id, .bb = b.star, .one = "1" as []const u8 })
        .where(|x| => x.aa == "12")
        .to_list();
    try #expect(maps.len == 1 and maps[0].bb == 12 and maps[0].one == "1");
    const blogs = db.from(Blog);
    const has = try db.from(Topic).order_by(|t| => t.stars)
        .select(|t| => .{ .id = t.id, .same = blogs.any(|b| => b.id == t.id and b.star > 97) }).to_list();
    try #expect(!has[97].same and has[98].same and has[99].same);
    // 数字的列当文字找
    try #expect(try mine.where(|b| => (b.star as []const u8).contains("12") and b.star > 1).count() == 1);
    try #expect(try db.from(Topic).where(|t| => t.title.contains("标题1") and t.stars > 110).count() == 9);
}

// QueryTest14：一列里找另一列的文字（不含、开头、结尾、另一列的一段、数字写成文字），空的顶上另一列
fn query_test14(db: *const $S) !void {
    const both = db.from(Blog);
    const topics = db.from(Topic);
    try #expect(try both.left_join(topics, |b, t| => b.id == t.id)
        .where(|b, t| => b.title.contains(t.id))
        .count() == 100);
    try #expect(try both.left_join(topics, |b, t| => b.id == t.id)
        .where(|b, t| => !b.title.contains(t.id))
        .count() == 0);
    try #expect(try both.left_join(topics, |b, t| => b.id == t.id)
        .where(|b, t| => b.id.starts_with(t.id) and b.title.ends_with(t.id))
        .count() == 100);
    try #expect(try both.left_join(topics, |b, t| => b.id == t.id)
        .where(|b, t| => b.id.contains((t.id ?? "")[1..2]) and b.star > 9)
        .count() == 90);
    // 主题的 stars 是 100 起：写成文字以后，后两位是博客的号
    try #expect(try both.join(topics, |b, t| => b.id == t.id)
        .where(|b, t| => $"{t.stars}".contains(b.id))
        .count() == 100);
    try #expect(try both.join(topics, |b, t| => b.id == t.id)
        .where(|b, t| => $"{t.stars}".ends_with(b.id) and !b.id.contains("9") and b.star > 9)
        .count() == 72);
    const rows = try both.left_join(topics.where(|t| => t.stars < 102), |b, t| => b.id == t.id)
        .where(|b, t| => b.star in [1..3] and (t.title ?? b.title) != "x")
        .order_by(|b, t| => b.star)
        .select(|b, t| => .{ .id = b.id, .abc = t.title ?? b.title })
        .to_list();
    try #expect(rows.len == 3 and rows[0].abc == "标题1" and rows[1].abc == "title2");
}

// QueryTest9：取一行的几种（没有、多了各报什么）、换个报的错；按日期的文字分组、排序；默认值当条件；IN 一条先写好的查询
fn query_test9(db: *const $S, a: mem.Allocator) !void {
    try #expect(try db.from(Topic)
        .join(db.from(Blog), |t, b| => t.id == b.id)
        .where(|t, b| => t.id == "12")
        .count() == 1);
    const nobody: []const u8 = "xaaaaa";
    const topics = db.from(Topic);
    const missing = topics.where(|t| => t.id == nobody);
    try #expect(try missing.first() == null and try db.find(Topic, nobody) == null and !try missing.any());
    try #expect_error(error.no_rows, missing.first_or_error());
    try #expect_error(error.no_rows, missing.single());
    try #expect_error(error.no_rows, db.find_or_error(Topic, nobody));
    try #expect_error(error.many_rows, topics.single());
    try #expect_error(error.many_rows, topics.join(db.from(Blog), |t, b| => t.id == b.id).single());
    try #expect_error(error.no_such_topic, topic_or_own_error(db, nobody));
    try #expect((try topics.where(|t| => t.id == "3").single()).stars == 103 and try topics.any());
    // entityQuery1、testDsl1：两张表的条件和排序，取第一行；按日期的文字排
    const newest = try topics.left_join(db.from(Topic), |x, y| => x.id == y.id)
        .where(|x, y| => x.title.starts_with("标题1") and y.create_time >= plus_days(12))
        .order_by_desc(|x, y| => dates.format(a, x.create_time, "yyyy-MM-dd HH:mm:ss"))
        .then_by(|x, y| => x.title ?? "")
        .select(|x, y| => .{
            .title = x.title,
            .at = dates.format(a, x.create_time, "yyyy-MM-dd HH:mm:ss"),
            .stars = y.stars
        })
        .first();
    try #expect(newest.!.title.! == "标题19" and newest.!.at == "2020-01-20 01:01:01" and newest.!.stars.! == 119);
    // testDsl2、dslTest6、havingQueryTest1：组的键是日期的文字，组里再取它
    const days = try topics.where(|t| => dates.format(a, t.create_time, "yyyy/MM/dd") <= "2020/01/03")
        .group_by(|t| => dates.format(a, t.create_time, "yyyy/MM/dd"))
        .where(|g| => g.count() != 2 and (g.sum(|t| => t.stars) ?? 0) >= 101)
        .order_by(|g| => g.key)
        .select(|g| => .{
            .day = g.key,
            .n = g.count(),
            .most = g.max(|t| => dates.format(a, t.create_time, "yyyy/MM/dd"))
        })
        .to_list();
    try #expect(days.len == 2 and days[0].day == "2020/01/02" and days[1].most.! == "2020/01/03" and days[1].n == 1);
    // testDsl3 … testDsl5、testQuery5 … 7：默认值、空文字、列和列比
    try #expect(try topics.where(|t| => t.create_time <= t.create_time and t.id != "" and (t.title ?? t.id) != t.id)
        .count() == 100);
    try #expect(try topics.where(|t| => t.id.trim().len == 0 or t.title == "").count() == 0);
    const wanted = db.from(Blog).where(|b| => b.id == "12").select(|b| => b.id);
    const row = try topics.where(|t| => t.id in wanted)
        .select(|t| => .{ .abc = t.id, .stars = $"{t.stars}", .efg = dates.format(a, t.create_time, "yyyy-MM-dd") })
        .single();
    try #expect(row.abc == "12" and row.stars == "112" and row.efg == "2020-01-13");
    try #expect(try topics.where(|t| => dates.format(a, t.create_time, "yyyy/MM/dd") == "2020/01/13"
        and (t.stars != 1 or t.create_time <= begin or !t.title.contains("abc"))).count() == 1);
}

// 没有时报自己的错（Java 的 firstNotNull(() -> new MyAppException(…))）
fn topic_or_own_error(db: *const $S, id: []const u8) !Topic {
    return (try db.find(Topic, id)) ?? return error.no_such_topic;
}

// QueryTest10：空的列表、日期写成文字比范围、组上的各种比法、文字的函数一个套一个、关系上没有的先连再选
fn query_test10(db: *const $S, a: mem.Allocator) !void {
    const none: []const []const u8 = &.{};
    const blogs = db.from(Blog);
    try #expect(try blogs.where(|b| => b.id in none).count() == 0
        and try blogs.where(|b| => b.id not in none).count() == 100);
    const lo: []const u8 = "2020-01-02";
    const hi: []const u8 = "2020-01-05";
    const day_counts = [_]i64{
        try blogs.where(|b| => dates.format(a, b.create_time, "yyyy-MM-dd") in [lo..hi]).count(),
        try blogs.where(|b| => dates.format(a, b.create_time, "yyyy-MM-dd") in (lo..hi)).count(),
        try blogs.where(|b| => dates.format(a, b.create_time, "yyyy-MM-dd") in (lo..hi]).count(),
        try blogs.where(|b| => dates.format(a, b.create_time, "yyyy-MM-dd") in [lo..hi)).count()
    };
    try #expect(day_counts[0] == 4 and day_counts[1] == 2 and day_counts[2] == 3 and day_counts[3] == 3);
    try #expect(try blogs.where(|b| => dates.format(a, b.create_time, "yyyy-MM-dd").starts_with("2020-02"))
        .count() == 29);
    // test2 … test4：组上的最大最小和文字、和彼此比
    const grouped = try db.from(Blog).where(|b| => b.star < 20).group_by(|b| => b.id)
        .where(|g| => (g.max(|b| => b.id) ?? "").contains("1")
            and !(g.max(|b| => b.id) ?? "").starts_with("2")
            and !(g.max(|b| => b.id) ?? "").ends_with("9")
            and g.max(|b| => b.id) == g.min(|b| => b.id)
            and g.max(|b| => b.star) >= g.min(|b| => b.star)
            and g.max(|b| => b.id) != "15")
        .order_by(|g| => g.key)
        .select(|g| => g.key)
        .to_list();
    try #expect(grouped.len == 9 and grouped[0] == "1" and grouped[1] == "10" and grouped[8] == "18");
    // testDraft9 … testDraft14：函数一个套一个
    const chained = try db.from(Topic)
        .where(|t| => (t.title ?? "").to_lower_ascii(a).trim().to_upper_ascii(a)[0..2] == "标题"
            and dates.format(a, t.create_time, "yyyy-MM").to_lower_ascii(a)[1..7].trim().contains("020-01")
            and t.id.to_upper_ascii(a) == t.id.to_lower_ascii(a))
        .order_by(|t| => t.stars)
        .select(|t| => .{
            .id = t.id,
            .swapped = (t.title ?? "").to_lower_ascii(a).replace(a, "标题", " T "),
            .cut = (t.title ?? "").to_lower_ascii(a).trim()[1..3],
            .left = fmt.alloc_print(a, $" {t.id} ").trim_start().to_upper_ascii(a)
        })
        .to_list();
    try #expect(chained.len == 31
        and chained[5].swapped == " T 5"
        and chained[5].cut == "题5"
        and chained[5].left == "5 ");
}

// QueryTest17：选好几列的再连、再分组；和处理过的文字比；先按默认值、再随机排；按日期的文字分组；换了名字的列接着筛
fn query_test17(db: *const $S, a: mem.Allocator) !void {
    const picked = db.from(Blog)
        .where(|b| => b.star >= 90)
        .select(|b| => .{ .top = b.is_top, .score = b.score, .id = b.id });
    const per = try picked.join(db.from(Topic), |x, t| => x.id == t.id)
        .group_by(|x, t| => x.top)
        .select(|g| => .{ .top = g.key, .score = g.sum(|x, t| => x.score), .n = g.count(|x, t| => t.stars > 0) })
        .order_by(|x| => x.top)
        .to_list();
    try #expect(per.len == 2 and per[0].n == 5 and per[1].score.!.round_to(1) == 6);
    const cte = try picked.cte("jt_picked");
    const named = try db.query(cte.left_join(
        db.from(Topic).where(|t| => t.stars > 195),
        |x, t| => x.id == t.id
    )
        .where(|x, t| => x.score > 0)
        .group_by(|x, t| => x.top)
        .where(|g| => g.count() > 1)
        .order_by(|g| => g.key)
        .select(|g| => .{ .top = g.key, .all = g.count(), .n = g.count(|x, t| => t?.stars != null) }))
        .to_list();
    try #expect(named.len == 2 and named[0].all == 5 and named[0].n == 2 and named[1].n == 2);
    const titles = try db.from(Topic).where(|t| => t.stars < 102)
        .left_join(db.from(Blog), |t, b| => t.id == b.id)
        .group_by(|t, b| => t.id)
        .select(|g| => .{
            .code = g.key,
            .name = g.join_text(|t, b| => b.title, ","),
            .once = g.join_text_distinct(|t, b| => b.title, ",")
        })
        .order_by(|x| => x.code)
        .to_list();
    try #expect(titles.len == 2 and titles[1].name.! == "title1" and titles[0].once.! == "title0");
    const shout: []const u8 = "TITLE9";
    try #expect(try db.from(Blog).where(|b| => b.title.contains(shout.to_lower_ascii(a))).count() == 11);
    const shuffled = try db.from(Topic).where(|t| => t.stars > 197)
        .order_by_desc(|t| => t.title ?? "")
        .then_by(|t| => nums.random())
        .select(|t| => .{ .id = t.id, .at = nums.random() })
        .to_list();
    try #expect(shuffled.len == 2 and shuffled[0].id == "99" and shuffled[1].id == "98");
    const at_days = try db.from(Blog).where(|b| => b.star < 3)
        .group_by(|b| => dates.format(a, b.publish_time ?? b.create_time, "yyyy-MM-dd"))
        .select(|g| => .{ .day = g.key, .n = g.count() })
        .order_by(|x| => x.day)
        .to_list();
    try #expect(at_days.len == 3 and at_days[0].day == "2020-01-01" and at_days[2].n == 1);
    const swapped = try db.from(Topic).where(|t| => t.id == "12")
        .select(|t| => .{ .name = t.id, .code = t.title })
        .where(|x| => x.code.contains("12"))
        .to_list();
    try #expect(swapped.len == 1 and swapped[0].name == "12" and swapped[0].code.! == "标题12");
}

// QueryTest13、StringFunctionsTest、QueryTest2.query24：分组的结果再左连、取整行；长度是另一列的截取；按随机数分组
fn derived_and_pieces(db: *const $S) !void {
    const counted = db.from(Blog).where(|b| => b.star > 1)
        .group_by(|b| => b.id)
        .select(|g| => .{ .blog_id = g.key, .blog_count = g.count() });
    const rows = try counted.left_join(db.from(Topic), |g, t| => g.blog_id == t.id)
        .where(|g, t| => g.blog_count <= 123)
        .select(|g, t| => t)
        .to_list();
    const stars = try db.from(Blog).where(|b| => b.star > 1).count();
    try #expect(rows.len as i64 == stars and rows[0].!.id.len != 0);
    const times = try db.from(Blog).where(|b| => b.star > 1)
        .select(|b| => .{ .blog_id = b.id, .date_time = b.create_time })
        .to_list();
    try #expect(times.len == rows.len);
    const wanted = db.from(Blog)
        .where(|b| => b.create_time.year == 2020 and b.title[1..3].contains("it"))
        .where(|b| => b.title.trim().len != 0 and b.title != "");
    try #expect(try wanted.count() > 0);
    const cut = try db.from(Topic).where(|t| => t.stars > 197)
        .select(|t| => .{ .two = t.id[0..2], .many = t.id[0 .. t.stars as usize] })
        .to_list();
    try #expect(cut.len == 2 and cut[0].two.len == 2 and cut[0].many == cut[0].two);
    const one = try db.from(Blog).where(|b| => b.id == "1")
        .group_by(|b| => nums.random())
        .order_by(|g| => nums.random())
        .select(|g| => .{ .n = g.count(|b| => b.id != "") })
        .to_list();
    try #expect(one.len == 1 and one[0].n == 1);
    if (db.from(Blog).group_by(|b| => b.id).select(|g| => .{ .id = g.key }).single()) |_| try #expect(false)
    else |e| try #expect(e == error.many_rows);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(JtApp, a, &conn, .{});
    try seed(&db, a);
    try basic(&db, a);
    try joined(&db);
    try aggregate(&db);
    try paged(&db);
    try unions(&db);
    try subqueries(&db);
    try joined_totals(&db);
    try functions(&db, a);
    try date_parts(&db, a);
    try general(&db);
    try many_tables(&db);
    try conditions(&db, a);
    try group_totals(&db);
    try by_request(&db);
    try by_sort(&db, a);
    try joined_limits(&db);
    try ten_tables(&db);
    try query_test3(&db, a);
    try query_test4(&db, a);
    try query_test_rest(&db, a);
    try query_test7(&db);
    try query_test12(&db, a);
    try query_test18(&db, a);
    try windows(&db);
    try my_test1(&db);
    try query_test23(&db, a);
    try query_test24(&db, a);
    try query_test11(&db, a);
    try query_test27(&db, a);
    try query_test14(&db);
    try query_test9(&db, a);
    try query_test10(&db, a);
    try query_test17(&db, a);
    try query_test20(&db);
    try derived_and_pieces(&db);
    try writes_elsewhere(&db, a);
    try updates(&db, a);
    try updates_matching(&db, a);
    try deletes(&db, a);
    try inserts(&db, a);
}

test "Java QueryTest：按主键和范围、每一列都读得对、原生 SQL；连接、连派生表、连接后分组、分页、EXISTS；聚合没有行时是 null" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
