//*
一个库里按规则分成几张一样的表（对照 easy-query 的 sharding-mod / sharding-time、easy-query-ts 的 byMod / byMonth）：

    query.table("t_log").sharding(query.by_mod("user_id", 4)).fields(.{ … })                          // t_log_0 … t_log_3
    query.table("t_order").sharding(query.by_month("at", .{ .year = 2025, .month = 1, .day = 1 })).fields(.{ … })   // t_order_202501 … 到这个月

- 查：写 FROM 时按这一层 where（和 inner / left join 的 on）里分片键上的条件裁剪：剩一张就是那张表，几张是 UNION ALL 的派生表（各带上分片键的条件）——
  排序、分页、聚合、连接都在库里，写法和没分表一样。能裁剪的条件：= 和 IN（取模、按时间），< <= > >=（按时间），用 and 接着的。
- 写：插入按每行的分片键（补完默认值以后）分到各张表；按行改、删从行里取分片键；按条件改、删在裁剪出的表上一张张跑，行数合计——不在事务里时各张表各自提交。
- 建表、删表、同步对每张表都做；按时间的到 to（默认今天）那一张为止，所以要定期跑 sync_tables 建新的（建在前面：to 给以后的日子）。
- 会话上、源上点名了表（with_table、as_table）的就是那一张，不分。改分片键不会搬表：按条件改分片键报 shard_key_update。锁行（for_update）只能落在一张表上。
时间按 UTC 的年月日算。
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import std.core.time.{Date, DateTime};
import ..model.meta.{Meta};
import .plan.{Value, Expr, BinOp, Scoped};
import .tables.{TableAt, TableMap, table_at};

pub const ShardUnit = enum { mod, year, month, day };

pub const Shard = struct {
    key: []const u8, // 分片键：字段名
    unit: ShardUnit,
    count: u32 = 0, // 取模：几张表
    from: Date = .{ .year = 1970, .month = 1, .day = 1 }, // 按时间：第一张表里的一天
    to: ?*const fn () Date = null, // 最后一张表里的一天；不写是今天（UTC）

    /// 按时间的：建到哪一天为止（每次用到时调）
    pub fn until(self: Shard, f: *const fn () Date) Shard {
        var s = self;
        s.to = f;
        return s;
    }
};

/// 按取模分：整数按值（负的也落在 0 … count - 1），文本、UUID 按 FNV-1a
pub fn by_mod(key: []const u8, count: u32) Shard {
    return .{ .key, .unit = .mod, .count };
}

pub fn by_year(key: []const u8, from: Date) Shard {
    return .{ .key, .unit = .year, .from };
}

pub fn by_month(key: []const u8, from: Date) Shard {
    return .{ .key, .unit = .month, .from };
}

pub fn by_day(key: []const u8, from: Date) Shard {
    return .{ .key, .unit = .day, .from };
}

// 第几张：取模的是余数，按时间的是从公元 0 年数起的年、月，1970-01-01 起的天
fn place(s: Shard, v: Value) ?i64 {
    if (s.unit != .mod) {
        return switch (v) {
            .date => |d| period(s.unit, d),
            .datetime => |t| period(s.unit, day_of(t)),
            else => null,
        };
    }
    const n = s.count as i64;
    switch (v) {
        .int => |x| return ((x % n) + n) % n,
        .big => |b| {
            const r = (b.mag % (n as u256)) as i64;
            return if (b.neg and r != 0) n - r else r;
        },
        .text => |t| return (fnv(t) % s.count) as i64,
        .uuid => |u| {
            var buf: [40]u8 = undefined;
            return (fnv(fmt.buf_print(&buf, $"{u}") catch return null) % s.count) as i64;
        },
        else => return null,
    }
}

fn day_of(t: DateTime) Date {
    const u = t.in_offset(0);
    return .{ .year = u.year, .month = u.month, .day = u.day };
}

fn period(unit: ShardUnit, d: Date) i64 {
    return switch (unit) {
        .mod => unreachable,
        .year => d.year as i64,
        .month => d.year as i64 * 12 + d.month as i64 - 1,
        .day => d.to_days(),
    };
}

fn fnv(s: []const u8) u32 {
    var h: u32 = 0x811c9dc5;
    for c in s { h = (h ^ c) *% 0x01000193; }
    return h;
}

// 不含上界时，v 正好是一张表的开头：那张表一行都不会命中
fn at_start(unit: ShardUnit, v: Value) bool {
    const d = switch (v) {
        .date => |x| x,
        .datetime => |t| day_of(t),
        else => return false,
    };
    if (v == .datetime and (v.datetime.nanos != 0 or v.datetime.to_unix() != d.to_days() * 86400)) return false;
    return switch (unit) {
        .mod => false,
        .year => d.month == 1 and d.day == 1,
        .month => d.day == 1,
        .day => true,
    };
}

const Range = struct { first: i64, last: i64 };

fn whole(s: Shard) Range {
    if (s.unit == .mod) return .{ .first = 0, .last = s.count as i64 - 1 };
    const to = if (s.to) |f| f() else day_of(DateTime.now_utc());
    return .{ .first = period(s.unit, s.from), .last = period(s.unit, to) };
}

fn name_of(a: mem.Allocator, s: Shard, base: []const u8, i: i64) []const u8 {
    return switch (s.unit) {
        .mod, .year => fmt.alloc_print(a, $"{base}_{i}"),
        .month => fmt.alloc_print(a, $"{base}_{i / 12:04}{i % 12 + 1:02}"),
        .day => day_name(a, base, Date.from_days(i)),
    };
}

fn day_name(a: mem.Allocator, base: []const u8, d: Date) []const u8 {
    return fmt.alloc_print(a, $"{base}_{d.year:04}{d.month:02}{d.day:02}");
}

/// 实体要不要分：写了分片、会话和引用处都没点名一张表时给规则。at 是这时的表名
pub fn shard_of(m: *const Meta, at: TableAt) ?Shard {
    const s = m.shard ?? return null;
    if (at.raw != null) return null;
    return if (at.name == (TableAt{}).over(.{ .name = m.table }).name) s else null;
}

/// 分片键是 v 的行在哪张表。没有那张表（时间在第一张以前、最后一张以后）报 no_shard_table，值不能当分片键（NULL、别的类型）报 bad_shard_key
pub fn shard_table(a: mem.Allocator, s: Shard, base: []const u8, v: Value) ![]const u8 {
    const i = place(s, v) ?? return error.bad_shard_key;
    const all = whole(s);
    if (i < all.first or i > all.last) return error.no_shard_table;
    return name_of(a, s, base, i);
}

/// 全部的表
pub fn shard_tables(a: mem.Allocator, s: Shard, base: []const u8) []const []const u8 {
    const all = whole(s);
    var out = List([]const u8).init(a);
    var i = all.first;
    while (i <= all.last) : (i += 1) { out.push(name_of(a, s, base, i)); }
    return out.to_owned_slice();
}

/// 建表、同步用：每张表一份对照表（没分的就是 maps 一份）
pub fn shard_maps(a: mem.Allocator, m: *const Meta, maps: []const TableMap) []const []const TableMap {
    const at = table_at(maps, m.table);
    const s = shard_of(m, at) ?? return mem.dupe(a, []const TableMap, &.{maps});
    var out = List([]const TableMap).init(a);
    for t in shard_tables(a, s, at.name) { out.push(with_map(a, maps, m.table, t)); }
    return out.to_owned_slice();
}

pub fn with_map(a: mem.Allocator, maps: []const TableMap, table: []const u8, name: []const u8) []const TableMap {
    var out = List(TableMap).init(a);
    out.append_slice(maps);
    out.push(.{ .table, .at = .{ .name } });
    return out.to_owned_slice();
}

//*
一条语句里分片键上的条件：看一层的 where / on，只认顶层 and 接着的。bound 是这一层的参数（Expr.param 的值）
*//
pub const Prune = struct {
    s: Shard,
    alias: []const u8, // 这张表在语句里的别名（没有别名的是空的）
    column: []const u8,
    bound: []const Value,
    conds: List(Expr), // 用上了的条件：放进 UNION ALL 的各个成员
    only: ?List(i64) = null, // = 和 IN：只可能在这几张
    first: ?i64 = null,
    last: ?i64 = null,

    pub fn init(a: mem.Allocator, m: *const Meta, s: Shard, alias: []const u8, bound: []const Value) Prune {
        const column: []const u8 = if (m.field(s.key)) |f| f.column else "";
        return .{ .s, .alias, .column, .bound, .conds = List(Expr).init(a) };
    }

    pub fn see(self: *Prune, a: mem.Allocator, e: Expr) void {
        switch (e) {
            .bin => |b| {
                if (b.op == .and_) {
                    self.see(a, b.lhs);
                    self.see(a, b.rhs);
                    return;
                }
                if (self.is_key(b.lhs)) {
                    if (self.value(b.rhs)) |v| self.compare(a, e, b.op, v);
                } else if (self.is_key(b.rhs)) {
                    const op: BinOp = switch (b.op) {
                        .lt => .gt,
                        .le => .ge,
                        .gt => .lt,
                        .ge => .le,
                        else => b.op,
                    };
                    if (self.value(b.lhs)) |v| self.compare(a, e, op, v);
                }
            },
            .scoped => |x| {
                const bound = mem.replace(&self.bound, x.bound);
                const had = self.conds.items.len;
                self.see(a, x.expr);
                self.bound = bound;
                for *c in self.conds.items[had..] { // 放进成员里的条件也带着自己的参数
                    const own = mem.create(a, Scoped);
                    own.* = x.*;
                    own.expr = c.*;
                    c.* = .{ .scoped = own };
                }
            },
            .in_list => |l| {
                if (l.negate or l.sel != null or !self.is_key(l.expr)) return;
                var some = List(i64).init(a);
                defer some.deinit();
                for x in l.items {
                    const v = self.value(x) ?? return;
                    if (v == .many) {
                        for k in [0..v.many.len) { some.push(place(self.s, v.many.get(k)) ?? return); }
                    } else {
                        some.push(place(self.s, v) ?? return);
                    }
                }
                self.keep(a, some.items);
                self.conds.push(e);
            },
            else => {},
        }
    }

    fn compare(self: *Prune, a: mem.Allocator, e: Expr, op: BinOp, v: Value) void {
        const i = place(self.s, v) ?? return;
        if (op == .eq) {
            self.keep(a, &.{i});
        } else if (self.s.unit == .mod) {
            return;
        } else if (op == .gt or op == .ge) {
            self.first = if (self.first) |x| x.max(i) else i;
        } else if (op == .le or op == .lt) {
            const hi = if (op == .lt and at_start(self.s.unit, v)) i - 1 else i;
            self.last = if (self.last) |x| x.min(hi) else hi;
        } else {
            return;
        }
        self.conds.push(e);
    }

    // 两个都要满足：取都有的
    fn keep(self: *Prune, a: mem.Allocator, some: []const i64) void {
        var out = List(i64).init(a);
        for i in some {
            var ok = true;
            if (self.only) |have| ok = has(have.items, i);
            if (ok and !has(out.items, i)) out.push(i);
        }
        self.only = out;
    }

    fn is_key(self: *const Prune, e: Expr) bool {
        return e == .col and e.col.name == self.column and e.col.table == self.alias;
    }

    fn value(self: *const Prune, e: Expr) ?Value {
        return switch (e) {
            .value, .lit => |v| v,
            .param => |i| if (i as usize < self.bound.len) self.bound[i as usize] else null,
            else => null,
        };
    }

    /// 要碰的表；一张都不可能时给第一张（条件本身让结果是空的）
    pub fn tables(self: *const Prune, a: mem.Allocator, base: []const u8) []const []const u8 {
        const all = whole(self.s);
        const lo = all.first.max(self.first ?? all.first);
        const hi = all.last.min(self.last ?? all.last);
        var out = List([]const u8).init(a);
        var i = lo;
        while (i <= hi) : (i += 1) {
            if (self.only) |some| {
                if (!has(some.items, i)) continue;
            }
            out.push(name_of(a, self.s, base, i));
        }
        if (out.items.len == 0) out.push(name_of(a, self.s, base, all.first));
        return out.to_owned_slice();
    }
};

fn has(xs: []const i64, i: i64) bool {
    for x in xs { if (x == i) return true; }
    return false;
}

import std.core.testing;
import .plan.{bin, col_of, in_list};

fn is(got: []const u8, want: []const u8) !void {
    try #expect(got == want);
}

test "按取模：负数、大整数落在 0 … n - 1，文本按哈希；NULL 不能当分片键" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const s = by_mod("k", 3);
    try is(try shard_table(a, s, "t", .{ .int = 4 }), "t_1");
    try is(try shard_table(a, s, "t", .{ .int = -1 }), "t_2");
    try is(try shard_table(a, s, "t", .{ .big = .{ .mag = 4, .neg = true } }), "t_2");
    try is(try shard_table(a, s, "t", .{ .text = "ada" }), try shard_table(a, s, "t", .{ .text = "ada" }));
    if (shard_table(a, s, "t", .null_)) |_| try #expect(false) else |e| try #expect(e == error.bad_shard_key);
}

fn last_day() Date {
    return .{ .year = 2025, .month = 2, .day = 3 };
}

fn pruned(a: mem.Allocator, s: Shard, e: Expr) []const []const u8 {
    var p = Prune{ .s, .alias = "x", .column = "k", .bound = &.{}, .conds = List(Expr).init(a) };
    p.see(a, e);
    return p.tables(a, "t");
}

test "按时间：表名跨年、第一张以前和最后一张以后；范围和 IN 取交集，别的列、or 不裁剪" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const s = by_month("k", .{ .year = 2024, .month = 11, .day = 9 }).until(last_day);
    const all = shard_tables(a, s, "t");
    try #expect(all.len == 4
        and all[0] == "t_202411"
        and all[1] == "t_202412"
        and all[2] == "t_202501"
        and all[3] == "t_202502");
    if (shard_table(a, s, "t", .{ .date = .{ .year = 2024, .month = 10, .day = 31 } })) |_| try #expect(false)
    else |e| try #expect(e == error.no_shard_table);
    try is(
        try shard_table(a, by_day("k", .{ .year = 2024, .month = 1, .day = 1 }).until(last_day), "t", .{ .date = .{
            .year = 2024,
            .month = 2,
            .day = 29
        } }),
        "t_20240229"
    );
    try is(
        try shard_table(
            a,
            by_year("k", .{ .year = 2024, .month = 1, .day = 1 }).until(last_day),
            "t",
            .{ .date = last_day() }
        ),
        "t_2025"
    );
    const key = col_of("x", "k");
    const dec1 = Expr{ .value = .{ .date = .{ .year = 2024, .month = 12, .day = 1 } } };
    const jan1 = Expr{ .value = .{ .date = .{ .year = 2025, .month = 1, .day = 1 } } };
    const ge = bin(a, .ge, key, dec1);
    try #expect(pruned(a, s, ge).len == 3 and pruned(a, s, bin(a, .and_, ge, bin(a, .lt, key, jan1))).len == 1); // 不含 1 月 1 日
    try #expect(pruned(a, s, bin(a, .and_, ge, bin(a, .le, key, jan1))).len == 2
        and pruned(a, s, bin(a, .gt, jan1, key)).len == 2); // 反过来写的一样
    try #expect(pruned(a, s, bin(a, .and_, ge, in_list(a, key, &.{ dec1, jan1 }, false))).len == 2
        and pruned(a, s, in_list(a, key, &.{dec1}, true)).len == 4);
    try #expect(pruned(a, s, bin(a, .or_, ge, bin(a, .lt, key, jan1))).len == 4
        and pruned(a, s, bin(a, .eq, col_of("y", "k"), dec1)).len == 4);
}
