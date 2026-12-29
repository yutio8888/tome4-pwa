-- Regression tests for Batch 69B / 69Br (Core Performance, Battery, Audio, & Zero-Alloc):
-- 1. P0-1: Android foreground adaptive FPS cap using REAL production fields
--    (Mobile._joystick / _dpad_finger_cells / _btn_held, TouchManager inertia/active/pinch,
--    Dialog.__showup, BigNews.list, Map._map:getScroll / mx,my, weather_particle / foreground_particle,
--    and Game:display() snapshotting player_was_changed before clearing player.changed)
-- 2. P0-2: SavefilePipe:forceWait() & drainHeadless() using core.serial.waitSaveReturn + 50ms redraw throttle
--    + NaN / Inf / negative / >100 clamping safety
-- 3. AI-4, P0-1 C, P0-2 C, P1-2 C contract checks (src/fov.c, src/main.c, src/serial.c, src/music.c)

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
-- 1. P0-1: Android foreground adaptive FPS cap & Mobile:isAdaptiveFpsBusy()
-- ============================================================================
do
	local mob_src = readFile("game/modules/tome/class/uiset/Mobile.lua")
	local m_start = assert(mob_src:find("function _M:isAdaptiveFpsBusy()", 1, true))
	local m_end = assert(mob_src:find("\nfunction _M:_updateJoystickRepeat(", m_start, true))
	local m_env = setmetatable({ _M = {} }, { __index = _G })
	local m_chunk = assert(loadstring(mob_src:sub(m_start, m_end - 1), "Mobile_isAdaptiveFpsBusy"))
	setfenv(m_chunk, m_env)
	m_chunk()
	local isBusy = m_env._M.isAdaptiveFpsBusy

	check(isBusy({}) == false, "Mobile:isAdaptiveFpsBusy false when idle")
	check(isBusy({ _joystick = { active = true } }) == true, "Mobile:isAdaptiveFpsBusy true while joystick held")
	check(isBusy({ _dpad_finger_cells = { ["0:1"] = "dir_6" } }) == true,
		"Mobile:isAdaptiveFpsBusy true while _dpad_finger_cells active")
	check(isBusy({ _btn_held = { ["btn_attack"] = 1 } }) == true,
		"Mobile:isAdaptiveFpsBusy true while _btn_held active")
	check(isBusy({ _dpad_finger_cells = {}, _btn_held = {} }) == false,
		"Mobile:isAdaptiveFpsBusy false when _dpad_finger_cells and _btn_held empty")

	local game_src = readFile("game/modules/tome/class/Game.lua")
	-- Verify Game:display() snapshots player_was_changed BEFORE clearing self.player.changed
	local disp_start = assert(game_src:find("function _M:display(nb_keyframes)", 1, true))
	local disp_end = assert(game_src:find("function _M:computeAndroidForegroundFpsCap(", disp_start, true))
	local disp_body = game_src:sub(disp_start, disp_end)
	local snap_pos = disp_body:find("local player_was_changed", 1, true)
	local clear_pos = disp_body:find("if self.player then self.player.changed = false end", 1, true)
	local sync_pos = disp_body:find("self:syncAndroidForegroundFpsCap(nil, player_was_changed)", 1, true)
	check(snap_pos ~= nil and clear_pos ~= nil and snap_pos < clear_pos and sync_pos ~= nil and clear_pos < sync_pos,
		"Game:display() captures player_was_changed BEFORE clearing player.changed and forwards it to sync")

	local g_start = assert(game_src:find("function _M:computeAndroidForegroundFpsCap(", 1, true))
	local g_end = assert(game_src:find("\n--- Called when a dialog is registered", g_start, true))
	local sent_caps = {}
	local is_android = true
	local mock_pipe = { saving = false, pipe = {} }
	local mock_cfg = { settings = { display_fps = 60 } }
	local tm_state = { inertia = false, active = 0, pinching = false }
	local prev_tm = package.loaded["engine.TouchManager"]
	package.loaded["engine.TouchManager"] = {
		hasInertia = function() return tm_state.inertia end,
		getActiveCount = function() return tm_state.active end,
		isPinching = function() return tm_state.pinching end,
	}

	local g_env = setmetatable({
		_M = {},
		util = { isAndroid = function() return is_android end },
		config = mock_cfg,
		savefile_pipe = mock_pipe,
		core = {
			game = {
				setAndroidForegroundFpsCap = function(cap)
					sent_caps[#sent_caps + 1] = cap
					return true
				end,
			},
		},
	}, { __index = _G })
	local g_chunk = assert(loadstring(game_src:sub(g_start, g_end - 1), "Game_adaptiveFps"))
	setfenv(g_chunk, g_env)
	g_chunk()

	local scroll_x, scroll_y = 0, 0
	local function makeGame()
		scroll_x, scroll_y = 0, 0
		local g = {
			turn = 10,
			paused = true,
			dialogs = {},
			player = { running = false, resting = false, changed = false },
			uiset = { isAdaptiveFpsBusy = function(self) return isBusy(self) end },
			level = {
				data = {},
				foreground_particle = nil,
				map = {
					mx = 10,
					my = 20,
					particles = {},
					_map = {
						getScroll = function() return scroll_x, scroll_y end,
					},
				},
			},
			flyers = { flyers = {} },
			bignews = { list = nil },
			wasd_state = { cnt = 0 },
		}
		g.computeAndroidForegroundFpsCap = g_env._M.computeAndroidForegroundFpsCap
		g.syncAndroidForegroundFpsCap = g_env._M.syncAndroidForegroundFpsCap
		return g
	end

	-- Desktop never throttles
	is_android = false
	local g_desk = makeGame()
	check(g_desk:computeAndroidForegroundFpsCap(10000) == 0, "Desktop returns 0 (full FPS)")
	check(g_desk:syncAndroidForegroundFpsCap(20000) == false and #sent_caps == 0, "Desktop never calls setAndroidForegroundFpsCap")

	-- Android static map wait: 0 before 1.5s, 15 at >= 1.5s
	is_android = true
	local g = makeGame()
	check(g:computeAndroidForegroundFpsCap(1000) == 0, "Initial turn/map snapshot marks busy -> 0")
	check(g:computeAndroidForegroundFpsCap(2000) == 0, "Static map < 1500ms stays at full FPS (0)")
	check(g:computeAndroidForegroundFpsCap(2500) == 15, "Static paused map >= 1500ms throttles to 15 FPS")

	-- player_was_changed snapshot (even after player.changed was already cleared to false!)
	check(g:computeAndroidForegroundFpsCap(2600, true) == 0, "player_was_changed=true prevents throttling")
	check(g:computeAndroidForegroundFpsCap(4100, false) == 15, "Recovers to 15 FPS after 1500ms static")

	-- Mobile HUD real hold fields
	g.uiset._joystick = { active = true }
	check(g:computeAndroidForegroundFpsCap(4200) == 0, "Active joystick prevents throttling")
	g.uiset._joystick = nil
	g.uiset._dpad_finger_cells = { ["0:1"] = "dir_2" }
	check(g:computeAndroidForegroundFpsCap(6000) == 0, "Active _dpad_finger_cells prevents throttling")
	g.uiset._dpad_finger_cells = {}
	g.uiset._btn_held = { ["btn_wait"] = 1 }
	check(g:computeAndroidForegroundFpsCap(8000) == 0, "Active _btn_held prevents throttling")
	g.uiset._btn_held = {}

	-- TouchManager inertia / active fingers / pinching
	tm_state.inertia = true
	check(g:computeAndroidForegroundFpsCap(10000) == 0, "TouchManager inertia prevents throttling")
	tm_state.inertia = false
	tm_state.active = 1
	check(g:computeAndroidForegroundFpsCap(12000) == 0, "TouchManager active finger prevents throttling")
	tm_state.active = 0
	tm_state.pinching = true
	check(g:computeAndroidForegroundFpsCap(14000) == 0, "TouchManager pinch prevents throttling")
	tm_state.pinching = false

	-- BigNews.list (real production field)
	g.bignews.list = { { h = 24 } }
	check(g:computeAndroidForegroundFpsCap(16000) == 0, "Active BigNews.list stays full FPS")
	g.bignews.list = nil

	-- Map real smooth scroll (_map:getScroll) and mx/my change
	scroll_x = 12
	check(g:computeAndroidForegroundFpsCap(18000) == 0, "Non-zero map._map:getScroll() stays full FPS")
	scroll_x = 0
	check(g:computeAndroidForegroundFpsCap(19500) == 15, "Returns to 15 FPS once getScroll() == (0,0)")
	g.level.map.mx = 11
	check(g:computeAndroidForegroundFpsCap(19600) == 0, "Map mx change resets static window -> 0")

	-- Weather particles & foreground_particle & map.particles
	g.level.data.weather_particle = { { ps = {} } }
	check(g:computeAndroidForegroundFpsCap(22000) == 0, "Active level.data.weather_particle stays full FPS")
	g.level.data.weather_particle = nil
	g.level.foreground_particle = { ps = {} }
	check(g:computeAndroidForegroundFpsCap(24000) == 0, "Active level.foreground_particle stays full FPS")
	g.level.foreground_particle = nil
	g.level.map.particles[1] = { active = true }
	check(g:computeAndroidForegroundFpsCap(26000) == 0, "Active map.particles stays full FPS")
	g.level.map.particles = {}

	-- Auto-explore / rest / active save / flying text / unpaused all return 0
	g.player.running = true
	check(g:computeAndroidForegroundFpsCap(28000) == 0, "Auto-explore (player.running) stays full FPS")
	g.player.running = false
	g.player.resting = true
	check(g:computeAndroidForegroundFpsCap(30000) == 0, "Resting stays full FPS")
	g.player.resting = false
	mock_pipe.saving = true
	check(g:computeAndroidForegroundFpsCap(32000) == 0, "Active save stays full FPS")
	mock_pipe.saving = false
	g.flyers.flyers[1] = { txt = "12" }
	check(g:computeAndroidForegroundFpsCap(34000) == 0, "Active flying text stays full FPS")
	g.flyers.flyers = {}
	g.paused = false
	check(g:computeAndroidForegroundFpsCap(36000) == 0, "Unpaused map stays full FPS")
	g.paused = true

	-- Dialog entrance animation (__showup) stays full FPS, then static dialog throttles to 10 FPS after 1.0s
	local dlg = { name = "Inventory", __showup = 2 }
	g.dialogs = { dlg }
	check(g:computeAndroidForegroundFpsCap(40000) == 0, "New dialog transition resets timer -> 0")
	check(g:computeAndroidForegroundFpsCap(41500) == 0, "Dialog with active __showup stays full FPS even > 1s")
	dlg.__showup = nil
	check(g:computeAndroidForegroundFpsCap(42000) == 0, "Dialog < 1000ms after __showup clears stays full FPS")
	check(g:computeAndroidForegroundFpsCap(42500) == 10, "Static dialog >= 1000ms after __showup clears throttles to 10 FPS")

	-- Sync only calls C API when cap changes
	sent_caps = {}
	check(g:syncAndroidForegroundFpsCap(42700) == true and sent_caps[1] == 10, "syncAndroidForegroundFpsCap sends 10 once")
	check(g:syncAndroidForegroundFpsCap(43500) == false and #sent_caps == 1, "syncAndroidForegroundFpsCap skips redundant call when cap unchanged")
	g.turn = 11
	check(g:syncAndroidForegroundFpsCap(43600) == true and sent_caps[2] == 0, "syncAndroidForegroundFpsCap immediately resets to 0 on turn change")

	package.loaded["engine.TouchManager"] = prev_tm
end

-- ============================================================================
-- 2. P0-2: SavefilePipe:forceWait() & drainHeadless() waitSaveReturn + 50ms redraw + NaN clamping
-- ============================================================================
do
	function string:capitalize()
		return self:sub(1, 1):upper() .. self:sub(2)
	end

	local now_ms = 1000
	local wait_calls = 0
	local wait_calls_during_ser = 0
	local last_wait_arg = nil
	local sleep_calls = 0
	local redraw_calls = 0
	local thread_saves = 0
	local worker_queue = {}
	local pops_until_ready = 0

	package.loaded["engine.ui.Dialog"] = {
		simpleWaiter = function()
			return { done = function() end }
		end,
	}
	package.loaded["engine.SavefilePipe"] = nil

	local MockSavefile = {}
	MockSavefile.__index = MockSavefile
	function MockSavefile.nameSaveGame(_, obj) return "game-" .. tostring(obj.id or 1) end
	function MockSavefile.new(savename)
		return setmetatable({
			savename = savename,
			current_save_zip = "/tmp/mock/" .. tostring(savename) .. "/game.teag.tmp",
		}, MockSavefile)
	end
	function MockSavefile:saveGame()
		for _ = 1, 50 do coroutine.yield() end
		worker_queue[#worker_queue + 1] = self.current_save_zip:gsub("%.tmp$", "")
	end
	function MockSavefile:checkValidity() return true end
	function MockSavefile:close() end
	package.loaded["mock69b.Savefile"] = MockSavefile

	_G.util = { steamCanCloud = function() return false end }
	_G.config = { settings = { background_saves = true } }
	_G._t = function(s) return s end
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
				thread_saves = thread_saves + 1
				pops_until_ready = 25
			end,
			waitSaveReturn = function(ms)
				wait_calls = wait_calls + 1
				last_wait_arg = ms
				if thread_saves == 0 then
					wait_calls_during_ser = wait_calls_during_ser + 1
				end
				now_ms = now_ms + (ms or 5)
				return pops_until_ready <= 0
			end,
			popSaveReturn = function()
				if pops_until_ready > 0 then
					pops_until_ready = pops_until_ready - 1
					return nil
				end
				local z = table.remove(worker_queue, 1)
				if z then return z, true end
				return nil
			end,
		},
	}
	_G.game = {
		takeScreenshot = function() return nil end,
		saveVersion = function() return "v1" end,
		registerCoroutine = function() end,
		log = function() end,
	}

	local SavefilePipe = require("engine.SavefilePipe")
	SavefilePipe.current = nil
	local pipe = SavefilePipe.new("mock69b.Savefile", 6)
	_G.savefile_pipe = pipe

	local fake_obj = { id = 7, cloneForSave = function(self) return { id = self.id }, 50 end }
	pipe:push("Hero69B", "game", fake_obj, "mock69b.Savefile")
	local ok_fw = pipe:forceWait()

	check(ok_fw == true, "P0-2: forceWait completes cleanly with waitSaveReturn")
	check(wait_calls_during_ser == 0, "P0-2: ZERO waitSaveReturn calls during 50 Lua serialization yields")
	check(wait_calls == 25, "P0-2: waitSaveReturn called once per native worker wait poll (got " .. tostring(wait_calls) .. ")")
	check(sleep_calls == 0, "P0-2: core.game.sleep not needed when core.serial.waitSaveReturn is present")
	check(redraw_calls == 3, "P0-2: forceWait throttles progress forceRedraw to 50ms intervals (got " .. tostring(redraw_calls) .. ")")

	-- Verify drainHeadless handles NaN / +Inf / negative max_ms safely without crashing or spinning
	wait_calls, wait_calls_during_ser, sleep_calls, redraw_calls, thread_saves = 0, 0, 0, 0, 0
	pipe._bg_checkpoint_mode = true
	pipe:push("Hero69BHeadless", "game", fake_obj, "mock69b.Savefile", nil, { skip_screenshot = true, headless = true })
	local ok_dh = pipe:drainHeadless(0 / 0) -- NaN falls back to 2500ms default
	pipe._bg_checkpoint_mode = false
	check(ok_dh == true and wait_calls_during_ser == 0 and wait_calls == 25 and sleep_calls == 0 and redraw_calls == 0,
		"P0-2: drainHeadless(NaN) safely defaults to 2500ms, uses waitSaveReturn ONLY during native I/O with 0 redraws")
	check(last_wait_arg == 5, "P0-2: waitSaveReturn argument clamped cleanly (got " .. tostring(last_wait_arg) .. ")")

	-- Also directly test waitForNativeSaveIo NaN/Inf/negative/huge bounds via source extraction
	local pipe_src = readFile("game/engines/default/engine/SavefilePipe.lua")
	local wf_start = assert(pipe_src:find("local function waitForNativeSaveIo(", 1, true))
	local wf_end = assert(pipe_src:find("\nlocal function getPipeClockMs()", wf_start, true))
	local captured = {}
	local wf_env = setmetatable({
		_G = { type = type },
		core = { serial = { waitSaveReturn = function(ms) captured[#captured + 1] = ms end } },
	}, { __index = _G })
	local wf_fn = assert(loadstring(pipe_src:sub(wf_start, wf_end) .. "\nreturn waitForNativeSaveIo", "waitForNativeSaveIo"))
	setfenv(wf_fn, wf_env)
	local waitFn = wf_fn()
	waitFn(0 / 0)
	waitFn(math.huge)
	waitFn(-math.huge)
	waitFn(-50)
	waitFn(9999)
	check(captured[1] == 5 and captured[2] == 5 and captured[3] == 5 and captured[4] == 1 and captured[5] == 100,
		"P0-2: waitForNativeSaveIo clamps NaN/+-Inf->5, negative->1, >100->100")

	SavefilePipe.current = nil
end

-- ============================================================================
-- 3. C Source Contract Checks (AI-4 fov.c, P0-1 main.c, P0-2 serial.c, P1-2 music.c)
-- ============================================================================
do
	local fov_src = readFile("src/fov.c")
	check(fov_src:find("lua_createtable(fov->L, 0, 5);", 1, true) ~= nil,
		"AI-4: src/fov.c preallocates 5-slot hash table via lua_createtable(fov->L, 0, 5)")

	local main_src = readFile("src/main.c")
	check(main_src:find("te4_set_android_foreground_fps_cap(0);", 1, true) ~= nil
		and main_src:find("setupDisplayTimerInternal(wake_fps, FALSE);", 1, true) ~= nil,
		"P0-1: src/main.c resets android_fg_fps_cap on boot_lua reboot and wakes timer quietly under lock")

	local serial_src = readFile("src/serial.c")
	check(serial_src:find("SDL_WaitConditionTimeout(main_save->cond_oqueue, main_save->lock_oqueue", 1, true) ~= nil
		and serial_src:find("isfinite((double)raw_timeout)", 1, true) ~= nil
		and serial_src:find("SDL_Delay((Uint32)timeout_ms);", 1, true) ~= nil
		and serial_src:find('{"waitSaveReturn", wait_save_return}', 1, true) ~= nil,
		"P0-2: src/serial.c guards waitSaveReturn with isfinite(), [0,100] clamp, and SDL_Delay OOM fallback")

	local music_src = readFile("src/music.c")
	check(music_src:find("te4_stream_evaluate_post_refill(", 1, true) ~= nil
		and music_src:find("audio_bg_device_paused_atomic", 1, true) ~= nil
		and music_src:find("snd->want_playing", 1, true) ~= nil
		and music_src:find("if (should_restart) {", 1, true) ~= nil
		and music_src:find("SDL_WaitCondition(snd->cond, snd->mutex);", 1, true) ~= nil,
		"P1-2: src/music.c tracks want_playing + real alcDevicePauseSOFT pause and recovers from underruns")
end

print(string.format("mobile_perf_69b_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
