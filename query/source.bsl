//*
SQL 的数据源（编译器的查询改写要的接口，basalt 仓库 selfhost/front/sema/query_sql.bsl）：
    const users = query.Source(User){};
    const q = from u in users where u.age >= min_age orderby u.name select u.name;   // Query([]const u8)
    const rows = try sqlite.fetch(a, &db, q);                                        // [][]const u8

编译器看到数据源类型有 `Entity` 和 `run_query`，就把 where / orderby / select 翻成 Tree 字面量（常量），范围变量以外的表达式用 `param` 转成 Value，
最后调 `源.run_query(&树, &参数们, |u| => 选的值)`；结果类型 R 从那个 lambda 来（只用它的类型，不会被调用）。
*//

import std.core.mem;
import .plan.{Value, Select};
import .meta.{Meta, MetaOf};
import .translate.{translate, Tree, Var};

/// 一个编译好的查询：树是常量，参数的值是运行时的；渲染成 SQL 之前先 plan 成 Select
pub fn Query(R: type) type {
    return struct {
        pub const Row = R;
        tree: Tree,
        params: []const Value,
        meta: *const fn () *const Meta,

        /// 最多 n 行（LIMIT）
        pub fn take(self: Query(R), n: u64) Query(R) {
            var q = self;
            q.tree.limit = n;
            return q;
        }

        /// 跳过前 n 行（OFFSET）
        pub fn skip(self: Query(R), n: u64) Query(R) {
            var q = self;
            q.tree.offset = n;
            return q;
        }

        pub fn plan(self: *const Query(R), a: mem.Allocator) !Select {
            var t = self.tree;
            t.vars = mem.dupe(a, Var, &.{.{ .name = "", .meta = self.meta }});
            return translate(a, &t, self.params);
        }
    };
}

pub fn Source(E: type) type {
    return struct {
        pub const Entity = E;

        /// 实体的元数据
        pub fn meta() *const Meta {
            return MetaOf(E).get();
        }

        /// 参数转 Value：整数、浮点、布尔、文本，可选的 null 是 SQL 的 NULL
        pub fn param(self: *const Source(E), v: $T) Value {
            _ = self;
            return value_of(v);
        }

        pub fn run_query(self: *const Source(E), tree: Tree, params: []const Value, f: Fn(E) $R) Query(R) {
            _ = self;
            _ = f;
            return .{ .tree = tree, .params = params, .meta = Source(E).meta };
        }
    };
}

pub fn value_of(v: $T) Value {
    const k = #type_kind(T);
    if (k == .optional) {
        if (v) |x| return value_of(x);
        return .null_;
    }
    if (k == .int) return .{ .int = v as i64 };
    if (k == .float) return .{ .float = v as f64 };
    if (k == .bool) return .{ .boolean = v };
    return .{ .text = v };
}
