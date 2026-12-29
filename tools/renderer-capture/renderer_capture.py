#!/usr/bin/env python3
"""Validate and compare T-Engine full-frame Renderer captures."""

from __future__ import annotations

import argparse
import json
import math
import struct
import sys
import zlib
from pathlib import Path
from typing import Any


PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
CAPTURE_SCHEMA = "te4-renderer-capture-v2"
FIXED_TIMING_POLICY = "fixed-keyframes-per-redraw"
REALTIME_TIMING_POLICY = "realtime-reference-fps"
FNV1A64_OFFSET = 14695981039346656037
FNV1A64_PRIME = 1099511628211


class CaptureError(ValueError):
    """Raised when a capture artifact violates the capture contract."""


def fnv1a64(data: bytes) -> str:
    value = FNV1A64_OFFSET
    for byte in data:
        value ^= byte
        value = (value * FNV1A64_PRIME) & 0xFFFFFFFFFFFFFFFF
    return f"{value:016x}"


def _paeth(left: int, above: int, upper_left: int) -> int:
    estimate = left + above - upper_left
    left_distance = abs(estimate - left)
    above_distance = abs(estimate - above)
    upper_left_distance = abs(estimate - upper_left)
    if left_distance <= above_distance and left_distance <= upper_left_distance:
        return left
    if above_distance <= upper_left_distance:
        return above
    return upper_left


def read_png(path: Path) -> dict[str, Any]:
    encoded = path.read_bytes()
    if not encoded.startswith(PNG_SIGNATURE):
        raise CaptureError(f"{path}: invalid PNG signature")

    cursor = len(PNG_SIGNATURE)
    ihdr: tuple[int, int, int, int, int, int, int] | None = None
    compressed = bytearray()
    saw_iend = False
    while cursor < len(encoded):
        if cursor + 12 > len(encoded):
            raise CaptureError(f"{path}: truncated PNG chunk")
        length = struct.unpack_from(">I", encoded, cursor)[0]
        chunk_type = encoded[cursor + 4 : cursor + 8]
        data_start = cursor + 8
        data_end = data_start + length
        crc_end = data_end + 4
        if crc_end > len(encoded):
            raise CaptureError(f"{path}: truncated {chunk_type!r} chunk")
        chunk_data = encoded[data_start:data_end]
        expected_crc = struct.unpack_from(">I", encoded, data_end)[0]
        actual_crc = zlib.crc32(chunk_type)
        actual_crc = zlib.crc32(chunk_data, actual_crc) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            raise CaptureError(f"{path}: bad {chunk_type!r} CRC")
        if chunk_type == b"IHDR":
            if ihdr is not None or length != 13 or cursor != 8:
                raise CaptureError(f"{path}: invalid IHDR")
            ihdr = struct.unpack(">IIBBBBB", chunk_data)
        elif chunk_type == b"IDAT":
            compressed.extend(chunk_data)
        elif chunk_type == b"IEND":
            if length != 0:
                raise CaptureError(f"{path}: invalid IEND")
            saw_iend = True
            cursor = crc_end
            break
        cursor = crc_end

    if ihdr is None or not saw_iend or cursor != len(encoded):
        raise CaptureError(f"{path}: incomplete PNG")
    width, height, bit_depth, color_type, compression, filtering, interlace = ihdr
    if width <= 0 or height <= 0:
        raise CaptureError(f"{path}: empty PNG extent")
    if bit_depth != 8 or color_type not in (2, 6):
        raise CaptureError(
            f"{path}: only 8-bit RGB/RGBA PNG is supported, got "
            f"depth={bit_depth} color_type={color_type}"
        )
    if compression != 0 or filtering != 0 or interlace != 0:
        raise CaptureError(f"{path}: unsupported PNG encoding")

    channels = 3 if color_type == 2 else 4
    stride = width * channels
    expected_size = (stride + 1) * height
    try:
        filtered = zlib.decompress(bytes(compressed))
    except zlib.error as error:
        raise CaptureError(f"{path}: invalid IDAT stream: {error}") from error
    if len(filtered) != expected_size:
        raise CaptureError(
            f"{path}: decoded size {len(filtered)} != expected {expected_size}"
        )

    pixels = bytearray(stride * height)
    source = 0
    for row_index in range(height):
        filter_type = filtered[source]
        source += 1
        if filter_type > 4:
            raise CaptureError(f"{path}: unsupported row filter {filter_type}")
        row_start = row_index * stride
        previous_start = row_start - stride
        for column in range(stride):
            raw = filtered[source]
            source += 1
            left = pixels[row_start + column - channels] if column >= channels else 0
            above = pixels[previous_start + column] if row_index > 0 else 0
            upper_left = (
                pixels[previous_start + column - channels]
                if row_index > 0 and column >= channels
                else 0
            )
            if filter_type == 0:
                predictor = 0
            elif filter_type == 1:
                predictor = left
            elif filter_type == 2:
                predictor = above
            elif filter_type == 3:
                predictor = (left + above) // 2
            else:
                predictor = _paeth(left, above, upper_left)
            pixels[row_start + column] = (raw + predictor) & 0xFF

    return {
        "path": path,
        "encoded": encoded,
        "width": width,
        "height": height,
        "color_type": color_type,
        "channels": channels,
        "pixels": bytes(pixels),
    }


def _mapping(value: Any, label: str) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise CaptureError(f"{label} must be an object")
    return value


def _positive_int(value: Any, label: str) -> int:
    if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
        raise CaptureError(f"{label} must be a positive integer")
    return value


def _nonnegative_int(value: Any, label: str) -> int:
    if isinstance(value, bool) or not isinstance(value, int) or value < 0:
        raise CaptureError(f"{label} must be a non-negative integer")
    return value


def _nonempty_string(value: Any, label: str) -> str:
    if not isinstance(value, str) or not value:
        raise CaptureError(f"{label} must be a non-empty string")
    return value


def _extent(value: Any, label: str) -> tuple[int, int]:
    mapping = _mapping(value, label)
    return (
        _positive_int(mapping.get("width"), f"{label}.width"),
        _positive_int(mapping.get("height"), f"{label}.height"),
    )


def resolve_png_path(metadata_path: Path, metadata: dict[str, Any],
                     override: Path | None) -> Path:
    if override is not None:
        return override
    recorded = Path(_nonempty_string(
        _mapping(metadata.get("png"), "png").get("path"), "png.path"
    ))
    if recorded.is_file():
        return recorded
    sibling = metadata_path.parent / recorded.name
    if sibling.is_file():
        return sibling
    raise CaptureError(
        f"PNG not found at {recorded} or {sibling}; pass --png explicitly"
    )


def validate_capture(metadata_path: Path,
                     png_override: Path | None = None) -> dict[str, Any]:
    try:
        metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise CaptureError(f"{metadata_path}: invalid metadata: {error}") from error
    metadata = _mapping(metadata, "capture metadata")
    if metadata.get("schema") != CAPTURE_SCHEMA:
        raise CaptureError(
            f"schema must be {CAPTURE_SCHEMA!r}, got {metadata.get('schema')!r}"
        )
    for field in ("scene", "platform", "renderer_backend", "sdl_video_driver"):
        _nonempty_string(metadata.get(field), field)
    _nonempty_string(metadata.get("scene_driver"), "scene_driver")
    gpu = _mapping(metadata.get("gpu"), "gpu")
    for field in ("api", "api_version", "vendor", "device", "driver"):
        _nonempty_string(gpu.get(field), f"gpu.{field}")

    normal_redraws = _positive_int(metadata.get("normal_redraws"), "normal_redraws")
    target_redraw = _positive_int(metadata.get("target_redraw"), "target_redraw")
    if normal_redraws != target_redraw:
        raise CaptureError("normal_redraws must equal target_redraw")
    keyframes_before = _nonnegative_int(
        metadata.get("total_keyframes_before_screenshot"),
        "total_keyframes_before_screenshot",
    )
    keyframes_at_readback = _nonnegative_int(
        metadata.get("total_keyframes_at_readback"),
        "total_keyframes_at_readback",
    )
    if keyframes_at_readback < keyframes_before:
        raise CaptureError(
            "total_keyframes_at_readback must not precede the screenshot redraw"
        )
    timing = _mapping(metadata.get("timing"), "timing")
    timing_policy = _nonempty_string(timing.get("policy"), "timing.policy")
    nominal_rate = _positive_int(
        timing.get("nominal_keyframe_rate_hz"),
        "timing.nominal_keyframe_rate_hz",
    )
    if nominal_rate != 30:
        raise CaptureError("timing.nominal_keyframe_rate_hz must be 30")
    if timing_policy == FIXED_TIMING_POLICY:
        fixed_keyframes = _positive_int(
            timing.get("keyframes_per_redraw"),
            "timing.keyframes_per_redraw",
        )
        if fixed_keyframes > 30:
            raise CaptureError("timing.keyframes_per_redraw must be in [1,30]")
        if timing.get("origin") != (
            "first-observed-normal-redraw-with-current-game"
        ):
            raise CaptureError("fixed timing has an invalid origin")
        if keyframes_at_readback - keyframes_before != fixed_keyframes:
            raise CaptureError(
                "fixed timing must advance exactly once for screenshot readback"
            )
        virtual_before = _nonnegative_int(
            timing.get("virtual_millis_before_screenshot"),
            "timing.virtual_millis_before_screenshot",
        )
        virtual_at_readback = _nonnegative_int(
            timing.get("virtual_millis_at_readback"),
            "timing.virtual_millis_at_readback",
        )
        expected_before = keyframes_before * 1000 // nominal_rate
        expected_at_readback = keyframes_at_readback * 1000 // nominal_rate
        if virtual_before != expected_before:
            raise CaptureError(
                "timing.virtual_millis_before_screenshot does not match keyframes"
            )
        if virtual_at_readback != expected_at_readback:
            raise CaptureError(
                "timing.virtual_millis_at_readback does not match keyframes"
            )
    elif timing_policy == REALTIME_TIMING_POLICY:
        if timing.get("keyframes_per_redraw") is not None:
            raise CaptureError(
                "realtime timing.keyframes_per_redraw must be null"
            )
        if timing.get("origin") != "process-runtime":
            raise CaptureError("realtime timing has an invalid origin")
        if timing.get("virtual_millis_before_screenshot") is not None or (
            timing.get("virtual_millis_at_readback") is not None
        ):
            raise CaptureError("realtime timing virtual milliseconds must be null")
    else:
        raise CaptureError(f"unsupported timing.policy {timing_policy!r}")
    window_extent = _extent(metadata.get("window_extent"), "window_extent")
    drawable_extent = _extent(metadata.get("drawable_extent"), "drawable_extent")
    engine_extent = _extent(
        metadata.get("engine_window_extent"), "engine_window_extent"
    )
    configured_extent_value = metadata.get("capture_window_extent")
    configured_extent = (
        None
        if configured_extent_value is None
        else _extent(configured_extent_value, "capture_window_extent")
    )
    if configured_extent is not None and (
        configured_extent != window_extent or configured_extent != engine_extent
    ):
        raise CaptureError(
            "capture_window_extent must equal window_extent and "
            "engine_window_extent"
        )
    zoom_micros = _positive_int(
        metadata.get("screen_zoom_micros"), "screen_zoom_micros"
    )
    logical_extent = _extent(
        metadata.get("logical_extent_micros"), "logical_extent_micros"
    )
    expected_logical = tuple(
        int(dimension * 1_000_000_000_000 / zoom_micros + 0.5)
        for dimension in engine_extent
    )
    if logical_extent != expected_logical:
        raise CaptureError(
            f"logical_extent_micros {logical_extent} != expected {expected_logical}"
        )

    density = _mapping(metadata.get("pixel_density_ratio"), "pixel_density_ratio")
    expected_density = {
        "x_numerator": drawable_extent[0],
        "x_denominator": window_extent[0],
        "y_numerator": drawable_extent[1],
        "y_denominator": window_extent[1],
    }
    for field, expected in expected_density.items():
        actual = _positive_int(density.get(field), f"pixel_density_ratio.{field}")
        if actual != expected:
            raise CaptureError(
                f"pixel_density_ratio.{field} {actual} != expected {expected}"
            )

    readback = _mapping(metadata.get("readback"), "readback")
    if readback.get("origin") != "top-left":
        raise CaptureError("readback.origin must be 'top-left'")
    recorded_width = _positive_int(readback.get("png_width"), "readback.png_width")
    recorded_height = _positive_int(readback.get("png_height"), "readback.png_height")
    recorded_color_type = _nonnegative_int(
        readback.get("png_color_type"), "readback.png_color_type"
    )
    if (recorded_width, recorded_height) != drawable_extent:
        raise CaptureError("PNG extent must equal drawable_extent")

    png_metadata = _mapping(metadata.get("png"), "png")
    recorded_size = _positive_int(png_metadata.get("byte_count"), "png.byte_count")
    recorded_hash = _nonempty_string(png_metadata.get("fnv1a64"), "png.fnv1a64")
    if len(recorded_hash) != 16 or any(
        character not in "0123456789abcdef" for character in recorded_hash
    ):
        raise CaptureError("png.fnv1a64 must be 16 lowercase hexadecimal digits")

    seed = metadata.get("random_seed")
    if seed is not None:
        _nonnegative_int(seed, "random_seed")
    _nonempty_string(metadata.get("determinism_note"), "determinism_note")

    png_path = resolve_png_path(metadata_path, metadata, png_override)
    try:
        image = read_png(png_path)
    except OSError as error:
        raise CaptureError(f"{png_path}: unable to read PNG: {error}") from error
    if len(image["encoded"]) != recorded_size:
        raise CaptureError(
            f"PNG byte count {len(image['encoded'])} != metadata {recorded_size}"
        )
    actual_hash = fnv1a64(image["encoded"])
    if actual_hash != recorded_hash:
        raise CaptureError(f"PNG FNV-1a {actual_hash} != metadata {recorded_hash}")
    if (image["width"], image["height"], image["color_type"]) != (
        recorded_width,
        recorded_height,
        recorded_color_type,
    ):
        raise CaptureError("PNG IHDR does not match readback metadata")
    return {"metadata": metadata, "image": image, "metadata_path": metadata_path}


def compare_captures(
    baseline: dict[str, Any],
    candidate: dict[str, Any],
    *,
    allow_unseeded: bool = False,
    allow_realtime: bool = False,
    allow_undriven_scene: bool = False,
    allow_unfixed_extent: bool = False,
    max_channel_delta: int = 0,
    max_rmse: float = 0.0,
    max_different_pixel_ratio: float = 0.0,
) -> dict[str, Any]:
    baseline_metadata = baseline["metadata"]
    candidate_metadata = candidate["metadata"]
    stable_fields = (
        "scene",
        "scene_driver",
        "platform",
        "target_redraw",
        "total_keyframes_before_screenshot",
        "total_keyframes_at_readback",
        "timing",
        "window_extent",
        "drawable_extent",
        "engine_window_extent",
        "capture_window_extent",
        "screen_zoom_micros",
        "logical_extent_micros",
        "pixel_density_ratio",
        "readback",
        "random_seed",
    )
    for field in stable_fields:
        if baseline_metadata.get(field) != candidate_metadata.get(field):
            raise CaptureError(f"capture metadata differs at {field}")
    if baseline_metadata.get("random_seed") is None and not allow_unseeded:
        raise CaptureError(
            "random_seed is null; pass --allow-unseeded only for a non-golden smoke"
        )
    if (
        baseline_metadata["timing"]["policy"] != FIXED_TIMING_POLICY
        and not allow_realtime
    ):
        raise CaptureError(
            "timing policy is realtime; pass --allow-realtime only for a "
            "non-golden smoke"
        )
    if (
        baseline_metadata["scene_driver"] == "none"
        and not allow_undriven_scene
    ):
        raise CaptureError(
            "scene_driver is none; pass --allow-undriven-scene only for a "
            "non-golden smoke"
        )
    if (
        baseline_metadata["capture_window_extent"] is None
        and not allow_unfixed_extent
    ):
        raise CaptureError(
            "capture_window_extent is null; pass --allow-unfixed-extent only "
            "for a non-golden smoke"
        )
    if not 0 <= max_channel_delta <= 255:
        raise CaptureError("max_channel_delta must be in [0,255]")
    if max_rmse < 0:
        raise CaptureError("max_rmse must be non-negative")
    if not 0 <= max_different_pixel_ratio <= 1:
        raise CaptureError("max_different_pixel_ratio must be in [0,1]")

    baseline_image = baseline["image"]
    candidate_image = candidate["image"]
    if (
        baseline_image["width"],
        baseline_image["height"],
        baseline_image["color_type"],
    ) != (
        candidate_image["width"],
        candidate_image["height"],
        candidate_image["color_type"],
    ):
        raise CaptureError("PNG formats differ")

    channels = baseline_image["channels"]
    baseline_pixels = baseline_image["pixels"]
    candidate_pixels = candidate_image["pixels"]
    squared_error = 0
    absolute_error = 0
    largest_delta = 0
    different_pixels = 0
    for pixel_start in range(0, len(baseline_pixels), channels):
        pixel_differs = False
        for channel in range(channels):
            delta = abs(
                baseline_pixels[pixel_start + channel]
                - candidate_pixels[pixel_start + channel]
            )
            squared_error += delta * delta
            absolute_error += delta
            largest_delta = max(largest_delta, delta)
            pixel_differs = pixel_differs or delta != 0
        different_pixels += int(pixel_differs)
    channel_count = len(baseline_pixels)
    pixel_count = baseline_image["width"] * baseline_image["height"]
    rmse = math.sqrt(squared_error / channel_count)
    different_pixel_ratio = different_pixels / pixel_count
    result = {
        "different_pixels": different_pixels,
        "different_pixel_ratio": different_pixel_ratio,
        "max_channel_delta": largest_delta,
        "mean_absolute_channel_error": absolute_error / channel_count,
        "rmse": rmse,
        "pixel_count": pixel_count,
    }
    failures = []
    if largest_delta > max_channel_delta:
        failures.append(
            f"max channel delta {largest_delta} > {max_channel_delta}"
        )
    if rmse > max_rmse:
        failures.append(f"RMSE {rmse:.8f} > {max_rmse:.8f}")
    if different_pixel_ratio > max_different_pixel_ratio:
        failures.append(
            "different pixel ratio "
            f"{different_pixel_ratio:.8f} > {max_different_pixel_ratio:.8f}"
        )
    if failures:
        raise CaptureError("; ".join(failures))
    return result


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    validate = subparsers.add_parser("validate", help="validate one capture")
    validate.add_argument("metadata", type=Path)
    validate.add_argument("--png", type=Path)

    compare = subparsers.add_parser("compare", help="compare two captures")
    compare.add_argument("baseline_metadata", type=Path)
    compare.add_argument("candidate_metadata", type=Path)
    compare.add_argument("--baseline-png", type=Path)
    compare.add_argument("--candidate-png", type=Path)
    compare.add_argument("--allow-unseeded", action="store_true")
    compare.add_argument("--allow-realtime", action="store_true")
    compare.add_argument("--allow-undriven-scene", action="store_true")
    compare.add_argument("--allow-unfixed-extent", action="store_true")
    compare.add_argument("--max-channel-delta", type=int, default=0)
    compare.add_argument("--max-rmse", type=float, default=0.0)
    compare.add_argument("--max-different-pixel-ratio", type=float, default=0.0)
    return parser


def main(argv: list[str] | None = None) -> int:
    arguments = _build_parser().parse_args(argv)
    try:
        if arguments.command == "validate":
            capture = validate_capture(arguments.metadata, arguments.png)
            image = capture["image"]
            print(
                f"capture valid: {capture['metadata']['scene']} "
                f"{image['width']}x{image['height']} "
                f"{capture['metadata']['png']['fnv1a64']}"
            )
        else:
            baseline = validate_capture(
                arguments.baseline_metadata, arguments.baseline_png
            )
            candidate = validate_capture(
                arguments.candidate_metadata, arguments.candidate_png
            )
            result = compare_captures(
                baseline,
                candidate,
                allow_unseeded=arguments.allow_unseeded,
                allow_realtime=arguments.allow_realtime,
                allow_undriven_scene=arguments.allow_undriven_scene,
                allow_unfixed_extent=arguments.allow_unfixed_extent,
                max_channel_delta=arguments.max_channel_delta,
                max_rmse=arguments.max_rmse,
                max_different_pixel_ratio=arguments.max_different_pixel_ratio,
            )
            print(json.dumps(result, sort_keys=True))
    except (CaptureError, OSError) as error:
        print(f"renderer capture: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
