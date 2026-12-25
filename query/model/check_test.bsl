// 写库以前的校验：对照 easy-query-ts 的 validators.test.ts，类型本来就管住的那些（枚举、整数、日期、JSON）在这里没有
import std.core.mem;
import std.core.schema;
import std.core.testing;
import ..index as query;
import .col;

const Status = enum { draft, published };
const Address = query.table("").fields(.{ .city = col.text().length(10), .street = col.text().nullable() });
const Shop = query.table("t_shop").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text().length(20),
    .email = col.text().nullable().rule(schema.str().email()),
    .price = col.decimal(d64).digits(8, 2),
    .status = col.of(Status),
    .address = col.embed(Address),
    .rev = col.int().version(),
});

fn said(bad: []const query.Invalid, n: usize, comptime want: []const []const u8) bool {
    if (n != want.len) return false;
    for w in want {
        var found = false;
        for x in bad[0..n] {
            const cut = w.index_of(": ").!;
            found = found or (x.field == w[0..cut] and x.reason == w[cut + 2 ..]);
        }
        if (!found) return false;
    }
    return true;
}

test "校验：一行里的长度按字数、小数位、规则、值对象里的；都对就是 0" {
    var bad: [8]query.Invalid = undefined;
    var x = Shop{
        .name = "一二三四五六七八九十一二三四五六七八九十", .price = 123456.78, .status = .draft, .email = "a@b.co",
        .address = .{ .city = "hz" }
    };
    try #expect(query.check(Shop, &x, &bad) == 0);
    x.price = 1234567.891;
    x.name = "x123456789x123456789x";
    x.email = "nope";
    x.address.city = "very long city";
    const n = query.check(Shop, &x, &bad);
    try #expect(said(&bad, n, &.{
        "name: must be at most 20 characters", "price: must have at most 2 decimal places",
        "price: must have at most 6 integer digits", "email: not an email address",
        "address.city: must be at most 10 characters"
    }));
    x.price = 1e10;
    try #expect(query.check(Shop, &x, &bad) == 4); // 小数点前 11 位
    x.price = 1234567.891;
    // 记不下的只数不记
    var two: [2]query.Invalid = undefined;
    try #expect(query.check(Shop, &x, &two) == 5 and two[0].kind == .too_long and two[0].limit == 20);
}

test "校验：表单只有几个字段、可能没给；改动里的 null 是没给" {
    const Form = struct { name: ?[]const u8 = null, price: ?d64 = null, email: ?[]const u8 = null, id: ?i64 = null };
    var bad: [8]query.Invalid = undefined;
    var n = query.check(Shop, &Form{ .price = 1.5 }, &bad);
    try #expect(said(&bad, n, &.{"name: required"})); // email 可空、id 库里填
    n = query.check_patch(Shop, &Form{ .price = 1.505 }, &bad);
    try #expect(said(&bad, n, &.{"price: must have at most 2 decimal places"}));
    try #expect(query.check_patch(Shop, &Form{ .price = 1.500 }, &bad) == 0); // 末尾的 0 不算
}

test "建表：小数列照写的位数；SQLite 的小数存成文本，不写" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var d = query.ansi;
    try #expect(query.create_table_stmt(Shop, a, d).sql.contains("\"price\" NUMERIC(8, 2) NOT NULL"));
    d.text_decimals = true;
    try #expect(!query.create_table_stmt(Shop, a, d).sql.contains("(8, 2)"));
}
