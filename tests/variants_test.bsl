//*
多态的值对象：字段是带标签的联合，表里一列标签、每个变体的字段各一列。对应 easy-query-ts 的 union.test.ts（entity.union）——
那边是一张表的几种行，这里是行里的一个联合字段：读出来直接 switch，写错变体的字段是编译错误。
*//
import std.core.testing;
import std.core.mem;
import std.core.fmt;
import query;
import query.{col};
import query_sqlite.{sqlite_dialect};

const Card = struct { card_no: []const u8, holder: ?[]const u8 };
const Method = union(enum) { card: Card, wechat: struct { open_id: []const u8, fee: i32 }, cash };

const VaPayment = query.Entity(query.table("va_payments")
    .fields(.{
        .id = col.bigint().pk(),
        .amount = col.bigint(),
        .method = col.embed(Method),
        .refund = col.embed(Method).nullable().prefix("r_")
    }));

fn label(a: mem.Allocator, m: Method) []const u8 {
    return switch (m) {
        .card => |c| fmt.alloc_print(a, $"card {c.card_no}"),
        .wechat => |w| fmt.alloc_print(a, $"wechat {w.open_id}"),
        .cash => "cash",
    };
}

test "建表：标签列，各变体的列都可空" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const sql = (try query.create_table_stmts(VaPayment, arena.allocator(), sqlite_dialect))[0].sql;
    try #expect(sql.contains("\"method\" TEXT NOT NULL, \"method_card_card_no\" TEXT, \"method_card_holder\" TEXT, \"method_wechat_open_id\" TEXT, \"method_wechat_fee\" INTEGER, \"refund\" TEXT, \"r_card_no\" TEXT"));
}

fn variants_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(query.NoSchema, a, &conn, .{});
    db.drop_table(VaPayment) catch {};
    try db.create_table(VaPayment);
    _ = try db.insert(VaPayment).values(&.{
        .{ .id = 1, .amount = 10, .method = .{ .card = .{ .card_no = "4111", .holder = null } }, .refund = .cash },
        .{ .id = 2, .amount = 2, .method = .{ .wechat = .{ .open_id = "o-1", .fee = 3 } }, .refund = null },
        .{ .id = 3, .amount = 5, .method = .cash, .refund = .{ .card = .{ .card_no = "5", .holder = "ada" } } },
    }).execute();
    const all = try db.from(VaPayment).order_by(|p| => p.id).to_list();
    try #expect(all.len == 3
        and label(a, all[0].method) == "card 4111"
        and label(a, all[1].method) == "wechat o-1"
        and label(a, all[2].method) == "cash");
    try #expect(all[0].method.card.holder == null
        and all[1].method.wechat.fee == 3
        and all[0].refund.! == .cash
        and all[1].refund == null
        and all[2].refund.!.card.holder.! == "ada");
    // 条件：是哪个变体、变体的字段；select 变体的一列
    const cards = try db.from(VaPayment).where(|p| => p.method == .card).select(|p| => p.method.card.card_no).to_list();
    try #expect(cards.len == 1 and cards[0] == "4111");
    try #expect(try db.from(VaPayment).where(|p| => p.method != .card and p.method.wechat.fee > 2).count() == 1);
    try #expect(try db.from(VaPayment).where(|p| => p.refund == null).count() == 1);
    // 改成别的变体：原来那个变体的列清空
    var row = all[0];
    row.method = .{ .wechat = .{ .open_id = "o-2", .fee = 0 } };
    try #expect(try db.update(VaPayment).entity(row).execute() == 1);
    try #expect(try db.from(VaPayment).where(|p| => p.id == 1 and p.method.card.card_no == null).count() == 1);
    try #expect(try db.from(VaPayment)
        .where(|p| => p.id == 2)
        .set(.{ .method = Method{ .card = .{ .card_no = "6", .holder = null } } }) == 1);
    try #expect(label(a, (try db.find_or_error(VaPayment, 2)).method) == "card 6");
    // 只改变了的：两行的联合按值比
    const before = try db.find_or_error(VaPayment, 3);
    var after = before;
    after.refund = .{ .card = .{ .card_no = "5", .holder = "bob" } };
    try #expect(try (try db.update(VaPayment).changes(before, after)).execute() == 1);
    try #expect((try db.find_or_error(VaPayment, 3)).refund.!.card.holder.! == "bob");
    // 列表请求
    const page = try db.from(VaPayment)
        .table(try query.parse_table_request(a, &.{
            .{ "filter.method", "card" },
            .{ "sort", "method.card.card_no" }
        }));
    try #expect(page.total == 1 and label(a, page.rows[0].method) == "card 6");
    // 库里的标签不认得：报错，不猜
    try D.setup(&conn, "update va_payments set method = 'cheque' where id = 3");
    if (db.find(VaPayment, 3)) |_| try #expect(false) else |e| try #expect(e == error.unknown_variant);
}

test "多态的值对象：写入、读出、按变体筛、换变体、列表请求" for d in dbs {
    switch (d) {
        .sqlite => try variants_case(Sqlite),
        .postgres => try variants_case(Postgres),
        .mysql => try variants_case(Mysql),
    }
}
