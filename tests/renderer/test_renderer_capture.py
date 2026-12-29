from __future__ import annotations

import importlib.util
import json
import struct
import tempfile
import unittest
import zlib
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
CAPTURE_SCRIPT = (
    REPO_ROOT / "tools" / "renderer-capture" / "renderer_capture.py"
)
FIXTURE_REGISTRY = REPO_ROOT / "tests" / "renderer" / "fixtures.json"


def load_capture_module():
    spec = importlib.util.spec_from_file_location("renderer_capture", CAPTURE_SCRIPT)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"unable to import {CAPTURE_SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


capture = load_capture_module()


def png_chunk(kind: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(kind)
    crc = zlib.crc32(data, crc) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", crc)


def make_rgb_png(width: int, height: int, pixels: bytes) -> bytes:
    stride = width * 3
    rows = b"".join(
        b"\x00" + pixels[row * stride : (row + 1) * stride]
        for row in range(height)
    )
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        capture.PNG_SIGNATURE
        + png_chunk(b"IHDR", ihdr)
        + png_chunk(b"IDAT", zlib.compress(rows))
        + png_chunk(b"IEND", b"")
    )


def make_metadata(png_path: Path, encoded: bytes, seed=17) -> dict:
    return {
        "schema": capture.CAPTURE_SCHEMA,
        "scene": "unit-scene",
        "scene_driver": "unit-static-scene",
        "platform": "test",
        "renderer_backend": "mock",
        "sdl_video_driver": "mock",
        "gpu": {
            "api": "Mock",
            "api_version": "1",
            "vendor": "Test",
            "device": "Test Device",
            "driver": "1",
        },
        "normal_redraws": 4,
        "target_redraw": 4,
        "total_keyframes_before_screenshot": 4,
        "total_keyframes_at_readback": 5,
        "timing": {
            "policy": capture.FIXED_TIMING_POLICY,
            "keyframes_per_redraw": 1,
            "nominal_keyframe_rate_hz": 30,
            "origin": "first-observed-normal-redraw-with-current-game",
            "virtual_millis_before_screenshot": 133,
            "virtual_millis_at_readback": 166,
        },
        "window_extent": {"width": 2, "height": 1},
        "drawable_extent": {"width": 2, "height": 1},
        "engine_window_extent": {"width": 2, "height": 1},
        "capture_window_extent": {"width": 2, "height": 1},
        "screen_zoom_micros": 1_000_000,
        "logical_extent_micros": {"width": 2_000_000, "height": 1_000_000},
        "pixel_density_ratio": {
            "x_numerator": 2,
            "x_denominator": 2,
            "y_numerator": 1,
            "y_denominator": 1,
        },
        "readback": {
            "origin": "top-left",
            "png_color_type": 2,
            "png_width": 2,
            "png_height": 1,
        },
        "png": {
            "path": str(png_path),
            "byte_count": len(encoded),
            "fnv1a64": capture.fnv1a64(encoded),
        },
        "random_seed": seed,
        "determinism_note": "unit fixture",
    }


class RendererCaptureTests(unittest.TestCase):
    def write_capture(self, directory: Path, name: str, pixels: bytes, seed=17):
        png_path = directory / f"{name}.png"
        metadata_path = directory / f"{name}.json"
        encoded = make_rgb_png(2, 1, pixels)
        png_path.write_bytes(encoded)
        metadata_path.write_text(
            json.dumps(make_metadata(png_path, encoded, seed=seed)),
            encoding="utf-8",
        )
        return metadata_path, png_path

    def test_validate_checks_png_and_metadata(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "valid", bytes((1, 2, 3, 4, 5, 6))
            )
            result = capture.validate_capture(metadata_path)
            self.assertEqual(bytes((1, 2, 3, 4, 5, 6)), result["image"]["pixels"])

            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            metadata["png"]["fnv1a64"] = "0000000000000000"
            metadata_path.write_text(json.dumps(metadata), encoding="utf-8")
            with self.assertRaisesRegex(capture.CaptureError, "FNV-1a"):
                capture.validate_capture(metadata_path)

    def test_compare_exact_and_tolerance(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            baseline_path, _ = self.write_capture(
                directory, "baseline", bytes((10, 20, 30, 40, 50, 60))
            )
            candidate_path, _ = self.write_capture(
                directory, "candidate", bytes((11, 20, 30, 40, 50, 60))
            )
            baseline = capture.validate_capture(baseline_path)
            candidate = capture.validate_capture(candidate_path)
            with self.assertRaisesRegex(capture.CaptureError, "max channel delta"):
                capture.compare_captures(baseline, candidate)
            result = capture.compare_captures(
                baseline,
                candidate,
                max_channel_delta=1,
                max_rmse=0.5,
                max_different_pixel_ratio=0.5,
            )
            self.assertEqual(1, result["different_pixels"])
            self.assertEqual(1, result["max_channel_delta"])

    def test_compare_rejects_unseeded_golden(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "unseeded", bytes((1, 2, 3, 4, 5, 6)), seed=None
            )
            unseeded = capture.validate_capture(metadata_path)
            with self.assertRaisesRegex(capture.CaptureError, "random_seed is null"):
                capture.compare_captures(unseeded, unseeded)
            result = capture.compare_captures(
                unseeded, unseeded, allow_unseeded=True
            )
            self.assertEqual(0, result["different_pixels"])

    def test_validate_rejects_inconsistent_fixed_timeline(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "bad-timeline", bytes((1, 2, 3, 4, 5, 6))
            )
            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            metadata["timing"]["virtual_millis_at_readback"] = 167
            metadata_path.write_text(json.dumps(metadata), encoding="utf-8")
            with self.assertRaisesRegex(capture.CaptureError, "does not match"):
                capture.validate_capture(metadata_path)

    def test_compare_rejects_realtime_golden(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "realtime", bytes((1, 2, 3, 4, 5, 6))
            )
            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            metadata["timing"] = {
                "policy": capture.REALTIME_TIMING_POLICY,
                "keyframes_per_redraw": None,
                "nominal_keyframe_rate_hz": 30,
                "origin": "process-runtime",
                "virtual_millis_before_screenshot": None,
                "virtual_millis_at_readback": None,
            }
            metadata_path.write_text(json.dumps(metadata), encoding="utf-8")
            realtime = capture.validate_capture(metadata_path)
            with self.assertRaisesRegex(capture.CaptureError, "realtime"):
                capture.compare_captures(realtime, realtime)
            result = capture.compare_captures(
                realtime, realtime, allow_realtime=True
            )
            self.assertEqual(0, result["different_pixels"])

    def test_compare_rejects_undriven_scene_golden(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "undriven", bytes((1, 2, 3, 4, 5, 6))
            )
            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            metadata["scene_driver"] = "none"
            metadata_path.write_text(json.dumps(metadata), encoding="utf-8")
            undriven = capture.validate_capture(metadata_path)
            with self.assertRaisesRegex(capture.CaptureError, "scene_driver"):
                capture.compare_captures(undriven, undriven)
            result = capture.compare_captures(
                undriven, undriven, allow_undriven_scene=True
            )
            self.assertEqual(0, result["different_pixels"])

    def test_validate_rejects_mismatched_capture_window_extent(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "bad-window", bytes((1, 2, 3, 4, 5, 6))
            )
            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            metadata["capture_window_extent"] = {"width": 3, "height": 1}
            metadata_path.write_text(json.dumps(metadata), encoding="utf-8")
            with self.assertRaisesRegex(capture.CaptureError, "must equal"):
                capture.validate_capture(metadata_path)

    def test_compare_rejects_unfixed_extent_golden(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            metadata_path, _ = self.write_capture(
                directory, "unfixed-window", bytes((1, 2, 3, 4, 5, 6))
            )
            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            metadata["capture_window_extent"] = None
            metadata_path.write_text(json.dumps(metadata), encoding="utf-8")
            unfixed = capture.validate_capture(metadata_path)
            with self.assertRaisesRegex(capture.CaptureError, "unfixed-extent"):
                capture.compare_captures(unfixed, unfixed)
            result = capture.compare_captures(
                unfixed, unfixed, allow_unfixed_extent=True
            )
            self.assertEqual(0, result["different_pixels"])

    def test_main_menu_fixture_records_only_the_fixed_driven_baseline(self):
        registry = json.loads(FIXTURE_REGISTRY.read_text(encoding="utf-8"))
        fixture = next(
            item for item in registry["fixtures"]
            if item["id"] == "full-frame-main-menu"
        )
        self.assertEqual("recorded", fixture["status"])
        self.assertEqual(2, fixture["evidence"]["observed_exact_pixel_repeats"])
        self.assertEqual(
            "b1d04e4c4f24b9a0",
            fixture["evidence"]["observed_macos_opengl_fnv1a64"],
        )
        self.assertIn(
            "fixed-keyframes-per-redraw",
            fixture["evidence"]["debug_runner"],
        )
        self.assertIn(
            "static-main-menu", fixture["evidence"]["debug_runner"]
        )
        self.assertIn(
            "800x600", fixture["evidence"]["debug_runner"]
        )
        reference_metadata = (
            REPO_ROOT / fixture["evidence"]["reference_metadata"]
        )
        reference = capture.validate_capture(reference_metadata)
        self.assertEqual(
            "b1d04e4c4f24b9a0", reference["metadata"]["png"]["fnv1a64"]
        )

    def test_boot_map_fixture_records_the_fixed_two_phase_driver(self):
        registry = json.loads(FIXTURE_REGISTRY.read_text(encoding="utf-8"))
        fixture = next(
            item for item in registry["fixtures"]
            if item["id"] == "full-frame-boot-map"
        )
        self.assertEqual("recorded", fixture["status"])
        self.assertEqual(2, fixture["evidence"]["observed_exact_pixel_repeats"])
        self.assertEqual(
            "ed671e7d1b12cc7f",
            fixture["evidence"]["observed_macos_opengl_fnv1a64"],
        )
        self.assertIn(
            "fixed-keyframes-per-redraw",
            fixture["evidence"]["debug_runner"],
        )
        self.assertIn("static-boot-map", fixture["evidence"]["debug_runner"])
        self.assertIn("800x600", fixture["evidence"]["debug_runner"])
        self.assertIn("exact-identity", fixture["evidence"]["scene_invariants"])
        self.assertIn("map FBO", fixture["evidence"]["scene_invariants"])
        self.assertIn("full_fbo", fixture["evidence"]["scene_invariants"])
        reference_metadata = REPO_ROOT / fixture["evidence"]["reference_metadata"]
        reference = capture.validate_capture(reference_metadata)
        self.assertEqual("static-boot-map", reference["metadata"]["scene_driver"])
        self.assertEqual(
            "ed671e7d1b12cc7f", reference["metadata"]["png"]["fnv1a64"]
        )


if __name__ == "__main__":
    unittest.main()
