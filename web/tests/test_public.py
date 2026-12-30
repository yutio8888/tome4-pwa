"""Verify the public directory and its separate, rebuildable source download."""
import hashlib
import io
import json
from pathlib import Path
import sys
import tarfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import package
import public


@unittest.skipUnless((package.OUT / '.ninja_deps').is_file(), 'needs full web build')
class PublicBuildTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.site = public.stage()

    def test_pages_zip_root(self):
        output = io.BytesIO()
        public.pages_archive(self.site, output)
        with zipfile.ZipFile(output) as bundle:
            self.assertCountEqual(bundle.namelist(), ['.nojekyll', *package.FILES, public.SOURCE])
            self.assertEqual(bundle.read('.nojekyll'), b'')
            for name in (*package.FILES, public.SOURCE):
                self.assertEqual(bundle.read(name), (self.site / name).read_bytes())

    def test_release_matches_manifest(self):
        site = self.site
        self.assertEqual(site.parent, package.OUT / 'public')
        checks = site.with_suffix('.sha256').read_bytes()
        self.assertEqual(site.name, hashlib.sha256(checks).hexdigest()[:16])
        files = set((*package.FILES, public.SOURCE))
        self.assertFalse(any(Path(name).suffix.lower() in {'.team', '.teaa', '.teaac', '.te4web'} for name in files))
        self.assertEqual(files, {p.name for p in site.iterdir()})
        hashes = {name: digest for digest, name in (line.split() for line in checks.decode().splitlines())}
        self.assertEqual(files, hashes.keys())
        for name in files:
            self.assertFalse((site / name).is_symlink())
            self.assertEqual(hashes[name], hashlib.sha256((site / name).read_bytes()).hexdigest())

    def test_source_is_opt_in(self):
        html = (self.site / 'index.html').read_text(encoding='utf-8')
        self.assertIn(f'href="{public.SOURCE}" download', html)
        worker = (self.site / 'offline-worker.js').read_text(encoding='utf-8')
        self.assertEqual(worker, package.offline_worker(self.site))
        self.assertNotIn(public.SOURCE, worker)
        self.assertNotIn(public.SOURCE, (public.SITE / 'index.html').read_text(encoding='utf-8'))

    def test_archive_scope_and_runtime_sources(self):
        manifest = json.loads((self.site / 'assets.json').read_bytes())
        allowed = {'README.txt', *public.BUILD, *public.native_sources(),
                   *('third-party/' + name for name in public.LIB_NOTICES),
                   *('web/' + name for name in package.SCRIPTS if name != 'tome.js')}
        text = {path: size for path, size in manifest['files'] if Path(path).suffix in public.pack.TEXT}
        translations = public.pack.translation.files()
        self.assertEqual(set(text), set(public.pack.source_files()) | translations.keys())
        with tarfile.open(self.site / public.SOURCE) as bundle:
            prefix = package.TITLE + '/'
            for entry in bundle:
                self.assertTrue(entry.isfile() and entry.name.startswith(prefix), entry.name)
                self.assertFalse(any(s.startswith('.') for s in Path(entry.name).parts))
                self.assertNotIn(Path(entry.name).suffix.lower(), {'.te4web', '.team', '.teaa', '.teaac', '.log', '.key', '.pem'})
                self.assertEqual((entry.uid, entry.gid, entry.mtime), (0, 0, 0))
                self.assertNotIn(Path(entry.name).suffix.lower(), {'.ttf', '.ttc', '.png', '.gif', '.ogg', '.wasm', '.bin'})
                self.assertNotIn(b'\x00', bundle.extractfile(entry).read())
            self.assertCountEqual(bundle.getnames(), [prefix + path for path in allowed] +
                                  [prefix + path for path in text])
            for path, size in text.items():
                data = bundle.extractfile(prefix + path).read()
                self.assertEqual(len(data), size)
                source = translations[path] if path in translations else (public.ROOT / path).read_bytes()
                self.assertEqual(data, source)


if __name__ == '__main__':
    unittest.main()
