#!/usr/bin/env python3
"""Stage the HTTPS build and its corresponding source, without publishing anything."""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

import pack
import package

ROOT = package.WEB.parent
SITE = package.OUT / 'site'
SOURCE = 'ToME4-1.7.6-OpenArt-source.tar.gz'
# The web build uses the editable game files directly. Include those exact
# inputs, plus the engines, build recipes and notices. Never archive a checkout,
# the build directory, tests' output, local environment or project history.
BUILD = """
COPYING COPYING-MEDIA CREDITS
src/bzip2/LICENSE src/utf8proc/LICENSE src/zlib/README
tests/renderer_sdl_gpu_pixel_test.c
web/shaders.py tools/renderer-shader-profile/shader_profile_probe.c
web/CMakeLists.txt web/build.sh web/deps.sh web/pack.py web/translation.py web/package.py web/public.py
web/serve.py web/standalone.js web/index.html web/style.css web/offline-worker.js web/music-decoder.js web/music-worklet.js
web/platform.c web/save_clone.c web/addon_manifest.c web/vorbis.c web/renderer/webgl2_backend.c web/renderer/webgl2_backend.h
web/tests/pixels.html web/tests/web_stream_test.h web/XIPH-LICENSE.txt web/media.py web/ui.py web/ui_layout.json
web/manifest.webmanifest
tools/open-art/asset_manifest.json tools/open-art/amber/manifest.json web/amber.py web/woodcut.py
""".split()
LIB_NOTICES = ('SDL3-3.4.22/LICENSE.txt', 'SDL3_image-3.4.8/LICENSE.txt',
               'SDL3_ttf-3.2.2/LICENSE.txt', 'libpng-1.6.44/LICENSE',
               'freetype-2-13-3/LICENSE.TXT', 'freetype-2-13-3/docs/FTL.TXT')
README = """ToME4 1.7.6 • Open Art • PWA source
Unofficial GPLv3 browser port, modified December 2026.
https://github.com/yutio8888/tome4-pwa

The original game's images, music, sound files and fonts are excluded.
The static site uses separately licensed Open Art, a geometric UI, Web Audio
effects and the independent Micro Hei font. No player files are included.

Linux with Emscripten 7.0.5 active, CMake, Ninja, a host C11 compiler (cc),
Bash, Python 3.12+, curl, tar and sha256sum, from the extracted source directory

    python3 -m venv .venv
    .venv/bin/pip install Pillow==13.0.0
    source .venv/bin/activate
    ./web/build.sh
    python3 -B web/public.py --pages
    python3 -B web/serve.py

The first build downloads libraries, Open Art and a font. The exact URLs
and SHA-256 hashes are in web/deps.sh and web/media.py. Emscripten provides
libogg and libvorbis for optional local audio. Game and engine packages
can supply individual effects through the local import dialog. This source
archive includes the editable UI and effect generators. No Git checkout needed.

Retain the notices in COPYING, COPYING-MEDIA, CREDITS, web/XIPH-LICENSE.txt,
game/thirdparty, third-party and the source distributions. The Open Art license
and credits are in game/modules/tome/data/gfx/open_art. Each asset is credited
in tools/open-art/asset_manifest.json. The pack and its graphics sources are
available from https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-v1
The build verifies the Amber Twilight base supplement (GPL-3.0-only).
Its SHA-256 values and replacements are in tools/open-art/amber/manifest.json.
Get its artwork, original sheets, prompts and the complete offline compiler at
https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-amber-v1
The default Web edition is Vermilion Woodcut B 1.7. Its pinned archive,
per-image hashes, full license and credits, original sheets and compiler are at
https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-woodcut-b-v1.7
See web/woodcut.py for the exact digest and image validation rules.
Portions of this software are copyright © The FreeType Project
(https://freetype.org/). All rights reserved.

The supplemental Chinese translation in bundled/tome-chn-mod is the
unmodified runtime Lua from chn-mod v0.3.24, copyright (C) 2026 yutio888,
GPL v3 or later. See COPYING and https://github.com/yutio8888/tome4-chn-mod/releases/tag/v0.3.24
The build verifies the archive and the source files with web/translation.py.
"""


def native_sources():
    # Only allow inputs used by this build's compile jobs, including headers.
    deps = subprocess.check_output(['ninja', '-C', package.OUT, '-t', 'deps'], text=True)
    prefix = '    ' + str(ROOT) + '/'
    sources = {line[len(prefix):] for line in deps.splitlines()
               if line.startswith(prefix + 'src/')}
    if not {'src/main.c', 'src/core_lua.c', 'src/lua/lvm.c'} <= sources:
        raise ValueError('Missing compiler dependency log. Run a full ./web/build.sh first.')
    if any(Path(name).suffix not in {'.h', '.hpp', '.c', '.cpp'} for name in sources):
        raise ValueError('Unexpected native dependency type.')
    return sources


def source_archive(target):
    names = set(BUILD) | native_sources() | {
        'web/' + js for js in package.SCRIPTS if js != 'tome.js'}
    # Only code and notices belong in the source download. Recompute all
    # runtime bytes, including generated UI, before offering a rebuild.
    names.update(pack.source_files())
    version = hashlib.sha256()
    manifest = json.loads((SITE / 'assets.json').read_bytes())
    entries = []
    with tempfile.TemporaryDirectory() as work:
        for rel, data in pack.inputs(Path(work)):
            entries.append([rel, len(data)])
            version.update(rel.encode() + b'\0')
            version.update(data)
        for item in Path(work).iterdir():
            if item.read_bytes() != (SITE / item.name).read_bytes():
                raise ValueError('Rebuild changed web media: ' + item.name)
    if version.hexdigest() != manifest['version'] or entries != manifest['files']:
        raise ValueError('Game data changed. Rebuild the site before staging.')
    with target.open('wb') as raw, gzip.GzipFile(filename='', mode='wb', fileobj=raw,
                                                compresslevel=6, mtime=0) as stream, \
            tarfile.open(fileobj=stream, mode='w|') as archive:
        def add(name, data):
            member = tarfile.TarInfo(package.TITLE + '/' + name)
            member.size = len(data)
            member.mode = 0o755 if name.endswith('.sh') else 0o644
            archive.addfile(member, io.BytesIO(data))

        add('README.txt', README.encode())
        for name, content in pack.translation.files().items():
            add(name, content)
        for name in sorted(names):
            src = ROOT / name
            if src.resolve() != src or not src.is_file():
                raise ValueError(f'Missing or linked source input: {name}')
            if name.startswith('web/') and src.name in package.CACHE_FILES:
                expected = src.read_bytes()
                if src.name == 'index.html':
                    expected = package.versioned_page(SITE, expected.decode()).encode()
                if expected != (SITE / src.name).read_bytes():
                    raise ValueError(f'Rebuild site after editing {name}')
            content = src.read_bytes()
            if b'\0' in content:
                raise ValueError('Expected source text: ' + name)
            add(name, content)
        for name in LIB_NOTICES:
            add('third-party/' + name, (ROOT / 'build/deps/web/src' / name).read_bytes())


def test_page(template):
    link = f'<a href="{SOURCE}" download>本版源码</a>'
    for old, new in (
        ('<title>ToME4 · Open Art</title>', '<title>ToME4 · Open Art 网页公开测试</title>'),
        ('<div class="start-actions">', '<div class="start-actions">\n        ' + link),
        ('<footer>', '<footer>' + link + '\n      '),
        ('网页版自带 Open Art 图块，支持本地单机游玩。',
         '这是非官方网页测试版，默认使用 Open Art「朱墨木刻 B 1.7」。游戏在本机运行，存档保存在当前浏览器。'),
    ):
        if template.count(old) != 1:
            raise ValueError(f'Unexpected site template near {old}')
        template = template.replace(old, new)
    return template


def stage():
    package.check_site(SITE)
    out = package.OUT / 'public'
    out.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        site = Path(tmp) / 'release'
        site.mkdir()
        for name in package.CACHE_FILES:
            shutil.copyfile(SITE / name, site / name)
        source_archive(site / SOURCE)
        page = site / 'index.html'
        template = test_page(page.read_text(encoding='utf-8'))
        page.write_text(package.versioned_page(site, template), encoding='utf-8')
        # The optional source download must not be installed with the game.
        (site / 'offline-worker.js').write_text(package.offline_worker(site), encoding='utf-8')
        files = (*package.FILES, SOURCE)
        hashes = {f: hashlib.sha256((site / f).read_bytes()).hexdigest() for f in files}
        checks = ''.join(f'{value}  {name}\n' for name, value in hashes.items())
        release = hashlib.sha256(checks.encode()).hexdigest()[:16]
        dest = out / release
        if dest.exists():
            if {p.name for p in dest.iterdir()} != set(files) or any(
                    (site / f).read_bytes() != (dest / f).read_bytes() for f in files):
                raise ValueError('Changed staging directory. Refusing to overwrite it.')
        else:
            site.rename(dest)
        (out / (release + '.sha256')).write_text(checks, encoding='ascii')
        return dest


def pages_archive(site, output):
    # Publish the extracted contents at a branch root (or docs/). No build
    # runner, subdirectory rewrite rule or custom HTTP header is required.
    with zipfile.ZipFile(output, 'w') as archive:
        package.add_member(archive, '.nojekyll', b'')
        for name in (*package.FILES, SOURCE):
            package.add_member(archive, name, (site / name).read_bytes())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--pages', action='store_true', help='Also prepare the static GitHub Pages ZIP')
    args = parser.parse_args()
    staged = stage()
    print(staged.relative_to(ROOT))
    if args.pages:
        output = package.OUT / (package.TITLE + '-pages.zip')
        tmp = output.with_suffix('.zip.tmp')
        pages_archive(staged, tmp)
        tmp.replace(output)
        digest = hashlib.sha256(output.read_bytes()).hexdigest()
        output.with_suffix('.sha256').write_text(digest + '  ' + output.name + '\n', encoding='ascii')
        print(output.relative_to(ROOT))
