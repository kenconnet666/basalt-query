//*
对照 Java 版 mysql8/M8SaveTest：一个根带着一对一、一对多（下面再一对一）、多对多。Java 靠跟踪比出改了什么、整棵树一次存；
这里一层一条 save（子行的列表写出来，没写进去的不动），多对多用 save_links，几条放在一个事务里。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col};

const Root = query.Entity(query.table("js_root").fields(.{
    .id = col.text().length(32).pk(),
    .name = col.text().length(50),
    .code = col.text().length(50)
}));
const One = query.Entity(query.table("js_root_one").fields(.{
    .id = col.text().length(32).pk(),
    .root_id = col.text().length(32),
    .name = col.text().length(50)
}));
const Many = query.Entity(query.table("js_root_many").fields(.{
    .id = col.int().pk().auto(),
    .root_id = col.text().length(32),
    .name = col.text().length(50)
}));
const ManyOne = query.Entity(query.table("js_root_many_one").fields(.{
    .id = col.int().pk().auto(),
    .many_id = col.int(),
    .name = col.text().length(50)
}));
const Tag = query.Entity(query.table("js_tag")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50) }));
const RootTag = query.Entity(query.table("js_root_tag").fields(.{
    .id = col.int().pk().auto(),
    .root_id = col.text().length(32),
    .tag_id = col.text().length(32)
}));

const Trees = query.Schema(.{ Root, One, Many, ManyOne, Tag, RootTag }, .{
    .Root = .{
        .one = query.one(One, .{ .to = .root_id }),
        .many = query.many(Many, .{ .to = .root_id }),
        .tags = query.many_to_many(Tag, .{ .through = RootTag, .through_from = .root_id, .through_to = .tag_id }),
        .links = query.many(RootTag, .{ .to = .root_id })
    },
    .Many = .{ .one = query.one(ManyOne, .{ .to = .many_id }) },
});

const root = Root{ .id = "r1", .name = "rootname", .code = "rootcode" };

fn seed(db: *const $S) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    _ = try db.insert(Tag)
        .values(&.{ .{ .id = "t1", .name = "一" }, .{ .id = "t2", .name = "二" }, .{ .id = "t3", .name = "三" } })
        .execute();
    _ = try db.insert(Root).values(&.{.{ .id = "r2", .name = "别的", .code = "x" }}).execute();
    var tx = try db.begin(.{});
    defer tx.rollback();
    const s = tx.session;
    const first = try s.save(
        Root,
        root,
        .many,
        &.{ .{ .id = 0, .root_id = "", .name = "m1" }, .{ .id = 0, .root_id = "", .name = "m2" } },
        .{}
    );
    _ = try s.save_children(Root, "r1", .one, &.{.{ .id = "o1", .root_id = "", .name = "only" }}, .{});
    _ = try s.save(Many, first.children[0], .one, &.{.{ .id = 0, .many_id = 0, .name = "m1-one" }}, .{});
    const l = try s.save_links(Root, "r1", .tags, &.{ "t1", "t2" }, .{});
    try #expect(l.added == 2 and l.removed == 0);
    _ = try s.save_links(Root, "r2", .tags, &.{"t2"}, .{});
    try tx.commit();
}

fn many_names(db: *const $S) ![][]const u8 {
    return db.from(Many).where(|m| => m.root_id == "r1").order_by(|m| => m.name).select(|m| => m.name).to_list();
}

fn tag_names(db: *const $S, id: []const u8) ![]const u8 {
    return (try db.from(Root).where(|r| => r.id == id)
        .select(|r| => r.tags.order_by(|t| => t.id).join_text(|t| => t.id, ","))
        .to_list())[0] ?? "";
}

// testOne2Many1 … 6：留一行改一行、去掉的删掉、新的插进去；新的子行下面再带一行
fn one_to_many(db: *const $S) !void {
    const rows = try db.from(Many).where(|m| => m.root_id == "r1").order_by(|m| => m.id).to_list();
    const fresh = Many{ .id = 0, .root_id = "", .name = "n2" };
    var tx = try db.begin(.{});
    defer tx.rollback();
    const saved = try tx.session.save(
        Root,
        .{ .id = "r1", .name = "namenew2", .code = "rootcode" },
        .many,
        &.{ rows[0], fresh },
        .{ .removed = .delete }
    );
    try #expect(saved.children.len == 2 and saved.children[0].id == rows[0].id and saved.children[1].id > rows[1].id);
    const below = try tx.session.save_children(
        Many,
        saved.children[1].id,
        .one,
        &.{.{ .id = 0, .many_id = 0, .name = "n2-one" }},
        .{}
    );
    try #expect(below[0].many_id == saved.children[1].id);
    try tx.commit();
    const names = try many_names(db);
    try #expect(names.len == 2 and names[0] == "m1" and names[1] == "n2");
    try #expect((try db.find(Root, "r1")).!.name == "namenew2");
    const tree = try db.from(Root).where(|r| => r.id == "r1").select(|r| => .{
        .name = r.name,
        .one = r.one.name,
        .many = r.many.order_by(|m| => m.id).select(|m| => .{ .name = m.name, .one = m.one.name })
    }).to_list();
    try #expect(tree[0].one.! == "only" and tree[0].many.items.len == 2 and tree[0].many.items[1].one.! == "n2-one");
    // 同一个键给了两行：报错，什么也没改
    try #expect_error(
        error.duplicate_save_key,
        db.save_children(Root, "r1", .many, &.{ rows[0], rows[0] }, .{ .removed = .delete })
    );
    try #expect((try many_names(db)).len == 2);
}

// M8Save2Test：几个根一起存；子行换父行（默认不许，写了 adopt 才改归过来）；列表没给就是不存它，给空的看 removed
fn moves(db: *const $S) !void {
    var tx = try db.begin(.{});
    defer tx.rollback();
    const s = tx.session;
    var kids: [2][]Many = undefined;
    for id, i in ([_][]const u8{ "a", "b" }), [0..) {
        const r = try s.save(Root, .{ .id, .name = id, .code = id }, .many, &.{
            .{ .id = 0, .root_id = "", .name = "x" }, .{ .id = 0, .root_id = "", .name = "y" }
        }, .{});
        kids[i] = r.children;
    }
    const mine = s.from(Many).where(|m| => m.root_id == "a");
    const theirs = s.from(Many).where(|m| => m.root_id == "b");
    try #expect_error(error.owned_by_another, s.save_children(Root, "a", .many, &.{kids[1][0]}, .{}));
    _ = try s.save_children(Root, "a", .many, &.{ kids[0][0], kids[1][0] }, .{ .adopt = true });
    try #expect(try mine.count() == 3 and try theirs.count() == 1);
    _ = try s.save_children(Root, "a", .many, &.{}, .{});
    try #expect(try mine.count() == 3);
    _ = try s.save_children(Root, "a", .many, &.{}, .{ .removed = .delete });
    try #expect(try mine.count() == 0 and try theirs.count() == 1);
    // 一对一换一个根
    const one = One{ .id = "o9", .root_id = "", .name = "moved" };
    _ = try s.save_children(Root, "a", .one, &.{one}, .{});
    _ = try s.save_children(Root, "b", .one, &.{one}, .{ .adopt = true });
    try #expect((try s.from(One).where(|o| => o.id == "o9").to_list())[0].root_id == "b");
    // M8Save3Test 的 testOwnershipChange1、3：两个根互换；下面再一层的也换（子行带着自己的一起走）
    const two = One{ .id = "o8", .root_id = "", .name = "second" };
    _ = try s.save_children(Root, "a", .one, &.{two}, .{});
    _ = try s.save_children(Root, "a", .one, &.{one}, .{ .adopt = true });
    _ = try s.save_children(Root, "b", .one, &.{two}, .{ .adopt = true });
    const now = try s.from(One)
        .where(|o| => o.id == "o8" or o.id == "o9")
        .order_by(|o| => o.id)
        .select(|o| => o.root_id)
        .to_list();
    try #expect(now.len == 2 and now[0] == "b" and now[1] == "a");
    const pair = try s.save(Root, .{ .id = "c", .name = "c", .code = "c" }, .many, &.{
        .{ .id = 0, .root_id = "", .name = "m1" }, .{ .id = 0, .root_id = "", .name = "m2" }
    }, .{});
    const m1 = pair.children[0].id;
    const m2 = pair.children[1].id;
    const low = (try s.save_children(Many, m1, .one, &.{.{ .id = 0, .many_id = 0, .name = "low" }}, .{}))[0];
    _ = try s.save_children(Many, m2, .one, &.{.{ .id = low.id, .many_id = 0, .name = "renamed" }}, .{ .adopt = true });
    const moved = try s.from(ManyOne).where(|x| => x.id == low.id).to_list();
    try #expect(moved.len == 1 and moved[0].many_id == m2 and moved[0].name == "renamed");
    try #expect(try s.from(ManyOne).where(|x| => x.many_id == m1).count() == 0);
}

// test2One1 … 4：一对一的去掉、换一行、改名；多给了报错
fn one_to_one(db: *const $S) !void {
    const mine = db.from(One).where(|o| => o.root_id == "r1");
    try #expect((try db.save_children(Root, "r1", .one, &.{}, .{ .removed = .delete })).len == 0
        and try mine.count() == 0);
    _ = try db.save_children(Root, "r1", .one, &.{.{ .id = "o1", .root_id = "", .name = "back" }}, .{});
    _ = try db.save_children(
        Root,
        "r1",
        .one,
        &.{.{ .id = "o1", .root_id = "", .name = "renamed" }},
        .{ .removed = .delete }
    );
    try #expect((try mine.to_list())[0].name == "renamed");
    _ = try db.save_children(
        Root,
        "r1",
        .one,
        &.{.{ .id = "o2", .root_id = "", .name = "other" }},
        .{ .removed = .delete }
    );
    const left = try mine.to_list();
    try #expect(left.len == 1 and left[0].id == "o2");
    try #expect_error(error.many_rows, db.save_children(Root, "r1", .one, &.{
        .{ .id = "o3", .root_id = "", .name = "a" }, .{ .id = "o4", .root_id = "", .name = "b" }
    }, .{}));
}

// testMany2Many1 … 7：全断开、连回来、只加、换成另外几个；连着新存的目标；没有这一行报错。别的根的不动
fn many_to_many(db: *const $S) !void {
    const none = try db.save_links(Root, "r1", .tags, &.{}, .{ .removed = .delete });
    try #expect(none.added == 0 and none.removed == 2 and (try tag_names(db, "r1")).len == 0);
    try #expect((try db.save_links(Root, "r1", .tags, &.{ "t1", "t2" }, .{ .removed = .delete })).added == 2);
    const same = try db.save_links(Root, "r1", .tags, &.{ "t2", "t2", "t3" }, .{});
    try #expect(same.added == 1 and same.removed == 0 and try tag_names(db, "r1") == "t1,t2,t3");
    var tx = try db.begin(.{});
    defer tx.rollback();
    const t = try tx.session.insert(Tag).value(.{ .id = "t4", .name = "四" }).return_entity();
    const swapped = try tx.session.save_links(Root, "r1", .tags, &.{ t.id, "t1" }, .{ .removed = .delete });
    try #expect(swapped.added == 1 and swapped.removed == 2);
    try tx.commit();
    try #expect(try tag_names(db, "r1") == "t1,t4"
        and try tag_names(db, "r2") == "t2"
        and try db.from(Tag).count() == 4);
    try #expect_error(error.no_rows, db.save_links(Root, "nobody", .tags, &.{"t1"}, .{}));
    // testMany2ManyMiddle1 … 3：中间表当一对多存，按目标的键对上；同一个目标给了两次报错
    const link = RootTag{ .id = 0, .root_id = "", .tag_id = "t1" };
    const before = try db.from(RootTag)
        .where(|l| => l.root_id == "r1" and l.tag_id == "t1")
        .select(|l| => l.id)
        .to_list();
    const kept = try db.save_children(Root, "r1", .links, &.{link}, .{ .key = "tag_id", .removed = .delete });
    try #expect(kept.len == 1 and kept[0].id == before[0] and try tag_names(db, "r1") == "t1");
    try #expect_error(
        error.duplicate_save_key,
        db.save_children(Root, "r1", .links, &.{ link, link }, .{ .key = "tag_id" })
    );
}

// testDeleteAll：根和它拥有的一起删；多对多只断开，目标还在
fn delete_all(db: *const $S) !void {
    var tx = try db.begin(.{});
    defer tx.rollback();
    for id in try tx.session.from(Many).where(|m| => m.root_id == "r1").select(|m| => m.id).to_list() {
        try #expect(try tx.session.remove(Many, id, &.{ .one }));
    }
    try #expect(try tx.session.remove(Root, "r1", &.{ .one, .many, .tags }));
    try tx.commit();
    try #expect(try db.from(Root).count() == 1 and try db.from(One).count() == 0 and try db.from(Many).count() == 0);
    try #expect(try db.from(ManyOne).count() == 0
        and try db.from(RootTag).count() == 1
        and try db.from(Tag).count() == 4);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(Trees, arena.allocator(), &conn, .{});
    try seed(&db);
    try one_to_many(&db);
    try moves(&db); // 不提交
    try one_to_one(&db);
    try many_to_many(&db);
    try delete_all(&db);
}

test "Java M8SaveTest：一对多、一对一、多对多的增删改，两层一起存，重复的键报错，连同拥有的一起删" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
