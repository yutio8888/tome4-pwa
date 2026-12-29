-- Batch 35 unit tests:
--   - Side-rail 3-column HUD layout (left rail | clean center map_rect | right rail 3x4 12-slot hotbar)
--   - Auto-fallback to floating on narrow / <1.75 aspect screens & explicit floating override
--   - playmap bounded to map_rect & side-rail backdrop blocks tap fallthrough
--   - FBO-safe deferred resizeMapViewport when _in_display == true
--   - Pinned hotkeys during targeting + [Cancel][<][>][CAST] bar above hotkeys (no overlap)
--   - Double-tap same hotkey slot to cast (respecting M1/M2 validity) & tap other slot to cancel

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

local function assert_false(v, msg)
	if v then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (expected falsy, got %s)\n", msg or "", tostring(v)))
	else
		passed = passed + 1
	end
end

local function assert_inside(r, outer, label)
	assert_true(r ~= nil, (label or "") .. " exists")
	if not r then return end
	assert_true(r.x >= outer.x - 1, (label or "") .. " x >= outer.x")
	assert_true(r.y >= outer.y - 1, (label or "") .. " y >= outer.y")
	assert_true(r.x + r.w <= outer.x + outer.w + 1, (label or "") .. " right <= outer right")
	assert_true(r.y + r.h <= outer.y + outer.h + 1, (label or "") .. " bottom <= outer bottom")
end

local function assert_no_overlap(a, b, label)
	if not a or not b then return end
	local sep = (a.x + a.w <= b.x + 1) or (b.x + b.w <= a.x + 1)
		or (a.y + a.h <= b.y + 1) or (b.y + b.h <= a.y + 1)
	assert_true(sep, "no overlap: " .. (label or ""))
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

-- Engine stubs
local mock_safe = { x = 87, y = 8, w = 1627, h = 771 }
local mock_dp_scale = 1.0
_G._t = function(s) return s end
_G.config = { settings = { mobile_ui = true, mobile_hud_layout = "sidebar", locale = "zh_hans" } }
_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	dp = function(v) return math.floor(v * mock_dp_scale + 0.5) end,
	getSafeArea = function() return mock_safe end,
	getHudSafeArea = function() return mock_safe end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
}
_G.core = {
	display = {
		size = function() return 1714, 779, true, false, 2400, 1080 end,
		drawQuad = function() end,
	},
	game = { getTime = function() return 1000 end },
	mouse = { get = function() return 0, 0, 0 end, setTouchMouseEvents = function() return true end },
}

local class = require "engine.class"
local MinimalistStub = {
	init = function(self) self.sizes = {} end,
	activate = function(self) self:resizeIconsHotkeysToolbar() end,
	display = function() end,
	displayHotkeys = function(self)
		if game and game.mouse and not game.mouse:getZone("hotkeys") then
			local hk = self.layout.hotkeys
			game.mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
		end
	end,
	setupMouse = function() end,
}
class.make(MinimalistStub)
package.loaded["mod.class.uiset.Minimalist"] = MinimalistStub
package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.Particles"] = {}
package.loaded["engine.MapEffect"] = {}
package.loaded["engine.Tiles"] = {}
package.loaded["engine.Entity"] = {}
package.loaded["engine.Map"] = { TERRAIN = 1, ACTOR = 2, OBJECT = 3 }
package.loaded["engine.HotkeysIconsDisplay"] = {
	new = function(_, x, y, w, h, _, _, _, iw, ih)
		return {
			x = x, y = y, w = w, h = h, iw = iw, ih = ih,
			enableShadow = function() end,
			resize = function(self, nx, ny, nw, nh) self.x, self.y, self.w, self.h = nx, ny, nw, nh end,
			onMouse = function(self) self.clicks = (self.clicks or 0) + 1 end,
			clicks = 0,
		}
	end,
}
package.loaded["engine.LogDisplay"] = {}
package.loaded["engine.ui.Base"] = {}
package.loaded["engine.ui.Dialog"] = {}
package.loaded["mod.class.uiset.MobileInspectCard"] = {}

local Mobile = require "class.uiset.Mobile"

local function make_mock_mouse()
	local m = { areas = {}, by_name = {} }
	function m:registerZone(x, y, w, h, fct, mode, name, front)
		local z = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, name = name }
		if front then table.insert(self.areas, 1, z) else self.areas[#self.areas + 1] = z end
		if name then self.by_name[name] = z end
		return z
	end
	function m:unregisterZone(name)
		for i = #self.areas, 1, -1 do
			if self.areas[i].name == name then table.remove(self.areas, i) end
		end
		self.by_name[name] = nil
	end
	function m:getZone(name) return self.by_name[name] end
	function m:hitTop(x, y)
		for i = 1, #self.areas do
			local z = self.areas[i]
			if x >= z.x1 and x < z.x2 and y >= z.y1 and y < z.y2 then
				if not z.is_active or z.is_active() then return z end
			end
		end
		return nil
	end
	return m
end

--------------------------------------------------------------------------------
-- 1. Wide landscape side-rail 3x4 layout (Pixel 8a 1627x771 & 900x420)
--------------------------------------------------------------------------------
test("Side-rail mode partitions Pixel 8a (1627x771) & 900x420 with 3x4 hotkeys and zero overlap", function()
	for _, case in ipairs({
		{ name = "Pixel 8a", safe = { x = 87, y = 8, w = 1627, h = 771 }, dp = 1.4 },
		{ name = "900x420", safe = { x = 0, y = 0, w = 900, h = 420 }, dp = 1.0 },
	}) do
		mock_dp_scale = case.dp
		local L = Mobile.computeLayout(case.safe, { dpad_visible = true, no_minimap = false, hud_layout = "sidebar" })
		assert_true(L.is_sidebar, case.name .. " enables sidebar mode")
		assert_eq(L.layout_mode, "sidebar", case.name .. " layout_mode == sidebar")
		assert_eq(L.left_rail.x, case.safe.x, case.name .. " left_rail starts at safe.x")
		assert_eq(L.map_rect.x, L.left_rail.x + L.left_rail.w, case.name .. " map_rect starts right of left_rail")
		assert_eq(L.right_rail.x, L.map_rect.x + L.map_rect.w, case.name .. " right_rail starts right of map_rect")
		assert_eq(L.left_rail.w + L.map_rect.w + L.right_rail.w, case.safe.w, case.name .. " rails + map_rect == safe.w")

		-- 3x4 12-slot hotbar inside right_rail
		assert_eq(L.hotkeys.cols, 3, case.name .. " 3 columns")
		assert_eq(L.hotkeys.rows, 4, case.name .. " 4 rows (12 slots)")
		assert_inside(L.hotkeys, L.right_rail, case.name .. " hotkeys in right_rail")
		assert_inside(L.tr_rect, L.right_rail, case.name .. " tr_rect in right_rail")
		assert_inside(L.prev_btn, L.right_rail, case.name .. " prev_btn in right_rail")
		assert_inside(L.next_btn, L.right_rail, case.name .. " next_btn in right_rail")
		assert_inside(L.targeting.block_rect, L.right_rail, case.name .. " targeting bar in right_rail")

		-- Zero vertical overlap in right rail: menu/minimap -> targeting bar (shares Bag/Skills row during targeting) -> hotkeys -> pagination
		assert_eq(L.menu_btn.y, L.targeting.block_rect.y, case.name .. " targeting replaces system row")
		if L.minimap_rect then
			assert_no_overlap(L.minimap_rect, L.targeting.block_rect, case.name .. " minimap vs targeting bar")
		end
		assert_eq(L.targeting.block_rect.y, L.bag_btn.y, case.name .. " targeting bar aligns with bag/skills row")
		assert_no_overlap(L.targeting.block_rect, L.hotkeys, case.name .. " targeting bar vs hotkeys")
		assert_no_overlap(L.hotkeys, L.prev_btn, case.name .. " hotkeys vs prev_btn")
		assert_true(L.targeting.cast_btn.y + L.targeting.cast_btn.h <= L.hotkeys.y, case.name .. " targeting bar strictly above hotkeys")

		-- Left rail elements inside left_rail and non-overlapping
		assert_inside(L.tl_rect, L.left_rail, case.name .. " tl_rect in left_rail")
		assert_inside(L.bl_rect, L.left_rail, case.name .. " bl_rect in left_rail")
		assert_inside(L.dpad, L.left_rail, case.name .. " dpad in left_rail")
		assert_no_overlap(L.tl_rect, L.bl_rect, case.name .. " tl_rect vs bl_rect")

		-- Targeting info strip constrained horizontally to map_rect
		assert_inside(L.targeting.info_rect, L.map_rect, case.name .. " targeting info strip inside map_rect")
	end
	mock_dp_scale = 1.0
end)

--------------------------------------------------------------------------------
-- 2. Auto-fallback on narrow / <1.75 aspect screens & explicit floating override
--------------------------------------------------------------------------------
test("Narrow or <1.75 aspect screens auto-fallback to floating; floating setting overrides wide screen", function()
	mock_dp_scale = 1.0
	local L_narrow = Mobile.computeLayout({ x = 0, y = 0, w = 500, h = 400 }, { hud_layout = "sidebar" })
	assert_false(L_narrow.is_sidebar, "500x400 falls back to floating")
	assert_eq(L_narrow.layout_mode, "floating")

	local L_16_10 = Mobile.computeLayout({ x = 0, y = 0, w = 800, h = 480 }, { hud_layout = "sidebar" })
	assert_false(L_16_10.is_sidebar, "800x480 (1.67 < 1.75) falls back to floating")

	local L_float = Mobile.computeLayout({ x = 87, y = 8, w = 1627, h = 771 }, { hud_layout = "floating" })
	assert_false(L_float.is_sidebar, "explicit floating overrides wide screen")
	assert_eq(L_float.hotkeys.rows, 2, "floating keeps 2-row hotbar")
	assert_true(L_float.targeting.cast_btn.y + L_float.targeting.cast_btn.h <= L_float.hotkeys.y, "floating targeting bar sits above hotkeys")
end)

--------------------------------------------------------------------------------
-- 3. playmap bounded to map_rect & side-rail backdrop blocks click fallthrough
--------------------------------------------------------------------------------
test("Sidebar mode bounds playmap to map_rect and blocks empty rail clicks", function()
	mock_dp_scale = 1.0
	mock_safe = { x = 87, y = 8, w = 1627, h = 771 }
	config.settings.mobile_hud_layout = "sidebar"
	local m = make_mock_mouse()
	m:registerZone(0, 0, 1714, 779, function() end, nil, "playmap")
	_G.game = { w = 1714, h = 779, inited = true, mouse = m, player = { hotkey_page = 1, nb_hotkey_pages = 7 } }

	local ui = Mobile.new()
	_G.game.uiset = ui
	ui:activate()
	ui:displayHotkeys(1, ui.layout.hotkeys.x, ui.layout.hotkeys.y)
	ui:syncMobileZones(m, true)

	local pz = m:getZone("playmap")
	local mr = ui.layout.map_rect
	assert_eq(pz.x1, mr.x, "playmap x1 == map_rect.x")
	assert_eq(pz.x2, mr.x + mr.w, "playmap x2 == map_rect right")

	-- Tap in center of map_rect hits playmap
	local hit_map = m:hitTop(mr.x + mr.w * 0.5, mr.y + mr.h * 0.5)
	assert_eq(hit_map and hit_map.name, "playmap", "center tap hits playmap")

	-- Tap in empty mid left_rail hits mobile_left_rail_bg, NOT playmap
	local lr = ui.layout.left_rail
	local hit_left = m:hitTop(lr.x + 10, lr.y + lr.h * 0.45)
	assert_true(hit_left ~= nil and hit_left.name ~= "playmap", "empty left rail tap does not hit playmap")

	-- Tap inside hotkeys hits hotkeys zone (not blocked by right rail backdrop)
	local hk = ui.layout.hotkeys
	local hit_hk = m:hitTop(hk.x + 10, hk.y + 10)
	assert_eq(hit_hk and hit_hk.name, "hotkeys", "hotkeys zone remains clickable in right rail")
end)

--------------------------------------------------------------------------------
-- 4. FBO-safe deferred resizeMapViewport when _in_display == true
--------------------------------------------------------------------------------
test("Viewport resize is deferred during _in_display and flushed safely outside display()", function()
	local resize_log = {}
	local tick_end_q = {}
	local m = make_mock_mouse()
	_G.game = {
		w = 1714, h = 779, inited = true, mouse = m,
		player = { hotkey_page = 1, nb_hotkey_pages = 7 },
		resizeMapViewport = function(_, w, h, x, y)
			resize_log[#resize_log + 1] = { x = x, y = y, w = w, h = h }
		end,
		onTickEnd = function(_, fn) tick_end_q[#tick_end_q + 1] = fn end,
	}

	local ui = Mobile.new()
	_G.game.uiset = ui
	ui:activate()
	assert_eq(#resize_log, 1, "initial activate resizes viewport to map_rect")
	assert_eq(resize_log[1].x, ui.layout.map_rect.x, "initial viewport x == map_rect.x")
	assert_eq(resize_log[1].w, ui.layout.map_rect.w, "initial viewport w == map_rect.w")

	-- Now simulate layout switch to floating DURING display()
	ui._in_display = true
	config.settings.mobile_hud_layout = "floating"
	ui:applyMobileLayout(true)
	assert_eq(#resize_log, 1, "resizeMapViewport MUST NOT run while _in_display == true")
	assert_eq(ui._pending_viewport_resize, true, "_pending_viewport_resize flag set")
	ui._in_display = false

	-- Flush via scheduled onTickEnd callback
	for i = 1, #tick_end_q do tick_end_q[i]() end
	assert_eq(#resize_log, 2, "deferred viewport resize flushed outside display()")
	assert_eq(resize_log[2].x, 0, "floating viewport restored x=0")
	assert_eq(resize_log[2].w, 1714, "floating viewport restored full width")
	config.settings.mobile_hud_layout = "sidebar"
end)

--------------------------------------------------------------------------------
-- 5. Pinned hotkeys in targeting + double-tap same slot cast / other slot cancel
--------------------------------------------------------------------------------
test("Pinned hotkeys stay active in targeting; double-tap casts when valid, rejects invalid, other slot cancels", function()
	local m = make_mock_mouse()
	local triggered = {}
	local targeting_active = false
	local target_valid = true
	_G.game = {
		w = 1714, h = 779, inited = true, mouse = m,
		player = {
			x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7,
			canSee = function() return true end,
		},
		target = {
			target = { x = 12, y = 10 },
			target_type = { type = "bolt", range = 10, supports_mobile_target_confirmation = true },
		},
		targetmode_key = {
			triggerVirtual = function(_, act)
				triggered[#triggered + 1] = act
				if act == "EXIT" or act == "ACCEPT" then targeting_active = false end
			end,
		},
		level = {
			map = {
				w = 50, h = 50,
				seens = function() return true end,
				remembers = function() return true end,
			},
		},
	}

	local ui = Mobile.new()
	ui.isTargeting = function() return targeting_active end
	ui.canConfirmMobileTarget = function() return targeting_active and target_valid end
	ui:activate()
	-- Pressing slot 1 in normal mode enters targeting (mirrors GameTargeting:targetMode calling onTargetModeBegin)
	local sess = 10
	ui.hotkeys_display_icons.onMouse = function()
		targeting_active = true
		sess = sess + 1
		_G.game._target_session_id = sess
		ui:onTargetModeBegin(sess)
	end
	ui:displayHotkeys(1, ui.layout.hotkeys.x, ui.layout.hotkeys.y)
	local hz = m:getZone("hotkeys")
	local hk = ui.layout.hotkeys

	-- 1) Tap slot 1 -> enters targeting and binds _targeting_hotkey_slot = 1
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_true(targeting_active, "slot 1 tap entered targeting")
	assert_eq(ui._targeting_hotkey_slot, 1, "_targeting_hotkey_slot bound to slot 1")

	-- 2) While target is INVALID, double-tapping slot 1 must NOT cast
	target_valid = false
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_eq(#triggered, 0, "invalid target blocks double-tap cast (M1)")
	assert_true(targeting_active, "still in targeting mode after rejected cast")

	-- 3) When target becomes VALID, double-tapping slot 1 triggers ACCEPT
	target_valid = true
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_eq(triggered[1], "ACCEPT", "valid double-tap on same slot triggers ACCEPT")
	assert_false(targeting_active, "targeting exited after cast")

	-- 4) Re-enter targeting on slot 1, then tap DIFFERENT slot 2 -> safely triggers EXIT (no cast)
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_true(targeting_active and ui._targeting_hotkey_slot == 1, "re-entered targeting on slot 1")
	hz.fct("left", hk.x + hk.slot_s + 5, hk.y + 5, 0, 0, hk.slot_s + 5, 5, "button")
	assert_eq(triggered[2], "EXIT", "tapping different slot safely cancels targeting via EXIT")
	assert_false(targeting_active, "targeting cancelled")
	assert_eq(ui._targeting_hotkey_slot, nil, "_targeting_hotkey_slot cleared")
end)

--------------------------------------------------------------------------------
-- 6. M3/M4/M5/N185/N186/N187 & Targeting tap-tile confirm + beam/bolt angle aim
--------------------------------------------------------------------------------
test("M3: Sidebar backdrop draws strictly BEFORE Minimalist rail content (hotkeys/minimap/buffs)", function()
	local order = {}
	local orig_dq = core.display.drawQuad
	local Minimalist = require "mod.class.uiset.Minimalist"
	local orig_disp = Minimalist.display
	core.display.drawQuad = function(x, y, w, h, r, g, b, a)
		if a == 232 then order[#order + 1] = "backdrop" end
	end
	Minimalist.display = function(self)
		order[#order + 1] = "minimalist_hotkeys_minimap_buffs"
	end
	config.settings.mobile_hud_layout = "sidebar"
	local m = make_mock_mouse()
	_G.game = {
		w = 1714, h = 779, inited = true, mouse = m,
		player = { x = 10, y = 10, life = 100, max_life = 100, level = 1, money = 0, name = "Hero", hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = { tile_w = 64, tile_h = 64, zoom = 1 }, entities = {} },
	}
	local UI = require "engine.ui.Base"
	UI.makeFrame = UI.makeFrame or function() return { w = 64, h = 64 } end
	UI.drawFrame = UI.drawFrame or function() end
	UI.drawFontLine = UI.drawFontLine or function(_, _, text) return { w = 40, h = 16, tw = 64, th = 16, t = { toScreenFull = function() end } } end
	local ui = Mobile.new()
	ui:display(1)
	core.display.drawQuad = orig_dq
	Minimalist.display = orig_disp

	local first_bg, first_content
	for i, tag in ipairs(order) do
		if tag == "backdrop" and not first_bg then first_bg = i end
		if tag == "minimalist_hotkeys_minimap_buffs" and not first_content then first_content = i end
	end
	assert_true(first_bg ~= nil and first_content ~= nil, "both backdrop and rail content rendered")
	assert_true(first_bg < first_content, "M3: sidebar backdrop rendered BEFORE Minimalist rail content")
end)

test("M4: Low-height wide screen (640x240) falls back to floating mode instead of overlapping", function()
	config.settings.mobile_hud_layout = "sidebar"
	local L = Mobile.computeLayout({ x = 0, y = 0, w = 640, h = 240 }, { dp = function(v) return v end, hud_scale = 1.0 })
	assert_false(L.is_sidebar, "640x240 insufficient vertical space falls back to floating")
	assert_eq(L.layout_mode, "floating")
end)

test("M5/N185/N186/N187: session/player/page hotkey guards, zone_gen press guard, stale onTickEnd guard, rail priority", function()
	local m = make_mock_mouse()
	local triggered = {}
	local targeting_active = false
	local p1 = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7, hotkey = { [1] = { "talent", "T_FLAME" } }, canSee = function() return true end }
	local p2 = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7, hotkey = { [1] = { "talent", "T_LIGHTNING" } }, canSee = function() return true end }
	local tick_q = {}
	local resize_n = 0
	local g1 = {
		w = 1714, h = 779, inited = true, mouse = m, player = p1, _target_session_id = 1,
		onTickEnd = function(_, fn) tick_q[#tick_q + 1] = fn end,
		resizeMapViewport = function() resize_n = resize_n + 1 end,
		target = { target = { x = 12, y = 10 }, target_type = { type = "bolt", range = 10 } },
		targetmode_key = { triggerVirtual = function(_, act) triggered[#triggered + 1] = act; if act == "EXIT" or act == "ACCEPT" then targeting_active = false end end },
		level = { map = { w = 50, h = 50, seens = function() return true end, remembers = function() return true end } },
	}
	_G.game = g1
	local ui = Mobile.new()
	g1.uiset = ui
	ui.isTargeting = function() return targeting_active end
	ui.canConfirmMobileTarget = function() return targeting_active end
	ui:activate()
	ui.hotkeys_display_icons.onMouse = function()
		targeting_active = true
		g1._target_session_id = g1._target_session_id + 1
		ui:onTargetModeBegin(g1._target_session_id)
	end
	ui:displayHotkeys(1, ui.layout.hotkeys.x, ui.layout.hotkeys.y)
	local hz = m:getZone("hotkeys")
	local hk = ui.layout.hotkeys

	-- M5: back-to-back targeting session change invalidates stale slot
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_true(targeting_active, "session 2 entered")
	g1._target_session_id = 99 -- new session started synchronously
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_eq(triggered[#triggered], "EXIT", "M5: mismatched session cancels instead of confirming stale slot")

	-- M5: player switch invalidates stale slot
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	g1.player = p2
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_eq(triggered[#triggered], "EXIT", "M5: switched player cancels instead of confirming stale slot")

	-- M5: page switch clears targeting hotkey snap
	g1.player = p1
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	ui:nextHotkeyPage(p1)
	assert_eq(ui._targeting_hotkey_snap, nil, "M5: page switch clears _targeting_hotkey_snap")

	-- N185: old zone_gen on_press(false) ignored after resync
	local old_z = m:getZone("mobile_next_page")
	assert_true(old_z ~= nil and old_z.on_press ~= nil, "mobile_next_page has on_press")
	ui:syncMobileZones(m, true)
	local new_z = m:getZone("mobile_next_page")
	new_z.on_press(true)
	assert_eq(ui._btn_held["mobile_next_page"], 1, "new gen press increments held count")
	old_z.on_press(false)
	assert_eq(ui._btn_held["mobile_next_page"], 1, "N185: stale gen release ignored")
	new_z.on_press(false)
	assert_eq(ui._btn_held["mobile_next_page"], nil, "new gen release clears held count")

	-- N186: stale onTickEnd viewport callback ignored if game/uiset swapped
	ui._in_display = true
	ui._last_viewport_w = -1
	ui:resizeIconsHotkeysToolbar(false)
	ui._in_display = false
	local before_n = resize_n
	_G.game = { uiset = {} }
	for _, fn in ipairs(tick_q) do fn() end
	assert_eq(resize_n, before_n, "N186: stale onTickEnd callback does not resize swapped game")
	_G.game = g1

	-- N187: left-rail interactive zone (gamelog) sits above mobile_left_rail_bg
	local log_clicked = 0
	m:registerZone(ui.layout.left_rail.x + 10, ui.layout.left_rail.y + 150, 80, 40, function()
		log_clicked = log_clicked + 1; return true
	end, nil, "gamelog_test", true)
	ui:syncMobileZones(m, true)
	-- Verify mobile_left_rail_bg is registered AFTER gamelog_test
	local idx_log, idx_bg
	for i, z in ipairs(m.areas) do
		if z.name == "gamelog_test" then idx_log = i end
		if z.name == "mobile_left_rail_bg" then idx_bg = i end
	end
	assert_true(idx_log ~= nil and idx_bg ~= nil and idx_log < idx_bg, "N187: gamelog has higher priority than mobile_left_rail_bg")
end)

test("Targeting map 2nd tap on same tile confirms ACCEPT; cycleTarget/drag/new session clears", function()
	local triggered = {}
	local targeting_active = true
	local target_valid = true
	_G.game = {
		w = 1714, h = 779, inited = true, _target_session_id = 5,
		player = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7, canSee = function() return true end },
		target = { target = { x = 14, y = 10 }, target_type = { type = "beam", range = 10 } },
		targetmode_key = { triggerVirtual = function(_, act) triggered[#triggered + 1] = act end },
		level = { map = { w = 50, h = 50, seens = function() return true end, remembers = function() return true end }, entities = {} },
	}
	local ui = Mobile.new()
	ui.isTargeting = function() return targeting_active end
	ui.canConfirmMobileTarget = function() return target_valid end

	-- 1st tap on (14, 10) records tile without casting
	ui:onMobileTargetMapTap(14, 10)
	assert_eq(#triggered, 0, "1st tap on tile does not cast")
	-- Tap different tile (15, 10) updates tile without casting
	ui:onMobileTargetMapTap(15, 10)
	assert_eq(#triggered, 0, "tap on different tile does not cast")
	-- 2nd tap on (15, 10) when invalid -> rejected AND clears stale candidate (N201)
	target_valid = false
	ui:onMobileTargetMapTap(15, 10)
	assert_eq(#triggered, 0, "2nd tap rejected when target invalid")
	assert_eq(ui._targeting_last_tap_tile, nil, "N201: failed 2nd tap clears _targeting_last_tap_tile")
	-- After target becomes valid again, next tap re-arms without casting, then following tap confirms ACCEPT
	target_valid = true
	ui:onMobileTargetMapTap(15, 10)
	assert_eq(#triggered, 0, "N201: tap after invalid 2nd tap re-arms instead of confirming stale candidate")
	ui:onMobileTargetMapTap(15, 10)
	assert_eq(triggered[1], "ACCEPT", "2nd consecutive valid tap on same tile confirms ACCEPT")

	-- cycleTarget clears last tap tile
	ui:onMobileTargetMapTap(14, 10)
	ui:cycleTarget(1)
	assert_eq(ui._targeting_last_tap_tile, nil, "cycleTarget clears _targeting_last_tap_tile")
end)

--------------------------------------------------------------------------------
-- 7. Batch 35/36 review fixes: M6 (real engine.Mouse), M7, M9, N193
--------------------------------------------------------------------------------
test("M6 (real engine.Mouse): sidebar rail blockers demoted behind buffs/party/gamelog/hotkeys while absorbing empty rail", function()
	mock_dp_scale = 1.0
	mock_safe = { x = 87, y = 8, w = 1627, h = 771 }
	config.settings.mobile_hud_layout = "sidebar"
	local orig_set_cur = core.mouse.set_current_handler
	core.mouse.set_current_handler = function() end
	package.loaded["engine.Mouse"] = nil
	local RealMouse = require "engine.Mouse"
	local rm = RealMouse.new()
	local hits = {}
	rm:registerZone(0, 0, 1714, 779, function() hits[#hits + 1] = "playmap"; return true end, nil, "playmap")
	_G.game = { w = 1714, h = 779, inited = true, mouse = rm, player = { hotkey_page = 1, nb_hotkey_pages = 7 } }
	local ui = Mobile.new()
	_G.game.uiset = ui
	ui:activate()
	local L = ui.layout
	-- Register interactive Minimalist rail zones on real engine.Mouse (always prepends at index 1)
	rm:registerZone(L.left_rail.x + 12, L.buffs_rect.y + 4, 32, 32, function() hits[#hits + 1] = "tbuff1"; return true end, nil, "tbuff1", true)
	rm:registerZone(L.left_rail.x + 12, L.left_rail.y + 160, 32, 32, function() hits[#hits + 1] = "party1"; return true end, nil, "party1", true)
	rm:registerZone(L.left_rail.x + 12, L.left_rail.y + 220, 80, 40, function() hits[#hits + 1] = "gamelog"; return true end, nil, "gamelog", true)
	ui:displayHotkeys(1, L.hotkeys.x, L.hotkeys.y)
	-- Now syncMobileZones registers mobile_left_rail_bg & mobile_right_rail_bg_* AFTER Minimalist zones
	ui:syncMobileZones(rm, true)

	rm:receiveMouse("left", L.left_rail.x + 20, L.buffs_rect.y + 10, true)
	assert_eq(hits[#hits], "tbuff1", "M6: click on buff hits tbuff1, not left rail blocker")

	rm:receiveMouse("left", L.left_rail.x + 20, L.left_rail.y + 170, true)
	assert_eq(hits[#hits], "party1", "M6: click on party hits party1, not left rail blocker")

	rm:receiveMouse("left", L.left_rail.x + 20, L.left_rail.y + 230, true)
	assert_eq(hits[#hits], "gamelog", "M6: click on gamelog hits gamelog, not left rail blocker")

	-- Click on empty space inside left rail (below gamelog, above bl_rect) -> absorbed, NOT playmap
	local before = #hits
	rm:receiveMouse("left", L.left_rail.x + 5, L.left_rail.y + 300, true)
	assert_eq(#hits, before, "M6: empty left rail click absorbed without reaching playmap")

	-- Click inside map_rect still hits playmap
	rm:receiveMouse("left", L.map_rect.x + 50, L.map_rect.y + 50, true)
	assert_eq(hits[#hits], "playmap", "M6: center map click hits playmap")

	core.mouse.set_current_handler = orig_set_cur
end)

test("M7: tap A -> directional move to B -> tap A does not ACCEPT; invalid 1st tap not recorded", function()
	local triggered = {}
	local targeting_active = true
	local target_valid = false
	local target_pos = { x = 14, y = 10 }
	local fake_keybind = {
		binds = {},
		addCommands = function() end,
		addBinds = function(self, t) for k, v in pairs(t) do self.binds[k] = v end end,
		triggerVirtual = function(self, act)
			triggered[#triggered + 1] = act
			if self.binds[act] then self.binds[act]() end
		end,
	}
	_G.game = {
		w = 1714, h = 779, inited = true, _target_session_id = 7,
		player = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7, canSee = function() return true end },
		target = {
			target = target_pos,
			target_type = { type = "beam", range = 10 },
			setSpot = function(self, x, y) self.target.x, self.target.y = x, y end,
			setSpotInMotion = function() end,
			freemove = function(self, dir)
				if dir == 6 then self.target.x = self.target.x + 1 end
			end,
			scan = function(self) self.target.x = self.target.x + 1 end,
		},
		targetmode_key = fake_keybind,
		level = {
			map = {
				w = 50, h = 50,
				seens = function() return true end,
				remembers = function() return true end,
				getMouseTile = function(_, mx, my) return mx, my end,
				getTileToScreen = function(_, x, y) return x, y end,
			},
			entities = {},
		},
	}
	local ui = Mobile.new()
	ui.isTargeting = function() return targeting_active end
	ui.canConfirmMobileTarget = function() return target_valid end
	_G.game.uiset = ui
	_G.game.key = fake_keybind

	-- 1) First tap on INVALID tile must NOT record _targeting_last_tap_tile
	target_valid = false
	ui:onMobileTargetMapTap(14, 10, 10, 10)
	assert_eq(ui._targeting_last_tap_tile, nil, "M7: invalid 1st tap does not record confirmation candidate")

	-- 2) Valid 1st tap on A (14, 10) records A
	target_valid = true
	ui:onMobileTargetMapTap(14, 10, 10, 10)
	assert_true(ui._targeting_last_tap_tile ~= nil and ui._targeting_last_tap_tile.x == 14, "M7: valid 1st tap records A")

	-- 3) External move to B (15, 10) (even without calling clearTargetingLastTapTile) -> next tap on A must NOT ACCEPT
	ui:onMobileTargetMapTap(14, 10, 15, 10)
	assert_eq(#triggered, 0, "M7: tap A after reticle moved to B does not trigger ACCEPT")
	assert_true(ui._targeting_last_tap_tile ~= nil and ui._targeting_last_tap_tile.x == 14, "M7: tap A re-primes A as fresh 1st tap")

	-- 4) Real GameTargeting RUN_RIGHT clears _targeting_last_tap_tile
	_G.engine = _G.engine or {}
	_G.engine.KeyBind = { new = function() return fake_keybind end }
	package.loaded["engine.KeyBind"] = _G.engine.KeyBind
	package.loaded["engine.Target"] = {}
	package.loaded["engine.interface.GameTargeting"] = nil
	local GameTargeting = require "engine.interface.GameTargeting"
	_G.game.targetSetupKey = GameTargeting.targetSetupKey
	_G.game.targetMouse = GameTargeting.targetMouse
	_G.game.targetMode = function() targeting_active = false end
	_G.game:targetSetupKey()
	_G.game.key = _G.game.targetmode_key
	ui:onMobileTargetMapTap(14, 10, 10, 10)
	assert_true(ui._targeting_last_tap_tile ~= nil, "M7: A recorded before RUN_RIGHT")
	fake_keybind.binds.RUN_RIGHT()
	assert_eq(ui._targeting_last_tap_tile, nil, "M7: RUN_RIGHT clears _targeting_last_tap_tile")
	-- Tap A again via targetMouse -> does NOT trigger ACCEPT
	_G.game:targetMouse("left", 14, 10, nil, nil, "button")
	assert_eq(#triggered, 0, "M7: tap A after RUN_RIGHT to B does not trigger ACCEPT")
	-- 2nd consecutive tap on A via targetMouse -> confirms ACCEPT
	_G.game:targetMouse("left", 14, 10, nil, nil, "button")
	assert_eq(triggered[1], "ACCEPT", "M7: 2nd consecutive tap on A confirms ACCEPT")
end)

test("M9: synchronous session 1 -> session 2 inside hotkeys_display:onMouse does not inherit session 1 snapshot", function()
	local m = make_mock_mouse()
	local triggered = {}
	local targeting_active = false
	local p1 = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7, hotkey = { [1] = { "talent", "T_CHAIN" } }, canSee = function() return true end }
	_G.game = {
		w = 1714, h = 779, inited = true, mouse = m, player = p1, _target_session_id = 10,
		target = { target = { x = 12, y = 10 }, target_type = { type = "bolt", range = 10 } },
		targetmode_key = { triggerVirtual = function(_, act) triggered[#triggered + 1] = act; if act == "EXIT" or act == "ACCEPT" then targeting_active = false end end },
		level = { map = { w = 50, h = 50, seens = function() return true end, remembers = function() return true end } },
	}
	local ui = Mobile.new()
	_G.game.uiset = ui
	ui.isTargeting = function() return targeting_active end
	ui.canConfirmMobileTarget = function() return targeting_active end
	ui:activate()
	-- Coroutine synchronously enters session 11, ends session 11, and enters session 12
	ui.hotkeys_display_icons.onMouse = function()
		targeting_active = true
		_G.game._target_session_id = 11
		ui:onTargetModeBegin(11)
		ui:onTargetModeEnd()
		_G.game._target_session_id = 12
		ui:onTargetModeBegin(12)
	end
	ui:displayHotkeys(1, ui.layout.hotkeys.x, ui.layout.hotkeys.y)
	local hz = m:getZone("hotkeys")
	local hk = ui.layout.hotkeys

	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_true(targeting_active, "M9: still targeting in session 12")
	assert_eq(ui._targeting_hotkey_snap, nil, "M9: session 2 does NOT inherit session 1 hotkey snapshot")
	assert_eq(ui._targeting_hotkey_slot, nil, "M9: _targeting_hotkey_slot is nil in session 2")
	assert_eq(ui._last_activated_hotkey_slot, nil, "M9: _last_activated_hotkey_slot cleared after onMouse")

	-- Tapping slot 1 in session 2 must safely EXIT, never ACCEPT
	hz.fct("left", hk.x + 5, hk.y + 5, 0, 0, 5, 5, "button")
	assert_eq(triggered[1], "EXIT", "M9: tapping slot 1 in session 2 cancels instead of confirming stale snapshot")
end)

test("N193: setMapZoom and viewport resize clear both _map_tap_preview and _targeting_last_tap_tile", function()
	local m = make_mock_mouse()
	_G.game = {
		w = 1714, h = 779, inited = true, mouse = m,
		player = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = { tile_w = 64, tile_h = 64, zoom = 1.0, setZoomAbsolute = function(self, z) self.zoom = z end } },
		resizeMapViewport = function() end,
	}
	local ui = Mobile.new()
	_G.game.uiset = ui
	ui._map_tap_preview = { x = 5, y = 5 }
	ui._targeting_last_tap_tile = { x = 6, y = 6, session = 1 }
	ui:setMapZoom(1.25, nil, nil, { no_save = true })
	assert_eq(ui._map_tap_preview, nil, "N193: setMapZoom clears _map_tap_preview")
	assert_eq(ui._targeting_last_tap_tile, nil, "N193: setMapZoom clears _targeting_last_tap_tile")

	ui._map_tap_preview = { x = 5, y = 5 }
	ui._targeting_last_tap_tile = { x = 6, y = 6, session = 1 }
	ui._pending_viewport_resize = true
	ui._last_viewport_w = -1
	ui:flushPendingViewportResize()
	assert_eq(ui._map_tap_preview, nil, "N193: viewport resize clears _map_tap_preview")
	assert_eq(ui._targeting_last_tap_tile, nil, "N193: viewport resize clears _targeting_last_tap_tile")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_passed, scenarios_failed, passed, failed))
if failed > 0 then os.exit(1) end
