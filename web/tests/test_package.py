"""Check the actual standalone artifacts after running web/package.py."""
import base64
import hashlib
import json
import struct
import sys
from pathlib import Path
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import package


class DeliveryTests(unittest.TestCase):
    site = package.OUT / 'site'
    title = package.OUT / package.TITLE

    def test_page_revision(self):
        page = (self.site / 'index.html').read_text(encoding='utf-8')
        template = (package.WEB / 'index.html').read_text(encoding='utf-8')
        self.assertRegex(page, r'data-revision="[0-9a-f]{10}"')
        self.assertEqual(page, package.versioned_page(self.site, template))
        self.assertEqual(page, package.versioned_page(self.site, page))
        changed = package.versioned_page(self.site, template + '\n')
        self.assertNotEqual(page + '\n', changed)

    def test_installable_subdirectory(self):
        manifest = json.loads((self.site / 'manifest.webmanifest').read_bytes())
        self.assertEqual(manifest['scope'], './')
        self.assertEqual(manifest['start_url'], './')
        self.assertEqual(manifest['display'], 'standalone')
        icons = {i['src']: (i['sizes'], i['purpose']) for i in manifest['icons']}
        self.assertEqual(icons, {'icon-192.png': ('192x192', 'any'),
                                 'icon-512.png': ('512x512', 'any'),
                                 'maskable-512.png': ('512x512', 'maskable')})
        icons['apple-touch-icon.png'] = ('180x180', 'apple')
        self.assertCountEqual(icons, package.APP_ICONS)
        for name, (size, _) in icons.items():
            png = (self.site / name).read_bytes()
            self.assertEqual(png[:8], b'\x89PNG\r\n\x1a\n')
            width, height, depth, color = struct.unpack('>IIBB', png[16:26])
            self.assertEqual(f'{width}x{height}', size)
            self.assertEqual((depth, color), (8, 2))  # RGB with no alpha

    def test_offline_cache_matches_website(self):
        worker = (self.site / 'offline-worker.js').read_text(encoding='utf-8')
        self.assertEqual(worker, package.offline_worker(self.site))
        for name in package.CACHE_FILES:
            digest = hashlib.sha256((self.site / name).read_bytes()).digest()
            self.assertIn('sha256-' + base64.b64encode(digest).decode('ascii'), worker)

    def test_zip_has_exactly_the_site_and_launcher(self):
        with zipfile.ZipFile(str(self.title) + '-site.zip') as zf:
            expected = ['serve.py', 'README.txt', *('site/' + file for file in package.FILES)]
            self.assertCountEqual(expected, zf.namelist())
            for file in package.FILES:
                self.assertTrue(zf.read('site/' + file) == (self.site / file).read_bytes(), file)
            self.assertEqual(zf.read('serve.py'), (package.WEB / 'serve.py').read_bytes())

    def test_embedded_data(self):
        page = Path(str(self.title) + '.html').read_bytes()
        for key, name in [('pack', 'assets.bin'), ('wasm', 'tome.wasm'), ('manifest', 'assets.json'),
                          ('music-worker', 'music-worker.js'), ('music-worklet', 'music-worklet.js')]:
            marker = b'id="game-' + key.encode() + b'">'
            start = page.index(marker) + len(marker)
            end = page.index(b'</script>', start)
            embedded = page[start:end]
            expected = (self.site / name).read_bytes()
            if key == 'manifest':
                self.assertTrue(json.loads(embedded) == json.loads(expected))
            else:
                self.assertTrue(base64.b64decode(embedded, validate=True) == expected, name)
        for name in package.NOTICES:
            data = base64.b64encode((self.site / name).read_bytes())
            self.assertTrue(data in page, name)
        for ref in (b'<script src=', b'<link rel="stylesheet"', b'src="wyrm.png"', b'serviceWorker.register',
                    b'rel="manifest"', b'rel="apple-touch-icon"', b'beforeinstallprompt'):
            self.assertTrue(ref not in page)

    def test_checksums(self):
        for line in Path(str(self.title) + '.sha256').read_text().splitlines():
            digest, name = line.split('  ')
            self.assertEqual(hashlib.sha256((package.OUT / name).read_bytes()).hexdigest(), digest)


if __name__ == '__main__':
    unittest.main()
