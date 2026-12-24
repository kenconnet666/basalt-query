# 改版本号：所有成员同一个版本（docs/design.md 第 8 节：lockstep，一个 tag 打出全部包），一次改全部，不手改。
#   python -I tools/bump.py              只看：列出每个成员现在的版本，不一样的退出码 1
#   python -I tools/bump.py 0.2.0        全部改成 0.2.0（只动 "version" 那一行，注释和别的原样）
#   python -I tools/bump.py --minor      次版本加一、修订归零（--major、--patch 同理）
# 成员取自 basalt.workspace.jsonc 的 "members"；版本是 主.次.修订 三段数字。
import re, sys

MEMBERS = re.compile(r'"members"\s*:\s*\[([^\]]*)\]')
VERSION = re.compile(r'^(\s*"version"\s*:\s*")(\d+)\.(\d+)\.(\d+)(")', re.M)


def members():
    text = open('basalt.workspace.jsonc', encoding='utf8').read()
    found = MEMBERS.search(text)
    if not found:
        sys.exit('basalt.workspace.jsonc has no "members" list')
    return re.findall(r'"([^"]+)"', found.group(1))


def read(member):
    path = f'{member}/package.jsonc'
    text = open(path, encoding='utf8').read()
    found = VERSION.search(text)
    if not found:
        sys.exit(f'{path} has no "version": "x.y.z"')
    return path, text, tuple(int(found.group(i)) for i in (2, 3, 4))


def main(args):
    all_ = [read(m) for m in members()]
    now = sorted({v for _, _, v in all_})
    if not args:
        for path, _, v in all_:
            print(f'{path}: {v[0]}.{v[1]}.{v[2]}')
        if len(now) > 1:
            sys.exit('the members are not on the same version')
        return
    word = args[0]
    if word in ('--major', '--minor', '--patch'):
        if len(now) > 1:
            sys.exit('the members are not on the same version: give the version to set')
        a, b, c = now[0]
        to = {'--major': (a + 1, 0, 0), '--minor': (a, b + 1, 0), '--patch': (a, b, c + 1)}[word]
    else:
        found = re.fullmatch(r'(\d+)\.(\d+)\.(\d+)', word)
        if not found:
            sys.exit('usage: bump.py [x.y.z | --major | --minor | --patch]')
        to = tuple(int(x) for x in found.groups())
    shown = f'{to[0]}.{to[1]}.{to[2]}'
    for path, text, v in all_:
        if v == to:
            continue
        new = VERSION.sub(lambda m: f'{m.group(1)}{shown}{m.group(5)}', text, count=1)
        open(path, 'w', encoding='utf8', newline='').write(new)
        print(f'{path}: {v[0]}.{v[1]}.{v[2]} -> {shown}')
    print(f'{len(all_)} members on {shown}')


main(sys.argv[1:])
