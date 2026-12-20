//*
把一个迁移文件拆成一条条语句（按 ; 分）：跳过字符串（'…' "…" `…`，里面的 '' 是转义的引号）、-- 行注释和 /* */ 注释里的 ;。
给不能一次发多条语句的数据库用（MySQL 的 COM_QUERY 默认只收一条）；PG 和 SQLite 一次整个文件发就行。
不处理 MySQL 的 DELIMITER 命令和 PG 的 $$ 函数体（里面有 ; 的存储过程）：这类文件按数据库自己的客户端跑。
*//

import std.core.mem;
import std.core.collections.{List};

/// 每条语句去掉首尾空白；空的（只有注释或空白）不要
pub fn split_statements(a: mem.Allocator, sql: []const u8) []const []const u8 {
    var out = List([]const u8).init(a);
    var start: usize = 0;
    var i: usize = 0;
    while (i < sql.len) {
        const ch = sql[i];
        if (ch == '\'' or ch == '"' or ch == '`') {
            i += 1;
            while (i < sql.len) {
                if (sql[i] == ch) {
                    if (i + 1 < sql.len and sql[i + 1] == ch) {
                        i += 2;
                        continue;
                    }
                    break;
                }
                i += 1;
            }
        } else if (ch == '-' and i + 1 < sql.len and sql[i + 1] == '-') {
            while (i < sql.len and sql[i] != '\n') i += 1;
            continue;
        } else if (ch == '/' and i + 1 < sql.len and sql[i + 1] == '*') {
            i += 2;
            while (i + 1 < sql.len and !(sql[i] == '*' and sql[i + 1] == '/')) i += 1;
            i += 1;
        } else if (ch == ';') {
            push_trimmed(&out, sql[start..i]);
            start = i + 1;
        }
        i += 1;
    }
    if (start < sql.len) push_trimmed(&out, sql[start..]);
    return out.to_owned_slice();
}

fn push_trimmed(out: *List([]const u8), s: []const u8) void {
    var b: usize = 0;
    var e = s.len;
    while (b < e and is_space(s[b])) b += 1;
    while (e > b and is_space(s[e - 1])) e -= 1;
    if (b == e) return;
    // 只剩注释的片段不算一条语句
    if (only_comments(s[b..e])) return;
    out.push(s[b..e]);
}

fn is_space(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn only_comments(s: []const u8) bool {
    var i: usize = 0;
    while (i < s.len) {
        if (is_space(s[i])) {
            i += 1;
        } else if (s[i] == '-' and i + 1 < s.len and s[i + 1] == '-') {
            while (i < s.len and s[i] != '\n') i += 1;
        } else if (s[i] == '/' and i + 1 < s.len and s[i + 1] == '*') {
            i += 2;
            while (i + 1 < s.len and !(s[i] == '*' and s[i + 1] == '/')) i += 1;
            i += 2;
        } else {
            return false;
        }
    }
    return true;
}
