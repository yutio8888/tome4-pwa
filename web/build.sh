#!/usr/bin/env bash
# Run from anywhere. Keep all outputs out of the native engine's tree.
set -euo pipefail
cd "$(dirname "$0")/.."
site=build/web/site
case "${1:-}" in
    --assets) ;;
    "")
        if ! command -v emcc >/dev/null && [[ -f build/deps/web/env.sh ]]; then
            source build/deps/web/env.sh
        fi
        if ! command -v emcc >/dev/null; then
            echo 'Activate the Emscripten SDK, then run ./web/build.sh again.' >&2
            exit 1
        fi
        if [[ ! -f build/deps/web/prefix/lib/libSDL3_ttf.a ||
              ! -f build/deps/web/obj/deps.stamp ||
              web/deps.sh -nt build/deps/web/obj/deps.stamp ]]; then
            bash web/deps.sh
            touch build/deps/web/obj/deps.stamp
        fi
        emcmake cmake -S web -B build/web -G Ninja -DCMAKE_BUILD_TYPE="${WEB_CONFIG:-Release}"
        cmake --build build/web --parallel "${JOBS:-8}"
        ;;
    *) echo 'Usage: web/build.sh [--assets]' >&2; exit 2 ;;
esac
python3 -B web/pack.py --site "$site"
cp web/manifest.webmanifest web/install.js "$site/"
cp web/style.css web/app.js web/display.js web/storage.js web/characters.js web/recovery.js web/addons.js web/addon-manager.js \
    web/effects.js web/music.js web/asset-cache.js web/offline.js "$site/"
cp web/index.html "$site/"
cp COPYING "$site/COPYING.txt"
cp web/XIPH-LICENSE.txt "$site/"
cp game/modules/tome/data/gfx/open_art/LICENSE.txt "$site/OPEN-ART-LICENSE.txt"
cp game/modules/tome/data/gfx/open_art/CREDITS.txt "$site/OPEN-ART-CREDITS.txt"
cat >> "$site/OPEN-ART-CREDITS.txt" <<'EOF'

Web edition • 琥珀暮野 / Amber Twilight
ToME Open Art contributors, 2026. GNU GPL v3 only. See COPYING.txt.
534 original images (356 replacements and 178 additions). See the file
list and SHA-256 values in tools/open-art/amber/manifest.json. All other
base artwork keeps its original notices and licenses above.
Source sheets, prompts, procedural art and the offline compiler:
https://github.com/yutio8888/tome4-pwa/releases/tag/open-art-amber-v1
EOF
if [[ -s "$site/tome.wasm" && -s "$site/tome.js" ]]; then
    python3 -B web/package.py --worker-only
fi
echo 'Serve the site with python3 -B web/serve.py'
