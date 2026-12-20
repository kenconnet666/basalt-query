# basalt-query

ORM for the [basalt](https://github.com/kenconnet666/basalt) language: translates language-level queries (LINQ-style `from … where … select`) into SQL, at compile time where possible, and runs them through the basalt database drivers ([basalt-sqlite](https://github.com/kenconnet666/basalt-sqlite), [basalt-postgres](https://github.com/kenconnet666/basalt-postgres), [basalt-mysql](https://github.com/kenconnet666/basalt-mysql)).

> 状态（2026-12-20 建仓、当天做到）：SQLite / PostgreSQL / MySQL 三个库的 LINQ 查询（`from … where … orderby … select`、`take` / `skip`、`join` / `left join` / `right join`、一对多和多对多的 `any` / `count`、聚合 `collect count / sum / min / max / avg / first`、`group … into g`（GROUP BY / HAVING）、嵌套投影、`Date` / `DateTime` / `Uuid`）、实体和关系的编译期元数据（字段名、关系名拼错是编译错误）、连接池、TLS、迁移（`basalt-migrate`）、只读的 `verify` 都做了，对着真数据库测过，CI 现编 basalt master 跑全部。没做的：编译期把整棵树翻成 SQL（现在 `translate` 在运行时调，编译期只校验；要编译期求值能用分配器）。设计见 [docs/design.md](docs/design.md)，进度见 [docs/plan.md](docs/plan.md)。语言这一侧的查询设计见 basalt 仓库的 `docs/query.md` 和 `docs/db.md`。

内存里的查询（对数组、列表）在 basalt 仓库里（`left join`、`group … into` 等已做），这个仓库只做“翻成 SQL”。**翻译不了的写法是编译错误**（用户 2026-12-20 定），不留到运行时。

## 包

| 包 | 目录 | 放什么 |
|---|---|---|
| `query` | `query/` | 核心：实体属性、关系、SQL 语法树（Plan）、方言接口、渲染器；只依赖 std |
| `query.migrate` | `migrate/` | 迁移（手写 SQL、版本号执行）；只依赖 std |
| `query.sqlite` | `sqlite/` | SQLite 的方言 + 驱动适配（依赖 [basalt-sqlite](https://github.com/kenconnet666/basalt-sqlite)） |
| `query.postgres` | `postgres/` | PostgreSQL（还没做） |
| `query.mysql` | `mysql/` | MySQL / MariaDB（还没做） |

用法、版本和发布见 [docs/design.md](docs/design.md) 第 8 节。

## 许可证

Apache-2.0（同 basalt）。

## CI

`.github/workflows/ci.yml`：现编 basalt 的 master（查询写法的翻译要最新的编译器），起 PostgreSQL 和 MySQL 的服务容器，在工作区根目录 `basalt test`。
本机跑同样的东西：并排放着 `basalt`（编好的）、`basalt-sqlite`、`basalt-postgres`、`basalt-mysql` 和本仓库，起两个容器（见 docs/design.md 第 7 节），`basalt test`。
