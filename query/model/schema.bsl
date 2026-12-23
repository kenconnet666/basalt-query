//*
关系图（用户 2026-12-21 定：映射写在实体的构建链上，Schema 只管实体之间的关系）：

    pub const App = query.Schema(.{ User, Post, Company }, .{
        .User = .{
            .company = query.one(Company, .{ .from = .company_id }),                  // 多对一：我这边的外键 → 对方的主键
            .posts = query.many(Post, .{ .to = .user_id }),                           // 一对多：对方指向我的外键
            .roles = query.many_to_many(Role, .{ .through = UserRole, .through_from = .user_id, .through_to = .role_id }),
            .latest = query.one_of_many(Post, .{ .to = .user_id, .order_by = .id, .descending = true }),
        },
    });
    var db = sqlite.session(App, a, &conn);   // db.from(User) 认得 App 里的关系：u.company.name、u.posts.count()

字段名写成枚举字面量（`.company_id`，不是字符串），Schema 在编译期对着实体的字段查：写错是编译错误。几列的键经 `query.keys(.tenant_id, .id)` 给
（`.{ .a, .b }` 在 basalt 里是字段的简写）。图的键是实体的名字（`const User = query.table(…).fields(…)` 叫 User）。
关系落成 relations.bsl 的 Relation（种类、目标、两边的列），元数据（meta.bsl）、翻译、写入都按它。
*//

/// 几列的键：query.keys(.tenant_id, .id)
pub const Keys = struct { names: []const []const u8 };

pub fn keys(a: $A, b: $B) Keys {
    return .{ .names = &.{ #tag_name(a), #tag_name(b) } };
}

pub fn keys3(a: $A, b: $B, c: $C) Keys {
    return .{ .names = &.{ #tag_name(a), #tag_name(b), #tag_name(c) } };
}

/// 没有关系图：关系读实体上的 `pub const relations`（手写结构体的旧写法）
pub const NoSchema = struct {
    pub const graph = .{};
};

/// 直达：沿着已有的关系一路走到目标（对照 easy-query 的 r.path / pathOne）：`.posts = query.path(Post, query.via(.users, .posts))`——
/// 段段都是多对一 / 一对一的像多对一一样点列（共用导航的 JOIN）；有一对多 / 多对多的段时像一对多一样 any / count / 嵌套投影，经几条路到同一行只算一次
pub fn path(T: type, segments: Keys) Relation {
    return .{ .kind = .path, .target = T, .path = segments.names };
}

/// 路径的几段：query.via(.users, .posts)
pub fn via(a: $A, b: $B) Keys {
    return keys(a, b);
}

pub fn via3(a: $A, b: $B, c: $C) Keys {
    return keys3(a, b, c);
}

pub fn via4(a: $A, b: $B, c: $C, d: $D) Keys {
    return .{ .names = &.{ #tag_name(a), #tag_name(b), #tag_name(c), #tag_name(d) } };
}

/// 任意条件的一对多（对照 easy-query 的 manyOn）：cond 是 `fn (me: Owner, it: T) bool`、体只有一句 return（编译器内联成 SQL）：
/// `.subs = query.many_on(Dept, under)`，`fn under(d: Dept, c: Dept) bool { return c.path.starts_with(d.path) and c.id != d.id; }`。
/// 没有外键列：any / count / 聚合、导航、嵌套投影都行（条件里能调别的函数，如 text.csv_has）；save 不行
pub fn many_on(T: type, cond: $F) Relation {
    _ = cond;
    return .{ .kind = .has_many, .target = T, .on = true };
}

/// 任意条件的多对一 / 一对一（oneOn）：像多对一一样点列（LEFT JOIN … ON 条件）
pub fn one_on(T: type, cond: $F) Relation {
    _ = cond;
    return .{ .kind = .belongs_to, .target = T, .on = true };
}

/// 多对一（`.from`：我这边的外键，对方默认是主键）或一对一（`.to`：对方指向我的外键）
pub fn one(T: type, o: $O) Relation {
    const req = if (comptime #has_field(O, "required")) o.required else false;
    if (comptime #has_field(O, "from"))
        return .{
            .kind = .belongs_to,
            .target = T,
            .from = names_of(o, "from"),
            .to = names_of(o, "to"),
            .skip_interceptors = skips_of(o),
            .required = req
        };
    if (comptime #has_field(O, "to"))
        return .{ .kind = .has_one, .target = T, .to = names_of(o, "to"), .skip_interceptors = skips_of(o) };
    #compile_error("query.one needs .from (my foreign key: many-to-one) or .to (its foreign key to me: one-to-one)");
}

/// 一对多（`.to`：对方指向我的外键；`.from` 默认是我的主键）
pub fn many(T: type, o: $O) Relation {
    if (comptime !#has_field(O, "to")) #compile_error("query.many needs .to: the target's foreign key to me");
    return .{
        .kind = .has_many,
        .target = T,
        .from = names_of(o, "from"),
        .to = names_of(o, "to"),
        .skip_interceptors = skips_of(o)
    };
}

/// 多对多：经中间表（也是个实体）；through_from 指向我、through_to 指向对方
pub fn many_to_many(T: type, o: $O) Relation {
    if (comptime !#has_field(O, "through")) #compile_error("query.many_to_many needs .through: the link entity");
    return .{
        .kind = .many_to_many,
        .target = T,
        .from = names_of(o, "from"),
        .to = names_of(o, "to"),
        .through = o.through,
        .through_from = names_of(o, "through_from"),
        .through_to = names_of(o, "through_to"),
        .skip_interceptors = skips_of(o)
    };
}

/// 一对多里挑一行当一对一读（对照 easy-query 的 oneOfMany）：按 order_by 排序取第一行（descending 倒着排）
pub fn one_of_many(T: type, o: $O) Relation {
    if (comptime !#has_field(O, "to")) #compile_error("query.one_of_many needs .to: the target's foreign key to me");
    const desc = if (comptime #has_field(O, "descending")) o.descending else false;
    return .{
        .kind = .one_of_many,
        .target = T,
        .from = names_of(o, "from"),
        .to = names_of(o, "to"),
        .order_by = names_of(o, "order_by"),
        .descending = desc,
        .skip_interceptors = skips_of(o)
    };
}

// 选项里 field 那一项的列名：没写给空的，枚举字面量给一个，Keys 给几个；一串字符串（&.{"user_id"}，旧写法）照原样
fn names_of(o: $O, comptime field: []const u8) []const []const u8 {
    if (comptime !#has_field(O, field)) return &.{};
    const k = #field(o, field);
    if (comptime #TypeOf(k) == Keys) return k.names;
    if (comptime #TypeOf(k) == #TypeOf(.name)) return &.{#tag_name(k)};
    const xs: []const []const u8 = k;
    return xs;
}

// 沿这个关系读目标表时关掉的拦截器（.skip = &.{"softDelete"}：拦截器按名字登记，所以是字符串）
fn skips_of(o: $O) []const []const u8 {
    if (comptime #has_field(O, "skip")) return o.skip;
    return &.{};
}

/// 关系图：entities 是一串实体，graph 是 .{ .实体名 = .{ .关系名 = query.one / many …(…) } }；编译期查：
/// 图的键是列出的实体、关系名不和字段重名、两边的列都是那个实体的字段
pub fn Schema(comptime entities: $L, comptime graph: $G) type {
    comptime {
        for owner in #fields(G) {
            const found = listed(entities, owner.name);
            if (!found) #compile_error("query.Schema: '" ++ owner.name ++ "' isn't one of the listed entities");
        }
    }
    return struct {
        pub const list = entities;
        pub const graph = graph;
    };
}

/// 两组关系图合成一组（对照 easy-query 的 mergeSchemas）：两组的实体、各自的关系、跨组的关系（B 里的关系指向 A 的实体）都能用；
/// 两组的图里有同一个实体是编译错误（同一个实体的关系只写在一处）。`pub const App = query.Merge(Accounts, Billing);`，再合就再套一层
pub fn Merge(A: type, B: type) type {
    comptime {
        for fa in #fields(#TypeOf(A.graph)) {
            for fb in #fields(#TypeOf(B.graph)) {
                if (fa.name == fb.name)
                    #compile_error("query.Merge: '" ++ fa.name ++ "' has relations in both schemas; keep them in one");
            }
        }
    }
    return struct {
        pub const list = .{ A.list, B.list }; // 套着的：查名字时往里找
        pub const graph = comptime merged(A, B);
    };
}

fn MergedGraph(A: type, B: type) type {
    const fa = #fields(#TypeOf(A.graph));
    const fb = #fields(#TypeOf(B.graph));
    comptime var fs: [fa.len + fb.len]#StructField = undefined;
    comptime {
        for f, i in fa, [0..) { fs[i] = .{ .name = f.name, .type = f.type }; }
        for f, i in fb, [0..) { fs[fa.len + i] = .{ .name = f.name, .type = f.type }; }
    }
    return #Struct(&fs);
}

fn merged(A: type, B: type) MergedGraph(A, B) {
    var out: MergedGraph(A, B) = undefined;
    for f in #fields(#TypeOf(A.graph)) { #field(out, f.name) = #field(A.graph, f.name); }
    for f in #fields(#TypeOf(B.graph)) { #field(out, f.name) = #field(B.graph, f.name); }
    return out;
}

// 实体的列表里有没有叫 name 的（Merge 的列表是套着的：往里找）
fn listed(comptime xs: $X, name: []const u8) bool {
    for e in #fields(X) {
        if (e.type == type) {
            if (#type_name(#field(xs, e.name)) == name) return true;
        } else if (listed(#field(xs, e.name), name)) {
            return true;
        }
    }
    return false;
}

/// 实体 E 在 G 的图里有没有一项
pub fn in_graph(G: type, E: type) bool {
    return #has_field(#TypeOf(G.graph), #type_name(E));
}
