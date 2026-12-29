#!/usr/bin/env python3
"""
ToME Open Art Pack — Traps, True-Aspect Worldmap Landmarks & Hostile Patrols Module
===================================================================================
Fixes:
  - True multi-tile worldmap landmarks (ZERO hex base slabs, ZERO 2x stretching!):
      * terrain/ruin_tower01.png (64x128 2-tile tall crumbling Kor'Pul watchtower)
      * terrain/last_hope.png (128x64 2-tile wide sunlit capital citadel)
      * terrain/underwater/subsea_cave_entrance_01.png (64x128 2-tile tall sunken sea cavern)
      * terrain/road_going_right_01.png (128x64), road_going_left_01.png (128x64), road_upwards_01.png (64x128)
      * Clean hex-trimmed 64x64 village_01.png, town1.png, tower_entrance02.png, dungeon_entrance01.png
  - Full 18-sprite open-licensed trap suite (open_art/trap/*.png + ^trap/ aliases)
    eliminating Shockbolt fallback on all 65 ToME4 traps!
  - Distinct crimson-obsidian hostile worldmap patrol (npc/hostile_patrol.png)
    so Friendly Allied Kingdoms patrols vs Hostile Ziguranth/Raider patrols are unmistakable!
"""

from __future__ import annotations

import math
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageFilter

from mod_creatures_polish import (
    TC_BOSS_CRIMSON,
    apply_tinted_outline,
    assert_zero_raw_magenta,
    clamp_u8,
    crisp_scale_to_box,
    grade_rgba,
    lerp_rgb,
    load_wesnoth,
    paste_unified_shadow,
    recolor_wesnoth_tc,
    sanitize_magenta_collisions,
    strip_wesnoth_ground_shadow,
)


def _strip_hex_base_ground(
    img: Image.Image,
    *,
    strip_green: bool = True,
    strip_tan: bool = False,
    strip_grey_hex: bool = False,
) -> Image.Image:
    """Remove Wesnoth hex-tile grass/dirt/cobble ground apron around worldmap village/castle sprites."""
    im = img.convert("RGBA").copy()
    px = im.load()
    w, h = im.size
    cx, cy = w * 0.5, h * 0.52
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            dx = abs(x - cx) / max(1.0, w * 0.5)
            dy = abs(y - cy) / max(1.0, h * 0.5)
            # Clear outer hex corners & flat ground pixels outside building silhouette
            is_grass = strip_green and (g > r + 10 and g > b + 12) and (dx > 0.36 or dy > 0.48 or y > h * 0.68)
            is_tan = strip_tan and (r > b + 18 and g > b + 12 and r < 175) and (dx > 0.45 or y > h * 0.72)
            # For Wesnoth castle-tile / keep-tile: remove flat grey cobblestone hex courtyard floor
            sat = max(r, g, b) - min(r, g, b)
            is_grey_floor = strip_grey_hex and (sat < 26) and (y < h * 0.24 or y > h * 0.74 or (y > h * 0.56 and dx > 0.55) or dx > 0.72)
            if is_grass or is_tan or is_grey_floor or (dx + dy * 0.85 > 1.24):
                px[x, y] = (0, 0, 0, 0)
    return im


def _build_korpul_ruin_tower_64x128() -> Image.Image:
    """True 64x128 (1x2 tall) crumbling weathered medieval watchtower for Ruins of Kor'Pul."""
    W, H = 64, 128
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    paste_unified_shadow(img, 34, 114, 24, 9, alpha=98, offset=(3, 2), blur_radius=2.8)

    tower = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(tower)
    px = tower.load()

    # Tapered circular stone tower shaft (y=24..116, wider at base, broken jagged top!)
    for y in range(22, 116):
        t = (y - 22) / 94.0
        half_w = 16.5 + 6.5 * t
        # Broken jagged battlement top silhouette (left higher than right!)
        if y < 34:
            x_min = 32 - int(half_w)
            x_max = 32 + int(half_w)
            for x in range(x_min, x_max + 1):
                # Left intact merlon (15..24), broken notch (25..35), crumbled right stub (36..44)
                top_y = 22 if (15 <= x <= 23) else (31 if (24 <= x <= 34) else (26 if (35 <= x <= 42) else 34))
                if y < top_y:
                    continue
                nx = (x - 32.0) / max(1.0, half_w)
                lit = 0.86 - 0.34 * nx
                brick = ((x + (y // 7) * 5) % 10 == 0) or (y % 7 == 0)
                m = lit * (0.76 if brick else 1.0)
                px[x, y] = (clamp_u8(134 * m), clamp_u8(130 * m), clamp_u8(122 * m), 255)
        else:
            x_min = int(round(32 - half_w))
            x_max = int(round(32 + half_w))
            for x in range(x_min, x_max + 1):
                # Rounded base bottom curve
                if y > 110 and abs(x - 32) > half_w * math.sqrt(max(0.0, 1.0 - ((y - 110) / 7.0) ** 2)):
                    continue
                nx = (x - 32.0) / max(1.0, half_w)
                lit = 0.88 - 0.36 * nx
                # Weathered stone courses + subtle green moss patches near base & cracks
                row_i = y // 7
                mortar = (y % 7 == 0) or (((x + (row_i % 2) * 5) % 10) == 0)
                stone_var = 0.93 + 0.12 * (((x * 7 + row_i * 13) % 5) / 4.0)
                m = lit * stone_var * (0.74 if mortar else 1.0)
                r, g, b = 136 * m, 132 * m, 124 * m
                # Mossy weathering near base and broken upper-left cracks
                if (y > 96 and ((x * 5 + y * 3) % 11 < 3)) or (36 < y < 56 and x < 24 and ((x + y) % 7 < 2)):
                    r, g, b = r * 0.62, g * 0.96, b * 0.56
                px[x, y] = (clamp_u8(r), clamp_u8(g), clamp_u8(b), 255)

    # Arched dark stone doorway at base (x=25..39, y=90..114)
    d.pieslice([25, 90, 39, 104], 180, 360, fill=(22, 20, 26, 255))
    d.rectangle([25, 97, 39, 114], fill=(22, 20, 26, 255))
    d.arc([24, 89, 40, 105], 180, 360, fill=(166, 160, 148, 255), width=2)
    # Narrow gothic arrow-slit windows up the shaft
    for wy in (48, 70):
        d.rectangle([30, wy, 34, wy + 10], fill=(20, 22, 28, 255))
        d.line([(30, wy), (30, wy + 10)], fill=(176, 172, 160, 255), width=1)
    # Fallen rubble stones at base
    for rx, ry, rr in ((12, 112, 5), (51, 111, 5), (18, 115, 4), (46, 115, 4)):
        d.ellipse([rx - rr, ry - rr + 1, rx + rr, ry + rr - 1], fill=(116, 112, 104, 255), outline=(28, 26, 32, 255))

    tower = apply_tinted_outline(tower, outline_dark=(22, 20, 28), outline_alpha=245)
    img.alpha_composite(tower, (0, 0))
    return sanitize_magenta_collisions(img)


def _build_last_hope_citadel_128x64() -> Image.Image:
    """True 128x64 (2x1 wide) sunlit walled Allied Kingdoms capital citadel for Last Hope."""
    W, H = 128, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    paste_unified_shadow(img, 64, 54, 54, 9, alpha=92, offset=(2, 2), blur_radius=2.6)

    cit = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(cit)

    # Curtain wall connecting left, center, and right bastion towers
    d.rectangle([18, 30, 110, 52], fill=(182, 174, 158, 255), outline=(32, 30, 38, 255), width=2)
    for cx in range(22, 106, 8):
        d.rectangle([cx, 25, cx + 4, 31], fill=(196, 188, 172, 255), outline=(32, 30, 38, 255))

    # Central Grand Keep spire + blue-gold royal roof (Allied Kingdoms heraldry!)
    d.rectangle([48, 16, 80, 54], fill=(198, 190, 174, 255), outline=(30, 28, 36, 255), width=2)
    d.polygon([(44, 18), (64, 3), (84, 18)], fill=(48, 96, 178, 255), outline=(22, 30, 54, 255))
    d.polygon([(48, 17), (64, 5), (64, 17)], fill=(76, 134, 218, 255))
    # Gold pennant atop keep
    d.line([(64, 3), (64, 0)], fill=(238, 198, 72, 255), width=2)
    d.polygon([(65, 1), (75, 4), (65, 7)], fill=(246, 206, 78, 255))

    # Flanking round castle towers (left x=12..30, right x=98..116)
    for tx0, tx1 in ((12, 30), (98, 116)):
        d.rectangle([tx0, 22, tx1, 54], fill=(186, 178, 162, 255), outline=(30, 28, 36, 255), width=2)
        d.polygon([(tx0 - 3, 23), ((tx0 + tx1) // 2, 10), (tx1 + 3, 23)], fill=(54, 106, 188, 255), outline=(22, 30, 54, 255))
        d.polygon([(tx0 - 1, 22), ((tx0 + tx1) // 2, 12), ((tx0 + tx1) // 2, 22)], fill=(84, 142, 224, 255))
        d.rectangle([(tx0 + tx1) // 2 - 2, 32, (tx0 + tx1) // 2 + 2, 40], fill=(32, 36, 48, 255))

    # Arched main city gatehouse with warm golden doorway
    d.pieslice([56, 36, 72, 50], 180, 360, fill=(44, 34, 26, 255))
    d.rectangle([56, 43, 72, 54], fill=(44, 34, 26, 255))
    d.arc([55, 35, 73, 51], 180, 360, fill=(232, 196, 98, 255), width=2)
    # Warm town houses peeking inside wall
    for hx in (34, 84):
        d.rectangle([hx, 34, hx + 11, 52], fill=(208, 194, 168, 255), outline=(34, 30, 36, 255))
        d.polygon([(hx - 2, 35), (hx + 5, 27), (hx + 13, 35)], fill=(168, 72, 54, 255), outline=(34, 22, 22, 255))

    cit = apply_tinted_outline(cit, outline_dark=(20, 22, 30), outline_alpha=242)
    img.alpha_composite(cit, (0, 0))
    return sanitize_magenta_collisions(img)


def _build_subsea_cave_64x128() -> Image.Image:
    """True 64x128 sunken sea-cavern rocky arch for Murgol's Lair."""
    W, H = 64, 128
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse([6, 42, 58, 118], fill=(44, 72, 84, 255), outline=(14, 24, 34, 255), width=2)
    d.ellipse([12, 48, 52, 112], fill=(64, 102, 114, 255))
    d.pieslice([18, 66, 46, 112], 180, 360, fill=(10, 22, 34, 255))
    d.rectangle([18, 88, 46, 116], fill=(10, 22, 34, 255))
    # Seafoam & glowing aqua coral accents
    for cx, cy in ((14, 62), (48, 66), (22, 54), (42, 56)):
        d.ellipse([cx - 4, cy - 3, cx + 4, cy + 3], fill=(82, 188, 176, 255), outline=(20, 48, 46, 255))
    return sanitize_magenta_collisions(img)


def _build_road_overlay(size: Tuple[int, int], direction: str) -> Image.Image:
    """Clean transparent cobblestone trail overlay (128x64 horizontal or 64x128 vertical) for zone entrances."""
    W, H = size
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if direction in ("right", "left"):
        # Gentle winding cobblestone road running across 128x64 with warm earth border
        pts = [(10, 34), (42, 28), (82, 36), (118, 30)] if direction == "right" else [(118, 34), (86, 28), (46, 36), (10, 30)]
        d.line(pts, fill=(112, 92, 64, 195), width=22, joint="curve")
        d.line(pts, fill=(166, 146, 112, 225), width=14, joint="curve")
        for i in range(18):
            t = i / 17.0
            sx = int(14 + t * 100)
            sy = int(32 + math.sin(t * 5.0) * 4 + ((i % 3) - 1) * 3)
            d.ellipse([sx - 4, sy - 3, sx + 4, sy + 3], fill=(184, 172, 148, 220), outline=(92, 82, 64, 190))
    else:
        pts = [(32, 116), (28, 82), (36, 46), (32, 14)]
        d.line(pts, fill=(112, 92, 64, 195), width=22, joint="curve")
        d.line(pts, fill=(166, 146, 112, 225), width=14, joint="curve")
        for i in range(18):
            t = i / 17.0
            sy = int(14 + t * 100)
            sx = int(32 + math.sin(t * 5.0) * 4 + ((i % 3) - 1) * 3)
            d.ellipse([sx - 4, sy - 3, sx + 4, sy + 3], fill=(184, 172, 148, 220), outline=(92, 82, 64, 190))
    return sanitize_magenta_collisions(img)


# ---------------------------------------------------------------------------
# Open-Licensed 1:1 Original Trap Suite (18 Sprites covering all 65 traps!)
# ---------------------------------------------------------------------------

def _build_rune_trap(core_rgb: Tuple[int, int, int], hi_rgb: Tuple[int, int, int], glyph: str) -> Image.Image:
    W, H = 64, 64
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([10, 16, 54, 52], outline=(*core_rgb, 180), width=5)
    glow = glow.filter(ImageFilter.GaussianBlur(radius=3.0))
    img.alpha_composite(glow, (0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse([12, 18, 52, 50], outline=(24, 18, 28, 230), width=4)
    d.ellipse([13, 19, 51, 49], outline=(*core_rgb, 245), width=2)
    d.ellipse([18, 23, 46, 45], outline=(*hi_rgb, 200), width=1)
    if glyph == "fire":
        d.polygon([(32, 21), (39, 36), (34, 43), (26, 38), (28, 30)], fill=(*hi_rgb, 245), outline=(*core_rgb, 255))
    elif glyph == "frost":
        for ang in range(0, 180, 60):
            rad = math.radians(ang)
            d.line([(32 - 11 * math.cos(rad), 34 - 8 * math.sin(rad)), (32 + 11 * math.cos(rad), 34 + 8 * math.sin(rad))], fill=(*hi_rgb, 250), width=2)
    elif glyph == "lightning":
        d.line([(36, 22), (27, 33), (35, 34), (26, 46)], fill=(*hi_rgb, 255), width=3)
    elif glyph == "acid":
        for bx, by, br in ((27, 36, 5), (37, 34, 4), (32, 28, 3)):
            d.ellipse([bx - br, by - br, bx + br, by + br], fill=(*hi_rgb, 235), outline=(*core_rgb, 255))
    elif glyph == "poison":
        d.ellipse([24, 26, 40, 40], fill=(*core_rgb, 230), outline=(*hi_rgb, 255), width=2)
        d.ellipse([28, 31, 31, 34], fill=(20, 32, 18, 255))
        d.ellipse([33, 31, 36, 34], fill=(20, 32, 18, 255))
    elif glyph == "teleport":
        d.arc([20, 24, 44, 44], 0, 270, fill=(*hi_rgb, 250), width=2)
        d.arc([25, 28, 39, 40], 180, 90, fill=(*core_rgb, 250), width=2)
    elif glyph == "time":
        d.polygon([(25, 24), (39, 24), (32, 34)], fill=(*hi_rgb, 240))
        d.polygon([(25, 44), (39, 44), (32, 34)], fill=(*core_rgb, 240))
    else:  # alarm
        d.pieslice([24, 24, 40, 40], 180, 360, fill=(*hi_rgb, 245))
        d.rectangle([24, 32, 40, 41], fill=(*core_rgb, 245))
        d.ellipse([30, 41, 34, 45], fill=(*hi_rgb, 255))
    return sanitize_magenta_collisions(img)


def _build_all_traps() -> Dict[str, Tuple[Image.Image, str]]:
    traps: Dict[str, Tuple[Image.Image, str]] = {}

    # 1. Poison Vines Trap (natural green thorny ground snare vines — ZERO purple ring!)
    pv = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(pv)
    for pts, col in (
        ([(10, 44), (24, 34), (42, 42), (55, 30)], (36, 98, 42, 245)),
        ([(14, 28), (30, 40), (48, 26), (54, 46)], (48, 128, 50, 245)),
        ([(18, 50), (34, 24), (46, 48)], (28, 76, 32, 240)),
    ):
        d.line(pts, fill=(14, 32, 16, 240), width=6, joint="curve")
        d.line(pts, fill=col, width=3, joint="curve")
    for lx, ly in ((18, 38), (32, 30), (44, 38), (28, 44), (46, 28)):
        d.polygon([(lx, ly - 5), (lx + 5, ly), (lx, ly + 4), (lx - 4, ly)], fill=(76, 174, 58, 250), outline=(16, 42, 18, 245))
    traps["trap/poison_vines01.png"] = (pv, "Original 1:1 natural green creeping poison-vine snare trap")

    # 2. Slippery Rocks Trap
    sr = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(sr)
    for rx, ry, rrx, rry in ((22, 40, 11, 7), (40, 44, 12, 8), (32, 30, 10, 7), (46, 32, 8, 5)):
        d.ellipse([rx - rrx, ry - rry, rx + rrx, ry + rry], fill=(122, 128, 134, 250), outline=(28, 30, 36, 250), width=2)
        d.arc([rx - rrx + 2, ry - rry + 1, rx + rrx - 2, ry + rry - 2], 190, 340, fill=(188, 198, 206, 220), width=2)
    traps["trap/trap_slippery_rocks_01.png"] = (sr, "Original 1:1 wet slippery loose rocks trap")

    # 3. Bear Trap
    bt = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(bt)
    d.ellipse([12, 22, 52, 50], outline=(24, 26, 32, 250), width=5)
    d.ellipse([13, 23, 51, 49], outline=(146, 152, 166, 255), width=3)
    d.rectangle([25, 31, 39, 41], fill=(104, 108, 120, 255), outline=(24, 26, 32, 255), width=2)
    for tx in range(18, 47, 6):
        d.polygon([(tx, 23), (tx + 2, 29), (tx + 4, 23)], fill=(216, 222, 234, 255))
        d.polygon([(tx, 49), (tx + 2, 43), (tx + 4, 49)], fill=(216, 222, 234, 255))
    traps["trap/trap_beartrap_01.png"] = (bt, "Original 1:1 toothed iron bear trap")

    # 4. Ground Spikes Trap
    gs = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(gs)
    for sx, sy in ((20, 44), (32, 48), (44, 44), (26, 34), (38, 34)):
        d.ellipse([sx - 4, sy - 2, sx + 4, sy + 3], fill=(22, 24, 30, 230))
        d.polygon([(sx - 3, sy), (sx, sy - 14), (sx + 3, sy)], fill=(184, 192, 206, 255), outline=(28, 30, 38, 255))
        d.line([(sx, sy - 13), (sx - 1, sy - 1)], fill=(238, 244, 255, 240), width=1)
    traps["trap/trap_ground_spikes_01.png"] = (gs, "Original 1:1 protruding steel floor spikes trap")

    # 5. Pressure Plate Trap
    pp = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(pp)
    d.rounded_rectangle([14, 18, 50, 50], radius=4, fill=(116, 118, 126, 245), outline=(26, 28, 36, 255), width=2)
    d.rounded_rectangle([18, 22, 46, 46], radius=2, fill=(148, 150, 158, 245), outline=(68, 70, 80, 245), width=1)
    d.line([(20, 24), (44, 24)], fill=(208, 210, 218, 220), width=1)
    traps["trap/trap_pressure_plate_01.png"] = (pp, "Original 1:1 raised stone dungeon pressure plate trap")

    # 6. Spiderweb Trap
    sw = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(sw)
    for ang in range(0, 360, 45):
        rad = math.radians(ang)
        d.line([(32, 32), (32 + 26 * math.cos(rad), 32 + 26 * math.sin(rad))], fill=(218, 226, 236, 185), width=1)
    for r in (8, 15, 22):
        d.ellipse([32 - r, 32 - r, 32 + r, 32 + r], outline=(218, 226, 236, 165), width=1)
    traps["trap/trap_spiderweb_01_64.png"] = (sw, "Original 1:1 sticky spiderweb snare trap")

    # 7. Pitfall Pit
    pf = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(pf)
    d.ellipse([10, 18, 54, 52], fill=(16, 14, 20, 245), outline=(92, 82, 68, 250), width=3)
    d.ellipse([16, 24, 48, 46], fill=(6, 6, 10, 255))
    traps["trap/trap_pitfall_pit.png"] = (pf, "Original 1:1 dark open pitfall trap")

    # 8. Caltrops
    ct = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(ct)
    for cx, cy in ((20, 36), (34, 28), (44, 40), (28, 46), (42, 26)):
        for dx, dy in ((0, -7), (-6, 4), (6, 4)):
            d.line([(cx, cy), (cx + dx, cy + dy)], fill=(28, 30, 38, 250), width=4)
            d.line([(cx, cy), (cx + dx, cy + dy)], fill=(196, 204, 218, 255), width=2)
    traps["trap/trap_caltrops_01.png"] = (ct, "Original 1:1 scattered iron caltrops trap")

    # 9. Bomb / Explosive Trap
    bm = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(bm)
    d.ellipse([18, 24, 46, 52], fill=(42, 44, 54, 255), outline=(18, 18, 24, 255), width=2)
    d.ellipse([23, 29, 31, 36], fill=(104, 110, 126, 220))
    d.line([(32, 24), (38, 14), (46, 16)], fill=(186, 152, 92, 255), width=2)
    d.ellipse([43, 12, 51, 20], fill=(255, 188, 56, 255), outline=(242, 82, 34, 255))
    traps["trap/trap_bomb_01.png"] = (bm, "Original 1:1 lit fuse iron bomb trap")

    # 10. Water Jet / Siphon
    wj = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(wj)
    d.ellipse([12, 22, 52, 50], fill=(38, 118, 186, 185), outline=(146, 220, 255, 240), width=2)
    d.arc([18, 26, 46, 46], 20, 250, fill=(214, 244, 255, 245), width=2)
    d.arc([24, 30, 40, 42], 140, 350, fill=(168, 232, 255, 235), width=2)
    traps["trap/trap_water_jet_01.png"] = (wj, "Original 1:1 swirling pressurized water trap")

    # 11–18. Arcane & Elemental Rune Traps
    traps["trap/trap_fire_rune_01.png"]       = (_build_rune_trap((236, 94, 38),  (255, 212, 98),  "fire"),      "Original 1:1 fiery arcane rune trap")
    traps["trap/trap_frost_rune_01.png"]      = (_build_rune_trap((68, 174, 246), (214, 246, 255), "frost"),     "Original 1:1 frost crystal rune trap")
    traps["trap/trap_lightning_rune_02.png"]  = (_build_rune_trap((116, 166, 255),(246, 252, 168), "lightning"), "Original 1:1 crackling lightning rune trap")
    traps["trap/trap_acid_blast_01.png"]      = (_build_rune_trap((116, 214, 48), (218, 255, 134), "acid"),      "Original 1:1 bubbling corrosive acid trap")
    traps["trap/trap_poison_blast_01.png"]    = (_build_rune_trap((52, 184, 72),  (166, 248, 136), "poison"),    "Original 1:1 toxic poison gas/blast trap")
    traps["trap/trap_teleport_01.png"]        = (_build_rune_trap((146, 86, 236), (222, 188, 255), "teleport"),  "Original 1:1 arcane teleportation trap")
    traps["trap/disturbed_pocket_of_time.png"]= (_build_rune_trap((74, 198, 224), (248, 224, 136), "time"),      "Original 1:1 temporal anomaly pocket trap")
    traps["trap/trap_intruder_alarm_01.png"]  = (_build_rune_trap((238, 186, 54), (255, 242, 168), "alarm"),     "Original 1:1 arcane intruder alarm trap")
    return traps


def _build_dungeon_gate_64x64() -> Image.Image:
    """Crisp 64x64 upright stone dungeon bastion archway (zero hex cutout!)."""
    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(img, 32, 55, 22, 7, alpha=90, offset=(2, 2), blur_radius=2.4)
    g = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(g)
    # Stone bastion gatehouse + twin side turrets
    d.rectangle([10, 20, 54, 54], fill=(134, 132, 128, 255), outline=(24, 24, 30, 255), width=2)
    d.rectangle([8, 12, 22, 54], fill=(146, 144, 138, 255), outline=(24, 24, 30, 255), width=2)
    d.rectangle([42, 12, 56, 54], fill=(126, 124, 120, 255), outline=(24, 24, 30, 255), width=2)
    for mx in (8, 14, 24, 32, 42, 48):
        d.rectangle([mx, 8 if mx in (8, 14, 42, 48) else 15, mx + 5, 13 if mx in (8, 14, 42, 48) else 20],
                    fill=(152, 150, 144, 255), outline=(24, 24, 30, 255))
    # Dark arched dungeon gate with iron portcullis bars
    d.pieslice([22, 30, 42, 48], 180, 360, fill=(18, 18, 24, 255))
    d.rectangle([22, 39, 42, 54], fill=(18, 18, 24, 255))
    d.arc([21, 29, 43, 49], 180, 360, fill=(176, 174, 166, 255), width=2)
    for bx in (26, 32, 38):
        d.line([(bx, 33), (bx, 43)], fill=(86, 90, 102, 255), width=2)
    g = apply_tinted_outline(g, outline_dark=(20, 20, 28), outline_alpha=245)
    img.alpha_composite(g, (0, 0))
    return sanitize_magenta_collisions(img)


def _build_dark_tower_64x64() -> Image.Image:
    """Crisp 64x64 upright gothic dark tower citadel for Dreadfell / Telmur (zero hex cutout!)."""
    img = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(img, 32, 55, 22, 7, alpha=96, offset=(2, 2), blur_radius=2.4)
    t = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(t)
    # Dark obsidian-indigo spire keep + flanking gothic turrets
    d.rectangle([20, 16, 44, 54], fill=(82, 78, 98, 255), outline=(18, 16, 26, 255), width=2)
    d.polygon([(17, 17), (32, 3), (47, 17)], fill=(122, 36, 56, 255), outline=(24, 12, 22, 255))
    d.polygon([(20, 16), (32, 5), (32, 16)], fill=(156, 52, 74, 255))
    for tx0, tx1 in ((10, 22), (42, 54)):
        d.rectangle([tx0, 26, tx1, 54], fill=(74, 70, 90, 255), outline=(18, 16, 26, 255), width=2)
        d.polygon([(tx0 - 2, 27), ((tx0 + tx1) // 2, 15), (tx1 + 2, 27)], fill=(108, 32, 50, 255), outline=(24, 12, 22, 255))
    # Eerie glowing arcane-red archway & upper window
    d.pieslice([26, 36, 38, 48], 180, 360, fill=(28, 14, 24, 255))
    d.rectangle([26, 42, 38, 54], fill=(28, 14, 24, 255))
    d.arc([25, 35, 39, 49], 180, 360, fill=(196, 62, 82, 255), width=2)
    d.rectangle([30, 22, 34, 29], fill=(232, 88, 108, 255))
    t = apply_tinted_outline(t, outline_dark=(16, 14, 24), outline_alpha=248)
    img.alpha_composite(t, (0, 0))
    return sanitize_magenta_collisions(img)


def build_all(save_asset_png: Callable, vendor_root: Path) -> Dict[str, Image.Image]:
    out: Dict[str, Image.Image] = {}

    # 1. True-Aspect Multi-Tile Worldmap Landmarks
    rt = _build_korpul_ruin_tower_64x128()
    save_asset_png(rt, "terrain/ruin_tower01.png", category="terrain", origin="original_e21_1to1",
                   modifications="True 64x128 (2-tile tall) crumbling medieval watchtower for Ruins of Kor'Pul (no hex cutout, no stretching)")
    out["terrain/ruin_tower01.png"] = rt

    lh = _build_last_hope_citadel_128x64()
    save_asset_png(lh, "terrain/last_hope.png", category="terrain", origin="original_e21_1to1",
                   modifications="True 128x64 (2-tile wide) sunlit Allied Kingdoms walled citadel for Last Hope")
    out["terrain/last_hope.png"] = lh

    sc = _build_subsea_cave_64x128()
    save_asset_png(sc, "terrain/underwater/subsea_cave_entrance_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="True 64x128 sunken sea cavern arch for Murgol's Lair")
    out["terrain/underwater/subsea_cave_entrance_01.png"] = sc

    for rel, sz, d_name in (
        ("terrain/road_going_right_01.png", (128, 64), "right"),
        ("terrain/road_going_left_01.png",  (128, 64), "left"),
        ("terrain/road_upwards_01.png",     (64, 128), "up"),
    ):
        rd = _build_road_overlay(sz, d_name)
        save_asset_png(rd, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"True {sz[0]}x{sz[1]} transparent worldmap cobblestone trail ({d_name})")
        out[rel] = rd

    # 2. Hex-Cleaned 64x64 Worldmap Towns + Crisp 1:1 Dungeon Gate & Dark Tower
    for wes_rel, out_rel, desc in (
        ("terrain/village/human-tile.png", "terrain/village_01.png", "Hex-cleaned Wesnoth human village landmark"),
        ("terrain/village/elven-tile.png", "terrain/town1.png", "Hex-cleaned Wesnoth elven/arcane city landmark"),
    ):
        srcs: List[Path] = []
        raw = load_wesnoth(vendor_root, wes_rel, srcs)
        clean = _strip_hex_base_ground(raw, strip_green=True, strip_tan=True, strip_grey_hex=False)
        spr = crisp_scale_to_box(clean, 56, 56, allow_upscale=True, max_aspect_adjust=1.04)
        canv = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        paste_unified_shadow(canv, 32, 54, 21, 7, alpha=76, offset=(2, 2), blur_radius=2.4)
        canv.alpha_composite(spr, (32 - spr.width // 2, 58 - spr.height))
        canv = sanitize_magenta_collisions(canv)
        save_asset_png(canv, out_rel, category="terrain", origin="derived_vendor", sources=srcs, modifications=desc)
        out[out_rel] = canv

    dg = _build_dungeon_gate_64x64()
    save_asset_png(dg, "terrain/dungeon_entrance01.png", category="terrain", origin="original_e21_1to1",
                   modifications="Original 1:1 upright stone dungeon bastion archway (zero hex cutout)")
    out["terrain/dungeon_entrance01.png"] = dg

    dt = _build_dark_tower_64x64()
    save_asset_png(dt, "terrain/tower_entrance02.png", category="terrain", origin="original_e21_1to1",
                   modifications="Original 1:1 gothic dark tower citadel for Dreadfell/Telmur (zero hex cutout)")
    out["terrain/tower_entrance02.png"] = dt

    # 3. Distinct Hostile Worldmap Patrol (Crimson-Obsidian Raider/Ziguranth Patrol!)
    hp_srcs: List[Path] = []
    hp_raw = load_wesnoth(vendor_root, "units/human-outlaws/highwayman.png", hp_srcs)
    hp_raw = recolor_wesnoth_tc(hp_raw, TC_BOSS_CRIMSON)
    hp_raw = strip_wesnoth_ground_shadow(hp_raw)
    hp_raw = grade_rgba(hp_raw, rgb_mul=(1.14, 0.80, 0.78), sat=1.18, bright=0.94, contrast=1.14)
    hp_spr = crisp_scale_to_box(hp_raw, 54, 56, allow_upscale=True, max_aspect_adjust=1.06)
    hp_canv = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_unified_shadow(hp_canv, 32, 56, 18, 7, alpha=98, offset=(2, 1), blur_radius=2.2)
    hp_canv.alpha_composite(hp_spr, (32 - hp_spr.width // 2, 58 - hp_spr.height))
    hp_canv = sanitize_magenta_collisions(hp_canv)
    save_asset_png(hp_canv, "npc/hostile_patrol.png", category="npc", origin="derived_vendor", sources=hp_srcs,
                   modifications="Distinct crimson-dark hostile worldmap patrol (Ziguranth/Raider, clearly distinct from blue-gold Allied Kingdoms friendly patrol)")
    out["npc/hostile_patrol.png"] = hp_canv

    # 4. Full 18-Sprite Open-Licensed Trap Suite (open_art/trap/*.png)
    for rel, (tim, desc) in _build_all_traps().items():
        tim = sanitize_magenta_collisions(tim)
        save_asset_png(tim, rel, category="trap", origin="original_e21_1to1", modifications=desc)
        out[rel] = tim

    return out


def get_trap_aliases() -> List[Tuple[str, str]]:
    return [
        ("^trap/.*poison.*vine", "trap/poison_vines01.png"),
        ("^trap/.*vine",         "trap/poison_vines01.png"),
        ("^trap/.*slippery",     "trap/trap_slippery_rocks_01.png"),
        ("^trap/.*boulder",      "trap/trap_slippery_rocks_01.png"),
        ("^trap/.*rubble",       "trap/trap_slippery_rocks_01.png"),
        ("^trap/.*beartrap",     "trap/trap_beartrap_01.png"),
        ("^trap/.*spike",        "trap/trap_ground_spikes_01.png"),
        ("^trap/.*springrazor",  "trap/trap_ground_spikes_01.png"),
        ("^trap/.*bladestorm",   "trap/trap_ground_spikes_01.png"),
        ("^trap/.*caltrop",      "trap/trap_caltrops_01.png"),
        ("^trap/.*pressure",     "trap/trap_pressure_plate_01.png"),
        ("^trap/.*web",          "trap/trap_spiderweb_01_64.png"),
        ("^trap/.*pitfall",      "trap/trap_pitfall_pit.png"),
        ("^trap/.*bomb",         "trap/trap_bomb_01.png"),
        ("^trap/.*flashbang",    "trap/trap_bomb_01.png"),
        ("^trap/.*catapult",     "trap/trap_pressure_plate_01.png"),
        ("^trap/.*club",         "trap/trap_pressure_plate_01.png"),
        ("^trap/.*fire",         "trap/trap_fire_rune_01.png"),
        ("^trap/.*burn",         "trap/trap_fire_rune_01.png"),
        ("^trap/.*frost",        "trap/trap_frost_rune_01.png"),
        ("^trap/.*ice",          "trap/trap_frost_rune_01.png"),
        ("^trap/.*freez",        "trap/trap_frost_rune_01.png"),
        ("^trap/.*lightning",    "trap/trap_lightning_rune_02.png"),
        ("^trap/.*aether",       "trap/trap_lightning_rune_02.png"),
        ("^trap/.*beam",         "trap/trap_lightning_rune_02.png"),
        ("^trap/.*acid",         "trap/trap_acid_blast_01.png"),
        ("^trap/.*corrosive",    "trap/trap_acid_blast_01.png"),
        ("^trap/.*poison",       "trap/trap_poison_blast_01.png"),
        ("^trap/.*water",        "trap/trap_water_jet_01.png"),
        ("^trap/.*teleport",     "trap/trap_teleport_01.png"),
        ("^trap/.*gravitic",     "trap/trap_teleport_01.png"),
        ("^trap/.*purg",         "trap/trap_teleport_01.png"),
        ("^trap/.*disarm",       "trap/trap_teleport_01.png"),
        ("^trap/.*time",         "trap/disturbed_pocket_of_time.png"),
        ("^trap/.*chrono",       "trap/disturbed_pocket_of_time.png"),
        ("^trap/.*alarm",        "trap/trap_intruder_alarm_01.png"),
        ("^trap/.*ambush",       "trap/trap_intruder_alarm_01.png"),
        ("^trap/.*glyph",        "trap/trap_fire_rune_01.png"),
        ("^trap/.*lethargy",     "trap/trap_teleport_01.png"),
        ("^trap/",               "trap/trap_pressure_plate_01.png"),
    ]
