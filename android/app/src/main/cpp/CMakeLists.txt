cmake_minimum_required(VERSION 3.22)
project(te4_android LANGUAGES C CXX)

get_filename_component(TE4_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../.." REALPATH)
set(TE4_DEPS_DIR "${TE4_ROOT}/build/deps/android-${ANDROID_ABI}"
	CACHE PATH "Prebuilt Android arm64-v8a dependencies prefix")
set(TE4_LUAJIT_DIR "${TE4_ROOT}/build/deps/luajit/android-arm64/release"
	CACHE PATH "Prebuilt Android arm64-v8a LuaJIT 2.1 prefix")

if(NOT EXISTS "${TE4_DEPS_DIR}/lib/libSDL3.so")
	message(FATAL_ERROR
		"Missing Android dependencies in ${TE4_DEPS_DIR}. "
		"Run ./utils/build-android-deps.sh first.")
endif()
if(NOT EXISTS "${TE4_LUAJIT_DIR}/lib/libluajit.a")
	message(FATAL_ERROR
		"Missing Android LuaJIT in ${TE4_LUAJIT_DIR}. "
		"Run ./utils/build-luajit.sh --target android-arm64 first.")
endif()

add_compile_options(
	"-ffile-prefix-map=${TE4_ROOT}=."
	"-ffile-prefix-map=${ANDROID_NDK}=/ndk"
)

set(TE4_COMMON_INCLUDES
	"${TE4_ROOT}/src"
	"${TE4_ROOT}/src/luasocket"
	"${TE4_ROOT}/src/fov"
	"${TE4_ROOT}/src/expat"
	"${TE4_ROOT}/src/lxp"
	"${TE4_ROOT}/src/libtcod_import"
	"${TE4_ROOT}/src/physfs"
	"${TE4_ROOT}/src/zlib"
	"${TE4_ROOT}/src/bzip2"
	"${TE4_LUAJIT_DIR}/include"
	"${TE4_DEPS_DIR}/include"
)

# Vendored static libraries (matching build/te4core.lua).
file(GLOB PHYSFS_SRCS
	"${TE4_ROOT}/src/physfs/*.c"
	"${TE4_ROOT}/src/physfs/archivers/*.c"
	"${TE4_ROOT}/src/zlib/*.c"
)
list(APPEND PHYSFS_SRCS
	"${TE4_ROOT}/src/physfs/platform/unix.c"
	"${TE4_ROOT}/src/physfs/platform/posix.c"
	"${TE4_ROOT}/src/physfs/platform/android_apk_pak.c"
)
add_library(te4_physfs STATIC ${PHYSFS_SRCS})
target_include_directories(te4_physfs PRIVATE ${TE4_COMMON_INCLUDES})
target_compile_definitions(te4_physfs PRIVATE PHYSFS_SUPPORTS_ZIP)
target_compile_options(te4_physfs PRIVATE
	-std=gnu11 -O2 -Wno-error=incompatible-pointer-types
	-Wno-error=implicit-function-declaration
)

set(LUASOCKET_SRCS
	"${TE4_ROOT}/src/luasocket/auxiliar.c"
	"${TE4_ROOT}/src/luasocket/buffer.c"
	"${TE4_ROOT}/src/luasocket/except.c"
	"${TE4_ROOT}/src/luasocket/inet.c"
	"${TE4_ROOT}/src/luasocket/io.c"
	"${TE4_ROOT}/src/luasocket/luasocket.c"
	"${TE4_ROOT}/src/luasocket/options.c"
	"${TE4_ROOT}/src/luasocket/select.c"
	"${TE4_ROOT}/src/luasocket/tcp.c"
	"${TE4_ROOT}/src/luasocket/timeout.c"
	"${TE4_ROOT}/src/luasocket/udp.c"
	"${TE4_ROOT}/src/luasocket/usocket.c"
	"${TE4_ROOT}/src/luasocket/mime.c"
)
add_library(te4_luasocket STATIC ${LUASOCKET_SRCS})
target_include_directories(te4_luasocket PRIVATE ${TE4_COMMON_INCLUDES})
target_compile_options(te4_luasocket PRIVATE -std=gnu11 -O2)

function(te4_add_c_lib name pattern)
	file(GLOB srcs "${pattern}")
	add_library(${name} STATIC ${srcs})
	target_include_directories(${name} PRIVATE ${TE4_COMMON_INCLUDES})
	target_compile_options(${name} PRIVATE
		-std=gnu11 -O2 -Wno-error=incompatible-pointer-types
	)
endfunction()

te4_add_c_lib(te4_fov "${TE4_ROOT}/src/fov/*.c")
te4_add_c_lib(te4_lpeg "${TE4_ROOT}/src/lpeg/*.c")
te4_add_c_lib(te4_luaprofiler "${TE4_ROOT}/src/luaprofiler/*.c")
te4_add_c_lib(te4_tcodimport "${TE4_ROOT}/src/libtcod_import/*.c")
te4_add_c_lib(te4_expat "${TE4_ROOT}/src/expat/*.c")
target_compile_definitions(te4_expat PRIVATE HAVE_MEMMOVE)
te4_add_c_lib(te4_lxp "${TE4_ROOT}/src/lxp/*.c")
te4_add_c_lib(te4_luamd5 "${TE4_ROOT}/src/luamd5/*.c")
te4_add_c_lib(te4_luazlib "${TE4_ROOT}/src/lzlib/*.c")
te4_add_c_lib(te4_bzip "${TE4_ROOT}/src/bzip2/*.c")
add_library(te4_utf8proc STATIC "${TE4_ROOT}/src/utf8proc/utf8proc.c")
target_include_directories(te4_utf8proc PRIVATE ${TE4_COMMON_INCLUDES})
target_compile_options(te4_utf8proc PRIVATE -std=gnu11 -O2)

file(GLOB WFC_SRCS "${TE4_ROOT}/src/wfc/*.cpp")
add_library(te4_wfc STATIC ${WFC_SRCS})
target_include_directories(te4_wfc PRIVATE ${TE4_COMMON_INCLUDES})
target_compile_options(te4_wfc PRIVATE -std=c++11 -O3)

# Imported prebuilt SDL3 shared library.
add_library(SDL3::SDL3 SHARED IMPORTED)
set_target_properties(SDL3::SDL3 PROPERTIES
	IMPORTED_LOCATION "${TE4_DEPS_DIR}/lib/libSDL3.so"
	INTERFACE_INCLUDE_DIRECTORIES "${TE4_DEPS_DIR}/include"
)

# Full T-Engine4 shared library loaded by SDLActivity (libmain.so).
file(GLOB TE4_CORE_SRCS
	"${TE4_ROOT}/src/*.c"
	"${TE4_ROOT}/src/renderer/*.c"
	"${TE4_ROOT}/src/renderer/compat/*.c"
	"${TE4_ROOT}/src/renderer_compat/*.c"
	"${TE4_ROOT}/src/renderer/backend/sdl_gpu/*.c"
)
list(REMOVE_ITEM TE4_CORE_SRCS "${TE4_ROOT}/src/glew.c")
list(APPEND TE4_CORE_SRCS
	"${TE4_ROOT}/src/renderer/backend/opengl/opengl_legacy_cache.c"
)

add_library(main SHARED ${TE4_CORE_SRCS})
target_include_directories(main PRIVATE ${TE4_COMMON_INCLUDES})
target_compile_definitions(main PRIVATE
	TE4_RENDERER_HAS_NATIVE_GL=0
	TE4_ANDROID_NATIVE_ABI_VERSION=1
	TE4_USE_LUAJIT=1
	TE4_LUAJIT_UPSTREAM_COMMIT=1edc3e52b67eaf6ce5f809be8e17d6862594b8bc
	TE4_LUAJIT_UPSTREAM_SHORT=1edc3e52
	TE4CORE_VERSION=17
	TENGINE_HOME_PATH=".t-engine"
	_DEFAULT_VIDEOMODE_FLAGS_=SDL_HWSURFACE|SDL_DOUBLEBUF
)
target_compile_options(main PRIVATE
	-std=gnu11 -O3 -Wno-error=incompatible-pointer-types
)
target_link_options(main PRIVATE -Wl,-z,max-page-size=16384)
target_link_libraries(main PRIVATE
	te4_physfs
	"${TE4_LUAJIT_DIR}/lib/libluajit.a"
	te4_fov
	te4_luasocket
	te4_luaprofiler
	te4_lpeg
	te4_tcodimport
	te4_lxp
	te4_expat
	te4_luamd5
	te4_luazlib
	te4_bzip
	te4_wfc
	te4_utf8proc
	SDL3::SDL3
	"${TE4_DEPS_DIR}/lib/libSDL3_image.a"
	"${TE4_DEPS_DIR}/lib/libSDL3_ttf.a"
	"${TE4_DEPS_DIR}/lib/libfreetype.a"
	"${TE4_DEPS_DIR}/lib/libpng.a"
	"${TE4_DEPS_DIR}/lib/libopenal.a"
	"${TE4_DEPS_DIR}/lib/libvorbisfile.a"
	"${TE4_DEPS_DIR}/lib/libvorbis.a"
	"${TE4_DEPS_DIR}/lib/libogg.a"
	"${TE4_DEPS_DIR}/lib/libshaderc.a"
	OpenSLES
	android
	log
	m
	dl
	z
)
