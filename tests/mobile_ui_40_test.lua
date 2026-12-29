-- Unit tests for Batch 40:
--   1. GameOptions: mobile_move_control (dpad/joystick) & mobile_autofight_hp (0/40/50/60/75, default 60)
--      cycling, persistence via saveSettings, immediate layout refresh + joystick reset, and Reset Defaults
--   2. Mobile.quantizeJoystickDir: 8-way direction boundaries, deadzone, and +/-4.5 deg hysteresis
--   3. Virtual 8-way joystick lifecycle: outer press immediate step, 260ms/145ms repeat (<=1 step/frame),
--      center tap MOVE_STAY (suppressed in targeting), drag out/change dir, release/cancel/dialog stop
--   4. DCSS-style [攻] performAutoFight: 60% low-HP guard, fog-of-war strict visibility, melee bump,
--      archery T_SHOOT with clear bolt, A* 1-step approach + known-trap abort, wilderness/targeting/no-enemy guard
--   5. Layout matrix: sidebar + floating (90-case narrow matrix) autofight_btn zero overlap & in-bounds

local os_exit = os.exit
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	if modname:sub(1, 4) == "mod." then
		local p = "game/modules/tome/" .. modname:sub(5):gsub("%.", "/") .. ".lua"
		local f = loadfile(p)
		if f then return f end
	end
end)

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
local function assert_ge(a, b, msg)
	if a >= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT GE FAIL (%s): got %s < %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end
local function assert_le(a, b, msg)
	if a <= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT LE FAIL (%s): got %s > %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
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

local function make_class(methods)
	local cls = methods or {}
	cls.__index = cls
	cls.new = function(...)
		local obj = setmetatable({}, cls)
		if obj.init then obj:init(...) end
		return obj
	end
	return cls
end

-- =========================================================================
-- Minimal Engine Mocks
-- =========================================================================
_G._t = function(s) return s end
function string:tformat(...) return self:format(...) end
function string:toTString()
	local s = self
	return setmetatable({ s }, { __tostring = function() return s end })
end

_G.config = { settings = { mobile_ui = true, locale = "zh_hans", tome = {}, cheat = false } }
package.loaded["config"] = _G.config
_G.profile = { auth = nil }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 }, GOLD = { r = 255, g = 215, b = 0 } }
_G.fs = { exists = function() return false end }
_G.rng = { range = function(a) return a end }

local mock_now_ms = 1000
local mock_dp_scale = 1.44
local mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
local mock_win_w, mock_win_h = 1707, 771
local haptic_calls = {}

_G.core = {
	display = {
		size = function() return mock_win_w, mock_win_h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getScale = function() return mock_dp_scale end,
		FBOActive = function() return true end,
		glScissor = function() end,
		newFont = function(_, sz)
			local h = sz or 16
			return setmetatable({}, {
				__index = {
					lineSkip = function() return h end,
					size = function(_, s) return #(tostring(s or "")) * 8, h end,
					draw = function(_, s) return { { w = #(tostring(s or "")) * 8, h = h, _tex_w = 64, _tex_h = h, _tex = { toScreenFull = function() end } } } end,
					setStyle = function() end,
				},
			})
		end,
		drawQuad = function() end,
		drawQuadPart = function() end,
	},
	game = {
		getTime = function() return mock_now_ms end,
		getFrameTime = function() return mock_now_ms end,
	},
	key = { modState = function() return false end, setTextInput = function() end },
	mouse = { get = function() return 0, 0, 0 end, setTouchMouseEvents = function() return true end },
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
}

_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return _G.config.settings.locale == "zh_hans" end,
	dp = function(v) return v * mock_dp_scale end,
	bound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	minBound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	haptic = function(kind) haptic_calls[#haptic_calls + 1] = kind end,
}

package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, TRAP = 3, ACTOR = 4 }
package.loaded["engine.Shader"] = { allow = false, new = function() return nil end }
package.loaded["engine.TouchManager"] = { isSynthesizing = function() return false end, long_press_ms = 380 }
package.loaded["engine.KeyBind"] = { init = function() end, new = function() return { addBinds = function() end, addCommands = function() end } end }
package.loaded["engine.KeyCommand"] = { new = function() return { addBinds = function() end, addCommands = function() end } end }
package.loaded["engine.HotkeysIconsDisplay"] = make_class{
	init = function(self) end,
	enableShadow = function() end,
	resize = function() end,
}
package.loaded["engine.ui.Base"] = make_class{
	ui = "metal",
	getUITexture = function() return { w = 8, h = 8, t = { toScreenFull = function() end } } end,
	makeFrame = function() return { b2 = { h = 8 }, b4 = { w = 8 }, b6 = { w = 8 }, b8 = { h = 8 } } end,
	drawFrame = function() end,
}
package.loaded["engine.Mouse"] = make_class{
	init = function(self) self.areas = {} end,
	registerZone = function(self, x, y, w, h, fct, mode, name)
		local d = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, mode = mode, name = name }
		table.insert(self.areas, 1, d)
		return d
	end,
	unregisterZone = function(self, name)
		for i = #self.areas, 1, -1 do
			if self.areas[i].name == name or self.areas[i] == name then table.remove(self.areas, i) end
		end
	end,
	getZone = function(self, name)
		for i = 1, #self.areas do
			if self.areas[i].name == name then return self.areas[i] end
		end
		return nil
	end,
}
package.loaded["mod.class.uiset.Minimalist"] = make_class{
	init = function(self)
		self.init_font = "/data/font/DroidSans.ttf"
		self.init_size_font = 16
		self.init_font_h = 20
		self.places = {
			player = { x = 0, y = 0, w = 200, h = 100, a = 1 },
			party = { x = 0, y = 100, w = 200, h = 60, a = 1 },
			buffs = { x = 0, y = 160, w = 200, h = 80, a = 1 },
			gamelog = { x = 0, y = 240, w = 200, h = 100, a = 1 },
			hotkeys = { x = 0, y = 600, w = 400, h = 80, a = 1 },
			minimap = { x = 1400, y = 0, w = 180, h = 140, a = 1 },
			tooltips = { x = 1400, y = 140, w = 180, h = 100, a = 1 },
		}
		self.mouse = require("engine.Mouse").new()
	end,
	setupDisplayMode = function() end,
	resizeIconsHotkeysToolbar = function() end,
	resetPlaces = function() end,
	displayBuffs = function() end,
	displayParty = function() end,
	display = function() end,
	checkGameOption = function() end,
}

local captured_yesno = {}
package.loaded["engine.ui.Dialog"] = make_class{
	yesnoPopup = function(_, title, text, fct)
		captured_yesno[#captured_yesno + 1] = { title = title, text = text, fct = fct }
	end,
	listPopup = function() end,
	simplePopup = function() end,
}
package.loaded["engine.ui.Textzone"] = make_class{}
package.loaded["engine.ui.Separator"] = make_class{}
package.loaded["engine.ui.ListColumns"] = make_class{}
package.loaded["engine.ui.Tabs"] = make_class{}
package.loaded["engine.Module"] = {}
package.loaded["engine.dialogs.GetQuantity"] = make_class{}
package.loaded["engine.dialogs.GetQuantitySlider"] = make_class{}
package.loaded["engine.dialogs.GetText"] = make_class{}
package.loaded["engine.ui.GetQuantity"] = make_class{}
package.loaded["engine.ui.GetQuantitySlider"] = make_class{}
package.loaded["engine.ui.Checkbox"] = make_class{}
package.loaded["engine.ui.Button"] = make_class{}

-- =========================================================================
-- Scenario 1: GameOptions mobile_move_control & mobile_autofight_hp
-- =========================================================================
run_scenario("1. GameOptions mobile_move_control & mobile_autofight_hp persistence, refresh, and reset", function()
	local saved = {}
	local refresh_calls = 0
	local reset_js_calls = 0
	_G.game = {
		w = mock_win_w, h = mock_win_h,
		saveSettings = function(_, name, data) saved[name] = data end,
		uiset = {
			dpad_visible = true,
			applyMobileLayout = function(_, resync) if resync then refresh_calls = refresh_calls + 1 end end,
			resetJoystickState = function() reset_js_calls = reset_js_calls + 1 end,
			isTabletScreen = function() return false end,
		},
	}

	package.loaded["mod.dialogs.GameOptions"] = nil
	local GameOptions = require "mod.dialogs.GameOptions"
	local dlg = setmetatable({
		c_desc = { w = 300, h = 200 },
		c_list = { drawItem = function() end },
		switchTo = function() end,
	}, { __index = GameOptions })

	_G.config.settings.mobile_move_control = nil
	_G.config.settings.mobile_autofight_hp = nil
	dlg:generateListMobile()

	local by_id = {}
	for _, it in ipairs(dlg.list) do by_id[it.id] = it end
	assert_true(by_id.mobile_move_control ~= nil, "mobile_move_control item present")
	assert_true(by_id.mobile_autofight_hp ~= nil, "mobile_autofight_hp item present")

	-- Default labels
	assert_eq(by_id.mobile_move_control.status(), "方向键（默认）", "move control defaults to D-Pad")
	assert_eq(by_id.mobile_autofight_hp.status(), "60%（默认）", "autofight HP defaults to 60%")

	-- Toggle move control -> joystick, saves, resets joystick, refreshes layout
	by_id.mobile_move_control.fct(by_id.mobile_move_control)
	assert_eq(_G.config.settings.mobile_move_control, "joystick", "move control toggled to joystick")
	assert_eq(by_id.mobile_move_control.status(), "虚拟摇杆", "move control status shows 虚拟摇杆")
	assert_eq(refresh_calls, 1, "applyMobileLayout(true) called on move control toggle")
	assert_eq(reset_js_calls, 1, "resetJoystickState() called on move control toggle")
	assert_true(saved.mobile_settings and saved.mobile_settings:find('mobile_move_control = "joystick"', 1, true) ~= nil, "joystick persisted to mobile_settings.cfg")

	-- Cycle autofight HP: 60 -> 75 -> 0 -> 40 -> 50 -> 60
	local expected_hp = { 75, 0, 40, 50, 60 }
	local expected_lbl = { "75%", "关闭", "40%", "50%", "60%（默认）" }
	for i = 1, #expected_hp do
		by_id.mobile_autofight_hp.fct(by_id.mobile_autofight_hp)
		assert_eq(_G.config.settings.mobile_autofight_hp, expected_hp[i], "autofight HP cycle step " .. i)
		assert_eq(by_id.mobile_autofight_hp.status(), expected_lbl[i], "autofight HP label step " .. i)
		assert_true(saved.mobile_settings:find("mobile_autofight_hp = " .. expected_hp[i], 1, true) ~= nil, "autofight HP persisted step " .. i)
	end

	-- Reset defaults restores dpad & 60
	_G.config.settings.mobile_move_control = "joystick"
	_G.config.settings.mobile_autofight_hp = 0
	captured_yesno = {}
	by_id.mobile_reset_defaults.fct()
	assert_eq(#captured_yesno, 1, "reset defaults opens confirmation popup")
	captured_yesno[1].fct(true)
	assert_eq(_G.config.settings.mobile_move_control, "dpad", "reset restores mobile_move_control = dpad")
	assert_eq(_G.config.settings.mobile_autofight_hp, 60, "reset restores mobile_autofight_hp = 60")
	assert_true(saved.mobile_settings:find('mobile_move_control = "dpad"', 1, true) ~= nil, "reset persists dpad")
	assert_true(saved.mobile_settings:find("mobile_autofight_hp = 60", 1, true) ~= nil, "reset persists 60")
end)

-- =========================================================================
-- Scenario 2: Mobile.quantizeJoystickDir (8 directions, deadzone, hysteresis)
-- =========================================================================
run_scenario("2. Mobile.quantizeJoystickDir 8-way boundaries, deadzone, and +/-4.5 deg hysteresis", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	-- Deadzone returns nil
	assert_eq(Mobile.quantizeJoystickDir(0, 0, 15, nil), nil, "origin in deadzone")
	assert_eq(Mobile.quantizeJoystickDir(10, 10, 15, nil), nil, "dist ~14.14 < 15 in deadzone")
	assert_eq(Mobile.quantizeJoystickDir(10, 10, 15, "MOVE_RIGHT"), nil, "deadzone clears prev_dir")

	-- Exact 8 cardinal/diagonal directions (M16: real Game.lua virtual key names)
	local cases = {
		{ 30, 0, "MOVE_RIGHT" },
		{ 30, 30, "MOVE_RIGHT_DOWN" },
		{ 0, 30, "MOVE_DOWN" },
		{ -30, 30, "MOVE_LEFT_DOWN" },
		{ -30, 0, "MOVE_LEFT" },
		{ -30, -30, "MOVE_LEFT_UP" },
		{ 0, -30, "MOVE_UP" },
		{ 30, -30, "MOVE_RIGHT_UP" },
	}
	for _, c in ipairs(cases) do
		assert_eq(Mobile.quantizeJoystickDir(c[1], c[2], 12, nil), c[3], "direction " .. c[3])
	end

	-- Hysteresis: 25 deg from MOVE_RIGHT (0 deg) exceeds 22.5 deg standard half-sector
	-- Without prev_dir -> switches to MOVE_RIGHT_DOWN; with prev_dir="MOVE_RIGHT" -> stays MOVE_RIGHT (<= 27 deg)
	local r25 = 25 * math.pi / 180
	local dx25, dy25 = math.cos(r25) * 40, math.sin(r25) * 40
	assert_eq(Mobile.quantizeJoystickDir(dx25, dy25, 12, nil), "MOVE_RIGHT_DOWN", "25 deg without prev -> MOVE_RIGHT_DOWN")
	assert_eq(Mobile.quantizeJoystickDir(dx25, dy25, 12, "MOVE_RIGHT"), "MOVE_RIGHT", "25 deg with prev MOVE_RIGHT holds (<= 27 deg)")

	-- 29 deg exceeds 27 deg hysteresis band -> switches to MOVE_RIGHT_DOWN
	local r29 = 29 * math.pi / 180
	local dx29, dy29 = math.cos(r29) * 40, math.sin(r29) * 40
	assert_eq(Mobile.quantizeJoystickDir(dx29, dy29, 12, "MOVE_RIGHT"), "MOVE_RIGHT_DOWN", "29 deg with prev MOVE_RIGHT switches (> 27 deg)")
end)

-- =========================================================================
-- Scenario 3: Virtual joystick lifecycle (press, repeat, tap, drag, release/dialog stop)
-- =========================================================================
run_scenario("3. Virtual joystick full lifecycle: press, 260/145ms repeat, center tap, drag, release/dialog stop", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	_G.config.settings.mobile_move_control = "joystick"
	_G.config.settings.mobile_hud_layout = "sidebar"
	mock_now_ms = 5000
	haptic_calls = {}

	local fired = {}
	local target_fired = {}
	local player = { x = 10, y = 10, life = 100, max_life = 100, dead = false }
	local ui = Mobile.new()
	ui.dpad_visible = true
	_G.game = {
		w = mock_win_w, h = mock_win_h,
		player = player,
		uiset = ui,
		mouse = ui.mouse,
		dialogs = {},
		key = { triggerVirtual = function(_, act) fired[#fired + 1] = act end },
		targetmode_key = { triggerVirtual = function(_, act) target_fired[#target_fired + 1] = act end },
	}
	ui:applyMobileLayout(true)
	ui:syncMobileZones(ui.mouse, true)

	local jz = ui.mouse:getZone("mobile_joystick")
	assert_true(jz ~= nil, "mobile_joystick zone registered in joystick mode")
	assert_eq(ui.mouse:getZone("mobile_dpad"), nil, "mobile_dpad NOT registered in joystick mode")
	assert_true(jz.touch_drag == true, "mobile_joystick enables touch_drag")

	local dp = ui.layout.dpad
	local cx, cy = dp.x + dp.w * 0.5, dp.y + dp.h * 0.5

	-- 3a. Outer press fires 1 step immediately + haptic(0), repeats at +260ms, then +145ms (<= 1 step per frame)
	jz.on_press(true, cx + 45, cy)
	assert_eq(#fired, 1, "outer press fires 1 step immediately")
	assert_eq(fired[1], "MOVE_RIGHT", "outer press right fires MOVE_RIGHT")
	assert_eq(haptic_calls[#haptic_calls], 0, "outer press triggers light haptic(0)")

	mock_now_ms = 5200
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_eq(#fired, 1, "no repeat before 260ms")

	mock_now_ms = 5260
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_eq(#fired, 2, "first repeat fires at +260ms")

	-- Large frame hitch (+1000ms) still fires at most 1 step in a single frame
	mock_now_ms = 6260
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_eq(#fired, 3, "hitch fires strictly 1 step per frame")

	-- Next repeat is 145ms later
	mock_now_ms = 6404
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_eq(#fired, 3, "no repeat at +144ms")
	mock_now_ms = 6405
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_eq(#fired, 4, "subsequent repeat fires at +145ms")

	-- Lift without drag: on_press(false) stops repeat, and synthesized TAP does NOT fire MOVE_STAY
	jz.on_press(false, cx + 45, cy)
	assert_false(ui._joystick.active, "on_press(false) clears active state")
	jz.fct("left", cx + 45, cy, 0, 0, 45, 0, "button")
	assert_eq(#fired, 4, "outer tap does NOT fire MOVE_STAY")
	mock_now_ms = 7000
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_eq(#fired, 4, "no residual repeat after release")

	-- 3b. Center deadzone tap fires MOVE_STAY (suppressed during targeting)
	jz.on_press(true, cx + 2, cy - 2)
	assert_eq(#fired, 4, "center press does not move")
	jz.on_press(false, cx + 2, cy - 2)
	jz.fct("left", cx + 2, cy - 2, 0, 0, dp.w * 0.5, dp.h * 0.5, "button")
	assert_eq(#fired, 5, "center tap fires 1 action")
	assert_eq(fired[5], "MOVE_STAY", "center tap fires MOVE_STAY")

	-- Targeting mode suppresses center MOVE_STAY
	_G.game.key = { triggerVirtual = function(_, act) fired[#fired + 1] = act end }
	local orig_is_targeting = ui.isTargeting
	ui.isTargeting = function() return true end
	jz.on_press(true, cx, cy)
	jz.on_press(false, cx, cy)
	jz.fct("left", cx, cy, 0, 0, dp.w * 0.5, dp.h * 0.5, "button")
	assert_eq(#fired, 5, "center tap suppressed in targeting mode")
	ui.isTargeting = orig_is_targeting

	-- 3c. Drag from center across deadzone -> immediate step, change dir -> immediate step, cancel -> stops
	mock_now_ms = 8000
	jz.on_press(true, cx, cy)
	jz.on_press(false, cx, cy) -- TouchManager PENDING -> DRAGGING handoff
	jz.on_touch_drag(cx, cy - 45, 0, -45, "start")
	assert_eq(#fired, 6, "drag out of deadzone fires 1 step")
	assert_eq(fired[6], "MOVE_UP", "drag up fires MOVE_UP")
	assert_true(ui._joystick.active, "joystick active during drag")

	mock_now_ms = 8050
	jz.on_touch_drag(cx - 45, cy, -45, 45, "move")
	assert_eq(#fired, 7, "direction change during drag fires immediately")
	assert_eq(fired[7], "MOVE_LEFT", "changed direction fires MOVE_LEFT")

	-- Opening a dialog stops repeat immediately
	_G.game.dialogs = { { title = "Popup" } }
	mock_now_ms = 8500
	ui:_updateJoystickRepeat(mock_now_ms)
	assert_false(ui._joystick.active, "open dialog resets joystick immediately")
	assert_eq(#fired, 7, "open dialog prevents residual repeat")
	_G.game.dialogs = {}

	-- Cancel drag stops immediately
	jz.on_touch_drag(cx + 45, cy, 45, 0, "start")
	assert_true(ui._joystick.active, "drag reactivates joystick")
	jz.on_touch_drag(cx + 45, cy, 0, 0, "cancel")
	assert_false(ui._joystick.active, "drag cancel resets joystick immediately")

	-- 3d. M17/N216: Real TouchManager stationary hold > 500ms (> 380ms long-press) stays active & repeats; 2nd finger ignored
	local orig_tm = package.loaded["engine.TouchManager"]
	package.loaded["engine.TouchManager"] = nil
	local RealTM = require "engine.TouchManager"
	RealTM:cancelAll()
	-- Ensure mouse.receiveMouse works for synthesized tap check
	ui.mouse.receiveMouse = function(self, button, x, y, isup, xrel, yrel, event)
		for i = 1, #self.areas do
			local a = self.areas[i]
			if x >= a.x1 and x < a.x2 and y >= a.y1 and y < a.y2 then
				if a.fct then a.fct(button, x, y, xrel or 0, yrel or 0, x - a.x1, y - a.y1, event or (isup and "button-up" or "button")) end
				return true
			end
		end
	end
	assert_true(jz.hold_no_long_press == true, "M17: mobile_joystick sets hold_no_long_press = true")
	local base_n = #fired
	mock_now_ms = 10000
	RealTM:onTouch(ui.mouse, 1, cx + 45, cy, 0, 0, 1, false, false, 1, 10000)
	assert_eq(#fired, base_n + 1, "M17: TouchManager down fires immediate step")
	assert_true(ui._joystick.active, "M17: joystick active on TouchManager down")
	-- Advance past 380ms long-press threshold to 500ms without moving finger
	mock_now_ms = 10500
	RealTM:update(10500)
	assert_true(ui._joystick.active, "M17: stationary hold at 500ms is NOT consumed by long-press")
	ui:_updateJoystickRepeat(10500)
	assert_eq(#fired, base_n + 2, "M17: repeat fires after 500ms stationary hold")
	-- Second finger down, drag past slop, move, and up/cancel on joystick must NOT hijack, fire movement, or reset first finger
	local pre_f2_fired = #fired
	RealTM:onTouch(ui.mouse, 2, cx - 20, cy, 0, 0, 1, false, false, 1, 10510)
	RealTM:onTouchMotion(ui.mouse, 2, cx - 55, cy, -35, 0, 1, 1, 10520)
	RealTM:onTouchMotion(ui.mouse, 2, cx - 55, cy - 35, 0, -35, 1, 1, 10530)
	RealTM:onTouch(ui.mouse, 2, cx - 55, cy - 35, 0, 0, 1, true, false, 1, 10540)
	assert_true(ui._joystick.active, "N217: second finger full drag+up does not stop first finger hold")
	assert_eq(ui._joystick.dir, "MOVE_RIGHT", "N217: second finger full drag does not hijack direction")
	assert_eq(#fired, pre_f2_fired, "N217: second finger drag emits zero extra movement")
	-- Also test second finger drag + cancel
	RealTM:onTouch(ui.mouse, 3, cx - 20, cy, 0, 0, 1, false, false, 1, 10545)
	RealTM:onTouchMotion(ui.mouse, 3, cx - 60, cy, -40, 0, 1, 1, 10550)
	RealTM:onTouch(ui.mouse, 3, cx - 60, cy, 0, 0, 1, false, true, 1, 10555)
	assert_true(ui._joystick.active, "N217: third finger drag+cancel does not reset first finger")
	assert_eq(ui._joystick.dir, "MOVE_RIGHT", "N217: direction remains MOVE_RIGHT after third finger cancel")
	assert_eq(#fired, pre_f2_fired, "N217: third finger cancel emits zero extra movement")
	-- Lift first finger at 560ms -> stops cleanly, no MOVE_STAY emitted, no residual repeat
	mock_now_ms = 10560
	RealTM:onTouch(ui.mouse, 1, cx + 45, cy, 0, 0, 1, true, false, 1, 10560)
	assert_false(ui._joystick.active, "M17: lifting first finger resets joystick")
	assert_eq(#fired, base_n + 2, "M17: lifting outer-ring hold does not emit MOVE_STAY")
	mock_now_ms = 11000
	ui:_updateJoystickRepeat(11000)
	assert_eq(#fired, base_n + 2, "M17: zero residual repeat after TouchManager up")

	-- M17 residual: Finger 1 enters DRAGGING -> Finger 2 presses (rejected, PENDING_TAP) ->
	-- Finger 1 releases -> Finger 2 drags past slop: must NOT hijack joystick
	local pre_hijack = #fired
	mock_now_ms = 12000
	RealTM:onTouch(ui.mouse, 10, cx, cy, 0, 0, 1, false, false, 1, 12000)
	RealTM:onTouchMotion(ui.mouse, 10, cx + 45, cy, 45, 0, 1, 1, 12010)
	assert_true(ui._joystick.active and ui._joystick.dir == "MOVE_RIGHT", "M17 residual: Finger 1 dragging right")
	assert_eq(#fired, pre_hijack + 1, "M17 residual: Finger 1 drag fired 1 step")
	-- Finger 2 presses while Finger 1 owns joystick (rejected by on_press)
	RealTM:onTouch(ui.mouse, 11, cx - 10, cy, 0, 0, 1, false, false, 1, 12020)
	-- Finger 1 releases and ends drag
	RealTM:onTouch(ui.mouse, 10, cx + 45, cy, 0, 0, 1, true, false, 1, 12030)
	assert_false(ui._joystick.active, "M17 residual: Finger 1 release resets joystick")
	-- Now Finger 2 drags past slop -> must NOT hijack
	RealTM:onTouchMotion(ui.mouse, 11, cx - 55, cy, -45, 0, 1, 1, 12040)
	assert_false(ui._joystick.active, "M17 residual: rejected Finger 2 cannot hijack joystick on delayed drag")
	assert_eq(ui._joystick.dir, nil, "M17 residual: joystick dir stays nil")
	assert_eq(#fired, pre_hijack + 1, "M17 residual: zero movement from rejected Finger 2 drag")
	RealTM:onTouch(ui.mouse, 11, cx - 55, cy, 0, 0, 1, true, false, 1, 12050)
	RealTM:cancelAll()
	package.loaded["engine.TouchManager"] = orig_tm
end)

-- =========================================================================
-- Scenario 4: DCSS-style [攻] performAutoFight all branches
-- =========================================================================
run_scenario("4. DCSS-style [攻] performAutoFight: low-HP guard, fog visibility, melee, archery, A* + trap", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	package.loaded["mod.class.uiset.MobileInspectCard"] = {
		isActorStrictlyVisible = function(e, x, y, map, player)
			return e._vis == true and map.seens(x, y) and player:canSee(e)
		end,
	}
	local mock_astar_path = nil
	local last_astar_add_check = nil
	package.loaded["engine.Astar"] = {
		new = function()
			return {
				calc = function(_, sx, sy, tx, ty, use_seen, heur, add_check)
					last_astar_add_check = add_check
					if mock_astar_path then
						-- Respect add_check when simulating A*
						if add_check and mock_astar_path[1] and not add_check(mock_astar_path[1].x, mock_astar_path[1].y) then
							return nil
						end
						return mock_astar_path
					end
					return nil
				end,
			}
		end,
	}

	local Mobile = require "mod.class.uiset.Mobile"
	local ui = Mobile.new()
	local fired = {}
	local logs = {}
	local shots = {}
	haptic_calls = {}

	local traps = {}
	local blocks = {}
	local actors = {}
	local seen_tiles = {}
	local map = setmetatable({
		seens = function(x, y) return seen_tiles[x .. "," .. y] == true end,
		isBound = function(_, x, y) return x >= 0 and y >= 0 and x < 30 and y < 30 end,
		checkEntity = function(_, x, y, layer, prop)
			if prop == "block_move" then return blocks[x .. "," .. y] == true end
			return false
		end,
	}, {
		__call = function(_, x, y, layer)
			if layer == 3 then return traps[x .. "," .. y] end
			if layer == 4 then return actors[x .. "," .. y] end
			return nil
		end,
	})

	local use_talent_ret = true
	local player = {
		x = 5, y = 5, life = 100, max_life = 100, dead = false,
		T_SHOOT = "T_SHOOT",
		reactionToward = function(_, e) return e._hostile and -100 or 0 end,
		canSee = function(_, e) return e._can_see ~= false end,
		knowTalent = function() return true end,
		isTalentCoolingDown = function() return false end,
		getTalentFromId = function(_, tid) return { id = tid } end,
		useTalent = function(_, tid, _, _, _, tgt)
			shots[#shots + 1] = { tid = tid, tgt = tgt }
			return use_talent_ret
		end,
	}
	local level = { map = map, entities = {} }
	_G.game = {
		w = mock_win_w, h = mock_win_h,
		player = player,
		level = level,
		zone = { wilderness = false },
		uiset = ui,
		dialogs = {},
		key = { triggerVirtual = function(_, act) fired[#fired + 1] = act end },
		logPlayer = function(_, fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end,
	}

	-- 4a. Low-HP guard (default 60%)
	_G.config.settings.mobile_autofight_hp = nil
	seen_tiles["6,5"] = true
	level.entities = { { __is_actor = true, x = 6, y = 5, life = 50, uid = 1, _hostile = true, _vis = true } }
	actors["6,5"] = level.entities[1]
	player.life = 60
	assert_false(ui:performAutoFight(player), "60% HP blocked by default 60% guard")
	assert_eq(#fired, 0, "no action fired when low-HP guarded")
	assert_true(logs[#logs] and logs[#logs]:find("60%", 1, true) ~= nil, "low-HP warning logged")

	-- 61% HP allowed -> adjacent melee bump MOVE_RIGHT + haptic(1)
	player.life = 61
	assert_true(ui:performAutoFight(player), "61% HP allowed above 60% guard")
	assert_eq(fired[#fired], "MOVE_RIGHT", "adjacent enemy triggers MOVE_RIGHT bump")
	assert_eq(haptic_calls[#haptic_calls], 1, "melee triggers haptic(1)")

	-- Guard disabled (0) allows at 20% HP
	_G.config.settings.mobile_autofight_hp = 0
	player.life = 20
	assert_true(ui:performAutoFight(player), "low-HP guard = 0 allows autofight at 20% HP")
	assert_eq(fired[#fired], "MOVE_RIGHT", "melee fires when guard disabled")
	_G.config.settings.mobile_autofight_hp = 60
	player.life = 100

	-- 4b. Fog-of-war / unseen enemy is NEVER targeted
	seen_tiles["6,5"] = false
	level.entities = { { __is_actor = true, x = 6, y = 5, life = 50, uid = 2, _hostile = true, _vis = false } }
	assert_false(ui:performAutoFight(player), "unseen enemy in fog is not targeted")
	assert_true(logs[#logs] and logs[#logs]:find("视野内没有可见敌人", 1, true) ~= nil, "no visible enemy message logged")

	-- 4c. M18: Ranged archer uses real archery_range() & ammo check; shoots T_SHOOT when clear bolt
	seen_tiles["9,5"] = true
	local ranged_enemy = { __is_actor = true, x = 9, y = 5, life = 80, uid = 3, _hostile = true, _vis = true }
	level.entities = { ranged_enemy }
	actors["6,5"], actors["9,5"] = nil, ranged_enemy
	local gear = { MAINHAND = { { archery = "arrow", archery_kind = "bow", combat = { range = 6 } } } }
	player.getInven = function(_, slot) return gear[slot] end
	local archery_range_called = false
	player.hasArcheryWeapon = function() return { combat = { range = 6 } }, { combat = { shots_left = 10 } } end
	player.archery_range = function() archery_range_called = true; return 8 end
	player.canProject = function(_, _, tx, ty) return true, nil, nil, tx, ty end
	assert_true(ui:performAutoFight(player), "M18: archer shoots enemy at dist 4")
	assert_true(archery_range_called, "M18: real player:archery_range() called")
	assert_eq(#shots, 1, "T_SHOOT called once")
	assert_eq(shots[1].tgt, ranged_enemy, "T_SHOOT targets nearest visible enemy")

	-- M18: Empty quiver (shots_left = 0) holds position
	player.hasArcheryWeapon = function() return { combat = { range = 6 } }, { combat = { shots_left = 0 } } end
	mock_astar_path = { { x = 6, y = 5 }, { x = 7, y = 5 }, { x = 8, y = 5 }, { x = 9, y = 5 } }
	local prev_fired = #fired
	assert_false(ui:performAutoFight(player), "M18: empty quiver stops")
	assert_eq(#shots, 1, "M18: T_SHOOT NOT called with empty quiver")
	assert_eq(#fired, prev_fired, "M18: empty quiver never approaches")

	-- M18/N217: player:attr("infinite_ammo") == true shoots even with shots_left == 0
	player.attr = function(_, k) return k == "infinite_ammo" end
	player.hasArcheryWeapon = function() return { combat = { range = 6 } }, { combat = { shots_left = 0 } } end
	local pre_inf_shots = #shots
	assert_true(ui:performAutoFight(player), "N217: infinite_ammo shoots even when shots_left == 0")
	assert_eq(#shots, pre_inf_shots + 1, "N217: T_SHOOT fired via infinite_ammo")
	player.attr = nil

	-- N218: pf_weapon present but no ammo and no infinite_ammo -> holds position
	player.hasArcheryWeapon = function() return nil, { combat = { shots_left = 0 } }, nil, { combat = { range = 6 } } end
	mock_astar_path = { { x = 6, y = 5 }, { x = 7, y = 5 }, { x = 8, y = 5 }, { x = 9, y = 5 } }
	local pre_pf_shots = #shots
	local pre_pf_fired = #fired
	gear.PSIONIC_FOCUS, gear.MAINHAND = gear.MAINHAND, nil
	player.psi_focus_combat = 1
	assert_false(ui:performAutoFight(player), "N218: pf_weapon with 0 ammo stops")
	gear.MAINHAND, gear.PSIONIC_FOCUS = gear.PSIONIC_FOCUS, nil
	assert_eq(#shots, pre_pf_shots, "N218: T_SHOOT NOT called when pf_weapon has 0 ammo and no infinite_ammo")
	assert_eq(#fired, pre_pf_fired, "N218: no approach with empty ammo")

	-- M18/N217: useTalent returning nil (e.g. confirmation dialog) returns false with zero haptic AND zero extra movement even with open A* path
	player.hasArcheryWeapon = function() return { combat = { range = 6 } }, { combat = { shots_left = 5 } } end
	use_talent_ret = nil
	mock_astar_path = { { x = 6, y = 5 }, { x = 7, y = 5 }, { x = 8, y = 5 }, { x = 9, y = 5 } }
	local prev_haptics = #haptic_calls
	local prev_fired_nil = #fired
	assert_false(ui:performAutoFight(player), "M18/N217: nil useTalent returns false")
	assert_eq(#haptic_calls, prev_haptics, "M18/N217: nil useTalent does not trigger haptic(1)")
	assert_eq(#fired, prev_fired_nil, "M18/N217: nil useTalent never falls through to A* movement")
	use_talent_ret = true

	-- Blocked bolt holds position
	player.canProject = function() return false, nil, nil, 7, 5 end
	mock_astar_path = { { x = 6, y = 5 }, { x = 7, y = 5 }, { x = 8, y = 5 }, { x = 9, y = 5 } }
	prev_fired = #fired
	assert_false(ui:performAutoFight(player), "blocked bolt stops")
	assert_eq(#fired, prev_fired, "blocked bolt never approaches")
	gear.MAINHAND = { { type = "weapon", subtype = "longsword", combat = {} } }
	for y = 4, 6 do seen_tiles["6," .. y] = true end
	player.hasArcheryWeapon = nil
	player.archery_range = nil
	player.canProject = nil

	-- 4d. M19: Ally occupying (6,5) is rejected by A* add_check and greedy fallback steps diagonally around ally
	local ally = { __is_actor = true, x = 6, y = 5, life = 100, uid = 99, _hostile = false, _vis = true }
	actors["6,5"] = ally
	mock_astar_path = { { x = 6, y = 5 }, { x = 7, y = 5 }, { x = 8, y = 5 }, { x = 9, y = 5 } }
	prev_fired = #fired
	assert_true(ui:performAutoFight(player), "M19: ally at (6,5) triggers safe step around ally")
	assert_true(last_astar_add_check ~= nil and last_astar_add_check(6, 5) == false, "M19: A* add_check rejects tile occupied by ally")
	assert_true(last_astar_add_check(9, 5) == true, "M19: A* add_check allows destination target tile")
	assert_true(fired[#fired] == "MOVE_RIGHT_UP" or fired[#fired] == "MOVE_RIGHT_DOWN", "M19: steps around ally diagonally (" .. tostring(fired[#fired]) .. ")")
	actors["6,5"] = nil

	-- 4e. Known trap on first A* step aborts safely when all shorter steps are blocked by trap
	traps["6,5"] = { knownBy = function() return true end }
	blocks["6,4"] = true; blocks["6,6"] = true
	prev_fired = #fired
	assert_false(ui:performAutoFight(player), "known trap on only shorter path aborts safely")
	assert_eq(#fired, prev_fired, "no movement fired into known trap")
	assert_true(logs[#logs] and logs[#logs]:find("陷阱", 1, true) ~= nil, "trap warning logged")
	blocks["6,4"] = nil; blocks["6,6"] = nil

	-- Unknown trap does NOT leak trap presence
	traps["6,5"] = { knownBy = function() return false end }
	assert_true(ui:performAutoFight(player), "unknown trap does not block approach")
	assert_eq(fired[#fired], "MOVE_RIGHT", "steps normally onto unknown trap")
	traps["6,5"] = nil

	-- 4f. N215/N217: Fail-closed visibility fallback when require("mod.class.uiset.MobileInspectCard") throws an error
	local orig_ic = package.loaded["mod.class.uiset.MobileInspectCard"]
	local orig_preload_ic = package.preload["mod.class.uiset.MobileInspectCard"]
	package.loaded["mod.class.uiset.MobileInspectCard"] = nil
	package.preload["mod.class.uiset.MobileInspectCard"] = function() error("simulated MobileInspectCard load failure") end
	actors["9,5"] = nil -- not on Map.ACTOR layer -> must be rejected fail-closed
	assert_eq(Mobile.findNearestVisibleHostile(player, level), nil, "N215/N217: fail-closed rejects enemy missing from Map.ACTOR")
	actors["9,5"] = ranged_enemy
	assert_eq(Mobile.findNearestVisibleHostile(player, level), ranged_enemy, "N215/N217: accepts enemy when seens + Map.ACTOR + canSee all true")
	actors["9,5"] = nil
	package.preload["mod.class.uiset.MobileInspectCard"] = orig_preload_ic
	package.loaded["mod.class.uiset.MobileInspectCard"] = orig_ic

	-- 4g. Wilderness & targeting mode rejected safely
	_G.game.zone.wilderness = true
	assert_false(ui:performAutoFight(player), "wilderness rejects autofight")
	_G.game.zone.wilderness = false
	local orig_tgt = ui.isTargeting
	ui.isTargeting = function() return true end
	assert_false(ui:performAutoFight(player), "targeting mode rejects autofight")
	ui.isTargeting = orig_tgt
end)

-- =========================================================================
-- Scenario 5: Sidebar & Floating 90-case narrow matrix layout validation
-- =========================================================================
run_scenario("5. Layout validation: sidebar & floating 90-case narrow matrix zero overlap with autofight_btn", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	local function rectsOverlap(a, b)
		if not (a and b) then return false end
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end
	local function assertInSafe(r, safe, label)
		assert_ge(r.x, safe.x, label .. " x >= safe.x")
		assert_ge(r.y, safe.y, label .. " y >= safe.y")
		assert_le(r.x + r.w, safe.x + safe.w, label .. " right <= safe right")
		assert_le(r.y + r.h, safe.y + safe.h, label .. " bottom <= safe bottom")
		assert_true(r.w > 0 and r.h > 0, label .. " positive size")
	end

	-- 5a. Sidebar mode (Pixel 8a, both dpad_visible = true and false)
	mock_dp_scale = 1.44
	for _, dvis in ipairs({ true, false }) do
		local safe = { x = 80, y = 0, w = 1627, h = 771 }
		local L = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = dvis, hud_scale = 1.0 })
		assert_true(L.is_sidebar, "sidebar mode active")
		assert_true(L.autofight_btn ~= nil, "sidebar autofight_btn present")
		assert_eq(L.dpad_toggle, nil, "Batch 77: sidebar dpad_toggle removed from permanent HUD")
		local btns = { L.z_btn, L.r_btn, L.autofight_btn }
		if L.wait_btn then btns[#btns + 1] = L.wait_btn end
		if L.dpad then btns[#btns + 1] = L.dpad end
		for i = 1, #btns do
			assertInSafe(btns[i], safe, "sidebar btn " .. i)
			for j = i + 1, #btns do
				assert_false(rectsOverlap(btns[i], btns[j]), "sidebar zero overlap between btn " .. i .. " and " .. j)
			end
		end
	end

	-- 5b. Floating 90-case narrow matrix (5 sizes x 3 dp x 3 hud_scale x 2 dpad_visible)
	local sizes = {
		{ w = 360, h = 240 },
		{ w = 400, h = 240 },
		{ w = 480, h = 320 },
		{ w = 640, h = 360 },
		{ w = 800, h = 480 },
	}
	local dps = { 1.0, 1.25, 1.5 }
	local scales = { 0.88, 1.0, 1.12 }
	local checked = 0
	for _, sz in ipairs(sizes) do
		for _, dp in ipairs(dps) do
			mock_dp_scale = dp
			for _, sc in ipairs(scales) do
				for _, dvis in ipairs({ true, false }) do
					local safe = { x = 0, y = 0, w = sz.w, h = sz.h }
					local L = Mobile.computeLayout(safe, { hud_layout = "floating", dpad_visible = dvis, hud_scale = sc })
					assert_true(L.autofight_btn ~= nil, "floating autofight_btn present")
					assert_eq(L.dpad_toggle, nil, "Batch 77: floating dpad_toggle removed from permanent HUD")
					local btns = { L.z_btn, L.r_btn, L.autofight_btn }
					if L.wait_btn then btns[#btns + 1] = L.wait_btn end
					if L.dpad then btns[#btns + 1] = L.dpad end
					for i = 1, #btns do
						assertInSafe(btns[i], safe, string.format("float %dx%d dp=%.2f sc=%.2f vis=%s b%d", sz.w, sz.h, dp, sc, tostring(dvis), i))
						for j = i + 1, #btns do
							assert_false(rectsOverlap(btns[i], btns[j]), string.format("float overlap %dx%d dp=%.2f sc=%.2f vis=%s b%d/b%d", sz.w, sz.h, dp, sc, tostring(dvis), i, j))
						end
					end
					assert_false(rectsOverlap(L.bl_rect, L.br_rect), string.format("float bl/br overlap %dx%d dp=%.2f sc=%.2f vis=%s", sz.w, sz.h, dp, sc, tostring(dvis)))
					checked = checked + 1
				end
			end
		end
	end
	assert_eq(checked, 90, "all 90 narrow floating matrix combinations verified")

	-- 5c. N214: Ultra-short sidebar clamps player card with air + 4 resources so it never overlaps bl_rect
	package.loaded["engine.interface.ActorResource"] = {
		resources_def = {
			{ short_name = "mana", name = "Mana", talent = "T_MANA_POOL", color = "#7fffd4#" },
			{ short_name = "positive", name = "Positive", talent = "T_POSITIVE_POOL", color = "#ffd700#" },
			{ short_name = "negative", name = "Negative", talent = "T_NEGATIVE_POOL", color = "#a0a0ff#" },
			{ short_name = "stamina", name = "Stamina", talent = "T_STAMINA_POOL", color = "#ffcc80#" },
		},
	}
	mock_dp_scale = 1.0
	local ui_short = Mobile.new()
	local L_short = {
		is_sidebar = true,
		gap = 6,
		player_card = { x = 0, y = 4, w = 220, h = 64 },
		tl_rect = { x = 0, y = 4, w = 220, h = 64 },
		bl_rect = { x = 0, y = 94, w = 220, h = 120 },
	}
	local p_air5 = {
		air = 50, max_air = 100,
		mana = 80, max_mana = 100, positive = 40, max_positive = 100,
		negative = 50, max_negative = 100, stamina = 90, max_stamina = 100,
		knowTalent = function() return true end,
	}
	local card_h, res_shown = ui_short:_computePlayerCardHeight(p_air5, L_short)
	assert_le(L_short.player_card.y + card_h, L_short.bl_rect.y - L_short.gap, "N214: clamped player card bottom never overlaps bl_rect")
	assert_true(#res_shown >= 1 and res_shown[1].id == "air", "N214: air bar prioritized first when truncating resources")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
