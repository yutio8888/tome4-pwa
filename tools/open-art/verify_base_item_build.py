"""Recompile every base item in isolation, then compare its PNG and manifest."""
from __future__ import annotations

from hashlib import sha256
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

import mod_base_items as items
import mod_upright_objects as objects
from verify_open_art_contracts import load_aliases


ROOT = items.ROOT
REPO = ROOT.parents[2]
PACK = REPO / "game/modules/tome/data/gfx/open_art"


def verify() -> None:
    items.load_items()
    metadata = objects.build_object_metadata_map(output_path=None)
    if metadata != json.loads(objects.METADATA_MAP_PATH.read_text(encoding="utf-8")):
        raise RuntimeError("Stale object metadata. Rebuild the Open Art pack.")
    exact, _, _ = load_aliases()
    if {k: v for k, v in exact.items() if k.startswith("object/")} != metadata["aliases"]:
        raise RuntimeError("Object aliases differ between the game pack and the object index")
    targets = {p.relative_to(PACK).as_posix() for p in (PACK / "object").rglob("*.png")}
    if targets != objects.ALL_VALID_OBJECT_TARGETS:
        raise RuntimeError(f"Unmatched object targets: {sorted(targets ^ objects.ALL_VALID_OBJECT_TARGETS)}")
    print(f"Verified {len(targets)} object files and {len(metadata['aliases'])} object aliases.")
    manifest = json.loads((ROOT.parent / "asset_manifest.json").read_text(encoding="utf-8"))
    entries = {row["output"]: row for row in manifest["assets"]}
    files = {f"object/{p.name}" for p in (PACK / "object").glob("*.png")}
    if files != items.APPROVED.keys():
        raise RuntimeError(f"Unmatched game sprites: {sorted(files ^ items.APPROVED.keys())}")
    approved = set(ROOT.glob("**/approved/*.png"))
    if approved != set(items.APPROVED.values()):
        raise RuntimeError(f"Unmatched approved sprites: {sorted(approved ^ set(items.APPROVED.values()))}")

    with TemporaryDirectory(prefix="te4-open-art-check-") as tmp:
        for batch in ["", *items.ATLAS["batches"]]:
            target = Path(tmp) / (batch or "equipment")
            compiler = [ROOT / "compile.mjs", batch] if batch else [ROOT / "bake.mjs"]
            subprocess.run(["node", *compiler, target], check=True, stdout=subprocess.DEVNULL)
            expected = {sprite.approved.name for sprite in items.SPRITES if sprite.batch == batch}
            actual = {p.name for p in target.glob("*.png")}
            if actual != expected:
                raise RuntimeError(f"Unexpected compiler output for {batch}: {sorted(actual ^ expected)}")
            for name in sorted(expected):
                rel = f"object/{name}"
                live = PACK / rel
                data = (target / name).read_bytes()
                if data != items.APPROVED[rel].read_bytes() or data != live.read_bytes():
                    raise RuntimeError(f"Recompiled PNG differs from approved or installed sprite: {rel}")
                row = entries[live.relative_to(REPO).as_posix()]
                if (row["output_sha256"] != sha256(data).hexdigest()
                        or row["selected_license"] != "CC0-1.0"
                        or REPO / row["source_archive_path"] != items.APPROVED[rel]):
                    raise RuntimeError(f"Incorrect manifest record: {rel}")
            print(f"{batch or 'equipment'}: {len(expected)} identical PNGs", flush=True)
    print(f"Verified {len(files)} base items from {len({s.source for s in items.SPRITES})} source sheets.")


if __name__ == "__main__":
    verify()
