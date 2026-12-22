//*
`@Encrypted` 的列：AES-256-GCM（每次随机的 nonce），存成文本 `enc1:<base64(nonce ‖ 密文 ‖ 标签)>`；附加数据是“表.列”
（密文挪到别的表、别的列解不开）。密钥挂在会话上（`DataKey`：名字 → 32 字节），字段上 `@Encrypted(.{ .key = "pii" })` 按名字取，
不写是 "default"。同一个值每次加密结果不同：加密的列不能当条件、排序、联接用（翻译时报 encrypted_column_in_sql）。
*//

import .arrays.{parse_array};
import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import std.core.base64;
import std.core.json;
import std.crypto.{Aes256Gcm, Hmac, Sha256, random_bytes};

/// 会话上的一把数据密钥
pub const DataKey = struct { name: []const u8, key: [32]u8 };

/// 一个加密列在结果里的样子：用哪把密钥、附加数据（表.列）
pub const EncCol = struct { key: []const u8, ad: []const u8 };

const prefix = "enc1:";

pub fn find_key(keys: []const DataKey, name: []const u8) ?[32]u8 {
    for k in keys {
        if (k.name == name) return k.key;
    }
    return null;
}

/// 加密成存进列里的文本
pub fn seal(a: mem.Allocator, key: [32]u8, ad: []const u8, plain: []const u8) []const u8 {
    var nonce: [12]u8 = undefined;
    random_bytes(&nonce);
    return seal_with(a, key, ad, plain, nonce);
}

/// 确定性的加密（@Encrypted(.{ .deterministic = true })）：nonce = HMAC-SHA256(密钥, 附加数据 ‖ 0 ‖ 明文) 的前 12 字节——同一个值、同一列总是同一个密文
pub fn seal_det(a: mem.Allocator, key: [32]u8, ad: []const u8, plain: []const u8) []const u8 {
    const msg = mem.alloc(a, u8, ad.len + 1 + plain.len);
    defer mem.free(a, msg);
    for c, i in ad, [0..) { msg[i] = c; }
    msg[ad.len] = 0;
    for c, i in plain, [0..) { msg[ad.len + 1 + i] = c; }
    var mac: [32]u8 = undefined;
    Hmac(Sha256).create(&mac, msg, &key);
    var nonce: [12]u8 = undefined;
    for i in [0..12) { nonce[i] = mac[i]; }
    return seal_with(a, key, ad, plain, nonce);
}

//*
能搜索的加密列（.searchable()）：确定性的密文后面接 `|` 和一串片段的指纹——从每个字起取够 4 个半角宽的一段（ASCII 算 1，别的算 2：两个汉字、
四个数字），HMAC 取 48 位写成 12 个十六进制。搜一段文本就是搜它的指纹串：段是一个字一个字滑过去的，连着的文本指纹也连着、先后一样，所以
包含、开头、结尾都是对这一串的 LIKE。代价：库里看得出两行有没有一样的片段（同样的片段指纹一样），列也长（每个字 12 个字节）
*//
pub fn seal_searchable(a: mem.Allocator, key: [32]u8, ad: []const u8, plain: []const u8) []const u8 {
    const sealed = seal_det(a, key, ad, plain);
    const marks = grams(a, key, ad, plain) ?? "";
    return fmt.alloc_print(a, $"{sealed}|{marks}");
}

const gram_width: usize = 4;

/// 文本的指纹串；不够一段的是 null（搜不了）
pub fn grams(a: mem.Allocator, key: [32]u8, ad: []const u8, text: []const u8) ?[]const u8 {
    var out = List(u8).init(a);
    var at: usize = 0;
    while (at < text.len) : (at = next_char(text, at)) {
        var end = at;
        var wide: usize = 0;
        while (end < text.len and wide < gram_width) : (end = next_char(text, end)) {
            wide += if (text[end] < 0x80) 1 else 2;
        }
        if (wide < gram_width) break;
        const msg = fmt.alloc_print(a, $"gram\x00{ad}\x00{text[at..end]}"); // 开头和 seal_det 的（表.列）分得开
        defer mem.free(a, msg);
        var mac: [32]u8 = undefined;
        Hmac(Sha256).create(&mac, msg, &key);
        for b in mac[0..6] {
            out.push("0123456789abcdef"[b >> 4]);
            out.push("0123456789abcdef"[b & 15]);
        }
    }
    if (out.items.len == 0) {
        out.deinit();
        return null;
    }
    return out.to_owned_slice();
}

// UTF-8 的下一个字从哪开始
fn next_char(s: []const u8, at: usize) usize {
    var i = at + 1;
    while (i < s.len and (s[i] & 0xc0) == 0x80) i += 1;
    return i;
}

fn seal_with(a: mem.Allocator, key: [32]u8, ad: []const u8, plain: []const u8, nonce: [12]u8) []const u8 {
    const raw = mem.alloc(a, u8, 12 + plain.len + 16);
    defer mem.free(a, raw);
    for i in [0..12) { raw[i] = nonce[i]; }
    var tag: [16]u8 = undefined;
    Aes256Gcm.encrypt(raw[12 .. 12 + plain.len], &tag, plain, ad, nonce, key);
    for i in [0..16) { raw[12 + plain.len + i] = tag[i]; }
    const out = mem.alloc(a, u8, prefix.len + base64.encoded_len(raw.len));
    for ch, i in prefix, [0..) { out[i] = ch; }
    _ = base64.encode(out[prefix.len..], raw);
    return out;
}

/// 列里的文本解密成原文；不是这个格式、密钥或附加数据不对报错（error.authentication_failed）
pub fn open(a: mem.Allocator, key: [32]u8, ad: []const u8, text: []const u8) ![]const u8 {
    if (!text.starts_with(prefix)) return error.not_encrypted;
    var body = text[prefix.len..];
    if (body.index_of_byte('|')) |i| body = body[0..i]; // 后面是片段的指纹
    const raw = mem.alloc(a, u8, body.len / 4 * 3 + 3);
    defer mem.free(a, raw);
    const n = try base64.decode(raw, body);
    if (n < 12 + 16) return error.bad_ciphertext;
    var nonce: [12]u8 = undefined;
    for i in [0..12) { nonce[i] = raw[i]; }
    var tag: [16]u8 = undefined;
    for i in [0..16) { tag[i] = raw[n - 16 + i]; }
    const plain = mem.alloc(a, u8, n - 28);
    errdefer mem.free(a, plain);
    try Aes256Gcm.decrypt(plain, raw[12 .. n - 16], tag, ad, nonce, key);
    return plain;
}

/// 结果游标外面包一层：加密的列（items 里 enc 不是 null 的）读成文本时先解密；别的照转。decode 只要 column(T, i)
// T 只能从 JSON 列来：结构体（没有 parse 的）、除文本以外的切片，或者它们的可空
pub fn json_only(T: type) bool {
    const U = if (#type_kind(T) == .optional) #elem(T) else T;
    if (#type_kind(U) == .struct_) return !#has_method(U, "parse") and !#has_decl(U, "DbType");
    if (#type_kind(U) == .slice) return U != []const u8 and U != []u8;
    return false;
}

// 数组列：T 是 []const E 或 ?[]const E（别的类型走不到，那一支编译期剪掉）
fn array_of(T: type, a: mem.Allocator, raw: ?[]const u8) !T {
    const U = if (#type_kind(T) == .optional) #elem(T) else T;
    if (comptime #type_kind(U) != .slice) {
        return error.not_a_json_column;
    } else if (comptime json_only(#elem(U))) { // 元素是没有文本写法的结构体、切片：只能是 JSON 列（col.json([]const Item)）
        return error.not_a_json_column;
    } else if (comptime #type_kind(T) == .optional) {
        const text = raw ?? return null;
        return try parse_array(#elem(U), a, text);
    } else {
        return try parse_array(#elem(U), a, raw ?? return error.unexpected_null);
    }
}

/// 读出来的一列要怎么转：解密（@Encrypted）、按 JSON 解析成字段的类型（@Column(.{ .store = .json })）
pub const ColXform = struct { enc: ?EncCol = null, json: bool = false, array: bool = false }; // array：数组列的文本拆成元素

pub fn Decrypting(R: type) type {
    return struct {
        inner: *R,
        a: mem.Allocator,
        cols: []const ColXform,
        keys: []const DataKey,

        pub fn column(self: *const Self, T: type, i: i32) !T {
            const k = i as usize;
            const enc: ?EncCol = if (k < self.cols.len) self.cols[k].enc else null;
            if (comptime json_only(T)) {
                // 驱动读不了的结构体、切片（没有 parse 的；Date、Uuid 这些驱动自己按文本解析）：JSON 列，读文本再解析（别的类型的这一支编译期剪掉）
                if (k >= self.cols.len or !(self.cols[k].json or self.cols[k].array)) return error.not_a_json_column;
                const raw = try self.inner.column(?[]const u8, i);
                if (self.cols[k].array) return array_of(T, self.a, raw);
                if (#type_kind(T) == .optional) {
                    const text = raw ?? return null;
                    return try json.parse(#elem(T), self.a, text, .{});
                } else {
                    const text = raw ?? return error.unexpected_null;
                    return try json.parse(T, self.a, text, .{});
                }
            }
            if (T == []const u8 or T == ?[]const u8) { // 别的类型的这一支编译期剪掉（每一列都按它的类型来问）
                if (enc) |ec| {
                    const raw = try self.inner.column(?[]const u8, i);
                    const text = raw ?? (if (T == ?[]const u8) return null else return error.unexpected_null);
                    const key = find_key(self.keys, ec.key) ?? return error.key_missing;
                    return try open(self.a, key, ec.ad, text);
                }
            } else if (enc != null) {
                return error.encrypted_needs_text; // 加密的列读成了别的类型
            }
            return self.inner.column(T, i);
        }
    };
}

test "加密列：seal / open 来回；附加数据、密钥不对解不开；同一个值每次不一样" {
    const a = std_testing.allocator();
    const key = filled(7);
    const x = seal(a, key, "users.ssn", "123-45-6789");
    defer mem.free(a, x);
    const y = seal(a, key, "users.ssn", "123-45-6789");
    defer mem.free(a, y);
    try #expect(x.starts_with("enc1:") and x != y);
    const back = try open(a, key, "users.ssn", x);
    defer mem.free(a, back);
    try #expect(back == "123-45-6789");
    try #expect(if (open(a, key, "users.name", x)) |p| (blk_free(a, p)) else |_| true);
    const other = filled(8);
    try #expect(if (open(a, other, "users.ssn", x)) |p| (blk_free(a, p)) else |_| true);
}

test "能搜索的加密列：片段的指纹连着、先后一样；同一个值密文一样；不够一段的没有" {
    var arena = mem.Arena.init(std_testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const key = filled(7);
    const x = seal_searchable(a, key, "users.phone", "12345678901");
    try #expect(x == seal_searchable(a, key, "users.phone", "12345678901")
        and try open(a, key, "users.phone", x) == "12345678901");
    try #expect(x.contains(grams(a, key, "users.phone", "34567").!)
        and x.ends_with(grams(a, key, "users.phone", "8901").!));
    try #expect(!x.contains(grams(a, key, "users.phone", "3457").!) and grams(a, key, "users.phone", "345") == null);
    try #expect(grams(a, key, "users.addr", "3456").! != grams(a, key, "users.phone", "3456").!); // 别的列的指纹不一样
    const y = seal_searchable(a, key, "users.addr", "浙江省绍兴市2-102");
    try #expect(y.contains(grams(a, key, "users.addr", "绍兴").!)
        and y.contains(grams(a, key, "users.addr", "市2-1").!)
        and grams(a, key, "users.addr", "绍") == null);
    try #expect(try open(a, key, "users.phone", seal_searchable(a, key, "users.phone", "")) == "");
}

fn filled(b: u8) [32]u8 {
    var k: [32]u8 = undefined;
    for *x in k[0..] { x.* = b; }
    return k;
}

// 解开了（不该）：放掉、给 false
fn blk_free(a: mem.Allocator, p: []const u8) bool {
    mem.free(a, p);
    return false;
}

import std.core.testing as std_testing;
