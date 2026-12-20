/// 关系的目标实体（类型函数：名字在编译期给）
fn TargetOf(E: type, comptime name: []const u8) type {
    return #field(E.relations, name).target;
}

// 关系写在实体里、两个实体互相引用：编译期能读（设计验证，docs/design.md 第 5.2 节）
const Company = struct {
    id: i64,
    name: []const u8,

    pub const relations = comptime .{
        .users = has_many(User, .{ .to = &.{"company_id"} }),
    };
};

const UserRole = struct { user_id: i64, role_id: i64 };
const Role = struct { id: i64, name: []const u8 };

const User = struct {
    id: i64,
    company_id: ?i64,

    pub const relations = comptime .{
        .company = belongs_to(Company, .{ .from = &.{"company_id"} }),
        .roles = many_to_many(Role, .{ .through = UserRole, .through_from = &.{"user_id"}, .through_to = &.{"role_id"} }),
    };
};

test "读关系" {
    try #expect(User.relations.company.kind == .belongs_to);
    try #expect(User.relations.company.from[0] == "company_id");
    try #expect(User.relations.roles.kind == .many_to_many);
    try #expect(Company.relations.users.to[0] == "company_id");
    // 目标实体是类型：能反射它的字段
    var n: usize = 0;
    for f in #fields(TargetOf(User, "company")) {
        _ = f;
        n += 1;
    }
    try #expect(n == 2);
}
