"""Build a self-contained, bilingual comparison of the Open Art NPC sprites."""
from __future__ import annotations

import argparse
from base64 import b64decode, b64encode
from collections import Counter
import json

from mod_monsters import APPROVED, RECIPES, ROOT, ROSTER, load_sprites
from verify_open_art_contracts import PACK_ROOT, TOME_DATA

QA = ROOT.parent / "qa"
OUTPUT = QA / "qa_npc_refinements.html"
TYPES = {
    "humanoid": "人形生物", "undead": "亡灵", "horror": "恐魔", "giant": "巨人",
    "vermin": "虫鼠", "animal": "动物", "dragon": "龙", "insect": "昆虫",
    "elemental": "元素", "immovable": "固着生物", "spiderkin": "蜘蛛",
    "demon": "恶魔", "aquatic": "水栖生物", "construct": "构装体",
    "patrol": "巡逻队", "hostile": "敌对小队", "god": "神", "training": "训练用傀儡",
    "unknown": "未知", "other": "补充外观",
}


def catalog():
    sprites = load_sprites()
    batches = json.loads((ROOT / "batches.json").read_text(encoding="utf-8"))
    titles = json.loads((ROOT / "titles.json").read_text(encoding="utf-8"))
    if set(titles) != set(batches):
        raise ValueError("Update the monster batch titles")
    titles = {k: titles[k] for k in batches}
    for batch in batches:
        for file in (ROOT / batch / "raw.png", QA / f"qa_npc_{batch}.png"):
            if not file.is_file():
                raise FileNotFoundError(file)

    before = json.loads((ROOT / "before.json").read_text(encoding="utf-8"))
    counts = Counter(ROSTER[k]["before"] for k in RECIPES)
    old = {}
    for path, uses in counts.items():
        png = before["images"][path]
        height = int.from_bytes(b64decode(png, validate=True)[20:24], "big")
        old[path] = dict(png=png, height=height, uses=uses, license=before["licenses"][path])

    current = []
    for key, (batch, cell, _) in RECIPES.items():
        info = ROSTER[key]
        for src in info["sources"]:
            if not src.endswith(".lua") or not (TOME_DATA / src).is_file():
                raise ValueError(f"Missing Lua source {src}")
        image = sprites[key]
        data = (APPROVED / (key + ".png")).read_bytes()
        if data != (PACK_ROOT / "npc" / (key + ".png")).read_bytes():
            raise ValueError(f"Publish {key} before regenerating comparisons")
        left, top, right, bottom = image.getchannel("A").getbbox()
        current.append(dict(info, key=key, batch=batch, cell=cell, zh=info["zh"].strip(),
                            family=TYPES[info["type"]], colors=len(image.getcolors(8192))-1,
                            extent=[right-left, bottom-top], png=b64encode(data).decode()))

    tiles = {name: b64encode((PACK_ROOT / "terrain" / (name + ".png")).read_bytes()).decode()
             for name in ("oldstone_floor", "grass")}
    return dict(current=current, old=old, tiles=tiles, titles=titles, revision=before["revision"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail on a stale gallery without editing it")
    args = parser.parse_args()
    content = catalog()
    data = json.dumps(content, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")
    template = (ROOT / "review.html").read_text(encoding="utf-8")
    if template.count("@@DATA@@") != 1:
        raise ValueError("Missing or duplicate catalog marker")
    rendered = template.replace("@@DATA@@", data).encode()
    if args.check:
        if not OUTPUT.is_file() or OUTPUT.read_bytes() != rendered:
            raise SystemExit("Outdated NPC gallery. Run tools/open-art/build_monster_review.py.")
    else:
        OUTPUT.write_bytes(rendered)
    print(f"{OUTPUT.name}: {len(content['current'])} monster sprites, "
          f"{len(content['old'])} old images, {len(content['titles'])} batches.")


if __name__ == "__main__":
    main()
