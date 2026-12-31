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
        self.assertEqual(len(self.art), 4343)
        self.assertEqual(len([p for p in self.art if p.startswith(woodcut.ART + 'doll/')]), 113)
        for n in ('card', 'feedback', 'insanity', 'steam', 'chartframe', 'inkstrip'):
            self.assertIn(woodcut.HUD + n + '.png', self.art)
        links = {name for name, _, _ in ui.layout() if ui.overland(name, self.base) is not None}
        self.assertEqual(len(links), 227)
        self.assertEqual(links, {n for n, _, _ in ui.layout() if ui.overland(n, self.art) is not None})
        for key, name in woodcut.NOTICES.items():
            self.assertEqual((media.ROOT / key).read_bytes(), self.notices[name])

    def test_night_prints_cover_base_and_supplemental_skills(self):
        talents = {p[8:-4]: rec for p, rec in self.records.items() if p.startswith('talents/')}
        self.assertEqual(len(talents), 1848)
        self.assertEqual(sum('base' in r for r in talents.values()), 1347)
        self.assertEqual(sum(r['method'] == 'night proof' for r in talents.values()), 25)
        self.assertEqual(talents['stunning_blow']['sha256'],
                         '27b9b6091cc7799d8fb2df2e2e4e6850e86b12b56f60c327bf8b66728b9ac865')
        for key in ('demon_seed', 'steamgun_mastery', 'mutated_hand',
                    *(f'possession_talent_{n}' for n in range(1, 9))):
            self.assertNotIn('base', talents[key])
        # Warp Mine Away used to share a single tile with Shatter Afflictions.
        self.assertEqual(talents['warp_mine_away']['sha256'],
                         'ea43070612d2bd476beffc3ddac79168de47190b3ea0609ad65b170e8df73b6f')
        self.assertNotIn('base', talents['warp_mine_repulsion'])
        self.assertEqual(sum('revision' in r for r in talents.values()), 90)
        payloads = {self.art[woodcut.ART + 'talents/' + key + '.png'] for key in talents}
        self.assertEqual(len(payloads), len(talents))
        self.assertEqual({p[16:26] for p in payloads}, {bytes.fromhex('00000040000000400806')})

    def test_colour_layers_preserve_previous_proofs_and_special_cases(self):
        tiles = {k[8:-4]: v for k, v in self.records.items() if k.startswith('talents/')}
        edits = {k: v['separation'] for k, v in tiles.items() if 'separation' in v}
        self.assertEqual(len(edits), 1722)
        self.assertEqual(sum(r == 'proof' for r in edits.values()), 24)
        self.assertEqual(sum(r == 'family' for r in edits.values()), 11)
        self.assertTrue(all(tiles[k].get('priorMethod', tiles[k]['method']) == 'night vector'
                            and 'revision' not in tiles[k] for k in edits))
        self.assertNotIn('warp_mine_away', edits)
        self.assertEqual(edits['cold_flames'], 'proof')
        self.assertEqual(edits['ice_breath'], 'family')

    def test_selected_impressions_and_removed_corner_stamps(self):
        tiles = {k[8:-4]: v for k, v in self.records.items() if k.startswith('talents/')}
        changed = {k: v for k, v in tiles.items() if 'impression' in v}
        self.assertEqual(len(changed), 341)
        self.assertEqual(sum('priorBadge' in v for v in changed.values()), 189)
        self.assertFalse(any('badge' in v for v in tiles.values()))
        self.assertEqual(sum(v['method'] == 'impression' for v in changed.values()), 131)
        self.assertEqual(sum(v['impression'] == 'restored' for v in changed.values()), 129)
        self.assertEqual(sum(v['impression'] == 'pigment' for v in changed.values()), 81)
        self.assertTrue(all(v['method'] not in ('night proof', 'night celestial')
                            for v in changed.values()))
        for key in ('fire_breath', 'corrosive_breath', 'dragonsfire_trap', 'feed_strengths'):
            self.assertEqual(tiles[key]['impression'], 'breath')
        for i in range(1, 9):
            self.assertEqual(tiles[f'possession_talent_{i}']['impression'], 'minds')
        self.assertNotIn('warp_mine_away', changed)

    def test_celestial_roles_and_emblems(self):
        records = {p[8:-4]: r for p, r in self.records.items() if p.startswith('talents/')}
        pairs = [
            ('chant_acolyte', 'chant_of_fortitude', 'ankh'),
            ('chant_illuminate', 'chant_of_fortress', 'tower'),
            ('chant_adept', 'chant_of_resistance', 'shelter'),
            ('chant_radiant', 'chant_of_light', 'sun'),
            ('hymn_acolyte', 'hymn_of_shadows', 'shadows'),
            ('hymn_incantor', 'hymn_of_detection', 'eye'),
            ('hymn_adept', 'hymn_of_perseverance', 'impact'),
            ('hymn_nocturnalist', 'hymn_of_moonlight', 'eclipse'),
        ]
        forms = {form for _, form, _ in pairs}
        other = {skill for skill, _, _ in pairs}
        self.assertEqual({k for k, r in records.items() if 'portrait' in r}, forms)
        self.assertEqual({k for k, r in records.items() if r['method'] == 'night celestial'},
                         forms | other | {'moonlight_ray', 'shadow_blast', 'twilight_surge'})
        for skill, form, symbol in pairs:
            self.assertEqual(records[skill]['role'], 'beams' if skill == 'hymn_nocturnalist' else 'book')
            self.assertEqual(records[form]['role'], 'singer')
            self.assertEqual(records[skill]['symbol'], symbol)
            self.assertEqual(records[form]['symbol'], symbol)
        for key in ('starfall', 'sun_beam', 'dirge_acolyte'):
            self.assertEqual(records[key]['method'], 'night vector')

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
