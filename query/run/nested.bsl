//*
嵌套投影的执行（select 里 `.posts = u.posts.select(|p| => …)`）：主查询多选了一列父键，这里按它再发一条子查询
（where 外键 IN (所有父键)），子行按外键拼回各自的父行的 Nested 字段里——两条查询，不是 N+1。
各数据库的适配包给一个 Ops（编译期的）：
    Ops.dialect                                 方言
    Ops.rows(a, conn, rendered, Row, Key, report)  跑一条查询，每行解码成 Row 再带上后面的键列（sql.Keyed(Row, Key)）
*//

import std.core.mem;
import std.core.collections.{HashMap};
import ..sql.plan.{Value};
import .intercept.{Active};
import ..sql.render.{select};
import .source.{ItemOf, EntityOf, has_nested_field};
import ..model.meta.{NestedKey};
import sql.{value_of};

// 键是文本时拷一份（驱动给的文本只到下一次取行前有效）
pub fn own_key(a: mem.Allocator, T: type, v: T) T {
    if (T == []const u8) return mem.dupe(a, u8, v);
    return v;
}

pub fn fetch_nested(Ops: type, a: mem.Allocator, conn: $C, q: $Q, ic: *const Active, report: ?*const Active) ![]Q.Row {
    var sel = try q.plan(a);
    sel.ic = ic;
    const main = try Ops.rows(a, conn, try select(a, Ops.dialect, sel), Q.Row, Q.Key, report);
    const out = mem.alloc(a, Q.Row, main.len);
    const own = mem.alloc(a, Q.Key, main.len);
    for m, i in main, [0..) {
        out[i] = m.row;
        own[i] = m.key;
    }
    try attach(Ops, a, conn, q, ic, report, Q.Row, Q.Key, out, own, 0);
    return out;
}

// 给 rows（它们自己的键是 own，范围变量号是 owner：主查询 0）填上 Row 里的每个嵌套投影：一项一条子查询（外键 IN (own…)），
// 子行下面还有一层时子查询多选子行自己的主键，先给子行填好（递归）再按外键分到父行
fn attach(
    Ops: type, a: mem.Allocator, conn: $C, q: $Q, ic: *const Active, report: ?*const Active, Row: type, Key: type,
    rows: []Row, own: []const Key, owner: i64
) !void {
    if (rows.len == 0) return;
    var parent_of = HashMap(Key, usize){}; // 父键 → 第一个有它的父行的下标
    defer parent_of.deinit(a);
    const wide = comptime #has_decl(Key, "is_composite_key"); // 复合主键：一个键几列
    const width = comptime if (wide) #fields(Key.Fields).len else 1;
    var nkeys: usize = 0;
    const keys = mem.alloc(a, Value, rows.len * width); // 去重；NULL、空串和全空白的键不去查子行（对照 easy-query 的关系选项）
    for k, i in own, [0..) {
        const at = keys[nkeys * width ..][0..width];
        if (wide) {
            for kf, ki in #fields(Key.Fields), [0..) { at[ki] = value_of(#field(k.v, kf.name)); }
        } else {
            at[0] = value_of(k);
        }
        var blank = false;
        for v in at { blank = blank or blank_key(v); }
        if (blank or parent_of.contains(k)) continue;
        nkeys += 1;
        parent_of.put(a, k, i);
    }
    for f in #fields(Row) {
        if (#has_decl(f.type, "is_nested")) {
            const ti = q.nested_index(f.name, owner) ?? return error.nested_unmapped;
            const Item = ItemOf(f.type);
            if (nkeys == 0) { // 一个能查的键都没有：不发子查询
                for i in [0..rows.len) {
                    #field(rows[i], f.name) = .{ .items = &.{} };
                }
                continue;
            }
            var csel = try q.plan_nested(a, ti, keys[0 .. nkeys * width]);
            csel.ic = ic;
            const r = try select(a, Ops.dialect, csel);
            var items: []Item = &.{};
            var fks: []Key = &.{};
            if (comptime has_nested_field(Item)) { // 子行下面还有一层（编译期分开：一列的子行不实例化递归的那份）
                const Own = NestedKey(EntityOf(f.type));
                const child = try Ops.rows2(a, conn, r, Item, Key, Own, report);
                items = mem.alloc(a, Item, child.len);
                fks = mem.alloc(a, Key, child.len);
                const child_own = mem.alloc(a, Own, child.len);
                for c, i in child, [0..) {
                    items[i] = c.row;
                    fks[i] = c.key;
                    child_own[i] = c.own;
                }
                try attach(Ops, a, conn, q, ic, report, Item, Own, items, child_own, q.tree.nested[ti].var_);
            } else {
                const child = try Ops.rows(a, conn, r, Item, Key, report);
                items = mem.alloc(a, Item, child.len);
                fks = mem.alloc(a, Key, child.len);
                for c, i in child, [0..) {
                    items[i] = c.row;
                    fks[i] = c.key;
                }
            }
            // 每个父行有几个子行，再按子行出现的顺序填
            const counts = mem.alloc(a, usize, rows.len);
            for i in [0..rows.len) {
                counts[i] = 0;
            }
            for k in fks {
                if (parent_of.get(k)) |pi| counts[pi] += 1;
            }
            const groups = mem.alloc(a, []Item, rows.len);
            for i in [0..rows.len) {
                groups[i] = mem.alloc(a, Item, counts[i]);
                counts[i] = 0;
            }
            for k, ci in fks, [0..) {
                if (parent_of.get(k)) |pi| {
                    groups[pi][counts[pi]] = items[ci];
                    counts[pi] += 1;
                }
            }
            // 键一样的父行（几个用户有同一个角色、连接以后重复的行）是同一份
            for i in [0..rows.len) {
                #field(rows[i], f.name) = .{ .items = if (parent_of.get(own[i])) |pi| groups[pi] else &.{} };
            }
        }
    }
}

// 关联键是 NULL、空串、全是空白：没有子行，不放进 IN
fn blank_key(v: Value) bool {
    if (v == .null_) return true;
    if (v != .text) return false;
    for c in v.text {
        if (c != ' ' and c != '\t' and c != '\n' and c != '\r') return false;
    }
    return true;
}
