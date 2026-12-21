# basalt-query

ORM for the [basalt](https://github.com/kenconnet666/basalt) language: translates language-level queries (LINQ-style `from … where … select`) into SQL, at compile time where possible, and runs them through the basalt database drivers ([basalt-sqlite](https://github.com/kenconnet666/basalt-sqlite), [basalt-postgres](https://github.com/kenconnet666/basalt-postgres), [basalt-mysql](https://github.com/kenconnet666/basalt-mysql)).

> 状态（2026-12-20 建仓、当天做到）：SQLite / PostgreSQL / MySQL 三个库的 LINQ 查询（`from … where … orderby … select`、`take` / `skip`、`join` / `left join` / `right join`、一对多和多对多的 `any` / `count`、聚合 `collect count / sum / min / max / avg / first`、`group … into g`（GROUP BY / HAVING）、嵌套投影、`Date` / `DateTime` / `Uuid`）、实体和关系的编译期元数据（字段名、关系名拼错是编译错误）、连接池、TLS、迁移（`basalt-migrate`）、只读的 `verify` 都做了，对着真数据库测过，CI 现编 basalt master 跑全部。写入（`insert` / `insert_one` / `update` / `delete`，按实体元数据和值，`@Auto` 字段由数据库生成）；整棵查询树在**编译期**翻成 Plan（`run_query` 里跑 `translate_sym`，参数留占位，运行时只填参数和分页）；用户自己的类型能当列用（类型钩子：`pub const DbType = i64;`、`from_db`、`to_db`）。语句缓存（三个驱动，`statement_cache` 可调）。upsert、按 LINQ 条件批量删（`delete_where`）和批量改（`update_where`）。没做的：嵌套投影子查询的编译期翻译（父键是运行时的值）。设计见 [docs/design.md](docs/design.md)，进度见 [docs/plan.md](docs/plan.md)。语言这一侧的查询设计见 basalt 仓库的 `docs/query.md` 和 `docs/db.md`。

内存里的查询（对数组、列表）在 basalt 仓库里（`left join`、`group … into` 等已做），这个仓库只做“翻成 SQL”。**翻译不了的写法是编译错误**（用户 2026-12-20 定），不留到运行时。

## 包

| 包 | 目录 | 放什么 |
|---|---|---|
| `query` | `query/` | 核心：实体属性、关系、SQL 语法树（Plan）、方言接口、渲染器；只依赖 std |
| `query.migrate` | `migrate/` | 迁移（手写 SQL、版本号执行）；只依赖 std |
| `query.sqlite` | `sqlite/` | SQLite 的方言 + 驱动适配（依赖 [basalt-sqlite](https://github.com/kenconnet666/basalt-sqlite)） |
| `query.postgres` | `postgres/` | PostgreSQL 的方言 + 驱动适配（依赖 [basalt-postgres](https://github.com/kenconnet666/basalt-postgres)） |
| `query.mysql` | `mysql/` | MySQL / MariaDB 的方言 + 驱动适配（依赖 [basalt-mysql](https://github.com/kenconnet666/basalt-mysql)） |
| `query.cli` | `cli/` | 命令行 `basalt-migrate up\|status --db <url> --dir <目录>`（SQLite / PostgreSQL / MySQL） |

用法、版本和发布见 [docs/design.md](docs/design.md) 第 8 节。

## 许可证

Apache-2.0（同 basalt）。

## CI

`.github/workflows/ci.yml`：三个数据库各一个 job、各起自己的一个容器，并行跑——`sqlite`（query、migrate、sqlite、cli，不要服务）、
`postgres`（PostgreSQL 服务容器，只测 postgres）、`mysql`（MySQL 服务容器，只测 mysql）；每个 job 先现编 basalt 的 master
（查询写法的翻译要最新的编译器，现编的步骤在 `.github/actions/setup`），再在成员目录里 `basalt test`。
本机跑同样的东西：并排放着 `basalt`（编好的）、`basalt-sqlite`、`basalt-postgres`、`basalt-mysql` 和本仓库，起两个容器（见 docs/design.md 第 7 节），
在工作区根目录 `basalt test`（跑全部成员），或者进某个成员目录只测它。
