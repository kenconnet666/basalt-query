//*
拦截器（对照 easy-query 的谓词拦截与写入拦截、easy-query-ts 的 interceptor.ts）：在会话上注册，作用于这个会话的查询、更新、删除、插入。

    const Dept = struct {                                  // 自己的拦截器：一个结构体，实现要的方法（其余用默认的）
        dept: i64,
        pub fn name(self: *Dept) []const u8 { _ = self; return "dataScope"; }
        pub fn filter(self: *Dept, f: *query.Filter) void { f.eq("dept_id", .{ .int = self.dept }); }
    };
    var tenant = query.Tenant{ .field = "tenant_id", .value = .{ .int = tid } };
    var dept = Dept{ .dept = 3 };
    const db = query_sqlite.session(&conn, .{ .interceptors = &.{ &tenant as query.Interceptor, &dept as query.Interceptor } });
    try db.to_list(a, orders.select(|o| => o));                                   // 带上 tenant、dataScope 的条件
    try db.with_interceptors(query.Toggle.skip_all()).to_list(a, q);                // 全关（受保护的 tenant 还在）
    try db.to_list(a, orders.select(|o| => o).no_interceptor("dataScope"));     // 这条语句关掉一个

条件加在主表、显式 join 的 ON、多对一导航的 LEFT JOIN、一对多 / 多对多的子查询（any / count、嵌套投影）上；
按主键的 update / delete、按条件的 update_where / delete_where 也加（statement.kind 说明是哪种语句）。
内置的 @SoftDelete 也按拦截器开关：名字是 "softDelete"（`with_deleted()` 就是关掉它）。
*//

import std.core.mem;
import std.core.collections.{List};
import ..model.meta.{Meta};
import ..sql.plan.{Expr, Value, read_col, col_of, bin, is_null};
import ..sql.tables.{TableMap, TableAt, table_at};
import .tx.{TxHooks};

/// 条件加在哪种语句上
pub const StatementKind = enum { select, update, delete };

/// 内置的逻辑删除（@SoftDelete）按拦截器开关时的名字
pub const soft_delete_name = "softDelete";

/// 拦截器：name 必须给，其余默认什么也不做
pub const Interceptor = interface {
    /// noInterceptor / useInterceptor 认的名字
    fn name(self: *Self) []const u8;

    /// false：默认关着，会话或语句上 use 了才生效（只在某些接口里生效的数据范围、排除测试数据）
    fn enabled(self: *Self) bool {
        _ = self;
        return true;
    }

    /// 受保护：全关（Toggle.skip_all）时也不关，只能按名字关（租户）
    fn protected(self: *Self) bool {
        _ = self;
        return false;
    }

    /// 给这个实体在这张表上的读、改、删加条件（f.eq / f.add）；不加就什么也不写
    fn filter(self: *Self, f: *Filter) void {
        _ = self;
        _ = f;
    }

    /// 插入前补值、改值（每一行一次）
    fn before_insert(self: *Self, row: *Values) void {
        _ = self;
        _ = row;
    }

    /// 更新前补 set 的值（实体更新、update_where 都走这里）
    fn before_update(self: *Self, set: *Values) void {
        _ = self;
        _ = set;
    }

    /// 删除前询问：往 set 里放了值就不物理删除，改成把这些列更新成这些值（逻辑删除、删除人）
    fn delete_as(self: *Self, set: *Values) void {
        _ = self;
        _ = set;
    }

    /// true：按实体 update / delete 之前先按主键把原来的整行读出来，after_write 的 ev.before 里给（审计要改之前的值；多一条 SELECT）
    fn wants_before(self: *Self) bool {
        _ = self;
        return false;
    }

    /// 写入语句执行成功之后：审计日志、发事件、失效缓存。报错会让这次写入的调用报错（在事务里由调用的人回滚）
    fn after_write(self: *Self, ev: *const WriteEvent) !void {
        _ = self;
        _ = ev;
    }

    /// 会话执行的每一条语句（读、写）执行完以后：SQL、参数、改了几行 / 读了几行、用了多久、出错了是什么（对照 easy-query-ts 的 onExecute）——
    /// 慢查询日志、指标、调试。不能报错（只看）
    fn on_execute(self: *Self, ev: *const ExecEvent) void {
        _ = self;
        _ = ev;
    }
};

/// 执行了的一条语句
pub const ExecEvent = struct {
    sql: []const u8,
    params: []const Value,
    affected: u64 = 0, // 写：改了几行
    rows: usize = 0, // 读：读到几行
    elapsed_ns: u64 = 0,
    failed: ?anyerror = null,
    message: []const u8 = "", // 失败时数据库自己的说明（哪一列、哪条约束……）
};

/// 一次写入写了什么
pub const WriteKind = enum { insert, update, delete };

pub const WriteEvent = struct {
    kind: WriteKind,
    table: []const u8,
    affected: u64,
    soft: bool = false, // delete 改写成了 update（逻辑删除）
    rows: usize = 0, // insert：写了几行
    /// 写了什么（拦截器处理完、加密之前的明文）：insert 每行一份；update、update_where 是 set；逻辑删除是改的那几列；真删是空的
    values: []const Values = &.{},
    /// 改之前的整行（按实体的 update / delete，有拦截器 wants_before 时；没读到行是空的）
    before: []const Values = &.{},
    /// 所在事务的钩子（不在事务里是 null）
    hooks: ?*TxHooks = null,

    /// 事务提交以后才做（发消息、清缓存）；回滚了不做。不在事务里就马上做
    pub fn after_commit(self: *const WriteEvent, f: Fn() !void) !void {
        if (self.hooks) |h| {
            h.after_commit(f);
        } else {
            try f();
        }
    }

    /// 第 i 份 values 里这个字段的值
    pub fn get(self: *const WriteEvent, i: usize, field: []const u8) ?Value {
        if (i >= self.values.len) return null;
        return self.values[i].get(field);
    }
};

/// 交给 filter 的：这张表（别名）是哪个实体、哪种语句；条件写进 conds（AND 起来）
pub const Filter = struct {
    a: mem.Allocator,
    meta: *const Meta,
    alias: []const u8,
    kind: StatementKind,
    conds: List(Expr),

    /// 实体的表名
    pub fn table(self: *const Filter) []const u8 {
        return self.meta.table;
    }

    /// 实体有没有这个字段
    pub fn has(self: *const Filter, field: []const u8) bool {
        return self.meta.field(field) != null;
    }

    /// 这张表上这个字段的列（实体没有这个字段给 null）
    pub fn col(self: *const Filter, field: []const u8) ?Expr {
        const f = self.meta.field(field) ?? return null;
        return read_col(self.a, self.alias, f);
    }

    /// 字段 = 值（实体没有这个字段就不加：一个拦截器可以对所有实体注册，只作用于有这一列的）
    pub fn eq(self: *Filter, field: []const u8, v: Value) void {
        const c = self.col(field) ?? return;
        self.conds.push(bin(self.a, .eq, c, .{ .value = v }));
    }

    /// 任意条件（用 query 的 col_of、bin、in_list、is_null 这些拼）
    pub fn add(self: *Filter, e: Expr) void {
        self.conds.push(e);
    }
};

/// 一次写入的“字段 → 值”（insert 的一行、update 的 set、delete_as 要改的列）：按字段名，值是 basalt 那边转好的 Value
pub const Values = struct {
    a: mem.Allocator,
    meta: *const Meta,
    names: List([]const u8),
    values: List(Value),

    pub fn init(a: mem.Allocator, meta: *const Meta) Values {
        return .{ .a, .meta, .names = List([]const u8).init(a), .values = List(Value).init(a) };
    }

    /// 实体有没有这个字段（不是“这次写不写它”：那个用 get）
    pub fn has(self: *const Values, field: []const u8) bool {
        return self.meta.field(field) != null;
    }

    pub fn get(self: *const Values, field: []const u8) ?Value {
        for n, i in self.names.items, [0..) {
            if (n == field) return self.values.items[i];
        }
        return null;
    }

    /// 写成这个值（实体没有这个字段就不管）
    pub fn set(self: *Values, field: []const u8, v: Value) void {
        if (!self.has(field)) return;
        for n, i in self.names.items, [0..) {
            if (n == field) {
                self.values.items[i] = v;
                return;
            }
        }
        self.names.push(field);
        self.values.push(v);
    }

    /// 没写这个字段、或者写的是 NULL 时才写成 v
    pub fn fill(self: *Values, field: []const u8, v: Value) void {
        if (self.get(field)) |cur| {
            if (cur != .null_) return;
        }
        self.set(field, v);
    }

    /// 这次不写这个字段
    pub fn remove(self: *Values, field: []const u8) void {
        for n, i in self.names.items, [0..) {
            if (n == field) {
                _ = self.names.remove(i);
                _ = self.values.remove(i);
                return;
            }
        }
    }

    pub fn len(self: *const Values) usize {
        return self.names.items.len;
    }

    /// 复制一份（之后改原来的不影响这一份）
    pub fn clone(self: *const Values) Values {
        var out = Values.init(self.a, self.meta);
        for n, i in self.names.items, [0..) {
            out.names.push(n);
            out.values.push(self.values.items[i]);
        }
        return out;
    }
};

/// 拦截器的开关：use 打开（含默认关着的），skip 关掉，skip_all 关掉除受保护的以外全部。几次开关按先后叠加，后面的覆盖前面的
pub const Toggle = struct {
    use: [8][]const u8 = undefined,
    nuse: u8 = 0,
    skip: [8][]const u8 = undefined,
    nskip: u8 = 0,
    all_off: bool = false,

    pub fn skip_all() Toggle {
        return .{ .all_off = true };
    }

    pub fn skipping(name: []const u8) Toggle {
        var t = Toggle{};
        t.add_skip(name);
        return t;
    }

    pub fn using(name: []const u8) Toggle {
        var t = Toggle{};
        t.add_use(name);
        return t;
    }

    pub fn add_skip(self: *Toggle, name: []const u8) void {
        self.drop_use(name);
        if (self.nskip < 8) {
            self.skip[self.nskip] = name;
            self.nskip += 1;
        }
    }

    pub fn add_use(self: *Toggle, name: []const u8) void {
        var k: u8 = 0;
        while (k < self.nskip) { // 先前关掉的这个名字作废
            if (self.skip[k] == name) {
                self.skip[k] = self.skip[self.nskip - 1];
                self.nskip -= 1;
            } else {
                k += 1;
            }
        }
        if (self.nuse < 8) {
            self.use[self.nuse] = name;
            self.nuse += 1;
        }
    }

    fn drop_use(self: *Toggle, name: []const u8) void {
        var k: u8 = 0;
        while (k < self.nuse) {
            if (self.use[k] == name) {
                self.use[k] = self.use[self.nuse - 1];
                self.nuse -= 1;
            } else {
                k += 1;
            }
        }
    }

    /// 后面的 t 叠在这一份上面
    pub fn then(self: Toggle, t: Toggle) Toggle {
        var out = self;
        if (t.all_off) {
            out.all_off = true;
            out.nuse = 0; // 全关：之前按名字打开的也作废，t 自己的 use 再打开
        }
        for i in [0..t.nskip) { out.add_skip(t.skip[i]); }
        for i in [0..t.nuse) { out.add_use(t.use[i]); }
        return out;
    }

    pub fn empty(self: *const Toggle) bool {
        return self.nuse == 0 and self.nskip == 0 and !self.all_off;
    }

    fn uses(self: *const Toggle, name: []const u8) bool {
        for i in [0..self.nuse) { if (self.use[i] == name) return true; }
        return false;
    }

    fn skips(self: *const Toggle, name: []const u8) bool {
        for i in [0..self.nskip) { if (self.skip[i] == name) return true; }
        return false;
    }

    /// 名字叫 name、默认开不开（enabled）、受不受保护的拦截器在这份开关下生不生效
    pub fn on(self: *const Toggle, name: []const u8, enabled: bool, protected: bool) bool {
        if (self.skips(name)) return false;
        if (self.uses(name)) return true;
        if (self.all_off and !protected) return false;
        return enabled;
    }
};

/// 一条语句里会话给的：注册的拦截器 + 叠加好的开关（内置的 softDelete 也按这份开关）、换的表名
pub const Active = struct {
    list: []const Interceptor = &.{},
    toggle: Toggle = .{},
    tables: []const TableMap = &.{},
    in_tx: bool = false, // 在事务里：锁行要它

    /// 实体的表 table 这时是哪一张
    pub fn table(self: *const Active, name: []const u8) TableAt {
        return table_at(self.tables, name);
    }

    pub fn on(self: *const Active, i: Interceptor) bool {
        var x = i;
        return self.toggle.on(x.name(), x.enabled(), x.protected());
    }

    /// 开关里写的名字都要有（内置的 softDelete，或注册了的拦截器）：写错名字报 unknown_interceptor，不会悄悄没关上
    pub fn check(self: *const Active) !void {
        for k in [0..self.toggle.nuse) { if (!self.known(self.toggle.use[k])) return error.unknown_interceptor; }
        for k in [0..self.toggle.nskip) { if (!self.known(self.toggle.skip[k])) return error.unknown_interceptor; }
    }

    fn known(self: *const Active, name: []const u8) bool {
        if (name == soft_delete_name) return true;
        for i in self.list {
            var x = i;
            if (x.name() == name) return true;
        }
        return false;
    }

    /// 内置的逻辑删除生效没有（默认开、不受保护）
    pub fn soft_delete_on(self: *const Active) bool {
        return self.toggle.on(soft_delete_name, true, false);
    }

    /// 这张表上要加的条件（AND 起来；没有给 null）：内置的“没删”、各拦截器的 filter
    pub fn filters(
        self: *const Active, a: mem.Allocator, meta: *const Meta, alias: []const u8, kind: StatementKind
    ) ?Expr {
        var f = Filter{ .a, .meta, .alias, .kind, .conds = List(Expr).init(a) };
        if (meta.soft_delete >= 0 and kind != .delete and self.soft_delete_on()) { // 删除不加“没删”：已经逻辑删除的行还能真删
            const mark = col_of(alias, meta.fields[meta.soft_delete as usize].column);
            f.conds.push(if (meta.soft_null) is_null(a, mark)
                else bin(a, .eq, mark, .{ .value = .{ .boolean = false } }));
        }
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            x.filter(&f);
        }
        var out: ?Expr = null;
        for c in f.conds.items { out = if (out) |w| bin(a, .and_, w, c) else c; }
        return out;
    }

    pub fn before_insert(self: *const Active, row: *Values) void {
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            x.before_insert(row);
        }
    }

    pub fn before_update(self: *const Active, set: *Values) void {
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            x.before_update(set);
        }
    }

    pub fn delete_as(self: *const Active, set: *Values) void {
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            x.delete_as(set);
        }
    }

    /// 生效的拦截器里有没有要改之前整行的
    pub fn wants_before(self: *const Active) bool {
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            if (x.wants_before()) return true;
        }
        return false;
    }

    pub fn on_execute(self: *const Active, ev: *const ExecEvent) void {
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            x.on_execute(ev);
        }
    }

    pub fn after_write(self: *const Active, ev: *const WriteEvent) !void {
        for i in self.list {
            if (!self.on(i)) continue;
            var x = i;
            try x.after_write(ev);
        }
    }
};

/// 内置：多租户。有 field 这一列的实体，读、改、删都加 `field = value`；插入时写成 value（行里写的不算），更新不改它。
/// 受保护：Toggle.skip_all() 关不掉，要关得写名字 "tenant"
pub const Tenant = struct {
    field: []const u8,
    value: Value,

    pub fn name(self: *Tenant) []const u8 {
        _ = self;
        return "tenant";
    }

    pub fn protected(self: *Tenant) bool {
        _ = self;
        return true;
    }

    pub fn filter(self: *Tenant, f: *Filter) void {
        f.eq(self.field, self.value);
    }

    pub fn before_insert(self: *Tenant, row: *Values) void {
        row.set(self.field, self.value);
    }

    pub fn before_update(self: *Tenant, set: *Values) void {
        set.remove(self.field); // 行不会挪到别的租户
    }
};

/// 内置：有 field 这一列的实体，插入、更新时写成 now()（时间戳这类）
pub const Touch = struct {
    field: []const u8,
    now: *const fn () Value,

    pub fn name(self: *Touch) []const u8 {
        _ = self;
        return "touch";
    }

    pub fn before_insert(self: *Touch, row: *Values) void {
        row.set(self.field, self.now());
    }

    pub fn before_update(self: *Touch, set: *Values) void {
        set.set(self.field, self.now());
    }
};

test "开关：按名字关、全关时受保护的还在、之后的 use 再打开、语句的叠在会话上面" {
    const session = Toggle.skip_all();
    try #expect(!session.on("audit", true, false));
    try #expect(session.on("tenant", true, true)); // 受保护
    try #expect(!session.on("dept", false, false)); // 默认关着
    const stmt = session.then(Toggle.using("audit")).then(Toggle.skipping("tenant"));
    try #expect(stmt.on("audit", true, false)); // 全关之后再打开
    try #expect(!stmt.on("tenant", true, true)); // 按名字能关受保护的
    const back = stmt.then(Toggle.using("tenant"));
    try #expect(back.on("tenant", true, true));
    const dept = Toggle.using("dept");
    try #expect(dept.on("dept", false, false));
}
