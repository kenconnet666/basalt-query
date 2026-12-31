//*
日期截断（对照 easy-query-ts 的 dateTrunc）：内存里照常算，SQL 数据源的查询里按 @SqlCall 翻成计划里的 trunc_* / ts_trunc_*，
各方言自己写（PG 的 date_trunc、SQLite 的 strftime / date、MySQL 的 DATE_FORMAT / MAKEDATE / WEEKDAY）。

    import query.dates;
    users.select(|u| => .{
        .month = dates.trunc(u.created_at, .month),     // DateTime：那个月第一天的 00:00:00（偏移不变）
        .week = dates.trunc_date(u.birthday, .week),    // Date：那一周的星期一
    })

单位是字面量（编译期就知道）：year、quarter、month、week（星期一起）、day，DateTime 还有 hour、minute、second。
时间类型自己的 `u.birthday.start_of(.month)`、`u.created_at.start_of(.day)` 在查询里一样翻（2026-12-30）；季度只有这里有。

按格式写成文字（对照 easy-query 的 createTime().format("yyyy-MM-dd")）：`dates.format(a, u.created_at, "yyyy年MM月")`——
内存里是 to_text，SQL 里各方言自己写（SQLite strftime、PG to_char、MySQL DATE_FORMAT）。能写在条件、分组键、排序、select 里。
*//

import std.core.mem;
import std.core.time.{Date, DateTime, DatePattern};
import ..model.attrs.{SqlCall, SqlFn};

pub const Unit = enum { year, quarter, month, week, day, hour, minute, second };

/// 截到 unit 的开头（更小的都清零；second 只去掉秒的小数）
@SqlCall(.{ .func = "ts_trunc_$2" })
pub fn trunc(d: DateTime, comptime unit: Unit) DateTime {
    var out = d;
    if (unit not in .{ .hour, .minute, .second }) {
        const day = trunc_date(.{ .year = d.year, .month = d.month, .day = d.day }, unit);
        out.year = day.year;
        out.month = day.month;
        out.day = day.day;
        out.hour = 0;
    }
    if (unit not in .{ .minute, .second }) out.minute = 0;
    if (unit != .second) out.second = 0;
    return out;
}

/// 截到 unit 的开头（unit 不能比一天小）
@SqlCall(.{ .func = "trunc_$2" })
pub fn trunc_date(d: Date, comptime unit: Unit) Date {
    comptime {
        if (unit in .{ .hour, .minute, .second }) #compile_error("dates.trunc_date: a Date has no time");
    }
    return switch (unit) {
        .year => .{ .year = d.year, .month = 1, .day = 1 },
        .quarter => .{ .year = d.year, .month = ((d.month - 1) / 3) * 3 + 1, .day = 1 },
        .month => .{ .year = d.year, .month = d.month, .day = 1 },
        .week => Date.from_days(d.to_days() - (d.weekday() as i64)),
        .day, .hour, .minute, .second => d,
    };
}

/// 现在的时刻（UTC）：内存里是这台机器的，查询里是数据库的（几台机器写一个库时钟不会不齐；到秒）
@SqlFn(.{
    .sqlite = "strftime('%Y-%m-%dT%H:%M:%SZ', 'now')",
    .postgres = "date_trunc('second', now())",
    .mysql = "UTC_TIMESTAMP()"
})
pub fn now() DateTime {
    return trunc(DateTime.now_utc(), .second);
}

/// 日期按格式写成文字：yyyy MM dd HH mm ss（补零；Date 没有时分秒），别的 ASCII 字母放在单引号里；格式是字符串字面量，写错的是编译错误
@SqlCall(.{ .func = "date_text", .args = "$2 $3" })
@also_called("to_text", "to_string", "date_format", "to_char", "strftime")
pub fn format(a: mem.Allocator, d: $T, comptime pattern: []const u8) []const u8 {
    comptime {
        if (T != Date and T != DateTime) #compile_error("dates.format takes a Date or a DateTime");
        if (!DatePattern.valid(pattern, T == DateTime))
            #compile_error("dates.format: '"
                ++ pattern
                ++ "' is not a date format (yyyy MM dd HH mm ss; other letters in single quotes; a Date has no time)");
    }
    return d.to_text(a, pattern) catch unreachable;
}

test "截断：年、季度、月、周（星期一起）、日、时" {
    const d = Date{ .year = 2026, .month = 1, .day = 2 }; // 星期五
    try #expect(trunc_date(d, .year).month == 1 and trunc_date(d, .year).day == 1);
    try #expect(trunc_date(.{ .year = 2026, .month = 8, .day = 20 }, .quarter).month == 7);
    try #expect(trunc_date(d, .month).day == 1);
    const w = trunc_date(d, .week);
    try #expect(w.year == 2025 and w.month == 12 and w.day == 29 and w.weekday() == 0);
    const t = DateTime{ .year = 2026, .month = 1, .day = 2, .hour = 3, .minute = 4, .second = 5 };
    const h = trunc(t, .hour);
    try #expect(h.hour == 3 and h.minute == 0 and h.second == 0);
    const m = trunc(t, .month);
    try #expect(m.day == 1 and m.hour == 0);
}
