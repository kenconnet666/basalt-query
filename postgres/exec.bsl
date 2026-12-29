//*
经 basalt-sql-drive 的 postgres 跑 ORM：照驱动的统一契约展开 query.Adapter（query/run/adapter.bsl）。用的时候开一个会话（拿着分配器和连接），读写都经它：
    var db = session(a, &conn);                                   // 拦截器、数据密钥：session(a, &conn, .{ .interceptors = …, .keys = … })
    const rows = try db.query(users.where(|u| => u.age > 18)).to_list();
    try db.insert(User).values(&rows).execute();
    try db.query(users.where(|u| => u.age < 18)).set(.{ .status = "minor" });
*//

import std.core.mem;
import postgres;
import .dialect.{postgres_dialect};

/// postgres 的那一份
pub const A = query.Adapter(postgres.Conn, postgres_dialect);

/// 会话的类型，写在函数的参数里、结构体的字段里：fn place(db: *const Session(App), …) !i64
pub fn Session(Sch: type) type {
    return A.SessionOf(Sch);
}

/// 会话：读写都经它；Sch 是关系图（query.Schema(…)，没有时 query.NoSchema）。（查询的出口在 db.query(q) 上，写实体在 db.insert / update / delete 上）
pub fn session(
    Sch: type,
    @arena a: mem.Allocator,
    conn: *postgres.Conn,
    opts: A.SessionOptions = .{}
) A.SessionOf(Sch) {
    return A.session(Sch, a, conn, opts);
}

import query;
