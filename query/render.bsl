//*
把 Plan 渲染成 SQL 文本 + 参数（方言给引号、占位符、函数名、分页的写法）。
    var r = try render.select(a, dialect.sqlite, sel);     // r.sql、r.params
*//

import std.core.collections.{List};
import std.core.mem;
import std.core.fmt;
import .plan.{Value, Expr, Select};
import .dialect.{Dialect};

pub const Rendered = struct { sql: []const u8, params: []const Value };

const Printer = struct {
    a: mem.Allocator,
    d: *const Dialect,
    out: List(u8),
    params: List(Value),
    failed: ?[]const u8 = null,

    fn put(self: *Printer, s: []const u8) void {
        self.out.append_slice(s);
    }

    fn ident(self: *Printer, name: []const u8) void {
        self.out.push(self.d.quote_open);
        for ch in name {
            if (ch == self.d.quote_close) self.out.push(ch); // 引号字符翻倍
            self.out.push(ch);
        }
        self.out.push(self.d.quote_close);
    }

    fn param(self: *Printer, v: Value) void {
        self.params.push(v);
        const n = self.params.items.len;
        switch (self.d.placeholder) {
            .question => self.put("?"),
            .dollar_n => self.put(fmt.alloc_print(self.a, $"${n}")),
            .question_n => self.put(fmt.alloc_print(self.a, $"?{n}")),
        }
    }

    fn fail(self: *Printer, what: []const u8) void {
        if (self.failed == null) self.failed = what;
    }

    fn expr(self: *Printer, e: Expr) void {
        switch (e) {
            .col => |c| {
                if (c.table.len != 0) {
                    self.ident(c.table);
                    self.put(".");
                }
                self.ident(c.name);
            },
            .value => |v| {
                if (v == .null_) self.put("NULL") else self.param(v);
            },
            .bin => |b| {
                self.put("(");
                self.expr(b.lhs);
                self.put(switch (b.op) {
                    .eq => " = ",
                    .ne => " <> ",
                    .lt => " < ",
                    .le => " <= ",
                    .gt => " > ",
                    .ge => " >= ",
                    .and_ => " AND ",
                    .or_ => " OR ",
                    .add => " + ",
                    .sub => " - ",
                    .mul => " * ",
                    .div => " / ",
                    .like => " LIKE ",
                });
                self.expr(b.rhs);
                self.put(")");
            },
            .not => |x| {
                self.put("(NOT ");
                self.expr(x.*);
                self.put(")");
            },
            .is_null => |x| {
                self.put("(");
                self.expr(x.*);
                self.put(" IS NULL)");
            },
            .is_not_null => |x| {
                self.put("(");
                self.expr(x.*);
                self.put(" IS NOT NULL)");
            },
            .call => |c| {
                const name = self.d.func_name(c.func) ?? {
                    self.fail(fmt.alloc_print(self.a, $"{self.d.name} has no function {c.func}"));
                    return;
                };
                self.put(name);
                self.put("(");
                for arg, i in c.args, [0..) {
                    if (i != 0) self.put(", ");
                    self.expr(arg);
                }
                self.put(")");
            },
        }
    }
};

pub fn select(a: mem.Allocator, d: Dialect, sel: Select) !Rendered {
    var p = Printer{ .a = a, .d = &d, .out = List(u8).init(a), .params = List(Value).init(a) };
    p.put("SELECT ");
    for it, i in sel.items, [0..) {
        if (i != 0) p.put(", ");
        p.expr(it.expr);
        if (it.alias.len != 0) {
            p.put(" AS ");
            p.ident(it.alias);
        }
    }
    p.put(" FROM ");
    p.ident(sel.from);
    if (sel.where) |w| {
        p.put(" WHERE ");
        p.expr(w);
    }
    if (sel.order.len != 0) {
        p.put(" ORDER BY ");
        for o, i in sel.order, [0..) {
            if (i != 0) p.put(", ");
            p.expr(o.expr);
            if (o.desc) p.put(" DESC");
        }
    }
    if (sel.limit) |n| {
        p.put(fmt.alloc_print(a, $" LIMIT {n}"));
    } else if (sel.offset != null and d.offset_needs_limit) {
        p.put(" LIMIT -1");
    }
    if (sel.offset) |n| p.put(fmt.alloc_print(a, $" OFFSET {n}"));
    if (p.failed) |why| {
        _ = why;
        return error.unsupported;
    }
    return .{ .sql = p.out.items, .params = p.params.items };
}
