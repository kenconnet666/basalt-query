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

## 5. 待定（要用户定的）

1. 实体怎么声明：结构体加属性（`@entity`、`@column(.name = "…")`）还是单独的 schema 块（basalt 仓库 `docs/query.md` 第 4 节讨论过导航和关系种类）；
2. 迁移（建表、改表）要不要放这个仓库（建议第一版不做，只做查询和写入）。
