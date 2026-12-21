//*
`@Encrypted` 的列：AES-256-GCM（每次随机的 nonce），存成文本 `enc1:<base64(nonce ‖ 密文 ‖ 标签)>`；附加数据是“表.列”
（密文挪到别的表、别的列解不开）。密钥挂在会话上（`DataKey`：名字 → 32 字节），字段上 `@Encrypted(.{ .key = "pii" })` 按名字取，
不写是 "default"。同一个值每次加密结果不同：加密的列不能当条件、排序、联接用（翻译时报 encrypted_column_in_sql）。
*//

import std.core.mem;
import std.core.base64;
import std.crypto.{Aes256Gcm, random_bytes};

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
    const body = text[prefix.len..];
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
pub fn Decrypting(R: type) type {
    return struct {
        inner: *R,
        a: mem.Allocator,
        cols: []const ?EncCol,
        keys: []const DataKey,

        pub fn column(self: *const Self, T: type, i: i32) !T {
            const k = i as usize;
            const enc: ?EncCol = if (k < self.cols.len) self.cols[k] else null;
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
