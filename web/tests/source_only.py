"""Check the exact Git index (also usable before the first commit)."""
from collections import Counter
from pathlib import PurePosixPath
import re
import subprocess
import xml.etree.ElementTree as ET

SUFFIXES = set("""
.UPSTREAM .bat .c .chat .cjs .cpp .css .dasc .def .dep .frag .gradle .h .hpp
.html .java .js .json .lgzip .lua .luadoc .m .md .mingw .mjs .pbxproj .pc .pch
.plist .properties .ps1 .py .rc .sh .strings .tmx .txt .vert .webmanifest .xml
.yaml .yml
""".split())
NAMES = set("""
.gitattributes .gitignore .keep .relver COPYING COPYING-MEDIA COPYRIGHT CREDITS
LICENSE Makefile README
""".split())
RESTRICTED = {'sound', 'music', 'shockbolt', 'node_modules', '.git'}
EMBEDDED = re.compile(
    rb'data:(?:image|audio|video|font)/[\w.+-]+;base64,[\w+/]{16,}'
    rb'|iVBORw0KGgo[A-Za-z0-9+/]{16}|T2dnUwAC[A-Za-z0-9+/]{16}'
    rb'|version https://git-lfs\.github\.com/spec/v1'
    rb'|-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----'
    rb'|gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{30,}'
)


def check(path, data):
    if (path.is_absolute() or '..' in path.parts or
            RESTRICTED.intersection(p.lower() for p in path.parts) or
            (path.name not in NAMES and path.suffix not in SUFFIXES)):
        raise ValueError(f'Unexpected source path: {path}')
    if (path.parts[0] == 'build' and
            (len(path.parts) != 2 or path.suffix != '.lua')):
        raise ValueError(f'Build output in Git: {path}')
    if b'\0' in data or EMBEDDED.search(data):
        raise ValueError(f'Binary data, embedded media, LFS pointer or key: {path}')
    if path.suffix == '.tmx':
        # Tiled can encode tile IDs in <layer><data>, or embed actual images.
        for image in ET.fromstring(data).iter('image'):
            if not image.get('source') or image.find('data') is not None:
                raise ValueError(f'Embedded map image: {path}')


def main():
    index = subprocess.check_output(['git', 'ls-files', '--stage', '-z'])
    stats = Counter()
    with subprocess.Popen(['git', 'cat-file', '--batch'], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE) as git:
        try:
            for entry in index.rstrip(b'\0').split(b'\0'):
                info, name = entry.split(b'\t', 1)
                path = PurePosixPath(name.decode('utf8'))
                mode, oid, stage = info.split()
                if mode not in (b'100644', b'100755') or stage != b'0':
                    raise ValueError(f'Expected a regular source file: {path}')
                git.stdin.write(oid + b'\n')
                git.stdin.flush()
                sha, kind, size = git.stdout.readline().split()
                if sha != oid or kind != b'blob':
                    raise ValueError(f'Missing Git blob: {path}')
                data = git.stdout.read(int(size))
                if len(data) != int(size) or git.stdout.read(1) != b'\n':
                    raise ValueError(f'Truncated Git blob: {path}')
                check(path, data)
                stats[path.suffix or path.name] += 1
        finally:
            git.stdin.close()
    if git.returncode:
        raise SystemExit(git.returncode)
    print(f'Checked {stats.total()} source, build and notice files in the Git index.')


if __name__ == '__main__':
    main()
