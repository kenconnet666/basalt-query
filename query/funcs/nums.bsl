//*
查询里的数。取整、开方、对数这些用语言自己的 #floor / #sqrt / #log，正负号、保留几位小数是数自己的方法：x.sign()、x.round_to(2)。

    import query.nums;
    posts.order_by(|p| => nums.random()).take(3)                 // 随机抽三行
*//

import ..model.attrs.{SqlFn};

/// [0, 1) 里的一个随机数，每行各算一次。只能在查询里用（内存里用 std.core.math 的随机数发生器，能给种子）
@SqlFn(.{
    .sqlite = "(ABS(RANDOM() % 9007199254740992) / 9007199254740992.0)",
    .postgres = "RANDOM()",
    .mysql = "RAND()"
})
pub fn random() f64 {
    #panic("nums.random works in a query only");
}
