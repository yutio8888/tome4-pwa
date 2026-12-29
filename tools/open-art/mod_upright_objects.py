#!/usr/bin/env python3
"""
Publish two compatibility sprites and resolve logical object names.
Base sprites come from mod_base_items, approved fixed artifacts from
mod_fixed_artifacts. Discovery uses GPL game definitions, the artifact
catalog and the Open Art atlases. No installed graphics pack is required.
"""

from __future__ import annotations

import argparse
import json
import re
from collections import Counter
from pathlib import Path
from typing import Callable, Dict, Iterable, List, Optional, Sequence, Tuple

from PIL import Image, ImageDraw, ImageFont

import mod_base_items
from mod_fixed_artifacts import APPROVED_ARTIFACTS, APPROVED_DIR, load_approved_sprite

# ---------------------------------------------------------------------------
# Paths & Constants
# ---------------------------------------------------------------------------

SCRIPT_PATH = Path(__file__).resolve()
REPO_ROOT = SCRIPT_PATH.parents[2]
DATA_ROOT = REPO_ROOT / "game" / "modules" / "tome" / "data"
ARTIFACT_CATALOG = SCRIPT_PATH.parent / "artifact_design_specs.json"
METADATA_MAP_PATH = SCRIPT_PATH.parent / "object_metadata_map.json"
QA_PREVIEW_PATH = SCRIPT_PATH.parent / "qa" / "qa_mod_objects.png"

# Base gem keys in display order. mod_base_items supplies the actual sprites.
GEM_NAMES = (
    "diamond", "pearl", "moonstone", "quartz",
    "ruby", "fireopal", "bloodstone", "garnet",
    "amber", "ametrine", "zircon", "citrine",
    "emerald", "jade", "turquoise", "spinel",
    "sapphire", "lapis_lazuli", "opal", "topaz",
    "aquamarine", "amethyst", "onyx", "agate",
)


# Three catalog spellings have no separate image references in game Lua.
# Keep them in the logical index and point to the corresponding approved item.
ARTIFACT_ALIASES = {
    "object/artifact/corpus2.png": "object/artifact/corpus.png",
    "object/artifact/eyal_will.png": "object/artifact/eyals_will.png",
    "object/artifact/gloves_crystalline.png": "object/artifact/gauntlets_crystalline.png",
}

# These two old pack paths also need to work for direct file loads. Neither
# is a separate catalog item. The game uses chest4 and the _new eye.
COMPATIBILITY_FILES = {
    "object/artifact/transmo_chest.png": mod_base_items.APPROVED["object/chest4.png"],
    "object/artifact/eye_of_the_dreaming_one.png": APPROVED_DIR / "eye_of_the_dreaming_one_new.png",
}


def build_all(save_asset_png: Callable, _vendor_root: Path) -> Dict[str, Image.Image]:
    """Keep two physical compatibility files in sync with their reviewed sources."""
    built = {}
    for rel_out, source in COMPATIBILITY_FILES.items():
        image = load_approved_sprite(source)
        save_asset_png(
            image, rel_out, category="object", origin="original_cc0", approved_png=source,
            modifications=f"Compatibility copy of the approved Open Art sprite {source.name}.",
        )
        built[rel_out] = image
    return built


# swirl_effect is published by mod_biomes_and_bosses.
ALL_VALID_OBJECT_TARGETS = {
    *mod_base_items.APPROVED,
    *COMPATIBILITY_FILES,
    *(f"object/artifact/{name}" for name in APPROVED_ARTIFACTS),
    "object/artifact/swirl_effect.png",
}

_LONG_OPEN_RE = re.compile(r"\[(=*)\[")
_OBJ_PATH_RE = re.compile(r"['\"](object/[A-Za-z0-9_./-]+\.png)['\"]")

METAL_TIERS = ("iron", "steel", "dsteel", "stralite", "voratun")
SEA_TIERS = ("coral", "bluesteel", "deepsteel", "orite", "orichalcum")
LEATHER_TIERS = ("rough", "cured", "hardened", "reinforced", "drakeskin")
WOOD_TIERS = ("elm", "ash", "yew", "elvenwood", "dragonbone")
CLOTH_TIERS = ("linen", "woollen", "cashmere", "silk", "elvensilk")
NATURE_TIERS = ("mossy", "vined", "thorned", "pulsing", "living")
JEWEL_TIERS = ("copper", "steel", "gold", "stralite", "voratun")
LITE_TIERS = ("brass", "alchemist", "dwarven", "stralite", "voratun")


def _tier_pick(table: Sequence[str], ml: Optional[int], default_idx: int = 2) -> str:
    if ml is None:
        return table[default_idx]
    idx = max(0, min(len(table) - 1, int(ml) - 1))
    return table[idx]


def _match_long_bracket(text: str, i: int) -> Optional[int]:
    m = _LONG_OPEN_RE.match(text, i)
    if not m:
        return None
    close = "]" + m.group(1) + "]"
    end = text.find(close, m.end())
    return len(text) if end == -1 else end + len(close)


def _iter_lua_entities(text: str) -> Iterable[str]:
    """Iterate balanced `newEntity{ ... }` bodies respecting Lua comments & long strings."""
    idx = 0
    n = len(text)
    while idx < n:
        m = re.search(r"\bnewEntity\s*\{", text[idx:])
        if not m:
            break
        start = idx + m.end() - 1
        depth = 0
        i = start
        while i < n:
            ch = text[i]
            if text[i:i + 2] == "--":
                lb = _match_long_bracket(text, i + 2)
                if lb is not None:
                    i = lb
                    continue
                nl = text.find("\n", i)
                i = n if nl == -1 else nl + 1
                continue
            if ch == "[":
                lb = _match_long_bracket(text, i)
                if lb is not None:
                    i = lb
                    continue
            if ch in ('"', "'"):
                q = ch
                i += 1
                while i < n:
                    if text[i] == "\\":
                        i += 2
                    elif text[i] == q:
                        i += 1
                        break
                    else:
                        i += 1
                continue
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    yield text[start + 1:i]
                    idx = i + 1
                    break
            i += 1
        else:
            break


def _strip_nested_lua_tables(body: str) -> str:
    """Keep only depth-0 key/value text inside a newEntity{...} body."""
    out: List[str] = []
    depth = 0
    i = 0
    n = len(body)
    while i < n:
        ch = body[i]
        if body[i:i + 2] == "--":
            lb = _match_long_bracket(body, i + 2)
            if lb is not None:
                i = lb
                continue
            nl = body.find("\n", i)
            i = n if nl == -1 else nl + 1
            continue
        if ch == "[":
            lb = _match_long_bracket(body, i)
            if lb is not None:
                if depth == 0:
                    out.append(" ")
                i = lb
                continue
        if ch in ('"', "'"):
            q = ch
            s = i
            i += 1
            while i < n:
                if body[i] == "\\":
                    i += 2
                elif body[i] == q:
                    i += 1
                    break
                else:
                    i += 1
            if depth == 0:
                out.append(body[s:i])
            continue
        if ch == "{":
            depth += 1
            out.append(" ")
        elif ch == "}":
            depth = max(0, depth - 1)
            out.append(" ")
        elif depth == 0:
            out.append(ch)
        i += 1
    return "".join(out)


def _extract_lua_str(tl: str, key: str) -> Optional[str]:
    m = re.search(rf'(?:^|[\s,]){key}\s*=\s*(?:_t)?(?:"((?:[^"\\]|\\.)*)"|\'((?:[^\'\\]|\\.)*)\')', tl)
    if not m:
        return None
    return m.group(1) if m.group(1) is not None else m.group(2)


def _extract_lua_int(tl: str, key: str) -> Optional[int]:
    m = re.search(rf"(?:^|[\s,]){key}\s*=\s*(\d+)", tl)
    return int(m.group(1)) if m else None


def _extract_lua_color(tl: str) -> Optional[str]:
    m = re.search(r"(?:^|[\s,])color\s*=\s*colors\.([A-Z0-9_]+)", tl)
    return m.group(1) if m else None


def object_scripts(data_root: Path = DATA_ROOT) -> List[Path]:
    """Read game Lua and particle definitions, excluding installed tilesets."""
    scripts = list(data_root.glob("*.lua"))
    for root in data_root.iterdir():
        if root.name != "gfx" and root.is_dir():
            scripts.extend(root.rglob("*.lua"))
    scripts.extend((data_root / "gfx" / "particles").rglob("*.lua"))
    return sorted(scripts)


def artifact_references(data_root: Path = DATA_ROOT) -> Dict[str, List[str]]:
    """Index literal Lua paths independently of the design catalog and aliases."""
    refs: Dict[str, List[str]] = {}
    for script in object_scripts(data_root):
        paths = set(_OBJ_PATH_RE.findall(script.read_text(encoding="utf-8", errors="ignore")))
        for path in sorted(paths):
            if path.startswith("object/artifact/"):
                refs.setdefault(path, []).append(script.relative_to(data_root).as_posix())
    return refs


def scan_tome_lua_objects(data_root: Path = DATA_ROOT) -> Tuple[List[str], Dict[str, dict]]:
    """Collect inventory and particle paths, including names composed at runtime."""
    catalog = json.loads(ARTIFACT_CATALOG.read_text(encoding="utf-8"))
    paths = {
        *mod_base_items.APPROVED,
        *(item["image"] for item in catalog["artifacts"]),
        *(f"object/knife_{metal}.png" for metal in METAL_TIERS),
        *(f"object/candles_shader_{kind}{i}.png" for kind in ("light", "dark") for i in (1, 2, 3)),
        "object/fire_wyrm_saliva.png",
    }
    bases: Dict[str, dict] = {}
    img_meta: Dict[str, dict] = {}

    for lf in object_scripts(data_root):
        txt = lf.read_text(encoding="utf-8", errors="ignore")
        paths.update(_OBJ_PATH_RE.findall(txt))
        if "newEntity" not in txt:
            continue
        rel_lua = lf.relative_to(data_root).as_posix()
        for body in _iter_lua_entities(txt):
            tl = _strip_nested_lua_tables(body)
            def_as = _extract_lua_str(tl, "define_as")
            base = _extract_lua_str(tl, "base")
            typ = _extract_lua_str(tl, "type")
            sub = _extract_lua_str(tl, "subtype")
            slot = _extract_lua_str(tl, "slot")
            img = _extract_lua_str(tl, "image")
            name = _extract_lua_str(tl, "name")
            ml = _extract_lua_int(tl, "material_level")
            color = _extract_lua_color(tl)
            rec = {
                "base": base, "type": typ, "subtype": sub, "slot": slot,
                "material_level": ml, "color": color, "name": name, "lua_file": rel_lua,
            }
            if def_as and (base or typ or sub or slot or (img and img.startswith("object/"))):
                bases[def_as] = rec
            if img and img.startswith("object/"):
                # Prefer general/objects over achievements/chats if seen multiple times
                if img not in img_meta or rel_lua.startswith("general/objects/"):
                    img_meta[img] = rec

    # Resolve base inheritance chains
    resolved_meta: Dict[str, dict] = {}
    for img, rec in img_meta.items():
        out = dict(rec)
        seen = set()
        b = out.get("base")
        while b and b in bases and b not in seen:
            seen.add(b)
            bd = bases[b]
            for k in ("type", "subtype", "slot", "material_level", "color"):
                if not out.get(k) and bd.get(k):
                    out[k] = bd[k]
            b = bd.get("base")
        resolved_meta[img] = out

    return sorted(paths), resolved_meta


def _resolve_color_rune(color: Optional[str], text_hint: str) -> str:
    h = (color or "").upper() + " " + text_hint.lower()
    if any(k in h for k in ("RED", "CRIMSON", "FIRE", "FLAME", "HEAT", "BLOOD", "DESTRUCTION")):
        return "object/rune_red.png"
    if any(k in h for k in ("YELLOW", "LIGHTNING", "STORM", "GOLD", "SUN", "LIGHT")):
        return "object/rune_gold.png"
    if any(k in h for k in ("WHITE", "SILVER", "GREY", "FROST", "ICE", "MIRROR")):
        return "object/rune_silver.png"
    if any(k in h for k in ("GREEN", "NATURE", "ACID", "WILD", "PRIMAL")):
        return "object/rune_green.png"
    return "object/rune_blue.png"


def _resolve_color_gem(sub: Optional[str], color: Optional[str], hint: str) -> str:
    h = f"{sub or ''} {color or ''} {hint}".lower()
    for gname in GEM_NAMES:
        if gname in h:
            return f"object/{gname}.png"
    if any(k in h for k in ("saphir", "sapphire", "azur", "blue", "storm", "ice", "frost")):
        return "object/sapphire.png"
    if any(k in h for k in ("ruby", "red", "crimson", "fire", "flame", "blood", "demonic")):
        return "object/ruby.png"
    if any(k in h for k in ("emerald", "green", "nature", "life", "jade")):
        return "object/emerald.png"
    if any(k in h for k in ("amethyst", "violet", "purple", "arcane", "void")):
        return "object/amethyst.png"
    if any(k in h for k in ("yellow", "gold", "amber", "sun", "light")):
        return "object/citrine.png"
    if any(k in h for k in ("black", "dark", "onyx", "shadow", "obsidian")):
        return "object/onyx.png"
    if any(k in h for k in ("white", "diamond", "pearl", "crystal", "prism", "multi")):
        return "object/diamond.png"
    return "object/amethyst.png"


def _resolve_color_potion(color: Optional[str], hint: str) -> str:
    h = f"{color or ''} {hint}".lower()
    if any(k in h for k in ("red", "blood", "brawn", "crimson", "fire", "demon", "explosive")):
        return "object/potion-0x0.png"
    if any(k in h for k in ("blue", "mana", "mystic", "focus", "frost", "ink", "avoidance")):
        return "object/potion-0x1.png"
    if any(k in h for k in ("green", "acid", "poison", "saliva", "slime", "fox", "ectoplasm")):
        return "object/potion-2x0.png"
    if any(k in h for k in ("gold", "yellow", "saviour", "serendipity", "mastery", "oil", "invulnerability")):
        return "object/potion-5x0.png"
    return "object/potion-0x3.png"


def _resolve_object_target(path: str, meta: Optional[dict]) -> Tuple[str, str]:
    """
    Resolve a non-exact object/*.png path to (target_open_art_path, resolution_source).
    NEVER maps any artifact to object/money_small.png!
    """
    fname = Path(path).stem.lower()
    if path in ARTIFACT_ALIASES:
        return ARTIFACT_ALIASES[path], "artifact_compatibility"
    is_artifact = path.startswith("object/artifact/")
    if is_artifact and fname.startswith(("arrow_s_", "shot_s_")):
        kind = fname.split("_", 1)[0]
        return f"object/{kind}_s_enchanted.png", "projectile"
    if not is_artifact:
        if fname == "fire_wyrm_saliva":
            return "object/vial_fire_wyrm_saliva.png", "ingredient"
        candle = re.fullmatch(r"candles_shader_((?:light|dark)[1-3])", fname)
        if candle:
            return f"object/candle_{candle[1]}.png", "candle"
    # 1. Resolve from authoritative GPLv3 Lua entity metadata first!
    if meta:
        typ = (meta.get("type") or "").lower()
        sub = (meta.get("subtype") or "").lower()
        base = (meta.get("base") or "").upper()
        slot = (meta.get("slot") or "").upper()
        ml = meta.get("material_level")
        color = meta.get("color")
        name = (meta.get("name") or "").lower()
        hint = f"{fname} {name}"

        # Weapons
        if typ == "weapon" or base.startswith("BASE_WEAPON"):
            if sub == "greatsword" or "GREATSWORD" in base:
                return f"object/2hsword_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub in ("longsword", "sword") or "LONGSWORD" in base:
                return f"object/sword_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub in ("dagger", "knife") or "KNIFE" in base:
                return f"object/dagger_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub in ("battleaxe", "2haxe") or "BATTLEAXE" in base:
                return f"object/2haxe_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub in ("waraxe", "axe") or "WARAXE" in base:
                return f"object/axe_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub in ("greatmaul", "2hmace") or "GREATMAUL" in base:
                return f"object/2hmace_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "mace" or "MACE" in base:
                if "flail" in hint or "morningstar" in hint or "ballnchain" in hint:
                    return "object/flail_iron.png", "lua_meta"
                return f"object/mace_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "trident" or "TRIDENT" in base:
                return f"object/trident_{_tier_pick(SEA_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "longbow" or "LONGBOW" in base:
                return f"object/longbow_{_tier_pick(WOOD_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "sling" or "SLING" in base:
                return f"object/sling_{_tier_pick(LEATHER_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "staff" or "STAFF" in base:
                return f"object/staff_{_tier_pick(WOOD_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "mindstar" or "MINDSTAR" in base:
                return f"object/mindstar_{_tier_pick(NATURE_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "whip" or "WHIP" in base:
                return "object/whip_cured.png", "lua_meta"
            return f"object/sword_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"

        # Armor
        if typ == "armor":
            if sub == "shield" or slot == "OFFHAND" or "SHIELD" in base:
                return f"object/shield_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "massive" or "MASSIVE_ARMOR" in base:
                return f"object/plate_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "heavy" or "HEAVY_ARMOR" in base:
                return f"object/mail_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub in ("light", "mummy") or "LIGHT_ARMOR" in base:
                return f"object/leather_{_tier_pick(LEATHER_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "cloth" or "CLOTH_ARMOR" in base:
                return f"object/robe_{_tier_pick(CLOTH_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "cloak" or slot == "CLOAK" or "CLOAK" in base:
                return f"object/cloak_{_tier_pick(CLOTH_TIERS, ml, 2)}.png", "lua_meta"
            if sub == "belt" or slot == "BELT" or "LEATHER_BELT" in base:
                return f"object/belt_{_tier_pick(LEATHER_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "head" or slot == "HEAD":
                if "WIZARD_HAT" in base or any(k in hint for k in ("hat", "hood", "cowl", "cap", "wizard", "bonnet")):
                    return f"object/wizardhat_{_tier_pick(CLOTH_TIERS, ml, 3)}.png", "lua_meta"
                return f"object/helm_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "hands" or slot == "HANDS":
                if "GAUNTLET" in base or any(k in hint for k in ("gauntlet", "hgloves", "plate", "iron", "steel")):
                    return f"object/hgloves_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
                return f"object/gloves_{_tier_pick(LEATHER_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "feet" or slot == "FEET":
                if "HEAVY_BOOTS" in base or any(k in hint for k in ("greave", "hboots", "plate", "iron", "steel", "sabat")):
                    return f"object/hboots_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
                return f"object/boots_{_tier_pick(LEATHER_TIERS, ml, 3)}.png", "lua_meta"

        # Jewelry
        if typ == "jewelry":
            if sub == "ring" or slot == "FINGER" or "RING" in base:
                return f"object/ring_{_tier_pick(JEWEL_TIERS, ml, 2)}.png", "lua_meta"
            if sub == "orb" or "orb" in hint:
                return "object/artifact/orb_scrying.png", "lua_meta"
            return f"object/amulet_{_tier_pick(JEWEL_TIERS, ml, 2)}.png", "lua_meta"

        # Lites
        if typ == "lite" or slot == "LITE" or "LITE" in base:
            if "phial" in hint or "vial" in hint:
                return "object/artifact/summertide_phial.png", "lua_meta"
            if "candle" in hint:
                return "object/candle_lit.png", "lua_meta"
            if "torch" in hint:
                return "object/wooden_torch.png", "lua_meta"
            return f"object/lite_{_tier_pick(LITE_TIERS, ml, 2)}.png", "lua_meta"

        # Ammo
        if typ == "ammo" or slot == "QUIVER":
            if sub == "shot" or "SHOT" in base or "shot" in hint or "pouch" in hint or "bullet" in hint:
                return f"object/shot_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            return f"object/arrow_{_tier_pick(WOOD_TIERS, ml, 3)}.png", "lua_meta"

        # Charms / Tools
        if typ in ("charm", "tool") or slot == "TOOL":
            if sub == "digger" or "DIGGER" in base or any(k in hint for k in ("pick", "mattock", "shovel")):
                return f"object/pickaxe_{_tier_pick(METAL_TIERS, ml, 2)}.png", "lua_meta"
            if sub == "torque" or "TORQUE" in base or "torque" in hint:
                return f"object/torque_{_tier_pick(METAL_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "totem" or "TOTEM" in base or "totem" in hint:
                return f"object/totem_{_tier_pick(WOOD_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "wand" or "WAND" in base or "wand" in hint:
                return f"object/wand_{_tier_pick(WOOD_TIERS, ml, 3)}.png", "lua_meta"
            if sub == "rod" or "ROD" in base or "rod" in hint:
                return "object/artifact/rod_of_recall.png", "lua_meta"
            if "chalice" in hint or "goblet" in hint or "cup" in hint:
                return "object/chalice_gold.png", "lua_meta"
            if "eye" in hint:
                return "object/artifact/eye_of_the_dreaming_one.png", "lua_meta"
            if "orb" in hint:
                return "object/artifact/orb_scrying.png", "lua_meta"
            if "chest" in hint:
                return "object/chest4.png", "lua_meta"
            if "egg" in hint:
                return "object/dragon_egg.png", "lua_meta"
            if "candle" in hint:
                return "object/candle_lit.png", "lua_meta"
            if "shard" in hint:
                return "object/aquamarine.png", "lua_meta"
            return "object/mystery_relic.png", "lua_meta"

        # Orbs, Chests, Gems, Scrolls, Inscriptions, Potions, Ingredients, Lore
        if typ == "orb":
            return "object/artifact/orb_scrying.png", "lua_meta"
        if typ == "chest":
            return "object/artifact/transmo_chest.png", "lua_meta"
        if typ in ("gem", "alchemist-gem"):
            return _resolve_color_gem(sub, color, hint), "lua_meta"
        if typ == "scroll":
            if sub == "infusion":
                return "object/rune_green.png", "lua_meta"
            if sub == "taint":
                return "object/rune_red.png", "lua_meta"
            if sub == "rune":
                return _resolve_color_rune(color, hint), "lua_meta"
            if sub == "tome" or "tome" in hint or "book" in hint:
                return "object/scroll-lore.png", "lua_meta"
            return "object/scroll.png", "lua_meta"
        if typ == "lore":
            return "object/scroll-lore.png", "lua_meta"
        if typ == "potion":
            return _resolve_color_potion(color, hint), "lua_meta"
        if typ == "money":
            return "object/money_large.png", "lua_meta"
        if typ == "misc":
            if sub == "ingredient":
                if any(k in hint for k in ("vial", "saliva", "blood", "ink", "ectoplasm", "flask")):
                    return _resolve_color_potion(color, hint), "lua_meta"
                if any(k in hint for k in ("gem", "emerald", "crystal", "shard")):
                    return _resolve_color_gem(sub, color, hint), "lua_meta"
                if "egg" in hint:
                    return "object/dragon_egg.png", "lua_meta"
                return "object/pouch_reagent.png", "lua_meta"
            if sub == "egg" or "egg" in hint:
                return "object/dragon_egg.png", "lua_meta"
            if sub in ("heart", "fang"):
                return "object/pouch_reagent.png", "lua_meta"
            if "athame" in hint or "dagger" in hint:
                return "object/dagger_voratun.png", "lua_meta"
            if "spellbook" in hint or "book" in hint or "tome" in hint:
                return "object/scroll-lore.png", "lua_meta"
            if "bread" in hint or "food" in hint or "ration" in hint:
                return "object/food_ration.png", "lua_meta"
            if "chalice" in hint or "trophy" in hint:
                return "object/chalice_gold.png", "lua_meta"
            if "eye" in hint:
                return "object/artifact/eye_of_the_dreaming_one.png", "lua_meta"
            if "orb" in hint:
                return "object/artifact/orb_scrying.png", "lua_meta"
            return "object/mystery_relic.png", "lua_meta"
        if typ == "corpse":
            return "object/pouch_reagent.png", "lua_meta"
        if typ == "construct" and sub == "weapon":
            return "object/2hsword_stralite.png", "lua_meta"

    # 2. Fallback: rich filename keyword resolver (handles all non-entity / ego / variant PNGs!)
    f = fname

    def pick_mat(default: str = "steel") -> str:
        for m in ("voratun", "stralite", "dsteel", "steel", "iron"):
            if m in f:
                return m
        if "crystalline" in f or "crystal" in f:
            return "stralite"
        return default

    def pick_wood(default: str = "yew") -> str:
        for m in ("dragonbone", "elvenwood", "yew", "ash", "elm"):
            if m in f:
                return m
        if "crystalline" in f:
            return "elvenwood"
        return default

    def pick_leather(default: str = "cured") -> str:
        for m in ("drakeskin", "reinforced", "hardened", "cured", "rough"):
            if m in f:
                return m
        return default

    def pick_cloth(default: str = "silk") -> str:
        for m in ("elvensilk", "silk", "cashmere", "woollen", "linen"):
            if m in f:
                return m
        return default

    # Ordered specific -> general keyword rules
    kw_rules: List[Tuple[Tuple[str, ...], Callable[[], str]]] = [
        (("orb_", "_orb", "scrying"), lambda: "object/artifact/orb_scrying.png"),
        (("dreaming_one", "eyeball", "eye_of"), lambda: "object/artifact/eye_of_the_dreaming_one.png"),
        (("rod_", "_rod"), lambda: "object/artifact/rod_of_recall.png"),
        (("treestump",), lambda: "object/artifact/bill_treestump.png"),
        (("phial",), lambda: "object/artifact/summertide_phial.png"),
        (("transmo",), lambda: "object/artifact/transmo_chest.png"),
        (("chest",), lambda: "object/chest4.png" if ("4" in f or "dark" in f) else "object/chest1.png"),
        (("candle",), lambda: "object/candle_lit.png"),
        (("torch",), lambda: "object/wooden_torch.png"),
        (("lantern", "lite_"), lambda: "object/lite_dwarven.png" if "dwarv" in f else ("object/lantern_iron.png" if "iron" in f else "object/lite_brass.png")),
        (("egg",), lambda: "object/dragon_egg.png"),
        (("chalice", "goblet", "trophy"), lambda: "object/chalice_gold.png"),
        (("waybread", "ration", "food", "bread"), lambda: "object/food_ration.png"),
        (("mindstar",), lambda: "object/mindstar_living.png"),
        (("torque",), lambda: f"object/torque_{pick_mat('steel')}.png"),
        (("totem",), lambda: f"object/totem_{pick_wood('yew')}.png"),
        (("pick", "mattock", "shovel"), lambda: f"object/pickaxe_{pick_mat('steel')}.png"),
        (("wizardhat", "witch_hat", "hat_", "hood", "cowl"), lambda: f"object/wizardhat_{pick_cloth('silk')}.png"),
        (("arrow", "quiver", "stingers"), lambda: f"object/arrow_{pick_wood('yew')}.png"),
        (("shot_", "_shot", "frozen_shards"), lambda: f"object/shot_{pick_mat('steel')}.png"),
        (("trident",), lambda: "object/trident_bluesteel.png" if "crystal" in f else f"object/trident_{pick_mat('steel')}.png"),
        (("flail", "ballnchain", "morningstar"), lambda: "object/flail_iron.png"),
        (("whip",), lambda: "object/whip_cured.png"),
        (("2hsword", "greatsword", "claymore", "zweihander", "bladed_rift"), lambda: f"object/2hsword_{pick_mat('steel')}.png"),
        (("1hsword", "sword", "broadsword", "cutlass", "katana", "rapier", "scimitar", "tulwar", "blade"), lambda: f"object/sword_{pick_mat('steel')}.png"),
        (("dagger", "knife", "maingauche", "dirk", "stiletto"), lambda: f"object/dagger_{pick_mat('steel')}.png"),
        (("2haxe", "battleaxe", "greataxe", "lochaber", "beakedaxe"), lambda: f"object/2haxe_{pick_mat('steel')}.png"),
        (("1haxe", "axe", "broadaxe", "hatchet"), lambda: f"object/axe_{pick_mat('steel')}.png"),
        (("2hmace", "greathammer", "warhammer", "maul", "dream_hammer", "hammer"), lambda: f"object/2hmace_{pick_mat('steel')}.png"),
        (("1hmace", "mace", "club", "scepter"), lambda: f"object/mace_{pick_mat('steel')}.png"),
        (("bow", "shortbow", "longbow"), lambda: f"object/longbow_{pick_wood('yew')}.png"),
        (("sling",), lambda: f"object/sling_{pick_leather('cured')}.png"),
        (("staff", "quarterstaff"), lambda: f"object/staff_{pick_wood('yew')}.png"),
        (("wand",), lambda: f"object/wand_{pick_wood('yew')}.png"),
        (("shield", "buckler", "aegis"), lambda: f"object/shield_{pick_mat('steel')}.png"),
        (("massive_armour", "massive_armor", "plate"), lambda: f"object/plate_{pick_mat('steel')}.png"),
        (("heavy_armour", "heavy_armor", "mail"), lambda: f"object/mail_{pick_mat('steel')}.png"),
        (("leather_armour", "leather_armor", "leather", "mummy_wrapping"), lambda: f"object/leather_{pick_leather('cured')}.png"),
        (("cloth_armour", "cloth_armor", "robe", "bikini", "tunic"), lambda: f"object/robe_{pick_cloth('silk')}.png"),
        (("cloak", "cape", "mantle", "shroud"), lambda: "object/cloak_elvensilk.png" if "crystal" in f else "object/cloak_cashmere.png"),
        (("crown", "helm", "cap_", "circlet", "skull_of"), lambda: f"object/helm_{pick_mat('voratun' if 'crown' in f else 'steel')}.png"),
        (("gauntlet", "hgloves"), lambda: f"object/hgloves_{pick_mat('steel')}.png"),
        (("glove", "hand"), lambda: f"object/gloves_{pick_leather('cured')}.png"),
        (("hboots", "greave"), lambda: f"object/hboots_{pick_mat('steel')}.png"),
        (("boot", "sandal", "shoe"), lambda: f"object/boots_{pick_leather('cured')}.png"),
        (("belt", "girdle", "sash"), lambda: f"object/belt_{pick_leather('cured')}.png"),
        (("ring", "band"), lambda: f"object/ring_{'voratun' if 'voratun' in f else 'gold'}.png"),
        (("amulet", "necklace", "pendant", "collar", "choker"), lambda: "object/amulet_gold.png"),
        (("infusion", "wild_growth"), lambda: "object/rune_green.png"),
        (("taint",), lambda: "object/rune_red.png"),
        (("rune",), lambda: _resolve_color_rune(None, f)),
        (("spellbook", "tome", "book", "letter", "lore", "note"), lambda: "object/scroll-lore.png"),
        (("scroll", "parchment"), lambda: "object/scroll.png"),
        (("elixir", "potion", "vial", "flask", "saliva", "blood", "oil"), lambda: _resolve_color_potion(None, f)),
        (("saphir", "emerald", "crystal", "shard", "gem", "stone", "boulder", "acorn"), lambda: _resolve_color_gem(None, None, f)),
        (("pouch", "paw", "head", "heart", "scale", "tail", "fang", "tooth", "flesh",
          "worm", "root", "wing", "stinger", "nose", "bone", "tongue", "ash", "rose",
          "kidney", "spinnaret", "claw", "intestine", "fragment", "mold", "spikes", "corpus"), lambda: "object/pouch_reagent.png"),
        (("temporal_instability",), lambda: "object/mystery_relic.png"),
    ]
    for keys, resolver in kw_rules:
        if any(k in f for k in keys):
            return resolver(), "filename_keyword"

    # Safe neutral catch-all — NEVER money_small.png!
    return "object/mystery_relic.png", "neutral_catchall"


def build_object_metadata_map(
    data_root: Path = DATA_ROOT,
    output_path: Optional[Path] = METADATA_MAP_PATH,
) -> dict:
    """Resolve logical object keys and record direct coverage and aliases."""
    all_paths, lua_meta = scan_tome_lua_objects(data_root)
    exact_built: List[str] = []
    aliases: Dict[str, str] = {}
    details: Dict[str, dict] = {}
    source_counts: Counter = Counter()

    for p in all_paths:
        if p in ALL_VALID_OBJECT_TARGETS:
            exact_built.append(p)
            source_counts["exact_built"] += 1
            continue
        meta = lua_meta.get(p)
        target, src = _resolve_object_target(p, meta)
        if target not in ALL_VALID_OBJECT_TARGETS:
            raise RuntimeError(f"Invalid alias target {target} for {p}")
        aliases[p] = target
        source_counts[src] += 1
        details[p] = {
            "target": target,
            "source": src,
            "lua_type": meta.get("type") if meta else None,
            "lua_subtype": meta.get("subtype") if meta else None,
            "lua_base": meta.get("base") if meta else None,
            "material_level": meta.get("material_level") if meta else None,
        }

    artifacts_total = sum(1 for p in all_paths if p.startswith("object/artifact/"))
    artifacts_exact = sum(1 for p in exact_built if p.startswith("object/artifact/"))
    artifacts_to_money = sum(
        1 for p, tgt in aliases.items()
        if p.startswith("object/artifact/") and tgt in ("object/money_small.png", "object/money_large.png")
    )
    if artifacts_to_money:
        raise RuntimeError(f"Found {artifacts_to_money} artifacts mapped to money!")

    payload = {
        "schema_version": 1,
        "stats": {
            "total_discovered_objects": len(all_paths),
            "exact_built_objects": len(exact_built),
            "aliased_objects": len(aliases),
            "artifacts_total": artifacts_total,
            "artifacts_exact": artifacts_exact,
            "artifacts_aliased": artifacts_total - artifacts_exact,
            "artifacts_mapped_to_money_small": artifacts_to_money,
            "mapped_to_mystery_relic": sum(1 for t in aliases.values() if t == "object/mystery_relic.png"),
            "resolution_breakdown": dict(source_counts),
        },
        "aliases": aliases,
        "details": details,
    }
    if output_path is not None:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return payload


# ===========================================================================
# 8. PREVIEW QA CONTACT SHEET (--preview)
# ===========================================================================

def _make_grass_tile() -> Image.Image:
    im = Image.new("RGBA", (64, 64), (56, 94, 38, 255))
    px = im.load()
    for y in range(64):
        for x in range(64):
            v = ((x * 17 + y * 31) ^ (x * 7 - y * 13)) % 19
            if v < 3:
                px[x, y] = (68, 112, 44, 255)
            elif v > 15:
                px[x, y] = (46, 80, 32, 255)
    return im


def _make_inven_slot_tile() -> Image.Image:
    im = Image.new("RGBA", (64, 64), (26, 28, 36, 255))
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 63, 63), outline=(58, 62, 78, 255), width=1)
    d.rectangle((1, 1, 62, 62), outline=(16, 18, 24, 255), width=1)
    return im


def render_qa_preview(built: Dict[str, Image.Image], out_path: Path = QA_PREVIEW_PATH) -> Path:
    """Render comprehensive QA sheet showing ALL upright object categories on dark UI + grass."""
    groups: List[Tuple[str, List[Tuple[str, str]], str]] = [
        ("#10 Upright Infusion, Runes & Chests (Dark Inventory UI)", [
            ("rune_green", "object/rune_green.png"),
            ("rune_red", "object/rune_red.png"),
            ("rune_blue", "object/rune_blue.png"),
            ("rune_gold", "object/rune_gold.png"),
            ("rune_silver", "object/rune_silver.png"),
            ("rune_yellow", "object/rune_yellow.png"),
            ("chest1", "object/chest1.png"),
            ("chest4", "object/chest4.png"),
            ("transmo", "object/artifact/transmo_chest.png"),
            ("mystery", "object/mystery_relic.png"),
        ], "ui"),
        ("#10 Upright Sculpted Rings (7 Tiers) + #7 Lanterns & Torch", [
            ("ring_iron", "object/ring_iron.png"),
            ("ring_copp", "object/ring_copper.png"),
            ("ring_stl", "object/ring_steel.png"),
            ("ring_gold", "object/ring_gold.png"),
            ("ring_dstl", "object/ring_dsteel.png"),
            ("ring_stra", "object/ring_stralite.png"),
            ("ring_vora", "object/ring_voratun.png"),
            ("lite_bras", "object/lite_brass.png"),
            ("lite_alch", "object/lite_alchemist.png"),
            ("lite_dwrv", "object/lite_dwarven.png"),
            ("lite_stra", "object/lite_stralite.png"),
            ("lite_vora", "object/lite_voratun.png"),
        ], "ui"),
        ("#11 All 24 Gems — True gem.lua Colors (Dark Inventory UI)", [
            (g[:10], f"object/{g}.png") for g in GEM_NAMES[:12]
        ], "ui"),
        ("#11 All 24 Gems (Cont.) — True gem.lua Colors (On Grass Terrain)", [
            (g[:10], f"object/{g}.png") for g in GEM_NAMES[12:]
        ], "grass"),
        ("#8 Starter & Signature Artifacts + #7 Extra Lites + #14 Curios", [
            ("orb_scry", "object/artifact/orb_scrying.png"),
            ("dream_eye", "object/artifact/eye_of_the_dreaming_one.png"),
            ("rod_recl", "object/artifact/rod_of_recall.png"),
            ("treestmp", "object/artifact/bill_treestump.png"),
            ("sum_phial", "object/artifact/summertide_phial.png"),
            ("lite_faen", "object/lite_faenorian.png"),
            ("torch", "object/wooden_torch.png"),
            ("reag_pch", "object/pouch_reagent.png"),
            ("candle", "object/candle_lit.png"),
            ("drag_egg", "object/dragon_egg.png"),
            ("chalice", "object/chalice_gold.png"),
            ("ration", "object/food_ration.png"),
        ], "ui"),
        ("#14 Mindstars (6) + Torques (5) + Flail", [
            ("ms_mossy", "object/mindstar_mossy.png"),
            ("ms_vined", "object/mindstar_vined.png"),
            ("ms_thorn", "object/mindstar_thorned.png"),
            ("ms_pulse", "object/mindstar_pulsing.png"),
            ("ms_livng", "object/mindstar_living.png"),
            ("ms_psion", "object/mindstar_psionic.png"),
            ("trq_iron", "object/torque_iron.png"),
            ("trq_stl", "object/torque_steel.png"),
            ("trq_dstl", "object/torque_dsteel.png"),
            ("trq_stra", "object/torque_stralite.png"),
            ("trq_vora", "object/torque_voratun.png"),
            ("flail", "object/flail_iron.png"),
        ], "ui"),
        ("#14 Totems (5) + Pickaxes (5) + Whip + Iron Lantern", [
            ("tot_elm", "object/totem_elm.png"),
            ("tot_ash", "object/totem_ash.png"),
            ("tot_yew", "object/totem_yew.png"),
            ("tot_elv", "object/totem_elvenwood.png"),
            ("tot_dbon", "object/totem_dragonbone.png"),
            ("pck_iron", "object/pickaxe_iron.png"),
            ("pck_stl", "object/pickaxe_steel.png"),
            ("pck_dstl", "object/pickaxe_dsteel.png"),
            ("pck_stra", "object/pickaxe_stralite.png"),
            ("pck_vora", "object/pickaxe_voratun.png"),
            ("whip", "object/whip_cured.png"),
            ("lant_irn", "object/lantern_iron.png"),
        ], "ui"),
        ("#14 Wizard Hats (5) + Arrows (5) + Shots (2)", [
            ("hat_line", "object/wizardhat_linen.png"),
            ("hat_wool", "object/wizardhat_woollen.png"),
            ("hat_cash", "object/wizardhat_cashmere.png"),
            ("hat_silk", "object/wizardhat_silk.png"),
            ("hat_elvn", "object/wizardhat_elvensilk.png"),
            ("arr_elm", "object/arrow_elm.png"),
            ("arr_ash", "object/arrow_ash.png"),
            ("arr_yew", "object/arrow_yew.png"),
            ("arr_elv", "object/arrow_elvenwood.png"),
            ("arr_dbon", "object/arrow_dragonbone.png"),
            ("sht_iron", "object/shot_iron.png"),
            ("sht_vora", "object/shot_voratun.png"),
        ], "ui"),
        ("#14 Shots (3) + Tridents (8) + On-Grass Spot Check", [
            ("sht_stl", "object/shot_steel.png"),
            ("sht_dstl", "object/shot_dsteel.png"),
            ("sht_stra", "object/shot_stralite.png"),
            ("tri_corl", "object/trident_coral.png"),
            ("tri_iron", "object/trident_iron.png"),
            ("tri_stl", "object/trident_steel.png"),
            ("tri_bstl", "object/trident_bluesteel.png"),
            ("tri_dstl", "object/trident_deepsteel.png"),
            ("tri_orit", "object/trident_orite.png"),
            ("tri_oric", "object/trident_orichalcum.png"),
            ("tri_vora", "object/trident_voratun.png"),
            ("rune_grn", "object/rune_green.png"),
        ], "grass"),
    ]

    cols = 12
    cell_w, cell_h = 76, 86
    header_h = 26
    pad_x, pad_y = 18, 16
    top_banner = 42
    total_w = pad_x * 2 + cols * cell_w
    total_h = top_banner + pad_y + len(groups) * (header_h + cell_h + 10)

    sheet = Image.new("RGBA", (total_w, total_h), (18, 20, 26, 255))
    draw = ImageDraw.Draw(sheet)
    try:
        font_title = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 15)
        font_hdr = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 12)
        font_lbl = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf", 10)
    except Exception:
        font_title = font_hdr = font_lbl = ImageFont.load_default()

    draw.text(
        (pad_x, 12),
        f"ToME Open Art — Upright RPG Objects QA ({len(built)} 1:1 Sprites | Issues #7, #8, #10, #11, #14 | Zero Magenta)",
        fill=(242, 224, 152, 255),
        font=font_title,
    )

    bg_ui = _make_inven_slot_tile()
    bg_grass = _make_grass_tile()
    y_cur = top_banner

    for title, items, bg_mode in groups:
        draw.text((pad_x, y_cur + 4), title, fill=(168, 206, 242, 255), font=font_hdr)
        y_cur += header_h
        for i, (lbl, key) in enumerate(items):
            x0 = pad_x + i * cell_w
            tile_bg = bg_grass if bg_mode == "grass" else bg_ui
            sheet.alpha_composite(tile_bg, (x0 + 6, y_cur))
            spr = built[key]
            sheet.alpha_composite(spr, (x0 + 6, y_cur))
            draw.text((x0 + 6, y_cur + 67), lbl, fill=(214, 218, 228, 255), font=font_lbl)
        y_cur += cell_h + 10

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, "PNG", optimize=True)
    return out_path


def main() -> None:
    parser = argparse.ArgumentParser(description="Build upright RPG object sprites preview & metadata map.")
    parser.add_argument("--preview", action="store_true", help="Generate QA sheet & object_metadata_map.json without touching game/.")
    args = parser.parse_args()

    payload = build_object_metadata_map(DATA_ROOT, METADATA_MAP_PATH)
    stats = payload["stats"]
    print(f"Wrote {METADATA_MAP_PATH}:")
    print(json.dumps(stats, indent=2))

    if args.preview:
        built = {f"object/{k}.png": im for k, im in mod_base_items.load_items().items()}
        built.update({rel: load_approved_sprite(src) for rel, src in COMPATIBILITY_FILES.items()})
        for name in APPROVED_ARTIFACTS:
            built[f"object/artifact/{name}"] = load_approved_sprite(APPROVED_DIR / name)
        qa_p = render_qa_preview(built, QA_PREVIEW_PATH)
        print(f"Wrote QA preview sheet: {qa_p}")


if __name__ == "__main__":
    main()
