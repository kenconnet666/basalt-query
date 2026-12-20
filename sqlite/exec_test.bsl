// Plan → SQL → 真 SQLite（:memory:）→ 结构体：端到端
import std.core.testing;
import std.core.mem;
import sqlite;
import query;
import query.{Select, col, int, text, bin};
import .dialect.{sqlite_dialect};

const Row = struct { name: []const u8, age: ?i64 };

test "端到端：建表、插入、按条件查" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table users(id integer primary key, name text, age integer)");
    try db.exec("insert into users(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");

    const age = col("age");
    const sel = Select{
        .items = &.{ .{ .expr = col("name") }, .{ .expr = age } },
        .from = .{ .name = "users" },
        .where = bin(a, .and_, bin(a, .gt, age, int(18)), bin(a, .ne, col("name"), text("dee"))),
        .order = &.{.{ .expr = age, .desc = true }},
    };
    const rows = try all(a, &db, try query.select(a, sqlite_dialect, sel), Row);
    try #expect(rows.len == 2);
    try #expect(rows[0].name == "ada" and rows[0].age.! == 36);
    try #expect(rows[1].name == "cy" and rows[1].age.! == 20);
}

test "分页和空值" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table users(id integer primary key, name text, age integer)");
    try db.exec("insert into users(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");
    const sel = Select{
        .items = &.{ .{ .expr = col("name") }, .{ .expr = col("age") } },
        .from = .{ .name = "users" },
        .order = &.{.{ .expr = col("name") }},
        .limit = 2,
        .offset = 1,
    };
    const rows = try all(a, &db, try query.select(a, sqlite_dialect, sel), Row);
    try #expect(rows.len == 2 and rows[0].name == "bob" and rows[0].age == null and rows[1].name == "cy");
}

// 用 LINQ 写：from … where … orderby … select 在 SQL 数据源上翻成节点树，经 translate / render / SQLite 跑
const Person = struct { id: i64, name: []const u8, age: ?i32 };

test "LINQ：from where orderby select，参数取外面的变量" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    try db.exec("insert into persons(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");

    const persons = query.Source(Person){};
    const min_age: i32 = 21;
    const q = from p in persons where p.age >= min_age and p.name != "dee" orderby p.name descending select .{ .name = p.name, .age = p.age };
    const names = try fetch(a, &db, q);
    try #expect(names.len == 1 and names[0].name == "ada" and names[0].age.! == 36);
}

test "LINQ：take / skip 分页" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var db = try sqlite.Db.open(":memory:");
    defer db.close();
    try db.exec("create table persons(id integer primary key, name text, age integer)");
    try db.exec("insert into persons(name, age) values ('ada', 36), ('bob', null), ('cy', 20), ('dee', 52)");
    const persons = query.Source(Person){};
    const q = from p in persons orderby p.name select .{ .name = p.name };
    const page = try fetch(a, &db, q.skip(1).take(2));
    try #expect(page.len == 2 and page[0].name == "bob" and page[1].name == "cy");
}
