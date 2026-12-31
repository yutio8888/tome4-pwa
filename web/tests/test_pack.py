"""Run after web/build.sh. Only inspect the inputs named by the web manifest."""
import base64
import gzip
import hashlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import pack
import media
import ui
import woodcut


class BrowserPackTests(unittest.TestCase):
    def test_allowed_graphics_only(self):
        # Reject accidental recursion even if a neighbouring path is a link.
        with TemporaryDirectory() as name:
            root = Path(name)
            gfx = root / pack.GFX
            for folder in pack.TOME_GFX:
                (gfx / folder).mkdir(parents=True)
            (gfx / 'other-tileset').symlink_to(root)
            (gfx / 'open_art/test.png').write_bytes(b'test')
            (gfx / 'open_art/test.lua').write_text('return {}')
            self.assertEqual(list(pack.walk(gfx, root)), [pack.GFX + '/open_art/test.lua'])
            (gfx / 'open_art/link.png').symlink_to(root)
            with self.assertRaises(ValueError):
                list(pack.walk(gfx, root))

    def test_asset_order_and_contents(self):
        site = pack.ROOT / 'build/web/site'
        index = json.loads((site / 'assets.json').read_text())
        data = site / 'assets.bin'
        self.assertEqual(index['bytes'], data.stat().st_size)
        digest = hashlib.sha256(data.read_bytes()).digest()
        self.assertEqual(index['integrity'], 'sha256-' + base64.b64encode(digest).decode('ascii'))
        self.assertEqual(index['translation'], pack.translation.VERSION)
        translations = pack.translation.files()
        paths = [path for path, _ in index['files']]
        self.assertEqual(len(paths), len(set(paths)))
        ordinary = list(pack.source_files())
        with TemporaryDirectory() as tmp:
            assets = media.collect(Path(tmp))
            for item in Path(tmp).iterdir():
                self.assertEqual(item.read_bytes(), (site / item.name).read_bytes())
        self.assertEqual(paths, ordinary + sorted(assets) + list(translations))
        self.assertEqual(sum(path.startswith(media.ART) and path.endswith('.png') for path in paths), 4279)
        self.assertEqual(sum(path.startswith(woodcut.HUD) and path.endswith('.png') for path in paths), 63)
        self.assertEqual(len(list(ui.layout())), 1283)
        self.assertTrue(all('/sound/' not in path and '/music/' not in path and '/shockbolt/' not in path
                            for path in paths))
        for name in ('bootstrap/boot.lua', 'game/loader/init.lua', 'game/modules/tome/init.lua',
                     'game/modules/tome/data/locales/zh_hans.lua',
                     media.FONT,
                     pack.GFX + '/open_art/aliases.lua', pack.GFX + '/open_art/LICENSE.txt',
                     pack.GFX + '/open_art/CREDITS.txt'):
            self.assertIn(name, paths)
        digest = hashlib.sha256()
        with gzip.open(data, 'rb') as stream:
            for rel, size in index['files']:
                name = Path(rel)
                self.assertFalse(name.is_absolute() or '..' in name.parts)
                self.assertNotIn('music', name.parts)
                content = stream.read(size)
                self.assertIn(name.suffix.lower(), {*pack.TEXT, '.ttc', '.png'})
                if rel in translations:
                    self.assertEqual(content, translations[rel], rel)
                elif rel in assets:
                    self.assertEqual(content, assets[rel], rel)
                else:
                    self.assertIn(name.suffix, pack.TEXT)
                    self.assertEqual(content, (pack.ROOT / name).read_bytes(), rel)
                digest.update(rel.encode() + b'\0')
                digest.update(content)
            self.assertEqual(stream.read(1), b'')
        self.assertEqual(index['version'], digest.hexdigest())


if __name__ == '__main__':
    unittest.main()
