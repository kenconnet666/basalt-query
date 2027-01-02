# basalt-query 设计

## 1. 分层

| 层 | 放什么 | 依赖 |
|---|---|---|
| core | 实体声明（`@entity`、列属性）、查询表达式树（语言的 `#QueryExpr`，查询在编译期交给 `translate`）、**和方言无关的 SQL 语法树 `Plan`**（Select / From / Join / Where / Group / Order / Limit，表达式节点：列、常量、参数、运算、函数调用） | sql（basalt-sql-drive） |
| dialect | 每个数据库一个小模块：`sqlite` / `postgres` / `mysql`。把 `Plan` 渲染成 SQL 文本 + 参数列表，管：标识符引号、占位符（`?` / `$1` / `?1`）、布尔和类型名、分页写法、`RETURNING`、upsert、函数映射表、**能力表** | core |
| 执行 | 经驱动跑渲染出来的 SQL，结果按位置解码（`sql.decode`） | 驱动（可选） |

驱动仓库只管传输和编码（连接、认证、协议、值的编解码）；**方言不放进驱动**：同一个驱动可以接不同方言（MySQL 驱动连 MariaDB 或 TiDB），方言只和 SQL 的写法有关。

## 2. 公共部分和方言怎么分

- **公共**：`Plan` 的结构、表达式的类型检查、名字的解析（实体 → 表、字段 → 列）、导航（`u.company.name` → `LEFT JOIN`）、`null` 传播规则（`o.x` 对 `?T` 取字段：整个是 null，同 EasyQuery-TS，basalt 的 query.md 第 6.3 节）、参数的收集。
- **方言**是一份**编译期的常量表 + 几个钩子**，不是运行时的虚函数：

  ```zig
  pub const Dialect = struct {
      name: []const u8,
      placeholder: enum { question, dollar_n, question_n },   // ? / $1 / ?1
      quote_open: u8, quote_close: u8,                         // " " 或 ` `
      caps: Caps,                                              // 能力表：returning、lateral、bool_type、json……
      pub fn limit(self, p: *Printer, limit: ?u64, offset: ?u64) void;   // LIMIT/OFFSET 的写法（SQL Server 以后是 OFFSET/FETCH）
      pub fn func(self, name: Func, p: *Printer, args: []const Expr) bool; // 中性函数 → SQL 文本；false 是这个方言没有（编译错误）
  };
  ```
- **函数用一张中性的白名单**（`lower`、`upper`、`length`、`substr`、`coalesce`、`now`、`concat`、`like`……），每个方言写自己的映射；用到了方言没有的 → **编译错误**，带上方言名和函数名。
- **能力不够的写法是编译错误**：`full join` 在 MySQL 上、`RETURNING` 在 MySQL 上、窗口函数在旧 SQLite 上……编译期按 `caps` 查（目标方言是类型参数 `Dialect`，查询在编译期就知道）。
- **方言专属的写法**走逃生口 `raw("…", .{参数})`（参数照样绑定，不拼进文本），并且只有方言开了对应的 `caps.raw` 才能用。

## 3. 和驱动的接口

驱动在 [basalt-sql-drive](https://github.com/kenconnet666/basalt-sql-drive)（用户 2026-12-21 定：三个驱动仓库和原来的 `std.db` 并成一个仓库）。它的 `sql` 包是**统一契约**
`sql.Conn`（`execute(text, args) !Exec`、`cursor(text, args) !Rows`、`command(text)`（BEGIN、SAVEPOINT 这类控制语句，走文本协议：MySQL 的预处理协议不认它们）、`ping`、`close`，
关联常量 `Rows`、`returning`），三个驱动各自实现。
ORM 只对这个契约写：`query.Adapter(C, 方言)`（`query/run/adapter.bsl`）是一份泛型的执行（出口方法 `to_list` / `first` / `first_or_error` / `single` / `find` / `find_or_error` / `count` / `any` / `sum` / `min` / `max` / `avg` / `page` / `stream` / `to_map` / `to_sql` / `explain`，写入 `insert` / `insert_one` / `update` / `delete` /
`upsert` / `hard_delete` / `update_where` / `delete_where`、嵌套投影的 `Ops`），三个适配包各用自己的连接类型和方言展开一份（`exec.bsl` 里一行转发）；
数据库之间的差别都在驱动和方言里（参数怎么绑、影响行数和新行主键从哪来：`C.returning` 为 true 时写 `INSERT … RETURNING`）。参数值 `Value`、`value_of`、连接池 `Pool` 也在 `sql` 包。

## 4. 依赖

核心包 `query` 只依赖 basalt-sql-drive 的 `sql`（统一抽象，不含具体的数据库）；具体的驱动是适配包和使用的人加的依赖。本仓库的测试用 `package.jsonc` 里的三个驱动（开发时 `path` 指向并排的本机仓库，发布时换成 `url` + `hash`，`basalt pack` 打的包）。真数据库的测试（SQLite 的 `:memory:`、WSL / CI 里的 PostgreSQL 和 MySQL 容器）和内存查询做差分：同一批查询在内存里和在库里结果必须一样。

## 5. 实体怎么声明（2026-12-21 改成构建链，用户定：不用注解，照 easy-query-ts 的 entity + col；映射写在实体上，关系图写在 Schema 里）

**一句话：`query.table(…).fields(.{ … })` 就是一个类型：按链在编译期造出普通的结构体**（用户 2026-12-23 定：去掉外面的 `query.Entity(…)` 一层）（值照旧写 `.{ .id = 1, … }`、`#fields` 照旧能列）；
链上的设定变成字段和类型上的“库定义的属性”（`model/attrs.bsl`：Table、Pk、Auto、Column、Embed、SoftDelete、Version、Default、OnUpdate、InsertOnly、Encrypted、Generated），
ORM 其余部分（meta.bsl、写入、建表）照旧读属性。编译器那边要的两样：编译期参数可以是一串调用（交给编译期的解释器算）、`#Struct` 带字段 / 类型的属性（`#attr_set`）。
手写结构体加属性（`@Table(…) const User = struct { @Pk id: i64, … }`）也照旧能用（底层就是它），不推荐。

### 5.1 写法（`model/entity.bsl`、`model/col.bsl`；用例 `query/model/entity_test.bsl`）

```zig
const col = query.col;
pub const User = query.table("t_user").columns(.as_is).fields(.{
    .id = col.bigint().pk().auto(),               // 主键 + 库里生成（插入时不写，回填）；几列都 .pk() 是复合主键；没有 .pk() 时名叫 id 的字段是主键
    .name = col.text().length(50).unique(),       // VARCHAR(50) UNIQUE
    .born = col.int().nullable().named("birth_year"), // 可空（字段的类型变成 ?i32）、列名单给
    .prefs = col.json(Prefs),                     // 存成 JSON
    .status = col.of(Status),                     // 枚举默认存成员名（文本）；枚举里写 pub const DbType = i32; 就存成员的数值
    .home = col.embed(Address).prefix("h_"),      // 值对象：展开成 h_city、h_street……（默认前缀 字段名_）
    .balance = col.of(Money),                     // 别的类型：distinct、枚举、带 DbType 的、宽的整数 / 浮点……
    .deleted = col.boolean().soft_delete(),       // 逻辑删除：delete 改写成 update，读 / 改 / 导航都只看没删的
    .rev = col.of(u32).version(),                 // 乐观锁
    .created_by = col.text().insert_only(),       // 插入以后不能改
    .created_at = col.bigint().default(now),      // 插入时没给就调 now()
    .updated_at = col.bigint().on_update(now),    // 更新时调
    .secret = col.text().encrypted("pii"),        // AES-256-GCM（.deterministic() 时能当相等的条件，.searchable() 时还能 contains / starts_with / ends_with）
    .total = col.float().generated("price * qty"),// 生成列
    .price = col.decimal(d64).digits(8, 2),       // NUMERIC(8, 2)（SQLite 的小数存成文本，不写位数）
    .email = col.text().rule(schema.str().email()), // 值要合的规则（标准库 std.core.schema），query.check 查
});
```

- **写库以前查一遍**（`model/check.bsl`，用例 `query/model/check_test.bsl`；2026-12-25，对照 easy-query-ts 的 `validators`）：
  `query.check(User, &form, &bad)` 按实体的声明查长度（按字数，不按字节）、小数位、`.rule(…)`、该给的给了没有，值对象一层层查进去（`address.city`）；
  `query.check_patch` 查一份改动，null 是没给。表单是任意的结构体，字段按名字对到实体（没有的是编译错误）。给的数是几处不对，`query.Invalid` 里有字段、
  是哪一种、上限、一句英文的原因。枚举、整数、日期、JSON 列的形状由类型管住，不用查。写库（insert / update）不会自己去查：要查的自己调。

- **列的入口**（`col.`）：`int`（i32）、`bigint`（i64）、`float`（f64）、`boolean`、`text`、`bytes`、`date`、`datetime`、`uuid`、`decimal(T)`、`json(T)`、`embed(T)`、`of(T)`、`stored(T, store)`。
  basalt 的类型名（`i64`、`bool`）不能当函数名，所以整数叫 `int` / `bigint`，别的一律 `of(T)`。
- **表**：`query.table(名字)`，`.columns(规则)` 定字段名到列名的规则——`.as_is`（默认：basalt 的字段本来就是蛇形）、`.upper_snake`（`ORDER_ID`）、`.camel`（`orderId`）；
  单列 `.named(…)` 优先。`.indexes(&.{ … })` 一起建索引（`Index` 的 columns 是字段名；名字不写自动取：`ix_表_列_列`，唯一的是 `ux_`，太长的、照表达式建的末尾是内容的 CRC32，每回一样）。表名不写 `table(…)` 时从结构体名算（蛇形 + s），构建链总要写 `table`。
- 自己定的：列的类型做在描述的类型参数里（`ColT(T)`）——描述本身只是普通的值，才能当编译期参数；`.nullable()` 换成 `ColT(?T)`。

### 5.2 关系：写在关系图（query.Schema）里（2026-12-21，用户定：Schema 只管关系图，映射在实体上）

```zig
pub const App = query.Schema(.{ Company, User, Post, Role, UserRole }, .{
    .Company = .{ .users = query.many(User, .{ .to = .company_id }) },
    .User = .{
        .company = query.one(Company, .{ .from = .company_id }),          // 多对一
        .posts = query.many(Post, .{ .to = .user_id }),                   // 一对多
        .latest = query.one_of_many(Post, .{ .to = .user_id, .order_by = .id, .descending = true }),
        .roles = query.many_to_many(Role, .{ .through = UserRole, .through_from = .user_id, .through_to = .role_id }),
    },
    .Post = .{ .author = query.one(User, .{ .from = .user_id }) },
});
var db = sqlite.session(App, a, &conn);   // 会话从关系图开：db.from(User) 的导航、save / remove 的子行都按 App 找
```

- 字段名是**枚举字面量**（`.company_id`，basalt 的 enum literal：没有类型可落时只在编译期有，`#tag_name` 读名字）；几列的键 `query.keys(.tenant_id, .id)`
  （`.{ .a, .b }` 在 basalt 里是字段的简写，不能当一串枚举字面量）。建元数据时对着两边实体的字段查：写错、关系名和字段重名都是编译错误。
- 图的键是实体的名字：`const User = query.table(…).fields(…)` 造的类型叫 `User`（编译器给 `#Struct` 造的类型起第一个别名）；Schema 查键都是列出的实体。
- 实现（自己定的）：关系图是类型参数一路带着——`SessionOf(App)` → `From(Src(App, User, …))` → 元数据 `MetaIn(App, User)`（导航到的目标也按 App）；
  编译器翻链式查询时从数据源类型的 `Schema` 声明拿图，按 `Schema.graph.<实体>.<关系>.target` 找目标类型（图是编译期的常量，取字段在检查时折掉）。
  `query.NoSchema`（空的图）时照旧读手写结构体上的 `pub const relations`（下面的旧写法，测试换完以后去掉）。

- **列表页的请求**（对照 parseTableRequest / Queryable.table）：`const page = try db.from(Order).select(|o| => .{ … }).table(try query.parse_table_request(a, try query.query_pairs(a, 查询串)));`
  给 `.{ rows, total, page, size }`。表头筛选 `filter.列`（IN，值按列的类型读）、关键字 `search.列`（包含，只认文本列）、`sort`（`-amount,name` 或 `amount desc`）、
  `condition`（条件树的 JSON：all / any / not、eq … between、in、contains、empty、isNull）、`total`（带了不再数）；列只认结果行的字段（白名单），别的参数 `req.param(…)`。
  做法：查询的计划当派生表（列名是字段名），外面加条件、排序、分页，另一条 COUNT(*)（`query/run/table_request.bsl`）。
  官方 search 扩展的参数约定（`name=x&name-op=lml`、`id-1` / `id-2` 的区间、`inn`、`sort=id:desc`、`current`）用 `query.parse_search_request(a, 键值对, .{ .fields = … })`，翻成条件树交给同一个 `table()`。日期时间列上只写日期的区间按整天算，零点按 `day_offset_minutes`。
- **按键填充**（对照 fillMany / fillOne）：不声明关系也能把子行挂到父行上——`const posts = try db.from(Post).order_by(|p| => p.id).fill_many(.user_id, users, .id);` 给 `[][]Post`（和 `users` 一一对齐），
  `fill_one` 给 `[]?Row`；父行的键去重后按 `IN` 读一次，查询可以是别的库的会话；查询的行要带着那个键字段，不能带 take。没有嵌进 select（结果是分开的数组，显式、不藏一次查询）。
- **一定有目标**（对照 relation options 的 required）：`query.one(Company, .{ .from = .company_id, .required = true })`——INNER JOIN（没有目标的行被滤掉），点出来的列不可空。
- **固定的条件**（对照 relation filters）：`.shown = query.many(Post, .{ .to = .user_id, .where = published_post })`，`fn published_post(p: Post) bool { return p.published; }`——
  一对多的 any / count / 嵌套投影只算满足的，多对一的条件进 JOIN 的 ON（不满足时导航是 null，主表的行还在）。
- **任意条件**（对照 manyOn / oneOn）：`.subs = query.many_on(Dept, under)`、`.parent = query.one_on(Dept, parent_of)`，条件函数收两行（`fn under(d: Dept, c: Dept) bool { return c.path.starts_with(d.path) and c.id != d.id; }`）；
  没有外键列：any / count / 聚合、点列、嵌套投影都行，save 不行。`x.starts_with(另一列)` 是 `LIKE (列 || '%')`（列里的 % _ 不转义）。
- **合成**（对照 easy-query 的 mergeSchemas / mount）：`query.Merge(Accounts, Content)` 把两组合成一组（各自的、跨组的关系都能用；两组的图里有同一个实体是编译错误）；
  `db.with_schema(G2)` 换一张图，同一个连接、事务、拦截器——在事务里挂上另一组写的也在这个事务里。

旧写法（手写结构体 + 属性，关系写在实体里）：

```zig
const User = struct {
    @Pk @Auto id: i64,
    company_id: ?i64,
    pub const relations = comptime .{
        .company = belongs_to(Company, .{ .from = &.{"company_id"} }),
        .posts   = has_many(Post, .{ .to = &.{"user_id"} }),
    };
};
```

**每一种关系**（`relations.bsl` 里已经写了，`relations_test.bsl` 验证了：两个实体互相引用、编译期读得到种类和列、目标实体能反射）：

| 写法 | 意思 | 外键在哪 | 默认 | 导航的类型 |
|---|---|---|---|---|
| `belongs_to(Company, .{ .from = &.{"company_id"} })` | 多对一：我有个外键指向它 | 我这边（`from`） | `to` = 对方的主键 | `?Company`（`company_id` 是 `?i64`）或 `Company`（`company_id: i64`） |
| `has_one(Profile, .{ .to = &.{"user_id"} })` | 一对一：它有个外键指向我 | 对方（`to`） | `from` = 我的主键 | `?Profile` |
| `has_many(Post, .{ .to = &.{"user_id"} })` | 一对多 | 对方（`to`） | `from` = 我的主键 | 一串 `Post`（查询里 `u.posts.select(…)`、`u.posts.count()`） |
| `many_to_many(Role, .{ .through = UserRole, .through_from = &.{"user_id"}, .through_to = &.{"role_id"} })` | 多对多，经中间表（它也是个实体，常常是复合主键） | 中间表 | `from` / `to` = 两边的主键 | 一串 `Role` |
| `query.path(Menu, query.via(.roles, .menus))` | 直达：沿着已有的导航一路走到目标（段段多对一的像多对一一样点列、共用 JOIN；有一对多 / 多对多的段时 any / count / 嵌套投影，经几条路到同一行只算一次） | — | — | 同最后一段 |

- **复合外键**：`.from = &.{ "tenant_id", "id" }`、`.to = &.{ "tenant_id", "member_id" }`，两边个数必须一样（编译期检查，不一样是编译错误），按位置一一对应。嵌套投影（`.notes = m.notes.select(…)`）也按每一列拼回父行；父行可以是复合主键。
- **带固定条件**：`has_many(Post, .{ .to = &.{"user_id"}, .where = big_posts })`，条件是个函数（和 5.3 的可复用条件同一种），进 `ON`（`LEFT JOIN` 因此不会丢主表的行）；
  实体上的 `@SoftDelete` 这类拦截器对目标表也自动生效，条件同样进 `ON`。
- **名字**：关系的名字就是导航的名字（`.company` → `u.company`），不能和字段重名（编译错误）。
- **两个实体互相引用没有问题**（`Company.relations.users` 引用 `User`，`User.relations.company` 引用 `Company`）：类型是惰性解析的。
- **`comptime` 要写**：全局的初始值是编译期算的，里面调函数（`belongs_to(…)`）要写 `comptime .{ … }`。
- **读关系**（ORM 内部用，用户不用写）：`E.relations.company` 是一个 `Relation` 值（种类、目标类型、列名），只存在于编译期；
  取目标实体用类型函数（`fn TargetOf(E: type, comptime name: []const u8) type { return #field(E.relations, name).target; }`），因为“类型”不能存进变量。

**导航怎么用**（语言侧，查询的写法见 basalt 仓库 `docs/query.md`）：

```zig
users.where(|u| => u.company.name == "acme").select(|u| => u.name)              // belongs_to：LEFT JOIN company（外键可空）；外键不可空时 INNER JOIN
users.where(|u| => u.posts.any(|p| => p.amount > 5))            // has_many：EXISTS 子查询
users.select(|u| => .{ .name = u.name, .n = u.posts.count() })         // 聚合：每行一个关联子查询（量大时可改成分组 join）
users.select(|u| => .{ .name = u.name, .roles = u.roles.order_by(|r| => r.name).select(|r| => r) })   // 一对多 / 多对多的嵌套结果：第二条查询按 IN 拼装
```

- 导航结果可空时（`belongs_to` 的外键是 `?i64`）对它取字段按 null 传播（query.md 第 6.3 节：`u.company.name` 是 `?[]const u8`）。
- **不做懒加载**：导航字段不存在结构体里，没有“访问时偷偷发一条查询”。要关联的数据就在 `select` 里写出来。
- 显式 `join`（没声明关系的两张表、自连接）仍然可用（query.md 第 6.3 节）。

### 5.3 可复用的条件

```zig
fn of_tenant(row: $R, id: i64) bool {            // 编译期约束：R 必须有 tenant_id 字段，没有是编译错误
    comptime { if (!#has_field(R, "tenant_id")) #compile_error("of_tenant needs a tenant_id field"); }
    return row.tenant_id == id;
}
orders.where(|o| => of_tenant(o, 7))                 // 到处能用：体只是一句 return 的函数，编译器内联翻成 SQL
```

##### 选成自己的结构体：`@query.Row`（2026-12-28，自己定的）

没写类型的 `.{ … }` 函数的返回类型写不出来。给结构体标上 `@query.Row`，`select` 里写它的字面量，查出来的一行就是它：

```zig
@query.Row
const ShelfCount = struct { shelf: []const u8, n: i64 };

fn shelves(db: *const $S) ![]ShelfCount {
    return db.from(Book).group_by(|b| => b.shelf).select(|g| => ShelfCount{ .shelf = g.key, .n = g.count() }).to_list();
}
```

- 要标：结构体在行里本来是一列 JSON，这里是挨着的几列，两样看写法分不开；没标就写进 `select` 的，报错里说加上它。
- 每个字段都要选（有默认值的也要写：读的时候一个字段一列）；写的先后随便，编译器照声明的先后排。类型对不上指着那一项报。
- 套着用（`.by = Who{ … }`）、嵌套的列表里（`a.books.select(|b| => Line{ … })`）、视图里（类型在视图自己的模块里认）、连接的、`first` 都行。
- 套着的一行（`.by = .{ … }` 也是）在上面接着查得了：`….where(|x| => x.by.name == "…")`。以前到运行时才报 `derived_columns_mismatch`。

### 5.3.0 视图：可复用的投影（2026-12-24，用户定：视图写成交给 ORM 的 lambda）

对照 easy-query-ts 的 `defineView(schema, 实体, lambda)`。lambda 里和 `select` 里一样写——列、导航、关系上的聚合、嵌套的
列表、别的视图都行；声明在文件顶层、函数里都可以。

```zig
const comment_card = query.view(App, Comment, |c| => .{ .body = c.body, .by = c.author.name });
const post_card = query.view(App, Post, |p| => .{
    .title = p.title,
    .replies = p.comments.count(),
    .comments = p.comments.order_by(|c| => c.id).select(comment_card),      // 列表里是另一个视图
});
const author_card = query.view(App, User, |u| => .{ .name = u.name, .company = u.company.name, .posts = u.posts.select(post_card) });

db.from(User).where(|u| => u.age > 18).order_by(|u| => u.id).select(author_card)   // 整个 select 是它（人 → 帖子 → 评论，三层）
db.from(Comment).select(|c| => .{ .id = c.id, .card = comment_card(c) })           // 当其中一项
const row: #TypeOf(post_card).Row = …;                                             // 行的类型
```

- 视图是一个不占地方的值，只带着类型（`Row`、`Entity`、`Schema`）；行的类型从 lambda 推出来，不用另写结构体。
- 编译器把视图的 lambda 的体原样贴进用到它的查询里（`query.view` 带着 `@SqlView`，basalt 仓库的 docs/query.md 第 3 节），
  所以体里只能用它的参数、字面量、自己模块里的函数和别的视图；出的 SQL 和手写在 `select` 里的一样。
- 里面有嵌套列表的视图只能整个当 `select`（或者当嵌套列表的 `select`），不能当其中一项：列表是另一条 SQL，只能在最外层。
- 以前的写法（`@View` 的结构体 + 体是一句 return 的函数）去掉了：函数体照普通代码查，实体上没有关系的字段，导航和列表
  写不了。现在函数返回一行会报错、提示改成视图；返回一个值的函数（可复用的条件、表达式，上一节）照旧。

### 5.3.00 查询值是借用的（2026-12-24，用户定）

链拼出来的查询值（`const q = users.where(…).select(…);`）只在写它的那个函数里有效：它的参数、连接进来的源、`in` 的
子查询、子查询直接读的源都是指回那个函数的指针和切片。所以：

- **不能返回、不能存到外面**（全局变量、结构体里带出去）：编译器报 S031。以前没有检查，带参数的查询返回以后再执行是
  悄悄坏掉的（参数成了垃圾）。参数传进来的查询值可以接着加修饰再返回（它借的是调用方的）。
- **要复用**：投影声明成视图（第 5.3.0 节），条件写成函数（第 5.3 节），或者写一个收会话和参数、当场执行、返回结果的函数。
  起了名字的 CTE（`q.cte(a, "名字")`、`recursive`）当场计划好、放在分配器上，能带着走。
- **换来的**：查询值从 55296 字节降到 4864 字节（以前按值装着十七份子查询的计划，每份里又有按张数定长的“换成哪张表”）；
  连几张表、连进来几条查询、几个 `in` 子查询、子查询直接读几个源都不设上限。UNION 的成员也不设上限（成员放进分配器、一个连一个：会话上的查询用会话的分配器，不在会话上的写 `q1.union_all(a, q2)`）。
- 实现：连接的源由编译器按地址交来（`run_join(树, &参数, &.{ 源… }, lambda)`），`Joined` 只留一个指针和一个按下标取
  的函数，plan 时再问每个源“换成哪张表 / 是哪条查询”；编译期翻好的计划是指向静态数据的指针。

### 5.3.1 拦截器

租户、数据权限、审计这类“每条语句都要带上的东西”用拦截器（用户 2026-12-21 定：去掉 `@Scope`，照 easy-query-ts 做拦截器，方便用户自己写；
query/run/intercept.bsl）。拦截器是一个接口，`name` 必须给，其余方法有默认实现（什么也不做），用户的结构体只写要的几个：

| 方法 | 什么时候调 |
|---|---|
| `filter(f: *Filter)` | 读、改、删时每个表引用一次（根表、显式 join 的 ON、导航的 LEFT JOIN、any / count 和嵌套投影的子查询、按主键 / 按条件的 update、delete）；`f.kind` 是语句种类，`f.eq(字段, 值)` / `f.add(条件)` 加条件，实体没有这个字段时 `eq` 不加 |
| `before_insert(row: *Values)` / `before_update(set: *Values)` | 插入的每一行、更新的 set（实体更新、update_where）在加密、渲染之前：`set` / `fill` / `remove` 按字段名改值 |
| `delete_as(set: *Values)` | 删除前问：放了值就改成 UPDATE 这些列（逻辑删除、删除人） |
| `after_write(ev: *const WriteEvent)` | 写入成功之后：种类、表、影响行数、是不是改成了逻辑删除、写了什么（`ev.values`：拦截器处理完、加密之前的明文）、改之前的整行（`ev.before`） |
| `on_execute(ev: *const ExecEvent)` | 会话执行的每条语句（读、写）执行完以后：SQL、参数、改了几行 / 读了几行、用了多久、出错了没有（慢查询日志、指标） |
| `wants_before()` | true：按实体 update / delete 之前先按主键读一次原来的整行（多一条 SELECT）；按条件的 update_where / delete_where 不给 |
| `enabled()` / `protected()` | 默认关着（要 use 才生效）/ 受保护（全关时还在，只能按名字关） |

```zig
var tenant = query.Tenant{ .field = "tenant_id", .value = .{ .int = 7 } };   // 内置：读改删加条件、插入填值、更新不改它；受保护
var audit = Audit{ … };                                                        // 自己的：实现 name、after_write
const db = query_pg.session(&conn, .{ .interceptors = &.{ &tenant as query.Interceptor, &audit as query.Interceptor }, .keys = keys });
try db.to_list(a, orders.select(|o| => o));                                      // WHERE t0.tenant_id = 7
try db.to_list(a, orders.select(|o| => o).no_interceptor("tenant"));           // 这条语句关掉
const admin = db.with_interceptors(query.Toggle.skip_all());                     // 这个会话之后全关（tenant 受保护，还在）
```

实现：编译期翻好的 Plan 在每个表引用处留一个占位（`Expr.hook`：实体、别名），渲染时按这条语句生效的拦截器展开成条件——
没有拦截器时 SQL 和原来一模一样（AND 链里展开成空的直接去掉），编译期翻译照旧只做一次。内置的 `@SoftDelete` 也走这条路，名字是
`"softDelete"`（`with_deleted()` 关掉它）；删除不加“没删”的条件（已经逻辑删除的行还能真删），按主键的更新加。
开关会话上一份、语句上一份，语句的叠在会话的上面；查询里只在一张表上关写在数据源上：`.join(users.skipping("softDelete"), …)`、`orders.skipping("tenant").where(…)`；关系上还可以写 `.skip_interceptors = &.{"softDelete"}`：沿这个关系读目标表
（导航的 LEFT JOIN、any / count、嵌套投影）时关掉（已删除的机构也能显示）；开关里写了没注册的名字报 `error.unknown_interceptor`（easy-query-ts 在编译期报：
这里的名字是运行时的字符串，自己定的）。不经会话（`query_pg.to_list(a, &conn, q)` 这些）只有内置的 softDelete。
upsert 冲突时的更新不带拦截器的条件（各方言的冲突子句没法都带条件）：租户这类隔离的表用主键里带租户列，或者不用 upsert。

### 5.4 对照 easy-query-ts（`C:\Users\lionheart\IdeaProjects\easy-query-ts`）

| easy-query-ts | 这里 |
|---|---|
| `entity('t_user', { id: col.bigint().primaryKey().generated() })` | 结构体 + `@Table`、`@Pk @Auto` |
| `.nullable()` | `?T`（语言自带） |
| `.named()` / `col.enum` / `col.json(schema)` / `embed` / `.$type<Brand>()` | `@Column(.{ .name })` / 枚举 + `@Column(.{ .store })` / `@Column(.{ .store = .json })` / `@Embed` / `distinct` 类型 |
| `$default` `$onUpdate` `softDelete` `version` `insertOnly` `encrypted` | 同名的 `@Default` `@OnUpdate` `@SoftDelete` `@Version` `@InsertOnly` `@Encrypted` |
| `defineSchema` 里的 `r.one / many / manyToMany / path` | 实体里的 `relations`：`belongs_to / has_many / many_to_many / path` |
| `defineScope` / 拦截器 | 带约束的函数（查询里调，内联成 SQL）/ `query.Interceptor`（接口，默认方法）+ `session(&conn, .{ .interceptors })` |
| `planSync`、`eqts pull`（code-first、反向生成） | **不做**（迁移手写 SQL，第 6 节）；只留只读的 `verify` |

### 5.5 验证过的实现细节（2026-12-20）

- 属性读得出来：`#attr(User, Table)`、`#attr(field, Pk)`、`Column` 的值；
- **属性里可以放函数**：`@Default(.{ .by = now })`、`@OnUpdate(.{ .by = now })`，`Default = struct { by: *const fn () i64 }`，编译期读出来、运行时调（`entity_test.bsl`）；
- 关系：`pub const relations = comptime .{ … }` 里调 `belongs_to(…)` 这类函数，互相引用没问题（`relations_test.bsl`）；
- 属性读出来、拼 SQL 全在编译期（`#fields` / `#attr`），列清单、占位符个数、`Row` 的解码都是常量，运行时只剩绑定和执行。

### 5.6 事务（2026-12-21，自己定的：照 easy-query-ts 的 transaction / afterCommit / lock，写法照项目的约定用 `var` + `defer`，不用回调）

```zig
var tx = try db.begin(a, .{ .isolation = .serializable });   // db 是会话；BEGIN 的写法在方言里（Dialect.begin）
defer tx.rollback();                                         // 没提交就回滚；回滚以后做 after_rollback 登记的事
if (!try tx.lock(Instance, id)) return error.not_found;     // 锁住这一行直到事务结束：FOR UPDATE；SQLite 把主键写回自己拿写锁
try tx.session.insert(a, Order, &.{order});                  // tx.session：带着这个事务的会话（拦截器、密钥同 db）
tx.after_commit(#fn_box(a, [order] || => mailer.send(order)));
var sp = try tx.savepoint();                                 // 嵌套：SAVEPOINT；回滚只回到这里，它登记的提交以后的事也不做
try tx.commit();                                             // COMMIT，再依次做 after_commit 登记的事（都做完报第一个错误）
```

拦截器的 `after_write` 里 `ev.after_commit(f)`：在事务里登记到所在的那一层，不在事务里马上做。已经在事务里再 `begin` 报 `already_in_transaction`（嵌套用 savepoint）。
SQLite 的 BEGIN 写成 `BEGIN IMMEDIATE`（一开始就拿写锁，不在第一次写时升级撞上 SQLITE_BUSY）；MySQL 的隔离级别用 `SET TRANSACTION` 设在下一个事务上。

## 6. 迁移（建议：手写 SQL，Flyway 式，和 ORM 无关，不做 code-first）

**可行，而且合适**——理由：DDL 是各数据库方言差异最大的地方（类型、索引、约束、触发器、分区），code-first 要把这些都抽象一遍，抽象不全就得逃生口；手写 SQL 对数据库的能力一点不打折，迁移文件本身就是审计记录。ORM 只管查询和写入，两边没有耦合。

**放在 basalt-query 仓库里**（用户 2026-12-20 定：不拆单独的仓库），做成一个子包 `migrate/`（`query.migrate`）：只依赖驱动，不依赖 ORM 的别的部分，所以不用 ORM 的项目也能单独用它。做法照 Flyway：

| | |
|---|---|
| 文件 | `migrations/V001__create_users.sql`（版本号 + 两个下划线 + 描述）；可重复的 `R__views.sql`（内容变了就重跑）；按方言覆盖 `V003__x.postgres.sql` / `.sqlite.sql` / `.mysql.sql`（有就用它，没有用通用的 `.sql`） |
| 历史表 | `schema_history(version, description, checksum, applied_at, duration_ms, success)`；表名可配 |
| 执行 | 按版本号升序、只跑没跑过的；**校验和**（SHA-256）对不上已执行的文件 → 报错停（防改历史）；缺了中间版本（后补的低版本）默认报错、可选 `out_of_order` |
| 并发 | 跑之前取库级锁：PG `pg_advisory_lock`、MySQL `GET_LOCK`、SQLite 用 `BEGIN EXCLUSIVE`；多个实例同时启动不会重复跑 |
| 事务 | 每个文件一个事务（PG、SQLite 的 DDL 可回滚）；**MySQL 的 DDL 会隐式提交**，那里文件只能整个成功或留下 `success = false` 的记录要人处理（文档里写明，不假装能回滚） |
| 回滚 | 不做自动回滚（Flyway 社区版也没有）；要回退就写一个新的向前的版本 |
| 嵌入 | 默认用 `#embed_file` 把 sql 编进程序（部署一个文件），也可以运行时读目录 |
| 命令 | `basalt-migrate up / status / validate / baseline`（已有数据库从某个版本起算） |

**和 ORM 配合的一个小补充**：不做 code-first，但可以做**只读的对照检查**（可选、放测试里）：`query.verify(Db, entities)` 读 `information_schema` / `PRAGMA table_info`，核对实体的表、列、可空、类型有没有对不上，对不上报哪个实体哪个字段。这样实体和迁移不一致能在测试里发现，又不用 ORM 去改表。

## 8. 工作区和多包（2026-12-20）

一个仓库、一个工作区（`basalt.workspace.jsonc`）、几个包；`basalt test` / `check` 在仓库根对全部成员各起一个子进程并行跑（docs/build.md 第 2 节“工作区”）。

```
basalt-query/
  basalt.workspace.jsonc        "members": ["query", "migrate", "sqlite", "postgres", "mysql", "tests", "cli"]
  query/      包 query            核心，只依赖 sql；分五个文件夹（index.bsl 转出，公开的名字和文件夹无关）：
    model/    实体的声明：属性（attrs）、列（col）、构建链（entity）、关系（relations、schema）、编译期算的表信息（meta）
    funcs/    查询里能调的函数：窗口（win）、日期（dates）、空值（nulls）、文字（text）、小计（grouping），照属性翻
    sql/      和方言无关的语法树（plan）、编译器给的节点树翻成它（translate）、渲染（render）、方言的接口和 ansi（dialect）
    ddl/      建表（ddl）、和真库对照出改动（sync）、只核对（verify）
    run/      照契约写的泛型执行（adapter、source）、写入（write）、拦截器（intercept）、事务（tx）、解码（decode）、嵌套（nested）、树（tree）、加密列（crypt）、表格请求（table_request）
  migrate/    包 query.migrate    迁移：版本文件、历史表、校验和、锁；对数据库的操作经一个编译期的 Backend 接口；只依赖 std
  sqlite/     包 query.sqlite     SQLite 的方言实例（sqlite_dialect）+ 经驱动 sqlite 跑 Plan（query.Adapter 的实例）+ 迁移的 Backend；依赖 query、query.migrate、sql、驱动 sqlite
  postgres/   包 query.postgres   同上，PostgreSQL（依赖驱动 postgres）
  mysql/      包 query.mysql      同上，MySQL / MariaDB（依赖驱动 mysql）
  docs/  README.md  LICENSE
```

**依赖只能往下**（工作区检查，成员之间用 `"path"`）：

```
query.sqlite / query.postgres / query.mysql  ──→  query  ──→  sql（basalt-sql-drive）──→  std
        │                                          ↑
        ├──→ query.migrate ────────────────────────┘（migrate 不依赖 query：只依赖 std，不用 ORM 的项目能单独用）
        └──→ 驱动：sqlite / postgres / mysql（basalt-sql-drive 仓库里的包，都依赖 sql）
```

- **为什么按数据库拆适配包，不是按功能拆**：用户只依赖自己用的数据库（`query` + `query.postgres`），不会编进别的驱动；方言和执行放一起（方言只有它的驱动用得上，一起改一起发）；核心包不认识任何一个具体数据库，所以加一个数据库不用动核心。
- **核心里留一个 `ansi` 方言**（双引号、`?`）：核心自己的渲染测试用，也是写新方言时的参照。
- **加一个数据库**：新建目录和包 `query.<db>`（`dialect.bsl` 方言实例、`exec.bsl` 执行、迁移的 Backend），加进 `members`；核心不动。

**版本**：所有包同一个版本号（lockstep：一个 tag 打出全部，不做版本矩阵），写在每个包的 `package.jsonc` 的 `"version"`；`"basalt": "0.1"` 写要的最低工具链版本。改版本号用一个脚本（`tools/bump.py`，一次改全部成员），不手改。

**发布和使用**：整个仓库打一个源码包（GitHub 的 tag 源码包 `…/archive/v0.1.0.tar.gz`，或者 `basalt pack` 打的），使用的人依赖里写同一个链接 + 哈希、用 `"dir"` 选包（docs/build.md：monorepo 里的一个包）：

```jsonc
"query":          { "url": "https://github.com/kenconnet666/basalt-query/archive/v0.1.0.tar.gz", "hash": "…", "dir": "query" },
"query.postgres": { "url": "…同一个链接…", "hash": "…同一个哈希…", "dir": "postgres" },
```

整仓库解开在全机器一份的仓库里，所以成员之间的 `"path": "../query"` 在使用的人那里照样成立（不用发布时改写成链接）。

**驱动的依赖**（驱动在 basalt-sql-drive 仓库）：适配包的 `package.jsonc` 里写驱动的 release 链接 + 哈希（驱动打了 release 以后）；**开发时**在工作区文件里用 `"overrides"` 换成并排放着的本机仓库：

```jsonc
// basalt.workspace.jsonc
{ "members": […],
  "overrides": { "sql": { "path": "../basalt-sql-drive/sql" }, "sqlite": { "path": "../basalt-sql-drive/sqlite" }, "postgres": { "path": "../basalt-sql-drive/postgres" }, "mysql": { "path": "../basalt-sql-drive/mysql" } } }
```

（现在驱动还没有 release，包里暂时直接写 `"path": "../../basalt-sql-drive/sqlite"`；打了第一个 release 以后换成链接 + 哈希、开发用 `overrides`。）

**测试**：
- 不连数据库的（核心的渲染、属性、关系、迁移的文件解析和校验和、SQLite 的 `:memory:`）在哪都能跑，CI 的每个平台都跑；
- 连真数据库的（PostgreSQL、MySQL 的适配包）：连不上就跳过并打一行 `skip:`（现在三个驱动的测试都是这样）；地址用环境变量给（`BASALT_TEST_PG=127.0.0.1:55432`、`BASALT_TEST_MYSQL=127.0.0.1:53306`，没设就用这两个默认值），打 `db` 标签；
- CI：`unit` 任务（三个平台，不连库）；`db` 任务（Linux，GitHub 的 services 起 PostgreSQL 的最新版和上一个大版本、MySQL 的 LTS 和最新创新版，跑带 `db` 标签的）；
- 差分测试（内存查询对真数据库，第 4 节）放一个不发布的成员 `tests/`（依赖全部适配包），也打 `db` 标签。

**文档**：设计和计划在 `docs/`；每个包的 `index.bsl` 开头的 `//* *//` 说明这个包放什么、怎么用（`basalt doc` 出 API 文档）。

## 7. 已定和待定

已定（用户 2026-12-20）：
1. 实体声明就第 5 节这样（结构体 + 属性、三档写法、关系写在实体里）；
2. 迁移放在 basalt-query 里（子包 `migrate/`），不拆仓库；
3. 属性里放函数：试过了，可以（第 5.5 节）；
4. 第一个里程碑两条并行：SQLite 端到端（Plan + SQLite 方言 + `where / select / order_by / take`，对真 SQLite 跑通，再加 PG、MySQL 方言）；语言侧的 `#QueryExpr` / `translate`（在 basalt 仓库）。

## 9. 用法速查（2026-12-21）

会话（2026-12-21，用户定的：对照 easy-query-ts 的 `db` 和 Java 的 client）：拿着分配器、连接、拦截器、数据密钥、事务，读写都经它。
查询是链（用户 2026-12-21 定：去掉 `from … select`，改成 easy-query-ts 式的链；编译器把子句链拼成查询、编译期翻成 SQL 计划，
lambda 的参数是真的实体类型、用原生的运算符；同一条查询里 lambda 的参数名一样）。

    var db = sqlite.session(a, &conn);                       // 选项：sqlite.session(a, &conn, .{ .interceptors = …, .keys = … })

读（子句：where、order_by / order_by_desc、then_by / then_by_desc、join / left_join / right_join / cross_join、group_by、select；
出口同 easy-query 的 toList / firstOrNull / singleOrNull / count / any / toPageResult / toMap / toSQL）：

    const rows = try db.from(User).where(|u| => u.age >= min_age).order_by(|u| => u.name).select(|u| => .{ u.id, u.name }).to_list();
    // 拼文字（GROUP_CONCAT / string_agg）：组里 g.join_text(|p| => p.title, "|")、关系上 u.posts.join_text(|p| => p.title, "、")
    // 空值过滤（对照 easy-query 的 where(条件, …)）：只看参数的条件在运行时按这次的值折掉——name 是 null 时这一截没了，SQL 里也不写
    const found = try db.from(User).where(|u| => (name == null or u.name == name) and (!only_vip or u.vip)).to_list();
    //   first / first_or_error / single / count / any / sum / min / max / avg / count_distinct / page(i, n) / to_map(.id) / to_set / stream / explain / to_sql
    //   运行时的修饰接在后面：take(n) / skip(n) / distinct_rows() / with_deleted() / no_interceptor("tenant") / for_update()
    const pairs = try db.from(User).join(db.from(Post), |u, p| => u.id == p.user_id).where(|u, p| => p.published).select(|u, p| => .{ u.name, p.title }).to_list();
    //   连接的条件不限一个相等：left_join(db.from(Post), |u, p| => u.id == p.user_id and p.published)（整个进 ON；要用连进来的表自己的导航就先再连一次）
    const by = try db.from(User).group_by(|u| => u.dept).select(|g| => .{ .dept = g.key, .n = g.count(), .oldest = g.max(|x| => x.age) }).to_list();
    //   组里的聚合：g.count()、g.count(|x| => 条件)（COUNT(CASE WHEN … THEN 1 END)）、g.count_distinct(|x| => 值)、sum / min / max / avg / join_text；
    //   键、组里的聚合都能走关系：group_by(|l| => l.order.customer.name)、g.max(|l| => l.order.fee)（键是 ?T：外键那头可能没有行；2026-12-27）
    //   group_by(…).count() 是有几组（分组的查询当派生表再数）；查询里的 if (c) a else b 是 CASE；
    //   if (t.owner) |p| p.name else "没人"、if (t.points) |n| n * 2 else 0：不空时 p、n 就是那个关系 / 那一列（也是 CASE）
    //   关系能和 null 比：t.owner == null（没指派人的）、t.owner.boss != null——看连过来的那一行的主键（2026-12-30）
    //   关系上的聚合默认是相关子查询；写 u.posts.group_join().count() / sum(…) 时同一行同一个关系上的聚合共用一个
    //   LEFT JOIN (SELECT 外键, 聚合… FROM 目标 GROUP BY 外键)（对照 easy-query 的 groupJoin；聚合多、父行多时快），只认顶层的一对多
    //   先排好、取一段再聚合（对照 easy-query 的 elements(a, b)）：u.posts.order_by(|p| => p.id).skip(1).take(2).any(…) / count() / join_text(…)，
    //   那一段在派生表里取（MySQL 要 8.0.14 起）；只写 order_by 的 join_text 把次序写进聚合（string_agg(x, ',' ORDER BY …)）；个数是字面量
    //   查询的结果接着查：select(|b| => .{ .bank = b, .n = b.cards.count() }) 以后还能 where / join / 走 x.bank 的关系 / 再整个选出来（派生表）
    //   take / skip / 去重按写的先后（自己定的，2026-12-22 改）：take(10).where(…) 是先取十行再筛；with_deleted、where_key 这些写在哪都一样
    //   存下来接着写：const own = db.from(Post).where(…); own.where(…).select(…).update() 和一口气写下来的一样（条件、排序并进去，不套派生表）；
    //     里面取过一段、连过别的表、选过列的当派生表，不能改、删（not_a_table）
    //   先写好条件的查询能当子查询的源：const top = db.from(Post).order_by_desc(…).take(3); users.where(|u| => top.any(|p| => p.user_id == u.id))
    //     变成派生表；软删除、租户这些条件按里面那条查询自己的来，外面不再加一遍。一条查询里直接读几个不同的源不设上限（2026-12-24；原来最多 4 个）
    //   去重再拼：join_text_distinct(|p| => p.tag, ",")（按自己排；SQLite 只能用逗号）
    //   算式照内存里的规矩：括号照写的来；整数除整数去掉小数（MySQL 用 DIV）；分组的键能接着算（g.key / 2，MySQL 写成 MIN(键) / 2）
    //   随机排、随机抽：order_by(|p| => nums.random()).take(3)；留几位小数 x.round_to(2)（一半的远离 0，三家和内存里一样）
    //   树（with_descendants / with_ancestors）走的每一步都按软删除、租户这些条件：删掉的那一层不过去，它下面的也不出来
    //   日期用 < <= > >= 直接比，两边一样（DateTime 比的是时刻，不看偏移）；x.sign() 是 SIGN(x)
    //   时刻的列 PostgreSQL、MySQL（DATETIME(6)）存到微秒，SQLite 存成文字、到秒；取秒、秒差（seconds_until）只看整秒，三家和内存里一样
    //   空值排最后（NULLS LAST）：.order_by(|p| => p.score == null).then_by_desc(|p| => p.score)，三个库一样
    const tree = try db.from(User).select(|u| => .{ .name = u.name, .titles = u.posts.where(|p| => p.published).select(|p| => p.title) }).to_list();   // 嵌套投影
    const cards = try db.from(Post).select(post_card).to_list();   // 视图（query.view，第 5.3.0 节）：可复用的投影
    const u = try db.find(User, 1);                           // 按主键；find_or_error 没有报 no_rows

内存里的一串行当表用（2026-12-31；linq2db 的 `AsQueryable`、jOOQ 的 `values`）：补齐没有数据的月份、拿一批外部的编号来对。写成 `WITH 名字 AS (VALUES …)`，值都走参数：

    @query.Row
    const Month = struct { year: i32, month: i32 };
    const calendar = db.values("calendar", every.items);
    const months = try calendar.left_join(sales, |d, m| => d.year == m.year and d.month == m.month)
        .select(|d, m| => .{ .year = d.year, .month = d.month, .total = if (m) |x| x.total else 0 })
        .select(|m| => .{ .month = m.month, .total = m.total,
            .last_year = win.lag(m.total, win.over().order_by(.{ m.year, m.month }), 12) }).to_list();   // 往前数第 12 行：去年同月
    // 左连一条查询（不是表）时 m == null、if (m) |x| … 看它头一个不可空的列；列全是可空的翻译不了（编译时说）
    // 窗口：win.over().partition_by(x).order_by(x).then_by_desc(y)，几个键一起写 order_by(.{ x, y })

文字和方言函数：标准库的字符串方法照写（`p.title.replace(a, "x", "y")`、`repeat`、`index_of`、`compare`、`pad_start`、`pad_end`，各方言的写法在 `query/funcs/text.bsl` 的
`StrMethods`）；标准库没有的在 `import query.text;`（`text.left / right / contains_nocase / starts_with_nocase / ends_with_nocase / matches / matches_nocase`，内存里也能调）。
库里才有的函数自己声明一个，挂上 `@query.SqlFn`，条件、排序、select、set 里都能调：

    @query.SqlFn(.{ .postgres = "md5($1)", .mysql = "MD5($1)" })      // .sql 是各方言都一样的写法；$1 起是参数
    fn md5(s: []const u8) []const u8 {
        _ = s;
        #panic("only in a query");                                   // 查询里不看体；内存里也有意义的就写真的实现
    }
    const hit = try db.from(User).where(|u| => md5(u.name) == h).first();

方言专属的一批：`import query.postgres.pg;`（jsonb 的包含 / 键 / JSONPath、全文检索）、`import query.mysql.my;`（JSON 谓词、全文检索）。
带 `@SqlFn` 的调用一律交给库里算，参数里没有列也一样。模板要写成字符串字面量（编译期就翻）；参数的个数和类型照声明查；没给这个方言的写法时执行报 `error.unsupported`。

写的几个出口（execute、update、set、delete、insert_into……）返回动了几行，不要可以不接。

写实体（同 easy-query-ts 的 db.insert / update / delete 和 Java 的 insertable / updatable / deletable：入口 + 选项 + execute）：

    try db.insert(User).values(&.{ ada, bob }).execute();                 // 几行一次写（超过方言的参数上限自动拆成几条），返回行数
    const id = try db.insert(User).value(ada).return_id();                   // 新主键（SQLite last_insert_rowid、MySQL LAST_INSERT_ID、PG RETURNING）
    const ids = try db.insert(User).values(&.{ ada, bob }).return_ids();     // 几行的新主键，照给的次序（MySQL 的自增步长要是 1）
    const row = try db.insert(User).value(ada).return_entity();              // 读回整行（库里的默认值、@Default）
    try db.insert(User).values(&.{ada}).on_conflict(.{}).execute();     // upsert：主键已经有就改成这一行的值
    try db.insert(Book).value(row).on_conflict(.{ .conflict = &.{.isbn} })     // 按 isbn 判断；照原来的值算：b 是已有的，incoming 是这次给的
        .select(|b| => .{ .copies = b.copies + query.incoming(b.copies) }).execute();
    try db.insert(Reading).values(rows).on_conflict(.{})                        // 前面写 where：不满足的不动（只写 where 是整行改成这次给的）
        .where(|r| => r.at < query.incoming(r.at)).execute();
    try db.update(User).entity(ada).execute();                           // 按主键；.only(&.{ .name })、.ignore_version()、.entities(&rows)（批量）
    try (try db.update(User).changes(before, after)).execute();          // 只写变了的列；一列没变就不发语句
    //   …….matching(&.{ .name }, before).expect_rows(1)：这几列在库里还是 before 里的值才改（对照 Java 的 whereColumns），
    //   没有 @Version 的表也能防止盖掉别人的改动；加密的列不行（编译错误），一次一行
    try db.delete(User).entity(ada).execute();                           // @SoftDelete 的是标记删除；.hard() 真删
    //   每个构建器：.no_interceptor("tenant") / .use_interceptor(…) / .expect_rows(n)（行数不对报 unexpected_rows）

查到的行直接在库里插进另一张表（INSERT … SELECT）：`db.from(Post).where(…).select(|p| => .{ .id = p.id, .title = p.title }).insert_into(OldPost)`——
字段名、类型对着目标实体编译期检查；拦截器补的列（租户）照样写进去，查询也选了那一列时以拦截器为准；加密的列不行。

按条件写（表达式更新、表达式删除：同 EF Core 的 ExecuteUpdate / ExecuteDelete）：

    try db.from(User).where(|u| => u.vip).select(|u| => .{ .score = u.score + 10 }).update();   // select 的字段是要改的列，值是 SET 的表达式
    try db.from(User).where(|u| => u.age < 18).set(.{ .status = "minor" });                    // 改成给的值，字段名对着实体编译期检查
    try db.from(User).where(|u| => u.age < 18).delete();                                       // @SoftDelete 的是标记删除；.hard_delete() 真删
    const gone = try db.from(User).where(|u| => u.age < 18).delete_returning();                     // 把动到的行读回来：[]User，一条语句（RETURNING）；set_returning、update_returning 同样。MySQL 没有，是编译错误
    try db.from(User).all().delete();                                                           // 没写 where 要加 all()，不然报 no_where_condition

运行时换表名、schema（对照 easy-query 的 asTable / asSchema / asTableLink，`query/sql/tables.bsl`；自己定的：主要写在会话上——导航、子查询、写入、建表一次全换，
Java 的每条语句、每个导航各写一遍）：

    const db24 = db.with_table(Post, .{ .name = "t_post_2024" });            // 之后 Post 都是这张表；.schema、.link 同样
    const archive = db.in_schema("archive");                                  // 每张表都在另一个 schema（MySQL 的库、SQLite ATTACH 的库）
    _ = try db.from(Post).join(db.from(Post).as_table("t_post_2023"), |n, o| => n.id == o.id).select(|n, o| => .{ n.title, o.title }).to_list();   // 只换一处引用
    _ = try db.from(Post).table_hint("USE INDEX (idx_time)").where(|p| => p.id > 1).count();                                                        // 跟在别名后面的一段 SQL

实体上写 `query.table("audit.t_log")` 就是固定的 schema。给换过名的表建表时索引名跟着换（名字里的原表名换成新的）。plan_sync、verify 只看当前的 schema。
只有一个导航要换名、别处不换的，声明成另一个实体。

不靠关系的子查询（对照 easy-query 的 `expression().exists(…)`）：条件、select 里直接用另一个源，和外层的行怎么对上写在 lambda 里——
`posts.any(|p| => p.author == u.name)`、`posts.all(…)`、`posts.count(…)`、`posts.sum(|p| => p.score)`、`posts.where(…).order_by_desc(…).select(|p| => p.score).first()`
（`const posts = db.from(Post);`，换过表名、关掉拦截器的也行；个数不设上限；分组的查询里还不行）。
分组里的 `g.sum / min / max / avg(…)`：组里至少有一行，值本身不可空的，结果也不可空（和是 2026-12-29、其余 2026-12-30，内存里的 `Group` 一起改了，不用再写 `?? 0`、`.!`）；`rollup` / `cube` 的例外，空表上那行总计是 NULL，照旧可空。整张表、子查询的 `sum` 照旧可空。
翻不成 SQL 的写法，报错里会说库里哪个函数是干这个的（`o.made.format(…)` → `dates.format(…)`）。
日期的 `-`、`+` 照内存里的意思翻（2026-12-30：以前当普通的减号写进 SQL，SQLite 上是两段文字相减，悄悄得 0）：`a.day - b.day` 是差几天、`d + 7`、`t - Duration.from_hours(1)`；
两个时刻相减是一段时长、SQL 里没有这种值，是编译错误，写 `a.seconds_until(b)`。按日期分的组，键照样当日期用（`g.key - start`、`g.key.month`、`g.key.weekday()`）。
按周、按月分组写 `group_by(|o| => o.at.date().start_of(.month))`（也能写 `dates.trunc_date(d, .month)`；季度只有后者）。认不出是日期的加减是编译错误，不会当数减（`translate.check_tree` 的 6 号）。
只要日期、不要钟点：`o.at.date()`（按天分组、和日期的列比、接着 `.add_days(…)` 都行）。日期写成文字：`dates.format(a, u.created_at, "yyyy年MM月dd日")`，条件、分组键、排序、select 里都行，内存里算出来一样。
`IN` 的子查询里也能用外面那行（2026-12-22）：`a.code in same.where(|x| => x.city_code == a.city.code).select(|x| => x.code)`、`u.id in u.cards.select(|c| => c.uid)`——翻成 `EXISTS`
（`NOT IN` 是 `NOT EXISTS`，子查询里有 NULL 时也和内存里的一样）；没用到外面那行的照旧是独立的 `IN (SELECT …)`。嵌套投影的 `take(n)` 写在 `select` 前面、后面都行。

只有某个库有的写法（别的库执行时报 `error.unsupported`，不悄悄忽略；优化器提示除外：不认的库当注释）：
- PostgreSQL 的 `DISTINCT ON`：`.order_by_desc(|p| => p.id).select(…).distinct_on(&.{.user_id})` 是每个人最新的一条，键自动排在 ORDER BY 最前面；`.for_no_key_update()` / `.for_key_share()`。
- PostgreSQL 的数组列 `col.array([]const u8)`（字段是 `[]const []const u8`，元素可以是 `?i32`、日期、UUID、十进制……，只有一维）：条件用 `pg.has(r.tags, x)`、`pg.has_all(r.tags, xs)`、`pg.has_any(…)`、`pg.array_len(…)`；别的库建表报 `array_columns_unsupported`（存 JSON 用 `col.json`）。
- 排序规则 `text.collate(p.title, "C")`（名字各家不同，字符串字面量）；提示 `.optimizer_hint("MAX_EXECUTION_TIME(1000)")`。
- 索引的种类 `.{ .name = "ix", .columns = &.{"attrs"}, .using = "gin" }`；列的类型照写 `col.text().db_type("CITEXT")`。

值由库里的函数转换的列：`col.text().sql_convert(.{ .mysql = "CONVERT(UNHEX($1) USING utf8mb4)" }, .{ .mysql = "HEX($1)" })`——写入套后一个，读出、条件、排序套前一个；主键、版本、加密的列不行。
只在插入时套一段 SQL：`col.text().insert_sql(.{ .sql = "upper($1)" })`（$1 是给的值，可以不用），主键也行；和 `.auto()` 一起写时主键由这段算（`nextval('ids')`、自己的取号函数），不用给，PostgreSQL / SQLite 照旧回填，MySQL 拿不到它算出来的键（只认自增的）。
列表请求（`table`）里值对象写路径：`filter.address.city`、`sort=-address.city`。
值对象里的值对象：里层的字段写 `@Embed`（`const Place = struct { city: []const u8, @Embed geo: Geo, @Embed(.{ .prefix = "x" }) alt: ?Geo }`），
列的前缀一层层接上（`at_geo_lat`、`at_xlat`），套几层都行；查询里接着点（`v.at.geo.lat`），按条件改时写到哪层改哪层（`.set(.{ .at = .{ .geo = .{ .lng = 11.0 } } })`）。
哪一层可空，它底下的列都可空、都是 NULL 时读回 null；投影里经过可空的值对象取字段（`v.old.geo.lat`）得到的是可空的值。里层不能是多态的（带标签的联合）。

一列存几种形状（多态，对照 easy-query-ts 的 `entity.union`）：字段的类型写成带标签的联合，照值对象用 `col.embed`——

    const Method = union(enum) { card: struct { card_no: []const u8, holder: ?[]const u8 }, wechat: struct { open_id: []const u8 }, cash };
    .method = col.embed(Method),        // 列：method（变体的名字）、method_card_card_no、method_card_holder、method_wechat_open_id；写了 .prefix("m_") 是 m_card_no（不能重名）

读出来就是这个联合，直接 `switch`；换成别的变体时原来的列清空。条件写 `p.method == .card`、`p.method.card.card_no == no`，列表请求写 `filter.method=card`。
库里的标签不是任何一个变体时读报 `error.unknown_variant`。载荷是结构体或者没有；载荷里不能再套值对象。

分组键里能用运行时的参数和文字常量，再在 select / HAVING / ORDER BY 里用同一个键（自己定的，不照 easy-query-ts 写序号：序号只管键原样选出来的）：
PostgreSQL 同一个参数用同一个编号；MySQL 的占位符没有编号，分组键里的参数写成字面量（转义过），HAVING 里的表达式键写成 `MIN(键)`。

多行插入除了按参数个数拆，也按一条语句的字节数拆：会话的 `max_packet`（MySQL 默认按 4 MB；服务器的 `max_allowed_packet` 更小时要给）。

接上别的查询：`.union_all(q2)` / `.union_distinct(q2)`（接了以后写的 take / skip / page / count 管整条）、`.cte("名字")`（起了名字的查询当数据源、join 进来；选的是整个实体时照样能走它的关系）。

其他：`db.save(P, parent, .rel, children, .{})` / `db.save_children(P, key, .rel, children, .{})`（只给父行的主键、不动父行；关联列不是主键时从库里那行取）
多层的（父 → 子 → 孙）：一次 `save` 存一层，存好的子行带着主键回来，在同一个事务里对每个子行接着 `save` / `save_children`：

    var tx = try db.begin(.{});
    defer tx.rollback();                                   // 哪一步出错整个回滚
    const saved = try tx.session.save(User, user, .posts, posts, .{});
    for p, i in saved.children, [0..) { _ = try tx.session.save_children(Post, p.id, .comments, comments_of[i], .{}); }
    try tx.commit();
（一对多、一对一都行；列表里没有的按 `.removed` 留着 / 删掉 / 断开，同一个键给了两行报 `duplicate_save_key`，别的父行的子行默认报 `owned_by_another`、写 `.adopt = true` 才改归过来）、
`db.save_links(User, key, .roles, &.{ 角色的主键… }, .{ .removed = .delete })`（多对多：没连着的往中间表插、不在列表里的断开，给 `{ added, removed }`；中间表还有别的必填列时编译报错，那样的当一对多存）/ `db.remove(E, key, &.{.rel})`（聚合，多对多的只删中间表的行；字段名、关系名都是枚举：`query.Field(E)`、`query.RelName(App, E)`，写错是编译错误）、`db.sql_query(text, args, Row)` / `db.sql_exec(text, args)`（原生 SQL）、
`.where(…).with_descendants(.id, .parent_id, .{ .levels = n })` / `with_ancestors`（前面的条件挑出来的行连着整棵子树，条件只管从哪些行出发）、
要把第几层当一列（对照 Java 的 `setDeepColumnName`）就自己写递归的查询：`const down = try 起点.select(|d| => .{ .deep = 0 as i64, .id = d.id }).recursive("down");` 再 `try down.step(db.a, down.join(depts, |x, d| => d.pid == x.id).select(|x, d| => .{ .deep = x.deep + 1, .id = d.id }));`（两步：递归部分的源就是返回的那个 CTE；2026-12-24 以前是一个返回查询的 lambda，查询值改成借用以后不行了——lambda 返回时它连接的源就不在了）
（会话上的查询的 `.recursive`，2026-12-23；PostgreSQL 的参数没有类型，单独选出来的数直接写进语句）、
`db.from(E).of_sql(text, args)`（一段原生 SQL 当表：接着 where、连接、分页、当子查询；软删除这些照样加在外面；不能写）、
`db.create_table(E)` / `db.drop_table(E)`、`db.begin(.{})`（事务：`tx.session` 是带着事务的会话）。

类型钩子（用户自己的类型当列用）：类型里写 `pub const DbType = i64;`（库里存什么）、`pub fn to_db(self) DbType`、`pub fn from_db(x: DbType) Self`（或 `!Self`）。
读、写、条件里的参数都走它；可选的 `?Self` 的 NULL 是 null，不进钩子。
枚举只写 `pub const DbType = i32;` 就够了：存、读、比较都按成员的数值，库里是不认识的数报 `bad_value`。以前写 `col.stored(枚举, .int)` 只有建表是整数、
读写还是成员名，改成了编译错误（2026-12-22）。

语句缓存：带参数的查询按 SQL 文本缓存预备语句（SQLite 每连接 32 条、PostgreSQL 和 MySQL 的 `Options.statement_cache` 默认 64 条，0 是关掉；淘汰最久没用的，
出错的语句会被忘掉重新准备）。

行为属性（实体字段上，三个库都测过）：
- 按条件改时值也能从多对一的关系上来：`db.from(Card).where(|c| => c.user.name == "小红").select(|c| => .{ .kind = c.bank.name ?? "无" }).update()`——值换成取值的子查询（`UPDATE … FROM` / `JOIN` 三家写法不一样，自己定的）。MySQL 不许子查询读正在改的那张表，关系指回自己的表时它会报错。
- `@SoftDelete deleted_at: ?DateTime`（`?Date`）也行：记下删除的时间（UTC），空的是没删，条件写 `IS NULL`；不能是空的时间列是编译错误。谁删的用拦截器的 `delete_as` 补。
- `@SoftDelete deleted: bool`：`delete` 不真删、改成 `UPDATE … SET deleted = true`（有 `@Version` 的同时把版本加一）；读（根表、join 的 `ON`、导航的 `LEFT JOIN`、`any` / `count` 的子查询、嵌套投影的子查询）都只看没删的；要真删用 `db.delete(E).entity(row).hard()`（按条件的是 `db.query(q).hard_delete()`）。
- 版本列 `col.bigint().version()`：改时写 `rev = 旧值 + 1`、`WHERE … AND rev = 旧值`；返回的影响行数是 0 就是别人先改过了（乐观锁冲突）；`delete` 同理。自己定下一个版本（UUID、随机串）写 `.version_by(next)`：插入时没给值、每次改都写 `next()`。
- 分表（一个库里按规则分成几张一样的表，自己定的写法，对照 easy-query-ts 的 `byMod` / `byMonth`；实现在 `sql/shard.bsl`）：
  `query.table("t_log").sharding(query.by_mod("user_id", 4))` 是 `t_log_0 … t_log_3`；`.sharding(query.by_month("at", .{ .year = 2025, .month = 1, .day = 1 }))` 是
  `t_log_202501` 到这个月（还有 `by_year`、`by_day`；`.until(f)` 定最后一张）。查询写法不变：按分片键的 `=`、`in`、范围条件裁剪，剩几张就在库里 `UNION ALL`；
  插入按行分，按条件改、删一张张跑、行数合计（要么都成要么都不成就开事务）。建表、同步对每张都做——按时间的要定期 `sync_tables` 建新的，插到没有的表报 `no_shard_table`。
  分片键不能按条件改（编译错误）；`for_update` 要在事务里（不然报 `lock_needs_transaction`：语句一完锁就放了，等于没锁），要落在一张表上，锁一行用 `tx.lock`；`insert_into` 不能插进分了表的实体。分库（几个库之间路由）还没做。
- 能搜索的加密列（自己定的做法，对照 Java 版的 supportQueryLike）：`col.text().encrypted("pii").searchable()`，库里存 `密文|片段的指纹`——每个字起取够 4 个半角宽的一段
  （两个汉字、四个数字）的 HMAC（48 位），搜就是对指纹 `LIKE`，库里没有明文。搜的词不够一段报 `encrypted_search_too_short`；代价是看得出两行有没有一样的片段、列更长。
- 连几张表、连进来几条查询都不设上限（用户 2026-12-24 定；原来最多十张表、四条查询），`join` / `left_join` / `right_join` / `cross_join` 随便混；后面的 lambda 都收全部范围变量，连接以后分组也一样：`g.sum(|t, b, c| => t.stars + b.star)`。
  实现上只有一个入口 `run_join(树, 参数, .{ 连接的源… }, lambda)`：lambda 参数的类型由编译器给，不按张数各写一份（自己定的；十张是 `max_tables`，编译器那边是 `max_joins`）。
- 查询当别的查询的一部分（`db.from(…)` 出来的）：当源接着写、`left_join(一条查询, …)`、放进 `in`、`group_by`，它自己带着 UNION 或者源也是查询的也行——内层当场用会话的分配器计划好，
  不用先 `cte("名字")`（不在会话上的查询值还要）。连接以后能 `group_by(|a, b| => …)`，也能只选连进来的那张表的整行：`select(|t, b| => b)`。
- 相关子查询先筛再聚合：`u.posts.where(|p| => p.published).max(|p| => p.id)`、`db.from(Blog).where(|b| => b.id == t.id).sum(|b| => b.star)`，条件进子查询的 WHERE；`count`、`any`、`all` 前面也能接 `where`。
- 限时和取消：`const quick = db.with_timeout(2000);` 之后每条语句从发出去到读完最多 2 秒，到了数据库里真的停下、报 `error.timed_out`；
  `var stop = sql.Canceler{}; const watched = db.with_canceler(&stop);` 别的线程 `stop.cancel()` 以后报 `error.canceled`，之后的也不再发。连接照常能用，
  事务能回滚（begin / commit / rollback 不受限制）。做在驱动里（basalt-sql-drive 的 `sql/wire.bsl`）：等结果的线程自己看时间，不另起线程（自己定的）。
- 按名字的锁、通知（PostgreSQL，别的库报 `unsupported`）：`tx.advisory_lock("report:2026-10", true)`（第二个参数：等不等）、`tx.notify("channel", payload)`，都跟着事务走。
- 文字的长度：`x.len` 是字节数（和内存里一样，一个汉字 3），按字数用 `text.char_count(x)`；取子串 `x[0..2]` 按字，算出来的文字也能接着取：`(t.title ?? "")[0..2]`。
- 逗号分隔的列：`text.csv_has(r.book_ids, b.id)`，能写在 where 里，也能当 `many_on` 的条件（嵌套投影、`any`、`count` 都行；条件函数能调别的函数）。
- 回收站：`….select(…).with_deleted()`，这条查询的根表和显式 join 的表里已删的也读出来（导航、`any` / `count`、嵌套投影还是只看没删的；这条查询的 Plan 在运行时翻）。
- `.insert_only()`：`update` 不改这一列。`.default(f)`：insert 时没给值就写 `f()`。`insert(E).value(.{ … })` 里没写到这一列就是没给，写了 0、`false` 照写；整个实体变量插进去的分不出来，照值看（数是 0、文本是空串、可空的是 null、日期全 0 算没给；布尔、枚举哪个值都是值，照写的来，写实体时一定要写这一列）。
  布尔、枚举、小数的列也能写默认值（2026-12-29，以前不许）；`db_default` 的列没写到时交给库（以前非空的列会写成 0）。`.on_update(f)`：改的时候写 `f()`。`f` 的返回类型就是列的类型（`fn now() DateTime`）。
- 按条件改（`set`、`update`、`update_json`）同样写 `on_update` 的列、换下一个版本（整数的是 `rev = rev + 1`）；明确给了这一列的照给的，不想动版本写 `.ignore_version()`。（2026-12-22 改：以前按条件改不写这两样，和 easy-query-ts 的默认不一样——移植用例时漏看了原文写着 `.ignoreVersion()`。）

整棵 LINQ 树在**编译期**翻成 Plan（参数留占位，运行时只填参数和 take / skip / 聚合）；字段名、关系名写错是编译错误。

测试：每个适配包的 `diff_test.bsl` 是差分测试——同一份数据、同一条查询，一次对内存数组、一次对真数据库，结果必须一样（已知的语义差异记在 plan.md）。
