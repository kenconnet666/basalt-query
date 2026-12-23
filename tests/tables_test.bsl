//*
运行时换表名、schema（query/sql/tables.bsl）；查询当别的查询的一部分时，运行时才定的修饰（按键筛、去重、开关、IN 子查询、UNION）都带着。
对应 easy-query 的 asTable / asSchema / asTableLink / asTableSegment，easy-query-ts 的 adhoc.test.ts、tenant.test.ts。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col};
import query.text;

const TbPost = query.Entity(query.table("tb_posts")
    .indexes(&.{.{ .name = "tb_posts_user", .columns = &.{"user_id"} }})
    .fields(.{
        .id = col.bigint().pk(),
        .user_id = col.bigint(),
        .title = col.text(),
        .gone = col.boolean().soft_delete()
    }));
const TbUser = query.Entity(query.table("tb_users").fields(.{ .id = col.bigint().pk(), .name = col.text() }));
const TbApp = query.Schema(.{ TbUser, TbPost }, .{
    .TbUser = .{ .posts = query.many(TbPost, .{ .to = .user_id }) },
    .TbPost = .{ .user = query.one(TbUser, .{ .from = .user_id }) },
});

const posts_24 = [_]TbPost{
    .{ .id = 1, .user_id = 1, .title = "new a", .gone = false },
    .{ .id = 2, .user_id = 1, .title = "new b", .gone = false },
    .{ .id = 3, .user_id = 2, .title = "new c", .gone = false }
};

fn tables_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(TbApp, a, &conn, .{});
    const db24 = db.with_table(TbPost, .{ .name = "tb_posts_24" });
    db24.drop_table(TbPost) catch {};
    db.drop_tables() catch {};
    try db.create_tables(.{ .foreign_keys = true });
    try db24.create_table(TbPost); // 建到换过的表上，索引名跟着换（tb_posts_24_user）
    const synced = try db24.plan_sync(.{});
    try #expect(synced.statements.len == 0 and synced.differences.len == 0);

    // 写：插入、改、删都落在换过的表上，原来的表不动
    _ = try db.insert(TbUser).values(&.{ .{ .id = 1, .name = "ada" }, .{ .id = 2, .name = "bob" } }).execute();
    _ = try db.insert(TbPost).values(&.{.{ .id = 1, .user_id = 2, .title = "old", .gone = false }}).execute();
    _ = try db24.insert(TbPost).values(&posts_24).execute();
    try #expect(try db.from(TbPost).count() == 1 and try db24.from(TbPost).count() == 3);
    _ = try db24.insert(TbPost)
        .value(.{ .id = 3, .user_id = 2, .title = "new c2", .gone = false })
        .on_conflict(.{})
        .execute();
    _ = try db24.update(TbPost).entity(.{ .id = 2, .user_id = 1, .title = "new b2", .gone = false }).execute();
    _ = try db24.from(TbPost).where(|p| => p.id == 1).select(|p| => .{ .title = "new a2" }).update();
    try #expect((try db24.find(TbPost, 1)).!.title == "new a2"
        and (try db24.find(TbPost, 2)).!.title == "new b2"
        and (try db24.find(TbPost, 3)).!.title == "new c2");
    try #expect((try db.find(TbPost, 1)).!.title == "old");

    // 导航、相关子查询、嵌套投影：会话上换的都算
    const names = try db24.from(TbPost).order_by(|p| => p.id).select(|p| => p.user.name).to_list();
    try #expect(names.len == 3 and names[0].! == "ada" and names[2].! == "bob");
    const counts = try db24.from(TbUser)
        .order_by(|u| => u.id)
        .select(|u| => .{ .n = u.posts.count(), .posts = u.posts.order_by(|p| => p.id).select(|p| => p.title) })
        .to_list();
    try #expect(counts[0].n == 2
        and counts[0].posts.items.len == 2
        and counts[0].posts.items[1] == "new b2"
        and counts[1].n == 1);
    try #expect((try db.from(TbUser).where(|u| => u.posts.any()).count()) == 1); // 原来的会话不受影响

    // 只换一处引用：同一个实体的两张表连在一起
    const pairs = try db.from(TbPost)
        .join(db.from(TbPost).as_table("tb_posts_24"), |o, n| => o.user_id == n.user_id)
        .select(|o, n| => .{ .old = o.title, .new = n.title })
        .to_list();
    try #expect(pairs.len == 1 and pairs[0].old == "old" and pairs[0].new == "new c2");
    try #expect(try db24.from(TbPost).as_table("tb_posts").count() == 1); // 引用处换的压过会话上换的
    const by_user = try db.from(TbPost)
        .as_table("tb_posts_24")
        .group_by(|p| => p.user_id)
        .order_by(|g| => g.key)
        .select(|g| => .{ .user = g.key, .n = g.count() })
        .to_list();
    try #expect(by_user.len == 2 and by_user[0].n == 2);
    const pg = try db.from(TbPost).as_table("tb_posts_24").order_by(|p| => p.id).select(|p| => p.id).page(2, 2);
    try #expect(pg.total == 3 and pg.rows.len == 1 and pg.rows[0] == 3);

    // 逻辑删除、事务里锁行也落在换过的表上
    _ = try db24.delete(TbPost).entity(posts_24[2]).execute();
    try #expect(try db24.from(TbPost).count() == 2
        and try db24.from(TbPost).with_deleted().count() == 3
        and try db.from(TbPost).count() == 1);
    var tx = try db24.begin(.{});
    defer tx.rollback();
    try #expect(try tx.lock(TbPost, 2));
    try #expect(!try tx.lock(TbPost, 99));
    try tx.commit();
}

test "换表名：会话上（查询、导航、写入、建表、锁行）和一处引用上" for d in dbs {
    switch (d) {
        .sqlite => try tables_case(Sqlite),
        .postgres => try tables_case(Postgres),
        .mysql => try tables_case(Mysql),
    }
}

const ScPost = query.Entity(query.table("sc_posts")
    .indexes(&.{.{ .name = "sc_posts_user", .columns = &.{"user_id"} }})
    .fields(.{ .id = col.bigint().pk(), .user_id = col.bigint(), .title = col.text() }));
const ScUser = query.Entity(query.table("sc_users").fields(.{ .id = col.bigint().pk(), .name = col.text() }));
const ScApp = query.Schema(.{ ScUser, ScPost }, .{ .ScPost = .{ .user = query.one(ScUser, .{ .from = .user_id }) } });

fn schema_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    // MySQL 的 schema 就是库，测试的账号只有一个库：写全名也要能跑
    const schema = comptime if (D.kind == .mysql) "basalt" else "eq_archive";
    if (comptime D.kind == .sqlite) try D.setup(&conn, "attach ':memory:' as eq_archive");
    if (comptime D.kind == .postgres) try D.setup(&conn, "create schema if not exists eq_archive");
    const db = D.session(ScApp, a, &conn, .{}).in_schema(schema);
    db.drop_tables() catch {};
    try db.create_tables(.{ .foreign_keys = true });
    _ = try db.insert(ScUser).values(&.{.{ .id = 1, .name = "ada" }}).execute();
    _ = try db.insert(ScPost)
        .values(&.{ .{ .id = 1, .user_id = 1, .title = "a" }, .{ .id = 2, .user_id = 1, .title = "b" } })
        .execute();
    _ = try db.insert(ScPost).value(.{ .id = 2, .user_id = 1, .title = "b2" }).on_conflict(.{}).execute();
    _ = try db.from(ScPost).where(|p| => p.user.name == "ada" and p.id == 1).delete();
    const rows = try db.from(ScPost).select(|p| => .{ .title = p.title, .by = p.user.name }).to_list();
    try #expect(rows.len == 1 and rows[0].title == "b2" and rows[0].by.! == "ada");
    if (db.plan_sync(.{})) |_| try #expect(false) else |e| try #expect(e == error.sync_in_another_schema);
}

test "换 schema：建表（索引、外键）、写入、upsert、导航" for d in dbs {
    switch (d) {
        .sqlite => try schema_case(Sqlite),
        .postgres => try schema_case(Postgres),
        .mysql => try schema_case(Mysql),
    }
}

test "换表名的 SQL：全部的 schema 再单独换一张、@链接、别名后面的提示、名字里带 schema" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = Sqlite.open(testing.allocator()).!;
    defer conn.close();
    const db = Sqlite.session(TbApp, arena.allocator(), &conn, .{});
    const some = db.in_schema("archive").with_table(TbUser, .{ .schema = "hot" });
    const nav = try some.from(TbPost).select(|p| => p.user.name).to_sql();
    try #expect(nav.sql.contains("FROM \"archive\".\"tb_posts\" t0 LEFT JOIN \"hot\".\"tb_users\" t1"));
    const far = db.with_table(TbPost, .{ .link = "remote_db" });
    const linked = try far.from(TbUser).select(|u| => .{ .n = u.posts.count() }).to_sql();
    try #expect(linked.sql.contains("FROM \"tb_posts\"@remote_db t1") and linked.sql.contains("FROM \"tb_users\" t0"));
    const bad = db.table_link("bad link");
    if (bad.from(TbUser).to_sql()) |_| try #expect(false) else |e| try #expect(e == error.unsupported);
    const hinted = try db.from(TbUser)
        .table_hint("INDEXED BY i1")
        .join(query.Source(TbPost){}.table_hint("NOT INDEXED"), |u, p| => u.id == p.user_id)
        .select(|u, p| => u.name)
        .to_sql();
    try #expect(hinted.sql.contains("FROM \"tb_users\" t0 INDEXED BY i1 INNER JOIN \"tb_posts\" t1 NOT INDEXED ON"));
    const dotted = try db.from(TbUser).as_table("audit.people").select(|u| => u.id).to_sql();
    try #expect(dotted.sql.contains("FROM \"audit\".\"people\" t0"));
}

fn parts_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists pt_posts; drop table if exists pt_nodes; create table pt_posts(id bigint primary key, user_id bigint not null, title varchar(40) not null, gone boolean not null); create table pt_nodes(id bigint primary key, parent_id bigint)"
    );
    const db = D.session(query.NoSchema, a, &conn, .{});
    _ = try db.insert(PtPost)
        .values(&.{
            .{ .id = 1, .user_id = 1, .title = "x", .gone = false },
            .{ .id = 2, .user_id = 1, .title = "x", .gone = false },
            .{ .id = 3, .user_id = 2, .title = "y", .gone = true }
        })
        .execute();
    _ = try db.insert(PtNode)
        .values(&.{
            .{ .id = 1, .parent_id = null },
            .{ .id = 2, .parent_id = 1 },
            .{ .id = 3, .parent_id = 2 },
            .{ .id = 4, .parent_id = null }
        })
        .execute();

    // 树、按键筛以后再聚合、再查
    try #expect(try db.from(PtNode).select(|n| => n.id).descendants_of(.id, .parent_id, 1 as i64).count() == 3);
    const two = db.from(PtPost).select(|p| => .{ .id = p.id, .title = p.title }).where_keys(&.{ 1, 2 });
    try #expect(try two.count() == 2);
    try #expect((try two.where(|t| => t.id > 1).select(|t| => t.id).to_list()).len == 1);
    // 去重的当源：DISTINCT 还在
    const titles = db.from(PtPost).select(|p| => .{ .title = p.title }).distinct_rows();
    try #expect((try titles.where(|t| => t.title == "x").select(|t| => t.title).to_list()).len == 1);
    // 内层自己的开关：回收站里的只在内层读出来
    const all = db.from(PtPost).select(|p| => .{ .id = p.id }).with_deleted();
    try #expect((try all.where(|t| => t.id > 0).select(|t| => t.id).to_list()).len == 3);
    const ids = db.from(PtPost).select(|p| => p.id).with_deleted();
    try #expect(try db.from(PtPost).where(|p| => p.id in ids).count() == 2); // 外层照常不要删了的
    // UNION：总数、有没有、聚合算上后面接的
    const one = db.from(PtPost).where(|p| => p.id == 1).select(|p| => p.id);
    const both = one.union_all(db.from(PtPost).where(|p| => p.id == 2).select(|p| => p.id));
    const pg = try both.page(1, 10);
    try #expect(pg.total == 2 and pg.rows.len == 2);
    try #expect(try both.count() == 2 and (try both.sum()).! == 3);
    try #expect((try both.skip(1).take(5).to_list()).len == 1);
    if (one.take(1).union_all(one).to_list()) |_| try #expect(false)
    else |e| try #expect(e == error.union_member_ordered);
    const none = db.from(PtPost).where(|p| => p.id == 99).select(|p| => p.id);
    try #expect(try none.union_all(one).any());
    // UNION 起了名字当源
    const u = try db.from(PtPost)
        .where(|p| => p.id == 1)
        .select(|p| => .{ .id = p.id })
        .union_all(db.from(PtPost).where(|p| => p.id == 2).select(|p| => .{ .id = p.id }))
        .cte("u");
    try #expect((try db.query(u.where(|t| => t.id > 0).select(|t| => t.id)).to_list()).len == 2);
}

const PtPost = query.Entity(query.table("pt_posts")
    .fields(.{
        .id = col.bigint().pk(),
        .user_id = col.bigint(),
        .title = col.text(),
        .gone = col.boolean().soft_delete()
    }));
const PtNode = query.Entity(query.table("pt_nodes")
    .fields(.{ .id = col.bigint().pk(), .parent_id = col.bigint().nullable() }));

test "查询当别的查询的一部分：树、按键筛、去重、自己的开关、UNION 都带着" for d in dbs {
    switch (d) {
        .sqlite => try parts_case(Sqlite),
        .postgres => try parts_case(Postgres),
        .mysql => try parts_case(Mysql),
    }
}

const FrUser = query.Entity(query.table("fr_users").fields(.{ .id = col.bigint().pk(), .name = col.text() }));
const FrPost = query.Entity(query.table("fr_posts")
    .fields(.{
        .id = col.bigint().pk(),
        .author = col.text(),
        .score = col.bigint(),
        .gone = col.boolean().soft_delete()
    }));

// 对应 easy-query 的 expression().exists(子查询引用外层的行)：两张表之间没有声明关系
fn free_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists fr_users; drop table if exists fr_posts; drop table if exists fr_posts_old; create table fr_users(id bigint primary key, name varchar(40) not null); create table fr_posts(id bigint primary key, author varchar(40) not null, score bigint not null, gone boolean not null); create table fr_posts_old(id bigint primary key, author varchar(40) not null, score bigint not null, gone boolean not null)"
    );
    const db = D.session(query.NoSchema, a, &conn, .{});
    _ = try db.insert(FrUser)
        .values(&.{ .{ .id = 1, .name = "ada" }, .{ .id = 2, .name = "bob" }, .{ .id = 3, .name = "eve" } })
        .execute();
    _ = try db.insert(FrPost)
        .values(&.{
            .{ .id = 1, .author = "ada", .score = 5, .gone = false },
            .{ .id = 2, .author = "ada", .score = 9, .gone = false },
            .{ .id = 3, .author = "bob", .score = 1, .gone = true }
        })
        .execute();
    const old = db.with_table(FrPost, .{ .name = "fr_posts_old" });
    _ = try old.insert(FrPost).values(&.{.{ .id = 9, .author = "eve", .score = 7, .gone = false }}).execute();

    const posts = db.from(FrPost);
    const min: i64 = 6;
    const has = try db.from(FrUser)
        .where(|u| => posts.any(|p| => p.author == u.name and p.score > min))
        .select(|u| => u.name)
        .to_list();
    try #expect(has.len == 1 and has[0] == "ada");
    const none = try db.from(FrUser)
        .where(|u| => !posts.any(|p| => p.author == u.name))
        .order_by(|u| => u.id)
        .select(|u| => u.name)
        .to_list();
    try #expect(none.len == 2 and none[0] == "bob"); // bob 的那条逻辑删除了：拦截器的条件照加
    try #expect(try db.from(FrUser)
        .where(|u| => posts.skipping("softDelete").any(|p| => p.author == u.name))
        .count() == 2);
    try #expect(try db.from(FrUser).where(|u| => posts.all(|p| => p.author != u.name or p.score > 4)).count() == 3);
    // select 里：个数、聚合、取一个值
    const rows = try db.from(FrUser)
        .order_by(|u| => u.id)
        .select(|u| => .{
            .n = posts.count(|p| => p.author == u.name),
            .top = posts.where(|p| => p.author == u.name).order_by_desc(|p| => p.score).select(|p| => p.score).first()
        })
        .to_list();
    try #expect(rows[0].n == 2 and rows[0].top.! == 9 and rows[1].n == 0 and rows[1].top == null);
    const total = try db.from(FrUser)
        .where(|u| => u.id == 1)
        .select(|u| => .{ .sum = posts.sum(|p| => p.score) })
        .to_list();
    try #expect(total[0].sum.! == 14);
    // 先筛再聚合：条件进子查询的 WHERE（不用声明关系）；几个 where 接着写、count / any 也行
    const filtered = try db.from(FrUser).order_by(|u| => u.id).select(|u| => .{
        .sum = posts.where(|p| => p.author == u.name).sum(|p| => p.score),
        .high = posts.where(|p| => p.author == u.name).where(|p| => p.score > min).count(),
    }).to_list();
    try #expect(filtered[0].sum.! == 14
        and filtered[0].high == 1
        and filtered[1].sum == null
        and filtered[1].high == 0);
    try #expect(try db.from(FrUser)
        .where(|u| => posts.where(|p| => p.author == u.name).any(|q| => q.score > min))
        .count() == 1);
    try #expect(try db.from(FrUser)
        .where(|u| => (posts.where(|p| => p.author == u.name).max(|p| => p.score) ?? 0) > 5)
        .count() == 1);
    // 换过名的源放进子查询也算；按条件删、改同样
    const archived = db.from(FrPost).as_table("fr_posts_old");
    const from_old = try db.from(FrUser)
        .where(|u| => archived.any(|p| => p.author == u.name))
        .select(|u| => u.name)
        .to_list();
    try #expect(from_old.len == 1 and from_old[0] == "eve");
    try #expect(try db.from(FrUser).where(|u| => archived.any(|p| => p.author == u.name)).delete() == 1);
    try #expect(try db.from(FrUser).count() == 2);
}

test "不靠关系的子查询：any / all / count / 聚合 / 取一个值引用外层的行" for d in dbs {
    switch (d) {
        .sqlite => try free_case(Sqlite),
        .postgres => try free_case(Postgres),
        .mysql => try free_case(Mysql),
    }
}

const IsPost = query.Entity(query.table("is_posts")
    .fields(.{
        .id = col.bigint().pk(),
        .tenant = col.bigint(),
        .title = col.text(),
        .score = col.bigint().nullable()
    }));
const IsOld = query.Entity(query.table("is_old")
    .fields(.{ .id = col.bigint().pk(), .tenant = col.bigint(), .title = col.text(), .best = col.bigint() }));

// 对应 easy-query 的 InsertSelect：queryable.select(…).into
fn insert_select_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists is_posts; drop table if exists is_old; create table is_posts(id bigint primary key, tenant bigint not null, title varchar(40) not null, score bigint); create table is_old(id bigint primary key, tenant bigint not null, title varchar(40) not null, best bigint not null)"
    );
    const db = D.session(query.NoSchema, a, &conn, .{});
    _ = try db.insert(IsPost)
        .values(&.{
            .{ .id = 1, .tenant = 7, .title = "a", .score = 5 },
            .{ .id = 2, .tenant = 7, .title = "b", .score = null },
            .{ .id = 3, .tenant = 8, .title = "c", .score = 1 }
        })
        .execute();
    const from: i64 = 2;
    const n = try db.from(IsPost)
        .where(|p| => p.id >= from)
        .select(|p| => .{ .id = p.id + 10, .title = p.title, .best = p.score ?? 0, .tenant = p.tenant })
        .insert_into(IsOld);
    try #expect(n == 2);
    const rows = try db.from(IsOld).order_by(|o| => o.id).to_list();
    try #expect(rows.len == 2
        and rows[0].id == 12
        and rows[0].best == 0
        and rows[0].title == "b"
        and rows[1].tenant == 8);
    // 分组以后插；拦截器补的列也写进去（查询没选 tenant），读的那边也只读得到这个租户的
    var tenant = query.Tenant{ .field = "tenant", .value = .{ .int = 7 } };
    const mine = D.session(query.NoSchema, a, &conn, .{ .interceptors = &.{&tenant as query.Interceptor} });
    try #expect(try mine.from(IsPost)
        .select(|p| => .{ .id = p.id + 100, .title = p.title, .best = p.score ?? 0 })
        .insert_into(IsOld) == 2);
    const got = try db.from(IsOld).where(|o| => o.id > 100).order_by(|o| => o.id).to_list();
    try #expect(got.len == 2 and got[0].tenant == 7 and got[1].tenant == 7 and got[0].best == 5);
    // 选了别的租户的值也以拦截器为准
    try #expect(try mine.from(IsPost)
        .where(|p| => p.id == 1)
        .select(|p| => .{ .id = p.id + 200, .title = p.title, .best = p.id, .tenant = p.tenant + 1 })
        .insert_into(IsOld) == 1);
    try #expect((try db.find(IsOld, 201)).!.tenant == 7);
}

test "INSERT … SELECT：表达式、参数、拦截器补的列" for d in dbs {
    switch (d) {
        .sqlite => try insert_select_case(Sqlite),
        .postgres => try insert_select_case(Postgres),
        .mysql => try insert_select_case(Mysql),
    }
}

// 对应 easy-query-ts 的 relation-on.test.ts：逗号分隔列两边都能查、能数、能拼成对象树
const CsReader = query.Entity(query.table("cs_readers")
    .fields(.{ .id = col.bigint().pk(), .name = col.text(), .book_ids = col.text() }));
const CsBook = query.Entity(query.table("cs_books").fields(.{ .id = col.bigint().pk(), .title = col.text() }));

fn reads(r: CsReader, b: CsBook) bool {
    return text.csv_has(r.book_ids, b.id);
}

fn read_by(b: CsBook, r: CsReader) bool {
    return reads(r, b);
}

const CsApp = query.Schema(.{ CsReader, CsBook }, .{
    .CsReader = .{ .books = query.many_on(CsBook, reads) },
    .CsBook = .{ .readers = query.many_on(CsReader, read_by) },
});

fn csv_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    try D.setup(
        &conn,
        "drop table if exists cs_readers; drop table if exists cs_books; create table cs_readers(id bigint primary key, name varchar(40) not null, book_ids varchar(40) not null); create table cs_books(id bigint primary key, title varchar(40) not null)"
    );
    const db = D.session(CsApp, a, &conn, .{});
    _ = try db.insert(CsReader)
        .values(&.{
            .{ .id = 1, .name = "ann", .book_ids = "1,3" },
            .{ .id = 2, .name = "ben", .book_ids = "2" },
            .{ .id = 3, .name = "cat", .book_ids = "" }
        })
        .execute();
    _ = try db.insert(CsBook)
        .values(&.{
            .{ .id = 1, .title = "b1" },
            .{ .id = 2, .title = "b2" },
            .{ .id = 3, .title = "b3" },
            .{ .id = 13, .title = "b13" }
        })
        .execute();
    const rows = try db.from(CsReader)
        .order_by(|r| => r.id)
        .select(|r| => .{
            .name = r.name,
            .n = r.books.count(),
            .titles = r.books.order_by(|b| => b.id).select(|b| => b.title)
        })
        .to_list();
    try #expect(rows.len == 3 and rows[0].n == 2 and rows[1].n == 1 and rows[2].n == 0);
    try #expect(rows[0].titles.items.len == 2
        and rows[0].titles.items[0] == "b1"
        and rows[0].titles.items[1] == "b3"
        and rows[1].titles.items[0] == "b2"
        and rows[2].titles.items.len == 0);
    const popular = try db.from(CsBook)
        .where(|b| => b.readers.any(|r| => r.name == "ann"))
        .order_by(|b| => b.id)
        .select(|b| => b.title)
        .to_list();
    try #expect(popular.len == 2 and popular[0] == "b1" and popular[1] == "b3"); // 13 不算有 3
}

test "关系的条件任意（逗号分隔列）：能查、能数、能做嵌套投影" for d in dbs {
    switch (d) {
        .sqlite => try csv_case(Sqlite),
        .postgres => try csv_case(Postgres),
        .mysql => try csv_case(Mysql),
    }
}
