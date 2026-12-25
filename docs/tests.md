# easy-query-ts 单元测试的移植清单

由 `tools/tests_inventory.py` 生成，不要手改：判定的规则在脚本的 RULES，逐条的覆盖记在 `tests/parity.jsonc`，再重新生成。
来源：easy-query-ts 的 84 个测试文件、430 个用例（`packages/test/src/suite.ts` 里的共用套件按 describe 的组算，它在每个方言的真库上跑一遍）。

做法（用户 2026-12-20 定）：**逐个移植**；不适合的记下“为什么不适合”才不移植；再补我们自己的用例（我们特有的：编译期检查、属性、关系写在实体里、`?T` 传播……）凑完整。

| 状态 | 数量 |
|---|---|
| 待移植 | 0 |
| 重写 | 28 |
| 暂缓 | 87 |
| 不适合 | 27 |
| 已移植 | 288 |

## 按区域

| 区域 | 默认状态 | 用例数 | 说明 |
|---|---|---|---|
| JSON 列 | 重写 | 5 | Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留 |
| 共用套件 | 已移植 | 123 | 同一批用例在各方言的真库上跑（suite.ts） |
| 共用套件 | 重写 | 1 | basalt 的 x.max(y) / x.min(y) 两边都不可空：可空的列写 (u.age ?? 20).max(20)，不会碰到 NULL |
| 分库分表 | 暂缓 | 5 | 分库分表还没规划；做的时候移植 |
| 列加密 | 暂缓 | 5 | 列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto |
| 反向生成 | 不适合 | 2 | eqts pull：从库反向生成实体（我们不做 code-first / 反向生成） |
| 取消 | 重写 | 6 | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |
| 建表 | 不适合 | 2 | code-first 建表（我们不做） |
| 快照 | 重写 | 2 | 实体快照 / 差异；写法按 basalt 重写 |
| 性能 | 重写 | 2 | 性能测试：改成 bench 块，不放进单元测试 |
| 拦截器 | 暂缓 | 2 | 列加密的匹配策略（可分段加密）跟列加密那组一起做 |
| 拦截器 | 已移植 | 8 | 拦截器的 delete_as(set) 在逻辑删除时补列（deleted_by） |
| 方言：ClickHouse | 暂缓 | 1 | 以后做 ClickHouse 方言时移植 |
| 方言：DB2 | 暂缓 | 4 | 以后做 DB2 方言时移植 |
| 方言：Doris | 暂缓 | 1 | 以后做 Doris 时移植 |
| 方言：DuckDB | 暂缓 | 1 | 以后做 DuckDB 方言时移植 |
| 方言：HANA | 暂缓 | 9 | 以后做 HANA 方言时移植 |
| 方言：MariaDB | 暂缓 | 2 | MariaDB 走 query.mysql 的变体，做到时移植 |
| 方言：MySQL | 已移植 | 1 | 不写序号：PG 同一个参数用同一个编号，MySQL 把分组键里的参数写成字面量——键在 HAVING、ORDER BY、别的式子里也行 |
| 方言：MySQL（SQL 文本） | 暂缓 | 4 | 只支持 MySQL 8.0.19 起；老版本的变体以后和 MariaDB 一起做 |
| 方言：MySQL（SQL 文本） | 不适合 | 1 | 自己定的：MySQL 的 UUID 存 CHAR(36)、枚举存成员名（三个库一样、看得懂），无符号按值域挑整数类型；要别的写 db_type(…) |
| 方言：MySQL（SQL 文本） | 已移植 | 14 | LIKE 总写 ESCAPE |
| 方言：MySQL（真库） | 暂缓 | 1 | 和 MySQL 老版本、MariaDB 的变体一起做；现在用会话的 max_packet |
| 方言：MySQL（真库） | 不适合 | 1 | 没有连接串时的占位；我们连不上就跳过 |
| 方言：MySQL（真库） | 已移植 | 2 | 同上（KILL QUERY） |
| 方言：Oracle | 暂缓 | 6 | 以后做 Oracle 方言时移植 |
| 方言：PG 兼容库 | 暂缓 | 4 | 人大金仓、openGauss 这类走 PG 方言的变体，以后再说 |
| 方言：PostgreSQL | 不适合 | 1 | 没有收一组键的写法，不会有空的 |
| 方言：PostgreSQL | 已移植 | 3 | pg.has_key(x, "a") or pg.has_key(x, "c") |
| 方言：PostgreSQL（SQL 文本） | 不适合 | 1 | UUID 用原生类型（建表的用例）；枚举存成员名，不建库里的枚举类型：加成员要 ALTER TYPE |
| 方言：PostgreSQL（SQL 文本） | 已移植 | 9 |  |
| 方言：PostgreSQL（真库） | 不适合 | 1 | 没有连接串时的占位；我们连不上就跳过 |
| 方言：PostgreSQL（真库） | 已移植 | 3 | tx.advisory_lock(name, wait)、tx.notify；只在事务里有，事务外写不出来；收用驱动的 listen / wait_notification |
| 方言：SQL Server | 暂缓 | 9 | 以后做 SQL Server 方言时移植 |
| 方言：SQLite（SQL 文本） | 不适合 | 3 | code-first 建表（我们不做，迁移手写 SQL） |
| 方言：SQLite（SQL 文本） | 已移植 | 16 | Plan 层；“跳过 falsy 的条件”是语言侧（where 接 ?bool）的事 |
| 方言：SQLite（真库） | 已移植 | 1 | 只是在 SQLite 上跑一遍共用套件：我们的用例都是 for d in dbs，三个库各跑一遍 |
| 方言：TDengine | 暂缓 | 5 | 时序库，以后再说 |
| 方言：达梦 | 暂缓 | 4 | 以后做达梦方言时移植 |
| 校验 | 不适合 | 1 | Standard Schema 是 JS 各校验库之间的约定；我们的规则直接接 std.core.schema |
| 校验 | 已移植 | 3 | query.check：表单里写成 ?T 的没给就报 required（自增、版本、默认值、可空的不报）；多余字段是编译错误 |
| 核心 | 不适合 | 6 | 计算属性是普通函数（post_count(u)），名字和实体的字段不在一个地方，没有重名的问题 |
| 核心 | 已移植 | 96 | 会话的 Schema 只管关系：没列进去的实体照样建表、from、写，只是没有导航 |
| 租户 | 已移植 | 6 | query.Tenant：根表、join、子查询、导航的表都加租户条件 |
| 类型检查 | 重写 | 5 | TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法） |
| 类型：Uuid | 不适合 | 1 | 反向生成实体（eqts pull）不做 |
| 类型：Uuid | 已移植 | 3 | 列的类型是 std.core.bytes.Uuid（16 个字节，文本统一小写）：大写 / 不带横线的文本、16 个字节都认，别的报 bad_value；写入时值本来就是 Uuid，没有格式不对的 |
| 缓存 | 暂缓 | 17 | 缓存层还没规划；做的时候移植 |
| 缓存：Redis | 暂缓 | 4 | 缓存层（Redis / 内存）还没规划；做的时候移植 |
| 观测 | 重写 | 4 | 执行事件、慢查询回调；写法按 basalt 的钩子重写 |
| 读写分离 | 暂缓 | 3 | 读写分离还没规划；做的时候移植 |
| 迁移 | 重写 | 3 | 迁移我们走手写 SQL、Flyway 式（design.md 第 6 节），不是 planSync；用例按新设计重写 |
| 驱动：Cloudflare D1 | 不适合 | 2 | D1 是 Cloudflare 的 HTTP 接口，不适合 |
| 驱动：PGlite | 不适合 | 4 | PGlite 是浏览器 / Node 里的 WASM 版 PostgreSQL，我们没有这个驱动；PG 的行为用真 PostgreSQL 测 |
| 驱动：libSQL | 不适合 | 1 | libSQL / Turso 的远程协议，不适合（本地文件 / 内存的 SQLite 用 basalt-sqlite 测） |

## 逐个文件


### `packages/clickhouse/test/live.test.ts`（方言：ClickHouse）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| clickhouse (live) / skipped: set EQTS_CLICKHOUSE_URL to run | 暂缓 |  | 以后做 ClickHouse 方言时移植 |

### `packages/dameng/test/live.test.ts`（方言：达梦）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| dameng (live) / skipped: set EQTS_DAMENG_URL to run | 暂缓 |  | 以后做达梦方言时移植 |

### `packages/dameng/test/sql.test.ts`（方言：达梦）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| dameng: SQL text / 与 Oracle 相同：:n 参数、表别名不写 AS、OFFSET … FETCH；条件当值写成 CASE WHEN | 暂缓 |  | 以后做达梦方言时移植 |
| dameng: SQL text / 多行插入是一条多行 VALUES；给自增列写值时在块里打开 IDENTITY_INSERT | 暂缓 |  | 以后做达梦方言时移植 |
| dameng: SQL text / 建表：BIGINT IDENTITY(1, 1)、VARCHAR、BIT、TIME(3)、JSON 存 CLOB | 暂缓 |  | 以后做达梦方言时移植 |

### `packages/db2/test/live.test.ts`（方言：DB2）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| db2 (live) / skipped: set EQTS_DB2_URL to run | 暂缓 |  | 以后做 DB2 方言时移植 |

### `packages/db2/test/sql.test.ts`（方言：DB2）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| db2: SQL text / OFFSET … FETCH 分页；upsert 写成 MERGE … USING (VALUES …) | 暂缓 |  | 以后做 DB2 方言时移植 |
| db2: SQL text / 递归 CTE 的递归成员不写带 ON 的 join（改成 CROSS JOIN，条件挪进 WHERE） | 暂缓 |  | 以后做 DB2 方言时移植 |
| db2: SQL text / 建表：IDENTITY、VARCHAR(n CODEUNITS32)、BOOLEAN、CLOB、BLOB | 暂缓 |  | 以后做 DB2 方言时移植 |

### `packages/duckdb/test/live.test.ts`（方言：DuckDB）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 暂缓 |  | 以后做 DuckDB 方言时移植 |

### `packages/hana/test/live.test.ts`（方言：HANA）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| hana (live) / skipped: set EQTS_HANA_URL to run | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana ${url.port}: Hana.* functions / contains, fuzzy and score | 暂缓 |  | 以后做 HANA 方言时移植 |

### `packages/hana/test/sql.test.ts`（方言：HANA）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| hana: SQL text / writes multi-row inserts as SELECT … FROM DUMMY UNION ALL | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana: SQL text / writes upserts as MERGE | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana: SQL text / needs a LIMIT before OFFSET | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana: code-first DDL / renders CREATE COLUMN TABLE with HANA types (no IF NOT EXISTS) | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana: code-first DDL / renders the function library in HANA syntax | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana: create statements with comments, indexes and foreign keys / renders every statement in order | 暂缓 |  | 以后做 HANA 方言时移植 |
| hana: create statements with comments, indexes and foreign keys / renames and adds columns in HANA syntax | 暂缓 |  | 以后做 HANA 方言时移植 |

### `packages/mssql/test/live.test.ts`（方言：SQL Server）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlserver (live) / skipped: set EQTS_MSSQL_URL to run | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver ${url.port}: rendering for older versions / 2008：ROW_NUMBER 分页、TOP 之外的偏移、GREATEST 的旧写法 | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver ${url.port}: rendering for older versions / 没有旧写法的特性报出要哪个版本 | 暂缓 |  | 以后做 SQL Server 方言时移植 |

### `packages/mssql/test/sql.test.ts`（方言：SQL Server）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlserver: SQL text / [] 引号、@p 参数、OFFSET … FETCH（没排序时补 ORDER BY (SELECT NULL)） | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver: SQL text / 2008：带偏移的分页用 ROW_NUMBER() 包一层 | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver: SQL text / 条件当值写成 CASE WHEN，布尔列当条件写成 = 1 | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver: SQL text / UPDATE / DELETE 写成 t0 … FROM；upsert 写成 MERGE；给自增列写值时打开 IDENTITY_INSERT | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver: SQL text / 版本门槛：没有旧写法的报出要哪个版本；专属函数只有这个方言认 | 暂缓 |  | 以后做 SQL Server 方言时移植 |
| sqlserver: SQL text / 建表：IDENTITY、NVARCHAR、DATETIME2、BIT；注释写成扩展属性 | 暂缓 |  | 以后做 SQL Server 方言时移植 |

### `packages/mysql/test/doris.test.ts`（方言：Doris）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| doris (live) / skipped: set EQTS_DORIS_URL to run | 暂缓 |  | 以后做 Doris 时移植 |

### `packages/mysql/test/group-ordinal.test.ts`（方言：MySQL）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| mysql: 带参数的分组键 / GROUP BY、ORDER BY 写成序号，SELECT 只绑一份参数 | 已移植 | tests/sql_test.bsl 分组键带参数 | 不写序号：PG 同一个参数用同一个编号，MySQL 把分组键里的参数写成字面量——键在 HAVING、ORDER BY、别的式子里也行 |

### `packages/mysql/test/live.test.ts`（方言：MySQL（真库））

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| mysql (live) / skipped: set EQTS_MYSQL_URLS to run | 不适合 |  | 没有连接串时的占位；我们连不上就跳过 |
| mysql ${new URL(url).port}: detect / reads the server version and max_allowed_packet | 暂缓 |  | 和 MySQL 老版本、MariaDB 的变体一起做；现在用会话的 max_packet |
| mysql ${new URL(url).port}: server-side cancellation / kills the statement on the server when the timeout fires or the signal aborts, also inside a transaction | 已移植 | tests/limits_test.bsl 语句限时、取消 | 同上（KILL QUERY） |
| mysql ${new URL(url).port}: MySQL.* functions / json predicates and full-text match | 已移植 | mysql/exec_test.bsl MySQL 专属函数 | query.mysql.my |

### `packages/mysql/test/mariadb.test.ts`（方言：MariaDB）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| mariadb (live) / skipped: set EQTS_MARIADB_URL to run | 暂缓 |  | MariaDB 走 query.mysql 的变体，做到时移植 |
| mariadb: detect / picks the MariaDB dialect from the server version | 暂缓 |  | MariaDB 走 query.mysql 的变体，做到时移植 |

### `packages/mysql/test/sql.test.ts`（方言：MySQL（SQL 文本））

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| mysql: SQL text / quotes with backticks and relies on the default LIKE escape | 已移植 | tests/sql_test.bsl MySQL 的文本 | LIKE 总写 ESCAPE |
| mysql: SQL text / adds a LIMIT when only an offset is given | 已移植 | tests/sql_test.bsl MySQL 的文本 |  |
| mysql: SQL text / locks rows for update | 已移植 | tests/sql_test.bsl MySQL 的文本 |  |
| mysql: SQL text / renders deletes with a table alias (MySQL 8.0.16+) | 已移植 | mysql/exec_test.bsl、tests/ 里的按条件删 | 真库上跑 |
| mysql: SQL text / renders MySQL.* functions | 已移植 | mysql/exec_test.bsl MySQL 专属函数 | 真库上核对结果 |
| mysql: SQL text / rejects MySQL.* functions on other dialects when rendering | 已移植 | sqlite 的 文字函数 | 同一条路：没有这个方言的写法报 unsupported |
| mysql: JSON edits and jsonSome / renders JSON_SET with a JSON parameter and counts JSON_TABLE rows instead of EXISTS | 已移植 | tests/exec_test.bsl JSON 列、按 JSON 数组的元素过滤 | 真库上跑；写 EXISTS |
| mysql: query forms / renders REGEXP_LIKE, COLLATE, FOR SHARE and optimizer hints; rejects DISTINCT ON and FOR NO KEY UPDATE | 已移植 | tests/sql_test.bsl MySQL 的文本 | 提示里有 */ 是编译错误 |
| mysql: generated columns and index kinds / renders generated columns and multi-valued (expression) indexes; rejects GIN and partial indexes | 已移植 | tests/sql_test.bsl 建表的文本；tests/exec_test.bsl 生成列 |  |
| mysql: batched writes / splits a bulk insert by the server max_allowed_packet | 已移植 | tests/sql_test.bsl 多行插入按一条语句的字节数拆 | 会话的 max_packet；默认 4 MB |
| mysql: batched writes / writes orderBy().limit(n) on a delete as ORDER BY … LIMIT | 已移植 | mysql / sqlite / postgres 的 exec_test.bsl 按条件删带 order_by / take | 写法不同、效果一样：各家都用 主键 IN (SELECT k FROM (… ORDER BY … LIMIT n) x)（MySQL 不许 IN 子查询里有 LIMIT、不许直接读正在改的表，套一层派生表） |
| mysql: code-first DDL / renders CREATE TABLE with MySQL types and AUTO_INCREMENT | 已移植 | mysql 的 exec_test.bsl 按实体建表；query/ddl/ddl.bsl |  |
| mysql: code-first DDL / stores uuids as BINARY(16) and binds them as 16 bytes; unsigned columns get UNSIGNED; native enums are ENUM(…) | 不适合 |  | 自己定的：MySQL 的 UUID 存 CHAR(36)、枚举存成员名（三个库一样、看得懂），无符号按值域挑整数类型；要别的写 db_type(…) |
| mysql: code-first DDL / asks for an explicit dbType when the kind has no database type | 已移植 | tests/sql_test.bsl 建表的文本 | db_type("…") 照写；没有对应类型的字段是编译错误 |
| mysql: create statements with comments, indexes and foreign keys / renders every statement in order | 已移植 | mysql 的 exec_test.bsl 建表的默认值和注释、外键 | 注释写在列上和表后（COMMENT '…' / COMMENT = '…'）、DEFAULT (…)、create_tables 的 FOREIGN KEY；索引另一条 CREATE INDEX |
| mysql: rendering by server version / upsert：8.0.19 起用行别名，8.0.18（PolarDB）用 VALUES() | 暂缓 |  | 只支持 MySQL 8.0.19 起；老版本的变体以后和 MariaDB 一起做 |
| mysql: rendering by server version / 用到更高版本的特性时报出最低版本 | 暂缓 |  | 同上：现在由服务器报 |
| mariadb: SQL text / 没有 MEMBER OF：hasMember 渲染时报不支持，JSON_CONTAINS 照常 | 暂缓 |  | MariaDB 的变体 |
| mariadb: SQL text / deletes without a table alias, binds uuids as text, and uses REGEXP and LOCK IN SHARE MODE | 暂缓 |  | MariaDB 的变体 |

### `packages/oracle/test/live.test.ts`（方言：Oracle）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| oracle (live) / skipped: set EQTS_ORACLE_URL to run | 暂缓 |  | 以后做 Oracle 方言时移植 |

### `packages/oracle/test/sql.test.ts`（方言：Oracle）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| oracle: SQL text / :n 参数、表别名不写 AS、OFFSET … FETCH；日期时间参数写成 TO_TIMESTAMP | 暂缓 |  | 以后做 Oracle 方言时移植 |
| oracle: SQL text / 11.2：ROWNUM 包两层分页；条件当值写成 CASE WHEN（23ai 之前没有 SQL 的 BOOLEAN） | 暂缓 |  | 以后做 Oracle 方言时移植 |
| oracle: SQL text / 多行插入写成匿名块；upsert 写成 MERGE；经过导航的更新写成多列子查询加 EXISTS | 暂缓 |  | 以后做 Oracle 方言时移植 |
| oracle: SQL text / 版本门槛：IDENTITY 要 12.1；LISTAGG(DISTINCT) 要 19 | 暂缓 |  | 以后做 Oracle 方言时移植 |
| oracle: SQL text / 建表：NUMBER、VARCHAR2(n CHAR)、TIMESTAMP(3)、BOOLEAN（23ai）、DEFAULT 在 NOT NULL 前 | 暂缓 |  | 以后做 Oracle 方言时移植 |

### `packages/pg/test/compatible-live.test.ts`（方言：PG 兼容库）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| ${name} (live) / skipped: set ${variable} to run | 暂缓 |  | 人大金仓、openGauss 这类走 PG 方言的变体，以后再说 |

### `packages/pg/test/compatible.test.ts`（方言：PG 兼容库）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| PG 协议的兼容库: SQL text / openGauss：upsert 写成 ON DUPLICATE KEY UPDATE；自增列是 BIGSERIAL | 暂缓 |  | 人大金仓、openGauss 这类走 PG 方言的变体，以后再说 |
| PG 协议的兼容库: SQL text / openGauss：没有 websearch_to_tsquery，全文检索报不支持；数组长度不用 cardinality | 暂缓 |  | 人大金仓、openGauss 这类走 PG 方言的变体，以后再说 |
| PG 协议的兼容库: SQL text / 金仓（PG 模式）：与 PG 相同 | 暂缓 |  | 人大金仓、openGauss 这类走 PG 方言的变体，以后再说 |

### `packages/pg/test/functions.test.ts`（方言：PostgreSQL）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| Pg.jsonb 的键 / hasAnyKey：至少有一个 | 已移植 | postgres/exec_test.bsl PostgreSQL 专属函数 | pg.has_key(x, "a") or pg.has_key(x, "c") |
| Pg.jsonb 的键 / hasAllKeys：全都有 | 已移植 | postgres/exec_test.bsl PostgreSQL 专属函数 | pg.has_key(x, "a") and pg.has_key(x, "b") |
| Pg.jsonb 的键 / 不给键时报错，不生成 ARRAY[] | 不适合 |  | 没有收一组键的写法，不会有空的 |
| 自写的方言函数 / 登记过的方言能用，别的方言渲染时报不支持 | 已移植 | postgres / sqlite 的 文字函数 | 自己的函数挂 @SqlFn，不用登记；没有写法的方言报 unsupported |

### `packages/pg/test/live.test.ts`（方言：PostgreSQL（真库））

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| postgres (live) / skipped: set EQTS_PG_URLS to run | 不适合 |  | 没有连接串时的占位；我们连不上就跳过 |
| postgres ${new URL(url).port}: advisory locks and notifications / serializes by lock name until the transaction ends; notify reaches listeners after commit | 已移植 | postgres/exec_test.bsl 事务里按名字的锁 | tx.advisory_lock(name, wait)、tx.notify；只在事务里有，事务外写不出来；收用驱动的 listen / wait_notification |
| postgres ${new URL(url).port}: server-side cancellation / stops the statement on the server when the timeout fires or the signal aborts, also inside a transaction | 已移植 | tests/limits_test.bsl 语句限时、取消 | db.with_timeout(ms) 报 timed_out，db.with_canceler(&stop) 报 canceled；驱动等服务器回了“已取消”才返回 |
| postgres ${new URL(url).port}: Pg.* functions / jsonb, arrays and full-text search | 已移植 | postgres/exec_test.bsl PostgreSQL 专属函数、数组列 |  |

### `packages/pg/test/neon.check.ts`（类型检查）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 重写 |  | TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法） |

### `packages/pg/test/pglite-types.test.ts`（驱动：PGlite）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| pglite: 参数的类型 / batch：小数、日期、时间列的 CASE 分支按列的类型转换 | 不适合 |  | PGlite 是浏览器 / Node 里的 WASM 版 PostgreSQL，我们没有这个驱动；PG 的行为用真 PostgreSQL 测 |
| pglite: 参数的类型 / GROUP BY 带参数的表达式：键选出来了就按序号分组 | 不适合 |  | PGlite 是浏览器 / Node 里的 WASM 版 PostgreSQL，我们没有这个驱动；PG 的行为用真 PostgreSQL 测 |
| pglite: 参数的类型 / 键里没有参数时照常写表达式 | 不适合 |  | PGlite 是浏览器 / Node 里的 WASM 版 PostgreSQL，我们没有这个驱动；PG 的行为用真 PostgreSQL 测 |

### `packages/pg/test/pglite.test.ts`（驱动：PGlite）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 不适合 |  | PGlite 是浏览器 / Node 里的 WASM 版 PostgreSQL，我们没有这个驱动；PG 的行为用真 PostgreSQL 测 |

### `packages/pg/test/sql.test.ts`（方言：PostgreSQL（SQL 文本））

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| postgres: SQL text / numbers placeholders and keeps booleans | 已移植 | tests/sql_test.bsl PostgreSQL 的文本 |  |
| postgres: JSON edits and jsonSome / renders jsonb_set with a JSONB parameter and jsonb_to_recordset for array elements | 已移植 | tests/exec_test.bsl JSON 列、按 JSON 数组的元素过滤 | 真库上跑；用 jsonb_array_elements |
| postgres: query forms / renders DISTINCT ON with its keys leading the ORDER BY, ILIKE, ~*, COLLATE and the lock strengths | 已移植 | tests/sql_test.bsl PostgreSQL 的文本、真库上 | ILIKE 用 text.starts_with_nocase |
| postgres: generated columns and index kinds / renders GENERATED ALWAYS AS … STORED, USING gin, partial and expression indexes | 已移植 | tests/sql_test.bsl 建表的文本 |  |
| postgres: batched writes / rewrites orderBy().limit(n) on a delete into a primary-key IN subquery | 已移植 | postgres 的 exec_test.bsl 按条件删带 order_by / take | 主键 IN 派生表 |
| postgres: code-first DDL / renders array columns as element type plus [] and array conditions with ANY, @> and && | 已移植 | postgres/exec_test.bsl 数组列 | pg.has / has_all / has_any / array_len |
| postgres: code-first DDL / stores uuids in the UUID type, ignores unsigned and creates native enum types first | 不适合 |  | UUID 用原生类型（建表的用例）；枚举存成员名，不建库里的枚举类型：加成员要 ALTER TYPE |
| postgres: code-first DDL / renders CREATE TABLE with PG types and an identity column | 已移植 | postgres 的 exec_test.bsl 按实体建表；query/ddl/ddl.bsl |  |
| postgres: create statements with comments, indexes and foreign keys / renders every statement in order | 已移植 | postgres 的 exec_test.bsl 建表的默认值和注释、外键 | CREATE TABLE 以后另外的 COMMENT ON TABLE / COLUMN；外键在表定义里 |
| postgres: create statements with comments, indexes and foreign keys / renames and adds columns in standard syntax | 已移植 | tests/exec_test.bsl code-first 同步 | renamed_from、ADD COLUMN；改表名写手写迁移 |

### `packages/tdengine/test/live.test.ts`（方言：TDengine）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| tdengine (live) / skipped: set EQTS_TDENGINE_URL to run | 暂缓 |  | 时序库，以后再说 |
| tdengine ${url.port} / 建表：时间戳主键在第一列、列没有 NOT NULL；值写成字面量 | 暂缓 |  | 时序库，以后再说 |
| tdengine ${url.port} / 条件、排序、分页、计数、聚合、分组 | 暂缓 |  | 时序库，以后再说 |
| tdengine ${url.port} / 同一时间戳再插入就是覆盖给出的列；删除按条件；没有 UPDATE | 暂缓 |  | 时序库，以后再说 |
| tdengine ${url.port} / 读库结构后没有要改的 | 暂缓 |  | 时序库，以后再说 |

### `packages/test/src/suite.ts`（共用套件）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| ${name}: queries / reads rows with decoded values | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 端到端 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / escapes LIKE wildcards in the searched text | 已移植 | query/sql/render_test.bsl LIKE 转义；链里 contains / starts_with（字面的、变量的） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / filters through navigations and implicit subqueries | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 导航、has_many 的 any / count | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / selects nullable navigations, aggregates and nested objects | 已移植 | sqlite/schema_test.bsl 可空的导航、嵌套的对象 | select 里套匿名结构体；关系上的 count(|p| => 条件)、max |
| ${name}: queries / assembles object trees with toList, nested two levels | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 嵌套投影（两层：帖子下面的评论） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / includes navigations on whole rows | 已移植 | sqlite/schema_test.bsl 整行带上导航 | 没有 include：select 里写 .user = u, .company = u.company（整行的多对一）, .posts = u.posts.order_by(…).select(|p| => p) |
| ${name}: queries / groups with conditional aggregates and having | 已移植 | sqlite/schema_test.bsl 分组的条件聚合 | g.count(|p| => 条件) 是 COUNT(CASE WHEN … THEN 1 END)；group_by(…).count() 数有几组（分组的查询当派生表） |
| ${name}: queries / pages with a total count | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 分页和空值（page） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / reuses builders without leaking state | 已移植 | sqlite/schema_test.bsl 复用查询 | 没绑会话的查询值（query.Source(E) 上的链）能存、接着写，db.query(…) 再跑；绑了会话的 db.from(…) 链能反复跑出口，接着写链还不行 |
| ${name}: queries / explains a query where the dialect can | 已移植 | 三个库的 exec_test.bsl explain | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / likes ignoring case and matches regular expressions | 已移植 | sqlite / postgres / mysql 的 文字函数 | text.starts_with_nocase / contains_nocase / matches / matches_nocase；SQLite 没有正则，执行时报 unsupported |
| ${name}: queries / combines and / or / not helpers | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 条件的组合（and / or / !） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: queries / uses dialect functions | 已移植 | sqlite / postgres / mysql 的 文字函数、日期函数、LINQ：?? / if / % | upper、len、.year、$"…"、?? 都翻成 SQL |
| ${name}: queries / rejects outer navigations inside toList filters | 已移植 | basalt 的 tests/cases/sema/query_sql_source.bsl | 编译错误：a nested projection runs as its own query and can't read the outer row |
| ${name}: queries / runs subqueries through deep navigation | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 导航套导航的子查询（any 里再 any） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / updates with expressions and conditions | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 按条件写（update / set） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / updates and deletes through many-navigation subqueries | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl update_only；按条件改、删的条件里有导航 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / updates a whole row by primary key | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 写入（update(E).entity(row)） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / updates and deletes in batches with orderBy().limit(n) | 已移植 | sqlite/schema_test.bsl 按条件写：排序 + take（主键 IN 派生表；take 也算有界，不用 all()） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / deletes everything only with all() | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 按条件删：没写 where 又没 all() 报 no_where_condition | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / commits and rolls back transactions | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 事务 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / serializes concurrent transactions that lock the same row | 已移植 | postgres / mysql/exec_test.bsl lock | SQLite 整库一把写锁，没有行锁 |
| ${name}: writes / lock() serializes read-modify-write on the same row and reports whether it exists | 已移植 | postgres / mysql/exec_test.bsl lock | 没有这一行返回 false |
| ${name}: writes / afterCommit runs after commit only; afterRollback after rollback only | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 事务 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: writes / expectRows throws its error and rolls back when the update hits another number of rows | 已移植 | sqlite/schema_test.bsl 按条件写：expect_rows 报 unexpected_rows，事务 defer 回滚 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: upsert and interceptors / merges only when the condition on the current and incoming rows holds | 已移植 | 三个库的 exec_test.bsl upsert 的选项：only_if_newer | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: upsert and interceptors / upserts by merging, defaulting the merged columns, and ignoring | 已移植 | 三个库的 exec_test.bsl upsert 的选项：merge 指定字段、ignore | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: upsert and interceptors / applies filters to the root, joins, subqueries, toList and writes | 已移植 | 三个库的 exec_test.bsl 拦截器：租户、自己写的条件和逻辑删除 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: upsert and interceptors / fills values before insert and update | 已移植 | 三个库的 exec_test.bsl 行为属性：@Default / @OnUpdate；拦截器的 before_insert / before_update | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: windows and per-parent limits / computes row numbers, running totals, lag and global counts | 已移植 | 三个库的 exec_test.bsl 窗口函数 | win.row_number / sum / lag / count(win.over()…)；rows(…) 帧 |
| ${name}: windows and per-parent limits / takes the first row and the top n per parent | 已移植 | sqlite/exec_test.bsl 嵌套投影的 take(1)、.first() | 每个父行前 n 条（ROW_NUMBER 分区）、关系上的标量子查询 first |
| ${name}: JSON edits / sets, removes, merges and appends inside a JSON column in one UPDATE | 已移植 | sqlite / postgres / mysql 的 JSON 列 | update_json(.列, 几个 JsonEdit) |
| ${name}: JSON edits / filters by the elements of a JSON array with jsonSome | 已移植 | sqlite / postgres / mysql 的 按 JSON 数组的元素过滤 | o.body.items.any(|i| => …) |
| ${name}: functions and CASE / runs string functions | 已移植 | sqlite / postgres / mysql 的 文字函数 | substring 是 s[i..j]；没找到是 null（SQL 的 NULL），不是 -1 |
| ${name}: functions and CASE / runs math functions | 已移植 | 三个库的 exec_test.bsl abs、least / greatest、% | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: functions and CASE / adds days and months and diffs dates | 已移植 | 三个库的 exec_test.bsl 日期函数 | DateTime / Date 的 add_days / add_months / days_until，接着取 .month 这些 |
| ${name}: functions and CASE / casts and nullIfs | 已移植 | 三个库的 exec_test.bsl x as 类型（cast_int / cast_float / cast_text / cast_decimal） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: functions and CASE / builds CASE WHEN with literal and expression branches | 已移植 | 三个库的 exec_test.bsl 查询里的 if (c) a else b 翻成 CASE | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: functions and CASE / uses CASE inside conditions and aggregates | 已移植 | sqlite/schema_test.bsl 分组的条件聚合 | 查询里的 if (c) a else b 就是 CASE |
| ${name}: extension column types / round-trips decimal.js, 64-bit integers and every @internationalized/date type | 已移植 | tests/exec_test.bsl 十进制列、各种类型 |  |
| ${name}: extension column types / compares and filters with the extension types | 已移植 | tests/exec_test.bsl 十进制列、日期 |  |
| ${name}: extension column types / does exact arithmetic and aggregates on Decimal and bigint | 已移植 | tests/exec_test.bsl 十进制列 |  |
| ${name}: extension column types / adds days and diffs dates on @internationalized/date columns | 已移植 | tests/exec_test.bsl 日期的年月日、add_days |  |
| ${name}: many-to-many and composite relations / relations on any condition: manyOn / oneOn (official navigate/dotcolumn, many2many2) | 已移植 | 三个库：many_on / one_on |  |
| ${name}: many-to-many and composite relations / path relations: a de-duplicated bridge over several navigations | 已移植 | sqlite/schema_test.bsl 直达关系 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: many-to-many and composite relations / filters and counts through the junction table | 已移植 | 三个库的 exec_test.bsl 多对多：经过中间表的 any / 没有 / count | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: many-to-many and composite relations / builds object trees through the junction table, with per-parent limits | 已移植 | sqlite / postgres / mysql 的 多对多 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: many-to-many and composite relations / works from the other side too | 已移植 | 三个库的 exec_test.bsl 多对多：反过来也行 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: many-to-many and composite relations / matches composite foreign keys on every column | 已移植 | 三个库的 exec_test.bsl 多对多：复合外键每一列都对上 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / saves a new parent together with its children | 已移植 | 三个库的 exec_test.bsl save | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / updates only the given columns of an existing parent and deletes removed children | 已移植 | 三个库的 exec_test.bsl save（removed = .delete） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / refuses to guess what to do with removed children and unknown navigations | 已移植 | 三个库的 exec_test.bsl save：外键不可空时 removed = .unlink 是编译错误；关系名是枚举，写错是编译错误 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / matches children by a business key and keeps the rest | 已移植 | 三个库的 exec_test.bsl save（.key = "title"、removed = .keep） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / saves a many-to-one target first and nested children after the parent | 已移植 | tests/exec_test.bsl save_tree：事务里先插公司，再 save 父子、save 下一层 | 嵌套的 include 写成一层一层的 save：每层的类型、选项都看得见 |
| ${name}: save, returnEntity, batch updates and write hooks / unlinks removed children whose foreign key is nullable | 已移植 | 三个库的 exec_test.bsl save（removed = .unlink） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / rolls the whole save back when a child fails | 已移植 | sqlite / postgres / mysql 的 save | 出错整个回滚 |
| ${name}: save, returnEntity, batch updates and write hooks / removes a row with the children it owns | 已移植 | 三个库的 exec_test.bsl remove(E, key, &.{.comments}) | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / returns the whole inserted row | 已移植 | 三个库的 exec_test.bsl insert_returning、insert(E).return_entity() | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / updates a batch of entities by primary key | 已移植 | 三个库的 exec_test.bsl update(E).entities(rows) | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / merges a batch of entity updates into one statement per written column set | 已移植 | 三个库的 exec_test.bsl update(E).entities：同一组列合成一条 CASE … WHEN | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / writes only the columns the strategy picks | 已移植 | tests/exec_test.bsl 更新时挑列（not_null / only_null）；插入时空的字段用库里的默认值 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / updates and deletes through many-to-one navigations | 已移植 | 三个库的 exec_test.bsl 按条件改、删的条件里有导航（主键 IN 子查询） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / hands the rows before an update to interceptors that ask for them | 已移植 | 三个库的 exec_test.bsl 拦截器：after_write 拿到改之前的整行 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: save, returnEntity, batch updates and write hooks / notifies afterWrite interceptors after every write | 已移植 | 三个库的 exec_test.bsl 拦截器：after_write | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: code-first DDL / creates a table from the entity definition and round-trips every column type | 已移植 | 三个库的 exec_test.bsl 按实体建表（code-first）：各种类型的列往返 |  |
| ${name}: generated columns and index kinds / computes generated columns in the database, refuses to write them, and builds expression / partial indexes where supported | 已移植 | tests/exec_test.bsl 生成列 |  |
| ${name}: generated columns and index kinds / stores uuids and enums in the native types, finds and filters by them, and syncs to an empty plan | 已移植 | tests/columns_test.bsl UUID 和枚举 | 枚举存成员名 |
| ${name}: code-first sync / creates tables with comments, indexes and foreign keys, then finds nothing left to do | 已移植 | 三个库的 code-first 同步（sqlite/schema_test、pg / mysql 的 exec_test） | db.sync_tables(.{ .foreign_keys = true }) 建表（带索引、注释、外键），再 plan_sync 是空的；索引、外键、注释还不比（只在建表时写）；反向生成（pull）不做 |
| ${name}: code-first sync / renames, adds and indexes columns of an existing table and lists what it will not change | 已移植 | 三个库的 code-first 同步（sqlite/schema_test、pg / mysql 的 exec_test） | .renamed_from("旧名") 是 RENAME COLUMN、可空或有 db_default 的新列 ADD COLUMN；类型（按大类比）、可空、库里多的列列进 differences；给已有的表补索引还没做 |
| ${name}: table sharding / routes inserts by the sharding key and prunes the tables a query reads | 已移植 | tests/shard_test.bsl 按取模分表 | query.by_mod；另外测了按行改删、upsert、锁行、分组 |
| ${name}: table sharding / prunes month tables by range and updates or deletes table by table | 已移植 | tests/shard_test.bsl 按月分表 | query.by_month；插到没有表的月份报 no_shard_table |
| ${name}: dialect parity (null-safe equality, dateTrunc, row locks, rollup, table mapping) / compares null-safely | 已移植 | 三个库的 exec_test.bsl 空值也能比的相等：query.nulls.same | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: dialect parity (null-safe equality, dateTrunc, row locks, rollup, table mapping) / truncates dates to a unit | 已移植 | 三个库的 exec_test.bsl 日期截断：query.dates | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: dialect parity (null-safe equality, dateTrunc, row locks, rollup, table mapping) / locks rows with NOWAIT and SKIP LOCKED | 已移植 | postgres / mysql 的 exec_test.bsl：for_update_nowait / for_update_skip_locked | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: dialect parity (null-safe equality, dateTrunc, row locks, rollup, table mapping) / rolls up subtotals and a grand total | 已移植 | 三个库的 exec_test.bsl 窗口函数那条里的 grouping.rollup（SQLite 没有：报错） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: dialect parity (null-safe equality, dateTrunc, row locks, rollup, table mapping) / cubes every combination of the keys | 已移植 | postgres 的 exec_test.bsl grouping.cube（MySQL、SQLite 没有：报错） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: streaming, cancellation and transactions / streams rows in batches without loading everything first | 已移植 | 三个库的 exec_test.bsl 执行钩子：stream | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: streaming, cancellation and transactions / streams inside a transaction and reports the streamed rows to onExecute | 已移植 | sqlite / postgres / mysql 的 执行钩子 | tx.session 上 stream，读完时报读了几行 |
| ${name}: streaming, cancellation and transactions / begins a transaction manually and rolls back unless committed | 已移植 | 三个库的 exec_test.bsl 事务：var tx = try db.begin(.{}); defer tx.rollback(); | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: streaming, cancellation and transactions / stops waiting when the signal is aborted | 已移植 | tests/limits_test.bsl 语句限时、取消 | 取消以后查、写、流都不发出去 |
| ${name}: views / reuses and nests projections | 已移植 | sqlite / postgres / mysql 的 @View | 视图是体为一句 return 的函数 |
| ${name}: column rules / turns delete into an update and hides soft-deleted rows | 已移植 | 三个库的 exec_test.bsl 行为属性：软删除；软删除的读侧 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / fills client defaults on insert and update-time values on update | 已移植 | 三个库的 exec_test.bsl 行为属性：@Default / @OnUpdate（col.….default(f) / on_update(f)） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / validates enum values on write and read | 已移植 | 三个库的 exec_test.bsl 枚举列：库里是不认识的值读时报 bad_value | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / guards updates by version and bumps it on every update | 已移植 | 三个库的 exec_test.bsl 行为属性：乐观锁；@Version | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / merges versioned updates and still encodes encrypted columns | 已移植 | 三个库的 exec_test.bsl @Version：批量改每行带旧版本（加密的列照常加密） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / ignores the version when asked and guards deletes by version (official VersionTest) | 已移植 | 三个库的 exec_test.bsl @Version：不管版本的改（ignore_version） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / never updates insert-only columns | 已移植 | 三个库的 exec_test.bsl 行为属性：@InsertOnly | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: column rules / encrypts transparently, including in equality conditions | 已移植 | 三个库的 exec_test.bsl @Encrypted、@Encrypted(.{ .deterministic = true }) | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: subqueries, derived tables, unions and CTEs / groupJoin: aggregates over a grouped LEFT JOIN match the correlated subqueries | 已移植 | pg / mysql 的 exec_test groupJoin |  |
| ${name}: subqueries, derived tables, unions and CTEs / implicit subqueries: all, at(i), countDistinct (official sub-query/README) | 已移植 | sqlite/schema_test.bsl 隐式子查询 | u.posts.all(|p| => …)、u.posts.order_by(…).select(…).first() / .at(i)、count_distinct |
| ${name}: subqueries, derived tables, unions and CTEs / oneOfMany: a to-many navigation picks one row and reads like a to-one | 已移植 | 三个库的 exec_test.bsl one_of_many；sqlite/schema_test.bsl | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: subqueries, derived tables, unions and CTEs / uses a subquery in in(...) and as a scalar | 已移植 | sqlite/schema_test.bsl 复用查询；exec_test 的标量子查询 | x in db.from(Post).select(…)、!(x in …)、子查询里带条件 |
| ${name}: subqueries, derived tables, unions and CTEs / rejects subqueries that do not select exactly one column | 已移植 |  | 编译错误：the subquery after 'in' selects exactly one value |
| ${name}: subqueries, derived tables, unions and CTEs / filters on window results through a derived table (QUALIFY) | 已移植 | 三个库的 exec_test.bsl 窗口函数（派生表上再筛） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: subqueries, derived tables, unions and CTEs / unions and unionAlls queries, aligning columns by name | 已移植 | 三个库的 exec_test.bsl union_all / union_distinct | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: subqueries, derived tables, unions and CTEs / rejects unions whose members differ in columns or carry ordering | 已移植 | sqlite/exec_test.bsl union | 行类型不一样是编译错误；成员带排序报 union_member_ordered |
| ${name}: subqueries, derived tables, unions and CTEs / registers CTEs and joins them with real entities, chaining one on another | 已移植 | sqlite / postgres / mysql 的 cte | query.cte(a, "名字")，后一个可以建在前一个上 |
| ${name}: subqueries, derived tables, unions and CTEs / runs recursive CTEs | 已移植 | 三个库的 exec_test.bsl recursive(…) | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: function library (official func/*) / string functions: pad, trim, compare, notStartsWith, text template | 已移植 | sqlite / postgres / mysql 的 文字函数 | pad_start 不截断（同标准库）；trim 见 exec_test 的 LINQ：?? / if / %；notStartsWith 是 !x.starts_with(…)；模板是 $"…" |
| ${name}: function library (official func/*) / math functions | 已移植 | 三个库：数学函数（sqlite/schema_test、pg / mysql 的 exec_test） | 查询里的 #sqrt / #floor / #ceil / #round / #trunc / #pow / #log / #log2 / #log10 / #exp / #atan2 / 三角函数是同名的 SQL 函数；#round 远离 0（PG / MySQL 用 sign·floor(abs + 0.5) 模拟）；SQLite 驱动开了 SQLITE_ENABLE_MATH_FUNCTIONS；sign 没有（basalt 没有这个内建） |
| ${name}: function library (official func/*) / date functions: parts, format, add, diff, now | 已移植 | 三个库的 exec_test.bsl 日期函数 | std.core.time 的方法照写：add_seconds / minutes / hours / days / months / years、seconds_until、days_until、weekday、day_of_year。还没做：按格式成文字（format）、now() |
| ${name}: function library (official func/*) / greatest / least ignore NULL | 重写 |  | basalt 的 x.max(y) / x.min(y) 两边都不可空：可空的列写 (u.age ?? 20).max(20)，不会碰到 NULL |
| ${name}: function library (official func/*) / joining: in groups, on navigations and on group joins | 已移植 | 三个库：g.join_text(|p| => p.title, "|")、u.posts.join_text(…) | GROUP_CONCAT / string_agg；分隔符是字符串字面量。还没做：拼的先后（orderBy）、groupJoin 那一种 |
| ${name}: function library (official func/*) / json functions: element, text, length, has (official func/json) | 已移植 | tests/exec_test.bsl JSON 列 | 按结构体的字段和下标写：p.settings.tags、.tags[0]、.tags.count()；jsonHas 是 count() > n；空数组取下标报错（TS 给 null） |
| ${name}: function library (official func/*) / window value functions: firstValue / lastValue / nthValue | 已移植 | 三个库的 exec_test.bsl 窗口函数 | win.first_value / last_value / nth_value(v, n, over) |
| ${name}: explicit joins / inner joins two tables and selects from both | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 显式 join（内连接） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / left joins and keeps rows without a match | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl left join | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / returns whole rows grouped by entity name when nothing is selected | 已移植 | sqlite/schema_test.bsl 显式 join | 不按实体名分组：select(|u, p| => .{ .user = u, .post = p })，left join 那边是 ?Post（没匹配上是 null） |
| ${name}: explicit joins / right joins: keeps every row of the new table, earlier tables become nullable | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl right join | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / joins a subquery as a derived table (official sub-query/join-sub-query) | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl 查询值当数据源、join 进来的派生表 | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / cross joins: every pair, conditions in where | 已移植 | sqlite/exec_test.bsl cross_join | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / joins three tables, filters on joined tables and pages | 已移植 | 三个库的 exec_test.bsl LINQ：join 和 left join 组合（三张表） | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / uses navigations of a joined table | 已移植 | sqlite/schema_test.bsl 显式 join | p.author.name 在 where / select 里 |
| ${name}: explicit joins / groups and aggregates across joined tables | 已移植 | sqlite / postgres / mysql 的 exec_test.bsl join 以后 group | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: explicit joins / joins the same entity twice only when columns are named by select | 已移植 | sqlite/schema_test.bsl 显式 join | 自连接；join 的条件是一个相等，别的条件写 where；没写 select 时选第一个范围变量（不会两份同名的列） |
| ${name}: explicit joins / rejects joins after select and joins without a condition | 已移植 |  | 没写条件是编译错误（不要条件写 cross_join）；select 以后再 join 是派生表，允许 |
| ${name}: native SQL and execution hooks / runs db.sql with bound values, expanded arrays and quoted identifiers | 已移植 | sqlite/schema_test.bsl 原生 SQL | db.sql_query(text, args, Row) / sql_exec：值是参数、切片展开、query.Ident 加引号 |
| ${name}: native SQL and execution hooks / rejects undefined values and empty arrays instead of sending a broken statement | 已移植 | sqlite/schema_test.bsl 原生 SQL | 空的列表报 empty_list、个数对不上报 placeholder_count；没有 undefined（类型检查） |
| ${name}: native SQL and execution hooks / reports every statement to onExecute, with rows, duration and errors | 已移植 | 三个库的 exec_test.bsl 执行钩子：on_execute | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: root aggregates, decimal arithmetic and insert chunking / aggregates a whole query without groupBy | 已移植 | 三个库的 exec_test.bsl 聚合 count / sum / min / max / avg / first | 同一批用例在各方言的真库上跑（suite.ts） |
| ${name}: root aggregates, decimal arithmetic and insert chunking / returns null for aggregates over no rows | 已移植 | sqlite/schema_test.bsl 根上的聚合 | sum / max 是 ?T；count_distinct（新加的根上的聚合）是 0 |
| ${name}: root aggregates, decimal arithmetic and insert chunking / refuses aggregates combined with limit | 已移植 | sqlite/schema_test.bsl 根上的聚合 | error.aggregate_with_limit |
| ${name}: root aggregates, decimal arithmetic and insert chunking / does arithmetic on decimal columns with numbers, decimal text and other columns | 已移植 | 三个库的 exec_test.bsl 十进制列（d64） | 同一批用例在各方言的真库上跑（suite.ts） |

### `packages/test/test/adhoc.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: ad-hoc entities, table hints, table links / 不在 schema 里的实体也能查、能写，类型由列推出 | 已移植 | sqlite/schema_test.bsl 不在 Schema 里的实体 | 会话的 Schema 只管关系：没列进去的实体照样建表、from、写，只是没有导航 |
| sqlite: ad-hoc entities, table hints, table links / tableHint 跟在最近加入的表的别名后面 | 已移植 | tests/tables_test.bsl 换表名的 SQL | 写在源上：from(E).table_hint(…)、join(源.table_hint(…), …) |
| sqlite: ad-hoc entities, table hints, table links / withTableLink 给表名加上 @链接 | 已移植 | tests/tables_test.bsl 换表名的 SQL | db.table_link / with_table(E, .{ .link = … })；写坏的链接执行时报 unsupported |

### `packages/test/test/array.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| col.array / 解码数组字面量：引号、反斜杠、逗号、NULL 与 "NULL" 文字 | 已移植 | query/run/arrays.bsl 数组的文本 |  |
| col.array / 元素经过元素列的 codec：读出的日期时间文字、写入的 Date | 已移植 | postgres/exec_test.bsl 数组列 | 真库上往返 |
| col.array / 不是 PG 的方言建表时报不支持 | 已移植 | tests/sql_test.bsl 数组列的文本 |  |

### `packages/test/test/brand.check.ts`（类型检查）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 重写 |  | TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法） |

### `packages/test/test/cache-deployments.test.ts`（缓存）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| 多实例：只用外部 Redis / 共用一个存储：B 读得到 A 缓存的；A 改了之后两边都读到新值，不用失效通知 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 多实例：本机 + 外部 Redis，再加失效通知 / A 改了一行，B 的本机层收到通知后失效，再读是新值 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 多实例：本机 + 外部 Redis，再加失效通知 / 没配失效通知：B 的本机层要等过期才变新（所以这种部署要配 transport） | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 多实例：本机 + 外部 Redis，再加失效通知 / 写回守卫：读库期间这个键被失效过（本机的或收到的），读到的不写回 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 多实例：本机 + 外部 Redis，再加失效通知 / 通知断过（reset）：清空本机层，之前开始的读不写回 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 多实例：本机 + 外部 Redis，再加失效通知 / lateEvictMs：提交后隔一会儿再删一次、再发一次 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| CacheTransport / 超出传输的字节上限时切成几条，键都在 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| CacheTransport / 收到解析不了的文字、自己发的消息时跳过；别的实例的消息删本机层；close 后停止收 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 存储 / memoryStore：键数超过上限时删最久没用过的 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| 存储 / tieredStore：先本机、再共享（命中时回填本机，过期时间取较短的）；evictLocal 只删本机层 | 暂缓 |  | 缓存层还没规划；做的时候移植 |

### `packages/test/test/cache.test.ts`（缓存）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| cache: kv and all modes / kv：第二次读走缓存，类型原样读回 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| cache: kv and all modes / 表达式更新、删除按改之前的行失效；查不到的也缓存 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| cache: kv and all modes / 只给缓存的实体多读改之前的行 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| cache: kv and all modes / 事务提交后再删一次：事务里读回缓存的值不会留到提交之后 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| cache: kv and all modes / where 条件是缓存字段的一部分；findMany 按给出的顺序、跳过没有的 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| cache: kv and all modes / all：整表缓存，内存分页；插入后失效 | 暂缓 |  | 缓存层还没规划；做的时候移植 |
| cache: kv and all modes / 过期之后重新查；没登记的实体不能用 | 暂缓 |  | 缓存层还没规划；做的时候移植 |

### `packages/test/test/cancel.test.ts`（取消）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| withTimeout / statementTimeout / 每条语句各自计时：到点以 TimeoutError 失败，驱动收到的信号也触发了 | 重写 |  | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |
| withTimeout / statementTimeout / Db 的信号与超时谁先到算谁；createDb 的 statementTimeout 是默认值 | 重写 |  | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |
| advisoryLock / notify on dialects without them / reports them as not supported; advisoryLock also needs a transaction | 重写 |  | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |

### `packages/test/test/cancellation.test.ts`（取消）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| cancellation / stops waiting as soon as the signal aborts, with the signal reason | 重写 |  | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |
| cancellation / supports AbortSignal.timeout | 重写 |  | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |
| cancellation / does not disturb a query that finishes in time | 重写 |  | JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写 |

### `packages/test/test/capabilities.check.ts`（类型检查）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 重写 |  | TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法） |

### `packages/test/test/changes.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: changes / withVersion / 只 set 变了的列；没有变化不发语句；按列的类型比较 | 已移植 | sqlite/schema_test.bsl 只改变了的列 | db.update(E).changes(before, after)：after 是整行（类型检查）；文本按内容、结构体 / 可空 / 切片逐个比 |
| sqlite: changes / withVersion / 带版本列时按 before 的版本定位，写入下一个版本；旧的 before 再保存就抛错 | 已移植 | sqlite/schema_test.bsl 只改变了的列 | 改不到时配 expect_rows(1) 报 unexpected_rows |
| sqlite: changes / withVersion / 表达式更新 withVersion：条件带版本、写入下一个；版本对不上就抛错 | 已移植 | sqlite/schema_test.bsl 按条件改带版本 | db.from(E).where(…).with_version(v).set(…) / .update()：报 optimistic_lock_failed |
| sqlite: changes / withVersion / 自定义版本规则：UUID 版本 | 已移植 | tests/columns_test.bsl 自己会写的列 | version_by(next)：插入时没给也用 next()，没有单独的 initial；按条件改照样换下一个 |

### `packages/test/test/compose.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| schema 组合 / mergeSchemas：两组的实体、各自的导航与跨组导航都能用 | 已移植 | sqlite/schema_test.bsl 两组关系图合成一组 | query.Merge(Accounts, Content) |
| schema 组合 / mount：在已有的 Db 上挂另一组，共用事务 | 已移植 | sqlite/schema_test.bsl 换一张关系图 | db.with_schema(query.Merge(…))：同一个连接、事务；挂的时候补的关系写进合成的那组（Merge 的第二个参数） |
| schema 组合 / 重名在调用处就报类型错误，运行时也拦住 | 已移植 |  | 两组的图里有同一个实体是编译错误（query.Merge 里 #compile_error） |

### `packages/test/test/computed.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: computed properties / where、orderBy、select、include、table() 里都能用，类型自动推出 | 已移植 | sqlite/schema_test.bsl 计算属性 | 函数（体是一句 return）：关系上的聚合、if（CASE）、导航；用到关系的参数写 $U；拼文字的 label 等查询里拼接的写法定了再补；table() 的筛选见 Queryable.table 那几条 |
| sqlite: computed properties / 名字不能与列、导航重名 | 不适合 |  | 计算属性是普通函数（post_count(u)），名字和实体的字段不在一个地方，没有重名的问题 |

### `packages/test/test/crypto.test.ts`（列加密）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| crypto: AES / SM4 column encryption / 切成重叠的窗口：满 4 个单位，中文与 emoji 算 2 个 | 暂缓 |  | 列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto |
| crypto: AES / SM4 column encryption / 加密后能解回原文（含中文、emoji、空串） | 暂缓 |  | 列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto |
| crypto: AES / SM4 column encryption / 可分段时，搜索词的密文是整段密文的一部分 | 暂缓 |  | 列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto |
| crypto: AES / SM4 column encryption / 密钥、IV 长度不对时直接报错 | 暂缓 |  | 列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto |
| crypto: AES / SM4 column encryption / 加密列上照常 like 搜索，读出时解密 | 暂缓 |  | 列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto |

### `packages/test/test/embed.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: embed (value objects) / 库里是普通的列，列名是"属性名_子属性名" | 已移植 | sqlite/exec_test.bsl 值对象（@Embed） | col.embed(Address).prefix("h_")，默认前缀 字段名_ |
| sqlite: embed (value objects) / 读出来是嵌套对象；查询里 s.address.city 是一列 | 已移植 | sqlite/exec_test.bsl 值对象（@Embed） |  |
| sqlite: embed (value objects) / 更新时值对象可以只给其中几项；entity(row) 整行更新 | 已移植 | sqlite/schema_test.bsl 值对象 | .set(.{ .addr = .{ .city = "z" } }) 只改给的那几列 |
| sqlite: embed (value objects) / returning、列表请求的筛选排序认值对象的路径；save 照常 | 已移植 | tests/columns_test.bsl 列表请求：按值对象的路径 |  |
| sqlite: embed (value objects) / 主键不能放进值对象；整行带值对象时不能当派生表 | 已移植 | query/model/meta.bsl（编译错误）；SubPlan.derived | 值对象里有 @Pk / pk() 是编译错误；整行带值对象（展开成几列）当派生表报 derived_columns_mismatch，table() 报 table_columns_mismatch |

### `packages/test/test/fill.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: fillMany / fillOne / 按键拼成数组或一行，嵌套的 toList 照常；一批键只查一次 | 已移植 | sqlite/schema_test.bsl 按键填充 | db.from(Post).select(…).fill_many(.user_id, users, .id) 给 [][]Row（和父行对齐）、fill_one 给 []?Row；分开写：先读父行再填，不嵌在 select 里 |
| sqlite: fillMany / fillOne / 查询来自另一个库；include 里也能用；不能带 limit | 已移植 | sqlite/schema_test.bsl 按键填充 | 查询是哪个会话的都行（不要求声明关系）；带 take 报 fill_with_take |

### `packages/test/test/filter-by.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: filterBy / sortBy / table whitelists / 按输入对象筛选：没填的跳过、同名列直接写比较方式、多列任一满足、经过导航 | 已移植 | sqlite/schema_test.bsl 按输入对象筛选 | 不要 filterBy 的映射表：照写条件 (f.title == null or p.title.starts_with(f.title.!)) and …，只看参数的那一截运行时折掉（空值过滤）；类型都检查 |
| sqlite: filterBy / sortBy / table whitelists / 不同名的键必须写 column（编译期检查） | 不适合 |  | 没有按名字的映射表：条件是普通的 lambda，写错字段本来就是编译错误 |
| sqlite: filterBy / sortBy / table whitelists / 区间：任一端为空不限 | 已移植 | sqlite/schema_test.bsl 按输入对象筛选 | (f.min == null or u.age >= f.min.!) and (f.max == null or u.age <= f.max.!)：同一个写法 |
| sqlite: filterBy / sortBy / table whitelists / 动态排序只认登记的名字 | 已移植 | sqlite/schema_test.bsl 列表请求的白名单 | 没有单独的 sortBy：排序的名字是结果列（select 里起名字就是登记），再用 .sortable 收窄；不在里面的报错 |
| sqlite: filterBy / sortBy / table whitelists / table() 的 filterable / sortable 白名单 | 已移植 | sqlite/schema_test.bsl 列表请求的白名单 | table(req, .{ .filterable = …, .sortable = … })；error.not_filterable_column / not_sortable_column |

### `packages/test/test/group-join.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: groupJoin / 同一个导航上的几个聚合共用一个分组 join，结果与关联子查询一致 | 已移植 | sqlite/schema_test.bsl groupJoin；pg / mysql 的 exec_test | u.posts.group_join().count() / count(|p| => 条件) / sum / max：LEFT JOIN (SELECT 外键 AS g0, 聚合 AS aN … GROUP BY 外键) ON g0 = 主键；count 是 COALESCE(…, 0) |
| sqlite: groupJoin / 导航的 where 进分组的语句；where、orderBy 里也能用 | 已移植 | sqlite/schema_test.bsl groupJoin | where / order_by 里也能用；聚合自己的条件进 CASE（同一个关系只一个分组），外面的变量是参数（分组的语句取外层的参数表） |

### `packages/test/test/guards.test.ts`（拦截器）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: column guards / $onDelete：逻辑删除时一并写入删除人 | 已移植 | sqlite/exec_test.bsl 拦截器（Audit.delete_as） | 拦截器的 delete_as(set) 在逻辑删除时补列（deleted_by） |
| sqlite: column guards / 插入值与 $default 可以是库里生成的 sql 片段 | 已移植 | sqlite/schema_test.bsl 插入时库里的默认值生效；tests/tables_test.bsl INSERT … SELECT | 默认值写 db_default("…")；一行里要用 SQL 算的写 INSERT … SELECT（实体的字段是有类型的值，不能放一段 SQL） |
| sqlite: column guards / 加密列上的 like：可分段的策略加密后匹配，不可分段的报错 | 暂缓 |  | 列加密的匹配策略（可分段加密）跟列加密那组一起做 |
| sqlite: column guards / hardDelete: 'forbid'：没有逻辑删除的实体要显式 hard() | 已移植 | sqlite/schema_test.bsl 护栏 | session(…, .{ .hard_delete = .forbid })：db.delete(E).entity(x).hard()、按条件的 .hard_delete()；报 hard_delete_forbidden |
| sqlite: column guards / maxRows：没写 limit 的 toList 超了就报错；limit、toPage 不受限 | 已移植 | sqlite/schema_test.bsl 护栏 | session(…, .{ .max_rows = n })：报 too_many_rows |

### `packages/test/test/interceptor-toggles.test.ts`（拦截器）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: interceptor toggles / 全关时受保护的租户仍在；之后的 use 再打开；Db 级与语句级叠加 | 已移植 | query/intercept_test 开关、sqlite/exec_test.bsl 拦截器 |  |
| sqlite: interceptor toggles / 默认关着的拦截器按需打开 | 已移植 | sqlite/exec_test.bsl 拦截器 | enabled() 给 false，查询上 use_interceptor("dept") 才生效 |
| sqlite: interceptor toggles / filter 拿到语句种类：只给改、删加的条件不进查询 | 已移植 | sqlite/exec_test.bsl 拦截器 | Filter.kind（.select / .update / .delete） |
| sqlite: interceptor toggles / 只在一个导航、一张 join 的表上关 | 已移植 | sqlite/exec_test.bsl 拦截器 | 源.skipping("softDelete")、关系的 .skip = &.{"softDelete"} |
| sqlite: interceptor toggles / 名字写错在编译期报出来 | 暂缓 |  | 拦截器按名字（字符串）开关：会话上登记的是运行时的值；要编译期查得把拦截器也做成类型参数，以后再说 |

### `packages/test/test/json-functions.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: json functions / 按字段、数组下标取值；数字、布尔有类型；元素解析成对象 | 已移植 | sqlite/schema_test.bsl JSON 列 | 路径就是字段：t.extra.profile.age、t.extra.items[0].name、t.extra.items.count()；叶子是对象 / 数组的读出后解析成它的类型 |
| sqlite: json functions / 条件里用：字段等于、数字比较、数组里的对象 | 已移植 | sqlite/schema_test.bsl JSON 列 | t.extra.items.any(|i| => i.name == "Rose") |
| sqlite: json functions / 路径与终点类型在编译期检查 | 已移植 |  | JSON 列的类型是结构体（col.json(T)）：路径写错、类型不对都是编译错误 |

### `packages/test/test/json-schema.test.ts`（JSON 列）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| json columns with a Standard Schema / round-trips a valid value and infers its type from the schema | 重写 |  | Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留 |
| json columns with a Standard Schema / rejects an invalid value on write, naming the failing path | 重写 |  | Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留 |
| json columns with a Standard Schema / rejects a stored value that no longer matches the schema on read | 重写 |  | Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留 |
| json columns with a Standard Schema / works with a hand-written Standard Schema and refuses asynchronous ones | 重写 |  | Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留 |
| json columns with a Standard Schema / keeps the plain generic form without validation | 重写 |  | Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留 |

### `packages/test/test/keys.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: primary keys / find：单列主键传值，复合主键传 { 列: 值 }；没有时 undefined | 已移植 | sqlite/schema_test.bsl 主键 | 复合主键是 query.KeyOf(E)：.{ .user_id = 1, .role_id = 2 }；没有是 null |
| sqlite: primary keys / find 之前可以 select、where，按主键再筛一次 | 已移植 | sqlite/schema_test.bsl 主键 | where(…).where_key(k) 再筛：链里的条件和主键一起 |
| sqlite: primary keys / whereKey / whereKeys：渲染成主键条件；一组主键是 IN，复合主键是 OR，空数组一行都不匹配 | 已移植 | sqlite/schema_test.bsl 主键 | where_key / where_keys，链里写在哪都行 |
| sqlite: primary keys / 复合主键少了列、或只传了一个值时报错，说明要传哪些列 | 已移植 |  | 主键是 KeyOf(E) 结构体：少写一列、多写都是编译错误 |
| sqlite: primary keys / firstOrThrow / findOrThrow：查不到时抛 NotFoundError，带上说明 | 已移植 | sqlite/schema_test.bsl 主键 | find_or_error / first_or_error 报 no_rows |

### `packages/test/test/map-tables-ddl.test.ts`（建表）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: DDL on a Db with mapped tables / createTables、dropTables 传原实体时只动映射后的表 | 不适合 |  | code-first 建表（我们不做） |
| sqlite: DDL on a Db with mapped tables / createTablesSql 渲染映射后的表名 | 不适合 |  | code-first 建表（我们不做） |

### `packages/test/test/migrate.test.ts`（迁移）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| migrate / 按 id 顺序执行（不看传入的顺序），记进历史表；再跑一遍什么都不做 | 重写 |  | 迁移我们走手写 SQL、Flyway 式（design.md 第 6 节），不是 planSync；用例按新设计重写 |
| migrate / 已经执行过的迁移被改了：报错；id 重复：报错 | 重写 |  | 迁移我们走手写 SQL、Flyway 式（design.md 第 6 节），不是 planSync；用例按新设计重写 |
| migrate / migrationSource：语句写成字符串，不会自动改的差异写成注释 | 重写 |  | 迁移我们走手写 SQL、Flyway 式（design.md 第 6 节），不是 planSync；用例按新设计重写 |

### `packages/test/test/observe.test.ts`（观测）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| statementSpans 与 queryWatch / 每条语句一个 span：语义约定的属性，失败时记错误状态 | 重写 |  | 执行事件、慢查询回调；写法按 basalt 的钩子重写 |
| statementSpans 与 queryWatch / 一个范围里同一条读 SQL 到 repeat 次报一次；范围外不计数 | 重写 |  | 执行事件、慢查询回调；写法按 basalt 的钩子重写 |
| statementSpans 与 queryWatch / 慢查询：耗时到 slowMs 就报，不论在不在范围里 | 重写 |  | 执行事件、慢查询回调；写法按 basalt 的钩子重写 |
| statementSpans 与 queryWatch / 慢的读语句带上执行计划（explain），写语句与 EXPLAIN 自己照常报 | 重写 |  | 执行事件、慢查询回调；写法按 basalt 的钩子重写 |

### `packages/test/test/one-of-many.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: r.oneOfMany / 像一对一一样点列：最新的、最贵的，没有子项时为 null | 已移植 | sqlite/schema_test.bsl、exec_test.bsl 嵌套投影 | query.one_of_many(Post, .{ .to = .user_id, .order_by = .id, .descending = true }) |
| sqlite: r.oneOfMany / where 在取之前过滤，不是把取到的那条再筛掉 | 已移植 | sqlite/schema_test.bsl one_of_many | .where = 函数 进取那一行的子查询 |
| sqlite: r.oneOfMany / 能放进条件、排序，也能接着导航 | 已移植 | sqlite/schema_test.bsl one_of_many |  |
| sqlite: r.oneOfMany / include 带出整行，一条语句，不把父行乘出好几倍 | 已移植 | sqlite/schema_test.bsl one_of_many | ON 里用子查询挑那一行的主键，不是 ROW_NUMBER；行数、整行、没有时是 null 一样 |
| sqlite: r.oneOfMany / 排序相同时按主键定下一条；已按主键排序时不重复写这一列 | 已移植 | sqlite/schema_test.bsl one_of_many |  |
| sqlite: r.oneOfMany / 定义时就报出写错的导航 | 已移植 | 编译期 | one_of_many 不引用别的导航：.to / .order_by 是字段的枚举，写错是编译错误 |
| sqlite: r.oneOfMany / 不能保存 | 已移植 |  | save 的关系要是 has_many（编译期报错） |

### `packages/test/test/path.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: path relations / 一对多的直达关系：count、any、toList 与普通导航一样用 | 已移植 | sqlite/schema_test.bsl 直达关系 | query.path(Post, query.via(.users, .posts))：count / any / 嵌套投影 |
| sqlite: path relations / 经几条路径到达同一个目标只算一次 | 已移植 | sqlite/schema_test.bsl 直达关系 | 外层从目标表出发、路径是 EXISTS 条件；嵌套投影用 DISTINCT |
| sqlite: path relations / 多对一的直达关系等同于一段段访问导航，共用同样的 JOIN | 已移植 | sqlite/schema_test.bsl 直达关系 | 段段多对一的像多对一一样点列，JOIN 和一段段点的共用 |
| sqlite: path relations / 定义时核对导航名、终点与种类 | 已移植 | query/model/meta.bsl 的直达关系检查（编译错误） | 每一段要是前一段实体上的导航（X has no navigation …）、走到的实体要是声明的目标（ends at …, not …）；没有 pathOne，种类那一条不适用 |

### `packages/test/test/performance.test.ts`（性能）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: performance / 深分页：偏移量过了门槛且超过一半时倒序取再翻回来，结果与正序一致 | 重写 |  | 性能测试：改成 bench 块，不放进单元测试 |
| sqlite: performance / 派生表条件穿透：外层的条件换成子查询里的表达式推进去；子查询有窗口函数时一条都不推 | 重写 |  | 性能测试：改成 bench 块，不放进单元测试 |

### `packages/test/test/prepare.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| db.prepare / 渲染一次，按不同的参数执行；结果类型与查询一样 | 不适合 |  | 查询的计划在编译期就翻好了（参数是占位），本来就是“准备好的”；驱动另有语句缓存 |
| db.prepare / 参数经过列的编码：日期、加密列 | 不适合 |  | 同上 |
| db.prepare / 缺参数、带 toList 导航：报错 | 不适合 |  | 同上：参数是编译器从 lambda 里取的，缺不了 |

### `packages/test/test/pull.test.ts`（反向生成）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| eqts pull: entity source / maps database types, nullability, names and comments to column builders | 不适合 |  | eqts pull：从库反向生成实体（我们不做 code-first / 反向生成） |
| eqts pull: entity source / turns foreign keys into navigations on both sides without name clashes | 不适合 |  | eqts pull：从库反向生成实体（我们不做 code-first / 反向生成） |

### `packages/test/test/readonly.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| readonly 与 requestContext / 只读的 Db 照常查询、开事务；类型上没有写方法 | 已移植 | sqlite/schema_test.bsl 只读的会话 | db.read_only()：同一个类型（写的方法还在），写在运行时报 read_only_session |
| readonly 与 requestContext / 绕过类型的写入在运行时报错 | 已移植 | sqlite/schema_test.bsl 只读的会话 |  |
| readonly 与 requestContext / 不在 run 里：get 报错、find 是 undefined；嵌套时里层覆盖外层 | 不适合 |  | requestContext 是 Node 的 AsyncLocalStorage；我们把会话传下去，租户写在会话的拦截器上 |

### `packages/test/test/redis-cache.live.test.ts`（缓存：Redis）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| cache on Redis (live) / skipped: set EQTS_REDIS_URL to run | 暂缓 |  | 缓存层（Redis / 内存）还没规划；做的时候移植 |
| 多实例：只用 Redis / B 读到 A 缓存的行；A 改了之后 Redis 里的键没了，B 再读是新值 | 暂缓 |  | 缓存层（Redis / 内存）还没规划；做的时候移植 |
| 多实例：本机 + Redis，再加失效通知 / A 改了一行：Redis 的键马上没了，B 的本机层收到通知后也没了 | 暂缓 |  | 缓存层（Redis / 内存）还没规划；做的时候移植 |
| 多实例：本机 + Redis，再加失效通知 / 订阅的连接断过又连上：报 reset，之后的消息照常收到 | 暂缓 |  | 缓存层（Redis / 内存）还没规划；做的时候移植 |

### `packages/test/test/relation-filter.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: relation filters / 一对多：count、any、toList 都只算满足条件的子项；之后的 where 叠加在上面 | 已移植 | sqlite/schema_test.bsl 关系上固定的条件 | query.many(Post, .{ .to = .user_id, .where = published_post })：条件是一句 return 的函数，编译器内联成 SQL |
| sqlite: relation filters / 多对一：条件写进 JOIN 的 ON，不满足时导航为空（不把主表的行过滤掉） | 已移植 | sqlite/schema_test.bsl 关系上固定的条件 |  |

### `packages/test/test/relation-on.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: relations on any condition / 逗号分隔列：两边都能查、能数、能拼成对象树 | 已移植 | tests/tables_test.bsl 关系的条件任意 | text.csv_has(列, 值)；many_on 的嵌套投影也能做了 |
| sqlite: relations on any condition / 路径左匹配：全部下级与上级 | 已移植 | 三个库：many_on / one_on | query.many_on(Dept, under)、query.one_on(Dept, parent_of)：条件函数收两行，编译器内联；starts_with 的模式可以是另一列 |

### `packages/test/test/relation-options.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: relation options / required：INNER JOIN，没有目标的行被过滤，列的类型不可空 | 已移植 | sqlite/schema_test.bsl required 的关系 | query.one(Company, .{ .from = .company_id, .required = true }) |
| sqlite: relation options / 关系上的拦截器开关：已删除的机构也能显示 | 已移植 | 三个库的 exec_test.bsl 软删除的读侧 | 关系的 .skip = &.{"softDelete"}（旧写法 skip_interceptors） |
| sqlite: relation options / 关联键是空串、全空白的行不去查子项 | 已移植 | sqlite/schema_test.bsl 关系选项：按非主键的列关联的嵌套投影 | 关系的 from 不是主键时子查询连回父表按主键分组，ON 里滤掉 TRIM 以后是空串的编号（空串的子行不会挂到空串的父行上）；参数是父行的主键，不是编号 |

### `packages/test/test/relations.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| relations: SQL text / renders a many-to-many any() as a subquery that joins the junction table | 已移植 | query/sql/translate_test.bsl many_to_many 的 any |  |
| relations: definition checks / rejects composite foreign keys whose column counts differ | 已移植 |  | 建元数据时编译期报：a composite key needs as many from columns as to columns |
| relations: definition checks / rejects unknown columns in any position of a composite key | 已移植 |  | from / to / through_from / through_to 每一列都对着实体的字段查（编译期） |
| relations: definition checks / needs a primary key when many-to-many leaves from / to out | 已移植 | query/model/meta.bsl 的关系定义检查（编译错误） | 没写 from 的一对多 / 多对多要实体有主键，没写 to 的多对一 / 多对多要目标有主键（标了 pk 或者叫 id 的字段）；是编译错误，没有运行时的用例 |
| relations: definition checks / makes the target nullable when any column of a composite key is nullable | 已移植 | sqlite/schema_test.bsl 导航 | 导航点出来的列本来就是 ?T（只有一路 required 的才不可空），复合键里有可空的列时照样是 ?T |
| subqueries: SQL text / renders in(subquery), unions and CTEs in text order so bound parameters line up | 已移植 | sqlite/schema_test.bsl 参数的先后 | CTE、in 子查询、外层条件里都有外面的变量（参数），按 SQL 文本的先后绑上（结果对就是对上了） |

### `packages/test/test/replicas.test.ts`（读写分离）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: read replicas / 事务外的读按轮询分给从库 | 暂缓 |  | 读写分离还没规划；做的时候移植 |
| sqlite: read replicas / 写入、事务里的读、usePrimary 走主库 | 暂缓 |  | 读写分离还没规划；做的时候移植 |
| sqlite: read replicas / 从库要是同一种库 | 暂缓 |  | 读写分离还没规划；做的时候移植 |

### `packages/test/test/scope.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| defineScope / 同一个条件用在不同的实体上；可以连着 apply | 已移植 | sqlite/schema_test.bsl 可复用的条件 | 泛型函数 fn named_like(row: $R, prefix: []const u8) bool { return row.name.starts_with(prefix); }，where(|u| => named_like(u, "a")) 内联成 SQL；连着写几个 where |
| defineScope / 实体缺列、参数不对：类型错误 | 已移植 | 编译期 | 泛型函数按实体实例化：实体没有那一列、参数类型不对、少参数都是编译错误 |

### `packages/test/test/search.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| search: official parameter convention / 比较方式：eq ne gt ge lt le、lk nl、lml nlml、lmr nlmr、in ni | 已移植 | sqlite/schema_test.bsl search 的参数约定 | query.parse_search_request(a, 键值对, .{ .fields = … })，条件都进条件树，交给 table() |
| search: official parameter convention / 区间：rc ro roc rco 与 nrc …；两端用 -1 / -2，缺一端不限 | 已移植 | sqlite/schema_test.bsl search 的参数约定 |  |
| search: official parameter convention / inn、排序、分页、默认排序；严格模式拒绝不认识的字段与比较方式 | 已移植 | sqlite/schema_test.bsl search 的参数约定 | error.unknown_search_field / unknown_search_op；.strict = false 时跳过 |

### `packages/test/test/sharding.test.ts`（分库分表）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sharding rules / byMod：整数按值取模（负数也落在 0..n-1），文字按稳定的哈希 | 暂缓 |  | 分库分表还没规划；做的时候移植 |
| sharding rules / byTime：表名按 UTC 的年 / 月 / 日，范围裁剪到 from..to 之内 | 暂缓 |  | 分库分表还没规划；做的时候移植 |

### `packages/test/test/shards.test.ts`（分库分表）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: database sharding / 按分片键路由插入；等于条件只查一个库 | 暂缓 |  | 分库分表还没规划；做的时候移植 |
| sqlite: database sharding / 跨库排序分页、计数、求和（decimal 精确相加）、最值 | 暂缓 |  | 分库分表还没规划；做的时候移植 |
| sqlite: database sharding / 更新、删除在裁剪出的库上执行，行数合计 | 暂缓 |  | 分库分表还没规划；做的时候移植 |

### `packages/test/test/snapshot.test.ts`（快照）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| SQL 快照 / 按名字排序，每段是 SQL 与参数；方言不支持的写成 error | 重写 |  | 实体快照 / 差异；写法按 basalt 重写 |
| SQL 快照 / eqts snapshot 写文件；--check 一致时通过，快照过期时失败并列出文件 | 重写 |  | 实体快照 / 差异；写法按 basalt 重写 |

### `packages/test/test/sql-convert.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: sqlConvert / 写入经 write 转换，读出、条件、排序都用 read 转换后的值 | 已移植 | tests/columns_test.bsl 库里转换的列 | col.….sql_convert(read, write)；按条件改、批量、upsert、列表请求都套 |
| sqlite: sqlConvert / upsert 认得转换过的列；RETURNING 拿不到转换后的值，returnEntity 改为插入后查回 | 已移植 | tests/columns_test.bsl 库里转换的列 | return_entity 本来就是插入后按主键查回 |

### `packages/test/test/sqlite.d1.test.ts`（驱动：Cloudflare D1）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| d1 / 写入、取回自增主键、读回：bigint 与字节转成 D1 能绑定的值 | 不适合 |  | D1 是 Cloudflare 的 HTTP 接口，不适合 |
| d1 / 没有交互式事务：类型上没有 transaction、lock、forUpdate | 不适合 |  | D1 是 Cloudflare 的 HTTP 接口，不适合 |

### `packages/test/test/sqlite.libsql.test.ts`（驱动：libSQL）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 不适合 |  | libSQL / Turso 的远程协议，不适合（本地文件 / 内存的 SQLite 用 basalt-sqlite 测） |

### `packages/test/test/sqlite.live.test.ts`（方言：SQLite（真库））

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 已移植 | tests/ | 只是在 SQLite 上跑一遍共用套件：我们的用例都是 for d in dbs，三个库各跑一遍 |

### `packages/test/test/sqlite.sql.test.ts`（方言：SQLite（SQL 文本））

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: SQL text / renders conditions, skipping falsy entries | 已移植 | query/sql/render_test.bsl 条件、排序、分页 | Plan 层；“跳过 falsy 的条件”是语言侧（where 接 ?bool）的事 |
| sqlite: SQL text / joins a many-to-one navigation once and renders many-navigations as correlated subqueries | 已移植 | query/sql/render_test.bsl 导航：LEFT JOIN 和相关子查询 | Plan 层；导航展开（u.company.name → JOIN）在翻译层 |
| sqlite: SQL text / encodes parameters with the column codec | 已移植 | tests/sql_test.bsl SQLite 的文本 | 参数是 Value，驱动按类型写 |
| sqlite: SQL text / renders raw fragments with bound parameters | 已移植 | sqlite/schema_test.bsl 原生 SQL；@SqlFn | 一段 SQL 用 @SqlFn 声明成函数 |
| sqlite: SQL text / treats empty in-lists as constant conditions | 已移植 | query/sql/render_test.bsl 空的 IN 是常量条件 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: SQL text / rejects comparing with null | 已移植 |  | 不拒绝：u.age == null 就是 IS NULL（语言里 null 是值），和可空的变量比用 nulls.same |
| sqlite: SQL text / inserts rows grouped by the columns they set | 已移植 | query/sql/render_test.bsl INSERT 多行 | 没给的列（有库里的默认值、值是 null）：PG / MySQL 写 DEFAULT 一条，SQLite 按写了哪些列拆（schema_test.bsl 插入时库里的默认值生效） |
| sqlite: SQL text / renders updates with expressions | 已移植 | query/sql/render_test.bsl UPDATE 带表达式 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: SQL text / refuses unconditional writes unless all() is called | 已移植 | sqlite/exec_test.bsl 按条件改、删 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: SQL text / joins navigations in writes through a self-join on the primary key | 已移植 | sqlite/schema_test.bsl 按条件改、删的条件经过导航 | 我们按主键 IN (子查询)，不写自连接；结果一样 |
| sqlite: SQL text / renders explicit joins in call order with their ON conditions | 已移植 | query/sql/render_test.bsl 显式 join 按调用的先后 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: SQL text / splits big inserts into statements that stay below the bind-parameter limit | 已移植 | query/sql/render_test.bsl 大 INSERT 按参数上限拆 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: SQL text / reports an over-long in-list before it reaches the database | 已移植 | query/sql/render_test.bsl 太长的 IN 在发出去之前报错 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: SQL text / drops ordering when aggregating the whole query | 已移植 | sqlite/schema_test.bsl 聚合整条查询时不带排序 | SQL 文本的期望值逐条对照（不连库） |
| sqlite: native SQL / binds values, expands arrays and quotes identifiers | 已移植 | tests/sql_test.bsl SQLite 的文本 | query.raw / db.sql_query |
| sqlite: native SQL / encodes dates and booleans like the builders do | 已移植 | tests/sql_test.bsl SQLite 的文本 | 同一个 Value |
| sqlite: code-first DDL / renders CREATE TABLE from the entity definition | 不适合 |  | code-first 建表（我们不做，迁移手写 SQL） |
| sqlite: code-first DDL / refuses to create derived tables | 不适合 |  | code-first 建表 |
| sqlite: create statements with comments, indexes and foreign keys / renders every statement in order | 不适合 |  | code-first 建表 |

### `packages/test/test/sqlite.tenant.test.ts`（租户）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: tenant() / filters the root, joins and subqueries with the current tenant | 已移植 | 三个库的 exec_test.bsl 拦截器：租户（受保护） | query.Tenant：根表、join、子查询、导航的表都加租户条件 |
| sqlite: tenant() / puts the tenant condition of an explicitly joined table into its ON clause | 已移植 | sqlite/schema_test.bsl 租户 | 连进来的表的拦截器条件进它的 ON，根表的在 WHERE |
| sqlite: tenant() / moves the tenant conditions of earlier tables into the ON of a right join | 已移植 | sqlite/schema_test.bsl 租户 | 根表的条件挪进第一个 right join 的 ON；和 easy-query 不同：右表（保留的那一边）自己的条件放 WHERE（放 ON 滤不掉别的租户的右表行，测试里有反例） |
| sqlite: tenant() / inSchema puts every table (or the listed ones) under another schema | 已移植 | tests/tables_test.bsl 换 schema、换表名的 SQL |  |
| sqlite: tenant() / evaluates the tenant per statement and fills it on insert | 已移植 | 三个库的 exec_test.bsl 拦截器：租户 | Tenant 的 before_insert 填租户 |
| sqlite: tenant() / still refuses writes whose only condition is the tenant | 已移植 | 三个库的 exec_test.bsl 按条件写：没写 where 报 no_where_condition | 拦截器加的条件不算 where |

### `packages/test/test/stress.check.ts`（类型检查）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 重写 |  | TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法） |

### `packages/test/test/table.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| parseTableRequest / 读页码、条数、排序、总数、filter.、search.，其余原样留给使用方 | 已移植 | sqlite/schema_test.bsl 列表请求的解析 | query.parse_table_request(a, try query.query_pairs(a, 查询串))；其余参数 req.param("keyword") |
| parseTableRequest / 框架解析好的 query 对象也认；没写页码、条数时 1、10；也认 `amount desc` 的排序写法 | 已移植 | sqlite/schema_test.bsl 列表请求的解析 | 键值对的切片（框架解析好的照样传） |
| parseTableRequest / 页码、条数不对或条数超过上限时报错 | 已移植 | sqlite/schema_test.bsl 列表请求的解析 | error.bad_page / page_size_too_large / condition_not_json |
| sqlite: Queryable.table / 表头筛选按列的类型读值（数字列的 30）、关键字筛选是包含、排序按结果列；数出总数 | 已移植 | sqlite/schema_test.bsl 列表请求；pg / mysql 的 exec_test |  |
| sqlite: Queryable.table / 筛选、排序可以用导航带出的列（company）；带了 total 时不再数行数 | 已移植 | sqlite/schema_test.bsl 列表请求 |  |
| sqlite: Queryable.table / 只认结果里的列：不在结果里、或不能搜索的列报错，并列出能用哪些 | 已移植 | sqlite/schema_test.bsl 列表请求 | error.unknown_column / not_searchable / bad_value（错误是错误码，不带列的清单） |
| sqlite: Queryable.table / 没有 select 时结果列就是实体的列 | 已移植 | sqlite/schema_test.bsl 列表请求 |  |
| sqlite: Queryable.table / 条件树（FilterBar 的高级筛选）：all / any / not、between、in、contains、empty，字段只认结果列 | 已移植 | sqlite/schema_test.bsl 列表请求 | condition 的 JSON 读成 query.table_request.Cond |
| sqlite: Queryable.table / 日期时间列上只写了日期的区间按整天算，时区可以指定；查询栏的区间用 rangeOf | 已移植 | sqlite/schema_test.bsl 列表请求的区间 | 时区是固定偏移 req.day_offset_minutes（不按时区名）；rangeOf 没单独给（between 的条件树就是） |

### `packages/test/test/transaction-hooks.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: transaction hooks and lock / 钩子只能在事务里登记 | 已移植 |  | after_commit / after_rollback / lock 只在 Tx 上有：会话上调是编译错误 |
| sqlite: transaction hooks and lock / 保存点回滚：它登记的提交后的事丢掉、回滚后的事马上执行；成功的保存点并进外层 | 已移植 | sqlite/exec_test.bsl 事务 |  |
| sqlite: transaction hooks and lock / 提交后的钩子出错：数据已提交，错误抛给调用方；别的钩子照常执行 | 已移植 | sqlite/schema_test.bsl 提交以后的钩子出错 |  |
| sqlite: transaction hooks and lock / begin()：commit 后执行提交后的事，离开作用域自动回滚时执行回滚后的事 | 已移植 | sqlite/exec_test.bsl 事务 | var tx = try db.begin(.{}); defer tx.rollback(); |
| sqlite: transaction hooks and lock / lock()：SQLite 用一条把主键写回自己的 UPDATE 拿写锁，不经拦截器 | 已移植 | sqlite/exec_test.bsl 事务 | tx.lock(E, key) |

### `packages/test/test/tree.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: trees / toTree：按 id 与 parent 把行挂到父节点下；父节点不在结果里的是根；节点是 select 的形状 | 已移植 | sqlite/schema_test.bsl 挂成树；pg / mysql 的 exec_test.bsl | .to_tree(.id, .parent_id) 给 []query.TreeNode(Row) |
| sqlite: trees / 只查出一部分时，父节点不在结果里的行当作根；children 的名字可以换 | 已移植 | sqlite/schema_test.bsl 挂成树 | children 的名字是固定的（TreeNode 的字段） |
| sqlite: trees / 行里有环时报错，列出环上的编号 | 已移植 | sqlite/schema_test.bsl 挂成树 | 报 tree_cycle（不列编号） |
| sqlite: trees / descendantsOf：某个节点的全部下级（默认含它自己），之后照常 where、select、toTree | 已移植 | 三个库 | .descendants_of(.id, .parent_id, key)：递归 CTE 提到语句开头的 WITH |
| sqlite: trees / ancestorsOf：某个节点的全部上级（默认含它自己） | 已移植 | 三个库 | .ancestors_of(.id, .parent_id, key) |

### `packages/test/test/types.check.ts`（类型检查）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| (整个文件，没有 it / test 块) | 重写 |  | TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法） |

### `packages/test/test/union.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| 多态实体 / 建表：判别列与各子类型的列（表里都可空） | 已移植 | tests/variants_test.bsl 建表 | 字段是带标签的联合：col.embed(Method)；列名默认带变体的名字 |
| 多态实体 / 插入先选子类型；读出的行按判别列收窄 | 已移植 | tests/variants_test.bsl 多态的值对象 | 读出来直接 switch，写错变体的字段是编译错误；variant('card') 写 where(|p| => p.method == .card) |
| 多态实体 / 校验器按子类型检查 | 已移植 | tests/variants_test.bsl 多态的值对象 | 类型就是联合：缺字段、写别的变体的字段编译不过；库里认不得的标签报 unknown_variant |

### `packages/test/test/uuid.test.ts`（类型：Uuid）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| col.uuid / 读出：文字转小写，16 个字节（MySQL 的 BINARY(16)）转成标准写法；写入时检查格式 | 已移植 | basalt-sql-drive sql/row.bsl 的 parse_text | 列的类型是 std.core.bytes.Uuid（16 个字节，文本统一小写）：大写 / 不带横线的文本、16 个字节都认，别的报 bad_value；写入时值本来就是 Uuid，没有格式不对的 |
| col.uuid / uuidv7：版本与变体位正确，连续生成的严格递增 | 已移植 | basalt 的 std/core/bytes/uuid.bsl、std.crypto.UuidV7 | Uuid.v7_after（RFC 9562 的方法 2：同一毫秒、时钟回拨时 74 位计数加 1）；crypto.UuidV7{}.next(ms) |
| col.uuid / unsigned 只能用在数值列上 | 已移植 | 类型 | 没有 .unsigned()：无符号就是 u32 / u64 这些类型，文本列上写不出来 |
| col.uuid / eqts pull：uuid、uniqueidentifier 生成 col.uuid()，带 unsigned 的整数加 .unsigned()，MySQL 的 enum 生成原生枚举 | 不适合 |  | 反向生成实体（eqts pull）不做 |

### `packages/test/test/validators.test.ts`（校验）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| validators / 插入：必填、可省（自增、默认值、可空）、多余字段 | 已移植 | query/model/check_test.bsl 校验 | query.check：表单里写成 ?T 的没给就报 required（自增、版本、默认值、可空的不报）；多余字段是编译错误 |
| validators / 更新都可省；整行每列都要有 | 已移植 | query/model/check_test.bsl 校验 | query.check_patch：null 是没给；整行就是实体自己，少写字段是编译错误；整数、日期由类型管住 |
| validators / 长度、小数位、枚举、JSON 列的校验器、值对象 | 已移植 | query/model/check_test.bsl 校验 | 长度按字数、.digits(总位数, 小数位)、值对象里的写全 address.city；枚举、JSON 由类型管住；自己的规则写 .rule(schema…) |
| validators / 实现 Standard Schema：通过时 value 就是输入 | 不适合 |  | Standard Schema 是 JS 各校验库之间的约定；我们的规则直接接 std.core.schema |

### `packages/test/test/write-events.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: write events / 审计拦截器按 kind 拿到各自的字段 | 已移植 | 三个库的 exec_test.bsl 拦截器：after_write 拿到写了什么 |  |
| sqlite: write events / 声明 before 的拦截器拿到改之前的整行 | 已移植 | 三个库的 exec_test.bsl 拦截器：after_write 拿到改之前的整行 |  |

### `packages/test/test/write-regressions.test.ts`（核心）

| 用例 | 状态 | 我们的 | 备注 |
|---|---|---|---|
| sqlite: $onUpdate on rows read back / entity(row) 不把读出来的旧值写回去 | 已移植 | tests/columns_test.bsl 自己会写的列 |  |
| sqlite: $onUpdate on rows read back / entities(rows).batch() 也一样 | 已移植 | tests/columns_test.bsl 批量改 |  |
| sqlite: $onUpdate on rows read back / set 明确给的值照用 | 已移植 | tests/columns_test.bsl 自己会写的列 |  |
| sqlite: save with a relation not on the primary key / 父行只给主键时，子项的关联列从库里的行取 | 已移植 | tests/exec_test.bsl save_children | 实体是完整的结构体，给不出半行：只给主键的写成 save_children(E, key, .rel, rows)，不动父行 |
