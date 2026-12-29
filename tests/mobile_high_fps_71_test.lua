-- Regression tests for Batch 71: High refresh rate (90 / 120 FPS) display option
-- and Android Surface/Window refresh rate negotiation.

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
-- 1. VideoOptions Requested FPS slider range, clamping, persistence & setFPS
-- ============================================================================
do
	local orig_loaded = {}
	local stub_names = {
		"engine.class",
		"engine.ui.Dialog",
		"engine.ui.TreeList",
		"engine.ui.Textzone",
		"engine.ui.Separator",
		"engine.dialogs.GetQuantity",
		"engine.dialogs.GetQuantitySlider",
		"engine.dialogs.VideoOptions",
	}
	for _, name in ipairs(stub_names) do
		orig_loaded[name] = package.loaded[name]
	end

	local orig_G = {
		_t = _G._t,
		util = _G.util,
		config = _G.config,
		game = _G.game,
		core = _G.core,
	}

	function string:toTString() return self end

	local saved_settings = {}
	local set_fps_calls = {}
	local registered_dialogs = {}
	local drawn_items = {}
	local probe_mode = "fn"
	local probe_value = 120
	local is_android = true

	_G._t = function(s) return s end
	_G.util = {
		isAndroid = function() return is_android end,
		isMobileUI = function() return is_android end,
		bound = function(v, lo, hi)
			if v < lo then return lo end
			if v > hi then return hi end
			return v
		end,
	}
	_G.config = {
		settings = {
			window = { size = "1280x720 Windowed" },
			screen_zoom = 1,
			display_fps = 60,
			particles_density = 100,
			font_scale = 100,
			fbo_active = true,
			shaders_active = true,
			shaders_kind_adv = true,
			shaders_kind_distort = true,
			shaders_kind_volumetric = false,
			mouse_cursor = true,
			gamma_correction = 120,
			disable_tilesets = false,
		},
	}
	_G.game = {
		w = 1280,
		h = 720,
		registerDialog = function(_, dlg)
			registered_dialogs[#registered_dialogs + 1] = dlg
		end,
		unregisterDialog = function() end,
		saveSettings = function(_, name, data)
			saved_settings[#saved_settings + 1] = { name = name, data = data }
		end,
		setGamma = function() end,
		updateMouseCursor = function() end,
	}
	_G.core = {
		game = {
			setFPS = function(qty)
				set_fps_calls[#set_fps_calls + 1] = qty
			end,
		},
		display = {
			getTextBlended = function() return true end,
			setTextBlended = function() end,
			getMaxRefreshRate = function()
				if probe_mode == "error" then
					error("simulated probe failure")
				end
				return probe_value
			end,
		},
	}

	local function makeStubClass(tag)
		local M = {}
		M.__index = M
		function M.new(...)
			local o = setmetatable({ _tag = tag, _args = { ... } }, M)
			if tag == "Dialog" then
				o.iw = 900
				o.ih = 500
				o.uis = { {}, {} }
				o.key = { addBinds = function() end }
			elseif tag == "Textzone" then
				local t = select(1, ...) or {}
				o.w = t.width or 400
				o.h = t.height or 400
			elseif tag == "TreeList" then
				local t = select(1, ...) or {}
				o.tree = t.tree
				o.drawItem = function(_, item)
					drawn_items[#drawn_items + 1] = item
				end
			end
			return o
		end
		function M.init(self)
			self.iw = 900
			self.ih = 500
			self.uis = { {}, {} }
			self.key = { addBinds = function() end }
		end
		function M:loadUI() end
		function M:setFocus() end
		function M:setupUI() end
		return M
	end

	package.loaded["engine.class"] = nil
	package.loaded["engine.ui.Dialog"] = makeStubClass("Dialog")
	package.loaded["engine.ui.TreeList"] = makeStubClass("TreeList")
	package.loaded["engine.ui.Textzone"] = makeStubClass("Textzone")
	package.loaded["engine.ui.Separator"] = makeStubClass("Separator")
	package.loaded["engine.dialogs.GetQuantity"] = makeStubClass("GetQuantity")
	package.loaded["engine.dialogs.GetQuantitySlider"] = makeStubClass("GetQuantitySlider")
	package.loaded["engine.dialogs.VideoOptions"] = nil

	local VideoOptions = require("engine.dialogs.VideoOptions")

	local function findRequestedFpsItem(vo)
		for _, item in ipairs(vo.list or {}) do
			if tostring(item.name):find("Requested FPS", 1, true) then
				return item
			end
		end
		return nil
	end

	local cases = {
		{ label = "60 Hz panel", mode = "fn", val = 60, expect_max = 60 },
		{ label = "90 Hz panel", mode = "fn", val = 90, expect_max = 90 },
		{ label = "120 Hz panel", mode = "fn", val = 120, expect_max = 120 },
		{ label = "144 Hz panel", mode = "fn", val = 144, expect_max = 144 },
		{ label = "240 Hz panel", mode = "fn", val = 240, expect_max = 240 },
		{ label = "360 Hz clamped to 240", mode = "fn", val = 360, expect_max = 240 },
		{ label = "30 Hz clamped to 60", mode = "fn", val = 30, expect_max = 60 },
		{ label = "nil probe falls back to 120", mode = "fn", val = nil, expect_max = 120 },
		{ label = "NaN probe falls back to 120", mode = "fn", val = 0 / 0, expect_max = 120 },
		{ label = "erroring probe falls back to 120", mode = "error", val = nil, expect_max = 120 },
	}

	for _, tc in ipairs(cases) do
		probe_mode = tc.mode
		probe_value = tc.val
		_G.config.settings.display_fps = 60
		registered_dialogs = {}
		local vo = VideoOptions.new()
		local fps_item = findRequestedFpsItem(vo)
		check(fps_item ~= nil, tc.label .. ": Requested FPS item present")
		if fps_item then
			fps_item.fct(fps_item)
			local slider = registered_dialogs[#registered_dialogs]
			check(slider ~= nil and slider._tag == "GetQuantitySlider", tc.label .. ": opened GetQuantitySlider")
			if slider then
				local prompt, default_val, min_v, max_v, step_v =
					slider._args[2], slider._args[3], slider._args[4], slider._args[5], slider._args[6]
				check(prompt == ("From 5 to %d"):format(tc.expect_max),
					tc.label .. ": prompt matches dynamic max (" .. tostring(prompt) .. ")")
				check(min_v == 5 and max_v == tc.expect_max and step_v == 1,
					tc.label .. ": slider range [5, " .. tostring(tc.expect_max) .. "] step 1 (got [" .. tostring(min_v) .. ", " .. tostring(max_v) .. "])")
				check(default_val == math.min(60, tc.expect_max),
					tc.label .. ": initial value bounded within slider range")
			end
		end
	end

	-- Missing getMaxRefreshRate function falls back cleanly to 120
	local orig_probe_fn = _G.core.display.getMaxRefreshRate
	_G.core.display.getMaxRefreshRate = nil
	registered_dialogs = {}
	do
		local vo = VideoOptions.new()
		local fps_item = findRequestedFpsItem(vo)
		fps_item.fct(fps_item)
		local slider = registered_dialogs[#registered_dialogs]
		check(slider._args[5] == 120 and slider._args[2] == "From 5 to 120",
			"Missing core.display.getMaxRefreshRate defaults slider max to 120")
	end
	_G.core.display.getMaxRefreshRate = orig_probe_fn

	-- Persisted display_fps=120 clamps initial value when moved to a 60 Hz display
	probe_mode = "fn"
	probe_value = 60
	_G.config.settings.display_fps = 120
	registered_dialogs = {}
	do
		local vo = VideoOptions.new()
		local fps_item = findRequestedFpsItem(vo)
		fps_item.fct(fps_item)
		local slider = registered_dialogs[#registered_dialogs]
		check(slider._args[3] == 60 and slider._args[5] == 60,
			"Initial slider value clamps saved 120 FPS to 60 on 60 Hz display")
	end

	-- Selecting 120 FPS on 120 Hz display persists, updates config, calls core.game.setFPS(120), redraws item
	probe_mode = "fn"
	probe_value = 120
	_G.config.settings.display_fps = 60
	saved_settings = {}
	set_fps_calls = {}
	drawn_items = {}
	registered_dialogs = {}
	do
		local vo = VideoOptions.new()
		local fps_item = findRequestedFpsItem(vo)
		fps_item.fct(fps_item)
		local slider = registered_dialogs[#registered_dialogs]
		local cb = slider._args[7]
		check(type(cb) == "function", "Requested FPS slider provides callback")
		cb(120)
		check(_G.config.settings.display_fps == 120, "Callback updates config.settings.display_fps to 120")
		check(fps_item.status(fps_item) == "120", "Status displays 120")
		check(#set_fps_calls == 1 and set_fps_calls[1] == 120, "Callback invokes core.game.setFPS(120)")
		check(#saved_settings == 1 and saved_settings[1].name == "display_fps"
			and saved_settings[1].data == "display_fps = 120\n",
			"Callback persists display_fps = 120 to display_fps.cfg")
		check(#drawn_items == 1 and drawn_items[1] == fps_item, "Callback redraws VideoOptions list item")

		-- Callback clamps below-min and above-max values
		cb(1)
		check(_G.config.settings.display_fps == 5 and set_fps_calls[2] == 5,
			"Callback clamps qty < 5 to 5")
		cb(999)
		check(_G.config.settings.display_fps == 120 and set_fps_calls[3] == 120,
			"Callback clamps qty > max_fps to max_fps (120)")
	end

	-- Restore globals & loaded modules
	for _, name in ipairs(stub_names) do
		package.loaded[name] = orig_loaded[name]
	end
	for k, v in pairs(orig_G) do
		_G[k] = v
	end
end

-- ============================================================================
-- 2. zh_hans.lua dynamic translation key verification
-- ============================================================================
do
	local zh_src = readFile("game/engines/default/data/locales/engine/zh_hans.lua")
	local map_t = {}
	local env = {
		locale = function() end,
		section = function() end,
		setFlag = function() end,
		forceFontPackage = function() end,
		t = function(src, dst, tag)
			map_t[src] = { dst = dst, tag = tag }
		end,
	}
	local chunk = assert(loadstring(zh_src, "zh_hans.lua"))
	setfenv(chunk, env)
	chunk()

	check(map_t["From 5 to %d"] ~= nil and map_t["From 5 to %d"].dst == "从 5 到 %d",
		"zh_hans.lua translates 'From 5 to %d' -> '从 5 到 %d'")
	check(map_t["From 5 to %d"] ~= nil and (map_t["From 5 to %d"].dst):format(120) == "从 5 到 120",
		"zh_hans.lua dynamic format renders '从 5 到 120'")
	check(map_t["From 5 to 60"] ~= nil and map_t["From 5 to 60"].dst == "从 5 到 60",
		"zh_hans.lua preserves legacy 'From 5 to 60' key")
end

-- ============================================================================
-- 3. Game.lua adaptive FPS cap at display_fps = 120 (10 / 15 / 120 wake)
-- ============================================================================
do
	local game_src = readFile("game/modules/tome/class/Game.lua")
	local g_start = assert(game_src:find("function _M:computeAndroidForegroundFpsCap(", 1, true))
	local g_end = assert(game_src:find("\n--- Called when a dialog is registered", g_start, true))
	local sent_caps = {}
	local is_android = true
	local mock_cfg = { settings = { display_fps = 120 } }
	local prev_tm = package.loaded["engine.TouchManager"]
	package.loaded["engine.TouchManager"] = {
		hasInertia = function() return false end,
		getActiveCount = function() return 0 end,
		isPinching = function() return false end,
	}
	local g_env = setmetatable({
		_M = {},
		util = { isAndroid = function() return is_android end },
		config = mock_cfg,
		savefile_pipe = { saving = false, pipe = {} },
		core = {
			game = {
				setAndroidForegroundFpsCap = function(cap)
					sent_caps[#sent_caps + 1] = cap
					return true
				end,
			},
		},
	}, { __index = _G })
	local g_chunk = assert(loadstring(game_src:sub(g_start, g_end - 1), "Game_adaptive120"))
	setfenv(g_chunk, g_env)
	g_chunk()

	local g = {
		turn = 1,
		paused = true,
		dialogs = {},
		player = { running = false, resting = false, changed = false },
		uiset = { isAdaptiveFpsBusy = function() return false end },
		level = {
			data = {},
			foreground_particle = nil,
			map = {
				mx = 5,
				my = 5,
				particles = {},
				_map = { getScroll = function() return 0, 0 end },
			},
		},
		flyers = { flyers = {} },
		bignews = { list = nil },
		wasd_state = { cnt = 0 },
		computeAndroidForegroundFpsCap = g_env._M.computeAndroidForegroundFpsCap,
		syncAndroidForegroundFpsCap = g_env._M.syncAndroidForegroundFpsCap,
	}

	-- Initial snapshot marks busy (0 = full 120 FPS)
	check(g:syncAndroidForegroundFpsCap(1000) == true and sent_caps[#sent_caps] == 0,
		"120 FPS adaptive: initial frame stays uncapped (0)")
	-- Static paused map >= 1500 ms throttles to 15 FPS
	check(g:syncAndroidForegroundFpsCap(2600) == true and sent_caps[#sent_caps] == 15,
		"120 FPS adaptive: static map throttles to 15 FPS")
	-- Player action wakes immediately back to 0 (120 FPS)
	check(g:syncAndroidForegroundFpsCap(2700, true) == true and sent_caps[#sent_caps] == 0,
		"120 FPS adaptive: player activity wakes immediately back to full 120 FPS (cap=0)")
	-- Static dialog >= 1000 ms throttles to 10 FPS
	g.dialogs = { { name = "VideoOptions" } }
	check(g:computeAndroidForegroundFpsCap(3000) == 0,
		"120 FPS adaptive: opening dialog resets static timer -> 0")
	check(g:syncAndroidForegroundFpsCap(4100) == true and sent_caps[#sent_caps] == 10,
		"120 FPS adaptive: static dialog throttles to 10 FPS")
	-- Closing dialog wakes immediately back to 0 (120 FPS)
	g.dialogs = {}
	check(g:syncAndroidForegroundFpsCap(4200) == true and sent_caps[#sent_caps] == 0,
		"120 FPS adaptive: closing dialog wakes immediately back to full 120 FPS (cap=0)")

	-- Desktop never throttles at 120 FPS
	is_android = false
	check(g:computeAndroidForegroundFpsCap(99999) == 0,
		"120 FPS adaptive: desktop never throttles")

	package.loaded["engine.TouchManager"] = prev_tm
end

-- ============================================================================
-- 4. Real StatusBox runtime timing invariant across 30 / 60 / 120 FPS
-- ============================================================================
do
	local orig_base = package.loaded["engine.ui.Base"]
	local orig_sb = package.loaded["dialogs.elements.StatusBox"]
	local orig_cfg = _G.config

	local last_alpha = nil
	local BaseStub = {}
	BaseStub.__index = BaseStub
	function BaseStub.init(self, t)
		self.font_h = 16
		self.font_bold = {}
		self.mouse = { reset = function() end }
		self.key = { reset = function() end }
		self.drawFontLine = function(_, _, txt) return { w = #(txt or "") * 8, h = 16 } end
		self.textureToScreen = function(_, _, _, _, _, _, _, alpha)
			last_alpha = alpha
		end
		if self.generate then self:generate() end
	end

	package.loaded["engine.ui.Base"] = BaseStub
	package.loaded["dialogs.elements.StatusBox"] = nil
	local StatusBox = require("dialogs.elements.StatusBox")

	local function runStatusBoxAtFps(fps)
		_G.config = { settings = { display_fps = fps } }
		local sb = StatusBox.new{ width = 200, delay = 1 }
		sb:setTextColor("Saved!", { r = 255, g = 255, b = 255 })

		-- Simulate 2.0 seconds of frames at 30 keyframes/sec regardless of display_fps
		local step_per_frame = 30 / fps
		local accum = 0
		local total_kf = 0
		local alpha_at_1s = nil
		local alpha_at_1_25s = nil
		local alpha_at_1_5s = nil
		local alpha_at_2s = nil
		local min_alpha = 999

		local total_frames = fps * 2
		for f = 1, total_frames do
			accum = accum + step_per_frame
			local kf = math.floor(accum + 1e-9)
			accum = accum - kf
			total_kf = total_kf + kf
			last_alpha = nil
			sb:display(0, 0, kf)
			if last_alpha < min_alpha then min_alpha = last_alpha end
			if f == fps then alpha_at_1s = last_alpha end
			if f == math.floor(fps * 1.25 + 0.5) then alpha_at_1_25s = last_alpha end
			if f == math.floor(fps * 1.5 + 0.5) then alpha_at_1_5s = last_alpha end
			if f == total_frames then alpha_at_2s = last_alpha end
		end
		return {
			total_kf = total_kf,
			a1 = alpha_at_1s,
			a125 = alpha_at_1_25s,
			a15 = alpha_at_1_5s,
			a2 = alpha_at_2s,
			min_a = min_alpha,
		}
	end

	local r30 = runStatusBoxAtFps(30)
	local r60 = runStatusBoxAtFps(60)
	local r120 = runStatusBoxAtFps(120)

	check(r30.total_kf == 60 and r60.total_kf == 60 and r120.total_kf == 60,
		"StatusBox simulation advances 60 keyframes over 2.0s at 30/60/120 FPS")
	check(r30.a1 == 1 and r60.a1 == 1 and r120.a1 == 1,
		"StatusBox stays opaque (alpha=1) at t=1.0s across 30/60/120 FPS")
	check(math.abs(r30.a125 - 0.5) < 0.1 and math.abs(r60.a125 - 0.5) < 0.1 and math.abs(r120.a125 - 0.5) < 0.1,
		"StatusBox fades linearly near alpha=0.5 at t=1.25s identically across 30/60/120 FPS")
	check(r30.a15 == 0 and r60.a15 == 0 and r120.a15 == 0,
		"StatusBox finishes fade-out (alpha=0) at t=1.5s identically across 30/60/120 FPS")
	check(r30.a2 == 0 and r60.a2 == 0 and r120.a2 == 0 and r30.min_a >= 0 and r60.min_a >= 0 and r120.min_a >= 0,
		"StatusBox clamps alpha >= 0 after fade completion across 30/60/120 FPS")

	-- Nil delay boundary: never crashes and remains opaque
	_G.config = { settings = { display_fps = 120 } }
	local sb_nil = StatusBox.new{ width = 200, delay = nil }
	sb_nil:setTextColor("Persistent", { r = 255, g = 255, b = 255 })
	last_alpha = nil
	sb_nil:display(0, 0, 100)
	check(sb_nil.frame_delay == nil and last_alpha == 1,
		"StatusBox handles t.delay == nil safely and stays at alpha=1")

	package.loaded["engine.ui.Base"] = orig_base
	package.loaded["dialogs.elements.StatusBox"] = orig_sb
	_G.config = orig_cfg
end

-- ============================================================================
-- 5. C / Java / init.lua source contract verification
-- ============================================================================
do
	local main_src = readFile("src/main.c")
	check(main_src:find("period_ns = 1000000000ULL / (Uint64)fps;", 1, true) ~= nil,
		"src/main.c computes nanosecond timer period cleanly for high FPS (120 FPS -> 8333333 ns)")
	check(main_src:find('#include "keyframe_clock.h"', 1, true) ~= nil
		and main_src:find("te4_advance_keyframe_clock(", 1, true) ~= nil
		and main_src:find("(uint64_t)SDL_GetTicksNS()", 1, true) ~= nil,
		"src/main.c drives 30 Hz keyframes via elapsed-time te4_advance_keyframe_clock")
	check(main_src:find("te4_android_set_preferred_refresh_rate", 1, true) ~= nil
		and main_src:find('GetMethodID(env, cls, "setPreferredRefreshRate", "(I)V")', 1, true) ~= nil
		and main_src:find("(void)SDL_SetAtomicInt(&last_notified_android_fps, 0);", 1, true) ~= nil,
		"src/main.c calls TE4Activity.setPreferredRefreshRate(int) via JNI and resets cache on main() entry")
	check(main_src:find("setupDisplayTimerInternal(wake_fps, FALSE);", 1, true) ~= nil
		and main_src:find("setupDisplayTimerInternal(requested_fps_idle, FALSE);", 1, true) ~= nil,
		"src/main.c never triggers Android refresh-rate mode switch on adaptive wake or focus-idle")

	local core_src = readFile("src/core_lua.c")
	check(core_src:find('{"getMaxRefreshRate", sdl_get_max_refresh_rate}', 1, true) ~= nil
		and core_src:find('te4_call_android_int_method("getMaxDisplayRefreshRate")', 1, true) ~= nil
		and core_src:find("SDL_GetDesktopDisplayMode(display)", 1, true) ~= nil
		and core_src:find("SDL_GetFullscreenDisplayModes(display, &count)", 1, true) ~= nil,
		"src/core_lua.c exposes core.display.getMaxRefreshRate with Android JNI + SDL3 fallback")

	local init_src = readFile("game/engines/default/engine/init.lua")
	check(init_src:find("display_fps = 30", 1, true) ~= nil
		and init_src:find('if not loaded_config_files["display_fps.cfg"] then\n\t\tconfig.settings.display_fps = 60', 1, true) ~= nil,
		"init.lua preserves desktop default 30 FPS and Android first-run default 60 FPS")

	local java_src = readFile("android/app/src/main/java/org/te4/tome4/TE4Activity.java")
	check(java_src:find("public int getMaxDisplayRefreshRate()", 1, true) ~= nil
		and java_src:find("public void setPreferredRefreshRate(int targetFps)", 1, true) ~= nil
		and java_src:find("resolvePreferredDisplayModeId(chosen)", 1, true) ~= nil
		and java_src:find("refreshRateSurfaceHolder", 1, true) ~= nil
		and java_src:find("CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS", 1, true) ~= nil
		and java_src:find("FRAME_RATE_COMPATIBILITY_DEFAULT", 1, true) ~= nil,
		"TE4Activity.java implements getMaxDisplayRefreshRate, setPreferredRefreshRate, mode-id reset, original-holder removal, and Surface.setFrameRate")
end

print(string.format("mobile_high_fps_71_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
