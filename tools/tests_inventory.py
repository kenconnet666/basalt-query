"""easy-query-ts 的单元测试清单：每个测试文件、每个用例，归到“移植 / 重写 / 暂缓 / 不适合”，生成 docs/tests.md。

    python tools/tests_inventory.py [easy-query-ts 的目录，默认 C:/Users/lionheart/IdeaProjects/easy-query-ts]

判定：先按文件名的规则给一个默认的（RULES），再用 tests/parity.jsonc 里逐条的记录覆盖（键是 “文件::用例名”）：
  { "packages/test/test/embed.test.ts::值对象的列名": { "status": "ported", "ours": "query/embed_test.bsl", "note": "…" } }
状态：
  todo      还没看（默认：规则里写的是“移植”的）
  ported    已经移植（ours 是我们这边的用例）
  rewrite   写法不同：用例的意图要保留，但 TS 的写法（类型检查、闭包、Promise）要用 basalt 的写法重写
  defer     暂缓：这个能力以后才做（别的方言、缓存、分片……），做的时候再移植
  na        不适合，不移植（note 里写原因）
"""
import json
import os
import re
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else 'C:/Users/lionheart/IdeaProjects/easy-query-ts'
if not os.path.isdir(ROOT): sys.exit(f'{ROOT} is not a directory')  # 不然会把清单写成空的
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (文件名里的片段, 默认状态, 区域, 原因)；先匹配到的算
RULES = [
    ('.check.ts', 'rewrite', '类型检查', 'TypeScript 的类型层测试（tsc 通过 / 报错）；basalt 对应的是 sema 用例：写错的写法必须是编译错误（tests/cases/sema 的写法）'),
    ('packages/clickhouse/', 'defer', '方言：ClickHouse', '以后做 ClickHouse 方言时移植'),
    ('packages/dameng/', 'defer', '方言：达梦', '以后做达梦方言时移植'),
    ('packages/db2/', 'defer', '方言：DB2', '以后做 DB2 方言时移植'),
    ('packages/duckdb/', 'defer', '方言：DuckDB', '以后做 DuckDB 方言时移植'),
    ('packages/hana/', 'defer', '方言：HANA', '以后做 HANA 方言时移植'),
    ('packages/mssql/', 'defer', '方言：SQL Server', '以后做 SQL Server 方言时移植'),
    ('packages/oracle/', 'defer', '方言：Oracle', '以后做 Oracle 方言时移植'),
    ('packages/tdengine/', 'defer', '方言：TDengine', '时序库，以后再说'),
    ('packages/mysql/test/doris', 'defer', '方言：Doris', '以后做 Doris 时移植'),
    ('packages/mysql/test/mariadb', 'defer', '方言：MariaDB', 'MariaDB 走 query.mysql 的变体，做到时移植'),
    ('packages/mysql/test/group-ordinal', 'todo', '方言：MySQL', 'MySQL 的 GROUP BY 序号写法'),
    ('packages/mysql/test/live', 'todo', '方言：MySQL（真库）', '真 MySQL；连不上就跳过'),
    ('packages/mysql/test/sql', 'todo', '方言：MySQL（SQL 文本）', 'SQL 文本的期望值逐条对照（不连库）'),
    ('packages/pg/test/pglite', 'na', '驱动：PGlite', 'PGlite 是浏览器 / Node 里的 WASM 版 PostgreSQL，我们没有这个驱动；PG 的行为用真 PostgreSQL 测'),
    ('packages/pg/test/compatible', 'defer', '方言：PG 兼容库', '人大金仓、openGauss 这类走 PG 方言的变体，以后再说'),
    ('packages/pg/test/live', 'todo', '方言：PostgreSQL（真库）', '真 PostgreSQL；连不上就跳过'),
    ('packages/pg/test/sql', 'todo', '方言：PostgreSQL（SQL 文本）', 'SQL 文本的期望值逐条对照（不连库）'),
    ('packages/pg/test/functions', 'todo', '方言：PostgreSQL', 'PG 专属函数'),
    ('sqlite.d1', 'na', '驱动：Cloudflare D1', 'D1 是 Cloudflare 的 HTTP 接口，不适合'),
    ('sqlite.libsql', 'na', '驱动：libSQL', 'libSQL / Turso 的远程协议，不适合（本地文件 / 内存的 SQLite 用 basalt-sqlite 测）'),
    ('redis-cache', 'defer', '缓存：Redis', '缓存层（Redis / 内存）还没规划；做的时候移植'),
    ('cache', 'defer', '缓存', '缓存层还没规划；做的时候移植'),
    ('shard', 'defer', '分库分表', '分库分表还没规划；做的时候移植'),
    ('replicas', 'defer', '读写分离', '读写分离还没规划；做的时候移植'),
    ('cancel', 'rewrite', '取消', 'JS 的 AbortSignal；basalt 的取消走 Io 的取消机制（std.md 第 6 节），意图保留、写法重写'),
    ('observe', 'rewrite', '观测', '执行事件、慢查询回调；写法按 basalt 的钩子重写'),
    ('performance', 'rewrite', '性能', '性能测试：改成 bench 块，不放进单元测试'),
    ('crypto', 'defer', '列加密', '列加密（@Encrypted）做的时候移植；密码算法本身用 std.crypto'),
    ('pull', 'na', '反向生成', 'eqts pull：从库反向生成实体（我们不做 code-first / 反向生成）'),
    ('migrate', 'rewrite', '迁移', '迁移我们走手写 SQL、Flyway 式（design.md 第 6 节），不是 planSync；用例按新设计重写'),
    ('map-tables-ddl', 'na', '建表', 'code-first 建表（我们不做）'),
    ('snapshot', 'rewrite', '快照', '实体快照 / 差异；写法按 basalt 重写'),
    ('json-schema', 'rewrite', 'JSON 列', 'Standard Schema 校验的 JSON 列；basalt 里是能 json 解析的类型，意图保留'),
    ('validators', 'rewrite', '校验', '写入前的校验器；意图保留'),
    ('uuid', 'todo', '类型：Uuid', ''),
    ('guards', 'todo', '拦截器', ''),
    ('interceptor', 'todo', '拦截器', ''),
    ('sqlite.sql', 'todo', '方言：SQLite（SQL 文本）', 'SQL 文本的期望值逐条对照（不连库）'),
    ('sqlite.tenant', 'todo', '租户', ''),
    ('sqlite.live', 'todo', '方言：SQLite（真库）', ''),
    ('packages/test/src/suite', 'todo', '共用套件', '同一批用例在各方言的真库上跑（suite.ts）'),
    ('packages/test/test/', 'todo', '核心', ''),
]

STATUS_ORDER = ['todo', 'rewrite', 'defer', 'na', 'ported']
STATUS_NAME = {'todo': '待移植', 'rewrite': '重写', 'defer': '暂缓', 'na': '不适合', 'ported': '已移植'}


def classify(path):
    for key, status, area, why in RULES:
        if key in path:
            return status, area, why
    return 'todo', '其它', ''


def titles(path, text):
    out = []
    cur = ''
    for line in text.split('\n'):
        m = re.match(r"\s*describe\(\s*(['\"`])(.+?)\1", line)
        if m:
            cur = m.group(2)
        m = re.match(r"\s*(?:it|test)(?:\.[a-zA-Z]+)?\(\s*(['\"`])(.+?)\1", line)
        if m:
            out.append((cur, m.group(2)))
    return out


def main():
    overrides = {}
    pj = os.path.join(HERE, 'tests', 'parity.jsonc')
    if os.path.exists(pj):
        txt = open(pj, encoding='utf-8').read()
        txt = re.sub(r'^\s*//.*$', '', txt, flags=re.M)
        txt = re.sub(r',(\s*[}\]])', r'\1', txt)
        overrides = json.loads(txt)
    files = []
    for dp, dn, fn in os.walk(ROOT):
        dn[:] = [d for d in dn if d not in ('node_modules', '.git', 'dist')]
        for f in fn:
            if f.endswith('.test.ts') or f.endswith('.check.ts') or f == 'suite.ts':
                files.append(os.path.join(dp, f))
    files.sort()
    rows = []
    seen = set()
    for p in files:
        rel = os.path.relpath(p, ROOT).replace('\\', '/')
        text = open(p, encoding='utf-8').read()
        status, area, why = classify(rel)
        ts = titles(rel, text)
        if not ts:
            ts = [('', '(整个文件，没有 it / test 块)')]
        for grp, t in ts:
            key = f'{rel}::{t}'
            seen.add(key)
            o = overrides.get(key, {})
            rows.append(dict(file=rel, group=grp, title=t, status=o.get('status', status), area=area, note=o.get('note', why), ours=o.get('ours', '')))
    if missing := [k for k in overrides if k not in seen]:
        sys.exit('parity.jsonc 里有找不到的用例：' + '、'.join(missing))
    # 汇总
    by = {s: 0 for s in STATUS_ORDER}
    for r in rows:
        by[r['status']] += 1
    lines = ['# easy-query-ts 单元测试的移植清单', '',
             '由 `tools/tests_inventory.py` 生成，不要手改：判定的规则在脚本的 RULES，逐条的覆盖记在 `tests/parity.jsonc`，再重新生成。',
             f'来源：easy-query-ts 的 {len(files)} 个测试文件、{len(rows)} 个用例（`packages/test/src/suite.ts` 里的共用套件按 describe 的组算，它在每个方言的真库上跑一遍）。', '',
             '做法（用户 2026-12-20 定）：**逐个移植**；不适合的记下“为什么不适合”才不移植；再补我们自己的用例（我们特有的：编译期检查、属性、关系写在实体里、`?T` 传播……）凑完整。', '',
             '| 状态 | 数量 |', '|---|---|']
    for s in STATUS_ORDER:
        lines.append(f'| {STATUS_NAME[s]} | {by[s]} |')
    lines += ['', '## 按区域', '', '| 区域 | 默认状态 | 用例数 | 说明 |', '|---|---|---|---|']
    agg = {}
    for r in rows:
        k = (r['area'], r['status'])
        a = agg.setdefault(k, [0, r['note']])
        a[0] += 1
    for (area, st), (n, note) in sorted(agg.items()):
        lines.append(f'| {area} | {STATUS_NAME[st]} | {n} | {note} |')
    lines += ['', '## 逐个文件', '']
    curf = None
    for r in rows:
        if r['file'] != curf:
            curf = r['file']
            lines += ['', f'### `{curf}`（{r["area"]}）', '', '| 用例 | 状态 | 我们的 | 备注 |', '|---|---|---|---|']
        g = f'{r["group"]} / ' if r['group'] and r['group'] != r['title'] else ''
        lines.append(f'| {g}{r["title"]} | {STATUS_NAME[r["status"]]} | {r["ours"]} | {r["note"]} |')
    out = os.path.join(HERE, 'docs', 'tests.md')
    open(out, 'w', encoding='utf-8', newline='').write('\n'.join(lines) + '\n')
    print(f'{len(files)} files, {len(rows)} tests →', out, by)


main()
