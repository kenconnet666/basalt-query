# 我们自己新加的测试

由 `tools/java_inventory.py` 生成，不要手改：两份移植清单（[tests.md](tests.md)、[tests-java.md](tests-java.md)）没有指到的测试，46 条（一共 117 条）。
一个测试照着几条 easy-query 的用例写时，名字里写“对照 …”，不算在这里。

## `sqlite/diff_test.bsl`（2 / 3）

- 差分：where（含 NULL）、order_by 多键、select 取字段
- 差分：分组聚合

## `sqlite/exec_test.bsl`（10 / 29）

- 端到端：建表、插入、按条件查
- 分页和空值
- 查询：where、order_by、select，参数取外面的变量
- LINQ：take / skip 分页
- 查询：group_by（GROUP BY、HAVING、g.key、g.count()、g.sum(|x| => …)）
- 类型钩子：条件里的参数、选出来的字段、可选字段（NULL 是 null）
- 写入：insert_one 返回新主键、update / delete 返回影响的行数、读回来对
- 写入：upsert（没有就插、有就改）和 delete_where（按 LINQ 条件批量删）
- LINQ：where 里调用户的函数（体是一句 return 的内联成 SQL；实参可以是变量）
- 执行钩子：会话的每条语句报给拦截器的 on_execute（SQL、读了几行、改了几行、出错；stream 读完时报）

## `sqlite/migrator_test.bsl`（2 / 2）

- 迁移：按版本跑、重跑不重复、改了历史报错
- 迁移：出错的文件整个回滚、没有历史记录

## `sqlite/schema_test.bsl`（5 / 50）

- 主键：find 收单列 / 复合主键，where_key / where_keys（IN、复合主键是 OR、空的不匹配）
- 护栏：max_rows（没写 take 的读超了报错）、hard_delete = .forbid（没有逻辑删除的要显式 hard）
- 按条件写：排序 + take 分批改、删；expect_rows 对不上报错并回滚
- 建表：库里的默认值（db_default）、注释（SQLite 没有注释，不写）
- 外键：create_tables(.{ .foreign_keys = true }) 按 Schema 的先后建表，多对一、一对多写成 FOREIGN KEY；drop_tables 倒着删

## `postgres/dialect_test.bsl`（2 / 2）

- postgres：引号和占位符
- postgres：函数映射

## `postgres/exec_test.bsl`（4 / 6）

- 端到端：建表、插入、LINQ 查（参数 $1 $2）
- 连接池：真 PostgreSQL 连接借出去用、还回来再用
- 写入：insert_one 返回新主键（RETURNING）、update / delete 返回影响的行数、读回来对
- 数组列：各种元素往返、NULL 和引号、has / has_all / has_any / array_len、改、同步没有差异

## `postgres/migrator_test.bsl`（2 / 2）

- 迁移：按版本跑、重跑不重复、改了历史报错
- 迁移：出错的文件整个回滚、没有历史记录

## `mysql/dialect_test.bsl`（2 / 2）

- mysql：引号和占位符
- mysql：函数映射

## `mysql/exec_test.bsl`（3 / 4）

- 端到端：建表、插入、LINQ 查（参数 ?）
- 写入：insert_one 返回新主键（LAST_INSERT_ID）、update / delete 返回影响的行数、读回来对
- 生成列（库里算、写的时候不写）、表达式索引、部分索引（MySQL 没有：建表报错、什么都不建）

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
