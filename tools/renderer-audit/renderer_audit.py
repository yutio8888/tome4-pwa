#!/usr/bin/env python3
"""Generate deterministic Renderer migration audit manifests.

The audit deliberately uses only the Python standard library.  It is not a
GLSL compiler; it records a comment-aware lexical baseline that later parser,
compiler, visual, and ABI tests can refine without losing sight of the source
corpus that was actually inspected.
"""

from __future__ import annotations

import argparse
import collections
import difflib
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path, PurePosixPath
from typing import Iterable, Sequence


SCHEMA_VERSION = 1
TOOL_VERSION = "0.2.0"

SHADER_SUFFIXES = {".frag", ".vert"}
SOURCE_SUFFIXES = {".c", ".cc", ".cpp", ".h", ".m", ".mm"}

THIRD_PARTY_SOURCE_DIRS = {
    "bzip2",
    "discord-rpc",
    "expat",
    "fov",
    "libtcod_import",
    "lpeg",
    "lua",
    "luabitop",
    "luajit2",
    "luamd5",
    "luaprofiler",
    "luasocket",
    "lxp",
    "lzlib",
    "physfs",
    "utf8proc",
    "wfc",
    "zlib",
}

GENERATED_GL_FILES = {
    PurePosixPath("src/glew.c"),
    PurePosixPath("src/glew.h"),
    PurePosixPath("src/glxew.h"),
    PurePosixPath("src/wglew.h"),
}

RENDERER_REGISTRATION_FILES = {
    PurePosixPath("src/core_lua.c"),
    PurePosixPath("src/display_sdl.c"),
    PurePosixPath("src/map.c"),
    PurePosixPath("src/noise.c"),
    PurePosixPath("src/particles.c"),
    PurePosixPath("src/shaders.c"),
    PurePosixPath("src/wait.c"),
    PurePosixPath("src/web.c"),
}

UNIFORM_RE = re.compile(
    r"\buniform\s+(?:(?:lowp|mediump|highp)\s+)?"
    r"(?P<type>[A-Za-z_]\w*)\s+(?P<declarations>[^;]+);",
    re.MULTILINE,
)
UNIFORM_NAME_RE = re.compile(
    r"^\s*(?P<name>[A-Za-z_]\w*)"
    r"(?:\s*\[\s*(?P<array>[^\]]*)\s*\])?"
)
EXTENSION_RE = re.compile(
    r"^\s*#\s*extension\s+(?P<name>[^\s:]+)\s*:\s*(?P<mode>\w+)",
    re.MULTILINE,
)
VERSION_RE = re.compile(r"^\s*#\s*version\s+([^\r\n]+)", re.MULTILINE)

SHADER_FEATURE_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("gl_FragColor", re.compile(r"\bgl_FragColor\b")),
    ("gl_FragCoord", re.compile(r"\bgl_FragCoord\b")),
    ("gl_FragDepth", re.compile(r"\bgl_FragDepth\b")),
    ("gl_TexCoord", re.compile(r"\bgl_TexCoord\b")),
    ("gl_MultiTexCoord", re.compile(r"\bgl_MultiTexCoord\d*\b")),
    ("gl_Color", re.compile(r"\bgl_Color\b")),
    ("gl_FrontColor", re.compile(r"\bgl_FrontColor\b")),
    ("gl_BackColor", re.compile(r"\bgl_BackColor\b")),
    ("gl_Vertex", re.compile(r"\bgl_Vertex\b")),
    ("gl_Normal", re.compile(r"\bgl_Normal\b")),
    ("gl_NormalMatrix", re.compile(r"\bgl_NormalMatrix\b")),
    (
        "gl_ModelViewProjectionMatrix",
        re.compile(r"\bgl_ModelViewProjectionMatrix\b"),
    ),
    ("texture2D", re.compile(r"\btexture2D\s*\(")),
    ("texture3D", re.compile(r"\btexture3D\s*\(")),
    ("modern_texture", re.compile(r"\btexture\s*\(")),
    ("varying", re.compile(r"\bvarying\b")),
    ("attribute", re.compile(r"\battribute\b")),
    ("discard", re.compile(r"\bdiscard\b")),
    (
        "derivatives",
        re.compile(r"\b(?:dFdx|dFdy|fwidth|dFdxFine|dFdyFine)\s*\("),
    ),
    (
        "integer_types",
        re.compile(r"\b(?:int|uint|ivec[234]|uvec[234])\b"),
    ),
    (
        "bitwise_operators",
        re.compile(r"(?:<<|>>|(?<![&])&(?![&])|(?<![|])\|(?![|])|\^|~)"),
    ),
)

GL_CALL_RE = re.compile(
    r"\b(?P<symbol>(?:gl|glu|glX|wgl)[A-Z][A-Za-z0-9_]*)\s*\("
)
TGL_CALL_RE = re.compile(r"\b(?P<symbol>(?:t|tf)gl[A-Z][A-Za-z0-9_]*)\s*\(")
GL_CONSTANT_RE = re.compile(r"\b(?P<symbol>GL_[A-Z0-9_]+)\b")
GL_TYPE_RE = re.compile(
    r"\b(?P<symbol>"
    r"GL(?:boolean|byte|ubyte|short|ushort|int|uint|sizei|enum|bitfield|"
    r"float|clampf|double|clampd|void|char|charARB|handleARB|half|fixed|"
    r"intptr|sizeiptr|int64|uint64|sync)"
    r")\b"
)
GL_USERDATA_RE = re.compile(r"(?P<symbol>gl\{[A-Za-z0-9_]+\})")
LUA_REGISTRATION_RE = re.compile(
    r"\{\s*\"(?P<lua_name>[^\"]+)\"\s*,\s*"
    r"(?P<c_symbol>[A-Za-z_]\w*)\s*\}"
)


class AuditError(RuntimeError):
    """Raised for a malformed repository or audit invocation."""


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_text(path: Path) -> tuple[bytes, str]:
    raw = path.read_bytes()
    return raw, raw.decode("utf-8", errors="replace")


def strip_c_style_comments(text: str) -> str:
    """Remove // and /* */ comments while preserving newlines and strings."""

    result: list[str] = []
    index = 0
    state = "normal"
    quote = ""

    while index < len(text):
        char = text[index]
        next_char = text[index + 1] if index + 1 < len(text) else ""

        if state == "normal":
            if char == "/" and next_char == "/":
                result.extend((" ", " "))
                index += 2
                state = "line_comment"
                continue
            if char == "/" and next_char == "*":
                result.extend((" ", " "))
                index += 2
                state = "block_comment"
                continue
            if char in {'"', "'"}:
                quote = char
                state = "string"
            result.append(char)
            index += 1
            continue

        if state == "line_comment":
            if char in "\r\n":
                result.append(char)
                state = "normal"
            else:
                result.append(" ")
            index += 1
            continue

        if state == "block_comment":
            if char == "*" and next_char == "/":
                result.extend((" ", " "))
                index += 2
                state = "normal"
            else:
                result.append(char if char in "\r\n" else " ")
                index += 1
            continue

        # String/character literal. Preserve it so braces and line accounting
        # stay stable, but never treat comment markers inside it as comments.
        result.append(char)
        index += 1
        if char == "\\" and index < len(text):
            result.append(text[index])
            index += 1
        elif char == quote:
            state = "normal"

    return "".join(result)


def line_number(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def occurrences_by_symbol(
    pattern: re.Pattern[str], text: str
) -> dict[str, list[int]]:
    found: dict[str, set[int]] = collections.defaultdict(set)
    for match in pattern.finditer(text):
        found[match.group("symbol")].add(line_number(text, match.start()))
    return {symbol: sorted(lines) for symbol, lines in sorted(found.items())}


def git_index_paths(repo_root: Path, include_untracked: bool) -> list[PurePosixPath]:
    arguments = ["git", "ls-files", "-z", "--cached"]
    if include_untracked:
        arguments.extend(("--others", "--exclude-standard"))
    process = subprocess.run(
        arguments,
        cwd=repo_root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if process.returncode != 0:
        raise AuditError(
            "git ls-files failed: "
            + process.stderr.decode("utf-8", errors="replace").strip()
        )

    # A merge can list the base, ours and theirs separately. The audit
    # reads the working tree, so each source must be counted exactly once.
    paths: set[PurePosixPath] = set()
    for item in process.stdout.split(b"\0"):
        if not item:
            continue
        relative = PurePosixPath(item.decode("utf-8", errors="surrogateescape"))
        if relative.is_absolute() or ".." in relative.parts:
            raise AuditError(f"unsafe repository path: {relative}")
        paths.add(relative)
    return sorted(paths, key=str)


def git_tracked_paths(repo_root: Path) -> list[PurePosixPath]:
    return git_index_paths(repo_root, include_untracked=False)


def git_candidate_paths(repo_root: Path) -> list[PurePosixPath]:
    """Return tracked and non-ignored untracked paths for source linting."""

    return git_index_paths(repo_root, include_untracked=True)


def is_shader_path(path: PurePosixPath) -> bool:
    if path.suffix not in SHADER_SUFFIXES:
        return False
    parts = path.parts
    return any(parts[index : index + 3] == ("data", "gfx", "shaders") for index in range(len(parts) - 2))


def classify_content(path: PurePosixPath) -> str:
    if path.parts[:2] == ("game", "dlcs"):
        return "official_dlc"
    if path.parts[:2] == ("game", "addons"):
        return "addon"
    if path.parts and path.parts[0] == "game":
        return "core"
    return "other"


def present_shader_paths(repo_root: Path) -> set[PurePosixPath]:
    game_root = repo_root / "game"
    if not game_root.is_dir():
        return set()

    paths: set[PurePosixPath] = set()
    for candidate in game_root.rglob("*"):
        if not candidate.is_file() or candidate.suffix not in SHADER_SUFFIXES:
            continue
        relative = PurePosixPath(candidate.relative_to(repo_root).as_posix())
        if is_shader_path(relative):
            paths.add(relative)
    return paths


def collect_shader_paths(
    repo_root: Path,
    tracked: set[PurePosixPath],
    scope: str,
) -> list[PurePosixPath]:
    tracked_core = {
        path
        for path in tracked
        if is_shader_path(path) and classify_content(path) == "core"
    }
    if scope == "tracked-core":
        return sorted(tracked_core, key=str)

    present = present_shader_paths(repo_root)
    if scope == "release-present":
        selected = {
            path
            for path in present
            if classify_content(path) in {"core", "official_dlc"}
        }
    elif scope == "all-present":
        selected = present
    else:
        raise AuditError(f"unsupported scope: {scope}")
    return sorted(selected, key=str)


def split_declarations(declarations: str) -> list[str]:
    """Split simple GLSL declarators without splitting array expressions."""

    values: list[str] = []
    start = 0
    depth = 0
    for index, char in enumerate(declarations):
        if char in "([":
            depth += 1
        elif char in ")]":
            depth = max(0, depth - 1)
        elif char == "," and depth == 0:
            values.append(declarations[start:index])
            start = index + 1
    values.append(declarations[start:])
    return values


def parse_uniforms(source: str) -> list[dict[str, object]]:
    uniforms: list[dict[str, object]] = []
    for match in UNIFORM_RE.finditer(source):
        uniform_type = match.group("type")
        for declaration in split_declarations(match.group("declarations")):
            name_match = UNIFORM_NAME_RE.match(declaration)
            if not name_match:
                continue
            array_expression = name_match.group("array")
            uniforms.append(
                {
                    "array": array_expression.strip()
                    if array_expression is not None
                    else None,
                    "line": line_number(source, match.start()),
                    "name": name_match.group("name"),
                    "type": uniform_type,
                }
            )
    # Regex traversal and declarator splitting already follow source order.
    # Preserve it: the manifest should describe the author-visible order when
    # several declarations share a line, not silently alphabetize them.
    return uniforms


def analyze_descriptor(repo_root: Path, source_path: PurePosixPath) -> dict[str, object] | None:
    descriptor_path = source_path.with_suffix(".lua")
    absolute = repo_root / descriptor_path
    if not absolute.is_file():
        return None
    raw, text = read_text(absolute)
    stage_references: dict[str, list[str]] = {}
    for stage in ("frag", "vert"):
        values = sorted(
            set(
                re.findall(
                    rf"\b{stage}\s*=\s*[\"']([^\"']+)[\"']",
                    text,
                )
            )
        )
        if values:
            stage_references[stage] = values
    return {
        "path": descriptor_path.as_posix(),
        "sha256": sha256_bytes(raw),
        "stage_references": stage_references,
    }


def analyze_shader(
    repo_root: Path,
    path: PurePosixPath,
    tracked: set[PurePosixPath],
) -> dict[str, object]:
    raw, text = read_text(repo_root / path)
    source = strip_c_style_comments(text)

    features = [
        name for name, pattern in SHADER_FEATURE_PATTERNS if pattern.search(source)
    ]
    extensions = [
        {"line": line_number(source, match.start()), **match.groupdict()}
        for match in EXTENSION_RE.finditer(source)
    ]
    texcoord_indices = sorted(
        {int(value) for value in re.findall(r"\bgl_TexCoord\s*\[\s*(\d+)\s*\]", source)}
    )
    fragcolor_components = sorted(
        set(re.findall(r"\bgl_FragColor\s*\.\s*([rgbaxyzw]{1,4})", source))
    )

    return {
        "descriptor": analyze_descriptor(repo_root, path),
        "extensions": extensions,
        "features": features,
        "fragcolor_component_writes": fragcolor_components,
        "line_count": len(text.splitlines()),
        "path": path.as_posix(),
        "scope": classify_content(path),
        "sha256": sha256_bytes(raw),
        "size_bytes": len(raw),
        "stage": path.suffix[1:],
        "tracked": path in tracked,
        "uniforms": parse_uniforms(source),
        "versions": [value.strip() for value in VERSION_RE.findall(source)],
        "gl_texcoord_indices": texcoord_indices,
    }


def summarize_shaders(shaders: Sequence[dict[str, object]]) -> dict[str, object]:
    stage_counts: collections.Counter[str] = collections.Counter()
    scope_counts: collections.Counter[str] = collections.Counter()
    feature_counts: collections.Counter[str] = collections.Counter()
    uniform_counts: collections.Counter[str] = collections.Counter()
    extension_counts: collections.Counter[str] = collections.Counter()

    for shader in shaders:
        stage_counts[str(shader["stage"])] += 1
        scope_counts[str(shader["scope"])] += 1
        feature_counts.update(str(value) for value in shader["features"])
        uniform_counts.update(str(value["type"]) for value in shader["uniforms"])
        extension_counts.update(str(value["name"]) for value in shader["extensions"])

    return {
        "extensions_file_mentions": dict(sorted(extension_counts.items())),
        "feature_file_counts": dict(sorted(feature_counts.items())),
        "files_by_scope": dict(sorted(scope_counts.items())),
        "files_by_stage": dict(sorted(stage_counts.items())),
        "files_total": len(shaders),
        "uniform_declarations_by_type": dict(sorted(uniform_counts.items())),
        "uniform_declarations_total": sum(uniform_counts.values()),
    }


def classify_source(path: PurePosixPath) -> str:
    if path in GENERATED_GL_FILES:
        return "generated_gl_loader"
    if path.parts[:4] == ("src", "renderer", "backend", "opengl"):
        return "backend_opengl"
    if path.parts[:4] == ("src", "renderer", "backend", "sdl_gpu"):
        return "backend_sdl_gpu"
    if len(path.parts) > 1 and path.parts[0] == "src" and path.parts[1] in THIRD_PARTY_SOURCE_DIRS:
        return "third_party"
    return "engine"


def audit_native_api(
    repo_root: Path, tracked: Iterable[PurePosixPath]
) -> dict[str, object]:
    files: list[dict[str, object]] = []
    category_counts: dict[str, collections.Counter[str]] = collections.defaultdict(
        collections.Counter
    )
    header_type_leaks: list[dict[str, object]] = []

    for path in sorted(tracked, key=str):
        if not path.parts or path.parts[0] != "src" or path.suffix not in SOURCE_SUFFIXES:
            continue
        absolute = repo_root / path
        if not absolute.is_file():
            continue
        _, text = read_text(absolute)
        source = strip_c_style_comments(text)
        category = classify_source(path)
        calls = occurrences_by_symbol(GL_CALL_RE, source)
        wrappers = occurrences_by_symbol(TGL_CALL_RE, source)
        native_types = occurrences_by_symbol(GL_TYPE_RE, source)
        constants = occurrences_by_symbol(GL_CONSTANT_RE, source)
        userdata_tags = occurrences_by_symbol(GL_USERDATA_RE, source)

        if not any((calls, wrappers, native_types, constants, userdata_tags)):
            continue

        counts = {
            "direct_calls": sum(len(lines) for lines in calls.values()),
            "native_constants": sum(len(lines) for lines in constants.values()),
            "native_types": sum(len(lines) for lines in native_types.values()),
            "tgl_wrapper_calls": sum(len(lines) for lines in wrappers.values()),
            "userdata_tags": sum(len(lines) for lines in userdata_tags.values()),
        }
        category_counts[category].update(counts)
        category_counts[category]["files"] += 1
        entry = {
            "category": category,
            "counts": counts,
            "direct_calls": calls,
            "native_constants": constants,
            "native_types": native_types,
            "path": path.as_posix(),
            "tgl_wrapper_calls": wrappers,
            "userdata_tags": userdata_tags,
        }
        files.append(entry)
        if category == "engine" and path.suffix == ".h" and native_types:
            header_type_leaks.append(
                {"native_types": native_types, "path": path.as_posix()}
            )

    migration_candidates = [
        entry["path"]
        for entry in files
        if entry["category"] == "engine"
        and (
            entry["counts"]["direct_calls"]
            or entry["counts"]["tgl_wrapper_calls"]
            or entry["counts"]["native_types"]
        )
    ]
    return {
        "files": files,
        "header_native_type_leaks": header_type_leaks,
        "migration_candidate_files": migration_candidates,
        "summary_by_category": {
            category: dict(sorted(counts.items()))
            for category, counts in sorted(category_counts.items())
        },
    }


def audit_lua_registrations(
    repo_root: Path, tracked: set[PurePosixPath]
) -> dict[str, object]:
    registrations: list[dict[str, object]] = []
    for path in sorted(RENDERER_REGISTRATION_FILES, key=str):
        if path not in tracked or not (repo_root / path).is_file():
            continue
        _, text = read_text(repo_root / path)
        source = strip_c_style_comments(text)
        for match in LUA_REGISTRATION_RE.finditer(source):
            registrations.append(
                {
                    "c_symbol": match.group("c_symbol"),
                    "line": line_number(source, match.start()),
                    "lua_name": match.group("lua_name"),
                    "path": path.as_posix(),
                }
            )
    return {
        "files_scanned": [
            path.as_posix()
            for path in sorted(RENDERER_REGISTRATION_FILES, key=str)
            if path in tracked
        ],
        "registrations": registrations,
        "registrations_total": len(registrations),
    }


def build_report(repo_root: Path, scope: str) -> dict[str, object]:
    repo_root = repo_root.resolve()
    if not (repo_root / ".git").exists():
        raise AuditError(f"not a git worktree: {repo_root}")

    tracked_paths = git_tracked_paths(repo_root)
    tracked_set = set(tracked_paths)
    candidate_paths = git_candidate_paths(repo_root)
    candidate_set = set(candidate_paths)
    shader_paths = collect_shader_paths(repo_root, tracked_set, scope)
    shaders = [
        analyze_shader(repo_root, path, tracked_set) for path in shader_paths
    ]

    return {
        "audit": {
            "schema_version": SCHEMA_VERSION,
            "scope": scope,
            "tool": "renderer-audit",
            "tool_version": TOOL_VERSION,
        },
        "lua_renderer_api": audit_lua_registrations(repo_root, candidate_set),
        "native_api": audit_native_api(repo_root, candidate_paths),
        "shader_corpus": {
            "files": shaders,
            "summary": summarize_shaders(shaders),
        },
    }


def canonical_json(report: dict[str, object]) -> str:
    return json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


def print_summary(report: dict[str, object]) -> None:
    shader_summary = report["shader_corpus"]["summary"]
    native_summary = report["native_api"]["summary_by_category"].get("engine", {})
    print(
        "renderer audit: "
        f"{shader_summary['files_total']} shaders "
        f"{shader_summary['files_by_stage']}; "
        f"engine native-call sites={native_summary.get('direct_calls', 0)}, "
        f"wrapper-call sites={native_summary.get('tgl_wrapper_calls', 0)}, "
        f"header leaks={len(report['native_api']['header_native_type_leaks'])}"
    )


def write_report(report: dict[str, object], output: str) -> None:
    rendered = canonical_json(report)
    if output == "-":
        sys.stdout.write(rendered)
        return
    target = Path(output)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(rendered, encoding="utf-8")
    print_summary(report)
    print(f"wrote {target}")


def check_report(report: dict[str, object], baseline: Path) -> int:
    if not baseline.is_file():
        print(f"missing baseline: {baseline}", file=sys.stderr)
        return 2
    expected = baseline.read_text(encoding="utf-8")
    actual = canonical_json(report)
    if expected == actual:
        print_summary(report)
        print(f"baseline matches: {baseline}")
        return 0

    diff = difflib.unified_diff(
        expected.splitlines(keepends=True),
        actual.splitlines(keepends=True),
        fromfile=str(baseline),
        tofile="generated renderer audit",
    )
    sys.stderr.writelines(diff)
    return 1


def default_repo_root() -> Path:
    return Path(__file__).resolve().parents[2]


def create_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=default_repo_root(),
        help="repository worktree root (default: inferred from this script)",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    for name in ("generate", "check", "summary"):
        command = subparsers.add_parser(name)
        command.add_argument(
            "--scope",
            choices=("tracked-core", "release-present", "all-present"),
            default="tracked-core",
            help="shader content scope; native/Lua audits always use tracked source",
        )
        if name == "generate":
            command.add_argument("--output", default="-")
        elif name == "check":
            command.add_argument("--baseline", type=Path, required=True)
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = create_parser().parse_args(argv)
    try:
        report = build_report(args.repo_root, args.scope)
    except (AuditError, OSError) as error:
        print(f"renderer-audit: {error}", file=sys.stderr)
        return 2

    if args.command == "generate":
        write_report(report, args.output)
        return 0
    if args.command == "check":
        return check_report(report, args.baseline)
    print_summary(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
