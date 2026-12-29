#!/usr/bin/env python3
"""
ToME Open Art Pack — Subagent D Module:
Differentiated Player Classes (Issue #12A) + Rich Humanoid NPC Variety &
Lua-Metadata Classifier (Issue #12B).

Module contract for integration by build_open_art_tiles.py:
  - build_all(save_asset_png, vendor_root: Path) -> dict
  - get_exact_npc_aliases() -> dict

Standalone CLI:
  python3 tools/open-art/mod_classes_humanoids.py --preview
  -> Regenerates tools/open-art/npc_metadata_map.json
  -> Renders tools/open-art/qa/qa_mod_classes_humanoids.png showing ALL player
     classes and ALL humanoid NPCs side-by-side on grass & stone backgrounds.
"""

from __future__ import annotations

import argparse
import colorsys
import json
import math
import os
import re
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

import sys
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import pixel_harmony as _ph
import mod_monsters

# ---------------------------------------------------------------------------
# Paths & Constants
# ---------------------------------------------------------------------------

SCRIPT_PATH = Path(__file__).resolve()
REPO_ROOT = SCRIPT_PATH.parents[2]
DEFAULT_VENDOR_ROOT = REPO_ROOT / "tools" / "open-art" / "vendor"
TOME_DATA_ROOT = REPO_ROOT / "game" / "modules" / "tome" / "data"
METADATA_MAP_PATH = SCRIPT_PATH.parent / "npc_metadata_map.json"
QA_PREVIEW_PATH = SCRIPT_PATH.parent / "qa" / "qa_mod_classes_humanoids.png"

TILE_SIZE = 64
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
TC_ROYAL_BLUE      = ((0x2E, 0x52, 0xB8), (0xFF, 0xFF, 0xFF), (0x0E, 0x16, 0x36))
TC_COBALT_GOLD     = ((0x3B, 0x6A, 0xC4), (0xFA, 0xF4, 0xE2), (0x12, 0x1E, 0x3A))
TC_ARCH_CRIMSON    = ((0xB8, 0x24, 0x2E), (0xFF, 0xEC, 0xEC), (0x28, 0x08, 0x0C))
TC_BERSERKER_RED   = ((0xBE, 0x32, 0x24), (0xFF, 0xEC, 0xDA), (0x2E, 0x0A, 0x06))
TC_SAPPHIRE_ARCANE = ((0x34, 0x6A, 0xDC), (0xEA, 0xF6, 0xFF), (0x10, 0x1E, 0x42))
TC_ALCHEMIST_AMBER = ((0xCC, 0x54, 0x1E), (0xFF, 0xF2, 0xD2), (0x32, 0x12, 0x06))
TC_PALADIN_GOLD    = ((0xDE, 0xA8, 0x28), (0xFF, 0xFC, 0xEA), (0x3A, 0x28, 0x08))
TC_CELESTIAL_GOLD  = ((0xD6, 0xB2, 0x46), (0xFF, 0xFE, 0xF2), (0x2A, 0x26, 0x14))
TC_ROGUE_SLATE     = ((0x34, 0x5E, 0x6C), (0xD6, 0xEA, 0xEE), (0x0C, 0x16, 0x1C))
TC_SHADOW_VIOLET   = ((0x64, 0x2C, 0x9C), (0xE6, 0xCE, 0xFC), (0x16, 0x08, 0x2A))
TC_MARAUDER_RUST   = ((0xA2, 0x34, 0x28), (0xF6, 0xD8, 0xCE), (0x28, 0x0C, 0x08))
TC_SKIRMISHER_TEAL = ((0x28, 0x86, 0x8E), (0xDE, 0xFA, 0xFC), (0x0A, 0x22, 0x28))
TC_BRAWLER_OCHRE   = ((0xB8, 0x5A, 0x26), (0xFA, 0xE6, 0xCC), (0x2A, 0x14, 0x08))
TC_NECRO_PLUM      = ((0x5A, 0x2C, 0x7A), (0xDC, 0xC8, 0xEC), (0x14, 0x0A, 0x20))
TC_REAVER_BLOOD    = ((0xA8, 0x1C, 0x2C), (0xF8, 0xCC, 0xD2), (0x26, 0x06, 0x0A))
TC_CURSED_CRIMSON  = ((0x7A, 0x20, 0x26), (0xE4, 0xBE, 0xBE), (0x1C, 0x08, 0x0A))
TC_CHRONO_CYAN     = ((0x2E, 0xB8, 0xD8), (0xE8, 0xFF, 0xFF), (0x0A, 0x26, 0x38))
TC_PSIONIC_GOLD    = ((0xC6, 0x96, 0x2E), (0xFF, 0xF6, 0xD8), (0x28, 0x1E, 0x0A))
TC_ELVEN_GREEN     = ((0x2E, 0x8A, 0x44), (0xEE, 0xFF, 0xEE), (0x0C, 0x26, 0x14))
TC_OOZE_LIME       = ((0x3A, 0x9E, 0x34), (0xE6, 0xFF, 0xD6), (0x0E, 0x28, 0x0C))
TC_WYRMIC_BRONZE   = ((0x9E, 0x56, 0x22), (0xF6, 0xE2, 0xC2), (0x26, 0x14, 0x06))
TC_SHALORE_CYAN    = ((0x2E, 0x9E, 0xBA), (0xE8, 0xFF, 0xFF), (0x0C, 0x28, 0x34))
TC_RHALOREN_DARK   = ((0x6A, 0x16, 0x2A), (0xC8, 0x8E, 0x9E), (0x18, 0x05, 0x0C))
TC_DWARF_GOLD      = ((0xC8, 0x7A, 0x18), (0xFF, 0xF6, 0xD8), (0x2E, 0x18, 0x04))
TC_DWARF_COPPER    = ((0xA8, 0x52, 0x28), (0xF8, 0xDF, 0xC8), (0x28, 0x12, 0x08))
TC_HALFLING_MEAD   = ((0x58, 0x94, 0x3C), (0xFA, 0xF6, 0xD6), (0x16, 0x2A, 0x0E))
TC_HERO_AZURE      = ((0x34, 0x7E, 0xD4), (0xEC, 0xF8, 0xFF), (0x0E, 0x22, 0x40))
TC_BANDIT_DARK     = ((0x6E, 0x2E, 0x2C), (0xDF, 0xC4, 0xBE), (0x1A, 0x0B, 0x0A))
TC_OUTLAW_UMBER    = ((0x7A, 0x4E, 0x2C), (0xE8, 0xD8, 0xC2), (0x1E, 0x12, 0x08))
TC_GUARD_STEEL     = ((0x36, 0x5C, 0x9A), (0xE4, 0xEE, 0xFA), (0x10, 0x1A, 0x2E))
TC_FROST_STEEL     = ((0x4A, 0x7E, 0xB8), (0xE4, 0xF4, 0xFF), (0x12, 0x22, 0x38))
TC_ORC_RUST        = ((0x96, 0x34, 0x24), (0xEC, 0xCA, 0xBC), (0x26, 0x0C, 0x08))
TC_ORC_BLOOD       = ((0xA8, 0x22, 0x22), (0xF6, 0xCE, 0xC8), (0x28, 0x08, 0x08))
TC_ORC_OCHRE       = ((0x9A, 0x6A, 0x28), (0xF0, 0xDF, 0xBA), (0x26, 0x18, 0x08))
TC_ORC_VENOM       = ((0x34, 0x6C, 0x3C), (0xCE, 0xEA, 0xD2), (0x0C, 0x1C, 0x10))
TC_ORC_ARCANE      = ((0x52, 0x22, 0x78), (0xB8, 0x98, 0xD6), (0x14, 0x06, 0x22))
TC_NAGA_TEAL       = ((0x24, 0x88, 0x90), (0xD8, 0xFA, 0xFC), (0x08, 0x22, 0x28))
TC_NAGA_ABYSS      = ((0x44, 0x58, 0xA8), (0xDC, 0xE8, 0xFF), (0x10, 0x16, 0x30))
TC_YEEK_PSIONIC    = ((0x74, 0xA8, 0xDC), (0xF0, 0xFA, 0xFF), (0x1C, 0x2E, 0x48))


# ---------------------------------------------------------------------------
# Image Helpers (matching build_open_art_tiles.py contracts)
# ---------------------------------------------------------------------------

def clamp_u8(v: float) -> int:
    return 0 if v < 0 else (255 if v > 255 else int(round(v)))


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


def scrub_accidental_magenta(img: Image.Image) -> Image.Image:
    """After color grading / LANCZOS resizing, nudge any accidental TC RGB hit by +1 G."""
    im = img.convert("RGBA")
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
    im = scrub_accidental_magenta(im)
    assert_zero_raw_magenta(im, "recolor_wesnoth_tc")
    return im


def grade_rgba(
    img: Image.Image,
    rgb_mul: Tuple[float, float, float] = (1.0, 1.0, 1.0),
    rgb_add: Tuple[float, float, float] = (0.0, 0.0, 0.0),
    sat: float = 1.0,
    bright: float = 1.0,
    contrast: float = 1.0,
) -> Image.Image:
    im = img.convert("RGBA")
    r, g, b, a = im.split()
    rgb = Image.merge("RGB", (r, g, b))
    if sat != 1.0:
        rgb = ImageEnhance.Color(rgb).enhance(sat)
    if bright != 1.0:
        rgb = ImageEnhance.Brightness(rgb).enhance(bright)
    if contrast != 1.0:
        rgb = ImageEnhance.Contrast(rgb).enhance(contrast)
    r, g, b = rgb.split()
    mr, mg, mb = rgb_mul
    ar, ag, ab = rgb_add
    if mr != 1.0 or ar != 0.0:
        r = r.point(lambda v: clamp_u8(v * mr + ar))
    if mg != 1.0 or ag != 0.0:
        g = g.point(lambda v: clamp_u8(v * mg + ag))
    if mb != 1.0 or ab != 0.0:
        b = b.point(lambda v: clamp_u8(v * mb + ab))
    return scrub_accidental_magenta(Image.merge("RGBA", (r, g, b, a)))


def recolor_hsv_map(
    img: Image.Image,
    fn: Callable[[float, float, float], Tuple[float, float, float]],
) -> Image.Image:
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
            nr, ng, nb = colorsys.hsv_to_rgb(
                nh % 1.0, max(0.0, min(1.0, ns)), max(0.0, min(1.0, nv))
            )
            px[x, y] = (clamp_u8(nr * 255.0), clamp_u8(ng * 255.0), clamp_u8(nb * 255.0), a)
    return scrub_accidental_magenta(im)


def tight_crop(img: Image.Image, alpha_thresh: int = 8) -> Image.Image:
    im = img.convert("RGBA")
    alpha = im.split()[3]
    mask = alpha.point(lambda v: 255 if v >= alpha_thresh else 0)
    bbox = mask.getbbox()
    return im.crop(bbox) if bbox else im


def harmonize_wesnoth_unit_shadow(img: Image.Image) -> Image.Image:
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if 8 <= a <= 205 and max(r, g, b) <= 48:
                px[x, y] = (
                    int(r * 0.25 + SHADOW_RGB[0] * 0.75),
                    int(g * 0.25 + SHADOW_RGB[1] * 0.75),
                    int(b * 0.25 + SHADOW_RGB[2] * 0.75),
                    int(min(205, a * 0.90)),
                )
    return im


def scale_fit(img: Image.Image, max_w: int, max_h: int) -> Image.Image:
    cr = tight_crop(img)
    cw, ch = cr.size
    if cw <= max_w and ch <= max_h:
        return scrub_accidental_magenta(cr)
    sc = min(max_w / cw, max_h / ch)
    out = cr.resize(
        (max(1, int(round(cw * sc))), max(1, int(round(ch * sc)))),
        Image.Resampling.LANCZOS,
    )
    px = out.load()
    ow, oh = out.size
    for y in range(oh):
        for x in range(ow):
            r, g, b, a = px[x, y]
            if a < 10:
                px[x, y] = (0, 0, 0, 0)
            elif (r, g, b) in WESNOTH_TC_MAGENTA:
                px[x, y] = (r, min(255, g + 1), b, a)
    return out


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
    alpha: int = 94,
    offset: Tuple[int, int] = (2, 1),
    blur_radius: float = 2.2,
) -> None:
    sh = make_unified_shadow(rx, ry, alpha=alpha, blur_radius=blur_radius)
    ox = cx + offset[0] - sh.width // 2
    oy = cy + offset[1] - sh.height // 2
    canvas.alpha_composite(sh, (ox, oy))


def draw_hero_high_contrast_ring(canvas: Image.Image, cx: int, cy: int) -> None:
    """
    Crisp high-contrast double-rim foot ring for EVERY player sprite:
      - Dark charcoal (#12141a) outer contrast halo for legibility on snow & grass
      - Warm bright gold (#ffd866) inner arc for unmistakable readability on dark stone
    """
    W, H = canvas.size
    rx, ry = 23.0, 7.8
    cy = min(cy, H - 11)
    ov = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = ov.load()
    for y in range(max(0, int(cy - ry - 5)), min(H, int(cy + ry + 6))):
        for x in range(max(0, int(cx - rx - 5)), min(W, int(cx + rx + 6))):
            nx = (x - cx) / rx
            ny = (y - cy) / ry
            d = math.hypot(nx, ny)
            if d < 0.88:
                ia = clamp_u8(28 * (1.0 - d * d))
                px[x, y] = (255, 216, 102, ia)
                continue
            dist_px = abs(d - 1.0) * 14.5
            front_boost = 1.08 if ny >= -0.15 else 0.88
            if dist_px <= 1.05:
                glint = 1.0 + (0.12 if (ny > 0.25 or nx < -0.25) else -0.05)
                r = clamp_u8(255 * glint)
                g = clamp_u8(216 * glint)
                b = clamp_u8(102 * glint)
                a = clamp_u8(238 * front_boost * (1.0 - 0.14 * dist_px))
                px[x, y] = (r, g, b, a)
            elif dist_px <= 2.65:
                t = (dist_px - 1.05) / 1.60
                a = clamp_u8(216 * front_boost * (1.0 - 0.82 * t * t))
                px[x, y] = (18, 20, 26, a)
    canvas.alpha_composite(ov, (0, 0))


def place_unit_in_tile(
    sprite: Image.Image,
    canvas_size: Tuple[int, int] = (64, 64),
    foot_margin: int = 5,
    max_w: Optional[int] = None,
    max_h: Optional[int] = None,
    shadow_rx: int = 17,
    shadow_alpha: int = 94,
    ring_fn: Optional[Callable[[Image.Image, int, int], None]] = None,
) -> Image.Image:
    _ = shadow_alpha
    return _ph.place_unit_w2(
        sprite,
        canvas_size=canvas_size,
        foot_margin=foot_margin,
        max_w=max_w,
        max_h=max_h,
        shadow_rx=shadow_rx,
        ring_fn=ring_fn,
        luma_lift=0.025,
        sat_mul=1.08,
        add_outline=True,
        allow_upscale=False,
    )


def find_wesnoth_unit(vendor_root: Path, rel_unit: str) -> Path:
    for bundle in ("wesnoth_biomes", "wesnoth_void", "wesnoth"):
        p = vendor_root / bundle / "data" / "core" / "images" / rel_unit
        if p.is_file():
            return p
    raise FileNotFoundError(f"Wesnoth unit not found under {vendor_root}: {rel_unit}")


# ---------------------------------------------------------------------------
# Color / Tint Presets for Specialized Variants
# ---------------------------------------------------------------------------

def _yeek_psionic_hsv(h: float, s: float, v: float) -> Tuple[float, float, float]:
    """Shift saurian scales into pale luminous psionic white-blue Yeek fur & aura."""
    if s < 0.14:
        return (0.58, min(0.22, s + 0.08), min(1.0, v * 1.12))
    # Green/teal scales -> pale ice-white/sky-blue
    if 0.18 <= h <= 0.55:
        return (0.57, max(0.08, s * 0.38), min(1.0, v * 1.24 + 0.08))
    # Staff/ornaments -> astral cyan-gold
    return (0.55 if h > 0.55 else 0.13, min(0.75, s * 0.85), min(1.0, v * 1.08))


def _rhaloren_dark_hsv(h: float, s: float, v: float) -> Tuple[float, float, float]:
    """Transform wood-elf enchantress robes into dark brooding Rhaloren crimson-violet."""
    if 0.03 <= h <= 0.13 and s > 0.22 and v > 0.35:
        # Preserve skin/hair warmth slightly muted
        return (h, s * 0.88, v * 0.96)
    if 0.16 <= h <= 0.48 and s > 0.16:
        # Leafy green robes -> deep brooding blood-crimson
        return (0.97, min(0.84, s * 0.98 + 0.14), v * 0.58)
    if 0.50 <= h <= 0.85 and s > 0.16:
        # Aura / trim -> deep dark violet-indigo
        return (0.76, min(0.80, s * 0.96), v * 0.68)
    if s < 0.16 and v > 0.55:
        # Bright fairy wings/dress highlights -> shadowed smoky plum
        return (0.82, 0.22, v * 0.66)
    return (h, s * 0.92, v * 0.86)


def _orc_arcane_hsv(h: float, s: float, v: float) -> Tuple[float, float, float]:
    """Shift orc ruler cloak & armor highlights into dark brooding arcane indigo-violet."""
    if 0.18 <= h <= 0.42 and s > 0.18:
        # Keep orc green skin intact
        return (h, s * 0.96, v)
    if h < 0.12 or h > 0.72:
        return (0.77, min(0.74, s * 0.90), v * 0.78)
    return (h, s, v * 0.94)


def _cryomancer_frost_hsv(h: float, s: float, v: float) -> Tuple[float, float, float]:
    """Crisp icy azure-cyan cryomancer robes."""
    if 0.02 <= h <= 0.14 and s > 0.25 and v > 0.30:
        # Preserve warm skin tones
        return (h, s * 0.92, v)
    if s > 0.12:
        return (0.57, min(0.82, s * 1.10 + 0.14), min(1.0, v * 1.06))
    return (0.58, min(0.24, s + 0.10), min(1.0, v * 1.06))


def _paladin_radiant_hsv(h: float, s: float, v: float) -> Tuple[float, float, float]:
    """Warm polished gold-ivory Sun Paladin regalia without harsh cyan glare."""
    if 0.50 <= h <= 0.70 and s > 0.16:
        # Shift cool blue steel reflections toward warm radiant gold-amber
        return (0.12, min(0.65, s * 0.85), min(0.98, v * 1.02))
    if s < 0.18 and v > 0.48:
        return (0.12, 0.14, min(0.98, v * 1.06))
    if 0.08 <= h <= 0.18 and s > 0.28:
        return (0.125, min(0.90, s * 1.12), min(0.98, v * 1.06))
    return (h, s, min(0.98, v * 1.02))


# ---------------------------------------------------------------------------
# Sprite Specifications: 29 Player Class/Race Sprites + 34 Humanoid NPCs
# ---------------------------------------------------------------------------

# Tuple: (out_rel, wesnoth_unit, tc_range, grade_kw, hsv_fn, max_h, desc)
PLAYER_CLASS_SPECS: List[Tuple[str, str, tuple, dict, Optional[Callable], int, str]] = [
    # --- 23 Core Class Archetypes ---
    ("player/class_bulwark.png", "units/human-loyalists/royalguard.png",
     TC_ROYAL_BLUE, {"sat": 1.06, "bright": 1.03}, None, 54,
     "Bulwark player: shielded royal heavy knight + high-contrast gold-charcoal hero ring"),
    ("player/class_berserker.png", "units/human-outlaws/highwayman.png",
     TC_BERSERKER_RED, {"sat": 1.10, "bright": 1.04, "contrast": 1.06}, None, 54,
     "Berserker player: 2H heavy brute + hero ring"),
    ("player/class_archer.png", "units/human-loyalists/masterbowman.png",
     TC_ELVEN_GREEN, {"sat": 1.08, "bright": 1.04}, None, 54,
     "Archer player: master longbowman + hero ring"),
    ("player/class_arcane_blade.png", "units/elves-wood/hero.png",
     TC_SAPPHIRE_ARCANE, {"rgb_mul": (0.94, 1.00, 1.10), "sat": 1.12, "bright": 1.05}, None, 54,
     "Arcane Blade player: sapphire spell-knight + hero ring"),
    ("player/class_brawler.png", "units/human-outlaws/fugitive.png",
     TC_BRAWLER_OCHRE, {"sat": 1.08, "bright": 1.05, "contrast": 1.06}, None, 54,
     "Brawler player: nimble martial fighter + hero ring"),
    ("player/class_rogue.png", "units/human-outlaws/assassin.png",
     TC_ROGUE_SLATE, {"sat": 1.06, "bright": 1.05, "contrast": 1.08}, None, 53,
     "Rogue player: cloaked dual-dagger rogue + hero ring"),
    ("player/class_shadowblade.png", "units/human-loyalists/duelist.png",
     TC_SHADOW_VIOLET, {"rgb_mul": (0.96, 0.92, 1.08), "sat": 1.12, "bright": 1.02}, None, 54,
     "Shadowblade player: violet-trimmed hooded blade dancer + hero ring"),
    ("player/class_marauder.png", "units/human-outlaws/ranger.png",
     TC_MARAUDER_RUST, {"sat": 1.10, "bright": 1.04}, None, 54,
     "Marauder player: swift dual-weapon raider + hero ring"),
    ("player/class_skirmisher.png", "units/human-loyalists/javelineer.png",
     TC_SKIRMISHER_TEAL, {"sat": 1.08, "bright": 1.05}, None, 54,
     "Skirmisher player: agile shield & javelin skirmisher + hero ring"),
    ("player/class_archmage.png", "units/human-magi/great-mage.png",
     TC_SAPPHIRE_ARCANE, {"sat": 1.10, "bright": 1.05}, None, 54,
     "Archmage player: robed arcane archmage + hero ring"),
    ("player/class_alchemist.png", "units/human-magi/red-mage.png",
     TC_ALCHEMIST_AMBER, {"rgb_mul": (1.06, 1.00, 0.92), "sat": 1.10, "bright": 1.04}, None, 54,
     "Alchemist player: red-amber scholar mage + hero ring"),
    ("player/class_necromancer.png", "units/undead-necromancers/dark-sorcerer.png",
     TC_NECRO_PLUM, {"sat": 1.10, "bright": 1.04}, None, 54,
     "Necromancer player: dark hooded necromancer + hero ring"),
    ("player/class_paladin.png", "units/human-loyalists/marshal.png",
     TC_PALADIN_GOLD, {"sat": 1.10, "bright": 1.06}, _paladin_radiant_hsv, 54,
     "Sun Paladin player: radiant gold-white on-foot paladin + hero ring"),
    ("player/class_anorithil.png", "units/human-magi/white-mage.png",
     TC_CELESTIAL_GOLD, {"sat": 1.08, "bright": 1.06}, None, 54,
     "Anorithil player: celestial sun-moon mage + hero ring"),
    ("player/class_wilder.png", "units/elves-wood/druid.png",
     TC_ELVEN_GREEN, {"sat": 1.12, "bright": 1.05}, None, 54,
     "Wilder/Summoner player: nature druid + hero ring"),
    ("player/class_wyrmic.png", "units/human-loyalists/shocktrooper.png",
     TC_WYRMIC_BRONZE, {"rgb_mul": (1.06, 0.98, 0.88), "sat": 1.14, "bright": 1.04, "contrast": 1.08}, None, 54,
     "Wyrmic player: draconic bronze armored warrior + hero ring"),
    ("player/class_oozemancer.png", "units/elves-wood/shaman.png",
     TC_OOZE_LIME, {"rgb_mul": (0.92, 1.12, 0.90), "sat": 1.18, "bright": 1.04}, None, 53,
     "Oozemancer player: emerald-lime nature mystic + hero ring"),
    ("player/class_stone_warden.png", "units/dwarves/steelclad.png",
     TC_DWARF_GOLD, {"sat": 1.10, "bright": 1.04, "contrast": 1.08}, None, 50,
     "Stone Warden player: runic earthen-gold dwarven warden + hero ring"),
    ("player/class_reaver.png", "units/undead-necromancers/necromancer.png",
     TC_REAVER_BLOOD, {"rgb_mul": (1.06, 0.92, 0.94), "sat": 1.12, "bright": 1.02}, None, 54,
     "Reaver/Corruptor player: crimson-black dark caster-blade + hero ring"),
    ("player/class_cursed.png", "units/human-outlaws/outlaw.png",
     TC_CURSED_CRIMSON, {"rgb_mul": (0.96, 0.88, 0.90), "sat": 1.06, "bright": 0.96, "contrast": 1.12}, None, 54,
     "Cursed/Doomed player: brooding crimson-charcoal afflicted warrior + hero ring"),
    ("player/class_chrono.png", "units/human-magi/silver-mage.png",
     TC_CHRONO_CYAN, {"rgb_mul": (0.94, 1.02, 1.10), "sat": 1.12, "bright": 1.06}, None, 54,
     "Paradox Mage / Temporal Warden player: chrono cyan-silver mage + hero ring"),
    ("player/class_psionic.png", "units/human-magi/elder-mage.png",
     TC_PSIONIC_GOLD, {"rgb_mul": (1.04, 1.00, 1.06), "sat": 1.12, "bright": 1.06}, None, 54,
     "Mindslayer / Solipsist player: astral-gold psionic sage + hero ring"),
    ("player/class_adventurer.png", "units/human-loyalists/fencer.png",
     TC_COBALT_GOLD, {"sat": 1.08, "bright": 1.05}, None, 54,
     "Adventurer / Wanderer player: versatile cobalt-gold hero + hero ring"),
    # --- 6 Iconic Race+Class Overrides ---
    ("player/class_dwarf_warrior.png", "units/dwarves/berserker/berserker.png",
     TC_DWARF_GOLD, {"sat": 1.10, "bright": 1.04}, None, 50,
     "Dwarf martial hero: dwarven berserker/warrior + hero ring"),
    ("player/class_dwarf_caster.png", "units/dwarves/runemaster.png",
     TC_SAPPHIRE_ARCANE, {"sat": 1.08, "bright": 1.05}, None, 50,
     "Dwarf caster hero: dwarven runemaster + hero ring"),
    ("player/class_elf_archer.png", "units/elves-wood/marksman.png",
     TC_ELVEN_GREEN, {"sat": 1.10, "bright": 1.05}, None, 54,
     "Elf ranged hero: elven marksman + hero ring"),
    ("player/class_elf_caster.png", "units/elves-wood/sorceress.png",
     TC_SHALORE_CYAN, {"sat": 1.10, "bright": 1.06}, None, 54,
     "Elf caster hero: elven sorceress + hero ring"),
    ("player/class_skeleton_caster.png", "units/undead-necromancers/lich.png",
     TC_HERO_AZURE, {"sat": 1.10, "bright": 1.06}, None, 54,
     "Skeleton/Lich caster hero: undead lich + hero ring"),
    ("player/class_yeek.png", "units/saurians/oracle/oracle.png",
     TC_YEEK_PSIONIC, {"sat": 1.06, "bright": 1.06}, _yeek_psionic_hsv, 48,
     "Yeek hero: pale psionic blue-white oracle + hero ring"),
]

# Tuple: (out_rel, wesnoth_unit, tc_range, grade_kw, hsv_fn, max_w, max_h, shadow_rx, desc)
HUMANOID_NPC_SPECS: List[Tuple[str, str, tuple, dict, Optional[Callable], int, int, int, str]] = [
    # --- Outlaws / Thieves / Bandits (6) ---
    ("npc/humanoid_human_thief.png", "units/human-outlaws/thief.png",
     TC_BANDIT_DARK, {"sat": 1.02, "bright": 0.98}, None, 54, 54, 16,
     "Human Thief NPC (Wesnoth thief, cool shadow)"),
    ("npc/humanoid_human_bandit.png", "units/human-outlaws/bandit.png",
     TC_OUTLAW_UMBER, {"sat": 1.04, "bright": 0.98}, None, 56, 55, 17,
     "Human Bandit NPC (Wesnoth bandit)"),
    ("npc/humanoid_human_rogue.png", "units/human-outlaws/rogue.png",
     TC_ROGUE_SLATE, {"sat": 1.04, "bright": 0.98}, None, 55, 55, 16,
     "Human Rogue NPC (Wesnoth rogue)"),
    ("npc/humanoid_human_assassin.png", "units/human-outlaws/assassin.png",
     TC_CURSED_CRIMSON, {"rgb_mul": (0.94, 0.92, 0.98), "sat": 1.04, "bright": 0.96, "contrast": 1.08}, None, 56, 55, 17,
     "Human Assassin NPC (cloaked dual-dagger Wesnoth assassin — replaces grey knight!)"),
    ("npc/humanoid_human_cutpurse.png", "units/human-outlaws/footpad.png",
     TC_OUTLAW_UMBER, {"sat": 1.00, "bright": 1.00}, None, 52, 52, 15,
     "Human Cutpurse NPC (Wesnoth footpad)"),
    ("npc/humanoid_human_bandit_lord.png", "units/human-outlaws/highwayman.png",
     TC_REAVER_BLOOD, {"sat": 1.08, "bright": 1.00, "contrast": 1.08}, None, 58, 57, 18,
     "Human Bandit Lord / Assassin Lord NPC (Wesnoth highwayman)"),

    # --- Human Ranged / Martial / Guards / Casters (11) ---
    ("npc/humanoid_human_archer.png", "units/human-loyalists/bowman.png",
     TC_ELVEN_GREEN, {"sat": 1.02, "bright": 1.00}, None, 56, 55, 16,
     "Human Archer NPC (Wesnoth bowman)"),
    ("npc/humanoid_human_slinger.png", "units/human-outlaws/poacher.png",
     TC_HALFLING_MEAD, {"sat": 1.04, "bright": 1.00}, None, 55, 54, 16,
     "Human Slinger NPC (Wesnoth poacher)"),
    ("npc/humanoid_human_warrior.png", "units/human-loyalists/swordsman.png",
     TC_GUARD_STEEL, {"sat": 1.02, "bright": 1.02}, None, 56, 55, 17,
     "Human Warrior / Gladiator NPC (Wesnoth swordsman)"),
    ("npc/humanoid_human_guard.png", "units/human-loyalists/spearman.png",
     TC_ROYAL_BLUE, {"sat": 1.04, "bright": 1.02}, None, 56, 56, 17,
     "Human Guard / Town Watch NPC (Wesnoth spearman)"),
    ("npc/humanoid_human_paladin.png", "units/human-loyalists/general.png",
     TC_PALADIN_GOLD, {"sat": 1.08, "bright": 1.04}, _paladin_radiant_hsv, 58, 57, 18,
     "Human Sun Paladin NPC (radiant gold-white Wesnoth general)"),
    ("npc/humanoid_human_berserker.png", "units/human-outlaws/thug.png",
     TC_MARAUDER_RUST, {"sat": 1.06, "bright": 1.00, "contrast": 1.06}, None, 56, 55, 17,
     "Human Berserker / Brute / Thug NPC (Wesnoth thug)"),
    ("npc/humanoid_human_pyromancer.png", "units/human-magi/red-mage.png",
     TC_ARCH_CRIMSON, {"sat": 1.10, "bright": 1.03}, None, 56, 56, 17,
     "Human Pyromancer / Fire Mage NPC (Wesnoth red-mage)"),
    ("npc/humanoid_human_cryomancer.png", "units/human-magi/silver-mage.png",
     TC_FROST_STEEL, {"sat": 1.06, "bright": 1.04}, _cryomancer_frost_hsv, 56, 56, 17,
     "Human Cryomancer / Frost Mage NPC (frost-tinted Wesnoth silver-mage)"),
    ("npc/humanoid_human_anorithil.png", "units/human-magi/white-mage.png",
     TC_CELESTIAL_GOLD, {"sat": 1.06, "bright": 1.05}, None, 56, 56, 17,
     "Human Anorithil / Sun-Mage NPC (Wesnoth white-mage)"),
    ("npc/humanoid_human_geomancer.png", "units/human-magi/elder-mage.png",
     TC_DWARF_GOLD, {"sat": 1.06, "bright": 1.03}, None, 56, 56, 17,
     "Human Geomancer / Tempest / Archmage NPC (Wesnoth elder-mage)"),
    ("npc/humanoid_human_cultist.png", "units/undead-necromancers/adept.png",
     TC_NECRO_PLUM, {"sat": 1.08, "bright": 0.98}, None, 55, 55, 16,
     "Human Cultist / Hexer / Blood Mage NPC (Wesnoth dark adept)"),

    # --- Elves: Shalore / Thalore / Rhaloren (4) ---
    ("npc/humanoid_elf_warrior.png", "units/elves-wood/fighter/fighter.png",
     TC_ELVEN_GREEN, {"sat": 1.06, "bright": 1.02}, None, 56, 55, 16,
     "Elven Warrior / Guard NPC (Wesnoth elvish fighter)"),
    ("npc/humanoid_elf_archer.png", "units/elves-wood/archer.png",
     TC_ELVEN_GREEN, {"sat": 1.08, "bright": 1.03}, None, 56, 55, 16,
     "Elven Archer / Hunter NPC (Wesnoth elvish archer)"),
    ("npc/humanoid_elf_caster.png", "units/elves-wood/sorceress.png",
     TC_SHALORE_CYAN, {"sat": 1.08, "bright": 1.04}, None, 56, 56, 16,
     "Elven Caster / Shalore Mage NPC (Wesnoth elvish sorceress)"),
    ("npc/humanoid_elf_dark_mage.png", "units/elves-wood/enchantress.png",
     TC_RHALOREN_DARK, {"sat": 1.12, "bright": 0.96, "contrast": 1.08}, _rhaloren_dark_hsv, 56, 56, 16,
     "Rhaloren Dark Mage / Elven Blood Mage / Corruptor NPC (crimson-violet Wesnoth enchantress)"),

    # --- Orcs: Maj'Eyal & Far East Prides (6) ---
    ("npc/humanoid_orc_grunt.png", "units/orcs/grunt.png",
     TC_ORC_RUST, {"sat": 1.04, "bright": 1.00}, None, 56, 55, 17,
     "Orc Grunt / Soldier NPC (Wesnoth orcish grunt)"),
    ("npc/humanoid_orc_warrior.png", "units/orcs/warrior.png",
     TC_ORC_BLOOD, {"sat": 1.06, "bright": 1.00, "contrast": 1.06}, None, 58, 56, 18,
     "Orc Warrior / Fighter / Berserker NPC (Wesnoth orcish warrior)"),
    ("npc/humanoid_orc_archer.png", "units/orcs/archer.png",
     TC_ORC_OCHRE, {"sat": 1.04, "bright": 1.00}, None, 56, 55, 16,
     "Orc Archer NPC (Wesnoth orcish archer)"),
    ("npc/humanoid_orc_assassin.png", "units/orcs/assassin.png",
     TC_ORC_VENOM, {"sat": 1.06, "bright": 0.98, "contrast": 1.06}, None, 56, 55, 16,
     "Orc Assassin NPC (Wesnoth orcish assassin)"),
    ("npc/humanoid_orc_caster.png", "units/orcs/ruler.png",
     TC_ORC_ARCANE, {"sat": 1.10, "bright": 0.98, "contrast": 1.08}, _orc_arcane_hsv, 57, 56, 17,
     "Orc Caster / Blood Mage / Pyromancer / Cryomancer NPC (dark arcane Wesnoth orcish ruler)"),
    ("npc/humanoid_orc_warlord.png", "units/orcs/warlord.png",
     TC_ORC_BLOOD, {"sat": 1.08, "bright": 1.02, "contrast": 1.10}, None, 59, 57, 19,
     "Orc Warlord / Wyrmic / Pride Champion NPC (Wesnoth orcish warlord)"),

    # --- Dwarves, Halflings, Nagas, Yeeks / Yaech (7) ---
    ("npc/humanoid_dwarf_fighter.png", "units/dwarves/fighter.png",
     TC_DWARF_GOLD, {"sat": 1.06, "bright": 1.02}, None, 52, 50, 16,
     "Dwarf Fighter / Guard / Norgan NPC (Wesnoth dwarvish fighter)"),
    ("npc/humanoid_dwarf_thunderer.png", "units/dwarves/thunderer/thunderer.png",
     TC_DWARF_COPPER, {"sat": 1.06, "bright": 1.02}, None, 52, 50, 16,
     "Dwarf Thunderer / Earthwarden NPC (Wesnoth dwarvish thunderer)"),
    ("npc/humanoid_halfling_slinger.png", "units/human-outlaws/trapper.png",
     TC_HALFLING_MEAD, {"sat": 1.08, "bright": 1.03}, None, 48, 48, 15,
     "Halfling Slinger / Guard / Citizen NPC (compact 48px Wesnoth trapper)"),
    ("npc/humanoid_naga_myrmidon.png", "units/nagas/fighter/myrmidon.png",
     TC_NAGA_TEAL, {"sat": 1.08, "bright": 1.03}, None, 58, 56, 18,
     "Naga Myrmidon / Tidewarden NPC (Wesnoth naga myrmidon)"),
    ("npc/humanoid_naga_caster.png", "units/nagas/mixed/ringcaster.png",
     TC_NAGA_ABYSS, {"sat": 1.10, "bright": 1.04}, None, 57, 56, 17,
     "Naga Tidecaller / Psyren / Nereid NPC (Wesnoth naga ringcaster)"),
    ("npc/humanoid_yeek_wayist.png", "units/saurians/augur/augur.png",
     TC_YEEK_PSIONIC, {"sat": 1.04, "bright": 1.06}, _yeek_psionic_hsv, 48, 48, 14,
     "Yeek Wayist / Commoner / Yaech NPC (pale psionic blue-white Wesnoth saurian augur)"),
    ("npc/humanoid_yeek_mindslayer.png", "units/saurians/oracle/oracle.png",
     TC_YEEK_PSIONIC, {"sat": 1.08, "bright": 1.06}, _yeek_psionic_hsv, 50, 50, 15,
     "Yeek Mindslayer / Yaech Psion NPC (pale psionic blue-white Wesnoth saurian oracle)"),
]

# Dedicated humanoid sprites already built elsewhere in build_open_art_tiles.py
# (never overwrite their exact alias away from themselves)
PROTECTED_DEDICATED_NPCS = {
    "npc/humanoid_player_player.png",
    "npc/humanoid_human_the_shade.png",
    "npc/humanoid_human_necromancer.png",
    "npc/humanoid_human_apprentice_mage.png",
} | {f"npc/{key}.png" for key in mod_monsters.RECIPES}

OWNED_HUMANOID_NPCS = {spec[0] for spec in HUMANOID_NPC_SPECS}


# ---------------------------------------------------------------------------
# Lua-Metadata Scanner & Humanoid Classifier (Issue #12B)
# ---------------------------------------------------------------------------

def _extract_new_entities(txt: str) -> List[str]:
    entities: List[str] = []
    i = 0
    n = len(txt)
    while True:
        m = re.search(r"\bnewEntity\s*\{", txt[i:])
        if not m:
            break
        start = i + m.end() - 1
        depth = 0
        j = start
        in_str = None
        while j < n:
            c = txt[j]
            if in_str:
                if c == "\\":
                    j += 2
                    continue
                if c == in_str:
                    in_str = None
            else:
                if c in ('"', "'"):
                    in_str = c
                elif c == "-" and j + 1 < n and txt[j + 1] == "-":
                    if j + 3 < n and txt[j + 2 : j + 4] == "[[":
                        endc = txt.find("]]", j + 4)
                        j = endc + 2 if endc != -1 else n
                        continue
                    endc = txt.find("\n", j + 2)
                    j = endc + 1 if endc != -1 else n
                    continue
                elif c == "[" and j + 1 < n and txt[j + 1] == "[":
                    endc = txt.find("]]", j + 2)
                    j = endc + 2 if endc != -1 else n
                    continue
                elif c == "{":
                    depth += 1
                elif c == "}":
                    depth -= 1
                    if depth == 0:
                        entities.append(txt[start + 1 : j])
                        i = j + 1
                        break
            j += 1
        else:
            break
    return entities


def _parse_top_level_fields(body: str) -> dict:
    fields: dict = {}
    depth = 0
    i = 0
    n = len(body)
    top_chunks: List[str] = []
    chunk_start = 0
    in_str = None
    while i < n:
        c = body[i]
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == in_str:
                in_str = None
        else:
            if c in ('"', "'"):
                in_str = c
            elif c == "-" and i + 1 < n and body[i + 1] == "-":
                if i + 3 < n and body[i + 2 : i + 4] == "[[":
                    endc = body.find("]]", i + 4)
                    i = endc + 2 if endc != -1 else n
                    continue
                endc = body.find("\n", i + 2)
                i = endc + 1 if endc != -1 else n
                continue
            elif c == "[" and i + 1 < n and body[i + 1] == "[":
                endc = body.find("]]", i + 2)
                i = endc + 2 if endc != -1 else n
                continue
            elif c == "{":
                if depth == 0:
                    top_chunks.append(body[chunk_start:i])
                depth += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    chunk_start = i + 1
        i += 1
    if depth == 0:
        top_chunks.append(body[chunk_start:])
    top_text = " ".join(top_chunks)
    for key in ("define_as", "base", "type", "subtype", "name", "image", "autolevel"):
        m = re.search(rf'\b{key}\s*=\s*(?:_t\s*)?"([^"]+)"', top_text)
        if m:
            fields[key] = m.group(1)
    if re.search(r"\bunique\s*=\s*true\b", top_text):
        fields["unique"] = True
    mos_imgs = re.findall(r'image\s*=\s*"(npc/[^"]+)"', body)
    if mos_imgs:
        fields["all_npc_imgs"] = mos_imgs
    aef = re.search(r'auto_equip_filters\s*\(\s*"([^"]+)"', body)
    if aef:
        fields["aef"] = aef.group(1)
    return fields


def _sanitize_tome_ident(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "_", s.lower())


def classify_humanoid_npc(
    img_path: str,
    subtype: str,
    name: str,
    autolevel: str = "",
    aef: str = "",
) -> str:
    """Deterministic metadata-driven classifier mapping any humanoid NPC to its best role sprite."""
    if img_path in PROTECTED_DEDICATED_NPCS or img_path in OWNED_HUMANOID_NPCS:
        return img_path
    if img_path in mod_monsters.ALIASES:
        return mod_monsters.ALIASES[img_path]

    low_img = img_path.lower()
    low_sub = subtype.lower().strip()
    low_name = name.lower().strip()
    low_al = autolevel.lower().strip()
    low_aef = aef.lower().strip()
    blob = f"{low_img} {low_name} {low_aef}"

    # 1. Special iconic named NPCs
    if "the_possessed" in low_img or "the_shade" in low_img:
        return "npc/humanoid_human_the_shade.png"
    if "celia" in low_img or "necromancer" in low_img:
        return "npc/humanoid_human_necromancer.png" if "orc" not in low_img else "npc/humanoid_orc_caster.png"

    # 2. Race determination (explicit subtype first, then image path prefix)
    race = low_sub
    if race not in ("human", "orc", "elf", "shalore", "thalore", "dwarf", "halfling", "naga", "yeek", "yaech"):
        for r_tok in ("orc", "shalore", "thalore", "elf", "dwarf", "halfling", "naga", "yeek", "yaech", "human"):
            if f"_{r_tok}_" in low_img or low_img.startswith(f"npc/{r_tok}_"):
                race = r_tok
                break
        else:
            race = "human"

    # 3. Role classification per race
    if race == "orc":
        if any(k in blob for k in ("assassin", "rogue", "shadowblade")):
            return "npc/humanoid_orc_assassin.png"
        if any(k in blob for k in ("archer", "bow", "slinger", "hunter")):
            return "npc/humanoid_orc_archer.png"
        if any(k in blob for k in (
            "mage", "pyromancer", "cryomancer", "corruptor", "necromancer",
            "summoner", "caster", "krogar", "blood_mage", "reaver", "brotoq",
        )) or low_al in ("caster", "summoner"):
            return "npc/humanoid_orc_caster.png"
        if any(k in blob for k in (
            "wyrmic", "warlord", "elite", "master", "supreme", "battlemaster",
            "destroyer", "gluttonous", "dragonslayer", "greatmother", "mother", "ukruk", "golbug", "gorbat", "grushnak",
        )):
            return "npc/humanoid_orc_warlord.png"
        if any(k in blob for k in ("berserker", "fighter", "warrior", "champion")):
            return "npc/humanoid_orc_warrior.png"
        return "npc/humanoid_orc_grunt.png"

    if race in ("elf", "shalore", "thalore"):
        if any(k in blob for k in (
            "rhaloren", "corruptor", "blood_mage", "cultist", "inquisitor",
            "acolyte", "elandar", "dark",
        )):
            return "npc/humanoid_elf_dark_mage.png"
        if any(k in blob for k in ("archer", "hunter", "berethh", "marksman")) or low_al == "archer":
            return "npc/humanoid_elf_archer.png"
        if any(k in blob for k in (
            "anorithil", "sun_mage", "sun-mage", "star_crusader",
        )):
            return "npc/humanoid_human_anorithil.png"
        if any(k in blob for k in (
            "mage", "tempest", "chronomancer", "zemekkys", "tarelion", "rune",
            "wilder", "summoner", "mindworm", "jeweler", "fillarel", "caster",
        )) or low_al in ("caster", "wildcaster"):
            return "npc/humanoid_elf_caster.png"
        return "npc/humanoid_elf_warrior.png"

    if race == "dwarf":
        if any(k in blob for k in ("thunderer", "earthwarden", "alchemist", "caster", "runemaster")) or low_al == "caster":
            return "npc/humanoid_dwarf_thunderer.png"
        return "npc/humanoid_dwarf_fighter.png"

    if race == "halfling":
        return "npc/humanoid_halfling_slinger.png"

    if race == "naga":
        if any(k in blob for k in ("tidecaller", "psyren", "nereid", "streambender", "caster")) or low_al in ("caster", "wildcaster"):
            return "npc/humanoid_naga_caster.png"
        return "npc/humanoid_naga_myrmidon.png"

    if race in ("yeek", "yaech"):
        if any(k in blob for k in ("mindslayer", "psion", "psionic", "blood_master", "murgol", "summoner")):
            return "npc/humanoid_yeek_mindslayer.png"
        return "npc/humanoid_yeek_wayist.png"

    # Human (default)
    if any(k in blob for k in ("cutpurse", "footpad")):
        return "npc/humanoid_human_cutpurse.png"
    if any(k in blob for k in ("bandit_lord", "bandit lord")):
        return "npc/humanoid_human_bandit_lord.png"
    if any(k in blob for k in ("assassin", "shadowblade", "sapper")):
        return "npc/humanoid_human_assassin.png"
    if any(k in blob for k in ("bandit", "ruffian", "mercenary", "brigand")):
        return "npc/humanoid_human_bandit.png"
    if "thief" in blob:
        return "npc/humanoid_human_thief.png"
    if "rogue" in blob or low_al in ("rogue", "roguemage"):
        return "npc/humanoid_human_rogue.png"
    if any(k in blob for k in ("paladin", "aeryn", "rodmour", "crusader", "aluin")):
        return "npc/humanoid_human_paladin.png"
    if any(k in blob for k in ("anorithil", "sun_mage", "sun-mage", "cleric", "priest")):
        return "npc/humanoid_human_anorithil.png"
    if any(k in blob for k in ("pyromancer", "alchemist", "fire_mage", "fryjia")):
        return "npc/humanoid_human_pyromancer.png"
    if any(k in blob for k in ("cryomancer", "ice_mage", "frost", "guardian_of_reality", "temporal", "chrono")):
        return "npc/humanoid_human_cryomancer.png"
    if any(k in blob for k in ("hexer", "blood_mage", "corruptor", "cultist", "reaver", "argoniel", "doomed")):
        return "npc/humanoid_human_cultist.png"
    if any(k in blob for k in ("geomancer", "tempest", "urkis", "linaniil", "archmage", "mage", "meranas", "sorcerer", "caster")) or low_al == "caster":
        return "npc/humanoid_human_geomancer.png"
    if any(k in blob for k in ("slinger", "skirmisher")) or low_al == "slinger":
        return "npc/humanoid_human_slinger.png"
    if any(k in blob for k in ("archer", "bowman", "ranger", "hunter")) or low_al == "archer":
        return "npc/humanoid_human_archer.png"
    if any(k in blob for k in ("berserker", "cursed", "ben_cruthdar", "lumberjack", "slave", "brawler", "thug", "wyrmic")) or low_al in ("zerker", "warriorwill"):
        return "npc/humanoid_human_berserker.png"
    if any(k in blob for k in ("guard", "watch", "patrol", "herald", "harno", "soldier", "farmer", "spectator", "porter", "merchant", "townsfolk", "melnela")):
        return "npc/humanoid_human_guard.png"
    return "npc/humanoid_human_warrior.png"


def scan_tome_humanoid_metadata(data_root: Path = TOME_DATA_ROOT) -> dict:
    """
    Scan ALL ToME4 Lua NPC definitions (general/npcs, zones/**/npcs.lua,
    encounters, events, quests, maps, talents) and build npc_metadata_map.json.
    """
    npc_files = sorted(
        list(data_root.glob("general/npcs/**/*.lua"))
        + list(data_root.glob("zones/**/npcs.lua"))
        + list(data_root.glob("zones/**/npcs/*.lua"))
    )

    global_bases: Dict[Tuple[str, str], dict] = {}
    file_entities: List[Tuple[str, List[dict]]] = []

    for f in npc_files:
        txt = f.read_text(encoding="utf-8", errors="ignore")
        rel = f.relative_to(data_root).as_posix()
        ents = [_parse_top_level_fields(b) for b in _extract_new_entities(txt)]
        file_entities.append((rel, ents))
        for e in ents:
            if "define_as" in e:
                global_bases[(rel, e["define_as"])] = e
                if rel.startswith("general/"):
                    global_bases[("GLOBAL", e["define_as"])] = e

    def resolve_field(rel: str, e: dict, key: str, seen=None):
        if key in e:
            return e[key]
        if "base" not in e:
            return None
        seen = set() if seen is None else seen
        bname = e["base"]
        if bname in seen:
            return None
        seen.add(bname)
        parent = global_bases.get((rel, bname)) or global_bases.get(("GLOBAL", bname))
        if not parent:
            return None
        return resolve_field(rel, parent, key, seen)

    entries: Dict[str, dict] = {}
    for rel, ents in file_entities:
        for e in ents:
            typ = resolve_field(rel, e, "type")
            sub = resolve_field(rel, e, "subtype") or ""
            name = e.get("name") or ""
            img = e.get("image")
            autolevel = resolve_field(rel, e, "autolevel") or ""
            aef = resolve_field(rel, e, "aef") or ""

            imgs: List[str] = []
            if img and img.startswith("npc/"):
                imgs.append(img)
            for mi in e.get("all_npc_imgs", []):
                if mi not in imgs:
                    imgs.append(mi)
            if not img and name and name != "unknown actor" and typ:
                auto_img = f"npc/{typ}_{_sanitize_tome_ident(sub or 'unknown')}_{_sanitize_tome_ident(name)}.png"
                imgs.append(auto_img)

            for im in imgs:
                if typ == "humanoid" or im.startswith("npc/humanoid"):
                    target = classify_humanoid_npc(im, sub, name, autolevel, aef)
                    entries[im] = {
                        "type": typ or "humanoid",
                        "subtype": sub,
                        "name": name,
                        "autolevel": autolevel,
                        "auto_equip_filter": aef,
                        "source": rel,
                        "target": target,
                    }

    # Also scan explicit npc/humanoid_*.png references in events, quests, encounters, maps, talents, achievements
    extra_globs = [
        "general/encounters/**/*.lua",
        "general/events/**/*.lua",
        "quests/**/*.lua",
        "maps/**/*.lua",
        "talents/**/*.lua",
        "chats/**/*.lua",
        "achievements/**/*.lua",
        "zones/**/zone.lua",
        "zones/**/grids.lua",
    ]
    for pat in extra_globs:
        for f in sorted(data_root.glob(pat)):
            txt = f.read_text(encoding="utf-8", errors="ignore")
            rel = f.relative_to(data_root).as_posix()
            for m in re.finditer(r'"(npc/humanoid[^"]+\.png)"', txt):
                im = m.group(1)
                if im not in entries:
                    target = classify_humanoid_npc(im, "", "", "", "")
                    entries[im] = {
                        "type": "humanoid",
                        "subtype": "",
                        "name": "",
                        "autolevel": "",
                        "auto_equip_filter": "",
                        "source": rel,
                        "target": target,
                    }

    return {
        "schema_version": 1,
        "generator": "tools/open-art/mod_classes_humanoids.py",
        "player_class_sprites": [s[0] for s in PLAYER_CLASS_SPECS],
        "humanoid_npc_sprites": [s[0] for s in HUMANOID_NPC_SPECS],
        "humanoid_npc_count": len(entries),
        "entries": dict(sorted(entries.items())),
    }


def write_npc_metadata_map(
    out_path: Path = METADATA_MAP_PATH,
    data_root: Path = TOME_DATA_ROOT,
) -> dict:
    meta = scan_tome_humanoid_metadata(data_root)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(meta, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    return meta


# ---------------------------------------------------------------------------
# Required Public Module Contract
# ---------------------------------------------------------------------------

def _render_player_class_sprite(
    vendor_root: Path,
    unit_rel: str,
    tc_range: tuple,
    grade_kw: dict,
    hsv_fn: Optional[Callable],
    max_h: int,
) -> Tuple[Image.Image, List[Path]]:
    p = find_wesnoth_unit(vendor_root, unit_rel)
    raw = Image.open(p).convert("RGBA")
    spr = recolor_wesnoth_tc(raw, tc_range)
    if hsv_fn is not None:
        spr = recolor_hsv_map(spr, hsv_fn)
    if grade_kw:
        spr = grade_rgba(spr, **grade_kw)
    tile = place_unit_in_tile(
        spr,
        canvas_size=(64, 64),
        foot_margin=8,
        max_w=56,
        max_h=max_h,
        shadow_rx=18,
        shadow_alpha=96,
        ring_fn=draw_hero_high_contrast_ring,
    )
    assert_zero_raw_magenta(tile, unit_rel)
    return tile, [p]


def _render_humanoid_npc_sprite(
    vendor_root: Path,
    unit_rel: str,
    tc_range: tuple,
    grade_kw: dict,
    hsv_fn: Optional[Callable],
    max_w: int,
    max_h: int,
    shadow_rx: int,
) -> Tuple[Image.Image, List[Path]]:
    p = find_wesnoth_unit(vendor_root, unit_rel)
    raw = Image.open(p).convert("RGBA")
    spr = recolor_wesnoth_tc(raw, tc_range)
    if hsv_fn is not None:
        spr = recolor_hsv_map(spr, hsv_fn)
    if grade_kw:
        spr = grade_rgba(spr, **grade_kw)
    tile = place_unit_in_tile(
        spr,
        canvas_size=(64, 64),
        foot_margin=5,
        max_w=max_w,
        max_h=max_h,
        shadow_rx=shadow_rx,
        shadow_alpha=94,
        ring_fn=None,
    )
    assert_zero_raw_magenta(tile, unit_rel)
    return tile, [p]


def build_all(save_asset_png, vendor_root: Path) -> dict:
    """
    Build all differentiated Player Class sprites (29) and Humanoid NPC sprites (34),
    saving each via save_asset_png and returning a preview dict of PIL Images.
    """
    vendor_root = Path(vendor_root)
    preview: Dict[str, Image.Image] = {}

    # 1. Player classes & race+class overrides
    for out_rel, unit_rel, tc_range, grade_kw, hsv_fn, max_h, desc in PLAYER_CLASS_SPECS:
        tile, srcs = _render_player_class_sprite(
            vendor_root, unit_rel, tc_range, grade_kw, hsv_fn, max_h
        )
        save_asset_png(
            tile,
            out_rel,
            category="player",
            origin="derived_vendor",
            sources=srcs,
            modifications=desc,
        )
        preview[out_rel] = tile

    # 2. Humanoid NPCs (NO hero ring, cool ground shadow, zero TC magenta)
    for out_rel, unit_rel, tc_range, grade_kw, hsv_fn, max_w, max_h, shadow_rx, desc in HUMANOID_NPC_SPECS:
        tile, srcs = _render_humanoid_npc_sprite(
            vendor_root, unit_rel, tc_range, grade_kw, hsv_fn, max_w, max_h, shadow_rx
        )
        save_asset_png(
            tile,
            out_rel,
            category="npc",
            origin="derived_vendor",
            sources=srcs,
            modifications=desc,
        )
        preview[out_rel] = tile

    # Ensure npc_metadata_map.json is fresh alongside build
    if TOME_DATA_ROOT.is_dir():
        write_npc_metadata_map(METADATA_MAP_PATH, TOME_DATA_ROOT)

    return preview


def get_exact_npc_aliases() -> dict:
    """
    Return exact NPC alias mappings (image_path -> humanoid sprite path) derived
    from npc_metadata_map.json (generating it on-the-fly if absent).
    """
    if METADATA_MAP_PATH.is_file():
        meta = json.loads(METADATA_MAP_PATH.read_text(encoding="utf-8"))
    else:
        meta = scan_tome_humanoid_metadata(TOME_DATA_ROOT)

    aliases: Dict[str, str] = {}
    for img_path, rec in meta.get("entries", {}).items():
        target = rec.get("target")
        if not target or target == img_path:
            continue
        if img_path in PROTECTED_DEDICATED_NPCS or img_path in OWNED_HUMANOID_NPCS:
            continue
        aliases[img_path] = target
    return aliases


# ---------------------------------------------------------------------------
# Visual QA Preview Sheet (--preview)
# ---------------------------------------------------------------------------

def _make_bg_tile(kind: str) -> Image.Image:
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 255))
    px = im.load()
    for y in range(64):
        for x in range(64):
            n = ((x * 37 + y * 73) ^ (x * 13 - y * 29)) & 15
            if kind == "grass":
                r = 66 + (n % 7) * 2
                g = 104 + (n % 9) * 2
                b = 52 + (n % 5) * 2
            else:
                # Dark dungeon stone (like Kor'Pul / Dreadfell)
                v = 48 + (n % 7) * 2
                if y % 16 == 0 or ((x + (y // 16) * 16) % 32 == 0):
                    v -= 10
                r, g, b = v, v + 2, v + 8
            px[x, y] = (r, g, b, 255)
    return im


def render_qa_preview(vendor_root: Path = DEFAULT_VENDOR_ROOT, out_path: Path = QA_PREVIEW_PATH) -> Path:
    grass_bg = _make_bg_tile("grass")
    stone_bg = _make_bg_tile("stone")

    players: List[Tuple[str, Image.Image]] = []
    for out_rel, unit_rel, tc_range, grade_kw, hsv_fn, max_h, _ in PLAYER_CLASS_SPECS:
        tile, _ = _render_player_class_sprite(vendor_root, unit_rel, tc_range, grade_kw, hsv_fn, max_h)
        label = out_rel.replace("player/class_", "").replace(".png", "")
        players.append((label, tile))

    npcs: List[Tuple[str, Image.Image]] = []
    for out_rel, unit_rel, tc_range, grade_kw, hsv_fn, max_w, max_h, shadow_rx, _ in HUMANOID_NPC_SPECS:
        tile, _ = _render_humanoid_npc_sprite(vendor_root, unit_rel, tc_range, grade_kw, hsv_fn, max_w, max_h, shadow_rx)
        label = out_rel.replace("npc/humanoid_", "").replace(".png", "")
        npcs.append((label, tile))

    cols = 8
    cell_w = 148  # 64 (grass) + 64 (stone) + padding
    cell_h = 92   # 64 sprite + label
    pad = 16
    header_h = 34

    p_rows = math.ceil(len(players) / cols)
    n_rows = math.ceil(len(npcs) / cols)

    W = pad * 2 + cols * cell_w
    H = pad * 2 + header_h + p_rows * cell_h + 24 + header_h + n_rows * cell_h

    sheet = Image.new("RGBA", (W, H), (22, 24, 32, 255))
    draw = ImageDraw.Draw(sheet)

    def draw_section(title: str, items: List[Tuple[str, Image.Image]], y0: int) -> int:
        draw.rectangle([pad, y0, W - pad, y0 + 26], fill=(38, 42, 56, 255))
        draw.text((pad + 10, y0 + 7), title, fill=(255, 224, 128, 255))
        y_start = y0 + header_h
        for idx, (label, spr) in enumerate(items):
            r = idx // cols
            c = idx % cols
            x = pad + c * cell_w
            y = y_start + r * cell_h
            g_cell = grass_bg.copy()
            g_cell.alpha_composite(spr, (0, 0))
            s_cell = stone_bg.copy()
            s_cell.alpha_composite(spr, (0, 0))
            sheet.alpha_composite(g_cell, (x + 6, y + 4))
            sheet.alpha_composite(s_cell, (x + 74, y + 4))
            draw.rectangle([x + 6, y + 4, x + 70, y + 68], outline=(64, 70, 88, 255))
            draw.rectangle([x + 74, y + 4, x + 138, y + 68], outline=(64, 70, 88, 255))
            draw.text((x + 8, y + 72), label[:21], fill=(230, 234, 244, 255))
        return y_start + math.ceil(len(items) / cols) * cell_h

    y_after_p = draw_section(
        f"PLAYER CLASS & RACE HERO SPRITES ({len(players)} total - grass | stone, high-contrast gold-charcoal ring)",
        players,
        pad,
    )
    draw_section(
        f"HUMANOID NPC VARIETY ({len(npcs)} total - grass | stone, cool shadow, NO hero ring)",
        npcs,
        y_after_p + 20,
    )

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, "PNG", optimize=True)
    return out_path


def main() -> None:
    parser = argparse.ArgumentParser(description="Subagent D: Player Classes & Humanoid NPCs")
    parser.add_argument("--preview", action="store_true", help="Render QA preview sheet & refresh npc_metadata_map.json")
    parser.add_argument("--vendor-root", type=Path, default=DEFAULT_VENDOR_ROOT)
    args = parser.parse_args()

    meta = write_npc_metadata_map(METADATA_MAP_PATH, TOME_DATA_ROOT)
    aliases = get_exact_npc_aliases()
    print(f"Wrote {METADATA_MAP_PATH} ({meta['humanoid_npc_count']} humanoid NPCs scanned, {len(aliases)} exact aliases)")

    if args.preview:
        out = render_qa_preview(args.vendor_root, QA_PREVIEW_PATH)
        print(f"Rendered QA preview sheet: {out} ({len(PLAYER_CLASS_SPECS)} players, {len(HUMANOID_NPC_SPECS)} humanoids)")


if __name__ == "__main__":
    main()
