//*
实体的构建链（用户 2026-12-21 定：不用注解，照 easy-query-ts 的 entity + col 的写法；映射写在实体上，Schema 只管关系）：

    const col = query.col;
    pub const User = query.table("t_user").columns(.as_is).fields(.{
        .id = col.bigint().pk().auto(),
        .name = col.text().length(50).unique(),
        .nick = col.text().nullable().named("NickName"),
        .home = col.embed(Address).prefix("h_"),
        .rev = col.int().version(),
    });

.fields(…) 返回的就是类型：按链在编译期造出普通的结构体（值照旧写 `.{ .id = 1, … }`），链上的设定变成字段和类型上的属性
（Pk、Auto、Column、Embed、Version……，meta.bsl 照旧读它们）。列名：`.named(…)` 给的，不然按表的命名规则从字段名算
（.as_is 原样——basalt 的字段本来就是蛇形；.upper_snake 全大写；.camel 驼峰）。
*//

import std.core.mem;
import std.core.time.{Date, DateTime, TimeOfDay};
import std.core.bytes.{Uuid};
import sql;
import sql.{is_decimal, value_of};
import ..sql.shard.{Shard};

const SqlValue = sql.Value; // 列的描述里自己有个 Value（字段的类型）

/// 字段名 → 列名的规则（表上 .columns(…) 设）
pub const NameRule = enum { as_is, upper_snake, camel };

/// 表：名字、列名的规则、索引；.fields(.{ … }) 接上各列
pub const TableSpec = struct {
    name: []const u8,
    rule: NameRule = .as_is,
    index_list: []const Index = &.{},
    comment_text: []const u8 = "",
    shard: ?Shard = null,
    old_name: []const u8 = "",

    /// 这张表以前叫 old：sync_tables 时库里只有旧的就 ALTER TABLE … RENAME TO，数据留着
    pub fn renamed_from(self: TableSpec, old: []const u8) TableSpec {
        var t = self;
        t.old_name = old;
        return t;
    }

    /// 按规则分成几张一样的表：query.by_mod("user_id", 4)、query.by_month("at", 第一张表里的一天)（sql/shard.bsl）
    pub fn sharding(self: TableSpec, s: Shard) TableSpec {
        var t = self;
        t.shard = s;
        return t;
    }

    /// 建表时的表注释
    pub fn comment(self: TableSpec, text: []const u8) TableSpec {
        var t = self;
        t.comment_text = text;
        return t;
    }

    /// 列名的规则（字段上没写 .named(…) 的按它算）
    pub fn columns(self: TableSpec, r: NameRule) TableSpec {
        var t = self;
        t.rule = r;
        return t;
    }

    /// 建表时一起建的索引（CREATE [UNIQUE] INDEX；Index 的 columns 是字段名）
    @also_called("index", "with_indexes", "create_index", "indices")
    pub fn indexes(self: TableSpec, xs: []const Index) TableSpec {
        var t = self;
        t.index_list = xs;
        return t;
    }

    /// 各列：.{ .字段 = col.…() , … }；到这里就是实体的类型
    pub fn fields(comptime self: TableSpec, comptime cols: $F) type {
        comptime var fs: [#fields(F).len]#StructField = undefined;
        comptime {
            for f, i in #fields(F), [0..) {
                const c = #field(cols, f.name);
                fs[i] = .{ .name = f.name, .type = ValueOf(f.type) };
                if (#type_kind(ValueOf(f.type)) == .optional) { // 可空的列：不写就是 null
                    fs[i].default = null;
                } else if (has_blank(ValueOf(f.type))
                        and !(c.default_by != null and #type_kind(ValueOf(f.type)) == .bool)
                        and (c.is_auto
                            or c.is_version
                            or c.is_soft_delete
                            or c.default_by != null
                            or c.on_update_by != null)) { // 库或者 ORM 会填的：不写就是“没给”
                    fs[i].default = blank(ValueOf(f.type));
                }
                var at: u32 = 0;
                if (c.is_pk) at = #attr_set(.{Pk{}}, at);
                if (c.is_auto) at = #attr_set(.{Auto{}}, at);
                // 列名：.named(…) 给的，不然按表的规则从字段名（蛇形）算——一个个字符拼（编译期跑）
                var derived: []const u8 = f.name;
                if (self.rule != .as_is) {
                    derived = "";
                    var up = false;
                    for ch in f.name {
                        if (self.rule == .camel and ch == '_') {
                            up = true;
                            continue;
                        }
                        const big = (self.rule == .upper_snake or up) and ch >= 'a' and ch <= 'z';
                        const one = [1]u8{if (big) ch - 32 else ch};
                        derived = derived ++ one[0..];
                        up = false;
                    }
                }
                const name: []const u8 = if (c.col_name.len != 0) c.col_name else derived;
                if (name.len != f.name.len
                        or !same(name, f.name)
                        or c.store != .default
                        or c.len != 0
                        or c.precision != 0
                        or c.is_unique
                        or c.type_text.len != 0) {
                    at = #attr_set(
                        .{Column{
                            .name = if (same(name, f.name)) "" else name,
                            .store = c.store,
                            .length = c.len,
                            .precision = c.precision,
                            .scale = c.scale,
                            .unique = c.is_unique,
                            .db_type = c.type_text
                        }},
                        at
                    );
                }
                if (c.convert) |cv| {
                    if (c.is_pk or c.is_version or c.is_embed or c.enc_key != null)
                        #compile_error("sql_convert: not for a primary key, a version, an embedded value or an encrypted column");
                    at = #attr_set(.{cv}, at);
                }
                if (c.insert_expr) |x| {
                    if (c.convert != null or c.is_embed or c.enc_key != null or c.generated_sql != null)
                        #compile_error("insert_sql: not together with sql_convert, embed, encrypted or generated");
                    at = #attr_set(.{InsertSql{ .sql = x }}, at);
                }
                if (c.is_embed) at = #attr_set(.{Embed{ .prefix = c.embed_prefix }}, at);
                if (c.generated_sql) |g| at = #attr_set(.{Generated{ .sql = g }}, at);
                if (c.enc_key) |k|
                    at = #attr_set(
                        .{Encrypted{ .key = k, .deterministic = c.enc_det, .searchable = c.enc_search }},
                        at
                    );
                if (c.is_version) at = #attr_set(.{Version{ .next = c.version_by_fn }}, at);
                if (c.is_soft_delete) at = #attr_set(.{SoftDelete{}}, at);
                if (c.is_insert_only) at = #attr_set(.{InsertOnly{}}, at);
                if (c.default_by) |d| at = #attr_set(.{Default{ .by = d }}, at);
                if (c.on_update_by) |u| at = #attr_set(.{OnUpdate{ .by = u }}, at);
                if (c.db_default_sql) |d| at = #attr_set(.{DbDefault{ .sql = d }}, at);
                if (c.comment_text) |t| at = #attr_set(.{Comment{ .text = t }}, at);
                if (c.rule_fn) |r| at = #attr_set(.{Rule{ .reason = r }}, at);
                if (c.precision != 0 and (c.scale > c.precision or !is_decimal(Bare(ValueOf(f.type)))))
                    #compile_error("digits(total, scale): '"
                        ++ f.name
                        ++ "' must be a decimal column, and scale can't be more than total");
                if (c.renamed_from_name) |o| at = #attr_set(.{RenamedFrom{ .from = o }}, at);
                fs[i].attrs = at;
            }
        }
        comptime {
            if (self.shard) |sh| {
                var found = false;
                for f in fs { if (same(f.name, sh.key)) found = true; }
                if (!found) #compile_error("sharding: the entity has no field '" ++ sh.key ++ "'");
                if (sh.unit == .mod and sh.count == 0) #compile_error("sharding: by_mod needs at least one table");
            }
        }
        return #Struct(
            &fs,
            #attr_set(.{Table{
                .name = self.name,
                .indexes = self.index_list,
                .comment = self.comment_text,
                .shard = self.shard,
                .renamed_from = self.old_name
            }})
        );
    }
};

/// 表的描述：query.table("t_user")
pub fn table(name: []const u8) TableSpec {
    return .{ .name = name };
}

// 一条规则收成一个函数：列的描述里只放得下地址
fn RuleOf(T: type, R: type, comptime r: R) type {
    return struct {
        pub fn reason(v: *const anyopaque) ?[]const u8 {
            return r.reason((v as *const Bare(T)).*); // 可空的列：null 不查，v 指着里面的
        }
    };
}

// ?T 是 T，别的是自己
fn Bare(T: type) type {
    return if (#type_kind(T) == .optional) #elem(T) else T;
}

/// 一列的描述：T 是字段的类型（做在类型参数里：描述本身是普通的值，能当编译期参数）
pub fn ColT(T: type) type {
    return struct {
        is_pk: bool = false,
        is_auto: bool = false,
        col_name: []const u8 = "",
        store: Store = .default,
        len: u32 = 0,
        precision: u32 = 0,
        scale: u32 = 0,
        type_text: []const u8 = "",
        rule_fn: ?*const fn (*const anyopaque) ?[]const u8 = null,
        convert: ?SqlConvert = null,
        insert_expr: ?SqlFn = null,
        is_unique: bool = false,
        is_embed: bool = false,
        embed_prefix: ?[]const u8 = null,
        generated_sql: ?[]const u8 = null,
        enc_key: ?[]const u8 = null,
        enc_det: bool = false,
        enc_search: bool = false,
        is_version: bool = false,
        is_soft_delete: bool = false,
        is_insert_only: bool = false,
        version_by_fn: ?*const fn () SqlValue = null,
        default_by: ?*const fn () SqlValue = null,
        on_update_by: ?*const fn () SqlValue = null,
        db_default_sql: ?[]const u8 = null,
        comment_text: ?[]const u8 = null,
        renamed_from_name: ?[]const u8 = null,

        pub const Value = T;

        /// 改过列名：code-first 同步时库里叫 old 的列改成新的名字（数据留着）
        pub fn renamed_from(self: ColT(T), old: []const u8) ColT(T) {
            var c = self;
            c.renamed_from_name = old;
            return c;
        }

        /// 库里的默认值：建表时 DEFAULT (sql)（CURRENT_TIMESTAMP、0、'draft' 这样的 SQL）
        pub fn db_default(self: ColT(T), sql_text: []const u8) ColT(T) {
            var c = self;
            c.db_default_sql = sql_text;
            return c;
        }

        /// 列的注释（建表时写进库里）
        pub fn comment(self: ColT(T), text: []const u8) ColT(T) {
            var c = self;
            c.comment_text = text;
            return c;
        }

        /// 主键（几列都标就是复合主键）
        @also_called("primary_key", "primary", "is_primary", "key", "id")
        pub fn pk(self: ColT(T)) ColT(T) {
            var c = self;
            c.is_pk = true;
            return c;
        }

        /// 库里生成（自增 / identity）：insert 不写它，生成的值回填
        @also_called("auto_increment", "autoincrement", "identity", "serial", "generated_id")
        pub fn auto(self: ColT(T)) ColT(T) {
            var c = self;
            c.is_auto = true;
            return c;
        }

        /// 可空：字段的类型变成 ?T
        @also_called("optional", "null", "allow_null", "is_nullable")
        pub fn nullable(self: ColT(T)) ColT(?T) {
            return .{ .is_pk = self.is_pk, .is_auto = self.is_auto, .col_name = self.col_name, .store = self.store,
                .len = self.len, .precision = self.precision, .scale = self.scale, .rule_fn = self.rule_fn,
                .type_text = self.type_text, .convert = self.convert, .insert_expr = self.insert_expr,
                .is_unique = self.is_unique,
                .is_embed = self.is_embed, .embed_prefix = self.embed_prefix, .generated_sql = self.generated_sql,
                .enc_key = self.enc_key, .enc_det = self.enc_det, .enc_search = self.enc_search,
                .is_version = self.is_version, .is_soft_delete = self.is_soft_delete,
                .is_insert_only = self.is_insert_only, .version_by_fn = self.version_by_fn,
                .default_by = self.default_by, .on_update_by = self.on_update_by,
                .db_default_sql = self.db_default_sql, .comment_text = self.comment_text,
                .renamed_from_name = self.renamed_from_name };
        }

        /// 列名（不按表的命名规则算）
        @also_called("column", "column_name", "rename", "db_name", "name")
        pub fn named(self: ColT(T), n: []const u8) ColT(T) {
            var c = self;
            c.col_name = n;
            return c;
        }

        /// 建表时文本列写成 VARCHAR(n)
        @also_called("max_length", "max_len", "size", "varchar")
        pub fn length(self: ColT(T), n: u32) ColT(T) {
            var c = self;
            c.len = n;
            return c;
        }

        /// 小数列一共几位、小数点后几位：建表时写成 NUMERIC(total, scale)，query.check 也照它查
        @also_called("precision", "scale", "numeric")
        pub fn digits(self: ColT(T), total: u32, scale: u32) ColT(T) {
            var c = self;
            c.precision = total;
            c.scale = scale;
            return c;
        }

        /// 值要合的规则（标准库 std.core.fmt.schema 的）：query.check 查，写库时不查。
        /// `col.text().length(120).rule(schema.str().min(1).email())`
        pub fn rule(comptime self: ColT(T), comptime r: $R) ColT(T) {
            comptime var c = self;
            c.rule_fn = RuleOf(T, R, r).reason;
            return c;
        }

        /// 建表时的类型照写（库里才有的类型、要带字符集的）：`col.text().db_type("CITEXT")`
        @also_called("sql_type", "type_name", "column_type")
        pub fn db_type(self: ColT(T), name: []const u8) ColT(T) {
            var c = self;
            c.type_text = name;
            return c;
        }

        /// 值由库里的函数转换（存成别的样子、只有库能解的）：写入时套 write，读出、条件、排序里套 read；$1 是值 / 列。
        /// `col.text().sql_convert(.{ .sql = "unhex($1)" }, .{ .sql = "hex($1)" })`；各家写法不同时分开给 .sqlite / .postgres / .mysql
        pub fn sql_convert(self: ColT(T), read: SqlFn, write: SqlFn) ColT(T) {
            var c = self;
            c.convert = .{ .read, .write };
            return c;
        }

        /// 插入时这一列写一段 SQL，$1 是给的值（可以不用）：`col.bigint().pk().auto().insert_sql(.{ .postgres = "nextval('ids')" })`、
        /// `col.text().insert_sql(.{ .sql = "upper($1)" })`。改的时候照旧写值；读写都要转换的用 .sql_convert。
        /// 和 .auto() 一起写时插入会写这一列，PostgreSQL / SQLite 照旧回填
        pub fn insert_sql(self: ColT(T), f: SqlFn) ColT(T) {
            var c = self;
            c.insert_expr = f;
            return c;
        }

        /// 建表时加 UNIQUE
        pub fn unique(self: ColT(T)) ColT(T) {
            var c = self;
            c.is_unique = true;
            return c;
        }

        /// 值对象的列名前缀（默认 字段名_）
        pub fn prefix(self: ColT(T), p: []const u8) ColT(T) {
            var c = self;
            c.embed_prefix = p;
            return c;
        }

        /// 生成列：值由数据库按 sql 算（GENERATED ALWAYS AS (sql) STORED），写入时不写它
        @also_called("computed", "generated_as", "stored_as")
        pub fn generated(self: ColT(T), sql_text: []const u8) ColT(T) {
            var c = self;
            c.generated_sql = sql_text;
            return c;
        }

        /// 加密的列（文本）：会话上叫 key 的数据密钥；deterministic() 时同一个值密文一样，能当相等的条件
        pub fn encrypted(self: ColT(T), key: []const u8) ColT(T) {
            var c = self;
            c.enc_key = key;
            return c;
        }

        pub fn deterministic(self: ColT(T)) ColT(T) {
            var c = self;
            c.enc_det = true;
            return c;
        }

        /// 加密的列能搜：`u.phone.contains("8800")`、starts_with、ends_with，也能比相等（同 deterministic）。搜的词至少 4 个半角宽（两个汉字），
        /// 短了报 encrypted_search_too_short；库里看得出两行有没有一样的片段，列每个字多占 12 个字节
        pub fn searchable(self: ColT(T)) ColT(T) {
            var c = self;
            c.enc_det = true;
            c.enc_search = true;
            return c;
        }

        /// 乐观锁的版本列（整数，每次改加一）
        @also_called("row_version", "concurrency_token", "optimistic_lock")
        pub fn version(self: ColT(T)) ColT(T) {
            if (#type_kind(T) != .int)
                #compile_error("version() is for an integer column; give another type its rule: version_by(next)");
            var c = self;
            c.is_version = true;
            return c;
        }

        /// 自己定下一个版本的乐观锁（UUID、随机串）：插入时没给值、每次改都写 next() 的值
        pub fn version_by(self: ColT(T), comptime next: *const fn () T) ColT(T) {
            var c = self;
            c.is_version = true;
            c.version_by_fn = Erased(T, next).call;
            return c;
        }

        /// 逻辑删除的标记列
        @also_called("deleted_flag", "paranoid")
        pub fn soft_delete(self: ColT(T)) ColT(T) {
            var c = self;
            c.is_soft_delete = true;
            return c;
        }

        /// insert 以后不改
        pub fn insert_only(self: ColT(T)) ColT(T) {
            var c = self;
            c.is_insert_only = true;
            return c;
        }

        /// 插入时没给值就写 f() 的值：insert(E).value(.{ … }) 里没写这一列就是没给。
        /// 整个实体变量插进去的分不出来，照值看：数是 0、文本是空串、可空的是 null、日期 / UUID 全是 0 算没给；
        /// bool 和枚举哪个值都是值，写实体时这一列一定要写、照写的来
        @also_called("default_value", "with_default", "initial")
        pub fn default(self: ColT(T), comptime f: *const fn () T) ColT(T) {
            var c = self;
            c.default_by = Erased(T, f).call;
            return c;
        }

        /// 更新时写 f() 的值（按主键改、按条件改都是）；按条件改时明确给了这一列的照给的
        @also_called("updated", "auto_update")
        pub fn on_update(self: ColT(T), comptime f: *const fn () T) ColT(T) {
            var c = self;
            c.on_update_by = Erased(T, f).call;
            return c;
        }
    };
}

// 属性里的函数不带列的类型：值先转成 SqlValue
fn Erased(T: type, comptime f: *const fn () T) type {
    return struct {
        pub fn call() SqlValue {
            const by: *const fn () T = f;
            return value_of(by());
        }
    };
}

// “没给”的值：数是 0、文本是空串、日期 / UUID 全是 0
pub fn blank(T: type) T {
    if (comptime !has_blank(T)) {
        unreachable; // 每个字段都会实例化：没有空值的类型走不到这里
    } else if (comptime #type_kind(T) == .slice) {
        return &.{};
    } else if (comptime #type_kind(T) == .decimal) {
        return 0;
    } else {
        return #zero(T);
    }
}

pub fn has_blank(T: type) bool {
    return switch (#type_kind(T)) {
        .int, .float, .bool, .slice, .decimal => true,
        else => T in .{ Date, DateTime, TimeOfDay, Uuid },
    };
}

/// 列的描述里字段的类型
pub fn ValueOf(C: type) type {
    return C.Value;
}

fn same(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for x, i in a, [0..) {
        if (x != b[i]) return false;
    }
    return true;
}

/// 实体（或任何结构体）的字段当枚举：`.only(&.{ .name, .age })`、`.to_map(.id)` 的参数类型，写错是编译错误、编辑器能补全
pub fn Field(E: type) type {
    comptime var es: [#fields(E).len]#EnumField = undefined;
    comptime {
        for f, i in #fields(E), [0..) {
            es[i] = .{ .name = f.name, .value = i as i64 };
        }
    }
    return #Enum(&es);
}

/// 一串枚举值的名字（编译期调：分配落在编译期的格子上）
pub fn tag_names(xs: $X) []const []const u8 {
    var buf: [1]u8 = undefined;
    var fb = mem.FixedBuffer.init(&buf);
    const out = mem.alloc(fb.allocator(), []const u8, xs.len);
    for v, i in xs, [0..) { out[i] = #tag_name(v); }
    return out;
}
