//*
query.migrate：迁移（手写 SQL，版本号执行，Flyway 式；docs/design.md 第 6 节）。
  files.bsl：文件名、方言覆盖、校验和；plan.bsl：哪些要跑（纯逻辑）；run.bsl：经 Backend 跑（up / status）。
各数据库的 Backend 在各自的适配包里（query.sqlite 的 `sqlite.Migrator` 等）。
*//

pub import .files.{Kind, Parsed, Migration, parse_name, checksum_of, load};
pub import .plan.{Applied, Options, PlanError, Problem, Plan, plan};
pub import .run.{Report, up, status};
pub import .split.{split_statements};
pub import .dir.{load_dir};
