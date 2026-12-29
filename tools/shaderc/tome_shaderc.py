#!/usr/bin/env python3
"""Compile a normalized T-Engine shader with the pinned isolated host tools."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import uuid
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import Any, Sequence


INPUT_SCHEMA = "te4-normalized-shader-input-v2"
TOOLCHAIN_SCHEMA = "te4-shader-toolchain-manifest-v1"
ARTIFACT_SCHEMA = "te4-shader-compiler-artifact-v1"
CACHE_KEY_SCHEMA = "te4-shader-artifact-key-v1"
COMPILER_TOOL_VERSION = "0.2.0"
MAX_JSON_BYTES = 4 * 1024 * 1024
MAX_STAGE_SOURCE_BYTES = 2 * 1024 * 1024
MAX_ORIGINAL_SOURCE_BYTES = 1024 * 1024
MAX_TARGET_BYTES = 32 * 1024 * 1024
MAX_TOOL_LOG_BYTES = 1024 * 1024
MAX_INTERFACES = 2048
MAX_RESOURCES = 4096
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
IDENTIFIER_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,254}$")
INTERFACE_TYPES = {"float", "float2", "float3", "float4"}
SAMPLER_TYPES = {"sampler2D", "sampler3D"}
STAGE_SUFFIX = {"vertex": "vert", "fragment": "frag"}
SHADERCROSS_STAGE = {"vertex": "vertex", "fragment": "fragment"}
BUILTIN_TARGET_CONTRACT = {
    "model-view-projection": {
        "stage": "vertex",
        "size": 64,
        "base_alignment": 16,
        "matrix_stride": 16,
    },
    "render-target-pixel-extent": {
        "stage": "fragment",
        "size": 8,
        "base_alignment": 8,
        "matrix_stride": 0,
    },
}
EXPECTED_COMPILER_CONTRACT = {
    "glslang_arguments": [
        "-V",
        "--target-env",
        "vulkan1.0",
        "-e",
        "main",
    ],
    "msl_version": "2.0.0",
    "shadercross_cull_unused_bindings": False,
    "spirv_validation_arguments": ["--target-env", "vulkan1.0"],
    "target_environment": "vulkan1.0",
}


class ShaderCompilerError(RuntimeError):
    pass


class ShaderSourceCompileError(ShaderCompilerError):
    def __init__(
        self,
        stage: str,
        diagnostic: str,
        mapped_diagnostics: list[dict[str, Any]],
    ) -> None:
        if mapped_diagnostics:
            rendered = "\n".join(
                f"{item['source_name']}:{item['line']}: "
                f"{item['severity']}: {item['message']}"
                for item in mapped_diagnostics
            )
        else:
            rendered = diagnostic
        super().__init__(rendered)
        self.stage = stage
        self.diagnostic = diagnostic
        self.mapped_diagnostics = mapped_diagnostics


@dataclass(frozen=True)
class Tool:
    name: str
    filename: Path
    sha256: str
    identity: str


def repo_root_from_script() -> Path:
    return Path(__file__).resolve().parents[2]


def canonical_json(value: object) -> bytes:
    return (
        json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        + "\n"
    ).encode("utf-8")


def pretty_json(value: object) -> bytes:
    return (json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False) + "\n").encode(
        "utf-8"
    )


def sha256_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def sha256_file(filename: Path) -> str:
    digest = hashlib.sha256()
    with filename.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_json(filename: Path, expected_schema: str) -> dict[str, Any]:
    try:
        size = filename.stat().st_size
        if size <= 0 or size > MAX_JSON_BYTES:
            raise ShaderCompilerError(f"JSON size is outside the configured limit: {filename}")
        value = json.loads(filename.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise ShaderCompilerError(f"cannot read JSON {filename}: {error}") from error
    if not isinstance(value, dict) or value.get("schema") != expected_schema:
        raise ShaderCompilerError(f"unexpected schema in {filename}")
    return value


def safe_relative_file(root: Path, value: object, maximum_size: int) -> Path:
    if not isinstance(value, str) or not value:
        raise ShaderCompilerError("input file name must be a non-empty string")
    relative = PurePosixPath(value)
    if (
        "\\" in value
        or ":" in value
        or relative.is_absolute()
        or ".." in relative.parts
        or len(relative.parts) != 1
        or relative.as_posix() != value
    ):
        raise ShaderCompilerError(f"unsafe compiler input file name: {value!r}")
    filename = root / relative.name
    if filename.is_symlink() or not filename.is_file():
        raise ShaderCompilerError(f"compiler input is not a regular file: {filename}")
    resolved_root = root.resolve()
    resolved = filename.resolve()
    if resolved_root not in resolved.parents:
        raise ShaderCompilerError(f"compiler input escapes its directory: {filename}")
    size = resolved.stat().st_size
    if size <= 0 or size > maximum_size:
        raise ShaderCompilerError(f"compiler input size is outside the limit: {filename}")
    return resolved


def _original_source_name(compiler_input: dict[str, Any], stage: str) -> str | None:
    for source in compiler_input.get("original_sources", []):
        if isinstance(source, dict) and source.get("stage") == stage:
            name = source.get("source_name")
            return name if isinstance(name, str) and name else None
    return None


def _physical_source_locations(
    filename: Path, original_source_name: str | None
) -> dict[int, tuple[str, int, bool]]:
    """Map one-based generated file lines through GLSL #line directives."""
    result: dict[int, tuple[str, int, bool]] = {}
    logical_name = "<tome-generated>"
    logical_line = 1
    generated = True
    directive = re.compile(r"^\s*#line\s+([0-9]+)(?:\s+([0-9]+))?\s*$")
    for physical_line, text in enumerate(
        filename.read_text(encoding="utf-8").splitlines(), start=1
    ):
        result[physical_line] = (logical_name, logical_line, generated)
        match = directive.match(text)
        if match:
            source_index = int(match.group(2) or 1)
            if source_index == 0 and original_source_name:
                logical_name = original_source_name
                generated = False
            else:
                logical_name = "<tome-generated>"
                generated = True
            logical_line = int(match.group(1))
        else:
            logical_line += 1
    return result


def map_glslang_diagnostics(
    stage: str,
    normalized_source: Path,
    raw_diagnostic: str,
    compiler_input: dict[str, Any],
) -> list[dict[str, Any]]:
    """Translate glslang source indices/physical paths back to legacy input."""
    original_name = _original_source_name(compiler_input, stage)
    physical_locations = _physical_source_locations(normalized_source, original_name)
    indexed = re.compile(
        r"^(ERROR|WARNING):\s+([0-9]+):([0-9]+):\s*(.*)$",
        re.MULTILINE,
    )
    physical = re.compile(
        r"^(ERROR|WARNING):\s+(.+):([0-9]+):\s*(.*)$",
        re.MULTILINE,
    )
    mapped: list[dict[str, Any]] = []
    for match in indexed.finditer(raw_diagnostic):
        source_index = int(match.group(2))
        line = int(match.group(3))
        generated = source_index != 0 or original_name is None
        mapped.append(
            {
                "severity": match.group(1).lower(),
                "stage": stage,
                "source_name": original_name if not generated else "<tome-generated>",
                "line": line,
                "generated": generated,
                "message": match.group(4).strip()[:1024],
            }
        )
    if mapped:
        return mapped
    normalized_resolved = normalized_source.resolve()
    for match in physical.finditer(raw_diagnostic):
        try:
            diagnostic_path = Path(match.group(2)).resolve()
        except OSError:
            continue
        if diagnostic_path != normalized_resolved:
            continue
        physical_line = int(match.group(3))
        source_name, line, generated = physical_locations.get(
            physical_line, ("<tome-generated>", physical_line, True)
        )
        mapped.append(
            {
                "severity": match.group(1).lower(),
                "stage": stage,
                "source_name": source_name,
                "line": line,
                "generated": generated,
                "message": match.group(4).strip()[:1024],
            }
        )
    return mapped


def validate_interface_list(value: object, label: str) -> list[dict[str, Any]]:
    if not isinstance(value, list) or len(value) > MAX_INTERFACES:
        raise ShaderCompilerError(f"{label} must be a bounded array")
    result: list[dict[str, Any]] = []
    locations: set[int] = set()
    for item in value:
        if not isinstance(item, dict):
            raise ShaderCompilerError(f"{label} item must be an object")
        name = item.get("name")
        type_name = item.get("type")
        location = item.get("location")
        generated = item.get("generated")
        if not isinstance(name, str) or not IDENTIFIER_RE.fullmatch(name):
            raise ShaderCompilerError(f"{label} contains an invalid name")
        if type_name not in INTERFACE_TYPES:
            raise ShaderCompilerError(f"{label} contains unsupported type {type_name!r}")
        if not isinstance(location, int) or isinstance(location, bool) or not 0 <= location < 4096:
            raise ShaderCompilerError(f"{label} contains an invalid location")
        if location in locations:
            raise ShaderCompilerError(f"{label} contains duplicate location {location}")
        if not isinstance(generated, bool):
            raise ShaderCompilerError(f"{label} generated flag must be boolean")
        locations.add(location)
        result.append(
            {
                "name": name,
                "type": type_name,
                "location": location,
                "generated": generated,
            }
        )
    return sorted(result, key=lambda item: (item["location"], item["name"]))


def validate_resources(value: object, label: str) -> dict[str, int]:
    keys = ("samplers", "storage_textures", "storage_buffers", "uniform_buffers")
    if not isinstance(value, dict) or set(value) != set(keys):
        raise ShaderCompilerError(f"{label} has an unexpected resource shape")
    result: dict[str, int] = {}
    for key in keys:
        count = value[key]
        if not isinstance(count, int) or isinstance(count, bool) or not 0 <= count <= MAX_RESOURCES:
            raise ShaderCompilerError(f"{label}.{key} is outside the configured limit")
        result[key] = count
    if result["storage_textures"] != 0 or result["storage_buffers"] != 0:
        raise ShaderCompilerError("legacy-glsl-v1 does not admit storage resources")
    if result["uniform_buffers"] not in (0, 1):
        raise ShaderCompilerError("legacy-glsl-v1 only admits stage uniform slot zero")
    return result


def validate_builtin_targets(
    value: object, stages: dict[str, dict[str, Any]]
) -> list[dict[str, Any]]:
    keys = {
        "kind",
        "stage",
        "uniform_slot",
        "offset",
        "size",
        "base_alignment",
        "matrix_stride",
    }
    if not isinstance(value, list) or not 1 <= len(value) <= len(
        BUILTIN_TARGET_CONTRACT
    ):
        raise ShaderCompilerError("compiler input has an invalid builtin target list")
    result: list[dict[str, Any]] = []
    seen: set[str] = set()
    for record in value:
        if not isinstance(record, dict) or set(record) != keys:
            raise ShaderCompilerError("compiler input has an invalid builtin target")
        kind = record["kind"]
        if (
            not isinstance(kind, str)
            or kind not in BUILTIN_TARGET_CONTRACT
            or kind in seen
        ):
            raise ShaderCompilerError("compiler input has an unknown or duplicate builtin")
        contract = BUILTIN_TARGET_CONTRACT[kind]
        stage = record["stage"]
        if stage != contract["stage"]:
            raise ShaderCompilerError(f"{kind} has an invalid stage")
        for field in (
            "uniform_slot",
            "offset",
            "size",
            "base_alignment",
            "matrix_stride",
        ):
            number = record[field]
            if not isinstance(number, int) or isinstance(number, bool) or number < 0:
                raise ShaderCompilerError(f"{kind}.{field} is invalid")
        if record["uniform_slot"] != 0:
            raise ShaderCompilerError(f"{kind} has an invalid uniform slot")
        if any(record[field] != contract[field] for field in contract if field != "stage"):
            raise ShaderCompilerError(f"{kind} does not match its versioned ABI")
        offset = record["offset"]
        size = record["size"]
        alignment = record["base_alignment"]
        block_size = stages[stage]["uniform_block_size"]
        if offset % alignment != 0 or offset > block_size or size > block_size - offset:
            raise ShaderCompilerError(f"{kind} is outside its declared uniform block")
        result.append({field: record[field] for field in keys})
        seen.add(kind)
    if "model-view-projection" not in seen:
        raise ShaderCompilerError("compiler input is missing the generated MVP builtin")
    order = {kind: index for index, kind in enumerate(BUILTIN_TARGET_CONTRACT)}
    result.sort(key=lambda item: order[item["kind"]])
    return result


def validate_sampler_targets(
    value: object, stages: dict[str, dict[str, Any]]
) -> list[dict[str, Any]]:
    keys = {
        "name",
        "physical_name",
        "type",
        "stage",
        "is_array",
        "element_index",
        "array_length",
        "resource_index",
        "spirv_set",
        "spirv_binding",
    }
    if not isinstance(value, list) or len(value) > MAX_RESOURCES:
        raise ShaderCompilerError("compiler input has an invalid sampler target list")
    result: list[dict[str, Any]] = []
    seen_elements: set[tuple[str, str, int]] = set()
    seen_physical: set[tuple[str, str]] = set()
    logical_shape: dict[str, tuple[str, bool, int]] = {}
    group_shape: dict[tuple[str, str], tuple[str, bool, int]] = {}
    group_elements: dict[tuple[str, str], set[int]] = {}
    stage_indices: dict[str, set[int]] = {stage: set() for stage in STAGE_SUFFIX}
    expected_set = {"vertex": 0, "fragment": 2}

    for record in value:
        if not isinstance(record, dict) or set(record) != keys:
            raise ShaderCompilerError("compiler input has an invalid sampler target")
        name = record["name"]
        physical_name = record["physical_name"]
        type_name = record["type"]
        stage = record["stage"]
        if not isinstance(name, str) or not IDENTIFIER_RE.fullmatch(name):
            raise ShaderCompilerError("sampler target has an invalid logical name")
        if not isinstance(physical_name, str) or not IDENTIFIER_RE.fullmatch(
            physical_name
        ):
            raise ShaderCompilerError("sampler target has an invalid physical name")
        if type_name not in SAMPLER_TYPES:
            raise ShaderCompilerError("sampler target has an unsupported type")
        if stage not in STAGE_SUFFIX:
            raise ShaderCompilerError("sampler target has an invalid stage")
        is_array = record["is_array"]
        if not isinstance(is_array, bool):
            raise ShaderCompilerError("sampler target is_array is invalid")
        for field in (
            "element_index",
            "array_length",
            "resource_index",
            "spirv_set",
            "spirv_binding",
        ):
            number = record[field]
            if not isinstance(number, int) or isinstance(number, bool) or number < 0:
                raise ShaderCompilerError(f"sampler target {field} is invalid")
        element_index = record["element_index"]
        array_length = record["array_length"]
        resource_index = record["resource_index"]
        if not 1 <= array_length <= MAX_RESOURCES or element_index >= array_length:
            raise ShaderCompilerError("sampler target has an invalid logical array range")
        if resource_index >= MAX_RESOURCES:
            raise ShaderCompilerError("sampler target resource index is outside the limit")
        if record["spirv_set"] != expected_set[stage]:
            raise ShaderCompilerError("sampler target uses the wrong stage descriptor set")
        if record["spirv_binding"] != resource_index:
            raise ShaderCompilerError("sampler target binding disagrees with its resource index")

        element_key = (stage, name, element_index)
        physical_key = (stage, physical_name)
        if element_key in seen_elements:
            raise ShaderCompilerError("sampler target contains a duplicate logical element")
        if physical_key in seen_physical:
            raise ShaderCompilerError("sampler target contains a duplicate physical name")
        if resource_index in stage_indices[stage]:
            raise ShaderCompilerError("sampler target contains a duplicate resource index")
        group_key = (stage, name)
        if not is_array and (element_index != 0 or array_length != 1):
            raise ShaderCompilerError("scalar sampler target has an invalid array shape")
        shape = (type_name, is_array, array_length)
        if name in logical_shape and logical_shape[name] != shape:
            raise ShaderCompilerError(
                "sampler target logical shape differs between stages"
            )
        logical_shape[name] = shape
        if group_key in group_shape and group_shape[group_key] != shape:
            raise ShaderCompilerError("sampler target logical array shape is inconsistent")
        group_shape[group_key] = shape
        group_elements.setdefault(group_key, set()).add(element_index)
        stage_indices[stage].add(resource_index)
        seen_elements.add(element_key)
        seen_physical.add(physical_key)
        result.append({field: record[field] for field in keys})

    for (stage, name), (_, _, array_length) in group_shape.items():
        if group_elements[(stage, name)] != set(range(array_length)):
            raise ShaderCompilerError(
                f"sampler target array {stage}.{name} does not map every element"
            )
    for stage, indices in stage_indices.items():
        expected_count = stages[stage]["resources"]["samplers"]
        if len(indices) != expected_count:
            raise ShaderCompilerError(
                f"{stage} sampler target count disagrees with declared resources"
            )
        if indices != set(range(expected_count)):
            raise ShaderCompilerError(
                f"{stage} sampler targets do not form dense physical slots"
            )
    result.sort(
        key=lambda item: (
            0 if item["stage"] == "vertex" else 1,
            item["resource_index"],
        )
    )
    return result


def load_compiler_input(filename: Path) -> tuple[dict[str, Any], Path]:
    value = read_json(filename, INPUT_SCHEMA)
    root = filename.resolve().parent
    required_versions = {
        "profile": "legacy-glsl-v1",
        "manifest_version": 2,
        "normalizer_version": 5,
        "binding_layout_version": 2,
        "coordinate_semantics_version": 2,
    }
    for key, expected in required_versions.items():
        if value.get(key) != expected:
            raise ShaderCompilerError(
                f"compiler input {key} mismatch: expected {expected!r}, got {value.get(key)!r}"
            )
    for key in ("manifest_abi_hash", "preprocessor_hash", "normalized_artifact_hash"):
        if not isinstance(value.get(key), str) or not re.fullmatch(r"[0-9a-f]{16}", value[key]):
            raise ShaderCompilerError(f"compiler input has invalid {key}")

    originals = value.get("original_sources")
    if not isinstance(originals, list) or not 1 <= len(originals) <= 2:
        raise ShaderCompilerError("compiler input must retain one or two original sources")
    normalized_originals: list[dict[str, Any]] = []
    original_stages: set[str] = set()
    for original in originals:
        if not isinstance(original, dict) or set(original) != {"stage", "source_name", "file"}:
            raise ShaderCompilerError("invalid original source record")
        stage = original["stage"]
        source_name = original["source_name"]
        if stage not in STAGE_SUFFIX or stage in original_stages:
            raise ShaderCompilerError("invalid or duplicate original source stage")
        if not isinstance(source_name, str) or not source_name or "\x00" in source_name:
            raise ShaderCompilerError("invalid logical source name")
        source_file = safe_relative_file(root, original["file"], MAX_ORIGINAL_SOURCE_BYTES)
        normalized_originals.append(
            {
                "stage": stage,
                "source_name": source_name,
                "file": original["file"],
                "size": source_file.stat().st_size,
                "sha256": sha256_file(source_file),
            }
        )
        original_stages.add(stage)

    stages = value.get("stages")
    if not isinstance(stages, list) or len(stages) != 2:
        raise ShaderCompilerError("compiler input must contain vertex and fragment stages")
    normalized_stages: list[dict[str, Any]] = []
    seen_stages: set[str] = set()
    stage_files: dict[str, Path] = {}
    for stage_record in stages:
        if not isinstance(stage_record, dict):
            raise ShaderCompilerError("stage record must be an object")
        stage = stage_record.get("stage")
        if stage not in STAGE_SUFFIX or stage in seen_stages:
            raise ShaderCompilerError("invalid or duplicate normalized stage")
        if stage_record.get("entrypoint") != "main":
            raise ShaderCompilerError("legacy-glsl-v1 normalized entrypoint must be main")
        source_name = stage_record.get("source_name")
        if not isinstance(source_name, str) or not source_name or "\x00" in source_name:
            raise ShaderCompilerError("normalized stage source name is invalid")
        source_file = safe_relative_file(root, stage_record.get("source_file"), MAX_STAGE_SOURCE_BYTES)
        synthesized = stage_record.get("synthesized")
        uniform_slot = stage_record.get("uniform_slot")
        uniform_block_size = stage_record.get("uniform_block_size")
        if not isinstance(synthesized, bool):
            raise ShaderCompilerError("normalized stage synthesized flag must be boolean")
        if uniform_slot != 0:
            raise ShaderCompilerError("legacy-glsl-v1 only admits uniform slot zero")
        if (
            not isinstance(uniform_block_size, int)
            or isinstance(uniform_block_size, bool)
            or uniform_block_size < 0
            or uniform_block_size > 1024 * 1024
            or uniform_block_size % 16 != 0
        ):
            raise ShaderCompilerError("invalid stage uniform block size")
        resources = validate_resources(stage_record.get("resources"), f"{stage}.resources")
        if resources["uniform_buffers"] != (1 if uniform_block_size else 0):
            raise ShaderCompilerError("uniform block size and reflected resource count disagree")
        inputs = validate_interface_list(stage_record.get("inputs"), f"{stage}.inputs")
        outputs = validate_interface_list(stage_record.get("outputs"), f"{stage}.outputs")
        normalized_stages.append(
            {
                "stage": stage,
                "entrypoint": "main",
                "source_name": source_name,
                "source_file": stage_record["source_file"],
                "source_size": source_file.stat().st_size,
                "source_sha256": sha256_file(source_file),
                "synthesized": synthesized,
                "uniform_slot": uniform_slot,
                "uniform_block_size": uniform_block_size,
                "resources": resources,
                "inputs": inputs,
                "outputs": outputs,
            }
        )
        seen_stages.add(stage)
        stage_files[stage] = source_file
    if seen_stages != set(STAGE_SUFFIX):
        raise ShaderCompilerError("normalized program stage set is incomplete")
    normalized_stages.sort(key=lambda item: 0 if item["stage"] == "vertex" else 1)
    by_stage = {item["stage"]: item for item in normalized_stages}
    vertex_outputs = {item["location"]: item for item in by_stage["vertex"]["outputs"]}
    for fragment_input in by_stage["fragment"]["inputs"]:
        vertex_output = vertex_outputs.get(fragment_input["location"])
        if vertex_output is None or any(
            vertex_output[key] != fragment_input[key] for key in ("name", "type")
        ):
            raise ShaderCompilerError(
                f"cross-stage interface mismatch at location {fragment_input['location']}"
            )
    sampler_targets = validate_sampler_targets(value.get("sampler_targets"), by_stage)
    builtin_targets = validate_builtin_targets(value.get("builtin_targets"), by_stage)
    resolved = {
        key: value[key]
        for key in (
            "schema",
            "profile",
            "manifest_version",
            "manifest_abi_hash",
            "preprocessor_hash",
            "normalizer_version",
            "binding_layout_version",
            "coordinate_semantics_version",
            "normalized_artifact_hash",
        )
    }
    resolved["original_sources"] = normalized_originals
    resolved["sampler_targets"] = sampler_targets
    resolved["builtin_targets"] = builtin_targets
    resolved["stages"] = normalized_stages
    return resolved, root


def load_lock(filename: Path) -> dict[str, Any]:
    value = read_json(filename, "te4-shader-toolchain-lock-v1")
    if set(value) != {
        "schema",
        "toolchain_id",
        "build",
        "components",
        "compiler_contract",
    }:
        raise ShaderCompilerError("toolchain lock has an unexpected shape")
    if value.get("compiler_contract") != EXPECTED_COMPILER_CONTRACT:
        raise ShaderCompilerError("toolchain lock has an unsupported compiler contract")
    if not isinstance(value.get("toolchain_id"), str) or not value["toolchain_id"]:
        raise ShaderCompilerError("toolchain lock has an invalid ID")
    build = value.get("build")
    if (
        not isinstance(build, dict)
        or build.get("configuration") != "Release"
        or build.get("source_date_epoch") != 0
        or not isinstance(build.get("cmake_version"), str)
        or not isinstance(build.get("ninja_version"), str)
    ):
        raise ShaderCompilerError("toolchain lock has an invalid build contract")
    components = value.get("components")
    if not isinstance(components, list) or len(components) != 6:
        raise ShaderCompilerError("toolchain lock has an invalid component list")
    names: set[str] = set()
    for component in components:
        if not isinstance(component, dict):
            raise ShaderCompilerError("toolchain component must be an object")
        name = component.get("name")
        archive = component.get("archive")
        license_record = component.get("license")
        if not isinstance(name, str) or not name or name in names:
            raise ShaderCompilerError("toolchain component has an invalid name")
        if (
            not isinstance(component.get("version"), str)
            or not isinstance(component.get("revision"), str)
            or not re.fullmatch(r"[0-9a-f]{40}", component["revision"])
            or not isinstance(archive, dict)
            or not SHA256_RE.fullmatch(str(archive.get("sha256", "")))
            or not isinstance(license_record, dict)
            or set(license_record) != {"expression", "file"}
        ):
            raise ShaderCompilerError(f"toolchain component {name} is incomplete")
        names.add(name)
    if names != {
        "glslang",
        "spirv-tools",
        "spirv-headers",
        "spirv-cross",
        "sdl",
        "sdl-shadercross",
    }:
        raise ShaderCompilerError("toolchain lock component set is invalid")
    return value


def safe_tool_path(root: Path, value: object) -> Path:
    if not isinstance(value, str) or not value:
        raise ShaderCompilerError("tool path must be a non-empty string")
    relative = PurePosixPath(value)
    if (
        "\\" in value
        or ":" in value
        or relative.is_absolute()
        or ".." in relative.parts
        or not relative.parts
        or relative.as_posix() != value
    ):
        raise ShaderCompilerError(f"unsafe tool path: {value!r}")
    filename = root.joinpath(*relative.parts)
    if filename.is_symlink() or not filename.is_file():
        raise ShaderCompilerError(f"tool is not a regular file: {filename}")
    resolved = filename.resolve()
    if root.resolve() not in resolved.parents:
        raise ShaderCompilerError(f"tool escapes the toolchain root: {filename}")
    if not os.access(resolved, os.X_OK):
        raise ShaderCompilerError(f"tool is not executable: {filename}")
    return resolved


def load_toolchain(
    manifest_filename: Path, lock_filename: Path
) -> tuple[dict[str, Any], dict[str, Tool]]:
    manifest = read_json(manifest_filename, TOOLCHAIN_SCHEMA)
    lock = load_lock(lock_filename)
    if set(manifest) != {
        "schema",
        "toolchain_id",
        "lock_sha256",
        "platform",
        "build",
        "components",
        "executables",
        "compiler_contract",
    }:
        raise ShaderCompilerError("toolchain manifest has an unexpected shape")
    if manifest.get("lock_sha256") != sha256_file(lock_filename):
        raise ShaderCompilerError("toolchain manifest was not built from the selected lock")
    if manifest.get("toolchain_id") != lock.get("toolchain_id"):
        raise ShaderCompilerError("toolchain ID does not match the selected lock")
    if manifest.get("compiler_contract") != lock.get("compiler_contract"):
        raise ShaderCompilerError("toolchain compiler contract differs from the lock")
    locked_components = {
        component["name"]: {
            "version": component["version"],
            "revision": component["revision"],
            "archive_sha256": component["archive"]["sha256"],
            "license": component["license"],
        }
        for component in lock["components"]
    }
    if manifest.get("components") != locked_components:
        raise ShaderCompilerError("toolchain component provenance differs from the lock")
    platform_record = manifest.get("platform")
    if (
        not isinstance(platform_record, dict)
        or set(platform_record) != {"system", "machine"}
        or not all(isinstance(platform_record[key], str) and platform_record[key] for key in platform_record)
    ):
        raise ShaderCompilerError("toolchain platform record is invalid")
    expected_build = {
        "configuration": lock["build"]["configuration"],
        "source_date_epoch": lock["build"]["source_date_epoch"],
        "cmake": f"cmake version {lock['build']['cmake_version']}",
        "generator": "Ninja",
        "ninja": lock["build"]["ninja_version"],
    }
    if manifest.get("build") != expected_build:
        raise ShaderCompilerError("toolchain build provenance differs from the lock")
    executable_records = manifest.get("executables")
    if not isinstance(executable_records, dict) or set(executable_records) != {
        "glslang",
        "spirv-val",
        "shadercross",
    }:
        raise ShaderCompilerError("toolchain executable set is invalid")
    root = manifest_filename.resolve().parent
    tools: dict[str, Tool] = {}
    for name, record in executable_records.items():
        if not isinstance(record, dict) or set(record) != {"path", "sha256", "identity"}:
            raise ShaderCompilerError(f"invalid {name} executable record")
        expected_sha = record["sha256"]
        if not isinstance(expected_sha, str) or not SHA256_RE.fullmatch(expected_sha):
            raise ShaderCompilerError(f"invalid {name} executable SHA-256")
        filename = safe_tool_path(root, record["path"])
        actual_sha = sha256_file(filename)
        if actual_sha != expected_sha:
            raise ShaderCompilerError(
                f"{name} executable SHA-256 mismatch: expected {expected_sha}, got {actual_sha}"
            )
        identity = record["identity"]
        if not isinstance(identity, str) or not identity:
            raise ShaderCompilerError(f"invalid {name} identity")
        tools[name] = Tool(name, filename, expected_sha, identity)
    return manifest, tools


class Compiler:
    def __init__(
        self,
        toolchain_manifest: Path,
        lock_filename: Path,
        timeout_seconds: int = 30,
    ) -> None:
        self.manifest, self.tools = load_toolchain(toolchain_manifest, lock_filename)
        self.lock = load_lock(lock_filename)
        if not 1 <= timeout_seconds <= 300:
            raise ShaderCompilerError("tool timeout must be between 1 and 300 seconds")
        self.timeout_seconds = timeout_seconds
        self.environment = os.environ.copy()
        self.environment.update({"LC_ALL": "C", "LANG": "C", "SOURCE_DATE_EPOCH": "0"})
        self._verify_live_tools()

    def _run_tool(self, command: Sequence[str], work: Path, label: str) -> str:
        stdout_filename = work / f"{label}.stdout"
        stderr_filename = work / f"{label}.stderr"
        with stdout_filename.open("wb") as stdout, stderr_filename.open("wb") as stderr:
            process = subprocess.Popen(
                command,
                cwd=work,
                env=self.environment,
                stdin=subprocess.DEVNULL,
                stdout=stdout,
                stderr=stderr,
            )
            try:
                return_code = process.wait(timeout=self.timeout_seconds)
            except subprocess.TimeoutExpired as error:
                process.kill()
                process.wait()
                raise ShaderCompilerError(f"{label} exceeded the tool timeout") from error
        for log_filename in (stdout_filename, stderr_filename):
            if log_filename.stat().st_size > MAX_TOOL_LOG_BYTES:
                raise ShaderCompilerError(f"{label} diagnostic exceeded the configured limit")
        output = stdout_filename.read_text(encoding="utf-8", errors="replace")
        diagnostic = stderr_filename.read_text(encoding="utf-8", errors="replace")
        if return_code != 0:
            message = (diagnostic + output).strip()
            raise ShaderCompilerError(f"{label} failed:\n{message}")
        return (output + diagnostic).replace("\r\n", "\n")


    def _verify_live_tools(self) -> None:
        with tempfile.TemporaryDirectory(prefix="te4-shader-tool-identity-") as directory:
            work = Path(directory)
            glslang = self._run_tool(
                [str(self.tools["glslang"].filename), "--version"], work, "glslang-version"
            )
            glslang_identity = next(
                (line.strip() for line in glslang.splitlines() if "Glslang Version:" in line),
                None,
            )
            if glslang_identity != self.tools["glslang"].identity:
                raise ShaderCompilerError("live glslang version is not the pinned release")
            spirv = self._run_tool(
                [str(self.tools["spirv-val"].filename), "--version"], work, "spirv-val-version"
            )
            spirv_identity = next(
                (line.strip() for line in spirv.splitlines() if line.startswith("SPIRV-Tools v")),
                None,
            )
            if spirv_identity != self.tools["spirv-val"].identity:
                raise ShaderCompilerError("live spirv-val version is not the pinned release")
            shadercross = self._run_tool(
                [str(self.tools["shadercross"].filename), "--help"], work, "shadercross-help"
            )
            if "Usage: shadercross" not in shadercross or "JSON" not in shadercross:
                raise ShaderCompilerError("live shadercross does not expose the pinned CLI")

    def cache_key(self, compiler_input: dict[str, Any], target: str) -> str:
        material = {
            "schema": CACHE_KEY_SCHEMA,
            "compiler_tool_version": COMPILER_TOOL_VERSION,
            "input": compiler_input,
            "target": {
                "format": target,
                "entrypoint": "main",
                "contract": self.lock["compiler_contract"],
            },
            "toolchain": {
                "toolchain_id": self.manifest["toolchain_id"],
                "lock_sha256": self.manifest["lock_sha256"],
                "platform": self.manifest["platform"],
                "components": self.manifest["components"],
                "executables": {
                    name: {
                        "sha256": tool.sha256,
                        "identity": tool.identity,
                    }
                    for name, tool in sorted(self.tools.items())
                },
            },
        }
        return sha256_bytes(canonical_json(material))


    @staticmethod
    def _reflection_interface(value: object, label: str) -> list[dict[str, Any]]:
        if not isinstance(value, list):
            raise ShaderCompilerError(f"shadercross {label} is not an array")
        result: list[dict[str, Any]] = []
        locations: set[int] = set()
        for item in value:
            if not isinstance(item, dict) or set(item) != {"name", "type", "location"}:
                raise ShaderCompilerError(f"shadercross {label} has invalid shape")
            if (
                not isinstance(item["name"], str)
                or item["type"] not in INTERFACE_TYPES
                or not isinstance(item["location"], int)
                or isinstance(item["location"], bool)
                or not 0 <= item["location"] < 4096
                or item["location"] in locations
            ):
                raise ShaderCompilerError(f"shadercross {label} has invalid value")
            locations.add(item["location"])
            result.append(dict(item))
        return sorted(result, key=lambda item: (item["location"], item["name"]))


    def _validate_reflection(
        self, stage: dict[str, Any], reflection_filename: Path
    ) -> dict[str, Any]:
        try:
            reflection = json.loads(reflection_filename.read_text(encoding="utf-8"))
        except (OSError, UnicodeError, json.JSONDecodeError) as error:
            raise ShaderCompilerError(f"invalid shadercross reflection: {error}") from error
        resource_keys = ("samplers", "storage_textures", "storage_buffers", "uniform_buffers")
        if not isinstance(reflection, dict) or set(reflection) != {
            *resource_keys,
            "inputs",
            "outputs",
        }:
            raise ShaderCompilerError("shadercross reflection has an unexpected shape")
        actual_resources = {key: reflection[key] for key in resource_keys}
        for key, actual in actual_resources.items():
            expected = stage["resources"][key]
            if (
                not isinstance(actual, int)
                or isinstance(actual, bool)
                or not 0 <= actual <= expected
            ):
                raise ShaderCompilerError(
                    f"{stage['stage']} active {key} reflection exceeds or does not "
                    f"fit the declared layout: declared={expected}, active={actual}"
                )
        actual_inputs = self._reflection_interface(reflection["inputs"], "inputs")
        actual_outputs = self._reflection_interface(reflection["outputs"], "outputs")
        expected_inputs = [
            {key: item[key] for key in ("name", "type", "location")}
            for item in stage["inputs"]
        ]
        expected_outputs = [
            {key: item[key] for key in ("name", "type", "location")}
            for item in stage["outputs"]
        ]
        for label, actual, expected in (
            ("inputs", actual_inputs, expected_inputs),
            ("outputs", actual_outputs, expected_outputs),
        ):
            expected_by_location = {item["location"]: item for item in expected}
            for item in actual:
                if expected_by_location.get(item["location"]) != item:
                    raise ShaderCompilerError(
                        f"{stage['stage']} reflected {label} are not a valid subset of "
                        f"the normalizer target: expected={expected}, got={actual}"
                    )
        return {
            **actual_resources,
            "inputs": actual_inputs,
            "outputs": actual_outputs,
        }


    @staticmethod
    def _validate_msl_resource_bindings(
        stage: dict[str, Any],
        sampler_targets: list[dict[str, Any]],
        reflection: dict[str, Any],
        filename: Path,
    ) -> None:
        text = filename.read_text(encoding="utf-8")

        def indices(kind: str) -> set[int]:
            return {
                int(match)
                for match in re.findall(rf"\[\[{re.escape(kind)}\(([0-9]+)\)\]\]", text)
            }

        texture_indices = indices("texture")
        sampler_indices = indices("sampler")
        buffer_indices = indices("buffer")
        if texture_indices != sampler_indices:
            raise ShaderCompilerError(
                f"{stage['stage']} MSL combined texture/sampler bindings differ: "
                f"textures={sorted(texture_indices)}, samplers={sorted(sampler_indices)}"
            )
        if len(texture_indices) != reflection["samplers"]:
            raise ShaderCompilerError(
                f"{stage['stage']} MSL sampler binding count does not match active "
                f"reflection: bindings={sorted(texture_indices)}, "
                f"active={reflection['samplers']}"
            )
        if any(index >= stage["resources"]["samplers"] for index in texture_indices):
            raise ShaderCompilerError(
                f"{stage['stage']} MSL sampler binding exceeds the declared layout: "
                f"declared={stage['resources']['samplers']}, "
                f"bindings={sorted(texture_indices)}"
            )
        declared_by_name = {
            target["physical_name"]: target["resource_index"]
            for target in sampler_targets
        }
        physical_bindings = {
            name: int(index)
            for name, index in re.findall(
                r"\b([A-Za-z_][A-Za-z0-9_]*)\s*"
                r"\[\[texture\(([0-9]+)\)\]\]",
                text,
            )
        }
        if len(physical_bindings) != len(texture_indices):
            raise ShaderCompilerError(
                f"{stage['stage']} MSL texture bindings do not have unique physical names"
            )
        for physical_name, index in physical_bindings.items():
            if declared_by_name.get(physical_name) != index:
                raise ShaderCompilerError(
                    f"{stage['stage']} MSL sampler {physical_name!r} does not match "
                    f"the declared physical slot {index}"
                )
        if len(buffer_indices) != reflection["uniform_buffers"]:
            raise ShaderCompilerError(
                f"{stage['stage']} MSL uniform-buffer binding count does not match "
                f"active reflection: bindings={sorted(buffer_indices)}, "
                f"active={reflection['uniform_buffers']}"
            )
        if any(
            index >= stage["resources"]["uniform_buffers"] for index in buffer_indices
        ):
            raise ShaderCompilerError(
                f"{stage['stage']} MSL uniform-buffer binding exceeds the declared "
                f"layout: declared={stage['resources']['uniform_buffers']}, "
                f"bindings={sorted(buffer_indices)}"
            )


    @staticmethod
    def _target_entrypoint(target: str, stage: str, filename: Path) -> str:
        if target != "msl":
            return "main"
        text = filename.read_text(encoding="utf-8")
        expression = re.compile(
            rf"\b{re.escape(stage)}\s+[A-Za-z_][A-Za-z0-9_<>]*\s+"
            r"([A-Za-z_][A-Za-z0-9_]*)\s*\("
        )
        match = expression.search(text)
        if not match:
            raise ShaderCompilerError(f"cannot find {stage} MSL entrypoint")
        return match.group(1)


    def _compile_into(
        self,
        compiler_input: dict[str, Any],
        input_root: Path,
        target: str,
        output_root: Path,
        cache_key: str,
    ) -> dict[str, Any]:
        sources_root = output_root / "sources"
        spirv_root = output_root / "spirv"
        reflection_root = output_root / "reflection"
        target_root = output_root / "targets" / target
        for directory in (sources_root, spirv_root, reflection_root, target_root):
            directory.mkdir(parents=True)
        payload_files: dict[str, dict[str, Any]] = {}
        stage_artifacts: list[dict[str, Any]] = []
        contract = self.lock["compiler_contract"]

        for stage in compiler_input["stages"]:
            stage_name = stage["stage"]
            suffix = STAGE_SUFFIX[stage_name]
            source_input = input_root / stage["source_file"]
            source_output = sources_root / f"{stage_name}.glsl"
            shutil.copyfile(source_input, source_output)
            spirv_output = spirv_root / f"{stage_name}.spv"
            try:
                self._run_tool(
                    [
                        str(self.tools["glslang"].filename),
                        *contract["glslang_arguments"],
                        "-S",
                        suffix,
                        "-o",
                        str(spirv_output),
                        str(source_output),
                    ],
                    output_root,
                    f"glslang-{stage_name}",
                )
            except ShaderCompilerError as error:
                diagnostic = str(error)
                raise ShaderSourceCompileError(
                    stage_name,
                    diagnostic,
                    map_glslang_diagnostics(
                        stage_name, source_output, diagnostic, compiler_input
                    ),
                ) from error
            spirv_bytes = spirv_output.read_bytes()
            if (
                len(spirv_bytes) < 20
                or len(spirv_bytes) > MAX_TARGET_BYTES
                or len(spirv_bytes) % 4 != 0
                or spirv_bytes[:4] != b"\x03\x02#\x07"
            ):
                raise ShaderCompilerError(f"{stage_name} compiler output is not bounded SPIR-V")
            self._run_tool(
                [
                    str(self.tools["spirv-val"].filename),
                    *contract["spirv_validation_arguments"],
                    str(spirv_output),
                ],
                output_root,
                f"spirv-val-{stage_name}",
            )
            reflection_output = reflection_root / f"{stage_name}.json"
            self._run_tool(
                [
                    str(self.tools["shadercross"].filename),
                    str(spirv_output),
                    "-s",
                    "SPIRV",
                    "-d",
                    "JSON",
                    "-t",
                    SHADERCROSS_STAGE[stage_name],
                    "-e",
                    "main",
                    "-o",
                    str(reflection_output),
                ],
                output_root,
                f"shadercross-reflect-{stage_name}",
            )
            reflection = self._validate_reflection(stage, reflection_output)
            reflection_output.write_bytes(pretty_json(reflection))

            if target == "spirv":
                target_output = spirv_output
            else:
                extension = "msl" if target == "msl" else "hlsl"
                target_output = target_root / f"{stage_name}.{extension}"
                command = [
                    str(self.tools["shadercross"].filename),
                    str(spirv_output),
                    "-s",
                    "SPIRV",
                    "-d",
                    target.upper(),
                    "-t",
                    SHADERCROSS_STAGE[stage_name],
                    "-e",
                    "main",
                ]
                if target == "msl":
                    command.extend(["--msl-version", contract["msl_version"]])
                command.extend(["-o", str(target_output)])
                self._run_tool(
                    command,
                    output_root,
                    f"shadercross-{target}-{stage_name}",
                )
                if target_output.stat().st_size <= 0 or target_output.stat().st_size > MAX_TARGET_BYTES:
                    raise ShaderCompilerError(f"{stage_name} {target} output exceeds its limit")
                target_output.read_text(encoding="utf-8")
                if target == "msl":
                    self._validate_msl_resource_bindings(
                        stage,
                        [
                            target
                            for target in compiler_input["sampler_targets"]
                            if target["stage"] == stage_name
                        ],
                        reflection,
                        target_output,
                    )
            target_entrypoint = self._target_entrypoint(target, stage_name, target_output)
            stage_artifacts.append(
                {
                    "stage": stage_name,
                    "source_sha256": stage["source_sha256"],
                    "spirv_sha256": sha256_file(spirv_output),
                    "target_format": target,
                    "target_entrypoint": target_entrypoint,
                    "target_sha256": sha256_file(target_output),
                    "declared_resources": stage["resources"],
                    "reflection": reflection,
                }
            )

        reflected_by_stage = {item["stage"]: item["reflection"] for item in stage_artifacts}
        vertex_outputs = {
            item["location"]: item for item in reflected_by_stage["vertex"]["outputs"]
        }
        for fragment_input in reflected_by_stage["fragment"]["inputs"]:
            if vertex_outputs.get(fragment_input["location"]) != fragment_input:
                raise ShaderCompilerError(
                    "compiled fragment input does not match the compiled vertex output at "
                    f"location {fragment_input['location']}"
                )

        resolved_input_filename = output_root / "input.json"
        resolved_input_filename.write_bytes(pretty_json(compiler_input))
        for filename in sorted(output_root.rglob("*")):
            if not filename.is_file() or filename.name.endswith((".stdout", ".stderr")):
                continue
            relative = filename.relative_to(output_root).as_posix()
            payload_files[relative] = {
                "size": filename.stat().st_size,
                "sha256": sha256_file(filename),
            }
        for log_filename in output_root.glob("*.stdout"):
            log_filename.unlink()
        for log_filename in output_root.glob("*.stderr"):
            log_filename.unlink()

        provenance = {
            "toolchain_id": self.manifest["toolchain_id"],
            "lock_sha256": self.manifest["lock_sha256"],
            "platform": self.manifest["platform"],
            "build": self.manifest["build"],
            "components": self.manifest["components"],
            "executables": {
                name: {"sha256": tool.sha256, "identity": tool.identity}
                for name, tool in sorted(self.tools.items())
            },
        }
        artifact = {
            "schema": ARTIFACT_SCHEMA,
            "compiler_tool_version": COMPILER_TOOL_VERSION,
            "cache_key": cache_key,
            "target": {
                "format": target,
                "contract": contract,
            },
            "input": compiler_input,
            "toolchain": provenance,
            "stages": stage_artifacts,
            "files": payload_files,
        }
        artifact["artifact_manifest_hash"] = sha256_bytes(canonical_json(artifact))
        (output_root / "artifact.json").write_bytes(pretty_json(artifact))
        return artifact


    @staticmethod
    def verify_bundle(output_root: Path, expected_key: str | None = None) -> dict[str, Any]:
        if output_root.is_symlink() or not output_root.is_dir():
            raise ShaderCompilerError("artifact root is not a regular directory")
        resolved_root = output_root.resolve()
        artifact_filename = output_root / "artifact.json"
        artifact = read_json(artifact_filename, ARTIFACT_SCHEMA)
        cache_key = artifact.get("cache_key")
        if not isinstance(cache_key, str) or not SHA256_RE.fullmatch(cache_key):
            raise ShaderCompilerError("artifact has an invalid cache key")
        if expected_key is not None and cache_key != expected_key:
            raise ShaderCompilerError("artifact cache key does not match the request")
        recorded_hash = artifact.get("artifact_manifest_hash")
        if not isinstance(recorded_hash, str) or not SHA256_RE.fullmatch(recorded_hash):
            raise ShaderCompilerError("artifact has an invalid manifest hash")
        unhashed = dict(artifact)
        del unhashed["artifact_manifest_hash"]
        if sha256_bytes(canonical_json(unhashed)) != recorded_hash:
            raise ShaderCompilerError("artifact manifest hash mismatch")
        files = artifact.get("files")
        if not isinstance(files, dict):
            raise ShaderCompilerError("artifact file table is invalid")
        expected_files = {"artifact.json"}
        for relative_name, record in files.items():
            if not isinstance(relative_name, str) or not isinstance(record, dict):
                raise ShaderCompilerError("artifact file record is invalid")
            relative = PurePosixPath(relative_name)
            if (
                "\\" in relative_name
                or ":" in relative_name
                or relative.is_absolute()
                or ".." in relative.parts
                or not relative.parts
                or relative.as_posix() != relative_name
            ):
                raise ShaderCompilerError("artifact contains an unsafe file path")
            filename = output_root.joinpath(*relative.parts)
            resolved = filename.resolve()
            if resolved_root not in resolved.parents:
                raise ShaderCompilerError("artifact payload escapes its directory")
            if filename.is_symlink() or not filename.is_file():
                raise ShaderCompilerError(f"artifact payload is missing: {relative_name}")
            if record != {"size": filename.stat().st_size, "sha256": sha256_file(filename)}:
                raise ShaderCompilerError(f"artifact payload hash mismatch: {relative_name}")
            expected_files.add(relative_name)
        actual_files: set[str] = set()
        for filename in output_root.rglob("*"):
            relative_name = filename.relative_to(output_root).as_posix()
            if filename.is_symlink():
                raise ShaderCompilerError(f"artifact contains a symbolic link: {relative_name}")
            if filename.is_file():
                actual_files.add(relative_name)
            elif not filename.is_dir():
                raise ShaderCompilerError(f"artifact contains a special file: {relative_name}")
        if actual_files != expected_files:
            unexpected = sorted(actual_files - expected_files)
            missing = sorted(expected_files - actual_files)
            raise ShaderCompilerError(
                f"artifact file set mismatch: unexpected={unexpected}, missing={missing}"
            )
        return artifact


    def compile(
        self,
        input_filename: Path,
        target: str,
        output: Path | None,
        cache_directory: Path | None,
        repair_cache: bool,
    ) -> tuple[dict[str, Any], Path, bool, Path | None]:
        compiler_input, input_root = load_compiler_input(input_filename)
        cache_key = self.cache_key(compiler_input, target)
        if (output is None) == (cache_directory is None):
            raise ShaderCompilerError("select exactly one of output or cache directory")
        output_root = output.resolve() if output else cache_directory.resolve() / cache_key
        output_root.parent.mkdir(parents=True, exist_ok=True)
        quarantined: Path | None = None
        if output_root.exists():
            try:
                artifact = self.verify_bundle(output_root, cache_key)
                return artifact, output_root, True, None
            except ShaderCompilerError:
                if not (cache_directory is not None and repair_cache):
                    raise
                quarantined = output_root.with_name(
                    f"{output_root.name}.corrupt.{uuid.uuid4().hex}"
                )
                os.replace(output_root, quarantined)
        temporary = Path(
            tempfile.mkdtemp(prefix=f".{output_root.name}.tmp.", dir=output_root.parent)
        )
        try:
            artifact = self._compile_into(
                compiler_input, input_root, target, temporary, cache_key
            )
            self.verify_bundle(temporary, cache_key)
            os.replace(temporary, output_root)
            return artifact, output_root, False, quarantined
        except BaseException:
            shutil.rmtree(temporary, ignore_errors=True)
            raise


def parser() -> argparse.ArgumentParser:
    value = argparse.ArgumentParser(description=__doc__)
    value.add_argument(
        "--lock",
        type=Path,
        default=repo_root_from_script() / "tools/shaderc/toolchain.lock.json",
    )
    subparsers = value.add_subparsers(dest="command", required=True)
    compile_parser = subparsers.add_parser("compile")
    compile_parser.add_argument("--toolchain", type=Path, required=True)
    compile_parser.add_argument("--input", type=Path, required=True)
    compile_parser.add_argument("--target", choices=("spirv", "msl", "hlsl"), required=True)
    destination = compile_parser.add_mutually_exclusive_group(required=True)
    destination.add_argument("--output", type=Path)
    destination.add_argument("--cache", type=Path)
    compile_parser.add_argument("--repair-cache", action="store_true")
    compile_parser.add_argument("--timeout", type=int, default=30)
    verify_toolchain = subparsers.add_parser("verify-toolchain")
    verify_toolchain.add_argument("--toolchain", type=Path, required=True)
    verify_toolchain.add_argument("--timeout", type=int, default=30)
    verify = subparsers.add_parser("verify")
    verify.add_argument("--artifact", type=Path, required=True)
    return value


def main(argv: Sequence[str] | None = None) -> int:
    args = parser().parse_args(argv)
    try:
        if args.command == "verify":
            artifact = Compiler.verify_bundle(args.artifact.resolve())
            print(
                json.dumps(
                    {
                        "status": "verified",
                        "cache_key": artifact["cache_key"],
                        "artifact": str(args.artifact),
                    },
                    sort_keys=True,
                )
            )
            return 0
        if args.command == "verify-toolchain":
            compiler = Compiler(
                args.toolchain.resolve(), args.lock.resolve(), args.timeout
            )
            print(
                json.dumps(
                    {
                        "status": "verified",
                        "toolchain_id": compiler.manifest["toolchain_id"],
                        "platform": compiler.manifest["platform"],
                        "executables": {
                            name: {
                                "identity": tool.identity,
                                "sha256": tool.sha256,
                            }
                            for name, tool in sorted(compiler.tools.items())
                        },
                    },
                    sort_keys=True,
                )
            )
            return 0
        compiler = Compiler(args.toolchain.resolve(), args.lock.resolve(), args.timeout)
        artifact, output, cache_hit, quarantined = compiler.compile(
            args.input.resolve(),
            args.target,
            args.output,
            args.cache,
            args.repair_cache,
        )
        print(
            json.dumps(
                {
                    "status": "cache-hit" if cache_hit else "compiled",
                    "cache_key": artifact["cache_key"],
                    "artifact_manifest_hash": artifact["artifact_manifest_hash"],
                    "output": str(output),
                    "quarantined": str(quarantined) if quarantined else None,
                },
                sort_keys=True,
            )
        )
        return 0
    except (OSError, UnicodeError, subprocess.SubprocessError, ShaderCompilerError) as error:
        print(f"tome-shaderc error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
