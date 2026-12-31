"""Asset and archive invariants for the Web-only Open Art supplement."""
from collections import Counter
from hashlib import sha256
import io
import json
from pathlib import Path
import sys
import tarfile
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import amber


class AmberPackTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.archive = amber.ROOT / 'build/deps/web/archive' / amber.ARCHIVE
        cls.index = amber.INDEX['tiles']
        if cls.archive.is_file():
            cls.pngs = amber.read(cls.archive)
        else:
            # The development tree may have been built from a materialized
            # source distribution. That edition has no external art cache.
            cls.pngs = {p: amber.validate(p, (amber.ROOT / p).read_bytes()) for p in amber.TILES}

    def test_full_scope_and_replacements(self):
        manifest = json.loads((amber.ROOT / 'tools/open-art/asset_manifest.json').read_bytes())
        sizes = {'terrain': 224, 'player': 45, 'portrait': 39, 'store': 30, 'trap': 18}
        base = {item['output']: item['output_sha256'] for item in manifest['assets']
                if item['output'].startswith(amber.PREFIX)
                and item['output'][len(amber.PREFIX):].split('/')[0] in sizes
                and item['output'].endswith('.png')}
        self.assertEqual(Counter(p[len(amber.PREFIX):].split('/')[0] for p in base), sizes)
        self.assertEqual({p: e['replaces'] for p, e in amber.TILES.items() if e['replaces']}, base)
        self.assertEqual(amber.INDEX['selected_license'], 'GPL-3.0-only')
        self.assertEqual(self.pngs.keys(), amber.TILES.keys())
        for name, info in amber.TILES.items():
            if name not in base:
                amber.check_base(name, None)
                self.assertRegex(name[len(amber.PREFIX):], r'^(terrain|player|portrait)/amber/')
                with self.assertRaises(ValueError):
                    amber.check_base(name, self.pngs[name])
            self.assertNotEqual(info['replaces'], info['sha256'], name)
            shape = (info['width'], info['height'])
            if name.endswith('/terrain/amber/summit.png'):
                self.assertEqual(shape, (256, 512))
            elif '/portrait/' in name:
                self.assertEqual(shape, (128, 128))
            else:
                self.assertIn(shape, {(64, 64), (64, 128), (128, 64)}, name)

    def test_visible_scenery_and_transparent_layers(self):
        for name in ('grass', 'tree', 'granite_door1_open', 'granite_door1',
                     'sealed_door', 'slime/slime_floor_01', 'cave/cave_floor_1_01',
                     'amber/icewall', 'amber/road10', 'amber/shale2', 'amber/old_oak'):
            self.assertTrue(self.index['terrain/' + name + '.png']['opaque'], name)
        for name in ('worldmap', 'ladder_up', 'crystal_ladder_down', 'way_next_4',
                     'stair_up', 'stair_down', 'granite_wall3', 'granite_door1_open_vert',
                     'amber/summit', 'amber/pedestal', 'amber/orb4', 'amber/scree'):
            self.assertFalse(self.index['terrain/' + name + '.png']['opaque'], name)
        for group in ('portrait', 'player', 'store', 'trap'):
            entries = [t for path, t in self.index.items() if path.startswith(group + '/')]
            self.assertFalse(any(e['opaque'] for e in entries))
            self.assertEqual(len({e['sha256'] for e in entries}), len(entries))

    def test_digest_and_dimensions(self):
        path = amber.PREFIX + 'terrain/grass.png'
        data = self.pngs[path]
        with self.assertRaises(ValueError):
            amber.validate(path, data[:-1])
        with self.assertRaises(ValueError):
            amber.check_base(path, data)
        with patch.dict(amber.TILES[path], width=128), self.assertRaises(ValueError):
            amber.validate(path, data)
        with TemporaryDirectory() as tmp:
            bad = Path(tmp).resolve() / 'broken.tar.gz'
            bad.write_bytes(b'corrupt')
            with self.assertRaises(ValueError):
                amber.read(bad)

    def test_reject_unsafe_missing_duplicate_and_extra_members(self):
        path = amber.PREFIX + 'terrain/grass.png'
        data = self.pngs[path]
        with TemporaryDirectory() as tmp:
            bundle = Path(tmp).resolve() / 'test.tar.gz'
            for entries in ([path], [path, path], ['../escape.png'], ['/absolute.png'],
                            [path, 'extras.txt'], ['link']):
                with self.subTest(entries=entries):
                    with tarfile.open(bundle, 'w:gz') as archive:
                        for name in entries:
                            info = tarfile.TarInfo(path if name == 'link' else name)
                            if name == 'link':
                                info.type, info.linkname = tarfile.SYMTYPE, 'fake'
                            else:
                                info.size = len(data)
                            archive.addfile(info, io.BytesIO(data))
                    digest = sha256(bundle.read_bytes()).hexdigest()
                    with patch.dict(amber.INDEX, sha256=digest), self.assertRaises(ValueError):
                        amber.read(bundle)


if __name__ == '__main__':
    unittest.main()
