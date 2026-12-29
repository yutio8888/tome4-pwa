-- Unit tests for Batch 43 (Pure Lua mobile startup/save/FPS performance):
--   1. Savefile:md5Upload & Savefile:md5Check skip 10 MB read & MD5 when offline/unauthenticated/hash_valid=false,
--      and run normally when online authenticated with hash_valid=true
--   2. Savefile:saveGame & Savefile:saveWorld skip collectgarbage("collect") when no_dialog=true,
--      and keep it when no_dialog=false/nil
--   3. Module.lua skips addonMD5 & module MD5 in offline/unauthenticated/cheat mode, preserves compute_md5_only
--      and online authenticated validation
--   4. engine/init.lua sets default display_fps=60 on mobile offline when display_fps.cfg is absent,
--      preserves user display_fps.cfg, preserves safeMode=10, and keeps desktop PC at 30

local os_exit = os.exit
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path

local total_pass, total_fail = 0, 0
local scenarios_pass, scenarios_fail = 0, 0

local function assert_true(cond, msg)
	if cond then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error("ASSERT FAIL: " .. tostring(msg or "expected truthy"), 2) end
end
local function assert_false(cond, msg)
	if not cond then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error("ASSERT FAIL: " .. tostring(msg or "expected falsy"), 2) end
end
local function assert_eq(a, b, msg)
	if a == b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT EQ FAIL (%s): got %s, expected %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end

local function run_scenario(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		scenarios_pass = scenarios_pass + 1
		print("PASS: " .. name)
	else
		scenarios_fail = scenarios_fail + 1
		print("FAIL: " .. name .. "\n" .. tostring(err))
	end
end

-- =========================================================================
-- Minimal Engine Mocks
-- =========================================================================
_G._t = function(s) return s end
_G.truncate_printlog = function() end
_G.get_printlog = function() return {} end
_G.util = { serialize = function() return "" end, steamCanCloud = function() return false end }
_G.engine = _G.engine or {}
_G.engine.interface = { PlayerHotkeys = { quickhotkeys = {} } }
_G.config = { settings = { cheat = false, disable_all_connectivity = true } }
package.loaded["config"] = _G.config

local fs_open_calls = 0
local md5_calls = 0
local set_save_id_calls = 0
local check_save_id_calls = 0
local gc_collect_calls = 0

_G.fs = {
	open = function()
		fs_open_calls = fs_open_calls + 1
		return {
			read = function() return "SAVE_BYTES" end,
			write = function() end,
			close = function() end,
		}
	end,
	mkdir = function() end,
	exists = function() return false end,
	mount = function() end,
	getRealPath = function(p) return p end,
	list = function() return {} end,
}

package.loaded["md5"] = {
	sumhexa = function(s)
		md5_calls = md5_calls + 1
		return "deadbeef"
	end,
}
package.loaded["zlib"] = {}
package.loaded["engine.ui.Dialog"] = {
	simpleWaiter = function() return { done = function() end } end,
}
_G.savefile_pipe = {
	pushGeneric = function(_, _, fn) end,
}
_G.core = {
	display = { forceRedraw = function() end },
	game = { getTime = function() return 1000 end },
}
_G.profile = {
	auth = nil,
	hash_valid = false,
	setSaveID = function() set_save_id_calls = set_save_id_calls + 1 end,
	checkSaveID = function()
		check_save_id_calls = check_save_id_calls + 1
		return function() return true end
	end,
}
_G.game = {
	__mod_info = { short_name = "tome", version_name = "tome-1.7.6", version = { 1, 7, 6 }, addons = {} },
	getPlayer = function() return { getUUID = function() return "uuid-1" end } end,
	getSaveDescription = function() return { name = "test", description = "" } end,
	isLoadable = function() return true end,
	isTainted = function() return false end,
	save_name = "test",
}

-- =========================================================================
-- Scenario 1 & 2: Savefile md5Upload / md5Check & saveGame / saveWorld GC
-- =========================================================================
run_scenario("1. Savefile:md5Upload & md5Check skip I/O+MD5 offline and run online", function()
	local Savefile = require "engine.Savefile"
	local sf = setmetatable({
		save_dir = "/save/test/",
		md5_types = { game = true, world = true },
	}, { __index = Savefile })

	-- 1a. Offline / unauthenticated (auth = nil) -> zero fs.open, zero md5
	_G.profile.auth = nil
	_G.profile.hash_valid = false
	fs_open_calls, md5_calls, set_save_id_calls, check_save_id_calls = 0, 0, 0, 0
	sf:md5Upload("game", "game.teag")
	assert_eq(fs_open_calls, 0, "md5Upload skips fs.open when unauthenticated")
	assert_eq(md5_calls, 0, "md5Upload skips md5.sumhexa when unauthenticated")
	assert_eq(set_save_id_calls, 0, "md5Upload skips profile:setSaveID when unauthenticated")

	local chk_fn = sf:md5Check("game", "game.teag")
	assert_eq(fs_open_calls, 0, "md5Check skips fs.open when unauthenticated")
	assert_eq(md5_calls, 0, "md5Check skips md5.sumhexa when unauthenticated")
	assert_eq(chk_fn(), false, "md5Check returns false closure when unauthenticated")

	-- 1b. Authenticated but hash_valid = false -> still skips I/O + MD5
	_G.profile.auth = { name = "player" }
	_G.profile.hash_valid = false
	sf:md5Upload("game", "game.teag")
	local chk_fn2 = sf:md5Check("game", "game.teag")
	assert_eq(fs_open_calls, 0, "skips fs.open when hash_valid == false")
	assert_eq(md5_calls, 0, "skips md5.sumhexa when hash_valid == false")
	assert_eq(chk_fn2(), false, "md5Check returns false closure when hash_valid == false")

	-- 1c. Non-MD5 type still returns true closure
	local chk_other = sf:md5Check("level", "level.teal")
	assert_eq(chk_other(), true, "non-md5 type returns true closure")

	-- 1d. Online authenticated with hash_valid = true -> reads & computes MD5 normally
	_G.profile.auth = { name = "player" }
	_G.profile.hash_valid = true
	sf:md5Upload("game", "game.teag")
	assert_eq(fs_open_calls, 1, "online md5Upload opens savefile")
	assert_eq(md5_calls, 1, "online md5Upload computes MD5")
	assert_eq(set_save_id_calls, 1, "online md5Upload calls profile:setSaveID")

	local chk_online = sf:md5Check("game", "game.teag")
	assert_eq(fs_open_calls, 2, "online md5Check opens savefile")
	assert_eq(md5_calls, 2, "online md5Check computes MD5")
	assert_eq(check_save_id_calls, 1, "online md5Check calls profile:checkSaveID")
	assert_eq(chk_online(), true, "online md5Check returns profile:checkSaveID result")
end)

run_scenario("2. Savefile:saveGame & saveWorld skip full GC when no_dialog=true, keep GC when interactive", function()
	local Savefile = require "engine.Savefile"
	local orig_cg = _G.collectgarbage
	_G.collectgarbage = function(opt, ...)
		if opt == "collect" then gc_collect_calls = gc_collect_calls + 1 end
		return orig_cg(opt, ...)
	end

	local sf = setmetatable({
		save_dir = "/save/test/",
		short_name = "test",
		saveObject = function() return 1 end,
	}, { __index = Savefile })

	gc_collect_calls = 0
	sf:saveGame(_G.game, true)
	assert_eq(gc_collect_calls, 0, "saveGame(game, true) skips full collectgarbage")
	sf:saveWorld({}, true)
	assert_eq(gc_collect_calls, 0, "saveWorld(world, true) skips full collectgarbage")

	sf:saveGame(_G.game, false)
	assert_eq(gc_collect_calls, 1, "saveGame(game, false) runs full collectgarbage")
	sf:saveWorld({}, nil)
	assert_eq(gc_collect_calls, 2, "saveWorld(world, nil) runs full collectgarbage")

	_G.collectgarbage = orig_cg
end)

-- =========================================================================
-- Scenario 3: Module.lua offline/unauthenticated/cheat MD5 skip vs online & compute_md5_only
-- =========================================================================
run_scenario("3. Module.lua skips addonMD5 offline/unauthenticated/cheat, preserves compute_md5_only & online", function()
	package.loaded["engine.PlayerProfile"] = {}
	package.loaded["engine.version"] = { 1, 7, 6 }
	package.loaded["engine.ui.Base"] = {}
	package.loaded["engine.UserChat"] = {}
	package.loaded["engine.Module"] = nil
	_G.__module_extra_info = {}

	local Module = require "engine.Module"
	local addon_md5_calls = 0
	local fake_mod = setmetatable({
		addonMD5 = function() addon_md5_calls = addon_md5_calls + 1; return "abc123" end,
	}, { __index = Module })

	local function run_load_addon()
		local mod = { short_name = "tome", addons = {} }
		local add = { short_name = "chn", version_name = "tome-chn-1.0", version = { 1, 0, 0 }, dir = "/addons/chn" }
		local hashlist, hooks = {}, {}
		fake_mod:loadAddon(mod, add, hashlist, hooks)
		return hashlist
	end

	-- 3a. Offline (disable_all_connectivity=true) -> skips addonMD5
	_G.config.settings = { cheat = false, disable_all_connectivity = true }
	_G.profile.auth = nil
	_G.__module_extra_info = {}
	assert_true(Module:shouldSkipOfflineHash(), "shouldSkipOfflineHash true when offline")
	addon_md5_calls = 0
	local hl = run_load_addon()
	assert_eq(addon_md5_calls, 0, "loadAddon skips addonMD5 when offline")
	assert_eq(#hl, 0, "hashlist empty when offline")

	-- 3b. Unauthenticated on PC (disable_all_connectivity=false, auth=nil) -> skips addonMD5
	_G.config.settings = { cheat = false, disable_all_connectivity = false }
	_G.profile.auth = nil
	assert_true(Module:shouldSkipOfflineHash(), "shouldSkipOfflineHash true when unauthenticated")
	hl = run_load_addon()
	assert_eq(addon_md5_calls, 0, "loadAddon skips addonMD5 when unauthenticated")

	-- 3c. Cheat mode even when authenticated -> skips addonMD5
	_G.config.settings = { cheat = true, disable_all_connectivity = false }
	_G.profile.auth = { name = "user" }
	assert_true(Module:shouldSkipOfflineHash(), "shouldSkipOfflineHash true in cheat mode")
	hl = run_load_addon()
	assert_eq(addon_md5_calls, 0, "loadAddon skips addonMD5 in cheat mode")

	-- 3d. Online authenticated (auth ~= nil, cheat=false, offline=false) -> computes addonMD5!
	_G.config.settings = { cheat = false, disable_all_connectivity = false }
	_G.profile.auth = { name = "user" }
	assert_false(Module:shouldSkipOfflineHash(), "shouldSkipOfflineHash false when online authenticated")
	hl = run_load_addon()
	assert_eq(addon_md5_calls, 1, "loadAddon computes addonMD5 when online authenticated")
	assert_eq(#hl, 1, "hashlist populated when online authenticated")

	-- 3e. compute_md5_only developer tool -> NEVER skips even if offline/cheat!
	_G.config.settings = { cheat = true, disable_all_connectivity = true }
	_G.profile.auth = nil
	_G.__module_extra_info = { compute_md5_only = "/tmp/out.md5" }
	assert_false(Module:shouldSkipOfflineHash(), "shouldSkipOfflineHash false when compute_md5_only is set")
	hl = run_load_addon()
	assert_eq(addon_md5_calls, 2, "loadAddon computes addonMD5 for compute_md5_only")
	_G.__module_extra_info = {}
end)

-- =========================================================================
-- Scenario 4: engine/init.lua mobile default display_fps = 60
-- =========================================================================
run_scenario("4. engine/init.lua sets display_fps=60 on mobile offline, respects display_fps.cfg, safeMode=10, PC=30", function()
	-- Extract and execute the real config/mobile/safeMode block directly from game/engines/default/engine/init.lua
	local f = assert(io.open("game/engines/default/engine/init.lua", "r"))
	local src = f:read("*a")
	f:close()
	local i1 = assert(src:find("if util.isMobileOffline%(%) then", 1), "mobile offline block found in init.lua")
	local i2 = assert(src:find("if util.isMobileOffline%(%) and not config.settings.locale then", i1), "locale block found in init.lua")
	local snippet = src:sub(i1, i2 - 1)
	local chunk = assert(loadstring(snippet, "init_lua_mobile_fps_block"))

	local function run_init_block(opts)
		local env = {
			config = { settings = { display_fps = opts.loaded_fps or 30 } },
			loaded_config_files = opts.loaded_cfg or {},
			util = {
				isMobileOffline = function() return opts.mobile_offline == true end,
				removeForceSafeBoot = function() end,
			},
			fs = { exists = function() return false end },
			core = {
				game = { disableConnectivity = function() end },
				display = {
					safeMode = function() return opts.safe_mode == true end,
					forceSafeMode = function() end,
				},
			},
			table = table,
			ipairs = ipairs,
		}
		setfenv(chunk, env)
		chunk()
		return env.config.settings.display_fps
	end

	assert_eq(run_init_block({ mobile_offline = true }), 60, "mobile offline without display_fps.cfg -> 60 FPS")
	assert_eq(run_init_block({ mobile_offline = true, loaded_fps = 45, loaded_cfg = { ["display_fps.cfg"] = true } }), 45, "mobile offline with user display_fps.cfg -> preserves 45 FPS")
	assert_eq(run_init_block({ mobile_offline = true, safe_mode = true }), 10, "mobile offline safeMode -> 10 FPS")
	assert_eq(run_init_block({ mobile_offline = false }), 30, "desktop PC -> keeps 30 FPS")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
