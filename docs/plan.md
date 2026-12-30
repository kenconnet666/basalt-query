# basalt-query 计划

**现在的状态（2026-12-24）**：下面的表和逐日的记录是做过的事；要找“还差什么”看这一段。

- **Java 版 easy-query 的 2404 条用例对完了**（`docs/tests-java.md`，对应表 `tests/parity_java.jsonc`）：已核对 1854、不移植 315、暂缓 235，没有待核对的。
- **暂缓的 235 条不做了（用户 2026-12-24 定）**：只做 MySQL、PostgreSQL、SQLite 三个库，别的数据库的方言（SQL Server、达梦、HANA、DuckDB、
  Oracle、ClickHouse、人大金仓，约 190 条）不做；分库（45 条：几个库之间路由、归并）不做（分表做了：`query.by_mod` / `by_year` /
  `by_month` / `by_day`）；二级缓存不做。
- **写库以前的校验（2026-12-25）**：`query.check` / `query.check_patch`，列上加 `.digits(总位数, 小数位)`（建表也照写）、`.rule(…)`（design.md 第 5.1 节）——
  TS 版清单里标着“重写、意图保留”的四条 `validators`，三条做了，一条（Standard Schema）是 JS 的约定、不适合。
- **范围以内没有已知没做的了（2026-12-24 用户要“把 ORM 的做完”，把剩下的两处补上，并把下面几句过时的“没做”改掉）**：
  直达关系（path）的嵌套投影第一段接在父表不是主键的列上也行了（连回父表、每一列都对上，父行的键还是主键；复合键 12-23、
  每个父行取前几条 12-24 做的）；UNION 的成员不设上限了（成员放进分配器、一个连一个：会话上的查询用会话的分配器、写法不变，
  不在会话上的查询值写 `q1.union_all(a, q2)`——自己定的，同 `cte(a, 名字)`、`step(a, …)` 的约定；原来按值放、最多四个）。
  连表、连进来的查询、`in` 子查询、子查询直接读的源早一步不设上限了（用户 2026-12-24 定：查询值改成借用，设计文档
  第 5.3.00 节；原来十张表 / 四条 / 四个 / 四个）。查询值 55296 字节 → 4864 → 现在不到 2048。（改版本号的脚本 `tools/bump.py` 2026-12-24 做了：不带参数只看，给 `x.y.z` 或 `--major` / `--minor` / `--patch` 一次改全部成员。）

| 步 | 内容 | 状态 |
|---|---|---|
| 0 | 仓库、设计（分层、方言怎么分） | ✅（2026-12-20） |
| 1 | `Plan`（和方言无关的 SQL 语法树）和渲染器的骨架；SQLite 方言：`select … from … where … order by … limit`，参数收集 | ✅（2026-12-20）|
| 2 | 语言侧的口子：`#QueryExpr` + `translate`（basalt 仓库）；`from / where / select` 翻成 `Plan` | ✅（2026-12-20）|
| 3 | 实体和导航（`LEFT JOIN`）、`left join` / `join`、`group by`、聚合 | ✅（2026-12-20）|
| 4 | PostgreSQL、MySQL 方言（占位符、引号、分页、函数映射、能力表）；不够的写法编译错误 | ✅（2026-12-20）|
| 5 | 写入：`insert` / `update` / `delete`、`RETURNING` | ✅（2026-12-21；upsert 和按 LINQ 条件批量 delete 也做了；按条件批量 update 也做了） |
| 6 | 内存查询和真数据库的差分测试 | ✅（2026-12-21，`sqlite/postgres/mysql` 的 `diff_test.bsl`；发现的差异见下） |

- 2026-12-20：`MetaOf`（实体元数据）、`translate`（节点树 → Plan：列、导航 LEFT JOIN、LIKE、参数、orderby/分页，`query/sql/translate.bsl`）、PG 和 MySQL 的方言做了；下一步编译器那边把检查完的 query 序列化成这棵树（basalt 仓库 `selfhost/front/sema/query.bsl`）。
- 2026-12-20：LINQ 在 SQL 数据源上跑通（`query.Source(E)`：编译器把 from/where/orderby/select 翻成节点树，`run_query` 收，`sqlite.fetch` 跑，结果类型从 select 推）；迁移的文件解析、校验和、执行计划、`migrate.up/status`、SQLite 的 Migrator 做了（子包依赖名是 `migrate`，带点的包名没法当模块路径导入）。
- 2026-12-20：SQLite、PostgreSQL、MySQL 三个数据库的执行适配（`all` / `run` / `fetch`）都对着真数据库跑通了 LINQ 查询、参数、`take` / `skip`；`Query.take / skip`、字段名编译期检查（basalt 的 `query_sql.bsl`）做了。PG / MySQL 的迁移 Backend、`verify`、CI 还没做。
- 2026-12-20：迁移三个数据库的 Backend 都做了并对真库测过（SQLite：事务；PG：咨询锁 + 事务；MySQL：`GET_LOCK`、DDL 不回滚、失败留 success = false）；`migrate.split_statements`（MySQL 一次只收一条）；历史表名可配。`verify`、`basalt-migrate` 命令行、CI 后来都做了；还没做：`tools/bump.py`（发版本时改版本号的脚本）。
- CI 的卡点：测试要带 SQL 数据源改写的编译器（basalt master，2026-12-20 合进），而 basalt 只发布过种子（旧版）。做法二选一：basalt 发一个带它的种子 / 编译器包，或者 CI 里先取 basalt master 现编。要数据库的测试带 `db` 标签、连不上就跳过，CI 用 services 起 PG / MySQL。
- 2026-12-20：SQL 数据源里 has_many 的 `any(|p| => 条件)` / `count()` 做了（translate 的 exists / count 节点 → 相关子查询，SQLite 真库测过）。（many_to_many、显式 join、select 里的嵌套投影后来都做了）。
- 2026-12-20：`verify`（实体对照表结构，只读）做了：核心 `compare_columns` + 三个库各读自己的列清单（SQLite 的 PRAGMA、PG / MySQL 的 information_schema），真库测过。
- 2026-12-20：`migrate.load_dir`（读目录、方言覆盖、重复版本报错）和命令行 `cli/`（`basalt-migrate up|status --db <网址> --dir <目录>`；SQLite / PG / MySQL 都跑过，退出码 0 / 1 迁移有问题 / 2 用法 / 3 连不上或执行出错）。网址的主机只认 IP 和 localhost（`Address.parse` 不解析主机名）。
- 2026-12-21：驱动换到 basalt-sql-drive（三个驱动仓库和 basalt 的 std.db 并成一个仓库）；执行收成一份照统一契约（`sql.Conn`）写的泛型 `query.Adapter(C, 方言)`，三个适配包的 exec.bsl 从各一百四五十行变成一行一个转发；`Value` / `value_of` / `own_row` / `Pool` 挪到 `sql` 包。
- 2026-12-20：连接池 `query.Pool(C, O)`（2026-12-21 挪到 basalt-sql-drive 的 `sql.Pool`，`query.Pool` 是转出来的同一个）（固定上限、借 / 还 / 坏连接 discard、满了等，多线程测过，PG 真连接测过）；驱动的 index.bsl 里“连接池”不再算驱动自己的活。
- 2026-12-20：many_to_many 的 `any` / `count` 做了（从中间表出发连目标表的相关子查询，SQLite 真库测过）。
- 2026-12-20：SQL 数据源的显式 `join`（内连接；2026-12-22 起一个 `run_join` 收任意张、最多十张表，lambda 参数类型取各源的 `Entity`）做了，SQLite 真库测过；`left_join` / `right_join` / `cross_join` 到 SQL 源后来也做了（连接变量是 `?行`，design.md 的“读”一节）。
- 2026-12-20：实体元数据改回纯编译期常量（编译期能调函数指针了）；`run_query` / `run_join` 的树是 comptime 参数，里面跑不分配的 `check_tree`：字段名、关系名拼错、对一对多关系直接导航都是编译错误。完整的编译期翻译（translate 生成 Plan）还差编译期能用分配器（解释器不支持接口调用）。
- 2026-12-20：SQL 数据源的 `left join`（`run_left_join`，连接变量 `?Entity`，SQLite 真库测过；只能单独一个 join）。
- 2026-12-20：实体字段和查询参数能用 `Date` / `DateTime` / `Uuid`（std.core 的类型）：`Value` 多了三个变体，三个数据库适配都按各自的写法绑（SQLite 是 ISO 文本，PG / MySQL 走文本协议），读回来按 `parse` 解；三个库真库测过。
- 2026-12-20：SQL 数据源里 `join` / `left join` / `right join` 可以混着写：可空的变量用 `源.left()`（`Entity` 是 `?实体`）。
- 2026-12-20：嵌套投影做了（`.posts = from p in u.posts … select …`：主查询多选父键、一条 IN 子查询拼回；`query.Nested` 占位类型、`fetch_nested`、`sql.decode_keyed`；SQLite / PG / MySQL 真库测过）。
- 2026-12-20：SQL 数据源的聚合（`collect count / sum / min / max / avg / first`：`Query` 上同名方法改 `Tree.agg`，适配器 `scalar` / `fetch_one`）、一列的结果（`select p.name` 直接得到 `[]const u8`，`sql.decode` 认标量行类型）、`group … into g`（GROUP BY / HAVING，`g.key`、`g.count()`、`g.sum(|x| => …)`、`min` / `max` / `avg`；`GroupView` 只用来推类型）都做了，三个库真库测过。顺手修了 `translate` 里一处指着栈上临时数组返回的悬空切片。
- 2026-12-20：`group` 可以接一个 `join`（`GroupView2`，聚合的 lambda 收两个范围变量），SQLite 真库测过。
- 2026-12-20：嵌套投影也认多对多（子查询从中间表出发连目标表，外键列是中间表里的 through_from），三个库真库测过。
- 2026-12-20：整棵查询树在**编译期**翻成 Plan：`run_query` / `run_join` 在编译期跑 `translate_sym`，参数留 `Expr.param(i)` 占位，结果是常量的 `Select`；`Query.plan` 在运行时只填 `Select.bound`（参数）、`limit` / `offset`，聚合用 `apply_agg` 套在上面（`translate` 的聚合也走同一个函数）；渲染时 `.param(i)` 按下标取 `bound`。嵌套投影的子查询（父键是运行时的值）仍在运行时翻。要的编译器能力（编译期分配、接口值、`*const T` 物化）在 basalt 里做了（`run/comptime_alloc`）。三个数据库的测试数量和结果同改之前。
- 2026-12-21：写入做了（`query.write`：`insert_stmts` / `update_stmt` / `delete_stmt`，按实体元数据和值生成；`@Auto` 的字段 insert 不写、update 不改，主键定位；字段值走 `value_of`，类型钩子照常）；三个适配层有 `insert`（几行）/ `insert_one`（返回新主键：SQLite `last_insert_rowid`、MySQL `LAST_INSERT_ID`、PG `RETURNING`）/ `update` / `delete`（返回影响行数），对三个真库测过。语句缓存（三个驱动）、类型钩子、`left join` 加 `group` 的口径也是这天做的。
- 2026-12-21：upsert（`upsert`：SQLite / PG 是 `ON CONFLICT (主键) DO UPDATE SET c = excluded.c`，MySQL 是 `AS new ON DUPLICATE KEY UPDATE c = new.c`，`Dialect.conflict` 选风格；主键由调用的人给）和按条件批量删（`delete_where(a, conn, from … where … select …)`，只用查询的 where，有 join 报 `delete_needs_a_single_table`）做了，三个真库测过。
- 2026-12-21：按条件批量更新做了（`update_where(a, conn, E, .{ .字段 = 值 }, 查询)`：改的字段是匿名结构体、字段名对着实体编译期检查，条件取查询的 where，有 join 报 `update_needs_a_single_table`，返回改了几行），三个真库测过；写入这一块（insert / update / delete / upsert / 批量）到此做完。
- 2026-12-21：差分测试做了（同一份数据、同一条查询，一次对内存数组、一次对真数据库，逐字段规范化后比，三个库都一致：where 含 NULL、多键排序、join、left join、分组聚合和 HAVING）。它发现并修了 basalt 里的两个内存查询 bug：`left join … orderby` 的范围变量过了分界丢了“取字段遇 null 整个是 null”，以及展开两遍的 `orderby` 记录表建了两个（配上的行丢了）。**内存和 SQL 还有的已知差异**（语义没完全对齐，不是 bug，记在这里）：
  - 分组聚合的结果类型：内存里 `g.count()` 是 `usize`、`g.sum(f)` 是 `f` 的类型；SQL 里是 `i64` 和 `?i64`（没有行时 sum 是 NULL）。
  - `orderby` 的键是 `?T` 时：SQL 可以（NULL 排最前或最后看数据库：SQLite / MySQL 最前、PostgreSQL 最后）；内存里 `?T` 没有 `<`，是编译错误，要先 `where … != null` 或取值。
  - `left join` 的变量在 `orderby` 的键里：内存里不做空值传播（要写 `o?.id`），SQL 里照常。
  - SQL 对 `orderby` 键相同的几行不定先后；内存里是源的顺序。
  - 可空的列和值比 `!=`：SQL 里 NULL 那几行不算（`<>` 的规矩），内存里 `null != "x"` 是真（自己定的：照 SQL，easy-query-ts 的 `ne` 也是这样，另给 null 安全的写法）。要连空的一起：`p.m == null or p.m != "x"`，或者 `!nulls.same(p.m, "x")`。
  别的用随机生成的表达式比过（`tools/fuzz_expr.py`，2026-12-29：条件和取值各种套法一千三百多个，SQLite 和内存没有一处不一样）。它翻出来的两处：`starts_with(另一列)` 里的 `%`、`_`、`\` 没转义；SQLite 的 `LIKE` 不分 ASCII 大小写——`contains` / `starts_with` / `ends_with` 在 SQLite 上改用 `GLOB`（分大小写，前缀的还能用上普通索引）。
- 2026-12-21：行为属性做了（实体字段上的 `@SoftDelete`：delete 改成更新、读的各处自动过滤；`@Version`：乐观锁；`@InsertOnly` / `@Default` / `@OnUpdate`），`Meta` 记 `soft_delete` / `version` 的字段下标；SQLite / PostgreSQL / MySQL 真库测过。（`@Encrypted`、`@Scope`、单条查询里绕开软删除后来都做了）。
- 2026-12-21：`Query.with_deleted()`（回收站：绕开 @SoftDelete 的读侧过滤，`Tree.include_deleted`），三个真库测过。`@Scope`、`@Encrypted` 当时还没做（后来都做了：`@Scope` 下一条做了又换成拦截器，加密的列见 `run/crypt.bsl`、设计文档第 6 节）。
- 2026-12-21：查询里调用户的函数（体是一句 return 的，编译器内联成 SQL；设计文档 5.3 的可复用条件）。`@Scope` 做了（用户定：值挂在会话上、条件按列）：`@Scope(.{ .field, .key })` + `A.scoped(conn, 作用域)`，读（根表、联接、导航、子查询、嵌套投影）自动加条件，insert 填作用域的值，按主键 / 按条件的 update、delete 带条件；不带作用域报 `scope_missing`；不支持 upsert。SQLite / PostgreSQL / MySQL 真库测过。（`@Encrypted` 后来做了）。
- 2026-12-21：`@Scope` 去掉，换成拦截器（用户定，照 easy-query-ts；设计文档 5.3.1）：`query.Interceptor` 接口（filter、before_insert、before_update、delete_as、after_write、enabled、protected），
  内置 `Tenant`、`Touch`，`@SoftDelete` 也按拦截器开关（`"softDelete"`）；会话 `session(&conn, .{ .interceptors, .keys })`，开关在会话和语句上（`with_interceptors`、`no_interceptor`、`use_interceptor`），名字写错报 `unknown_interceptor`。
  Plan 在每个表引用处留占位、渲染时展开，没有拦截器时 SQL 不变。`@Encrypted` 也做了：AES-256-GCM（随机 nonce，存 `enc1:` + base64，附加数据是 表.列），密钥挂在会话上，只能直接选出来（当条件、排序报 `encrypted_column_in_sql`）。
  三个真库测过。`after_write` 带写了什么（明文的 Values）和改之前的整行（拦截器 `wants_before`）也做了。关系上的 `skip_interceptors`（沿一个导航关掉）也做了。
  事务（设计文档 5.6）：`db.begin(a, .{ .isolation, .read_only })` + `defer tx.rollback()`、`tx.savepoint()`、`after_commit` / `after_rollback`（拦截器里 `ev.after_commit`）、`tx.lock(E, key)`；
  驱动契约加了 `command`（控制语句走文本协议）。三个真库测过。
  `delete_where` / `update_where` 的查询没写 where 时报 `no_where_condition`，整张表要写 `.all()`；带 orderby / take / skip 时只动排在前面的几行
  （`主键 IN (SELECT k FROM (SELECT 主键 AS k … LIMIT n) x)`，三家都认；以前 take 被悄悄忽略、会动到所有符合条件的行）。
- 2026-12-21：查询里的 `??`（COALESCE）、`if (c) a else b`（CASE）、`%`、`s.trim()` / `trim_start` / `trim_end`、`s.len`（字节数）、`s.to_lower_ascii(a)` / `to_upper_ascii(a)`、
  `x.abs()`、`x.min(y)` / `x.max(y)`（LEAST / GREATEST）翻成 SQL（编译器 query_sql.bsl 出节点，Plan 加 CASE、`%`、函数白名单）；结果行里 `[]u8` 的字段也能读
  （驱动的 `sql.decode_owned`）。顺手修了 MySQL 驱动读负的整数会停下（二进制协议的有符号整数用 as 转、查范围）。三个真库测过。日期也做了：`d.year` / `month` / `day` / `hour` / `minute` / `second`、`d.add_days(n)`、`d.to_days()`（方言的 `func_sql` 模板）；负的整数字面量直接进 SQL。
  截取和拼接也做了（用户 2026-12-21 同意的写法）：`s[i..j]` / `s[i..]` 翻成按字符的 `substr`（只有 ASCII 时和内存一致），`fmt.alloc_print(a, $"…")` 翻成 `||` / `CONCAT`。
- 2026-12-21：嵌套投影每个父行最多 n 条：`.posts = (from p in u.posts orderby … select …).take(n)`，翻成子查询里 `ROW_NUMBER() OVER (PARTITION BY 外键 ORDER BY …)`、
  外面套派生表取 `rn <= n`（参照 easy-query-ts 的 per-parent limit、linq2db；三家都有窗口函数）。三个真库测过。
- 2026-12-21：窗口函数 `query.win`（query/funcs/win.bsl）：`row_number` / `rank` / `dense_rank` / `count` / `sum` / `avg` / `min` / `max` / `lag` / `lead` + `win.over().partition_by(…).order_by(…)`；
  编译器认这个模块的调用记进 `Tree.windows`，Plan 的 `Expr.window` 渲染成 `函数(值) OVER (…)`。三个真库测过。`first_value` / `last_value` 也有了（last_value 要整个分区写 `.rows(.unbounded_preceding, .unbounded_following)`）。框也做了：`.rows(.{ .preceding = 1 }, .current_row)` / `.range(…)`，边界 unbounded_preceding / preceding = n / current_row / following = n / unbounded_following（n 是字面量）。查询值当数据源也做了（见下）。只在一张表上关也做了：数据源上写 `users.skipping("softDelete")`（from 和 join 的源都行，可以连着写）。（列加密上的 like 后来做了：`.searchable()`）。
- 2026-12-21：`insert_returning(a, conn, E, row) !E`（会话上也有）：插一行、按主键读回整行（自增主键、库里的默认值、`@Default` 的值，加密的列解密）。三家都按主键再读一次（PG 的主键本来就用 RETURNING 拿），写法一样。三个真库测过。
- 关系上固定的条件（做完，对照 relation filters / Java 版导航的 extraFilter）：`query.many(Post, .{ .to = .user_id, .where = published_post })`，条件是一句 return 的函数；
  编译器从 Schema 的写法里找到它、第一次用到这个关系时内联成节点（专用的范围变量，32 起）记进 Tree.rel_filters；运行时一对多的 any / count / 嵌套投影并进子查询的条件，
  多对一的进 JOIN 的 ON（不满足时导航是空的，主表的行还在）。直达关系（`query.path`）路上各段自己的条件也算（2026-12-23）：
  `query.path(Post, query.via(.users, .shown))` 里 shown 带着条件，any / count / 嵌套投影并进那一段，段段多对一的进那一段的 ON；编译器第一次用到直达关系时顺着各段把条件记下。
- 2026-12-21：空值过滤（做完）——不加新的接口，照写条件：`.where(|u| => name == null or u.name == name)`；计划时（Query.plan）只看参数的条件
  （`参数 == null` / `!= null`、bool 的参数）按这次的值折成 TRUE / FALSE、化简 and / or / not，整个是 TRUE 时不写 WHERE（plan.bsl 的 fold_params，用例 sqlite/chain_test）。
- 2026-12-21 起：**实体改成构建链（第 ④ 步，用户定）**——不用注解；映射（表名、列名、命名规则）写在实体的链上，`query.Schema` 只描述关系图；
  字段引用用枚举字面量（`.to = .user_id`）。写法见 design.md 第 5.1、5.2 节，端到端的用例 `sqlite/schema_test.bsl`。
  - 4a（做完）编译器：`#Struct` 带字段 / 类型的属性、`#attr_set(.{ … }, 已有的)`、编译期参数可以是一串调用（解释器算）——构建链在编译期落成现有的属性。
  - 4b（做完）`query/model/`：entity.bsl（`table(…).columns(.as_is / .upper_snake / .camel).indexes(…)`）、col.bsl（`col.bigint()…` 的入口）；
    plan 构造表达式的 col / int / text 改名 col_ref / int_lit / text_lit；表名改成编译期拼字符串。
  - 4c（做完）关系图：schema.bsl（`query.Schema`、`one` / `many` / `many_to_many` / `one_of_many`、`keys`）；关系图作类型参数一路带着
    （`SessionOf(App)` → `From(Src(App, E, …))` → `MetaIn(App, E)`），会话 `sqlite.session(App, a, &conn)`；编译器从数据源的 `Schema` 按常量找关系的目标。
    编译器为它补的：枚举字面量（同 Zig）、只在编译期有的常量在用处折成值、签名只有编译期类型的函数不生成（体里能放编译期的值、不报逃逸）、
    `#Struct` 造的类型叫第一个别名、类型位置上的 `A.SessionOf(App)` 和套着的类型函数的别名、comptime 块里的编译期变量。
  - 4e（三个库的测试做完）sqlite / postgres / mysql 的 exec / diff / chain 测试里带 @Table 的实体都换成构建链，每个文件一个 `App = query.Schema(…)`、会话 `session(App, …)`；
    派生表（查询当数据源）也带着关系图（`Query(G, R, E)`），不经会话的源 `query.SourceIn(App, E)`；可空的列不写就是 null。
    还剩：query 包里单测属性层的 meta_test / relations_test / translate_test 仍是手写结构体 + relations（测的就是底下那层）；视图当时没动（2026-12-24 改成了 query.view）。
    NoSchema 和 relations 的旧写法先留着（手写结构体还能用），以后定要不要去掉。
  - 4d（做完会话上的）字段 / 关系名改成枚举参数：`.only(&.{ .name })`、`.to_map(.id)`、`.update_json(.prefs, …)`（`query.Field(E)`）、
    `db.save(P, p, .comments, …)`、`db.remove(E, k, &.{.comments})`（`query.RelName(App, E)`）。还剩：索引的列（`Index.columns` 还是字符串）、
    编译器给 `#Enum` 造的成员带上字段的位置（悬停、跳到字段）。
    编译器的毛病（记着）：参数的类型解析出错时（比如类型函数里数组长度少写 comptime）只在实参上报 S006，真正的错被回滚掉了。
  - 以后：生成的字段带上构建链里那一项的位置（LSP 跳转、悬停）、匿名字面量项的文档注释；关系的 LSP 跳转现在指到 Schema 的那一项的常量（整个图），要细到那一项。
- 2026-12-21：查询改成链式（用户定：去掉 `from … select`，改成 easy-query-ts 式的链，方案 B：编译器翻译调用链）。① 编译器把 SQL 数据源上的子句链
  （where / order_by / then_by / join / left_join / right_join / cross_join / group_by / select）拼成查询、照旧翻成节点树，lambda 里关系上的链是嵌套投影、
  别的源上的是子查询，`(….select(…)).where(…)` 是派生表；ORM 加 `db.from(E)`（带会话的源）、分组以后的 `Grouped`、Bound 上的运行时修饰。
  ② 三个包的执行测试（约 800 条查询）用脚本改成链，三个真库全过。差分测试里内存那一半当时还没做（后来 std.seq 补齐以后做了：三个库的 `diff_test.bsl`；实体的构建链也是后来做的）。
- 2026-12-21：接口重构（用户定的，对照 easy-query-ts 的 db 和 Java 的 client）：会话拿着分配器（`sqlite.session(a, &conn)`）；读的出口在 `db.query(q)` 上
  （to_list / first / single / count / page / to_map / to_sql……）；写实体是 `db.insert(E)` / `db.update(E)` / `db.delete(E)` 的构建器 + `execute()`
  （values / value / on_conflict / return_id / return_entity；entity / entities / only / ignore_version；hard；每个都有拦截器的开关和 expect_rows）；
  按条件写是 `db.query(q).update()` / `.set(…)` / `.delete()` / `.hard_delete()` / `.update_json(…)`，按条件删也认 @SoftDelete 了（原来是真删）。
  去掉了适配包里的自由函数。`Query(R, E)` 的第二个参数改成根实体（`Q.Target`），按条件写从它拿实体的类型。
  编译器顺手修了：类型里的类型函数在类型的位置上用不了（Session.query 返回 Bound(Q)）。下一步：实体声明改成 TS 式的构建链（不用注解）。
- 2026-12-21：值对象（`@Embed`、`@Embed(.{ .prefix })`）：元数据把它展开成 `字段.子字段` 的列（前缀默认 `字段_`），读写、建表、查询（`c.home.city`、
  条件、排序、投影）、编译期校验都认；可空的值对象（`?Address`）每列都是 NULL 时读回 null；整个实体的 select 由编译器把值对象拆成各列；单独用整个值对象
  （比较、单独选）是编译错误。编译器为此放开了编译期代码里的 `++`（属性里的前缀拼列名）。三个真库测过。按条件只改几个子字段（2026-12-23）：
  `.set(.{ .home = .{ .zip = "75002" } })` 写了哪几个子字段改哪几个（子字段名写错是编译错误），存法（JSON、二进制）照值对象声明的写——原来给的不是声明的那个类型时存法丢了，JSON 的子字段写不进去。
  值对象里的值对象也做了（2026-12-23，design.md）：里层的字段写 `@Embed`，元数据、建表、读回、写入、列表请求、编译期校验都接着往里展开，套几层都行；
  编译器 17f5f73a 起：整行的 select 把里层的也拆成列，投影里经过可空的值对象取字段照 `?.` 推类型（原来 `select(|c| => c.work.city)` 是编译错误）。三个真库测过。
- 2026-12-21：类型映射查漏：distinct 类型的列（const Meters = distinct f64）读写、建表、当条件；二进制列（@Column(.{ .store = .bytes })）
  带 0 字节往返——sql.Value 加 bytes（SQLite 绑 BLOB、PG 写成 \x 十六进制并按 RowDescription 的类型解回字节、MySQL 原样），查询里和值比较也按二进制送；
  小整数、无符号、f32、可空的 distinct 一起测过。
- 2026-12-21：宽类型一直做到能放进库里的上限：u64 全范围、i128 / u128、到 256 位的 iN / uN（PG NUMERIC、MySQL BIGINT UNSIGNED / DECIMAL、SQLite 补零的文本），
  f16 / bf16 / f80 / f128（f80 / f128 精确：PG NUMERIC、别家存文本）；映射表和取舍在驱动仓库 docs/design.md 第 3 节。顺带补了 std（parse_float 认四种宽浮点和
  Infinity / NaN）、运行时（f80 ↔ f128 的 __extendxftf2 / __trunctfxf2）、编译器（f64 / f128 → bf16 不调库函数，先向奇数舍入到 f32）。
- 2026-12-21：建表补生成列和索引：`@Generated(.{ .sql = "qty * price" })`（GENERATED ALWAYS AS (…) STORED；insert / update / upsert 不写它）、
  实体上的 `pub const indexes = [_]query.Index{ .{ .name, .columns / .expressions, .unique, .where } }`（CREATE [UNIQUE] INDEX，表达式写成 ((…))，
  部分索引 MySQL 报 partial_index_unsupported——先渲染完所有语句再执行，不建半截）。三个真库测过。
- 2026-12-21：出口方法补齐、改名（用户：fetch / scalar / fetch_one 的叫法别扭；对照 LINQ、easy-query java / ts）：`to_list`（原 fetch）、`first`（取一行，原 fetch_one）/ `first_or_error`、
  `single`（0 行 no_rows、多于一行 many_rows；聚合的查询照原样跑）、`find` / `find_or_error`（按主键，带拦截器的条件）、`count` / `any` / `sum` / `min` / `max` / `avg`（直接给值，原 scalar(q.count())）、
  `to_map(…, "字段")`（HashMap）、`to_sql`（只渲染不执行）；会话上同名。关系上的 `all(条件)`、`to_tree`、`to_set`（2026-12-23）后来都做了；`none` 写 `!any(条件)`。三个真库测过。
- 2026-12-21：按实体建表 / 删表（code-first：`create_table(a, conn, E)` / `drop_table`，query/ddl/ddl.bsl）：列的类型按字段的类型定（Dialect.type_name），
  可空的字段可以是 NULL、别的 NOT NULL，`@Pk @Auto` 是各家的自增主键（Dialect.auto_pk），多列主键写 PRIMARY KEY (…)，`@Column(.{ .length, .unique })`，
  JSON 列、加密的列、枚举、十进制、日期时间、UUID 都有对应的类型。顺手修了 MySQL 驱动：DateTime 参数写成不带时区的 UTC（DATETIME 不认 Z）。
  （同步、索引、外键、注释、生成列、库里的默认值、@Embed 后来都做了，见 `query/ddl/`）。三个真库测过。
- 2026-12-21：视图（对照 easy-query 的 defineView）：`@View` 的结构体 + 体是一句 return 的函数 `fn post_card(p: Post) PostCard { return .{ … }; }`，
  select 里 `post_card(p)`（整个 select、嵌套投影里、另一个对象里）——编译器内联、展开成各列，ORM 的解码按 @View 的字段读回。
  三个真库测过。**2026-12-24 改了（用户定）**：视图写成交给 ORM 的 lambda——`query.view(App, Post, |p| => .{ … })`，
  里面导航、关系上的聚合、嵌套的列表、别的视图都能写，顶层和函数里都能声明，`select(视图)` / `视图(行)` 两种用法；
  `@View` 和函数的写法去掉（函数返回一行会报错并提示）。设计文档第 5.3.0 节，用例 exec_test 的“视图（query.view）”。
- 2026-12-21：按条件改（update_where / update_set）也把改之前的整行交给 wants_before 的拦截器：同一个事务里先按同一个条件读，
  拦截器的条件按改的语句展开（`Select.as_kind`），读到的就是要改的那些行。拦截器的过滤补了测试：根表、导航连进来的表（条件进 ON）、
  关系上的 count、嵌套投影都带上。（按条件删、改时把动到的行读回来后来做了：`delete_returning` / `update_returning` / `set_returning`）。三个真库测过。
- 2026-12-21：include（整行带上关联的行）：`select .{ .user = u, .company = u.company, .posts = from p in u.posts select p }`——编译器把整个实体展开成它的每一列，
  ORM 用自己的行解码（`query/run/decode.bsl`：同驱动的 decode_owned，再认实体：标了 @Table 的结构体按字段接着读，`?实体` 看主键是 NULL 就是 null；
  JSON 列的类型是普通结构体，照旧一列）。三个真库测过。
- 2026-12-21：多列的分组键（`group p by .{ .u = …, .big = … } into g`、`g.key.u`；Tree.group_keys）；`query.grouping.rollup / cube`（键的每一列可空；
  PG ROLLUP / CUBE、MySQL WITH ROLLUP、MySQL 的 CUBE 和 SQLite 报不支持；Dialect.grouping）。数、布尔的字面量改成直接写进 SQL（`Expr.lit`；原来当参数，
  GROUP BY 和 SELECT 里同一个式子占位符不同，PG / MySQL 认不出是一个）。三个真库测过。
- 2026-12-21：JSON 列里数组的元素 `p.settings.tags[0]`（下标是字面量；JSON 路径里全是数字的段写成 `[n]`），select / where 都能用；
  select 里 JSON 数组的 `count()` / `any(…)` 也换替身（原来只在 where 里能用）。三个真库测过。没有这个元素时是 NULL（结果字段写 ?T 才接得住）。
- 2026-12-21：查询里的 `x as T`（`cast_int` / `cast_float` / `cast_text` / `cast_decimal`，各方言的 CAST 模板）、文字模板 `$"用户 {u.name}，{u.age} 岁"`（concat + cast_text）；
  nullif 写成 `if (u.age == 30) null else u.age`（CASE），带 NULL 的 greatest / least 写明 `??`，不以 … 开头写 `!s.starts_with(…)`。三个真库测过。
- 2026-12-21：stream 读完（deinit）时报给 on_execute（SQL、参数、读了几行、从开始到读完的时间；事务里也一样）；聚合和 take / skip 一起报 `aggregate_with_limit`
  （原来悄悄丢掉 take、数的是全部；要的话先当源再聚合）；`x in 子查询` 的子查询选了整行 / 几列是编译错误（原来到运行时 prepare 失败）。三个真库测过。
- 2026-12-21：十进制列（d64 / d128）：驱动的 `Value.dec` 按文本送，PG numeric、MySQL DECIMAL 读回精确（0.10 + 0.20 的 SUM 是 0.30、`e.amount * 2`、`+ 1.05` 都精确）；
  SQLite 没有十进制：建成 numeric 的列按 REAL 存、比，往返和比较对，算式和求和不精确（文档写明；要精确存文本、别在 SQL 里算）。
  64 位整数（i64）原样往返（2^53 + 1）。顺手 std 的 JSON 认十进制（按数的文本原样读写），ORM 的 JSON 列里也能放十进制。三个真库测过。
- 2026-12-21：`session.update_ignoring_version(a, E, row)`：按主键改、不管 @Version（不带版本条件、版本列不动；WriteCtx.ignore_version）。
  @Version 补了测试：批量改每行带旧版本、加密的列照常加密，拿着旧版本改到 0 行；表达式改（update_set）不换版本；删除带版本条件，逻辑删除顺带换版本。三个真库测过。
- 2026-12-21：枚举列：存成员名的文本（驱动的 `value_of`），读回时按名字找成员、库里是不认识的值报 `bad_value`（不悄悄当成哪个成员）；可空的也行。
  查询里 `d.status == .published` 的枚举字面量编译器翻成名字的文本，和变量比走参数。写入是类型保证的（basalt 里造不出不在枚举里的值）。三个真库测过。
- 2026-12-21：`@Encrypted(.{ .deterministic = true })`：nonce = HMAC-SHA256(密钥, 表.列 ‖ 0 ‖ 明文) 的前 12 字节（合成 IV 的思路），同一个值总是同一个密文——
  这一列能在 `==` / `!=` 里和值（参数、字面量）比：translate 把值那边包成 `Expr.seal`，渲染时按会话的密钥加密（`Select.keys`）；和别的列、算式比、排序照旧报 encrypted_column_in_sql。
  随机 nonce 的（默认）照旧不能当条件。代价是看得出两行的值是不是一样（文档写明）。三个真库测过。
- 2026-12-21：多对多补了测试：经过中间表的 any / 没有（`!any`）/ count、嵌套投影和 `first()`、反过来（角色 → 用户）；复合外键的 count / any 每一列都对上。
  顺手修了两层嵌套投影的拼装：子行是一列（`select u.name`）时 `has_nested_field` 不是编译期分开的，递归的那份照样实例化、编不过。复合外键的嵌套投影 2026-12-23 做了（见下）。三个真库测过。
- 2026-12-21：`session.remove(a, E, key, &.{"comments"})`：删一行和它拥有的子行（列的一对多关系先按外键删，@SoftDelete 照常逻辑删除），行不在给 false，自己开事务。
  save 一棵（多对一的目标先存、父行和第一层、再用带回的主键存第二层）在一个事务里组合现有的 insert_returning / save 就行，补了测试；`save` 的 `.removed = .unlink` 要外键可空（编译错误，不替你猜）。
  顺手修了两个：没有 RETURNING 的库（MySQL）insert_returning 主键不是 @Auto 时拿驱动的 last_insert_id（是 0）读回，改成用写进去的主键；
  MySQL 驱动握手开 CLIENT_FOUND_ROWS（UPDATE 的影响行数按对上的行算，同 PG / SQLite、Connector/J 的默认），原来值没变的 UPDATE 给 0、save 以为不在又插一次。三个真库测过。
- 2026-12-21：并发的测试（PG、MySQL）：三个线程各开一条连接，事务里 `tx.lock(E, 1)` 再读再写回 age + 1，结果正好加 3（锁让它们排队）；没有的行 lock 给 false。
  SQLite 是内存库、一个连接，不做这一条。
- 2026-12-21：CTE：`try q.cte(a, "big")` 起名（当源、join 进来时写成名字，定义提到 `WITH big(列…) AS (…)`），建的时候就计划好，所以能一层层建在别的 CTE 上；
  `const seq = try query.recursive(a, "seq", 锚点); try seq.step(a, seq.where(…).select(…));` 是 `WITH RECURSIVE`（2026-12-24 改成两步）（UNION ALL），也能和实体 join。顶层 SELECT 收 from / join / 派生表 / UNION 里用到的 CTE、
  按依赖排、同名只写一次（UPDATE / DELETE 的条件里还不认）。查询 / CTE 当源也能 group（GroupSrc 带着 sub）。顺手：两层的派生表（查询的查询）原来会丢掉里面那一层，现在报
  nested_derived_needs_cte（让先起名）。三个真库测过。
- 2026-12-21：`update_set(a, conn, E, from u in users where … select .{ .age = u.age + 1, .name = "x" })`（会话上也有）：按条件改、值是表达式——select 的字段名是要改的字段，
  值翻成 SET 的表达式（这张表自己的列、参数、函数）；拦截器补的值接在后面，加密的列不能这样改。expectRows 在 basalt 里是 `if (n != 1) return error…`，事务的 defer rollback 兜住（补了测试）。三个真库测过。
- 2026-12-21：显式连接补齐：三张表、条件在连进来的表上再数 / 分页；连进来的表上的导航（编译器记下 join 变量的源，select 里的替身共用 `src_of`）；
  自连接（同一个实体连两次，列由 select 起名）；连一条查询（`left join s in stats on …`：派生表，`Query.left()` 给 `LeftQuery`，`join_subs` 在 plan 时换表）。三个真库测过。
- 2026-12-21：`one_of_many(Post, .{ .to, .order_by, .descending })`：一对多里排序取第一行当一对一读（LEFT JOIN，ON 里“主键 = 排序取第一行的主键”的标量子查询），select / where 都能用；
  顺手修了导航的连接条件：没写 from（has_one）时用基的主键（原来 ON 里没有关联条件）。QUALIFY（窗口函数的结果放进派生表再过滤、数、分页）补了测试；
  `(查询).take(2)` 这种查询上的方法的结果也能当源（编译器的 is_source_expr）。三个真库测过。
- 2026-12-21：关系上的 `all(|p| => …)`（NOT EXISTS … AND NOT）、`count_distinct(|p| => …)`（COUNT(DISTINCT …)）；标量子查询 `(from p in u.posts orderby … select 值).first()` / `.at(i)`
  （`Tree.scalars`，`(SELECT 值 … ORDER BY … LIMIT 1 OFFSET i)`，select / where 都能用，i 是字面量）。translate 里 any / count / 聚合 / 标量子查询共用 `related`。三个真库测过。
- 2026-12-21：`q.any()`（scalar 取 bool）：`SELECT COUNT(*) > 0 FROM (原查询 LIMIT 1) x`，碰到第一行就停；`skip` 算数（skip 10 以后还有没有），take(0) 是 false。
  复用基查询（同一个查询值数一数、当源再加条件和导航、整行读、any）互不影响——查询是值，本来就不共享状态，补了三个真库的测试。
- 2026-12-21：两层的嵌套投影（用户 → 帖子（带作者的导航）→ 评论）：一层一条 `IN` 子查询；有下一层的子查询多选子行自己的主键（驱动加 `decode_keyed2_owned`），
  `fetch_nested` 改成按类型递归的 `attach`；`Nested(R, E)` 带上子行的实体；`plan_nested` 的基可以是外一层嵌套投影的变量（`var_meta`）。三个真库测过。
- 2026-12-21：select 里的多对一导航（`u.company.name`，LEFT JOIN，`?T`）、关系上的聚合（`u.posts.count()` / `count(|p| => …)` / `sum` / `min` / `max` / `avg`，标量子查询）、
  套着的对象（`.stats = .{ … }` 拆成列，驱动的 `sql.decode` 按新内建 `#is_anon` 拼回）：编译器在 lambda 里换成只为推类型的替身（`Shapes` 的 `nav_of` / `sum_of`……），ORM 加 `rel_agg` 节点。
  原来这些在 select 里都只报一个“推不出类型”。三个真库测过（easy-query-ts 的 selects nullable navigations, aggregates and nested objects）。
- 2026-12-21：嵌套投影的 where / orderby / select 读外层的行（`from p in u.posts where p.title == u.name`）原来到运行时才 prepare 失败，编译器改成编译错误（S002，指在外层的变量上；
  对照 easy-query-ts 的 rejects outer navigations inside toList filters）。顺手：实参本身报过错时泛型调用不再跟一个“推不出类型”（S026）。
- 2026-12-21：查询计划：`explain(a, conn, q)`（会话上也有）给一行一行的文字；方言的 `explain` 前缀和读哪一列（SQLite `EXPLAIN QUERY PLAN` 读 detail、
  PG `EXPLAIN`、MySQL `EXPLAIN FORMAT=TREE`：8.0.16 起），不支持的方言报 explain_unsupported。三个真库测过。顺手：查询里的浮点字面量（`p.amount > 1.0`）编译器当 f64 参数（原来推不出类型）。
- 2026-12-21：分页带总行数：`page(a, conn, q, index, size)`（会话上也有；对照 easy-query 的 toPageResult，index 从 1 数）给 `Page(Row){ total, rows }`：
  总数另发一条 COUNT(*)（去掉排序、take / skip、锁；分组、去重、UNION 的包成派生表再数），超出最后一页不再查；聚合查询不能分页。三个真库测过。
- 2026-12-21：原生 SQL：`sql_query(a, conn, "… where id in (?) and name <> ?", .{ ids, "x" }, Row)` / `sql_exec`（render.raw）：? 依次换成方言的占位符，
  切片展开成 ?, ?, …（空的报 empty_list），`query.Ident{ .name }` 写成加引号的标识符，单引号字符串里的 ? 不算，个数对不上报 placeholder_count。三个真库测过。
  （顺手发现：exec.bsl 里泛型参数 `$A` 悄悄盖住了模块里的 `A`，报错指在别处——编译器改了：泛型参数和模块里的名字重名同普通参数一样报 S003。）
- 2026-12-21：执行钩子：拦截器加默认方法 `on_execute(ev: *const ExecEvent)`（SQL、参数、改了几行 / 读了几行、用了多少纳秒、出错了是什么；对照 easy-query-ts 的 onExecute），
  会话上的 fetch 和各种写都报（自己定的：挂在已有的拦截器上，不另起一套回调）。没报的：insert_one / insert_returning 的主键、读回整行，stream，嵌套投影。SQLite 测过。
- 2026-12-21：`stream(a, conn, q)`（会话上也有）：一行一行读（驱动的游标是流式的），`var rows = try stream(…); defer rows.deinit(); while (try rows.next()) |r| …`；
  解码同 fetch（解密、JSON 列），包装每一行现做（指着游标，不放进按值返回的结构体）。嵌套投影不行（编译错误）。三个真库测过。
- 2026-12-21：两个 from（cross join，每一对，条件写在 where 里）：编译器当 ON 恒真的内连接（拦截器的条件照常进 ON），库不用改。三个真库测过。
- 2026-12-21：`x in 子查询`（子查询存在变量里或者直接写在 in 后面；not in；能再聚合）：编译器把子查询收起来、`run_query(…, f, &.{ q.as_sub(), … })`
  多给一个参数（默认空的，没用到时调用不变），Query 记着最多 4 个；plan 时成 `Select.subs`，渲染 `IN (SELECT …)` 时里面的参数取子查询自己的。
  不能用外层的范围变量（相关子查询照旧写 any / count）；和 group 一起还不行。三个真库测过。
- 2026-12-21：`q1.union_all(q2)` / `q1.union_distinct(q2)`（union 是 basalt 的关键字）：两条查询选的行类型一样（编译期查），Query 记着各个成员的计划（当时最多 4 个，2026-12-24 起不设上限）
  （SubPlan：编译期的计划、自己的参数），渲染时接 ` UNION [ALL] `、成员里的参数取成员自己的；成员有 orderby / take / skip / 聚合报 union_member_ordered，
  UNION 以后再筛、再选、总数 / 聚合 / 翻页都算上后面接的（整个 UNION 当派生表）；不在会话上的查询值要当源先起名字（`.cte("u")`）。三个真库测过。
- 2026-12-21：修了 MySQL 上 contains / starts_with / ends_with 的 `ESCAPE '\'`：MySQL 的字符串里反斜杠本身是转义（默认的 sql_mode），`'\'` 没有结束，
  语句准备就失败（以前 MySQL 没测过 contains）；方言加了 `like_escape`，MySQL 写 `'\\'`。不分大小写地找写 `p.name.to_lower_ascii(a).contains("bob")`（lower(…) LIKE）。
- 2026-12-21：查询里的 `x in ids`（运行时的切片）/ `not in` / `x in [lo..hi)`（区间翻成比较）：驱动包的 `sql.Value` 加了 `.many`（不拷，指着调用的人的切片，
  按元素类型转成 Value），渲染 IN 时展开成一个个占位符（编译期翻好的计划不知道有几个），展开以后是空的写常量条件。驱动不收 `.many`。三个真库测过。
- 2026-12-21：`update_only(a, conn, E, row, &.{"note"})`（会话上也有）：按主键只改给的字段（编译期查字段名；@Version / @OnUpdate 照常）；
  按条件改、删的条件里可以有导航 / join 了：连表放进 `主键 IN (SELECT … 连表 … WHERE …)` 的子查询（以前报 update_needs_a_single_table）。三个真库测过。
- 2026-12-21：JSON 列 `@Column(.{ .store = .json }) settings: Settings`：写入时用 std.core.json 写成文本（可空的 null 是 NULL），读出时解析成字段的类型——
  照加密列的路子：选的列带 `json` 标记，读结果的包装游标（crypt.bsl 的 Decrypting，现在管解密和 JSON）遇到驱动读不了的结构体 / 切片就读文本再解析；
  只选一个 JSON 列时行类型本身是结构体，按一列读。读的路一律经包装（以前没有加密列时直接交给驱动，结构体类型的列编译不过）。
  三个真库测过（PG 的 jsonb、MySQL 的 json）。
  UPDATE 里改 JSON 的一部分也做了：`update_json(a, conn, E, "settings", &.{ JsonEdit.set(a, &.{"level"}, 7), JsonEdit.append(…), JsonEdit.remove(…) }, 查询)`，
  一条 UPDATE、编辑一层层套在列上（SQLite json_set / json_remove / json_insert '$.t[#]'，PG jsonb_set / #- / jsonb_insert，MySQL JSON_SET / JSON_REMOVE / JSON_ARRAY_APPEND）；
  值走参数（JSON 文本），路径直接写进 SQL、只认字母数字下划线。`JsonEdit.merge(a, path, 对象)`：合并（SQLite json_patch、MySQL JSON_MERGE_PATCH、
  PG `||`；嵌套的对象前两家递归合并、PG 只合并一层，路径上的对象取出来合并再写回去）。
  查询里取 JSON 里的字段也做了：`where p.settings.level >= n`、`select p.settings.theme`——编译器给字段节点带上叶子的类型（文本 / 整数 / 浮点 / 布尔），
  翻成 SQLite `json_extract`、PG `CAST(col #>> '{a}' AS BIGINT)`、MySQL `CAST(JSON_EXTRACT(…) AS SIGNED)` / `JSON_UNQUOTE(…)`。
  按 JSON 数组的元素过滤也做了（jsonSome）：`o.body.items.any(|i| => i.sku == "A1")` / `.count()`，数组的元素当表（SQLite json_each、PG jsonb_array_elements、
  MySQL JSON_TABLE，元素都在 value 列），lambda 的参数绑到元素上（类型是数组的元素类型，i.qty 按整数比）。三个真库测过。
- 2026-12-21：只在一张表上关拦截器：`源.skipping("name")`（Src 多一个编译期的参数记着名字表，Tree 的每个范围变量带着自己的，翻译时根表和 join 的表各用各的）；
  编译器让 from / join 后面能写 `源.skipping(…)`。SQLite 测过（软删除的根表、join 的表各自关）。
- 2026-12-21：`Query.distinct_rows()`（SELECT DISTINCT；`distinct` 是 basalt 的关键字）、去重以后再聚合走派生表（`SELECT COUNT(*) / SUM(x.c0) FROM (SELECT DISTINCT …) x`）；
  `Query.for_share()`（FOR SHARE，PG / MySQL；SQLite 报 unsupported）。三个真库测过。
  ROLLUP / CUBE 当时先没做（小计行的分组键是 NULL，`g.key` 的类型要跟着变成可空）；后来做了：`query.grouping.rollup / cube`（键的每一列可空；
  PostgreSQL 都有、MySQL 只有 WITH ROLLUP、SQLite 报不支持）。
- 2026-12-21：空值也能比的相等 `query.nulls.same(a, b)`（自己定的：不改 `==` 的意思，`==` 照旧翻成 `=` 能用索引）：内存里 null 和 null 相等，
  SQL：SQLite `IS`、PG `IS NOT DISTINCT FROM`、MySQL `<=>`。三个真库测过。
- 2026-12-21：日期截断 `query.dates`（query/funcs/dates.bsl）：`dates.trunc(dt, .month)`（DateTime）、`dates.trunc_date(d, .week)`（Date），单位 year / quarter / month / week（星期一起）/ day / hour；
  内存里照常算，查询里编译器认这个模块翻成方言的模板（PG date_trunc、SQLite strftime / date、MySQL MAKEDATE / DATE_SUB / WEEKDAY）。三个真库测过，和内存里算的一样。
- 2026-12-21：读的时候锁行：`Query.for_update()` / `for_update_nowait()` / `for_update_skip_locked()`（PG / MySQL；SQLite 没有行锁，报 unsupported）。
  顺手修了 MySQL 只有 skip 没有 take 时补的 `LIMIT -1` 不认（方言的 `no_limit`，MySQL 用 18446744073709551615）。PG / MySQL 两个连接测过 SKIP LOCKED、NOWAIT。
- 2026-12-21：`update_many(a, conn, E, rows)`（会话上也有）：按主键批量改，要写的列一样的行合成一条 `UPDATE … SET c = CASE pk WHEN ? THEN ? … ELSE c END … WHERE pk IN (…)`，
  太大按方言的参数上限拆；有 @Version、多列主键的一行一条。Plan 加了 `Expr.case_on`。三个真库测过。
- 2026-12-21：`save(a, conn, P, parent, "posts", children, .{ .key, .removed })`（会话上也有；对照 easy-query-ts 的 db.save）：父行的 @Auto 主键是 0 就插、读回主键，
  不然按主键改（没改到就插）；子行外键写成父行的键，按 `.key`（默认主键，可以是业务键）对上库里已有的——对上的改、没对上的插；列表里没有的按 `.removed`
  （keep / delete（@SoftDelete 照常）/ unlink 外键写 NULL）。不在事务里自己开一个，哪一步出错整个回滚。一次调用只做一层；子行下面的孙行在同一个事务里对每个存好的子行接着调 `save` / `save_children`（存好的子行带着主键回来；
  `tests/exec_test.bsl` 的 `save_tree`：公司 → 用户和帖子 → 评论，哪一步出错整个回滚）。自己定的：不另做“收一整棵树”的接口——行是平的实体结构体，
  收整棵树要再造一套带子列表的并行类型，换来的只是少写一层循环。三个真库测过。
- 2026-12-21：查询值当数据源（派生表）：`Query(R, K)` 带 `Entity = R`、`meta`、`param`、`run_query`（外层的 Query 记着内层的 SubPlan：编译期的计划、参数、take / skip），
  外层 plan 时根表换成 `(SELECT … AS 字段名) t0`；渲染派生表时里面的 param(i) 取内层自己的参数。编译器让 from 后面能直接写一条 SQL 源上的查询。
  内层带聚合、嵌套投影的不行（报错）。三个真库测过（每个用户最新一篇：row_number 加 rn == 1；内外两层都有参数）。
- 2026-12-21：`upsert(…, opts: UpsertOptions = .{})`：`.merge`（冲突时只改这些字段）、`.ignore`（冲突什么也不做）、`.conflict`（按哪些字段判断冲突，SQLite / PG）、
  `.only_if_newer`（新行这个字段大才改：SQLite / PG 的 DO UPDATE … WHERE，MySQL 用 IF(…) 逐列模拟、判断列最后赋值）。顺手修了 MySQL 没有可改的列时
  `id = id` 在 `AS new` 下有歧义（1052）。三个真库测过。
- 2026-12-21：照 easy-query 的关系选项、fillMany、根上的聚合、条件计数补齐：`many_on` / `one_on`（任意条件的关系）、`required` 的关系（INNER JOIN、不可空）、
  `fill_many` / `fill_one`（按键填充，一条 IN）、嵌套投影认非主键的 `from`（连回父表，空白的编号不挂子行）、嵌套投影的读报给 `on_execute`、
  根上的 `count_distinct`、组里的 `g.count(|x| => 条件)` / `count_distinct`、`group_by(…).count()` 是组数。
  绑了会话的查询值（`const q = db.from(Post).where(…)`）也能存下来接着写链：存的那条当派生表（带着它的 take、排序），条件、投影、导航、分组照写；
  编译器靠类型上的 `Row` 认“这是查询值”（`Bound` 有 `Entity` / `run_query` 而没有 `Row` 时，出口会把它当裸的数据源再套一层）。派生表上还不能 join。
- 2026-12-21：列表页的请求（`query.parse_table_request` / `parse_search_request`、`Bound.table(req, .{ .filterable, .sortable })`：查询的计划当派生表，外面加筛选、关键字、条件树、排序、分页）；
  groupJoin（`u.posts.group_join().count()`）；计算属性（函数当列用，用到关系的参数写 `$U`）；数学函数；建表的库里默认值（`col.….db_default(sql)`）和注释（MySQL 写在列上、PostgreSQL 另外的 COMMENT ON）。
  外键也做了：`db.create_tables(.{ .foreign_keys = true })` / `db.drop_tables()`（按 Schema 列的先后，被引用的要列在前面，编译期查）。code-first 同步也做了（`db.plan_sync` / `sync_tables`：建没有的表、RENAME 改名的列、ADD 可空或有默认值的新列，补缺的索引和外键，类型 / 可空 / 注释 / 多的列、SQLite 上缺的外键列进 differences）。插入时库里的默认值也生效了：有 `db_default` 的字段值是 null 就用默认值（PG / MySQL 写 DEFAULT；SQLite 的 VALUES 不认，挨着的、写的列一样的行合成一条；要真的存 NULL 就插入以后再改）。
- 2026-12-21：方言函数做成通用的一套 `@SqlFn(.{ .sqlite, .postgres, .mysql, .sql })`（自己定的：对照 easy-query-ts 的 dialectFn + 各方言的函数表，但不要登记表——声明就是函数，
  编译器翻成带模板的节点、渲染时才挑方言，用户自己的函数和库里的走同一条路）。`query.text` 和标准库的字符串方法（数据源的 `Methods`）都用它。三个真库测过。
- 2026-12-22：按条件改、删能把那些行读回来（`set_returning` / `update_returning` / `delete_returning`，PostgreSQL、SQLite 的 `RETURNING`；加密、JSON 的列照样解开，软删除给标记以后的样子）。
  四个按条件写的方法合成一个 `change`（`SetValues` / `SetComputed` / `SetJson` 只管给语句）；`update_json` 顺带补上了 `after_write` 要的改之前的行。
  `.set(.{ .age = 10, .note = null })` 里的字面量照实体的字段定类型（参数写了语言的 `@like(E)`），写错的字段名在调用处报。
- 2026-12-22：语句出错时能看到数据库自己的说明：驱动的契约加了 `error_message()`（SQLite 的 `message` 改成这个名字），`on_execute` 的记录带 `message`，会话上 `db.error_message()`。
  报给 `on_execute` 的几处各拼一遍记录，收成 `Watch`（开始计时、报成功、报失败）。一行一行读的流开头就失败的现在也报。
- 2026-12-23：嵌套投影认复合键（一对多）。父行是复合主键时主查询多选主键的每一列，子查询把外键的每一列对上（一列的照旧 `IN`，几列的是各组的 `AND` 再 `OR`），
  每个父行取前几条按这几列分组；关系接在不是主键的几列上时连回父表、每一列都对上。行里的键是 `NestedKey(E)`：一列的就是主键的类型，复合的包一层
  `Composite`（自己定的：`KeyOf` 造的结构体没有哈希和比较，解码也不知道它该占几列；包一层以后映射的键、解码、取值都只看这个类型）。
  子行下面再套一层照旧。三个真库测过（`tests/exec_test.bsl` 的 case_60）。
  同一天接着做了多对多和直达关系：多对多的中间表里 `through_from` 的几列对父键、`through_to` 的几列对目标（没写 `to` 的是目标的主键），每一列都对上；
  直达关系的第一段（一对多的 `to`、多对多的 `through_from`）是几列的也行。列数对不上、直达关系的第一段没接在父表主键上的报 `nested_needs_single_pk`
  （后一种原来不报、按主键的值去对别的列，结果是错的）。
- 2026-12-24：直达关系（path）的嵌套投影也能 `take(n)`（每个父行取前 n 条）：同一个父行经几条路到同一个子行连出来是几行，所以里面 `SELECT DISTINCT`、
  编号用 `DENSE_RANK() OVER (PARTITION BY 父键 ORDER BY 排序, 子行的主键)`——同一个子行的几行编号一样、并成一行，数的是去重以后的前 n 条
  （自己定的：比“先 DISTINCT 当派生表、外面再 ROW_NUMBER”少套一层）。`per_parent_limit` 一个函数管两种。三个真库测过。
