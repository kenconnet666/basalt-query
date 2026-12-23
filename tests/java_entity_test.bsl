//*
对照 Java 版 InterceptorTest（自动填创建人、修改人，只碰本租户的）、UpperPropertyTest（属性名大写、和列名不一样）、
pgsql 的 NamedEnumTest（枚举按名字存）、RelationNullValueTest（一对一那边没有行）。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col};

const Doc = query.table("jn_doc").fields(.{
    .id = col.text().length(32).pk(),
    .stars = col.int(),
    .title = col.text().length(50),
    .create_by = col.text().length(32),
    .update_by = col.text().length(32),
    .tenant_id = col.text().length(32),
});

const Kind = enum { book, movie, music };
const Upper = query.table("jn_upper").fields(.{
    .ID = col.text().length(32).pk(),
    .Stars = col.int(),
    .SQLText = col.text().length(50).named("sql_text"),
    .kind = col.of(Kind),
});

const One = query.table("jn_one")
    .fields(.{ .id = col.text().length(32).pk(), .two_id = col.text().length(32).nullable() });
const Two = query.table("jn_two").fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(32) });

const App = query.Schema(.{ Doc, Upper, One, Two }, .{ .One = .{ .two = query.one(Two, .{ .from = .two_id }) } });

// 现在是谁在用、哪个租户
const Current = struct {
    user: []const u8,
    tenant: []const u8,

    pub fn name(_: *Current) []const u8 {
        return "current";
    }

    pub fn filter(self: *Current, f: *query.Filter) void {
        if (f.has("tenant_id")) f.eq("tenant_id", .{ .text = self.tenant });
    }

    pub fn before_insert(self: *Current, row: *query.Values) void {
        if (!row.has("tenant_id")) return;
        row.set("tenant_id", .{ .text = self.tenant });
        row.set("create_by", .{ .text = self.user });
        row.set("update_by", .{ .text = self.user });
    }

    pub fn before_update(self: *Current, set: *query.Values) void {
        if (set.has("update_by")) set.set("update_by", .{ .text = self.user });
    }
};

// InterceptorTest.test3
fn intercepted(db: *const $S, who: *Current) !void {
    const doc = Doc{
        .id = "12345",
        .title = "12345",
        .stars = 12345,
        .create_by = "",
        .update_by = "",
        .tenant_id = ""
    };
    try #expect(try db.insert(Doc).values(&.{doc}).execute() == 1);
    const first = (try db.find(Doc, "12345")).!;
    try #expect(first.create_by == "xiaoming" and first.update_by == "xiaoming" and first.tenant_id == "abc");
    who.user = "xiaoming1";
    try #expect(try db.update(Doc).entity(first).execute() == 1);
    const second = (try db.find(Doc, "12345")).!;
    try #expect(second.create_by == "xiaoming" and second.update_by == "xiaoming1");
    who.user = "xiaoming2";
    try #expect(try db.from(Doc).where(|d| => d.id == "12345").set(.{ .title = "改了" }) == 1);
    const third = (try db.find(Doc, "12345")).!;
    try #expect(third.title == "改了" and third.update_by == "xiaoming2");
    who.tenant = "别的租户";
    try #expect(try db.find(Doc, "12345") == null);
    try #expect(try db.from(Doc).where(|d| => d.id == "12345").set(.{ .title = "x" }) == 0);
    try #expect(try db.from(Doc).where(|d| => d.id == "12345").delete() == 0);
    who.tenant = "abc";
    try #expect(try db.from(Doc).where(|d| => d.id == "12345").delete() == 1);
    try #expect(try db.from(Doc).count() == 0);
}

// UpperPropertyTest、NamedEnumTest
fn names(db: *const $S) !void {
    try #expect(try db.insert(Upper).values(&.{
        .{ .ID = "a", .Stars = 1, .SQLText = "select", .kind = .book },
        .{ .ID = "b", .Stars = 2, .SQLText = "", .kind = .music },
    }).execute() == 2);
    const books = try db.from(Upper).where(|u| => u.kind == .book).to_list();
    try #expect(books.len == 1 and books[0].ID == "a" and books[0].SQLText == "select" and books[0].kind == .book);
    const row = try db.from(Upper).where(|u| => u.SQLText == "select" and u.Stars < 2).single();
    try #expect(row.Stars == 1);
    try #expect(try db.from(Upper).where(|u| => u.ID == "b").set(.{ .Stars = 3, .kind = .movie }) == 1);
    const kinds = try db.from(Upper).order_by(|u| => u.ID).select(|u| => u.kind).to_list();
    try #expect(kinds.len == 2 and kinds[1] == .movie);
}

// RelationNullValueTest.one2oneTest：外键是空的、指着的行没有
fn missing(db: *const $S) !void {
    _ = try db.insert(Two).values(&.{.{ .id = "x", .name = "有" }}).execute();
    _ = try db.insert(One).values(&.{
        .{ .id = "1", .two_id = "x" }, .{ .id = "2", .two_id = null }, .{ .id = "3", .two_id = "没有" },
    }).execute();
    const rows = try db.from(One).order_by(|o| => o.id).select(|o| => .{ .id = o.id, .two = o.two }).to_list();
    try #expect(rows.len == 3 and rows[0].two.!.name == "有" and rows[1].two == null and rows[2].two == null);
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    var who = Current{ .user = "xiaoming", .tenant = "abc" };
    const db = D.session(App, a, &conn, .{ .interceptors = &.{&who as query.Interceptor} });
    for E in .{ Doc, Upper, One, Two } {
        try db.drop_table(E);
        try db.create_table(E);
    }
    try intercepted(&db, &who);
    try names(&db);
    try missing(&db);
}

test "Java InterceptorTest、UpperPropertyTest、NamedEnumTest：填创建人修改人、只碰本租户；大写的属性、枚举按名字存；一对一没有行" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
