-- Batch 34c unit tests:
-- P0-4: TouchManager instant on_press feedback (no stuck pressed state) + long-press gap fix
-- P0-4: Mobile HUD _btn_held instant highlight & D-pad cell held feedback
-- N169: Mobile offscreen indicator cache invalidates on same-turn entity move
-- P0-3: PlayerMouse.mouseScrollMap + Map:display decouples camera pan from playerFOV

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path

local passed, failed = 0, 0
local scenarios_passed, scenarios_failed = 0, 0

local function assert_eq(a, b, msg)
	if a ~= b then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (got %s, expected %s)\n", msg or "", tostring(a), tostring(b)))
	else
		passed = passed + 1
	end
end

local function assert_true(v, msg)
	if not v then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (expected truthy, got %s)\n", msg or "", tostring(v)))
	else
		passed = passed + 1
	end
end

local function test(name, fn)
	local before_failed = failed
	local ok, err = pcall(fn)
	if not ok then
		failed = failed + 1
		scenarios_failed = scenarios_failed + 1
		io.stderr:write(string.format("ERROR in %s: %s\n", name, tostring(err)))
	elseif failed > before_failed then
		scenarios_failed = scenarios_failed + 1
	else
		scenarios_passed = scenarios_passed + 1
		print("PASS: " .. name)
	end
end

-- Shared engine stubs
local mobile_mode = true
local fake_now = 1000
_G._t = function(s) return s end
_G.config = { settings = { mobile_long_press_ms = 380, tome = { smooth_fov = true } } }
_G.util = {
	isMobileUI = function() return mobile_mode end,
	dp = function(v) return v end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
}
_G.core = {
	mouse = {
		get = function() return 0, 0, 0 end,
		setTouchMouseEvents = function() return true end,
	},
	game = { getTime = function() return fake_now end },
}

local TouchManager = require "engine.TouchManager"
TouchManager:setClock(function() return fake_now end)

local function make_mouse_with_zone(zone)
	local m = {
		areas = { zone },
		status = {},
		taps = 0,
	}
	function m:receiveMouseMotion() end
	function m:receiveMouse(button, x, y, isup)
		if isup then self.taps = self.taps + 1 end
		for i = 1, #self.areas do
			local z = self.areas[i]
			if x >= z.x1 and x < z.x2 and y >= z.y1 and y < z.y2 then
				if z.fct then return z.fct(button, x, y, 0, 0, x - z.x1, y - z.y1, isup and "button" or "button-down") end
			end
		end
	end
	function m:dispatchToZone(z, button, x, y, dx, dy, event)
		if event == "button" then
			self.taps = self.taps + 1
		end
		if z.fct then return z.fct(button, x, y, dx, dy, x - z.x1, y - z.y1, event) end
		return true
	end
	TouchManager._current_mouse = m
	return m
end

--------------------------------------------------------------------------------
-- 1. P0-4: TouchManager on_press lifecycle across UP/DRAG/PINCH/LONG_PRESS/CANCEL/error/reentry
--------------------------------------------------------------------------------
test("TouchManager on_press fires immediately on DOWN and always releases on UP/DRAG/PINCH/LONG_PRESS/CANCEL", function()
	mobile_mode = true
	TouchManager:cancelAll("reset")
	local events = {}
	local lp_calls = 0
	local z = {
		x1 = 0, y1 = 0, x2 = 200, y2 = 200,
		capture_key = "btn1",
		pinchable = true,
		on_press = function(pressed, x, y)
			events[#events + 1] = { pressed = pressed, x = x, y = y }
		end,
		on_long_press = function() lp_calls = lp_calls + 1 end,
	}
	local m = make_mouse_with_zone(z)

	-- 1a. Normal TAP: DOWN -> on_press(true), UP -> on_press(false) + tap
	fake_now = 1000
	TouchManager:onTouch(m, 1, 50, 50, 0, 0, 1, false, false, 1, 1000)
	assert_eq(#events, 1, "DOWN fired on_press")
	assert_eq(events[1].pressed, true, "DOWN on_press(true)")
	assert_eq(m.taps, 0, "DOWN does not fire tap action")

	TouchManager:onTouch(m, 1, 52, 50, 0, 0, 0, true, false, 1, 1050)
	assert_eq(#events, 2, "UP fired on_press release")
	assert_eq(events[2].pressed, false, "UP on_press(false)")
	assert_eq(m.taps, 1, "UP fired tap action")

	-- 1b. DRAG (> slop): releases on_press(false) on transition to DRAGGING, not duplicated on UP
	events = {}
	TouchManager:onTouch(m, 2, 50, 50, 0, 0, 1, false, false, 1, 2000)
	assert_eq(events[1].pressed, true, "drag DOWN on_press(true)")
	TouchManager:onTouchMotion(m, 2, 100, 50, 50, 0, 1, 1, 2020)
	assert_eq(#events, 2, "transition to DRAGGING fired on_press(false)")
	assert_eq(events[2].pressed, false, "DRAGGING on_press(false)")
	TouchManager:onTouch(m, 2, 100, 50, 0, 0, 0, true, false, 1, 2040)
	assert_eq(#events, 2, "UP after DRAGGING does not double-fire on_press(false)")

	-- 1c. PINCH: 2nd finger cancels 1st finger press and never leaves 2nd pressed
	events = {}
	TouchManager:onTouch(m, 3, 40, 40, 0, 0, 1, false, false, 1, 3000)
	assert_eq(#events, 1, "pinch finger 1 DOWN pressed")
	TouchManager:onTouch(m, 4, 120, 120, 0, 0, 1, false, false, 1, 3010)
	assert_eq(#events, 2, "pinch start released finger 1 press")
	assert_eq(events[2].pressed, false, "pinch release is false")
	TouchManager:onTouch(m, 3, 40, 40, 0, 0, 0, true, false, 1, 3050)
	TouchManager:onTouch(m, 4, 120, 120, 0, 0, 0, true, false, 1, 3060)
	assert_eq(#events, 2, "pinch UP leaves no extra press events")

	-- 1d. LONG_PRESS via update(): releases on_press(false) before on_long_press
	events = {}
	lp_calls = 0
	TouchManager:onTouch(m, 5, 50, 50, 0, 0, 1, false, false, 1, 4000)
	assert_eq(events[1].pressed, true, "long-press DOWN on_press(true)")
	TouchManager:update(4400)
	assert_eq(#events, 2, "long-press update fired on_press(false)")
	assert_eq(events[2].pressed, false, "long-press release is false")
	assert_eq(lp_calls, 1, "on_long_press fired")
	TouchManager:onTouch(m, 5, 50, 50, 0, 0, 0, true, false, 1, 4450)
	assert_eq(#events, 2, "UP after CONSUMED long-press does not double-release")
	assert_eq(lp_calls, 1, "UP after CONSUMED long-press does not double-fire on_long_press")

	-- 1e. iscanceled and cancelAll() both release cleanly
	events = {}
	TouchManager:onTouch(m, 6, 50, 50, 0, 0, 1, false, false, 1, 5000)
	TouchManager:onTouch(m, 6, 50, 50, 0, 0, 0, false, true, 1, 5020)
	assert_eq(#events, 2, "iscanceled released on_press")
	assert_eq(events[2].pressed, false, "iscanceled on_press(false)")

	events = {}
	TouchManager:onTouch(m, 7, 50, 50, 0, 0, 1, false, false, 1, 6000)
	TouchManager:cancelAll("test")
	assert_eq(#events, 2, "cancelAll released on_press")
	assert_eq(events[2].pressed, false, "cancelAll on_press(false)")
end)

test("TouchManager on_press handles thrown errors and re-entrant cancelAll without stuck state", function()
	mobile_mode = true
	TouchManager:cancelAll("reset")
	local release_count = 0
	local z_err = {
		x1 = 0, y1 = 0, x2 = 100, y2 = 100,
		capture_key = "err_btn",
		on_press = function(pressed)
			if not pressed then
				release_count = release_count + 1
				TouchManager:cancelAll("reentrant")
				error("boom in on_press")
			end
		end,
	}
	local m = make_mouse_with_zone(z_err)
	TouchManager:onTouch(m, 10, 20, 20, 0, 0, 1, false, false, 1, 1000)
	TouchManager:onTouch(m, 10, 20, 20, 0, 0, 0, true, false, 1, 1020)
	assert_eq(release_count, 1, "re-entrant cancelAll + error in on_press releases exactly once")
	assert_eq(TouchManager:getActiveCount(), 0, "no active fingers remain")
end)

--------------------------------------------------------------------------------
-- 2. P0-4: Long-press threshold unification (no 380..600ms dead gap + UP fallback)
--------------------------------------------------------------------------------
test("TouchManager unifies TAP/LONG_PRESS with mobile_long_press_ms=600 and fires missed long-press on UP", function()
	mobile_mode = true
	TouchManager:cancelAll("reset")
	config.settings.mobile_long_press_ms = 600

	local lp_calls = 0
	local z = {
		x1 = 0, y1 = 0, x2 = 200, y2 = 200,
		capture_key = "gap_btn",
		on_long_press = function() lp_calls = lp_calls + 1 end,
	}
	local m = make_mouse_with_zone(z)

	-- 450ms < 600ms (was inside old 380..600ms dead gap!) -> must fire TAP
	TouchManager:onTouch(m, 1, 50, 50, 0, 0, 1, false, false, 1, 1000)
	TouchManager:onTouch(m, 1, 50, 50, 0, 0, 0, true, false, 1, 1450)
	assert_eq(m.taps, 1, "450ms with long_press_ms=600 triggers TAP (no dead gap)")
	assert_eq(lp_calls, 0, "450ms does not trigger long press")

	-- 650ms >= 600ms with NO update()/display() before UP -> must fire on_long_press on UP
	TouchManager:onTouch(m, 2, 50, 50, 0, 0, 1, false, false, 1, 2000)
	TouchManager:onTouch(m, 2, 50, 50, 0, 0, 0, true, false, 1, 2650)
	assert_eq(m.taps, 1, "650ms does not trigger TAP")
	assert_eq(lp_calls, 1, "650ms without prior update() fires on_long_press on UP")

	config.settings.mobile_long_press_ms = 380
end)

--------------------------------------------------------------------------------
-- 3. P0-4 + N169: Mobile HUD _btn_held instant highlight & offscreen indicator cache
--------------------------------------------------------------------------------
test("Mobile HUD _registerTouchButton & D-pad update _btn_held on DOWN/CANCEL/UP and keep 110ms rebound", function()
	-- Minimal stubs to load mod.class.uiset.Mobile
	local class = require "engine.class"
	local MinimalistStub = {}
	class.make(MinimalistStub)
	package.loaded["mod.class.uiset.Minimalist"] = MinimalistStub
	package.loaded["engine.Shader"] = { default = {} }
	package.loaded["engine.Particles"] = {}
	package.loaded["engine.MapEffect"] = {}
	package.loaded["engine.Tiles"] = {}
	package.loaded["engine.Entity"] = {}
	package.loaded["engine.HotkeysIconsDisplay"] = {}
	package.loaded["engine.LogDisplay"] = {}
	package.loaded["engine.ui.Base"] = {}
	package.loaded["engine.ui.Dialog"] = {}
	package.loaded["mod.class.uiset.MobileInspectCard"] = {}
	-- Load real engine.Map before Mobile
	require "engine.Map"

	local Mobile = require "class.uiset.Mobile"
	local ui = setmetatable({
		_btn_pressed = {},
		_btn_held = {},
		_mobile_zone_names = {},
		isTargeting = function() return false end,
	}, { __index = Mobile })

	local zones = {}
	local mock_mouse = {
		areas = zones,
		status = {},
		registerZone = function(self, x, y, w, h, fct, mode, name)
			local z = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, name = name }
			zones[#zones + 1] = z
			return z
		end,
		unregisterZone = function(self, name)
			for i = #zones, 1, -1 do
				if zones[i].name == name then table.remove(zones, i) end
			end
		end,
		receiveMouseMotion = function() end,
		receiveMouse = function(self, button, x, y, isup)
			for i = 1, #zones do
				local z = zones[i]
				if x >= z.x1 and x < z.x2 and y >= z.y1 and y < z.y2 then
					return z.fct(button, x, y, 0, 0, x - z.x1, y - z.y1, isup and "button" or "button-down")
				end
			end
		end,
		dispatchToZone = function(self, z, button, x, y, dx, dy, event)
			return z.fct(button, x, y, dx, dy, x - z.x1, y - z.y1, event)
		end,
	}
	TouchManager._current_mouse = mock_mouse

	local tapped = 0
	local z = ui:_registerTouchButton(mock_mouse, "mobile_bag", { x = 10, y = 10, w = 80, h = 40 }, function()
		tapped = tapped + 1
	end)
	assert_true(z and type(z.on_press) == "function", "button zone exposes on_press")

	fake_now = 5000
	TouchManager:onTouch(mock_mouse, 1, 30, 25, 0, 0, 1, false, false, 1, 5000)
	assert_eq(ui._btn_held["mobile_bag"], 1, "DOWN immediately sets _btn_held refcount=1")
	assert_eq(tapped, 0, "DOWN does not execute tap action")

	-- N183: Second finger on same button increments refcount to 2; releasing 1st keeps held=1
	TouchManager:onTouch(mock_mouse, 9, 40, 25, 0, 0, 1, false, false, 1, 5010)
	assert_eq(ui._btn_held["mobile_bag"], 2, "2nd finger increments _btn_held to 2")
	TouchManager:onTouch(mock_mouse, 9, 40, 25, 0, 0, 0, false, true, 1, 5015)
	assert_eq(ui._btn_held["mobile_bag"], 1, "releasing 2nd finger keeps 1st finger held=1")

	-- Cancel clears _btn_held without setting _btn_pressed
	TouchManager:onTouch(mock_mouse, 1, 30, 25, 0, 0, 0, false, true, 1, 5020)
	assert_eq(ui._btn_held["mobile_bag"], nil, "CANCEL immediately clears _btn_held")
	assert_eq(ui._btn_pressed["mobile_bag"], nil, "CANCEL does not set rebound _btn_pressed")

	-- Normal TAP clears _btn_held and sets 110ms rebound _btn_pressed
	fake_now = 6000
	TouchManager:onTouch(mock_mouse, 2, 30, 25, 0, 0, 1, false, false, 1, 6000)
	assert_eq(ui._btn_held["mobile_bag"], 1, "TAP DOWN sets _btn_held refcount=1")
	fake_now = 6040
	TouchManager:onTouch(mock_mouse, 2, 30, 25, 0, 0, 0, true, false, 1, 6040)
	assert_eq(ui._btn_held["mobile_bag"], nil, "TAP UP clears _btn_held")
	assert_eq(tapped, 1, "TAP UP executes action")
	assert_eq(ui._btn_pressed["mobile_bag"], 6150, "TAP UP sets 110ms rebound highlight")
end)

test("N169: Mobile _getOffscreenIndicators invalidates cache when entity moves within same turn", function()
	local Mobile = require "class.uiset.Mobile"
	local orig_compute = Mobile.computeOffscreenIndicators

	local compute_calls = 0
	local npc = { x = 10, y = 10, dead = false }
	local player = { x = 5, y = 5, canSee = function() return true end, reactionToward = function() return -100 end }
	local map = {
		mx = 0, my = 0, display_x = 0, display_y = 0, zoom = 1,
		seens = function() return true end,
	}
	local level = {
		entities = { [1] = npc },
		hasEntity = function(_, e) return e == npc end,
	}
	local layout = { safe = { x = 0, y = 0, w = 800, h = 480 } }
	_G.game = { turn = 42 }

	Mobile.computeOffscreenIndicators = function()
		compute_calls = compute_calls + 1
		return { { entity = npc, x = 790, y = 240 } }
	end

	local ui = setmetatable({}, { __index = Mobile })
	local l1 = ui:_getOffscreenIndicators(player, level, map, layout, false, {}, 1000)
	assert_eq(compute_calls, 1, "first call computes indicators")
	assert_eq(l1[1]._cached_x, 10, "cached entity x stored")

	-- Same turn, same coords, within TTL -> cache hit
	ui:_getOffscreenIndicators(player, level, map, layout, false, {}, 1050)
	assert_eq(compute_calls, 1, "unchanged entity hits indicator cache")

	-- Same turn, entity teleports/moves -> cache MUST invalidate immediately (N169)
	npc.x = 12
	ui:_getOffscreenIndicators(player, level, map, layout, false, {}, 1060)
	assert_eq(compute_calls, 2, "same-turn entity move invalidates indicator cache")

	Mobile.computeOffscreenIndicators = orig_compute
end)

--------------------------------------------------------------------------------
-- 4. P0-3: PlayerMouse.mouseScrollMap + Map:display decouples pan from playerFOV
--------------------------------------------------------------------------------
test("P0-3: mouseScrollMap skips map.changed on sub-tile pan, uses _camera_changed on cross-tile, keeps PC path", function()
	package.loaded["engine.Particles"] = {}
	package.loaded["engine.MapEffect"] = {}
	package.loaded["engine.Tiles"] = {}
	local Map = require "engine.Map"
	package.loaded["engine.Astar"] = {}
	local PlayerMouse = require "engine.interface.PlayerMouse"
	local pm = setmetatable({}, { __index = PlayerMouse })
	pm:resetMouseScrollMap()

	local set_scroll_calls = 0
	local to_screen_changed_args = {}
	local map = {
		mx = 10, my = 10,
		tile_w = 64, tile_h = 64, zoom = 1,
		w = 50, h = 50,
		viewport = { mwidth = 12, mheight = 8 },
		changed = false,
		_camera_changed = false,
		display_x = 0, display_y = 0,
		_map = {
			setScroll = function(_, mx, my) set_scroll_calls = set_scroll_calls + 1 end,
			toScreen = function(_, dx, dy, nb, always_show, ch)
				to_screen_changed_args[#to_screen_changed_args + 1] = ch and true or false
			end,
		},
		removeParticleEmitters = function() end,
	}

	-- 4a. Mobile sub-tile pan (< 64px): neither changed nor _camera_changed nor setScroll
	mobile_mode = true
	pm:mouseScrollMap(map, 20, 10)
	assert_eq(map.mx, 10, "sub-tile pan keeps mx")
	assert_eq(map.my, 10, "sub-tile pan keeps my")
	assert_eq(map.changed, false, "sub-tile pan does NOT set map.changed")
	assert_eq(map._camera_changed, false, "sub-tile pan does NOT set map._camera_changed")
	assert_eq(set_scroll_calls, 0, "sub-tile pan does NOT call setScroll")

	-- 4b. Mobile cross-tile pan (+50px => total 70px >= 64px): mx changes, _camera_changed=true, map.changed stays false!
	pm:mouseScrollMap(map, 50, 0)
	assert_eq(map.mx, 9, "cross-tile pan decrements mx")
	assert_eq(map.changed, false, "cross-tile pan does NOT set map.changed (no playerFOV)")
	assert_eq(map._camera_changed, true, "cross-tile pan sets map._camera_changed")
	assert_eq(set_scroll_calls, 1, "cross-tile pan calls setScroll once")

	-- Verify Map:display passes visual_changed=true to _map:toScreen and clears _camera_changed
	Map.display(map, 0, 0, 1, true, nil)
	assert_eq(to_screen_changed_args[1], true, "Map:display forwards _camera_changed as changed=true to C toScreen")
	assert_eq(map._camera_changed, false, "Map:display clears _camera_changed after render")

	-- Next idle frame passes changed=false
	Map.display(map, 0, 0, 1, true, nil)
	assert_eq(to_screen_changed_args[2], false, "idle frame after pan passes changed=false")

	-- 4c. PC desktop path preserves map.changed = true
	mobile_mode = false
	pm:resetMouseScrollMap()
	map.changed = false
	pm:mouseScrollMap(map, 10, 0)
	assert_eq(map.changed, true, "PC desktop mouseScrollMap preserves map.changed=true")
	mobile_mode = true
end)

--------------------------------------------------------------------------------
-- 5. M2 & N181 regressions: on_press(false) reentrancy cancelAll + update() target check
--------------------------------------------------------------------------------
test("M2: on_press(false) calling cancelAll aborts UP tap, update long-press, DRAG start, and PINCH start", function()
	mobile_mode = true
	TouchManager:cancelAll("reset")
	local lp_calls, drag_calls = 0, 0
	local z = {
		x1 = 0, y1 = 0, x2 = 200, y2 = 200,
		capture_key = "reent_zone",
		pinchable = true,
		on_press = function(pressed)
			if not pressed then TouchManager:cancelAll("from_on_press") end
		end,
		on_long_press = function() lp_calls = lp_calls + 1 end,
		on_touch_drag = function() drag_calls = drag_calls + 1 end,
	}
	local m = make_mouse_with_zone(z)

	-- 1) UP path: cancelAll in on_press(false) aborts TAP
	TouchManager:onTouch(m, 1, 50, 50, 0, 0, 1, false, false, 1, 1000)
	TouchManager:onTouch(m, 1, 50, 50, 0, 0, 0, true, false, 1, 1050)
	assert_eq(m.taps, 0, "M2 UP: no tap dispatched after on_press(false) cancelAll")

	-- 2) update() long-press path: cancelAll in on_press(false) aborts on_long_press
	TouchManager:onTouch(m, 2, 50, 50, 0, 0, 1, false, false, 1, 2000)
	TouchManager:update(2500)
	assert_eq(lp_calls, 0, "M2 update: no long-press dispatched after on_press(false) cancelAll")

	-- 3) DRAGGING start path: cancelAll in on_press(false) aborts on_touch_drag
	TouchManager:onTouch(m, 3, 50, 50, 0, 0, 1, false, false, 1, 3000)
	TouchManager:onTouchMotion(m, 3, 100, 50, 50, 0, 1, 1, 3020)
	assert_eq(drag_calls, 0, "M2 drag: no drag start dispatched after on_press(false) cancelAll")

	-- 4) PINCH start path: cancelAll in on_press(false) leaves NO dangling self.pinch
	TouchManager:onTouch(m, 4, 40, 40, 0, 0, 1, false, false, 1, 4000)
	TouchManager:onTouch(m, 5, 120, 120, 0, 0, 1, false, false, 1, 4010)
	assert_eq(TouchManager:isPinching(), false, "M2 pinch: no dangling self.pinch after on_press(false) cancelAll")
	assert_eq(TouchManager:getActiveCount(), 0, "M2 pinch: fingers cleared cleanly")

	-- 5) M2 residual: drag -> pinch where on_touch_drag("cancel") calls cancelAll() leaves NO dangling self.pinch
	local drag_cancel_z = {
		x1 = 0, y1 = 0, x2 = 200, y2 = 200,
		capture_key = "drag_pinch_zone",
		pinchable = true,
		on_touch_drag = function(_, _, _, _, phase)
			if phase == "cancel" then TouchManager:cancelAll("from_drag_cancel") end
		end,
	}
	local m2 = make_mouse_with_zone(drag_cancel_z)
	TouchManager:onTouch(m2, 6, 40, 40, 0, 0, 1, false, false, 1, 5000)
	TouchManager:onTouchMotion(m2, 6, 90, 40, 50, 0, 1, 1, 5020) -- starts drag (drag_cb = true)
	TouchManager:onTouch(m2, 7, 140, 140, 0, 0, 1, false, false, 1, 5030) -- triggers _tryStartPinch -> drag cancel -> cancelAll
	assert_eq(TouchManager:isPinching(), false, "M2 residual: no dangling self.pinch after on_touch_drag(cancel) cancelAll")
	assert_eq(TouchManager:getActiveCount(), 0, "M2 residual: fingers cleared cleanly")
end)

test("N181: update() long-press checks current target capture_key at (f.x, f.y)", function()
	mobile_mode = true
	TouchManager:cancelAll("reset")
	local lp1, lp2 = 0, 0
	local z1 = { x1 = 0, y1 = 0, x2 = 50, y2 = 100, capture_key = "left_zone", on_long_press = function() lp1 = lp1 + 1 end }
	local z2 = { x1 = 50, y1 = 0, x2 = 100, y2 = 100, capture_key = "right_zone", on_long_press = function() lp2 = lp2 + 1 end }
	local m = {
		areas = { z1, z2 },
		status = {},
		receiveMouseMotion = function() end,
		receiveMouse = function() end,
	}
	TouchManager._current_mouse = m

	-- Finger starts at x=48 (inside z1) and moves 4px (<= slop 8px) to x=52 (inside z2)
	TouchManager:onTouch(m, 1, 48, 50, 0, 0, 1, false, false, 1, 1000)
	TouchManager:onTouchMotion(m, 1, 52, 50, 4, 0, 1, 1, 1050)
	TouchManager:update(1500)
	assert_eq(lp1, 0, "N181: crossing edge within slop does not fire old z1 long-press")
	assert_eq(lp2, 0, "N181: crossing edge within slop does not fire z2 long-press")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_passed, scenarios_failed, passed, failed))
if failed > 0 then os.exit(1) end
