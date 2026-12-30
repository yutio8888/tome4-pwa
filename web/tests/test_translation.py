"""Check the release boundary and the source-only rebuild path."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import translation


class TranslationTests(unittest.TestCase):
    def test_pinned_runtime_and_source_rebuild(self):
        scripts = translation.files()
        self.assertEqual(len(scripts), 36)
        prefix = translation.PREFIX
        self.assertTrue(all(path.startswith(prefix) and path.endswith('.lua') and
                            '/tests/' not in path and '..' not in Path(path).parts for path in scripts))
        for name in ('hooks/load.lua', 'data/locales/zh_hans.lua', 'data/chn_supplement.lua',
                     'overload/engine/i18nhelper.lua', 'superload/engine/interface/ActorTalents.lua'):
            self.assertIn(prefix + name, scripts)
        init = scripts[prefix + 'init.lua'].decode('utf8')
        self.assertIn('short_name = "chn-mod"', init)
        self.assertIn('for_module = "tome"', init)
        self.assertIn('version = {1,7,6}', init)
        self.assertIn('addon_version = {' + translation.VERSION.replace('.', ',') + '}', init)
        with TemporaryDirectory() as tmp, patch.object(translation, 'archive', side_effect=AssertionError):
            root = Path(tmp).resolve()
            for name, source in scripts.items():
                file = root / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(source)
            self.assertEqual(translation.files(root), scripts)
            (root / prefix / 'hooks/load.lua').write_bytes(b'-- unexpected changes')
            with self.assertRaisesRegex(ValueError, 'Lua sources'):
                translation.files(root)

    def test_damaged_cache_rejected_before_opening(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            cache = root / 'build/deps/web/archive'
            cache.mkdir(parents=True)
            path = cache / f'tome-chn-mod-{translation.VERSION}.teaa'
            path.write_bytes(b'not a zip')
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                translation.files(root)
