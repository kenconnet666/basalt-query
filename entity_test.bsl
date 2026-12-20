// 属性在编译期读得出来：表名、主键、列名（设计验证，docs/design.md 第 5 节）

const Money = distinct i64;

@Table(.{ .name = "users" })
const User = struct {
    @Pk @Auto id: i64,
    name: []const u8,
    @Column(.{ .name = "birth_year" }) born: ?i32,
    @SoftDelete deleted: bool,
    @Version rev: u32,
    balance: Money,
};

fn column_count(E: type) usize {
    var n: usize = 0;
    for f in #fields(E) {
        _ = f;
        n += 1;
    }
    return n;
}

test "读属性" {
    var pk: usize = 0;
    var auto: usize = 0;
    var soft: usize = 0;
    var renamed: usize = 0;
    for f in #fields(User) {
        if (#attr(f, Pk)) |_| pk += 1;
        if (#attr(f, Auto)) |_| auto += 1;
        if (#attr(f, SoftDelete)) |_| soft += 1;
        if (#attr(f, Column)) |c| {
            if (c.name.len != 0) renamed += 1;
        }
    }
    try #expect(pk == 1 and auto == 1 and soft == 1 and renamed == 1);
    try #expect(column_count(User) == 6);
    const t = #attr(User, Table).!;
    try #expect(t.name == "users");
}
