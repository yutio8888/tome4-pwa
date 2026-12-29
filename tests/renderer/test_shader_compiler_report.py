from __future__ import annotations

import json
import importlib.util
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
REPORT_SCRIPT = REPO_ROOT / "tools" / "shaderc" / "compiler_corpus_report.py"
BASELINE_ROOT = REPO_ROOT / "tests" / "renderer" / "baseline"
CORE_BASELINE = BASELINE_ROOT / "shader-compilation-core.json"
ADDON_BASELINE = BASELINE_ROOT / "shader-compilation-addon-sample.json"
PROFILE_REPORT_SCRIPT = (
    REPO_ROOT / "tools" / "renderer-shader-profile" / "shader_profile_report.py"
)
SHADERC_SCRIPT = REPO_ROOT / "tools" / "shaderc" / "tome_shaderc.py"
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
sys.path.insert(0, str(REPO_ROOT / "tools" / "shaderc"))
import compiler_corpus_report  # noqa: E402
import tome_shaderc  # noqa: E402


def load_profile_report():
    spec = importlib.util.spec_from_file_location(
        "r12d_shader_profile_report", PROFILE_REPORT_SCRIPT
    )
    if spec is None or spec.loader is None:
        raise RuntimeError(f"unable to import {PROFILE_REPORT_SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


profile_report = load_profile_report()


class ShaderCompilerReportTests(unittest.TestCase):
    @staticmethod
    def diagnostic_input() -> dict[str, object]:
        return {
            "manifest_abi_hash": "0123456789abcdef",
            "preprocessor_hash": "123456789abcdef0",
            "normalized_artifact_hash": "23456789abcdef01",
            "original_sources": [
                {
                    "stage": "fragment",
                    "source_name": "addon/broken.frag",
                    "file": "original.frag",
                }
            ],
        }

    def load_baseline(self, filename: Path, scope: str) -> dict[str, object]:
        value = json.loads(filename.read_text(encoding="utf-8"))
        self.assertEqual({"report", "summary", "files"}, set(value))
        report = value["report"]
        self.assertEqual(1, report["schema_version"])
        self.assertEqual("legacy-glsl-v1", report["profile"])
        self.assertEqual(scope, report["scope"])
        self.assertEqual("msl", report["target_format"])
        self.assertEqual(
            "glslang-to-spirv-val-to-sdl-shadercross",
            report["compiler_validation"],
        )
        self.assertEqual(
            "two-clean-output-bundles-byte-identical",
            report["artifact_reproducibility"],
        )
        files = value["files"]
        self.assertEqual(
            sorted(entry["path"] for entry in files),
            [entry["path"] for entry in files],
        )
        self.assertEqual(len(files), len({entry["path"] for entry in files}))
        for entry in files:
            self.assertRegex(entry["sha256"], SHA256_RE)
            result = entry["result"]
            if result["status"] != "compiled":
                continue
            self.assertEqual("ok", result["code"])
            self.assertEqual("msl", result["target_format"])
            self.assertEqual(2, len(result["stages"]))
            for stage in result["stages"]:
                self.assertRegex(stage["source_sha256"], SHA256_RE)
                self.assertRegex(stage["spirv_sha256"], SHA256_RE)
                self.assertRegex(stage["target_sha256"], SHA256_RE)
                declared = stage["declared_resources"]
                active = stage["reflection"]
                for key in (
                    "samplers",
                    "storage_textures",
                    "storage_buffers",
                    "uniform_buffers",
                ):
                    self.assertGreaterEqual(declared[key], active[key])
        return value

    def test_checked_in_core_compiler_baseline_contract(self):
        value = self.load_baseline(CORE_BASELINE, "tracked-core")
        self.assertEqual(
            {
                "files_total": 75,
                "files_by_content_scope": {"core": 75},
                "files_by_stage": {"frag": 72, "vert": 3},
                "results_by_status": {"compiled": 75},
                "results_by_phase": {"compiler": 75},
                "results_by_code": {"ok": 75},
            },
            value["summary"],
        )
        by_path = {entry["path"]: entry for entry in value["files"]}
        for dormant in (
            "game/modules/tome/data/gfx/shaders/cloud_anim.vert",
            "game/modules/tome/data/gfx/shaders/resources.vert",
        ):
            self.assertEqual("compiled", by_path[dormant]["result"]["status"])
        for lowered_extension in (
            "game/modules/tome/data/gfx/shaders/moving_transparency.frag",
            "game/modules/tome/data/gfx/shaders/resources.frag",
            "game/modules/tome/data/gfx/shaders/resources2.frag",
            "game/modules/tome/data/gfx/shaders/shadow_simulacrum.frag",
            "game/modules/tome/data/gfx/shaders/sun.frag",
        ):
            self.assertEqual(
                "compiled", by_path[lowered_extension]["result"]["status"]
            )
        for lowered_fragcoord in (
            "game/engines/default/modules/boot/data/gfx/shaders/water.frag",
            "game/modules/tome/data/gfx/shaders/distort.frag",
            "game/modules/tome/data/gfx/shaders/distortcolor.frag",
            "game/modules/tome/data/gfx/shaders/main_fbo/timestop.frag",
            "game/modules/tome/data/gfx/shaders/main_fbo/underwater.frag",
            "game/modules/tome/data/gfx/shaders/plasma.frag",
            "game/modules/tome/data/gfx/shaders/starfield.frag",
            "game/modules/tome/data/gfx/shaders/water.frag",
        ):
            self.assertEqual(
                "compiled", by_path[lowered_fragcoord]["result"]["status"]
            )

    def test_checked_in_addon_compiler_baseline_contract(self):
        value = self.load_baseline(ADDON_BASELINE, "addon-sample")
        self.assertEqual(
            {
                "files_total": 1,
                "files_by_content_scope": {"addon_sample": 1},
                "files_by_stage": {"frag": 1},
                "results_by_status": {"compiled": 1},
                "results_by_phase": {"compiler": 1},
                "results_by_code": {"ok": 1},
            },
            value["summary"],
        )

    def test_real_toolchain_reproduces_checked_in_baselines_when_configured(self):
        configured = os.environ.get("TE4_SHADER_TOOLCHAIN")
        if not configured:
            self.skipTest("TE4_SHADER_TOOLCHAIN is not configured")
        toolchain = Path(configured)
        if toolchain.is_dir():
            toolchain = toolchain / "toolchain.json"
        for scope, baseline in (
            ("tracked-core", CORE_BASELINE),
            ("addon-sample", ADDON_BASELINE),
        ):
            process = subprocess.run(
                [
                    sys.executable,
                    str(REPORT_SCRIPT),
                    "--toolchain",
                    str(toolchain),
                    "--target",
                    "msl",
                    "check",
                    "--scope",
                    scope,
                    "--baseline",
                    str(baseline),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stdout + process.stderr)

        with tempfile.TemporaryDirectory(prefix="te4-r12d-paired-compile-") as raw:
            root = Path(raw)
            probe = root / "shader-profile-probe"
            bundle = root / "input"
            output = root / "artifact"
            bundle.mkdir()
            profile_report.compile_probe(REPO_ROOT, probe)
            process = subprocess.run(
                [
                    str(probe),
                    "compiler-input-pair",
                    str(
                        REPO_ROOT
                        / "tests/renderer/shader-corpus/paired/legacy-pair.vert"
                    ),
                    "addon/legacy-pair.vert",
                    str(
                        REPO_ROOT
                        / "tests/renderer/shader-corpus/paired/legacy-pair.frag"
                    ),
                    "addon/legacy-pair.frag",
                    str(bundle),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stdout + process.stderr)
            descriptor = json.loads(process.stdout)
            (bundle / "program.json").write_text(
                json.dumps(descriptor, indent=2, sort_keys=True) + "\n",
                encoding="utf-8",
            )
            process = subprocess.run(
                [
                    sys.executable,
                    str(SHADERC_SCRIPT),
                    "compile",
                    "--toolchain",
                    str(toolchain),
                    "--input",
                    str(bundle / "program.json"),
                    "--target",
                    "msl",
                    "--output",
                    str(output),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stdout + process.stderr)
            artifact = json.loads((output / "artifact.json").read_text(encoding="utf-8"))
            stages = {stage["stage"]: stage for stage in artifact["stages"]}
            vertex_outputs = {
                (item["name"], item["type"], item["location"])
                for item in stages["vertex"]["reflection"]["outputs"]
            }
            fragment_inputs = {
                (item["name"], item["type"], item["location"])
                for item in stages["fragment"]["reflection"]["inputs"]
            }
            pulse = next(item for item in vertex_outputs if item[0] == "pulse")
            self.assertEqual(("pulse", "float2", 2), pulse)
            self.assertIn(pulse, fragment_inputs)

            array_source = root / "sampler-array.frag"
            array_bundle = root / "sampler-array-input"
            array_output = root / "sampler-array-artifact"
            array_bundle.mkdir()
            array_source.write_text(
                "uniform sampler2D tex[2];\n"
                "void main(void) {\n"
                "  vec4 first = texture2D(tex[0], vec2(0.0));\n"
                "  vec4 second = texture2D(tex[1], vec2(1.0));\n"
                "  gl_FragColor = first + second;\n"
                "}\n",
                encoding="utf-8",
            )
            process = subprocess.run(
                [
                    str(probe),
                    "compiler-input",
                    "frag",
                    str(array_source),
                    "addon/sampler-array.frag",
                    str(array_bundle),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stdout + process.stderr)
            array_descriptor = json.loads(process.stdout)
            (array_bundle / "program.json").write_text(
                json.dumps(array_descriptor, indent=2, sort_keys=True) + "\n",
                encoding="utf-8",
            )
            process = subprocess.run(
                [
                    sys.executable,
                    str(SHADERC_SCRIPT),
                    "compile",
                    "--toolchain",
                    str(toolchain),
                    "--input",
                    str(array_bundle / "program.json"),
                    "--target",
                    "msl",
                    "--output",
                    str(array_output),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stdout + process.stderr)
            array_artifact = json.loads(
                (array_output / "artifact.json").read_text(encoding="utf-8")
            )
            fragment = next(
                stage
                for stage in array_artifact["stages"]
                if stage["stage"] == "fragment"
            )
            self.assertEqual(2, fragment["declared_resources"]["samplers"])
            self.assertEqual(2, fragment["reflection"]["samplers"])
            self.assertEqual(
                [(0, 0), (1, 1)],
                [
                    (target["element_index"], target["resource_index"])
                    for target in array_artifact["input"]["sampler_targets"]
                ],
            )
            msl = (array_output / "targets/msl/fragment.msl").read_text(
                encoding="utf-8"
            )
            for resource in (
                "[[texture(0)]]",
                "[[texture(1)]]",
                "[[sampler(0)]]",
                "[[sampler(1)]]",
            ):
                self.assertIn(resource, msl)

            broken_source = root / "broken.frag"
            broken_bundle = root / "broken-input"
            broken_output = root / "broken-artifact"
            broken_bundle.mkdir()
            broken_source.write_text(
                "void main(void) { "
                "gl_FragColor = vec4(missing_addon_symbol); }\n",
                encoding="utf-8",
            )
            process = subprocess.run(
                [
                    str(probe),
                    "compiler-input",
                    "frag",
                    str(broken_source),
                    "addon/broken.frag",
                    str(broken_bundle),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stdout + process.stderr)
            descriptor = json.loads(process.stdout)
            (broken_bundle / "program.json").write_text(
                json.dumps(descriptor, indent=2, sort_keys=True) + "\n",
                encoding="utf-8",
            )
            process = subprocess.run(
                [
                    sys.executable,
                    str(SHADERC_SCRIPT),
                    "compile",
                    "--toolchain",
                    str(toolchain),
                    "--input",
                    str(broken_bundle / "program.json"),
                    "--target",
                    "msl",
                    "--output",
                    str(broken_output),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(2, process.returncode, process.stdout + process.stderr)
            self.assertIn("addon/broken.frag:1: error:", process.stderr)
            self.assertNotIn(str(broken_source), process.stderr)
            self.assertFalse(broken_output.exists())

    def test_original_source_compile_diagnostic_is_portable_corpus_data(self):
        error = tome_shaderc.ShaderSourceCompileError(
            "fragment",
            "ERROR: 0:12: invalid expression",
            [
                {
                    "severity": "error",
                    "stage": "fragment",
                    "source_name": "addon/broken.frag",
                    "line": 12,
                    "generated": False,
                    "message": "invalid expression",
                }
            ],
        )
        result = compiler_corpus_report.portable_source_compile_gate(
            error, self.diagnostic_input()
        )
        self.assertEqual("unsupported", result["status"])
        self.assertEqual("glslang-rejected-legacy-source", result["code"])
        self.assertEqual("addon/broken.frag", result["source_name"])
        self.assertEqual(12, result["line"])

    def test_generated_source_compile_diagnostic_fails_the_corpus(self):
        error = tome_shaderc.ShaderSourceCompileError(
            "fragment",
            "ERROR: 1:3: wrapper failure",
            [
                {
                    "severity": "error",
                    "stage": "fragment",
                    "source_name": "<tome-generated>",
                    "line": 3,
                    "generated": True,
                    "message": "wrapper failure",
                }
            ],
        )
        with self.assertRaises(compiler_corpus_report.CorpusReportError):
            compiler_corpus_report.portable_source_compile_gate(
                error, self.diagnostic_input()
            )


if __name__ == "__main__":
    unittest.main()
