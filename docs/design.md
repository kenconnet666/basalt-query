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

## 5. 实体怎么声明（建议，待用户确认）

实体就是普通结构体，元数据用属性（`#fields` / `#attrs` 在编译期读，和 `Row` 解码、json 用同一套反射）；**关系不存进结构体**，单独声明。

```zig
import query.{pk, auto, column, table, belongs_to, has_many};

@table("users")                                  // 不写：结构体名的蛇形复数（User → users）
pub const User = struct {
    @pk @auto id: i64,                           // 主键；auto 是数据库生成（自增 / identity）
    name: []const u8,
    @column(.name = "birth_year") born: ?i32,    // 列名不同；?T 就是可空
    company_id: ?i64,
    created_at: Instant,                         // 类型映射见 basalt 仓库 docs/db.md 第 3 节

    pub const relations = .{
        .company = belongs_to(Company, .fk = "company_id"),     // u.company.name → LEFT JOIN（外键可空）
        .posts = has_many(Post, .fk = "user_id"),               // 查询里 from p in u.posts …
    };
};
```

- **列**：字段 ↔ 列，字段名就是列名（蛇形），不同的用 `@column`；类型不支持的字段在**用到它的查询处**编译错误（不是声明处：实体里可以放暂时不查的字段）。
- **关系**：`belongs_to` / `has_one` / `has_many` / `many_to_many(中间表)`；在查询里用导航 `u.company.name`、`from p in u.posts`，编译成 `JOIN`（basalt 仓库 `docs/query.md` 第 4 节）。关系的固定条件（逻辑删除、租户）写在关系上，进 `ON`。
- **导航的字段不在结构体里存值**：要拿关联的数据，在查询里 `select` 成 DTO（`.{ .name = u.name, .company = u.company.name }`），不做懒加载（懒加载要“对象记得连接”，和 basalt 的显式风格冲突）。
- **DTO** 是另一个普通结构体，`select .{…}` 的结果按位置解码进去，类型由 `select` 的表达式推出（query.md 第 6.1 节）。
- **不用代码生成**：反射在编译期读，不需要 `basalt-query gen`。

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
