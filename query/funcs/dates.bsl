//*
日期截断（对照 easy-query-ts 的 dateTrunc）：内存里照常算，SQL 数据源的查询里按 @SqlCall 翻成计划里的 trunc_* / ts_trunc_*，
各方言自己写（PG 的 date_trunc、SQLite 的 strftime / date、MySQL 的 DATE_FORMAT / MAKEDATE / WEEKDAY）。

    import query.dates;
    users.select(|u| => .{
        .month = dates.trunc(u.created_at, .month),     // DateTime：那个月第一天的 00:00:00（偏移不变）
        .week = dates.trunc_date(u.birthday, .week),    // Date：那一周的星期一
    })

单位是字面量（编译期就知道）：year、quarter、month、week（星期一起）、day，DateTime 还有 hour。
*//

import std.core.time.{Date, DateTime};
import ..model.attrs.{SqlCall};

pub const Unit = enum { year, quarter, month, week, day, hour };

/// 截到 unit 的开头（时分秒清零；hour 只清分秒）
@SqlCall(.{ .func = "ts_trunc_$2" })
pub fn trunc(d: DateTime, comptime unit: Unit) DateTime {
    var out = d;
    if (unit != .hour) {
        const day = trunc_date(.{ .year = d.year, .month = d.month, .day = d.day }, unit);
        out.year = day.year;
        out.month = day.month;
        out.day = day.day;
        out.hour = 0;
    }
    out.minute = 0;
    out.second = 0;
    return out;
}

/// 截到 unit 的开头（unit 不能是 hour）
@SqlCall(.{ .func = "trunc_$2" })
pub fn trunc_date(d: Date, comptime unit: Unit) Date {
    comptime {
        if (unit == .hour) #compile_error("dates.trunc_date: a Date has no hour");
    }
    return switch (unit) {
        .year => .{ .year = d.year, .month = 1, .day = 1 },
        .quarter => .{ .year = d.year, .month = ((d.month - 1) / 3) * 3 + 1, .day = 1 },
        .month => .{ .year = d.year, .month = d.month, .day = 1 },
        .week => Date.from_days(d.to_days() - (d.weekday() as i64)),
        .day, .hour => d,
    };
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
