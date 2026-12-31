//*
插入撞上已有的行时用的函数（对照 jOOQ 的 excluded、Drizzle 的 sql`excluded.x`）。

    import query;
    // 有这本书就加几本，没有就新登记
    try db.insert(Book).value(row).on_conflict(.{ .conflict = &.{.isbn} })
        .select(|b| => .{ .copies = b.copies + query.incoming(b.copies) }).execute();
*//

import ..model.attrs.{SqlFn};

/// 要插入的那一行里的：b.copies 是已有的，query.incoming(b.copies) 是这次给的。只能写在 insert(…).on_conflict(…) 后面的 where、select 里
@SqlFn(.{ .sql = "incoming($1)" }) // 渲染器按这几个字认它（attrs.incoming_sql）
pub fn incoming(x: $T) T {
    _ = x;
    #panic("query.incoming is only for insert(…).on_conflict(…)");
}
