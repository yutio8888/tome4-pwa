#!/usr/bin/env python3
"""
ToME Open Art Pack — Creatures, Swarms, Oozes, Poison Ivy & Tall Bosses Polish Module
=====================================================================================
Standalone, integration-ready module fixing:
  - Issue #2:  Unarmed regular trolls (bare-handed whelp.png + boulder-toting lobber.png;
               clubs/hammers restricted strictly to armed bosses Prox & Bill)
  - Issue #4:  Amorphous translucent 1:1 original pixel-art Oozes (bubbling puddles)
               & Jellies (plump quivering gelatinous domes) — ZERO humanoid features!
  - Issue #5:  Dense, large, multi-variant 1:1 insect swarms (bee, hornet, midge,
               blood, hummerhorn) + high-contrast green & white worm masses
  - Issue #6:  Menacing thorny coiling poison ivy with trifoliate serrated leaves &
               dripping neon-chartreuse venom droplets (ZERO cute berries!)
  - Issue #13: Dedicated true 64x128 proportional tall bosses & elites
               (strictly max_v_stretch <= 1.15, ZERO static baked boss rings!)

Contract:
  - build_all(save_asset_png, vendor_root: Path) -> dict
  - get_tall_npc_aliases() -> list
  - CLI preview: python3 tools/open-art/mod_creatures_polish.py --preview
                 -> tools/open-art/qa/qa_mod_creatures.png
"""

from __future__ import annotations

import argparse
import colorsys
import math
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

import sys
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import pixel_harmony as _ph

# ---------------------------------------------------------------------------
# Constants & Palette Definitions
# ---------------------------------------------------------------------------

SCRIPT_PATH = Path(__file__).resolve()
REPO_ROOT = SCRIPT_PATH.parents[2]
DEFAULT_VENDOR_ROOT = REPO_ROOT / "tools" / "open-art" / "vendor"
DEFAULT_OPEN_ART_ROOT = REPO_ROOT / "game" / "modules" / "tome" / "data" / "gfx" / "open_art"
QA_PREVIEW_PATH = SCRIPT_PATH.parent / "qa" / "qa_mod_creatures.png"

SHADOW_RGB = (20, 18, 34)

# Official Battle for Wesnoth 19-color magenta team-color palette
WESNOTH_TC_MAGENTA_HEX = [
    "F49AC1", "3F0016", "55002A", "690039", "7B0045", "8C0051", "9E005D",
    "B10069", "C30074", "D6007F", "EC008C", "EE3D96", "EF5BA1", "F172AC",
    "F287B6", "F6ADCD", "F8C1D9", "FAD5E5", "FDE9F1",
]
WESNOTH_TC_MAGENTA = {
    (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))
    for h in WESNOTH_TC_MAGENTA_HEX
}
TC_REF_AVG = (0xF4 + 0x9A + 0xC1) / 3.0  # 207.0

# Curated Wesnoth TC ranges: (mid_rgb, max_rgb, min_rgb)
TC_TROLL_HIDE     = ((0x7A, 0x4A, 0x28), (0xE8, 0xD4, 0xBC), (0x1E, 0x10, 0x06))
TC_SWAMP_OCHRE    = ((0x6A, 0x6E, 0x34), (0xDC, 0xE2, 0xBC), (0x1A, 0x1C, 0x0C))
TC_TARNISHED_IRON = ((0x6E, 0x74, 0x82), (0xDC, 0xE2, 0xEE), (0x18, 0x1B, 0x22))
TC_FROST_STEEL    = ((0x4A, 0x7E, 0xB8), (0xE4, 0xF4, 0xFF), (0x12, 0x22, 0x38))
TC_CHRONO_CYAN    = ((0x2E, 0xB8, 0xD8), (0xE8, 0xFF, 0xFF), (0x0A, 0x26, 0x38))
TC_DARK_EMERALD   = ((0x3A, 0x72, 0x4E), (0xCC, 0xEC, 0xD4), (0x0E, 0x20, 0x14))
TC_THALORE_MOSS   = ((0x3A, 0x7A, 0x38), (0xE4, 0xF6, 0xDC), (0x0E, 0x22, 0x10))
TC_SHADE_VIOLET   = ((0x6A, 0x2E, 0x9C), (0xE2, 0xCA, 0xFA), (0x18, 0x08, 0x2A))
TC_MASTER_BLOOD   = ((0xB4, 0x1E, 0x34), (0xFA, 0xCC, 0xD2), (0x2A, 0x06, 0x0C))
TC_BOSS_CRIMSON   = ((0xA6, 0x22, 0x22), (0xF8, 0xD8, 0xD0), (0x26, 0x06, 0x06))
TC_BONE_OCHRE     = ((0x9A, 0x72, 0x38), (0xEC, 0xDF, 0xC2), (0x24, 0x18, 0x0A))
TC_HELLFIRE_GOLD  = ((0xD4, 0x52, 0x1C), (0xFF, 0xEA, 0xA8), (0x2E, 0x0A, 0x04))
TC_SPECTRAL_TEAL  = ((0x32, 0x9A, 0x9E), (0xD4, 0xFA, 0xFC), (0x0B, 0x26, 0x2C))


# ---------------------------------------------------------------------------
# Core Pixel Helpers (Self-Contained, Zero Circular Imports)
# ---------------------------------------------------------------------------

def clamp_u8(v: float) -> int:
    return 0 if v <= 0 else (255 if v >= 255 else int(round(v)))


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_rgb(c0: Tuple[int, int, int], c1: Tuple[int, int, int], t: float) -> Tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return (
        clamp_u8(c0[0] + (c1[0] - c0[0]) * t),
        clamp_u8(c0[1] + (c1[1] - c0[1]) * t),
        clamp_u8(c0[2] + (c1[2] - c0[2]) * t),
    )


def value_noise_2d(x: float, y: float, scale: float, seed: int) -> float:
    gx = x / scale
    gy = y / scale
    ix = math.floor(gx)
    iy = math.floor(gy)
    fx = gx - ix
    fy = gy - iy
    ux = fx * fx * (3.0 - 2.0 * fx)
    uy = fy * fy * (3.0 - 2.0 * fy)

    def h2(px: int, py: int) -> float:
        n = ((px * 374761393) + (py * 668265263) + (seed * 1442695041)) & 0xFFFFFFFF
        n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
        return (((n ^ (n >> 16)) & 0xFFFF) / 32767.5) - 1.0

    v00 = h2(ix, iy)
    v10 = h2(ix + 1, iy)
    v01 = h2(ix, iy + 1)
    v11 = h2(ix + 1, iy + 1)
    a = v00 + (v10 - v00) * ux
    b = v01 + (v11 - v01) * ux
    return a + (b - a) * uy


def find_wesnoth_path(vendor_root: Path, rel_img: str) -> Path:
    for bundle in ("wesnoth_biomes", "wesnoth_void", "wesnoth"):
        p = vendor_root / bundle / "data" / "core" / "images" / rel_img
        if p.is_file():
            return p
    raise FileNotFoundError(f"Wesnoth image not found under {vendor_root}: {rel_img}")


def load_wesnoth(vendor_root: Path, rel_img: str, sources_out: Optional[List[Path]] = None) -> Image.Image:
    p = find_wesnoth_path(vendor_root, rel_img)
    if sources_out is not None and p not in sources_out:
        sources_out.append(p)
    return Image.open(p).convert("RGBA")


def assert_zero_raw_magenta(img: Image.Image, label: str) -> None:
    if img.mode != "RGBA":
        raise AssertionError(f"[{label}] Expected RGBA, got {img.mode}")
    px = img.load()
    w, h = img.size
    hits = 0
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 0 and (r, g, b) in WESNOTH_TC_MAGENTA:
                hits += 1
    if hits > 0:
        raise AssertionError(f"[{label}] Found {hits} raw Wesnoth magenta TC pixels!")


def sanitize_magenta_collisions(img: Image.Image) -> Image.Image:
    """Nudge any accidental post-filter interpolation pixel that lands on a Wesnoth TC triplet."""
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 0 and (r, g, b) in WESNOTH_TC_MAGENTA:
                px[x, y] = (r, min(255, g + 1), b, a)
    return im


def recolor_wesnoth_tc(img: Image.Image, tc_range) -> Image.Image:
    mid_rgb, max_rgb, min_rgb = tc_range
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if (r, g, b) in WESNOTH_TC_MAGENTA:
                old_avg = (r + g + b) / 3.0
                if old_avg <= TC_REF_AVG:
                    t = old_avg / TC_REF_AVG
                    nr = int(min_rgb[0] + (mid_rgb[0] - min_rgb[0]) * t)
                    ng = int(min_rgb[1] + (mid_rgb[1] - min_rgb[1]) * t)
                    nb = int(min_rgb[2] + (mid_rgb[2] - min_rgb[2]) * t)
                else:
                    t = (old_avg - TC_REF_AVG) / (255.0 - TC_REF_AVG)
                    nr = int(mid_rgb[0] + (max_rgb[0] - mid_rgb[0]) * t)
                    ng = int(mid_rgb[1] + (max_rgb[1] - mid_rgb[1]) * t)
                    nb = int(mid_rgb[2] + (max_rgb[2] - mid_rgb[2]) * t)
                px[x, y] = (clamp_u8(nr), clamp_u8(ng), clamp_u8(nb), a)
    assert_zero_raw_magenta(im, "recolor_wesnoth_tc")
    return im


def grade_rgba(
    img: Image.Image,
    rgb_mul: Tuple[float, float, float] = (1.0, 1.0, 1.0),
    sat: float = 1.0,
    bright: float = 1.0,
    contrast: float = 1.0,
    rgb_add: Tuple[int, int, int] = (0, 0, 0),
) -> Image.Image:
    im = img.convert("RGBA")
    r, g, b, a = im.split()
    rgb = Image.merge("RGB", (r, g, b))
    if sat != 1.0:
        rgb = ImageEnhance.Color(rgb).enhance(sat)
    if contrast != 1.0:
        rgb = ImageEnhance.Contrast(rgb).enhance(contrast)
    if bright != 1.0:
        rgb = ImageEnhance.Brightness(rgb).enhance(bright)
    r, g, b = rgb.split()
    mr, mg, mb = rgb_mul
    ar, ag, ab = rgb_add
    r = r.point(lambda v: clamp_u8(v * mr + ar))
    g = g.point(lambda v: clamp_u8(v * mg + ag))
    b = b.point(lambda v: clamp_u8(v * mb + ab))
    return sanitize_magenta_collisions(Image.merge("RGBA", (r, g, b, a)))


def recolor_hsv_map(img: Image.Image, fn: Callable[[float, float, float], Tuple[float, float, float]]) -> Image.Image:
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            hh, ss, vv = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
            nh, ns, nv = fn(hh, ss, vv)
            nr, ng, nb = colorsys.hsv_to_rgb(nh % 1.0, max(0.0, min(1.0, ns)), max(0.0, min(1.0, nv)))
            col = (clamp_u8(nr * 255.0), clamp_u8(ng * 255.0), clamp_u8(nb * 255.0))
            if col in WESNOTH_TC_MAGENTA:
                col = (col[0], min(255, col[1] + 1), col[2])
            px[x, y] = (*col, a)
    return im


def strip_wesnoth_ground_shadow(img: Image.Image) -> Image.Image:
    """Strip Wesnoth's baked translucent purple/dark-grey ground shadow oval before cropping/scaling."""
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            # Typical Wesnoth unit shadow is semi-transparent (a ~ 60..195) dark purple/grey
            if a <= 198 and max(r, g, b) <= 78 and g <= min(r, b) + 12:
                px[x, y] = (0, 0, 0, 0)
            elif a <= 55:
                px[x, y] = (0, 0, 0, 0)
    return im


def harmonize_wesnoth_unit_shadow(img: Image.Image) -> Image.Image:
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if 8 <= a <= 205 and max(r, g, b) <= 58:
                px[x, y] = (
                    int(r * 0.25 + SHADOW_RGB[0] * 0.75),
                    int(g * 0.25 + SHADOW_RGB[1] * 0.75),
                    int(b * 0.25 + SHADOW_RGB[2] * 0.75),
                    int(min(205, a * 0.88)),
                )
    return im


def tight_crop(img: Image.Image) -> Image.Image:
    bbox = img.getbbox()
    return img.crop(bbox) if bbox else img


def apply_tinted_outline(
    img: Image.Image,
    outline_dark: Tuple[int, int, int],
    outline_lit: Optional[Tuple[int, int, int]] = None,
    alpha_thresh: int = 160,
    outline_alpha: int = 248,
) -> Image.Image:
    if outline_lit is None:
        outline_lit = (
            clamp_u8(outline_dark[0] * 1.32 + 8),
            clamp_u8(outline_dark[1] * 1.32 + 8),
            clamp_u8(outline_dark[2] * 1.32 + 8),
        )
    w, h = img.size
    src = img.load()
    out = img.copy()
    dst = out.load()
    for y in range(h):
        for x in range(w):
            if src[x, y][3] >= alpha_thresh:
                continue
            has_r = x + 1 < w and src[x + 1, y][3] >= alpha_thresh
            has_d = y + 1 < h and src[x, y + 1][3] >= alpha_thresh
            has_l = x - 1 >= 0 and src[x - 1, y][3] >= alpha_thresh
            has_u = y - 1 >= 0 and src[x, y - 1][3] >= alpha_thresh
            if has_r or has_d or has_l or has_u:
                col = outline_lit if ((has_r or has_d) and not (has_l or has_u)) else outline_dark
                er, eg, eb, ea = src[x, y]
                if ea == 0:
                    dst[x, y] = (*col, outline_alpha)
                else:
                    fa = ea / 255.0
                    dst[x, y] = (
                        clamp_u8(er * fa + col[0] * (1.0 - fa)),
                        clamp_u8(eg * fa + col[1] * (1.0 - fa)),
                        clamp_u8(eb * fa + col[2] * (1.0 - fa)),
                        max(ea, outline_alpha - 8),
                    )
    return sanitize_magenta_collisions(out)


def make_unified_shadow(
    rx: int,
    ry: int,
    alpha: int = 96,
    blur_radius: float = 2.2,
    color: Tuple[int, int, int] = SHADOW_RGB,
) -> Image.Image:
    pad = int(math.ceil(blur_radius * 3)) + 2
    w = rx * 2 + pad * 2
    h = ry * 2 + pad * 2
    sh = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(sh)
    d.ellipse([pad, pad, pad + rx * 2, pad + ry * 2], fill=(*color, alpha))
    if blur_radius > 0:
        sh = sh.filter(ImageFilter.GaussianBlur(radius=blur_radius))
    return sh


def paste_unified_shadow(
    canvas: Image.Image,
    cx: int,
    cy: int,
    rx: int,
    ry: int,
    alpha: int = 96,
    offset: Tuple[int, int] = (2, 1),
    blur_radius: float = 2.2,
) -> None:
    sh = make_unified_shadow(rx, ry, alpha=alpha, blur_radius=blur_radius)
    ox = cx + offset[0] - sh.width // 2
    oy = cy + offset[1] - sh.height // 2
    canvas.alpha_composite(sh, (ox, oy))


def crisp_scale_to_box(
    img: Image.Image,
    target_w: int,
    target_h: int,
    *,
    allow_upscale: bool = True,
    max_aspect_adjust: float = 1.06,
) -> Image.Image:
    """Lossless 1:1 crop when body fits; otherwise hard-alpha premultiplied BOX resize (ZERO LANCZOS blur!)."""
    cleaned = _ph.strip_wesnoth_shadow_hard(img)
    return _ph.lossless_fit_unit(
        cleaned,
        target_w,
        target_h,
        allow_upscale=allow_upscale,
        max_aspect_adjust=max_aspect_adjust,
    )


def sample_catmull_rom(pts: Sequence[Tuple[float, float]], steps: int = 24) -> List[Tuple[float, float]]:
    out: List[Tuple[float, float]] = []
    n = len(pts)
    for i in range(n - 1):
        p0 = pts[max(0, i - 1)]
        p1 = pts[i]
        p2 = pts[i + 1]
        p3 = pts[min(n - 1, i + 2)]
        for s in range(steps):
            t = s / float(steps)
            t2, t3 = t * t, t * t * t
            x = 0.5 * (
                (2 * p1[0])
                + (-p0[0] + p2[0]) * t
                + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2
                + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3
            )
            y = 0.5 * (
                (2 * p1[1])
                + (-p0[1] + p2[1]) * t
                + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2
                + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3
            )
            out.append((x, y))
    out.append(pts[-1])
    return out


# ---------------------------------------------------------------------------
# ISSUE #2: Unarmed Regular Trolls (64x64)
# ---------------------------------------------------------------------------

def _draw_lightning_bolt(
    canvas: Image.Image,
    pts: Sequence[Tuple[int, int]],
    glow_rgb: Tuple[int, int, int] = (54, 212, 255),
    core_rgb: Tuple[int, int, int] = (232, 252, 255),
) -> None:
    glow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.line(list(pts), fill=(*glow_rgb, 175), width=3)
    glow = glow.filter(ImageFilter.GaussianBlur(radius=1.4))
    canvas.alpha_composite(glow, (0, 0))
    cd = ImageDraw.Draw(canvas)
    cd.line(list(pts), fill=(*glow_rgb, 245), width=2)
    cd.line(list(pts), fill=(*core_rgb, 255), width=1)


def _strip_shaman_bling(img: Image.Image) -> Image.Image:
    """Convert Wesnoth upright bare-handed troll shaman's bright gold jewelry into rugged dark hide/iron leather."""
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            # Preserve glowing red troll eyes (high R, very low G & B)
            if r > 150 and g < 55 and b < 55:
                continue
            # Convert bright golden wrist/ankle/belt/head trinkets into muted weathered dark leather/iron
            if r > 115 and g > 70 and b < 78 and (r - b) > 55:
                lum = (0.30 * r + 0.59 * g + 0.11 * b) * 0.48
                px[x, y] = (clamp_u8(lum * 1.06), clamp_u8(lum * 0.94), clamp_u8(lum * 0.80), a)
    return im


def _build_unarmed_troll(
    vendor_root: Path,
    unit_rel: str,
    tc_range,
    grade_kw: dict,
    target_w: int,
    target_h: int,
    *,
    foot_margin: int = 5,
    shadow_rx: int = 20,
    electric_fists: bool = False,
    strip_bling: bool = False,
    sources_out: Optional[List[Path]] = None,
) -> Image.Image:
    raw = load_wesnoth(vendor_root, unit_rel, sources_out)
    raw = recolor_wesnoth_tc(raw, tc_range)
    if strip_bling:
        raw = _strip_shaman_bling(raw)
    raw = _ph.strip_wesnoth_shadow_hard(raw)
    raw = grade_rgba(raw, **grade_kw)
    # Keep 1:1 native Wesnoth troll pixels when they already fit cleanly (zero muddy upscaling!)
    spr = _ph.lossless_fit_unit(raw, target_w, target_h, allow_upscale=False)
    spr = _ph.apply_w2_harmony(spr, luma_lift=0.025, sat_mul=1.08)

    fg = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    cx = 32
    foot_y = 64 - foot_margin
    ox = cx - spr.width // 2
    oy = max(1, foot_y - spr.height)
    fg.paste(spr, (ox, oy))
    fg = _ph.apply_tinted_outline_hard(fg, outline_rgb=(18, 15, 28), outline_alpha=230)

    canvas = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    _ph.paste_crisp_pixel_shadow(canvas, cx, min(62, foot_y - 1), shadow_rx, max(5, int(shadow_rx * 0.32)))

    if electric_fists:
        # Subtle electric storm aura behind the thunderer's hunched shoulders & fists
        aura = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        ad = ImageDraw.Draw(aura)
        ad.ellipse([6, 22, 26, 56], fill=(42, 204, 255, 78))
        ad.ellipse([36, 24, 58, 56], fill=(42, 204, 255, 78))
        ad.ellipse([18, 8, 46, 34], fill=(64, 184, 255, 42))
        aura = aura.filter(ImageFilter.GaussianBlur(radius=3.2))
        canvas.alpha_composite(aura, (0, 0))

    canvas.alpha_composite(fg, (0, 0))

    if electric_fists:
        # Crackling cyan-white arcs around left & right planted fists + outer shoulder sparks (keep face clear!)
        _draw_lightning_bolt(canvas, [(9, 49), (14, 43), (11, 36), (17, 30), (21, 36), (18, 44), (24, 50)])
        _draw_lightning_bolt(canvas, [(41, 49), (45, 42), (50, 46), (54, 38), (49, 31), (55, 26)])
        _draw_lightning_bolt(canvas, [(13, 27), (17, 21), (22, 23)])
        _draw_lightning_bolt(canvas, [(43, 22), (48, 18), (52, 23)])
        # Tiny bright electric sparks near fists
        px = canvas.load()
        for sx, sy in ((8, 41), (15, 53), (26, 52), (46, 52), (56, 35), (52, 21), (15, 19)):
            px[sx, sy] = (242, 254, 255, 255)

    canvas = sanitize_magenta_collisions(canvas)
    assert_zero_raw_magenta(canvas, f"unarmed_troll:{unit_rel}")
    return canvas


# ---------------------------------------------------------------------------
# ISSUE #4: Amorphous Translucent Oozes & Jellies (1:1 Original Pixel Art)
# ---------------------------------------------------------------------------

OOZE_PALETTES = {
    # (outline_dark, deep_core, mid_slime, bright_rim, bubble_hi)
    "green":   ((10, 32, 12),  (24, 96, 34),   (64, 186, 54),  (162, 240, 88),  (236, 255, 198)),
    "blue":    ((12, 24, 58),  (24, 62, 142),  (46, 134, 224), (118, 214, 255), (226, 250, 255)),
    "white":   ((44, 52, 68),  (124, 140, 162),(194, 210, 226),(234, 244, 252), (255, 255, 255)),
    "yellow":  ((54, 34, 8),   (146, 98, 16),  (224, 178, 34), (255, 236, 102), (255, 252, 214)),
    "crimson": ((44, 8, 14),   (126, 18, 32),  (204, 38, 56),  (252, 118, 116), (255, 222, 220)),
}

JELLY_PALETTES = {
    # (outline_dark, deep_core, mid_gel, caustic_rim, spec_hi)
    "green":    ((12, 36, 20),  (22, 106, 52),  (54, 192, 92),  (148, 248, 154), (236, 255, 236)),
    "red":      ((48, 10, 18),  (138, 22, 38),  (214, 48, 66),  (255, 142, 142), (255, 228, 228)),
    "white":    ((48, 58, 76),  (136, 152, 172),(204, 218, 234),(240, 248, 255), (255, 255, 255)),
    "blue":     ((14, 26, 66),  (28, 68, 158),  (58, 136, 232), (144, 216, 255), (234, 250, 255)),
    "yellow":   ((58, 38, 10),  (156, 106, 18), (232, 184, 38), (255, 240, 126), (255, 252, 222)),
    "darkgrey": ((14, 14, 20),  (42, 46, 58),   (86, 94, 114),  (152, 164, 188), (232, 238, 250)),
}


def build_ooze_puddle(color_key: str, seed_offset: int = 0) -> Image.Image:
    """
    Amorphous sprawling bubbling acid/slime puddle (~54x40px), ZERO face/eyes/head/arms!
    Organic creeping pseudopod lobes, translucent rim, subsurface depth, glossy bubbles & popping crest!
    """
    out_c, deep_c, mid_c, rim_c, hi_c = OOZE_PALETTES[color_key]
    W, H = 64, 64
    seed = 401 + seed_offset * 37

    # Overlapping amorphous puddle + creeping pseudopod lobes: (bx, by, rx, ry, weight)
    lobes = [
        (32.0, 41.0, 17.5, 10.5, 1.35),  # central mounded puddle mass
        (17.5, 45.0, 10.5, 6.2,  0.92),  # left creeping pseudopod
        (47.5, 46.5, 10.2, 6.0,  0.90),  # right creeping pseudopod
        (25.5, 34.5, 10.0, 7.6,  0.88),  # upper-left swelling hump
        (40.0, 35.8, 9.2,  6.8,  0.80),  # upper-right swelling lobe
        (11.0, 48.0, 5.8,  3.6,  0.62),  # far-left outstretched pseudopod tongue
        (53.2, 42.8, 5.4,  3.5,  0.58),  # far-right creeping finger
        (30.5, 50.8, 12.0, 4.8,  0.76),  # lower sprawling pool edge
        (20.5, 52.0, 6.0,  3.2,  0.54),  # lower-left seep lobe
    ]
    # Tiny detached stray acid droplets near the puddle perimeter
    droplets = [(8.5, 39.5, 2.1, 1.5), (55.5, 51.5, 2.3, 1.6), (47.0, 31.5, 1.8, 1.4)]

    def field(x: float, y: float) -> float:
        s = 0.0
        for bx, by, rx, ry, wt in lobes:
            dx = (x - bx) / rx
            dy = (y - by) / ry
            d2 = dx * dx + dy * dy
            if d2 < 4.5:
                s += wt * math.exp(-d2 * 1.15)
        # Subtle organic wobble so edges undulate organically
        s += 0.09 * value_noise_2d(x, y, 7.5, seed)
        return s

    thresh = 0.66
    body = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = body.load()

    lx, ly, lz = -0.56, -0.64, 0.52
    ln = math.sqrt(lx * lx + ly * ly + lz * lz)
    lx, ly, lz = lx / ln, ly / ln, lz / ln

    for y in range(18, 60):
        for x in range(4, 60):
            f = field(float(x), float(y))
            if f < thresh:
                continue
            # Estimate smooth surface normal from field gradient
            dfx = (field(x + 0.8, float(y)) - field(x - 0.8, float(y))) * 1.4
            dfy = (field(float(x), y + 0.8) - field(float(x), y - 0.8)) * 1.4
            # Slight dome curvature on top of puddle thickness
            height_t = min(1.0, (f - thresh) / 1.15)
            nx = -dfx * 2.2
            ny = -dfy * 2.2 - 0.28 * (1.0 - height_t)
            nz = 0.55 + 0.95 * height_t
            nlen = math.sqrt(nx * nx + ny * ny + nz * nz)
            nx, ny, nz = nx / nlen, ny / nlen, nz / nlen

            ndotl = max(0.0, nx * lx + ny * ly + nz * lz)
            # Specular wet slime highlight
            hx, hy, hz = lx, ly, lz + 1.0
            hlen = math.sqrt(hx * hx + hy * hy + hz * hz)
            ndoth = max(0.0, (nx * hx + ny * hy + nz * hz) / hlen)
            spec = ndoth ** 18

            # Thin creeping edges are translucent + brighter; thick interior has rich depth
            if height_t < 0.24:
                # Translucent luminous wet edge
                base = lerp_rgb(mid_c, rim_c, 0.45 + 0.40 * ndotl)
                alpha = int(lerp(182, 232, height_t / 0.24))
            else:
                # Rich viscous core transitioning to lit glossy dome
                depth_mix = max(0.0, min(1.0, (y - 34.0) / 22.0)) * 0.35
                lit_c = lerp_rgb(deep_c, mid_c, min(1.0, ndotl * 1.25))
                if ndotl > 0.62:
                    lit_c = lerp_rgb(lit_c, rim_c, (ndotl - 0.62) / 0.38 * 0.72)
                base = lerp_rgb(lit_c, deep_c, depth_mix * (1.0 - ndotl * 0.6))
                alpha = int(lerp(232, 250, min(1.0, height_t)))

            # Add subtle subsurface mottling inside slime
            mottle = value_noise_2d(x, y, 5.0, seed + 13)
            if mottle > 0.22 and height_t > 0.25:
                base = lerp_rgb(base, deep_c, 0.18)

            # Wet specular highlight crescent on upper-left mound
            if spec > 0.42 and y < 46:
                st = min(1.0, (spec - 0.42) / 0.45)
                base = lerp_rgb(base, hi_c, st * 0.92)
                alpha = max(alpha, 246)

            px[x, y] = (*base, alpha)

    # Detached tiny creeping droplets
    for dx0, dy0, drx, dry in droplets:
        for y in range(int(dy0 - dry - 2), int(dy0 + dry + 3)):
            for x in range(int(dx0 - drx - 2), int(dx0 + drx + 3)):
                if 0 <= x < W and 0 <= y < H:
                    u = (x - dx0) / drx
                    v = (y - dy0) / dry
                    d2 = u * u + v * v
                    if d2 <= 1.0:
                        lit = 0.55 - 0.35 * u - 0.45 * v
                        col = lerp_rgb(mid_c, rim_c, lit)
                        if u < -0.15 and v < -0.15 and d2 < 0.45:
                            col = hi_c
                        px[x, y] = (*col, 224)

    # 5-6 rising glossy bubbles (some submerged, some cresting & breaking the surface!)
    bubbles = [
        # (cx, cy, rad, style: 'crest'|'surface'|'submerged')
        (25.5, 29.5, 4.4, "crest"),      # large glossy bubble cresting upper-left
        (37.5, 32.0, 3.6, "crest"),      # second rising bubble cresting upper-right
        (19.5, 42.5, 3.0, "surface"),    # mid-left glossy bubble
        (33.5, 40.5, 3.8, "surface"),    # central prominent bubble
        (45.5, 43.0, 2.7, "surface"),    # right-side bubble
        (28.0, 47.5, 2.3, "submerged"),  # lower translucent bubble
    ]
    for bcx, bcy, brad, style in bubbles:
        r_int = int(math.ceil(brad)) + 2
        for y in range(max(0, int(bcy) - r_int), min(H, int(bcy) + r_int + 1)):
            for x in range(max(0, int(bcx) - r_int), min(W, int(bcx) + r_int + 1)):
                dx = (x - bcx) / brad
                dy = (y - bcy) / brad
                d2 = dx * dx + dy * dy
                if d2 > 1.0:
                    continue
                d = math.sqrt(d2)
                nz = math.sqrt(max(0.0, 1.0 - d2))
                ndotl = max(0.0, dx * lx + dy * ly + nz * lz)
                if style == "submerged":
                    col = lerp_rgb(mid_c, rim_c, 0.55 + 0.35 * ndotl)
                    if dx < -0.15 and dy < -0.15 and d < 0.55:
                        col = lerp_rgb(col, hi_c, 0.72)
                    px[x, y] = (*col, 232)
                else:
                    # Glossy surface/crest bubble with dark lower rim & bright wet highlight
                    if d > 0.78 and (dx > 0.05 or dy > 0.15):
                        col = lerp_rgb(deep_c, out_c, 0.55)
                        al = 242
                    elif d > 0.74:
                        col = lerp_rgb(mid_c, rim_c, 0.75)
                        al = 236
                    else:
                        col = lerp_rgb(deep_c, rim_c, 0.35 + 0.65 * ndotl)
                        al = 228 if style == "crest" else 238
                    # Crisp wet specular glint on top-left of bubble
                    sp = math.hypot(dx + 0.34, dy + 0.36)
                    if sp < 0.32:
                        col = hi_c
                        al = 255
                    elif sp < 0.48:
                        col = lerp_rgb(col, hi_c, 0.55)
                        al = 248
                    px[x, y] = (*col, al)

    # Bursting/popping acid mist droplets rising just above the upper-left crest bubble
    for mx, my, ma in ((23, 22, 235), (27, 20, 215), (39, 25, 220), (35, 23, 185)):
        px[mx, my] = (*rim_c, ma)
        if my - 1 >= 0 and mx % 2 == 1:
            px[mx, my - 1] = (*hi_c, min(255, ma))

    # Crisp dark tinted outline around the amorphous puddle silhouette
    body = apply_tinted_outline(body, outline_dark=out_c, alpha_thresh=140, outline_alpha=248)

    # Composite over cool ground contact shadow
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    paste_unified_shadow(canvas, 32, 51, 25, 8, alpha=94, offset=(1, 1), blur_radius=2.2)
    canvas.alpha_composite(body, (0, 0))
    canvas = sanitize_magenta_collisions(canvas)
    assert_zero_raw_magenta(canvas, f"ooze:{color_key}")
    return canvas


def build_jelly_dome(color_key: str, seed_offset: int = 0) -> Image.Image:
    """
    Plump, tall, quivering semi-translucent gelatinous dome (~46x48px), ZERO face/limbs!
    Distinct upright bell/dome silhouette vs flat sprawling oozes, with glossy dome specular,
    soft caustic rim refraction, and suspended internal core/bubbles.
    """
    out_c, deep_c, mid_c, caustic_c, spec_c = JELLY_PALETTES[color_key]
    W, H = 64, 64
    seed = 709 + seed_offset * 41

    y_top = 10.0
    y_bot = 55.5
    cx0 = 32.0

    def half_width(y: float) -> float:
        t = (y - y_top) / (y_bot - y_top)
        if t < 0.0 or t > 1.0:
            return -1.0
        # Plump rounded dome crown -> gently widening quivering gelatinous bell -> soft rounded base skirt
        if t < 0.32:
            u = t / 0.32
            base_w = 17.5 * math.sqrt(max(0.0, 1.0 - (1.0 - u) ** 2.15))
        elif t < 0.86:
            u = (t - 0.32) / 0.54
            # Slight gelatinous bell flare + gentle quiver wave
            base_w = 17.5 + 4.8 * (u ** 1.15) + 1.15 * math.sin(u * math.pi * 2.2 + seed_offset * 0.7)
        else:
            u = (t - 0.86) / 0.14
            base_w = 22.3 * math.sqrt(max(0.0, 1.0 - (u ** 1.85) * 0.42))
        return base_w

    body = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = body.load()

    lx, ly, lz = -0.54, -0.62, 0.57
    ln = math.sqrt(lx * lx + ly * ly + lz * lz)
    lx, ly, lz = lx / ln, ly / ln, lz / ln

    # Suspended internal translucent core center & asymmetric tiny internal trapped air bubbles
    core_x, core_y, core_rx, core_ry = 33.2, 36.8, 9.6, 11.2
    inner_bubbles = [
        (26.5, 25.5, 2.5),
        (39.0, 28.0, 1.8),
        (29.5, 39.0, 2.2),
        (37.5, 35.5, 1.5),
        (31.5, 19.5, 1.4),
    ]

    for y in range(9, 57):
        hw = half_width(float(y))
        if hw <= 0.8:
            continue
        # Subtle organic asymmetric wobble of center x
        t = (y - y_top) / (y_bot - y_top)
        cx = cx0 + 0.85 * math.sin(t * math.pi * 2.0 + 0.4)
        for x in range(max(0, int(cx - hw - 1)), min(W, int(cx + hw + 2))):
            nx_raw = (x - cx) / max(1.0, hw)
            if abs(nx_raw) > 1.0:
                continue
            # Rounded bottom lip curvature
            if t > 0.86:
                edge_lift = (1.0 - math.sqrt(max(0.0, 1.0 - nx_raw * nx_raw))) * 3.8
                if y > y_bot - edge_lift:
                    continue

            # 3D gelatinous dome normal
            nx = nx_raw * 0.92
            ny = (t - 0.44) * 1.12
            if t < 0.25:
                ny -= (0.25 - t) * 1.35
            nz = math.sqrt(max(0.06, 1.0 - min(0.94, nx * nx * 0.85 + ny * ny * 0.55)))
            nlen = math.sqrt(nx * nx + ny * ny + nz * nz)
            nx, ny, nz = nx / nlen, ny / nlen, nz / nlen

            ndotl = max(0.0, nx * lx + ny * ly + nz * lz)
            edge_dist = 1.0 - abs(nx_raw)  # 0 at rim, 1 at center

            # Base semi-translucent gelatin shading
            col = lerp_rgb(deep_c, mid_c, 0.22 + 0.78 * ndotl)
            if ndotl > 0.58:
                col = lerp_rgb(col, caustic_c, (ndotl - 0.58) / 0.42 * 0.48)

            # Soft rim refraction & luminous internal caustic crescent along lower-right inside edge!
            caustic = max(0.0, (nx_raw * 0.68 + (t - 0.30) * 0.90)) * (1.0 - edge_dist * 0.58)
            if caustic > 0.30 and t > 0.38 and edge_dist > 0.07:
                ct = min(1.0, (caustic - 0.30) / 0.46)
                col = lerp_rgb(col, caustic_c, ct * 0.84)

            # Rim Fresnel glow near outer translucent walls
            if edge_dist < 0.24:
                fres = (0.24 - edge_dist) / 0.24
                col = lerp_rgb(col, caustic_c if nx_raw < 0.38 else deep_c, fres * 0.38)

            # Semi-translucent alpha so floor subtly refracts through the living jelly dome!
            alpha = int(lerp(186, 228, min(1.0, t * 0.62 + edge_dist * 0.38)))

            # Subtle suspended internal organic nucleus (NOT a face — just denser cloudy gelatin!)
            cdx = (x - core_x) / core_rx
            cdy = (y - core_y) / core_ry
            cd2 = cdx * cdx + cdy * cdy + 0.14 * value_noise_2d(x, y, 4.5, seed)
            if cd2 < 1.0:
                core_t = (1.0 - cd2) ** 1.35
                col = lerp_rgb(col, deep_c, core_t * 0.46)
                alpha = min(252, int(alpha + core_t * 24))

            # Tiny suspended air bubbles floating inside the jelly
            for bx, by, br in inner_bubbles:
                bdx = (x - bx) / br
                bdy = (y - by) / br
                bd2 = bdx * bdx + bdy * bdy
                if bd2 <= 1.0:
                    if bdx < -0.1 and bdy < -0.1 and bd2 < 0.45:
                        col = lerp_rgb(col, spec_c, 0.78)
                    elif bd2 > 0.62:
                        col = lerp_rgb(col, caustic_c, 0.48)
                    else:
                        col = lerp_rgb(col, deep_c, 0.22)

            # Bold curved glossy wet dome highlight following upper-left curvature
            # Arc centered roughly at (cx0 - 6.5, 22.5)
            arc_r = math.hypot((x - (cx0 + 1.0)) * 0.92, (y - 29.0) * 0.78)
            in_arc_quad = (x < cx0 - 2.0) and (13.0 <= y <= 34.0)
            if in_arc_quad and 9.6 <= arc_r <= 13.8:
                arc_c = 1.0 - abs(arc_r - 11.7) / 2.1
                y_fade = 1.0 - abs(y - 22.0) / 12.5
                st = max(0.0, arc_c * y_fade)
                if st > 0.18:
                    col = lerp_rgb(col, spec_c, min(1.0, st * 1.15))
                    alpha = max(alpha, 248)
            # Secondary small glossy droplet glint on upper-left crown
            if math.hypot(x - (cx0 - 5.0), y - 14.5) <= 2.1:
                col = lerp_rgb(col, spec_c, 0.85)
                alpha = 252
            # Subtle base contact shading along very bottom edge
            if t > 0.90:
                col = lerp_rgb(col, deep_c, (t - 0.90) / 0.10 * 0.45)

            px[x, y] = (*col, alpha)

    body = apply_tinted_outline(body, outline_dark=out_c, alpha_thresh=155, outline_alpha=248)

    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    paste_unified_shadow(canvas, 32, 54, 21, 7, alpha=98, offset=(2, 1), blur_radius=2.2)
    canvas.alpha_composite(body, (0, 0))
    canvas = sanitize_magenta_collisions(canvas)
    assert_zero_raw_magenta(canvas, f"jelly:{color_key}")
    return canvas


# ---------------------------------------------------------------------------
# ISSUE #5: Dense Multi-Variant Insect Swarms + High-Contrast Worm Masses
# ---------------------------------------------------------------------------

def _draw_insect(
    canvas: Image.Image,
    cx: float,
    cy: float,
    angle_rad: float,
    scale: float,
    *,
    band_hi: Tuple[int, int, int],
    band_mid: Tuple[int, int, int],
    band_lo: Tuple[int, int, int],
    stripe_dark: Tuple[int, int, int],
    wing_hi: Tuple[int, int, int],
    wing_rim: Tuple[int, int, int],
    outline_dark: Tuple[int, int, int] = (14, 10, 8),
    wasp_waist: bool = False,
    midge_mode: bool = False,
    blood_eye: bool = False,
) -> None:
    """Draw one crisp 1:1 insect (bee, fierce hornet, biting midge, or blood fly) with double fluttering wings."""
    W, H = canvas.size
    body = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bpx = body.load()
    ca, sa = math.cos(angle_rad), math.sin(angle_rad)
    lx, ly, lz = -0.60, -0.68, 0.50
    ln = math.sqrt(lx * lx + ly * ly + lz * lz)
    lx, ly, lz = lx / ln, ly / ln, lz / ln

    # Proportions adjusted by insect anatomy
    abd_u0 = -3.8 if wasp_waist else -3.1
    abd_ru = 4.6 if wasp_waist else 3.9
    abd_rv = 2.25 if wasp_waist else (1.9 if midge_mode else 2.75)
    stinger_end = -10.2 if wasp_waist else (-7.4 if midge_mode else -8.8)
    thorax_u0 = 1.85 if wasp_waist else 1.45
    thorax_ru = 2.15 if wasp_waist else (1.85 if midge_mode else 2.25)
    thorax_rv = 1.95 if wasp_waist else (1.65 if midge_mode else 2.15)
    head_u0 = 4.4 if wasp_waist else (3.6 if midge_mode else 4.0)
    head_ru = 1.65 if not midge_mode else 1.45
    head_rv = 1.70 if not midge_mode else 1.45

    rad_scan = int(math.ceil(13 * scale)) + 2
    for y in range(max(0, int(cy) - rad_scan), min(H, int(cy) + rad_scan + 1)):
        for x in range(max(0, int(cx) - rad_scan), min(W, int(cx) + rad_scan + 1)):
            dx, dy = (x - cx) / scale, (y - cy) / scale
            u, v = dx * ca + dy * sa, -dx * sa + dy * ca

            # Sharp pointed stinger
            if stinger_end <= u <= (abd_u0 - abd_ru * 0.72) and abs(v) <= max(0.32, (u - stinger_end) * 0.34):
                bpx[x, y] = (24, 16, 12, 255)
                continue

            # Pinched slender wasp petiole (waist) connecting thorax & abdomen
            if wasp_waist and -0.4 <= u <= 0.6 and abs(v) <= 0.85:
                bpx[x, y] = (*stripe_dark, 255)
                continue

            # Abdomen
            au, av = (u - abd_u0) / abd_ru, v / abd_rv
            # Slight taper toward stinger on hornets
            if wasp_waist and au < 0:
                av = v / max(0.6, abd_rv * (1.0 + au * 0.42))
            ad = au * au + av * av
            if ad <= 1.0:
                nz = math.sqrt(max(0.0, 1.0 - ad))
                ndotl = max(0.0, (au * ca - av * sa) * lx + (au * sa + av * ca) * ly + nz * lz)
                if midge_mode:
                    # Dark-charcoal body with engorged blood-red rear abdomen
                    if au < 0.25:
                        col = band_hi if ndotl > 0.62 else (band_mid if ndotl > 0.34 else band_lo)
                    else:
                        col = lerp_rgb(stripe_dark, (66, 62, 74), ndotl)
                else:
                    # Crisp high-contrast warning stripes!
                    stripe_freq = 2.75 if wasp_waist else 2.55
                    if math.sin((u - abd_u0 + 0.3) * stripe_freq) > -0.05:
                        col = band_hi if ndotl > 0.60 else (band_mid if ndotl > 0.34 else band_lo)
                    else:
                        col = (
                            clamp_u8(stripe_dark[0] * 1.9 + 14),
                            clamp_u8(stripe_dark[1] * 1.9 + 12),
                            clamp_u8(stripe_dark[2] * 1.9 + 12),
                        ) if ndotl > 0.56 else stripe_dark
                bpx[x, y] = (*col, 255)
                continue

            # Thorax
            tu, tv = (u - thorax_u0) / thorax_ru, v / thorax_rv
            td = tu * tu + tv * tv
            if td <= 1.0:
                nz = math.sqrt(max(0.0, 1.0 - td))
                ndotl = max(0.0, (tu * ca - tv * sa) * lx + (tu * sa + tv * ca) * ly + nz * lz)
                if midge_mode or blood_eye:
                    col = lerp_rgb(stripe_dark, (78, 72, 82), ndotl * 0.85)
                else:
                    fuzz = 1.10 if ((x + y) & 1) == 0 else 0.90
                    if ndotl > 0.52:
                        col = (clamp_u8(band_mid[0] * 0.82 * fuzz), clamp_u8(band_mid[1] * 0.78 * fuzz), clamp_u8(band_mid[2] * 0.65 * fuzz))
                    elif ndotl > 0.26:
                        col = (clamp_u8(band_lo[0] * 0.68 * fuzz), clamp_u8(band_lo[1] * 0.65 * fuzz), clamp_u8(band_lo[2] * 0.62 * fuzz))
                    else:
                        col = stripe_dark
                bpx[x, y] = (*col, 255)
                continue

            # Head (with bright glint eye for blood swarm / midges)
            hu, hv = (u - head_u0) / head_ru, v / head_rv
            hd = hu * hu + hv * hv
            if hd <= 1.0:
                nz = math.sqrt(max(0.0, 1.0 - hd))
                ndotl = max(0.0, (hu * ca - hv * sa) * lx + (hu * sa + hv * ca) * ly + nz * lz)
                if blood_eye and hu > 0.1 and abs(hv) < 0.55:
                    bpx[x, y] = (232, 34, 42, 255)
                else:
                    bpx[x, y] = (74, 58, 44, 255) if ndotl > 0.58 else (24, 18, 16, 255)

    body = apply_tinted_outline(body, outline_dark=outline_dark, outline_alpha=250)
    canvas.alpha_composite(body, (0, 0))

    # Crisp translucent double fluttering wings (+ faint blur echo)
    wings = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    wpx = wings.load()
    wing_specs = (
        (-0.8, -3.7, -0.52, 4.9, 2.25, 1.00),
        (0.8,  -2.6, -0.96, 3.9, 1.85, 0.86),
        (-1.4, -2.9, -0.24, 4.1, 1.65, 0.44),  # subtle rapid wing-flutter echo
    )
    if wasp_waist:
        wing_specs = (
            (-1.2, -3.9, -0.44, 5.6, 2.10, 1.00),
            (0.6,  -2.7, -0.82, 4.4, 1.75, 0.88),
            (-1.8, -3.0, -0.20, 4.6, 1.55, 0.45),
        )
    # Keep fluttering wings on the dorsal (upper-screen) side whether flying left or right!
    wing_flip = -1.0 if ca < 0.0 else 1.0
    for wu0, wv0, wang, wlen, wwid, amul in wing_specs:
        eff_wv0 = wv0 * wing_flip
        eff_wang = wang * wing_flip
        wcx = cx + (wu0 * ca - eff_wv0 * sa) * scale
        wcy = cy + (wu0 * sa + eff_wv0 * ca) * scale
        wca, wsa = math.cos(angle_rad + eff_wang), math.sin(angle_rad + eff_wang)
        scan = int(math.ceil(max(wlen, wwid) * scale)) + 2
        for y in range(max(0, int(wcy) - scan), min(H, int(wcy) + scan + 1)):
            for x in range(max(0, int(wcx) - scan), min(W, int(wcx) + scan + 1)):
                dx, dy = (x - wcx) / scale, (y - wcy) / scale
                lu, lv = (dx * wca + dy * wsa) / wlen, (-dx * wsa + dy * wca) / wwid
                d = lu * lu + lv * lv
                if d <= 1.0:
                    if d > 0.66:
                        col = (*wing_rim, int(188 * amul))
                    elif lv < -0.10:
                        col = (*wing_hi, int(232 * amul))
                    else:
                        col = (
                            clamp_u8(wing_hi[0] * 0.86 + wing_rim[0] * 0.14),
                            clamp_u8(wing_hi[1] * 0.88 + wing_rim[1] * 0.12),
                            clamp_u8(wing_hi[2] * 0.92 + wing_rim[2] * 0.08),
                            int(176 * amul),
                        )
                    if col[3] > wpx[x, y][3]:
                        wpx[x, y] = col
    canvas.alpha_composite(wings, (0, 0))


def _draw_swarm_motion_trails(
    canvas: Image.Image,
    arcs: Sequence[Sequence[Tuple[int, int]]],
    rgb: Tuple[int, int, int],
    alpha: int = 86,
) -> None:
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for pts in arcs:
        curve = sample_catmull_rom(pts, steps=10)
        int_pts = [(int(round(x)), int(round(y))) for x, y in curve]
        d.line(int_pts, fill=(*rgb, alpha), width=1)
    layer = layer.filter(ImageFilter.GaussianBlur(radius=0.6))
    canvas.alpha_composite(layer, (0, 0))


def build_swarm_dense(kind: str = "bee") -> Image.Image:
    """
    Dense, large, immediately readable 1:1 pixel-art insect swarms (~56x54px footprint).
    Cohesive swirling cluster + unified soft hovering shadow + subtle wing-blur trails!
    """
    canvas = Image.new("RGBA", (64, 64), (0, 0, 0, 0))

    # Unified soft hovering ground shadow underneath the whole aerial cloud
    paste_unified_shadow(canvas, 32, 56, 23, 6, alpha=86, offset=(1, 1), blur_radius=2.4)

    if kind == "bee":
        # 7 crisp larger bees (~16-19px each) in a dynamic swirling vortex cluster (varied flight headings!)
        _draw_swarm_motion_trails(
            canvas,
            [
                [(10, 32), (24, 14), (44, 14), (54, 28)],
                [(52, 34), (36, 46), (16, 44), (11, 28)],
                [(19, 25), (34, 22), (46, 33)],
            ],
            rgb=(242, 248, 255),
            alpha=96,
        )
        insects = [
            (31.5, 11.5, math.radians(172), 1.04),
            (47.5, 18.0, math.radians(138), 1.12),
            (16.0, 20.5, math.radians(24),  1.10),
            (33.5, 27.0, math.radians(158), 1.24),
            (48.0, 34.5, math.radians(198), 1.16),
            (17.0, 36.5, math.radians(346), 1.18),
            (32.5, 44.0, math.radians(164), 1.22),
        ]
        kw = dict(
            band_hi=(255, 232, 82),
            band_mid=(238, 178, 34),
            band_lo=(168, 114, 22),
            stripe_dark=(20, 14, 10),
            wing_hi=(252, 254, 255),
            wing_rim=(136, 162, 190),
            outline_dark=(16, 10, 8),
        )
    elif kind == "hornet":
        # 6 larger fierce hornets (~19-22px each) banking aggressively in a tight predatory swirl
        _draw_swarm_motion_trails(
            canvas,
            [
                [(10, 30), (26, 13), (50, 18), (54, 34)],
                [(13, 41), (32, 46), (51, 38)],
            ],
            rgb=(255, 222, 168),
            alpha=96,
        )
        insects = [
            (30.5, 11.5, math.radians(168), 1.16),
            (47.5, 19.5, math.radians(136), 1.22),
            (16.0, 22.5, math.radians(22),  1.20),
            (34.0, 28.5, math.radians(156), 1.30),
            (18.5, 40.5, math.radians(348), 1.24),
            (44.5, 41.0, math.radians(194), 1.26),
        ]
        kw = dict(
            band_hi=(255, 152, 46),
            band_mid=(224, 72, 24),
            band_lo=(146, 36, 16),
            stripe_dark=(18, 10, 10),
            wing_hi=(255, 238, 196),
            wing_rim=(176, 134, 88),
            outline_dark=(16, 8, 8),
            wasp_waist=True,
        )
    elif kind == "hummerhorn":
        # 6 arcane violet-gold giant humming hornets in a swirling aerial pattern
        _draw_swarm_motion_trails(
            canvas,
            [
                [(11, 29), (29, 14), (51, 22)],
                [(14, 42), (34, 45), (51, 38)],
            ],
            rgb=(224, 198, 255),
            alpha=98,
        )
        insects = [
            (31.0, 11.5, math.radians(170), 1.16),
            (47.0, 20.0, math.radians(140), 1.20),
            (16.5, 22.5, math.radians(24),  1.18),
            (33.5, 29.0, math.radians(158), 1.28),
            (18.5, 40.5, math.radians(346), 1.22),
            (44.5, 41.0, math.radians(196), 1.24),
        ]
        kw = dict(
            band_hi=(252, 222, 104),
            band_mid=(186, 98, 212),
            band_lo=(112, 48, 142),
            stripe_dark=(22, 12, 32),
            wing_hi=(240, 232, 255),
            wing_rim=(156, 130, 206),
            outline_dark=(18, 10, 26),
            wasp_waist=True,
        )
    elif kind == "blood":
        # 8 crimson-black biting flies / blood swarm swirling through dark-crimson blood mist!
        haze = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        hd = ImageDraw.Draw(haze)
        hd.ellipse([9, 9, 55, 49], fill=(134, 14, 24, 110))
        hd.ellipse([17, 15, 47, 43], fill=(184, 22, 36, 84))
        haze = haze.filter(ImageFilter.GaussianBlur(radius=5.0))
        canvas.alpha_composite(haze, (0, 0))
        _draw_swarm_motion_trails(
            canvas,
            [
                [(11, 28), (28, 14), (50, 22), (52, 36)],
                [(14, 39), (33, 44), (50, 35)],
            ],
            rgb=(244, 82, 92),
            alpha=106,
        )
        insects = [
            (24.0, 12.0, math.radians(164), 0.96),
            (41.5, 13.5, math.radians(136), 0.98),
            (14.5, 23.5, math.radians(20),  1.02),
            (31.5, 23.0, math.radians(156), 1.08),
            (48.5, 25.5, math.radians(196), 1.02),
            (21.0, 36.0, math.radians(344), 1.04),
            (39.5, 34.5, math.radians(174), 1.08),
            (31.0, 44.5, math.radians(150), 1.04),
        ]
        kw = dict(
            band_hi=(252, 74, 82),
            band_mid=(186, 20, 32),
            band_lo=(98, 10, 18),
            stripe_dark=(18, 8, 12),
            wing_hi=(252, 214, 218),
            wing_rim=(164, 62, 74),
            outline_dark=(14, 6, 8),
            midge_mode=True,
            blood_eye=True,
        )
    else:
        # midge_swarm: 10 dense buzzing midges/gnats swirling chaotically in dark-charcoal & blood-red haze
        haze = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        hd = ImageDraw.Draw(haze)
        hd.ellipse([9, 9, 55, 49], fill=(28, 22, 34, 118))
        hd.ellipse([17, 15, 47, 43], fill=(108, 24, 32, 74))
        haze = haze.filter(ImageFilter.GaussianBlur(radius=4.8))
        canvas.alpha_composite(haze, (0, 0))
        _draw_swarm_motion_trails(
            canvas,
            [
                [(12, 24), (29, 13), (50, 21)],
                [(11, 36), (31, 28), (52, 34)],
                [(17, 44), (34, 45), (48, 39)],
            ],
            rgb=(204, 196, 212),
            alpha=92,
        )
        insects = [
            (22.5, 11.0, math.radians(170), 0.78),
            (38.0, 11.5, math.radians(136), 0.80),
            (49.0, 19.5, math.radians(196), 0.78),
            (13.5, 21.0, math.radians(24),  0.82),
            (28.5, 21.0, math.radians(156), 0.88),
            (41.5, 26.0, math.radians(176), 0.86),
            (18.0, 32.5, math.radians(346), 0.86),
            (32.5, 33.5, math.radians(144), 0.90),
            (47.5, 36.5, math.radians(202), 0.82),
            (28.0, 44.0, math.radians(162), 0.86),
        ]
        kw = dict(
            band_hi=(212, 58, 62),
            band_mid=(146, 28, 34),
            band_lo=(74, 18, 22),
            stripe_dark=(22, 20, 26),
            wing_hi=(226, 232, 240),
            wing_rim=(116, 120, 134),
            outline_dark=(12, 10, 14),
            midge_mode=True,
            blood_eye=True,
        )

    for ix, iy, ang, sc in insects:
        _draw_insect(canvas, ix, iy, ang, sc, **kw)

    canvas = sanitize_magenta_collisions(canvas)
    assert_zero_raw_magenta(canvas, f"swarm:{kind}")
    return canvas


def build_worm_mass_enhanced(variant: str = "green") -> Image.Image:
    """
    High-contrast 1:1 writhing coiled worm-mass cluster.
    Boosted dark outline & warm-chartreuse highlights so green worm masses pop crisply off green grass!
    """
    if variant == "green":
        # Deep forest-olive shadow, vivid spring-olive mid, bright warm-chartreuse ridge, razor-dark outline
        dark_c = (40, 82, 24)
        mid_c  = (112, 182, 48)
        hi_c   = (216, 248, 102)
        spec_c = (246, 255, 186)
        out_c  = (10, 22, 10)
    else:
        dark_c = (116, 108, 98)
        mid_c  = (194, 186, 170)
        hi_c   = (244, 238, 220)
        spec_c = (255, 254, 244)
        out_c  = (24, 22, 20)

    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    worms = [
        [(13, 45), (21, 36), (32, 39), (44, 46), (52, 40)],
        [(11, 33), (22, 24), (34, 29), (47, 24), (53, 33)],
        [(18, 50), (28, 43), (38, 50), (49, 47)],
        [(16, 22), (27, 16), (39, 19), (48, 28)],
        [(22, 35), (32, 28), (42, 35), (35, 45), (23, 42)],
        [(26, 24), (35, 22), (43, 30), (38, 39)],
    ]

    for wpts in worms:
        curve = sample_catmull_rom(wpts, steps=22)
        n = len(curve)
        layer = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        lpx = layer.load()
        for idx, (cx, cy) in enumerate(curve):
            t = idx / max(1, n - 1)
            rad = 3.55 * (0.52 + 0.48 * math.sin(t * math.pi))
            # Crisp dark segmented worm-rings
            ring_phase = idx % 5
            ring_mod = 0.72 if ring_phase == 0 else (0.92 if ring_phase == 1 else 1.0)
            for dy in range(-5, 6):
                for dx in range(-5, 6):
                    d = math.hypot(dx, dy)
                    if d > rad:
                        continue
                    ix, iy = int(round(cx + dx)), int(round(cy + dy))
                    if 0 <= ix < 64 and 0 <= iy < 64:
                        lit = 1.0 - (dx * 0.48 + dy * 0.56) / max(1.0, rad * 1.28)
                        if lit > 1.48 and ring_phase >= 2:
                            base = spec_c
                        elif lit > 1.18:
                            base = hi_c
                        elif lit > 0.76:
                            base = mid_c
                        else:
                            base = dark_c
                        lpx[ix, iy] = (
                            clamp_u8(base[0] * ring_mod),
                            clamp_u8(base[1] * ring_mod),
                            clamp_u8(base[2] * ring_mod),
                            255,
                        )
        layer = apply_tinted_outline(layer, outline_dark=out_c, outline_alpha=252)
        img.alpha_composite(layer, (0, 0))

    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(out, 32, 50, 23, 8, alpha=102, offset=(2, 1), blur_radius=2.2)
    out.alpha_composite(img, (0, 0))
    out = sanitize_magenta_collisions(out)
    assert_zero_raw_magenta(out, f"worm_mass:{variant}")
    return out


# ---------------------------------------------------------------------------
# ISSUE #6: Menacing Thorny Poison Ivy (1:1 Original Pixel Art, ZERO Berries!)
# ---------------------------------------------------------------------------

def _draw_serrated_leaflet(
    canvas: Image.Image,
    bx: float,
    by: float,
    angle_rad: float,
    length: float,
    width: float,
) -> None:
    """Draw one sharp pointed serrated poison-ivy leaflet with dark midrib & crisp dark outline."""
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    px = layer.load()
    W, H = canvas.size
    ca, sa = math.cos(angle_rad), math.sin(angle_rad)

    dark_leaf = (14, 52, 24)
    mid_leaf  = (34, 114, 46)
    hi_leaf   = (92, 186, 56)
    edge_hi   = (146, 224, 68)
    vein_col  = (18, 42, 22)

    scan = int(math.ceil(length + 4))
    min_x = max(0, int(bx - scan))
    max_x = min(W - 1, int(bx + scan))
    min_y = max(0, int(by - scan))
    max_y = min(H - 1, int(by + scan))

    for y in range(min_y, max_y + 1):
        for x in range(min_x, max_x + 1):
            dx, dy = x - bx, y - by
            u = dx * ca + dy * sa
            v = -dx * sa + dy * ca
            if u < 0.0 or u > length:
                continue
            t = u / length
            # Pointed ivy diamond contour with sharp serrated notches!
            base_hw = width * (math.sin(t * math.pi) ** 0.78) * (1.15 - 0.35 * t)
            # 2 crisp serration teeth along each edge
            tooth = 0.0
            if 0.25 < t < 0.85:
                tooth = 0.26 * width * max(0.0, math.sin((t - 0.22) * math.pi * 4.5))
            hw = max(0.35, base_hw + tooth)
            if abs(v) > hw:
                continue
            # Central dark midrib vein
            if abs(v) < 0.55 and 0.10 < t < 0.86:
                col = vein_col
            else:
                # Top-left leaf shading (one half brighter than the other)
                side_lit = 0.65 if (v * ca - u * sa * 0.1) < 0 else 0.35
                tip_lit = 0.45 + 0.55 * t
                lit = side_lit * 0.65 + tip_lit * 0.55
                if abs(v) > hw * 0.72 and lit > 0.62:
                    col = edge_hi
                elif lit > 0.78:
                    col = hi_leaf
                elif lit > 0.48:
                    col = mid_leaf
                else:
                    col = dark_leaf
            px[x, y] = (*col, 255)

    layer = apply_tinted_outline(layer, outline_dark=(10, 20, 12), outline_alpha=248)
    canvas.alpha_composite(layer, (0, 0))


def _draw_trifoliate_cluster(canvas: Image.Image, cx: float, cy: float, base_angle: float, scale: float = 1.0) -> None:
    """Characteristic menacing 3-leaf poison ivy cluster (leaves of three!)."""
    # Flanking side leaflets first, central longer pointed leaflet on top
    _draw_serrated_leaflet(canvas, cx, cy, base_angle - 0.92, 9.5 * scale, 4.1 * scale)
    _draw_serrated_leaflet(canvas, cx, cy, base_angle + 0.92, 9.5 * scale, 4.1 * scale)
    _draw_serrated_leaflet(canvas, cx, cy, base_angle, 12.2 * scale, 4.8 * scale)


def _draw_thorn(canvas: Image.Image, bx: float, by: float, angle_rad: float, length: float = 4.6) -> None:
    """Sharp pale-ivory barbed vine thorn with crisp dark outline."""
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    px = layer.load()
    W, H = canvas.size
    ca, sa = math.cos(angle_rad), math.sin(angle_rad)
    for step in range(int(length * 3) + 1):
        t = step / max(1.0, length * 3.0)
        u = t * length
        hw = max(0.35, (1.0 - t) * 1.45)
        for dv in (-1.2, -0.5, 0.0, 0.5, 1.2):
            if abs(dv) > hw:
                continue
            ix = int(round(bx + u * ca - dv * sa))
            iy = int(round(by + u * sa + dv * ca))
            if 0 <= ix < W and 0 <= iy < H:
                col = (232, 240, 194) if t > 0.55 else ((146, 118, 134) if t > 0.25 else (76, 40, 74))
                px[ix, iy] = (*col, 255)
    layer = apply_tinted_outline(layer, outline_dark=(16, 10, 18), outline_alpha=246)
    canvas.alpha_composite(layer, (0, 0))


def _draw_venom_droplet(canvas: Image.Image, x: int, y: int, tall: int = 5) -> None:
    """Glistening elongated bright neon-chartreuse venom teardrop (NEVER a round berry!)."""
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    px = layer.load()
    W, H = canvas.size
    for dy in range(0, tall + 1):
        t = dy / float(tall)
        # Elongated hanging teardrop: narrow neck at top, bulging venom drop at bottom
        hw = 0.45 + 1.55 * (t ** 1.25) * math.sin(min(1.0, t * 1.15) * math.pi * 0.85)
        if dy == tall:
            hw = 0.6
        for dx in range(-2, 3):
            if abs(dx) <= hw:
                ix, iy = x + dx, y + dy
                if 0 <= ix < W and 0 <= iy < H:
                    if dx <= 0 and dy in (tall - 2, tall - 1):
                        col = (242, 255, 176)
                    elif t > 0.45:
                        col = (176, 255, 42)
                    else:
                        col = (94, 212, 34)
                    px[ix, iy] = (*col, 255)
    layer = apply_tinted_outline(layer, outline_dark=(16, 42, 10), outline_alpha=246)
    canvas.alpha_composite(layer, (0, 0))


def build_poison_ivy_thorny() -> Image.Image:
    """
    Organic, asymmetrical creeping thorny poison ivy tangle (~54x52px):
    - Natural woody mossy-brown & dark forest-green tangled creeping vines (ZERO purple ring!)
    - Varied organic serrated poison-ivy leaves fanning naturally from the tangle (ZERO symmetrical 5-head wreath!)
    - Small sharp pale thorns & subtle neon-lime venom droplets at vine tips
    """
    W, H = 64, 64
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    paste_unified_shadow(canvas, 32, 54, 21, 7, alpha=94, offset=(2, 1), blur_radius=2.4)

    # 1. Organic, asymmetrical sprawling thorny stems erupting from mossy ground base
    vines = [
        # (control_points, palette_kind: 'wood'|'emerald', base_rad)
        ([(16, 53), (24, 46), (20, 34), (11, 25), (8,  15)],           "wood",    2.8),  # sweeping upper-left runner
        ([(28, 54), (31, 44), (37, 33), (45, 22), (51, 12)],           "wood",    2.9),  # tall reaching upper-right vine
        ([(34, 54), (27, 45), (30, 32), (25, 20), (31, 10)],           "emerald", 2.6),  # crooked central rising stalk
        ([(42, 52), (48, 44), (55, 36), (57, 27)],                     "emerald", 2.3),  # low right creeping runner
        ([(22, 52), (13, 47), (7,  41)],                               "emerald", 2.2),  # low left ground runner
        ([(20, 54), (31, 51), (43, 53)],                               "wood",    2.7),  # earthy tangled root mound
    ]

    vine_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    for pts, pkind, brad in vines:
        curve = sample_catmull_rom(pts, steps=20)
        n = len(curve)
        seg = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        spx = seg.load()
        if pkind == "wood":
            c_dark, c_mid, c_hi = (32, 42, 22), (62, 78, 38), (104, 122, 58)
        else:
            c_dark, c_mid, c_hi = (14, 48, 22), (34, 104, 42), (82, 166, 54)

        for idx, (cx, cy) in enumerate(curve):
            t = idx / max(1, n - 1)
            rad = max(0.85, brad * (1.0 - 0.58 * t))
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    d = math.hypot(dx, dy)
                    if d > rad:
                        continue
                    ix, iy = int(round(cx + dx)), int(round(cy + dy))
                    if 0 <= ix < W and 0 <= iy < H:
                        lit = 1.0 - (dx * 0.55 + dy * 0.55) / max(1.0, rad * 1.35)
                        col = c_hi if lit > 1.18 else (c_mid if lit > 0.78 else c_dark)
                        spx[ix, iy] = (*col, 255)
        seg = apply_tinted_outline(seg, outline_dark=(10, 22, 12), outline_alpha=246)
        vine_layer.alpha_composite(seg, (0, 0))

    canvas.alpha_composite(vine_layer, (0, 0))

    # 2. Small sharp woody thorns along the stems
    thorns = [
        (17, 32, -2.55, 4.2), (12, 22, -2.35, 4.0), (43, 25, -0.55, 4.2),
        (48, 17, -0.75, 4.0), (28, 28, -2.10, 3.8), (33, 17, -0.95, 3.8),
        (52, 39, -0.35, 3.8), (14, 45, -2.65, 3.8),
    ]
    for tx, ty, tang, tlen in thorns:
        _draw_thorn(canvas, tx, ty, tang, tlen)

    # 3. Natural asymmetrical layered poison-ivy leaf clusters of varied scales & angles
    clusters = [
        (29, 44, -1.70, 0.92),  # rich base foliage
        (41, 43, -0.85, 0.86),  # right-low foliage
        (19, 39, -2.25, 0.84),  # left-low foliage
        (36, 31, -1.05, 0.88),  # mid-right climbing leaves
        (23, 26, -2.15, 0.78),  # mid-left climbing leaves
        (46, 20, -0.72, 0.72),  # high-right sprout
        (13, 20, -2.45, 0.68),  # high-left sprout
        (30, 15, -1.55, 0.74),  # crown sprout
    ]
    for cx, cy, cang, csc in clusters:
        _draw_trifoliate_cluster(canvas, cx, cy, cang, csc)

    # 4. Subtle glistening lime venom tips (tiny organic accents)
    for vx, vy, vt in ((9, 17, 4), (51, 14, 4), (56, 29, 4)):
        _draw_venom_droplet(canvas, vx, vy, tall=vt)

    canvas = sanitize_magenta_collisions(canvas)
    assert_zero_raw_magenta(canvas, "poison_ivy_thorny")
    return canvas


# ---------------------------------------------------------------------------
# ISSUE #13: Dedicated True 64x128 Proportional Tall Bosses & Elites
#            (strictly max_v_stretch <= 1.15, ZERO static baked boss rings!)
# ---------------------------------------------------------------------------

def place_tall_boss_proportional(
    sprite: Image.Image,
    *,
    target_w: int = 60,
    target_h: int = 104,
    max_v_stretch: float = 1.14,
    foot_margin: int = 9,
    hover_lift: int = 0,
    shadow_rx: int = 23,
    aura_rgb: Optional[Tuple[int, int, int]] = None,
    aura_alpha: int = 44,
    strip_shadow: bool = True,
) -> Image.Image:
    """
    Scale a 2-tile tall (64x128) boss/elite cleanly with strictly bounded aspect
    ratio (max_v_stretch <= 1.15 — NEVER stretched 2x vertically!) and ZERO static boss ring.
    """
    if max_v_stretch > 1.15:
        raise ValueError(f"max_v_stretch={max_v_stretch} violates <= 1.15 contract!")

    W, H = 64, 128
    cleaned = _ph.strip_wesnoth_shadow_hard(sprite)
    bb = cleaned.getbbox()
    cr = cleaned.crop(bb) if bb else cleaned
    cw, ch = cr.size

    sx = min(target_w / max(1, cw), 2.15)
    sy = min(target_h / max(1, ch), sx * max_v_stretch)
    if ch * sx > target_h:
        sy = target_h / max(1, ch)
        sx = sy

    nw = max(1, min(60, int(round(cw * sx))))
    nh = max(1, min(108, int(round(ch * sy))))

    spr = cr if (nw == cw and nh == ch) else _ph._premul_box_resize_hard(cr, nw, nh)
    spr = _ph.apply_w2_harmony(spr, luma_lift=0.025, sat_mul=1.08)

    fg = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    cx = W // 2
    foot_y = H - foot_margin
    spr_bottom_y = foot_y - hover_lift
    ox = cx - spr.width // 2
    oy = max(4, spr_bottom_y - spr.height)
    fg.paste(spr, (ox, oy))
    fg = _ph.apply_tinted_outline_hard(fg, outline_rgb=(18, 15, 28), outline_alpha=230)

    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))

    if aura_rgb is not None:
        aura = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ad = ImageDraw.Draw(aura)
        cy_a = spr_bottom_y - nh // 2
        ad.ellipse(
            [cx - 26, max(4, cy_a - nh // 2 - 4), cx + 26, min(H - 8, cy_a + nh // 2 + 2)],
            fill=(*aura_rgb, aura_alpha),
        )
        aura = aura.filter(ImageFilter.GaussianBlur(radius=6.0))
        canvas.alpha_composite(aura, (0, 0))

    _ph.paste_crisp_pixel_shadow(
        canvas,
        cx,
        min(H - 2, foot_y - 2),
        shadow_rx,
        max(6, int(shadow_rx * 0.36)),
        alpha_core=122 if hover_lift == 0 else 96,
        alpha_rim=68 if hover_lift == 0 else 54,
    )
    canvas.alpha_composite(fg, (0, 0))
    return sanitize_magenta_collisions(canvas)


def _add_bull_horns_to_canvas(
    canvas: Image.Image,
    head_cx: int,
    head_y: int,
    span_x: int = 18,
    horn_h: int = 16,
    *,
    fiery: bool = False,
) -> None:
    """Paint crisp shaded sweeping curved bull horns onto a 64x128 Minotaur / Maulotaur."""
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    px = layer.load()
    W, H = canvas.size

    if fiery:
        base_c, mid_c, tip_c, out_c = (48, 30, 26), (134, 62, 34), (255, 168, 52), (20, 10, 10)
    else:
        base_c, mid_c, tip_c, out_c = (78, 66, 52), (178, 164, 134), (242, 234, 206), (22, 16, 12)

    for side in (-1, 1):
        pts = [
            (head_cx + side * 4, head_y + 2),
            (head_cx + side * (span_x * 0.72), head_y + 1),
            (head_cx + side * span_x, head_y - horn_h * 0.45),
            (head_cx + side * (span_x * 0.80), head_y - horn_h),
        ]
        curve = sample_catmull_rom(pts, steps=18)
        n = len(curve)
        for idx, (hx, hy) in enumerate(curve):
            t = idx / max(1, n - 1)
            rad = max(0.75, 3.1 * (1.0 - 0.72 * t))
            col = lerp_rgb(base_c, mid_c, min(1.0, t * 1.6)) if t < 0.62 else lerp_rgb(mid_c, tip_c, (t - 0.62) / 0.38)
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    if math.hypot(dx, dy) <= rad:
                        ix, iy = int(round(hx + dx)), int(round(hy + dy))
                        if 0 <= ix < W and 0 <= iy < H:
                            shade = 1.12 if (dx < 0 and dy < 0) else (0.78 if dy > 1 else 1.0)
                            px[ix, iy] = (clamp_u8(col[0] * shade), clamp_u8(col[1] * shade), clamp_u8(col[2] * shade), 255)
    layer = apply_tinted_outline(layer, outline_dark=out_c, outline_alpha=248)
    canvas.alpha_composite(layer, (0, 0))


def _build_hedge_wizard_64x128(vendor_root: Path, sources_out: List[Path]) -> Image.Image:
    """Forest Troll Hedge-Wizard: elder forest troll shaman + gnarled mystic staff w/ glowing emerald-violet orb!"""
    raw = load_wesnoth(vendor_root, "units/trolls/shaman.png", sources_out)
    raw = recolor_wesnoth_tc(raw, TC_THALORE_MOSS)
    raw = grade_rgba(raw, rgb_mul=(0.82, 1.14, 0.84), sat=1.18, bright=1.02, contrast=1.08)

    tile = place_tall_boss_proportional(
        raw,
        target_w=54,
        target_h=96,
        max_v_stretch=1.12,
        foot_margin=9,
        shadow_rx=23,
        aura_rgb=(88, 198, 128),
        aura_alpha=46,
    )

    # Hand-drawn mystic gnarled staff on right side (x ~ 52, y = 20..114) topped with glowing emerald-violet orb!
    staff = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
    spx = staff.load()
    shaft_pts = [(50, 114), (52, 90), (50, 66), (53, 44), (51, 24)]
    for cx, cy in sample_catmull_rom(shaft_pts, steps=18):
        for dy in range(-2, 3):
            for dx in range(-2, 3):
                if math.hypot(dx, dy) <= 1.75:
                    ix, iy = int(round(cx + dx)), int(round(cy + dy))
                    if 0 <= ix < 64 and 0 <= iy < 128:
                        col = (146, 108, 66) if dx <= 0 else (78, 52, 30)
                        spx[ix, iy] = (*col, 255)
    # Crooked branch cradle at top of staff
    for cx, cy in sample_catmull_rom([(51, 25), (46, 20), (47, 13)], steps=10) + sample_catmull_rom([(51, 25), (56, 20), (55, 13)], steps=10):
        ix, iy = int(round(cx)), int(round(cy))
        if 0 <= ix < 64 and 0 <= iy < 128:
            spx[ix, iy] = (92, 62, 36, 255)
            if ix + 1 < 64:
                spx[ix + 1, iy] = (64, 42, 24, 255)
    staff = apply_tinted_outline(staff, outline_dark=(22, 16, 12), outline_alpha=245)
    tile.alpha_composite(staff, (0, 0))

    # Glowing emerald-violet arcane orb & mystical halo at staff apex (51, 16)
    orb_glow = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
    od = ImageDraw.Draw(orb_glow)
    od.ellipse([39, 4, 63, 28], fill=(138, 62, 214, 108))
    od.ellipse([43, 8, 59, 24], fill=(64, 238, 146, 150))
    orb_glow = orb_glow.filter(ImageFilter.GaussianBlur(radius=3.2))
    tile.alpha_composite(orb_glow, (0, 0))

    od2 = ImageDraw.Draw(tile)
    od2.ellipse([47, 12, 55, 20], fill=(74, 236, 148, 255), outline=(42, 18, 72, 255))
    od2.ellipse([49, 13, 52, 16], fill=(232, 255, 236, 255))
    # Subtle arcane violet-emerald floating motes around elder shaman
    px = tile.load()
    for mx, my, mc in (
        (12, 36, (176, 118, 255, 235)),
        (17, 26, (118, 252, 174, 240)),
        (43, 30, (192, 138, 255, 230)),
        (57, 26, (124, 255, 182, 235)),
        (49, 8,  (214, 166, 255, 225)),
    ):
        px[mx, my] = mc

    tile = sanitize_magenta_collisions(tile)
    assert_zero_raw_magenta(tile, "hedge_wizard_64x128")
    return tile


def _build_archlich_64x128(vendor_root: Path, sources_out: List[Path]) -> Image.Image:
    """Archlich (64x128): eldritch obsidian-azure & antique-gold supreme undead caster with spectral crown glow."""
    raw = load_wesnoth(vendor_root, "units/undead-necromancers/ancient-lich.png", sources_out)
    raw = recolor_wesnoth_tc(raw, TC_CHRONO_CYAN)

    def archlich_hsv(h: float, s: float, v: float):
        # Shift warm crimson/brown accents to deep royal sapphire/obsidian while preserving antique gold & bone
        if (h < 0.06 or h > 0.90) and s > 0.25:
            return (0.58, min(0.82, s * 0.95), min(1.0, v * 1.05))
        return (h, min(1.0, s * 1.08), min(1.0, v * 1.05))

    raw = recolor_hsv_map(raw, archlich_hsv)
    raw = grade_rgba(raw, rgb_mul=(0.94, 1.04, 1.16), contrast=1.10)
    tile = place_tall_boss_proportional(
        raw,
        target_w=60,
        target_h=98,
        max_v_stretch=1.14,
        foot_margin=9,
        shadow_rx=23,
        aura_rgb=(54, 198, 246),
        aura_alpha=54,
    )
    # Eldritch spectral crown motes above head
    glow = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([20, 14, 44, 34], fill=(74, 224, 255, 72))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=3.5))
    tile.alpha_composite(glow, (0, 0))
    px = tile.load()
    for mx, my in ((18, 22), (45, 24), (24, 16), (39, 17), (14, 38), (50, 36)):
        px[mx, my] = (212, 248, 255, 245)
    return sanitize_magenta_collisions(tile)


def _build_temporal_stalker_64x128(vendor_root: Path, sources_out: List[Path]) -> Image.Image:
    """Temporal Stalker (64x128): hovering cosmic cyan-indigo Nightgaunt with chrono-rift distortion wisps."""
    raw = load_wesnoth(vendor_root, "units/undead-spirit/nightgaunt.png", sources_out)
    raw = recolor_wesnoth_tc(raw, TC_CHRONO_CYAN)
    raw = grade_rgba(raw, rgb_mul=(0.82, 0.98, 1.24), sat=1.18, bright=1.06, contrast=1.12)
    tile = place_tall_boss_proportional(
        raw,
        target_w=60,
        target_h=88,
        max_v_stretch=1.14,
        foot_margin=9,
        hover_lift=10,
        shadow_rx=20,
        aura_rgb=(42, 188, 232),
        aura_alpha=54,
    )
    # Faint chrono-cyan rift wisps drifting beneath hovering tattered hem
    wisps = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
    wd = ImageDraw.Draw(wisps)
    for x0, y0, x1, y1 in ((20, 102, 26, 114), (32, 100, 34, 115), (42, 101, 38, 113)):
        wd.line([(x0, y0), (x1, y1)], fill=(94, 232, 255, 130), width=2)
    wisps = wisps.filter(ImageFilter.GaussianBlur(radius=1.5))
    tile.alpha_composite(wisps, (0, 0))
    return sanitize_magenta_collisions(tile)


def _find_opaque_top_y(img: Image.Image, x_min: int = 24, x_max: int = 44, alpha_min: int = 210) -> int:
    """Locate topmost opaque sprite pixel in the head column (ignoring semi-transparent aura!)."""
    px = img.load()
    w, h = img.size
    for y in range(h):
        for x in range(max(0, x_min), min(w, x_max)):
            if px[x, y][3] >= alpha_min:
                return y
    return 44


def _build_minotaur_64x128(vendor_root: Path, sources_out: List[Path], *, maulotaur: bool = False) -> Image.Image:
    """Tall horned brute (64x128): Minotaur (umber + cleaver/axe) or Maulotaur (charcoal-fiery + greatmaul)."""
    if not maulotaur:
        raw = load_wesnoth(vendor_root, "units/ogres/ogre.png", sources_out)
        raw = recolor_wesnoth_tc(raw, TC_TROLL_HIDE)
        raw = grade_rgba(raw, rgb_mul=(1.08, 0.86, 0.72), sat=1.12, bright=0.96, contrast=1.12)
        tile = place_tall_boss_proportional(
            raw,
            target_w=60,
            target_h=86,
            max_v_stretch=1.14,
            foot_margin=9,
            shadow_rx=24,
            aura_rgb=None,
        )
        head_top = _find_opaque_top_y(tile, 26, 39)
        _add_bull_horns_to_canvas(tile, 32, head_top + 7, span_x=20, horn_h=15, fiery=False)
        # Brass bull nose-ring accent on snout
        md = ImageDraw.Draw(tile)
        md.arc([30, head_top + 12, 35, head_top + 17], start=10, end=170, fill=(238, 198, 92, 255), width=1)
    else:
        raw = load_wesnoth(vendor_root, "units/trolls/warrior.png", sources_out)
        raw = recolor_wesnoth_tc(raw, TC_HELLFIRE_GOLD)
        raw = grade_rgba(raw, rgb_mul=(0.94, 0.76, 0.72), sat=0.72, bright=0.88, contrast=1.22)
        tile = place_tall_boss_proportional(
            raw,
            target_w=62,
            target_h=88,
            max_v_stretch=1.14,
            foot_margin=9,
            shadow_rx=24,
            aura_rgb=(218, 72, 24),
            aura_alpha=48,
        )
        # warrior.png head sits around x=30..44 (raised hammer is at x=8..22)
        head_top = _find_opaque_top_y(tile, 30, 44)
        _add_bull_horns_to_canvas(tile, 37, head_top + 9, span_x=19, horn_h=15, fiery=True)
        # Molten ember glow on left-raised greatmaul head
        ember = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
        ed = ImageDraw.Draw(ember)
        ed.ellipse([3, head_top - 2, 24, head_top + 24], fill=(255, 118, 28, 108))
        ember = ember.filter(ImageFilter.GaussianBlur(radius=3.5))
        tile.alpha_composite(ember, (0, 0))

    return sanitize_magenta_collisions(tile)


def _build_wyrm_64x128(vendor_root: Path, variant: str, sources_out: List[Path]) -> Image.Image:
    """
    True 64x128 towering elemental wyrms (max_v_stretch <= 1.15):
      - ice:       glacial sapphire-frost soaring wyrm (wild-wyvern.png)
      - fire:      molten crimson-gold Fire Wyrm (fire-dragon.png)
      - multihued: prismatic rainbow iridescent Greater Multi-Hued Wyrm (fire-dragon.png)
    """
    if variant == "ice":
        raw = load_wesnoth(vendor_root, "units/monsters/wyvern/wild-wyvern.png", sources_out)
        raw = recolor_wesnoth_tc(raw, TC_FROST_STEEL)
        raw = recolor_hsv_map(
            raw,
            lambda h, s, v: (0.56 + (h - 0.08) * 0.14, min(0.84, s * 0.80 + 0.16), min(1.0, v * 1.12)),
        )
        raw = grade_rgba(raw, contrast=1.12)
        tile = place_tall_boss_proportional(
            raw,
            target_w=62,
            target_h=74,
            max_v_stretch=1.14,
            foot_margin=9,
            hover_lift=18,
            shadow_rx=23,
            aura_rgb=(88, 198, 255),
            aura_alpha=50,
        )
        px = tile.load()
        for mx, my in ((14, 28), (48, 26), (24, 22), (54, 44), (12, 52)):
            px[mx, my] = (232, 252, 255, 245)
        return sanitize_magenta_collisions(tile)

    raw = load_wesnoth(vendor_root, "units/monsters/fire-dragon.png", sources_out)
    raw = recolor_wesnoth_tc(raw, TC_HELLFIRE_GOLD)

    if variant == "fire":
        raw = grade_rgba(raw, rgb_mul=(1.12, 0.90, 0.78), sat=1.16, bright=1.02, contrast=1.12)
        return place_tall_boss_proportional(
            raw,
            target_w=62,
            target_h=80,
            max_v_stretch=1.14,
            foot_margin=9,
            hover_lift=6,
            shadow_rx=25,
            aura_rgb=(236, 74, 24),
            aura_alpha=52,
        )

    # Greater Multi-Hued Wyrm: prismatic iridescent chromatic scales (ruby -> gold -> emerald -> sapphire -> violet)
    im = raw.copy()
    ipx = im.load()
    iw, ih = im.size
    for y in range(ih):
        for x in range(iw):
            r, g, b, a = ipx[x, y]
            if a == 0:
                continue
            hh, ss, vv = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
            if vv < 0.16:
                continue
            # Smooth diagonal chromatic wave across wings, spine, and tail
            wave = ((x / max(1.0, iw)) * 0.78 + (y / max(1.0, ih)) * 0.52) % 1.0
            # Map wave cleanly across jewel tones avoiding raw Wesnoth magenta
            nh = (0.02 + wave * 0.80) % 1.0
            ns = min(0.86, max(0.32, ss * 0.94 + 0.14))
            nv = min(1.0, vv * 1.06)
            nr, ng, nb = colorsys.hsv_to_rgb(nh, ns, nv)
            col = (clamp_u8(nr * 255.0), clamp_u8(ng * 255.0), clamp_u8(nb * 255.0))
            if col in WESNOTH_TC_MAGENTA:
                col = (col[0], min(255, col[1] + 2), col[2])
            ipx[x, y] = (*col, a)

    tile = place_tall_boss_proportional(
        im,
        target_w=62,
        target_h=82,
        max_v_stretch=1.14,
        foot_margin=9,
        hover_lift=8,
        shadow_rx=25,
        aura_rgb=(148, 114, 242),
        aura_alpha=50,
    )
    # Subtle prismatic sparkles
    px = tile.load()
    for mx, my, mc in (
        (16, 26, (255, 228, 124, 240)),
        (48, 22, (112, 238, 255, 240)),
        (28, 18, (148, 255, 168, 240)),
        (54, 44, (255, 138, 152, 240)),
    ):
        px[mx, my] = mc
    return sanitize_magenta_collisions(tile)


def _build_demon_major_64x128(vendor_root: Path, sources_out: List[Path]) -> Image.Image:
    """Major Demon (64x128): towering winged abyssal crimson-obsidian infernal champion."""
    raw = load_wesnoth(vendor_root, "units/drakes/fighter.png", sources_out)
    raw = recolor_wesnoth_tc(raw, TC_BOSS_CRIMSON)

    def demon_hsv(h: float, s: float, v: float):
        # Remap green drake scales -> abyssal crimson-charcoal demon hide; keep fiery gold/steel highlights
        if 0.17 <= h <= 0.48 and s > 0.14:
            return (0.985, min(0.84, s * 1.15 + 0.14), max(0.08, v * 0.84))
        return (h, min(0.95, s * 1.08), min(1.0, v * 1.02))

    raw = recolor_hsv_map(raw, demon_hsv)
    raw = grade_rgba(raw, contrast=1.16)
    tile = place_tall_boss_proportional(
        raw,
        target_w=60,
        target_h=86,
        max_v_stretch=1.14,
        foot_margin=9,
        shadow_rx=23,
        aura_rgb=(208, 34, 28),
        aura_alpha=54,
    )
    # drakes/fighter.png head sits at x=25..40 (tall wingtip is at x=12..18)
    head_top = _find_opaque_top_y(tile, 26, 40)
    _add_bull_horns_to_canvas(tile, 34, head_top + 6, span_x=17, horn_h=14, fiery=True)
    return sanitize_magenta_collisions(tile)


def _build_bone_giant_64x128(vendor_root: Path, sources_out: List[Path]) -> Image.Image:
    """Bone Giant (64x128): towering bleached ivory-bone ossuary giant with curved bone shoulder tusks & necrotic aura."""
    raw = load_wesnoth(vendor_root, "units/undead-skeletal/draug.png", sources_out)
    raw = recolor_wesnoth_tc(raw, TC_BONE_OCHRE)
    # Bleach armor/steel into eerie ossuary ivory-bone + dark crypt crevices
    raw = grade_rgba(raw, rgb_mul=(1.10, 1.08, 0.96), sat=0.38, bright=1.10, contrast=1.22)
    tile = place_tall_boss_proportional(
        raw,
        target_w=60,
        target_h=88,
        max_v_stretch=1.14,
        foot_margin=9,
        shadow_rx=23,
        aura_rgb=(64, 198, 146),
        aura_alpha=48,
    )
    # Curved jagged ossuary bone tusks sweeping outward from pauldrons (anatomically integrated!)
    head_top = _find_opaque_top_y(tile, 25, 39)
    tusks = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
    tpx = tusks.load()
    for side in (-1, 1):
        pts = [
            (32 + side * 12, head_top + 17),
            (32 + side * 20, head_top + 11),
            (32 + side * 24, head_top + 2),
        ]
        curve = sample_catmull_rom(pts, steps=14)
        n = len(curve)
        for idx, (tx, ty) in enumerate(curve):
            t = idx / max(1, n - 1)
            rad = max(0.7, 2.5 * (1.0 - 0.72 * t))
            col = lerp_rgb((152, 144, 124), (242, 236, 212), t)
            for dy in range(-3, 4):
                for dx in range(-3, 4):
                    if math.hypot(dx, dy) <= rad:
                        ix, iy = int(round(tx + dx)), int(round(ty + dy))
                        if 0 <= ix < 64 and 0 <= iy < 128:
                            tpx[ix, iy] = (*col, 255)
    tusks = apply_tinted_outline(tusks, outline_dark=(26, 22, 20), outline_alpha=248)
    tile.alpha_composite(tusks, (0, 0))

    # Eerie glowing necrotic emerald eye-sockets inside skull helm
    px = tile.load()
    for ex, ey in ((31, head_top + 10), (35, head_top + 10)):
        px[ex, ey] = (102, 255, 174, 255)
    return sanitize_magenta_collisions(tile)


# ---------------------------------------------------------------------------
# Public Module Contract
# ---------------------------------------------------------------------------

def get_tall_npc_aliases() -> List[Tuple[str, str]]:
    """
    Ordered (lua_pattern, target_rel_path) aliases for tall bosses/elites,
    amorphous oozes, dense multi-variant swarms, and unarmed trolls.
    More specific patterns strictly precede broader fallbacks.
    """
    return [
        # Tall Bosses & Elites (64x128)
        ("^npc/.*forest_troll_hedge_wizard", "npc/giant_troll_forest_troll_hedge_wizard.png"),
        ("^npc/.*hedge_wizard", "npc/giant_troll_forest_troll_hedge_wizard.png"),
        ("^npc/.*prox", "npc/giant_troll_prox_the_mighty.png"),
        ("^npc/.*shax", "npc/giant_troll_shax_the_slimy.png"),
        ("^npc/.*bill", "npc/troll_bill.png"),
        ("^npc/.*the_master", "npc/undead_skeleton_the_master.png"),
        ("^npc/.*archlich", "npc/undead_lich_archlich.png"),
        ("^npc/.*ancient_lich", "npc/undead_lich_ancient_lich.png"),
        ("^npc/.*lich", "npc/undead_lich_lich.png"),
        ("^npc/.*temporal.*stalker", "npc/horror_temporal_temporal_stalker.png"),
        ("^npc/.*maulotaur", "npc/giant_minotaur_maulotaur.png"),
        ("^npc/.*minotaur", "npc/giant_minotaur_minotaur.png"),
        ("^npc/.*multi_hued_wyrm", "npc/dragon_multihued_greater_multi_hued_wyrm.png"),
        ("^npc/.*multihued", "npc/dragon_multihued_greater_multi_hued_wyrm.png"),
        ("^npc/.*fire_wyrm", "npc/dragon_fire_fire_wyrm.png"),
        ("^npc/.*dragon_fire", "npc/dragon_fire_fire_wyrm.png"),
        ("^npc/.*dragon_cold", "npc/dragon_cold_ice_wyrm.png"),
        ("^npc/.*dragon_ice", "npc/dragon_cold_ice_wyrm.png"),
        ("^npc/.*ice_wyrm", "npc/dragon_cold_ice_wyrm.png"),
        ("^npc/.*demon_major", "npc/demon_major_default.png"),
        ("^npc/.*bone_giant", "npc/undead_bone_giant.png"),

        # Multi-variant Swarms (64x64)
        ("^npc/.*blood_swarm", "npc/blood_swarm.png"),
        ("^npc/.*hornet", "npc/hornet_swarm.png"),
        ("^npc/.*hummerhorn", "npc/hummerhorn.png"),
        ("^npc/.*midge", "npc/midge_swarm.png"),
        ("^npc/.*swarm", "npc/bee_swarm.png"),

        # Amorphous Translucent Oozes (64x64)
        ("^npc/.*ooze.*crimson", "npc/vermin_oozes_crimson_ooze.png"),
        ("^npc/.*ooze.*red", "npc/vermin_oozes_crimson_ooze.png"),
        ("^npc/.*ooze.*blue", "npc/vermin_oozes_blue_ooze.png"),
        ("^npc/.*ooze.*white", "npc/vermin_oozes_white_ooze.png"),
        ("^npc/.*ooze.*clear", "npc/vermin_oozes_white_ooze.png"),
        ("^npc/.*ooze.*yellow", "npc/vermin_oozes_yellow_ooze.png"),
        ("^npc/.*ooze", "npc/vermin_oozes_green_ooze.png"),
    ]


def build_all(save_asset_png: Callable, vendor_root: Path = DEFAULT_VENDOR_ROOT) -> Dict[str, Image.Image]:
    """
    Build and save every creature, ooze, jelly, swarm, worm mass, poison ivy, and
    proportional 64x128 tall boss sprite via the caller-supplied `save_asset_png`.
    Returns a dict of generated PIL images keyed by both canonical `rel_out` paths
    and convenient short preview keys.
    """
    vendor_root = Path(vendor_root)
    out: Dict[str, Image.Image] = {}

    def record(
        rel_out: str,
        img: Image.Image,
        *,
        origin: str,
        sources: Sequence[Path] = (),
        modifications: str = "",
        short_key: Optional[str] = None,
    ) -> Image.Image:
        assert_zero_raw_magenta(img, rel_out)
        save_asset_png(
            img,
            rel_out,
            category="npc",
            origin=origin,
            sources=sources,
            modifications=modifications,
        )
        out[rel_out] = img
        if short_key:
            out[short_key] = img
        return img

    # ------------------------------------------------------------------
    # 1. Issue #2 — Upright Bipedal Unarmed Regular Trolls (64x64)
    #    Uses upright bare-handed Wesnoth shaman.png with jewelry stripped
    #    (NO club/hammer, NO quadruped crawling posture!)
    # ------------------------------------------------------------------
    s_tf: List[Path] = []
    record(
        "npc/troll_f.png",
        _build_unarmed_troll(
            vendor_root, "units/trolls/shaman.png", TC_TROLL_HIDE,
            {"rgb_mul": (0.76, 1.16, 0.72), "sat": 1.32, "bright": 1.02, "contrast": 1.10},
            target_w=52, target_h=58, shadow_rx=20, strip_bling=True, sources_out=s_tf,
        ),
        origin="derived_vendor", sources=s_tf, short_key="troll_f",
        modifications="Upright bipedal unarmed Forest Troll (bare-handed Wesnoth troll, mossy forest-green hide, zero club)",
    )

    s_tm: List[Path] = []
    record(
        "npc/troll_m.png",
        _build_unarmed_troll(
            vendor_root, "units/trolls/shaman.png", TC_SWAMP_OCHRE,
            {"rgb_mul": (1.18, 0.94, 0.66), "sat": 1.24, "bright": 1.00, "contrast": 1.12},
            target_w=54, target_h=58, shadow_rx=21, strip_bling=True, sources_out=s_tm,
        ),
        origin="derived_vendor", sources=s_tm, short_key="troll_m",
        modifications="Upright bipedal unarmed Mountain/Marsh Troll (bare-handed Wesnoth troll, earthy umber-ochre hide)",
    )

    s_ts: List[Path] = []
    record(
        "npc/troll_s.png",
        _build_unarmed_troll(
            vendor_root, "units/trolls/shaman.png", TC_TARNISHED_IRON,
            {"rgb_mul": (0.92, 0.96, 1.04), "sat": 0.24, "bright": 1.04, "contrast": 1.24},
            target_w=54, target_h=58, shadow_rx=21, strip_bling=True, sources_out=s_ts,
        ),
        origin="derived_vendor", sources=s_ts, short_key="troll_s",
        modifications="Upright bipedal unarmed Stone Troll (bare-handed Wesnoth troll, granite slate-grey rocky skin)",
    )

    s_tc: List[Path] = []
    record(
        "npc/troll_c.png",
        _build_unarmed_troll(
            vendor_root, "units/trolls/lobber.png", TC_FROST_STEEL,
            {"rgb_mul": (0.82, 0.92, 1.14), "sat": 0.82, "bright": 1.00, "contrast": 1.12},
            target_w=52, target_h=58, shadow_rx=19, sources_out=s_tc,
        ),
        origin="derived_vendor", sources=s_tc, short_key="troll_c",
        modifications="Upright Cave Troll (bluish-slate boulder-toting Wesnoth lobber.png, no club/hammer)",
    )

    s_tmt: List[Path] = []
    record(
        "npc/troll_mt.png",
        _build_unarmed_troll(
            vendor_root, "units/trolls/shaman.png", TC_CHRONO_CYAN,
            {"rgb_mul": (0.78, 0.92, 1.18), "sat": 0.95, "bright": 0.98, "contrast": 1.18},
            target_w=54, target_h=58, shadow_rx=21, electric_fists=True, strip_bling=True, sources_out=s_tmt,
        ),
        origin="derived_vendor", sources=s_tmt, short_key="troll_mt",
        modifications="Upright Mountain Troll Thunderer (bare-handed storm-slate troll + crackling cyan-white electric fist arcs)",
    )

    # ------------------------------------------------------------------
    # 1b. Generously Scaled & Centered Rodents / Small Vermin (64x64)
    #     Fixes tiny rats/mice/ants shrunk into the bottom corner!
    # ------------------------------------------------------------------
    rodent_specs = [
        ("npc/vermin_rat.png",                      "units/monsters/giant-rat.png", TC_TARNISHED_IRON, {"sat": 1.04, "bright": 1.04, "contrast": 1.10}, 58, 44, 12, 20, "Giant Rat (generously scaled & centered)"),
        ("npc/rodent_brown_rat.png",                "units/monsters/giant-rat.png", TC_TROLL_HIDE,     {"rgb_mul": (1.16, 0.94, 0.76), "sat": 1.16, "bright": 1.04, "contrast": 1.10}, 58, 44, 12, 20, "Giant Brown Rat (generously scaled & centered)"),
        ("npc/rodent_green_rat.png",                "units/monsters/giant-rat.png", TC_DARK_EMERALD,   {"rgb_mul": (0.82, 1.18, 0.78), "sat": 1.24, "bright": 1.04, "contrast": 1.10}, 58, 44, 12, 20, "Diseased Green Rat (generously scaled & centered)"),
        ("npc/vermin_rodent_giant_brown_mouse.png", "units/monsters/giant-rat.png", TC_TROLL_HIDE,     {"rgb_mul": (1.18, 0.96, 0.74), "sat": 1.18, "bright": 1.08, "contrast": 1.10}, 54, 42, 13, 19, "Giant Brown Mouse (generously scaled & centered)"),
        ("npc/vermin_rodent_giant_grey_mouse.png",  "units/monsters/giant-rat.png", TC_TARNISHED_IRON, {"rgb_mul": (0.96, 0.98, 1.04), "sat": 0.35, "bright": 1.08, "contrast": 1.12}, 54, 42, 13, 19, "Giant Grey Mouse (generously scaled & centered)"),
        ("npc/vermin_rodent_giant_white_mouse.png", "units/monsters/giant-rat.png", TC_FROST_STEEL,    {"rgb_mul": (1.20, 1.20, 1.24), "sat": 0.18, "bright": 1.28, "contrast": 1.14}, 54, 42, 13, 19, "Giant White Mouse (generously scaled & centered)"),
        ("npc/vermin_rodent_giant_grey_rat.png",    "units/monsters/giant-rat.png", TC_TARNISHED_IRON, {"rgb_mul": (0.94, 0.96, 1.02), "sat": 0.40, "bright": 1.04, "contrast": 1.12}, 58, 44, 12, 20, "Giant Grey Rat (generously scaled & centered)"),
        ("npc/vermin_rodent_giant_white_rat.png",   "units/monsters/giant-rat.png", TC_FROST_STEEL,    {"rgb_mul": (1.18, 1.18, 1.22), "sat": 0.20, "bright": 1.26, "contrast": 1.14}, 58, 44, 12, 20, "Giant White Rat (generously scaled & centered)"),
        ("npc/brown_ant.png",                       "units/monsters/ant/ant.png",   TC_TROLL_HIDE,     {"rgb_mul": (1.08, 0.94, 0.84), "sat": 1.10, "bright": 1.06, "contrast": 1.10}, 56, 46, 11, 20, "Giant Brown Ant (generously scaled & centered)"),
        ("npc/vermin_rotting_worm.png",             "units/monsters/ant/ant.png",   TC_SWAMP_OCHRE,    {"rgb_mul": (0.86, 1.12, 0.72), "sat": 1.12, "bright": 1.04, "contrast": 1.12}, 54, 44, 12, 19, "Rotting Vermin (generously scaled & centered)"),
    ]
    for r_out, r_wes, r_tc, r_grade, rw, rh, rfoot, rsx, rdesc in rodent_specs:
        r_srcs: List[Path] = []
        r_raw = load_wesnoth(vendor_root, r_wes, r_srcs)
        r_raw = recolor_wesnoth_tc(r_raw, r_tc)
        r_raw = strip_wesnoth_ground_shadow(r_raw)
        r_raw = grade_rgba(r_raw, **r_grade)
        r_spr = crisp_scale_to_box(r_raw, rw, rh, allow_upscale=True, max_aspect_adjust=1.08)
        r_spr = _ph.apply_w2_harmony(r_spr, luma_lift=0.02, sat_mul=1.06)
        r_fg = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        rfy = 64 - rfoot
        r_fg.paste(r_spr, (32 - r_spr.width // 2, max(2, rfy - r_spr.height)))
        r_fg = _ph.apply_tinted_outline_hard(r_fg, outline_rgb=(18, 15, 28), outline_alpha=230)
        r_canv = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        _ph.paste_crisp_pixel_shadow(r_canv, 32, min(62, rfy - 1), rsx, max(5, int(rsx * 0.34)))
        r_canv.alpha_composite(r_fg, (0, 0))
        record(r_out, r_canv, origin="derived_vendor", sources=r_srcs,
               short_key=("brown_mouse" if "brown_mouse" in r_out else None), modifications=rdesc)

    # ------------------------------------------------------------------
    # 2. Issue #4 — Native 64x64 Asymmetric Contour-Nudge + Sel-Out Oozes & Jellies
    # ------------------------------------------------------------------
    for idx, (ckey, fname) in enumerate((
        ("green",   "npc/vermin_oozes_green_ooze.png"),
        ("blue",    "npc/vermin_oozes_blue_ooze.png"),
        ("white",   "npc/vermin_oozes_white_ooze.png"),
        ("yellow",  "npc/vermin_oozes_yellow_ooze.png"),
        ("crimson", "npc/vermin_oozes_crimson_ooze.png"),
    )):
        record(
            fname,
            _ph.build_ooze_native64(ckey, seed_offset=idx),
            origin="original_e21_1to1",
            short_key=f"ooze_{ckey}",
            modifications=f"Native 64x64 contour-nudge + Sel-Out asymmetric bubbling {ckey} ooze puddle (zero blur, crisp pixel shadow)",
        )

    for idx, (ckey, fname) in enumerate((
        ("green",    "npc/jelly-green.png"),
        ("red",      "npc/jelly-red.png"),
        ("white",    "npc/jelly-white.png"),
        ("blue",     "npc/jelly-blue.png"),
        ("yellow",   "npc/jelly-yellow.png"),
        ("darkgrey", "npc/jelly-darkgrey.png"),
    )):
        record(
            fname,
            _ph.build_jelly_native64(ckey, seed_offset=idx),
            origin="original_e21_1to1",
            short_key=f"jelly_{ckey}",
            modifications=f"Native 64x64 contour-nudge + Sel-Out asymmetric organic {ckey} jelly dome (creeping skirt, nucleus & crisp bubbles)",
        )

    # ------------------------------------------------------------------
    # 2b. Native 64x64 Menacing Hooded Spectral Undead (Banshee / Dread / Dreadmaster)
    # ------------------------------------------------------------------
    for variant, fname, desc in (
        ("banshee",     "npc/banshee.png",     "Native 64x64 contour-nudge + Sel-Out icy-teal hooded wailing Banshee with spectral claws"),
        ("dread",       "npc/dread.png",       "Native 64x64 contour-nudge + Sel-Out violet-indigo shrouded Dread wraith with jagged hood"),
        ("dreadmaster", "npc/dreadmaster.png", "Native 64x64 contour-nudge + Sel-Out crimson crowned Dreadmaster with horned shadow crown"),
    ):
        record(
            fname,
            _ph.build_spectral_native64(variant),
            origin="original_e21_1to1",
            short_key=variant,
            modifications=desc,
        )

    # ------------------------------------------------------------------
    # 3. Issue #5 — Hard-Alpha Dense Multi-Variant Swarms + Contour-Nudge Worm Masses
    # ------------------------------------------------------------------
    for kind, fname, skey, desc in (
        ("bee",        "npc/bee_swarm.png",    "bee_swarm",    "Crisp hard-alpha 7-bee swirling 1:1 swarm with gold/black stripes & crisp pixel shadow"),
        ("hornet",     "npc/hornet_swarm.png", "hornet_swarm", "Crisp hard-alpha 6-hornet fierce 1:1 swarm with orange-crimson stripes & crisp pixel shadow"),
        ("midge",      "npc/midge_swarm.png",  "midge_swarm",  "Crisp hard-alpha 10-midge dark-charcoal & blood-red buzzing cloud"),
        ("blood",      "npc/blood_swarm.png",  "blood_swarm",  "Crisp hard-alpha 8-fly crimson-black biting blood swarm"),
        ("hummerhorn", "npc/hummerhorn.png",   "hummerhorn",   "Crisp hard-alpha 6-hornet arcane violet-gold hummerhorn swarm"),
    ):
        record(
            fname,
            _ph.harden_and_clean_swarm(build_swarm_dense(kind)),
            origin="original_e21_1to1",
            short_key=skey,
            modifications=desc,
        )

    record(
        "npc/vermin_worms_green_worm_mass.png",
        _ph.build_worm_mass_native64("green"),
        origin="original_e21_1to1",
        short_key="worm_mass",
        modifications="Native 64x64 contour-nudge + Sel-Out green coiled worm mass with glistening segmented ridges",
    )
    record(
        "npc/vermin_worms_white_worm_mass.png",
        _ph.build_worm_mass_native64("white"),
        origin="original_e21_1to1",
        short_key="worm_mass_white",
        modifications="Native 64x64 contour-nudge + Sel-Out pale white coiled worm mass with glistening segmented ridges",
    )

    # ------------------------------------------------------------------
    # 4. Issue #6 — Native 64x64 Asymmetrical Thorny Poison Ivy (ZERO Berries!)
    # ------------------------------------------------------------------
    record(
        "npc/immovable_plants_poison_ivy.png",
        _ph.build_poison_ivy_native64(),
        origin="original_e21_1to1",
        short_key="poison_ivy",
        modifications="Native 64x64 contour-nudge + Sel-Out asymmetrical thorny poison ivy vines, serrated leaves & venom drops",
    )

    # ------------------------------------------------------------------
    # 5. Issue #13 — Dedicated True 64x128 Proportional Tall Bosses & Elites
    #    (strictly max_v_stretch <= 1.15, ZERO static baked boss rings!)
    # ------------------------------------------------------------------
    s_hw: List[Path] = []
    record(
        "npc/giant_troll_forest_troll_hedge_wizard.png",
        _build_hedge_wizard_64x128(vendor_root, s_hw),
        origin="derived_vendor", sources=s_hw, short_key="hedge_wizard",
        modifications="True 64x128 proportional Forest Troll Hedge-Wizard (Wesnoth shaman.png + mystic gnarled emerald-violet staff & arcane aura)",
    )

    # Liches (64x128)
    s_lich: List[Path] = []
    raw_lich = recolor_wesnoth_tc(load_wesnoth(vendor_root, "units/undead-necromancers/lich.png", s_lich), TC_SHADE_VIOLET)
    raw_lich = grade_rgba(raw_lich, sat=1.08, bright=1.04, contrast=1.08)
    record(
        "npc/undead_lich_lich.png",
        place_tall_boss_proportional(raw_lich, target_w=58, target_h=98, max_v_stretch=1.12, aura_rgb=(122, 62, 188), aura_alpha=44),
        origin="derived_vendor", sources=s_lich, short_key="lich",
        modifications="True 64x128 proportional Lich (Wesnoth lich.png, violet necrotic aura, max_v_stretch=1.12)",
    )

    s_alich: List[Path] = []
    raw_alich = recolor_wesnoth_tc(load_wesnoth(vendor_root, "units/undead-necromancers/ancient-lich.png", s_alich), TC_SHADE_VIOLET)
    raw_alich = grade_rgba(raw_alich, rgb_mul=(1.02, 0.96, 1.10), sat=1.12, bright=1.04, contrast=1.10)
    record(
        "npc/undead_lich_ancient_lich.png",
        place_tall_boss_proportional(raw_alich, target_w=60, target_h=96, max_v_stretch=1.14, aura_rgb=(138, 48, 206), aura_alpha=48),
        origin="derived_vendor", sources=s_alich, short_key="ancient_lich",
        modifications="True 64x128 proportional Ancient Lich (Wesnoth ancient-lich.png, royal amethyst aura, max_v_stretch=1.14)",
    )

    s_arch: List[Path] = []
    record(
        "npc/undead_lich_archlich.png",
        _build_archlich_64x128(vendor_root, s_arch),
        origin="derived_vendor", sources=s_arch, short_key="archlich",
        modifications="True 64x128 proportional Archlich (eldritch obsidian-azure & antique-gold ancient-lich.png + spectral cyan aura)",
    )

    # Temporal Stalker (64x128)
    s_tslk: List[Path] = []
    record(
        "npc/horror_temporal_temporal_stalker.png",
        _build_temporal_stalker_64x128(vendor_root, s_tslk),
        origin="derived_vendor", sources=s_tslk, short_key="temporal_stalker",
        modifications="True 64x128 proportional Temporal Stalker (cosmic cyan-indigo nightgaunt.png + hovering chrono-rift wisps)",
    )

    # Minotaur & Maulotaur (64x128)
    s_min: List[Path] = []
    record(
        "npc/giant_minotaur_minotaur.png",
        _build_minotaur_64x128(vendor_root, s_min, maulotaur=False),
        origin="derived_vendor", sources=s_min, short_key="minotaur",
        modifications="True 64x128 proportional Minotaur (horned umber brute from ogre.png + hand-drawn curved ivory bull horns)",
    )

    s_maul: List[Path] = []
    record(
        "npc/giant_minotaur_maulotaur.png",
        _build_minotaur_64x128(vendor_root, s_maul, maulotaur=True),
        origin="derived_vendor", sources=s_maul, short_key="maulotaur",
        modifications="True 64x128 proportional Maulotaur (fiery horned dark-slate hammer brute from warrior.png + ember maul glow)",
    )

    # Elemental Wyrms (64x128)
    s_iwyrm: List[Path] = []
    record(
        "npc/dragon_cold_ice_wyrm.png",
        _build_wyrm_64x128(vendor_root, "ice", s_iwyrm),
        origin="derived_vendor", sources=s_iwyrm, short_key="ice_wyrm",
        modifications="True 64x128 proportional Ice Wyrm (glacial sapphire wild-wyvern.png, soaring hover + frost glints)",
    )

    s_fwyrm: List[Path] = []
    record(
        "npc/dragon_fire_fire_wyrm.png",
        _build_wyrm_64x128(vendor_root, "fire", s_fwyrm),
        origin="derived_vendor", sources=s_fwyrm, short_key="fire_wyrm",
        modifications="True 64x128 proportional Fire Wyrm (Wesnoth fire-dragon.png, molten crimson-gold + ember aura)",
    )

    s_mwyrm: List[Path] = []
    record(
        "npc/dragon_multihued_greater_multi_hued_wyrm.png",
        _build_wyrm_64x128(vendor_root, "multihued", s_mwyrm),
        origin="derived_vendor", sources=s_mwyrm, short_key="multihued_wyrm",
        modifications="True 64x128 proportional Greater Multi-Hued Wyrm (iridescent chromatic fire-dragon.png + prismatic aura)",
    )

    # Major Demon & Bone Giant (64x128)
    s_dem: List[Path] = []
    record(
        "npc/demon_major_default.png",
        _build_demon_major_64x128(vendor_root, s_dem),
        origin="derived_vendor", sources=s_dem, short_key="demon_major",
        modifications="True 64x128 proportional Major Demon (abyssal winged obsidian-crimson drake/fighter.png + curved demon horns & hellfire aura)",
    )

    s_bg: List[Path] = []
    bg_img = _build_bone_giant_64x128(vendor_root, s_bg)
    record(
        "npc/undead_bone_giant.png",
        bg_img,
        origin="derived_vendor", sources=s_bg, short_key="bone_giant",
        modifications="True 64x128 proportional Bone Giant (bleached ossuary draug.png + bone shoulder spikes & necrotic aura)",
    )
    record(
        "npc/undead_giant_bone_giant.png",
        bg_img,
        origin="derived_vendor", sources=s_bg,
        modifications="True 64x128 proportional Bone Giant canonical bone-giant.lua path (bleached ossuary draug.png + bone spikes)",
    )

    # Compatible Towering Bosses (strictly max_v_stretch <= 1.15, armed clubs/hammers ONLY on bosses!)
    s_prox: List[Path] = []
    raw_prox = recolor_wesnoth_tc(load_wesnoth(vendor_root, "units/trolls/great-troll.png", s_prox), TC_BOSS_CRIMSON)
    raw_prox = grade_rgba(raw_prox, rgb_mul=(1.06, 0.92, 0.94), sat=1.08, bright=1.02)
    record(
        "npc/giant_troll_prox_the_mighty.png",
        place_tall_boss_proportional(raw_prox, target_w=62, target_h=94, max_v_stretch=1.14, aura_rgb=(176, 36, 48), aura_alpha=42),
        origin="derived_vendor", sources=s_prox, short_key="prox",
        modifications="True 64x128 proportional armed Boss Prox the Mighty (great-troll.png w/ warhammer, max_v_stretch=1.14, zero baked ring)",
    )

    s_shax: List[Path] = []
    raw_shax = recolor_wesnoth_tc(load_wesnoth(vendor_root, "units/trolls/shaman.png", s_shax), TC_DARK_EMERALD)
    raw_shax = grade_rgba(raw_shax, rgb_mul=(0.76, 1.14, 1.04), sat=1.18, bright=1.02)
    record(
        "npc/giant_troll_shax_the_slimy.png",
        place_tall_boss_proportional(raw_shax, target_w=60, target_h=98, max_v_stretch=1.14, aura_rgb=(44, 152, 86), aura_alpha=44),
        origin="derived_vendor", sources=s_shax, short_key="shax",
        modifications="True 64x128 proportional Boss Shax the Slimy (shaman.png, max_v_stretch=1.14, zero baked ring)",
    )

    s_bill: List[Path] = []
    raw_bill = recolor_wesnoth_tc(load_wesnoth(vendor_root, "units/trolls/warrior.png", s_bill), TC_BOSS_CRIMSON)
    raw_bill = grade_rgba(raw_bill, rgb_mul=(1.04, 0.98, 0.90), sat=0.92, bright=1.04)
    record(
        "npc/troll_bill.png",
        place_tall_boss_proportional(raw_bill, target_w=62, target_h=92, max_v_stretch=1.14, aura_rgb=(188, 92, 42), aura_alpha=42),
        origin="derived_vendor", sources=s_bill, short_key="bill",
        modifications="True 64x128 proportional armed Boss Bill the Stone Troll (warrior.png w/ hammer, max_v_stretch=1.14, zero baked ring)",
    )

    s_mstr: List[Path] = []
    raw_mstr = recolor_wesnoth_tc(load_wesnoth(vendor_root, "units/undead-necromancers/ancient-lich.png", s_mstr), TC_MASTER_BLOOD)
    raw_mstr = grade_rgba(raw_mstr, sat=1.10, bright=1.04)
    record(
        "npc/undead_skeleton_the_master.png",
        place_tall_boss_proportional(raw_mstr, target_w=60, target_h=96, max_v_stretch=1.14, aura_rgb=(162, 24, 48), aura_alpha=48),
        origin="derived_vendor", sources=s_mstr, short_key="the_master_tall",
        modifications="True 64x128 proportional Boss The Master (ancient-lich.png, crimson blood-robe, max_v_stretch=1.14, zero baked ring)",
    )

    return out


# ---------------------------------------------------------------------------
# Standalone QA Preview Renderer (--preview -> qa/qa_mod_creatures.png)
# ---------------------------------------------------------------------------

def _load_preview_bg(name: str, fallback_rgb: Tuple[int, int, int]) -> Image.Image:
    p = DEFAULT_OPEN_ART_ROOT / name
    if p.is_file():
        return Image.open(p).convert("RGBA")
    return Image.new("RGBA", (64, 64), (*fallback_rgb, 255))


def render_preview_sheet(vendor_root: Path = DEFAULT_VENDOR_ROOT, qa_path: Path = QA_PREVIEW_PATH) -> Path:
    captured: Dict[str, Image.Image] = {}

    def dry_save(img, rel_out, **kwargs):
        captured[rel_out] = img.convert("RGBA")
        return Path(rel_out)

    built = build_all(dry_save, vendor_root)

    grass = _load_preview_bg("terrain/grass.png", (62, 96, 38))
    stone = _load_preview_bg("terrain/floor_tile.png", (52, 54, 64))
    hero = _load_preview_bg("player/cornac_male.png", (48, 86, 168))

    W, H = 1480, 980
    sheet = Image.new("RGBA", (W, H), (20, 22, 28, 255))
    d = ImageDraw.Draw(sheet)
    try:
        font_hdr = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 16)
        font_sub = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 12)
        font_lbl = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 10)
    except Exception:
        font_hdr = font_sub = font_lbl = ImageFont.load_default()

    d.rectangle([0, 0, W, 38], fill=(12, 14, 20, 255))
    d.text(
        (16, 10),
        "Subagent C QA — Issues #2 (Unarmed Trolls), #4 (Oozes vs Jellies), #5 (Dense Swarms + Worms), #6 (Thorny Ivy), #13 (True 64x128 Tall Bosses)",
        fill=(248, 226, 152, 255),
        font=font_hdr,
    )

    def draw_row_64(title: str, y0: int, items: List[Tuple[str, Image.Image, Image.Image]], step_x: int = 84) -> None:
        d.text((16, y0), title, fill=(176, 208, 246, 255), font=font_sub)
        x = 16
        for lbl, spr, bg in items:
            cell = bg.copy()
            cell.alpha_composite(spr, (0, 0))
            d.rectangle([x - 1, y0 + 21, x + 64, y0 + 86], outline=(84, 94, 114, 255), width=1)
            sheet.alpha_composite(cell, (x, y0 + 22))
            d.text((x, y0 + 89), lbl, fill=(228, 232, 240, 255), font=font_lbl)
            x += step_x

    # Row 1: Issue #2 Unarmed Trolls (on Grass & Stone) + Issue #6 Menacing Poison Ivy (Grass + Stone)
    draw_row_64(
        "1. ISSUE #2 UNARMED REGULAR TROLLS (whelp/lobber, ZERO clubs!) + ISSUE #6 MENACING THORNY POISON IVY (ZERO berries!):",
        50,
        [
            ("troll_f",     built["troll_f"],    grass),
            ("troll_f stn", built["troll_f"],    stone),
            ("troll_m",     built["troll_m"],    grass),
            ("troll_s",     built["troll_s"],    stone),
            ("troll_c",     built["troll_c"],    stone),
            ("troll_mt",    built["troll_mt"],   stone),
            ("troll_mt grs",built["troll_mt"],   grass),
            ("ivy (grass)", built["poison_ivy"], grass),
            ("ivy (stone)", built["poison_ivy"], stone),
            ("worm_grn",    built["worm_mass"],  grass),
            ("worm_grn st", built["worm_mass"],  stone),
            ("worm_wht",    built["worm_mass_white"], stone),
        ],
        step_x=96,
    )

    # Row 2: Issue #4 Amorphous Oozes (5) vs Plump Translucent Jellies (6) — ZERO Humanoid Features!
    draw_row_64(
        "2. ISSUE #4 AMORPHOUS BUBBLING OOZES (5, flat sprawling puddles) vs PLUMP TRANSLUCENT JELLIES (6, tall domes) — ZERO face/limbs!:",
        172,
        [
            ("ooze_grn",    built["ooze_green"],     grass),
            ("ooze_blu",    built["ooze_blue"],      stone),
            ("ooze_wht",    built["ooze_white"],     stone),
            ("ooze_yel",    built["ooze_yellow"],    grass),
            ("ooze_crm",    built["ooze_crimson"],   stone),
            ("jelly_grn",   built["jelly_green"],    grass),
            ("jelly_red",   built["jelly_red"],      grass),
            ("jelly_wht",   built["jelly_white"],    stone),
            ("jelly_blu",   built["jelly_blue"],     stone),
            ("jelly_yel",   built["jelly_yellow"],   grass),
            ("jelly_blk",   built["jelly_darkgrey"], stone),
        ],
        step_x=96,
    )

    # Row 3: Issue #5 Dense Multi-Variant Swarms on BOTH Grass AND Dungeon Stone!
    draw_row_64(
        "3. ISSUE #5 DENSE MULTI-VARIANT SWARMS (Bee 7x, Hornet 6x, Midge 10x, Blood 8x, Hummerhorn 6x) on Grass AND Cobblestone:",
        294,
        [
            ("bee (grs)",   built["bee_swarm"],    grass),
            ("bee (stn)",   built["bee_swarm"],    stone),
            ("hornet (grs)",built["hornet_swarm"], grass),
            ("hornet (stn)",built["hornet_swarm"], stone),
            ("midge (grs)", built["midge_swarm"],  grass),
            ("midge (stn)", built["midge_swarm"],  stone),
            ("blood (grs)", built["blood_swarm"],  grass),
            ("blood (stn)", built["blood_swarm"],  stone),
            ("hummr (grs)", built["hummerhorn"],   grass),
            ("hummr (stn)", built["hummerhorn"],   stone),
        ],
        step_x=96,
    )

    # Row 4 & Row 5: Issue #13 True 64x128 Proportional Tall Bosses & Elites next to 64x64 Hero!
    def draw_row_128(title: str, y0: int, items: List[Tuple[str, Image.Image, Image.Image]], step_x: int = 92) -> None:
        d.text((16, y0), title, fill=(176, 208, 246, 255), font=font_sub)
        x = 16
        for lbl, spr, bg in items:
            col_bg = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
            col_bg.alpha_composite(bg, (0, 0))
            col_bg.alpha_composite(bg, (0, 64))
            bd = ImageDraw.Draw(col_bg)
            bd.line([(0, 64), (63, 64)], fill=(255, 255, 255, 58), width=1)
            if spr.height == 64:
                col_bg.alpha_composite(spr, (0, 64))
            else:
                col_bg.alpha_composite(spr, (0, 0))
            d.rectangle([x - 1, y0 + 21, x + 64, y0 + 150], outline=(96, 108, 132, 255), width=1)
            sheet.alpha_composite(col_bg, (x, y0 + 22))
            d.text((x, y0 + 154), lbl, fill=(230, 234, 242, 255), font=font_lbl)
            x += step_x

    draw_row_128(
        "4. ISSUE #13 TRUE 64x128 PROPORTIONAL TALL BOSSES & ELITES (Part A — Hedge-Wizard, Liches, Temporal Stalker, Minotaurs vs 64x64 Hero):",
        424,
        [
            ("hero 64x64",   hero,                      grass),
            ("HedgeWiz",     built["hedge_wizard"],     grass),
            ("Lich",         built["lich"],             stone),
            ("AncLich",      built["ancient_lich"],     stone),
            ("Archlich",     built["archlich"],         stone),
            ("TempStalk",    built["temporal_stalker"], stone),
            ("Minotaur",     built["minotaur"],         stone),
            ("Maulotaur",    built["maulotaur"],        stone),
        ],
        step_x=96,
    )

    draw_row_128(
        "5. ISSUE #13 TRUE 64x128 PROPORTIONAL TALL BOSSES & ELITES (Part B — Wyrms, Major Demon, Bone Giant + Compatible Armed Bosses Prox/Shax/Bill/Master):",
        616,
        [
            ("hero 64x64",   hero,                    stone),
            ("Ice Wyrm",     built["ice_wyrm"],       stone),
            ("Fire Wyrm",    built["fire_wyrm"],      stone),
            ("MultiWyrm",    built["multihued_wyrm"], stone),
            ("MajDemon",     built["demon_major"],    stone),
            ("BoneGiant",    built["bone_giant"],     stone),
            ("Prox (arm)",   built["prox"],           grass),
            ("Shax",         built["shax"],           grass),
            ("Bill (arm)",   built["bill"],           grass),
            ("Master",       built["the_master_tall"],stone),
        ],
        step_x=96,
    )

    # Footer summary stats
    d.rectangle([0, H - 36, W, H], fill=(12, 14, 20, 255))
    d.text(
        (16, H - 25),
        f"Total assets built: {len(captured)} | Zero raw Wesnoth TC magenta verified | Zero static baked boss rings | All tall sprites max_v_stretch <= 1.15 | Aliases: {len(get_tall_npc_aliases())}",
        fill=(158, 224, 174, 255),
        font=font_lbl,
    )

    qa_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(qa_path, "PNG", optimize=True)
    print(f"[mod_creatures_polish] Built {len(captured)} assets (0-magenta audited) -> {qa_path}")
    return qa_path


def main() -> None:
    parser = argparse.ArgumentParser(description="ToME Open Art — Creatures, Swarms, Oozes, Ivy & Tall Bosses module")
    parser.add_argument("--preview", action="store_true", help="Render QA contact sheet to tools/open-art/qa/qa_mod_creatures.png")
    parser.add_argument("--vendor-root", type=Path, default=DEFAULT_VENDOR_ROOT, help="Path to tools/open-art/vendor")
    args = parser.parse_args()

    if args.preview:
        render_preview_sheet(vendor_root=args.vendor_root)
    else:
        print("Use --preview to render QA sheet, or import build_all() / get_tall_npc_aliases().")


if __name__ == "__main__":
    main()
