#!/usr/bin/env bash
# Build only the browser dependencies. Keep the desktop SDK and builds untouched.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
base="$root/build/deps/web"
prefix="$base/prefix"
jobs="${JOBS:-8}"
mkdir -p "$base"/{archive,src,obj} "$prefix"
for tool in emcc emcmake cmake ninja; do
    command -v "$tool" > /dev/null || { echo "Missing $tool. Activate Emscripten first." >&2; exit 1; }
done

unpack() {
    local name="$1" url="$2" hash="$3"
    local archive="$base/archive/$name.tar.gz" src="$base/src/$name"
    if [[ ! -f "$archive" ]]; then
        curl -fSL --retry 3 --connect-timeout 20 -o "$archive.part" "$url"
        mv "$archive.part" "$archive"
    fi
    echo "$hash  $archive" | sha256sum --check -
    if [[ ! -f "$src/.source-$hash" ]]; then
        mkdir -p "$src"
        tar -xzf "$archive" -C "$src" --strip-components=1
        touch "$src/.source-$hash"
    fi
}

unpack SDL3-3.4.22 https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22.tar.gz \
    60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427
unpack SDL3_image-3.4.8 https://github.com/libsdl-org/SDL_image/releases/download/release-3.4.8/SDL3_image-3.4.8.tar.gz \
    e8223b424bc7541cf84ffff5cf7e4f24ec3711c60462cb1bd6dc1d7bd7f25477
unpack SDL3_ttf-3.2.2 https://github.com/libsdl-org/SDL_ttf/releases/download/release-3.2.2/SDL3_ttf-3.2.2.tar.gz \
    63547d58d0185c833213885b635a2c0548201cc8f301e6587c0be1a67e1e045d
unpack freetype-2-13-3 https://github.com/freetype/freetype/archive/refs/tags/VER-2-13-3.tar.gz \
    bc5c898e4756d373e0d991bab053036c5eb2aa7c0d5c67e8662ddc6da40c4103
unpack libpng-1.6.44 https://github.com/pnggroup/libpng/archive/refs/tags/v1.6.44.tar.gz \
    0ef5b633d0c65f780c4fced27ff832998e71478c13b45dfb6e94f23a82f64f7c

build_dep() {
    local src="$base/src/$1" obj="$base/obj/$1"
    shift
    emcmake cmake -S "$src" -B "$obj" -G Ninja \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_PREFIX_PATH="$prefix" -DPKG_CONFIG_EXECUTABLE=/bin/false \
        "$@"
    cmake --build "$obj" --parallel "$jobs"
    cmake --install "$obj"
}

# Emscripten's time.h defines CLOCK_MONOTONIC_RAW (4), but its WASI
# clock_gettime rejects that id. SDL's Unix timer then uses gettimeofday
# and redraws stop on a backwards wall-clock correction. Select the
# supported CLOCK_MONOTONIC path just for this web timer translation unit.
cat > "$base/obj/sdl-clock.h" <<'EOF'
#include <time.h>
#undef CLOCK_MONOTONIC_RAW
EOF
cat > "$base/obj/sdl-clock.cmake" <<'EOF'
set_source_files_properties(src/timer/unix/SDL_systimer.c PROPERTIES
    SKIP_PRECOMPILE_HEADERS ON
    COMPILE_OPTIONS "-include;${CMAKE_CURRENT_LIST_DIR}/sdl-clock.h")
EOF
build_dep SDL3-3.4.22 -DCMAKE_PROJECT_INCLUDE="$base/obj/sdl-clock.cmake" \
    -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_PTHREADS=OFF \
    -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
    -DSDL_CAMERA=OFF -DSDL_AUDIO=OFF -DSDL_GPU=OFF -DSDL_OPENGLES=ON
build_dep freetype-2-13-3 -DFT_DISABLE_ZLIB=ON -DFT_DISABLE_BZIP2=ON \
    -DFT_DISABLE_PNG=ON -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON
build_dep SDL3_image-3.4.8 -DSDL3_DIR="$prefix/lib/cmake/SDL3" \
    -DSDLIMAGE_DEPS_SHARED=OFF -DSDLIMAGE_VENDORED=OFF -DSDLIMAGE_BACKEND_STB=ON \
    -DSDLIMAGE_AVIF=OFF -DSDLIMAGE_JXL=OFF -DSDLIMAGE_TIF=OFF -DSDLIMAGE_WEBP=OFF \
    -DSDLIMAGE_SAMPLES=OFF -DSDLIMAGE_TESTS=OFF
build_dep SDL3_ttf-3.2.2 -DSDL3_DIR="$prefix/lib/cmake/SDL3" \
    -DSDLTTF_VENDORED=OFF -DSDLTTF_HARFBUZZ=OFF -DSDLTTF_PLUTOSVG=OFF \
    -DSDLTTF_SAMPLES=OFF -DSDLTTF_TESTS=OFF \
    -DFREETYPE_LIBRARY="$prefix/lib/libfreetype.a" \
    -DFREETYPE_INCLUDE_DIRS="$prefix/include/freetype2"
