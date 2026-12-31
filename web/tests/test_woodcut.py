"""Check the production overlay, including rejects with a matching archive hash."""
import hashlib
import json
from pathlib import Path
import stat
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import warnings
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import media
import ui
import woodcut


class WoodcutTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.path = media.dependency(woodcut.ARCHIVE)
        cls.base, _ = media.open_art()
        cls.art, cls.notices = woodcut.read(cls.path, cls.base)
        with zipfile.ZipFile(cls.path) as z:
            cls.records = {r['path']: r for r in json.loads(z.read('manifest.json'))['art']}

    def test_replaces_the_entire_base_and_preserves_linked_tiles(self):
        unchanged = {p[len(media.ART):] for p, v in self.base.items() if self.art[p] == v}
        self.assertEqual(unchanged, {'invis.png', 'ui/targetshader.png'})
        self.assertEqual(len(self.base), 3602)
        self.assertEqual(len(self.art), 4342)
        self.assertEqual(len([p for p in self.art if p.startswith(woodcut.ART + 'doll/')]), 113)
        for n in ('card', 'feedback', 'insanity', 'steam', 'chartframe', 'inkstrip'):
            self.assertIn(woodcut.HUD + n + '.png', self.art)
        links = {name for name, _, _ in ui.layout() if ui.overland(name, self.base) is not None}
        self.assertEqual(len(links), 227)
        self.assertEqual(links, {n for n, _, _ in ui.layout() if ui.overland(n, self.art) is not None})
        for key, name in woodcut.NOTICES.items():
            self.assertEqual((media.ROOT / key).read_bytes(), self.notices[name])

    def test_unexpected_art_or_base(self):
        key = 'terrain/grass.png'
        name = media.ART + key
        info = self.records[key]
        png, old = self.art[name], self.base[name]
        for image, attrs, source in ((png[:-1], info, old), (png, dict(info, width=32), old),
                                     (png, info, png)):
            with self.subTest(size=len(image), width=attrs['width']), self.assertRaises(ValueError):
                woodcut.validate(name, image, attrs, source)
        with self.assertRaisesRegex(ValueError, 'manifest'):
            woodcut.read(self.path, {})

    def test_rejects_unknown_archive_members_and_links(self):
        with TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            archive = root / 'invalid.zip'
            archive.write_bytes(b'not an archive')
            with self.assertRaisesRegex(ValueError, 'archive'):
                woodcut.read(archive, self.base)
            for kind in ('path', 'link', 'duplicate', 'incomplete', 'oversize'):
                with self.subTest(kind=kind):
                    name = 'gfx/open_art/grass.png' if kind != 'path' else 'gfx/open_art/../grass.png'
                    info = zipfile.ZipInfo(name)
                    info.external_attr = (stat.S_IFLNK if kind == 'link' else stat.S_IFREG) << 16
                    with zipfile.ZipFile(archive, 'w') as z:
                        z.writestr(info, b'x' * (131073 if kind == 'oversize' else 1))
                        if kind == 'duplicate':
                            with warnings.catch_warnings():
                                warnings.simplefilter('ignore', UserWarning)
                                z.writestr(name, b'x')
                    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
                    with patch.object(woodcut, 'SHA256', digest), self.assertRaisesRegex(
                            ValueError, 'Incomplete' if kind == 'incomplete' else 'entry'):
                        woodcut.read(archive, self.base)


if __name__ == '__main__':
    unittest.main()
