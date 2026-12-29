-- TE4 - T-Engine 4
-- Copyright (C) 2009 - 2019 Nicolas Casalini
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

-- Setup the user directory
local homepath = fs.getUserPath()..fs.getPathSeparator()..fs.getHomePath()..fs.getPathSeparator().."4.0"
fs.mount(homepath, "/")

local load load = function(...)
	-- Look for the required engine and load it
	local args = {...}
	local req_engine = args[1] or "te4"
	local req_version = args[2] or "LATEST"
	__load_module = args[3] or "boot"
	__player_name = args[4] or "player"
	__player_new = args[5] and true or false
	if args[6] then
		print('===', args[6])
		local f = loadstring(args[6])
		__module_extra_info = {}
		setfenv(f, __module_extra_info)
		pcall(f)
		for k, e in pairs(__module_extra_info) do print(" * Module extra info", k, ":=:", e) end
	else
		__module_extra_info = {}
	end
	__request_profile = args[7] or "default"

	print("Reboot using", req_engine, req_version, __load_module, __player_name, __player_new)

	local engines = { __byname={} }

	local function tryLoadEngine(ff, dir, teae)
		local env = {engine={}}
		setfenv(ff, env)
		pcall(ff)
		if env.engine.version and env.engine.require_c_core == core.game.VERSION then
			local name = env.engine.version[4]
			local vstr = ("%s-%d.%d.%d"):format(name, env.engine.version[1], env.engine.version[2], env.engine.version[3])
			engines[name] = engines[name] or {}
			engines.__byname[vstr] = true
			engines[name][#engines[name]+1] = {env.engine.version[1], env.engine.version[2], env.engine.version[3], name, env.engine.version[5], load_dir=dir, load_teae=teae}

			print("[ENGINE LOADER] available from "..(dir and "dir" or "teae")..": ", vstr)
		end
	end

	-- List all available engines
	for i, f in ipairs(fs.list("/engines/")) do
		local code_ver = "/__te4_code_pak__/game/engines/"..f.."/engine/version.lua"
		local base_ver = "/engines/"..f.."/engine/version.lua"
		local ver_file = fs.exists(code_ver) and code_ver or (fs.exists(base_ver) and base_ver or nil)
		if ver_file then
			local ff, err = loadfile(ver_file)
			if ff and not err then tryLoadEngine(ff, "/engines/"..f.."/", nil) end
		else
			local _, _, name, vM, vm, vp = f:find("^([a-z0-9-]+)%-(%d+)%.(%d+)%.(%d+).teae$")
			if name then
				local eng_path = fs.getRealPath("/engines/"..f)
				fs.mount(eng_path, "/tmp")
				local ff, err = loadfile("/tmp/engine/version.lua")
				if ff and not err then tryLoadEngine(ff, nil, "/engines/"..f) end
				fs.umount(eng_path)
			end
		end
	end

	__available_engines = engines

	print("[ENGINE LOADER] found engines", table.serialize(engines, nil, true))
	print("[ENGINE LOADER] looked in:")
	for i, m in ipairs(fs.getSearchPath()) do print('', m) end

	local use_engine = nil
	if req_version == "LATEST" then
		-- Sort engines
		local engs = engines[req_engine]
		if not engs then print("[ENGINE LOADER] no engines with id", req_engine) os.exit() end
		table.sort(engs, function(a, b)
			if a[1] ~= b[1] then return a[1] < b[1]
			else
				if a[2] ~= b[2] then return a[2] < b[2]
				else
					return a[3] < b[3]
				end
			end
		end)

		for i, v in ipairs(engs) do
			print("[ENGINE LOADER] sorted:", req_engine, v[1], v[2], v[3])
		end
		-- Use the latest one
		use_engine = engs[#engs]
	else
		-- Look for the required engine
		local _, _, name, vM, vm, vp = (req_engine.."-"..req_version):find("([a-z0-9-]+)%-(%d+)%.(%d+)%.(%d+)")
		if name then
			if engines[name] then
				for i, eng in ipairs(engines[name]) do
					if eng[1] == tonumber(vM) and eng[2] == tonumber(vm) and eng[3] == tonumber(vp) then
						use_engine = eng
						break
					end
				end
			end
		end
	end

	if not use_engine then print("[ENGINE LOADER] no engines found! rebooting to default!") return load() end
	print("[ENGINE LOADER] loading engine:", use_engine[1], use_engine[2], use_engine[3], use_engine[4])

	-- Now load it, either from a directory or from a teae(T-Engine Archived Engine) file
	if use_engine.load_teae then
		print("[ENGINE LOADER] using archived engine:", use_engine.load_teae)
		fs.mount(fs.getRealPath(use_engine.load_teae), "/")
	elseif use_engine.load_dir then
		print("[ENGINE LOADER] using directory engine:", use_engine.load_dir)
		fs.mount(fs.getRealPath(use_engine.load_dir), "/")
		if core and core.game and core.game.mountPatchOverlay then
			core.game.mountPatchOverlay("game/engines/default/engine/", "/engine")
			core.game.mountPatchOverlay("game/engines/default/data/", "/data")
		end
	end
end
load(...)

fs.umount(homepath)

__addons_superload_order = {}
__addons_fn_superloads = {}

local apply_superloads = function(orig, order)
	return function(...)
		local r = orig(...)
		for i, f in ipairs(order) do r = f(r) end
	end
end

-- Hooks can require these classes before game.__mod_info exists. Match the
-- exact published superloads, independently of offline profile validation.
local function mobileAddonScript(path, expected)
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	if __load_module ~= "tome" and not __load_module:match("^tome%-%d+%.%d+%.%d+$") then return false end
	local file = fs.open(path, "r")
	if not file then return false end
	local bytes = file:read(131072)
	file:close()
	return bytes and require("md5").sumhexa(bytes) == expected
end

local function mobileSuperload(addon, name, path, chunk, env)
	local bid = addon == "better_item_desc" and name == "mod.class.Object"
	local zo = (addon == "zomnibus" or addon == "zomnibus_lite") and name == "mod.dialogs.LevelupDialog"
	if not (bid or zo) then return chunk end
	-- Better Item Description 1.3.3 and ZOmnibus / Lite 17.9.7.
	local expected = bid and "3d455770a69dcbdc989d7a943bfab4c5" or "e21d2b9f524a6a5b04daee4c638350db"
	if not mobileAddonScript(path, expected) then return chunk end

	if bid then
		return function(...)
			local settings = config.settings
			local tome = settings.tome or {}
			if tome.uiset_mode and tome.uiset_mode ~= "Mobile" then return chunk(...) end
			local fonts = tome.fonts or {}
			local size, face = fonts.size, fonts.type
			local function overlay(base, fields) return setmetatable(fields, {__index=base}) end
			local view = overlay(tome, {
				uiset_mode = "Minimalist",
				fonts = overlay(fonts, {
					size = (size == "small" or size == "big") and size or "normal",
					type = (face == "web" or face == "basic") and face or "fantasy",
				}),
			})
			-- Only the chunk's tooltip calculation needs the view. Its methods
			-- share this environment and must see live settings after loading.
			env.config = overlay(config, {settings=overlay(settings, {tome=view})})
			local function finish(ok, ...)
				env.config = nil
				if not ok then error((...), 0) end
				return ...
			end
			return finish(pcall(chunk, ...))
		end
	end

	return function(...)
		local previous = env.loadPrevious
		local class, layout
		env.loadPrevious = function(...)
			class = previous(...)
			layout = class.createDisplay
			return class
		end
		local function finish(ok, ...)
			env.loadPrevious = previous
			if not ok then error((...), 0) end
			class:adaptMobilePointPlanner(layout)
			return ...
		end
		return finish(pcall(chunk, ...))
	end
end

-- Adapt the two published planner overloads before superloads capture
-- their methods, leaving each original chunk environment intact.
local plannerScripts = {
	["mod.dialogs.PointPlanDialog"] = "a0b2e4d8022dd7c61bccf7f01347529d",
	["mod.dialogs.VaultPlanSelector"] = "b809b4baf863f2a2d41912d098a49ad9",
}
local function mobilePointPlan(name, path, chunk)
	for _, id in ipairs(__addons_superload_order) do
		if id == "zomnibus" or id == "zomnibus_lite" then
			if not mobileAddonScript(path, plannerScripts[name]) then break end
			local function finish(...)
				require("mod.dialogs.MobilePointPlan")(package.loaded[name], id, name == "mod.dialogs.VaultPlanSelector")
				return ...
			end
			return function(...) return finish(chunk(...)) end
		end
	end
	return chunk
end

local te4_loader = function(name)
	local bname = name

	-- Base loader
	local bfile = "/"..bname:gsub("%.", "/")..".lua"
	local prev, err
	if fs.exists(bfile) then
		prev, err = loadfile(bfile)
		if not prev and err then
			error("Error while loading base '"..bfile.."':\n"..tostring(err))
			return nil
		end
	end

	if prev and plannerScripts[bname] then prev = mobilePointPlan(bname, bfile, prev) end
	name = name:gsub("%.", "/")
	for i = 1, #__addons_superload_order do
		local addon = __addons_superload_order[i]
		local fn = "/mod/addons/"..addon.."/superload/"..name..".lua"
		if fs.exists(fn) then
			local f, err = loadfile(fn)
			if not f and err then 
				error("Error while superloading '"..fn.."':\n"..tostring(err))
			end
			local base = prev
			local env = setmetatable({
				loadPrevious = function()
					print("FROM ", fn, "loading previous!")
					base(bname)
					return package.loaded[bname]
				end
			}, {__index=_G})
			setfenv(f, env)
			prev = mobileSuperload(addon, bname, fn, f, env)
		end
		if __addons_fn_superloads[addon] and __addons_fn_superloads[addon][bname] then
			print("FUNCTIONS FOUND", addon, bname)
			prev = apply_superloads(prev, __addons_fn_superloads[addon][bname])
		end
	end
	return prev
end

table.insert(package.loaders, 2, te4_loader)

local oldload = loadfile
local dlcd_loader = function(name)
	if not fs.exists("/"..name:gsub("%.", "/")..".lua.stub") then return end
	print("===DLCLOADER:class", "/"..name:gsub("%.", "/")..".lua.stub")
	local d = oldload("/"..name:gsub("%.", "/")..".lua.stub")()
	local data
	if profile.dlc_files.classes[name] then
		data = profile.dlc_files.classes[name]
		print("===DLCLOADER:class using preloaded file")
	else
		data = profile:getDLCD(d.name, d.version, name:gsub("%.", "/")..".lua")
		print("===DLCLOADER:class loaded", (data or ""):len())
	end
	return loadstring(data)
end
table.insert(package.loaders, 2, dlcd_loader)

loadfile = function(name)
	if not fs.exists(name..".stub") then return oldload(name) end
	print("===DLCLOADER:file", name..".stub")
	local d = oldload(name..".stub")()
	local data = profile:getDLCD(d.name, d.version, name)
	return loadstring(data)
end


-- RUN engine RUN !!
dofile("/engine/init.lua")
