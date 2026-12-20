//*
basalt-query：把语言里的查询（LINQ，docs/query.md）翻译成 SQL 的 ORM。

骨架：接口和实现按 docs/plan.md 的顺序做。分层见 docs/design.md：
  1. core    ：实体声明、查询表达式树（语言的 #QueryExpr）、和方言无关的 SQL 语法树（Plan）
  2. dialect ：每个数据库一份小模块（sqlite / postgres / mysql）：引号、占位符、类型名、分页、函数映射、能力表
  3. 执行     ：经驱动（basalt-sqlite / -postgres / -mysql）跑 Plan，结果按位置解码（std.db.decode）
*//
