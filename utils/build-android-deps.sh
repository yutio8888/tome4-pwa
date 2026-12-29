#!/usr/bin/env bash
set -euo pipefail

# Cross-compile Android arm64-v8a (API 28) native dependencies for T-Engine4.
# All downloads, scratch builds, and installed prefixes live under build/deps/
# (gitignored).  Idempotent by default: existing installed libs are skipped
# unless FORCE=1 is set.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ABI="${ANDROID_ABI:-arm64-v8a}"
API="${ANDROID_API:-28}"
STL="${ANDROID_STL:-c++_shared}"
JOBS="${JOBS:-$(nproc)}"
FORCE="${FORCE:-0}"
STAGE="${STAGE:-all}" # render | audio | shaderc | all

NDK="${ANDROID_NDK_HOME:-}"
if [[ -z "${NDK}" && -n "${ANDROID_HOME:-}" && -d "${ANDROID_HOME}/ndk" ]]; then
	NDK="$(ls -1d "${ANDROID_HOME}"/ndk/* 2>/dev/null | sort -V | tail -n 1 || true)"
fi
if [[ -z "${NDK}" || ! -d "${NDK}" ]]; then
	echo "error: ANDROID_NDK_HOME is not set or missing" >&2
	exit 1
fi

TOOLCHAIN="${NDK}/build/cmake/android.toolchain.cmake"
DEPS_ROOT="${REPO_ROOT}/build/deps"
SRC_DIR="${DEPS_ROOT}/src"
TAR_DIR="${DEPS_ROOT}/tarballs"
BLD_DIR="${DEPS_ROOT}/build-android-${ABI}"
PREFIX="${DEPS_ROOT}/android-${ABI}"

SDL3_VER="3.4.22"
SDL3_IMAGE_VER="3.4.8"
SDL3_TTF_VER="3.2.2"
FREETYPE_VER="2-13-3"
LIBPNG_VER="1.6.44"
LIBOGG_VER="1.3.5"
LIBVORBIS_VER="1.3.7"
OPENAL_VER="1.24.2"

mkdir -p "${SRC_DIR}" "${TAR_DIR}" "${BLD_DIR}" "${PREFIX}/lib" "${PREFIX}/include"

STAGE_FORCE="${FORCE}"
SDL3_PATCH="${SCRIPT_DIR}/patches/sdl3-${SDL3_VER}-vulkan-surface-recreate-swapchain.patch"
SDL3_COMPAT_PATCH="${SCRIPT_DIR}/patches/sdl3-${SDL3_VER}-vulkan-android-compat-features.patch"
SDL3_PATCH_SHA="$(sha256sum "${SDL3_PATCH}" | awk '{print $1}')"
SDL3_COMPAT_PATCH_SHA="$(sha256sum "${SDL3_COMPAT_PATCH}" | awk '{print $1}')"
RENDER_STAMP="abi=${ABI} api=${API} stl=${STL} ndk=${NDK} sdl3=${SDL3_VER} sdl3_patch=${SDL3_PATCH_SHA} sdl3_compat_patch=${SDL3_COMPAT_PATCH_SHA} img=${SDL3_IMAGE_VER} ttf=${SDL3_TTF_VER} ft=${FREETYPE_VER} png=${LIBPNG_VER} prefixmap=1"
AUDIO_STAMP="abi=${ABI} api=${API} stl=${STL} ndk=${NDK} ogg=${LIBOGG_VER} vorbis=${LIBVORBIS_VER} oal=${OPENAL_VER} prefixmap=1"
SHADERC_STAMP="abi=${ABI} api=${API} stl=${STL} ndk=${NDK} prefixmap=1"

stage_begin() {
	local stage="$1"
	local stamp_val="$2"
	local stamp_file="${PREFIX}/.te4-deps-stamp-${stage}"

	STAGE_FORCE="${FORCE}"
	if [[ ! -f "${stamp_file}" || "$(cat "${stamp_file}")" != "${stamp_val}" ]]; then
		echo "[deps] stage ${stage}: stamp missing or changed; rebuilding stage"
		STAGE_FORCE=1
	fi
}

stage_finish() {
	local stage="$1"
	local stamp_val="$2"
	echo "${stamp_val}" > "${PREFIX}/.te4-deps-stamp-${stage}"
}

fetch_and_extract() {
	local name="$1"
	local url="$2"
	local out_dir="${SRC_DIR}/${name}"
	local tarball="${TAR_DIR}/${name}.tar.gz"

	if [[ -d "${out_dir}" && "${FORCE}" != "1" ]]; then
		return 0
	fi
	if [[ ! -f "${tarball}" || "${FORCE}" == "1" ]]; then
		echo "[deps] downloading ${name} from ${url}"
		curl -fL --retry 3 --retry-delay 2 -o "${tarball}.tmp" "${url}"
		mv "${tarball}.tmp" "${tarball}"
	fi
	echo "[deps] extracting ${name}"
	rm -rf "${out_dir}" "${out_dir}.tmp"
	mkdir -p "${out_dir}.tmp"
	tar -xzf "${tarball}" -C "${out_dir}.tmp" --strip-components=1
	mv "${out_dir}.tmp" "${out_dir}"
}

cmake_build() {
	local name="$1"
	local marker="$2"
	shift 2
	local sdir="${SRC_DIR}/${name}"
	local bdir="${BLD_DIR}/${name}"

	if [[ -f "${marker}" && "${STAGE_FORCE}" != "1" ]]; then
		echo "[deps] ${name}: already installed (${marker})"
		return 0
	fi
	echo "[deps] building ${name} (${ABI}, android-${API}, ${STL})"
	rm -rf "${bdir}"
	cmake -S "${sdir}" -B "${bdir}" -G Ninja \
		-DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN}" \
		-DANDROID_ABI="${ABI}" \
		-DANDROID_PLATFORM="android-${API}" \
		-DANDROID_STL="${STL}" \
		-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="${PREFIX}" \
		-DCMAKE_FIND_ROOT_PATH="${PREFIX}" \
		-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY \
		-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
		-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON \
		-DCMAKE_C_FLAGS="-ffile-prefix-map=${SRC_DIR}=/src -ffile-prefix-map=${NDK}=/ndk" \
		-DCMAKE_CXX_FLAGS="-ffile-prefix-map=${SRC_DIR}=/src -ffile-prefix-map=${NDK}=/ndk" \
		-DCMAKE_PREFIX_PATH="${PREFIX}" \
		-DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
		-DPKG_CONFIG_EXECUTABLE=/bin/false \
		"$@"
	cmake --build "${bdir}" -j "${JOBS}"
	cmake --install "${bdir}"
}

build_shaderc() {
	local marker="${PREFIX}/lib/libshaderc.a"
	local proj="${BLD_DIR}/shaderc-proj"
	local obj_out="${BLD_DIR}/shaderc-obj"
	local libs_out="${BLD_DIR}/shaderc-libs"

	if [[ -f "${marker}" && "${STAGE_FORCE}" != "1" ]]; then
		echo "[deps] shaderc: already installed (${marker})"
		return 0
	fi
	echo "[deps] building NDK shaderc (${ABI}, android-${API}, ${STL})"
	rm -rf "${proj}" "${obj_out}" "${libs_out}" "${BLD_DIR}/shaderc-include"
	mkdir -p "${proj}/jni" "${obj_out}" "${libs_out}"
	cat > "${proj}/jni/Application.mk" <<EOF
APP_ABI := ${ABI}
APP_PLATFORM := android-${API}
APP_STL := ${STL}
APP_OPTIM := release
APP_CFLAGS := -ffile-prefix-map=${NDK}=/ndk
APP_CPPFLAGS := -ffile-prefix-map=${NDK}=/ndk
EOF
	"${NDK}/ndk-build" -j "${JOBS}" \
		NDK_PROJECT_PATH="${proj}" \
		APP_BUILD_SCRIPT="${NDK}/sources/third_party/shaderc/Android.mk" \
		NDK_APPLICATION_MK="${proj}/jni/Application.mk" \
		NDK_OUT="${obj_out}" \
		NDK_LIBS_OUT="${libs_out}" \
		libshaderc_combined
	cp "${libs_out}/${STL}/${ABI}/libshaderc.a" "${PREFIX}/lib/libshaderc.a"
	rm -rf "${PREFIX}/include/shaderc"
	cp -r "${NDK}/sources/third_party/shaderc/libshaderc/include/shaderc" "${PREFIX}/include/shaderc"
}

want_stage() {
	[[ "${STAGE}" == "all" || "${STAGE}" == "$1" ]]
}

if want_stage render; then
	stage_begin render "${RENDER_STAMP}"
	fetch_and_extract "libpng-${LIBPNG_VER}" \
		"https://github.com/pnggroup/libpng/archive/refs/tags/v${LIBPNG_VER}.tar.gz"
	fetch_and_extract "freetype-${FREETYPE_VER}" \
		"https://github.com/freetype/freetype/archive/refs/tags/VER-${FREETYPE_VER}.tar.gz"
	if [[ "${STAGE_FORCE}" -eq 1 ]]; then
		rm -rf "${SRC_DIR}/SDL3-${SDL3_VER}"
	fi
	fetch_and_extract "SDL3-${SDL3_VER}" \
		"https://github.com/libsdl-org/SDL/releases/download/release-${SDL3_VER}/SDL3-${SDL3_VER}.tar.gz"
	if ! patch -d "${SRC_DIR}/SDL3-${SDL3_VER}" -p1 -R --dry-run -s < "${SDL3_PATCH}" >/dev/null 2>&1; then
		echo "[deps] applying $(basename "${SDL3_PATCH}") to SDL3-${SDL3_VER}"
		patch -d "${SRC_DIR}/SDL3-${SDL3_VER}" -p1 --forward < "${SDL3_PATCH}"
	fi
	if ! patch -d "${SRC_DIR}/SDL3-${SDL3_VER}" -p1 -R --dry-run -s < "${SDL3_COMPAT_PATCH}" >/dev/null 2>&1; then
		echo "[deps] applying $(basename "${SDL3_COMPAT_PATCH}") to SDL3-${SDL3_VER}"
		patch -d "${SRC_DIR}/SDL3-${SDL3_VER}" -p1 --forward < "${SDL3_COMPAT_PATCH}"
	fi
	fetch_and_extract "SDL3_image-${SDL3_IMAGE_VER}" \
		"https://github.com/libsdl-org/SDL_image/releases/download/release-${SDL3_IMAGE_VER}/SDL3_image-${SDL3_IMAGE_VER}.tar.gz"
	fetch_and_extract "SDL3_ttf-${SDL3_TTF_VER}" \
		"https://github.com/libsdl-org/SDL_ttf/releases/download/release-${SDL3_TTF_VER}/SDL3_ttf-${SDL3_TTF_VER}.tar.gz"

	cmake_build "libpng-${LIBPNG_VER}" "${PREFIX}/lib/libpng.a" \
		-DPNG_SHARED=OFF -DPNG_STATIC=ON -DPNG_TESTS=OFF -DPNG_TOOLS=OFF

	cmake_build "freetype-${FREETYPE_VER}" "${PREFIX}/lib/libfreetype.a" \
		-DBUILD_SHARED_LIBS=OFF \
		-DFT_DISABLE_ZLIB=FALSE \
		-DFT_DISABLE_BZIP2=TRUE \
		-DFT_DISABLE_PNG=TRUE \
		-DFT_DISABLE_HARFBUZZ=TRUE \
		-DFT_DISABLE_BROTLI=TRUE

	cmake_build "SDL3-${SDL3_VER}" "${PREFIX}/lib/libSDL3.so" \
		-DBUILD_SHARED_LIBS=ON \
		-DSDL_STATIC=OFF \
		-DSDL_SHARED=ON \
		-DSDL_TEST_LIBRARY=OFF \
		-DSDL_TESTS=OFF \
		-DSDL_EXAMPLES=OFF

	cmake_build "SDL3_image-${SDL3_IMAGE_VER}" "${PREFIX}/lib/libSDL3_image.a" \
		-DBUILD_SHARED_LIBS=OFF \
		-DSDLIMAGE_DEPS_SHARED=OFF \
		-DSDLIMAGE_VENDORED=OFF \
		-DSDLIMAGE_BACKEND_STB=ON \
		-DSDLIMAGE_BACKEND_IMAGEIO=OFF \
		-DSDLIMAGE_AVIF=OFF \
		-DSDLIMAGE_BMP=ON \
		-DSDLIMAGE_GIF=ON \
		-DSDLIMAGE_JPG=ON \
		-DSDLIMAGE_JXL=OFF \
		-DSDLIMAGE_LBM=OFF \
		-DSDLIMAGE_PCX=OFF \
		-DSDLIMAGE_PNG=ON \
		-DSDLIMAGE_PNM=OFF \
		-DSDLIMAGE_QOI=OFF \
		-DSDLIMAGE_SVG=OFF \
		-DSDLIMAGE_TGA=ON \
		-DSDLIMAGE_TIF=OFF \
		-DSDLIMAGE_WEBP=OFF \
		-DSDLIMAGE_XCF=OFF \
		-DSDLIMAGE_XPM=OFF \
		-DSDLIMAGE_XV=OFF \
		-DSDLIMAGE_SAMPLES=OFF \
		-DSDLIMAGE_TESTS=OFF

	cmake_build "SDL3_ttf-${SDL3_TTF_VER}" "${PREFIX}/lib/libSDL3_ttf.a" \
		-DBUILD_SHARED_LIBS=OFF \
		-DSDLTTF_VENDORED=OFF \
		-DSDLTTF_HARFBUZZ=OFF \
		-DSDLTTF_PLUTOSVG=OFF \
		-DSDLTTF_SAMPLES=OFF \
		-DSDLTTF_TESTS=OFF \
		-DFREETYPE_LIBRARY="${PREFIX}/lib/libfreetype.a" \
		-DFREETYPE_INCLUDE_DIRS="${PREFIX}/include/freetype2"

	# Stage SDL3 Java sources for Android Gradle integration.
	if [[ -d "${SRC_DIR}/SDL3-${SDL3_VER}/android-project/app/src/main/java" ]]; then
		rm -rf "${PREFIX}/share/sdl3-java"
		mkdir -p "${PREFIX}/share/sdl3-java"
		cp -r "${SRC_DIR}/SDL3-${SDL3_VER}/android-project/app/src/main/java/." \
			"${PREFIX}/share/sdl3-java/"
	fi
	stage_finish render "${RENDER_STAMP}"
fi

if want_stage audio; then
	stage_begin audio "${AUDIO_STAMP}"
	fetch_and_extract "libogg-${LIBOGG_VER}" \
		"https://github.com/xiph/ogg/archive/refs/tags/v${LIBOGG_VER}.tar.gz"
	fetch_and_extract "libvorbis-${LIBVORBIS_VER}" \
		"https://github.com/xiph/vorbis/archive/refs/tags/v${LIBVORBIS_VER}.tar.gz"
	fetch_and_extract "openal-soft-${OPENAL_VER}" \
		"https://github.com/kcat/openal-soft/archive/refs/tags/${OPENAL_VER}.tar.gz"

	cmake_build "libogg-${LIBOGG_VER}" "${PREFIX}/lib/libogg.a" \
		-DBUILD_SHARED_LIBS=OFF -DINSTALL_DOCS=OFF -DINSTALL_PKG_CONFIG_MODULE=OFF

	cmake_build "libvorbis-${LIBVORBIS_VER}" "${PREFIX}/lib/libvorbisfile.a" \
		-DBUILD_SHARED_LIBS=OFF \
		-DOGG_INCLUDE_DIR="${PREFIX}/include" \
		-DOGG_LIBRARY="${PREFIX}/lib/libogg.a"

	cmake_build "openal-soft-${OPENAL_VER}" "${PREFIX}/lib/libopenal.a" \
		-DLIBTYPE=STATIC \
		-DALSOFT_UTILS=OFF \
		-DALSOFT_EXAMPLES=OFF \
		-DALSOFT_TESTS=OFF \
		-DALSOFT_INSTALL_EXAMPLES=OFF \
		-DALSOFT_BACKEND_OBOE=OFF \
		-DALSOFT_BACKEND_OPENSL=ON \
		-DALSOFT_REQUIRE_OPENSL=ON \
		-DALSOFT_BACKEND_ALSA=OFF \
		-DALSOFT_BACKEND_OSS=OFF \
		-DALSOFT_BACKEND_PULSEAUDIO=OFF \
		-DALSOFT_BACKEND_PIPEWIRE=OFF \
		-DALSOFT_BACKEND_JACK=OFF \
		-DALSOFT_BACKEND_PORTAUDIO=OFF \
		-DALSOFT_BACKEND_SNDIO=OFF \
		-DALSOFT_BACKEND_SDL2=OFF \
		-DALSOFT_BACKEND_SDL3=OFF
	stage_finish audio "${AUDIO_STAMP}"
fi

if want_stage shaderc; then
	stage_begin shaderc "${SHADERC_STAMP}"
	build_shaderc
	stage_finish shaderc "${SHADERC_STAMP}"
fi

# Copy libc++_shared.so for packaging convenience.
HOST_TAG="$(ls -1 "${NDK}/toolchains/llvm/prebuilt" | head -n 1)"
CPP_SHARED="${NDK}/toolchains/llvm/prebuilt/${HOST_TAG}/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so"
if [[ "${STL}" == "c++_shared" && -f "${CPP_SHARED}" ]]; then
	cp -f "${CPP_SHARED}" "${PREFIX}/lib/libc++_shared.so"
fi

echo "[deps] done -> ${PREFIX}"
ls -lh "${PREFIX}/lib/"*.{a,so} 2>/dev/null || true
