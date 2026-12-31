# basalt-query

ORM for the [basalt](https://github.com/kenconnet666/basalt) language: translates chained queries (`users.where(|u| => …).select(…)`) into SQL, at compile time where possible, and runs them through the basalt database drivers in [basalt-sql-drive](https://github.com/kenconnet666/basalt-sql-drive) (the `sql` contract plus the sqlite / postgres / mysql drivers).

> 状态（2026-12-20 建仓、当天做到）：SQLite / PostgreSQL / MySQL 三个库的链式查询（`where`、`order_by`、`select`、`take` / `skip`、`join` / `left_join` / `right_join`、一对多和多对多的 `any` / `count`、聚合 `collect count / sum / min / max / avg / first`、`group … into g`（GROUP BY / HAVING）、嵌套投影、`Date` / `DateTime` / `Uuid`）、实体和关系的编译期元数据（字段名、关系名拼错是编译错误）、连接池、TLS、迁移（`basalt-migrate`）、只读的 `verify` 都做了，对着真数据库测过，CI 现编 basalt master 跑全部。写入（`insert` / `insert_one` / `update` / `delete`，按实体元数据和值，`@Auto` 字段由数据库生成）；整棵查询树在**编译期**翻成 Plan（`run_query` 里跑 `translate_sym`，参数留占位，运行时只填参数和分页）；用户自己的类型能当列用（类型钩子：`pub const DbType = i64;`、`from_db`、`to_db`）。语句缓存（三个驱动，`statement_cache` 可调）。upsert、按 LINQ 条件批量删（`delete_where`）和批量改（`update_where`）。没做的：嵌套投影子查询的编译期翻译（父键是运行时的值）。设计见 [docs/design.md](docs/design.md)，进度见 [docs/plan.md](docs/plan.md)。语言这一侧的查询设计见 basalt 仓库的 `docs/query.md` 和 `docs/db.md`。

内存里的查询（对数组、列表）在 basalt 仓库里（`left join`、`group … into` 等已做），这个仓库只做“翻成 SQL”。**翻译不了的写法是编译错误**（用户 2026-12-20 定），不留到运行时。

## 上手

在自己的包里加上核心、数据库的适配包和驱动（SQLite 的；PostgreSQL、MySQL 把 `sqlite` 换成 `postgres`、`mysql`）：

```
basalt add github.com/kenconnet666/basalt-query --dir=query
basalt add github.com/kenconnet666/basalt-query --dir=sqlite
basalt add github.com/kenconnet666/basalt-sql-drive --dir=sqlite
```

几个仓库摆在一起自己改的，`package.jsonc` 里写路径：

```jsonc
"deps": {
  "query":        { "path": "../basalt-query/query" },
  "query.sqlite": { "path": "../basalt-query/sqlite" },
  "sqlite":       { "path": "../basalt-sql-drive/sqlite" }
}
```

```zig run
import std.core.mem;
import std.io;
import sqlite;
import query;
import query.{col};
import query.sqlite.{Session, session};

const User = query.table("users").fields(.{
    .id = col.bigint().pk().auto(),
    .name = col.text(),
});

const Post = query.table("posts").fields(.{
    .id = col.bigint().pk().auto(),
    .user_id = col.bigint(),
    .title = col.text(),
    .likes = col.int().default(|| => 1),        // 没给值时写什么
});

const App = query.Schema(.{ User, Post }, .{    // 表之间的关系
    .User = .{ .posts = query.many(Post, .{ .to = .user_id }) },
    .Post = .{ .author = query.one(User, .{ .from = .user_id, .required = true }) },   // 一定有作者：点出来的不可空
});

pub fn main() !void {
    var arena = mem.Arena.init(mem.c_allocator());   // 读出来的行都放在这里，最后一起放掉
    defer arena.deinit();
    // 文件库开 WAL：读写互不挡，提交快得多（量过 2000 个事务：18 秒 → 0.6 秒；.normal 在断电时可能丢最后几次提交，库不会坏）
    var conn = try sqlite.Db.open("blog.db", .{ .journal_mode = .wal, .synchronous = .normal });
    defer conn.close();
    const db = session(App, arena.allocator(), &conn);
    try db.sync_tables();                                  // 没有的表、列建出来；下次再跑什么也不动

    const ada = try db.insert(User).value(.{ .name = "ada" }).return_id();
    try db.insert(Post).values(&.{ .{ .user_id = ada, .title = "你好" } }).execute();

    // 每个人连同他的文章（一条查询带出一对多，不会一行一查）
    const users = try db.from(User).select(|u| => .{ .name = u.name, .posts = u.posts }).to_list();
    for u in users {
        io.println($"{u.name}: {u.posts.items.len} 篇");
        for p in u.posts.items { io.println($"  {p.title}（{p.likes} 个赞）"); }
    }

    const top = try db.from(Post)
        .where(|p| => p.title.contains("你") and p.author.name == "ada")   // 走关系，自动连表
        .order_by_desc(|p| => p.likes)
        .take(10)
        .to_list();
    io.println($"{top.len}");

    try db.from(Post).where(|p| => p.id == 1).set(.{ .likes = 5 });       // 按条件改，返回改了几行（不要可以不接）
    try db.from(Post).where(|p| => p.likes < 1).delete();

    // 有就改、没有就插（upsert）：照主键，或者写明哪几列；p 是已有的那一行，query.incoming 是这次给的
    try db.insert(Post).value(.{ .id = 1, .user_id = ada, .title = "你好", .likes = 3 }).on_conflict(.{})
        .select(|p| => .{ .likes = p.likes + query.incoming(p.likes) }).execute();

    // 条件一步步拼：值拷进查询，写在里层的块里也行
    var q = db.from(Post);
    const word: ?[]const u8 = "你";
    if (word) |w| q = q.where(|p| => p.title.contains(w));
    io.println($"{try q.count()}");

    try like(&db, 1);
}

// 会话能传给函数：类型是 Session(App)。几句要么都成、要么都不成的放在事务里
fn like(db: *const Session(App), post: i64) !void {
    var tx = try db.begin();
    defer tx.rollback();                                  // 没提交就回滚
    const n = try tx.session.from(Post).where(|p| => p.id == post).select(|p| => .{ .likes = p.likes + 1 }).update();
    if (n == 0) return error.no_such_post;
    try tx.commit();
}
```

子列表写成 JSON 就是数组：`json.to_text(a, rows)`、`req.respond_json(200, rows)` 给出 `"posts":[…]`。结果行要有名字（写接口、当返回类型）时
自己写一个 `@Row` 结构体，子列表的字段写 `query.Nested(子行, 子表)`：

```zig
@Row
const Card = struct { name: []const u8, posts: query.Nested([]const u8, Post) };
const cards = try db.from(User).select(|u| => Card{ .name = u.name, .posts = u.posts.select(|p| => p.title) }).to_list();
```

放进网站：一个请求从池里借一条连接、结果放在 `req.arena` 里，处理完一起收回。等连接、等 SQLite 的写锁都让出协程，不卡别的请求：

```zig
const Pool = sql.Pool(sqlite.Db, []const u8);           // import sql;

fn connect(_: mem.Allocator, file: []const u8) !sqlite.Db {
    return sqlite.Db.open(file, .{ .journal_mode = .wal, .synchronous = .normal });
}

fn answer(pool: *Pool, req: *http.Request) !void {
    var h = try pool.acquire();                          // 最多等多久：acquire_within(.from_secs(5))
    defer h.release();
    const db = session(App, req.arena, h.conn());
    return req.respond_json(200, try db.from(Post).order_by_desc(|p| => p.id).take(20).to_list());
}

var pool = Pool.init(heap.gpa(), 8, "blog.db", connect);
defer pool.deinit();
try http.serve(.{ .port = 8080, .stop = .asked }, |req| => answer(&pool, req));
```

SQLite 上大块的列（图片、长文）写在表的最后，或者单独一张表：一行是照列的先后存的，排在它后面的列要翻过整块才读得到
（一张 3 MB 的照片排在时间前面，按时间排序一页 37 毫秒；挪到最后 0.1 毫秒）。

一天里的时刻（开门的时间、每天几点提醒）用 `col.time()`，类型是标准库的 `TimeOfDay`：PostgreSQL 的 `TIME`、MySQL 的
`TIME(6)`、SQLite 的 `09:30:00`；查询里能取 `s.opens.hour`，时刻的列能写 `e.at.time_of_day() >= nine`。

时刻（`col.datetime()`）一律存 UTC，读回来也是 UTC。PostgreSQL、MySQL（`DATETIME(6)`）到微秒；SQLite 没有时间类型，存成
`2026-03-04T05:06:07Z` 这样的文字、到秒（带小数秒的文字排不出先后）。以前建的 MySQL 表是 `DATETIME`，写进去会四舍五入到秒，
同步表结构时会列出来，自己改成 `DATETIME(6)`。

违反约束分开报，三个库一样：`error.unique_violation`、`foreign_key_violation`、`not_null_violation`、`check_violation`，
还有 `deadlock`（事务重来一遍）、`lock_timeout`；数据库自己的说明附在错误上（`std.diag.error_said`）。

```text
ada: 1 篇
  你好（1 个赞）
1
```

要让函数写得出返回类型，给结构体标 `@query.Row`、`select` 里写它：`.select(|g| => ShelfCount{ .shelf = g.key, .n = g.count() })` 给 `[]ShelfCount`。

从别的 ORM 过来的叫法写错了会说这里叫什么（`filter` → `where`，`limit` → `take`，`include` → 写在 `select` 里）。全部写法见 [docs/design.md 第 9 节](docs/design.md)。

## 包

| 包 | 目录 | 放什么 |
|---|---|---|
| `query` | `query/` | 核心：实体属性、关系、SQL 语法树（Plan）、方言接口、渲染器；只依赖 std |
| `query.migrate` | `migrate/` | 迁移（手写 SQL、版本号执行）；只依赖 std |
| `query.sqlite` | `sqlite/` | SQLite 的方言 + 驱动适配（依赖 basalt-sql-drive 的 `sqlite`） |
| `query.postgres` | `postgres/` | PostgreSQL 的方言 + 驱动适配（依赖 basalt-sql-drive 的 `postgres`） |
| `query.mysql` | `mysql/` | MySQL / MariaDB 的方言 + 驱动适配（依赖 basalt-sql-drive 的 `mysql`） |
| `query.cli` | `cli/` | 命令行 `basalt-migrate up\|status --db <url> --dir <目录>`（SQLite / PostgreSQL / MySQL） |

用法、版本和发布见 [docs/design.md](docs/design.md) 第 8 节。

## 许可证

Apache-2.0（同 basalt）。

## CI

`.github/workflows/ci.yml`：三个数据库各一个 job、各起自己的一个容器，并行跑——`sqlite`（query、migrate、sqlite、cli，不要服务）、
`postgres`（PostgreSQL 服务容器，只测 postgres）、`mysql`（MySQL 服务容器，只测 mysql）；每个 job 先现编 basalt 的 master
（查询写法的翻译要最新的编译器，现编的步骤在 `.github/actions/setup`），再在成员目录里 `basalt test`。
本机跑同样的东西：并排放着 `basalt`（编好的）、`basalt-sql-drive` 和本仓库，起两个容器（见 docs/design.md 第 7 节），
在工作区根目录 `basalt test`（跑全部成员），或者进某个成员目录只测它。
