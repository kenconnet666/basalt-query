"""同一个 lambda，交给 SQLite 算、在内存里算，结果该一样（“内存和 SQL 语义对齐”是这个库的约定）：随机生成一批表达式去比。

    python -X utf8 tools/fuzz_expr.py [--n 200] [--seed 1] [--basalt …]

可空的列和值比（p.m != "x"）照 SQL 的规矩，和内存不一样（docs/plan.md 的“已知差异”），不生成；要两边一样的写法 nulls.same 生成。
一行一个例子：条件的（where / filter）和取值的（select / map）。编不过的（翻不了的写法）单独数出来，按报错归类：那是缺口，不是错。
手写的差分测试在各适配包的 diff_test.bsl；这里找没想到的组合。2026-12-29 加的。
"""
import argparse
import collections
import pathlib
import random
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "basalt-out" / "fuzz_expr"

HEAD = '''import std.core.collections.{List};
import std.core.fmt;
import std.core.math;
import std.core.mem;
import std.core.seq;
import std.core.time;
import std.heap;
import std.io;
import sqlite;
import query;
import query.{col, dates, nulls, text};
import query.sqlite.{session};

const Row = query.table("rows").fields(.{
    .id = col.bigint().pk(), .a = col.bigint(), .b = col.bigint(), .f = col.float(), .g = col.float(), .s = col.text(),
    .t = col.text(), .on = col.boolean(), .n = col.bigint().nullable(), .m = col.text().nullable(),
    .d = col.date(), .e = col.date(), .at = col.datetime(), .to = col.datetime()
});

const rows = [_]Row{
%s
};

fn show(a: mem.Allocator, v: $T) []const u8 {
    if (#type_kind(T) == .optional) {
        if (v) |x| return show(a, x);
        return "null";
    } else if (#type_kind(T) == .float) {
        if (v != v) return "nan";
        return fmt.alloc_print(a, $"{(if (v == 0) 0 else v):.9}");
    }
    return fmt.alloc_print(a, $"{v}");
}

fn told(a: mem.Allocator, k: u32, want: []const []const u8, got: []const []const u8) void {
    if (want.len != got.len) return io.println($"DIFF {k} rows {want.len} {got.len}");
    for x, i in want, [0..) {
        if (x != got[i]) return io.println($"DIFF {k} row {i + 1} memory {x} sql {got[i]}");
    }
    _ = a;
}

pub fn main() !void {
    var arena = mem.Arena.init(heap.gpa());
    defer arena.deinit();
    const a = arena.allocator();
    var conn = try sqlite.Db.open(":memory:");
    defer conn.close();
    const db = session(query.NoSchema, a, &conn);
    try db.create_table(Row);
    _ = try db.insert(Row).values(rows[0..]).execute();
'''

CASE = '''    case_%d(a, db) catch |e| io.println($"DIFF %d error {e}");
'''
WHERE = '''
fn case_%(k)d(@arena a: mem.Allocator, db: $S) !void { // where
    var want = List([]const u8).init(a);
    for p in rows { if (%(e)s) want.push(show(a, p.id)); }
    var got = List([]const u8).init(a);
    for x in try db.from(Row).where(|p| => %(e)s).order_by(|p| => p.id).select(|p| => p.id).to_list() { got.push(show(a, x)); }
    told(a, %(k)d, want.items, got.items);
}
'''
SELECT = '''
fn case_%(k)d(@arena a: mem.Allocator, db: $S) !void { // select
    var want = List([]const u8).init(a);
    for p in rows { want.push(show(a, %(e)s)); }
    var got = List([]const u8).init(a);
    for x in try db.from(Row).order_by(|p| => p.id).select(|p| => .{ .v = %(e)s }).to_list() { got.push(show(a, x.v)); }
    told(a, %(k)d, want.items, got.items);
}
'''

TEXTS = ["", "a", "Ab", "aB c", " pad ", "100%", "under_score", "你好", "你a好", "Straße", "x'y", "back\\\\slash", "ab", "zz", "Zz", "0", "10", "9"]


class Gen:
    def __init__(self, rng):
        self.r = rng

    def text_lit(self):
        return '"' + self.r.choice(TEXTS) + '"'

    def int(self, d):
        r = self.r
        if d <= 0 or r.random() < 0.25:
            return r.choice(["p.a", "p.b", "p.id", str(r.choice([0, 1, 2, 3, 7, 10])), "(%d)" % -r.randrange(1, 9)])
        k = r.randrange(12)
        if k < 4:
            return f"({self.int(d - 1)} {r.choice(['+', '-', '*'])} {self.int(d - 1)})"
        if k == 4:
            return f"({self.int(d - 1)} / {r.choice(['2', '3', '7', '(-3)'])})"
        if k == 5:
            return f"({self.int(d - 1)} % {r.choice(['2', '3', '7', '(-3)'])})"
        if k == 6:
            return f"(if ({self.bool(d - 1)}) {self.int_v(d - 1)} else {self.int_v(d - 1)})"
        if k == 7:
            return f"(p.n ?? {self.int(d - 1)})"
        if k == 8:
            return f"{self.int_v(d - 1)}.{r.choice(['min', 'max'])}({self.int(d - 1)})"
        if k == 9:
            return f"{self.int_v(d - 1)}.abs()"
        if k == 10:
            return f"({self.text(d - 1)}.len as i64)"
        if r.random() < 0.6:
            return self.from_date(d)
        return f"text.char_count({self.text(d - 1)})"

    def from_date(self, d):
        """日期、时刻里取出来的数"""
        r = self.r
        k = r.randrange(6)
        if k == 0:
            return f"({self.date(d - 1)} - {self.date(d - 1)})"
        if k == 1:
            return f"{self.date(d - 1)}.days_until({self.date(d - 1)})"
        if k == 2:
            return f"{self.moment(d - 1)}.seconds_until({self.moment(d - 1)})"
        if k == 3:
            return f"({self.date(d - 1)}.{r.choice(['year', 'month', 'day', 'weekday()', 'day_of_year()'])} as i64)"
        if k == 4:
            return f"({self.moment(d - 1)}.{r.choice(['year', 'month', 'day', 'hour', 'minute', 'second', 'weekday()', 'day_of_year()'])} as i64)"
        return f"({self.date(d - 1)}.to_days() as i64)"

    def small(self):
        return self.r.choice(["1", "7", "30", "(-1)", "(-45)", "400", "p.a", "p.b"])

    def date(self, d):
        r = self.r
        if d <= 0 or r.random() < 0.3:
            return r.choice(["p.d", "p.e", "p.d", "p.e", "time.Date.of(2024, 2, 29)"])
        k = r.randrange(7)
        x = self.date(d - 1)
        if k == 5:
            return f"{x}.start_of(.{r.choice(['week', 'month', 'year'])})"
        if k == 6:
            return f"dates.trunc_date({x}, .{r.choice(['week', 'month', 'quarter', 'year'])})"
        if k == 0:
            return f"({x} {r.choice(['+', '-'])} {self.small()})"
        if k == 1:
            return f"{x}.add_days({self.small()})"
        if k == 2:
            return f"{x}.{r.choice(['add_months', 'add_years'])}({r.choice(['1', '(-1)', '13'])})"
        if k == 3:
            return f"{self.moment(d - 1)}.date()"
        return f"(if ({self.bool(d - 1)}) {x} else {self.date(d - 1)})"

    def moment(self, d):
        r = self.r
        if d <= 0 or r.random() < 0.3:
            return r.choice(["p.at", "p.to"])
        k = r.randrange(5)
        x = self.moment(d - 1)
        if k == 0:
            return f"{x}.{r.choice(['add_seconds', 'add_minutes', 'add_hours', 'add_days'])}({self.small()})"
        if k == 1:
            return f"{x}.{r.choice(['add_months', 'add_years'])}({r.choice(['1', '(-1)', '13'])})"
        if k == 2:
            return f"({x} {r.choice(['+', '-'])} time.Duration.from_{r.choice(['minutes(90)', 'hours(25)', 'secs(1)'])})"
        if k == 3:
            return r.choice([f"{x}.start_of(.{r.choice(['minute', 'hour', 'day', 'week', 'month', 'year'])})",
                             f"dates.trunc({x}, .{r.choice(['minute', 'hour', 'day', 'week', 'month', 'quarter', 'year'])})"])
        return f"(if ({self.bool(d - 1)}) {x} else {self.moment(d - 1)})"

    def int_v(self, d):
        """定了类型的（字面量上不能调方法、两支都是字面量定不了类型）"""
        x = self.int(d)
        return x if "p." in x else f"(p.a + {x})"

    def float(self, d):
        r = self.r
        if d <= 0 or r.random() < 0.3:
            return r.choice(["p.f", "p.g", "0.5", "2.25", "(-1.5)"])
        k = r.randrange(6)
        if k < 3:
            return f"({self.float_v(d - 1)} {r.choice(['+', '-', '*'])} {self.float(d - 1)})"
        if k == 3:
            return f"({self.int_v(d - 1)} as f64)"
        if k == 4:
            return f"(if ({self.bool(d - 1)}) {self.float_v(d - 1)} else {self.float_v(d - 1)})"
        return f"{self.float_v(d - 1)}.{r.choice(['abs()', 'round_to(1)', 'sign()'])}"

    def float_v(self, d):
        x = self.float(d)
        return x if "p." in x else f"(p.f + {x})"

    def text(self, d):
        r = self.r
        if d <= 0 or r.random() < 0.35:
            return r.choice(["p.s", "p.t"])
        k = r.randrange(10)
        x = self.text(d - 1)
        if k < 2:
            return f"{x}.{r.choice(['trim', 'trim_start', 'trim_end'])}()"
        if k < 4:
            return f"{x}.{r.choice(['to_lower_ascii', 'to_upper_ascii'])}(a)"
        if k == 4:
            return f"{x}.replace(a, {r.choice(['\"a\"', '\"%\"', '\" \"', '\"你\"'])}, {self.text_lit()})"
        if k == 5:
            return f"(p.m ?? {x})"
        if k == 6:
            return f"text.{r.choice(['left', 'right'])}({x}, {r.choice(['1', '2', '3', '20'])})"
        if k == 7:
            return f"{x}.{r.choice(['pad_start', 'pad_end'])}(a, {r.choice(['3', '6'])}, '{r.choice('0 *')}')"
        if k == 8:
            return f"{x}.repeat(a, {r.choice(['2', '3'])})"
        return f"(if ({self.bool(d - 1)}) {x} else {self.text(d - 1)})"

    def bool(self, d):
        r = self.r
        if d <= 0:
            return r.choice(["p.on", "p.a > p.b", "p.s == p.t", "p.n == null", "p.m != null", "p.f < p.g"])
        k = r.randrange(19)
        op = r.choice(["==", "!=", "<", "<=", ">", ">="])
        if k < 3:
            return f"({self.bool(d - 1)} {r.choice(['and', 'or'])} {self.bool(d - 1)})"
        if k == 3:
            return f"!({self.bool(d - 1)})"
        if k < 6:
            return f"{self.int_v(d - 1)} {op} {self.int(d - 1)}"
        if k == 6:
            return f"{self.float_v(d - 1)} {op} {self.float(d - 1)}"
        if k == 7:
            return f"{self.text(d - 1)} {r.choice(['==', '!='])} {r.choice([self.text(d - 1), self.text_lit()])}"
        if k == 8:
            return f"{self.text(d - 1)}.{r.choice(['contains', 'starts_with', 'ends_with'])}({r.choice([self.text_lit(), 'p.t'])})"
        if k == 9:
            return f"{self.int_v(d - 1)} {r.choice(['in', 'not in'])} .{{ {', '.join(str(r.randrange(-3, 9)) for _ in range(3))} }}"
        if k == 10:
            return f"{self.int_v(d - 1)} in [{r.randrange(-5, 2)}..{r.randrange(2, 9)}{r.choice([')', ']'])}"
        if k == 11:
            return f"(p.n != null and p.n {op} {self.int(d - 1)})"
        if k == 12:
            return f"{self.text(d - 1)}.compare({self.text(d - 1)}) {op} 0"
        if k == 13:
            return r.choice(["p.n == null", "p.n != null", f"(p.n != null and p.n != {self.int(d - 1)})", f"nulls.same(p.n, {self.int_v(d - 1)})"])
        if k == 14:
            return r.choice(["p.m == null", "p.m != null", f"(p.m != null and p.m == {self.text_lit()})", f"nulls.same(p.m, {self.text_lit()})"])
        if k == 16:
            return f"{self.date(d - 1)} {op} {self.date(d - 1)}"
        if k == 17:
            return f"{self.moment(d - 1)} {op} {self.moment(d - 1)}"
        if k == 18:
            return f"({self.date(d - 1)} - {self.date(d - 1)}) {op} {r.choice(['0', '1', '30', 'p.a'])}"
        return f"text.{r.choice(['contains_nocase', 'starts_with_nocase', 'ends_with_nocase'])}({self.text(d - 1)}, {self.text_lit()})"


def data(rng):
    out = []
    for i in range(1, 25):
        t = lambda: '"' + rng.choice(TEXTS) + '"'
        f = lambda: repr(rng.randrange(-20, 20) / 4)
        n = rng.choice(["null", str(rng.randrange(-5, 6))])
        m = rng.choice(["null", t()])
        day = lambda: f"time.Date.of({rng.choice([1999, 2023, 2024, 2026])}, {rng.randrange(1, 13)}, {rng.randrange(1, 29)})" if rng.random() < 0.7 \
            else rng.choice(["time.Date.of(2024, 2, 29)", "time.Date.of(2024, 12, 31)", "time.Date.of(2023, 1, 31)", "time.Date.of(2000, 1, 1)"])
        at = lambda: f"{day()}.at({rng.randrange(24)}, {rng.randrange(60)}, {rng.randrange(60)})"
        out.append(f"    .{{ .id = {i}, .a = {rng.randrange(-9, 10)}, .b = {rng.randrange(-9, 10)}, .f = {f()}, .g = {f()}, .s = {t()}, .t = {t()}, "
                   f".on = {rng.choice(['true', 'false'])}, .n = {n}, .m = {m}, .d = comptime {day()}, .e = comptime {day()}, .at = comptime {at()}, .to = comptime {at()} }},")
    return "\n".join(out)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--n", type=int, default=200)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--depth", type=int, default=3)
    p.add_argument("--basalt", default="C:/code/basalt/build/win-debug/basalt.exe")
    a = p.parse_args()
    rng = random.Random(a.seed)
    g = Gen(rng)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "package.jsonc").write_text('''{ "name": "fuzz_expr", "version": "0.1.0", "deps": {
    "query": { "path": "../../query" }, "query.sqlite": { "path": "../../sqlite" }, "sql": { "path": "../../../basalt-sql-drive/sql" },
    "sqlite": { "path": "../../../basalt-sql-drive/sqlite" } } }
''', encoding="utf-8")
    cases = {}
    for k in range(a.n):
        kind = rng.randrange(5)
        d = rng.randrange(1, a.depth + 1)
        if kind < 3:
            cases[k] = (WHERE, g.bool(d))
        else:
            cases[k] = (SELECT, rng.choice([g.int_v, g.float_v, g.text, g.date, g.moment, g.from_date])(d))
    table = data(rng)
    src = OUT / "main.bsl"
    lost = collections.defaultdict(list)
    for _ in range(12):
        text = HEAD % table + "".join(CASE % (k, k) for k in cases) + "}\n"
        where = {}
        for k, (form, e) in cases.items():
            piece = form % {"k": k, "e": e}
            first = text.count("\n") + 1
            text += piece
            for i in range(first, text.count("\n") + 1):
                where[i] = k
        src.write_text(text, encoding="utf-8", newline="\n")
        r = subprocess.run([a.basalt, "build", "main.bsl", "-o", "main.exe"], cwd=OUT, stdin=subprocess.DEVNULL, capture_output=True, text=True, encoding="utf-8")
        if r.returncode == 0:
            break
        dropped = False
        for m in re.finditer(r"^\S+?:\d+:\d+: error\[(\w+)\]: (.*)$(?:\n(?!\S+:\d+:\d+: ).*)*", r.stderr, re.M):
            at = re.search(r"main\.bsl:(\d+):\d+", m.group(0))  # 报在库里面的：看它的附注是从哪一句来的
            if not at:
                continue
            k = where.get(int(at.group(1)))
            if k in cases:
                lost[re.sub(r"'[^']*'", "'…'", m.group(2))[:110]].append((k, cases.pop(k)[1]))
                dropped = True
        if not dropped:
            print("can't build it:", "\n".join(x for x in r.stderr.split("\n") if "error" in x)[:1500])
            return 2
    r = subprocess.run([str(OUT / "main.exe")], cwd=OUT, stdin=subprocess.DEVNULL, capture_output=True, text=True, encoding="utf-8", timeout=120)
    diffs = re.findall(r"^DIFF (\d+) (.*)$", r.stdout, re.M)
    for k, what in diffs:
        print(f"DIFF {what}\n     {cases[int(k)][1]}")
    if r.returncode != 0:
        print("it stopped:", r.returncode, r.stderr[:600])
    for why, es in sorted(lost.items(), key=lambda x: -len(x[1])):
        print(f"{len(es):3} not translated: {why}\n      e.g. {min((e for _, e in es), key=len)[:150]}")
    print(f"{len(cases)} expressions ran, {len(diffs)} differ, {sum(map(len, lost.values()))} don't build")
    return 1 if diffs or r.returncode else 0


if __name__ == "__main__":
    sys.exit(main())
