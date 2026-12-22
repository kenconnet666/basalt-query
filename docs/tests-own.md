# 我们自己新加的测试

由 `tools/java_inventory.py` 生成，不要手改：两份移植清单（[tests.md](tests.md)、[tests-java.md](tests-java.md)）没有指到的测试，118 条（一共 264 条）。
一个测试照着几条 easy-query 的用例写时，名字里写“对照 …”，不算在这里。

## `query/run/crypt.bsl`（1 / 1）

- 加密列：seal / open 来回；附加数据、密钥不对解不开；同一个值每次不一样

## `query/funcs/dates.bsl`（1 / 1）

- 截断：年、季度、月、周（星期一起）、日、时

## `query/model/entity_test.bsl`（4 / 4）

- 读属性
- 元数据：列名、长度、唯一
- 命名规则
- 属性里放函数

## `query/run/intercept.bsl`（1 / 1）

- 开关：按名字关、全关时受保护的还在、之后的 use 再打开、语句的叠在会话上面

## `query/model/meta_test.bsl`（3 / 3）

- 表名、列、主键
- 默认表名：蛇形加 s；没标 @Pk 时 id 是主键
- 关系：名字、种类、列、目标（互相引用）

## `query/funcs/nulls.bsl`（1 / 1）

- same：内存里就是 ==，null 和 null 相等

## `query/model/relations_test.bsl`（1 / 1）

- 读关系

## `query/sql/render_test.bsl`（4 / 11）

- 条件、排序、分页
- 引号字符翻倍、函数映射
- IN 列表的参数
- INSERT 用库里的默认值

## `query/funcs/text.bsl`（1 / 1）

- 内存里的文字函数：按字符取前后几个、不分大小写、正则

## `query/sql/translate_test.bsl`（4 / 7）

- where + orderby + 分页；参数运行时取
- 导航 u.company.name：LEFT JOIN，同一条只连一次
- 不认识的成员是错误
- 编译期翻出的 Plan：param 占位，运行时填参数，渲染的 SQL 和参数同运行时翻译的一样

## `query/run/write_test.bsl`（6 / 7）

- INSERT：@Auto 的字段不写、值按类型钩子转、多行一条语句
- 批量 UPDATE：同一组列合成一条 CASE 主键 WHEN … 的语句，WHERE 主键 IN (…)
- UPDATE：除主键和 @Auto 的都写、按主键定位；多列主键用 AND
- DELETE：按主键；只有主键没有别的字段时 UPDATE 是 nothing_to_update
- UPSERT：ON CONFLICT（ansi）；没有可改的列时 DO NOTHING；MySQL 风格
- 行为属性：@SoftDelete 的实体 delete 变成 UPDATE（deleted = true、版本 + 1），hard_delete 才真删

## `sqlite/diff_test.bsl`（2 / 3）

- 差分：where（含 NULL）、orderby 多键、select 取字段
- 差分：分组聚合

## `sqlite/exec_test.bsl`（18 / 50）

- 端到端：建表、插入、按条件查
- 分页和空值
- LINQ：from where orderby select，参数取外面的变量
- LINQ：take / skip 分页
- LINQ：Date / DateTime / Uuid 字段和参数
- LINQ：日期的年月日、add_days、to_days 翻成 SQL
- LINQ：聚合 collect count / sum / min / max / avg / first，和一列的结果（select p.name）
- LINQ：group … into g（GROUP BY、HAVING、g.key、g.count()、g.sum(|x| => …)）
- 类型钩子：条件里的参数、选出来的字段、可选字段（NULL 是 null）
- 写入：insert_one 返回新主键、update / delete 返回影响的行数、读回来对
- 写入：upsert（没有就插、有就改）和 delete_where（按 LINQ 条件批量删）
- LINQ：where 里调用户的函数（体是一句 return 的内联成 SQL；实参可以是变量）
- 空值也能比的相等：query.nulls 的 same（IS / IS NOT DISTINCT FROM / <=>）
- 按 JSON 数组的元素过滤：o.body.items.any(|i| => …) / count()（json_each / jsonb_array_elements / JSON_TABLE）
- 执行钩子：会话的每条语句报给拦截器的 on_execute（SQL、读了几行、改了几行、出错；stream 读完时报）
- 枚举列：存成员名的文本、读回成员；条件里和 .published / 变量比；库里是不认识的值读时报 bad_value
- 生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）
- 各种类型：小整数、无符号、宽整数（u64 / i128 / u128 / i256 的边界值）、f16 / bf16 / f32 / f80 / f128、distinct、二进制（带 0 字节）建表、写入、读回、当条件

## `sqlite/migrator_test.bsl`（2 / 2）

- 迁移：按版本跑、重跑不重复、改了历史报错
- 迁移：出错的文件整个回滚、没有历史记录

## `sqlite/schema_test.bsl`（6 / 50）

- 主键：find 收单列 / 复合主键，where_key / where_keys（IN、复合主键是 OR、空的不匹配）
- 护栏：max_rows（没写 take 的读超了报错）、hard_delete = .forbid（没有逻辑删除的要显式 hard）
- 按条件写：排序 + take 分批改、删；expect_rows 对不上报错并回滚
- 建表：库里的默认值（db_default）、注释（SQLite 没有注释，不写）
- 外键：create_tables(.{ .foreign_keys = true }) 按 Schema 的先后建表，多对一、一对多写成 FOREIGN KEY；drop_tables 倒着删
- code-first 同步：已有的表补上索引（含建在新列上的）、外键；注释对不上只列出来；从头建的再比没事

## `postgres/dialect_test.bsl`（2 / 2）

- postgres：引号和占位符
- postgres：函数映射

## `postgres/exec_test.bsl`（22 / 49）

- 端到端：建表、插入、LINQ 查（参数 $1 $2）
- 连接池：真 PostgreSQL 连接借出去用、还回来再用
- LINQ：Date / DateTime / Uuid 字段和参数
- LINQ：聚合 collect count / sum / min / max / avg / first，和一列的结果
- LINQ：group … into g（GROUP BY、HAVING、g.key、聚合）
- 类型钩子：参数、字段、单列、可选的 NULL
- 写入：insert_one 返回新主键（RETURNING）、update / delete 返回影响的行数、读回来对
- 写入：upsert（没有就插、有就改）和 delete_where（按 LINQ 条件批量删）
- LINQ：日期的年月日、add_days、to_days 翻成 SQL
- 空值也能比的相等：query.nulls 的 same（IS / IS NOT DISTINCT FROM / <=>）
- 按 JSON 数组的元素过滤：o.body.items.any(|i| => …) / count()（json_each / jsonb_array_elements / JSON_TABLE）
- 枚举列：存成员名的文本、读回成员；条件里和 .published / 变量比；库里是不认识的值读时报 bad_value
- 生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）
- 各种类型：小整数、无符号、宽整数（u64 / i128 / u128 / i256 的边界值）、f16 / bf16 / f32 / f80 / f128、distinct、二进制（带 0 字节）建表、写入、读回、当条件
- 拼文字（join_text）：组里、关系上；分隔符带单引号
- 挂成树、全部下级 / 上级（递归 CTE）
- 任意条件的关系（many_on / one_on）：路径左匹配的下级、上一级
- 数学函数：#sqrt / #floor / #ceil / #round / #trunc / #pow / #log / #log2 / #log10 / #atan2
- 建表：库里的默认值（db_default）、表和列的注释
- 外键：create_tables(.{ .foreign_keys = true })、引用不存在的行报错、drop_tables 倒着删
- code-first 同步：建表、再比没事；改名 RENAME、可空的新列 ADD；类型变了、库里多的列只列出来
- code-first 同步：已有的表补上索引（含建在新列上的）、外键；注释对不上只列出来；从头建的再比没事

## `postgres/migrator_test.bsl`（2 / 2）

- 迁移：按版本跑、重跑不重复、改了历史报错
- 迁移：出错的文件整个回滚、没有历史记录

## `mysql/dialect_test.bsl`（2 / 2）

- mysql：引号和占位符
- mysql：函数映射

## `mysql/exec_test.bsl`（21 / 48）

- 端到端：建表、插入、LINQ 查（参数 ?）
- LINQ：Date / DateTime / Uuid 字段和参数
- LINQ：聚合 collect count / sum / min / max / avg / first，和一列的结果
- LINQ：group … into g（GROUP BY、HAVING、g.key、聚合）
- 类型钩子：参数、字段、单列、可选的 NULL
- 写入：insert_one 返回新主键（LAST_INSERT_ID）、update / delete 返回影响的行数、读回来对
- 写入：upsert（没有就插、有就改）和 delete_where（按 LINQ 条件批量删）
- LINQ：日期的年月日、add_days、to_days 翻成 SQL
- 空值也能比的相等：query.nulls 的 same（IS / IS NOT DISTINCT FROM / <=>）
- 按 JSON 数组的元素过滤：o.body.items.any(|i| => …) / count()（json_each / jsonb_array_elements / JSON_TABLE）
- 枚举列：存成员名的文本、读回成员；条件里和 .published / 变量比；库里是不认识的值读时报 bad_value
- 生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）
- 各种类型：小整数、无符号、宽整数（u64 / i128 / u128 / i256 的边界值）、f16 / bf16 / f32 / f80 / f128、distinct、二进制（带 0 字节）建表、写入、读回、当条件
- 拼文字（join_text）：组里、关系上；分隔符带单引号
- 挂成树、全部下级 / 上级（递归 CTE）
- 任意条件的关系（many_on / one_on）：路径左匹配的下级、上一级
- 数学函数：#sqrt / #floor / #ceil / #round / #trunc / #pow / #log / #log2 / #log10 / #atan2
- 建表：库里的默认值（db_default）、表和列的注释
- 外键：create_tables(.{ .foreign_keys = true })、引用不存在的行报错、drop_tables 倒着删
- code-first 同步：建表、再比没事；改名 RENAME、可空的新列 ADD；类型变了、库里多的列只列出来
- code-first 同步：已有的表补上索引（含建在新列上的）、外键；注释对不上只列出来；从头建的再比没事

## `mysql/migrator_test.bsl`（2 / 2）

- 迁移：按版本跑、重跑不重复、改了历史报错
- 迁移：DDL 不能回滚：出错的文件留下 success = false，下次 plan 报 failed_before

## `migrate/dir_test.bsl`（2 / 2）

- 读目录：方言覆盖盖掉通用、别的方言和不是迁移的文件跳过
- 同一个版本两份通用的：duplicate_version

## `migrate/files_test.bsl`（3 / 3）

- 文件名：版本、描述、方言、可重复
- 只挑本方言的覆盖版本
- 校验和：换行不影响、内容变了就变

## `migrate/plan_test.bsl`（4 / 4）

- 没跑过的按版本数值升序（V2 在 V10 前）
- 只跑新的；校验和对不上、缺文件、失败过的都报错
- 后补的低版本：默认报错，out_of_order 才跑
- 可重复的：内容变了才重跑，排在版本后面

## `migrate/split_test.bsl`（3 / 3）

- 按 ; 拆；去首尾空白；末尾没有 ; 也算一条
- 字符串、反引号、注释里的 ; 不拆
- 只有注释和空白的片段不要
