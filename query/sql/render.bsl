//*
把 Plan 渲染成 SQL 文本 + 参数（方言给引号、占位符、函数名、分页的写法）。
    var r = try render.select(a, dialect, sel);     // r.sql、r.params
写法照 easy-query-ts（它的 SQL 文本是移植用例的期望值，docs/tests.md）：表 "t_user" t0、列 t0."id"、select 的列 AS "c0"……
*//

import std.core.collections.{List};
import std.core.mem;
import std.core.fmt;
import std.core.time.{DatePattern};
import .plan.{
    Scoped,
    SetOp, Value, Expr, Select, TableRef, BinOp, Join, Insert, Update, Delete, Hook, FrameBound, JsonEditExpr, JsonGet,
    bin, call, CteDef, GivenRows, like_pattern, native_call, Assign, Clash, col_of
};
import ..run.crypt.{DataKey, find_key, seal_det, seal_searchable, grams};
import ..run.intercept.{Active, StatementKind, Toggle};
import .dialect.{Dialect};
import ..run.arrays.{many_text};
import .shard.{Prune, shard_of};
import .tables.{TableAt, table_at, push_table, push_ident, valid_link, table_sql};
import sql;
import sql.{value_of};
import sql.{Many};
import ..model.attrs.{SqlFn, incoming_sql};

pub const Rendered = struct { sql: []const u8, params: []const Value };

// SQL 里各种写法的优先级（三家一样的那部分）：数字大的先算
const compare_level: u8 = 3;
const atom_level: u8 = 6;

// 当模式用的值里，! % _ 照字面（配 ESCAPE '!'）
const literal_like = SqlFn{ .sql = "REPLACE(REPLACE(REPLACE($1, '!', '!!'), '%', '!%'), '_', '!_')" };
// 同上，GLOB 的 [ * ?（[ 先换：后两个换出来的也有 [）
const literal_glob = SqlFn{ .sql = "REPLACE(REPLACE(REPLACE($1, '[', '[[]'), '*', '[*]'), '?', '[?]')" };

fn precedence(op: BinOp) u8 {
    return switch (op) {
        .or_ => 0,
        .and_ => 1,
        .eq, .ne, .lt, .le, .gt, .ge => compare_level,
        .add, .sub => 4,
        .mul, .div, .idiv, .mod => 5,
    };
}

fn level_of(e: Expr) u8 {
    return switch (e) {
        .bin => |b| precedence(b.op),
        .scoped => |x| level_of(x.expr),
        .not => 2,
        .is_null, .is_not_null, .in_list, .in_sub, .like, .sealed_like => compare_level,
        .exists => |x| if (x.negate) 2 else atom_level,
        else => atom_level,
    };
}

const SubForm = enum { list, exists, value }; // 条件里的子查询写在哪：IN (…)、EXISTS (…)、当一个值

const Printer = struct {
    a: mem.Allocator,
    d: *const Dialect,
    out: List(u8),
    params: List(Value),
    bound: []const Value = &.{}, // Expr.param(i) 的值（Select.bound）
    ic: ?*const Active = null, // 生效的拦截器（Expr.hook 按它展开；没有时只有内置的 softDelete）
    toggle: Toggle = .{}, // 没有会话（ic 是 null）时这条查询自己的开关（with_deleted）
    stmt_kind: ?StatementKind = null, // update / delete 语句：占位按这种语句展开（按条件改的条件是从查询翻来的）
    subs: []const Select = &.{}, // x in 子查询 的子查询（Select.subs）
    slots: []const TableAt = &.{}, // 子查询直接读的源换成的表（Select.slots）
    now: ?*const Select = null, // 正在写哪一层 SELECT
    scope: ?Expr = null, // 正在写的这一层的 where（分了表的按它裁剪）
    unioned: bool = false, // 写过分了表的 UNION ALL：不能锁行
    keys: []const DataKey = &.{}, // 会话上的数据密钥（Expr.seal 用）
    numbered: List(Numbered), // 已经编了号的参数：同一个参数再出现时用同一个号（分组键在 SELECT、HAVING、ORDER BY 里再写一遍，数据库才认出是同一个式子）
    inlined: List(ParamRef), // 分组键里用到的参数：占位符没有编号的方言写成字面量（Dialect.group_params_inline）
    recording: bool = false, // 正在找分组键里用到哪些参数：写出来的不要
    computing: bool = false, // 正在写比较、算式的两边
    dating: bool = false, // 正在写日期函数的参数
    clash: ?Sides = null, // 正在写插入的冲突子句
    written: []const u8 = "", // UPDATE / DELETE 的那张表（Dialect.wrap_subqueries 的方言）
    failed: ?[]const u8 = null,
    why: anyerror = error.unsupported, // failed 时报的错误

    // 冲突子句里的两行：已有的（式子里的别名是 alias）写成表名，要插入的写成 excluded / new（incoming 是正在写它）
    const Sides = struct { alias: []const u8, table: []const u8, incoming: bool = false };

    // 哪一份参数里的第几个（派生表、子查询各有自己的一份）
    const ParamRef = struct { of: [*]const Value, i: u32 };
    const Numbered = struct { ref: ParamRef, n: usize };

    fn put(self: *Printer, s: []const u8) void {
        self.out.append_slice(s);
    }

    fn ident(self: *Printer, name: []const u8) void {
        push_ident(&self.out, self.d, name);
    }

    // 子查询直接读的源是一条查询时，换成它的派生表
    fn settled(self: *Printer, t: TableRef) TableRef {
        if (t.slot == 0 or t.slot > self.slots.len) return t;
        var q = (self.slots[t.slot - 1].query ?? return t).*;
        q.alias = t.alias;
        return q;
    }

    // 这一层里叫 alias 的那张表是不是另一条查询（派生表、CTE）
    fn reads_query(self: *Printer, alias: []const u8) bool {
        const sel = self.now ?? return false;
        const is = |p: *Printer, t: TableRef, alias: []const u8| => {
            if (t.alias != alias) return false;
            const x = p.settled(t);
            return x.sub != null or x.cte != null;
        };
        if (is(self, sel.from, alias)) return true;
        for j in sel.joins { if (is(self, j.table, alias)) return true; }
        return false;
    }

    // 实体的表：会话上换的、这一处引用自己换的都算上
    fn place_of(self: *Printer, r: TableRef) TableAt {
        var t = if (self.ic) |ic| ic.table(r.name) else table_at(&.{}, r.name);
        if (r.at) |x| t = t.over(x.*);
        if (r.slot != 0 and r.slot <= self.slots.len) t = t.over(self.slots[r.slot - 1]);
        return t;
    }

    fn entity_table(self: *Printer, r: TableRef) TableAt {
        const t = self.place_of(r);
        if (t.raw) |x| {
            self.put("(");
            self.raw_text(x.text, x.args) catch |e| {
                self.why = e;
                self.fail("a raw source doesn't fit its arguments");
            };
            self.put(")");
            if (r.alias.len == 0) self.put(" eq_raw"); // 派生表要有名字；没有别名的单表查询，列也没有前缀
            return t;
        }
        if (!valid_link(t.link)) self.fail("a table link may only have letters, digits, '_', '$', '#' and '.'");
        push_table(&self.out, self.d, t);
        return t;
    }

    // 分了表的：按这一层分片键上的条件裁剪（on 是它自己的连接条件）。剩一张就写那一张，几张是 (SELECT 各列 FROM t_0 WHERE … UNION ALL …)
    fn sharded(self: *Printer, t: TableRef, on: ?Expr) ?TableAt {
        const m = t.of ?? return null;
        const at = self.place_of(t);
        const s = shard_of(m, at) ?? return null;
        var p = Prune.init(self.a, m, s, t.alias, self.bound);
        if (self.scope) |w| p.see(self.a, w);
        if (on) |x| p.see(self.a, x);
        const names = p.tables(self.a, at.name);
        if (names.len == 1) {
            const one = at.over(.{ .name = names[0] });
            push_table(&self.out, self.d, one);
            return one;
        }
        self.put("(");
        for name, k in names, [0..) {
            if (k != 0) self.put(" UNION ALL ");
            self.put("SELECT ");
            for f, i in m.fields, [0..) {
                if (i != 0) self.put(", ");
                self.ident(f.column);
            }
            self.put(" FROM ");
            push_table(&self.out, self.d, at.over(.{ .name }));
            if (t.alias.len != 0) {
                self.put(" ");
                self.put(t.alias);
            }
            for c, i in p.conds.items, [0..) {
                self.put(if (i == 0) " WHERE " else " AND ");
                self.expr(c);
            }
        }
        self.put(")");
        self.unioned = true;
        if (t.alias.len == 0) self.put(" eq_shards"); // 派生表要有名字；没有别名的单表查询，列也没有前缀
        var out = at;
        out.hint = ""; // 提示是给一张表的
        return out;
    }

    // UPDATE / DELETE 的那张表："t" AS t0 提示。分了表的由会话一张张写（写进了 ic 的对照表）
    fn target_table(self: *Printer, t: TableRef) void {
        if (self.place_of(t).raw != null) self.fail("rows of a raw source can't be written");
        if (t.of) |m| {
            if (shard_of(m, self.place_of(t)) != null) self.fail("a sharded table is written one table at a time");
        }
        const at = self.entity_table(t);
        if (t.alias.len != 0) {
            self.put(" AS ");
            self.put(t.alias);
        }
        self.hint(at);
    }

    // 一段原生 SQL，? 依次换成 vals
    fn raw_text(self: *Printer, text: []const u8, vals: []const RawArg) !void {
        var k: usize = 0;
        var in_quote = false;
        for ch in text {
            if (ch == '\'') in_quote = !in_quote;
            if (ch != '?' or in_quote) {
                self.out.push(ch);
                continue;
            }
            if (k >= vals.len) return error.placeholder_count;
            switch (vals[k]) {
                .ident => |name| self.ident(name),
                .value => |v| switch (v) {
                    .many => |m| {
                        if (m.len == 0) return error.empty_list;
                        for j in [0..m.len) {
                            if (j != 0) self.put(", ");
                            self.param(m.get(j));
                        }
                    },
                    else => self.param(v),
                },
            }
            k += 1;
        }
        if (k != vals.len) return error.placeholder_count;
    }

    fn hint(self: *Printer, t: TableAt) void {
        if (t.hint.len == 0) return;
        self.put(" ");
        self.put(t.hint);
    }

    fn param(self: *Printer, v: Value) void {
        self.params.push(v);
        const n = self.params.items.len;
        const cast = v == .dec and self.computing and self.d.text_decimals;
        if (cast) self.put("CAST(");
        defer if (cast) self.put(" AS NUMERIC)");
        // PG 的参数不带类型：$1 + 7 会当整数认、$1 + interval '…' 会当一段时间认，日期函数里的要写明
        const day = self.dating and self.d.placeholder == .dollar_n and v in .{ .date, .time, .datetime };
        if (day) self.put("CAST(");
        defer if (day) self.put(if (v == .date) " AS DATE)" else if (v == .time) " AS TIME)" else " AS TIMESTAMPTZ)");
        switch (self.d.placeholder) {
            .question => self.put("?"),
            .dollar_n => self.put(fmt.alloc_print(self.a, $"${n}")),
            .question_n => self.put(fmt.alloc_print(self.a, $"?{n}")),
        }
    }

    // IN 里的一项是不是一串值（参数或值是 Value.many）
    fn many_of(self: *Printer, e: Expr) ?Many {
        const v: Value = switch (e) {
            .value => |x| x,
            .param => |i| if (i < self.bound.len) self.bound[i] else return null,
            else => return null,
        };
        return switch (v) {
            .many => |m| m,
            else => null,
        };
    }

    // 运行时的参数
    fn bound_param(self: *Printer, i: u32, v: Value) void {
        if (v == .null_) return self.put("NULL");
        if (v == .many) { // 一串值当一个参数（IN 里的在别处展开）：数组
            if (!self.d.caps.arrays) return self.fail("this dialect has no arrays");
            return self.param(.{ .text = many_text(self.a, v.many) });
        }
        const ref = ParamRef{ .of = self.bound.ptr, .i };
        if (self.recording) self.inlined.push(ref);
        for x in self.inlined.items {
            if (x.of == ref.of and x.i == i) return self.literal(v);
        }
        if (self.d.placeholder == .question) return self.param(v);
        for x in self.numbered.items {
            if (x.ref.of != ref.of or x.ref.i != i) continue;
            self.put(if (self.d.placeholder == .dollar_n) "$" else "?");
            return self.put(fmt.alloc_print(self.a, $"{x.n}"));
        }
        self.param(v);
        self.numbered.push(.{ .ref, .n = self.params.items.len });
    }

    // 值写成 SQL 的字面量（写不了的照旧当参数）
    fn literal(self: *Printer, v: Value) void {
        switch (v) {
            .int => |x| self.put(fmt.alloc_print(self.a, $"{x}")),
            .float => |x| { // 最短的写法；没有小数点、指数的补 .0（不当成整数）
                const t = fmt.alloc_print(self.a, $"{x}");
                self.put(t);
                if (!t.contains(".")
                        and !t.contains("e")
                        and !t.contains("E")
                        and !t.contains("n")
                        and !t.contains("i"))
                    self.put(".0");
            },
            .boolean => |x| self.put(if (x) "TRUE" else "FALSE"),
            .text => |t| self.text(t),
            .date => |x| self.text(fmt.alloc_print(self.a, $"{x}")),
            .time => |x| self.text(fmt.alloc_print(self.a, $"{x}")),
            // 写成字面量的只有 MySQL（Dialect.group_params_inline）：它的 DATETIME 没有时区，存的是 UTC
            .datetime => |x| self.text(sql.plain_utc(self.a, x)),
            else => self.param(v),
        }
    }

    // 分组键里用到的参数记进 inlined（先把键写一遍，写出来的不要）；要在写 SELECT 的列以前调
    fn note_group_params(self: *Printer, sel: Select) void {
        if (!self.d.group_params_inline or sel.group.len == 0) return;
        const out = self.out.items.len;
        const params = self.params.items.len;
        self.recording = true;
        for g in sel.group { self.group_term(g); }
        self.recording = false;
        self.out.items = self.out.items[0..out];
        self.params.items = self.params.items[0..params];
    }

    // 字符串字面量：单引号翻倍；反斜杠是转义的方言里反斜杠也翻倍
    fn text(self: *Printer, t: []const u8) void {
        self.out.push('\'');
        for ch in t {
            if (ch == '\'' or (ch == '\\' and self.d.backslash_escapes)) self.out.push(ch);
            self.out.push(ch);
        }
        self.out.push('\'');
    }

    // (x COLLATE 规则)
    fn collate(self: *Printer, x: Expr, name: Expr) void {
        const rule = const_text(name);
        for ch in rule {
            if (!((ch >= 'a' and ch <= 'z')
                or (ch >= 'A' and ch <= 'Z')
                or (ch >= '0' and ch <= '9')
                or ch == '_'
                or ch == '-'
                or ch == '.'))
                return self.fail("a collation name may only have letters, digits, '_', '-' and '.'");
        }
        if (rule.len == 0) return self.fail("a collation name is a string literal");
        self.put("(");
        self.expr(x);
        self.put(" COLLATE ");
        if (self.d.quote_collation) self.ident(rule) else self.put(rule);
        self.put(")");
    }

    // 日期按格式写成文字（dates.format）：格式一段段换成方言的写法——to_char(x, 'YYYY"年"MM')、strftime('%Y年%m', x)、DATE_FORMAT(x, '%Y年%m')
    fn date_text(self: *Printer, x: Expr, pattern: Expr) void {
        const style = self.d.date_text;
        const fmt_text = const_text(pattern);
        if (fmt_text.len == 0) return self.fail("a date format is a string literal");
        var out = List(u8).init(self.a);
        defer out.deinit();
        var it = DatePattern{ .rest = fmt_text };
        while (it.next() catch return self.fail("not a date format")) |p| {
            const pg = style == .to_char;
            switch (p) {
                .year => out.append_slice(if (pg) "YYYY" else "%Y"),
                .month => out.append_slice(if (pg) "MM" else "%m"),
                .day => out.append_slice(if (pg) "DD" else "%d"),
                .hour => out.append_slice(if (pg) "HH24" else "%H"),
                .minute => out.append_slice(if (pg) "MI" else if (style == .strftime) "%M" else "%i"),
                .second => out.append_slice(if (pg) "SS" else if (style == .strftime) "%S" else "%s"),
                .text => |t| {
                    if (pg) out.push('"');
                    for ch in t {
                        if (pg and (ch == '"' or ch == '\\')) out.push('\\');
                        if (!pg and ch == '%') out.push('%');
                        out.push(ch);
                    }
                    if (pg) out.push('"');
                },
                // 不补零的、月份和星期的名字：几家的写法不一样，名字还跟着数据库的语言走——查出来以后用 to_text 写
                else => return self.fail("this date format is for to_text; in SQL use yyyy, MM, dd, HH, mm, ss"),
            }
        }
        self.put(switch (style) { .to_char => "to_char(", .strftime => "strftime(", .date_format => "DATE_FORMAT(" });
        if (style == .strftime) {
            self.text(out.items);
            self.put(", ");
            self.expr(x);
        } else {
            self.expr(x);
            self.put(", ");
            self.text(out.items);
        }
        self.put(")");
    }

    fn fail(self: *Printer, what: []const u8) void {
        if (self.failed == null) self.failed = what;
    }

    // query.incoming(b.copies)：要插入的那一行里的
    fn incoming(self: *Printer, x: Expr) void {
        const was = self.clash ?? {
            self.why = error.incoming_outside_on_conflict;
            return self.fail("query.incoming is the row being inserted: it goes after insert(…).on_conflict(…)");
        };
        self.clash.!.incoming = true;
        self.expr(x);
        self.clash = was;
    }

    // 冲突子句里要插入的那一行叫什么
    fn new_row(self: *const Printer) []const u8 {
        return switch (self.d.conflict) { .on_conflict => "excluded", .on_duplicate_key => "new" };
    }

    // SET 的一项
    fn assign(self: *Printer, s: Assign) void {
        self.ident(s.column);
        self.put(" = ");
        self.assigned(s);
    }

    fn assigned(self: *Printer, s: Assign) void {
        // 打九折存回两位小数的价格：PostgreSQL、MySQL 自己收成两位，SQLite 存着 0.225（2026-12-29）
        const rounds = s.scale != null and self.d.text_decimals and s.value not in .{ .param, .value };
        if (rounds) self.put("ROUND(");
        self.expr(s.value);
        if (rounds) self.put(fmt.alloc_print(self.a, $", {s.scale})"));
    }

    // 插入语句末尾的冲突子句。table：已有的那一行所在的表（冲突子句里光写表名，各家都认）
    fn on_clash(self: *Printer, x: *const Clash, table: []const u8) void {
        self.clash = .{ .alias = x.alias, .table };
        self.bound = x.bound;
        self.subs = x.subs;
        self.slots = x.slots;
        const where = if (x.where) |w| self.cond(w) else null;
        switch (self.d.conflict) {
            .on_conflict => {
                self.put(" ON CONFLICT (");
                for c, i in x.target, [0..) {
                    if (i != 0) self.put(", ");
                    self.ident(c);
                }
                if (x.sets.len == 0) return self.put(") DO NOTHING");
                self.put(") DO UPDATE SET ");
                for s, i in x.sets, [0..) {
                    if (i != 0) self.put(", ");
                    self.assign(s);
                }
                if (where) |w| {
                    self.put(" WHERE ");
                    self.expr(w);
                }
            },
            .on_duplicate_key => {
                self.put(" AS new ON DUPLICATE KEY UPDATE ");
                if (x.sets.len == 0) { // 没有别的可改：主键 = 主键，等于什么也不做（带上表名：有 AS new 时光写列名是有歧义的，MySQL 报 1052）
                    const same = col_of(x.alias, x.target[0]);
                    self.expr(same);
                    self.put(" = ");
                    return self.expr(same);
                }
                for s, i in x.sets, [0..) {
                    if (i != 0) self.put(", ");
                    const w = where ?? {
                        self.assign(s);
                        continue;
                    };
                    // 没有带条件的：一列一列判。从左往右赋值，条件看到的是前面已经改过的（clash_order 把它看的那一列排在最后）
                    self.ident(s.column);
                    self.put(" = IF(");
                    self.expr(w);
                    self.put(", ");
                    self.assigned(s);
                    self.put(", ");
                    self.expr(col_of(x.alias, s.column));
                    self.put(")");
                }
            },
        }
    }

    // @SqlFn 的模板：这个方言自己的，没有就用通用的
    fn native(self: *Printer, f: SqlFn, args: []const Expr) void {
        const own = if (self.d.name == "sqlite") f.sqlite
            else if (self.d.name == "postgres") f.postgres
            else if (self.d.name == "mysql") f.mysql
            else "";
        const tpl = if (own.len != 0) own else f.sql;
        if (tpl.len == 0)
            return self.fail(fmt.alloc_print(self.a, $"{self.d.name} has no SQL for this function (@SqlFn)"));
        self.template(tpl, args, &.{});
    }

    // 只收 32 位整数的地方：字面量、参数原样写（类型由库推），别的转一下
    fn int32(self: *Printer, e: Expr) void {
        if (e == .lit or e == .param or e == .value) return self.expr(e);
        const inner = if (e == .call and e.call.func == .cast_int) e.call.args[0] else e; // 已经写了 as usize 的：不转两遍
        self.put("CAST(");
        self.expr(inner);
        self.put(" AS INTEGER)");
    }

    // 模板：$1 / $2 换成参数
    // $1 起是参数，$o 是聚合里的 ORDER BY（没有就什么也不写）
    fn template(self: *Printer, tpl: []const u8, args: []const Expr, order: []const Order) void {
        var i: usize = 0;
        while (i < tpl.len) {
            if (tpl[i] == '$' and i + 1 < tpl.len and tpl[i + 1] >= '1' and tpl[i + 1] <= '9') {
                const k = (tpl[i + 1] - '1') as usize;
                const alone = (i > 0 and tpl[i - 1] == '(' or i > 1 and tpl[i - 2 .. i] == ", ") // 整个是一个实参：不用括号
                    and i + 2 < tpl.len and (tpl[i + 2] == ')' or tpl[i + 2] == ',');
                if (k >= args.len) self.fail("function template wants more arguments")
                else self.inside(args[k], if (alone) 0 else atom_level);
                i += 2;
            } else if (tpl[i..].starts_with("$o")) {
                self.order_by(order);
                i += 2;
            } else {
                self.out.push(tpl[i]);
                i += 1;
            }
        }
    }

    fn order_by(self: *Printer, order: []const Order) void {
        for o, i in order, [0..) {
            self.put(if (i == 0) " ORDER BY " else ", ");
            self.expr(o.expr);
            self.put(if (o.desc) " DESC" else " ASC");
        }
    }

    // on：连接的条件（inner / left join 的）
    fn table(self: *Printer, t0: TableRef, on: ?Expr) void {
        const t = self.settled(t0);
        if (t.json_array) |j| { // JSON 数组的元素当表：每个元素一行，列叫 value
            for seg in j.path {
                if (!safe_json_key(seg)) {
                    self.fail("a JSON path segment may only have letters, digits and '_'");
                    return;
                }
            }
            switch (self.d.json_style) {
                .sqlite => {
                    self.put("json_each(");
                    self.expr(j.col);
                    self.json_dollar_path(j.path);
                    self.put(")");
                },
                .postgres => {
                    self.put("jsonb_array_elements(");
                    self.expr(j.col);
                    self.put(" #> '{");
                    for seg, i in j.path, [0..) {
                        if (i != 0) self.put(",");
                        self.put(seg);
                    }
                    self.put("}')");
                },
                .mysql => {
                    self.put("JSON_TABLE(");
                    self.expr(j.col);
                    self.put(", '$");
                    for seg in j.path {
                        self.json_seg(seg);
                    }
                    self.put("[*]' COLUMNS (value JSON PATH '$'))");
                },
            }
            self.put(" ");
            self.put(t.alias);
            return;
        }
        var at = TableAt{};
        if (t.sub) |sub| {
            self.put("(");
            if (sub.outer_params) self.select_body(sub.*, false) else self.own_select(sub.*);
            self.put(")");
        } else if (t.cte != null) {
            self.ident(t.name);
        } else {
            at = self.sharded(t, on) ?? self.entity_table(t);
        }
        if (t.alias.len != 0) {
            self.put(" ");
            self.put(t.alias);
        }
        self.hint(at);
    }

    // 一条有自己的参数、IN 子查询、拦截器开关的查询（派生表、CTE、UNION 的成员、IN 的子查询）：写它的时候换成它那一份，连着它的 UNION
    fn own_select(self: *Printer, sel: Select) void {
        const bound = self.bound;
        const subs = self.subs;
        const slots = self.slots;
        const ic = self.ic;
        const toggle = self.toggle;
        self.bound = sel.bound;
        self.subs = sel.subs;
        self.slots = sel.slots;
        if (!sel.toggle.empty()) { // 开关叠在外面的上面
            self.toggle = toggle.then(sel.toggle);
            if (ic) |x| {
                const own = mem.create(self.a, Active);
                own.* = x.*;
                own.toggle = x.toggle.then(sel.toggle);
                own.check() catch self.fail("this query toggles an interceptor the session doesn't have");
                self.ic = own;
            }
        }
        self.select_body(sel, false);
        self.unions(sel.unions);
        self.bound = bound;
        self.subs = subs;
        self.slots = slots;
        self.ic = ic;
        self.toggle = toggle;
    }

    fn unions(self: *Printer, us: []const SetOp) void {
        for u in us {
            self.put(if (u.all) " UNION ALL " else " UNION ");
            self.own_select(u.sel.*);
        }
    }

    fn expr(self: *Printer, e: Expr) void {
        switch (e) {
            .col => |c| {
                if (self.clash) |x| if (c.table == x.alias) {
                    if (x.incoming) self.put(self.new_row()) else self.ident(x.table);
                    self.put(".");
                    return self.ident(c.name);
                };
                if (c.table.len != 0) {
                    self.put(c.table);
                    self.put(".");
                }
                self.ident(c.name);
            },
            .value => |v| {
                if (v == .null_) self.put("NULL") else self.param(v);
            },
            .lit => |v| self.literal(v), // 编译期定的（join_text 的分隔符：MySQL 的 SEPARATOR 不收占位符）
            .param => |i| {
                if (i as usize >= self.bound.len) {
                    self.fail("a query parameter has no value (Select.bound is too short)");
                    return;
                }
                self.bound_param(i, self.bound[i as usize]);
            },
            .scoped => |x| {
                const bound = mem.replace(&self.bound, x.bound);
                const subs = mem.replace(&self.subs, x.subs);
                const slots = mem.replace(&self.slots, x.slots);
                self.expr(x.expr);
                self.bound = bound;
                self.subs = subs;
                self.slots = slots;
            },
            .hook => |h| { // 单独出现（不在 AND 链里）：展开，没有条件写成恒真
                if (self.expand(h)) |c| self.expr(c) else self.put("1 = 1");
            },
            .having_key => |x| {
                const wrap = !self.d.having_expressions;
                if (wrap) self.put("MIN("); // 一组里都一样：最小的就是它
                self.expr(x.*);
                if (wrap) self.put(")");
            },
            .bin => |b| {
                // 同一种 AND / OR 连着的不加括号（照 easy-query-ts）；比较和算式的两边按优先级加
                if (b.op == .and_ or b.op == .or_) {
                    self.operand(b.lhs, b.op);
                    self.put(if (b.op == .and_) " AND " else " OR ");
                    self.operand(b.rhs, b.op);
                } else {
                    const was = mem.replace(&self.computing, true);
                    defer self.computing = was;
                    const p = precedence(b.op);
                    self.inside(b.lhs, if (p == compare_level) p + 1 else p); // 比较不能连着写
                    self.put(switch (b.op) {
                        .eq => " = ",
                        .ne => " <> ",
                        .lt => " < ",
                        .le => " <= ",
                        .gt => " > ",
                        .ge => " >= ",
                        .add => " + ",
                        .sub => " - ",
                        .mul => " * ",
                        .div => " / ",
                        .idiv => self.d.int_div,
                        .mod => " % ",
                        else => " ? ",
                    });
                    self.inside(b.rhs, p + 1); // a - (b - c)、a * (b / c)
                }
            },
            .not => |x| {
                self.put("NOT (");
                self.expr(x.*);
                self.put(")");
            },
            .is_null => |x| {
                self.inside(x.*, compare_level + 1);
                self.put(" IS NULL");
            },
            .is_not_null => |x| {
                self.inside(x.*, compare_level + 1);
                self.put(" IS NOT NULL");
            },
            .call => |c| {
                const once: []const u8 = switch (c.func) {
                    .count_distinct => "COUNT",
                    .sum_distinct => "SUM",
                    .avg_distinct => "AVG",
                    else => ""
                };
                if (once.len != 0) { // 三家一样：COUNT(DISTINCT x)
                    self.put(once);
                    self.put("(DISTINCT ");
                    self.expr(c.args[0]);
                    self.put(")");
                    return;
                }
                if (c.func == .collate and c.native == null) return self.collate(c.args[0], c.args[1]);
                if (c.func == .date_text and c.native == null) return self.date_text(c.args[0], c.args[1]);
                if (c.native) |n| if (n.sql == incoming_sql) return self.incoming(c.args[0]);
                if (c.native) |n| { // @SqlFn 的函数；外面加括号：模板里可以是算式
                    self.put("(");
                    self.native(n, c.args);
                    self.put(")");
                    return;
                }
                if (c.func == .join_text_distinct and self.d.comma_only_distinct and c.args[1].lit.text != ",")
                    return self.fail("this database joins distinct values with ',' only");
                if (self.d.func_sql(c.func)) |tpl| {
                    const was = mem.replace(&self.dating, of_dates(c.func));
                    defer self.dating = was;
                    return self.template(tpl, c.args, c.order);
                }
                const name = self.d.func_name(c.func) ?? {
                    self.fail(fmt.alloc_print(self.a, $"{self.d.name} has no function {c.func}"));
                    return;
                };
                self.put(name);
                self.put("(");
                for arg, i in c.args, [0..) {
                    if (i != 0) self.put(", ");
                    if (c.func == .substr and i != 0 and self.d.substr_int32) self.int32(arg) else self.expr(arg);
                }
                self.put(")");
            },
            .in_list => |l| {
                const was = mem.replace(&self.computing, true);
                defer self.computing = was;
                if (l.sel) |sub| {
                    self.inside(l.expr, compare_level + 1);
                    self.put(if (l.negate) " NOT IN (" else " IN (");
                    self.sub_select(sub, .list, false);
                    self.put(")");
                    return;
                }
                // 一串值（x in ids：参数是 Value.many）在这里展开成一个个占位符；算上展开以后一个也没有就是常量条件
                var total: usize = 0;
                for it in l.items {
                    total += if (self.many_of(it)) |m| m.len else 1;
                }
                if (total == 0) { // 空列表：常量条件
                    self.put(if (l.negate) "1 = 1" else "1 = 0");
                    return;
                }
                self.inside(l.expr, compare_level + 1);
                self.put(if (l.negate) " NOT IN (" else " IN (");
                var first = true;
                for it in l.items {
                    if (self.many_of(it)) |m| {
                        for k in [0..m.len) {
                            if (!first) self.put(", ");
                            first = false;
                            self.param(m.get(k));
                        }
                    } else {
                        if (!first) self.put(", ");
                        first = false;
                        self.expr(it);
                    }
                }
                self.put(")");
            },
            .like => |l| {
                const glob = self.d.glob;
                self.inside(l.expr, compare_level + 1);
                if (l.negate) self.put(" NOT");
                self.put(if (glob) " GLOB " else " LIKE ");
                if (l.pat) |pe| { // 找的是表达式：值里的特殊字符用 REPLACE 转义，前后用方言的拼接加通配符
                    const any = Expr{ .lit = .{ .text = if (glob) "*" else "%" } };
                    var pat = native_call(self.a, if (glob) literal_glob else literal_like, pe);
                    if (l.post) pat = call(self.a, .concat, &.{ pat, any });
                    if (l.pre) pat = call(self.a, .concat, &.{ any, pat });
                    self.expr(pat);
                    if (!glob) self.put(" ESCAPE '!'");
                    return;
                }
                var text = l.text;
                if (l.param) |i| { // 参数是 null 就是 NULL（条件不成立）
                    const v = if (i as usize < self.bound.len) self.bound[i as usize] else Value.null_;
                    if (v != .text) return self.put("NULL");
                    text = v.text;
                }
                self.param(.{ .text = like_pattern(self.a, text, l.pre, l.post, glob) });
                if (glob) return;
                self.put(" ESCAPE ");
                self.put(self.d.like_escape);
            },
            .exists => |x| {
                self.put(if (x.negate) "NOT EXISTS (" else "EXISTS (");
                self.sub_select(&x.sel, .exists, false);
                self.put(")");
            },
            .subquery => |s| {
                self.put("(");
                self.sub_select(s, .value, false);
                self.put(")");
            },
            .count_star => self.put("COUNT(*)"),
            .db_default => self.put("DEFAULT"),
            .as_bytes => |x| {
                const v: Value = switch (x.*) {
                    .value => |y| y,
                    .param => |i| if (i < self.bound.len) self.bound[i] else .null_,
                    else => unreachable, // bytes_side 只包参数和值
                };
                self.param(if (v == .text) .{ .bytes = v.text } else v);
            },
            .seal => |sl| { // 确定性加密的列和值比：值按同样的方法加密，比密文
                const v: Value = switch (sl.value) {
                    .value => |x| x,
                    .param => |i| if (i < self.bound.len) self.bound[i] else .null_,
                    else => {
                        self.fail("an encrypted column is compared with a value");
                        return;
                    },
                };
                switch (v) {
                    .null_ => self.param(v),
                    .text => |t| {
                        const key = find_key(self.keys, sl.key) ?? {
                            self.fail("the session has no data key for this encrypted column");
                            return;
                        };
                        self.param(.{ .text = if (sl.search) seal_searchable(self.a, key, sl.ad, t)
                            else seal_det(self.a, key, sl.ad, t) });
                    },
                    else => self.fail("an encrypted column is compared with text"),
                }
            },
            .sealed_like => |s| {
                const v: Value = switch (s.value) {
                    .value => |x| x,
                    .param => |i| if (i < self.bound.len) self.bound[i] else .null_,
                    else => .null_,
                };
                self.expr(s.col);
                self.put(" LIKE ");
                if (v != .text) return self.put("NULL"); // 搜 NULL：条件不成立
                const key = find_key(self.keys, s.key) ?? {
                    self.fail("the session has no data key for this encrypted column");
                    return;
                };
                const marks = grams(self.a, key, s.ad, v.text) ?? {
                    self.fail("searching an encrypted column takes at least 4 characters (2 wide ones)");
                    self.why = error.encrypted_search_too_short;
                    return;
                };
                const head: []const u8 = if (s.pre) "%" else "%|"; // | 后面就是第一段
                const tail: []const u8 = if (s.post) "%" else "";
                self.param(.{ .text = fmt.alloc_print(self.a, $"{head}{marks}{tail}") });
            },
            .window => |w| {
                self.native(w.sql, w.args);
                self.put(" OVER (");
                for p, i in w.partition, [0..) {
                    self.put(if (i == 0) "PARTITION BY " else ", ");
                    self.expr(p);
                }
                for o, i in w.order, [0..) {
                    self.put(if (i == 0) (if (w.partition.len != 0) " ORDER BY " else "ORDER BY ") else ", ");
                    self.expr(o.expr);
                    if (o.desc) self.put(" DESC");
                }
                if (w.frame.kind != .none) {
                    self.put(if (w.frame.kind == .rows) " ROWS BETWEEN " else " RANGE BETWEEN ");
                    self.frame_bound(w.frame.from);
                    self.put(" AND ");
                    self.frame_bound(w.frame.to);
                }
                self.put(")");
            },
            .json_edit => |j| self.json_edit(j),
            .json_get => |j| self.json_get(j),
            .in_sub => |s| {
                if (s.idx >= self.subs.len) {
                    self.fail("this statement doesn't carry its 'in' subqueries");
                    return;
                }
                const sub = &self.subs[s.idx];
                self.inside(s.expr, compare_level + 1);
                self.put(if (s.negate) " NOT IN (" else " IN (");
                self.sub_select(sub, .list, true);
                self.put(")");
            },
            .case_on => |c| {
                self.put("CASE ");
                self.expr(c.subject);
                for wv, i in c.whens, [0..) {
                    self.put(" WHEN ");
                    self.expr(wv);
                    self.put(" THEN ");
                    self.expr(c.thens[i]);
                }
                self.put(" ELSE ");
                self.expr(c.otherwise);
                self.put(" END");
            },
            .case_expr => |c| {
                self.put("CASE WHEN ");
                self.expr(c.cond);
                self.put(" THEN ");
                self.expr(c.then);
                self.put(" ELSE ");
                self.expr(c.otherwise);
                self.put(" END");
            },
        }
    }

    // 合并一个对象（路径空：整个文档；不空：取出那一处、合并、再写回去）
    fn json_merge(self: *Printer, j: *const JsonEditExpr, val: Value) void {
        const whole = j.path.len == 0;
        switch (self.d.json_style) {
            .sqlite, .mysql => {
                const my = self.d.json_style == .mysql;
                if (!whole) {
                    self.put(if (my) "JSON_SET(" else "json_set(");
                    self.expr(j.base);
                    self.json_dollar_path(j.path);
                    self.put(", ");
                }
                self.put(if (my) "JSON_MERGE_PATCH(" else "json_patch(");
                if (whole) {
                    self.expr(j.base);
                } else {
                    self.put(if (my) "JSON_EXTRACT(" else "json_extract(");
                    self.expr(j.base);
                    self.json_dollar_path(j.path);
                    self.put(")");
                }
                self.put(if (my) ", CAST(" else ", json(");
                self.param(val);
                self.put(if (my) " AS JSON))" else "))");
                if (!whole) self.put(")");
            },
            .postgres => {
                if (!whole) {
                    self.put("jsonb_set(");
                    self.expr(j.base);
                    self.put(", '{");
                    for seg, i in j.path, [0..) {
                        if (i != 0) self.put(",");
                        self.put(seg);
                    }
                    self.put("}', ");
                }
                self.put("(");
                if (whole) {
                    self.expr(j.base);
                } else {
                    self.put("(");
                    self.expr(j.base);
                    self.put(" #> '{");
                    for seg, i in j.path, [0..) {
                        if (i != 0) self.put(",");
                        self.put(seg);
                    }
                    self.put("}')");
                }
                self.put(" || CAST(");
                self.param(val);
                self.put(" AS jsonb))");
                if (!whole) self.put(")");
            },
        }
    }

    // JSON 列里一个路径上的值：SQLite json_extract（本来就按 JSON 的类型给）；PG #>> 取文本再按叶子的类型转；MySQL JSON_EXTRACT 再转
    fn json_get(self: *Printer, j: *const JsonGet) void {
        for seg in j.path {
            if (!safe_json_key(seg)) {
                self.fail("a JSON path segment may only have letters, digits and '_'");
                return;
            }
        }
        switch (self.d.json_style) {
            .sqlite => {
                if (j.path.len == 0) return self.expr(j.col); // json_each 的 value：标量已经是 SQL 的值，再 json_extract 就错了
                self.put("json_extract(");
                self.expr(j.col);
                self.json_dollar_path(j.path);
                self.put(")");
            },
            .postgres => {
                const cast: []const u8 = switch (j.kind) {
                    2 => "BIGINT",
                    3 => "DOUBLE PRECISION",
                    4 => "BOOLEAN",
                    else => "",
                };
                if (cast.len != 0) self.put("CAST(");
                self.put("(");
                self.expr(j.col);
                self.put(" #>> '{");
                for seg, i in j.path, [0..) {
                    if (i != 0) self.put(",");
                    self.put(seg);
                }
                self.put("}')");
                if (cast.len != 0) {
                    self.put(" AS ");
                    self.put(cast);
                    self.put(")");
                }
            },
            .mysql => { // JSON 里写着的 null 不是 SQL 的 NULL（SQLite、PostgreSQL 取出来就是）：NULLIF 换掉
                switch (j.kind) {
                    2, 3 => self.put("CAST(NULLIF(JSON_EXTRACT("),
                    4 => self.put("(NULLIF(JSON_EXTRACT("),
                    else => self.put("JSON_UNQUOTE(NULLIF(JSON_EXTRACT("),
                }
                self.expr(j.col);
                self.json_dollar_path(j.path);
                self.put("), CAST('null' AS JSON)");
                self.put(switch (j.kind) {
                    2 => ") AS SIGNED)",
                    3 => ") AS DOUBLE)",
                    4 => ") = true)",
                    else => "))",
                });
            },
        }
    }

    // , '$.a.b'
    fn json_dollar_path(self: *Printer, path: []const []const u8) void {
        self.put(", '$");
        for seg in path {
            self.json_seg(seg);
        }
        self.put("'");
    }

    // $ 路径的一段：全是数字的是数组的下标 [n]（p.settings.tags[0]），别的是 .名字
    fn json_seg(self: *Printer, seg: []const u8) void {
        var digits = seg.len != 0;
        for c in seg {
            if (c < '0' or c > '9') digits = false;
        }
        if (digits) {
            self.put("[");
            self.put(seg);
            self.put("]");
        } else {
            self.put(".");
            self.put(seg);
        }
    }

    // 改 JSON 的一部分：路径只认字母、数字、下划线（直接写进 SQL），值走参数（JSON 文本）
    fn json_edit(self: *Printer, j: *const JsonEditExpr) void {
        for seg in j.path {
            if (!safe_json_key(seg)) {
                self.fail("a JSON path segment may only have letters, digits and '_'");
                return;
            }
        }
        const val = Value{ .text = j.value };
        if (j.op == .merge) return self.json_merge(j, val);
        switch (self.d.json_style) {
            .sqlite, .mysql => {
                const my = self.d.json_style == .mysql;
                self.put(switch (j.op) {
                    .set, .merge => if (my) "JSON_SET(" else "json_set(",
                    .remove => if (my) "JSON_REMOVE(" else "json_remove(",
                    .append => if (my) "JSON_ARRAY_APPEND(" else "json_insert(",
                });
                self.expr(j.base);
                self.put(", '$");
                for seg in j.path {
                    self.json_seg(seg);
                }
                if (j.op == .append and !my) self.put("[#]"); // SQLite：数组的末尾
                self.put("'");
                if (j.op != .remove) {
                    self.put(if (my) ", CAST(" else ", json(");
                    self.param(val);
                    self.put(if (my) " AS JSON))" else "))");
                } else {
                    self.put(")");
                }
            },
            .postgres => {
                switch (j.op) {
                    .set, .append, .merge => {
                        self.put(if (j.op == .set) "jsonb_set(" else "jsonb_insert(");
                        self.expr(j.base);
                        self.put(", '{");
                        for seg, i in j.path, [0..) {
                            if (i != 0) self.put(",");
                            self.put(seg);
                        }
                        if (j.op == .append) self.put(",-1"); // 数组的最后一个后面
                        self.put("}', CAST(");
                        self.param(val);
                        self.put(if (j.op == .append) " AS jsonb), true)" else " AS jsonb))");
                    },
                    .remove => {
                        self.put("(");
                        self.expr(j.base);
                        self.put(" #- '{");
                        for seg, i in j.path, [0..) {
                            if (i != 0) self.put(",");
                            self.put(seg);
                        }
                        self.put("}')");
                    },
                }
            },
        }
    }

    fn frame_bound(self: *Printer, b: FrameBound) void {
        switch (b.kind) {
            .unbounded_preceding => self.put("UNBOUNDED PRECEDING"),
            .preceding => self.put(fmt.alloc_print(self.a, $"{b.n} PRECEDING")),
            .current_row => self.put("CURRENT ROW"),
            .following => self.put(fmt.alloc_print(self.a, $"{b.n} FOLLOWING")),
            .unbounded_following => self.put("UNBOUNDED FOLLOWING"),
        }
    }

    // 拦截器的占位按这条语句生效的拦截器展开成条件（AND 起来）；没有给 null
    fn expand(self: *Printer, h: *const Hook) ?Expr {
        if (self.reads_query(h.alias)) return null; // 里面那条查询自己加过（或者说了不加：with_deleted）
        var act = if (self.ic) |x| x.* else Active{ .toggle = self.toggle };
        for n in h.skip { act.toggle.add_skip(n); }
        return act.filters(self.a, h.meta, h.alias, self.stmt_kind ?? h.kind);
    }

    // WHERE / ON 的条件：顶层 AND 链里的占位先展开，展开成空的去掉（没有拦截器时 SQL 和原来一样，不多一个 1 = 1）
    fn cond(self: *Printer, e: Expr) ?Expr {
        switch (e) {
            .hook => |h| return self.expand(h),
            .scoped => |x| {
                const own = mem.create(self.a, Scoped);
                own.* = x.*;
                own.expr = self.cond(x.expr) ?? return null;
                return .{ .scoped = own };
            },
            .bin => |b| {
                if (b.op != .and_) return e;
                const l = self.cond(b.lhs) ?? return self.cond(b.rhs);
                const r = self.cond(b.rhs) ?? return l;
                return bin(self.a, .and_, l, r);
            },
            else => return e,
        }
    }

    fn where_clause(self: *Printer, w: ?Expr) void {
        const c = self.cond(w ?? return) ?? return;
        self.put(" WHERE ");
        self.expr(c);
    }

    // AND / OR 的操作数：是另一种 AND / OR 就加括号（占位先展开再看）
    fn operand(self: *Printer, e0: Expr, parent: BinOp) void {
        const e = self.shown(e0);
        const own = if (e == .scoped) e.scoped.expr else e;
        const mixed = own == .bin and (own.bin.op == .and_ or own.bin.op == .or_) and own.bin.op != parent;
        self.inside(e, if (mixed) atom_level else 0);
    }

    // 写 e，外面要求的优先级是 level：e 自己的更低就加括号
    fn inside(self: *Printer, e0: Expr, level: u8) void {
        const e = self.shown(e0);
        const wrap = level_of(e) < level;
        if (wrap) self.put("(");
        self.expr(e);
        if (wrap) self.put(")");
    }

    // 拦截器的占位换成这次展开出来的条件
    fn shown(self: *Printer, e: Expr) Expr {
        return if (e == .hook) self.expand(e.hook) ?? .{ .lit = .{ .boolean = true } } else e;
    }

    // EXISTS 里的子查询：select 的列是常量 1；标量子查询：列照常渲染（COUNT(*) 加上 AS "v"）
    // WITH [RECURSIVE] a(列…) AS (…), b(…) AS (…)：这条语句（from、join、派生表、UNION 的成员里）用到的 CTE，依赖的排在前面、同名的只写一次
    fn with_clause(self: *Printer, sel: Select) void {
        var all = List(*const CteDef).init(self.a);
        defer all.deinit();
        collect_ctes(&all, sel, null);
        if (all.items.len == 0) return;
        var rec = false;
        for c in all.items {
            if (c.step != null) rec = true;
        }
        self.put(if (rec) "WITH RECURSIVE " else "WITH ");
        for c, i in all.items, [0..) {
            if (i != 0) self.put(", ");
            self.ident(c.name);
            self.put("(");
            for n, k in c.names, [0..) {
                if (k != 0) self.put(", ");
                self.ident(n);
            }
            self.put(") AS (");
            if (c.rows) |*r| self.given(r) else self.own_select(c.sel);
            if (c.step) |st| {
                self.put(" UNION ALL ");
                self.own_select(st);
            }
            self.put(")");
        }
        self.put(" ");
    }

    // 内存里的一串行：VALUES (?, ?), (?, ?)（MySQL 每行前面要写 ROW）；一行都没有时是一条没有结果的 SELECT，列还在
    fn given(self: *Printer, r: *const GivenRows) void {
        const typed = self.d.placeholder == .dollar_n; // PostgreSQL 的参数自己不带类型：每个都说是什么
        const empty = r.values.len == 0;
        const nulls = #splat([1]Value, .null_);
        self.put(if (empty) "SELECT " else "VALUES ");
        for i in [0..if (empty) r.types.len else r.values.len) {
            const k = i % r.types.len;
            if (k != 0) self.put(", ") else if (!empty) {
                if (i != 0) self.put("), ");
                self.put(self.d.row_word);
                self.put("(");
            }
            if (typed) self.put("CAST(");
            self.param(if (empty) nulls[0] else r.values[i]);
            if (typed) { self.put(" AS "); self.put(self.d.type_name(r.types[k])); self.put(")"); }
        }
        self.put(if (empty) " FROM (SELECT 1 AS one) AS eq_none WHERE 1 = 0" else ")");
    }

    // SELECT [/*+ 提示 */] [DISTINCT [ON (…)]]
    fn select_head(self: *Printer, sel: Select, exists_form: bool) void {
        self.put("SELECT ");
        if (sel.hint.len != 0) {
            self.put("/*+ ");
            self.put(sel.hint);
            self.put(" */ ");
        }
        if (exists_form) return;
        if (sel.distinct_on.len != 0) {
            if (!self.d.caps.distinct_on) return self.fail("this dialect has no DISTINCT ON");
            self.put("DISTINCT ON (");
            for k, i in sel.distinct_on, [0..) {
                if (i != 0) self.put(", ");
                self.expr(k);
            }
            self.put(") ");
        } else if (sel.distinct_rows) {
            self.put("DISTINCT ");
        }
    }

    // 条件里的子查询；own：参数是它自己的一份。MySQL 不让 UPDATE / DELETE 里的子查询读正在写的那张表，IN 的子查询也不能带 LIMIT：
    // 多套一层派生表，先算好再比（NO_MERGE：不然优化器又把它拆开、照样报错）
    fn sub_select(self: *Printer, sel: *const Select, form: SubForm, own: bool) void {
        const cut = form == .list and (sel.limit != null or sel.offset != null);
        const wrapped = self.d.wrap_subqueries and (cut or (self.written.len != 0 and reads(sel, self.written)));
        const was = self.written;
        defer self.written = was;
        if (wrapped) {
            self.written = "";
            self.put(if (form == .exists) "SELECT /*+ NO_MERGE(eq_d) */ 1 FROM ("
                else "SELECT /*+ NO_MERGE(eq_d) */ * FROM (");
        }
        if (own) self.own_select(sel.*) else self.select_body(sel.*, form == .exists);
        if (wrapped) self.put(") eq_d");
    }

    fn select_body(self: *Printer, sel: Select, exists_form: bool) void {
        self.note_group_params(sel);
        self.select_head(sel, exists_form);
        if (exists_form) {
            self.put("1");
        } else {
            for it, i in sel.items, [0..) {
                if (i != 0) self.put(", ");
                if (self.bare_number(it.expr)) |v| self.literal(v)
                else if (!self.null_from_header(it.expr)) self.expr(it.expr);
                if (it.alias.len != 0) {
                    self.put(" AS ");
                    self.ident(it.alias);
                } else if (sel.items.len == 1) {
                    self.put(" AS ");
                    self.ident("v");
                }
            }
        }
        self.from_tail(sel);
    }

    // 选出来的“这一列有没有值”（Dialect.null_by_type）：写了给 true
    fn null_from_header(self: *Printer, e: Expr) bool {
        if (!self.d.null_by_type) return false;
        const x = switch (e) { .is_null => |x| x, .is_not_null => |x| x, else => return false };
        if (x.* != .col) return false;
        self.put("typeof(");
        self.expr(x.*);
        self.put(if (e == .is_null) ") = 'null'" else ") <> 'null'");
        return true;
    }

    // PostgreSQL 的参数自己没有类型：单独选出来的一个数会被当成文本（递归查询的起点 `0 AS deep`，接下去 `deep + 1` 就报错）。
    // 数和真假直接写进语句里（没有拼进别人给的文字，不怕注入）；别的方言参数带着类型，照旧
    fn bare_number(self: *Printer, e: Expr) ?Value {
        if (self.d.placeholder != .dollar_n) return null;
        const v: Value = switch (e) {
            .value => |x| x,
            .param => |i| if (i < self.bound.len) self.bound[i] else return null,
            else => return null,
        };
        return switch (v) {
            .int, .float, .boolean => v,
            else => null,
        };
    }

    // 按常量分组是全部一组。直接写常量不行：整数会被当成“第几列”（MySQL 的参数也是），PostgreSQL 不收别的常量
    fn group_term(self: *Printer, g: Expr) void {
        const fixed = g == .lit or ((g == .param or g == .value) and self.d.placeholder == .question);
        if (!fixed) return self.expr(g);
        self.put("(");
        self.expr(g);
        self.put(" IS NULL)");
    }

    fn joins(self: *Printer, js: []const Join) void {
        for j in js {
            self.put(switch (j.kind) {
                .inner => " INNER JOIN ",
                .left => " LEFT JOIN ",
                .right => " RIGHT JOIN ",
                .full => " FULL JOIN ",
            });
            self.table(j.table, if (j.kind == .inner or j.kind == .left) j.on else null);
            self.put(" ON ");
            if (self.cond(j.on)) |c| self.expr(c) else self.put("1 = 1");
        }
    }

    fn from_tail(self: *Printer, sel: Select) void {
        const above = mem.replace(&self.now, &sel);
        defer self.now = above;
        if (sel.from.name.len == 0 and sel.from.sub == null and sel.from.cte == null and sel.from.json_array == null)
            return; // SELECT 1：没有表
        self.put(" FROM ");
        const scope = self.scope; // 分片键的条件只看这一层的
        self.scope = sel.where;
        defer self.scope = scope;
        self.table(sel.from, null);
        self.joins(sel.joins);
        self.where_clause(sel.where);
        if (sel.group.len != 0) {
            self.put(" GROUP BY ");
            const std_style = sel.group_mode != .plain and self.d.grouping == .standard;
            if (sel.group_mode != .plain) {
                if (self.d.grouping == .none) self.fail(fmt.alloc_print(self.a, $"{self.d.name} has no ROLLUP / CUBE"));
                if (sel.group_mode == .cube and self.d.grouping == .mysql)
                    self.fail("MySQL has no CUBE (only WITH ROLLUP)");
            }
            if (std_style) self.put(if (sel.group_mode == .rollup) "ROLLUP(" else "CUBE(");
            for g, i in sel.group, [0..) {
                if (i != 0) self.put(", ");
                self.group_term(g);
            }
            if (std_style) self.put(")");
            if (sel.group_mode == .rollup and self.d.grouping == .mysql) self.put(" WITH ROLLUP");
        }
        if (sel.having) |h| {
            self.put(" HAVING ");
            self.expr(h);
        }
        self.order_by(sel.order);
        if (sel.limit) |n| {
            self.put(fmt.alloc_print(self.a, $" LIMIT {n}"));
        } else if (sel.offset != null and self.d.offset_needs_limit) {
            self.put(" LIMIT ");
            self.put(self.d.no_limit);
        }
        if (sel.offset) |n| self.put(fmt.alloc_print(self.a, $" OFFSET {n}"));
    }
};

// sel 的 FROM、JOIN（连同派生表、CTE、UNION 的成员）里有没有表 name；条件里的子查询轮到它自己写时再看
fn reads(sel: *const Select, name: []const u8) bool {
    if (table_reads(&sel.from, name)) return true;
    for *j in sel.joins { if (table_reads(&j.table, name)) return true; }
    for u in sel.unions { if (reads(u.sel, name)) return true; }
    return false;
}

fn table_reads(t: *const TableRef, name: []const u8) bool {
    if (t.sub) |s| return reads(s, name);
    const c = t.cte ?? return t.name == name;
    if (reads(&c.sel, name)) return true;
    const st = if (c.step) |*x| x else return false;
    if (st.from.cte == null and table_reads(&st.from, name)) return true;
    for *j in st.joins { if (j.table.cte != c and table_reads(&j.table, name)) return true; }
    return false;
}

// sel 里用到的 CTE（先收它依赖的）；self_ref 是正在收的那个递归 CTE（step 里引用它自己，不再往下走）
fn collect_ctes(out: *List(*const CteDef), sel: Select, self_ref: ?*const CteDef) void {
    collect_table(out, sel.from, self_ref);
    for j in sel.joins {
        collect_table(out, j.table, self_ref);
    }
    for u in sel.unions {
        collect_ctes(out, u.sel.*, self_ref);
    }
    for x in sel.subs { collect_ctes(out, x, self_ref); } // x in 另一条查询
    for x in sel.slots { if (x.query) |q| collect_table(out, q.*, self_ref); }
    if (sel.where) |w| collect_expr(out, w, self_ref); // 条件里的子查询（x IN (SELECT … FROM cte)）用到的也提到顶上的 WITH
}

fn collect_expr(out: *List(*const CteDef), e: Expr, self_ref: ?*const CteDef) void {
    switch (e) {
        .bin => |b| {
            collect_expr(out, b.lhs, self_ref);
            collect_expr(out, b.rhs, self_ref);
        },
        .not => |x| collect_expr(out, x.*, self_ref),
        .scoped => |x| {
            collect_expr(out, x.expr, self_ref);
            for s in x.subs { collect_ctes(out, s, self_ref); }
            for s in x.slots { if (s.query) |q| collect_table(out, q.*, self_ref); }
        },
        .in_list => |l| {
            if (l.sel) |s| collect_ctes(out, s.*, self_ref);
        },
        .exists => |x| collect_ctes(out, x.sel, self_ref),
        .subquery => |s| collect_ctes(out, s.*, self_ref),
        else => {},
    }
}

fn collect_table(out: *List(*const CteDef), t: TableRef, self_ref: ?*const CteDef) void {
    if (t.sub) |s| collect_ctes(out, s.*, self_ref);
    const c = t.cte ?? return;
    if (self_ref) |r| {
        if (r == c) return;
    }
    for x in out.items {
        if (x == c or x.name == c.name) return;
    }
    collect_ctes(out, c.sel, c);
    if (c.step) |st| collect_ctes(out, st, c);
    out.push(c);
}

// 编译期定的文字参数（日期的格式、排序规则的名字）；不是的给空串
fn const_text(e: Expr) []const u8 {
    return switch (e) {
        .value, .lit => |v| if (v == .text) v.text else "",
        else => "",
    };
}

pub fn select(a: mem.Allocator, d: Dialect, sel: Select) !Rendered {
    var p = Printer{
        .a = a,
        .d = &d,
        .out = List(u8).init(a),
        .params = List(Value).init(a),
        .numbered = .init(a),
        .inlined = .init(a),
        .bound = sel.bound,
        .ic = sel.ic,
        .toggle = sel.toggle,
        .subs = sel.subs,
        .slots = sel.slots,
        .keys = sel.keys,
        .stmt_kind = sel.as_kind
    };
    p.with_clause(sel);
    p.note_group_params(sel);
    p.select_head(sel, false);
    for it, i in sel.items, [0..) {
        if (i != 0) p.put(", ");
        if (!p.null_from_header(it.expr)) p.expr(it.expr);
        if (it.alias.len != 0) {
            p.put(" AS ");
            p.ident(it.alias);
        } else if (sel.auto_alias) {
            p.put(" AS ");
            p.ident(fmt.alloc_print(a, $"c{i}"));
        }
    }
    p.from_tail(sel);
    p.unions(sel.unions);
    if (sel.lock != .none) {
        if (p.unioned)
            p.fail("rows of several sharded tables can't be locked in one query: add a condition on the sharding key");
        if (!d.caps.row_locks) p.fail(fmt.alloc_print(a, $"{d.name} has no row locks (FOR UPDATE)"));
        if ((sel.lock == .no_key_update or sel.lock == .key_share) and !d.caps.key_locks)
            p.fail(fmt.alloc_print(a, $"{d.name} has no FOR NO KEY UPDATE / FOR KEY SHARE"));
        p.put(switch (sel.lock) {
            .update => " FOR UPDATE",
            .update_nowait => " FOR UPDATE NOWAIT",
            .update_skip_locked => " FOR UPDATE SKIP LOCKED",
            .share => " FOR SHARE",
            .no_key_update => " FOR NO KEY UPDATE",
            .key_share => " FOR KEY SHARE",
            .none => "",
        });
    }
    return finish(&p);
}

fn finish(p: *Printer) !Rendered {
    if (p.failed) |why| {
        _ = why;
        return p.why;
    }
    if (p.params.items.len > p.d.max_params) return error.too_many_params;
    return .{ .sql = p.out.items, .params = p.params.items };
}

/// 标识符加方言的引号（引号字符翻倍）
/// 原生 SQL 里的标识符（表名、列名）：按方言加引号写进去，不当参数
pub const Ident = struct { name: []const u8 };

pub const RawArg = union(enum) { value: Value, ident: []const u8 };

/// 原生 SQL（对照 easy-query-ts 的 db.sql）：text 里的 ? 依次换成 args 的元素——值换成方言的占位符（参数），切片展开成 ?, ?, …（空的报 empty_list：
/// 不发 IN () 这种坏语句），Ident 写成加了引号的标识符。单引号的字符串里的 ? 不算；? 和 args 的个数对不上报 placeholder_count
pub fn raw(a: mem.Allocator, d: Dialect, text: []const u8, args: $A) !Rendered {
    const vals = raw_args(a, args);
    var p = Printer{
        .a = a,
        .d = &d,
        .out = List(u8).init(a),
        .params = List(Value).init(a),
        .numbered = .init(a),
        .inlined = .init(a)
    };
    try p.raw_text(text, vals);
    return finish(&p);
}

/// 一组值（元组）变成原生 SQL 的参数
pub fn raw_args(a: mem.Allocator, args: $A) []RawArg {
    const vals = mem.alloc(a, RawArg, #fields(A).len);
    for f, i in #fields(A), [0..) {
        if (f.type == Ident) {
            vals[i] = .{ .ident = #field(args, f.name).name };
        } else {
            vals[i] = .{ .value = value_of(#field(args, f.name)) };
        }
    }
    return vals;
}

pub fn quote_ident(a: mem.Allocator, d: Dialect, name: []const u8) []const u8 {
    var out = List(u8).init(a);
    push_ident(&out, &d, name);
    return out.to_owned_slice();
}

/// 写语句后面接上 RETURNING：把动到的行读回来。items 的列不带别名（只有一张表）
pub fn returning(a: mem.Allocator, d: Dialect, r: Rendered, items: []const SelectItem) !Rendered {
    var p = Printer{
        .a = a,
        .d = &d,
        .out = List(u8).init(a),
        .params = List(Value).init(a),
        .numbered = .init(a),
        .inlined = .init(a)
    };
    p.put(r.sql);
    p.put(" RETURNING ");
    for x, i in items, [0..) {
        if (i != 0) p.put(", ");
        p.expr(x.expr);
    }
    const out = try finish(&p);
    return .{ .sql = out.sql, .params = r.params };
}

/// UPDATE "t" AS t0 SET "a" = <表达式>, … [FROM …] [WHERE …]
pub fn update(a: mem.Allocator, d: Dialect, u: Update) !Rendered {
    var p = Printer{
        .a = a,
        .d = &d,
        .out = List(u8).init(a),
        .params = List(Value).init(a),
        .numbered = .init(a),
        .inlined = .init(a),
        .bound = u.bound,
        .subs = u.subs,
        .slots = u.slots,
        .ic = u.ic,
        .stmt_kind = .update,
        .written = u.table.name
    };
    p.put("UPDATE ");
    p.target_table(u.table);
    p.put(" SET ");
    for s, i in u.sets, [0..) {
        if (i != 0) p.put(", ");
        p.assign(s);
    }
    if (u.from) |f| {
        p.put(" FROM ");
        p.table(f.table, null);
        p.joins(f.joins);
    }
    p.where_clause(u.where);
    return finish(&p);
}

/// DELETE FROM "t" AS t0 [WHERE …]
pub fn delete(a: mem.Allocator, d: Dialect, x: Delete) !Rendered {
    var p = Printer{
        .a = a,
        .d = &d,
        .out = List(u8).init(a),
        .params = List(Value).init(a),
        .numbered = .init(a),
        .inlined = .init(a),
        .bound = x.bound,
        .subs = x.subs,
        .slots = x.slots,
        .ic = x.ic,
        .stmt_kind = .delete,
        .written = x.table.name
    };
    p.put("DELETE FROM ");
    p.target_table(x.table);
    p.where_clause(x.where);
    return finish(&p);
}

/// INSERT INTO "t" ("a", "b") VALUES (?, ?), (?, ?)；一条语句的参数不超过方言的 max_params，多出来的行拆成后面的语句
pub fn insert(a: mem.Allocator, d: Dialect, ins: Insert) ![]Rendered {
    var out = List(Rendered).init(a);
    if (!d.default_in_values and has_default(ins.rows)) return insert_runs(a, d, ins);
    const per_row = ins.columns.len;
    if (per_row == 0 or ins.rows.len == 0) return out.to_owned_slice();
    const extra = if (ins.clash) |x| clash_params(x) else 0; // 冲突子句里的参数每条语句都有一份
    var rows_per: usize = (d.max_params as usize -| extra) / per_row;
    if (rows_per == 0) rows_per = 1;
    const packet = if (ins.max_packet != 0) ins.max_packet else d.max_packet;
    var at: usize = 0;
    while (at < ins.rows.len) {
        var end = #min(at + rows_per, ins.rows.len);
        if (packet != 0) { // 估着留四分之一：语句的文本、协议的开销；一行就超了也得发，由服务器报
            var bytes: usize = 0;
            for r, k in ins.rows[at..end], [0..) {
                bytes += row_bytes(r);
                if (k != 0 and bytes > packet / 4 * 3) {
                    end = at + k;
                    break;
                }
            }
        }
        var p = Printer{
            .a = a,
            .d = &d,
            .out = List(u8).init(a),
            .params = List(Value).init(a),
            .numbered = .init(a),
            .inlined = .init(a),
            .ic = ins.ic
        };
        p.put("INSERT INTO ");
        _ = p.entity_table(.{ .name = ins.table });
        p.put(" (");
        for c, i in ins.columns, [0..) {
            if (i != 0) p.put(", ");
            p.ident(c);
        }
        p.put(") VALUES ");
        for row, k in ins.rows[at..end], [0..) {
            if (k != 0) p.put(", ");
            p.put("(");
            for v, i in row, [0..) {
                if (i != 0) p.put(", ");
                p.expr(v);
            }
            p.put(")");
        }
        if (ins.clash) |x| p.on_clash(x, p.place_of(.{ .name = ins.table }).name);
        out.push(try finish(&p));
        at = end;
    }
    return out.to_owned_slice();
}

fn clash_params(x: *const Clash) usize {
    var n = x.bound.len;
    for s in x.sets { n += if (s.value == .value) 1 else 0; }
    return n + 8; // 条件里、式子里直接写着的值：估着留几个
}

// 一行的参数大约几个字节
fn row_bytes(row: []const Expr) usize {
    var n: usize = 0;
    for e in row {
        n += 16;
        const v = if (e == .call and e.call.native != null and e.call.args.len == 1) e.call.args[0] else e; // 库里转换的列：值在里面
        if (v != .value) continue;
        n += switch (v.value) {
            .text, .bytes => |t| t.len,
            else => 16,
        };
    }
    return n;
}

fn has_default(rows: []const []const Expr) bool {
    for r in rows {
        for v in r {
            if (v == .db_default) return true;
        }
    }
    return false;
}

// VALUES 里不认 DEFAULT 的方言：挨着的、用默认值的列一样的行合成一条，不写那几列（行的先后不变）；全用默认值的行是 INSERT … DEFAULT VALUES
fn insert_runs(a: mem.Allocator, d: Dialect, ins: Insert) ![]Rendered {
    var out = List(Rendered).init(a);
    var at: usize = 0;
    while (at < ins.rows.len) {
        const first = ins.rows[at];
        var end = at + 1;
        while (end < ins.rows.len and same_defaults(first, ins.rows[end])) end += 1;
        var columns = List([]const u8).init(a);
        for c, i in ins.columns, [0..) {
            if (first[i] != .db_default) columns.push(c);
        }
        if (columns.items.len == 0) {
            const one = Rendered{
                .sql = fmt.alloc_print(
                    a,
                    $"INSERT INTO {table_sql(a, d, if (ins.ic) |ic| ic.table(ins.table) else table_at(&.{}, ins.table))} DEFAULT VALUES"
                ),
                .params = &.{}
            };
            for _ in [at..end) { out.push(one); }
        } else {
            const rows = mem.alloc(a, []const Expr, end - at);
            for *r, k in rows, [0..) {
                var vals = List(Expr).init(a);
                for v in ins.rows[at + k] {
                    if (v != .db_default) vals.push(v);
                }
                r.* = vals.to_owned_slice();
            }
            out.append_slice(try insert(a, d, .{
                .table = ins.table,
                .columns = columns.to_owned_slice(),
                .rows,
                .ic = ins.ic,
                .max_packet = ins.max_packet, .clash = ins.clash
            }));
        }
        at = end;
    }
    return out.to_owned_slice();
}

fn same_defaults(x: []const Expr, y: []const Expr) bool {
    for v, i in x, [0..) {
        if ((v == .db_default) != (y[i] == .db_default)) return false;
    }
    return true;
}

// JSON 路径的一段能不能直接写进 SQL：只有字母、数字、下划线
fn safe_json_key(s: []const u8) bool {
    if (s.len == 0) return false;
    for c in s {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

// 头一个参数是日期、时刻的函数
fn of_dates(f: Func) bool {
    return switch (f) {
        .add_days, .add_months, .to_days, .ts_add_seconds, .ts_add_months, .ts_seconds_between, .ts_time_of_day,
        .day_of_year, .weekday, .year, .month, .day, .hour, .minute, .second => true,
        else => false,
    };
}
