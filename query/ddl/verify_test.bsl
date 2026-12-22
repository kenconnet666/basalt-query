import std.core.testing;
import std.core.mem;
import ..model.attrs.{Column, Pk};
import ..model.meta.{MetaOf};

const V = struct {
    @Pk id: i64,
    name: []const u8,
    @Column(.{ .name = "birth_year" }) born: ?i32,
};

test "对照：列缺了、可空对不上、多出的列不管、主键不比可空" {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    const m = MetaOf(V).get();
    const ok = [_]DbColumn{
        .{ .name = "id", .nullable = true },
        .{ .name = "name", .nullable = false },
        .{ .name = "birth_year", .nullable = true },
        .{ .name = "extra", .nullable = true }
    };
    try #expect(compare_columns(a, m, ok[0..]).len == 0);
    const bad = [_]DbColumn{ .{ .name = "id", .nullable = false }, .{ .name = "name", .nullable = true } };
    const issues = compare_columns(a, m, bad[0..]);
    try #expect(issues.len == 2);
    try #expect(issues[0].field == "name" and issues[0].what == .nullable_mismatch);
    try #expect(issues[1].field == "born" and issues[1].what == .missing_column);
    const none = compare_columns(a, m, &.{});
    try #expect(none.len == 1 and none[0].what == .missing_table and none[0].table == "vs");
}
