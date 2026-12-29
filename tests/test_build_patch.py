import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
import zipfile

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
BUILD_PATCH = os.path.join(REPO_ROOT, "tools", "build-patch.py")


class BuildPatchTest(unittest.TestCase):
    def test_files_mode_produces_deterministic_manifest_and_zip(self):
        with tempfile.TemporaryDirectory(prefix="te4-test-bp-") as tmp:
            out1 = os.path.join(tmp, "p1.teap")
            out2 = os.path.join(tmp, "p2.teap")
            rel_file = "game/engines/default/engine/SavefilePipe.lua"
            for out in (out1, out2):
                proc = subprocess.run(
                    [
                        sys.executable,
                        BUILD_PATCH,
                        "--root", REPO_ROOT,
                        "--patch-id", "test-bp-1",
                        "--patch-version", "3",
                        "--min-native-abi", "1",
                        "--description", "Unit test patch",
                        "--files", rel_file,
                        "--output", out,
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)

            with open(out1, "rb") as f1, open(out2, "rb") as f2:
                self.assertEqual(f1.read(), f2.read(), "deterministic zip output")

            with zipfile.ZipFile(out1, "r") as zf:
                names = zf.namelist()
                self.assertIn("patch.json", names)
                self.assertIn(rel_file, names)
                manifest = json.loads(zf.read("patch.json").decode("utf-8"))
                self.assertEqual(manifest["format"], 1)
                self.assertEqual(manifest["patch_id"], "test-bp-1")
                self.assertEqual(manifest["patch_version"], 3)
                self.assertEqual(manifest["min_native_abi"], 1)
                expected_sha = hashlib.sha256(zf.read(rel_file)).hexdigest()
                self.assertEqual(manifest["sha256"][rel_file], expected_sha)

    def test_git_diff_reads_target_ref_not_dirty_worktree_and_handles_unicode(self):
        with tempfile.TemporaryDirectory(prefix="te4-test-bp-git-") as tmp:
            def git(*args):
                subprocess.run(["git", "-C", tmp, *args], check=True, capture_output=True, text=True)

            git("init")
            git("config", "user.email", "test@example.com")
            git("config", "user.name", "Test")

            os.makedirs(os.path.join(tmp, "game", "loader"), exist_ok=True)
            os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
            with open(os.path.join(tmp, "game", "loader", "init.lua"), "w", encoding="utf-8") as fh:
                fh.write("-- commit1\n")
            with open(os.path.join(tmp, "src", "main.c"), "w", encoding="utf-8") as fh:
                fh.write("/* v1 */\n")
            git("add", ".")
            git("commit", "-m", "base")

            # Commit 2: modify loader + add Unicode filename + touch src/main.c
            unicode_rel = "game/loader/热更测试.lua"
            with open(os.path.join(tmp, "game", "loader", "init.lua"), "w", encoding="utf-8") as fh:
                fh.write("-- commit2_exact\n")
            with open(os.path.join(tmp, unicode_rel), "w", encoding="utf-8") as fh:
                fh.write("return 'unicode_ok'\n")
            with open(os.path.join(tmp, "src", "main.c"), "w", encoding="utf-8") as fh:
                fh.write("/* v2 */\n")
            git("add", ".")
            git("commit", "-m", "commit2")

            # Dirty uncommitted edit in working tree MUST NOT leak into --to HEAD patch (M7)!
            with open(os.path.join(tmp, "game", "loader", "init.lua"), "w", encoding="utf-8") as fh:
                fh.write("-- DIRTY_WORKTREE_MUST_NOT_APPEAR\n")

            out_teap = os.path.join(tmp, "diff.teap")
            proc_blocked = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", tmp,
                    "--patch-id", "git-diff-1",
                    "--patch-version", "1",
                    "--from", "HEAD~1",
                    "--to", "HEAD",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc_blocked.returncode, 2)
            self.assertFalse(os.path.exists(out_teap))

            proc_allowed = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", tmp,
                    "--patch-id", "git-diff-1",
                    "--patch-version", "1",
                    "--from", "HEAD~1",
                    "--to", "HEAD",
                    "--allow-native-diff",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc_allowed.returncode, 0, proc_allowed.stderr)
            with zipfile.ZipFile(out_teap, "r") as zf:
                self.assertEqual(sorted(zf.namelist()), ["game/loader/init.lua", unicode_rel, "patch.json"])
                self.assertEqual(zf.read("game/loader/init.lua"), b"-- commit2_exact\n")
                self.assertEqual(zf.read(unicode_rel), b"return 'unicode_ok'\n")

    def test_rejects_discovery_manifests_and_limit_violations(self):
        with tempfile.TemporaryDirectory(prefix="te4-test-bp-lim-") as tmp:
            out_teap = os.path.join(tmp, "bad.teap")
            # M5: discovery manifest rejected
            proc_dm = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", REPO_ROOT,
                    "--patch-id", "dm-test",
                    "--patch-version", "1",
                    "--files", "game/modules/tome/init.lua",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(proc_dm.returncode, 0)
            self.assertFalse(os.path.exists(out_teap))

            # M9: patch_version > INT32_MAX rejected
            proc_lim = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", REPO_ROOT,
                    "--patch-id", "lim-test",
                    "--patch-version", "2147483648",
                    "--files", "game/engines/default/engine/SavefilePipe.lua",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(proc_lim.returncode, 0)
            self.assertFalse(os.path.exists(out_teap))

    def test_r7_rejects_deleted_or_renamed_discovery_manifest(self):
        with tempfile.TemporaryDirectory(prefix="te4-test-bp-r7-") as tmp:
            def git(*args):
                subprocess.run(["git", "-C", tmp, *args], check=True, capture_output=True, text=True)

            git("init")
            git("config", "user.email", "test@example.com")
            git("config", "user.name", "Test")

            os.makedirs(os.path.join(tmp, "game", "modules", "tome"), exist_ok=True)
            with open(os.path.join(tmp, "game", "modules", "tome", "init.lua"), "w", encoding="utf-8") as fh:
                fh.write("short_name = 'tome'\n")
            with open(os.path.join(tmp, "game", "modules", "tome", "other.lua"), "w", encoding="utf-8") as fh:
                fh.write("return 1\n")
            git("add", ".")
            git("commit", "-m", "base")

            # Delete game/modules/tome/init.lua while also editing other.lua
            os.unlink(os.path.join(tmp, "game", "modules", "tome", "init.lua"))
            with open(os.path.join(tmp, "game", "modules", "tome", "other.lua"), "w", encoding="utf-8") as fh:
                fh.write("return 2\n")
            git("add", "-A")
            git("commit", "-m", "delete manifest")

            out_teap = os.path.join(tmp, "r7.teap")
            proc = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", tmp,
                    "--patch-id", "r7-test",
                    "--patch-version", "1",
                    "--from", "HEAD~1",
                    "--to", "HEAD",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("discovery manifest", proc.stderr)
            self.assertFalse(os.path.exists(out_teap))

    def test_s8_rejects_renamed_away_discovery_manifest(self):
        with tempfile.TemporaryDirectory(prefix="te4-test-bp-s8-") as tmp:
            def git(*args):
                subprocess.run(["git", "-C", tmp, *args], check=True, capture_output=True, text=True)

            git("init")
            git("config", "user.email", "test@example.com")
            git("config", "user.name", "Test")

            os.makedirs(os.path.join(tmp, "game", "modules", "tome"), exist_ok=True)
            with open(os.path.join(tmp, "game", "modules", "tome", "init.lua"), "w", encoding="utf-8") as fh:
                fh.write("short_name = 'tome'\nversion = {1, 7, 6}\n")
            git("add", ".")
            git("commit", "-m", "base")

            git("mv", "game/modules/tome/init.lua", "game/modules/tome/init_renamed.lua")
            git("commit", "-m", "rename manifest")

            out_teap = os.path.join(tmp, "s8.teap")
            proc = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", tmp,
                    "--patch-id", "s8-test",
                    "--patch-version", "1",
                    "--from", "HEAD~1",
                    "--to", "HEAD",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("discovery manifest", proc.stderr)
            self.assertFalse(os.path.exists(out_teap))

    def test_r6_rejects_oversized_input_before_writing_output(self):
        with tempfile.TemporaryDirectory(prefix="te4-test-bp-r6-") as tmp:
            big_path = os.path.join(tmp, "game", "loader", "huge.lua")
            os.makedirs(os.path.dirname(big_path), exist_ok=True)
            # Sparse file > 256 MiB (uses zero disk blocks on Linux tmpfs/ext4!)
            with open(big_path, "wb") as fh:
                fh.truncate(257 * 1024 * 1024)

            out_teap = os.path.join(tmp, "r6.teap")
            proc = subprocess.run(
                [
                    sys.executable,
                    BUILD_PATCH,
                    "--root", tmp,
                    "--patch-id", "r6-test",
                    "--patch-version", "1",
                    "--files", "game/loader/huge.lua",
                    "--output", out_teap,
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("uncompressed size", proc.stderr)
            self.assertFalse(os.path.exists(out_teap))


if __name__ == "__main__":
    unittest.main()
