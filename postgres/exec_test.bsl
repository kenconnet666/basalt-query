// Plan / LINQ → SQL → 真 PostgreSQL（WSL 里的容器 127.0.0.1:55432；没有就跳过）→ 结构体
import std.core.testing;
import std.core.mem;
import std.core.time;
import std.core.bytes.{Uuid};
import std.io;
import postgres;
import query;
import .pg;
import query.{col};
import query.{Pk, Auto, Column};

const Person = query.Entity(query.table("persons_t")
    .fields(.{ .id = col.bigint(), .name = col.text(), .age = col.int().nullable() }));

fn open(a: mem.Allocator) ?postgres.Conn {
    return postgres.Conn.connect(a, io.blocking(), io.Address.localhost(55432), .{
        .user = "basalt",
        .password = "basalt",
        .database = "basalt"
    }) catch null;
}

test "端到端：建表、插入、LINQ 查（参数 $1 $2）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    var r0 = try conn.query("drop table if exists persons_t; create table persons_t(id bigserial primary key, name text, age integer)");
    r0.deinit();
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

const PgOpts = struct { port: u16 };

fn pg_connect(a: mem.Allocator, o: PgOpts) !postgres.Conn {
    return postgres.Conn.connect(a, io.blocking(), io.Address.localhost(o.port), .{
        .user = "basalt",
        .password = "basalt",
        .database = "basalt"
    });
}

fn expect_42(c: *postgres.Conn) !void {
    var r = try c.query("select 41 + 1");
    defer r.deinit();
    try #expect(r.get(0, 0).! == "42");
}

test "连接池：真 PostgreSQL 连接借出去用、还回来再用" {
    var pool = query.Pool(postgres.Conn, PgOpts).init(testing.allocator(), 2, .{ .port = 55432 }, pg_connect);
    defer pool.deinit();
    var h = pool.acquire() catch return; // 没有容器就跳过
    try expect_42(h.conn());
    h.release();
    var h2 = try pool.acquire();
    try #expect(pool.size() == 1); // 还回去的被重用，没有再连
    h2.release();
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

test "写入：insert_one 返回新主键（RETURNING）、update / delete 返回影响的行数、读回来对" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    var r0 = try conn.query("drop table if exists gadgets; create table gadgets(id bigserial primary key, name text, price bigint, note text)");
    r0.deinit();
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

const PgDoc = query.Entity(query.table("pf_docs")
    .fields(.{ .id = col.bigint().pk(), .body = col.text().length(200), .attrs = col.json(Settings) }));

test "PostgreSQL 专属函数：jsonb 的包含、键、JSONPath，全文检索和相关度（对照 Pg.jsonb、Pg.fulltext）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    const db = session(App, a, &conn);
    var r0 = try conn.query("drop table if exists pf_docs");
    r0.deinit();
    try db.create_table(PgDoc);
    const tags = [_][]const u8{ "vip", "new" };
    _ = try db.insert(PgDoc).values(&.{
        .{ .id = 1, .body = "easy query builder", .attrs = .{ .theme = "dark", .level = 3, .tags = tags[0..] } },
        .{ .id = 2, .body = "plain jdbc and easy sql", .attrs = .{ .theme = "light", .level = 1, .tags = &.{} } },
        .{ .id = 3, .body = "nothing here", .attrs = .{ .theme = "dark", .level = 1, .tags = &.{} } },
    }).execute();
    const words: []const u8 = "easy";
    try #expect(try db.from(PgDoc).where(|x| => pg.json_contains(x.attrs, "{\"tags\":[\"vip\"]}")).count() == 1);
    try #expect(try db.from(PgDoc)
        .where(|x| => pg.json_contained_by(x.attrs, "{\"theme\":\"dark\",\"level\":1,\"tags\":[],\"more\":1}"))
        .count() == 1);
    try #expect(try db.from(PgDoc).where(|x| => pg.has_key(x.attrs, "tags")).count() == 3);
    try #expect(try db.from(PgDoc)
        .where(|x| => pg.has_key(x.attrs, "nope") or pg.has_key(x.attrs, "theme"))
        .count() == 3);
    try #expect(try db.from(PgDoc)
        .where(|x| => pg.has_key(x.attrs, "nope") and pg.has_key(x.attrs, "theme"))
        .count() == 0);
    try #expect(try db.from(PgDoc).where(|x| => pg.path_exists(x.attrs, "$.tags[*] ? (@ == \"new\")")).count() == 1);
    try #expect(try db.from(PgDoc).where(|x| => pg.path_match(x.attrs, "$.level > 2")).count() == 1);
    try #expect(try db.from(PgDoc).where(|x| => pg.search(x.body, "easy -jdbc")).count() == 1);
    try #expect(try db.from(PgDoc).where(|x| => pg.search(x.body, words)).count() == 2);
    const ranked = try db.from(PgDoc)
        .order_by_desc(|x| => pg.search_rank(x.body, "easy or query"))
        .then_by(|x| => x.id)
        .select(|x| => .{ .id = x.id, .rank = pg.search_rank(x.body, "easy or query") })
        .to_list();
    try #expect(ranked.len == 3 and ranked[0].id == 1 and ranked[0].rank > ranked[1].rank and ranked[2].rank == 0);
    try db.drop_table(PgDoc);
}

// 这个文件的实体之间的关系
pub const App = query.Schema(.{
    PgDoc, DdNote, MfNum, TpDept, JtUser, JtPost, AuthorN, ArticleN, GadgetUp, Note, ScopedOrder, TxOrder, FnPerson,
    RetDoc, SvUser, Pref, NavOrder, PersonEnc, DnCompany, DnUser, DnPost, MmUser, MmRole, MmMember, DetPerson, VerDoc,
    CfGadget, GLine, Kinds, Customer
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

const ArArticle = query.Entity(query.table("ar_articles").fields(.{
    .id = col.bigint().pk(),
    .tags = col.array([]const u8),
    .scores = col.array(?i32),
    .days = col.array(time.Date),
    .stamps = col.array(time.DateTime),
    .bigs = col.array(i64),
    .prices = col.array(d64),
    .flags = col.array(bool),
    .refs = col.array(Uuid).nullable(),
}));
const ArApp = query.Schema(.{ArArticle}, .{});

// 对应 easy-query-ts 的 arrays.ts、array.test.ts
test "数组列：各种元素往返、NULL 和引号、has / has_all / has_any / array_len、改、同步没有差异" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    const db = session(ArApp, a, &conn);
    db.drop_tables() catch {};
    try db.create_tables(.{});
    const day = time.Date{ .year = 2026, .month = 12, .day = 31 };
    const stamp = time.DateTime{ .year = 2026, .month = 3, .day = 4, .hour = 5, .minute = 6, .second = 7 };
    const ref = try Uuid.parse("0192f3a4-1b2c-7d8e-9f01-23456789abcd");
    _ = try db.insert(ArArticle).values(&.{
        .{
            .id = 1,
            .tags = &.{ "orm", "a \"quoted\", tag", "NULL", "back\\slash", "" },
            .scores = &.{ 3, null, 5 },
            .days = &.{ .{ .year = 2026, .month = 1, .day = 2 }, day },
            .stamps = &.{stamp},
            .bigs = &.{9007199254740993},
            .prices = &.{ 12.50, 0.01 },
            .flags = &.{ true, false },
            .refs = &.{ref}
        },
        .{
            .id = 2,
            .tags = &.{},
            .scores = &.{},
            .days = &.{},
            .stamps = &.{},
            .bigs = &.{},
            .prices = &.{},
            .flags = &.{},
            .refs = null
        },
    }).execute();
    const rows = try db.from(ArArticle).order_by(|r| => r.id).to_list();
    const one = rows[0];
    try #expect(one.tags.len == 5
        and one.tags[1] == "a \"quoted\", tag"
        and one.tags[2] == "NULL"
        and one.tags[3] == "back\\slash"
        and one.tags[4] == "");
    try #expect(one.scores.len == 3 and one.scores[0].! == 3 and one.scores[1] == null and one.scores[2].! == 5);
    try #expect(one.days[1] == day
        and one.stamps[0].to_unix() == stamp.to_unix()
        and one.bigs[0] == 9007199254740993
        and one.prices[0] == 12.5
        and one.flags[0]
        and !one.flags[1]
        and one.refs.![0] == ref);
    try #expect(rows[1].tags.len == 0 and rows[1].refs == null);
    // 条件：参数是一个值、一串值
    const want = [_][]const u8{ "orm", "NULL" };
    const some = [_][]const u8{ "x", "NULL" };
    const word: []const u8 = "orm";
    try #expect(try db.from(ArArticle).where(|r| => pg.has(r.tags, word)).count() == 1
        and try db.from(ArArticle).where(|r| => pg.has(r.days, day)).count() == 1);
    try #expect(try db.from(ArArticle).where(|r| => pg.has_all(r.tags, want[0..])).count() == 1
        and try db.from(ArArticle).where(|r| => pg.has_all(r.tags, some[0..])).count() == 0);
    try #expect(try db.from(ArArticle).where(|r| => pg.has_any(r.tags, some[0..])).count() == 1);
    const lens = try db.from(ArArticle)
        .order_by(|r| => r.id)
        .select(|r| => .{ .n = pg.array_len(r.scores), .tags = r.tags })
        .to_list();
    try #expect(lens[0].n == 3 and lens[1].n == 0 and lens[0].tags[0] == "orm");
    const changed = [_][]const u8{"changed"};
    try #expect(try db.from(ArArticle).where(|r| => r.id == 2).set(.{ .tags = changed[0..] }) == 1);
    try #expect((try db.find_or_error(ArArticle, 2)).tags[0] == "changed");
    const plan = try db.plan_sync(.{});
    try #expect(plan.statements.len == 0 and plan.differences.len == 0);
}

// 对应 easy-query-ts 的 live.test.ts：advisory locks and notifications
fn hold_locks(db1: $S, db2: S) !void {
    var first = try db1.begin(.{});
    defer first.rollback();
    try #expect(try first.advisory_lock("report:2026-10", true));
    var second = try db2.begin(.{});
    defer second.rollback();
    try #expect(!try second.advisory_lock("report:2026-10", false)
        and try second.advisory_lock("report:2026-11", false));
}

fn notify_in(db: $S, payload: []const u8, keep: bool) !void {
    var tx = try db.begin(.{});
    defer tx.rollback();
    try tx.notify("eq_evict", payload);
    if (keep) try tx.commit();
}

test "事务里按名字的锁：同名的拿不到、事务结束就放；通知提交时才送出、回滚的不送" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var c1 = open(testing.allocator()) ?? return;
    defer c1.close();
    var c2 = open(testing.allocator()) ?? return;
    defer c2.close();
    const db1 = session(ArApp, a, &c1);
    const db2 = session(ArApp, a, &c2);
    try hold_locks(db1, db2);
    var again = try db2.begin(.{});
    defer again.rollback();
    try #expect(try again.advisory_lock("report:2026-10", false)); // 上面回滚了：放开了
    try again.commit();
    try c2.listen("eq_evict");
    try notify_in(db1, "dropped", false);
    try notify_in(db1, "user:7", true);
    var got = try c2.wait_notification();
    defer got.deinit(testing.allocator());
    try #expect(got.payload == "user:7"); // 回滚的那条没有送
}
