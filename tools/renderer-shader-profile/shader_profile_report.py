#!/usr/bin/env python3
"""Run the executable legacy-glsl-v1 normalizer over a scoped shader corpus."""

from __future__ import annotations

import argparse
import collections
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath
from typing import Sequence


SCHEMA_VERSION = 1
TOOL_VERSION = "0.1.0"
NORMALIZER_VERSION = 5
BINDING_LAYOUT_VERSION = 2
COORDINATE_SEMANTICS_VERSION = 2


class ReportError(RuntimeError):
    pass


def repo_root_from_script() -> Path:
    return Path(__file__).resolve().parents[2]


def load_audit_module(repo_root: Path):
    path = repo_root / "tools/renderer-audit/renderer_audit.py"
    spec = importlib.util.spec_from_file_location("te4_renderer_audit", path)
    if spec is None or spec.loader is None:
        raise ReportError(f"cannot load renderer audit module: {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def compile_probe(repo_root: Path, output: Path) -> None:
    compiler = os.environ.get("CC", "cc")
    command = [
        compiler,
        "-std=gnu11",
        "-Wall",
        "-Wextra",
        "-Werror",
        "-Isrc",
        "tools/renderer-shader-profile/shader_profile_probe.c",
        "src/renderer/shader.c",
        "src/renderer/shader_manifest.c",
        "src/renderer/shader_normalizer.c",
        "-o",
        str(output),
    ]
    process = subprocess.run(
        command,
        cwd=repo_root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if process.returncode != 0:
        raise ReportError(
            "normalizer probe compilation failed:\n" + process.stderr.strip()
        )


def corpus_paths(repo_root: Path, scope: str) -> tuple[list[PurePosixPath], str]:
    audit = load_audit_module(repo_root)
    tracked = set(audit.git_tracked_paths(repo_root))
    if scope in {"tracked-core", "release-present", "all-present"}:
        paths = audit.collect_shader_paths(repo_root, tracked, scope)
        provenance = {
            "tracked-core": "git-index:core",
            "release-present": "worktree-present:core+official-dlc",
            "all-present": "worktree-present:core+official-dlc+addons",
        }[scope]
        return paths, provenance
    if scope == "addon-sample":
        root = repo_root / "tests/renderer/shader-corpus/addon"
        paths = [
            PurePosixPath(path.relative_to(repo_root).as_posix())
            for path in root.rglob("*")
            if path.is_file() and path.suffix in {".frag", ".vert"}
        ]
        return sorted(paths, key=str), "git-index:test-addon-sample"
    raise ReportError(f"unsupported scope: {scope}")


def run_probe(probe: Path, repo_root: Path, path: PurePosixPath) -> dict[str, object]:
    stage = path.suffix[1:]
    process = subprocess.run(
        [str(probe), stage, str(repo_root / path)],
        cwd=repo_root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if process.returncode != 0:
        raise ReportError(
            f"normalizer probe failed for {path}: {process.stderr.strip()}"
        )
    try:
        result = json.loads(process.stdout)
    except json.JSONDecodeError as error:
        raise ReportError(f"invalid probe JSON for {path}: {error}") from error
    if not isinstance(result, dict):
        raise ReportError(f"invalid probe result for {path}")
    return result


def classify_scope(path: PurePosixPath, requested_scope: str) -> str:
    if requested_scope == "addon-sample":
        return "addon_sample"
    if path.parts[:2] == ("game", "dlcs"):
        return "official_dlc"
    if path.parts[:2] == ("game", "addons"):
        return "addon"
    return "core"


def summarize(files: Sequence[dict[str, object]]) -> dict[str, object]:
    statuses: collections.Counter[str] = collections.Counter()
    phases: collections.Counter[str] = collections.Counter()
    reasons: collections.Counter[str] = collections.Counter()
    stages: collections.Counter[str] = collections.Counter()
    scopes: collections.Counter[str] = collections.Counter()
    for entry in files:
        statuses[str(entry["result"]["status"])] += 1
        phases[str(entry["result"]["phase"])] += 1
        reasons[str(entry["result"]["code"])] += 1
        stages[str(entry["stage"])] += 1
        scopes[str(entry["content_scope"])] += 1
    return {
        "files_total": len(files),
        "files_by_content_scope": dict(sorted(scopes.items())),
        "files_by_stage": dict(sorted(stages.items())),
        "results_by_status": dict(sorted(statuses.items())),
        "results_by_phase": dict(sorted(phases.items())),
        "results_by_code": dict(sorted(reasons.items())),
    }


def build_report(repo_root: Path, scope: str, probe: Path) -> dict[str, object]:
    paths, provenance = corpus_paths(repo_root, scope)
    files: list[dict[str, object]] = []
    for path in paths:
        raw = (repo_root / path).read_bytes()
        files.append(
            {
                "content_scope": classify_scope(path, scope),
                "path": path.as_posix(),
                "sha256": hashlib.sha256(raw).hexdigest(),
                "size_bytes": len(raw),
                "stage": path.suffix[1:],
                "result": run_probe(probe, repo_root, path),
            }
        )
    return {
        "report": {
            "schema_version": SCHEMA_VERSION,
            "tool_version": TOOL_VERSION,
            "profile": "legacy-glsl-v1",
            "normalizer_version": NORMALIZER_VERSION,
            "binding_layout_version": BINDING_LAYOUT_VERSION,
            "coordinate_semantics_version": COORDINATE_SEMANTICS_VERSION,
            "scope": scope,
            "input_provenance": provenance,
            "compiler_validation": "pending-r12d",
        },
        "summary": summarize(files),
        "files": files,
    }


def canonical_json(report: dict[str, object]) -> str:
    return json.dumps(report, indent=2, sort_keys=True, ensure_ascii=False) + "\n"


def parser() -> argparse.ArgumentParser:
    value = argparse.ArgumentParser(description=__doc__)
    value.add_argument("--repo-root", type=Path, default=repo_root_from_script())
    subparsers = value.add_subparsers(dest="command", required=True)
    for name in ("generate", "check", "summary"):
        command = subparsers.add_parser(name)
        command.add_argument(
            "--scope",
            choices=("tracked-core", "release-present", "all-present", "addon-sample"),
            required=True,
        )
        command.add_argument("--probe", type=Path)
        if name == "generate":
            command.add_argument("--output", type=Path, required=True)
        elif name == "check":
            command.add_argument("--baseline", type=Path, required=True)
    return value


def main(argv: Sequence[str] | None = None) -> int:
    args = parser().parse_args(argv)
    repo_root = args.repo_root.resolve()
    try:
        if args.probe:
            probe = args.probe.resolve()
            report = build_report(repo_root, args.scope, probe)
        else:
            with tempfile.TemporaryDirectory(prefix="te4-shader-profile-") as directory:
                probe = Path(directory) / "shader-profile-probe"
                compile_probe(repo_root, probe)
                report = build_report(repo_root, args.scope, probe)
        text = canonical_json(report)
        if args.command == "generate":
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(text, encoding="utf-8")
            print(
                f"shader profile: {report['summary']['files_total']} files; "
                f"{report['summary']['results_by_status']}"
            )
            print(f"wrote {args.output}")
            return 0
        if args.command == "check":
            expected = args.baseline.read_text(encoding="utf-8")
            if expected != text:
                print("shader normalization baseline differs", file=sys.stderr)
                return 1
            print(
                f"shader profile: {report['summary']['files_total']} files; "
                f"{report['summary']['results_by_status']}"
            )
            return 0
        print(
            json.dumps(report["summary"], indent=2, sort_keys=True, ensure_ascii=False)
        )
        return 0
    except (OSError, ReportError) as error:
        print(f"shader profile report error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
