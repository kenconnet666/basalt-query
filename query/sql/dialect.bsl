//*
方言（docs/design.md 第 2 节）：每个数据库一份编译期的常量表 + 几个钩子。渲染器（render.bsl）对任何方言写一份，差异都在这里。
*//

import .plan.{Func};
import ..run.tx.{TxOptions, Isolation};

pub const Placeholder = enum { question, dollar_n, question_n }; // ? / $1 / ?1

/// 能力表：几家不一样、用到没有的是错误（渲染时报 error.unsupported，带名字）的那些；三家都有的（RIGHT JOIN、窗口函数）不在这里
pub const Caps = struct {
    returning: bool = false,
    row_locks: bool = false, // SELECT … FOR UPDATE [NOWAIT | SKIP LOCKED]
    key_locks: bool = false, // FOR NO KEY UPDATE、FOR KEY SHARE
    distinct_on: bool = false, // SELECT DISTINCT ON (…)
    arrays: bool = false, // 数组列
};

/// upsert 的语法：SQLite / PostgreSQL 是 `ON CONFLICT (主键) DO UPDATE SET c = excluded.c`；MySQL 是 `AS new ON DUPLICATE KEY UPDATE c = new.c`
pub const ConflictStyle = enum { on_conflict, on_duplicate_key };

pub const GroupingStyle = enum { none, standard, mysql };

/// 建表时一列的类型（query/ddl/ddl.bsl 按字段的类型定，各方言给自己的类型名）。
/// 放不进 BIGINT 的整数分三档：uint64（u64）、int128（65 … 128 位）、int256（129 … 256 位）；wide_float 是 f80 / f128（要精确：PG NUMERIC，别家存文本）
pub const ColType = enum {
    int, bigint, uint64, int128, int256, float, wide_float, bool_, text, decimal, date, time, datetime, uuid, json,
    bytes
};

/// 建表时注释的写法
pub const CommentStyle = enum { none, on_column, statement };

pub const Dialect = struct {
    name: []const u8,
    placeholder: Placeholder,
    quote_open: u8,
    quote_close: u8,
    caps: Caps,
    /// 中性函数在这个方言里的名字；null 是没有（渲染报错）
    func_name: *const fn (Func) ?[]const u8,
    /// 十进制的参数是按文本绑的（SQLite）：和算出来的值（合计、乘法）比、算的时候要先 CAST 成数，不然是数和文字比，恒为假
    text_decimals: bool = false,
    /// LIMIT / OFFSET 要不要在没有 LIMIT 时补一个很大的数（SQLite、MySQL 的 OFFSET 前面必须有 LIMIT）
    int_div: []const u8 = " / ", // 整除：MySQL 的 / 除整数得小数，要写 DIV
    comma_only_distinct: bool = false, // 去重的拼接只能用逗号分（SQLite 的 DISTINCT 聚合只收一个参数）
    offset_needs_limit: bool,
    /// LIKE 的转义字符（反斜杠）在 SQL 里怎么写：MySQL 的字符串里反斜杠本身是转义（默认的 sql_mode），要写两个
    like_escape: []const u8 = "'\\'",
    glob: bool = false, // contains、starts_with、ends_with 用 GLOB 不用 LIKE：SQLite 的 LIKE 不分 ASCII 的大小写（和 =、内存里、别的库都不一样），也用不上普通的索引
    /// 选出来的 `列 IS NOT NULL` 写成 `typeof(列) <> 'null'`：SQLite 为了判空会把整块照片、长文读出来（三兆的 35 毫秒），typeof 只看行头。
    /// 条件里的照旧（能用索引、部分索引）
    null_by_type: bool = false,
    /// 只有 OFFSET 时补的 LIMIT（SQLite 认 -1；MySQL 要一个很大的数，官方文档写的是 18446744073709551615）
    no_limit: []const u8 = "-1",
    /// GROUP BY ROLLUP / CUBE 怎么写：standard 是 ROLLUP(…) / CUBE(…)（PostgreSQL），mysql 是 … WITH ROLLUP（没有 CUBE），none 是都没有（SQLite）
    grouping: GroupingStyle = .none,
    /// 建表：列的类型名、单列的自增主键整列怎么写、当键的文本（MySQL 的 TEXT 不能当主键 / 唯一）
    type_name: *const fn (ColType) []const u8 = sqlite_type_name,
    auto_pk: []const u8 = "INTEGER PRIMARY KEY AUTOINCREMENT",
    text_key: []const u8 = "TEXT",
    row_word: []const u8 = "", // VALUES 里每一行前面写什么：MySQL 是 ROW
    /// 部分索引（CREATE INDEX … WHERE …）：MySQL 没有
    partial_index: bool = true,
    /// 表、列的注释怎么写：none（SQLite 没有）、on_column（MySQL：列上 COMMENT '…'、表后 COMMENT = '…'）、statement（PostgreSQL：另外的 COMMENT ON …）
    comments: CommentStyle = .none,
    /// code-first 同步读库里的一张表，都是一个参数（表名，写 ?）。列：每行 列名、可空（YES / NO）、类型、注释（没有是空串或 NULL）
    columns_sql: []const u8 = "select name, case when \"notnull\" = 0 then 'YES' else 'NO' end, type, '' from pragma_table_info(?) order by cid",
    /// 表的注释：一行一列；空的是这个方言没有
    table_comment_sql: []const u8 = "",
    /// 索引的名字：一行一个
    indexes_sql: []const u8 = "select name from sqlite_master where type = 'index' and tbl_name = ?",
    /// 外键：每行 外键的编号（同一条的列挨着、按先后）、列、被引用的表
    foreign_keys_sql: []const u8 = "select cast(id as text), \"from\", \"table\" from pragma_foreign_key_list(?) order by id, seq",
    /// INSERT 的 VALUES 里能不能写 DEFAULT：SQLite 不认，要按“写了哪些列”拆成几条
    default_in_values: bool = true,
    /// 一条 INSERT 插几行时，自增列的新值给的是第一行的（MySQL 的 LAST_INSERT_ID）还是最后一行的（SQLite 的 rowid）
    first_insert_id: bool = false,
    /// 已有的表能不能加外键（ALTER TABLE … ADD FOREIGN KEY）：SQLite 只能建表时写
    add_foreign_key: bool = false,
    /// schema 是 ATTACH 进来的库（SQLite）：建索引时写在索引名前、不写在表前，外键只能指同一个库里的表（不写 schema）
    attached_schemas: bool = false,
    /// 事务里按名字拿的锁（Tx.advisory_lock）：等到拿到、拿不到就算了，都是一个参数（名字）、事务结束自动放；第二条给一个布尔。空的是没有
    advisory_lock_sql: []const u8 = "",
    advisory_try_lock_sql: []const u8 = "",
    /// 事务里发通知（Tx.notify）：两个参数（频道、载荷），提交时才送出；空的是没有
    notify_sql: []const u8 = "",
    /// 看查询计划：加在 SELECT 前面的话（null 是不支持）和结果里读哪一列（每行一段文字）
    explain: ?[]const u8 = null,
    explain_col: i32 = 0,
    /// 一条语句最多几个绑定参数（超过要拆：INSERT 按行拆，IN 列表太长是错误）
    max_params: u32 = 32766,
    conflict: ConflictStyle = .on_conflict,
    /// 不是“名字(参数)”就能写的函数：模板，$1 / $2 是参数（日期函数各家写法差得多）；给 null 的再查 func_name
    func_sql: *const fn (Func) ?[]const u8 = no_func_sql,
    /// 开事务的语句（按顺序跑，空的跳过）：隔离级别、只读各家写法不同
    begin: *const fn (TxOptions) [3][]const u8 = ansi_begin,
    /// UPDATE 里改 JSON 的一部分怎么写（json_set / jsonb_set / JSON_SET）
    json_style: JsonStyle = .sqlite,
    /// 日期按格式写成文字用哪个函数（dates.format）：PostgreSQL 的 to_char、SQLite 的 strftime、MySQL 的 DATE_FORMAT
    date_text: DateTextStyle = .to_char,
    /// 字符串字面量里反斜杠是不是转义（MySQL 默认的 sql_mode）
    backslash_escapes: bool = false,
    /// 占位符没有编号、又要 SELECT 里的式子和 GROUP BY 的一样（MySQL 的 only_full_group_by）：分组键里的参数写成字面量
    group_params_inline: bool = false,
    /// UPDATE / DELETE 里的子查询不能直接读正在写的表、IN 的子查询不能带 LIMIT（MySQL）：多套一层派生表
    wrap_subqueries: bool = false,
    /// HAVING 里认不认分组用的表达式（MySQL 不认：只认分组的列、选出来的列和聚合）
    having_expressions: bool = true,
    /// 索引的种类（Index.using）写在哪：PostgreSQL 在列前面（USING gin (…)，什么都收），MySQL 在列后面（只有 btree、hash），SQLite 没有
    index_using: IndexUsing = .none,
    /// 排序规则的名字要不要加引号（PostgreSQL 的 "C"）
    quote_collation: bool = false,
    /// substr 的位置和长度只收 32 位整数（PostgreSQL）：从 BIGINT 的列、式子来的转一下
    substr_int32: bool = false,
    /// 一条语句大约最多几个字节（0 不限）：MySQL 的服务器拒收超过 max_allowed_packet 的；多行插入按它拆
    max_packet: usize = 0,
    /// Tx.lock 怎么锁一行：SELECT … FOR UPDATE，或者（SQLite 这类没有行锁的）把主键写回自己的 UPDATE 拿写锁
    row_lock: RowLock = .for_update,
};

pub const RowLock = enum { for_update, write_back };

pub const IndexUsing = enum { none, before_columns, after_columns };

pub const DateTextStyle = enum { to_char, strftime, date_format };

pub const JsonStyle = enum { sqlite, postgres, mysql };

pub fn no_func_sql(f: Func) ?[]const u8 {
    _ = f;
    return null;
}

/// ANSI / PostgreSQL 的日期函数（EXTRACT、date + 整数、date - date）
/// SQLite 的类型名（类型亲和性：日期、UUID、JSON 都存文本）。宽整数不写类型（BLOB 亲和，值原样存）：
/// 放得进 i64 的是整数、放不进的是十进制文本——写 INTEGER / NUMERIC 的话，大的文本会被转成 REAL、丢精度
pub fn sqlite_type_name(t: ColType) []const u8 {
    return switch (t) {
        .int, .bigint, .bool_ => "INTEGER",
        .uint64, .int128, .int256, .wide_float => "",
        .float => "REAL",
        .decimal => "NUMERIC",
        .bytes => "BLOB",
        .text, .date, .time, .datetime, .uuid, .json => "TEXT",
    };
}

pub fn ansi_func_sql(f: Func) ?[]const u8 {
    return switch (f) {
        .join_text_distinct => "string_agg(DISTINCT ($1)::text, $2 ORDER BY ($1)::text)", // 去重的只能按自己排
        .join_text => "string_agg(($1)::text, $2$o)",
        .log2 => "(ln($1) / ln(2))", // PG 的 log(b, x) 只收 numeric
        .round => "(sign($1) * floor(abs($1) + 0.5))", // 远离 0（同 #round）：浮点的 round 是“四舍六入五成双”
        .log10 => "log($1)", // PG 的 log(x) 是以 10 为底
        .year => "CAST(EXTRACT(YEAR FROM $1) AS INTEGER)",
        .month => "CAST(EXTRACT(MONTH FROM $1) AS INTEGER)",
        .day => "CAST(EXTRACT(DAY FROM $1) AS INTEGER)",
        .hour => "CAST(EXTRACT(HOUR FROM $1) AS INTEGER)",
        .minute => "CAST(EXTRACT(MINUTE FROM $1) AS INTEGER)",
        .second => "CAST(floor(EXTRACT(SECOND FROM $1)) AS INTEGER)", // 转整数是四舍五入：59.7 秒会变成 60
        .add_days => "($1 + CAST($2 AS INTEGER))",
        .add_months => "CAST($1 + ($2) * INTERVAL '1 month' AS DATE)",
        .ts_add_seconds => "($1 + ($2) * INTERVAL '1 second')",
        .ts_add_months => "($1 + ($2) * INTERVAL '1 month')",
        // 两边都只看整秒（同 DateTime.seconds_until）
        .ts_seconds_between => "CAST(floor(EXTRACT(EPOCH FROM $2)) - floor(EXTRACT(EPOCH FROM $1)) AS BIGINT)",
        .ts_time_of_day => "CAST($1 AS TIME)",
        .day_of_year => "CAST(EXTRACT(DOY FROM $1) AS INTEGER)",
        .weekday => "(CAST(EXTRACT(ISODOW FROM $1) AS INTEGER) - 1)", // 星期一是 0
        .to_days => "($1 - DATE '1970-01-01')",
        .concat => "($1 || $2)",
        .cast_int => "CAST($1 AS BIGINT)",
        .cast_float => "CAST($1 AS DOUBLE PRECISION)",
        .cast_text => "CAST($1 AS TEXT)",
        .cast_decimal => "CAST($1 AS NUMERIC)",
        .trunc_year => "CAST(date_trunc('year', $1) AS DATE)",
        .trunc_quarter => "CAST(date_trunc('quarter', $1) AS DATE)",
        .trunc_month => "CAST(date_trunc('month', $1) AS DATE)",
        .trunc_week => "CAST(date_trunc('week', $1) AS DATE)",
        .trunc_day => "CAST(date_trunc('day', $1) AS DATE)",
        .ts_trunc_year => "date_trunc('year', $1)",
        .ts_trunc_quarter => "date_trunc('quarter', $1)",
        .ts_trunc_month => "date_trunc('month', $1)",
        .ts_trunc_week => "date_trunc('week', $1)",
        .ts_trunc_day => "date_trunc('day', $1)",
        .ts_trunc_hour => "date_trunc('hour', $1)",
        .ts_trunc_minute => "date_trunc('minute', $1)",
        .ts_trunc_second => "date_trunc('second', $1)",
        else => null,
    };
}

/// BEGIN，再用 SET TRANSACTION 设隔离级别和只读（PostgreSQL 的写法，ANSI 也是这样）
pub fn ansi_begin(o: TxOptions) [3][]const u8 {
    return .{ "begin", isolation_sql(o.isolation), if (o.read_only) "set transaction read only" else "" };
}

/// SET TRANSACTION ISOLATION LEVEL …（default 是空的：不设）
pub fn isolation_sql(i: Isolation) []const u8 {
    return switch (i) {
        .default => "",
        .read_committed => "set transaction isolation level read committed",
        .repeatable_read => "set transaction isolation level repeatable read",
        .serializable => "set transaction isolation level serializable",
    };
}

fn ansi_func(f: Func) ?[]const u8 {
    return switch (f) {
        .lower => "lower",
        .upper => "upper",
        .length => "length",
        .octet_length => "octet_length",
        .trim => "trim",
        .ltrim => "ltrim",
        .rtrim => "rtrim",
        .coalesce => "coalesce",
        .abs => "abs",
        .least => "least",
        .greatest => "greatest",
        .count => "count",
        .sum => "sum",
        .min => "min",
        .max => "max",
        .avg => "avg",
        .count_distinct, .sum_distinct, .avg_distinct => null, // render 自己写 COUNT(DISTINCT x)
        .join_text, .join_text_distinct => null, // func_sql 的模板：GROUP_CONCAT / string_agg
        .cast_int, .cast_float, .cast_text, .cast_decimal => null, // func_sql 的模板：CAST(x AS 各家的类型名)
        .substr => "substr", // 从 1 数、按字符
        .sqrt => "sqrt",
        .floor => "floor",
        .ceil => "ceil",
        .round => "round", // 远离 0（同 #round）
        .exp => "exp",
        .ln => "ln",
        .log10 => "log10",
        .sin => "sin",
        .cos => "cos",
        .tan => "tan",
        .asin => "asin",
        .acos => "acos",
        .atan => "atan",
        .power => "power",
        .atan2 => "atan2",
        .log2 => "log2", // PG 走 func_sql 的模板
        .trunc_num => "trunc",
        .year, .month, .day, .hour, .minute, .second, .add_days, .to_days, .add_months, .ts_add_seconds, .ts_add_months,
        .ts_seconds_between, .ts_time_of_day, .day_of_year, .weekday, .concat => null, // 日期、拼接、空值也能比的相等：func_sql 的模板
        .trunc_year, .trunc_quarter, .trunc_month, .trunc_week, .trunc_day, .ts_trunc_year, .ts_trunc_quarter,
        .ts_trunc_month, .ts_trunc_week, .ts_trunc_day, .ts_trunc_hour, .ts_trunc_minute, .ts_trunc_second, .date_text,
        .collate => null, // 日期截断：func_sql 的模板
    };
}

/// 通用的 ANSI 风格（双引号、? 占位符）：核心自己的测试用；各数据库的方言在各自的适配包里（query.sqlite 的 sqlite_dialect 等）
pub const ansi = Dialect{
    .name = "ansi",
    .placeholder = .question,
    .quote_open = '"',
    .quote_close = '"',
    .caps = .{},
    .func_name = ansi_func,
    .offset_needs_limit = false,
};
