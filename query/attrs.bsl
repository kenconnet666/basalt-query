//*
实体上的属性（basalt 的“库定义的属性”：一个普通的结构体类型，编译期用 #attr / #attrs 读；docs/design.md 第 5 节）。
每个都可以不写：不写就按约定。
*//

/// 表名（挂在结构体上）；不写：结构体名转蛇形再加 s（User → users、OrderItem → order_items）
pub const Table = struct { name: []const u8 = "" };

/// 主键（挂在字段上，几个字段都挂就是复合主键）；不写：名叫 id 的字段
pub const Pk = struct {};

/// 数据库生成（自增 / identity / 默认值生成）：insert 时不写这一列，生成的值回填
pub const Auto = struct {};

/// 列的细节：列名（不写：字段名）、怎么存（store）
pub const Column = struct {
    name: []const u8 = "",
    store: Store = .default,
};

pub const Store = enum { default, text, int, json, bytes };

/// 值对象：字段是嵌套的结构体，展开成多列，列名带这个前缀（不写：字段名 + "_"）
pub const Embed = struct { prefix: ?[]const u8 = null };

/// 逻辑删除：这一列是标记（bool 的 true = 已删除；别的类型用 deleted / active 给值）
pub const SoftDelete = struct {};

/// 作用域（挂在实体上）：这个实体的读写都只碰 field 这一列等于会话作用域里 key 的值的行——
/// 读（根表、联接、导航、子查询）自动加条件，insert 这一列用作用域的值，按主键的 update / delete 带上条件。
/// 只有经 `A.scoped(conn, 作用域)` 的会话读写它；不带作用域读写报 `error.scope_missing`（不会悄悄读到别的租户）。
/// 例：`@Scope(.{ .field = "tenant_id", .key = "tenant" }) const Order = struct { … }`
pub const Scope = struct { field: []const u8, key: []const u8 };

/// 乐观锁：整数的版本列，update / delete 带版本条件，没更新到行报错
pub const Version = struct {};

/// insert 以后不能改的列
pub const InsertOnly = struct {};

/// 插入时没给值就调这个函数（by 是函数：属性的值在编译期登记）
pub const Default = struct { by: *const fn () i64 };

/// 更新时没给值就调这个函数
pub const OnUpdate = struct { by: *const fn () i64 };
