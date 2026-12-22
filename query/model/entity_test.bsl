// 实体的构建链（query.Entity(query.table(…).fields(.{ … }))）在编译期变成属性：表名、主键、列名、命名规则、函数值（docs/design.md 第 5 节）

import .col;

const Money = distinct i64;

pub const User = Entity(table("users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text().length(50).unique(),
    .born = col.int().nullable().named("birth_year"),
    .deleted = col.boolean().soft_delete(),
    .rev = col.of(u32).version(),
    .balance = col.of(Money),
}));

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
    const u = User{ .id = 1, .name = "ada", .born = null, .deleted = false, .rev = 0, .balance = 5 as Money };
    try #expect(u.born == null and u.name == "ada");
}

test "元数据：列名、长度、唯一" {
    const m = MetaOf(User).get();
    try #expect(m.table == "users");
    var seen: usize = 0;
    for f in m.fields {
        if (f.name == "born") {
            try #expect(f.column == "birth_year");
            seen += 1;
        }
        if (f.name == "name") {
            try #expect(f.column == "name");
            seen += 1;
        }
    }
    try #expect(seen == 2);
}

const Order = Entity(table("T_ORDER").columns(.upper_snake).fields(.{
    .order_id = col.bigint().pk(),
    .total_price = col.float(),
}));

const Item = Entity(table("item").columns(.camel).fields(.{
    .item_id = col.bigint().pk(),
    .unit_name = col.text().named("UNIT"),
}));

test "命名规则" {
    const o = MetaOf(Order).get();
    try #expect(o.fields[0].column == "ORDER_ID" and o.fields[1].column == "TOTAL_PRICE");
    const i = MetaOf(Item).get();
    try #expect(i.fields[0].column == "itemId" and i.fields[1].column == "UNIT");
}

fn now() i64 {
    return 1234;
}

const Event = Entity(table("event").fields(.{
    .id = col.bigint().pk(),
    .created_at = col.bigint().default(now),
    .updated_at = col.bigint().on_update(now),
}));

test "属性里放函数" {
    var calls: i64 = 0;
    for f in #fields(Event) {
        if (#attr(f, Default)) |d| calls += d.by().int;
        if (#attr(f, OnUpdate)) |d| calls += d.by().int;
    }
    try #expect(calls == 2468);
}
