-- Unit tests for Batch 42:
--   1. MobileHotkeyPicker: wide icon-grid (>= 20 visible), native display_entity:toScreen & fallback,
--      pre-selected current slot first-tap safety, 1st tap preview / 2nd tap instant bind,
--      Bind/Unbind/Close buttons, stale snapshot rejection, hide=true allowed vs passive/hide="always",
--      cross-slot dedup, touchScroll, and 320x240 ultra-narrow zero-overlap layout
--   2. Mobile.computeLayout: sidebar 2x2 enlarged Z/R/Atk/Hide buttons (dpad on & off), sh=400 single-row
--      fallback, floating wide 2x2 & narrow 1x4 fallback with zero overlap
--   3. Minimap tap -> SHOW_MAP, long-press -> toggleMinimap(), collapsed Map button restores minimap;
--      ShowMap mobile bsize downscaling, bottom Close button, confirm/disabled/direct tap modes,
--      and unload() restoring _prev_no_minimap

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

_G.config = { settings = { mobile_ui = true, locale = "zh_hans", tome = {}, cheat = false, mobile_map_tap_mode = "confirm" } }
package.loaded["config"] = _G.config
_G.profile = { auth = nil }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 }, GOLD = { r = 255, g = 215, b = 0 } }
_G.fs = { exists = function() return false end }
_G.rng = { range = function(a) return a end }

local mock_dp_scale = 1.44
local mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
local mock_win_w, mock_win_h = 1707, 771
local haptic_calls = {}

local function make_font(sz)
	local h = sz or 16
	return setmetatable({}, {
		__index = {
			lineSkip = function() return h end,
			size = function(_, s) return #(tostring(s or "")) * 8, h end,
			draw = function(_, s) return { { w = #(tostring(s or "")) * 8, h = h, _tex_w = 64, _tex_h = h, _tex = { toScreenFull = function() end } } } end,
			setStyle = function() end,
		},
	})
end

_G.core = {
	display = {
		size = function() return mock_win_w, mock_win_h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getScale = function() return mock_dp_scale end,
		FBOActive = function() return true end,
		glScissor = function() end,
		newFont = function(_, sz) return make_font(sz) end,
		drawQuad = function() end,
		drawQuadPart = function() end,
	},
	game = { getTime = function() return 1000 end, getFrameTime = function() return 1000 end },
	key = { modState = function() return false end, setTextInput = function() end },
	mouse = { get = function() return 0, 0, 0 end, setTouchMouseEvents = function() return true end },
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
}

local mock_hud_safe = nil
_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return _G.config.settings.locale == "zh_hans" end,
	getHudSafeArea = function() return mock_hud_safe end,
	dp = function(v) return v * mock_dp_scale end,
	bound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	minBound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	haptic = function(kind) haptic_calls[#haptic_calls + 1] = kind end,
}

local MockMouse = make_class{
	init = function(self) self.areas = {} end,
	reset = function(self) self.areas = {} end,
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
package.loaded["engine.Mouse"] = MockMouse
package.loaded["engine.KeyBind"] = make_class{
	init = function(self) self.binds = {} end,
	reset = function(self) self.binds = {} end,
	addBind = function(self, k, fn) self.binds[k] = fn end,
	addBinds = function(self, t) for k, v in pairs(t) do self.binds[k] = v end end,
	addCommands = function() end,
	triggerVirtual = function(self, k) if self.binds[k] then self.binds[k]() end end,
}
package.loaded["engine.KeyCommand"] = make_class{ init = function() end, addBinds = function() end, addCommands = function() end }
package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, TRAP = 3, ACTOR = 4 }
package.loaded["engine.Shader"] = { allow = false, new = function() return nil end }
local mock_touch_synth = true
package.loaded["engine.TouchManager"] = { isSynthesizing = function() return mock_touch_synth end }
package.loaded["engine.Tiles"] = make_class{ init = function() end }
package.loaded["engine.HotkeysIconsDisplay"] = make_class{ init = function() end, enableShadow = function() end, resize = function() end }

package.loaded["engine.ui.Base"] = make_class{
	ui = "metal",
	init = function(self, t)
		self.font = make_font(16)
		self.mouse = MockMouse.new()
		self.key = require("engine.KeyBind").new()
		if self.generate then self:generate() end
	end,
	getUITexture = function() return { w = 8, h = 8, t = { toScreenFull = function() end } } end,
	makeFrame = function() return { b2 = { h = 8 }, b4 = { w = 8 }, b6 = { w = 8 }, b8 = { h = 8 } } end,
	drawFrame = function() end,
}
-- Load REAL engine.ui.Focusable (B1: must NOT stub Focusable.init!)
package.loaded["engine.ui.Focusable"] = nil
local RealFocusable = require "engine.ui.Focusable"
assert_eq(RealFocusable.init, nil, "B1 sanity: real engine.ui.Focusable has no .init method")

package.loaded["engine.ui.Slider"] = make_class{
	init = function(self, t)
		self.w = 16
		self.h = (t and t.size) or 100
		self.pos = 0
		self.max = (t and t.max) or 0
	end,
	display = function() end,
}
package.loaded["engine.ui.Separator"] = make_class{
	init = function(self, t)
		self.w = (t and t.dir == "vertical") and 8 or (t and t.size or 100)
		self.h = (t and t.dir == "vertical") and (t and t.size or 100) or 8
	end,
}
-- N236: Simulate real engine.ui.Button (+16px chrome border/padding on top of inner width)
package.loaded["engine.ui.Button"] = make_class{
	init = function(self, t)
		self.text = t.text or ""
		self.fct = t.fct
		local natural_w = math.max(40, #self.text * 8)
		self.w = (t.width or natural_w) + 16
		self.h = math.max(28, 34)
	end,
}
package.loaded["engine.ui.Textzone"] = make_class{
	init = function(self, t)
		self.w = t.width or 200
		self.h = t.height or 24
		self.text = t.text or ""
		self.scrollbar = t.scrollbar and { w = 16, pos = 0, max = 100 } or nil
	end,
	generate = function() end,
	switchItem = function(self, _, text) self.text = text end,
}
package.loaded["engine.ui.GenericContainer"] = make_class{
	init = function(self, t)
		self.w = t.width or 200
		self.h = t.height or 200
		self.mouse = MockMouse.new()
	end,
}

local list_popup_calls = 0
-- N240: Include real non-zero ix=16, iy=32 frame offsets like engine.ui.Dialog
local StubDialog = make_class{
	init = function(self, title, w, h)
		self.title = title
		self.w = w or 400
		self.h = h or 300
		self.ix = 16
		self.iy = 32
		self.iw = math.max(60, self.w - 32)
		self.ih = math.max(60, self.h - 48)
		self.uis = {}
		self.key = require("engine.KeyBind").new()
		self.mouse = MockMouse.new()
	end,
	loadUI = function(self, uis)
		self.uis = uis
		for _, u in ipairs(uis) do
			if u.right ~= nil then
				u.x = self.ix + self.iw - (u.ui.w or 0) - u.right
			else
				u.x = self.ix + (u.left or 0)
			end
			u.y = self.iy + (u.top or 0)
		end
	end,
	setupUI = function(self, rw, rh)
		if rw or rh then
			local max_x, max_y = 0, 0
			for _, u in ipairs(self.uis) do
				local r = (u.x - self.ix) + (u.ui.w or 0)
				local b = (u.y - self.iy) + (u.ui.h or 0)
				if r > max_x then max_x = r end
				if b > max_y then max_y = b end
			end
			if rw then self.iw = max_x; self.w = max_x + 32 end
			if rh then self.ih = max_y; self.h = max_y + 48 end
		end
	end,
	reclampToSafeArea = function(self)
		local _, _, sw, sh = core.display.getSafeArea()
		if self.w > sw - 20 then self.w = math.max(120, sw - 20); self.iw = self.w - 32 end
		if self.h > sh - 20 then self.h = math.max(120, sh - 20); self.ih = self.h - 48 end
	end,
	setFocus = function() end,
	simplePopup = function() end,
	listPopup = function(_, title, desc, list, pw, ph, fct)
		list_popup_calls = list_popup_calls + 1
		return { title = title, list = list, fct = fct }
	end,
}
package.loaded["engine.ui.Dialog"] = StubDialog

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
		self.mouse = MockMouse.new()
	end,
	setupDisplayMode = function() end,
	resizeIconsHotkeysToolbar = function() end,
	resetPlaces = function() end,
	displayBuffs = function() end,
	displayParty = function() end,
	display = function() end,
	checkGameOption = function() end,
}

-- =========================================================================
-- Scenario 1: MobileHotkeyPicker icon-grid, two-tap bind, safety, narrow 320x240
-- =========================================================================
run_scenario("1. MobileHotkeyPicker icon-grid, two-tap instant bind, safety checks, and 320x240 layout", function()
	package.loaded["mod.dialogs.MobileHotkeyPicker"] = nil
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	local registered = {}
	local unregistered = {}
	local toscreen_calls = 0

	local talents = {}
	local player_talents = {}
	for i = 1, 72 do
		local tid = ("T_SKILL_%02d"):format(i)
		player_talents[tid] = 1
		talents[tid] = {
			id = tid,
			name = ("技能%02d"):format(i),
			mode = (i % 3 == 0) and "sustained" or "activated",
			hide = (i == 5) and true or false, -- Chant-like hide=true allowed!
			display_entity = (i ~= 2) and {
				toScreen = function() toscreen_calls = toscreen_calls + 1 end,
			} or nil, -- item 2 has no display_entity -> tests fallback!
		}
	end
	-- Passive & hide="always" must be excluded
	player_talents.T_PASSIVE = 1
	talents.T_PASSIVE = { id = "T_PASSIVE", name = "被动", mode = "passive", hide = false }
	player_talents.T_INTERNAL = 1
	talents.T_INTERNAL = { id = "T_INTERNAL", name = "内部", mode = "activated", hide = "always" }

	local player = {
		nb_hotkey_pages = 2,
		hotkey = {
			[1] = { "talent", "T_SKILL_01" },
			[15] = { "talent", "T_SKILL_05" }, -- bound on page 2 slot 3
		},
		talents = player_talents,
		knowTalent = function(self, tid) return (self.talents[tid] or 0) > 0 end,
		getTalentFromId = function(_, tid) return talents[tid] end,
		getTalentFullDescription = function(_, t) return "详细描述：" .. t.name end,
	}

	mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
	mock_dp_scale = 1.44
	_G.game = {
		w = 1707, h = 771,
		player = player,
		registerDialog = function(_, d) registered[#registered + 1] = d end,
		unregisterDialog = function(_, d) unregistered[#unregistered + 1] = d end,
	}

	local ui = Mobile.new()
	local d = ui:openHotkeySlotMenu(1, player)
	assert_true(d ~= nil, "openHotkeySlotMenu opened MobileHotkeyPicker")
	assert_eq(#registered, 1, "MobileHotkeyPicker registered via game:registerDialog")
	assert_eq(#d.items, 72, "all 72 bindable talents included (incl. hide=true, excl. passive & hide=='always')")
	assert_eq(d.items[1].tid, "T_SKILL_01", "currently bound talent sorted first & pre-selected")
	assert_eq(d.selected_idx, 1, "pre-selected index is 1")
	assert_ge(d.c_grid:getVisibleCapacity(), 20, "wide screen shows >= 20 icons simultaneously (got " .. d.c_grid:getVisibleCapacity() .. ")")
	assert_true(d.c_grid.scrollbar.max > 0, "72 talents naturally overflow grid -> scrollbar.max > 0 (" .. d.c_grid.scrollbar.max .. ")")
	assert_true(d.c_desc ~= nil, "wide screen shows right detail panel")
	assert_true(d.b_bind ~= nil and d.b_unbind ~= nil and d.b_close ~= nil, "Bind, Unbind, Close buttons present")

	-- Render grid: native toScreen called AND fallback item without display_entity renders without error
	d.c_grid:display(0, 0, 1, 0, 0)
	assert_true(toscreen_calls > 0, "native display_entity:toScreen called (" .. toscreen_calls .. ")")

	-- Pre-selected item: FIRST tap must NOT auto-bind or close!
	local z = d.c_grid.mouse.areas[1]
	z.fct("left", 10, 10, 0, 0, 10, 10, "button")
	assert_eq(#unregistered, 0, "first tap on pre-selected current icon does NOT auto-close")
	assert_eq(d.user_tapped_idx, 1, "first tap records user_tapped_idx")

	-- N231: clicking inter-cell gap clears user_tapped_idx
	local step = d.c_grid.tile + d.c_grid.gap
	local gap_x = d.c_grid.tile + 1
	z.fct("left", gap_x, 10, 0, 0, gap_x, 10, "button")
	assert_eq(d.user_tapped_idx, nil, "N231: clicking gap clears user_tapped_idx")

	-- N231: real touchScroll clears user_tapped_idx
	z.fct("left", 10, 10, 0, 0, 10, 10, "button")
	assert_eq(d.user_tapped_idx, 1, "tap sets user_tapped_idx before scroll")
	d.c_grid:touchScroll(-40)
	assert_true(d.c_grid.scrollbar.pos > 0, "TalentIconGrid:touchScroll advances real scrollbar")
	assert_eq(d.user_tapped_idx, nil, "N231: non-zero touchScroll clears user_tapped_idx")
	d.c_grid:touchScroll(40)

	-- Tap T_SKILL_05 (hide=true and bound on slot 15) -> selects & updates detail
	local idx5 = nil
	for i = 1, #d.items do
		if d.items[i].tid == "T_SKILL_05" then idx5 = i; break end
	end
	assert_true(idx5 ~= nil, "T_SKILL_05 present in sorted items")
	local col5 = (idx5 - 1) % d.c_grid.cols
	local row5 = math.floor((idx5 - 1) / d.c_grid.cols)
	local x5 = col5 * step + 10
	local y5 = row5 * step + 10
	z.fct("left", x5, y5, 0, 0, x5, y5, "button")
	assert_eq(d.selected_idx, idx5, "first tap on T_SKILL_05 icon selects it")
	assert_eq(#unregistered, 0, "first tap on new icon does NOT close")
	assert_true(d.c_desc.text:find("详细描述：技能05", 1, true) ~= nil, "detail panel updated for selected talent")

	-- Second tap on same T_SKILL_05 icon -> binds immediately, deduplicates slot 15, and closes!
	z.fct("left", x5, y5, 0, 0, x5, y5, "button")
	assert_eq(#unregistered, 1, "second tap on same icon commits & closes dialog")
	assert_eq(player.hotkey[1] and player.hotkey[1][2], "T_SKILL_05", "hide=true talent bound to slot 1")
	assert_eq(player.hotkey[15], nil, "cross-page duplicate at slot 15 cleared")

	-- B1: Picker.new throwing an error safely falls back to Dialog:listPopup without registering broken dialog
	local orig_picker = package.loaded["mod.dialogs.MobileHotkeyPicker"]
	package.loaded["mod.dialogs.MobileHotkeyPicker"] = { new = function() error("simulated picker boom") end }
	local pre_reg = #registered
	list_popup_calls = 0
	local dfb = ui:openHotkeySlotMenu(1, player)
	assert_eq(list_popup_calls, 1, "B1: Picker.new error safely falls back to Dialog:listPopup")
	assert_eq(#registered, pre_reg, "B1: failed Picker.new does not register half-built dialog")
	assert_true(dfb ~= nil, "B1: fallback listPopup returned")
	package.loaded["mod.dialogs.MobileHotkeyPicker"] = orig_picker

	-- Unbind button works cleanly
	unregistered = {}
	local d2 = ui:openHotkeySlotMenu(1, player)
	d2.b_unbind.fct()
	assert_eq(player.hotkey[1], nil, "Unbind button clears slot 1")
	assert_eq(#unregistered, 1, "Unbind closes dialog")

	-- Stale snapshot safety: mutate slot while picker open -> commitBind rejected!
	player.hotkey[1] = { "talent", "T_SKILL_01" }
	local d3 = ui:openHotkeySlotMenu(1, player)
	player.hotkey[1] = { "talent", "T_SKILL_03" } -- mutated externally
	d3:selectIndex(2)
	d3:commitBind()
	assert_eq(player.hotkey[1][2], "T_SKILL_03", "stale snapshot rejects bind commit")

	-- Ultra-narrow 320x240 (dp=1.0, iw=240): M23 real +16px Button chrome, 3 buttons strictly in [0, iw] x [0, ih], disjoint from each other & grid
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }
	mock_hud_safe = { x = 0, y = 0, w = 320, h = 240 }
	mock_dp_scale = 1.0
	_G.game.w, _G.game.h = 320, 240
	local dn = ui:openHotkeySlotMenu(1, player)
	assert_eq(dn.c_desc, nil, "320x240 hides right detail pane")
	assert_true(dn.c_narrow_hdr ~= nil, "320x240 shows top 1-line summary")
	local function assertPickerInBounds(dlg, tag)
		local fbtns = {}
		local grid_u = nil
		for _, u in ipairs(dlg.uis) do
			if u.ui == dlg.b_bind or u.ui == dlg.b_unbind or u.ui == dlg.b_close then
				fbtns[#fbtns + 1] = u
			elseif u.ui == dlg.c_grid then
				grid_u = u
			end
		end
		assert_eq(#fbtns, 3, tag .. ": all 3 footer buttons present")
		local ix, iy = dlg.ix or 0, dlg.iy or 0
		local gx = grid_u.x - ix
		local gy = grid_u.y - iy
		assert_ge(gx, 0, tag .. ": grid lx >= 0")
		assert_ge(gy, 0, tag .. ": grid ly >= 0")
		assert_le(gx + grid_u.ui.w, dlg.iw, tag .. ": grid right <= iw")
		for i = 1, #fbtns do
			local a = fbtns[i]
			local ax, ay = a.x - ix, a.y - iy
			assert_ge(ax, 0, tag .. ": btn lx >= 0")
			assert_ge(ay, 0, tag .. ": btn ly >= 0")
			assert_le(ax + a.ui.w, dlg.iw, tag .. ": btn right <= iw (" .. (ax + a.ui.w) .. " <= " .. dlg.iw .. ")")
			assert_le(ay + a.ui.h, dlg.ih, tag .. ": btn bottom <= ih (" .. (ay + a.ui.h) .. " <= " .. dlg.ih .. ")")
			assert_ge(ay, gy + grid_u.ui.h, tag .. ": footer strictly below grid (" .. ay .. " >= " .. (gy + grid_u.ui.h) .. ")")
			for j = i + 1, #fbtns do
				local b = fbtns[j]
				local bx, by = b.x - ix, b.y - iy
				local sep = (ax + a.ui.w <= bx) or (bx + b.ui.w <= ax) or (ay + a.ui.h <= by) or (by + b.ui.h <= ay)
				assert_true(sep, tag .. ": footer buttons pairwise disjoint")
			end
		end
	end
	assertPickerInBounds(dn, "M23 320x240")

	-- N237/N240: Calling reclampToSafeArea() with unchanged safe area & non-zero ix/iy triggers ZERO redundant rebuilds
	local rebuild_count = 0
	local orig_build = dn._buildLayout
	dn._buildLayout = function(self) rebuild_count = rebuild_count + 1; return orig_build(self) end
	dn:reclampToSafeArea()
	assert_eq(rebuild_count, 0, "N237: unchanged reclampToSafeArea with non-zero ix/iy causes zero redundant rebuilds")

	-- M21/N236: util.getHudSafeArea table differs from core safe area & dynamic shrink triggers reclampToSafeArea()
	mock_safe = { x = 0, y = 0, w = 280, h = 200 }
	mock_hud_safe = { x = 10, y = 10, w = 260, h = 180 }
	dn:reclampToSafeArea()
	assert_eq(rebuild_count, 1, "M21: safe-area change triggers exactly 1 rebuild")
	assertPickerInBounds(dn, "M21 reclamp 260x180")

	-- M23 residual / N238 / N240: Ultra-short ih=96 & ultra-narrow iw=140 wraps footer to 2 rows and keeps grid strictly above footer
	dn.iw = 140
	dn.ih = 96
	dn:reclampToSafeArea()
	assertPickerInBounds(dn, "M23/N238 ultra-compact 140x96")
	local y_set = {}
	for _, u in ipairs(dn.uis) do
		if u.ui == dn.b_bind or u.ui == dn.b_unbind or u.ui == dn.b_close then
			y_set[u.y] = true
		end
	end
	local row_cnt = 0
	for _ in pairs(y_set) do row_cnt = row_cnt + 1 end
	assert_eq(row_cnt, 2, "N238: iw=140 wraps 3 buttons to 2 readable footer rows")
	mock_hud_safe = nil
end)

-- =========================================================================
-- Scenario 2: Enlarged Z/R/Atk buttons in sidebar & floating + narrow fallback
-- =========================================================================
run_scenario("2. Mobile.computeLayout enlarged Z/R/Atk buttons (sidebar, floating, narrow fallback)", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	local function overlap(a, b)
		if not (a and b) then return false end
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end

	-- 2a. Sidebar (1627x771, dp=1.44, dpad_visible=true) -> Z/R and Atk on right, no dpad_toggle
	mock_dp_scale = 1.44
	local safe = { x = 80, y = 0, w = 1627, h = 771 }
	local L = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
	assert_true(L.is_sidebar, "sidebar active")
	assert_eq(L.dpad_toggle, nil, "Batch 77: sidebar dpad_toggle removed from permanent HUD")
	assert_ge(L.z_btn.w, util.dp(50), "wide Z")
	assert_ge(L.z_btn.h, util.dp(48), "tall Z")
	assert_eq(L.z_btn.y, L.r_btn.y, "z_btn and r_btn share top row")
	assert_eq(L.autofight_btn.y, L.z_btn.y, "one quick row")
	assert_ge(L.autofight_btn.x - L.r_btn.x - L.r_btn.w, util.dp(10), "attack separation")
	assert_eq(L.dpad.y + L.dpad.h, L.bl_rect.y + L.bl_rect.h, "dpad/joystick sits anchored at bottom of bl_rect")
	assert_eq(L.bl_rect.y, L.dpad.y, "bl_rect starts at dpad")

	local sb_rects = { L.dpad, L.z_btn, L.r_btn, L.autofight_btn, L.places.gamelog, L.buffs_rect, L.map_rect }
	for i = 1, #sb_rects do
		for j = i + 1, #sb_rects do
			if sb_rects[i] and sb_rects[j] and sb_rects[i].w > 0 and sb_rects[i].h > 0 and sb_rects[j].w > 0 and sb_rects[j].h > 0 then
				assert_false(overlap(sb_rects[i], sb_rects[j]), "sidebar zero overlap between rect " .. i .. " and " .. j)
			end
		end
	end

	-- 2b. Sidebar dpad_visible=false -> Wait in left rail
	local L_off = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = false, hud_scale = 1.0 })
	assert_eq(L_off.dpad_toggle, nil, "Batch 77: collapsed sidebar omits dpad_toggle")
	assert_eq(L_off.z_btn.y, L_off.r_btn.y, "collapsed dpad: Z/R on bottom row")
	assert_eq(L_off.autofight_btn.y, L_off.wait_btn.y, "collapsed dpad: Wait/Atk on bottom row")
	local off_btns = { L_off.z_btn, L_off.r_btn, L_off.autofight_btn, L_off.wait_btn }
	for i = 1, #off_btns do
		for j = i + 1, #off_btns do
			assert_false(overlap(off_btns[i], off_btns[j]), "collapsed sidebar zero overlap")
		end
	end

	-- 2c. Ultra-short sidebar (sh=400) falls back to single row on right
	mock_dp_scale = 1.0
	local L_short = Mobile.computeLayout({ x = 0, y = 0, w = 1000, h = 400 }, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
	assert_eq(L_short.z_btn.y, L_short.autofight_btn.y, "sh=400 falls back to single row")
	assert_ge(L_short.z_btn.x, L_short.right_rail.x, "short viewport keeps actions on right")
	assert_false(overlap(L_short.tl_rect, L_short.bl_rect), "sh=400 bl_rect does not overlap tl_rect")

	-- 2d. Floating wide (1280x720) uses Batch 77 Plan A single vertical column [Z, R] + gap + [Atk]; narrow (360x240) zero bl/br overlap
	mock_dp_scale = 1.25
	local L_fw = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "floating", dpad_visible = true, hud_scale = 1.0 })
	assert_eq(L_fw.dpad_toggle, nil, "Batch 77: floating wide omits dpad_toggle")
	assert_eq(L_fw.z_btn.x, L_fw.r_btn.x, "floating Plan A: Z and R share single column x")
	assert_eq(L_fw.r_btn.x, L_fw.autofight_btn.x, "floating Plan A: Atk aligns in same single column")
	assert_true(L_fw.autofight_btn.y > L_fw.r_btn.y + L_fw.r_btn.h, "floating Plan A: combat separation gap above Atk")
	assert_false(overlap(L_fw.bl_rect, L_fw.br_rect), "floating wide bl/br disjoint")

	mock_dp_scale = 1.0
	local L_fn = Mobile.computeLayout({ x = 0, y = 0, w = 360, h = 240 }, { hud_layout = "floating", dpad_visible = true, hud_scale = 1.0 })
	assert_false(overlap(L_fn.bl_rect, L_fn.br_rect), "floating narrow 360x240 bl/br disjoint")
end)

-- =========================================================================
-- Scenario 3: Minimap tap -> SHOW_MAP, long-press -> toggleMinimap(), ShowMap mobile UX
-- =========================================================================
run_scenario("3. Minimap tap -> SHOW_MAP, long-press -> toggleMinimap, and ShowMap mobile UX", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	package.loaded["mod.dialogs.ShowMap"] = nil
	local Mobile = require "mod.class.uiset.Mobile"
	local ShowMap = require "mod.dialogs.ShowMap"

	mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
	mock_dp_scale = 1.44
	haptic_calls = {}

	local fired = {}
	local opened_dialogs = {}
	local ui = Mobile.new()
	ui.no_minimap = false
	ui.setupMinimap = function() end
	local grid_size_set = nil
	local view_centered = nil
	local tooltip_calls = 0
	_G.game = {
		w = 1707, h = 771,
		old_zone_name = "巨魔沼泽",
		minimap_scroll_x = 0,
		minimap_scroll_y = 0,
		player = { x = 10, y = 10, dead = false, mouseMove = function(self, x, y) self._moved = { x = x, y = y } end },
		level = {
			map = {
				w = 160, h = 100,
				_map = { setupMiniMapGridSize = function(_, sz) grid_size_set = sz end },
				moveViewSurround = function(_, x, y) view_centered = { x = x, y = y } end,
				minimapDisplay = function() end,
			},
		},
		uiset = ui,
		mouse = ui.mouse,
		dialogs = {},
		key = { triggerVirtual = function(_, act) fired[#fired + 1] = act end },
		tooltip = { getTooltipAtMap = function() tooltip_calls = tooltip_calls + 1; return nil end, erase = function() end },
		registerDialog = function(self, d)
			opened_dialogs[#opened_dialogs + 1] = d
			self.dialogs[#self.dialogs + 1] = d
		end,
		unregisterDialog = function(self, d)
			d._closed = true
			for i = #self.dialogs, 1, -1 do
				if self.dialogs[i] == d then table.remove(self.dialogs, i) end
			end
			if d.unload then d:unload() end
		end,
	}
	ui:applyMobileLayout(true)
	ui:syncMobileZones(ui.mouse, true)

	-- M20/N234: Tap minimap opens ShowMap directly (NOT SHOW_MAP 3-state cycle); duplicate openFullMap is a no-op; close restores no_minimap
	local mz = ui.mouse:getZone("mobile_minimap")
	assert_true(mz ~= nil, "mobile_minimap registered")
	for cycle = 1, 2 do
		mz.fct("left", mz.x1 + 10, mz.y1 + 10, 0, 0, 10, 10, "button")
		assert_eq(#fired, 0, "M20 cycle " .. cycle .. ": minimap tap bypasses SHOW_MAP 3-state cycle")
		assert_eq(#opened_dialogs, cycle, "M20 cycle " .. cycle .. ": ShowMap opened directly")
		assert_eq(opened_dialogs[#opened_dialogs].__CLASSNAME, ShowMap._NAME, "N234: ShowMap instance has __CLASSNAME == ShowMap._NAME")
		-- Calling openFullMap() while ShowMap is already open must NOT register a duplicate
		ui:openFullMap()
		assert_eq(#opened_dialogs, cycle, "N234: duplicate openFullMap does not open second ShowMap")
		assert_true(ui.no_minimap, "M20 cycle " .. cycle .. ": HUD minimap hidden while ShowMap open")
		_G.game:unregisterDialog(opened_dialogs[#opened_dialogs])
		assert_eq(ui.no_minimap, false, "M20 cycle " .. cycle .. ": closing ShowMap restores HUD minimap")
	end

	-- Long-press minimap -> collapses minimap + haptic(0)
	assert_true(type(mz.on_long_press) == "function", "mobile_minimap has on_long_press")
	mz.on_long_press()
	assert_true(ui.no_minimap, "long-pressing minimap toggles no_minimap = true")
	assert_eq(haptic_calls[#haptic_calls], 0, "long-press triggers haptic(0)")

	-- Collapsed [Map] button tap opens full map
	local map_btn_z = ui.mouse:getZone("mobile_map")
	assert_true(map_btn_z ~= nil, "mobile_map button registered when collapsed")
	map_btn_z.fct("left", map_btn_z.x1 + 5, map_btn_z.y1 + 5, 0, 0, 5, 5, "button")
	assert_eq(#opened_dialogs, 3, "collapsed tap opens full map")
	_G.game:unregisterDialog(opened_dialogs[3])
	assert_true(ui.no_minimap, "closing leaves persistent map off")
	map_btn_z = ui.mouse:getZone("mobile_map")
	map_btn_z.on_long_press()
	map_btn_z.fct("left", 0, 0, 0, 0, 0, 0, "button")
	assert_eq(#opened_dialogs, 3, "release swallowed")
	assert_false(ui.no_minimap, "long press expands minimap")

	-- ShowMap mobile: tile-aligned mw/mh (M22), bounds guard, unknown mode -> confirm, direct & physical mouse (N232)
	_G.config.settings.mobile_map_tap_mode = "bogus_unknown_mode"
	mock_touch_synth = true
	local sm = ShowMap.new()
	assert_true(sm.bsize < 10 and sm.bsize >= 3, "ShowMap mobile scales bsize down for 160x100 map (got " .. sm.bsize .. ")")
	assert_eq(sm._mobile_mw % sm.bsize, 0, "M22: mw aligned to exact bsize multiple")
	assert_eq(sm._mobile_mh % sm.bsize, 0, "M22: mh aligned to exact bsize multiple")
	assert_eq(grid_size_set, sm.bsize, "setupMiniMapGridSize synced with scaled bsize")
	assert_true(sm.b_mobile_close ~= nil, "ShowMap mobile has bottom Close button")

	-- M22: out-of-bounds trailing/outside click rejected BEFORE tooltip, preview, or mouseMove
	local mc_z = sm.uis[1].ui.mouse.areas[1]
	_G.game.player._moved = nil
	tooltip_calls = 0
	mc_z.fct("left", sm._mobile_mw + 5, 10, nil, nil, sm._mobile_mw + 5, 10, "button")
	assert_eq(tooltip_calls, 0, "M22: out-of-bounds click skips tooltip")
	assert_eq(sm._mobile_preview, nil, "M22: out-of-bounds click sets no preview")
	assert_eq(_G.game.player._moved, nil, "M22: out-of-bounds click does not move")

	-- N232: unknown mobile_map_tap_mode falls back to confirm (1st tap previews, 2nd tap moves & closes)
	local px = 20 * sm.bsize + 1
	local py = 15 * sm.bsize + 1
	mc_z.fct("left", px, py, nil, nil, px, py, "button")
	assert_eq(_G.game.player._moved, nil, "N232: unknown mode falls back to confirm (1st tap no move)")
	assert_true(sm._mobile_preview and sm._mobile_preview.x == 20 and sm._mobile_preview.y == 15, "ShowMap confirm 1st tap sets preview")
	assert_true(view_centered and view_centered.x == 20 and view_centered.y == 15, "ShowMap confirm 1st tap centers view")
	mc_z.fct("left", px, py, nil, nil, px, py, "button")
	assert_true(_G.game.player._moved and _G.game.player._moved.x == 20 and _G.game.player._moved.y == 15, "ShowMap confirm 2nd tap moves player")
	assert_true(sm._closed, "ShowMap confirm 2nd tap closes ShowMap")

	-- N232: direct mode moves on 1st touch tap
	_G.config.settings.mobile_map_tap_mode = "direct"
	local sm_dir = ShowMap.new()
	_G.game.player._moved = nil
	sm_dir.uis[1].ui.mouse.areas[1].fct("left", px, py, nil, nil, px, py, "button")
	assert_true(_G.game.player._moved and _G.game.player._moved.x == 20 and _G.game.player._moved.y == 15, "N232: direct mode moves on 1st tap")
	assert_true(sm_dir._closed, "N232: direct mode closes ShowMap")

	-- N232: physical mouse (isSynthesizing() == false) moves directly even when mobile_map_tap_mode == "confirm"
	_G.config.settings.mobile_map_tap_mode = "confirm"
	mock_touch_synth = false
	local sm_phys = ShowMap.new()
	_G.game.player._moved = nil
	sm_phys.uis[1].ui.mouse.areas[1].fct("left", px, py, nil, nil, px, py, "button")
	assert_true(_G.game.player._moved and _G.game.player._moved.x == 20 and _G.game.player._moved.y == 15, "N232: physical mouse moves directly in confirm mode")
	mock_touch_synth = true

	-- disabled mode: never moves on touch tap
	_G.config.settings.mobile_map_tap_mode = "disabled"
	local sm_dis = ShowMap.new()
	_G.game.player._moved = nil
	sm_dis.uis[1].ui.mouse.areas[1].fct("left", px, py, nil, nil, px, py, "button")
	assert_eq(_G.game.player._moved, nil, "ShowMap disabled mode never moves")
	-- M21/N236/N239: ShowMap reclampToSafeArea shrinks cleanly on smaller HUD safe area AND grows back when HUD safe area re-expands
	mock_safe = { x = 0, y = 0, w = 1627, h = 771 }
	mock_hud_safe = { x = 20, y = 20, w = 420, h = 280 }
	sm_dis:reclampToSafeArea()
	local shrunk_w = sm_dis._mobile_mw
	assert_le(sm_dis._mobile_mw, sm_dis.iw, "N236: ShowMap reclamp mw <= iw")
	assert_le(sm_dis._mobile_mh + 6 + sm_dis.b_mobile_close.h, sm_dis.ih, "N236: ShowMap reclamp map + Close <= ih")

	mock_hud_safe = { x = 80, y = 0, w = 1627, h = 771 }
	sm_dis:reclampToSafeArea()
	assert_true(sm_dis._mobile_mw > shrunk_w, "N239: ShowMap grows back when HUD safe area re-expands (" .. sm_dis._mobile_mw .. " > " .. shrunk_w .. ")")
	mock_hud_safe = nil
	sm_dis:unload()

	-- unload() preserves _prev_no_minimap == true
	ui.no_minimap = true
	local sm2 = ShowMap.new()
	sm2:unload()
	assert_eq(ui.no_minimap, true, "ShowMap unload preserves _prev_no_minimap == true")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
