"""Publish reviewed, original Open Art monster sprites in the last tile layer."""
from __future__ import annotations

import json
import re
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent / "monsters"
APPROVED = ROOT / "approved"
ROSTER = json.loads((ROOT / "roster.json").read_text(encoding="utf-8"))


def recipes():
    """The allowlist separates drafts from finished sprites, including tall actors."""
    seen = set()
    result = {}
    for batch in json.loads((ROOT / "batches.json").read_text(encoding="utf-8")):
        if not re.fullmatch(r"\d+_[a-z0-9_]+", batch) or batch in seen:
            raise ValueError(f"Invalid monster batch {batch}")
        seen.add(batch)
        spec = json.loads((ROOT / batch / "atlas.json").read_text(encoding="utf-8"))
        cols, rows = spec["grid"]
        if spec["batch"] != batch or len(spec["cells"]) != cols * rows or not spec["prompt"]:
            raise ValueError(f"Invalid atlas for {batch}")
        for index, cell in enumerate(spec["cells"]):
            if cell is None:
                continue
            key = cell["key"]
            if key in result or not re.fullmatch("[a-z0-9_-]+", key) or key not in ROSTER:
                raise ValueError(f"Unknown or duplicate monster {key}")
            result[key] = (batch, index, cell)
    return result


RECIPES = recipes()


def aliases():
    """Keep pre-resolver spellings and legacy names of random appearances usable."""
    result = {}
    for key in RECIPES:
        for path in ROSTER[key].get("aliases", []):
            if (not re.fullmatch(r"npc/[a-z0-9_-]+\.png", path)
                    or path in result or Path(path).stem in RECIPES):
                raise ValueError(f"Conflicting monster alias {path}")
            result[path] = f"npc/{key}.png"
    return result


ALIASES = aliases()


def load_sprites():
    images = {}
    masks = {}
    for key, (batch, index, cell) in RECIPES.items():
        height = ROSTER[key]["height"]
        with Image.open(APPROVED / (key + ".png")) as src:
            if (height not in (64, 128) or src.format != "PNG"
                    or src.mode != "RGBA" or src.size != (64, height)):
                raise ValueError(f"Incorrect format or dimensions for {key}")
            sprite = src.copy()
        alpha = sprite.getchannel("A")
        bounds = alpha.getbbox()
        if not bounds or sum(alpha.histogram()[1:255]):
            raise ValueError(f"Missing silhouette or partial alpha for {key}")
        left, top, right, bottom = bounds
        width, length = right - left, bottom - top
        if (min(left, top, 64-right, height-bottom) < 3
                or not 10 <= len(sprite.getcolors(8192)) - 1 <= 23
                or (abs(max(width, length) - cell["span"]) > 2 and width < 56)):
            raise ValueError(f"Check padding, palette or scale for {key} ({bounds})")
        if cell.get("bottom", height-3-max(0, int((45-cell["span"])*.46+.5))) != bottom:
            raise ValueError(f"Incorrect ground contact for {key}")
        shape = (width, length, alpha.crop(bounds).tobytes())
        if shape in masks:
            raise ValueError(f"Duplicate silhouettes for {masks[shape]} and {key}")
        masks[shape] = key
        images[key] = sprite
    return images


def build_all(save_asset_png):
    preview = {}
    for key, sprite in load_sprites().items():
        batch, index, _ = RECIPES[key]
        target = f"npc/{key}.png"
        save_asset_png(
            sprite, target, category="npc", origin="original_cc0",
            approved_png=APPROVED / (key + ".png"),
            modifications=(
                f"Original ImageGen art, monsters/{batch}/raw.png cell {index} "
                "(zero-based row order). Compiled with monsters/compile.mjs, "
                "binary alpha and OKLab palette."
            ),
        )
        preview[target] = sprite
    return preview
