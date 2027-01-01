cmake_minimum_required(VERSION 3.22)
project(te4_browser LANGUAGES C CXX)

if(NOT EMSCRIPTEN)
    message(FATAL_ERROR "Configure with emcmake cmake -S web ...")
endif()
get_filename_component(ROOT "${CMAKE_CURRENT_LIST_DIR}/.." REALPATH)
set(S "${ROOT}/src")
set(DEPS "${ROOT}/build/deps/web/prefix")
set(PNG "${ROOT}/build/deps/web/src/libpng-1.6.44")
if(NOT EXISTS "${DEPS}/lib/libSDL3_ttf.a")
    message(FATAL_ERROR "Run web/deps.sh with Emscripten on PATH")
endif()

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 11)
file(GLOB_RECURSE GAME_SHADERS CONFIGURE_DEPENDS
    "${ROOT}/game/modules/tome/data/gfx/shaders/*.frag"
    "${ROOT}/game/modules/tome/data/gfx/shaders/*.vert"
    "${ROOT}/game/engines/default/modules/boot/data/gfx/shaders/*.frag"
    "${ROOT}/game/engines/default/data/gfx/shaders/*.frag")
set(SHADER_LIBRARY "${CMAKE_CURRENT_BINARY_DIR}/webgl2_shaders.h")
add_custom_command(OUTPUT "${SHADER_LIBRARY}"
    COMMAND python3 -B "${CMAKE_CURRENT_LIST_DIR}/shaders.py" "${SHADER_LIBRARY}"
    DEPENDS shaders.py ${GAME_SHADERS}
        "${ROOT}/tools/renderer-shader-profile/shader_profile_probe.c"
        "${S}/renderer/shader.c" "${S}/renderer/shader.h"
        "${S}/renderer/shader_manifest.c" "${S}/renderer/shader_manifest.h"
        "${S}/renderer/shader_normalizer.c" "${S}/renderer/shader_normalizer.h"
    VERBATIM)
set_source_files_properties(renderer/webgl2_backend.c PROPERTIES OBJECT_DEPENDS "${SHADER_LIBRARY}")
include_directories(
    "${S}" "${S}/lua" "${S}/luasocket" "${S}/fov" "${S}/expat"
    "${S}/lxp" "${S}/libtcod_import" "${S}/physfs" "${S}/zlib" "${S}/bzip2"
    "${DEPS}/include" "${CMAKE_CURRENT_LIST_DIR}/renderer"
    "${PNG}" "${CMAKE_CURRENT_BINARY_DIR}")
configure_file("${PNG}/scripts/pnglibconf.h.prebuilt" pnglibconf.h COPYONLY)
add_compile_options("-ffile-prefix-map=${ROOT}=." "-Wno-error=incompatible-pointer-types")
add_compile_definitions(TE4_RENDERER_HAS_NATIVE_GL=0 TE4CORE_VERSION=17
    TENGINE_HOME_PATH=".t-engine" HAVE_UNISTD_H PHYSFS_SUPPORTS_ZIP HAVE_MEMMOVE)
file(GLOB VENDORED CONFIGURE_DEPENDS
    "${PNG}/png*.c" "${S}/bzip2/*.c" "${S}/expat/*.c" "${S}/fov/*.c" "${S}/libtcod_import/*.c"
    "${S}/lpeg/*.c" "${S}/lua/*.c" "${S}/luabitop/*.c" "${S}/luamd5/*.c"
    "${S}/luaprofiler/*.c" "${S}/lxp/*.c" "${S}/lzlib/*.c"
    "${S}/physfs/*.c" "${S}/physfs/archivers/*.c" "${S}/zlib/*.c" "${S}/wfc/*.cpp")
list(REMOVE_ITEM VENDORED "${PNG}/pngtest.c")
add_library(te4_libs STATIC ${VENDORED}
    "${S}/physfs/platform/unix.c" "${S}/physfs/platform/posix.c"
    "${S}/utf8proc/utf8proc.c" "${S}/luasocket/mime.c" "${S}/luasocket/except.c")
file(GLOB ENGINE CONFIGURE_DEPENDS
    "${S}/*.c" "${S}/renderer/*.c" "${S}/renderer/compat/*.c"
    "${S}/renderer_compat/*.c" "${CMAKE_CURRENT_LIST_DIR}/renderer/*.c")
list(REMOVE_ITEM ENGINE "${S}/glew.c" "${S}/web.c" "${S}/music.c" "${S}/discord-te4.c")
add_executable(tome ${ENGINE} platform.c save_clone.c addon_manifest.c vorbis.c "${S}/renderer/backend/opengl/opengl_legacy_cache.c")
set_source_files_properties(vorbis.c PROPERTIES COMPILE_OPTIONS "-sUSE_VORBIS=1")
target_link_libraries(tome PRIVATE te4_libs
    "${DEPS}/lib/libSDL3_image.a" "${DEPS}/lib/libSDL3_ttf.a"
    "${DEPS}/lib/libfreetype.a" "${DEPS}/lib/libSDL3.a")
set_target_properties(tome PROPERTIES SUFFIX ".js"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/site")
target_link_options(tome PRIVATE
    -sENVIRONMENT=web -sMIN_WEBGL_VERSION=2 -sMAX_WEBGL_VERSION=2
    -sSTACK_SIZE=8388608 -sINITIAL_MEMORY=201326592 -sALLOW_MEMORY_GROWTH=1
    -sUSE_VORBIS=1 -sEXPORTED_FUNCTIONS=_main,_free
    -sEXPORTED_RUNTIME_METHODS=FS,IDBFS,ENV,callMain,ccall,HEAPU8
    -sFORCE_FILESYSTEM -lidbfs.js
    $<$<CONFIG:Debug>:-sASSERTIONS=1> $<$<CONFIG:Debug>:-g2>)

# A worker owns its decoder and heap, never a second copy of the game.
# Inline Wasm so the very same worker can run from the portable HTML file.
add_executable(music-worker vorbis.c)
target_compile_definitions(music-worker PRIVATE TE4_MUSIC_ONLY)
set_target_properties(music-worker PROPERTIES SUFFIX ".js"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/site"
    LINK_DEPENDS "${CMAKE_CURRENT_LIST_DIR}/music-stream.js;${CMAKE_CURRENT_LIST_DIR}/music-decoder.js")
target_link_options(music-worker PRIVATE
    --no-entry -sUSE_VORBIS=1 -sENVIRONMENT=worker -sFILESYSTEM=0
    -sSINGLE_FILE=1 -sSINGLE_FILE_BINARY_ENCODE=0 -sWASM_ASYNC_COMPILATION=0
    -sEXPORTED_RUNTIME_METHODS=ccall,HEAPU8
    -sSTACK_SIZE=262144 -sINITIAL_MEMORY=4194304 -sALLOW_MEMORY_GROWTH=1
    -sMAXIMUM_MEMORY=67108864 -sMALLOC=emmalloc
    "SHELL:--post-js '${CMAKE_CURRENT_LIST_DIR}/music-stream.js'"
    "SHELL:--post-js '${CMAKE_CURRENT_LIST_DIR}/music-decoder.js'")

# Use the native pixel test's fixtures and expectations on the browser ABI.
# Do not ship any of the harness, font fixtures or logs with the game.
file(GLOB RENDERER_CORE CONFIGURE_DEPENDS "${S}/renderer/*.c")
add_executable(pixels EXCLUDE_FROM_ALL "${ROOT}/tests/renderer_sdl_gpu_pixel_test.c"
    renderer/webgl2_backend.c ${RENDERER_CORE})
target_compile_definitions(pixels PRIVATE TE4_TEST_WEBGL2)
target_include_directories(pixels PRIVATE tests)
target_link_libraries(pixels PRIVATE "${DEPS}/lib/libSDL3_ttf.a"
    "${DEPS}/lib/libfreetype.a" "${DEPS}/lib/libSDL3.a")
set_target_properties(pixels PROPERTIES SUFFIX ".js"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/pixels")
set(TEST_FONT "game/engines/default/data/font/DroidSans.ttf")
set(TEST_FONT_SOURCE "${CMAKE_BINARY_DIR}/test-font.ttc")
add_custom_command(OUTPUT "${TEST_FONT_SOURCE}"
    COMMAND python3 -B "${CMAKE_CURRENT_LIST_DIR}/media.py" --test-font "${TEST_FONT_SOURCE}"
    DEPENDS "${CMAKE_CURRENT_LIST_DIR}/media.py"
    VERBATIM)
add_custom_target(pixel_font DEPENDS "${TEST_FONT_SOURCE}")
add_dependencies(pixels pixel_font)
set_property(TARGET pixels APPEND PROPERTY LINK_DEPENDS "${TEST_FONT_SOURCE}")
target_link_options(pixels PRIVATE -sENVIRONMENT=web -sEXIT_RUNTIME=1 -sASSERTIONS=1
    -sMIN_WEBGL_VERSION=2 -sMAX_WEBGL_VERSION=2 -sINITIAL_MEMORY=67108864
    -sSTACK_SIZE=2097152 --embed-file "${TEST_FONT_SOURCE}@/${TEST_FONT}")
configure_file(tests/pixels.html pixels/index.html COPYONLY)
