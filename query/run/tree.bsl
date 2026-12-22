//*
按 id / parent 把行挂成树（对照 easy-query 的 toTree）：`db.from(Menu).order_by(|m| => m.sort).to_tree(.id, .parent_id)`。
父节点不在结果里的行（parent 是 null、或者只查出了一部分）是根；子节点按读出来的先后。行里有环（顺着 parent 走回自己）报 tree_cycle。
*//

import std.core.mem;
import std.core.collections.{List, HashMap};

/// 树的一个节点：node 是这一行（select 的形状），children 是挂在它下面的
pub const TreeNode(R: type) = struct {
    node: R,
    children: []TreeNode(R),
};

/// 行按 key 字段和 parent 字段挂成树（parent 可以是可空的）；给根的列表
pub fn build_tree(
    a: mem.Allocator, R: type, rows: []const R, comptime key: []const u8, comptime parent: []const u8
) ![]TreeNode(R) {
    const K = KeyType(R, key);
    var index = HashMap(K, usize){};
    defer index.deinit(a);
    for r, i in rows, [0..) { index.put(a, #field(r, key), i); }
    // 每行的父行（没有是 null）、每行的子行
    const up = mem.alloc(a, ?usize, rows.len);
    const kids = mem.alloc(a, List(usize), rows.len);
    for *k in kids { k.* = List(usize).init(a); }
    for r, i in rows, [0..) {
        up[i] = null;
        if (parent_key(K, #field(r, parent))) |pk| {
            if (index.get(pk)) |pi| {
                up[i] = pi;
                kids[pi].push(i);
            }
        }
    }
    // 从根往下走：走不到的行在环上
    const seen = mem.alloc(a, bool, rows.len);
    for *s in seen { s.* = false; }
    var roots = List(TreeNode(R)).init(a);
    for r, i in rows, [0..) {
        _ = r;
        if (up[i] == null) roots.push(make(a, R, rows, kids, seen, i));
    }
    for s in seen {
        if (!s) return error.tree_cycle;
    }
    return roots.to_owned_slice();
}

fn make(a: mem.Allocator, R: type, rows: []const R, kids: []const List(usize), seen: []bool, i: usize) TreeNode(R) {
    seen[i] = true;
    const ch = mem.alloc(a, TreeNode(R), kids[i].items.len);
    for k, j in kids[i].items, [0..) { ch[j] = make(a, R, rows, kids, seen, k); }
    return .{ .node = rows[i], .children = ch };
}

// key 字段的类型（parent 字段是它或者 ?它）
fn KeyType(R: type, comptime key: []const u8) type {
    for f in #fields(R) {
        if (f.name == key) return f.type;
    }
    #compile_error("to_tree: the row has no such key field");
}

// parent 字段是 K 或者 ?K：都当 ?K
fn parent_key(K: type, p: $P) ?K {
    return p;
}
