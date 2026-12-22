// 实体的元数据在编译期读出来、放进运行时用的常量表
const Company = struct {
    id: i64,
    name: []const u8,

    pub const relations = comptime .{
        .users = has_many(User, .{ .to = &.{"company_id"} }),
    };
};

@Table(.{ .name = "t_user" })
const User = struct {
    @Pk id: i64,
    name: []const u8,
    @Column(.{ .name = "birth_year" }) born: ?i32,
    company_id: ?i64,

    pub const relations = comptime .{
        .company = belongs_to(Company, .{ .from = &.{"company_id"} }),
    };
};

const OrderItem = struct { id: i64, qty: i32 };

test "表名、列、主键" {
    const m = MetaOf(User).get().*;
    try #expect(m.table == "t_user");
    try #expect(m.fields.len == 4);
    try #expect(m.field("born").!.column == "birth_year" and m.field("born").!.nullable);
    try #expect(m.field("name").!.column == "name" and !m.field("name").!.nullable);
    try #expect(m.pk.len == 1 and m.pk[0] == "id");
}

test "默认表名：蛇形加 s；没标 @Pk 时 id 是主键" {
    try #expect(MetaOf(OrderItem).get().table == "order_items");
    try #expect(MetaOf(Company).get().table == "companys");
    try #expect(MetaOf(Company).get().pk[0] == "id");
}

test "关系：名字、种类、列、目标（互相引用）" {
    const m = MetaOf(User).get().*;
    try #expect(m.rels.len == 1);
    const r = m.rel("company").!;
    try #expect(r.kind == .belongs_to and r.from[0] == "company_id");
    const target = r.target();
    try #expect(target.table == "companys");
    // 目标的关系又指回来
    try #expect(target.rel("users").!.target().table == "t_user");
    try #expect(MetaOf(OrderItem).get().rels.len == 0);
}
