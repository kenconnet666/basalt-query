//*
对照 Java 版 mysql8/M8BankTest、SubJoinTest：银行、用户、银行卡。关系上的数数、取前几张、第一张的列、拼文字、嵌套投影，默认的写法和 group_join 的写法结果要一样。
哪条对哪个 Java 用例写在 parity_java.jsonc。
*//
import std.core.testing;
import std.core.mem;
import std.core.time.{DateTime};
import query;
import query.{col, dates, win};

const User = query.Entity(query.table("jb_user")
    .fields(.{
        .id = col.text().length(32).pk(),
        .name = col.text().length(50),
        .phone = col.text().length(20),
        .age = col.int()
    }));
const Bank = query.Entity(query.table("jb_bank")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50), .created_at = col.datetime() }));
const Card = query.Entity(query.table("jb_card")
    .fields(.{
        .id = col.text().length(32).pk(),
        .uid = col.text().length(32),
        .code = col.text().length(32),
        .kind = col.text().length(20),
        .bank_id = col.text().length(32),
        .opened_at = col.datetime()
    }));

const Banks = query.Schema(.{ User, Bank, Card }, .{
    .User = .{ .cards = query.many(Card, .{ .to = .uid }) },
    .Bank = .{ .cards = query.many(Card, .{ .to = .bank_id }) },
    .Card = .{ .user = query.one(User, .{ .from = .uid }), .bank = query.one(Bank, .{ .from = .bank_id }) }
});

fn day(y: i32, m: u8) DateTime {
    return .{ .year = y, .month = m, .day = 1, .hour = 0, .minute = 0, .second = 0 };
}

// 小明：2000 工商储蓄、2001 建设储蓄、2003 工商信用；小红：2002 工商信用、2004 建设储蓄；小刚没有卡
fn seed(db: *const $S) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    _ = try db.insert(User).values(&.{
        .{ .id = "u1", .name = "小明", .phone = "12345", .age = 18 },
        .{ .id = "u2", .name = "小红", .phone = "999", .age = 20 },
        .{ .id = "u3", .name = "小刚", .phone = "1", .age = 30 }
    }).execute();
    _ = try db.insert(Bank).values(&.{
        .{ .id = "1", .name = "工商银行", .created_at = day(1990, 1) },
        .{ .id = "2", .name = "建设银行", .created_at = day(2005, 1) },
        .{ .id = "3", .name = "招商银行", .created_at = day(2010, 1) }
    }).execute();
    _ = try db.insert(Card).values(&.{
        .{ .id = "c1", .uid = "u1", .code = "123", .kind = "储蓄卡", .bank_id = "1", .opened_at = day(2000, 1) },
        .{ .id = "c2", .uid = "u1", .code = "456", .kind = "储蓄卡", .bank_id = "2", .opened_at = day(2001, 1) },
        .{ .id = "c3", .uid = "u1", .code = "789", .kind = "信用卡", .bank_id = "1", .opened_at = day(2003, 1) },
        .{ .id = "c4", .uid = "u2", .code = "321", .kind = "信用卡", .bank_id = "1", .opened_at = day(2002, 1) },
        .{ .id = "c5", .uid = "u2", .code = "654", .kind = "储蓄卡", .bank_id = "2", .opened_at = day(2004, 1) }
    }).execute();
}

fn ids(rows: []const User) usize { // 用户的号按位记：1、2、4
    var n: usize = 0;
    for r in rows { n += (1 as usize) << (r.id[^1] - '1'); }
    return n;
}

// test1 … test3、test9、test10：卡 → 用户、银行；空值过滤；导航和手写的连接混着用
fn cards(db: *const $S) !void {
    try #expect((try db.from(Card).where(|c| => c.user.name == "小明").to_list()).len == 3);
    const both = try db.from(Card).where(|c| => c.user.phone.contains("1234") and c.bank.name == "工商银行").to_list();
    try #expect(both.len == 2);
    const three = try db.from(Card)
        .where(|c| => c.user.name == "小明" and c.bank.name == "工商银行")
        .order_by(|c| => c.code)
        .select(|c| => .{ .user = c.user.name, .bank = c.bank.name, .code = c.code }).to_list();
    try #expect(three.len == 2
        and three[0].code == "123"
        and three[1].bank.! == "工商银行"
        and three[1].user.! == "小明");
    const name: ?[]const u8 = null;
    try #expect((try db.from(Card).where(|c| => name == null or c.user.name == name).to_list()).len == 5);
    const joined = try db.from(Card)
        .left_join(db.from(Bank), |c, b| => c.bank_id == b.id)
        .where(|c, b| => c.user.name == "小明")
        .order_by(|c, b| => c.code)
        .select(|c, b| => .{ .code = c.code, .user = c.user.name, .bank = b.name })
        .to_list();
    try #expect(joined.len == 3 and joined[1].bank.! == "建设银行" and joined[1].user.! == "小明");
}

// test4、test5、whereSubQuery1 … 7：关系上的条件，三种写法一样
fn having(db: *const $S) !void {
    const some = try db.from(User).where(|u| => u.cards.where(|c| => c.bank.name == "工商银行").count() >= 2
        and !u.cards.any(|c| => c.bank.name == "招商银行")).to_list();
    try #expect(ids(some) == 1);
    try #expect(ids(try db.from(User)
        .where(|u| => u.cards.group_join().count(|c| => c.bank.name == "工商银行") >= 2)
        .to_list()) == 1);
    try #expect(ids(try db.from(User).where(|u| => u.cards.any(|c| => c.kind == "储蓄卡")).to_list()) == 3);
    const left: ?[]const u8 = null;
    const right: ?[]const u8 = "2";
    try #expect(ids(try db.from(User).where(|u| => u.cards.any(|c| => c.kind == "储蓄卡"
        and (left == null or c.code >= left) and (right == null or c.code <= right))).to_list()) == 1);
    const all = db.from(Card);
    try #expect(ids(try db.from(User)
        .where(|u| => all.any(|c| => c.uid == u.id and c.kind == "储蓄卡"))
        .to_list()) == 3);
    try #expect(ids(try db.from(User)
        .where(|u| => u.cards.where(|c| => c.kind == "储蓄卡").count() == 2)
        .to_list()) == 1);
    try #expect(ids(try db.from(User)
        .where(|u| => u.cards.group_join().count(|c| => c.kind == "储蓄卡") == 2)
        .to_list()) == 1);
    try #expect(ids(try db.from(User)
        .where(|u| => all.count(|c| => c.uid == u.id and c.kind == "储蓄卡") == 2)
        .to_list()) == 1);
    try #expect(ids(try db.from(User)
        .where(|u| => 2 == all.count(|c| => c.uid == u.id and c.kind == "储蓄卡"))
        .to_list()) == 1);
}

// test6、testQueryBankAndCardImplicitCountTest4、testFirst、partitionBy、testUserAutoSubQueryToGroupJoin2：最早的一张卡，它的列、它的银行
fn first(db: *const $S) !void {
    const oldest = try db.from(User)
        .where(|u| => u.cards.order_by(|c| => c.opened_at).select(|c| => c.bank.name).first() == "工商银行").to_list();
    try #expect(ids(oldest) == 3);
    const both = try db.from(User)
        .where(|u| => u.cards.order_by(|c| => c.opened_at).select(|c| => c.kind).first() == "储蓄卡"
            and u.cards.order_by(|c| => c.opened_at).select(|c| => c.bank.name).first() == "工商银行").to_list();
    try #expect(ids(both) == 1);
    const rows = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .user = u,
        .code = u.cards.order_by(|c| => c.opened_at).select(|c| => c.code).first(),
        .bank = u.cards.order_by(|c| => c.opened_at).select(|c| => c.bank.name).first()
    }).to_list();
    try #expect(rows.len == 3
        and rows[0].code.! == "123"
        and rows[1].bank.! == "工商银行"
        and rows[1].user.name == "小红");
    try #expect(rows[2].code == null and rows[2].bank == null);
}

// test7 … test8、test11 … test17、testQueryBankAndCardImplicitCountTest2 / 3：先排好取前几张，再判断、再拼
fn few(db: *const $S) !void {
    const rows = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .kinds = u.cards.order_by(|c| => c.opened_at).take(2).join_text(|c| => c.kind, ","),
        .banks = u.cards.where(|c| => c.kind == "储蓄卡")
            .order_by(|c| => c.opened_at)
            .skip(1)
            .take(2)
            .join_text(|c| => c.bank.name, ",")
    }).to_list();
    try #expect(rows[0].kinds.! == "储蓄卡,储蓄卡" and rows[1].kinds.! == "信用卡,储蓄卡" and rows[2].kinds == null);
    try #expect(rows[0].banks.! == "建设银行" and rows[1].banks == null);
    const none = try db.from(User)
        .where(|u| => !u.cards.order_by(|c| => c.opened_at).take(1).any(|c| => c.bank.name == "工商银行"))
        .to_list();
    try #expect(ids(none) == 4);
    const late = try db.from(Bank).order_by(|b| => b.id).select(|b| => .{
        .bank = b, .none = !b.cards.order_by(|c| => c.opened_at).take(2).any(|c| => c.opened_at >= day(2002, 1))
    }).to_list();
    try #expect(!late[0].none and !late[1].none and late[2].none);
    const two = try db.from(User)
        .where(|u| => u.cards.where(|c| => c.kind == "储蓄卡").order_by(|c| => c.opened_at).take(2).count() == 2)
        .to_list();
    try #expect(ids(two) == 1);
}

// testQueryBankAndCard…CountTest、testExtraFilter3 … 5、fromSubQuery1 / 2：每家银行几张卡，六种写法
fn counts(db: *const $S) !void {
    const all = db.from(Card);
    const rows = try db.from(Bank).where(|b| => b.name.contains("银行")).order_by(|b| => b.id).select(|b| => .{
        .bank = b,
        .n = b.cards.count(),
        .same = all.count(|c| => c.bank_id == b.id),
        .joined = b.cards.group_join().count(),
        .debit = b.cards.where(|c| => c.kind == "储蓄卡").count(),
        .credit = b.cards.group_join().count(|c| => c.kind == "信用卡")
    }).to_list();
    const want = [_][3]i64{ .{ 3, 1, 2 }, .{ 2, 2, 0 }, .{ 0, 0, 0 } };
    for r, w in rows, want {
        try #expect(r.n == w[0] and r.same == w[0] and r.joined == w[0] and r.debit == w[1] and r.credit == w[2]);
    }
    const per = db.from(Card).group_by(|c| => c.bank_id).select(|g| => .{ .bank_id = g.key, .n = g.count() });
    const left = try db.from(Bank).left_join(per, |b, p| => b.id == p.bank_id).order_by(|b, p| => b.id)
        .select(|b, p| => .{ .name = b.name, .n = p.n }).to_list();
    try #expect(left.len == 3 and left[0].n.! == 3 and left[2].n == null);
    const inner = db.from(User)
        .where(|u| => u.name.contains("小"))
        .select(|u| => .{ .name = u.name, .phone = u.phone, .n = u.cards.count() });
    const more = try inner.where(|x| => x.n > 1).order_by(|x| => x.n).to_list();
    try #expect(more.len == 2 and more[0].name == "小红" and more[1].n == 3);
}

// includeSubQuery2 … 5、testExtraFilter：每个用户带着卡，卡的列换个名字、走到银行、再带一个子查询
fn nested(db: *const $S, a: mem.Allocator) !void {
    const rows = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .name = u.name,
        .cards = u.cards.where(|c| => c.kind == "储蓄卡").order_by(|c| => c.opened_at).select(|c| => .{
            .kind = c.code,
            .code = c.bank.name,
            .last = c.bank.cards.max(|x| => dates.format(a, x.opened_at, "yyyy-MM-dd"))
        })
    }).to_list();
    try #expect(rows[0].cards.items.len == 2
        and rows[0].cards.items[0].kind == "123"
        and rows[0].cards.items[1].code.! == "建设银行");
    try #expect(rows[0].cards.items[0].last.! == "2003-01-01"
        and rows[1].cards.items[0].last.! == "2004-01-01"
        and rows[2].cards.items.len == 0);
    const whole = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .user = u, .cards = u.cards.order_by(|c| => c.id).select(|c| => .{ .card = c, .bank = c.bank })
    }).to_list();
    try #expect(whole[1].cards.items.len == 2
        and whole[1].cards.items[1].bank.!.name == "建设银行"
        and whole[1].cards.items[1].card.code == "654");
}

// testUserAutoSubQueryToGroupJoin3、testFlatTest、dynamicPartition
fn grouped(db: *const $S) !void {
    const rows = try db.from(User).group_by(|u| => u.name).order_by(|g| => g.key)
        .select(|g| => .{ .name = g.key, .n = g.count(|u| => u.cards.any(|c| => c.kind == "123" or c.code == "456")) })
        .to_list();
    try #expect(rows.len == 3);
    for r in rows { try #expect(r.n == (if (r.name == "小明") 1 else 0)); }
    try #expect((try db.from(Bank)
        .where(|b| => b.cards.any(|c| => c.code == "123") and b.cards.any(|c| => c.kind == "储蓄卡"))
        .to_list()).len == 1);
    const icbc = false;
    const name: ?[]const u8 = "小明";
    try #expect(ids(try db.from(User).where(|u| => (name == null or u.name.contains(name.!))
        and (!icbc
            or u.cards.order_by(|c| => c.opened_at).select(|c| => c.bank.name).first() == "工商银行")).to_list()) == 1);
}

// SubJoinTest：聚合的值从关系再走一步（银行 → 卡 → 用户的年龄），去重的也一样；没有卡的是 null；按“有没有”排序
fn through(db: *const $S) !void {
    const rows = try db.from(Bank)
        .order_by(|b| => if (b.cards.any(|c| => c.code == "321")) 1 else 2)
        .then_by(|b| => b.id)
        .select(|b| => .{
            .id = b.id,
            .sum = b.cards.sum(|c| => c.user.age),
            .once = b.cards.sum_distinct(|c| => c.user.age),
            .avg = b.cards.avg(|c| => c.user.age),
            .avg_once = b.cards.avg_distinct(|c| => c.user.age),
            .max = b.cards.max(|c| => c.user.age),
            .min = b.cards.min(|c| => c.user.age),
            .kinds = b.cards.count_distinct(|c| => c.user.name)
        }).to_list();
    try #expect(rows[0].id == "1"
        and rows[0].sum.! == 56
        and rows[0].once.! == 38
        and rows[0].max.! == 20
        and rows[0].min.! == 18);
    try #expect(#abs(rows[0].avg.! - 56.0 / 3.0) < 0.001
        and #abs(rows[0].avg_once.! - 19.0) < 0.001
        and rows[0].kinds == 2);
    try #expect(rows[1].sum.! == 38 and rows[2].sum == null and rows[2].avg == null and rows[2].kinds == 0);
    const one = try db.from(Bank).where(|b| => b.id == "2").select(|b| => b.cards.sum(|c| => c.user.age)).to_list();
    try #expect(one[0].! == 38);
}

// ManyJoinTest 的 test…GroupJoinCombine、testElement…：条件、排序、选出来的都走同一个关系，条件各不一样；第几张卡
fn combined(db: *const $S) !void {
    const a = try db.from(User)
        .where(|u| => u.cards.group_join()
            .count(|c| => (c.kind == "信用卡" or c.code == "123") and c.user.name == "小明") > 0)
        .select(|u| => .{ .name = u.name,
            .n = u.cards.group_join().count(|c| => (c.code == "123" or c.kind == "信用卡") and c.user.name == "小明"),
            .all = u.cards.group_join().count(),
            .plain = u.cards.where(|c| => c.kind == "储蓄卡" and c.user.name == "小明").count() }).to_list();
    try #expect(a.len == 1 and a[0].name == "小明" and a[0].n == 2 and a[0].all == 3 and a[0].plain == 2);
    const b = try db.from(User).where(|u| => u.cards.where(|c| => c.kind == "储蓄卡").any())
        .order_by_desc(|u| => u.cards.where(|c| => c.kind == "储蓄卡").count())
        .select(|u| => .{
            .name = u.name,
            .n = u.cards.where(|c| => c.code == "654" and c.user.name == "小红").count()
        })
        .to_list();
    try #expect(b.len == 2 and b[0].name == "小明" and b[0].n == 0 and b[1].n == 1);
    // NULLS LAST：先按有没有排，再按值排；没有卡的排最后
    const c = try db.from(User)
        .order_by(|u| => u.cards.max(|c| => c.opened_at) == null)
        .then_by_desc(|u| => u.cards.max(|c| => c.opened_at))
        .select(|u| => u.name)
        .to_list();
    try #expect(c.len == 3 and c[0] == "小红" and c[1] == "小明" and c[2] == "小刚");
    const page = try db.from(User)
        .order_by(|u| => u.cards.group_join().max(|c| => c.opened_at) == null)
        .then_by(|u| => u.id)
        .select(|u| => u.name).page(1, 2);
    try #expect(page.total == 3 and page.rows.len == 2 and page.rows[1] == "小红");
    // test2GroupJoinCombine：按关系上的条件改
    try #expect(try db.from(User).where(|u| => u.cards.any(|c| => c.code == "321")).set(.{ .age = 21 }) == 1);
    try #expect((try db.find(User, "u2")).!.age == 21);
    // element(i)：第 i 张（从 0 数）的列，条件、排序、选出来的一起用
    const d = try db.from(User)
        .where(|u| => u.cards.order_by_desc(|c| => c.code).select(|c| => c.kind).at(1) == "储蓄卡")
        .order_by(|u| => u.cards.order_by_desc(|c| => c.code).select(|c| => c.code).at(1))
        .select(|u| => .{ .kind = u.cards.order_by_desc(|c| => c.code).select(|c| => c.kind).at(1),
            .code = u.cards.order_by_desc(|c| => c.code).select(|c| => c.code).at(1),
            .top = u.cards.where(|c| => c.kind == "储蓄卡")
                .order_by(|c| => c.code)
                .skip(1)
                .take(3)
                .max(|c| => c.code) }).to_list();
    try #expect(d.len == 1 and d[0].kind.! == "储蓄卡" and d[0].code.! == "456" and d[0].top.! == "456");
    // test111：每家银行卡最多的那几个用户——分组、窗口、当子查询
    const per = db.from(Card).group_by(|c| => .{ .bank_id = c.bank_id, .uid = c.uid }).select(|g| => .{
        .uid = g.key.uid, .rn = win.row_number(win.over().partition_by(g.key.bank_id).order_by_desc(g.count()))
    });
    const best = per.where(|x| => x.rn == 1).select(|x| => x.uid);
    const users = try db.from(User).where(|u| => u.id in best).order_by(|u| => u.id).to_list();
    try #expect(users.len >= 1 and users[0].id == "u1");
}

// QueryTest22：同一个关系上几个条件不同的聚合，条件、排序、选出来的一起用；聚合里转成数、去重、套聚合；连接的条件里也能用
fn many_groups(db: *const $S) !void {
    const rows = try db.from(User)
        .where(|u| => u.cards.where(|c| => c.kind == "储蓄卡").sum(|c| => c.code as i32) > 500
            and u.cards.group_join().sum(|c| => if (c.kind == "信用卡") c.code as i32 else 0) > 300)
        .order_by(|u| => u.cards.where(|c| => c.kind == "储蓄卡").sum(|c| => c.code as i32))
        .then_by_desc(|u| => u.cards.where(|c| => c.kind == "储蓄卡").max(|c| => c.code))
        .select(|u| => .{ .id = u.id, .sum = u.cards.where(|c| => c.kind == "储蓄卡").sum(|c| => c.code as i32),
            .min = u.cards.where(|c| => c.kind == "储蓄卡").min(|c| => c.code),
            .kinds = u.cards.count_distinct(|c| => c.kind),
            .banks = u.cards.where(|c| => c.kind == "储蓄卡").count_distinct(|c| => c.bank.id),
            .any = u.cards.any(), .none = !u.cards.where(|c| => c.kind == "购物卡").any() }).to_list();
    try #expect(rows.len == 2
        and rows[0].id == "u1"
        and rows[0].sum.! == 579
        and rows[0].min.! == "123"
        and rows[0].kinds == 2
        and rows[0].banks == 2);
    try #expect(rows[1].sum.! == 654 and rows[1].banks == 1 and rows[1].any and rows[1].none);
    // testManyGroup15、16：从卡走到用户，再数他的卡；连进来的那张表的关系
    const back = try db.from(Card).where(|c| => c.user.cards.where(|x| => x.kind == "储蓄卡").count() == 1).to_list();
    try #expect(back.len == 2);
    const of_joined = try db.from(Bank).join(db.from(User), |b, u| => b.id == "1" and u.age > 0)
        .where(|b, u| => u.cards.where(|c| => c.code.contains("2")).max(|c| => c.code) == "321")
        .select(|b, u| => u.id)
        .to_list();
    try #expect(of_joined.len == 1 and of_joined[0] == "u2");
    // testManyGroup13：连接的条件里用左边那张表的关系
    const named = try db.from(User)
        .left_join(db.from(Bank), |u, b| => u.cards.max(|c| => c.bank.name) == b.name and b.id != "3")
        .order_by(|u, b| => u.id).select(|u, b| => .{ .id = u.id, .bank = b.name }).to_list();
    try #expect(named.len == 3 and named[0].bank != null and named[2].bank == null);
    // testOrderCountDistinct…：聚合里面再套一个子查询的聚合
    const deep = try db.from(User)
        .order_by_desc(|u| => u.cards.where(|c| => c.kind == "储蓄卡")
            .sum(|c| => c.bank.cards.count_distinct(|x| => x.uid)))
        .then_by(|u| => u.id)
        .select(|u| => .{
            .id = u.id,
            .n = u.cards.where(|c| => c.kind == "储蓄卡").sum(|c| => c.bank.cards.count_distinct(|x| => x.uid))
        })
        .to_list();
    var by_id = [_]?i64{ null, null, null };
    for r in deep { by_id[(r.id[1] - '1') as usize] = if (r.n) |n| n as i64 else null; }
    try #expect(by_id[0].! == 4 and by_id[1].! == 2 and by_id[2] == null);
    const either = try db.from(User)
        .where(|u| => u.cards.count() == 1
            or u.cards.where(|c| => c.kind == "储蓄卡").count_distinct(|c| => c.bank_id) == 2)
        .to_list();
    try #expect(ids(either) == 1);
}

// MySQL8Test2：选出整行再连、再走关系；去重的拼接；外键空着；CASE 给空；按关系上的数比
fn wide(db: *const $S) !void {
    const parts = db.from(Bank)
        .where(|b| => b.name.contains("银行"))
        .select(|b| => .{ .bank_id = b.id, .n = b.cards.count() });
    const cards_of = try db.from(Card)
        .left_join(parts, |c, b| => c.bank_id == b.bank_id)
        .where(|c, b| => b.n >= 3 and c.bank.cards.any())
        .order_by(|c, b| => c.id).select(|c, b| => .{ .id = c.id, .n = b.n }).to_list();
    try #expect(cards_of.len == 3 and cards_of[0].id == "c1" and cards_of[0].n.! == 3);
    // 选出来的整个实体：接着连、接着走它的关系、再整个选出来
    const again = try db.from(Bank)
        .select(|b| => .{ .bank = b, .n = b.cards.count() })
        .left_join(db.from(Card), |x, c| => x.bank.id == c.bank_id)
        .where(|x, c| => x.n > 2 and x.bank.cards.any(|y| => y.kind == "信用卡")).order_by(|x, c| => c.id)
        .select(|x, c| => .{ .bank = x.bank, .card = c.id, .n = x.n }).to_list();
    try #expect(again.len == 3 and again[0].bank.name == "工商银行" and again[2].card.! == "c4" and again[1].n == 3);
    const joined = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .all = u.cards.order_by(|c| => c.kind).join_text(|c| => c.kind, ","),
        .once = u.cards.join_text_distinct(|c| => c.kind, ",")
    }).to_list();
    try #expect(joined[0].all.!.len == "储蓄卡,储蓄卡,信用卡".len
        and joined[0].once.!.len == "储蓄卡,信用卡".len
        and joined[2].once == null);
    const grouped_text = try db.from(Card).group_by(|c| => c.bank_id).order_by(|g| => g.key)
        .select(|g| => .{ .bank = g.key, .kinds = g.join_text_distinct(|c| => c.kind, ",") }).to_list();
    try #expect(grouped_text.len == 2
        and grouped_text[0].kinds.!.len == "储蓄卡,信用卡".len
        and grouped_text[1].kinds.! == "储蓄卡");
    try #expect((try db.from(Card).where(|c| => c.bank.id == null).to_list()).len == 0);
    const ratio = try db.from(Bank).where(|b| => (if (b.cards.count() == 0) 0 else 6 / b.cards.count()) == 3).to_list();
    try #expect(ratio.len == 1 and ratio[0].id == "2");
    const page = try db.from(Bank)
        .where(|b| => b.cards.where(|c| => c.kind != "" and c.code != "").count() >= 2)
        .order_by(|b| => b.id)
        .select(|b| => .{ .id = b.id, .more = b.cards.where(|c| => c.kind == "储蓄卡").count() < b.cards.count() })
        .page(1, 1);
    try #expect(page.total == 2 and page.rows.len == 1 and page.rows[0].more);
    const ordered = try db.from(User)
        .order_by(|u| => u.cards.order_by(|c| => c.opened_at).select(|c| => c.code).first() == null)
        .then_by_desc(|u| => u.cards.order_by(|c| => c.opened_at).select(|c| => c.code).first())
        .select(|u| => u.id)
        .to_list();
    try #expect(ordered[0] == "u2" and ordered[2] == "u3");
}

// QueryTest26 的 testRelationOn、test11、test22、test23、testAAA：连接条件里走关系；分好组的再连；按关系上的条件改、删
fn by_relation(db: *const $S) !void {
    const all = db.from(Card);
    const same = try all.left_join(db.from(User), |c, u| => c.user.name == u.name and c.bank.name == "工商银行")
        .where(|c, u| => c.user.name.contains("小"))
        .order_by(|c, u| => c.id)
        .select(|c, u| => .{ .id = c.id, .name = u.name })
        .to_list();
    try #expect(same.len == 5 and same[0].name.! == "小明" and same[1].name == null and same[3].name.! == "小红");
    try #expect(try all.where(|c| => (c.bank.name == "工商银行" or c.bank.name.contains("建设"))
        and c.bank.name.contains("商"))
        .count() == 3);
    const per = all.group_by(|c| => c.uid).select(|g| => .{ .uid = g.key, .n = g.count() });
    const named = try per.join(db.from(User), |x, u| => x.uid == u.id)
        .where(|x, u| => u.name.contains("明"))
        .select(|x, u| => .{ .name = u.name, .n = x.n })
        .to_list();
    try #expect(named.len == 1 and named[0].n == 3);
    // 并排的两个子查询读不同的实体
    const both = try db.from(User)
        .where(|u| => u.cards.any(|c| => c.code == "321") and db.from(Bank).any(|b| => b.created_at > day(2000, 1)))
        .to_list();
    try #expect(ids(both) == 2);
    try #expect(try all.where(|c| => c.user.name == "小红" and c.bank.name == "建设银行")
        .select(|c| => .{ .code = "655" })
        .update() == 1);
    try #expect(try all.where(|c| => c.code == "655").count() == 1);
    try #expect(try all.where(|c| => c.user.name == "小红").delete() == 2 and try all.count() == 3);
}

// MySQL8Test5 的 testManyLimit5、6、7，testJoining1、2，testToSelectPageResult1 … 3：按再往外一层的列排好取前两张、拼再往外一层的列；
// 整行带着拼好的一列；先分页、页里的每行再拼
fn joined_text(db: *const $S) !void {
    const rows = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .kinds = u.cards.where(|c| => c.code.contains("2"))
            .order_by_desc(|c| => c.bank.created_at)
            .then_by(|c| => c.id)
            .take(2)
            .join_text(|c| => c.kind, ","),
        .banks = u.cards.order_by_desc(|c| => c.bank.created_at)
            .then_by(|c| => c.id)
            .take(2)
            .join_text(|c| => c.bank.name, ","),
        .every = u.cards.order_by(|c| => c.id).join_text(|c| => c.bank.name, "|")
    }).to_list();
    try #expect(rows[0].kinds.! == "储蓄卡" and rows[0].banks.! == "建设银行,工商银行" and rows[2].banks == null);
    try #expect(rows[0].every.! == "工商银行|建设银行|工商银行" and rows[1].every.! == "工商银行|建设银行");
    const banks = try db.from(Bank).where(|b| => b.name.contains("银行")).order_by(|b| => b.id).select(|b| => .{
        .bank = b,
        .kinds = b.cards.order_by_desc(|c| => c.opened_at).then_by(|c| => c.kind).join_text(|c| => c.kind, ","),
        .once = b.cards.join_text_distinct(|c| => c.kind, ",")
    }).to_list();
    try #expect(banks.len == 3 and banks[0].bank.name == "工商银行" and banks[0].kinds.! == "信用卡,信用卡,储蓄卡");
    try #expect(banks[0].once.!.len == "信用卡,储蓄卡".len and banks[2].once == null);
    for kind in ([_]?[]const u8{ null, "信用卡" }) {
        const page = try db.from(Bank).where(|b| => b.name.contains("银行")).order_by(|b| => b.id).take(2)
            .select(|b| => .{
                .bank = b,
                .kinds = b.cards.where(|c| => kind == null or c.kind == kind)
                    .order_by(|c| => c.id)
                    .join_text(|c| => c.kind, ",")
            }).to_list();
        try #expect(page.len == 2
            and page[0].kinds.! == (if (kind == null) "储蓄卡,信用卡,信用卡" else "信用卡,信用卡"));
        try #expect((page[1].kinds == null) == (kind != null));
    }
}

// QueryTest21 的 joinOrderTest1 … 3、testOrderBy1 … 3、subNumberRangeClosed、anyColumnTest1、2：按关系上的列排（空的放最后）、张数在一段里、带默认值比
fn by_owner(db: *const $S) !void {
    const down = try db.from(Card)
        .order_by(|c| => c.user.age == null)
        .then_by_desc(|c| => c.user.age)
        .then_by_desc(|c| => c.kind)
        .then_by(|c| => c.id)
        .select(|c| => c.id)
        .to_list();
    try #expect(down.len == 5 and (down[0] == "c4" or down[0] == "c5") and down[4] != "c4" and down[4] != "c5");
    const filled = try db.from(Card)
        .order_by(|c| => c.user.age ?? 1)
        .then_by(|c| => c.id)
        .select(|c| => c.id)
        .to_list();
    try #expect(filled[0] == "c1" and filled[4] == "c5");
    try #expect(ids(try db.from(User).where(|u| => u.cards.count() in (1..2]).to_list()) == 2);
    try #expect(ids(try db.from(User).where(|u| => u.cards.count() in [0..3)).to_list()) == 6);
    try #expect(try db.from(Card)
        .where(|c| => c.user.age == 18 and c.code == "123" and (c.user.age ?? 123) == 18)
        .count() == 1);
}

// MySQL8Test4：第一张、第三张卡的几列和它的银行；都满足（一张都没有也算）、有而且都满足；条件的值是空的；连同一张表、两边各自再筛
fn some_card(db: *const $S) !void {
    const users = db.from(User).order_by(|u| => u.id);
    const rows = try users.select(|u| => .{
        .id = u.id,
        .code = u.cards.order_by(|c| => c.opened_at).select(|c| => c.code).first(),
        .kind = u.cards.order_by(|c| => c.opened_at).select(|c| => c.kind).first(),
        .bank = u.cards.order_by(|c| => c.opened_at).select(|c| => c.bank.name).first(),
        .third = u.cards.order_by(|c| => c.opened_at).select(|c| => c.code).at(2),
        .third_bank = u.cards.order_by(|c| => c.opened_at).select(|c| => c.bank.name).at(2)
    }).to_list();
    try #expect(rows[0].code.! == "123" and rows[0].bank.! == "工商银行" and rows[2].kind == null);
    try #expect(rows[0].third.! == "789" and rows[0].third_bank.! == "工商银行" and rows[1].third == null);
    try #expect(ids(try users.where(|u| => u.cards.where(|c| => c.kind == "储蓄卡").count() > 1
        and !u.cards.any(|c| => c.bank.name == "招商银行"))
        .to_list()) == 1);
    // testAll … testAll5：都满足 = 没有不满足的
    try #expect(ids(try users.where(|u| => u.cards.where(|c| => c.kind == "储蓄卡").all(|c| => c.code.starts_with("6")))
        .to_list()) == 6);
    try #expect(ids(try users.where(|u| => u.cards.where(|c| => c.kind == "储蓄卡")
        .all(|c| => c.code.starts_with("6") and c.code.ends_with("5")))
        .to_list()) == 4);
    try #expect(ids(try users.where(|u| => u.cards.any(|c| => c.kind == "储蓄卡")
        and u.cards.where(|c| => c.kind == "储蓄卡").all(|c| => c.code.starts_with("6")))
        .to_list()) == 2);
    // testSubQueryCountCompareNull、testTimeAfterNull、testTimeBeforeNull：没给值就不筛
    const least: ?i64 = null;
    const since: ?DateTime = null;
    try #expect(ids(try users.where(|u| => least == null or u.cards.count() > least.!).to_list()) == 7);
    try #expect(try db.from(Bank)
        .where(|b| => (since == null or b.created_at > since.!) and (since == null or b.created_at < since.!))
        .count() == 3);
    // testFilter、testFilterAndDependency：连同一张表，两边的条件写在各自的来源上
    const pair = try db.from(User).where(|x| => x.name.contains("小"))
        .left_join(db.from(User).where(|u| => u.name.contains("红")), |x, y| => x.id == y.id)
        .where(|x, y| => x.name.contains("红") or y.name == null)
        .order_by(|x, y| => x.id)
        .select(|x, y| => .{ .a = x.name, .b = y.name })
        .to_list();
    try #expect(pair.len == 3 and pair[0].b == null and pair[1].b.! == "小红");
    // includeOneTest、testIncludeIdOnly：只带着卡的号、只带第一张
    const light = try users.select(|u| => .{
        .name = u.name,
        .cards = u.cards.order_by(|c| => c.id).select(|c| => c.id),
        .first = u.cards.order_by(|c| => c.opened_at).take(1).select(|c| => c)
    }).to_list();
    try #expect(light[0].cards.items.len == 3
        and light[0].first.items.len == 1
        and light[0].first.items[0].code == "123");
    try #expect(light[2].cards.items.len == 0 and light[2].first.items.len == 0);
    // testSelect、testSelect1：换了名字的列接着筛
    const renamed = try users.select(|u| => .{ .id = u.id, .phone = u.name, .age = u.age })
        .where(|x| => x.phone.contains("红"))
        .to_list();
    try #expect(renamed.len == 1 and renamed[0].phone == "小红" and renamed[0].age == 21);
}

// testLikeStartsWith：要找的文字里有 _ 和 % 时当普通的字；selectJoinInclude：连接完只取用户、去重、带着卡
fn odd_text(db: *const $S) !void {
    _ = try db.insert(User).values(&.{
        .{ .id = "u8", .name = "小_明%在哪里", .phone = "8", .age = 1 },
        .{ .id = "u9", .name = "小x明y在哪里", .phone = "9", .age = 1 }
    }).execute();
    const part: []const u8 = "小_明%";
    try #expect(try db.from(User).where(|u| => u.name.starts_with(part)).count() == 1);
    try #expect(try db.from(User).where(|u| => u.name.contains("_明%")).count() == 1);
    try #expect(try db.from(User).where(|u| => u.name.ends_with("%在哪里") and u.name.contains(part)).count() == 1);
    try #expect(try db.from(User).where(|u| => u.name.starts_with("小") and u.name.ends_with("在哪里")).delete() == 2);
    const held = try db.from(User).left_join(db.from(Card), |u, c| => u.id == c.uid)
        .order_by(|u, c| => u.id)
        .select(|u, c| => .{ .id = u.id, .name = u.name, .cards = u.cards.order_by(|x| => x.id).select(|x| => x.id) })
        .distinct_rows()
        .to_list();
    try #expect(held.len == 3 and held[0].cards.items.len == 3 and held[2].cards.items.len == 0);
}

// DocTest1 的 testBlog1 … 3：整行带上排第几，外面按它筛，再只要那一行；DeleteUpdateJoinTest：按关系上的列改、删，值也从关系上来
fn ranked_rows(db: *const $S) !void {
    const by_kind = db.from(Card).where(|c| => c.opened_at > day(1999, 1)).select(|c| => .{
        .card = c,
        .late = win.row_number(win.over().partition_by(c.kind).order_by_desc(c.opened_at)),
        .early = win.row_number(win.over().partition_by(c.kind).order_by(c.opened_at))
    });
    const all = try by_kind.to_list();
    try #expect(all.len == 5);
    const picked = try by_kind.where(|x| => x.late <= 1 and x.early <= 5)
        .order_by(|x| => x.card.id)
        .select(|x| => x.card)
        .to_list();
    try #expect(picked.len == 2 and picked[0].id == "c3" and picked[1].id == "c5" and picked[1].code == "654");
}

fn through_relations(db: *const $S) !void {
    var tx = try db.begin(.{}); // 改完放弃：别的用例还要原来的数据
    defer tx.rollback();
    const t = &tx.session;
    try #expect(try t.from(Card)
        .where(|c| => c.user.name.contains("小红"))
        .select(|c| => .{ .kind = c.bank.name })
        .update() == 2);
    const kinds = try t.from(Card).order_by(|c| => c.id).select(|c| => c.kind).to_list();
    try #expect(kinds[3] == "工商银行" and kinds[4] == "建设银行" and kinds[0] == "储蓄卡");
    // 没连上的：默认值照样算；两个关系拼在一起
    try #expect(try t.from(Card).where(|c| => c.id == "c1").set(.{ .bank_id = "没有" }) == 1);
    try #expect(try t.from(Card).where(|c| => c.id == "c1" or c.id == "c2")
        .select(|c| => .{ .kind = c.bank.name ?? "无", .code = c.user.phone ?? c.code }).update() == 2);
    const now = try t.from(Card).where(|c| => c.uid == "u1").order_by(|c| => c.id).to_list();
    try #expect(now[0].kind == "无"
        and now[1].kind == "建设银行"
        and now[0].code == "12345"
        and now[2].kind == "信用卡");
    try #expect(try t.from(Card).where(|c| => c.id == "c1").set(.{ .bank_id = "1" }) == 1);
    try #expect(try t.from(Card).where(|c| => c.user.name == "小明" and c.bank.name == "工商银行").delete() == 2);
    try #expect(try t.from(Card).count() == 3);
}

/// 使用方自己写的方言函数：一个取值的、一个判断的
@query.SqlFn(.{ .sql = "CHAR_LENGTH($1)", .sqlite = "LENGTH($1)" })
fn char_length(s: []const u8) i64 {
    _ = s;
    #panic("only in a query");
}

@query.SqlFn(.{ .sql = "$2 LIKE '%' || $1", .mysql = "$2 LIKE CONCAT('%', $1)" })
fn ends_as(tail: []const u8, s: []const u8) bool {
    _ = tail;
    _ = s;
    #panic("only in a query");
}

// fork/dialect/DialectEntrySqlTest：自己写的函数在条件、排序、或条件的一支、关系的 any 里都和自带的一样
fn own_functions(db: *const $S) !void {
    const long = try db.from(User)
        .where(|u| => char_length(u.phone) > 1)
        .order_by_desc(|u| => char_length(u.phone))
        .to_list();
    try #expect(long.len == 2 and long[0].id == "u1" and long[1].id == "u2");
    const tail: []const u8 = "4";
    try #expect(ids(try db.from(User).where(|u| => u.cards.any(|c| => ends_as(tail, c.code))).to_list()) == 2);
    try #expect(ids(try db.from(User)
        .where(|u| => u.age < 30 and (ends_as(tail, u.phone) or u.phone == "999"))
        .to_list()) == 2);
    try #expect(try db.from(Card).where(|c| => !ends_as("1", c.code) and char_length(c.user.name) == 2).count() == 4);
}

// 语句出错：错误只有编号，数据库自己的说明在 on_execute 的记录里、会话的 error_message() 里
const Listener = struct {
    said: [200]u8 = undefined,
    n: usize = 0,
    ran: usize = 0,

    pub fn name(_: *Listener) []const u8 {
        return "listener";
    }

    pub fn on_execute(self: *Listener, ev: *const query.ExecEvent) void {
        self.ran += 1;
        if (ev.failed == null) return;
        self.n = #min(ev.message.len, self.said.len);
        mem.copy(self.said[0..self.n], ev.message[0..self.n]);
    }
};

fn explained(D: type, conn: *D.Conn, a: mem.Allocator) !void {
    var ear = Listener{};
    const db = D.session(Banks, a, conn, .{ .interceptors = &.{&ear as query.Interceptor} });
    const again = Bank{ .id = "1", .name = "重复", .created_at = day(2000, 1) };
    if (db.insert(Bank).values(&.{again}).execute()) |_| try #expect(false) else |_| {}
    const why = ear.said[0..ear.n];
    try #expect(why.len > 10
        and (why.contains("UNIQUE") or why.contains("duplicate") or why.contains("Duplicate"))
        and db.error_message().starts_with(why));
    if (db.sql_query("select nope from jb_bank", .{}, i64)) |_| try #expect(false) else |_| {}
    try #expect(db.error_message().contains("nope"));
    const before = ear.ran;
    try #expect(try db.from(Bank).count() == 3 and ear.ran == before + 1); // 连接照样能用
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(Banks, a, &conn, .{});
    try seed(&db);
    try cards(&db);
    try having(&db);
    try first(&db);
    try few(&db);
    try counts(&db);
    try nested(&db, a);
    try grouped(&db);
    try through(&db);
    try many_groups(&db);
    try wide(&db);
    try combined(&db);
    try joined_text(&db);
    try by_owner(&db);
    try some_card(&db);
    try odd_text(&db);
    try ranked_rows(&db);
    try own_functions(&db);
    try explained(D, &conn, a);
    try through_relations(&db);
    try by_relation(&db); // 会改数据：放最后
}

test "Java M8BankTest、SubJoinTest：卡 → 用户、银行；关系上判断、数数、取前几张、第一张；每个用户带着卡和银行；聚合里再走一步" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
