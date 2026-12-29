from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
SHADERC_ROOT = REPO_ROOT / "tools" / "shaderc"
sys.path.insert(0, str(SHADERC_ROOT))

import tome_shaderc  # noqa: E402


FAKE_TOOL = r'''#!/usr/bin/env python3
import hashlib
import json
import sys
from pathlib import Path

name = Path(sys.argv[0]).name
if name == "glslang":
    if "--version" in sys.argv:
        print("Glslang Version: 11:16.4.0")
        raise SystemExit(0)
    output = Path(sys.argv[sys.argv.index("-o") + 1])
    source = Path(sys.argv[-1]).read_bytes()
    if b"TE4_FORCE_ORIGINAL_GLSLANG_ERROR" in source:
        print("ERROR: 0:7: forced original-source failure", file=sys.stderr)
        raise SystemExit(1)
    if b"TE4_FORCE_GENERATED_GLSLANG_ERROR" in source:
        print("ERROR: 1:3: forced generated-source failure", file=sys.stderr)
        raise SystemExit(1)
    output.write_bytes(b"\x03\x02#\x07" + hashlib.sha256(source).digest()[:16])
    raise SystemExit(0)
if name == "spirv-val":
    if "--version" in sys.argv:
        print("SPIRV-Tools v2026.2 0539c81f69a3daeb706fd3477dca61435b475156")
        raise SystemExit(0)
    raw = Path(sys.argv[-1]).read_bytes()
    raise SystemExit(0 if raw[:4] == b"\x03\x02#\x07" else 1)
if name == "shadercross":
    if "--help" in sys.argv:
        print("Usage: shadercross <input> [options]\nDestination values: MSL HLSL JSON")
        raise SystemExit(0)
    destination = sys.argv[sys.argv.index("-d") + 1]
    stage = sys.argv[sys.argv.index("-t") + 1]
    output = Path(sys.argv[sys.argv.index("-o") + 1])
    if destination == "JSON":
        output.write_text(json.dumps({
            "samplers": 0,
            "storage_textures": 0,
            "storage_buffers": 0,
            "uniform_buffers": 0,
            "inputs": [],
            "outputs": [],
        }), encoding="utf-8")
    elif destination == "MSL":
        output.write_text(f"{stage} float4 main0() {{ return float4(0.0); }}\n", encoding="utf-8")
    else:
        output.write_text("float4 main() : SV_Target { return 0; }\n", encoding="utf-8")
    raise SystemExit(0)
raise SystemExit(2)
'''


class TomeShaderCompilerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="te4-shaderc-test-")
        self.root = Path(self.temporary.name)
        self.lock_filename = REPO_ROOT / "tools/shaderc/toolchain.lock.json"
        self.lock = json.loads(self.lock_filename.read_text(encoding="utf-8"))
        self.toolchain_root = self.root / "toolchain"
        bin_root = self.toolchain_root / "bin"
        bin_root.mkdir(parents=True)
        executable_records = {}
        identities = {
            "glslang": "Glslang Version: 11:16.4.0",
            "spirv-val": (
                "SPIRV-Tools v2026.2 "
                "0539c81f69a3daeb706fd3477dca61435b475156"
            ),
            "shadercross": "SDL_shadercross 3.0.0+e55cf5e CLI",
        }
        for name in ("glslang", "spirv-val", "shadercross"):
            filename = bin_root / name
            filename.write_text(FAKE_TOOL, encoding="utf-8")
            filename.chmod(0o755)
            executable_records[name] = {
                "path": f"bin/{name}",
                "sha256": tome_shaderc.sha256_file(filename),
                "identity": identities[name],
            }
        components = {
            component["name"]: {
                "version": component["version"],
                "revision": component["revision"],
                "archive_sha256": component["archive"]["sha256"],
                "license": component["license"],
            }
            for component in self.lock["components"]
        }
        manifest = {
            "schema": tome_shaderc.TOOLCHAIN_SCHEMA,
            "toolchain_id": self.lock["toolchain_id"],
            "lock_sha256": tome_shaderc.sha256_file(self.lock_filename),
            "platform": {"system": "TestOS", "machine": "test64"},
            "build": {
                "configuration": "Release",
                "source_date_epoch": 0,
                "cmake": f"cmake version {self.lock['build']['cmake_version']}",
                "generator": "Ninja",
                "ninja": self.lock["build"]["ninja_version"],
            },
            "components": components,
            "executables": executable_records,
            "compiler_contract": self.lock["compiler_contract"],
        }
        self.toolchain_manifest = self.toolchain_root / "toolchain.json"
        self.toolchain_manifest.write_bytes(tome_shaderc.canonical_json(manifest))
        self.input_root = self.root / "input"
        self.input_root.mkdir()
        (self.input_root / "original.frag").write_text(
            "void main() { gl_FragColor = vec4(1.0); }\n", encoding="utf-8"
        )
        (self.input_root / "normalized.vert").write_text(
            "#version 450\nvoid main() {}\n", encoding="utf-8"
        )
        (self.input_root / "normalized.frag").write_text(
            "#version 450\nvoid main() {}\n", encoding="utf-8"
        )
        empty_resources = {
            "samplers": 0,
            "storage_textures": 0,
            "storage_buffers": 0,
            "uniform_buffers": 0,
        }
        self.descriptor = {
            "schema": tome_shaderc.INPUT_SCHEMA,
            "profile": "legacy-glsl-v1",
            "manifest_version": 2,
            "manifest_abi_hash": "0123456789abcdef",
            "preprocessor_hash": "123456789abcdef0",
            "normalizer_version": 5,
            "binding_layout_version": 2,
            "coordinate_semantics_version": 2,
            "normalized_artifact_hash": "23456789abcdef01",
            "original_sources": [
                {
                    "stage": "fragment",
                    "source_name": "addon/test.frag",
                    "file": "original.frag",
                }
            ],
            "sampler_targets": [],
            "builtin_targets": [
                {
                    "kind": "model-view-projection",
                    "stage": "vertex",
                    "uniform_slot": 0,
                    "offset": 0,
                    "size": 64,
                    "base_alignment": 16,
                    "matrix_stride": 16,
                }
            ],
            "stages": [
                {
                    "stage": "vertex",
                    "entrypoint": "main",
                    "source_name": "_tome_default_legacy.vert",
                    "source_file": "normalized.vert",
                    "synthesized": True,
                    "uniform_slot": 0,
                    "uniform_block_size": 64,
                    "resources": {
                        **empty_resources,
                        "uniform_buffers": 1,
                    },
                    "inputs": [],
                    "outputs": [],
                },
                {
                    "stage": "fragment",
                    "entrypoint": "main",
                    "source_name": "addon/test.frag",
                    "source_file": "normalized.frag",
                    "synthesized": False,
                    "uniform_slot": 0,
                    "uniform_block_size": 0,
                    "resources": empty_resources,
                    "inputs": [],
                    "outputs": [],
                },
            ],
        }
        self.input_filename = self.input_root / "program.json"
        self.write_descriptor(self.input_filename)

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def write_descriptor(self, filename: Path, *, indent: int | None = 2) -> None:
        filename.write_text(
            json.dumps(self.descriptor, indent=indent, sort_keys=True) + "\n",
            encoding="utf-8",
        )

    def compiler(self) -> tome_shaderc.Compiler:
        return tome_shaderc.Compiler(self.toolchain_manifest, self.lock_filename)

    def test_compile_cache_key_uses_semantic_inputs(self):
        compiler = self.compiler()
        cache = self.root / "cache"
        first, output, cache_hit, _ = compiler.compile(
            self.input_filename, "msl", None, cache, False
        )
        self.assertFalse(cache_hit)
        self.assertEqual("main0", first["stages"][0]["target_entrypoint"])
        self.assertEqual(
            "model-view-projection", first["input"]["builtin_targets"][0]["kind"]
        )
        tome_shaderc.Compiler.verify_bundle(output, first["cache_key"])

        reformatted = self.input_root / "program-compact.json"
        self.write_descriptor(reformatted, indent=None)
        second, second_output, second_hit, _ = compiler.compile(
            reformatted, "msl", None, cache, False
        )
        self.assertTrue(second_hit)
        self.assertEqual(first["cache_key"], second["cache_key"])
        self.assertEqual(output, second_output)

        (self.input_root / "normalized.frag").write_text(
            "#version 450\nvoid main() { int changed = 1; }\n", encoding="utf-8"
        )
        changed, _, changed_hit, _ = compiler.compile(
            reformatted, "msl", None, cache, False
        )
        self.assertFalse(changed_hit)
        self.assertNotEqual(first["cache_key"], changed["cache_key"])

    def test_normalizer_version_is_validated_and_part_of_cache_identity(self):
        compiler = self.compiler()
        loaded, _ = tome_shaderc.load_compiler_input(self.input_filename)
        current_key = compiler.cache_key(loaded, "msl")
        changed_version = dict(loaded)
        changed_version["normalizer_version"] = 6
        self.assertNotEqual(current_key, compiler.cache_key(changed_version, "msl"))

        invalid = self.input_root / "program-v4.json"
        self.descriptor["normalizer_version"] = 4
        self.write_descriptor(invalid)
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "normalizer_version mismatch"
        ):
            tome_shaderc.load_compiler_input(invalid)

    def test_generated_builtin_targets_are_validated_and_part_of_cache_identity(self):
        compiler = self.compiler()
        loaded, _ = tome_shaderc.load_compiler_input(self.input_filename)
        base_key = compiler.cache_key(loaded, "msl")
        self.assertEqual(
            "model-view-projection", loaded["builtin_targets"][0]["kind"]
        )

        self.descriptor["builtin_targets"].append(
            {
                "kind": "render-target-pixel-extent",
                "stage": "fragment",
                "uniform_slot": 0,
                "offset": 0,
                "size": 8,
                "base_alignment": 8,
                "matrix_stride": 0,
            }
        )
        self.descriptor["stages"][1]["uniform_block_size"] = 16
        self.descriptor["stages"][1]["resources"] = {
            "samplers": 0,
            "storage_textures": 0,
            "storage_buffers": 0,
            "uniform_buffers": 1,
        }
        self.write_descriptor(self.input_filename)
        with_extent, _ = tome_shaderc.load_compiler_input(self.input_filename)
        self.assertNotEqual(base_key, compiler.cache_key(with_extent, "msl"))

        self.descriptor["builtin_targets"][1]["offset"] = 4
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "outside its declared uniform block"
        ):
            tome_shaderc.load_compiler_input(self.input_filename)

        self.descriptor["builtin_targets"][1]["offset"] = 0
        self.descriptor["builtin_targets"][1]["uniform_slot"] = False
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "uniform_slot is invalid"
        ):
            tome_shaderc.load_compiler_input(self.input_filename)

    def test_corrupt_cache_requires_explicit_quarantine_repair(self):
        compiler = self.compiler()
        cache = self.root / "cache"
        artifact, output, _, _ = compiler.compile(
            self.input_filename, "msl", None, cache, False
        )
        (output / "unexpected.txt").write_text("corrupt\n", encoding="utf-8")
        with self.assertRaises(tome_shaderc.ShaderCompilerError):
            compiler.compile(self.input_filename, "msl", None, cache, False)
        repaired, repaired_output, cache_hit, quarantined = compiler.compile(
            self.input_filename, "msl", None, cache, True
        )
        self.assertFalse(cache_hit)
        self.assertIsNotNone(quarantined)
        assert quarantined is not None
        self.assertTrue((quarantined / "unexpected.txt").is_file())
        self.assertEqual(output, repaired_output)
        self.assertEqual(artifact["cache_key"], repaired["cache_key"])
        tome_shaderc.Compiler.verify_bundle(repaired_output, repaired["cache_key"])

    def test_inactive_declared_resource_is_not_an_abi_mismatch(self):
        self.descriptor["stages"][1]["resources"] = {
            "samplers": 1,
            "storage_textures": 0,
            "storage_buffers": 0,
            "uniform_buffers": 0,
        }
        self.descriptor["sampler_targets"] = [
            {
                "name": "tex",
                "physical_name": "tex",
                "type": "sampler2D",
                "stage": "fragment",
                "is_array": False,
                "element_index": 0,
                "array_length": 1,
                "resource_index": 0,
                "spirv_set": 2,
                "spirv_binding": 0,
            }
        ]
        self.write_descriptor(self.input_filename)
        artifact, _, _, _ = self.compiler().compile(
            self.input_filename, "msl", self.root / "inactive", None, False
        )
        fragment = next(
            stage for stage in artifact["stages"] if stage["stage"] == "fragment"
        )
        self.assertEqual(1, fragment["declared_resources"]["samplers"])
        self.assertEqual(0, fragment["reflection"]["samplers"])

    def test_sampler_targets_are_validated_and_part_of_cache_identity(self):
        compiler = self.compiler()
        loaded, _ = tome_shaderc.load_compiler_input(self.input_filename)
        base_key = compiler.cache_key(loaded, "msl")
        self.descriptor["stages"][1]["resources"]["samplers"] = 2
        self.descriptor["sampler_targets"] = [
            {
                "name": "tex",
                "physical_name": "_tome_sampler_0",
                "type": "sampler2D",
                "stage": "fragment",
                "is_array": True,
                "element_index": 0,
                "array_length": 2,
                "resource_index": 0,
                "spirv_set": 2,
                "spirv_binding": 0,
            },
            {
                "name": "tex",
                "physical_name": "_tome_sampler_1",
                "type": "sampler2D",
                "stage": "fragment",
                "is_array": True,
                "element_index": 1,
                "array_length": 2,
                "resource_index": 1,
                "spirv_set": 2,
                "spirv_binding": 1,
            },
        ]
        self.write_descriptor(self.input_filename)
        with_array, _ = tome_shaderc.load_compiler_input(self.input_filename)
        self.assertNotEqual(base_key, compiler.cache_key(with_array, "msl"))
        self.assertEqual(
            [0, 1],
            [target["element_index"] for target in with_array["sampler_targets"]],
        )

        self.descriptor["sampler_targets"] = self.descriptor["sampler_targets"][:1]
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "does not map every element"
        ):
            tome_shaderc.load_compiler_input(self.input_filename)

    def test_sampler_targets_reject_sparse_or_conflicting_physical_slots(self):
        self.descriptor["stages"][1]["resources"]["samplers"] = 2
        targets = [
            {
                "name": "base_tex",
                "physical_name": "base_tex",
                "type": "sampler2D",
                "stage": "fragment",
                "is_array": False,
                "element_index": 0,
                "array_length": 1,
                "resource_index": 0,
                "spirv_set": 2,
                "spirv_binding": 0,
            },
            {
                "name": "mask_tex",
                "physical_name": "mask_tex",
                "type": "sampler2D",
                "stage": "fragment",
                "is_array": False,
                "element_index": 0,
                "array_length": 1,
                "resource_index": 2,
                "spirv_set": 2,
                "spirv_binding": 2,
            },
        ]
        self.descriptor["sampler_targets"] = targets
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(tome_shaderc.ShaderCompilerError, "dense physical slots"):
            tome_shaderc.load_compiler_input(self.input_filename)

        targets[1]["resource_index"] = 1
        targets[1]["spirv_binding"] = 1
        targets[1]["physical_name"] = "base_tex"
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(tome_shaderc.ShaderCompilerError, "duplicate physical name"):
            tome_shaderc.load_compiler_input(self.input_filename)

        targets[1]["physical_name"] = "mask_tex"
        targets[1]["spirv_set"] = 0
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(tome_shaderc.ShaderCompilerError, "wrong stage descriptor set"):
            tome_shaderc.load_compiler_input(self.input_filename)

    def test_sampler_targets_reject_cross_stage_logical_shape_mismatch(self):
        self.descriptor["stages"][0]["resources"]["samplers"] = 1
        self.descriptor["stages"][1]["resources"]["samplers"] = 1
        self.descriptor["sampler_targets"] = [
            {
                "name": "tex",
                "physical_name": "tex",
                "type": "sampler2D",
                "stage": "vertex",
                "is_array": False,
                "element_index": 0,
                "array_length": 1,
                "resource_index": 0,
                "spirv_set": 0,
                "spirv_binding": 0,
            },
            {
                "name": "tex",
                "physical_name": "_tome_sampler_0",
                "type": "sampler2D",
                "stage": "fragment",
                "is_array": True,
                "element_index": 0,
                "array_length": 1,
                "resource_index": 0,
                "spirv_set": 2,
                "spirv_binding": 0,
            },
        ]
        self.write_descriptor(self.input_filename)
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "differs between stages"
        ):
            tome_shaderc.load_compiler_input(self.input_filename)

    def test_msl_sampler_names_must_match_declared_physical_slots(self):
        filename = self.root / "sampler.msl"
        stage = {
            "stage": "fragment",
            "resources": {"samplers": 1, "uniform_buffers": 0},
        }
        reflection = {"samplers": 1, "uniform_buffers": 0}
        targets = [{"physical_name": "_tome_sampler_0", "resource_index": 0}]
        filename.write_text(
            "fragment float4 main0("
            "texture2d<float> _tome_sampler_0 [[texture(0)]], "
            "sampler _tome_sampler_0Smplr [[sampler(0)]]) { return 0; }\n",
            encoding="utf-8",
        )
        tome_shaderc.Compiler._validate_msl_resource_bindings(
            stage, targets, reflection, filename
        )

        filename.write_text(
            "fragment float4 main0("
            "texture2d<float> wrong_name [[texture(0)]], "
            "sampler wrong_nameSmplr [[sampler(0)]]) { return 0; }\n",
            encoding="utf-8",
        )
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "does not match the declared physical slot"
        ):
            tome_shaderc.Compiler._validate_msl_resource_bindings(
                stage, targets, reflection, filename
            )

    def test_verifier_rejects_unrecorded_symbolic_link(self):
        compiler = self.compiler()
        artifact, output, _, _ = compiler.compile(
            self.input_filename, "msl", self.root / "artifact", None, False
        )
        link = output / "unrecorded-link"
        try:
            link.symlink_to(output / "artifact.json")
        except OSError as error:
            self.skipTest(f"symbolic links are unavailable: {error}")
        with self.assertRaises(tome_shaderc.ShaderCompilerError):
            tome_shaderc.Compiler.verify_bundle(output, artifact["cache_key"])

    def test_verifier_rejects_windows_style_traversal(self):
        artifact, output, _, _ = self.compiler().compile(
            self.input_filename, "msl", self.root / "artifact", None, False
        )
        artifact["files"][r"..\outside.txt"] = {
            "size": 0,
            "sha256": hashlib.sha256(b"").hexdigest(),
        }
        del artifact["artifact_manifest_hash"]
        artifact["artifact_manifest_hash"] = tome_shaderc.sha256_bytes(
            tome_shaderc.canonical_json(artifact)
        )
        (output / "artifact.json").write_bytes(tome_shaderc.pretty_json(artifact))
        with self.assertRaisesRegex(
            tome_shaderc.ShaderCompilerError, "unsafe file path"
        ):
            tome_shaderc.Compiler.verify_bundle(output, artifact["cache_key"])

    def test_input_path_traversal_is_rejected(self):
        self.descriptor["stages"][1]["source_file"] = "../normalized.frag"
        self.write_descriptor(self.input_filename)
        with self.assertRaises(tome_shaderc.ShaderCompilerError):
            tome_shaderc.load_compiler_input(self.input_filename)

    def test_executable_hash_is_checked_before_use(self):
        glslang = self.toolchain_root / "bin/glslang"
        glslang.write_text(FAKE_TOOL + "\n# changed\n", encoding="utf-8")
        glslang.chmod(0o755)
        with self.assertRaises(tome_shaderc.ShaderCompilerError):
            self.compiler()

    def test_verify_toolchain_command_reports_pinned_identities(self):
        process = subprocess.run(
            [
                sys.executable,
                str(SHADERC_ROOT / "tome_shaderc.py"),
                "verify-toolchain",
                "--toolchain",
                str(self.toolchain_manifest),
            ],
            cwd=REPO_ROOT,
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.assertEqual(0, process.returncode, process.stdout + process.stderr)
        result = json.loads(process.stdout)
        self.assertEqual("verified", result["status"])
        self.assertEqual(self.lock["toolchain_id"], result["toolchain_id"])
        self.assertEqual(
            {"glslang", "spirv-val", "shadercross"},
            set(result["executables"]),
        )

    def test_indexed_glslang_diagnostics_distinguish_original_and_generated(self):
        normalized = self.input_root / "normalized.frag"
        mapped = tome_shaderc.map_glslang_diagnostics(
            "fragment",
            normalized,
            "ERROR: 0:7: bad addon expression\n"
            "ERROR: 1:3: bad generated wrapper\n",
            self.descriptor,
        )
        self.assertEqual(
            [
                {
                    "severity": "error",
                    "stage": "fragment",
                    "source_name": "addon/test.frag",
                    "line": 7,
                    "generated": False,
                    "message": "bad addon expression",
                },
                {
                    "severity": "error",
                    "stage": "fragment",
                    "source_name": "<tome-generated>",
                    "line": 3,
                    "generated": True,
                    "message": "bad generated wrapper",
                },
            ],
            mapped,
        )

    def test_physical_glslang_diagnostic_uses_line_directives(self):
        normalized = self.input_root / "normalized.frag"
        normalized.write_text(
            "#version 450\n"
            "// generated prelude\n"
            "#line 10 0\n"
            "invalid addon line\n"
            "#line 1 1\n"
            "void main() {}\n",
            encoding="utf-8",
        )
        mapped = tome_shaderc.map_glslang_diagnostics(
            "fragment",
            normalized,
            f"ERROR: {normalized}:4: physical-path failure\n",
            self.descriptor,
        )
        self.assertEqual(1, len(mapped))
        self.assertEqual("addon/test.frag", mapped[0]["source_name"])
        self.assertEqual(10, mapped[0]["line"])
        self.assertFalse(mapped[0]["generated"])

    def test_compile_error_exposes_structured_original_source_location(self):
        (self.input_root / "normalized.frag").write_text(
            "#version 450\n"
            "#line 7 0\n"
            "TE4_FORCE_ORIGINAL_GLSLANG_ERROR\n",
            encoding="utf-8",
        )
        with self.assertRaises(tome_shaderc.ShaderSourceCompileError) as raised:
            self.compiler().compile(
                self.input_filename,
                "msl",
                self.root / "compile-error",
                None,
                False,
            )
        error = raised.exception
        self.assertEqual("fragment", error.stage)
        self.assertEqual(1, len(error.mapped_diagnostics))
        self.assertEqual("addon/test.frag", error.mapped_diagnostics[0]["source_name"])
        self.assertEqual(7, error.mapped_diagnostics[0]["line"])
        self.assertFalse(error.mapped_diagnostics[0]["generated"])


if __name__ == "__main__":
    unittest.main()
