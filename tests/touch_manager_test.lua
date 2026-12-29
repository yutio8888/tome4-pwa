-- Pure LuaJIT unit tests for util mobile helpers & engine.TouchManager (Batch 28b)
-- Run with: luajit tests/touch_manager_test.lua

package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;" .. package.path

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
	end
end

local function assert_near(actual, expected, eps, msg)
	if math.abs(actual - expected) > eps then
		error(string.format("%s: expected %s +- %s, got %s", msg or "assert_near", tostring(expected), tostring(eps), tostring(actual)), 2)
	end
end

local function assert_true(val, msg)
	if not val then
		error(string.format("%s: expected truthy, got %s", msg or "assert_true", tostring(val)), 2)
	end
end

local function assert_false(val, msg)
	if val then
		error(string.format("%s: expected falsy, got %s", msg or "assert_false", tostring(val)), 2)
	end
end

local function test(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		passed = passed + 1
		print("[PASS] " .. name)
	else
		failed = failed + 1
		print("[FAIL] " .. name .. "\n" .. tostring(err))
	end
end

-- Mock minimal globals required by engine/utils.lua
local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
	dummy_lpeg_mt[op] = dummy_pat
end
package.loaded["lpeg"] = setmetatable({}, { __index = function() return dummy_pat end })

local mock_platform = "Linux"
local mock_scale = 1.0
local mock_safe_area = nil
local mock_win_w, mock_win_h = 1280, 720
local mock_time_ms = 0
local mock_mouse_x, mock_mouse_y, mock_mouse_btn = 11, 22, 0
local mock_touch_mouse_events = nil
local mock_set_touch_mouse_result = true

local real_os_exit = os.exit
_G.core = {
	game = {
		getPlatform = function() return mock_platform end,
		getTime = function() return mock_time_ms end,
		exit_engine = function(code) real_os_exit(code or 0) end,
	},
	display = {
		getSafeArea = function()
			if mock_safe_area then
				return mock_safe_area.x, mock_safe_area.y, mock_safe_area.w, mock_safe_area.h,
					mock_safe_area.l, mock_safe_area.t, mock_safe_area.r, mock_safe_area.b
			end
			return 0, 0, mock_win_w, mock_win_h, 0, 0, 0, 0
		end,
		getDisplayScale = function() return mock_scale end,
		size = function() return mock_win_w, mock_win_h end,
		newSurface = function() return setmetatable({}, { __index = {} }) end,
		newFont = function() return setmetatable({}, { __index = {} }) end,
	},
	mouse = {
		get = function() return mock_mouse_x, mock_mouse_y, mock_mouse_btn end,
		setTouchMouseEvents = function(v) mock_touch_mouse_events = v; return mock_set_touch_mouse_result end,
		set_current_handler = function() end,
	},
	fov = {},
}
setmetatable(_G.core, { __index = function(t, k) local v = {}; rawset(t, k, v); return v end })
_G.rng = {}
_G.util = {}
_G.engine = {}
_G.fs = {}
_G.config = nil

dofile("game/engines/default/engine/utils.lua")
local TouchManager = require("engine.TouchManager")

local function newMockMouse(allow_down)
	local m = {
		areas = {},
		areas_name = {},
		allow_down = allow_down or false,
		events = {},
	}
	function m:registerZone(x, y, w, h, fct, mode, name)
		local z = {
			x1 = x, y1 = y, x2 = x + w, y2 = y + h,
			fct = fct, mode = mode, name = name, scale = 1,
		}
		table.insert(self.areas, 1, z)
		if name then self.areas_name[name] = z end
		return z
	end
	function m:receiveMouseMotion(button, x, y, xrel, yrel)
		if not TouchManager._synthesizing then
			TouchManager:onPhysicalMouse(x, y)
		end
		local gx, gy, gb = core.mouse.get()
		self.events[#self.events + 1] = { kind = "motion", button = button, x = x, y = y, gx = gx, gy = gy, gb = gb }
		for i = 1, #self.areas do
			local z = self.areas[i]
			if x >= z.x1 and x < z.x2 and y >= z.y1 and y < z.y2 and z.fct then
				if z.fct(button, x, y, xrel, yrel, x - z.x1, y - z.y1, "motion") ~= false then break end
			end
		end
	end
	function m:receiveMouse(button, x, y, isup)
		if not TouchManager._synthesizing then
			TouchManager:onPhysicalMouse(x, y)
		end
		local gx, gy, gb = core.mouse.get()
		self.events[#self.events + 1] = { kind = isup and "up" or "down", button = button, x = x, y = y, isup = isup, gx = gx, gy = gy, gb = gb }
		for i = 1, #self.areas do
			local z = self.areas[i]
			if x >= z.x1 and x < z.x2 and y >= z.y1 and y < z.y2 and z.fct then
				if z.fct(button, x, y, nil, nil, x - z.x1, y - z.y1, isup and "button" or "button-down") ~= false then break end
			end
		end
	end
	return m
end

local function setupMobile(scale, zoom)
	mock_platform = "Android"
	mock_scale = scale or 2.625
	mock_safe_area = { x = 121, y = 126, w = 2201, h = 870, l = 121, t = 126, r = 78, b = 84 }
	mock_win_w, mock_win_h = 2400, 1080
	mock_time_ms = 0
	mock_touch_mouse_events = nil
	mock_set_touch_mouse_result = true
	_G.config = { settings = { screen_zoom = zoom or 1.40 } }
	TouchManager:uninstallMouseShim()
	TouchManager:reset()
	TouchManager:setClock(function() return mock_time_ms end)
	TouchManager:ensureMobileInput()
end

-- =========================================================================
-- 1. util helpers
-- =========================================================================

test("util.isMobileUI handles nil config, Android, and explicit override", function()
	_G.config = nil
	mock_platform = "Linux"
	assert_false(util.isMobileUI(), "Linux default is false")

	mock_platform = "Android"
	assert_true(util.isMobileUI(), "Android default is true")

	_G.config = { settings = { mobile_ui = false } }
	assert_false(util.isMobileUI(), "explicit mobile_ui=false overrides Android")

	mock_platform = "Linux"
	_G.config = { settings = { mobile_ui = true } }
	assert_true(util.isMobileUI(), "explicit mobile_ui=true overrides Linux")
end)

test("util.computeMobileZoom matches Strategy A for Pixel 8a, tablets, and bounds", function()
	-- Pixel 8a: 2400x1080, safe 2201x870, scale 2.625 -> 870/616 = 1.4123 -> 1.40
	assert_near(util.computeMobileZoom(2400, 1080, 2201, 870, 2.625), 1.40, 1e-6, "Pixel 8a zoom")
	-- 11" tablet: 2560x1600, safe 2560x1520, scale 2.0 -> short_dp=800 -> 1520/800 = 1.90
	assert_near(util.computeMobileZoom(2560, 1600, 2560, 1520, 2.0), 1.90, 1e-6, "11-inch tablet zoom")
	-- Small tablet / foldable: 2176x1812, safe 2000x1700, scale 2.625 -> short_dp=690 -> min(1700/720, 2000/960)=2.083 -> 2.10
	assert_near(util.computeMobileZoom(2176, 1812, 2000, 1700, 2.625), 2.10, 1e-6, "foldable zoom")
	-- Lower clamp 1.0
	assert_near(util.computeMobileZoom(800, 480, 800, 480, 1.0), 1.0, 1e-6, "lower clamp")
	-- Upper clamp 2.75
	assert_near(util.computeMobileZoom(4000, 2800, 4000, 2800, 3.0), 2.75, 1e-6, "upper clamp")
	-- Narrow phone constrained by safe_w
	assert_near(util.computeMobileZoom(1600, 1200, 1000, 1100, 2.5), 1.0, 1e-6, "narrow phone safe_w constraint")
end)

test("util.getSafeArea and util.dp/sp", function()
	setupMobile(2.625, 1.40)
	local s = util.getSafeArea()
	assert_eq(s.x, 121, "safe.x")
	assert_eq(s.y, 126, "safe.y")
	assert_eq(s.w, 2201, "safe.w")
	assert_eq(s.h, 870, "safe.h")
	assert_eq(s.left, 121, "safe.left")
	assert_eq(s.bottom, 84, "safe.bottom")

	-- 44 * 2.625 / 1.40 = 82.5 -> 83
	assert_eq(util.dp(44), 83, "util.dp(44) @ zoom=1.40")
	assert_eq(util.sp(12), util.dp(12), "util.sp aliases util.dp")

	-- Invalid zoom <= 0 falls back safely to 1
	_G.config.settings.screen_zoom = 0
	assert_eq(util.dp(42), math.floor(42 * 2.625 + 0.5), "util.dp with zoom=0 fallback")
	assert_eq(util.dp(0), 0, "util.dp(0)")

	-- Fallback when core.display.getSafeArea is absent
	local saved = core.display.getSafeArea
	core.display.getSafeArea = nil
	local fb = util.getSafeArea()
	core.display.getSafeArea = saved
	assert_eq(fb.x, 0, "fallback x")
	assert_eq(fb.w, 2400, "fallback w")
	assert_eq(fb.h, 1080, "fallback h")
end)

-- =========================================================================
-- 2. TouchManager state machine
-- =========================================================================

test("ensureMobileInput disables SDL touch-mouse events", function()
	setupMobile(2.0, 1.0)
	assert_eq(mock_touch_mouse_events, false, "setTouchMouseEvents(false) called")
end)

test("normal TAP emits motion -> left down -> left up with virtual cursor", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local clicks = 0
	mouse:registerZone(0, 0, 500, 500, function(btn, x, y, _, _, _, _, ev)
		if btn == "left" and ev == "button" then clicks = clicks + 1 end
	end)

	TouchManager:onTouch(mouse, 1, 200, 150, 0, 0, 1, false, false, 1, 100)
	TouchManager:onTouchMotion(mouse, 1, 203, 152, 3, 2, 1, 1, 150) -- dist ~3.6 <= 8
	TouchManager:onTouch(mouse, 1, 203, 152, 0, 0, 1, true, false, 1, 200)

	assert_eq(clicks, 1, "one click emitted")
	assert_eq(#mouse.events, 3, "three synthesized events")
	assert_eq(mouse.events[1].kind, "motion", "first is motion")
	assert_eq(mouse.events[1].button, "none", "motion button is none")
	assert_eq(mouse.events[1].gx, 203, "virtual cursor updated before motion")
	assert_eq(mouse.events[2].kind, "down", "second is down")
	assert_eq(mouse.events[2].isup, false, "down isup=false")
	assert_eq(mouse.events[2].gb, 1, "virtual cursor button=1 during down")
	assert_eq(mouse.events[3].kind, "up", "third is up")
	assert_eq(mouse.events[3].isup, true, "up isup=true")
	assert_eq(mouse.events[3].gb, 0, "virtual cursor button=0 during up")
	assert_eq(TouchManager:getActiveCount(), 0, "no active fingers left")
end)

test("iscanceled never emits TAP", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, false, 1, 10)
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, true, 1, 50)
	assert_eq(#mouse.events, 0, "zero mouse events on cancel")
	assert_eq(TouchManager:getActiveCount(), 0, "finger removed")
end)

test("drag beyond slop on non-scrollable button never emits TAP", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, false, 1, 10)
	TouchManager:onTouchMotion(mouse, 1, 130, 100, 30, 0, 1, 1, 40) -- 30 > slop 8
	TouchManager:onTouch(mouse, 1, 130, 100, 0, 0, 1, true, false, 1, 60)
	assert_eq(#mouse.events, 0, "no TAP emitted after drag past slop")
end)

test("drag beyond slop on passthrough zone (NumberSlider) sends left down/motion/up without extra TAP", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(true) -- allow_down = true
	mouse:registerZone(0, 0, 500, 500, function() end, { button = true, move = true }, "slider")
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, false, 1, 10)
	TouchManager:onTouchMotion(mouse, 1, 130, 100, 30, 0, 1, 1, 40)
	TouchManager:onTouchMotion(mouse, 1, 150, 100, 20, 0, 1, 1, 60)
	TouchManager:onTouch(mouse, 1, 150, 100, 0, 0, 1, true, false, 1, 80)

	assert_eq(#mouse.events, 5, "motion(start) + down(start) + motion(130) + motion(150) + up(150)")
	assert_eq(mouse.events[1].kind, "motion", "1: motion")
	assert_eq(mouse.events[2].kind, "down", "2: down")
	assert_eq(mouse.events[3].kind, "motion", "3: motion")
	assert_eq(mouse.events[3].button, "left", "3: button left")
	assert_eq(mouse.events[4].kind, "motion", "4: motion")
	assert_eq(mouse.events[5].kind, "up", "5: up")
end)

test("LONG_PRESS transitions to CONSUMED, never emits TAP or global right-click", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local lp_calls = 0
	local z = mouse:registerZone(0, 0, 200, 200, function() end, nil, "lp_zone")
	z.on_long_press = function(x, y) lp_calls = lp_calls + 1 end

	TouchManager:onTouch(mouse, 1, 50, 50, 0, 0, 1, false, false, 1, 100)
	TouchManager:update(400) -- 300ms < 380ms
	assert_eq(lp_calls, 0, "not triggered yet at 300ms")

	TouchManager:update(480) -- 380ms
	assert_eq(lp_calls, 1, "triggered at 380ms")

	TouchManager:update(800) -- stays CONSUMED, does not re-trigger
	assert_eq(lp_calls, 1, "does not re-trigger")

	TouchManager:onTouch(mouse, 1, 50, 50, 0, 0, 1, true, false, 1, 850)
	assert_eq(#mouse.events, 0, "no TAP and no right-click emitted")

	-- Zone without on_long_press still does NOT emit right-click or TAP after 380ms
	mouse:registerZone(200, 0, 200, 200, function() end, nil, "plain_zone")
	TouchManager:onTouch(mouse, 2, 250, 50, 0, 0, 1, false, false, 1, 1000)
	TouchManager:update(1500)
	TouchManager:onTouch(mouse, 2, 250, 50, 0, 0, 1, true, false, 1, 1550)
	assert_eq(#mouse.events, 0, "no global right-click on plain zone")
end)

test("touch_scroll scrolls directly without calling onSelect/onUse/receiveMouse", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local scroll_pos = 0
	local on_select_calls = 0
	local on_use_calls = 0
	local z = mouse:registerZone(0, 0, 300, 400, function()
		on_select_calls = on_select_calls + 1
		on_use_calls = on_use_calls + 1
	end, nil, "list")
	z.touch_scroll = function(dy)
		-- natural scroll: finger up (dy < 0) -> scroll_pos increases
		scroll_pos = scroll_pos - dy
	end

	TouchManager:onTouch(mouse, 1, 100, 300, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(mouse, 1, 100, 250, 0, -50, 1, 1, 20)
	TouchManager:onTouchMotion(mouse, 1, 100, 200, 0, -50, 1, 1, 40)
	TouchManager:onTouch(mouse, 1, 100, 200, 0, 0, 1, true, false, 1, 45)

	assert_near(scroll_pos, 100, 1e-6, "scrolled down by 100 px")
	assert_eq(on_select_calls, 0, "onSelect never called")
	assert_eq(on_use_calls, 0, "onUse never called")
	assert_eq(#mouse.events, 0, "no mouse events sent")
	assert_true(TouchManager:hasInertia(), "inertia started after flick")
end)

test("inertia scrolling decays by dt (30 FPS vs 120 FPS total displacement matches)", function()
	local function runFlick(fps)
		setupMobile(1.0, 1.0)
		local mouse = newMockMouse(false)
		local total = 0
		local z = mouse:registerZone(0, 0, 300, 400, function() end, nil, "list")
		z.touch_scroll = function(dy) total = total - dy end

		TouchManager:onTouch(mouse, 1, 100, 300, 0, 0, 1, false, false, 1, 0)
		TouchManager:onTouchMotion(mouse, 1, 100, 200, 0, -100, 1, 1, 50) -- -2000 px/s
		TouchManager:onTouch(mouse, 1, 100, 200, 0, 0, 1, true, false, 1, 50)

		local step_ms = 1000.0 / fps
		local t = 50.0
		for _ = 1, math.ceil(fps * 3) do
			t = t + step_ms
			TouchManager:update(t)
		end
		return total
	end

	local disp30 = runFlick(30)
	local disp120 = runFlick(120)
	-- Expected: 100 (drag) + 2000/6 (~333.3) = ~433.3
	assert_true(disp30 > 420, "30 FPS inertia moved significantly: " .. disp30)
	assert_near(disp30, disp120, 5.0, "30 FPS and 120 FPS total displacement match closely")
end)

test("two fingers on different capture zones do not cancel each other", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local left_taps, right_taps = 0, 0
	local zl = mouse:registerZone(0, 0, 200, 400, function(btn, _, _, _, _, _, _, ev)
		if btn == "left" and ev == "button" then left_taps = left_taps + 1 end
	end, nil, "left_hud")
	local zr = mouse:registerZone(300, 0, 200, 400, function(btn, _, _, _, _, _, _, ev)
		if btn == "left" and ev == "button" then right_taps = right_taps + 1 end
	end, nil, "right_hud")
	zl.pinchable = true
	zr.pinchable = true

	-- Left finger down, right finger down & up (tap), left finger up (tap)
	TouchManager:onTouch(mouse, 1, 50, 100, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouch(mouse, 2, 350, 100, 0, 0, 1, false, false, 1, 20)
	assert_false(TouchManager:isPinching(), "different capture zones do not trigger pinch")
	TouchManager:onTouch(mouse, 2, 350, 100, 0, 0, 1, true, false, 1, 60)
	TouchManager:onTouch(mouse, 1, 50, 100, 0, 0, 1, true, false, 1, 100)

	assert_eq(right_taps, 1, "right HUD tapped")
	assert_eq(left_taps, 1, "left HUD tapped")
end)

test("PINCH_ZOOM requires all participating fingers to leave before next TAP", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local taps = 0
	local pinch_events = 0
	local zm = mouse:registerZone(0, 0, 600, 600, function(btn, _, _, _, _, _, _, ev)
		if btn == "left" and ev == "button" then taps = taps + 1 end
	end, nil, "map")
	zm.pinchable = true
	zm.on_pinch = function() pinch_events = pinch_events + 1 end

	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouch(mouse, 2, 300, 100, 0, 0, 1, false, false, 1, 10)
	assert_true(TouchManager:isPinching(), "pinch started")

	TouchManager:onTouchGesture(mouse, 2, 200, 100, 0, 15)
	assert_eq(pinch_events, 1, "pinch event routed")

	-- Lift finger 1 while finger 2 stays down
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, true, false, 1, 50)
	assert_true(TouchManager:isPinching(), "still waiting for finger 2")
	assert_eq(taps, 0, "no tap on first pinch finger up")

	-- Stray tap with finger 3 while finger 2 is still down
	TouchManager:onTouch(mouse, 3, 200, 200, 0, 0, 1, false, false, 1, 60)
	TouchManager:onTouch(mouse, 3, 200, 200, 0, 0, 1, true, false, 1, 80)
	assert_eq(taps, 0, "no tap while pinch finger still held")

	-- Lift finger 2 -> pinch fully ends
	TouchManager:onTouch(mouse, 2, 300, 100, 0, 0, 1, true, false, 1, 100)
	assert_false(TouchManager:isPinching(), "pinch ended after all fingers left")
	assert_eq(taps, 0, "no tap on second pinch finger up")

	-- Now a fresh tap succeeds
	TouchManager:onTouch(mouse, 4, 200, 200, 0, 0, 1, false, false, 1, 120)
	TouchManager:onTouch(mouse, 4, 200, 200, 0, 0, 1, true, false, 1, 150)
	assert_eq(taps, 1, "tap succeeds after pinch completed")
end)

test("cancelAll clears active fingers, pinch, and inertia with zero clicks", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local clicks = 0
	local scroll_calls = 0
	local z = mouse:registerZone(0, 0, 400, 400, function(btn, _, _, _, _, _, _, ev)
		if ev == "button" then clicks = clicks + 1 end
	end, nil, "list")
	z.touch_scroll = function() scroll_calls = scroll_calls + 1 end

	-- Start inertia
	TouchManager:onTouch(mouse, 1, 100, 300, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(mouse, 1, 100, 150, 0, -150, 1, 1, 20)
	TouchManager:onTouch(mouse, 1, 100, 150, 0, 0, 1, true, false, 1, 20)
	assert_true(TouchManager:hasInertia(), "inertia active")

	-- Start another pending finger
	TouchManager:onTouch(mouse, 2, 50, 50, 0, 0, 1, false, false, 1, 30)
	assert_eq(TouchManager:getActiveCount(), 1, "one active finger")

	local before_scroll = scroll_calls
	TouchManager:cancelAll("dialog_change")
	assert_eq(TouchManager:getActiveCount(), 0, "active fingers cleared")
	assert_false(TouchManager:hasInertia(), "inertia cleared")

	TouchManager:onTouch(mouse, 2, 50, 50, 0, 0, 1, true, false, 1, 50)
	TouchManager:update(100)
	assert_eq(clicks, 0, "zero clicks after cancelAll")
	assert_eq(scroll_calls, before_scroll, "zero inertia scroll after cancelAll")
end)

test("core.mouse.get() shim switches between virtual touch and physical mouse", function()
	setupMobile(1.0, 1.0)
	mock_mouse_x, mock_mouse_y, mock_mouse_btn = 11, 22, 0
	local mouse = newMockMouse(false)

	-- Before touch -> physical coordinates
	local x, y, b = core.mouse.get()
	assert_eq(x, 11, "initial x is physical")
	assert_eq(y, 22, "initial y is physical")
	assert_eq(b, 0, "initial btn is physical")

	-- After touch -> virtual coordinates
	TouchManager:onTouch(mouse, 1, 333, 444, 0, 0, 1, false, false, 1, 0)
	x, y, b = core.mouse.get()
	assert_eq(x, 333, "touch x")
	assert_eq(y, 444, "touch y")

	-- Synthesized TAP does not revert to physical mouse mode
	TouchManager:onTouch(mouse, 1, 333, 444, 0, 0, 1, true, false, 1, 50)
	x, y, b = core.mouse.get()
	assert_eq(x, 333, "still virtual after synthesized tap")
	assert_eq(y, 444, "still virtual y after synthesized tap")
	assert_eq(b, 0, "buttons released after tap")

	-- Genuine physical mouse motion switches back
	mock_mouse_x, mock_mouse_y, mock_mouse_btn = 777, 888, 0
	mouse:receiveMouseMotion("none", 777, 888, 10, 10)
	x, y, b = core.mouse.get()
	assert_eq(x, 777, "reverted to physical x")
	assert_eq(y, 888, "reverted to physical y")
end)

test("PC desktop mode (isMobileUI=false) leaves touch a no-op and mouse shim transparent", function()
	setupMobile(1.0, 1.0)
	_G.config.settings.mobile_ui = false
	mock_mouse_x, mock_mouse_y, mock_mouse_btn = 55, 66, 0
	local mouse = newMockMouse(false)

	TouchManager:onTouch(mouse, 1, 200, 200, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouch(mouse, 1, 200, 200, 0, 0, 1, true, false, 1, 20)
	assert_eq(#mouse.events, 0, "no events when isMobileUI=false")

	local x, y = core.mouse.get()
	assert_eq(x, 55, "physical x returned on PC")
	assert_eq(y, 66, "physical y returned on PC")
end)

-- =========================================================================
-- 3. N86 & N87 edge cases
-- =========================================================================

test("N86: setTouchMouseEvents(false) failure keeps TouchManager disabled and avoids duplicate input", function()
	setupMobile(1.0, 1.0)
	TouchManager:uninstallMouseShim()
	TouchManager:reset()
	mock_set_touch_mouse_result = false
	mock_mouse_x, mock_mouse_y, mock_mouse_btn = 10, 20, 0

	assert_false(TouchManager:ensureMobileInput(), "ensureMobileInput returns false on failure")
	assert_false(TouchManager._mobile_input_ready, "_mobile_input_ready remains false")
	assert_false(TouchManager._mouse_shim_installed, "mouse shim not installed when disabled")

	local mouse = newMockMouse(false)
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, true, false, 1, 20)
	assert_eq(#mouse.events, 0, "no synthetic events emitted while SDL synthesis could not be disabled")

	-- Recovers once SDL succeeds
	mock_set_touch_mouse_result = true
	TouchManager:onTouch(mouse, 2, 100, 100, 0, 0, 1, false, false, 1, 40)
	TouchManager:onTouch(mouse, 2, 100, 100, 0, 0, 1, true, false, 1, 60)
	assert_true(TouchManager._mobile_input_ready, "recovers once setTouchMouseEvents returns true")
	assert_eq(#mouse.events, 3, "synthetic tap works after recovery")
end)

test("N87: nested _synthesizing preserves depth and recovers on error", function()
	setupMobile(1.0, 1.0)
	assert_false(TouchManager:isSynthesizing(), "initially false")
	local inner_was_synth = false
	local outer_after_inner = false
	TouchManager:_emitSynthesized(function()
		assert_true(TouchManager:isSynthesizing(), "outer is synth")
		TouchManager:_emitSynthesized(function()
			inner_was_synth = TouchManager:isSynthesizing()
		end)
		outer_after_inner = TouchManager:isSynthesizing()
	end)
	assert_true(inner_was_synth, "inner is synth")
	assert_true(outer_after_inner, "outer stays synth after inner returns")
	assert_false(TouchManager:isSynthesizing(), "cleared after outer returns")

	-- Error safety
	local ok = pcall(function()
		TouchManager:_emitSynthesized(function()
			error("boom")
		end)
	end)
	assert_false(ok, "error propagated")
	assert_false(TouchManager:isSynthesizing(), "depth restored to 0 on error")
	assert_eq(TouchManager._synth_depth, 0, "_synth_depth is 0")
end)

test("N87: different touchId devices do not pair into PINCH", function()
	setupMobile(1.0, 1.0)
	local mouse = newMockMouse(false)
	local zm = mouse:registerZone(0, 0, 600, 600, function() end, nil, "map")
	zm.pinchable = true
	zm.on_pinch = function() end

	TouchManager:onTouch(mouse, 1, 100, 100, 0, 0, 1, false, false, 1, 0) -- touchId=1
	TouchManager:onTouch(mouse, 1, 300, 100, 0, 0, 1, false, false, 2, 10) -- touchId=2
	assert_false(TouchManager:isPinching(), "different touchId must not trigger pinch")
end)

-- =========================================================================
-- 4. N88: Real widget integration tests (Mouse, ListColumns, NumberSlider, Dialog)
-- =========================================================================

local class = require "engine.class"
local RealMouse = require "engine.Mouse"

-- Minimal stubs for KeyBind, Particles, Base, Numberbox so real UI widgets load cleanly
local function newMockKeyBind()
	local kb = { virtuals = {}, binds = {}, commands = {}, use_unicode = false }
	function kb:reset() self.virtuals = {}; self.commands = {} end
	function kb:addBind(v, fct) self.virtuals[v] = fct end
	function kb:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = type(v) == "function" and v or self.virtuals[v] end end
	function kb:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
	function kb:triggerVirtual(v) if self.virtuals[v] then self.virtuals[v]() end end
	function kb:receiveKey() return false end
	function kb:unicodeInput(v) self.use_unicode = v end
	return kb
end
package.loaded["engine.KeyBind"] = { new = newMockKeyBind, receiveKey = function() return false end }
package.loaded["engine.Particles"] = { new = function() return { ps = { isAlive = function() return false end, toScreen = function() end }, dieDisplay = function() end } end }

local function makeMockTex(w, h)
	local t = { toScreenFull = function() end, toScreenPrecise = function() end }
	return { t = t, _tex = t, w = w or 10, h = h or 10, tw = w or 10, th = h or 10, _tex_w = w or 10, _tex_h = h or 10 }
end
local function makeMockFont(h)
	local fh = h or 14
	return {
		lineSkip = function() return fh end,
		height = function() return fh end,
		size = function(_, s) return #(tostring(s or "")) * 8, fh end,
		setStyle = function() end,
		draw = function(_, s)
			local w = #(tostring(s or "")) * 8
			return { makeMockTex(w, fh) }
		end,
	}
end

local MockBase = {}
class.make(MockBase)
MockBase._NAME = "engine.ui.Base"
MockBase.font = makeMockFont(14)
MockBase.font_h = 14
MockBase.font_bold = makeMockFont(16)
MockBase.font_bold_h = 16
MockBase.ui = "metal"
MockBase.ui_conf = {
	metal = { frame_ox1 = -10, frame_ox2 = 10, frame_oy1 = -10, frame_oy2 = 10, frame_alpha = 1, frame_darkness = 1 },
	dark = { frame_ox1 = -10, frame_ox2 = 10, frame_oy1 = -10, frame_oy2 = 10, frame_alpha = 1, frame_darkness = 1 },
}
function MockBase:inherited(base)
	self.font = base.font
	self.font_h = base.font_h
	self.font_bold = base.font_bold
	self.font_bold_h = base.font_bold_h
end
function MockBase:init(t, no_gen)
	self.mouse = RealMouse.new()
	self.key = newMockKeyBind()
	if not rawget(self, "ui") then self.ui = self.ui end
	if not no_gen then self:generate() end
end
function MockBase:getUITexture() return makeMockTex(12, 16) end
function MockBase:makeFrame(_, w, h)
	local b = makeMockTex(4, 4)
	return { w = w or 20, h = h or 20, b1 = b, b2 = b, b3 = b, b4 = b, b5 = b, b6 = b, b7 = b, b8 = b, b9 = b }
end
function MockBase:drawFontLine(font, text)
	local w, h = font:size(text)
	return makeMockTex(w, h)
end
function MockBase:drawFrame() end
function MockBase:textureToScreen() end
function MockBase:sound() end
function MockBase:positioned(x, y, ox, oy) self._pos_x, self._pos_y, self._pos_ox, self._pos_oy = x, y, ox, oy end
function MockBase:display() end
function MockBase:changeDefault(ui) MockBase.ui = ui end
package.loaded["engine.ui.Base"] = MockBase

local MockNumberbox = {}
class.make(MockNumberbox)
function MockNumberbox:init(t)
	self.min = t.min or 0
	self.max = t.max or 100
	self.number = t.number or self.min
	self.w = 20
	self.h = 16
	self.mouse = RealMouse.new()
	self.key = newMockKeyBind()
	self.fct = t.fct
end
function MockNumberbox:updateText(delta)
	self.number = util.bound(self.number + (delta or 0), self.min, self.max)
end
function MockNumberbox:setFocus() end
function MockNumberbox:display() end
package.loaded["engine.ui.Numberbox"] = MockNumberbox

_G.game = {
	w = 2400, h = 1080,
	onTickEnd = function(_, fn) fn() end,
	unregisterDialog = function() end,
}

-- Ensure string:toString exists for ListColumns
if not string.toString then
	function string:toString() return self end
end

local ListColumns = require "engine.ui.ListColumns"
local NumberSlider = require "engine.ui.NumberSlider"
local Dialog = require "engine.ui.Dialog"

test("M1 (real ListColumns): tap non-first row, tap after scroll, header/blank tap do not mis-fire onUse", function()
	setupMobile(1.0, 1.0) -- util.dp(42) = 42, so row_height = 42
	local used = {}
	local selected = {}
	local rows = {}
	for i = 1, 10 do rows[i] = { name = "Row " .. i } end

	local lc = ListColumns.new{
		width = 300,
		height = 36 * 5, -- 1 header + 4 visible rows = 180
		scrollbar = true,
		columns = { { name = "Name", width = 100, display_prop = "name" } },
		list = rows,
		fct = function(row, idx) used[#used + 1] = idx end,
		select = function(row, idx) selected[#selected + 1] = idx end,
	}
	assert_eq(lc.row_height, 36, "mobile row_height is 36")
	assert_eq(lc.sel, 1, "initial sel is 1")

	lc.mouse:setCurrent()
	-- Do NOT call lc:display() before tapping!
	-- Header is y=[0,36), row 1=[36,72), row 2=[72,108), row 3=[108,144), row 4=[144,180)
	TouchManager:onTouch(lc.mouse, 1, 50, 120, 0, 0, 1, false, false, 1, 10)
	TouchManager:onTouch(lc.mouse, 1, 50, 120, 0, 0, 1, true, false, 1, 50)
	assert_eq(lc.sel, 3, "sel updated to row 3 before onUse")
	assert_eq(#used, 1, "onUse called once")
	assert_eq(used[1], 3, "onUse received row 3, not stale row 1")

	-- Tap header (y=20) -> must NOT call onUse
	TouchManager:onTouch(lc.mouse, 1, 50, 20, 0, 0, 1, false, false, 1, 100)
	TouchManager:onTouch(lc.mouse, 1, 50, 20, 0, 0, 1, true, false, 1, 130)
	assert_eq(#used, 1, "header tap did not call onUse")

	-- Scroll down by 2 rows (72 px -> drag dy = -72)
	lc:touchScroll(-72)
	assert_eq(lc.scrollbar.pos, 72, "scrolled down 72 px")
	-- Now y=[36,72) shows row 3, y=[72,108) shows row 4, y=[108,144) shows row 5
	TouchManager:onTouch(lc.mouse, 1, 50, 120, 0, 0, 1, false, false, 1, 200)
	TouchManager:onTouch(lc.mouse, 1, 50, 120, 0, 0, 1, true, false, 1, 230)
	assert_eq(used[2], 5, "after scrolling 2 rows, y=120 clicks row 5")

	-- Blank area below short list -> must NOT call onUse
	local short_used = 0
	local short_lc = ListColumns.new{
		width = 300,
		height = 42 * 5,
		scrollbar = true,
		columns = { { name = "Name", width = 100, display_prop = "name" } },
		list = { { name = "OnlyOne" } },
		fct = function() short_used = short_used + 1 end,
	}
	short_lc.mouse:setCurrent()
	TouchManager:onTouch(short_lc.mouse, 1, 50, 160, 0, 0, 1, false, false, 1, 300)
	TouchManager:onTouch(short_lc.mouse, 1, 50, 160, 0, 0, 1, true, false, 1, 330)
	assert_eq(short_used, 0, "blank area below rows did not trigger onUse")
end)

test("M2 (real NumberSlider + Mouse): cancel clears pressed state on iscanceled, cancelAll, mouse switch, and pinch", function()
	local function makeSlider()
		setupMobile(1.0, 1.0)
		local s = NumberSlider.new{
			title = "",
			size = 224, -- left=12, track=200, right=12
			min = 0,
			max = 100,
			step = 1,
			value = 0,
		}
		-- Mark pinchable for pinch-transition subtest
		for _, z in ipairs(s.mouse.areas) do
			z.pinchable = true
			z.on_pinch = function() end
		end
		s.mouse:setCurrent()
		return s
	end

	-- 1. iscanceled
	local s1 = makeSlider()
	TouchManager:onTouch(s1.mouse, 1, 100, 8, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(s1.mouse, 1, 130, 8, 30, 0, 1, 1, 20)
	assert_eq(s1._current_button, "left", "slider pressed during drag")
	assert_eq(s1.mouse.status.left, true, "mouse.status.left true during drag")
	local val_before = s1.value
	TouchManager:onTouch(s1.mouse, 1, 130, 8, 0, 0, 1, false, true, 1, 40)
	assert_eq(s1._current_button, "none", "iscanceled cleared _current_button")
	assert_eq(s1.mouse.status.left, false, "iscanceled cleared mouse.status.left")
	s1.mouse:receiveMouseMotion("none", 190, 8, 60, 0)
	assert_eq(s1.value, val_before, "subsequent motion does not alter slider after iscanceled")

	-- 2. cancelAll()
	local s2 = makeSlider()
	TouchManager:onTouch(s2.mouse, 1, 100, 8, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(s2.mouse, 1, 130, 8, 30, 0, 1, 1, 20)
	local v2 = s2.value
	TouchManager:cancelAll("focus_lost")
	assert_eq(s2._current_button, "none", "cancelAll cleared _current_button")
	assert_eq(s2.mouse.status.left, false, "cancelAll cleared mouse.status.left")
	s2.mouse:receiveMouseMotion("none", 190, 8, 60, 0)
	assert_eq(s2.value, v2, "subsequent motion does not alter slider after cancelAll")

	-- 3. Dialog / Mouse handler switch
	local s3 = makeSlider()
	local other_mouse = RealMouse.new()
	TouchManager:onTouch(s3.mouse, 1, 100, 8, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(s3.mouse, 1, 130, 8, 30, 0, 1, 1, 20)
	other_mouse:setCurrent()
	assert_eq(s3._current_button, "none", "mouse switch cleared _current_button")
	assert_eq(s3.mouse.status.left, false, "mouse switch cleared mouse.status.left")

	-- 4. Transition from drag to PINCH
	local s4 = makeSlider()
	TouchManager:onTouch(s4.mouse, 1, 100, 8, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(s4.mouse, 1, 130, 8, 30, 0, 1, 1, 20)
	assert_eq(s4._current_button, "left", "dragging before pinch")
	local v4 = s4.value
	TouchManager:onTouch(s4.mouse, 2, 160, 8, 0, 0, 1, false, false, 1, 30)
	assert_true(TouchManager:isPinching(), "entered pinch")
	assert_eq(s4._current_button, "none", "pinch transition cleared _current_button")
	assert_eq(s4.mouse.status.left, false, "pinch transition cleared mouse.status.left")
	s4.mouse:receiveMouseMotion("none", 195, 8, 35, 0)
	assert_eq(s4.value, v4, "subsequent motion does not alter slider after pinch")
end)

test("M3 (real Dialog + NumberSlider + Button): drag off slider onto button does not click button; TAP across buttons cancelled; cancelAll on down aborts up", function()
	setupMobile(1.0, 1.0)
	mock_safe_area = { x = 0, y = 0, w = 1000, h = 800, l = 0, t = 0, r = 0, b = 0 }
	mock_win_w, mock_win_h = 1000, 800

	local d = Dialog.new("Test", 600, 300, 100, 100)
	local slider = NumberSlider.new{ title = "", size = 224, min = 0, max = 100, step = 1, value = 0 }
	local btn_clicks = 0
	local btn = {
		w = 150, h = 40, can_focus = true, can_focus_mouse = true,
		mouse = RealMouse.new(),
		key = newMockKeyBind(),
		setFocus = function() end,
		positioned = function() end,
		display = function() end,
	}
	btn.mouse:registerZone(0, 0, 150, 40, function(button, _, _, _, _, _, _, ev)
		if button == "left" and ev == "button" then btn_clicks = btn_clicks + 1 end
	end)

	-- Button A and Button B placed right next to each other (within slop=8 for TAP cross-target test)
	local a_clicks, b_clicks = 0, 0
	local btnA = {
		w = 40, h = 40, can_focus = true, can_focus_mouse = true,
		mouse = RealMouse.new(), key = newMockKeyBind(),
		setFocus = function() end, positioned = function() end, display = function() end,
	}
	btnA.mouse:registerZone(0, 0, 40, 40, function(button, _, _, _, _, _, _, ev)
		if button == "left" and ev == "button" then a_clicks = a_clicks + 1 end
	end)
	local btnB = {
		w = 40, h = 40, can_focus = true, can_focus_mouse = true,
		mouse = RealMouse.new(), key = newMockKeyBind(),
		setFocus = function() end, positioned = function() end, display = function() end,
	}
	btnB.mouse:registerZone(0, 0, 40, 40, function(button, _, _, _, _, _, _, ev)
		if button == "left" and ev == "button" then b_clicks = b_clicks + 1 end
	end)

	-- Button C cancels on down -> up must NOT fire
	local c_downs, c_ups = 0, 0
	local btnC = {
		w = 80, h = 40, can_focus = true, can_focus_mouse = true,
		mouse = RealMouse.new(), key = newMockKeyBind(),
		setFocus = function() end, positioned = function() end, display = function() end,
	}
	btnC.mouse:allowDownEvent(true)
	btnC.mouse:registerZone(0, 0, 80, 40, function(button, _, _, _, _, _, _, ev)
		if button == "left" and ev == "button-down" then
			c_downs = c_downs + 1
			TouchManager:cancelAll("dialog_change")
		elseif button == "left" and ev == "button" then
			c_ups = c_ups + 1
		end
	end)

	d:loadUI{
		{ left = 10, top = 20, ui = slider },
		{ left = 260, top = 20, ui = btn },
		{ left = 10, top = 100, ui = btnA },
		{ left = 52, top = 100, ui = btnB },
		{ left = 150, top = 100, ui = btnC },
	}
	d:setupUI()
	d.mouse:setCurrent()

	local sx = d.display_x + d.ix + 10 + 100 -- on slider track
	local sy = d.display_y + d.iy + 20 + 8
	local bx = d.display_x + d.ix + 260 + 50 -- on adjacent btn
	local by = d.display_y + d.iy + 20 + 20

	-- Drag from slider onto adjacent button and release
	TouchManager:onTouch(d.mouse, 1, sx, sy, 0, 0, 1, false, false, 1, 0)
	TouchManager:onTouchMotion(d.mouse, 1, bx, by, bx - sx, by - sy, 1, 1, 20)
	TouchManager:onTouch(d.mouse, 1, bx, by, 0, 0, 1, true, false, 1, 40)
	assert_eq(btn_clicks, 0, "releasing slider drag on adjacent button must NOT activate button")
	assert_eq(slider._current_button, "none", "slider released cleanly")
	assert_eq(slider.value, 100, "slider clamped to max while dragging past right edge")

	-- TAP down on btnA (x=48), up on btnB (x=54): dist=6 <= slop=8, but different capture_key
	local ax = d.display_x + d.ix + 48
	local ay = d.display_y + d.iy + 120
	local btx = d.display_x + d.ix + 54
	TouchManager:onTouch(d.mouse, 1, ax, ay, 0, 0, 1, false, false, 1, 100)
	TouchManager:onTouch(d.mouse, 1, btx, ay, 0, 0, 1, true, false, 1, 130)
	assert_eq(a_clicks, 0, "btnA not clicked when released on btnB")
	assert_eq(b_clicks, 0, "btnB not clicked when pressed on btnA")

	-- TAP on btnC where down triggers cancelAll -> up must NOT fire
	local cx = d.display_x + d.ix + 180
	local cy = d.display_y + d.iy + 120
	TouchManager:onTouch(d.mouse, 1, cx, cy, 0, 0, 1, false, false, 1, 200)
	TouchManager:onTouch(d.mouse, 1, cx, cy, 0, 0, 1, true, false, 1, 220)
	assert_eq(c_downs, 1, "btnC received down")
	assert_eq(c_ups, 0, "btnC did NOT receive up after cancelAll on down")
	assert_eq(d.mouse.status.left, false, "dialog mouse status.left cleared")
	assert_eq(btnC.mouse.status.left, false, "child btnC.mouse.status.left cleared on down cancelAll (M2)")

	-- M2 residual: TAP on btnErr where down throws -> both root and child mouse status.left cleared
	local err_btn = {
		w = 40, h = 40, can_focus = true, can_focus_mouse = true,
		mouse = RealMouse.new(), key = newMockKeyBind(),
		setFocus = function() end, positioned = function() end, display = function() end,
	}
	err_btn.mouse:allowDownEvent(true)
	err_btn.mouse:registerZone(0, 0, 40, 40, function(button, _, _, _, _, _, _, ev)
		if button == "left" and ev == "button-down" then error("boom-on-down") end
	end)
	d:loadUI{
		{ left = 10, top = 20, ui = slider },
		{ left = 260, top = 20, ui = btn },
		{ left = 10, top = 100, ui = btnA },
		{ left = 52, top = 100, ui = btnB },
		{ left = 150, top = 100, ui = btnC },
		{ left = 250, top = 100, ui = err_btn },
	}
	d:setupUI()
	d.mouse:setCurrent()
	local ex = d.display_x + d.ix + 265
	local ey = d.display_y + d.iy + 115
	TouchManager:onTouch(d.mouse, 1, ex, ey, 0, 0, 1, false, false, 1, 300)
	local ok_err = pcall(function()
		TouchManager:onTouch(d.mouse, 1, ex, ey, 0, 0, 1, true, false, 1, 320)
	end)
	assert_eq(ok_err, false, "down callback error propagated")
	assert_eq(d.mouse.status.left, false, "dialog mouse status.left cleared after down error (M2)")
	assert_eq(err_btn.mouse.status.left, false, "child err_btn.mouse.status.left cleared after down error (M2)")

	-- M3 residual: dragging from NumberSlider left arrow to right arrow (both reject button-down) must not increment value
	slider.nbox.number = 50
	slider:onChange()
	local val_before = slider.value
	local lax = d.display_x + d.ix + 10 + slider.title_w + math.floor(slider.left.w / 2)
	local lay = d.display_y + d.iy + 20 + math.floor(slider.h / 2)
	local rax = d.display_x + d.ix + 10 + slider.title_w + slider.size - math.floor(slider.right.w / 2)
	TouchManager:onTouch(d.mouse, 1, lax, lay, 0, 0, 1, false, false, 1, 400)
	TouchManager:onTouchMotion(d.mouse, 1, rax, lay, rax - lax, 0, 1, 1, 420)
	TouchManager:onTouch(d.mouse, 1, rax, lay, 0, 0, 1, true, false, 1, 440)
	assert_eq(slider.value, val_before, "dragging from left arrow to right arrow must not change slider value (M3)")
	assert_eq(slider.mouse.status.left, false, "slider.mouse.status.left cleared when down rejected (M3)")
	assert_eq(d.mouse.status.left, false, "dialog mouse status.left cleared when down rejected (M3)")
end)

test("N85 (real Dialog): reclampToSafeArea restores desired size and repositions anchored children without duplicating zones", function()
	setupMobile(1.0, 1.0)
	mock_safe_area = { x = 0, y = 0, w = 1000, h = 800, l = 0, t = 0, r = 0, b = 0 }
	mock_win_w, mock_win_h = 1000, 800

	local d = Dialog.new("Resizable", 800, 600)
	local ok_btn = {
		w = 100, h = 30, can_focus = true,
		mouse = RealMouse.new(), key = newMockKeyBind(),
		setFocus = function() end, positioned = function() end, display = function() end,
	}
	local center_btn = {
		w = 100, h = 30, can_focus = true,
		mouse = RealMouse.new(), key = newMockKeyBind(),
		setFocus = function() end, positioned = function() end, display = function() end,
	}
	d:loadUI{
		{ right = 10, bottom = 10, ui = ok_btn },
		{ hcenter = 0, vcenter = 0, ui = center_btn },
	}
	d:setupUI()
	local orig_w, orig_h = d.w, d.h
	local orig_ok_x, orig_ok_y = d.uis[1].x, d.uis[1].y
	local orig_cx, orig_cy = d.uis[2].x, d.uis[2].y
	local orig_zone_count = #d.mouse.areas
	assert_eq(orig_w, 800, "initial desired width 800")
	assert_eq(orig_h, 600, "initial desired height 600")

	-- Shrink safe area
	mock_safe_area = { x = 100, y = 80, w = 500, h = 400, l = 100, t = 80, r = 400, b = 320 }
	d:reclampToSafeArea()
	assert_eq(d.w, 492, "clamped width 500 - 2*dp(4)")
	assert_eq(d.h, 392, "clamped height 400 - 2*dp(4)")
	assert_eq(d.uis[1].x, d.ix + d.iw - 10 - ok_btn.w, "right-anchored child repositioned on shrink")
	assert_eq(d.uis[1].y, d.iy + d.ih - 10 - ok_btn.h, "bottom-anchored child repositioned on shrink")
	assert_eq(#d.mouse.areas, orig_zone_count, "no duplicate dialog mouse zones on shrink")

	-- Restore safe area -> must restore 800x600 and original child positions
	mock_safe_area = { x = 0, y = 0, w = 1000, h = 800, l = 0, t = 0, r = 0, b = 0 }
	d:reclampToSafeArea()
	assert_eq(d.w, orig_w, "width restored to 800")
	assert_eq(d.h, orig_h, "height restored to 600")
	assert_eq(d.uis[1].x, orig_ok_x, "right-anchored child restored")
	assert_eq(d.uis[1].y, orig_ok_y, "bottom-anchored child restored")
	assert_eq(d.uis[2].x, orig_cx, "centered child x restored")
	assert_eq(d.uis[2].y, orig_cy, "centered child y restored")
	assert_eq(#d.mouse.areas, orig_zone_count, "no duplicate dialog mouse zones on restore")
end)

test("N89/N90: dispatchFirstMatching checks motion vs button strictly and missing setTouchMouseEvents stays disabled", function()
	setupMobile(1.0, 1.0)
	local m = RealMouse.new()
	local hits = 0
	m:registerZone(0, 0, 50, 50, function() hits = hits + 1 end, { button = true })
	assert_eq(m:dispatchFirstMatching("none", 10, 10, 1, 0, "motion"), nil, "button-only zone must not match motion (N89)")
	assert_eq(hits, 0, "button-only zone callback not invoked on motion (N89)")
	assert_true(m:dispatchFirstMatching("left", 10, 10, 0, 0, "button") ~= nil, "button-only zone matches button (N89)")

	TouchManager:reset()
	TouchManager._mobile_input_ready = false
	TouchManager._mobile_input_failed_logged = false
	core.mouse.setTouchMouseEvents = nil
	assert_eq(TouchManager:ensureMobileInput(), false, "missing setTouchMouseEvents disables TouchManager (N90)")
	assert_eq(TouchManager._mobile_input_ready, false, "_mobile_input_ready stays false when API missing (N90)")
end)

test("N190: _tryStartPinch aborts if on_press/on_touch_drag cancel callback switches _current_mouse", function()
	core.mouse.setTouchMouseEvents = function() return true end
	setupMobile(1.0, 1.0)
	local m1 = RealMouse.new()
	local m2 = RealMouse.new()
	TouchManager:onMouseHandlerChanged(m1)
	local z = m1:registerZone(0, 0, 400, 400, function() return true end, nil, "pinch_zone")
	z.capture_key = "pinch_zone"
	z.pinchable = true
	z.on_press = function(pressed)
		if not pressed then
			-- Simulate handler switch during _setFingerPressed(false) without calling cancelAll
			TouchManager:onMouseHandlerChanged(m2)
		end
	end
	TouchManager:onTouch(m1, 1, 100, 100, 0, 0, 1, true, false, 1, 0)
	TouchManager:onTouch(m1, 2, 200, 100, 0, 0, 1, true, false, 1, 10)
	assert_eq(TouchManager:isPinching(), false, "N190: pinch aborted when on_press(false) switched _current_mouse")

	-- Also test switch during on_touch_drag cancel
	TouchManager:reset()
	TouchManager:onMouseHandlerChanged(m1)
	local z2 = m1:registerZone(0, 0, 400, 400, function() return true end, nil, "pinch_drag_zone")
	z2.capture_key = "pinch_drag_zone"
	z2.pinchable = true
	z2.on_touch_drag = function(_, _, _, _, phase)
		if phase == "cancel" then
			TouchManager:onMouseHandlerChanged(m2)
		end
	end
	TouchManager:onTouch(m1, 1, 100, 100, 0, 0, 1, true, false, 1, 0)
	TouchManager:onTouchMotion(m1, 1, 140, 100, 40, 0, 1, 1, 20)
	TouchManager:onTouch(m1, 2, 220, 100, 0, 0, 1, true, false, 1, 30)
	assert_eq(TouchManager:isPinching(), false, "N190: pinch aborted when on_touch_drag cancel switched _current_mouse")
end)

test("Batch 51b: dialog widget without on_long_press emits hover motion only (suppresses click) on long-press", function()
	core.mouse.setTouchMouseEvents = function() return true end
	setupMobile(1.0, 1.0)
	local haptics = {}
	local orig_haptic = util.haptic
	util.haptic = function(k) haptics[#haptics + 1] = k end

	local mouse = newMockMouse(false)
	TouchManager:onMouseHandlerChanged(mouse)
	local mock_widget = { name = "list_widget", can_focus = true }
	local z = mouse:registerZone(0, 0, 200, 200, function() end, nil, "dialog_body")
	z.widget = mock_widget

	-- Case 1: update() triggers long-press hover preview, UP suppresses click
	TouchManager:onTouch(mouse, 1, 80, 90, 0, 0, 1, false, false, 1, 100)
	TouchManager:update(500) -- 400ms >= 380ms
	assert_eq(#mouse.events, 1, "dialog widget long-press emits exactly 1 event")
	assert_eq(mouse.events[1].kind, "motion", "emitted event is hover motion")
	assert_eq(mouse.events[1].x, 80, "hover motion x matches")
	assert_eq(mouse.events[1].y, 90, "hover motion y matches")
	assert_eq(haptics[#haptics], 0, "hover preview triggers light haptic(0)")
	TouchManager:onTouch(mouse, 1, 80, 90, 0, 0, 1, true, false, 1, 550)
	assert_eq(#mouse.events, 1, "finger UP after hover preview does NOT emit left down/up click")

	-- Case 2: UP fallback (no update() before UP, elapsed >= 380ms) also emits hover motion only
	mouse.events = {}
	haptics = {}
	TouchManager:onTouch(mouse, 2, 110, 120, 0, 0, 1, false, false, 1, 1000)
	TouchManager:onTouch(mouse, 2, 110, 120, 0, 0, 1, true, false, 1, 1450)
	assert_eq(#mouse.events, 1, "UP fallback on dialog widget emits exactly 1 event")
	assert_eq(mouse.events[1].kind, "motion", "UP fallback emits hover motion only")
	assert_eq(haptics[#haptics], 0, "UP fallback triggers light haptic(0)")

	-- Case 3: dialog widget WITH custom on_long_press invokes custom handler, NOT hover fallback
	mouse.events = {}
	local custom_lp = 0
	local z_custom = mouse:registerZone(220, 0, 200, 200, function() end, nil, "dialog_custom")
	z_custom.widget = { name = "custom_widget" }
	z_custom.on_long_press = function() custom_lp = custom_lp + 1 end
	TouchManager:onTouch(mouse, 3, 260, 50, 0, 0, 1, false, false, 1, 2000)
	TouchManager:update(2450)
	TouchManager:onTouch(mouse, 3, 260, 50, 0, 0, 1, true, false, 1, 2500)
	assert_eq(custom_lp, 1, "custom on_long_press still invoked")
	assert_eq(#mouse.events, 0, "custom on_long_press does not emit hover fallback motion")

	-- Case 4: dialog widget with hold_no_long_press = true still emits normal tap on UP
	mouse.events = {}
	local z_hold = mouse:registerZone(440, 0, 200, 200, function() end, nil, "dialog_hold")
	z_hold.widget = { name = "hold_widget" }
	z_hold.hold_no_long_press = true
	TouchManager:onTouch(mouse, 4, 480, 50, 0, 0, 1, false, false, 1, 3000)
	TouchManager:update(3500)
	assert_eq(#mouse.events, 0, "hold_no_long_press suppresses long-press hover preview")
	TouchManager:onTouch(mouse, 4, 480, 50, 0, 0, 1, true, false, 1, 3550)
	assert_eq(#mouse.events, 3, "hold_no_long_press still emits tap on UP")

	-- Case 5 (N3): Real Dialog:findTouchTarget forwards w.hold_no_long_press = true through touch_resolver
	local saved_base = package.loaded["engine.ui.Base"]
	local saved_keybind = package.loaded["engine.KeyBind"]
	local saved_dialog = package.loaded["engine.ui.Dialog"]
	local saved_dialog_class = _G.class
	package.loaded["engine.ui.Base"] = package.loaded["engine.ui.Base"] or { init = function() end }
	package.loaded["engine.KeyBind"] = package.loaded["engine.KeyBind"] or { new = function() return {} end }
	package.loaded["engine.ui.Dialog"] = nil
	local RealDialog = require "engine.ui.Dialog"
	local mock_dlg = setmetatable({
		display_x = 100,
		display_y = 100,
		hasMobileCloseButton = function() return false end,
		uis = {
			{
				x = 10, y = 10,
				ui = {
					w = 120, h = 40,
					can_focus = true,
					hold_no_long_press = true,
					mouse = newMockMouse(false),
				},
			},
		},
	}, { __index = RealDialog })
	local resolved_hit = mock_dlg:findTouchTarget(20, 20)
	assert_true(resolved_hit ~= nil, "N3: Real Dialog:findTouchTarget resolves widget hit")
	assert_eq(resolved_hit.hold_no_long_press, true, "N3: Real Dialog:findTouchTarget forwards w.hold_no_long_press = true")

	-- Wire resolved_hit through a real touch_resolver zone on TouchManager
	local dlg_mouse = newMockMouse(false)
	TouchManager:onMouseHandlerChanged(dlg_mouse)
	local body_z = dlg_mouse:registerZone(100, 100, 200, 200, function() end, nil, "dialog_body")
	body_z.touch_resolver = function(gx, gy) return mock_dlg:findTouchTarget(gx - mock_dlg.display_x, gy - mock_dlg.display_y) end
	TouchManager:onTouch(dlg_mouse, 5, 130, 130, 0, 0, 1, false, false, 1, 4000)
	TouchManager:update(4500)
	assert_eq(#dlg_mouse.events, 0, "N3: real Dialog:findTouchTarget hold_no_long_press suppresses generic hover preview")
	TouchManager:onTouch(dlg_mouse, 5, 130, 130, 0, 0, 1, true, false, 1, 4550)
	assert_eq(#dlg_mouse.events, 3, "N3: real Dialog:findTouchTarget hold_no_long_press still emits tap on UP")

	package.loaded["engine.ui.Base"] = saved_base
	package.loaded["engine.KeyBind"] = saved_keybind
	package.loaded["engine.ui.Dialog"] = saved_dialog
	_G.class = saved_dialog_class
	util.haptic = orig_haptic
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
	os.exit(1)
end
