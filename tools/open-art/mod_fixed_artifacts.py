#!/usr/bin/env python3
"""
ToME Open Art Pack — Approved Fixed Artifacts Production Module
===============================================================
Publishes verified 64x64 fixed artifacts into
`game/modules/tome/data/gfx/open_art/object/artifact/`.

Each approved sprite is verified at build time for:
  - Exact 64x64 RGBA dimensions
  - Zero semi-transparent pixels (strict 0/255 binary alpha)
  - At least 3px of clear space and 6–23 opaque colours
  - Zero Wesnoth 19-color TC magenta pixels
  - Clean CC0-1.0 provenance registration via build_open_art_tiles.save_asset_png
"""
from __future__ import annotations

import json
from pathlib import Path
import re
from typing import Callable, Dict, List

from PIL import Image

MODULE_DIR = Path(__file__).resolve().parent
ROOT = MODULE_DIR / "fixed_artifacts"
APPROVED_DIR = ROOT / "approved"

# These two historical batches predate the shared atlas compiler.
BENCHMARKS: List[str] = [
    # Batch 1A. The original greatsword is archived in before.json and superseded in 1H.
    "armor_chromatic_harness.png",
    "armor_plate_borfasts_cage.png",
    "blade_of_distorted_time.png",
    "crown_of_the_elements.png",
    "dragonskull_helmet.png",
    "fiery_choker.png",
    "staff_kors_fall.png",
    # Boss Artifacts — Batch 1B
    "axe_malediction.png",
    "axe_skullcleaver.png",
    "battleaxe_the_gaping_maw.png",
    "wintertide.png",
    "helm_of_garkul.png",
    "molten_skin.png",
    "staff_broken_top_telos.png",
    "whip_of_urh_rok.png",
]


def reviewed_batches():
    """Only listed batches can publish. Unreviewed files in raw/ or approved/ cannot."""
    batches = {}
    seen = set(BENCHMARKS)
    for batch in json.loads((ROOT / "batches.json").read_text(encoding="utf-8")):
        if not re.fullmatch(r"batch[a-z0-9_]+", batch) or batch in batches:
            raise RuntimeError(f"Invalid or duplicate artifact batch: {batch}")
        atlas = json.loads((ROOT / batch / "atlas.json").read_text(encoding="utf-8"))
        entries = {}
        sheets = set()
        for sheet in atlas["sheets"]:
            stem = sheet["name"]
            if not re.fullmatch(r"[a-z0-9_-]+", stem) or stem in sheets:
                raise RuntimeError(f"Invalid or duplicate source sheet in {batch}: {stem}")
            sheets.add(stem)
            w, h = sheet["grid"]
            if (w, h) != (2, 2) or len(sheet["cells"]) != w * h:
                raise RuntimeError(f"Incorrect cell count in {batch}/{sheet['name']}")
            for index, cell in enumerate(sheet["cells"]):
                if cell is None:
                    continue
                name = cell["key"] + ".png"
                if not re.fullmatch(r"[a-z0-9_-]+\.png", name) or name in seen:
                    raise RuntimeError(f"Invalid or duplicate artifact: {name}")
                entries[name] = {**sheet["defaults"], **cell, "batch": batch, "sheet": stem, "cell": index}
                seen.add(name)
        if not entries:
            raise RuntimeError(f"Empty artifact batch: {batch}")
        batches[batch] = entries
    return batches


BATCHES = reviewed_batches()
RECIPES = {name: item for batch in BATCHES.values() for name, item in batch.items()}
APPROVED_ARTIFACTS = BENCHMARKS + list(RECIPES)


def load_approved_sprite(src_path: Path) -> Image.Image:
    """Validate a published equipment or artifact sprite without silently converting it."""
    with Image.open(src_path) as im:
        if im.format != "PNG" or im.mode != "RGBA" or im.size != (64, 64):
            raise RuntimeError(f"{src_path} must be a 64x64 RGBA PNG, got {im.size} {im.mode}")
        rgba = im.copy()
    alpha = rgba.getchannel("A")
    if sum(alpha.histogram()[1:255]):
        raise RuntimeError(f"{src_path} has semi-transparent pixels")
    bounds = alpha.getbbox()
    if not bounds or min(bounds[0], bounds[1], 64 - bounds[2], 64 - bounds[3]) < 3:
        raise RuntimeError(f"{src_path} is empty or violates the 3px margin")
    colors = sum(c[3] == 255 for _, c in rgba.getcolors(4096))
    if not 6 <= colors <= 23:
        raise RuntimeError(f"{src_path} has {colors} visible colours (expected 6–23)")
    return rgba


def build_all(save_asset_png: Callable, _vendor_root: Path | None = None) -> Dict[str, Image.Image]:
    """Copy and register all approved fixed artifact sprites into open_art/object/artifact/."""
    produced: Dict[str, Image.Image] = {}
    for filename in APPROVED_ARTIFACTS:
        src_path = APPROVED_DIR / filename
        rgba = load_approved_sprite(src_path)
        rel_out = f"object/artifact/{filename}"
        recipe = RECIPES.get(filename)
        description = "Original Open Art benchmark, binary alpha and OKLab palette."
        if recipe:
            description = (
                f"Original ImageGen art, fixed_artifacts/{recipe['batch']}/raw/{recipe['sheet']}.png "
                f"cell {recipe['cell']} (zero-based row order). "
                "Compiled with base_items/compile.mjs, binary alpha and OKLab palette."
            )
        save_asset_png(
            rgba,
            rel_out,
            category="object",
            origin="original_cc0",
            sources=(),
            approved_png=src_path,
            modifications=description,
        )
        produced[rel_out] = rgba
    return produced
