#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Build the feed's packages without compiling what they depend on.

All yunapbx packages are architecture-independent scripts, but the OpenWrt
SDK compiles every package named in DEPENDS (Asterisk, its modules, LuCI and
about a hundred more) before it packages them. CI only needs the package
files, so before the SDK build it rewrites a checkout's Makefiles:

  rewrite FEED_DIR EXPECTED.json
      DEPENDS:=+foo   ->  EXTRA_DEPENDS:=foo (>=0)   (runtime-only metadata)
      LUCI_DEPENDS    ->  LUCI_EXTRA_DEPENDS
      Dependencies on the feed's own packages stay in DEPENDS. Writes the
      original dependencies of every package to EXPECTED.json.

  check EXPECTED.json ADBDUMP.txt
      Compares them with the dependencies of the built packages, from
      `apk adbdump *.apk`, ignoring version constraints and libc.

Never run "rewrite" on a working copy you commit: buildroots need DEPENDS to
select the dependencies into a firmware image.
"""

import json
import pathlib
import re
import sys


def logical_lines(text):
    """Join backslash continuations, keeping the line structure otherwise."""
    out, buf = [], ''
    for line in text.split('\n'):
        if line.endswith('\\'):
            buf += line[:-1] + ' '
            continue
        out.append(buf + line)
        buf = ''
    if buf:
        out.append(buf)
    return out


def split_deps(value, where):
    deps = value.split()
    for d in deps:
        if not re.fullmatch(r'\+[A-Za-z0-9_.+-]+', d):
            sys.exit(f'{where}: unsupported dependency "{d}" (only plain +name)')
    return [d[1:] for d in deps]


def extra(names):
    return ', '.join(f'{n} (>=0)' for n in names)


def rewrite(feed, expected_path):
    makefiles = sorted(pathlib.Path(feed).glob('*/Makefile'))
    texts = {mf: mf.read_text() for mf in makefiles}

    own = set()
    for mf, text in texts.items():
        own.update(re.findall(r'^define Package/([A-Za-z0-9_.+-]+)$', text, re.M))
        if 'LUCI_TITLE' in text:
            own.add(mf.parent.name)

    expected = {}
    for mf, text in texts.items():
        lines, pkg, out = logical_lines(text), None, []
        luci, extra_at = None, None
        for line in lines:
            m = re.match(r'^define Package/([A-Za-z0-9_.+-]+)$', line)
            if m:
                pkg, extra_at = m.group(1), None
            elif line == 'endef':
                pkg, extra_at = None, None

            m = re.match(r'^(\s*)(LUCI_DEPENDS|DEPENDS):=(.*)$', line)
            if m and (pkg or m.group(2) == 'LUCI_DEPENDS'):
                indent, var, value = m.groups()
                name = pkg or mf.parent.name
                deps = split_deps(value, f'{mf}: {var}')
                expected.setdefault(name, []).extend(deps)
                keep = [d for d in deps if d in own]
                move = [d for d in deps if d not in own]
                out.append(f'{indent}{var}:=' + ' '.join('+' + d for d in keep))
                if var == 'LUCI_DEPENDS':
                    luci = move
                    out.append(f'LUCI_EXTRA_DEPENDS:={extra(move)}')
                else:
                    if extra_at is not None:
                        sys.exit(f'{mf}: Package/{pkg}: EXTRA_DEPENDS before DEPENDS')
                    extra_at = len(out)
                    out.append(f'{indent}EXTRA_DEPENDS:={extra(move)}')
                continue

            m = re.match(r'^(\s*)EXTRA_DEPENDS:=(.*)$', line)
            if m and pkg:
                # Already runtime-only: record it and merge it into the line
                # written for DEPENDS above (package.mk keeps the last one).
                names = [re.sub(r'\s*\(.*\)$', '', d.strip())
                         for d in m.group(2).split(',') if d.strip()]
                expected.setdefault(pkg, []).extend(names)
                if extra_at is None:
                    extra_at = len(out)
                    out.append(line)
                else:
                    sep = ', ' if out[extra_at].rstrip().endswith(')') else ''
                    out[extra_at] += sep + m.group(2).strip()
                continue

            out.append(line)

        if luci is not None and 'luci.mk' not in text:
            sys.exit(f'{mf}: LUCI_DEPENDS without luci.mk')
        mf.write_text('\n'.join(out))
        print(f'{mf}: dependencies are runtime-only for this build')

    pathlib.Path(expected_path).write_text(json.dumps(expected, indent=1, sort_keys=True) + '\n')


def parse_adbdump(text):
    """name -> depends, from the output of `apk adbdump` for several files."""
    pkgs, name, in_deps = {}, None, False
    for line in text.split('\n'):
        m = re.match(r'^  name: (\S+)', line)
        if m:
            name = m.group(1)
            pkgs[name] = []
            in_deps = False
            continue
        if re.match(r'^  depends:', line):
            in_deps = True
            continue
        m = re.match(r'^    - (\S+)', line)
        if in_deps and m and name:
            pkgs[name].append(m.group(1))
            continue
        if re.match(r'^  \S', line):
            in_deps = False
    return pkgs


def norm(deps):
    return sorted({re.split(r'[<>=~]', d)[0] for d in deps} - {'libc'})


def check(expected_path, dump_path):
    expected = json.loads(pathlib.Path(expected_path).read_text())
    built = parse_adbdump(pathlib.Path(dump_path).read_text())
    bad = False
    for name in sorted(expected):
        if name not in built:
            print(f'{name}: not built')
            bad = True
            continue
        want, got = norm(expected[name]), norm(built[name])
        if want != got:
            print(f'{name}: missing {sorted(set(want) - set(got))}, '
                  f'unexpected {sorted(set(got) - set(want))}')
            bad = True
        else:
            print(f'{name}: depends ok ({len(got)})')
    for name in sorted(set(built) - set(expected)):
        print(f'{name}: built but not in the feed\'s Makefiles')
        bad = True
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    if len(sys.argv) == 4 and sys.argv[1] == 'rewrite':
        rewrite(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 4 and sys.argv[1] == 'check':
        check(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
