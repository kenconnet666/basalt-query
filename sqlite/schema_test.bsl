// 不用注解：实体是构建链（query.table(…).fields(.{ … })），关系图是 query.Schema（用户 2026-12-21 定）；
// 会话从关系图开，导航、嵌套投影、多对多、one_of_many、写一对多的子行都按图找关系
import std.core.testing;
import std.core.mem;
import std.core.time;
import sqlite;
import query;
import query.text;
import query.{col};

pub const Company = query.table("sc_companies").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
});

pub const User = query.table("sc_users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text().length(40),
    .company_id = col.bigint().nullable(),
});

pub const Post = query.table("sc_posts").fields(.{
    .id = col.bigint().pk().auto(),
    .user_id = col.bigint(),
    .title = col.text(),
    .published = col.boolean(),
});

pub const Role = query.table("sc_roles").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
});

pub const UserRole = query.table("sc_user_roles").fields(.{
    .user_id = col.bigint().pk(),
    .role_id = col.bigint().pk(),
});

pub const App = query.Schema(.{
    Company, User, Post, Role, UserRole, PDept, KStaff, KBadge, MNum, TnCustomer, TnOrder, TrEv, DdTicket
},
    .{
        .Company = .{
            .users = query.many(User, .{ .to = .company_id }),
            .posts = query.path(Post, query.via(.users, .posts)), // 直达：公司的人写的帖子
            .shown = query.path(Post, query.via(.users, .shown)), // 路上那一段带着条件（只算发布了的）：走直达也算
        },
        .User = .{
            .company = query.one(Company, .{ .from = .company_id }),
            .posts = query.many(Post, .{ .to = .user_id }),
            .latest = query.one_of_many(Post, .{ .to = .user_id, .order_by = .id, .descending = true }),
            .roles = query.many_to_many(Role, .{
                .through = UserRole,
                .through_from = .user_id,
                .through_to = .role_id
            }),
            .peers = query.path(User, query.via(.roles, .users)), // 有共同角色的人（含自己）：两段多对多
            .shown = query.many(Post, .{ .to = .user_id, .where = published_post }), // 关系上固定的条件：只算发布了的
            .globex = query.one(Company, .{ .from = .company_id, .where = is_globex }), // 多对一的条件进 JOIN 的 ON
            .latest_shown = query.one_of_many(Post, .{
                .to = .user_id,
                .order_by = .id,
                .descending = true,
                .where = published_post
            }), // 条件在取之前过滤
            .any_post = query.one_of_many(Post, .{ .to = .user_id, .order_by = .user_id }), // 排序一样：按主键升序定下一条
            .must_company = query.one(Company, .{ .from = .company_id, .required = true }), // 一定有：INNER JOIN、点出来的不可空
        },
        .Role = .{ .users = query.many_to_many(User, .{
            .through = UserRole,
            .through_from = .role_id,
            .through_to = .user_id
        }) },
        .KStaff = .{ .badges = query.many(KBadge, .{ .from = .code, .to = .staff_code }) },
        .PDept = .{
            .subs = query.many_on(PDept, under), // 任意条件：路径以我的路径开头的（不含自己）
            .parent = query.one_on(PDept, parent_of), // 上一级：我的路径以它的开头、长度少一段
        },
        .Post = .{
            .author = query.one(User, .{ .from = .user_id }),
            .company = query.path(Company, query.via(.author, .company)), // 段段多对一：像多对一一样点列
            .globex = query.path(Company, query.via(.author, .globex)), // 第二段带着条件：不满足时是空的
        },
    });

fn seed(db: *const A.SessionOf(App)) !void {
    try db.create_table(Company);
    try db.create_table(User);
    try db.create_table(Post);
    try db.create_table(Role);
    try db.create_table(UserRole);
    _ = try db.insert(Company).values(&.{.{ .id = 0, .name = "acme" }}).execute();
    _ = try db.insert(User).values(&.{
        .{ .id = 0, .name = "ada", .company_id = 1 },
        .{ .id = 0, .name = "bob", .company_id = null },
    }).execute();
    _ = try db.insert(Post).values(&.{
        .{ .id = 0, .user_id = 1, .title = "a1", .published = true },
        .{ .id = 0, .user_id = 1, .title = "a2", .published = false },
        .{ .id = 0, .user_id = 2, .title = "b1", .published = true },
    }).execute();
    _ = try db.insert(Role).values(&.{ .{ .id = 0, .name = "admin" }, .{ .id = 0, .name = "dev" } }).execute();
    _ = try db.insert(UserRole)
        .values(&.{ .{ .user_id = 1, .role_id = 1 }, .{ .user_id = 1, .role_id = 2 }, .{ .user_id = 2, .role_id = 2 } })
        .execute();
}

test "构建链的实体 + Schema 的关系：导航、嵌套投影、any / count、多对多、one_of_many" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    // 多对一：LEFT JOIN（外键可空，没有公司的是 null）
    const where = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .company = u.company.name })
        .to_list();
    try #expect(where.len == 2 and where[0].company.! == "acme" and where[1].company == null);

    // 一对多：嵌套投影、count、any
    const with_posts = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .name = u.name,
            .n = u.posts.count(),
            .titles = u.posts.where(|p| => p.published).select(|p| => p.title)
        })
        .to_list();
    try #expect(with_posts[0].n == 2 and with_posts[0].titles.items.len == 1 and with_posts[0].titles.items[0] == "a1");
    const writers = try db.from(User).where(|u| => u.posts.any(|p| => p.title == "b1")).select(|u| => u.name).to_list();
    try #expect(writers.len == 1 and writers[0] == "bob");

    // 反过来的多对一、两段导航
    const authors = try db.from(Post).where(|p| => p.author.company.name == "acme").select(|p| => p.title).to_list();
    try #expect(authors.len == 2);

    // one_of_many：最新的一篇
    const latest = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .last = u.latest.title })
        .to_list();
    try #expect(latest[0].last.! == "a2" and latest[1].last.! == "b1");

    // 多对多
    const devs = try db.from(User).where(|u| => u.roles.any(|r| => r.name == "admin")).select(|u| => u.name).to_list();
    try #expect(devs.len == 1 and devs[0] == "ada");
}

test "主键：find 收单列 / 复合主键，where_key / where_keys（IN、复合主键是 OR、空的不匹配）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    try #expect((try db.find(User, 2)).!.name == "bob");
    try #expect(try db.find(User, 9) == null);
    try #expect(try db.find(UserRole, .{ .user_id = 1, .role_id = 2 }) != null);
    try #expect(try db.find(UserRole, .{ .user_id = 2, .role_id = 1 }) == null);
    if (db.find_or_error(UserRole, .{ .user_id = 9, .role_id = 9 })) |_| try #expect(false)
    else |e| try #expect(e == error.no_rows);

    const one = try db.from(User).where_key(1).select(|u| => u.name).to_list();
    try #expect(one.len == 1 and one[0] == "ada");
    const both = try db.from(User).where_keys(&.{ 1, 2 }).order_by(|u| => u.id).select(|u| => u.name).to_list();
    try #expect(both.len == 2 and both[1] == "bob");
    try #expect((try db.from(User).where_keys(&.{ 1, 2 }).to_sql()).sql.contains(" IN ("));
    try #expect(try db.from(User).where_keys(&.{}).count() == 0);
    // 复合主键：各组的 AND 再 OR；和别的条件一起
    try #expect(try db.from(UserRole)
        .where_keys(&.{ .{ .user_id = 1, .role_id = 1 }, .{ .user_id = 2, .role_id = 2 } })
        .count() == 2);
    try #expect(try db.from(UserRole)
        .where(|r| => r.role_id == 2)
        .where_key(.{ .user_id = 1, .role_id = 1 })
        .count() == 0);
}

// 按输入对象筛选（对照 easy-query 的 filterBy）：没填的（null、空的列表）跳过，照写条件——只看参数的那一截在运行时折掉
const PostForm = struct {
    title: ?[]const u8 = null,
    author: ?[]const u8 = null,
    keyword: ?[]const u8 = null,
    ids: []const i64 = &.{}
};

fn search(db: *const A.SessionOf(App), f: PostForm) ![][]const u8 {
    return db.from(Post)
        .where(|p| => (f.title == null or p.title.starts_with(f.title.!))
            and (f.author == null or p.author.name == f.author.!) and
            (f.keyword == null or p.title.contains(f.keyword.!) or p.author.name.contains(f.keyword.!))
            and (f.ids.len == 0 or p.id in f.ids))
    .order_by(|p| => p.id).select(|p| => p.title).to_list();
}

test "按输入对象筛选：没填的跳过、经过导航、几列任一满足、空的列表不限" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    try #expect((try search(&db, .{})).len == 3);
    try #expect((try search(&db, .{ .title = "a" })).len == 2);
    const by_bob = try search(&db, .{ .author = "bob" });
    try #expect(by_bob.len == 1 and by_bob[0] == "b1");
    try #expect((try search(&db, .{ .keyword = "ad" })).len == 2); // 作者名 ada
    try #expect((try search(&db, .{ .ids = &.{ 1, 3 } })).len == 2);
    try #expect((try search(&db, .{ .title = "a", .ids = &.{3} })).len == 0);
}

// 两组关系图合成一组（对照 mergeSchemas）：各自的关系、跨组的关系（Content 里的 Post.author 指向 Accounts 的 User）都能用
const Accounts = query.Schema(.{ Company, User }, .{
    .Company = .{ .users = query.many(User, .{ .to = .company_id }) },
    .User = .{ .company = query.one(Company, .{ .from = .company_id }) },
});
const Content = query.Schema(.{ Post, Role, UserRole }, .{
    .Post = .{ .author = query.one(User, .{ .from = .user_id }) },
});
const Merged = query.Merge(Accounts, Content);

test "两组关系图合成一组：各自的、跨组的导航" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const whole = session(App, a, &conn);
    try seed(&whole);
    const db = session(Merged, a, &conn);
    const acme = try db.from(Post).where(|p| => p.author.company.name == "acme").select(|p| => p.title).to_list();
    try #expect(acme.len == 2);
    try #expect(try db.from(Company).where(|c| => c.users.any(|u| => u.name == "ada")).count() == 1);
}

// 事务里挂上另一组写一行、读一读，不提交（defer 回滚）
fn draft_in_tx(base: *const A.SessionOf(Accounts), before: i64) !void {
    var tx = try base.begin(.{});
    defer tx.rollback();
    const all = tx.session.with_schema(Merged);
    _ = try all.insert(Post).values(&.{.{ .id = 0, .user_id = 1, .title = "draft", .published = false }}).execute();
    try #expect(try all.from(Post).count() == before + 1);
    try #expect(try all.from(Post).where(|p| => p.author.name == "ada").count() == 3);
}

test "换一张关系图（对照 mount）：同一个事务" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const base = session(Accounts, a, &conn);
    const whole = base.with_schema(App);
    try seed(&whole);
    const before = try base.from(Post).count();
    try draft_in_tx(&base, before);
    try #expect(try base.from(Post).count() == before); // 挂上去的那一组写的也一起回滚了
}

test "直达关系（path）：一对多的 count / 嵌套投影、多对一的点列、经几条路到同一个人只算一次" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    const per_company = try db.from(Company)
        .select(|c| => .{
            .name = c.name,
            .n = c.posts.count(),
            .titles = c.posts.order_by(|p| => p.title).select(|p| => p.title)
        })
        .to_list();
    try #expect(per_company.len == 1
        and per_company[0].n == 2
        and per_company[0].titles.items.len == 2
        and per_company[0].titles.items[0] == "a1");
    try #expect(try db.from(Company).where(|c| => c.posts.any(|p| => p.title == "b1")).count() == 0);
    const acme_posts = try db.from(Post)
        .where(|p| => p.company.name == "acme")
        .order_by(|p| => p.id)
        .select(|p| => p.title)
        .to_list();
    try #expect(acme_posts.len == 2 and acme_posts[1] == "a2");
    const peers = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .n = u.peers.count() })
        .to_list();
    try #expect(peers[0].n == 2 and peers[1].n == 2); // ada：admin、dev 两条路都到 ada 自己，只算一次
    // 每个父行取前几条：经几条路到同一个人的先并成一个再数
    const first = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .who = u.peers.order_by_desc(|x| => x.name).take(1).select(|x| => x.name) })
        .to_list();
    const both = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .who = u.peers.order_by(|x| => x.name).take(2).select(|x| => x.name) })
        .to_list();
    const all = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .who = u.peers.order_by(|x| => x.name).select(|x| => x.name) })
        .to_list();
    for u, i in all, [0..) {
        try #expect(first[i].who.items.len == 1 and first[i].who.items[0] == u.who.items[u.who.items.len - 1]);
        try #expect(both[i].who.items.len == u.who.items.len.min(2));
        for w, k in both[i].who.items, [0..) { try #expect(w == u.who.items[k]); }
    }
    try #expect(all[0].who.items.len == 2); // 不带 take 的：两个人，不是三行
    const top = try db.from(Company)
        .select(|c| => .{
            .name = c.name,
            .titles = c.posts.order_by_desc(|p| => p.title).take(1).select(|p| => p.title)
        })
        .to_list();
    try #expect(top.len == 1 and top[0].titles.items.len == 1 and top[0].titles.items[0] == "a2");
}

pub const Note = query.table("sc_notes").fields(.{
    .id = col.bigint().pk().auto(),
    .body = col.text(),
    .deleted = col.boolean().soft_delete(),
});

test "护栏：max_rows（没写 take 的读超了报错）、hard_delete = .forbid（没有逻辑删除的要显式 hard）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const open = session(App, a, &conn);
    try seed(&open);
    try open.create_table(Note);
    _ = try open.insert(Note)
        .values(&.{ .{ .id = 0, .body = "x", .deleted = false }, .{ .id = 0, .body = "y", .deleted = false } })
        .execute();

    const db = session(App, a, &conn, .{ .max_rows = 2, .hard_delete = .forbid });
    if (db.from(Post).to_list()) |_| try #expect(false) else |e| try #expect(e == error.too_many_rows);
    try #expect((try db.from(User).to_list()).len == 2);
    try #expect((try db.from(Post).take(3).to_list()).len == 3);
    try #expect((try db.from(Post).page(1, 10)).rows.len == 3);

    if (db.from(Post).where(|p| => p.id == 1).delete()) |_| try #expect(false)
    else |e| try #expect(e == error.hard_delete_forbidden);
    try #expect(try db.from(Post).where(|p| => p.id == 1).hard_delete() == 1);
    const role = (try db.find(Role, 1)).!;
    if (db.delete(Role).entity(role).execute()) |_| try #expect(false)
    else |e| try #expect(e == error.hard_delete_forbidden);
    try #expect(try db.delete(Role).entity(role).hard().execute() == 1);
    try #expect(try db.from(Note).where(|n| => n.id == 1).delete() == 1); // 有逻辑删除的照常（是标记删除）
}

pub const VDoc = query.table("sc_vdocs").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .rev = col.of(i64).version(),
});

test "只改变了的列（对照 changes(before, after)）：没变不发语句、主键不能变、带版本时按 before 的版本定位" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    const before = (try db.find(User, 1)).!;
    var same = before;
    same.name = mem.dupe(a, u8, before.name); // 内容一样的另一份文本：算没变
    try #expect(try (try db.update(User).changes(before, same)).execute() == 0);
    var renamed = before;
    renamed.name = "ada2";
    try #expect(try (try db.update(User).changes(before, renamed)).execute() == 1);
    const got = (try db.find(User, 1)).!;
    try #expect(got.name == "ada2" and got.company_id.! == 1);
    var moved = before;
    moved.id = 2;
    if (db.update(User).changes(before, moved)) |_| try #expect(false)
    else |e| try #expect(e == error.primary_key_changed);

    try db.create_table(VDoc);
    _ = try db.insert(VDoc).values(&.{.{ .id = 0, .title = "a", .rev = 0 }}).execute();
    const v0 = (try db.find(VDoc, 1)).!;
    var v1 = v0;
    v1.title = "b";
    try #expect(try (try db.update(VDoc).changes(v0, v1)).execute() == 1);
    try #expect((try db.find(VDoc, 1)).!.rev == 1);
    var stale = v0;
    stale.title = "c";
    if ((try db.update(VDoc).changes(v0, stale)).expect_rows(1).execute()) |_| try #expect(false)
    else |e| try #expect(e == error.unexpected_rows); // 拿着旧版本改不到
}

test "按条件改带版本（对照 withVersion）：条件带版本、写下一个；版本对不上报 optimistic_lock_failed" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(VDoc);
    _ = try db.insert(VDoc).values(&.{.{ .id = 0, .title = "a", .rev = 0 }}).execute();
    try #expect(try db.from(VDoc).where(|x| => x.id == 1).with_version(0).set(.{ .title = "b" }) == 1);
    const got = (try db.find(VDoc, 1)).!;
    try #expect(got.title == "b" and got.rev == 1);
    if (db.from(VDoc).where(|x| => x.id == 1).with_version(0).set(.{ .title = "c" })) |_| try #expect(false)
    else |e| try #expect(e == error.optimistic_lock_failed);
    try #expect(try db.from(VDoc)
        .where(|x| => x.id == 1)
        .select(|x| => .{ .title = "z" })
        .with_version(1)
        .update() == 1);
    try #expect((try db.find(VDoc, 1)).!.rev == 2);
}

const TItem = struct { name: []const u8, qty: i64 };
const TProfile = struct { age: i64, tags: []const []const u8 };
const TExtra = struct { code: []const u8, success: bool, profile: TProfile, items: []const TItem };

pub const Topic = query.table("sc_topics").fields(.{
    .id = col.bigint().pk().auto(),
    .extra = col.json(TExtra),
});

test "JSON 列（对照 json functions）：按路径取字段、下标取数组的元素、数组长度、条件、数组里的对象" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(Topic);
    _ = try db.insert(Topic).values(&.{
        .{
            .id = 0,
            .extra = .{
                .code = "200",
                .success = true,
                .profile = .{ .age = 18, .tags = &.{ "a", "b" } },
                .items = &.{ .{ .name = "Jack", .qty = 2 }, .{ .name = "Rose", .qty = 1 } }
            }
        },
        .{
            .id = 0,
            .extra = .{ .code = "500", .success = false, .profile = .{ .age = 30, .tags = &.{} }, .items = &.{} }
        },
    }).execute();
    const rows = try db.from(Topic)
        .order_by(|t| => t.id)
        .select(|t| => .{
            .code = t.extra.code,
            .ok = t.extra.success,
            .age = t.extra.profile.age,
            .n = t.extra.items.count()
        })
        .to_list();
    try #expect(rows[0].code == "200" and rows[0].ok and rows[0].age == 18 and rows[0].n == 2);
    try #expect(!rows[1].ok and rows[1].n == 0);
    try #expect(try db.from(Topic).where(|t| => t.extra.code == "200").count() == 1);
    try #expect(try db.from(Topic).where(|t| => t.extra.profile.age > 20).count() == 1);
    try #expect(try db.from(Topic)
        .where(|t| => t.extra.items.any(|i| => i.name == "Rose" and i.qty == 1))
        .count() == 1);
    // 下标取数组的元素（basalt 的下标不是可空的：只取有元素的行）、整个子对象解析成结构体
    const firsts = try db.from(Topic)
        .where(|t| => t.extra.items.count() > 0)
        .select(|t| => .{ .first = t.extra.items[0].name, .profile = t.extra.profile })
        .to_list();
    try #expect(firsts.len == 1 and firsts[0].first == "Jack");
    try #expect(firsts[0].profile.age == 18 and firsts[0].profile.tags.len == 2);
}

// 关系上固定的条件：体只有一句 return 的函数（内联成 SQL）
fn published_post(p: Post) bool {
    return p.published;
}

fn is_globex(c: Company) bool {
    return c.name == "globex";
}

test "关系上固定的条件（对照 relation filters）：一对多的 count / any / 嵌套投影只算满足的；多对一的进 ON，不把主表的行滤掉" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    const rows = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .name = u.name,
            .all = u.posts.count(),
            .shown = u.shown.count(),
            .titles = u.shown.select(|p| => p.title),
            .co = u.globex.name
        })
        .to_list();
    try #expect(rows.len == 2
        and rows[0].all == 2
        and rows[0].shown == 1
        and rows[0].titles.items.len == 1
        and rows[0].titles.items[0] == "a1");
    try #expect(rows[0].co == null and rows[1].shown == 1); // ada 的公司是 acme：条件不满足，导航是空的，这一行还在
    try #expect(try db.from(User).where(|u| => u.shown.any(|p| => p.title == "a2")).count() == 0);
    try #expect(try db.from(User).where(|u| => u.posts.any(|p| => p.title == "a2")).count() == 1);
}

test "直达关系：路上各段自己的条件照样算（一对多的段进子查询，多对一的段进 JOIN 的 ON）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);

    const per = try db.from(Company)
        .select(|c| => .{
            .all = c.posts.count(),
            .shown = c.shown.count(),
            .titles = c.shown.order_by(|p| => p.title).select(|p| => p.title)
        })
        .to_list();
    try #expect(per.len == 1 and per[0].all == 2 and per[0].shown == 1);
    try #expect(per[0].titles.items.len == 1 and per[0].titles.items[0] == "a1");
    try #expect(try db.from(Company).where(|c| => c.shown.any(|p| => p.title == "a2")).count() == 0); // a2 没发布
    try #expect(try db.from(Company).where(|c| => c.posts.any(|p| => p.title == "a2")).count() == 1);
    // 段段多对一：ada 的公司是 acme，不是 globex——经条件那一段走到的是空的，这一行还在
    const cos = try db.from(Post)
        .order_by(|p| => p.id)
        .select(|p| => .{ .title = p.title, .co = p.company.name, .globex = p.globex.name })
        .to_list();
    try #expect(cos.len == 3 and (cos[0].co ?? "") == "acme" and cos[0].globex == null and cos[2].co == null);
}

test "one_of_many：关系上的条件在取之前过滤；排序一样时按主键定下一条" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const rows = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .latest = u.latest.title, .shown = u.latest_shown.title, .any = u.any_post.title })
        .to_list();
    try #expect(rows[0].latest.! == "a2" and rows[0].shown.! == "a1" and rows[0].any.! == "a1"); // a2 没发布：取发布了的里面最新的
    try #expect(rows[1].shown.! == "b1");
    // 整行带出（对照 easy-query-ts 的 include oneOfMany）：一条语句、父行不重复，没有的是 null
    const whole = db.from(User).order_by(|u| => u.id).select(|u| => .{ .user = u, .latest = u.latest });
    const got = try whole.to_list();
    try #expect(got.len == try db.from(User).count() as usize
        and got[0].latest.!.title == "a2"
        and got[0].user.name == "ada"
        and got[1].latest.!.title == "b1");
    try #expect((try whole.to_sql()).sql.contains("LEFT JOIN"));
    // 能放进条件、排序，也能接着导航
    try #expect(try db.from(User).where(|u| => u.latest.title == "a2").count() == 1);
    const by_latest = try db.from(User).order_by_desc(|u| => u.latest.id).select(|u| => u.name).to_list();
    try #expect(by_latest[0] == "bob");
    const via = try db.from(User).order_by(|u| => u.id).select(|u| => u.latest.author.company.name).to_list();
    try #expect(via[0].! == "acme" and via[1] == null);
}

test "只读的会话（对照 readonly）：照常查、开事务，写报 read_only_session" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const rw = session(App, a, &conn);
    try seed(&rw);
    const ro = rw.read_only();
    try #expect(try ro.from(User).count() == 2);
    if (ro.insert(Role).values(&.{.{ .id = 0, .name = "x" }}).execute()) |_| try #expect(false)
    else |e| try #expect(e == error.read_only_session);
    if (ro.from(Post).where(|p| => p.id == 1).set(.{ .title = "z" })) |_| try #expect(false)
    else |e| try #expect(e == error.read_only_session);
    if (ro.sql_exec("delete from sc_posts", .{})) |_| try #expect(false)
    else |e| try #expect(e == error.read_only_session);
    try #expect(try rw.from(Post).count() == 3);
}

// 提交以后的钩子：第一个出错，第二个照常做；数据已经提交了，错误给 commit 的调用方
fn commit_with_failing_hook(db: *const A.SessionOf(App), a: mem.Allocator, ran: *i64) !void {
    var tx = try db.begin(.{});
    defer tx.rollback();
    _ = try tx.session.insert(Role).values(&.{.{ .id = 0, .name = "ops" }}).execute();
    tx.after_commit(#fn_box(a, [] || => {
        return error.hook_failed;
    }));
    tx.after_commit(#fn_box(a, [ran] || => {
        ran.* += 1;
    }));
    try tx.commit();
}

test "提交以后的钩子出错：数据已经提交，错误给调用方，别的钩子照常做" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    var ran: i64 = 0;
    if (commit_with_failing_hook(&db, a, &ran)) |_| try #expect(false) else |e| try #expect(e == error.hook_failed);
    try #expect(ran == 1);
    try #expect(try db.from(Role).where(|r| => r.name == "ops").count() == 1);
}

const Addr = struct { city: []const u8, street: []const u8 };

pub const Shop = query.table("sc_shops").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .addr = col.embed(Addr),
});

test "值对象（对照 embed）：按条件改时只给其中几项；整行改；按值对象的路径筛、排" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(Shop);
    _ = try db.insert(Shop)
        .values(&.{
            .{ .id = 0, .name = "s1", .addr = .{ .city = "x", .street = "a" } },
            .{ .id = 0, .name = "s2", .addr = .{ .city = "y", .street = "b" } }
        })
        .execute();
    try #expect(try db.from(Shop).where(|s| => s.id == 1).set(.{ .addr = .{ .city = "z" } }) == 1); // 只改 city，street 不动
    var s1 = (try db.find(Shop, 1)).!;
    try #expect(s1.addr.city == "z" and s1.addr.street == "a");
    s1.addr = .{ .city = "w", .street = "c" };
    try #expect(try db.update(Shop).entity(s1).execute() == 1);
    const names = try db.from(Shop)
        .where(|s| => s.addr.street != "")
        .order_by_desc(|s| => s.addr.city)
        .select(|s| => s.name)
        .to_list();
    try #expect(names.len == 2 and names[0] == "s2" and names[1] == "s1"); // y 在 w 前面
}

// expect_rows 对不上：报错，事务（defer）回滚
fn retitle_all(db: *const A.SessionOf(App)) !void {
    var tx = try db.begin(.{});
    defer tx.rollback();
    _ = try tx.session.from(Post).where(|p| => p.id > 0).expect_rows(1).set(.{ .title = "same" });
    try tx.commit();
}

test "按条件写：排序 + take 分批改、删；expect_rows 对不上报错并回滚" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    try #expect(try db.from(Post).order_by_desc(|p| => p.id).take(1).set(.{ .published = false }) == 1);
    try #expect(!(try db.find(Post, 3)).!.published and (try db.find(Post, 1)).!.published);
    if (retitle_all(&db)) |_| try #expect(false) else |e| try #expect(e == error.unexpected_rows);
    try #expect(try db.from(Post).where(|p| => p.title == "same").count() == 0);
    try #expect(try db.from(Post).order_by(|p| => p.id).take(2).hard_delete() == 2);
    const left = try db.from(Post).select(|p| => p.id).to_list();
    try #expect(left.len == 1 and left[0] == 3);
}

test "隐式子查询（对照 sub-query）：all（没有子行也算满足）、排好序取第 i 行、count_distinct" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.insert(User).values(&.{.{ .id = 0, .name = "cy", .company_id = null }}).execute(); // 没有帖子
    const all_pub = try db.from(User)
        .where(|u| => u.posts.all(|p| => p.published))
        .order_by(|u| => u.id)
        .select(|u| => u.name)
        .to_list();
    try #expect(all_pub.len == 2 and all_pub[0] == "bob" and all_pub[1] == "cy");
    const rows = try db.from(User).order_by(|u| => u.id).select(|u| => .{
        .latest = u.posts.order_by_desc(|p| => p.id).select(|p| => p.title).first(),
        .second = u.posts.order_by(|p| => p.id).select(|p| => p.title).at(1),
        .writers = u.posts.count_distinct(|p| => p.user_id),
    }).to_list();
    try #expect(rows[0].latest.! == "a2" and rows[0].second.! == "a2" and rows[0].writers == 1);
    try #expect(rows[1].second == null and rows[2].latest == null and rows[2].writers == 0);
}

test "拼文字（对照 joining）：组里、关系上（GROUP_CONCAT / string_agg），分隔符是字面量（带单引号也行）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const groups = try db.from(Post)
        .group_by(|p| => p.user_id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .uid = g.key, .titles = g.join_text(|p| => p.title, "|") })
        .to_list();
    try #expect(groups.len == 2 and groups[0].titles.! == "a1|a2" and groups[1].titles.! == "b1");
    const users = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .titles = u.posts.join_text(|p| => p.title, "'") })
        .to_list();
    try #expect(users[0].titles.! == "a1'a2" and users[1].titles.! == "b1");
}

test "原生 SQL（对照 db.sql）：值是参数、切片展开、Ident 加引号、引号里的 ? 不算；空的列表、个数对不上报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.sql_exec("insert into sc_roles(name) values (?)", .{"ops"});
    const ids = [_]i64{ 1, 3 };
    const Row = struct { name: []const u8 };
    const rows = try db.sql_query(
        "select name from ? where id in (?) order by id",
        .{ query.Ident{ .name = "sc_roles" }, ids[0..] },
        Row
    );
    try #expect(rows.len == 2 and rows[0].name == "admin" and rows[1].name == "ops");
    const Q = struct { q: []const u8 };
    const lit = try db.sql_query("select '?' as q", .{}, Q);
    try #expect(lit.len == 1 and lit[0].q == "?");
    const none: []const i64 = &.{};
    if (db.sql_query("select name from sc_roles where id in (?)", .{none}, Row)) |_| try #expect(false)
    else |e| try #expect(e == error.empty_list);
    if (db.sql_query("select name from sc_roles where id = ?", .{ 1 as i64, 2 as i64 }, Row)) |_| try #expect(false)
    else |e| try #expect(e == error.placeholder_count);
}

pub const Menu = query.table("sc_menus").fields(.{
    .id = col.bigint().pk(),
    .parent_id = col.bigint().nullable(),
    .name = col.text(),
});

test "挂成树（对照 toTree）：父节点不在结果里的是根、只查出一部分也行；有环报 tree_cycle" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(Menu);
    _ = try db.insert(Menu).values(&.{
        .{ .id = 1, .parent_id = null, .name = "root" },
        .{ .id = 2, .parent_id = 1, .name = "a" },
        .{ .id = 3, .parent_id = 2, .name = "a1" },
        .{ .id = 4, .parent_id = 1, .name = "b" },
        .{ .id = 5, .parent_id = null, .name = "other" },
    }).execute();
    const trees = try db.from(Menu).where(|m| => m.id < 10).order_by(|m| => m.id).to_tree(.id, .parent_id);
    try #expect(trees.len == 2
        and trees[0].node.name == "root"
        and trees[0].children.len == 2
        and trees[0].children[0].children[0].node.name == "a1"
        and trees[1].children.len == 0);
    const part = try db.from(Menu).where(|m| => m.id >= 2 and m.id <= 4).order_by(|m| => m.id).to_tree(.id, .parent_id);
    try #expect(part.len == 2 and part[0].node.name == "a" and part[0].children.len == 1 and part[1].node.name == "b");
    // 全部下级 / 上级（递归 CTE，含它自己），之后照常 select、to_tree
    const below = try db.from(Menu)
        .where(|m| => m.id > 0)
        .order_by(|m| => m.id)
        .select(|m| => m.name)
        .descendants_of(.id, .parent_id, 1 as i64)
        .to_list();
    try #expect(below.len == 4 and below[0] == "root" and below[3] == "b");
    const above = try db.from(Menu)
        .where(|m| => m.id > 0)
        .order_by(|m| => m.id)
        .select(|m| => m.name)
        .ancestors_of(.id, .parent_id, 3 as i64)
        .to_list();
    try #expect(above.len == 3 and above[0] == "root" and above[2] == "a1");
    const sub = try db.from(Menu)
        .where(|m| => m.id > 0)
        .order_by(|m| => m.id)
        .descendants_of(.id, .parent_id, 2 as i64)
        .to_tree(.id, .parent_id);
    try #expect(sub.len == 1 and sub[0].node.name == "a" and sub[0].children.len == 1);
    _ = try db.insert(Menu)
        .values(&.{ .{ .id = 6, .parent_id = 7, .name = "x" }, .{ .id = 7, .parent_id = 6, .name = "y" } })
        .execute();
    if (db.from(Menu).where(|m| => m.id > 0).to_tree(.id, .parent_id)) |_| try #expect(false)
    else |e| try #expect(e == error.tree_cycle);
}

// 路径存的部门树：/1/、/1/2/、/1/2/3/
pub const PDept = query.table("sc_pdepts")
    .fields(.{ .id = col.bigint().pk(), .path = col.text(), .name = col.text() });

fn under(d: PDept, c: PDept) bool {
    return c.path.starts_with(d.path) and c.id != d.id;
}

fn parent_of(d: PDept, p: PDept) bool {
    return d.path.starts_with(p.path) and p.path.len == d.path.len - 2;
}

test "任意条件的关系（对照 manyOn / oneOn）：路径左匹配的全部下级、上一级；count / any / 点列" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(PDept);
    _ = try db.insert(PDept).values(&.{
        .{ .id = 1, .path = "/1/", .name = "root" },
        .{ .id = 2, .path = "/1/2/", .name = "dev" },
        .{ .id = 3, .path = "/1/2/3/", .name = "web" },
        .{ .id = 4, .path = "/4/", .name = "other" },
    }).execute();
    const rows = try db.from(PDept)
        .order_by(|d| => d.id)
        .select(|d| => .{ .name = d.name, .n = d.subs.count(), .up = d.parent.name })
        .to_list();
    try #expect(rows[0].n == 2 and rows[1].n == 1 and rows[2].n == 0 and rows[3].n == 0);
    try #expect(rows[0].up == null and rows[1].up.! == "root" and rows[2].up.! == "dev" and rows[3].up == null);
    const with_web = try db.from(PDept)
        .where(|d| => d.subs.any(|c| => c.name == "web"))
        .order_by(|d| => d.id)
        .select(|d| => d.name)
        .to_list();
    try #expect(with_web.len == 2 and with_web[0] == "root" and with_web[1] == "dev");
}

test "required 的关系（对照 relation options）：INNER JOIN，没有目标的行被滤掉，点出来的列不可空" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const rows = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .co = u.must_company.name })
        .to_list();
    try #expect(rows.len == 1 and rows[0].name == "ada" and rows[0].co == "acme"); // co 是 []const u8（不是 ?）
    try #expect(try db.from(User).where(|u| => u.company.name == "acme").count() == 1);
}

test "按键填充（对照 fillMany / fillOne）：不声明关系，一批键只查一次，结果和父行对齐" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.insert(User).values(&.{.{ .id = 0, .name = "cid", .company_id = 9 }}).execute(); // 没有帖子、公司不存在
    const users = try db.from(User).order_by(|u| => u.id).to_list();
    const posts = try db.from(Post)
        .order_by(|p| => p.id)
        .select(|p| => .{ .user_id = p.user_id, .title = p.title })
        .fill_many(.user_id, users, .id);
    try #expect(posts.len == 3
        and posts[0].len == 2
        and posts[0][1].title == "a2"
        and posts[1].len == 1
        and posts[2].len == 0);
    const cos = try db.from(Company).fill_one(.id, users, .company_id); // ?i64 的父键对 i64 的子键；null 的父键不查
    try #expect(cos[0].!.name == "acme" and cos[1] == null and cos[2] == null);
    const none = try db.from(Post).fill_many(.user_id, users[0..0], .id); // 没有父行：不查库
    try #expect(none.len == 0);
}

// 按文本的编号关联：编号是空串、全空白的不去查子项
pub const KStaff = query.table("sc_kstaff")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .code = col.text() });
pub const KBadge = query.table("sc_kbadges")
    .fields(.{ .id = col.bigint().pk(), .staff_code = col.text(), .label = col.text() });

const StmtSpy = struct {
    count: usize = 0,
    last_sql: []const u8 = "",
    pub fn name(self: *StmtSpy) []const u8 {
        _ = self;
        return "stmt_spy";
    }
    pub fn on_execute(self: *StmtSpy, ev: *const query.ExecEvent) void {
        self.count += 1;
        self.last_sql = ev.sql;
    }
};

test "关系选项：按非主键的列关联的嵌套投影；关联键是空串、全空白的行没有子项（空串的子行不挂到空串的父行上）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    var spy = StmtSpy{};
    const ics = [_]query.Interceptor{&spy as query.Interceptor};
    const db = session(App, a, &conn, .{ .interceptors = ics[0..] });
    try db.create_table(KStaff);
    try db.create_table(KBadge);
    _ = try db.insert(KStaff)
        .values(&.{
            .{ .id = 1, .name = "a", .code = "S1" },
            .{ .id = 2, .name = "b", .code = "" },
            .{ .id = 3, .name = "c", .code = "  " },
            .{ .id = 4, .name = "d", .code = "S1" }
        })
        .execute();
    _ = try db.insert(KBadge)
        .values(&.{
            .{ .id = 1, .staff_code = "S1", .label = "gold" },
            .{ .id = 2, .staff_code = "", .label = "blank" }
        })
        .execute();
    spy.count = 0;
    const rows = try db.from(KStaff)
        .order_by(|s| => s.id)
        .select(|s| => .{ .name = s.name, .badges = s.badges.select(|b| => b.label) })
        .to_list();
    try #expect(rows[0].badges.items.len == 1
        and rows[0].badges.items[0] == "gold"
        and rows[1].badges.items.len == 0
        and rows[2].badges.items.len == 0);
    try #expect(rows[3].badges.items.len == 1 and spy.count == 2 and spy.last_sql.contains("trim(")); // 编号重复的父行各自拿到；连回父表时滤掉空白的编号
    spy.count = 0;
    const blank = try db.from(KStaff)
        .where(|s| => s.id == 2 or s.id == 3)
        .select(|s| => .{ .name = s.name, .badges = s.badges.select(|b| => b.label) })
        .to_list();
    try #expect(blank.len == 2
        and blank[0].badges.items.len == 0
        and blank[1].badges.items.len == 0
        and spy.count == 2);
}

test "根上的聚合（对照 root aggregates）：没有行时 sum / max 是 null、count_distinct 是 0；带 take 的聚合报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    try #expect(try db.from(Post).where(|p| => p.user_id == 999).select(|p| => p.id).sum() == null);
    try #expect(try db.from(Post).where(|p| => p.user_id == 999).select(|p| => p.id).max() == null);
    try #expect(try db.from(Post).where(|p| => p.user_id == 999).select(|p| => p.user_id).count_distinct() == 0);
    try #expect(try db.from(Post).select(|p| => p.user_id).count_distinct() == 2);
    if (db.from(Post).take(2).select(|p| => p.id).sum()) |_| try #expect(false)
    else |e| try #expect(e == error.aggregate_with_limit);
}

test "分组的条件聚合、分组数；if 表达式（CASE）当条件、当聚合的参数" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const rows = try db.from(Post)
        .group_by(|p| => p.user_id)
        .where(|g| => g.count() >= 1)
        .order_by(|g| => g.key)
        .select(|g| => .{
            .user = g.key,
            .n = g.count(),
            .shown = g.count(|p| => p.published),
            .a_titles = g.count(|p| => p.title.starts_with("a"))
        })
        .to_list();
    try #expect(rows.len == 2
        and rows[0].n == 2
        and rows[0].shown == 1
        and rows[0].a_titles == 2
        and rows[1].shown == 1
        and rows[1].a_titles == 0);
    try #expect(try db.from(Post).group_by(|p| => p.user_id).count() == 2);
    const named = try db.from(User)
        .where(|u| => (if (u.company_id != null) "staff" else "guest") == "staff")
        .select(|u| => u.name)
        .to_list();
    try #expect(named.len == 1 and named[0] == "ada");
    try #expect((try db.from(Post).select(|p| => if (p.published) (1 as i64) else 0).sum()).! == 2);
}

test "复用查询不串状态；in 子查询、not in、子查询里带条件" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.insert(User).values(&.{.{ .id = 0, .name = "cid", .company_id = null }}).execute();
    const posts = query.Source(Post){};
    const base = posts.where(|p| => p.title.starts_with("a")); // 没绑会话的查询值：能存、能接着写，用的时候 db.query(…)
    try #expect(try db.query(base).count() == 2);
    try #expect((try db.query(base.where(|p| => p.published)).to_list()).len == 1);
    try #expect((try db.query(base).to_list()).len == 2 and try db.query(base).any());
    const with_posts = try db.from(User)
        .where(|u| => u.id in db.from(Post).select(|p| => p.user_id))
        .order_by(|u| => u.id)
        .select(|u| => u.name)
        .to_list();
    try #expect(with_posts.len == 2 and with_posts[1] == "bob");
    const without = try db.from(User)
        .where(|u| => !(u.id in db.from(Post).select(|p| => p.user_id)))
        .select(|u| => u.name)
        .to_list();
    try #expect(without.len == 1 and without[0] == "cid");
    const shown = try db.from(User)
        .where(|u| => u.id in db.from(Post)
            .where(|p| => p.published and p.title.starts_with("b"))
            .select(|p| => p.user_id))
        .select(|u| => u.name)
        .to_list();
    try #expect(shown.len == 1 and shown[0] == "bob");
}

test "可空的导航、关系上的聚合（带条件的 count）、嵌套的对象；整行带上导航（include）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const rows = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .name = u.name,
            .company = u.company.name,
            .stats = .{
                .posts = u.posts.count(),
                .shown = u.posts.count(|p| => p.published),
                .max = u.posts.max(|p| => p.title)
            }
        })
        .to_list();
    try #expect(rows[0].company.! == "acme"
        and rows[0].stats.posts == 2
        and rows[0].stats.shown == 1
        and rows[0].stats.max.! == "a2");
    try #expect(rows[1].company == null and rows[1].stats.posts == 1 and rows[1].stats.max.! == "b1");
    const full = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .user = u, .company = u.company, .posts = u.posts.order_by(|p| => p.id).select(|p| => p) })
        .to_list();
    try #expect(full[0].user.name == "ada"
        and full[0].company.!.name == "acme"
        and full[0].posts.items.len == 2
        and full[0].posts.items[1].title == "a2");
    try #expect(full[1].company == null and full[1].posts.items.len == 1);
}

pub const MNum = query.table("sc_mnums").fields(.{ .id = col.bigint().pk(), .x = col.float() });

fn near(a: f64, b: f64) bool {
    return (a - b).abs() < 1e-9;
}

test "数学函数（对照 math functions）：查询里的 #sqrt / #floor / #ceil / #round / #trunc / #pow / #log / #log2 / #log10 / #exp / #atan2 是同名的 SQL 函数" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(MNum);
    _ = try db.insert(MNum).values(&.{.{ .id = 1, .x = 10.5 }}).execute();
    const r = try db.from(MNum)
        .select(|m| => .{
            .sqrt = #sqrt(m.x * 4),
            .floor = #floor(m.x),
            .ceil = #ceil(m.x),
            .round = #round(m.x),
            .trunc = #trunc(-m.x),
            .pow = #pow(m.x, 2),
            .ln = #log(m.x),
            .log2 = #log2(m.x - 2.5),
            .log10 = #log10(m.x * 10),
            .exp = #exp(m.x - m.x),
            .atan2 = #atan2(m.x, m.x)
        })
        .single();
    try #expect(near(r.sqrt, #sqrt(42.0))
        and r.floor == 10
        and r.ceil == 11
        and r.round == 11
        and r.trunc == -10
        and near(r.pow, 110.25));
    try #expect(near(r.ln, #log(10.5))
        and near(r.log2, 3)
        and near(r.log10, #log10(105.0))
        and near(r.exp, 1)
        and near(r.atan2, 0.7853981633974483));
    try #expect(try db.from(MNum).where(|m| => #floor(m.x) == 10).count() == 1);
}

test "显式 join：left join 带出两边的整行（没匹配上的是 null）、连进来的表上的导航、自连接" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.insert(User).values(&.{.{ .id = 0, .name = "cid", .company_id = 1 }}).execute();
    const rows = try db.from(User)
        .left_join(db.from(Post), |u, p| => u.id == p.user_id)
        .order_by(|u, p| => u.id)
        .then_by(|u, p| => p.id)
        .select(|u, p| => .{ .user = u, .post = p })
        .to_list();
    try #expect(rows.len == 4
        and rows[0].user.name == "ada"
        and rows[0].post.!.title == "a1"
        and rows[3].user.name == "cid"
        and rows[3].post == null);
    const owned = try db.from(User)
        .join(db.from(Post), |u, p| => u.id == p.user_id)
        .where(|u, p| => p.author.name == "ada")
        .select(|u, p| => .{ .title = p.title, .owner = p.author.name })
        .to_list();
    try #expect(owned.len == 2 and owned[0].owner.! == "ada");
    const pairs = try db.from(User)
        .join(db.from(User), |x, y| => x.company_id == y.company_id)
        .where(|x, y| => x.id != y.id)
        .order_by(|x, y| => x.id)
        .select(|x, y| => .{ .a = x.name, .b = y.name })
        .to_list();
    try #expect(pairs.len == 2 and pairs[0].a == "ada" and pairs[0].b == "cid" and pairs[1].a == "cid");
}

test "groupJoin（对照 easy-query）：同一个关系上的几个聚合共用一个分组的 LEFT JOIN，结果和相关子查询一样；where、order_by 里也能用" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.insert(User).values(&.{.{ .id = 0, .name = "cid", .company_id = null }}).execute();
    // 先筛再聚合（不和别的聚合合成一个连接）：条件进子查询的 WHERE
    const picked = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .all = u.posts.count(),
            .out = u.posts.where(|p| => p.published).count(),
            .top = u.posts.where(|p| => p.published).max(|p| => p.id),
            .same = u.posts.count(|p| => p.published)
        })
        .to_list();
    for r in picked { try #expect(r.out == r.same and r.out <= r.all and (r.top == null) == (r.out == 0)); }
    try #expect(try db.from(User).where(|u| => u.posts.where(|p| => p.published).any(|p| => p.id > 0)).count()
        == try db.from(User).where(|u| => u.posts.any(|p| => p.published)).count());
    const grouped = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .name = u.name,
            .n = u.posts.group_join().count(),
            .shown = u.posts.group_join().count(|p| => p.published),
            .total = u.posts.group_join().sum(|p| => p.id),
            .top = u.posts.group_join().max(|p| => p.title)
        })
        .to_list();
    const correlated = try db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .name = u.name,
            .n = u.posts.count(),
            .shown = u.posts.count(|p| => p.published),
            .total = u.posts.sum(|p| => p.id),
            .top = u.posts.max(|p| => p.title)
        })
        .to_list();
    try #expect(grouped.len == 3 and correlated.len == 3);
    for g, i in grouped, [0..) {
        const c = correlated[i];
        try #expect(g.n == c.n
            and g.shown == c.shown
            and (g.total ?? -1) == (c.total ?? -1)
            and (g.top ?? "") == (c.top ?? ""));
    }
    try #expect(grouped[0].n == 2
        and grouped[0].shown == 1
        and grouped[0].total.! == 3
        and grouped[2].n == 0
        and grouped[2].total == null);
    const sql = (try db.from(User)
        .select(|u| => .{ .n = u.posts.group_join().count(), .t = u.posts.group_join().max(|p| => p.title) })
        .to_sql()).sql;
    try #expect(sql.contains("LEFT JOIN (SELECT") and !sql.contains("(SELECT COUNT") and sql.contains("GROUP BY"));
    const busy = try db.from(User)
        .where(|u| => u.posts.group_join().count() >= 1)
        .order_by_desc(|u| => u.posts.group_join().count(|p| => p.published))
        .select(|u| => u.name)
        .to_list();
    try #expect(busy.len == 2);
    const want: []const u8 = "a1"; // 外面的变量在分组的语句里是参数（取外层的参数表）
    const hit = try db.from(User)
        .where(|u| => u.name != want)
        .order_by(|u| => u.id)
        .select(|u| => .{ .n = u.posts.group_join().count(|p| => p.title == want or p.title == "b1") })
        .to_list();
    try #expect(hit.len == 3 and hit[0].n == 1 and hit[1].n == 1 and hit[2].n == 0);
}

pub const TnCustomer = query.table("sc_tn_customers")
    .fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .name = col.text() });
pub const TnOrder = query.table("sc_tn_orders")
    .fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .customer_id = col.bigint() });

test "租户（对照 tenant()）：连进来的表的租户条件在它的 ON 里；right join 时前面的表的条件挪进 ON、右表自己的在 WHERE" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    var tenant = query.Tenant{ .field = "tenant_id", .value = .{ .int = 7 } };
    const ics = [_]query.Interceptor{&tenant as query.Interceptor};
    const db = session(App, a, &conn, .{ .interceptors = ics[0..] });
    try db.create_table(TnCustomer);
    try db.create_table(TnOrder);
    const left = (try db.from(TnCustomer)
        .left_join(db.from(TnOrder), |c, o| => c.id == o.customer_id)
        .select(|c, o| => .{ .name = c.name, .order = o.id })
        .to_sql()).sql;
    try #expect(left.contains("LEFT JOIN \"sc_tn_orders\" t1 ON")
        and left.contains("t1.\"tenant_id\" = ")
        and left.contains("WHERE t0.\"tenant_id\" = "));
    const right = (try db.from(TnOrder)
        .right_join(db.from(TnCustomer), |o, c| => o.customer_id == c.id)
        .select(|o, c| => .{ .order = o.id, .name = c.name })
        .to_sql()).sql;
    try #expect(right.contains("AND t0.\"tenant_id\" = ") and right.contains("WHERE t1.\"tenant_id\" = ")); // 前面的表的条件进 ON、右表（保留的那一边）的在 WHERE
    try conn.exec("insert into sc_tn_customers(id, tenant_id, name) values (1, 7, 'mine'), (2, 8, 'theirs'); insert into sc_tn_orders(id, tenant_id, customer_id) values (1, 8, 1)"); // 写入时租户拦截器会改成当前租户：别的租户的行直接写
    const rows = try db.from(TnOrder)
        .right_join(db.from(TnCustomer), |o, c| => o.customer_id == c.id)
        .select(|o, c| => .{ .order = o.id, .name = c.name })
        .to_list();
    try #expect(rows.len == 1 and rows[0].name == "mine" and rows[0].order == null); // 别的租户的订单不连上，自己的客户照样在
}

// 可复用的条件（对照 defineScope）：泛型函数，有这几列的实体都能用；体是一句 return，编译器内联成 SQL
fn named_like(row: $R, prefix: []const u8) bool {
    return row.name.starts_with(prefix);
}

fn has_company(row: $R) bool {
    return row.company_id != null;
}

test "可复用的条件（对照 defineScope）：同一个泛型函数用在不同的实体上、连着用" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const users = try db.from(User)
        .where(|u| => named_like(u, "a"))
        .where(|u| => has_company(u))
        .select(|u| => u.name)
        .to_list();
    try #expect(users.len == 1 and users[0] == "ada");
    const cos = try db.from(Company).where(|c| => named_like(c, "ac")).select(|c| => c.name).to_list();
    try #expect(cos.len == 1 and cos[0] == "acme");
}

// 计算属性（对照 defineComputed）：函数，体是一句 return，查询里像一列一样用（where / order_by / select）；
// 用到关系（u.posts、u.company）的参数写成 $U：函数体只在查询里内联，不按实体的字段查（实体上没有关系的字段）
fn post_count(u: $U) i64 {
    return u.posts.count();
}

fn stage(u: User) []const u8 {
    return if (u.company_id == null) "guest" else "staff";
}

fn company_name(u: $U) ?[]const u8 {
    return u.company.name;
}

test "计算属性（对照 computed properties）：关系上的聚合、if、导航写成函数，where / order_by / select 里都能用" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const rows = try db.from(User)
        .where(|u| => post_count(u) >= 1)
        .order_by_desc(|u| => post_count(u))
        .select(|u| => .{ .name = u.name, .posts = post_count(u), .stage = stage(u), .company = company_name(u) })
        .to_list();
    try #expect(rows.len == 2
        and rows[0].name == "ada"
        and rows[0].posts == 2
        and rows[0].stage == "staff"
        and rows[0].company.! == "acme");
    try #expect(rows[1].stage == "guest" and rows[1].company == null);
}

test "列表请求的解析（对照 parseTableRequest）：页码、条数、排序、总数、filter.、search.、其余参数；页码、条数不对报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const req = try query.parse_table_request(
        a,
        try query.query_pairs(
            a,
            "page=2&pageSize=20&sort=-amount,name&total=368&filter.status=draft&filter.status=paid&filter.empty=&search.supplier=%20%E5%90%AF%E8%88%AA%20&keyword=%E6%B3%B5"
        )
    );
    try #expect(req.page == 2 and req.page_size == 20 and req.total.! == 368);
    try #expect(req.sorts.len == 2
        and req.sorts[0].key == "amount"
        and req.sorts[0].desc
        and req.sorts[1].key == "name"
        and !req.sorts[1].desc);
    try #expect(req.filters.len == 1
        and req.filters[0].key == "status"
        and req.filters[0].values.len == 2
        and req.filters[0].values[1] == "paid");
    try #expect(req.searches.len == 1 and req.searches[0].text == "启航" and req.param("keyword").! == "泵");
    const d = try query.parse_table_request(a, &.{ .{ "sort", "amount desc, id" }, .{ "filter.age", "30" } });
    try #expect(d.page == 1 and d.page_size == 10 and d.sorts[0].desc and !d.sorts[1].desc);
    if (query.parse_table_request(a, &.{.{ "page", "0" }})) |_| try #expect(false)
    else |e| try #expect(e == error.bad_page);
    if (query.parse_table_request(a, &.{.{ "pageSize", "5000" }})) |_| try #expect(false)
    else |e| try #expect(e == error.page_size_too_large);
    if (query.parse_table_request(a, &.{.{ "condition", "{" }})) |_| try #expect(false)
    else |e| try #expect(e == error.condition_not_json);
}

test "列表请求（对照 Queryable.table）：表头筛选按列的类型读值、关键字是包含、排序按结果列、数总数；导航带出的列；条件树；只认结果里的列" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    _ = try db.insert(User).values(&.{.{ .id = 0, .name = "cid", .company_id = 1 }}).execute();
    const pairs = [_][2][]const u8{ .{ "filter.company_id", "1" }, .{ "search.name", "d" }, .{ "sort", "-name" } };
    const page = try db.from(User)
        .select(|u| => .{ .name = u.name, .company_id = u.company_id, .company = u.company.name })
        .table(try query.parse_table_request(a, pairs[0..]));
    try #expect(page.rows.len == 2
        and page.rows[0].name == "cid"
        and page.rows[1].name == "ada"
        and page.total == 2
        and page.size == 10);
    const by_nav = try db.from(User)
        .select(|u| => .{ .name = u.name, .company = u.company.name })
        .table(try query.parse_table_request(a, &.{
            .{ "filter.company", "acme" },
            .{ "sort", "name" },
            .{ "total", "99" },
            .{ "pageSize", "1" }
        }));
    try #expect(by_nav.rows.len == 1 and by_nav.rows[0].name == "ada" and by_nav.total == 99); // 带了 total：不再数
    const whole = try db.from(User)
        .table(try query.parse_table_request(a, &.{ .{ "sort", "-name" }, .{ "pageSize", "1" } })); // 没有 select：实体的列
    try #expect(whole.rows[0].name == "cid" and whole.total == 3);
    const cond = "{\"all\":[{\"any\":[{\"field\":\"company_id\",\"op\":\"gte\",\"value\":1},{\"field\":\"company_id\",\"op\":\"isNull\"}]},{\"not\":{\"field\":\"name\",\"op\":\"contains\",\"value\":\"ob\"}},{\"field\":\"company\",\"op\":\"in\",\"value\":[\"acme\"]}]}";
    const tree = try db.from(User)
        .select(|u| => .{ .name = u.name, .company_id = u.company_id, .company = u.company.name })
        .table(try query.parse_table_request(a, &.{ .{ "condition", cond }, .{ "sort", "name" } }));
    try #expect(tree.rows.len == 2 and tree.rows[0].name == "ada" and tree.rows[1].name == "cid");
    const people = db.from(User).select(|u| => .{ .name = u.name, .company_id = u.company_id });
    if (people.table(try query.parse_table_request(a, &.{.{ "sort", "attrs" }}))) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_column);
    if (people.table(try query.parse_table_request(a, &.{.{ "search.company_id", "3" }}))) |_| try #expect(false)
    else |e| try #expect(e == error.not_searchable);
    if (people.table(try query.parse_table_request(a, &.{.{ "filter.company_id", "x" }}))) |_| try #expect(false)
    else |e| try #expect(e == error.bad_value);
}

pub const TrEv = query.table("sc_tr_events").fields(.{ .id = col.bigint().pk(), .at = col.datetime() });

test "列表请求的区间：日期时间列上只写了日期按整天算，零点按偏移（day_offset_minutes）；缺一端不限" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(TrEv);
    _ = try db.insert(TrEv).values(&.{.{ .id = 1, .at = try time.DateTime.parse("2026-01-02T03:04:05Z") }}).execute();
    const evs = db.from(TrEv).select(|e| => .{ .id = e.id, .at = e.at });
    const day = try query.parse_table_request(a, &.{.{
        "condition", "{\"field\":\"at\",\"op\":\"between\",\"value\":[\"2026-01-02\",\"2026-01-02\"]}"
    }});
    try #expect((try evs.table(day)).total == 1);
    const before = try query.parse_table_request(a, &.{.{
        "condition", "{\"field\":\"at\",\"op\":\"between\",\"value\":[\"\",\"2026-01-01\"]}"
    }});
    try #expect((try evs.table(before)).total == 0);
    var la = try query.parse_table_request(a, &.{.{
        "condition", "{\"field\":\"at\",\"op\":\"between\",\"value\":[\"2026-01-01\",\"2026-01-01\"]}"
    }});
    la.day_offset_minutes = -480; // 洛杉矶（UTC-8）那时还是 1 月 1 日晚上
    try #expect((try evs.table(la)).total == 1);
}

fn search_ids(db: $D, a: mem.Allocator, pairs: []const [2][]const u8) ![]i64 {
    const all = mem.alloc(a, [2][]const u8, pairs.len + 1);
    all[0] = .{ "sort", "id:asc" };
    for p, i in pairs, [0..) { all[i + 1] = p; }
    const req = try query.parse_search_request(a, all, .{ .fields = &.{ "id", "title", "user_id", "author" } });
    const page = try db.from(Post)
        .select(|p| => .{ .id = p.id, .title = p.title, .user_id = p.user_id, .author = p.author.name })
        .table(req);
    const out = mem.alloc(a, i64, page.rows.len);
    for r, i in page.rows, [0..) { out[i] = r.id; }
    return out;
}

fn ids_are(got: []const i64, want: []const i64) bool {
    if (got.len != want.len) return false;
    for g, i in got, [0..) {
        if (g != want[i]) return false;
    }
    return true;
}

test "search 的参数约定（对照官方 search 扩展）：eq ne gt ge lt le、lk nl、lml nlml、lmr nlmr、in ni、区间、inn、严格模式" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db); // 帖子：1 a1（ada）、2 a2（ada）、3 b1（bob）
    try #expect(ids_are(try search_ids(db, a, &.{.{ "author", "bob" }}), &.{3}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "author", "bob" }, .{ "author-op", "ne" } }), &.{ 1, 2 }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id", "1" }, .{ "id-op", "gt" } }), &.{ 2, 3 }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id", "2" }, .{ "id-op", "le" } }), &.{ 1, 2 }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "title", "a" }, .{ "title-op", "lk" } }), &.{ 1, 2 }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "title", "a" }, .{ "title-op", "nl" } }), &.{3}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "title", "b" }, .{ "title-op", "lml" } }), &.{3}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "title", "b" }, .{ "title-op", "nlml" } }), &.{ 1, 2 }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "title", "2" }, .{ "title-op", "lmr" } }), &.{2}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id", "1" }, .{ "id", "3" }, .{ "id-op", "in" } }), &.{ 1, 3 }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id", "1" }, .{ "id-1", "3" }, .{ "id-op", "ni" } }), &.{2}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id-1", "1" }, .{ "id-2", "3" }, .{ "id-op", "rc" } }), &.{
        1, 2, 3
    }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id-1", "1" }, .{ "id-2", "3" }, .{ "id-op", "ro" } }), &.{2}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id-1", "1" }, .{ "id-2", "3" }, .{ "id-op", "roc" } }), &.{
        2, 3
    }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id-1", "1" }, .{ "id-2", "3" }, .{ "id-op", "rco" } }), &.{
        1, 2
    }));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id-1", "1" }, .{ "id-2", "2" }, .{ "id-op", "nrc" } }), &.{3}));
    try #expect(ids_are(try search_ids(db, a, &.{ .{ "id-1", "2" }, .{ "id-op", "rc" } }), &.{ 2, 3 })); // 缺一端不限
    const users = db.from(User).select(|u| => .{ .name = u.name, .company_id = u.company_id });
    const no_co = try users.table(try query.parse_search_request(
        a,
        &.{ .{ "company_id", "false" }, .{ "company_id-op", "inn" } },
        .{}
    ));
    try #expect(no_co.rows.len == 1 and no_co.rows[0].name == "bob");
    const paged = try users.table(try query.parse_search_request(
        a,
        &.{ .{ "current", "2" }, .{ "pageSize", "1" } },
        .{ .default_sort = &.{"name:desc"} }
    ));
    try #expect(paged.rows.len == 1 and paged.rows[0].name == "ada" and paged.total == 2);
    if (query.parse_search_request(a, &.{.{ "secret", "1" }}, .{ .fields = &.{"id"} })) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_search_field);
    if (query.parse_search_request(a, &.{ .{ "id", "1" }, .{ "id-op", "zz" } }, .{})) |_| try #expect(false)
    else |e| try #expect(e == error.unknown_search_op);
    try #expect((try query.parse_search_request(
        a,
        &.{ .{ "id", "1" }, .{ "id-op", "zz" } },
        .{ .strict = false }
    )).cond == null);
}

test "列表请求的白名单（对照 table() 的 filterable / sortable）：能筛、能排的列再收窄" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const q = db.from(Post).select(|p| => .{ .id = p.id, .title = p.title, .user_id = p.user_id });
    const page = try q.table(try query.parse_table_request(a, &.{ .{ "search.title", "a" }, .{ "sort", "-id" } }), .{
        .filterable = &.{"title"},
        .sortable = &.{"id"}
    });
    try #expect(page.rows.len == 2 and page.rows[0].title == "a2");
    if (q.table(try query.parse_table_request(a, &.{.{ "filter.user_id", "1" }}), .{ .filterable = &.{"title"} })) |_|
        try #expect(false)
    else |e| try #expect(e == error.not_filterable_column);
    if (q.table(try query.parse_table_request(a, &.{.{ "sort", "title" }}), .{ .sortable = &.{"id"} })) |_|
        try #expect(false)
    else |e| try #expect(e == error.not_sortable_column);
}

pub const DdTicket = query.table("sc_dd_tickets").comment("工单").fields(.{
    .id = col.bigint().pk(),
    .title = col.text().comment("标题"),
    .code = col.text().db_default("'T-' || abs(random() % 1000)"),
    .state = col.text().db_default("'draft'"),
});

test "建表：库里的默认值（db_default）、注释（SQLite 没有注释，不写）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    const stmts = try query.create_table_stmts(DdTicket, a, sqlite_dialect);
    try #expect(stmts.len == 1 and stmts[0].sql.contains("DEFAULT ('draft')") and !stmts[0].sql.contains("COMMENT"));
    try db.create_table(DdTicket);
    try conn.exec("insert into sc_dd_tickets(id, title) values (1, 'a')"); // 不写的列库里填
    const t = (try db.find(DdTicket, 1)).!;
    try #expect(t.state == "draft" and t.code.starts_with("T-"));
}

const FkCompany = query.table("fk_companies").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const FkUser = query.table("fk_users")
    .fields(.{ .id = col.bigint().pk(), .company_id = col.bigint().nullable(), .name = col.text() });
const FkPost = query.table("fk_posts")
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text() });
// 被引用的表列在前面：公司 → 用户 → 帖子
const FkApp = query.Schema(.{ FkCompany, FkUser, FkPost }, .{
    .FkUser = .{
        .company = query.one(FkCompany, .{ .from = .company_id }),
        .posts = query.many(FkPost, .{ .to = .user_id })
    },
});

test "外键：create_tables(.{ .foreign_keys = true }) 按 Schema 的先后建表，多对一、一对多写成 FOREIGN KEY；drop_tables 倒着删" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const stmts = try query.create_tables_stmts(FkApp, a, sqlite_dialect, true);
    try #expect(stmts.len == 3 and !stmts[0].sql.contains("FOREIGN KEY"));
    try #expect(stmts[1].sql.contains("FOREIGN KEY (\"company_id\") REFERENCES \"fk_companies\" (\"id\")"));
    try #expect(stmts[2].sql.contains("FOREIGN KEY (\"user_id\") REFERENCES \"fk_users\" (\"id\")"));
    const db = session(FkApp, a, &conn);
    try conn.exec("PRAGMA foreign_keys = ON");
    try db.create_tables(.{ .foreign_keys = true });
    _ = try db.insert(FkCompany).values(&.{.{ .id = 1, .name = "acme" }}).execute();
    _ = try db.insert(FkUser).values(&.{.{ .id = 1, .company_id = 1, .name = "ada" }}).execute();
    if (db.insert(FkPost).values(&.{.{ .id = 1, .user_id = 9, .title = "x" }}).execute()) |_| try #expect(false)
    else |_| {} // 没有 9 号用户
    try db.drop_tables();
}

// code-first 同步：同一张表的三个版本
const SyncA1 = query.table("sc_sync_a").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const SyncA2 = query.table("sc_sync_a")
    .fields(.{ .id = col.bigint().pk(), .title = col.text().renamed_from("name"), .note = col.text().nullable() });
const SyncA3 = query.table("sc_sync_a").fields(.{ .id = col.bigint().pk(), .title = col.bigint() });
const SyncS1 = query.Schema(.{SyncA1}, .{});
const SyncS2 = query.Schema(.{SyncA2}, .{});
const SyncS3 = query.Schema(.{SyncA3}, .{});

test "code-first 同步（对照 planSync / syncTables）：没有的表建出来、再比没事可做；改名的列 RENAME、新的可空列 ADD；类型变了、库里多的列只列出来" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const v1 = session(SyncS1, a, &conn);
    const created = try v1.sync_tables(.{});
    try #expect(created.statements.len == 1 and created.differences.len == 0);
    const again = try v1.plan_sync(.{});
    try #expect(again.statements.len == 0 and again.differences.len == 0);
    _ = try v1.insert(SyncA1).values(&.{.{ .id = 1, .name = "kept" }}).execute();
    const v2 = session(SyncS2, a, &conn);
    const p2 = try v2.sync_tables(.{});
    try #expect(p2.statements.len == 2
        and p2.differences.len == 0
        and p2.statements[0].sql.contains("RENAME COLUMN")
        and p2.statements[1].sql.contains("ADD COLUMN"));
    const row = (try v2.find(SyncA2, 1)).!;
    try #expect(row.title == "kept" and row.note == null); // 数据留着
    const p2b = try v2.plan_sync(.{});
    try #expect(p2b.statements.len == 0 and p2b.differences.len == 0);
    const v3 = session(SyncS3, a, &conn);
    const p3 = try v3.plan_sync(.{});
    try #expect(p3.statements.len == 0 and p3.differences.len == 2);
    try #expect(p3.differences[0].contains("sc_sync_a.title: type is")
        and p3.differences[1].contains("note: in the database but not in the entity"));
}

// 不在 Schema 里的实体（对照 ad-hoc entities）：照样能建表、查、写，只是没有关系
const AdHocLog = query.table("sc_adhoc_logs")
    .fields(.{ .id = col.bigint().pk(), .msg = col.text(), .level = col.int() });

test "不在 Schema 里的实体（对照 ad-hoc entities）也能建表、查、写，类型由列推出" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try db.create_table(AdHocLog);
    _ = try db.insert(AdHocLog)
        .values(&.{ .{ .id = 1, .msg = "a", .level = 1 }, .{ .id = 2, .msg = "b", .level = 3 } })
        .execute();
    const msgs = try db.from(AdHocLog).where(|l| => l.level > 1).select(|l| => l.msg).to_list();
    try #expect(msgs.len == 1 and msgs[0] == "b");
    try #expect(try db.from(AdHocLog).where(|l| => l.id == 1).set(.{ .level = 5 }) == 1);
    try #expect((try db.find(AdHocLog, 1)).!.level == 5);
}

test "参数的先后（对照 subqueries 的 SQL 文本）：CTE、in 子查询、外层的条件里都有外面的变量，按 SQL 文本的先后绑上" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db); // 帖子：1 a1（用户 1）、2 a2（用户 1）、3 b1（用户 2）
    const posts = query.Source(Post){};
    const min_id: i64 = 1;
    const wanted: []const u8 = "b1";
    const uid: i64 = 2;
    const later = try (posts.where(|p| => p.id > min_id)
        .select(|p| => .{ .user_id = p.user_id, .id = p.id })).cte(a, "later_posts");
    const ids = try db.query(later.where(|x| => x.user_id in db.from(Post)
        .where(|p| => p.title == wanted)
        .select(|p| => p.user_id)
        and x.user_id == uid)
        .select(|x| => x.id))
        .to_list();
    try #expect(ids.len == 1 and ids[0] == 3);
}

test "聚合整条查询时不带排序（对照 drops ordering when aggregating the whole query）：排序对聚合没有意义，PostgreSQL 还会报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    var spy = StmtSpy{};
    const ics = [_]query.Interceptor{&spy as query.Interceptor};
    const db = session(App, a, &conn, .{ .interceptors = ics[0..] });
    try seed(&db);
    try #expect((try db.from(Post).order_by(|p| => p.id).select(|p| => p.id).sum()).! == 6);
    try #expect(spy.last_sql.contains("sum(") and !spy.last_sql.contains("ORDER BY"));
    try #expect(try db.from(Post).order_by(|p| => p.id).count() == 3 and !spy.last_sql.contains("ORDER BY"));
}

test "按条件改、删的条件经过导航（对照 joins navigations in writes）：一段、两段多对一" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db); // ada 在公司里，写了 a1、a2；bob 没有公司，写了 b1
    try #expect(try db.from(Post).where(|p| => p.author.name == "bob").set(.{ .title = "changed" }) == 1);
    try #expect((try db.find(Post, 3)).!.title == "changed" and (try db.find(Post, 1)).!.title == "a1");
    const company = (try db.from(Company).order_by(|c| => c.id).select(|c| => c.name).first()).!;
    try #expect(try db.from(Post).where(|p| => p.author.company.name == company).delete() == 2);
    const left = try db.from(Post).select(|p| => p.id).to_list();
    try #expect(left.len == 1 and left[0] == 3);
}

// 同步补索引、外键、注释：旧版本什么都没有，新版本的子表多一列（带索引）、按标题的索引、引用父表的外键、注释
const SxCo = query.table("sc_sx_co").fields(.{ .id = col.bigint().pk(), .name = col.text() });
const SxItem1 = query.table("sc_sx_item")
    .fields(.{ .id = col.bigint().pk(), .co_id = col.bigint(), .title = col.text().length(40) });
const SxItem2 = query.table("sc_sx_item").comment("条目").indexes(&.{
    .{ .name = "sc_sx_item_title_idx", .columns = &.{"title"} },
    .{ .name = "sc_sx_item_rank_idx", .columns = &.{"rank_no"} },
}).fields(.{
    .id = col.bigint().pk(),
    .co_id = col.bigint(),
    .title = col.text().length(40).comment("标题"),
    .rank_no = col.int().nullable()
});
const SxOld = query.Schema(.{ SxCo, SxItem1 }, .{});
const SxNew = query.Schema(.{ SxCo, SxItem2 }, .{ .SxItem2 = .{ .co = query.one(SxCo, .{ .from = .co_id }) } });

test "code-first 同步：已有的表补上索引（含建在新列上的）、外键；注释对不上只列出来；从头建的再比没事" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const old = session(SxOld, a, &conn);
    old.drop_tables() catch {};
    try old.create_tables(.{});
    const now = session(SxNew, a, &conn);
    const plan = try now.sync_tables(.{ .foreign_keys = true });
    // 加列、两个索引；SQLite 不能给已有的表加外键，列进差异
    try #expect(plan.statements.len == 3
        and plan.statements[0].sql.contains("ADD COLUMN")
        and plan.statements[1].sql.contains("CREATE INDEX"));
    try #expect(plan.differences.len == 1
        and plan.differences[0].contains("FOREIGN KEY (\"co_id\")")
        and plan.differences[0].contains("rebuild the table"));
    const again = try now.plan_sync(.{ .foreign_keys = true });
    try #expect(again.statements.len == 0 and again.differences.len == 1);
    try #expect((try now.plan_sync(.{})).differences.len == 0); // 不要外键时不比外键
    try now.drop_tables();
    _ = try now.sync_tables(.{ .foreign_keys = true });
    const fresh = try now.plan_sync(.{ .foreign_keys = true });
    try #expect(fresh.statements.len == 0 and fresh.differences.len == 0);
    try now.drop_tables();
}

// 索引不写名字
const NxRow = query.table("sc_nx").indexes(&.{
    .{ .columns = &.{ "kind", "at_no" } },
    .{ .columns = &.{"kind"}, .unique = true },
    .{ .expressions = &.{"lower(kind)"} },
    .{ .columns = &.{ "kind", "at_no", "a_rather_long_column_name_here", "another_rather_long_one" } },
    .{ .name = "mine", .columns = &.{"at_no"} },
}).fields(.{
    .id = col.bigint().pk().auto(), .kind = col.text(), .at_no = col.int(), .a_rather_long_column_name_here = col.int(),
    .another_rather_long_one = col.int(),
});
const Nx = query.Schema(.{NxRow}, .{});

test "索引不写名字：自动取一个，长的、照表达式的带上哈希；再同步认得出已经有了" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(Nx, a, &conn);
    _ = try db.sync_tables(.{});
    const names = try db.sql_query(
        "SELECT name FROM sqlite_master WHERE type = 'index' ORDER BY name",
        .{},
        []const u8
    );
    try #expect(names.len == 5
        and names[0].starts_with("ix_sc_nx_")
        and names[0].len == 17
        and names[1] == "ix_sc_nx_kind_at_no");
    try #expect(names[2].starts_with("ix_sc_nx_kind_at_no_a_rather_long_column_name_he") and names[2].len == 57);
    try #expect(names[3] == "mine" and names[4] == "ux_sc_nx_kind");
    try #expect((try db.plan_sync(.{})).statements.len == 0);
}

// 库里的默认值：可空的字段是 null 时不写，库里填
const DvRow = query.table("sc_dv").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .state = col.text().length(20).nullable().db_default("'draft'"),
    .score = col.int().nullable().db_default("7"),
    .note = col.text().nullable(),
});

test "插入时库里的默认值生效（对照 inserts rows grouped by the columns they set）：null 的字段用默认值，没有默认值的照常是 NULL；upsert、return_entity 一样" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    db.drop_table(DvRow) catch {};
    try db.create_table(DvRow);
    const rows = [_]DvRow{
        .{ .id = 0, .title = "a", .state = null, .score = null, .note = null },
        .{ .id = 0, .title = "b", .state = null, .score = null, .note = "n" },
        .{ .id = 0, .title = "c", .state = "open", .score = null, .note = null },
        .{ .id = 0, .title = "d", .state = null, .score = 1, .note = null },
    };
    const stmts = try query.insert_stmts(DvRow, a, sqlite_dialect, &rows); // SQLite 的 VALUES 里没有 DEFAULT：a、b 一条，c、d 各一条
    try #expect(stmts.len == 3
        and stmts[0].params.len == 3
        and !stmts[0].sql.contains("state")
        and stmts[1].sql.contains("state")
        and !stmts[1].sql.contains("score"));
    try #expect(try db.insert(DvRow).values(&rows).execute() == 4);
    const got = try db.from(DvRow).order_by(|x| => x.id).to_list();
    try #expect(got.len == 4
        and got[0].title == "a"
        and got[0].state.! == "draft"
        and got[0].score.! == 7
        and got[0].note == null
        and got[1].note.! == "n");
    try #expect(got[2].state.! == "open"
        and got[2].score.! == 7
        and got[3].title == "d"
        and got[3].state.! == "draft"
        and got[3].score.! == 1);
    const one = try db.insert(DvRow)
        .value(.{ .id = 0, .title = "e", .state = null, .score = null, .note = null })
        .return_entity();
    try #expect(one.id > 0 and one.state.! == "draft" and one.score.! == 7);
    _ = try db.insert(DvRow)
        .value(.{ .id = one.id, .title = "e2", .state = null, .score = 3, .note = null })
        .on_conflict(.{})
        .execute();
    const again = (try db.find(DvRow, one.id)).!;
    try #expect(again.title == "e2" and again.state.! == "draft" and again.score.! == 3);
    try db.drop_table(DvRow);
}

test "存下来的会话查询接着写链：条件、投影、导航、修饰、写都行，存的那条不变；嵌套投影的链不当派生表" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    try seed(&db);
    const shown = db.from(Post).where(|p| => p.published); // a1、b1
    try #expect(try shown.count() == 2);
    const more = try shown.where(|p| => p.title.starts_with("b")).to_list();
    try #expect(more.len == 1 and more[0].title == "b1");
    const who = try shown.where(|p| => p.author.company.name == "acme")
        .select(|p| => .{ .title = p.title, .who = p.author.name })
        .to_list();
    try #expect(who.len == 1 and who[0].title == "a1" and who[0].who.! == "ada");
    const last = shown.order_by_desc(|p| => p.id).take(1);
    try #expect((try last.to_list()).len == 1 and (try last.first()).!.title == "b1");
    try #expect(try shown.count() == 2 and (try shown.to_list()).len == 2); // 存的那条没变
    // 先取前两条再筛：take 在里面那层
    const two = db.from(Post).order_by(|p| => p.id).take(2);
    try #expect((try two.where(|p| => p.title.starts_with("b")).to_list()).len == 0);
    const per = try two.group_by(|p| => p.user_id).select(|g| => .{ .who = g.key, .n = g.count() }).to_list();
    try #expect(per.len == 1 and per[0].who == 1 and per[0].n == 2);
    // 投影过的：按投影的字段接着筛
    const slim = db.from(User).select(|u| => .{ .id = u.id, .nick = u.name });
    try #expect((try slim.where(|x| => x.nick == "ada").to_list()).len == 1 and (try slim.to_list()).len == 2);
    const nested = db.from(User)
        .order_by(|u| => u.id)
        .select(|u| => .{ .name = u.name, .titles = u.posts.select(|p| => p.title) });
    const rows = try nested.to_list();
    try #expect(rows.len == 2 and rows[0].titles.items.len == 2 and rows[1].titles.items.len == 1);
    try #expect((try nested.take(1).to_list()).len == 1 and (try nested.where_key(2).to_list())[0].name == "bob");
}

const TfUser = query.table("tf_users")
    .fields(.{ .id = col.bigint().pk().auto(), .name = col.text().length(40) });

/// 自己写的方言函数：只有 PostgreSQL 有写法
@query.SqlFn(.{ .postgres = "MD5($1)" })
fn md5(s: []const u8) []const u8 {
    _ = s;
    #panic("only in a query");
}

test "文字函数：标准库的字符串方法和 query.text（对照 runs string functions、likes ignoring case、uses dialect functions）；正则和自写的方言函数没有写法的方言报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(App, a, &conn);
    db.drop_table(TfUser) catch {};
    try db.create_table(TfUser);
    _ = try db.insert(TfUser)
        .values(&.{ .{ .id = 0, .name = "alice" }, .{ .id = 0, .name = "bob" }, .{ .id = 0, .name = "carol" } })
        .execute();
    const w = "CA";
    const row = (try db.from(TfUser).where(|u| => u.name == "alice").select(|u| => .{
        .left = u.name.pad_start(a, 7, '*'),
        .right = u.name.pad_end(a, 7, '-'),
        .long = u.name.pad_start(a, 3, '*'),
        .swapped = u.name.replace(a, "ali", "ALI"),
        .twice = u.name.repeat(a, 2),
        .at = u.name.index_of("ice"),
        .missing = u.name.index_of("zzz"),
        .before = u.name.compare("bob"),
        .same = u.name.compare("alice"),
        .head = text.left(u.name, 2),
        .tail = text.right(u.name, 3),
        .all = text.right(u.name, 100),
    }).first()).!;
    try #expect(row.left == "**alice"
        and row.right == "alice--"
        and row.long == "alice"
        and row.swapped == "ALIce"
        and row.twice == "alicealice");
    try #expect(row.at.! == 2
        and row.missing == null
        and row.before == -1
        and row.same == 0
        and row.head == "al"
        and row.tail == "ice"
        and row.all == "alice");
    const loose = try db.from(TfUser)
        .where(|u| => text.contains_nocase(u.name, w) or text.starts_with_nocase(u.name, "BO"))
        .order_by(|u| => u.name)
        .select(|u| => u.name)
        .to_list();
    try #expect(loose.len == 2 and loose[0] == "bob" and loose[1] == "carol");
    try #expect((try db.from(TfUser)
        .where(|u| => text.ends_with_nocase(u.name, "ICE") and !text.contains_nocase(u.name, "%"))
        .to_list()).len == 1);
    try #expect_error(error.unsupported, db.from(TfUser).where(|u| => text.matches(u.name, "^a")).to_list());
    try #expect_error(error.unsupported, db.from(TfUser).where(|u| => md5(u.name) == "x").to_list());
    try db.drop_table(TfUser);
}
