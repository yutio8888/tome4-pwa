from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
REPORT_SCRIPT = (
    REPO_ROOT
    / "tools"
    / "renderer-shader-profile"
    / "shader_profile_report.py"
)
CORE_BASELINE = (
    REPO_ROOT
    / "tests"
    / "renderer"
    / "baseline"
    / "shader-normalization-core.json"
)
ADDON_BASELINE = (
    REPO_ROOT
    / "tests"
    / "renderer"
    / "baseline"
    / "shader-normalization-addon-sample.json"
)


def load_report_module():
    spec = importlib.util.spec_from_file_location("shader_profile_report", REPORT_SCRIPT)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"unable to import {REPORT_SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


report_tool = load_report_module()


class ShaderProfileReportTests(unittest.TestCase):
    def write_paired_compiler_input(self, root: Path) -> tuple[Path, dict[str, object]]:
        probe = root / "shader-profile-probe"
        output = root / "bundle"
        output.mkdir()
        report_tool.compile_probe(REPO_ROOT, probe)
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
                str(output),
            ],
            cwd=REPO_ROOT,
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.assertEqual(0, process.returncode, process.stderr)
        descriptor = json.loads(process.stdout)
        (output / "program.json").write_text(
            json.dumps(descriptor, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        return output, descriptor

    def test_compiler_input_serializes_fragment_coordinate_builtin_abi(self):
        with tempfile.TemporaryDirectory(prefix="te4-r13b-compiler-input-") as raw:
            root = Path(raw)
            probe = root / "shader-profile-probe"
            source = root / "coordinate.frag"
            output = root / "bundle"
            output.mkdir()
            source.write_text(
                "uniform float phase;\n"
                "void main(void) { gl_FragColor = "
                "vec4(gl_FragCoord.xy, phase, 1.0); }\n",
                encoding="utf-8",
            )
            report_tool.compile_probe(REPO_ROOT, probe)
            process = subprocess.run(
                [
                    str(probe),
                    "compiler-input",
                    "frag",
                    str(source),
                    "addon/coordinate.frag",
                    str(output),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stderr)
            descriptor = json.loads(process.stdout)
            self.assertEqual(
                [
                    {
                        "kind": "model-view-projection",
                        "stage": "vertex",
                        "uniform_slot": 0,
                        "offset": 0,
                        "size": 64,
                        "base_alignment": 16,
                        "matrix_stride": 16,
                    },
                    {
                        "kind": "render-target-pixel-extent",
                        "stage": "fragment",
                        "uniform_slot": 0,
                        "offset": 16,
                        "size": 8,
                        "base_alignment": 8,
                        "matrix_stride": 0,
                    },
                ],
                descriptor["builtin_targets"],
            )
            stages = {stage["stage"]: stage for stage in descriptor["stages"]}
            self.assertEqual(64, stages["vertex"]["uniform_block_size"])
            self.assertEqual(32, stages["fragment"]["uniform_block_size"])

    def test_compiler_input_serializes_flattened_sampler_array_slots(self):
        with tempfile.TemporaryDirectory(prefix="te4-r13c2-compiler-input-") as raw:
            root = Path(raw)
            probe = root / "shader-profile-probe"
            source = root / "sampler-array.frag"
            output = root / "bundle"
            output.mkdir()
            source.write_text(
                "uniform sampler2D tex[2];\n"
                "void main(void) {\n"
                "  vec4 first = texture2D(tex[0], vec2(0.0));\n"
                "  vec4 second = texture2D(tex[1], vec2(1.0));\n"
                "  gl_FragColor = first + second;\n"
                "}\n",
                encoding="utf-8",
            )
            report_tool.compile_probe(REPO_ROOT, probe)
            process = subprocess.run(
                [
                    str(probe),
                    "compiler-input",
                    "frag",
                    str(source),
                    "addon/sampler-array.frag",
                    str(output),
                ],
                cwd=REPO_ROOT,
                check=False,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(0, process.returncode, process.stderr)
            descriptor = json.loads(process.stdout)
            self.assertEqual("te4-normalized-shader-input-v2", descriptor["schema"])
            self.assertEqual(5, descriptor["normalizer_version"])
            self.assertEqual(2, descriptor["binding_layout_version"])
            self.assertEqual(
                [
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
                ],
                descriptor["sampler_targets"],
            )
            normalized = (output / "normalized.frag").read_text(encoding="utf-8")
            self.assertIn("uniform sampler2D _tome_sampler_0;", normalized)
            self.assertIn("uniform sampler2D _tome_sampler_1;", normalized)
            self.assertNotIn("tex[", normalized)

    def check_baseline(self, scope: str, baseline: Path) -> None:
        process = subprocess.run(
            [
                sys.executable,
                str(REPORT_SCRIPT),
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
        self.assertEqual(
            0,
            process.returncode,
            process.stdout + process.stderr,
        )

    def test_checked_in_core_normalization_baseline_matches(self):
        self.check_baseline("tracked-core", CORE_BASELINE)
        value = json.loads(CORE_BASELINE.read_text(encoding="utf-8"))
        self.assertEqual(5, value["report"]["normalizer_version"])
        self.assertEqual(2, value["report"]["binding_layout_version"])
        self.assertEqual(2, value["report"]["coordinate_semantics_version"])
        self.assertEqual(
            {"normalized": 75}, value["summary"]["results_by_status"]
        )
        by_path = {entry["path"]: entry for entry in value["files"]}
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
            result = by_path[lowered_fragcoord]["result"]
            self.assertEqual("normalized", result["status"])
            self.assertEqual(2, result["builtin_targets"])

    def test_checked_in_addon_sample_normalization_baseline_matches(self):
        self.check_baseline("addon-sample", ADDON_BASELINE)

    def test_release_scope_excludes_installed_addons(self):
        paths, _ = report_tool.corpus_paths(REPO_ROOT, "release-present")
        self.assertGreater(len(paths), 0)
        self.assertFalse(
            any(path.parts[:2] == ("game", "addons") for path in paths)
        )

    def test_compiler_input_probe_exports_a_real_paired_program(self):
        with tempfile.TemporaryDirectory(prefix="te4-paired-shader-input-") as raw:
            root = Path(raw)
            output, descriptor = self.write_paired_compiler_input(root)
            self.assertEqual(
                ["vertex", "fragment"],
                [item["stage"] for item in descriptor["original_sources"]],
            )
            self.assertFalse(descriptor["stages"][0]["synthesized"])
            self.assertFalse(descriptor["stages"][1]["synthesized"])
            self.assertTrue((output / "original.vert").is_file())
            self.assertTrue((output / "original.frag").is_file())
            self.assertTrue((output / "normalized.vert").is_file())
            self.assertTrue((output / "normalized.frag").is_file())

if __name__ == "__main__":
    unittest.main()
