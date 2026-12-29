"""Validate and publish the explicitly listed Open Art base item batches."""
from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

from mod_fixed_artifacts import load_approved_sprite

ROOT = Path(__file__).resolve().parent / "base_items"
ATLAS = json.loads((ROOT / "atlas.json").read_text(encoding="utf-8"))


@dataclass(frozen=True)
class Sprite:
    key: str
    sheet: str
    cell: int
    span: int
    batch: str = ""

    @property
    def source(self):
        return ROOT / self.batch / "raw" / (self.sheet + ".png")

    @property
    def approved(self):
        return ROOT / self.batch / "approved" / (self.key + ".png")

    @property
    def target(self):
        return f"object/{self.key}.png"


def sprites():
    # Gloves and boots share one equipment sheet per material tier.
    for cell, family in enumerate(ATLAS["families"]):
        for tier, material in enumerate(family["materials"], 1):
            key = f"{family['kind']}_{material}"
            revised = ATLAS["gauntlets"].get(key)
            sheet, index = (str(tier), cell) if revised is None else ("gauntlets", revised)
            yield Sprite(key, sheet, index, family["span"])

    for batch in ATLAS["batches"]:
        atlas = json.loads((ROOT / batch / "atlas.json").read_text(encoding="utf-8"))
        for sheet in atlas["sheets"]:
            w, h = sheet.get("grid", [2, 3])
            if len(sheet["cells"]) != w * h:
                raise RuntimeError(f"Incorrect cell count in {batch}/{sheet['name']}")
            for index, item in enumerate(sheet["cells"]):
                if item is not None:
                    entry = {**sheet.get("defaults", {}), **item}
                    yield Sprite(entry["key"], sheet["name"], index, entry["span"], batch)


SPRITES = list(sprites())
APPROVED = {sprite.target: sprite.approved for sprite in SPRITES}


def load_items():
    """Reject missing cells, wrong scales and silhouettes differing only in color."""
    images, masks = {}, {}
    for sprite in SPRITES:
        key = sprite.key
        if not re.fullmatch(r"[a-z0-9_-]+", key) or key in images:
            raise RuntimeError(f"Invalid or duplicate base item: {key}")
        if not sprite.source.is_file():
            raise RuntimeError(f"Missing atlas: {sprite.source}")
        im = load_approved_sprite(APPROVED[sprite.target])
        alpha = im.getchannel("A")
        l, t, r, b = alpha.getbbox()
        # A sharp tip can fall under half coverage in a sampled cell.
        tolerance = 1 if sprite.batch else 0
        if abs(max(r - l, b - t) - sprite.span) > tolerance:
            raise RuntimeError(f"Incorrect sprite size for {key}, expected {sprite.span}px")
        mask = alpha.crop((l, t, r, b))
        identity = (mask.size, mask.tobytes())
        if identity in masks:
            raise RuntimeError(f"Duplicate equipment silhouette: {key} and {masks[identity]}")
        masks[identity] = key
        images[key] = im
    return images


def build_all(save_asset_png):
    images = load_items()
    for sprite in SPRITES:
        src = sprite.source.relative_to(ROOT.parent).as_posix()
        compiler = "compile.mjs" if sprite.batch else "bake.mjs"
        save_asset_png(
            images[sprite.key], sprite.target, category="object", origin="original_cc0",
            approved_png=APPROVED[sprite.target],
            modifications=(
                f"Original ImageGen art, {src} cell {sprite.cell} (zero-based row order). "
                f"Compiled with base_items/{compiler}, binary alpha and OKLab palette."
            ),
        )
    return images
