//*
经 basalt-sql-drive 的 postgres跑 ORM：照驱动的统一契约展开 query.Adapter（query/adapter.bsl），下面每个函数一行转发给它（包里的测试和使用的人照旧调这些名字）。
    const rows = try all(a, &conn, rendered, Row);
    const rows = try to_list(a, &conn, q);            // LINQ 写的查询
*//

import std.core.mem;
import std.core.collections.{HashMap};
import postgres;
import query;
import query.{Rendered, PkType};
import sql;
import .dialect.{postgres_dialect};

/// PostgreSQL 的那一份
pub const A = query.Adapter(postgres.Conn, postgres_dialect);

pub fn all(a: mem.Allocator, conn: *postgres.Conn, r: Rendered, Row: type) ![]Row {
    return A.all(a, conn, r, Row);
}

pub fn run(a: mem.Allocator, conn: *postgres.Conn, r: Rendered) !sql.Exec {
    return A.run(a, conn, r);
}

pub fn insert(a: mem.Allocator, conn: *postgres.Conn, E: type, rows: []const E) !void {
    return A.insert(a, conn, E, rows);
}

/// 插一行、读回整行（库里的默认值、自增的主键）
/// 存一个父行和它一个一对多关系（rel）的子行：按 opts.key 对上库里已有的子行，改、插、按 opts.removed 处理不在列表里的；整个在一个事务里
pub fn save(a: mem.Allocator, conn: *postgres.Conn, P: type, parent: P, comptime rel: []const u8, children: []const query.RelTarget(P, rel), comptime opts: query.SaveOptions) !query.Saved(P, query.RelTarget(P, rel)) {
    return A.save(a, conn, P, parent, rel, children, opts);
}

pub fn insert_returning(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !E {
    return A.insert_returning(a, conn, E, row);
}

pub fn insert_one(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !PkType(E) {
    return A.insert_one(a, conn, E, row);
}

/// 按主键批量改（同一组列合成一条 CASE … WHEN 的语句），返回改了几行
/// 按主键只改这几个字段（别的列不动），返回改了几行
pub fn update_only(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E, comptime fields: []const []const u8) !u64 {
    return A.update_only(a, conn, E, row, fields);
}

pub fn update_many(a: mem.Allocator, conn: *postgres.Conn, E: type, rows: []const E) !u64 {
    return A.update_many(a, conn, E, rows);
}

pub fn update(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !u64 {
    return A.update(a, conn, E, row);
}

pub fn delete(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !u64 {
    return A.delete(a, conn, E, row);
}

pub fn upsert(a: mem.Allocator, conn: *postgres.Conn, E: type, rows: []const E, opts: query.UpsertOptions = .{}) !void {
    return A.upsert(a, conn, E, rows, opts);
}

pub fn hard_delete(a: mem.Allocator, conn: *postgres.Conn, E: type, row: E) !u64 {
    return A.hard_delete(a, conn, E, row);
}

pub fn delete_where(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !u64 {
    return A.delete_where(a, conn, q);
}

/// 按条件改 JSON 列的几处（一条 UPDATE），返回改了几行
pub fn update_json(a: mem.Allocator, conn: *postgres.Conn, E: type, comptime field: []const u8, edits: []const query.JsonEdit, q: $Q) !u64 {
    return A.update_json(a, conn, E, field, edits, q);
}

pub fn update_where(a: mem.Allocator, conn: *postgres.Conn, E: type, sets: $S, q: $Q) !u64 {
    return A.update_where(a, conn, E, sets, q);
}

/// 会话：拦截器（query.Tenant、自己写的）和数据密钥（@Encrypted）挂在上面；fetch / insert / update / delete …同下面这些函数，少一个 conn
pub fn session(conn: *postgres.Conn, opts: A.SessionOptions) A.Session {
    return A.session(conn, opts);
}

/// 一行一行读：`var rows = try stream(a, &conn, q); defer rows.deinit(); while (try rows.next()) |r| { … }`
pub fn stream(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !query.RowStream(postgres.Conn.Rows, Q.Row) {
    return A.stream(a, conn, q);
}

/// 原生 SQL：`sql_query(a, &conn, "select … where age > ? and id in (?)", .{ age, ids }, Row)`（? 换成占位符、切片展开、query.Ident 是标识符）
pub fn sql_query(a: mem.Allocator, conn: *postgres.Conn, text: []const u8, args: $Args, Row: type) ![]Row {
    return A.sql_query(a, conn, text, args, Row);
}

pub fn sql_exec(a: mem.Allocator, conn: *postgres.Conn, text: []const u8, args: $Args) !sql.Exec {
    return A.sql_exec(a, conn, text, args);
}

/// 分页带总行数：第 index 页（从 1 数）、每页 size 行
pub fn page(a: mem.Allocator, conn: *postgres.Conn, q: $Q, index: u64, size: u64) !query.Page(Q.Row) {
    return A.page(a, conn, q, index, size);
}

/// 查询计划：一行一行的文字
pub fn explain(a: mem.Allocator, conn: *postgres.Conn, q: $Q) ![]const []const u8 {
    return A.explain(a, conn, q);
}

/// 按条件改、值是表达式：select 的字段名是要改的字段
pub fn update_set(a: mem.Allocator, conn: *postgres.Conn, E: type, q: $Q) !u64 {
    return A.update_set(a, conn, E, q);
}

/// 按实体建表 / 删表（code-first）
pub fn create_table(a: mem.Allocator, conn: *postgres.Conn, E: type) !void {
    return A.create_table(a, conn, E);
}

pub fn drop_table(a: mem.Allocator, conn: *postgres.Conn, E: type) !void {
    return A.drop_table(a, conn, E);
}

/// 出口方法（同 easy-query 的 first / firstOrThrow / single / find / findOrThrow / toSQL / toMap）
pub fn first(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !?Q.Row {
    return A.first(a, conn, q);
}

pub fn first_or_error(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !Q.Row {
    return A.first_or_error(a, conn, q);
}

pub fn single(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !Q.Row {
    return A.single(a, conn, q);
}

pub fn find(a: mem.Allocator, conn: *postgres.Conn, E: type, key: query.PkType(E)) !?E {
    return A.find(a, conn, E, key);
}

pub fn find_or_error(a: mem.Allocator, conn: *postgres.Conn, E: type, key: query.PkType(E)) !E {
    return A.find_or_error(a, conn, E, key);
}

pub fn to_sql(a: mem.Allocator, q: $Q) !query.Rendered {
    return A.to_sql(a, q);
}

pub fn to_map(a: mem.Allocator, conn: *postgres.Conn, q: $Q, comptime key: []const u8) !HashMap(query.FieldType(Q.Row, key), Q.Row) {
    return A.to_map(a, conn, q, key);
}

pub fn to_list(a: mem.Allocator, conn: *postgres.Conn, q: $Q) ![]Q.Row {
    return A.to_list(a, conn, q);
}

/// 聚合：直接给值（count / any / sum / min / max / avg）
pub fn count(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !i64 {
    return A.count(a, conn, q);
}

pub fn any(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !bool {
    return A.any(a, conn, q);
}

pub fn sum(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !query.Opt(Q.Row) {
    return A.sum(a, conn, q);
}

pub fn min(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !query.Opt(Q.Row) {
    return A.min(a, conn, q);
}

pub fn max(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !query.Opt(Q.Row) {
    return A.max(a, conn, q);
}

pub fn avg(a: mem.Allocator, conn: *postgres.Conn, q: $Q) !?f64 {
    return A.avg(a, conn, q);
}
