//*
对照 Java 版 mysql8/ManyJoinTest 里多对多的那些和 CTETest：用户 ↔ 角色 ↔ 菜单（两层都经中间表），用户 → 书。
哪条对哪个 Java 用例写在 parity_java.jsonc。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col, win};

const Person = query.Entity(query.table("jm_user")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50) }));
const Role = query.Entity(query.table("jm_role")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50), .level = col.int() }));
const Menu = query.Entity(query.table("jm_menu")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50), .path = col.text().length(100) }));
const PersonRole = query.Entity(query.table("jm_user_role")
    .fields(.{ .user_id = col.text().length(32).pk(), .role_id = col.text().length(32).pk() }));
const RoleMenu = query.Entity(query.table("jm_role_menu")
    .fields(.{ .role_id = col.text().length(32).pk(), .menu_id = col.text().length(32).pk() }));
const Book = query.Entity(query.table("jm_book")
    .fields(.{
        .id = col.text().length(32).pk(),
        .user_id = col.text().length(32),
        .name = col.text().length(50),
        .price = col.int().nullable()
    }));

const Site = query.Schema(.{ Person, Role, Menu, PersonRole, RoleMenu, Book }, .{
    .Person = .{
        .roles = query.many_to_many(Role, .{ .through = PersonRole, .through_from = .user_id, .through_to = .role_id }),
        .books = query.many(Book, .{ .to = .user_id })
    },
    .Role = .{ .menus = query.many_to_many(Menu, .{
        .through = RoleMenu,
        .through_from = .role_id,
        .through_to = .menu_id
    }) },
});

// 1：管理员、编辑；2：编辑；3：没有角色。管理员有 admin、home 两个菜单，编辑有 home
fn seed(db: *const $S) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    _ = try db.insert(Person)
        .values(&.{ .{ .id = "1", .name = "甲" }, .{ .id = "2", .name = "乙" }, .{ .id = "3", .name = "丙" } })
        .execute();
    _ = try db.insert(Role)
        .values(&.{ .{ .id = "r1", .name = "管理员", .level = 9 }, .{ .id = "r2", .name = "编辑", .level = 5 } })
        .execute();
    _ = try db.insert(Menu)
        .values(&.{
            .{ .id = "m1", .name = "admin", .path = "/admin/all" },
            .{ .id = "m2", .name = "home", .path = "/home" }
        })
        .execute();
    _ = try db.insert(PersonRole).values(&.{
        .{ .user_id = "1", .role_id = "r1" }, .{ .user_id = "1", .role_id = "r2" }, .{ .user_id = "2", .role_id = "r2" }
    }).execute();
    _ = try db.insert(RoleMenu).values(&.{
        .{ .role_id = "r1", .menu_id = "m1" },
        .{ .role_id = "r1", .menu_id = "m2" },
        .{ .role_id = "r2", .menu_id = "m2" }
    }).execute();
    _ = try db.insert(Book).values(&.{
        .{ .id = "b1", .user_id = "1", .name = "b123", .price = 120 },
        .{ .id = "b2", .user_id = "1", .name = "x", .price = 300 },
        .{ .id = "b3", .user_id = "1", .name = "y", .price = null },
        .{ .id = "b4", .user_id = "2", .name = "z", .price = 50 }
    }).execute();
}

fn who(rows: []const Person) usize { // 按位记：1、2、4
    var n: usize = 0;
    for r in rows { n += (1 as usize) << (r.id[0] - '1'); }
    return n;
}

fn picks(db: *const $S) !void {
    // manyJoinMany2Many…：先筛再数、再加；排好的第一个
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.where(|r| => r.name.contains("编")).count() == 1)
        .to_list()) == 3);
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.where(|r| => r.name != "编辑").sum(|r| => r.level) == 9)
        .to_list()) == 1);
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.where(|r| => r.level > 1)
            .order_by_desc(|r| => r.level)
            .select(|r| => r.name)
            .first() == "管理员")
        .to_list()) == 1);
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.order_by(|r| => r.level).select(|r| => r.name).first() == "编辑").to_list()) == 3);
    try #expect(who(try db.from(Person)
        .where(|p| => p.books.where(|b| => b.price > 100)
            .order_by(|b| => b.price == null)
            .then_by_desc(|b| => b.price)
            .select(|b| => b.price)
            .first() == 300)
        .to_list()) == 1);
    try #expect(who(try db.from(Person)
        .where(|p| => p.books.where(|b| => b.price > 100).sum(|b| => b.price) == 420)
        .to_list()) == 1);
    try #expect(who(try db.from(Person)
        .where(|p| => p.books.order_by(|b| => b.id).join_text(|b| => b.name, ",").contains("123"))
        .to_list()) == 1);
    // testMany2Many2GroupJoin…：角色的菜单
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.any(|r| => r.menus.any(|m| => m.name == "admin")))
        .to_list()) == 1);
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.any(|r| => r.menus.any(|m| => m.name == "admin" and m.path.starts_with("/admin"))))
        .to_list()) == 1);
    try #expect(who(try db.from(Person).where(|p| => p.roles.any(|r| => r.id == "r2")).to_list()) == 3);
    // 多对多也能先取一段：级别最高的那个角色有没有 home；第二个角色的名字
    try #expect(who(try db.from(Person)
        .where(|p| => p.roles.order_by_desc(|r| => r.level).take(1).any(|r| => r.menus.count() == 2)).to_list()) == 1);
    const second = try db.from(Person).order_by(|p| => p.id)
        .select(|p| => p.roles.order_by_desc(|r| => r.level).skip(1).take(1).join_text(|r| => r.name, ",")).to_list();
    try #expect(second.len == 3 and second[0].! == "编辑" and second[1] == null);
}

// QueryTest16：关系上的条件和别的条件取或、两头可空的范围；关系上的有没有、和、平均当一列；先分页再数关系上的行
fn either(db: *const $S) !void {
    const people = db.from(Person).order_by(|p| => p.id);
    try #expect(who(try people.where(|p| => p.name.contains("丙") or p.roles.any(|r| => r.name.contains("管理")))
        .to_list()) == 5);
    const low: ?i32 = 6;
    const high: ?i32 = null;
    try #expect(who(try people.where(|p| => p.roles.any(|r| => r.name.contains("员")
        and (low == null or r.level >= low.!)
        and (high == null or r.level <= high.!)))
        .to_list()) == 1);
    try #expect(who(try people.where(|p| => (p.books.avg(|b| => b.price) ?? 0) > 200).to_list()) == 1);
    const rows = try people.select(|p| => .{
        .none = !p.books.any(),
        .some = p.books.any(),
        .sum = p.books.where(|b| => b.name.contains("x") or b.price < 200).sum(|b| => b.price),
        .n = p.books.where(|b| => b.price != null).count()
    }).to_list();
    try #expect(rows[0].some and !rows[0].none and rows[0].sum.! == 420 and rows[0].n == 2);
    try #expect(rows[2].none and !rows[2].some and rows[2].sum == null and rows[2].n == 0);
    const page = try people.skip(1)
        .take(5)
        .select(|p| => .{ .id = p.id, .levels = p.roles.sum(|r| => r.level) })
        .to_list();
    try #expect(page.len == 2 and page[0].id == "2" and page[0].levels.! == 5 and page[1].levels == null);
}

// testManyJoinGroup1、testFlatMenuOwner…：带着角色、角色带着菜单；每个角色有哪些人
fn carried(db: *const $S) !void {
    const rows = try db.from(Person).order_by(|p| => p.id).select(|p| => .{
        .name = p.name,
        .roles = p.roles.order_by(|r| => r.id)
            .select(|r| => .{ .name = r.name, .menus = r.menus.order_by(|m| => m.id).select(|m| => m.name) })
    }).to_list();
    try #expect(rows[0].roles.items.len == 2
        and rows[0].roles.items[0].menus.items.len == 2
        and rows[1].roles.items[0].menus.items[0] == "home");
    try #expect(rows[2].roles.items.len == 0);
}

// CTETest：起了名字的查询当表用，两个连起来；名字下面照样能走关系；窗口函数的列在外面筛
fn named(db: *const $S) !void {
    const first = try db.from(Person).where(|p| => p.id != "3").cte("jm_first");
    const later = try db.from(Person).where(|p| => p.id != "1").cte("jm_later");
    const one = try db.query(first.where(|p| => p.name.contains("甲")).select(|p| => .{ .name = p.name, .id = p.id }))
        .to_list();
    try #expect(one.len == 1 and one[0].id == "1");
    const both = try db.query(first.left_join(later, |p, q| => p.id == q.id)
        .where(|p, q| => p.name != "没有")
        .order_by(|p, q| => p.id)
        .select(|p, q| => .{ .a = p.name, .b = q.name })).to_list();
    try #expect(both.len == 2 and both[0].b == null and both[1].b.! == "乙");
    const sql = try db.query(first.join(later, |p, q| => p.id == q.id).select(|p, q| => p.id)).to_sql();
    try #expect(sql.sql.starts_with("WITH ") and sql.sql.count(" AS (") == 2);
    // cteTest4、cteTest5：名字下面走关系
    const admins = try db.query(first.where(|p| => p.roles.any(|x| => x.name.contains("管理")))).to_list();
    try #expect(admins.len == 1 and admins[0].id == "1");
    try #expect((try db.query(first.where(|p| => p.roles.any(|x| => x.menus.any(|m| => m.path.contains("/admin")))))
        .to_list()).len == 1);
    // cteTest6：排第几在里面算、外面筛
    const ranked = try db.from(Role)
        .select(|x| => .{ .id = x.id, .name = x.name, .nth = win.row_number(win.over().order_by_desc(x.level)) })
        .cte("jm_ranked");
    const second = try db.query(ranked.where(|x| => x.nth == 2)).to_list();
    try #expect(second.len == 1 and second[0].id == "r2");
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(Site, arena.allocator(), &conn, .{});
    try seed(&db);
    try picks(&db);
    try either(&db);
    try carried(&db);
    try named(&db);
}

test "Java ManyJoinTest、CTETest：多对多上先筛再数、加、取第一个、取一段，角色的菜单，一起取出两层；起了名字的查询" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
