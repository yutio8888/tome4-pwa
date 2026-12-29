#!/usr/bin/env python3
"""
ToME Open Art Pack — Dungeon Biomes, Worldmap Forests, Props & Core Zone Bosses
===============================================================================
Closes the biggest remaining early-to-midgame visual gaps uncovered by our 18-zone audit:
  1. Dedicated Dungeon Biomes (no more every dungeon falling back to grey granite_wall1/floor_tile):
     - Cave biome        : terrain/cave/cave_floor_1_01.png, terrain/cave/cave_wall_01.png
     - Sandworm biome    : terrain/sand/sand_floor_01.png, terrain/sand/sand_wall_01.png
     - Maze biome        : terrain/maze_floor.png, terrain/maze_rock.png
     - Gothic / Dreadfell: terrain/gothic_walls/gothic_wall_01.png, terrain/bone/bone_floor_01.png, terrain/bone_wall_01.png
     - Slime / Ooze      : terrain/slime/slime_floor_01.png, terrain/slimed_walls/slimed_wall_01.png
     - Scintillating Cave: terrain/crystal_floor1.png
     - Dark Forest Grass : terrain/grass/dark_grass_main_01.png
     - Cracked Earth     : terrain/cracks/ground_9_01.png
  2. Iconic Dungeon Props, Doors, Ladders & Worldmap Landmarks:
     - terrain/sealed_door.png, terrain/sealed_door_cracked.png
     - terrain/ladder_down.png, terrain/ladder_up.png, terrain/crystal_ladder_down.png, terrain/crystal_ladder_up.png
     - terrain/altar.png, terrain/coffin_unopened_01_64.png, terrain/coffin_opened_01_64.png
     - terrain/signpost.png, terrain/farportal-base.png, terrain/statues/angolwen_fountain.png, terrain/statues/statue_01.png
     - terrain/wooden_barricade/wooden_barricade_01.png
     - terrain/large_tree_house.png, terrain/large_snow_tree_house.png
     - Worldmap forest canopy tiles + aliases fixing terrain/worldmap/WM_* falling back to stone floor!
  3. Core Zone Unique Bosses & Missing Monster Archetypes (12 crisp sprites):
     - npc/animal_bear_norgos_the_guardian.png, npc/animal_bear_norgos_the_frozen.png
     - npc/giant_treant_snaproot.png (64x128 tall ancient treant!)
     - npc/vermin_sandworm_sandworm.png, npc/vermin_sandworm_sandworm_queen.png
     - npc/immovable_crystal_golden_crystal.png, npc/spellblaze_crystal.png
     - npc/dragon_sand_corrupted_sand_wyrm.png, npc/dragon_fire_varsha_the_writhing.png (64x128)
     - npc/undead_skeleton_pale_drake.png
     - npc/giant_minotaur_minotaur_of_the_labyrinth.png (64x128)
     - npc/humanoid_human_linaniil_supreme_archmage.png
"""

from __future__ import annotations

import math
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw

from mod_creatures_polish import (
    TC_BOSS_CRIMSON,
    TC_FROST_STEEL,
    lerp_rgb,
    load_wesnoth,
    recolor_wesnoth_tc,
)
from mod_traps_and_landmarks import _strip_hex_base_ground
from pixel_harmony import (
    apply_tinted_outline_hard,
    clamp_u8,
    paste_crisp_pixel_shadow,
    place_unit_w2,
)


# ─────────────────────────────────────────────────────────────────────────────
# Terrain Tile Helpers (Calm, Readable, Foreground-Separated 64x64 Tiles)
# ─────────────────────────────────────────────────────────────────────────────

def _extract_wesnoth_square_tile(
    vendor_root: Path,
    rel: str,
    *,
    tint: Tuple[float, float, float] = (1.0, 1.0, 1.0),
    brightness: float = 0.88,
    contrast: float = 0.78,
) -> Image.Image:
    """Crop inner 48x48 core from a Wesnoth 72x72 hex terrain tile and scale smoothly to 64x64 with calm grading."""
    raw = Image.open(vendor_root / rel).convert("RGBA")
    w, h = raw.size
    # Take central opaque square avoiding hex transparent corners
    cx, cy = w // 2, h // 2
    half = min(w, h) // 3
    crop = raw.crop((cx - half, cy - half, cx + half, cy + half))
    tile = crop.resize((64, 64), Image.Resampling.BILINEAR)
    px = tile.load()
    # Compute mean for gentle contrast softening (keeps floors calm under Route D actors!)
    rs, gs, bs = 0, 0, 0
    for y in range(64):
        for x in range(64):
            r, g, b, _ = px[x, y]
            rs += r; gs += g; bs += b
    mr, mg, mb = rs / 4096.0, gs / 4096.0, bs / 4096.0
    for y in range(64):
        for x in range(64):
            r, g, b, _ = px[x, y]
            r = (mr + (r - mr) * contrast) * brightness * tint[0]
            g = (mg + (g - mg) * contrast) * brightness * tint[1]
            b = (mb + (b - mb) * contrast) * brightness * tint[2]
            px[x, y] = (clamp_u8(r), clamp_u8(g), clamp_u8(b), 255)
    return tile


def _build_stylized_wall_64(
    top_rgb: Tuple[int, int, int],
    face_rgb: Tuple[int, int, int],
    mortar_rgb: Tuple[int, int, int],
    *,
    style: str = "gothic",
) -> Image.Image:
    """Crisp 64x64 top-down 3/4 RPG dungeon wall block with clear top cap & shaded south face."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 255))
    px = im.load()

    for y in range(64):
        for x in range(64):
            # Top cap y=0..24, bevel rim y=25..27, vertical stone face y=28..63
            if y < 25:
                row = y // 8
                col = (x + (row % 2) * 8) // 16
                seam = (y % 8 == 0) or ((x + (row % 2) * 8) % 16 == 0)
                if style in ("cave", "sand"):
                    # Irregular organic rock/sandstone boulders (no periodic sine stripes!)
                    h1 = ((x // 6) * 37 + (y // 5) * 91) % 17
                    h2 = ((x // 3) * 19 + (y // 3) * 53) % 11
                    seam = (h1 == 0) or (y % 9 == (x // 8) % 3)
                    var = 0.88 + 0.015 * h1 + 0.008 * h2
                else:
                    var = 0.93 + 0.03 * ((row * 7 + col * 11) % 5)
                c = mortar_rgb if seam else top_rgb
                m = var * (1.04 if y < 4 else 0.96)
                px[x, y] = (clamp_u8(c[0] * m), clamp_u8(c[1] * m), clamp_u8(c[2] * m), 255)
            elif y < 28:
                # Crisp sunlit top edge lip
                m = 1.16 if y == 25 else (0.92 if y == 26 else 0.62)
                px[x, y] = (clamp_u8(top_rgb[0] * m), clamp_u8(top_rgb[1] * m), clamp_u8(top_rgb[2] * m), 255)
            else:
                fy = y - 28
                row = fy // 9
                col = (x + (row % 2) * 8) // 16
                if style in ("cave", "sand"):
                    # Layered craggy cliff/sandstone blocks with organic fracture lines
                    b_row = (fy + ((x // 12) % 3) * 2) // 9
                    b_col = (x + (b_row % 2) * 9) // 14
                    seam = ((fy + ((x // 12) % 3) * 2) % 9 == 0) or ((x + (b_row % 2) * 9) % 14 == 0)
                    h1 = (b_row * 29 + b_col * 47) % 9
                    grain = ((x * 13 + fy * 7) % 7) * 0.014
                    var = 0.88 + 0.024 * h1 + grain
                else:
                    seam = (fy % 9 == 0) or ((x + (row % 2) * 8) % 16 == 0)
                    var = 0.92 + 0.035 * ((row * 13 + col * 7) % 5)
                shade = 1.0 - 0.22 * (fy / 36.0)
                c = mortar_rgb if seam else face_rgb
                m = var * shade
                px[x, y] = (clamp_u8(c[0] * m), clamp_u8(c[1] * m), clamp_u8(c[2] * m), 255)

    # Style-specific iconic details
    if style == "bone":
        # Embedded pale skull reliefs along the ossuary face
        for sx in (16, 48):
            for dy in range(-5, 6):
                for dx in range(-5, 6):
                    if dx * dx / 22.0 + dy * dy / 20.0 <= 1.0:
                        lit = 1.08 if dy < 0 else 0.82
                        px[sx + dx, 43 + dy] = (clamp_u8(204 * lit), clamp_u8(194 * lit), clamp_u8(172 * lit), 255)
            px[sx - 2, 43] = (34, 28, 32, 255)
            px[sx + 2, 43] = (34, 28, 32, 255)
            px[sx, 45] = (54, 46, 48, 255)
    elif style == "slime":
        # Glowing emerald ooze drips running down from top lip
        for dx_drip, length in [(10, 22), (24, 15), (38, 26), (52, 18)]:
            for dy in range(length):
                w = 2 if dy < length - 4 else 1
                for ox in range(-w, w + 1):
                    xx = dx_drip + ox
                    yy = 26 + dy
                    if 0 <= xx < 64 and 0 <= yy < 64:
                        hi = 1.15 if ox < 0 else 0.80
                        px[xx, yy] = (clamp_u8(74 * hi), clamp_u8(168 * hi), clamp_u8(62 * hi), 255)
    elif style == "gothic":
        # Pointed gothic blind arch niche in stone face
        for y in range(34, 58):
            for x in range(22, 42):
                dx = abs(x - 31.5)
                max_dx = 9.0 if y >= 43 else max(0.0, 9.0 * ((y - 34) / 9.0))
                if dx <= max_dx:
                    edge = abs(dx - max_dx) < 1.5
                    px[x, y] = (34, 34, 44, 255) if not edge else (84, 82, 98, 255)

    return im


def _build_crystal_floor_64(variant: int = 0) -> Image.Image:
    """Calm deep midnight-indigo slate floor for Scintillating Caves (restful, zero grid, zero maroon tint!)."""
    im = Image.new("RGBA", (64, 64), (38, 42, 56, 255))
    px = im.load()
    for y in range(64):
        ay = (y / 64.0) * 2.0 * math.pi
        for x in range(64):
            ax = (x / 64.0) * 2.0 * math.pi
            v = (
                0.45 * math.sin(ax + ay + variant * 1.4)
                + 0.30 * math.cos(ax * 2 - ay + variant * 0.8)
                + 0.20 * math.sin(ax - ay * 2 - variant * 1.1)
            )
            grain = (_stone_hash(x, y, 510 + variant) - 0.5) * 0.06
            m = 0.95 + 0.055 * v + grain
            px[x, y] = (clamp_u8(37 * m), clamp_u8(42 * m), clamp_u8(56 * m), 255)
    # Very subtle low-contrast smooth slate shelves
    patches = [
        (18 + variant * 3, 22, 10, 6, (43, 49, 66)),
        (45 - variant * 2, 44, 11, 7, (33, 37, 50)),
    ]
    for cx, cy, rx, ry, col in patches:
        for y in range(max(0, cy - ry), min(64, cy + ry + 1)):
            for x in range(max(0, cx - rx), min(64, cx + rx + 1)):
                if ((x - cx) / float(rx)) ** 2 + ((y - cy) / float(ry)) ** 2 <= 1.0:
                    r0, g0, b0, _ = px[x, y]
                    px[x, y] = ((r0 * 2 + col[0]) // 3, (g0 * 2 + col[1]) // 3, (b0 * 2 + col[2]) // 3, 255)
    # 1-2 whisper-subtle tiny crystalline specks (restrained so floor stays calm!)
    if variant % 2 == 0:
        px[19 + variant * 4, 24] = (72, 92, 124, 255)
        px[46 - variant * 3, 41] = (84, 78, 118, 255)
    return im


def _build_clean_crystal_wall_64(variant: int) -> Image.Image:
    """
    Clean, smooth-faceted monochrome quartz crystal spire (crystal_alpha1..6.png).
    Replaces noisy rocky monolith1.png so Scintillating Caves crystal walls look sleek,
    geometric, translucent, and calm when tinted by the engine!
    """
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 54, 18, 6, alpha_core=96, alpha_rim=44)

    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    def draw_clean_prism(cx: float, base_y: int, tip_y: int, half_w: float, lean: float = 0.0) -> None:
        h = max(1, base_y - tip_y)
        for y in range(tip_y, base_y + 1):
            t = (y - tip_y) / float(h)
            # Crisp hexagonal-prism bevel tip (top 26% tapers cleanly to apex)
            w = half_w * (t / 0.26) if t < 0.26 else half_w * (1.0 - 0.10 * ((t - 0.26) / 0.74))
            ccx = cx + lean * (1.0 - t)
            x0 = max(2, int(round(ccx - w)))
            x1 = min(61, int(round(ccx + w)))
            for x in range(x0, x1 + 1):
                if not (2 <= y < 60):
                    continue
                nx = (x - ccx) / max(1.0, w)
                # Clean 3-plane smooth crystal shading (no rocky noise!)
                # Subtle vertical gradient: brighter near crystalline apex, deeper toward rooted base
                v_grad = 1.08 - 0.28 * t
                if nx < -0.22:
                    # Bright left illuminated facet
                    base_val = 198 * v_grad
                elif nx < 0.28:
                    # Smooth center translucent plane
                    base_val = 158 * v_grad
                else:
                    # Shaded right plane
                    base_val = 114 * v_grad
                # Crisp bright ridge highlight separating left & center facet
                if abs(nx + 0.20) < 0.09 and t < 0.88:
                    base_val = min(226, base_val + 26)
                # Crisp dark outer crystal silhouette edge
                if x == x0 or x == x1 or y == tip_y:
                    base_val *= 0.48
                v = clamp_u8(base_val)
                # Slight cool quartz neutrality so any jewel tint looks luminous and clean
                px[x, y] = (clamp_u8(v * 0.94), clamp_u8(v * 0.98), clamp_u8(v * 1.04), 255)

    # 6 sleek, restrained geometric crystal formations (no noisy boulder clutter!)
    configs = [
        # (cx, base_y, tip_y, half_w, lean)
        [(23, 53, 25, 7.0, -3.0), (41, 53, 29, 6.5, 2.5), (32, 55, 13, 9.5, 0.5)],
        [(21, 53, 22, 8.0, -4.0), (37, 55, 16, 9.0, 2.0), (45, 54, 33, 6.0, 3.5)],
        [(26, 54, 15, 9.5, -2.5), (42, 54, 24, 7.5, 3.5), (33, 56, 36, 6.5, 0.0)],
        [(19, 53, 30, 6.5, -3.5), (32, 55, 11, 8.5, -1.0), (44, 54, 23, 7.5, 3.0)],
        [(25, 54, 20, 8.5, -2.0), (39, 54, 18, 8.5, 2.5), (31, 56, 35, 6.0, 0.5)],
        [(22, 54, 27, 7.5, -3.0), (34, 55, 14, 10.0, 1.0), (45, 53, 31, 6.0, 2.5)],
    ]
    for cx, by, ty, hw, lean in configs[variant % len(configs)]:
        draw_clean_prism(cx, by, ty, hw, lean)

    body = apply_tinted_outline_hard(body, outline_rgb=(22, 24, 38), outline_alpha=215)
    im.alpha_composite(body)
    return im


def _build_slime_floor_64() -> Image.Image:
    """Calm organic mossy-slime cavern floor (no checkerboard grid)."""
    im = Image.new("RGBA", (64, 64), (42, 62, 42, 255))
    px = im.load()
    # Base organic damp mossy stone
    for y in range(64):
        for x in range(64):
            h = ((x // 4) * 31 + (y // 4) * 67 + ((x + y) // 6) * 19) % 13
            m = 0.90 + 0.016 * h
            px[x, y] = (clamp_u8(40 * m), clamp_u8(62 * m), clamp_u8(42 * m), 255)
    # Soft irregular emerald slime puddles
    for cx, cy, rx, ry in [(19, 20, 11, 7), (45, 42, 12, 8), (38, 16, 7, 5), (16, 48, 8, 6)]:
        for y in range(max(0, cy - ry - 1), min(64, cy + ry + 2)):
            for x in range(max(0, cx - rx - 1), min(64, cx + rx + 2)):
                d = ((x - cx) / float(rx)) ** 2 + ((y - cy) / float(ry)) ** 2
                if d <= 1.0:
                    c = (56, 98, 52) if d < 0.62 else (46, 78, 46)
                    px[x, y] = (c[0], c[1], c[2], 255)
    for bx, by in [(17, 19), (43, 41), (37, 15), (15, 47)]:
        px[bx, by] = (98, 156, 76, 255)
        px[bx + 1, by] = (68, 116, 58, 255)
    return im


def _build_sealed_door_64(cracked: bool = False) -> Image.Image:
    """Heavy iron-bound runic vault door (normal & glowing cracked state)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 255))
    px = im.load()
    for y in range(64):
        for x in range(64):
            is_frame = (x < 9 or x >= 55 or y < 8 or y >= 58)
            if is_frame:
                m = 0.96 - 0.14 * (y / 64.0)
                px[x, y] = (clamp_u8(94 * m), clamp_u8(92 * m), clamp_u8(102 * m), 255)
            else:
                # Heavy iron-banded steel vault door
                band = (y in (18, 19, 20, 44, 45, 46)) or (x in (31, 32))
                lit = 0.98 - 0.18 * ((x - 9) / 46.0) - 0.16 * ((y - 8) / 50.0)
                base = (88, 92, 104) if band else (64, 66, 76)
                px[x, y] = (clamp_u8(base[0] * lit), clamp_u8(base[1] * lit), clamp_u8(base[2] * lit), 255)
    # Central glowing runic lock seal
    for y in range(24, 41):
        for x in range(24, 41):
            d = math.hypot(x - 32.0, y - 32.0)
            if 5.2 <= d <= 7.5:
                px[x, y] = (232, 178, 74, 255) if not cracked else (255, 136, 54, 255)
            elif d < 5.2:
                px[x, y] = (64, 152, 212, 255) if not cracked else (246, 86, 48, 255)
    if cracked:
        # Jagged glowing fissures radiating from seal
        for cx, cy in [(32, 32), (26, 26), (20, 20), (16, 15), (38, 27), (45, 22), (28, 39), (22, 48), (37, 40), (46, 49)]:
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if abs(dx) + abs(dy) <= 1:
                        px[cx + dx, cy + dy] = (255, 212, 92, 255)
    return im


def _build_ladder_64(going_down: bool = True, crystal: bool = False) -> Image.Image:
    """Crisp 64x64 wooden or crystalline dungeon ladder."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    if going_down:
        # Dark recessed pit opening underneath ladder
        for y in range(14, 58):
            for x in range(14, 50):
                d = max(abs(x - 31.5) / 18.0, abs(y - 36.0) / 22.0)
                if d <= 1.0:
                    c = (18, 16, 24) if d < 0.85 else (56, 52, 62)
                    px[x, y] = (c[0], c[1], c[2], 255)
    else:
        paste_crisp_pixel_shadow(im, 32, 56, 16, 5, alpha_core=100)

    rail_hi = (168, 224, 248) if crystal else (178, 128, 76)
    rail_lo = (92, 136, 176) if crystal else (112, 74, 42)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    bpx = body.load()
    # Two vertical rails
    for rx in (19, 41):
        for y in range(8, 58):
            for dx in range(4):
                c = rail_hi if dx < 2 else rail_lo
                bpx[rx + dx, y] = (c[0], c[1], c[2], 255)
    # 5 sturdy horizontal rungs
    for ry in (15, 24, 33, 42, 51):
        for x in range(20, 44):
            for dy in range(3):
                c = rail_hi if dy == 0 else rail_lo
                bpx[x, ry + dy] = (c[0], c[1], c[2], 255)
    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


def _build_signpost_64() -> Image.Image:
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 56, 13, 4, alpha_core=110)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()
    # Vertical post
    for y in range(12, 56):
        for x in range(29, 35):
            c = (138, 96, 56) if x < 32 else (96, 64, 36)
            px[x, y] = (c[0], c[1], c[2], 255)
    # Two angled wooden arrow boards
    for y in range(16, 26):
        for x in range(14, 51):
            if x > 45 and abs(y - 21) > (51 - x):
                continue
            c = (176, 132, 82) if y < 21 else (136, 94, 54)
            px[x, y] = (c[0], c[1], c[2], 255)
    for y in range(29, 38):
        for x in range(13, 48):
            if x < 18 and abs(y - 33) > (x - 12):
                continue
            c = (164, 120, 74) if y < 33 else (124, 84, 48)
            px[x, y] = (c[0], c[1], c[2], 255)
    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


def _build_barricade_64() -> Image.Image:
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 54, 24, 6, alpha_core=105)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()
    # 5 sharpened wooden palisade stakes
    for sx in (10, 20, 30, 40, 50):
        for y in range(14, 54):
            for dx in range(6):
                if y < 22 and abs(dx - 2.5) > (y - 14) * 0.4:
                    continue
                c = (156, 108, 64) if dx < 3 else (106, 70, 40)
                px[sx + dx, y] = (c[0], c[1], c[2], 255)
    # Crossbars + rope lashings
    for cy in (28, 43):
        for y in range(cy, cy + 5):
            for x in range(7, 58):
                c = (134, 92, 54) if y < cy + 2 else (92, 60, 34)
                px[x, y] = (c[0], c[1], c[2], 255)
    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


def _build_fountain_or_statue_64(is_fountain: bool = True) -> Image.Image:
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 55, 22, 6, alpha_core=105)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()
    if is_fountain:
        # Angolwen marble & glowing cerulean arcane fountain
        for y in range(30, 56):
            for x in range(10, 54):
                dx = (x - 31.5) / 21.0
                dy = (y - 43.0) / 11.5
                r2 = dx * dx + dy * dy
                if r2 <= 1.0:
                    if r2 > 0.68:
                        m = 1.08 - 0.25 * (dx + dy) * 0.5
                        px[x, y] = (clamp_u8(178 * m), clamp_u8(184 * m), clamp_u8(198 * m), 255)
                    else:
                        # Shimmering cerulean basin water
                        rip = 1.12 if ((x + y) % 5 == 0) else 0.94
                        px[x, y] = (clamp_u8(76 * rip), clamp_u8(164 * rip), clamp_u8(224 * rip), 255)
        # Central sculpted spire & arcane water jet
        for y in range(14, 44):
            w = 4 if y < 28 else 6
            for x in range(32 - w, 32 + w):
                m = 1.08 if x < 32 else 0.78
                px[x, y] = (clamp_u8(182 * m), clamp_u8(188 * m), clamp_u8(204 * m), 255)
        for ang in (-35, 0, 35):
            for t in range(1, 14):
                wx = int(round(32 + math.sin(math.radians(ang)) * t * 1.1))
                wy = int(round(13 - math.sin(t / 14.0 * math.pi) * 6 + t * 1.4))
                if 0 <= wx < 64 and 0 <= wy < 64:
                    px[wx, wy] = (176, 232, 255, 255)
                    if wx + 1 < 64:
                        px[wx + 1, wy] = (112, 194, 242, 255)
    else:
        # Sculpted weathered stone guardian knight statue on stepped plinth
        # Stepped plinth (y=46..58)
        for y in range(46, 58):
            w = 17 if y >= 52 else 14
            for x in range(32 - w, 32 + w):
                bevel = 1.12 if y in (46, 52) else (0.72 if y in (51, 57) else 1.0)
                side = 1.04 if x < 32 else 0.78
                m = bevel * side
                px[x, y] = (clamp_u8(136 * m), clamp_u8(138 * m), clamp_u8(142 * m), 255)
        # Draped stone cloak & armored torso (y=21..46)
        for y in range(21, 46):
            t = (y - 21) / 25.0
            half_w = 10.5 - 1.5 * math.sin(t * math.pi) + 2.0 * t
            for x in range(int(32 - half_w), int(32 + half_w)):
                fold = 0.08 * math.sin((x - 32) * 0.75)
                side = 1.10 if x < 31 else 0.74
                m = (0.96 + fold) * side
                px[x, y] = (clamp_u8(162 * m), clamp_u8(164 * m), clamp_u8(166 * m), 255)
        # Stone pauldrons (shoulders)
        for sx in (21, 42):
            for dy in range(-3, 4):
                for dx in range(-4, 5):
                    if dx * dx / 14.0 + dy * dy / 9.0 <= 1.0:
                        m = 1.14 if (dx < 0 and dy < 0) else 0.78
                        px[sx + dx, 24 + dy] = (clamp_u8(168 * m), clamp_u8(170 * m), clamp_u8(174 * m), 255)
        # Upright stone greatsword held down the center
        for y in range(23, 46):
            px[31, y] = (196, 200, 206, 255)
            px[32, y] = (128, 132, 138, 255)
        for x in range(26, 38):
            px[x, 29] = (182, 186, 192, 255)
            px[x, 30] = (112, 116, 124, 255)
        # Hooded/helmed head (y=9..21)
        for y in range(9, 21):
            for x in range(26, 38):
                if (x - 31.5) ** 2 / 26.0 + (y - 15.0) ** 2 / 30.0 <= 1.0:
                    m = 1.14 if x < 32 else 0.76
                    px[x, y] = (clamp_u8(174 * m), clamp_u8(176 * m), clamp_u8(180 * m), 255)
        # Dark visor slit
        for x in range(29, 35):
            px[x, 15] = (54, 56, 62, 255)
    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


def _build_farportal_64() -> Image.Image:
    """Iconic Sher'Tul golden-cyan arcane farportal ring."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    for y in range(4, 60):
        for x in range(4, 60):
            dx = (x - 31.5) / 25.0
            dy = (y - 31.5) / 25.0
            r = math.hypot(dx, dy)
            if 0.68 <= r <= 1.0:
                ang = math.atan2(dy, dx)
                rune = (int((ang + math.pi) / (math.pi / 4.0)) % 2 == 0) and (0.78 <= r <= 0.90)
                lit = 1.12 - 0.25 * (dx + dy) * 0.5
                c = (116, 224, 246) if rune else (196, 162, 84)
                px[x, y] = (clamp_u8(c[0] * lit), clamp_u8(c[1] * lit), clamp_u8(c[2] * lit), 255)
            elif r < 0.68:
                ang = math.atan2(dy, dx)
                swirl = 0.5 + 0.5 * math.sin(r * 14.0 - ang * 3.0)
                c = lerp_rgb((36, 86, 152), (146, 232, 255), swirl * (1.0 - r * 0.5))
                px[x, y] = (c[0], c[1], c[2], 245)
    return apply_tinted_outline_hard(im)


def _build_cracks_64() -> Image.Image:
    """Transparent jagged ground fissure overlay."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    pts = [(12, 16), (22, 24), (28, 32), (38, 36), (48, 48), (28, 32), (18, 44), (38, 36), (48, 22)]
    for i in range(len(pts) - 1):
        if i in (4, 6):
            continue
        x0, y0 = pts[i]
        x1, y1 = pts[i + 1]
        steps = 28
        for s in range(steps + 1):
            t = s / steps
            cx = int(round(x0 + (x1 - x0) * t))
            cy = int(round(y0 + (y1 - y0) * t))
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if 0 <= cx + dx < 64 and 0 <= cy + dy < 64:
                        if dx == 0 and dy == 0:
                            px[cx, cy] = (24, 20, 22, 235)
                        elif dx == 1 or dy == 1:
                            if px[cx + dx, cy + dy][3] == 0:
                                px[cx + dx, cy + dy] = (92, 84, 76, 155)
    return im


def _build_coffin_opened_64() -> Image.Image:
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 54, 18, 6, alpha_core=105)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()
    for y in range(10, 56):
        half_w = 10 + (y - 10) * 0.45 if y < 24 else 16.3 - (y - 24) * 0.22
        for x in range(int(32 - half_w), int(32 + half_w)):
            is_rim = abs(x - 32) > half_w - 3.2 or y < 13 or y > 52
            if is_rim:
                m = 1.06 if x < 32 else 0.74
                px[x, y] = (clamp_u8(122 * m), clamp_u8(84 * m), clamp_u8(54 * m), 255)
            else:
                px[x, y] = (28, 22, 26, 255)
    # Tilted lid leaning to right
    for y in range(16, 52):
        for x in range(44, 53):
            m = 1.04 if x < 48 else 0.76
            px[x, y] = (clamp_u8(116 * m), clamp_u8(78 * m), clamp_u8(48 * m), 255)
    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


# ─────────────────────────────────────────────────────────────────────────────
# Native 64x64 Unique Monsters (Crystals & Sandworms!)
# ─────────────────────────────────────────────────────────────────────────────

def _build_crystal_monster_64(
    ramp: Tuple[Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int], Tuple[int, int, int]],
    glow_rgb: Tuple[int, int, int],
) -> Image.Image:
    """Crisp faceted 64x64 crystalline spire cluster monster (Golden Crystal / Spellblaze Crystal)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 55, 19, 6, alpha_core=115)

    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    def draw_prism(cx: int, base_y: int, tip_y: int, half_w: int) -> None:
        h = max(1, base_y - tip_y)
        for y in range(tip_y, base_y + 1):
            t = (y - tip_y) / float(h)
            w = half_w * (t / 0.28) if t < 0.28 else half_w * (1.0 - 0.14 * ((t - 0.28) / 0.72))
            for x in range(int(round(cx - w)), int(round(cx + w)) + 1):
                if not (0 <= x < 64 and 0 <= y < 64):
                    continue
                nx = (x - cx) / max(1.0, w)
                # Faceted 3-plane crystal shading (bright left facet, mid center, deep right facet)
                if nx < -0.25:
                    col = ramp[3] if t < 0.35 else ramp[2]
                elif nx < 0.30:
                    col = ramp[2] if t < 0.55 else ramp[1]
                else:
                    col = ramp[1] if t < 0.30 else ramp[0]
                # Crisp bright ridge line down center-left
                if abs(nx + 0.18) < 0.12 and t < 0.85:
                    col = ramp[3]
                px[x, y] = (col[0], col[1], col[2], 255)

    # Back flanking shards, then main central spire, then front crystal cluster
    draw_prism(19, 53, 21, 7)
    draw_prism(45, 53, 24, 7)
    draw_prism(32, 55, 8, 11)
    draw_prism(25, 56, 33, 6)
    draw_prism(39, 56, 35, 5)

    # Tiny floating arcane sparkle dots near apex
    for sx, sy in [(20, 14), (44, 17), (32, 4)]:
        px[sx, sy] = (glow_rgb[0], glow_rgb[1], glow_rgb[2], 255)

    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


def _build_sandworm_64(queen: bool = False) -> Image.Image:
    """Crisp 64x64 segmented coiled ochre-gold giant Sandworm / Sandworm Queen with gaping mandibles."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 55, 22 if queen else 18, 6, alpha_core=120)

    body_im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    bpx = body_im.load()

    def disc(cx: float, cy: float, r: float, rgb: Tuple[int, int, int]) -> None:
        r2 = r * r
        for y in range(max(0, int(cy - r) - 1), min(64, int(cy + r) + 2)):
            for x in range(max(0, int(cx - r) - 1), min(64, int(cx + r) + 2)):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r2:
                    bpx[x, y] = (rgb[0], rgb[1], rgb[2], 255)

    if queen:
        ramp = ((88, 52, 26), (146, 94, 42), (206, 148, 68), (246, 208, 126))
        belly = (232, 186, 108)
    else:
        ramp = ((84, 58, 34), (138, 102, 56), (186, 144, 84), (228, 192, 132))
        belly = (212, 176, 118)

    # Segmented coiled body path (tail -> middle coil -> reared head)
    segs = [
        (48, 50, 5.5), (42, 53, 6.8), (34, 54, 7.6), (25, 52, 8.2),
        (18, 46, 8.6), (18, 38, 9.0), (24, 32, 9.4), (33, 28, 10.2 if queen else 9.0),
        (37, 21, 11.4 if queen else 9.6),
    ]
    # Pass 1: dark outline silhouette
    for cx, cy, r in segs:
        disc(cx, cy, r + 1.1, ramp[0])
    # Pass 2: segmented armored rings with crisp plate bands
    for idx, (cx, cy, r) in enumerate(segs):
        disc(cx, cy, r, ramp[1])
        disc(cx - 1.2, cy - 1.4, r * 0.78, ramp[2])
        if idx % 2 == 0:
            disc(cx - 2.0, cy - 2.2, r * 0.45, ramp[3])
        else:
            disc(cx + 1.2, cy + 1.5, r * 0.45, belly)

    # Gaping dark maw & ivory teeth/mandibles on reared head
    hx, hy = 39, 19
    disc(hx + 2, hy, 6.2 if queen else 5.0, (44, 16, 20))
    disc(hx + 3, hy, 4.2 if queen else 3.2, (112, 28, 34))
    # Ring of crisp ivory teeth + side pincers
    for ang in range(-120, 140, 45):
        a = math.radians(ang)
        tx = hx + 2 + (5.8 if queen else 4.6) * math.cos(a)
        ty = hy + (5.8 if queen else 4.6) * math.sin(a)
        disc(tx, ty, 1.35, (248, 240, 214))

    if queen:
        # Royal crimson-gold carapace crown spikes on Queen's crest
        for sx, sy in [(30, 11), (35, 9), (41, 10)]:
            disc(sx, sy, 2.2, (186, 46, 38))
            disc(sx - 0.5, sy - 0.6, 1.1, (252, 204, 112))

    body = apply_tinted_outline_hard(body_im)
    im.alpha_composite(body)
    return im


def _tint_sprite_rgb(
    im: Image.Image,
    mult: Tuple[float, float, float],
    add: Tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> Image.Image:
    out = im.convert("RGBA").copy()
    px = out.load()
    w, h = out.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            px[x, y] = (
                clamp_u8(r * mult[0] + add[0]),
                clamp_u8(g * mult[1] + add[1]),
                clamp_u8(b * mult[2] + add[2]),
                a,
            )
    return out


# ─────────────────────────────────────────────────────────────────────────────
# MAIN ENTRYPOINT + BIOME/WORLDMAP ALIASES
# ─────────────────────────────────────────────────────────────────────────────

def get_terrain_patterns() -> List[Tuple[str, str]]:
    """Priority biome, transparent forest canopy & worldmap terrain patterns (contract-verified heights!)."""
    return [
        # Transparent Worldmap forest canopy overlays (exact per-species 2-tile vs 1-tile heights from wilderness/grids.lua!)
        ("^terrain/worldmap/WM_norm_trees_[25]", "terrain/trees/tall_oak_summer.png"),
        ("^terrain/worldmap/WM_norm_trees_", "terrain/trees/small_tree_summer.png"),
        ("^terrain/worldmap/WM_pines_[2456]", "terrain/trees/tall_pine_summer.png"),
        ("^terrain/worldmap/WM_pines_", "terrain/trees/small_tree_summer.png"),
        ("^terrain/worldmap/WM_oldforest_[2456]", "terrain/trees/tall_oak_summer.png"),
        ("^terrain/worldmap/WM_oldforest_", "terrain/trees/small_tree_summer.png"),
        ("^terrain/worldmap/WM_burnttrees_[25]", "terrain/trees/tall_burnt.png"),
        ("^terrain/worldmap/WM_burnt", "terrain/trees/small_tree_burnt.png"),
        ("^terrain/worldmap/WM_snow_.*_[2456]", "terrain/trees/tall_pine_winter.png"),
        ("^terrain/worldmap/WM_snow_", "terrain/trees/small_pine_winter.png"),
        ("^terrain/worldmap/WM_green_elvenwood_[24568]", "terrain/trees/tall_oak_summer.png"),
        ("^terrain/worldmap/WM_green_elvenwood_", "terrain/trees/small_tree_summer.png"),
        ("^terrain/worldmap/WM_jungle_[2456]", "terrain/trees/jungle_tree_tall.png"),
        ("^terrain/worldmap/WM_jungle_", "terrain/trees/jungle_tree_alpha.png"),
        ("^terrain/worldmap/WM_palms_[25]", "terrain/trees/palm_tall.png"),
        ("^terrain/worldmap/WM_palms_", "terrain/trees/palm_alpha.png"),
        ("^terrain/worldmap/WM_palm.*_[25]", "terrain/trees/palm_tall.png"),
        ("^terrain/worldmap/WM_palm", "terrain/trees/palm_alpha.png"),
        ("^terrain/worldmap/WM_.*_[2456]", "terrain/trees/tall_oak_summer.png"),
        ("^terrain/worldmap/WM_", "terrain/trees/small_tree_summer.png"),

        # Special forest makeTrees() numbered variants (P0-01: Point Zero dark snow & Last Hope Graveyard swamp!)
        ("^terrain/tree_dark_snow1[0-3]", "terrain/trees/dark_snow_tall.png"),
        ("^terrain/tree_dark_snow", "terrain/trees/dark_snow_small.png"),
        ("^terrain/swamptree3", "terrain/trees/swamp_tall.png"),
        ("^terrain/swamptree", "terrain/trees/swamp_small.png"),

        # Transparent layered forest trees (Grid:makeNewTrees exact height contract!)
        # P1-02: small_burned_tree_01 has ONLY shadow+trunk (no foliage!) -> render trunk as small burnt tree!
        ("^terrain/trees/small_burned_tree_01_trunk", "terrain/trees/small_tree_burnt.png"),
        ("^terrain/trees/.*shadow", "invis.png"),
        ("^terrain/trees/.*trunk", "invis.png"),
        # P1-02: small_burned_tree_02/03 foliage MUST precede generic small_ rules!
        ("^terrain/trees/small_burned_", "terrain/trees/small_tree_burnt.png"),
        ("^terrain/trees/burned_", "terrain/trees/tall_burnt.png"),
        # P1-01: small_cypress is tall=-1 (2-tile high!) in both mountain.lua & forest.lua!
        ("^terrain/trees/small_cypress.*winter", "terrain/trees/tall_pine_winter.png"),
        ("^terrain/trees/small_cypress", "terrain/trees/tall_pine_summer.png"),
        # P1-01: light_small_narrow_pine & light_small_wider_pine are tall=0 (1-tile!) in forest.lua!
        ("^terrain/trees/light_small_.*winter", "terrain/trees/small_pine_winter.png"),
        ("^terrain/trees/light_small_", "terrain/trees/small_tree_summer.png"),
        # Remaining small_ / tiny_ species (tall=0 -> 64x64)
        ("^terrain/trees/small_.*winter", "terrain/trees/small_pine_winter.png"),
        ("^terrain/trees/tiny_.*winter", "terrain/trees/small_pine_winter.png"),
        ("^terrain/trees/small_.*autumn", "terrain/trees/small_tree_autumn.png"),
        ("^terrain/trees/tiny_.*autumn", "terrain/trees/small_tree_autumn.png"),
        ("^terrain/trees/small_", "terrain/trees/small_tree_summer.png"),
        ("^terrain/trees/tiny_", "terrain/trees/small_tree_summer.png"),
        # Remaining tall=-1 species (elm, pine, light_pine, cypress, oak, elventree, fat_elventree -> 64x128)
        ("^terrain/trees/.*pine.*winter", "terrain/trees/tall_pine_winter.png"),
        ("^terrain/trees/.*cypress.*winter", "terrain/trees/tall_pine_winter.png"),
        ("^terrain/trees/.*winter", "terrain/trees/tall_elm_winter.png"),
        ("^terrain/trees/.*autumn", "terrain/trees/tall_autumn.png"),
        ("^terrain/trees/.*bare", "terrain/trees/tall_burnt.png"),
        ("^terrain/trees/.*pine", "terrain/trees/tall_pine_summer.png"),
        ("^terrain/trees/.*cypress", "terrain/trees/tall_pine_summer.png"),
        ("^terrain/trees/", "terrain/trees/tall_oak_summer.png"),

        # P1-03: Transparent numbered jungle trees (1-6=1-tile, 7-17=2-tile), palms (1-4=1-tile, 5-8=2-tile) & underground mushrooms!
        ("^terrain/jungle/jungle_tree_1[0-7]", "terrain/trees/jungle_tree_tall.png"),
        ("^terrain/jungle/jungle_tree_[7-9]", "terrain/trees/jungle_tree_tall.png"),
        ("^terrain/jungle/jungle_tree_", "terrain/trees/jungle_tree_alpha.png"),
        ("^terrain/jungle/jungle_plant_", "terrain/trees/jungle_plant_alpha.png"),
        ("^terrain/palmtree_alpha[5-8]", "terrain/trees/palm_tall.png"),
        ("^terrain/palmtree_alpha", "terrain/trees/palm_alpha.png"),
        ("^terrain/tree_alpha", "terrain/trees/small_tree_summer.png"),
        ("^terrain/rocky_snowy_tree", "terrain/snowy_tree.png"),
        ("^terrain/mushrooms/.*trunk", "invis.png"),
        ("^terrain/mushrooms/.*shadow", "invis.png"),
        ("^terrain/mushrooms/.*creep_", "terrain/slime/slime_floor_01.png"),
        ("^terrain/mushrooms/.*underground_floor", "terrain/slime/slime_floor_01.png"),
        ("^terrain/mushrooms/small_dreamy.*head", "terrain/mushrooms/small_dreamy_mushroom.png"),
        ("^terrain/mushrooms/dreamy.*head", "terrain/mushrooms/tall_dreamy_mushroom.png"),
        ("^terrain/mushrooms/small_gloomy.*head", "terrain/mushrooms/small_gloomy_mushroom.png"),
        ("^terrain/mushrooms/gloomy.*head", "terrain/mushrooms/tall_gloomy_mushroom.png"),
        ("^terrain/mushrooms/small_slimy.*head", "terrain/mushrooms/small_slimy_mushroom.png"),
        ("^terrain/mushrooms/slimy.*head", "terrain/mushrooms/tall_slimy_mushroom.png"),
        ("^terrain/mushrooms/.*_head_", "terrain/mushrooms/tall_dreamy_mushroom.png"),

        # P1-08: Particle VFX terrain sprites (resolved cleanly via Particles.lua, 100% transparent!)
        ("^terrain/temporal_instability_yellow", "terrain/temporal_instability_yellow.png"),
        ("^terrain/temporal_instability_blue", "terrain/temporal_instability_blue.png"),
        ("^terrain/temporal_instability", "terrain/temporal_instability_blue.png"),
        ("^terrain/farportal%-void%-vortex", "terrain/farportal-void-vortex.png"),
        ("^terrain/farportal%-blue%-vortex", "terrain/farportal-blue-vortex.png"),
        ("^terrain/death_door_swirl", "terrain/death_door_swirl.png"),
        ("^terrain/death_door_", "terrain/death_door_01.png"),
        ("^terrain/wormhole", "terrain/wormhole.png"),
        ("^terrain/shertul_flying_castle_orbiter", "terrain/farportal-blue-vortex.png"),

        # Dark grass & Elven tree houses
        ("^terrain/grass/dark_grass", "terrain/grass/dark_grass_main_01.png"),
        ("^terrain/large_snow_tree_house", "terrain/large_snow_tree_house.png"),
        ("^terrain/large_tree_house", "terrain/large_tree_house.png"),

        # Dedicated dungeon biome walls & floors (check before generic wall/floor!)
        ("^terrain/cave/.*wall", "terrain/cave/cave_wall_01.png"),
        ("^terrain/cave/", "terrain/cave/cave_floor_1_01.png"),
        ("^terrain/sand/.*wall", "terrain/sand/sand_wall_01.png"),
        ("^terrain/sand/", "terrain/sand/sand_floor_01.png"),
        ("^terrain/bone_wall", "terrain/bone_wall_01.png"),
        ("^terrain/bone/.*wall", "terrain/bone_wall_01.png"),
        ("^terrain/bone/", "terrain/bone/bone_floor_01.png"),
        ("^terrain/gothic_walls/", "terrain/gothic_walls/gothic_wall_01.png"),
        ("^terrain/slimed_walls/", "terrain/slimed_walls/slimed_wall_01.png"),
        ("^terrain/slime/", "terrain/slime/slime_floor_01.png"),
        ("^terrain/wooden_barricade/", "terrain/wooden_barricade/wooden_barricade_01.png"),
        ("^terrain/maze_rock", "terrain/maze_rock.png"),
        ("^terrain/maze_floor", "terrain/maze_floor.png"),
        ("^terrain/crystal_floor", "terrain/crystal_floor1.png"),
        ("^terrain/crystal_ladder_up", "terrain/crystal_ladder_up.png"),
        ("^terrain/crystal_ladder_down", "terrain/crystal_ladder_down.png"),
        ("^terrain/ladder_up", "terrain/ladder_up.png"),
        ("^terrain/ladder_down", "terrain/ladder_down.png"),
        ("^terrain/sealed_door_cracked", "terrain/sealed_door_cracked.png"),
        ("^terrain/sealed_door", "terrain/sealed_door.png"),
        ("^terrain/altar", "terrain/altar.png"),
        ("^terrain/coffin_opened", "terrain/coffin_opened_01_64.png"),
        ("^terrain/coffin", "terrain/coffin_unopened_01_64.png"),
        ("^terrain/farportal", "terrain/farportal-base.png"),
        ("^terrain/statues/angolwen_fountain", "terrain/statues/angolwen_fountain.png"),
        ("^terrain/statues/", "terrain/statues/statue_01.png"),
        ("^terrain/cracks/", "terrain/cracks/ground_9_01.png"),
        ("^terrain/signpost", "terrain/signpost.png"),
    ]


def get_npc_patterns() -> List[Tuple[str, str]]:
    return [
        # P1-05: Strict insects & flight-shadows BEFORE demon/undead patterns so zero hijacks occur!
        ("^npc/insect_ritch", "npc/hornet_swarm.png"),
        ("^npc/birds_eagle_shadow", "npc/birds_eagle_shadow_01.png"),
        ("^npc/birds_eagle", "npc/birds_eagle01.png"),
        ("^npc/.*phoenix", "npc/animal_bird_phoenix.png"),

        # P1-07: High-impact combat states, traps & iconic bosses (NEVER bandit fallback!)
        ("^npc/iceblock", "npc/iceblock.png"),
        ("^npc/trap_bladestorm_swish_02", "npc/trap_bladestorm_swish_02.png"),
        ("^npc/trap_bladestorm_swish", "npc/trap_bladestorm_swish_01.png"),
        ("^npc/atamathon_broken", "npc/atamathon_broken.png"),
        ("^npc/.*athamathon", "npc/atamathon.png"),
        ("^npc/atamathon", "npc/atamathon.png"),
        ("^npc/arcane_eye", "npc/arcane_eye.png"),
        ("^npc/bone_grab_pin", "npc/bone_grab_pin.png"),
        ("^npc/stone_shader", "npc/stone_shader.png"),
        ("^npc/dream_seed", "npc/dream_seed.png"),
        ("^npc/seed_of_dreams", "npc/seed_of_dreams.png"),
        ("^npc/lure", "npc/lure.png"),
        ("^npc/.*the_eidolon", "npc/unknown_unknown_the_eidolon.png"),
        ("^npc/spellblaze_simulacrum", "npc/spellblaze_simulacrum.png"),

        # Core bosses & rodents (check crystal_rat BEFORE any crystal patterns!)
        ("^npc/.*crystal_rat", "npc/vermin_rodent_giant_crystal_rat.png"),
        ("^npc/.*bunny", "npc/vermin_rodent_cute_little_bunny.png"),
        ("^npc/.*norgos.*frozen", "npc/animal_bear_norgos_the_frozen.png"),
        ("^npc/.*norgos", "npc/animal_bear_norgos_the_guardian.png"),
        ("^npc/.*snaproot", "npc/giant_treant_snaproot.png"),
        ("^npc/.*sandworm.*queen", "npc/vermin_sandworm_sandworm_queen.png"),
        ("^npc/.*sandworm", "npc/vermin_sandworm_sandworm.png"),

        # Colored crystal monsters (narrowed strictly so crystal_rat is NEVER hijacked!)
        ("^npc/.*spellblaze_crystal", "npc/spellblaze_crystal.png"),
        ("^npc/crystal_darkred", "npc/crystal_darkred.png"),
        ("^npc/crystal_red", "npc/crystal_red.png"),
        ("^npc/crystal_blue", "npc/crystal_blue.png"),
        ("^npc/crystal_black", "npc/crystal_black.png"),
        ("^npc/crystal_violet", "npc/crystal_violet.png"),
        ("^npc/crystal_", "npc/crystal_npc.png"),
        ("^npc/immovable_crystal", "npc/immovable_crystal_golden_crystal.png"),

        # All Plant Monsters (honey tree, giant venus flytrap, rimebark, treants, poison ivy)
        ("^npc/.*honey_tree", "npc/immovable_plants_honey_tree.png"),
        ("^npc/.*venus_flytrap", "npc/immovable_plants_giant_venus_flytrap.png"),
        ("^npc/.*rimebark", "npc/immovable_plants_rimebark.png"),

        # Aquatic & Minor Demons (P1-05: exact _imp%.png$ word boundary — NEVER hijacks ritch_impaler!)
        ("^npc/.*water_imp", "npc/aquatic_demon_water_imp.png"),
        ("^npc/.*walrog", "npc/aquatic_demon_walrog.png"),
        ("^npc/.*fire_imp", "npc/demon_minor_fire_imp.png"),
        ("^npc/.*quasit", "npc/demon_minor_quasit.png"),
        ("^npc/.*wretchling", "npc/demon_minor_wretchling.png"),
        ("^npc/demon_minor", "npc/demon_minor_fire_imp.png"),
        ("^npc/.*_imp%.png$", "npc/demon_minor_fire_imp.png"),

        # Non-humanoid species rescued from generic bandit fallback!
        ("^npc/.*flying_skull", "npc/undead_skull_flying_skull.png"),
        ("^npc/.*lord_of_skulls_magus", "npc/skeleton_mage.png"),
        ("^npc/.*lord_of_skulls", "npc/armored_skeleton_warrior.png"),
        ("^npc/.*mummy", "npc/undead_mummy_rotting_mummy.png"),
        ("^npc/giant_ogre", "npc/giant_ogre_ogre_mauler.png"),
        ("^npc/humanoid_ogre", "npc/giant_ogre_ogre_mauler.png"),
        ("^npc/.*feline.*snow", "npc/animal_feline_snow_cat.png"),
        ("^npc/.*feline.*tiger", "npc/animal_feline_tiger.png"),
        ("^npc/.*feline", "npc/animal_feline_panther.png"),
        ("^npc/.*kitty", "npc/animal_feline_snow_cat.png"),
        ("^npc/.*dragon_turtle", "npc/aquatic_critter_dragon_turtle.png"),
        ("^npc/.*summoner_turtle", "npc/aquatic_critter_dragon_turtle.png"),
        ("^npc/aquatic_critter.*eel", "npc/aquatic_critter_giant_eel.png"),
        ("^npc/aquatic_critter.*squid", "npc/aquatic_critter_squid.png"),
        ("^npc/undead_shadow", "npc/dread.png"),
        ("^npc/shadow%-", "npc/dread.png"),
        ("^npc/temp_hound", "npc/canine_w.png"),
        ("^npc/animal_canine", "npc/canine_w.png"),
        # P1-06: Fixed real existing disk path (npc/jelly-blue.png, NOT nonexistent vermin_jellies_blue_jelly!)
        ("^npc/immovable_jelly", "npc/jelly-blue.png"),
        ("^npc/summoner_hydra", "npc/dragon_fire_fire_wyrm.png"),
        ("^npc/dragon_water", "npc/dragon_cold_ice_wyrm.png"),
        ("^npc/dragon_wild", "npc/dragon_cold_ice_wyrm.png"),
        ("^npc/undead_giant", "npc/armored_skeleton_warrior.png"),

        # Existing bosses & molds
        ("^npc/.*sand_wyrm", "npc/dragon_sand_corrupted_sand_wyrm.png"),
        ("^npc/.*varsha", "npc/dragon_fire_varsha_the_writhing.png"),
        ("^npc/.*pale_drake", "npc/undead_skeleton_pale_drake.png"),
        ("^npc/.*minotaur_of_the_labyrinth", "npc/giant_minotaur_minotaur_of_the_labyrinth.png"),
        ("^npc/.*linaniil", "npc/humanoid_human_linaniil_supreme_archmage.png"),
        ("^npc/immovable_molds.*skeletal", "npc/immovable_molds_skeletal_mold.png"),
        ("^npc/immovable_molds.*grey", "npc/immovable_molds_grey_mold.png"),
        ("^npc/immovable_molds.*green", "npc/immovable_molds_green_mold.png"),
        ("^npc/immovable_molds.*shining", "npc/immovable_molds_shining_mold.png"),
        ("^npc/immovable_molds.*luminous", "npc/immovable_molds_shining_mold.png"),
        ("^npc/immovable_molds", "npc/immovable_molds_brown_mold.png"),
    ]


# ─────────────────────────────────────────────────────────────────────────────
# Natural 2.5D Connected Granite Dungeon Walls & Organic Stone Floors
# (Eliminates repetitive uniform bricks & boxed tile seams!)
# ─────────────────────────────────────────────────────────────────────────────

def _stone_hash(x: int, y: int, seed: int = 0) -> float:
    """Deterministic pseudo-random float in [0, 1)."""
    n = (x * 374761393 + y * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFF) / 65535.0


def _build_seamless_wall_roof(variant: int) -> Image.Image:
    """64x64 seamless interior fortress wall top/roof slab (ZERO border seams!)."""
    im = Image.new("RGBA", (64, 64), (34, 35, 42, 255))
    px = im.load()
    # Seamless tileable organic dark-slate rock mass (darker than floor so corridors pop!)
    for y in range(64):
        ay = (y / 64.0) * 2.0 * math.pi
        for x in range(64):
            ax = (x / 64.0) * 2.0 * math.pi
            n = (
                0.42 * math.sin(ax + ay + variant * 1.1)
                + 0.30 * math.cos(ax * 2 - ay + variant * 0.7)
                + 0.20 * math.sin(ax * 2 + ay * 2 - variant * 1.5)
                + 0.14 * math.cos(ax * 3 - ay * 2 + variant * 2.1)
            )
            grain = (_stone_hash(x, y, 100 + variant) - 0.5) * 0.08
            m = 0.96 + 0.09 * n + grain
            # Very subtle large dressed roof slab joints (low contrast, non-grid!)
            jy = (y + (variant * 17)) % 32
            jx = (x + ((y + variant * 17) // 32) * 23 + variant * 11) % 32
            if jy == 0 or jx == 0:
                m *= 0.84
            elif jy == 1 or jx == 1:
                m *= 1.05
            px[x, y] = (clamp_u8(34 * m), clamp_u8(36 * m), clamp_u8(43 * m), 255)

    if variant == 1:
        # Subtle organic diagonal fracture line on roof slab
        pts = [(14, 18), (22, 25), (31, 29), (39, 38), (46, 43)]
        for i in range(len(pts) - 1):
            x0, y0 = pts[i]; x1, y1 = pts[i + 1]
            for s in range(18):
                t = s / 17.0
                cx, cy = int(round(x0 + (x1 - x0) * t)), int(round(y0 + (y1 - y0) * t))
                px[cx, cy] = (20, 21, 26, 255)
                if cy + 1 < 64:
                    r, g, b, _ = px[cx, cy + 1]
                    px[cx, cy + 1] = (clamp_u8(r * 1.16), clamp_u8(g * 1.16), clamp_u8(b * 1.16), 255)
    elif variant == 2:
        # Faint moss specks tucked along a roof crevice
        for mx, my in [(18, 28), (19, 28), (20, 29), (21, 29), (44, 48), (45, 48), (45, 49)]:
            px[mx, my] = (44, 62, 42, 255)
    elif variant == 3:
        # Subtle weathered stone chips / dust patches
        for sx, sy, sr in [(24, 20, 5), (46, 42, 6)]:
            for dy in range(-sr, sr + 1):
                for dx in range(-sr, sr + 1):
                    if dx * dx + dy * dy <= sr * sr and 0 <= sx + dx < 64 and 0 <= sy + dy < 64:
                        r, g, b, _ = px[sx + dx, sy + dy]
                        px[sx + dx, sy + dy] = (clamp_u8(r * 1.10), clamp_u8(g * 1.09), clamp_u8(b * 1.06), 255)
    return im


def _build_organic_ashlar_wall_face(variant: int) -> Image.Image:
    """
    64x64 natural south-facing medieval ashlar stone wall (ZERO left/right tile seams!).
    Top 18px merges seamlessly into granite_wall_top_*, followed by an organic chipped stone
    cornice and 3 irregular courses of large hand-dressed stone blocks (16-28px wide).
    """
    im = _build_seamless_wall_roof(variant % 4)
    px = im.load()

    # Irregular hand-dressed stone courses (heights sum to 44px: y=20..63)
    # Course boundaries wrap cleanly at x=0/64 (every course starts/ends mid-block or aligned cleanly!)
    course_defs = [
        # (y_start, y_end, list of joint x positions inside 0..64)
        (20, 35, [11, 34, 53]),
        (35, 50, [21, 45]),
        (50, 64, [7, 29, 51]),
    ]
    # Shift joints per variant while preserving seamless horizontal wrap
    shift_x = (variant * 13) % 64

    # Precompute stone palette variations (natural limestone/slate subtle warm-cool drift)
    stone_tints = [
        (1.00, 0.99, 0.98),
        (0.93, 0.94, 0.99),
        (1.04, 1.01, 0.94),
        (0.89, 0.90, 0.94),
        (0.98, 0.96, 0.92),
        (0.95, 0.98, 0.96),
    ]

    # Organic chipped cornice edge line around y=17..20 (subtle +/-1px natural wear)
    cornice_y = []
    for x in range(64):
        wob = 0 if ((x + variant * 5) % 19 > 2) else 1
        cornice_y.append(18 + wob)

    # Render cornice bevel (y = cornice_y - 2 .. cornice_y + 1)
    for x in range(64):
        cy = cornice_y[x]
        grain = (_stone_hash(x, cy, 400 + variant) - 0.5) * 0.10
        # Warm-lit upper stone lip
        m_hi = 1.0 + grain
        px[x, cy - 2] = (clamp_u8(62 * m_hi), clamp_u8(64 * m_hi), clamp_u8(72 * m_hi), 255)
        px[x, cy - 1] = (clamp_u8(102 * m_hi), clamp_u8(101 * m_hi), clamp_u8(104 * m_hi), 255)
        px[x, cy]     = (clamp_u8(84 * m_hi), clamp_u8(83 * m_hi), clamp_u8(88 * m_hi), 255)
        px[x, cy + 1] = (clamp_u8(36 * m_hi), clamp_u8(36 * m_hi), clamp_u8(42 * m_hi), 255)

    # Render large hand-dressed stone blocks for each course
    for ci, (y0, y1, joints) in enumerate(course_defs):
        # Compute wrapped joint positions for this variant
        wjoints = sorted(((j + shift_x) % 64) for j in joints)
        # Build wrapped block intervals (start_x, width, block_id)
        intervals: List[Tuple[int, int, int]] = []
        for idx in range(len(wjoints)):
            sx = wjoints[idx]
            ex = wjoints[(idx + 1) % len(wjoints)]
            w = (ex - sx) % 64
            if w == 0:
                w = 64
            intervals.append((sx, w, ci * 10 + idx + variant * 3))

        for y in range(y0, y1):
            local_y = y - y0
            course_h = y1 - y0
            # Vertical lighting gradient (top course brightest, bottom grounded with ambient occlusion)
            v_shade = 0.96 - 0.24 * ((y - 20) / 44.0)
            if y >= 59:
                v_shade *= 0.80 - 0.04 * (y - 59)

            for sx, bw, bid in intervals:
                tint = stone_tints[bid % len(stone_tints)]
                b_luma = 0.90 + 0.16 * _stone_hash(bid, ci, 700 + variant)
                for dx in range(bw):
                    x = (sx + dx) % 64
                    if y <= cornice_y[x] + 1:
                        continue
                    # Distance to block edges for hand-chiseled bevel + dark recessed mortar
                    d_left = dx
                    d_right = bw - 1 - dx
                    d_top = local_y
                    d_bot = course_h - 1 - local_y

                    # Mortar seam (with tiny organic irregularity so joints aren't laser-straight)
                    chipped_corner = (d_left + d_top <= 1) or (d_right + d_top <= 1) or (d_left + d_bot <= 1) or (d_right + d_bot <= 1)
                    is_mortar = (d_top == 0) or (d_left == 0) or chipped_corner
                    if is_mortar:
                        mg = 0.92 + 0.16 * _stone_hash(x, y, 900)
                        px[x, y] = (clamp_u8(34 * mg), clamp_u8(34 * mg), clamp_u8(40 * mg), 255)
                        continue

                    # Subtle chiseled stone surface texture + directional bevels
                    bevel = 1.0
                    if d_top == 1:
                        bevel = 1.18
                    elif d_top == 2:
                        bevel = 1.06
                    elif d_bot == 0:
                        bevel = 0.72
                    elif d_bot == 1:
                        bevel = 0.86
                    if d_left == 1:
                        bevel *= 1.08
                    elif d_right == 0:
                        bevel *= 0.82

                    # Organic fine granite grain + soft mottled stone face
                    n_face = math.sin(x * 0.27 + y * 0.21 + bid) * 0.05 + (_stone_hash(x, y, 500 + bid) - 0.5) * 0.10
                    m = v_shade * b_luma * bevel * (1.0 + n_face)
                    base_r, base_g, base_b = 104.0 * tint[0], 103.0 * tint[1], 108.0 * tint[2]
                    px[x, y] = (clamp_u8(base_r * m), clamp_u8(base_g * m), clamp_u8(base_b * m), 255)

    # Variant-specific organic character details (so long walls never look identical!)
    if variant == 2:
        # Jagged diagonal weathered fissure crack running across middle blocks
        pts = [(22, 22), (25, 28), (24, 34), (29, 41), (28, 48), (33, 55)]
        for i in range(len(pts) - 1):
            x0, y0 = pts[i]; x1, y1 = pts[i + 1]
            for s in range(14):
                t = s / 13.0
                cx, cy = int(round(x0 + (x1 - x0) * t)), int(round(y0 + (y1 - y0) * t))
                if 20 <= cy < 62:
                    px[cx, cy] = (24, 24, 30, 255)
                    if cx + 1 < 64:
                        r, g, b, _ = px[cx + 1, cy]
                        px[cx + 1, cy] = (clamp_u8(r * 1.16), clamp_u8(g * 1.16), clamp_u8(b * 1.15), 255)
    elif variant == 3:
        # Damp dungeon water seepage dark vertical streak + slightly recessed basal stone
        for y in range(20, 63):
            for x in range(16, 48):
                dx = abs(x - 32 + 2.5 * math.sin(y * 0.18))
                if dx < 9.0:
                    damp = 1.0 - 0.26 * (1.0 - dx / 9.0) * (0.4 + 0.6 * ((y - 20) / 44.0))
                    r, g, b, _ = px[x, y]
                    px[x, y] = (clamp_u8(r * damp * 0.94), clamp_u8(g * damp), clamp_u8(b * damp * 0.98), 255)
    elif variant == 4:
        # Forged dark-iron wall mounting ring / bracket on center block (classic dungeon detail!)
        cx, cy = 32, 38
        # Iron rosette plate
        for dy in range(-3, 4):
            for dx in range(-3, 4):
                if dx * dx + dy * dy <= 10:
                    lit = 1.25 if (dx < 0 and dy < 0) else 0.72
                    px[cx + dx, cy - 3 + dy] = (clamp_u8(66 * lit), clamp_u8(68 * lit), clamp_u8(76 * lit), 255)
        # Hanging iron ring + subtle drop shadow
        for ang in range(0, 360, 8):
            a = math.radians(ang)
            rx = int(round(cx + 6.0 * math.cos(a)))
            ry = int(round(cy + 3.0 + 6.0 * math.sin(a)))
            if 22 <= ry < 61:
                if ry + 1 < 62:
                    r, g, b, _ = px[rx, ry + 1]
                    px[rx, ry + 1] = (clamp_u8(r * 0.55), clamp_u8(g * 0.55), clamp_u8(b * 0.55), 255)
                lit = 1.25 if (math.cos(a) < 0 and math.sin(a) < 0) else 0.72
                px[rx, ry] = (clamp_u8(76 * lit), clamp_u8(80 * lit), clamp_u8(88 * lit), 255)
    elif variant == 5:
        # Hanging dark-emerald dungeon moss & creeping ivy spilling over the cornice
        clumps = [(14, 17, 16), (22, 18, 22), (38, 17, 13), (46, 18, 19)]
        for mx, my0, length in clumps:
            for dy in range(length):
                y = my0 + dy
                if y >= 62:
                    break
                spread = max(1, int(round(3.8 * (1.0 - dy / float(length + 2)))))
                for dx in range(-spread, spread + 1):
                    x = (mx + dx) % 64
                    if _stone_hash(x, y, 888) < 0.78:
                        lit = 1.18 if dx < 0 else (0.72 if dx == spread else 0.94)
                        px[x, y] = (clamp_u8(46 * lit), clamp_u8(86 * lit), clamp_u8(44 * lit), 255)

    return im


def _build_wall_edge_overlays() -> Dict[str, Image.Image]:
    """Subtle directional bevel trims applied ONLY on wall edges bordering open floor + floor drop shadow."""
    out: Dict[str, Image.Image] = {}

    # North edge rim (sunlit carved top-lip along y=0..3)
    en = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = en.load()
    for x in range(64):
        px[x, 0] = (18, 18, 24, 230)
        px[x, 1] = (92, 94, 104, 210)
        px[x, 2] = (70, 72, 82, 130)
    out["terrain/wall_edge_n.png"] = en

    # West edge rim (lit stone side edge along x=0..2)
    ew = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = ew.load()
    for y in range(64):
        px[0, y] = (18, 18, 24, 225)
        px[1, y] = (86, 88, 98, 175)
        px[2, y] = (64, 66, 76, 90)
    out["terrain/wall_edge_w.png"] = ew

    # East edge rim (shaded stone side edge along x=61..63)
    ee = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = ee.load()
    for y in range(64):
        px[63, y] = (14, 14, 20, 235)
        px[62, y] = (24, 24, 32, 155)
        px[61, y] = (28, 28, 36, 75)
    out["terrain/wall_edge_e.png"] = ee

    # South floor cast shadow (soft 16px ambient occlusion shadow cast onto floor immediately below wall!)
    sh = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = sh.load()
    for y in range(16):
        a = int(round(138 * ((1.0 - y / 16.0) ** 1.45)))
        for x in range(64):
            px[x, y] = (10, 10, 16, a)
    out["terrain/wall_floor_shadow.png"] = sh
    return out


def _build_organic_dungeon_floor(variant: int) -> Image.Image:
    """64x64 calm, seamless dark-slate cut-stone dungeon floor with subtle non-repeating wear."""
    im = Image.new("RGBA", (64, 64), (56, 56, 63, 255))
    px = im.load()
    # Irregular flagstone layout per variant (low-contrast calm floor so actors pop!)
    for y in range(64):
        ay = (y / 64.0) * 2.0 * math.pi
        for x in range(64):
            ax = (x / 64.0) * 2.0 * math.pi
            # Seamless subtle slate undulation
            v = (
                0.42 * math.sin(ax + ay + variant * 1.3)
                + 0.28 * math.cos(ax * 2 - ay + variant * 0.9)
                + 0.18 * math.sin(ax * 2 + ay * 2)
            )
            grain = (_stone_hash(x, y, 200 + variant) - 0.5) * 0.075
            # Subtle large flagstone joints (32x32 staggered, soft low contrast!)
            row = y // 32
            sx = (x + row * 16 + variant * 9) % 32
            sy = y % 32
            slab_id = row * 4 + ((x + row * 16 + variant * 9) % 64) // 32
            slab_var = 0.95 + 0.08 * _stone_hash(slab_id, row, 300 + variant)
            m = slab_var * (0.98 + 0.055 * v + grain)
            if sy == 0 or sx == 0:
                m *= 0.80
            elif sy == 1 or sx == 1:
                m *= 1.05
            px[x, y] = (clamp_u8(57 * m), clamp_u8(57 * m), clamp_u8(64 * m), 255)

    if variant == 1:
        # Subtle hairline floor crack
        for i in range(14):
            cx, cy = 18 + i, 22 + (i // 3)
            px[cx, cy] = (34, 34, 40, 255)
    elif variant == 2:
        # Tiny scattered stone pebbles
        for px0, py0 in [(15, 44), (17, 46), (48, 19), (51, 21), (34, 52)]:
            px[px0, py0] = (80, 80, 86, 255)
            px[px0, py0 + 1] = (38, 38, 44, 255)
    elif variant == 3:
        # Subtle darker damp stone patch
        for y in range(20, 46):
            for x in range(22, 50):
                d = ((x - 36) / 14.0) ** 2 + ((y - 33) / 12.0) ** 2
                if d < 1.0:
                    k = 0.88 + 0.12 * d
                    r, g, b, _ = px[x, y]
                    px[x, y] = (clamp_u8(r * k), clamp_u8(g * k), clamp_u8(b * k), 255)
    return im


def _build_granite_doors_seamless() -> Dict[str, Image.Image]:
    """
    Rebuild all 6 granite dungeon doors directly onto the new seamless large-block ashlar
    masonry wall & dark-slate wall roof so doors fuse 100% invisibly into surrounding walls!
    """
    base_wall = _build_organic_ashlar_wall_face(0)
    base_roof = _build_seamless_wall_roof(0)
    base_floor = _build_organic_dungeon_floor(0)

    def _carve_archway_and_door(is_open: bool) -> Image.Image:
        im = base_wall.copy()
        px = im.load()
        fpx = base_floor.load()

        # Arched stone doorway geometry: outer stone voussoir frame (x=13..50, y=19..63),
        # inner doorway opening (x=18..45, y=24..63)
        cx = 31.5
        for y in range(18, 64):
            for x in range(12, 52):
                dx = (x - cx) / 14.0
                if y < 34:
                    dy = (34.0 - y) / 11.0
                    r_in = dx * dx + dy * dy
                else:
                    r_in = dx * dx
                in_opening = (r_in <= 1.0) and (y >= 23)

                dx_f = (x - cx) / 18.5
                if y < 34:
                    dy_f = (34.0 - y) / 15.0
                    r_fr = dx_f * dx_f + dy_f * dy_f
                else:
                    r_fr = dx_f * dx_f
                in_frame = (r_fr <= 1.0) and (y >= 19)

                if in_opening:
                    if is_open:
                        # Open dark passage showing dungeon floor shaded deep inside doorway
                        fr, fg, fb, _ = fpx[x, y]
                        depth = 0.56 + 0.34 * ((y - 23) / 41.0)
                        if x <= 20 or y <= 27:
                            depth *= 0.65
                        px[x, y] = (clamp_u8(fr * depth), clamp_u8(fg * depth), clamp_u8(fb * depth), 255)
                    else:
                        # Heavy recessed iron-bound dark-oak dungeon door planks
                        plank_seam = x in (23, 29, 34, 40)
                        grain = math.sin(y * 0.42 + (x // 6) * 1.9) * 0.05
                        lit = 0.94 - 0.16 * ((x - 18) / 28.0) - 0.22 * ((y - 23) / 41.0) + grain
                        if r_in > 0.80 or y <= 26:
                            lit *= 0.64  # recessed arch shadow
                        m = lit * (0.58 if plank_seam else 1.0)
                        px[x, y] = (clamp_u8(102 * m), clamp_u8(66 * m), clamp_u8(42 * m), 255)
                elif in_frame:
                    # Chiseled cool-slate voussoir arch stones matching new ashlar wall palette
                    if y < 34:
                        ang = math.atan2(34.0 - y, x - cx)
                        joint = abs((ang * 4.5 / math.pi) - round(ang * 4.5 / math.pi)) < 0.08
                    else:
                        joint = ((y - 34) % 10 == 0)
                    outer_edge = (r_fr > 0.88)
                    inner_bevel = (r_in < 1.24)
                    lit = 1.08 if x < cx else 0.84
                    lit *= 0.98 - 0.18 * ((y - 19) / 45.0)
                    if outer_edge:
                        m = 0.44
                    elif joint:
                        m = 0.50
                    elif inner_bevel:
                        m = lit * 1.12
                    else:
                        m = lit * (0.94 + 0.08 * _stone_hash(x, y, 77))
                    px[x, y] = (clamp_u8(106 * m), clamp_u8(107 * m), clamp_u8(114 * m), 255)

        if not is_open:
            # Twin forged iron hinge straps & rivets across closed oak door
            for sy in (34, 35, 36, 51, 52, 53):
                hi = 1.24 if sy in (34, 51) else (0.68 if sy in (36, 53) else 1.0)
                for x in range(19, 45):
                    px[x, sy] = (clamp_u8(54 * hi), clamp_u8(58 * hi), clamp_u8(66 * hi), 255)
                if sy in (35, 52):
                    for rx in (21, 27, 36, 42):
                        px[rx, sy] = (138, 146, 158, 255)
            # Forged brass ring pull on right side of door
            hx, hy = 39, 44
            for dy in range(-3, 4):
                for dx in range(-3, 4):
                    d = math.hypot(dx, dy)
                    if 1.4 <= d <= 2.9:
                        lit = 1.15 if dy < 0 else 0.72
                        px[hx + dx, hy + dy] = (clamp_u8(204 * lit), clamp_u8(164 * lit), clamp_u8(74 * lit), 255)
        else:
            # Wooden door leaf swung inward on the left jamb
            for y in range(26, 62):
                x_max = 26 if y < 56 else 26 - (y - 56) // 2
                for x in range(18, x_max):
                    edge = (x in (18, x_max - 1) or y in (26, 61))
                    strap = y in (36, 37, 51, 52)
                    if strap:
                        px[x, y] = (58, 62, 70, 255)
                    else:
                        m = 0.62 if edge else (0.94 - 0.25 * ((x - 18) / 8.0))
                        px[x, y] = (clamp_u8(106 * m), clamp_u8(68 * m), clamp_u8(42 * m), 255)

        return im

    h_closed = _carve_archway_and_door(is_open=False)
    h_open = _carve_archway_and_door(is_open=True)

    # Vertical dungeon doors (matching cool-slate roof piers + iron-bound dark-oak leaf)
    def _make_vert_door(is_open: bool) -> Image.Image:
        im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        px = im.load()
        rpx = base_roof.load()
        # North stone jamb pier (y=0..11, x=21..42) and South stone jamb pier (y=52..63, x=21..42)
        for y in list(range(0, 12)) + list(range(52, 64)):
            for x in range(21, 43):
                r, g, b, _ = rpx[x, y]
                if x == 21 or y in (11, 52):
                    px[x, y] = (20, 21, 26, 255)
                elif x == 22 or y == 53:
                    px[x, y] = (clamp_u8(r * 1.8), clamp_u8(g * 1.8), clamp_u8(b * 1.8), 255)
                elif x == 42:
                    px[x, y] = (16, 17, 22, 255)
                else:
                    px[x, y] = (clamp_u8(r * 1.25), clamp_u8(g * 1.25), clamp_u8(b * 1.25), 255)

        if not is_open:
            # Closed vertical thick oak door spanning y=12..51, x=25..38
            for y in range(12, 52):
                for x in range(25, 39):
                    if x in (25, 38):
                        px[x, y] = (24, 18, 16, 255)
                    elif y in (22, 23, 40, 41):
                        px[x, y] = (64, 68, 78, 255)
                    else:
                        lit = 1.05 if x < 31 else 0.76
                        plank = 0.74 if x == 31 else 1.0
                        m = lit * plank
                        px[x, y] = (clamp_u8(108 * m), clamp_u8(70 * m), clamp_u8(44 * m), 255)
        else:
            # Swung open oak leaf tucked horizontally at north jamb (y=12..21, x=36..58)
            for y in range(12, 22):
                for x in range(36, 59):
                    if y in (12, 21) or x in (36, 58):
                        px[x, y] = (24, 18, 16, 255)
                    elif x in (44, 52):
                        px[x, y] = (64, 68, 78, 255)
                    else:
                        lit = 1.05 if y < 17 else 0.74
                        px[x, y] = (clamp_u8(108 * lit), clamp_u8(70 * lit), clamp_u8(44 * lit), 255)
        return im

    v_closed = _make_vert_door(is_open=False)
    v_open = _make_vert_door(is_open=True)
    v_north = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    vnpx = v_north.load()
    rpx = base_roof.load()
    for y in range(48, 64):
        for x in range(21, 43):
            r, g, b, _ = rpx[x, y]
            if x in (21, 42) or y == 48:
                vnpx[x, y] = (20, 21, 26, 255)
            elif x == 22 or y == 49:
                vnpx[x, y] = (clamp_u8(r * 1.7), clamp_u8(g * 1.7), clamp_u8(b * 1.7), 255)
            else:
                vnpx[x, y] = (clamp_u8(r * 1.15), clamp_u8(g * 1.15), clamp_u8(b * 1.15), 255)

    return {
        "terrain/granite_door1.png": h_closed,
        "terrain/granite_door1_open.png": h_open,
        "terrain/granite_door1_vert.png": v_closed,
        "terrain/granite_door1_open_vert.png": v_open,
        "terrain/granite_door1_vert_north.png": v_north,
        "terrain/granite_door1_open_vert_north.png": v_north.copy(),
    }


def _build_harmonized_dungeon_stairs() -> Dict[str, Image.Image]:
    """
    Unmistakable 3/4-perspective cool-slate dungeon staircases (stair_down, stair_up,
    stair_up_wild) harmonized directly with marble_floor.png and granite_wall1.png:
      - stair_down : Open top-left floor entry stepping down-right with exposed cut-stone
                     sidewall & shrinking perspective steps plunging into a pitch-black shaft!
                     (ZERO window-blinds / grate look — reads as "DOWN" in 0.1s!)
      - stair_up   : Open bottom-front floor entry climbing cleanly upward between rising
                     carved stone parapets toward a softly lit upper landing!
      - stair_wild : Carved stone archway climbing up into warm sunlit grass & sky!
    """
    # 1. STAIR DOWN: Open left/top entry descending right-downward into a dark subterranean shaft
    st_dn = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = st_dn.load()

    # Recessed diagonal-perspective stairwell opening carved directly into the stone floor!
    # Left entry open at x=8..14, steps descend rightward & slightly downward into a deep dark
    # arched pit at x=42..56, with an exposed recessed NORTH stone retaining wall showing the
    # staircase dropping deeper and deeper into the floor!
    top_wall_y0 = 10
    bot_rim_y = 54

    # Draw carved stone coping around North, East, and South edges (LEFT entry stays flush & open!)
    for y in range(8, 57):
        for x in range(8, 58):
            in_shaft = (12 <= x <= 53 and 14 <= y <= 50)
            if not in_shaft:
                # Leave left entry (x < 14 and 15 <= y <= 49) open so player walks straight down!
                if x < 14 and 15 <= y <= 49:
                    continue
                is_outer = (x == 57 or y in (8, 56) or (x == 8 and (y < 15 or y > 49)))
                joint = ((x % 12 == 0) and (y < 14 or y > 50)) or ((y % 11 == 0) and x > 53)
                lit = 1.06 if y < 14 else (0.76 if x > 53 else 0.86)
                if is_outer:
                    m = 0.36
                elif joint:
                    m = 0.48
                else:
                    m = lit * (0.94 + 0.08 * _stone_hash(x, y, 710))
                px[x, y] = (clamp_u8(94 * m), clamp_u8(96 * m), clamp_u8(105 * m), 255)

    # Inside the recessed shaft (x=12..53, y=14..50):
    # 5 wide stone steps descending from LEFT (x=12, floor level) -> RIGHT (x=44, deep pit)!
    # As x increases, each step drops LOWER in y, exposing more of the dark cut-stone NORTH
    # sidewall above the steps — this exposed sidewall triangle is the unmistakable visual cue
    # that the staircase goes DOWN below floor level!
    step_xs = [12, 19, 26, 33, 40, 46]  # 5 steps + deep black subterranean shaft (x=46..53)
    for y in range(14, 51):
        for x in range(12, 54):
            # Determine which step column we are in
            if x >= 46:
                # Pitch-black deep subterranean descent tunnel on far right
                # Subtle dark stone arch shadow at top of tunnel
                if y < 22 and (x - 46) < (22 - y) * 0.45:
                    # Exposed deep north stone wall curving into darkness
                    m = 0.40 * (0.9 + 0.1 * _stone_hash(x, y, 715))
                    px[x, y] = (clamp_u8(86 * m), clamp_u8(88 * m), clamp_u8(98 * m), 255)
                else:
                    px[x, y] = (10, 10, 16, 255)
                continue

            # Find step index 0..4 (0 = top/leftmost step at floor level, 4 = deepest step)
            s_idx = 0
            for k in range(5):
                if step_xs[k] <= x < step_xs[k + 1]:
                    s_idx = k
                    break
            sx0 = step_xs[s_idx]
            local_x = x - sx0
            step_w = step_xs[s_idx + 1] - sx0

            # Top y of this step drops progressively deeper as s_idx increases (classic 3/4 cut-in!)
            step_top_y = 14 + s_idx * 6
            step_bot_y = 50 - s_idx * 1  # subtle bottom perspective taper

            if y < step_top_y:
                # EXPOSED CUT-STONE NORTH RETAINING WALL (proves steps sink BELOW the floor!)
                course = (y - 14) // 7
                seam = ((y - 14) % 7 == 0) or (((x + course * 5) % 10) == 0)
                depth_fade = 0.88 - 0.12 * s_idx - 0.012 * (y - 14)
                if seam:
                    m = depth_fade * 0.48
                else:
                    m = depth_fade * (0.94 + 0.08 * _stone_hash(x, y, 720))
                px[x, y] = (clamp_u8(84 * m), clamp_u8(86 * m), clamp_u8(96 * m), 255)
            elif y > step_bot_y:
                # Narrow shaded south wall bevel edge
                px[x, y] = (24, 25, 32, 255)
            else:
                # The stone step itself: vertical front riser (left edge local_x==0..1? No: walking
                # left->right down, the riser drops on the RIGHT edge of each step!)
                step_bright = 1.08 - s_idx * 0.17
                # Soft north-wall shadow cast onto the upper edge of the step tread
                north_ao = 0.72 if (y - step_top_y <= 2) else 1.0
                if local_x == step_w - 1:
                    # Crisp dark riser shadow dropping to the next lower step!
                    luma = 26 * step_bright
                elif local_x == step_w - 2:
                    # Sunlit crisp front edge of the stone step tread
                    luma = 122 * step_bright * north_ao
                elif local_x == 0 and s_idx > 0:
                    # Inner crease shadow under the previous step's drop
                    luma = 42 * step_bright * north_ao
                else:
                    # Horizontal weathered stone tread surface
                    g = 0.94 + 0.10 * _stone_hash(x, y, 730)
                    luma = 92 * step_bright * north_ao * g
                px[x, y] = (clamp_u8(luma * 0.96), clamp_u8(luma * 0.98), clamp_u8(luma * 1.06), 255)

    # Subtle floor shadow along south/east coping exterior
    for x in range(10, 58):
        px[x, 57] = (12, 12, 18, 125)
    for y in range(10, 58):
        px[58, y] = (12, 12, 18, 120)

    # 2. STAIR UP: Compact, gentle-slope 3/4 cool-slate stone staircase rising cleanly up-right
    # Proportioned low and grounded (no tall pyramid block!) so it sits naturally on dungeon floors.
    st_up = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = st_up.load()

    # 5 gentle steps climbing left -> right + top landing (total rise ~18px instead of 36px!)
    up_xs = [9, 16, 23, 30, 37, 44, 55]
    bot_y = 52
    for s_idx in range(6):
        sx0 = up_xs[s_idx]
        sx1 = up_xs[s_idx + 1]
        # Gentle 3px step rise: 47, 44, 41, 38, 35, 32
        tread_y = 47 - s_idx * 3
        back_y = tread_y - 10  # crisp horizontal step tread depth (10px wide walkable surface!)
        step_bright = 0.88 + s_idx * 0.065  # subtly brighter as steps rise toward light

        for x in range(sx0, sx1):
            for y in range(back_y, bot_y + 1):
                if y < tread_y:
                    if y == back_y:
                        # Subtle top stone rim along rear edge of staircase
                        luma = 104 * step_bright
                    elif y == back_y + 1:
                        luma = 74 * step_bright
                    elif x == sx0:
                        # Crisp sunlit step edge riser highlight on left
                        luma = 136 * step_bright
                    else:
                        g = 0.94 + 0.09 * _stone_hash(x, y, 750)
                        glow = 1.20 if s_idx == 5 else 1.0
                        luma = 102 * step_bright * g * glow
                    px[x, y] = (clamp_u8(luma * 0.98), clamp_u8(luma * 1.00), clamp_u8(luma * 1.07), 255)
                else:
                    # Low, solid cut-stone south flank supporting the rising steps
                    if y == tread_y:
                        px[x, y] = (34, 35, 42, 255)
                    else:
                        course = (y - tread_y) // 7
                        seam = ((y - tread_y) % 7 == 0) or (((x + course * 5) % 11) == 0)
                        shade = 0.86 - 0.16 * ((y - tread_y) / max(1.0, float(bot_y - tread_y)))
                        m = shade * (0.48 if seam else (0.94 + 0.08 * _stone_hash(x, y, 760)))
                        px[x, y] = (clamp_u8(94 * m), clamp_u8(96 * m), clamp_u8(105 * m), 255)

    # Soft upper-landing light catch on top platform (s_idx == 5: x=45..54, y=24..31)
    for y in range(24, 32):
        for x in range(45, 54):
            if px[x, y][3] > 0:
                r, g, b, _ = px[x, y]
                px[x, y] = (clamp_u8(r * 1.16 + 24), clamp_u8(g * 1.16 + 24), clamp_u8(b * 1.12 + 18), 255)

    st_up = apply_tinted_outline_hard(st_up)
    paste_crisp_pixel_shadow(st_up, 33, 54, 24, 4, alpha_core=96, alpha_rim=48)

    # 3. STAIR UP WILD: Stone staircase climbing up into warm golden daylight & mossy top stones
    st_wild = st_up.copy()
    wpx = st_wild.load()
    for y in range(21, 44):
        for x in range(34, 56):
            r, g, b, a = wpx[x, y]
            if a == 255 and y < 44 - (x - 34) * 0.45:
                warmth = max(0.0, min(1.0, (x - 34) / 20.0)) * max(0.0, min(1.0, (40 - y) / 16.0))
                wpx[x, y] = (
                    clamp_u8(r + 56 * warmth),
                    clamp_u8(g + 48 * warmth),
                    clamp_u8(b + 12 * warmth),
                    255,
                )
    for mx, my in [(41, 24), (42, 24), (43, 25), (44, 23), (45, 24), (51, 23), (52, 24), (36, 27), (37, 28)]:
        if wpx[mx, my][3] == 255:
            wpx[mx, my] = (64, 114, 52, 255)
            if my + 1 < 64 and wpx[mx, my + 1][3] == 255:
                wpx[mx, my + 1] = (46, 84, 42, 255)

    return {
        "terrain/stair_down.png": st_dn,
        "terrain/stair_up.png": st_up,
        "terrain/stair_up_wild.png": st_wild,
    }


def _build_fungal_mold_64(variant: str) -> Image.Image:
    """
    Crisp native 64x64 Dungeon Mold Colony (brown, grey, green, shining, skeletal).
    TRUE creeping spongy fungal mold / slime-mold mass — NOT stalked mushrooms!
    Features irregular creeping mycelial hyphae tendrils, bumpy porous fungal lobes,
    dark spore pores/pits, fuzzy dithered lichen rim, and subtle spore puffs.
    """
    palettes = {
        # (deep_shadow, mid_mold, hi_mold, fuzz_rim, pore_dark, spore_accent)
        "brown":    ((62, 36, 20),  (114, 70, 38),  (164, 112, 62), (196, 152, 92), (34, 18, 12),  (214, 178, 102)),
        "grey":     ((52, 54, 62),  (96, 100, 110), (148, 152, 164),(194, 198, 210),(30, 32, 38),  (218, 222, 232)),
        "green":    ((30, 62, 32),  (64, 126, 52),  (114, 184, 76), (168, 224, 104),(18, 38, 20),  (206, 242, 114)),
        "shining":  ((98, 70, 20),  (176, 134, 36), (236, 198, 74), (255, 238, 142),(58, 38, 12),  (255, 250, 196)),
        "skeletal": ((66, 62, 58),  (132, 124, 114),(192, 184, 168),(228, 222, 206),(34, 30, 30),  (242, 236, 218)),
    }
    c_dk, c_md, c_hi, c_fz, c_pr, c_sp = palettes[variant]

    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 52, 23, 8, alpha_core=112, alpha_rim=58)

    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    # 1. Creeping irregular mycelial hyphae tendrils hugging the floor around the mold mass
    tendrils = [
        (32, 42, 11, 46), (32, 42, 53, 47), (32, 40, 14, 32), (32, 40, 50, 33),
        (32, 44, 21, 55), (32, 44, 44, 54), (32, 36, 20, 24), (32, 36, 45, 25),
    ]
    for x0, y0, x1, y1 in tendrils:
        steps = 22
        for s in range(steps + 1):
            t = s / float(steps)
            wob = math.sin(t * 7.5 + x1) * 2.2
            cx = x0 + (x1 - x0) * t + wob * 0.5
            cy = y0 + (y1 - y0) * t + wob * 0.4
            rad = 2.6 * (1.0 - t * 0.65)
            for dy in range(-3, 4):
                for dx in range(-3, 4):
                    if dx * dx + dy * dy <= rad * rad:
                        xx, yy = int(round(cx + dx)), int(round(cy + dy))
                        if 4 <= xx < 60 and 12 <= yy < 59:
                            col = c_fz if (t > 0.65 and ((xx + yy) % 2 == 0)) else c_dk
                            px[xx, yy] = (col[0], col[1], col[2], 255)

    # 2. Spongy overlapping organic fungal mold cushion lobes (low-slung spreading mass, y=22..53)
    lobes = [
        # (cx, cy, rx, ry, height_boost)
        (22, 42, 14.0, 9.5, 0.0),
        (43, 43, 13.5, 9.0, 0.0),
        (32, 45, 16.5, 9.0, 0.05),
        (26, 34, 12.5, 9.5, 0.15),
        (39, 35, 12.0, 9.0, 0.15),
        (32, 30, 12.0, 8.8, 0.25),
    ]
    for cx, cy, rx, ry, hboost in lobes:
        for y in range(int(cy - ry) - 2, int(cy + ry) + 3):
            for x in range(int(cx - rx) - 2, int(cx + rx) + 3):
                if not (4 <= x < 60 and 10 <= y < 58):
                    continue
                dx = (x - cx) / rx
                dy = (y - cy) / ry
                # Fuzzy organic bumpy mold perimeter
                ang = math.atan2(dy, dx)
                bump = 0.12 * math.sin(ang * 5.0 + cx) + 0.08 * math.cos(ang * 8.0 - cy)
                r2 = dx * dx + dy * dy
                if r2 <= 1.0 + bump:
                    # Spongy fuzzy pixel texture + directional top-left shading
                    lit = -0.52 * dx - 0.64 * dy + hboost
                    fuzz = (_stone_hash(x, y, int(cx * 7 + cy)) - 0.5) * 0.42
                    v = lit + fuzz
                    if r2 > 0.78 and ((x + y) % 2 == 0) and lit > -0.1:
                        col = c_fz  # fuzzy velvety mold rim!
                    elif v > 0.42:
                        col = c_hi
                    elif v > -0.14:
                        col = c_md
                    else:
                        col = c_dk
                    px[x, y] = (col[0], col[1], col[2], 255)

    # 3. Characteristic spongy dark spore pores & raised volcano-like spore vents across the mold!
    pores = [
        (25, 31, 2.3), (35, 28, 2.5), (41, 37, 2.2), (20, 41, 2.1),
        (31, 40, 2.6), (38, 45, 1.9), (26, 46, 1.8), (32, 25, 1.7),
    ]
    for pcx, pcy, pr in pores:
        # Raised pale fuzzy rim around each pore
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                d = math.hypot(dx, dy)
                xx, yy = int(pcx + dx), int(pcy + dy)
                if not (4 <= xx < 60 and 10 <= yy < 58) or px[xx, yy][3] == 0:
                    continue
                if d <= pr * 0.68:
                    px[xx, yy] = (c_pr[0], c_pr[1], c_pr[2], 255)
                elif d <= pr + 1.0 and (dx + dy < 0):
                    px[xx, yy] = (c_sp[0], c_sp[1], c_sp[2], 255)

    # 4. Variant-specific character details
    if variant == "skeletal":
        # Embedded bleached ribs & tiny half-buried skull peeking out of the calcified mold!
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                if dx * dx + dy * dy <= 16:
                    lit = 1.05 if dy < 0 else 0.78
                    px[32 + dx, 31 + dy] = (clamp_u8(232 * lit), clamp_u8(226 * lit), clamp_u8(206 * lit), 255)
        px[30, 31] = (26, 22, 28, 255)
        px[34, 31] = (26, 22, 28, 255)
        px[32, 33] = (46, 40, 44, 255)
    else:
        # Tiny floating spore dust motes drifting just above the mold vents
        for sx, sy in [(24, 19), (36, 16), (44, 24), (17, 26)]:
            px[sx, sy] = (c_sp[0], c_sp[1], c_sp[2], 230)

    body = apply_tinted_outline_hard(body)
    im.alpha_composite(body)
    return im


# ─────────────────────────────────────────────────────────────────────────────
# Transparent Layered Forest Trees (64x128 Tall & 64x64 Small), Palm, Jungle,
# Elven Tree Houses, All 6 Plant Monsters, Crystal Rat & Minor/Aquatic Demons!
# ─────────────────────────────────────────────────────────────────────────────

def _build_transparent_pine(tall: bool, snowy: bool, burnt: bool = False) -> Image.Image:
    """Crisp 100% transparent-background evergreen pine tree (64x128 tall or 64x64 compact) for Norgos' Lair & Forests."""
    H = 128 if tall else 64
    im = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    foot_y = H - 7 if tall else H - 5
    paste_crisp_pixel_shadow(im, 32, foot_y + 2, 18 if tall else 15, 5, alpha_core=88, alpha_rim=42)

    body = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    px = body.load()

    # 1. Sturdy furrowed bark trunk (flared roots at base)
    tr_top = int(H * 0.62)
    for y in range(tr_top, foot_y + 1):
        t = (y - tr_top) / max(1.0, float(foot_y - tr_top))
        hw = (4.2 + 3.0 * (t ** 1.8)) if tall else (3.2 + 2.2 * (t ** 1.8))
        for x in range(20, 45):
            dx = x - 31.5
            if abs(dx) <= hw:
                u = dx / max(1.0, hw)
                grain = 0.90 + 0.14 * _stone_hash(x, y, 811)
                if burnt:
                    col = (clamp_u8(54 * grain * (1.1 - 0.35 * u)), clamp_u8(42 * grain * (1.1 - 0.35 * u)), clamp_u8(40 * grain * (1.1 - 0.35 * u)))
                else:
                    lit = (0.98 - 0.34 * u) * grain
                    col = (clamp_u8(98 * lit), clamp_u8(66 * lit), clamp_u8(42 * lit))
                px[x, y] = (*col, 255)

    if burnt:
        # Gnarled deadwood branches reaching upward (charred forest!)
        branches = [
            (31, foot_y - 10, 31, 14 if tall else 8, 3.6, 1.0),
            (31, int(H * 0.52), 14, int(H * 0.34), 2.5, 0.8),
            (32, int(H * 0.45), 49, int(H * 0.28), 2.4, 0.8),
            (31, int(H * 0.30), 18, int(H * 0.16), 2.0, 0.7),
            (32, int(H * 0.26), 45, int(H * 0.13), 1.8, 0.7),
        ]
        for x0, y0, x1, y1, r0, r1 in branches:
            steps = 28
            for s in range(steps + 1):
                t = s / float(steps)
                cx = x0 + (x1 - x0) * t + math.sin(t * 5.0) * 1.4
                cy = y0 + (y1 - y0) * t
                rr = r0 + (r1 - r0) * t
                for dy in range(-4, 5):
                    for dx in range(-4, 5):
                        if dx * dx + dy * dy <= rr * rr:
                            xx, yy = int(round(cx + dx)), int(round(cy + dy))
                            if 3 <= xx < 61 and 3 <= yy < H - 3:
                                lit = 1.18 if dx < 0 else 0.72
                                ember = ((xx * 7 + yy * 13) % 41 == 0) and t < 0.65
                                col = (196, 78, 28) if ember else (clamp_u8(56 * lit), clamp_u8(46 * lit), clamp_u8(44 * lit))
                                px[xx, yy] = (*col, 255)
        body = apply_tinted_outline_hard(body, outline_rgb=(16, 12, 16), outline_alpha=235)
        im.alpha_composite(body)
        return im

    # 2. Tiered layered evergreen pine boughs (4 tiers for tall, 3 for compact)
    if snowy:
        f_dk, f_md, f_hi = (24, 54, 56), (42, 86, 82), (72, 126, 114)
        s_dk, s_md, s_hi = (158, 184, 212), (214, 232, 248), (246, 252, 255)
    else:
        f_dk, f_md, f_hi = (20, 52, 28), (38, 88, 42), (74, 134, 56)
        s_dk = s_md = s_hi = None

    tiers = (
        [(14, 42, 13.0), (34, 68, 19.5), (58, 92, 24.0), (80, 108, 26.5)]
        if tall else
        [(7, 24, 12.0), (19, 39, 18.0), (32, 50, 23.0)]
    )
    # Draw from bottom tier up so upper boughs overlap lower boughs naturally!
    for idx in range(len(tiers) - 1, -1, -1):
        ty0, ty1, max_hw = tiers[idx]
        th = max(1, ty1 - ty0)
        for y in range(ty0, ty1 + 1):
            t = (y - ty0) / float(th)
            # Flared sweeping boughs with scalloped pine-needle fringes at bottom of each tier
            hw = max_hw * (0.14 + 0.86 * (t ** 0.82))
            for x in range(3, 61):
                dx = x - 31.5
                scallop = 2.6 * math.sin(dx * 0.65 + idx * 1.4) * (t ** 1.4)
                if abs(dx) > hw + 1.0:
                    continue
                if t > 0.82 and (y - ty0) > th - 2.2 + scallop * 0.65:
                    continue
                nx = dx / max(2.0, hw)
                tuft = (_stone_hash(x // 2, y // 2, 900 + idx) - 0.5) * 0.24
                lit = 0.54 - 0.36 * nx - 0.24 * t + tuft
                # Crisp snow caps resting on top half of each bough tier for snowy winter pines!
                snow_depth = 0.52 + 0.14 * math.sin(dx * 0.55 + idx * 2.1) - 0.12 * abs(nx)
                if snowy and t < snow_depth:
                    sl = 0.68 - 0.32 * nx - 0.22 * (t / max(0.1, snow_depth)) + tuft * 0.4
                    col = s_hi if sl > 0.58 else (s_md if sl > 0.28 else s_dk)
                else:
                    col = f_hi if lit > 0.56 else (f_md if lit > 0.26 else f_dk)
                px[x, y] = (*col, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(16, 22, 28) if snowy else (14, 24, 16), outline_alpha=230)
    im.alpha_composite(body)
    return im


def _build_transparent_broadleaf(tall: bool, season: str = "summer") -> Image.Image:
    """Crisp 100% transparent-background broadleaf oak/elm/jungle tree (64x128 tall or 64x64 compact)."""
    H = 128 if tall else 64
    im = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    foot_y = H - 7 if tall else H - 5
    paste_crisp_pixel_shadow(im, 32, foot_y + 2, 19 if tall else 15, 5, alpha_core=88, alpha_rim=42)

    body = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    px = body.load()

    # Palette by season
    if season == "winter":
        # Frost-crusted pale winter oak/elm
        l_dk, l_md, l_hi, l_sp = (72, 96, 124), (138, 168, 198), (208, 226, 244), (246, 252, 255)
        bark = (74, 58, 48)
    elif season == "autumn":
        l_dk, l_md, l_hi, l_sp = (104, 42, 20), (176, 86, 28), (226, 152, 42), (248, 208, 92)
        bark = (88, 56, 36)
    elif season == "jungle":
        l_dk, l_md, l_hi, l_sp = (16, 56, 34), (32, 102, 54), (66, 154, 72), (118, 198, 94)
        bark = (86, 62, 40)
    else:  # summer
        l_dk, l_md, l_hi, l_sp = (24, 58, 26), (48, 102, 38), (88, 148, 54), (136, 188, 78)
        bark = (94, 62, 38)

    # 1. Sturdy flared trunk + upper forks
    tr_top = int(H * 0.56)
    for y in range(tr_top, foot_y + 1):
        t = (y - tr_top) / max(1.0, float(foot_y - tr_top))
        hw = (4.8 + 4.2 * (t ** 1.9)) if tall else (3.5 + 3.0 * (t ** 1.9))
        for x in range(18, 47):
            dx = x - 31.5
            if abs(dx) <= hw:
                u = dx / max(1.0, hw)
                g = 0.90 + 0.14 * _stone_hash(x, y, 822)
                lit = (1.02 - 0.36 * u) * g
                px[x, y] = (clamp_u8(bark[0] * lit), clamp_u8(bark[1] * lit), clamp_u8(bark[2] * lit), 255)

    # 2. Lush layered leafy canopy puffs (organic overlapping foliage clusters!)
    if tall:
        clusters = [
            (20, 62, 14.5, 14.0), (44, 64, 14.0, 13.5), (32, 68, 17.0, 14.0),
            (18, 44, 15.0, 14.5), (46, 46, 14.5, 14.0), (32, 48, 18.0, 16.0),
            (23, 28, 13.5, 12.5), (41, 30, 13.0, 12.0), (32, 22, 14.0, 12.5),
        ]
    else:
        clusters = [
            (21, 33, 12.5, 10.5), (43, 34, 12.0, 10.0), (32, 36, 15.0, 11.0),
            (23, 22, 12.5, 10.5), (41, 23, 12.0, 10.0), (32, 17, 13.5, 10.5),
        ]

    for ci, (cx, cy, rx, ry) in enumerate(clusters):
        for y in range(max(3, int(cy - ry) - 2), min(H - 6, int(cy + ry) + 3)):
            for x in range(3, 61):
                dx = (x - cx) / rx
                dy = (y - cy) / ry
                ang = math.atan2(dy, dx)
                bump = 0.12 * math.sin(ang * 5.0 + ci * 1.7) + 0.08 * math.cos(ang * 8.0 - ci)
                if dx * dx + dy * dy <= 1.0 + bump:
                    # Global top-left sun lighting + local leafy cluster shading
                    gl = -0.35 * ((x - 32.0) / 26.0) - 0.38 * ((y - H * 0.35) / (H * 0.35))
                    ll = -0.42 * dx - 0.52 * dy
                    leaf_tex = (_stone_hash(x // 2, y // 2, 850 + ci) - 0.5) * 0.36
                    v = 0.44 + 0.32 * gl + 0.34 * ll + leaf_tex
                    if v > 0.72:
                        col = l_sp
                    elif v > 0.46:
                        col = l_hi
                    elif v > 0.20:
                        col = l_md
                    else:
                        col = l_dk
                    px[x, y] = (*col, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(18, 24, 30) if season == "winter" else (16, 22, 16), outline_alpha=230)
    im.alpha_composite(body)
    return im


def _build_transparent_palm(tall: bool = False) -> Image.Image:
    """Crisp transparent desert oasis Palm Tree (64x128 tall or 64x64 compact)."""
    H = 128 if tall else 64
    im = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    foot_y = H - 7 if tall else H - 6
    crown_y = 34.0 if tall else 22.0
    paste_crisp_pixel_shadow(im, 34, foot_y + 1, 17 if tall else 15, 4, alpha_core=84, alpha_rim=40)
    body = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    px = body.load()

    steps = 76 if tall else 42
    for s in range(steps):
        t = s / float(steps - 1)
        cx = 28.0 + 7.5 * (t ** 0.78) - 4.2 * math.sin(t * math.pi)
        cy = foot_y - (foot_y - crown_y) * t
        hw = (4.4 if tall else 3.8) - 1.7 * t
        ring = ((s // 3) % 2 == 0)
        for dx in range(-5, 6):
            for dy in range(-2, 3):
                if dx * dx + dy * dy <= hw * hw:
                    xx, yy = int(round(cx + dx)), int(round(cy + dy))
                    if 4 <= xx < 60 and 4 <= yy < H - 4:
                        lit = (0.95 if dx < 0 else 0.72) * (1.12 if ring else 0.84)
                        px[xx, yy] = (clamp_u8(136 * lit), clamp_u8(98 * lit), clamp_u8(56 * lit), 255)

    fronds = [(-158, 24), (-125, 22), (-52, 22), (-20, 24), (16, 19), (164, 20)] if tall else [(-155, 22), (-120, 19), (-55, 19), (-22, 22), (18, 17), (165, 18)]
    for ang_d, length in fronds:
        ang = math.radians(ang_d)
        ca, sa = math.cos(ang), math.sin(ang)
        for s in range(30):
            t = s / 29.0
            droop = (12.0 if tall else 9.0) * (t * t)
            fx = 35.5 + ca * length * t
            fy = (crown_y - 1.0) + sa * length * t * 0.75 + droop
            w = 4.0 * math.sin(t * math.pi) + 0.8
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    if dx * dx + dy * dy <= w * w:
                        xx, yy = int(round(fx + dx)), int(round(fy + dy))
                        if 3 <= xx < 61 and 3 <= yy < H - 6:
                            col = (122, 184, 62) if (dy < 0 and t < 0.7) else ((72, 134, 44) if dy <= 1 else (36, 78, 30))
                            px[xx, yy] = (*col, 255)

    for cx0, cy0 in ((33, int(crown_y + 2)), (37, int(crown_y + 3))):
        for dy in (-2, -1, 0, 1, 2):
            for dx in (-2, -1, 0, 1, 2):
                if dx * dx + dy * dy <= 4:
                    px[cx0 + dx, cy0 + dy] = (108, 70, 34, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(18, 28, 16), outline_alpha=230)
    im.alpha_composite(body)
    return im


def _build_transparent_dark_snow_tree(tall: bool) -> Image.Image:
    """Point Zero dark-indigo frost-pine (transparent 64x128 tall or 64x64 compact)."""
    im = _build_transparent_pine(tall=tall, snowy=True)
    return _tint_sprite_rgb(im, (0.76, 0.84, 1.06), (0, 0, 12))


def _build_transparent_swamp_tree(tall: bool) -> Image.Image:
    """Last Hope Graveyard gnarled weeping swamp-willow with hanging moss (transparent 64x128 or 64x64)."""
    H = 128 if tall else 64
    im = _build_transparent_broadleaf(tall=tall, season="jungle")
    im = _tint_sprite_rgb(im, (0.82, 0.86, 0.72), (6, 4, 2))
    px = im.load()
    # Add hanging weeping swamp-moss curtains draping down from canopy!
    y_start = 66 if tall else 36
    for mx, mlen in [(15, 22 if tall else 11), (22, 26 if tall else 13), (42, 24 if tall else 12), (49, 19 if tall else 10)]:
        for dy in range(mlen):
            yy = y_start + dy
            if yy < H - 7:
                xx = mx + (1 if (dy // 4) % 2 == 0 else 0)
                px[xx, yy] = (64, 92, 52, 240)
                if dy < mlen - 4 and xx + 1 < 61:
                    px[xx + 1, yy] = (42, 64, 38, 220)
    return im


def _build_underground_mushroom_tree(tall: bool, biome: str = "dreamy") -> Image.Image:
    """Giant underground fungal tree (transparent 64x128 tall or 64x64 compact) for dreamy/gloomy/slimy caves."""
    H = 128 if tall else 64
    im = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    foot_y = H - 7 if tall else H - 5
    paste_crisp_pixel_shadow(im, 32, foot_y + 1, 18 if tall else 14, 5, alpha_core=88, alpha_rim=42)
    body = Image.new("RGBA", (64, H), (0, 0, 0, 0))
    px = body.load()

    palettes = {
        "dreamy": ((66, 36, 108), (124, 68, 194), (192, 138, 246), (232, 212, 255), (176, 168, 196)),
        "gloomy": ((44, 42, 62),  (88, 86, 118),  (138, 138, 174), (194, 198, 224), (144, 140, 152)),
        "slimy":  ((24, 66, 36),  (52, 138, 62),  (108, 206, 86),  (196, 252, 144), (154, 174, 132)),
    }
    c_dk, c_md, c_hi, c_sp, stem_c = palettes[biome]

    # Thick curved fungal stalk
    cap_y = 48 if tall else 26
    for y in range(cap_y, foot_y + 1):
        t = (y - cap_y) / max(1.0, float(foot_y - cap_y))
        sway = math.sin(t * math.pi) * (3.5 if tall else 1.8)
        hw = (5.2 if tall else 4.0) + (3.2 if tall else 2.2) * (t ** 1.6)
        for x in range(18, 48):
            dx = x - (31.5 + sway)
            if abs(dx) <= hw:
                u = dx / max(1.0, hw)
                lit = (0.98 - 0.34 * u) * (0.76 + 0.24 * t)
                px[x, y] = (clamp_u8(stem_c[0] * lit), clamp_u8(stem_c[1] * lit), clamp_u8(stem_c[2] * lit), 255)

    # Wide domed bioluminescent mushroom cap + glowing underside gills & spots
    cap_rx = 25.0 if tall else 21.0
    cap_ry = 28.0 if tall else 16.0
    cap_cy = 44.0 if tall else 25.0
    for y in range(max(4, int(cap_cy - cap_ry) - 2), min(H - 8, int(cap_cy + 9))):
        for x in range(4, 60):
            u = (x - 31.5) / cap_rx
            v = (y - cap_cy) / cap_ry
            if v <= 0.18 and (u * u + (v / (1.0 if v < 0 else 0.28)) ** 2) <= 1.0:
                if v > 0.0:
                    # Underside ribbed gills
                    gill = 1.0 if (x % 3 == 0) else 0.72
                    px[x, y] = (clamp_u8(c_dk[0] * gill), clamp_u8(c_dk[1] * gill), clamp_u8(c_dk[2] * gill), 255)
                else:
                    lit = 0.56 - 0.36 * u - 0.44 * v
                    col = c_hi if lit > 0.68 else (c_md if lit > 0.34 else c_dk)
                    px[x, y] = (*col, 255)
    # Bioluminescent glowing spots across dome
    spots = [(21, int(cap_cy - cap_ry * 0.48), 3.0), (33, int(cap_cy - cap_ry * 0.65), 3.4),
             (43, int(cap_cy - cap_ry * 0.42), 2.8), (27, int(cap_cy - cap_ry * 0.22), 2.4), (39, int(cap_cy - cap_ry * 0.18), 2.2)]
    for sx, sy, sr in spots:
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                if dx * dx + dy * dy <= sr * sr and 4 <= sx + dx < 60 and 4 <= sy + dy < H - 8:
                    px[sx + dx, sy + dy] = (*c_sp, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(16, 14, 24), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_elven_tree_house_128(snowy: bool = False) -> Image.Image:
    """Architectural 64x128 Shatur Elven Tree Dwelling (curved wooden platform, pitched eaves, lantern windows & ladder)."""
    im = _build_transparent_broadleaf(tall=True, season="winter" if snowy else "summer")
    px = im.load()
    # 1. Curved wooden rope ladder hanging down the lower trunk (y=78..116)
    for y in range(78, 117):
        px[28, y] = (86, 56, 30, 255); px[35, y] = (86, 56, 30, 255)
        if y % 5 == 0:
            for x in range(28, 36):
                px[x, y] = (146, 102, 54, 255)
    # 2. Broad curved timber gallery deck & carved railing (y=68..78)
    for y in range(68, 79):
        hw = 22 if y < 74 else max(10, 22 - (y - 73) * 2)
        for x in range(32 - hw, 32 + hw + 1):
            if 4 <= x < 60:
                if y == 68 or y == 74:
                    px[x, y] = (72, 46, 26, 255)
                elif y < 74 and (x % 4 == 0):
                    px[x, y] = (118, 82, 46, 255)
                elif y >= 74:
                    lit = 1.06 if x < 32 else 0.80
                    px[x, y] = (clamp_u8(124 * lit), clamp_u8(84 * lit), clamp_u8(46 * lit), 255)
    # 3. Sculpted timber & ivory-plaster elven hall (y=46..73) with arched lantern windows & peaked pagoda eaves (y=36..48)
    for y in range(46, 74):
        for x in range(18, 47):
            in_door = (abs(x - 32) <= 4 and y >= 57)
            in_win = ((abs(x - 23) <= 2 or abs(x - 41) <= 2) and 53 <= y <= 61)
            if in_door or in_win:
                glow = 1.0 if y < 65 else 0.78
                px[x, y] = (clamp_u8(255 * glow), clamp_u8(216 * glow), clamp_u8(108 * glow), 255)
            elif x in (18, 46) or y in (46, 73):
                px[x, y] = (74, 48, 28, 255)
            else:
                lit = 1.06 if x < 32 else 0.84
                px[x, y] = (clamp_u8(186 * lit), clamp_u8(158 * lit), clamp_u8(116 * lit), 255)
    # Sweeping curved elven roof eaves above hall (y=36..49)
    for y in range(36, 50):
        t = (y - 36.0) / 13.0
        hw = int(round(5.0 + 19.5 * (t ** 0.82)))
        for x in range(max(4, 32 - hw), min(60, 32 + hw + 1)):
            shingle = 1.10 if (y % 3 == 0) else 0.88
            lit = (1.06 if x < 32 else 0.80) * shingle
            if snowy and y < 44:
                px[x, y] = (clamp_u8(222 * lit), clamp_u8(236 * lit), clamp_u8(250 * lit), 255)
            else:
                px[x, y] = (clamp_u8(54 * lit), clamp_u8(118 * lit), clamp_u8(66 * lit), 255)
    return im


def _build_iceblock_64() -> Image.Image:
    """Translucent faceted glacial Iceblock (npc/iceblock.png) for Frozen status & Ice Wall."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    for y in range(6, 58):
        for x in range(8, 56):
            # Chamfered hexagonal ice crystal prism block
            u = (x - 31.5) / 22.0
            v = (y - 31.5) / 24.0
            if abs(u) > 1.0 or abs(v) > 1.0 or (abs(u) + abs(v)) > 1.68:
                continue
            edge = max(abs(u), abs(v), (abs(u) + abs(v)) / 1.68)
            diag = abs(u * 0.8 + v * 0.6)
            if edge > 0.86:
                col = (232, 250, 255) if (u + v < 0.2) else (102, 184, 232)
                a = 225
            else:
                sheen = 1.0 if (0.15 < diag < 0.32 or -0.55 < u - v < -0.35) else 0.0
                col = (212, 244, 255) if sheen > 0.5 else ((124, 206, 248) if (u + v < 0) else (68, 152, 218))
                a = 152 if edge < 0.72 else 188
            px[x, y] = (*col, a)
    return im


def _build_bladestorm_swish_64(phase: int = 1) -> Image.Image:
    """Whirling silver steel Bladestorm Trap swish (npc/trap_bladestorm_swish_01/02.png)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    rot = 0.0 if phase == 1 else math.pi / 3.0
    for y in range(4, 60):
        for x in range(4, 60):
            dx, dy = x - 31.5, y - 31.5
            r = math.hypot(dx, dy)
            if 6.0 <= r <= 27.0:
                ang = math.atan2(dy, dx) + rot + r * 0.14
                sw = math.sin(ang * 3.0)
                if sw > 0.35:
                    t = (sw - 0.35) / 0.65
                    col = (246, 250, 255) if t > 0.62 else ((178, 194, 214) if t > 0.25 else (96, 112, 134))
                    a = clamp_u8(240 * (t ** 0.7) * (1.0 - abs(r - 17.5) / 14.0))
                    if a > 20:
                        px[x, y] = (*col, a)
    return im


def _build_atamathon_golem(vendor_root: Path, broken: bool = False) -> Image.Image:
    """Towering golden-ruby mechanical giant golem boss Atamathon (sculpted W2 colossus, zero boxy rectangles!)."""
    yeti_raw = Image.open(vendor_root / "wesnoth_biomes/data/core/images/units/monsters/yeti.png").convert("RGBA")
    # Recolor yeti into gleaming carved marble-and-gold colossus silhouette!
    col_im = yeti_raw.copy()
    cpx = col_im.load()
    w, h = col_im.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = cpx[x, y]
            if a == 0:
                continue
            lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
            # Warm antique gold & carved ivory marble metallic ramp
            if lum > 0.58:
                t = (lum - 0.58) / 0.42
                cpx[x, y] = (clamp_u8(204 + 50 * t), clamp_u8(168 + 66 * t), clamp_u8(74 + 86 * t), a)
            elif lum > 0.25:
                t = (lum - 0.25) / 0.33
                cpx[x, y] = (clamp_u8(96 + 108 * t), clamp_u8(78 + 90 * t), clamp_u8(46 + 28 * t), a)
            else:
                t = lum / 0.25
                cpx[x, y] = (clamp_u8(34 + 62 * t), clamp_u8(28 + 50 * t), clamp_u8(24 + 22 * t), a)
    if broken:
        # Shattered fallen golden colossus (rotated 90 deg on its side so zero flat crop line!)
        fallen = col_im.rotate(82, resample=Image.Resampling.NEAREST, expand=True)
        im = place_unit_w2(fallen, canvas_size=(64, 64), max_w=58, max_h=44, shadow_rx=24)
        px = im.load()
        for dy in (-2, -1, 0, 1, 2):
            for dx in (-2, -1, 0, 1, 2):
                if dx * dx + dy * dy <= 4 and px[32 + dx, 40 + dy][3] >= 200:
                    px[32 + dx, 40 + dy] = (176, 36, 52, 255)
        return im
    im = place_unit_w2(col_im, canvas_size=(64, 128), max_w=62, max_h=110, shadow_rx=23, allow_upscale=True)
    px = im.load()
    # Anchor blazing crimson-ruby Eye of Atamathon directly onto opaque pixels of its chest (zero floating pixels!)
    chest_y = None
    for y in range(52, 100):
        if px[32, y][3] >= 200:
            chest_y = y + 14
            break
    if chest_y is not None:
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                if dx * dx + dy * dy <= 14 and px[32 + dx, chest_y + dy][3] >= 200:
                    col = (255, 224, 232) if (dx <= -1 and dy <= -1) else ((248, 42, 72) if dx * dx + dy * dy <= 9 else (138, 16, 34))
                    px[32 + dx, chest_y + dy] = (*col, 255)
    return im


def _build_bird_64(vendor_root: Path, phoenix: bool = False, shadow_only: bool = False) -> Image.Image:
    """True feathered raptor bird (Blazing Phoenix or Soaring Golden Eagle) — ZERO wyvern/dragon silhouette!"""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()
    if shadow_only:
        for y in range(14, 52):
            for x in range(8, 56):
                dx, dy = (x - 31.5) / 22.0, (y - 32.0) / 14.0
                wing = abs(dy + 0.25 * math.cos(dx * 2.2)) < (0.34 * (1.0 - abs(dx) * 0.65)) and abs(dx) <= 1.0
                torso = (dx * 3.5) ** 2 + (dy * 1.3) ** 2 <= 1.0
                if wing or torso:
                    px[x, y] = (14, 14, 22, 92)
        return im

    paste_crisp_pixel_shadow(im, 32, 56, 15, 4, alpha_core=84, alpha_rim=38)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    bpx = body.load()

    if phoenix:
        w_dk, w_md, w_hi, w_tip = (138, 22, 16), (228, 78, 20), (255, 184, 42), (255, 248, 178)
        head_c, beak_c = (255, 222, 76), (255, 250, 204)
    else:
        w_dk, w_md, w_hi, w_tip = (48, 32, 20), (104, 70, 42), (156, 112, 68), (206, 168, 112)
        head_c, beak_c = (244, 240, 228), (242, 186, 48)  # bald-eagle white feathered head + hooked golden beak!

    def disc(cx: float, cy: float, rx: float, ry: float, col: Tuple[int, int, int]) -> None:
        for y in range(max(2, int(cy - ry) - 1), min(61, int(cy + ry) + 2)):
            for x in range(max(2, int(cx - rx) - 1), min(61, int(cx + rx) + 2)):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
                    bpx[x, y] = (*col, 255)

    # 1. Fanned feathered tail (5 distinct splayed tail feathers fanning downward!)
    for ti in (-2, -1, 0, 1, 2):
        ang = math.radians(90 + ti * 13)
        for s in range(18):
            t = s / 17.0
            tx = 32.0 + math.cos(ang) * (16.0 if phoenix else 13.0) * t
            ty = 37.0 + math.sin(ang) * (16.0 if phoenix else 13.0) * t
            col = w_tip if (phoenix and t > 0.7) else (w_hi if (not phoenix and t > 0.72) else (w_md if abs(ti) <= 1 else w_dk))
            disc(tx, ty, 2.0 - 0.5 * t, 2.0 - 0.5 * t, col)

    # 2. High-swept feathered raptor wings (arched upward with 5 distinct splayed primary wingtip pinions!)
    for sx in (-1, 1):
        # Main feathered wing arch sweeping up & outward
        for s in range(26):
            t = s / 25.0
            wx = 32.0 + sx * (5.0 + 20.5 * t)
            wy = 30.0 - 15.0 * math.sin(t * math.pi * 0.78) - 4.0 * t
            span = 6.2 * (1.0 - 0.45 * t)
            for oy in range(int(-span), int(span) + 1):
                yy = int(round(wy + oy))
                xx = int(round(wx))
                if 3 <= xx < 61 and 3 <= yy < 58:
                    v = oy / max(1.0, span)
                    col = w_tip if (phoenix and v > 0.45) else (w_hi if v < -0.25 else (w_md if v < 0.40 else w_dk))
                    bpx[xx, yy] = (*col, 255)
        # 4 crisp separated primary pinion feathers fanning from wingtip!
        for pi in range(4):
            a = math.radians((-38 + pi * 18) if sx > 0 else (218 - pi * 18))
            for k in range(11):
                t = k / 10.0
                fx = 32.0 + sx * 21.0 + math.cos(a) * 9.0 * t
                fy = 17.0 + pi * 2.4 + math.sin(a) * 9.0 * t
                col = w_tip if (t > 0.55 and phoenix) else (w_hi if t < 0.5 else w_dk)
                disc(fx, fy, 1.3 - 0.4 * t, 1.3 - 0.4 * t, col)

    # 3. Sleek streamlined bird torso + feathered raptor head + sharp hooked beak & crest!
    disc(32, 32, 6.2, 8.8, w_dk)
    disc(31, 31, 5.0, 7.6, w_md)
    disc(30, 29, 3.0, 5.2, w_hi)
    # Feathered bird neck & head facing slightly right-down
    disc(32, 20, 5.0, 4.8, head_c)
    if phoenix:
        # Swept-back golden-flame head crest plumes!
        for k in range(8):
            disc(30 - k * 0.8, 16 - k * 0.9, 1.4 - k * 0.08, 1.4 - k * 0.08, w_tip if k > 4 else w_hi)
    # Sharp hooked golden raptor beak pointing right!
    for bx, by in [(36, 19), (37, 19), (38, 20), (39, 21), (37, 20)]:
        bpx[bx, by] = (*beak_c, 255)
    bpx[34, 19] = (20, 14, 18, 255)  # sharp raptor eye

    body = apply_tinted_outline_hard(body, outline_rgb=(28, 16, 14), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_combat_special_64(kind: str) -> Image.Image:
    """Crisp 64x64 special combat/effect/summon/particle sprites (arcane_eye, bone_grab_pin, stone_shader, dream_seed, lure, eidolon, simulacrum, wormhole, death_door, vortex)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = im.load()

    if kind == "arcane_eye":
        # Floating glowing arcane cyan-violet watcher eye
        for y in range(12, 52):
            for x in range(8, 56):
                u, v = (x - 31.5) / 21.0, (y - 31.5) / 14.0
                if abs(v) <= max(0.0, 1.0 - u * u):
                    r = math.hypot(x - 31.5, y - 31.5)
                    if r <= 8.5:
                        col = (18, 12, 34) if (abs(x - 31.5) < 2.2 and abs(y - 31.5) < 6.5) else ((96, 216, 255) if r < 6.0 else (58, 118, 224))
                    else:
                        col = (232, 242, 255) if abs(v) < 0.65 else (142, 162, 224)
                    px[x, y] = (*col, 255)
        px[28, 28] = (255, 255, 255, 255)
        return apply_tinted_outline_hard(im, outline_rgb=(24, 18, 54))

    if kind == "bone_grab_pin":
        # True skeletal grasping bone-hand with separated phalanx bones, knuckle knobs, hollow palm gaps & ulna/radius wrist!
        def bone_seg(x0: float, y0: float, x1: float, y1: float, rad: float = 1.6) -> None:
            steps = max(6, int(math.hypot(x1 - x0, y1 - y0) * 2))
            for s in range(steps + 1):
                t = s / float(steps)
                cx, cy = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
                # Slightly wider bony condyle knobs at both ends of each phalanx bone!
                rr = rad * (1.28 if (t < 0.22 or t > 0.78) else 0.82)
                for dy in (-3, -2, -1, 0, 1, 2, 3):
                    for dx in (-3, -2, -1, 0, 1, 2, 3):
                        if dx * dx + dy * dy <= rr * rr:
                            xx, yy = int(round(cx + dx)), int(round(cy + dy))
                            if 3 <= xx < 61 and 3 <= yy < 61:
                                col = (246, 240, 222) if (dx <= 0 and dy <= 0) else ((206, 198, 178) if dx <= 0 else (142, 134, 120))
                                px[xx, yy] = (*col, 255)
        # Twin forearm bones (ulna & radius) rising from bottom
        bone_seg(28, 57, 29, 46, 1.9); bone_seg(36, 57, 35, 46, 1.9)
        # Carpal wrist bone cluster
        bone_seg(27, 45, 37, 45, 2.3)
        # 5 splayed skeletal metacarpal + phalanx claw fingers (with crisp dark gaps between bones!)
        fingers = [
            [(27, 43), (18, 36), (13, 27)],  # thumb claw
            [(28, 42), (22, 31), (19, 21), (20, 14)],
            [(31, 41), (29, 28), (28, 17), (29, 10)],
            [(34, 41), (36, 29), (37, 18), (36, 11)],
            [(37, 42), (43, 32), (46, 23), (45, 16)],
        ]
        for pts in fingers:
            for i in range(len(pts) - 1):
                x0, y0 = pts[i]; x1, y1 = pts[i + 1]
                # Leave 1px joint gap between bone segments so it reads 100% as SKELETAL BONES!
                bone_seg(x0 + (x1 - x0) * 0.12, y0 + (y1 - y0) * 0.12, x0 + (x1 - x0) * 0.88, y0 + (y1 - y0) * 0.88, 1.55 - i * 0.18)
        return apply_tinted_outline_hard(im, outline_rgb=(24, 20, 24))

    if kind == "stone_shader":
        # Craggy translucent-rimmed petrification rock shell
        for y in range(10, 56):
            for x in range(10, 54):
                u, v = (x - 31.5) / 20.0, (y - 33.0) / 22.0
                ang = math.atan2(v, u)
                if u * u + v * v <= 0.92 + 0.14 * math.sin(ang * 5.0):
                    g = 0.88 + 0.18 * _stone_hash(x // 2, y // 2, 777)
                    lit = (0.72 - 0.30 * u - 0.30 * v) * g
                    col = (158, 154, 148) if lit > 0.65 else ((108, 104, 100) if lit > 0.35 else (62, 60, 62))
                    px[x, y] = (*col, 220)
        return apply_tinted_outline_hard(im, outline_rgb=(26, 24, 26))

    if kind == "dream_seed":
        # Luminous swirling dream orb
        for y in range(10, 54):
            for x in range(10, 54):
                r = math.hypot(x - 31.5, y - 31.5)
                if r <= 20.0:
                    ang = math.atan2(y - 31.5, x - 31.5)
                    sw = 0.5 + 0.5 * math.sin(ang * 3.0 + r * 0.45)
                    t = 1.0 - r / 20.0
                    col = lerp_rgb((72, 46, 158), (154, 232, 255), min(1.0, t * 0.75 + sw * 0.45))
                    px[x, y] = (*col, clamp_u8(245 * (t ** 0.45)))
        return im

    if kind == "lure":
        # Wooden straw combat training dummy / decoy!
        paste_crisp_pixel_shadow(im, 32, 56, 14, 4, alpha_core=96, alpha_rim=44)
        body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
        bpx = body.load()
        for y in range(26, 56):
            for x in range(29, 35):
                bpx[x, y] = (124, 82, 44, 255) if x < 32 else (86, 54, 28, 255)
        for y in range(26, 31):
            for x in range(13, 51):
                bpx[x, y] = (132, 88, 48, 255) if y < 29 else (88, 56, 30, 255)
        # Burlap straw torso & round stitched target head
        for y in range(24, 44):
            for x in range(23, 41):
                if abs(x - 31.5) <= 8.5:
                    lit = 1.08 if x < 31 else 0.82
                    bpx[x, y] = (clamp_u8(196 * lit), clamp_u8(162 * lit), clamp_u8(94 * lit), 255)
        for y in range(11, 24):
            for x in range(25, 39):
                if ((x - 31.5) / 6.5) ** 2 + ((y - 17.5) / 6.2) ** 2 <= 1.0:
                    lit = 1.08 if x < 31 else 0.84
                    bpx[x, y] = (clamp_u8(208 * lit), clamp_u8(176 * lit), clamp_u8(108 * lit), 255)
        bpx[29, 17] = (34, 24, 18, 255); bpx[34, 17] = (34, 24, 18, 255)
        im.alpha_composite(apply_tinted_outline_hard(body, outline_rgb=(28, 20, 14)))
        return im

    if kind in ("eidolon", "simulacrum"):
        # Use our proven high-craft hooded spectral wraith silhouette (zero Pac-Man ghost look!)
        from pixel_harmony import build_spectral_native64
        base = build_spectral_native64("banshee" if kind == "eidolon" else "dreadmaster")
        if kind == "eidolon":
            return _tint_sprite_rgb(base, (1.10, 1.06, 1.18), (12, 10, 18))
        return _tint_sprite_rgb(base, (1.14, 0.78, 1.24), (14, 0, 18))

    if kind in ("wormhole", "vortex", "death_door_swirl", "temporal_yellow", "temporal_blue", "void_vortex", "swirl_effect"):
        # 100% transparent swirling elemental/chronomantic portal vortices!
        c1, c2 = {
            "wormhole":         ((92, 42, 186),  (168, 232, 255)),
            "vortex":           ((32, 102, 214), (176, 244, 255)),
            "death_door_swirl": ((26, 68, 44),   (138, 236, 152)),
            "temporal_yellow":  ((196, 122, 18), (255, 244, 148)),
            "temporal_blue":    ((24, 112, 218), (186, 246, 255)),
            "void_vortex":      ((58, 22, 128),  (192, 134, 255)),
            "swirl_effect":     ((176, 112, 34), (242, 248, 255)),
        }[kind]
        arms = 4.0 if kind.startswith("temporal_") else 3.0
        for y in range(2, 62):
            for x in range(2, 62):
                dx, dy = x - 31.5, y - 31.5
                r = math.hypot(dx, dy) / 29.0
                if r <= 1.0:
                    ang = math.atan2(dy, dx)
                    arm = 0.5 + 0.5 * math.sin(ang * arms + r * 11.5)
                    a = clamp_u8(245 * ((1.0 - r) ** 0.78) * (0.32 + 0.68 * arm))
                    col = lerp_rgb(c1, c2, min(1.0, arm * 0.8 + (1.0 - r) * 0.5))
                    if a > 12:
                        px[x, y] = (*col, a)
        return im

    if kind == "death_door":
        # Dark obsidian arched death portal gateway
        for y in range(8, 58):
            for x in range(14, 50):
                dx = abs(x - 31.5)
                in_arch = (y >= 24 and dx <= 16) or (y < 24 and (dx / 16.0) ** 2 + ((24 - y) / 16.0) ** 2 <= 1.0)
                if in_arch:
                    inner = (y >= 26 and dx <= 11) or (y < 26 and (dx / 11.0) ** 2 + ((26 - y) / 11.0) ** 2 <= 1.0)
                    px[x, y] = (32, 118, 72, 225) if inner else ((78, 74, 86, 255) if x < 31 else (44, 42, 52, 255))
        return apply_tinted_outline_hard(im, outline_rgb=(16, 14, 22))

    raise ValueError(f"Unknown combat sprite: {kind}")


def _build_transparent_jungle_fern_64() -> Image.Image:
    """Crisp 64x64 transparent tropical jungle fern ground cluster."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 50, 16, 5, alpha_core=78, alpha_rim=36)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()
    fronds = [(-150, 21), (-115, 22), (-75, 20), (-30, 22), (10, 19), (168, 19)]
    for ang_d, length in fronds:
        ang = math.radians(ang_d)
        ca, sa = math.cos(ang), math.sin(ang)
        for s in range(24):
            t = s / 23.0
            fx = 32.0 + ca * length * t
            fy = 44.0 + sa * length * t * 0.75 + 4.5 * (t * t)
            w = 3.6 * math.sin(t * math.pi) + 0.7
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    if dx * dx + dy * dy <= w * w:
                        xx, yy = int(round(fx + dx)), int(round(fy + dy))
                        if 4 <= xx < 60 and 10 <= yy < 58:
                            col = (104, 178, 68) if dy < 0 else ((52, 118, 46) if dy <= 1 else (24, 64, 30))
                            px[xx, yy] = (*col, 255)
    body = apply_tinted_outline_hard(body, outline_rgb=(14, 28, 16), outline_alpha=225)
    im.alpha_composite(body)
    return im


def _build_elven_tree_house_64(snowy: bool = False) -> Image.Image:
    """Crisp 64x64 Shatur Elven Tree Dwelling (warm lantern-lit wooden hall nestled in lush/snowy canopy)."""
    im = _build_transparent_broadleaf(tall=False, season="winter" if snowy else "summer")
    px = im.load()
    # Carve cozy wooden curved elven balcony + arched doorway + warm golden glowing windows into mid-trunk/canopy!
    for y in range(25, 47):
        for x in range(20, 45):
            if y < 32:
                # Curved shingled timber roof eaves
                hw = 12.0 * (0.4 + 0.6 * ((y - 25) / 7.0))
                if abs(x - 32) <= hw:
                    col = (212, 228, 244) if (snowy and y < 29) else ((122, 86, 52) if y % 2 == 0 else (96, 66, 38))
                    px[x, y] = (*col, 255)
            elif abs(x - 32) <= 10:
                # Cream-timber elven wall + arched warm amber doorway/windows
                in_door = (abs(x - 32) <= 3 and y >= 37)
                in_win = ((abs(x - 26) <= 1 or abs(x - 38) <= 1) and 35 <= y <= 39)
                if in_door or in_win:
                    px[x, y] = (252, 212, 108, 255) if (y < 43) else (196, 134, 48, 255)
                elif y == 46 or abs(x - 32) == 10:
                    px[x, y] = (72, 48, 28, 255)
                else:
                    lit = 1.06 if x < 32 else 0.86
                    px[x, y] = (clamp_u8(178 * lit), clamp_u8(146 * lit), clamp_u8(102 * lit), 255)
    return im


def _scrub_wose_pink_to_autumn_moss(img: Image.Image, crimson_boss: bool = False) -> Image.Image:
    """Remaps Wesnoth wose's neon-pink blossom pixels into natural forest moss/berries (zero pink artifacts!)."""
    out = img.convert("RGBA").copy()
    px = out.load()
    w, h = out.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            # Detect Wesnoth wose-elder pink/magenta blossom/ribbon tones (high R & B, low G)
            if r > g + 26 and b > g + 14:
                luma = 0.299 * r + 0.587 * g + 0.114 * b
                if crimson_boss:
                    px[x, y] = (clamp_u8(luma * 1.35), clamp_u8(luma * 0.45), clamp_u8(luma * 0.28), a)
                else:
                    px[x, y] = (clamp_u8(luma * 1.18), clamp_u8(luma * 0.92), clamp_u8(luma * 0.34), a)
    return out


def _build_honey_tree_64() -> Image.Image:
    """Crisp 64x64 Honey Tree (npc/immovable_plants_honey_tree.png): gnarled oak with hanging golden beehive & bees!"""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 56, 20, 6, alpha_core=108, alpha_rim=50)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    # 1. Gnarled wide oak trunk + sturdy right-reaching bough holding the hive
    for y in range(28, 56):
        t = (y - 28.0) / 28.0
        hw = 5.5 + 4.5 * (t ** 1.7)
        for x in range(16, 42):
            dx = x - 27.5
            if abs(dx) <= hw:
                u = dx / max(1.0, hw)
                lit = (0.98 - 0.36 * u) * (0.92 + 0.14 * _stone_hash(x, y, 601))
                px[x, y] = (clamp_u8(116 * lit), clamp_u8(74 * lit), clamp_u8(42 * lit), 255)
    # Sturdy oak branch extending right to x=46, y=30
    for s in range(22):
        t = s / 21.0
        bx, by = 30.0 + 16.0 * t, 35.0 - 5.0 * t
        for dy in (-2, -1, 0, 1, 2):
            for dx in (-2, -1, 0, 1, 2):
                if dx * dx + dy * dy <= (2.4 - t * 0.8) ** 2:
                    px[int(bx + dx), int(by + dy)] = (108, 68, 38, 255)

    # 2. Lush leafy forest-green canopy crown (shifted slightly left so hive hangs cleanly visible on right!)
    for ci, (cx, cy, rx, ry) in enumerate([(22, 24, 14, 11), (36, 20, 14, 11), (28, 15, 14, 10), (16, 28, 9, 8)]):
        for y in range(4, 38):
            for x in range(6, 54):
                dx, dy = (x - cx) / rx, (y - cy) / ry
                if dx * dx + dy * dy <= 1.0 + 0.10 * math.sin(math.atan2(dy, dx) * 5.0 + ci):
                    v = 0.50 - 0.38 * dx - 0.44 * dy + (_stone_hash(x // 2, y // 2, 620 + ci) - 0.5) * 0.30
                    col = (128, 184, 68) if v > 0.66 else ((74, 138, 48) if v > 0.38 else ((42, 88, 34) if v > 0.16 else (24, 54, 24)))
                    px[x, y] = (*col, 255)

    # 3. Large ribbed golden-amber dripping Beehive hanging at (44, 39)!
    hcx, hcy = 44.0, 39.5
    for y in range(30, 50):
        t = (y - 30.0) / 19.0
        hw = 8.4 * math.sin((t ** 0.72) * math.pi) + 1.2
        ridge = 0.16 * math.sin(y * 1.65)
        for x in range(34, 55):
            dx = x - hcx
            if abs(dx) <= hw:
                u = dx / max(1.0, hw)
                lit = 0.68 - 0.36 * u - 0.14 * t + ridge
                col = (255, 224, 102) if lit > 0.68 else ((234, 174, 46) if lit > 0.42 else ((176, 112, 24) if lit > 0.22 else (116, 66, 18)))
                px[x, y] = (*col, 255)
    # Dark hive entrance hole + golden dripping honey drop at bottom
    for dy in (-2, -1, 0, 1, 2):
        for dx in (-2, -1, 0, 1, 2):
            if dx * dx + dy * dy <= 3.5:
                px[44 + dx, 41 + dy] = (42, 22, 12, 255)
    for hy in (50, 51, 52):
        px[44, hy] = (252, 206, 56, 255)
    # Golden honey pool beneath hive
    for dx in range(-4, 5):
        px[44 + dx, 55] = (232, 168, 36, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(20, 18, 16), outline_alpha=235)
    im.alpha_composite(body)
    # 5 crisp orbiting yellow-black buzzing bees around the hive!
    bpx = im.load()
    for bx, by in [(54, 33), (52, 46), (36, 48), (50, 26), (17, 39)]:
        bpx[bx, by] = (255, 224, 52, 255)
        bpx[bx + 1, by] = (24, 20, 16, 255)
        bpx[bx, by - 1] = (224, 242, 255, 220)
    return im


def _build_venus_flytrap_64() -> Image.Image:
    """Crisp 64x64 Giant Venus Flytrap (npc/immovable_plants_giant_venus_flytrap.png): gaping toothed crimson jaws!"""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 55, 21, 6, alpha_core=112, alpha_rim=52)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    # 1. Basal rosette of sprawling dark-emerald toothed leaves hugging the floor
    for ang_d, L in ((-158, 22), (-128, 19), (-52, 19), (-22, 22), (162, 18), (18, 18)):
        a = math.radians(ang_d)
        ca, sa = math.cos(a), math.sin(a)
        for s in range(24):
            t = s / 23.0
            lx, ly = 32.0 + ca * L * t, 48.0 + sa * L * t * 0.52
            w = 4.5 * math.sin(t * math.pi) + 0.8
            for dy in range(-4, 5):
                for dx in range(-4, 5):
                    if dx * dx + dy * dy <= w * w:
                        xx, yy = int(round(lx + dx)), int(round(ly + dy))
                        if 4 <= xx < 60 and 30 <= yy < 58:
                            col = (94, 174, 62) if dy < 0 else ((46, 114, 42) if dy <= 1 else (24, 64, 28))
                            px[xx, yy] = (*col, 255)

    # 2. Thick curved muscular green vine stalk rising from (32, 50) to main jaw (33, 24) + side bud (17, 35)
    for pts, r_base in (([(32, 50), (26, 40), (29, 30), (33, 24)], 3.8), ([(31, 47), (22, 42), (16, 35)], 2.4), ([(34, 47), (44, 42), (49, 34)], 2.3)):
        for i in range(len(pts) - 1):
            x0, y0 = pts[i]; x1, y1 = pts[i + 1]
            for s in range(16):
                t = s / 15.0
                cx, cy = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
                rr = r_base * (1.0 - 0.18 * t)
                for dy in range(-4, 5):
                    for dx in range(-4, 5):
                        if dx * dx + dy * dy <= rr * rr:
                            xx, yy = int(round(cx + dx)), int(round(cy + dy))
                            if 4 <= xx < 60 and 6 <= yy < 58:
                                col = (106, 186, 66) if dx < 0 else (48, 118, 44)
                                px[xx, yy] = (*col, 255)

    # Helper to draw a gaping crimson-mouthed Venus Flytrap jaw head
    def draw_jaw_head(cx: float, cy: float, rx: float, ry: float, tilt: float = 0.0) -> None:
        # Outer green bulbous jaw shell
        for y in range(max(4, int(cy - ry) - 3), min(58, int(cy + ry) + 4)):
            for x in range(max(4, int(cx - rx) - 3), min(60, int(cx + rx) + 4)):
                u = (x - cx) / rx
                v = (y - cy) / ry
                if u * u + v * v <= 1.0:
                    # Gaping crimson inner maw opening on upper-front half!
                    mouth_y = v + 0.12 - tilt * u
                    if mouth_y < 0.24 and (u * u * 1.25 + (mouth_y + 0.16) ** 2 * 1.45) <= 0.78:
                        depth = max(0.0, 1.0 - (u * u + (mouth_y + 0.18) ** 2))
                        col = (104, 16, 32) if depth > 0.55 else ((192, 38, 62) if depth > 0.22 else (238, 88, 108))
                    else:
                        lit = 0.52 - 0.36 * u - 0.42 * v
                        col = (126, 206, 74) if lit > 0.62 else ((68, 146, 52) if lit > 0.30 else (34, 82, 34))
                    px[x, y] = (*col, 255)
        # Sharp interlocking white-chartreuse marginal spikes/teeth along upper & lower jaw lips!
        for ti in range(-3, 4):
            tx = int(round(cx + ti * (rx * 0.26)))
            ty_top = int(round(cy - ry * 0.62 + abs(ti) * 1.1))
            ty_bot = int(round(cy + ry * 0.18 + abs(ti) * 0.8))
            for k in range(3):
                if 3 <= tx < 61 and 3 <= ty_top + k < 60:
                    px[tx, ty_top + k] = (232, 252, 184, 255)
                if 3 <= tx < 61 and 3 <= ty_bot - k < 60:
                    px[tx, ty_bot - k] = (232, 252, 184, 255)

    draw_jaw_head(15.5, 34.0, 8.5, 7.2, tilt=-0.2)
    draw_jaw_head(49.5, 33.0, 8.0, 6.8, tilt=0.2)
    draw_jaw_head(32.5, 20.5, 14.0, 12.0, tilt=0.05)

    body = apply_tinted_outline_hard(body, outline_rgb=(16, 24, 14), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_rimebark_64() -> Image.Image:
    """Crisp 64x64 Rimebark (npc/immovable_plants_rimebark.png): ice-encased frost-blasted treant/shrub!"""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 56, 19, 6, alpha_core=108, alpha_rim=50)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    # 1. Twisted dark frost-bitten blue-grey trunk + splayed ice-rimed roots
    for y in range(20, 56):
        t = (y - 20.0) / 36.0
        hw = 4.6 + 5.4 * (t ** 1.65)
        for x in range(16, 48):
            dx = x - 32.0 + math.sin(t * 5.0) * 1.5
            if abs(dx) <= hw:
                u = dx / max(1.0, hw)
                lit = (0.96 - 0.36 * u) * (0.90 + 0.14 * _stone_hash(x, y, 640))
                px[x, y] = (clamp_u8(74 * lit), clamp_u8(94 * lit), clamp_u8(122 * lit), 255)

    # 2. Crystalline frosted ice boughs & hanging icicle clusters
    for ci, (cx, cy, rx, ry) in enumerate([(20, 26, 12, 10), (44, 27, 12, 10), (32, 18, 15, 11), (32, 30, 13, 8)]):
        for y in range(5, 42):
            for x in range(6, 58):
                dx, dy = (x - cx) / rx, (y - cy) / ry
                if dx * dx + dy * dy <= 1.0 + 0.16 * math.sin(math.atan2(dy, dx) * 6.0 + ci):
                    v = 0.56 - 0.38 * dx - 0.42 * dy + (_stone_hash(x // 2, y // 2, 650 + ci) - 0.5) * 0.25
                    col = (242, 252, 255) if v > 0.68 else ((164, 218, 248) if v > 0.40 else ((86, 152, 206) if v > 0.18 else (44, 86, 134)))
                    px[x, y] = (*col, 255)

    # Sharp hanging icicles + glowing frost-cyan eyes on trunk!
    for ix, iy0, ilen in [(14, 34, 8), (22, 35, 9), (41, 35, 9), (49, 34, 7)]:
        for dy in range(ilen):
            w = 1 if dy < ilen - 3 else 0
            for dx in range(-w, w + 1):
                px[ix + dx, iy0 + dy] = (218, 246, 255, 255) if dx <= 0 else (126, 194, 238, 255)
    px[29, 36] = (146, 248, 255, 255); px[35, 36] = (146, 248, 255, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(16, 26, 44), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_organic_poison_ivy_64() -> Image.Image:
    """Redesigned 64x64 Poison Ivy: lush organic creeping tangle of glossy 3-lobed ivy leaves & venom drops!"""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 52, 22, 8, alpha_core=96, alpha_rim=44)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    # 1. Creeping woody-green ivy runners crisscrossing the floor
    runners = [
        [(10, 46), (22, 42), (34, 44), (52, 38)],
        [(14, 28), (26, 36), (38, 30), (50, 48)],
        [(24, 52), (32, 38), (30, 18), (40, 14)],
    ]
    for pts in runners:
        for i in range(len(pts) - 1):
            x0, y0 = pts[i]; x1, y1 = pts[i + 1]
            for s in range(18):
                t = s / 17.0
                cx, cy = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        if abs(dx) + abs(dy) <= 1:
                            xx, yy = int(round(cx + dx)), int(round(cy + dy))
                            if 4 <= xx < 60 and 8 <= yy < 58:
                                px[xx, yy] = (62, 78, 36, 255) if dy <= 0 else (38, 48, 24, 255)

    # 2. Clusters of authentic pointed ivy leaves ("leaves of three") overlapping organically!
    def draw_ivy_leaf(cx: float, cy: float, ang_d: float, length: float, width: float, bright_shift: float = 0.0) -> None:
        a = math.radians(ang_d)
        ca, sa = math.cos(a), math.sin(a)
        for y in range(max(4, int(cy - length) - 2), min(59, int(cy + length) + 3)):
            for x in range(max(4, int(cx - length) - 2), min(60, int(cx + length) + 3)):
                rx, ry = x - cx, y - cy
                u = (rx * ca + ry * sa) / length
                v = (-rx * sa + ry * ca) / width
                if u < -0.1 or u > 1.0:
                    continue
                t = (u + 0.1) / 1.1
                # Classic lobed ivy leaf silhouette (wider lobed base tapering to sharp point)
                env = (math.sin(t * math.pi) ** 0.58) * (1.18 - 0.45 * t) * (1.0 + 0.16 * math.sin(t * 9.5))
                if abs(v) <= env:
                    if abs(v) < 0.13 and u < 0.72:
                        col = (144, 214, 78)  # bright pale leaf midrib vein!
                    else:
                        lit = 0.52 - 0.28 * v + 0.22 * u + bright_shift
                        col = (126, 204, 64) if lit > 0.70 else ((66, 152, 48) if lit > 0.42 else ((34, 96, 36) if lit > 0.20 else (18, 56, 24)))
                    px[x, y] = (*col, 255)

    # Back layer leaves -> front bright leaves
    for lx, ly, ang, L, W, bs in [
        (22, 40, -145, 13, 7.2, -0.10), (42, 42, -30, 13, 7.2, -0.10),
        (19, 32, -110, 13, 7.0, 0.0),   (45, 32, -65, 13, 7.0, 0.0),
        (30, 44, 130,  12, 6.8, -0.08), (36, 44, 45,  12, 6.8, -0.08),
        (28, 30, -135, 14, 7.5, 0.06),  (36, 28, -45, 14, 7.5, 0.06),
        (31, 24, -88,  15, 7.8, 0.12),  (25, 38, 165, 12, 6.6, 0.04),
        (39, 38, 15,   12, 6.6, 0.04),  (32, 35, -75, 12, 6.8, 0.10),
    ]:
        draw_ivy_leaf(lx, ly, ang, L, W, bs)

    # Tiny toxic glowing chartreuse venom dew droplets & crimson poison berries
    for bx, by in [(29, 35), (34, 37), (31, 39)]:
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if abs(dx) + abs(dy) <= 1:
                    px[bx + dx, by + dy] = (196, 34, 48, 255) if (dx + dy >= 0) else (246, 98, 108, 255)
    for vx, vy in [(20, 21), (44, 22), (31, 12), (16, 42), (48, 42)]:
        px[vx, vy] = (196, 255, 72, 255)
        px[vx, vy + 1] = (132, 224, 48, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(12, 26, 14), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_crystal_rat_64(vendor_root: Path) -> Image.Image:
    """Dedicated 64x64 Giant Crystal Rat (W2 giant-rat tinted pale rose-quartz + anchored crystal spines!)."""
    raw = Image.open(vendor_root / "wesnoth_biomes/data/core/images/units/monsters/giant-rat.png").convert("RGBA")
    tinted = _tint_sprite_rgb(raw, (1.16, 0.94, 1.30), (24, 12, 32))
    im = place_unit_w2(tinted, canvas_size=(64, 64), max_w=56, max_h=56, shadow_rx=18, allow_upscale=True)
    px = im.load()
    # Find the exact top silhouette y of the rat's arched back at each x so shards grow DIRECTLY out of the fur!
    for sx, sh in ((26, 7), (31, 9), (36, 8), (41, 6)):
        top_y = None
        for y in range(14, 52):
            if px[sx, y][3] >= 200:
                top_y = y
                break
        if top_y is None:
            continue
        base_y = top_y + 2  # root embedded cleanly into the rat's back!
        for k in range(sh):
            w = 1 if k < sh - 2 else 0
            for dx in range(-w, w + 1):
                xx, yy = sx + dx, base_y - k
                if 2 <= xx < 62 and 2 <= yy < 62:
                    px[xx, yy] = (246, 232, 255, 255) if (dx <= 0 and k >= sh - 3) else ((196, 134, 248, 255) if dx <= 0 else (122, 66, 184, 255))
    return im


def _build_demon_imp_64(variant: str = "water") -> Image.Image:
    """Crisp native 64x64 Winged Horned Minor Demon Imp (water_imp, fire_imp, quasit, wretchling)."""
    palettes = {
        # (skin_dk, skin_md, skin_hi, wing_dk, wing_md, eye_rgb, horn_rgb)
        "water":     ((20, 62, 98),   (42, 128, 178),  (112, 208, 242), (16, 48, 86),  (34, 96, 146),  (164, 255, 244), (196, 228, 242)),
        "fire":      ((96, 20, 18),   (186, 46, 28),   (246, 124, 52),  (64, 14, 18),  (128, 28, 26),  (255, 236, 86),  (68, 52, 48)),
        "quasit":    ((34, 68, 32),   (72, 138, 54),   (138, 208, 92),  (24, 48, 28),  (52, 96, 44),   (255, 194, 52),  (92, 82, 68)),
        "wretchling":((46, 54, 24),   (104, 126, 38),  (178, 206, 74),  (32, 38, 20),  (74, 88, 32),   (238, 72, 48),   (112, 96, 74)),
    }
    sk_d, sk_m, sk_h, wg_d, wg_m, eye_c, horn_c = palettes[variant]

    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 56, 15, 5, alpha_core=106, alpha_rim=48)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    def disc(cx: float, cy: float, rx: float, ry: float, col: Tuple[int, int, int]) -> None:
        for y in range(max(3, int(cy - ry) - 1), min(60, int(cy + ry) + 2)):
            for x in range(max(3, int(cx - rx) - 1), min(60, int(cx + rx) + 2)):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
                    px[x, y] = (*col, 255)

    # 1. Bat-like / finned demon wings spread symmetrically behind torso
    for sx in (-1, 1):
        for y in range(14, 38):
            for x in range(4, 60):
                dx = (x - 32.0) * sx
                if dx < 6.0 or dx > 25.0:
                    continue
                t = (dx - 6.0) / 19.0
                top_y = 26.0 - 11.0 * math.sin(t * math.pi * 0.85)
                bot_y = 33.0 + 4.0 * math.sin(t * math.pi * 2.2) - 4.0 * t
                if top_y <= y <= bot_y:
                    col = wg_m if (y < top_y + 4.0) else wg_d
                    px[x, y] = (*col, 255)

    # 2. Barbed curving demon tail curling out to lower right
    tail_pts = [(36, 41), (45, 44), (51, 39), (49, 32)]
    for i in range(len(tail_pts) - 1):
        x0, y0 = tail_pts[i]; x1, y1 = tail_pts[i + 1]
        for s in range(14):
            t = s / 13.0
            disc(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, 1.5, 1.5, sk_d)
    # Arrowhead barb tip
    disc(49, 30, 2.6, 2.2, sk_h)

    # 3. Hunched agile imp legs & clawed feet
    for sx in (-1, 1):
        disc(32 + sx * 5.5, 44, 3.2, 5.5, sk_d)
        disc(32 + sx * 6.5, 50, 3.4, 2.4, sk_m)

    # 4. Lean crouched torso + clawed outstretched arms
    disc(32, 34, 7.5, 9.0, sk_d)
    disc(30.5, 32.5, 6.2, 7.5, sk_m)
    disc(29.5, 31.0, 3.6, 4.4, sk_h)
    for sx in (-1, 1):
        disc(32 + sx * 9.5, 33, 3.8, 2.8, sk_m)
        disc(32 + sx * 12.5, 36, 2.8, 2.6, sk_h)

    # 5. Oversized mischievous horned imp head + pointed ears + glowing eyes & fanged grin
    disc(32, 20, 8.2, 7.4, sk_d)
    disc(31, 19, 7.2, 6.4, sk_m)
    disc(29.5, 17, 4.5, 3.8, sk_h)
    # Pointed goblin/demon ears
    for sx in (-1, 1):
        disc(32 + sx * 9.5, 19, 3.2, 1.8, sk_m)
        # Curving demon horns sweeping up & outward!
        for k in range(8):
            hx = 32 + sx * (4.5 + k * 0.65)
            hy = 13.5 - k * 0.95
            disc(hx, hy, 1.6 - k * 0.11, 1.6 - k * 0.11, horn_c)
    # Glowing piercing demon eyes + toothy grin
    for ex in (28, 29, 35, 36):
        px[ex, 19] = (*eye_c, 255)
    for gx in range(29, 36):
        px[gx, 23] = (24, 12, 18, 255)
    px[30, 23] = (246, 246, 236, 255); px[34, 23] = (246, 246, 236, 255)

    # Water imp gets a shimmering dorsal aqua crest & water droplets!
    if variant == "water":
        for wx, wy in [(22, 48), (44, 49), (18, 22), (46, 21)]:
            px[wx, wy] = (146, 236, 255, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(16, 14, 24), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_flying_skull_64() -> Image.Image:
    """Crisp 64x64 floating flame-wreathed undead Flying Skull (npc/undead_skull_flying_skull.png)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 56, 13, 4, alpha_core=80, alpha_rim=38)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()
    # Spectral flame crown licking above skull
    for y in range(6, 36):
        for x in range(14, 51):
            dx = (x - 32.0) / 14.0
            dy = (y - 26.0) / 18.0
            tongue = 0.25 * math.sin(x * 0.55) + 0.18 * math.cos(x * 0.9 - y * 0.2)
            if dx * dx + dy * dy <= 0.85 + tongue and y < 34:
                t = max(0.0, (y - 7.0) / 26.0)
                col = (255, 238, 132) if t > 0.6 else ((246, 138, 38) if t > 0.3 else (196, 48, 26))
                px[x, y] = (*col, 255)
    # Ivory cranium & jaw
    for y in range(18, 49):
        for x in range(18, 47):
            u, v = (x - 32.0) / 12.0, (y - 30.0) / 11.5
            in_cranium = (u * u + v * v <= 1.0)
            in_jaw = (abs(x - 32) <= 7 and 37 <= y <= 46)
            if in_cranium or in_jaw:
                lit = 0.65 - 0.34 * u - 0.30 * v
                col = (246, 240, 224) if lit > 0.68 else ((212, 202, 182) if lit > 0.38 else (146, 136, 122))
                px[x, y] = (*col, 255)
    # Deep black eye sockets with burning embers + nasal cavity + teeth
    for ecx in (27, 37):
        for dy in (-3, -2, -1, 0, 1, 2, 3):
            for dx in (-3, -2, -1, 0, 1, 2, 3):
                if dx * dx + dy * dy <= 9:
                    px[ecx + dx, 31 + dy] = (24, 14, 22, 255)
        px[ecx, 31] = (255, 198, 64, 255)
    for dy in (0, 1, 2, 3):
        px[32, 35 + dy] = (28, 18, 24, 255)
    for tx in (27, 30, 33, 36):
        for ty in (42, 43, 44):
            px[tx, ty] = (52, 44, 42, 255)
    body = apply_tinted_outline_hard(body, outline_rgb=(24, 14, 20), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_mummy_64() -> Image.Image:
    """Crisp 64x64 Ancient Linen-Wrapped Shambling Mummy (npc/undead_mummy_rotting_mummy.png)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 57, 16, 5, alpha_core=112, alpha_rim=50)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    def wrapped_seg(pts: Sequence[Tuple[float, float]], rad: float) -> None:
        for i in range(len(pts) - 1):
            x0, y0 = pts[i]; x1, y1 = pts[i + 1]
            steps = max(8, int(math.hypot(x1 - x0, y1 - y0) * 2))
            for s in range(steps + 1):
                t = s / float(steps)
                cx, cy = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
                for dy in range(int(-rad) - 1, int(rad) + 2):
                    for dx in range(int(-rad) - 1, int(rad) + 2):
                        if dx * dx + dy * dy <= rad * rad:
                            xx, yy = int(round(cx + dx)), int(round(cy + dy))
                            if 4 <= xx < 60 and 6 <= yy < 59:
                                u = dx / max(1.0, rad)
                                band = ((yy + int(xx * 0.35)) % 4 == 0)
                                lit = 0.66 - 0.34 * u - (0.28 if band else 0.0)
                                col = (232, 218, 184) if lit > 0.64 else ((186, 168, 134) if lit > 0.36 else (122, 106, 80))
                                px[xx, yy] = (*col, 255)

    # Shambling stride legs, hunched wrapped torso, reaching forward zombie-mummy arms!
    wrapped_seg([(27, 41), (25, 54)], 3.6)
    wrapped_seg([(36, 41), (39, 54)], 3.6)
    wrapped_seg([(32, 25), (31, 41)], 7.6)
    wrapped_seg([(25, 27), (17, 30), (13, 35)], 3.1)
    wrapped_seg([(38, 27), (46, 29), (50, 34)], 3.1)
    # Slightly tilted bandaged head
    for y in range(11, 25):
        for x in range(24, 39):
            if ((x - 31.0) / 6.5) ** 2 + ((y - 18.0) / 6.8) ** 2 <= 1.0:
                u = (x - 31.0) / 6.5
                band = ((y + int(x * 0.35)) % 3 == 0)
                lit = 0.68 - 0.32 * u - (0.26 if band else 0.0)
                col = (234, 220, 186) if lit > 0.64 else ((188, 170, 136) if lit > 0.38 else (124, 108, 82))
                px[x, y] = (*col, 255)
    # Dark shadowed eye slit + glowing eerie emerald-gold eyes + trailing tattered linen strips
    for ex in range(26, 36):
        px[ex, 17] = (32, 24, 24, 255)
    px[28, 17] = (232, 248, 88, 255); px[33, 17] = (232, 248, 88, 255)
    for dy in range(10):
        px[14 + (dy % 2), 35 + dy] = (188, 170, 136, 255)
        px[49 - (dy % 2), 34 + dy] = (176, 158, 124, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(24, 20, 18), outline_alpha=235)
    im.alpha_composite(body)
    return im


def _build_cute_bunny_64() -> Image.Image:
    """Crisp 64x64 Cute Little White Bunny (npc/vermin_rodent_cute_little_bunny.png)."""
    im = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    paste_crisp_pixel_shadow(im, 32, 54, 14, 4, alpha_core=88, alpha_rim=42)
    body = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    px = body.load()

    def ell(cx: float, cy: float, rx: float, ry: float, hi: bool = False) -> None:
        for y in range(max(4, int(cy - ry) - 1), min(58, int(cy + ry) + 2)):
            for x in range(max(4, int(cx - rx) - 1), min(60, int(cx + rx) + 2)):
                u, v = (x - cx) / rx, (y - cy) / ry
                if u * u + v * v <= 1.0:
                    lit = 0.65 - 0.30 * u - 0.32 * v + (0.12 if hi else 0.0)
                    col = (252, 250, 248) if lit > 0.66 else ((224, 220, 218) if lit > 0.36 else (168, 162, 164))
                    px[x, y] = (*col, 255)

    # Tall upright bunny ears with soft pink inner ear
    ell(26, 21, 2.8, 8.5); ell(33, 21, 2.8, 8.5)
    for ey in range(16, 25):
        px[26, ey] = (232, 178, 186, 255); px[33, ey] = (232, 178, 186, 255)
    # Plump fluffy body, cotton tail & round head
    ell(35, 42, 11.0, 9.2)
    ell(46, 43, 4.2, 4.0, hi=True)
    ell(26, 33, 7.6, 6.8, hi=True)
    # Dark round eye + pink button nose
    px[23, 32] = (24, 20, 28, 255); px[24, 32] = (24, 20, 28, 255)
    px[23, 31] = (255, 255, 255, 255)
    px[20, 34] = (234, 152, 164, 255)

    body = apply_tinted_outline_hard(body, outline_rgb=(36, 32, 40), outline_alpha=230)
    im.alpha_composite(body)
    return im


def build_all(save_asset_png: Callable, vendor_root: Path) -> Dict[str, Image.Image]:
    """Build dedicated dungeon biomes, props, landmarks & core zone unique bosses."""
    built: Dict[str, Image.Image] = {}

    # ── 0. Natural 2.5D Connected Granite Dungeon Walls & Floors ─────────────
    for idx in range(4):
        rel = f"terrain/granite_wall_top_0{idx + 1}.png"
        roof = _build_seamless_wall_roof(idx)
        save_asset_png(roof, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"64x64 seamless interior fortress wall roof slab #{idx + 1}")
        built[rel] = roof

    wall_face_specs = [
        ("terrain/granite_wall1.png", 0, "64x64 natural large-block medieval ashlar wall face (base)"),
        ("terrain/granite_wall2.png", 1, "64x64 natural staggered ashlar wall face variant 2"),
        ("terrain/granite_wall_v3.png", 2, "64x64 weathered cracked ashlar wall face variant 3"),
        ("terrain/granite_wall_v4.png", 3, "64x64 damp weathered ashlar wall face variant 4"),
        ("terrain/granite_wall_v5.png", 4, "64x64 fortress ashlar wall with iron mounting ring variant 5"),
        ("terrain/granite_wall_lichen.png", 5, "64x64 mossy/ivy-draped dungeon ashlar wall face"),
    ]
    for rel, var_id, notes in wall_face_specs:
        wf = _build_organic_ashlar_wall_face(var_id)
        save_asset_png(wf, rel, category="terrain", origin="original_e21_1to1", modifications=notes)
        built[rel] = wf

    for rel, ov in _build_wall_edge_overlays().items():
        save_asset_png(ov, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"64x64 seamless 2.5D wall edge/shadow overlay ({rel})")
        built[rel] = ov

    for idx, rel in enumerate([
        "terrain/marble_floor.png",
        "terrain/marble_floor_v2.png",
        "terrain/marble_floor_v3.png",
        "terrain/marble_floor_v4.png",
    ]):
        flr = _build_organic_dungeon_floor(idx)
        save_asset_png(flr, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"64x64 organic calm cut-stone dungeon floor variant #{idx + 1}")
        built[rel] = flr
        if idx == 0:
            save_asset_png(flr, "terrain/floor_tile.png", category="terrain", origin="original_e21_1to1",
                           modifications="64x64 organic calm cut-stone dungeon floor (base)")
            built["terrain/floor_tile.png"] = flr

    # ── 0b. Seamless Granite Doors & Harmonized Orthogonal Cool-Slate Stairs ─
    for rel, dim in _build_granite_doors_seamless().items():
        save_asset_png(dim, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"64x64 seamless ashlar-integrated dungeon door ({rel})")
        built[rel] = dim

    for rel, sim in _build_harmonized_dungeon_stairs().items():
        save_asset_png(sim, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"64x64 flush cool-slate orthogonal dungeon stairs ({rel})")
        built[rel] = sim

    # ── 0c. Unmistakable 64x64 Dungeon Fungal Mold Monsters (5 variants!) ────
    for mkey in ("brown", "grey", "green", "shining", "skeletal"):
        rel = f"npc/immovable_molds_{mkey}_mold.png"
        mim = _build_fungal_mold_64(mkey)
        save_asset_png(mim, rel, category="npc", origin="original_e21_1to1",
                       modifications=f"64x64 crisp pixel-art {mkey} fungal mold colony (1:1 original)")
        built[rel] = mim

    # ── 0d. Transparent Layered Forest Trees (100% contract-matched 64x128 tall & 64x64 compact!) ──
    for rel, im_tree, notes in [
        ("terrain/trees/tall_pine_winter.png",       _build_transparent_pine(tall=True, snowy=True),         "64x128 transparent snow-laden alpine pine for Norgos' Lair"),
        ("terrain/trees/tall_elm_winter.png",        _build_transparent_broadleaf(tall=True, season="winter"), "64x128 transparent frost-dusted winter oak/elm for Norgos' Lair"),
        ("terrain/trees/small_pine_winter.png",      _build_transparent_pine(tall=False, snowy=True),        "64x64 transparent compact snow pine for Norgos' Lair & Worldmap"),
        ("terrain/trees/tall_pine_summer.png",       _build_transparent_pine(tall=True, snowy=False),        "64x128 transparent evergreen pine for Trollmire/Old Forest"),
        ("terrain/trees/tall_oak_summer.png",        _build_transparent_broadleaf(tall=True, season="summer"), "64x128 transparent broadleaf oak/elm for Trollmire/Old Forest"),
        ("terrain/trees/small_tree_summer.png",      _build_transparent_pine(tall=False, snowy=False),       "64x64 transparent compact forest tree for forests & Worldmap"),
        ("terrain/trees/tall_autumn.png",            _build_transparent_broadleaf(tall=True, season="autumn"), "64x128 transparent autumn amber-gold tree"),
        ("terrain/trees/small_tree_autumn.png",      _build_transparent_broadleaf(tall=False, season="autumn"), "64x64 transparent compact autumn tree"),
        ("terrain/trees/tall_burnt.png",             _build_transparent_pine(tall=True, snowy=False, burnt=True), "64x128 transparent charred deadwood tree"),
        ("terrain/trees/small_tree_burnt.png",       _build_transparent_pine(tall=False, snowy=False, burnt=True), "64x64 transparent compact charred deadwood tree"),
        ("terrain/trees/dark_snow_tall.png",         _build_transparent_dark_snow_tree(tall=True),           "64x128 transparent Point Zero dark-snow pine"),
        ("terrain/trees/dark_snow_small.png",        _build_transparent_dark_snow_tree(tall=False),          "64x64 transparent Point Zero compact dark-snow pine"),
        ("terrain/trees/swamp_tall.png",             _build_transparent_swamp_tree(tall=True),               "64x128 transparent weeping mossy swamp tree for Last Hope Graveyard"),
        ("terrain/trees/swamp_small.png",            _build_transparent_swamp_tree(tall=False),              "64x64 transparent compact weeping swamp tree for Last Hope Graveyard"),
        ("terrain/trees/palm_tall.png",              _build_transparent_palm(tall=True),                     "64x128 transparent tall desert oasis palm tree"),
        ("terrain/trees/palm_alpha.png",             _build_transparent_palm(tall=False),                    "64x64 transparent compact desert oasis palm tree"),
        ("terrain/trees/jungle_tree_tall.png",       _build_transparent_broadleaf(tall=True, season="jungle"), "64x128 transparent tall tropical jungle canopy tree"),
        ("terrain/trees/jungle_tree_alpha.png",      _build_transparent_broadleaf(tall=False, season="jungle"), "64x64 transparent compact tropical jungle canopy tree"),
        ("terrain/trees/jungle_plant_alpha.png",     _build_transparent_jungle_fern_64(),                    "64x64 transparent tropical jungle fern ground cluster"),
        ("terrain/mushrooms/tall_dreamy_mushroom.png",  _build_underground_mushroom_tree(tall=True, biome="dreamy"),  "64x128 tall dreamy bioluminescent underground mushroom"),
        ("terrain/mushrooms/small_dreamy_mushroom.png", _build_underground_mushroom_tree(tall=False, biome="dreamy"), "64x64 compact dreamy underground mushroom"),
        ("terrain/mushrooms/tall_gloomy_mushroom.png",  _build_underground_mushroom_tree(tall=True, biome="gloomy"),  "64x128 tall gloomy underground mushroom"),
        ("terrain/mushrooms/small_gloomy_mushroom.png", _build_underground_mushroom_tree(tall=False, biome="gloomy"), "64x64 compact gloomy underground mushroom"),
        ("terrain/mushrooms/tall_slimy_mushroom.png",   _build_underground_mushroom_tree(tall=True, biome="slimy"),   "64x128 tall slimy emerald underground mushroom"),
        ("terrain/mushrooms/small_slimy_mushroom.png",  _build_underground_mushroom_tree(tall=False, biome="slimy"),  "64x64 compact slimy emerald underground mushroom"),
        ("terrain/large_tree_house.png",             _build_elven_tree_house_128(snowy=False),               "64x128 architectural Shatur elven canopy treehouse with gallery & ladder"),
        ("terrain/large_snow_tree_house.png",        _build_elven_tree_house_128(snowy=True),                "64x128 architectural snowy elven canopy treehouse"),
        ("terrain/wormhole.png",                     _build_combat_special_64("wormhole"),                   "64x64 transparent swirling purple-cyan spacetime wormhole vortex"),
        ("terrain/farportal-blue-vortex.png",        _build_combat_special_64("vortex"),                     "64x64 transparent swirling azure farportal energy vortex"),
        ("terrain/farportal-void-vortex.png",        _build_combat_special_64("void_vortex"),                "64x64 transparent cosmic indigo-violet farportal void vortex"),
        ("terrain/temporal_instability_yellow.png",  _build_combat_special_64("temporal_yellow"),            "64x64 transparent golden chronomantic instability vortex"),
        ("terrain/temporal_instability_blue.png",    _build_combat_special_64("temporal_blue"),              "64x64 transparent azure chronomantic instability vortex"),
        ("terrain/death_door_01.png",                _build_combat_special_64("death_door"),                 "64x64 obsidian arched Death Door gateway"),
        ("terrain/death_door_swirl.png",             _build_combat_special_64("death_door_swirl"),           "64x64 transparent eerie emerald death portal swirl"),
    ]:
        save_asset_png(im_tree, rel, category="terrain", origin="original_e21_1to1", modifications=notes)
        built[rel] = im_tree

    # godslayer_swirl.lua uses an artifact. Other particle objects use mod_base_items.
    swirl = _build_combat_special_64("swirl_effect")
    path = "object/artifact/swirl_effect.png"
    save_asset_png(swirl, path, category="object", origin="original_e21_1to1",
                   modifications="64x64 transparent radiant arcane swirl for godslayer_swirl.lua particle")
    built[path] = swirl

    # ── 1. Dedicated Biome Floors & Walls ────────────────────────────────────
    cave_floor_src = "wesnoth_biomes/data/core/images/terrain/cave/floor.png"
    cave_floor = _extract_wesnoth_square_tile(vendor_root, cave_floor_src, tint=(0.98, 0.94, 0.88), brightness=0.84, contrast=0.72)
    save_asset_png(cave_floor, "terrain/cave/cave_floor_1_01.png", category="terrain", origin="wesnoth",
                   sources=[vendor_root / cave_floor_src], modifications="Calm 64x64 cave floor extracted from pinned Wesnoth cave floor")
    built["terrain/cave/cave_floor_1_01.png"] = cave_floor

    cave_wall = _build_stylized_wall_64((102, 88, 74), (78, 66, 56), (44, 36, 32), style="cave")
    save_asset_png(cave_wall, "terrain/cave/cave_wall_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="64x64 rugged natural cavern rock wall")
    built["terrain/cave/cave_wall_01.png"] = cave_wall

    sand_src = "wesnoth_biomes/data/core/images/terrain/sand/desert.png"
    sand_floor = _extract_wesnoth_square_tile(vendor_root, sand_src, tint=(0.98, 0.92, 0.80), brightness=0.86, contrast=0.70)
    save_asset_png(sand_floor, "terrain/sand/sand_floor_01.png", category="terrain", origin="wesnoth",
                   sources=[vendor_root / sand_src], modifications="Calm 64x64 sandstone cavern floor for Sandworm Lair")
    built["terrain/sand/sand_floor_01.png"] = sand_floor

    sand_wall = _build_stylized_wall_64((162, 128, 82), (126, 94, 56), (76, 54, 32), style="sand")
    save_asset_png(sand_wall, "terrain/sand/sand_wall_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="64x64 packed sandstone tunnel wall for Sandworm Lair")
    built["terrain/sand/sand_wall_01.png"] = sand_wall

    maze_floor_src = "wesnoth_biomes/data/core/images/terrain/interior/stone-ancient.png"
    maze_floor = _extract_wesnoth_square_tile(vendor_root, maze_floor_src, tint=(0.86, 0.92, 0.84), brightness=0.82, contrast=0.74)
    save_asset_png(maze_floor, "terrain/maze_floor.png", category="terrain", origin="wesnoth",
                   sources=[vendor_root / maze_floor_src], modifications="Calm 64x64 mossy ancient cut-stone floor for The Maze")
    built["terrain/maze_floor.png"] = maze_floor

    maze_rock = _build_stylized_wall_64((94, 102, 92), (72, 80, 72), (38, 44, 40), style="gothic")
    save_asset_png(maze_rock, "terrain/maze_rock.png", category="terrain", origin="original_e21_1to1",
                   modifications="64x64 heavy mossy labyrinth masonry wall for The Maze")
    built["terrain/maze_rock.png"] = maze_rock

    gothic_wall = _build_stylized_wall_64((86, 84, 102), (64, 62, 78), (34, 32, 44), style="gothic")
    save_asset_png(gothic_wall, "terrain/gothic_walls/gothic_wall_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="64x64 dark gothic castle wall with arched niche for Dreadfell/Kor'Pul")
    built["terrain/gothic_walls/gothic_wall_01.png"] = gothic_wall

    bone_floor_src = "wesnoth_biomes/data/core/images/terrain/cave/flagstones-dark.png"
    bone_floor = _extract_wesnoth_square_tile(vendor_root, bone_floor_src, tint=(1.04, 0.98, 0.90), brightness=0.82, contrast=0.74)
    save_asset_png(bone_floor, "terrain/bone/bone_floor_01.png", category="terrain", origin="wesnoth",
                   sources=[vendor_root / bone_floor_src], modifications="Calm 64x64 ashen catacomb stone floor")
    built["terrain/bone/bone_floor_01.png"] = bone_floor

    bone_wall = _build_stylized_wall_64((138, 128, 114), (104, 96, 86), (54, 48, 44), style="bone")
    save_asset_png(bone_wall, "terrain/bone_wall_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="64x64 ossuary skull-inlaid bone wall")
    built["terrain/bone_wall_01.png"] = bone_wall

    slime_floor = _build_slime_floor_64()
    save_asset_png(slime_floor, "terrain/slime/slime_floor_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="Calm 64x64 mossy slime cavern floor")
    built["terrain/slime/slime_floor_01.png"] = slime_floor

    slimed_wall = _build_stylized_wall_64((78, 96, 72), (56, 72, 54), (30, 42, 32), style="slime")
    save_asset_png(slimed_wall, "terrain/slimed_walls/slimed_wall_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="64x64 dripping emerald-slimed dungeon wall")
    built["terrain/slimed_walls/slimed_wall_01.png"] = slimed_wall

    for idx in range(4):
        rel = f"terrain/crystal_floor{idx + 1}.png"
        cfl = _build_crystal_floor_64(idx)
        save_asset_png(cfl, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"Calm 64x64 deep midnight-indigo slate floor #{idx + 1} for Scintillating Caves")
        built[rel] = cfl

    for idx in range(6):
        rel = f"terrain/crystal_alpha{idx + 1}.png"
        csp = _build_clean_crystal_wall_64(idx)
        save_asset_png(csp, rel, category="terrain", origin="original_e21_1to1",
                       modifications=f"64x64 sleek smooth-faceted quartz crystal spire #{idx + 1} for Scintillating Caves")
        built[rel] = csp

    # Dark gloom grass (Heart of the Gloom / Old Forest)
    dark_grass = Image.new("RGBA", (64, 64), (36, 52, 42, 255))
    dgpx = dark_grass.load()
    for y in range(64):
        for x in range(64):
            v = math.sin(x * 0.23 + y * 0.17) * 0.08 + math.cos(x * 0.41 - y * 0.31) * 0.05
            m = 0.96 + v
            dgpx[x, y] = (clamp_u8(38 * m), clamp_u8(54 * m), clamp_u8(44 * m), 255)
    for tx, ty in [(12, 14), (44, 18), (28, 36), (52, 48), (16, 52)]:
        dgpx[tx, ty] = (54, 78, 58, 255)
        dgpx[tx + 1, ty - 1] = (48, 70, 52, 255)
    save_asset_png(dark_grass, "terrain/grass/dark_grass_main_01.png", category="terrain", origin="original_e21_1to1",
                   modifications="Calm 64x64 twilight forest grass for Heart of the Gloom & Old Forest")
    built["terrain/grass/dark_grass_main_01.png"] = dark_grass

    # ── 2. Dungeon Doors, Ladders, Props & Tree Houses ───────────────────────
    for rel, im, notes in [
        ("terrain/sealed_door.png", _build_sealed_door_64(False), "64x64 iron-bound runic sealed vault door"),
        ("terrain/sealed_door_cracked.png", _build_sealed_door_64(True), "64x64 cracked glowing runic sealed vault door"),
        ("terrain/ladder_down.png", _build_ladder_64(True, False), "64x64 wooden dungeon ladder descending"),
        ("terrain/ladder_up.png", _build_ladder_64(False, False), "64x64 wooden dungeon ladder ascending"),
        ("terrain/crystal_ladder_down.png", _build_ladder_64(True, True), "64x64 crystalline cavern ladder descending"),
        ("terrain/crystal_ladder_up.png", _build_ladder_64(False, True), "64x64 crystalline cavern ladder ascending"),
        ("terrain/signpost.png", _build_signpost_64(), "64x64 wooden road signpost"),
        ("terrain/wooden_barricade/wooden_barricade_01.png", _build_barricade_64(), "64x64 spiked wooden palisade barricade"),
        ("terrain/statues/angolwen_fountain.png", _build_fountain_or_statue_64(True), "64x64 Angolwen marble arcane fountain"),
        ("terrain/statues/statue_01.png", _build_fountain_or_statue_64(False), "64x64 weathered stone guardian statue"),
        ("terrain/farportal-base.png", _build_farportal_64(), "64x64 golden-cyan Sher'Tul farportal ring"),
        ("terrain/cracks/ground_9_01.png", _build_cracks_64(), "64x64 jagged ground fissure overlay"),
        ("terrain/coffin_opened_01_64.png", _build_coffin_opened_64(), "64x64 opened wooden dungeon coffin"),
    ]:
        save_asset_png(im, rel, category="terrain", origin="original_e21_1to1", modifications=notes)
        built[rel] = im

    # Pinned Wesnoth Scenery / Items Props (Altar, Closed Coffin; Elven Tree Houses built cleanly above!)
    for rel, wrel, strip_hex, notes in [
        ("terrain/altar.png", "wesnoth_biomes/data/core/images/items/altar-evil.png", False, "64x64 crisp stone ritual altar from pinned Wesnoth"),
        ("terrain/coffin_unopened_01_64.png", "wesnoth_biomes/data/core/images/items/coffin-closed.png", False, "64x64 closed dungeon coffin from pinned Wesnoth"),
    ]:
        raw = Image.open(vendor_root / wrel).convert("RGBA")
        if strip_hex:
            raw = _strip_hex_base_ground(raw, strip_green=True, strip_tan=True)
        placed = place_unit_w2(raw, canvas_size=(64, 64), max_w=58, max_h=58, shadow_rx=20)
        save_asset_png(placed, rel, category="terrain", origin="wesnoth", sources=[vendor_root / wrel], modifications=notes)
        built[rel] = placed

    # ── 3. Core Zone Unique Bosses & Missing Monster Archetypes (12 PNGs) ────
    # Norgos the Guardian & Norgos the Frozen (distinct large armored/frost bear boss!)
    yeti_src = "wesnoth_biomes/data/core/images/units/monsters/yeti.png"
    yeti_raw = Image.open(vendor_root / yeti_src).convert("RGBA")
    norgos_guard = place_unit_w2(
        _tint_sprite_rgb(yeti_raw, (0.76, 0.56, 0.36), (12, 6, 0)),
        canvas_size=(64, 64), max_w=60, max_h=60, shadow_rx=22,
    )
    save_asset_png(norgos_guard, "npc/animal_bear_norgos_the_guardian.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / yeti_src], modifications="64x64 towering russet-brown guardian bear boss Norgos (W2 lossless)")
    built["npc/animal_bear_norgos_the_guardian.png"] = norgos_guard

    norgos_frozen = place_unit_w2(
        _tint_sprite_rgb(yeti_raw, (0.68, 0.90, 1.18), (4, 14, 24)),
        canvas_size=(64, 64), max_w=60, max_h=60, shadow_rx=22,
    )
    save_asset_png(norgos_frozen, "npc/animal_bear_norgos_the_frozen.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / yeti_src], modifications="64x64 frost-corrupted crystalline bear boss Norgos the Frozen (W2 lossless)")
    built["npc/animal_bear_norgos_the_frozen.png"] = norgos_frozen

    # All 6 Plant Monsters: Honey Tree, Giant Venus Flytrap, Rimebark, redesigned Poison Ivy, & Native 64x128 Treants!
    for rel, pim, notes in [
        ("npc/immovable_plants_honey_tree.png",        _build_honey_tree_64(),          "64x64 gnarled Honey Tree with dripping golden beehive & bees"),
        ("npc/immovable_plants_giant_venus_flytrap.png", _build_venus_flytrap_64(),     "64x64 carnivorous Giant Venus Flytrap with gaping toothed jaws"),
        ("npc/immovable_plants_rimebark.png",          _build_rimebark_64(),            "64x64 frost-encased glacial Rimebark with hanging icicles"),
        ("npc/immovable_plants_poison_ivy.png",        _build_organic_poison_ivy_64(),  "64x64 natural creeping three-lobed Poison Ivy & venom drops"),
    ]:
        save_asset_png(pim, rel, category="npc", origin="original_e21_1to1", modifications=notes)
        built[rel] = pim

    # Native 64x128 Treant (matches plant.lua display_h=2!) + Towering Snaproot & Wrathroot (zero neon-pink!)
    wose_base_src = "wesnoth/data/core/images/units/woses/wose.png"
    wose_base_raw = _scrub_wose_pink_to_autumn_moss(Image.open(vendor_root / wose_base_src).convert("RGBA"), crimson_boss=False)
    treant_tall = place_unit_w2(
        wose_base_raw,
        canvas_size=(64, 128), max_w=60, max_h=104, shadow_rx=21, allow_upscale=True,
    )
    save_asset_png(treant_tall, "npc/immovable_plants_treant.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / wose_base_src], modifications="64x128 native-aspect forest Treant matching plant.lua display_h=2 (W2 lossless)")
    built["npc/immovable_plants_treant.png"] = treant_tall

    wose_src = "wesnoth/data/core/images/units/woses/wose-elder.png"
    wose_raw = _scrub_wose_pink_to_autumn_moss(Image.open(vendor_root / wose_src).convert("RGBA"), crimson_boss=False)
    snaproot = place_unit_w2(
        _tint_sprite_rgb(wose_raw, (0.94, 1.06, 0.88), (6, 4, 0)),
        canvas_size=(64, 128), max_w=62, max_h=112, shadow_rx=22, allow_upscale=True,
    )
    save_asset_png(snaproot, "npc/giant_treant_snaproot.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / wose_src], modifications="64x128 towering gnarled ancient treant boss Snaproot (pink-scrubbed W2)")
    built["npc/giant_treant_snaproot.png"] = snaproot

    wose_wrath_raw = _scrub_wose_pink_to_autumn_moss(Image.open(vendor_root / wose_src).convert("RGBA"), crimson_boss=True)
    wrathroot = place_unit_w2(
        _tint_sprite_rgb(wose_wrath_raw, (1.12, 0.90, 0.78), (12, 2, 0)),
        canvas_size=(64, 128), max_w=62, max_h=112, shadow_rx=22, allow_upscale=True,
    )
    save_asset_png(wrathroot, "npc/giant_treant_wrathroot.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / wose_src], modifications="64x128 towering crimson-autumn Wrathroot treant boss (pink-scrubbed W2)")
    built["npc/giant_treant_wrathroot.png"] = wrathroot

    # P1-07: High-impact combat status, traps, iconic bosses & birds (ZERO bandit fallbacks!)
    yeti_dep = [vendor_root / "wesnoth_biomes/data/core/images/units/monsters/yeti.png"]
    wyv_dep = [vendor_root / "wesnoth_biomes/data/core/images/units/monsters/wyvern/wild-wyvern.png"]
    for rel, sim_n, orig, srcs, notes in [
        ("npc/iceblock.png",                       _build_iceblock_64(),                               "original_e21_1to1", (),       "64x64 translucent faceted glacial Iceblock for Frozen status & Ice Wall"),
        ("npc/trap_bladestorm_swish_01.png",       _build_bladestorm_swish_64(1),                      "original_e21_1to1", (),       "64x64 whirling silver steel Bladestorm Trap swish frame 1"),
        ("npc/trap_bladestorm_swish_02.png",       _build_bladestorm_swish_64(2),                      "original_e21_1to1", (),       "64x64 whirling silver steel Bladestorm Trap swish frame 2"),
        ("npc/atamathon.png",                      _build_atamathon_golem(vendor_root, broken=False),  "wesnoth",           yeti_dep, "64x128 towering golden-ruby marble colossus Atamathon (W2)"),
        ("npc/atamathon_broken.png",               _build_atamathon_golem(vendor_root, broken=True),   "wesnoth",           yeti_dep, "64x64 shattered golden-ruby Atamathon golem remains (W2)"),
        ("npc/animal_bird_phoenix.png",            _build_bird_64(vendor_root, phoenix=True),          "original_e21_1to1", (),       "64x64 blazing golden-crimson feathered Phoenix (1:1 original raptor)"),
        ("npc/birds_eagle01.png",                  _build_bird_64(vendor_root, phoenix=False),         "original_e21_1to1", (),       "64x64 soaring feathered mountain eagle (1:1 original raptor, used by eagle.lua)"),
        ("npc/birds_eagle_shadow_01.png",          _build_bird_64(vendor_root, shadow_only=True),      "original_e21_1to1", (),       "64x64 translucent eagle flight shadow (never dread ghost!)"),
        ("npc/arcane_eye.png",                     _build_combat_special_64("arcane_eye"),             "original_e21_1to1", (),       "64x64 floating glowing Arcane Eye"),
        ("npc/bone_grab_pin.png",                  _build_combat_special_64("bone_grab_pin"),          "original_e21_1to1", (),       "64x64 skeletal pinning hand for Bone Grab"),
        ("npc/stone_shader.png",                   _build_combat_special_64("stone_shader"),           "original_e21_1to1", (),       "64x64 craggy stone encasement shell"),
        ("npc/dream_seed.png",                     _build_combat_special_64("dream_seed"),             "original_e21_1to1", (),       "64x64 luminous swirling Dream Seed orb"),
        ("npc/seed_of_dreams.png",                 _build_combat_special_64("dream_seed"),             "original_e21_1to1", (),       "64x64 luminous swirling Seed of Dreams orb"),
        ("npc/lure.png",                           _build_combat_special_64("lure"),                   "original_e21_1to1", (),       "64x64 wooden straw combat decoy Lure"),
        ("npc/unknown_unknown_the_eidolon.png",    _build_combat_special_64("eidolon"),                "original_e21_1to1", (),       "64x64 ethereal hooded starlight The Eidolon"),
        ("npc/spellblaze_simulacrum.png",          _build_combat_special_64("simulacrum"),             "original_e21_1to1", (),       "64x64 crimson-violet hooded Spellblaze Simulacrum"),
    ]:
        save_asset_png(sim_n, rel, category="npc", origin=orig, sources=srcs, modifications=notes)
        built[rel] = sim_n

    # Dedicated Giant Crystal Rat + Cute Little Bunny
    crat = _build_crystal_rat_64(vendor_root)
    save_asset_png(crat, "npc/vermin_rodent_giant_crystal_rat.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / "wesnoth_biomes/data/core/images/units/monsters/giant-rat.png"],
                   modifications="64x64 Giant Crystal Rat with shimmering rose-quartz crystal spines (NOT a crystal!)")
    built["npc/vermin_rodent_giant_crystal_rat.png"] = crat

    bunny = _build_cute_bunny_64()
    save_asset_png(bunny, "npc/vermin_rodent_cute_little_bunny.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 Cute Little White Bunny (1:1 original pixel art)")
    built["npc/vermin_rodent_cute_little_bunny.png"] = bunny

    # All 6 Colored Crystal Monsters (crystal_{red,blue,black,darkred,violet,npc}.png)
    crystal_specs = {
        "npc/crystal_red.png":     (((112, 22, 26), (192, 42, 46),  (242, 92, 86),  (255, 206, 202)), (255, 168, 164)),
        "npc/crystal_darkred.png": (((78, 12, 20),  (136, 22, 34),  (194, 48, 56),  (246, 154, 158)), (236, 118, 126)),
        "npc/crystal_blue.png":    (((22, 54, 118), (44, 112, 208), (98, 178, 248), (218, 244, 255)), (172, 232, 255)),
        "npc/crystal_black.png":   (((18, 20, 30),  (44, 48, 64),   (86, 92, 116),  (178, 186, 214)), (168, 176, 208)),
        "npc/crystal_violet.png":  (((68, 24, 108), (132, 52, 194), (188, 108, 244),(242, 212, 255)), (226, 178, 255)),
        "npc/crystal_npc.png":     (((48, 92, 106), (92, 168, 186), (156, 224, 238),(236, 252, 255)), (214, 248, 255)),
    }
    for rel, (ramp, glow) in crystal_specs.items():
        cim = _build_crystal_monster_64(ramp, glow)
        save_asset_png(cim, rel, category="npc", origin="original_e21_1to1",
                       modifications=f"64x64 faceted crystal monster ({rel})")
        built[rel] = cim

    # Aquatic & Minor Demons + Undead/Beast/Aquatic/Ogre Bandit-Fallback Elimination Suite!
    for rel, var, desc in [
        ("npc/aquatic_demon_water_imp.png", "water",      "winged teal-azure aquatic Water Imp demon"),
        ("npc/demon_minor_fire_imp.png",    "fire",       "winged crimson-ember Fire Imp demon"),
        ("npc/demon_minor_quasit.png",      "quasit",     "horned toxic-emerald Quasit minor demon"),
        ("npc/demon_minor_wretchling.png",  "wretchling", "crouching acid-green Wretchling minor demon"),
    ]:
        dimp = _build_demon_imp_64(var)
        save_asset_png(dimp, rel, category="npc", origin="original_e21_1to1",
                       modifications=f"64x64 {desc} (1:1 original pixel art)")
        built[rel] = dimp

    jinn_src = "wesnoth_void/data/core/images/units/monsters/jinn/jinn.png"
    walrog = place_unit_w2(
        _tint_sprite_rgb(Image.open(vendor_root / jinn_src).convert("RGBA"), (0.72, 1.08, 1.24), (0, 10, 22)),
        canvas_size=(64, 64), max_w=60, max_h=60, shadow_rx=20,
    )
    save_asset_png(walrog, "npc/aquatic_demon_walrog.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / jinn_src], modifications="64x64 abyssal aquatic sea-demon boss Walrog (W2)")
    built["npc/aquatic_demon_walrog.png"] = walrog

    fskull = _build_flying_skull_64()
    save_asset_png(fskull, "npc/undead_skull_flying_skull.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 flame-wreathed floating Flying Skull")
    built["npc/undead_skull_flying_skull.png"] = fskull

    mummy = _build_mummy_64()
    save_asset_png(mummy, "npc/undead_mummy_rotting_mummy.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 ancient linen-wrapped Rotting Mummy")
    built["npc/undead_mummy_rotting_mummy.png"] = mummy

    ogre_std_src = "wesnoth_biomes/data/core/images/units/ogres/ogre.png"
    ogre_mauler = place_unit_w2(
        recolor_wesnoth_tc(Image.open(vendor_root / ogre_std_src).convert("RGBA"), TC_FROST_STEEL),
        canvas_size=(64, 64), max_w=60, max_h=60, shadow_rx=20,
    )
    save_asset_png(ogre_mauler, "npc/giant_ogre_ogre_mauler.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / ogre_std_src], modifications="64x64 hulking Ogre Mauler (replaces bandit fallback for all ogres)")
    built["npc/giant_ogre_ogre_mauler.png"] = ogre_mauler

    stoat_src = "wesnoth/data/core/images/units/monsters/stoat/stoat.png"
    stoat_raw = Image.open(vendor_root / stoat_src).convert("RGBA")
    for rel, mult, add, desc in [
        ("npc/animal_feline_panther.png",  (0.38, 0.38, 0.48), (4, 4, 10),   "sleek obsidian-shadow Panther"),
        ("npc/animal_feline_tiger.png",    (1.22, 0.84, 0.42), (18, 6, 0),   "amber-striped great Tiger"),
        ("npc/animal_feline_snow_cat.png", (1.16, 1.22, 1.32), (38, 42, 48), "pale frosted Snow Cat"),
    ]:
        fel = place_unit_w2(_tint_sprite_rgb(stoat_raw, mult, add), canvas_size=(64, 64), max_w=56, max_h=54, shadow_rx=18)
        save_asset_png(fel, rel, category="npc", origin="wesnoth", sources=[vendor_root / stoat_src],
                       modifications=f"64x64 {desc} (replaces bandit fallback)")
        built[rel] = fel

    for rel, wrel, desc in [
        ("npc/aquatic_critter_squid.png",         "wesnoth_void/data/core/images/units/monsters/cuttlefish.png",          "aquatic Squid / Ink Squid"),
        ("npc/aquatic_critter_giant_eel.png",     "wesnoth_void/data/core/images/units/monsters/deep-tentacle.png",       "aquatic Giant Eel / Electric Eel"),
        ("npc/aquatic_critter_dragon_turtle.png", "wesnoth_biomes/data/core/images/units/monsters/icemonax/great-icemonax.png", "armored aquatic Dragon Turtle"),
    ]:
        aq = place_unit_w2(Image.open(vendor_root / wrel).convert("RGBA"), canvas_size=(64, 64), max_w=58, max_h=58, shadow_rx=19)
        save_asset_png(aq, rel, category="npc", origin="wesnoth", sources=[vendor_root / wrel],
                       modifications=f"64x64 {desc} (replaces bandit fallback)")
        built[rel] = aq

    # Sandworm & Sandworm Queen (native crisp 64x64 segmented worms!)
    sw = _build_sandworm_64(queen=False)
    save_asset_png(sw, "npc/vermin_sandworm_sandworm.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 coiled ochre-gold segmented Sandworm (1:1 original pixel art)")
    built["npc/vermin_sandworm_sandworm.png"] = sw

    swq = _build_sandworm_64(queen=True)
    save_asset_png(swq, "npc/vermin_sandworm_sandworm_queen.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 crowned royal Sandworm Queen boss (1:1 original pixel art)")
    built["npc/vermin_sandworm_sandworm_queen.png"] = swq

    # Golden Crystal & Spellblaze Crystal (native crisp 64x64 faceted crystal monsters!)
    gc = _build_crystal_monster_64(
        ((106, 74, 24), (176, 132, 42), (232, 192, 76), (255, 244, 164)),
        (255, 242, 168),
    )
    save_asset_png(gc, "npc/immovable_crystal_golden_crystal.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 faceted radiant Golden Crystal for Scintillating Caves")
    built["npc/immovable_crystal_golden_crystal.png"] = gc

    sc = _build_crystal_monster_64(
        ((82, 24, 68), (154, 42, 108), (224, 82, 146), (255, 192, 224)),
        (255, 152, 206),
    )
    save_asset_png(sc, "npc/spellblaze_crystal.png", category="npc", origin="original_e21_1to1",
                   modifications="64x64 faceted crimson-violet Spellblaze Crystal boss")
    built["npc/spellblaze_crystal.png"] = sc

    # Corrupted Sand Wyrm & Varsha the Writhing (64x128 dragon bosses!)
    drake_src = "wesnoth_biomes/data/core/images/units/monsters/fire-dragon.png"
    drake_raw = Image.open(vendor_root / drake_src).convert("RGBA")
    sand_wyrm = place_unit_w2(
        _tint_sprite_rgb(drake_raw, (1.06, 0.94, 0.56), (16, 12, 0)),
        canvas_size=(64, 64), max_w=60, max_h=60, shadow_rx=22,
    )
    save_asset_png(sand_wyrm, "npc/dragon_sand_corrupted_sand_wyrm.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / drake_src], modifications="64x64 ochre-gold Corrupted Sand Wyrm (W2 lossless)")
    built["npc/dragon_sand_corrupted_sand_wyrm.png"] = sand_wyrm

    varsha = place_unit_w2(
        _tint_sprite_rgb(drake_raw, (1.16, 0.72, 0.64), (18, 0, 4)),
        canvas_size=(64, 128), max_w=62, max_h=112, shadow_rx=23, allow_upscale=True,
    )
    save_asset_png(varsha, "npc/dragon_fire_varsha_the_writhing.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / drake_src], modifications="64x128 crimson-ember dragon boss Varsha the Writhing (W2 lossless)")
    built["npc/dragon_fire_varsha_the_writhing.png"] = varsha

    # Pale Skeletal Drake
    wyv_src = "wesnoth_biomes/data/core/images/units/monsters/wyvern/wild-wyvern.png"
    wyv_raw = Image.open(vendor_root / wyv_src).convert("RGBA")
    pale_drake = place_unit_w2(
        _tint_sprite_rgb(wyv_raw, (1.08, 1.06, 0.98), (38, 36, 32)),
        canvas_size=(64, 64), max_w=60, max_h=60, shadow_rx=20,
    )
    save_asset_png(pale_drake, "npc/undead_skeleton_pale_drake.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / wyv_src], modifications="64x64 bleached bone-ivory Pale Drake (W2 lossless)")
    built["npc/undead_skeleton_pale_drake.png"] = pale_drake

    # Minotaur of the Labyrinth (64x128 towering crimson-armored horned boss!)
    ogre_src = "wesnoth_biomes/data/core/images/units/ogres/ogre.png"
    ogre_raw = recolor_wesnoth_tc(Image.open(vendor_root / ogre_src).convert("RGBA"), TC_BOSS_CRIMSON)
    mino_boss = place_unit_w2(
        _tint_sprite_rgb(ogre_raw, (1.06, 0.86, 0.74), (10, 0, 0)),
        canvas_size=(64, 128), max_w=62, max_h=108, shadow_rx=22, allow_upscale=True,
    )
    save_asset_png(mino_boss, "npc/giant_minotaur_minotaur_of_the_labyrinth.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / ogre_src], modifications="64x128 crimson-clad Labyrinth Minotaur boss (W2 lossless)")
    built["npc/giant_minotaur_minotaur_of_the_labyrinth.png"] = mino_boss

    # Linaniil, Supreme Archmage of Angolwen
    arch_src = "wesnoth_biomes/data/core/images/units/human-magi/great-mage.png"
    arch_raw = recolor_wesnoth_tc(Image.open(vendor_root / arch_src).convert("RGBA"), TC_FROST_STEEL)
    linaniil = place_unit_w2(
        arch_raw, canvas_size=(64, 64), max_w=58, max_h=60, shadow_rx=18,
    )
    save_asset_png(linaniil, "npc/humanoid_human_linaniil_supreme_archmage.png", category="npc", origin="wesnoth",
                   sources=[vendor_root / arch_src], modifications="64x64 royal-sapphire Linaniil Supreme Archmage (W2 lossless)")
    built["npc/humanoid_human_linaniil_supreme_archmage.png"] = linaniil

    return built
