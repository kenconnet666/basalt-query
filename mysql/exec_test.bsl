// Plan / LINQ → SQL → 真 MySQL（WSL 里的容器 127.0.0.1:53306；没有就跳过）→ 结构体
import std.core.testing;
import std.core.mem;
import std.core.time;
import std.io;
import mysql;
import query;
import .my;
import query.{col};
import query.{Pk, Auto, Column};

const Person = query.Entity(query.table("persons_t")
    .fields(.{ .id = col.bigint(), .name = col.text(), .age = col.int().nullable() }));

fn open(a: mem.Allocator) ?mysql.Conn {
    return mysql.Conn.connect(a, io.blocking(), io.Address.localhost(53306), .{
        .user = "basalt",
        .password = "basalt",
        .database = "basalt"
    }) catch null;
}

test "端到端：建表、插入、LINQ 查（参数 ?）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    var r0 = try conn.query("drop table if exists persons_t");
    r0.deinit();
    var rc = try conn.query("create table persons_t(id bigint primary key auto_increment, name varchar(40), age int)");
    rc.deinit();
    var r1 = try conn.query("insert into persons_t(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");
    r1.deinit();
    const persons = query.Source(Person){};
    const min_age: i32 = 21;
    const q = persons.where(|p| => p.age >= min_age and p.name != "dee")
        .order_by_desc(|p| => p.name)
        .select(|p| => .{ .name = p.name, .age = p.age });
    const orm = session(App, a, &conn);
    const rows = try orm.query(q).to_list();
    try #expect(rows.len == 1 and rows[0].name == "ada" and rows[0].age.! == 36);
    // take / skip
    const page = try orm.query((persons.order_by(|p| => p.name).select(|p| => .{ .name = p.name })).skip(1).take(2))
        .to_list();
    try #expect(page.len == 2 and page[0].name == "bob" and page[1].name == "cy");
}

const PostN = query.Entity(query.table("posts_n")
    .fields(.{ .id = col.bigint(), .author_id = col.bigint(), .title = col.text() }));

const AuthorN = query.Entity(query.table("authors_n").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const TagN = query.Entity(query.table("tags_n").fields(.{ .id = col.bigint().pk(), .label = col.text() }));

const PostTagN = query.Entity(query.table("post_tags_n").fields(.{ .post_id = col.bigint(), .tag_id = col.bigint() }));

const ArticleN = query.Entity(query.table("articles_n").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
}));

// 类型钩子（文本协议）：Money 在库里是 bigint（分）
const Money = struct {
    cents: i64,
    pub const DbType = i64;
    pub fn from_db(x: i64) !Money {
        if (x < 0) return error.bad_value; // 金额不能是负的
        return .{ .cents = x };
    }
    pub fn to_db(self: Money) i64 {
        return self.cents;
    }
};

// 写入：insert / insert_one / update / delete
const Gadget = struct {
    @Pk @Auto id: i64,
    name: []const u8,
    price: Money,
    note: ?[]const u8,
};

test "写入：insert_one 返回新主键（LAST_INSERT_ID）、update / delete 返回影响的行数、读回来对" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    var r0 = try conn.query("drop table if exists gadgets");
    r0.deinit();
    var rc = try conn.query("create table gadgets(id bigint primary key auto_increment, name varchar(40), price bigint, note varchar(40))");
    rc.deinit();
    const orm = session(App, a, &conn);
    const id1 = try orm.insert(Gadget)
        .value(.{ .id = 0, .name = "tea", .price = .{ .cents = 1250 }, .note = null })
        .return_id();
    const id2 = try orm.insert(Gadget)
        .value(.{ .id = 0, .name = "mug", .price = .{ .cents = 800 }, .note = "blue" })
        .return_id();
    try #expect(id1 == 1 and id2 == 2);
    _ = try orm.insert(Gadget)
        .values(&.{
            .{ .id = 0, .name = "pot", .price = .{ .cents = 4200 }, .note = null },
            .{ .id = 0, .name = "jar", .price = .{ .cents = 300 }, .note = null }
        })
        .execute();
    const gadgets = query.Source(Gadget){};
    const all_rows = try orm.query(gadgets.order_by(|g| => g.id)
        .select(|g| => .{ .id = g.id, .name = g.name, .price = g.price, .note = g.note }))
        .to_list();
    try #expect(all_rows.len == 4 and all_rows[1].note.! == "blue" and all_rows[2].price.cents == 4200);
    try #expect((try orm.update(Gadget)
        .entity(.{ .id = id2, .name = "mug", .price = .{ .cents = 999 }, .note = null })
        .execute()) == 1);
    const one = (try orm.query(gadgets.where(|g| => g.id == id2).select(|g| => .{ .price = g.price, .note = g.note }))
        .first()).!;
    try #expect(one.price.cents == 999 and one.note == null);
    try #expect((try orm.delete(Gadget)
        .entity(.{ .id = id1, .name = "", .price = .{ .cents = 0 }, .note = null })
        .execute()) == 1);
    try #expect((try orm.delete(Gadget)
        .entity(.{ .id = 99, .name = "", .price = .{ .cents = 0 }, .note = null })
        .execute()) == 0);
    const left = try orm.query(gadgets.order_by(|g| => g.id).select(|g| => g.name)).to_list();
    try #expect(left.len == 3 and left[0] == "mug");
}

const GadgetUp = query.Entity(query.table("gadgets_up").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .price = col.of(Money),
    .note = col.text().nullable(),
}));

// 行为属性：@SoftDelete / @Version / @Default / @OnUpdate / @InsertOnly（真库）
fn clock() i64 {
    return 1700000000;
}

const Note = query.Entity(query.table("beh_notes").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .author = col.text().insert_only(),
    .created = col.bigint().default(clock),
    .touched = col.bigint().on_update(clock),
    .rev = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
}));

const ScopedOrder = query.Entity(query.table("scoped_orders").fields(.{
    .id = col.bigint().pk().auto(),
    .tenant_id = col.bigint(),
    .total = col.bigint(),
    .deleted_by = col.text().nullable(),
}));

// 删除改成记下删除人、读时过滤掉；写入后数一下
const MarkDeleted = struct {
    who: []const u8,
    writes: u64 = 0,
    pub fn name(self: *MarkDeleted) []const u8 {
        _ = self;
        return "markDeleted";
    }
    pub fn filter(self: *MarkDeleted, f: *query.Filter) void {
        _ = self;
        if (f.kind == .select) {
            if (f.col("deleted_by")) |c| f.add(query.is_null(f.a, c));
        }
    }
    pub fn delete_as(self: *MarkDeleted, set: *query.Values) void {
        set.set("deleted_by", .{ .text = self.who });
    }
    pub fn after_write(self: *MarkDeleted, ev: *const query.WriteEvent) !void {
        self.writes += ev.affected;
    }
};

// 事务的测试单独一张表（测试并行跑，不和别的测试抢 scoped_orders）
const TxOrder = query.Entity(query.table("tx_orders").fields(.{
    .id = col.bigint().pk().auto(),
    .total = col.bigint(),
}));

const FnPerson = query.Entity(query.table("fn_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .nick = col.text().nullable(),
    .score = col.bigint(),
}));

const RetDoc = query.Entity(query.table("ret_docs").fields(.{
    .id = col.bigint().pk().auto(),
    .title = col.text(),
    .status = col.text().auto(), // 库里的默认值
    .created = col.bigint().default(clock),
}));

const SvPost = query.Entity(query.table("sv_posts")
    .fields(.{
        .id = col.bigint().pk().auto(),
        .user_id = col.bigint().nullable(),
        .title = col.text(),
        .amount = col.bigint()
    }));

const SvUser = query.Entity(query.table("sv_users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
}));

const Settings = struct { theme: []const u8, level: i64, tags: []const []const u8 };
const Pref = query.Entity(query.table("j_prefs").fields(.{
    .id = col.bigint().pk(),
    .settings = col.json(Settings),
    .extra = col.json(Settings).nullable(),
}));

const NavUser = query.Entity(query.table("nav_users").fields(.{ .id = col.bigint().pk(), .name = col.text() }));

const NavOrder = query.Entity(query.table("nav_orders").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .total = col.bigint(),
    .note = col.text(),
}));

const PersonEnc = query.Entity(query.table("people_enc").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
    .ssn = col.text().encrypted("default"),
}));

// 只看成年人：dn_users 上加 age >= 18（别的表不加）——根表、连进来的表（条件进 ON）、子查询、嵌套投影都带上
const Adults = struct {
    pub fn name(self: *Adults) []const u8 {
        _ = self;
        return "adults";
    }
    pub fn filter(self: *Adults, f: *query.Filter) void {
        _ = self;
        if (f.table() != "dn_users") return;
        const c = f.col("age") ?? return;
        f.add(query.bin(f.a, .ge, c, .{ .value = .{ .int = 18 } }));
    }
};

const DnCompany = query.Entity(query.table("dn_companies").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const DnUser = query.Entity(query.table("dn_users").fields(.{
    .id = col.bigint().pk(),
    .company_id = col.bigint().nullable(),
    .name = col.text(),
    .age = col.bigint(),
}));

const DnPost = query.Entity(query.table("dn_posts").fields(.{
    .id = col.bigint().pk(),
    .user_id = col.bigint(),
    .title = col.text(),
}));

const DnComment = query.Entity(query.table("dn_comments")
    .fields(.{ .id = col.bigint().pk(), .post_id = col.bigint(), .body = col.text() }));

const MmUser = query.Entity(query.table("mm_users").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const MmRole = query.Entity(query.table("mm_roles").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const MmUserRole = query.Entity(query.table("mm_user_roles")
    .fields(.{ .user_id = col.bigint(), .role_id = col.bigint() }));

// 复合外键：(tenant_id, member_id) 对 (tenant_id, id)
const MmMember = query.Entity(query.table("mm_members").fields(.{
    .tenant_id = col.bigint(),
    .id = col.bigint().pk(),
    .name = col.text(),
}));

const MmNote = query.Entity(query.table("mm_notes")
    .fields(.{ .id = col.bigint().pk(), .tenant_id = col.bigint(), .member_id = col.bigint(), .body = col.text() }));

const DetPerson = query.Entity(query.table("det_people").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .email = col.text().encrypted("default").deterministic(),
}));

const VerDoc = query.Entity(query.table("ver_docs").fields(.{
    .id = col.bigint().pk(),
    .title = col.text(),
    .secret = col.text().encrypted("default"),
    .version = col.bigint().version(),
    .deleted = col.boolean().soft_delete(),
}));

const GadgetKind = enum { tool, toy };

const CfGadget = query.Entity(query.table("t_cf_gadget").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text().length(40).unique(),
    .price = col.of(d64),
    .qty = col.int(),
    .active = col.boolean(),
    .kind = col.of(GadgetKind),
    .born = col.of(time.Date).nullable(),
    .seen_at = col.of(time.DateTime),
    .tags = col.json([]const []const u8),
    .photo = col.text().nullable(),
}));

const GLine = query.Entity(query.table("t_gline").indexes(&.{
    .{ .name = "t_gline_lower_sku_idx", .expressions = &.{"lower(sku)"} },
    .{ .name = "t_gline_live_idx", .columns = &.{"sku"}, .where = "qty > 0" },
}).fields(.{
    .id = col.bigint().pk(),
    .sku = col.text().length(40),
    .qty = col.bigint(),
    .price = col.bigint(),
    .total = col.bigint().generated("qty * price"),
}));

// MySQL 没有部分索引：同一张表只留表达式索引
const GLineM = query.Entity(query.table("t_gline")
    .indexes(&.{.{ .name = "t_gline_lower_sku_idx", .expressions = &.{"lower(sku)"} }})
    .fields(.{
        .id = col.bigint().pk(),
        .sku = col.text().length(40),
        .qty = col.bigint(),
        .price = col.bigint(),
        .total = col.bigint().generated("qty * price"),
    }));

test "生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    const orm = session(App, a, &conn);
    try orm.drop_table(GLine);
    if (orm.create_table(GLine)) |_| try #expect(false) else |e| try #expect(e == error.partial_index_unsupported);
    const glines = query.SourceIn(App, GLine){};
    try #expect(if (orm.query(glines.select(|l| => l.id)).count()) |_| false else |_| true); // 表也没建
    try orm.create_table(GLineM);
    defer orm.drop_table(GLineM) catch {};
    _ = try orm.insert(GLineM).values(&.{.{ .id = 1, .sku = "A1", .qty = 3, .price = 5, .total = 999 }}).execute();
    try #expect((try orm.find(GLineM, 1)).!.total == 15);
    const lines = query.SourceIn(App, GLineM){};
    try #expect(try orm.query(lines.where(|l| => l.id == 1).select(|l| => .{ .qty = 4 as i64 })).update() == 1);
    var row = (try orm.find(GLineM, 1)).!;
    try #expect(row.total == 20);
    row.price = 10;
    try #expect(try orm.update(GLineM).entity(row).execute() == 1);
    try #expect((try orm.find(GLineM, 1)).!.total == 40);
}

const Meters = distinct f64;
const Level = distinct i32;

const Kinds = query.Entity(query.table("t_kinds").fields(.{
    .id = col.bigint().pk(),
    .a = col.of(i8),
    .b = col.of(u8),
    .c = col.of(i16),
    .e = col.of(u32),
    .f = col.of(f32),
    .g = col.of(Meters),
    .lv = col.of(Level).nullable(),
    .h = col.bytes(),
    .h2 = col.bytes().nullable(),
    .u = col.of(u64),
    .w = col.of(i128),
    .x = col.of(u128),
    .y = col.of(i256).nullable(),
    .fh = col.of(f16),
    .fb = col.of(bf16),
    .fx = col.of(f80),
    .fq = col.of(f128).nullable(),
}));

const PostAddress = struct { city: []const u8, @Column(.{ .name = "postcode" }) zip: ?[]const u8 };

const Customer = query.Entity(query.table("t_customer").fields(.{
    .id = col.bigint().pk(),
    .name = col.text(),
    .home = col.embed(PostAddress),
    .work = col.embed(PostAddress).prefix("w_").nullable(),
}));

const JtPost = query.Entity(query.table("jt_posts")
    .fields(.{
        .id = col.bigint().pk().auto(),
        .user_id = col.bigint().nullable(),
        .title = col.text(),
        .amount = col.bigint()
    }));
const JtUser = query.Entity(query.table("jt_users").fields(.{ .id = col.bigint().pk().auto(), .name = col.text() }));

const TpDept = query.Entity(query.table("tp_depts")
    .fields(.{ .id = col.bigint().pk(), .path = col.text(), .name = col.text() }));

fn tp_under(d: TpDept, c: TpDept) bool {
    return c.path.starts_with(d.path) and c.id != d.id;
}

fn tp_parent(d: TpDept, p: TpDept) bool {
    return d.path.starts_with(p.path) and p.path.len == d.path.len - 2;
}

const MfNum = query.Entity(query.table("mf_nums").fields(.{ .id = col.bigint().pk(), .x = col.float() }));

const DdNote = query.Entity(query.table("dd_notes").comment("工单").fields(.{
    .id = col.bigint().pk(),
    .title = col.text().comment("标题"),
    .state = col.text().db_default("'draft'"),
}));

const MyDoc = query.Entity(query.table("my_docs")
    .fields(.{ .id = col.bigint().pk(), .body = col.text().length(200), .attrs = col.json(Settings) }));

test "MySQL 专属函数：JSON 的包含、成员、路径，全文检索和相关度（对照 MySQL.json、MySQL.match）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    const db = session(App, a, &conn);
    var r0 = try conn.query("drop table if exists my_docs");
    r0.deinit();
    try db.create_table(MyDoc);
    const tags = [_][]const u8{ "vip", "new" };
    _ = try db.insert(MyDoc).values(&.{
        .{ .id = 1, .body = "easy query builder", .attrs = .{ .theme = "dark", .level = 3, .tags = tags[0..] } },
        .{ .id = 2, .body = "plain jdbc and easy sql", .attrs = .{ .theme = "light", .level = 1, .tags = &.{} } },
        .{ .id = 3, .body = "nothing here", .attrs = .{ .theme = "dark", .level = 1, .tags = &.{} } },
    }).execute();
    var r1 = try conn.query("alter table my_docs add fulltext index ft_my_docs(body)");
    r1.deinit();
    try #expect(try db.from(MyDoc).where(|x| => my.json_contains(x.attrs, "{\"theme\":\"dark\"}")).count() == 2);
    try #expect(try db.from(MyDoc).where(|x| => my.json_contains_at(x.attrs, "\"vip\"", "$.tags")).count() == 1);
    try #expect(try db.from(MyDoc)
        .where(|x| => my.json_overlaps(x.attrs, "{\"level\":3,\"theme\":\"none\"}"))
        .count() == 1);
    try #expect(try db.from(MyDoc).where(|x| => my.has_member(x.attrs.tags, "new")).count() == 1);
    try #expect(try db.from(MyDoc)
        .where(|x| => my.has_path(x.attrs, "$.nope") or my.has_path(x.attrs, "$.theme"))
        .count() == 3);
    try #expect(try db.from(MyDoc).where(|x| => my.has_path(x.attrs, "$.nope")).count() == 0);
    try #expect(try db.from(MyDoc).where(|x| => my.search(x.body, "easy")).count() == 2);
    try #expect(try db.from(MyDoc).where(|x| => my.search_boolean(x.body, "+easy -jdbc")).count() == 1);
    const ranked = try db.from(MyDoc)
        .order_by_desc(|x| => my.search_rank(x.body, "builder"))
        .then_by(|x| => x.id)
        .select(|x| => .{ .id = x.id, .rank = my.search_rank(x.body, "builder") })
        .to_list();
    try #expect(ranked.len == 3 and ranked[0].id == 1 and ranked[0].rank > 0 and ranked[2].rank == 0);
    try db.drop_table(MyDoc);
}

// 这个文件的实体之间的关系
pub const App = query.Schema(.{
    MyDoc, DdNote, MfNum, TpDept, JtUser, JtPost, AuthorN, ArticleN, GadgetUp, Note, ScopedOrder, TxOrder, FnPerson,
    RetDoc, SvUser, Pref, NavOrder, PersonEnc, DnCompany, DnUser, DnPost, MmUser, MmRole, MmMember, DetPerson, VerDoc,
    CfGadget, GLine, GLineM, Kinds, Customer
},
    .{
        .TpDept = .{ .subs = query.many_on(TpDept, tp_under), .parent = query.one_on(TpDept, tp_parent) },
        .JtUser = .{ .posts = query.many(JtPost, .{ .to = .user_id }) },
        .AuthorN = .{ .posts = query.many(PostN, .{ .to = .author_id }) },
        .ArticleN = .{ .tags = query.many_to_many(TagN, .{
            .through = PostTagN,
            .through_from = .post_id,
            .through_to = .tag_id
        }) },
        .SvUser = .{ .posts = query.many(SvPost, .{ .to = .user_id }) },
        .NavOrder = .{ .user = query.one(NavUser, .{ .from = .user_id }) },
        .DnCompany = .{ .users = query.many(DnUser, .{ .to = .company_id }) },
        .DnUser = .{
            .company = query.one(DnCompany, .{ .from = .company_id }),
            .posts = query.many(DnPost, .{ .to = .user_id }),
            .latest_post = query.one_of_many(DnPost, .{ .to = .user_id, .order_by = .id, .descending = true })
        },
        .DnPost = .{
            .comments = query.many(DnComment, .{ .to = .post_id }),
            .user = query.one(DnUser, .{ .from = .user_id }),
            .latest_comment = query.one_of_many(DnComment, .{ .to = .post_id, .order_by = .id, .descending = true })
        },
        .MmUser = .{ .roles = query.many_to_many(MmRole, .{
            .through = MmUserRole,
            .through_from = .user_id,
            .through_to = .role_id
        }) },
        .MmRole = .{ .users = query.many_to_many(MmUser, .{
            .through = MmUserRole,
            .through_from = .role_id,
            .through_to = .user_id
        }) },
        .MmMember = .{ .notes = query.many(MmNote, .{
            .from = query.keys(.tenant_id, .id),
            .to = query.keys(.tenant_id, .member_id)
        }) },
    });
