//*
实体之间的关系：关系图（schema.bsl 的 query.Schema、query.one / many …）落成这里的 Relation；手写结构体的实体也能在 `pub const relations = .{ … }` 里用
belongs_to / has_one / has_many 写（旧写法，设计见 docs/design.md 第 5.2 节）。
这里只是描述：一个关系是 { 种类、目标实体、外键列 }，查询在编译期按它展开导航（u.company.name → LEFT JOIN）。
*//

pub const Kind = enum { belongs_to, has_one, has_many, many_to_many, path, one_of_many };

pub const Relation = struct {
    kind: Kind,
    target: type,
    /// 本表的列（belongs_to：外键；has_*：被对方引用的列，默认主键）
    from: []const []const u8 = &.{},
    /// 对方的列（belongs_to：对方的主键；has_*：对方的外键）
    to: []const []const u8 = &.{},
    /// many_to_many 的中间表和它的两列
    through: ?type = null,
    through_from: []const []const u8 = &.{},
    through_to: []const []const u8 = &.{},
    skip_interceptors: []const []const u8 = &.{},
    /// one_of_many：一对多里挑哪一行（按这几个字段排序取第一行）
    order_by: []const []const u8 = &.{},
    descending: bool = false,
    /// path：沿着这几个关系一路走到目标（query.path(Post, query.via(.users, .posts))）
    path: []const []const u8 = &.{},
    /// many_on / one_on：没有外键列，两边按条件函数连（编译器内联成 SQL）
    on: bool = false,
    /// one(…, .{ .required = true })：一定有目标——INNER JOIN（没有目标的行被滤掉），点出来的列不可空
    required: bool = false,
};

/// 一个列名或者几个列名（复合外键）：写 "company_id" 或者 .{ "tenant_id", "id" }
pub const Cols = []const []const u8;

pub const Options = struct {
    from: Cols = &.{},
    to: Cols = &.{},
    through: ?type = null,
    through_from: Cols = &.{},
    through_to: Cols = &.{},
    /// 沿这个关系读目标表时关掉的拦截器（导航的 LEFT JOIN、any / count、嵌套投影的子查询）：
    /// `.skip_interceptors = &.{"softDelete"}` 已删除的机构也能显示
    skip_interceptors: Cols = &.{},
    /// one_of_many：按这几个字段排序取第一行（descending 倒着排）
    order_by: Cols = &.{},
    descending: bool = false,
};

pub fn belongs_to(Target: type, o: Options) Relation {
    return .{
        .kind = .belongs_to,
        .target = Target,
        .from = o.from,
        .to = o.to,
        .skip_interceptors = o.skip_interceptors
    };
}

pub fn has_one(Target: type, o: Options) Relation {
    return .{
        .kind = .has_one,
        .target = Target,
        .from = o.from,
        .to = o.to,
        .skip_interceptors = o.skip_interceptors
    };
}

pub fn has_many(Target: type, o: Options) Relation {
    return .{
        .kind = .has_many,
        .target = Target,
        .from = o.from,
        .to = o.to,
        .skip_interceptors = o.skip_interceptors
    };
}
