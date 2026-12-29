dofile("build/options.lua")

-- Premake 5 removed the Premake 4 `configuration` helper in favour of
-- `filter`. Keep the existing project files readable by both versions while
-- the build is migrated incrementally.
TE4_PREMAKE5 = not configuration
if not configuration then
	local systems = {
		bsd = true,
		linux = true,
		macosx = true,
		windows = true,
	}
	function configuration(terms)
		if type(terms) == "string" then terms = { terms } end
		if not terms or #terms == 0 then
			filter {}
			return
		end
		local mapped = {}
		for _, term in ipairs(terms) do
			local negated = term:match("^not%s+(.+)$")
			local value = negated or term
			if systems[value] then
				table.insert(mapped, "system:"..(negated and "not " or "")..value)
			elseif value == "Debug" or value == "Release" then
				table.insert(mapped, "configurations:"..(negated and "not " or "")..value)
			else
				table.insert(mapped, term)
			end
		end
		filter(mapped)
	end
end

TE4_HOST_OS = os.host and os.host() or os.get()
TE4_MACOS_HOMEBREW_PREFIX = nil
if TE4_HOST_OS == "macosx" then
	if os.isdir("/opt/homebrew/include") and os.isdir("/opt/homebrew/lib") then
		TE4_MACOS_HOMEBREW_PREFIX = "/opt/homebrew"
	elseif os.isdir("/usr/local/include") and os.isdir("/usr/local/lib") then
		TE4_MACOS_HOMEBREW_PREFIX = "/usr/local"
	end
end

local LUAJIT_UPSTREAM_COMMIT = "1edc3e52b67eaf6ce5f809be8e17d6862594b8bc"
local LUAJIT_ARCHIVE_TREE = "64c574bf526be1270683a620e0a82d70620d8c48"
local luajit_prefix = nil
local luajit_target = nil

local function read_all(pathname)
	local file, reason = io.open(pathname, "rb")
	if not file then error("unable to read "..pathname..": "..tostring(reason), 0) end
	local contents = file:read("*a")
	file:close()
	return contents
end

local function capture_line(command)
	local pipe = assert(io.popen(command, "r"))
	local value = pipe:read("*l")
	pipe:close()
	return value
end

local function manifest_string(manifest, key)
	return manifest:match('"'..key..'"%s*:%s*"([^"]+)"')
end

local function verify_luajit_runtime(stage)
	local staged = os.matchfiles(path.join(stage, "share/jit/*.lua"))
	local runtime = os.matchfiles("game/thirdparty/jit/*.lua")
	local function names(files)
		local result = {}
		for _, filename in ipairs(files) do table.insert(result, path.getname(filename)) end
		table.sort(result)
		return result
	end
	local staged_names = names(staged)
	local runtime_names = names(runtime)
	if table.concat(staged_names, "\n") ~= table.concat(runtime_names, "\n") then
		error("runtime JIT script list does not match the selected LuaJIT stage; rebuild with --sync-runtime", 0)
	end
	for _, filename in ipairs(staged_names) do
		local staged_file = path.join(path.join(stage, "share/jit"), filename)
		local runtime_file = path.join("game/thirdparty/jit", filename)
		if read_all(staged_file) ~= read_all(runtime_file) then
			error("runtime JIT script does not match the selected LuaJIT stage: "..filename.." (rebuild with --sync-runtime)", 0)
		end
	end
end

local host_machine = nil
if TE4_HOST_OS == "linux" or TE4_HOST_OS == "macosx" or TE4_HOST_OS == "bsd" then
	host_machine = capture_line("uname -m")
	if host_machine ~= "x86_64" and host_machine ~= "amd64" and
	   host_machine ~= "aarch64" and host_machine ~= "arm64" then
		error("32-bit hosts are no longer supported (detected "..tostring(host_machine)..")", 0)
	end
elseif TE4_HOST_OS == "windows" then
	host_machine = os.getenv("PROCESSOR_ARCHITEW6432") or
		os.getenv("PROCESSOR_ARCHITECTURE")
	host_machine = host_machine and host_machine:lower() or nil
	if host_machine ~= "amd64" and host_machine ~= "x86_64" then
		error("only 64-bit x64 Windows hosts are supported", 0)
	end
end

if _OPTIONS.lua == "jit2" then
	if not _OPTIONS["luajit-prefix"] or _OPTIONS["luajit-prefix"] == "" then
		error("--lua=jit2 requires --luajit-prefix=<staged LuaJIT directory>", 0)
	end
	luajit_prefix = path.getabsolute(_OPTIONS["luajit-prefix"])
	local manifest_path = path.join(luajit_prefix, "manifest.json")
	local header_path = path.join(luajit_prefix, "include/lua.h")
	local library_path = path.join(luajit_prefix, "lib/libluajit.a")
	if not os.isfile(manifest_path) or not os.isfile(header_path) or not os.isfile(library_path) then
		error("invalid LuaJIT stage at "..luajit_prefix.." (manifest, headers, or static library missing)", 0)
	end
	local manifest = read_all(manifest_path)
	if manifest_string(manifest, "upstream_commit") ~= LUAJIT_UPSTREAM_COMMIT then
		error("LuaJIT stage does not match pinned upstream commit "..LUAJIT_UPSTREAM_COMMIT, 0)
	end
	if manifest_string(manifest, "archive_tree") ~= LUAJIT_ARCHIVE_TREE then
		error("LuaJIT stage does not match pinned archive tree "..LUAJIT_ARCHIVE_TREE, 0)
	end
	if not manifest:match('"build_mode"%s*:%s*"static"') or
	   not manifest:match('"gc64"%s*:%s*true') or
	   not manifest:match('"lua52_compat"%s*:%s*false') then
		error("LuaJIT stage must be static, GC64, and built without Lua 5.2 compatibility", 0)
	end
	luajit_target = manifest_string(manifest, "target")
	local expected_os = ({linux="linux", macosx="macos", windows="windows"})[TE4_HOST_OS]
	if not expected_os or not luajit_target or luajit_target:sub(1, #expected_os + 1) ~= expected_os.."-" then
		error("LuaJIT stage target "..tostring(luajit_target).." does not match "..TE4_HOST_OS, 0)
	end
	if TE4_HOST_OS == "linux" then
		local expected_target = (host_machine == "aarch64" or host_machine == "arm64") and "linux-arm64" or
			((host_machine == "x86_64" or host_machine == "amd64") and "linux-x64" or nil)
		if not expected_target or luajit_target ~= expected_target then
			error("LuaJIT stage target "..tostring(luajit_target).." does not match host architecture "..tostring(host_machine), 0)
		end
	elseif TE4_HOST_OS == "windows" and luajit_target ~= "windows-x64" then
		error("only a windows-x64 LuaJIT stage is supported", 0)
	elseif TE4_HOST_OS == "macosx" and luajit_target ~= "macos-x64" and luajit_target ~= "macos-arm64" then
		error("only macos-x64 and macos-arm64 LuaJIT stages are supported", 0)
	end
	verify_luajit_runtime(luajit_prefix)
end

solution "TEngine"
	configurations { "Debug", "Release" }
	objdir "obj"
	defines {"GLEW_STATIC"}
	if _OPTIONS.platform == "x32" or _OPTIONS.platform == "universal32" then
		error("32-bit builds are no longer supported", 0)
	end
	if _OPTIONS.wincross then
		error("the legacy --wincross toolchain is 32-bit and is no longer supported", 0)
	end

	includedirs {
		"src",
		"src/luasocket",
		"src/fov",
		"src/expat",
		"src/lxp",
		"src/libtcod_import",
		"src/physfs",
		"src/zlib",
		"src/bzip2",
	}
	if _OPTIONS['web-awesomium'] then
		includedirs { "src/web-awesomium" }
	end
	if _OPTIONS['web-cef3'] then
		includedirs { "src/web-cef3" }
	end
	if _OPTIONS.wincross then
		includedirs {
			"/usr/i686-pc-mingw32/usr/include/",
			"/usr/i686-pc-mingw32/usr/include/GL/",
		}
	else
		includedirs {
			"/usr/include/GL",
		}
	end
	if _OPTIONS.lua == "default" then includedirs{"src/lua"}
	elseif _OPTIONS.lua == "jit2" then
		includedirs { path.join(luajit_prefix, "include") }
		libdirs { path.join(luajit_prefix, "lib") }
		defines {
			"TE4_USE_LUAJIT=1",
			"TE4_LUAJIT_UPSTREAM_COMMIT="..LUAJIT_UPSTREAM_COMMIT,
			"TE4_LUAJIT_UPSTREAM_SHORT=1edc3e52",
		}
	end

if _OPTIONS.steam then
	dofile("steamworks/build/steam-def.lua")
end

configuration "bsd"
	libdirs {
		"/usr/local/lib",
	}
	includedirs {
		"/usr/local/include",
	}

if _OPTIONS.wincross then
configuration "windows"
	libdirs {
		"/Test/xcompile/local//lib",
	}
	includedirs {
		"/Test/xcompile/local/include/SDL2",
		"/Test/xcompile/local/include",
	}
else
configuration "windows"
 	libdirs {
		"/c/code/SDL/lib",
 	}
 	includedirs {
		"/c/code/SDL/include/SDL2",
		"/c/code/SDL/include",
		"/c/mingw2/include/GL",
 	}
end

cppconfig = function(what)
	if TE4_HOST_OS == "macosx" then
		if what == "web" then
			buildoptions { "-stdlib=libstdc++" }
			linkoptions { "-stdlib=libstdc++" }
		else
			buildoptions { "-stdlib=libc++" }
			linkoptions { "-stdlib=libc++" }
		end
	end
	-- links { "stdc++" }
end

configuration "macosx"
	if premake.gcc then
		premake.gcc.cc  = 'clang'
		premake.gcc.cxx = 'clang++'
	else
		toolset "clang"
	end

	buildoptions { "-mmacosx-version-min=11.0" }
	linkoptions { "-mmacosx-version-min=11.0" }
	if luajit_target == "macos-arm64" then
		buildoptions { "-arch arm64" }
		linkoptions { "-arch arm64" }
	elseif luajit_target == "macos-x64" then
		buildoptions { "-arch x86_64" }
		linkoptions { "-arch x86_64" }
	end
	includedirs {
                        "/Library/Frameworks/SDL2.framework/Headers",
                        "/Library/Frameworks/SDL2_image.framework/Headers",
                        "/Library/Frameworks/SDL2_ttf.framework/Headers",
	}
	if TE4_MACOS_HOMEBREW_PREFIX then
		includedirs {
			path.join(TE4_MACOS_HOMEBREW_PREFIX, "include"),
			path.join(TE4_MACOS_HOMEBREW_PREFIX, "include/SDL2"),
		}
		libdirs { path.join(TE4_MACOS_HOMEBREW_PREFIX, "lib") }
	end

configuration "Debug"
	defines { }
	if TE4_PREMAKE5 then symbols "On" else flags { "Symbols" } end
	buildoptions { "-ggdb" }
--	buildoptions { "-O3" }
	targetdir "bin/Debug"
	if _OPTIONS.luaassert then defines {"LUA_USE_APICHECK"} end
	if _OPTIONS.pedantic then buildoptions { "-Wall" } end
	defines {"TE4_LUA_ALLOW_GENERIC_IO"}

configuration "Release"
	defines { "NDEBUG=1" }
	if TE4_PREMAKE5 then
		optimize "Speed"
		buildoptions { "-fomit-frame-pointer" }
	else
		flags { "Optimize", "NoFramePointer" }
	end
	buildoptions { "-O2" }
	targetdir "bin/Release"


--dofile("build/runner.lua")
dofile("build/te4core.lua")
