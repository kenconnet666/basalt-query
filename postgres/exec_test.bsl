// Plan / LINQ → SQL → 真 PostgreSQL（WSL 里的容器 127.0.0.1:55432；没有就跳过）→ 结构体
import std.core.testing;
import std.core.mem;
import std.core.time;
import std.core.bytes;
import std.io;
import postgres;
import query;
import query.{Table, Pk, has_many};

@Table(.{ .name = "persons_t" })
const Person = struct { id: i64, name: []const u8, age: ?i32 };

fn open(a: mem.Allocator) ?postgres.Conn {
    return postgres.Conn.connect(a, io.blocking(), io.Address.localhost(55432), .{ .user = "basalt", .password = "basalt", .database = "basalt" }) catch null;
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
    const q = from p in persons where p.age >= min_age and p.name != "dee" orderby p.name descending select .{ .name = p.name, .age = p.age };
    const rows = try fetch(a, &conn, q);
    try #expect(rows.len == 1 and rows[0].name == "ada" and rows[0].age.! == 36);
    // take / skip
    const page = try fetch(a, &conn, (from p in persons orderby p.name select .{ .name = p.name }).skip(1).take(2));
    try #expect(page.len == 2 and page[0].name == "bob" and page[1].name == "cy");
}

@Table(.{ .name = "ver_t" })
const VerRow = struct { @Pk id: i64, name: []const u8, age: ?i32 };

test "verify：实体和表结构对照" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    var r0 = try conn.query("drop table if exists ver_t");
    r0.deinit();
    var r1 = try conn.query("create table ver_t(id bigint primary key, name text, age integer)");
    r1.deinit();
    // name 是 []const u8（NOT NULL），库里的 name 可空：对不上；age ?i32 对得上
    const issues = try verify(a, &conn, VerRow);
    try #expect(issues.len == 1 and issues[0].field == "name" and issues[0].what == .nullable_mismatch);
}

const PgOpts = struct { port: u16 };

fn pg_connect(a: mem.Allocator, o: PgOpts) !postgres.Conn {
    return postgres.Conn.connect(a, io.blocking(), io.Address.localhost(o.port), .{ .user = "basalt", .password = "basalt", .database = "basalt" });
}

test "连接池：真 PostgreSQL 连接借出去用、还回来再用" {
    var pool = query.Pool(postgres.Conn, PgOpts).init(testing.allocator(), 2, .{ .port = 55432 }, pg_connect);
    defer pool.deinit();
    var h = pool.acquire() catch return; // 没有容器就跳过
    var r = try h.conn().query("select 41 + 1");
    try #expect(r.get(0, 0).! == "42");
    r.deinit();
    h.release();
    var h2 = try pool.acquire();
    try #expect(pool.size() == 1); // 还回去的被重用，没有再连
    h2.release();
}


@Table(.{ .name = "events_t" })
const Event = struct { @Pk id: bytes.Uuid, title: []const u8, day: time.Date, at: ?time.DateTime };

test "LINQ：Date / DateTime / Uuid 字段和参数" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    var r0 = try conn.query("drop table if exists events_t");
    r0.deinit();
    var r1 = try conn.query("create table events_t(id uuid primary key, title text, day date, at timestamptz)");
    r1.deinit();
    var r2 = try conn.query("insert into events_t values ('550e8400-e29b-41d4-a716-446655440000', 'launch', '2026-12-20', '2026-12-20T10:00:00Z'), ('11111111-1111-4111-8111-111111111111', 'review', '2026-12-25', null)");
    r2.deinit();
    const events = query.Source(Event){};
    const since = time.Date{ .year = 2026, .month = 12, .day = 22 };
    const q = from e in events where e.day >= since select .{ .id = e.id, .title = e.title, .at = e.at };
    const rows = try fetch(a, &conn, q);
    try #expect(rows.len == 1 and rows[0].title == "review" and rows[0].at == null and rows[0].id.version() == 4);
    const target = try bytes.Uuid.parse("550e8400-e29b-41d4-a716-446655440000");
    const q2 = from e in events where e.id == target select .{ .title = e.title, .day = e.day, .at = e.at };
    const r3 = try fetch(a, &conn, q2);
    try #expect(r3.len == 1 and r3[0].title == "launch" and r3[0].day.day == 20 and r3[0].at.!.hour == 10);
}

@Table(.{ .name = "posts_n" })
const PostN = struct { id: i64, author_id: i64, title: []const u8 };

@Table(.{ .name = "authors_n" })
const AuthorN = struct {
    @Pk id: i64,
    name: []const u8,

    pub const relations = comptime .{
        .posts = has_many(PostN, .{ .to = &.{"author_id"} }),
    };
};

test "LINQ：嵌套投影（一对多的子列表，两条查询）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = open(testing.allocator()) ?? return;
    defer conn.close();
    const setup = [_][]const u8{ "drop table if exists posts_n", "drop table if exists authors_n", "create table authors_n(id bigint primary key, name text)", "create table posts_n(id bigint primary key, author_id bigint, title text)", "insert into authors_n values (1, 'ada'), (2, 'bob'), (3, 'cy')", "insert into posts_n values (1, 1, 'z-first'), (2, 1, 'a-second'), (3, 2, 'only'), (4, 9, 'orphan')" };
    for sql in setup {
        var r = try conn.query(sql);
        r.deinit();
    }
    const authors = query.Source(AuthorN){};
    const q = from u in authors orderby u.name select .{ .name = u.name, .posts = from p in u.posts orderby p.title select .{ .title = p.title } };
    const rows = try fetch(a, &conn, q);
    try #expect(rows.len == 3);
    try #expect(rows[0].name == "ada" and rows[0].posts.items.len == 2 and rows[0].posts.items[0].title == "a-second" and rows[0].posts.items[1].title == "z-first");
    try #expect(rows[1].posts.items.len == 1 and rows[1].posts.items[0].title == "only" and rows[2].posts.items.len == 0);
}
