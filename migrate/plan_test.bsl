import std.core.testing;
import std.core.mem;

fn mig(a: mem.Allocator, v: u64, sql: []const u8) Migration {
    return .{ .kind = .versioned, .version = v, .description = "", .sql = sql, .checksum = checksum_of(a, sql) };
}

fn rep(a: mem.Allocator, name: []const u8, sql: []const u8) Migration {
    return .{ .kind = .repeatable, .version = 0, .description = name, .sql = sql, .checksum = checksum_of(a, sql) };
}

fn done(m: Migration) Applied {
    return .{ .kind = m.kind, .version = m.version, .description = m.description, .checksum = m.checksum };
}

test "没跑过的按版本数值升序（V2 在 V10 前）" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const files = [_]Migration{ mig(a, 10, "b"), mig(a, 2, "a"), mig(a, 3, "c") };
    const p = plan(a, files[0..], &.{}, .{});
    try #expect(p.problem == null and p.todo.len == 3 and p.todo[0].version == 2 and p.todo[2].version == 10);
}

test "只跑新的；校验和对不上、缺文件、失败过的都报错" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const v1 = mig(a, 1, "a");
    const v2 = mig(a, 2, "b");
    const files = [_]Migration{ v1, v2 };
    const ok = plan(a, files[0..], &.{done(v1)}, .{});
    try #expect(ok.problem == null and ok.todo.len == 1 and ok.todo[0].version == 2);
    const changed = [_]Migration{ mig(a, 1, "A!"), v2 };
    try #expect(plan(a, changed[0..], &.{done(v1)}, .{}).problem.!.err == .checksum_mismatch);
    try #expect(plan(a, files[0..1], &.{done(v2)}, .{}).problem.!.err == .missing_file);
    var bad = done(v1);
    bad.success = false;
    try #expect(plan(a, files[0..], &.{bad}, .{}).problem.!.err == .failed_before);
}

test "后补的低版本：默认报错，out_of_order 才跑" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const v1 = mig(a, 1, "a");
    const v3 = mig(a, 3, "c");
    const v2 = mig(a, 2, "b");
    const files = [_]Migration{ v1, v2, v3 };
    try #expect(plan(a, files[0..], &.{ done(v1), done(v3) }, .{}).problem.!.err == .out_of_order);
    const p = plan(a, files[0..], &.{ done(v1), done(v3) }, .{ .out_of_order = true });
    try #expect(p.problem == null and p.todo.len == 1 and p.todo[0].version == 2);
}

test "可重复的：内容变了才重跑，排在版本后面" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const r1 = rep(a, "views", "create view v as select 1");
    const v1 = mig(a, 1, "a");
    const files = [_]Migration{ r1, v1 };
    const first = plan(a, files[0..], &.{}, .{});
    try #expect(first.todo.len == 2 and first.todo[0].kind == .versioned and first.todo[1].kind == .repeatable);
    const same = plan(a, files[0..], &.{ done(v1), done(r1) }, .{});
    try #expect(same.problem == null and same.todo.len == 0);
    const files2 = [_]Migration{ rep(a, "views", "create view v as select 2"), v1 };
    try #expect(plan(a, files2[0..], &.{ done(v1), done(r1) }, .{}).todo.len == 1);
}
