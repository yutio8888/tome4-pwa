#!/usr/bin/env python3
"""Package compiled PNGs and pin them. Do not publish or touch unrelated art."""
import argparse
import gzip
from hashlib import sha256
import io
import json
from pathlib import Path
import re
import struct
import tarfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
PREFIX = 'game/modules/tome/data/gfx/open_art/'
NAME = 'open-art-amber-v1.tar.gz'
TILE = re.compile(r'(terrain|player|portrait|store|trap)/[a-z0-9_-]+(/[a-z0-9_-]+)*\.png')
SHEETS = ('wood seasons atlas highlands crystals bracken relics crossings sundries '
          'guilds market snares perils ruins thicket kindreds company').split()


def create(files, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('wb') as raw, gzip.GzipFile(filename='', mode='wb', fileobj=raw, compresslevel=9, mtime=0) as stream, \
            tarfile.open(fileobj=stream, mode='w|') as bundle:
        for name, data in sorted(files.items()):
            info = tarfile.TarInfo(name)
            info.size = len(data)
            bundle.addfile(info, io.BytesIO(data))


def sources(archive):
    """Only the independent working files required to reproduce this edition."""
    files = {}

    def add(file, digest=None):
        name = file.relative_to(ROOT).as_posix()
        if file.resolve() != file or not file.is_file() or name in files:
            raise ValueError('Unexpected source: ' + name)
        data = file.read_bytes()
        if digest and sha256(data).hexdigest() != digest:
            raise ValueError('Changed source: ' + name)
        files[name] = data

    add(ROOT / 'COPYING')
    add(HERE.parent / 'asset_manifest.json')
    add(HERE.parent / 'base_items/pixels.mjs')
    for name in ('README.md', 'release.py', 'manifest.json'):
        add(HERE / name)
    for module in ('atlas canopy compile dungeon field gates ink kindreds market paths '
                   'rivers strata summit').split():
        add(HERE / (module + '.mjs'))
    for i, slug in enumerate(SHEETS, 1):
        folder = HERE / 'sheets' / f'{i:02}-{slug}'
        add(folder / 'raw.png')
        add(folder / 'prompt.json')
    for group, count in [('heroes', 5), ('portraits', 4), ('companions', 3)]:
        folder = HERE / group
        for name in ['index.mjs', 'README.md', 'sources.sha256', 'qa.mjs' if group == 'heroes' else 'verify.mjs']:
            add(folder / name)
        hashes = dict(line.split('  ')[::-1] for line in (folder / 'sources.sha256').read_text().splitlines())
        expected = {f'{i}.{ext}' for i in range(1, count+1) for ext in ('png', 'txt')}
        if set(hashes) != expected:
            raise ValueError('Incomplete sheet list: ' + group)
        for name in expected:
            add(folder / name, hashes[name])
    files['SOURCES.sha256'] = ''.join(f'{sha256(data).hexdigest()}  {name}\n'
                                      for name, data in sorted(files.items())).encode()
    create(files, archive)
    print(archive, len(files), sha256(archive.read_bytes()).hexdigest())


def package(folder, archive, pin):
    tiles = json.loads((folder / 'index.json').read_bytes())
    data = {}
    base = {row['output'][len(PREFIX):]: row['output_sha256']
            for row in json.loads((HERE.parent / 'asset_manifest.json').read_bytes())['assets']
            if row['output'].startswith(PREFIX) and TILE.fullmatch(row['output'][len(PREFIX):])}
    if not base or {k: v['replaces'] for k, v in tiles.items() if v['replaces'] is not None} != base:
        raise ValueError('Expected all base terrain, players, portraits, stores and traps')
    for key, entry in tiles.items():
        file = folder / key
        if (not TILE.fullmatch(key) or file.resolve() != file
                or (key not in base and not key.startswith(('terrain/amber/', 'player/amber/', 'portrait/amber/')))):
            raise ValueError(key)
        png = file.read_bytes()
        if (sha256(png).hexdigest() != entry['sha256']
                or png[:16] != b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR'
                or png[16:26] != struct.pack('>IIBB', entry['width'], entry['height'], 8, 6)):
            raise ValueError('Recompile ' + key)
        data[PREFIX + key] = png
    create(data, archive)
    index = dict(name='Amber Twilight', author='ToME Open Art contributors',
                 selected_license='GPL-3.0-only', archive=NAME,
                 sha256=sha256(archive.read_bytes()).hexdigest(), tiles=tiles)
    manifest = HERE / 'manifest.json'
    if pin:
        manifest.write_text(json.dumps(index, indent=2) + '\n')
    elif json.loads(manifest.read_bytes()) != index:
        raise ValueError('Art differs from approved manifest')
    print(archive, len(tiles), index['sha256'])


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--pin', action='store_true', help='Update the versioned art manifest')
    p.add_argument('--compiled', type=Path, default=ROOT / 'build/web/art-qa/compiled')
    p.add_argument('--output', type=Path, default=ROOT / 'build/deps/web/archive' / NAME)
    p.add_argument('--sources', type=Path, help='Also package source sheets and the offline compiler')
    args = p.parse_args()
    if args.sources and (args.pin or args.sources.resolve() == args.output.resolve()):
        p.error('Package verified sources separately from pinning or writing the runtime bundle')
    package(args.compiled.resolve(), args.output.resolve(), args.pin)
    if args.sources:
        sources(args.sources.resolve())
