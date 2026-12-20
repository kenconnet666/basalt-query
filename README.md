# basalt-query

ORM for the [basalt](https://github.com/kenconnet666/basalt) language: translates language-level queries (LINQ-style `from … where … select`) into SQL, at compile time where possible, and runs them through the basalt database drivers ([basalt-sqlite](https://github.com/kenconnet666/basalt-sqlite), [basalt-postgres](https://github.com/kenconnet666/basalt-postgres), [basalt-mysql](https://github.com/kenconnet666/basalt-mysql)).

> 状态：骨架（2026-12-20 建仓）。设计见 [docs/design.md](docs/design.md)，进度见 [docs/plan.md](docs/plan.md)。语言这一侧的查询设计见 basalt 仓库的 `docs/query.md` 和 `docs/db.md`。

内存里的查询（对数组、列表）在 basalt 仓库里（`left join`、`group … into` 等已做），这个仓库只做“翻成 SQL”。**翻译不了的写法是编译错误**（用户 2026-12-20 定），不留到运行时。

## 许可证

Apache-2.0（同 basalt）。
