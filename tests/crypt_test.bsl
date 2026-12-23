//*
能搜索的加密列（col.text().encrypted("pii").searchable()）：库里只有密文和片段的指纹，contains / starts_with / ends_with 和相等都能查。
对应 Java 版 EncryptionTest 的 phoneTest … phoneTest4、test5、test6（supportQueryLike）。
*//
import std.core.testing;
import std.core.mem;
import std.core.collections.{List};
import query;
import query.{col};

const CrUser = query.Entity(query.table("cr_users").fields(.{
    .id = col.bigint().pk(),
    .phone = col.text().encrypted("pii").searchable(),
    .address = col.text().encrypted("pii").searchable().nullable(),
    .id_card = col.text().encrypted("pii").deterministic(), // 只能比相等：contains 是编译错误
}));

fn filled(b: u8) [32]u8 {
    var k: [32]u8 = undefined;
    for *x in &k { x.* = b; }
    return k;
}

fn crypt_case(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const keys = [_]query.DataKey{.{ .name = "pii", .key = filled(9) }};
    const db = D.session(query.NoSchema, arena.allocator(), &conn, .{ .keys = &keys });
    db.drop_table(CrUser) catch {};
    try db.create_table(CrUser);
    _ = try db.insert(CrUser).values(&.{
        .{
            .id = 1,
            .phone = "12345678901",
            .address = "浙江省绍兴市越城区城市广场旁边2-102",
            .id_card = "33068219900101"
        },
        .{ .id = 2, .phone = "18888888800", .address = null, .id_card = "33068219900102" },
        .{ .id = 3, .phone = "18888888812", .address = "杭州", .id_card = "33068219900103" },
    }).execute();
    const raw = try db.sql_query("select phone from cr_users where id = 1", .{}, []const u8);
    try #expect(!raw[0].contains("3456") and raw[0].starts_with("enc1:")); // 库里没有明文
    const one = try db.find_or_error(CrUser, 1);
    try #expect(one.phone == "12345678901" and one.address.! == "浙江省绍兴市越城区城市广场旁边2-102");
    // 相等、包含、开头、结尾；参数和字面量
    const mid: []const u8 = "34567";
    try #expect((try db.from(CrUser).where(|u| => u.phone.contains(mid)).to_list()).len == 1);
    try #expect(try db.from(CrUser).where(|u| => u.phone == "12345678901").count() == 1);
    try #expect(try db.from(CrUser).where(|u| => u.phone.starts_with("188888888")).count() == 2
        and try db.from(CrUser).where(|u| => u.phone.starts_with("8888")).count() == 0);
    try #expect(try db.from(CrUser).where(|u| => u.phone.ends_with("8800")).count() == 1
        and try db.from(CrUser).where(|u| => u.phone.ends_with("8888")).count() == 0);
    try #expect(try db.from(CrUser).where(|u| => !u.phone.contains("8888")).count() == 1);
    const town: []const u8 = "绍兴";
    try #expect(try db.from(CrUser).where(|u| => u.address.contains(town)).count() == 1
        and try db.from(CrUser).where(|u| => u.address.ends_with("2-102")).count() == 1);
    try #expect(try db.from(CrUser).where(|u| => u.address.starts_with("浙江省绍兴市")).count() == 1);
    // 太短的搜不了：报错，不悄悄给空的
    const short: []const u8 = "绍";
    if (db.from(CrUser).where(|u| => u.address.contains(short)).count()) |_| try #expect(false)
    else |e| try #expect(e == error.encrypted_search_too_short);
    // 改了以后按新的搜：按行改、按条件改
    var row = one;
    row.phone = "13232323321";
    try #expect(try db.update(CrUser).entity(row).execute() == 1
        and try db.from(CrUser).where(|u| => u.phone.contains("23233")).count() == 1);
    try #expect(try db.from(CrUser).where(|u| => u.id == 1).set(.{ .phone = "19876543210" }) == 1);
    try #expect(try db.from(CrUser).where(|u| => u.phone.contains("9876")).count() == 1
        and try db.from(CrUser).where(|u| => u.phone.contains("2323")).count() == 0);
    const phones = try db.from(CrUser).where(|u| => u.id == 1).select(|u| => u.phone).to_list();
    try #expect(phones[0] == "19876543210");
    try round_trips(&db, arena.allocator());
}

// StringCharSegmentTest2、3，StringCharSegmentSm4Test2：随便什么字（中文、表情、空的）加密再读出来还是它，随便取一段都搜得到
fn round_trips(db: *const $S, a: mem.Allocator) !void {
    const pieces = [_][]const u8{
        "a", "Z", "7", " ", "'", "\\", "%", "_", "\n", "\x01", "é", "中", "哈", "✅", "❤\u{FE0F}", "👨‍👩‍👧",
        "\u{10FFFF}"
    };
    var seed: u32 = 20261222;
    var rows: [60]CrUser = undefined;
    for *r, i in &rows, [0..) {
        var s = List(u8).init(a);
        for _ in [0..i) {
            seed = seed *% 1103515245 +% 12345;
            s.append_slice(pieces[(seed >> 16) as usize % pieces.len]);
        }
        r.* = .{ .id = 100 + i as i64, .phone = s.to_owned_slice(), .address = null, .id_card = "x" };
    }
    try #expect(try db.insert(CrUser).values(&rows).execute() == rows.len);
    const back = try db.from(CrUser).where(|u| => u.id >= 100).order_by(|u| => u.id).to_list();
    try #expect(back.len == rows.len);
    for *r, i in back, [0..) { try #expect(r.phone == rows[i].phone); }
    for i in ([_]usize{ 20, 35, 59 }) {
        const whole = rows[i].phone;
        var lo = whole.len / 3; // 从一个字的开头到另一个字的开头
        while (whole[lo] & 0xc0 == 0x80) lo += 1;
        var hi = whole.len * 2 / 3;
        while (whole[hi] & 0xc0 == 0x80) hi += 1;
        const part = whole[lo..hi];
        const found = try db.from(CrUser).where(|u| => u.phone.contains(part)).select(|u| => u.id).to_list();
        try #expect(found.contains(rows[i].id));
    }
}

test "能搜索的加密列：相等、包含、开头、结尾，中文，改了以后按新的搜，太短的报错" for d in dbs {
    switch (d) {
        .sqlite => try crypt_case(Sqlite),
        .postgres => try crypt_case(Postgres),
        .mysql => try crypt_case(Mysql),
    }
}
