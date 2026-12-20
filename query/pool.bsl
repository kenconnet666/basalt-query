//*
连接池：一个固定上限的连接集合，多个线程轮流借用（acquire / release），连不够时等。
C 是连接类型（要有 close）；O 是连接的参数（地址、用户……）；connect(a, o) 造一个新连接。
    var pool = query.Pool(postgres.Conn, MyOpts).init(a, 4, opts, connect_fn);
    defer pool.deinit();
    var h = try pool.acquire();        // 借；用完 release，或者 defer h.release()
    defer h.release();
    var r = try h.conn().query("select 1");
不检查连接是不是还活着：借出去的连接出了错，调用的人用 h.discard() 丢掉它（池里的名额让出来，下次借到新的）。
*//

import std.core.mem;
import std.core.collections.{List};
import std.thread.sync.{Mutex, Condition};

pub fn Pool(C: type, O: type) type {
    return struct {
        a: mem.Allocator,
        max: usize,
        opts: O,
        connect: *const fn (mem.Allocator, O) !C,
        mutex: Mutex = .{},
        cond: Condition = .{},
        idle: List(*C),
        total: usize = 0, // 已经造出来的（空闲的加借出去的）

        pub const Handle = struct {
            pool: *Pool(C, O),
            c: *C,

            pub fn conn(self: *Handle) *C {
                return self.c;
            }

            /// 还回去
            pub fn release(self: *Handle) void {
                self.pool.put_back(self.c);
            }

            /// 这个连接坏了：关掉、不还，让出名额
            pub fn discard(self: *Handle) void {
                self.pool.drop(self.c);
            }
        };

        pub fn init(a: mem.Allocator, max: usize, opts: O, connect: *const fn (mem.Allocator, O) !C) Pool(C, O) {
            return .{ .a = a, .max = max, .opts = opts, .connect = connect, .idle = List(*C).init(a) };
        }

        /// 关掉所有空闲的连接（借出去的要先还）
        pub fn deinit(self: *Pool(C, O)) void {
            for c in self.idle.items {
                c.close();
                mem.destroy(self.a, c);
            }
            self.idle.deinit();
        }

        /// 借一个：有空闲的就用；没到上限就新连一个；到了上限就等别人还
        pub fn acquire(self: *Pool(C, O)) !Handle {
            var g = self.mutex.lock();
            while (true) {
                if (self.idle.items.len > 0) {
                    const c = self.idle.pop().!;
                    g.deinit();
                    return .{ .pool = self, .c = c };
                }
                if (self.total < self.max) {
                    self.total += 1; // 先占名额，连的时候不拿着锁
                    g.deinit();
                    const c = mem.create(self.a, C);
                    c.* = self.connect(self.a, self.opts) catch |e| {
                        mem.destroy(self.a, c);
                        self.drop_slot();
                        return e;
                    };
                    return .{ .pool = self, .c = c };
                }
                self.cond.wait(&g);
            }
        }

        /// 现在池里有几个连接（空闲的加借出去的）
        pub fn size(self: *Pool(C, O)) usize {
            var g = self.mutex.lock();
            defer g.deinit();
            return self.total;
        }

        fn put_back(self: *Pool(C, O), c: *C) void {
            var g = self.mutex.lock();
            self.idle.push(c);
            g.deinit();
            self.cond.signal();
        }

        fn drop(self: *Pool(C, O), c: *C) void {
            c.close();
            mem.destroy(self.a, c);
            self.drop_slot();
        }

        fn drop_slot(self: *Pool(C, O)) void {
            var g = self.mutex.lock();
            self.total -= 1;
            g.deinit();
            self.cond.signal();
        }
    };
}
