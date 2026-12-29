-- Regression tests for Batch 69A / 69Ar:
-- 1. MainMenu mobile EXIT keybind confirmation (yesnoLongPopup, 320x240 width clamp, zh_hans locale)
-- 2. Real SavefilePipe:push() + drainHeadless() headless background checkpoint (0 screenshot, 0 waiter, 0 forceRedraw)
-- 3. Game:onAppBackground() guards, 15s cooldown, turn deduplication, and headless drain
-- 4. /__te4_code_pak__/ discovery manifest priority in loader/init.lua & engine/Module.lua
-- 5. GameOptions LuaJIT Safe Mode toggle & GameMenu conditional Rollback Last Save Import
-- 6. Mobile:syncAndroidGestureExclusionRects() physical scaling & signature throttling
-- 7. utils/pack-android-assets.py --mode code + --mode media split verification

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/thirdparty/?.lua;" .. package.path

local passed = 0
local failed = 0

local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

local function readFile(path)
	local f = assert(io.open(path, "rb"))
	local s = f:read("*a")
	f:close()
	return s
end

-- ============================================================================
-- 1. MainMenu mobile EXIT keybind -> yesnoLongPopup, 320x240 clamp, zh_hans
-- ============================================================================
do
	local src = readFile("game/engines/default/modules/boot/dialogs/MainMenu.lua")
	check(src:find('self%.key:addBind%("EXIT", function%(%) self:confirmExitGame%(true%) end%)'),
		"MainMenu binds EXIT on mobile to confirmExitGame(true)")

	local boot_zh = readFile("game/engines/default/modules/boot/data/locales/zh_hans.lua")
	local eng_zh = readFile("game/engines/default/data/locales/engine/zh_hans.lua")
	local exit_en = "Really exit T-Engine/ToME?\n\nPress Quit to close the app, or Cancel to stay on the main menu."
	check(boot_zh:find('t("Really exit T-Engine/ToME?\\n\\nPress Quit to close the app, or Cancel to stay on the main menu."', 1, true) ~= nil,
		"boot zh_hans.lua translates mobile EXIT confirmation prompt")
	check(eng_zh:find('t("Really exit T-Engine/ToME?\\n\\nPress Quit to close the app, or Cancel to stay on the main menu."', 1, true) ~= nil,
		"engine zh_hans.lua translates mobile EXIT confirmation prompt")

	local exit_called = 0
	local popup_calls = {}
	local mock_sw = 320
	local mock_Dialog = {
		yesnoLongPopup = function(_, title, text, w, fct, yes_t, no_t, no_leave, escape)
			popup_calls[#popup_calls + 1] = {
				title = title, text = text, w = w, fct = fct,
				yes_t = yes_t, no_t = no_t, no_leave = no_leave, escape = escape,
			}
		end,
	}
	local env = setmetatable({
		_M = {},
		Dialog = mock_Dialog,
		_t = function(s) return s end,
		util = { getHudSafeArea = function() return { x = 0, y = 0, w = mock_sw, h = 240 } end },
		core = { game = { exit_engine = function() exit_called = exit_called + 1 end } },
		game = { w = 320, h = 240 },
	}, { __index = _G })

	local fn_start = assert(src:find("function _M:confirmExitGame(use_long)", 1, true))
	local fn_end = assert(src:find("\nfunction _M:init()", fn_start, true))
	local fn_src = src:sub(fn_start, fn_end - 1)
	local chunk = assert(loadstring(fn_src, "MainMenu_confirmExitGame"))
	setfenv(chunk, env)
	chunk()

	local inst = {}
	env._M.confirmExitGame(inst, true)
	check(#popup_calls == 1, "confirmExitGame(true) opens yesnoLongPopup once")
	check(popup_calls[1].text == exit_en, "confirmExitGame(true) passes expected exit prompt string")
	check(popup_calls[1].w <= mock_sw - 48 and popup_calls[1].w == 272,
		"confirmExitGame(true) clamps popup width <= sw - 48 on 320x240 (got " .. tostring(popup_calls[1].w) .. ")")
	check(popup_calls[1].no_leave == false and popup_calls[1].escape == false,
		"confirmExitGame allows Back/ESC cancel returning false")
	-- Re-entry while open must be ignored
	env._M.confirmExitGame(inst, true)
	check(#popup_calls == 1, "confirmExitGame suppresses duplicate popups while open")
	-- Cancel resets guard
	popup_calls[1].fct(false)
	check(exit_called == 0 and inst._exit_confirm_open == false, "Cancel keeps app open and clears guard")
	-- Wide screen clamps to 400
	mock_sw = 1280
	env._M.confirmExitGame(inst, true)
	check(#popup_calls == 2 and popup_calls[2].w == 400, "confirmExitGame(true) caps popup width at 400 on wide screens")
	popup_calls[2].fct(true)
	check(exit_called == 1 and inst._exit_confirm_open == false, "Quit invokes core.game.exit_engine")
end

-- ============================================================================
-- 2. REAL engine.SavefilePipe:push() + drainHeadless() verification (B1/R1-M1)
-- ============================================================================
do
	-- Provide string.capitalize (from engine.utils) and lightweight engine stubs
	function string:capitalize()
		return self:sub(1, 1):upper() .. self:sub(2)
	end

	local screenshot_calls = 0
	local waiter_calls = 0
	local redraw_calls = 0
	local thread_save_calls = 0
	local save_game_serialized = 0
	local sleep_calls = 0
	local now_ms = 5000
	local worker_queue = {}
	local pop_countdown = 0
	local stall_worker = false

	package.loaded["engine.ui.Dialog"] = {
		simpleWaiter = function()
			waiter_calls = waiter_calls + 1
			return { done = function() end }
		end,
	}

	local MockSavefile = {}
	MockSavefile.__index = MockSavefile
	function MockSavefile.nameSaveGame(_, obj) return "game-" .. tostring(obj.id or 1) end
	function MockSavefile.new(savename, bg)
		return setmetatable({
			savename = savename,
			bg = bg,
			current_save_zip = "/tmp/mock/" .. tostring(savename) .. "/game.teag.tmp",
		}, MockSavefile)
	end
	function MockSavefile:saveGame(obj, no_dialog)
		save_game_serialized = save_game_serialized + 1
		worker_queue[#worker_queue + 1] = self.current_save_zip:gsub("%.tmp$", "")
	end
	function MockSavefile:saveScreenshot()
		screenshot_calls = screenshot_calls + 1
	end
	function MockSavefile:checkValidity()
		return true
	end
	function MockSavefile:close() end
	package.loaded["mock.Savefile"] = MockSavefile

	_G.util = { steamCanCloud = function() return false end }
	_G.config = { settings = { background_saves = false } } -- Deliberately false to verify headless skips forceWait!
	_G.core = {
		game = {
			resetLocale = function() end,
			getTime = function() return now_ms end,
			sleep = function(ms)
				sleep_calls = sleep_calls + 1
				now_ms = now_ms + (ms or 2)
			end,
		},
		display = {
			forceRedraw = function() redraw_calls = redraw_calls + 1 end,
		},
		serial = {
			beginArchive = function() return 1 end,
			endArchive = function() end,
			abortSave = function() return true end,
			threadSave = function()
				thread_save_calls = thread_save_calls + 1
				pop_countdown = stall_worker and 999999 or 2 -- Simulate yields before C worker returns
			end,
			popSaveReturn = function()
				if pop_countdown > 0 then
					pop_countdown = pop_countdown - 1
					return nil
				end
				local z = table.remove(worker_queue, 1)
				if z then return z, true end
				return nil
			end,
		},
	}
	_G.game = {
		takeScreenshot = function()
			screenshot_calls = screenshot_calls + 1
			return "BAD_SCREENSHOT"
		end,
		saveVersion = function() return "v1" end,
		registerCoroutine = function() end,
		log = function() end,
	}

	local SavefilePipe = require("engine.SavefilePipe")
	SavefilePipe.current = nil
	local pipe = SavefilePipe.new("mock.Savefile", 6)
	_G.savefile_pipe = pipe

	local fake_game_obj = {
		id = 42,
		cloneForSave = function(self) return { id = self.id }, 10 end,
	}

	pipe._bg_checkpoint_mode = true
	pipe:push("Hero", "game", fake_game_obj, "mock.Savefile", nil, { skip_screenshot = true, headless = true })
	pipe._bg_checkpoint_mode = false

	check(screenshot_calls == 0, "Real SavefilePipe:push in bg checkpoint mode makes ZERO takeScreenshot calls")
	check(waiter_calls == 0 and redraw_calls == 0, "Real SavefilePipe:push in headless mode skips forceWait even when background_saves=false")

	local ok_drain = pipe:drainHeadless(2500)
	check(ok_drain == true, "Real SavefilePipe:drainHeadless(2500) completes cleanly and returns true")
	check(save_game_serialized == 1, "Real SavefilePipe:drainHeadless actually serializes game.teag")
	check(thread_save_calls == 1, "Real SavefilePipe:drainHeadless dispatches core.serial.threadSave()")
	check(sleep_calls >= 1, "Real SavefilePipe:drainHeadless sleeps briefly while waiting for C save worker")
	check(#pipe.pipe == 0 and not pipe.saving and (not pipe.waiton or next(pipe.waiton) == nil),
		"Real SavefilePipe:drainHeadless leaves pipe fully idle")
	check(screenshot_calls == 0 and waiter_calls == 0 and redraw_calls == 0,
		"Real SavefilePipe:drainHeadless makes ZERO takeScreenshot, simpleWaiter, or forceRedraw calls")

	-- Timeout test: worker never pops within budget -> drainHeadless returns false promptly
	stall_worker = true
	pipe._bg_checkpoint_mode = true
	pipe:push("HeroTimeout", "game", fake_game_obj, "mock.Savefile", nil, { skip_screenshot = true, headless = true })
	pipe._bg_checkpoint_mode = false
	local ok_timeout = pipe:drainHeadless(10)
	check(ok_timeout == false, "Real SavefilePipe:drainHeadless returns false when time budget expires")
	check(waiter_calls == 0 and redraw_calls == 0, "Timeout path still makes ZERO UI/redraw calls")
	stall_worker = false
	SavefilePipe.current = nil
end

-- ============================================================================
-- 2b. REAL production Savefile.lua + SavefilePipe.lua (game + 1,300-object world)
-- ============================================================================
do
	local real_redraws = 0
	local real_screenshots = 0
	local real_waiters = 0
	local real_sleeps = 0
	local real_sleeps_during_ser = 0
	local real_thread_saves = 0
	local real_objects_saved = 0
	local real_now_ms = 10000
	local real_worker_queue = {}
	local real_pending_pops = 0
	local real_written_zips = {}

	package.loaded["engine.ui.Dialog"] = {
		simpleWaiter = function()
			real_waiters = real_waiters + 1
			return { done = function() end }
		end,
	}
	package.loaded["engine.Savefile"] = nil
	package.loaded["engine.SavefilePipe"] = nil

	_G._t = function(s) return s end
	_G.truncate_printlog = function() end
	_G.get_printlog = function() return {} end
	_G.engine = { interface = { PlayerHotkeys = { quickhotkeys = {} } } }
	_G.util = { steamCanCloud = function() return false end }
	_G.config = { settings = { background_saves = true } }
	_G.fs = {
		mkdir = function() end,
		open = function(path, mode)
			if mode == "r" then
				return { close = function() end }
			end
			return { write = function() end, close = function() end }
		end,
		getRealPath = function(p) return p end,
		mount = function() end,
		umount = function() end,
	}
	_G.core = {
		game = {
			resetLocale = function() end,
			getTime = function() return real_now_ms end,
			sleep = function(ms)
				real_sleeps = real_sleeps + 1
				if real_thread_saves == 0 then
					real_sleeps_during_ser = real_sleeps_during_ser + 1
				end
				real_now_ms = real_now_ms + (ms or 2)
			end,
		},
		display = {
			forceRedraw = function() real_redraws = real_redraws + 1 end,
		},
		wait = {
			manualTick = function() end,
		},
		serial = {
			beginArchive = function() return 1 end,
			endArchive = function() end,
			abortSave = function() return true end,
			threadSave = function()
				real_thread_saves = real_thread_saves + 1
				real_pending_pops = 2
			end,
			popSaveReturn = function()
				if real_pending_pops > 0 then
					real_pending_pops = real_pending_pops - 1
					return nil
				end
				local z = table.remove(real_worker_queue, 1)
				if z then return z, true end
				return nil
			end,
		},
	}

	local RealSavefile = require("engine.Savefile")
	local RealSavefilePipe = require("engine.SavefilePipe")
	RealSavefilePipe.current = nil
	local real_pipe = RealSavefilePipe.new("engine.Savefile", 6)
	_G.savefile_pipe = real_pipe

	local function makeSerializableGraph(count)
		local children = {}
		for i = 1, count do
			children[i] = {
				__CLASSNAME = "test.Obj",
				id = i,
				save = function()
					real_objects_saved = real_objects_saved + 1
				end,
			}
		end
		local root = {
			__CLASSNAME = "test.Root",
			__mod_info = { short_name = "tome", version = { 1, 7, 6 }, addons = {} },
			getSaveDescription = function() return { name = "Hero", description = "Test" } end,
			isLoadable = function() return true end,
			isTainted = function() return false end,
			cloneForSave = function(self) return self, count + 1 end,
			save = function(self)
				real_objects_saved = real_objects_saved + 1
				local cur_sf = RealSavefile:getCurrent()
				if cur_sf then
					for i = 1, #children do
						cur_sf:addToProcess(children[i])
					end
					local z = cur_sf.current_save_zip:gsub("%.tmp$", "")
					if not real_written_zips[z] then
						real_written_zips[z] = true
						real_worker_queue[#real_worker_queue + 1] = z
					end
				end
			end,
		}
		return root
	end

	_G.game = {
		takeScreenshot = function()
			real_screenshots = real_screenshots + 1
			return "BAD_SCREENSHOT"
		end,
		saveVersion = function() return "v1" end,
		registerCoroutine = function() end,
		log = function() end,
	}

	local game_graph = makeSerializableGraph(50)
	local world_graph = makeSerializableGraph(1300)

	real_pipe._bg_checkpoint_mode = true
	real_pipe:push("HeroBig", "game", game_graph, "engine.Savefile", nil, { skip_screenshot = true, headless = true })
	real_pipe:push("HeroBig", "world", world_graph, "engine.Savefile", nil, { skip_screenshot = true, headless = true })
	local ok_big = real_pipe:drainHeadless(2500)
	real_pipe._bg_checkpoint_mode = false

	check(ok_big == true,
		"69Ar2 M1/M2: real Savefile + SavefilePipe drains game (50) + world (1,300) within 2500ms budget")
	check(real_objects_saved == (51 + 1301),
		"69Ar2 M2: all 1,352 objects across game+world serialized (got " .. tostring(real_objects_saved) .. ")")
	check(real_thread_saves == 1,
		"69Ar2 M2: core.serial.threadSave() dispatched cleanly for batched game+world archives")
	check(real_sleeps_during_ser == 0,
		"69Ar2 M2: ZERO sleep() calls during 1,300+ Lua serialization yields (got " .. tostring(real_sleeps_during_ser) .. ")")
	check(real_sleeps == 2,
		"69Ar2 M2: sleep(2) called ONLY during native worker completion polling (got " .. tostring(real_sleeps) .. ")")
	check(real_redraws == 0,
		"69Ar2 M1: ZERO core.display.forceRedraw() calls in real Savefile.saveGame/saveWorld during drainHeadless")
	check(real_screenshots == 0 and real_waiters == 0,
		"69Ar2 M1: ZERO takeScreenshot() and ZERO Dialog:simpleWaiter() calls during drainHeadless")
	RealSavefilePipe.current = nil
end

-- ============================================================================
-- 3. Game:onAppBackground() guards, 15s cooldown, turn dedup, & drainHeadless
-- ============================================================================
do
	local eng_src = readFile("game/engines/default/engine/Game.lua")
	check(eng_src:find("function _M:onAppBackground%(%)"), "engine.Game defines default onAppBackground hook")

	local tome_src = readFile("game/modules/tome/class/Game.lua")
	local fn_start = assert(tome_src:find("function _M:onAppBackground()", 1, true))
	local fn_end = assert(tome_src:find("\n--- Take a screenshot", fn_start, true))
	local fn_src = tome_src:sub(fn_start, fn_end - 1)

	local Checkpoint = require "class.MobileCheckpoint"
	local request
	local now_ms = 10000
	local previous_core = _G.core
	-- The extracted hook and the production checkpoint module share one clock.
	_G.core = { game = { getTime = function() return now_ms end } }
	local saves = 0
	local drain_calls = 0
	local saw_bg_mode_during_save = false
	local mock_pipe = {
		saving = false,
		pipe = {},
		drainHeadless = function(self, max_ms)
			drain_calls = drain_calls + 1
			request.game.result, request.world.result = true, true
			return max_ms == 2500
		end,
	}
	local env = setmetatable({
		_M = {}, Checkpoint = Checkpoint,
		savefile_pipe = mock_pipe,
	}, { __index = _G })
	local chunk = assert(loadstring(fn_src, "TomeGame_onAppBackground"))
	setfenv(chunk, env)
	chunk()
	local onBg = env._M.onAppBackground

	local function makeGame(overrides)
		local g = {
			player = { dead = false },
			save_name = "Hero",
			creating_player = false,
			dialogs = {},
			turn = 10,
			saveGame = function(self)
				saw_bg_mode_during_save = (mock_pipe._bg_checkpoint_mode == true)
				request = Checkpoint.begin(self)
				check(request.started == now_ms, "checkpoint request uses the lifecycle clock")
				request.submitted = true
				if not mock_pipe._bg_checkpoint_mode then request.game.result, request.world.result = true, true end
				saves = saves + 1
			end,
		}
		if overrides then
			for k, v in pairs(overrides) do g[k] = v end
		end
		return g
	end

	check(onBg(makeGame({ player = { dead = true } })) == false and saves == 0, "onAppBackground skips dead player")
	check(onBg(makeGame({ creating_player = true })) == false and saves == 0, "onAppBackground skips creating_player")
	check(onBg(makeGame({ dialogs = { { __CLASSNAME = "mod.dialogs.Birther" } } })) == false and saves == 0,
		"onAppBackground skips when Birther dialog is open")
	check(onBg(makeGame({ dialogs = { { __CLASSNAME = "mod.dialogs.DeathDialog" } } })) == false and saves == 0,
		"onAppBackground skips when DeathDialog is open")

	mock_pipe.saving = true
	local g_live = makeGame()
	check(onBg(g_live) == false and saves == 0, "onAppBackground skips while savefile_pipe.saving is true")
	mock_pipe.saving = false
	mock_pipe.pipe = { { "pending" } }
	check(onBg(g_live) == false and saves == 0, "onAppBackground skips when savefile_pipe.pipe is non-empty")
	mock_pipe.pipe = {}

	check(onBg(g_live) == true and saves == 1 and drain_calls == 1 and saw_bg_mode_during_save,
		"onAppBackground enables _bg_checkpoint_mode, saves, and calls drainHeadless(2500)")
	check(mock_pipe._bg_checkpoint_mode == nil or mock_pipe._bg_checkpoint_mode == false,
		"onAppBackground restores _bg_checkpoint_mode after saveGame")

	now_ms = 20000
	g_live.turn = 15
	check(onBg(g_live) == false and saves == 1, "onAppBackground throttles within 15s cooldown")

	g_live.turn = 10
	now_ms = 30000
	check(onBg(g_live) == false and saves == 1, "onAppBackground skips when turn unchanged since last checkpoint")

	g_live.turn = 18
	check(onBg(g_live) == true and saves == 2 and drain_calls == 2,
		"onAppBackground saves & drains after >=15s when turn advanced")

	g_live.turn = 25
	g_live:saveGame()
	now_ms = 60000
	check(onBg(g_live) == false and saves == 3, "manual saveGame deduplicates same-turn background checkpoint")

	-- N1: If drainHeadless times out (returns false), cooldown applies, but turn is NOT marked saved so retry is allowed after cooldown
	local g_retry = makeGame({ turn = 40 })
	local orig_drain = mock_pipe.drainHeadless
	mock_pipe.drainHeadless = function() drain_calls = drain_calls + 1; return false end
	now_ms = 100000
	check(onBg(g_retry) == false and request.game.result == nil and request.world.result == nil and saves == 4,
		"69Ar2 N1: timed-out checkpoint sets cooldown without marking turn saved")
	-- Within 15s cooldown: throttled
	now_ms = 114999
	check(onBg(g_retry) == false and saves == 4, "69Ar2 N1: timed-out checkpoint still respects 15s cooldown")
	-- After 15s cooldown on the SAME turn: retry succeeds!
	mock_pipe.drainHeadless = orig_drain
	now_ms = 115000
	check(onBg(g_retry) == true and request.turn == 40 and request.game.result and request.world.result and saves == 5,
		"69Ar2 N1: same-turn retry succeeds after cooldown once drainHeadless completes")
	_G.core = previous_core
end

-- ============================================================================
-- 4. /__te4_code_pak__/ discovery manifest priority (R1-M2 / R2-M3)
-- ============================================================================
do
	local loader_src = readFile("game/loader/init.lua")
	check(loader_src:find('"/__te4_code_pak__/game/engines/"..f.."/engine/version.lua"', 1, true) ~= nil,
		"loader/init.lua checks /__te4_code_pak__/game/engines/<f>/engine/version.lua first")

	local mod_src = readFile("game/engines/default/engine/Module.lua")
	local fn_start = assert(mod_src:find("local function resolveCodePakModuleInit(dir)", 1, true))
	local fn_end = assert(mod_src:find("\nfunction _M:createModule(", fn_start, true))
	local fn_src = mod_src:sub(fn_start, fn_end - 1) .. "\nreturn resolveCodePakModuleInit"

	local existing = {
		["/__te4_code_pak__/game/modules/tome/init.lua"] = true,
		["/__te4_code_pak__/game/engines/default/modules/boot/init.lua"] = true,
	}
	local env = setmetatable({
		fs = { exists = function(p) return existing[p] == true end },
	}, { __index = _G })
	local chunk = assert(loadstring(fn_src, "Module_resolveCodePakModuleInit"))
	setfenv(chunk, env)
	local resolveInit = chunk()

	check(resolveInit("/modules/tome") == "/__te4_code_pak__/game/modules/tome/init.lua",
		"Module.lua resolves /modules/tome init.lua from /__te4_code_pak__ first")
	check(resolveInit("/modules/boot") == "/__te4_code_pak__/game/engines/default/modules/boot/init.lua",
		"Module.lua resolves /modules/boot init.lua from /__te4_code_pak__ first")
	check(resolveInit("/engines/default/modules/boot") == "/__te4_code_pak__/game/engines/default/modules/boot/init.lua",
		"Module.lua resolves /engines/default/modules/boot init.lua from /__te4_code_pak__ first")
	check(resolveInit("/modules/custom_mod") == nil,
		"Module.lua falls back to base dir/init.lua when module is absent from /__te4_code_pak__")
end

-- ============================================================================
-- 5. GameOptions LuaJIT Safe Mode toggle & GameMenu conditional Rollback
-- ============================================================================
do
	local opt_src = readFile("game/modules/tome/dialogs/GameOptions.lua")
	check(opt_src:find('id="mobile_no_jit_safe_mode"', 1, true) ~= nil,
		"GameOptions exposes mobile_no_jit_safe_mode item")
	check(opt_src:find("core%.game%.getAndroidNoJitSafeMode") ~= nil
		and opt_src:find("core%.game%.setAndroidNoJitSafeMode") ~= nil,
		"GameOptions bridges getAndroidNoJitSafeMode and setAndroidNoJitSafeMode")
	check(opt_src:find("Dialog%.simpleLongPopup", 1, true) ~= nil or opt_src:find("Dialog:simpleLongPopup", 1, true) ~= nil,
		"GameOptions uses width-bounded simpleLongPopup for safe-mode/rollback notices")

	local menu_src = readFile("game/engines/default/engine/dialogs/GameMenu.lua")
	check(menu_src:find('rollback_saves = { mtr("Rollback Last Save Import"', 1, true) ~= nil,
		"GameMenu defines rollback_saves action")
	check(menu_src:find("android_has_import_backup", 1, true) ~= nil
		and menu_src:find("core%.game%.hasImportBackup") ~= nil,
		"GameMenu gates rollback_saves on core.game.hasImportBackup()")
	check(menu_src:find("rollback_saves = 39", 1, true) ~= nil,
		"GameMenu ranks rollback_saves right after import_saves")
	check(menu_src:find("Dialog:yesnoLongPopup", 1, true) ~= nil,
		"GameMenu uses width-bounded yesnoLongPopup for rollback confirmation")
end

-- ============================================================================
-- 6. Mobile:syncAndroidGestureExclusionRects() physical scaling & throttling
-- ============================================================================
do
	local mob_src = readFile("game/modules/tome/class/uiset/Mobile.lua")
	local fn_start = assert(mob_src:find("function _M:syncAndroidGestureExclusionRects()", 1, true))
	local fn_end = assert(mob_src:find("\nfunction _M:resetPlaces()", fn_start, true))
	local fn_src = mob_src:sub(fn_start, fn_end - 1)

	local sent_calls = {}
	local is_android = true
	local env = setmetatable({
		_M = {},
		util = { isAndroid = function() return is_android end },
		core = {
			display = {
				size = function()
					return 1200, 540, true, false, 1200, 540, 2400, 1080
				end,
			},
			game = {
				setAndroidGestureExclusionRects = function(rects)
					sent_calls[#sent_calls + 1] = rects
					return true
				end,
			},
		},
	}, { __index = _G })
	local chunk = assert(loadstring(fn_src, "Mobile_syncAndroidGestureExclusionRects"))
	setfenv(chunk, env)
	chunk()
	local syncFn = env._M.syncAndroidGestureExclusionRects

	local hud = {
		layout = {
			bl_rect = { x = 0, y = 340, w = 200, h = 200 },
			br_rect = { x = 950, y = 340, w = 250, h = 200 },
			tl_rect = { x = 0, y = 0, w = 180, h = 70 },
			tr_rect = { x = 1000, y = 0, w = 200, h = 80 },
		},
	}

	check(syncFn(hud) == true and #sent_calls == 1, "syncAndroidGestureExclusionRects dispatches on first layout")
	check(#sent_calls[1] == 4, "syncAndroidGestureExclusionRects sends 4 corner rects")
	check(sent_calls[1][1].x == 0 and sent_calls[1][1].y == 680 and sent_calls[1][1].w == 400 and sent_calls[1][1].h == 400,
		"syncAndroidGestureExclusionRects scales logical coords to physical pixels")
	check(syncFn(hud) == false and #sent_calls == 1, "syncAndroidGestureExclusionRects throttles unchanged layout")
	hud.layout.bl_rect.y = 320
	check(syncFn(hud) == true and #sent_calls == 2, "syncAndroidGestureExclusionRects updates when layout changes")
	is_android = false
	hud.layout.bl_rect.y = 300
	check(syncFn(hud) == false and #sent_calls == 2, "syncAndroidGestureExclusionRects no-ops on non-Android")
end

-- ============================================================================
-- 7. utils/pack-android-assets.py --mode code + --mode media split verification
-- ============================================================================
do
	local py_cmd = [[python3 -B -c '
import subprocess, sys, tempfile, zipfile
from pathlib import Path

with tempfile.TemporaryDirectory(prefix="te4-69ar-pack-") as td:
    root = Path(td) / "repo"
    files = {
        "bootstrap/boot.lua": b"-- boot\n" * 50,
        "game/loader/init.lua": b"-- loader\n" * 50,
        "game/thirdparty/lib.lua": b"-- tp\n" * 50,
        "game/engines/default/data/font/DroidSans.ttf": b"TTFDATA" * 10,
        "game/engines/default/data/gfx/shaders/test.frag": b"void main(){}\n" * 20,
        "game/engines/default/data/gfx/shaders/test.vert": b"void main(){}\n" * 20,
        "game/modules/tome/init.lua": b"short_name = \"tome\"\n",
        "game/modules/tome/data/gfx/ui.png": b"\x89PNG\r\n\x1a\nDATA",
        "game/modules/tome/data/music/Alchemist.ogg": b"OggSDATA",
        "game/modules/tome/data/maps/test.tmx": b"<map/>\n",
        "game/modules/tome/data/chats/hello.chat": b"newChat{}\n",
        "game/modules/tome/data/texts/intro.txt": b"Welcome\n",
    }
    for rel, content in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(content)

    addon = Path(td) / "tome-chn-mod-1.7.6.teaa"
    addon.write_bytes(b"ADDON_BYTES")

    code_pak = Path(td) / "te4-code.pak"
    media_pak = Path(td) / "te4-assets-media.pak"
    full_pak = Path(td) / "te4-assets-full.pak"

    subprocess.run([sys.executable, "-B", "utils/pack-android-assets.py", "--mode", "code", "--root", str(root), "--output", str(code_pak)], check=True)
    subprocess.run([sys.executable, "-B", "utils/pack-android-assets.py", "--mode", "media", "--root", str(root), "--output", str(media_pak), "--include-addon", str(addon)], check=True)
    subprocess.run([sys.executable, "-B", "utils/pack-android-assets.py", "--mode", "full", "--root", str(root), "--output", str(full_pak), "--include-addon", str(addon)], check=True)

    with zipfile.ZipFile(code_pak) as zc, zipfile.ZipFile(media_pak) as zm, zipfile.ZipFile(full_pak) as zf:
        code_files = {zi.filename: zi for zi in zc.infolist() if not zi.is_dir()}
        media_files = {zi.filename: zi for zi in zm.infolist() if not zi.is_dir()}
        full_files = {zi.filename: zi for zi in zf.infolist() if not zi.is_dir()}

        assert all(zi.compress_type == zipfile.ZIP_DEFLATED for zi in code_files.values())
        assert all(zi.compress_type == zipfile.ZIP_STORED for zi in media_files.values())
        assert all(zi.compress_type == zipfile.ZIP_STORED for zi in full_files.values())
        assert set(code_files.keys()).isdisjoint(set(media_files.keys()))
        assert set(code_files.keys()) | set(media_files.keys()) == set(full_files.keys())

    bad = subprocess.run([sys.executable, "-B", "utils/pack-android-assets.py", "--mode", "code", "--root", str(root), "--output", str(code_pak), "--include-addon", str(addon)], capture_output=True)
    assert bad.returncode != 0

print("PACK_SPLIT_OK")
']]
	local p = assert(io.popen(py_cmd, "r"))
	local out = p:read("*a") or ""
	p:close()
	check(out:find("PACK_SPLIT_OK", 1, true) ~= nil, "pack-android-assets.py --mode code/media/full split verified")
end

print(string.format("mobile_native_69a_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
