//*
实体上的属性（basalt 的“库定义的属性”：一个普通的结构体类型，编译期用 #attr / #attrs 读；docs/design.md 第 5 节）。
每个都可以不写：不写就按约定。
*//

import sql.{Value};
import ..sql.shard.{Shard};

/// 表名（挂在结构体上）；不写：结构体名转蛇形再加 s（User → users、OrderItem → order_items）
pub const Table = struct {
    name: []const u8 = "",
    indexes: []const Index = &.{}, // 构建链（query.table(…).indexes(…)）给的
    comment: []const u8 = "", // 建表时的表注释
    shard: ?Shard = null,
    renamed_from: []const u8 = "" // 以前叫什么：同步时库里还是旧名字就改名
};

/// 能 select 进去的结构体：查出来的一行就是它，函数的返回类型写得出来（fn shelves(…) ![]ShelfCount）
///
///     @query.Row
///     const ShelfCount = struct { shelf: []const u8, n: i64 };
///     db.from(Book).group_by(|b| => b.shelf).select(|g| => ShelfCount{ .shelf = g.key, .n = g.count() }).to_list()
///
/// 它的字段是行里挨着的几列（每个都要选）；没标的结构体在行里是一列 JSON，所以要写明。套着的（.card = Card{ … }）一样
pub const Row = struct {};

/// 写在函数上、给编译器看的：调这个函数、最后一个实参是 lambda，就是声明一个视图（query.view，见 run/source.bsl）。
/// 编译器把 `f(a…, |p| => 值)` 当成 `f(a…, .{}).select(|p| => 值).as_view()` 查
pub const SqlView = struct {};

/// 主键（挂在字段上，几个字段都挂就是复合主键）；不写：名叫 id 的字段
pub const Pk = struct {};

/// 数据库生成（自增 / identity / 默认值生成）：insert 时不写这一列，生成的值回填
pub const Auto = struct {};

/// 列的细节：列名（不写：字段名）、怎么存（store）
pub const Column = struct {
    name: []const u8 = "",
    store: Store = .default,
    length: u32 = 0, // 建表时文本列写成 VARCHAR(length)（0 是各家默认的文本类型）
    precision: u32 = 0, // 小数列一共几位（0 是各家默认的）、小数点后几位：NUMERIC(precision, scale)
    scale: u32 = 0,
    unique: bool = false, // 建表时加 UNIQUE
    db_type: []const u8 = "", // 建表时的类型照写（POINT、VARCHAR(20) CHARACTER SET ascii）；空的按字段的类型定
};

pub const Store = enum { default, text, int, json, bytes, array }; // array：PostgreSQL 的数组列（col.array(T)）

/// 值对象：字段是嵌套的结构体，展开成多列，列名带这个前缀（不写：字段名 + "_"）
pub const Embed = struct { prefix: ?[]const u8 = null };

/// 逻辑删除：这一列是标记。bool 的 true、整数的 1 是已删除；`?DateTime`、`?Date` 是删除的时间，空的是没删（条件写 IS NULL）。
/// 删的时候还要写别的列（谁删的）用拦截器的 delete_as
pub const SoftDelete = struct {};

/// 加密的列（挂在文本字段上：[]const u8 / ?[]const u8）：写入前用会话上叫 key 的数据密钥加密（AES-256-GCM，crypt.bsl），
/// 读出后解密。同一个值每次加密结果不同：这一列不能当条件、排序、联接用（报 encrypted_column_in_sql）
/// deterministic：同一个值总是加密成同一个密文（nonce 由 HMAC(密钥, 附加数据 ‖ 明文) 定，同 AES-GCM-SIV 的“合成 IV”的思路）——
/// 这一列能在 == / != 里和值比（值按同样的方法加密再比密文）；代价是看得出两行的值是不是一样
/// searchable：确定性的，再带上片段的指纹，能用 contains / starts_with / ends_with 搜（crypt.bsl 的 seal_searchable，代价写在那里）
pub const Encrypted = struct { key: []const u8 = "default", deterministic: bool = false, searchable: bool = false };

/// 生成列：值由数据库按 sql 算（GENERATED ALWAYS AS (sql) STORED，建表时写进去）；insert / update 不写它（同 @Auto），读照常
pub const Generated = struct { sql: []const u8 };

/// 实体上的索引（`pub const indexes = [_]query.Index{ .{ … }, … };`，建表时 CREATE INDEX）：columns 是字段名、expressions 是 SQL 表达式（二选一），
/// unique 唯一索引，where 是部分索引的条件（MySQL 没有：报 partial_index_unsupported）
pub const Index = struct {
    name: []const u8 = "", // 不写是 ix_表_列_列（唯一的是 ux_），见 ddl.named
    columns: []const []const u8 = &.{},
    expressions: []const []const u8 = &.{},
    unique: bool = false,
    where: ?[]const u8 = null,
    using: []const u8 = "", // 索引的种类：gin、gist、brin、hash……（PostgreSQL）、hash（MySQL）；空的是默认的 B 树
};

/// 乐观锁的版本列：update / delete 带版本条件，没更新到行报错。next 是下一个版本（UUID、随机串这类）；没有时是整数加一
pub const Version = struct { next: ?*const fn () Value = null };

/// insert 以后不能改的列
pub const InsertOnly = struct {};

/// 插入时没给值就调这个函数（by 是函数：属性的值在编译期登记）
pub const Default = struct { by: *const fn () Value };

/// 库里的默认值（建表时 DEFAULT (sql)，比如 CURRENT_TIMESTAMP）：插入语句不写这一列时库里填
pub const DbDefault = struct { sql: []const u8 };

/// 列的值在库里转换（对照 easy-query 的 ColumnValueSQLConverter）：写入时套 write、读出和条件、排序里套 read，都是一段 SQL，$1 是值 / 列
pub const SqlConvert = struct { read: SqlFn, write: SqlFn };

/// 插入时这一列写一段 SQL（对照 easy-query 的 GeneratedKeySQLColumnGenerator、插入时的 columnConfigure）：序列、库里的函数；$1 是给的值，可以不用
pub const InsertSql = struct { sql: SqlFn };

/// 改过列名（code-first 同步：库里还是旧名字的列改成新名字，数据留着）
pub const RenamedFrom = struct { from: []const u8 };

/// 值要合的规则（列的 .rule(…)）：不合的给原因。只有 query.check 用；v 指着值（可空的列指着里面的）
pub const Rule = struct { reason: *const fn (*const anyopaque) ?[]const u8 };

/// 列的注释（建表时：MySQL 写在列上，PostgreSQL 另一条 COMMENT ON，SQLite 没有）
pub const Comment = struct { text: []const u8 };

/// 写在函数上：查询里调它时翻成这段 SQL（$1 … $9 是参数，可以用几次、可以不用——内存里才要的分配器）。
/// 函数的体是内存里的同一件事，查询不看它；没有内存里的写法就 #panic。值要写成字面量（编译器直接读）
///
///     @query.SqlFn(.{ .postgres = "similarity($1, $2)" })
///     pub fn similarity(a: []const u8, b: []const u8) f64 { #panic("only in a query"); }
///     db.from(Post).order_by_desc(|p| => similarity(p.title, word))
pub const SqlFn = struct {
    sqlite: []const u8 = "", // 空的是没有：渲染时报 unsupported
    postgres: []const u8 = "",
    mysql: []const u8 = "",
    sql: []const u8 = "", // 上面没写的方言都用它
};

/// query.incoming 的模板：渲染器自己认，不照字面写
pub const incoming_sql = "incoming($1)";

/// 写在类型上：它是窗口（win.Over）。带 @SqlFn 的函数最后一个参数是这个类型时，翻成 `模板 OVER (…)`；
/// 窗口从一个没有参数的函数开始（win.over()），接着的方法叫 partition_by / order_by / order_by_desc / rows / range（编译器按这几个名字翻）
///
///     @query.SqlFn(.{ .sql = "NTILE($1)" })
///     pub fn ntile(n: i64, o: win.Over) i64 { #panic("only in a query"); }
pub const SqlWindow = struct {};

/// 写在函数上：查询里调它时翻成计划里的函数 func（plan.Func 的成员名），每个方言自己知道怎么写。
/// 名字里的 $1 … $9 换成那个参数（枚举字面量）的名字；别的参数（至多两个）是它的实参，有不用的（分配器）时在 .args 里点名："$2 $3"
///
///     @SqlCall(.{ .func = "ts_trunc_$2" })
///     pub fn trunc(d: DateTime, comptime unit: Unit) DateTime
pub const SqlCall = struct { func: []const u8, args: []const u8 = "" };

/// 写在函数上：group_by 的键外面套它时按 mode（plan.GroupMode 的成员名）分组
pub const SqlGroup = struct { mode: []const u8 };

/// 更新时没给值就调这个函数
pub const OnUpdate = struct { by: *const fn () Value };
