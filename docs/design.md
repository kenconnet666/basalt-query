# basalt-query 设计

## 1. 分层

| 层 | 放什么 | 依赖 |
|---|---|---|
| core | 实体声明（`@entity`、列属性）、查询表达式树（语言的 `#QueryExpr`，查询在编译期交给 `translate`）、**和方言无关的 SQL 语法树 `Plan`**（Select / From / Join / Where / Group / Order / Limit，表达式节点：列、常量、参数、运算、函数调用） | std.db |
| dialect | 每个数据库一个小模块：`sqlite` / `postgres` / `mysql`。把 `Plan` 渲染成 SQL 文本 + 参数列表，管：标识符引号、占位符（`?` / `$1` / `?1`）、布尔和类型名、分页写法、`RETURNING`、upsert、函数映射表、**能力表** | core |
| 执行 | 经驱动跑渲染出来的 SQL，结果按位置解码（`std.db.decode`） | 驱动（可选） |

驱动仓库只管传输和编码（连接、认证、协议、值的编解码）；**方言不放进驱动**：同一个驱动可以接不同方言（MySQL 驱动连 MariaDB 或 TiDB），方言只和 SQL 的写法有关。

## 2. 公共部分和方言怎么分

- **公共**：`Plan` 的结构、表达式的类型检查、名字的解析（实体 → 表、字段 → 列）、导航（`u.company.name` → `LEFT JOIN`）、`null` 传播规则（`o.x` 对 `?T` 取字段：整个是 null，同 EasyQuery-TS，basalt 的 query.md 第 6.3 节）、参数的收集。
- **方言**是一份**编译期的常量表 + 几个钩子**，不是运行时的虚函数：

  ```zig
  pub const Dialect = struct {
      name: []const u8,
      placeholder: enum { question, dollar_n, question_n },   // ? / $1 / ?1
      quote_open: u8, quote_close: u8,                         // " " 或 ` `
      caps: Caps,                                              // 能力表：full_join、right_join、returning、window、cte、lateral、bool_type、json……
      pub fn limit(self, p: *Printer, limit: ?u64, offset: ?u64) void;   // LIMIT/OFFSET 的写法（SQL Server 以后是 OFFSET/FETCH）
      pub fn func(self, name: Func, p: *Printer, args: []const Expr) bool; // 中性函数 → SQL 文本；false 是这个方言没有（编译错误）
  };
  ```
- **函数用一张中性的白名单**（`lower`、`upper`、`length`、`substr`、`coalesce`、`now`、`concat`、`like`……），每个方言写自己的映射；用到了方言没有的 → **编译错误**，带上方言名和函数名。
- **能力不够的写法是编译错误**：`full join` 在 MySQL 上、`RETURNING` 在 MySQL 上、窗口函数在旧 SQLite 上……编译期按 `caps` 查（目标方言是类型参数 `Dialect`，查询在编译期就知道）。
- **方言专属的写法**走逃生口 `raw("…", .{参数})`（参数照样绑定，不拼进文本），并且只有方言开了对应的 `caps.raw` 才能用。

## 3. 和驱动的接口

现在三个驱动形状一样的部分：`query_args(sql, args) → Result`、`Result.decode(Row, i)`（走 `std.db`）；SQLite 是 `prepare` / `bind_all` / `next(Row)`。等 ORM 第一版把真实需要的口子摸清以后，把“驱动协议”（`exec` / `query` / 事务 / 占位符风格）收进 `std.db` 的一个编译期接口，驱动各自实现；ORM 只对这个接口写。在那之前 ORM 对三个驱动各写一个薄的适配（`exec` 和 `query`），放在 `exec/` 里。

## 4. 依赖

库本身只依赖 `std.db`；驱动是使用的人自己加的依赖。本仓库的测试用 `package.jsonc` 里的三个驱动（开发时 `path` 指向并排的本机仓库，发布时换成 `url` + `hash`，`basalt pack` 打的包）。真数据库的测试（SQLite 的 `:memory:`、WSL / CI 里的 PostgreSQL 和 MySQL 容器）和内存查询做差分：同一批查询在内存里和在库里结果必须一样。

## 5. 实体怎么声明（照 easy-query-ts 的做法改写；建议，待用户确认）

easy-query-ts 的做法（`C:\Users\lionheart\IdeaProjects\easy-query-ts`，docs/decisions/0002-ts-design.md、docs/features/）：
`entity('t_user', { id: col.bigint().primaryKey().generated(), age: col.int().nullable(), … })` 声明列（表名在前、列是链式的修饰器），
关系**另写**在 `defineSchema({ User, Post }, { User: r => ({ company: r.one('Company', { from, to }), posts: r.many(…) }) })`
（原因是 TS 的“在自身初始化中被引用”循环推导错误，Drizzle 也这样分开）；拦截器（逻辑删除、乐观锁、加密、租户）是**列修饰器**；
可复用的条件是 `defineScope`；值对象是 `embed({…}, { prefix })`；品牌类型是 `.$type<Brand>()`；导航结果的可空看外键列可不可空。

basalt 里每一样对应的写法：

| easy-query-ts | basalt-query |
|---|---|
| `entity('t_user', {…})` | `@table("t_user") pub const User = struct {…}`（结构体就是实体；不写表名：蛇形复数） |
| `col.bigint().primaryKey().generated()` | `@pk @auto id: i64`（`@pk` 可以标多个字段 = 复合主键） |
| `.nullable()` | 类型写 `?T`（语言本身有，不要属性） |
| `col.string().named('USER_NAME')` | `@column(.name = "USER_NAME") name: []const u8`（默认字段名就是列名，basalt 的字段本来就是蛇形） |
| `col.enum([...])`、原生枚举 | basalt 的 `enum`：默认存成员名（文本），`@column(.as = .int)` 存整数，`@column(.native = "task_state")` 用库的原生枚举 |
| `.$type<Brand>()` 品牌类型 | `distinct` 类型：`const UserId = distinct i64;`，不同表的 id 不会混用 |
| `col.json<T>(schema)`（读写都校验） | 字段类型是任何能 `json` 解析的类型，`@column(.json)`；读出的 JSON 不合 T 是解码错误 |
| `embed({…}, { prefix })` 值对象 | 字段类型是嵌套的结构体，`@embed(.prefix = "geo_")`（展开成多列，列名带前缀；全可空的值对象可整个为 null） |
| `.$default(fn)` / `.$onUpdate(fn)` | `@default(fn)` / `@on_update(fn)`：函数在插入 / 更新时没给值就调（编译期登记，不是运行时闭包） |
| `.softDelete()` / `.version()` / `.insertOnly()` / `.encrypted(…)` | `@soft_delete(.active = false, .deleted = true)` / `@version` / `@insert_only` / `@encrypted(codec)`（`@convert(read, write)` 对应 `sqlConvert`：读写时在 SQL 里转换） |
| `defineSchema` 里的 `r.one / r.many / r.manyToMany` | 结构体里的 `pub const relations = .{ .company = belongs_to(Company, .from = "company_id", .to = "id"), … }`；`has_many`、`many_to_many(through, .through_from, .through_to)`、复合外键 `.from = .{ "tenant_id", "id" }`、直达 `path(Menu, .{ .roles, .menus })` |
| 关系不写在实体里（TS 循环推导） | **写在实体里**：basalt 的类型是惰性解析的，两个结构体互相在 `relations` 里引用没有循环问题；一个实体一个文件，列和关系在一起 |
| 导航结果的可空 = 外键列可空 | 一样：`company_id: ?i64` → `u.company` 是 `?Company`；查询里对它取字段按 query.md 第 6.3 节传播 null |
| `defineScope`（可复用条件，只声明依赖哪些列） | 普通函数 + 编译期约束：`fn of_tenant(row: $R, id: i64) bool` 里 `#has_field(R, "tenant_id")`，缺列是编译错误；全局自动带的条件（租户）用实体上的 `@scope(of_tenant)` |
| `Row<typeof User>` | 结构体自己；DTO 是 `select .{…}` 推出来的匿名结构体或自己写的结构体 |
| 列类型（decimal.js、`@internationalized/date`、uuid、bytes、数组） | `d64…d512`、`Date` / `DateTime` / `Instant`、`Uuid`、`[]const u8` 配 `@column(.bytes)`、PG 的 `[]T`（别的库编译错误）；`db_type` / `db_encode` / `db_decode` 三个钩子加自己的（db.md 第 3 节） |

几条取舍：
1. **关系放进实体**（和 easy-query-ts 不同）：它们分开是 TS 推导的限制，不是设计上要分；放一起读起来是一个整体。
2. **修饰器全用字段属性**，在编译期反射里读出来（`#attrs`）：不需要运行时的元数据对象，也不需要代码生成。
3. **拦截器（逻辑删除、租户、乐观锁）是列 / 实体属性**，查询、写入、导航的 `JOIN`、一对多的子查询都自动带上（同 easy-query-ts 的做法：逻辑删除时 `delete` 改写成 `update`、乐观锁在 `update` 里加版本条件、没更新到行报错）；单条查询用 `noInterceptor(.soft_delete)` 绕开。
4. **不做 easy-query-ts 的 `planSync` / `eqts pull`**（从实体算出 DDL 或从库反向生成实体）——用户定迁移手写 SQL；只留只读的对照检查 `verify`。

## 6. 迁移（建议：手写 SQL，Flyway 式，和 ORM 无关，不做 code-first）

**可行，而且合适**——理由：DDL 是各数据库方言差异最大的地方（类型、索引、约束、触发器、分区），code-first 要把这些都抽象一遍，抽象不全就得逃生口；手写 SQL 对数据库的能力一点不打折，迁移文件本身就是审计记录。ORM 只管查询和写入，两边没有耦合。

做成**独立的包 `basalt-migrate`**（单独仓库，只依赖驱动，不依赖 `basalt-query`；ORM 的项目和不用 ORM 的项目都能用），做法照 Flyway：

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

## 7. 待定（要用户定的）

1. 实体声明的写法（第 5 节）是否照这样：结构体 + 属性，关系单独写在 `relations`；
2. 迁移是否按第 6 节做成独立仓库 `basalt-migrate`（我建议是，要建的话我来建）。
