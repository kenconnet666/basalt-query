//*
实体之间的关系（写在实体的 `pub const relations = .{ … }` 里，设计见 docs/design.md 第 5.2 节）。
这里只是描述：一个关系是 { 种类、目标实体、外键列 }，查询在编译期按它展开导航（u.company.name → LEFT JOIN）。
*//

pub const Kind = enum { belongs_to, has_one, has_many, many_to_many, path };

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
};

pub fn belongs_to(Target: type, o: Options) Relation {
    return .{ .kind = .belongs_to, .target = Target, .from = o.from, .to = o.to, .skip_interceptors = o.skip_interceptors };
}

pub fn has_one(Target: type, o: Options) Relation {
    return .{ .kind = .has_one, .target = Target, .from = o.from, .to = o.to, .skip_interceptors = o.skip_interceptors };
}

pub fn has_many(Target: type, o: Options) Relation {
    return .{ .kind = .has_many, .target = Target, .from = o.from, .to = o.to, .skip_interceptors = o.skip_interceptors };
}

pub fn many_to_many(Target: type, o: Options) Relation {
    return .{ .kind = .many_to_many, .target = Target, .from = o.from, .to = o.to, .through = o.through, .through_from = o.through_from, .through_to = o.through_to, .skip_interceptors = o.skip_interceptors };
}
