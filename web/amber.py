"""Verify the Web-only Amber Twilight art before packing it into MEMFS."""
import hashlib
import json
from pathlib import Path
import re
import struct
import tarfile

ROOT = Path(__file__).resolve().parents[1]
PREFIX = 'game/modules/tome/data/gfx/open_art/'
INDEX = json.loads((ROOT / 'tools/open-art/amber/manifest.json').read_bytes())
ARCHIVE = INDEX['archive']
TILES = {PREFIX + key: entry for key, entry in INDEX['tiles'].items()}


def validate(path, data):
    item = TILES[path]
    if (not re.fullmatch(PREFIX + r'(terrain|player|portrait|store|trap)/[a-z0-9_-]+(/[a-z0-9_-]+)*\.png', path)
            or hashlib.sha256(data).hexdigest() != item['sha256']
            or data[:16] != b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR'
            or data[16:26] != struct.pack('>IIBB', item['width'], item['height'], 8, 6)):
        raise ValueError('Invalid Amber Twilight tile: ' + path)
    return data


def read(path):
    """Never extract archive paths or accept additional files, links or duplicates."""
    if (not path.is_file() or path.resolve() != path or path.stat().st_size > 8 * 1024 * 1024
            or hashlib.sha256(path.read_bytes()).hexdigest() != INDEX['sha256']):
        raise ValueError('Invalid artwork archive: ' + str(path))
    result = {}
    with tarfile.open(path, 'r:gz') as bundle:
        for member in bundle:
            name = member.name
            if (not member.isfile() or name not in TILES or name in result
                    or not 0 < member.size <= 128 * 1024):
                raise ValueError('Bad artwork entry: ' + name)
            result[name] = validate(name, bundle.extractfile(member).read())
    if result.keys() != TILES.keys():
        raise ValueError('Incomplete Amber Twilight pack')
    return result


def check_base(path, old):
    expected = TILES[path]['replaces']
    if expected is None:
        if old is not None or not path.startswith(tuple(PREFIX + k + '/amber/' for k in ('terrain', 'portrait', 'player'))):
            raise ValueError('Unexpected additional artwork: ' + path)
    elif (old is None or hashlib.sha256(old).hexdigest() != expected
          or old[16:24] != struct.pack('>II', TILES[path]['width'], TILES[path]['height'])):
        raise ValueError('Unexpected base tile: ' + path)
