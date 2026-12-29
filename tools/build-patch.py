#!/usr/bin/env python3
"""Build a deterministic .teap hotfix patch archive for T-Engine4 Android."""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile

ALLOWED_PREFIXES = (
    "bootstrap/",
    "game/loader/",
    "game/thirdparty/",
    "game/engines/default/",
    "game/modules/tome/",
)

FORBIDDEN_EXTENSIONS = (".so", ".dex", ".apk", ".jar", ".class")
NATIVE_PREFIXES = ("src/", "android/")
PATCH_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
FIXED_ZIP_TIME = (2025, 1, 1, 0, 0, 0)
STREAM_CHUNK_BYTES = 64 * 1024

MAX_INT32 = 2147483647
MAX_BASE_APP_VERSION_UTF16 = 64
MAX_DESCRIPTION_UTF16 = 512
MAX_PATCH_JSON_BYTES = 64 * 1024
MAX_PATCH_ENTRIES = 10_000
MAX_PATCH_UNCOMPRESSED_BYTES = 256 * 1024 * 1024
MAX_PATCH_COMPRESSED_BYTES = 128 * 1024 * 1024


def utf16_len(s: str) -> int:
    return len(s.encode("utf-16-le")) // 2


def normalize_rel_path(rel_path: str) -> str:
    if not rel_path or "\\" in rel_path:
        raise ValueError(f"disallowed patch file path: {rel_path!r}")
    p = rel_path
    while p.startswith("./"):
        p = p[2:]
    return p


def is_discovery_manifest_path(rel_path: str) -> bool:
    if rel_path == "game/engines/default/engine/version.lua":
        return True
    if rel_path.startswith("game/modules/") and rel_path.endswith("/init.lua"):
        mid = rel_path[len("game/modules/") : -len("/init.lua")]
        if mid and "/" not in mid:
            return True
    if rel_path.startswith("game/engines/default/modules/") and rel_path.endswith("/init.lua"):
        mid = rel_path[len("game/engines/default/modules/") : -len("/init.lua")]
        if mid and "/" not in mid:
            return True
    return False


def is_allowed_path(rel_path: str) -> bool:
    if not rel_path or rel_path.startswith("/") or "\\" in rel_path:
        return False
    if any(ord(ch) < 0x20 or ord(ch) == 0x7F for ch in rel_path):
        return False
    parts = rel_path.split("/")
    if any(p in ("", ".", "..") for p in parts):
        return False
    if is_discovery_manifest_path(rel_path):
        return False
    if not any(rel_path.startswith(prefix) for prefix in ALLOWED_PREFIXES):
        return False
    lower = rel_path.lower()
    if any(lower.endswith(ext) for ext in FORBIDDEN_EXTENSIONS):
        return False
    return True


def collect_git_diff_files(repo_root: str, from_ref: str, to_ref: str, allow_native_diff: bool):
    cmd = [
        "git",
        "-C",
        repo_root,
        "-c",
        "core.quotepath=false",
        "diff",
        "-z",
        "--name-status",
        f"{from_ref}..{to_ref}",
    ]
    proc = subprocess.run(cmd, capture_output=True, check=False)
    if proc.returncode != 0:
        err_txt = proc.stderr.decode("utf-8", errors="replace").strip()
        sys.stderr.write(f"error: git diff failed: {err_txt}\n")
        sys.exit(1)

    tokens = [t.decode("utf-8") for t in proc.stdout.split(b"\x00") if t]
    native_changed = []
    deleted_overlay = []
    disallowed_manifests = []
    selected = []

    idx = 0
    n = len(tokens)
    while idx < n:
        status = tokens[idx]
        idx += 1
        code = status[0]
        if code in ("R", "C"):
            if idx + 1 >= n:
                break
            old_path = tokens[idx]
            new_path = tokens[idx + 1]
            idx += 2
            if any(old_path.startswith(p) or new_path.startswith(p) for p in NATIVE_PREFIXES):
                native_changed.append(f"{status}\t{old_path} -> {new_path}")
            # R7: explicitly check discovery manifests on BOTH sides of rename/copy
            if is_discovery_manifest_path(old_path):
                disallowed_manifests.append(old_path)
            if is_discovery_manifest_path(new_path):
                disallowed_manifests.append(new_path)
            elif is_allowed_path(new_path):
                selected.append(new_path)
            if code == "R" and is_allowed_path(old_path):
                deleted_overlay.append(old_path)
        else:
            if idx >= n:
                break
            path = tokens[idx]
            idx += 1
            if any(path.startswith(p) for p in NATIVE_PREFIXES):
                native_changed.append(f"{status}\t{path}")
            # R7: explicitly check discovery manifests even on deletion records
            if is_discovery_manifest_path(path):
                disallowed_manifests.append(path)
            elif code == "D":
                if is_allowed_path(path):
                    deleted_overlay.append(path)
            elif is_allowed_path(path):
                selected.append(path)

    if native_changed and not allow_native_diff:
        sys.stderr.write(
            "error: native/Android files changed in range (requires Thin APK update, not Lua-only .teap patch):\n"
        )
        for item in native_changed:
            sys.stderr.write(f"  {item}\n")
        sys.stderr.write("Pass --allow-native-diff only if the APK has already been updated.\n")
        sys.exit(2)

    if disallowed_manifests:
        sys.stderr.write(
            "error: discovery manifest files cannot be overlaid/deleted in .teap patches (requires base asset pack update):\n"
        )
        for p in sorted(set(disallowed_manifests)):
            sys.stderr.write(f"  {p}\n")
        sys.exit(1)

    if deleted_overlay:
        sys.stderr.write(
            "warning: ZIP overlays cannot delete base files; deleted paths omitted from .teap:\n"
        )
        for path in sorted(set(deleted_overlay)):
            sys.stderr.write(f"  {path}\n")

    return sorted(set(selected))


def get_git_blob_sizes(repo_root: str, git_ref: str, rel_paths: list) -> dict:
    specs = "".join(f"{git_ref}:{p}\n" for p in rel_paths).encode("utf-8")
    proc = subprocess.run(
        ["git", "-C", repo_root, "cat-file", "--batch-check=%(objecttype) %(objectsize)"],
        input=specs,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        err_txt = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git cat-file --batch-check failed: {err_txt}")
    lines = proc.stdout.decode("utf-8", errors="replace").splitlines()
    if len(lines) != len(rel_paths):
        raise RuntimeError("git cat-file --batch-check output count mismatch")
    sizes = {}
    for p, line in zip(rel_paths, lines):
        parts = line.split()
        if len(parts) != 2 or parts[0] != "blob":
            raise RuntimeError(f"missing or non-blob git object {git_ref}:{p}: {line}")
        sizes[p] = int(parts[1])
    return sizes


def build_patch_archive(
    repo_root: str,
    rel_files: list,
    patch_id: str,
    patch_version: int,
    min_native_abi: int,
    base_app_version: str,
    description: str,
    output_path: str,
    git_source_ref: str = None,
) -> dict:
    if not PATCH_ID_RE.match(patch_id):
        raise ValueError(f"invalid patch_id: {patch_id!r}")
    if patch_version < 1 or patch_version > MAX_INT32:
        raise ValueError(f"patch_version must be in [1, {MAX_INT32}]")
    if min_native_abi < 1 or min_native_abi > MAX_INT32:
        raise ValueError(f"min_native_abi must be in [1, {MAX_INT32}]")
    if utf16_len(base_app_version) > MAX_BASE_APP_VERSION_UTF16:
        raise ValueError(f"base_app_version exceeds {MAX_BASE_APP_VERSION_UTF16} UTF-16 code units")
    if utf16_len(description) > MAX_DESCRIPTION_UTF16:
        raise ValueError(f"description exceeds {MAX_DESCRIPTION_UTF16} UTF-16 code units")

    clean_files = sorted(set(normalize_rel_path(f) for f in rel_files))
    if not clean_files:
        raise ValueError("no valid overlay files selected for patch")
    if len(clean_files) + 1 > MAX_PATCH_ENTRIES:
        raise ValueError(f"patch exceeds maximum entry count ({MAX_PATCH_ENTRIES})")

    for norm in clean_files:
        if not is_allowed_path(norm):
            raise ValueError(f"disallowed patch file path: {norm}")

    # R6: Pre-check file sizes BEFORE reading/streaming any payload bytes
    if git_source_ref is not None:
        sizes = get_git_blob_sizes(repo_root, git_source_ref, clean_files)
    else:
        sizes = {}
        for norm in clean_files:
            abs_path = os.path.join(repo_root, norm)
            if not os.path.isfile(abs_path):
                raise FileNotFoundError(f"missing patch file: {abs_path}")
            sizes[norm] = os.path.getsize(abs_path)

    planned_uncompressed = sum(sizes.values())
    if planned_uncompressed > MAX_PATCH_UNCOMPRESSED_BYTES:
        raise ValueError(
            f"patch uncompressed size ({planned_uncompressed} bytes) exceeds maximum ({MAX_PATCH_UNCOMPRESSED_BYTES} bytes)"
        )

    abs_out = os.path.abspath(output_path)
    out_dir = os.path.dirname(abs_out)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)

    fd, tmp_path = tempfile.mkstemp(prefix=".patch_build_tmp_", suffix=".teap", dir=out_dir or ".")
    os.close(fd)
    sha256_map = {}
    actual_uncompressed = 0
    try:
        with zipfile.ZipFile(tmp_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for norm in clean_files:
                zi = zipfile.ZipInfo(norm, date_time=FIXED_ZIP_TIME)
                zi.compress_type = zipfile.ZIP_DEFLATED
                zi.external_attr = 0o644 << 16
                h = hashlib.sha256()
                if git_source_ref is not None:
                    with tempfile.TemporaryFile() as stderr_tmp:
                        proc = subprocess.Popen(
                            ["git", "-C", repo_root, "show", f"{git_source_ref}:{norm}"],
                            stdout=subprocess.PIPE,
                            stderr=stderr_tmp,
                        )
                        aborted = False
                        try:
                            with zf.open(zi, "w") as zout:
                                while True:
                                    chunk = proc.stdout.read(STREAM_CHUNK_BYTES)
                                    if not chunk:
                                        break
                                    actual_uncompressed += len(chunk)
                                    if actual_uncompressed > MAX_PATCH_UNCOMPRESSED_BYTES:
                                        aborted = True
                                        raise ValueError(
                                            f"patch uncompressed size exceeds maximum ({MAX_PATCH_UNCOMPRESSED_BYTES} bytes)"
                                        )
                                    h.update(chunk)
                                    zout.write(chunk)
                        except Exception:
                            aborted = True
                            raise
                        finally:
                            if proc.stdout:
                                try:
                                    proc.stdout.close()
                                except OSError:
                                    pass
                            if aborted:
                                proc.kill()
                                try:
                                    proc.wait(timeout=10)
                                except subprocess.TimeoutExpired:
                                    pass
                            else:
                                try:
                                    proc.wait(timeout=10)
                                except subprocess.TimeoutExpired:
                                    proc.kill()
                                    try:
                                        proc.wait(timeout=10)
                                    except subprocess.TimeoutExpired:
                                        pass
                                    raise RuntimeError(
                                        f"git show {git_source_ref}:{norm} timed out waiting for process exit"
                                    )
                                if proc.returncode != 0:
                                    stderr_tmp.seek(0)
                                    err_bytes = stderr_tmp.read(4096)
                                    raise RuntimeError(
                                        f"git show {git_source_ref}:{norm} failed: {err_bytes.decode('utf-8', 'replace').strip()}"
                                    )
                else:
                    abs_path = os.path.join(repo_root, norm)
                    with open(abs_path, "rb") as fin, zf.open(zi, "w") as zout:
                        while True:
                            chunk = fin.read(STREAM_CHUNK_BYTES)
                            if not chunk:
                                break
                            actual_uncompressed += len(chunk)
                            if actual_uncompressed > MAX_PATCH_UNCOMPRESSED_BYTES:
                                raise ValueError(
                                    f"patch uncompressed size exceeds maximum ({MAX_PATCH_UNCOMPRESSED_BYTES} bytes)"
                                )
                            h.update(chunk)
                            zout.write(chunk)
                sha256_map[norm] = h.hexdigest()

            manifest = {
                "format": 1,
                "patch_id": patch_id,
                "patch_version": patch_version,
                "min_native_abi": min_native_abi,
                "base_app_version": base_app_version,
                "description": description,
                "sha256": {k: sha256_map[k] for k in sorted(sha256_map)},
            }
            manifest_bytes = (
                json.dumps(manifest, indent=2, sort_keys=False, ensure_ascii=False) + "\n"
            ).encode("utf-8")
            if len(manifest_bytes) > MAX_PATCH_JSON_BYTES:
                raise ValueError(f"patch.json exceeds maximum size ({MAX_PATCH_JSON_BYTES} bytes)")
            if actual_uncompressed + len(manifest_bytes) > MAX_PATCH_UNCOMPRESSED_BYTES:
                raise ValueError(f"patch uncompressed size exceeds maximum ({MAX_PATCH_UNCOMPRESSED_BYTES} bytes)")

            zi_meta = zipfile.ZipInfo("patch.json", date_time=FIXED_ZIP_TIME)
            zi_meta.compress_type = zipfile.ZIP_DEFLATED
            zi_meta.external_attr = 0o644 << 16
            zf.writestr(zi_meta, manifest_bytes)

        comp_size = os.path.getsize(tmp_path)
        if comp_size > MAX_PATCH_COMPRESSED_BYTES:
            raise ValueError(f"compressed patch exceeds maximum size ({MAX_PATCH_COMPRESSED_BYTES} bytes)")

        os.replace(tmp_path, abs_out)
        tmp_path = None
    finally:
        if tmp_path and os.path.exists(tmp_path):
            try:
                os.unlink(tmp_path)
            except OSError:
                pass

    return manifest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Build a T-Engine4 Android .teap hotfix patch archive.")
    parser.add_argument("--root", default=".", help="Repository root directory (default: .)")
    parser.add_argument("--patch-id", required=True, help="Patch identifier (^[A-Za-z0-9._-]{1,64}$)")
    parser.add_argument("--patch-version", required=True, type=int, help="Positive integer patch version")
    parser.add_argument("--min-native-abi", type=int, default=1, help="Minimum required native ABI version (default: 1)")
    parser.add_argument("--base-app-version", default="1.7.6-sdl3", help="Base app version string")
    parser.add_argument("--description", default="", help="Human-readable patch description (<= 512 UTF-16 units)")
    parser.add_argument("--from", dest="from_ref", help="Base git ref for diff mode")
    parser.add_argument("--to", dest="to_ref", default="HEAD", help="Target git ref for diff mode (default: HEAD)")
    parser.add_argument("--files", nargs="+", help="Explicit list of relative file paths to package")
    parser.add_argument("--output", required=True, help="Output .teap file path")
    parser.add_argument(
        "--allow-native-diff",
        action="store_true",
        help="Allow building .teap even when src/ or android/ changed in git diff range",
    )
    args = parser.parse_args(argv)

    if bool(args.from_ref) == bool(args.files):
        sys.stderr.write("error: specify exactly one of --from <ref> or --files <path...>\n")
        return 1

    repo_root = os.path.abspath(args.root)
    git_source_ref = None
    if args.from_ref:
        rel_files = collect_git_diff_files(repo_root, args.from_ref, args.to_ref, args.allow_native_diff)
        git_source_ref = args.to_ref
    else:
        rel_files = args.files

    try:
        manifest = build_patch_archive(
            repo_root=repo_root,
            rel_files=rel_files,
            patch_id=args.patch_id,
            patch_version=args.patch_version,
            min_native_abi=args.min_native_abi,
            base_app_version=args.base_app_version,
            description=args.description,
            output_path=args.output,
            git_source_ref=git_source_ref,
        )
    except Exception as exc:
        sys.stderr.write(f"error: {exc}\n")
        return 1

    size_bytes = os.path.getsize(args.output)
    print(
        f"Built {args.output}: patch_id={manifest['patch_id']} v{manifest['patch_version']} "
        f"files={len(manifest['sha256'])} size={size_bytes} bytes"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
