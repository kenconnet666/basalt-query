//*
basalt-query：把语言里的链式查询（db.from(User).where(…).select(…)，basalt 仓库的 docs/query.md）翻译成 SQL 的 ORM。这个包是核心（只依赖 std）：

  - 实体的声明（model/：构建链 query.table(…).fields(.{ … })、列的入口 col、链落成的属性 Table、Pk、Column……）和关系（relations.bsl）；
  - 拦截器（intercept.bsl：会话上注册，给读、改、删加条件，写入前后补值、记日志；内置 Tenant、Touch，@SoftDelete 也按拦截器开关）；
  - 和方言无关的 SQL 语法树 Plan（plan.bsl）、方言的接口和各方言的常量表（dialect.bsl）、渲染器（render.bsl）。

执行（经驱动跑、解码）在各数据库的适配包里：query.sqlite / query.postgres / query.mysql；迁移在 query.migrate。分层和依赖方向见 docs/design.md 第 8 节。
*//

pub import .model.attrs.{
    Table, Row, Generated, Index, Pk, Auto, Column, Store, Embed, SoftDelete, Version, InsertOnly, InsertSql, Default,
    OnUpdate,
    Encrypted, SqlConvert, SqlFn, SqlWindow, SqlCall, SqlGroup, SqlView
};
pub import .run.crypt.{DataKey};
pub import .run.table_request.{
    TableRequest, TableOptions, TablePage, parse_table_request, parse_search_request, SearchOptions, query_pairs,
    parse_sort, max_page_size
};
pub import .run.table_request;
pub import .ddl.sync.{SyncPlan, SyncOptions, DbCol, DbFkCol};
pub import .funcs.win;
pub import .funcs.dates;
pub import .funcs.nulls;
pub import .funcs.nums;
pub import .funcs.text;
pub import .funcs.grouping;
pub import .funcs.writes.{incoming};
pub import .ddl.ddl.{
    create_table_stmt, create_table_stmts, create_tables_stmts, drop_tables_stmts, create_index_stmt, drop_table_stmt
};
pub import .run.intercept.{
    Interceptor, Filter, Values, Toggle, Active, StatementKind, WriteEvent, ExecEvent, Tenant, Touch, soft_delete_name
};
pub import .model.relations.{Kind, Relation, Options, belongs_to, has_one, has_many};
pub import .model.check.{check, check_patch, Invalid};
pub import .sql.plan.{
    Value, Hook, LockMode, TableRef, Col, BinOp, Expr, Bin, Func, Call, InList, Like, Exists, JoinKind, Join,
    SelectItem, Order, Select, Insert, Assign, FromClause, Update, Delete, col_ref, col_of, int_lit, text_lit, bin, not,
    is_null, is_not_null, call, in_list, exists, subquery, contains, starts_with, ends_with, escape_like
};
pub import .sql.tables.{TableAt, TableMap};
pub import .sql.shard.{Shard, by_mod, by_year, by_month, by_day};
pub import .sql.dialect.{
    Dialect, Caps, Placeholder, ConflictStyle, RowLock, ansi, ansi_begin, isolation_sql, ansi_func_sql, no_func_sql,
    ColType, GroupingStyle
};
pub import .run.tx.{TxOptions, Isolation, TxHooks};
pub import .sql.render.{Rendered, Ident, raw, select, insert, update, delete, quote_ident};
pub import .model.meta.{MetaOf, MetaIn, Meta, FieldMeta, RelMeta, PkType, KeyOf, RelTarget, RelName, rel_of};
pub import .sql.translate.{translate, check_tree, Agg, Tree, Node, NodeKind, Var, OrderTerm, JoinTerm};
pub import .run.source.{
    given_rows,
    Source, SourceIn, Src, Query, Nested, Page, Cte, recursive, Opt, appended, view, View, ViewShape
};
pub import sql.{value_of};
pub import .run.write.{
    JsonEdit, update_only_stmt, update_json_stmt, UpsertOptions, UpsertSets, SaveOptions, Removed, Saved, LinkOptions,
    LinksSaved,
    WriteCtx, insert_stmts,
    upsert_stmts, update_stmt, update_where_stmt, delete_stmt, delete_plan, hard_delete_stmt, delete_where_stmt,
    row_select, key_select
};
pub import .ddl.verify.{DbColumn, Problem, Issue, compare_columns};
pub import sql.{Pool};
pub import .run.adapter.{Adapter, RowStream};
pub import .model.meta.{FieldType};
pub import .model.entity.{table, NameRule, TableSpec, ColT, Field, tag_names};
pub import .model.col;
pub import .model.schema.{
    Schema, Merge, NoSchema, Keys, keys, keys3, one, many, many_to_many, one_of_many, path, via, via3, via4, many_on,
    one_on
};
pub import .run.nested.{fetch_nested, own_key};
pub import .run.tree.{TreeNode, build_tree};
