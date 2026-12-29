from __future__ import annotations

import importlib.util
import json
import re
import unittest
from unittest.mock import patch
from pathlib import Path
from pathlib import PurePosixPath


REPO_ROOT = Path(__file__).resolve().parents[2]
AUDIT_SCRIPT = REPO_ROOT / "tools" / "renderer-audit" / "renderer_audit.py"
BASELINE = REPO_ROOT / "tests" / "renderer" / "baseline" / "renderer-audit-core.json"
FIXTURES = REPO_ROOT / "tests" / "renderer" / "fixtures.json"
LEGACY_CONTRACT = REPO_ROOT / "docs" / "renderer-legacy-contract.md"
RENDERER_CORE = REPO_ROOT / "src" / "renderer"
COMPAT_FRONTEND = REPO_ROOT / "src" / "renderer_compat"


def load_audit_module():
    spec = importlib.util.spec_from_file_location("renderer_audit", AUDIT_SCRIPT)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"unable to import {AUDIT_SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


audit = load_audit_module()


class RendererAuditUnitTests(unittest.TestCase):
    def test_merge_stages_do_not_duplicate_working_tree_sources(self):
        with patch.object(audit.subprocess, "run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = b"src/map.c\0" * 3 + b"src/core_lua.c\0"
            self.assertEqual(
                audit.git_candidate_paths(REPO_ROOT),
                [PurePosixPath("src/core_lua.c"), PurePosixPath("src/map.c")],
            )

    def test_candidate_inventory_includes_new_nonignored_renderer_sources(self):
        candidates = set(audit.git_candidate_paths(REPO_ROOT))
        self.assertIn(PurePosixPath("src/renderer/renderer.c"), candidates)

    def test_renderer_core_has_no_native_graphics_api_leaks(self):
        forbidden_include = re.compile(
            r'^\s*#\s*include\s*[<"][^>"]*(?:GL|SDL|Metal|vulkan|d3d)',
            re.IGNORECASE | re.MULTILINE,
        )
        forbidden_symbol = re.compile(
            r"\b(?:GLuint|GLenum|Vk[A-Z]\w*|MTL[A-Z]\w*|"
            r"ID3D12\w*|SDL_GPU\w*)\b|\bgl[A-Z]\w*\s*\("
        )
        sources = sorted(
            source
            for source in RENDERER_CORE.rglob("*.[ch]")
            if "backend" not in source.relative_to(RENDERER_CORE).parts
        )
        self.assertGreater(len(sources), 0)
        for source in sources:
            text = source.read_text(encoding="utf-8")
            self.assertNotRegex(text, forbidden_include, source.as_posix())
            self.assertNotRegex(text, forbidden_symbol, source.as_posix())
        public_header = (RENDERER_CORE / "renderer.h").read_text(encoding="utf-8")
        self.assertNotIn("<stdbool.h>", public_header)

    def test_native_backend_calls_are_classified_outside_engine_core(self):
        report = audit.build_report(REPO_ROOT, "tracked-core")
        files = {entry["path"]: entry for entry in report["native_api"]["files"]}
        backend_path = "src/renderer/backend/opengl/opengl_backend.c"
        self.assertEqual("backend_opengl", files[backend_path]["category"])
        self.assertNotIn(
            backend_path,
            report["native_api"]["migration_candidate_files"],
        )

    def test_compat_frontend_allows_cpu_surfaces_but_no_native_gpu_api(self):
        forbidden_include = re.compile(
            r'^\s*#\s*include\s*[<"][^>"]*'
            r'(?:OpenGL|GL[/\\]|glew|tgl\.h|Metal|vulkan|d3d|SDL_gpu)',
            re.IGNORECASE | re.MULTILINE,
        )
        forbidden_symbol = re.compile(
            r"\b(?:GLuint|GLenum|Vk[A-Z]\w*|MTL[A-Z]\w*|"
            r"ID3D12\w*|SDL_GPU\w*)\b|\bgl[A-Z]\w*\s*\("
        )
        sources = sorted(COMPAT_FRONTEND.rglob("*.[ch]"))
        self.assertGreater(len(sources), 0)
        for source in sources:
            text = source.read_text(encoding="utf-8")
            self.assertNotRegex(text, forbidden_include, source.as_posix())
            self.assertNotRegex(text, forbidden_symbol, source.as_posix())

    def test_comment_stripping_preserves_lines_and_ignores_fake_features(self):
        source = """// gl_FragColor = vec4(0.0);\nvoid main() {\n/* texture3D(fake, uv); */\ngl_FragColor = texture2D(tex, uv);\n}\n"""
        stripped = audit.strip_c_style_comments(source)
        self.assertEqual(source.count("\n"), stripped.count("\n"))
        self.assertNotIn("texture3D", stripped)
        self.assertEqual(1, len(re.findall(r"\bgl_FragColor\b", stripped)))

    def test_uniform_parser_handles_precision_arrays_and_multiple_names(self):
        source = """uniform highp vec4 color;\nuniform float weights[4], bias = 1.0;\n"""
        uniforms = audit.parse_uniforms(source)
        self.assertEqual(
            [
                {"array": None, "line": 1, "name": "color", "type": "vec4"},
                {"array": "4", "line": 2, "name": "weights", "type": "float"},
                {"array": None, "line": 2, "name": "bias", "type": "float"},
            ],
            uniforms,
        )

    def test_tracked_core_report_contains_known_legacy_interface(self):
        report = audit.build_report(REPO_ROOT, "tracked-core")
        shaders = {entry["path"]: entry for entry in report["shader_corpus"]["files"]}
        shader = shaders["game/modules/tome/data/gfx/shaders/map/default.vert"]
        self.assertIn("gl_FrontColor", shader["features"])
        self.assertEqual(
            {"frag": ["map/default"], "vert": ["map/default"]},
            shader["descriptor"]["stage_references"],
        )
        self.assertEqual(
            {"frag": 72, "vert": 3},
            report["shader_corpus"]["summary"]["files_by_stage"],
        )

    def test_checked_in_core_baseline_matches(self):
        self.assertTrue(BASELINE.is_file(), f"missing baseline: {BASELINE}")
        report = audit.build_report(REPO_ROOT, "tracked-core")
        self.assertEqual(
            BASELINE.read_text(encoding="utf-8"),
            audit.canonical_json(report),
            "renderer audit changed; inspect and regenerate the baseline intentionally",
        )

    def test_fixture_registry_is_unique_and_contract_linked(self):
        registry = json.loads(FIXTURES.read_text(encoding="utf-8"))
        contract_text = LEGACY_CONTRACT.read_text(encoding="utf-8")
        declared_contracts = set(
            re.findall(r"^\| (LC-[A-Z]+-[0-9]{2}) \|", contract_text, re.MULTILINE)
        )
        self.assertEqual(1, registry["schema_version"])
        fixture_ids = [fixture["id"] for fixture in registry["fixtures"]]
        self.assertEqual(len(fixture_ids), len(set(fixture_ids)))
        self.assertGreater(len(fixture_ids), 0)
        for fixture in registry["fixtures"]:
            self.assertIn(fixture["status"], {"capture-required", "recorded"})
            self.assertGreater(len(fixture["contract_ids"]), 0)
            if fixture["status"] == "recorded":
                self.assertIn("evidence", fixture)
                self.assertIn("runner", fixture["evidence"])
                self.assertIn("source", fixture["evidence"])
            for contract_id in fixture["contract_ids"]:
                self.assertRegex(contract_id, r"^LC-[A-Z]+-[0-9]{2}$")
                self.assertIn(contract_id, declared_contracts)


if __name__ == "__main__":
    unittest.main()
