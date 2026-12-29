#!/usr/bin/env python3
"""Unit tests for utils/pack-android-assets.py (Batch 31b M2)."""

import importlib.util
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

SCRIPT_PATH = Path(__file__).resolve().parent.parent / "utils" / "pack-android-assets.py"
spec = importlib.util.spec_from_file_location("pack_android_assets", SCRIPT_PATH)
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def make_minimal_tree(root: Path) -> None:
    (root / "bootstrap").mkdir(parents=True)
    (root / "bootstrap" / "boot.lua").write_text("-- boot\n", encoding="utf-8")
    (root / "game" / "addons").mkdir(parents=True)
    (root / "game" / "addons" / ".keep").write_bytes(b"")
    (root / "game" / "thirdparty" / "cef3").mkdir(parents=True)
    (root / "game" / "thirdparty" / "cef3" / "libcef.so").write_bytes(b"nope")
    (root / "game" / "hello.txt").write_text("hello", encoding="utf-8")
    (root / "game" / "ignored.bak").write_text("bak", encoding="utf-8")


class PackAndroidAssetsTests(unittest.TestCase):
    def test_valid_pack_zip32_and_addon_rename(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            make_minimal_tree(root)
            addon = Path(td) / "tome-chn-mod-1218.teaa"
            addon.write_bytes(b"PK\x05\x06" + b"\x00" * 18)
            out = Path(td) / "out" / "te4-assets.pak"

            mod.pack_assets(root, out, [(addon, None)])
            raw = out.read_bytes()
            self.assertNotIn(b"PK\x06\x07", raw)

            with zipfile.ZipFile(out, "r") as zf:
                names = set(zf.namelist())
                self.assertIn("bootstrap/boot.lua", names)
                self.assertIn("game/hello.txt", names)
                self.assertIn("game/addons/tome-chn-mod.teaa", names)
                self.assertFalse(any("cef3" in n for n in names))
                self.assertNotIn("game/ignored.bak", names)
                for zi in zf.infolist():
                    self.assertEqual(zi.compress_type, zipfile.ZIP_STORED)

    def test_walk_error_aborts_and_preserves_existing_pak(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            make_minimal_tree(root)
            out = Path(td) / "te4-assets.pak"
            sentinel = b"ORIGINAL_VALID_PAK"
            out.write_bytes(sentinel)

            orig_walk = os.walk

            def failing_walk(top, *args, **kwargs):
                onerror = kwargs.get("onerror")
                if onerror is not None:
                    onerror(PermissionError("simulated walk failure"))
                return orig_walk(top, *args, **kwargs)

            with mock.patch.object(os, "walk", side_effect=failing_walk):
                with self.assertRaises(PermissionError):
                    mod.pack_assets(root, out, [])

            self.assertEqual(out.read_bytes(), sentinel)

    def test_entry_count_limit_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            make_minimal_tree(root)
            out = Path(td) / "te4-assets.pak"

            with mock.patch.object(mod, "ZIP32_MAX_ENTRIES", 3):
                with self.assertRaises(ValueError):
                    mod.pack_assets(root, out, [])

    def test_invalid_addon_names_rejected(self) -> None:
        bad_names = ["", ".", "..", "a/b.teaa", "a\\b.teaa", "bad\x01.teaa", "nul\x00.teaa"]
        for bad in bad_names:
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    mod.validate_addon_filename(bad)

    def test_duplicate_addon_target_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            make_minimal_tree(root)
            (root / "game" / "addons" / "tome-chn-mod.teaa").write_bytes(b"existing")
            addon = Path(td) / "tome-chn-mod-1218.teaa"
            addon.write_bytes(b"new")
            out = Path(td) / "te4-assets.pak"

            with self.assertRaises(ValueError):
                mod.pack_assets(root, out, [(addon, None)])

            # Two addons mapping to the same filename
            (root / "game" / "addons" / "tome-chn-mod.teaa").unlink()
            addon2 = Path(td) / "other.teaa"
            addon2.write_bytes(b"new2")
            with self.assertRaises(ValueError):
                mod.pack_assets(root, out, [(addon, "dup.teaa"), (addon2, "dup.teaa")])

    def test_symlinks_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            make_minimal_tree(root)
            out = Path(td) / "te4-assets.pak"

            # File symlink inside game/
            link_file = root / "game" / "link.txt"
            os.symlink(root / "game" / "hello.txt", link_file)
            with self.assertRaises(ValueError):
                mod.pack_assets(root, out, [])
            link_file.unlink()

            # Dir symlink inside game/
            link_dir = root / "game" / "linkdir"
            os.symlink(root / "bootstrap", link_dir)
            with self.assertRaises(ValueError):
                mod.pack_assets(root, out, [])
            link_dir.unlink()

            # Symlink passed as --include-addon
            real_addon = Path(td) / "real.teaa"
            real_addon.write_bytes(b"data")
            link_addon = Path(td) / "link.teaa"
            os.symlink(real_addon, link_addon)
            with self.assertRaises(ValueError):
                mod.pack_assets(root, out, [(link_addon, None)])

    def test_exception_cleans_temp_file_and_keeps_original(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            make_minimal_tree(root)
            out_dir = Path(td) / "out"
            out_dir.mkdir()
            out = out_dir / "te4-assets.pak"
            sentinel = b"KEEP_ME"
            out.write_bytes(sentinel)

            with mock.patch.object(mod, "write_file_entry", side_effect=RuntimeError("boom")):
                with self.assertRaises(RuntimeError):
                    mod.pack_assets(root, out, [])

            self.assertEqual(out.read_bytes(), sentinel)
            leftovers = [p for p in out_dir.iterdir() if p.name != "te4-assets.pak"]
            self.assertEqual(leftovers, [])

    def test_path_utf8_byte_limit_boundaries(self) -> None:
        # ASCII: exact archive path limit vs +1 byte
        exact_arc = "a" * mod.MAX_ARCHIVE_PATH_BYTES
        self.assertEqual(mod.validate_archive_path(exact_arc), exact_arc)
        with self.assertRaises(ValueError):
            mod.validate_archive_path(exact_arc + "b")

        # Multi-byte UTF-8 (3 bytes per char): exact vs +1 byte
        n_cjk = mod.MAX_ARCHIVE_PATH_BYTES // 3
        rem = mod.MAX_ARCHIVE_PATH_BYTES % 3
        exact_utf8 = ("中" * n_cjk) + ("x" * rem)
        self.assertEqual(len(exact_utf8.encode("utf-8")), mod.MAX_ARCHIVE_PATH_BYTES)
        self.assertEqual(mod.validate_archive_path(exact_utf8), exact_utf8)
        with self.assertRaises(ValueError):
            mod.validate_archive_path(exact_utf8 + "x")

        # Addon filename: exact vs +1 byte (ensures "game/addons/" + name fits too)
        exact_addon = "z" * mod.MAX_ADDON_FILENAME_BYTES
        self.assertEqual(mod.validate_addon_filename(exact_addon), exact_addon)
        self.assertEqual(
            mod.resolve_addon_arcname(Path("/tmp/x.teaa"), exact_addon),
            "game/addons/" + exact_addon,
        )
        with self.assertRaises(ValueError):
            mod.validate_addon_filename(exact_addon + "z")


if __name__ == "__main__":
    unittest.main()
