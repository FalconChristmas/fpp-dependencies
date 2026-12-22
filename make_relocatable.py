#!/usr/bin/env python3
#
# make_relocatable.py - make the macOS bundle work wherever it is unpacked.
#
#   make_relocatable.py BUNDLE
#
# Libraries are installed with their build folder in their install names and
# rpaths, and in the text files that describe them (.pc, *-config, CMake
# packages). Here, for every Mach-O file in bin/ and lib/:
#   - its own install name becomes @rpath/<name>;
#   - every library it loads from the bundle or from GStreamer.framework is
#     loaded as @rpath/<name>;
#   - its rpaths become exactly the bundle's lib/ and GStreamer's lib/,
#     relative to the file (@loader_path/...);
# then it is signed again (ad hoc), as install_name_tool's changes require.
# .pc files and the GraphicsMagick *-config scripts find the bundle from
# their own location; .la files and CMake packages, which have no such form,
# are removed (FPP's build uses pkg-config).

import os
import re
import subprocess
import sys

ROOT = os.path.realpath(sys.argv[1])
LIB = os.path.join(ROOT, 'lib')
GST_LIB = os.path.join(ROOT, 'GStreamer.framework', 'Versions', '1.0', 'lib')
SYSTEM = ('/usr/lib/', '/System/')


def run(*args):
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"{' '.join(args)}: {r.stderr.strip()}")
    return r.stdout


def is_macho(path):
    with open(path, 'rb') as f:
        magic = f.read(4)
    return magic in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca')


def load_commands(path):
    """(id, [dependencies], [rpaths]), from the arm64 half (both halves are
    built from one source with the same libraries)."""
    out = run('otool', '-arch', 'arm64', '-l', path)
    ident, deps, rpaths, cmd = None, [], [], None
    for line in out.splitlines():
        s = line.strip()
        if s.startswith('cmd '):
            cmd = s.split()[1]
        elif s.startswith('name ') and cmd in ('LC_ID_DYLIB', 'LC_LOAD_DYLIB', 'LC_LOAD_WEAK_DYLIB', 'LC_REEXPORT_DYLIB'):
            name = s[5:].rsplit(' (offset', 1)[0]
            if cmd == 'LC_ID_DYLIB':
                ident = name
            else:
                deps.append(name)
        elif s.startswith('path ') and cmd == 'LC_RPATH':
            rpaths.append(s[5:].rsplit(' (offset', 1)[0])
    return ident, deps, rpaths


def machos():
    for top in ('bin', 'lib'):
        for root, _, names in os.walk(os.path.join(ROOT, top)):
            for n in names:
                p = os.path.join(root, n)
                if not os.path.islink(p) and os.path.isfile(p) and is_macho(p):
                    yield p


def ours(path):
    """A path into the bundle or into an installed GStreamer framework."""
    return path.startswith(ROOT + '/') or path.startswith('/Library/Frameworks/GStreamer.framework/')


changed = 0
for f in machos():
    ident, deps, rpaths = load_commands(f)
    cmd = ['install_name_tool']
    if ident and not ident.startswith('@rpath/'):
        cmd += ['-id', '@rpath/' + os.path.basename(ident)]
    for d in deps:
        if d.startswith(SYSTEM) or d.startswith('@'):
            continue
        if ours(d):
            cmd += ['-change', d, '@rpath/' + os.path.basename(d)]
        else:
            raise SystemExit(f'{f}: loads {d}, from outside the bundle')
    want = ['@loader_path/' + os.path.relpath(LIB, os.path.dirname(f)),
            '@loader_path/' + os.path.relpath(GST_LIB, os.path.dirname(f))]
    for r in rpaths:
        if r not in want:
            cmd += ['-delete_rpath', r]
    for r in want:
        if r not in rpaths:
            cmd += ['-add_rpath', r]
    if len(cmd) > 1:
        cmd.append(f)
        run(*cmd)
        run('codesign', '--force', '--sign', '-', f)
        changed += 1

# Text files.
for root, dirs, names in os.walk(LIB):
    for n in names:
        p = os.path.join(root, n)
        if n.endswith('.la'):
            os.remove(p)
        elif n.endswith('.pc'):
            s = open(p).read()
            s = re.sub(r'^prefix=.*$', 'prefix=${pcfiledir}/../..', s, count=1, flags=re.M)
            s = s.replace(ROOT, '${prefix}')
            open(p, 'w').write(s)
for d in ('lib/cmake', 'share/cmake'):
    p = os.path.join(ROOT, d)
    if os.path.isdir(p):
        subprocess.run(['rm', '-rf', p], check=True)
for n in ('GraphicsMagick-config', 'GraphicsMagick++-config', 'GraphicsMagickWand-config'):
    p = os.path.join(ROOT, 'bin', n)
    if os.path.exists(p):
        s = open(p).read()
        s = s.replace(ROOT, '${fpp_deps_root}')
        # Inside '...' the shell does not expand it: close the quotes around it
        # ('-L'"${fpp_deps_root}"'/lib'), so --ldflags prints the real folder.
        s = '\n'.join(re.sub(r"'[^']*'", lambda m: m.group(0).replace('${fpp_deps_root}', '\'"${fpp_deps_root}"\''), line)
                       if '${fpp_deps_root}' in line else line for line in s.split('\n'))
        # GraphicsMagickWand-config runs GraphicsMagick-config from PATH:
        # make it the bundle's own.
        s = re.sub(r'`GraphicsMagick-config ([^`]*)`', r'$("${fpp_deps_root}/bin/GraphicsMagick-config" \1)', s)
        if 'fpp_deps_root="' not in s:
            s = s.replace('#!/bin/sh\n', '#!/bin/sh\nfpp_deps_root="$(cd "$(dirname "$0")/.." && pwd)"\n', 1)
        open(p, 'w').write(s)

print(f'make_relocatable: {changed} Mach-O files updated')
