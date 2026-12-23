# 测试里的表名不能跨文件重复：tests/ 是一个测试程序，里面的测试同时跑，两个文件建同名的表会互相删、互相改结构
# （12-23：java_tail_test 和 java_query_test 都用了 jt_topic，整个目录一起跑才挂，单跑哪个都过）。
#   python -I tools/check_tables.py        有重复就列出来、退出码 1
import collections, glob, re, sys

where = collections.defaultdict(set)
for f in sorted(glob.glob('tests/*.bsl')):
    for m in re.finditer(r'table\("([a-z][a-z0-9_]+)"\)', open(f, encoding='utf8').read()):
        where[m.group(1)].add(f.replace('\\', '/'))
bad = {k: sorted(v) for k, v in where.items() if len(v) > 1}
for k, v in sorted(bad.items()):
    print(f'{k}: {", ".join(v)}')
print(f'{len(where)} tables, {len(bad)} used in more than one file')
sys.exit(1 if bad else 0)
