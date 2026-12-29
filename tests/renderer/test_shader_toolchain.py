from __future__ import annotations

import io
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
SHADERC_ROOT = REPO_ROOT / "tools" / "shaderc"
sys.path.insert(0, str(SHADERC_ROOT))

import build_toolchain  # noqa: E402


class ShaderToolchainTests(unittest.TestCase):
    def test_checked_in_lock_is_complete_and_supported(self):
        lock = build_toolchain.load_lock(SHADERC_ROOT / "toolchain.lock.json")
        self.assertEqual("te4-r12d-2026-08-12", lock["toolchain_id"])
        self.assertEqual(6, len(lock["components"]))
        self.assertEqual(
            build_toolchain.EXPECTED_COMPILER_CONTRACT,
            lock["compiler_contract"],
        )

    def test_safe_extract_rejects_path_traversal(self):
        with tempfile.TemporaryDirectory(prefix="te4-toolchain-tar-test-") as directory:
            root = Path(directory)
            archive = root / "bad.tar.gz"
            with tarfile.open(archive, "w:gz") as stream:
                member = tarfile.TarInfo("source/../../escape")
                payload = b"bad"
                member.size = len(payload)
                stream.addfile(member, io.BytesIO(payload))
            destination = root / "destination"
            destination.mkdir()
            with self.assertRaises(build_toolchain.ToolchainError):
                build_toolchain.safe_extract(archive, destination, "source")
            self.assertFalse((root / "escape").exists())

    def test_safe_extract_rejects_links(self):
        with tempfile.TemporaryDirectory(prefix="te4-toolchain-tar-test-") as directory:
            root = Path(directory)
            archive = root / "bad-link.tar.gz"
            with tarfile.open(archive, "w:gz") as stream:
                member = tarfile.TarInfo("source/link")
                member.type = tarfile.SYMTYPE
                member.linkname = "/tmp/outside"
                stream.addfile(member)
            destination = root / "destination"
            destination.mkdir()
            with self.assertRaises(build_toolchain.ToolchainError):
                build_toolchain.safe_extract(archive, destination, "source")


if __name__ == "__main__":
    unittest.main()
