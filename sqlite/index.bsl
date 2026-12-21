//*
query.sqlite：SQLite 的方言（dialect.bsl）+ 经 basalt-sqlite 跑 Plan（exec.bsl：绑参数、按位置解码）。

    const r = try query.select(a, sqlite.sqlite_dialect, sel);
    const rows = try sqlite.all(a, &db, r, Row);
*//

pub import .dialect.{sqlite_dialect};
pub import .exec.{all, run, fetch, scalar, fetch_one, insert, insert_one, upsert, update, update_where, delete, hard_delete, delete_where};
pub import .migrator.{Migrator};
pub import .verify.{verify};
