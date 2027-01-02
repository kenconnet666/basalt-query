//*
从目录读迁移文件（`V001__x.sql`、`R__views.sql`、`V003__x.postgres.sql`）：本方言的覆盖版本盖掉同版本的通用版本；
别的方言的覆盖版本、不是迁移文件的（README、子目录）跳过；同一个版本有两份通用的是错误（duplicate_version）。
    const files = try migrate.load_dir(a, "migrations", "postgres");
*//

import std.core.mem;
import std.core.fmt;
import std.core.collections.{List};
import std.io;
import std.io.fs;
import .files.{Migration, parse_name, load};

pub fn load_dir(a: mem.Allocator, dir: []const u8, dialect: []const u8) ![]const Migration {
    const entries = try fs.read_dir_path(a, dir);
    var out = List(Migration).init(a);
    errdefer out.deinit();
    var specific = List(bool).init(a); // out[i] 是不是本方言的覆盖版本
    defer specific.deinit();
    for e in entries {
        if (e.is_dir) continue;
        const p = parse_name(a, e.name) ?? continue;
        if (p.dialect != null and p.dialect != dialect) continue;
        const sql = try fs.read_file(io.blocking(), a, fmt.alloc_print(a, $"{dir}/{e.name}"));
        const m = load(a, e.name, sql, dialect) ?? continue;
        const is_specific = p.dialect != null;
        var replaced = false;
        for old, i in out.items, [0..) {
            if (old.kind == m.kind
                    and old.version == m.version
                    and (m.kind == .versioned or old.description == m.description)) {
                if (is_specific and !specific.items[i]) {
                    out.items[i] = m;
                    specific.items[i] = true;
                } else if (is_specific == specific.items[i]) {
                    return error.duplicate_version;
                }
                replaced = true;
                break;
            }
        }
        if (!replaced) {
            out.push(m);
            specific.push(is_specific);
        }
    }
    specific.deinit();
    return out.to_owned_slice();
}
