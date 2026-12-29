#!/usr/bin/env python3
"""Pack ToME4 bootstrap/ and game/ into Android .pak archives.

Modes:
  - full (default): all code + media in an uncompressed (ZIP_STORED) ZIP32
    te4-assets.pak for zero-extraction mounting via AAsset_openFileDescriptor64.
  - media: heavy static media assets (.png, .ogg, .ttf, .fon, .ico, .pak, plus
    --include-addon .teaa) in an uncompressed (ZIP_STORED) ZIP32 te4-assets.pak.
  - code: all non-media script/shader/text/map files (.lua, .frag, .vert,
    .glsl, .txt, .tmx, .chat, .js, etc.) in a compressed (ZIP_DEFLATED) ZIP32
    te4-code.pak bundled directly inside the Thin APK.
"""

import argparse
import fnmatch
import os
import sys
import tempfile
import zipfile
from pathlib import Path

EXCLUDED_DIRS = {
    ".git",
    ".svn",
    ".hg",
    "__pycache__",
    ".idea",
    ".vscode",
    ".gradle",
}

EXCLUDED_REL_PREFIXES = (
    "game/thirdparty/cef3",
)

EXCLUDED_FILE_PATTERNS = (
    ".DS_Store",
    "Thumbs.db",
    "*.bak",
    "*.orig",
    "*.swp",
    "*.swo",
    "*.tmp",
    "*~",
    "*.pyc",
    "*.pyo",
)

FIXED_ZIP_TIME = (2025, 1, 1, 0, 0, 0)
COPY_CHUNK = 1024 * 1024
ZIP32_MAX_ENTRIES = 0xFFFF
ZIP32_MAX_SIZE = 0xFFFFFFFF

PACK_MODES = ("full", "code", "media")

MEDIA_EXTENSIONS = frozenset({
    ".png",
    ".ogg",
    ".ttf",
    ".fon",
    ".ico",
    ".pak",
    ".teaa",
    ".teae",
    ".team",
    ".mp3",
    ".wav",
    ".flac",
    ".jpg",
    ".jpeg",
    ".webp",
    ".bmp",
    ".otf",
    ".woff",
    ".woff2",
})

# Matches fixed 4096-byte path buffers in src/physfs/platform/android_apk_pak.c
# (including APK_PAK_enumerateFiles trailing '/' + NUL, and the mount prefix
# "/__te4_apk_pak__/" when callers build PATH_MAX strings).
PAK_PATH_BUF_SIZE = 4096
PAK_MOUNT_PREFIX = "/__te4_apk_pak__/"
ADDON_ARCHIVE_PREFIX = "game/addons/"
MAX_ARCHIVE_PATH_BYTES = PAK_PATH_BUF_SIZE - len(PAK_MOUNT_PREFIX.encode("utf-8")) - 2
MAX_ADDON_FILENAME_BYTES = MAX_ARCHIVE_PATH_BYTES - len(ADDON_ARCHIVE_PREFIX.encode("utf-8"))


def validate_archive_path(arc_path: str) -> str:
    """Validate normalized archive entry path (no trailing slash).

    Matches the C reader contract in src/physfs/platform/android_apk_pak.c.
    """
    if not arc_path:
        raise ValueError("Empty archive entry path")
    if arc_path.startswith("/") or arc_path.endswith("/"):
        raise ValueError(f"Leading or trailing slash not allowed: {arc_path!r}")
    for ch in arc_path:
        if ord(ch) < 0x20 or ch == "\\":
            raise ValueError(f"Illegal character in archive path: {arc_path!r}")
    for seg in arc_path.split("/"):
        if seg in ("", ".", ".."):
            raise ValueError(f"Illegal path segment {seg!r} in archive path: {arc_path!r}")
    utf8_len = len(arc_path.encode("utf-8"))
    if utf8_len > MAX_ARCHIVE_PATH_BYTES:
        raise ValueError(
            f"Archive path exceeds UTF-8 byte limit ({MAX_ARCHIVE_PATH_BYTES}): "
            f"{utf8_len} bytes"
        )
    return arc_path


def validate_addon_filename(name: str) -> str:
    """Validate a single filename for --addon-name."""
    if not name or name in (".", ".."):
        raise ValueError(f"Invalid addon filename: {name!r}")
    if "/" in name or "\\" in name:
        raise ValueError(f"Addon filename must not contain path separators: {name!r}")
    for ch in name:
        if ord(ch) < 0x20:
            raise ValueError(f"Illegal control character in addon filename: {name!r}")
    utf8_len = len(name.encode("utf-8"))
    if utf8_len > MAX_ADDON_FILENAME_BYTES:
        raise ValueError(
            f"Addon filename exceeds UTF-8 byte limit ({MAX_ADDON_FILENAME_BYTES}): "
            f"{utf8_len} bytes"
        )
    return name


def is_excluded_rel(rel_posix: str) -> bool:
    for prefix in EXCLUDED_REL_PREFIXES:
        if rel_posix == prefix or rel_posix.startswith(prefix + "/"):
            return True
    return False


def is_excluded_file(name: str) -> bool:
    for pat in EXCLUDED_FILE_PATTERNS:
        if fnmatch.fnmatch(name, pat):
            return True
    return False


def is_media_file(name: str) -> bool:
    return Path(name).suffix.lower() in MEDIA_EXTENSIONS


def should_include_file(name: str, mode: str) -> bool:
    if mode == "full":
        return True
    if mode == "media":
        return is_media_file(name)
    if mode == "code":
        return not is_media_file(name)
    raise ValueError(f"Unsupported pack mode: {mode!r}")


def _on_walk_error(exc: OSError) -> None:
    raise exc


def write_dir_entry(zf: zipfile.ZipFile, arc_dir: str) -> None:
    validate_archive_path(arc_dir)
    zi = zipfile.ZipInfo(arc_dir + "/", date_time=FIXED_ZIP_TIME)
    zi.compress_type = zipfile.ZIP_STORED
    zi.external_attr = (0o40755 << 16) | 0x10
    zf.writestr(zi, b"")


def write_file_entry(
    zf: zipfile.ZipFile,
    src_path: Path,
    arc_name: str,
    compress_type: int = zipfile.ZIP_STORED,
) -> int:
    validate_archive_path(arc_name)
    st = os.lstat(src_path)
    if os.path.islink(src_path):
        raise ValueError(f"Symlink not supported: {src_path}")
    if st.st_size >= ZIP32_MAX_SIZE:
        raise ValueError(
            f"File exceeds ZIP32 single-file size limit ({ZIP32_MAX_SIZE}): "
            f"{src_path} ({st.st_size} bytes)"
        )
    zi = zipfile.ZipInfo(arc_name, date_time=FIXED_ZIP_TIME)
    zi.compress_type = compress_type
    zi.external_attr = 0o100644 << 16
    total = 0
    with src_path.open("rb") as fsrc, zf.open(zi, "w", force_zip64=False) as fdst:
        while True:
            buf = fsrc.read(COPY_CHUNK)
            if not buf:
                break
            total += len(buf)
            if total >= ZIP32_MAX_SIZE:
                raise ValueError(
                    f"File grew past ZIP32 size limit while reading: {src_path}"
                )
            fdst.write(buf)
    if zi.header_offset >= ZIP32_MAX_SIZE:
        raise ValueError(f"ZIP32 header offset overflow for {arc_name}: {zi.header_offset}")
    return total


def resolve_addon_arcname(addon_path: Path, explicit_name: str | None) -> str:
    if explicit_name is not None:
        name = validate_addon_filename(explicit_name)
    elif addon_path.name.startswith("tome-chn-mod") and addon_path.name.endswith(".teaa"):
        name = "tome-chn-mod.teaa"
    else:
        name = validate_addon_filename(addon_path.name)
    return validate_archive_path(f"game/addons/{name}")


def pack_assets(
    root: Path,
    output: Path,
    addons: list[tuple[Path, str | None]],
    mode: str = "full",
) -> None:
    if mode not in PACK_MODES:
        raise ValueError(f"Unsupported pack mode {mode!r}; expected one of {PACK_MODES}")
    if mode == "code" and addons:
        raise ValueError("--include-addon cannot be used with --mode code")

    bootstrap_dir = root / "bootstrap"
    game_dir = root / "game"
    if os.path.islink(bootstrap_dir) or not bootstrap_dir.is_dir():
        raise FileNotFoundError(f"Missing bootstrap directory: {bootstrap_dir}")
    if os.path.islink(game_dir) or not game_dir.is_dir():
        raise FileNotFoundError(f"Missing game directory: {game_dir}")

    compress_type = zipfile.ZIP_DEFLATED if mode == "code" else zipfile.ZIP_STORED
    compress_label = "ZIP_DEFLATED" if compress_type == zipfile.ZIP_DEFLATED else "ZIP_STORED"

    entries_dirs: list[str] = []
    entries_files: dict[str, Path] = {}
    seen_names: set[str] = set()
    estimated_payload = 0

    def register_dir(arc_dir: str) -> None:
        validate_archive_path(arc_dir)
        if arc_dir in seen_names:
            raise ValueError(f"Duplicate or conflicting archive entry: {arc_dir!r}")
        seen_names.add(arc_dir)
        entries_dirs.append(arc_dir)

    def ensure_parent_dirs(arc_file: str) -> None:
        parts = arc_file.split("/")[:-1]
        cur = ""
        for part in parts:
            cur = f"{cur}/{part}" if cur else part
            if cur in entries_files:
                raise ValueError(f"Conflicting file/dir entry at {cur!r}")
            if cur not in seen_names:
                register_dir(cur)

    def register_file(arc_file: str, src: Path) -> None:
        nonlocal estimated_payload
        validate_archive_path(arc_file)
        if mode != "full":
            ensure_parent_dirs(arc_file)
        if arc_file in seen_names:
            raise ValueError(f"Duplicate or conflicting archive entry: {arc_file!r}")
        if os.path.islink(src):
            raise ValueError(f"Symlink not supported: {src}")
        st = os.lstat(src)
        if st.st_size >= ZIP32_MAX_SIZE:
            raise ValueError(
                f"File exceeds ZIP32 single-file size limit ({ZIP32_MAX_SIZE}): "
                f"{src} ({st.st_size} bytes)"
            )
        estimated_payload += st.st_size + 30 + len(arc_file.encode("utf-8"))
        if compress_type == zipfile.ZIP_STORED and estimated_payload >= ZIP32_MAX_SIZE:
            raise ValueError(
                f"Archive payload exceeds ZIP32 offset limit ({ZIP32_MAX_SIZE})"
            )
        seen_names.add(arc_file)
        entries_files[arc_file] = src

    for top in ("bootstrap", "game"):
        top_path = root / top
        if mode == "full":
            register_dir(top)
        for dirpath, dirnames, filenames in os.walk(
            top_path, followlinks=False, onerror=_on_walk_error
        ):
            rel_dir = Path(dirpath).relative_to(root).as_posix()
            kept_dirs = []
            for d in sorted(dirnames):
                if d in EXCLUDED_DIRS:
                    continue
                child_rel = f"{rel_dir}/{d}"
                if is_excluded_rel(child_rel):
                    continue
                child_path = os.path.join(dirpath, d)
                if os.path.islink(child_path):
                    raise ValueError(f"Symlink not supported: {child_path}")
                kept_dirs.append(d)
                if mode == "full":
                    register_dir(child_rel)
            dirnames[:] = kept_dirs

            for fn in sorted(filenames):
                if is_excluded_file(fn):
                    continue
                full = Path(dirpath) / fn
                rel_file = f"{rel_dir}/{fn}"
                if is_excluded_rel(rel_file):
                    continue
                if os.path.islink(full):
                    raise ValueError(f"Symlink not supported: {full}")
                if not should_include_file(fn, mode):
                    continue
                register_file(rel_file, full)

    for addon_path, explicit_name in addons:
        if os.path.islink(addon_path):
            raise ValueError(f"Addon symlink not supported: {addon_path}")
        if not addon_path.is_file():
            raise FileNotFoundError(f"Missing addon file: {addon_path}")
        if "game/addons" not in seen_names:
            ensure_parent_dirs("game/addons/placeholder")
        elif "game/addons" in entries_files:
            raise ValueError("Conflicting file entry at 'game/addons'")
        arc_name = resolve_addon_arcname(addon_path, explicit_name)
        register_file(arc_name, addon_path)

    total_entries = len(entries_dirs) + len(entries_files)
    if total_entries == 0:
        raise ValueError(f"No files matched pack mode {mode!r}")
    if total_entries >= ZIP32_MAX_ENTRIES:
        raise ValueError(
            f"Total archive entries ({total_entries}) reaches/exceeds ZIP32 limit ({ZIP32_MAX_ENTRIES})"
        )

    output.parent.mkdir(parents=True, exist_ok=True)
    tmp_path: Path | None = None
    total_bytes = 0
    try:
        with tempfile.NamedTemporaryFile(
            dir=output.parent,
            prefix=f".{output.name}.",
            suffix=".tmp",
            delete=False,
        ) as tf:
            tmp_path = Path(tf.name)

        zip_kwargs = {"compression": compress_type, "allowZip64": False}
        if compress_type == zipfile.ZIP_DEFLATED:
            zip_kwargs["compresslevel"] = 6

        with zipfile.ZipFile(tmp_path, "w", **zip_kwargs) as zf:
            for d in sorted(entries_dirs):
                write_dir_entry(zf, d)
            for arc_name in sorted(entries_files):
                total_bytes += write_file_entry(
                    zf, entries_files[arc_name], arc_name, compress_type=compress_type
                )

        pak_size = tmp_path.stat().st_size
        if pak_size >= ZIP32_MAX_SIZE:
            raise ValueError(
                f"Output archive exceeds ZIP32 size limit ({ZIP32_MAX_SIZE}): {pak_size} bytes"
            )
        os.replace(tmp_path, output)
        tmp_path = None
    except BaseException:
        if tmp_path is not None and tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass
        raise

    print(
        f"[pack-android-assets] wrote {output} "
        f"(mode={mode}, {pak_size} bytes, {len(entries_dirs)} dirs, {len(entries_files)} files, "
        f"{total_entries} total entries, {total_bytes} payload bytes, {compress_label} ZIP32)"
    )


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Pack ToME4 Android assets into ZIP32 .pak (full, code, or media mode)"
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repository root containing bootstrap/ and game/",
    )
    parser.add_argument(
        "--output",
        type=Path,
        required=True,
        help="Output .pak path (e.g. android/app/build/generated/te4-assets/te4-assets.pak)",
    )
    parser.add_argument(
        "--mode",
        choices=PACK_MODES,
        default="full",
        help="Packing mode: full (STORED code+media), media (STORED media-only), or code (DEFLATED scripts/shaders/text)",
    )
    parser.add_argument(
        "--include-addon",
        action="append",
        default=[],
        metavar="PATH",
        help="Optional addon .teaa to bundle into game/addons/ (tome-chn-mod*.teaa -> tome-chn-mod.teaa)",
    )
    parser.add_argument(
        "--addon-name",
        action="append",
        default=[],
        metavar="NAME",
        help="Optional explicit filename inside game/addons/ for the corresponding --include-addon",
    )
    args = parser.parse_args(argv)

    if len(args.addon_name) > len(args.include_addon):
        parser.error("--addon-name specified more times than --include-addon")
    if args.mode == "code" and any(p for p in args.include_addon):
        parser.error("--include-addon cannot be used with --mode code")

    addons: list[tuple[Path, str | None]] = []
    for idx, p_str in enumerate(args.include_addon):
        if not p_str:
            continue
        explicit = args.addon_name[idx] if idx < len(args.addon_name) else None
        # Do not resolve() addon_path here so symlinks are caught by islink().
        addons.append((Path(p_str), explicit))

    pack_assets(args.root, args.output, addons, mode=args.mode)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
