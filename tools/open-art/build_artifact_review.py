"""Build the Open Art fixed artifact gallery and individual comparison boards."""
from __future__ import annotations

import argparse
from base64 import b64encode
from functools import lru_cache
from html import escape
import json
import os
from pathlib import Path
import re

from build_item_review import QA, snapshot
from mod_fixed_artifacts import APPROVED_DIR, BATCHES, BENCHMARKS, load_approved_sprite
from mod_upright_objects import ARTIFACT_ALIASES, COMPATIBILITY_FILES, DATA_ROOT, artifact_references
from verify_open_art_contracts import PACK_ROOT, load_aliases

ROOT = APPROVED_DIR.parent
OUTPUT = QA / "qa_artifact_refinements.html"
BEFORE = json.loads((ROOT / "before.json").read_text(encoding="utf-8"))
SPECS = {Path(a["image"]).stem: a for a in json.loads(
    (ROOT.parent / "artifact_design_specs.json").read_text(encoding="utf-8"))["artifacts"]}

FAMILIES = {
    "sword": "单手剑", "greatsword": "双手剑", "shortsword": "短剑", "dagger": "匕首",
    "axe": "单手斧", "battleaxe": "双手战斧", "mace": "单手锤", "greatmaul": "双手锤",
    "whip": "长鞭", "flail": "连枷", "trident": "三叉戟", "staff": "法杖", "mindstar": "灵晶",
    "bow": "弓", "sling": "投索", "ammo": "箭袋与弹袋", "projectile": "飞行弹体",
    "armor_plate": "板甲", "armor_mail": "锁甲", "armor_leather": "皮甲", "robe": "长袍",
    "mummy_wrapping": "裹尸布", "swimwear": "泳装", "cloak": "披风", "shield": "盾牌",
    "gloves": "手套与护手", "boots": "鞋靴", "belt": "腰带", "helm": "头盔", "cap": "帽子",
    "wizard_hat": "法帽", "crown": "王冠", "diadem": "头冠", "mask": "面具", "blindfold": "眼罩",
    "ring": "戒指", "amulet": "护符", "gem": "宝石", "tool": "工具", "lite": "光源",
    "consumable": "消耗品与铭文", "lore_relic": "文献与遗物",
}


@lru_cache(maxsize=1)
def translations():
    locale = ROOT.parents[2] / "game/modules/tome/data/locales/zh_hans.lua"
    lines = locale.read_text(encoding="utf-8")
    names = dict(re.findall(r'^t\("([^"]+)", "([^"]+)", "_t"\)', lines, re.M))
    names.update(re.findall(r'^t\("([^"]+)", "([^"]+)", "entity name"\)', lines, re.M))
    return names


def describe(key, batch, title, sheet, index, folder=APPROVED_DIR, label=None):
    spec = SPECS[key]
    en = spec["name"]
    flight = spec["item_class"] == "projectile"
    name = label or translations().get(en.removesuffix(" (Projectile)") if flight else en)
    if not name:
        raise RuntimeError(f"Missing Chinese comparison label for {key}")
    src = folder / (key + ".png")
    im = load_approved_sprite(src)
    l, t, r, b = im.getchannel("A").getbbox()
    return dict(key=key, name=name.strip() + (" · 飞行" if flight else ""), en=en,
                family=spec["item_class"], group=spec["group"], batch=batch, title=title,
                sheet=sheet, cell=index, before=BEFORE["paths"][spec["image"]],
                size=[r-l, b-t], colors=sum(c[3] == 255 for _, c in im.getcolors(4096)),
                label=bool(label), png=b64encode(src.read_bytes()).decode())


def records(batch, folder=APPROVED_DIR):
    atlas = json.loads((ROOT / batch / "atlas.json").read_text(encoding="utf-8"))
    for sheet in atlas["sheets"]:
        for index, item in enumerate(sheet["cells"]):
            if item:
                yield describe(item["key"], batch, atlas["title"], sheet["name"],
                               index, folder, item.get("label"))


def board(batch, folder):
    """Output standalone HTML for a lossless screenshot at 1504 × (242 + rows × 326)."""
    items = list(records(batch, folder))
    samples = []
    cells = []
    peers = {}
    current = {r["key"] for r in items}
    for item in items:
        old = BEFORE["images"][item["before"]]["png"]
        png = item["png"]
        w, h = item["size"]
        samples.append(f'<img width="64" src="data:image/png;base64,{png}">')
        cells.append(f"""
        <article>
          <h2>{escape(item['name'])} <span>{escape(item['en'])}</span>
            <small>{w}×{h} · {item['colors']} 色</small></h2>
          <div class="pair">
            <img width="256" src="data:image/png;base64,{old}">
            <img width="256" src="data:image/png;base64,{png}">
            <aside>
              <div><img width="64" src="data:image/png;base64,{png}"><img width="64" class="paper" src="data:image/png;base64,{png}"></div>
              <div><img width="32" class="stone" src="data:image/png;base64,{png}"><img width="24" src="data:image/png;base64,{png}"></div>
              <label>32 地面　24 背包</label>
            </aside>
          </div>
        </article>""")
        for key, spec in SPECS.items():
            path = APPROVED_DIR / (key + ".png")
            if spec["item_class"] == item["family"] and path.is_file() and key not in current:
                peers[key] = f'<img width="64" src="data:image/png;base64,{b64encode(path.read_bytes()).decode()}">'
    _, stone = snapshot()
    if len(items) % 2:
        lineup = "".join(f'<img width="128" src="data:image/png;base64,{a["png"]}">' for a in items[-5:])
        cells.append(f'<article><h2>等比对照 <span>128 px</span></h2><div class="row">{lineup}</div></article>')
    title = escape(items[0]["title"])
    number = batch.removeprefix("batch").upper()
    comparison = "本批　/　同类" if peers else "本批 · 64 px"
    return f"""<!doctype html><html lang="zh-Hans"><meta charset="utf-8">
    <style>
    *{{box-sizing:border-box}}body{{margin:0;background:#0c1118;color:#f3f0df;font:16px system-ui,sans-serif;padding:0 28px;width:1504px}}
    header,footer,h2,.pair,aside div,section{{display:flex;align-items:center}}
    header{{height:98px;justify-content:space-between;border-bottom:1px solid #3d4652}}
    b{{color:#edbe79;letter-spacing:2px}}h1{{font-size:26px;margin:6px 0}}
    main{{display:grid;grid-template-columns:1fr 1fr;gap:14px;padding-top:14px}}
    article{{background:#192330;border:1px solid #2d3b4a;border-radius:12px;height:312px;padding:0 14px}}
    h2{{height:42px;font-size:18px;margin:0;gap:12px;white-space:nowrap}}
    span,small,label,header div+div{{color:#a9bcca;font-weight:400;font-size:15px}}
    span{{overflow:hidden;text-overflow:ellipsis;max-width:335px}}
    small{{margin-left:auto;font-variant-numeric:tabular-nums}}
    .pair{{gap:10px}}img{{display:block;image-rendering:pixelated;background:#0c1118;border-radius:4px}}
    .row{{height:256px;display:flex;align-items:center;justify-content:space-evenly;background:#0c1118}}
    aside{{width:150px;text-align:center}}aside div{{display:flex;justify-content:space-around;margin:12px 0}}
    .paper{{background:#e1ddcd}}.stone{{background:url(data:image/png;base64,{stone}) center/cover}}
    footer{{height:130px;gap:14px}}section{{gap:8px;border-left:1px solid #3d4652;padding-left:16px}}
    footer div{{width:130px}}footer label{{display:block;margin-top:6px}}
    </style>
    <header><div><b>ToME　/　OPEN ART　　{number}</b><h1>{title}</h1></div>
    <div>左　旧版 ×4　　 右　新版 ×4　　 原尺寸　64 px 深浅底</div></header>
    <main>{''.join(cells)}</main>
    <footer><div><b>轮廓对照</b><label>{comparison}</label></div>
    <section>{''.join(samples)}</section><section>{''.join(list(peers.values())[:8])}</section></footer></html>"""


def link(path):
    """Reference files in the checkout relative to the generated gallery."""
    if not path.is_file():
        raise RuntimeError(f"Missing review link: {path}")
    return Path(os.path.relpath(path, QA)).as_posix()


def benchmarks():
    from fixed_artifacts.batch1b import purify_batch1b as second
    from pilot_compare.route_b_purified import purify_pixel_art as first

    for stem, file, cell, *_ in first.ITEMS:
        if stem + ".png" in BENCHMARKS:
            yield describe(stem, "batch1a", "首批首领神器", Path(file).stem, cell)
    for stem, (sheet, cell, *_) in zip(second.NAMES, second.SOURCES, strict=True):
        if stem + ".png" in BENCHMARKS:
            yield describe(stem, "batch1b", "首领武器、头盔与护甲", sheet, cell)


def review():
    refs = artifact_references()
    exact, _, particles = load_aliases()
    pilot = ROOT.parent / "pilot_compare"
    items = [item for batch in BATCHES for item in records(batch)]
    items.extend(benchmarks())
    index = {item["key"]: item for item in items}
    if len(index) != len(items) or {SPECS[key]["image"] for key in index} != refs.keys():
        raise RuntimeError("Duplicate or missing Lua artifact paths in gallery")
    if {item["family"] for item in items} != FAMILIES.keys():
        raise RuntimeError("Missing or obsolete family labels")
    for item in items:
        key = item["key"]
        path = SPECS[key]["image"]
        live = b64encode((PACK_ROOT / path).read_bytes()).decode()
        if path in exact or path in particles or live != item["png"]:
            raise RuntimeError(f"Incorrect installed sprite for {path}")
        original = BEFORE["images"][item["before"]]
        batch = item["batch"]
        retained = Path(path).name in BENCHMARKS
        if retained != (original["png"] == live):
            raise RuntimeError(f"Incorrect old version for {path}")
        folder = ROOT / batch
        kind = "boss" if batch.startswith("batch1") else "artifact"
        sheet_dir = folder / "raw"
        comparison = QA / f"qa_{kind}_{batch}.png"
        if batch == "batch1a":
            sheet_dir = pilot / "route_b_final/raw"
            comparison = QA / "qa_8_boss_benchmark_final.png"
            source = pilot / "route_b_purified/purify_pixel_art.py"
        elif batch == "batch1b":
            source = folder / "purify_batch1b.py"
        else:
            source = folder / "PROMPTS.md"
        item.update(
            state="retained" if retained else "repaint" if item["before"] == path else "dedicated",
            path=path, file=link(APPROVED_DIR / Path(path).name), board=link(comparison),
            raw=link(sheet_dir / (item["sheet"] + ".png")), source=link(source),
            refs={ref: link(DATA_ROOT / ref) for ref in refs[path]},
        )
        if item["family"] == "projectile":
            other = re.sub(r"^(arrow|shot)_s_", "", key)
            if other not in index or index[other]["family"] != "ammo" or "pair" in index[other]:
                raise RuntimeError(f"Unknown or duplicate inventory partner for {key}")
            index[other]["pair"], item["pair"] = key, other
    if any(r["family"] == "ammo" and "pair" not in r for r in items):
        raise RuntimeError("Ammunition missing its flight partner")

    legacy = []
    for path, target in ARTIFACT_ALIASES.items():
        if exact.get(path) != target or (PACK_ROOT / path).exists():
            raise RuntimeError(f"Stale artifact alias for {path}")
        legacy.append(dict(path=path, before=BEFORE["paths"][path], target=target, alias=True))
    for path, src in COMPATIBILITY_FILES.items():
        target = "object/" + ("artifact/" if src.parent == APPROVED_DIR else "") + src.name
        live = (PACK_ROOT / path).read_bytes()
        if live != src.read_bytes() or live != (PACK_ROOT / target).read_bytes():
            raise RuntimeError(f"Stale legacy copy for {path}")
        legacy.append(dict(path=path, before=BEFORE["compatibility"][path], target=target, alias=False))
    for entry in legacy:
        target = entry["target"]
        key = Path(target).stem
        if key in index:
            entry.update(key=key, name=index[key]["name"])
            index[key].setdefault("legacy", []).append(entry["path"])
        else:
            entry.update(name="转化宝箱", png=b64encode((PACK_ROOT / target).read_bytes()).decode(),
                         file=link(PACK_ROOT / target))
    swirl = "object/artifact/swirl_effect.png"
    if BEFORE["images"][swirl]["png"] != b64encode((PACK_ROOT / swirl).read_bytes()).decode():
        raise RuntimeError("Swirl effect differs from the original snapshot")
    _, stone = snapshot()
    return dict(items=items, families=FAMILIES, old=BEFORE["images"], revision=BEFORE["revision"],
                legacy=legacy, effect=swirl, stone=stone)


def overview():
    """Group all current icons at native scale on a 1776 × 1664 contact sheet."""
    rows = [
        ("单手剑与短剑", "sword shortsword"),
        ("双手剑与战斧", "greatsword battleaxe"),
        ("匕首", "dagger"),
        ("单手斧与战锤", "axe mace greatmaul"),
        ("长柄、链鞭与弓索", "trident flail whip bow sling"),
        ("法杖与断杖", "staff"),
        ("灵晶", "mindstar"),
        ("弹袋与飞行弹体", "ammo projectile"),
        ("盾牌", "shield"),
        ("皮甲、锁甲与板甲", "armor_leather armor_mail armor_plate"),
        ("长袍与服饰", "robe swimwear mummy_wrapping"),
        ("手套与腰带", "gloves belt"),
        ("鞋靴与披风", "boots cloak"),
        ("盔帽与面饰", "helm cap wizard_hat crown diadem mask blindfold"),
        ("戒指与光源", "ring lite"),
        ("护符", "amulet"),
        ("宝石与消耗品", "gem consumable"),
        ("随身工具", "tool"),
        ("文献与遗物", "lore_relic"),
    ]
    data = review()
    lookup = {r["key"]: r for r in data["items"]}
    body, keys = [], []
    for label, kinds in rows:
        members = [item for kind in kinds.split() for item in data["items"] if item["family"] == kind]
        if kinds == "ammo projectile":
            members = [r for m in members if m["family"] == "ammo" for r in (m, lookup[m["pair"]])]
        keys.extend(r["key"] for r in members)
        icons = "".join(f'<img width="64" height="64" alt="{escape(r["name"])}" '
                        f'src="data:image/png;base64,{r["png"]}">' for r in members)
        body.append(f'<section><h2>{label}<small>{len(members):02d}</small></h2>'
                    f'<div>{icons}</div></section>')
    if sorted(keys) != sorted(lookup):
        raise RuntimeError("Duplicate or missing sprite in overview")
    return f"""<!doctype html><html lang="zh-Hans"><meta charset="utf-8">
    <style>
    *{{box-sizing:border-box}}
    body{{width:1776px;margin:0;padding:0 28px;background:#0c1118;color:#eeeae1;font:16px system-ui,sans-serif}}
    header,footer,h2,section,div{{display:flex;align-items:center;justify-content:space-between}}
    header{{height:96px;border-top:3px solid #c89755}}
    h1,h2{{margin:0;font-weight:600}}h1{{font-size:28px;letter-spacing:2px}}
    b{{font-size:16px;color:#f2c27a;letter-spacing:2px;margin-right:20px}}
    section{{height:80px;border-bottom:1px solid #283745}}
    section:nth-of-type(odd){{background:#14202e}}
    h2{{width:176px;font-size:16px;padding:0 12px}}small{{font:14px monospace;color:#8fe3d2}}
    div{{flex:1;justify-content:space-evenly;height:64px;border-left:1px solid #304255}}
    img{{display:block;image-rendering:pixelated}}
    footer{{height:48px;font-size:14px}}footer,span{{color:#b2c3d6}}
    </style>
    <header><h1><b>ToME　/　OPEN ART</b>固定神器总览</h1>
    <span>{len(keys)} 张贴图　·　{len(FAMILIES)} 类　·　64 × 64 px　·　CC0-1.0</span></header>
    {''.join(body)}
    <footer>按 Lua 图片路径统计，含构装体。弹药依次展示背包图和对应的飞行弹体。
    <span>名称与新旧对照　/　qa_artifact_refinements.html</span></footer></html>"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--board", choices=list(BATCHES), help="Print one comparison board as HTML")
    mode.add_argument("--overview", action="store_true", help="Print the entire contact sheet as HTML")
    mode.add_argument("--check", action="store_true", help="Verify the committed offline gallery")
    parser.add_argument("--source", type=Path, default=APPROVED_DIR)
    args = parser.parse_args()
    if args.board:
        print(board(args.board, args.source))
        return
    if args.source != APPROVED_DIR:
        parser.error("--source requires --board")
    if args.overview:
        print(overview())
        return
    data = review()
    encoded = json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
    template = (ROOT / "review.html.in").read_text(encoding="utf-8")
    if template.count("<!--ARTDATA-->") != 1:
        raise RuntimeError("Missing gallery data placeholder")
    payload = template.replace("<!--ARTDATA-->", encoded).encode("utf-8")
    if args.check:
        if not OUTPUT.is_file() or payload != OUTPUT.read_bytes():
            raise SystemExit("Stale gallery. Run python3 -B tools/open-art/build_artifact_review.py")
    else:
        OUTPUT.write_bytes(payload)
    print(f"{OUTPUT.name}: {len(data['items'])} sprites, {len(data['families'])} families, "
          f"{len(data['legacy'])} legacy names")


if __name__ == "__main__":
    main()
