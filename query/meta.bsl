//*
实体的元数据（表名、列、主键、关系）：在编译期读属性和 relations，造成一份放在只读段里的常量表，运行时的翻译（translate）按名字查它。
    const m = MetaOf(User).meta;       // m.table、m.fields、m.pk、m.rels
关系的目标实体用函数取（`rel.target()`）：两个实体互相引用时常量表不会无限展开。
*//

import .attrs.{Table, Pk, Column, SoftDelete, Version};
import .relations.{Kind};

pub const FieldMeta = struct { name: []const u8, column: []const u8, nullable: bool, enc_key: []const u8 = "", json: bool = false, enc_det: bool = false, bytes: bool = false }; // enc_key：@Encrypted 的密钥名（空的不加密）；json：@Column(.{ .store = .json })，存成 JSON 文本；bytes：.store = .bytes，二进制

pub const RelMeta = struct {
    name: []const u8,
    kind: Kind,
    /// 目标实体的元数据
    target: *const fn () *const Meta,
    from: []const []const u8,
    to: []const []const u8,
    through: ?*const fn () *const Meta,
    through_from: []const []const u8,
    through_to: []const []const u8,
    skip_interceptors: []const []const u8 = &.{}, // 沿这个关系读目标表时关掉的拦截器
    order_by: []const []const u8 = &.{}, // one_of_many：按这几个字段排序取第一行
    descending: bool = false,
};

pub const Meta = struct {
    table: []const u8,
    pk: []const []const u8,
    fields: []const FieldMeta,
    rels: []const RelMeta,
    soft_delete: i32 = -1, // @SoftDelete 的字段（fields 里的下标）；没有是 -1
    version: i32 = -1, // @Version 的字段（fields 里的下标）；没有是 -1

    pub fn field(self: *const Meta, name: []const u8) ?*const FieldMeta {
        for *f in self.fields {
            if (f.name == name) return f;
        }
        return null;
    }

    pub fn rel(self: *const Meta, name: []const u8) ?*const RelMeta {
        for *r in self.rels {
            if (r.name == name) return r;
        }
        return null;
    }
};

pub fn MetaOf(E: type) type {
    return struct {
        const n = #fields(E).len;
        const fields_arr: [n]FieldMeta = comptime build_fields(E);
        const pk_info: PkInfo(n) = comptime build_pk(E);
        const table_buf: NameBuf = comptime build_table(E);
        const rels_arr: [comptime rel_count(E)]RelMeta = comptime build_rels(E);
        pub const meta: Meta = .{
            .table = table_buf.bytes[0..table_buf.len],
            .pk = pk_info.names[0..pk_info.count],
            .fields = fields_arr[0..],
            .rels = rels_arr[0..],
            .soft_delete = comptime attr_field_index(E, SoftDelete),
            .version = comptime attr_field_index(E, Version),
        };

        pub fn get() *const Meta {
            return &meta;
        }
    };
}

const NameBuf = struct { bytes: [96]u8, len: usize };

fn PkInfo(comptime N: usize) type {
    return struct { names: [N][]const u8, count: usize };
}

// 结构体名转蛇形再加 s：User → users、OrderItem → order_items、Category → categorys（要别的写 @Table）
fn default_table(comptime name: []const u8) NameBuf {
    comptime var out: NameBuf = undefined;
    comptime var n: usize = 0;
    comptime {
        for ch, i in name, [0..) {
            if (ch >= 'A' and ch <= 'Z') {
                if (i != 0) {
                    out.bytes[n] = '_';
                    n += 1;
                }
                out.bytes[n] = ch + 32;
            } else {
                out.bytes[n] = ch;
            }
            n += 1;
        }
        out.bytes[n] = 's';
        out.len = n + 1;
    }
    return out;
}

// 带属性 A 的那个字段在 #fields(E) 里的下标；没有是 -1
fn attr_field_index(E: type, A: type) i32 {
    comptime var r: i32 = -1;
    comptime {
        var i: i32 = 0;
        for f in #fields(E) {
            if (#attr(f, A)) |_| r = i;
            i += 1;
        }
    }
    return r;
}

fn build_table(E: type) NameBuf {
    comptime var out: NameBuf = default_table(#type_name(E));
    comptime {
        if (#attr(E, Table)) |t| {
            if (t.name.len != 0) {
                for ch, i in t.name, [0..) { out.bytes[i] = ch; }
                out.len = t.name.len;
            }
        }
    }
    return out;
}

fn build_fields(E: type) [#fields(E).len]FieldMeta {
    comptime var fs: [#fields(E).len]FieldMeta = undefined;
    comptime {
        for f, i in #fields(E), [0..) {
            var column: []const u8 = f.name;
            var json = false;
            var bytes = false;
            if (#attr(f, Column)) |c| {
                if (c.name.len != 0) column = c.name;
                json = c.store == .json;
                bytes = c.store == .bytes;
            }
            const enc_key: []const u8 = if (#attr(f, Encrypted)) |e| e.key else "";
            if (enc_key.len != 0 and f.type != []const u8 and f.type != ?[]const u8) #compile_error("@Encrypted goes on a text field ([]const u8 or ?[]const u8)");
            const enc_det = if (#attr(f, Encrypted)) |e| e.deterministic else false;
            fs[i] = .{ .name = f.name, .column = column, .nullable = #type_kind(f.type) == .optional, .enc_key, .json, .enc_det, .bytes };
        }
    }
    return fs;
}

fn build_pk(E: type) PkInfo(#fields(E).len) {
    comptime var out: PkInfo(#fields(E).len) = undefined;
    out.count = 0;
    comptime {
        for f in #fields(E) {
            if (#attr(f, Pk)) |_| {
                out.names[out.count] = f.name;
                out.count += 1;
            }
        }
        if (out.count == 0) {
            for f in #fields(E) {
                if (f.name == "id") {
                    out.names[0] = "id";
                    out.count = 1;
                }
            }
        }
    }
    return out;
}

fn RelationsOf(E: type) type {
    if (!#has_decl(E, "relations")) return struct {};
    return #TypeOf(E.relations);
}

fn rel_count(E: type) usize {
    return #fields(RelationsOf(E)).len;
}

// 关系里的类型（Relation 只存在于编译期，取类型要走类型函数）
pub fn RelTarget(E: type, comptime name: []const u8) type {
    return #field(E.relations, name).target;
}

fn RelThrough(E: type, comptime name: []const u8) type {
    return #field(E.relations, name).through.!;
}

// 取 T 的元数据的函数；函数体在用到时才分析，两个实体互相引用时 MetaOf 不会互相等着对方展开
fn Getter(T: type) type {
    return struct {
        fn get() *const Meta {
            return MetaOf(T).get();
        }
    };
}

fn getter(T: type) *const fn () *const Meta {
    return Getter(T).get;
}

fn build_rels(E: type) [comptime rel_count(E)]RelMeta {
    comptime var out: [comptime rel_count(E)]RelMeta = undefined;
    if (!#has_decl(E, "relations")) return out;
    comptime {
        for f, i in #fields(RelationsOf(E)), [0..) {
            out[i] = .{
                .name = f.name,
                .kind = #field(E.relations, f.name).kind,
                .target = getter(RelTarget(E, f.name)),
                .from = #field(E.relations, f.name).from,
                .to = #field(E.relations, f.name).to,
                .through = if (#field(E.relations, f.name).kind == .many_to_many) getter(RelThrough(E, f.name)) else null,
                .through_from = #field(E.relations, f.name).through_from,
                .through_to = #field(E.relations, f.name).through_to,
                .skip_interceptors = #field(E.relations, f.name).skip_interceptors,
                .order_by = #field(E.relations, f.name).order_by,
                .descending = #field(E.relations, f.name).descending,
            };
        }
    }
    return out;
}

/// 实体的主键字段的类型（第一个 @Pk，没标的话叫 id 的，再没有就 i64）：嵌套投影的父键列读成它
pub fn PkType(E: type) type {
    for f in #fields(E) {
        if (#attr(f, Pk)) |_| return f.type;
    }
    for f in #fields(E) {
        if (f.name == "id") return f.type;
    }
    return i64;
}
