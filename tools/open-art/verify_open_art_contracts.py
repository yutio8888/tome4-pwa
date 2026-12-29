#!/usr/bin/env python3
"""
ToME Open Art Pack — Automated 5-Gate Engine Contract Verifier
==============================================================
Verifies that what ToME4 ACTUALLY requests at runtime resolves cleanly inside
game/modules/tome/data/gfx/open_art/ with zero broken contracts:

  Gate 1: Alias targets exist and approved base art resolves directly to the approved pixels
  Gate 2: Tree & Overlay Transparency + Height/Aspect Contract across ALL
          makeNewTrees(), makeTrees(), and wilderness WM_* definitions
  Gate 3: Semantic Cross-Species Hijack & High-Impact Combat Fallback Regression Guard
  Gate 4: Zero Raw Wesnoth 19-Color TC Magenta across ALL live PNGs (2,450+ files)
  Gate 5: Particle Runtime Resolution Check for all shockbolt/ refs in particles/*.lua
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from PIL import Image
import mod_base_items
import mod_monsters
from mod_fixed_artifacts import APPROVED_ARTIFACTS, APPROVED_DIR
from mod_upright_objects import ARTIFACT_ALIASES, COMPATIBILITY_FILES

REPO_ROOT = Path(__file__).resolve().parents[2]
PACK_ROOT = REPO_ROOT / "game/modules/tome/data/gfx/open_art"
TOME_DATA = REPO_ROOT / "game/modules/tome/data"

WESNOTH_TC_MAGENTA_HEX = [
    "F49AC1", "3F0016", "55002A", "690039", "7B0045", "8C0051", "9E005D",
    "B10069", "C30074", "D6007F", "EC008C", "EE3D96", "EF5BA1", "F172AC",
    "F287B6", "F6ADCD", "F8C1D9", "FAD5E5", "FDE9F1",
]
WESNOTH_TC_MAGENTA = {
    (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))
    for h in WESNOTH_TC_MAGENTA_HEX
}


def lua_pat_to_py(pat: str) -> str:
    """Translate Lua pattern escapes used in aliases.lua (%-, %.) to Python regex."""
    out = []
    i = 0
    while i < len(pat):
        if pat[i] == "%" and i + 1 < len(pat):
            nxt = pat[i + 1]
            if nxt in ("-", ".", "(", ")", "+", "*", "?", "[", "]", "^", "$", "%"):
                out.append("\\" + nxt)
            else:
                out.append(nxt)
            i += 2
        else:
            out.append(pat[i])
            i += 1
    return "".join(out)


def load_aliases() -> Tuple[Dict[str, str], List[Tuple[str, str]], Dict[str, str]]:
    txt = (PACK_ROOT / "aliases.lua").read_text(encoding="utf-8")
    def entries(name):
        block = re.search(rf"\b{name}\s*=\s*\{{(.*?)\}}", txt, re.S)
        return dict(re.findall(r'\["([^"]+)"\]\s*=\s*"([^"]+)"', block.group(1))) if block else {}
    patterns = re.findall(r'\{\s*"([^"]+)",\s*"([^"]+)"\s*\}', txt)
    return entries("exact"), patterns, entries("particles")


def resolve(rel: str, exact: Dict[str, str], patterns: List[Tuple[str, str]]) -> Tuple[str, Optional[str]]:
    if (PACK_ROOT / rel).is_file():
        return ("DIRECT", rel)
    if rel in exact:
        return ("EXACT", exact[rel])
    for pat, tgt in patterns:
        if re.search(lua_pat_to_py(pat), rel):
            return (f"PAT({pat})", tgt)
    return ("MISS", None)


def img_info(rel: str) -> Tuple[int, int, int, int]:
    """Return (width, height, transparent_px_count, visible_px_count)."""
    with Image.open(PACK_ROOT / rel) as im:
        rgba = im.convert("RGBA")
        w, h = rgba.size
        a_hist = rgba.getchannel("A").histogram()
        trans = sum(a_hist[:250])
        visible = sum(a_hist[20:])
        return w, h, trans, visible


def gate1_alias_targets(exact: Dict[str, str], patterns: List[Tuple[str, str]]) -> List[str]:
    errs: List[str] = []
    for k, v in exact.items():
        if not (PACK_ROOT / v).is_file():
            errs.append(f"[Gate1] Dangling exact alias: {k} -> {v}")
    for pat, v in patterns:
        if not (PACK_ROOT / v).is_file():
            errs.append(f"[Gate1] Dangling pattern alias: {pat} -> {v}")
    sources = {f"object/artifact/{name}": APPROVED_DIR / name for name in APPROVED_ARTIFACTS}
    for rel, target in ARTIFACT_ALIASES.items():
        if target not in sources or exact.get(rel) != target or (PACK_ROOT / rel).exists():
            errs.append(f"[Gate1] Incorrect or shadowed artifact alias: {rel}")
    sources.update(COMPATIBILITY_FILES)
    sources.update(mod_base_items.APPROVED)
    # Each recipe lists an icon, while the matching inventory entity lists an image.
    # Both views must use the same distinct art, never the fallback reagent bag.
    objects = TOME_DATA / "general/objects"
    recipes = (TOME_DATA / "ingredients.lua").read_text(encoding="utf-8")
    entities = (objects / "elixir-ingredients.lua").read_text(encoding="utf-8")
    icons = re.findall(r'\bicon\s*=\s*"(object/[\w-]+\.png)"', recipes)
    images = re.findall(r'\bimage\s*=\s*"(object/[\w-]+\.png)"', entities)
    if not icons or len(icons) != len(set(icons)) or sorted(icons) != sorted(images):
        errs.append("[Gate1] Alchemy recipe icons and ingredient sprites must be unique and match")
    for rel in sorted(set(icons + images) - mod_base_items.APPROVED.keys()):
        errs.append(f"[Gate1] Missing dedicated ingredient sprite: {rel}")
    rewards = (objects / "brotherhood-artifacts.lua").read_text(encoding="utf-8")
    elixirs = re.findall(r'\bimage\s*=\s*"(object/elixir_of_[\w-]+\.png)"', rewards)
    if not elixirs or len(elixirs) != len(set(elixirs)):
        errs.append("[Gate1] Brotherhood elixirs need distinct images")
    for rel in sorted(set(elixirs) - mod_base_items.APPROVED.keys()):
        errs.append(f"[Gate1] Missing dedicated elixir sprite: {rel}")
    installed = {f"object/{path.name}" for path in (PACK_ROOT / "object").glob("*.png")}
    for rel in sorted(installed - mod_base_items.APPROVED.keys()):
        errs.append(f"[Gate1] Base sprite outside the approved atlas: {rel}")
    try:
        items = mod_base_items.load_items()
        for index in range(1, 5):
            closed, opened, lidless = [
                items[f"chest{state}{index}"].getchannel("A").getbbox()
                for state in ("", "open", "nolid")
            ]
            if len({box[3] for box in (closed, opened, lidless)}) != 1 or not opened[1] < closed[1] < lidless[1]:
                errs.append(f"[Gate1] Inconsistent chest states for chest{index}")
    except (OSError, RuntimeError, KeyError) as exc:
        errs.append(f"[Gate1] Invalid approved base item: {exc}")
    for rel, source in sources.items():
        if rel in exact:
            errs.append(f"[Gate1] Stale alias for approved item: {rel} -> {exact[rel]}")
        if not (PACK_ROOT / rel).is_file() or not source.is_file():
            errs.append(f"[Gate1] Missing approved or live file: {rel}")
            continue
        with Image.open(source) as approved, Image.open(PACK_ROOT / rel) as live:
            if (live.mode != approved.mode or live.size != approved.size
                    or live.tobytes() != approved.tobytes()):
                errs.append(f"[Gate1] Live pixels differ from approved item: {rel}")
    return errs


def gate2_trees_and_overlays(exact: Dict[str, str], patterns: List[Tuple[str, str]]) -> List[str]:
    errs: List[str] = []

    # 2A. Active makeNewTrees() specs: (zone_label, basedir, treeid, tall_flag, parts_list)
    make_new_trees_specs = [
        # mountain.lua (Norgos' Lair!)
        ("mountain/norgos", "terrain/trees/", "small_elm", 0, ["shadow", "trunk", "foliage_winter"]),
        ("mountain/norgos", "terrain/trees/", "elm", -1, ["shadow", "trunk", "foliage_winter"]),
        ("mountain/norgos", "terrain/trees/", "pine", -1, ["shadow", "trunk", "foliage_winter_01"]),
        ("mountain/norgos", "terrain/trees/", "small_narrow_pine", 0, ["shadow", "trunk", "foliage_winter_01"]),
        ("mountain/norgos", "terrain/trees/", "small_wider_pine", 0, ["shadow", "trunk", "foliage_winter_01"]),
        ("mountain/norgos", "terrain/trees/", "cypress", -1, ["shadow", "trunk", "foliage_winter_01"]),
        ("mountain/norgos", "terrain/trees/", "small_cypress", -1, ["shadow", "trunk", "foliage_winter_01"]),
        ("mountain/norgos", "terrain/trees/", "tiny_cypress", 0, ["shadow", "trunk", "foliage_winter_01"]),
        ("mountain/norgos", "terrain/trees/", "oak", -1, ["shadow", "trunk_01", "foliage_winter_01"]),
        # forest.lua (Trollmire / Old Forest)
        ("forest", "terrain/trees/", "small_elm", 0, ["shadow", "trunk", "foliage_summer"]),
        ("forest", "terrain/trees/", "elm", -1, ["shadow", "trunk", "foliage_summer"]),
        ("forest", "terrain/trees/", "light_pine", -1, ["shadow", "trunk", "foliage_01"]),
        ("forest", "terrain/trees/", "light_small_wider_pine", 0, ["shadow", "trunk", "foliage_01"]),
        ("forest", "terrain/trees/", "light_small_narrow_pine", 0, ["shadow", "trunk", "foliage_01"]),
        ("forest", "terrain/trees/", "cypress", -1, ["shadow", "trunk", "foliage_01"]),
        ("forest", "terrain/trees/", "small_cypress", -1, ["shadow", "trunk", "foliage_01"]),
        ("forest", "terrain/trees/", "tiny_cypress", 0, ["shadow", "trunk", "foliage_01"]),
        ("forest", "terrain/trees/", "oak", -1, ["shadow", "trunk_01", "foliage_summer_01"]),
        ("forest", "terrain/trees/", "small_oak", 0, ["shadow", "trunk_01", "foliage_summer_01"]),
        # snowy_forest & autumn_forest & elven_forest
        ("snowy_forest", "terrain/trees/", "small_elm", 0, ["shadow", "trunk", "foliage_winter"]),
        ("autumn_forest", "terrain/trees/", "small_elm", 0, ["shadow", "trunk", "foliage_autumn"]),
        ("autumn_forest", "terrain/trees/", "elm", -1, ["shadow", "trunk", "foliage_autumn"]),
        ("elven_forest", "terrain/trees/", "elventree", -1, ["shadow", "trunk", "foliage_summer"]),
        ("elven_forest", "terrain/trees/", "elventree_03", -1, ["shadow", "trunk", "foliage_summer"]),
        ("elven_forest", "terrain/trees/", "fat_elventree", -1, ["shadow", "trunk", "foliage_summer_01"]),
        ("elven_forest", "terrain/trees/", "elventree", -1, ["shadow", "trunk", "foliage_winter"]),
        ("elven_forest", "terrain/trees/", "fat_elventree", -1, ["shadow", "trunk", "foliage_autumn_01"]),
        # burntland.lua (P1-02: including trunk-only small_burned_tree_01!)
        ("burntland", "terrain/trees/", "burned_tree_01", -1, ["shadow", "trunk", "foliage"]),
        ("burntland", "terrain/trees/", "burned_tree_02", -1, ["shadow", "trunk", "foliage_ash_01"]),
        ("burntland", "terrain/trees/", "small_burned_tree_01", 0, ["shadow", "trunk"]),
        ("burntland", "terrain/trees/", "small_burned_tree_01", 0, ["shadow", "trunk_ash_01"]),
        ("burntland", "terrain/trees/", "small_burned_tree_02", 0, ["shadow", "trunk", "foliage"]),
        ("burntland", "terrain/trees/", "small_burned_tree_03", 0, ["shadow", "trunk", "foliage_ash_02"]),
        # underground_{dreamy,gloomy,slimy}.lua (P1-03)
        ("ug_dreamy", "terrain/mushrooms/", "small_dreamy_mushroom_01", 0, ["trunk", "head_01"]),
        ("ug_dreamy", "terrain/mushrooms/", "dreamy_mushroom_01", -1, ["trunk", "head_01"]),
        ("ug_gloomy", "terrain/mushrooms/", "small_gloomy_mushroom_01", 0, ["trunk", "head_01"]),
        ("ug_gloomy", "terrain/mushrooms/", "gloomy_mushroom_01", -1, ["trunk", "head_01"]),
        ("ug_slimy", "terrain/mushrooms/", "small_slimy_mushroom_01", 0, ["trunk", "head_01"]),
        ("ug_slimy", "terrain/mushrooms/", "slimy_mushroom_01", -1, ["trunk", "head_01"]),
    ]

    for label, bdir, tid, tall, parts in make_new_trees_specs:
        visible_targets = []
        for idx, p in enumerate(parts):
            req = f"{bdir}{tid}_{p}.png"
            how, tgt = resolve(req, exact, patterns)
            if not tgt:
                errs.append(f"[Gate2/{label}] Unmapped tree part: {req}")
                continue
            if tgt != "invis.png":
                visible_targets.append((idx == len(parts) - 1, req, tgt, how))
        if not visible_targets:
            errs.append(f"[Gate2/{label}] COMPLETELY INVISIBLE blocking tree: {bdir}{tid} ({parts})")
            continue
        for is_last, req, tgt, how in visible_targets:
            w, h, trans, vis = img_info(tgt)
            total = w * h
            if trans < total * 0.05:
                errs.append(f"[Gate2/{label}] OPAQUE overlay tree ({trans}/{total} trans): {req} -> {tgt} ({how})")
            if vis < total * 0.03:
                errs.append(f"[Gate2/{label}] EMPTY overlay tree ({vis}/{total} vis): {req} -> {tgt} ({how})")
            exp_h = 128 if (is_last and tall == -1) else 64
            if w != 64 or h != exp_h:
                errs.append(f"[Gate2/{label}] SIZE MISMATCH: {req} expects 64x{exp_h} (tall={tall}) got {tgt} ({w}x{h}) via {how}")
            if label == "burntland" and "burnt" not in tgt:
                errs.append(f"[Gate2/burntland] Burnt tree resolved to non-burnt sprite: {req} -> {tgt}")

    # 2B. Numbered makeTrees() overlays (Point Zero dark snow, Last Hope swamp, Palm, Jungle, tree_alpha1)
    numbered_specs = [
        *[("point_zero", f"terrain/tree_dark_snow{i}.png", 64) for i in range(1, 10)],
        *[("point_zero", f"terrain/tree_dark_snow{i}.png", 128) for i in range(10, 14)],
        *[("graveyard", f"terrain/swamptree{i}.png", 64) for i in range(1, 3)],
        ("graveyard", "terrain/swamptree3.png", 128),
        *[("desert", f"terrain/palmtree_alpha{i}.png", 64) for i in range(1, 5)],
        *[("desert", f"terrain/palmtree_alpha{i}.png", 128) for i in range(5, 9)],
        *[("jungle", f"terrain/jungle/jungle_tree_{i}.png", 64) for i in range(1, 7)],
        *[("jungle", f"terrain/jungle/jungle_tree_{i}.png", 128) for i in range(7, 18)],
        ("legacy_alpha", "terrain/tree_alpha1.png", 64),
    ]
    # 2C. Dynamically extract EVERY active WM_* forest overlay line from wilderness/grids.lua!
    wm_txt = (TOME_DATA / "zones/wilderness/grids.lua").read_text(encoding="utf-8")
    for line in wm_txt.splitlines():
        s = line.strip()
        if s.startswith("--") or "terrain/worldmap/WM_" not in s:
            continue
        m = re.search(r'"(terrain/worldmap/WM_[^"]+)"', s)
        if not m:
            continue
        raw_img = m.group(1).replace("%02d", "01")
        if not raw_img.endswith(".png"):
            raw_img = raw_img + "01.png"
        exp_h = 128 if "display_h=2" in s else 64
        numbered_specs.append(("wilderness_wm", raw_img, exp_h))

    for label, req, exp_h in numbered_specs:
        how, tgt = resolve(req, exact, patterns)
        if not tgt:
            errs.append(f"[Gate2/{label}] Unmapped overlay: {req}")
            continue
        w, h, trans, vis = img_info(tgt)
        total = w * h
        if trans < total * 0.05:
            errs.append(f"[Gate2/{label}] OPAQUE overlay: {req} -> {tgt} ({how})")
        if vis < total * 0.03:
            errs.append(f"[Gate2/{label}] EMPTY overlay: {req} -> {tgt} ({how})")
        if w != 64 or h != exp_h:
            errs.append(f"[Gate2/{label}] SIZE MISMATCH: {req} expects 64x{exp_h}, got {tgt} ({w}x{h}) via {how}")

    return errs


def gate3_semantic_hijacks(exact: Dict[str, str], patterns: List[Tuple[str, str]]) -> List[str]:
    errs: List[str] = []
    # (req, forbidden_substrings, required_any_substrings)
    checks = [
        ("npc/god_eyal_gerlyk__the_creator.png", ["bandit"], ["gerlyk"]),
        ("npc/summoner_ritch.png", ["bandit", "hornet", "swarm"], ["ritch"]),
        ("npc/insect_ritch_ritch_impaler.png", ["demon_minor", "water_imp", "bandit"], ["ritch"]),
        ("npc/horror_eldritch_blade_horror.png", ["hornet", "swarm", "bandit"], ["horror"]),
        ("npc/horror_eldritch_headless_horror.png", ["hornet", "swarm", "bandit"], ["horror"]),
        ("npc/horror_eldritch_dreaming_horror.png", ["hornet", "swarm", "bandit"], ["horror"]),
        ("npc/horror_eldritch_eldritch_eye.png", ["hornet", "swarm", "bandit"], ["horror"]),
        ("npc/horror_eldritch_weirdling_beast.png", ["hornet", "swarm", "bandit"], ["horror"]),
        ("npc/vermin_rodent_giant_crystal_rat.png", ["golden_crystal", "bandit"], ["crystal_rat"]),
        ("npc/aquatic_demon_water_imp.png", ["bandit", "warrior"], ["water_imp"]),
        ("npc/immovable_plants_honey_tree.png", ["poison_ivy", "bandit"], ["honey_tree"]),
        ("npc/immovable_plants_giant_venus_flytrap.png", ["poison_ivy", "bandit"], ["venus_flytrap"]),
        ("npc/immovable_plants_rimebark.png", ["poison_ivy", "bandit"], ["rimebark"]),
        ("npc/birds_eagle_shadow_01.png", ["dread", "bandit", "banshee"], ["eagle_shadow", "invis"]),
        ("npc/immovable_jelly_malevolent_dimensional_jelly.png", ["bandit", "jelly-blue"], ["malevolent_dimensional_jelly"]),
        ("npc/iceblock.png", ["bandit"], ["iceblock"]),
        ("npc/atamathon.png", ["bandit", "alchemist_golem"], ["atamathon"]),
        # The nice_tile layer spells the giant's name differently from its base.
        ("npc/construct_golem_athamathon_the_giant_golem.png", ["bandit", "alchemist_golem"], ["athamathon_the_giant_golem"]),
        ("npc/atamathon_broken.png", ["bandit", "alchemist_golem"], ["atamathon_broken"]),
        ("npc/trap_bladestorm_swish_01.png", ["bandit"], ["bladestorm"]),
        ("npc/animal_bird_phoenix.png", ["bandit"], ["phoenix"]),
        ("npc/arcane_eye.png", ["bandit"], ["arcane_eye"]),
        ("npc/bone_grab_pin.png", ["bandit"], ["bone_grab_pin"]),
        ("npc/lure.png", ["bandit"], ["lure"]),
        ("npc/unknown_unknown_the_eidolon.png", ["bandit"], ["eidolon"]),
    ]
    for req, forbidden, required_any in checks:
        how, tgt = resolve(req, exact, patterns)
        if not tgt or not (PACK_ROOT / tgt).is_file():
            errs.append(f"[Gate3] Missing resolution for {req}: {tgt}")
            continue
        for bad in forbidden:
            if bad in tgt:
                errs.append(f"[Gate3] HIJACK: {req} -> {tgt} (contains forbidden '{bad}') via {how}")
        if not any(ok in tgt for ok in required_any):
            errs.append(f"[Gate3] WRONG TARGET: {req} -> {tgt} (expected one of {required_any}) via {how}")

    # Verify tall_tiles.lua also registers Atamathon's actual nice_tile resolver path + Wrathroot!
    tall_txt = (PACK_ROOT / "tall_tiles.lua").read_text(encoding="utf-8")
    for alias, target in mod_monsters.ALIASES.items():
        if exact.get(alias) != target or (PACK_ROOT / alias).exists():
            errs.append(f"[Gate3] Incorrect monster alias: {alias} -> {target}")
        if (f'["{alias}"] = true' in tall_txt) != (f'["{target}"] = true' in tall_txt):
            errs.append(f"[Gate3] Inconsistent monster alias height: {alias}")
    try:
        for key, sprite in mod_monsters.load_sprites().items():
            rel = f"npc/{key}.png"
            live = PACK_ROOT / rel
            if rel in exact or not live.is_file() or live.read_bytes() != (mod_monsters.APPROVED / live.name).read_bytes():
                errs.append(f"[Gate3] Missing, aliased or stale monster: {rel}")
            if (f'["{rel}"] = true' in tall_txt) != (sprite.height == 128):
                errs.append(f"[Gate3] Incorrect monster height registration: {rel}")
    except (OSError, ValueError, KeyError) as exc:
        errs.append(f"[Gate3] Invalid approved monster: {exc}")
    for tall_req in ("npc/atamathon.png", "npc/construct_golem_athamathon_the_giant_golem.png", "npc/giant_treant_wrathroot.png", "npc/immovable_plants_treant.png"):
        if f'["{tall_req}"] = true' not in tall_txt:
            errs.append(f"[Gate3] Missing tall_tiles.lua registration for tall NPC: {tall_req}")
    return errs


def gate4_all_pngs_zero_magenta() -> Tuple[int, List[str]]:
    errs: List[str] = []
    scanned = 0
    for p in sorted(PACK_ROOT.rglob("*.png")):
        scanned += 1
        with Image.open(p) as im:
            rgba = im.convert("RGBA")
            # Fast unique-color scan via getcolors(maxcolors=65536)
            colors = rgba.getcolors(maxcolors=65536)
            if colors is not None:
                for _, (r, g, b, a) in colors:
                    if a > 0 and (r, g, b) in WESNOTH_TC_MAGENTA:
                        errs.append(f"[Gate4] Raw Wesnoth TC magenta in {p.relative_to(PACK_ROOT)}")
                        break
            else:
                for r, g, b, a in rgba.getdata():
                    if a > 0 and (r, g, b) in WESNOTH_TC_MAGENTA:
                        errs.append(f"[Gate4] Raw Wesnoth TC magenta in {p.relative_to(PACK_ROOT)}")
                        break
    return scanned, errs


def gate5_particle_shockbolt_refs(exact: Dict[str, str], patterns: List[Tuple[str, str]],
                                 particles: Dict[str, str]) -> List[str]:
    errs: List[str] = []
    for wood in ("elm", "ash", "yew", "elvenwood", "dragonbone"):
        stack = f"object/arrow_{wood}.png"
        if particles.get(stack) != f"object/arrow_s_{wood}.png":
            errs.append(f"[Gate5] Missing projectile variant for {stack}")
    for metal in ("steel", "voratun"):
        if particles.get(f"object/knife_{metal}.png") != f"object/knife_s_{metal}.png":
            errs.append(f"[Gate5] Missing {metal} throwing knife particle")
    for index in range(1, 4):
        for kind in ("light", "dark"):
            name = f"object/candles_shader_{kind}{index}.png"
            _, target = resolve(name, exact, patterns)
            expected = f"object/candle_{kind}{index}.png"
            if target != expected or expected not in mod_base_items.APPROVED:
                errs.append(f"[Gate5] Incorrect candle variant: {name} -> {target}")
    for stack, projectile in particles.items():
        _, inventory = resolve(stack, exact, patterns)
        if not inventory or inventory == projectile or not (PACK_ROOT / projectile).is_file():
            errs.append(f"[Gate5] Invalid inventory/particle pair: {stack} -> {projectile}")
    for metal in ("iron", "steel", "dsteel", "stralite", "voratun"):
        _, dagger = resolve(f"object/knife_{metal}.png", exact, patterns)
        if dagger != f"object/dagger_{metal}.png":
            errs.append(f"[Gate5] Wrong dagger in inventory for {metal}")
        for prefix in ("shot", "shot_s"):
            if not (PACK_ROOT / f"object/{prefix}_{metal}.png").is_file():
                errs.append(f"[Gate5] Missing direct {prefix} sprite for {metal}")
    artifact_lua = (TOME_DATA / "general/objects/world-artifacts.lua").read_text(encoding="utf-8")
    # Fixed ammunition already sets separate image and proj_image fields in Lua.
    # Verify each pair together so the wrong arrow cannot pass just by existing.
    pairs = set()
    for entity in re.split(r"(?m)^newEntity\s*\{", artifact_lua):
        base = re.match(r'\s*base\s*=\s*"BASE_(ARROW|SHOT)"', entity)
        if not base:
            continue
        kind = base[1].lower()
        stack = re.search(r'\bimage\s*=\s*"object/artifact/([\w-]+\.png)"', entity)
        projectile = re.search(r'\bproj_image\s*=\s*"([^"]+)"', entity)
        if not stack or not projectile or projectile[1] != f"object/artifact/{kind}_s_{stack[1]}":
            errs.append(f"[Gate5] Incorrect {kind} inventory/flight pair in world-artifacts.lua")
            continue
        pairs.add(projectile[1])
        for path in (f"object/artifact/{stack[1]}", projectile[1]):
            if (Path(path).name not in APPROVED_ARTIFACTS or path in exact or path in particles
                    or resolve(path, exact, patterns) != ("DIRECT", path)):
                errs.append(f"[Gate5] Expected a dedicated ammunition sprite for {path}")
    if len(pairs) != 10:
        errs.append(f"[Gate5] Expected 10 different artifact projectiles, found {len(pairs)}")
    # Concrete runtime particle image/vortex refs across particles/*.lua, talents/, zones/ (all must be transparent & non-floor!)
    static_refs = [
        "object/candles_shader_light1.png",
        "object/candles_shader_dark1.png",
        "object/candle_light1.png",
        "object/candle_dark1.png",
        "terrain/death_door_01.png",
        "terrain/death_door_swirl.png",
        "npc/birds_eagle01.png",
        "npc/birds_eagle_shadow_01.png",
        "terrain/farportal-blue-vortex.png",
        "terrain/farportal-void-vortex.png",
        "terrain/temporal_instability_yellow.png",
        "terrain/temporal_instability_blue.png",
        "object/artifact/swirl_effect.png",
        "invis.png",
        "object/knife_steel.png",
        "object/lava_boulder.png",
        "terrain/shertul_flying_castle_orbiter.png",
        "object/shield_voratun.png",
        "trap/trap_ground_spikes_01.png",
        "terrain/wormhole.png",
    ]
    # Also dynamically extract literal "shockbolt/..." strings in particles/, talents/, zones/
    for sub in ("gfx/particles", "talents", "zones"):
        for lua_f in sorted((TOME_DATA / sub).rglob("*.lua")):
            txt = lua_f.read_text(encoding="utf-8", errors="ignore")
            for m in re.findall(r'"shockbolt/([A-Za-z0-9_/\-]+)"', txt):
                if not m.endswith("_") and not m.endswith("/") and "/" in m:
                    cand = m if m.endswith(".png") else m + ".png"
                    if cand not in static_refs:
                        static_refs.append(cand)
    forbidden_particle_fallbacks = ("terrain/floor_tile.png", "terrain/void_chasm.png", "object/mystery_relic.png", "terrain/farportal-base.png")
    for rel in sorted(set(static_refs)):
        how, tgt = resolve(rel, exact, patterns)
        if not tgt or not (PACK_ROOT / tgt).is_file():
            errs.append(f"[Gate5] Particle shockbolt/{rel} fails to resolve in open_art/")
            continue
        if tgt in forbidden_particle_fallbacks:
            errs.append(f"[Gate5] Particle shockbolt/{rel} resolved to bad fallback {tgt} via {how}")
            continue
        if tgt != "invis.png":
            w, h, trans, vis = img_info(tgt)
            if trans < w * h * 0.05:
                errs.append(f"[Gate5] OPAQUE particle sprite: shockbolt/{rel} -> {tgt} ({how})")
            if vis < w * h * 0.02:
                errs.append(f"[Gate5] EMPTY particle sprite: shockbolt/{rel} -> {tgt} ({how})")
    return errs


def main() -> int:
    exact, patterns, particles = load_aliases()
    all_errs: List[str] = []

    e1 = gate1_alias_targets(exact, patterns)
    print(f"[Gate 1] Alias targets and approved items ({len(exact)} exact + {len(patterns)} patterns, "
          f"{len(APPROVED_ARTIFACTS)} artifacts + {len(mod_base_items.APPROVED)} base items): "
          f"{'PASS' if not e1 else f'FAIL ({len(e1)})'}")
    all_errs.extend(e1)

    e2 = gate2_trees_and_overlays(exact, patterns)
    print(f"[Gate 2] Tree/overlay transparency & height contract: {'PASS' if not e2 else f'FAIL ({len(e2)})'}")
    all_errs.extend(e2)

    e3 = gate3_semantic_hijacks(exact, patterns)
    print(f"[Gate 3] Cross-species hijack & combat fallback guard ({len(mod_monsters.RECIPES)} approved NPCs): "
          f"{'PASS' if not e3 else f'FAIL ({len(e3)})'}")
    all_errs.extend(e3)

    scanned, e4 = gate4_all_pngs_zero_magenta()
    print(f"[Gate 4] Zero raw Wesnoth TC magenta ({scanned} live PNGs scanned): {'PASS' if not e4 else f'FAIL ({len(e4)})'}")
    all_errs.extend(e4)

    e5 = gate5_particle_shockbolt_refs(exact, patterns, particles)
    print(f"[Gate 5] Particle runtime shockbolt/ resolution: {'PASS' if not e5 else f'FAIL ({len(e5)})'}")
    all_errs.extend(e5)

    if all_errs:
        print("\nFAILURES:")
        for e in all_errs:
            print(" ", e)
        return 1
    print(f"\n[ALL 5 CONTRACT GATES PASSED] ({scanned} PNGs audited, 0 errors)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
