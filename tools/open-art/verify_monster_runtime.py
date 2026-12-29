"""Exercise the selected Open Art pack with a local Linux TEngine and Xvfb."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from mod_monsters import ALIASES, ROOT, ROSTER

REPO = ROOT.parents[2]
DATA = Path("game/modules/tome/data")
PACK = "/data/gfx/open_art/"
DIRECT = {f"npc/{k}.png": info for k, info in ROSTER.items()}
EXPECTED = {p: p for p in DIRECT} | ALIASES
NON_NPC = {
    ("Animated Sword", "invis.png"),
    ("Distorted Animated Sword", "object/artifact/distorted_animated_sword.png"),
    ("Spacial Disturbance", "invis.png"),
    ("animated mummy wrappings", "object/mummy_wrappings.png"),
    ("old vats", "invis.png"),
    ("Melinda", "terrain/woman_naked_altar.png"),
    ("Melinda", "player/cornac_female_redhair.png"),
}


def exclude(directory, names):
    path = Path(directory).relative_to(REPO)
    skip = {".git", "music", "cc0_poc", "__pycache__"}
    if path == DATA / "gfx":
        skip.update({"shockbolt", "effects", "talents", "class-icons"})
        skip.update(name for name in names if name.startswith("ts-gfx-"))
    if path == Path("game/modules"):
        skip.update({"example", "example_realtime"})
    if path == Path("game/addons"):
        skip.update(names)
    return skip


def inject(file, anchor, replacement):
    text = file.read_text(encoding="utf-8")
    if text.count(anchor) != 1:
        raise ValueError(f"Update the test hook for {file.name}")
    file.write_text(text.replace(anchor, replacement), encoding="utf-8")


def install_probe(work):
    for part in ("bootstrap", "game"):
        shutil.copytree(REPO / part, work / part, ignore=exclude)
    shutil.copy2(REPO / "t-engine", work / "t-engine")
    files = sorted({"/data/" + path.relative_to(work / DATA).as_posix()
                    for glob in ("general/npcs/**/*.lua", "general/encounters/*-npcs.lua",
                                 "zones/**/npcs.lua", "zones/**/npcs/*.lua")
                    for path in (work / DATA).glob(glob)})
    code = (ROOT / "probe.lua").read_text(encoding="utf-8")
    code = code.replace("--[[FILES]]", ", ".join(map(json.dumps, files)))
    code = code.replace("--[[REQUESTS]]", ", ".join(map(json.dumps, sorted(EXPECTED))))
    inject(work / "game/loader/init.lua", "\nload(...)\n",
           '\nload("te4", "LATEST", "tome", "art-test", true)\n')
    inject(work / "game/engines/default/engine/init.lua", "util.showMainMenu(true)",
           "assert(config.settings.disable_all_connectivity)\nutil.showMainMenu(true)\n" + code)
    return set(files)


def validate(lines, renderer, files):
    backend = {"sdl_gpu": "sdl-gpu", "opengl": "opengl-legacy"}[renderer]
    if not any(line.startswith("[RENDERER] active backend: " + backend + " ") for line in lines):
        raise RuntimeError(f"{renderer} did not become active")
    actors, images, choices, lists, other = set(), set(), set(), set(), set()
    complete = False
    for line in lines:
        if line.startswith(("Lua Error:", "OA_FAIL")) or ("[OPEN_ART MISS]" in line and "npc/" in line):
            raise RuntimeError(line)
        kind, *fields = line.split("\t")
        if kind == "OA_ACTOR":
            path, height, offset, base = fields
            h = DIRECT[path]["height"] // 64
            if (int(height), int(offset)) != (h, 1-h):
                raise RuntimeError(f"{path} has unexpected placement {height}, {offset}")
            if base.startswith("npc/") and base not in DIRECT and ALIASES.get(base) != path:
                raise RuntimeError(f"Check pre-resolver path {base} for {path}")
            actors.add(path)
        elif kind == "OA_CHOICE":
            path, name = fields
            if DIRECT[path]["height"] != 64:
                raise RuntimeError(f"Unexpected random appearance {name} {path}")
            choices.add((name, path))
        elif kind == "OA_OTHER":
            path, name = fields
            other.add((name, path))
        elif kind == "OA_IMAGE":
            path, loaded, w, h = fields
            target = EXPECTED[path]
            if loaded != PACK + target or (int(w), int(h)) != (64, DIRECT[target]["height"]):
                raise RuntimeError(f"{path} loaded as {loaded} ({w}x{h})")
            images.add(path)
        elif kind == "OA_LIST":
            lists.add(tuple(fields))
        elif kind == "OA_DONE":
            complete = fields == [str(len(files)), str(len(EXPECTED))]
    if not complete or images != EXPECTED.keys():
        raise RuntimeError(f"Probe stopped early after {len(images)} images")
    if {p for p, flag in lists if flag == "-"} != files or len(lists) != len(files) + 8:
        raise RuntimeError(f"Unexpected NPC list coverage ({len(lists)} visits)")
    expected_actors = {k for k, info in DIRECT.items() if info["type"] != "other"}
    if actors != expected_actors or other != NON_NPC or len(choices) != 13:
        raise RuntimeError(f"Check roster {actors ^ expected_actors}, non-NPC images "
                           f"{other ^ NON_NPC}, random choices {len(choices)}")
    tall = sum(DIRECT[p]["height"] == 128 for p in actors)
    print(f"{renderer} passed: {len(lists)} lists and variants, {len(actors)} NPC paths "
          f"({tall} tall), {len(choices)} random choices, {len(DIRECT)} direct images "
          f"and {len(ALIASES)} aliases.", flush=True)


def run(renderer, home, work, files):
    config = home / ".t-engine/4.0/settings"
    config.mkdir(parents=True)
    (config / "tome.gfx.cfg").write_text(
        'tome.gfx = {tiles="open_art", size="64x64", tiles_custom_dir="", '
        'tiles_custom_moddable=false, tiles_custom_adv=false}\n')
    (config / "disable_all_connectivity.cfg").write_text(
        "disable_all_connectivity = true\nallow_online_events = false\n"
        "upload_charsheet = false\ndisable_discord = true\naudio.enable = false\n"
        'window.size = "1260x780 Windowed"\n')
    env = dict(os.environ, HOME=str(home), XDG_CACHE_HOME=str(home / "cache"),
               XDG_DATA_HOME=str(home / "share"), XDG_CONFIG_HOME=str(home / "cfg"),
               XDG_RUNTIME_DIR=str(home), ALSOFT_DRIVERS="null", SDL_AUDIODRIVER="dummy",
               SDL_VIDEO_DRIVER="x11", SDL_VIDEODRIVER="x11", LIBGL_ALWAYS_SOFTWARE="1",
               LP_NUM_THREADS="4")
    args = ["xvfb-run", "-a", "-s", "-screen 0 1280x800x24 -nolisten tcp",
            "timeout", "-k", "2", "65", "./t-engine", "--renderer=" + renderer,
            "--no-web", "--no-steam", "--flush-stdout"]
    result = subprocess.run(args, cwd=work, env=env, timeout=80,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    lines = result.stdout.decode(errors="replace").splitlines()
    try:
        result.check_returncode()
        validate(lines, renderer, files)
    except Exception:
        print("\n".join(line for line in lines if line.startswith(("OA_FAIL", "Lua Error:", "[RENDERER] active"))))
        print("\n".join(lines[-12:]))
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--renderer", choices=("sdl_gpu", "opengl", "both"), default="both")
    choice = parser.parse_args().renderer
    with TemporaryDirectory(prefix="te4-npc-test-", dir="/tmp") as tmp:
        work = Path(tmp) / "repo"
        scripts = install_probe(work)
        for backend in (("sdl_gpu", "opengl") if choice == "both" else (choice,)):
            home = Path(tmp) / backend
            home.mkdir(mode=0o700)
            run(backend, home, work, scripts)
