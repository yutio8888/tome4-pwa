-- T-Engine4
-- Copyright (C) 2009, 2010, 2011, 2012, 2013 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

-- capture the output of a command
function os.capture(cmd, raw)
	local f = assert(io.popen(cmd, 'r'))
	local s = assert(f:read('*a'))
	f:close()
	if raw then return s end
	s = string.gsub(s, '^%s+', '')
	s = string.gsub(s, '%s+$', '')
	s = string.gsub(s, '[\n\r]+', ' ')
	return s
end

project "TEngine"
	kind "WindowedApp"
	language "C"
	targetname("t-engine")
	files {
		"../src/*.c",
		"../src/renderer/*.c",
		"../src/renderer/compat/*.c",
		"../src/renderer_compat/*.c",
		"../src/renderer/backend/opengl/*.c",
		"../src/renderer/backend/sdl_gpu/*.c",
		"../tests/renderer_capture_runner.c",
		"../tests/renderer_lua_facade_selftest.c",
	}
	if _OPTIONS.steam then
		files { "../steamworks/luasteam.c", }
	end
	local lua_library = _OPTIONS.lua == "jit2" and "luajit" or "luadefault"
	links { "physfs", lua_library, "fov", "luasocket", "luaprofiler", "lpeg", "tcodimport", "lxp", "expatstatic", "luamd5", "luazlib", "te4-bzip", "te4-wfc", "utf8proc" }
	if _OPTIONS.lua == "default" then links { "luabitop" } end
	if _OPTIONS.discord then defines { "DISCORD_TE4" } end
	defines { "_DEFAULT_VIDEOMODE_FLAGS_='SDL_HWSURFACE|SDL_DOUBLEBUF'" }
	defines { "TE4CORE_VERSION="..TE4CORE_VERSION }
	buildoptions { "-O3", "-std=gnu11", "-Wno-error=incompatible-pointer-types" }

	if _OPTIONS.relpath=="32" then linkoptions{[[-Wl,-rpath -Wl,\$$ORIGIN/lib ]]} end
	if _OPTIONS.relpath=="64" then linkoptions{[[-Wl,-rpath -Wl,\$$ORIGIN/lib64 ]]} end

	if _OPTIONS.relpath == "32" then defines{"TE4_RELPATH32"} end
	if _OPTIONS.relpath == "64" then defines{"TE4_RELPATH64"} end

	links { "m" }
	configuration "macosx"
		links { "c++" }
	configuration "not macosx"
		links { "stdc++" }
	configuration {}
	cppconfig()

	if _OPTIONS.steam then
		dofile("../steamworks/build/steam-build.lua")
	end

	if _OPTIONS.wincross then
		prelinkcommands { "i686-pc-mingw32-ranlib ../bin/Debug/*.a" }
	end

	configuration "macosx"
		files { "../src/mac/SDL*" }
		includedirs {
			"/System/Library/Frameworks/OpenGL.framework/Headers",
			"/System/Library/Frameworks/OpenAL.framework/Headers",

			"/Library/Frameworks/SDL2.framework/Headers",
			"/Library/Frameworks/SDL2_image.framework/Headers",
			"/Library/Frameworks/SDL2_ttf.framework/Headers",
			"/Library/Frameworks/libpng.framework/Headers",
			"/Library/Frameworks/ogg.framework/Headers",
			"/Library/Frameworks/vorbis.framework/Headers",

			-- MacPorts paths
			"/opt/local/include",
			"/opt/local/include/Vorbis",

			-- Homebrew paths
			"/usr/local/include",
			"/usr/local/opt/libpng12/include",
		}
		defines { "USE_TENGINE_MAIN", 'SELFEXE_MACOSX', [[TENGINE_HOME_PATH="/Library/Application Support/T-Engine/"]]  }
		linkoptions {
			"-framework ApplicationServices",
			"-framework Cocoa",
			"-framework CoreFoundation",
			"-framework CoreServices",
			"-framework IOKit",
			"-framework OpenGL",
			"-framework OpenAL",
		}
		if TE4_MACOS_HOMEBREW_PREFIX then
			includedirs {
				path.join(TE4_MACOS_HOMEBREW_PREFIX, "include"),
				path.join(TE4_MACOS_HOMEBREW_PREFIX, "include/SDL2"),
			}
			libdirs { path.join(TE4_MACOS_HOMEBREW_PREFIX, "lib") }
			links { "SDL2", "SDL2_ttf", "SDL2_image", "png", "ogg", "vorbis", "vorbisfile" }
		else
			linkoptions {
				"-framework SDL2",
				"-framework SDL2_image",
				"-framework SDL2_ttf",
				"-framework libpng",
				"-framework ogg",
				"-framework vorbis",
				"-Wl,-rpath,'@loader_path/../Frameworks'",
			}
		end
		if not TE4_PREMAKE5 then targetdir "." end

	configuration "windows"
		links { "mingw32", "SDL2main", "SDL2", "SDL2_ttf", "SDL2_image", "OpenAL32", "vorbisfile", "opengl32", "glu32", "wsock32", "png" }
		defines { [[TENGINE_HOME_PATH='"T-Engine"']], 'SELFEXE_WINDOWS'  }
		if _OPTIONS.wincross then
			prebuildcommands { "i686-pc-mingw32-windres ../src/windows/icon.rc -O coff -o ../src/windows/icon.res" }
		else
			prebuildcommands { "windres ../src/windows/icon.rc -O coff -o ../src/windows/icon.res" }
		end
		linkoptions { "../src/windows/icon.res" }
		linkoptions { "-mwindows" }
		defines { [[TENGINE_HOME_PATH='"T-Engine"']], 'SELFEXE_WINDOWS' }

	configuration "linux"
		links { "dl", "SDL3", "SDL3_ttf", "SDL3_image", "shaderc_shared", "png", "openal", "vorbisfile", "GL", "GLU", "m", "pthread" }
		linkoptions { "-Wl,-E" }
		defines { [[TENGINE_HOME_PATH='".t-engine"']], 'SELFEXE_LINUX' }
		if steamlin64 then steamlin64() end

	configuration "bsd"
		libdirs {"/usr/local/lib/"}
		links { "SDL3", "SDL3_ttf", "SDL3_image", "shaderc_shared", "png", "openal", "vorbisfile", "GL", "GLU", "m", "pthread" }
		defines { [[TENGINE_HOME_PATH='".t-engine"']], 'SELFEXE_BSD' }

	configuration {"Debug"}
		defines {
			"TE4_RENDERER_CAPTURE_RUNNER",
			"TE4_RENDERER_LUA_FACADE_SELFTEST",
		}
		if _OPTIONS.wincross then
			postbuildcommands { "cp ../bin/Debug/t-engine.exe ../", }
		else
			if TE4_HOST_OS ~= "macosx" or TE4_PREMAKE5 then postbuildcommands { "cp ../bin/Debug/t-engine ../", }
			else postbuildcommands { "cp ../build/t-engine.app/Contents/MacOS/t-engine ../mac/base_app/Contents/MacOS", }
			end
		end
	configuration {"Release"}
		if _OPTIONS.wincross then
			postbuildcommands { "cp ../bin/Release/t-engine.exe ../", }
		else
			if TE4_HOST_OS ~= "macosx" or TE4_PREMAKE5 then postbuildcommands { "cp ../bin/Release/t-engine ../", }
			else postbuildcommands { "cp ../build/t-engine.app/Contents/MacOS/t-engine ../mac/base_app/Contents/MacOS", }
			end
		end


----------------------------------------------------------------
----------------------------------------------------------------
-- Librairies used by T-Engine
----------------------------------------------------------------
----------------------------------------------------------------
project "physfs"
	kind "StaticLib"
	language "C"
	targetname "physfs"
	buildoptions {
		"-std=gnu11",
		"-Wno-error=incompatible-pointer-types",
		"-Wno-error=implicit-function-declaration",
	}

	defines {"PHYSFS_SUPPORTS_ZIP"}

	files { "../src/physfs/*.c", "../src/zlib/*.c", "../src/physfs/archivers/*.c", }

	configuration "linux"
		files { "../src/physfs/platform/unix.c", "../src/physfs/platform/posix.c",  }
	configuration "bsd"
		files { "../src/physfs/platform/unix.c", "../src/physfs/platform/posix.c",  }
	configuration "windows"
		files { "../src/physfs/platform/windows.c",  }
	configuration "macosx"
		files { "../src/physfs/platform/macosx.c", "../src/physfs/platform/posix.c",  }
                includedirs { "/Library/Frameworks/SDL2.framework/Headers" }
		if TE4_MACOS_HOMEBREW_PREFIX then
			includedirs {
				path.join(TE4_MACOS_HOMEBREW_PREFIX, "include"),
				path.join(TE4_MACOS_HOMEBREW_PREFIX, "include/SDL2"),
			}
		end

if _OPTIONS.lua == "default" then
	project "luadefault"
		kind "StaticLib"
		language "C"
		targetname "lua"
		buildoptions{ "-O2" }

		files { "../src/lua/*.c", }
end

project "te4-lua-selftest"
	kind "ConsoleApp"
	language "C"
	targetname "te4-lua-selftest"
	files {
		"../tests/lua_runtime_selftest.c",
		"../src/lua_runtime.c",
		"../src/lua_serial_format.c",
	}
	links { "physfs", lua_library, "m" }
	buildoptions { "-std=gnu11" }

	configuration "linux"
		links { "dl", "pthread" }
	configuration {"linux", "Debug"}
		buildoptions { "-fsanitize=address", "-fno-omit-frame-pointer" }
		linkoptions { "-fsanitize=address" }
	configuration "bsd"
		links { "pthread" }
	configuration "macosx"
		linkoptions {
			"-framework ApplicationServices",
			"-framework CoreFoundation",
			"-framework CoreServices",
			"-framework IOKit",
		}
	configuration "windows"
		links { "mingw32" }
	configuration {}

project "te4-renderer-selftest"
	kind "ConsoleApp"
	language "C"
	targetname "te4-renderer-selftest"
	files {
		"../tests/renderer_context_selftest.c",
		"../src/renderer/command_stream.c",
		"../src/renderer/pass_planner.c",
		"../src/renderer/compat/legacy_fbo_companion.c",
		"../src/renderer/compat/legacy_fbo_scope.c",
		"../src/renderer/compat/legacy_shader_companion.c",
		"../src/renderer/compat/legacy_state_adapter.c",
		"../src/renderer/compat/legacy_map_target.c",
		"../src/renderer/compat/legacy_surface_mirror.c",
		"../src/renderer/compat/legacy_texture_draw.c",
		"../src/renderer/geometry.c",
		"../src/renderer/pipeline.c",
		"../src/renderer/render_target.c",
		"../src/renderer/resource.c",
		"../src/renderer/renderer.c",
		"../src/renderer/renderer_draw.c",
		"../src/renderer/shader.c",
		"../src/renderer/shader_manifest.c",
		"../src/renderer/shader_normalizer.c",
		"../src/renderer/texture.c",
	}
	includedirs { "../src" }
	buildoptions { "-std=gnu11" }
	links { "m" }
	configuration {"linux", "Debug"}
		buildoptions { "-fsanitize=address,undefined", "-fno-omit-frame-pointer" }
		linkoptions { "-fsanitize=address,undefined" }
	configuration {"macosx", "Debug"}
		buildoptions { "-fsanitize=address,undefined", "-fno-omit-frame-pointer" }
		linkoptions { "-fsanitize=address,undefined" }
	configuration {}

project "te4-renderer-opengl-pixeltest"
	kind "ConsoleApp"
	language "C"
	targetname "te4-renderer-opengl-pixeltest"
	files {
		"../tests/renderer_opengl_pixel_test.c",
		"../src/glew.c",
		"../src/renderer/command_stream.c",
		"../src/renderer/pass_planner.c",
		"../src/renderer/compat/legacy_fbo_companion.c",
		"../src/renderer/compat/legacy_fbo_scope.c",
		"../src/renderer/compat/legacy_shader_companion.c",
		"../src/renderer/compat/legacy_state_adapter.c",
		"../src/renderer/compat/legacy_map_target.c",
		"../src/renderer/compat/legacy_surface_mirror.c",
		"../src/renderer/compat/legacy_texture_draw.c",
		"../src/renderer_compat/sdl_surface_upload.c",
		"../src/renderer/geometry.c",
		"../src/renderer/pipeline.c",
		"../src/renderer/render_target.c",
		"../src/renderer/resource.c",
		"../src/renderer/renderer.c",
		"../src/renderer/renderer_draw.c",
		"../src/renderer/shader.c",
		"../src/renderer/shader_manifest.c",
		"../src/renderer/shader_normalizer.c",
		"../src/renderer/texture.c",
		"../src/renderer/backend/opengl/opengl_backend.c",
		"../src/renderer/backend/opengl/opengl_legacy_cache.c",
	}
	includedirs { "../src" }
	buildoptions { "-std=gnu11" }
	links { "m" }
	configuration "macosx"
		linkoptions { "-framework OpenGL" }
		if TE4_MACOS_HOMEBREW_PREFIX then
			includedirs {
				path.join(TE4_MACOS_HOMEBREW_PREFIX, "include"),
				path.join(TE4_MACOS_HOMEBREW_PREFIX, "include/SDL2"),
			}
			libdirs { path.join(TE4_MACOS_HOMEBREW_PREFIX, "lib") }
			links { "SDL2" }
		else
			includedirs { "/Library/Frameworks/SDL2.framework/Headers" }
			linkoptions { "-framework SDL2" }
		end
	configuration "linux"
		links { "SDL3", "GL" }
	configuration "bsd"
		links { "SDL3", "GL" }
	configuration "windows"
		links { "mingw32", "SDL2main", "SDL2", "opengl32" }
	configuration {}

project "te4-renderer-sdl-gpu-unittest"
	kind "ConsoleApp"
	language "C"
	targetname "te4-renderer-sdl-gpu-unittest"
	files {
		"../tests/renderer_sdl_gpu_unit_test.c",
		"../src/renderer/command_stream.c",
		"../src/renderer/pass_planner.c",
		"../src/renderer/geometry.c",
		"../src/renderer/pipeline.c",
		"../src/renderer/render_target.c",
		"../src/renderer/resource.c",
		"../src/renderer/renderer.c",
		"../src/renderer/renderer_draw.c",
		"../src/renderer/shader.c",
		"../src/renderer/shader_manifest.c",
		"../src/renderer/shader_normalizer.c",
		"../src/renderer/texture.c",
		"../src/renderer/backend/sdl_gpu/sdl_gpu_spirv.c",
	}
	includedirs { "../src" }
	buildoptions { "-std=gnu11", "-Wall", "-Wextra" }
	links { "m", "SDL3", "shaderc_shared" }
	configuration {}

project "te4-renderer-sdl-gpu-pixeltest"
	kind "ConsoleApp"
	language "C"
	targetname "te4-renderer-sdl-gpu-pixeltest"
	files {
		"../tests/renderer_sdl_gpu_pixel_test.c",
		"../src/renderer/command_stream.c",
		"../src/renderer/pass_planner.c",
		"../src/renderer/geometry.c",
		"../src/renderer/pipeline.c",
		"../src/renderer/render_target.c",
		"../src/renderer/resource.c",
		"../src/renderer/renderer.c",
		"../src/renderer/renderer_draw.c",
		"../src/renderer/shader.c",
		"../src/renderer/shader_manifest.c",
		"../src/renderer/shader_normalizer.c",
		"../src/renderer/texture.c",
		"../src/renderer/backend/sdl_gpu/sdl_gpu_backend.c",
		"../src/renderer/backend/sdl_gpu/sdl_gpu_spirv.c",
	}
	includedirs { "../src" }
	buildoptions { "-std=gnu11", "-Wall", "-Wextra" }
	links { "m", "SDL3", "SDL3_ttf", "shaderc_shared" }
	configuration {}

project "te4-renderer-diff-test"
	kind "ConsoleApp"
	language "C"
	targetname "te4-renderer-diff-test"
	files {
		"../tests/renderer_backend_diff_test.c",
		"../src/glew.c",
		"../src/renderer/command_stream.c",
		"../src/renderer/pass_planner.c",
		"../src/renderer/compat/legacy_fbo_companion.c",
		"../src/renderer/compat/legacy_map_target.c",
		"../src/renderer/compat/legacy_shader_companion.c",
		"../src/renderer/compat/legacy_state_adapter.c",
		"../src/renderer/compat/legacy_surface_mirror.c",
		"../src/renderer/compat/legacy_texture_draw.c",
		"../src/renderer/geometry.c",
		"../src/renderer/pipeline.c",
		"../src/renderer/render_target.c",
		"../src/renderer/resource.c",
		"../src/renderer/renderer.c",
		"../src/renderer/renderer_draw.c",
		"../src/renderer/shader.c",
		"../src/renderer/shader_manifest.c",
		"../src/renderer/shader_normalizer.c",
		"../src/renderer/texture.c",
		"../src/renderer/backend/opengl/opengl_backend.c",
		"../src/renderer/backend/opengl/opengl_legacy_cache.c",
		"../src/renderer/backend/sdl_gpu/sdl_gpu_backend.c",
		"../src/renderer/backend/sdl_gpu/sdl_gpu_spirv.c",
	}
	includedirs { "../src" }
	buildoptions { "-std=gnu11" }
	links { "m" }
	configuration "linux"
		links { "SDL3", "SDL3_ttf", "GL", "shaderc_shared" }
	configuration "bsd"
		links { "SDL3", "SDL3_ttf", "GL", "shaderc_shared" }
	configuration {}

project "luasocket"
	kind "StaticLib"
	language "C"
	targetname "luasocket"
	buildoptions { "-O2" }

	configuration "not windows"
		files {
			"../src/luasocket/auxiliar.c",
			"../src/luasocket/buffer.c",
			"../src/luasocket/except.c",
			"../src/luasocket/inet.c",
			"../src/luasocket/io.c",
			"../src/luasocket/luasocket.c",
			"../src/luasocket/options.c",
			"../src/luasocket/select.c",
			"../src/luasocket/tcp.c",
			"../src/luasocket/timeout.c",
			"../src/luasocket/udp.c",
			"../src/luasocket/usocket.c",
			"../src/luasocket/mime.c",
		}
	configuration "windows"
		files {
			"../src/luasocket/auxiliar.c",
			"../src/luasocket/buffer.c",
			"../src/luasocket/except.c",
			"../src/luasocket/inet.c",
			"../src/luasocket/io.c",
			"../src/luasocket/luasocket.c",
			"../src/luasocket/options.c",
			"../src/luasocket/select.c",
			"../src/luasocket/tcp.c",
			"../src/luasocket/timeout.c",
			"../src/luasocket/udp.c",
			"../src/luasocket/wsocket.c",
			"../src/luasocket/mime.c",
		}

project "fov"
	kind "StaticLib"
	language "C"
	targetname "fov"
	buildoptions { "-O2" }

	files { "../src/fov/*.c", }

project "lpeg"
	kind "StaticLib"
	language "C"
	targetname "lpeg"
	buildoptions { "-O2" }

	files { "../src/lpeg/*.c", }

project "luaprofiler"
	kind "StaticLib"
	language "C"
	targetname "luaprofiler"
	buildoptions { "-O2" }

	files { "../src/luaprofiler/*.c", }

project "tcodimport"
	kind "StaticLib"
	language "C"
	targetname "tcodimport"
	buildoptions { "-O2" }

	files { "../src/libtcod_import/*.c", }

project "expatstatic"
	kind "StaticLib"
	language "C"
	targetname "expatstatic"
	defines{ "HAVE_MEMMOVE" }
	buildoptions { "-O2" }

	files { "../src/expat/*.c", }

project "lxp"
	kind "StaticLib"
	language "C"
	targetname "lxp"
	buildoptions { "-O2" }

	files { "../src/lxp/*.c", }

project "luamd5"
	kind "StaticLib"
	language "C"
	targetname "luamd5"
	buildoptions { "-O2" }

	files { "../src/luamd5/*.c", }

project "luazlib"
	kind "StaticLib"
	language "C"
	targetname "luazlib"
	buildoptions { "-O2" }

	files { "../src/lzlib/*.c", }

if _OPTIONS.lua == "default" then
	project "luabitop"
		kind "StaticLib"
		language "C"
		targetname "luabitop"
		buildoptions { "-O2" }

		files { "../src/luabitop/*.c", }
end

project "te4-bzip"
	kind "StaticLib"
	language "C"
	targetname "te4-bzip"
	buildoptions { "-O2" }

	files { "../src/bzip2/*.c", }

project "te4-wfc"
	kind "StaticLib"
	language "C++"
	targetname "te4-wfc"
	buildoptions { "-O3" }
	buildoptions { "-std=c++11" }
	cppconfig()

	files { "../src/wfc/*.cpp", }

project "utf8proc"
	kind "StaticLib"
	language "C"
	targetname "utf8proc"
	buildoptions { "-O2" }

	files { "../src/utf8proc/utf8proc.c", }

if _OPTIONS['web-awesomium'] and not _OPTIONS.wincross then
project "te4-web"
	kind "SharedLib"
	language "C++"
	targetname "te4-web"

	libdirs {"/opt/awesomium/bin/"}
	includedirs {"/opt/awesomium/include/"}
	links { "awesomium-1-7" }
	
	files { "../src/web-awesomium/*.cpp", }
end

if _OPTIONS['web-cef3'] and not _OPTIONS.wincross then
project "te4-web"
	kind "SharedLib"
	language "C++"
	targetname "te4-web"

	buildoptions { "-O3", "-std=c++11" }
	cppconfig("web")

	if _OPTIONS.relpath=="32" then linkoptions{[[-Wl,-rpath -Wl,\$$ORIGIN ]]} end
	if _OPTIONS.relpath=="64" then linkoptions{[[-Wl,-rpath -Wl,\$$ORIGIN ]]} end

	files { "../src/web-cef3/*.cpp", }

	configuration "macosx"
		defines { 'SELFEXE_MACOSX' }
		libdirs {"/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/xcodebuild/Release/", "/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/Release/"}
		includedirs {"/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/include/", "/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/"}
		links { "cef", "cef_dll_wrapper" }

	configuration "windows"
		defines { 'SELFEXE_WINDOWS' }

	configuration "linux"
		buildoptions{"-Wall -pthread -I/usr/include/gtk-2.0 -I/usr/lib64/gtk-2.0/include -I/usr/include/atk-1.0 -I/usr/include/cairo -I/usr/include/gdk-pixbuf-2.0 -I/usr/include/pango-1.0 -I/usr/include/glib-2.0 -I/usr/lib64/glib-2.0/include -I/usr/include/pixman-1 -I/usr/include/freetype2 -I/usr/include/libpng15 -I/usr/include/libdrm"}
		libdirs {"/opt/cef3/1547/out/Release/obj.target/", "/opt/cef3/1547/Release/"}
		includedirs {"/opt/cef3/1547/include/", "/opt/cef3/1547/"}
		links { "cef", "cef_dll_wrapper" }
		defines { 'SELFEXE_LINUX' }


project "cef3spawn"
	kind "WindowedApp"
	language "C++"
	targetname "cef3spawn"

	buildoptions { "-O3" }
	buildoptions { "-std=c++11" }
	cppconfig("web")

	includedirs {"../src/web-cef3/", }
	files {
		"../src/web-cef3/spawn.cpp",
	}

	configuration "macosx"
		defines { 'SELFEXE_MACOSX' }
		libdirs {"/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/xcodebuild/Release/", "/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/Release/"}
		includedirs {"/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/include/", "/Users/darkmac/libs/CEF/cef_binary_3.1547.1597_macosx64/"}
		links { "cef", "cef_dll_wrapper" }

	configuration "linux"
		buildoptions{"-Wall -pthread -I/usr/include/gtk-2.0 -I/usr/lib64/gtk-2.0/include -I/usr/include/atk-1.0 -I/usr/include/cairo -I/usr/include/gdk-pixbuf-2.0 -I/usr/include/pango-1.0 -I/usr/include/glib-2.0 -I/usr/lib64/glib-2.0/include -I/usr/include/pixman-1 -I/usr/include/freetype2 -I/usr/include/libpng15 -I/usr/include/libdrm"}
		libdirs {"/opt/cef3/1547/out/Release/obj.target/", "/opt/cef3/1547/Release/"}
		includedirs {"/opt/cef3/1547/include/", "/opt/cef3/1547/"}
		links { "cef", "cef_dll_wrapper" }
		if _OPTIONS.relpath=="32" then linkoptions{[[-Wl,-rpath -Wl,\$$ORIGIN/lib ]]} end
		if _OPTIONS.relpath=="64" then linkoptions{[[-Wl,-rpath -Wl,\$$ORIGIN/lib64 ]]} end
		defines { 'SELFEXE_LINUX' }
end

if _OPTIONS.steam then
	dofile("../steamworks/build/steam-code.lua")
end

if _OPTIONS.discord and not _OPTIONS['discord-nolib'] then
project "te4-discord"
	configuration "linux"
		kind "SharedLib"
		language "C++"
		targetname "discord-rpc"
		buildoptions { "-std=gnu++11" }

		includedirs { "../src/discord-rpc/include/", "../src/discord-rpc/rapidjson/", }

		defines { "DISCORD_DYNAMIC_LIB" }

		files { "../src/discord-rpc/src/discord-rpc.cpp", "../src/discord-rpc/src/rpc_connection.cpp", "../src/discord-rpc/src/serialization.cpp", }
		files { "../src/discord-rpc/src/connection_unix.cpp", "../src/discord-rpc/src/discord_register_linux.cpp", }

	configuration "windows"
		kind "SharedLib"
		-- Empty

	configuration "macosx"
		kind "SharedLib"
		-- Empty
end
