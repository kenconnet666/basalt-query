//*
跑迁移：对数据库的操作都经一个编译期的 Backend（各数据库的适配包实现）：
    ensure_history(self) !void             建历史表（没有才建）
    applied(self, a) ![]Applied            历史表里的记录
    lock(self) !void / unlock(self) void   库级锁（多个实例同时启动不会重复跑）
    apply(self, m: Migration) !void        在一个事务里跑 m.sql 并写一行历史（MySQL 的 DDL 会隐式提交，那里留下 success = false 的记录要人处理）
    const report = try migrate.up(MyBackend, a, &backend, files, .{});
*//

import std.core.mem;
import .files.{Migration};
import .plan.{Options, PlanError, plan};

pub const Report = struct { applied: usize, problem: ?PlanError = null, problem_version: u64 = 0 };

/// 跑所有没跑过的；plan 里有问题（校验和对不上等）时一条都不跑、返回问题
pub fn up(B: type, a: mem.Allocator, backend: *B, files: []const Migration, o: Options) !Report {
    try backend.ensure_history();
    try backend.lock();
    defer backend.unlock();
    const done = try backend.applied(a);
    const p = plan(a, files, done, o);
    if (p.problem) |x| return .{ .applied = 0, .problem = x.err, .problem_version = x.version };
    for m in p.todo {
        try backend.apply(m);
    }
    return .{ .applied = p.todo.len };
}

/// 只看不跑：还有几条没跑、有没有问题
pub fn status(B: type, a: mem.Allocator, backend: *B, files: []const Migration, o: Options) !Report {
    try backend.ensure_history();
    const p = plan(a, files, try backend.applied(a), o);
    if (p.problem) |x| return .{ .applied = 0, .problem = x.err, .problem_version = x.version };
    return .{ .applied = p.todo.len };
}
