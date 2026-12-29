#!/usr/bin/env python3
"""Verify pinned archives and build the isolated R12d shader host toolchain."""

from __future__ import annotations

import argparse
import hashlib
import inspect
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path, PurePosixPath
from typing import Any, Sequence


LOCK_SCHEMA = "te4-shader-toolchain-lock-v1"
MANIFEST_SCHEMA = "te4-shader-toolchain-manifest-v1"
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
REVISION_RE = re.compile(r"^[0-9a-f]{40}$")
VERSION_RE = re.compile(r"^[0-9]+(?:\.[0-9]+){1,3}$")
EXPECTED_COMPILER_CONTRACT = {
    "glslang_arguments": ["-V", "--target-env", "vulkan1.0", "-e", "main"],
    "msl_version": "2.0.0",
    "shadercross_cull_unused_bindings": False,
    "spirv_validation_arguments": ["--target-env", "vulkan1.0"],
    "target_environment": "vulkan1.0",
}


class ToolchainError(RuntimeError):
    pass


def repo_root_from_script() -> Path:
    return Path(__file__).resolve().parents[2]


def sha256_file(filename: Path) -> str:
    digest = hashlib.sha256()
    with filename.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def canonical_json(value: object) -> bytes:
    return (
        json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        + "\n"
    ).encode("utf-8")


def load_lock(filename: Path) -> dict[str, Any]:
    try:
        value = json.loads(filename.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ToolchainError(f"cannot read toolchain lock {filename}: {error}") from error
    if (
        not isinstance(value, dict)
        or value.get("schema") != LOCK_SCHEMA
        or set(value) != {
            "schema",
            "toolchain_id",
            "build",
            "components",
            "compiler_contract",
        }
    ):
        raise ToolchainError(f"unsupported toolchain lock schema in {filename}")
    if not isinstance(value.get("toolchain_id"), str) or not value["toolchain_id"]:
        raise ToolchainError("toolchain lock has an invalid ID")
    if value.get("compiler_contract") != EXPECTED_COMPILER_CONTRACT:
        raise ToolchainError("toolchain lock has an unsupported compiler contract")
    build = value.get("build")
    if not isinstance(build, dict) or set(build) != {
        "cmake_minimum",
        "cmake_version",
        "configuration",
        "forced_build_versions",
        "ninja_version",
        "source_date_epoch",
    }:
        raise ToolchainError("toolchain lock has an invalid build record")
    for key in ("cmake_minimum", "cmake_version"):
        if not isinstance(build[key], str) or not VERSION_RE.fullmatch(build[key]):
            raise ToolchainError(f"toolchain lock has an invalid {key}")
    if (
        not isinstance(build["ninja_version"], str)
        or not re.fullmatch(r"[A-Za-z0-9._+-]+", build["ninja_version"])
    ):
        raise ToolchainError("toolchain lock has an invalid ninja_version")
    if build["configuration"] != "Release" or build["source_date_epoch"] != 0:
        raise ToolchainError("toolchain lock has an unsupported build configuration")
    forced = build["forced_build_versions"]
    if (
        not isinstance(forced, dict)
        or set(forced) != {"spirv-tools"}
        or not isinstance(forced["spirv-tools"], str)
        or not REVISION_RE.fullmatch(forced["spirv-tools"])
    ):
        raise ToolchainError("toolchain lock has an invalid forced build version")
    components = value.get("components")
    if not isinstance(components, list) or not components:
        raise ToolchainError("toolchain lock has no components")
    names: set[str] = set()
    for component in components:
        if not isinstance(component, dict):
            raise ToolchainError("toolchain component must be an object")
        name = component.get("name")
        archive = component.get("archive")
        if not isinstance(name, str) or not name or name in names:
            raise ToolchainError(f"invalid or duplicate toolchain component: {name!r}")
        names.add(name)
        for key in ("repository", "revision", "version"):
            if not isinstance(component.get(key), str) or not component[key]:
                raise ToolchainError(f"{name}: missing {key}")
        if not component["repository"].startswith("https://github.com/"):
            raise ToolchainError(f"{name}: repository must be an official HTTPS URL")
        if not REVISION_RE.fullmatch(component["revision"]):
            raise ToolchainError(f"{name}: invalid source revision")
        if not isinstance(archive, dict):
            raise ToolchainError(f"{name}: missing archive record")
        if not SHA256_RE.fullmatch(str(archive.get("sha256", ""))):
            raise ToolchainError(f"{name}: invalid archive SHA-256")
        for key in ("filename", "source_directory", "url"):
            if not isinstance(archive.get(key), str) or not archive[key]:
                raise ToolchainError(f"{name}: missing archive {key}")
        archive_filename = PurePosixPath(archive["filename"])
        if (
            archive_filename.is_absolute()
            or ".." in archive_filename.parts
            or len(archive_filename.parts) != 1
        ):
            raise ToolchainError(f"{name}: unsafe archive filename")
        if not archive["url"].startswith("https://codeload.github.com/"):
            raise ToolchainError(f"{name}: archive must use the pinned codeload URL")
        source_directory = PurePosixPath(archive["source_directory"])
        if source_directory.is_absolute() or ".." in source_directory.parts or len(source_directory.parts) != 1:
            raise ToolchainError(f"{name}: unsafe source directory")
        license_record = component.get("license")
        if not isinstance(license_record, dict) or set(license_record) != {
            "expression",
            "file",
        }:
            raise ToolchainError(f"{name}: invalid license record")
        if not isinstance(license_record["file"], str) or not license_record["file"]:
            raise ToolchainError(f"{name}: invalid license file")
        license_path = PurePosixPath(license_record["file"])
        if (
            not isinstance(license_record["expression"], str)
            or not license_record["expression"]
            or license_path.is_absolute()
            or ".." in license_path.parts
            or not license_path.parts
        ):
            raise ToolchainError(f"{name}: invalid license metadata")
    required = {
        "glslang",
        "spirv-tools",
        "spirv-headers",
        "spirv-cross",
        "sdl",
        "sdl-shadercross",
    }
    if names != required:
        raise ToolchainError(f"toolchain component set mismatch: {sorted(names)}")
    mapped = component_map(value)
    if build["forced_build_versions"]["spirv-tools"] != mapped["spirv-tools"]["revision"]:
        raise ToolchainError("forced SPIRV-Tools version does not match its source revision")
    shadercross_submodules = mapped["sdl-shadercross"].get("submodule_revisions")
    expected_submodules = {
        "spirv-cross": mapped["spirv-cross"]["revision"],
        "spirv-headers": mapped["spirv-headers"]["revision"],
        "spirv-tools": mapped["spirv-tools"]["revision"],
    }
    if shadercross_submodules != expected_submodules:
        raise ToolchainError("SDL_shadercross submodule pins do not match locked sources")
    return value


def component_map(lock: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {component["name"]: component for component in lock["components"]}


def verify_archives(lock: dict[str, Any], archives_directory: Path) -> None:
    for component in lock["components"]:
        archive = component["archive"]
        filename = archives_directory / archive["filename"]
        if not filename.is_file():
            raise ToolchainError(f"missing pinned archive: {filename}")
        actual = sha256_file(filename)
        if actual != archive["sha256"]:
            raise ToolchainError(
                f"{component['name']}: archive SHA-256 mismatch: "
                f"expected {archive['sha256']}, got {actual}"
            )
        print(f"verified {component['name']}: {actual}")


def safe_extract(archive_filename: Path, destination: Path, expected_root: str) -> None:
    destination_resolved = destination.resolve()
    with tarfile.open(archive_filename, mode="r:gz") as archive:
        members = archive.getmembers()
        if not members:
            raise ToolchainError(f"empty archive: {archive_filename}")
        for member in members:
            member_path = PurePosixPath(member.name)
            if (
                member_path.is_absolute()
                or ".." in member_path.parts
                or not member_path.parts
                or member_path.parts[0] != expected_root
                or member.issym()
                or member.islnk()
                or member.isdev()
                or not (member.isfile() or member.isdir())
            ):
                raise ToolchainError(
                    f"unsafe member in {archive_filename.name}: {member.name}"
                )
            resolved = (destination / Path(*member_path.parts)).resolve()
            if resolved != destination_resolved and destination_resolved not in resolved.parents:
                raise ToolchainError(
                    f"archive member escapes destination: {member.name}"
                )
        if "filter" in inspect.signature(archive.extractall).parameters:
            archive.extractall(destination, members=members, filter="data")
        else:
            archive.extractall(destination, members=members)


def run(command: Sequence[str], *, environment: dict[str, str] | None = None) -> None:
    print("+ " + " ".join(command), flush=True)
    process = subprocess.run(command, check=False, env=environment)
    if process.returncode != 0:
        raise ToolchainError(
            f"command failed with exit status {process.returncode}: {command[0]}"
        )


def capture(command: Sequence[str], *, environment: dict[str, str]) -> str:
    process = subprocess.run(
        command,
        check=False,
        env=environment,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=30,
    )
    if process.returncode != 0:
        raise ToolchainError(f"tool identity probe failed: {' '.join(command)}")
    return process.stdout.replace("\r\n", "\n").strip()


def cmake_configure(
    cmake: str,
    source: Path,
    build: Path,
    install: Path,
    common: Sequence[str],
    options: Sequence[str],
    environment: dict[str, str],
) -> None:
    run(
        [
            cmake,
            "-S",
            str(source),
            "-B",
            str(build),
            *common,
            f"-DCMAKE_INSTALL_PREFIX={install}",
            *options,
        ],
        environment=environment,
    )


def cmake_install(
    cmake: str, build: Path, parallel: int, environment: dict[str, str]
) -> None:
    run(
        [cmake, "--build", str(build), "--target", "install", "--parallel", str(parallel)],
        environment=environment,
    )


def cmake_build_target(
    cmake: str,
    build: Path,
    target: str,
    parallel: int,
    environment: dict[str, str],
) -> None:
    run(
        [cmake, "--build", str(build), "--target", target, "--parallel", str(parallel)],
        environment=environment,
    )


def executable_name(name: str) -> str:
    return name + (".exe" if os.name == "nt" else "")


def first_matching_line(output: str, pattern: str, label: str) -> str:
    expression = re.compile(pattern)
    for line in output.splitlines():
        if expression.search(line):
            return line.strip()
    raise ToolchainError(f"{label} identity output did not match {pattern!r}")


def numeric_version(value: str) -> tuple[int, ...]:
    if not VERSION_RE.fullmatch(value):
        raise ToolchainError(f"invalid numeric tool version: {value!r}")
    return tuple(int(part) for part in value.split("."))


def build_toolchain(
    lock_filename: Path,
    lock: dict[str, Any],
    archives_directory: Path,
    output_directory: Path,
    cmake: str,
    ninja: str | None,
    parallel: int,
    macos_deployment_target: str,
) -> None:
    if output_directory.exists():
        raise ToolchainError(
            f"refusing to overwrite existing toolchain directory: {output_directory}"
        )
    verify_archives(lock, archives_directory)
    output_directory.mkdir(parents=True)
    workspace_root = output_directory / ".work"
    source_root = workspace_root / "source"
    build_root = workspace_root / "build"
    install_root = workspace_root / "install"
    license_root = output_directory / "licenses"
    workspace_root.mkdir()
    source_root.mkdir()
    build_root.mkdir()
    install_root.mkdir()
    license_root.mkdir()

    components = component_map(lock)
    for component in lock["components"]:
        archive = component["archive"]
        safe_extract(
            archives_directory / archive["filename"],
            source_root,
            archive["source_directory"],
        )
        license_source = source_root / archive["source_directory"] / component["license"]["file"]
        if not license_source.is_file():
            raise ToolchainError(f"{component['name']}: missing declared license file")
        component_license_root = license_root / component["name"]
        component_license_root.mkdir()
        shutil.copy2(license_source, component_license_root / license_source.name)

    environment = os.environ.copy()
    environment.update(
        {
            "LC_ALL": "C",
            "LANG": "C",
            "SOURCE_DATE_EPOCH": str(lock["build"]["source_date_epoch"]),
            "FORCED_BUILD_VERSION_DESCRIPTION": lock["build"][
                "forced_build_versions"
            ]["spirv-tools"],
        }
    )
    cmake_identity = first_matching_line(
        capture([cmake, "--version"], environment=environment),
        r"^cmake version ",
        "cmake",
    )
    cmake_match = re.fullmatch(r"cmake version ([0-9]+(?:\.[0-9]+){1,3})", cmake_identity)
    if (
        not cmake_match
        or numeric_version(cmake_match.group(1))
        < numeric_version(lock["build"]["cmake_minimum"])
        or cmake_match.group(1) != lock["build"]["cmake_version"]
    ):
        raise ToolchainError(
            f"CMake must be exactly {lock['build']['cmake_version']} "
            f"(minimum {lock['build']['cmake_minimum']})"
        )
    if not ninja:
        raise ToolchainError("the pinned Ninja generator is required")
    ninja_identity = capture([ninja, "--version"], environment=environment)
    if ninja_identity != lock["build"]["ninja_version"]:
        raise ToolchainError(
            f"Ninja must be exactly {lock['build']['ninja_version']}"
        )
    common = [f"-DCMAKE_BUILD_TYPE={lock['build']['configuration']}"]
    if ninja:
        common.extend(["-G", "Ninja", f"-DCMAKE_MAKE_PROGRAM={ninja}"])
    if platform.system() == "Darwin":
        common.append(f"-DCMAKE_OSX_DEPLOYMENT_TARGET={macos_deployment_target}")

    def source(name: str) -> Path:
        return source_root / components[name]["archive"]["source_directory"]

    sdl_install = install_root / "sdl"
    cmake_configure(
        cmake,
        source("sdl"),
        build_root / "sdl",
        sdl_install,
        common,
        [
            "-DSDL_SHARED=OFF",
            "-DSDL_STATIC=ON",
            "-DSDL_TEST_LIBRARY=OFF",
            "-DSDL_TESTS=OFF",
            "-DSDL_EXAMPLES=OFF",
            "-DSDL_INSTALL=ON",
            "-DSDL_INSTALL_TESTS=OFF",
        ],
        environment,
    )
    cmake_install(cmake, build_root / "sdl", parallel, environment)

    glslang_install = install_root / "glslang"
    cmake_configure(
        cmake,
        source("glslang"),
        build_root / "glslang",
        glslang_install,
        common,
        [
            "-DBUILD_SHARED_LIBS=OFF",
            "-DENABLE_OPT=OFF",
            "-DENABLE_HLSL=OFF",
            "-DGLSLANG_TESTS=OFF",
            "-DGLSLANG_ENABLE_INSTALL=ON",
        ],
        environment,
    )
    cmake_install(cmake, build_root / "glslang", parallel, environment)

    spirv_tools_install = install_root / "spirv-tools"
    cmake_configure(
        cmake,
        source("spirv-tools"),
        build_root / "spirv-tools",
        spirv_tools_install,
        common,
        [
            f"-DSPIRV-Headers_SOURCE_DIR={source('spirv-headers')}",
            "-DBUILD_SHARED_LIBS=OFF",
            "-DSPIRV_TOOLS_BUILD_STATIC=ON",
            "-DSPIRV_SKIP_TESTS=ON",
            "-DSPIRV_BUILD_FUZZER=OFF",
            "-DSPIRV_BUILD_COMPRESSION=OFF",
            "-DSPIRV_WERROR=OFF",
            "-DSKIP_SPIRV_TOOLS_INSTALL=ON",
        ],
        environment,
    )
    cmake_build_target(
        cmake, build_root / "spirv-tools", "spirv-val", parallel, environment
    )

    spirv_cross_install = install_root / "spirv-cross"
    cmake_configure(
        cmake,
        source("spirv-cross"),
        build_root / "spirv-cross",
        spirv_cross_install,
        common,
        [
            "-DSPIRV_CROSS_STATIC=ON",
            "-DSPIRV_CROSS_SHARED=OFF",
            "-DSPIRV_CROSS_CLI=OFF",
            "-DSPIRV_CROSS_ENABLE_TESTS=OFF",
            "-DSPIRV_CROSS_ENABLE_CPP=OFF",
            "-DSPIRV_CROSS_ENABLE_UTIL=OFF",
            "-DSPIRV_CROSS_SKIP_INSTALL=OFF",
        ],
        environment,
    )
    cmake_install(cmake, build_root / "spirv-cross", parallel, environment)

    shadercross_install = install_root / "shadercross"
    cmake_configure(
        cmake,
        source("sdl-shadercross"),
        build_root / "shadercross",
        shadercross_install,
        common,
        [
            f"-DCMAKE_PREFIX_PATH={sdl_install};{spirv_cross_install}",
            "-DSDLSHADERCROSS_DXC=OFF",
            "-DSDLSHADERCROSS_SHARED=OFF",
            "-DSDLSHADERCROSS_STATIC=ON",
            "-DSDLSHADERCROSS_SPIRVCROSS_SHARED=OFF",
            "-DSDLSHADERCROSS_VENDORED=OFF",
            "-DSDLSHADERCROSS_CLI=ON",
            "-DSDLSHADERCROSS_CLI_STATIC=ON",
            "-DSDLSHADERCROSS_INSTALL=ON",
            "-DSDLSHADERCROSS_TESTS=OFF",
        ],
        environment,
    )
    cmake_install(cmake, build_root / "shadercross", parallel, environment)

    built_executables = {
        "glslang": glslang_install / "bin" / executable_name("glslang"),
        "spirv-val": build_root / "spirv-tools" / "tools" / executable_name("spirv-val"),
        "shadercross": shadercross_install / "bin" / executable_name("shadercross"),
    }
    for name, filename in built_executables.items():
        if not filename.is_file():
            raise ToolchainError(f"build did not produce {name}: {filename}")
    bin_root = output_directory / "bin"
    bin_root.mkdir()
    executable_paths: dict[str, Path] = {}
    for name, filename in built_executables.items():
        installed = bin_root / executable_name(name)
        shutil.copy2(filename, installed)
        executable_paths[name] = installed
    glslang_version = first_matching_line(
        capture([str(executable_paths["glslang"]), "--version"], environment=environment),
        r"Glslang Version:.*16\.4\.0",
        "glslang",
    )
    spirv_version = first_matching_line(
        capture([str(executable_paths["spirv-val"]), "--version"], environment=environment),
        r"SPIRV-Tools v2026\.2 .*0539c81",
        "spirv-val",
    )
    shadercross_help = capture(
        [str(executable_paths["shadercross"]), "--help"], environment=environment
    )
    if "Usage: shadercross" not in shadercross_help or "JSON" not in shadercross_help:
        raise ToolchainError("shadercross identity probe does not expose required CLI")

    lock_sha256 = sha256_file(lock_filename)
    manifest = {
        "schema": MANIFEST_SCHEMA,
        "toolchain_id": lock["toolchain_id"],
        "lock_sha256": lock_sha256,
        "platform": {
            "system": platform.system(),
            "machine": platform.machine(),
        },
        "build": {
            "configuration": lock["build"]["configuration"],
            "source_date_epoch": lock["build"]["source_date_epoch"],
            "cmake": cmake_identity,
            "generator": "Ninja",
            "ninja": ninja_identity,
        },
        "components": {
            component["name"]: {
                "version": component["version"],
                "revision": component["revision"],
                "archive_sha256": component["archive"]["sha256"],
                "license": component["license"],
            }
            for component in lock["components"]
        },
        "executables": {
            "glslang": {
                "path": executable_paths["glslang"].relative_to(output_directory).as_posix(),
                "sha256": sha256_file(executable_paths["glslang"]),
                "identity": glslang_version,
            },
            "spirv-val": {
                "path": executable_paths["spirv-val"].relative_to(output_directory).as_posix(),
                "sha256": sha256_file(executable_paths["spirv-val"]),
                "identity": spirv_version,
            },
            "shadercross": {
                "path": executable_paths["shadercross"].relative_to(output_directory).as_posix(),
                "sha256": sha256_file(executable_paths["shadercross"]),
                "identity": "SDL_shadercross 3.0.0+e55cf5e CLI",
            },
        },
        "compiler_contract": lock["compiler_contract"],
    }
    (output_directory / "toolchain.json").write_bytes(canonical_json(manifest))
    shutil.rmtree(workspace_root)
    print(f"wrote {output_directory / 'toolchain.json'}")


def parser() -> argparse.ArgumentParser:
    value = argparse.ArgumentParser(description=__doc__)
    value.add_argument(
        "--lock",
        type=Path,
        default=repo_root_from_script() / "tools/shaderc/toolchain.lock.json",
    )
    subparsers = value.add_subparsers(dest="command", required=True)
    verify = subparsers.add_parser("verify-archives")
    verify.add_argument("--archives", type=Path, required=True)
    listing = subparsers.add_parser("list-downloads")
    listing.add_argument("--json", action="store_true")
    build = subparsers.add_parser("build")
    build.add_argument("--archives", type=Path, required=True)
    build.add_argument("--output", type=Path, required=True)
    build.add_argument("--cmake", default=shutil.which("cmake"))
    build.add_argument("--ninja", default=shutil.which("ninja"))
    build.add_argument("--parallel", type=int, default=max(1, os.cpu_count() or 1))
    build.add_argument("--macos-deployment-target", default="11.0")
    return value


def main(argv: Sequence[str] | None = None) -> int:
    args = parser().parse_args(argv)
    try:
        lock_filename = args.lock.resolve()
        lock = load_lock(lock_filename)
        if args.command == "list-downloads":
            downloads = [
                {
                    "name": component["name"],
                    "filename": component["archive"]["filename"],
                    "url": component["archive"]["url"],
                    "sha256": component["archive"]["sha256"],
                }
                for component in lock["components"]
            ]
            if args.json:
                print(json.dumps(downloads, indent=2, sort_keys=True))
            else:
                for download in downloads:
                    print(
                        f"{download['sha256']}  {download['filename']}  {download['url']}"
                    )
            return 0
        archives_directory = args.archives.resolve()
        if args.command == "verify-archives":
            verify_archives(lock, archives_directory)
            return 0
        if not args.cmake:
            raise ToolchainError("cmake is required; pass --cmake with an absolute path")
        if args.parallel < 1 or args.parallel > 256:
            raise ToolchainError("--parallel must be between 1 and 256")
        build_toolchain(
            lock_filename,
            lock,
            archives_directory,
            args.output.resolve(),
            str(Path(args.cmake).resolve()),
            str(Path(args.ninja).resolve()) if args.ninja else None,
            args.parallel,
            args.macos_deployment_target,
        )
        return 0
    except (OSError, subprocess.SubprocessError, tarfile.TarError, ToolchainError) as error:
        print(f"shader toolchain error: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
