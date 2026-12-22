"""Java 版 easy-query 的单元测试清单：每个 @Test 一行，生成 docs/tests-java.md；顺带列出我们自己新加的测试（docs/tests-own.md）。

    python -I tools/java_inventory.py [easy-query 的目录，默认 C:/Users/lionheart/IdeaProjects/easy-query]

每条有两个互不相干的判断（对应表都在 tests/parity_java.jsonc）：
  类别  可移植（写法直接对得上）、需要转化（意图保留、写法换成 basalt 的）、不合适（写明原因，不移植）
  进度  已核对（tests 里逐条记过，写着我们的哪条测试）、待核对（用到的写法我们都有，还没逐条对结果）、缺写法（列出缺哪个）、暂缓（那块能力整个还没做）
怎么判：先按文件（files）归到能力，再按方法体（连同它调的同文件的帮助方法）里用到的 API（capability_rules，先匹配到的算）；用到的词查 api 表看要不要转化、缺不缺。
“待核对”不等于“过了”：功能有了，这一条的期望值还没逐条比过。
"""
import collections
import json
import os
import re
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else 'C:/Users/lionheart/IdeaProjects/easy-query'
if not os.path.isdir(ROOT): sys.exit(f'{ROOT} is not a directory')  # 不然会把清单写成空的
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOPS = ('sql-test/src', 'sql-fork-test/src', 'sql-core/src')

STR = r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\''
MARK = re.compile(r'@(?:org\.junit\.)?(?:jupiter\.api\.)?(?:Test|ParameterizedTest)\b(?:\([^)]*\))?(?:\s*@\w+(?:\([^)]*\))?)*'
                  r'\s*(?:public\s+|protected\s+|private\s+|final\s+)*(?:<[^>]+>\s*)?void\s+(\w+)\s*\([^)]*\)[^{;]*\{')
CATS = {'direct': '可移植', 'convert': '需要转化', 'na': '不合适'}
METHOD = re.compile(r'(?:public|private|protected|static)\s[^;{}()=]*?\s(\w+)\s*\([^)]*\)[^{;]*\{')
RUNS = re.compile(r'\.\s*(toList|executeRows|toSQL|firstOrNull|singleOrNull|count|any|toPageResult|executeCommand)\s*\(')
OTHER_DB = re.compile(r'(MSSQL|MsSQL|Mssql|ORACLE|Oracle|SqlServer|SQLServer|Dameng|DAMENG|KingbaseES|Kingbase|ClickHouse|DuckDB)(_?\d*)$')
PROGRESS = ['已核对', '待核对', '缺写法', '暂缓', '不移植']


def load(name):
    path = os.path.join(HERE, 'tests', name)
    txt = re.sub(r'^\s*//.*$', '', open(path, encoding='utf-8').read(), flags=re.M)
    return json.loads(re.sub(r',(\s*[}\]])', r'\1', txt))


def strip_comments(s):
    return re.sub(STR + r'|/\*.*?\*/|//[^\n]*', lambda m: m.group(0) if m.group(0)[0] in '"\'' else ' ', s, flags=re.S)


def body_at(s, i):
    depth = 1
    for m in re.finditer(STR + r'|[{}]', s[i:]):
        depth += {'{': 1, '}': -1}.get(m.group(0), 0)
        if depth == 0:
            return s[i:i + m.start()]
    return s[i:]


def java_tests():
    for top in TOPS:
        for dp, dn, fn in os.walk(os.path.join(ROOT, top)):
            dn[:] = sorted(d for d in dn if d != 'target')
            for f in sorted(fn):
                if not f.endswith('.java'):
                    continue
                path = os.path.join(dp, f)
                s = strip_comments(open(path, encoding='utf-8', errors='replace').read())
                rel = os.path.relpath(path, ROOT).replace('\\', '/')
                helpers = {m.group(1): m.end() for m in METHOD.finditer(s)}
                for m in MARK.finditer(s):
                    body = body_at(s, m.end())
                    for h in sorted(set(re.findall(r'(?<![.\w])(\w+)\s*\(', re.sub(STR, '""', body))) & (helpers.keys() - {m.group(1)})):
                        body += ' ' + body_at(s, helpers[h])  # 同一个文件里的帮助方法（join1()、before()）：查询写在那里面
                    sql = re.search(r'"((?:SELECT|INSERT|UPDATE|DELETE|WITH|MERGE|CREATE|ALTER)\b[^"]*)', body)
                    bare = re.sub(STR, '""', body)
                    yield rel, m.group(1), bare, (re.sub(r'\s+', ' ', sql.group(1)) if sql else '')


def cell(s):
    return s.replace('|', '\\|')


def short(rel):
    return re.sub(r'^(sql-test|sql-fork-test|sql-core)/src/(?:main|test)/java/(?:com/easy/query/(?:fork/)?test/)?', lambda m: {'sql-test': '', 'sql-fork-test': 'fork/', 'sql-core': 'core/'}[m.group(1)], rel)


def main():
    cfg = load('parity_java.jsonc')
    caps, api, over = cfg['capabilities'], cfg['api'], dict(cfg['tests'])
    files = [(re.compile(p), k) for p, k in cfg['files']]
    rules = [(re.compile(p), k) for p, k in cfg['capability_rules']]
    rows = []
    for rel, name, bare, sql in java_tests():
        file = short(rel)
        key = next((k for p, k in files if p.search(file)), None) or next((k for p, k in rules if p.search(bare)), 'query.basic')
        cap = caps[key]
        words = set(re.findall(r'\.\s*([a-zA-Z_]\w*)\s*\(', bare))
        used = [api[w] for w in sorted(words) if w in api]
        cat = cap['cat']
        why = cap.get('note', '') if cat == 'na' else ''
        for u in used:
            if u.get('cat') == 'na' and cat != 'na' and not RUNS.search(bare):  # 只看内部对象、没有真的执行
                cat, why = 'na', u['note']
            elif u.get('cat') == 'convert' and cat == 'direct':
                cat = 'convert'
        gaps = sorted({u['gap'] for u in used if 'gap' in u} | ({cap['gap']} if 'gap' in cap else set()))
        o = over.pop(f'{file}#{name}', None)
        ours = ''
        if o:
            cat, why = o.get('cat', cat), o.get('note', '')
            ours = o.get('ours', '')
            progress = '不移植' if cat == 'na' else '已核对'
        elif not bare.strip():
            cat, progress, why = 'na', '不移植', '空的测试'
        elif cat == 'na':
            progress = '不移植'
        elif OTHER_DB.search(name):  # 同一条按各数据库各写一遍：我们没有这个方言的那几遍
            progress, why = '暂缓', '这个方言还没做（同名的 MySQL / PostgreSQL 那条照核对）'
        elif cap.get('defer'):
            progress, why = '暂缓', cap['defer']
        elif gaps:
            progress, why = '缺写法', '、'.join(gaps)
        else:
            progress = '待核对'
        rows.append(dict(file=file, name=name, key=key, cat=cat, progress=progress, why=why, ours=ours, sql=sql))
    if over:
        sys.exit('parity_java.jsonc 的 tests 里有找不到的用例：' + '、'.join(over))

    table = collections.Counter((r['cat'], r['progress']) for r in rows)
    out = ['# Java 版 easy-query 单元测试的移植清单', '',
           '由 `tools/java_inventory.py` 生成，不要手改：能力和 API 的对应、逐条的记录都在 `tests/parity_java.jsonc`，改完重新生成。',
           f'来源：easy-query 仓库的 sql-test、sql-fork-test、sql-core，{len({r["file"] for r in rows})} 个文件、{len(rows)} 个用例。',
           '类别（用户 2026-12-21 定的分法）：可移植、需要转化、不合适；我们自己新加的在 [tests-own.md](tests-own.md)。TS 版的清单是 [tests.md](tests.md)，重复的用例在“我们的测试”里指到同一条，不另写一份。',
           '“待核对”是说用到的写法我们都有、这一条的期望值还没逐条比过，不是已经过了。', '',
           '| 类别 | ' + ' | '.join(PROGRESS) + ' | 合计 |', '|---|' + '---|' * (len(PROGRESS) + 1)]
    for c in CATS:
        n = [table[(c, p)] for p in PROGRESS]
        out.append(f'| {CATS[c]} | ' + ' | '.join(map(str, n)) + f' | {sum(n)} |')
    out += ['', '## 缺的写法（按卡住的用例数）', '', '| 缺什么 | 用例数 |', '|---|---|']
    gap = collections.Counter(g for r in rows if r['progress'] == '缺写法' for g in r['why'].split('、'))
    out += [f'| {g} | {n} |' for g, n in gap.most_common()]
    out += ['', '## 按能力', '', '| 能力 | 用例数 | 已核对 | 待核对 | 缺写法 | 我们的写法和测试 |', '|---|---|---|---|---|---|']
    groups = collections.defaultdict(list)
    for r in rows:
        groups[r['key']].append(r)
    for k in caps:
        g = groups.get(k)
        if g:
            n = collections.Counter(r['progress'] for r in g)
            out.append(f'| {caps[k]["title"]}（`{k}`） | {len(g)} | {n["已核对"]} | {n["待核对"]} | {n["缺写法"]} | {cell(caps[k].get("ours") or caps[k].get("defer") or caps[k].get("note", ""))} |')
    out += ['', '## API 的对应', '', '| Java 的写法 | 我们的 |', '|---|---|']
    for w, u in api.items():
        out.append(f'| `{w}` | {cell("缺：" + u["gap"] if "gap" in u else u["note"])} |')
    out += ['', '## 逐条']
    for k in caps:
        if k not in groups:
            continue
        out += ['', f'### {caps[k]["title"]}（`{k}`）', '', '| 用例 | 类别 | 进度 | 我们的测试 / 原因 | 断言的 SQL（开头） |', '|---|---|---|---|---|']
        for r in groups[k]:
            sql = r['sql'][:80] + ('…' if len(r['sql']) > 80 else '')
            sql = '`` ' + cell(sql) + ' ``' if sql else ''
            out.append(f'| {r["file"]}#{r["name"]} | {CATS[r["cat"]]} | {r["progress"]} | {cell("；".join(x for x in (r["ours"], r["why"]) if x))} | {sql} |')
    write('tests-java.md', out)
    print(f'{len(rows)} 条', {f'{CATS[c]}/{p}': n for (c, p), n in sorted(table.items())})
    own_tests(cfg)


# 我们自己新加的：名字里没写“对照 / 照 easy-query”、两份移植记录的 ours 里也没指到的测试
def own_tests(cfg):
    refs = [v.get('ours', '') for v in load('parity.jsonc').values()] + [v.get('ours', '') for v in cfg['tests'].values()]
    refs = [x.strip() for r in refs for x in re.split(r'[；;、]|\.bsl', r) if len(x.strip()) >= 4]
    out, total, own = [], 0, 0
    for pkg in ('query', 'sqlite', 'postgres', 'mysql', 'migrate', 'cli'):
        for f in sorted(os.listdir(os.path.join(HERE, pkg))):
            if not f.endswith('.bsl'):
                continue
            names = re.findall(r'^test(?:\s*@\S+)*\s*"((?:\\.|[^"\\])*)"', open(os.path.join(HERE, pkg, f), encoding='utf-8').read(), re.M)
            mine = [n for n in names if '对照' not in n and '照 easy-query' not in n and not any(x in n for x in refs)]
            total, own = total + len(names), own + len(mine)
            if mine:
                out += ['', f'## `{pkg}/{f}`（{len(mine)} / {len(names)}）', ''] + [f'- {n}' for n in mine]
    write('tests-own.md', ['# 我们自己新加的测试', '', '由 `tools/java_inventory.py` 生成，不要手改：两份移植清单（[tests.md](tests.md)、[tests-java.md](tests-java.md)）没有指到的测试，'
                           f'{own} 条（一共 {total} 条）。', '一个测试照着几条 easy-query 的用例写时，名字里写“对照 …”，不算在这里。'] + out)
    print(f'自己新加的 {own} / {total}')


def write(name, lines):
    open(os.path.join(HERE, 'docs', name), 'w', encoding='utf-8', newline='').write('\n'.join(lines) + '\n')


main()
