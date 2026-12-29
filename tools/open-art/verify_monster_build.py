"""Recompile the bestiary in isolation. Requires Node.js and ImageMagick 7."""
from __future__ import annotations

import argparse
from base64 import b64decode
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image

from mod_classes_humanoids import scan_tome_humanoid_metadata
from mod_monsters import ALIASES, APPROVED, RECIPES, ROOT, ROSTER, load_sprites
from mod_upright_objects import object_scripts
from verify_open_art_contracts import PACK_ROOT, REPO_ROOT, TOME_DATA, load_aliases

OVERLAYS = {"bone_grab_pin", "iceblock"}
REFERENCE = re.compile(r"""["'](?:/data/gfx/)?(?:shockbolt/)?npc/([A-Za-z0-9_./-]+)\.png["']""")
COMMENTS = re.compile(r"--\[(=*)\[.*?\]\1\]|--[^\n]*", re.S)


def check_sources():
    if set(ROSTER) != set(RECIPES) | OVERLAYS or OVERLAYS.intersection(RECIPES):
        raise ValueError("The approved roster must exclude only the two translucent status overlays")
    if {f.stem for f in APPROVED.glob("*.png")} != set(RECIPES):
        raise ValueError("Unexpected or missing approved PNGs")
    # The engine probe finds computed NPC names in lists. Also include literal
    # NPC artwork in quests, skills, maps, timed effects and particle scripts.
    referenced = set()
    for path in object_scripts(TOME_DATA):
        text = path.read_text(encoding="utf-8", errors="replace")
        if "npc/" in text:
            referenced.update(REFERENCE.findall(COMMENTS.sub(" ", text)))
    if not referenced.issubset(ROSTER):
        raise ValueError(f"Unreviewed NPC references: {sorted(referenced - ROSTER.keys())}")
    skill = (TOME_DATA / "talents/chronomancy/temporal-hounds.lua").read_text(encoding="utf-8")
    rule = re.search(r'"npc/(temp_hound_0%d)\.png"\):format\(rng.range\((\d+),\s*(\d+)\)\)', skill)
    hounds = {k for k in RECIPES if k.startswith("temp_hound_")}
    if not rule or hounds != {rule[1] % i for i in range(int(rule[2]), int(rule[3]) + 1)}:
        raise ValueError("Update the generated temporal hound variants")
    for key, info in ROSTER.items():
        if not info["sources"] or any(not (TOME_DATA / p).is_file() for p in info["sources"]):
            raise ValueError(f"Check Lua sources for {key}")
    before = json.loads((ROOT / "before.json").read_text(encoding="utf-8"))
    if {v["before"] for v in ROSTER.values()} != before["images"].keys():
        raise ValueError("Stale comparison snapshot")
    for path, data in before["images"].items():
        if not before["licenses"].get(path):
            raise ValueError(f"Missing original license for {path}")
        with Image.open(BytesIO(b64decode(data, validate=True))) as old:
            old.verify()
        if Path(path).stem in OVERLAYS and b64decode(data) != (PACK_ROOT / path).read_bytes():
            raise ValueError(f"Unreviewed overlay change: {path}")
    exact, _, _ = load_aliases()
    if {a: v for a, v in exact.items() if a.startswith("npc/")} != ALIASES:
        raise ValueError("The installed monster aliases differ from the roster")
    meta = scan_tome_humanoid_metadata(TOME_DATA)
    if meta != json.loads((ROOT.parent / "npc_metadata_map.json").read_text(encoding="utf-8")):
        raise ValueError("Stale humanoid metadata")
    for path, info in meta["entries"].items():
        if info["target"] != ALIASES.get(path, path) or not (PACK_ROOT / info["target"]).is_file():
            raise ValueError(f"Check humanoid mapping: {path}")
    print(f"Checked {len(referenced)} literal NPC paths, {len(hounds)} hounds, "
          f"{len(ALIASES)} aliases and {len(meta['entries'])} humanoid mappings.", flush=True)


def verify(jobs, boards):
    check_sources()
    sprites = load_sprites()
    batches = json.loads((ROOT / "batches.json").read_text(encoding="utf-8"))
    manifest = json.loads((ROOT.parent / "asset_manifest.json").read_text(encoding="utf-8"))
    records = {e["output"]: e for e in manifest["assets"] if e["category"] == "npc"}
    with TemporaryDirectory(prefix="te4-monster-build-") as tmp:
        def compile_batch(batch):
            out = Path(tmp) / batch
            subprocess.run(["node", ROOT / "compile.mjs", batch, out], check=True,
                           stdout=subprocess.DEVNULL)
            expected = {k for k, spec in RECIPES.items() if spec[0] == batch}
            if not expected or {f.stem for f in out.glob("*.png")} != expected:
                raise ValueError(f"Unexpected compiled sprite list in {batch}")
            for key in expected:
                name = key + ".png"
                data = (out / name).read_bytes()
                live = PACK_ROOT / "npc" / name
                reviewed = APPROVED / name
                if reviewed.read_bytes() != data or live.read_bytes() != data:
                    raise ValueError(f"Unreproducible NPC sprite {name}")
                row = records[live.relative_to(REPO_ROOT).as_posix()]
                if (row["output_sha256"] != sha256(data).hexdigest()
                        or row["selected_license"] != "CC0-1.0"
                        or REPO_ROOT / row["source_archive_path"] != reviewed
                        or f"monsters/{batch}/raw.png cell {RECIPES[key][1]} " not in row["modifications"]):
                    raise ValueError(f"Incorrect provenance for {name}")
            board = ROOT.parent / "qa" / f"qa_npc_{batch}.png"
            if not board.is_file():
                raise ValueError(f"Missing review board for {batch}")
            if boards:
                target = Path(tmp) / board.name
                subprocess.run(["node", ROOT / "compare.mjs", batch, out, target], check=True)
                with Image.open(target) as a, Image.open(board) as b:
                    if a.size != b.size or a.convert("RGBA").tobytes() != b.convert("RGBA").tobytes():
                        raise ValueError(f"Stale review board for {batch}")

        with ThreadPoolExecutor(max_workers=jobs) as pool:
            list(pool.map(compile_batch, batches))
    count = sum(im.height == 128 for im in sprites.values())
    print(f"Verified {len(sprites)} byte-identical NPCs ({count} tall) from {len(batches)} sheets"
          + (" and their review boards." if boards else "."))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--boards", action="store_true", help="Compare the labeled boards using DejaVu Sans")
    options = parser.parse_args()
    verify(options.jobs, options.boards)
