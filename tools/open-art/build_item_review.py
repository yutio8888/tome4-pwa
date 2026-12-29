"""Build the self-contained Chinese comparison browser from Open Art files."""
from __future__ import annotations

import argparse
import base64
import json
import re
from collections import defaultdict
from pathlib import Path

import mod_base_items as items
from verify_open_art_contracts import PACK_ROOT, load_aliases


QA = Path(__file__).resolve().parent / "qa"
OUTPUT = QA / "qa_base_refinements.html"
TEMPLATE = items.ROOT / "review.html.in"


def snapshot():
    """The first thirty entries have an explicit pre-upgrade image in the review."""
    html = (QA / "qa_base_items.html").read_text(encoding="utf-8")
    match = re.search(r'<script type="application/json" id="artdata">(.*?)</script>', html, re.S)
    if not match:
        raise RuntimeError("Missing embedded Open Art history in qa_base_items.html")
    data = json.loads(match[1])
    originals = {}
    for row in data["rows"]:
        for item in row["list"]:
            if item["key"] in originals or ("old" in item) != ("oldLicense" in item):
                raise RuntimeError(f"Duplicate or incomplete historical entry: {item['key']}")
            if (item["grade"] == "D") != ("old" in item):
                raise RuntimeError(f"Incorrect first-batch history for {item['key']}")
            if item["grade"] == "D":
                # The first equipment pass remains part of the comparison
                # history after selected prototypes receive a second pass.
                first = items.ROOT / "spellcasting" / "first_pass" / (item["key"] + ".png")
                if not first.exists():
                    first = items.ROOT / "approved" / first.name
                if first.read_bytes() != base64.b64decode(item["png"], validate=True):
                    raise RuntimeError(f"First-pass archive mismatch: {item['key']}")
            originals[item["key"]] = {
                "png": item.get("old", item["png"]),
                "license": item.get("oldLicense", item["license"]),
                "grade": item["grade"],
            }
    return originals, data["stone"]


def review():
    original, stone = snapshot()
    layout = json.loads((items.ROOT / "review.json").read_text(encoding="utf-8"))
    if set(layout["batches"]) != {"equipment", *items.ATLAS["batches"]}:
        raise RuntimeError("The review and the atlas must cover the same batches")
    exact, _, particles = load_aliases()
    references = defaultdict(list)
    for source, target in sorted(exact.items()):
        references[target].append(source)
    for source, target in sorted(particles.items()):
        references[target].append(source + " · 飞行")
    images = items.load_items()
    sprites = {item.key: item for item in items.SPRITES}
    records = []
    seen = set()
    for category, family, members in layout["groups"]:
        # Each entry has a key and label. Additional sprites specify which old
        # icon they shared and optionally mark a compatibility variant.
        for key, label, *previous in members:
            if previous[1:] not in ([], ["variant"]) or not label:
                raise RuntimeError(f"Invalid comparison label or variant: {key}")
            if key in seen or (key in original) == bool(previous):
                raise RuntimeError(f"Duplicate key or incorrect comparison source: {key}")
            seen.add(key)
            before = previous[0] if previous else key
            if before not in original:
                raise RuntimeError(f"Unknown historical sprite: {before}")
            sprite = sprites[key]
            data = (PACK_ROOT / sprite.target).read_bytes()
            if data != sprite.approved.read_bytes():
                raise RuntimeError(f"Installed file differs from approved version: {key}")
            batch = sprite.batch or "equipment"
            folder = items.ROOT / sprite.batch
            if not (QA / f"qa_base_{batch}.png").is_file() or not (folder / "PROMPTS.md").is_file():
                raise RuntimeError(f"Missing comparison or prompt for batch {batch}")
            im = images[key]
            l, t, r, b = im.getchannel("A").getbbox()
            records.append({
                "key": key, "name": label, "group": category, "family": family,
                "batch": batch, "before": before, "variant": previous[1:] == ["variant"],
                "sheet": sprite.sheet, "cell": sprite.cell, "refs": references[sprite.target],
                "size": [r-l, b-t], "colors": sum(c[3] == 255 for _, c in im.getcolors(4096)),
                "png": base64.b64encode(data).decode("ascii"),
            })
    if seen != sprites.keys() or original.keys() - seen:
        raise RuntimeError(f"Review coverage mismatch: {sorted((seen ^ sprites.keys()) | (original.keys() - seen))}")
    return {"items": records, "old": original, "stone": stone, "batches": layout["batches"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail on a missing or stale review")
    args = parser.parse_args()
    data = review()
    encoded = json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
    template = TEMPLATE.read_text(encoding="utf-8")
    if template.count("<!--ARTDATA-->") != 1:
        raise RuntimeError("Missing review template placeholder")
    payload = template.replace("<!--ARTDATA-->", encoded).encode("utf-8")
    if args.check:
        if not OUTPUT.exists() or payload != OUTPUT.read_bytes():
            raise SystemExit("Stale review. Run python3 -B tools/open-art/build_item_review.py")
    else:
        OUTPUT.write_bytes(payload)
    print(f"{OUTPUT.name}: {len(data['old'])} historical + "
          f"{len(data['items'])-len(data['old'])} additional = {len(data['items'])} sprites")


if __name__ == "__main__":
    main()
