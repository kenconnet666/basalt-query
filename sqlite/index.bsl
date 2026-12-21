//*
query.sqlite：SQLite 的方言（dialect.bsl）+ 经 basalt-sql-drive 的 sqlite 跑 Plan（query.Adapter 照统一契约展开）（exec.bsl：绑参数、按位置解码）。

    const r = try query.select(a, sqlite.sqlite_dialect, sel);
    const rows = try sqlite.all(a, &db, r, Row);
*//

pub import .dialect.{sqlite_dialect};
pub import .exec.{all, run, first, first_or_error, single, find, find_or_error, to_sql, to_map, create_table, drop_table, update_set, to_list, stream, page, explain, sql_query, sql_exec, count, any, sum, min, max, avg, insert, insert_one, insert_returning, save, upsert, update, update_only, update_many, update_json, update_where, delete, hard_delete, delete_where, session};
pub import .migrator.{Migrator};
pub import .verify.{verify};
