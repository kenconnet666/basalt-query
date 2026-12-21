//*
嵌套投影的执行（select 里 `.posts = from p in u.posts select …`）：主查询多选了一列父键，这里按它再发一条子查询
（where 外键 IN (所有父键)），子行按外键拼回各自的父行的 Nested 字段里——两条查询，不是 N+1。
各数据库的适配包给一个 Ops（编译期的）：
    Ops.dialect                                 方言
    Ops.rows(a, conn, rendered, Row, Key)       跑一条查询，每行解码成 Row 再带上后面的键列（sql.Keyed(Row, Key)）
*//

import std.core.mem;
import std.core.collections.{HashMap};
import .plan.{Value, ScopeValue};
import .render.{select};
import .source.{ItemOf};
import sql.{value_of};

// 键是文本时拷一份（驱动给的文本只到下一次取行前有效）
pub fn own_key(a: mem.Allocator, T: type, v: T) T {
    if (T == []const u8) return mem.dupe(a, u8, v);
    return v;
}

pub fn fetch_nested(Ops: type, a: mem.Allocator, conn: $C, q: $Q, scope: []const ScopeValue) ![]Q.Row {
    var sel = try q.plan(a);
    sel.scope = scope;
    const main = try Ops.rows(a, conn, try select(a, Ops.dialect, sel), Q.Row, Q.Key);
    const out = mem.alloc(a, Q.Row, main.len);
    const keys = mem.alloc(a, Value, main.len);
    var parent_of = HashMap(Q.Key, usize){}; // 父键 → 父行的下标
    defer parent_of.deinit(a);
    for m, i in main, [0..) {
        out[i] = m.row;
        keys[i] = value_of(m.key);
        parent_of.put(a, m.key, i);
    }
    if (main.len == 0) return out;
    for f in #fields(Q.Row) {
        if (#has_decl(f.type, "is_nested")) {
            const ti = q.nested_index(f.name) ?? return error.nested_unmapped;
            const Item = ItemOf(f.type);
            var csel = try q.plan_nested(a, ti, keys);
            csel.scope = scope;
            const child = try Ops.rows(a, conn, try select(a, Ops.dialect, csel), Item, Q.Key);
            // 每个父行有几个子行，再按子行出现的顺序填
            const counts = mem.alloc(a, usize, main.len);
            for i in [0..main.len) {
                counts[i] = 0;
            }
            for c in child {
                if (parent_of.get(c.key)) |pi| counts[pi] += 1;
            }
            const groups = mem.alloc(a, []Item, main.len);
            for i in [0..main.len) {
                groups[i] = mem.alloc(a, Item, counts[i]);
                counts[i] = 0;
            }
            for c in child {
                if (parent_of.get(c.key)) |pi| {
                    groups[pi][counts[pi]] = c.row;
                    counts[pi] += 1;
                }
            }
            for i in [0..main.len) {
                #field(out[i], f.name) = .{ .items = groups[i] };
            }
        }
    }
    return out;
}
