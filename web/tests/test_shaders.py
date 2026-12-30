"""Shader sources must reproduce the shipped library without admitting media."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import shaders


class ShaderLibraryTests(unittest.TestCase):
    def test_only_explicit_code_inputs(self):
        with TemporaryDirectory() as name:
            root = Path(name)
            for folder in shaders.DIRECTORIES:
                (root / folder).mkdir(parents=True)
            folder = root / shaders.DIRECTORIES[0]
            (folder / 'nested').mkdir()
            for path in ('smoke.frag', 'smoke.lua', 'nested/test.vert', 'icon.png',
                         'track.ogg', 'other.h', '.private.lua', '../outside.frag'):
                (folder / path).write_text('example')
            self.assertEqual(list(shaders.files(root)), [
                shaders.DIRECTORIES[0] + '/' + f for f in ('nested/test.vert', 'smoke.frag', 'smoke.lua')])
            (folder / 'link').symlink_to(root)
            with self.assertRaises(ValueError):
                list(shaders.files(root))

    def test_all_stages_are_built_from_the_game(self):
        inputs = list(shaders.files())
        self.assertEqual(len(inputs), len(set(inputs)))
        self.assertEqual(sum(name.endswith('.frag') for name in inputs), 72)
        self.assertIn(shaders.DIRECTORIES[0] + '/map/default.vert', inputs)
        with TemporaryDirectory() as work:
            header = Path(work) / 'library.h'
            shaders.generate(header)
            data = header.read_text()
            self.assertEqual(data.count('UINT64_C(0x'), 69)
            self.assertEqual(data.count('#version 300 es'), 2 * 69)
            self.assertNotIn('layout(set =', data)
            self.assertIn('uniform sampler3D noisevol', data)
            built = shaders.ROOT / 'build/web/webgl2_shaders.h'
            if built.is_file():
                self.assertEqual(header.read_bytes(), built.read_bytes())


if __name__ == '__main__':
    unittest.main()
