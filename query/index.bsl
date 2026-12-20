//*
basalt-query：把语言里的查询（LINQ，docs/query.md）翻译成 SQL 的 ORM。这个包是核心（只依赖 std）：

  - 实体的属性（attrs.bsl：Table、Pk、Auto、Column、Embed、SoftDelete、Version、Default、OnUpdate、InsertOnly）和关系（relations.bsl）；
  - 和方言无关的 SQL 语法树 Plan（plan.bsl）、方言的接口和各方言的常量表（dialect.bsl）、渲染器（render.bsl）。

执行（经驱动跑、解码）在各数据库的适配包里：query.sqlite / query.postgres / query.mysql；迁移在 query.migrate。分层和依赖方向见 docs/design.md 第 8 节。
*//

pub import .attrs.{Table, Pk, Auto, Column, Store, Embed, SoftDelete, Version, InsertOnly, Default, OnUpdate};
pub import .relations.{Kind, Relation, Options, belongs_to, has_one, has_many, many_to_many};
pub import .plan.{Value, Col, BinOp, Expr, Bin, Func, Call, SelectItem, Order, Select, col, int, text, bin, call};
pub import .dialect.{Dialect, Caps, Placeholder, ansi};
pub import .render.{Rendered, select};
