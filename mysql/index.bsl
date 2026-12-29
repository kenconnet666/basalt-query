//*
query.mysql：MySQL 的方言（dialect.bsl）+ 经 basalt-sql-drive 的 mysql 跑 Plan（query.Adapter 照统一契约展开） + 迁移的 Backend。
*//

pub import .dialect.{mysql_dialect};
pub import .exec.{A, Session, session};
pub import .migrator.{Migrator};
pub import .verify.{verify};
pub import .my;
