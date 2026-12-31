"""Load the pinned Vermilion Woodcut release without extracting it into a checkout."""
from collections import Counter
import hashlib
import json
import re
import stat
import struct
import zipfile

ARCHIVE = 'ToME4-1.7.6-Woodcut-B-v1.4-OpenArt.zip'
SHA256 = '369f6dcff8d0e7c71d03c06158fbd91fb0de5fdf334b65eae26491b475575654'
MODULE = 'game/modules/tome/data/'
ART = MODULE + 'gfx/open_art/'
HUD = MODULE + 'gfx/woodcut_b/'
NOTICES = {ART + name: 'OPEN-ART-' + name for name in ('CREDITS.txt', 'LICENSE.txt')}
METADATA = {*NOTICES.values(), 'manifest.json', 'skin.json', 'COPYING.txt',
            'VECTOR-CREDITS.txt', 'README.md'}
EXTRAS = {'talents': 500, 'effects': 12, 'class-icons': 8, 'portrait': 12,
          'player': 32, 'doll': 113}


def validate(name, content, info, old=None):
    # Base artwork records use width/height. New prints and plates use w/h.
    w, h = (info['width'], info['height']) if old is not None else (info['w'], info['h'])
    dims = struct.pack('>II', w, h)
    if (not 0 < w <= 512 or not 0 < h <= 512 or len(content) != info['bytes']
            or hashlib.sha256(content).hexdigest() != info['sha256']
            or content[:26] != b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR' + dims + b'\x08\x06'):
        raise ValueError('Invalid Woodcut image: ' + name)
    if old is not None and (dims != old[16:24] or hashlib.sha256(old).hexdigest() != info['base']):
        raise ValueError('Woodcut base mismatch: ' + name)
    return content


def read(path, base):
    if (not path.is_file() or path.resolve() != path or path.stat().st_size > 16 * 1024**2
            or hashlib.sha256(path.read_bytes()).hexdigest() != SHA256):
        raise ValueError('Invalid Woodcut archive')
    with zipfile.ZipFile(path) as z:
        # Reject links, repeats, unexpected files and oversized records before reading.
        names = set()
        for member in z.infolist():
            name = member.filename
            limit = 2 * 1024**2 if name in METADATA else 128 * 1024
            if (not stat.S_ISREG(member.external_attr >> 16) or name in names
                    or not 0 < member.file_size <= limit
                    or name not in METADATA and not re.fullmatch(
                        r'gfx/(open_art|woodcut_b)/([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.png', name)):
                raise ValueError('Invalid Woodcut entry: ' + name)
            names.add(name)
        if not METADATA <= names or len(names) != 4342 + len(METADATA):
            raise ValueError('Incomplete Woodcut archive')
        records = json.loads(z.read('manifest.json'))
        skin = json.loads(z.read('skin.json'))
        tiles = {ART + r['path']: r for r in records['art']}
        plates = {HUD + key + '.png': r for key, r in skin.items()}
        if (records['prefix'] != ART or len(tiles) != len(records['art']) or len(plates) != 63
                or {p for p, r in tiles.items() if 'base' in r} != base.keys()
                or Counter(p[len(ART):].split('/')[0] for p in tiles.keys() - base.keys()) != EXTRAS
                or {MODULE + n for n in names - METADATA} != tiles.keys() | plates.keys()):
            raise ValueError('Woodcut manifest does not match the base or the image set')
        images = {p: validate(p, z.read(p[len(MODULE):]), r, base.get(p))
                  for p, r in (tiles | plates).items()}
        talents = [r for p, r in tiles.items() if p.startswith(ART + 'talents/')]
        if (len(talents) != 1847 or len({r['sha256'] for r in talents}) != len(talents)
                or any((r.get('width', r.get('w')), r.get('height', r.get('h'))) != (64, 64)
                       for r in talents)):
            raise ValueError('Incomplete or invalid Woodcut talent set')
        notices = {name: z.read(name) for name in NOTICES.values()}
        if z.read('VECTOR-CREDITS.txt') not in notices['OPEN-ART-CREDITS.txt']:
            raise ValueError('Missing Woodcut vector credits')
        return images, notices
