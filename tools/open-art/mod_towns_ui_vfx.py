#!/usr/bin/env python3
"""
ToME Open Art Pack — Towns, Stores, Factions, Portraits, Class Icons, Melee VFX, Doodads & Stars
================================================================================================
Closes all high-visibility non-monster/non-object visual gaps for the v0.1 playable test pack:
  - store/        : 3 shop doors + 21 medieval hanging wooden signs + 6 Shatur elven tree signs
                    + exact aliases covering all 54 Shockbolt store paths (0 leaks in any town!)
  - faction/      : All 14 medieval heraldic faction crests (128x128 RGBA)
  - class-icons/  : All 35 character-creation class emblems x 2 sizes (32x32 + 128x128 = 70 PNGs)
  - portrait/     : 38 framed 128x128 RPG portrait medallions (races, factions, key story NPCs/bosses)
                    + exact aliases covering all 80 Shockbolt portrait paths
  - attacks/      : All 19 pure-white alpha-masked melee slash/thrust/claw/impact VFX (64x64)
  - doodad/       : table.png & table_blood.png (64x64)
  - stars/        : All 7 seamless procedural celestial sphere maps (256x256 RGB)

License: Original procedural & composite pixel art (GPL-3.0-or-later, composing only already-built
open_art GPL/open assets or 100% original pixel art — zero CC-BY-3.0 mixing into GPL composites).
"""

from __future__ import annotations

import io
import math
import re
import subprocess
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageFilter

from mod_creatures_polish import lerp_rgb
from pixel_harmony import (
    apply_tinted_outline_hard,
    clamp_u8,
    paste_crisp_pixel_shadow,
)


# ─────────────────────────────────────────────────────────────────────────────
# Shared Crisp Pixel Helpers
# ─────────────────────────────────────────────────────────────────────────────

def _load_built_sprite(out_root: Path, rel: str) -> Optional[Image.Image]:
    p = out_root / rel
    if p.is_file():
        return Image.open(p).convert("RGBA")
    return None


def _fit_sprite_crisp(src: Image.Image, target_w: int, target_h: int) -> Image.Image:
    """Crop to non-transparent bbox and fit into target box cleanly (NEAREST for upscaling, premul BOX for downscaling)."""
    im = src.convert("RGBA")
    bbox = im.getbbox()
    if not bbox:
        return Image.new("RGBA", (target_w, target_h), (0, 0, 0, 0))
    crop = im.crop(bbox)
    cw, ch = crop.size
    scale = min(target_w / max(1, cw), target_h / max(1, ch))
    if scale >= 1.45:
        k = max(2, int(round(scale))) if scale >= 2.4 else 2
        nw, nh = cw * k, ch * k
        resized = crop.resize((nw, nh), Image.Resampling.NEAREST)
        if nw > target_w or nh > target_h:
            # Center-top crop cleanly (favoring head/upper torso for portraits!)
            cx0 = max(0, (nw - target_w) // 2)
            cy0 = max(0, (nh - target_h) // 4)
            resized = resized.crop((cx0, cy0, cx0 + min(nw, target_w), cy0 + min(nh, target_h)))
    elif scale >= 0.98:
        resized = crop
    else:
        nw = max(1, int(round(cw * scale)))
        nh = max(1, int(round(ch * scale)))
        # Premultiplied BOX downsample + hard alpha to keep pixel art crisp
        px = crop.load()
        premul = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
        ppx = premul.load()
        for y in range(ch):
            for x in range(cw):
                r, g, b, a = px[x, y]
                if a:
                    f = a / 255.0
                    ppx[x, y] = (int(r * f), int(g * f), int(b * f), a)
        ds = premul.resize((nw, nh), Image.Resampling.BOX)
        dpx = ds.load()
        resized = Image.new("RGBA", (nw, nh), (0, 0, 0, 0))
        rpx = resized.load()
        for y in range(nh):
            for x in range(nw):
                r, g, b, a = dpx[x, y]
                if a >= 100:
                    f = 255.0 / max(1, a)
                    rpx[x, y] = (clamp_u8(r * f), clamp_u8(g * f), clamp_u8(b * f), 255)
    out = Image.new("RGBA", (target_w, target_h), (0, 0, 0, 0))
    ox = (target_w - resized.width) // 2
    oy = (target_h - resized.height) // 2
    out.alpha_composite(resized, (ox, oy))
    return out


# ─────────────────────────────────────────────────────────────────────────────
# 1. TOWN STORES (store/ — doors + hanging medieval signs + Shatur tree signs)
# ─────────────────────────────────────────────────────────────────────────────

def _build_shop_door(variant: str = "standard") -> Image.Image:
    """
    Crisp 64x64 medieval town shop doorway harmonized directly with the new cool-slate
    building walls (cornice aligns at y=18..21, warm welcoming oak door + glowing upper
    lantern transom window + brass pull ring, transparent top 18px so wall roof shows!).
    """
    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = img.load()

    cx = 31.5
    # Cool-slate chiseled stone arch doorway frame (x=10..53, y=18..63) matching building walls!
    for y in range(18, 64):
        for x in range(10, 54):
            dx = (x - cx) / 15.0
            if y < 33:
                dy = (33.0 - y) / 11.5
                r_in = dx * dx + dy * dy
            else:
                r_in = dx * dx
            in_door = (r_in <= 1.0) and (y >= 22)

            dx_f = (x - cx) / 20.5
            if y < 33:
                dy_f = (33.0 - y) / 15.0
                r_fr = dx_f * dx_f + dy_f * dy_f
            else:
                r_fr = dx_f * dx_f
            in_frame = (r_fr <= 1.0) and (y >= 18)

            if in_door:
                # Warm inviting oak shop planks
                plank_seam = (x in (22, 31, 32, 41)) if variant == "double" else (x in (22, 28, 35, 41))
                grain = math.sin(y * 0.45 + (x // 7) * 1.7) * 0.05
                lit = 0.96 - 0.14 * ((x - 16) / 32.0) - 0.18 * ((y - 22) / 42.0) + grain
                if r_in > 0.82 or y <= 24:
                    lit *= 0.68
                if variant == "barred":
                    base = (82, 58, 42)
                elif variant == "double":
                    base = (132, 84, 48)
                else:
                    base = (120, 76, 44)
                m = lit * (0.58 if plank_seam else 1.0)
                if variant == "double" and x in (31, 32):
                    m *= 0.52
                px[x, y] = (clamp_u8(base[0] * m), clamp_u8(base[1] * m), clamp_u8(base[2] * m), 255)
            elif in_frame:
                # Cool-slate chiseled voussoir arch stones matching granite_wall1!
                if y < 33:
                    ang = math.atan2(33.0 - y, x - cx)
                    joint = abs((ang * 5.0 / math.pi) - round(ang * 5.0 / math.pi)) < 0.08
                else:
                    joint = ((y - 33) % 10 == 0)
                outer = (r_fr > 0.89)
                inner_bevel = (r_in < 1.20)
                lit = 1.08 if x < cx else 0.82
                lit *= 1.0 - 0.16 * ((y - 18) / 46.0)
                if outer:
                    m = 0.40
                elif joint:
                    m = 0.48
                elif inner_bevel:
                    m = lit * 1.14
                else:
                    m = lit * (0.94 + 0.06 * (((x * 13 + y * 7) % 5) / 4.0))
                if variant == "barred":
                    px[x, y] = (clamp_u8(94 * m), clamp_u8(94 * m), clamp_u8(102 * m), 255)
                else:
                    px[x, y] = (clamp_u8(108 * m), clamp_u8(109 * m), clamp_u8(116 * m), 255)

    # Bottom weathered stone threshold step (y=60..63)
    for y in range(60, 64):
        for x in range(11, 53):
            m = 1.08 if y == 60 else (0.76 if y == 63 else 0.92)
            px[x, y] = (clamp_u8(106 * m), clamp_u8(107 * m), clamp_u8(114 * m), 255)

    # Wrought-iron hinge straps & rivets
    for sy in (34, 35, 36, 50, 51, 52):
        hi = 1.24 if sy in (34, 50) else (0.68 if sy in (36, 52) else 1.0)
        for x in range(17, 47):
            if variant == "double" and 29 <= x <= 34:
                continue
            px[x, sy] = (clamp_u8(56 * hi), clamp_u8(60 * hi), clamp_u8(68 * hi), 255)
        if sy in (35, 51):
            for rx in (20, 26, 37, 43):
                px[rx, sy] = (142, 150, 162, 255)

    # Warm brass ring handle
    handles = [(27, 43), (36, 43)] if variant == "double" else [(40, 43)]
    for hx, hy in handles:
        for dy in range(-3, 4):
            for dx in range(-2, 3):
                dist = math.hypot(dx, dy)
                if 1.1 <= dist <= 2.6:
                    lit = 1.15 if dy < 0 else 0.76
                    px[hx + dx, hy + dy] = (clamp_u8(216 * lit), clamp_u8(176 * lit), clamp_u8(76 * lit), 255)

    # Warm glowing lantern transom window in upper arch (distinguishes warm town shop from dungeon door!)
    if variant != "barred":
        for y in range(23, 30):
            for x in range(25, 39):
                if (x - cx) ** 2 / 46.0 + (y - 30.0) ** 2 / 48.0 <= 1.0:
                    if x in (31, 32) or y == 29:
                        px[x, y] = (46, 42, 46, 255)
                    else:
                        t = (y - 23) / 7.0
                        px[x, y] = (clamp_u8(248 - 20 * t), clamp_u8(210 - 36 * t), clamp_u8(116 - 30 * t), 255)

    # Crossed planks for barred door
    if variant == "barred":
        for y in range(24, 59):
            for x in range(13, 51):
                d1 = abs((y - 42) - 0.62 * (x - 32))
                d2 = abs((y - 42) + 0.62 * (x - 32))
                if d1 <= 2.9 or d2 <= 2.9:
                    edge = (d1 > 2.0 and d2 > 2.0)
                    c = (68, 48, 32) if edge else (132, 94, 58)
                    px[x, y] = (c[0], c[1], c[2], 255)
        for nx, ny in [(17, 32), (47, 52), (17, 52), (47, 32), (32, 42)]:
            px[nx, ny] = (158, 166, 178, 255)

    return apply_tinted_outline_hard(img)


def _build_hanging_shop_sign(
    icon_img: Optional[Image.Image],
    *,
    accent_rgb: Tuple[int, int, int] = (188, 152, 82),
    elven_tree: bool = False,
) -> Image.Image:
    """
    Compact, wall-mounted medieval hanging shop plaque (or Shatur mossy wood plaque).
    Intentionally sized cleanly (~34x34 centered in 64x64) so the stone ashlar wall
    shows naturally all around it, matching the oak tone of shop_door.png and casting
    a soft wall drop shadow behind the plaque!
    """
    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = img.load()

    if elven_tree:
        # Compact carved heartwood oval plaque hung from leafy emerald vine (x=15..48, y=16..50)
        for x in range(16, 48):
            vy = int(13 + 1.8 * math.sin(x * 0.28))
            px[x, vy] = (46, 98, 44, 255)
            px[x, vy + 1] = (28, 66, 30, 255)
        for hx in (23, 40):
            for y in range(14, 20):
                px[hx, y] = (54, 112, 48, 255)
        # Soft wall drop shadow
        for y in range(21, 52):
            for x in range(17, 50):
                if ((x - 33.0) / 16.5) ** 2 + ((y - 36.5) / 15.0) ** 2 <= 1.0:
                    px[x, y] = (12, 12, 18, 95)
        # Heartwood oval
        body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        bpx = body.load()
        for y in range(18, 50):
            for x in range(15, 49):
                dx = (x - 31.5) / 16.5
                dy = (y - 34.0) / 15.5
                r2 = dx * dx + dy * dy
                if r2 > 1.0:
                    continue
                if r2 > 0.74:
                    m = 1.06 - 0.22 * (dx + dy) * 0.5
                    bpx[x, y] = (clamp_u8(84 * m), clamp_u8(102 * m), clamp_u8(56 * m), 255)
                else:
                    m = 0.94 - 0.14 * (dx * 0.5 + dy * 0.5)
                    bpx[x, y] = (clamp_u8(78 * m), clamp_u8(56 * m), clamp_u8(38 * m), 255)
        for lx, ly in [(19, 19), (44, 19)]:
            for dy in range(-2, 3):
                for dx in range(-3, 4):
                    if dx * dx / 9.0 + dy * dy / 5.0 <= 1.0:
                        lit = 1.14 if dy < 0 else 0.78
                        bpx[lx + dx, ly + dy] = (clamp_u8(62 * lit), clamp_u8(136 * lit), clamp_u8(54 * lit), 255)
        body = apply_tinted_outline_hard(body)
        img.alpha_composite(body)
        if icon_img is not None:
            fitted = _fit_sprite_crisp(icon_img, 24, 24)
            img.alpha_composite(fitted, (20, 22))
        return img

    # Medieval wall-mounted wrought-iron bracket + warm oak hanging plaque (matches shop_door!)
    # 1. Subtle wall drop shadow behind bracket & plaque so it sits off the stone wall in 3D
    for y in range(21, 52):
        for x in range(17, 51):
            px[x, y] = (12, 12, 18, 105)

    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    bpx = body.load()

    # 2. Compact wrought-iron wall mount crossbar (y=12..14, x=14..50) + end finials
    for y in range(12, 15):
        hi = 1.24 if y == 12 else (0.68 if y == 14 else 1.0)
        for x in range(14, 50):
            bpx[x, y] = (clamp_u8(60 * hi), clamp_u8(64 * hi), clamp_u8(74 * hi), 255)
    for fx in (14, 49):
        for y in range(11, 17):
            bpx[fx, y] = (52, 56, 66, 255)
    # Two short iron chain links connecting bracket to plaque (y=15..18)
    for cx in (22, 41):
        for y in range(15, 19):
            c = (112, 118, 128, 255) if (y % 2 == 0) else (56, 60, 70, 255)
            bpx[cx, y] = c
            bpx[cx + 1, y] = (40, 44, 52, 255)

    # 3. Compact warm dark-oak plaque (x=15..48, y=19..49 — 34x31px, leaves stone wall visible!)
    for y in range(19, 50):
        for x in range(15, 49):
            # Subtle notched medieval signboard corners
            if (x in (15, 48) and y in (19, 49)):
                continue
            is_trim = (x <= 17 or x >= 46 or y <= 21 or y >= 47)
            if is_trim:
                # Forged dark-iron frame trim (matches door hinge straps & stone walls!)
                top_lit = (y <= 21 or x <= 17)
                m = 1.18 if top_lit else 0.70
                if x in (17, 46) or y in (21, 47):
                    m *= 0.68
                bpx[x, y] = (clamp_u8(66 * m), clamp_u8(68 * m), clamp_u8(76 * m), 255)
            else:
                # Warm weathered oak planks matching shop_door.png!
                plank = (y in (29, 39))
                grain = 0.04 * math.sin(x * 0.30 + (y // 10) * 1.9)
                lit = 0.96 - 0.14 * ((x - 18) / 28.0) - 0.16 * ((y - 22) / 26.0) + grain
                m = lit * (0.76 if plank else 1.0)
                bpx[x, y] = (clamp_u8(94 * m), clamp_u8(64 * m), clamp_u8(42 * m), 255)

    # Subtle bronze corner studs
    for rx, ry in [(16, 20), (47, 20), (16, 48), (47, 48)]:
        bpx[rx, ry] = (176, 152, 98, 255)

    body = apply_tinted_outline_hard(body)
    img.alpha_composite(body)

    # 4. Centered crisp 24x24 item emblem inside the compact oak plaque
    if icon_img is not None:
        fitted = _fit_sprite_crisp(icon_img, 24, 24)
        sh = Image.new("RGBA", (24, 24), (0, 0, 0, 0))
        fpx = fitted.load()
        spx = sh.load()
        for y in range(24):
            for x in range(24):
                if fpx[x, y][3] >= 128:
                    spx[x, y] = (16, 12, 10, 155)
        img.alpha_composite(sh, (21, 24))
        img.alpha_composite(fitted, (20, 22))

    return img


# ─────────────────────────────────────────────────────────────────────────────
# 2. FACTION HERALDIC CRESTS (faction/ — all 14 at 128x128 RGBA)
# ─────────────────────────────────────────────────────────────────────────────

def _draw_heraldic_shield_base(
    primary: Tuple[int, int, int],
    secondary: Tuple[int, int, int],
    trim: Tuple[int, int, int],
    pattern: str = "halved",
) -> Image.Image:
    """Build a crisp 64x64 pixel-art medieval heraldic shield, then upscale 2x NEAREST to 128x128."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()

    for y in range(6, 59):
        for x in range(9, 55):
            # Heater shield silhouette
            if y < 32:
                half_w = 22.0 - 1.5 * ((y - 6) / 26.0)
            else:
                t = (y - 32) / 26.0
                half_w = 20.5 * math.sqrt(max(0.0, 1.0 - t * t * 0.96))
                if y > 54:
                    half_w = max(0.0, (58 - y) * 1.4)
            dx = abs(x - 31.5)
            if dx > half_w:
                continue
            # Slight concave top notches
            if y < 9 and 16 < x < 47 and y < 8:
                continue

            is_border = (dx >= half_w - 3.2) or (y <= 10) or (y >= 55)
            lit = 1.04 - 0.24 * ((x - 10) / 44.0) - 0.16 * ((y - 6) / 52.0)
            if is_border:
                bevel = 1.18 if (x < 32 and y < 34) else 0.76
                m = lit * bevel
                px[x, y] = (clamp_u8(trim[0] * m), clamp_u8(trim[1] * m), clamp_u8(trim[2] * m), 255)
            else:
                # Field division
                if pattern == "quartered":
                    use_sec = ((x < 32) ^ (y < 32))
                elif pattern == "diagonal":
                    use_sec = ((x - 32) + (y - 32) > 0)
                elif pattern == "chevron":
                    use_sec = abs((y - 34) - abs(x - 32) * 0.65) < 5.5
                elif pattern == "radial":
                    use_sec = math.hypot(x - 31.5, y - 30.0) < 12.5
                elif pattern == "stripes":
                    use_sec = ((x // 6) % 2 == 0)
                else:
                    use_sec = (x >= 32)
                base = secondary if use_sec else primary
                # Subtle metal sheen + inner edge shadow
                inner_edge = (dx >= half_w - 4.6) or (y == 11)
                m = lit * (0.72 if inner_edge else 1.0)
                px[x, y] = (clamp_u8(base[0] * m), clamp_u8(base[1] * m), clamp_u8(base[2] * m), 255)

    return im


def _draw_faction_emblem(im: Image.Image, emblem: str, color: Tuple[int, int, int], hi: Tuple[int, int, int]) -> None:
    """Draw crisp pixel-art central heraldic charge on a 64x64 shield."""
    px = im.load()

    def put(x: int, y: int, c: Tuple[int, int, int]) -> None:
        if 12 <= x <= 51 and 12 <= y <= 54:
            px[x, y] = (c[0], c[1], c[2], 255)

    def disc(cx: float, cy: float, r: float, c: Tuple[int, int, int]) -> None:
        for y in range(int(cy - r) - 1, int(cy + r) + 2):
            for x in range(int(cx - r) - 1, int(cx + r) + 2):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                    put(x, y, c)

    def seg(x0: float, y0: float, x1: float, y1: float, rad: float, c: Tuple[int, int, int]) -> None:
        steps = max(2, int(math.hypot(x1 - x0, y1 - y0) * 2.5))
        for i in range(steps + 1):
            t = i / steps
            disc(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, rad, c)

    dark = (clamp_u8(color[0] * 0.35), clamp_u8(color[1] * 0.35), clamp_u8(color[2] * 0.35))

    if emblem == "crown_sword":
        # Allied Kingdoms: upright sword + royal crown
        seg(32, 16, 32, 49, 2.2, dark)
        seg(32, 17, 32, 48, 1.3, hi)
        seg(23, 38, 41, 38, 2.1, dark)
        seg(24, 38, 40, 38, 1.2, color)
        # Crown at top
        seg(22, 23, 42, 23, 2.0, dark)
        seg(23, 23, 41, 23, 1.3, color)
        for cx in (23, 32, 41):
            seg(cx, 23, cx, 17, 1.4, hi)
            disc(cx, 16, 1.4, hi)
    elif emblem == "arcane_star":
        # Angolwen: 8-point arcane star + glowing core
        for ang in range(0, 360, 45):
            r = 14.5 if (ang % 90 == 0) else 10.0
            ex = 32 + r * math.cos(math.radians(ang))
            ey = 31 + r * math.sin(math.radians(ang))
            seg(32, 31, ex, ey, 2.0, dark)
            seg(32, 31, ex, ey, 1.1, hi if (ang % 90 == 0) else color)
        disc(32, 31, 4.2, dark)
        disc(32, 31, 3.0, hi)
    elif emblem == "orb_rings":
        # Conclave: alchemical ringed orb
        for ang in range(0, 360, 6):
            a = math.radians(ang)
            disc(32 + 12 * math.cos(a), 31 + 5.5 * math.sin(a), 1.4, dark)
            disc(32 + 5.5 * math.cos(a), 31 + 12 * math.sin(a), 1.4, dark)
        for ang in range(0, 360, 6):
            a = math.radians(ang)
            disc(32 + 12 * math.cos(a), 31 + 5.5 * math.sin(a), 0.9, color)
            disc(32 + 5.5 * math.cos(a), 31 + 12 * math.sin(a), 0.9, color)
        disc(32, 31, 6.2, dark)
        disc(32, 31, 5.0, hi)
    elif emblem == "demon_horns":
        # Fearscape: horned demonic skull/sigil
        seg(22, 16, 19, 25, 2.3, dark)
        seg(42, 16, 45, 25, 2.3, dark)
        seg(19, 25, 25, 31, 2.4, dark)
        seg(45, 25, 39, 31, 2.4, dark)
        seg(22, 16, 19, 25, 1.4, hi)
        seg(42, 16, 45, 25, 1.4, hi)
        seg(19, 25, 25, 31, 1.5, color)
        seg(45, 25, 39, 31, 1.5, color)
        disc(32, 34, 8.2, dark)
        disc(32, 34, 6.8, color)
        disc(28, 33, 1.8, (255, 232, 110))
        disc(36, 33, 1.8, (255, 232, 110))
        seg(32, 40, 32, 48, 2.0, hi)
    elif emblem == "hammer_anvil":
        # Iron Throne: dwarven hammer over anvil
        seg(32, 17, 32, 46, 2.2, dark)
        seg(32, 18, 32, 45, 1.3, color)
        for y in range(18, 28):
            for x in range(21, 43):
                put(x, y, dark if (x in (21, 42) or y in (18, 27)) else (hi if y < 22 else color))
        for y in range(41, 49):
            w = 13 if y < 44 else 9
            for x in range(32 - w, 32 + w):
                put(x, y, dark if y in (41, 48) else (color if y < 45 else dark))
    elif emblem == "hourglass":
        # Point Zero: chronomancy hourglass
        seg(21, 17, 43, 17, 2.0, dark)
        seg(21, 46, 43, 46, 2.0, dark)
        seg(22, 17, 42, 17, 1.2, hi)
        seg(22, 46, 42, 46, 1.2, hi)
        seg(23, 18, 41, 45, 2.0, dark)
        seg(41, 18, 23, 45, 2.0, dark)
        seg(24, 19, 40, 44, 1.2, color)
        seg(40, 19, 24, 44, 1.2, color)
        disc(32, 31.5, 2.6, hi)
    elif emblem == "cursed_eye":
        # Rhalore: crimson arcane slit eye
        for y in range(21, 42):
            for x in range(17, 48):
                dx = (x - 32.0) / 14.0
                dy = (y - 31.0) / 8.5
                if dx * dx + dy * dy <= 1.0:
                    edge = dx * dx + dy * dy > 0.72
                    put(x, y, dark if edge else color)
        disc(32, 31, 5.2, hi)
        seg(32, 26, 32, 36, 1.2, (18, 10, 16))
    elif emblem == "sun_spire":
        # Shalore: golden elven spire & radiant crown
        seg(32, 14, 32, 48, 2.4, dark)
        seg(32, 15, 32, 47, 1.4, hi)
        seg(25, 26, 32, 16, 1.6, color)
        seg(39, 26, 32, 16, 1.6, color)
        seg(22, 35, 32, 25, 1.6, color)
        seg(42, 35, 32, 25, 1.6, color)
        disc(32, 29, 4.0, hi)
    elif emblem == "spider_web":
        # Spidre: arachnid silhouette + web spokes
        for ang in range(0, 360, 45):
            a = math.radians(ang)
            seg(32, 31, 32 + 15 * math.cos(a), 31 + 15 * math.sin(a), 0.9, dark)
        disc(32, 35, 5.8, dark)
        disc(32, 35, 4.5, color)
        disc(32, 26, 3.8, dark)
        disc(32, 26, 2.8, hi)
        for s in (-1, 1):
            for ly in (-5, -1, 3, 7):
                seg(32 + s * 3, 30 + ly * 0.4, 32 + s * 13, 28 + ly * 1.4, 1.1, hi)
    elif emblem == "blazing_sun":
        # Sunwall: radiant 12-ray blazing sun
        for ang in range(0, 360, 30):
            a = math.radians(ang)
            r = 15.0 if (ang % 60 == 0) else 11.5
            seg(32, 31, 32 + r * math.cos(a), 31 + r * math.sin(a), 1.9, dark)
            seg(32, 31, 32 + r * math.cos(a), 31 + r * math.sin(a), 1.1, hi)
        disc(32, 31, 7.2, dark)
        disc(32, 31, 5.8, color)
        disc(30, 29, 2.5, hi)
    elif emblem == "crossed_axes":
        # Targot: crossed battleaxes
        seg(21, 45, 43, 19, 2.0, dark)
        seg(43, 45, 21, 19, 2.0, dark)
        seg(22, 44, 42, 20, 1.1, color)
        seg(42, 44, 22, 20, 1.1, color)
        disc(23, 24, 5.0, dark)
        disc(23, 24, 3.8, hi)
        disc(41, 24, 5.0, dark)
        disc(41, 24, 3.8, hi)
    elif emblem == "leaf_bow":
        # Thalore: elven curved bow + arrow + leaf
        for i in range(25):
            t = (i / 24.0) * 2 - 1
            bx = 27 - 7.5 * (1 - t * t)
            by = 31 + 14.0 * t
            disc(bx, by, 1.8, dark)
            disc(bx, by, 1.0, color)
        seg(27, 17, 27, 45, 0.8, hi)
        seg(21, 31, 44, 31, 1.8, dark)
        seg(22, 31, 43, 31, 1.0, hi)
        seg(38, 27, 44, 31, 1.2, hi)
        seg(38, 35, 44, 31, 1.2, hi)
    elif emblem == "psionic_lotus":
        # The Way: psionic third-eye lotus
        for dx, dy in [(0, -9), (-8, -4), (8, -4), (-10, 4), (10, 4), (0, 8)]:
            seg(32, 32, 32 + dx, 32 + dy, 3.2, dark)
            seg(32, 32, 32 + dx, 32 + dy, 2.1, color)
        disc(32, 31, 5.5, dark)
        disc(32, 31, 4.2, hi)
        disc(32, 31, 1.8, (24, 62, 92))
    elif emblem == "antimagic_leaf":
        # Zigur: broken wand crossed by verdant nature shield/leaf
        seg(20, 43, 30, 33, 2.0, dark)
        seg(35, 28, 44, 19, 2.0, dark)
        seg(21, 42, 29, 34, 1.1, (162, 132, 96))
        seg(36, 27, 43, 20, 1.1, (162, 132, 96))
        # Verdant emerald leaf / slash
        seg(20, 20, 44, 44, 2.6, dark)
        seg(21, 21, 43, 43, 1.6, hi)
        disc(32, 32, 4.2, color)


FACTION_SPECS: Dict[str, Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], str, str, Tuple[int, int, int], Tuple[int, int, int]]] = {
    "allied-kingdoms": ((38, 72, 146), (26, 52, 114), (218, 182, 82), "quartered", "crown_sword", (236, 196, 84), (255, 240, 174)),
    "angolwen":        ((34, 54, 128), (52, 82, 166), (178, 194, 218), "radial", "arcane_star", (134, 212, 252), (236, 250, 255)),
    "conclave":        ((34, 96, 108), (24, 68, 82), (206, 164, 86), "chevron", "orb_rings", (224, 184, 92), (168, 244, 236)),
    "fearscape":       ((58, 22, 26), (92, 28, 24), (118, 72, 62), "diagonal", "demon_horns", (234, 92, 44), (255, 198, 84)),
    "iron-throne":     ((72, 76, 86), (52, 56, 64), (196, 148, 74), "halved", "hammer_anvil", (196, 202, 212), (242, 216, 142)),
    "point-zero":      ((52, 40, 108), (34, 28, 78), (222, 186, 94), "radial", "hourglass", (236, 198, 96), (198, 234, 255)),
    "rhalore":         ((92, 22, 44), (54, 16, 36), (146, 118, 134), "diagonal", "cursed_eye", (214, 58, 82), (252, 194, 126)),
    "shalore":         ((92, 48, 124), (62, 34, 94), (228, 192, 88), "chevron", "sun_spire", (238, 202, 92), (255, 242, 184)),
    "spidre":          ((34, 56, 42), (48, 30, 58), (112, 142, 102), "radial", "spider_web", (118, 212, 88), (192, 248, 142)),
    "sunwall":         ((184, 132, 34), (146, 94, 24), (240, 218, 132), "radial", "blazing_sun", (252, 222, 98), (255, 250, 212)),
    "targot":          ((112, 54, 34), (72, 38, 28), (168, 138, 98), "stripes", "crossed_axes", (206, 208, 214), (244, 224, 178)),
    "thalore":         ((36, 94, 52), (26, 68, 40), (186, 202, 172), "chevron", "leaf_bow", (174, 224, 112), (234, 248, 204)),
    "the-way":         ((36, 104, 132), (28, 72, 104), (184, 220, 236), "radial", "psionic_lotus", (134, 226, 248), (234, 252, 255)),
    "zigur":           ((66, 74, 68), (44, 58, 48), (144, 172, 126), "diagonal", "antimagic_leaf", (102, 184, 88), (186, 238, 144)),
}


def _build_faction_crest_128(name: str) -> Image.Image:
    pri, sec, trim, pat, emb, col, hi = FACTION_SPECS[name]
    im64 = _draw_heraldic_shield_base(pri, sec, trim, pat)
    _draw_faction_emblem(im64, emb, col, hi)
    im64 = apply_tinted_outline_hard(im64)
    return im64.resize((128, 128), Image.Resampling.NEAREST)


# ─────────────────────────────────────────────────────────────────────────────
# 3. FRAMED PORTRAIT MEDALLIONS & CLASS ICONS (128x128 & 32x32)
# ─────────────────────────────────────────────────────────────────────────────

def _build_framed_card_128(
    subject: Optional[Image.Image],
    *,
    bg_top: Tuple[int, int, int] = (34, 42, 58),
    bg_bot: Tuple[int, int, int] = (18, 20, 28),
    frame_rgb: Tuple[int, int, int] = (168, 138, 86),
    inset: int = 8,
    fill_ratio: float = 0.84,
) -> Image.Image:
    """Create a crisp 128x128 dark-fantasy beveled RPG portrait / class icon card (pixel-art crisp!)."""
    # Build frame at 64x64 and upscale 2x NEAREST so pixel bevels match 64x64 sprites!
    base64 = Image.new("RGBA", (64, 64), (0, 0, 0, 255))
    px = base64.load()
    in64 = max(3, inset // 2)

    for y in range(64):
        for x in range(64):
            # Rounded 2px outer corners
            if (x in (0, 63) and y in (0, 1, 62, 63)) or (y in (0, 63) and x in (0, 1, 62, 63)):
                px[x, y] = (0, 0, 0, 0)
                continue
            border_dist = min(x, 63 - x, y, 63 - y)
            if border_dist == 0:
                px[x, y] = (16, 14, 18, 255)
            elif border_dist < in64:
                # Ornate beveled metallic frame
                top_left = (x < 32 and y < 32) or (y < in64) or (x < in64)
                m = 1.18 if border_dist == 1 and top_left else (0.68 if border_dist == 1 else (0.94 if top_left else 0.78))
                if border_dist == in64 - 1:
                    m *= 0.52
                px[x, y] = (
                    clamp_u8(frame_rgb[0] * m),
                    clamp_u8(frame_rgb[1] * m),
                    clamp_u8(frame_rgb[2] * m),
                    255,
                )
            else:
                # Atmospheric vertical + radial vignette backdrop
                ty = (y - in64) / max(1.0, 63 - 2 * in64)
                rad = math.hypot((x - 31.5) / 28.0, (y - 28.0) / 28.0)
                c = lerp_rgb(bg_top, bg_bot, min(1.0, ty * 0.85 + rad * 0.35))
                # Subtle glow behind head/center
                glow = max(0.0, 1.0 - rad * 1.15) * 0.24
                px[x, y] = (
                    clamp_u8(c[0] + frame_rgb[0] * glow),
                    clamp_u8(c[1] + frame_rgb[1] * glow),
                    clamp_u8(c[2] + frame_rgb[2] * glow),
                    255,
                )

    # Corner studs on frame
    for sx, sy in [(2, 2), (61, 2), (2, 61), (61, 61)]:
        px[sx, sy] = (clamp_u8(frame_rgb[0] * 1.35), clamp_u8(frame_rgb[1] * 1.35), clamp_u8(frame_rgb[2] * 1.35), 255)

    card128 = base64.resize((128, 128), Image.Resampling.NEAREST)

    if subject is not None:
        inner = 128 - 2 * inset - 4
        box = max(32, int(round(inner * fill_ratio)))
        fitted = _fit_sprite_crisp(subject, box, box)
        # Subtle shadow behind character
        sh = Image.new("RGBA", (box, box), (0, 0, 0, 0))
        fpx = fitted.load()
        spx = sh.load()
        for y in range(box):
            for x in range(box):
                if fpx[x, y][3] >= 128:
                    spx[x, y] = (10, 10, 14, 145)
        ox = (128 - box) // 2
        oy = (128 - box) // 2 + 2
        card128.alpha_composite(sh, (ox + 2, oy + 3))
        card128.alpha_composite(fitted, (ox, oy))

    return card128


_SVG_BG_PATH_RE = re.compile(r'<path\s+d="M0 0h512v512H0z"\s*/?>')


def _rasterize_svg_alpha(svg_path: Path, inner_px: int) -> Image.Image:
    """Rasterize a game-icons.net SVG cleanly to an alpha mask at native resolution."""
    txt = svg_path.read_text(encoding="utf-8")
    stripped = _SVG_BG_PATH_RE.sub("", txt, count=1)
    proc = subprocess.run(
        ["/usr/bin/rsvg-convert", "-w", str(inner_px), "-h", str(inner_px)],
        input=stripped.encode("utf-8"),
        capture_output=True,
        check=True,
    )
    return Image.open(io.BytesIO(proc.stdout)).convert("RGBA").getchannel("A")


def _render_class_crest(
    svg_path: Path,
    size: int,
    *,
    bg_center: Tuple[int, int, int],
    bg_edge: Tuple[int, int, int],
    frame_rgb: Tuple[int, int, int],
    hi_rgb: Tuple[int, int, int],
    mid_rgb: Tuple[int, int, int],
    lo_rgb: Tuple[int, int, int],
    glow_rgb: Tuple[int, int, int],
) -> Image.Image:
    """Render a painted dark-fantasy RPG class crest medallion at native size (128 or 32)."""
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = im.load()

    border_w = 5 if size >= 96 else 2
    corner_cut = 3 if size >= 96 else 1
    cx = (size - 1) * 0.5
    cy = (size - 1) * 0.5
    max_r = size * 0.62

    # 1. Sculpted beveled dark-fantasy crest plate & atmospheric radial backdrop
    for y in range(size):
        for x in range(size):
            # Soft chamfered outer corners
            dx_c = min(x, size - 1 - x)
            dy_c = min(y, size - 1 - y)
            if dx_c + dy_c < corner_cut:
                continue
            bd = min(dx_c, dy_c)
            if bd == 0:
                px[x, y] = (14, 12, 18, 255)
            elif bd < border_w:
                # Metallic 3-tier bevel frame
                top_left = (y < border_w and x < size - y) or (x < border_w and y < size - x)
                if bd == 1:
                    m = 1.24 if top_left else 0.54
                elif bd == border_w - 1:
                    m = 0.48 if top_left else 0.88
                else:
                    m = 1.02 if top_left else 0.74
                # Subtle corner accent brightening on 128px plate
                if size >= 96 and (dx_c < 14 and dy_c < 14):
                    m *= 1.12
                px[x, y] = (
                    clamp_u8(frame_rgb[0] * m),
                    clamp_u8(frame_rgb[1] * m),
                    clamp_u8(frame_rgb[2] * m),
                    255,
                )
            else:
                r_norm = min(1.0, math.hypot(x - cx, y - cy * 0.96) / max_r)
                t = r_norm ** 1.15
                c = lerp_rgb(bg_center, bg_edge, t)
                # Subtle engraved inner medallion ring & brushed diagonal sheen on 128px
                if size >= 96:
                    dist_ring = abs(math.hypot(x - cx, y - cy) - (size * 0.415))
                    if dist_ring < 1.15:
                        c = (
                            clamp_u8(c[0] * 0.72 + frame_rgb[0] * 0.28),
                            clamp_u8(c[1] * 0.72 + frame_rgb[1] * 0.28),
                            clamp_u8(c[2] * 0.72 + frame_rgb[2] * 0.28),
                        )
                    sheen = 1.0 + 0.035 * math.sin((x - y) * 0.14)
                    c = (clamp_u8(c[0] * sheen), clamp_u8(c[1] * sheen), clamp_u8(c[2] * sheen))
                px[x, y] = (c[0], c[1], c[2], 255)

    # Corner metallic diamond rivets on 128px crest
    if size >= 96:
        for rx, ry in [(10, 10), (size - 11, 10), (10, size - 11), (size - 11, size - 11)]:
            for dy in range(-2, 3):
                for dx in range(-2, 3):
                    if abs(dx) + abs(dy) <= 2:
                        lit = 1.32 if (dx + dy < 0) else (0.58 if abs(dx) + abs(dy) == 2 else 0.96)
                        px[rx + dx, ry + dy] = (
                            clamp_u8(frame_rgb[0] * lit),
                            clamp_u8(frame_rgb[1] * lit),
                            clamp_u8(frame_rgb[2] * lit),
                            255,
                        )

    # 2. Native vector emblem alpha mask
    inner_px = int(round(size * (0.72 if size >= 96 else 0.76)))
    alpha_inner = _rasterize_svg_alpha(svg_path, inner_px)
    mask = Image.new("L", (size, size), 0)
    off = (size - inner_px) // 2
    mask.paste(alpha_inner, (off, off))

    # 3. Soft elemental glow behind emblem
    glow_rad = 6.5 if size >= 96 else 1.8
    glow_a = mask.filter(ImageFilter.GaussianBlur(radius=glow_rad))
    glow_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gpx = glow_layer.load()
    gapx = glow_a.load()
    glow_strength = 0.62 if size >= 96 else 0.50
    for y in range(border_w, size - border_w):
        for x in range(border_w, size - border_w):
            ga = gapx[x, y]
            if ga > 2:
                gpx[x, y] = (glow_rgb[0], glow_rgb[1], glow_rgb[2], clamp_u8(ga * glow_strength))
    im.alpha_composite(glow_layer)

    # 4. Crisp etched 3D drop shadow
    sh_dx, sh_dy = (2, 3) if size >= 96 else (1, 1)
    sh_a = mask.filter(ImageFilter.GaussianBlur(radius=1.6 if size >= 96 else 0.4))
    sh_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    spx = sh_layer.load()
    sapx = sh_a.load()
    for y in range(border_w, size - border_w):
        sy = y - sh_dy
        if sy < 0 or sy >= size:
            continue
        for x in range(border_w, size - border_w):
            sx = x - sh_dx
            if sx < 0 or sx >= size:
                continue
            sa = sapx[sx, sy]
            if sa > 4:
                spx[x, y] = (6, 5, 10, clamp_u8(sa * 0.82))
    im.alpha_composite(sh_layer)

    # 5. Painted metallic/elemental 3-stop vertical gradient + top-left edge bevel highlight
    bbox = mask.getbbox()
    y0, y1 = (bbox[1], bbox[3]) if bbox else (border_w, size - border_w)
    span_y = max(1.0, float(y1 - y0))
    mpx = mask.load()
    fg_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    fpx = fg_layer.load()

    for y in range(border_w, size - border_w):
        ty = max(0.0, min(1.0, (y - y0) / span_y))
        if ty < 0.48:
            base = lerp_rgb(hi_rgb, mid_rgb, ty / 0.48)
        else:
            base = lerp_rgb(mid_rgb, lo_rgb, (ty - 0.48) / 0.52)
        for x in range(border_w, size - border_w):
            a = mpx[x, y]
            if a == 0:
                continue
            # Directional top-left catchlight & bottom-right edge shading
            a_tl = mpx[x - 1, y - 1] if (x > 0 and y > 0) else 0
            a_br = mpx[x + 1, y + 1] if (x + 1 < size and y + 1 < size) else 0
            bevel = (a - a_tl) / 255.0 - 0.65 * ((a - a_br) / 255.0)
            if bevel > 0.08:
                r = clamp_u8(base[0] + (255 - base[0]) * min(0.55, bevel * 0.55))
                g = clamp_u8(base[1] + (255 - base[1]) * min(0.55, bevel * 0.55))
                b = clamp_u8(base[2] + (255 - base[2]) * min(0.55, bevel * 0.55))
            elif bevel < -0.08:
                k = max(0.55, 1.0 + bevel * 0.45)
                r, g, b = clamp_u8(base[0] * k), clamp_u8(base[1] * k), clamp_u8(base[2] * k)
            else:
                r, g, b = base
            fpx[x, y] = (r, g, b, a)

    im.alpha_composite(fg_layer)
    return im


def _build_class_icon_pair(
    svg_path: Path,
    bg_center: Tuple[int, int, int],
    bg_edge: Tuple[int, int, int],
    frame_rgb: Tuple[int, int, int],
    hi_rgb: Tuple[int, int, int],
    mid_rgb: Tuple[int, int, int],
    lo_rgb: Tuple[int, int, int],
    glow_rgb: Tuple[int, int, int],
) -> Tuple[Image.Image, Image.Image]:
    """Return (im128, im32) crisp painted dark-fantasy RPG class crest pair."""
    kw = dict(
        bg_center=bg_center, bg_edge=bg_edge, frame_rgb=frame_rgb,
        hi_rgb=hi_rgb, mid_rgb=mid_rgb, lo_rgb=lo_rgb, glow_rgb=glow_rgb,
    )
    return _render_class_crest(svg_path, 128, **kw), _render_class_crest(svg_path, 32, **kw)


# ─────────────────────────────────────────────────────────────────────────────
# 4. MELEE ATTACK VFX (attacks/attack_white_01..19.png — 64x64 pure white RGBA)
# ─────────────────────────────────────────────────────────────────────────────

def _build_attack_white(idx: int) -> Image.Image:
    """Crisp pixel-art white melee slash/thrust/claw/impact sprites (1..19).
    ToME tints `attacks/attack_white_*.png` at runtime, so RGB stays pure white (255,255,255)
    with sculpted pixel alpha bands for razor-sharp retro-fantasy hit feedback.
    """
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()

    def paint(x: int, y: int, a: int) -> None:
        if 0 <= x < 64 and 0 <= y < 64 and a > px[x, y][3]:
            px[x, y] = (255, 255, 255, clamp_u8(a))

    def slash_arc(cx: float, cy: float, r: float, a0: float, a1: float, thick: float, sweep_taper: bool = True) -> None:
        steps = 120
        for i in range(steps + 1):
            t = i / steps
            ang = math.radians(a0 + (a1 - a0) * t)
            # Taper sharply at ends, full in middle
            w = thick * (math.sin(t * math.pi) ** 0.75) if sweep_taper else thick
            px_c = cx + r * math.cos(ang)
            py_c = cy + r * math.sin(ang)
            ir = int(math.ceil(w + 1))
            for dy in range(-ir, ir + 1):
                for dx in range(-ir, ir + 1):
                    d = math.hypot(dx, dy)
                    if d <= w:
                        a = 255 if d <= w * 0.58 else (185 if d <= w * 0.85 else 110)
                        paint(int(round(px_c + dx)), int(round(py_c + dy)), a)

    def streak(x0: float, y0: float, x1: float, y1: float, thick: float) -> None:
        steps = 80
        for i in range(steps + 1):
            t = i / steps
            w = thick * (math.sin(t * math.pi) ** 0.65)
            cx = x0 + (x1 - x0) * t
            cy = y0 + (y1 - y0) * t
            ir = int(math.ceil(w + 1))
            for dy in range(-ir, ir + 1):
                for dx in range(-ir, ir + 1):
                    d = math.hypot(dx, dy)
                    if d <= w:
                        a = 255 if d <= w * 0.55 else 155
                        paint(int(round(cx + dx)), int(round(cy + dy)), a)

    if idx == 1:
        slash_arc(34, 34, 24, -140, -10, 4.2)
    elif idx == 2:
        slash_arc(30, 34, 24, -170, -40, 4.2)
    elif idx == 3:
        slash_arc(32, 30, 24, 15, 160, 4.0)
    elif idx == 4:
        slash_arc(32, 32, 23, -60, 95, 4.2)
    elif idx == 5:
        # Cross slash X
        streak(12, 12, 52, 52, 3.6)
        streak(52, 12, 12, 52, 3.2)
    elif idx == 6:
        # Double parallel diagonal slash
        slash_arc(34, 36, 22, -145, -20, 3.3)
        slash_arc(28, 30, 20, -145, -20, 2.4)
    elif idx == 7:
        # Triple claw rake (diagonal)
        streak(14, 16, 48, 42, 2.2)
        streak(11, 26, 51, 52, 2.6)
        streak(18, 10, 54, 34, 2.0)
    elif idx == 8:
        # Reverse triple claw rake
        streak(50, 16, 16, 42, 2.2)
        streak(53, 26, 13, 52, 2.6)
        streak(46, 10, 10, 34, 2.0)
    elif idx == 9:
        # Heavy cleave arc
        slash_arc(32, 36, 25, -165, 5, 5.4)
    elif idx == 10:
        # Piercing thrust horizontal
        streak(8, 32, 56, 32, 3.8)
        streak(26, 24, 52, 32, 2.0)
        streak(26, 40, 52, 32, 2.0)
    elif idx == 11:
        # Piercing thrust diagonal
        streak(10, 52, 54, 12, 4.0)
        streak(32, 16, 52, 14, 1.9)
        streak(46, 32, 52, 14, 1.9)
    elif idx == 12:
        # Starburst blunt impact
        for ang in range(0, 360, 45):
            r = 24 if (ang % 90 == 0) else 17
            a = math.radians(ang)
            streak(32, 32, 32 + r * math.cos(a), 32 + r * math.sin(a), 2.8)
    elif idx == 13:
        # Shockwave impact ring + sparks
        slash_arc(32, 32, 20, 0, 360, 2.8, sweep_taper=False)
        for ang in range(20, 360, 60):
            a = math.radians(ang)
            streak(32 + 12 * math.cos(a), 32 + 12 * math.sin(a), 32 + 27 * math.cos(a), 32 + 27 * math.sin(a), 1.8)
    elif idx == 14:
        # Whirlwind dual crescent
        slash_arc(32, 32, 22, -135, 25, 3.8)
        slash_arc(32, 32, 22, 45, 205, 3.8)
    elif idx == 15:
        # Vertical overhead chop
        streak(32, 6, 32, 58, 4.2)
        slash_arc(22, 32, 18, -55, 55, 2.2)
    elif idx == 16:
        # Crescent uppercut
        slash_arc(26, 32, 22, -80, 75, 4.4)
    elif idx == 17:
        # Twin fang bite / chomp
        slash_arc(32, 44, 22, -145, -35, 3.2)
        slash_arc(32, 20, 22, 35, 145, 3.2)
        for fx in (22, 32, 42):
            streak(fx, 18, fx, 27, 1.8)
            streak(fx, 46, fx, 37, 1.8)
    elif idx == 18:
        # Diagonal crescent + sparks
        slash_arc(36, 28, 23, 100, 245, 4.2)
        streak(16, 46, 24, 54, 1.6)
        streak(44, 12, 54, 18, 1.6)
    else:
        # Heavy cross-star finisher
        slash_arc(32, 32, 24, -155, -15, 4.0)
        slash_arc(32, 32, 24, 25, 165, 4.0)
        streak(14, 32, 50, 32, 2.6)

    return im


# ─────────────────────────────────────────────────────────────────────────────
# 5. DOODADS (doodad/table.png & doodad/table_blood.png — 64x64)
# ─────────────────────────────────────────────────────────────────────────────

def _build_table(bloody: bool = False) -> Image.Image:
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 53, 25, 6, alpha_core=115)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    # Tabletop (x=8..55, y=18..38)
    for y in range(18, 39):
        for x in range(8, 56):
            plank = y in (24, 31)
            edge = (y in (18, 38) or x in (8, 55))
            lit = 1.06 - 0.16 * ((x - 8) / 48.0) - 0.14 * ((y - 18) / 21.0)
            m = lit * (0.68 if edge else (0.76 if plank else 1.0))
            px[x, y] = (clamp_u8(136 * m), clamp_u8(92 * m), clamp_u8(54 * m), 255)
    # Front bevel apron (y=39..43)
    for y in range(39, 44):
        for x in range(9, 55):
            m = 0.66 - 0.08 * ((y - 39) / 4.0)
            px[x, y] = (clamp_u8(116 * m), clamp_u8(76 * m), clamp_u8(44 * m), 255)
    # 4 sturdy timber legs
    for lx in (11, 49):
        for y in range(43, 56):
            for dx in range(4):
                m = 0.85 if dx < 2 else 0.58
                px[lx + dx, y] = (clamp_u8(102 * m), clamp_u8(66 * m), clamp_u8(38 * m), 255)
    # Cross stretcher bar
    for y in range(49, 52):
        for x in range(15, 49):
            px[x, y] = (74, 48, 28, 255)

    if bloody:
        # Dark crimson ritual stains & drips on table
        for y in range(20, 46):
            for x in range(14, 50):
                d1 = math.hypot((x - 28) / 11.0, (y - 28) / 7.5)
                d2 = math.hypot((x - 41) / 6.5, (y - 33) / 5.5)
                drip = (x in (24, 25, 37) and 36 <= y <= 45)
                if (d1 < 0.92 and y <= 38) or (d2 < 0.88 and y <= 38) or drip:
                    hi = 1.18 if d1 < 0.45 else 0.82
                    px[x, y] = (clamp_u8(152 * hi), clamp_u8(20 * hi), clamp_u8(24 * hi), 255)
    else:
        # Neat parchment sheet + inkpot on clean table
        for y in range(22, 33):
            for x in range(20, 35):
                c = (218, 204, 168) if (x > 21 and y > 23) else (188, 172, 134)
                if y in (25, 28, 30) and 23 <= x <= 32:
                    c = (118, 98, 72)
                px[x, y] = (c[0], c[1], c[2], 255)
        for y in range(23, 29):
            for x in range(39, 44):
                px[x, y] = (46, 52, 72, 255)

    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


# ─────────────────────────────────────────────────────────────────────────────
# 6. CELESTIAL STARS / PLANET SPHERE MAPS (stars/*.png — 256x256 RGB)
# ─────────────────────────────────────────────────────────────────────────────

def _build_star_sphere_256(name: str) -> Image.Image:
    """Seamless 256x256 equirectangular-friendly procedural pixel planet/moon/sun texture."""
    W, H = 256, 256
    im = Image.new("RGB", (W, H), (0, 0, 0))
    px = im.load()

    palettes = {
        "eyal":        [(24, 62, 118), (36, 94, 148), (62, 128, 72), (118, 136, 78), (222, 232, 238)],
        "avalon":      [(38, 48, 86), (58, 78, 132), (88, 124, 152), (156, 188, 206), (228, 238, 248)],
        "kolal":       [(86, 46, 36), (132, 72, 48), (176, 108, 66), (212, 154, 96), (236, 204, 156)],
        "luxam":       [(108, 98, 122), (146, 138, 162), (186, 182, 202), (220, 218, 234), (246, 244, 252)],
        "moon1":       [(68, 72, 82), (104, 108, 118), (142, 146, 156), (178, 182, 192), (212, 216, 224)],
        "ponx":        [(54, 86, 62), (82, 126, 78), (124, 162, 92), (172, 194, 118), (222, 232, 178)],
        "sun_surface": [(166, 54, 14), (218, 96, 22), (246, 154, 38), (255, 214, 88), (255, 248, 196)],
    }
    pal = palettes[name]
    seed = sum(ord(ch) * (i + 1) for i, ch in enumerate(name))

    # Quantize to 2x2 pixel blocks for subtle crisp pixel-art texture
    for y in range(0, H, 2):
        ty = y / float(H)
        lat = abs(ty - 0.5) * 2.0
        for x in range(0, W, 2):
            ang = (x / float(W)) * 2.0 * math.pi
            # Seamless periodic trig fBm
            v = (
                0.45 * math.sin(ang * 2 + ty * 6.0 + seed)
                + 0.30 * math.cos(ang * 3 - ty * 9.0 + seed * 0.7)
                + 0.20 * math.sin(ang * 5 + ty * 14.0 - seed * 0.4)
                + 0.12 * math.cos(ang * 8 + ty * 22.0 + seed * 1.3)
            )
            val = (v + 1.1) / 2.2
            if name == "eyal" and lat > 0.84:
                val = 0.95  # polar ice caps
            val = max(0.0, min(0.999, val))
            idx = min(len(pal) - 1, int(val * len(pal)))
            c = pal[idx]
            px[x, y] = c
            px[x + 1, y] = c
            px[x, y + 1] = c
            px[x + 1, y + 1] = c
    return im


# ─────────────────────────────────────────────────────────────────────────────
# MAIN ENTRYPOINT + ALIAS TABLES
# ─────────────────────────────────────────────────────────────────────────────

STORE_SIGN_SPECS: Dict[str, Tuple[str, Tuple[int, int, int], bool]] = {
    "store/shop_sign_armory.png":        ("object/plate_steel.png",      (184, 158, 96), False),
    "store/shop_sign_tanner.png":        ("object/leather_cured.png",    (176, 134, 84), False),
    "store/shop_sign_tailor.png":        ("object/robe_silk.png",        (164, 146, 188), False),
    "store/shop_sign_arcane_cloth.png":  ("object/robe_elvensilk.png",   (132, 168, 212), False),
    "store/shop_sign_swordsmith.png":    ("object/sword_steel.png",      (188, 166, 108), False),
    "store/shop_sign_knives.png":        ("object/dagger_steel.png",     (168, 162, 152), False),
    "store/shop_sign_axesmith.png":      ("object/2haxe_steel.png",      (184, 136, 94), False),
    "store/shop_sign_macesmith.png":     ("object/2hmace_steel.png",     (184, 152, 92), False),
    "store/shop_sign_bows.png":          ("object/longbow_yew.png",      (154, 174, 102), False),
    "store/shop_sign_bows_slings.png":   ("object/sling_cured.png",      (164, 168, 104), False),
    "store/shop_sign_staves.png":        ("object/staff_yew.png",        (146, 158, 206), False),
    "store/shop_sign_staves_wands.png":  ("object/wand_yew.png",         (156, 150, 210), False),
    "store/shop_sign_alchemist.png":     ("object/potion-0x0.png",       (194, 126, 126), False),
    "store/shop_sign_herbalist.png":     ("object/rune_green.png",       (118, 178, 108), False),
    "store/shop_sign_library.png":       ("object/scroll-lore.png",      (196, 168, 104), False),
    "store/shop_sign_runemaster.png":    ("object/rune_blue.png",        (124, 166, 218), False),
    "store/shop_sign_jewelry.png":       ("object/ruby.png",             (212, 172, 94), False),
    "store/shop_sign_rings.png":         ("object/ring_gold.png",        (218, 184, 92), False),
    "store/shop_sign_utility_store.png": ("object/lite_brass.png",       (198, 162, 88), False),
    "store/shop_sign_trainer.png":       ("object/shield_steel.png",     (186, 148, 86), False),
    "store/shop_sign_urthols_emporium.png": ("object/chest1.png",        (222, 184, 86), False),
    # Shatur Elven Tree Signs
    "store/tree_plate_sign.png":         ("object/plate_dsteel.png",     (128, 168, 102), True),
    "store/tree_leather_sign.png":       ("object/leather_cured.png",    (128, 168, 102), True),
    "store/tree_leaves_sign.png":        ("object/rune_green.png",       (128, 168, 102), True),
    "store/tree_mace_sign.png":          ("object/2hmace_steel.png",     (128, 168, 102), True),
    "store/tree_sword_sign.png":         ("object/sword_steel.png",      (128, 168, 102), True),
    "store/tree_bow_sign.png":           ("object/longbow_elvenwood.png",(128, 168, 102), True),
}

# Exact aliases for all named town shops in Shockbolt/store/
STORE_EXACT_ALIASES: Dict[str, str] = {
    "store/shop_sign_dalas_far_reaching.png":      "store/shop_sign_bows.png",
    "store/shop_sign_herks_cutting_edge.png":      "store/shop_sign_swordsmith.png",
    "store/shop_sign_hormans_plates.png":          "store/shop_sign_armory.png",
    "store/shop_sign_hormond_sons.png":            "store/shop_sign_armory.png",
    "store/shop_sign_impenetrable_plates.png":     "store/shop_sign_armory.png",
    "store/shop_sign_infused_leather.png":         "store/shop_sign_tanner.png",
    "store/shop_sign_mauling_brutes.png":          "store/shop_sign_macesmith.png",
    "store/shop_sign_million_cuts.png":            "store/shop_sign_knives.png",
    "store/shop_sign_natures_emporium.png":        "store/shop_sign_herbalist.png",
    "store/shop_sign_natures_punch.png":           "store/shop_sign_macesmith.png",
    "store/shop_sign_natures_reach.png":           "store/shop_sign_bows.png",
    "store/shop_sign_night_affairs.png":           "store/shop_sign_knives.png",
    "store/shop_sign_orc_cutters.png":             "store/shop_sign_axesmith.png",
    "store/shop_sign_quality_leather.png":         "store/shop_sign_tanner.png",
    "store/shop_sign_rabers_blunt_paradise.png":   "store/shop_sign_macesmith.png",
    "store/shop_sign_rilas_leather.png":           "store/shop_sign_tanner.png",
    "store/shop_sign_saras_herbal_infusions.png":  "store/shop_sign_herbalist.png",
    "store/shop_sign_slash_dash.png":              "store/shop_sign_swordsmith.png",
    "store/shop_sign_slice_dice.png":              "store/shop_sign_knives.png",
    "store/shop_sign_sooks_goodness.png":          "store/shop_sign_alchemist.png",
    "store/shop_sign_sooks_runes.png":             "store/shop_sign_runemaster.png",
    "store/shop_sign_toxar_alchemical_tailor.png": "store/shop_sign_tailor.png",
    "store/shop_sign_vortals_trees.png":           "store/shop_sign_axesmith.png",
    "store/shop_sign_yuleks_tools_of_night.png":   "store/shop_sign_knives.png",
}

# All 35 class-icons in ToME4:
# slug -> (game-icons SVG relpath, bg_center, bg_edge, frame_rgb, hi_rgb, mid_rgb, lo_rgb, glow_rgb)
CLASS_ICON_SPECS: Dict[str, Tuple[str, Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = {
    "bulwark":         ("delapouite/griffin-shield.svg",    (38, 58, 96),  (12, 16, 28), (198, 174, 114), (242, 246, 255), (168, 192, 224), (82, 104, 138),  (92, 162, 246)),
    "berserker":       ("lorc/battle-axe.svg",              (96, 30, 22),  (24, 9, 10),  (204, 132, 74),  (255, 228, 176), (236, 126, 62),  (148, 42, 24),   (255, 112, 42)),
    "archer":          ("delapouite/bow-arrow.svg",         (30, 74, 42),  (10, 22, 16), (176, 184, 106), (236, 248, 184), (144, 206, 98),  (64, 118, 52),   (126, 218, 92)),
    "arcane_blade":    ("lorc/rune-sword.svg",              (56, 38, 108), (16, 12, 34), (166, 156, 218), (238, 226, 255), (156, 126, 246), (78, 58, 164),   (152, 118, 255)),
    "brawler":         ("lorc/mailed-fist.svg",             (94, 52, 26),  (26, 14, 10), (212, 158, 86),  (255, 232, 172), (224, 156, 74),  (132, 72, 34),   (242, 162, 62)),
    "rogue":           ("lorc/cloak-dagger.svg",            (42, 48, 60),  (12, 14, 20), (156, 166, 178), (236, 242, 248), (162, 176, 192), (78, 88, 104),   (148, 184, 212)),
    "shadowblade":     ("lorc/curvy-knife.svg",             (54, 30, 82),  (14, 10, 24), (158, 134, 194), (236, 214, 255), (168, 112, 224), (82, 44, 128),   (166, 98, 236)),
    "marauder":        ("lorc/crossed-swords.svg",          (88, 38, 30),  (24, 10, 12), (196, 144, 88),  (255, 234, 194), (216, 142, 86),  (134, 58, 38),   (234, 124, 68)),
    "skirmisher":      ("delapouite/sling.svg",             (44, 76, 56),  (14, 24, 20), (184, 178, 116), (244, 240, 188), (168, 198, 118), (82, 114, 64),   (156, 212, 116)),
    "archmage":        ("lorc/magic-swirl.svg",             (28, 60, 118), (10, 18, 42), (152, 194, 236), (226, 248, 255), (104, 192, 255), (44, 98, 188),   (88, 188, 255)),
    "alchemist":       ("lorc/bubbling-flask.svg",          (84, 52, 22),  (26, 16, 10), (222, 180, 86),  (255, 244, 174), (242, 178, 64),  (156, 86, 24),   (252, 194, 68)),
    "necromancer":     ("delapouite/skull-staff.svg",       (46, 28, 66),  (14, 10, 22), (146, 168, 152), (226, 248, 232), (138, 204, 168), (62, 108, 92),   (108, 218, 162)),
    "sun_paladin":     ("lorc/winged-shield.svg",           (104, 74, 22), (32, 20, 8),  (242, 208, 98),  (255, 252, 204), (252, 206, 78),  (176, 116, 26),  (255, 214, 84)),
    "anorithil":       ("delapouite/crescent-staff.svg",    (42, 52, 108), (14, 16, 38), (222, 202, 124), (255, 248, 196), (178, 206, 255), (78, 102, 184),  (168, 202, 255)),
    "summoner":        ("lorc/wolf-head.svg",               (32, 82, 48),  (10, 24, 16), (154, 202, 114), (234, 252, 194), (132, 214, 112), (54, 126, 62),   (112, 224, 102)),
    "wyrmic":          ("delapouite/spiked-dragon-head.svg",(96, 44, 22),  (28, 12, 10), (222, 162, 78),  (255, 234, 156), (242, 138, 52),  (154, 52, 22),   (255, 132, 44)),
    "oozemancer":      ("delapouite/slime.svg",             (34, 84, 34),  (12, 26, 12), (142, 206, 98),  (222, 255, 156), (118, 224, 78),  (48, 128, 42),   (104, 236, 76)),
    "stone_warden":    ("delapouite/rock-golem.svg",        (72, 62, 50),  (22, 18, 16), (196, 164, 104), (242, 226, 194), (186, 158, 114), (104, 84, 58),   (208, 172, 104)),
    "reaver":          ("lorc/reaper-scythe.svg",           (88, 22, 38),  (26, 8, 14),  (192, 116, 128), (255, 212, 218), (228, 76, 98),   (132, 26, 44),   (236, 64, 88)),
    "corruptor":       ("lorc/pentagram-rose.svg",          (82, 20, 58),  (24, 8, 18),  (202, 112, 152), (255, 208, 238), (224, 78, 158),  (128, 28, 86),   (236, 72, 162)),
    "cursed":          ("lorc/claw-slashes.svg",            (84, 22, 26),  (22, 8, 10),  (182, 112, 108), (255, 206, 194), (226, 78, 68),   (126, 26, 26),   (236, 68, 56)),
    "doomed":          ("lorc/haunting.svg",                (44, 28, 68),  (12, 8, 22),  (156, 134, 186), (228, 214, 255), (154, 118, 218), (74, 48, 126),   (152, 104, 232)),
    "paradox_mage":    ("lorc/hourglass.svg",               (56, 44, 112), (16, 14, 38), (228, 202, 108), (255, 246, 192), (226, 186, 98),  (118, 92, 186),  (212, 182, 255)),
    "temporal_warden": ("skoll/pocket-watch.svg",           (46, 58, 104), (14, 18, 36), (218, 196, 118), (255, 246, 196), (216, 188, 108), (94, 118, 174),  (192, 214, 255)),
    "mindslayer":      ("lorc/brainstorm.svg",              (26, 82, 108), (10, 24, 38), (144, 216, 232), (224, 252, 255), (92, 214, 242),  (38, 118, 158),  (82, 218, 248)),
    "solipsist":       ("lorc/third-eye.svg",               (48, 64, 112), (16, 20, 40), (174, 212, 236), (236, 248, 255), (146, 196, 248), (68, 96, 168),   (138, 196, 255)),
    "adventurer":      ("lorc/compass.svg",                 (72, 60, 42),  (22, 18, 14), (208, 182, 114), (255, 244, 198), (224, 186, 102), (132, 98, 48),   (236, 196, 98)),
    "wanderer":        ("lorc/walking-boot.svg",            (54, 72, 52),  (16, 24, 18), (192, 174, 116), (246, 238, 196), (184, 196, 126), (92, 108, 62),   (174, 208, 126)),
    "demonologist":    ("lorc/horned-skull.svg",            (96, 24, 20),  (28, 8, 8),   (222, 112, 74),  (255, 218, 162), (242, 94, 52),   (144, 28, 18),   (255, 88, 42)),
    "doombringer":     ("lorc/flaming-claw.svg",            (104, 32, 18), (30, 10, 8),  (232, 128, 72),  (255, 236, 156), (252, 124, 44),  (162, 36, 16),   (255, 118, 34)),
    "possessor":       ("delapouite/ceremonial-mask.svg",   (42, 66, 96),  (14, 22, 34), (162, 208, 228), (232, 248, 255), (132, 202, 232), (58, 104, 144),  (118, 208, 246)),
    "gunslinger":      ("lorc/crossed-pistols.svg",         (78, 60, 40),  (24, 18, 14), (206, 170, 102), (252, 238, 196), (208, 166, 98),  (118, 84, 44),   (236, 178, 88)),
    "sawbutcher":      ("lorc/circular-sawblade.svg",       (86, 42, 32),  (26, 14, 12), (202, 142, 92),  (248, 234, 212), (204, 134, 96),  (124, 54, 38),   (232, 116, 68)),
    "psyshot":         ("delapouite/steampunk-goggles.svg", (44, 68, 106), (14, 22, 38), (166, 204, 232), (228, 248, 255), (118, 198, 248), (52, 102, 166),  (108, 202, 255)),
    "unknown":         ("lorc/uncertainty.svg",             (50, 46, 62),  (16, 14, 22), (156, 152, 172), (234, 232, 244), (168, 164, 186), (88, 86, 108),   (156, 152, 192)),
}

# Framed 128x128 Portrait Cards (races, key story NPCs, bosses & iconic scenes)
PORTRAIT_SPECS: Dict[str, Tuple[str, Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]]] = {
    # Player Races (M/F)
    "portrait/cornac_male.png":     ("player/cornac_male.png",     (46, 62, 86),  (20, 26, 38), (196, 168, 102)),
    "portrait/cornac_female.png":   ("player/cornac_female.png",   (52, 62, 88),  (22, 26, 40), (196, 168, 102)),
    "portrait/higher_male.png":     ("player/higher_male.png",     (48, 66, 96),  (20, 28, 44), (212, 188, 108)),
    "portrait/higher_female.png":   ("player/higher_female.png",   (52, 68, 98),  (22, 30, 46), (212, 188, 108)),
    "portrait/halfling_male.png":   ("player/halfling_male.png",   (48, 72, 50),  (20, 32, 24), (186, 162, 98)),
    "portrait/halfling_female.png": ("player/halfling_female.png", (52, 74, 54),  (22, 34, 26), (186, 162, 98)),
    "portrait/shalore_male.png":    ("player/shalore_male.png",    (68, 44, 92),  (28, 18, 42), (218, 188, 104)),
    "portrait/shalore_female.png":  ("player/shalore_female.png",  (72, 46, 96),  (30, 20, 44), (218, 188, 104)),
    "portrait/thalore_male.png":    ("player/thalore_male.png",    (38, 76, 48),  (16, 34, 22), (176, 194, 122)),
    "portrait/thalore_female.png":  ("player/thalore_female.png",  (42, 78, 52),  (18, 36, 24), (176, 194, 122)),
    "portrait/dwarf_male.png":      ("player/dwarf_male.png",      (74, 58, 46),  (32, 24, 20), (198, 158, 92)),
    "portrait/dwarf_female.png":    ("player/dwarf_female.png",    (76, 60, 48),  (34, 26, 22), (198, 158, 92)),
    "portrait/skeleton_male.png":   ("player/skeleton_male.png",   (44, 42, 58),  (18, 16, 26), (154, 158, 168)),
    "portrait/skeleton_female.png": ("player/skeleton_female.png", (48, 44, 62),  (20, 18, 28), (154, 158, 168)),
    "portrait/ghoul_male.png":      ("player/ghoul_male.png",      (48, 58, 42),  (20, 26, 18), (138, 156, 118)),
    "portrait/ghoul_female.png":    ("player/ghoul_female.png",    (52, 60, 46),  (22, 28, 20), (138, 156, 118)),
    # Key Story NPCs, Quest Givers & Bosses
    "portrait/humanoid_dwarf_norgan.png":                    ("npc/humanoid_dwarf_fighter.png",          (78, 56, 42),  (34, 24, 18), (206, 164, 92)),
    "portrait/humanoid_human_apprentice_mage.png":           ("npc/humanoid_human_apprentice_mage.png",  (40, 58, 96),  (18, 24, 44), (158, 188, 224)),
    "portrait/humanoid_human_linaniil_supreme_archmage.png": ("npc/humanoid_human_linaniil_supreme_archmage.png", (44, 68, 116), (18, 28, 52), (186, 214, 242)),
    "portrait/humanoid_human_high_sun_paladin_aeryn.png":    ("npc/humanoid_human_paladin.png",          (98, 76, 34),  (42, 32, 16), (236, 206, 104)),
    "portrait/humanoid_human_necromancer.png":               ("npc/humanoid_human_necromancer.png",      (52, 34, 68),  (20, 14, 30), (156, 146, 174)),
    "portrait/humanoid_human_lost_merchant.png":             ("npc/humanoid_human_guard.png",            (72, 60, 44),  (30, 24, 18), (208, 178, 98)),
    "portrait/humanoid_human_assassin_lord.png":             ("npc/humanoid_human_assassin.png",         (48, 36, 46),  (18, 14, 20), (168, 116, 116)),
    "portrait/humanoid_human_tannen.png":                    ("npc/humanoid_human_pyromancer.png",       (84, 44, 34),  (34, 18, 16), (208, 144, 88)),
    "portrait/humanoid_halfling_protector_myssil.png":       ("npc/humanoid_halfling_slinger.png",       (44, 76, 52),  (18, 34, 24), (156, 198, 126)),
    "portrait/humanoid_elf_limmir_the_jeweler.png":          ("npc/humanoid_elf_caster.png",             (56, 52, 92),  (24, 22, 42), (218, 192, 108)),
    "portrait/humanoid_elf_high_chronomancer_zemekkys.png":  ("player/class_chrono.png",                 (52, 46, 102), (22, 18, 46), (224, 198, 108)),
    "portrait/humanoid_shalore_grand_corruptor.png":         ("npc/humanoid_elf_dark_mage.png",          (82, 26, 44),  (34, 12, 20), (196, 112, 128)),
    "portrait/humanoid_naga_slasul.png":                     ("npc/humanoid_naga_myrmidon.png",          (34, 78, 94),  (14, 34, 46), (146, 204, 212)),
    "portrait/humanoid_orc_golbug_the_destroyer.png":        ("npc/humanoid_orc_warlord.png",            (84, 44, 32),  (36, 18, 14), (204, 134, 84)),
    "portrait/humanoid_yeek_yeek_wayist.png":                ("npc/humanoid_yeek_wayist.png",            (42, 82, 96),  (18, 36, 46), (162, 218, 228)),
    "portrait/the_master.png":                               ("npc/undead_skeleton_the_master.png",      (54, 28, 66),  (22, 12, 28), (178, 134, 204)),
    "portrait/dragon_water_ukllmswwik_the_wise.png":         ("npc/dragon_cold_ice_wyrm.png",            (36, 74, 108), (16, 32, 48), (156, 208, 238)),
    "portrait/half_dead_lumberjack.png":                     ("npc/humanoid_human_berserker.png",        (72, 42, 34),  (30, 18, 16), (178, 128, 92)),
    "portrait/shop_urthol_s_wondrous_emporium.png":          ("object/chest1.png",                       (76, 58, 34),  (32, 24, 14), (226, 192, 94)),
    "portrait/derth_attack_over.png":                        ("terrain/village_01.png",                  (54, 74, 96),  (24, 34, 44), (198, 178, 112)),
    "portrait/antimagic.png":                                ("faction/zigur.png",                       (46, 72, 52),  (18, 32, 24), (154, 198, 124)),
    "portrait/unknown.png":                                  ("object/mystery_relic.png",                (46, 44, 56),  (18, 18, 24), (158, 152, 168)),
    "portrait/win.png":                                      ("object/chalice_gold.png",                 (96, 76, 32),  (40, 30, 14), (242, 212, 108)),
}

# Exact aliases covering all remaining Shockbolt portrait/*.png files (80 total!)
PORTRAIT_EXACT_ALIASES: Dict[str, str] = {
    "portrait/allied-kingdoms.png": "faction/allied-kingdoms.png",
    "portrait/angolwen.png": "faction/angolwen.png",
    "portrait/iron-throne.png": "faction/iron-throne.png",
    "portrait/point-zero.png": "faction/point-zero.png",
    "portrait/shalore.png": "faction/shalore.png",
    "portrait/sunwall.png": "faction/sunwall.png",
    "portrait/thalore.png": "faction/thalore.png",
    "portrait/the-way.png": "faction/the-way.png",
    "portrait/zigur.png": "faction/zigur.png",
    "portrait/ardhungol_end.png": "portrait/derth_attack_over.png",
    "portrait/attune_mindstars.png": "portrait/antimagic.png",
    "portrait/command_staff.png": "portrait/humanoid_human_apprentice_mage.png",
    "portrait/control_orb_red.png": "portrait/unknown.png",
    "portrait/shertul_control_orb_blue.png": "portrait/unknown.png",
    "portrait/shertul_control_orb_greenish.png": "portrait/unknown.png",
    "portrait/cornac_female_redhair.png": "portrait/cornac_female.png",
    "portrait/giant_ogre_ogre_sentry.png": "portrait/humanoid_orc_golbug_the_destroyer.png",
    "portrait/horror_sher_tul_caldizar.png": "portrait/the_master.png",
    "portrait/horror_sher_tul_fortress_shadow.png": "portrait/unknown.png",
    "portrait/humanoid_elf_fillarel_aldaren.png": "portrait/shalore_female.png",
    "portrait/humanoid_female_sluttymaid.png": "portrait/cornac_female.png",
    "portrait/humanoid_male_sluttymaid.png": "portrait/cornac_male.png",
    "portrait/humanoid_halfling_agrimley_the_hermit.png": "portrait/halfling_male.png",
    "portrait/humanoid_human_fallen_sun_paladin_aeryn.png": "portrait/humanoid_human_high_sun_paladin_aeryn.png",
    "portrait/humanoid_human_fryjia_loren.png": "portrait/cornac_female.png",
    "portrait/humanoid_human_harno__herald_of_last_hope.png": "portrait/humanoid_human_lost_merchant.png",
    "portrait/humanoid_human_melnela.png": "portrait/cornac_female.png",
    "portrait/humanoid_human_meranas__herald_of_angolwen.png": "portrait/humanoid_human_apprentice_mage.png",
    "portrait/humanoid_human_rej_arkatis.png": "portrait/humanoid_human_assassin_lord.png",
    "portrait/humanoid_human_riala_shalarak.png": "portrait/humanoid_human_linaniil_supreme_archmage.png",
    "portrait/humanoid_human_shady_cornac_man.png": "portrait/cornac_male.png",
    "portrait/humanoid_human_sun_paladin_guren.png": "portrait/humanoid_human_high_sun_paladin_aeryn.png",
    "portrait/humanoid_human_valfred_loren.png": "portrait/cornac_male.png",
    "portrait/humanoid_naga_lady_zoisla_the_tidebringer.png": "portrait/humanoid_naga_slasul.png",
    "portrait/humanoid_orc_krogar.png": "portrait/humanoid_orc_golbug_the_destroyer.png",
    "portrait/humanoid_shalore_archmage_tarelion.png": "portrait/shalore_male.png",
    "portrait/humanoid_shalore_elandar.png": "portrait/humanoid_shalore_grand_corruptor.png",
    "portrait/humanoid_yaech_blood_master.png": "portrait/humanoid_yeek_yeek_wayist.png",
    "portrait/keepsake_berethh_encounter.png": "portrait/thalore_male.png",
    "portrait/keepsake_caravan_destroyed.png": "portrait/derth_attack_over.png",
    "portrait/keepsake_kyless_death.png": "portrait/cornac_male.png",
    "portrait/sage_kitty.png": "portrait/unknown.png",
    "portrait/tutorial.png": "portrait/cornac_male.png",
    "portrait/tutorial_human_female.png": "portrait/cornac_female.png",
    "portrait/tutorial_human_male.png": "portrait/cornac_male.png",
    "portrait/undead_giant_ryal.png": "portrait/the_master.png",
    "portrait/unknown_unknown_the_eidolon.png": "portrait/unknown.png",
}


def get_exact_aliases() -> Dict[str, str]:
    out: Dict[str, str] = {}
    out.update(STORE_EXACT_ALIASES)
    out.update(PORTRAIT_EXACT_ALIASES)
    return out


def get_patterns() -> List[Tuple[str, str]]:
    return [
        ("^shader_images/", "shader_images/magic_effect.png"),
        ("^object/candles_shader_", "object/candles_shader_01.png"),
        ("^object/candle_", "object/candles_shader_01.png"),
        ("^store/tree_", "store/tree_leaves_sign.png"),
        ("^store/shop_door.*barred", "store/shop_door_barred.png"),
        ("^store/shop_door2", "store/shop_door2.png"),
        ("^store/shop_door", "store/shop_door.png"),
        ("^store/", "store/shop_sign_utility_store.png"),
        ("^faction/", "faction/allied-kingdoms.png"),
        ("^doodad/.*blood", "doodad/table_blood.png"),
        ("^doodad/", "doodad/table.png"),
        ("^stars/", "stars/eyal.png"),
        ("^class%-icons/.*_32_bg", "class-icons/unknown_32_bg.png"),
        ("^class%-icons/", "class-icons/unknown_128_bg.png"),
    ]


def _build_aura_wings_64(variant: str = "fire") -> Image.Image:
    """64x64 alpha-masked ethereal wings/spikes for shader auras (particles_images/{wings,bloodwings,naturewings,spikes}.png)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    if variant == "spikes":
        # Radiating crystalline ice spikes around perimeter
        for y in range(2, 62):
            for x in range(2, 62):
                dx, dy = x - 31.5, y - 31.5
                r = math.hypot(dx, dy)
                if 10.0 <= r <= 30.0:
                    ang = math.atan2(dy, dx)
                    ray = abs(math.cos(ang * 6.0))
                    reach = 14.0 + 16.0 * (ray ** 2.6)
                    if r <= reach:
                        a = int(245 * (1.0 - max(0.0, (r - 12.0) / max(1.0, reach - 10.0)) ** 1.3))
                        px[x, y] = (230, 248, 255, clamp_u8(a))
        return im
    tint = (255, 255, 255)
    if variant == "blood":
        tint = (255, 195, 195)
    elif variant == "nature":
        tint = (210, 255, 210)
    for y in range(6, 56):
        for x in range(4, 60):
            dx = abs(x - 31.5)
            dy = y - 34.0
            if dx < 5.0:
                continue
            wing_y = -0.52 * dx + 0.008 * dx * dx
            dist = abs(dy - wing_y)
            span = 11.0 * math.sin(min(1.0, (dx - 4.0) / 26.0) * math.pi)
            if span > 1.0 and dist < span:
                feather = 0.78 + 0.22 * math.sin(dx * 0.75 + dy * 0.35)
                a = int(255 * (1.0 - (dist / span) ** 1.4) * feather)
                if a > 25:
                    px[x, y] = (tint[0], tint[1], tint[2], clamp_u8(a))
    return im


def _map_effect_cell_sdf(col: int, row: int, lx: float, ly: float) -> Optional[float]:
    """Exact 4x4 cell SDF matching game/modules/tome/data/gfx/shaders/target_fbo.frag."""
    if (col, row) == (0, 0):
        return math.hypot(lx - 64.0, ly - 64.0) - 32.0
    if (col, row) == (1, 0):
        return math.hypot(lx - 0.0, ly - 64.0) - 32.0
    if (col, row) == (2, 0):
        return 32.0 - ly
    if (col, row) == (3, 0):
        return lx - 32.0
    if (col, row) == (0, 1):
        return math.hypot(lx - 64.0, ly - 0.0) - 32.0
    if (col, row) == (1, 1):
        return math.hypot(lx - 0.0, ly - 0.0) - 32.0
    if (col, row) == (2, 1):
        return ly - 32.0
    if (col, row) == (3, 1):
        return 32.0 - lx
    if (col, row) == (0, 2):
        return 32.0 - math.hypot(lx - 64.0, ly - 64.0)
    if (col, row) == (1, 2):
        return 32.0 - math.hypot(lx - 0.0, ly - 64.0)
    if (col, row) == (2, 2):
        return min(math.hypot(lx - 0.0, ly - 0.0) - 32.0, math.hypot(lx - 64.0, ly - 64.0) - 32.0)
    if (col, row) == (3, 2):
        return min(math.hypot(lx - 64.0, ly - 0.0) - 32.0, math.hypot(lx - 0.0, ly - 64.0) - 32.0)
    if (col, row) == (0, 3):
        return 32.0 - math.hypot(lx - 64.0, ly - 0.0)
    if (col, row) == (1, 3):
        return 32.0 - math.hypot(lx - 0.0, ly - 0.0)
    if (col, row) == (2, 3):
        return -32.0  # full interior quad
    return None


SHADER_IMAGE_SPECS: Dict[str, Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], str]] = {
    # name -> (deep_rgb, mid_rgb, bright_rim_rgb, pattern_style)
    "water_effect1":              ((24, 96, 196),  (74, 182, 246),  (212, 246, 255), "waves1"),
    "water_effect2":              ((28, 108, 206), (86, 194, 252),  (224, 250, 255), "waves2"),
    "fire_effect":                ((168, 34, 12),  (242, 118, 24),  (255, 232, 116), "flames"),
    "ice_effect":                 ((48, 116, 184), (138, 214, 252), (238, 252, 255), "frost"),
    "poison_effect":              ((26, 98, 28),   (76, 198, 52),   (194, 252, 116), "bubbles"),
    "magic_effect":               ((66, 36, 152),  (148, 92, 244),  (226, 204, 255), "arcane"),
    "darkness_effect":            ((14, 10, 24),   (46, 28, 72),    (138, 92, 184),  "smoke"),
    "sun_effect":                 ((174, 112, 18), (246, 198, 52),  (255, 250, 186), "rays"),
    "sunlight_effect":            ((186, 134, 24), (252, 218, 74),  (255, 254, 208), "rays"),
    "moonlight_effect":           ((42, 62, 118),  (134, 178, 238), (232, 246, 255), "lunar"),
    "paradox_effect":             ((96, 56, 148),  (204, 154, 72),  (255, 236, 154), "chrono"),
    "retch_effect":               ((38, 86, 24),   (112, 188, 42),  (208, 246, 94),  "bubbles"),
    "boneyard_ground_gfx_3":      ((54, 48, 44),   (146, 136, 118), (232, 224, 198), "bones"),
    "crumbling_earth_ground_gfx": ((62, 46, 32),   (132, 98, 66),   (204, 166, 116), "cracks"),
    "desolate_waste_ground_gfx":  ((44, 58, 74),   (112, 138, 164), (206, 228, 246), "cracks"),
}


def _build_shader_image_256(name: str) -> Image.Image:
    """
    256x256 RGBA 4x4 seamless ground-effect atlas matching target_fbo.frag.
    Renders rich textured elemental floor patterns (Tidal Wave, Fire, Ice, Poison, etc.)
    with smooth C1-continuous glowing organic borders across all 15 active atlas cells!
    """
    c_deep, c_mid, c_hi, style = SHADER_IMAGE_SPECS[name]
    im = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    px = im.load()

    # Precompute 64x64 seamless tileable elemental interior texture (value in [0..1])
    tex_val = [[0.0] * 64 for _ in range(64)]
    for y in range(64):
        ay = (y / 64.0) * 2.0 * math.pi
        for x in range(64):
            ax = (x / 64.0) * 2.0 * math.pi
            if style in ("waves1", "waves2"):
                ph = 0.0 if style == "waves1" else 1.57
                w1 = math.sin(ax * 2.0 + math.sin(ay * 2.0 + ph) * 1.4 + ph)
                w2 = math.cos(ay * 3.0 - ax + ph * 0.7)
                w3 = math.sin((ax - ay) * 4.0 + ph)
                v = 0.45 + 0.30 * w1 + 0.16 * w2 + 0.14 * max(0.0, w3)
            elif style == "flames":
                w1 = math.sin(ax * 3.0 + math.cos(ay * 2.0) * 1.6)
                w2 = math.sin(ay * 4.0 - ax * 2.0)
                v = 0.48 + 0.32 * w1 + 0.20 * w2
            elif style == "frost":
                c1 = abs(math.sin(ax * 3.0 + ay * 3.0))
                c2 = abs(math.cos(ax * 3.0 - ay * 3.0))
                v = 0.35 + 0.65 * (max(c1, c2) ** 2.2)
            elif style == "bubbles":
                b1 = math.sin(ax * 3.0) * math.cos(ay * 3.0)
                b2 = math.cos(ax * 5.0 + 1.1) * math.sin(ay * 5.0 - 0.8)
                v = 0.42 + 0.32 * abs(b1) + 0.34 * max(0.0, b2)
            elif style in ("arcane", "chrono"):
                # 100% seamless tileable swirling arcane/chronomantic interference waves
                sw = math.sin(ax * 2.0 + math.cos(ay * 2.0) * 1.5) * 0.5 + 0.5
                sw2 = math.cos(ay * 3.0 - math.sin(ax * 2.0) * 1.4) * 0.5 + 0.5
                mote = max(0.0, math.sin(ax * 4.0 + ay * 4.0) * math.cos(ax * 3.0 - ay * 3.0))
                v = 0.28 + 0.36 * sw + 0.24 * sw2 + 0.32 * (mote ** 1.6)
            elif style == "rays":
                # 100% seamless tileable golden solar shimmer caustics (zero cell seams!)
                w1 = math.sin(ax * 2.0 + ay * 2.0 + math.sin(ax * 2.0 - ay * 2.0) * 0.8)
                w2 = math.cos(ax * 3.0 - ay * 3.0)
                glint = max(0.0, math.sin(ax * 4.0) * math.sin(ay * 4.0))
                v = 0.44 + 0.26 * w1 + 0.18 * w2 + 0.28 * (glint ** 1.5)
            elif style == "lunar":
                v = 0.42 + 0.32 * math.sin(ax * 2.0 + ay * 2.0) + 0.24 * math.cos(ax * 3.0 - ay * 2.0)
            elif style == "bones":
                # Scattered pale bone shards & ash speckles
                h = math.sin(ax * 4.0 + ay * 2.0) * math.cos(ax * 2.0 - ay * 5.0)
                v = 0.32 + 0.62 * (max(0.0, h) ** 1.4)
            elif style == "cracks":
                cr = min(abs(math.sin(ax * 2.0 + math.sin(ay * 2.0) * 0.9)),
                         abs(math.cos(ay * 2.0 - math.sin(ax * 3.0) * 0.7)))
                v = 0.88 if cr < 0.14 else (0.36 + 0.24 * math.sin(ax * 3.0 + ay * 3.0))
            else:  # smoke
                v = 0.44 + 0.30 * math.sin(ax * 2.0 + math.sin(ay * 2.0)) + 0.24 * math.cos(ay * 3.0 + ax)
            tex_val[y][x] = max(0.0, min(1.0, v))

    for row in range(4):
        for col in range(4):
            if (col, row) == (3, 3):
                continue
            x0, y0 = col * 64, row * 64
            for ly in range(64):
                for lx in range(64):
                    sd = _map_effect_cell_sdf(col, row, lx + 0.5, ly + 0.5)
                    if sd is None:
                        continue
                    tv = tex_val[ly][lx]
                    # Subtle organic ripple perturbation along the outer boundary
                    rip = (tv - 0.5) * 3.2
                    esd = sd + rip
                    if esd > 6.5:
                        continue
                    if esd <= -3.5:
                        # Rich translucent elemental interior with luminous wave/pattern crests
                        col_rgb = lerp_rgb(c_deep, c_mid, min(1.0, tv * 1.15))
                        if tv > 0.72:
                            col_rgb = lerp_rgb(col_rgb, c_hi, (tv - 0.72) / 0.28)
                        a = clamp_u8(118 + 92 * tv)
                    elif esd <= 1.2:
                        # Bright glowing elemental rim crest right along the spell boundary!
                        rim_t = 1.0 - abs(esd + 1.0) / 2.6
                        col_rgb = lerp_rgb(c_mid, c_hi, max(0.25, min(1.0, rim_t * 0.85 + tv * 0.35)))
                        a = clamp_u8(185 + 60 * max(0.0, rim_t))
                    else:
                        # Soft feathered outer aura glow
                        fade = max(0.0, 1.0 - (esd - 1.2) / 5.3)
                        col_rgb = lerp_rgb(c_mid, c_hi, 0.5)
                        a = clamp_u8(150 * (fade ** 1.7))
                    if a > 3:
                        px[x0 + lx, y0 + ly] = (col_rgb[0], col_rgb[1], col_rgb[2], a)
    return im


def build_all(save_asset_png: Callable, vendor_root: Path, out_root: Path) -> Dict[str, Image.Image]:
    """Generate stores, factions, portraits, class-icons, melee attacks, doodads, and stars."""
    built: Dict[str, Image.Image] = {}

    # 1. Town Store Doors & Signs (30 PNGs)
    for rel, var in [
        ("store/shop_door.png", "standard"),
        ("store/shop_door2.png", "double"),
        ("store/shop_door_barred.png", "barred"),
    ]:
        im = _build_shop_door(var)
        save_asset_png(
            im, rel, category="store", origin="original_e21_1to1",
            modifications=f"64x64 medieval stone archway {var} shop door (1:1 original pixel art)",
        )
        built[rel] = im

    for rel, (icon_rel, accent_rgb, is_elven) in STORE_SIGN_SPECS.items():
        icon = _load_built_sprite(out_root, icon_rel)
        im = _build_hanging_shop_sign(icon, accent_rgb=accent_rgb, elven_tree=is_elven)
        save_asset_png(
            im, rel, category="store", origin="original_e21_1to1",
            modifications=f"64x64 {'Shatur elven tree' if is_elven else 'medieval hanging'} shop sign featuring {icon_rel}",
        )
        built[rel] = im

    # 2. All 14 Faction Heraldic Crests (128x128)
    for fname in sorted(FACTION_SPECS.keys()):
        rel = f"faction/{fname}.png"
        im = _build_faction_crest_128(fname)
        save_asset_png(
            im, rel, category="faction", origin="original_e21_1to1",
            modifications=f"128x128 medieval heraldic crest for faction {fname} (2x crisp pixel art)",
        )
        built[rel] = im

    # 3. All 35 Class Creation Crests x 2 sizes = 70 PNGs (32x32 & 128x128 painted vector crests!)
    for slug, (svg_rel, bg_c, bg_e, frame_rgb, hi_rgb, mid_rgb, lo_rgb, glow_rgb) in sorted(CLASS_ICON_SPECS.items()):
        svg_path = vendor_root / "game-icons-full" / svg_rel
        im128, im32 = _build_class_icon_pair(
            svg_path, bg_c, bg_e, frame_rgb, hi_rgb, mid_rgb, lo_rgb, glow_rgb
        )
        rel128 = f"class-icons/{slug}_128_bg.png"
        rel32 = f"class-icons/{slug}_32_bg.png"
        save_asset_png(
            im128, rel128, category="class-icons", origin="game_icons",
            sources=[svg_path],
            modifications=f"128x128 painted dark-fantasy RPG class crest for {slug} from game-icons {svg_rel}",
        )
        save_asset_png(
            im32, rel32, category="class-icons", origin="game_icons",
            sources=[svg_path],
            modifications=f"32x32 painted dark-fantasy RPG class crest for {slug} from game-icons {svg_rel}",
        )
        built[rel128] = im128
        built[rel32] = im32

    # 4. Framed 128x128 RPG Portrait Medallions (39 PNGs)
    for rel, (sprite_rel, bg_top, bg_bot, frame_rgb) in sorted(PORTRAIT_SPECS.items()):
        subj = _load_built_sprite(out_root, sprite_rel)
        im = _build_framed_card_128(
            subj, bg_top=bg_top, bg_bot=bg_bot, frame_rgb=frame_rgb, inset=8, fill_ratio=0.86
        )
        save_asset_png(
            im, rel, category="portrait", origin="original_e21_1to1",
            modifications=f"128x128 framed RPG portrait medallion featuring {sprite_rel}",
        )
        built[rel] = im

    # 5. All 19 Melee Attack VFX Sprites (64x64 pure white RGBA)
    for idx in range(1, 20):
        rel = f"attacks/attack_white_{idx:02d}.png"
        im = _build_attack_white(idx)
        save_asset_png(
            im, rel, category="attacks", origin="original_e21_1to1",
            modifications=f"64x64 pure-white alpha-masked pixel-art melee strike VFX #{idx:02d}",
        )
        built[rel] = im

    # 5b. Core Shader Aura Particle Masks (eliminates Birther/Mage/Wilder/Afflicted aura OPEN_ART MISS)
    for rel, var, desc in (
        ("particles_images/wings.png", "fire", "ethereal flame wings mask"),
        ("particles_images/bloodwings.png", "blood", "crimson rampage wings mask"),
        ("particles_images/naturewings.png", "nature", "verdant nature wings mask"),
        ("particles_images/spikes.png", "spikes", "crystalline frost spikes mask"),
    ):
        wim = _build_aura_wings_64(var)
        save_asset_png(
            wim, rel, category="particles_images", origin="original_e21_1to1",
            modifications=f"64x64 alpha-masked {desc} for shader auras",
        )
        built[rel] = wim

    # 5c. All 15 Ground Spell Effect Shader Atlases (256x256 4x4 target_fbo.frag atlases — fixes Tidal Wave & all MapEffects!)
    for sname in sorted(SHADER_IMAGE_SPECS.keys()):
        rel = f"shader_images/{sname}.png"
        sim = _build_shader_image_256(sname)
        save_asset_png(
            sim, rel, category="shader_images", origin="original_e21_1to1",
            modifications=f"256x256 4x4 target_fbo ground-effect atlas for {sname}",
        )
        built[rel] = sim

    # 6. Doodads (2 PNGs)
    for rel, bloody in [("doodad/table.png", False), ("doodad/table_blood.png", True)]:
        im = _build_table(bloody=bloody)
        save_asset_png(
            im, rel, category="doodad", origin="original_e21_1to1",
            modifications=f"64x64 {'bloodstained ritual' if bloody else 'wooden dungeon'} table doodad",
        )
        built[rel] = im

    # 7. Celestial Stars Sphere Maps (7 PNGs at 256x256)
    for sname in ("eyal", "avalon", "kolal", "luxam", "moon1", "ponx", "sun_surface"):
        rel = f"stars/{sname}.png"
        im = _build_star_sphere_256(sname)
        save_asset_png(
            im, rel, category="stars", origin="original_e21_1to1",
            modifications=f"256x256 seamless procedural celestial sphere map for {sname}",
        )
        built[rel] = im

    return built
