#!/usr/bin/env python3
"""
Stage 2: Standalone Zero-Proprietary-Dependency Icon Renderer
-------------------------------------------------------------
Reads ONLY:
  - tools/open-art/icon_recipes.json (pure numeric recipe table)
  - tools/open-art/vendor/game-icons-full/ (official game-icons.net SVGs)

NEVER reads or touches any proprietary ToME4 image directory.

Outputs:
  - game/modules/tome/data/gfx/open_art/talents/*.png  (1,347 RGBA 64x64 PNGs incl. default.png)
  - game/modules/tome/data/gfx/open_art/effects/*.png  (131 RGBA 64x64 PNGs incl. default.png)
  - tools/open-art/icon_credits.txt                    (every unique game-icons.net author used)
  - tools/open-art/qa/qa_fixed_icons.png               (when --qa is passed; 100% open-art only)
"""

from __future__ import annotations

import argparse
import io
import json
import math
import os
import re
import subprocess
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from typing import Dict, List, Tuple

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
SVG_REPO = ROOT / "tools/open-art/vendor/game-icons-full"
RECIPES_JSON = ROOT / "tools/open-art/icon_recipes.json"
OUT_OPEN_ART = ROOT / "game/modules/tome/data/gfx/open_art"
OUT_CREDITS = ROOT / "tools/open-art/icon_credits.txt"
OUT_QA = ROOT / "tools/open-art/qa/qa_fixed_icons.png"
OUT_QA_EFFECTS = ROOT / "tools/open-art/qa/qa_status_icons_redesigned.png"

RENDER_SIZE = 64
INNER_SVG_SIZE = 60  # Centered at (2, 2) inside 64x64 for clean margin inside 1px #262b36 frame
FRAME_RGB = (38, 43, 54)  # #262b36
BG_BASE = (8, 9, 12)      # #08090c

BG_PATH_RE = re.compile(r'<path\s+d="M0 0h512v512H0z"\s*/?>')


def rel_luminance(rgb: Tuple[int, int, int]) -> float:
    return (0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]) / 255.0


def lift_color_to_luminance(rgb: Tuple[int, int, int], target_l: float) -> Tuple[int, int, int]:
    r, g, b = float(rgb[0]), float(rgb[1]), float(rgb[2])
    cur_l = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
    if cur_l >= target_l:
        return (int(round(r)), int(round(g)), int(round(b)))
    if cur_l < 1e-4:
        v = int(round(min(255.0, target_l * 255.0)))
        return (v, v, v)

    peak = max(r, g, b)
    scale = min(target_l / cur_l, 252.0 / peak if peak > 0 else 1.0)
    r *= scale
    g *= scale
    b *= scale

    cur_l = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
    if cur_l < target_l:
        if r >= b and r > g:
            tint = (255.0, 215.0, 150.0)
        elif b > r and b > g:
            tint = (175.0, 240.0, 255.0)
        else:
            tint = (255.0, 255.0, 255.0)
        tint_l = (0.2126 * tint[0] + 0.7152 * tint[1] + 0.0722 * tint[2]) / 255.0
        t = min(1.0, max(0.0, (target_l - cur_l) / max(1e-4, tint_l - cur_l)))
        r = r + (tint[0] - r) * t
        g = g + (tint[1] - g) * t
        b = b + (tint[2] - b) * t

    return (
        min(255, max(0, int(round(r)))),
        min(255, max(0, int(round(g)))),
        min(255, max(0, int(round(b)))),
    )


def enforce_luminance_floor(
    top_rgb: Tuple[int, int, int], bot_rgb: Tuple[int, int, int]
) -> Tuple[Tuple[int, int, int], Tuple[int, int, int]]:
    lt = rel_luminance(top_rgb)
    lb = rel_luminance(bot_rgb)
    t, b = top_rgb, bot_rgb
    if max(lt, lb) < 0.52:
        if lt >= lb:
            t = lift_color_to_luminance(t, 0.56)
            b = lift_color_to_luminance(b, 0.36)
        else:
            b = lift_color_to_luminance(b, 0.56)
            t = lift_color_to_luminance(t, 0.36)
    else:
        if lt < 0.36:
            t = lift_color_to_luminance(t, 0.36)
        if lb < 0.36:
            b = lift_color_to_luminance(b, 0.36)
    return t, b


def rasterize_svg_rgba_placed(
    svg_path: Path,
    size: int = RENDER_SIZE,
    inner_size: int = INNER_SVG_SIZE,
    offset_xy: Tuple[int, int] = (0, 0),
) -> Image.Image:
    txt = svg_path.read_text(encoding="utf-8")
    stripped = BG_PATH_RE.sub("", txt, count=1)
    proc = subprocess.run(
        ["/usr/bin/rsvg-convert", "-w", str(inner_size), "-h", str(inner_size)],
        input=stripped.encode("utf-8"),
        capture_output=True,
        check=True,
    )
    im = Image.open(io.BytesIO(proc.stdout)).convert("RGBA")
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    off_x = (size - inner_size) // 2 + offset_xy[0]
    off_y = (size - inner_size) // 2 + offset_xy[1]
    canvas.paste(im, (off_x, off_y))
    return canvas


def rasterize_svg_alpha_centered(
    svg_path: Path,
    size: int = RENDER_SIZE,
    inner_size: int = INNER_SVG_SIZE,
    offset_xy: Tuple[int, int] = (0, 0),
) -> Image.Image:
    im = rasterize_svg_rgba_placed(svg_path, size, inner_size, offset_xy)
    return im.getchannel("A")


def resolve_svg_path(svg_relpath: str) -> Path:
    if svg_relpath.startswith("custom_svgs/"):
        return ROOT / "tools/open-art" / svg_relpath
    return SVG_REPO / svg_relpath


def _make_radial_backdrop(
    size: int,
    avg_rgb: Tuple[float, float, float],
    glow_scale: float,
    glow_cap: float,
) -> Image.Image:
    bg_center = (
        BG_BASE[0] + min(glow_cap, avg_rgb[0] * glow_scale),
        BG_BASE[1] + min(glow_cap, avg_rgb[1] * glow_scale),
        BG_BASE[2] + min(glow_cap + 4.0, avg_rgb[2] * (glow_scale + 0.01)),
    )
    out = bytearray(size * size * 4)
    cx = (size - 1) * 0.5
    cy = (size - 1) * 0.5
    max_r = math.hypot(cx, cy)
    for y in range(size):
        row = y * size
        for x in range(size):
            d = math.hypot(x - cx, y - cy) / max_r
            w_c = max(0.0, 1.0 - d)
            w_c = w_c * w_c
            off = (row + x) * 4
            out[off] = min(255, int(round(BG_BASE[0] + (bg_center[0] - BG_BASE[0]) * w_c)))
            out[off + 1] = min(255, int(round(BG_BASE[1] + (bg_center[1] - BG_BASE[1]) * w_c)))
            out[off + 2] = min(255, int(round(BG_BASE[2] + (bg_center[2] - BG_BASE[2]) * w_c)))
            out[off + 3] = 255
    return Image.frombytes("RGBA", (size, size), bytes(out))


def _apply_silhouette_drop_shadow(
    base_rgba: Image.Image, fg_alpha: Image.Image, strength: float = 0.58
) -> Image.Image:
    size = base_rgba.size[0]
    shifted = Image.new("L", (size, size), 0)
    shifted.paste(fg_alpha, (1, 1))
    blurred = shifted.filter(ImageFilter.GaussianBlur(radius=1.35))
    sh_a = blurred.point(lambda p: min(255, int(round(p * strength))))
    shadow_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow_layer.putalpha(sh_a)
    return Image.alpha_composite(base_rgba, shadow_layer)


def _draw_elemental_ring_overlay(size: int, ring_rgb: Tuple[int, int, int]) -> Image.Image:
    ss = 4
    S = size * ss
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    rr, rg, rb = ring_rgb
    bright = (
        min(255, int(rr + (255 - rr) * 0.52)),
        min(255, int(rg + (255 - rg) * 0.52)),
        min(255, int(rb + (255 - rb) * 0.52)),
    )
    pad = int(5.5 * ss)
    bbox = [pad, pad, S - 1 - pad, S - 1 - pad]
    # Soft outer halo
    halo = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    hdraw = ImageDraw.Draw(halo)
    hdraw.ellipse(bbox, outline=(rr, rg, rb, 115), width=int(4.2 * ss))
    halo = halo.filter(ImageFilter.GaussianBlur(radius=2.6 * ss))
    layer = Image.alpha_composite(layer, halo)
    draw = ImageDraw.Draw(layer)
    # Main crisp ring
    draw.ellipse(bbox, outline=(rr, rg, rb, 190), width=int(1.8 * ss))
    # Bright opposing orbital highlight arcs
    draw.arc(bbox, start=205, end=315, fill=(*bright, 245), width=int(2.2 * ss))
    draw.arc(bbox, start=25, end=135, fill=(*bright, 235), width=int(2.0 * ss))
    # Tiny bright orbital spark dots at arc heads
    cx = (S - 1) * 0.5
    cy = (S - 1) * 0.5
    rad = (S - 1 - 2 * pad) * 0.5
    for deg in (210, 30):
        th = math.radians(deg)
        px = cx + rad * math.cos(th)
        py = cy + rad * math.sin(th)
        r_dot = 2.0 * ss
        draw.ellipse([px - r_dot, py - r_dot, px + r_dot, py + r_dot], fill=(255, 255, 255, 235))
    return layer.resize((size, size), Image.Resampling.LANCZOS)


def _draw_corner_badge_overlay(
    size: int,
    badge_svg_rel: str,
    badge_rgb: Tuple[int, int, int],
) -> Image.Image:
    ss = 4
    S = size * ss
    br, bg, bb = badge_rgb
    med_x0, med_y0 = int(3 * ss), int(3 * ss)
    med_d = int(24 * ss)
    med_x1, med_y1 = med_x0 + med_d, med_y0 + med_d

    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # Outer dark shadow behind medallion so it pops cleanly over the main glyph
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(sh)
    sdraw.ellipse(
        [med_x0 - int(1.0 * ss), med_y0 - int(0.5 * ss), med_x1 + int(2.2 * ss), med_y1 + int(2.2 * ss)],
        fill=(0, 0, 0, 215),
    )
    sh = sh.filter(ImageFilter.GaussianBlur(radius=1.5 * ss))
    layer = Image.alpha_composite(layer, sh)

    draw = ImageDraw.Draw(layer)
    fill_rgb = (
        min(255, 10 + int(br * 0.14)),
        min(255, 8 + int(bg * 0.12)),
        min(255, 16 + int(bb * 0.16)),
        246,
    )
    draw.ellipse([med_x0, med_y0, med_x1, med_y1], fill=fill_rgb, outline=(br, bg, bb, 245), width=int(1.6 * ss))

    # Rasterize badge SVG at 4x inside the medallion
    badge_path = resolve_svg_path(badge_svg_rel)
    glyph_sz = int(17 * ss)
    txt = badge_path.read_text(encoding="utf-8")
    stripped = BG_PATH_RE.sub("", txt, count=1)
    proc = subprocess.run(
        ["/usr/bin/rsvg-convert", "-w", str(glyph_sz), "-h", str(glyph_sz)],
        input=stripped.encode("utf-8"),
        capture_output=True,
        check=True,
    )
    gim = Image.open(io.BytesIO(proc.stdout)).convert("RGBA")
    gx = med_x0 + (med_d - glyph_sz) // 2
    gy = med_y0 + (med_d - glyph_sz) // 2
    layer.alpha_composite(gim, (gx, gy))
    return layer.resize((size, size), Image.Resampling.LANCZOS)


def _derive_effect_frame_rgb(
    recipe: dict, top_rgb: Tuple[int, int, int], bot_rgb: Tuple[int, int, int]
) -> Tuple[int, int, int]:
    if "frame_rgb" in recipe and recipe["frame_rgb"]:
        c = recipe["frame_rgb"]
        return (int(c[0]), int(c[1]), int(c[2]))
    avg_r = 0.5 * (top_rgb[0] + bot_rgb[0])
    avg_g = 0.5 * (top_rgb[1] + bot_rgb[1])
    avg_b = 0.5 * (top_rgb[2] + bot_rgb[2])
    # Subtle, refined color-tinted frame derived from icon palette (never garish, never dead grey)
    return (
        min(210, max(38, int(round(30 + avg_r * 0.36)))),
        min(210, max(38, int(round(33 + avg_g * 0.36)))),
        min(210, max(44, int(round(42 + avg_b * 0.36)))),
    )


def _apply_1px_frame(im: Image.Image, frame_rgb: Tuple[int, int, int]) -> Image.Image:
    out = im.copy()
    draw = ImageDraw.Draw(out)
    w, h = out.size
    draw.rectangle([0, 0, w - 1, h - 1], outline=(*frame_rgb, 255), width=1)
    return out


def _render_effect_enhanced(recipe: dict) -> Image.Image:
    size = RENDER_SIZE
    svg_path = resolve_svg_path(recipe["svg_relpath"])
    is_multicolor = bool(recipe.get("multicolor_svg", False))
    has_badge = bool(recipe.get("badge_svg"))
    has_ring = bool(recipe.get("ring_rgb"))

    top_rgb_raw = tuple(int(c) for c in recipe["top_rgb"])
    bot_rgb_raw = tuple(int(c) for c in recipe["bot_rgb"])
    top_rgb, bot_rgb = enforce_luminance_floor(top_rgb_raw, bot_rgb_raw)

    avg_rgb = (
        0.5 * (top_rgb_raw[0] + bot_rgb_raw[0]),
        0.5 * (top_rgb_raw[1] + bot_rgb_raw[1]),
        0.5 * (top_rgb_raw[2] + bot_rgb_raw[2]),
    )
    if has_ring:
        rr = recipe["ring_rgb"]
        avg_rgb = (float(rr[0]), float(rr[1]), float(rr[2]))

    # Richer radial center glow for effects/
    canvas = _make_radial_backdrop(size, avg_rgb, glow_scale=0.19, glow_cap=42.0)

    # Optional elemental orbit ring behind the element glyph
    if has_ring:
        ring_rgb = tuple(int(c) for c in recipe["ring_rgb"])
        ring_layer = _draw_elemental_ring_overlay(size, ring_rgb)
        canvas = Image.alpha_composite(canvas, ring_layer)

    # Determine glyph scale & placement so rings and corner badges never collide
    if has_ring:
        inner_sz = int(recipe.get("inner_size", 42))
        off_xy = (0, 0)
    elif has_badge:
        inner_sz = int(recipe.get("inner_size", 50))
        shift = recipe.get("badge_shift", True)
        off_xy = (4, 4) if shift else (0, 0)
    else:
        inner_sz = int(recipe.get("inner_size", 56 if is_multicolor else 58))
        off_xy = (0, 0)

    if is_multicolor:
        fg = rasterize_svg_rgba_placed(svg_path, size, inner_sz, off_xy)
        if recipe.get("flip_h"):
            fg = fg.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        rot_deg = int(recipe.get("rot_deg", 0))
        if rot_deg:
            fg = fg.rotate((360 - rot_deg) % 360)
        canvas = _apply_silhouette_drop_shadow(canvas, fg.getchannel("A"), strength=0.62)
        canvas = Image.alpha_composite(canvas, fg)
    else:
        alpha = rasterize_svg_alpha_centered(svg_path, size, inner_sz, off_xy)
        if recipe.get("flip_h"):
            alpha = alpha.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        rot_deg = int(recipe.get("rot_deg", 0))
        if rot_deg:
            alpha = alpha.rotate((360 - rot_deg) % 360)

        canvas = _apply_silhouette_drop_shadow(canvas, alpha, strength=0.56)

        a_bytes = alpha.tobytes()
        y_min, y_max = size, -1
        for y in range(size):
            row = y * size
            for x in range(size):
                if a_bytes[row + x] > 16:
                    if y < y_min:
                        y_min = y
                    if y > y_max:
                        y_max = y
        if y_max <= y_min:
            y_min, y_max = 0, size - 1
        y_span = float(y_max - y_min)

        fg_buf = bytearray(size * size * 4)
        for y in range(size):
            t = (y - y_min) / y_span
            if t < 0.0:
                t = 0.0
            elif t > 1.0:
                t = 1.0
            ts = t * t * (3.0 - 2.0 * t)
            fr0 = top_rgb[0] + (bot_rgb[0] - top_rgb[0]) * ts
            fg0 = top_rgb[1] + (bot_rgb[1] - top_rgb[1]) * ts
            fb0 = top_rgb[2] + (bot_rgb[2] - top_rgb[2]) * ts
            row = y * size
            for x in range(size):
                a_u8 = a_bytes[row + x]
                if a_u8 == 0:
                    continue
                fr, fg_c, fb = fr0, fg0, fb0
                if a_u8 > 105 and x > 0 and y > 0:
                    a = a_u8 / 255.0
                    a_left = a_bytes[row + x - 1] / 255.0
                    a_up = a_bytes[(y - 1) * size + x] / 255.0
                    edge = a - min(a_left, a_up)
                    if edge > 0.12:
                        spec = min(0.34, edge * 0.36)
                        fr = fr + (min(255.0, fr + 98.0) - fr) * spec
                        fg_c = fg_c + (min(255.0, fg_c + 98.0) - fg_c) * spec
                        fb = fb + (min(255.0, fb + 98.0) - fb) * spec
                off = (row + x) * 4
                fg_buf[off] = min(255, max(0, int(round(fr))))
                fg_buf[off + 1] = min(255, max(0, int(round(fg_c))))
                fg_buf[off + 2] = min(255, max(0, int(round(fb))))
                fg_buf[off + 3] = a_u8
        fg_im = Image.frombytes("RGBA", (size, size), bytes(fg_buf))
        canvas = Image.alpha_composite(canvas, fg_im)

    # Optional top-left corner family badge (Gloom, Madness, Bane, Curse)
    if has_badge:
        badge_rgb = tuple(int(c) for c in recipe.get("badge_rgb", [180, 120, 255]))
        badge_layer = _draw_corner_badge_overlay(size, recipe["badge_svg"], badge_rgb)
        canvas = Image.alpha_composite(canvas, badge_layer)

    frame_rgb = _derive_effect_frame_rgb(recipe, top_rgb, bot_rgb)
    return _apply_1px_frame(canvas, frame_rgb)


def render_icon_rgba(recipe: dict) -> Image.Image:
    # Enhanced pipeline for effects/ or any recipe opting into new fields;
    # 100% bit-for-bit backward compatibility for all 1,347 talents/*.png!
    if (
        recipe["output_relpath"].startswith("effects/")
        or recipe.get("multicolor_svg")
        or recipe.get("badge_svg")
        or recipe.get("ring_rgb")
        or recipe.get("frame_rgb")
    ):
        return _render_effect_enhanced(recipe)

    svg_path = resolve_svg_path(recipe["svg_relpath"])
    alpha = rasterize_svg_alpha_centered(svg_path, RENDER_SIZE, INNER_SVG_SIZE)
    if recipe["flip_h"]:
        alpha = alpha.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    rot_deg = int(recipe["rot_deg"])
    if rot_deg:
        alpha = alpha.rotate((360 - rot_deg) % 360)

    top_rgb, bot_rgb = enforce_luminance_floor(
        tuple(int(c) for c in recipe["top_rgb"]),
        tuple(int(c) for c in recipe["bot_rgb"]),
    )

    size = RENDER_SIZE
    a_bytes = alpha.tobytes()

    y_min, y_max = size, -1
    for y in range(size):
        row = y * size
        for x in range(size):
            if a_bytes[row + x] > 16:
                if y < y_min:
                    y_min = y
                if y > y_max:
                    y_max = y
    if y_max <= y_min:
        y_min, y_max = 0, size - 1

    # Subtle radial center glow derived purely from the recipe's palette
    avg_r = 0.5 * (top_rgb[0] + bot_rgb[0])
    avg_g = 0.5 * (top_rgb[1] + bot_rgb[1])
    avg_b = 0.5 * (top_rgb[2] + bot_rgb[2])
    bg_center = (
        BG_BASE[0] + min(26.0, avg_r * 0.11),
        BG_BASE[1] + min(26.0, avg_g * 0.11),
        BG_BASE[2] + min(30.0, avg_b * 0.12),
    )

    out = bytearray(size * size * 4)
    cx = (size - 1) * 0.5
    cy = (size - 1) * 0.5
    max_r = math.hypot(cx, cy)
    y_span = float(y_max - y_min)
    fr_f, fg_f, fb_f = FRAME_RGB

    for y in range(size):
        t = (y - y_min) / y_span
        if t < 0.0:
            t = 0.0
        elif t > 1.0:
            t = 1.0
        ts = t * t * (3.0 - 2.0 * t)
        fr0 = top_rgb[0] + (bot_rgb[0] - top_rgb[0]) * ts
        fg0 = top_rgb[1] + (bot_rgb[1] - top_rgb[1]) * ts
        fb0 = top_rgb[2] + (bot_rgb[2] - top_rgb[2]) * ts

        row = y * size
        is_border_y = (y == 0) or (y == size - 1)

        for x in range(size):
            off = (row + x) * 4
            if is_border_y or x == 0 or x == size - 1:
                out[off] = fr_f
                out[off + 1] = fg_f
                out[off + 2] = fb_f
                out[off + 3] = 255
                continue

            a_u8 = a_bytes[row + x]
            d = math.hypot(x - cx, y - cy) / max_r
            w_c = max(0.0, 1.0 - d)
            w_c = w_c * w_c
            br = BG_BASE[0] + (bg_center[0] - BG_BASE[0]) * w_c
            bg = BG_BASE[1] + (bg_center[1] - BG_BASE[1]) * w_c
            bb = BG_BASE[2] + (bg_center[2] - BG_BASE[2]) * w_c

            if a_u8 == 0:
                out[off] = int(round(br))
                out[off + 1] = int(round(bg))
                out[off + 2] = int(round(bb))
                out[off + 3] = 255
                continue

            a = a_u8 / 255.0
            fr, fg, fb = fr0, fg0, fb0

            # Subtle crisp 1px top-left inner specular highlight on silhouette edge
            if a_u8 > 105:
                a_left = a_bytes[row + x - 1] / 255.0
                a_up = a_bytes[(y - 1) * size + x] / 255.0
                edge = a - min(a_left, a_up)
                if edge > 0.12:
                    spec = min(0.32, edge * 0.34)
                    hr = min(255.0, fr + 95.0)
                    hg = min(255.0, fg + 95.0)
                    hb = min(255.0, fb + 95.0)
                    fr = fr + (hr - fr) * spec
                    fg = fg + (hg - fg) * spec
                    fb = fb + (hb - fb) * spec

            r = int(round(fr * a + br * (1.0 - a)))
            g = int(round(fg * a + bg * (1.0 - a)))
            b = int(round(fb * a + bb * (1.0 - a)))
            out[off] = 255 if r > 255 else (0 if r < 0 else r)
            out[off + 1] = 255 if g > 255 else (0 if g < 0 else g)
            out[off + 2] = 255 if b > 255 else (0 if b < 0 else b)
            out[off + 3] = 255

    return Image.frombytes("RGBA", (size, size), bytes(out))


def _render_worker(recipe: dict) -> str:
    out_path = OUT_OPEN_ART / recipe["output_relpath"]
    im = render_icon_rgba(recipe)
    im.save(out_path, format="PNG")
    return recipe["output_relpath"]


def write_credits(recipes: List[dict], out_path: Path) -> int:
    author_info: Dict[str, Tuple[str, str, int]] = {}
    for r in recipes:
        name = r["author"]
        url = r["author_url"]
        lic = r["license"]
        if name not in author_info:
            author_info[name] = (url, lic, 1)
        else:
            u0, l0, c0 = author_info[name]
            author_info[name] = (u0, l0, c0 + 1)

    n_tal = sum(1 for r in recipes if r["output_relpath"].startswith("talents/"))
    n_eff = sum(1 for r in recipes if r["output_relpath"].startswith("effects/"))
    n_cc0 = sum(1 for r in recipes if r["license"].startswith("CC0"))
    n_ccby = len(recipes) - n_cc0

    lines = [
        "# ToME4 Open-Art Icon Attribution (game-icons.net)",
        "",
        f"Total rendered production icons: {len(recipes)} ({n_tal} talents + {n_eff} timed effects, including default.png for each).",
        f"License breakdown: {n_ccby} CC BY 3.0 + {n_cc0} CC0 1.0.",
        "All icons are generated standalone from tools/open-art/icon_recipes.json and official",
        "game-icons.net SVGs (https://github.com/game-icons/icons). Zero proprietary pixels used.",
        "",
        "Creative Commons Attribution 3.0 Unported (CC BY 3.0):",
        "https://creativecommons.org/licenses/by/3.0/",
        "",
        f"## Unique Contributors ({len(author_info)} Authors)",
        "",
    ]
    for name, (url, lic, cnt) in sorted(
        author_info.items(), key=lambda kv: (-kv[1][2], kv[0].lower())
    ):
        lines.append(f"- Icons made by {name} ({url}) — {lic} ({cnt} icons)")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return len(author_info)


QA_ICONS_32: List[Tuple[str, str]] = [
    # 16 Bulwark core talents
    ("Bulwark", "talents/shield_pummel.png"),
    ("Bulwark", "talents/riposte.png"),
    ("Bulwark", "talents/overpower.png"),
    ("Bulwark", "talents/assault.png"),
    ("Bulwark", "talents/shield_wall.png"),
    ("Bulwark", "talents/repulsion.png"),
    ("Bulwark", "talents/shield_expertise.png"),
    ("Bulwark", "talents/last_stand.png"),
    ("Bulwark", "talents/rush.png"),
    ("Bulwark", "talents/precise_strikes.png"),
    ("Bulwark", "talents/perfect_strike.png"),
    ("Bulwark", "talents/blinding_speed.png"),
    ("Bulwark", "talents/quick_recovery.png"),
    ("Bulwark", "talents/fast_metabolism.png"),
    ("Bulwark", "talents/spell_shield.png"),
    ("Bulwark", "talents/unending_frenzy.png"),
    # 16 key fixed statuses & previously dark/semantic icons
    ("Status", "effects/pinned.png"),
    ("Status", "effects/silenced.png"),
    ("Status", "effects/dazed.png"),
    ("Status", "effects/stunned.png"),
    ("Status", "effects/cut.png"),
    ("Status", "effects/poisoned.png"),
    ("Status", "effects/spydric_poison.png"),
    ("Status", "effects/zero_gravity.png"),
    ("Status", "effects/rune_cooldown.png"),
    ("Talent", "talents/bow_mastery.png"),
    ("Talent", "talents/assassinate.png"),
    ("Talent", "talents/concealment.png"),
    ("Status", "effects/hurricane.png"),
    ("Talent", "talents/pitfall_trap.png"),
    ("Talent", "talents/chain_lightning.png"),
    ("Talent", "talents/time_stop.png"),
]


def generate_qa_sheet(recipes: List[dict], out_path: Path) -> None:
    """
    Renders a clean 32-icon QA sheet strictly from the newly generated open_art
    PNGs (ZERO original ToME4 pixels!), showing both 64x64 and 32x32 previews.
    """
    by_rel = {r["output_relpath"]: r for r in recipes}
    try:
        f_title = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 18)
        f_sub = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans.ttf", 12)
        f_bold = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 11)
        f_mono = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSansMono.ttf", 10)
    except OSError:
        f_title = f_sub = f_bold = f_mono = ImageFont.load_default()

    cols = 4
    rows = math.ceil(len(QA_ICONS_32) / cols)
    pad = 14
    header_h = 62
    cell_w = 248
    cell_h = 116
    img_w = pad * 2 + cols * cell_w + (cols - 1) * 10
    img_h = header_h + pad + rows * cell_h + (rows - 1) * 10 + pad

    sheet = Image.new("RGB", (img_w, img_h), (14, 16, 22))
    draw = ImageDraw.Draw(sheet)
    draw.rectangle([0, 0, img_w, header_h], fill=(22, 26, 36))
    draw.line([0, header_h - 1, img_w, header_h - 1], fill=(55, 65, 85), width=1)
    draw.text(
        (pad, 10),
        "Open-Art Production Icons QA (32 Key Icons: 64x64 + 32x32 Preview — 100% Open Art)",
        fill=(240, 244, 252),
        font=f_title,
    )
    draw.text(
        (pad, 36),
        "16 Bulwark core talents + 16 fixed status/dark icons | Threshold >= 0.78 | Luminance floor >= 0.56/0.36 | 1px specular + #262b36 frame",
        fill=(170, 182, 204),
        font=f_sub,
    )

    method_colors = {
        "curated_override": (255, 200, 95),
        "custom_cc0_svg": (120, 240, 150),
        "shape_exact": (105, 235, 135),
        "shape_strong": (220, 235, 110),
        "semantic_fallback": (120, 200, 255),
    }

    for idx, (group, rel) in enumerate(QA_ICONS_32):
        rec = by_rel[rel]
        r, c = divmod(idx, cols)
        x0 = pad + c * (cell_w + 10)
        y0 = header_h + pad + r * (cell_h + 10)

        draw.rounded_rectangle(
            [x0, y0, x0 + cell_w, y0 + cell_h],
            radius=6,
            fill=(24, 28, 38),
            outline=(48, 56, 74),
            width=1,
        )

        stem = Path(rel).stem
        hdr = f"[{group}] {stem}"
        if len(hdr) > 25:
            hdr = hdr[:24] + "…"
        draw.text((x0 + 8, y0 + 6), hdr, fill=(235, 240, 250), font=f_bold)

        mtag = {
            "curated_override": "OVR",
            "custom_cc0_svg": "CC0",
            "shape_exact": f"{rec['score']:.2f}",
            "shape_strong": f"{rec['score']:.2f}",
            "semantic_fallback": "SEM",
        }.get(rec["method"], "OVR")
        draw.text(
            (x0 + cell_w - 36, y0 + 6),
            mtag,
            fill=method_colors.get(rec["method"], (180, 220, 255)),
            font=f_bold,
        )

        im64 = Image.open(OUT_OPEN_ART / rel).convert("RGBA")
        im32 = im64.resize((32, 32), Image.Resampling.LANCZOS)

        # Paste 64x64 and 32x32 previews on dark UI background (#08090c)
        ix64, iy64 = x0 + 10, y0 + 25
        sheet.paste(im64.convert("RGB"), (ix64, iy64))

        ix32, iy32 = x0 + 86, y0 + 41
        draw.rectangle([ix32 - 3, iy32 - 3, ix32 + 34, iy32 + 34], fill=(8, 9, 12), outline=(45, 52, 68))
        sheet.paste(im32.convert("RGB"), (ix32, iy32))
        draw.text((ix32 + 1, iy32 - 15), "32px", fill=(140, 152, 175), font=f_mono)

        # Luminance & color swatches
        sx = x0 + 132
        tr = tuple(rec["top_rgb"])
        br = tuple(rec["bot_rgb"])
        lt = rel_luminance(tr)
        lb = rel_luminance(br)
        draw.rectangle([sx, iy64 + 4, sx + 12, iy64 + 16], fill=tr, outline=(120, 126, 142))
        draw.rectangle([sx, iy64 + 22, sx + 12, iy64 + 34], fill=br, outline=(120, 126, 142))
        draw.text((sx + 16, iy64 + 4), f"L={lt:.2f}", fill=(175, 185, 205), font=f_mono)
        draw.text((sx + 16, iy64 + 22), f"L={lb:.2f}", fill=(175, 185, 205), font=f_mono)
        draw.text((sx, iy64 + 44), rec["author"][:16], fill=(155, 200, 235), font=f_mono)

        svg_lbl = rec["svg_relpath"][:-4]
        if len(svg_lbl) > 35:
            svg_lbl = svg_lbl[:34] + "…"
        draw.text((x0 + 8, y0 + 96), f"SVG: {svg_lbl}", fill=(205, 224, 245), font=f_mono)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, format="PNG")
    print(f"Saved QA sheet: {out_path} ({sheet.size[0]}x{sheet.size[1]})")


def generate_effects_qa_sheet(recipes: List[dict], out_path: Path) -> None:
    """
    Renders a comprehensive 100% open-art-only QA contact sheet showing ALL 65
    redesigned (non-shape_exact) effects plus 12 representative shape_exact effects
    at both 2x (64x64) and 1x (32x32) HUD scale.
    """
    eff_recipes = [r for r in recipes if r["output_relpath"].startswith("effects/")]
    by_stem = {Path(r["output_relpath"]).stem: r for r in eff_recipes}

    # Grouped display order for fast visual QA
    ordered_groups: List[Tuple[str, List[str]]] = [
        (
            "Core Statuses (Multicolor)",
            [
                "stunned", "dazed", "blinded", "bane_blinded", "pinned", "silenced",
                "cut", "paralyzed", "infusion_cooldown", "rune_cooldown", "tainted_cooldown",
                "insidious_poison", "numbing_poison", "spydric_poison", "increased_life", "invisibility",
            ],
        ),
        (
            "Gloom / Madness / Bane Families",
            [
                "gloom_stunned", "gloom_confused", "gloom_slow", "gloom_weakness",
                "madness_stunned", "madness_confused", "madness_slowed", "madness_stunned_wrong",
                "bane_confused",
            ],
        ),
        (
            "Energy Alteration (12 Elements)",
            [
                "energy_alteration_fire", "energy_alteration_cold", "energy_alteration_lightning",
                "energy_alteration_acid", "energy_alteration_arcane", "energy_alteration_blight",
                "energy_alteration_darkness", "energy_alteration_light", "energy_alteration_mind",
                "energy_alteration_nature", "energy_alteration_physical", "energy_alteration_temporal",
            ],
        ),
        (
            "Curse Family & Remaining Redesigned (28)",
            [
                "curse_of_corpses", "curse_of_madness", "curse_of_misfortune",
                "curse_of_nightmares", "curse_of_shrouds",
                "temporal_stun", "elemental_harmony", "phoenix_egg",
                "quickness", "outmaneuvered", "psionic_bind", "zero_gravity",
                "fed_upon", "manaworm", "manaworm_original", "hurricane",
                "haunted", "terrified", "tormented", "despair", "distressed",
                "paranoid", "predator", "skirmisher_defensive_roll",
                "shroud_of_weakness", "darkgod", "mimic", "default",
            ],
        ),
        (
            "Cohesion Reference (12 shape_exact)",
            [
                "poisoned", "confused", "shocked", "dazzled", "wet", "frenzy",
                "spellshocked", "free_action", "recovery", "counterstrike", "offbalance", "stalked",
            ],
        ),
    ]

    # Collect items and make sure no non-shape_exact effect was accidentally missed
    seen = set()
    rows_spec: List[Tuple[str, List[dict]]] = []
    for title, stems in ordered_groups:
        items = []
        for s in stems:
            if s in by_stem:
                items.append(by_stem[s])
                seen.add(s)
        rows_spec.append((title, items))

    leftovers = [
        r for r in eff_recipes
        if r["method"] != "shape_exact" and Path(r["output_relpath"]).stem not in seen
    ]
    if leftovers:
        rows_spec.append(("Other Redesigned", leftovers))

    try:
        f_title = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 20)
        f_sub = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans.ttf", 12)
        f_sec = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 14)
        f_lbl = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 10)
        f_tag = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSansMono.ttf", 9)
    except OSError:
        f_title = f_sub = f_sec = f_lbl = f_tag = ImageFont.load_default()

    cols = 8
    pad = 16
    gap = 8
    cell_w = 136
    cell_h = 104
    header_h = 64
    sec_h = 28

    total_h = header_h + pad
    for _, items in rows_spec:
        n_rows = math.ceil(len(items) / cols)
        total_h += sec_h + n_rows * cell_h + max(0, n_rows - 1) * gap + 14
    total_h += pad
    img_w = pad * 2 + cols * cell_w + (cols - 1) * gap

    sheet = Image.new("RGB", (img_w, total_h), (12, 14, 20))
    draw = ImageDraw.Draw(sheet)
    draw.rectangle([0, 0, img_w, header_h], fill=(20, 24, 34))
    draw.line([0, header_h - 1, img_w, header_h - 1], fill=(60, 72, 96), width=1)
    draw.text(
        (pad, 10),
        "ToME Open Art Pack — Status Icons Redesign QA (65 Redesigned + 12 shape_exact Reference)",
        fill=(242, 246, 255),
        font=f_title,
    )
    draw.text(
        (pad, 38),
        "100% Open Art (CC0 custom SVGs + game-icons.net) | Each card: 64x64 (2x) + 32x32 (1x HUD scale) | Color-tinted frame + shadow + family badges",
        fill=(168, 184, 210),
        font=f_sub,
    )

    y_cur = header_h + pad
    for title, items in rows_spec:
        draw.text((pad, y_cur + 4), title, fill=(140, 210, 255), font=f_sec)
        draw.line([pad, y_cur + 23, img_w - pad, y_cur + 23], fill=(42, 50, 68), width=1)
        y_cur += sec_h

        for idx, rec in enumerate(items):
            r, c = divmod(idx, cols)
            x0 = pad + c * (cell_w + gap)
            y0 = y_cur + r * (cell_h + gap)
            draw.rounded_rectangle(
                [x0, y0, x0 + cell_w, y0 + cell_h],
                radius=5,
                fill=(21, 24, 33),
                outline=(46, 54, 72),
                width=1,
            )

            stem = Path(rec["output_relpath"]).stem
            disp = stem.replace("energy_alteration_", "ea_").replace("skirmisher_", "sk_")
            if len(disp) > 19:
                disp = disp[:18] + "…"
            draw.text((x0 + 6, y0 + 5), disp, fill=(235, 240, 252), font=f_lbl)

            im64 = Image.open(OUT_OPEN_ART / rec["output_relpath"]).convert("RGBA")
            im32 = im64.resize((32, 32), Image.Resampling.LANCZOS)

            sheet.paste(im64.convert("RGB"), (x0 + 8, y0 + 22))
            ix32, iy32 = x0 + 84, y0 + 38
            draw.rectangle([ix32 - 3, iy32 - 3, ix32 + 34, iy32 + 34], fill=(8, 9, 12), outline=(48, 56, 74))
            sheet.paste(im32.convert("RGB"), (ix32, iy32))
            draw.text((ix32 + 4, iy32 - 13), "32px", fill=(138, 152, 178), font=f_tag)

            tags = []
            if rec.get("multicolor_svg"):
                tags.append("MC")
            if rec.get("badge_svg"):
                tags.append("BDG")
            if rec.get("ring_rgb"):
                tags.append("RNG")
            if not tags:
                tags.append("EX" if rec["method"] == "shape_exact" else "SVG")
            tag_str = "+".join(tags)
            tag_col = (120, 240, 150) if rec.get("multicolor_svg") else (
                (255, 200, 105) if rec.get("badge_svg") or rec.get("ring_rgb") else (150, 195, 245)
            )
            draw.text((x0 + 8, y0 + 90), tag_str, fill=tag_col, font=f_tag)

        n_rows = math.ceil(len(items) / cols)
        y_cur += n_rows * cell_h + max(0, n_rows - 1) * gap + 14

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, format="PNG")
    print(f"Saved effects QA sheet: {out_path} ({sheet.size[0]}x{sheet.size[1]})")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Standalone open-art icon renderer (zero proprietary dependencies)."
    )
    parser.add_argument(
        "--qa",
        action="store_true",
        help="Also generate tools/open-art/qa/qa_fixed_icons.png (100%% open-art).",
    )
    parser.add_argument(
        "--qa-effects",
        action="store_true",
        help="Generate tools/open-art/qa/qa_status_icons_redesigned.png (100%% open-art).",
    )
    parser.add_argument(
        "--only-effects",
        action="store_true",
        help="Only render effects/*.png (fast iteration; still updates credits from all recipes).",
    )
    parser.add_argument(
        "--workers",
        type=int,
        default=os.cpu_count() or 8,
        help="Parallel worker processes for rendering.",
    )
    args = parser.parse_args()

    t0 = time.time()
    data = json.loads(RECIPES_JSON.read_text(encoding="utf-8"))
    recipes: List[dict] = data["recipes"]

    # Ensure target subdirectories exist (ONLY talents/ and effects/ under open_art/)
    (OUT_OPEN_ART / "talents").mkdir(parents=True, exist_ok=True)
    (OUT_OPEN_ART / "effects").mkdir(parents=True, exist_ok=True)

    to_render = [
        r for r in recipes
        if (not args.only_effects) or r["output_relpath"].startswith("effects/")
    ]

    # Verify every recipe SVG (and optional badge SVG) exists before rendering
    for r in to_render:
        rel_out = r["output_relpath"]
        if not (rel_out.startswith("talents/") or rel_out.startswith("effects/")):
            raise ValueError(f"Refusing to write outside talents/ or effects/: {rel_out}")
        svg_p = resolve_svg_path(r["svg_relpath"])
        if not svg_p.exists():
            raise FileNotFoundError(f"Missing SVG: {svg_p}")
        if r.get("badge_svg"):
            bp = resolve_svg_path(r["badge_svg"])
            if not bp.exists():
                raise FileNotFoundError(f"Missing badge SVG: {bp}")

    rendered: List[str] = []
    with ProcessPoolExecutor(max_workers=args.workers) as ex:
        for out_rel in ex.map(_render_worker, to_render, chunksize=16):
            rendered.append(out_rel)

    n_tal = sum(1 for x in rendered if x.startswith("talents/"))
    n_eff = sum(1 for x in rendered if x.startswith("effects/"))
    n_authors = write_credits(recipes, OUT_CREDITS)
    elapsed = time.time() - t0

    print(
        f"Rendered {len(rendered)} RGBA 64x64 PNGs ({n_tal} talents + {n_eff} effects) "
        f"into {OUT_OPEN_ART} in {elapsed:.2f}s"
    )
    print(f"Wrote {OUT_CREDITS} ({n_authors} unique authors)")

    if args.qa:
        generate_qa_sheet(recipes, OUT_QA)
    if args.qa_effects:
        generate_effects_qa_sheet(recipes, OUT_QA_EFFECTS)


if __name__ == "__main__":
    main()
