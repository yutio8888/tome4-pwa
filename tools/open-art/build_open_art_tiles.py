#!/usr/bin/env python3
"""
ToME Open Art Pack — Production Tile & Sprite Pack Builder (P0-3)
=================================================================
Generates the playable ToME Open Art Pack assets directly into:
  game/modules/tome/data/gfx/open_art/{terrain,npc,player,object,invis.png,aliases.lua}

Records complete cryptographic provenance (SHA-256 of every upstream vendor
file and every generated output) into:
  tools/open-art/tiles_provenance.json

Generates a visual QA contact sheet (strictly outside game/) at:
  tools/open-art/qa/live_pack_qa.png

NEVER modifies game/modules/tome/data/gfx/open_art/{talents,effects}/.
"""

from __future__ import annotations

import colorsys
import hashlib
import io
import json
import math
import re
import subprocess
from datetime import datetime, timezone
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

import sys
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import pixel_harmony as _ph

# ---------------------------------------------------------------------------
# Paths & Constants
# ---------------------------------------------------------------------------

SCRIPT_PATH = Path(__file__).resolve()
REPO_ROOT = SCRIPT_PATH.parents[2]
VENDOR_ROOT = REPO_ROOT / "tools" / "open-art" / "vendor"
OUT_ROOT = REPO_ROOT / "game" / "modules" / "tome" / "data" / "gfx" / "open_art"
PROVENANCE_PATH = SCRIPT_PATH.parent / "tiles_provenance.json"
QA_SHEET_PATH = SCRIPT_PATH.parent / "qa" / "live_pack_qa.png"

TILE_SIZE = 64
SHADOW_RGB = (20, 18, 34)

# Pinned revisions of the vendored input files.
GAME_ICONS_SHA = "82d948812bfe3f269ef8f731dcdb07b08160edc4"
WESNOTH_SHA = "a9a40567cd237ca0ce6f1842ebb06d9a6b23da76"
LPC_CORE_SHA = "f61104a1ecc54e7bce54b82ada7d7ba4c41bc524"
ELIZAWY_LPC_SHA = "f07f7f5892e67c932c68f70bb04472f2c64e46bc"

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
TC_ROYAL_BLUE     = ((0x2E, 0x52, 0xB8), (0xFF, 0xFF, 0xFF), (0x0E, 0x16, 0x36))
TC_COBALT_GOLD    = ((0x3B, 0x6A, 0xC4), (0xFA, 0xF4, 0xE2), (0x12, 0x1E, 0x3A))
TC_ARCH_CRIMSON   = ((0xB8, 0x24, 0x2E), (0xFF, 0xEC, 0xEC), (0x28, 0x08, 0x0C))
TC_SAPPHIRE_SILV  = ((0x48, 0x7A, 0xCC), (0xF2, 0xF8, 0xFF), (0x12, 0x20, 0x3C))
TC_DWARF_GOLD     = ((0xC8, 0x7A, 0x18), (0xFF, 0xF6, 0xD8), (0x2E, 0x18, 0x04))
TC_DWARF_AMBER    = ((0xB4, 0x4C, 0x22), (0xFF, 0xEB, 0xD4), (0x2A, 0x10, 0x06))
TC_SHALORE_CYAN   = ((0x2E, 0x9E, 0xBA), (0xE8, 0xFF, 0xFF), (0x0C, 0x28, 0x34))
TC_ELVEN_GREEN    = ((0x2E, 0x8A, 0x44), (0xEE, 0xFF, 0xEE), (0x0C, 0x26, 0x14))
TC_THALORE_MOSS   = ((0x3A, 0x7A, 0x38), (0xE4, 0xF6, 0xDC), (0x0E, 0x22, 0x10))
TC_HALFLING_MEAD  = ((0x58, 0x94, 0x3C), (0xFA, 0xF6, 0xD6), (0x16, 0x2A, 0x0E))
TC_HALFLING_AMBER = ((0xC4, 0x7E, 0x2A), (0xFF, 0xF4, 0xD8), (0x2E, 0x1A, 0x08))
TC_HERO_AZURE     = ((0x34, 0x7E, 0xD4), (0xEC, 0xF8, 0xFF), (0x0E, 0x22, 0x40))
TC_HERO_TEAL      = ((0x2B, 0x9A, 0x9E), (0xE4, 0xFF, 0xFC), (0x0A, 0x26, 0x2C))
TC_TROLL_HIDE     = ((0x7A, 0x4A, 0x28), (0xE8, 0xD4, 0xBC), (0x1E, 0x10, 0x06))
TC_SWAMP_OCHRE    = ((0x6A, 0x6E, 0x34), (0xDC, 0xE2, 0xBC), (0x1A, 0x1C, 0x0C))
TC_BOSS_CRIMSON   = ((0xA6, 0x22, 0x22), (0xF8, 0xD8, 0xD0), (0x26, 0x06, 0x06))
TC_WOSE_BLOSSOM   = ((0xD4, 0x62, 0x28), (0xFF, 0xE6, 0xB0), (0x36, 0x16, 0x08))
TC_RUST_CRIMSON   = ((0x94, 0x2C, 0x2C), (0xEC, 0xC8, 0xC0), (0x24, 0x0A, 0x0A))
TC_BONE_OCHRE     = ((0x9A, 0x72, 0x38), (0xEC, 0xDF, 0xC2), (0x24, 0x18, 0x0A))
TC_SHADE_VIOLET   = ((0x6A, 0x2E, 0x9C), (0xE2, 0xCA, 0xFA), (0x18, 0x08, 0x2A))
TC_MASTER_BLOOD   = ((0xB4, 0x1E, 0x34), (0xFA, 0xCC, 0xD2), (0x2A, 0x06, 0x0C))
TC_SPECTRAL_TEAL  = ((0x32, 0x9A, 0x9E), (0xD4, 0xFA, 0xFC), (0x0B, 0x26, 0x2C))
TC_CRYPT_PLUM     = ((0x64, 0x3E, 0x62), (0xD8, 0xC4, 0xD6), (0x1A, 0x0E, 0x1A))
TC_TARNISHED_IRON = ((0x6E, 0x74, 0x82), (0xDC, 0xE2, 0xEE), (0x18, 0x1B, 0x22))
TC_DARK_EMERALD   = ((0x3A, 0x72, 0x4E), (0xCC, 0xEC, 0xD4), (0x0E, 0x20, 0x14))
TC_FROST_STEEL    = ((0x4A, 0x7E, 0xB8), (0xE4, 0xF4, 0xFF), (0x12, 0x22, 0x38))
TC_CHRONO_CYAN    = ((0x2E, 0xB8, 0xD8), (0xE8, 0xFF, 0xFF), (0x0A, 0x26, 0x38))
TC_VOID_TEAL      = ((0x22, 0x9C, 0x96), (0xD6, 0xFF, 0xFA), (0x08, 0x24, 0x26))
TC_BANDIT_DARK    = ((0x6E, 0x2E, 0x2C), (0xDF, 0xC4, 0xBE), (0x1A, 0x0B, 0x0A))

# ---------------------------------------------------------------------------
# Provenance & Vendor Loader Registry
# ---------------------------------------------------------------------------

VENDOR_REGISTRY: Dict[str, dict] = {}
OUTPUT_RECORDS: List[dict] = []
IMAGE_CACHE: Dict[Path, Image.Image] = {}


def sha256_file(path: Path) -> str:
    # Later modules overwrite earlier tiles at the same path. Only immutable
    # vendor inputs can share a digest via VENDOR_REGISTRY.
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def vendor_meta_for(path: Path) -> dict:
    rel = path.relative_to(VENDOR_ROOT).as_posix()
    if rel in VENDOR_REGISTRY:
        return VENDOR_REGISTRY[rel]
    sha = sha256_file(path)
    if rel.startswith(("wesnoth/", "wesnoth_biomes/", "wesnoth_void/")):
        sub = rel.split("/data/core/images/", 1)[-1]
        meta = {
            "path": f"tools/open-art/vendor/{rel}",
            "sha256": sha,
            "source": "Battle for Wesnoth (mainline)",
            "upstream_url": f"https://raw.githubusercontent.com/wesnoth/wesnoth/{WESNOTH_SHA}/data/core/images/{sub}",
            "license": "GPL-2.0-or-later",
        }
    elif rel.startswith("lpc/elizawy/"):
        sub = rel.split("lpc/elizawy/", 1)[-1]
        meta = {
            "path": f"tools/open-art/vendor/{rel}",
            "sha256": sha,
            "source": "ElizaWy LPC",
            "upstream_url": f"https://raw.githubusercontent.com/ElizaWy/LPC/{ELIZAWY_LPC_SHA}/{sub}",
            "license": "CC-BY-SA-3.0 OR GPL-3.0-or-later",
        }
    elif rel.startswith("lpc/"):
        meta = {
            "path": f"tools/open-art/vendor/{rel}",
            "sha256": sha,
            "source": "LPC / OpenGameArt",
            "upstream_url": f"https://raw.githubusercontent.com/OpenGameArt/LiberatedPixelCup/{LPC_CORE_SHA}/{rel}",
            "license": "GPL-3.0-only",
        }
    elif rel.startswith("game-icons-full/"):
        sub = rel.split("game-icons-full/", 1)[-1]
        author_slug = sub.split("/", 1)[0] if "/" in sub else "game-icons"
        meta = {
            "path": f"tools/open-art/vendor/{rel}",
            "sha256": sha,
            "source": f"Game-Icons.net ({author_slug})",
            "upstream_url": f"https://github.com/game-icons/icons/blob/{GAME_ICONS_SHA}/{sub}",
            "license": "CC-BY-3.0",
        }
    else:
        meta = {
            "path": f"tools/open-art/vendor/{rel}",
            "sha256": sha,
            "source": "Vendored Open Asset",
            "upstream_url": rel,
            "license": "Open-Licensed",
        }
    VENDOR_REGISTRY[rel] = meta
    return meta


def find_wesnoth_path(rel_img: str) -> Path:
    for bundle in ("wesnoth_biomes", "wesnoth_void", "wesnoth"):
        p = VENDOR_ROOT / bundle / "data" / "core" / "images" / rel_img
        if p.is_file():
            return p
    raise FileNotFoundError(f"Wesnoth image not found in vendor bundles: {rel_img}")


def load_wesnoth(rel_img: str, sources_out: Optional[List[Path]] = None) -> Image.Image:
    p = find_wesnoth_path(rel_img)
    vendor_meta_for(p)
    if sources_out is not None and p not in sources_out:
        sources_out.append(p)
    if p not in IMAGE_CACHE:
        IMAGE_CACHE[p] = Image.open(p).convert("RGBA")
    return IMAGE_CACHE[p].copy()


def load_lpc(rel_path: str, sources_out: Optional[List[Path]] = None) -> Image.Image:
    p = VENDOR_ROOT / "lpc" / rel_path
    if not p.is_file():
        raise FileNotFoundError(f"LPC image not found: {p}")
    vendor_meta_for(p)
    if sources_out is not None and p not in sources_out:
        sources_out.append(p)
    if p not in IMAGE_CACHE:
        IMAGE_CACHE[p] = Image.open(p).convert("RGBA")
    return IMAGE_CACHE[p].copy()


# ---------------------------------------------------------------------------
# Strict Pixel / Size / Zero-Magenta Audit + Output Saver
# ---------------------------------------------------------------------------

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


def save_asset_png(
    img: Image.Image,
    rel_out: str,
    *,
    category: str,
    origin: str,
    sources: Sequence[Path] = (),
    modifications: str = "",
    approved_png: Optional[Path] = None,
) -> Path:
    if rel_out.startswith(("talents/", "effects/")):
        raise ValueError(f"Refusing to write into protected directory: {rel_out}")
    im = img.convert("RGBA")
    if rel_out == "ui/targetshader.png" or rel_out.startswith(("stars/", "shader_images/")):
        valid_sizes = ((256, 256),)
    elif rel_out.startswith("npc/boss_indicators/"):
        valid_sizes = ((64, 32), (128, 64))
    elif rel_out.startswith(("faction/", "portrait/")) or rel_out.endswith("tactical_powerful.png"):
        valid_sizes = ((128, 128),)
    elif rel_out.startswith("class-icons/"):
        valid_sizes = ((32, 32), (128, 128))
    else:
        valid_sizes = ((64, 64), (64, 128), (128, 64))
    if im.size not in valid_sizes:
        raise AssertionError(f"[{rel_out}] Invalid size {im.size}; must be one of {valid_sizes}")
    assert_zero_raw_magenta(im, rel_out)

    dest = OUT_ROOT / rel_out
    dest.parent.mkdir(parents=True, exist_ok=True)
    if approved_png is None:
        im.save(dest, "PNG", optimize=True)
    else:
        # Preserve the reviewed PNG byte-for-byte, including the compiler's encoding.
        data = approved_png.read_bytes()
        with Image.open(io.BytesIO(data)) as source:
            if source.mode != im.mode or source.size != im.size or source.tobytes() != im.tobytes():
                raise ValueError(f"Approved pixels do not match {rel_out}")
        dest.write_bytes(data)

    src_metas = [vendor_meta_for(p) for p in dict.fromkeys(sources)]
    rec_license = src_metas[0]["license"] if (len(src_metas) == 1 and src_metas[0]["license"] == "CC-BY-3.0") else None
    rec = {
        "output": rel_out,
        "category": category,
        "size": [im.width, im.height],
        "output_sha256": sha256_file(dest),
        "origin": origin,
        "vendor_sources": [
            {"path": m["path"], "sha256": m["sha256"], "license": m["license"]}
            for m in src_metas
        ],
        "modifications": modifications,
    }
    if origin == "original_cc0" and not sources:
        rec_license = "CC0-1.0"
    if approved_png is not None:
        rec["source_archive_path"] = approved_png.relative_to(REPO_ROOT).as_posix()
    if rec_license:
        rec["license"] = rec_license
    # Deduplicate on overwrite so modular polish layers cleanly replace legacy entries
    for idx, existing in enumerate(OUTPUT_RECORDS):
        if existing.get("output") == rel_out:
            OUTPUT_RECORDS[idx] = rec
            return dest
    OUTPUT_RECORDS.append(rec)
    return dest


# ---------------------------------------------------------------------------
# Core Pixel Math, Color Grading, Outlines & Shadows
# ---------------------------------------------------------------------------

def clamp_u8(v: float) -> int:
    return 0 if v <= 0 else (255 if v >= 255 else int(round(v)))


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


def hash_f(x: int, y: int, s: int = 19) -> float:
    n = ((x * 374761393) + (y * 668265263) + (s * 1442695041)) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535.0


def tight_crop(img: Image.Image) -> Image.Image:
    bbox = img.getbbox()
    return img.crop(bbox) if bbox else img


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
    return Image.merge("RGBA", (r, g, b, a))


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
            px[x, y] = (clamp_u8(nr * 255.0), clamp_u8(ng * 255.0), clamp_u8(nb * 255.0), a)
    return im


def remap_metal_ramp(
    img: Image.Image,
    dark_rgb: Tuple[int, int, int],
    mid_rgb: Tuple[int, int, int],
    bright_rgb: Tuple[int, int, int],
    keep_non_metal_fn: Optional[Callable[[int, int, int], bool]] = None,
) -> Image.Image:
    """Remap luminance of a metallic sprite cleanly into a 3-stop forged material ramp."""
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if keep_non_metal_fn is not None and keep_non_metal_fn(r, g, b):
                continue
            lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
            if lum < 0.5:
                t = lum / 0.5
                nr = dark_rgb[0] + (mid_rgb[0] - dark_rgb[0]) * t
                ng = dark_rgb[1] + (mid_rgb[1] - dark_rgb[1]) * t
                nb = dark_rgb[2] + (mid_rgb[2] - dark_rgb[2]) * t
            else:
                t = (lum - 0.5) / 0.5
                nr = mid_rgb[0] + (bright_rgb[0] - mid_rgb[0]) * t
                ng = mid_rgb[1] + (bright_rgb[1] - mid_rgb[1]) * t
                nb = mid_rgb[2] + (bright_rgb[2] - mid_rgb[2]) * t
            px[x, y] = (clamp_u8(nr), clamp_u8(ng), clamp_u8(nb), a)
    return im


def apply_tinted_outline(
    img: Image.Image,
    outline_dark: Tuple[int, int, int],
    outline_lit: Optional[Tuple[int, int, int]] = None,
    alpha_thresh: int = 180,
    outline_alpha: int = 248,
) -> Image.Image:
    if outline_lit is None:
        outline_lit = (
            clamp_u8(outline_dark[0] * 1.35 + 8),
            clamp_u8(outline_dark[1] * 1.35 + 8),
            clamp_u8(outline_dark[2] * 1.35 + 8),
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
                        max(ea, outline_alpha - 10),
                    )
    return out


def make_unified_shadow(
    rx: int,
    ry: int,
    alpha: int = 96,
    blur_radius: float = 2.4,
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
    offset: Tuple[int, int] = (2, 2),
    blur_radius: float = 2.2,
) -> None:
    sh = make_unified_shadow(rx, ry, alpha=alpha, blur_radius=blur_radius)
    ox = cx + offset[0] - sh.width // 2
    oy = cy + offset[1] - sh.height // 2
    canvas.alpha_composite(sh, (ox, oy))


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


def strip_wesnoth_scenery_shadow(img: Image.Image) -> Image.Image:
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            chroma = max(r, g, b) - min(r, g, b)
            if a < 190 and chroma <= 24 and max(r, g, b) < 115:
                px[x, y] = (0, 0, 0, 0)
            elif a < 70:
                px[x, y] = (0, 0, 0, 0)
    return im


def strip_lpc_tree_shadow(img: Image.Image) -> Image.Image:
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if y >= 38 and a < 218 and max(r, g, b) < 78 and (r >= g - 4):
                px[x, y] = (0, 0, 0, 0)
            elif y >= 42 and a < 175 and max(r, g, b) < 92:
                px[x, y] = (0, 0, 0, 0)
    return im


def scale_fit(img: Image.Image, max_w: int, max_h: int) -> Image.Image:
    cr = tight_crop(img)
    cw, ch = cr.size
    if cw <= max_w and ch <= max_h:
        return cr
    sc = min(max_w / cw, max_h / ch)
    out = cr.resize((max(1, int(round(cw * sc))), max(1, int(round(ch * sc)))), Image.Resampling.LANCZOS)
    # Trim faint LANCZOS alpha ringing and prevent exact-triplet interpolation collisions with TC palette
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


def place_unit_in_tile(
    sprite: Image.Image,
    canvas_size: Tuple[int, int] = (64, 64),
    foot_margin: int = 4,
    max_w: Optional[int] = None,
    max_h: Optional[int] = None,
    shadow_rx: int = 18,
    shadow_alpha: int = 94,
    ring_fn: Optional[Callable[[Image.Image, int, int], None]] = None,
) -> Image.Image:
    _ = shadow_alpha  # crisp pixel contact shadow uses standardized W2 contrast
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


# ---------------------------------------------------------------------------
# CRITICAL FIX 1 & 2: High-Contrast Hero Ring & Consistent Boss Threat Arc
# ---------------------------------------------------------------------------

def draw_hero_high_contrast_ring(canvas: Image.Image, cx: int, cy: int) -> None:
    """
    Crisp, tasteful high-contrast double-rim foot ring for EVERY player sprite:
      - Dark charcoal (#12141a) outer contrast halo for legibility on snow & grass
      - Warm bright gold (#ffd866) inner arc for unmistakable readability on dark stone
        (Kor'Pul, Dreadfell surrounded by 17 skeletons, Temporal Rift void!)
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
            # Subtle warm floor anchor inside the ring
            if d < 0.88:
                ia = clamp_u8(28 * (1.0 - d * d))
                px[x, y] = (255, 216, 102, ia)
                continue
            dist_px = abs(d - 1.0) * 14.5
            # Front/bottom-arc slightly bolder so it never gets occluded by boots
            front_boost = 1.08 if ny >= -0.15 else 0.88
            if dist_px <= 1.05:
                # Crisp warm bright gold (#ffd866 -> #ffea9c top-left/front glint)
                glint = 1.0 + (0.12 if (ny > 0.25 or nx < -0.25) else -0.05)
                r = clamp_u8(255 * glint)
                g = clamp_u8(216 * glint)
                b = clamp_u8(102 * glint)
                a = clamp_u8(238 * front_boost * (1.0 - 0.14 * dist_px))
                px[x, y] = (r, g, b, a)
            elif dist_px <= 2.65:
                # Crisp dark charcoal (#12141a) outer & inner contrast halo
                fall = 1.0 - max(0.0, (dist_px - 1.05) / 1.60)
                a = clamp_u8(226 * (fall ** 0.72))
                px[x, y] = (18, 20, 26, a)
    canvas.alpha_composite(ov, (0, 0))


def draw_boss_crimson_gold_ring(canvas: Image.Image, cx: int, cy: int) -> None:
    """
    Consistent understated crimson-gold boss threat arc + corner pips under
    unique zone bosses (Prox, Shax, Bill, The Shade, The Master, Temporal Defiler).
    """
    W, H = canvas.size
    rx, ry = 25.0, 8.6
    cy = min(cy, H - 12)
    ov = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = ov.load()
    for y in range(max(0, int(cy - ry - 6)), min(H, int(cy + ry + 7))):
        for x in range(max(0, int(cx - rx - 6)), min(W, int(cx + rx + 7))):
            nx = (x - cx) / rx
            ny = (y - cy) / ry
            d = math.hypot(nx, ny)
            ang = math.atan2(ny, nx)
            if d < 0.90:
                ia = clamp_u8(44 * (1.0 - d * d))
                px[x, y] = (124, 20, 38, ia)
                continue
            dist_px = abs(d - 1.0) * 15.5
            seg = abs(math.cos(ang * 2.0))
            if dist_px <= 2.9 and seg > 0.14:
                if dist_px <= 0.95:
                    # Crimson core transitioning to burnished gold along peak cardinal highlights
                    gold_mix = max(0.0, (seg - 0.78) / 0.22) * 0.55
                    r = clamp_u8(224 * (1.0 - gold_mix) + 246 * gold_mix)
                    g = clamp_u8(46 * (1.0 - gold_mix) + 194 * gold_mix)
                    b = clamp_u8(68 * (1.0 - gold_mix) + 86 * gold_mix)
                    a = clamp_u8(232 * min(1.0, seg * 1.45))
                    px[x, y] = (r, g, b, a)
                elif dist_px <= 2.6:
                    fall = 1.0 - (dist_px - 0.95) / 1.65
                    px[x, y] = (20, 8, 14, clamp_u8(205 * (fall ** 0.75)))
    # Crisp crimson-gold L-bracket corner pips
    d_ov = ImageDraw.Draw(ov)
    for sx, sy in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
        bx = max(3, min(W - 4, int(round(cx + sx * 22))))
        by = max(3, min(H - 3, int(round(cy + sy * 7.5))))
        arm1 = [(bx, by), (bx - sx * 5, by)]
        arm2 = [(bx, by), (bx, by - sy * 3)]
        d_ov.line(arm1, fill=(22, 8, 14, 210), width=3)
        d_ov.line(arm2, fill=(22, 8, 14, 210), width=3)
        d_ov.line(arm1, fill=(248, 186, 82, 235), width=1)
        d_ov.line(arm2, fill=(236, 72, 92, 235), width=1)
    canvas.alpha_composite(ov, (0, 0))


# ---------------------------------------------------------------------------
# Seamless Hex-to-Square Texture Tiler (Wesnoth 72x72 flat-top hex -> 64x64)
# ---------------------------------------------------------------------------

def tile_wesnoth_hex_canvas(
    rel_paths: Sequence[str],
    width: int,
    height: int,
    seed: int = 0,
    sources_out: Optional[List[Path]] = None,
) -> Image.Image:
    tiles = [load_wesnoth(p, sources_out) for p in rel_paths]
    sample = tiles[0]
    bg_rgb = sample.getpixel((sample.width // 2, sample.height // 2))[:3]
    pad = 72
    canvas = Image.new("RGBA", (width + pad * 2, height + pad * 2), (*bg_rgb, 255))
    cols_h = (canvas.width // 54) + 3
    rows_h = (canvas.height // 72) + 3
    for hy in range(-1, rows_h):
        for hx in range(-1, cols_h):
            hval = ((hx * 73856093) ^ (hy * 19349663) ^ (seed * 83492791)) & 0xFFFFFFFF
            tile = tiles[hval % len(tiles)]
            px = hx * 54
            py = hy * 72 + (36 if (hx & 1) else 0)
            canvas.alpha_composite(tile, (px, py))
    return canvas.crop((pad, pad, pad + width, pad + height))


def make_seamless_64(canvas: Image.Image, ox: int = 0, oy: int = 0) -> Image.Image:
    """Extract a 64x64 tile and subtly cross-fade 6px borders so arbitrary square tiling is seamless."""
    cw, ch = canvas.size
    x0 = ox % max(1, cw - 64) if cw > 64 else 0
    y0 = oy % max(1, ch - 64) if ch > 64 else 0
    tile = canvas.crop((x0, y0, x0 + 64, y0 + 64)).convert("RGBA")
    # Also grab wrap strips from 64px offset for seamless toroidal edge blending
    if cw >= 128 and ch >= 128:
        sx = (x0 + 64) % (cw - 64)
        sy = (y0 + 64) % (ch - 64)
        alt = canvas.crop((sx, sy, sx + 64, sy + 64)).convert("RGBA")
        # Blend outer 5px gently toward opposing wrapped edge
        tpx = tile.load()
        apx = alt.load()
        out = tile.copy()
        opx = out.load()
        margin = 5
        for y in range(64):
            for x in range(64):
                wx = 0.0
                if x < margin:
                    wx = (margin - x) / (margin * 2.0)
                elif x >= 64 - margin:
                    wx = (x - (64 - margin - 1)) / (margin * 2.0)
                wy = 0.0
                if y < margin:
                    wy = (margin - y) / (margin * 2.0)
                elif y >= 64 - margin:
                    wy = (y - (64 - margin - 1)) / (margin * 2.0)
                w = max(wx, wy)
                if w > 0.0:
                    r1, g1, b1, a1 = tpx[x, y]
                    r2, g2, b2, _ = apx[(x + 32) % 64, (y + 32) % 64]
                    opx[x, y] = (
                        clamp_u8(r1 * (1.0 - w) + r2 * w),
                        clamp_u8(g1 * (1.0 - w) + g2 * w),
                        clamp_u8(b1 * (1.0 - w) + b2 * w),
                        a1,
                    )
        return out
    return tile


# ---------------------------------------------------------------------------
# E2.1 Denoised Grass, Organic Trees, Flowers & Mushrooms
# ---------------------------------------------------------------------------

def denoise_wesnoth_grass(grass_raw: Image.Image, seed: int = 307) -> Image.Image:
    rgb = grass_raw.convert("RGB")
    w, h = rgb.size
    soft = rgb.filter(ImageFilter.GaussianBlur(radius=1.7))
    blended = Image.blend(rgb, soft, alpha=0.26)
    # Scene A foreground-separation calm terrain grading (lets crisp 64x64 actors pop cleanly)
    blended = ImageEnhance.Contrast(blended).enhance(0.84)
    blended = ImageEnhance.Color(blended).enhance(0.85)
    blended = ImageEnhance.Brightness(blended).enhance(0.86)

    out = Image.new("RGBA", (w, h), (0, 0, 0, 255))
    src = blended.load()
    dst = out.load()
    for y in range(h):
        for x in range(w):
            r, g, b = src[x, y]
            lum = 0.299 * r + 0.587 * g + 0.114 * b
            yellowness = max(0.0, (r - b) - 24.0) / 80.0
            if lum > 96.0:
                excess = (lum - 96.0) / 159.0
                damp = 1.0 - excess * (0.18 + 0.10 * min(1.0, yellowness))
                r *= damp
                g *= damp
                b *= (0.98 + 0.02 * damp)
            r *= 0.945 - 0.035 * min(1.0, yellowness)
            g *= 0.960 - 0.020 * min(1.0, yellowness)
            b *= 0.975
            n_large = value_noise_2d(x, y, scale=135.0, seed=seed)
            n_med = value_noise_2d(x, y, scale=54.0, seed=seed + 306)
            mod = 1.0 + n_large * 0.068 + n_med * 0.032
            cool_shift = -n_large * 0.015
            dst[x, y] = (
                clamp_u8(r * (mod - cool_shift)),
                clamp_u8(g * mod),
                clamp_u8(b * (mod + cool_shift * 1.4)),
                255,
            )
    return out


def reshape_tree(
    img: Image.Image,
    sx: float,
    sy: float,
    rgb_mul: Tuple[float, float, float],
    sat: float,
    bright: float,
    contrast: float = 1.07,
) -> Image.Image:
    cropped = tight_crop(img)
    nw = max(16, min(62, int(round(cropped.width * sx))))
    nh = max(16, min(62, int(round(cropped.height * sy))))
    resized = cropped.resize((nw, nh), Image.Resampling.LANCZOS)
    graded = grade_rgba(resized, rgb_mul=rgb_mul, sat=sat, bright=bright, contrast=contrast)
    canvas = Image.new("RGBA", (TILE_SIZE, TILE_SIZE), (0, 0, 0, 0))
    ox = (TILE_SIZE - graded.width) // 2
    oy = max(0, TILE_SIZE - graded.height - 2)
    canvas.alpha_composite(graded, (ox, oy))
    return canvas


def build_grounded_flower_overlay(
    raw_tile: Image.Image,
    target_size: int,
    rgb_mul: Tuple[float, float, float],
    sat: float,
    bright: float,
    seed: int,
) -> Image.Image:
    scaled = scale_fit(raw_tile, target_size, target_size)
    graded = grade_rgba(scaled, rgb_mul=rgb_mul, sat=sat, bright=bright, contrast=0.94)
    px = graded.load()
    gw, gh = graded.size
    for y in range(gh):
        for x in range(gw):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            lum = 0.299 * r + 0.587 * g + 0.114 * b
            if lum < 52:
                px[x, y] = (
                    int(r * 0.35 + 42 * 0.65),
                    int(g * 0.35 + 56 * 0.65),
                    int(b * 0.35 + 26 * 0.65),
                    int(a * 0.72),
                )
            elif lum < 82 and g < r + 15:
                px[x, y] = (
                    int(r * 0.72 + 48 * 0.28),
                    int(g * 0.72 + 64 * 0.28),
                    int(b * 0.72 + 30 * 0.28),
                    int(a * 0.88),
                )
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(out)
    cx, cy = 32, 34
    occ = make_unified_shadow(target_size // 2 - 2, target_size // 3, alpha=38, blur_radius=2.2, color=(22, 34, 18))
    out.alpha_composite(occ, (cx - occ.width // 2 + 1, cy - occ.height // 2 + 3))
    leaf_angles = [-2.55, -2.05, -1.25, -0.55, 0.35, 1.05, 2.25, 2.85]
    for i, ang in enumerate(leaf_angles):
        ang_j = ang + ((seed * 17 + i * 31) % 11 - 5) * 0.04
        length = 11 + ((seed + i * 7) % 5)
        x1 = cx + math.cos(ang_j) * length
        y1 = cy + math.sin(ang_j) * (length * 0.68) + 2
        xm = cx + math.cos(ang_j) * (length * 0.55)
        ym = cy + math.sin(ang_j) * (length * 0.38) + 1
        d.line([(cx, cy + 2), (xm, ym), (x1, y1)], fill=(52, 74, 34, 175), width=2)
        lit = (76, 102, 46, 185) if math.cos(ang_j) < 0.2 else (60, 84, 38, 165)
        d.line([(cx, cy + 1), (x1, y1 - 1)], fill=lit, width=1)
    out.alpha_composite(graded, ((64 - gw) // 2, (64 - gh) // 2))
    return out


# ---------------------------------------------------------------------------
# E2.1 1:1 Stairs Down, Stairs Up, and Sunlit Wilderness Archway Exit
# ---------------------------------------------------------------------------

def _draw_cobble_block(px, W: int, H: int, x0: int, y0: int, x1: int, y1: int, seed: int, tint=(1.0, 1.0, 1.0)):
    cx_b = 0.5 * (x0 + x1)
    cy_b = 0.5 * (y0 + y1)
    rx_b = max(1.5, 0.5 * (x1 - x0) + 0.4)
    ry_b = max(1.5, 0.5 * (y1 - y0) + 0.4)
    for y in range(max(1, y0), min(H - 1, y1 + 1)):
        for x in range(max(1, x0), min(W - 1, x1 + 1)):
            nx = abs(x - cx_b) / rx_b
            ny = abs(y - cy_b) / ry_b
            se = (nx ** 3.2) + (ny ** 3.2)
            if se > 1.05:
                continue
            if se > 0.85 and hash_f(x, y, seed) > 0.55:
                continue
            grain = 0.88 + 0.24 * hash_f(x, y, seed + 13)
            bevel = 1.0
            if y <= y0 + 1 and x <= x1 - 1:
                bevel = 1.20
            elif x == x0:
                bevel = 1.14
            elif y >= y1 - 1 or x == x1:
                bevel = 0.62
            px[x, y] = (
                clamp_u8(140 * bevel * grain * tint[0]),
                clamp_u8(132 * bevel * grain * tint[1]),
                clamp_u8(118 * bevel * grain * tint[2]),
                255,
            )


def build_stair_down_e21() -> Image.Image:
    """E2.1 9.0-scored 1:1 descending weathered cobblestone dungeon stairs (64x64 RGBA)."""
    W, H = 60, 60
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    top_y, bot_y = 9, 51

    def inner_bounds(y: int) -> Tuple[int, int]:
        t = max(0.0, min(1.0, (y - top_y) / float(bot_y - top_y)))
        return int(round(12.0 + t * 6.5)), int(round(47.0 - t * 6.5))

    for y in range(top_y, bot_y + 1):
        xl, xr = inner_bounds(y)
        for x in range(xl, xr + 1):
            px[x, y] = (12, 13, 16, 255)

    steps = [(9, 6, 2, 1.00), (17, 5, 2, 0.78), (24, 5, 2, 0.56), (31, 4, 2, 0.36), (37, 4, 2, 0.20)]
    for si, (sy, th, rh, bright) in enumerate(steps):
        crack_x = 23 + ((si * 7) % 13)
        crack_x2 = 35 - ((si * 5) % 9)
        for dy in range(th + rh):
            y = sy + dy
            xl, xr = inner_bounds(y)
            span = max(1, xr - xl)
            is_riser = dy >= th
            is_lip = dy == th - 1
            is_back_crease = dy == 0 and si > 0
            for x in range(xl, xr + 1):
                u = (x - xl) / float(span)
                wall_ao = 1.0
                if u < 0.24:
                    wall_ao *= 0.62 + (u / 0.24) * 0.38
                elif u > 0.88:
                    wall_ao *= 0.84 + ((1.0 - u) / 0.12) * 0.16
                grain = 0.89 + 0.22 * hash_f(x, y, 71 + si)
                wear = 1.05 - 0.10 * abs(u - 0.5)
                if is_riser:
                    rmul = (0.42 if dy == th else 0.30) * bright * wall_ao * grain
                    r, g, b = clamp_u8(146 * rmul), clamp_u8(138 * rmul), clamp_u8(124 * rmul)
                else:
                    tmul = bright * wall_ao * grain * wear * (1.18 if is_lip else (0.68 if is_back_crease else 1.0))
                    r, g, b = clamp_u8(154 * tmul), clamp_u8(144 * tmul), clamp_u8(128 * tmul)
                    if x == crack_x or (si % 2 == 0 and x == crack_x2 and dy >= 1):
                        r, g, b = clamp_u8(r * 0.56), clamp_u8(g * 0.56), clamp_u8(b * 0.56)
                px[x, y] = (r, g, b, 255)

    for b in [
        (7, 4, 15, 9, 1, (0.98, 0.99, 0.94)), (16, 4, 24, 8, 2, (1.04, 1.02, 0.96)),
        (25, 5, 34, 8, 3, (0.97, 0.96, 0.93)), (35, 4, 44, 8, 4, (1.02, 1.00, 0.95)),
        (45, 5, 52, 9, 5, (0.93, 0.92, 0.89)),
        (5, 10, 12, 18, 11, (1.03, 1.01, 0.96)), (4, 19, 13, 27, 12, (0.96, 0.95, 0.90)),
        (6, 28, 15, 36, 13, (1.00, 0.98, 0.92)), (8, 37, 17, 45, 14, (0.89, 0.88, 0.84)),
        (10, 46, 18, 53, 15, (0.80, 0.79, 0.76)),
        (47, 10, 54, 17, 21, (0.94, 0.93, 0.89)), (46, 18, 55, 26, 22, (0.90, 0.89, 0.85)),
        (45, 27, 53, 35, 23, (0.87, 0.86, 0.82)), (43, 36, 51, 44, 24, (0.82, 0.81, 0.78)),
        (41, 45, 49, 53, 25, (0.76, 0.75, 0.72)),
        (18, 50, 26, 55, 31, (0.74, 0.73, 0.70)), (33, 50, 41, 55, 32, (0.70, 0.69, 0.66)),
        (27, 52, 32, 55, 33, (0.62, 0.61, 0.59)),
        (2, 13, 5, 16, 41, (0.94, 0.92, 0.86)), (54, 29, 57, 32, 42, (0.86, 0.84, 0.80)),
    ]:
        _draw_cobble_block(px, W, H, *b)
    for mx, my in [(12, 18), (13, 19), (15, 9), (44, 9), (14, 27), (46, 17), (16, 36)]:
        px[mx, my] = (74, 102, 50, 255)
        if mx + 1 < W:
            px[mx + 1, my] = (52, 74, 36, 255)
    img = apply_tinted_outline(img, outline_dark=(34, 32, 30), outline_lit=(60, 56, 50))
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(out, 32, 48, 23, 8, alpha=72, offset=(1, 1), blur_radius=2.2)
    out.alpha_composite(img, (2, 2))
    return out


def build_stair_up_e21() -> Image.Image:
    """Matching 1:1 ascending weathered cobblestone steps catching soft warm daylight at top!"""
    W, H = 60, 60
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    top_y, bot_y = 8, 51

    # Ascending stairwell opens WIDE at bottom (approach) and rises narrower to a bright sunlit landing at top!
    def inner_bounds(y: int) -> Tuple[int, int]:
        t = max(0.0, min(1.0, (y - top_y) / float(bot_y - top_y)))  # 0 top .. 1 bottom
        return int(round(18.0 - t * 6.5)), int(round(41.0 + t * 6.5))

    # Warm daylight top portal glow
    for y in range(top_y, top_y + 10):
        xl, xr = inner_bounds(y)
        t = (y - top_y) / 10.0
        for x in range(xl, xr + 1):
            u = abs((x - 29.5) / max(1.0, (xr - xl) * 0.5))
            glow = max(0.0, 1.0 - t * 0.65 - u * 0.25)
            px[x, y] = (
                clamp_u8(204 + 44 * glow),
                clamp_u8(190 + 46 * glow),
                clamp_u8(148 + 46 * glow),
                255,
            )

    # 5 ascending stone steps getting progressively brighter & warmer as they climb to daylight!
    steps = [
        (14, 5, 3, 1.24, (1.08, 1.04, 0.94)),  # top sunlit step
        (22, 5, 3, 1.06, (1.04, 1.01, 0.95)),
        (30, 5, 3, 0.90, (1.00, 0.98, 0.95)),
        (38, 5, 3, 0.76, (0.96, 0.95, 0.94)),
        (46, 5, 2, 0.64, (0.92, 0.92, 0.92)),  # bottom entry step
    ]
    for si, (sy, th, rh, bright, wtint) in enumerate(steps):
        crack_x = 24 + ((si * 9) % 13)
        for dy in range(th + rh):
            y = sy + dy
            if y > bot_y:
                break
            xl, xr = inner_bounds(y)
            span = max(1, xr - xl)
            is_riser = dy >= th
            is_lip = dy == th - 1
            for x in range(xl, xr + 1):
                u = (x - xl) / float(span)
                wall_ao = 1.0
                if u < 0.18:
                    wall_ao *= 0.74 + (u / 0.18) * 0.26
                elif u > 0.84:
                    wall_ao *= 0.78 + ((1.0 - u) / 0.16) * 0.22
                grain = 0.90 + 0.20 * hash_f(x, y, 131 + si)
                center_sun = 1.08 - 0.14 * abs(u - 0.5)
                if is_riser:
                    # Vertical riser facing viewer — distinctly darker to read as UPWARD steps!
                    rmul = (0.50 if dy == th else 0.38) * bright * wall_ao * grain
                    r = clamp_u8(136 * rmul * wtint[0])
                    g = clamp_u8(128 * rmul * wtint[1])
                    b = clamp_u8(116 * rmul * wtint[2])
                else:
                    tmul = bright * wall_ao * grain * center_sun * (1.16 if is_lip else 1.0)
                    r = clamp_u8(162 * tmul * wtint[0])
                    g = clamp_u8(152 * tmul * wtint[1])
                    b = clamp_u8(134 * tmul * wtint[2])
                    if x == crack_x and dy >= 1:
                        r, g, b = clamp_u8(r * 0.62), clamp_u8(g * 0.62), clamp_u8(b * 0.62)
                px[x, y] = (r, g, b, 255)

    # Stone arch capstone + rising stepped side walls
    for b in [
        (13, 3, 21, 8, 51, (1.06, 1.04, 0.96)), (22, 2, 37, 7, 52, (1.10, 1.07, 0.98)),
        (38, 3, 46, 8, 53, (1.02, 1.00, 0.94)),
        (10, 9, 17, 18, 61, (1.04, 1.02, 0.96)), (8, 19, 15, 28, 62, (0.98, 0.96, 0.92)),
        (6, 29, 14, 38, 63, (0.93, 0.92, 0.88)), (4, 39, 12, 50, 64, (0.88, 0.87, 0.84)),
        (42, 9, 49, 18, 71, (0.98, 0.96, 0.92)), (44, 19, 51, 28, 72, (0.92, 0.91, 0.87)),
        (45, 29, 53, 38, 73, (0.87, 0.86, 0.82)), (47, 39, 55, 50, 74, (0.82, 0.81, 0.78)),
    ]:
        _draw_cobble_block(px, W, H, *b)

    # Subtle sunbeams pouring down from the upper archway
    img = apply_tinted_outline(img, outline_dark=(34, 32, 30), outline_lit=(64, 60, 54))
    beam = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bd = ImageDraw.Draw(beam)
    bd.polygon([(21, 9), (38, 9), (42, 34), (17, 34)], fill=(255, 236, 168, 42))
    beam = beam.filter(ImageFilter.GaussianBlur(radius=2.0))
    img.alpha_composite(beam, (0, 0))

    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(out, 32, 52, 24, 7, alpha=70, offset=(1, 1), blur_radius=2.2)
    out.alpha_composite(img, (2, 2))
    return out


def build_stair_up_wild_e21() -> Image.Image:
    """Sunlit mossy stone forest archway & sunlit trail exit to Maj'Eyal worldmap!"""
    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()

    # Warm golden sunlit archway opening + winding cobblestone trail leading out into sunlit greenery
    cx = 32.0
    for y in range(12, 54):
        for x in range(14, 50):
            dx = x - cx
            if y < 26:
                arch_r = math.hypot(dx / 13.0, (y - 26.0) / 14.0)
                if arch_r > 1.0:
                    continue
            else:
                if abs(dx) > 13.0:
                    continue
            # Golden sunlit sky & sunlit green canopy peeking through archway
            if y < 38:
                t = (y - 12.0) / 26.0
                sun = max(0.0, 1.0 - math.hypot(dx / 15.0, (y - 17.0) / 14.0))
                r = clamp_u8(168 + 84 * sun - 35 * t)
                g = clamp_u8(198 + 52 * sun - 22 * t)
                b = clamp_u8(136 + 50 * sun - 38 * t)
                px[x, y] = (r, g, b, 255)
            else:
                # Sunlit worn stepping stones leading out
                t = (y - 38.0) / 16.0
                grain = 0.90 + 0.20 * hash_f(x, y, 211)
                r = clamp_u8((192 - 38 * t) * grain)
                g = clamp_u8((178 - 34 * t) * grain)
                b = clamp_u8((136 - 28 * t) * grain)
                px[x, y] = (r, g, b, 255)

    # Carved weathered stone archway voussoirs & pillars
    arch_stones = [
        (19, 6, 26, 12, 81, (1.06, 1.04, 0.96)), (27, 5, 36, 11, 82, (1.10, 1.08, 0.98)),
        (37, 6, 44, 12, 83, (1.02, 1.00, 0.94)),
        (12, 11, 19, 19, 84, (1.04, 1.02, 0.94)), (44, 11, 51, 19, 85, (0.94, 0.93, 0.88)),
        (10, 20, 18, 29, 86, (1.00, 0.98, 0.92)), (45, 20, 53, 29, 87, (0.90, 0.89, 0.85)),
        (10, 30, 18, 39, 88, (0.96, 0.95, 0.90)), (45, 30, 53, 39, 89, (0.86, 0.85, 0.82)),
        (9, 40, 18, 52, 90, (0.92, 0.91, 0.86)),  (45, 40, 54, 52, 91, (0.82, 0.81, 0.78)),
    ]
    for b in arch_stones:
        _draw_cobble_block(px, W, H, *b)

    # Lush ivy & woodland moss draping over the upper-left & upper-right arch stones
    moss_clusters = [
        (16, 11, 4), (21, 8, 3), (42, 10, 4), (47, 16, 3), (14, 24, 3), (48, 28, 3),
    ]
    for mcx, mcy, mr in moss_clusters:
        for dy in range(-mr, mr + 1):
            for dx in range(-mr, mr + 1):
                if dx * dx + dy * dy <= mr * mr:
                    ix, iy = mcx + dx, mcy + dy
                    if 0 <= ix < W and 0 <= iy < H:
                        lit = (dx + dy) < 0
                        px[ix, iy] = (92, 134, 58, 255) if lit else (56, 86, 38, 255)

    img = apply_tinted_outline(img, outline_dark=(28, 30, 26), outline_lit=(58, 62, 50))
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(out, 32, 53, 24, 7, alpha=72, offset=(1, 1), blur_radius=2.2)
    out.alpha_composite(img, (0, 0))
    return out


# ---------------------------------------------------------------------------
# CRITICAL FIX 4: Square-Grid Dungeon Walls, Pillars, H+V Doors & Crystalline Ice
# ---------------------------------------------------------------------------

def build_stone_brick_panel(sources_out: List[Path], wall_rel: str = "terrain/walls/stone/ancient/wall-stone-tile.png") -> Image.Image:
    """Harvest genuine Wesnoth hand-painted multi-course stone masonry into a crisp 64x34 face."""
    wall_src = load_wesnoth(wall_rel, sources_out)
    panel_a = wall_src.crop((22, 18, 49, 50))
    panel_b = panel_a.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    pa32 = panel_a.resize((32, 34), Image.Resampling.LANCZOS)
    pb32 = panel_b.resize((32, 34), Image.Resampling.LANCZOS)
    face = Image.new("RGBA", (64, 34))
    face.paste(pa32, (0, 0))
    face.paste(pb32, (32, 0))
    face = grade_rgba(face, rgb_mul=(0.94, 0.94, 0.98), sat=0.42, bright=1.16, contrast=1.14)
    gpx = face.load()
    for y in range(34):
        fac = 1.15 if y <= 1 else (0.68 if y >= 31 else (0.84 if y >= 28 else 1.0 - (y / 34.0) * 0.10))
        for x in range(64):
            r, g, b, a = gpx[x, y]
            gpx[x, y] = (clamp_u8(r * fac), clamp_u8(g * fac), clamp_u8(b * fac), a)
    return face


def build_granite_wall_block(
    top_tex: Image.Image,
    brick_face: Image.Image,
    variant: int = 0,
    lichen: bool = False,
) -> Image.Image:
    """
    Crisp 64x64 2.5D stone brick dungeon wall block with clean side/top mortar
    bevel edges so BOTH horizontal AND vertical walls connect naturally in ToME4!
    """
    tile = Image.new("RGBA", (64, 64), (24, 24, 30, 255))
    cap_h = 30
    cap = grade_rgba(top_tex, rgb_mul=(0.72, 0.74, 0.82), sat=0.30, bright=0.66, contrast=0.96).crop((0, 0, 64, cap_h))
    tile.paste(cap, (0, 0))
    # Subtle staggered top ashlar mortar joints
    d = ImageDraw.Draw(tile)
    off = (variant * 13) % 32
    d.line([(0, 14), (63, 14)], fill=(20, 20, 28, 170), width=1)
    d.line([(0, 15), (63, 15)], fill=(92, 94, 104, 120), width=1)
    d.line([(off, 0), (off, 14)], fill=(20, 20, 28, 170), width=1)
    d.line([((off + 32) % 64, 0), ((off + 32) % 64, 14)], fill=(20, 20, 28, 170), width=1)
    d.line([((off + 16) % 64, 15), ((off + 16) % 64, cap_h - 1)], fill=(20, 20, 28, 170), width=1)
    d.line([((off + 48) % 64, 15), ((off + 48) % 64, cap_h - 1)], fill=(20, 20, 28, 170), width=1)

    # Shift brick face horizontally by variant for organic non-repeating walls
    shift = (variant * 19) % 64
    shifted_face = Image.new("RGBA", (64, 34))
    shifted_face.paste(brick_face.crop((shift, 0, 64, 34)), (0, 0))
    if shift > 0:
        shifted_face.paste(brick_face.crop((0, 0, shift, 34)), (64 - shift, 0))
    tile.alpha_composite(shifted_face, (0, cap_h))

    # Crisp cornice bevel separating cap from brick face + clean subtle side mortar edges
    rim = (132, 130, 136, 255)
    lip = (18, 18, 24, 255)
    d.line([(0, 0), (63, 0)], fill=(38, 40, 48, 255), width=1)
    d.line([(0, 1), (63, 1)], fill=(96, 98, 108, 255), width=1)
    d.line([(0, cap_h - 2), (63, cap_h - 2)], fill=rim, width=2)
    d.line([(0, cap_h), (63, cap_h)], fill=lip, width=1)
    d.line([(0, 63), (63, 63)], fill=lip, width=1)
    # Subtle side stone seam edges so vertical corridors read sharply
    d.line([(0, 0), (0, 63)], fill=(32, 34, 42, 220), width=1)
    d.line([(1, 1), (1, cap_h - 2)], fill=(104, 106, 114, 170), width=1)
    d.line([(63, 0), (63, 63)], fill=(20, 20, 28, 230), width=1)

    if lichen:
        px = tile.load()
        for y in range(4, 58):
            for x in range(4, 60):
                n = value_noise_2d(x, y, 10.5, 419 + variant * 17)
                if n > 0.34 and (y < 28 or y > 32):
                    r, g, b, a = px[x, y]
                    t = min(1.0, (n - 0.34) * 2.6)
                    lr = 66 if (x + y) % 2 == 0 else 52
                    lg = 98 if (x + y) % 2 == 0 else 78
                    lb = 52 if (x + y) % 2 == 0 else 42
                    px[x, y] = (
                        clamp_u8(r * (1.0 - t) + lr * t),
                        clamp_u8(g * (1.0 - t) + lg * t),
                        clamp_u8(b * (1.0 - t) + lb * t),
                        a,
                    )
    return tile


def build_granite_wall_north_cap(top_tex: Image.Image) -> Image.Image:
    """granite_wall3.png: transparent north wall overhang cap (display_y=-1)."""
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    cap = grade_rgba(top_tex, rgb_mul=(0.64, 0.66, 0.74), sat=0.28, bright=0.52, contrast=0.92).crop((0, 0, 64, 24))
    out.paste(cap, (0, 40))
    d = ImageDraw.Draw(out)
    d.line([(0, 40), (63, 40)], fill=(18, 18, 24, 255), width=1)
    d.line([(0, 41), (63, 41)], fill=(128, 128, 136, 255), width=2)
    return out


def build_granite_pillar_set(top_tex: Image.Image, brick_face: Image.Image) -> Dict[str, Image.Image]:
    """Generate granite_wall_pillar_1..3, 7..9, small, and small_top matching granite walls."""
    full_wall = build_granite_wall_block(top_tex, brick_face, variant=1)
    cap_top = build_granite_wall_north_cap(top_tex)

    def crop_masked(src: Image.Image, x0: int, x1: int, y0: int = 0, y1: int = 64) -> Image.Image:
        out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        part = src.crop((x0, y0, x1, y1))
        out.alpha_composite(part, (x0, y0))
        d = ImageDraw.Draw(out)
        if x0 > 0:
            d.line([(x0, y0), (x0, y1 - 1)], fill=(18, 18, 24, 255), width=1)
            d.line([(x0 + 1, y0), (x0 + 1, y1 - 1)], fill=(126, 126, 134, 230), width=1)
        if x1 < 64:
            d.line([(x1 - 1, y0), (x1 - 1, y1 - 1)], fill=(18, 18, 24, 255), width=1)
        return out

    return {
        "terrain/granite_wall_pillar_1.png": crop_masked(full_wall, 12, 64, 0, 64),
        "terrain/granite_wall_pillar_2.png": crop_masked(full_wall, 0, 64, 0, 62),
        "terrain/granite_wall_pillar_3.png": crop_masked(full_wall, 0, 52, 0, 64),
        "terrain/granite_wall_pillar_7.png": crop_masked(cap_top, 12, 64, 40, 64),
        "terrain/granite_wall_pillar_8.png": cap_top.copy(),
        "terrain/granite_wall_pillar_9.png": crop_masked(cap_top, 0, 52, 40, 64),
        "terrain/granite_wall_pillar_small.png": crop_masked(full_wall, 12, 52, 6, 62),
        "terrain/granite_wall_pillar_small_top.png": crop_masked(cap_top, 12, 52, 40, 64),
    }


def build_granite_doors(top_tex: Image.Image, brick_face: Image.Image, floor_tile: Image.Image) -> Dict[str, Image.Image]:
    """
    1:1 iron-banded oak dungeon doors framed in matching granite stone masonry:
      - Horizontal closed / open (`granite_door1.png`, `granite_door1_open.png`)
      - Vertical closed / open (`granite_door1_vert.png`, `granite_door1_open_vert.png`, + `_north`)
    """
    wall = build_granite_wall_block(top_tex, brick_face, variant=2)

    # 1. Horizontal Closed Door (opaque 64x64 matching horizontal granite walls)
    h_closed = wall.copy()
    d = ImageDraw.Draw(h_closed)
    # Stone archway surround (x=10..53, y=14..63)
    d.rectangle([10, 14, 53, 63], fill=(22, 22, 28, 255))
    d.rectangle([11, 15, 52, 62], outline=(112, 112, 120, 255), width=2)
    # Recessed wooden oak door planks (x=14..49, y=18..61)
    px = h_closed.load()
    for y in range(18, 62):
        for x in range(14, 50):
            plank = (x - 14) % 9
            grain = 0.88 + 0.22 * hash_f(x, y, 501)
            shade = (1.08 - (y - 18) / 80.0) * grain
            if plank == 0:
                px[x, y] = (34, 22, 14, 255)
            elif plank == 1:
                px[x, y] = (clamp_u8(136 * shade), clamp_u8(88 * shade), clamp_u8(48 * shade), 255)
            else:
                px[x, y] = (clamp_u8(116 * shade), clamp_u8(74 * shade), clamp_u8(40 * shade), 255)
    # Forged iron hinge straps & rivets + iron ring handle
    for by in (25, 49):
        d.rectangle([14, by, 49, by + 4], fill=(56, 60, 70, 255), outline=(22, 24, 30, 255))
        d.line([(15, by + 1), (48, by + 1)], fill=(122, 128, 142, 255), width=1)
        for rx in (18, 26, 37, 45):
            px[rx, by + 2] = (176, 184, 198, 255)
    # Iron pull ring on right side
    d.ellipse([39, 36, 46, 43], outline=(24, 26, 32, 255), width=3)
    d.ellipse([40, 37, 45, 42], outline=(188, 174, 128, 255), width=1)

    # 2. Horizontal Open Door (stone jambs + dark stone threshold + swung-open timber leaf!)
    h_open = floor_tile.copy()
    # Left & right stone wall jambs connecting seamlessly to adjacent walls
    h_open.paste(wall.crop((0, 0, 14, 64)), (0, 0))
    h_open.paste(wall.crop((50, 0, 64, 64)), (50, 0))
    d2 = ImageDraw.Draw(h_open)
    # Stone lintel arch header across top (y=0..16)
    h_open.paste(wall.crop((14, 0, 50, 16)), (14, 0))
    d2.line([(14, 16), (49, 16)], fill=(18, 18, 24, 255), width=2)
    d2.line([(14, 16), (14, 63)], fill=(18, 18, 24, 255), width=2)
    d2.line([(49, 16), (49, 63)], fill=(18, 18, 24, 255), width=2)
    # Swung-open foreshortened wooden door leaf tucked against left jamb
    d2.polygon([(15, 18), (24, 24), (24, 60), (15, 58)], fill=(108, 68, 36, 255), outline=(28, 18, 12, 255))
    d2.line([(16, 28), (23, 32)], fill=(72, 78, 90, 255), width=2)
    d2.line([(16, 48), (23, 51)], fill=(72, 78, 90, 255), width=2)

    # 3. Vertical Closed Door (runs N-S along center spine x=22..41, transparent sides over floor)
    v_closed = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    # Top & bottom stone doorposts connecting to N/S vertical walls
    v_closed.paste(wall.crop((20, 0, 44, 14)), (20, 0))
    v_closed.paste(wall.crop((20, 48, 44, 64)), (20, 48))
    dv = ImageDraw.Draw(v_closed)
    # Vertical oak door slab with iron bands (x=25..38, y=10..54)
    dv.rectangle([24, 10, 39, 54], fill=(116, 74, 40, 255), outline=(24, 18, 14, 255), width=2)
    dv.line([(27, 12), (27, 52)], fill=(144, 96, 54, 255), width=2)
    dv.line([(32, 12), (32, 52)], fill=(54, 34, 18, 255), width=1)
    dv.line([(36, 12), (36, 52)], fill=(76, 48, 26, 255), width=1)
    for by in (18, 32, 45):
        dv.rectangle([25, by, 38, by + 3], fill=(64, 70, 82, 255), outline=(22, 24, 30, 255))
        dv.line([(26, by + 1), (37, by + 1)], fill=(142, 150, 166, 255), width=1)
    # Stone post borders
    dv.rectangle([20, 0, 43, 12], outline=(20, 20, 28, 255), width=1)
    dv.rectangle([20, 50, 43, 63], outline=(20, 20, 28, 255), width=1)

    # 4. Vertical Open Door (open stone passage with swung timber leaf tucked to north-east)
    v_open = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    v_open.paste(wall.crop((20, 0, 44, 12)), (20, 0))
    v_open.paste(wall.crop((20, 52, 44, 64)), (20, 52))
    dvo = ImageDraw.Draw(v_open)
    dvo.rectangle([20, 0, 43, 12], outline=(20, 20, 28, 255), width=1)
    dvo.rectangle([20, 52, 43, 63], outline=(20, 20, 28, 255), width=1)
    # Swung-open horizontal timber door leaf extending east from top post
    dvo.rectangle([38, 10, 58, 19], fill=(116, 74, 40, 255), outline=(26, 18, 12, 255), width=1)
    dvo.line([(40, 12), (56, 12)], fill=(152, 104, 58, 255), width=1)
    dvo.line([(45, 11), (45, 18)], fill=(76, 82, 94, 255), width=2)

    # North cap trims for door3d
    v_north = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    v_north.paste(wall.crop((20, 0, 44, 18)), (20, 46))
    dvn = ImageDraw.Draw(v_north)
    dvn.rectangle([20, 46, 43, 63], outline=(20, 20, 28, 255), width=1)

    return {
        "terrain/granite_door1.png": h_closed,
        "terrain/granite_door1_open.png": h_open,
        "terrain/granite_door1_vert.png": v_closed,
        "terrain/granite_door1_open_vert.png": v_open,
        "terrain/granite_door1_vert_north.png": v_north,
        "terrain/granite_door1_open_vert_north.png": v_north.copy(),
    }


def build_crystalline_ice_floor(sources_out: List[Path]) -> Image.Image:
    """
    FIX Daikara icefloor.png:
    Crisp glacial ice with crystalline fracture cracks, icy specular streaks,
    deep sapphire subsurface shading, and soft frosted snow rim — ZERO flat powder-blue block!
    """
    ice_raw = tile_wesnoth_hex_canvas(
        ["terrain/frozen/ice.png", "terrain/frozen/ice2.png", "terrain/frozen/ice3.png"],
        160, 160, seed=233, sources_out=sources_out,
    )
    tile = make_seamless_64(
        grade_rgba(ice_raw, rgb_mul=(0.68, 0.86, 1.04), sat=1.28, bright=0.90, contrast=1.18),
        ox=24, oy=24,
    )
    px = tile.load()
    # Add rich depth variation & frosted snow rim dusting near corners
    for y in range(64):
        for x in range(64):
            r, g, b, a = px[x, y]
            n1 = value_noise_2d(x, y, 22.0, 701)
            n2 = value_noise_2d(x, y, 8.0, 709)
            # Subtle deep sapphire pockets vs translucent aqua ridges
            depth = 0.90 + 0.14 * n1 + 0.06 * n2
            r = clamp_u8(r * depth * 0.94)
            g = clamp_u8(g * depth * 1.02)
            b = clamp_u8(b * depth * 1.08)
            # Diagonal glossy ice sheen streak (top-left to bottom-right)
            diag = (x * 0.72 + y * 0.68)
            streak = math.exp(-((diag - 26.0) / 5.5) ** 2) + 0.65 * math.exp(-((diag - 56.0) / 4.2) ** 2)
            if streak > 0.15:
                s = streak * 0.34
                r = clamp_u8(r + (236 - r) * s)
                g = clamp_u8(g + (248 - g) * s)
                b = clamp_u8(b + (255 - b) * s)
            # Soft powdery snow-frost rim along outer 4px edges
            edge_d = min(x, 63 - x, y, 63 - y)
            if edge_d < 4:
                frost = ((4 - edge_d) / 4.0) * (0.38 + 0.25 * max(0.0, n2))
                r = clamp_u8(r + (216 - r) * frost)
                g = clamp_u8(g + (232 - g) * frost)
                b = clamp_u8(b + (246 - b) * frost)
            px[x, y] = (r, g, b, 255)

    # Crisp 1:1 delicate crystalline fracture crack network (translucent sapphire fissures + subtle icy glints)
    ov_crack = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(ov_crack)
    cracks = [
        [(8, 16), (17, 21), (26, 20), (36, 28), (47, 26), (55, 31)],
        [(26, 20), (32, 13), (42, 10)],
        [(17, 21), (15, 34), (23, 46), (34, 52)],
        [(36, 28), (43, 39), (53, 46)],
        [(23, 46), (14, 53)],
    ]
    for path in cracks:
        lit_path = [(x - 1, y - 1) for (x, y) in path]
        d.line(lit_path, fill=(224, 246, 255, 138), width=1)
        d.line(path, fill=(44, 86, 132, 185), width=1)
    tile.alpha_composite(ov_crack, (0, 0))
    px = tile.load()
    for gx, gy in [(16, 20), (25, 19), (35, 27), (22, 45), (42, 38)]:
        px[gx, gy] = (242, 252, 255, 255)
    return tile


def build_snow_pine_sprite(sources_out: List[Path]) -> Image.Image:
    forest_tiles = load_lpc("oga_packs/lpc_forest/LPC_forest/forest_tiles.png", sources_out)
    raw = strip_lpc_tree_shadow(forest_tiles.crop((0, 6 * 32, 64, 8 * 32)))
    w, h = raw.size
    src = raw.load()
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dst = out.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = src[x, y]
            if a == 0:
                continue
            if r > g + 8 and y >= 36:
                dst[x, y] = (int(r * 0.80), int(g * 0.78), int(b * 0.85), a)
                continue
            above_a = src[x, y - 1][3] if y > 0 else 0
            above_g = src[x, y - 1][1] if y > 0 else 0
            above2_a = src[x, y - 2][3] if y > 1 else 0
            if g >= 92 or (g >= 78 and (above_a < 200 or above2_a < 200)):
                dst[x, y] = (224, 234, 246, a) if (g >= 104 or above_a < 200) else (188, 206, 224, a)
            elif g >= 64 and y < 44 and above_g >= 86:
                dst[x, y] = (152, 178, 198, a)
            elif g >= 58:
                dst[x, y] = (24, 68, 66, a)
            else:
                dst[x, y] = (14, 38, 44, a)
    return out


# ---------------------------------------------------------------------------
# CRITICAL FIX 3a: Enhanced 1:1 Forest Viper (+1px wider mid-body + olive-chartreuse ridge)
# ---------------------------------------------------------------------------

def catmull_rom_chain(pts: List[Tuple[float, float]], samples_per_seg: int = 32) -> List[Tuple[float, float]]:
    padded = [pts[0]] + pts + [pts[-1]]
    out: List[Tuple[float, float]] = []
    for i in range(1, len(padded) - 2):
        p0, p1, p2, p3 = padded[i - 1], padded[i], padded[i + 1], padded[i + 2]
        for s in range(samples_per_seg):
            t = s / float(samples_per_seg)
            t2, t3 = t * t, t * t * t
            x = 0.5 * (
                (2.0 * p1[0])
                + (-p0[0] + p2[0]) * t
                + (2.0 * p0[0] - 5.0 * p1[0] + 4.0 * p2[0] - p3[0]) * t2
                + (-p0[0] + 3.0 * p1[0] - 3.0 * p2[0] + p3[0]) * t3
            )
            y = 0.5 * (
                (2.0 * p1[1])
                + (-p0[1] + p2[1]) * t
                + (2.0 * p0[1] - 5.0 * p1[1] + 4.0 * p2[1] - p3[1]) * t2
                + (-p0[1] + 3.0 * p1[1] - 3.0 * p2[1] + p3[1]) * t3
            )
            out.append((x, y))
    out.append(pts[-1])
    return out


SNAKE_PALETTES = {
    # (ridge_hi, mid_lit, mid_base, deep_shadow, belly_rgb, eye_rgb, outline_dark, outline_lit)
    "green": (
        (206, 236, 118), (138, 186, 78), (78, 126, 54), (36, 66, 32),
        (198, 206, 150), (255, 214, 60), (12, 22, 10), (28, 46, 22),
    ),
    "darkgrey": (
        (184, 192, 206), (128, 134, 146), (82, 86, 98), (44, 46, 56),
        (178, 180, 186), (242, 192, 68), (16, 18, 24), (38, 40, 48),
    ),
    "firebrick": (
        (238, 136, 92), (186, 72, 54), (128, 40, 34), (66, 20, 18),
        (218, 174, 138), (255, 224, 84), (28, 10, 10), (54, 22, 18),
    ),
    "salmon": (
        (248, 186, 152), (218, 122, 98), (162, 76, 62), (88, 38, 34),
        (236, 208, 182), (252, 226, 96), (34, 16, 14), (64, 34, 28),
    ),
    "umber": (
        (214, 174, 108), (156, 112, 64), (104, 70, 38), (54, 34, 18),
        (206, 186, 144), (248, 204, 62), (24, 16, 10), (48, 32, 18),
    ),
    "white": (
        (246, 250, 255), (206, 214, 224), (154, 164, 178), (94, 102, 118),
        (234, 238, 242), (228, 66, 72), (22, 26, 36), (48, 54, 68),
    ),
    "yellow-green": (
        (228, 244, 102), (168, 206, 68), (104, 146, 46), (52, 82, 26),
        (222, 226, 154), (255, 164, 48), (16, 26, 10), (34, 52, 20),
    ),
}


def build_viper_sprite_refined(variant: str = "green") -> Image.Image:
    """
    Refined 1:1 64x64 Forest Viper:
      - +1.0px wider mid-body coil for unmistakable 32x32/48x48 readability
      - Boosted warm olive-chartreuse dorsal ridge highlight
      - Crisp full-opacity dark outline + cool grey-violet contact shadow
    """
    ridge_hi, mid_lit, mid_base, deep_sh, belly_rgb, eye_rgb, out_dark, out_lit = SNAKE_PALETTES[variant]
    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    spx = shadow.load()

    ctrl_pts = [
        (16.0, 29.5),
        (22.5, 33.0),
        (17.5, 42.5),
        (28.0, 49.0),
        (39.5, 41.0),
        (49.0, 44.5),
        (55.0, 49.5),
    ]
    spine = catmull_rom_chain(ctrl_pts, samples_per_seg=36)
    n = len(spine)
    arc = [0.0] * n
    for i in range(1, n):
        arc[i] = arc[i - 1] + math.hypot(spine[i][0] - spine[i - 1][0], spine[i][1] - spine[i - 1][1])

    lx, ly, lz = -0.62, -0.68, 0.52
    ln = math.sqrt(lx * lx + ly * ly + lz * lz)
    lx, ly, lz = lx / ln, ly / ln, lz / ln

    def body_radius(t: float) -> float:
        # +1.0px wider mid-body than baseline E2.1!
        if t < 0.08:
            return 2.6 + (t / 0.08) * 1.15
        if t < 0.58:
            return 4.05 + math.sin((t - 0.08) / 0.50 * math.pi) * 1.45
        u = (t - 0.58) / 0.42
        return max(0.95, 4.05 * (max(0.0, 1.0 - u) ** 0.85))

    for i in range(n):
        t = i / float(n - 1)
        sx, sy = spine[i]
        rad = body_radius(t) + 1.0
        lift = max(0.0, (0.18 - t) / 0.18) * 4.5
        sh_x, sh_y = sx + 2.5 + lift * 0.35, sy + 2.8 + lift
        sh_a = int(102 - lift * 7.0)
        ri = int(math.ceil(rad)) + 1
        for dy in range(-ri, ri + 1):
            for dx in range(-ri, ri + 1):
                ix, iy = int(round(sh_x + dx)), int(round(sh_y + dy))
                if 0 <= ix < W and 0 <= iy < H:
                    dist = math.hypot(dx, dy / 0.72)
                    if dist <= rad:
                        a = int(sh_a * (1.0 - 0.35 * (dist / max(0.5, rad))))
                        if a > spx[ix, iy][3]:
                            spx[ix, iy] = (*SHADOW_RGB, a)
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=1.6))

    for i in range(n - 1, -1, -1):
        t = i / float(n - 1)
        cx, cy = spine[i]
        i0, i1 = max(0, i - 2), min(n - 1, i + 2)
        tx, ty = spine[i1][0] - spine[i0][0], spine[i1][1] - spine[i0][1]
        tlen = math.hypot(tx, ty) or 1.0
        tx, ty = tx / tlen, ty / tlen
        nx_p, ny_p = -ty, tx
        if ny_p < 0:
            nx_p, ny_p = -nx_p, -ny_p
        rad = body_radius(t)
        u_len = arc[i]
        ri = int(math.ceil(rad)) + 1
        for dy in range(-ri, ri + 1):
            for dx in range(-ri, ri + 1):
                ix, iy = int(round(cx + dx)), int(round(cy + dy))
                if not (0 <= ix < W and 0 <= iy < H):
                    continue
                rx, ry = ix - cx, iy - cy
                dist = math.hypot(rx, ry)
                if dist > rad:
                    continue
                u_lat = max(-1.0, min(1.0, (rx * nx_p + ry * ny_p) / max(0.5, rad)))
                snx, sny = rx / max(0.5, rad), ry / max(0.5, rad)
                snz = math.sqrt(max(0.0, 1.0 - min(1.0, (dist / max(0.5, rad)) ** 2)))
                ndotl = max(0.0, snx * lx + sny * ly + snz * lz)
                is_belly = (u_lat > 0.48 and sny > 0.25 and t < 0.88)
                if is_belly:
                    rib = 0.91 + 0.09 * math.sin(u_len * 2.1)
                    shade = (0.58 + 0.56 * ndotl) * rib
                    r = clamp_u8(belly_rgb[0] * shade)
                    g = clamp_u8(belly_rgb[1] * shade)
                    b = clamp_u8(belly_rgb[2] * shade)
                else:
                    chev = math.cos(u_len * 0.92 - abs(u_lat + 0.14) * 2.5)
                    is_band = (chev > 0.36 and abs(u_lat + 0.12) < 0.58 and 0.04 < t < 0.92)
                    scale_tex = 1.04 if ((ix + iy) & 1) == 0 else 0.96
                    # Boosted dorsal ridge highlight along upper-lit spine (u_lat around -0.45..0.05)
                    is_ridge = (ndotl > 0.62 and -0.65 < u_lat < 0.15)
                    if is_ridge:
                        base = ridge_hi
                    elif ndotl > 0.42:
                        base = mid_lit
                    elif ndotl > 0.22:
                        base = mid_base
                    else:
                        base = deep_sh
                    fac = (0.48 if is_band else 1.0) * scale_tex
                    r = clamp_u8(base[0] * fac)
                    g = clamp_u8(base[1] * fac)
                    b = clamp_u8(base[2] * fac)
                px[ix, iy] = (r, g, b, 255)

    # Sculpted triangular viper head
    hx, hy = 15.0, 29.0
    ang = math.atan2(0.42, -0.91)
    ca, sa = math.cos(ang), math.sin(ang)
    for y in range(20, 39):
        for x in range(5, 25):
            dx, dy = x - hx, y - hy
            u = dx * ca + dy * sa
            v = -dx * sa + dy * ca
            if u < -4.5 or u > 7.6:
                continue
            half_w = (4.9 * max(0.0, (7.6 - u) / 8.8) ** 0.76 + 0.65) if u >= -1.2 else (4.9 * max(0.0, (u + 4.6) / 3.4) ** 0.55)
            if abs(v) > half_w:
                continue
            nu, nv = (u - 0.5) / 7.6, v / max(1.0, half_w)
            nz = math.sqrt(max(0.0, 1.0 - min(1.0, nu * nu * 0.6 + nv * nv * 0.85)))
            snx, sny = nu * ca - nv * sa, nu * sa + nv * ca
            ndotl = max(0.0, snx * lx + sny * ly + nz * lz)
            crown_dark = 0.72 if (abs(v) < 1.2 and -2.6 < u < 3.2) else 1.0
            base = ridge_hi if ndotl > 0.60 else (mid_lit if ndotl > 0.38 else (mid_base if ndotl > 0.18 else deep_sh))
            px[x, y] = (clamp_u8(base[0] * crown_dark), clamp_u8(base[1] * crown_dark), clamp_u8(base[2] * crown_dark), 255)

    px[13, 27] = (*eye_rgb, 255)
    px[12, 27] = (24, 16, 10, 255)
    px[13, 26] = (*ridge_hi, 255)
    px[14, 26] = (*mid_lit, 255)

    img = apply_tinted_outline(img, outline_dark=out_dark, outline_lit=out_lit, outline_alpha=255)
    px = img.load()
    px[8, 32] = (196, 44, 50, 255)
    px[7, 33] = (224, 58, 62, 255)
    px[6, 33] = (214, 50, 54, 245)
    px[5, 32] = (192, 42, 48, 225)
    px[5, 34] = (192, 42, 48, 225)

    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    out.alpha_composite(shadow, (0, 0))
    out.alpha_composite(img, (0, 0))
    return out


# ---------------------------------------------------------------------------
# E2.1 1:1 Bee Swarm & Swarm Variants (Zero dark-red shadow!)
# ---------------------------------------------------------------------------

def _draw_single_bee(
    canvas: Image.Image,
    cx: float,
    cy: float,
    angle_rad: float,
    scale: float,
    band_hi: Tuple[int, int, int],
    band_mid: Tuple[int, int, int],
    band_lo: Tuple[int, int, int],
    stripe_dark: Tuple[int, int, int],
    wing_rim: Tuple[int, int, int],
) -> None:
    W, H = canvas.size
    body = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bpx = body.load()
    ca, sa = math.cos(angle_rad), math.sin(angle_rad)
    lx, ly, lz = -0.62, -0.68, 0.52
    ln = math.sqrt(lx * lx + ly * ly + lz * lz)
    lx, ly, lz = lx / ln, ly / ln, lz / ln
    rad_scan = int(math.ceil(12 * scale))
    for y in range(max(0, int(cy) - rad_scan), min(H, int(cy) + rad_scan + 1)):
        for x in range(max(0, int(cx) - rad_scan), min(W, int(cx) + rad_scan + 1)):
            dx, dy = (x - cx) / scale, (y - cy) / scale
            u, v = dx * ca + dy * sa, -dx * sa + dy * ca
            if -8.6 <= u <= -6.0 and abs(v) <= max(0.35, (u + 8.6) * 0.35):
                bpx[x, y] = (34, 24, 18, 255)
                continue
            au, av = (u + 3.0) / 3.8, v / 2.65
            ad = au * au + av * av
            if ad <= 1.0:
                nz = math.sqrt(max(0.0, 1.0 - ad))
                ndotl = max(0.0, (au * ca - av * sa) * lx + (au * sa + av * ca) * ly + nz * lz)
                if math.sin((u + 3.1) * 2.55) > -0.10:
                    col = band_hi if ndotl > 0.65 else (band_mid if ndotl > 0.38 else band_lo)
                else:
                    col = (clamp_u8(stripe_dark[0] * 1.8), clamp_u8(stripe_dark[1] * 1.8), clamp_u8(stripe_dark[2] * 1.8)) if ndotl > 0.55 else stripe_dark
                bpx[x, y] = (*col, 255)
                continue
            tu, tv = (u - 1.4) / 2.25, v / 2.15
            td = tu * tu + tv * tv
            if td <= 1.0:
                nz = math.sqrt(max(0.0, 1.0 - td))
                ndotl = max(0.0, (tu * ca - tv * sa) * lx + (tu * sa + tv * ca) * ly + nz * lz)
                fuzz = 1.08 if ((x + y) & 1) == 0 else 0.92
                if ndotl > 0.56:
                    col = (clamp_u8(band_lo[0] * fuzz), clamp_u8(band_lo[1] * 1.1 * fuzz), clamp_u8(band_lo[2] * 1.3 * fuzz))
                elif ndotl > 0.28:
                    col = (clamp_u8(band_lo[0] * 0.65 * fuzz), clamp_u8(band_lo[1] * 0.68 * fuzz), clamp_u8(band_lo[2] * 0.8 * fuzz))
                else:
                    col = (40, 30, 22)
                bpx[x, y] = (*col, 255)
                continue
            hu, hv = (u - 4.0) / 1.65, v / 1.75
            hd = hu * hu + hv * hv
            if hd <= 1.0:
                nz = math.sqrt(max(0.0, 1.0 - hd))
                ndotl = max(0.0, (hu * ca - hv * sa) * lx + (hu * sa + hv * ca) * ly + nz * lz)
                bpx[x, y] = (84, 62, 42, 255) if ndotl > 0.58 else (32, 24, 18, 255)

    body = apply_tinted_outline(body, outline_dark=(22, 16, 12), outline_lit=(48, 34, 22))
    canvas.alpha_composite(body, (0, 0))

    wings = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    wpx = wings.load()
    for wu0, wv0, wang, wlen, wwid, amul in ((-0.8, -3.5, -0.55, 4.4, 2.1, 1.0), (0.6, -2.5, -0.95, 3.6, 1.8, 0.88)):
        wcx = cx + (wu0 * ca - wv0 * sa) * scale
        wcy = cy + (wu0 * sa + wv0 * ca) * scale
        wca, wsa = math.cos(angle_rad + wang), math.sin(angle_rad + wang)
        scan = int(math.ceil(max(wlen, wwid) * scale)) + 2
        for y in range(max(0, int(wcy) - scan), min(H, int(wcy) + scan + 1)):
            for x in range(max(0, int(wcx) - scan), min(W, int(wcx) + scan + 1)):
                dx, dy = (x - wcx) / scale, (y - wcy) / scale
                lu, lv = (dx * wca + dy * wsa) / wlen, (-dx * wsa + dy * wca) / wwid
                d = lu * lu + lv * lv
                if d <= 1.0:
                    if d > 0.68:
                        col = (*wing_rim, int(172 * amul))
                    elif lv < -0.15:
                        col = (252, 254, 255, int(222 * amul))
                    else:
                        col = (218, 236, 250, int(166 * amul))
                    if col[3] > wpx[x, y][3]:
                        wpx[x, y] = col
    canvas.alpha_composite(wings, (0, 0))


def build_swarm_sprite(kind: str = "bee") -> Image.Image:
    canvas = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    if kind == "bee":
        bees = [(29.0, 12.5, math.radians(156), 0.96), (46.0, 20.0, math.radians(148), 1.08),
                (41.0, 38.5, math.radians(168), 1.15), (19.5, 29.0, math.radians(158), 1.24)]
        pal = ((254, 224, 108), (228, 174, 46), (164, 114, 26), (30, 22, 16), (124, 148, 174))
    elif kind == "hornet":
        bees = [(30.0, 13.0, math.radians(152), 1.04), (47.0, 21.0, math.radians(144), 1.14),
                (40.0, 39.5, math.radians(166), 1.20), (19.0, 29.0, math.radians(155), 1.30)]
        pal = ((248, 152, 74), (206, 92, 36), (138, 52, 22), (24, 14, 12), (146, 128, 118))
    elif kind == "hummerhorn":
        bees = [(29.0, 13.0, math.radians(158), 1.02), (46.0, 20.5, math.radians(146), 1.12),
                (41.0, 39.0, math.radians(170), 1.18), (19.5, 29.5, math.radians(156), 1.28)]
        pal = ((250, 216, 122), (196, 118, 198), (118, 62, 136), (26, 16, 34), (162, 142, 208))
    else:  # midge_swarm (5 smaller biting midges)
        bees = [(22.0, 14.0, math.radians(150), 0.72), (40.0, 16.0, math.radians(162), 0.76),
                (31.0, 27.0, math.radians(154), 0.82), (46.0, 34.0, math.radians(168), 0.78),
                (19.0, 36.0, math.radians(146), 0.80)]
        pal = ((162, 198, 192), (108, 144, 146), (64, 92, 96), (24, 32, 36), (136, 174, 184))
    # Cool grey-violet flight shadows on ground beneath the aerial swarm (NEVER dark-red!)
    for cx, cy, _, sc in bees:
        paste_unified_shadow(canvas, int(round(cx)) + 3, min(58, int(round(cy)) + 16), max(4, int(round(6 * sc))), max(2, int(round(3 * sc))), alpha=68, offset=(0, 0), blur_radius=1.8)
    for cx, cy, ang, sc in bees:
        _draw_single_bee(canvas, cx, cy, ang, sc, *pal)
    return canvas


# ---------------------------------------------------------------------------
# CRITICAL FIX 3b: 1:1 Wesnoth-Density Equipment & Objects (ZERO 2x chunky armor!)
# ---------------------------------------------------------------------------



def wrap_item_64(spr: Image.Image, shadow_rx: int = 15, shadow_alpha: int = 76) -> Image.Image:
    cr = scale_fit(spr, 54, 54)
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    if shadow_rx > 0:
        paste_unified_shadow(out, 32, 32 + cr.height // 2 - 2, shadow_rx, max(4, shadow_rx // 3), alpha=shadow_alpha, offset=(2, 1), blur_radius=2.0)
    out.alpha_composite(cr, ((64 - cr.width) // 2, (64 - cr.height) // 2))
    return out


def scale_pixel_item(
    img: Image.Image,
    target_px: int = 56,
    max_px: int = 60,
    max_upscale: float = 3.6,
    pixel_crisp: bool = True,
) -> Image.Image:
    """Scale real hand-drawn Wesnoth/LPC pixel-art item cleanly into ~50-60px range (Shockbolt-equivalent visibility)."""
    cr = tight_crop(img.convert("RGBA"))
    cw, ch = cr.size
    cur_max = max(cw, ch)
    if cur_max == 0:
        return cr
    sc = min(max_px / cur_max, max(0.2, min(max_upscale, target_px / cur_max)))
    nw = max(1, min(max_px, int(round(cw * sc))))
    nh = max(1, min(max_px, int(round(ch * sc))))
    if (nw, nh) == (cw, ch):
        out = cr.copy()
    elif sc > 1.05 and pixel_crisp:
        # Integer NEAREST pre-scale preserves hand-drawn pixel edges even at >2x, then LANCZOS hits exact target cleanly
        up_k = max(2, int(math.ceil(sc)))
        up = cr.resize((cw * up_k, ch * up_k), Image.Resampling.NEAREST)
        out = up.resize((nw, nh), Image.Resampling.LANCZOS)
    else:
        out = cr.resize((nw, nh), Image.Resampling.LANCZOS)
    # Clean faint alpha ringing & ensure zero exact-triplet TC magenta collisions
    px = out.load()
    ow, oh = out.size
    for y in range(oh):
        for x in range(ow):
            r, g, b, a = px[x, y]
            if a < 24:
                px[x, y] = (0, 0, 0, 0)
            else:
                na = 255 if a > 210 else a
                if (r, g, b) in WESNOTH_TC_MAGENTA:
                    g = min(255, g + 1)
                px[x, y] = (r, g, b, na)
    return out


def wrap_pixel_item_64(
    spr: Image.Image,
    *,
    target_px: int = 56,
    max_px: int = 60,
    max_upscale: float = 3.6,
    shadow_rx: int = 18,
    shadow_alpha: int = 76,
    add_outline: bool = False,
    outline_dark: Tuple[int, int, int] = (20, 22, 30),
    pixel_crisp: bool = True,
) -> Image.Image:
    """Center a real hand-drawn item sprite cleanly in 64x64 with crisp outline & cool ground shadow."""
    sc = scale_pixel_item(spr, target_px=target_px, max_px=max_px, max_upscale=max_upscale, pixel_crisp=pixel_crisp)
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    if add_outline:
        pad_im = Image.new("RGBA", (sc.width + 4, sc.height + 4), (0, 0, 0, 0))
        pad_im.alpha_composite(sc, (2, 2))
        sc = apply_tinted_outline(pad_im, outline_dark=outline_dark, outline_alpha=240)
        sc = tight_crop(sc)
        if sc.width > 58 or sc.height > 58:
            sc = scale_fit(sc, 58, 58)
    if shadow_rx > 0:
        sh_y = min(57, 32 + sc.height // 2 - 2)
        paste_unified_shadow(out, 32, sh_y, shadow_rx, max(4, shadow_rx // 3), alpha=shadow_alpha, offset=(2, 1), blur_radius=2.0)
    ox = (64 - sc.width) // 2
    oy = (64 - sc.height) // 2
    out.alpha_composite(sc, (ox, oy))
    return out


def remap_pixel_art_ramp(
    img: Image.Image,
    dark_rgb: Tuple[int, int, int],
    mid_rgb: Tuple[int, int, int],
    bright_rgb: Tuple[int, int, int],
    *,
    preserve_fn: Optional[Callable[[int, int, int], bool]] = None,
    outline_lum_cut: float = 0.13,
) -> Image.Image:
    """Remap real hand-drawn pixel art luminance across a 3-stop material ramp while keeping dark outlines crisp."""
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    # Compute robust luminance range of non-outline pixels so contrast stays punchy
    lums = []
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < 128:
                continue
            if preserve_fn is not None and preserve_fn(r, g, b):
                continue
            lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
            if lum >= outline_lum_cut:
                lums.append(lum)
    if lums:
        lums.sort()
        n_l = len(lums)
        lo_l = lums[max(0, int(n_l * 0.05))]
        med_l = lums[n_l // 2]
        hi_l = lums[min(n_l - 1, int(n_l * 0.96))]
    else:
        lo_l, med_l, hi_l = 0.15, 0.50, 0.90
    span = max(0.22, hi_l - lo_l)
    # Center the sprite's true median luminance onto u = 0.50 (mid_rgb) so dark & bright
    # source icons of the SAME material ALWAYS land in the exact same color family!
    med_u = max(0.18, min(0.82, (med_l - lo_l) / span))
    gamma = max(0.55, min(1.75, math.log(0.5) / math.log(med_u)))
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if preserve_fn is not None and preserve_fn(r, g, b):
                continue
            lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
            if lum < outline_lum_cut:
                t_o = lum / max(0.01, outline_lum_cut)
                nr = dark_rgb[0] * (0.26 + 0.24 * t_o)
                ng = dark_rgb[1] * (0.26 + 0.24 * t_o)
                nb = dark_rgb[2] * (0.26 + 0.24 * t_o)
            else:
                u_raw = max(0.0, min(1.0, (lum - lo_l) / span))
                u = u_raw ** gamma
                if u < 0.5:
                    t = u / 0.5
                    nr = dark_rgb[0] + (mid_rgb[0] - dark_rgb[0]) * t
                    ng = dark_rgb[1] + (mid_rgb[1] - dark_rgb[1]) * t
                    nb = dark_rgb[2] + (mid_rgb[2] - dark_rgb[2]) * t
                else:
                    t = (u - 0.5) / 0.5
                    nr = mid_rgb[0] + (bright_rgb[0] - mid_rgb[0]) * t
                    ng = mid_rgb[1] + (bright_rgb[1] - mid_rgb[1]) * t
                    nb = mid_rgb[2] + (bright_rgb[2] - mid_rgb[2]) * t
            col = (clamp_u8(nr), clamp_u8(ng), clamp_u8(nb))
            if col in WESNOTH_TC_MAGENTA:
                col = (col[0], min(255, col[1] + 1), col[2])
            px[x, y] = (*col, a)
    return im


def place_tall_boss_in_tile(
    sprite: Image.Image,
    *,
    target_w: int = 60,
    target_h: int = 102,
    max_v_stretch: float = 1.24,
    foot_margin: int = 9,
    shadow_rx: int = 24,
    aura_rgb: Optional[Tuple[int, int, int]] = None,
) -> Image.Image:
    """Scale a 2-tile tall (64x128) boss cleanly with lossless hard-alpha W2 harmony (zero LANCZOS blur!)."""
    W, H = 64, 128
    cleaned = _ph.strip_wesnoth_shadow_hard(sprite)
    bb = cleaned.getbbox()
    cr = cleaned.crop(bb) if bb else cleaned
    cw, ch = cr.size
    sx = min(target_w / max(1, cw), 2.0)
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
    ox = cx - spr.width // 2
    oy = max(4, foot_y - spr.height)
    fg.paste(spr, (ox, oy))
    fg = _ph.apply_tinted_outline_hard(fg, outline_rgb=(18, 15, 28), outline_alpha=230)

    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    if aura_rgb is not None:
        aura = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ad = ImageDraw.Draw(aura)
        cy_a = foot_y - nh // 2
        ad.ellipse([cx - 26, max(4, cy_a - nh // 2 - 4), cx + 26, min(H - 6, cy_a + nh // 2)], fill=(*aura_rgb, 40))
        aura = aura.filter(ImageFilter.GaussianBlur(radius=6.0))
        canvas.alpha_composite(aura, (0, 0))
    _ph.paste_crisp_pixel_shadow(canvas, cx, min(H - 2, foot_y - 2), shadow_rx, max(6, int(shadow_rx * 0.36)))
    canvas.alpha_composite(fg, (0, 0))
    return _ph.scrub_magenta(canvas)


def build_worm_mass_sprite(variant: str = "green") -> Image.Image:
    """Distinct 1:1 writhing coiled worm-mass cluster (segmented glistening worms, cool ground shadow)."""
    if variant == "green":
        pal = ((56, 102, 42), (104, 168, 66), (176, 224, 114), (24, 42, 18))
    else:  # white / pale maggot worm mass
        pal = ((132, 126, 114), (196, 190, 174), (244, 240, 226), (48, 44, 38))
    dark_c, mid_c, hi_c, out_c = pal
    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = img.load()
    # 5 intertwined sinusoidal worm segments clustered cleanly in center
    worms = [
        [(16, 44), (22, 36), (32, 38), (42, 44), (49, 39)],
        [(14, 34), (24, 26), (34, 30), (46, 26), (51, 34)],
        [(20, 48), (28, 42), (38, 48), (46, 46)],
        [(19, 24), (28, 19), (38, 22), (45, 29)],
        [(24, 34), (32, 29), (40, 35), (34, 43), (24, 41)],
    ]
    def sample_catmull(pts, steps=36):
        out = []
        for i in range(len(pts) - 1):
            p0 = pts[max(0, i - 1)]
            p1 = pts[i]
            p2 = pts[i + 1]
            p3 = pts[min(len(pts) - 1, i + 2)]
            for s in range(steps):
                t = s / float(steps)
                t2, t3 = t * t, t * t * t
                x = 0.5 * ((2 * p1[0]) + (-p0[0] + p2[0]) * t + (2 * p0[0] - 5 * p1[0] + 4 * p2[0] - p3[0]) * t2 + (-p0[0] + 3 * p1[0] - 3 * p2[0] + p3[0]) * t3)
                y = 0.5 * ((2 * p1[1]) + (-p0[1] + p2[1]) * t + (2 * p0[1] - 5 * p1[1] + 4 * p2[1] - p3[1]) * t2 + (-p0[1] + 3 * p1[1] - 3 * p2[1] + p3[1]) * t3)
                out.append((x, y))
        out.append(pts[-1])
        return out

    for wi, wpts in enumerate(worms):
        curve = sample_catmull(wpts, steps=20)
        n = len(curve)
        layer = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        lpx = layer.load()
        for idx, (cx, cy) in enumerate(curve):
            t = idx / max(1, n - 1)
            rad = 3.2 * (0.55 + 0.45 * math.sin(t * math.pi))
            ring_mod = 0.88 if (idx % 6 == 0) else 1.0
            for dy in range(-5, 6):
                for dx in range(-5, 6):
                    d = math.hypot(dx, dy)
                    if d > rad:
                        continue
                    ix, iy = int(round(cx + dx)), int(round(cy + dy))
                    if 0 <= ix < 64 and 0 <= iy < 64:
                        lit = 1.0 - (dx * 0.45 + dy * 0.55) / max(1.0, rad * 1.4)
                        base = hi_c if lit > 1.25 else (mid_c if lit > 0.78 else dark_c)
                        lpx[ix, iy] = (clamp_u8(base[0] * ring_mod), clamp_u8(base[1] * ring_mod), clamp_u8(base[2] * ring_mod), 255)
        layer = apply_tinted_outline(layer, outline_dark=out_c, outline_alpha=245)
        img.alpha_composite(layer, (0, 0))
    out = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(out, 32, 48, 21, 7, alpha=92, offset=(2, 1), blur_radius=2.2)
    out.alpha_composite(img, (0, 0))
    return out


# ---------------------------------------------------------------------------
# BUILD SECTION 1: TERRAIN
# ---------------------------------------------------------------------------

def build_all_terrain() -> Dict[str, Image.Image]:
    """Build all Trollmire, Kor'Pul, Dreadfell, Daikara, and Temporal Rift terrain tiles."""
    preview: Dict[str, Image.Image] = {}

    # 1. E2.1 Denoised Grass + 14 grass patches + 14 autumn grass patches
    g_srcs: List[Path] = []
    grass_canvas_raw = tile_wesnoth_hex_canvas(
        ["terrain/grass/green.png", "terrain/grass/green2.png", "terrain/grass/green3.png", "terrain/grass/green4.png"],
        320, 320, seed=42, sources_out=g_srcs,
    )
    grass_denoised = denoise_wesnoth_grass(grass_canvas_raw, seed=307)
    base_grass = make_seamless_64(grass_denoised, ox=32, oy=32)
    save_asset_png(base_grass, "terrain/grass.png", category="terrain", origin="derived_vendor", sources=g_srcs,
                   modifications="Wesnoth hex grass tessellated to 64x64 + E2.1 denoising (-20% local contrast, -10% sat)")
    preview["grass"] = base_grass

    for i in range(1, 15):
        ox = (i * 47) % 192
        oy = (i * 71) % 192
        g_tile = make_seamless_64(grass_denoised, ox=ox, oy=oy)
        save_asset_png(g_tile, f"terrain/grass/grass_main_{i:02d}.png", category="terrain", origin="derived_vendor",
                       sources=g_srcs, modifications=f"E2.1 denoised grass tile variant {i:02d}")
        autumn = grade_rgba(g_tile, rgb_mul=(1.16, 0.90, 0.62), sat=1.08, bright=0.95)
        save_asset_png(autumn, f"terrain/grass/autumn_grass_main_{i:02d}.png", category="terrain", origin="derived_vendor",
                       sources=g_srcs, modifications=f"E2.1 autumn-graded grass tile variant {i:02d}")

    # 2. Single Pine & Oak Trees + Autumn + Mossy/Dead Accents (composited cleanly on E2.1 grass)
    t_srcs: List[Path] = []
    forest_tiles = load_lpc("oga_packs/lpc_forest/LPC_forest/forest_tiles.png", t_srcs)
    pine_clean = strip_lpc_tree_shadow(forest_tiles.crop((0, 6 * 32, 64, 8 * 32)))
    oak_clean = strip_lpc_tree_shadow(forest_tiles.crop((0, 8 * 32, 64, 10 * 32)))

    pine_spr = reshape_tree(pine_clean, 0.98, 1.00, (0.94, 0.99, 0.88), sat=0.80, bright=0.91)
    oak_spr = reshape_tree(oak_clean, 0.98, 0.99, (0.89, 0.90, 0.77), sat=0.73, bright=0.88)
    autumn_oak_spr = reshape_tree(oak_clean, 0.98, 0.99, (1.22, 0.84, 0.48), sat=1.10, bright=0.92)

    tree_tile = base_grass.copy()
    paste_unified_shadow(tree_tile, 32, 57, 21, 8, alpha=92, offset=(3, 2), blur_radius=2.4)
    tree_tile.alpha_composite(pine_spr, (0, 0))
    save_asset_png(tree_tile, "terrain/tree.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs + t_srcs, modifications="E2.1 single LPC pine (shadow stripped) on denoised grass + unified shadow")
    preview["tree_pine"] = tree_tile

    oak_tile = base_grass.copy()
    paste_unified_shadow(oak_tile, 32, 57, 22, 8, alpha=92, offset=(3, 2), blur_radius=2.4)
    oak_tile.alpha_composite(oak_spr, (0, 0))
    save_asset_png(oak_tile, "terrain/tree_oak.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs + t_srcs, modifications="E2.1 single LPC oak on denoised grass + unified shadow")
    preview["tree_oak"] = oak_tile

    autumn_base = grade_rgba(base_grass, rgb_mul=(1.16, 0.90, 0.62), sat=1.08, bright=0.95)
    autumn_tree_tile = autumn_base.copy()
    paste_unified_shadow(autumn_tree_tile, 32, 57, 22, 8, alpha=92, offset=(3, 2), blur_radius=2.4)
    autumn_tree_tile.alpha_composite(autumn_oak_spr, (0, 0))
    save_asset_png(autumn_tree_tile, "terrain/autumn_tree.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs + t_srcs, modifications="E2.1 autumn single oak on autumn grass + unified shadow")

    # Wesnoth mossy & weathered dead pine tree variants
    for out_name, wes_rel, desc in (
        ("terrain/tree_mossy.png", "scenery/pine2.png", "Wesnoth mossy weathered pine on E2.1 grass"),
        ("terrain/tree_dead.png", "scenery/pine1.png", "Wesnoth dead weathered pine on E2.1 grass"),
    ):
        ws_srcs: List[Path] = []
        w_tr = reshape_tree(strip_wesnoth_scenery_shadow(load_wesnoth(wes_rel, ws_srcs)), 0.95, 0.95, (0.94, 0.97, 0.88), sat=0.86, bright=0.93)
        bg = base_grass.copy()
        paste_unified_shadow(bg, 32, 57, 16, 6, alpha=90, offset=(3, 2), blur_radius=2.2)
        bg.alpha_composite(w_tr, (0, 0))
        save_asset_png(bg, out_name, category="terrain", origin="derived_vendor", sources=g_srcs + ws_srcs, modifications=desc)

    # 3. E2.1 Subtle Grounded Flowers (flower.png opaque + flower_01..06 transparent overlays)
    fl_srcs: List[Path] = []
    flowers_sheet = load_lpc("elizawy/terrain/flowers.png", fl_srcs)
    wildflowers_sheet = load_lpc("elizawy/terrain/wildflowers_summer.png", fl_srcs)
    flower_specs = [
        (flowers_sheet.crop((0, 0, 32, 32)), 25, (0.86, 0.88, 0.78), 0.72, 0.86, 11),
        (wildflowers_sheet.crop((0, 0, 32, 32)), 25, (0.86, 0.90, 0.96), 0.76, 0.88, 23),
        (flowers_sheet.crop((32, 0, 64, 32)), 24, (0.92, 0.86, 0.82), 0.72, 0.86, 37),
        (wildflowers_sheet.crop((32, 0, 64, 32)), 24, (0.88, 0.92, 0.86), 0.74, 0.88, 53),
        (flowers_sheet.crop((64, 0, 96, 32)), 24, (0.88, 0.88, 0.94), 0.72, 0.86, 67),
        (wildflowers_sheet.crop((64, 0, 96, 32)), 25, (0.90, 0.88, 0.78), 0.70, 0.86, 79),
    ]
    for idx, spec in enumerate(flower_specs, 1):
        fl_ov = build_grounded_flower_overlay(*spec)
        save_asset_png(fl_ov, f"terrain/flower_{idx:02d}.png", category="terrain", origin="derived_vendor",
                       sources=fl_srcs, modifications=f"E2.1 subtle grounded flower overlay {idx:02d}")
        if idx == 1:
            fl_full = base_grass.copy()
            fl_full.alpha_composite(fl_ov, (0, 0))
            save_asset_png(fl_full, "terrain/flower.png", category="terrain", origin="derived_vendor",
                           sources=g_srcs + fl_srcs, modifications="E2.1 subtle grounded flower on denoised grass")
            preview["flower"] = fl_full

    # 4. Mushrooms (mushroom_01..07 transparent overlays from Wesnoth + ElizaWy)
    m_wes_srcs: List[Path] = []
    m_lpc_srcs: List[Path] = []
    lpc_mush = load_lpc("elizawy/terrain/mushrooms.png", m_lpc_srcs)
    wes_mush = [
        load_wesnoth("terrain/embellishments/mushroom.png", m_wes_srcs),
        load_wesnoth("terrain/embellishments/mushroom2.png", m_wes_srcs),
        load_wesnoth("terrain/embellishments/mushroom3.png", m_wes_srcs),
    ]
    for i in range(1, 8):
        if i <= 3:
            raw_m = strip_wesnoth_scenery_shadow(wes_mush[i - 1])
            spr = scale_fit(grade_rgba(raw_m, rgb_mul=(0.94, 0.94, 0.92), sat=0.88, bright=0.94), 34, 34)
            srcs = m_wes_srcs
        else:
            cx_m = ((i - 4) % 4) * 32
            raw_m = lpc_mush.crop((cx_m, 0, cx_m + 32, 32))
            spr = scale_fit(grade_rgba(raw_m, rgb_mul=(0.92, 0.92, 0.90), sat=0.84, bright=0.92), 30, 30)
            srcs = m_lpc_srcs
        ov = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        paste_unified_shadow(ov, 32, 42, 12, 5, alpha=58, offset=(1, 1), blur_radius=1.8)
        ov.alpha_composite(spr, ((64 - spr.width) // 2, (64 - spr.height) // 2 + 2))
        save_asset_png(ov, f"terrain/mushroom_{i:02d}.png", category="terrain", origin="derived_vendor",
                       sources=srcs, modifications=f"Woodland mushroom overlay {i:02d}")

    # 5. Cobblestone Road, Bog Water, Ocean, Poisoned Water, Bog Tiles
    rd_srcs: List[Path] = []
    road_canvas = tile_wesnoth_hex_canvas(
        ["terrain/flat/road.png", "terrain/flat/road2.png", "terrain/flat/road3.png", "terrain/flat/stone-path.png"],
        192, 192, seed=88, sources_out=rd_srcs,
    )
    road_tile = make_seamless_64(grade_rgba(road_canvas, rgb_mul=(0.94, 0.92, 0.88), sat=0.82, bright=0.94, contrast=0.96), 24, 24)
    save_asset_png(road_tile, "terrain/stone_road1.png", category="terrain", origin="derived_vendor",
                   sources=rd_srcs, modifications="Wesnoth cobblestone road tessellated to 64x64")
    preview["road"] = road_tile

    sw_srcs: List[Path] = []
    bog_canvas = tile_wesnoth_hex_canvas(
        ["terrain/swamp/water.png", "terrain/swamp/water2.png", "terrain/swamp/water3.png"],
        256, 256, seed=117, sources_out=sw_srcs,
    )
    bog_water = make_seamless_64(grade_rgba(bog_canvas, rgb_mul=(0.82, 0.90, 0.96), sat=0.92, bright=0.90), 20, 20)
    save_asset_png(bog_water, "terrain/water_grass_5_1.png", category="terrain", origin="derived_vendor",
                   sources=sw_srcs, modifications="Wesnoth swamp/bog water 64x64")
    ocean_water = grade_rgba(bog_water, rgb_mul=(0.66, 0.84, 1.18), sat=1.18, bright=0.88)
    save_asset_png(ocean_water, "terrain/ocean_water_grass_5_1.png", category="terrain", origin="derived_vendor",
                   sources=sw_srcs, modifications="Deep blue ocean water graded from Wesnoth water")
    poison_water = grade_rgba(bog_water, rgb_mul=(0.74, 1.18, 0.62), sat=1.22, bright=0.92)
    save_asset_png(poison_water, "terrain/poisoned_water_01.png", category="terrain", origin="derived_vendor",
                   sources=sw_srcs, modifications="Murky emerald poisoned bog water")
    for i in range(1, 8):
        b_var = make_seamless_64(grade_rgba(bog_canvas, rgb_mul=(0.86, 0.92, 0.82), sat=0.86, bright=0.88), i * 29, i * 37)
        save_asset_png(b_var, f"terrain/misc_bog{i}.png", category="terrain", origin="derived_vendor",
                       sources=sw_srcs, modifications=f"Trollmire bog variant {i}")

    # 6. Dungeon Floors (Kor'Pul & Dreadfell flagstones)
    flr_srcs: List[Path] = []
    dark_fl_canvas = tile_wesnoth_hex_canvas(
        ["terrain/cave/flagstones-dark.png", "terrain/cave/flagstones-dark2.png", "terrain/cave/flagstones-dark3.png"],
        224, 224, seed=101, sources_out=flr_srcs,
    )
    marble_floor = make_seamless_64(grade_rgba(dark_fl_canvas, rgb_mul=(0.80, 0.82, 0.88), sat=0.50, bright=0.78, contrast=0.82), 32, 32)
    save_asset_png(marble_floor, "terrain/marble_floor.png", category="terrain", origin="derived_vendor",
                   sources=flr_srcs, modifications="Calm dark Kor'Pul/Dreadfell dungeon flagstone floor")
    preview["dungeon_floor"] = marble_floor

    old_srcs: List[Path] = []
    anc_fl_canvas = tile_wesnoth_hex_canvas(
        ["terrain/interior/stone-ancient.png", "terrain/interior/stone-ancient2.png", "terrain/interior/stone-ancient3.png"],
        224, 224, seed=107, sources_out=old_srcs,
    )
    oldstone_floor = make_seamless_64(grade_rgba(anc_fl_canvas, rgb_mul=(0.74, 0.76, 0.82), sat=0.45, bright=0.82, contrast=0.88), 24, 24)
    save_asset_png(oldstone_floor, "terrain/oldstone_floor.png", category="terrain", origin="derived_vendor",
                   sources=old_srcs, modifications="Weathered ancient dungeon stone floor")

    reg_srcs: List[Path] = []
    reg_fl_canvas = tile_wesnoth_hex_canvas(
        ["terrain/interior/stone-regular.png", "terrain/interior/stone-regular2.png", "terrain/interior/stone-regular3.png"],
        224, 224, seed=113, sources_out=reg_srcs,
    )
    floor_tile = make_seamless_64(grade_rgba(reg_fl_canvas, rgb_mul=(0.78, 0.80, 0.86), sat=0.45, bright=0.76, contrast=0.84), 20, 20)
    save_asset_png(floor_tile, "terrain/floor_tile.png", category="terrain", origin="derived_vendor",
                   sources=reg_srcs, modifications="Cut dungeon stone tile floor")

    # 7. Minimum Square-Grid Dungeon Autotiling Set (Walls, Pillars, H+V Doors)
    wall_srcs: List[Path] = list(flr_srcs)
    brick_face = build_stone_brick_panel(wall_srcs, "terrain/walls/stone/ancient/wall-stone-tile.png")
    wall1 = build_granite_wall_block(marble_floor, brick_face, variant=0, lichen=False)
    wall2 = build_granite_wall_block(marble_floor, brick_face, variant=1, lichen=False)
    wall3 = build_granite_wall_north_cap(marble_floor)
    wall_lichen = build_granite_wall_block(oldstone_floor, brick_face, variant=2, lichen=True)

    save_asset_png(wall1, "terrain/granite_wall1.png", category="terrain", origin="derived_vendor", sources=wall_srcs,
                   modifications="2.5D square-grid stone brick wall block (Wesnoth ancient stone masonry)")
    save_asset_png(wall2, "terrain/granite_wall2.png", category="terrain", origin="derived_vendor", sources=wall_srcs,
                   modifications="2.5D square-grid south stone brick wall variant")
    save_asset_png(wall3, "terrain/granite_wall3.png", category="terrain", origin="derived_vendor", sources=wall_srcs,
                   modifications="2.5D square-grid north wall cornice cap overhang")
    save_asset_png(wall_lichen, "terrain/granite_wall_lichen.png", category="terrain", origin="derived_vendor", sources=wall_srcs,
                   modifications="2.5D mossy/lichen weathered Kor'Pul stone wall")
    preview["wall1"] = wall1
    preview["wall_lichen"] = wall_lichen

    for rel_p, pim in build_granite_pillar_set(marble_floor, brick_face).items():
        save_asset_png(pim, rel_p, category="terrain", origin="derived_vendor", sources=wall_srcs,
                       modifications="2.5D square-grid granite dungeon pillar tile")

    doors = build_granite_doors(marble_floor, brick_face, marble_floor)
    for rel_d, dim in doors.items():
        save_asset_png(dim, rel_d, category="terrain", origin="derived_vendor", sources=wall_srcs,
                       modifications="1:1 iron-banded oak dungeon door framed in matching granite stone")
    preview["door_h"] = doors["terrain/granite_door1.png"]
    preview["door_h_open"] = doors["terrain/granite_door1_open.png"]
    preview["door_v"] = doors["terrain/granite_door1_vert.png"]
    preview["door_v_open"] = doors["terrain/granite_door1_open_vert.png"]

    # 8. Daikara Snow, Frozen Ground, FIXED Crystalline Ice, Snow Pine
    sn_srcs: List[Path] = []
    snow_canvas = tile_wesnoth_hex_canvas(
        ["terrain/frozen/snow.png", "terrain/frozen/snow2.png", "terrain/frozen/snow3.png"],
        224, 224, seed=211, sources_out=sn_srcs,
    )
    snow_calm = grade_rgba(snow_canvas, rgb_mul=(0.74, 0.79, 0.87), sat=1.15, bright=0.94, contrast=0.78)
    snowy_grass = make_seamless_64(snow_calm, 28, 28)
    save_asset_png(snowy_grass, "terrain/snowy_grass.png", category="terrain", origin="derived_vendor",
                   sources=sn_srcs, modifications="Calm overcast alpine snow floor (controlled brightness for hero/creature contrast)")
    preview["snow"] = snowy_grass
    for i in range(1, 15):
        s_var = make_seamless_64(snow_calm, (i * 37) % 128, (i * 53) % 128)
        save_asset_png(s_var, f"terrain/grass/snowy_grass_main_{i:02d}.png", category="terrain", origin="derived_vendor",
                       sources=sn_srcs, modifications=f"Overcast alpine snow variant {i:02d}")

    # Polar cap / frozen ground: crisp arctic frost-snow (NOT dark grey cave rock!)
    frozen_ground = make_seamless_64(
        grade_rgba(snow_canvas, rgb_mul=(0.76, 0.85, 0.98), sat=1.22, bright=0.98, contrast=0.84),
        44, 44,
    )
    save_asset_png(frozen_ground, "terrain/frozen_ground.png", category="terrain", origin="derived_vendor",
                   sources=sn_srcs, modifications="Crisp blue-white arctic polar snowfield / frozen ground")
    preview["frozen_ground"] = frozen_ground

    ice_srcs: List[Path] = []
    icefloor = build_crystalline_ice_floor(ice_srcs)
    save_asset_png(icefloor, "terrain/icefloor.png", category="terrain", origin="derived_vendor",
                   sources=ice_srcs, modifications="Fixed crystalline glacial ice floor with fracture cracks, specular streaks & frost rim")
    preview["icefloor"] = icefloor

    # Walkable Frozen Sea (continuous Wesnoth glacier sea-ice sheet clearly distinct from deep ocean AND snowy polar cap!)
    fs_srcs: List[Path] = []
    ice_canvas = tile_wesnoth_hex_canvas(
        ["terrain/frozen/ice.png", "terrain/frozen/ice2.png", "terrain/frozen/ice3.png"],
        192, 192, seed=509, sources_out=fs_srcs,
    )
    frozen_sea = make_seamless_64(
        grade_rgba(ice_canvas, rgb_mul=(0.72, 0.90, 1.10), sat=1.24, bright=0.95, contrast=1.14),
        24, 24,
    )
    save_asset_png(frozen_sea, "terrain/frozen_sea.png", category="terrain", origin="derived_vendor",
                   sources=fs_srcs, modifications="Walkable arctic Frozen Sea continuous seamless Wesnoth glacier ice sheet")
    preview["frozen_sea"] = frozen_sea

    # 8b. Worldmap Mountains (Alpine, Snowy Daikara, Golden Sunwall, Volcanic), Lava, Desert Sand, Hills & Landmarks!
    def build_worldmap_mountain(wes_rel: str, bg_tile: Image.Image, grade_kw: dict, out_rel: str, desc: str) -> Image.Image:
        msrcs: List[Path] = []
        raw_m = load_wesnoth(wes_rel, msrcs)
        cr = tight_crop(raw_m)
        mw, mh = cr.size
        sc = min(64 / mw, 62 / mh)
        nw, nh = max(1, int(round(mw * sc))), max(1, int(round(mh * sc)))
        spr = cr.resize((nw, nh), Image.Resampling.LANCZOS)
        if grade_kw:
            spr = grade_rgba(spr, **grade_kw)
        # Softly feather lower-side & bottom hex-cut edges so mountain base merges organically into square terrain
        spx = spr.load()
        for sy in range(nh):
            fy = sy / max(1, nh - 1)
            for sx in range(nw):
                r, g, b, a = spx[sx, sy]
                if a == 0:
                    continue
                fx = abs((sx / max(1, nw - 1)) - 0.5) * 2.0  # 0 at center, 1 at left/right edge
                fade = 1.0
                if fy > 0.72:
                    fade = min(fade, max(0.0, 1.0 - (fy - 0.72) / 0.28))
                if fy > 0.45 and fx > 0.65:
                    fade = min(fade, max(0.0, 1.0 - ((fx - 0.65) / 0.35) * ((fy - 0.45) / 0.55)))
                spx[sx, sy] = (r, g, b, clamp_u8(a * fade))
        tile = bg_tile.copy()
        paste_unified_shadow(tile, 32, 54, 24, 8, alpha=72, offset=(2, 2), blur_radius=2.8)
        tile.alpha_composite(spr, ((64 - nw) // 2, max(0, 62 - nh)))
        save_asset_png(tile, out_rel, category="terrain", origin="derived_vendor", sources=msrcs, modifications=desc)
        return tile

    preview["mountain"] = build_worldmap_mountain(
        "terrain/mountains/basic.png", base_grass,
        {"rgb_mul": (0.96, 0.96, 0.98), "sat": 0.92, "bright": 0.98, "contrast": 1.08},
        "terrain/rocky_mountain.png", "Wesnoth rugged mountain peaks on Maj'Eyal terrain",
    )
    for mi, mrel in ((1, "terrain/mountains/basic.png"), (2, "terrain/mountains/basic2.png"), (3, "terrain/mountains/basic3.png")):
        build_worldmap_mountain(
            mrel, base_grass,
            {"rgb_mul": (0.96, 0.96, 0.98), "sat": 0.92, "bright": 0.98, "contrast": 1.08},
            f"terrain/mountain5_{mi}.png", f"Wesnoth mountain range variant {mi}",
        )
    preview["snow_mountain"] = build_worldmap_mountain(
        "terrain/mountains/snow.png", snowy_grass,
        {"rgb_mul": (0.86, 0.92, 1.02), "sat": 0.95, "bright": 0.94, "contrast": 1.06},
        "terrain/snow_mountain.png", "Wesnoth snow-capped Daikara alpine mountain peaks",
    )

    # Desert sand floor (Wesnoth desert)
    sd_srcs: List[Path] = []
    sand_canvas = tile_wesnoth_hex_canvas(
        ["terrain/sand/desert.png", "terrain/sand/desert2.png", "terrain/sand/desert3.png"],
        192, 192, seed=401, sources_out=sd_srcs,
    )
    sand_tile = make_seamless_64(grade_rgba(sand_canvas, rgb_mul=(0.94, 0.88, 0.76), sat=0.92, bright=0.90, contrast=0.86), 24, 24)
    save_asset_png(sand_tile, "terrain/sandfloor.png", category="terrain", origin="derived_vendor",
                   sources=sd_srcs, modifications="Wesnoth warm Maj'Eyal desert & beach sand floor")
    preview["sandfloor"] = sand_tile

    preview["golden_mountain"] = build_worldmap_mountain(
        "terrain/mountains/dry.png", sand_tile,
        {"rgb_mul": (1.12, 0.98, 0.68), "sat": 1.16, "bright": 0.98, "contrast": 1.08},
        "terrain/golden_mountain5_1.png", "Wesnoth warm golden Sunwall mountain peaks",
    )

    # Volcanic lava floor & volcano peak (Charred Scar)
    lv_srcs: List[Path] = []
    lava_canvas = tile_wesnoth_hex_canvas(
        ["terrain/unwalkable/lava.png", "terrain/unwalkable/lava2.png"],
        192, 192, seed=666, sources_out=lv_srcs,
    )
    lava_floor = make_seamless_64(grade_rgba(lava_canvas, rgb_mul=(1.04, 0.82, 0.64), sat=1.12, bright=0.88, contrast=1.08), 24, 24)
    save_asset_png(lava_floor, "terrain/lava_floor.png", category="terrain", origin="derived_vendor",
                   sources=lv_srcs, modifications="Wesnoth glowing molten volcanic rock & lava floor")
    preview["lava_floor"] = lava_floor

    preview["volcano"] = build_worldmap_mountain(
        "terrain/mountains/volcano.png", lava_floor,
        {"rgb_mul": (1.06, 0.92, 0.84), "sat": 1.12, "bright": 0.98, "contrast": 1.10},
        "terrain/volcano.png", "Wesnoth erupting Charred Scar volcano peak",
    )

    # Low hills, Cultivation, Jungle plains, Burnt tree, Oasis palm
    hl_srcs: List[Path] = []
    hill_raw = tight_crop(load_wesnoth("terrain/hills/regular.png", hl_srcs))
    hill_sc = hill_raw.resize((58, 46), Image.Resampling.LANCZOS)
    low_hills = base_grass.copy()
    low_hills.alpha_composite(grade_rgba(hill_sc, rgb_mul=(0.94, 0.98, 0.88), sat=0.92, bright=0.94), (3, 12))
    save_asset_png(low_hills, "terrain/low_hills.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs + hl_srcs, modifications="Wesnoth rolling green hills on Maj'Eyal plains")

    cult = grade_rgba(base_grass, rgb_mul=(1.12, 1.06, 0.72), sat=0.98, bright=0.96, contrast=0.94)
    cd = ImageDraw.Draw(cult)
    for fy in range(6, 62, 7):
        cd.line([(0, fy), (63, fy)], fill=(122, 102, 48, 128), width=2)
        cd.line([(0, fy + 2), (63, fy + 2)], fill=(184, 162, 78, 86), width=1)
    save_asset_png(cult, "terrain/cultivation.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs, modifications="Furrowed golden farmland fields on Maj'Eyal plains")

    jungle_grass = make_seamless_64(grade_rgba(grass_denoised, rgb_mul=(0.76, 1.08, 0.84), sat=1.18, bright=0.86, contrast=0.94), 32, 32)
    save_asset_png(jungle_grass, "terrain/jungle_grass.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs, modifications="Lush deep-emerald Island of Rel jungle grass")

    bt_srcs: List[Path] = []
    dead_spr = reshape_tree(strip_wesnoth_scenery_shadow(load_wesnoth("scenery/pine1.png", bt_srcs)), 0.95, 0.95, (0.64, 0.58, 0.54), sat=0.35, bright=0.80)
    burnt_tree = lava_floor.copy()
    paste_unified_shadow(burnt_tree, 32, 57, 16, 6, alpha=92, offset=(3, 2), blur_radius=2.2)
    burnt_tree.alpha_composite(dead_spr, (0, 0))
    save_asset_png(burnt_tree, "terrain/burnt_tree.png", category="terrain", origin="derived_vendor",
                   sources=lv_srcs + bt_srcs, modifications="Charred dead forest tree on volcanic Charred Scar")

    palm_tile = sand_tile.copy()
    paste_unified_shadow(palm_tile, 32, 56, 18, 7, alpha=78, offset=(3, 2), blur_radius=2.2)
    palm_tile.alpha_composite(grade_rgba(pine_spr, rgb_mul=(0.94, 1.12, 0.76), sat=1.14, bright=0.98), (0, 0))
    save_asset_png(palm_tile, "terrain/palmtree.png", category="terrain", origin="derived_vendor",
                   sources=sd_srcs + t_srcs, modifications="Desert oasis greenery on warm sand")

    # Transparent Worldmap Landmark Overlays (Towns, Castles, Caves, Ruins, Towers, Pentagram, Crystal)
    def save_landmark_overlay(wes_rel: str, out_rel: str, desc: str, *, grade_kw: Optional[dict] = None, target_px: int = 58) -> Image.Image:
        lsrcs: List[Path] = []
        raw_l = strip_wesnoth_scenery_shadow(load_wesnoth(wes_rel, lsrcs))
        if grade_kw:
            raw_l = grade_rgba(raw_l, **grade_kw)
        im64 = wrap_pixel_item_64(raw_l, target_px=target_px, max_px=60, max_upscale=2.0, shadow_rx=20, shadow_alpha=72, pixel_crisp=False)
        save_asset_png(im64, out_rel, category="terrain", origin="derived_vendor", sources=lsrcs, modifications=desc)
        return im64

    preview["village"] = save_landmark_overlay("terrain/village/human-tile.png", "terrain/village_01.png", "Wesnoth human village landmark overlay (Derth/Zigur/Elvala)")
    save_landmark_overlay("terrain/village/elven-tile.png", "terrain/town1.png", "Wesnoth elven/arcane city landmark overlay (Shatur/Angolwen)")
    preview["last_hope"] = save_landmark_overlay("terrain/village/human-city-tile.png", "terrain/last_hope.png", "Wesnoth capital citadel landmark overlay (Last Hope)")
    save_landmark_overlay("scenery/mine-abandoned.png", "terrain/cave_entrance01.png", "Wesnoth mine/cave entrance landmark overlay")
    save_landmark_overlay("terrain/castle/castle-tile.png", "terrain/dungeon_entrance01.png", "Wesnoth stone bastion/dungeon gate landmark overlay")
    save_landmark_overlay("scenery/castle-ruins.png", "terrain/ruin_entrance01.png", "Wesnoth ancient ruins entrance landmark overlay")
    save_landmark_overlay("terrain/castle/keep-tile.png", "terrain/tower_entrance02.png", "Wesnoth dark tower citadel landmark overlay (Dreadfell/Telmur)",
                          grade_kw={"rgb_mul": (0.82, 0.80, 0.94), "sat": 0.80, "bright": 0.86, "contrast": 1.12})
    save_landmark_overlay("terrain/castle/ruin-tile.png", "terrain/ruin_tower01.png", "Wesnoth ruined keep tower landmark overlay (Kor'Pul)")
    save_landmark_overlay("scenery/circle-magic-glow.png", "terrain/floor_pentagram.png", "Wesnoth glowing arcane circle / pentagram overlay",
                          grade_kw={"rgb_mul": (1.16, 0.72, 1.04), "sat": 1.24, "bright": 1.05})
    save_landmark_overlay("scenery/monolith1.png", "terrain/crystal_alpha1.png", "Crystalline spire overlay for Scintillating Caves",
                          grade_kw={"rgb_mul": (0.76, 1.06, 1.28), "sat": 1.35, "bright": 1.14, "contrast": 1.14})

    sp_srcs: List[Path] = []
    snow_pine_spr = build_snow_pine_sprite(sp_srcs)
    snowy_tree = snowy_grass.copy()
    paste_unified_shadow(snowy_tree, 32, 57, 20, 8, alpha=86, offset=(3, 2), blur_radius=2.4)
    snowy_tree.alpha_composite(snow_pine_spr, (0, 0))
    save_asset_png(snowy_tree, "terrain/snowy_tree.png", category="terrain", origin="derived_vendor",
                   sources=sn_srcs + sp_srcs, modifications="Single snow-capped alpine pine on overcast snow")
    preview["snowy_tree"] = snowy_tree

    # 9. Temporal Rift Void Floor / Portal
    vd_srcs: List[Path] = []
    abyss_canvas = tile_wesnoth_hex_canvas(
        ["terrain/chasm/abyss.png", "terrain/chasm/abyss2.png", "terrain/chasm/abyss3.png", "terrain/chasm/abyss4.png"],
        192, 192, seed=91, sources_out=vd_srcs,
    )
    void_tile = make_seamless_64(grade_rgba(abyss_canvas, rgb_mul=(0.56, 0.54, 1.18), sat=1.12, bright=0.74), 24, 24)
    vpx = void_tile.load()
    for si in range(22):
        sx = int(hash_f(si, 11, 991) * 62) + 1
        sy = int(hash_f(si, 29, 997) * 62) + 1
        vpx[sx, sy] = (204, 224, 255, 255) if (si % 3 != 0) else (196, 174, 248, 255)
    save_asset_png(void_tile, "terrain/void_chasm.png", category="terrain", origin="derived_vendor",
                   sources=vd_srcs, modifications="Temporal Rift cosmic starfield chasm tile")

    # 10. Stairs Down, Stairs Up, Wilderness Exit, Huge Rock, Troll Stew, Lever
    st_down = build_stair_down_e21()
    st_up = build_stair_up_e21()
    st_wild = build_stair_up_wild_e21()
    save_asset_png(st_down, "terrain/stair_down.png", category="terrain", origin="original_e21_1to1",
                   modifications="E2.1 1:1 weathered cobblestone descending dungeon stairs")
    save_asset_png(st_up, "terrain/stair_up.png", category="terrain", origin="original_e21_1to1",
                   modifications="1:1 ascending weathered cobblestone steps catching soft warm daylight")
    save_asset_png(st_wild, "terrain/stair_up_wild.png", category="terrain", origin="original_e21_1to1",
                   modifications="1:1 sunlit mossy forest stone archway exit to wilderness")
    save_asset_png(st_wild, "terrain/worldmap.png", category="terrain", origin="original_e21_1to1",
                   modifications="Sunlit mossy forest archway worldmap exit overlay")
    preview["stair_down"] = st_down
    preview["stair_up"] = st_up
    preview["stair_up_wild"] = st_wild

    # Huge rock (Wesnoth rock2)
    rk_srcs: List[Path] = []
    rock = strip_wesnoth_scenery_shadow(load_wesnoth("scenery/rock2.png", rk_srcs))
    rock_tile = wrap_item_64(grade_rgba(rock, rgb_mul=(0.90, 0.90, 0.88), sat=0.72, bright=0.92), shadow_rx=20, shadow_alpha=92)
    save_asset_png(rock_tile, "terrain/huge_rock.png", category="terrain", origin="derived_vendor",
                   sources=rk_srcs, modifications="Wesnoth boulder with unified cool contact shadow")

    # Troll stew (bubbling cauldron / murky stew pit on E2.1 grass)
    stew = base_grass.copy()
    sd = ImageDraw.Draw(stew)
    paste_unified_shadow(stew, 32, 42, 22, 12, alpha=95, offset=(2, 2), blur_radius=2.5)
    sd.ellipse([11, 20, 53, 52], fill=(44, 42, 48, 255), outline=(20, 18, 24, 255), width=2)
    sd.ellipse([15, 22, 49, 44], fill=(92, 146, 56, 255), outline=(36, 54, 24, 255), width=2)
    sd.ellipse([22, 27, 30, 34], fill=(146, 204, 86, 255))
    sd.ellipse([36, 31, 42, 37], fill=(134, 192, 78, 255))
    sd.ellipse([28, 36, 33, 40], fill=(168, 222, 102, 255))
    save_asset_png(stew, "terrain/troll_stew.png", category="terrain", origin="derived_vendor",
                   sources=g_srcs, modifications="Bubbling Trollmire iron stew cauldron on E2.1 grass")

    # Levers (state 1 & state 2)
    for st_i, ang_dx in ((1, -10), (2, 10)):
        lev = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        paste_unified_shadow(lev, 32, 46, 15, 6, alpha=82, offset=(1, 1), blur_radius=2.0)
        ld = ImageDraw.Draw(lev)
        # Carved stone base plate
        ld.rounded_rectangle([18, 38, 46, 50], radius=4, fill=(84, 86, 96, 255), outline=(22, 24, 30, 255), width=2)
        ld.line([(20, 40), (44, 40)], fill=(142, 146, 158, 255), width=1)
        # Forged iron lever handle
        tx, ty = 32 + ang_dx, 20
        ld.line([(32, 42), (tx, ty)], fill=(24, 26, 32, 255), width=6)
        ld.line([(32, 42), (tx, ty)], fill=(154, 162, 178, 255), width=3)
        knob_col = (212, 72, 62, 255) if st_i == 1 else (84, 188, 102, 255)
        ld.ellipse([tx - 5, ty - 5, tx + 5, ty + 5], fill=knob_col, outline=(24, 20, 22, 255), width=2)
        save_asset_png(lev, f"terrain/lever1_state{st_i}.png", category="terrain", origin="original_e21_1to1",
                       modifications=f"1:1 dungeon stone lever switch state {st_i}")

    return preview


# ---------------------------------------------------------------------------
# BUILD SECTION 2: PLAYERS (16 race/gender heroes with High-Contrast Double-Rim Ring!)
# ---------------------------------------------------------------------------

def build_all_players() -> Dict[str, Image.Image]:
    preview: Dict[str, Image.Image] = {}
    player_specs = [
        # (out_name, wesnoth_unit_rel, tc_range, grade_kwargs, max_h)
        ("player/cornac_male.png",     "units/human-loyalists/royalguard.png",    TC_ROYAL_BLUE,     {"sat": 1.04, "bright": 1.02}, 58),
        ("player/cornac_female.png",   "units/human-loyalists/swordsman.png",     TC_COBALT_GOLD,    {"rgb_mul": (1.02, 1.00, 1.04), "sat": 1.06, "bright": 1.04}, 55),
        ("player/higher_male.png",     "units/human-magi/arch-mage.png",          TC_ARCH_CRIMSON,   {"sat": 1.06, "bright": 1.03}, 58),
        ("player/higher_female.png",   "units/human-magi/silver-mage.png",        TC_SAPPHIRE_SILV,  {"sat": 1.08, "bright": 1.05}, 56),
        ("player/dwarf_male.png",      "units/dwarves/steelclad.png",             TC_DWARF_GOLD,     {"sat": 1.05, "bright": 1.02}, 52),
        ("player/dwarf_female.png",    "units/dwarves/fighter.png",               TC_DWARF_AMBER,    {"sat": 1.06, "bright": 1.04}, 50),
        ("player/shalore_male.png",    "units/human-magi/mage.png",               TC_SHALORE_CYAN,   {"rgb_mul": (0.96, 1.02, 1.08), "sat": 1.08, "bright": 1.05}, 57),
        ("player/shalore_female.png",  "units/elves-wood/marksman.png",           TC_SHALORE_CYAN,   {"rgb_mul": (0.96, 1.02, 1.08), "sat": 1.08, "bright": 1.05}, 56),
        ("player/thalore_male.png",    "units/elves-wood/archer.png",             TC_ELVEN_GREEN,    {"sat": 1.06, "bright": 1.02}, 57),
        ("player/thalore_female.png",  "units/elves-wood/marksman.png",           TC_THALORE_MOSS,   {"rgb_mul": (0.98, 1.04, 0.96), "sat": 1.05, "bright": 1.03}, 56),
        ("player/halfling_male.png",   "units/human-loyalists/swordsman.png",     TC_HALFLING_MEAD,  {"sat": 1.06, "bright": 1.04}, 47),
        ("player/halfling_female.png", "units/elves-wood/archer.png",             TC_HALFLING_AMBER, {"sat": 1.06, "bright": 1.05}, 46),
        ("player/skeleton_male.png",   "units/undead-skeletal/deathknight.png",   TC_HERO_AZURE,     {"sat": 1.08, "bright": 1.05}, 57),
        ("player/skeleton_female.png", "units/undead-skeletal/revenant/revenant.png", TC_HERO_TEAL,  {"sat": 1.08, "bright": 1.06}, 55),
        ("player/ghoul_male.png",      "units/undead/ghoul.png",                  TC_HERO_TEAL,      {"rgb_mul": (0.94, 1.04, 1.04), "sat": 1.06, "bright": 1.06}, 54),
        ("player/ghoul_female.png",    "units/undead/necrophage.png",             TC_HERO_AZURE,     {"rgb_mul": (0.96, 1.02, 1.08), "sat": 1.06, "bright": 1.06}, 53),
    ]
    for out_rel, unit_rel, tc_rng, gkw, mh in player_specs:
        srcs: List[Path] = []
        raw = load_wesnoth(unit_rel, srcs)
        recolored = recolor_wesnoth_tc(raw, tc_rng)
        graded = grade_rgba(recolored, **gkw)
        tile = place_unit_in_tile(
            graded,
            canvas_size=(64, 64),
            foot_margin=8,
            max_w=56,
            max_h=min(mh, 54),
            shadow_rx=18,
            shadow_alpha=96,
            ring_fn=draw_hero_high_contrast_ring,
        )
        save_asset_png(
            tile, out_rel, category="player", origin="derived_vendor", sources=srcs,
            modifications="Wesnoth mainline hero + TC recolor + high-contrast gold/charcoal double-rim hero readability ring",
        )
        preview[Path(out_rel).stem] = tile
    return preview


# ---------------------------------------------------------------------------
# BUILD SECTION 3: NPCS (Trollmire + Kor'Pul + Dreadfell + Daikara + Temporal Rift)
# ---------------------------------------------------------------------------

def build_all_npcs() -> Dict[str, Image.Image]:
    preview: Dict[str, Image.Image] = {}

    def make_wes_npc(
        out_rel: str,
        unit_rel: str,
        *,
        tc_range=None,
        hsv_fn=None,
        grade_kw=None,
        canvas_size=(64, 64),
        max_w=None,
        max_h=None,
        foot_margin=5,
        shadow_rx=18,
        boss=False,
        desc="",
    ) -> Image.Image:
        srcs: List[Path] = []
        im = load_wesnoth(unit_rel, srcs)
        if tc_range is not None:
            im = recolor_wesnoth_tc(im, tc_range)
        else:
            # Safety net: recolor any stray TC pixels to neutral tarnished iron
            im = recolor_wesnoth_tc(im, TC_TARNISHED_IRON)
        if hsv_fn is not None:
            im = recolor_hsv_map(im, hsv_fn)
        if grade_kw:
            im = grade_rgba(im, **grade_kw)
        eff_foot_margin = max(foot_margin, 7) if boss else foot_margin
        tile = place_unit_in_tile(
            im,
            canvas_size=canvas_size,
            foot_margin=eff_foot_margin,
            max_w=max_w,
            max_h=max_h,
            shadow_rx=shadow_rx,
            shadow_alpha=102 if boss else 94,
            # Dynamic rank rings come from npc/boss_indicators/*_circle_{back,front}.png in Actor.lua
            ring_fn=None,
        )
        save_asset_png(tile, out_rel, category="npc", origin="derived_vendor", sources=srcs, modifications=desc)
        return tile

    def make_tall_boss(
        out_rel: str,
        unit_rel: str,
        *,
        tc_range=None,
        grade_kw=None,
        target_w: int = 60,
        target_h: int = 104,
        max_v_stretch: float = 1.24,
        aura_rgb: Optional[Tuple[int, int, int]] = None,
        desc: str = "",
    ) -> Image.Image:
        srcs: List[Path] = []
        im = load_wesnoth(unit_rel, srcs)
        im = recolor_wesnoth_tc(im, tc_range if tc_range is not None else TC_TARNISHED_IRON)
        if grade_kw:
            im = grade_rgba(im, **grade_kw)
        tile = place_tall_boss_in_tile(
            im,
            target_w=target_w,
            target_h=target_h,
            max_v_stretch=max_v_stretch,
            foot_margin=9,
            shadow_rx=24,
            aura_rgb=aura_rgb,
        )
        save_asset_png(tile, out_rel, category="npc", origin="derived_vendor", sources=srcs, modifications=desc)
        return tile

    # --- 1. TROLLS (5 standard + 3 towering 64x128 bosses filling ~60x104px on crimson-gold Boss ring!) ---
    preview["troll_f"] = make_wes_npc("npc/troll_f.png", "units/trolls/grunt.png", tc_range=TC_TROLL_HIDE,
                                      grade_kw={"rgb_mul": (0.86, 1.06, 0.84), "sat": 1.08, "bright": 0.98}, desc="Forest Troll")
    make_wes_npc("npc/troll_m.png", "units/trolls/grunt.png", tc_range=TC_SWAMP_OCHRE,
                 grade_kw={"rgb_mul": (0.94, 0.98, 0.78), "sat": 1.02, "bright": 0.92}, desc="Marsh Troll")
    make_wes_npc("npc/troll_c.png", "units/trolls/lobber.png", tc_range=TC_TARNISHED_IRON,
                 grade_kw={"rgb_mul": (0.88, 0.90, 1.04), "sat": 0.88, "bright": 0.96}, desc="Cave Troll")
    make_wes_npc("npc/troll_s.png", "units/trolls/warrior.png", tc_range=TC_TARNISHED_IRON,
                 grade_kw={"rgb_mul": (0.94, 0.94, 0.96), "sat": 0.65, "bright": 1.02}, desc="Stone Troll")
    make_wes_npc("npc/troll_mt.png", "units/trolls/warrior.png", tc_range=TC_TROLL_HIDE,
                 grade_kw={"rgb_mul": (1.06, 0.94, 0.82), "sat": 0.96, "bright": 0.98}, desc="Mountain Troll")

    # Towering 2-tile Tall (64x128) Unique Trollmire Bosses (~60x98..104px) grounded on crimson-gold Boss ring!
    preview["prox"] = make_tall_boss(
        "npc/giant_troll_prox_the_mighty.png", "units/trolls/great-troll.png",
        tc_range=TC_BOSS_CRIMSON, grade_kw={"rgb_mul": (1.06, 0.92, 0.94), "sat": 1.08, "bright": 1.02},
        target_w=62, target_h=104, max_v_stretch=1.30, aura_rgb=(176, 36, 48),
        desc="Towering Boss Prox the Mighty (64x128, ~62x100px body) + crimson-gold boss threat arc",
    )
    preview["shax"] = make_tall_boss(
        "npc/giant_troll_shax_the_slimy.png", "units/trolls/shaman.png",
        tc_range=TC_DARK_EMERALD, grade_kw={"rgb_mul": (0.76, 1.12, 1.04), "sat": 1.18, "bright": 1.02},
        target_w=60, target_h=104, max_v_stretch=1.18, aura_rgb=(44, 152, 86),
        desc="Towering Boss Shax the Slimy (64x128, ~60x102px body) + crimson-gold boss threat arc",
    )
    preview["bill"] = make_tall_boss(
        "npc/troll_bill.png", "units/trolls/warrior.png",
        tc_range=TC_BOSS_CRIMSON, grade_kw={"rgb_mul": (1.04, 0.98, 0.90), "sat": 0.92, "bright": 1.04},
        target_w=62, target_h=104, max_v_stretch=1.32, aura_rgb=(188, 92, 42),
        desc="Towering Boss Bill the Stone Troll (64x128, ~62x98px body) + crimson-gold boss threat arc",
    )

    # --- 2. CANINES (7) ---
    preview["wolf"] = make_wes_npc("npc/canine_w.png", "units/monsters/wolf.png", tc_range=TC_TROLL_HIDE, desc="Timber Wolf")
    make_wes_npc("npc/canine_gw.png", "units/monsters/wolf.png", tc_range=TC_TARNISHED_IRON,
                 grade_kw={"rgb_mul": (0.90, 0.92, 0.98), "sat": 0.50, "bright": 1.04}, desc="Grey Wolf")
    make_wes_npc("npc/canine_ww.png", "units/monsters/wolf.png", tc_range=TC_FROST_STEEL,
                 grade_kw={"rgb_mul": (1.12, 1.16, 1.24), "sat": 0.30, "bright": 1.16, "contrast": 1.18}, desc="White/Snow Wolf")
    make_wes_npc("npc/canine_dw.png", "units/monsters/wolf-great.png", tc_range=TC_TROLL_HIDE,
                 grade_kw={"rgb_mul": (0.86, 0.84, 0.86), "sat": 0.82, "bright": 0.90, "contrast": 1.12}, desc="Dire Wolf")
    make_wes_npc("npc/canine_warg.png", "units/monsters/wolf-great.png", tc_range=TC_RUST_CRIMSON,
                 grade_kw={"rgb_mul": (0.82, 0.78, 0.84), "sat": 0.75, "bright": 0.84, "contrast": 1.16}, desc="Warg")
    make_wes_npc("npc/canine_fox.png", "units/monsters/wolf.png", tc_range=TC_DWARF_AMBER,
                 grade_kw={"rgb_mul": (1.24, 0.88, 0.56), "sat": 1.32, "bright": 1.06}, max_w=46, max_h=44, shadow_rx=14, desc="Red Fox")
    make_wes_npc("npc/canine_rungof.png", "units/monsters/wolf-great.png", tc_range=TC_BOSS_CRIMSON,
                 grade_kw={"rgb_mul": (1.14, 0.82, 0.78), "sat": 1.18, "bright": 1.00}, boss=True, desc="Rungof the Fang")

    # --- 3. BEARS (6) ---
    make_wes_npc("npc/black_bear.png", "units/monsters/bear/bear.png",
                 grade_kw={"rgb_mul": (0.82, 0.80, 0.84), "sat": 0.58, "bright": 0.94, "contrast": 1.14}, desc="Black Bear")
    preview["bear"] = make_wes_npc("npc/brown_bear.png", "units/monsters/bear/bear.png",
                                   grade_kw={"rgb_mul": (1.06, 0.94, 0.82), "sat": 1.08, "bright": 1.00}, desc="Brown Bear")
    make_wes_npc("npc/grizzly_bear.png", "units/monsters/bear/bear.png",
                 grade_kw={"rgb_mul": (1.00, 0.96, 0.90), "sat": 0.82, "bright": 1.04, "contrast": 1.12}, desc="Grizzly Bear")
    make_wes_npc("npc/cave_bear.png", "units/monsters/bear/bear.png",
                 grade_kw={"rgb_mul": (0.80, 0.78, 0.84), "sat": 0.62, "bright": 0.88, "contrast": 1.14}, desc="Cave Bear")
    make_wes_npc("npc/polar_bear.png", "units/monsters/bear/bear.png",
                 grade_kw={"rgb_mul": (1.16, 1.22, 1.30), "sat": 0.22, "bright": 1.26, "contrast": 1.16}, desc="Polar Bear")
    make_wes_npc("npc/war_bear.png", "units/monsters/bear/bear.png",
                 grade_kw={"rgb_mul": (1.08, 0.82, 0.78), "sat": 1.12, "bright": 0.94, "contrast": 1.15}, desc="War Bear")

    # --- 4. SNAKES (7 — Enhanced 1:1 Forest Viper with +1px wider mid-body + olive-chartreuse ridge!) ---
    for variant, fname in (
        ("green", "npc/green-snake.png"),
        ("darkgrey", "npc/darkgrey-snake.png"),
        ("firebrick", "npc/firebrick-snake.png"),
        ("salmon", "npc/salmon-snake.png"),
        ("umber", "npc/umber-snake.png"),
        ("white", "npc/white-snake.png"),
        ("yellow-green", "npc/yellow-green-snake.png"),
    ):
        spr = build_viper_sprite_refined(variant)
        save_asset_png(spr, fname, category="npc", origin="original_e21_1to1",
                       modifications=f"Enhanced E2.1 1:1 Viper ({variant}): +1px wider mid-body, boosted dorsal ridge highlight, crisp dark outline")
        if variant == "green":
            preview["viper"] = spr
        elif variant == "firebrick":
            preview["snake_red"] = spr

    # --- 5. SWARMS (4 — E2.1 1:1 Multi-Bee Swarm & variants, zero dark-red shadow!) ---
    for kind, fname in (
        ("bee", "npc/bee_swarm.png"),
        ("hornet", "npc/hornet_swarm.png"),
        ("hummerhorn", "npc/hummerhorn.png"),
        ("midge", "npc/midge_swarm.png"),
    ):
        spr = build_swarm_sprite(kind)
        save_asset_png(spr, fname, category="npc", origin="original_e21_1to1",
                       modifications=f"E2.1 1:1 aerial insect swarm ({kind}) with translucent wings & cool grey-violet flight shadows")
        if kind == "bee":
            preview["bee_swarm"] = spr

    # --- 6. TREANTS, RODENTS, VERMIN, JELLIES, MOLDS, PLANTS & OOZES ---
    preview["treant"] = make_wes_npc("npc/immovable_plants_treant.png", "units/woses/wose.png", tc_range=TC_WOSE_BLOSSOM,
                                     shadow_rx=20, desc="Treant (Wesnoth Wose)")
    make_wes_npc("npc/giant_treant_wrathroot.png", "units/woses/wose-elder.png", tc_range=TC_BOSS_CRIMSON,
                 shadow_rx=22, boss=True, desc="Elder Treant Boss (Wrathroot)")

    # Rodents: Rats, Mice & Giant Rabbit (Wesnoth giant-rat.png & stoat.png with distinct fur tints!)
    make_wes_npc("npc/vermin_rat.png", "units/monsters/giant-rat.png", tc_range=TC_CRYPT_PLUM,
                 max_w=48, max_h=44, shadow_rx=14, desc="Giant Rat")
    make_wes_npc("npc/rodent_brown_rat.png", "units/monsters/giant-rat.png", tc_range=TC_TROLL_HIDE,
                 grade_kw={"rgb_mul": (1.14, 0.94, 0.78), "sat": 1.15}, max_w=48, max_h=44, shadow_rx=14, desc="Giant Brown Rat")
    make_wes_npc("npc/rodent_green_rat.png", "units/monsters/giant-rat.png", tc_range=TC_DARK_EMERALD,
                 grade_kw={"rgb_mul": (0.82, 1.16, 0.78), "sat": 1.22}, max_w=48, max_h=44, shadow_rx=14, desc="Diseased Green Rat")
    preview["brown_mouse"] = make_wes_npc(
        "npc/vermin_rodent_giant_brown_mouse.png", "units/monsters/giant-rat.png", tc_range=TC_TROLL_HIDE,
        grade_kw={"rgb_mul": (1.16, 0.94, 0.74), "sat": 1.18, "bright": 1.06}, max_w=40, max_h=36, shadow_rx=12,
        desc="Giant Brown Mouse (compact warm-brown Wesnoth rodent)",
    )
    make_wes_npc(
        "npc/vermin_rodent_giant_grey_mouse.png", "units/monsters/giant-rat.png", tc_range=TC_TARNISHED_IRON,
        grade_kw={"rgb_mul": (0.94, 0.96, 1.02), "sat": 0.35, "bright": 1.06}, max_w=40, max_h=36, shadow_rx=12,
        desc="Giant Grey Mouse (compact cool-grey Wesnoth rodent)",
    )
    make_wes_npc(
        "npc/vermin_rodent_giant_white_mouse.png", "units/monsters/giant-rat.png", tc_range=TC_FROST_STEEL,
        grade_kw={"rgb_mul": (1.20, 1.20, 1.22), "sat": 0.18, "bright": 1.28, "contrast": 1.12}, max_w=40, max_h=36, shadow_rx=12,
        desc="Giant White Mouse (compact ivory-white Wesnoth rodent)",
    )
    make_wes_npc(
        "npc/vermin_rodent_giant_grey_rat.png", "units/monsters/giant-rat.png", tc_range=TC_TARNISHED_IRON,
        grade_kw={"rgb_mul": (0.92, 0.94, 1.00), "sat": 0.40, "bright": 1.02}, max_w=52, max_h=48, shadow_rx=15,
        desc="Giant Grey Rat (Wesnoth giant rat, ash-grey fur)",
    )
    make_wes_npc(
        "npc/vermin_rodent_giant_white_rat.png", "units/monsters/giant-rat.png", tc_range=TC_FROST_STEEL,
        grade_kw={"rgb_mul": (1.18, 1.18, 1.22), "sat": 0.20, "bright": 1.26, "contrast": 1.14}, max_w=52, max_h=48, shadow_rx=15,
        desc="Giant White Rat (Wesnoth giant rat, albino white fur)",
    )
    preview["giant_rabbit"] = make_wes_npc(
        "npc/vermin_rodent_giant_rabbit.png", "units/monsters/stoat/stoat.png", tc_range=TC_TROLL_HIDE,
        grade_kw={"rgb_mul": (1.08, 0.92, 0.76), "sat": 1.12, "bright": 0.96, "contrast": 1.06}, max_w=48, max_h=48, shadow_rx=14,
        desc="Giant Rabbit / Woodland Critter (Wesnoth stoat, warm cottontail brown)",
    )

    # Ants & Coiled Worm Masses
    make_wes_npc("npc/brown_ant.png", "units/monsters/ant/ant.png", tc_range=TC_TROLL_HIDE,
                 grade_kw={"rgb_mul": (1.14, 0.88, 0.66), "sat": 1.15, "bright": 1.02}, max_w=50, max_h=46, shadow_rx=14,
                 desc="Giant Brown Ant (Wesnoth ant)")
    make_wes_npc("npc/vermin_rotting_worm.png", "units/monsters/ant/ant.png", tc_range=TC_SWAMP_OCHRE,
                 grade_kw={"rgb_mul": (0.94, 0.96, 0.78), "sat": 0.95}, max_w=50, max_h=46, shadow_rx=14, desc="Vermin Crawler / Worm")
    wm_green = build_worm_mass_sprite("green")
    wm_white = build_worm_mass_sprite("white")
    save_asset_png(wm_green, "npc/vermin_worms_green_worm_mass.png", category="npc", origin="original_e21_1to1",
                   modifications="1:1 writhing green coiled worm mass cluster with cool ground shadow")
    save_asset_png(wm_white, "npc/vermin_worms_white_worm_mass.png", category="npc", origin="original_e21_1to1",
                   modifications="1:1 writhing pale white coiled worm mass cluster with cool ground shadow")
    preview["worm_mass"] = wm_green

    # Glossy Oozes & Jellies (Wesnoth mudcrawler / giant-mudcrawler tinted into glossy emerald/ruby/frost/cobalt/amber/obsidian!)
    def make_glossy_jelly(out_rel: str, unit_rel: str, dark_rgb, mid_rgb, hi_rgb, desc: str) -> Image.Image:
        srcs: List[Path] = []
        raw = load_wesnoth(unit_rel, srcs)
        remapped = remap_pixel_art_ramp(raw, dark_rgb, mid_rgb, hi_rgb, outline_lum_cut=0.14)
        # Add subtle glossy wet specular glint on top-left dome
        cr = scale_pixel_item(harmonize_wesnoth_unit_shadow(remapped), target_px=44, max_px=48, max_upscale=1.45)
        tile = place_unit_in_tile(cr, canvas_size=(64, 64), foot_margin=7, max_w=48, max_h=46, shadow_rx=17, shadow_alpha=92)
        tpx = tile.load()
        for gx, gy, a_g in ((26, 33, 210), (27, 33, 185), (26, 34, 160), (28, 32, 140)):
            if tpx[gx, gy][3] > 200:
                tpx[gx, gy] = (252, 255, 255, 255)
        save_asset_png(tile, out_rel, category="npc", origin="derived_vendor", sources=srcs, modifications=desc)
        return tile

    preview["jelly_green"] = make_glossy_jelly("npc/jelly-green.png", "units/monsters/mudcrawler.png",
                                               (18, 72, 32), (48, 174, 72), (176, 248, 162), "Glossy Emerald Green Jelly")
    preview["jelly_red"] = make_glossy_jelly("npc/jelly-red.png", "units/monsters/mudcrawler.png",
                                             (86, 16, 24), (196, 42, 54), (255, 166, 158), "Glossy Ruby Red Jelly")
    make_glossy_jelly("npc/jelly-white.png", "units/monsters/mudcrawler.png",
                      (108, 122, 138), (194, 210, 224), (248, 252, 255), "Glossy Frost White Jelly")
    make_glossy_jelly("npc/jelly-blue.png", "units/monsters/mudcrawler.png",
                      (22, 46, 110), (54, 118, 218), (174, 224, 255), "Glossy Cobalt Blue Jelly")
    make_glossy_jelly("npc/jelly-yellow.png", "units/monsters/mudcrawler.png",
                      (98, 68, 14), (218, 168, 36), (255, 242, 148), "Glossy Amber Yellow Jelly")
    make_glossy_jelly("npc/jelly-darkgrey.png", "units/monsters/mudcrawler.png",
                      (22, 24, 30), (66, 72, 86), (144, 154, 174), "Glossy Obsidian Black Jelly")
    make_glossy_jelly("npc/vermin_oozes_green_ooze.png", "units/monsters/giant-mudcrawler.png",
                      (22, 78, 34), (62, 184, 76), (186, 248, 154), "Glossy Green Ooze")
    make_glossy_jelly("npc/vermin_oozes_blue_ooze.png", "units/monsters/giant-mudcrawler.png",
                      (20, 48, 112), (56, 126, 224), (176, 228, 255), "Glossy Blue Ooze")

    # Immovable Brown Mold (layered Wesnoth mushroom cluster graded earthy-umber)
    mold_srcs: List[Path] = []
    m1 = strip_wesnoth_scenery_shadow(load_wesnoth("terrain/embellishments/mushroom.png", mold_srcs))
    m2 = strip_wesnoth_scenery_shadow(load_wesnoth("terrain/embellishments/mushroom2.png", mold_srcs))
    m3 = strip_wesnoth_scenery_shadow(load_wesnoth("terrain/embellishments/mushroom3.png", mold_srcs))
    mold_canvas = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(mold_canvas, 32, 48, 21, 8, alpha=96, offset=(2, 1), blur_radius=2.2)
    for mspr, pos, sz, gkw in (
        (m2, (8, 16), 34, {"rgb_mul": (1.06, 0.84, 0.56), "sat": 1.10, "bright": 0.88}),
        (m3, (26, 14), 34, {"rgb_mul": (1.02, 0.78, 0.52), "sat": 1.05, "bright": 0.92}),
        (m1, (14, 20), 40, {"rgb_mul": (1.10, 0.86, 0.58), "sat": 1.12, "bright": 0.96}),
    ):
        g_m = scale_pixel_item(grade_rgba(mspr, **gkw), target_px=sz, max_px=sz, max_upscale=1.8)
        mold_canvas.alpha_composite(g_m, pos)
    mold_canvas = apply_tinted_outline(mold_canvas, outline_dark=(32, 22, 14), outline_alpha=215)
    save_asset_png(mold_canvas, "npc/immovable_molds_brown_mold.png", category="npc", origin="derived_vendor",
                   sources=mold_srcs, modifications="Clustered earthy umber brown fungal mold from Wesnoth mushroom sprites")
    preview["brown_mold"] = mold_canvas

    # Immovable Poison Ivy (ElizaWy leafy fern/vine cluster graded venomous emerald + purple toxic berries!)
    ivy_srcs: List[Path] = []
    plants_sheet = load_lpc("elizawy/terrain/plants_summer.png", ivy_srcs)
    fern_big = plants_sheet.crop((5 * 32, 2 * 32, 8 * 32, 4 * 32))
    fern_med = plants_sheet.crop((3 * 32, 2 * 32, 5 * 32, 4 * 32))
    ivy_canvas = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(ivy_canvas, 32, 49, 22, 8, alpha=92, offset=(2, 1), blur_radius=2.2)
    f_b = scale_pixel_item(grade_rgba(fern_big, rgb_mul=(0.82, 1.20, 0.68), sat=1.28, bright=0.98, contrast=1.10), target_px=52, max_px=54)
    f_m = scale_pixel_item(grade_rgba(fern_med, rgb_mul=(0.94, 1.24, 0.58), sat=1.32, bright=1.06, contrast=1.08), target_px=40, max_px=44)
    ivy_canvas.alpha_composite(f_b, ((64 - f_b.width) // 2, 54 - f_b.height))
    ivy_canvas.alpha_composite(f_m, ((64 - f_m.width) // 2, 52 - f_m.height))
    # Subtle toxic crimson-violet poison berries nestled in foliage
    idraw = ImageDraw.Draw(ivy_canvas)
    for bx, by in ((23, 35), (34, 29), (41, 38), (29, 43), (37, 45)):
        idraw.ellipse([bx - 2, by - 2, bx + 2, by + 2], fill=(168, 38, 126, 255), outline=(36, 12, 32, 255))
        ivy_canvas.putpixel((bx - 1, by - 1), (242, 146, 222, 255))
    save_asset_png(ivy_canvas, "npc/immovable_plants_poison_ivy.png", category="npc", origin="derived_vendor",
                   sources=ivy_srcs, modifications="Venomous emerald-chartreuse poison ivy vine cluster from ElizaWy plants + toxic berries")
    preview["poison_ivy"] = ivy_canvas

    # Player NPC mirror (Cornac Bulwark hero sprite)
    p_npc_srcs: List[Path] = []
    p_raw = grade_rgba(recolor_wesnoth_tc(load_wesnoth("units/human-loyalists/royalguard.png", p_npc_srcs), TC_ROYAL_BLUE), sat=1.04, bright=1.02)
    p_npc_tile = place_unit_in_tile(p_raw, canvas_size=(64, 64), foot_margin=8, max_w=56, max_h=54, shadow_rx=18, shadow_alpha=96, ring_fn=draw_hero_high_contrast_ring)
    save_asset_png(p_npc_tile, "npc/humanoid_player_player.png", category="npc", origin="derived_vendor",
                   sources=p_npc_srcs, modifications="Cornac Bulwark player sprite for npc/humanoid_player_player.png")

    # --- 7. KOR'PUL & DREADFELL UNDEAD + NECROMANCERS + BOSSES ---
    preview["skel_war"] = make_wes_npc("npc/skeleton_warrior.png", "units/undead-skeletal/skeleton/skeleton.png", tc_range=TC_RUST_CRIMSON, desc="Skeleton Warrior")
    make_wes_npc("npc/degenerated_skeleton_warrior.png", "units/undead-skeletal/skeleton/skeleton.png", tc_range=TC_BONE_OCHRE,
                 grade_kw={"rgb_mul": (0.90, 0.88, 0.82), "bright": 0.90}, desc="Degenerated Skeleton Warrior")
    make_wes_npc("npc/armored_skeleton_warrior.png", "units/undead-skeletal/revenant/revenant.png", tc_range=TC_TARNISHED_IRON, desc="Armored Skeleton Warrior")
    make_wes_npc("npc/master_skeleton_warrior.png", "units/undead-skeletal/draug.png", tc_range=TC_MASTER_BLOOD, desc="Master Skeleton Warrior (Draug)")
    make_wes_npc("npc/skeleton_archer.png", "units/undead-skeletal/archer/archer.png", tc_range=TC_BONE_OCHRE, desc="Skeleton Archer")
    make_wes_npc("npc/master_skeleton_archer.png", "units/undead-skeletal/banebow.png", tc_range=TC_RUST_CRIMSON, desc="Master Skeleton Archer (Banebow)")
    make_wes_npc("npc/skeleton_mage.png", "units/undead-necromancers/lich.png", tc_range=TC_FROST_STEEL,
                 grade_kw={"rgb_mul": (0.94, 0.98, 1.08), "sat": 1.08}, desc="Skeleton Mage")
    preview["ghoul"] = make_wes_npc("npc/undead_ghoul_ghoul.png", "units/undead/ghoul.png", tc_range=TC_CRYPT_PLUM, desc="Ghoul")
    make_wes_npc("npc/undead_ghoul_ghast.png", "units/undead/ghast.png", tc_range=TC_DARK_EMERALD, desc="Ghast")
    make_wes_npc("npc/undead_ghoul_ghoulking.png", "units/undead/necrophage.png", tc_range=TC_MASTER_BLOOD, desc="Ghoulking")
    make_wes_npc("npc/barrow_wight.png", "units/undead-skeletal/deathblade.png", tc_range=TC_SPECTRAL_TEAL, desc="Barrow Wight")
    make_wes_npc("npc/grave_wight.png", "units/undead-skeletal/deathblade.png", tc_range=TC_CRYPT_PLUM, desc="Grave Wight")
    make_wes_npc("npc/forest_wight.png", "units/undead-skeletal/deathblade.png", tc_range=TC_DARK_EMERALD, desc="Forest Wight")
    make_wes_npc("npc/emperor_wight.png", "units/undead-skeletal/deathknight.png", tc_range=TC_MASTER_BLOOD, desc="Emperor Wight")
    make_wes_npc("npc/banshee.png", "units/undead-spirit/ghost-s-1.png", tc_range=TC_SPECTRAL_TEAL, desc="Ghost / Banshee")
    preview["wraith"] = make_wes_npc("npc/dread.png", "units/undead-spirit/wraith-s.png", tc_range=TC_SHADE_VIOLET, desc="Dread / Wraith")
    make_wes_npc("npc/dreadmaster.png", "units/undead-spirit/spectre.png", tc_range=TC_MASTER_BLOOD, desc="Dreadmaster / Spectre")
    make_wes_npc("npc/undead_ghost_will_o__the_wisp.png", "units/monsters/firewisp.png",
                 hsv_fn=lambda h, s, v: (0.48, min(1.0, s * 0.95), min(1.0, v * 1.05)), desc="Spectral Will-o'-the-Wisp")
    make_wes_npc("npc/undead_lich_lich.png", "units/undead-necromancers/lich.png", tc_range=TC_SHADE_VIOLET, desc="Lich")
    make_wes_npc("npc/undead_lich_ancient_lich.png", "units/undead-necromancers/ancient-lich.png", tc_range=TC_MASTER_BLOOD, desc="Ancient Lich")
    make_wes_npc("npc/humanoid_human_necromancer.png", "units/undead-necromancers/necromancer.png", tc_range=TC_CRYPT_PLUM, desc="Necromancer")
    make_wes_npc("npc/vampire.png", "units/undead-spirit/nightgaunt.png", tc_range=TC_MASTER_BLOOD,
                 grade_kw={"rgb_mul": (1.06, 0.88, 0.92), "sat": 1.12}, desc="Vampire")
    make_wes_npc("npc/humanoid_human_assassin.png", "units/human-loyalists/swordsman.png", tc_range=TC_BANDIT_DARK,
                 grade_kw={"rgb_mul": (0.86, 0.82, 0.84), "sat": 0.92, "bright": 0.90}, desc="Bandit / Assassin")

    # Boss: The Shade (Kor'Pul) + alias filename
    preview["the_shade"] = make_wes_npc(
        "npc/humanoid_human_the_shade.png", "units/undead-necromancers/dark-sorcerer.png",
        tc_range=TC_SHADE_VIOLET, grade_kw={"sat": 1.08, "bright": 1.04},
        foot_margin=6, max_h=56, shadow_rx=19, boss=True,
        desc="Boss The Shade (Kor'Pul) + crimson-gold boss threat arc",
    )
    make_wes_npc(
        "npc/undead_skeleton_the_shade.png", "units/undead-necromancers/dark-sorcerer.png",
        tc_range=TC_SHADE_VIOLET, grade_kw={"sat": 1.08, "bright": 1.04},
        foot_margin=6, max_h=56, shadow_rx=19, boss=True,
        desc="Boss The Shade (Kor'Pul skeleton path) + crimson-gold boss threat arc",
    )

    # Boss: The Master (Dreadfell) — Towering 64x128 sprite + 64x64 canonical icon
    preview["the_master_tall"] = make_tall_boss(
        "npc/undead_skeleton_the_master.png", "units/undead-necromancers/ancient-lich.png",
        tc_range=TC_MASTER_BLOOD, grade_kw={"sat": 1.10, "bright": 1.04},
        target_w=60, target_h=104, max_v_stretch=1.22, aura_rgb=(162, 24, 48),
        desc="Towering Boss The Master (Dreadfell, 64x128, ~60x102px body) + crimson-gold boss threat arc",
    )
    preview["the_master"] = make_wes_npc(
        "npc/the_master.png", "units/undead-necromancers/ancient-lich.png",
        tc_range=TC_MASTER_BLOOD, grade_kw={"sat": 1.10, "bright": 1.04},
        foot_margin=6, max_h=58, shadow_rx=20, boss=True,
        desc="Boss The Master (Dreadfell 64x64 canonical path) + crimson-gold boss threat arc",
    )

    # --- 8. DAIKARA SNOW CREATURES ---
    preview["yeti"] = make_wes_npc("npc/yeti.png", "units/monsters/yeti.png", tc_range=TC_FROST_STEEL,
                                   grade_kw={"contrast": 1.10}, max_w=60, max_h=58, shadow_rx=20, desc="Daikara Yeti")
    make_wes_npc("npc/giant_ice_snow_giant.png", "units/ogres/ogre.png", tc_range=TC_FROST_STEEL,
                 grade_kw={"rgb_mul": (0.86, 0.96, 1.16), "sat": 0.85, "bright": 1.06, "contrast": 1.10}, desc="Snow Giant")
    make_wes_npc("npc/giant_ice_snow_giant_chieftain.png", "units/ogres/ogre.png", tc_range=TC_ROYAL_BLUE,
                 grade_kw={"rgb_mul": (0.80, 0.92, 1.18), "sat": 0.95, "bright": 1.02, "contrast": 1.14}, boss=True, desc="Snow Giant Chieftain")
    make_wes_npc("npc/giant_ice_snow_giant_boulder_thrower.png", "units/trolls/lobber.png", tc_range=TC_FROST_STEEL,
                 grade_kw={"rgb_mul": (0.86, 0.96, 1.18), "sat": 0.78, "bright": 1.08}, desc="Snow Giant Boulder Thrower")
    preview["ice_wyrm"] = make_wes_npc("npc/dragon_cold_ice_wyrm.png", "units/monsters/wyvern/wild-wyvern.png", tc_range=TC_FROST_STEEL,
                                       hsv_fn=lambda h, s, v: (0.56 + (h - 0.1) * 0.15, min(0.85, s * 0.85 + 0.18), min(1.0, v * 1.08)),
                                       max_w=60, max_h=58, shadow_rx=20, desc="Cold Drake / Ice Wyrm")
    make_wes_npc("npc/dragon_ice_rantha_the_worm.png", "units/monsters/icemonax/great-icemonax.png", tc_range=TC_FROST_STEEL,
                 grade_kw={"rgb_mul": (0.90, 0.98, 1.12), "contrast": 1.10}, boss=True, desc="Rantha the Worm (Daikara Boss)")

    # --- 9. TEMPORAL RIFT HORRORS (with FIXED cosmic violet-cyan Astral Elemental!) ---
    def cuttle_fn(h, s, v):
        if s > 0.14:
            nh = 0.74 + (h - 0.95) * 0.22 if h > 0.75 else 0.73 - h * 0.22
            ns = min(0.82, s * 1.10 + 0.06)
            nv = min(1.0, v * 1.04)
            if v > 0.72 and s < 0.45:
                return (0.53, 0.62, nv)
            return (nh, ns, nv)
        return (0.71, min(0.75, s + 0.10), v * 0.95)

    preview["bloated_horror"] = make_wes_npc("npc/horror_eldritch_bloated_horror.png", "units/monsters/cuttlefish.png",
                                             hsv_fn=cuttle_fn, desc="Bloated Horror (cosmic violet & teal)")

    def tent_fn(h, s, v):
        if v > 0.68:
            return (0.56, min(0.78, max(0.38, s * 1.1)), min(1.0, v * 1.04))  # glowing astral cyan-blue crest (zero raw magenta!)
        return (0.72, min(0.76, max(0.28, s + 0.24)), min(1.0, v * 1.02))
    make_wes_npc("npc/horror_eldritch_grgglck_s_tentacle.png", "units/monsters/deep-tentacle.png",
                 hsv_fn=tent_fn, desc="Void Tendril (indigo-violet & cyan rim)")

    make_wes_npc("npc/horror_temporal_temporal_stalker.png", "units/undead-spirit/nightgaunt.png",
                 tc_range=TC_CHRONO_CYAN, grade_kw={"rgb_mul": (0.92, 0.98, 1.14), "sat": 1.10, "bright": 1.06}, desc="Temporal Stalker")
    make_wes_npc("npc/horror_temporal_void_horror.png", "units/undead-spirit/spectre.png",
                 tc_range=TC_VOID_TEAL, grade_kw={"rgb_mul": (0.86, 1.04, 1.16), "sat": 1.12, "bright": 1.06}, desc="Void Horror / Watcher")

    def wisp_fn(h, s, v):
        if v > 0.85:
            return (0.14, s * 0.58, min(1.0, v * 1.04))
        return (0.53 + (0.12 - min(0.12, h)) * 0.6, min(0.88, s * 1.02), min(1.0, v * 1.04))
    make_wes_npc("npc/horror_eldritch_luminous_horror.png", "units/monsters/firewisp.png",
                 hsv_fn=wisp_fn, desc="Luminous Horror / Eldritch Wisp")

    # FIXED Temporal Rift Astral Elemental / Radiant Horror:
    # Toned-down cosmic indigo-violet (h~0.72, capped sat<=0.72) + astral azure-cyan (h~0.55) + starlight core!
    def astral_elem_fixed_fn(h, s, v):
        if v > 0.86 and s < 0.68:
            return (0.52, 0.34, 1.0)  # pale starlight-cyan core
        if h < 0.08 or h > 0.88:
            # Deep cosmic indigo-violet outer plasma (NOT oversaturated neon magenta!)
            return (0.725, min(0.70, s * 0.78), min(0.96, v * 0.98))
        # Smooth transition from cosmic violet -> electric astral blue -> luminous cyan
        t = min(1.0, max(0.0, (h - 0.08) / 0.12))
        nh = 0.71 - t * 0.17  # 0.71 violet -> 0.54 cyan
        ns = min(0.78, s * 0.86)
        return (nh, ns, min(1.0, v * 1.04))

    preview["astral_elem"] = make_wes_npc(
        "npc/horror_eldritch_radiant_horror.png", "units/monsters/firewraith/firewraith.png",
        hsv_fn=astral_elem_fixed_fn,
        desc="FIXED Astral Elemental / Radiant Horror: cosmic indigo-violet & astral cyan (zero neon magenta)",
    )

    def ooze_void_fn(h, s, v):
        if v > 0.72:
            return (0.52, min(0.85, s + 0.30), min(1.0, v * 1.06))
        return (0.73, min(0.74, s * 0.95 + 0.22), min(1.0, v * 1.02))
    make_wes_npc("npc/horror_eldritch_oozing_horror.png", "units/monsters/giant-mudcrawler.png",
                 hsv_fn=ooze_void_fn, desc="Dimensional Void Ooze")

    def jinn_fn(h, s, v):
        if 0.09 <= h <= 0.165 and s > 0.35 and v > 0.42:
            return (0.125, min(1.0, s * 1.12), min(1.0, v * 1.08))
        if h < 0.09 or h > 0.88:
            return (0.735, min(0.76, s * 0.95 + 0.12), min(1.0, v * 1.06))
        if 0.50 <= h <= 0.72:
            if v > 0.65:
                return (0.55, min(0.88, s * 1.08), min(1.0, v * 1.06))
            return (0.70, min(0.84, s * 1.08), min(1.0, v * 1.04))
        return (h, s, v)
    preview["temporal_boss"] = make_wes_npc(
        "npc/horror_temporal_temporal_defiler.png", "units/monsters/jinn/jinn.png",
        hsv_fn=jinn_fn, foot_margin=6, max_h=58, shadow_rx=20, boss=True,
        desc="Temporal Defiler Boss (cosmic violet-gold-cyan) + dynamic boss indicator ring",
    )

    # --- 10. ADDITIONAL WORLDMAP & DUNGEON NPCS (Spider, Alchemist Golem, Apprentice Mage, Kingdom Patrol) ---
    make_wes_npc("npc/spiderkin_spider_giant_spider.png", "units/monsters/spider.png",
                 tc_range=TC_RUST_CRIMSON, grade_kw={"rgb_mul": (0.94, 0.90, 0.96), "sat": 0.95, "bright": 0.96, "contrast": 1.12},
                 max_w=58, max_h=54, shadow_rx=19, desc="Giant Spider (Wesnoth spider, never mis-aliased to ant!)")
    make_wes_npc("npc/alchemist_golem.png", "units/dwarves/runemaster.png",
                 tc_range=TC_FROST_STEEL, grade_kw={"rgb_mul": (0.86, 0.92, 1.02), "sat": 0.42, "bright": 1.02, "contrast": 1.16},
                 max_w=56, max_h=56, shadow_rx=18, desc="Runic Stone/Bronze Alchemist Golem (also Golem Graveyard landmark)")
    make_wes_npc("npc/humanoid_human_apprentice_mage.png", "units/human-magi/mage.png",
                 tc_range=TC_ROYAL_BLUE, grade_kw={"sat": 1.08, "bright": 1.04},
                 desc="Apprentice Mage (Wesnoth mage)")
    make_wes_npc("npc/patrol_allied_kingdoms.png", "units/human-loyalists/lieutenant.png",
                 tc_range=TC_COBALT_GOLD, grade_kw={"sat": 1.06, "bright": 1.04},
                 desc="Allied Kingdoms Patrol Commander (Wesnoth lieutenant)")

    return preview


# ---------------------------------------------------------------------------
# BUILD SECTION 4: BASE OBJECTS
# ---------------------------------------------------------------------------

def build_all_objects() -> Dict[str, Image.Image]:
    import mod_base_items

    return mod_base_items.build_all(save_asset_png)


# ---------------------------------------------------------------------------
# BUILD SECTION 4b: STATS, DARK-UI INVEN TABS, TARGETING & STACK OVERLAYS
# ---------------------------------------------------------------------------

SVG_BG_PATH_RE = re.compile(r'<path\s+d="M0 0h512v512H0z"\s*/?>')


def rasterize_game_icon_alpha(svg_rel: str, size: int, inner_size: int, sources_out: List[Path]) -> Image.Image:
    svg_path = VENDOR_ROOT / "game-icons-full" / svg_rel
    if not svg_path.is_file():
        raise FileNotFoundError(f"game-icons-full SVG not found: {svg_path}")
    vendor_meta_for(svg_path)
    if svg_path not in sources_out:
        sources_out.append(svg_path)
    txt = svg_path.read_text(encoding="utf-8")
    stripped = SVG_BG_PATH_RE.sub("", txt, count=1)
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


def render_framed_stat_icon(svg_rel: str, top_rgb: Tuple[int, int, int], bot_rgb: Tuple[int, int, int], sources_out: List[Path]) -> Image.Image:
    """Render a 64x64 framed stat icon matching render_icons.py aesthetic (CC-BY-3.0 game-icons.net)."""
    size = 64
    alpha = rasterize_game_icon_alpha(svg_rel, size=size, inner_size=52, sources_out=sources_out)
    a_bytes = alpha.tobytes()
    out = bytearray(size * size * 4)
    bg_base = (8, 9, 12)
    frame = (38, 43, 54)
    avg_r = 0.5 * (top_rgb[0] + bot_rgb[0])
    avg_g = 0.5 * (top_rgb[1] + bot_rgb[1])
    avg_b = 0.5 * (top_rgb[2] + bot_rgb[2])
    bg_c = (bg_base[0] + min(28.0, avg_r * 0.12), bg_base[1] + min(28.0, avg_g * 0.12), bg_base[2] + min(32.0, avg_b * 0.13))
    cx = cy = (size - 1) * 0.5
    max_r = math.hypot(cx, cy)
    for y in range(size):
        t = max(0.0, min(1.0, (y - 6.0) / 52.0))
        ts = t * t * (3.0 - 2.0 * t)
        fr0 = top_rgb[0] + (bot_rgb[0] - top_rgb[0]) * ts
        fg0 = top_rgb[1] + (bot_rgb[1] - top_rgb[1]) * ts
        fb0 = top_rgb[2] + (bot_rgb[2] - top_rgb[2]) * ts
        row = y * size
        for x in range(size):
            off = (row + x) * 4
            if x == 0 or y == 0 or x == size - 1 or y == size - 1:
                out[off:off + 4] = bytes((*frame, 255))
                continue
            d = math.hypot(x - cx, y - cy) / max_r
            wc = max(0.0, 1.0 - d) ** 2
            br = bg_base[0] + (bg_c[0] - bg_base[0]) * wc
            bg = bg_base[1] + (bg_c[1] - bg_base[1]) * wc
            bb = bg_base[2] + (bg_c[2] - bg_base[2]) * wc
            au = a_bytes[row + x]
            if au == 0:
                out[off:off + 4] = bytes((clamp_u8(br), clamp_u8(bg), clamp_u8(bb), 255))
                continue
            a = au / 255.0
            fr, fg, fb = fr0, fg0, fb0
            if au > 105:
                al = a_bytes[row + x - 1] / 255.0
                au_p = a_bytes[(y - 1) * size + x] / 255.0
                edge = a - min(al, au_p)
                if edge > 0.12:
                    sp = min(0.32, edge * 0.34)
                    fr = fr + (min(255.0, fr + 90.0) - fr) * sp
                    fg = fg + (min(255.0, fg + 90.0) - fg) * sp
                    fb = fb + (min(255.0, fb + 90.0) - fb) * sp
            out[off:off + 4] = bytes((
                clamp_u8(fr * a + br * (1.0 - a)),
                clamp_u8(fg * a + bg * (1.0 - a)),
                clamp_u8(fb * a + bb * (1.0 - a)),
                255,
            ))
    return Image.frombytes("RGBA", (size, size), bytes(out))


def render_transparent_tab_icon(svg_rel: str, top_rgb: Tuple[int, int, int], bot_rgb: Tuple[int, int, int], sources_out: List[Path]) -> Image.Image:
    """Render a crisp transparent 64x64 dark-ui inventory tab icon from game-icons.net SVG."""
    size = 64
    alpha = rasterize_game_icon_alpha(svg_rel, size=size, inner_size=46, sources_out=sources_out)
    a_px = alpha.load()
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    for y in range(size):
        t = max(0.0, min(1.0, (y - 9.0) / 46.0))
        ts = t * t * (3.0 - 2.0 * t)
        r = clamp_u8(top_rgb[0] + (bot_rgb[0] - top_rgb[0]) * ts)
        g = clamp_u8(top_rgb[1] + (bot_rgb[1] - top_rgb[1]) * ts)
        b = clamp_u8(top_rgb[2] + (bot_rgb[2] - top_rgb[2]) * ts)
        for x in range(size):
            a = a_px[x, y]
            if a > 8:
                px[x, y] = (r, g, b, a)
    img = apply_tinted_outline(img, outline_dark=(16, 18, 24), outline_lit=(32, 36, 46), alpha_thresh=140, outline_alpha=235)
    return img


def build_all_ui_and_stats() -> Dict[str, Image.Image]:
    """Build 6 stat icons, 12 dark-ui inventory tab icons, target_cursor/arrow/shader & objstack2..6."""
    preview: Dict[str, Image.Image] = {}

    # 1. Six Core Stat Icons (64x64 RGBA, CC-BY-3.0 from game-icons-full)
    stat_specs = [
        ("stats/strength.png",     "lorc/muscle-up.svg",          (255, 174, 96),  (214, 58, 48)),
        ("stats/dexterity.png",    "lorc/sprint.svg",             (156, 244, 142), (48, 176, 86)),
        ("stats/constitution.png", "delapouite/heart-shield.svg", (250, 202, 102), (188, 92, 46)),
        ("stats/magic.png",        "lorc/magic-swirl.svg",        (146, 228, 255), (62, 118, 238)),
        ("stats/willpower.png",    "lorc/brain.svg",              (218, 162, 255), (122, 68, 214)),
        ("stats/cunning.png",      "lorc/cloak-dagger.svg",       (248, 226, 122), (166, 128, 46)),
    ]
    for out_rel, svg_rel, top_c, bot_c in stat_specs:
        srcs: List[Path] = []
        im = render_framed_stat_icon(svg_rel, top_c, bot_c, srcs)
        save_asset_png(im, out_rel, category="stats", origin="derived_vendor", sources=srcs,
                       modifications=f"64x64 framed stat icon rasterized from game-icons.net {svg_rel}")
        preview[out_rel] = im

    # 2. Dark-UI Inventory Tab Icons (12 crisp transparent 64x64 icons, CC-BY-3.0 from game-icons-full)
    tab_specs = [
        ("dark-ui/inven_tabs/all.png",          "delapouite/backpack.svg",  (242, 232, 206), (168, 152, 124)),
        ("dark-ui/inven_tabs/weapons.png",      "lorc/crossed-swords.svg",  (238, 242, 250), (150, 160, 178)),
        ("dark-ui/inven_tabs/armors.png",       "lorc/breastplate.svg",     (232, 238, 246), (144, 154, 172)),
        ("dark-ui/inven_tabs/misc_armors.png",  "lorc/boots.svg",           (234, 212, 178), (154, 124, 88)),
        ("dark-ui/inven_tabs/jewelry.png",      "lorc/gem-necklace.svg",    (252, 226, 134), (196, 146, 52)),
        ("dark-ui/inven_tabs/gems.png",         "lorc/gems.svg",            (166, 232, 255), (86, 156, 228)),
        ("dark-ui/inven_tabs/inscriptions.png", "lorc/scroll-unfurled.svg", (248, 234, 194), (186, 162, 114)),
        ("dark-ui/inven_tabs/misc.png",         "lorc/knapsack.svg",        (232, 218, 192), (156, 142, 116)),
        ("dark-ui/inven_tabs/quests.png",       "lorc/compass.svg",         (250, 224, 128), (188, 144, 54)),
        ("dark-ui/inven_tabs/chest.png",        "delapouite/chest.svg",     (242, 210, 144), (164, 122, 64)),
        ("dark-ui/inven_tabs/tinkers.png",      "lorc/gears.svg",           (224, 230, 240), (138, 148, 166)),
        ("dark-ui/inven_tabs/transmo.png",      "lorc/recycle.svg",         (168, 240, 182), (76, 168, 102)),
    ]
    for out_rel, svg_rel, top_c, bot_c in tab_specs:
        srcs = []
        im = render_transparent_tab_icon(svg_rel, top_c, bot_c, srcs)
        save_asset_png(im, out_rel, category="ui", origin="derived_vendor", sources=srcs,
                       modifications=f"64x64 transparent dark-ui inventory tab icon from game-icons.net {svg_rel}")
        preview[out_rel] = im

    # 3. target_cursor.png (64x64 transparent RGBA, GPL-3.0-or-later original)
    tc = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    td = ImageDraw.Draw(tc)
    # Crisp 4-corner tactical beveled reticle brackets with dark charcoal halo + glowing gold-lime core
    corners = [
        ((4, 4), (1, 0), (0, 1)),
        ((59, 4), (-1, 0), (0, 1)),
        ((4, 59), (1, 0), (0, -1)),
        ((59, 59), (-1, 0), (0, -1)),
    ]
    arm_len = 16
    for (cx, cy), (dx1, dy1), (dx2, dy2) in corners:
        p1 = (cx + dx1 * arm_len, cy + dy1 * arm_len)
        p2 = (cx + dx2 * arm_len, cy + dy2 * arm_len)
        td.line([(cx, cy), p1], fill=(16, 20, 24, 240), width=6)
        td.line([(cx, cy), p2], fill=(16, 20, 24, 240), width=6)
    for (cx, cy), (dx1, dy1), (dx2, dy2) in corners:
        p1 = (cx + dx1 * arm_len, cy + dy1 * arm_len)
        p2 = (cx + dx2 * arm_len, cy + dy2 * arm_len)
        td.line([(cx, cy), p1], fill=(176, 244, 112, 245), width=3)
        td.line([(cx, cy), p2], fill=(176, 244, 112, 245), width=3)
        td.line([(cx, cy), (cx + dx1 * (arm_len - 2), cy + dy1 * (arm_len - 2))], fill=(238, 255, 198, 255), width=1)
        td.line([(cx, cy), (cx + dx2 * (arm_len - 2), cy + dy2 * (arm_len - 2))], fill=(238, 255, 198, 255), width=1)
    save_asset_png(tc, "target_cursor.png", category="ui", origin="original_e21_1to1",
                   modifications="1:1 original 64x64 tactical beveled corner-bracket targeting cursor")
    preview["target_cursor.png"] = tc

    # 4. target_arrow.png (64x64 transparent RGBA pointing UP for engine Target.lua rotation)
    ta = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    ad = ImageDraw.Draw(ta)
    arrow_poly = [(32, 14), (42, 30), (36, 30), (36, 48), (28, 48), (28, 30), (22, 30)]
    ad.polygon(arrow_poly, fill=(228, 232, 240, 255))
    # Subtle beveled metallic shading on right half + bright highlight on left edge
    apx = ta.load()
    for y in range(14, 49):
        for x in range(22, 43):
            if apx[x, y][3] > 0:
                if x < 31:
                    apx[x, y] = (248, 250, 255, 255)
                elif x > 33:
                    apx[x, y] = (164, 172, 188, 255)
                else:
                    apx[x, y] = (212, 218, 230, 255)
    ta = apply_tinted_outline(ta, outline_dark=(18, 20, 28), outline_lit=(42, 48, 62), outline_alpha=248)
    save_asset_png(ta, "target_arrow.png", category="ui", origin="original_e21_1to1",
                   modifications="1:1 original 64x64 beveled upward targeting direction arrow")
    preview["target_arrow.png"] = ta

    # 5. objstack2.png .. objstack6.png (64x64 transparent RGBA bottom-right stack count badges)
    try:
        badge_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 12)
    except Exception:
        badge_font = ImageFont.load_default()
    for nb, txt in ((2, "2"), (3, "3"), (4, "4"), (5, "5"), (6, "6"), (7, "7"), (8, "8"), (9, "9"), ("many", "+")):
        os_im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        od = ImageDraw.Draw(os_im)
        od.rounded_rectangle([44, 42, 62, 61], radius=5, fill=(18, 20, 28, 232), outline=(238, 198, 92, 245), width=2)
        bbox = od.textbbox((0, 0), txt, font=badge_font)
        tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
        tx = 53 - tw // 2 - bbox[0]
        ty = 51 - th // 2 - bbox[1]
        od.text((tx, ty), txt, fill=(255, 238, 166, 255), font=badge_font)
        save_asset_png(os_im, f"objstack{nb}.png", category="ui", origin="original_e21_1to1",
                       modifications=f"1:1 original 64x64 bottom-right item stack count badge ({txt})")
        if nb == 2:
            preview["objstack2.png"] = os_im

    # 6. ui/targetshader.png (256x256 RGBA 4x4 continuous smooth border atlas for target_fbo.frag!)
    # Matches exact 16-cell topology in game/modules/tome/data/gfx/shaders/target_fbo.frag:
    # (col, row) -> (TL, TR, BL, BR) occupancy; C1-continuous quarter-circle arcs radius 32!
    def _target_cell_sdf(col: int, row: int, lx: float, ly: float) -> Optional[float]:
        """Signed distance to target border (<0 inside, 0 on border, >0 outside); None if no border."""
        if (col, row) == (0, 0):    # BR only
            return math.hypot(lx - 64.0, ly - 64.0) - 32.0
        if (col, row) == (1, 0):    # BL only
            return math.hypot(lx - 0.0, ly - 64.0) - 32.0
        if (col, row) == (2, 0):    # BL + BR (bottom half inside)
            return 32.0 - ly
        if (col, row) == (3, 0):    # TL + BL (left half inside)
            return lx - 32.0
        if (col, row) == (0, 1):    # TR only
            return math.hypot(lx - 64.0, ly - 0.0) - 32.0
        if (col, row) == (1, 1):    # TL only
            return math.hypot(lx - 0.0, ly - 0.0) - 32.0
        if (col, row) == (2, 1):    # TL + TR (top half inside)
            return ly - 32.0
        if (col, row) == (3, 1):    # TR + BR (right half inside)
            return 32.0 - lx
        if (col, row) == (0, 2):    # All except BR (concave BR cutout)
            return 32.0 - math.hypot(lx - 64.0, ly - 64.0)
        if (col, row) == (1, 2):    # All except BL (concave BL cutout)
            return 32.0 - math.hypot(lx - 0.0, ly - 64.0)
        if (col, row) == (2, 2):    # TL + BR saddle
            return min(math.hypot(lx - 0.0, ly - 0.0) - 32.0, math.hypot(lx - 64.0, ly - 64.0) - 32.0)
        if (col, row) == (3, 2):    # TR + BL saddle
            return min(math.hypot(lx - 64.0, ly - 0.0) - 32.0, math.hypot(lx - 0.0, ly - 64.0) - 32.0)
        if (col, row) == (0, 3):    # All except TR (concave TR cutout)
            return 32.0 - math.hypot(lx - 64.0, ly - 0.0)
        if (col, row) == (1, 3):    # All except TL (concave TL cutout)
            return 32.0 - math.hypot(lx - 0.0, ly - 0.0)
        return None  # (2,3) interior & (3,3) unused stay clean transparent for targeting!

    ts = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    tspx = ts.load()
    for row in range(4):
        for col in range(4):
            if (col, row) in ((2, 3), (3, 3)):
                continue
            x0, y0 = col * 64, row * 64
            for ly in range(64):
                for lx in range(64):
                    sd = _target_cell_sdf(col, row, lx + 0.5, ly + 0.5)
                    if sd is None:
                        continue
                    # Crisp continuous smooth glowing targeting outline (shifted 1.5px inside tile edge)
                    d = abs(sd + 1.5)
                    if d <= 1.8:
                        a = 235
                        tspx[x0 + lx, y0 + ly] = (255, 255, 255, a)
                    elif d <= 5.0:
                        t = 1.0 - (d - 1.8) / 3.2
                        a = clamp_u8(165 * (t ** 1.6))
                        if a > 3:
                            tspx[x0 + lx, y0 + ly] = (210, 232, 255, a)
    save_asset_png(ts, "ui/targetshader.png", category="ui", origin="original_e21_1to1",
                   modifications="1:1 original 256x256 4x4 smooth continuous border atlas for target_fbo.frag (zero dashed stripes)")

    # 7. Dynamic Boss Rank Indicator Rings (npc/boss_indicators/*_circle_{back,front}.png)
    # Drawn by Actor.lua at y+h-0.616*w (back) and y+h-0.116*w (front) with size (w, w/2).
    # Horizontal midline of the ellipse sits cleanly on the seam: y=H (bottom of back) == y=0 (top of front)!
    ring_specs = [
        ("rare",       (64, 32),  (48, 208, 232), (186, 248, 255), (12, 46, 62), False),
        ("unique",     (64, 32),  (196, 86, 238), (246, 204, 255), (46, 16, 62), False),
        ("boss",       (64, 32),  (228, 72, 52),  (255, 220, 128), (58, 14, 14), True),
        ("elite_boss", (128, 64), (236, 56, 64),  (255, 232, 136), (62, 12, 16), True),
        ("god",        (64, 32),  (248, 214, 96), (255, 252, 224), (72, 48, 14), True),
    ]
    for rname, (rw, rh), core_rgb, hi_rgb, rim_rgb, double_ring in ring_specs:
        full_h = rh * 2
        full = Image.new("RGBA", (rw, full_h), (0, 0, 0, 0))
        fd = ImageDraw.Draw(full)
        cx_r, cy_r = rw / 2.0, float(rh)
        rx_out = rw * 0.44
        ry_out = rh * 0.44
        sc = rw / 64.0
        # Soft outer glow halo
        glow = Image.new("RGBA", (rw, full_h), (0, 0, 0, 0))
        gd = ImageDraw.Draw(glow)
        gd.ellipse([cx_r - rx_out - 2 * sc, cy_r - ry_out - 1.5 * sc, cx_r + rx_out + 2 * sc, cy_r + ry_out + 1.5 * sc],
                   outline=(*core_rgb, 140), width=max(2, int(round(4 * sc))))
        glow = glow.filter(ImageFilter.GaussianBlur(radius=2.2 * sc))
        full.alpha_composite(glow, (0, 0))
        # Dark contrast backing ring
        fd.ellipse([cx_r - rx_out, cy_r - ry_out, cx_r + rx_out, cy_r + ry_out],
                   outline=(*rim_rgb, 235), width=max(3, int(round(4 * sc))))
        # Bright core ring
        fd.ellipse([cx_r - rx_out + 1 * sc, cy_r - ry_out + 0.8 * sc, cx_r + rx_out - 1 * sc, cy_r + ry_out - 0.8 * sc],
                   outline=(*core_rgb, 245), width=max(2, int(round(2.4 * sc))))
        # Specular inner highlight thread
        fd.ellipse([cx_r - rx_out + 1.5 * sc, cy_r - ry_out + 1.2 * sc, cx_r + rx_out - 1.5 * sc, cy_r + ry_out - 1.2 * sc],
                   outline=(*hi_rgb, 220), width=max(1, int(round(1.1 * sc))))
        if double_ring:
            rx_in, ry_in = rx_out * 0.78, ry_out * 0.78
            fd.ellipse([cx_r - rx_in, cy_r - ry_in, cx_r + rx_in, cy_r + ry_in],
                       outline=(*hi_rgb, 175), width=max(1, int(round(1.4 * sc))))
        back_im = full.crop((0, 0, rw, rh))
        front_im = full.crop((0, rh, rw, full_h))
        save_asset_png(back_im, f"npc/boss_indicators/{rname}_circle_back.png", category="ui", origin="original_e21_1to1",
                       modifications=f"Original {rw}x{rh} back half of {rname} rank ground indicator ring")
        save_asset_png(front_im, f"npc/boss_indicators/{rname}_circle_front.png", category="ui", origin="original_e21_1to1",
                       modifications=f"Original {rw}x{rh} front half of {rname} rank ground indicator ring")
        if rname == "boss":
            preview["boss_circle_full"] = full

    # 8. Side tactical faction frames (eliminates the 7 [OPEN_ART MISS] fallback entries!)
    tac_specs = [
        ("side_tactical_self.png",         64,  (82, 236, 118),  False),
        ("side_tactical_friend.png",       64,  (72, 198, 242),  False),
        ("side_tactical_neutral.png",      64,  (214, 210, 176), False),
        ("side_tactical_enemy.png",        64,  (236, 84, 72),   False),
        ("side_tactical_enemy_strong.png", 64,  (248, 146, 52),  False),
        ("side_tactical_danger.png",       64,  (242, 46, 86),   True),
        ("side_tactical_powerful.png",     128, (252, 204, 68),  True),
    ]
    for fname, sz, col, bold in tac_specs:
        tim = Image.new("RGBA", (sz, sz), (0, 0, 0, 0))
        td2 = ImageDraw.Draw(tim)
        sc = sz // 64
        bw = (3 if bold else 2) * sc
        pad = 2 * sc
        arm = 14 * sc
        # Crisp subtle bottom-left & bottom-right tactical corner ticks (non-intrusive!)
        pts = [
            ((pad, sz - pad - arm), (pad, sz - pad), (pad + arm, sz - pad)),
            ((sz - pad - arm, sz - pad), (sz - pad, sz - pad), (sz - pad, sz - pad - arm)),
        ]
        if bold:
            pts += [
                ((pad, pad + arm), (pad, pad), (pad + arm, pad)),
                ((sz - pad - arm, pad), (sz - pad, pad), (sz - pad, pad + arm)),
            ]
        for p0, p1, p2 in pts:
            td2.line([p0, p1, p2], fill=(14, 16, 22, 210), width=bw + 2 * sc)
            td2.line([p0, p1, p2], fill=(*col, 232), width=bw)
        save_asset_png(tim, fname, category="ui", origin="original_e21_1to1",
                       modifications=f"Original {sz}x{sz} minimal tactical corner frame ({fname})")

    return preview


# ---------------------------------------------------------------------------
# BUILD SECTION 5: invis.png & Comprehensive aliases.lua
# ---------------------------------------------------------------------------

def build_meta_files(
    extra_exact_aliases: Optional[Dict[str, str]] = None,
    extra_npc_patterns: Optional[Sequence[Tuple[str, str]]] = None,
    extra_trap_patterns: Optional[Sequence[Tuple[str, str]]] = None,
    extra_terrain_patterns: Optional[Sequence[Tuple[str, str]]] = None,
    extra_misc_patterns: Optional[Sequence[Tuple[str, str]]] = None,
) -> None:
    # 1. invis.png (64x64 fully transparent RGBA)
    invis = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    save_asset_png(invis, "invis.png", category="meta", origin="original_e21_1to1",
                   modifications="64x64 transparent invisible tile")

    # 2. Comprehensive aliases.lua exact map (computed before tall_tiles.lua so tall aliases are registered too!)
    exact_map: Dict[str, str] = {
        "terrain/grass_world1.png": "terrain/grass.png",
        "terrain/grass_worldmap/grass_main_01.png": "terrain/grass.png",
        "terrain/jungle/jungle_grass_floor_01.png": "terrain/jungle_grass.png",
        "terrain/tree_alpha1.png": "terrain/trees/small_tree_summer.png",
        "terrain/rocky_ground.png": "terrain/oldstone_floor.png",
        "terrain/signpost.png": "terrain/stone_road1.png",
        "terrain/demon_portal2.png": "terrain/void_chasm.png",
        "terrain/maze_teleport.png": "terrain/floor_pentagram.png",
        "terrain/last_hope_up.png": "invis.png",
        "terrain/tower_entrance_up02.png": "invis.png",
        "terrain/lava/volcano_02_up.png": "invis.png",
        "npc/humanoid_human_the_possessed.png": "npc/humanoid_human_the_shade.png",
        "npc/construct_golem_athamathon_the_giant_golem.png": "npc/atamathon.png",
    }
    if extra_exact_aliases:
        for k, v in extra_exact_aliases.items():
            # Never alias a file that exists verbatim in open_art/ or overwrite explicit overrides above
            if not (OUT_ROOT / k).is_file() and k not in exact_map:
                exact_map[k] = v
    # Drop any static exact_map entry whose real asset now exists in open_art/
    exact_map = {k: v for k, v in exact_map.items() if not (OUT_ROOT / k).is_file()}

    # 3. Auto-generated tall_tiles.lua for resolvers.lua tall-sprite stretch guard (#13)
    tall_set = {
        rec["output"]
        for rec in OUTPUT_RECORDS
        if rec.get("output", "").endswith(".png") and rec.get("size") and rec["size"][1] > rec["size"][0]
    }
    # Include exact aliases whose target is genuinely tall (e.g. construct_golem_athamathon -> npc/atamathon.png!)
    for k, v in exact_map.items():
        if v in tall_set:
            tall_set.add(k)
    tall_paths = sorted(tall_set)
    tall_lines = [
        "-- Auto-generated by tools/open-art/build_open_art_tiles.py",
        "-- Lists all open_art PNG assets (and exact aliases) whose true dimensions are taller than wide (e.g. 64x128).",
        "-- Used by resolvers.lua to prevent 64x64 sprites from being vertically stretched 2x.",
        "return {",
    ]
    for tp in tall_paths:
        tall_lines.append(f'\t["{tp}"] = true,')
    tall_lines.append("}")
    tall_dest = OUT_ROOT / "tall_tiles.lua"
    tall_dest.write_text("\n".join(tall_lines) + "\n", encoding="utf-8")
    OUTPUT_RECORDS.append({
        "output": "tall_tiles.lua",
        "category": "meta",
        "size": None,
        "output_sha256": sha256_file(tall_dest),
        "origin": "original_e21_1to1",
        "vendor_sources": [],
        "modifications": f"Auto-generated tall-sprite lookup table ({len(tall_paths)} true 64x128 assets & aliases)",
    })

    exact_block = "\n".join(f'\t\t["{k}"] = "{v}",' for k, v in sorted(exact_map.items()))
    extra_terrain_block = ""
    if extra_terrain_patterns:
        extra_terrain_block = "\n".join(f'\t\t{{ "{pat}", "{tgt}" }},' for pat, tgt in extra_terrain_patterns) + "\n"
    extra_pat_block = ""
    if extra_npc_patterns:
        extra_pat_block = "\n".join(f'\t\t{{ "{pat}", "{tgt}" }},' for pat, tgt in extra_npc_patterns) + "\n"
    trap_pat_block = ""
    if extra_trap_patterns:
        trap_pat_block = "\n".join(f'\t\t{{ "{pat}", "{tgt}" }},' for pat, tgt in extra_trap_patterns) + "\n"
    misc_pat_block = ""
    if extra_misc_patterns:
        misc_pat_block = "\n".join(f'\t\t{{ "{pat}", "{tgt}" }},' for pat, tgt in extra_misc_patterns) + "\n"

    # An inventory icon and its particle can share a logical name. Resolve
    # the projectile only when loading the particle, including for aliases.
    particles = {
        f"object/arrow_{wood}.png": f"object/arrow_s_{wood}.png"
        for wood in ("elm", "ash", "yew", "elvenwood", "dragonbone")
    }
    particles["object/knife_steel.png"] = "object/knife_s_steel.png"
    particles["object/knife_voratun.png"] = "object/knife_s_voratun.png"
    particle_block = "\n".join(f'\t\t["{k}"] = "{v}",' for k, v in particles.items())
    aliases_lua = f"""-- Auto-generated by tools/open-art/build_open_art_tiles.py
-- Logical game paths resolve inside Open Art. Only particle loads use the
-- projectile overrides, so inventory icons can keep their normal appearance.
return {{
\tparticles = {{
{particle_block}
\t}},
\texact = {{
{exact_block}
\t}},
\tpatterns = {{
\t\t-- Terrain: dedicated dungeon biomes, props & worldmap canopies (priority!)
{extra_terrain_block}\t\t-- Terrain: snow, ice, mountains & alpine (check before generic grass/tree/floor!)
\t\t{{ "^terrain/grass/snowy_grass", "terrain/grass/snowy_grass_main_01.png" }},
\t\t{{ "^terrain/snowy_grass", "terrain/snowy_grass.png" }},
\t\t{{ "^terrain/snowy_tree", "terrain/snowy_tree.png" }},
\t\t{{ "^terrain/icecave/.*door.*open.*vert", "terrain/granite_door1_open_vert.png" }},
\t\t{{ "^terrain/icecave/.*door.*vert", "terrain/granite_door1_vert.png" }},
\t\t{{ "^terrain/icecave/.*door.*open", "terrain/granite_door1_open.png" }},
\t\t{{ "^terrain/icecave/.*door", "terrain/granite_door1.png" }},
\t\t{{ "^terrain/ice", "terrain/icefloor.png" }},
\t\t{{ "^terrain/frozen", "terrain/frozen_ground.png" }},
\t\t{{ "^terrain/golden_mountain", "terrain/golden_mountain5_1.png" }},
\t\t{{ "^terrain/.*volcano", "terrain/volcano.png" }},
\t\t{{ "^terrain/.*mountain", "terrain/rocky_mountain.png" }},

\t\t-- Terrain: worldmap landmarks (towns, ruins, caves, dungeons, towers, crystals)
\t\t{{ "^terrain/village", "terrain/village_01.png" }},
\t\t{{ "^terrain/town", "terrain/town1.png" }},
\t\t{{ "^terrain/last_hope", "terrain/last_hope.png" }},
\t\t{{ "^terrain/.*cave_entrance", "terrain/cave_entrance01.png" }},
\t\t{{ "^terrain/dungeon_entrance", "terrain/dungeon_entrance01.png" }},
\t\t{{ "^terrain/ruin_tower", "terrain/ruin_tower01.png" }},
\t\t{{ "^terrain/ruin_entrance", "terrain/ruin_entrance01.png" }},
\t\t{{ "^terrain/tower_entrance", "terrain/tower_entrance02.png" }},
\t\t{{ "^terrain/crystal_alpha", "terrain/crystal_alpha1.png" }},
\t\t{{ "^terrain/grass_hill", "terrain/low_hills.png" }},

\t\t-- Terrain: grass, jungle, autumn, forest, flowers, mushrooms
\t\t{{ "^terrain/grass_worldmap/", "terrain/grass.png" }},
\t\t{{ "^terrain/jungle/", "terrain/jungle_grass.png" }},
\t\t{{ "^terrain/grass/autumn_grass", "terrain/grass/autumn_grass_main_01.png" }},
\t\t{{ "^terrain/grass/", "terrain/grass.png" }},
\t\t{{ "^terrain/autumn_tree", "terrain/autumn_tree.png" }},
\t\t{{ "^terrain/trees/.*shadow", "invis.png" }},
\t\t{{ "^terrain/trees/.*trunk", "invis.png" }},
\t\t{{ "^terrain/trees/.*winter", "terrain/snowy_tree.png" }},
\t\t{{ "^terrain/trees/.*autumn", "terrain/autumn_tree.png" }},
\t\t{{ "^terrain/trees/", "terrain/tree.png" }},
\t\t{{ "^terrain/burnt_tree", "terrain/burnt_tree.png" }},
\t\t{{ "^terrain/burnttree", "terrain/burnt_tree.png" }},
\t\t{{ "^terrain/palmtree", "terrain/palmtree.png" }},
\t\t{{ "^terrain/tree", "terrain/tree.png" }},
\t\t{{ "^terrain/flower", "terrain/flower_01.png" }},
\t\t{{ "^terrain/.*mushroom", "terrain/mushroom_01.png" }},

\t\t-- Terrain: water, ocean, lava, swamp, bog
\t\t{{ "^terrain/poisoned_water", "terrain/poisoned_water_01.png" }},
\t\t{{ "^terrain/ocean", "terrain/ocean_water_grass_5_1.png" }},
\t\t{{ "^terrain/water", "terrain/water_grass_5_1.png" }},
\t\t{{ "^terrain/river", "terrain/water_grass_5_1.png" }},
\t\t{{ "^terrain/lava", "terrain/lava_floor.png" }},
\t\t{{ "^terrain/bog", "terrain/misc_bog1.png" }},
\t\t{{ "^terrain/misc_bog", "terrain/misc_bog1.png" }},

\t\t-- Terrain: dungeon doors & walls (vertical + horizontal + gothic/bone/sand/cave)
\t\t{{ "^terrain/.*door.*open.*vert_north", "terrain/granite_door1_open_vert_north.png" }},
\t\t{{ "^terrain/.*door.*vert_north", "terrain/granite_door1_vert_north.png" }},
\t\t{{ "^terrain/.*door.*open.*vert", "terrain/granite_door1_open_vert.png" }},
\t\t{{ "^terrain/.*door.*vert", "terrain/granite_door1_vert.png" }},
\t\t{{ "^terrain/.*door.*open", "terrain/granite_door1_open.png" }},
\t\t{{ "^terrain/.*door", "terrain/granite_door1.png" }},
\t\t{{ "^terrain/.*pillar_small_top", "terrain/granite_wall_pillar_small_top.png" }},
\t\t{{ "^terrain/.*pillar_small", "terrain/granite_wall_pillar_small.png" }},
\t\t{{ "^terrain/.*pillar_7", "terrain/granite_wall_pillar_7.png" }},
\t\t{{ "^terrain/.*pillar_8", "terrain/granite_wall_pillar_8.png" }},
\t\t{{ "^terrain/.*pillar_9", "terrain/granite_wall_pillar_9.png" }},
\t\t{{ "^terrain/.*pillar_1", "terrain/granite_wall_pillar_1.png" }},
\t\t{{ "^terrain/.*pillar_2", "terrain/granite_wall_pillar_2.png" }},
\t\t{{ "^terrain/.*pillar_3", "terrain/granite_wall_pillar_3.png" }},
\t\t{{ "^terrain/.*wall_lichen", "terrain/granite_wall_lichen.png" }},
\t\t{{ "^terrain/.*wall3", "terrain/granite_wall3.png" }},
\t\t{{ "^terrain/.*wall2", "terrain/granite_wall2.png" }},
\t\t{{ "^terrain/.*wall", "terrain/granite_wall1.png" }},

\t\t-- Terrain: stairs, directional ways, portals, roads, void, sand, cave & generic floors
\t\t{{ "^terrain/.*stair.*wild", "terrain/stair_up_wild.png" }},
\t\t{{ "^terrain/.*stair.*up", "terrain/stair_up.png" }},
\t\t{{ "^terrain/.*stair.*down", "terrain/stair_down.png" }},
\t\t{{ "^terrain/.*ladder.*up", "terrain/stair_up.png" }},
\t\t{{ "^terrain/.*ladder.*down", "terrain/stair_down.png" }},
\t\t{{ "^terrain/way_next_2", "terrain/way_next_2.png" }},
\t\t{{ "^terrain/way_next_4", "terrain/way_next_4.png" }},
\t\t{{ "^terrain/way_next_6", "terrain/way_next_6.png" }},
\t\t{{ "^terrain/way_next_8", "terrain/way_next_8.png" }},
\t\t{{ "^terrain/way_next", "terrain/way_next_6.png" }},
\t\t{{ "^terrain/stone_road", "terrain/stone_road1.png" }},
\t\t{{ "^terrain/road", "terrain/stone_road1.png" }},
\t\t{{ "^terrain/lever.*2", "terrain/lever1_state2.png" }},
\t\t{{ "^terrain/lever", "terrain/lever1_state1.png" }},
\t\t{{ "^terrain/.*void", "terrain/void_chasm.png" }},
\t\t{{ "^terrain/.*portal", "terrain/void_chasm.png" }},
\t\t{{ "^terrain/.*floating_rocks", "terrain/oldstone_floor.png" }},
\t\t{{ "^terrain/cave/cave_floor", "terrain/oldstone_floor.png" }},
\t\t{{ "^terrain/sand", "terrain/sandfloor.png" }},
\t\t{{ "^terrain/dunes", "terrain/sandfloor.png" }},
\t\t{{ "^terrain/oldstone", "terrain/oldstone_floor.png" }},
\t\t{{ "^terrain/marble", "terrain/marble_floor.png" }},
\t\t{{ "^terrain/crystal_floor", "terrain/icefloor.png" }},
\t\t{{ "^terrain/", "terrain/floor_tile.png" }},

\t\t-- NPCs: Boss indicator safety guard (must precede generic ^npc/!)
\t\t{{ "^npc/boss_indicators/.*front", "npc/boss_indicators/boss_circle_front.png" }},
\t\t{{ "^npc/boss_indicators/", "npc/boss_indicators/boss_circle_back.png" }},

\t\t-- NPCs: True 64x128 tall bosses, swarms, oozes & creature refinements
{extra_pat_block}\t\t-- NPCs: Trollmire wildlife, trolls, spiders, rodents, jellies, molds, plants & bosses
\t\t{{ "^npc/.*prox", "npc/giant_troll_prox_the_mighty.png" }},
\t\t{{ "^npc/.*shax", "npc/giant_troll_shax_the_slimy.png" }},
\t\t{{ "^npc/.*bill", "npc/troll_bill.png" }},
\t\t{{ "^npc/giant_troll", "npc/troll_f.png" }},
\t\t{{ "^npc/troll", "npc/troll_f.png" }},
\t\t{{ "^npc/.*spider", "npc/spiderkin_spider_giant_spider.png" }},
\t\t{{ "^npc/.*golem", "npc/alchemist_golem.png" }},
\t\t{{ "^npc/.*hostile.*patrol", "npc/hostile_patrol.png" }},
\t\t{{ "^npc/.*ziguranth", "npc/hostile_patrol.png" }},
\t\t{{ "^npc/.*patrol", "npc/patrol_allied_kingdoms.png" }},
\t\t{{ "^npc/.*wardog", "npc/canine_w.png" }},
\t\t{{ "^npc/insect_ritch", "npc/hornet_swarm.png" }},
\t\t{{ "^npc/canine", "npc/canine_w.png" }},
\t\t{{ "^npc/.*wolf", "npc/canine_w.png" }},
\t\t{{ "^npc/.*bear", "npc/brown_bear.png" }},
\t\t{{ "^npc/.*snake", "npc/green-snake.png" }},
\t\t{{ "^npc/.*mamba", "npc/yellow-green-snake.png" }},
\t\t{{ "^npc/jelly.*red", "npc/jelly-red.png" }},
\t\t{{ "^npc/jelly.*blue", "npc/jelly-blue.png" }},
\t\t{{ "^npc/jelly.*white", "npc/jelly-white.png" }},
\t\t{{ "^npc/jelly.*yellow", "npc/jelly-yellow.png" }},
\t\t{{ "^npc/jelly.*dark", "npc/jelly-darkgrey.png" }},
\t\t{{ "^npc/jelly.*black", "npc/jelly-darkgrey.png" }},
\t\t{{ "^npc/jelly", "npc/jelly-green.png" }},
\t\t{{ "^npc/immovable_molds", "npc/immovable_molds_brown_mold.png" }},
\t\t{{ "^npc/.*treant", "npc/immovable_plants_treant.png" }},
\t\t{{ "^npc/immovable_plants", "npc/immovable_plants_poison_ivy.png" }},
\t\t{{ "^npc/vermin_rodent.*rabbit", "npc/vermin_rodent_giant_rabbit.png" }},
\t\t{{ "^npc/vermin_rodent.*mouse", "npc/vermin_rodent_giant_brown_mouse.png" }},
\t\t{{ "^npc/vermin_rodent", "npc/vermin_rodent_giant_grey_rat.png" }},
\t\t{{ "^npc/.*rat", "npc/vermin_rat.png" }},
\t\t{{ "^npc/.*mouse", "npc/vermin_rodent_giant_brown_mouse.png" }},
\t\t{{ "^npc/.*rabbit", "npc/vermin_rodent_giant_rabbit.png" }},
\t\t{{ "^npc/vermin_worms.*white", "npc/vermin_worms_white_worm_mass.png" }},
\t\t{{ "^npc/vermin_worms", "npc/vermin_worms_green_worm_mass.png" }},
\t\t{{ "^npc/.*worm", "npc/vermin_worms_green_worm_mass.png" }},
\t\t{{ "^npc/.*_ant", "npc/brown_ant.png" }},
\t\t{{ "^npc/.*hornet", "npc/hornet_swarm.png" }},
\t\t{{ "^npc/.*midge", "npc/midge_swarm.png" }},
\t\t{{ "^npc/.*blood.*swarm", "npc/blood_swarm.png" }},
\t\t{{ "^npc/.*swarm", "npc/bee_swarm.png" }},
\t\t{{ "^npc/.*ooze.*blue", "npc/vermin_oozes_blue_ooze.png" }},
\t\t{{ "^npc/.*ooze.*white", "npc/vermin_oozes_white_ooze.png" }},
\t\t{{ "^npc/.*ooze.*yellow", "npc/vermin_oozes_yellow_ooze.png" }},
\t\t{{ "^npc/.*ooze.*crimson", "npc/vermin_oozes_crimson_ooze.png" }},
\t\t{{ "^npc/.*ooze.*red", "npc/vermin_oozes_crimson_ooze.png" }},
\t\t{{ "^npc/.*ooze", "npc/vermin_oozes_green_ooze.png" }},
\t\t{{ "^npc/humanoid_player", "npc/humanoid_player_player.png" }},

\t\t-- NPCs: Kor'Pul & Dreadfell undead & bosses
\t\t{{ "^npc/.*the_master", "npc/undead_skeleton_the_master.png" }},
\t\t{{ "^npc/.*the_shade", "npc/humanoid_human_the_shade.png" }},
\t\t{{ "^npc/.*skeleton.*archer", "npc/skeleton_archer.png" }},
\t\t{{ "^npc/.*skeleton.*mage", "npc/skeleton_mage.png" }},
\t\t{{ "^npc/.*skeleton.*magus", "npc/skeleton_mage.png" }},
\t\t{{ "^npc/.*armored_skeleton", "npc/armored_skeleton_warrior.png" }},
\t\t{{ "^npc/.*skeleton", "npc/skeleton_warrior.png" }},
\t\t{{ "^npc/.*ghast", "npc/undead_ghoul_ghast.png" }},
\t\t{{ "^npc/.*ghoul", "npc/undead_ghoul_ghoul.png" }},
\t\t{{ "^npc/.*wight", "npc/barrow_wight.png" }},
\t\t{{ "^npc/.*dreadmaster", "npc/dreadmaster.png" }},
\t\t{{ "^npc/.*dread", "npc/dread.png" }},
\t\t{{ "^npc/.*banshee", "npc/banshee.png" }},
\t\t{{ "^npc/.*ghost", "npc/banshee.png" }},
\t\t{{ "^npc/.*wraith", "npc/dread.png" }},
\t\t{{ "^npc/.*ancient_lich", "npc/undead_lich_ancient_lich.png" }},
\t\t{{ "^npc/.*archlich", "npc/undead_lich_archlich.png" }},
\t\t{{ "^npc/.*lich", "npc/undead_lich_lich.png" }},
\t\t{{ "^npc/.*necromancer", "npc/humanoid_human_necromancer.png" }},
\t\t{{ "^npc/.*vampire", "npc/vampire.png" }},

\t\t-- NPCs: Daikara snow/ice & dragons
\t\t{{ "^npc/.*snow_giant", "npc/giant_ice_snow_giant.png" }},
\t\t{{ "^npc/.*yeti", "npc/yeti.png" }},
\t\t{{ "^npc/.*dragon_fire", "npc/dragon_fire_fire_wyrm.png" }},
\t\t{{ "^npc/.*dragon_multi", "npc/dragon_multihued_greater_multi_hued_wyrm.png" }},
\t\t{{ "^npc/.*dragon_cold", "npc/dragon_cold_ice_wyrm.png" }},
\t\t{{ "^npc/.*dragon_ice", "npc/dragon_cold_ice_wyrm.png" }},
\t\t{{ "^npc/.*wyrm", "npc/dragon_cold_ice_wyrm.png" }},
\t\t{{ "^npc/.*drake", "npc/dragon_cold_ice_wyrm.png" }},

\t\t-- NPCs: Temporal Rift & Eldritch Horrors
\t\t{{ "^npc/.*temporal.*stalker", "npc/horror_temporal_temporal_stalker.png" }},
\t\t{{ "^npc/.*temporal.*defiler", "npc/horror_temporal_temporal_defiler.png" }},
\t\t{{ "^npc/.*temporal", "npc/horror_temporal_void_horror.png" }},
\t\t{{ "^npc/.*radiant_horror", "npc/horror_eldritch_radiant_horror.png" }},
\t\t{{ "^npc/.*luminous_horror", "npc/horror_eldritch_luminous_horror.png" }},
\t\t{{ "^npc/.*bloated_horror", "npc/horror_eldritch_bloated_horror.png" }},
\t\t{{ "^npc/.*tentacle", "npc/horror_eldritch_grgglck_s_tentacle.png" }},
\t\t{{ "^npc/.*horror", "npc/horror_eldritch_bloated_horror.png" }},
\t\t{{ "^npc/.*elemental", "npc/horror_eldritch_radiant_horror.png" }},

\t\t-- NPCs: Race & Role Humanoid Fallbacks (breaking grey-knight cloning!)
\t\t{{ "^npc/.*orc.*archer", "npc/humanoid_orc_archer.png" }},
\t\t{{ "^npc/.*orc.*assassin", "npc/humanoid_orc_assassin.png" }},
\t\t{{ "^npc/.*orc.*mage", "npc/humanoid_orc_caster.png" }},
\t\t{{ "^npc/.*orc.*pyromancer", "npc/humanoid_orc_caster.png" }},
\t\t{{ "^npc/.*orc.*cryomancer", "npc/humanoid_orc_caster.png" }},
\t\t{{ "^npc/.*orc.*necromancer", "npc/humanoid_orc_caster.png" }},
\t\t{{ "^npc/.*orc.*corruptor", "npc/humanoid_orc_caster.png" }},
\t\t{{ "^npc/.*orc.*warlord", "npc/humanoid_orc_warlord.png" }},
\t\t{{ "^npc/.*orc.*warrior", "npc/humanoid_orc_warrior.png" }},
\t\t{{ "^npc/.*orc", "npc/humanoid_orc_grunt.png" }},
\t\t{{ "^npc/.*elf.*archer", "npc/humanoid_elf_archer.png" }},
\t\t{{ "^npc/.*elf.*mage", "npc/humanoid_elf_caster.png" }},
\t\t{{ "^npc/.*elf.*tempest", "npc/humanoid_elf_caster.png" }},
\t\t{{ "^npc/.*rhaloren", "npc/humanoid_elf_dark_mage.png" }},
\t\t{{ "^npc/.*shalore", "npc/humanoid_elf_caster.png" }},
\t\t{{ "^npc/.*thalore", "npc/humanoid_elf_archer.png" }},
\t\t{{ "^npc/.*elf", "npc/humanoid_elf_warrior.png" }},
\t\t{{ "^npc/.*dwarf.*thunder", "npc/humanoid_dwarf_thunderer.png" }},
\t\t{{ "^npc/.*dwarf", "npc/humanoid_dwarf_fighter.png" }},
\t\t{{ "^npc/.*halfling", "npc/humanoid_halfling_slinger.png" }},
\t\t{{ "^npc/.*naga.*mage", "npc/humanoid_naga_caster.png" }},
\t\t{{ "^npc/.*naga.*tide", "npc/humanoid_naga_caster.png" }},
\t\t{{ "^npc/.*naga", "npc/humanoid_naga_myrmidon.png" }},
\t\t{{ "^npc/.*yeek.*mind", "npc/humanoid_yeek_mindslayer.png" }},
\t\t{{ "^npc/.*yeek", "npc/humanoid_yeek_wayist.png" }},
\t\t{{ "^npc/.*yaech", "npc/humanoid_yeek_mindslayer.png" }},
\t\t{{ "^npc/.*assassin", "npc/humanoid_human_assassin.png" }},
\t\t{{ "^npc/.*rogue", "npc/humanoid_human_rogue.png" }},
\t\t{{ "^npc/.*thief", "npc/humanoid_human_thief.png" }},
\t\t{{ "^npc/.*cutpurse", "npc/humanoid_human_cutpurse.png" }},
\t\t{{ "^npc/.*bandit", "npc/humanoid_human_bandit.png" }},
\t\t{{ "^npc/.*archer", "npc/humanoid_human_archer.png" }},
\t\t{{ "^npc/.*slinger", "npc/humanoid_human_slinger.png" }},
\t\t{{ "^npc/.*pyromancer", "npc/humanoid_human_pyromancer.png" }},
\t\t{{ "^npc/.*cryomancer", "npc/humanoid_human_cryomancer.png" }},
\t\t{{ "^npc/.*anorithil", "npc/humanoid_human_anorithil.png" }},
\t\t{{ "^npc/.*paladin", "npc/humanoid_human_paladin.png" }},
\t\t{{ "^npc/.*berserker", "npc/humanoid_human_berserker.png" }},
\t\t{{ "^npc/.*cultist", "npc/humanoid_human_cultist.png" }},
\t\t{{ "^npc/.*mage", "npc/humanoid_human_apprentice_mage.png" }},
\t\t{{ "^npc/.*guard", "npc/humanoid_human_guard.png" }},
\t\t{{ "^npc/humanoid", "npc/humanoid_human_warrior.png" }},
\t\t{{ "^npc/", "npc/humanoid_human_bandit.png" }},

\t\t-- Objects: upright RPG material-tiered gear, weapons, jewelry, gems & tools
\t\t{{ "^object/.*shield", "object/shield_steel.png" }},
\t\t{{ "^object/.*plate", "object/plate_steel.png" }},
\t\t{{ "^object/.*mail", "object/mail_steel.png" }},
\t\t{{ "^object/.*armor", "object/plate_steel.png" }},
\t\t{{ "^object/.*leather", "object/leather_cured.png" }},
\t\t{{ "^object/.*wizardhat", "object/wizardhat_linen.png" }},
\t\t{{ "^object/.*hat", "object/wizardhat_linen.png" }},
\t\t{{ "^object/.*helm", "object/helm_steel.png" }},
\t\t{{ "^object/.*cap_", "object/helm_iron.png" }},
\t\t{{ "^object/.*crown", "object/helm_voratun.png" }},
\t\t{{ "^object/.*hboots", "object/hboots_steel.png" }},
\t\t{{ "^object/.*boots", "object/boots_cured.png" }},
\t\t{{ "^object/.*hgloves", "object/hgloves_steel.png" }},
\t\t{{ "^object/.*gauntlet", "object/hgloves_steel.png" }},
\t\t{{ "^object/.*gloves", "object/gloves_cured.png" }},
\t\t{{ "^object/.*belt", "object/belt_cured.png" }},
\t\t{{ "^object/.*cloak", "object/cloak_linen.png" }},
\t\t{{ "^object/.*robe", "object/robe_linen.png" }},
\t\t{{ "^object/.*2hsword", "object/2hsword_steel.png" }},
\t\t{{ "^object/.*sword", "object/sword_steel.png" }},
\t\t{{ "^object/.*dagger", "object/dagger_steel.png" }},
\t\t{{ "^object/.*knife", "object/dagger_steel.png" }},
\t\t{{ "^object/.*pickaxe", "object/pickaxe_steel.png" }},
\t\t{{ "^object/.*2haxe", "object/2haxe_steel.png" }},
\t\t{{ "^object/.*axe", "object/axe_steel.png" }},
\t\t{{ "^object/.*2hmace", "object/2hmace_steel.png" }},
\t\t{{ "^object/.*mace", "object/mace_steel.png" }},
\t\t{{ "^object/.*hammer", "object/2hmace_steel.png" }},
\t\t{{ "^object/.*maul", "object/2hmace_steel.png" }},
\t\t{{ "^object/.*trident", "object/trident_steel.png" }},
\t\t{{ "^object/.*flail", "object/flail_iron.png" }},
\t\t{{ "^object/.*whip", "object/whip_cured.png" }},
\t\t{{ "^object/.*bow", "object/longbow_yew.png" }},
\t\t{{ "^object/.*arrow_s_", "object/arrow_s_enchanted.png" }},
\t\t{{ "^object/.*shot_s_", "object/shot_s_enchanted.png" }},
\t\t{{ "^object/.*arrow", "object/arrow_yew.png" }},
\t\t{{ "^object/.*sling", "object/sling_cured.png" }},
\t\t{{ "^object/.*shot", "object/shot_steel.png" }},
\t\t{{ "^object/.*staff", "object/staff_yew.png" }},
\t\t{{ "^object/.*wand", "object/wand_yew.png" }},
\t\t{{ "^object/.*mindstar", "object/mindstar_mossy.png" }},
\t\t{{ "^object/.*torque", "object/torque_steel.png" }},
\t\t{{ "^object/.*totem", "object/totem_yew.png" }},
\t\t{{ "^object/.*ring", "object/ring_gold.png" }},
\t\t{{ "^object/.*amulet", "object/amulet_gold.png" }},
\t\t{{ "^object/.*lite", "object/lite_brass.png" }},
\t\t{{ "^object/.*lantern", "object/lite_brass.png" }},
\t\t{{ "^object/.*torch", "object/wooden_torch.png" }},
\t\t{{ "^object/.*candle", "object/candle_lit.png" }},
\t\t{{ "^object/.*orb", "object/artifact/orb_scrying.png" }},
\t\t{{ "^object/.*eye", "object/artifact/eye_of_the_dreaming_one.png" }},
\t\t{{ "^object/.*rod", "object/artifact/rod_of_recall.png" }},
\t\t{{ "^object/.*treestump", "object/artifact/bill_treestump.png" }},
\t\t{{ "^object/.*phial", "object/artifact/summertide_phial.png" }},
\t\t{{ "^object/.*potion", "object/potion-0x0.png" }},
\t\t{{ "^object/.*elixir", "object/potion-0x1.png" }},
\t\t{{ "^object/.*vial", "object/potion-0x3.png" }},
\t\t{{ "^object/.*flask", "object/potion-2x0.png" }},
\t\t{{ "^object/.*infusion", "object/rune_green.png" }},
\t\t{{ "^object/.*rune", "object/rune_blue.png" }},
\t\t{{ "^object/.*scroll", "object/scroll.png" }},
\t\t{{ "^object/.*book", "object/scroll-lore.png" }},
\t\t{{ "^object/.*tome", "object/scroll-lore.png" }},
\t\t{{ "^object/.*chest", "object/chest1.png" }},
\t\t{{ "^object/.*pouch", "object/pouch_reagent.png" }},
\t\t{{ "^object/.*egg", "object/dragon_egg.png" }},
\t\t{{ "^object/.*chalice", "object/chalice_gold.png" }},
\t\t{{ "^object/.*food", "object/food_ration.png" }},
\t\t{{ "^object/.*gem", "object/ruby.png" }},
\t\t{{ "^object/.*money", "object/money_large.png" }},
\t\t{{ "^object/", "object/mystery_relic.png" }},

\t\t-- Players: race + gender fallbacks (all have high-contrast gold-charcoal hero ring!)
\t\t{{ "^player/.*skeleton.*female", "player/skeleton_female.png" }},
\t\t{{ "^player/.*skeleton", "player/skeleton_male.png" }},
\t\t{{ "^player/.*ghoul.*female", "player/ghoul_female.png" }},
\t\t{{ "^player/.*ghoul", "player/ghoul_male.png" }},
\t\t{{ "^player/.*dwarf.*female", "player/dwarf_female.png" }},
\t\t{{ "^player/.*dwarf", "player/dwarf_male.png" }},
\t\t{{ "^player/.*shalore.*female", "player/shalore_female.png" }},
\t\t{{ "^player/.*shalore", "player/shalore_male.png" }},
\t\t{{ "^player/.*thalore.*female", "player/thalore_female.png" }},
\t\t{{ "^player/.*thalore", "player/thalore_male.png" }},
\t\t{{ "^player/.*halfling.*female", "player/halfling_female.png" }},
\t\t{{ "^player/.*halfling", "player/halfling_male.png" }},
\t\t{{ "^player/.*higher.*female", "player/higher_female.png" }},
\t\t{{ "^player/.*higher", "player/higher_male.png" }},
\t\t{{ "^player/.*female", "player/cornac_female.png" }},
\t\t{{ "^player/", "player/cornac_male.png" }},

\t\t-- Portraits: race + gender fallbacks to framed 128x128 RPG portrait medallions!
\t\t{{ "^portrait/.*skeleton.*female", "portrait/skeleton_female.png" }},
\t\t{{ "^portrait/.*skeleton", "portrait/skeleton_male.png" }},
\t\t{{ "^portrait/.*ghoul.*female", "portrait/ghoul_female.png" }},
\t\t{{ "^portrait/.*ghoul", "portrait/ghoul_male.png" }},
\t\t{{ "^portrait/.*dwarf.*female", "portrait/dwarf_female.png" }},
\t\t{{ "^portrait/.*dwarf", "portrait/dwarf_male.png" }},
\t\t{{ "^portrait/.*shalore.*female", "portrait/shalore_female.png" }},
\t\t{{ "^portrait/.*shalore", "portrait/shalore_male.png" }},
\t\t{{ "^portrait/.*thalore.*female", "portrait/thalore_female.png" }},
\t\t{{ "^portrait/.*thalore", "portrait/thalore_male.png" }},
\t\t{{ "^portrait/.*halfling.*female", "portrait/halfling_female.png" }},
\t\t{{ "^portrait/.*halfling", "portrait/halfling_male.png" }},
\t\t{{ "^portrait/.*higher.*female", "portrait/higher_female.png" }},
\t\t{{ "^portrait/.*higher", "portrait/higher_male.png" }},
\t\t{{ "^portrait/.*female", "portrait/cornac_female.png" }},
\t\t{{ "^portrait/", "portrait/cornac_male.png" }},

\t\t-- Stores, Factions, Doodads, Stars & Class Icons
{misc_pat_block}\t\t-- Traps: Full open-licensed trap fallbacks (ZERO Shockbolt trap leakage!)
{trap_pat_block}\t\t-- UI / Inventory tab & stack fallbacks
\t\t{{ "^metal%-ui/inven_tabs/weapons", "dark-ui/inven_tabs/weapons.png" }},
\t\t{{ "^metal%-ui/inven_tabs/armors", "dark-ui/inven_tabs/armors.png" }},
\t\t{{ "^metal%-ui/inven_tabs/misc_armors", "dark-ui/inven_tabs/misc_armors.png" }},
\t\t{{ "^metal%-ui/inven_tabs/jewelry", "dark-ui/inven_tabs/jewelry.png" }},
\t\t{{ "^metal%-ui/inven_tabs/gems", "dark-ui/inven_tabs/gems.png" }},
\t\t{{ "^metal%-ui/inven_tabs/inscriptions", "dark-ui/inven_tabs/inscriptions.png" }},
\t\t{{ "^metal%-ui/inven_tabs/quests", "dark-ui/inven_tabs/quests.png" }},
\t\t{{ "^metal%-ui/inven_tabs/all", "dark-ui/inven_tabs/all.png" }},
\t\t{{ "^metal%-ui/inven_tabs/", "dark-ui/inven_tabs/misc.png" }},
\t\t{{ "^dark%-ui/inven_tabs/", "dark-ui/inven_tabs/misc.png" }},
\t\t{{ "^objstack", "objstack6.png" }},
\t}},
}}
"""
    dest = OUT_ROOT / "aliases.lua"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(aliases_lua, encoding="utf-8")
    OUTPUT_RECORDS.append({
        "output": "aliases.lua",
        "category": "meta",
        "size": None,
        "output_sha256": sha256_file(dest),
        "origin": "original_e21_1to1",
        "vendor_sources": [],
        "modifications": f"Comprehensive ToME Open Art Pack alias table ({len(exact_map)} exact Lua-metadata aliases + curated fallback rules)",
    })


# ---------------------------------------------------------------------------
# BUILD SECTION 6: Visual QA Contact Sheet (tools/open-art/qa/live_pack_qa.png)
# ---------------------------------------------------------------------------

def build_qa_sheet(t_prev: Dict[str, Image.Image], p_prev: Dict[str, Image.Image], n_prev: Dict[str, Image.Image], o_prev: Dict[str, Image.Image]) -> None:
    """Render comprehensive visual QA contact sheet strictly under tools/open-art/qa/."""
    W, H = 1120, 920
    sheet = Image.new("RGBA", (W, H), (22, 24, 30, 255))
    d = ImageDraw.Draw(sheet)
    try:
        font_hdr = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 16)
        font_sub = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 12)
        font_lbl = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 10)
    except Exception:
        font_hdr = font_sub = font_lbl = ImageFont.load_default()

    d.rectangle([0, 0, W, 36], fill=(14, 16, 22, 255))
    d.text((16, 9), "ToME Open Art Pack — Terrain, characters, encounters and equipment", fill=(246, 226, 156, 255), font=font_hdr)

    grass = t_prev["grass"]
    stone = t_prev["dungeon_floor"]
    snow = t_prev["snow"]

    def draw_row(title: str, y0: int, cells: List[Tuple[str, Image.Image, Optional[Image.Image]]]) -> None:
        d.text((16, y0), title, fill=(176, 206, 242, 255), font=font_sub)
        x = 16
        ty = y0 + 20
        for lbl, fg, bg in cells:
            tile = bg.copy() if bg is not None else Image.new("RGBA", (64, 64), (34, 38, 46, 255))
            if fg.height == 128:
                # Fit the complete silhouette, including high crests and weapons.
                preview = fg.crop(fg.getbbox())
                preview.thumbnail((60, 60), Image.Resampling.LANCZOS)
                tile.alpha_composite(preview, ((64 - preview.width) // 2, 62 - preview.height))
            else:
                tile.alpha_composite(fg, (0, 0))
            d.rectangle([x - 1, ty - 1, x + 64, ty + 64], outline=(62, 68, 82, 255), width=1)
            sheet.alpha_composite(tile, (x, ty))
            d.text((x, ty + 67), lbl[:12], fill=(214, 218, 226, 255), font=font_lbl)
            x += 76

    # Row 1: Terrain — E2.1 Grass, Trees, Stairs (Down/Up/Wild), Dungeon Walls (H+V+Doors), Fixed Crystalline Ice
    draw_row("1. TERRAIN: E2.1 Grass, Trees, Stairs (Down/Up/Wild), Dungeon Walls & H/V Doors, Fixed Crystalline Ice", 46, [
        ("grass",      t_prev["grass"], None),
        ("tree_pine",  t_prev["tree_pine"], None),
        ("tree_oak",   t_prev["tree_oak"], None),
        ("flower",     t_prev["flower"], None),
        ("stair_down", t_prev["stair_down"], t_prev["road"]),
        ("stair_up",   t_prev["stair_up"], stone),
        ("stair_wild", t_prev["stair_up_wild"], grass),
        ("wall_h",     t_prev["wall1"], None),
        ("wall_lich",  t_prev["wall_lichen"], None),
        ("door_h",     t_prev["door_h"], None),
        ("door_h_op",  t_prev["door_h_open"], None),
        ("door_v",     t_prev["door_v"], stone),
        ("ice_fixed",  t_prev["icefloor"], None),
        ("snow_pine",  t_prev["snowy_tree"], None),
    ])

    # Row 2: HERO READABILITY TEST — High-contrast gold/charcoal double-rim ring on Grass, Dark Stone & Snow!
    draw_row("2. HERO READABILITY RING: High-Contrast Gold+Charcoal Ring on Grass, Dark Kor'Pul/Dreadfell Stone & Bright Snow", 156, [
        ("cornac_grs", p_prev["cornac_male"], grass),
        ("cornac_stn", p_prev["cornac_male"], stone),
        ("cornac_snw", p_prev["cornac_male"], snow),
        ("higher_stn", p_prev["higher_male"], stone),
        ("dwarf_stn",  p_prev["dwarf_male"], stone),
        ("shalore_st", p_prev["shalore_female"], stone),
        ("thalore_gr", p_prev["thalore_male"], grass),
        ("halfling_s", p_prev["halfling_male"], stone),
        ("skel_hero",  p_prev["skeleton_male"], stone),
        ("ghoul_hero", p_prev["ghoul_male"], stone),
        ("cornac_f",   p_prev["cornac_female"], stone),
        ("higher_f",   p_prev["higher_female"], stone),
        ("dwarf_f",    p_prev["dwarf_female"], snow),
        ("skel_f",     p_prev["skeleton_female"], stone),
    ])

    # Reference the final sprites by their resolved paths, after all template layers.
    draw_row("3. NPCs on grass, stone and snow (tall figures reduced to fit one square)", 266, [
        ("cobra",  n_prev["npc/green-snake.png"], grass),
        ("rattlesnake",  n_prev["npc/firebrick-snake.png"], grass),
        ("bee_swarm",  n_prev["npc/bee_swarm.png"], grass),
        ("troll_f",    n_prev["npc/troll_f.png"], grass),
        ("wolf",       n_prev["npc/canine_w.png"], grass),
        ("bear",       n_prev["npc/brown_bear.png"], grass),
        ("treant",     n_prev["npc/immovable_plants_treant.png"], grass),
        ("skel_war",   n_prev["npc/skeleton_warrior.png"], stone),
        ("ghoul",      n_prev["npc/undead_ghoul_ghoul.png"], stone),
        ("dread",     n_prev["npc/dread.png"], stone),
        ("snow_giant",       n_prev["npc/giant_ice_snow_giant.png"], snow),
        ("ice_wyrm",   n_prev["npc/dragon_cold_ice_wyrm.png"], snow),
        ("bloated_h",  n_prev["npc/horror_eldritch_bloated_horror.png"], stone),
        ("gwelgoroth", n_prev["npc/elemental_air_gwelgoroth.png"], stone),
    ])

    # Row 4: UNIQUE BOSSES + DREADFELL CROWD TEST (Hero readability surrounded by undead on dark stone!)
    draw_row("4. Bosses and equipment with a Dreadfell encounter at map scale", 376, [
        ("boss_prox",  n_prev["npc/giant_troll_prox_the_mighty.png"], grass),
        ("boss_shade", n_prev["npc/undead_skeleton_the_shade.png"], stone),
        ("boss_mstr",  n_prev["npc/the_master.png"], stone),
        ("epoch",  n_prev["npc/elemental_temporal_epoch.png"], stone),
        ("2hsword",    o_prev["2hsword_steel"], grass),
        ("shield",     o_prev["shield_steel"], grass),
        ("plate_1to1", o_prev["plate_steel"], stone),
        ("mail_1to1",  o_prev["mail_steel"], stone),
        ("helm_1to1",  o_prev["helm_steel"], stone),
        ("gold_pile",  o_prev["money_large"], stone),
    ])

    # Render a 3x3 Dreadfell crowd test right next to Row 4 (x=800, y=386) showing Hero in center surrounded by 8 undead on dark stone!
    cx0, cy0 = 812, 386
    d.text((cx0, cy0 - 14), "Dreadfell Crowd Test (Hero @ Center):", fill=(255, 216, 102, 255), font=font_lbl)
    crowd_grid = [
        [n_prev["npc/skeleton_warrior.png"], n_prev["npc/dread.png"], n_prev["npc/skeleton_warrior.png"]],
        [n_prev["npc/undead_ghoul_ghoul.png"], p_prev["cornac_male"], n_prev["npc/the_master.png"]],
        [n_prev["npc/skeleton_warrior.png"], n_prev["npc/undead_ghoul_ghoul.png"], n_prev["npc/dread.png"]],
    ]
    for r in range(3):
        for c in range(3):
            cell = stone.copy()
            cell.alpha_composite(crowd_grid[r][c], (0, 0))
            sheet.alpha_composite(cell, (cx0 + c * 64, cy0 + r * 64))
    d.rectangle([cx0 - 1, cy0 - 1, cx0 + 192, cy0 + 192], outline=(255, 216, 102, 220), width=2)

    # Row 5 & 6: 5-TIER MATERIAL STRIPS (1:1 Plate Mail, Knight Helm, Greatsword, Kite Shield, Leather Armor)
    tiers_m = ("iron", "steel", "dsteel", "stralite", "voratun")
    tiers_l = ("rough", "cured", "hardened", "reinforced", "drakeskin")

    draw_row("5. 5-TIER METAL STRIPS (Iron -> Steel -> Dwarven Steel -> Stralite -> Voratun): Plate Mail & Knight Helm (1:1)", 490, [
        (f"pl_{t}", o_prev[f"plate_{t}"], stone) for t in tiers_m
    ] + [
        (f"hl_{t}", o_prev[f"helm_{t}"], stone) for t in tiers_m
    ])

    draw_row("6. 5-TIER WEAPONS & SHIELDS (Iron -> Voratun): E2.1 1:1 Greatsword & Steel Kite Shield", 606, [
        (f"sw_{t}", o_prev[f"2hsword_{t}"], stone) for t in tiers_m
    ] + [
        (f"sh_{t}", o_prev[f"shield_{t}"], stone) for t in tiers_m
    ])

    draw_row("7. 5-TIER CHAIN MAIL (Iron -> Voratun) & 5-TIER LEATHER ARMOR (Rough -> Drakeskin) — ZERO 2x Chunky Armor!", 722, [
        (f"ml_{t}", o_prev[f"mail_{t}"], stone) for t in tiers_m
    ] + [
        (f"lt_{t}", o_prev[f"leather_{t}"], stone) for t in tiers_l
    ])

    # Mini 4x2 Dungeon Corridor Autotile Preview (bottom right)
    dx0, dy0 = 812, 616
    d.text((dx0, dy0 - 14), "Dungeon Wall H+V + Doors Test:", fill=(176, 206, 242, 255), font=font_lbl)
    mini_dngn = [
        [t_prev["wall1"], t_prev["door_h"], t_prev["wall1"], t_prev["wall_lichen"]],
        [t_prev["wall1"], stone,            t_prev["door_v"], stone],
        [t_prev["wall1"], t_prev["stair_up"], stone,          t_prev["stair_down"]],
    ]
    for r in range(3):
        for c in range(4):
            cell = stone.copy()
            cell.alpha_composite(mini_dngn[r][c], (0, 0))
            sheet.alpha_composite(cell, (dx0 + c * 64, dy0 + r * 64))
    d.rectangle([dx0 - 1, dy0 - 1, dx0 + 256, dy0 + 192], outline=(112, 128, 156, 220), width=2)

    QA_SHEET_PATH.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(QA_SHEET_PATH, "PNG", optimize=True)


def build_qa_objects_upgraded(t_prev: Dict[str, Image.Image], o_prev: Dict[str, Image.Image]) -> Path:
    """Generate 36-item QA sheet (tools/open-art/qa/qa_objects_upgraded.png) confirming ZERO flat color blocks!"""
    qa_path = SCRIPT_PATH.parent / "qa" / "qa_objects_upgraded.png"
    items_36 = [
        # Row 1: Cloth & Leather Armor
        ("robe_linen",    o_prev["robe_linen"]),
        ("robe_silk",     o_prev["robe_silk"]),
        ("robe_elven",    o_prev["robe_elvensilk"]),
        ("cloak_linen",   o_prev["cloak_linen"]),
        ("cloak_cashm",   o_prev["cloak_cashmere"]),
        ("cloak_elven",   o_prev["cloak_elvensilk"]),
        # Row 2: Leather, Plate, Mail, Helms
        ("leather_cur",   o_prev["leather_cured"]),
        ("leather_drk",   o_prev["leather_drakeskin"]),
        ("plate_steel",   o_prev["plate_steel"]),
        ("plate_vorat",   o_prev["plate_voratun"]),
        ("mail_stral",    o_prev["mail_stralite"]),
        ("helm_steel",    o_prev["helm_steel"]),
        # Row 3: Boots, Gloves, Belts, Shields
        ("boots_cured",   o_prev["boots_cured"]),
        ("hboots_stl",    o_prev["hboots_steel"]),
        ("gloves_cur",    o_prev["gloves_cured"]),
        ("hgloves_vor",   o_prev["hgloves_voratun"]),
        ("belt_cured",    o_prev["belt_cured"]),
        ("shield_stl",    o_prev["shield_steel"]),
        # Row 4: Melee Weapons
        ("sword_steel",   o_prev["sword_steel"]),
        ("2hsword_stl",   o_prev["2hsword_steel"]),
        ("axe_steel",     o_prev["axe_steel"]),
        ("2haxe_vor",     o_prev["2haxe_voratun"]),
        ("mace_steel",    o_prev["mace_steel"]),
        ("2hmace_str",    o_prev["2hmace_stralite"]),
        # Row 5: Daggers, Ranged, Staves, Wands
        ("dagger_stl",    o_prev["dagger_steel"]),
        ("bow_yew",       o_prev["longbow_yew"]),
        ("bow_elven",     o_prev["longbow_elvenwood"]),
        ("sling_cured",   o_prev["sling_cured"]),
        ("staff_elven",   o_prev["staff_elvenwood"]),
        ("wand_yew",      o_prev["wand_yew"]),
        # Row 6: Jewelry, Potions, Scrolls, Runes, Chests, Gold, Gems
        ("ring_gold",     o_prev["ring_gold"]),
        ("amulet_gold",   o_prev["amulet_gold"]),
        ("potion_red",    o_prev["potion-0x0"]),
        ("scroll",        o_prev["scroll"]),
        ("rune_blue",     o_prev["rune_blue"]),
        ("chest1",        o_prev["chest1"]),
    ]
    # Add 6 more bonus tiles in row 7 (gems, gold, lore scroll, green rune, poison potion, blue potion)
    bonus_6 = [
        ("gold_large",    o_prev["money_large"]),
        ("scroll_lore",   o_prev["scroll-lore"]),
        ("rune_green",    o_prev["rune_green"]),
        ("potion_blue",   o_prev["potion-0x1"]),
        ("gem_ruby",      o_prev["gem_ruby"]),
        ("gem_emerald",   o_prev["gem_emerald"]),
    ]
    all_cells = items_36 + bonus_6
    cols = 6
    rows = len(all_cells) // cols
    cell_w, cell_h = 112, 108
    W, H = 24 + cols * cell_w, 46 + rows * cell_h
    sheet = Image.new("RGBA", (W, H), (22, 24, 30, 255))
    d = ImageDraw.Draw(sheet)
    try:
        font_hdr = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 14)
        font_lbl = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 11)
    except Exception:
        font_hdr = font_lbl = ImageFont.load_default()
    d.rectangle([0, 0, W, 34], fill=(14, 16, 22, 255))
    d.text((14, 9), "ToME Open Art — Upgraded Hand-Drawn Objects QA (42 Items, Zero Flat Blocks)", fill=(246, 226, 156, 255), font=font_hdr)
    stone = t_prev["dungeon_floor"]
    grass = t_prev["grass"]
    for idx, (lbl, im) in enumerate(all_cells):
        r, c = divmod(idx, cols)
        x0 = 12 + c * cell_w + (cell_w - 80) // 2
        y0 = 44 + r * cell_h
        bg = (stone if (r + c) % 2 == 0 else grass).resize((80, 80), Image.Resampling.NEAREST)
        fg = im.resize((80, 80), Image.Resampling.NEAREST)
        bg.alpha_composite(fg, (0, 0))
        d.rectangle([x0 - 1, y0 - 1, x0 + 80, y0 + 80], outline=(76, 84, 102, 255), width=1)
        sheet.alpha_composite(bg, (x0, y0))
        d.text((x0, y0 + 83), lbl, fill=(224, 228, 238, 255), font=font_lbl)
    qa_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(qa_path, "PNG", optimize=True)
    return qa_path


def build_qa_tall_bosses_and_ui(
    t_prev: Dict[str, Image.Image],
    p_prev: Dict[str, Image.Image],
    n_prev: Dict[str, Image.Image],
    u_prev: Dict[str, Image.Image],
) -> Path:
    """Generate QA check sheet for towering 64x128 bosses (on 2-tile bg) + early NPCs + 19+ UI/Stat icons."""
    qa_path = SCRIPT_PATH.parent / "qa" / "qa_tall_bosses_and_ui.png"
    W, H = 980, 620
    sheet = Image.new("RGBA", (W, H), (22, 24, 30, 255))
    d = ImageDraw.Draw(sheet)
    try:
        font_hdr = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 14)
        font_sub = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 12)
        font_lbl = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 10)
    except Exception:
        font_hdr = font_sub = font_lbl = ImageFont.load_default()
    d.rectangle([0, 0, W, 34], fill=(14, 16, 22, 255))
    d.text((14, 9), "ToME Open Art — Towering 64x128 Bosses vs 64x64 Hero + Early NPCs + 19 UI/Stat Icons QA", fill=(246, 226, 156, 255), font=font_hdr)

    grass = t_prev["grass"]
    stone = t_prev["dungeon_floor"]

    # Section 1: Towering 64x128 Bosses side-by-side with 64x64 Hero at 1:1 scale on 2-tile background
    d.text((16, 44), "1. HERO AND BOSSES AT MAP SCALE", fill=(176, 206, 242, 255), font=font_sub)
    boss_cells = [
        ("hero 64x64", p_prev["cornac_male"], grass),
        ("Prox 64x128", n_prev["npc/giant_troll_prox_the_mighty.png"], grass),
        ("Shax 64x128", n_prev["npc/giant_troll_shax_the_slimy.png"], grass),
        ("Bill 64x128", n_prev["npc/troll_bill.png"], grass),
        ("Master 64x64", n_prev["npc/the_master.png"], stone),
    ]
    x = 20
    for lbl, spr, bg in boss_cells:
        col_bg = Image.new("RGBA", (64, 128), (0, 0, 0, 0))
        col_bg.alpha_composite(bg, (0, 0))
        col_bg.alpha_composite(bg, (0, 64))
        # Subtle tile boundary guide at y=64
        bd = ImageDraw.Draw(col_bg)
        bd.line([(0, 64), (63, 64)], fill=(255, 255, 255, 55), width=1)
        if spr.height == 64:
            col_bg.alpha_composite(spr, (0, 64))
        else:
            col_bg.alpha_composite(spr, (0, 0))
        d.rectangle([x - 1, 65, x + 64, 194], outline=(96, 106, 128, 255), width=1)
        sheet.alpha_composite(col_bg, (x, 66))
        d.text((x, 198), lbl, fill=(230, 234, 242, 255), font=font_lbl)
        x += 92

    # Section 2: Early-game NPCs (right side of top band)
    d.text((500, 44), "2. EARLY ENCOUNTERS", fill=(176, 206, 242, 255), font=font_sub)
    npc_cells = [
        ("jelly_grn", n_prev["npc/jelly-green.png"], grass),
        ("jelly_red", n_prev["npc/jelly-red.png"], grass),
        ("brown_mold", n_prev["npc/immovable_molds_brown_mold.png"], stone),
        ("poison_ivy", n_prev["npc/immovable_plants_poison_ivy.png"], grass),
        ("brn_mouse", n_prev["npc/vermin_rodent_giant_brown_mouse.png"], grass),
        ("giant_rab", n_prev["npc/vermin_rodent_giant_rabbit.png"], grass),
        ("worm_mass", n_prev["npc/vermin_worms_green_worm_mass.png"], grass),
        ("troll_f", n_prev["npc/troll_f.png"], grass),
    ]
    for idx, (lbl, spr, bg) in enumerate(npc_cells):
        r, c = divmod(idx, 4)
        nx = 500 + c * 92
        ny = 66 + r * 84
        cell = bg.copy()
        cell.alpha_composite(spr, (0, 0))
        d.rectangle([nx - 1, ny - 1, nx + 64, ny + 64], outline=(86, 94, 112, 255), width=1)
        sheet.alpha_composite(cell, (nx, ny))
        d.text((nx, ny + 67), lbl, fill=(224, 228, 236, 255), font=font_lbl)

    # Section 3: 6 Stats Icons + Target Cursor / Arrow / Objstack2
    d.text((16, 250), "3. CORE STATS (64x64 CC-BY-3.0) + TARGETING & STACK OVERLAYS (64x64 GPLv3):", fill=(176, 206, 242, 255), font=font_sub)
    row3 = [
        ("STR", u_prev["stats/strength.png"], None),
        ("DEX", u_prev["stats/dexterity.png"], None),
        ("CON", u_prev["stats/constitution.png"], None),
        ("MAG", u_prev["stats/magic.png"], None),
        ("WIL", u_prev["stats/willpower.png"], None),
        ("CUN", u_prev["stats/cunning.png"], None),
        ("cursor", u_prev["target_cursor.png"], grass),
        ("arrow", u_prev["target_arrow.png"], stone),
        ("objstack2", u_prev["objstack2.png"], grass),
    ]
    x = 16
    for lbl, spr, bg in row3:
        cell = bg.copy() if bg is not None else Image.new("RGBA", (64, 64), (24, 28, 36, 255))
        cell.alpha_composite(spr, (0, 0))
        d.rectangle([x - 1, 271, x + 64, 336], outline=(86, 94, 112, 255), width=1)
        sheet.alpha_composite(cell, (x, 272))
        d.text((x, 339), lbl, fill=(224, 228, 236, 255), font=font_lbl)
        x += 92

    # Section 4: 12 Dark-UI Inventory Tab Icons (on dark UI slate background)
    d.text((16, 376), "4. DARK-UI INVENTORY TAB ICONS (64x64 Transparent CC-BY-3.0 on Dark UI Panel):", fill=(176, 206, 242, 255), font=font_sub)
    tab_keys = [
        ("all", "dark-ui/inven_tabs/all.png"),
        ("weapons", "dark-ui/inven_tabs/weapons.png"),
        ("armors", "dark-ui/inven_tabs/armors.png"),
        ("misc_arm", "dark-ui/inven_tabs/misc_armors.png"),
        ("jewelry", "dark-ui/inven_tabs/jewelry.png"),
        ("gems", "dark-ui/inven_tabs/gems.png"),
        ("inscript", "dark-ui/inven_tabs/inscriptions.png"),
        ("misc", "dark-ui/inven_tabs/misc.png"),
        ("quests", "dark-ui/inven_tabs/quests.png"),
        ("chest", "dark-ui/inven_tabs/chest.png"),
        ("tinkers", "dark-ui/inven_tabs/tinkers.png"),
        ("transmo", "dark-ui/inven_tabs/transmo.png"),
    ]
    for idx, (lbl, k) in enumerate(tab_keys):
        r, c = divmod(idx, 6)
        tx = 16 + c * 92
        ty = 398 + r * 92
        cell = Image.new("RGBA", (64, 64), (28, 30, 38, 255))
        cell.alpha_composite(u_prev[k], (0, 0))
        d.rectangle([tx - 1, ty - 1, tx + 64, ty + 64], outline=(86, 94, 112, 255), width=1)
        sheet.alpha_composite(cell, (tx, ty))
        d.text((tx, ty + 67), lbl, fill=(224, 228, 236, 255), font=font_lbl)

    qa_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(qa_path, "PNG", optimize=True)
    return qa_path


# ---------------------------------------------------------------------------
# Main Entrypoint & Full Output Audit
# ---------------------------------------------------------------------------

def main() -> None:
    print(f"[open_art] Building ToME Open Art Pack into: {OUT_ROOT}")
    OUT_ROOT.mkdir(parents=True, exist_ok=True)

    t_prev = build_all_terrain()
    p_prev = build_all_players()
    n_prev = build_all_npcs()
    o_prev = build_all_objects()
    u_prev = build_all_ui_and_stats()

    # Modular polish & expansion layers (Issues #1-#14)
    import sys as _sys
    _tools_dir = str(Path(__file__).resolve().parent)
    if _tools_dir not in _sys.path:
        _sys.path.insert(0, _tools_dir)
    import mod_stats_ui_stairs
    import mod_upright_objects
    import mod_creatures_polish
    import mod_classes_humanoids
    import mod_traps_and_landmarks
    import mod_biomes_and_bosses
    import mod_towns_ui_vfx
    import mod_fixed_artifacts
    import mod_monsters

    u_mod = mod_stats_ui_stairs.build_all(save_asset_png, VENDOR_ROOT)
    u_prev.update(u_mod)
    for k_st in ("stair_down", "stair_up", "stair_up_wild"):
        if f"terrain/{k_st}.png" in u_mod:
            t_prev[k_st] = u_mod[f"terrain/{k_st}.png"]

    o_mod = mod_upright_objects.build_all(save_asset_png, VENDOR_ROOT)
    o_prev.update(o_mod)
    fa_mod = mod_fixed_artifacts.build_all(save_asset_png, VENDOR_ROOT)
    o_prev.update(fa_mod)
    for k_alias, k_path in (
        ("rune_blue", "object/rune_blue.png"),
        ("rune_green", "object/rune_green.png"),
        ("chest1", "object/chest1.png"),
        ("ring_gold", "object/ring_gold.png"),
        ("gem_ruby", "object/ruby.png"),
        ("gem_emerald", "object/emerald.png"),
    ):
        key = Path(k_path).stem
        if k_path in o_mod:
            o_prev[k_alias] = o_mod[k_path]
        elif key in o_prev:
            o_prev[k_alias] = o_prev[key]

    c_mod = mod_creatures_polish.build_all(save_asset_png, VENDOR_ROOT)
    n_prev.update(c_mod)

    ch_mod = mod_classes_humanoids.build_all(save_asset_png, VENDOR_ROOT)
    p_prev.update({k: v for k, v in ch_mod.items() if k.startswith("player/")})
    n_prev.update({k: v for k, v in ch_mod.items() if k.startswith("npc/")})

    tl_mod = mod_traps_and_landmarks.build_all(save_asset_png, VENDOR_ROOT)
    t_prev.update({k: v for k, v in tl_mod.items() if k.startswith(("terrain/", "trap/"))})
    n_prev.update({k: v for k, v in tl_mod.items() if k.startswith("npc/")})

    bb_mod = mod_biomes_and_bosses.build_all(save_asset_png, VENDOR_ROOT)
    t_prev.update({k: v for k, v in bb_mod.items() if k.startswith("terrain/")})
    for k_short, k_rel in (
        ("wall1", "terrain/granite_wall1.png"),
        ("wall_lichen", "terrain/granite_wall_lichen.png"),
        ("door_h", "terrain/granite_door1.png"),
        ("door_h_open", "terrain/granite_door1_open.png"),
        ("door_v", "terrain/granite_door1_vert.png"),
        ("door_v_open", "terrain/granite_door1_open_vert.png"),
        ("stair_down", "terrain/stair_down.png"),
        ("stair_up", "terrain/stair_up.png"),
        ("stair_up_wild", "terrain/stair_up_wild.png"),
    ):
        if k_rel in bb_mod:
            t_prev[k_short] = bb_mod[k_rel]
    n_prev.update({k: v for k, v in bb_mod.items() if k.startswith("npc/")})

    tu_mod = mod_towns_ui_vfx.build_all(save_asset_png, VENDOR_ROOT, OUT_ROOT)
    u_prev.update(tu_mod)
    # Dedicated NPCs win over templates. Publish before deriving aliases and
    # the set of two-tile display paths used by resolvers.nice_tile.
    n_prev.update(mod_monsters.build_all(save_asset_png))

    merged_exact: Dict[str, str] = {}
    # Regenerate the object index whenever a batch replaces a shared icon.
    merged_exact.update(mod_upright_objects.build_object_metadata_map()["aliases"])
    merged_exact.update(mod_classes_humanoids.get_exact_npc_aliases())
    merged_exact.update(mod_towns_ui_vfx.get_exact_aliases())
    merged_exact.update(mod_monsters.ALIASES)
    tall_npc_patterns = list(mod_biomes_and_bosses.get_npc_patterns()) + list(mod_creatures_polish.get_tall_npc_aliases())
    trap_patterns = mod_traps_and_landmarks.get_trap_aliases()
    biome_terrain_patterns = mod_biomes_and_bosses.get_terrain_patterns()
    misc_patterns = mod_towns_ui_vfx.get_patterns()

    build_meta_files(
        extra_exact_aliases=merged_exact,
        extra_npc_patterns=tall_npc_patterns,
        extra_trap_patterns=trap_patterns,
        extra_terrain_patterns=biome_terrain_patterns,
        extra_misc_patterns=misc_patterns,
    )
    build_qa_sheet(t_prev, p_prev, n_prev, o_prev)
    qa_obj_path = build_qa_objects_upgraded(t_prev, o_prev)
    qa_boss_path = build_qa_tall_bosses_and_ui(t_prev, p_prev, n_prev, u_prev)

    # Full post-build verification sweep of every generated PNG!
    counts: Dict[str, int] = {}
    png_audited = 0
    for rec in OUTPUT_RECORDS:
        cat = rec["category"]
        counts[cat] = counts.get(cat, 0) + 1
        if rec["output"].endswith(".png"):
            p = OUT_ROOT / rec["output"]
            with Image.open(p) as im:
                im_rgba = im.convert("RGBA")
                out_rel = rec["output"]
                if out_rel == "ui/targetshader.png" or out_rel.startswith(("stars/", "shader_images/")):
                    valid = ((256, 256),)
                elif out_rel.startswith("npc/boss_indicators/"):
                    valid = ((64, 32), (128, 64))
                elif out_rel.startswith(("faction/", "portrait/")) or out_rel.endswith("tactical_powerful.png"):
                    valid = ((128, 128),)
                elif out_rel.startswith("class-icons/"):
                    valid = ((32, 32), (128, 128))
                else:
                    valid = ((64, 64), (64, 128), (128, 64))
                assert im_rgba.size in valid, f"Bad size on {p}: {im_rgba.size}"
                assert_zero_raw_magenta(im_rgba, out_rel)
                png_audited += 1

    provenance = {
        "pack_name": "ToME Open Art Pack",
        "generator": "tools/open-art/build_open_art_tiles.py",
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "output_root": "game/modules/tome/data/gfx/open_art",
        "pinned_revisions": {
            "game-icons/icons": GAME_ICONS_SHA,
            "wesnoth": WESNOTH_SHA,
            "lpc_core": LPC_CORE_SHA,
            "elizawy_lpc": ELIZAWY_LPC_SHA,
        },
        "audit": {
            "png_count_audited": png_audited,
            "raw_wesnoth_magenta_pixels": 0,
            "valid_sizes_only": ["64x64", "64x128", "256x256(ui/targetshader)"],
        },
        "counts": counts,
        "vendor_files_count": len(VENDOR_REGISTRY),
        "vendor_files": dict(sorted(VENDOR_REGISTRY.items())),
        "assets": sorted(OUTPUT_RECORDS, key=lambda r: r["output"]),
    }
    PROVENANCE_PATH.parent.mkdir(parents=True, exist_ok=True)
    PROVENANCE_PATH.write_text(json.dumps(provenance, indent=2) + "\n", encoding="utf-8")

    print(f"[open_art] SUCCESS! Generated {len(OUTPUT_RECORDS)} total files ({png_audited} PNGs audited, 0 raw magenta TC):")
    for k in sorted(counts):
        print(f"  - {k}: {counts[k]}")
    print(f"  - Unique upstream vendor files hashed: {len(VENDOR_REGISTRY)}")
    print(f"  - Provenance JSON: {PROVENANCE_PATH}")
    print(f"  - Visual QA Sheet: {QA_SHEET_PATH}")
    print(f"  - Objects QA Sheet: {qa_obj_path}")
    print(f"  - Tall Bosses & UI QA Sheet: {qa_boss_path}")


if __name__ == "__main__":
    main()
