"""Check fixed artifact history, offline atlas builds, publication and provenance."""
from __future__ import annotations

import argparse
from base64 import b64decode
from hashlib import sha256
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from build_artifact_review import BEFORE, QA, SPECS, records
from fixed_artifacts.batch1b import purify_batch1b
from mod_base_items import load_items
from mod_fixed_artifacts import (
    APPROVED_ARTIFACTS, APPROVED_DIR, BATCHES, BENCHMARKS, ROOT, load_approved_sprite,
)
from mod_upright_objects import ARTIFACT_ALIASES, COMPATIBILITY_FILES, artifact_references
from pilot_compare.route_b_purified import purify_pixel_art
from verify_open_art_contracts import PACK_ROOT, REPO_ROOT, load_aliases


def check_scale(item, span):
    """Check the rendered silhouette, including tips lost during sampling."""
    occupied = max(item["size"])
    if abs(occupied - span) > 1:
        raise RuntimeError(f"Incorrect scale for {item['key']}: {item['size']}")
    # The animated sword is a creature. Only equipped weapons use the hand scale.
    family = item["family"]
    if item["key"] == "distorted_animated_sword":
        return
    if family in {"sword", "shortsword", "dagger", "mace", "axe", "whip", "flail", "sling"}:
        valid = 48 <= occupied <= 52
    elif family in {"greatsword", "greatmaul", "battleaxe", "bow", "trident", "staff"}:
        valid = occupied == 46 if item["key"].startswith("staff_broken_") else occupied in (57, 58)
    else:
        return
    if not valid:
        raise RuntimeError(f"Incorrect {family} proportions for {item['key']}: {occupied}px")


def check_benchmarks():
    """Run just the in-memory production stages, without writing the historical QA boards."""
    rebuilt = set()
    for compiler in (purify_pixel_art, purify_batch1b):
        for key, (_, result) in compiler.generate().items():
            name = key + ".png"
            target = f"object/artifact/{name}"
            data = compiler.png(result)
            if data != b64decode(BEFORE["images"][target]["png"], validate=True):
                raise RuntimeError(f"Historical batch differs from its snapshot: {name}")
            if name in BENCHMARKS:
                if data != (APPROVED_DIR / name).read_bytes():
                    raise RuntimeError(f"Retained benchmark differs from source: {name}")
                rebuilt.add(name)
    if rebuilt != set(BENCHMARKS):
        raise RuntimeError(f"Missing benchmark sources: {set(BENCHMARKS) - rebuilt}")
    return len(rebuilt)


def silhouette(im):
    alpha = im.getchannel("A")
    mask = alpha.crop(alpha.getbbox())
    return mask.size, mask.tobytes()


def verify(selected):
    expected = set(APPROVED_ARTIFACTS)
    actual = {p.name for p in APPROVED_DIR.glob("*.png")}
    if actual != expected:
        raise RuntimeError(f"Unmatched approved artifacts: {sorted(expected ^ actual)}")
    catalog = {a["image"] for a in SPECS.values()}
    historical = {**BEFORE["paths"], **BEFORE["compatibility"]}
    if (catalog != BEFORE["paths"].keys() or BEFORE["compatibility"].keys() != COMPATIBILITY_FILES.keys()
            or set(historical.values()) != BEFORE["images"].keys()):
        raise RuntimeError("Incomplete historical comparison")
    direct = {f"object/artifact/{name}": APPROVED_DIR / name for name in APPROVED_ARTIFACTS}
    references = artifact_references()
    if direct.keys() != references.keys():
        raise RuntimeError(f"Unmatched Lua artifact paths: {sorted(direct.keys() ^ references.keys())}")
    if catalog != direct.keys() | ARTIFACT_ALIASES.keys() | {"object/artifact/swirl_effect.png"}:
        raise RuntimeError("Unexpected non-item artifact catalog entries")
    exact, _, particles = load_aliases()
    for alias, target in ARTIFACT_ALIASES.items():
        if target not in direct or (PACK_ROOT / alias).exists() or exact.get(alias) != target or alias in particles:
            raise RuntimeError(f"Incorrect legacy alias: {alias}")
        if (PACK_ROOT / target).read_bytes() == b64decode(BEFORE["images"][historical[alias]]["png"], validate=True):
            raise RuntimeError(f"Unchanged legacy replacement: {alias}")
    manifest = json.loads((ROOT.parent / "asset_manifest.json").read_text(encoding="utf-8"))
    entries = {row["output"]: row for row in manifest["assets"]}
    masks = {silhouette(im): f"object/{key}.png" for key, im in load_items().items()}
    for target, src in {**direct, **COMPATIBILITY_FILES}.items():
        if target in exact or target in particles:
            raise RuntimeError(f"Shadowed artifact: {target}")
        data = src.read_bytes()
        old = b64decode(BEFORE["images"][historical[target]]["png"], validate=True)
        if (old == data) != (target in direct and src.name in BENCHMARKS):
            raise RuntimeError(f"Incorrect comparison status: {target}")
        if target in direct:
            signature = silhouette(load_approved_sprite(src))
            if signature in masks:
                raise RuntimeError(f"Duplicate silhouette: {target} and {masks[signature]}")
            masks[signature] = target
        live = PACK_ROOT / target
        if live.read_bytes() != data:
            raise RuntimeError(f"Installed artifact differs from approved file: {target}")
        row = entries[live.relative_to(REPO_ROOT).as_posix()]
        if (row["output_sha256"] != sha256(data).hexdigest()
                or row["selected_license"] != "CC0-1.0"
                or REPO_ROOT / row["source_archive_path"] != src):
            raise RuntimeError(f"Incorrect manifest record: {target}")
    count = 0 if selected else check_benchmarks()
    with TemporaryDirectory(prefix="te4-artifact-check-") as tmp:
        for batch in selected or BATCHES:
            folder = ROOT / batch
            target = Path(tmp) / batch
            kind = "boss" if batch.startswith("batch1") else "artifact"
            if not (QA / f"qa_{kind}_{batch}.png").is_file() or not (folder / "PROMPTS.md").is_file():
                raise RuntimeError(f"Missing comparison or prompt: {batch}")
            compiler = ROOT.parent / "base_items/compile.mjs"
            subprocess.run(["node", compiler, "--artifacts", batch, target],
                           check=True, stdout=subprocess.DEVNULL)
            actual = {p.name for p in target.glob("*.png")}
            if actual != BATCHES[batch].keys():
                raise RuntimeError(f"Unexpected compiler output: {batch}")
            for item in records(batch, target):
                name = item["key"] + ".png"
                data = (target / name).read_bytes()
                if data != (APPROVED_DIR / name).read_bytes():
                    raise RuntimeError(f"Incorrect recompiled artifact: {name}")
                options = BATCHES[batch][name]
                check_scale(item, options["span"])
                for start, end, lo, hi in options.get("rails", []):
                    im = load_approved_sprite(target / name)
                    for s in range(lo, hi + 1):
                        rail = {im.getpixel((x, s-x)) for x in range(start, end+1)}
                        if len(rail) != 1 or next(iter(rail))[3] != 255:
                            raise RuntimeError(f"Broken diagonal at x+y={s} in {name}")
                count += 1
    print(f"Verified {len(direct)} Lua artifact paths, {len(masks)} distinct item silhouettes, "
          f"{len(ARTIFACT_ALIASES) + len(COMPATIBILITY_FILES)} legacy names and {count} recompiled sprites.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("batches", nargs="*")
    verify(parser.parse_args().batches)
