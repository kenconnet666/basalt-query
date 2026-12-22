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
- 列表页的请求：`parse_table_request` / `parse_search_request`、`Bound.table(req, .{ .filterable, .sortable })`（query/table_request.bsl）。
- 建表：`db_default`、注释、外键（`create_tables(.{ .foreign_keys = true })` / `drop_tables()`）。
- std：单调的 UUID v7（`Uuid.v7_after`、`crypto.UuidV7`）；驱动：Uuid 认 16 个字节。
- 编译器：返回编译期类型的函数在运行时调时自动在编译期算（原来 invalid IR）、内联用户函数认 if / 内建 / as、出口方法加了 fill_many / fill_one / table、
  关系条件的两参数形式、条件计数、分组后不写 select。
- code-first 同步（query/sync.bsl：`db.plan_sync` / `sync_tables`，三个库测过，全量过了以后推的）。
- 交接以后又移植了两条（不在 Schema 里的实体、CTE / in 子查询的参数先后），清单 201 条已移植、95 条待移植。

## 接下来（按价值排）

0. 交接时停在一条没跑完的测试（已撤回，没提交）：sqlite/schema_test.bsl 加“聚合整条查询时不带排序（spy 看 SQL 里没有 ORDER BY）、
   按条件改 / 删的条件经过导航（`db.from(Post).where(|p| => p.author.name == "bob").set(.{ .title = x })`、`… .author.company.name … .delete()`）”，
   过了就在 parity.jsonc 记上 sqlite.sql.test.ts 的 `drops ordering when aggregating the whole query`、`joins navigations in writes through a self-join on the primary key`，
   顺手记 `rejects comparing with null`（和 null 比是编译错误 / IS NULL）、`refuses unconditional writes unless all() is called`（exec_test 第 541 行已测）。
1. 同步补上索引、外键、注释的比对；插入时让库里的默认值生效（`?T` 是 null 不写这一列，SQLite 要按行分组）。
2. 绑了会话的查询值接着写链（`const q = db.from(Post).where(…); q.where(…)`）：给 Bound 加 `run_query` 以后嵌套投影的链被当成派生表的源，
   要先弄清编译器在哪一步把查询值当了链的根（plan.md 记着）；现在的写法是 `query.Source(E)` 上的链存起来再 `db.query(…)`。
3. tests.md 里剩下的待移植（约 95 条）：方言的 SQL 文本对照、PG / MySQL 专属函数（jsonb 的键、全文检索）、多态实体、col.array、
   ad-hoc 实体、表提示、值对象在列表请求里的路径、窗口和 JSON 的共用套件几条。列加密、分库分表是暂缓的组。
4. **等用户定的**：查询里截取 / 拼接的写法（`++` 还是别的）。不依赖它的先做；计算属性的 label、`text` 模板那几条等它。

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
