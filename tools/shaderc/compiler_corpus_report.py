#!/usr/bin/env python3
"""Compile the scoped legacy shader corpus with the pinned R12d host tools."""

from __future__ import annotations

import argparse
import collections
import hashlib
import importlib.util
import json
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath
from typing import Any, Sequence

import tome_shaderc


SCHEMA_VERSION = 1
TOOL_VERSION = "0.1.0"


class CorpusReportError(RuntimeError):
    pass


def repo_root_from_script() -> Path:
    return Path(__file__).resolve().parents[2]


def load_profile_report(repo_root: Path):
    filename = repo_root / "tools/renderer-shader-profile/shader_profile_report.py"
    spec = importlib.util.spec_from_file_location("te4_shader_profile_report", filename)
    if spec is None or spec.loader is None:
        raise CorpusReportError(f"cannot load shader profile report: {filename}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def canonical_json(value: object) -> str:
    return json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False) + "\n"


def bundle_digest(root: Path) -> str:
    digest = hashlib.sha256()
    files = sorted(path for path in root.rglob("*") if path.is_file())
    for filename in files:
        relative = filename.relative_to(root).as_posix().encode("utf-8")
        digest.update(len(relative).to_bytes(8, "big"))
        digest.update(relative)
        raw = filename.read_bytes()
        digest.update(len(raw).to_bytes(8, "big"))
        digest.update(raw)
    return digest.hexdigest()


def run_compiler_input_probe(
    probe: Path,
    repo_root: Path,
    path: PurePosixPath,
    output_directory: Path,
) -> tuple[dict[str, Any], Path | None]:
    output_directory.mkdir(parents=True)
    process = subprocess.run(
        [
            str(probe),
            "compiler-input",
            path.suffix[1:],
            str(repo_root / path),
            path.as_posix(),
            str(output_directory),
        ],
        cwd=repo_root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if process.returncode != 0:
        raise CorpusReportError(
            f"compiler-input probe failed for {path}: {process.stderr.strip()}"
        )
    try:
        result = json.loads(process.stdout)
    except json.JSONDecodeError as error:
        raise CorpusReportError(f"invalid compiler-input JSON for {path}: {error}") from error
    if not isinstance(result, dict):
        raise CorpusReportError(f"invalid compiler-input result for {path}")
    if result.get("status") == "unsupported":
        return result, None
    if (
        result.get("status") != "normalized"
        or result.get("phase") != "compiler-input"
        or result.get("schema") != tome_shaderc.INPUT_SCHEMA
    ):
        raise CorpusReportError(f"unexpected compiler-input result for {path}")
    descriptor = output_directory / "program.json"
    descriptor.write_text(canonical_json(result), encoding="utf-8")
    return result, descriptor


def portable_compile_result(artifact: dict[str, Any]) -> dict[str, Any]:
    stages: list[dict[str, Any]] = []
    for stage in artifact["stages"]:
        stages.append(
            {
                "stage": stage["stage"],
                "source_sha256": stage["source_sha256"],
                "spirv_sha256": stage["spirv_sha256"],
                "target_sha256": stage["target_sha256"],
                "target_entrypoint": stage["target_entrypoint"],
                "declared_resources": stage["declared_resources"],
                "reflection": stage["reflection"],
            }
        )
    stages.sort(key=lambda item: 0 if item["stage"] == "vertex" else 1)
    compiler_input = artifact["input"]
    return {
        "status": "compiled",
        "phase": "compiler",
        "code": "ok",
        "manifest_abi_hash": compiler_input["manifest_abi_hash"],
        "preprocessor_hash": compiler_input["preprocessor_hash"],
        "normalized_artifact_hash": compiler_input["normalized_artifact_hash"],
        "target_format": artifact["target"]["format"],
        "target_environment": artifact["target"]["contract"]["target_environment"],
        "stages": stages,
    }


def portable_source_compile_gate(
    error: tome_shaderc.ShaderSourceCompileError,
    compiler_input: dict[str, Any],
) -> dict[str, Any]:
    original_stages = {
        source.get("stage")
        for source in compiler_input.get("original_sources", [])
        if isinstance(source, dict)
    }
    if error.stage not in original_stages:
        raise CorpusReportError(
            f"glslang rejected generated {error.stage} source: {error.diagnostic}"
        )
    mapped_errors = [
        item
        for item in error.mapped_diagnostics
        if item.get("severity") == "error"
    ]
    if not mapped_errors or mapped_errors[0].get("generated"):
        raise CorpusReportError(
            f"glslang rejection did not map to original source: {error.diagnostic}"
        )
    first = mapped_errors[0]
    message = str(first["message"]).strip()
    if len(message) > 1024:
        message = message[:1024]
    return {
        "status": "unsupported",
        "phase": "compiler",
        "code": "glslang-rejected-legacy-source",
        "stage": error.stage,
        "source_name": first["source_name"],
        "line": int(first["line"]),
        "message": message,
        "manifest_abi_hash": compiler_input["manifest_abi_hash"],
        "preprocessor_hash": compiler_input["preprocessor_hash"],
        "normalized_artifact_hash": compiler_input["normalized_artifact_hash"],
    }


def compile_program_twice(
    compiler: tome_shaderc.Compiler,
    descriptor: Path,
    target: str,
    output_root: Path,
) -> dict[str, Any]:
    first_root = output_root / "first"
    second_root = output_root / "second"
    first, _, first_hit, _ = compiler.compile(
        descriptor, target, first_root, None, False
    )
    second, _, second_hit, _ = compiler.compile(
        descriptor, target, second_root, None, False
    )
    if first_hit or second_hit:
        raise CorpusReportError("clean corpus compile unexpectedly reported a cache hit")
    if (
        first["artifact_manifest_hash"] != second["artifact_manifest_hash"]
        or bundle_digest(first_root) != bundle_digest(second_root)
    ):
        raise CorpusReportError(
            f"compiler artifact is not reproducible for {descriptor.parent.name}"
        )
    return first


def summarize(files: Sequence[dict[str, Any]]) -> dict[str, Any]:
    statuses: collections.Counter[str] = collections.Counter()
    phases: collections.Counter[str] = collections.Counter()
    reasons: collections.Counter[str] = collections.Counter()
    stages: collections.Counter[str] = collections.Counter()
    scopes: collections.Counter[str] = collections.Counter()
    for entry in files:
        result = entry["result"]
        statuses[str(result["status"])] += 1
        phases[str(result["phase"])] += 1
        reasons[str(result["code"])] += 1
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


def build_report(
    repo_root: Path,
    scope: str,
    target: str,
    probe: Path,
    toolchain: Path,
    lock_filename: Path,
    work_root: Path,
    timeout: int,
) -> dict[str, Any]:
    profile_report = load_profile_report(repo_root)
    paths, input_provenance = profile_report.corpus_paths(repo_root, scope)
    compiler = tome_shaderc.Compiler(toolchain, lock_filename, timeout)
    lock = compiler.lock
    files: list[dict[str, Any]] = []
    for index, path in enumerate(paths):
        raw = (repo_root / path).read_bytes()
        compiler_input, descriptor = run_compiler_input_probe(
            probe, repo_root, path, work_root / "inputs" / f"{index:04d}"
        )
        if descriptor is None:
            result = compiler_input
        else:
            try:
                artifact = compile_program_twice(
                    compiler,
                    descriptor,
                    target,
                    work_root / "artifacts" / f"{index:04d}",
                )
            except tome_shaderc.ShaderSourceCompileError as error:
                result = portable_source_compile_gate(error, compiler_input)
            except tome_shaderc.ShaderCompilerError as error:
                raise CorpusReportError(f"compiler rejected {path}: {error}") from error
            else:
                result = portable_compile_result(artifact)
        files.append(
            {
                "content_scope": profile_report.classify_scope(path, scope),
                "path": path.as_posix(),
                "sha256": hashlib.sha256(raw).hexdigest(),
                "size_bytes": len(raw),
                "stage": path.suffix[1:],
                "result": result,
            }
        )
    components = {
        component["name"]: {
            "version": component["version"],
            "revision": component["revision"],
            "archive_sha256": component["archive"]["sha256"],
        }
        for component in lock["components"]
    }
    return {
        "report": {
            "schema_version": SCHEMA_VERSION,
            "tool_version": TOOL_VERSION,
            "profile": "legacy-glsl-v1",
            "scope": scope,
            "input_provenance": input_provenance,
            "target_format": target,
            "compiler_validation": "glslang-to-spirv-val-to-sdl-shadercross",
            "artifact_reproducibility": "two-clean-output-bundles-byte-identical",
            "toolchain_id": lock["toolchain_id"],
            "toolchain_lock_sha256": tome_shaderc.sha256_file(lock_filename),
            "compiler_contract": lock["compiler_contract"],
            "components": components,
        },
        "summary": summarize(files),
        "files": files,
    }


def parser() -> argparse.ArgumentParser:
    value = argparse.ArgumentParser(description=__doc__)
    value.add_argument("--repo-root", type=Path, default=repo_root_from_script())
    value.add_argument(
        "--lock",
        type=Path,
        default=repo_root_from_script() / "tools/shaderc/toolchain.lock.json",
    )
    value.add_argument("--toolchain", type=Path, required=True)
    value.add_argument("--target", choices=("spirv", "msl", "hlsl"), default="msl")
    value.add_argument("--timeout", type=int, default=30)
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
    lock_filename = args.lock.resolve()
    try:
        with tempfile.TemporaryDirectory(prefix="te4-shader-compiler-corpus-") as directory:
            work_root = Path(directory)
            if args.probe:
                probe = args.probe.resolve()
            else:
                profile_report = load_profile_report(repo_root)
                probe = work_root / "shader-profile-probe"
                profile_report.compile_probe(repo_root, probe)
            report = build_report(
                repo_root,
                args.scope,
                args.target,
                probe,
                args.toolchain.resolve(),
                lock_filename,
                work_root,
                args.timeout,
            )
        text = canonical_json(report)
        if args.command == "generate":
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(text, encoding="utf-8")
            print(f"wrote {args.output}")
        elif args.command == "check":
            if args.baseline.read_text(encoding="utf-8") != text:
                print("shader compiler corpus baseline differs", file=sys.stderr)
                return 1
        else:
            print(json.dumps(report["summary"], indent=2, sort_keys=True))
        print(
            f"shader compiler corpus: {report['summary']['files_total']} files; "
            f"{report['summary']['results_by_status']}"
        )
        return 0
    except (
        OSError,
        subprocess.SubprocessError,
        CorpusReportError,
        tome_shaderc.ShaderCompilerError,
    ) as error:
        print(f"shader compiler corpus error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
