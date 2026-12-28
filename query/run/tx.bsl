//*
ORM 的事务（对照 easy-query-ts 的 db.transaction / afterCommit / lock）：资源照 Zig 写，`var` + `defer`，不用回调。

    var tx = try db.begin();                                     // 要隔离级别、只读写 db.begin(.{ .isolation = .serializable })
    defer tx.rollback();                                         // 没提交就回滚（提交过的什么也不做）
    if (!try tx.lock(Instance, id)) return error.not_found;      // 锁住这一行直到事务结束（SELECT … FOR UPDATE）
    try tx.session.insert(Order).value(order).execute();         // tx.session：同一个连接上、带着事务的会话
    tx.after_commit(#fn_box(a, [order] || => mailer.send(order)));  // 提交以后才做；回滚了不做
    var sp = try tx.savepoint();                                 // 嵌套：SAVEPOINT，回滚只回到这里
    defer sp.rollback();
    …
    try sp.commit();
    try tx.commit();

拦截器的 after_write 里也能登记提交以后才做的事：`ev.after_commit(f)`（不在事务里就马上做）。
事务的语句经驱动契约的 `command`（文本协议）发，开事务的写法在方言里（Dialect.begin）。
*//

import std.core.mem;
import std.core.collections.{List};

pub const Isolation = enum { default, read_committed, repeatable_read, serializable };

pub const TxOptions = struct {
    isolation: Isolation = .default,
    read_only: bool = false,
};

/// 事务（或一层 savepoint）结束以后要做的事
pub const TxHooks = struct {
    parent: ?*TxHooks = null,
    commit: List(Fn() !void),
    rollback: List(Fn() !void),

    pub fn init(a: mem.Allocator, parent: ?*TxHooks) TxHooks {
        return .{ .parent, .commit = List(Fn() !void).init(a), .rollback = List(Fn() !void).init(a) };
    }

    pub fn after_commit(self: *TxHooks, f: Fn() !void) void {
        self.commit.push(f);
    }

    pub fn after_rollback(self: *TxHooks, f: Fn() !void) void {
        self.rollback.push(f);
    }

    /// savepoint 提交了：要做的事交给外一层（外层回滚了也就不做 / 做回滚的那些）
    pub fn merge_up(self: *TxHooks) void {
        const p = self.parent ?? return;
        for f in self.commit.items { p.commit.push(f); }
        for f in self.rollback.items { p.rollback.push(f); }
    }

    /// 提交以后：依次做，都做完再报第一个错误（数据已经提交了）
    pub fn run_commit(self: *TxHooks) !void {
        var first: ?anyerror = null;
        for f in self.commit.items {
            f() catch |e| {
                if (first == null) first = e;
            };
        }
        if (first) |e| return e;
    }

    /// 回滚以后：依次做，错误不往外报（不盖住让事务回滚的那个错误）
    pub fn run_rollback(self: *TxHooks) void {
        for f in self.rollback.items { f() catch {}; }
    }
};
