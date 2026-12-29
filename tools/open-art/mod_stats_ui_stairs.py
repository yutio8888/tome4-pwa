#!/usr/bin/env python3
"""
ToME Open Art Pack — Stats, Tactical UI Frames & Stairs/Exits Module
====================================================================
Standalone modular asset builder addressing:
  - Issue #1: 6 core stat icons (stats/*.png) rendered strictly from
              tools/open-art/stats_recipes.json + vendored game-icons.net SVGs
              (ZERO proprietary pixel dependency at runtime).
  - Issue #3: All 35 tactical faction frames (*tactical_*.png) with guaranteed
              ZERO HP-bar occlusion across side, alt_side, small (bottom),
              alt_down (bottom), and big-frame modes (64x64, 128x128 for *_powerful).
  - Issue #9: Crisp, unmistakable 1:1 original dungeon stairs (stair_down,
              stair_up), sunlit wilderness/worldmap exit (stair_up_wild,
              worldmap), and directional trail signposts (way_next_2/4/6/8).

Module contract:
  build_all(save_asset_png, vendor_root: Path) -> dict

Standalone QA preview:
  python3 tools/open-art/mod_stats_ui_stairs.py --preview
  -> tools/open-art/qa/qa_mod_stats_ui_stairs.png
"""

from __future__ import annotations

import argparse
import io
import json
import math
import re
import subprocess
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageFilter, ImageFont

# ---------------------------------------------------------------------------
# Constants & Safety Audits
# ---------------------------------------------------------------------------

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
DEFAULT_VENDOR_ROOT = REPO_ROOT / "tools" / "open-art" / "vendor"
STATS_RECIPES_PATH = SCRIPT_DIR / "stats_recipes.json"
DEFAULT_QA_PATH = SCRIPT_DIR / "qa" / "qa_mod_stats_ui_stairs.png"

TILE_SIZE = 64
STAT_INNER_SVG_SIZE = 58
STAT_FRAME_RGB = (38, 43, 54)  # #262b36 — matches render_icons.py
BG_PATH_RE = re.compile(r'<path\s+d="M0 0h512v512H0z"\s*/?>')

# Official Battle for Wesnoth 19-color magenta team-color palette (must NEVER appear)
WESNOTH_TC_MAGENTA_HEX = [
    "F49AC1", "3F0016", "55002A", "690039", "7B0045", "8C0051", "9E005D",
    "B10069", "C30074", "D6007F", "EC008C", "EE3D96", "EF5BA1", "F172AC",
    "F287B6", "F6ADCD", "F8C1D9", "FAD5E5", "FDE9F1",
]
WESNOTH_TC_MAGENTA = {
    (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))
    for h in WESNOTH_TC_MAGENTA_HEX
}


def clamp_u8(v: float) -> int:
    return 0 if v <= 0.0 else (255 if v >= 255.0 else int(round(v)))


def hash_f(x: int, y: int, s: int = 19) -> float:
    n = ((x * 374761393) + (y * 668265263) + (s * 1442695041)) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535.0


def assert_zero_raw_magenta(img: Image.Image, label: str) -> None:
    im = img.convert("RGBA")
    px = im.load()
    w, h = im.size
    hits = 0
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 0 and (r, g, b) in WESNOTH_TC_MAGENTA:
                hits += 1
    if hits > 0:
        raise AssertionError(f"[{label}] Found {hits} raw Wesnoth magenta TC pixels!")


def apply_tinted_outline(
    img: Image.Image,
    outline_dark: Tuple[int, int, int] = (26, 24, 24),
    outline_lit: Tuple[int, int, int] = (54, 50, 46),
    alpha_thresh: int = 96,
    outline_alpha: int = 238,
) -> Image.Image:
    """Crisp 1px directional tinted pixel-art outline (lit top-left, dark bottom-right)."""
    src = img.convert("RGBA")
    w, h = src.size
    spx = src.load()
    out = src.copy()
    opx = out.load()
    dirs = [(-1, 0), (1, 0), (0, -1), (0, 1)]
    for y in range(h):
        for x in range(w):
            if spx[x, y][3] >= alpha_thresh:
                continue
            has_n = False
            lit_votes = 0
            for dx, dy in dirs:
                nx, ny = x + dx, y + dy
                if 0 <= nx < w and 0 <= ny < h and spx[nx, ny][3] >= alpha_thresh:
                    has_n = True
                    # Neighbor is below/right -> this outline pixel sits on top/left (lit)
                    if dx > 0 or dy > 0:
                        lit_votes += 1
            if has_n:
                col = outline_lit if lit_votes > 0 else outline_dark
                opx[x, y] = (col[0], col[1], col[2], outline_alpha)
    return out


def make_soft_shadow(
    w: int,
    h: int,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    alpha: int = 72,
    blur_radius: float = 2.2,
    color: Tuple[int, int, int] = (20, 18, 30),
) -> Image.Image:
    sh = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(sh)
    d.ellipse([cx - rx, cy - ry, cx + rx, cy + ry], fill=(*color, alpha))
    return sh.filter(ImageFilter.GaussianBlur(radius=blur_radius))


# ---------------------------------------------------------------------------
# ISSUE #1: 6 Core Stat Icons (Zero Proprietary Dependencies)
# ---------------------------------------------------------------------------

def _rasterize_svg_alpha_centered(
    svg_path: Path,
    size: int = TILE_SIZE,
    inner_size: int = STAT_INNER_SVG_SIZE,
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
    inner_a = im.getchannel("A")
    canvas = Image.new("L", (size, size), 0)
    off = (size - inner_size) // 2
    canvas.paste(inner_a, (off, off))
    return canvas


def render_stat_icon_from_recipe(recipe: dict, vendor_root: Path) -> Tuple[Image.Image, Path]:
    """
    Render a 64x64 RGBA stat icon strictly from pure numeric stats_recipes.json
    and vendored game-icons.net SVG. Matches render_icons.py style exactly.
    """
    svg_path = vendor_root / "game-icons-full" / recipe["svg_relpath"]
    if not svg_path.is_file():
        raise FileNotFoundError(f"Missing vendored stat SVG: {svg_path}")

    size = TILE_SIZE
    alpha = _rasterize_svg_alpha_centered(svg_path, size=size, inner_size=STAT_INNER_SVG_SIZE)
    if recipe.get("flip_h"):
        alpha = alpha.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    rot_deg = int(recipe.get("rot_deg", 0))
    if rot_deg:
        alpha = alpha.rotate((360 - rot_deg) % 360)

    top_rgb = tuple(int(c) for c in recipe["top_rgb"])
    bot_rgb = tuple(int(c) for c in recipe["bot_rgb"])
    bg_base = tuple(int(c) for c in recipe.get("bg_rgb", (8, 9, 12)))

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

    avg_r = 0.5 * (top_rgb[0] + bot_rgb[0])
    avg_g = 0.5 * (top_rgb[1] + bot_rgb[1])
    avg_b = 0.5 * (top_rgb[2] + bot_rgb[2])
    bg_center = (
        bg_base[0] + min(30.0, avg_r * 0.13),
        bg_base[1] + min(30.0, avg_g * 0.13),
        bg_base[2] + min(34.0, avg_b * 0.14),
    )

    out = bytearray(size * size * 4)
    cx = (size - 1) * 0.5
    cy = (size - 1) * 0.5
    max_r = math.hypot(cx, cy)
    y_span = float(y_max - y_min)
    fr_f, fg_f, fb_f = STAT_FRAME_RGB

    for y in range(size):
        t = (y - y_min) / y_span
        t = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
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

            d = math.hypot(x - cx, y - cy) / max_r
            w_c = max(0.0, 1.0 - d)
            w_c = w_c * w_c
            br = bg_base[0] + (bg_center[0] - bg_base[0]) * w_c
            bg = bg_base[1] + (bg_center[1] - bg_base[1]) * w_c
            bb = bg_base[2] + (bg_center[2] - bg_base[2]) * w_c

            a_u8 = a_bytes[row + x]
            if a_u8 == 0:
                out[off] = clamp_u8(br)
                out[off + 1] = clamp_u8(bg)
                out[off + 2] = clamp_u8(bb)
                out[off + 3] = 255
                continue

            a = a_u8 / 255.0
            fr, fg, fb = fr0, fg0, fb0

            # Subtle inner radial luminance boost so silhouettes pop warmly on dark UI
            center_lift = max(0.0, 1.0 - d * 1.15) * 0.14
            fr = min(255.0, fr + (255.0 - fr) * center_lift)
            fg = min(255.0, fg + (255.0 - fg) * center_lift)
            fb = min(255.0, fb + (255.0 - fb) * center_lift)

            # Crisp 1px top-left inner specular highlight on silhouette edge
            if a_u8 > 105:
                a_left = a_bytes[row + x - 1] / 255.0
                a_up = a_bytes[(y - 1) * size + x] / 255.0
                edge = a - min(a_left, a_up)
                if edge > 0.12:
                    spec = min(0.32, edge * 0.34)
                    fr = fr + (min(255.0, fr + 95.0) - fr) * spec
                    fg = fg + (min(255.0, fg + 95.0) - fg) * spec
                    fb = fb + (min(255.0, fb + 95.0) - fb) * spec

            r_i = clamp_u8(fr * a + br * (1.0 - a))
            g_i = clamp_u8(fg * a + bg * (1.0 - a))
            b_i = clamp_u8(fb * a + bb * (1.0 - a))
            if (r_i, g_i, b_i) in WESNOTH_TC_MAGENTA:
                b_i = min(255, b_i + 1)
            out[off] = r_i
            out[off + 1] = g_i
            out[off + 2] = b_i
            out[off + 3] = 255

    img = Image.frombytes("RGBA", (size, size), bytes(out))
    assert_zero_raw_magenta(img, recipe["output_relpath"])
    return img, svg_path


def build_all_stat_icons(
    save_asset_png: Optional[Callable],
    vendor_root: Path,
    recipes_path: Path = STATS_RECIPES_PATH,
) -> Dict[str, Image.Image]:
    data = json.loads(recipes_path.read_text(encoding="utf-8"))
    out: Dict[str, Image.Image] = {}
    for rec in data["recipes"]:
        rel = rec["output_relpath"]
        img, svg_path = render_stat_icon_from_recipe(rec, vendor_root)
        if save_asset_png is not None:
            save_asset_png(
                img,
                rel,
                category="stats",
                origin="derived_vendor",
                sources=[svg_path],
                modifications=(
                    f"64x64 framed classic-color stat icon from stats_recipes.json + "
                    f"game-icons.net {rec['svg_relpath']}"
                ),
            )
        out[rel] = img
    return out


# ---------------------------------------------------------------------------
# ISSUE #3: All 35 Tactical Faction Frames (ZERO HP-Bar Occlusion!)
# ---------------------------------------------------------------------------

# Faction palette table:
# (key, size, is_enemy_right, core_rgb, hi_rgb, dark_rgb, gold_accent, bold)
TACTICAL_FACTIONS: List[Tuple[str, int, bool, Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], bool, bool]] = [
    ("self",         64,  False, (74, 236, 114),  (174, 255, 192), (28, 146, 58),   False, False),
    ("friend",       64,  False, (68, 198, 248),  (170, 238, 255), (26, 116, 174),  False, False),
    ("neutral",      64,  False, (224, 214, 172), (252, 248, 224), (132, 122, 88),  False, False),
    ("enemy",        64,  True,  (238, 72, 64),   (255, 162, 150), (148, 30, 26),   False, False),
    ("enemy_strong", 64,  True,  (250, 152, 42),  (255, 216, 130), (164, 82, 14),   False, True),
    ("danger",       64,  True,  (226, 36, 92),   (255, 144, 174), (132, 16, 48),   True,  True),
    ("powerful",     128, False, (252, 206, 62),  (255, 246, 180), (166, 120, 18),  True,  True),
]

OUTLINE_DARK = (12, 14, 20, 238)
OUTLINE_SOFT = (16, 18, 26, 220)
GOLD_PIP = (255, 228, 118, 255)


def _fill_rect_scaled(px, sz: int, sc: int, x0: int, y0: int, x1: int, y1: int, rgba: Tuple[int, int, int, int]) -> None:
    """Fill inclusive 64px-grid rectangle [x0..x1, y0..y1] scaled cleanly by sc."""
    sx0 = max(0, x0 * sc)
    sy0 = max(0, y0 * sc)
    sx1 = min(sz - 1, (x1 + 1) * sc - 1)
    sy1 = min(sz - 1, (y1 + 1) * sc - 1)
    for y in range(sy0, sy1 + 1):
        for x in range(sx0, sx1 + 1):
            px[x, y] = rgba


def _lerp_rgb(c0: Tuple[int, int, int], c1: Tuple[int, int, int], t: float) -> Tuple[int, int, int]:
    t = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
    return (
        clamp_u8(c0[0] + (c1[0] - c0[0]) * t),
        clamp_u8(c0[1] + (c1[1] - c0[1]) * t),
        clamp_u8(c0[2] + (c1[2] - c0[2]) * t),
    )


def _assert_transparent_box(img: Image.Image, x0: int, y0: int, x1: int, y1: int, label: str) -> None:
    """Assert EVERY pixel in inclusive [x0..x1, y0..y1] has alpha == 0."""
    px = img.load()
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            if px[x, y][3] != 0:
                raise AssertionError(
                    f"[{label}] HP-bar occlusion at ({x},{y}): pixel={px[x, y]} inside clear slot [{x0}..{x1}, {y0}..{y1}]"
                )


def _render_side_tactical(
    sz: int,
    is_right: bool,
    core: Tuple[int, int, int],
    hi: Tuple[int, int, int],
    dark: Tuple[int, int, int],
    gold_accent: bool,
    bold: bool,
    flagpost: bool,
    label: str,
) -> Image.Image:
    """
    Side vertical tactical bezel (side_tactical_* and alt_side_tactical_*).
    - Left factions (self, friend, neutral, powerful): HP bar at x=1..4, y=2..61 -> 100% transparent!
      Bezel hugs x=0..10 only.
    - Right factions (enemy, enemy_strong, danger): HP bar at x=60..63, y=2..61 -> 100% transparent!
      Bezel hugs x=53..63 only.
    """
    sc = sz // 64
    img = Image.new("RGBA", (sz, sz), (0, 0, 0, 0))
    px = img.load()

    if not is_right:
        # ---- LEFT SIDE (friend >= 0): HP slot x=1..4, y=2..61 strictly clear ----
        # Outer left dark spine at x=0 (strictly outside x=1..4!)
        _fill_rect_scaled(px, sz, sc, 0, 0, 0, 63, OUTLINE_DARK)

        # Bold top & bottom faction corner brackets (y=0..2 & y=61..63, x=0..16) for instant 0.1s faction read!
        cap_x_end = 17 if (bold or flagpost) else 15
        _fill_rect_scaled(px, sz, sc, 0, 0, cap_x_end, 0, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, 1, 1, cap_x_end - 1, 1, (*hi, 255))
        _fill_rect_scaled(px, sz, sc, 5, 2, cap_x_end - 2, 2, (*core, 252))
        _fill_rect_scaled(px, sz, sc, cap_x_end, 1, cap_x_end, 2, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, 6, 3, cap_x_end - 2, 3, OUTLINE_DARK)

        _fill_rect_scaled(px, sz, sc, 0, 63, cap_x_end, 63, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, 1, 62, cap_x_end - 1, 62, (*core, 255))
        _fill_rect_scaled(px, sz, sc, 5, 61, cap_x_end - 2, 61, (*dark, 250))
        _fill_rect_scaled(px, sz, sc, cap_x_end, 61, cap_x_end, 62, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, 6, 60, cap_x_end - 2, 60, OUTLINE_DARK)

        # Vertical inner divider at x=5 (right beside the HP slot x=1..4)
        _fill_rect_scaled(px, sz, sc, 5, 2, 5, 61, OUTLINE_DARK)

        # Bold 2px faction bezel rail along x=6..7 + dark outer rim at x=8
        for gy in range(2, 62):
            t = (gy - 2) / 59.0
            c_left = hi if t < 0.35 else (core if t < 0.80 else dark)
            c_right = core if t < 0.75 else dark
            _fill_rect_scaled(px, sz, sc, 6, gy, 6, gy, (*c_left, 252))
            _fill_rect_scaled(px, sz, sc, 7, gy, 7, gy, (*c_right, 245))
        _fill_rect_scaled(px, sz, sc, 8, 3, 8, 60, OUTLINE_SOFT)

        # Subtle tactical 25% / 50% / 75% HP gauge tick pips along outer rail (x=8..9)
        for ty in (17, 32, 47):
            tick_col = hi if ty == 32 else core
            _fill_rect_scaled(px, sz, sc, 8, ty, 8, ty, (*tick_col, 250))
            _fill_rect_scaled(px, sz, sc, 9, ty, 9, ty, OUTLINE_DARK)

        # Crisp top-left faction banner pennant (x=8..14, y=2..11) — unmistakably BLUE/CYAN for Ally!
        pennant_widths = [7, 7, 6, 6, 5, 4, 3, 2, 1] if flagpost else [6, 5, 5, 4, 3, 2, 1]
        for idx_p, pw in enumerate(pennant_widths):
            gy = 2 + idx_p
            col_p = hi if idx_p < 2 else (core if idx_p < len(pennant_widths) - 2 else dark)
            _fill_rect_scaled(px, sz, sc, 8, gy, 8 + pw - 1, gy, (*col_p, 250))
            _fill_rect_scaled(px, sz, sc, 8 + pw, gy, 8 + pw, gy, OUTLINE_DARK)

        # Subtle gold corner pips for powerful/boss allies
        if gold_accent:
            _fill_rect_scaled(px, sz, sc, 6, 2, 8, 4, GOLD_PIP)
            _fill_rect_scaled(px, sz, sc, 6, 59, 8, 61, GOLD_PIP)

        # Hard guarantee: HP bar slot x=1..4, y=2..61 is 100% transparent!
        _assert_transparent_box(img, 1 * sc, 2 * sc, 5 * sc - 1, 62 * sc - 1, label)

    else:
        # ---- RIGHT SIDE (friend < 0): HP slot x=60..63, y=2..61 strictly clear ----
        cap_x_start = 46 if (bold or flagpost) else 48
        _fill_rect_scaled(px, sz, sc, cap_x_start, 0, 63, 0, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, cap_x_start + 1, 1, 62, 1, (*hi, 255))
        _fill_rect_scaled(px, sz, sc, cap_x_start + 2, 2, 58, 2, (*core, 252))
        _fill_rect_scaled(px, sz, sc, cap_x_start, 1, cap_x_start, 2, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, cap_x_start + 2, 3, 57, 3, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, 63, 1, 63, 1, OUTLINE_DARK)

        _fill_rect_scaled(px, sz, sc, cap_x_start, 63, 63, 63, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, cap_x_start + 1, 62, 62, 62, (*core, 255))
        _fill_rect_scaled(px, sz, sc, cap_x_start + 2, 61, 58, 61, (*dark, 250))
        _fill_rect_scaled(px, sz, sc, cap_x_start, 61, cap_x_start, 62, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, cap_x_start + 2, 60, 57, 60, OUTLINE_DARK)
        _fill_rect_scaled(px, sz, sc, 63, 62, 63, 62, OUTLINE_DARK)

        # Vertical inner divider at x=59 (immediately left of clear HP slot x=60..63)
        _fill_rect_scaled(px, sz, sc, 59, 2, 59, 61, OUTLINE_DARK)

        # Bold 2px faction bezel rail along x=56..58 + dark outer rim at x=55
        for gy in range(2, 62):
            t = (gy - 2) / 59.0
            c_in = hi if t < 0.35 else (core if t < 0.80 else dark)
            c_out = core if t < 0.75 else dark
            _fill_rect_scaled(px, sz, sc, 58, gy, 58, gy, (*c_in, 252))
            _fill_rect_scaled(px, sz, sc, 57, gy, 57, gy, (*c_out, 245))
        _fill_rect_scaled(px, sz, sc, 56, 3, 56, 60, OUTLINE_SOFT)

        # Subtle tactical 25% / 50% / 75% HP gauge tick pips along outer rail (x=54..55)
        for ty in (17, 32, 47):
            tick_col = hi if ty == 32 else core
            _fill_rect_scaled(px, sz, sc, 55, ty, 55, ty, (*tick_col, 250))
            _fill_rect_scaled(px, sz, sc, 54, ty, 54, ty, OUTLINE_DARK)

        # Crisp top-right hostile banner pennant (x=49..56, y=2..11) — unmistakably RED/ORANGE for Hostile!
        pennant_widths = [7, 7, 6, 6, 5, 4, 3, 2, 1] if flagpost else [6, 5, 5, 4, 3, 2, 1]
        for idx_p, pw in enumerate(pennant_widths):
            gy = 2 + idx_p
            col_p = hi if idx_p < 2 else (core if idx_p < len(pennant_widths) - 2 else dark)
            _fill_rect_scaled(px, sz, sc, 56 - pw + 1, gy, 56, gy, (*col_p, 250))
            _fill_rect_scaled(px, sz, sc, 56 - pw, gy, 56 - pw, gy, OUTLINE_DARK)

        # Gold corner warning pips for boss/danger enemies
        if gold_accent:
            _fill_rect_scaled(px, sz, sc, 55, 2, 57, 4, GOLD_PIP)
            _fill_rect_scaled(px, sz, sc, 55, 59, 57, 61, GOLD_PIP)

        # Hard guarantee: HP bar slot x=60..63, y=2..61 is 100% transparent!
        _assert_transparent_box(img, 60 * sc, 2 * sc, 64 * sc - 1, 62 * sc - 1, label)

    assert_zero_raw_magenta(img, label)
    return img


def _render_bottom_tactical(
    sz: int,
    core: Tuple[int, int, int],
    hi: Tuple[int, int, int],
    dark: Tuple[int, int, int],
    gold_accent: bool,
    bold: bool,
    flagpost: bool,
    label: str,
) -> Image.Image:
    """
    Bottom horizontal tactical bezel (small_tactical_* and alt_down_tactical_*).
    HP bar drawn at x=5..58, y=60..63 -> 100% transparent!
    Bezel sits cleanly in y=56..63 (plus small corner wings at y=53..55 for alt_down).
    """
    sc = sz // 64
    img = Image.new("RGBA", (sz, sz), (0, 0, 0, 0))
    px = img.load()

    # Left & right vertical end-caps hugging the HP bar slot (x=2..4 and x=59..61)
    _fill_rect_scaled(px, sz, sc, 2, 56, 2, 63, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 3, 57, 3, 62, (*core, 250))
    _fill_rect_scaled(px, sz, sc, 4, 59, 4, 63, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 2, 63, 4, 63, OUTLINE_DARK)

    _fill_rect_scaled(px, sz, sc, 61, 56, 61, 63, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 60, 57, 60, 62, (*core, 250))
    _fill_rect_scaled(px, sz, sc, 59, 59, 59, 63, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 59, 63, 61, 63, OUTLINE_DARK)

    # Horizontal upper bezel rail (y=56..59, x=2..61) right above the HP bar
    _fill_rect_scaled(px, sz, sc, 2, 56, 61, 56, OUTLINE_SOFT)
    _fill_rect_scaled(px, sz, sc, 3, 59, 60, 59, OUTLINE_DARK)
    for gx in range(3, 61):
        u = abs((gx - 31.5) / 28.5)
        c_top = _lerp_rgb(hi, core, u * 0.72)
        c_bot = _lerp_rgb(core, dark, u * 0.45)
        _fill_rect_scaled(px, sz, sc, gx, 57, gx, 57, (*c_top, 246))
        _fill_rect_scaled(px, sz, sc, gx, 58, gx, 58, (*c_bot, 240))

    # End-cap upward corner accents for bold or alt_down flagpost cradle
    if flagpost or bold:
        wing_h = 3 if flagpost else 2
        for dy in range(wing_h):
            wy = 55 - dy
            wlen = (5 - dy) if flagpost else (3 - dy)
            _fill_rect_scaled(px, sz, sc, 2, wy, 2, wy, OUTLINE_DARK)
            _fill_rect_scaled(px, sz, sc, 3, wy, 2 + wlen, wy, (*hi, 246))
            _fill_rect_scaled(px, sz, sc, 3 + wlen, wy, 3 + wlen, wy, OUTLINE_DARK)

            _fill_rect_scaled(px, sz, sc, 61, wy, 61, wy, OUTLINE_DARK)
            _fill_rect_scaled(px, sz, sc, 61 - wlen, wy, 60, wy, (*hi, 246))
            _fill_rect_scaled(px, sz, sc, 60 - wlen, wy, 60 - wlen, wy, OUTLINE_DARK)

    if gold_accent:
        _fill_rect_scaled(px, sz, sc, 3, 57, 4, 58, GOLD_PIP)
        _fill_rect_scaled(px, sz, sc, 59, 57, 60, 58, GOLD_PIP)
        _fill_rect_scaled(px, sz, sc, 30, 57, 33, 57, GOLD_PIP)

    # Hard guarantee: HP bar slot x=5..58, y=60..63 is 100% transparent!
    _assert_transparent_box(img, 5 * sc, 60 * sc, 59 * sc - 1, 64 * sc - 1, label)
    assert_zero_raw_magenta(img, label)
    return img


def _render_big_tactical(
    sz: int,
    core: Tuple[int, int, int],
    hi: Tuple[int, int, int],
    dark: Tuple[int, int, int],
    gold_accent: bool,
    bold: bool,
    label: str,
) -> Image.Image:
    """
    Big square outer tactical frame (tactical_*.png).
    Clean hollow outer perimeter at 0..2 & 61..63 (scaled by sc):
      - 1px outer dark contrast outline at perimeter 0 & 63
      - 2px beveled faction color frame at 1..2 & 61..62
      - Entire interior [3..60, 3..60] 100% transparent so HP bars are unobstructed!
    """
    sc = sz // 64
    img = Image.new("RGBA", (sz, sz), (0, 0, 0, 0))
    px = img.load()

    # 1px dark contrast outer perimeter (0 and 63)
    _fill_rect_scaled(px, sz, sc, 0, 0, 63, 0, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 0, 63, 63, 63, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 0, 0, 0, 63, OUTLINE_DARK)
    _fill_rect_scaled(px, sz, sc, 63, 0, 63, 63, OUTLINE_DARK)

    # 2px beveled faction color border (1..2 and 61..62)
    # Top & Left lit edges
    _fill_rect_scaled(px, sz, sc, 1, 1, 62, 1, (*hi, 248))
    _fill_rect_scaled(px, sz, sc, 2, 2, 61, 2, (*core, 240))
    _fill_rect_scaled(px, sz, sc, 1, 1, 1, 62, (*hi, 248))
    _fill_rect_scaled(px, sz, sc, 2, 2, 2, 61, (*core, 240))

    # Bottom & Right shaded edges
    _fill_rect_scaled(px, sz, sc, 1, 62, 62, 62, (*dark, 248))
    _fill_rect_scaled(px, sz, sc, 2, 61, 61, 61, (*core, 240))
    _fill_rect_scaled(px, sz, sc, 62, 1, 62, 62, (*dark, 248))
    _fill_rect_scaled(px, sz, sc, 61, 2, 61, 61, (*core, 240))

    # Crisp corner jewel highlights inside the 1..2 border band (still zero interior pixels!)
    if gold_accent or bold:
        pip = GOLD_PIP if gold_accent else (*hi, 255)
        for cx0, cy0 in ((1, 1), (61, 1), (1, 61), (61, 61)):
            _fill_rect_scaled(px, sz, sc, cx0, cy0, cx0 + 1, cy0 + 1, pip)

    # Hard guarantee: entire interior [3..60, 3..60] is 100% transparent!
    _assert_transparent_box(img, 3 * sc, 3 * sc, 61 * sc - 1, 61 * sc - 1, label)
    assert_zero_raw_magenta(img, label)
    return img


def build_all_tactical_frames(save_asset_png: Optional[Callable]) -> Dict[str, Image.Image]:
    """Generate all 35 tactical faction frames (5 modes x 7 factions)."""
    out: Dict[str, Image.Image] = {}
    for key, sz, is_right, core, hi, dark, gold_accent, bold in TACTICAL_FACTIONS:
        specs = [
            (
                f"side_tactical_{key}.png",
                lambda s=sz, r=is_right, c=core, h=hi, d=dark, g=gold_accent, b=bold, k=key:
                    _render_side_tactical(s, r, c, h, d, g, b, flagpost=False, label=f"side_tactical_{k}.png"),
                f"Original {sz}x{sz} hollow vertical side tactical bezel ({key}, zero HP-bar overlap)",
            ),
            (
                f"alt_side_tactical_{key}.png",
                lambda s=sz, r=is_right, c=core, h=hi, d=dark, g=gold_accent, b=bold, k=key:
                    _render_side_tactical(s, r, c, h, d, g, b, flagpost=True, label=f"alt_side_tactical_{k}.png"),
                f"Original {sz}x{sz} hollow vertical flagpost side tactical bezel ({key}, zero HP-bar overlap)",
            ),
            (
                f"small_tactical_{key}.png",
                lambda s=sz, c=core, h=hi, d=dark, g=gold_accent, b=bold, k=key:
                    _render_bottom_tactical(s, c, h, d, g, b, flagpost=False, label=f"small_tactical_{k}.png"),
                f"Original {sz}x{sz} hollow horizontal bottom tactical bezel ({key}, zero HP-bar overlap)",
            ),
            (
                f"alt_down_tactical_{key}.png",
                lambda s=sz, c=core, h=hi, d=dark, g=gold_accent, b=bold, k=key:
                    _render_bottom_tactical(s, c, h, d, g, b, flagpost=True, label=f"alt_down_tactical_{k}.png"),
                f"Original {sz}x{sz} hollow horizontal flagpost bottom tactical bezel ({key}, zero HP-bar overlap)",
            ),
            (
                f"tactical_{key}.png",
                lambda s=sz, c=core, h=hi, d=dark, g=gold_accent, b=bold, k=key:
                    _render_big_tactical(s, c, h, d, g, b, label=f"tactical_{k}.png"),
                f"Original {sz}x{sz} hollow outer perimeter tactical frame ({key}, zero interior overlap)",
            ),
        ]
        for fname, fn, desc in specs:
            im = fn()
            if save_asset_png is not None:
                save_asset_png(
                    im,
                    fname,
                    category="ui",
                    origin="original_e21_1to1",
                    sources=(),
                    modifications=desc,
                )
            out[fname] = im
    return out


# ---------------------------------------------------------------------------
# ISSUE #9: Crisp Unmistakable Dungeon Stairs & Directional Forest/Worldmap Exits
# ---------------------------------------------------------------------------

def _draw_dressed_stone_block(
    px,
    w: int,
    h: int,
    x0: int,
    y0: int,
    x1: int,
    y1: int,
    seed: int,
    base_rgb: Tuple[float, float, float] = (146.0, 138.0, 126.0),
    round_pow: float = 4.2,
    lit_top: float = 1.22,
    lit_left: float = 1.12,
    shade_bot: float = 0.62,
    shade_right: float = 0.76,
) -> None:
    """Draw a hand-crafted beveled weathered stone block with subtle grain & mortar bevel."""
    cx = 0.5 * (x0 + x1)
    cy = 0.5 * (y0 + y1)
    rx = max(1.5, 0.5 * (x1 - x0) + 0.45)
    ry = max(1.5, 0.5 * (y1 - y0) + 0.45)
    for y in range(max(1, y0), min(h - 1, y1 + 1)):
        for x in range(max(1, x0), min(w - 1, x1 + 1)):
            nx = abs(x - cx) / rx
            ny = abs(y - cy) / ry
            if (nx ** round_pow) + (ny ** round_pow) > 1.06:
                continue
            grain = 0.90 + 0.20 * hash_f(x, y, seed)
            bevel = 1.0
            if y == y0:
                bevel = lit_top
            elif x == x0 and y < y1:
                bevel = lit_left
            elif y == y1:
                bevel = shade_bot
            elif x == x1:
                bevel = shade_right
            px[x, y] = (
                clamp_u8(base_rgb[0] * bevel * grain),
                clamp_u8(base_rgb[1] * bevel * grain),
                clamp_u8(base_rgb[2] * bevel * grain),
                255,
            )


def build_stair_down() -> Image.Image:
    """
    64x64 transparent RGBA open-entry descending dungeon stairs.
    3/4 diagonal top-left -> bottom-right descent:
      - Completely OPEN top-left entry (NO blocking front wall!).
      - 5 crisp descending stone steps narrowing & darkening downward into a
        pitch-black subterranean arched stairwell pit at bottom-right.
      - Weathered cut-stone back retaining wall (proving depth going DOWN) +
        low stepped side stone kerb + cool recessed shadow gradient.
    """
    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()

    # Stairwell diagonal geometry:
    # As y goes from 10 (open top-left entry) -> 52 (pitch-black underground mouth at bottom-right),
    # the stairwell sweeps diagonally down-right and narrows with depth!
    def pit_bounds(y: int) -> Tuple[int, int]:
        t = max(0.0, min(1.0, (y - 10.0) / 42.0))
        xl = int(round(10.0 + t * 18.0))
        xr = int(round(40.0 + t * 13.0))
        return xl, xr

    # 1. Fill deep recessed pit interior with near-pitch-black cool void
    for y in range(10, 54):
        xl, xr = pit_bounds(y)
        for x in range(xl, xr + 1):
            t = max(0.0, min(1.0, (y - 10.0) / 42.0))
            px[x, y] = (
                clamp_u8(16 - 10 * t),
                clamp_u8(18 - 11 * t),
                clamp_u8(24 - 13 * t),
                255,
            )

    # 2. Inner cutaway stone sidewall along the upper-right edge of the pit
    #    (Visible vertical masonry drop proves the stairwell cuts DOWN into the floor!)
    for y in range(10, 44):
        _, xr = pit_bounds(y)
        depth_t = (y - 10.0) / 34.0
        wall_w = 5 if y < 34 else max(2, 5 - (y - 34) // 3)
        for dx in range(wall_w):
            x = xr - dx
            if 0 <= x < W:
                # Shadowed vertical masonry courses stepping down into darkness
                course = ((y + 2) % 6) == 0
                joint = ((x + (y // 6) * 3) % 7) == 0
                shade = (0.74 - 0.44 * depth_t) * (0.68 if (course or joint) else 1.0)
                grain = 0.90 + 0.20 * hash_f(x, y, 307)
                px[x, y] = (
                    clamp_u8(122 * shade * grain),
                    clamp_u8(120 * shade * grain),
                    clamp_u8(126 * shade * grain),
                    255,
                )

    # 3. Five crisp descending stone steps narrowing & darkening into the underground pit!
    #    (sy, tread_h, riser_h, brightness, cool_shift)
    step_defs = [
        (10, 5, 2, 1.08, (1.03, 1.00, 0.95)),  # Step 1: bright open top-left entry
        (17, 5, 2, 0.86, (1.00, 0.99, 0.97)),  # Step 2
        (24, 4, 2, 0.64, (0.94, 0.95, 1.00)),  # Step 3
        (30, 4, 2, 0.44, (0.86, 0.90, 1.02)),  # Step 4
        (36, 4, 2, 0.26, (0.78, 0.84, 1.04)),  # Step 5: fading into abyss
    ]
    for si, (sy, th, rh, bright, tint) in enumerate(step_defs):
        crack_u = 0.34 + 0.17 * ((si * 3) % 3)
        for dy in range(th + rh):
            y = sy + dy
            xl, xr_pit = pit_bounds(y)
            # Leave visible cutaway inner sidewall on right (3-4px wide)
            xr = xr_pit - (4 if y < 34 else 2)
            span = max(1, xr - xl)
            is_riser = dy >= th
            is_nose = dy == th - 1
            is_crease = dy == 0 and si > 0
            for x in range(xl, xr + 1):
                u = (x - xl) / float(span)
                # Deeper shadow along right cutaway wall & slight shadow on left kerb
                ao = 1.0
                if u > 0.74:
                    ao *= 1.0 - 0.36 * ((u - 0.74) / 0.26)
                elif u < 0.14:
                    ao *= 0.82 + 0.18 * (u / 0.14)
                grain = 0.91 + 0.18 * hash_f(x, y, 71 + si * 11)
                wear = 1.06 - 0.10 * abs(u - 0.45)
                if is_riser:
                    # Drop-off vertical face going down (very dark shadow)
                    rmul = (0.34 if dy == th else 0.22) * bright * ao * grain
                    r = clamp_u8(138 * rmul * tint[0])
                    g = clamp_u8(134 * rmul * tint[1])
                    b = clamp_u8(132 * rmul * tint[2])
                else:
                    nose_boost = 1.24 if is_nose else (0.64 if is_crease else 1.0)
                    tmul = bright * ao * grain * wear * nose_boost
                    r = clamp_u8(162 * tmul * tint[0])
                    g = clamp_u8(154 * tmul * tint[1])
                    b = clamp_u8(140 * tmul * tint[2])
                    if abs(u - crack_u) < 0.04 and dy >= 1:
                        r, g, b = clamp_u8(r * 0.58), clamp_u8(g * 0.58), clamp_u8(b * 0.58)
                px[x, y] = (r, g, b, 255)

    # 4. Pitch-black subterranean tunnel arch mouth at bottom-right (y=41..55, x=28..53)
    arch_cx, arch_cy = 41.0, 50.0
    for y in range(40, 56):
        for x in range(28, 54):
            dx = (x - arch_cx) / 11.5
            dy = (y - arch_cy) / 9.0
            if y <= 50:
                if dx * dx + dy * dy <= 1.0:
                    # Pitch-black abyss with ultra-subtle deep blue-charcoal core
                    px[x, y] = (6, 7, 11, 255)
            elif 30 <= x <= 52 and y <= 54:
                px[x, y] = (5, 6, 9, 255)

    # 5. Low weathered stone kerb / balustrade along RIGHT (upper-right parapet) & LEFT (front-left curb)
    #    IMPORTANT: Top-left entry (x=10..39, y=8..10) stays 100% OPEN — ZERO blocking top wall!
    right_balustrade = [
        (39, 9,  46, 16, 11, (158, 150, 136)),
        (42, 17, 49, 24, 12, (150, 142, 128)),
        (45, 25, 52, 32, 13, (142, 134, 122)),
        (48, 33, 55, 40, 14, (134, 126, 116)),
        (50, 41, 57, 48, 15, (124, 118, 110)),
        (49, 49, 56, 55, 16, (112, 106, 100)),
    ]
    left_curb = [
        (5,  11, 11, 18, 21, (156, 148, 134)),
        (8,  19, 14, 26, 22, (148, 140, 126)),
        (12, 27, 18, 34, 23, (138, 130, 118)),
        (16, 35, 22, 42, 24, (128, 122, 112)),
        (20, 43, 27, 50, 25, (116, 110, 104)),
        (25, 50, 32, 55, 26, (106, 102, 96)),
    ]
    # Small vaulted stone lip right along bottom-right edge of the dark abyss
    arch_rim = [
        (33, 53, 41, 56, 31, (96, 92, 88)),
        (42, 53, 49, 56, 32, (88, 84, 82)),
    ]
    for b in right_balustrade + left_curb + arch_rim:
        _draw_dressed_stone_block(px, W, H, *b)

    # Subtle weathered open-entry bevel on Step 1's leading top edge (NO blocking wall!)
    for x in range(11, 39):
        grain = 0.94 + 0.12 * hash_f(x, 10, 41)
        px[x, 10] = (clamp_u8(186 * grain), clamp_u8(178 * grain), clamp_u8(162 * grain), 255)
        px[x, 9] = (clamp_u8(168 * grain), clamp_u8(160 * grain), clamp_u8(146 * grain), 210)

    # Subtle cool damp moss specks in two balustrade joints
    for mx, my in ((41, 15), (44, 23), (11, 18), (15, 26)):
        px[mx, my] = (68, 92, 52, 255)
        if mx + 1 < W:
            px[mx + 1, my] = (48, 68, 38, 255)

    img = apply_tinted_outline(img, outline_dark=(22, 22, 26), outline_lit=(54, 52, 50))
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    sh = make_soft_shadow(64, 64, 33, 53, 22, 7, alpha=68, blur_radius=2.2)
    out.alpha_composite(sh, (0, 0))
    out.alpha_composite(img, (0, 0))
    assert_zero_raw_magenta(out, "terrain/stair_down.png")
    return out


def build_stair_up() -> Image.Image:
    """
    64x64 transparent RGBA open-entry ascending dungeon stairs.
    Instantly distinguishable from stair_down even in peripheral vision:
      - Wide OPEN bottom approach step (NO bottom wall!).
      - 5 clearly rising stone steps climbing UPWARD into a bright warm golden
        sunlit landing & glowing open archway at the top.
      - Ascending stair-stepped stone side rails/piers rising cleanly upward
        with warm golden daylight spilling down across the top steps.
    """
    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()

    # Tapered ascending staircase: narrower at top sunlit doorway (x=20..43),
    # widening boldly toward open bottom approach (x=11..52)!
    def stair_bounds(y: int) -> Tuple[int, int]:
        t = max(0.0, min(1.0, (y - 14.0) / 42.0))
        xl = int(round(20.0 - t * 9.0))
        xr = int(round(43.0 + t * 9.0))
        return xl, xr

    # 1. Bright radiant warm golden sunlit landing / arched sky portal at top (y=7..21)
    for y in range(7, 22):
        for x in range(19, 45):
            dx = (x - 31.5) / 12.0
            dy = (y - 19.0) / 12.0
            if y < 19 and (dx * dx + dy * dy > 1.02):
                continue
            d_sun = math.hypot((x - 31.5) / 13.0, (y - 12.0) / 11.0)
            glow = max(0.0, 1.0 - d_sun * 0.72)
            r = clamp_u8(226 + 29 * glow)
            g = clamp_u8(198 + 52 * glow)
            b = clamp_u8(122 + 96 * glow)
            px[x, y] = (r, g, b, 255)

    # 2. Five bold ascending stone steps climbing upward toward daylight!
    #    Each step has a bright warm sunlit TREAD on top and a darker vertical RISER facing the viewer.
    steps = [
        (19, 5, 3, 1.32, (1.12, 1.06, 0.90)),  # Top step: bathed in warm golden sunlight!
        (27, 5, 3, 1.14, (1.07, 1.03, 0.93)),
        (35, 5, 3, 0.98, (1.02, 1.00, 0.95)),
        (43, 5, 3, 0.84, (0.98, 0.97, 0.95)),
        (51, 5, 2, 0.72, (0.94, 0.94, 0.94)),  # Bottom wide entry step: cool dungeon floor level
    ]
    for si, (sy, th, rh, bright, wtint) in enumerate(steps):
        crack_u = 0.28 + 0.22 * ((si * 2) % 3)
        for dy in range(th + rh):
            y = sy + dy
            if y >= 58:
                break
            xl, xr = stair_bounds(y)
            span = max(1, xr - xl)
            is_riser = dy >= th
            is_lip = dy == th - 1
            for x in range(xl, xr + 1):
                u = (x - xl) / float(span)
                # Warm bright sunlight concentrated down the center of the steps
                sun_beam = 1.12 - 0.20 * abs(u - 0.5)
                side_ao = 1.0
                if u < 0.14:
                    side_ao *= 0.76 + 0.24 * (u / 0.14)
                elif u > 0.86:
                    side_ao *= 0.76 + 0.24 * ((1.0 - u) / 0.14)
                grain = 0.91 + 0.18 * hash_f(x, y, 137 + si * 7)
                if is_riser:
                    # Distinct dark vertical front riser facing viewer -> unmistakable UPWARD climb!
                    rmul = (0.48 if dy == th else 0.34) * bright * side_ao * grain
                    r = clamp_u8(136 * rmul * wtint[0])
                    g = clamp_u8(126 * rmul * wtint[1])
                    b = clamp_u8(112 * rmul * wtint[2])
                else:
                    lip_mul = 1.18 if is_lip else 1.0
                    tmul = bright * side_ao * grain * sun_beam * lip_mul
                    r = clamp_u8(168 * tmul * wtint[0])
                    g = clamp_u8(156 * tmul * wtint[1])
                    b = clamp_u8(136 * tmul * wtint[2])
                    if abs(u - crack_u) < 0.035 and dy >= 1:
                        r, g, b = clamp_u8(r * 0.65), clamp_u8(g * 0.65), clamp_u8(b * 0.65)
                px[x, y] = (r, g, b, 255)

    # 3. Crisp stepped rising stone side rails + sunlit arch crown at top
    #    (NO bottom wall — wide open entry at bottom!)
    arch_crown = [
        (20, 4, 27, 9, 51, (182, 170, 144)),
        (28, 3, 35, 8, 52, (194, 182, 152)),
        (36, 4, 43, 9, 53, (176, 164, 140)),
    ]
    left_rail = [
        (14, 10, 20, 19, 61, (174, 164, 142)),
        (12, 20, 18, 28, 62, (162, 152, 134)),
        (10, 29, 16, 37, 63, (150, 142, 126)),
        (8,  38, 14, 46, 64, (138, 132, 120)),
        (6,  47, 12, 55, 65, (126, 120, 112)),
    ]
    right_rail = [
        (43, 10, 49, 19, 71, (164, 154, 136)),
        (45, 20, 51, 28, 72, (152, 144, 128)),
        (47, 29, 53, 37, 73, (140, 134, 120)),
        (49, 38, 55, 46, 74, (128, 122, 112)),
        (51, 47, 57, 55, 75, (118, 114, 106)),
    ]
    for b in arch_crown + left_rail + right_rail:
        _draw_dressed_stone_block(px, W, H, *b)

    img = apply_tinted_outline(img, outline_dark=(28, 26, 24), outline_lit=(68, 62, 52))

    # 4. Warm golden sunlit rays spilling gently down from the upper archway across top steps
    beam = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bd = ImageDraw.Draw(beam)
    bd.polygon([(23, 9), (40, 9), (47, 39), (16, 39)], fill=(255, 236, 154, 62))
    bd.polygon([(27, 9), (36, 9), (40, 31), (23, 31)], fill=(255, 248, 204, 52))
    beam = beam.filter(ImageFilter.GaussianBlur(radius=2.2))
    img.alpha_composite(beam, (0, 0))

    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    sh = make_soft_shadow(64, 64, 32, 56, 25, 6, alpha=68, blur_radius=2.2)
    out.alpha_composite(sh, (0, 0))
    out.alpha_composite(img, (0, 0))
    assert_zero_raw_magenta(out, "terrain/stair_up.png")
    return out


def build_stair_up_wild() -> Image.Image:
    """
    64x64 transparent RGBA wilderness / worldmap exit (stair_up_wild.png & worldmap.png).
    Sunlit cobblestone pathway leading through a mossy carved wooden/stone waygate
    with a warm golden sky/horizon glow — NO neon green blob, NO tombstone!
    """
    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()

    # 1. Warm golden sunlit horizon & sky glow visible ONLY inside the open wooden waygate frame
    #    (x=18..45, y=16..42) — warm cream-gold sky transitioning to sunlit distant golden hills!
    for y in range(16, 44):
        for x in range(18, 46):
            u = (x - 31.5) / 14.0
            # Gentle sunlit horizon hills silhouette near y=34..43
            hill_y = 35.5 + 2.4 * math.sin(u * 2.2 + 0.5) - 1.2 * math.cos(u * 3.8)
            if y < hill_y:
                # Warm golden sunlit sky (NOT green!)
                t = (y - 16.0) / max(1.0, hill_y - 16.0)
                sun_d = math.hypot((x - 31.5) / 11.0, (y - 25.0) / 10.0)
                sun = max(0.0, 1.0 - sun_d)
                r = clamp_u8(216 + 39 * sun + 20 * t)
                g = clamp_u8(184 + 62 * sun + 14 * t)
                b = clamp_u8(118 + 86 * sun - 18 * t)
                px[x, y] = (r, g, b, 245)
            else:
                # Warm hazy sunlit distant meadow/foothills in golden-ochre sage
                t = (y - hill_y) / max(1.0, 44.0 - hill_y)
                r = clamp_u8(152 - 22 * t)
                g = clamp_u8(146 - 20 * t)
                b = clamp_u8(84 - 16 * t)
                px[x, y] = (r, g, b, 245)

    # 2. Winding sunlit cobblestone pathway leading from bottom approach (y=58) through waygate (y=36)
    stones = [
        # (cx, cy, rx, ry, seed, warm_boost)
        (31, 39, 5, 2, 101, 1.12),
        (34, 42, 6, 2, 102, 1.08),
        (28, 43, 5, 2, 103, 1.05),
        (31, 46, 7, 3, 104, 1.04),
        (24, 48, 5, 2, 105, 0.96),
        (39, 48, 5, 2, 106, 0.94),
        (32, 51, 8, 3, 107, 1.00),
        (23, 53, 6, 3, 108, 0.92),
        (41, 53, 6, 2, 109, 0.90),
        (31, 56, 7, 2, 110, 0.94),
        (34, 59, 5, 2, 111, 0.90),
    ]
    for scx, scy, srx, sry, sseed, wmul in stones:
        for y in range(max(1, scy - sry), min(H - 1, scy + sry + 1)):
            for x in range(max(1, scx - srx), min(W - 1, scx + srx + 1)):
                nx = (x - scx) / float(srx + 0.3)
                ny = (y - scy) / float(sry + 0.3)
                if nx * nx + ny * ny > 1.0:
                    continue
                grain = 0.90 + 0.20 * hash_f(x, y, sseed)
                bevel = 1.14 if y == scy - sry else (0.72 if y == scy + sry else 1.0)
                px[x, y] = (
                    clamp_u8(178 * wmul * bevel * grain),
                    clamp_u8(164 * wmul * bevel * grain),
                    clamp_u8(132 * wmul * bevel * grain),
                    255,
                )

    # 3. Carved weathered oak waygate posts (left x=12..18, right x=45..51, y=15..44)
    def draw_timber(x0: int, y0: int, x1: int, y1: int, horiz: bool, seed: int):
        for y in range(max(1, y0), min(H - 1, y1 + 1)):
            for x in range(max(1, x0), min(W - 1, x1 + 1)):
                if horiz:
                    u = (y - y0) / max(1.0, float(y1 - y0))
                    grain = 0.88 + 0.24 * hash_f(x // 2, y, seed)
                else:
                    u = (x - x0) / max(1.0, float(x1 - x0))
                    grain = 0.88 + 0.24 * hash_f(x, y // 2, seed)
                # Lit top-left, shaded bottom-right
                light = 1.20 if u < 0.28 else (0.68 if u > 0.78 else 0.96)
                px[x, y] = (
                    clamp_u8(138 * light * grain),
                    clamp_u8(94 * light * grain),
                    clamp_u8(54 * light * grain),
                    255,
                )

    draw_timber(13, 15, 18, 43, horiz=False, seed=201)
    draw_timber(45, 15, 50, 43, horiz=False, seed=202)

    # Secondary crossbeam + gently arched overhanging rustic timber roof lintel (torii/waygate look!)
    draw_timber(10, 15, 53, 19, horiz=True, seed=203)
    # Pitched roof eaves beam above lintel (y=9..15, curving slightly upward at outer tips!)
    for x in range(7, 57):
        u = abs((x - 31.5) / 24.5)
        arch_lift = int(round((u ** 2.2) * 2.5))
        y_top = 10 - arch_lift + int(round(u * 1.2))
        y_bot = 15 - (arch_lift // 2)
        for y in range(y_top, y_bot + 1):
            t = (y - y_top) / max(1.0, float(y_bot - y_top))
            grain = 0.90 + 0.20 * hash_f(x // 2, y, 204)
            light = 1.22 if t < 0.35 else (0.65 if t > 0.75 else 0.95)
            px[x, y] = (
                clamp_u8(122 * light * grain),
                clamp_u8(82 * light * grain),
                clamp_u8(48 * light * grain),
                255,
            )

    # Small carved wooden waymarker crest centered on the top lintel (x=27..36, y=12..19)
    draw_timber(27, 13, 36, 19, horiz=False, seed=209)
    # Tiny golden compass-sun emblem inlaid on the waymarker plaque!
    for gx, gy in ((31, 15), (32, 15), (31, 16), (32, 16), (31, 14), (31, 17), (30, 16), (33, 16)):
        px[gx, gy] = (248, 212, 92, 255)

    # Forged dark-iron straps securing posts to crossbeam
    for bx in (13, 14, 15, 16, 17, 18, 45, 46, 47, 48, 49, 50):
        px[bx, 18] = (54, 58, 66, 255)
        px[bx, 19] = (34, 36, 42, 255)

    # 4. Weathered stone plinth bases anchoring both timber posts
    _draw_dressed_stone_block(px, W, H, 10, 41, 20, 52, 211, (148, 142, 130))
    _draw_dressed_stone_block(px, W, H, 43, 41, 53, 52, 212, (138, 132, 122))
    _draw_dressed_stone_block(px, W, H, 9,  49, 21, 54, 213, (132, 126, 116))
    _draw_dressed_stone_block(px, W, H, 42, 49, 54, 54, 214, (124, 118, 110))

    # 5. Small warm glowing travel lantern hanging inside the right post (x=41..44, y=20..26)
    px[42, 20] = (50, 52, 58, 255)
    px[42, 21] = (64, 66, 72, 255)
    for y in range(22, 26):
        for x in range(41, 44):
            px[x, y] = (255, 232, 136, 255) if (x == 42 and 23 <= y <= 24) else (228, 168, 62, 255)
    px[42, 26] = (62, 54, 42, 255)

    # 6. Subtle organic olive moss tufts tucked ONLY into natural stone/timber crevices
    moss_px = [
        (11, 41), (12, 41), (12, 42), (13, 42), (11, 43),
        (48, 41), (49, 41), (49, 42), (50, 42),
        (12, 10), (13, 10), (14, 11), (15, 11),
        (46, 10), (47, 10), (48, 11),
    ]
    for mx, my in moss_px:
        lit = (mx + my) % 2 == 0
        px[mx, my] = (92, 118, 52, 255) if lit else (58, 82, 36, 255)

    img = apply_tinted_outline(img, outline_dark=(26, 22, 18), outline_lit=(64, 54, 42))

    # Soft warm sunlit horizon glow radiating gently through the gateway
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([21, 18, 42, 37], fill=(255, 236, 152, 54))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=3.0))
    img.alpha_composite(glow, (0, 0))

    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    sh = make_soft_shadow(64, 64, 32, 55, 24, 6, alpha=70, blur_radius=2.2)
    out.alpha_composite(sh, (0, 0))
    out.alpha_composite(img, (0, 0))
    assert_zero_raw_magenta(out, "terrain/stair_up_wild.png")
    return out


def build_way_next(direction: int) -> Image.Image:
    """
    64x64 transparent RGBA directional trail signpost for ToME4 numpad exits:
      2 = South / Down
      4 = West  / Left
      6 = East  / Right
      8 = North / Up
    Weathered stone cairn base + carved oak signpost + bold golden-rimmed arrow
    pointing unmistakably in the exact direction!
    """
    if direction not in (2, 4, 6, 8):
        raise ValueError(f"Invalid way_next direction: {direction}")

    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()

    # 1. Sturdy carved oak signpost shaft (pokes cleanly above arrow board with beveled post cap!)
    post_x0, post_x1 = 29, 34
    post_y0 = 13 if direction in (4, 6) else (6 if direction == 2 else 14)
    post_y1 = 52
    for y in range(post_y0, post_y1 + 1):
        for x in range(post_x0, post_x1 + 1):
            u = (x - post_x0) / float(post_x1 - post_x0)
            grain = 0.88 + 0.24 * hash_f(x, y // 2, 401 + direction)
            light = 1.24 if y == post_y0 else (1.18 if u < 0.35 else (0.64 if u > 0.78 else 0.94))
            px[x, y] = (
                clamp_u8(128 * light * grain),
                clamp_u8(86 * light * grain),
                clamp_u8(48 * light * grain),
                255,
            )

    # 2. Compact weathered grey stone cairn base grounding the post (y=47..56)
    _draw_dressed_stone_block(px, W, H, 21, 49, 30, 56, 421 + direction, (142, 136, 126))
    _draw_dressed_stone_block(px, W, H, 32, 49, 42, 56, 422 + direction, (130, 124, 116))
    _draw_dressed_stone_block(px, W, H, 26, 46, 37, 53, 423 + direction, (152, 146, 134))

    # 3. Bold directional wooden arrow plaque with burnished gold rim + bright sunlit gold chevron!
    #    Build the directional arrow mask via polygon so every direction has razor-sharp symmetry!
    arrow_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ad = ImageDraw.Draw(arrow_layer)

    if direction == 6:  # East / Right ->
        outer_poly = [(12, 20), (36, 20), (36, 13), (56, 28), (36, 43), (36, 36), (12, 36)]
        inner_poly = [(15, 23), (39, 23), (39, 18), (51, 28), (39, 38), (39, 33), (15, 33)]
        chev_poly  = [(20, 26), (40, 26), (40, 22), (47, 28), (40, 34), (40, 30), (20, 30)]
    elif direction == 4:  # West / Left <-
        outer_poly = [(51, 20), (27, 20), (27, 13), (7, 28), (27, 43), (27, 36), (51, 36)]
        inner_poly = [(48, 23), (24, 23), (24, 18), (12, 28), (24, 38), (24, 33), (48, 33)]
        chev_poly  = [(43, 26), (23, 26), (23, 22), (16, 28), (23, 34), (23, 30), (43, 30)]
    elif direction == 8:  # North / Up ^
        outer_poly = [(24, 46), (24, 27), (16, 27), (32, 7), (48, 27), (40, 27), (40, 46)]
        inner_poly = [(27, 43), (27, 24), (21, 24), (32, 12), (43, 24), (37, 24), (37, 43)]
        chev_poly  = [(30, 39), (30, 23), (26, 23), (32, 16), (38, 23), (34, 23), (34, 39)]
    else:  # direction == 2: South / Down v
        outer_poly = [(24, 11), (24, 30), (16, 30), (32, 50), (48, 30), (40, 30), (40, 11)]
        inner_poly = [(27, 14), (27, 33), (21, 33), (32, 45), (43, 33), (37, 33), (37, 14)]
        chev_poly  = [(30, 18), (30, 34), (26, 34), (32, 41), (38, 34), (34, 34), (34, 18)]

    # Draw outer burnished gold rim
    ad.polygon(outer_poly, fill=(232, 178, 56, 255))
    # Draw rich warm carved oak interior panel
    ad.polygon(inner_poly, fill=(116, 72, 36, 255))
    # Draw bold bright sunlit gold arrow core
    ad.polygon(chev_poly, fill=(255, 236, 134, 255))

    # Add pixel-level beveling & warm wood/gold sheen to the arrow plaque
    apx = arrow_layer.load()
    for y in range(1, H - 1):
        for x in range(1, W - 1):
            r, g, b, a = apx[x, y]
            if a == 0:
                continue
            # Top-left lit gold rim vs bottom-right shaded bronze rim
            if r == 232 and g == 178:
                is_lit = (apx[x, y - 1][3] == 0) or (apx[x - 1, y][3] == 0)
                is_bot = (apx[x, y + 1][3] == 0) or (apx[x + 1, y][3] == 0)
                if is_lit:
                    apx[x, y] = (255, 226, 114, 255)
                elif is_bot:
                    apx[x, y] = (168, 114, 28, 255)
            elif r == 116 and g == 72:
                # Subtle horizontal/vertical wood grain inside plaque
                gr = 0.88 + 0.24 * hash_f(x // 2 if direction in (4, 6) else x, y if direction in (4, 6) else y // 2, 450 + direction)
                apx[x, y] = (clamp_u8(118 * gr), clamp_u8(74 * gr), clamp_u8(38 * gr), 255)
            elif r == 255 and g == 236:
                # Crisp white-gold top highlight on central arrow chevron
                if apx[x, y - 1] != (255, 236, 134, 255):
                    apx[x, y] = (255, 250, 202, 255)

    # Dark crisp separation border around the arrow plaque so it pops cleanly over the oak post
    arrow_layer = apply_tinted_outline(arrow_layer, outline_dark=(28, 20, 14), outline_lit=(58, 42, 24), outline_alpha=245)

    # Composite arrow plaque onto post & cairn, then add unified crisp outer silhouette outline
    img.alpha_composite(arrow_layer, (0, 0))
    img = apply_tinted_outline(img, outline_dark=(22, 18, 16), outline_lit=(52, 46, 38), outline_alpha=242)

    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    sh = make_soft_shadow(64, 64, 32, 55, 16, 5, alpha=68, blur_radius=2.0)
    out.alpha_composite(sh, (0, 0))
    out.alpha_composite(img, (0, 0))
    assert_zero_raw_magenta(out, f"terrain/way_next_{direction}.png")
    return out


def build_all_stairs_and_exits(save_asset_png: Optional[Callable]) -> Dict[str, Image.Image]:
    """Generate stair_down, stair_up, stair_up_wild, worldmap, and way_next_2/4/6/8."""
    st_down = build_stair_down()
    st_up = build_stair_up()
    st_wild = build_stair_up_wild()
    way_2 = build_way_next(2)
    way_4 = build_way_next(4)
    way_6 = build_way_next(6)
    way_8 = build_way_next(8)

    items = [
        ("terrain/stair_down.png", st_down, "1:1 original 64x64 open-entry descending dungeon stairs into dark archway"),
        ("terrain/stair_up.png", st_up, "1:1 original 64x64 open-entry ascending dungeon stairs into golden sunlit landing"),
        ("terrain/stair_up_wild.png", st_wild, "1:1 original 64x64 sunlit cobblestone trail & mossy timber/stone wilderness exit"),
        ("terrain/worldmap.png", st_wild, "1:1 original 64x64 sunlit cobblestone trail & mossy timber/stone worldmap exit"),
        ("terrain/way_next_2.png", way_2, "1:1 original 64x64 directional trail signpost pointing South/Down (2)"),
        ("terrain/way_next_4.png", way_4, "1:1 original 64x64 directional trail signpost pointing West/Left (4)"),
        ("terrain/way_next_6.png", way_6, "1:1 original 64x64 directional trail signpost pointing East/Right (6)"),
        ("terrain/way_next_8.png", way_8, "1:1 original 64x64 directional trail signpost pointing North/Up (8)"),
    ]
    out: Dict[str, Image.Image] = {}
    for rel, im, desc in items:
        if save_asset_png is not None:
            save_asset_png(
                im,
                rel,
                category="terrain",
                origin="original_e21_1to1",
                sources=(),
                modifications=desc,
            )
        out[rel] = im
    return out


# ---------------------------------------------------------------------------
# Public Module Entrypoint (Integration Contract)
# ---------------------------------------------------------------------------

def build_all(save_asset_png: Optional[Callable], vendor_root: Path = DEFAULT_VENDOR_ROOT) -> Dict[str, Image.Image]:
    """
    Build all 49 assets owned by Subagent A:
      - 6 core stat icons (stats/*.png)
      - 35 tactical faction frames (*tactical_*.png)
      - 8 dungeon stairs & directional exits (terrain/*.png)
    """
    vendor_root = Path(vendor_root)
    results: Dict[str, Image.Image] = {}
    results.update(build_all_stat_icons(save_asset_png, vendor_root))
    results.update(build_all_tactical_frames(save_asset_png))
    results.update(build_all_stairs_and_exits(save_asset_png))
    return results


# ---------------------------------------------------------------------------
# Standalone QA Preview Generator (--preview)
# ---------------------------------------------------------------------------

def _draw_simulated_hp_bar(
    tile: Image.Image,
    mode: str,
    is_enemy: bool,
    lp: float,
) -> Image.Image:
    """
    Simulate Actor.lua's exact core.display.drawQuad() HP bar rendering for 64x64 tiles!
    Color brackets mirror Actor.lua lines 1024-1035 / 1106-1117 / 1201-1225.
    """
    im = tile.copy().convert("RGBA")
    ov = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)

    if lp > 0.75:
        bg_c = (129, 180, 57, 128)
        fg_c = (50, 220, 77, 255)
    elif lp > 0.50:
        bg_c = (175, 175, 10, 128)
        fg_c = (240, 252, 35, 255)
    elif lp > 0.25:
        bg_c = (185, 88, 0, 128)
        fg_c = (255, 156, 21, 255)
    else:
        bg_c = (167, 55, 39, 128)
        fg_c = (235, 0, 0, 255)

    w, h = 64.0, 64.0
    if mode in ("side", "alt_side"):
        sx = w * 0.9375 if is_enemy else w * 0.015625
        dx = w * 0.0625 - (w * 0.015625)
        sy = h * 0.03125
        dy = h * 0.953125 - sy
        d.rectangle([int(round(sx)), int(round(sy)), int(round(sx + dx)) - 1, int(round(sy + dy)) - 1], fill=bg_c)
        fy0 = int(round(sy + dy * (1.0 - lp)))
        fy1 = int(round(sy + dy)) - 1
        d.rectangle([int(round(sx)), fy0, int(round(sx + dx)) - 1, fy1], fill=fg_c)
    elif mode in ("small", "alt_down"):
        sx = w * 0.078125
        dx = w * 0.90625 - sx
        sy = h * 0.9375
        dy = h * 0.984375 - sy
        d.rectangle([int(round(sx)), int(round(sy)), int(round(sx + dx)) - 1, int(round(sy + dy)) - 1], fill=bg_c)
        fx1 = max(int(round(sx)), int(round(sx + dx * lp)) - 1)
        d.rectangle([int(round(sx)), int(round(sy)), fx1, int(round(sy + dy)) - 1], fill=fg_c)
    else:  # big frame (small_frame_side variant: left vertical bar at x=3, w=6.4, y=3..61)
        dw = w * 0.1
        d.rectangle([3, 3, int(round(3 + dw)) - 1, 60], fill=bg_c)
        fy0 = int(round(3 + 58 * (1.0 - lp)))
        d.rectangle([3, fy0, int(round(3 + dw)) - 1, 60], fill=fg_c)

    im.alpha_composite(ov, (0, 0))
    return im


def _load_preview_bg_or_fallback(rel: str, fallback_rgb: Tuple[int, int, int]) -> Image.Image:
    p = REPO_ROOT / "game" / "modules" / "tome" / "data" / "gfx" / "open_art" / rel
    if p.is_file():
        im = Image.open(p).convert("RGBA")
        if im.size != (64, 64):
            im = im.resize((64, 64), Image.Resampling.LANCZOS)
        return im
    return Image.new("RGBA", (64, 64), (*fallback_rgb, 255))


def generate_qa_preview(assets: Dict[str, Image.Image], out_path: Path = DEFAULT_QA_PATH) -> Path:
    try:
        f_title = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 18)
        f_sub = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans.ttf", 12)
        f_sec = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 13)
        f_lbl = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", 11)
        f_mono = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSansMono.ttf", 10)
    except OSError:
        f_title = f_sub = f_sec = f_lbl = f_mono = ImageFont.load_default()

    grass_bg = _load_preview_bg_or_fallback("terrain/grass.png", (58, 92, 38))
    stone_bg = _load_preview_bg_or_fallback("terrain/floor_tile.png", (76, 80, 88))
    hero_spr = _load_preview_bg_or_fallback("player/cornac_male.png", (0, 0, 0))
    orc_spr = _load_preview_bg_or_fallback("npc/armored_skeleton_warrior.png", (0, 0, 0))

    W = 1120
    H = 820
    sheet = Image.new("RGB", (W, H), (14, 16, 22))
    d = ImageDraw.Draw(sheet)

    # Header
    d.rectangle([0, 0, W, 60], fill=(22, 26, 36))
    d.line([0, 59, W, 59], fill=(56, 66, 86), width=1)
    d.text((16, 10), "QA Sheet — Issue #1 Stats | Issue #3 Tactical Frames (Zero HP Overlap) | Issue #9 Stairs & Exits", fill=(242, 246, 252), font=f_title)
    d.text((16, 36), "49 assets total (6 stats from stats_recipes.json + 35 tactical frames + 8 stairs/exits) — 100% open art, zero raw Wesnoth magenta", fill=(168, 182, 206), font=f_sub)

    # ------------------------------------------------------------------
    # ROW 1: 6 Core Stat Icons (64x64 + 32x32 legibility preview)
    # ------------------------------------------------------------------
    y_r1 = 74
    d.text((16, y_r1), "ROW 1 — Issue #1: 6 Core Stat Icons (game-icons.net Shape + Classic Color Recipes, 64x64 & 32x32)", fill=(252, 214, 118), font=f_sec)
    stat_list = [
        ("STR", "stats/strength.png",     "lorc/muscle-up"),
        ("DEX", "stats/dexterity.png",    "lorc/foot-trip"),
        ("CON", "stats/constitution.png", "lorc/heart-drop"),
        ("MAG", "stats/magic.png",        "lorc/fission"),
        ("WIL", "stats/willpower.png",    "lorc/prayer"),
        ("CUN", "stats/cunning.png",      "lorc/cowled"),
    ]
    for i, (code, rel, svg_lbl) in enumerate(stat_list):
        cx = 16 + i * 182
        cy = y_r1 + 24
        d.rounded_rectangle([cx, cy, cx + 170, cy + 108], radius=6, fill=(22, 26, 36), outline=(48, 56, 74))
        d.text((cx + 8, cy + 6), f"{code} — {Path(rel).stem}", fill=(236, 240, 250), font=f_lbl)
        im64 = assets[rel]
        im32 = im64.resize((32, 32), Image.Resampling.LANCZOS)
        sheet.paste(im64.convert("RGB"), (cx + 10, cy + 24))
        d.rectangle([cx + 88, cy + 38, cx + 123, cy + 73], fill=(8, 9, 12), outline=(48, 56, 74))
        sheet.paste(im32.convert("RGB"), (cx + 90, cy + 40))
        d.text((cx + 92, cy + 24), "32px", fill=(142, 154, 178), font=f_mono)
        d.text((cx + 10, cy + 92), svg_lbl, fill=(168, 206, 240), font=f_mono)

    # ------------------------------------------------------------------
    # ROW 2: Tactical Frames Composited OVER 100%, 40%, 10% HP Bars
    # ------------------------------------------------------------------
    y_r2 = 224
    d.text((16, y_r2), "ROW 2 — Issue #3: Tactical Frames Over Simulated 100% / 40% / 10% HP Bars on Grass + Hero/Monster (ZERO Occlusion!)", fill=(252, 214, 118), font=f_sec)

    # Sub-row 2A: Side & Alt-Side (Left self/friend/powerful + Right enemy/strong/danger at 100%, 40%, 10% HP)
    tac_tests_a = [
        ("side self",          "side_tactical_self.png",         "side",     False, 1.00, hero_spr),
        ("side self",          "side_tactical_self.png",         "side",     False, 0.40, hero_spr),
        ("side self",          "side_tactical_self.png",         "side",     False, 0.10, hero_spr),
        ("alt_s friend",       "alt_side_tactical_friend.png",   "alt_side", False, 1.00, hero_spr),
        ("side powerful",      "side_tactical_powerful.png",     "side",     False, 0.40, hero_spr),
        ("side enemy",         "side_tactical_enemy.png",        "side",     True,  1.00, orc_spr),
        ("side strong",        "side_tactical_enemy_strong.png", "side",     True,  0.40, orc_spr),
        ("side danger",        "side_tactical_danger.png",       "side",     True,  0.10, orc_spr),
        ("alt_s danger",       "alt_side_tactical_danger.png",   "alt_side", True,  0.10, orc_spr),
    ]
    for i, (lbl, fname, mode, is_e, lp, spr) in enumerate(tac_tests_a):
        cx = 16 + i * 121
        cy = y_r2 + 24
        d.rounded_rectangle([cx, cy, cx + 113, cy + 120], radius=5, fill=(22, 26, 36), outline=(48, 56, 74))
        comp = grass_bg.copy()
        comp.alpha_composite(spr, (0, 0))
        comp = _draw_simulated_hp_bar(comp, mode, is_e, lp)
        ov = assets[fname]
        if ov.size != (64, 64):
            ov = ov.resize((64, 64), Image.Resampling.LANCZOS)
        comp.alpha_composite(ov, (0, 0))
        # Also show 1.5x zoom? No, crisp 1:1 64x64 + 2x inset would be huge; 64x64 centered is razor-sharp!
        sheet.paste(comp.convert("RGB"), (cx + 24, cy + 8))
        d.text((cx + 6, cy + 78), lbl[:17], fill=(230, 236, 246), font=f_mono)
        hp_tag = f"HP={int(lp*100)}% {'R' if is_e else 'L'}"
        d.text((cx + 6, cy + 94), hp_tag, fill=(142, 224, 152) if lp > 0.5 else ((252, 184, 84) if lp > 0.2 else (255, 110, 110)), font=f_mono)

    # Sub-row 2B: Bottom (small & alt_down) + Big frames at 100%, 40%, 10% HP
    tac_tests_b = [
        ("small self 100%",       "small_tactical_self.png",        "small",    False, 1.00, hero_spr),
        ("small enemy 40%",       "small_tactical_enemy.png",       "small",    True,  0.40, orc_spr),
        ("small danger 10%",      "small_tactical_danger.png",      "small",    True,  0.10, orc_spr),
        ("alt_dn friend",       "alt_down_tactical_friend.png",   "alt_down", False, 1.00, hero_spr),
        ("alt_dn strong",        "alt_down_tactical_enemy_strong.png", "alt_down", True, 0.40, orc_spr),
        ("alt_dn neutral",      "alt_down_tactical_neutral.png",  "alt_down", False, 0.10, hero_spr),
        ("big self 100%",         "tactical_self.png",              "big",      False, 1.00, hero_spr),
        ("big enemy 40%",         "tactical_enemy.png",             "big",      True,  0.40, orc_spr),
        ("big danger 10%",        "tactical_danger.png",            "big",      True,  0.10, orc_spr),
    ]
    for i, (lbl, fname, mode, is_e, lp, spr) in enumerate(tac_tests_b):
        cx = 16 + i * 121
        cy = y_r2 + 154
        d.rounded_rectangle([cx, cy, cx + 113, cy + 120], radius=5, fill=(22, 26, 36), outline=(48, 56, 74))
        comp = grass_bg.copy()
        comp.alpha_composite(spr, (0, 0))
        comp = _draw_simulated_hp_bar(comp, mode, is_e, lp)
        ov = assets[fname]
        if ov.size != (64, 64):
            ov = ov.resize((64, 64), Image.Resampling.LANCZOS)
        comp.alpha_composite(ov, (0, 0))
        sheet.paste(comp.convert("RGB"), (cx + 24, cy + 8))
        d.text((cx + 6, cy + 78), lbl[:17], fill=(230, 236, 246), font=f_mono)
        hp_tag = f"HP={int(lp*100)}% {mode}"
        d.text((cx + 6, cy + 94), hp_tag, fill=(142, 224, 152) if lp > 0.5 else ((252, 184, 84) if lp > 0.2 else (255, 110, 110)), font=f_mono)

    # ------------------------------------------------------------------
    # ROW 3: Stairs & Directional Exits on Dungeon Stone AND E2.1 Grass (1:1 + 2x Zoom)
    # ------------------------------------------------------------------
    y_r3 = 520
    d.text((16, y_r3), "ROW 3 — Issue #9: Dungeon Stairs & Directional Exits (Top: On Dungeon Stone / E2.1 Grass 1:1 | Bottom: 2x Crisp Zoom)", fill=(252, 214, 118), font=f_sec)

    stair_items = [
        ("stair_down",      "terrain/stair_down.png",    stone_bg, "On Stone"),
        ("stair_up",        "terrain/stair_up.png",      stone_bg, "On Stone"),
        ("stair_up_wild",   "terrain/stair_up_wild.png", grass_bg, "On Grass"),
        ("way_next_2 (S)",  "terrain/way_next_2.png",    grass_bg, "Down / S"),
        ("way_next_4 (W)",  "terrain/way_next_4.png",    grass_bg, "Left / W"),
        ("way_next_6 (E)",  "terrain/way_next_6.png",    grass_bg, "Right / E"),
        ("way_next_8 (N)",  "terrain/way_next_8.png",    grass_bg, "Up / N"),
    ]
    for i, (lbl, rel, bg_tile, sub) in enumerate(stair_items):
        cx = 16 + i * 156
        cy = y_r3 + 24
        d.rounded_rectangle([cx, cy, cx + 148, cy + 258], radius=6, fill=(22, 26, 36), outline=(48, 56, 74))
        d.text((cx + 8, cy + 6), lbl, fill=(238, 242, 252), font=f_lbl)
        d.text((cx + 8, cy + 22), sub, fill=(154, 174, 200), font=f_mono)

        # 1:1 composite on primary bg + 1:1 composite on alternate bg
        alt_bg = grass_bg if bg_tile is stone_bg else stone_bg
        c1 = bg_tile.copy()
        c1.alpha_composite(assets[rel], (0, 0))
        c2 = alt_bg.copy()
        c2.alpha_composite(assets[rel], (0, 0))
        sheet.paste(c1.convert("RGB"), (cx + 8, cy + 40))
        sheet.paste(c2.convert("RGB"), (cx + 76, cy + 40))

        # 2x Nearest-Neighbor zoom of primary composite so every pixel is easy to inspect!
        c1_2x = c1.resize((128, 128), Image.Resampling.NEAREST)
        sheet.paste(c1_2x.convert("RGB"), (cx + 10, cy + 114))
        d.rectangle([cx + 9, cy + 113, cx + 138, cy + 242], outline=(62, 72, 92))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, "PNG")
    return out_path


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Build or preview Subagent A assets (stats, tactical UI frames, stairs/exits)."
    )
    parser.add_argument(
        "--preview",
        action="store_true",
        help=f"Generate QA contact sheet at {DEFAULT_QA_PATH} (writes ZERO files into game/).",
    )
    parser.add_argument(
        "--qa-out",
        type=Path,
        default=DEFAULT_QA_PATH,
        help="Custom output path for the QA preview PNG.",
    )
    parser.add_argument(
        "--vendor-root",
        type=Path,
        default=DEFAULT_VENDOR_ROOT,
        help="Path to tools/open-art/vendor.",
    )
    args = parser.parse_args()

    if args.preview:
        assets = build_all(save_asset_png=None, vendor_root=args.vendor_root)
        qa_path = generate_qa_preview(assets, args.qa_out)
        print(f"Built {len(assets)} assets in memory (0 written to game/).")
        print(f"Saved QA preview: {qa_path}")
    else:
        print("Use --preview to render QA sheet, or import build_all(save_asset_png, vendor_root) during integration.")


if __name__ == "__main__":
    main()
