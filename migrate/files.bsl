//*
迁移文件的名字和内容（docs/design.md 第 6 节）：
    V001__create_users.sql          版本号 + 两个下划线 + 描述；版本是整数，按数值比（V2 在 V10 前）
    V003__x.postgres.sql            按方言覆盖：这个方言用它，别的方言用没后缀的
    R__views.sql                    可重复的：内容（校验和）变了就重跑，排在所有版本之后
校验和是文件内容的 SHA-256（十六进制）；换行统一成 \n 再算，Windows 和 Linux 检出的同一个文件校验和一样。
*//

import std.core.mem;
import std.core.collections.{List};
import std.crypto;

pub const Kind = enum { versioned, repeatable };

pub const Parsed = struct {
    kind: Kind,
    version: u64, // repeatable 是 0
    description: []const u8, // 下划线换成空格
    dialect: ?[]const u8, // V003__x.postgres.sql 的 postgres
};

pub const Migration = struct {
    kind: Kind,
    version: u64,
    description: []const u8,
    sql: []const u8,
    checksum: [64]u8,
};

const dialects = [_][]const u8{ "postgres", "sqlite", "mysql" };

/// 文件名 → 版本、描述、方言；不是迁移文件（不是 .sql、前缀不对）给 null
pub fn parse_name(a: mem.Allocator, file: []const u8) ?Parsed {
    if (!ends_with(file, ".sql")) return null;
    var stem = file[0 .. file.len - 4];
    var dialect: ?[]const u8 = null;
    for d in dialects {
        if (ends_with(stem, d) and stem.len > d.len and stem[stem.len - d.len - 1] == '.') {
            dialect = d;
            stem = stem[0 .. stem.len - d.len - 1];
            break;
        }
    }
    const sep = find(stem, "__") ?? return null;
    const head = stem[0..sep];
    const desc = stem[sep + 2 ..];
    if (desc.len == 0 or head.len == 0) return null;
    const text = mem.dupe(a, u8, desc);
    for *c in text {
        if (c.* == '_') c.* = ' ';
    }
    if (head == "R") return .{ .kind = .repeatable, .version = 0, .description = text, .dialect };
    if (head[0] != 'V' or head.len < 2) return null;
    var v: u64 = 0;
    for c in head[1..] {
        if (c < '0' or c > '9') return null;
        v = v * 10 + (c - '0') as u64;
    }
    return .{ .kind = .versioned, .version = v, .description = text, .dialect };
}

fn ends_with(s: []const u8, suffix: []const u8) bool {
    return s.len >= suffix.len and s[s.len - suffix.len ..] == suffix;
}

fn find(s: []const u8, needle: []const u8) ?usize {
    if (s.len < needle.len) return null;
    var i: usize = 0;
    while (i + needle.len <= s.len) {
        if (s[i .. i + needle.len] == needle) return i;
        i += 1;
    }
    return null;
}

/// 换行统一成 \n 后的 SHA-256，十六进制
pub fn checksum_of(a: mem.Allocator, sql: []const u8) [64]u8 {
    var norm = List(u8).init(a);
    defer norm.deinit();
    for c, i in sql, [0..) {
        if (c == '\r' and i + 1 < sql.len and sql[i + 1] == '\n') continue;
        norm.push(c);
    }
    const d = crypto.Sha256.hash(norm.items);
    var out: [64]u8 = undefined;
    const hex = "0123456789abcdef";
    for byte, i in d, [0..) {
        out[i * 2] = hex[byte >> 4];
        out[i * 2 + 1] = hex[byte & 15];
    }
    return out;
}

/// 一个文件 → Migration；不是迁移文件、或者是别的方言的覆盖版本给 null
pub fn load(a: mem.Allocator, file: []const u8, sql: []const u8, dialect: []const u8) ?Migration {
    const p = parse_name(a, file) ?? return null;
    if (p.dialect) |d| {
        if (d != dialect) return null;
    }
    return .{
        .kind = p.kind,
        .version = p.version,
        .description = p.description,
        .sql = sql,
        .checksum = checksum_of(a, sql)
    };
}
