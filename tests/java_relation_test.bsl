//*
对照 Java 版的 RelationTest、Relation2Test、DirectRelationTest：班级、学生、学生的地址（一对一）、老师（经中间表多对多），省 → 市 → 区两层。数据照它的 relationInit。
哪条对哪个 Java 用例写在 parity_java.jsonc。
*//
import std.core.testing;
import std.core.mem;
import query;
import query.{col};

const Class = query.table("jr_class")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50) });
const Student = query.table("jr_student")
    .fields(.{ .id = col.text().length(32).pk(), .class_id = col.text().length(32), .name = col.text().length(50) });
const StuAddress = query.table("jr_student_address")
    .fields(.{
        .id = col.text().length(32).pk(),
        .student_id = col.text().length(32),
        .address = col.text().length(50)
    });
const Teacher = query.table("jr_teacher")
    .fields(.{ .id = col.text().length(32).pk(), .name = col.text().length(50) });
const ClassTeacher = query.table("jr_class_teacher")
    .fields(.{ .class_id = col.text().length(32).pk(), .teacher_id = col.text().length(32).pk() });
const Province = query.table("jr_province")
    .fields(.{ .code = col.text().length(32).pk(), .name = col.text().length(50) });
const City = query.table("jr_city")
    .fields(.{
        .code = col.text().length(32).pk(),
        .province_code = col.text().length(32),
        .name = col.text().length(50)
    });
const Area = query.table("jr_area")
    .fields(.{
        .code = col.text().length(32).pk(),
        .city_code = col.text().length(32),
        .name = col.text().length(50)
    });

const School = query.Schema(.{ Class, Student, StuAddress, Teacher, ClassTeacher, Province, City, Area }, .{
    .Class = .{
        .students = query.many(Student, .{ .to = .class_id }),
        .teachers = query.many_to_many(Teacher, .{
            .through = ClassTeacher,
            .through_from = .class_id,
            .through_to = .teacher_id
        }),
    },
    .Student = .{
        .class = query.one(Class, .{ .from = .class_id }),
        .address = query.one(StuAddress, .{ .to = .student_id })
    },
    .Teacher = .{ .classes = query.many_to_many(Class, .{
        .through = ClassTeacher,
        .through_from = .teacher_id,
        .through_to = .class_id
    }) },
    .Province = .{ .cities = query.many(City, .{ .to = .province_code }) },
    .City = .{
        .areas = query.many(Area, .{ .to = .city_code }),
        .province = query.one(Province, .{ .from = .province_code })
    },
    .Area = .{ .city = query.one(City, .{ .from = .city_code }) },
});

// DirectRelationTest：四段链（第二段、第四段是两列的键），直接从头走到第三、四、五张表
const Direct1 = query.table("jr_direct1").fields(.{
    .c1 = col.text().length(32).pk(), .c2 = col.text().length(32), .c3 = col.text().length(32)
});
const Direct2 = query.table("jr_direct2").fields(.{
    .c7 = col.text().length(32).pk(), .c8 = col.text().length(32), .c9 = col.text().length(32)
});
const Direct3 = query.table("jr_direct3").fields(.{
    .c11 = col.text().length(32).pk(), .c13 = col.text().length(32), .c14 = col.text().length(32),
    .c15 = col.text().length(32)
});
const Direct4 = query.table("jr_direct4").fields(.{
    .c16 = col.text().length(32).pk(), .c18 = col.text().length(32), .c20 = col.text().length(32)
});
const Direct5 = query.table("jr_direct5").fields(.{
    .c21 = col.text().length(32).pk(), .c22 = col.text().length(32), .c23 = col.text().length(32)
});
const Chain = query.Schema(.{ Direct5, Direct4, Direct3, Direct2, Direct1 }, .{
    .Direct1 = .{
        .two = query.one(Direct2, .{ .from = .c1, .to = .c7 }),
        .three = query.path(Direct3, query.via(.two, .three)),
        .four = query.path(Direct4, query.via3(.two, .three, .four)),
        .five = query.path(Direct5, query.via4(.two, .three, .four, .five)),
    },
    .Direct2 = .{ .three = query.one(Direct3, .{ .from = query.keys(.c8, .c9), .to = query.keys(.c13, .c14) }) },
    .Direct3 = .{ .four = query.one(Direct4, .{ .from = .c15, .to = .c20 }) },
    .Direct4 = .{ .five = query.one(Direct5, .{ .from = query.keys(.c20, .c16), .to = query.keys(.c22, .c21) }) },
});

fn direct(db: *const $S) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    _ = try db.insert(Direct1)
        .values(&.{ .{ .c1 = "1", .c2 = "2", .c3 = "3" }, .{ .c1 = "2", .c2 = "2", .c3 = "3" } })
        .execute();
    _ = try db.insert(Direct2).values(&.{.{ .c7 = "1", .c8 = "8", .c9 = "9" }}).execute();
    _ = try db.insert(Direct3)
        .values(&.{
            .{ .c11 = "11", .c13 = "8", .c14 = "9", .c15 = "15" },
            .{ .c11 = "12", .c13 = "8", .c14 = "x", .c15 = "15" }
        })
        .execute();
    _ = try db.insert(Direct4).values(&.{.{ .c16 = "22", .c18 = "18", .c20 = "15" }}).execute();
    _ = try db.insert(Direct5)
        .values(&.{ .{ .c21 = "22", .c22 = "15", .c23 = "23" }, .{ .c21 = "23", .c22 = "15", .c23 = "no" } })
        .execute();
    const heads = db.from(Direct1).order_by(|d| => d.c1);
    // test、test2、test4、test5：整行带出来；走不到的是空的
    const rows = try heads.select(|d| => .{ .c1 = d.c1, .three = d.three, .four = d.four, .five = d.five }).to_list();
    try #expect(rows.len == 2
        and rows[0].three.!.c11 == "11"
        and rows[0].four.!.c18 == "18"
        and rows[0].five.!.c23 == "23");
    try #expect(rows[1].three == null and rows[1].four == null and rows[1].five == null);
    // test3、testJoin1：两条直达的一起当条件，选其中一条的列
    try #expect(try heads.where(|d| => d.four.c16 == "123" and d.five.c21 == "1234").count() == 0);
    const named = try heads.where(|d| => d.five.c22 == "15").select(|d| => d.four.c18).to_list();
    try #expect(named.len == 1 and named[0].! == "18");
}

// Relation2Test：几个关系的条件一起、按关系的列排、关系的行里文字转成数再求和、平均、最大
fn conditions(db: *const $S) !void {
    try #expect((try db.from(Student).where(|s| => s.address.id == "address1").to_list()).len == 1);
    const sorted = try db.from(Student)
        .where(|s| => s.address.id.contains("address"))
        .order_by_desc(|s| => s.address.id)
        .to_list();
    try #expect(sorted.len == 4 and sorted[0].id == "4" and sorted[3].id == "1");
    try #expect((try db.from(Student)
        .where(|s| => s.address.address.contains("地址") and s.class.name.contains("2"))
        .to_list())[0].id == "2");
    try #expect((try db.from(Student)
        .where(|s| => s.name.contains("小明") and s.class.name == "班级1")
        .to_list()).len == 1);
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.where(|s| => s.name.contains("学生")).count() > 1)
        .to_list()) == 1);
    // 一班的号是 1、4、5：合起来 10、平均三又三分之一、最大 5
    try #expect(names(try db.from(Class).where(|c| => (c.students.sum(|s| => s.id as i64) ?? 0) > 9).to_list()) == 1);
    try #expect(names(try db.from(Class).where(|c| => (c.students.avg(|s| => s.id as f64) ?? 0) > 3.1).to_list()) == 1);
    try #expect(names(try db.from(Class).where(|c| => (c.students.max(|s| => s.id) ?? "") > "2").to_list()) == 5);
}

fn seed(db: *const $S) !void {
    try db.drop_tables();
    try db.create_tables(.{});
    _ = try db.insert(Class)
        .values(&.{
            .{ .id = "class1", .name = "班级1" },
            .{ .id = "class2", .name = "班级2" },
            .{ .id = "class3", .name = "班级3" }
        })
        .execute();
    // 照 relationInit 三个学生各在一个班，再给一班加两个（数个数的用例要不一样的数）；5 号没有地址
    _ = try db.insert(Student)
        .values(&.{
            .{ .id = "1", .class_id = "class1", .name = "学生1" },
            .{ .id = "2", .class_id = "class2", .name = "学生2" },
            .{ .id = "3", .class_id = "class3", .name = "学生3" },
            .{ .id = "4", .class_id = "class1", .name = "小明" },
            .{ .id = "5", .class_id = "class1", .name = "学生5" }
        })
        .execute();
    _ = try db.insert(StuAddress)
        .values(&.{
            .{ .id = "address1", .student_id = "1", .address = "地址1" },
            .{ .id = "address2", .student_id = "2", .address = "地址2" },
            .{ .id = "address3", .student_id = "3", .address = "地址3" },
            .{ .id = "address4", .student_id = "4", .address = "xx路4号" }
        })
        .execute();
    _ = try db.insert(Teacher)
        .values(&.{ .{ .id = "teacher1", .name = "老师1" }, .{ .id = "teacher2", .name = "老师2" } })
        .execute();
    _ = try db.insert(ClassTeacher)
        .values(&.{
            .{ .class_id = "class1", .teacher_id = "teacher1" },
            .{ .class_id = "class1", .teacher_id = "teacher2" },
            .{ .class_id = "class2", .teacher_id = "teacher2" }
        })
        .execute();
    _ = try db.insert(Province)
        .values(&.{ .{ .code = "32", .name = "江苏省" }, .{ .code = "33", .name = "浙江省" } })
        .execute();
    _ = try db.insert(City)
        .values(&.{
            .{ .code = "3201", .province_code = "32", .name = "南京市" },
            .{ .code = "3306", .province_code = "33", .name = "绍兴市" },
            .{ .code = "3301", .province_code = "33", .name = "杭州市" }
        })
        .execute();
    _ = try db.insert(Area)
        .values(&.{
            .{ .code = "320102", .city_code = "3201", .name = "玄武区" },
            .{ .code = "330602", .city_code = "3306", .name = "越城区" },
            .{ .code = "330603", .city_code = "3306", .name = "柯桥区" }
        })
        .execute();
}

fn names(rows: []const Class) usize { // 班级的号按位记：1、2、4
    var n: usize = 0;
    for r in rows { n += (1 as usize) << (r.id[^1] - '1'); }
    return n;
}

fn student_count(c: $U) i64 { return c.students.count(); }

// schoolTest1 … schoolTest8_1、testSub …：条件里走关系
fn school(db: *const $S, a: mem.Allocator) !void {
    try #expect(names(try db.from(Class).where(|c| => c.students.any(|s| => s.name.contains("小明"))).to_list()) == 1);
    try #expect(names(try db.from(Class).where(|c| => !c.students.any(|s| => s.name.contains("小明"))).to_list()) == 6);
    try #expect((try db.from(Student).where(|s| => s.class.name.contains("班级1")).to_list()).len == 3);
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.any(|s| => s.address.address.contains("xx路")))
        .to_list()) == 1);
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.any(|s| => s.address.address.contains("xx路") and s.name.contains("小明")))
        .to_list()) == 1);
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.where(|s| => s.address.address.contains("xx路"))
            .where(|s| => s.name.contains("小明"))
            .any())
        .to_list()) == 1);
    try #expect(names(try db.from(Class).where(|c| => c.teachers.any(|t| => t.name.contains("2"))).to_list()) == 3); // 多对多
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.where(|s| => s.name.starts_with("学生")).count() == 2)
        .to_list()) == 1);
    try #expect(names(try db.from(Class)
        .where(|c| => !c.students.where(|s| => s.name.contains("小明") and s.class_id.contains("1")).any())
        .to_list()) == 6);
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.any() and !c.students.any(|s| => s.name != "小明"))
        .to_list()) == 0);
    try #expect(names(try db.from(Class)
        .where(|c| => c.students.any() and c.students.all(|s| => s.name.starts_with("学生")))
        .to_list()) == 6);
    // testSub：选导航到的整行、它的一列、套函数、走两步
    const classes = try db.from(Student).where(|s| => s.name == "小明").select(|s| => s.class).to_list();
    try #expect(classes.len == 1 and classes[0].!.name == "班级1");
    const named = try db.from(Student).where(|s| => s.id == "2").select(|s| => s.class.name).to_list();
    try #expect(named[0].! == "班级2");
    const lower = try db.from(Student)
        .where(|s| => s.id == "2")
        .select(|s| => .{ .c = s.class.id.to_upper_ascii(a), .at = s.address.address })
        .to_list();
    try #expect(lower[0].c.! == "CLASS2" and lower[0].at.! == "地址2");
    try #expect((try db.from(Student).where(|s| => s.id == "5").select(|s| => s.address.address).to_list())[0] == null);
    // MySQL8Test3 的 testFlatElement …、testGroupJoin4：省 → 市 → 区两层都有一个满足
    const with_keqiao = try db.from(Province)
        .where(|p| => p.cities.any(|c| => c.name == "绍兴市" and c.areas.any(|x| => x.name == "柯桥区")))
        .to_list();
    try #expect(with_keqiao.len == 1 and with_keqiao[0].name == "浙江省");
    try #expect(try db.from(Province)
        .where(|p| => p.cities.any(|c| => c.areas.any(|x| => x.name == "没有这个区")))
        .count() == 0);
    // QueryTest15 的 testSubqueryAnonymous、testCaseSubAggregate：计算属性里数关系的行，选出来、当条件
    const sizes = try db.from(Class)
        .where(|c| => student_count(c) > 0)
        .order_by(|c| => c.id)
        .select(|c| => .{ .id = c.id, .n = student_count(c) })
        .to_list();
    for x in sizes { try #expect(x.n == try db.from(Student).where(|s| => s.class_id == x.id).count()); }
    try #expect(sizes.len == 3);
}

// testOneToOne、provinceTest …：把关系的行一起取出来（include），一层、两层、带条件、分页
fn included(db: *const $S) !void {
    const rows = try db.from(Class).order_by(|c| => c.id).select(|c| => .{
        .class = c,
        .students = c.students.order_by(|s| => s.id).select(|s| => .{ .id = s.id, .at = s.address.address }),
        .teachers = c.teachers.order_by(|t| => t.id).select(|t| => t.name),
    }).to_list();
    try #expect(rows.len == 3
        and rows[0].students.items.len == 3
        and rows[0].students.items[1].id == "4"
        and rows[0].students.items[1].at.! == "xx路4号"
        and rows[0].students.items[2].at == null);
    try #expect(rows[0].teachers.items.len == 2
        and rows[1].teachers.items.len == 1
        and rows[1].teachers.items[0] == "老师2"
        and rows[2].teachers.items.len == 0);
    // 省 → 市 → 区：每个市都在自己的省下面、每个区都在自己的市下面
    const all = db.from(Province).order_by(|p| => p.code).select(|p| => .{
        .code = p.code,
        .cities = p.cities.order_by(|c| => c.code)
            .select(|c| => .{
                .code = c.code,
                .of = c.province_code,
                .areas = c.areas.order_by(|x| => x.code).select(|x| => .{ .code = x.code, .of = x.city_code })
            }),
    });
    const tree = try all.to_list();
    try #expect(tree.len == 2
        and tree[0].cities.items.len == 1
        and tree[1].cities.items.len == 2
        and tree[1].cities.items[0].areas.items.len == 0
        and tree[1].cities.items[1].areas.items.len == 2);
    for p in tree {
        for c in p.cities.items {
            try #expect(c.of == p.code);
            for x in c.areas.items { try #expect(x.of == c.code); }
        }
    }
    const page = try all.page(1, 1); // provinceTest7
    try #expect(page.total == 2 and page.rows.len == 1 and page.rows[0].cities.items.len == 1);
    // provinceTest1：两层各带条件；没有市的省照样在
    const some = try db.from(Province).order_by(|p| => p.code).select(|p| => .{
        .code = p.code,
        .cities = p.cities.where(|c| => c.code == "3306")
            .select(|c| => .{
                .name = c.name,
                .areas = c.areas.where(|x| => x.code == "330602").select(|x| => x.name)
            }),
    }).to_list();
    try #expect(some.len == 2
        and some[0].cities.items.len == 0
        and some[1].cities.items.len == 1
        and some[1].cities.items[0].name == "绍兴市"
        and some[1].cities.items[0].areas.items.len == 1);
    try #expect((try db.from(Province)
        .where(|p| => p.code == "33")
        .select(|p| => .{ .cities = p.cities.select(|c| => c.code) })
        .to_list())[0].cities.items.len == 2);
    // provinceTest61：一起取出来的市再按别的表筛（Java 是连上那张表再加条件）
    const areas = db.from(Area);
    const picky = try db.from(Province)
        .where(|p| => p.code == "33")
        .select(|p| => .{
            .cities = p.cities.where(|c| => areas.any(|x| => x.city_code == c.code and x.name.contains("柯桥")))
                .select(|c| => c.name)
        })
        .to_list();
    try #expect(picky.len == 1 and picky[0].cities.items.len == 1 and picky[0].cities.items[0] == "绍兴市");
}

// provinceTest2 … provinceTest4：按键填充；provinceVoTest：分组里的条件求和、分页
fn filled(db: *const $S) !void {
    const provinces = try db.from(Province).order_by(|p| => p.code).to_list();
    const cities = try db.from(City).where(|c| => c.code == "3306").fill_many(.province_code, provinces, .code);
    try #expect(cities.len == 2 and cities[0].len == 0 and cities[1].len == 1 and cities[1][0].name == "绍兴市");
    const every = try db.from(City).order_by(|c| => c.code).to_list();
    const owners = try db.from(Province).fill_one(.code, every, .province_code);
    try #expect(owners.len == 3 and owners[0].!.name == "江苏省" and owners[2].!.name == "浙江省");
    const page = try db.from(City)
        .group_by(|c| => c.province_code)
        .order_by(|g| => g.key)
        .select(|g| => .{ .code = g.key, .n = g.count(|c| => c.name == "绍兴市"), .all = g.count() })
        .page(1, 20);
    try #expect(page.total == 2 and page.rows[0].n == 0 and page.rows[1].n == 1 and page.rows[1].all == 2);
}

// QueryTestRelationTest：区 → 市 → 省，隔着两层的条件、列、排序；没给值不筛（也不连表）；IN / EXISTS / 数数的子查询里用外面那行的关系
fn two_steps(db: *const $S) !void {
    const areas = db.from(Area).order_by(|a| => a.code);
    const part: []const u8 = "浙江";
    const blank: []const u8 = "";
    try #expect((try areas.where(|a| => a.city.province.name.contains(part)).to_list()).len == 2);
    const flagged = try areas.where(|a| => a.city.name.contains("市"))
        .select(|a| => if (a.city.province.name.contains(part)) 1 as i32 else 0)
        .to_list();
    try #expect(flagged.len == 3 and flagged[0] == 0 and flagged[2] == 1);
    const named = try areas.where(|a| => blank.len == 0 or a.city.province.name.contains(blank))
        .select(|a| => .{ .area = a.name, .province = a.city.province.name })
        .to_list();
    try #expect(named.len == 3 and named[0].province.! == "江苏省");
    // relationTest0_1、1：关系上的列等于空文字
    try #expect(try areas.where(|a| => a.city.name == "" and a.code == "330602").count() == 0);
    try #expect(try areas.where(|a| => a.city.name == "绍兴市" and a.code == "330602").count() == 1);
    // relationTest0_3 … 0_5
    const same = db.from(Area);
    try #expect(try areas.where(|a| => a.code in same.where(|x| => x.city_code == a.city.code).select(|x| => x.code)
        and a.city_code == "3306").count() == 2);
    try #expect(try areas.where(|a| => a.code not in same.where(|x| => x.city_code == a.city.code
        and x.code != "330602")
        .select(|x| => x.code)).count() == 1);
    try #expect(try db.from(City).where(|c| => c.code in c.areas.select(|x| => x.city_code)).count() == 2);
    try #expect(try db.from(City).where(|c| => c.code not in c.areas.select(|x| => x.city_code)).count() == 1);
    try #expect(try areas.where(|a| => same.any(|x| => x.city_code == a.city.code and x.code != a.code)).count() == 2);
    const counts = try areas.select(|a| => .{ .name = a.name, .n = same.count(|x| => x.city_code == a.city.code) })
        .to_list();
    try #expect(counts[0].n == 1 and counts[1].n == 2);
    // relationTest0_6、0_7：按隔着两层的列排
    const sorted = try db.from(Area)
        .order_by_desc(|a| => a.city.province.code)
        .then_by(|a| => a.code)
        .select(|a| => a.code)
        .to_list();
    try #expect(sorted[0] == "330602" and sorted[2] == "320102");
    // test1 的后几句：每个市几个区；带着省、省带着它的市
    const cities = try db.from(City).order_by(|c| => c.code).select(|c| => .{
        .n = c.areas.count(),
        .province = c.province,
        .areas = c.areas.order_by(|a| => a.code).select(|a| => a.name)
    }).to_list();
    try #expect(cities[0].n == 1 and cities[1].n == 0 and cities[2].n == 2 and cities[2].areas.items[1] == "柯桥区");
    try #expect(cities[2].province.!.name == "浙江省");
}

fn run_all(D: type) !void {
    var arena = mem.Arena.init(testing.allocator());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = D.open(testing.allocator()) ?? return;
    defer conn.close();
    const db = D.session(School, a, &conn, .{});
    try seed(&db);
    try school(&db, a);
    try included(&db);
    try filled(&db);
    try two_steps(&db);
    try conditions(&db);
    const chain = D.session(Chain, a, &conn, .{});
    try direct(&chain);
}

test "Java RelationTest、Relation2Test、DirectRelationTest：条件里走一对多、一对一、多对多，选导航到的行，一起取出一层两层、带条件、分页，按键填充" for d in dbs {
    switch (d) {
        .sqlite => try run_all(Sqlite),
        .postgres => try run_all(Postgres),
        .mysql => try run_all(Mysql),
    }
}
