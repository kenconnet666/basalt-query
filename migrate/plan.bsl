//*
哪些迁移要跑（docs/design.md 第 6 节）：已执行的记录（历史表）对着手上的迁移文件，决定下一步。纯逻辑，不碰数据库。
  - 已执行的版本，校验和对不上 → 报错（防改历史）；
  - 历史里有 success = false 的 → 报错，要人处理（MySQL 的 DDL 不能回滚，会留下这种记录）；
  - 比已执行的最高版本低、却没执行过的版本 → 报错，除非 out_of_order；
  - 剩下的版本按数值升序；可重复的（R__）校验和变了或没跑过就排在最后，按描述排。
*//

import std.core.mem;
import std.core.collections.{List};
import .files.{Migration, Kind};

pub const Applied = struct {
    kind: Kind = .versioned,
    version: u64,
    description: []const u8 = "",
    checksum: [64]u8,
    success: bool = true,
};

pub const Options = struct { out_of_order: bool = false };

pub const Problem = struct {
    err: PlanError,
    version: u64,
};

pub const PlanError = enum { checksum_mismatch, failed_before, out_of_order, missing_file };

/// 排好序的待执行列表；有问题时 problem 里是第一个问题
pub const Plan = struct {
    todo: []const Migration,
    problem: ?Problem = null,
};

fn less(x: Migration, y: Migration) bool {
    if (x.kind != y.kind) return x.kind == .versioned; // 版本在前、可重复的在后
    if (x.kind == .versioned) return x.version < y.version;
    return mem.less(x.description, y.description);
}

pub fn plan(a: mem.Allocator, files: []const Migration, applied: []const Applied, o: Options) Plan {
    var highest: u64 = 0;
    for ap in applied {
        if (ap.kind != .versioned) continue;
        if (!ap.success) return .{ .todo = &.{}, .problem = .{ .err = .failed_before, .version = ap.version } };
        if (ap.version > highest) highest = ap.version;
        var found = false;
        for f in files {
            if (f.kind == .versioned and f.version == ap.version) {
                found = true;
                if (f.checksum[0..] != ap.checksum[0..])
                    return .{ .todo = &.{}, .problem = .{ .err = .checksum_mismatch, .version = ap.version } };
            }
        }
        if (!found) return .{ .todo = &.{}, .problem = .{ .err = .missing_file, .version = ap.version } };
    }
    var todo = List(Migration).init(a);
    for f in files {
        if (f.kind == .versioned) {
            var done = false;
            for ap in applied {
                if (ap.kind == .versioned and ap.version == f.version) done = true;
            }
            if (done) continue;
            if (f.version < highest and !o.out_of_order) {
                todo.deinit();
                return .{ .todo = &.{}, .problem = .{ .err = .out_of_order, .version = f.version } };
            }
            todo.push(f);
        } else {
            // 可重复的：最近一次执行的校验和不一样（或没跑过）才跑
            var latest: ?Applied = null;
            for ap in applied {
                if (ap.kind == .repeatable and ap.description == f.description) latest = ap;
            }
            if (latest) |l| {
                if (l.checksum[0..] == f.checksum[0..]) continue;
            }
            todo.push(f);
        }
    }
    // 稳定的插入排序（迁移文件不多）
    var i: usize = 1;
    while (i < todo.items.len) {
        var j = i;
        while (j > 0 and less(todo.items[j], todo.items[j - 1])) {
            const t = todo.items[j];
            todo.items[j] = todo.items[j - 1];
            todo.items[j - 1] = t;
            j -= 1;
        }
        i += 1;
    }
    return .{ .todo = todo.to_owned_slice() };
}
