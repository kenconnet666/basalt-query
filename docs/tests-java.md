# Java 版 easy-query 单元测试的移植清单

由 `tools/java_inventory.py` 生成，不要手改：能力和 API 的对应、逐条的记录都在 `tests/parity_java.jsonc`，改完重新生成。
来源：easy-query 仓库的 sql-test、sql-fork-test、sql-core，175 个文件、2404 个用例。
类别（用户 2026-12-21 定的分法）：可移植、需要转化、不合适；我们自己新加的在 [tests-own.md](tests-own.md)。TS 版的清单是 [tests.md](tests.md)，重复的用例在“我们的测试”里指到同一条，不另写一份。
“待核对”是说用到的写法我们都有、这一条的期望值还没逐条比过，不是已经过了。

| 类别 | 已核对 | 待核对 | 缺写法 | 暂缓 | 不移植 | 合计 |
|---|---|---|---|---|---|---|
| 可移植 | 600 | 0 | 0 | 102 | 0 | 702 |
| 需要转化 | 1254 | 0 | 0 | 133 | 0 | 1387 |
| 不合适 | 0 | 0 | 0 | 0 | 315 | 315 |

## 缺的写法（按卡住的用例数）

| 缺什么 | 用例数 |
|---|---|

## 按能力

| 能力 | 用例数 | 已核对 | 待核对 | 缺写法 | 我们的写法和测试 |
|---|---|---|---|---|---|
| 基本查询（条件、排序、选列、分页）（`query.basic`） | 353 | 327 | 0 | 0 | db.from(E).where(…).order_by(…).select(…)；三个库的 exec_test LINQ 各条、sqlite/schema_test 护栏 |
| 分组与 having（`query.group`） | 83 | 79 | 0 | 0 | group_by(…).select(\|g\| => …)，分组以后的 where 是 HAVING；exec_test 的 group、schema_test 分组的条件聚合 |
| 分页结果（`query.page`） | 22 | 22 | 0 | 0 | page(i, n)；exec_test 分页、schema_test 列表请求 |
| 显式 join（含 merge 写法）（`query.join`） | 104 | 101 | 0 | 0 | join / left_join / right_join / cross_join，lambda 依次收到各表；exec_test 的 join、schema_test 显式 join |
| union / union all（`query.union`） | 18 | 18 | 0 | 0 | union_all / union_distinct；exec_test |
| CTE（`query.cte`） | 11 | 11 | 0 | 0 | q.cte(a, "名字")、query.recursive；exec_test、schema_test 参数的先后 |
| 流式读取（`query.stream`） | 8 | 6 | 0 | 0 | stream()；exec_test 执行钩子 |
| 无实体的 Map 查询、toMap（`query.map`） | 11 | 0 | 0 | 0 | to_map(.id)；没有实体的查用 db.sql_query(text, 参数, 行类型)：行是结构体，不是按名字取的 Map |
| 复用查询（cloneQueryable）（`query.reuse`） | 2 | 1 | 0 | 0 | 查询是值，直接复用；schema_test 复用查询不串状态、存下来的会话查询接着写链 |
| 隐式子查询（any / none / count / sum …）（`nav.subquery`） | 135 | 126 | 0 | 0 | u.posts.any(…) / count() / sum(…) / all(…) / at(i)；exec_test、schema_test 隐式子查询 |
| include 带出导航（`nav.include`） | 37 | 36 | 0 | 0 | 写成嵌套投影：select(\|u\| => .{ .user = u, .posts = u.posts.select(…) })；schema_test 可空的导航、整行带上导航 |
| 一对多展开（flatElement / elements）（`nav.flat`） | 56 | 52 | 0 | 0 | 条件里是 any(…)，select 里是 select(\|p\| => p.x)，多层是 Schema 的 path，element 是 at(i)；schema_test 直达关系 |
| 隐式子查询改分组 join（`nav.groupJoin`） | 67 | 65 | 0 | 0 | u.posts.group_join().count()；schema_test groupJoin |
| 按 DTO 自动带出（selectAutoInclude）（`dto.autoInclude`） | 36 | 32 | 0 | 0 | 视图（`query.view(关系图, 实体, lambda)`，2026-12-24 起能写导航、套列表）；exec_test 视图 |
| 按对象筛选排序（whereObject / orderByObject）（`dto.object`） | 118 | 118 | 0 | 0 | 条件里写 (f.x == null or u.x == f.x)、列表请求的 table(req, 白名单)；schema_test 按输入对象筛选、列表请求 |
| 树（toTreeList / asTreeCTE）（`tree`） | 25 | 25 | 0 | 0 | to_tree、descendants_of / ancestors_of；schema_test 挂成树 |
| 按键填充（fillMany / fillOne）（`fill`） | 4 | 4 | 0 | 0 | fill_many / fill_one；schema_test 按键填充 |
| 字符串聚合（joining）（`func.joining`） | 29 | 26 | 0 | 0 | g.join_text / u.posts.join_text；schema_test 拼文字 |
| 日期函数（`func.date`） | 101 | 89 | 0 | 0 | .year / .hour …、add_days …、query.dates；exec_test 日期函数、日期截断 |
| 字符串函数（`func.string`） | 135 | 115 | 0 | 0 | 标准库的字符串方法、query.text；三个库的 文字函数 |
| 数学函数（`func.math`） | 4 | 3 | 0 | 0 | #sqrt / #floor …；schema_test 数学函数 |
| JSON 函数（`func.json`） | 18 | 16 | 0 | 0 | col.json(T)：按结构体的字段走路径，不用 JSONObject；三个库的 JSON 列、按 JSON 数组的元素过滤 |
| 通用函数（nullOrDefault、maxColumns …）（`func.general`） | 56 | 50 | 0 | 0 | ??、#max / #min、nulls.same；exec_test LINQ：?? / if / % |
| 窗口函数与分区（`window`） | 45 | 44 | 0 | 0 | query.win；三个库的 窗口函数 |
| CASE WHEN（`expr.case`） | 27 | 27 | 0 | 0 | if (…) a else b；exec_test、schema_test 分组的条件聚合 |
| 原生 SQL（`sql.native`） | 56 | 50 | 0 | 0 | 整条用 db.sql_query / sql_exec，一段用 @SqlFn 声明的函数；schema_test 原生 SQL、三个库的 文字函数 |
| 行锁（`lock`） | 28 | 14 | 0 | 0 | for_update / for_update_nowait / for_update_skip_locked / for_share、tx.lock；PG / MySQL 的 exec_test |
| 插入（`write.insert`） | 51 | 45 | 0 | 0 | insert(E).value / values、return_id / return_entity；exec_test 写入、insert_returning |
| 更新（`write.update`） | 59 | 45 | 0 | 0 | update(E).entity / only / changes、from(…).select(…).update()、set(…)；exec_test 写入、update_only |
| 删除（`write.delete`） | 25 | 15 | 0 | 0 | delete(E).entity、from(…).delete()、hard；exec_test 写入、schema_test 护栏 |
| 更新 / 删除里用导航（`write.join`） | 10 | 10 | 0 | 0 | 条件里的导航放进主键 IN 的子查询；schema_test 按条件改、删的条件经过导航 |
| 写哪些列、批量执行（`write.strategy`） | 26 | 18 | 0 | 0 | only(…) / update_only / changes 写明改哪些列；null 的列插入时让库里的默认值生效 |
| upsert（`write.upsert`） | 13 | 10 | 0 | 0 | on_conflict(.{ .merge, .ignore, .conflict, .only_if_newer })；三个库的 upsert |
| 聚合根保存（savable）（`save.aggregate`） | 40 | 34 | 0 | 0 | db.save(E, parent, .rel, children, .{}) / db.remove；三个库的 save。没有追踪上下文：按库里的现状比 |
| 追踪与差异更新（`tracking`） | 62 | 60 | 0 | 0 | 没有追踪上下文：changes(before, after) 写明两份；schema_test 只改变了的列 |
| 逻辑删除（`logicDelete`） | 10 | 10 | 0 | 0 | soft_delete()、with_deleted()、hard；exec_test 行为属性、软删除的读侧 |
| 乐观锁版本（`version`） | 13 | 11 | 0 | 0 | version()、按条件改时条件里带版本、ignore_version；exec_test @Version、schema_test 按条件改带版本 |
| 拦截器（`interceptor`） | 3 | 3 | 0 | 0 | query.Interceptor、use_interceptor / no_interceptor；exec_test 拦截器两条、schema_test 租户 |
| 列加密（`column.encryption`） | 8 | 8 | 0 | 0 | encrypted(…) / deterministic / searchable；exec_test @Encrypted 两条、crypt_test。算法是 std.crypto 的 AES-256-GCM（没有 SM4） |
| 值转换、枚举（`column.converter`） | 4 | 3 | 0 | 0 | 类型里写 DbType / to_db / from_db，枚举列存成员名；exec_test 类型钩子、枚举列 |
| 建表与迁移（code-first）（`codeFirst`） | 17 | 16 | 0 | 0 | create_tables / plan_sync / sync_tables / drop_tables；schema_test 建表、外键、code-first 同步 |
| 取 SQL 和参数、内部对象（`sql.context`） | 83 | 0 | 0 | 0 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |
| 换表名（asTable）（`table.rename`） | 27 | 18 | 0 | 0 | db.with_table(E, .{ .name = … })（会话上全换：查询、导航、写入、建表）、from(E).as_table(…)（一处引用）；tables_test 换表名、换 schema。o -> o + 后缀 自己拼好传进来 |
| 换 schema（asSchema）（`table.schema`） | 25 | 23 | 0 | 0 | db.in_schema(…)（全部）、db.with_table(E, .{ .schema = … })、from(E).in_schema(…)；tables_test 换表名、换 schema |
| 跨库链接（asTableLink）（`table.link`） | 13 | 11 | 0 | 0 | db.table_link(…)、from(E).table_link(…)；tables_test 换表名的 SQL |
| search 扩展（`search`） | 45 | 43 | 0 | 0 | parse_search_request；schema_test search 的参数约定 |
| 分库分表（`sharding`） | 48 | 0 | 0 | 0 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |
| SQL Server 方言（`dialect.mssql`） | 38 | 0 | 0 | 0 | 这个方言还没做 |
| SQL Server 2008（ROW_NUMBER 分页） 方言（`dialect.mssql2008`） | 13 | 0 | 0 | 0 | 这个方言还没做 |
| 达梦 方言（`dialect.dameng`） | 51 | 0 | 0 | 0 | 这个方言还没做 |
| 人大金仓 方言（`dialect.kingbase`） | 2 | 0 | 0 | 0 | 这个方言还没做 |
| DuckDB 方言（`dialect.duckdb`） | 16 | 0 | 0 | 0 | 这个方言还没做 |
| ClickHouse 方言（`dialect.clickhouse`） | 4 | 0 | 0 | 0 | 这个方言还没做 |
| HANA 方言（`dialect.hana`） | 21 | 0 | 0 | 0 | 这个方言还没做 |
| H2 方言（`dialect.h2`） | 74 | 0 | 0 | 0 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |
| PostgreSQL 专属（`dialect.pg`） | 7 | 7 | 0 | 0 | query.postgres.pg；postgres/exec_test |
| MySQL 专属（`dialect.mysql`） | 7 | 7 | 0 | 0 | query.mysql.my；mysql/exec_test |

## API 的对应

| Java 的写法 | 我们的 |
|---|---|
| `whereById` | where_key(k) / where_keys(ks) |
| `whereByIds` | where_key(k) / where_keys(ks) |
| `firstOrNull` | first() / single()：没有是 null |
| `singleOrNull` | first() / single()：没有是 null |
| `findOrNull` | first() / single()：没有是 null |
| `firstNotNull` | first_or_error() / single()：没有时报错误值，不抛异常 |
| `singleNotNull` | first_or_error() / single()：没有时报错误值，不抛异常 |
| `findNotNull` | first_or_error() / single()：没有时报错误值，不抛异常 |
| `firstOrDefault` | first() ?? 默认值 |
| `singleOrDefault` | first() ?? 默认值 |
| `maxOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `minOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `avgOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `avgFloatOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumBigDecimalOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `avgBigDecimalOrNull` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `maxOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `minOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `avgOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `avgFloatOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumBigDecimalOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `avgBigDecimalOrDefault` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumBigDecimal` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumInt` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `sumLong` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `intCount` | max / min / sum / avg / count：结果是 ?T，默认值写 ??，不按 Java 的数值类型分几个名字 |
| `maxOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `minOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `sumOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `avgOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `avgFloatOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `sumBigDecimalOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `avgBigDecimalOrNullMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `maxOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `minOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `sumOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `avgOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `avgFloatOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `sumBigDecimalOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `avgBigDecimalOrDefaultMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `whereMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `orderByMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `groupByMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `innerJoinMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `leftJoinMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `rightJoinMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `selectMerge` | 没有 merge 写法：几个表时 lambda 直接收几个参数 |
| `like` | x.contains("…")（% _ 照字面） |
| `contains` | x.contains("…")（% _ 照字面） |
| `likeMatchLeft` | x.starts_with(…) |
| `startsWith` | x.starts_with(…) |
| `likeMatchRight` | x.ends_with(…) |
| `endsWith` | x.ends_with(…) |
| `notLike` | !x.contains(…) / !x.starts_with(…) / !x.ends_with(…) |
| `notContains` | !x.contains(…) / !x.starts_with(…) / !x.ends_with(…) |
| `notLikeMatchLeft` | !x.contains(…) / !x.starts_with(…) / !x.ends_with(…) |
| `notLikeMatchRight` | !x.contains(…) / !x.starts_with(…) / !x.ends_with(…) |
| `likeRaw` | @SqlFn(.{ .sql = "$1 LIKE $2" }) 自己声明 |
| `rangeClosed` | x >= a and x < b |
| `rangeOpen` | x >= a and x < b |
| `rangeClosedOpen` | x >= a and x < b |
| `rangeOpenClosed` | x >= a and x < b |
| `nullOrDefault` | x ?? 默认值 |
| `equalsWith` | (a == b) 当布尔值用 |
| `eqNullSafe` | nulls.same(a, b) |
| `maxColumns` | #max / #min |
| `minColumns` | #max / #min |
| `nullIf` | if (x == y) null else x |
| `selectColumn` | select(\|x\| => x.列) |
| `selectAll` | select(\|x\| => x) 或者不写 select |
| `allFields` | select(\|x\| => x) 或者不写 select |
| `fetchProxy` | select(\|x\| => x) 或者不写 select |
| `allFieldsExclude` | select 里写明要的列 |
| `selectIgnores` | select 里写明要的列 |
| `as` | select 的字段名就是别名 |
| `asAlias` | select 的字段名就是别名 |
| `columnAs` | select 的字段名就是别名 |
| `constant` | select 里直接写值 |
| `expression` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `sqlFunc` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `sqlFuncAs` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `sqlSegment` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `sqlSegmentAs` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `sqlNativeSegment` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `rawSQLStatement` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `rawSQLCommand` | 标准的函数直接写运算符和方法，库里别的函数用 @SqlFn 声明 |
| `asTableSegment` | from(E).table_hint(…)：跟在别名后面，只收编译期的字符串 |
| `asAnyType` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `asAny` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `toNumber` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `asStr` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `toStr` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `asNumber` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `asBigDecimal` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `asInteger` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `cast` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `typeCastNullable` | x as T；没有不改值、只换静态类型的写法（实体的类型就是列的类型） |
| `exists` | posts.any(\|p\| => p.user_id == u.id) / count / 聚合 / select(…).first()：posts 是任意的源；tables_test 不靠关系的子查询 |
| `notExists` | posts.any(\|p\| => p.user_id == u.id) / count / 聚合 / select(…).first()：posts 是任意的源；tables_test 不靠关系的子查询 |
| `subQueryable` | posts.any(\|p\| => p.user_id == u.id) / count / 聚合 / select(…).first()：posts 是任意的源；tables_test 不靠关系的子查询 |
| `subQueryColumn` | posts.any(\|p\| => p.user_id == u.id) / count / 聚合 / select(…).first()：posts 是任意的源；tables_test 不靠关系的子查询 |
| `anyValue` | 有没有相关的行（布尔的列）：select 里写 u.posts.any() |
| `ntileOver` | win.ntile / cume_dist / percent_rank；exec_test 窗口的框 |
| `cumeDistOver` | win.ntile / cume_dist / percent_rank；exec_test 窗口的框 |
| `percentRankOver` | win.ntile / cume_dist / percent_rank；exec_test 窗口的框 |
| `format` | dates.format(a, u.created_at, "yyyy-MM-dd")；exec_test 日期截断 |
| `dateTimeFormat` | dates.format(a, u.created_at, "yyyy-MM-dd")；exec_test 日期截断 |
| `into` | db.from(A).select(…).insert_into(B)；tables_test INSERT … SELECT |
| `stringFormat` | $"…{x}…" |
| `concat` | $"…{x}…" |
| `_concat` | $"…{x}…" |
| `leftPad` | pad_start / pad_end |
| `rightPad` | pad_start / pad_end |
| `ltrim` | trim_start / trim_end / trim |
| `rtrim` | trim_start / trim_end / trim |
| `trim` | trim_start / trim_end / trim |
| `trimStart` | trim_start / trim_end / trim |
| `trimEnd` | trim_start / trim_end / trim |
| `toLower` | lower / upper |
| `toUpper` | lower / upper |
| `subString` | s[i..j] |
| `compareTo` | a.compare(b) 或 < > |
| `stringCompareTo` | a.compare(b) 或 < > |
| `duration` | 两个时间相减的 seconds_until / to_days |
| `toDays` | 两个时间相减的 seconds_until / to_days |
| `toHours` | 两个时间相减的 seconds_until / to_days |
| `toMinutes` | 两个时间相减的 seconds_until / to_days |
| `toSeconds` | 两个时间相减的 seconds_until / to_days |
| `plusDays` | add_days / add_months / add_years / add_minutes |
| `plusMonths` | add_days / add_months / add_years / add_minutes |
| `plusYears` | add_days / add_months / add_years / add_minutes |
| `plusMinutes` | add_days / add_months / add_years / add_minutes |
| `dateTrunc` | dates.trunc |
| `now` | 时间当参数传（std.core.time），不用库里的时钟 |
| `utcNow` | 时间当参数传（std.core.time），不用库里的时钟 |
| `subtract` | + - * / |
| `multiply` | + - * / |
| `divide` | + - * / |
| `plus` | + - * / |
| `increment` | select(\|x\| => .{ .n = x.n + 1 }).update() |
| `decrement` | select(\|x\| => .{ .n = x.n + 1 }).update() |
| `caseWhen` | if (…) a else b |
| `caseWhenBuilder` | if (…) a else b |
| `then` | if (…) a else b |
| `elseEnd` | if (…) a else b |
| `orderByDescending` | order_by_desc / order_by |
| `orderByDesc` | order_by_desc / order_by |
| `orderByAsc` | order_by_desc / order_by |
| `orderByObject` | table(req, .{ .sortable = … }) |
| `dynamicOrderBy` | table(req, .{ .sortable = … }) |
| `addDefaultSort` | table(req, .{ .sortable = … }) |
| `whereObject` | 条件里写 (f.x == null or …) |
| `filterConfigure` | 条件里写 (f.x == null or …) |
| `setColumns` | set(.{ … }) 或者 select(…).update() |
| `whereColumns` | from(E).where(\|x\| => x.业务键 == row.业务键).set(.{ … }) |
| `columnKeys` | from(E).where(\|x\| => x.业务键 == row.业务键).set(.{ … }) |
| `setIgnoreColumns` | only(.{ … }) 写明改哪些列 |
| `setSQLStrategy` | only(…) / changes(…)；插入时 null 用库里的默认值 |
| `setUpdateStrategy` | only(…) / changes(…)；插入时 null 用库里的默认值 |
| `allowDeleteStatement` | 真删写 hard() / hard_delete() |
| `executeRows` | execute() / update() / delete()：返回影响的行数 |
| `executeCommand` | execute() / update() / delete()：返回影响的行数 |
| `execute` | execute() / update() / delete()：返回影响的行数 |
| `batch` | values / entities 收一组行 |
| `returning` | return_entity() / return_id() |
| `disableLogicDelete` | with_deleted()、hard() |
| `enableLogicDelete` | with_deleted()、hard() |
| `useLogicDelete` | with_deleted()、hard() |
| `tableLogicDelete` | with_deleted()、hard() |
| `noInterceptor` | no_interceptor("名字") / use_interceptor(…) |
| `useInterceptor` | no_interceptor("名字") / use_interceptor(…) |
| `ignoreVersion` | ignore_version()、条件里带版本 |
| `withVersion` | ignore_version()、条件里带版本 |
| `asTracking` | 没有追踪上下文：changes(before, after) |
| `asNoTracking` | 没有追踪上下文：changes(before, after) |
| `addTracking` | 没有追踪上下文：changes(before, after) |
| `currentThreadTracking` | 没有追踪上下文：changes(before, after) |
| `beginTransaction` | db.begin(.{})，commit() / rollback() |
| `executeWithTransaction` | db.begin(.{})，commit() / rollback() |
| `cloneQueryable` | 查询是值，直接复用 |
| `toStreamResult` | stream() 一行行读 |
| `streamBy` | stream() 一行行读 |
| `toChunk` | stream() 一行行读 |
| `toChunkIf` | stream() 一行行读 |
| `offsetChunk` | stream() 一行行读 |
| `toPageSelectResult` | page(i, n)：计数的语句本来就不带 select 里的子查询 |
| `limitSelect` | page(i, n)：计数的语句本来就不带 select 里的子查询 |
| `selectCount` | select(…).count() |
| `elements` | at(i) / take(n) |
| `element` | at(i) / take(n) |
| `firstElement` | at(i) / take(n) |
| `distinct` | distinct_rows()，聚合用 count_distinct |
| `noneValue` | !x.any()、all(…) |
| `notEmptyAll` | !x.any()、all(…) |
| `include2` | 嵌套投影 |
| `loadInclude` | 嵌套投影 |
| `anyColumn` | 派生表的列直接点 |
| `rowNumberOver` | query.win 里同名的函数 |
| `rankOver` | query.win 里同名的函数 |
| `denseRankOver` | query.win 里同名的函数 |
| `countOver` | query.win 里同名的函数 |
| `sumOver` | query.win 里同名的函数 |
| `avgOver` | query.win 里同名的函数 |
| `maxOver` | query.win 里同名的函数 |
| `minOver` | query.win 里同名的函数 |
| `firstValue` | query.win 里同名的函数 |
| `lastValue` | query.win 里同名的函数 |
| `nthValue` | query.win 里同名的函数 |
| `partitionBy` | query.win 里同名的函数 |
| `over` | query.win 里同名的函数 |
| `rows` | query.win 里同名的函数 |
| `range` | query.win 里同名的函数 |
| `preceding` | query.win 里同名的函数 |
| `following` | query.win 里同名的函数 |
| `currentRow` | query.win 里同名的函数 |
| `unboundedPreceding` | query.win 里同名的函数 |
| `unboundedFollowing` | query.win 里同名的函数 |
| `offset` | win.lag / win.lead |
| `prev` | win.lag / win.lead |
| `next` | win.lag / win.lead |
| `rollup` | grouping.* |
| `cube` | grouping.* |
| `grouping` | grouping.* |
| `asTable` | db.with_table / from(E).as_table |
| `asSchema` | db.in_schema / from(E).in_schema |
| `asTableLink` | db.table_link / from(E).table_link |
| `hasAll` | col.array(T)；pg.has / has_all / has_any / array_len；postgres/exec_test 数组列 |
| `hasAny` | col.array(T)；pg.has / has_all / has_any / array_len；postgres/exec_test 数组列 |
| `array` | col.array(T)；pg.has / has_all / has_any / array_len；postgres/exec_test 数组列 |
| `against` | my.search / pg.search |
| `match` | my.search / pg.search |
| `fulltext` | my.search / pg.search |
| `hasKey` | query.postgres.pg / query.mysql.my |
| `hasAnyKey` | query.postgres.pg / query.mysql.my |
| `hasAllKeys` | query.postgres.pg / query.mysql.my |
| `containedBy` | query.postgres.pg / query.mysql.my |
| `containsPath` | query.postgres.pg / query.mysql.my |
| `containsAllPaths` | query.postgres.pg / query.mysql.my |
| `hasMember` | query.postgres.pg / query.mysql.my |
| `overlaps` | query.postgres.pg / query.mysql.my |
| `jsonb` | query.postgres.pg / query.mysql.my |
| `sqlQuery` | db.sql_query / sql_exec |
| `sqlQueryMap` | db.sql_query / sql_exec |
| `sqlExecute` | db.sql_query / sql_exec |
| `executeSQL` | db.sql_query / sql_exec |
| `random` | @SqlFn(.{ .sql = "RANDOM()" }) 自己声明 |
| `asJSONObject` | col.json(T)：按结构体的字段走 |
| `asJSONArray` | col.json(T)：按结构体的字段走 |
| `toMap` | to_map(.id) |
| `toMaps` | to_map(.id) |
| `getEntityMetadataManager` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `getEntityMetadata` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `cloneExpressionContext` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `getDeleteExpressionBuilder` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `getUpdateExpressionBuilder` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `getSQLEntityExpressionBuilder` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `cloneEntityExpressionBuilder` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `createSQLExpressionProvider` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `__getMappingPath` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `addServiceFactory` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `addBit` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `removeBit` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `hasBit` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `allStorage` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `kvStorage` | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |
| `executeWithEnvTransaction` | Spring 的环境事务 |

## 逐条

### 基本查询（条件、排序、选列、分页）（`query.basic`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DateTimeFunctionsTest.java#dateTimePropMySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest | `` SELECT t.`create_time` AS `value1`,YEAR(t.`create_time`) AS `value2`,MONTH(t.`cr… `` |
| DateTimeFunctionsTest.java#dateTimeProp2MySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest | `` SELECT t.`create_time` AS `value1`,YEAR(t.`create_time`) AS `value2`,MONTH(t.`cr… `` |
| DateTimeFunctionsTest.java#booleanMySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest | `` SELECT t.`deleted` AS `value1`,(NOT (t.`deleted`)) AS `value2` FROM `t_blog` t W… `` |
| DirectRelationTest.java#test3 | 可移植 | 已核对 | tests/java_relation_test.bsl direct | `` SELECT t.`c1`,t.`c2`,t.`c3`,t.`c4`,t.`c5` FROM `direct1` t LEFT JOIN `direct2` t… `` |
| DirectRelationTest.java#testJoin1 | 可移植 | 已核对 | tests/java_relation_test.bsl direct | `` SELECT t3.`c18` AS `value1` FROM `direct1` t LEFT JOIN `direct2` t1 ON t1.`c7` =… `` |
| GeneralFunctionsTest.java#likeSQLite | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 % 当普通的字，三个库一样 | `` SELECT \ `` |
| GeneralFunctionsTest.java#likeSQLite2 | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 % 当普通的字，三个库一样 | `` SELECT \ `` |
| GeneralFunctionsTest.java#likeSQLite3 | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 % 当普通的字，三个库一样 | `` SELECT \ `` |
| GeneralFunctionsTest.java#likePgSQL | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 % 当普通的字，三个库一样 | `` SELECT \ `` |
| GeneralFunctionsTest.java#likePgSQL2 | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 % 当普通的字，三个库一样 | `` SELECT \ `` |
| GeneralFunctionsTest.java#likePgSQL3 | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 % 当普通的字，三个库一样 | `` SELECT \ `` |
| GeneralFunctionsTest.java#likeOracle | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT \ `` |
| GeneralFunctionsTest.java#likeOracle2 | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT \ `` |
| GeneralFunctionsTest.java#likeOracle3 | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT \ `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest1 | 不合适 | 不移植 | 默认不查大字段：要哪几列写在 select 里 | `` SELECT `id`,`name`,`content` FROM `query_large_column_test` `` |
| MyTest1.java#testDraft3 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(t.`create_time`, interval (?) day) AS `value1` FROM `t_blog` t W… `` |
| MyTest1.java#testSelect1 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT ? AS `title`,t.`title` AS `id` FROM `t_topic` t WHERE t.`title` IS NOT NU… `` |
| MyTest1.java#testSelect2 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` AS `id`,1+1+t.`stars` AS `title` FROM `t_topic` t WHERE t.`titl… `` |
| MyTest1.java#testSelect8 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` FROM `t_topic` t WHERE t.`title` IS NOT NULL AND t.`create_time… `` |
| MyTest1.java#testSelect10 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；另一张表的子查询当条件、当一列 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time`,(SELECT COUNT(*) FROM `t_blog`… `` |
| MyTest2.java#testTuple3 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(t.`create_time`, interval (?) day) AS `value1` FROM `t_blog` t W… `` |
| MyTest2.java#testSelect1 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT ? AS `title`,t.`title` AS `id` FROM `t_topic` t WHERE t.`title` IS NOT NU… `` |
| MyTest2.java#testSelect2 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` AS `id`,1+1+t.`stars` AS `title` FROM `t_topic` t WHERE t.`titl… `` |
| MyTest2.java#testSelect8 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` FROM `t_topic` t WHERE t.`title` IS NOT NULL AND t.`create_time… `` |
| MyTest2.java#testSelect10 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；另一张表的子查询当条件、当一列 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time`,(SELECT COUNT(*) FROM `t_blog`… `` |
| NumberFunctionsTest.java#addMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.`score` + ?) AS `value1`,(t.`score` + ?) AS `value2`,(t.`score` + ?) A… `` |
| NumberFunctionsTest.java#addMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.[score] + ?) AS [value1],(t.[score] + ?) AS [value2],(t.[score] + ?) A… `` |
| NumberFunctionsTest.java#addPGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#addORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#subtractMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.`score` - ?) AS `value1`,(t.`score` - ?) AS `value2`,(t.`score` - ?) A… `` |
| NumberFunctionsTest.java#subtractMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.[score] - ?) AS [value1],(t.[score] - ?) AS [value2],(t.[score] - ?) A… `` |
| NumberFunctionsTest.java#subtractPGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#subtractORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#divideMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.`score` / ?) AS `value1`,(t.`score` / t.`score`) AS `value2` FROM `t_b… `` |
| NumberFunctionsTest.java#divideMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.[score] / ?) AS [value1],(t.[score] / t.[score]) AS [value2] FROM [t_b… `` |
| NumberFunctionsTest.java#dividePGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#divideORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#multiplyMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.`score` * ?) AS `value1`,(t.`score` * t.`score`) AS `value2` FROM `t_b… `` |
| NumberFunctionsTest.java#multiplyMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.[score] * ?) AS [value1],(t.[score] * t.[score]) AS [value2] FROM [t_b… `` |
| NumberFunctionsTest.java#multiplyPGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT (t.\ `` |
| NumberFunctionsTest.java#multiplyORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (t.\ `` |
| QueryTest.java#query0 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query0_2 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query0_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围；表的别名由 ORM 起 | `` SELECT x.`id`,x.`create_time`,x.`username`,x.`phone`,x.`id_card`,x.`address` FRO… `` |
| QueryTest.java#query1 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围；表的别名由 ORM 起 | `` SELECT x.`id`,x.`create_time`,x.`update_time`,x.`create_by`,x.`update_by`,x.`del… `` |
| QueryTest.java#query2 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query3 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围；选一个常量 | `` SELECT 1 FROM `t_blog` WHERE `deleted` = ? AND `id` = ? LIMIT 1 `` |
| QueryTest.java#query4 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围；选一个常量 | `` SELECT 1 as id FROM `t_blog` WHERE `deleted` = ? AND `id` = ? LIMIT 1 `` |
| QueryTest.java#query5 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query5_1 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query5_2 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query6 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query8 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` LIMIT 1 `` |
| QueryTest.java#query9 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 |  |
| QueryTest.java#query27 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`title`,t.`content`,t.`url`,t.`star`,t.`publish_time`,t.`score`,t.`stat… `` |
| QueryTest.java#query30 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；db.from(E).of_sql(文字, 参数)；软删除照样加在外面 | `` SELECT * FROM `t_blog` t `` |
| QueryTest.java#query31 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；db.from(E).of_sql(文字, 参数)；软删除照样加在外面 | `` SELECT * FROM `t_blog` t `` |
| QueryTest.java#query37 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围；值走参数，不拼进 SQL |  |
| QueryTest.java#query38 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围 |  |
| QueryTest.java#query39 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`url` AS `my_url` FROM `t_blog` t WHERE t.`deleted` = ? `` |
| QueryTest.java#query42 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query45 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE EXISTS(… `` |
| QueryTest.java#query46 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE NOT EXI… `` |
| QueryTest.java#query47 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query48 | 需要转化 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 |  |
| QueryTest.java#query49 | 需要转化 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 |  |
| QueryTest.java#query51 | 需要转化 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 | `` SELECT DISTINCT t.`id` FROM `t_topic` t WHERE t.`id` IS NOT NULL `` |
| QueryTest.java#query58 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`id` … `` |
| QueryTest.java#query59 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询 |  |
| QueryTest.java#query60 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询 |  |
| QueryTest.java#query72 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`score`,t.`status` AS `status1`,t.`order`,t.`is_top`,t.`top` FROM `t_bl… `` |
| QueryTest.java#query73 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`score`,t.`status` AS `status1`,t.`order`,t.`is_top`,t.`top` FROM `t_bl… `` |
| QueryTest.java#query74 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`score`,t.`status` AS `status1`,t.`order`,t.`is_top`,t.`top` FROM `t_bl… `` |
| QueryTest.java#query75 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`order` AS `score` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`id` = ?… `` |
| QueryTest.java#query76 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`status` AS `status1`,t.`order`,t.`is_top`,t.`top` FROM `t_blog` t WHER… `` |
| QueryTest.java#query82 | 可移植 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query83 | 可移植 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query83_1 | 可移植 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query84 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；条件成立才排：写成两条链里挑一条 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query85 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；条件成立才排：写成两条链里挑一条 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query86 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；条件成立才排：写成两条链里挑一条 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query87 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；条件成立才排：写成两条链里挑一条 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query88 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；条件成立才排：写成两条链里挑一条 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query88_1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；条件成立才排：写成两条链里挑一条 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest.java#query90_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query92 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query93 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query94 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query95 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query96 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query97 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query98 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query100 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合；avg 一律是 ?f64 |  |
| QueryTest.java#query101 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query101_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query102 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query102_2 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query108 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest10.java#test223 | 可移植 | 已核对 | tests/java_query_test.bsl conditions；and / or 套几层 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `title` <> ? AND … `` |
| QueryTest11.java#testx2 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、query_test24 | `` SELECT t.`order` AS `score` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`id` = ?… `` |
| QueryTest11.java#testx3 | 可移植 | 已核对 | tests/java_query_test.bsl basic、query_test24 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest11.java#testx4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；子查询的个数、和，当一列也当条件 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time`,(SELECT COUNT(*) FROM `t_blog`… `` |
| QueryTest11.java#testx6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；先写好条件的查询直接当子查询的源：first.any(…) | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE EXISTS(… `` |
| QueryTest11.java#testx7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；先写好条件的查询直接当子查询的源：first.any(…) | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE NOT EXI… `` |
| QueryTest11.java#testx8 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；先写好条件的查询直接当子查询的源：first.any(…) | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`id` … `` |
| QueryTest11.java#testx10 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；先写好条件的查询直接当子查询的源：first.any(…) | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`id` … `` |
| QueryTest11.java#testx11 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；枚举当整数、带默认值（按库里存的数送） | `` SELECT t.`id`,t.`stars`,t.`title`,t.`topic_type`,t.`create_time` FROM `t_topic_t… `` |
| QueryTest11.java#testx12 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；枚举当整数、带默认值（按库里存的数送） | `` SELECT CAST(t.`topic_type` AS SIGNED) FROM `t_topic_type` t `` |
| QueryTest11.java#testx12_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；枚举当整数、带默认值（按库里存的数送） | `` SELECT CAST(t.`topic_type` AS SIGNED) FROM `t_topic_type` t LIMIT 1 `` |
| QueryTest11.java#testx13 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；枚举当整数、带默认值（按库里存的数送） | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testx22 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；空白用 .trim() == "" 判断 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest11.java#testx23 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；子查询的个数、和，当一列也当条件 | `` SELECT t.`id` AS `value1`,t.`url` AS `value2` FROM `t_blog` t WHERE t.`deleted` … `` |
| QueryTest11.java#testx24 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；子查询的个数、和，当一列也当条件 | `` SELECT t.`id` AS `value1`,t.`url` AS `value2`,(SELECT COUNT(*) FROM `t_topic` t1… `` |
| QueryTest11.java#testOrder2 | 不合适 | 不移植 | 对枚举的编号做 LIKE 没有意义：用 == 或者 in | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testOrder3 | 不合适 | 不移植 | 对枚举的编号做 LIKE 没有意义：用 == 或者 in | `` SELECT t.`id` AS `id`,t.`title` AS `name` FROM `t_topic_type` t WHERE t.`topic_t… `` |
| QueryTest12.java#testDraft23 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 |  |
| QueryTest12.java#testOr26 | 可移植 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest12.java#testNum4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT ((t.`star` * t.`score`) + t.`score`) FROM `t_blog` t WHERE t.`deleted` = … `` |
| QueryTest12.java#testNum5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT ((t.`star` * t.`score`) + ?) FROM `t_blog` t WHERE t.`deleted` = ? `` |
| QueryTest12.java#testFetchSub2 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；一对一的列、整行直接选：s.class、s.address.address | `` SELECT t.`id`,t.`class_id`,t.`name`,t1.`id`,t1.`name`,t2.`address` FROM `my_scho… `` |
| QueryTest12.java#testFetchSub3 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；一对一的列、整行直接选：s.class、s.address.address | `` SELECT t.`id`,t.`class_id`,t.`name`,t1.`id`,t1.`name`,t2.`address` FROM `my_scho… `` |
| QueryTest12.java#testDoc11 | 可移植 | 已核对 | tests/exec_test.bsl 关系的条件、skip_interceptors；沿关系关掉软删除写在关系上：.skip_interceptors | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest12.java#testDoc12 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；只关一张表的软删除写 skipping("softDelete")，整条查询的写 with_deleted() | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testDoc13 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；只关一张表的软删除写 skipping("softDelete")，整条查询的写 with_deleted() | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testDoc14 | 可移植 | 已核对 | tests/java_query_test.bsl basic；一个切片直接 in，不用自己分批 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest12.java#testDoc18 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest12.java#testDoc20 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest13.java#orderTest2 | 可移植 | 已核对 | tests/java_query_test.bsl derived_and_pieces；选几列成匿名结构体 | `` SELECT t.`id` AS `blogId`,t.`create_time` AS `dateTime` FROM `t_blog` t WHERE t.… `` |
| QueryTest14.java#test111 | 不合适 | 不移植 | 拿到底层的查询对象按字符串列名加条件；我们直接在同一条链上写 |  |
| QueryTest15.java#testSimple | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT `id`,`first_name`,`last_name`,`birthday`,CONCAT(`first_name`,`last_name`)… `` |
| QueryTest15.java#test1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT `id`,`first_name`,`last_name`,`birthday`,CONCAT(`first_name`,`last_name`)… `` |
| QueryTest15.java#test1_1 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；计算属性里数关系的行 | `` SELECT t.`id`,t.`name`,(SELECT COUNT(t1.`id`) AS `id` FROM `school_student` t1 W… `` |
| QueryTest15.java#testSubqueryAnonymous | 需要转化 | 已核对 | tests/java_relation_test.bsl school；计算属性里数关系的行 | `` SELECT t3.`a` AS `a`,t3.`b` AS `b`,t3.`sc` AS `sc` FROM (SELECT t.`id` AS `a`,t.… `` |
| QueryTest15.java#test7 | 不合适 | 不移植 | 按字符串写列名、没有类型的表：用 sql_query | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` = ? `` |
| QueryTest15.java#testCaseSubAggregate | 需要转化 | 已核对 | tests/java_relation_test.bsl school；计算属性里数关系的行 | `` SELECT `id`,`name` FROM `school_class` `` |
| QueryTest15.java#test12234 | 可移植 | 已核对 | tests/java_query_test.bsl date_parts；三家各跑一遍，不比 SQL 文本 |  |
| QueryTest15.java#testColumn1 | 可移植 | 已核对 | tests/java_query_test.bsl functions、query_test24；选哪几列写在 select 里 | `` SELECT t.`create_time` FROM `t_topic` t `` |
| QueryTest15.java#testColumn2 | 可移植 | 已核对 | tests/java_query_test.bsl functions、query_test24；选哪几列写在 select 里 | `` SELECT t.`stars` FROM `t_topic` t LIMIT 1 `` |
| QueryTest16.java#test8 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；软删除只对一张表关 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest16.java#test14 | 可移植 | 已核对 | tests/java_role_test.bsl either；关系上的条件和别的条件取或 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t LE… `` |
| QueryTest17.java#test11 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；换了名字的列接着筛 | `` SELECT t.`id`,t.`title` FROM `t_topic` t WHERE t.`title` = ? `` |
| QueryTest17.java#testxxx9 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；枚举列 |  |
| QueryTest17.java#xxx | 可移植 | 已核对 | tests/java_query_test.bsl basic；按主键 |  |
| QueryTest17.java#testSubFrom | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；换了名字的列接着筛 |  |
| QueryTest17.java#testSubFrom1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；换了名字的列接着筛 |  |
| QueryTest18.java#test1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` IS NULL `` |
| QueryTest18.java#test2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` IS NULL `` |
| QueryTest18.java#testMaxEnum | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT MAX(t.`topic_type`) FROM `t_topic_type` t `` |
| QueryTest18.java#test125 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#testResultSizeLimit1 | 不合适 | 不移植 | 不做单独的上限开关：写 take(n + 1)，满了就是超了 |  |
| QueryTest18.java#testDraft | 可移植 | 已核对 | tests/java_query_test.bsl joined、query_test12；要哪几列、叫什么名字直接写在 select 里 |  |
| QueryTest18.java#testStarStr | 可移植 | 已核对 | tests/java_query_test.bsl query_test18；一列按两种类型用：条件、排序里 as 转 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#testFETCHER | 可移植 | 已核对 | tests/java_query_test.bsl joined、query_test12；要哪几列、叫什么名字直接写在 select 里 | `` SELECT t.`id`,t.`stars` FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest18.java#autoFalse | 需要转化 | 已核对 | tests/java_query_test.bsl joined、query_test12；要哪几列、叫什么名字直接写在 select 里 |  |
| QueryTest18.java#testEnum | 可移植 | 已核对 | tests/java_query_test.bsl query_test7 |  |
| QueryTest18.java#andTest | 可移植 | 已核对 | tests/java_query_test.bsl conditions |  |
| QueryTest18.java#testFinal | 需要转化 | 已核对 | tests/exec_test.bsl table_hint；表后面跟一段 SQL：.table_hint("FINAL") | `` SELECT a.`id`,a.`create_time`,a.`update_time`,a.`create_by`,a.`update_by`,a.`del… `` |
| QueryTest19.java#testTime | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、basic | `` SELECT t.`create_time` FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest19.java#testTime1 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、basic | `` SELECT ? FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest19.java#aaa | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere |  |
| QueryTest19.java#aaa1 | 不合适 | 不移植 | 实体写错了启动时报：我们编译期就报 | `` SELECT `id`,`name`,`age` FROM `a`.`dbo`.`my_user` `` |
| QueryTest19.java#testConcat | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere |  |
| QueryTest2.java#query1232 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`crea… `` |
| QueryTest2.java#groupTest9 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#groupTest10 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#groupTest10_1 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#groupTest11 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#groupTest12 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#groupTest13 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#query13x | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest2.java#query14x | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest2.java#query143x | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest2.java#queryMultiFrom1 | 可移植 | 已核对 | tests/java_query_test.bsl joined_limits：连接以后分组、排序、取几行 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t , `t_topic` t… `` |
| QueryTest20.java#testFullSingleAllColumns | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；不写 select 或 select b 都是整行 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest20.java#testFullSingleAllColumns1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；不写 select 或 select b 都是整行 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest20.java#testFullSingleAllColumns2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；不写 select 或 select b 都是整行 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest20.java#testFullSingleAllColumns3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；不写 select 或 select b 都是整行 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest20.java#testFullSingleSomeColumns1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；选几列写成匿名结构体 | `` SELECT t.`id`,t.`star`,t.`status` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`c… `` |
| QueryTest20.java#testFullSingleSomeColumns2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；选几列写成匿名结构体 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest20.java#testFullSingleSomeColumns3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；选几列写成匿名结构体 | `` SELECT t.`id` AS `id`,t.`title` AS `title`,t.`star` AS `star` FROM `t_blog` t WH… `` |
| QueryTest20.java#testFullSingleColumns1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；默认值写 ?? | `` SELECT t.`id` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`content` LIKE ? AND t… `` |
| QueryTest20.java#testFullSingleColumns2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；默认值写 ?? | `` SELECT t.`id` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`content` LIKE ? AND t… `` |
| QueryTest20.java#testWhere1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；数字的列当文字找：(b.star as []const u8).contains | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest20.java#testWhere2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；数字的列当文字找：(b.star as []const u8).contains | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `title` LIKE ? AN… `` |
| QueryTest21.java#joinOrderTest | 可移植 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest21.java#testOrderBy | 需要转化 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest21.java#testOrderBy3 | 可移植 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest22.java#testBigDecimal | 可移植 | 已核对 | tests/java_query_test.bsl query_test12、by_sort | `` SELECT t.`score` FROM `t_blog` t WHERE t.`deleted` = ? `` |
| QueryTest22.java#testAdd | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12、by_sort | `` SELECT MAX((t.`star` + ?)) FROM `t_blog` t WHERE t.`deleted` = ? `` |
| QueryTest23.java#testAddMulty | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23；(a + b) / c 的括号，和内存里算的比 | `` SELECT ((t.`order` + t.`star`) / t.`score`) AS `value1` FROM `t_blog` t WHERE t.… `` |
| QueryTest23.java#testPageDistinct2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；去重以后再数、再取一页 | `` SELECT DISTINCT t.`code` AS `value1`,t1.`name` AS `value2` FROM `doc_bank_card` … `` |
| QueryTest23.java#testaaa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23 |  |
| QueryTest23.java#testJoin | 可移植 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide |  |
| QueryTest23.java#testJoin1 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide |  |
| QueryTest23.java#testOrderSQL | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest23.java#testLt | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23；% 和 _ 是普通的字 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest23.java#filterOn1 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、few；关系上固定的条件写在关系图里（.where），用的地方直接走关系 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t INNER… `` |
| QueryTest23.java#filterOn2 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、few；关系上固定的条件写在关系图里（.where），用的地方直接走关系 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t `` |
| QueryTest23.java#filterOn5 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、few；关系上固定的条件写在关系图里（.where），用的地方直接走关系 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t INNER… `` |
| QueryTest24.java#test11 | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test12 | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#testx13 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；枚举（库里存整数）的最大、最小 | `` SELECT t.`topic_type` FROM `t_topic_type` t LIMIT 1 `` |
| QueryTest24.java#testx16 | 不合适 | 不移植 | find 的主键不能是 null，编译期就报 | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest24.java#testx17 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#testEnum | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；枚举（库里存整数）的最大、最小 | `` SELECT t.`topic_type` AS `topic_type` FROM `t_topic_type` t `` |
| QueryTest25.java#test11 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；选几列、选好的列接着筛 |  |
| QueryTest25.java#test12 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；选几列、选好的列接着筛 |  |
| QueryTest25.java#tupleTest7 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1`,t.`create_time` AS `value2` FROM `t_blog` t WHERE t.`d… `` |
| QueryTest25.java#testMap | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；选几列、选好的列接着筛 | `` SELECT t1.`aa` AS `aa`,t1.`bb` AS `bb` FROM (SELECT t.`id` AS `aa`,t.`star` AS `… `` |
| QueryTest25.java#testMap1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；选几列、选好的列接着筛 | `` SELECT t1.`aa` AS `aa`,t1.`bb` AS `bb` FROM (SELECT t.`id` AS `aa`,t.`star` AS `… `` |
| QueryTest25.java#testList | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；两张表的列拼成一个匿名结构体 |  |
| QueryTest25.java#testOnlyIgnore | 不合适 | 不移植 | 没有“除了这几列”的写法：要的列写出来 | `` SELECT t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t `` |
| QueryTest25.java#testOnlyIgnore2 | 不合适 | 不移植 | 没有“除了这几列”的写法：要的列写出来 | `` SELECT t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t `` |
| QueryTest25.java#testOnlyIgnore3 | 不合适 | 不移植 | 没有“除了这几列”的写法：要的列写出来 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t `` |
| QueryTest26.java#testQuery | 可移植 | 已核对 | tests/exec_test.bsl @Encrypted 两条；加密的列：能比的写明 .deterministic()，不能的编译期就报 | `` SELECT `id`,`name`,AES_DECRYPT(from_base64(`phone`),?) AS `phone` FROM `sys_user… `` |
| QueryTest26.java#testFindInSet | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；text.csv_has | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest26.java#testaa1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11、joined；选成匿名结构体 | `` SELECT t.`id` AS `title`,t.`title` AS `id` FROM `t_topic` t WHERE t.`id` IS NOT … `` |
| QueryTest26.java#testSetConstant | 可移植 | 已核对 | tests/java_query_test.bsl query_test11、joined；选成匿名结构体 |  |
| QueryTest26.java#switchCase | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest26.java#test11 | 可移植 | 已核对 | tests/java_bank_test.bsl by_relation | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| QueryTest26.java#test22 | 可移植 | 已核对 | tests/java_bank_test.bsl by_relation | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| QueryTest26.java#testMaxInCaluse | 不合适 | 不移植 | Oracle 的 IN 最多一千个；三家没有这个限制 | `` SELECT \ `` |
| QueryTest27.java#testRandom | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；nums.random() | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` ORDER BY RAND() ASC `` |
| QueryTest27.java#selectAllMap | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；nums.random() | `` SELECT t.`id` AS `id`,t.`create_time` AS `createTime`,t.`update_time` AS `update… `` |
| QueryTest27.java#testAAA | 需要转化 | 已核对 | tests/exec_test.bsl one_of_many；关系上要不要管软删除写在关系图里 | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest27.java#testAAA1 | 可移植 | 已核对 | tests/exec_test.bsl one_of_many；关系上要不要管软删除写在关系图里 | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest27.java#testMap2 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts；选成匿名结构体 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t `` |
| QueryTest27.java#testDerivedTable1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；条件要不要推到里面由库优化 | `` SELECT t1.`score` AS `score`,t1.`status1` AS `status1`,t1.`order` AS `order`,t1.… `` |
| QueryTest28.java#testNoValueConverter1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；JSON 的列 | `` SELECT `id`,`stars`,`title`,`title2`,`topic_type`,`create_time` FROM `t_topic_ty… `` |
| QueryTest28.java#test | 不合适 | 不移植 | 按字符串的列名拼查询：用 sql_query / table() 的白名单 |  |
| QueryTest28.java#testInterceptor1 | 可移植 | 已核对 | tests/exec_test.bsl case_10、case_24；no_interceptor；关系上的拦截器跟着关 | `` SELECT `id`,`name` FROM `m8_interceptor` WHERE 1=1 `` |
| QueryTest3.java#testLambda3 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 |  |
| QueryTest3.java#testProperty3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3 |  |
| QueryTest3.java#testSelfPredicate1 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest3.java#testSample | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3 |  |
| QueryTest3.java#queryBasic1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3 | `` SELECT t.`id` FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest3.java#queryBasic2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3 | `` SELECT t.`stars` FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest3.java#queryToList1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3 |  |
| QueryTest3.java#orTest | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`title` LIKE ? O… `` |
| QueryTest3.java#extendsUserTest | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| QueryTest3.java#testGenericKey | 可移植 | 已核对 | tests/java_query_test.bsl query_test3；where_key：键的类型跟着实体，不用另写泛型的 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` LIMIT 1 `` |
| QueryTest3.java#testGenericKey1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3；where_key：键的类型跟着实体，不用另写泛型的 |  |
| QueryTest4.java#testSQLFunc3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT DATE_FORMAT(t.`create_time`,'%Y/%m/%d') FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest4.java#testSQLFunc4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT DATE_FORMAT(t.`create_time`,'%Y-%m-%d') FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest4.java#testSQLFunc5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 |  |
| QueryTest4.java#testSQLFunc6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 |  |
| QueryTest4.java#testSQLFunc10 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT CONCAT(t.`stars`,t.`id`) AS `title` FROM `t_topic` t WHERE t.`id` = ? ORD… `` |
| QueryTest5.java#test1 | 可移植 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接 | `` SELECT * FROM (select 1) t `` |
| QueryTest7.java#forEachTest1 | 不合适 | 不移植 | 实体上不进库的字段（alias）：basalt 的实体只有列，别的放自己的结构体 |  |
| QueryTest7.java#testBank1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`id` IS NOT NULL… `` |
| QueryTest7.java#testBank2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`id` IS NULL OR … `` |
| QueryTest7.java#testEmpty1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`id` IS NOT NULL… `` |
| QueryTest7.java#testEmpty2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`id` IS NULL OR … `` |
| QueryTest7.java#testQuery9 | 可移植 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`id` IS NULL OR … `` |
| QueryTest9.java#selectCount1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；count() | `` SELECT COUNT(*) FROM `t_topic` WHERE `id` = ? `` |
| QueryTest9.java#testDsl4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test9、query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (`id` IS NULL OR … `` |
| QueryTest9.java#testQuery7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9、query_test7 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTestRelationTest.java#test3 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层的条件、列；没给值不筛 | `` SELECT `id`,`com_id`,`user_id`,`gw` FROM `my_com_user` `` |
| QueryTestRelationTest.java#relationTest0_1 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；空文字当条件是照写比较，要不筛自己写 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest0_x | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；Java 写原生片段的几处直接写表达式 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest1 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；空文字当条件是照写比较，要不筛自己写 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest2 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；空文字当条件是照写比较，要不筛自己写 | `` SELECT t.`id` AS `value1`,t1.`gw` AS `value2` FROM `my_sign_up` t LEFT JOIN `my_… `` |
| QueryTestRelationTest.java#relation11 | 可移植 | 已核对 | tests/java_relation_test.bsl school；计算属性：student_count(c) 是普通函数 | `` SELECT (SELECT COUNT(t1.`id`) AS `id` FROM `school_student` t1 WHERE t1.`class_i… `` |
| QueryTestRelationTest.java#testDirectWhere1 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层直接写 a.city.province.name，不用另配“直达”的关系 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#testDirectWhere2 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层直接写 a.city.province.name，不用另配“直达”的关系 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#testDirectWhere3 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层直接写 a.city.province.name，不用另配“直达”的关系 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| Relation2Test.java#test | 可移植 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`class_id`,t.`name` FROM `my_school_student` t LEFT JOIN `school… `` |
| Relation2Test.java#test1 | 可移植 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`class_id`,t.`name` FROM `my_school_student` t LEFT JOIN `school… `` |
| Relation2Test.java#test2 | 可移植 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`class_id`,t.`name` FROM `my_school_student` t LEFT JOIN `school… `` |
| Relation2Test.java#test3 | 可移植 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`class_id`,t.`name` FROM `my_school_student` t LEFT JOIN `my_sch… `` |
| Relation2Test.java#test7 | 需要转化 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE IFNULL((SELECT SUM(CAST(t1… `` |
| Relation2Test.java#test9 | 需要转化 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE IFNULL((SELECT SUM(CAST(t1… `` |
| Relation2Test.java#test9_1 | 需要转化 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE IFNULL((SELECT SUM(CAST(t1… `` |
| RelationTest.java#schoolTest2 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`class_id`,t.`name` FROM `school_student` t LEFT JOIN `school_cl… `` |
| RelationTest.java#testSub | 可移植 | 已核对 | tests/java_relation_test.bsl 选导航到的行 | `` SELECT t1.`id`,t1.`name` FROM `school_student` t LEFT JOIN `school_class` t1 ON … `` |
| RelationTest.java#testSub1 | 可移植 | 已核对 | tests/java_relation_test.bsl 选导航到的行 | `` SELECT t1.`name` FROM `school_student` t LEFT JOIN `school_class` t1 ON t1.`id` … `` |
| RelationTest.java#testSub2 | 可移植 | 已核对 | tests/java_fork_test.bsl round_trip | `` SELECT t2.`id`,t2.`class_id`,t2.`name` FROM `school_student` t LEFT JOIN `school… `` |
| SubJoinTest.java#testSubJoinSumBigDecimal | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinSumBigDecimal2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinSumBigDecimalDistinct | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(DISTINCT t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `… `` |
| SubJoinTest.java#testSubJoinSumBigDecimalDistinct2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(DISTINCT t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `… `` |
| UpdateTest2.java#test11 | 需要转化 | 已核对 | query/model/entity_test.bsl 元数据：列名、长度、唯一；列名和字段名不一样：.named("abc") | `` SELECT t.\ `` |
| doc/DocTest1.java#test1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；find_or_error、按主键取 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| doc/DocTest1.java#test2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；find_or_error、按主键取 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| doc/DocTest1.java#testBlog4 | 可移植 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层的关系选出来 | `` SELECT t1.`name` AS `value1`,t3.`name` AS `value2` FROM `test_self` t LEFT JOIN … `` |
| mysql8/CTETest.java#cteTest3 | 可移植 | 已核对 | tests/java_role_test.bsl named；起名的查询能连、能走关系；原件的“视图实体”就是一条起了名的查询 | `` WITH `m8_user_temp` AS (SELECT t.`id`,t.`name` FROM `m8_user` t WHERE t.`age` IS… `` |
| mysql8/IncludeConditionTest.java#testInclude1 | 需要转化 | 已核对 | tests/java_relation_test.bsl included；把关系的行一起取出来 | `` SELECT `id`,`name`,`version` FROM `my_task` `` |
| mysql8/IncludeConditionTest.java#testInclude2 | 需要转化 | 已核对 | tests/java_relation_test.bsl included；把关系的行一起取出来 | `` SELECT `id`,`name`,`version` FROM `my_task` WHERE `id` = ? `` |
| mysql8/M8BankTest.java#test1 | 可移植 | 已核对 | tests/java_bank_test.bsl cards | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/M8BankTest.java#test2 | 可移植 | 已核对 | tests/java_bank_test.bsl cards | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/M8BankTest.java#test3 | 可移植 | 已核对 | tests/java_bank_test.bsl cards | `` SELECT t1.`name` AS `value1`,t2.`name` AS `value2`,t.`code` AS `value3` FROM `t_… `` |
| mysql8/M8BankTest.java#test6 | 可移植 | 已核对 | tests/java_bank_test.bsl first；第一张卡的列写成标量子查询 order_by(…).select(…).first()，Java 版是 ROW_NUMBER 的派生表再 LEFT JOIN；结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountTest4 | 可移植 | 已核对 | tests/java_bank_test.bsl first | `` SELECT t.`name` AS `value1`,t3.`code` AS `value2`,t4.`name` AS `value3` FROM `t_… `` |
| mysql8/M8BankTest.java#whereSubQuery6 | 需要转化 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#whereSubQuery6_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#whereSubQuery7 | 需要转化 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#fromSubQuery1 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；查询接着 where 就是当派生表 | `` SELECT t1.`value1` AS `value1`,t1.`value2` AS `value2`,t1.`value3` AS `value3` F… `` |
| mysql8/M8BankTest.java#includeSubQuery2 | 可移植 | 已核对 | tests/java_bank_test.bsl nested | `` SELECT t.`name` AS `vo1`,t.`id` AS `vo2`,t.`phone` AS `vo3`,t.`id` AS `__relatio… `` |
| mysql8/M8BankTest.java#includeSubQuery3 | 可移植 | 已核对 | tests/java_bank_test.bsl nested | `` SELECT t.`name` AS `vo1`,t.`id` AS `vo2`,t.`phone` AS `vo3`,t.`id` AS `__relatio… `` |
| mysql8/M8BankTest.java#includeSubQuery5 | 需要转化 | 已核对 | tests/java_bank_test.bsl nested | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t `` |
| mysql8/M8BankTest.java#dynamicPartition | 需要转化 | 已核对 | tests/java_bank_test.bsl grouped |  |
| mysql8/M8BankTest.java#testFirstElementInnerJoin | 需要转化 | 已核对 | tests/java_bank_test.bsl first | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t INN… `` |
| mysql8/M8BankTest.java#testUserAutoSubQueryToGroupJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl first | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#testFirst | 需要转化 | 已核对 | tests/java_bank_test.bsl first | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time`,t3.`code` AS `__part__c… `` |
| mysql8/M8BankTest.java#testFirst2 | 需要转化 | 已核对 | tests/java_bank_test.bsl first | `` SELECT t.`name` AS `value1`,t3.`code` AS `value2` FROM `t_sys_user` t LEFT JOIN … `` |
| mysql8/M8Test1.java#testQuery | 需要转化 | 已核对 | tests/java_fork_test.bsl mixed；整行带一列：.{ .post = p, .owner = p.user.name } | `` SELECT t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time`,t1.`name` AS `__part_… `` |
| mysql8/M8Test1.java#testQuery2 | 可移植 | 已核对 | tests/java_relation_test.bsl included；整行带上关系的列：.{ .card = c, .bank = c.bank.name } | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time`,t1.`name` AS `… `` |
| mysql8/M8Test1.java#userTest | 可移植 | 已核对 | tests/java_query_test.bsl query_test4；或、IN、关键字 | `` SELECT `id`,`sex`,`age`,`user_name` FROM `m8_user_test` WHERE `id` >= ? AND (`se… `` |
| mysql8/ManyJoinTest.java#testElement4 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined；element(i) 写 select(…).at(i)，没有给 null | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many9 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`user_id`,t.`user_name`,t.`user_age`,t.`create_time` FROM `m8_user2` t … `` |
| mysql8/ManyJoinTest.java#partitionByFirst | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#partitionByFirst2 | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#testLastCard | 可移植 | 已核对 | tests/java_bank_test.bsl first |  |
| mysql8/MySQL8Test2.java#testJoin | 可移植 | 已核对 | tests/java_bank_test.bsl cards、wide | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/MySQL8Test2.java#testOrderCaseWhen1 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；按第一张卡的一列排 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test2.java#testOrderCaseWhen2 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；按第一张卡的一列排 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test2.java#testParentNull | 可移植 | 已核对 | tests/java_bank_test.bsl cards、wide | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/MySQL8Test3.java#testQueryFirstLimit3 | 可移植 | 已核对 | tests/exec_test.bsl one_of_many；tests/java_bank_test.bsl first | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test3.java#testQueryFirstLimit4 | 可移植 | 已核对 | tests/exec_test.bsl one_of_many；tests/java_bank_test.bsl first | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test4.java#testPartition | 可移植 | 已核对 | tests/java_bank_test.bsl some_card；第 n 张的每一列写 .order_by(…).select( | `` SELECT t.`id` AS `value1`,t.`name` AS `value2`,t3.`code` AS `value3`,t3.`type` A… `` |
| mysql8/MySQL8Test4.java#testTimeAfterNull1 | 可移植 | 已核对 | tests/java_bank_test.bsl some_card；没给值就不筛写在条件里：least == null or … | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` WHERE `create_t… `` |
| mysql8/MySQL8Test4.java#testTimeBeforeNull1 | 可移植 | 已核对 | tests/java_bank_test.bsl some_card；没给值就不筛写在条件里：least == null or … | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` WHERE `create_t… `` |
| mysql8/MySQL8Test4.java#testAll4 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；any(…) and where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/MySQL8Test4.java#testAll5 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；any(…) and where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test4.java#includeOneTest2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；嵌套投影里 take(1)；关系上固定第一行是 query.one_of_many | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test4.java#testSelect | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；换名字的列接着筛 | `` SELECT t1.`id`,t1.`phone` AS `phone`,t1.`age` FROM (SELECT t.`id`,t.`name` AS `p… `` |
| mysql8/MySQL8Test4.java#testSelect1 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；换名字的列接着筛 | `` SELECT t1.`id`,t1.`phone` AS `phone`,t1.`age` FROM (SELECT t.`id`,t.`name` AS `p… `` |
| mysql8/MySQL8Test5.java#configurationLogicDelete | 可移植 | 已核对 | tests/tables_test.bsl 软删除的列；col.boolean().soft_delete() | `` SELECT `id`,`name`,`deleted` FROM `my_config_logic` WHERE `deleted` = ? `` |
| mysql8/MySQL8Test5.java#interceptorTest1 | 可移植 | 已核对 | tests/exec_test.bsl case_10；no_interceptor / use_interceptor / Toggle.skip_all()，受保护的只能按名字关 | `` SELECT `id`,`name`,`age`,`create_time` FROM `m8_user` WHERE 1=1 `` |
| mysql8/MySQL8Test5.java#interceptorTest2 | 可移植 | 已核对 | tests/exec_test.bsl case_10；no_interceptor / use_interceptor / Toggle.skip_all()，受保护的只能按名字关 | `` SELECT `id`,`name`,`age`,`create_time` FROM `m8_user` WHERE 1=1 `` |
| mysql8/MySQL8Test5.java#interceptorTest3 | 可移植 | 已核对 | tests/exec_test.bsl case_10；no_interceptor / use_interceptor / Toggle.skip_all()，受保护的只能按名字关 | `` SELECT `id`,`name`,`age`,`create_time` FROM `m8_user` WHERE 1=1 `` |
| mysql8/MySQL8Test5.java#interceptorTest4 | 可移植 | 已核对 | tests/exec_test.bsl case_10；no_interceptor / use_interceptor / Toggle.skip_all()，受保护的只能按名字关 | `` SELECT `id`,`name`,`age`,`create_time` FROM `m8_user` `` |
| mysql8/MySQL8Test5.java#interceptorTest5 | 可移植 | 已核对 | tests/exec_test.bsl case_10；no_interceptor / use_interceptor / Toggle.skip_all()，受保护的只能按名字关 | `` SELECT `id`,`name`,`age`,`create_time` FROM `m8_user` `` |
| mysql8/MySQL8Test5.java#interceptorTest6 | 可移植 | 已核对 | tests/exec_test.bsl case_10；no_interceptor / use_interceptor / Toggle.skip_all()，受保护的只能按名字关 | `` SELECT `id`,`name`,`age`,`create_time` FROM `m8_user` `` |
| pgsql/NamedEnumTest.java#test1 | 需要转化 | 已核对 | tests/java_entity_test.bsl names；col.of(枚举) 按名字存 | `` SELECT \ `` |
| pgsql/QueryTest.java#query1 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT \ `` |
| pgsql/QueryTest.java#query2 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT \ `` |
| pgsql/QueryTest.java#query3 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT 1 FROM \ `` |
| pgsql/QueryTest.java#query4 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT 1 as id FROM \ `` |
| pgsql/QueryTest.java#query5 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT \ `` |
| pgsql/QueryTest.java#query6 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT \ `` |
| pgsql/QueryTest.java#query8 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT CONCAT(t.\ `` |
| pgsql/QueryTest.java#query9 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT CONCAT(t.\ `` |
| pgsql/QueryTest19.java#testMapChain | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；选好再筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest19.java#testMapChain2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；选好再筛 | `` SELECT t1.\ `` |
| sqlite/SQLiteTest.java#testQuery | 可移植 | 已核对 | tests/exec_test.bsl；三个库同一批用例，区间写 a <= x and x <= b |  |
| sqlite/SQLiteTest.java#testQuery1 | 可移植 | 已核对 | tests/exec_test.bsl；三个库同一批用例，区间写 a <= x and x <= b |  |
| fork/dialect/DialectEntrySqlTest.java#mysqlJsonPredicatesInWhere | 可移植 | 已核对 | tests/java_json_test.bsl predicates；元素在不在写 tags.any(…)，三个库一样 | `` SELECT  `` |
| fork/dialect/DialectEntrySqlTest.java#mysqlPredicateRespectsOrGroup | 可移植 | 已核对 | tests/java_bank_test.bsl own_functions；@SqlFn 写的函数在条件、排序、或条件、关系的 any 里都能用 | `` SELECT  `` |
| fork/dialect/DialectEntrySqlTest.java#mysqlFullTextAgainstAndScore | 可移植 | 已核对 | mysql/exec_test.bsl MySQL 专属函数；my.search / search_boolean / search_rank | `` SELECT t.`id` AS `value1`,MATCH(t.`name`) AGAINST(? IN NATURAL LANGUAGE MODE) AS… `` |
| fork/dialect/DialectEntrySqlTest.java#pgJsonbPredicates | 可移植 | 已核对 | tests/java_json_test.bsl predicates；元素在不在写 tags.any(…)，三个库一样 | `` SELECT \ `` |
| fork/dialect/DialectEntrySqlTest.java#wrongDialectFailsWhenTheExpressionIsBuilt | 可移植 | 已核对 | tests/exec_test.bsl case_45；这个库没有写法的函数报 unsupported |  |
| fork/dialect/DialectEntrySqlTest.java#userDefinedValueFunctionChainsLikeBuiltIns | 可移植 | 已核对 | tests/java_bank_test.bsl own_functions；@SqlFn 写的函数在条件、排序、或条件、关系的 any 里都能用 | `` SELECT  `` |

### 分组与 having（`query.group`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| EntityQueryAggregateTest5.java#test1 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test2 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test3 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test4 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test5 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test6 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test7 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test8 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest5.java#test9 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t1.`id` FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| GeneralFunctionsTest.java#limitOrderTest1 | 可移植 | 已核对 | tests/java_query_test.bsl writes_elsewhere；取一段再排：外面再套一层 | `` SELECT t1.\ `` |
| GeneralFunctionsTest.java#limitOrderTest2 | 可移植 | 已核对 | tests/java_query_test.bsl writes_elsewhere；取一段再排：外面再套一层 | `` SELECT rt1.* FROM (SELECT rt.*, ROWNUM AS \ `` |
| QueryTest.java#query16 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS；分组结果再数、再分页 | `` SELECT COUNT(1) FROM (SELECT t1.`id` AS `id`,SUM(t1.`score`) AS `score` FROM `t_… `` |
| QueryTest.java#query16_1_2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT COUNT(1) FROM (SELECT IFNULL(t1.`id`,?) AS `id`,SUM(t1.`score`) AS `score… `` |
| QueryTest.java#query19 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS |  |
| QueryTest.java#query19_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest.java#query19_2 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest.java#query19_3 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest.java#query20 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id` AS `id`,COUNT(t.`id`) AS `id_count` FROM `t_topic` t WHERE t.`id` … `` |
| QueryTest.java#query21 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,COUNT(t.`id`) AS `id_count` FROM `t_topic` t WHERE t.`id` = ? GROU… `` |
| QueryTest.java#query43 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS |  |
| QueryTest.java#query44 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t1.`id` AS `id`,t1.`id_count` AS `id_count` FROM (SELECT t.`id` AS `id`,C… `` |
| QueryTest10.java#test2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；组上的条件写 where( | `` SELECT t.`id` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`id` = ? GROUP BY t.`i… `` |
| QueryTest10.java#test3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；组上的条件写 where( | `` SELECT t.`id` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`id` = ? GROUP BY t.`i… `` |
| QueryTest10.java#test4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；组上的条件写 where( | `` SELECT t.`id` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`id` = ? GROUP BY t.`i… `` |
| QueryTest10.java#test5 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；分组选几列再筛 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest10.java#testDraft10 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；分组选几列再筛 | `` SELECT t.`id` AS `value1`,COUNT(*) AS `value2` FROM `t_topic` t WHERE t.`title` … `` |
| QueryTest11.java#testdraft | 可移植 | 已核对 | tests/java_query_test.bsl query_test11、query_test12 | `` SELECT t.`id` AS `value1`,COUNT(*) AS `value2` FROM `t_topic` t GROUP BY t.`id` `` |
| QueryTest13.java#orderTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl derived_and_pieces；分组的结果当派生表再左连：选出来的列有名字，不用 MapKey | `` SELECT t2.`id`,t2.`stars`,t2.`title`,t2.`create_time` FROM (SELECT t.`id` AS `bl… `` |
| QueryTest13.java#orderTest1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl derived_and_pieces；分组的结果当派生表再左连：选出来的列有名字，不用 MapKey | `` SELECT t2.`id`,t2.`stars`,t2.`title`,t2.`create_time` FROM (SELECT t.`id` AS `bl… `` |
| QueryTest15.java#test4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT CEILING((timestampdiff(DAY, t.`birthday`, NOW()) / ?)) AS `value1`,CONCAT… `` |
| QueryTest18.java#test1111 | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest19.java#testUnion1 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；原生 SQL 当表再连、分组 | `` SELECT '未开始'AS task_status\n `` |
| QueryTest2.java#query122 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 | `` SELECT t.`id` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` = ? AND t.`… `` |
| QueryTest2.java#query123 | 需要转化 | 已核对 | tests/java_query_test.bsl joined_limits：连接以后分组、排序、取几行；按没分组的列排要写聚合：min / max（PostgreSQL 不收没聚合的列） | `` SELECT DISTINCT t.`id` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` = … `` |
| QueryTest2.java#groupTest | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 | `` SELECT t.`id` AS `id`,COUNT(t.`id`) AS `id_count`,SUM(t.`score`) AS `score_sum`,… `` |
| QueryTest2.java#groupTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 | `` SELECT t.`id` AS `id`,SUM(t.`score`) AS `score`,MAX(t.`publish_time`) AS `publis… `` |
| QueryTest2.java#groupTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合；g.sum_distinct / g.avg_distinct | `` SELECT t.`id` AS `id`,SUM(DISTINCT t.`score`) AS `score_sum`,COUNT(DISTINCT t.`i… `` |
| QueryTest2.java#groupTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 | `` SELECT t.`id` AS `id`,SUM(DISTINCT t.`score`),COUNT(DISTINCT t.`order`),AVG(DIST… `` |
| QueryTest2.java#groupTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 | `` SELECT t.`id` AS `id`,SUM(DISTINCT t.`score`) AS `score`,COUNT(DISTINCT t.`order… `` |
| QueryTest2.java#query122x | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 | `` SELECT t.`id` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` = ? AND t.`… `` |
| QueryTest2.java#query123x | 可移植 | 已核对 | tests/java_query_test.bsl joined_limits：连接以后分组、排序、取几行；按没分组的列排要写聚合：min / max（PostgreSQL 不收没聚合的列） | `` SELECT DISTINCT t.`id` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` = … `` |
| QueryTest20.java#testFullSingleTable | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；组上的条件写 where( | `` SELECT t1.`value1` AS `value1`,t1.`value2` AS `value2`,t1.`value3` AS `value3` F… `` |
| QueryTest20.java#testGroupJoin1 | 需要转化 | 已核对 | tests/java_query_test.bsl one_topic；派生表和 .cte("名字") | `` SELECT t.`id` AS `value1`,t3.`id_count` AS `value2` FROM `t_blog` t LEFT JOIN (S… `` |
| QueryTest20.java#testGroup | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；数字的列当文字找：(b.star as []const u8).contains | `` SELECT t.`title` AS `value1`,COUNT(*) AS `value2`,MAX(t.`create_time`) AS `value… `` |
| QueryTest20.java#testGroup1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；数字的列当文字找：(b.star as []const u8).contains | `` SELECT t.`title` AS `key`,COUNT(*) AS `id_count`,MAX(t.`create_time`) AS `create… `` |
| QueryTest21.java#testWhereGroup | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,COUNT((CASE WHEN t.`star` >= ? THEN t.`id` ELSE NUL… `` |
| QueryTest21.java#testWhereGroup1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,COUNT((CASE WHEN t.`star` >= ? THEN ? ELSE NULL END… `` |
| QueryTest21.java#testWhereGroup2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,COUNT(DISTINCT (CASE WHEN t.`star` >= ? THEN ? ELSE… `` |
| QueryTest21.java#testWhereGroup3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,COUNT(DISTINCT ?) AS `value2` FROM `t_blog` t WHERE… `` |
| QueryTest21.java#testWhereGroup4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,COUNT(DISTINCT (CASE WHEN t.`star` >= ? THEN ? ELSE… `` |
| QueryTest21.java#testWhereGroup5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,SUM((CASE WHEN t.`star` >= ? THEN t.`score` ELSE ? … `` |
| QueryTest21.java#testWhereGroup6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；g.count( | `` SELECT t.`title` AS `value1`,SUM(DISTINCT (CASE WHEN t.`star` >= ? THEN t.`score… `` |
| QueryTest22.java#testManyGroup39 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；关系上数、连一条分组的查询，两种写法结果一样 |  |
| QueryTest23.java#testaaa1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test23、joined_totals；HAVING 里去重数 |  |
| QueryTest25.java#tupleTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1` FROM `t_topic` t GROUP BY t.`id` `` |
| QueryTest25.java#tupleTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1` FROM `t_topic` t GROUP BY t.`id`,t.`title` `` |
| QueryTest25.java#tupleTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t1.`value1` AS `value1` FROM (SELECT t.`id` AS `value1` FROM `t_topic` t … `` |
| QueryTest25.java#tupleTest4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1`,COUNT(*) AS `value2` FROM `t_topic` t GROUP BY t.`id` `` |
| QueryTest25.java#tupleTest5 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1`,COUNT(*) AS `value2`,SUM(t.`stars`) AS `value3` FROM `… `` |
| QueryTest26.java#test23 | 可移植 | 已核对 | tests/java_bank_test.bsl by_relation | `` SELECT t1.`uid` AS `uid`,t1.`count` AS `count` FROM (SELECT t.`uid` AS `uid`,COU… `` |
| QueryTest26.java#test | 不合适 | 不移植 | 直接改内部的查询构造器、内存里的 Linq（那边用 std.seq） |  |
| QueryTest28.java#testQueryAggregate2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；整张表当一组：group_by( | `` SELECT COUNT(*) AS `value1`,AVG(t.`stars`) AS `value2` FROM `t_topic` t WHERE t.… `` |
| QueryTest3.java#query122 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 | `` SELECT t.`id` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` = ? AND t.`… `` |
| QueryTest3.java#query123 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：连接以后分组、右连接 | `` SELECT DISTINCT t.`id` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` = … `` |
| QueryTest7.java#testQuery10 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery11 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery12 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery13 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery14 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery15 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery16 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery17 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest7.java#testQuery18 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7 | `` SELECT t1.`id`,SUM(t1.`score`) AS `score` FROM `t_topic` t INNER JOIN `t_blog` t… `` |
| QueryTest9.java#havingQueryTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；组的条件写 where( | `` SELECT t.`id` AS `id`,COUNT(t.`id`) AS `star`,MAX(t.`id`) AS `title` FROM `t_blo… `` |
| mysql8/M8BankTest.java#testExtraFilter3 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；连一条分组的查询；CTE 的写法见 exec_test 的 cte | `` SELECT t.`name` AS `value1`,t3.`value2` AS `value2` FROM `t_bank` t LEFT JOIN (S… `` |
| mysql8/M8BankTest.java#testUserAutoSubQueryToGroupJoin3_1 | 可移植 | 已核对 | tests/java_bank_test.bsl grouped | `` SELECT t.`name` AS `value1`,COUNT((CASE WHEN t2.`__any2__` = ? THEN ? ELSE NULL … `` |
| mysql8/M8BankTest.java#testUserAutoSubQueryToGroupJoin3 | 可移植 | 已核对 | tests/java_bank_test.bsl grouped | `` SELECT t.`name` AS `value1`,COUNT((CASE WHEN IFNULL(t2.`__any2__`,?) = ? THEN ? … `` |
| mysql8/M8Test1.java#test23 | 不合适 | 不移植 | 原件给投影出来的类配了关系；我们的结果行是当场写的结构体，接着连一次用户表就行（java_bank_test counts） | `` SELECT t1.`uid` AS `uid`,t1.`count` AS `count` FROM (SELECT t.`uid` AS `uid`,COU… `` |
| fork/functions/GroupingSqlTest.java#postgresRollupAndCube | 需要转化 | 已核对 | tests/exec_test.bsl cubes；grouping.rollup / cube；MySQL 上 cube 报不支持 | `` SELECT t.\ `` |
| fork/functions/GroupingSqlTest.java#mysqlWithRollupAndNoCube | 可移植 | 已核对 | tests/exec_test.bsl cubes；grouping.rollup / cube；MySQL 上 cube 报不支持 |  |
| fork/functions/GroupingSqlTest.java#plainGroupByIsUnchanged | 不合适 | 不移植 | rollup 就写在 group_by 里，没有单独的一步 |  |
| fork/functions/GroupingSqlTest.java#rollupNeedsGroupBy | 不合适 | 不移植 | rollup 就写在 group_by 里，没有单独的一步 |  |
| fork/live/GroupingLiveTest.java#rollupAddsGrandTotal | 需要转化 | 已核对 | tests/exec_test.bsl rolls_up；小计行的键是 null | `` CREATE COLUMN TABLE  `` |

### 分页结果（`query.page`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest.java#query12 | 可移植 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS |  |
| QueryTest.java#query13 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS |  |
| QueryTest.java#query50 | 可移植 | 已核对 | tests/java_query_test.bsl 分页、去重、排序 |  |
| QueryTest11.java#testx | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；先写好条件的查询直接当子查询的源：first.any(…) |  |
| QueryTest15.java#aaa | 需要转化 | 已核对 | tests/java_query_test.bsl paged |  |
| QueryTest15.java#aaa1 | 需要转化 | 已核对 | tests/java_query_test.bsl paged |  |
| QueryTest18.java#test16 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT COUNT(DISTINCT t.`stars`) FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`d… `` |
| QueryTest18.java#test17 | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT COUNT(*) FROM (SELECT DISTINCT t.`id`,t.`stars`,t.`title`,t.`create_time`… `` |
| QueryTest18.java#textDistinct2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT DISTINCT COUNT(*) FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.`deleted` … `` |
| QueryTest18.java#testSubCountPage1 | 需要转化 | 已核对 | tests/java_bank_test.bsl counts；分页时 SELECT 里的子查询只对取出来的那几行算，三个库都是，不用先分页再选 | `` SELECT COUNT(*) FROM `easy-query-test`.`t_sys_user` WHERE `phone` <> ? `` |
| QueryTest2.java#query12x | 可移植 | 已核对 | tests/java_query_test.bsl joined_limits：连接以后分组、排序、取几行 |  |
| QueryTest21.java#searchCountPageTest | 可移植 | 已核对 | tests/exec_test.bsl page；page() 数总数；不要总数用 skip / take | `` SELECT COUNT(*) FROM `t_topic` WHERE `title` LIKE ? `` |
| QueryTest23.java#testPageDistinct | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；去重以后再数、再取一页 | `` SELECT COUNT(*) FROM (SELECT DISTINCT t.`code` AS `value1`,t1.`name` AS `value2`… `` |
| QueryTest23.java#testPageDistinct3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；去重以后再数、再取一页 | `` SELECT COUNT(DISTINCT t1.`name`) FROM `doc_bank_card` t LEFT JOIN `doc_user` t1 … `` |
| QueryTest23.java#filterOn4 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、few；关系上固定的条件写在关系图里（.where），用的地方直接走关系 | `` SELECT COUNT(*) FROM `doc_bank_card` t INNER JOIN `doc_bank` t1 ON t1.`id` = t.`… `` |
| QueryTest25.java#xxx | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；EXISTS 当一列；前半是 easy-cache |  |
| QueryTest3.java#testGenericKey2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3；where_key：键的类型跟着实体，不用另写泛型的 |  |
| QueryTest3.java#nativePage1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；of_sql：原生 SQL 当表，再筛、选、分页、数 |  |
| QueryTest3.java#nativePage3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；of_sql：原生 SQL 当表，再筛、选、分页、数 |  |
| QueryTest3.java#nativePage4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；of_sql：原生 SQL 当表，再筛、选、分页、数 |  |
| doc/DocTest.java#testTopic | 需要转化 | 已核对 | tests/java_query_test.bsl joined | `` SELECT COUNT(*) FROM `t_topic` WHERE `title` LIKE ? AND `create_time` <= ? `` |
| mysql8/ManyJoinTest.java#test16GroupJoinCombinePage | 可移植 | 已核对 | tests/java_bank_test.bsl combined | `` SELECT COUNT(*) FROM `t_sys_user` t `` |

### 显式 join（含 merge 写法）（`query.join`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryAggregateTest1.java#test1 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test2 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test3 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test4 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test5 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test6 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test7 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest1.java#test8 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test1 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test2 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test3 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test4 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test5 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test6 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test7 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryAggregateTest2.java#test8 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；右连接；换表名在 exec_test 的 with_table | `` SELECT SUM(t.`stars`) FROM `t_topic` t RIGHT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest.java#query10 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest.java#query10_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接；表的别名由 ORM 起 | `` SELECT y.`id`,y.`stars`,y.`title`,y.`create_time` FROM `t_topic` y LEFT JOIN `t_… `` |
| QueryTest.java#query11 | 可移植 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS；多个 like 用 or 写开 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest.java#query11_1 | 可移植 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest.java#query17 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT COUNT(1) FROM (SELECT t1.`create_time`,t1.`update_time`,t1.`create_by`,t1… `` |
| QueryTest.java#query26 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t1.`id`,t1.`create_time`,t1.`update_time`,t1.`create_by`,t1.`update_by`,t… `` |
| QueryTest.java#query40 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT COUNT(*) FROM `t_topic` t INNER JOIN `t_blog` t1 ON t1.`deleted` = ? AND … `` |
| QueryTest.java#query78 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t1.`title`,t1.`content`,t1.`url`,t1.`star`,t1.`publish_time`,t1.`score`,t… `` |
| QueryTest.java#query79 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t1.`id`,t1.`title`,t1.`content`,t1.`url`,t1.`star`,t1.`publish_time`,t1.`… `` |
| QueryTest.java#query80 | 不合适 | 不移植 | 列名和类型都不知道的 Map：查询的结果是编译期定的结构体；真要动态的写原生 SQL |  |
| QueryTest.java#query111 | 可移植 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序；skip / take | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest.java#query113 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query121 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest11.java#testx9 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；取一段再连、选好再连 |  |
| QueryTest12.java#testJoinSelect | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT t1.`id`,t1.`create_time`,t1.`update_time`,t1.`create_by`,t1.`update_by`,t… `` |
| QueryTest12.java#testMap1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testMap2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT t.`id`,t.`update_time`,t.`create_by`,t.`update_by`,t.`deleted`,t.`title`,… `` |
| QueryTest12.java#testLogicDeleteRecentlyTable | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；只关一张表的软删除写 skipping("softDelete")，整条查询的写 with_deleted() | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testLogicDeleteRecentlyTable1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；只关一张表的软删除写 skipping("softDelete")，整条查询的写 with_deleted() | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testDoc15 | 可移植 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testDraftInteger | 可移植 | 已核对 | tests/java_query_test.bsl joined；列是什么类型结果就是什么类型 |  |
| QueryTest12.java#testDraftInteger1 | 可移植 | 已核对 | tests/java_query_test.bsl joined；列是什么类型结果就是什么类型 |  |
| QueryTest12.java#testDoc21 | 不合适 | 不移植 | 按字符串写表名、列名、结果是 Map 的客户端：我们的查询都有类型，要自由写用原生 SQL |  |
| QueryTest14.java#testLikeColumn2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test14；一列里找另一列的文字 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest15.java#test5 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT t.`id`,t.`first_name`,t.`last_name`,t.`birthday`,CONCAT(t.`first_name`,t.… `` |
| QueryTest15.java#test6 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest18.java#test18 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest18.java#test124 | 需要转化 | 已核对 | tests/java_query_test.bsl joined、query_test12；要哪几列、叫什么名字直接写在 select 里 | `` SELECT t.`id`,t.`title`,t1.`id` AS `content`,t1.`top` AS `score` FROM `t_topic` … `` |
| QueryTest18.java#test | 需要转化 | 已核对 | tests/java_query_test.bsl joined、query_test12；要哪几列、叫什么名字直接写在 select 里 |  |
| QueryTest19.java#mapJoinFixed | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query / sql_exec | `` SELECT t.`id1` AS `id1`,t.`name1` AS `name1`,t1.`id2` AS `id2`,t1.`name2` AS `na… `` |
| QueryTest2.java#query124 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest2.java#query124_1 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest2.java#query125 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 | `` SELECT t.`id`,t1.`title`,t2.`star` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.… `` |
| QueryTest2.java#query126 | 可移植 | 已核对 | tests/java_query_test.bsl joined_limits：连接以后分组、排序、取几行 |  |
| QueryTest2.java#query113 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query121 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest20.java#testJoinMultiOn | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体，不用 Map | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest20.java#testGroupJoin3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；连一条筛过的查询 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest20.java#testMapIgnore | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体，不用 Map | `` SELECT t.`id`,t.`update_time`,t.`create_by`,t.`update_by`,t.`deleted`,t.`title`,… `` |
| QueryTest20.java#testJoinVo | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体，不用 Map | `` SELECT t.`title` AS `column1`,t1.`title` AS `column2` FROM `t_blog` t LEFT JOIN … `` |
| QueryTest20.java#testWhere3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体，不用 Map | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest24.java#aaa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24 |  |
| QueryTest25.java#testDraft | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；两张表的列拼成一个匿名结构体 | `` SELECT t1.`id`,t1.`star`,t.`title` AS `content` FROM `t_topic` t LEFT JOIN `t_bl… `` |
| QueryTest25.java#testDraft2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；两张表的列拼成一个匿名结构体 | `` SELECT t1.`id`,t1.`star`,t.`title` AS `content` FROM `t_topic` t LEFT JOIN `t_bl… `` |
| QueryTest26.java#testViewWhere | 可移植 | 已核对 | tests/java_query_test.bsl windows、ten_tables；选好再筛 |  |
| QueryTest26.java#testViewWhere2 | 可移植 | 已核对 | tests/java_query_test.bsl windows、ten_tables；选好再筛 |  |
| QueryTest26.java#testRelationOn | 可移植 | 已核对 | tests/java_bank_test.bsl by_relation；连接条件里走关系 | `` SELECT t.`aid`,t.`aname` FROM `on_relation_a` t LEFT JOIN `on_relation_b` t2 ON … `` |
| QueryTest26.java#testaa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11、joined；选成匿名结构体 | `` SELECT t.`id`,t.`update_time`,t.`create_by`,t.`update_by`,t.`deleted`,t.`title`,… `` |
| QueryTest27.java#testaaaa54 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27 |  |
| QueryTest27.java#testaaaa541 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27 |  |
| QueryTest27.java#testSave1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `ea… `` |
| QueryTest27.java#testQuery | 可移植 | 已核对 | tests/java_query_test.bsl basic | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` = ? `` |
| QueryTest27.java#testDerivedTable2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；条件要不要推到里面由库优化 | `` SELECT t2.`score` AS `score`,t2.`status1` AS `status1`,t2.`order` AS `order`,t2.… `` |
| QueryTest27.java#testDerivedTable3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；条件要不要推到里面由库优化 | `` SELECT t2.`score` AS `score`,t2.`status1` AS `status1`,t2.`order` AS `order`,t2.… `` |
| QueryTest27.java#testDerivedTable4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；条件要不要推到里面由库优化 | `` SELECT t2.`score` AS `score`,t2.`status1` AS `status1`,t2.`order` AS `order`,t2.… `` |
| QueryTest3.java#query124_4 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表；五张表 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest3.java#query124_2 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表；whereMerge 的合并写法就是收全部范围变量的 lambda | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest3.java#query125 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 | `` SELECT t.`id`,t1.`title`,t2.`star` FROM `t_topic` t LEFT JOIN `t_blog` t1 ON t1.… `` |
| QueryTest3.java#query126 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3；左连接多出来的条件写在连进来的那张表上（db.from(Blog).where(…)），先筛再左连 |  |
| QueryTest3.java#query113 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 |  |
| QueryTest3.java#query121 | 可移植 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest4.java#queryTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 |  |
| QueryTest8.java#test1 | 需要转化 | 已核对 | tests/java_fork_test.bsl chained |  |
| QueryTest8.java#testJoin5 | 可移植 | 已核对 | tests/java_joins_test.bsl join5 … join10；最后一张有软删除 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest8.java#testJoin6 | 可移植 | 已核对 | tests/java_joins_test.bsl join5 … join10；最后一张有软删除 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest8.java#testJoin7 | 可移植 | 已核对 | tests/java_joins_test.bsl join5 … join10；最后一张有软删除 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest8.java#testJoin8 | 可移植 | 已核对 | tests/java_joins_test.bsl join5 … join10；最后一张有软删除 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest8.java#testJoin9 | 可移植 | 已核对 | tests/java_joins_test.bsl join5 … join10；最后一张有软删除 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest8.java#testJoin10 | 可移植 | 已核对 | tests/java_joins_test.bsl join5 … join10；最后一张有软删除 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest9.java#selectCount2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；count() | `` SELECT COUNT(*) FROM `t_topic` t INNER JOIN `t_blog` t1 ON t1.`deleted` = ? AND … `` |
| QueryTest9.java#selectCount3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；count() | `` SELECT COUNT(*) FROM `t_topic` t INNER JOIN `t_blog` t1 ON t1.`deleted` = ? AND … `` |
| QueryTest9.java#selectThrow3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；first_or_error / single；自己的错写 (try …first()) ?? return error.x | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t INNER JOIN `t… `` |
| QueryTest9.java#selectThrow9 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；no_rows、many_rows；报错的文字由调用的人写 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t INNER JOIN `t… `` |
| QueryTest9.java#selectThrow4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；first_or_error / single；自己的错写 (try …first()) ?? return error.x | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t INNER JOIN `t… `` |
| QueryTest9.java#selectThrow5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；first_or_error / single；自己的错写 (try …first()) ?? return error.x |  |
| QueryTest9.java#selectThrow6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；first_or_error / single；自己的错写 (try …first()) ?? return error.x |  |
| QueryTest9.java#selectThrow7 | 可移植 | 已核对 | tests/java_query_test.bsl query_test9；first_or_error / single；自己的错写 (try …first()) ?? return error.x |  |
| UpdateTest.java#aaaa | 需要转化 | 已核对 | tests/java_tail_test.bsl joined；整个实体的列列出来写 |  |
| mysql8/CTETest.java#cteTest5 | 可移植 | 已核对 | tests/java_role_test.bsl named；起名的查询能连、能走关系；原件的“视图实体”就是一条起了名的查询 | `` WITH `m8_user_temp` AS (SELECT t.`id`,t.`name` FROM `m8_user` t WHERE t.`age` IS… `` |
| mysql8/CrossJoinTest.java#crossJoin1 | 可移植 | 已核对 | tests/java_query_test.bsl general；cross_join(…).where(…) | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/MySQL8Test2.java#test1 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；选出整个实体的查询能接着连、接着走它的关系、再整个选出来 | `` SELECT t2.`id`,t2.`name`,t2.`create_time`,t2.`__part__column1` AS `__part__colum… `` |
| mysql8/MySQL8Test2.java#test2 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；选出整个实体的查询能接着连、接着走它的关系、再整个选出来 | `` SELECT t3.`id`,t3.`name`,t3.`create_time`,t3.`__part__column1` AS `__part__colum… `` |
| mysql8/MySQL8Test2.java#test3 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；选出整个实体的查询能接着连、接着走它的关系、再整个选出来 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/MySQL8Test2.java#test4 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；选出整个实体的查询能接着连、接着走它的关系、再整个选出来 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/MySQL8Test2.java#test5 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；选出整个实体的查询能接着连、接着走它的关系、再整个选出来 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/MySQL8Test3.java#testDTOWhereToTableWhere | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；选好再筛，条件带着或 | `` SELECT t2.`name` AS `name`,t2.`phone` AS `phone`,t2.`code2` AS `code2` FROM (SEL… `` |
| mysql8/MySQL8Test3.java#testDTOWhereToTableWhere1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；选好再筛，条件带着或 | `` SELECT t2.`name` AS `name`,t2.`phone` AS `phone`,t2.`code2` AS `code2` FROM (SEL… `` |
| mysql8/MySQL8Test5.java#testWhereJoin | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；连接以后 select t 选回第一张表 |  |

### union / union all（`query.union`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| GeneralFunctionsTest.java#unionSQLite | 可移植 | 已核对 | tests/java_query_test.bsl unions；三条合起来 | `` SELECT t3.\ `` |
| QueryTest.java#query52 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`id`,t3.`stars`,t3.`title`,t3.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query52_1_1 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`id`,t3.`stars`,t3.`title`,t3.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query52_1 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`id`,t3.`stars`,t3.`title`,t3.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query52_1_2 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`id`,t3.`stars`,t3.`title`,t3.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query52_2 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t2.`id`,t2.`stars`,t2.`title`,t2.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query52_3 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t2.`id`,t2.`stars`,t2.`title`,t2.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query52_3_1 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t2.`id`,t2.`stars`,t2.`title`,t2.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query53 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`id`,t3.`stars`,t3.`title`,t3.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query54 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`id`,t3.`stars`,t3.`title`,t3.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query55 | 可移植 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t3.`create_time`,t3.`stars` FROM ( (SELECT t.`id`,t.`stars`,t.`title`,t.`… `` |
| QueryTest.java#query56 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t5.`id`,t5.`stars`,t5.`title`,t5.`create_time` FROM ( (SELECT t3.`id`,t3.… `` |
| QueryTest.java#query57 | 可移植 | 已核对 | tests/java_query_test.bsl UNION |  |
| QueryTest.java#query65 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t7.`id`,t7.`stars`,t7.`title`,t7.`create_time` FROM ( (SELECT t.`id`,t.`s… `` |
| QueryTest.java#query66 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t8.`id`,t8.`stars`,t8.`abc` AS `abc` FROM ( (SELECT t.`id`,t.`stars`,t.`t… `` |
| QueryTest.java#query67 | 需要转化 | 已核对 | tests/java_query_test.bsl UNION | `` SELECT t5.`id`,t5.`stars`,t5.`abc` AS `abc` FROM ( (SELECT t.`id`,t.`stars`,t.`t… `` |
| QueryTest11.java#testx20 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；按常量分组，再 union_all | `` SELECT t6.`value1` AS `value1`,t6.`value2` AS `value2` FROM ( (SELECT ? AS `valu… `` |
| mysql8/MySQL8Test3.java#testOneIsNull | 可移植 | 已核对 | tests/java_query_test.bsl unions |  |

### CTE（`query.cte`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest19.java#testToWithAs | 可移植 | 已核对 | tests/exec_test.bsl cte；tests/tables_test.bsl；起了名字的查询连几次只写一份 WITH | `` WITH `withTableTopic` AS (SELECT t1.`id`,t1.`stars`,t1.`title`,t1.`create_time` … `` |
| QueryTest19.java#testToWithAs2 | 可移植 | 已核对 | tests/exec_test.bsl cte；tests/tables_test.bsl；起了名字的查询连几次只写一份 WITH | `` WITH `with_Topic` AS (SELECT t1.`id`,t1.`stars`,t1.`title`,t1.`create_time` FROM… `` |
| QueryTest19.java#testToWithAs3 | 可移植 | 已核对 | tests/exec_test.bsl cte；tests/tables_test.bsl；起了名字的查询连几次只写一份 WITH | `` WITH `with_Topic` AS (SELECT t1.`id`,t1.`stars`,t1.`title`,t1.`create_time` FROM… `` |
| QueryTest19.java#testToWithA43 | 可移植 | 已核对 | tests/exec_test.bsl cte；tests/tables_test.bsl；起了名字的查询连几次只写一份 WITH | `` WITH `with_Topic` AS (SELECT t1.`id`,t1.`stars`,t1.`title`,t1.`create_time` FROM… `` |
| QueryTest20.java#testGroupJoin2 | 需要转化 | 已核对 | tests/java_query_test.bsl one_topic；派生表和 .cte("名字") | `` WITH `with_TopicGroupTestDTO` AS (SELECT t1.`id` AS `id`,COUNT(t1.`id`) AS `id_c… `` |
| mysql8/CTETest.java#cteTest1 | 可移植 | 已核对 | tests/java_role_test.bsl named；起名的查询能连、能走关系；原件的“视图实体”就是一条起了名的查询 | `` WITH `ttt` AS (SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t W… `` |
| mysql8/CTETest.java#cteJoinTest2 | 可移植 | 已核对 | tests/java_role_test.bsl named；起名的查询能连、能走关系；原件的“视图实体”就是一条起了名的查询 | `` WITH `ttt` AS (SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t W… `` |
| mysql8/CTETest.java#cteJoinTest7 | 可移植 | 已核对 | tests/exec_test.bsl case_10、case_24；拦截器在起名之前写就管里面那条 | `` WITH `ttt` AS (SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t W… `` |
| mysql8/CTETest.java#cteJoinTest8 | 可移植 | 已核对 | tests/exec_test.bsl case_10、case_24；拦截器在起名之前写就管里面那条 | `` WITH `ttt` AS (SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t W… `` |
| mysql8/M8BankTest.java#testExtraFilter4 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；连一条分组的查询；CTE 的写法见 exec_test 的 cte | `` WITH `with_Draft2` AS (SELECT t1.`bank_id` AS `value1`,COUNT(*) AS `value2` FROM… `` |
| pgsql/QueryTest.java#testToWithAs2 | 需要转化 | 已核对 | tests/exec_test.bsl cte | `` WITH \ `` |

### 流式读取（`query.stream`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest17.java#testOptional | 不合适 | 不移植 | 验证 Java 的列名检查；列名在编译期对着字段查 |  |
| QueryTest18.java#testChunk1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；stream() 一行行读，几行一批自己攒；没有单独的 toChunk |  |
| QueryTest18.java#testChunk2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；stream() 一行行读，几行一批自己攒；没有单独的 toChunk |  |
| QueryTest18.java#testStreamChunk1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；stream() 一行行读，几行一批自己攒；没有单独的 toChunk |  |
| QueryTest18.java#testChunk3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；stream() 一行行读，几行一批自己攒；没有单独的 toChunk |  |
| QueryTest18.java#testChunk4 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| QueryTest23.java#subquery | 需要转化 | 已核对 | tests/exec_test.bsl of_sql、each；原生 SQL 一行行读 |  |
| pgsql/QueryTest19.java#testChunk | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；用 stream() |  |

### 无实体的 Map 查询、toMap（`query.map`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest.java#query22 | 不合适 | 不移植 | 列名和类型都不知道的 Map：查询的结果是编译期定的结构体；真要动态的写原生 SQL |  |
| QueryTest.java#query23 | 不合适 | 不移植 | 列名和类型都不知道的 Map：查询的结果是编译期定的结构体；真要动态的写原生 SQL |  |
| QueryTest14.java#testDynamicTable2 | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query | `` SELECT t1.`id` AS `id` FROM (SELECT t.`id` AS `id` FROM `aaa` t) t1 LEFT JOIN (S… `` |
| QueryTest15.java#test8 | 不合适 | 不移植 | 按字符串写列名、没有类型的表：用 sql_query |  |
| QueryTest15.java#testxxx | 不合适 | 不移植 | 按字符串写列名、没有类型的表：用 sql_query | `` SELECT * FROM `table1` t INNER JOIN `table2` t1 ON t.`id1` = t1.`id2` `` |
| QueryTest15.java#test1223 | 不合适 | 不移植 | 按字符串写列名、没有类型的表：用 sql_query | `` SELECT * FROM `123` WHERE `name` = ? `` |
| QueryTest16.java#test16 | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query；union 见 unions | `` SELECT t4.`a` AS `a`,t4.`b` AS `b` FROM ( (SELECT t.`a` AS `a`,t.`b` AS `b` FROM… `` |
| QueryTest19.java#mapQuery | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query / sql_exec | `` SELECT `id` AS `id`,`age` AS `age`,`id_card` AS `id_card` FROM `aaa` WHERE `id` … `` |
| QueryTest19.java#mapJoin | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query / sql_exec | `` SELECT t.`table1Column` AS `table1Column`,t1.`table2Column` AS `table2Column`,t2… `` |
| QueryTest19.java#testMapJson | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query / sql_exec | `` SELECT * FROM `table1` t LEFT JOIN `table2` t1 ON t1.`id1` = t.`id2` LEFT JOIN `… `` |
| QueryTest28.java#testQueryMap | 不合适 | 不移植 | 按字符串的列名拼查询：用 sql_query / table() 的白名单 | `` SELECT * FROM `t_topic` WHERE `id` = ? `` |

### 复用查询（cloneQueryable）（`query.reuse`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest16.java#testSubSumOracle2 | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT COUNT(*) FROM \ `` |
| QueryTest18.java#testSubCountPage | 需要转化 | 已核对 | tests/java_bank_test.bsl counts；分页时 SELECT 里的子查询只对取出来的那几行算，三个库都是，不用先分页再选 | `` SELECT COUNT(*) FROM `easy-query-test`.`t_sys_user` WHERE `phone` LIKE ? `` |

### 隐式子查询（any / none / count / sum …）（`nav.subquery`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| GeneralFunctionsTest.java#countMySQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest | `` SELECT COUNT(t.`id`) AS `value1`,COUNT(DISTINCT t.`id`) AS `value2` FROM `doc_ba… `` |
| GeneralFunctionsTest.java#countMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT COUNT(t.[id]) AS [value1],COUNT(DISTINCT t.[id]) AS [value2] FROM [doc_ba… `` |
| GeneralFunctionsTest.java#countPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest | `` SELECT COUNT(t.\ `` |
| GeneralFunctionsTest.java#countORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT COUNT(t.\ `` |
| GeneralFunctionsTest.java#maxMinMySQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest | `` SELECT MAX(t.`id`) AS `value1`,MIN(t.`id`) AS `value2` FROM `doc_bank_card` t `` |
| GeneralFunctionsTest.java#maxMinMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT MAX(t.[id]) AS [value1],MIN(t.[id]) AS [value2] FROM [doc_bank_card] t `` |
| GeneralFunctionsTest.java#maxMinPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest | `` SELECT MAX(t.\ `` |
| GeneralFunctionsTest.java#maxMinORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT MAX(t.\ `` |
| GeneralFunctionsTest.java#countFilterMySQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest；g.count(\|b\| => 条件) | `` SELECT COUNT(t.`id`) AS `value1`,COUNT(DISTINCT t.`title`) AS `value2`,COUNT((CA… `` |
| GeneralFunctionsTest.java#minMaxFilterMySQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest；if (…) x else null | `` SELECT MAX(t.`score`) AS `value1`,MAX((CASE WHEN t.`title` <> ? THEN t.`score` E… `` |
| NumberFunctionsTest.java#avgMySQL | 可移植 | 已核对 | tests/java_bank_test.bsl；sum_distinct / avg_distinct，带条件的写 where | `` SELECT AVG(t.`score`) AS `value1`,AVG(DISTINCT t.`score`) AS `value2`,AVG(DISTIN… `` |
| NumberFunctionsTest.java#avgMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT AVG(t.[score]) AS [value1],AVG(DISTINCT t.[score]) AS [value2],AVG(DISTIN… `` |
| NumberFunctionsTest.java#avgPGSQL | 可移植 | 已核对 | tests/java_bank_test.bsl；sum_distinct / avg_distinct，带条件的写 where | `` SELECT AVG(t.\ `` |
| NumberFunctionsTest.java#avgORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT AVG(t.\ `` |
| NumberFunctionsTest.java#sumMySQL | 需要转化 | 已核对 | tests/java_bank_test.bsl；sum_distinct / avg_distinct，带条件的写 where | `` SELECT SUM(t.`score`) AS `value1`,SUM(DISTINCT t.`score`) AS `value2`,SUM(DISTIN… `` |
| NumberFunctionsTest.java#sumMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT SUM(t.[score]) AS [value1],SUM(DISTINCT t.[score]) AS [value2],SUM(DISTIN… `` |
| NumberFunctionsTest.java#sumPGSQL | 需要转化 | 已核对 | tests/java_bank_test.bsl；sum_distinct / avg_distinct，带条件的写 where | `` SELECT SUM(t.\ `` |
| NumberFunctionsTest.java#sumORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT SUM(t.\ `` |
| QueryTest.java#query61 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询 |  |
| QueryTest.java#query63 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询；相关子查询当一列：db.from(E).count(\|b\| => …) | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time`,(SELECT COUNT(t1.`id`) FROM `t… `` |
| QueryTest.java#query63_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询；db.from(E).where(…).sum(…)；没有行时是 null | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time`,(SELECT SUM(t1.`star`) FROM `t… `` |
| QueryTest.java#query64 | 需要转化 | 已核对 | tests/java_query_test.bsl 子查询 | `` SELECT t.`id`,t.`stars`,t.`title`,(SELECT COUNT(t1.`id`) FROM `t_blog` t1 WHERE … `` |
| QueryTest11.java#testx5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；子查询的个数、和，当一列也当条件 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time`,(SELECT SUM(t1.`star`) FROM `t… `` |
| QueryTest12.java#testAny1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT 1 FROM `t_topic` WHERE `title` = ? ORDER BY CASE WHEN `id` IS NULL THEN 1… `` |
| QueryTest12.java#testNum2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT (SUM(t.`score`) - SUM(t.`score`)) AS `score` FROM `t_blog` t WHERE t.`del… `` |
| QueryTest12.java#testNum3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT (SUM(t.`score`) - SUM(t.`score`)) FROM `t_blog` t WHERE t.`deleted` = ? `` |
| QueryTest12.java#testDoc1 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| QueryTest12.java#testDoc2 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE NOT (EXISTS(SELECT 1 FROM `sc… `` |
| QueryTest12.java#testDoc3 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| QueryTest12.java#testDoc4 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE (SELECT COUNT(*) FROM `school… `` |
| QueryTest12.java#testDoc5 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| QueryTest12.java#testDoc6 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| QueryTest12.java#testDoc7 | 可移植 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；经关系的条件和直接的一样翻 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testDoc8 | 可移植 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；经关系的条件和直接的一样翻 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testDoc9 | 可移植 | 已核对 | tests/exec_test.bsl 关系的条件、skip_interceptors；沿关系关掉软删除写在关系上：.skip_interceptors | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest12.java#testDoc10 | 需要转化 | 已核对 | tests/exec_test.bsl 关系的条件、skip_interceptors；沿关系关掉软删除写在关系上：.skip_interceptors | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest12.java#testDoc16 | 可移植 | 已核对 | tests/exec_test.bsl 关系上固定的条件；关系声明里的 .where | `` SELECT t.`id`,t.`name` FROM `relation_user` t WHERE EXISTS(SELECT 1 FROM `relati… `` |
| QueryTest12.java#testDoc17 | 可移植 | 已核对 | tests/exec_test.bsl 关系上固定的条件；关系声明里的 .where | `` SELECT t.`id`,t.`name` FROM `relation_user` t WHERE EXISTS(SELECT 1 FROM `relati… `` |
| QueryTest12.java#testDoc22 | 可移植 | 已核对 | tests/exec_test.bsl 关系上固定的条件；关系声明里的条件；运行时关掉一部分用另一个关系 | `` SELECT t.`id`,t.`name` FROM `relation_user` t WHERE EXISTS(SELECT 1 FROM `relati… `` |
| QueryTest16.java#docSub | 需要转化 | 已核对 | tests/java_role_test.bsl either；关系上的 any / sum / count / avg；先分页再算 | `` SELECT t.`id` AS `value1`,(NOT (EXISTS(SELECT 1 FROM `t_user` t1 WHERE t1.`compa… `` |
| QueryTest16.java#test19 | 需要转化 | 已核对 | tests/java_role_test.bsl either；范围缺一头 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t WH… `` |
| QueryTest16.java#test20 | 需要转化 | 已核对 | tests/java_role_test.bsl either；范围缺一头 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t LE… `` |
| QueryTest16.java#testSubSum | 可移植 | 已核对 | tests/java_role_test.bsl either；关系上的 any / sum / count / avg；先分页再算 | `` SELECT t1.`id` AS `value1`,IFNULL((SELECT SUM(t2.`age`) FROM `t_user` t2 WHERE t… `` |
| QueryTest16.java#testSubSumOracle | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT t1.\ `` |
| QueryTest17.java#testFlatElement5 | 可移植 | 已核对 | tests/exec_test.bsl case_24；any 里再 any | `` SELECT t.`id`,t.`f1`,t.`f2`,t.`parent_id` FROM `MyObject` t LEFT JOIN `MyObjectP… `` |
| QueryTest18.java#textDistinct1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT DISTINCT COUNT(*) FROM `t_topic` `` |
| QueryTest18.java#testSubCountLimitSelect1 | 需要转化 | 已核对 | tests/java_bank_test.bsl counts；分页时 SELECT 里的子查询只对取出来的那几行算，三个库都是，不用先分页再选 | `` SELECT t1.`id` AS `value1`,t1.`phone` AS `value2`,(SELECT COUNT(*) FROM `t_blog`… `` |
| QueryTest18.java#testCount | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest19.java#test1_1 | 可移植 | 已核对 | tests/java_relation_test.bsl school；多对多的 any、没有 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t WH… `` |
| QueryTest19.java#test1_2 | 可移植 | 已核对 | tests/java_relation_test.bsl school；多对多的 any、没有 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t WH… `` |
| QueryTest19.java#test122 | 需要转化 | 已核对 | tests/java_relation_test.bsl school |  |
| QueryTest21.java#subNumberRangeClosed | 可移植 | 已核对 | tests/java_bank_test.bsl by_owner；u.cards.count() in (1..2] | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t WHERE ((SELECT COUNT(… `` |
| QueryTest21.java#subNumberRangeClosed1 | 可移植 | 已核对 | tests/java_bank_test.bsl by_owner；u.cards.count() in (1..2] | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t WHERE (SELECT COUNT(*… `` |
| QueryTest21.java#testDistinctCount | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；g.count_distinct、distinct_rows().count() | `` SELECT COUNT(DISTINCT t.`id`) FROM `t_blog` t WHERE t.`deleted` = ? AND t.`title… `` |
| QueryTest21.java#testDistinctCount1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；g.count_distinct、distinct_rows().count() | `` SELECT COUNT(DISTINCT t.`id`) FROM `t_blog` t WHERE t.`deleted` = ? AND t.`title… `` |
| QueryTest22.java#testManyGroup29 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；关系上数、连一条分组的查询，两种写法结果一样 |  |
| QueryTest22.java#testOrderCountDistinct1 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t ORDER BY IFNULL((SELE… `` |
| QueryTest22.java#testOrderCountDistinct3 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t ORDER BY (SELECT COUN… `` |
| QueryTest22.java#testOrderCountDistinct5 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t ORDER BY IFNULL((SELE… `` |
| QueryTest22.java#testOrderCountDistinct6_1 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct11 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t WHERE (SELECT MAX(t1.… `` |
| QueryTest22.java#testOrderCountDistinct14 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t WHERE (SELECT MIN(t1.… `` |
| QueryTest23.java#anyTest | 可移植 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide | `` SELECT (SELECT MAX(t2.`type`) FROM `doc_bank_card` t2 WHERE t2.`uid` = t.`id` AN… `` |
| QueryTest23.java#testJoin2 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide |  |
| QueryTest23.java#testMany2Many | 可移植 | 已核对 | tests/java_bank_test.bsl through；tests/java_relation_test.bsl；要不要合成一个分组的连接由写法定（group_join()） | `` SELECT t.`name` AS `value1`,(SELECT COUNT(*) FROM `t_user_book` t2 WHERE t2.`uid… `` |
| QueryTest23.java#filterOn3 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、few；关系上固定的条件写在关系图里（.where），用的地方直接走关系 | `` SELECT COUNT(*) FROM `doc_bank_card` t INNER JOIN `doc_bank` t1 ON t1.`id` = t.`… `` |
| QueryTest24.java#testx14 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；枚举（库里存整数）的最大、最小 | `` SELECT MAX(t.`topic_type`) FROM `t_topic_type` t LIMIT 1 `` |
| QueryTest24.java#testx15 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；枚举（库里存整数）的最大、最小 | `` SELECT MIN(t.`topic_type`) FROM `t_topic_type` t LIMIT 1 `` |
| QueryTest24.java#testSubCount | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1 | `` SELECT t.`id`,t.`create_time`,t.`title`,IFNULL(t2.`__count2__`,0) AS `stars` FRO… `` |
| QueryTest27.java#testCountSubQueryCount | 可移植 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest27.java#autoMergeMany2Many1 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`station_id`,t.`station_name` FROM `t_station` t LEFT JOIN (SELECT t2.`… `` |
| QueryTest27.java#autoMergeMany2Many2 | 可移植 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`station_id`,t.`station_name` FROM `t_station` t LEFT JOIN (SELECT t2.`… `` |
| QueryTest28.java#testInterceptor2 | 可移植 | 已核对 | tests/exec_test.bsl case_10、case_24；no_interceptor；关系上的拦截器跟着关 | `` SELECT t.`id`,t.`name` FROM `m8_interceptor` t WHERE EXISTS(SELECT 1 FROM `m8_in… `` |
| QueryTest3.java#nativePage2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；of_sql：原生 SQL 当表，再筛、选、分页、数 | `` SELECT COUNT(*) FROM (select * from t_topicxx) t `` |
| QueryTest4.java#query1233 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`crea… `` |
| Relation2Test.java#test5 | 可移植 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE (SELECT COUNT(*) FROM `my_… `` |
| Relation2Test.java#test6 | 可移植 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE EXISTS(SELECT 1 FROM `my_s… `` |
| Relation2Test.java#test8 | 需要转化 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE IFNULL((SELECT AVG(CAST(t1… `` |
| Relation2Test.java#test10 | 需要转化 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE (SELECT MAX(t1.`name`) FRO… `` |
| Relation2Test.java#test10_1 | 需要转化 | 已核对 | tests/java_relation_test.bsl conditions | `` SELECT t.`id`,t.`name` FROM `my_school_class` t WHERE (SELECT MAX(t1.`name`) FRO… `` |
| RelationTest.java#schoolTest1 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| RelationTest.java#schoolTest3 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| RelationTest.java#schoolTest4 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| RelationTest.java#schoolTest5 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| RelationTest.java#schoolTest6 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系；多对多 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| RelationTest.java#schoolTest7 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE (SELECT COUNT(*) FROM `school… `` |
| RelationTest.java#schoolTest8 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE NOT (EXISTS(SELECT 1 FROM `sc… `` |
| RelationTest.java#schoolTest8_1 | 可移植 | 已核对 | tests/java_relation_test.bsl 条件里走关系 | `` SELECT t.`id`,t.`name` FROM `school_class` t WHERE EXISTS(SELECT 1 FROM `school_… `` |
| SubJoinTest.java#testSubJoinSum | 可移植 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinSum2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinSumDistinct | 可移植 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(DISTINCT t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `… `` |
| SubJoinTest.java#testSubJoinSumDistinct2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT SUM(DISTINCT t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `… `` |
| SubJoinTest.java#testSubJoinAvg | 可移植 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT AVG(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinAvg2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT AVG(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinAvgDistinct | 可移植 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT AVG(DISTINCT t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `… `` |
| SubJoinTest.java#testSubJoinAvgDistinct2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through；没有行时 sum / avg 给 null（Java 版包一层 IFNULL 成 0）：要 0 写 ?? 0 | `` SELECT IFNULL((SELECT AVG(DISTINCT t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `… `` |
| SubJoinTest.java#testSubJoinMax | 可移植 | 已核对 | tests/java_bank_test.bsl through | `` SELECT (SELECT MAX(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_author`… `` |
| SubJoinTest.java#testSubJoinMax2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through | `` SELECT (SELECT MAX(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_author`… `` |
| SubJoinTest.java#testSubJoinMin | 可移植 | 已核对 | tests/java_bank_test.bsl through | `` SELECT (SELECT MIN(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_author`… `` |
| SubJoinTest.java#testSubJoinMin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through | `` SELECT (SELECT MIN(t2.`age`) FROM `sub_join_book` t1 LEFT JOIN `sub_join_author`… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountTest | 可移植 | 已核对 | tests/java_bank_test.bsl counts；关系上的 count、别的源的 count、group_join() 三种写法一起比 | `` SELECT t.`id`,t.`name`,t.`create_time`,(SELECT COUNT(*) FROM `t_bank_card` t1 WH… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardExplicitCountTest | 需要转化 | 已核对 | tests/java_bank_test.bsl counts；关系上的 count、别的源的 count、group_join() 三种写法一起比 | `` SELECT t.`id`,t.`name`,t.`create_time`,(SELECT COUNT(t1.`id`) FROM `t_bank_card`… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountTest1 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；关系上的 count、别的源的 count、group_join() 三种写法一起比 | `` SELECT t.`id`,t.`name`,t.`create_time`,(SELECT COUNT(*) FROM `t_bank_card` t1 WH… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardExplicitCountTest1 | 需要转化 | 已核对 | tests/java_bank_test.bsl counts；关系上的 count、别的源的 count、group_join() 三种写法一起比 | `` SELECT t.`id`,t.`name`,t.`create_time`,(SELECT COUNT(t1.`id`) FROM `t_bank_card`… `` |
| mysql8/M8BankTest.java#whereSubQuery1 | 可移植 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#whereSubQuery5 | 可移植 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#fromSubQuery2 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；查询接着 where 就是当派生表 | `` SELECT t2.`vo1` AS `vo1`,t2.`vo2` AS `vo2`,t2.`vo3` AS `vo3`,t2.`bank_card_count… `` |
| mysql8/M8BankTest.java#testUserAutoSubQueryToGroupJoin | 可移植 | 已核对 | tests/java_bank_test.bsl counts | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time`,IFNULL(t2.`__count2__`,… `` |
| mysql8/M8BankTest.java#testUserAutoSubQueryToGroupJoin1 | 可移植 | 已核对 | tests/java_bank_test.bsl counts | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time`,t2.`__count2__` AS `__p… `` |
| mysql8/M8QueryTest.java#whereObject5 | 可移植 | 已核对 | tests/java_bank_test.bsl having；EXISTS 和 group_join 两种写法结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8Test1.java#testMany | 可移植 | 已核对 | tests/java_role_test.bsl picks |  |
| mysql8/M8Test1.java#testRelationColumns | 可移植 | 已核对 | tests/tables_test.bsl csv_case；逗号分隔的编号当关系：many_on + text.csv_has | `` SELECT t.`user_id`,t.`user_name`,t.`user_age`,t.`create_time`,t.`book_ids` FROM … `` |
| mysql8/ManyJoinTest.java#manyGroupTest1 | 可移植 | 已核对 | tests/java_bank_test.bsl having |  |
| mysql8/ManyJoinTest.java#testMany2Many2GroupJoin3 | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#testGroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test3GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test4GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test5GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test6GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t3.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test7GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test8GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test9GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test10GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count4__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test11GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count4__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test12GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count4__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test13GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；空值排最后写成先按 x == null 排 | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count4__`,0) AS `value2` FROM `t_sys_us… `` |
| mysql8/ManyJoinTest.java#test14GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；空值排最后写成先按 x == null 排 | `` SELECT t.`name` AS `value1` FROM `t_sys_user` t LEFT JOIN (SELECT t1.`uid` AS `_… `` |
| mysql8/ManyJoinTest.java#test15GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；空值排最后写成先按 x == null 排 | `` SELECT t.`name` AS `value1` FROM `t_sys_user` t LEFT JOIN (SELECT t1.`uid` AS `_… `` |
| mysql8/ManyJoinTest.java#test16GroupJoinCombine | 可移植 | 已核对 | tests/java_bank_test.bsl combined；空值排最后写成先按 x == null 排 | `` SELECT t.`name` AS `value1` FROM `t_sys_user` t LEFT JOIN (SELECT t1.`uid` AS `_… `` |
| mysql8/MySQL8Test2.java#testAA | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups |  |
| mysql8/MySQL8Test3.java#testDTO1 | 可移植 | 已核对 | tests/java_bank_test.bsl first |  |
| mysql8/MySQL8Test4.java#testPartition2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；第 n 张的每一列写 .order_by(…).select( | `` SELECT t.`id` AS `id`,t.`name` AS `name`,t5.`type` AS `third_card_type`,t5.`code… `` |
| mysql8/MySQL8Test4.java#testPartition3 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；第 n 张的每一列写 .order_by(…).select( | `` SELECT t.`id` AS `id`,t.`name` AS `name`,t5.`type` AS `third_card_type`,t5.`code… `` |
| mysql8/MySQL8Test4.java#testSubQueryCountCompareNull1 | 可移植 | 已核对 | tests/java_bank_test.bsl some_card；没给值就不筛写在条件里：least == null or … | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| fork/ProxySmokeTest.java#implicitJoinAndSubqueryRenderOnTestEntities | 可移植 | 已核对 | tests/java_relation_test.bsl included；导航字段当条件、posts.any(…) | `` SELECT t.`id`,t.`name`,t.`age`,t.`company_id`,t.`attrs`,t.`created_at` FROM `t_f… `` |

### include 带出导航（`nav.include`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DirectRelationTest.java#test | 需要转化 | 已核对 | tests/java_relation_test.bsl direct | `` SELECT `c1`,`c2`,`c3`,`c4`,`c5` FROM `direct1` `` |
| DirectRelationTest.java#test2 | 需要转化 | 已核对 | tests/java_relation_test.bsl direct | `` SELECT `c1`,`c2`,`c3`,`c4`,`c5` FROM `direct1` `` |
| QueryTest18.java#test14 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT COUNT(*) FROM (SELECT DISTINCT t.`id`,t.`stars`,t1.`create_time` FROM `t_… `` |
| QueryTest18.java#esss | 需要转化 | 已核对 | tests/java_relation_test.bsl included；一起取出来的行就是切片，排序用标准库 |  |
| QueryTest2.java#query26 | 需要转化 | 已核对 | tests/java_entity_test.bsl missing；带出一对一：.{ .two = o.two } |  |
| QueryTest28.java#testInterceptor3 | 需要转化 | 已核对 | tests/exec_test.bsl case_10、case_24；no_interceptor；关系上的拦截器跟着关 | `` SELECT `id`,`name` FROM `m8_interceptor` `` |
| RelationNullValueTest.java#one2oneTest | 需要转化 | 已核对 | tests/java_entity_test.bsl missing；没有行时是 null |  |
| RelationTest.java#provinceTest | 需要转化 | 已核对 | tests/java_relation_test.bsl include 一层两层 |  |
| RelationTest.java#provinceTest6 | 需要转化 | 已核对 | tests/java_relation_test.bsl include 一层两层 |  |
| RelationTest.java#provinceTest7 | 需要转化 | 已核对 | tests/java_relation_test.bsl include 一层两层 |  |
| RelationTest.java#provinceTest1 | 需要转化 | 已核对 | tests/java_relation_test.bsl include 一层两层 |  |
| RelationTest.java#provinceTest5 | 需要转化 | 已核对 | tests/java_relation_test.bsl include 一层两层 |  |
| RelationTest.java#provinceTest61 | 需要转化 | 已核对 | tests/java_relation_test.bsl included；一起取出来的行再按别的表筛：条件里写 别的源.any(…) |  |
| mysql8/M8CommentTest.java#testPartitionBy | 需要转化 | 已核对 | tests/java_include_test.bsl first_few | `` SELECT `id`,`parent_id`,`content`,`username`,`time` FROM `comment` `` |
| mysql8/M8IncludeLimitTest.java#testIncludeLimit | 需要转化 | 已核对 | tests/java_include_test.bsl first_few；只有一种做法，不用选 |  |
| mysql8/M8IncludeLimitTest.java#testIncludeLimitPagingPartition | 需要转化 | 已核对 | tests/java_include_test.bsl first_few；只有一种做法，不用选 |  |
| mysql8/M8IncludeLimitTest.java#testIncludeLimitPagingUnionAll | 需要转化 | 已核对 | tests/java_include_test.bsl first_few；只有一种做法，不用选 |  |
| mysql8/M8IncludeOrderTest.java#testOrder | 需要转化 | 已核对 | tests/java_include_test.bsl first_few；顺序写在嵌套的 order_by 里 |  |
| mysql8/M8IncludeOrderTest.java#testOrde2r | 需要转化 | 已核对 | tests/java_include_test.bsl first_few；顺序写在嵌套的 order_by 里 |  |
| mysql8/M8Test1.java#testRelationColumns1 | 需要转化 | 已核对 | tests/tables_test.bsl csv_case；逗号分隔的编号当关系：many_on + text.csv_has | `` SELECT `user_id`,`user_name`,`user_age`,`create_time`,`book_ids` FROM `m8_user_b… `` |
| mysql8/M8Test1.java#testSelfTargetTypeDiff | 不合适 | 不移植 | 键的类型对不上：在库里比较时由库决定，不在这层转 |  |
| mysql8/MySQL8Test3.java#testQueryFirstLimit1 | 需要转化 | 已核对 | tests/exec_test.bsl one_of_many；tests/java_bank_test.bsl first | `` SELECT t2.`id` AS `id`,t2.`uid` AS `uid`,t2.`code` AS `code`,t2.`type` AS `type`… `` |
| mysql8/MySQL8Test4.java#testAll | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；.where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/MySQL8Test4.java#testAll1 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；.where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/MySQL8Test4.java#testAll2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；.where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/MySQL8Test4.java#testAllGroupJoin | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；.where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test4.java#testAllGroupJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；.where(…).all(…) | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test4.java#includeOneTest1 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；嵌套投影里 take(1)；关系上固定第一行是 query.one_of_many | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test4.java#testIncludeIdOnly1 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；嵌套投影只选要的列 | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test4.java#testIncludeIdOnly2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；嵌套投影只选要的列 | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test5.java#selectJoinInclude | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；嵌套投影 + distinct_rows |  |
| pgsql/QueryTest19.java#test | 需要转化 | 已核对 | tests/java_relation_test.bsl included |  |
| pgsql/QueryTest19.java#testAll | 需要转化 | 已核对 | tests/java_relation_test.bsl school；all：没有相关的行也算满足；列可空时写明 ?? | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testAll1 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；all：没有相关的行也算满足；列可空时写明 ?? | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testAll2 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；all：没有相关的行也算满足；列可空时写明 ?? | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testAllGroupJoin | 需要转化 | 已核对 | tests/java_relation_test.bsl school；all：没有相关的行也算满足；列可空时写明 ?? | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testAllGroupJoin2 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；all：没有相关的行也算满足；列可空时写明 ?? | `` SELECT t.\ `` |

### 一对多展开（flatElement / elements）（`nav.flat`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest12.java#testDoc24 | 需要转化 | 已核对 | tests/java_bank_test.bsl having、tests/java_query_test.bsl deletes；按关系的条件删：where( | `` DELETE FROM `relation_user` t WHERE EXISTS(SELECT 1 FROM `relation_teacher` t1 W… `` |
| QueryTest16.java#test1 | 需要转化 | 已核对 | tests/java_role_test.bsl picks；角色的菜单：any 里再 any | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t WH… `` |
| QueryTest16.java#test2 | 需要转化 | 已核对 | tests/java_role_test.bsl picks；角色的菜单：any 里再 any | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t LE… `` |
| QueryTest16.java#test3 | 需要转化 | 已核对 | tests/java_role_test.bsl picks；角色的菜单：any 里再 any | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t LE… `` |
| QueryTest16.java#test15 | 需要转化 | 已核对 | tests/java_role_test.bsl either；关系上的条件和别的条件取或 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t WH… `` |
| QueryTest16.java#testDocSub | 需要转化 | 已核对 | tests/java_role_test.bsl either；关系上的 any / sum / count / avg；先分页再算 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_company` t WHERE EXISTS(SELECT 1 … `` |
| QueryTest17.java#testFlatElement1 | 需要转化 | 已核对 | tests/exec_test.bsl case_24；any 里再 any | `` SELECT t.`id`,t.`f1`,t.`f2`,t.`parent_id` FROM `MyObject` t LEFT JOIN `MyObjectP… `` |
| QueryTest17.java#testFlatElement2 | 需要转化 | 已核对 | tests/exec_test.bsl case_24；any 里再 any | `` SELECT t.`id`,t.`f1`,t.`f2`,t.`parent_id` FROM `MyObject` t LEFT JOIN `MyObjectP… `` |
| QueryTest17.java#testNop2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；选好几列的再连、再分组 | `` SELECT t4.`value1` AS `value1`,SUM(t4.`value2`) AS `value2`,COUNT(t5.`type`) AS … `` |
| QueryTest17.java#testaaa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；换了名字的列接着筛 |  |
| QueryTest18.java#test8_1 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| QueryTest22.java#testManyGroup17 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup18 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest25.java#test11a | 不合适 | 不移植 | easy-cache（另一个库） | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest25.java#xxx22 | 不合适 | 不移植 | Java 运行时的配置和反射 |  |
| QueryTest25.java#testToListFlat1 | 不合适 | 不移植 | 验证 Java 的异常文字；取两层列表用嵌套投影 |  |
| QueryTest26.java#includeFlat | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；tests/java_relation_test.bsl；嵌套投影 |  |
| QueryTestRelationTest.java#test1 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层的条件、列；没给值不筛 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`gw` FROM `my_com_user` t LEFT JOIN `my_c… `` |
| SubJoinTest.java#testSubJoinCaseWhen1 | 需要转化 | 已核对 | tests/java_bank_test.bsl through | `` SELECT IFNULL((SELECT SUM(t3.`age`) FROM `sub_join_book` t2 LEFT JOIN `sub_join_… `` |
| mysql8/CTETest.java#cteTest4 | 需要转化 | 已核对 | tests/java_role_test.bsl named；起名的查询能连、能走关系；原件的“视图实体”就是一条起了名的查询 | `` WITH `m8_user_temp` AS (SELECT t.`id`,t.`name` FROM `m8_user` t WHERE t.`age` IS… `` |
| mysql8/CTETest.java#cteTest6 | 需要转化 | 已核对 | tests/java_role_test.bsl named；起名的查询能连、能走关系；原件的“视图实体”就是一条起了名的查询 | `` WITH `m8_user_temp2` AS (SELECT t.`id`,t.`name`,t.`age`,(ROW_NUMBER() OVER (PART… `` |
| mysql8/M8BankTest.java#test7 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；elements(0, 1) 写 take(2)，elements(1, 2) 写 skip(1).take(2)；先取一段（派生表）再判断、再拼，拼的先后写进聚合里 | `` SELECT t.`name` AS `value1`,(SELECT GROUP_CONCAT(t1.`type` SEPARATOR ?) FROM `t_… `` |
| mysql8/M8BankTest.java#test7_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；elements(0, 1) 写 take(2)，elements(1, 2) 写 skip(1).take(2)；先取一段（派生表）再判断、再拼，拼的先后写进聚合里 | `` SELECT t.`name` AS `value1`,(SELECT GROUP_CONCAT(t2.`type` SEPARATOR ?) FROM (SE… `` |
| mysql8/M8BankTest.java#test7_2 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；elements(0, 1) 写 take(2)，elements(1, 2) 写 skip(1).take(2)；先取一段（派生表）再判断、再拼，拼的先后写进聚合里 | `` SELECT t.`name` AS `value1`,(SELECT GROUP_CONCAT(t1.`type` SEPARATOR ?) FROM `t_… `` |
| mysql8/M8BankTest.java#test8 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；elements(0, 1) 写 take(2)，elements(1, 2) 写 skip(1).take(2)；先取一段（派生表）再判断、再拼，拼的先后写进聚合里 | `` SELECT t.`name` AS `value1`,(SELECT GROUP_CONCAT(t4.`type` SEPARATOR ?) FROM `t_… `` |
| mysql8/M8BankTest.java#test11 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`name` AS `value1`,t4.`__joining3__` AS `value2` FROM `t_sys_user` t LE… `` |
| mysql8/M8BankTest.java#test12 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#test13 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`name` AS `value1`,t4.`__joining3__` AS `value2` FROM `t_sys_user` t LE… `` |
| mysql8/M8BankTest.java#test14 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`name` AS `value1`,t4.`__joining3__` AS `value2` FROM `t_sys_user` t LE… `` |
| mysql8/M8BankTest.java#test15 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`name` AS `value1`,t4.`__joining3__` AS `value2` FROM `t_sys_user` t LE… `` |
| mysql8/M8BankTest.java#test16 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`name` AS `value1`,t4.`__joining3__` AS `value2` FROM `t_sys_user` t LE… `` |
| mysql8/M8BankTest.java#test17 | 需要转化 | 已核对 | tests/java_bank_test.bsl few；同 test7；Java 版的分组连接写法和相关子查询结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountTest2 | 需要转化 | 已核对 | tests/java_bank_test.bsl few | `` SELECT t.`id`,t.`name`,t.`create_time`,(NOT (EXISTS(SELECT 1 FROM (SELECT t1.`id… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountTest3 | 需要转化 | 已核对 | tests/java_bank_test.bsl few | `` SELECT t.`id`,t.`name`,t.`create_time`,IFNULL(t4.`__none2__`,?) AS `__part__colu… `` |
| mysql8/M8BankTest.java#testFlatTest | 需要转化 | 已核对 | tests/java_bank_test.bsl grouped；flatElement 的两个条件各是“有一张满足”，写成两个 any | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t LEFT JOIN (SELECT t1.`ban… `` |
| mysql8/M8OrderTest.java#testSubQuery | 需要转化 | 已核对 | tests/java_bank_test.bsl having；关系上有一行满足：any；group_join 的写法结果一样 | `` SELECT t.`id`,t.`no`,t.`price`,t.`create_time` FROM `t_order` t INNER JOIN (SELE… `` |
| mysql8/M8OrderTest.java#testSubQuery3 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；关系上有一行满足：any；group_join 的写法结果一样 | `` SELECT t.`id`,t.`no`,t.`price`,t.`create_time` FROM `t_order` t INNER JOIN (SELE… `` |
| mysql8/ManyJoinTest.java#testElement8 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined；elements(3, 5) 写 skip(3).take(3) | `` SELECT t4.`__max2__` AS `value1`,t7.`type` AS `value2` FROM `doc_user` t LEFT JO… `` |
| mysql8/ManyJoinTest.java#testMany2Many2GroupJoin2 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#testMany2Many2GroupJoin24 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#testMany2Many2GroupJoin4 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#testMany2Many2GroupJoin5 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/MySQL8Test3.java#testFlatElement | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testFlatElement1 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testFlatElement2 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t WHERE EXISTS(SELECT 1 FROM `m8_city`… `` |
| mysql8/MySQL8Test3.java#testFlatElement3 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testGroupJoin | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testGroupJoin2 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testGroupJoin3 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testGroupJoin4 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；两层 any | `` SELECT t.`id`,t.`name` FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__gro… `` |
| mysql8/MySQL8Test3.java#testMany2Many | 需要转化 | 已核对 | tests/java_relation_test.bsl school | `` SELECT t.`id`,t.`name`,t.`order` FROM `m8_parent` t LEFT JOIN (SELECT t2.`parent… `` |
| mysql8/MySQL8Test5.java#testManyLimit1 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t6.`__joining2__` AS `value2` FROM `m8_user` t LEFT JO… `` |
| mysql8/MySQL8Test5.java#testManyLimit1_2 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t6.`__joining2__` AS `value2` FROM `m8_user` t LEFT JO… `` |
| mysql8/MySQL8Test5.java#testManyLimit1_3 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t6.`__joining2__` AS `value2`,t6.`__joining3__` AS `va… `` |
| mysql8/MySQL8Test5.java#testManyLimit5 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t5.`__joining2__` AS `value2` FROM `t_sys_user` t LEFT… `` |
| mysql8/MySQL8Test5.java#testManyLimit6 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t5.`__joining2__` AS `value2` FROM `t_sys_user` t LEFT… `` |

### 隐式子查询改分组 join（`nav.groupJoin`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| NumberFunctionsTest.java#subQueryORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT NVL(t2.\ `` |
| NumberFunctionsTest.java#subQueryMySQL | 可移植 | 已核对 | tests/java_bank_test.bsl having；关系上的 count / any / 没有，group_join | `` SELECT IFNULL(t2.`__any7__`,?) AS `value1` FROM `t_sys_user` t LEFT JOIN (SELECT… `` |
| QueryTest19.java#test1_3 | 可移植 | 已核对 | tests/java_relation_test.bsl school；多对多的 any、没有 | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t LE… `` |
| QueryTest22.java#testManyGroup | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroupx | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroupJoin | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroupJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id` AS `value1`,IFNULL(t3.`__sum2__`,0) AS `value2`,t3.`__min5__` AS `… `` |
| QueryTest22.java#testManyGroupJoin2_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id` AS `value1`,IFNULL(t3.`__sum2__`,0) AS `value2`,t3.`__min5__` AS `… `` |
| QueryTest22.java#testManyGroupJoin2_2 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id` AS `value1`,IFNULL(t5.`__sum2__`,0) AS `value2`,t5.`__min4__` AS `… `` |
| QueryTest22.java#testManyGroupJoin3 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2`,IFNULL(t2.`__cou… `` |
| QueryTest22.java#testManyGroup2 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup3 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT IFNULL(t2.`__count3__`,0) AS `value1`,IFNULL(t2.`__count4__`,0) AS `value… `` |
| QueryTest22.java#testManyGroup4 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT IFNULL(t2.`__any2__`,?) AS `value1`,IFNULL(t2.`__none3__`,?) AS `value2` … `` |
| QueryTest22.java#testManyGroup5 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup6 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t `` |
| QueryTest22.java#testManyGroup7 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 n == null or …，运行时折掉 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t `` |
| QueryTest22.java#testManyGroup8 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 n == null or …，运行时折掉 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup9 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 n == null or …，运行时折掉 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t WHERE (SELECT COUNT(*… `` |
| QueryTest22.java#testManyGroup10 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 n == null or …，运行时折掉 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup11 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup12 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup13 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t2.… `` |
| QueryTest22.java#testManyGroup14 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyGroup15 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest22.java#testManyGroup16 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest22.java#testOrderCountDistinct2 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct4 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct6 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct7 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct8 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct9 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct10 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct12 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct13 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testOrderCountDistinct15 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testDoubleField | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT IFNULL(t2.`__count3__`,0) AS `value1`,IFNULL(t2.`__count4__`,0) AS `value… `` |
| QueryTest22.java#testSelectAnyElement | 可移植 | 已核对 | tests/java_bank_test.bsl few | `` SELECT t2.`__joining2__` AS `value1`,t2.`__joining3__` AS `value2` FROM `doc_use… `` |
| QueryTest22.java#testSelectAnyElement3 | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t2.`__max2__` AS `value1`,t2.`__min3__` AS `value2` FROM `doc_user` t LEF… `` |
| QueryTest22.java#testManyJoinNone | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest22.java#testManyJoinCount | 可移植 | 已核对 | tests/java_bank_test.bsl many_groups；要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| QueryTest23.java#testElement3 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide | `` SELECT t2.`__max2__` AS `value1`,t5.`type` AS `value2` FROM `doc_user` t LEFT JO… `` |
| QueryTest23.java#manyJoinMany2Many | 可移植 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide | `` SELECT t.`id`,t.`name` FROM `school_class` t LEFT JOIN (SELECT t2.`class_id` AS … `` |
| QueryTest23.java#testJoin3 | 可移植 | 已核对 | tests/java_bank_test.bsl cards、having、combined、wide |  |
| QueryTest23.java#testMany2Many2 | 可移植 | 已核对 | tests/java_bank_test.bsl through；tests/java_relation_test.bsl；要不要合成一个分组的连接由写法定（group_join()） | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_user_a… `` |
| QueryTest23.java#testMany2Many2_1 | 可移植 | 已核对 | tests/java_bank_test.bsl through；tests/java_relation_test.bsl；要不要合成一个分组的连接由写法定（group_join()） | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count3__`,0) AS `value2` FROM `t_user_a… `` |
| mysql8/M8BankTest.java#test5 | 可移植 | 已核对 | tests/java_bank_test.bsl having；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountToGroupTest | 可移植 | 已核对 | tests/java_bank_test.bsl counts；关系上的 count、别的源的 count、group_join() 三种写法一起比 | `` SELECT t.`id`,t.`name`,t.`create_time`,IFNULL(t2.`__count2__`,0) AS `__part__col… `` |
| mysql8/M8BankTest.java#testQueryBankAndCardImplicitCountToGroupTest1 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；关系上的 count、别的源的 count、group_join() 三种写法一起比 | `` SELECT t.`id`,t.`name`,t.`create_time`,IFNULL(t2.`__count2__`,0) AS `__part__col… `` |
| mysql8/M8BankTest.java#whereSubQuery2 | 可移植 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#whereSubQuery2_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；区间的一头是 null 时那一截折掉 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#whereSubQuery2_2 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；区间的一头是 null 时那一截折掉 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#whereSubQuery3 | 需要转化 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#whereSubQuery4 | 可移植 | 已核对 | tests/java_bank_test.bsl having | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8BankTest.java#testExtraFilter5 | 可移植 | 已核对 | tests/java_bank_test.bsl counts；连一条分组的查询；CTE 的写法见 exec_test 的 cte | `` SELECT t.`name` AS `value1`,IFNULL(t2.`__count2__`,0) AS `value2` FROM `t_bank` … `` |
| mysql8/M8OrderTest.java#testSubQuery2 | 需要转化 | 已核对 | tests/java_bank_test.bsl first；关系上排好序的第一行的列 | `` SELECT t.`id`,t.`no`,t.`price`,t.`create_time` FROM `t_order` t INNER JOIN (SELE… `` |
| mysql8/M8OrderTest.java#testSubQuery4 | 不合适 | 不移植 | Java 那边 subQueryToGroupJoin 取第一个要先排序的报错文案；这里没有这个限制 |  |
| mysql8/ManyJoinTest.java#testElement3 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined；element(i) 写 select(…).at(i)，没有给 null | `` SELECT t2.`__max2__` AS `value1`,t5.`type` AS `value2` FROM `doc_user` t LEFT JO… `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many2 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name` FROM `school_class` t LEFT JOIN (SELECT t2.`class_id` AS … `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many3 | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many3_1 | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`user_id`,t.`user_name`,t.`user_age`,t.`create_time` FROM `m8_user2` t … `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many3_2 | 需要转化 | 已核对 | tests/java_role_test.bsl picks；文字转成数用 as，见 exec_test | `` SELECT t.`user_id`,t.`user_name`,t.`user_age`,t.`create_time` FROM `m8_user2` t … `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many4 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many4_1 | 需要转化 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`user_id`,t.`user_name`,t.`user_age`,t.`create_time` FROM `m8_user2` t … `` |
| mysql8/ManyJoinTest.java#manyJoinMany2Many10 | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`user_id`,t.`user_name`,t.`user_age`,t.`create_time` FROM `m8_user2` t … `` |
| mysql8/ManyJoinTest.java#testManyJoinGroup | 可移植 | 已核对 | tests/java_role_test.bsl picks |  |
| mysql8/ManyJoinTest.java#testMany2Many2GroupJoin | 可移植 | 已核对 | tests/java_role_test.bsl picks | `` SELECT t.`id`,t.`name`,t.`age`,t.`create_time` FROM `m8_user` t LEFT JOIN (SELEC… `` |
| mysql8/MySQL8Test2.java#testPageSelectSubQueryCount | 可移植 | 已核对 | tests/java_bank_test.bsl cards、wide | `` SELECT COUNT(*) FROM `t_bank` t `` |

### 按 DTO 自动带出（selectAutoInclude）（`dto.autoInclude`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DirectRelationTest.java#test4 | 需要转化 | 已核对 | tests/java_relation_test.bsl direct | `` SELECT t.`c1`,t.`c2`,t.`c3`,t.`c4` FROM `direct1` t `` |
| DirectRelationTest.java#test5 | 需要转化 | 已核对 | tests/java_relation_test.bsl direct | `` SELECT t.`c1`,t.`c2`,t.`c3`,t.`c4` FROM `direct1` t `` |
| GeneralFunctionsTest.java#testKingbaseCte | 需要转化 | 已核对 | tests/exec_test.bsl cut_tree；with_ancestors + to_tree | `` WITH RECURSIVE \ `` |
| QueryTest14.java#test1 | 需要转化 | 已核对 | tests/java_role_test.bsl carried；用户带着角色、角色带着菜单：嵌套投影两层 | `` SELECT t.`id`,t.`name`,t.`password` FROM `t_test_user` t `` |
| QueryTest16.java#test111 | 不合适 | 不移植 | 验证 Java 的 VO 映射报错；列在编译期查 | `` SELECT t.`id` AS `__relation__id` FROM `sys_user` t WHERE t.`deleted` = ? `` |
| QueryTest19.java#testDoc99 | 需要转化 | 已核对 | tests/java_relation_test.bsl included；嵌套投影 | `` SELECT t.`id`,t.`name` FROM `t_user` t `` |
| QueryTest19.java#testDoc100 | 需要转化 | 已核对 | tests/java_relation_test.bsl included；嵌套投影 | `` SELECT t.`id`,t.`name` FROM `t_user` t `` |
| QueryTestRelationTest.java#testRelation | 需要转化 | 已核对 | tests/java_relation_test.bsl included、two_steps；嵌套投影一次取两层、分页 | `` SELECT `id`,`com_id`,`user_id`,`gw` FROM `my_com_user` `` |
| doc/DocTest1.java#testBlog5 | 需要转化 | 已核对 | tests/java_bank_test.bsl explained；语句出错：错误带着数据库自己的说明 | `` SELECT t1.`name` AS `uname1`,t3.`name` AS `uname2`,t.`id`,t.`name` FROM `test_se… `` |
| mysql8/IncludeConditionTest.java#testInclude3 | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；嵌套投影写在 select 里 | `` SELECT t.`id`,t.`name`,t.`version` AS `__relation__version` FROM `my_task` t WHE… `` |
| mysql8/IncludeConditionTest.java#testInclude4 | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；嵌套投影写在 select 里 | `` SELECT t.`id`,t.`name`,t.`version` FROM `my_task` t WHERE t.`id` = ? `` |
| mysql8/M8BankTest.java#testExtraFilter | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；DTO 的形状、条件直接写在 select 的嵌套投影里，不用另外标注的 DTO 类 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t `` |
| mysql8/M8BankTest.java#testExtraFilter2 | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；DTO 的形状、条件直接写在 select 的嵌套投影里，不用另外标注的 DTO 类 | `` SELECT IFNULL(t2.`__count2__`,0) AS `card_count`,t.`id`,t.`name`,t.`phone`,t.`ag… `` |
| mysql8/M8BankTest.java#testExtraDTO | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；DTO 的形状、条件直接写在 select 的嵌套投影里，不用另外标注的 DTO 类 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/M8BankTest.java#testExtraDTO123 | 需要转化 | 已核对 | tests/java_bank_test.bsl nested；DTO 的形状、条件直接写在 select 的嵌套投影里，不用另外标注的 DTO 类 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/M8BankTest.java#partitionBy | 需要转化 | 已核对 | tests/java_bank_test.bsl first；按组取前几个的 DTO 写成嵌套投影的 take（exec_test） | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/M8PCABTest.java#testFlat | 需要转化 | 已核对 | tests/java_include_test.bsl flat；隔着一层取写 query.path，要哪几列写在 select 里 | `` SELECT t.`id`,t.`name` FROM `m8_province` t `` |
| mysql8/M8PCABTest.java#testFlat1 | 需要转化 | 已核对 | tests/java_include_test.bsl flat；隔着一层取写 query.path，要哪几列写在 select 里 | `` SELECT t.`id`,t.`name` FROM `m8_province` t `` |
| mysql8/M8PCABTest.java#testFlat2 | 需要转化 | 已核对 | tests/java_include_test.bsl flat；隔着一层取写 query.path，要哪几列写在 select 里 | `` SELECT t.`id`,t.`name` FROM `m8_province` t `` |
| mysql8/M8Test1.java#test24 | 不合适 | 不移植 | 原件给投影出来的类配了关系；我们的结果行是当场写的结构体，接着连一次用户表就行（java_bank_test counts） | `` SELECT t1.`uid` AS `uid`,t1.`count` AS `count` FROM (SELECT t.`uid` AS `uid`,COU… `` |
| mysql8/M8Test1.java#test25 | 不合适 | 不移植 | 原件给投影出来的类配了关系；我们的结果行是当场写的结构体，接着连一次用户表就行（java_bank_test counts） | `` SELECT t1.`uid` AS `uid`,t1.`count` AS `count` FROM (SELECT t.`uid` AS `uid`,COU… `` |
| mysql8/ManyJoinTest.java#testFlatMenuOwner | 需要转化 | 已核对 | tests/java_role_test.bsl carried；DTO 的形状直接写在 select 的嵌套投影里，读出来再加工就是普通代码 |  |
| mysql8/ManyJoinTest.java#testFlatMenuOwnerFlatValueConverter | 需要转化 | 已核对 | tests/java_role_test.bsl carried；DTO 的形状直接写在 select 的嵌套投影里，读出来再加工就是普通代码 |  |
| mysql8/ManyJoinTest.java#testFlatMenuOwner1 | 需要转化 | 已核对 | tests/java_role_test.bsl carried；DTO 的形状直接写在 select 的嵌套投影里，读出来再加工就是普通代码 |  |
| mysql8/ManyJoinTest.java#testFlatExtra | 需要转化 | 已核对 | tests/java_role_test.bsl carried；DTO 的形状直接写在 select 的嵌套投影里，读出来再加工就是普通代码 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `m8_role` t `` |
| mysql8/MySQL8Test2.java#includePartitionBy | 需要转化 | 已核对 | tests/exec_test.bsl 嵌套投影的 take；每个父行取前几个 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/MySQL8Test2.java#includePartitionBy1 | 需要转化 | 已核对 | tests/exec_test.bsl 嵌套投影的 take；每个父行取前几个 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/MySQL8Test3.java#testTree2 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；往上是 with_ancestors | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `deep`,t1.`id`,t1.`parent_id`,t1.… `` |
| mysql8/MySQL8Test3.java#testTree3 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；往上是 with_ancestors | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `deep`,t1.`id`,t1.`parent_id`,t1.… `` |
| mysql8/MySQL8Test3.java#testTree4 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；往上是 with_ancestors | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `deep`,t1.`id`,t1.`parent_id`,t1.… `` |
| mysql8/MySQL8Test3.java#testTree5 | 不合适 | 不移植 | 结果类型里没有挂树用的键：编译期就报 |  |
| mysql8/MySQL8Test3.java#testQueryFirstLimit2 | 需要转化 | 已核对 | tests/exec_test.bsl one_of_many；tests/java_bank_test.bsl first | `` SELECT t2.`code`,t2.`type`,t2.`open_time`,t2.`uid` AS `__relation__uid` FROM (SE… `` |
| mysql8/MySQL8Test5.java#testSysDeptCTE | 需要转化 | 已核对 | tests/java_tail_test.bsl trees；往上走带层数；拼成树在内存里做 |  |
| pgsql/QueryCteTest.java#tree7 | 需要转化 | 已核对 | tests/java_tail_test.bsl trees；第几层当一列：会话上的 .recursive(名字) 加 step( | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree7 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree8 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |

### 按对象筛选排序（whereObject / orderByObject）（`dto.object`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest.java#query15 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request；按请求对象筛：每个字段一截条件，没填的不写进 SQL | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` > ? `` |
| QueryTest.java#query18 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request、by_sort；排序的列名只认结果里有的，不认识的报 unknown_column | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` > ?… `` |
| QueryTest14.java#testClose | 需要转化 | 已核对 | tests/java_query_test.bsl by_sort；排序的列没给就不排 | `` SELECT t.`order` AS `top` FROM `t_blog` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.… `` |
| QueryTest18.java#test11 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12、conditions；空的参数写成 x.len == 0 or …，运行时折掉那一截 |  |
| QueryTest18.java#test13 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12、conditions；空的参数写成 x.len == 0 or …，运行时折掉那一截 | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest18.java#rangeTest1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest1_2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest1_3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest1_4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest1_5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest1_6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest19.java#testMyFilter | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；空的参数用 x.len == 0 or … 去掉 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `title` LIKE ? `` |
| QueryTest19.java#test1 | 需要转化 | 已核对 | tests/exec_test.bsl @Embed；值对象的字段：u.address.city | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t WH… `` |
| QueryTest2.java#queryTest17 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request：按请求对象筛选；条件写成 f.x == null or …，没填的运行时折掉；比查到几行，不比 SQL 文本 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#queryTest18 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request：按请求对象筛选；条件写成 f.x == null or …，没填的运行时折掉；比查到几行，不比 SQL 文本 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#queryTest18_1 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request：按请求对象筛选；条件写成 f.x == null or …，没填的运行时折掉；比查到几行，不比 SQL 文本 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#queryTest18_2 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request：按请求对象筛选；条件写成 f.x == null or …，没填的运行时折掉；比查到几行，不比 SQL 文本 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#queryTest19 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request：按请求对象筛选；整个不要条件就是空的请求 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#queryTest20 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request：按请求对象筛选；条件写成 f.x == null or …，没填的运行时折掉；比查到几行，不比 SQL 文本 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#dynamicSort | 需要转化 | 已核对 | tests/java_query_test.bsl by_sort：按请求里的列名排序；table(req)：只认结果里有的列，别的报 unknown_column | `` SELECT t.`id`,t.`title`,t.`content` FROM `t_blog` t WHERE t.`deleted` = ? ORDER … `` |
| QueryTest2.java#dynamicSort2 | 需要转化 | 已核对 | tests/java_query_test.bsl by_sort：按请求里的列名排序；table(req)：只认结果里有的列，别的报 unknown_column | `` SELECT t.`id`,t.`title`,t.`content` FROM `t_blog` t WHERE t.`deleted` = ? ORDER … `` |
| QueryTest2.java#dynamicSort3 | 需要转化 | 已核对 | tests/java_query_test.bsl by_sort：按请求里的列名排序；table(req)：只认结果里有的列，别的报 unknown_column | `` SELECT t.`id`,t.`title`,t.`content` FROM `t_blog` t INNER JOIN `t_topic` t1 ON t… `` |
| QueryTest2.java#dynamicSort4 | 需要转化 | 已核对 | tests/java_query_test.bsl by_sort：按请求里的列名排序；table(req)：只认结果里有的列，别的报 unknown_column | `` SELECT t.`id`,t.`title`,t.`content` FROM `t_blog` t INNER JOIN `t_topic` t1 ON t… `` |
| QueryTest21.java#testOrderBy2 | 需要转化 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest24.java#testContains2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；数字转成文字再找；空的参数用 x.len == 0 or … 去掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#testContains3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；数字转成文字再找；空的参数用 x.len == 0 or … 去掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test14 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test15 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test16 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test17 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test18 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test19 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test20 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test21 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test22 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test23 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test24 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test25 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#test26 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；条件当布尔选出来 | `` SELECT (t.`create_time` < ? AND t.`title` = ?) FROM `t_blog` t WHERE t.`deleted`… `` |
| QueryTest24.java#test27 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；条件当布尔选出来 | `` SELECT DATE_FORMAT(t.`create_time`,'%Y-%m') AS `value1`,(DATE_FORMAT(t.`create_t… `` |
| QueryTest24.java#test28 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；条件当布尔选出来 | `` SELECT DATE_FORMAT(t.`create_time`,'%Y-%m') AS `value1`,((DATE_FORMAT(t.`create_… `` |
| QueryTest24.java#test29 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；条件当布尔选出来 | `` SELECT (t.`create_time` < ? AND t.`title` = ?) FROM `t_blog` t WHERE t.`deleted`… `` |
| QueryTest3.java#query124 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest3.java#query124_5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；没给值的条件写 key.len == 0 or …，运行时折掉 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| QueryTest3.java#dynamicWhere1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest3.java#orderTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；table(req)：没有的列报 unknown_column | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest3.java#orderTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；table(req)：没有的列报 unknown_column |  |
| QueryTest4.java#joinTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest4.java#joinTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest4.java#joinTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables；八张表自连加一串条件：同十张表那条 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest4.java#joinTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest4.java#joinTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest4.java#joinTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest4.java#joinTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| QueryTest5.java#joinTest1_2 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| QueryTest5.java#joinTest1_3 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| QueryTest5.java#joinTest1_4 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t2.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest5.java#joinTest1_5 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t2.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest5.java#joinTest1_6 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t2.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest5.java#joinTest1_7 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t2.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest5.java#joinTest1_8 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t2.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest5.java#joinTest1_9 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；表不在时报数据库的错；聚合的值在存在的表上比；默认值写 ?? | `` SELECT AVG(t2.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`i… `` |
| QueryTest5.java#joinTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTest5.java#joinTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接；四到十张表是同一条路（连接的源是一个元组），用十张的核对结果；没给值的条件不写 | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t LEFT JOIN `t_topic` t1 O… `` |
| QueryTestRelationTest.java#test1_1 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层的条件、列；没给值不筛 | `` SELECT (CASE WHEN t1.`name` LIKE ? THEN ? ELSE ? END) AS `value1` FROM `my_com_u… `` |
| QueryTestRelationTest.java#test2 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层的条件、列；没给值不筛 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`gw` FROM `my_com_user` t `` |
| QueryTestRelationTest.java#relationTest0 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；空文字当条件是照写比较，要不筛自己写 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`gw` FROM `my_com_user` t WHERE EXISTS(SE… `` |
| QueryTestRelationTest.java#relationTest0_2 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；空文字当条件是照写比较，要不筛自己写 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t WH… `` |
| QueryTestRelationTest.java#relationTest0_3 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；子查询里用外面那行的关系：IN、any、count | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest0_4 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；子查询里用外面那行的关系：IN、any、count | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest0_5 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；子查询里用外面那行的关系：IN、any、count | `` SELECT (SELECT COUNT(*) FROM `my_sign_up` t2 WHERE t2.`com_id` = t1.`com_id`) AS… `` |
| QueryTestRelationTest.java#relationTest0_6 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；按关系上的列排 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest0_7 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；Java 写原生片段的几处直接写表达式 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t LE… `` |
| QueryTestRelationTest.java#relationTest0_8 | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；Java 写原生片段的几处直接写表达式 | `` SELECT t1.`com_id` AS `value1` FROM `my_sign_up` t LEFT JOIN `my_com_user` t1 ON… `` |
| QueryTestRelationTest.java#testDirectWhere | 需要转化 | 已核对 | tests/java_relation_test.bsl two_steps；隔着两层直接写 a.city.province.name，不用另配“直达”的关系 | `` SELECT t.`id`,t.`com_id`,t.`user_id`,t.`time`,t.`content` FROM `my_sign_up` t `` |
| doc/DocTest.java#test1 | 需要转化 | 已核对 | tests/java_query_test.bsl by_request；按请求对象筛选，没填的跳过 | `` SELECT COUNT(*) FROM `t_sys_user` WHERE `name` LIKE ? AND `phone` LIKE ? AND `cr… `` |
| mysql8/ExampleTest.java#sampleTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl general；条件写在 if 里、空值过滤写 (x == null or …) |  |
| mysql8/M8BankTest.java#test4 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；关系上的聚合要不要合成分组的 LEFT JOIN 写在那一处（group_join()），不是整条查询的开关 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8BankTest.java#test9 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards；空的参数那一截写成 name == null or …，运行时折掉（Java 版靠 filterConfigure 整条开关） | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/M8BankTest.java#test10 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards | `` SELECT t.`code` AS `value1`,t2.`name` AS `value2`,t1.`name` AS `value3` FROM `t_… `` |
| mysql8/M8QueryTest.java#whereObject1 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards；查询对象就是条件里判空：name == null or … | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |
| mysql8/M8QueryTest.java#whereObject2 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；EXISTS 和 group_join 两种写法结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8QueryTest.java#whereObject3 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；EXISTS 和 group_join 两种写法结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t WHE… `` |
| mysql8/M8QueryTest.java#whereObject4 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；EXISTS 和 group_join 两种写法结果一样 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/M8QueryTest.java#whereObject6 | 需要转化 | 已核对 | tests/java_bank_test.bsl having；查询对象就是条件里判空；LIKE 里的 % _ 当字面量在同一个文件的 odd_text | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure1 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t WHERE EXISTS(SELECT 1 FRO… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure2 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t WHERE EXISTS(SELECT 1 FRO… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure3 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t LEFT JOIN (SELECT t1.`ban… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure3_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t LEFT JOIN (SELECT t1.`ban… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure4 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t LEFT JOIN (SELECT t1.`ban… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure5 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/MySQL8Test2.java#testFilterConfigure6 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/MySQL8Test2.java#testFilterConfigure7 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t `` |
| mysql8/MySQL8Test2.java#testFilterConfigure8 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t LEFT JOIN (SELECT t1.`id`… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure9 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t LEFT JOIN (SELECT t1.`id`… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure10 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t WHERE EXISTS(SELECT 1 FRO… `` |
| mysql8/MySQL8Test2.java#testFilterConfigure11 | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、having；空的参数写成 x.len == 0 or …，运行时折掉那一截；要不要连 EXISTS 一起去掉看括号括在哪 | `` SELECT t.`id`,t.`name`,t.`create_time` FROM `t_bank` t WHERE EXISTS(SELECT 1 FRO… `` |
| mysql8/MySQL8Test2.java#testSumCount | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、wide；几个条件的聚合合不合成一个分组的连接由写法定（group_join()） | `` SELECT IFNULL(t2.`__sum2__`,0) AS `value1`,IFNULL(t2.`__sum3__`,0) AS `value2` F… `` |
| mysql8/MySQL8Test2.java#testMerge | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、wide；几个条件的聚合合不合成一个分组的连接由写法定（group_join()） | `` SELECT IFNULL(t2.`__count2__`,0) AS `value1`,IFNULL(t2.`__count3__`,0) AS `value… `` |
| mysql8/MySQL8Test2.java#testMerge2 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、wide；几个条件的聚合合不合成一个分组的连接由写法定（group_join()） | `` SELECT COUNT(*) FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__group_key1… `` |
| mysql8/MySQL8Test2.java#testMerge3 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、wide；几个条件的聚合合不合成一个分组的连接由写法定（group_join()） | `` SELECT COUNT(*) FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__group_key1… `` |
| mysql8/MySQL8Test2.java#testMerge4 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、wide；几个条件的聚合合不合成一个分组的连接由写法定（group_join()） | `` SELECT COUNT(*) FROM `m8_province` t WHERE t.`name` LIKE CONCAT('%',?,'%') `` |
| mysql8/MySQL8Test2.java#testMerge5 | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、wide；几个条件的聚合合不合成一个分组的连接由写法定（group_join()） | `` SELECT COUNT(*) FROM `m8_province` t LEFT JOIN (SELECT t1.`pid` AS `__group_key1… `` |
| mysql8/MySQL8Test3.java#testDynamicJoin | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、few；空的参数用 x.len == 0 or … 去掉 |  |
| mysql8/MySQL8Test3.java#thisConfigureTest | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、few；空的参数用 x.len == 0 or … 去掉 | `` SELECT COUNT(*) FROM `t_sys_user` t `` |
| mysql8/MySQL8Test4.java#testSubQueryCountCompareNull2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；没给值就不筛写在条件里：least == null or … | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test4.java#testTimeAfterNull2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；没给值就不筛写在条件里：least == null or … | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test4.java#testTimeBeforeNull2 | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；没给值就不筛写在条件里：least == null or … | `` SELECT `id`,`name`,`phone`,`age`,`create_time` FROM `t_sys_user` `` |
| mysql8/MySQL8Test4.java#testFilter | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；各自的条件写在各自的来源上（先筛再连） | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test4.java#testFilterAndDependency | 需要转化 | 已核对 | tests/java_bank_test.bsl some_card；各自的条件写在各自的来源上（先筛再连） | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age`,t.`create_time` FROM `t_sys_user` t LEF… `` |
| mysql8/MySQL8Test5.java#testToSelectPageResult | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text；take 写在 select 前面：先分页再拼；条件没给值就不筛 | `` SELECT t1.`id`,t1.`name`,t1.`create_time`,t3.`__joining2__` AS `__part__column1`… `` |

### 树（toTreeList / asTreeCTE）（`tree`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest11.java#testCTE1 | 可移植 | 已核对 | tests/exec_test.bsl with_descendants；比结果不比 SQL 文本 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE1 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE1_1 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE2 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE3 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE4 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE5 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE6 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`stars`,t1.… `` |
| QueryTest7.java#testCTE7 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、全部下级 / 上级；with_descendants / with_ancestors(.id, .parent_id, .{ .levels = n })；每行在第几层不带出来，挂成树以后自然知道 | `` WITH RECURSIVE `abc` AS ( (SELECT 0 AS `xyz`,t1.`id`,t1.`stars`,t1.`title`,t1.`c… `` |
| mysql8/MySQL8Test2.java#cteViewTree1 | 可移植 | 已核对 | tests/exec_test.bsl with_descendants；树从实体的主键和父键走；连出来的树先写成视图 |  |
| mysql8/MySQL8Test2.java#cteViewTree2 | 需要转化 | 已核对 | tests/exec_test.bsl with_descendants；树从实体的主键和父键走；连出来的树先写成视图 |  |
| mysql8/MySQL8Test3.java#testTree | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；往上是 with_ancestors | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`parent_id`… `` |
| mysql8/MySQL8Test3.java#testTree_1 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；往上是 with_ancestors | `` WITH RECURSIVE `as_tree_cte` AS ( (SELECT 0 AS `cte_deep`,t1.`id`,t1.`parent_id`… `` |
| pgsql/QueryTest19.java#tree7_1 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree7_2 | 需要转化 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree9 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree10 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、拦截器；拦截器在查询上开关，树的每一步都带着 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree10_1 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、拦截器；拦截器在查询上开关，树的每一步都带着 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree11 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树、拦截器；拦截器在查询上开关，树的每一步都带着 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#tree12 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#testToTreeList | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#testToTreeList2 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#testToTreeList3 | 需要转化 | 已核对 | tests/exec_test.bsl case_37；with_descendants_in | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#testToTreeListDTO | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 | `` WITH RECURSIVE \ `` |
| pgsql/QueryTest19.java#cteViewTree1 | 可移植 | 已核对 | tests/exec_test.bsl 挂成树；树接着连、分组、放进 IN、选成别的样子再挂；第几层看 children 套了几层 |  |

### 按键填充（fillMany / fillOne）（`fill`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| RelationTest.java#provinceVoTest | 需要转化 | 已核对 | tests/java_relation_test.bsl 按键填充、分组；g.count(\|c\| => 条件) |  |
| RelationTest.java#provinceTest2 | 可移植 | 已核对 | tests/java_relation_test.bsl 按键填充、分组 |  |
| RelationTest.java#provinceTest3 | 可移植 | 已核对 | tests/java_relation_test.bsl 按键填充、分组 |  |
| RelationTest.java#provinceTest4 | 可移植 | 已核对 | tests/java_relation_test.bsl filled；fill_many / fill_one | `` SELECT `code`,`name` FROM `t_province` `` |

### 字符串聚合（joining）（`func.joining`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| MyTest1.java#testGroup15 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(t.`title`,2,2) AS `id`,MAX(t.`title`) AS `title`,MIN(CAST(t.`stars… `` |
| MyTest2.java#testGroup15 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(t.`title`,2,2) AS `id`,MAX(t.`title`) AS `title`,MIN(CAST(t.`stars… `` |
| QueryTest10.java#testDraft20 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；按子串（计算属性）分组、按日期的文字排 | `` SELECT SUBSTR(t.`content`,1,8) AS `value1`,GROUP_CONCAT(t.`id` SEPARATOR ?) AS `… `` |
| QueryTest12.java#testDraft21 | 可移植 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testNum8 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；FIND_IN_SET 写 text.csv_has(子查询拼出来的, 值) | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testOrSub1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；FIND_IN_SET 写 text.csv_has(子查询拼出来的, 值) | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest14.java#testMapQuery | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query | `` SELECT * FROM `t_topic` WHERE `id` = ? `` |
| QueryTest17.java#xxx123 | 可移植 | 已核对 | tests/java_query_test.bsl many_tables；连接后分组再拼文字 | `` SELECT t.`id` AS `my_code`,GROUP_CONCAT(t1.`title` SEPARATOR ?) AS `my_name` FRO… `` |
| QueryTest19.java#testaaa | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere |  |
| QueryTest22.java#testSelectAnyElement2 | 可移植 | 已核对 | tests/java_bank_test.bsl few | `` SELECT (SELECT GROUP_CONCAT(t1.`code` SEPARATOR ?) FROM `doc_bank_card` t1 WHERE… `` |
| QueryTest26.java#joiningTest | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11 |  |
| StringFunctionsTest.java#joining2MySQL | 可移植 | 已核对 | tests/java_bank_test.bsl；join_text / join_text_distinct，组里、关系上，带条件 | `` SELECT t.`code` AS `value1`,GROUP_CONCAT(DISTINCT (CASE WHEN t.`type` = ? THEN t… `` |
| StringFunctionsTest.java#joiningMySQL | 可移植 | 已核对 | tests/java_bank_test.bsl；join_text / join_text_distinct，组里、关系上，带条件 | `` SELECT t.`code` AS `value1`,GROUP_CONCAT(DISTINCT (CASE WHEN t.`type` = ? THEN t… `` |
| StringFunctionsTest.java#joiningMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT t.[code] AS [value1],STRING_AGG(DISTINCT (CASE WHEN t.[type] = ? THEN t1.… `` |
| StringFunctionsTest.java#joiningPGSQL | 可移植 | 已核对 | tests/java_bank_test.bsl；join_text / join_text_distinct，组里、关系上，带条件 | `` SELECT t.\ `` |
| StringFunctionsTest.java#joiningORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT t.\ `` |
| mysql8/MySQL8Test2.java#testGroupConcat1 | 可移植 | 已核对 | tests/java_bank_test.bsl wide；join_text_distinct；SQLite 只能用逗号分 | `` SELECT t.`id` AS `value1`,GROUP_CONCAT(DISTINCT t.`title` SEPARATOR ?) AS `value… `` |
| mysql8/MySQL8Test5.java#testManyLimit1_1 | 可移植 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t4.`__joining2__` AS `value2` FROM `m8_user` t LEFT JO… `` |
| mysql8/MySQL8Test5.java#testManyLimit2 | 可移植 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t4.`__joining2__` AS `value2` FROM `m8_user` t LEFT JO… `` |
| mysql8/MySQL8Test5.java#testManyLimit4 | 可移植 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t2.`__joining2__` AS `value2` FROM `t_sys_user` t LEFT… `` |
| mysql8/MySQL8Test5.java#testManyLimit7 | 可移植 | 已核对 | tests/java_bank_test.bsl joined_text、few；多对多 tests/java_role_test.bsl picks；先排再取一段再拼：.order_by(…).take(n).join_text(…) | `` SELECT t.`id` AS `value1`,t2.`__joining2__` AS `value2` FROM `t_sys_user` t LEFT… `` |
| mysql8/MySQL8Test5.java#testJoining1 | 可移植 | 已核对 | tests/java_bank_test.bsl joined_text；按两列排好再拼 | `` SELECT t.`id`,t.`name`,t.`create_time`,t2.`__joining2__` AS `__part__column1` FR… `` |
| mysql8/MySQL8Test5.java#testJoining2 | 可移植 | 已核对 | tests/java_bank_test.bsl joined_text；join_text_distinct 按自己排（DISTINCT 和按别的列排，PG 不许） | `` SELECT t.`id`,t.`name`,t.`create_time`,t2.`__joining2__` AS `__part__column1` FR… `` |
| mysql8/MySQL8Test5.java#testToSelectPageResult2 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text；take 写在 select 前面：先分页再拼；条件没给值就不筛 | `` SELECT t1.`id`,t1.`name`,t1.`create_time`,t3.`__joining2__` AS `__part__column1`… `` |
| mysql8/MySQL8Test5.java#testToSelectPageResult3 | 需要转化 | 已核对 | tests/java_bank_test.bsl joined_text；take 写在 select 前面：先分页再拼；条件没给值就不筛 | `` SELECT t1.`id`,t1.`name`,t1.`create_time`,t3.`__joining2__` AS `__part__column1`… `` |
| pgsql/QueryTest19.java#testJoining | 可移植 | 已核对 | tests/java_query_test.bsl query_test27、functions | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testJoining2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27、functions | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testJoining3 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27、functions | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testJoining4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27、functions | `` SELECT t.\ `` |

### 日期函数（`func.date`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DateTimeFunctionsTest.java#formatMySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest | `` SELECT t.`create_time` AS `value1`,DATE_FORMAT(t.`create_time`,'%Y年%m-01 %H:%i分%… `` |
| DateTimeFunctionsTest.java#dayOfYearMySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest | `` SELECT t.`create_time` AS `value1`,DAYOFYEAR(t.`create_time`) AS `value2` FROM `… `` |
| DateTimeFunctionsTest.java#dayOfWeekSunDayIsEndDayMySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest；weekday：周一是 0，Java 的是 1 | `` SELECT t.`create_time` AS `value1`,(WEEKDAY(t.`create_time`)+1) AS `value2` FROM… `` |
| DateTimeFunctionsTest.java#durationMySQL | 可移植 | 已核对 | tests/java_query_test.bsl DateTimeFunctionsTest；seconds_until，天、小时、分钟由它除出来 | `` SELECT t.`create_time` AS `value1`,timestampdiff(DAY, t.`create_time`, ?) AS `va… `` |
| DateTimeFunctionsTest.java#testConstant | 需要转化 | 已核对 | tests/java_tail_test.bsl clock；dates.now()：库的钟（UTC），只给一个 | `` SELECT NOW() AS `value1`,UTC_TIMESTAMP() AS `value2` FROM `t_blog` t WHERE t.`de… `` |
| GenericTest2.java#sqlFormat | 不合适 | 不移植 | 只是把 SQL 排版打出来，没有断言 | `` SELECT IFNULL(t2.`__sum2__`,0) AS `value1`,IFNULL(t2.`__sum3__`,0) AS `value2` F… `` |
| MyTest1.java#testDraft4 | 可移植 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(t.`create_time`, interval (?) month) AS `value1` FROM `t_blog` t… `` |
| MyTest1.java#testDraft5 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(date_add(t.`create_time`, interval (?) month), interval (?) day)… `` |
| MyTest1.java#testExists | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；另一张表的子查询当条件、当一列 | `` SELECT t.`id` AS `value1`,t.`title` AS `value2`,t.`create_time` AS `value3`,(SEL… `` |
| MyTest1.java#testSelect3 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` AS `id`,DATE_FORMAT(t.`create_time`,'%Y-%m-%d') AS `id`,SUBSTR(… `` |
| MyTest1.java#testSelect4 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`id`,t.`title`,DATE_FORMAT(t.`create_time`,'%Y-%m-%d') AS `title` FROM … `` |
| MyTest2.java#testTuple4 | 可移植 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(t.`create_time`, interval (?) month) AS `value1` FROM `t_blog` t… `` |
| MyTest2.java#testTuple5 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(date_add(t.`create_time`, interval (?) month), interval (?) day)… `` |
| MyTest2.java#testExists | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；另一张表的子查询当条件、当一列 | `` SELECT t.`id` AS `value1`,t.`title` AS `value2`,t.`create_time` AS `value3`,(SEL… `` |
| MyTest2.java#testSelect3 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` AS `id`,DATE_FORMAT(t.`create_time`,'%Y-%m-%d') AS `id`,SUBSTR(… `` |
| MyTest2.java#testSelect4 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`id`,t.`title`,DATE_FORMAT(t.`create_time`,'%Y-%m-%d') AS `title` FROM … `` |
| QueryTest.java#query7 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围 |  |
| QueryTest.java#query68 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`id`,t.`username`,t.`phone`,t.`id_card`,t.`address`,IFNULL(t.`create_ti… `` |
| QueryTest10.java#testQuery8 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test10；空列表：in 一行都没有、not in 全部 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest10.java#testVO1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；连接后选几列、标量子查询、EXISTS | `` SELECT t.`id`,t1.`title` AS `field1`,t2.`id` AS `field2` FROM `t_topic` t LEFT J… `` |
| QueryTest10.java#testLike1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test10；空列表：in 一行都没有、not in 全部 | `` SELECT t2.`id`,t2.`content`,t2.`create_time`,t3.`stars` FROM (SELECT t.`id`,t.`c… `` |
| QueryTest10.java#testDraft12 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,REPLACE(LOWER(t.`title`),?,?) AS `value2`,UPPER(t.`tit… `` |
| QueryTest10.java#testDraft13 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,TRIM(LOWER(t.`title`)) AS `value2`,UPPER(TRIM(t.`title… `` |
| QueryTest10.java#testDraft14 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,LTRIM(LOWER(t.`title`)) AS `value2`,UPPER(LTRIM(t.`tit… `` |
| QueryTest10.java#testDraft15 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,RTRIM(LOWER(t.`title`)) AS `value2`,UPPER(RTRIM(t.`tit… `` |
| QueryTest10.java#testDraft16 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,LOWER(t.`title`) AS `value2` FROM `t_topic` t WHERE LT… `` |
| QueryTest10.java#test222 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27；按子串（计算属性）分组、按日期的文字排 |  |
| QueryTest11.java#testx15 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；日期直接用 <= 比 | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testx16 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；日期直接用 <= 比 | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testx17 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；日期直接用 <= 比 |  |
| QueryTest11.java#testx18 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；日期直接用 <= 比 | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testx21 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11 | `` SELECT YEAR(t.`create_time`) AS `value1`,MONTH(t.`create_time`) AS `value2`,SUM(… `` |
| QueryTest11.java#testOrder | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11、query_test12 | `` SELECT t.`title`,t.`id`,DATE_FORMAT(t.`create_time`,'%Y-%m-%d %H:%i:%s') FROM `t… `` |
| QueryTest11.java#testOrder1 | 不合适 | 不移植 | 在 JSON 列的原文里找字：按路径取出来比（p.title.name） | `` SELECT t.`title`,t.`id`,DATE_FORMAT(t.`create_time`,'%Y-%m-%d %H:%i:%s') FROM `t… `` |
| QueryTest12.java#orderTest1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test12、by_sort；运行时决定按不按这个键排见 by_sort；空值排最后写成先按 x == null 排 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` ORDER BY `id` ASC `` |
| QueryTest13.java#testMultiSelect | 需要转化 | 已核对 | tests/java_query_test.bsl derived_and_pieces；日期、截取、空白这些条件；多表各选几列见 joined | `` SELECT t.`id`,t.`content`,t.`create_time` AS `create_time`,t1.`address`,t1.`id_c… `` |
| QueryTest14.java#testOracle | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT \ `` |
| QueryTest14.java#testPlus | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts；日期在 basalt 里算好当参数 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` < d… `` |
| QueryTest14.java#testPlus_1 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts；日期在 basalt 里算好当参数 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` < d… `` |
| QueryTest14.java#testPropertyFunc | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts；日期在 basalt 里算好当参数 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` < C… `` |
| QueryTest15.java#tes123txxx | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27 |  |
| QueryTest15.java#test122345 | 可移植 | 已核对 | tests/java_query_test.bsl date_parts；三家各跑一遍，不比 SQL 文本 | `` SELECT \ `` |
| QueryTest15.java#test123 | 可移植 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE DATE_FORMAT(`crea… `` |
| QueryTest15.java#testa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT DATE_FORMAT(t.`create_time`,'%Y-%m') AS `value1`,COUNT(*) AS `value2` FRO… `` |
| QueryTest15.java#testColumn | 需要转化 | 已核对 | tests/java_query_test.bsl functions、query_test24；选哪几列写在 select 里 | `` SELECT t.`create_time` FROM `t_topic` t WHERE t.`id` = ? AND DATE_FORMAT(t.`crea… `` |
| QueryTest15.java#testFETCHER | 需要转化 | 已核对 | tests/java_query_test.bsl functions、query_test24；选哪几列写在 select 里 | `` SELECT t.`id`,t.`create_time`,t.`title` FROM `t_topic` t WHERE t.`id` = ? AND DA… `` |
| QueryTest15.java#test1223456 | 可移植 | 已核对 | tests/java_query_test.bsl date_parts；三家各跑一遍，不比 SQL 文本 | `` SELECT \ `` |
| QueryTest17.java#test12234567 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；dates.format | `` SELECT \ `` |
| QueryTest18.java#test10 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest18.java#testxx | 需要转化 | 已核对 | tests/exec_test.bsl of_sql；一段原生 SQL 当源，接着写条件、连接 |  |
| QueryTest18.java#easyQuery | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts |  |
| QueryTest18.java#easyQueryPrint1 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts |  |
| QueryTest18.java#Sum | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest18.java#Sum1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest19.java#test2 | 需要转化 | 已核对 | tests/exec_test.bsl @Embed；值对象的字段：u.address.city | `` SELECT t.`id`,t.`company_id`,t.`name`,t.`age`,t.`create_time` FROM `t_user` t LE… `` |
| QueryTest19.java#testNow | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；现在几点由程序给（DateTime.now_utc()），当参数 |  |
| QueryTest2.java#queryTest16 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest20.java#test1 | 不合适 | 不移植 | 季度的文字格式是 Java 的工具函数 |  |
| QueryTest23.java#datetimeformat | 可移植 | 已核对 | tests/java_query_test.bsl date_parts | `` SELECT t.`create_time` AS `value1`,DATE_FORMAT(t.`create_time`,'%Y年%m-01 %H:%i分%… `` |
| QueryTest23.java#formatMySQL | 可移植 | 已核对 | tests/java_query_test.bsl date_parts | `` SELECT t.`create_time` AS `value1`,DATE_FORMAT(t.`create_time`,'%Y年%m-01 %H:%i分%… `` |
| QueryTest26.java#test1 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest26.java#test2 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest26.java#test3 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest26.java#test4 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest26.java#test5 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest26.java#test6 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest26.java#test7 | 不合适 | 不移植 | 读回来以后逐列换个样子：在取到的行上写普通代码；能翻成 SQL 的（拼接、日期格式）直接写在 select 里 |  |
| QueryTest3.java#testAndOr1 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` = ? AND (`ti… `` |
| QueryTest3.java#dynamicWhere | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法；没给值的条件写 key == null or …，运行时折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest3.java#query9 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法；整个取回来逐行看；流式读在驱动那层 |  |
| QueryTest3.java#query9_x | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；stream()：一行一行取 |  |
| QueryTest3.java#query9_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；stream()：一行一行取 |  |
| QueryTest3.java#orTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法；没给值的条件写 key == null or …，运行时折掉 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` = ? `` |
| QueryTest3.java#orTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` = ? `` |
| QueryTest3.java#orTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` `` |
| QueryTest3.java#orTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest3.java#orTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；没给值的条件写 key.len == 0 or …，运行时折掉 |  |
| QueryTest3.java#testOrder1 | 需要转化 | 已核对 | tests/java_tail_test.bsl segments；排序里的 SQL 片段：挂 @query.SqlFn 的函数 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest4.java#testSQLFunc7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT DATE_FORMAT(t.`create_time`,'%Y-%m-%d') AS `title` FROM `t_topic` t WHERE… `` |
| QueryTest4.java#testSQLFunc12_1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE IFNULL(`id`,?) = … `` |
| QueryTest9.java#entityQuery1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9 |  |
| QueryTest9.java#testDsl1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `stars` = ? `` |
| QueryTest9.java#testDsl2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；组的条件写 where( | `` SELECT COUNT(t.`id`) AS `stars`,DATE_FORMAT(t.`create_time`,'%Y/%m/%d') AS `titl… `` |
| QueryTest9.java#testDsl3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9、query_test7 | `` SELECT CAST(IFNULL(t.`stars`,?) AS CHAR) AS `title`,IFNULL(t.`id`,'') AS `alias`… `` |
| QueryTest9.java#testDsl5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9、query_test7 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `create_time` <= … `` |
| QueryTest9.java#dslTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；组的条件写 where( | `` SELECT t.`title` FROM `t_topic` t WHERE t.`create_time` <= IFNULL(t.`create_time… `` |
| QueryTest9.java#dslTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9；结果是匿名结构体，不用 Map；IN 先写好的查询 | `` SELECT t.`stars`,t.`create_time`,t.`id` AS `abc`,t.`id` FROM `t_topic` t WHERE D… `` |
| QueryTest9.java#testQuery5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9、query_test7 | `` SELECT t.`id` AS `id`,COUNT(*) AS `star`,MAX(t.`id`) AS `title` FROM `t_blog` t … `` |
| doc/DocTest.java#test2 | 需要转化 | 已核对 | tests/java_query_test.bsl functions；换表名、日期按格式比、空值取默认 | `` SELECT t.`id`,t.`name`,t.`phone`,t.`depart_name` FROM `a222` t WHERE t.`id` = ? … `` |
| doc/DocTest.java#testLikeOr | 需要转化 | 已核对 | tests/java_fork_test.bsl picks | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| doc/DocTest.java#testSubQuerySelect | 需要转化 | 已核对 | tests/java_fork_test.bsl picks | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| doc/DocTest.java#testSubQuerySelect2 | 需要转化 | 已核对 | tests/java_fork_test.bsl picks | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| mysql8/M8BankTest.java#includeSubQuery4 | 可移植 | 已核对 | tests/java_bank_test.bsl nested | `` SELECT t.`name` AS `vo1`,t.`id` AS `vo2`,t.`phone` AS `vo3`,t.`id` AS `__relatio… `` |
| pgsql/QueryTest.java#query7 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 |  |
| pgsql/QueryTest.java#test123 | 可移植 | 已核对 | tests/java_query_test.bsl date_parts | `` SELECT \ `` |
| pgsql/QueryTest.java#testDuration | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts |  |
| pgsql/QueryTest19.java#datetimeformat | 可移植 | 已核对 | tests/java_query_test.bsl date_parts | `` SELECT t.\ `` |
| fork/functions/DateTruncSqlTest.java#postgresUsesDateTrunc | 可移植 | 已核对 | tests/exec_test.bsl；dates.trunc / trunc_date | `` SELECT DATE_TRUNC('quarter', t.\ `` |
| fork/functions/DateTruncSqlTest.java#mysqlRepeatsTheColumnForWeeks | 可移植 | 已核对 | tests/exec_test.bsl；dates.trunc / trunc_date | `` SELECT DATE_SUB(CAST(DATE_FORMAT(t.`created_at`,'%Y-%m-%d 00:00:00') AS DATETIME… `` |
| fork/functions/DateTruncSqlTest.java#unsupportedDialectSaysSo | 不合适 | 不移植 | 三个库都有 |  |
| fork/live/DateTruncLiveTest.java#truncatesToEachUnit | 需要转化 | 已核对 | tests/java_fork_test.bsl truncated；dates.trunc(e.at, .month) | `` CREATE COLUMN TABLE  `` |

### 字符串函数（`func.string`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| GeneralFunctionsTest.java#testDoubleConcat | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；插值 $"…" | `` SELECT \ `` |
| GenericTest2.java#StringCharSegmentTest2 | 可移植 | 已核对 | tests/crypt_test.bsl round_trips；我们用 AES-256-GCM，随机的字、中文、表情来回一样，取一段搜得到 |  |
| GenericTest2.java#easySm4EncryptionTest | 不合适 | 不移植 | SM4：我们只有 AES-256-GCM 一种 |  |
| GenericTest2.java#StringCharSegmentSm4Test2 | 可移植 | 已核对 | tests/crypt_test.bsl round_trips；我们用 AES-256-GCM，随机的字、中文、表情来回一样，取一段搜得到 |  |
| GenericTest2.java#StringCharSegmentTest3 | 可移植 | 已核对 | tests/crypt_test.bsl round_trips；我们用 AES-256-GCM，随机的字、中文、表情来回一样，取一段搜得到 |  |
| GenericTest2.java#easySm4EncryptionIdCardTest | 不合适 | 不移植 | SM4：我们只有 AES-256-GCM 一种 |  |
| InsertTest.java#insertTest | 可移植 | 已核对 | tests/java_query_test.bsl inserts |  |
| MathQueryTest.java#testPropertyMath | 需要转化 | 已核对 | tests/exec_test.bsl；查询里直接写 #sqrt / #floor / #round … | `` SELECT t.`test_value` AS `test_value`,ABS(t.`test_value`) AS `test_abs`,SIGN(t.`… `` |
| MathQueryTest.java#testPropertyMath2 | 需要转化 | 已核对 | tests/exec_test.bsl；查询里直接写 #sqrt / #floor / #round … | `` SELECT t.`test_value` AS `test_value`,ABS(t.`test_value`) AS `test_abs`,SIGN(t.`… `` |
| MyTest1.java#testDraft1 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；分组的键和别的列的最长长度一起选 | `` SELECT t.`content` AS `value1`,CHAR_LENGTH(t.`content`) AS `value2` FROM `t_blog… `` |
| MyTest1.java#testDraft1_1 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；分组的键和别的列的最长长度一起选 | `` SELECT t.`content` AS `value1`,CHAR_LENGTH(t.`content`) AS `value2` FROM `t_blog… `` |
| MyTest1.java#testDraft2 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；分组的键和别的列的最长长度一起选 | `` SELECT t.`content` AS `value1`,CHAR_LENGTH(t.`content`) AS `value2` FROM `t_blog… `` |
| MyTest1.java#testSelect5 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` AS `id`,SUBSTR(t.`title`,2,2) AS `title` FROM `t_topic` t WHERE… `` |
| MyTest1.java#testSelect6 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t2.`id` AS `id`,t2.`id_count` AS `id_count` FROM (SELECT t1.`id` AS `id`,… `` |
| MyTest1.java#testSelect6_1 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`id` AS `id`,COUNT(*) AS `id_count` FROM (SELECT t.`title` AS `id`,SUB… `` |
| MyTest1.java#testSelect6_2 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`id` AS `id`,MIN(t1.`id`) AS `id_count` FROM (SELECT t.`title` AS `id`… `` |
| MyTest1.java#testSelect7 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t2.`value1` AS `value1`,t2.`value2` AS `value2` FROM (SELECT t1.`value1` … `` |
| MyTest1.java#testSelect9 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`value1` AS `value1`,COUNT(*) AS `value2` FROM (SELECT t.`title` AS `v… `` |
| MyTest1.java#testGroup11 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT SUBSTR(t.`title`,2,2) AS `id`,COUNT(SUBSTR(t.`title`,2,2)) AS `star` FROM… `` |
| MyTest1.java#testGroup12 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`value1` AS `id`,COUNT(t1.`value2`) AS `star` FROM (SELECT t.`title` A… `` |
| MyTest1.java#testGroup13 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`value1` AS `id`,COUNT(t1.`value2`) AS `star` FROM (SELECT t.`title` A… `` |
| MyTest1.java#testGroup14 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t2.`id` AS `id`,t2.`star` AS `star` FROM (SELECT t1.`value1` AS `id`,COUN… `` |
| MyTest1.java#testGroup16 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(`title`,2,2) FROM `t_topic` WHERE `title` IS NOT NULL GROUP BY SUB… `` |
| MyTest1.java#testGroup17 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(`title`,2,2) FROM `t_topic` WHERE `title` IS NOT NULL GROUP BY SUB… `` |
| MyTest1.java#testGroup18 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(t.`title`,2,2) AS `value1`,COUNT(*) AS `value2` FROM `t_topic` t W… `` |
| MyTest1.java#testGroup19 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT SUBSTR(t.`title`,2,2) AS `value1`,IFNULL(t1.`score`,?) AS `value2`,COUNT(… `` |
| MyTest2.java#testTuple1 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；分组的键和别的列的最长长度一起选 | `` SELECT t.`content` AS `value1`,CHAR_LENGTH(t.`content`) AS `value2` FROM `t_blog… `` |
| MyTest2.java#testTuple1_1 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；分组的键和别的列的最长长度一起选 | `` SELECT t.`content` AS `value1`,CHAR_LENGTH(t.`content`) AS `value2` FROM `t_blog… `` |
| MyTest2.java#testTuple2 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；分组的键和别的列的最长长度一起选 | `` SELECT t.`content` AS `value1`,CHAR_LENGTH(t.`content`) AS `value2` FROM `t_blog… `` |
| MyTest2.java#testSelect5 | 可移植 | 已核对 | tests/java_query_test.bsl basic、functions；选到别的类型用 select 的结构体或匿名结构体 | `` SELECT t.`title` AS `id`,SUBSTR(t.`title`,2,2) AS `title` FROM `t_topic` t WHERE… `` |
| MyTest2.java#testSelect6 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t2.`id` AS `id`,t2.`id_count` AS `id_count` FROM (SELECT t1.`id` AS `id`,… `` |
| MyTest2.java#testSelect6_1 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`id` AS `id`,COUNT(*) AS `id_count` FROM (SELECT t.`title` AS `id`,SUB… `` |
| MyTest2.java#testSelect6_2 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`id` AS `id`,MIN(t1.`id`) AS `id_count` FROM (SELECT t.`title` AS `id`… `` |
| MyTest2.java#testSelect7 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t2.`value1` AS `value1`,t2.`value2` AS `value2` FROM (SELECT t1.`value1` … `` |
| MyTest2.java#testSelect9 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`value1` AS `value1`,COUNT(*) AS `value2` FROM (SELECT t.`title` AS `v… `` |
| MyTest2.java#testGroup11 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT SUBSTR(t.`title`,2,2) AS `id`,COUNT(SUBSTR(t.`title`,2,2)) AS `star` FROM… `` |
| MyTest2.java#testGroup12 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`value1` AS `id`,COUNT(t1.`value2`) AS `star` FROM (SELECT t.`title` A… `` |
| MyTest2.java#testGroup13 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t1.`value1` AS `id`,COUNT(t1.`value2`) AS `star` FROM (SELECT t.`title` A… `` |
| MyTest2.java#testGroup14 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t2.`id` AS `id`,t2.`star` AS `star` FROM (SELECT t1.`value1` AS `id`,COUN… `` |
| MyTest2.java#testGroup16 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(`title`,2,2) FROM `t_topic` WHERE `title` IS NOT NULL GROUP BY SUB… `` |
| MyTest2.java#testGroup17 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(`title`,2,2) FROM `t_topic` WHERE `title` IS NOT NULL GROUP BY SUB… `` |
| MyTest2.java#testGroup18 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；几种聚合一起要；HAVING | `` SELECT SUBSTR(t.`title`,2,2) AS `value1`,COUNT(*) AS `value2` FROM `t_topic` t W… `` |
| MyTest2.java#testGroup19 | 可移植 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT SUBSTR(t.`title`,2,2) AS `value1`,IFNULL(t1.`score`,?) AS `value2`,COUNT(… `` |
| QueryTest.java#query89 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query89_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query90 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query91 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query99 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；avg 给 ?f64，一行都没有是 null，默认值用 ?? 写 |  |
| QueryTest.java#query102_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 聚合 |  |
| QueryTest.java#query103 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；avg 给 ?f64，一行都没有是 null，默认值用 ?? 写 |  |
| QueryTest.java#query104 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；avg 给 ?f64，一行都没有是 null，默认值用 ?? 写 |  |
| QueryTest.java#query112 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query114 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query115 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query116 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query117 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query118 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query119 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接以后的聚合、排序 |  |
| QueryTest.java#query120 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；avg 给 ?f64，一行都没有是 null，默认值用 ?? 写 |  |
| QueryTest10.java#testDraft11 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,LOWER(t.`title`) AS `value2`,UPPER(t.`title`) AS `valu… `` |
| QueryTest10.java#testDraft17 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT t.`id` AS `value1`,REPLACE(LOWER(t.`title`),?,?) AS `value2` FROM `t_topi… `` |
| QueryTest10.java#testDraft18 | 可移植 | 已核对 | tests/java_query_test.bsl functions；compare、pad_start | `` SELECT t.`id` AS `value1`,STRCMP(t.`title`,t.`id`) AS `value2` FROM `t_topic` t … `` |
| QueryTest10.java#testDraft19 | 可移植 | 已核对 | tests/java_query_test.bsl functions；compare、pad_start | `` SELECT t.`id` AS `value1`,LPAD(t.`title`, 9, ?) AS `value2` FROM `t_topic` t WHE… `` |
| QueryTest11.java#testx14 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；空白用 .trim() == "" 判断 | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testx26 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；空白用 .trim() == "" 判断 | `` SELECT t.`id` AS `id`,(CASE t.`id` WHEN ? THEN 1 ELSE 0 END) AS `is_top`,(CASE S… `` |
| QueryTest12.java#testDoc19 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest14.java#testLikeColumn | 可移植 | 已核对 | tests/java_query_test.bsl query_test14；一列里找另一列的文字 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest17.java#test1 | 需要转化 | 已核对 | tests/java_query_test.bsl functions；文字的函数三个库结果一样 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest17.java#test3 | 需要转化 | 已核对 | tests/java_query_test.bsl functions；文字的函数三个库结果一样 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest17.java#textLikeFunc | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#testSubString | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#query112 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query114 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query115 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query116 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query117 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query118 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query119 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest2.java#query120 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：多表 |  |
| QueryTest23.java#testConcat | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23；插值字符串 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest23.java#testConcat2 | 不合适 | 不移植 | 插值里少写一个值编译不过，没有个数对不上的情况 |  |
| QueryTest23.java#testConcat3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23；插值字符串 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest23.java#testQueryConcat | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23；插值字符串 |  |
| QueryTest23.java#testIndexOf | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；% 和 _ 是普通的字 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest23.java#testMathx1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；每一行和内存里算的比；.sign() 能用了 | `` SELECT t.`score` AS `value1`,ABS(t.`score`) AS `value2`,SIN(t.`score`) AS `value… `` |
| QueryTest23.java#testMathx2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；每一行和内存里算的比；.sign() 能用了 | `` SELECT t.`score` AS `value1`,ROUND(t.`score`) AS `value2`,SIGN(t.`score`) AS `va… `` |
| QueryTest24.java#testContains | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24；数字转成文字再找；空的参数用 x.len == 0 or … 去掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest24.java#testdraft1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；先右连再左连 | `` SELECT SUBSTR(t2.`title`,2,2) AS `value1` FROM (SELECT t.`id`,t.`stars`,t.`title… `` |
| QueryTest24.java#testJoinParameterCount | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；先右连再左连 | `` SELECT SUBSTR(t2.`title`,2,2) AS `value1` FROM (SELECT t.`id`,t.`stars`,t.`title… `` |
| QueryTest3.java#query112 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表；没有行是 null，要默认值写 ?? 0 |  |
| QueryTest3.java#query114 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 |  |
| QueryTest3.java#query115 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表；没有行是 null，要默认值写 ?? 0 |  |
| QueryTest3.java#query116 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 |  |
| QueryTest3.java#query117 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 |  |
| QueryTest3.java#query118 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：连接以后分组、右连接 |  |
| QueryTest3.java#query119 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 |  |
| QueryTest3.java#query120 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：多表 |  |
| RelationTest.java#testSub3 | 可移植 | 已核对 | tests/java_relation_test.bsl 选导航到的行；可空的导航列上调方法，没有关联的行是 null | `` SELECT LOWER(t1.`name`) FROM `school_student` t LEFT JOIN `school_class` t1 ON t… `` |
| RelationTest.java#testSub4 | 需要转化 | 已核对 | tests/java_relation_test.bsl 选导航到的行 | `` SELECT LOWER(t1.`name`) FROM `school_student` t LEFT JOIN `school_class` t1 ON t… `` |
| SkipTest.java#test11 | 不合适 | 不移植 | 量数组和 HashMap 的访问速度，和 ORM 无关 |  |
| StringFunctionsTest.java#concatMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；fmt.alloc_print 的模板 | `` SELECT CONCAT(?,t.`code`,?,t.`type`) FROM `doc_bank_card` t WHERE CONCAT(t.`code… `` |
| StringFunctionsTest.java#concatMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT CONCAT(?,t.[code],?,t.[type]) FROM [doc_bank_card] t WHERE CONCAT(t.[code… `` |
| StringFunctionsTest.java#concatPGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；fmt.alloc_print 的模板 | `` SELECT CONCAT(?,t.\ `` |
| StringFunctionsTest.java#concatORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT ? \|\| t.\ `` |
| StringFunctionsTest.java#lowerUpperMySQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；to_upper_ascii / to_lower_ascii | `` SELECT LOWER(t.`id`) AS `value1`,UPPER(t.`id`) AS `value2` FROM `doc_bank_card` … `` |
| StringFunctionsTest.java#lowerUpperMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT LOWER(t.[id]) AS [value1],UPPER(t.[id]) AS [value2] FROM [doc_bank_card] … `` |
| StringFunctionsTest.java#lowerUpperPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；to_upper_ascii / to_lower_ascii | `` SELECT LOWER(t.\ `` |
| StringFunctionsTest.java#lowerUpperORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT LOWER(t.\ `` |
| StringFunctionsTest.java#subStringMySQL | 可移植 | 已核对 | tests/java_query_test.bsl derived_and_pieces；s[a..b]，长度可以是另一列（PostgreSQL 上转成 INTEGER） | `` SELECT SUBSTR(t.`id`,1,2) AS `value1`,SUBSTR(t.`id`,1,t.`stars`) AS `value2` FRO… `` |
| StringFunctionsTest.java#subStringMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT SUBSTRING(t.[id],1,2) AS [value1],SUBSTRING(t.[id],1,t.[stars]) AS [value… `` |
| StringFunctionsTest.java#subStringPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl derived_and_pieces；s[a..b]，长度可以是另一列（PostgreSQL 上转成 INTEGER） | `` SELECT SUBSTR(t.\ `` |
| StringFunctionsTest.java#subStringORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT SUBSTR(t.\ `` |
| StringFunctionsTest.java#trimMySQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT TRIM(t.`id`) AS `value1` FROM `doc_bank_card` t WHERE TRIM(t.`code`) = ? … `` |
| StringFunctionsTest.java#trimMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT LTRIM(RTRIM(t.[id])) AS [value1] FROM [doc_bank_card] t WHERE LTRIM(RTRIM… `` |
| StringFunctionsTest.java#trimPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT TRIM(t.\ `` |
| StringFunctionsTest.java#trimORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT TRIM(t.\ `` |
| StringFunctionsTest.java#replaceMySQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT REPLACE(t.`id`,?,?) AS `value1` FROM `doc_bank_card` t WHERE REPLACE(t.`c… `` |
| StringFunctionsTest.java#replaceMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT REPLACE(t.[id],?,?) AS [value1] FROM [doc_bank_card] t WHERE REPLACE(t.[c… `` |
| StringFunctionsTest.java#replacePGSQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest | `` SELECT REPLACE(t.\ `` |
| StringFunctionsTest.java#replaceORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT REPLACE(t.\ `` |
| StringFunctionsTest.java#leftRightPadMySQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；pad_start / pad_end：不截断 | `` SELECT `id`,`uid`,`code`,`type`,`bank_id` FROM `doc_bank_card` WHERE LPAD(`code`… `` |
| StringFunctionsTest.java#leftRightPadMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT [id],[uid],[code],[type],[bank_id] FROM [doc_bank_card] WHERE LPAD([code]… `` |
| StringFunctionsTest.java#leftRightPadPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；pad_start / pad_end：不截断 | `` SELECT \ `` |
| StringFunctionsTest.java#leftRightPadORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT \ `` |
| StringFunctionsTest.java#lengthMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；text.char_count（.len 是字节数） | `` SELECT CHAR_LENGTH(t.`code`) FROM `doc_bank_card` t WHERE CHAR_LENGTH(t.`code`) … `` |
| StringFunctionsTest.java#lengthMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT LEN(t.[code]) FROM [doc_bank_card] t WHERE LEN(t.[code]) = ? `` |
| StringFunctionsTest.java#lengthPGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；text.char_count（.len 是字节数） | `` SELECT CHAR_LENGTH(t.\ `` |
| StringFunctionsTest.java#lengthORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT LENGTH(t.\ `` |
| StringFunctionsTest.java#compareToMySQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；compare | `` SELECT STRCMP(t.`code`,t.`type`) FROM `doc_bank_card` t WHERE STRCMP(t.`code`,?)… `` |
| StringFunctionsTest.java#compareToMSSQL | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (CASE WHEN t.[code] = t.[type] THEN 0 WHEN t.[code] > t.[type] THEN 1 ELS… `` |
| StringFunctionsTest.java#compareToPGSQL | 需要转化 | 已核对 | tests/java_query_test.bsl StringFunctionsTest、NumberFunctionsTest；compare | `` SELECT (CASE WHEN t.\ `` |
| StringFunctionsTest.java#compareToORACLE | 需要转化 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (CASE WHEN t.\ `` |
| mysql8/ExampleTest.java#test2 | 可移植 | 已核对 | tests/java_bank_test.bsl；u.cards.order_by(…).select(…).first() == 值、any(…) |  |
| fork/dialect/DialectEntrySqlTest.java#mysqlPredicateInsideImplicitSubquery | 可移植 | 已核对 | tests/java_bank_test.bsl own_functions；@SqlFn 写的函数在条件、排序、或条件、关系的 any 里都能用 | `` SELECT t. `` |
| fork/dialect/DialectEntrySqlTest.java#userDefinedFunctionHasTheSameShape | 可移植 | 已核对 | tests/java_bank_test.bsl own_functions；@SqlFn 写的函数在条件、排序、或条件、关系的 any 里都能用 | `` SELECT t. `` |

### 数学函数（`func.math`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest12.java#testNum6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT ((t.`star` * t.`score`) + ?) FROM `t_blog` t WHERE t.`deleted` = ? AND FL… `` |
| QueryTest23.java#testMath | 可移植 | 已核对 | tests/java_query_test.bsl query_test23；每一行和内存里算的比；.sign() 能用了 | `` SELECT t.`score` AS `value1`,ABS(t.`score`) AS `value2`,SIGN(t.`score`) AS `valu… `` |
| QueryTest4.java#testSQLFunc8 | 不合适 | 不移植 | 对日期取绝对值、文字和日期比：类型不对，编译就报 | `` SELECT ABS(t.`create_time`) AS `title` FROM `t_topic` t WHERE t.`id` = ? ORDER B… `` |
| QueryTest4.java#testSQLFunc9 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT ROUND(t.`stars`,1) AS `title` FROM `t_topic` t WHERE t.`id` = ? ORDER BY … `` |

### JSON 函数（`func.json`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| mysql8/JsonTest.java#testJsonField | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| mysql8/JsonTest.java#testJsonField2 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name | `` SELECT `id`,`name`,`extra_json`,`extra_json_array` FROM `t_test_json` WHERE JSON… `` |
| mysql8/JsonTest.java#testJsonField4 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| mysql8/JsonTest.java#testJsonField5 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| mysql8/JsonTest.java#testJsonField6 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| pgsql/Json2Test.java#testJsonField4 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| pgsql/Json2Test.java#testJsonField5 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| pgsql/Json2Test.java#testJsonField6 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| pgsql/Json2Test.java#testJsonField7 | 需要转化 | 已核对 | tests/java_json_test.bsl shapes；选成别的形状，JSON 列照样是结构体 |  |
| pgsql/JsonTest.java#testJsonField4 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| pgsql/JsonTest.java#testJsonField5 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| pgsql/JsonTest.java#testJsonField6 | 需要转化 | 已核对 | tests/java_json_test.bsl paths；列有类型：t.extra.code、t.people[0].name |  |
| fork/functions/SmallFixesSqlTest.java#jsonArraySize | 需要转化 | 已核对 | tests/exec_test.bsl case_22；o.body.items.count() | `` SELECT `id`,`name`,`age`,`company_id`,`attrs`,`created_at` FROM `t_fork_user` WH… `` |
| fork/json/JsonValueConverterTest.java#decodesWithTheDeclaredGenericType | 需要转化 | 已核对 | tests/java_json_test.bsl shapes |  |
| fork/json/JsonValueConverterTest.java#nullAndBlankStayNull | 需要转化 | 已核对 | tests/java_json_test.bsl shapes |  |
| fork/json/JsonValueConverterTest.java#columnIsBoundToTheConverter | 不合适 | 不移植 | 转换跟着列的类型走，没有单独的转换器对象 |  |
| fork/live/JsonValueConverterLiveTest.java#mysql8018JsonColumn | 需要转化 | 已核对 | tests/java_json_test.bsl shapes | `` CREATE TABLE t_fork_profile (id VARCHAR(32) PRIMARY KEY, addresses JSON, extra J… `` |
| fork/live/JsonValueConverterLiveTest.java#hanaNclobColumn | 不合适 | 不移植 | 不支持 HANA | `` CREATE COLUMN TABLE \ `` |

### 通用函数（nullOrDefault、maxColumns …）（`func.general`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| GeneralFunctionsTest.java#nullOrDefaultMySQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest | `` SELECT `id`,`uid`,`code`,`type`,`bank_id` FROM `doc_bank_card` WHERE IFNULL(`cod… `` |
| GeneralFunctionsTest.java#nullOrDefaultMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT [id],[uid],[code],[type],[bank_id] FROM [doc_bank_card] WHERE ISNULL([cod… `` |
| GeneralFunctionsTest.java#nullOrDefaultPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest | `` SELECT \ `` |
| GeneralFunctionsTest.java#nullOrDefaultORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT \ `` |
| GeneralFunctionsTest.java#equalsWithMySQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest；== 当一个值选出来 | `` SELECT (CASE t.`id` WHEN ? THEN 1 ELSE 0 END) AS `value1` FROM `doc_bank_card` t… `` |
| GeneralFunctionsTest.java#equalsWithMSSQL | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (CASE t.[id] WHEN ? THEN 1 ELSE 0 END) AS [value1] FROM [doc_bank_card] t… `` |
| GeneralFunctionsTest.java#equalsWithPGSQL | 可移植 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest；== 当一个值选出来 | `` SELECT (CASE t.\ `` |
| GeneralFunctionsTest.java#equalsWithORACLE | 可移植 | 暂缓 | 这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对） | `` SELECT (CASE t.\ `` |
| QueryTest.java#query16_1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT COUNT(1) FROM (SELECT IFNULL(t1.`id`,?) AS `id`,SUM(t1.`score`) AS `score… `` |
| QueryTest.java#query16_1_3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT COUNT(1) FROM (SELECT IFNULL(t1.`id`,?) AS `id`,SUM(t1.`score`) AS `score… `` |
| QueryTest10.java#testDraft9 | 可移植 | 已核对 | tests/java_query_test.bsl query_test10；文字的函数一个套一个，按字符切 | `` SELECT IFNULL(t.`title`,?) AS `title`,t.`id` AS `id`,t.`stars` AS `stars` FROM `… `` |
| QueryTest11.java#testx27 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；枚举当整数、带默认值（按库里存的数送） | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest11.java#testx28 | 可移植 | 已核对 | tests/java_query_test.bsl query_test11；枚举当整数、带默认值（按库里存的数送） | `` SELECT `id`,`stars`,`title`,`topic_type`,`create_time` FROM `t_topic_type` WHERE… `` |
| QueryTest17.java#testOptional1 | 需要转化 | 已核对 | tests/java_query_test.bsl basic；first() |  |
| QueryTest18.java#test1_0 | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT IFNULL(t.`id`,?) AS `id` FROM `t_topic` t WHERE t.`id` IS NULL `` |
| QueryTest18.java#test15 | 不合适 | 不移植 | 按字符串写列名、表名的客户端：我们的查询都有类型，要自由写用原生 SQL |  |
| QueryTest18.java#test1xa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest18.java#rangeTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest18.java#rangeTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；范围写成 lo == null or x >= lo，哪一头是 null 哪一截折掉 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest2.java#groupTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 | `` SELECT t.`id` AS `id`,IFNULL(SUM(DISTINCT t.`score`),?) AS `score`,IFNULL(COUNT(… `` |
| QueryTest2.java#groupTest5_1 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：分组的聚合 |  |
| QueryTest20.java#testFullSingleColumns3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；默认值写 ?? | `` SELECT IFNULL(t.`id`,?) FROM `t_blog` t WHERE t.`deleted` = ? AND t.`content` LI… `` |
| QueryTest20.java#testFullSingleColumns4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；默认值写 ?? | `` SELECT IFNULL(t.`id`,?) FROM `t_blog` t WHERE t.`deleted` = ? AND t.`content` LI… `` |
| QueryTest20.java#testMap1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体，不用 Map | `` SELECT t.`id` AS `v1`,(t1.`star` + ?) AS `v2`,IFNULL(t.`create_time`,?) AS `v3` … `` |
| QueryTest20.java#testMap2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体，不用 Map | `` SELECT t.`id` AS `str`,(t1.`star` + ?) AS `integer`,IFNULL(t.`create_time`,?) AS… `` |
| QueryTest21.java#typeTest | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；?? 和算式当条件 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest21.java#joinOrderTest2 | 可移植 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest21.java#joinOrderTest3 | 可移植 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest21.java#anyColumnTest1 | 需要转化 | 已核对 | tests/java_bank_test.bsl by_owner；列是写死的名字，运行时的列名走 table() 的白名单 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest21.java#anyColumnTest2 | 需要转化 | 已核对 | tests/java_bank_test.bsl by_owner；列是写死的名字，运行时的列名走 table() 的白名单 | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest21.java#anyColumnOrderByTest1 | 需要转化 | 已核对 | tests/java_bank_test.bsl by_owner；按关系上的列排；空的放最后写 order_by( | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id` FROM `doc_bank_card` t LEFT … `` |
| QueryTest23.java#testAdd | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23 | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest24.java#testContains4 | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；数字转成文字再找；空的参数用 x.len == 0 or … 去掉 | `` SELECT t.`title` AS `title`,IFNULL(t.`content`,?) AS `content` FROM `t_blog` t W… `` |
| QueryTest24.java#test13 | 可移植 | 已核对 | tests/java_query_test.bsl query_test24；开区间、闭区间，一头或者两头没给 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest27.java#testMap | 可移植 | 已核对 | tests/java_query_test.bsl date_parts；选成匿名结构体 | `` SELECT t.`create_time` AS `a1`,IFNULL(t.`create_time`,?) AS `a2` FROM `t_topic` … `` |
| QueryTest28.java#testQueryNullOrDefault | 可移植 | 已核对 | tests/java_query_test.bsl query_test9；?? | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE IFNULL(`stars`,0)… `` |
| QueryTest28.java#testQueryNullOrDefault2 | 可移植 | 已核对 | tests/java_query_test.bsl query_test9；?? | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE IFNULL(`stars`,1)… `` |
| QueryTest3.java#testProperty3_1 | 可移植 | 已核对 | tests/java_query_test.bsl query_test3 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE (IFNULL(`id`,?) =… `` |
| QueryTest4.java#testSQLFunc1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；IFNULL / COALESCE 写成 ??，可以连着写 | `` SELECT IFNULL(t.`id`,?) FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest4.java#testSQLFunc2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；IFNULL / COALESCE 写成 ??，可以连着写 | `` SELECT IFNULL(t.`id`,?) FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest4.java#testSQLFuncExtension1 | 需要转化 | 已核对 | tests/exec_test.bsl @SqlFn；库里的函数用 @SqlFn 声明一次 | `` SELECT IFNULL(t.`id`,?) FROM `t_topic` t WHERE t.`id` = ? AND FIND_IN_SET(?,t.`i… `` |
| QueryTest4.java#testSQLFunc2_2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；IFNULL / COALESCE 写成 ??，可以连着写 | `` SELECT IFNULL(t.`id`,?) FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest4.java#testSQLFunc2_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；IFNULL / COALESCE 写成 ??，可以连着写 | `` SELECT IFNULL(t.`id`,t.`title`,?) FROM `t_topic` t WHERE t.`id` = ? `` |
| QueryTest4.java#testSQLFunc12 | 不合适 | 不移植 | 对日期取绝对值、文字和日期比：类型不对，编译就报 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE IFNULL(`id`,?) = … `` |
| QueryTest5.java#groupTest5_2 | 需要转化 | 已核对 | tests/java_query_test.bsl derived_and_pieces；single() 多于一行是 error.many_rows |  |
| QueryTest5.java#joinTestx | 需要转化 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接 | `` SELECT COUNT(t2.`id`) FROM (SELECT DISTINCT IFNULL(t1.`id`,?) AS `id`,SUM(t1.`sc… `` |
| QueryTest9.java#testQuery6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test9、query_test7 | `` SELECT t.`id`,COUNT(t.`id`) AS `star`,MAX(t.`id`) AS `title` FROM `t_blog` t WHE… `` |
| mysql8/ManyJoinTest.java#testElement5 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined；element(i) 写 select(…).at(i)，没有给 null | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| mysql8/ManyJoinTest.java#testElement6 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined；element(i) 写 select(…).at(i)，没有给 null | `` SELECT t.`id`,t.`name`,t.`phone`,t.`age` FROM `doc_user` t LEFT JOIN (SELECT t1.… `` |
| mysql8/ManyJoinTest.java#testElement7 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined；element(i) 写 select(…).at(i)，没有给 null | `` SELECT t3.`type` AS `value1`,t3.`code` AS `value2` FROM `doc_user` t LEFT JOIN (… `` |
| pgsql/QueryTest.java#query10 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、functions；同一份用例在三个库上各跑一遍 | `` SELECT COALESCE(t.\ `` |
| pgsql/QueryTest.java#testNullDefault | 可移植 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT \ `` |
| fork/functions/NullSafeSqlTest.java#nullSafeEqualsPerDialect | 可移植 | 已核对 | tests/exec_test.bsl；nulls.same | `` SELECT t.`id` FROM `t_fork_user` t WHERE (t.`name` <=> ?) `` |
| fork/functions/NullSafeSqlTest.java#nullSafeEqualsBetweenColumns | 可移植 | 已核对 | tests/exec_test.bsl；nulls.same | `` SELECT t.`id` FROM `t_fork_post` t INNER JOIN `t_fork_user` t1 ON (t1.`id` <=> t… `` |
| fork/functions/NullSafeSqlTest.java#nullIf | 可移植 | 已核对 | tests/exec_test.bsl；写 if (x == v) null else x | `` SELECT NULLIF(t.`name`, ?) AS `value1` FROM `t_fork_user` t `` |
| fork/live/NullSafeLiveTest.java#nullMatchesNullAndEmptyBecomesNull | 需要转化 | 已核对 | tests/java_fork_test.bsl null_safe；nullIf 写成 (x ?? "") == "" | `` CREATE COLUMN TABLE  `` |

### 窗口函数与分区（`window`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest18.java#testPartitionBy1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT t1.`id`,t1.`stars`,t1.`title`,t1.`create_time`,t1.`__part__column1` AS `_… `` |
| QueryTest18.java#testPartitionBy1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` SELECT t1.`id`,t1.`stars`,t1.`title`,t1.`create_time`,t1.`__part__column1` AS `_… `` |
| QueryTest26.java#testChunk3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；一行行读用 stream()，不攒在内存里 |  |
| QueryTest26.java#testChunk4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；一行行读用 stream()，不攒在内存里 |  |
| QueryTest26.java#testChunk5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；一行行读用 stream()，不攒在内存里 |  |
| QueryTest26.java#testChunk6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；一行行读用 stream()，不攒在内存里 |  |
| QueryTest26.java#testChunk7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；一行行读用 stream()，不攒在内存里 |  |
| doc/DocTest1.java#testBlog1 | 需要转化 | 已核对 | tests/java_bank_test.bsl ranked_rows | `` SELECT t.`id`,t.`title`,t.`topic`,t.`url`,t.`star`,t.`publish_time`,t.`score`,t.… `` |
| doc/DocTest1.java#testBlog2 | 需要转化 | 已核对 | tests/java_bank_test.bsl ranked_rows | `` SELECT t1.`id`,t1.`title`,t1.`topic`,t1.`url`,t1.`star`,t1.`publish_time`,t1.`sc… `` |
| doc/DocTest1.java#testBlog3 | 需要转化 | 已核对 | tests/java_bank_test.bsl ranked_rows | `` SELECT t1.`id`,t1.`title`,t1.`topic`,t1.`url`,t1.`star`,t1.`publish_time`,t1.`sc… `` |
| mysql8/ManyJoinTest.java#test111 | 需要转化 | 已核对 | tests/java_bank_test.bsl combined |  |
| mysql8/MySQL8Test3.java#nextTest | 需要转化 | 已核对 | tests/exec_test.bsl win；没有前后行时的默认值写 ?? | `` SELECT t.`type` AS `value1`,LAG(t.`type`, 1) OVER (ORDER BY t.`type` ASC,t.`code… `` |
| mysql8/MySQL8Test3.java#nextTest1 | 需要转化 | 已核对 | tests/exec_test.bsl win；没有前后行时的默认值写 ?? | `` SELECT t.`type` AS `value1`,LAG(t.`type`, 1) OVER (ORDER BY t.`type` ASC,t.`code… `` |
| mysql8/MySQL8Test3.java#nextTest2 | 可移植 | 已核对 | tests/exec_test.bsl win；窗口里不排序也允许：次序由库定 |  |
| mysql8/MySQL8Test3.java#nextTest3 | 可移植 | 已核对 | tests/exec_test.bsl win；窗口里不排序也允许：次序由库定 | `` SELECT t.`type` AS `value1`,LAG(t.`type`, 1) OVER (ORDER BY t.`open_time` ASC) A… `` |
| mysql8/MySQL8Test5.java#testOffsetChunk | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18；stream() 一行行读、自己攒批 |  |
| pgsql/PartitionByTest.java#testPartitionBy16_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl ranked_rows；先排名、再按名次筛 | `` SELECT t1.\ `` |
| pgsql/PartitionByTest.java#testPartitionBy16_2 | 需要转化 | 已核对 | tests/java_bank_test.bsl ranked_rows；先排名、再按名次筛 | `` SELECT t1.\ `` |
| pgsql/PartitionByTest.java#testPartitionBy16_3 | 需要转化 | 已核对 | tests/java_bank_test.bsl ranked_rows；先排名、再按名次筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy1 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy2 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy3 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy3_1 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy3_2 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy4 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy5 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy6 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy7 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy8 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy9 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy10 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy11 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy12 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy13 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy14 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy15 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy16 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| pgsql/QueryTest.java#testPartitionBy16_1 | 需要转化 | 已核对 | tests/java_query_test.bsl windows；整行和窗口函数的值一起选出来，再按两边一起筛 | `` SELECT t1.\ `` |
| fork/functions/SmallFixesSqlTest.java#offsetWindowHasSpaceBeforeOrderBy | 可移植 | 已核对 | tests/exec_test.bsl；lag / lead |  |
| fork/functions/WindowSqlTest.java#partitionedWindowIsUnchanged | 需要转化 | 已核对 | tests/exec_test.bsl；query.win：分区、排序、rows / range、ntile / percent_rank / cume_dist | `` SELECT t.`id` AS `value1`, `` |
| fork/functions/WindowSqlTest.java#globalWindowWithoutPartition | 需要转化 | 已核对 | tests/exec_test.bsl；query.win：分区、排序、rows / range、ntile / percent_rank / cume_dist | `` SELECT t.`id` AS `value1`, `` |
| fork/functions/WindowSqlTest.java#framesFollowOrderBy | 需要转化 | 已核对 | tests/exec_test.bsl；query.win：分区、排序、rows / range、ntile / percent_rank / cume_dist | `` SELECT t.`id` AS `value1`, `` |
| fork/functions/WindowSqlTest.java#distributionFunctions | 需要转化 | 已核对 | tests/exec_test.bsl；query.win：分区、排序、rows / range、ntile / percent_rank / cume_dist | `` SELECT t.`id` AS `value1`, `` |
| fork/functions/WindowSqlTest.java#invalidArgumentsAreRejected | 不合适 | 不移植 | 参数是有类型的（框的界是枚举、分区的列是表达式），写不出这些不合法的 | `` SELECT t.`id` AS `value1`, `` |
| fork/live/WindowLiveTest.java#runningTotalRowNumberAndNtile | 需要转化 | 已核对 | tests/java_fork_test.bsl windows | `` CREATE COLUMN TABLE  `` |

### CASE WHEN（`expr.case`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| QueryTest12.java#testSelectPropTypeColumn3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn8 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn9 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT (CASE WHEN t.`id` = ? THEN ? ELSE ? END) AS `score` FROM `t_blog` t WHERE… `` |
| QueryTest12.java#testSelectPropTypeColumn10 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT SUM((CASE WHEN t.`id` = ? THEN ? ELSE ? END)) AS `star`,MIN(case t.`score… `` |
| QueryTest12.java#testSelectPropTypeColumn11 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT SUM((CASE WHEN t.`id` = ? THEN t.`score` ELSE ? END)) AS `star` FROM `t_b… `` |
| QueryTest12.java#testSelectPropTypeColumn12 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT SUM((CASE WHEN t.`id` = ? THEN t.`score` ELSE (t.`status` * ?) END)) AS `… `` |
| QueryTest15.java#testCaseWhenLazy | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT (CASE WHEN t.`title` = ? THEN ? ELSE ? END) AS `value1` FROM `t_topic` t `` |
| QueryTest15.java#testCaseWhenLazy2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT (CASE WHEN t.`title` = ? THEN ? ELSE ? END) AS `title` FROM `t_topic` t `` |
| QueryTest15.java#testOrderCase | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` = ? ORDER BY… `` |
| QueryTest18.java#testUpdate | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 | `` UPDATE `t_topic` SET `stars` = (CASE WHEN (`stars` - ?) < ? THEN ? ELSE (`stars`… `` |
| QueryTest21.java#caseWhenTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；if / else if 当条件、当一列 | `` SELECT (CASE WHEN t.`title` = ? THEN ? ELSE ? END) AS `title`,t.`id` AS `id` FRO… `` |
| QueryTest21.java#caseWhenTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；if / else if 当条件、当一列 | `` SELECT (CASE WHEN t.`title` = ? THEN ? ELSE ? END) AS `title`,t.`id` AS `id` FRO… `` |
| QueryTest22.java#testaa | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12、by_sort |  |
| QueryTest23.java#fetcherOrder | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23；(a + b) / c 的括号，和内存里算的比 |  |
| QueryTest23.java#testOrderSQL1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test23 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest25.java#testOrderCaseWhen | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；order_by( |  |
| QueryTest3.java#testCaseWhen | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT (CASE WHEN t.`title` = ? AND t.`stars` >= ? THEN ? WHEN t.`title` = ? THE… `` |
| QueryTest3.java#propertyCaseWhen | 需要转化 | 已核对 | tests/java_query_test.bsl query_test3；select 里的 if … else … | `` SELECT (CASE WHEN t.`title` = ? THEN ? WHEN t.`title` = ? THEN ? ELSE ? END) AS … `` |
| SubJoinTest.java#testSubJoinCaseWhen1_1 | 需要转化 | 已核对 | tests/java_bank_test.bsl through | `` SELECT IFNULL((SELECT SUM(t3.`age`) FROM `sub_join_book` t2 LEFT JOIN `sub_join_… `` |
| SubJoinTest.java#testSubJoinCaseWhen2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through | `` SELECT IFNULL((SELECT SUM(t3.`age`) FROM `sub_join_book` t2 LEFT JOIN `sub_join_… `` |
| mysql8/MySQL8Test2.java#abc | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、wide |  |
| pgsql/MathQueryTest.java#testPropertyMath | 需要转化 | 已核对 | tests/exec_test.bsl 数学函数；#sqrt / #floor / #round 这些内建；负数的开方、对数写 if (x > 0) … else null | `` SELECT t.\ `` |
| pgsql/QueryTest19.java#testItem | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；聚合之间的算式，和逐行加起来的比；没有行时写明 ?? 0 |  |

### 原生 SQL（`sql.native`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| MyTest1.java#testGroup20 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT SUBSTR(t.`title`,2,2),IFNULL(t1.`score`,?) FROM `t_topic` t LEFT JOIN `t_… `` |
| MyTest1.java#testGroup21 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT SUBSTR(t.`title`,2,2) AS `value1`,COUNT(t.`title`) AS `value2` FROM `t_to… `` |
| MyTest1.java#testGroup22 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT IFNULL(t.`create_time`,?) AS `value1`,COUNT(t.`title`) AS `value2` FROM `… `` |
| MyTest2.java#testGroup20 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT SUBSTR(t.`title`,2,2),IFNULL(t1.`score`,?) FROM `t_topic` t LEFT JOIN `t_… `` |
| MyTest2.java#testGroup21 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT SUBSTR(t.`title`,2,2) AS `value1`,COUNT(t.`title`) AS `value2` FROM `t_to… `` |
| MyTest2.java#testGroup22 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；连接以后按两个键分组，键是算出来的 | `` SELECT IFNULL(t.`create_time`,?) AS `value1`,COUNT(t.`title`) AS `value2` FROM `… `` |
| QueryNativeSQLTest.java#testNativeSQL1 | 需要转化 | 已核对 | tests/java_tail_test.bsl segments；sqlSegment 写成挂 @query.SqlFn 的函数 |  |
| QueryTest.java#query7_1 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围；原生 SQL 解码成要的几列 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query7_2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT `id`,`create_time` AS createTime,`update_time` AS updateTime,`create_by` … `` |
| QueryTest.java#query11_2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`id`,rank() over(order by t2.`stars` desc) as rank1 FROM `t_blog` t LEF… `` |
| QueryTest.java#query11_3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT t.`id`,rank() over(order by t2.`stars` desc) as rank1 FROM `t_blog` t LEF… `` |
| QueryTest.java#query32 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT * FROM `t_blog` t where t.id=? `` |
| QueryTest.java#query33 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT * FROM `t_blog` t `` |
| QueryTest.java#query34 | 需要转化 | 已核对 | tests/java_query_test.bsl 按主键和范围 | `` SELECT * FROM `t_blog` t where t.id=? `` |
| QueryTest.java#query35 | 不合适 | 不移植 | 列名和类型都不知道的 Map：查询的结果是编译期定的结构体；真要动态的写原生 SQL | `` SELECT * FROM `t_blog` t `` |
| QueryTest.java#query36 | 不合适 | 不移植 | 列名和类型都不知道的 Map：查询的结果是编译期定的结构体；真要动态的写原生 SQL | `` SELECT * FROM `t_blog` t where t.id=? `` |
| QueryTest10.java#test6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；分组选几列再筛 | `` SELECT t.`id` AS `value1` FROM `t_topic` t GROUP BY t.`id` `` |
| QueryTest11.java#testx1 | 需要转化 | 已核对 | tests/java_query_test.bsl basic、query_test24 | `` SELECT 1 AS `score` FROM `t_blog` t WHERE t.`deleted` = ? AND DATE_FORMAT(t.`cre… `` |
| QueryTest12.java#testNum1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12 | `` SELECT SUM(t.`score`)-SUM(t.`score`) AS `score` FROM `t_blog` t WHERE t.`deleted… `` |
| QueryTest12.java#testNum7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；FIND_IN_SET 写 text.csv_has(子查询拼出来的, 值) | `` SELECT t.`id`,t.`create_time`,t.`update_time`,t.`create_by`,t.`update_by`,t.`del… `` |
| QueryTest12.java#testSelectPropTypeColumn1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT SUM(case t.`score` when ? then 1 else 0 end) AS `star` FROM `t_blog` t WH… `` |
| QueryTest12.java#testSelectPropTypeColumn2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12；CASE 是 if 表达式；两支的类型要一样（Java 版数和文字混着写） | `` SELECT MIN(case t.`score` when ? then 1 else 0 end) AS `score` FROM `t_blog` t W… `` |
| QueryTest14.java#test1119 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test14；空的顶上另一列；原生片段直接写表达式 |  |
| QueryTest15.java#testxxx1 | 需要转化 | 已核对 | tests/java_query_test.bsl functions、query_test24；选哪几列写在 select 里 |  |
| QueryTest16.java#testxxc | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；nums.random() |  |
| QueryTest17.java#aaaa | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts；add_days |  |
| QueryTest17.java#testNativeSQL | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；原生片段直接写表达式：nums.random()、??、!= | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` = ? ORDER BY… `` |
| QueryTest17.java#testNativeSQL1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；原生片段直接写表达式：nums.random()、??、!= | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` = ? ORDER BY… `` |
| QueryTest17.java#testNativeSQL2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；原生片段直接写表达式：nums.random()、??、!= | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` = ? AND `sta… `` |
| QueryTest17.java#testNativeSQL3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test17；原生片段直接写表达式：nums.random()、??、!= | `` SELECT RAND() AS `value1`,IFNULL(t.`stars`,?) AS `value2` FROM `t_topic` t WHERE… `` |
| QueryTest18.java#test9 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test18 |  |
| QueryTest18.java#testClient | 不合适 | 不移植 | 按字符串写列名、表名的客户端：我们的查询都有类型，要自由写用原生 SQL |  |
| QueryTest2.java#query1231 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`crea… `` |
| QueryTest2.java#query1231_1 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest2：条件的各种写法 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`crea… `` |
| QueryTest2.java#query24 | 需要转化 | 已核对 | tests/java_query_test.bsl derived_and_pieces；按 nums.random() 分组、排序 | `` SELECT RAND() AS `id`,COUNT(t.`id`) AS `id_count` FROM `t_blog` t WHERE t.`delet… `` |
| QueryTest21.java#test | 不合适 | 不移植 | 翻内部的表达式对象加条件；我们在 select 之后直接 where 结果的列 |  |
| QueryTest22.java#testAggregateFx | 需要转化 | 已核对 | tests/java_query_test.bsl query_test12、date_parts | `` SELECT sum(if(timestampdiff(DAY, t.`create_time`, ?) < ?, 1, 0)) AS `count` FROM… `` |
| QueryTest25.java#tupleTest8 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1`,t.`create_time` AS `value2`,1 AS `value3` FROM `t_blog… `` |
| QueryTest25.java#tupleTest9 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test20；结果是匿名结构体；原生片段直接写表达式 | `` SELECT t.`id` AS `value1`,t.`create_time` AS `value2`,IFNULL(t.`title`,'1') AS `… `` |
| QueryTest27.java#staticTestCustomFunction | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11、query_test27；自己的函数：带 @SqlFn 的模板，或者一句 return 的 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest27.java#staticTestCustomFunction2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11、query_test27；自己的函数：带 @SqlFn 的模板，或者一句 return 的 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest27.java#staticTestCustomFunction3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11、query_test27；自己的函数：带 @SqlFn 的模板，或者一句 return 的 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest27.java#staticTestCustomFunction4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11、query_test27；自己的函数：带 @SqlFn 的模板，或者一句 return 的 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest27.java#updateTable | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；nums.random() |  |
| QueryTest3.java#testSelectAs1 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 | `` SELECT 100 - t.`id` AS `stars` FROM `t_blog` t WHERE t.`deleted` = ? AND t.`id` … `` |
| QueryTest3.java#nativePage5 | 需要转化 | 已核对 | tests/java_query_test.bsl QueryTest3：条件的各种写法 |  |
| QueryTest3.java#nativePage6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；of_sql：原生 SQL 当表，再筛、选、分页、数 |  |
| QueryTest4.java#testSQLFuncExtension2 | 需要转化 | 已核对 | tests/exec_test.bsl @SqlFn；库里的函数用 @SqlFn 声明一次 | `` SELECT t.`id` FROM `t_topic` t WHERE t.`id` = ? AND FIND_IN_SET(?,t.`id`) `` |
| QueryTest5.java#test2 | 需要转化 | 已核对 | tests/java_query_test.bsl basic；要哪几列写明，没有“除这几列”的写法 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t `` |
| QueryTest8.java#test4x | 不合适 | 不移植 | SHOW TABLES 是 MySQL 自己的语句：sql_query 照原样发 |  |
| QueryTestRelationTest.java#relation10 | 需要转化 | 已核对 | tests/java_relation_test.bsl school；计算属性：student_count(c) 是普通函数 | `` SELECT (SELECT COUNT(t1.`id`) AS `id` FROM `school_student` t1 WHERE t1.`class_i… `` |
| mysql8/MySQL8Test2.java#testGroupConcat2 | 需要转化 | 已核对 | tests/java_bank_test.bsl wide；join_text_distinct；SQLite 只能用逗号分 | `` SELECT t.`id` AS `value1`,GROUP_CONCAT(DISTINCT t.`content` SEPARATOR ?) AS `val… `` |
| mysql8/MySQL8Test4.java#testToResultSet | 不合适 | 不移植 | 直接拿 JDBC 的结果集；要逐行读用 stream()，原生 SQL 用 sql_query |  |
| mysql8/MySQL8Test5.java#testLikeStartsWith | 需要转化 | 已核对 | tests/java_bank_test.bsl odd_text；要找的文字里的 _ 和 % 自动转义 | `` SELECT `column1`,`column2`,`column3` FROM `no_key_table` WHERE `column2` LIKE CO… `` |
| pgsql/QueryTest18.java#testLikeStartsWith | 需要转化 | 已核对 | tests/java_bank_test.bsl；模式里的 % 和 _ 都当普通字 | `` SELECT \ `` |
| pgsql/QueryTest19.java#concat1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；原生 SQL |  |

### 行锁（`lock`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| ForUpdateDialectToSQLSmokeTest.java#mysqlForUpdateToSQLSmoke | 需要转化 | 已核对 | tests/exec_test.bsl case_16；to_sql 末尾一个 FOR UPDATE；真库上锁住、跳过、立即报错都试 |  |
| ForUpdateDialectToSQLSmokeTest.java#pgsqlForUpdateToSQLSmoke | 需要转化 | 已核对 | tests/exec_test.bsl case_16；to_sql 末尾一个 FOR UPDATE；真库上锁住、跳过、立即报错都试 |  |
| ForUpdateDialectToSQLSmokeTest.java#h2ForUpdateToSQLSmoke | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#sqliteForUpdateToSQLSmoke | 需要转化 | 已核对 | tests/exec_test.bsl case_16；SQLite 没有行锁：报 unsupported，不拼一条跑不了的 SQL |  |
| ForUpdateDialectToSQLSmokeTest.java#kingbaseESForUpdateToSQLSmoke | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#gaussDBForUpdateToSQLSmoke | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#damengForUpdateToSQLSmoke | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#oracleForUpdateToSQLSmoke | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#db2ForUpdateToSQLSmoke | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#msSQLForUpdateThrowsUnsupported | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#msSQLRowNumberForUpdateThrowsUnsupported | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#clickHouseForUpdateThrowsUnsupported | 不合适 | 不移植 | 没有这种库的驱动 |  |
| ForUpdateDialectToSQLSmokeTest.java#duckDBForUpdateThrowsUnsupported | 不合适 | 不移植 | 没有这种库的驱动 |  |
| mysql8/ForUpdateTest.java#testForUpdateSqlAppendInTransaction | 需要转化 | 已核对 | tests/exec_test.bsl case_16；另一个连接 SKIP LOCKED 跳过、NOWAIT 立即报错，说明锁住了 |  |
| mysql8/ForUpdateTest.java#testForUpdateWithoutTransactionThrows | 可移植 | 已核对 | tests/exec_test.bsl case_16；报 lock_needs_transaction |  |
| mysql8/ForUpdateTest.java#testForUpdateJoinNotSupported | 不合适 | 不移植 | 连了表的也能锁：锁读到的每张表的行，PostgreSQL、MySQL 都支持 |  |
| mysql8/ForUpdateTest.java#testForUpdateDuplicateCallThrows | 不合适 | 不移植 | 查询是值，再写一次就是换成后写的那种锁 |  |
| mysql8/ForUpdateTest.java#testForUpdateBlocksConcurrentTransaction | 需要转化 | 已核对 | tests/exec_test.bsl case_16；另一个连接 SKIP LOCKED 跳过、NOWAIT 立即报错，说明锁住了 |  |
| mysql8/ForUpdateTest.java#testForUpdateAppliesOnlyOnOuterQueryForExistsAndInSubQuery | 需要转化 | 已核对 | tests/exec_test.bsl case_16 |  |
| mysql8/ForUpdateTest.java#testForUpdateDerivedCountAndExistsSqlBehaviorConsistent | 需要转化 | 已核对 | tests/exec_test.bsl case_16；count、any 不带锁（PostgreSQL 不许聚合时锁行），照常给结果 |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateSqlAppendInTransaction | 需要转化 | 已核对 | tests/exec_test.bsl case_16；另一个连接 SKIP LOCKED 跳过、NOWAIT 立即报错，说明锁住了 |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateWithoutTransactionThrows | 可移植 | 已核对 | tests/exec_test.bsl case_16；报 lock_needs_transaction |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateJoinNotSupported | 不合适 | 不移植 | 连了表的也能锁：锁读到的每张表的行，PostgreSQL、MySQL 都支持 |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateDuplicateCallThrows | 不合适 | 不移植 | 查询是值，再写一次就是换成后写的那种锁 |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateBlocksConcurrentTransaction | 需要转化 | 已核对 | tests/exec_test.bsl case_16；另一个连接 SKIP LOCKED 跳过、NOWAIT 立即报错，说明锁住了 |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateAppliesOnlyOnOuterQueryForExistsAndInSubQuery | 需要转化 | 已核对 | tests/exec_test.bsl case_16 |  |
| pgsql/PgSQLForUpdateTest.java#testForUpdateDerivedCountAndExistsSqlBehaviorConsistent | 需要转化 | 已核对 | tests/exec_test.bsl case_16；count、any 不带锁（PostgreSQL 不许聚合时锁行），照常给结果 |  |
| fork/live/LockWaitLiveTest.java#noWaitFailsAndSkipLockedSkips | 需要转化 | 已核对 | tests/exec_test.bsl case_16 | `` CREATE COLUMN TABLE  `` |

### 插入（`write.insert`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DeleteTest.java#deleteTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` DELETE FROM `t_topic` WHERE `id` = ? `` |
| DeleteTest.java#deleteTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` DELETE FROM `t_topic` WHERE `title` = ? `` |
| DeleteTest.java#deleteTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` DELETE FROM `t_topic` WHERE `id` = ? `` |
| DeleteTest.java#deleteTest3_1 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` DELETE FROM `t_topic` WHERE `id` = ? `` |
| DeleteTest.java#deleteTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` DELETE FROM `t_topic` WHERE `id` = ? `` |
| DeleteTest.java#deleteTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；防误删的是没写条件：报 no_where_condition，全删要写 all()；按条件真删写 hard_delete() |  |
| GeneralFunctionsTest.java#MySQLInsertIgnore2UpdateKey3 | 需要转化 | 已核对 | tests/java_query_test.bsl inserts；自增主键插一行 | `` INSERT INTO `t_topic_auto` (`stars`,`title`) VALUES (?,?) `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 |  |
| GenericWithDatabaseTest.java#queryLargeColumnTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` INSERT INTO `query_large_column_test` (`id`) VALUES (?) `` |
| InsertTest.java#insertTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl inserts |  |
| InsertTest.java#insertCustom | 需要转化 | 已核对 | tests/columns_test.bsl insert_sql_case；插入时某列写一段 SQL：列上的 .insert_sql(…)（写在实体上，不是每次插入时配）；没给值也写那段、不用给 | `` INSERT INTO `xxxxx` (`stars`) VALUES (?) `` |
| InsertTest.java#insertCustom1 | 需要转化 | 已核对 | tests/columns_test.bsl insert_sql_case；插入时某列写一段 SQL：列上的 .insert_sql(…)（写在实体上，不是每次插入时配）；没给值也写那段、不用给 | `` INSERT INTO `xxxxx` (`id`,`stars`) VALUES (sde.next_rowid('sde',?),?) `` |
| InsertTest.java#insertSQLConvert1 | 不合适 | 不移植 | 加密放在程序里做（column.encryption），不拼库里的 AES 函数 | `` INSERT INTO `xxxxx` (`id`,`username`,`phone`,`id_card`,`address`,`create_time`) … `` |
| InsertTest.java#insertSQLConvert2 | 不合适 | 不移植 | 加密放在程序里做（column.encryption），不拼库里的 AES 函数 |  |
| InsertTest.java#insertSQLConvert3 | 不合适 | 不移植 | 加密放在程序里做（column.encryption），不拼库里的 AES 函数 |  |
| InsertTest.java#incrementTest1 | 需要转化 | 已核对 | tests/columns_test.bsl insert_sql_case；插入时某列写一段 SQL：列上的 .insert_sql(…)（写在实体上，不是每次插入时配）；没给值也写那段、不用给 | `` INSERT INTO `custom_increment` (`id`,`name`,`address`) VALUES (mysqlNextId(),?,?… `` |
| InsertTest.java#incrementTest2 | 需要转化 | 已核对 | tests/columns_test.bsl insert_sql_case；插入时某列写一段 SQL：列上的 .insert_sql(…)（写在实体上，不是每次插入时配）；没给值也写那段、不用给 | `` INSERT INTO `custom_increment` (`id`,`name`,`address`) VALUES (mysqlNextId(),?,?… `` |
| InsertTest1.java#inertTest1 | 需要转化 | 已核对 | tests/tables_test.bsl；with_table、as_table：写入、upsert 都换 | `` INSERT INTO `t_topic_abc` (`id`,`stars`,`title`,`create_time`) VALUES (?,?,?,?) `` |
| MyTest1.java#testDraft6 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(date_add(t.`create_time`, interval (?) month), interval (?) day)… `` |
| MyTest1.java#testDraft7 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT YEAR(t.`create_time`) AS `value1`,MONTH(t.`create_time`) AS `value2`,DAYO… `` |
| MyTest1.java#testDraft8 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT YEAR(t.`create_time`) AS `value1`,MONTH(t.`create_time`) AS `value2`,DAYO… `` |
| MyTest1.java#testDraft9 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；相差几天、几小时、几分、几秒，正负都比 | `` SELECT timestampdiff(DAY, t.`update_time`, t.`create_time`) AS `value1`,timestam… `` |
| MyTest1.java#testDraft11 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；相差几天、几小时、几分、几秒，正负都比 | `` SELECT timestampdiff(DAY, t.`create_time`, t.`update_time`) AS `value1`,timestam… `` |
| MyTest2.java#testTuple6 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT date_add(date_add(t.`create_time`, interval (?) month), interval (?) day)… `` |
| MyTest2.java#testTuple7 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT YEAR(t.`create_time`) AS `value1`,MONTH(t.`create_time`) AS `value2`,DAYO… `` |
| MyTest2.java#testTuple8 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts、my_test1；日期加减和各部分，和内存里算的比 | `` SELECT YEAR(t.`create_time`) AS `value1`,MONTH(t.`create_time`) AS `value2`,DAYO… `` |
| MyTest2.java#testTuple9 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；相差几天、几小时、几分、几秒，正负都比 | `` SELECT timestampdiff(DAY, t.`update_time`, t.`create_time`) AS `value1`,timestam… `` |
| MyTest2.java#testTuple11 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；相差几天、几小时、几分、几秒，正负都比 | `` SELECT timestampdiff(DAY, t.`create_time`, t.`update_time`) AS `value1`,timestam… `` |
| QueryTest.java#query69 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；枚举里写 pub const DbType = i32; 就存成员的数值 |  |
| QueryTest.java#query70 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；枚举里写 pub const DbType = i32; 就存成员的数值 |  |
| QueryTest.java#query70_1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test_rest；枚举里写 pub const DbType = i32; 就存成员的数值 |  |
| QueryTest.java#query71 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4 |  |
| QueryTest15.java#test2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT `id`,`first_name`,`last_name`,`birthday`,CONCAT(`first_name`,`last_name`)… `` |
| QueryTest15.java#test3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test27；计算属性：条件、排序、分组、连接里都用 | `` SELECT `id`,`first_name`,`last_name`,`birthday`,CONCAT(`first_name`,`last_name`)… `` |
| QueryTest18.java#test111 | 需要转化 | 已核对 | tests/exec_test.bsl 生成的主键；UUID 主键由列声明生成 |  |
| QueryTest27.java#testUUId | 需要转化 | 已核对 | tests/columns_test.bsl uuid |  |
| QueryTest4.java#testJson1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；col.json：不分用哪个 JSON 库 |  |
| QueryTest4.java#testJson2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；col.json：不分用哪个 JSON 库 |  |
| QueryTest4.java#testJson2Jackson | 需要转化 | 已核对 | tests/java_query_test.bsl query_test4；col.json：不分用哪个 JSON 库 |  |
| UpperPropertyTest.java#test1 | 不合适 | 不移植 | Java Bean 的属性名规则（ID、eCgi、isXxx）；这里字段名就是写的名字，列名用 .named / .columns |  |
| UpperPropertyTest.java#test2 | 不合适 | 不移植 | Java Bean 的属性名规则（ID、eCgi、isXxx）；这里字段名就是写的名字，列名用 .named / .columns |  |
| pgsql/QueryTest.java#testDraft9 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts |  |
| pgsql/QueryTest.java#testDraft9_1 | 需要转化 | 已核对 | tests/java_query_test.bsl date_parts |  |
| pgsql/QueryTest19.java#testUUId | 需要转化 | 已核对 | tests/columns_test.bsl uuid |  |
| fork/dialect/ReturningSqlTest.java#deleteAndUpdateReturning | 需要转化 | 已核对 | tests/columns_test.bsl returning_case；set_returning / update_returning / delete_returning；MySQL 上是编译错误 | `` DELETE FROM \ `` |
| fork/dialect/ReturningSqlTest.java#otherDialectsAreRejected | 需要转化 | 已核对 | tests/columns_test.bsl returning_case；set_returning / update_returning / delete_returning；MySQL 上是编译错误 |  |
| fork/insert/InsertSelectSqlTest.java#mysqlCopiesEntityColumnsPlusExtraColumn | 可移植 | 已核对 | tests/tables_test.bsl insert_select_case；select 出目标的字段再 insert_into | `` INSERT INTO `t_fork_post_archive` (`id`,`user_id`,`title`,`amount`,`archived_at`… `` |
| fork/insert/InsertSelectSqlTest.java#defaultTargetIsTheEntityTable | 可移植 | 已核对 | tests/tables_test.bsl insert_select_case；select 出目标的字段再 insert_into | `` INSERT INTO \ `` |
| fork/insert/InsertSelectSqlTest.java#hanaUsesQuotedNames | 不合适 | 不移植 | 没有 HANA 方言 | `` INSERT INTO \ `` |
| fork/live/InsertSelectLiveTest.java#copyMatchingRowsWithArchiveTime | 需要转化 | 已核对 | tests/tables_test.bsl insert_select_case | `` CREATE COLUMN TABLE  `` |
| fork/live/ReturningLiveTest.java#deleteAndUpdateReturnRows | 需要转化 | 已核对 | tests/columns_test.bsl returning_case；set_returning、delete_returning | `` CREATE TABLE \ `` |

### 更新（`write.update`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| GenericWithDatabaseTest.java#queryLargeColumnTest8 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` UPDATE `query_large_column_test` SET `name` = ?,`content` = ? WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest23 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching | `` UPDATE `query_large_column_test` SET `id` = ?,`name` = ?,`content` = ? WHERE `id… `` |
| GenericWithDatabaseTest.java#updateTest24 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；在原来的值上加减写成表达式 | `` UPDATE `x_t_blog` SET `star` = `star` + ? WHERE `deleted` = ? AND `id` = ? `` |
| GenericWithDatabaseTest.java#updateTest25 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；在原来的值上加减写成表达式 | `` UPDATE `x_t_blog` SET `star` = `star` + ? WHERE `deleted` = ? AND `id` = ? `` |
| GenericWithDatabaseTest.java#updateTest26 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；在原来的值上加减写成表达式 | `` UPDATE `x_t_blog` SET `score` = `score` + ? WHERE `deleted` = ? AND `id` = ? `` |
| GenericWithDatabaseTest.java#updateTest27 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；在原来的值上加减写成表达式 | `` UPDATE `x_t_blog` SET `star` = `star` - ? WHERE `deleted` = ? AND `id` = ? `` |
| GenericWithDatabaseTest.java#updateTest28 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；在原来的值上加减写成表达式 | `` UPDATE `x_t_blog` SET `star` = `star` + ? WHERE `deleted` = ? AND `id` = ? `` |
| GenericWithDatabaseTest.java#updateTest29 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；在原来的值上加减写成表达式 | `` UPDATE `t_unknown` SET `money` = `money` + ? WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#updateTest30 | 不合适 | 不移植 | 没有主键的实体按主键改：编译期就报 |  |
| QueryTest18.java#test123 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching |  |
| QueryTest21.java#TestReverse | 不合适 | 不移植 | 从后往前翻页的开关：同一条 LIMIT / OFFSET，按需自己反着排 | `` SELECT COUNT(*) FROM `t_topic` WHERE `id` IS NOT NULL `` |
| QueryTest24.java#test123 | 需要转化 | 已核对 | tests/exec_test.bsl to_sql；更新的语句也能先看 SQL |  |
| QueryTest26.java#testQuery2 | 需要转化 | 已核对 | tests/exec_test.bsl @Encrypted 两条；加密的列：能比的写明 .deterministic()，不能的编译期就报 | `` UPDATE `sys_user_encrypt` SET `phone` = to_base64(AES_ENCRYPT(?,?)) WHERE `id` =… `` |
| QueryTest26.java#testQuery3 | 需要转化 | 已核对 | tests/exec_test.bsl @Encrypted 两条；加密的列：能比的写明 .deterministic()，不能的编译期就报 | `` UPDATE `sys_user2` SET `phone` = to_base64(AES_ENCRYPT(?,?)) WHERE `id` = ? `` |
| QueryTest26.java#updateConcat | 需要转化 | 已核对 | tests/java_query_test.bsl updates、joined_totals |  |
| QueryTest28.java#testIncrementNullZero | 需要转化 | 已核对 | tests/java_query_test.bsl updates；SET 里用 ?? 和加法 | `` UPDATE `t_topic` SET `stars` = (IFNULL(`stars`,?) + ?) WHERE `id` = ? `` |
| TestUpdateFlatAndPredicate.java#testExpressionKey | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey2 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey3 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey4 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey5 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey6 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey7 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestUpdateFlatAndPredicate.java#testExpressionKey8 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| UpdateTest.java#updateTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest | `` UPDATE `t_topic` SET `stars` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest.java#updateTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest |  |
| UpdateTest.java#updateTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest |  |
| UpdateTest.java#updateTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest |  |
| UpdateTest.java#updateTest10 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；expect_rows，报 unexpected_rows |  |
| UpdateTest.java#updateTest11 | 需要转化 | 已核对 | tests/exec_test.bsl；枚举列当条件 | `` UPDATE `t_topic_type` SET `stars` = ? WHERE `topic_type` = ? `` |
| UpdateTest.java#updateTest11_1 | 需要转化 | 已核对 | tests/exec_test.bsl；枚举列当条件 | `` UPDATE `t_topic_type` SET `stars` = ? WHERE `topic_type` = ? `` |
| UpdateTest.java#updateTest12 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；whereColumns 写成条件 |  |
| UpdateTest.java#updateTest12_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `t_topic` SET `title` = ?,`create_time` = ? WHERE `id` = ? AND `stars` = … `` |
| UpdateTest.java#updateTest12_2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `t_topic` SET `title` = ?,`create_time` = ? WHERE `id` = ? AND `stars` = … `` |
| UpdateTest.java#updateTest18_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；在原来的值上加写成表达式更新，不用拼模板 | `` UPDATE `xxxxx` SET `stars` = ifnull(`stars`,0)+? WHERE `id` = ? `` |
| UpdateTest.java#updateTest19 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；在原来的值上加写成表达式更新，不用拼模板 | `` UPDATE `xxxxx` SET `stars` = ifnull(`stars`,0)+?,`title` = ?,`create_time` = ? W… `` |
| UpdateTest.java#updateTest19_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；在原来的值上加写成表达式更新，不用拼模板 | `` UPDATE `xxxxx` SET `stars` = ifnull(`stars`,0)+?,`title` = ?,`create_time` = ? W… `` |
| UpdateTest.java#updateTest25 | 不合适 | 不移植 | 加密放在程序里做（AES-256-GCM，column.encryption），不拼库里的 AES_ENCRYPT | `` UPDATE `xxxxx` SET `username` = ?,`phone` = to_base64(AES_ENCRYPT(?,?)),`id_card… `` |
| UpdateTest.java#updateTest25_1 | 不合适 | 不移植 | 加密放在程序里做（AES-256-GCM，column.encryption），不拼库里的 AES_ENCRYPT | `` UPDATE `xxxxx` SET `username` = ?,`phone` = to_base64(AES_ENCRYPT(?,?)),`id_card… `` |
| UpdateTest.java#updateTest27 | 不合适 | 不移植 | 加密放在程序里做（AES-256-GCM，column.encryption），不拼库里的 AES_ENCRYPT | `` UPDATE `x123` SET `phone` = to_base64(AES_ENCRYPT(?,?)) WHERE `id` = ? `` |
| UpdateTest.java#updateTest27_1 | 不合适 | 不移植 | 加密放在程序里做（AES-256-GCM，column.encryption），不拼库里的 AES_ENCRYPT | `` UPDATE `x123` SET `phone` = to_base64(AES_ENCRYPT(?,?)) WHERE `id` = ? `` |
| UpdateTest.java#updateTest29 | 需要转化 | 已核对 | tests/java_tail_test.bsl large；大字段 .insert_only()：整行改不写 | `` UPDATE `t_topic` SET `stars` = ?,`create_time` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest29_1 | 需要转化 | 已核对 | tests/java_tail_test.bsl large；大字段 .insert_only()：整行改不写 | `` UPDATE `t_topic` SET `stars` = ?,`create_time` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateSet1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；同一列写两遍是编译错误（Java 最后一个算数） | `` UPDATE `t_topic` SET `stars` = ?,`stars` = CAST(`title` AS SIGNED),`title` = ?,`… `` |
| UpdateTest.java#updateSetFuncTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；切片、fmt.alloc_print 拼接 | `` UPDATE `a123123` SET `title` = CONCAT(SUBSTR(`title`,2,10),`id`) WHERE `id` = ? `` |
| UpdateTest.java#updateSetFuncTest1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；同一列写两遍是编译错误（Java 最后一个算数） | `` UPDATE `a123123` SET `title` = CONCAT(`id`,SUBSTR(`title`,2,10)) WHERE `id` = ? `` |
| UpdateTest.java#updateSetFuncTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest | `` UPDATE `a123123` SET `title` = CONCAT(SUBSTR(`title`,2,10),?) WHERE `id` = ? `` |
| UpdateTest.java#updateSetFuncTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；to_upper_ascii | `` UPDATE `a123123` SET `title` = CONCAT(SUBSTR(`title`,2,10),LOWER(`id`)) WHERE `i… `` |
| UpdateTest.java#testUpdateIdNull1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；同一列写两遍是编译错误（Java 最后一个算数） | `` UPDATE `t_topic` SET `title` = CONCAT(SUBSTR(`title`,2,10),LOWER(`id`)) WHERE `i… `` |
| UpdateTest.java#updateEntityWhere | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；另外的条件写进 matching，或者写成条件更新 | `` UPDATE `t_blog` SET `create_time` = ?,`update_time` = ?,`create_by` = ?,`update_… `` |
| UpdateTest1.java#updateNoSet | 需要转化 | 已核对 | tests/java_query_test.bsl deletes |  |
| UpdateTest1.java#updateTestUpdate | 需要转化 | 已核对 | tests/java_query_test.bsl updates；按条件改一列、整行改、只写变了的、只写点名的列 |  |
| UpdateTest1.java#updateTestUpdate1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；按条件改一列、整行改、只写变了的、只写点名的列 | `` UPDATE `t_topic` SET `stars` = ?,`title` = ?,`create_time` = ? WHERE `id` = ? `` |
| UpdateTest1.java#updateTestUpdate3 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；按条件改一列、整行改、只写变了的、只写点名的列 | `` UPDATE `t_topic` SET `title` = ?,`create_time` = ? WHERE `id` = ? `` |
| UpdateTest2.java#testUpdateNull | 需要转化 | 已核对 | tests/java_query_test.bsl updates；只写不空的 | `` UPDATE \ `` |
| UpdateTest2.java#update1 | 需要转化 | 已核对 | tests/java_fork_test.bsl mixed |  |
| UpdateTest2.java#testUpdateValueTest | 需要转化 | 已核对 | tests/java_query_test.bsl conditions；Java 的 ValueFilter 自动丢掉空值的条件；这里写明 (v == null or 列 == v) | `` UPDATE \ `` |
| mysql8/M8BankTest.java#testaa1 | 需要转化 | 已核对 | tests/java_tail_test.bsl counted；一条改 / 删语句拦截器的条件只问一次 |  |
| mysql8/ManyJoinTest.java#test2GroupJoinCombine | 需要转化 | 已核对 | tests/java_bank_test.bsl combined | `` UPDATE `t_sys_user` t LEFT JOIN (SELECT t1.`uid` AS `__group_key1__`,(COUNT(?) >… `` |

### 删除（`write.delete`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DeleteTest.java#deleteTest13 | 不合适 | 不移植 | 只看内部的标志位 |  |
| DeleteTest.java#deleteTest14 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes |  |
| DeleteTest.java#deleteTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；真删写 hard_delete() / hard()，不用两个开关 | `` UPDATE `t_blog` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? `` |
| DeleteTest.java#deleteTest19 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；真删写 hard_delete() / hard()，不用两个开关 | `` UPDATE `t_blog` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? `` |
| DeleteTest.java#deleteTest20 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；表名写在会话上或者 as_table；这里只看用的是换了的那张 | `` UPDATE `t_blog123abc` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? AND `cr… `` |
| DeleteTest.java#deleteTest21 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；表名写在会话上或者 as_table；这里只看用的是换了的那张 | `` DELETE FROM `t_topic123abc` WHERE `id` = ? `` |
| DeleteTest.java#deleteTest22 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；表名写在会话上或者 as_table；这里只看用的是换了的那张 | `` UPDATE `t_blog123abc` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? `` |
| DeleteTest.java#delete | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| DeleteTest.java#deletex | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；真删写 hard_delete() / hard()，不用两个开关 | `` DELETE FROM `t_blog` WHERE `id` = ? `` |
| DeleteTest.java#deletex1 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `t_blog` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? `` |
| GenericWithDatabaseTest.java#deleteTest13 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` DELETE FROM `query_large_column_test` WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#deleteTest14 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` DELETE FROM `aaa` WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest14 | 需要转化 | 已核对 | tests/exec_test.bsl hard_delete；会话选项 hard_delete = .forbid |  |
| GenericWithDatabaseTest.java#queryLargeColumnTest15 | 可移植 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` DELETE FROM `query_large_column_test` WHERE `id` = ? `` |
| QueryTest12.java#testDoc23 | 需要转化 | 已核对 | tests/java_bank_test.bsl having、tests/java_query_test.bsl deletes；按关系的条件删：where( | `` DELETE FROM `relation_user` t WHERE EXISTS(SELECT 1 FROM `relation_teacher` t1 W… `` |
| QueryTest26.java#testAAA | 需要转化 | 已核对 | tests/java_bank_test.bsl by_relation；按关系上的条件删 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey2 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey3 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey4 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey5 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey6 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey7 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| TestDeleteFlatAndPredicate.java#testExpressionKey8 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| mysql8/MySQL8Test2.java#testDelete | 需要转化 | 已核对 | tests/java_bank_test.bsl cards、wide | `` SELECT t.`id`,t.`uid`,t.`code`,t.`type`,t.`bank_id`,t.`open_time` FROM `t_bank_c… `` |

### 更新 / 删除里用导航（`write.join`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| UpdateDeleteJoinTest.java#testUpdateJoin1 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；改用子查询，三个库一样 | `` UPDATE `doc_bank_card` t INNER JOIN `doc_user` t1 ON t1.`id` = t.`uid` SET t.`ty… `` |
| UpdateDeleteJoinTest.java#testUpdateJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；改用子查询，三个库一样 | `` UPDATE `doc_bank_card` t INNER JOIN `doc_bank` t1 ON t1.`id` = t.`bank_id` INNER… `` |
| UpdateDeleteJoinTest.java#testDeleteJoin1 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；改用子查询，三个库一样 | `` DELETE t FROM `doc_bank_card` t INNER JOIN `doc_user` t1 ON t1.`id` = t.`uid` WH… `` |
| UpdateDeleteJoinTest.java#testDeleteJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；改用子查询，三个库一样 | `` DELETE t FROM `doc_bank_card` t INNER JOIN `doc_user` t1 ON t1.`id` = t.`uid` WH… `` |
| pgsql/DeleteUpdateJoinTest.java#testUpdateJoin1 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；值和条件都从关系上来；改用子查询，三个库一样 | `` UPDATE \ `` |
| pgsql/DeleteUpdateJoinTest.java#testUpdateJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；值和条件都从关系上来；改用子查询，三个库一样 | `` UPDATE \ `` |
| pgsql/DeleteUpdateJoinTest.java#testUpdateJoin3 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；值和条件都从关系上来；改用子查询，三个库一样 |  |
| pgsql/DeleteUpdateJoinTest.java#testUpdateJoin4 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；值和条件都从关系上来；改用子查询，三个库一样 |  |
| pgsql/DeleteUpdateJoinTest.java#testDeleteJoin1 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；值和条件都从关系上来；改用子查询，三个库一样 | `` DELETE FROM \ `` |
| pgsql/DeleteUpdateJoinTest.java#testDeleteJoin2 | 需要转化 | 已核对 | tests/java_bank_test.bsl through_relations；值和条件都从关系上来；改用子查询，三个库一样 | `` DELETE FROM \ `` |

### 写哪些列、批量执行（`write.strategy`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DeleteTest.java#testBatchDelete | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` DELETE FROM `t_topic` WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` INSERT INTO `query_large_column_test` (`id`) VALUES (?) `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` INSERT INTO `query_large_column_test` (`id`,`name`,`content`) VALUES (?,?,?) `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` INSERT INTO `query_large_column_test` (`name`,`content`) VALUES (?,?) `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest9 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 |  |
| GenericWithDatabaseTest.java#queryLargeColumnTest10 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` UPDATE `query_large_column_test` SET `name` = ? WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest11 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 | `` UPDATE `query_large_column_test` SET `content` = ? WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest12 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere、updates；只写不空的、只写空的；一列也没有就不发 |  |
| InsertTest.java#insertBatch | 需要转化 | 已核对 | tests/java_query_test.bsl inserts |  |
| InsertTest.java#mapInsertTest1 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的 | `` INSERT INTO `aaaaa` (`id`,`name`) VALUES (?,?) `` |
| InsertTest.java#mapInsertTest2 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的 | `` INSERT INTO `aaaaa` (`id`,`name`,`name1`) VALUES (?,?,?) `` |
| InsertTest.java#mapInsertTest3 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的 | `` INSERT INTO `aaaaa` (`id`,`name`,`name1`,`name2`) VALUES (?,?,?,?) `` |
| InsertTest.java#testIncrement | 需要转化 | 已核对 | tests/java_query_test.bsl inserts；return_ids()：一批的主键照次序给 |  |
| InsertTest1.java#tesInsertMapKey2 | 不合适 | 不移植 | 没有按 Map 写入、没有 Oracle 方言 | `` INSERT INTO \ `` |
| UpdateTest.java#updateTest8 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；set / only_null | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest9 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；not_null | `` UPDATE `t_topic` SET `stars` = ?,`create_time` = ? WHERE `id` = ? `` |
| UpdateTest.java#mapUpdateTest2 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL | `` UPDATE `aaa` SET `name` = ? WHERE `id` = ? `` |
| UpdateTest.java#mapUpdateTest3 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL | `` UPDATE `aaa` SET `name` = ?,`name1` = ? WHERE `id` = ? `` |
| UpdateTest.java#mapUpdateTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching |  |
| UpdateTest.java#mapUpdateTest5 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL | `` UPDATE `t_topic` SET `stars` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTestBatch | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest |  |
| UpdateTest.java#updateTestBatch1 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest |  |
| UpdateTest.java#updateTestBatch2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching |  |
| UpdateTest.java#testColumnConfigure1 | 需要转化 | 已核对 | tests/columns_test.bsl；写入时套表达式：sql_convert | `` INSERT INTO `xxxxx` (`id`,`stars`,`title`,`create_time`) VALUES (?,ifnull(`stars… `` |
| UpdateTest.java#mapUpdateTest511 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL |  |
| mysql8/MySQL8Test3.java#batchTest | 需要转化 | 已核对 | tests/java_query_test.bsl inserts；return_ids 照写的次序给 |  |

### upsert（`write.upsert`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| GeneralFunctionsTest.java#MySQLInsertIgnore2UpdateKey | 需要转化 | 已核对 | tests/java_query_test.bsl GeneralFunctionsTest；on_conflict(.{ .ignore = true }) | `` INSERT INTO `doc_bank_card` (`id`,`code`,`type`) VALUES (?,?,?) ON DUPLICATE KEY… `` |
| GeneralFunctionsTest.java#MySQLInsertIgnore2UpdateKey2 | 不合适 | 不移植 | 冲突时一列都不改就是 .ignore = true |  |
| InsertOrUpdateTest.java#test1 | 不合适 | 不移植 | SQL Server 的 MERGE 写法；同样的 upsert 在三个库的 exec_test | `` MERGE INTO [t_user] t1 USING (SELECT ? AS [column1],? AS [column2],? AS [column3… `` |
| InsertTest.java#insertDuplicateKeyUpdate1 | 需要转化 | 已核对 | tests/java_query_test.bsl inserts | `` INSERT INTO `t_topic_auto` (`stars`,`title`,`create_time`) VALUES (?,?,?) ON DUP… `` |
| InsertTest.java#insertDuplicateKeyUpdate2 | 需要转化 | 已核对 | tests/java_query_test.bsl inserts | `` INSERT INTO `t_topic_auto` (`stars`,`title`,`create_time`) VALUES (?,?,?) ON DUP… `` |
| InsertTest.java#insertTestx | 需要转化 | 已核对 | tests/java_query_test.bsl inserts |  |
| InsertTest1.java#inertTest2 | 需要转化 | 已核对 | tests/tables_test.bsl；with_table、as_table：写入、upsert 都换 | `` INSERT INTO `t_topic_abc` (`id`,`stars`,`title`,`create_time`) VALUES (?,?,?,?) … `` |
| QueryTest14.java#testxxxxx | 不合适 | 不移植 | 换成 Oracle 的方言看 SQL | `` MERGE INTO \ `` |
| pgsql/InsertTest.java#insertTest2 | 需要转化 | 已核对 | tests/exec_test.bsl case_16；on_conflict 的 ignore、merge、按哪几列 |  |
| pgsql/InsertTest.java#insertDuplicateKeyIgnore2 | 需要转化 | 已核对 | tests/exec_test.bsl case_16；on_conflict 的 ignore、merge、按哪几列 | `` INSERT INTO \ `` |
| pgsql/InsertTest.java#insertDuplicateKeyUpdate2 | 需要转化 | 已核对 | tests/exec_test.bsl case_16；on_conflict 的 ignore、merge、按哪几列 | `` INSERT INTO \ `` |
| pgsql/InsertTest.java#insertDuplicateKeyUpdate2_1 | 需要转化 | 已核对 | tests/exec_test.bsl case_16；on_conflict 的 ignore、merge、按哪几列 | `` INSERT INTO \ `` |
| pgsql/InsertTest.java#insertDuplicateKeyUpdate3 | 需要转化 | 已核对 | tests/exec_test.bsl case_16；on_conflict 的 ignore、merge、按哪几列 | `` INSERT INTO \ `` |

### 聚合根保存（savable）（`save.aggregate`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| mysql8/M8Save2Test.java#testOne2Many1 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；默认报 owned_by_another，.adopt = true 改归过来 |  |
| mysql8/M8Save2Test.java#testOne2Many2 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；默认报 owned_by_another，.adopt = true 改归过来 | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` IN (?,?) `` |
| mysql8/M8Save2Test.java#testOne2Many3 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；默认报 owned_by_another，.adopt = true 改归过来 |  |
| mysql8/M8Save2Test.java#testOne2Many4 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；空列表配 removed：keep 不动、delete 全删 | `` DELETE FROM `m8_save_root_many` WHERE `id` = ? `` |
| mysql8/M8Save2Test.java#testOne2Many5 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；空列表配 removed：keep 不动、delete 全删 |  |
| mysql8/M8Save2Test.java#testOne2Many6 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；空列表配 removed：keep 不动、delete 全删 |  |
| mysql8/M8Save2Test.java#testOne2OneChange | 需要转化 | 已核对 | tests/java_save_test.bsl moves；一对一也能 adopt | `` SELECT `id`,`name`,`code` FROM `m8_save_root` `` |
| mysql8/M8Save2Test.java#testOne2OneChange2 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；一对一也能 adopt | `` SELECT `id`,`name`,`code` FROM `m8_save_root` `` |
| mysql8/M8Save2Test.java#testOne2OneChange3 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；一对一也能 adopt |  |
| mysql8/M8Save3Test.java#testOwnershipChange1 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；互换用 adopt；去掉的看 removed | `` UPDATE `m8_save_b` SET `pid` = ? WHERE `id` = ? `` |
| mysql8/M8Save3Test.java#testOwnershipChange1_1 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；互换用 adopt；去掉的看 removed | `` UPDATE `m8_save_b` SET `pid` = ? WHERE `id` = ? `` |
| mysql8/M8Save3Test.java#testOwnershipChange2 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；互换用 adopt；去掉的看 removed | `` DELETE FROM `m8_save_d` WHERE `id` = ? `` |
| mysql8/M8Save3Test.java#testOwnershipChange3 | 需要转化 | 已核对 | tests/java_save_test.bsl moves；互换用 adopt；去掉的看 removed | `` DELETE FROM `m8_save_d` WHERE `id` = ? `` |
| mysql8/M8Save3Test.java#many2manySetNullInsert | 需要转化 | 已核对 | tests/java_save_test.bsl；save_links | `` INSERT INTO `m8_role3` (`role_id`,`role_name`) VALUES (?,?) `` |
| mysql8/M8Save3Test.java#testForeach | 不合适 | 不移植 | 读出来的行自己循环，不用接回调 | `` SELECT `id`,`name` FROM `m8_save_a` WHERE `id` = ? `` |
| mysql8/M8Save4Test.java#testToManyToMany1 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；三层一起存：一层一条 save、放一个事务里（Java 靠跟踪比出改了什么） |  |
| mysql8/M8Save4Test.java#testToManyToMany2 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；三层一起存：一层一条 save、放一个事务里（Java 靠跟踪比出改了什么） | `` SELECT `a`,`b`,`c` FROM `m8_many1` WHERE `a` = ? `` |
| mysql8/M8SaveTest.java#testOne2Many1 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；一层一条 save，子行的列表写出来；removed 定没写进去的怎么办 |  |
| mysql8/M8SaveTest.java#testPathAggregateRoot | 不合适 | 不移植 | Java 的 savePath 只许值对象；我们的 save 只收归这一行的关系（多对一编译报错） |  |
| mysql8/M8SaveTest.java#testOne2Many2 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；一层一条 save，子行的列表写出来；removed 定没写进去的怎么办 | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testOne2Many2_1 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；一层一条 save，子行的列表写出来；removed 定没写进去的怎么办 | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testOne2Many3 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；一层一条 save，子行的列表写出来；removed 定没写进去的怎么办 | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testOne2Many4 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；一层一条 save，子行的列表写出来；removed 定没写进去的怎么办 | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testOne2Many5 | 不合适 | 不移植 | 验证 Java 的跟踪状态；我们没有跟踪，存什么由列表定 |  |
| mysql8/M8SaveTest.java#testOne2Many6 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_many；一层一条 save，子行的列表写出来；removed 定没写进去的怎么办 |  |
| mysql8/M8SaveTest.java#testMany2Many1 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；save_links | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testMany2Many2 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；save_links | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testMany2ManyMiddle1 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；中间表当一对多存，.key = "tag_id"；同一个键两行报 duplicate_save_key | `` DELETE FROM `m8_save_root_middle_many` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testMany2ManyMiddle2 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；中间表当一对多存，.key = "tag_id"；同一个键两行报 duplicate_save_key |  |
| mysql8/M8SaveTest.java#testMany2ManyMiddle3 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；中间表当一对多存，.key = "tag_id"；同一个键两行报 duplicate_save_key |  |
| mysql8/M8SaveTest.java#test2One1 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_one | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#test2One2 | 不合适 | 不移植 | 验证 Java 的跟踪状态；我们没有跟踪，存什么由列表定 | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#test2One3 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_one | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#test2One4 | 需要转化 | 已核对 | tests/java_save_test.bsl one_to_one | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testMany2Many3 | 不合适 | 不移植 | 验证 Java 的跟踪状态；我们没有跟踪，存什么由列表定 |  |
| mysql8/M8SaveTest.java#testMany2Many4 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；save_links | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testMany2Many7 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；save_links | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testMany2Many5 | 不合适 | 不移植 | 验证 Java 的跟踪状态；我们没有跟踪，存什么由列表定 |  |
| mysql8/M8SaveTest.java#testMany2Many6 | 需要转化 | 已核对 | tests/java_save_test.bsl many_to_many；save_links | `` SELECT `id`,`name`,`code` FROM `m8_save_root` WHERE `id` = ? `` |
| mysql8/M8SaveTest.java#testDeleteAll | 需要转化 | 已核对 | tests/java_save_test.bsl delete_all；remove(E, key, &.{ … }) | `` DELETE FROM `m8_save_root_many_one` WHERE `id` = ? `` |

### 追踪与差异更新（`tracking`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| EntityQueryAggregateTest1.java#test10 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 | `` SELECT SUM(t.`stars`) FROM `t_topic` t `` |
| EntityQueryAggregateTest6.java#test1 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test2 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test3 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test4 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test5 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test6 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test7 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test8 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest6.java#test9 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| MyTest1.java#testSelect6_3 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t.`id` AS `id`,COUNT(t1.`id`) AS `id_count` FROM `t_topic` t LEFT JOIN `t… `` |
| MyTest2.java#testSelect6_3 | 需要转化 | 已核对 | tests/java_query_test.bsl my_test1；选好一层再分组、分好再排 | `` SELECT t.`id` AS `id`,COUNT(t1.`id`) AS `id_count` FROM `t_topic` t LEFT JOIN `t… `` |
| QueryTest.java#query14 | 需要转化 | 已核对 | tests/java_query_test.bsl 连接、分组、分页、EXISTS |  |
| QueryTest27.java#testDiff | 需要转化 | 已核对 | tests/java_query_test.bsl updates；变了哪几列：db.update(E).changes(before, after) |  |
| QueryTest27.java#testDiff2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；变了哪几列：db.update(E).changes(before, after) |  |
| QueryTest28.java#testQueryAggregate | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；整张表当一组：group_by( | `` SELECT COUNT(*) AS `value1`,SUM((CASE WHEN t.`title` LIKE CONCAT('%',?,'%') THEN… `` |
| QueryTest28.java#testQueryAggregate1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test11；整张表当一组：group_by( | `` SELECT COUNT(*) AS `value1`,SUM((CASE WHEN t.`title` LIKE CONCAT('%',?,'%') THEN… `` |
| QueryTest6.java#joinTest1 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest6.java#joinTest2 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest6.java#joinTest3 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest6.java#joinTest4 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest6.java#joinTest5 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest6.java#joinTest6 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest6.java#joinTest7 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10；条件给不给、排序、分组、去重、拦截器开关各有单独的用例 | `` SELECT DISTINCT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t RIGHT JOIN `t_t… `` |
| QueryTest7.java#joinTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| QueryTest7.java#joinTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| QueryTest7.java#joinTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| QueryTest7.java#joinTest4 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| QueryTest7.java#joinTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| QueryTest7.java#joinTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| QueryTest7.java#joinTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test7；分组前的排序是编译错误（SQL 里没有意义） | `` SELECT t.`id`,COUNT(t.`id`) AS `stars` FROM `t_topic` t INNER JOIN `t_topic` t1 … `` |
| RelationTest.java#testOneToOne | 需要转化 | 已核对 | tests/java_relation_test.bsl included；一起取出一层两层、带条件和排序；条件里走到地址在同一个文件的 school | `` SELECT `id`,`name` FROM `school_class` `` |
| TrackTest.java#track1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；不自动跟踪：snapshot 以后 changes 比出改了哪些列 |  |
| TrackTest.java#track2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；不自动跟踪：snapshot 以后 changes 比出改了哪些列 |  |
| TrackTest.java#track3 | 不合适 | 不移植 | 没有自动跟踪：不用登记、也没有“没在跟踪” |  |
| TrackTest.java#track4 | 不合适 | 不移植 | 没有自动跟踪：不用登记、也没有“没在跟踪” |  |
| TrackTest.java#track5 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；snapshot 以后 changes 比出改了哪些列 |  |
| UpdateTest.java#updateTest5 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；没有追踪：changes(before, after) 写明两份 | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest6 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；同上 | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest7 | 需要转化 | 已核对 | tests/java_query_test.bsl UpdateTest；同上 | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest17 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? AND `title` IS NULL `` |
| UpdateTest.java#updateTest17_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? AND `title` IS NULL `` |
| UpdateTest.java#updateTest17_2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? AND `stars` IS NULL AND `create_… `` |
| UpdateTest.java#updateTest20 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest.java#updateTest21 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `x1234` SET `title` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest.java#updateTest21_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `x1234` SET `title` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest.java#updateTest22 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；只按主键：changes(before, after) | `` UPDATE `x123` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest22_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；只按主键：changes(before, after) | `` UPDATE `x123` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest23 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；按别的列定位写成条件更新 from(T).where(…).set(…)；matching 总带着主键 | `` UPDATE `x123` SET `title` = ? WHERE `title` = ? `` |
| UpdateTest.java#updateTest23_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；按别的列定位写成条件更新 from(T).where(…).set(…)；matching 总带着主键 | `` UPDATE `x123` SET `title` = ? WHERE `title` = ? `` |
| UpdateTest.java#updateTest24 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；按别的列定位写成条件更新 from(T).where(…).set(…)；matching 总带着主键 | `` UPDATE `x123` SET `stars` = ?,`create_time` = ? WHERE `title` = ? `` |
| UpdateTest.java#updateTest24_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；按别的列定位写成条件更新 from(T).where(…).set(…)；matching 总带着主键 | `` UPDATE `x123` SET `stars` = ?,`create_time` = ? WHERE `title` = ? `` |
| UpdateTest.java#updateTest28 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；只按主键：changes(before, after) | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest28_1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；只按主键：changes(before, after) | `` UPDATE `t_topic` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest.java#updateTest30 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；按数的大小比：1.0 和 1 一样 | `` UPDATE `x1234` SET `content` = ? WHERE `deleted` = ? AND `id` = ? `` |
| UpdateTest.java#updateTest31 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；按数的大小比：1.0 和 1 一样 | `` UPDATE `x1234` SET `content` = ? WHERE `deleted` = ? AND `id` = ? `` |
| UpdateTest.java#updateTrackParameterTest1 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；whereColumns：matching(&.{ .列 }, 旧值) | `` UPDATE `aaaxxx` SET `title` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest.java#updateTrackParameterTest2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；几行各带旧值：一行一次 | `` UPDATE `aaaxxx` SET `title` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest.java#updateTrackParameterTest3 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；几行各带旧值：一行一次 | `` UPDATE `aaaxxx` SET `stars` = ?,`create_time` = ? WHERE `id` = ? AND `title` = ? `` |
| UpdateTest1.java#updateTest51 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes |  |
| UpdateTest1.java#updateTestUpdate2 | 需要转化 | 已核对 | tests/java_query_test.bsl updates；按条件改一列、整行改、只写变了的、只写点名的列 | `` UPDATE `t_topic` SET `title` = ?,`create_time` = ? WHERE `id` = ? `` |
| mysql8/ManyJoinTest.java#testManyJoinGroup1 | 需要转化 | 已核对 | tests/java_role_test.bsl carried |  |

### 逻辑删除（`logicDelete`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| LogicDeleteTest.java#Test1 | 可移植 | 已核对 | tests/java_soft_test.bsl by_flag | `` SELECT `id`,`stars`,`title`,`deleted`,`create_time` FROM `t_logic_del_topic` WHE… `` |
| LogicDeleteTest.java#Test2 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_flag | `` UPDATE `t_logic_del_topic` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? `` |
| LogicDeleteTest.java#Test3 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_flag | `` UPDATE `t_logic_del_topic` SET `deleted` = ? WHERE `deleted` = ? AND `id` = ? `` |
| LogicDeleteTest.java#Test4 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_flag | `` SELECT `id`,`stars`,`title`,`deleted`,`create_time` FROM `t_logic_del_topic` `` |
| LogicDeleteTest.java#Test5 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_flag | `` DELETE FROM `t_logic_del_topic` WHERE `id` = ? `` |
| LogicDeleteTest.java#Test6 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_flag | `` UPDATE `t_logic_del_topic` SET `title` = ? WHERE `id` = ? `` |
| LogicDeleteTest.java#Test7 | 可移植 | 已核对 | tests/java_soft_test.bsl by_time；删除时间 + 拦截器写谁删的 | `` SELECT `id`,`stars`,`title`,`deleted_at`,`deleted_user`,`create_time` FROM `t_lo… `` |
| LogicDeleteTest.java#Test8 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_time；删除时间 + 拦截器写谁删的 | `` SELECT `id`,`stars`,`title`,`deleted_at`,`deleted_user`,`create_time` FROM `t_lo… `` |
| LogicDeleteTest.java#Test9 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_time；删除时间 + 拦截器写谁删的 | `` SELECT `id`,`stars`,`title`,`deleted_at`,`deleted_user`,`create_time` FROM `t_lo… `` |
| LogicDeleteTest.java#Test10 | 需要转化 | 已核对 | tests/java_soft_test.bsl by_time；删除时间 + 拦截器写谁删的 | `` SELECT `id`,`stars`,`title`,`deleted_at`,`deleted_user`,`create_time` FROM `t_lo… `` |

### 乐观锁版本（`version`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| VersionTest.java#test1 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；按实体改带旧版本，按条件改也换版本；ignore_version() 不管版本；指定旧版本写在 where 里 |  |
| VersionTest.java#test2 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；按实体改带旧版本，按条件改也换版本；ignore_version() 不管版本；指定旧版本写在 where 里 |  |
| VersionTest.java#test3 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；按实体改带旧版本，按条件改也换版本；ignore_version() 不管版本；指定旧版本写在 where 里 | `` UPDATE `t_sys_user_version` SET `phone` = ? WHERE `id` = ? `` |
| VersionTest.java#test3_1 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；按实体改带旧版本，按条件改也换版本；ignore_version() 不管版本；指定旧版本写在 where 里 | `` UPDATE `t_sys_user_version` SET `phone` = ?,`version` = ? WHERE `version` = ? AN… `` |
| VersionTest.java#test3_2 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；按实体改带旧版本，按条件改也换版本；ignore_version() 不管版本；指定旧版本写在 where 里 | `` UPDATE `t_sys_user_version` SET `phone` = ? WHERE `id` = ? `` |
| VersionTest.java#test3_3 | 不合适 | 不移植 | 按条件改没给版本时 Java 报错；我们照条件改、版本加一 |  |
| VersionTest.java#test4 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；删除带版本条件，逻辑删除也换版本 |  |
| VersionTest.java#test5 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；删除带版本条件，逻辑删除也换版本 |  |
| VersionTest.java#test6 | 可移植 | 已核对 | tests/exec_test.bsl case_29；删除带版本条件，逻辑删除也换版本 | `` UPDATE `t_sys_user_version_del` SET `deleted` = ?,`version` = ? WHERE `deleted` … `` |
| VersionTest.java#test7 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；换表名见 as_table；只改几列见 UpdateTest | `` UPDATE `aaa` SET `username` = ?,`phone` = ?,`id_card` = ?,`address` = ?,`create_… `` |
| VersionTest.java#test8 | 不合适 | 不移植 | 版本没给时 Java 抛空指针；我们的版本列不可空 |  |
| VersionTest.java#test9 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；换表名见 as_table；只改几列见 UpdateTest | `` UPDATE `AXX` SET `username` = ?,`version` = ? WHERE `deleted` = ? AND `version` … `` |
| VersionTest.java#test10 | 需要转化 | 已核对 | tests/exec_test.bsl case_29；换表名见 as_table；只改几列见 UpdateTest | `` UPDATE `AXX` SET `username` = ?,`version` = ? WHERE `deleted` = ? AND `version` … `` |

### 拦截器（`interceptor`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| InterceptorTest.java#test1 | 需要转化 | 已核对 | tests/exec_test.bsl；租户、创建人和修改人这类拦截器，按名字关掉 | `` SELECT `id`,`stars`,`title`,`create_time`,`create_by`,`update_time`,`update_by`,… `` |
| InterceptorTest.java#test2 | 需要转化 | 已核对 | tests/exec_test.bsl；租户、创建人和修改人这类拦截器，按名字关掉 | `` SELECT `id`,`stars`,`title`,`create_time`,`create_by`,`update_time`,`update_by`,… `` |
| InterceptorTest.java#test3 | 需要转化 | 已核对 | tests/java_entity_test.bsl intercepted；拦截器在会话上给，不用全局注册 | `` SELECT `id`,`stars`,`title`,`create_time`,`create_by`,`update_time`,`update_by`,… `` |

### 列加密（`column.encryption`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| EncryptionTest.java#phoneTest | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；读出来是明文 |  |
| EncryptionTest.java#phoneTest1 | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列 |  |
| EncryptionTest.java#phoneTest2 | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；ends_with |  |
| EncryptionTest.java#phoneTest3 | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；starts_with |  |
| EncryptionTest.java#phoneTest4 | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；contains |  |
| EncryptionTest.java#test5 | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；不能搜的列用 .deterministic()：对它写 contains 是编译错误（Java 版给空结果） |  |
| EncryptionTest.java#test6 | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；按行改、按条件改以后按新的搜；太短的词报 encrypted_search_too_short（Java 版给空结果） |  |
| Sm4EncryptionTest.java#sm4Test | 需要转化 | 已核对 | tests/crypt_test.bsl 能搜索的加密列；往返、相等、搜索是一样的意图；算法用 AES-256-GCM + HMAC，不做 SM4 |  |

### 值转换、枚举（`column.converter`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| fork/types/ZonedTimeColumnSqlTest.java#proxyColumnsAreDateTimeColumns | 不合适 | 不移植 | 三种 Java 时间类型的列代理；我们的列就是 DateTime |  |
| fork/types/ZonedTimeColumnSqlTest.java#compareAndDateArithmetic | 需要转化 | 已核对 | tests/java_fork_test.bsl times；只有一种 DateTime（带偏移） | `` SELECT `id`,`kind`,`created_at`,`completed_at`,`due_at`,`seen_at` FROM `t_fork_e… `` |
| fork/types/ZonedTimeColumnSqlTest.java#selectSingleZonedColumn | 需要转化 | 已核对 | tests/java_fork_test.bsl times；只有一种 DateTime（带偏移） | `` SELECT t.`created_at` FROM `t_fork_event` t ORDER BY t.`created_at` ASC `` |
| fork/types/ZonedTimeColumnSqlTest.java#durationAggregateInGroupSelect | 需要转化 | 已核对 | tests/java_fork_test.bsl times；只有一种 DateTime（带偏移） | `` SELECT t.`kind` AS `value1`,AVG( `` |

### 建表与迁移（code-first）（`codeFirst`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| InsertTest1.java#testInsert | 需要转化 | 已核对 | tests/exec_test.bsl；空的列一样写 NULL，要用库里默认值的写 db_default | `` INSERT INTO `t_test_insert` (`id`,`column1`,`column2`) VALUES (?,?,?) `` |
| MigrationTest.java#createTableSQLTest1 | 可移植 | 已核对 | tests/exec_test.bsl case_42；建表、注释；类型按列的声明 | `` CREATE TABLE IF NOT EXISTS `my_migration_blog` ( \n `` |
| MigrationTest.java#createTableSQLTest2 | 可移植 | 已核对 | tests/exec_test.bsl case_42；query.table("新名").renamed_from("旧名")、列的 renamed_from | `` ALTER TABLE `t_topic` RENAME TO `t_topic2`; `` |
| MigrationTest.java#createTableSQLTest3 | 可移植 | 已核对 | tests/exec_test.bsl case_42；query.table("新名").renamed_from("旧名")、列的 renamed_from | `` ALTER TABLE `t_topic` CHANGE `title` `abc` varchar(200) NULL; `` |
| MigrationTest.java#createTableSQLTest4 | 需要转化 | 已核对 | tests/exec_test.bsl case_42；query.table("新名").renamed_from("旧名")、列的 renamed_from |  |
| QueryTest22.java#testManyOrder | 需要转化 | 已核对 | tests/java_bank_test.bsl many_groups、through；去重的写 count_distinct / sum_distinct / avg_distinct |  |
| QueryTest24.java#testx18 | 需要转化 | 已核对 | tests/java_query_test.bsl query_test24 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest26.java#testGenerateKeys | 需要转化 | 已核对 | tests/exec_test.bsl @Auto |  |
| QueryTest3.java#userBookTest | 需要转化 | 已核对 | tests/crypt_test.bsl；searchable 的加密列能按片段搜 |  |
| migration/MigrationDamengTest.java#test | 不合适 | 不移植 | 达梦数据库：没有这个方言 |  |
| migration/MigrationPgTest.java#test | 需要转化 | 已核对 | tests/exec_test.bsl case_42；建、删、再查报错；不比 SQL 的 MD5 |  |
| mysql8/M8Test1.java#testNoKeyCodeFirst | 需要转化 | 已核对 | tests/java_fork_test.bsl keys |  |
| mysql8/MySQL8Test2.java#test | 需要转化 | 已核对 | tests/exec_test.bsl 建表、同步；建表的语句由实体生成，比语义不比 MD5 |  |
| pgsql/MigrationTest.java#test1 | 可移植 | 已核对 | tests/exec_test.bsl case_42；没有断言，只打出语句 |  |
| sqlite/SQLiteTest.java#testDDL | 需要转化 | 已核对 | tests/exec_test.bsl；按实体建表、删表 | `` CREATE TABLE IF NOT EXISTS \ `` |
| sqlite/SQLiteTest.java#testDDL2 | 需要转化 | 已核对 | tests/java_fork_test.bsl keys | `` CREATE TABLE IF NOT EXISTS \ `` |
| testmysql8/MyTest.java#testaa | 需要转化 | 已核对 | tests/sync_test.bsl；没有断言，只是同步三张表 |  |

### 取 SQL 和参数、内部对象（`sql.context`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| EntityQueryAggregateTest1.java#test1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test3 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test4 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test5 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test6 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test7 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test8 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest1.java#test9 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test3 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test4 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test5 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test6 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test7 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test8 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test9 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t LEFT JOIN `t_topic` t1 ON t.`id` = t1.`id… `` |
| EntityQueryAggregateTest3.java#test10 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT SUM(t.`stars`) FROM `t_topic` t `` |
| EntityQueryAggregateTest4.java#test1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test3 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test4 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test5 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test6 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test7 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test8 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest4.java#test9 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest7.java#test1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `value3` FROM… `` |
| EntityQueryAggregateTest7.java#test2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `value3` FROM… `` |
| EntityQueryAggregateTest7.java#test3 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test4 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test5 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test6 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test7 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test8 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test9 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| EntityQueryAggregateTest7.java#test10 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT DISTINCT t.`id` AS `value1`,t.`stars` AS `value2`,t.`create_time` AS `val… `` |
| GenericTest2.java#SqlRangeTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#base64Test | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#aesTest2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#easyEncryptionTest | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#easyEncryptionTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#behavior | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#executeMethodBehaviorTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#linkedCaseInsensitiveMapTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#createTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#nameConversionTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest7 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest4 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest5 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest6 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest8 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentTest10 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#sm4StandardVectorTest | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentSm4Test | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#StringCharSegmentSm4Test1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#EnumValueTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#EnumValueTest2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#check | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#test1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#testLinkedCaseInsensitiveMap1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericTest2.java#testAgroalGetUrl | 不合适 | 不移植 | 空的测试 |  |
| GenericWithDatabaseTest.java#repeatApply1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericWithDatabaseTest.java#testPrintSQL1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericWithDatabaseTest.java#testPrintSQL2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericWithDatabaseTest.java#testQueryLockClonePropagation | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| GenericWithDatabaseTest.java#testQueryLockExtendFromPropagation | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| InjectTest.java#injectTest1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| InjectTest.java#injectTest2 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| InjectTest.java#injectTest3 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| InsertTest1.java#testColumnConfigure | 不合适 | 不移植 | 空的测试 |  |
| QueryTest17.java#testNopQuery | 不合适 | 不移植 | 空的测试 |  |
| QueryTest18.java#test8 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| QueryTest18.java#testPartition1 | 不合适 | 不移植 | 空的测试 |  |
| QueryTest23.java#testJoin4 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| QueryTest25.java#test11a1 | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 | `` SELECT `id`,`stars`,`title`,`create_time` FROM `t_topic` WHERE `id` IN (?) `` |
| QueryTest25.java#topicIntegerTest | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| SkipTest.java#testEasyQueryConcurrentException | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| doc/DocTest.java#testDoc3x | 不合适 | 不移植 | 空的测试 |  |
| mysql8/M8Save2Test.java#testInsert | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |
| mysql8/M8SaveTest.java#testInsert | 不合适 | 不移植 | 测的是 Java 版的内部对象（表达式上下文、服务容器、反射、代理类），不是 ORM 的行为 |  |

### 换表名（asTable）（`table.rename`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| InsertTest1.java#testColumnConfigure2 | 需要转化 | 已核对 | tests/columns_test.bsl；写入时套表达式：sql_convert | `` INSERT INTO `xxx` (`id`,`stars`) VALUES (?,ifnull(`stars`,0)+?) `` |
| QueryTest.java#query24 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围；from(E).as_table | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query25 | 可移植 | 已核对 | tests/java_query_test.bsl 按主键和范围；from(E).as_table | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`title… `` |
| QueryTest.java#query81 | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest | `` SELECT COUNT(*) FROM (SELECT DISTINCT t.`id`,t.`create_time`,t.`update_time`,t.`… `` |
| QueryTest14.java#testDynamicTable | 可移植 | 已核对 | tests/java_query_test.bsl query_test_rest；as_table | `` SELECT * FROM `multi_hot` WHERE CAST(`col8` AS DATETIME) > ? AND CAST(`col9` AS … `` |
| QueryTest19.java#mapInsert | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query / sql_exec | `` INSERT INTO `xxxxx` (`id`,`stars`) VALUES (?,?) `` |
| QueryTest19.java#mapUpdate | 不合适 | 不移植 | 按字符串拼表名、列名：用 sql_query / sql_exec | `` UPDATE `xxxxx` SET `stars` = ? WHERE `id` = ? `` |
| QueryTest27.java#testAAA2 | 可移植 | 已核对 | tests/tables_test.bsl；导航到的表也换：db.with_table(E, …) | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest27.java#testAAA4 | 可移植 | 已核对 | tests/tables_test.bsl；导航到的表也换：db.with_table(E, …) | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest27.java#testAAA42 | 可移植 | 已核对 | tests/tables_test.bsl；导航到的表也换：db.with_table(E, …) | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest27.java#testAAA43 | 可移植 | 已核对 | tests/tables_test.bsl；导航到的表也换：db.with_table(E, …) | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest27.java#testAAA45 | 可移植 | 已核对 | tests/tables_test.bsl；导航到的表也换：db.with_table(E, …) | `` SELECT t.`id`,t.`create_time`,t.`username`,t.`phone`,t.`id_card`,t.`address` FRO… `` |
| QueryTest28.java#testQueryMap2 | 不合适 | 不移植 | 按字符串的列名拼查询：用 sql_query / table() 的白名单 | `` SELECT `id` FROM `t_topic` WHERE `id` = ? `` |
| QueryTest4.java#queryFirstSingle | 可移植 | 已核对 | tests/java_query_test.bsl query_test4 | `` SELECT `id`,`create_time`,`username`,`phone`,`id_card`,`address` FROM `easy-quer… `` |
| QueryTest5.java#joinTestx1 | 可移植 | 已核对 | tests/java_query_test.bsl ten_tables：十张表自连接 | `` SELECT t.`title`,t.`content`,t.`url`,t.`star`,t.`publish_time`,t.`score`,t.`stat… `` |
| UpdateTest.java#updateTest26 | 不合适 | 不移植 | 加密放在程序里做（AES-256-GCM，column.encryption），不拼库里的 AES_ENCRYPT | `` SELECT `id`,`username`,AES_DECRYPT(from_base64(`phone`),?) AS `phone`,`id_card`,… `` |
| UpdateTest.java#updateTest26_1 | 不合适 | 不移植 | 加密放在程序里做（AES-256-GCM，column.encryption），不拼库里的 AES_ENCRYPT | `` SELECT `id`,`username`,AES_DECRYPT(from_base64(`phone`),?) AS `phone`,`id_card`,… `` |
| UpdateTest.java#mapUpdateTest1 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL | `` UPDATE `aaa` SET `name` = ? WHERE `id` = ? `` |
| UpdateTest.java#testColumnConfigure2 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL | `` UPDATE `xxxxx` SET `stars` = ifnull(`stars`,0)+? WHERE `id` = ? `` |
| UpdateTest.java#testColumnConfigure3 | 不合适 | 不移植 | 列名和类型都不知道的 Map：实体是编译期定的，写错列名是编译错误；真要动态的写原生 SQL | `` UPDATE `xxxxx` SET `id` = ?,`stars` = ? WHERE `id` = ? `` |
| fork/live/TableNameMappingLiveTest.java#includeAndImplicitSubqueryReadArchiveTables | 可移植 | 已核对 | tests/java_tail_test.bsl archive；db.with_table(E, …) 的会话 |  |
| fork/mapping/TableNameMappingSqlTest.java#mainTableJoinAndSubqueriesFollowTheMapping | 可移植 | 已核对 | tests/tables_test.bsl tables_case；换表名挂在会话上（with_table 给新会话），不是线程上的作用域 | `` SELECT t.`id` AS `value1`,(SELECT COUNT(*) FROM `t_fork_post_archive` t3 WHERE t… `` |
| fork/mapping/TableNameMappingSqlTest.java#onlyMappedEntitiesChange | 可移植 | 已核对 | tests/tables_test.bsl tables_case；换表名挂在会话上（with_table 给新会话），不是线程上的作用域 | `` SELECT t.`id`,t.`name`,t.`age`,t.`company_id`,t.`attrs`,t.`created_at` FROM `t_f… `` |
| fork/mapping/TableNameMappingSqlTest.java#explicitAsTableWins | 可移植 | 已核对 | tests/tables_test.bsl tables_case；换表名挂在会话上（with_table 给新会话），不是线程上的作用域 | `` SELECT `id`,`name`,`age`,`company_id`,`attrs`,`created_at` FROM `t_fork_user_202… `` |
| fork/mapping/TableNameMappingSqlTest.java#scopesNestAndRestore | 可移植 | 已核对 | tests/tables_test.bsl tables_case；换表名挂在会话上（with_table 给新会话），不是线程上的作用域 | `` SELECT t.`id`,t.`name`,t.`age`,t.`company_id`,t.`attrs`,t.`created_at` FROM `t_f… `` |
| fork/mapping/TableNameMappingSqlTest.java#mappedTableNameIsReadable | 不合适 | 不移植 | 换成什么是调用方自己给的，不用再读回来 |  |
| fork/mapping/TableNameMappingSqlTest.java#emptyMappingChangesNothing | 可移植 | 已核对 | tests/tables_test.bsl tables_case；换表名挂在会话上（with_table 给新会话），不是线程上的作用域 | `` SELECT `id`,`name`,`age`,`company_id`,`attrs`,`created_at` FROM `t_fork_user` `` |

### 换 schema（asSchema）（`table.schema`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| DeleteTest.java#deletex2 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；表名写在会话上或者 as_table；这里只看用的是换了的那张 | `` UPDATE `asv`.`t_blog` xx SET xx.`deleted` = ? WHERE xx.`deleted` = ? AND xx.`id`… `` |
| GenericWithDatabaseTest.java#deleteTest15 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` DELETE FROM `xxx`.`query_large_column_testaaa` WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#deleteTest16 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` DELETE FROM `xxx`.`query_large_column_testaaa` WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest19 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` UPDATE `xxx`.`abc` SET `content` = ? WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest20 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run | `` UPDATE `xcv`.`query_large_column_testabc` SET `content` = ? WHERE `id` = ? `` |
| GenericWithDatabaseTest.java#queryLargeColumnTest21 | 不合适 | 不移植 | 表名写成空的：不换就不写 |  |
| GenericWithDatabaseTest.java#queryLargeColumnTest22 | 需要转化 | 已核对 | tests/java_query_test.bsl writes_elsewhere；写到别的表、别的 schema：db.with_table(E, …)；先看语句用 dry_run |  |
| InsertTest.java#insertTest3 | 需要转化 | 已核对 | tests/tables_test.bsl；表名、schema 写在会话上（as_table / in_schema） | `` INSERT INTO `xxx`.`aaa` (`stars`,`title`,`create_time`) VALUES (?,?,?) `` |
| InsertTest.java#insertTest5 | 需要转化 | 已核对 | tests/tables_test.bsl；表名、schema 写在会话上（as_table / in_schema） | `` INSERT INTO `xxx`.`t_topic_autoaaa` (`stars`,`title`,`create_time`) VALUES (?,?,… `` |
| InsertTest.java#insertTest6 | 需要转化 | 已核对 | tests/exec_test.bsl 拦截器；按名字开关拦截器 | `` INSERT INTO `xxx`.`t_topic_autoaaa` (`stars`,`create_time`) VALUES (?,?) `` |
| InsertTest.java#insertTest7 | 需要转化 | 已核对 | tests/exec_test.bsl 拦截器；按名字开关拦截器 | `` INSERT INTO `xxx`.`t_topic_autoaaa` (`stars`,`title`,`create_time`) VALUES (?,?,… `` |
| InsertTest.java#insertTest8 | 需要转化 | 已核对 | tests/exec_test.bsl 拦截器；按名字开关拦截器 | `` INSERT INTO `xxx`.`t_topic_autoaaa` (`stars`,`create_time`) VALUES (?,?) `` |
| InsertTest.java#insertTest8_1 | 需要转化 | 已核对 | tests/exec_test.bsl 拦截器；按名字开关拦截器 | `` INSERT IGNORE INTO `xxx`.`t_topic_autoaaa` (`stars`,`create_time`) VALUES (?,?) `` |
| InsertTest.java#insertTest9 | 需要转化 | 已核对 | tests/java_query_test.bsl inserts |  |
| InsertTest.java#insertEmpty | 需要转化 | 已核对 | tests/java_query_test.bsl inserts |  |
| UpdateTest.java#updateTest16 | 需要转化 | 已核对 | tests/java_query_test.bsl updates_matching；没给行就是 0 行；开关拦截器、换表名见别的用例 |  |
| UpdateTest1.java#testUpdate1 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `_abc`.`t_topic_abc` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest1.java#testUpdate1_1 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `_abc`.`t_topic_abc` SET `title` = ? WHERE `id` = ? `` |
| UpdateTest1.java#testUpdate1_2 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes；tests/java_query_test.bsl updates 的 updateTest3 | `` UPDATE `_abc`.`t_topic_abc` SET `title` = CAST(`stars` AS CHAR) WHERE `id` = ? `` |
| UpdateTest1.java#testUpdate1_3 | 不合适 | 不移植 | 不同类型的列直接赋过去是编译错误，要写明怎么转 | `` UPDATE `_abc`.`t_topic_abc` SET `title` = `stars` WHERE `id` = ? `` |
| UpdateTest1.java#testUpdate2 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `_abc`.`t_topic_abc` SET `stars` = ?,`title` = ?,`create_time` = ? WHERE … `` |
| UpdateTest1.java#testUpdate3 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `_abc`.`t_topic_abc` SET `title` = ?,`stars` = ? WHERE `id` = ? AND `star… `` |
| UpdateTest1.java#testUpdate4 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `_abc`.`t_blog_abc` SET `is_top` = (NOT (`is_top`)) WHERE `deleted` = ? A… `` |
| UpdateTest1.java#testUpdate5 | 需要转化 | 已核对 | tests/java_query_test.bsl deletes | `` UPDATE `_abc`.`t_blog_abc` SET `title` = (CASE WHEN `title` = ? THEN ? ELSE ? EN… `` |
| pgsql/InsertTest.java#insertTest1 | 需要转化 | 已核对 | tests/exec_test.bsl case_16；on_conflict 的 ignore、merge、按哪几列 | `` INSERT INTO \ `` |

### 跨库链接（asTableLink）（`table.link`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| EntityQueryAggregateTest2.java#test1 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test2 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test3 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test4 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test5 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test6 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test7 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test8 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| EntityQueryAggregateTest2.java#test9 | 需要转化 | 已核对 | tests/java_joins_test.bsl join2 … join10 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN `t_… `` |
| InsertTest.java#insertTableLinkTest1 | 需要转化 | 已核对 | tests/tables_test.bsl；table_link | `` INSERT INTO 1`t_topic_auto` (`stars`,`title`,`create_time`) VALUES (?,?,?) ON DU… `` |
| QueryTest14.java#test2 | 不合适 | 不移植 | 换成 Oracle 的方言看 SQL | `` SELECT rt.* FROM (SELECT t.\ `` |
| QueryTest14.java#test3 | 需要转化 | 已核对 | tests/java_bank_test.bsl by_relation；按 EXISTS 删 | `` UPDATE \ `` |
| QueryTest3.java#query124_1 | 不合适 | 不移植 | 借表名的改写塞进 LATERAL：我们没有这种拼法 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t LEFT JOIN lat… `` |

### search 扩展（`search`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| search/EasySearchBaseCommonTests.java#testEmpty | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testCommon | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testCommon2 | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testDefaultSort | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testComplexJoinConditions | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testMultiFieldSortOverride | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testNullValueHandling | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseCommonTests.java#testMultiSourceCondition | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出要筛的列；排序写 sort |  |
| search/EasySearchBaseOpExtraTests.java#testOperator_lt_boundary | 需要转化 | 已核对 | tests/java_search_test.bsl operators |  |
| search/EasySearchBaseOpExtraTests.java#testOperator_roc_zero_range | 需要转化 | 已核对 | tests/java_search_test.bsl operators |  |
| search/EasySearchBaseOpExtraTests.java#testOperator_in_empty | 不合适 | 不移植 | 参数是文字的键值对，没有 null |  |
| search/EasySearchBaseOpExtraTests.java#testOperator_lk_emptyPattern | 需要转化 | 已核对 | tests/java_search_test.bsl operators |  |
| search/EasySearchBaseOpExtraTests.java#testOperator_gt_maxValue | 需要转化 | 已核对 | tests/java_search_test.bsl operators |  |
| search/EasySearchBaseOpExtraTests.java#testInvalidOperator | 需要转化 | 已核对 | tests/java_search_test.bsl together；不认的比法、读不成那种类型的值都报错 |  |
| search/EasySearchBaseOpExtraTests.java#testNullFieldName | 不合适 | 不移植 | 参数是文字的键值对，没有 null |  |
| search/EasySearchBaseOpExtraTests.java#testTypeMismatch | 需要转化 | 已核对 | tests/java_search_test.bsl together；不认的比法、读不成那种类型的值都报错 |  |
| search/EasySearchBaseOpExtraTests.java#testMultiCondition | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出两边的列再 table() |  |
| search/EasySearchBaseOpExtraTests.java#testCrossTableCondition | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出两边的列再 table() |  |
| search/EasySearchBaseOpExtraTests.java#testThreeConditionCombination | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出两边的列再 table() |  |
| search/EasySearchBaseOpExtraTests.java#testEmptyResult | 需要转化 | 已核对 | tests/java_search_test.bsl operators |  |
| search/EasySearchBaseOpExtraTests.java#testNullValueHandling | 需要转化 | 已核对 | tests/java_search_test.bsl together；连了表的先 select 出两边的列再 table() |  |
| search/EasySearchBaseOpExtraTests.java#testLargeResultSet | 需要转化 | 已核对 | tests/java_search_test.bsl operators |  |
| search/EasySearchBaseOpTests.java#testOperator_lml | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_in | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_lmr | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_roc | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_inn | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_lt | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_eq | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_gt | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nlml | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_rc | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nlmr | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_ne | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_le | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_ni | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_ro | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_ge | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nl | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_lk | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_rco | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nrco | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nro | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nroc | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |
| search/EasySearchBaseOpTests.java#testOperator_nrc | 需要转化 | 已核对 | tests/java_search_test.bsl operators；同样的数据、同样的参数，条数一样 |  |

### 分库分表（`sharding`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| ShardingTest.java#test111 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| ShardingTest.java#sharding1 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding2 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding3 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding4 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding5 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding6 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding7 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding8 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding9 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding10 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding11 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding12 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding18 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding19 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding20 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding21 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding26 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding27 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding28 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding29 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding30 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding31 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding32 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding33 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding34 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding35 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding36 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding37 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding38 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding39 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`id`,t.`stars`,t.`title`,t.`create_time` FROM `t_topic` t WHERE t.`id` … `` |
| ShardingTest.java#sharding40 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding41 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding42 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding43 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding44 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding45 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#sharding46 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`id`,t.`stars`,t.`title`,(SELECT COUNT(t1.`id`) FROM `t_topic_sharding_… `` |
| ShardingTest.java#sharding47 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`id`,t.`stars`,t.`title`,(SELECT COUNT(t1.`id`) FROM `t_topic_sharding_… `` |
| ShardingTest.java#shardingTest48 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| ShardingTest.java#shardingTest49 | 不合适 | 不移植 | Java 版的内部对象（表达式上下文、服务容器、反射），不是 ORM 的行为 |  |
| ShardingTest.java#shardingTest50 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#shardingTest51 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#shardingTest51_1 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 |  |
| ShardingTest.java#shardingTestMap | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`create_time` AS `createTime`,COUNT(t.`id`) AS `idCount` FROM (SELECT *… `` |
| ShardingTest.java#shardingTestMap2 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`create_time` AS `createTime`,COUNT(t.`id`) AS `idCount` FROM (SELECT *… `` |
| ShardingTest.java#shardingTestMap3 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`create_time` AS `createTime`,COUNT(t.`id`) AS `idCount` FROM (SELECT *… `` |
| ShardingTest.java#shardingTestMap1 | 需要转化 | 暂缓 | 分表做了（query.by_mod / by_year / by_month / by_day，tests/shard_test.bsl）；分库（几个库之间路由、归并）还没做，这些用例大多两样混着 | `` SELECT t.`create_time` AS `createTime`,COUNT(t.`id`) AS `idCount` FROM (SELECT *… `` |

### SQL Server 方言（`dialect.mssql`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| mssql/MSSQLMathQueryTest.java#testPropertyMath | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT t.[TestValue] AS [TestValue],ABS(t.[TestValue]) AS [TestAbs],SIGN(t.[Test… `` |
| mssql/MSSQLTest1.java#test1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t2.[code] AS [code],t2.[name] AS [name] FROM (SELECT t.[Code] AS [code],t… `` |
| mssql/MsSQLQueryTest.java#query0 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssql/MsSQLQueryTest.java#query1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssql/MsSQLQueryTest.java#query2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssql/MsSQLQueryTest.java#query3 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssql/MsSQLQueryTest.java#query4 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#query5 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#query6 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#query7 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE (CASE WHEN [Title]… `` |
| mssql/MsSQLQueryTest.java#query8 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE (CASE WHEN [Title]… `` |
| mssql/MsSQLQueryTest.java#query9 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Title] AS [Value1],STRING_AGG(t.[Id], ?) AS [Value2] FROM [MyTopic] t … `` |
| mssql/MsSQLQueryTest.java#query10 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE (SUBSTRING(CONVERT… `` |
| mssql/MsSQLQueryTest.java#query11 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE (SUBSTRING(CONVERT… `` |
| mssql/MsSQLQueryTest.java#update1 | 需要转化 | 暂缓 | 这个方言还没做 | `` UPDATE t SET t.[Title] = ? FROM [MyTopic] t WHERE t.[Id] IS NULL AND EXISTS(SELE… `` |
| mssql/MsSQLQueryTest.java#testLikeConcat1 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Title] LIKE ('%'+… `` |
| mssql/MsSQLQueryTest.java#testLikeConcat2 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Title] LIKE (CAST… `` |
| mssql/MsSQLQueryTest.java#testLikeConcat3 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Title] LIKE ('%'+… `` |
| mssql/MsSQLQueryTest.java#testBigDecimal | 需要转化 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#testBigDecima2 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#testBigDecima4 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#testBatchInsert | 需要转化 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#testFormat | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[CreateTime] AS [Value1],(SUBSTRING(CONVERT(CHAR(8), t.[CreateTime], 11… `` |
| mssql/MsSQLQueryTest.java#concat1 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| mssql/MsSQLQueryTest.java#testMaxColumns | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Column1],[Column2],[Column3] FROM [t_calc] WHERE (SELECT MAX(__col_… `` |
| mssql/MsSQLQueryTest.java#testMaxColumns2 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT t.[Column1] AS [Value1],t.[Column2] AS [Value2],t.[Column3] AS [Value3],(… `` |
| mssql/MsSQLQueryTest.java#testAll | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t WHER… `` |
| mssql/MsSQLQueryTest.java#testAll1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t WHER… `` |
| mssql/MsSQLQueryTest.java#testAll2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t WHER… `` |
| mssql/MsSQLQueryTest.java#testAllGroupJoin | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t LEFT… `` |
| mssql/MsSQLQueryTest.java#testAllGroupJoin2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t LEFT… `` |
| mssql/MsSQLQueryTest.java#testWithNolock1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Uid],t.[Code],t.[Type],t.[BankId],t.[OpenTime] FROM [t_bank_car… `` |
| mssql/MsSQLQueryTest.java#testWithNolock2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t WITH… `` |
| mssql/MsSQLQueryTest.java#testWithIndex | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.[Id],t.[Name],t.[Phone],t.[Age],t.[CreateTime] FROM [t_sys_user] t WITH… `` |
| mssql/MsSQLUpdateJoinTest.java#testUpdateJoin1 | 需要转化 | 暂缓 | 这个方言还没做 | `` UPDATE t SET t.[Type] = t1.[Name] FROM [doc_bank_card] t INNER JOIN [doc_user] t… `` |
| mssql/MsSQLUpdateJoinTest.java#testUpdateJoin2 | 需要转化 | 暂缓 | 这个方言还没做 | `` UPDATE t SET t.[Type] = t1.[Name] FROM [doc_bank_card] t INNER JOIN [doc_bank] t… `` |
| mssql/MsSQLUpdateJoinTest.java#testDeleteJoin1 | 需要转化 | 暂缓 | 这个方言还没做 | `` DELETE t FROM [doc_bank_card] t INNER JOIN [doc_user] t1 ON t1.[Id] = t.[Uid] WH… `` |
| mssql/MsSQLUpdateJoinTest.java#testDeleteJoin2 | 需要转化 | 暂缓 | 这个方言还没做 | `` DELETE t FROM [doc_bank_card] t INNER JOIN [doc_user] t1 ON t1.[Id] = t.[Uid] WH… `` |

### SQL Server 2008（ROW_NUMBER 分页） 方言（`dialect.mssql2008`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query0 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query3 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT [Id],[Stars],[Title],[CreateTime] FROM [MyTopic] WHERE [Id] = ? `` |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query4_1 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query4_2 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query4 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query5_1 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query5 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query5_2 | 可移植 | 暂缓 | 这个方言还没做 | `` WITH rt AS ( SELECT [Id],[Stars],[Title],[CreateTime], ROW_NUMBER() OVER( ORDER … `` |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query5_3 | 可移植 | 暂缓 | 这个方言还没做 | `` WITH rt AS ( SELECT [Id],[Stars],[Title],[CreateTime], ROW_NUMBER() OVER( ORDER … `` |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#query6 | 可移植 | 暂缓 | 这个方言还没做 |  |
| mssqlrownumber/MsSQLRowNumberQueryTest.java#testDraft9 | 需要转化 | 暂缓 | 这个方言还没做 |  |

### 达梦 方言（`dialect.dameng`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| dameng/DamengForUpdateTest.java#testForUpdateSqlAppendInTransaction | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengForUpdateTest.java#testForUpdateWithoutTransactionThrows | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengForUpdateTest.java#testForUpdateJoinNotSupported | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengForUpdateTest.java#testForUpdateDuplicateCallThrows | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengForUpdateTest.java#testForUpdateBlocksConcurrentTransaction | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengForUpdateTest.java#testForUpdateAppliesOnlyOnOuterQueryForExistsAndInSubQuery | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengForUpdateTest.java#testForUpdateDerivedCountAndExistsSqlBehaviorConsistent | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#query0 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| dameng/DamengQueryTest.java#query0_1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| dameng/DamengQueryTest.java#query1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT rt.* FROM(SELECT \ `` |
| dameng/DamengQueryTest.java#query2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT rt1.* FROM (SELECT rt.*, ROWNUM AS \ `` |
| dameng/DamengQueryTest.java#query3 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT rt.* FROM (SELECT \ `` |
| dameng/DamengQueryTest.java#query4 | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#query5 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#query6 | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#query7 | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#testJoin1 | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#test111 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#testDraft9 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#test1 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#testaa | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#query16 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT COUNT(*) FROM (SELECT COUNT(*) AS \ `` |
| dameng/DamengQueryTest.java#query17 | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#queryFormat1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#queryFormat2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#queryFormat3 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#queryFormat4 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#subQueryTest1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testEasyQuery | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#concat1 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#cteViewTree1 | 可移植 | 暂缓 | 这个方言还没做 |  |
| dameng/DamengQueryTest.java#testMaxColumns1 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| dameng/DamengQueryTest.java#testMaxColumns2 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| dameng/DamengQueryTest.java#testMaxColumns3 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| dameng/DamengQueryTest.java#testAll | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testAll1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testAll2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testAllGroupJoin | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testAllGroupJoin2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testQuery | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testQueryAlias | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testQueryAlias2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testQueryAlias3 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testJoining | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testJoining1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/DamengQueryTest.java#testBooleanValue | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT (CASE WHEN (EXISTS(SELECT 1 FROM \ `` |
| dameng/DamengQueryTest.java#testBooleanValue2 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT (CASE WHEN (EXISTS(SELECT 1 FROM \ `` |
| dameng/MathQueryTest.java#testPropertyMath1 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| dameng/UpdateJoinTest.java#testUpdateJoin1 | 需要转化 | 暂缓 | 这个方言还没做 | `` UPDATE \ `` |
| dameng/UpdateJoinTest.java#testUpdateJoin2 | 需要转化 | 暂缓 | 这个方言还没做 | `` UPDATE \ `` |
| dameng/UpdateJoinTest.java#testTopicInsertOrUpdate | 需要转化 | 暂缓 | 这个方言还没做 |  |

### 人大金仓 方言（`dialect.kingbase`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| kingbase/MyKingbaseESTest.java#testaa | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`delet… `` |
| kingbase/MyKingbaseESTest.java#testaa1 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT `id`,`create_time`,`update_time`,`create_by`,`update_by`,`deleted`,`delet… `` |

### DuckDB 方言（`dialect.duckdb`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| duckdb/AllTypeTest.java#testAllType | 需要转化 | 暂缓 | 这个方言还没做 |  |
| duckdb/AllTypeTest.java#testAllType1 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| duckdb/DuckDBMathQueryTest.java#testPropertyMath | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/DuckDBQueryTest.java#testDraft9 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| duckdb/DuckDBQueryTest.java#testDraft9_1 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| duckdb/DuckDBQueryTest.java#datetimeformat1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/DuckDBQueryTest.java#testConcat | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| duckdb/DuckDBQueryTest.java#testConcat2 | 需要转化 | 暂缓 | 这个方言还没做 |  |
| duckdb/DuckDBQueryTest.java#testConcat3 | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| duckdb/DuckDBQueryTest.java#datetimeformat | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/DuckDBQueryTest.java#formatMySQL | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/DuckDBQueryTest.java#readExcel1 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| duckdb/DuckDBQueryTest.java#readExcel2 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/DuckDBQueryTest.java#readExcel3 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/DuckDBQueryTest.java#readExcel4 | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT t.\ `` |
| duckdb/M8Save4Test.java#testToManyToMany1 | 需要转化 | 暂缓 | 这个方言还没做 |  |

### ClickHouse 方言（`dialect.clickhouse`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| click/ClickHouseTest.java#testUpdate1 | 需要转化 | 暂缓 | 这个方言还没做 | `` ALTER TABLE `t_topic` UPDATE `TITLE` = ? WHERE `ID` = ? `` |
| click/ClickHouseTest.java#testUpdate2 | 需要转化 | 暂缓 | 这个方言还没做 | `` ALTER TABLE `t_topic` UPDATE `STARS` = ?,`TITLE` = ?,`CREATE_TIME` = ? WHERE `ID… `` |
| click/ClickHouseTest.java#testDelete1 | 需要转化 | 暂缓 | 这个方言还没做 | `` ALTER TABLE `t_topic` DELETE WHERE `ID` = ? `` |
| click/ClickHouseTest.java#testDelete2 | 需要转化 | 暂缓 | 这个方言还没做 | `` ALTER TABLE `t_topic` DELETE WHERE `ID` = ? `` |

### HANA 方言（`dialect.hana`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| fork/dialect/HanaSqlTest.java#pagingUsesLimitOffset | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT \ `` |
| fork/dialect/HanaSqlTest.java#existsSubqueryHasNoLimit | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT  `` |
| fork/dialect/HanaSqlTest.java#functions | 需要转化 | 暂缓 | 这个方言还没做 | `` SELECT ((t.\ `` |
| fork/dialect/HanaSqlTest.java#upsertIsMerge | 可移植 | 暂缓 | 这个方言还没做 | `` MERGE INTO \ `` |
| fork/dialect/HanaSqlTest.java#joinedUpdateIsMergeAndJoinedDeleteIsExists | 需要转化 | 暂缓 | 这个方言还没做 | `` MERGE INTO \ `` |
| fork/dialect/HanaSqlTest.java#dateFormatTranslation | 可移植 | 暂缓 | 这个方言还没做 | `` SELECT  `` |
| fork/dialect/HanaTextSqlTest.java#containsAndFuzzy | 可移植 | 暂缓 | 这个方言还没做 |  |
| fork/dialect/HanaTextSqlTest.java#wrongDialectAndBadThreshold | 可移植 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#pagingImplicitJoinAndSubquery | 可移植 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#likeEscapesWildcards | 可移植 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#stringAndNullFunctions | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#dateFunctions | 可移植 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#aggregatesAndBooleanProjection | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#mergeUpsert | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#joinedUpdateAndDelete | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaDialectLiveTest.java#plainCrudAndForUpdate | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaKeysAndTypesLiveTest.java#generatedKeyIsFilledBack | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaKeysAndTypesLiveTest.java#generatedKeysForBatch | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaKeysAndTypesLiveTest.java#localDateTimeSurvivesDstGapOfJvmZone | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaKeysAndTypesLiveTest.java#localDateTimeRoundTrip | 需要转化 | 暂缓 | 这个方言还没做 |  |
| fork/live/HanaTextLiveTest.java#containsFuzzyAndScore | 需要转化 | 暂缓 | 这个方言还没做 | `` CREATE COLUMN TABLE \ `` |

### H2 方言（`dialect.h2`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| h2/BasicTypeTest.java#booleanTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t LIMIT 1 `` |
| h2/BasicTypeTest.java#booleanTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.enable FROM t_all_type t WHERE t.enable = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#booleanTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.enable_basic FROM t_all_type t WHERE t.enable_basic = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#doubleTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#doubleTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_double FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#doubleTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_double_basic FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#floatTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#floatTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_float FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#floatTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_float_basic FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#intTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#intTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_integer FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#intTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_integer_basic FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#longTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#longTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_long FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#longTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_long_basic FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#shortTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#shortTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_short FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#shortTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_short_basic FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#localDateTimeTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#localDateTimeTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.time_local_date_time FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#localDateTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#localDateTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.time_local_date FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#localTimeTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#localTimeTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.time_local_time FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#timeTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#timeTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.only_time FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#byteTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT ? FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#byteTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_byte FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/BasicTypeTest.java#byteTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.number_byte_basic FROM t_all_type t WHERE t.id = ? LIMIT 1 `` |
| h2/H2DocTest.java#selectProxyTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.uid,t.code,t.type,t1.name AS user_name,t2.name AS bank_name FROM d… `` |
| h2/H2DocTest.java#selectProxyTest1_1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.code FROM doc_bank_card t WHERE t.type = ? `` |
| h2/H2DocTest.java#selectProxyTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.uid,t.code,t.type,t1.name AS user_name,t2.name AS bank_name FROM d… `` |
| h2/H2DocTest.java#selectProxyTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.name,t.phone,t.age,(SELECT COUNT(*) FROM doc_bank_card t1 WHERE t1… `` |
| h2/H2DocTest.java#selectProxyTest4 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.name,t.phone,t.age,(SELECT COUNT(*) FROM doc_bank_card t1 WHERE t1… `` |
| h2/H2DocTest.java#selectProxyTest5 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.name,t.phone,t.age,IFNULL(t.age,1) AS card_count FROM doc_user t W… `` |
| h2/H2DocTest.java#selectClassTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.uid,t.code,t.type,t1.name AS user_name,t2.name AS bank_name FROM d… `` |
| h2/H2DocTest.java#selectClassTest2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.uid,t.code,t.type,t1.name AS user_name,t2.name AS bank_name FROM d… `` |
| h2/H2DocTest.java#selectClassTest3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.name,t.phone,t.age,(SELECT COUNT(*) FROM doc_bank_card t1 WHERE t1… `` |
| h2/H2DocTest.java#selectClassTest4 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.name,t.phone,t.age,(SELECT COUNT(*) FROM doc_bank_card t1 WHERE t1… `` |
| h2/H2DocTest.java#selectClassTest5 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.name,t.phone,t.age,IFNULL(t.age,1) AS card_count FROM doc_user t W… `` |
| h2/H2DocTest.java#testToOne | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT id,name,phone,age FROM doc_user WHERE name LIKE ? AND id IS NULL AND id I… `` |
| h2/H2DocTest.java#testToOne1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.uid,t.code,t.type,t.bank_id FROM doc_bank_card t LEFT JOIN doc_use… `` |
| h2/H2ForUpdateTest.java#testForUpdateSqlAppendInTransaction | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2ForUpdateTest.java#testForUpdateWithoutTransactionThrows | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2ForUpdateTest.java#testForUpdateJoinNotSupported | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2ForUpdateTest.java#testForUpdateDuplicateCallThrows | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2ForUpdateTest.java#testForUpdateBlocksConcurrentTransaction | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2ForUpdateTest.java#testForUpdateAppliesOnlyOnOuterQueryForExistsAndInSubQuery | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2ForUpdateTest.java#testForUpdateDerivedCountAndExistsSqlBehaviorConsistent | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2OrderTest.java#test1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2OrderTest.java#test2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryRelationTest.java#tbTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT id,uid,uname,price FROM t_tb_order `` |
| h2/H2QueryTest.java#leftJoin1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin1_1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin2_1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin3 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin3_1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin4 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#leftJoin4_1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#allTypeTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#allTypeTest1_1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#allTypeTest1_2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#allTypeTestSharding1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#allTypeTest1_proxy | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#allTypeTest1_1_proxy | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#allTypeTest1_2_proxy | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/H2QueryTest.java#conditionTest1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` SELECT t.id,t.user_name,t.nickname,t.enable,t.score,t.mobile,t.avatar,t.number,t… `` |
| h2/H2QueryTest.java#testDDL | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` CREATE TABLE IF NOT EXISTS t_topic ( \n `` |
| h2/H2QueryTest.java#testDDL2 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` CREATE TABLE IF NOT EXISTS t_multi_primary ( \n `` |
| h2/H2QueryTest.java#testTableCommentDDL | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` CREATE TABLE IF NOT EXISTS t_h2_table_comment ( \n `` |
| h2/TreeCTETest.java#tree8 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 | `` WITH RECURSIVE as_tree_cte(cte_deep,id,parent_id,name) AS ( (SELECT 0 AS cte_dee… `` |
| h2/v2/H2V2Test.java#testAllType | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |
| h2/v2/H2V2Test.java#testAllType1 | 不合适 | 不移植 | H2 只能跑在 JVM 里，我们没有驱动；测到的能力在别的用例里都有 |  |

### PostgreSQL 专属（`dialect.pg`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| fork/dialect/PgSQLM4SqlTest.java#jsonbEdit | 需要转化 | 已核对 | tests/java_json_test.bsl edits；update_json | `` UPDATE \ `` |
| fork/dialect/PgSQLM4SqlTest.java#arrayAndFullText | 可移植 | 已核对 | postgres/exec_test.bsl 数组列；全文检索固定用 simple 的词典；别的词典自己挂 @query.SqlFn（写在源码里，没有拼配置名的注入） |  |
| fork/live/PgSQLDialectEntryLiveTest.java#containsAndContainedBy | 可移植 | 已核对 | tests/java_json_test.bsl predicates；有没有键写成字段 != null |  |
| fork/live/PgSQLDialectEntryLiveTest.java#keyExistence | 可移植 | 已核对 | tests/java_json_test.bsl predicates；有没有键写成字段 != null |  |
| fork/live/PgSQLDialectEntryLiveTest.java#insideImplicitSubquery | 可移植 | 已核对 | tests/java_json_test.bsl predicates；有没有键写成字段 != null |  |
| fork/live/PgSQLM4LiveTest.java#jsonbEditRoundTrip | 需要转化 | 已核对 | tests/java_json_test.bsl edits | `` CREATE TABLE \ `` |
| fork/live/PgSQLM4LiveTest.java#arrayPredicatesAndFullText | 需要转化 | 已核对 | postgres/exec_test.bsl 数组列；pg.has / has_all / has_any / array_len；全文检索在同一个文件的“PostgreSQL 专属函数” | `` CREATE TABLE \ `` |

### MySQL 专属（`dialect.mysql`）

| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |
|---|---|---|---|---|
| fork/dialect/MySQLJsonSqlTest.java#containsPath | 可移植 | 已核对 | tests/java_json_test.bsl predicates；键在不在：可空的字段 != null | `` SELECT `id`,`name`,`age`,`company_id`,`attrs`,`created_at` FROM `t_fork_user` WH… `` |
| fork/dialect/MySQLJsonSqlTest.java#modificationsChainIntoUpdate | 需要转化 | 已核对 | tests/java_json_test.bsl edits；update_json | `` UPDATE `t_fork_user` SET `attrs` = JSON_REMOVE(JSON_SET(`attrs`,?,?),?,?) WHERE … `` |
| fork/live/MySQLDialectEntryLiveTest.java#jsonContainsWithPath | 可移植 | 已核对 | tests/java_json_test.bsl predicates；三个库都写 .tags.any( |  |
| fork/live/MySQLDialectEntryLiveTest.java#memberOfAndOverlaps | 可移植 | 已核对 | tests/java_json_test.bsl predicates；三个库都写 .tags.any( |  |
| fork/live/MySQLDialectEntryLiveTest.java#insideImplicitSubquery | 可移植 | 已核对 | tests/java_json_test.bsl predicates；三个库都写 .tags.any( |  |
| fork/live/MySQLDialectEntryLiveTest.java#fullTextAgainstAndScore | 可移植 | 已核对 | mysql/exec_test.bsl MySQL 专属函数；my.search / search_rank |  |
| fork/live/MySQLJsonLiveTest.java#pathPredicatesAndUpdates | 需要转化 | 已核对 | tests/java_json_test.bsl edits | `` CREATE TABLE t_fork_user (id VARCHAR(32) PRIMARY KEY, name VARCHAR(100), age INT… `` |
