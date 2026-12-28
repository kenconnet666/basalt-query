# 交接（2026-12-21）：查询 / ORM / 驱动这条线

目标（用户定的、还在进行）：多工作树分支写代码，直到完成语言完善的主线、LINQ（已改成链式查询）、驱动、ORM。
做到哪了只记在 [plan.md](plan.md)（ORM）、[tests.md](tests.md)（easy-query-ts 的移植清单，脚本生成）和 basalt 的 `docs/plan.md`（语言）。

## 仓库和工作树

| 目录 | 是什么 | 分支 |
|---|---|---|
| `C:\code\basalt` | 语言主检出（用户的检出，也是 CLion 的 `basalt lsp` / MCP 的来源） | master |
| `C:\code\basalt-linq` | 改编译器的工作树，做完 `git merge --ff-only` 进 master | ports/linq |
| `C:\code\basalt-sql-drive` | 驱动（sql 契约、sqlite / postgres / mysql） | master |
| `C:\code\basalt-query` | ORM（query、migrate、sqlite、postgres、mysql、cli 几个包） | master |
| `C:\Users\lionheart\IdeaProjects\easy-query-ts` | 对照的参考（测试在 packages/test） | — |

真库容器在 WSL：`bsl-pg` 127.0.0.1:55432、`bsl-mysql` 53306（用户、密码、库都是 basalt）；连不上时 pg / mysql 的测试自己跳过。
2026-12-27 清磁盘时用户让把 WSL 里的 Docker 整个清空了，这两个容器和镜像都没了：要跑真库测试先重新拉 `postgres:latest`、`mysql:lts` 建起来。

## 推送的顺序和全量

相关测试过了就合 master 推送，**basalt 先推，再推驱动，再推 ORM**。推完 basalt 在主检出重编：
`powershell -NoProfile -Command "Remove-Item Env:BASALT_TOOLCHAIN_DIR -ErrorAction SilentlyContinue; .\build.ps1"`（在 `C:\code\basalt`），再让用户在 CLion 点 ↻。

编编译器：`cd C:\code\basalt-linq; .\tools\dev\fast.ps1 -Name b3`（出 `build/win-debug/basalt-b3.exe`，3 秒）；全量前拷成 `basalt-t2.exe` 再跑（b3 可以接着改）。
全量（放后台，约 40 分钟）：

    T=/c/code/basalt-linq/build/win-debug/basalt-t2.exe
    $T test-cases;  $T check selfhost --deny-warnings [--target=aarch64-macos|aarch64-linux|x86_64-linux]（四个都要 0 个 error[ / warning[）
    $T test selfhost/front; $T test selfhost/ide; $T test selfhost/syntax;  改了 std 加 check std、test std/core
    cd basalt-sql-drive: test sql / sqlite / postgres / mysql（改了驱动时）
    cd basalt-query: fmt query sqlite postgres mysql；check 各包 --deny-warnings；test query sqlite postgres mysql migrate

不要 fmt `tests/cases`（按行号核对输出）。移植清单改 `tests/parity.jsonc`（键是 `文件::it 的名字`），再 `python -I tools/tests_inventory.py` 生成 tests.md，不手改。

## 这一段做完的（都推了）

- 关系：任意条件（`many_on` / `one_on`）、`required`（INNER JOIN、不可空）、关系的定义检查（主键、直达关系的每段和终点）、
  嵌套投影认非主键的 `from`（连回父表）、`fill_many` / `fill_one`（按键填充）、groupJoin（`u.posts.group_join().count()`）。
- 查询：根上的 `count_distinct`、组里的条件计数 `g.count(|x| => 条件)`、`group_by(…).count()` 是组数、数学内建（`#sqrt` 这些）、
  计算属性（函数当列用，用到关系的参数写 `$U`）、可复用的条件（泛型函数）、租户条件和 right join。
- 列表页的请求：`parse_table_request` / `parse_search_request`、`Bound.table(req, .{ .filterable, .sortable })`（query/run/table_request.bsl）。
- 建表：`db_default`、注释、外键（`create_tables(.{ .foreign_keys = true })` / `drop_tables()`）。
- std：单调的 UUID v7（`Uuid.v7_after`、`crypto.UuidV7`）；驱动：Uuid 认 16 个字节。
- 编译器：返回编译期类型的函数在运行时调时自动在编译期算（原来 invalid IR）、内联用户函数认 if / 内建 / as、出口方法加了 fill_many / fill_one / table、
  关系条件的两参数形式、条件计数、分组后不写 select。
- code-first 同步（query/ddl/sync.bsl：`db.plan_sync` / `sync_tables`，三个库测过，全量过了以后推的）。
- Java 版 easy-query 的 2404 条测试分好了类（tests-java.md），我们自己新加的列在 [tests-own.md](tests-own.md)。

## 接下来（按价值排）

原来的第 0 条（聚合不带排序、写入的条件经过导航）、第 1 条（同步比对索引 / 外键 / 注释，库里的默认值）、第 2 条（绑了会话的查询值接着写链）
和等用户定的文本模板（`$"{u.name}…"`）都做完了。

1. 逐条核对 Java 清单里的“待核对”（[tests-java.md](tests-java.md)）：写法都有了，期望值还没逐条比；用例写在 `tests/`（三个库各跑一遍），在 `tests/parity_java.jsonc` 的 `tests` 里逐条记。
2. Java 清单里还缺的写法只剩零散的几样：分段加密的模糊匹配
   （换表名 / schema / @链接、日期按格式写成文字、不靠关系的子查询、INSERT … SELECT 2026-12-22 做了）。
   只有条件和排序的 2026-12-22 做了（并进外层，能改能删）；连接、分组存一半再接着写：`const j = a.join(b, …); j.where(|a, b| => …)` 现在只认一个参数（整条链是在语法上拼起来翻译的），
   得一口气写到 `select`，或者先选成一行再接。Java 版能存（QueryTest5 的 baseQueryable1）。做的时候要定前半段里的参数什么时候求值。
   （原生 SQL 当数据源接着写 2026-12-22 做了：`db.from(E).of_sql(文字, 参数)`。）
3. [tests.md](tests.md) 里 TS 版的待移植已经清空（暂缓、重写、不适合的见那里）；Java 版的见 [tests-java.md](tests-java.md)。

## 架构方案（2026-12-21 通读以后写的，A–C 都做了）

| | 现状 | 方案 | 代价和取舍 |
|---|---|---|---|
| A 三个库的测试合成一份 ✅ | 以前三份 `exec_test.bsl` 共 6472 行 | 包 `tests/`：45 条用例在 SQLite、PostgreSQL、MySQL 上各跑一遍（135 条），方言专属的留在各包（29 / 4 / 4 条） | 做了（2026-12-22）；真库连不上时照旧跳过 |
| B 编译器不认库里的模块名 ✅ | 以前 `query_sql.bsl` 写死 `query.win` / `nulls` / `dates` / `grouping` | 编译器只认声明上的属性：`@SqlFn` + `@SqlWindow`（窗口函数）、`@SqlCall`（计划里有的函数）、`@SqlGroup`（分组的方式） | 做了（2026-12-21） |
| C `query/` 分文件夹 ✅ | 以前 30 个文件平铺 | `model/`、`funcs/`、`sql/`、`ddl/`、`run/`，`index.bsl` 转出、公开的名字不变（design.md 第 8 节） | 做了（2026-12-22）；函数那个文件夹不叫 `fn`：是关键字 |

## 这一段踩过的坑

- `comptime a and b` 只把 a 放进编译期：要写 `comptime (a and b)`。返回编译期类型的函数在运行时被调过，现在编译器会自动在编译期算。
- 编译期才有的值（含 `type` 字段的结构体、`#fields` 的项）不能放进运行时的局部；循环里的 `#compile_error` 即使前面 return 了也会被分析：
  先算位置 / 条件，再在一处 `if (comptime …) #compile_error`。
- 函数里不能写内联的 `struct { … }`（要声明成常量或者顶层函数）；`for … else`、带值的 `break` 不是 basalt 的写法。
- 测试并行跑：pg / mysql 的测试各用自己的表（`jt_*`、`tp_*`……），不然互相删表。往测试目录里放探针文件会被正在跑的全量一起编。
- 写入时租户拦截器会把 tenant_id 改成当前租户：测别的租户的数据要直接写 SQL。
- PG / MySQL 的浮点 `ROUND` 是五成双，`#round` 远离 0：用 `sign·floor(abs + 0.5)`。
- 嵌套投影的 lambda 里关系写 `rel.select(…)`（不是 `to_list`）；查询里可空的范围变量直接 `o.id`（不写 `o.!`）。
- 定时提醒（cron，每 15 分钟）是会话里的，重启后没了；要的话重新开。
