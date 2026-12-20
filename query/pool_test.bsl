import std.core.testing;
import std.core.mem;
import std.core.atomic.{Atomic};
import std.thread;

// 假连接：记下造了几个、关了几个（计数器每个测试自己一份：测试是并行跑的）
const Counts = struct { made: u32 = 0, closed: u32 = 0 };

const Fake = struct {
    id: u32,
    counts: *Counts,

    pub fn close(self: *Fake) void {
        self.counts.closed += 1;
    }
};

fn connect(a: mem.Allocator, counts: *Counts) !Fake {
    _ = a;
    counts.made += 1;
    return .{ .id = counts.made, .counts = counts };
}

test "连接池：先用空闲的、到上限不再造、还回去能再借、deinit 关掉全部" {
    var counts = Counts{};
    var pool = Pool(Fake, *Counts).init(testing.allocator(), 2, &counts, connect);
    var h1 = try pool.acquire();
    var h2 = try pool.acquire();
    try #expect(counts.made == 2 and pool.size() == 2 and h1.conn().id != h2.conn().id);
    h1.release();
    var h3 = try pool.acquire(); // 借到刚还的那个，不造新的
    try #expect(counts.made == 2 and h3.conn().id == 1);
    h3.release();
    h2.release();
    pool.deinit();
    try #expect(counts.closed == 2);
}

test "连接池：坏连接 discard 以后名额让出来，下次借到新的" {
    var counts = Counts{};
    var pool = Pool(Fake, *Counts).init(testing.allocator(), 1, &counts, connect);
    var h = try pool.acquire();
    h.discard();
    try #expect(counts.closed == 1 and pool.size() == 0);
    var h2 = try pool.acquire();
    try #expect(counts.made == 2);
    h2.release();
    pool.deinit();
}

const Shared = struct {
    pool: *Pool(Fake, *Counts),
    in_use: Atomic(u32),
    peak: Atomic(u32),
    done: Atomic(u32),
};

fn worker(s: *Shared) void {
    for _ in [0..20) {
        var h = s.pool.acquire() catch return;
        const now = s.in_use.fetch_add(1, .seq_cst) + 1;
        _ = s.peak.fetch_max(now, .seq_cst);
        _ = s.in_use.fetch_sub(1, .seq_cst);
        h.release();
        _ = s.done.fetch_add(1, .seq_cst);
    }
}

test "连接池：8 个线程抢 2 个名额，同时在用的不超过 2、每次都借得到" {
    var counts = Counts{};
    var pool = Pool(Fake, *Counts).init(testing.allocator(), 2, &counts, connect);
    var s = Shared{ .pool = &pool, .in_use = Atomic(u32).init(0), .peak = Atomic(u32).init(0), .done = Atomic(u32).init(0) };
    var ts: [8]thread.Thread(void) = undefined;
    for i in [0..8) {
        ts[i] = try thread.spawn(testing.allocator(), .{}, worker, .{&s});
    }
    for i in [0..8) {
        ts[i].join();
    }
    try #expect(s.done.load(.seq_cst) == 160);
    try #expect(s.peak.load(.seq_cst) <= 2);
    try #expect(pool.size() <= 2);
    pool.deinit();
    try #expect(counts.closed == counts.made);
}
