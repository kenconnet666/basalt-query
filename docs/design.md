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

## 5. 实体怎么声明（重新设计，2026-12-20；待用户确认）

**一句话：实体就是一个普通结构体；什么都不写就按约定，不一样的地方才加属性。** 属性是 basalt 的“库定义的属性”（syntax.md 第 4.2 节：一个结构体类型，编译期 `#attr` 读，没有运行时的代价；
`attrs.bsl` 里已经写了，`entity_test.bsl` 验证过编译期读得出表名、主键、列名、逻辑删除）。

### 5.1 三档写法

**第 0 档：什么都不写（约定）**

```zig
const User = struct {
    id: i64,                     // 名叫 id 的字段 = 主键
    name: []const u8,
    age: ?i32,                   // ?T = 可空列
    company_id: ?i64,
};
// 表名 users（结构体名转蛇形 + s）；列名 = 字段名；类型映射见 basalt 仓库 docs/db.md 第 3 节
```

**第 1 档：和约定不一样的地方加属性**（`import query.{Table, Pk, Auto, Column, Embed}`）

```zig
@Table(.{ .name = "t_user" })                              // 表名不同
const User = struct {
    @Pk @Auto id: i64,                                     // 主键 + 数据库生成（插入时不写，生成的值回填）；多个字段都标 @Pk 就是复合主键
    name: []const u8,
    @Column(.{ .name = "birth_year" }) born: ?i32,         // 列名不同
    @Column(.{ .store = .json }) prefs: Prefs,             // 存成 JSON（Prefs 是能 json 解析的任何类型）
    @Column(.{ .store = .int }) status: Status,            // 枚举：默认存成员名（文本），这样存整数
    @Embed(.{ .prefix = "addr_" }) address: Address,       // 值对象：嵌套结构体展开成 addr_city、addr_street……
    balance: Money,                                        // const Money = distinct i64：不同表的 id、不同的量不会混用
};
```

**第 2 档：行为（拦截器）也是字段上的属性**

```zig
const Doc = struct {
    @Pk @Auto id: DocId,
    @SoftDelete deleted: bool,          // 逻辑删除：delete 改写成 update，读 / 改 / 导航的 JOIN / 子查询都只看没删的
    @Version rev: u32,                  // 乐观锁：update / delete 带版本条件，没更新到行报错
    @InsertOnly created_by: []const u8, // 插入以后不能改
    @Default(.{ .by = now }) created_at: Instant,       // 插入时没给就算
    @OnUpdate(.{ .by = now }) updated_at: Instant,      // 更新时没给就算
    @Encrypted(.{ .codec = aes }) secret: []const u8,   // 写入前加密、读出后解密
};
```

要绕开：单条查询 `noInterceptor(.soft_delete)`、`delete(...).hard()`。

### 5.2 关系：写在实体里

```zig
const User = struct {
    @Pk @Auto id: i64,
    company_id: ?i64,

    pub const relations = .{
        .company = belongs_to(Company, .{ .from = "company_id" }),          // to 默认是对方的主键
        .posts = has_many(Post, .{ .to = "user_id" }),                      // from 默认是自己的主键
        .roles = many_to_many(Role, .{ .through = UserRole, .from = "user_id", .to = "role_id" }),
        .menus = path(Menu, .{ .roles, .menus }),                           // 直达：沿着已有的导航走
    };
};
```

- 导航结果可不可空看外键列：`company_id: ?i64` → `u.company` 是 `?Company`；查询里对它取字段按 null 传播（query.md 第 6.3 节）。
- 关系上可以带固定条件（`.where = big_posts`：逻辑删除之外的“只看大帖子”），进 `ON`，`LEFT JOIN` 因此不会丢主表的行。
- 复合外键：`.from = .{ "tenant_id", "id" }`、`.to = .{ "tenant_id", "member_id" }`，个数必须一样（编译期检查）。
- **关系写在实体里**（easy-query-ts 另写，是 TS 的循环推导限制；basalt 的类型惰性解析，两个结构体在 `relations` 里互相引用没有问题）。
- 导航字段**不在结构体里存值**，不做懒加载：要关联的数据就在查询里 `select` 成 DTO（`.{ .name = u.name, .company = u.company.name }`）。

### 5.3 可复用的条件

```zig
fn of_tenant(row: $R, id: i64) bool {            // 编译期约束：R 必须有 tenant_id 字段，没有是编译错误
    comptime { if (!#has_field(R, "tenant_id")) #compile_error("of_tenant needs a tenant_id field"); }
    return row.tenant_id == id;
}
from o in orders where of_tenant(o, 7) select o                 // 到处能用
@Scope(.{ .by = of_tenant })  const Order = struct { … }        // 实体上挂：这个实体的每条查询、写入都自动带上
```

### 5.4 对照 easy-query-ts（`C:\Users\lionheart\IdeaProjects\easy-query-ts`）

| easy-query-ts | 这里 |
|---|---|
| `entity('t_user', { id: col.bigint().primaryKey().generated() })` | 结构体 + `@Table`、`@Pk @Auto` |
| `.nullable()` | `?T`（语言自带） |
| `.named()` / `col.enum` / `col.json(schema)` / `embed` / `.$type<Brand>()` | `@Column(.{ .name })` / 枚举 + `@Column(.{ .store })` / `@Column(.{ .store = .json })` / `@Embed` / `distinct` 类型 |
| `$default` `$onUpdate` `softDelete` `version` `insertOnly` `encrypted` | 同名的 `@Default` `@OnUpdate` `@SoftDelete` `@Version` `@InsertOnly` `@Encrypted` |
| `defineSchema` 里的 `r.one / many / manyToMany / path` | 实体里的 `relations`：`belongs_to / has_many / many_to_many / path` |
| `defineScope` / 拦截器 | 带约束的函数 / `@Scope` |
| `planSync`、`eqts pull`（code-first、反向生成） | **不做**（迁移手写 SQL，第 6 节）；只留只读的 `verify` |

### 5.5 待验证的实现细节

- `@Default(.{ .by = now })` 里要放一个函数：属性的值要编译期算得出，函数值能不能当编译期常量放进去要试（不行就改成属性只记名字、由实体上的一个 `pub const hooks = .{…}` 给函数）；
- `@Scope` 里同理；
- 属性读出来、拼 SQL 全在编译期（`#fields` / `#attr`），列清单、占位符个数、`Row` 的解码都是常量，运行时只剩绑定和执行。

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
