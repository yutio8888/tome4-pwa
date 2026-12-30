#!/usr/bin/env python3
"""Build the web filesystem from code, verified dependencies and rendered UI."""
import argparse
import base64
import gzip
import hashlib
import json
from pathlib import Path

import media
import shaders
import translation

ROOT = media.ROOT
GFX = 'game/modules/tome/data/gfx'
ROOTS = ('bootstrap', 'game/loader', 'game/thirdparty', 'game/engines/default', 'game/modules/tome')
SCRIPTS = {'.lua', '.txt', '.tmx'}
TEXT = SCRIPTS | shaders.SUFFIXES
EXCLUDE = {'music', 'sound', 'shaders', 'html', 'cef3', 'jit', 'remdebug', 'ja_JP', 'ko_KR'}
# These directories contain Lua particle code, UI definitions and routing only.
# No file found in the checkout is ever admitted as a picture, font or sound.
TOME_GFX = ('open_art', 'particles', 'ui')


def walk(path, root=ROOT):
    rel = path.relative_to(root).as_posix()
    if path.is_symlink() or not path.exists():
        raise ValueError('Missing or linked browser input: ' + rel)
    if path.is_dir():
        if rel == GFX:
            for name in TOME_GFX:
                yield from walk(path / name, root)
        else:
            for item in sorted(path.iterdir()):
                if not item.name.startswith('.') and item.name not in EXCLUDE:
                    yield from walk(item, root)
    elif path.suffix.lower() in SCRIPTS:
        if '/locales/' in rel and path.stem in ('ja_JP', 'ko_KR', 'zh_hant', 'test_TEST'):
            return
        if not path.is_file():
            raise ValueError(rel)
        yield rel


def source_files():
    for folder in ROOTS:
        yield from walk(ROOT / folder)
    yield from shaders.files()


def inputs(site):
    for rel in source_files():
        data = (ROOT / rel).read_bytes()
        if b'\0' in data:
            raise ValueError('Binary input disguised as source: ' + rel)
        yield rel, data
    yield from sorted(media.collect(site).items())
    yield from translation.files().items()


def pack(site):
    site.mkdir(parents=True, exist_ok=True)
    files = []
    digest = hashlib.sha256()
    tmp = site / 'assets.bin.tmp'
    with tmp.open('wb') as raw, gzip.GzipFile(filename='', mode='wb', fileobj=raw,
                                             compresslevel=6, mtime=0) as stream:
        for rel, data in inputs(site):
            files.append([rel, len(data)])
            stream.write(data)
            digest.update(rel.encode() + b'\0')
            digest.update(data)
    size = tmp.stat().st_size
    compressed = hashlib.sha256(tmp.read_bytes()).digest()
    manifest = dict(version=digest.hexdigest(), bytes=size, files=files, translation=translation.VERSION,
                    integrity='sha256-' + base64.b64encode(compressed).decode('ascii'))
    tmp.replace(site / 'assets.bin')
    (site / 'assets.json').write_text(json.dumps(manifest, separators=(',', ':')), encoding='utf-8')
    print(f"{len(files)} files, {sum(n for _, n in files)/2**20:.1f} MiB, "
          f"{size/2**20:.1f} MiB compressed, {manifest['version'][:12]}")


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--site', default=ROOT / 'build/web/site', type=Path)
    pack(parser.parse_args().site)
