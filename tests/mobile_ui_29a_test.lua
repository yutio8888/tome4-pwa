-- Pure LuaJIT unit tests for Batch 29a (N94 decimal Numberbox, simpleLongPopup/ShowText clamp,
-- mod.class.uiset.Mobile layout, 3x3 D-pad, context pills, 2x6/2x5 hotbar pagination, TouchManager capture)
-- Run with: /usr/bin/luajit tests/mobile_ui_29a_test.lua

package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
-- Map mod.* to game/modules/tome/*
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f, err = loadfile(path)
		if f then return f end
		return "\n\tno file '" .. path .. "'"
	end
end)

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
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

local function assert_inside(rect, safe, label)
	assert_true(rect.x >= safe.x, label .. ".x (" .. rect.x .. ") < safe.x (" .. safe.x .. ")")
	assert_true(rect.y >= safe.y, label .. ".y (" .. rect.y .. ") < safe.y (" .. safe.y .. ")")
	assert_true(rect.x + rect.w <= safe.x + safe.w, label .. " right (" .. (rect.x + rect.w) .. ") > safe right (" .. (safe.x + safe.w) .. ")")
	assert_true(rect.y + rect.h <= safe.y + safe.h, label .. " bottom (" .. (rect.y + rect.h) .. ") > safe bottom (" .. (safe.y + safe.h) .. ")")
end

local function assert_no_overlap(a, b, label)
	local sep = (a.x + a.w <= b.x) or (b.x + b.w <= a.x) or (a.y + a.h <= b.y) or (b.y + b.h <= a.y)
	assert_true(sep, string.format("%s overlap: (%d,%d,%d,%d) vs (%d,%d,%d,%d)", label, a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h))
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

-- Minimal globals & mocks
_G._t = function(s) return s end
_G.rng = {}
_G.util = {}
_G.engine = {}
_G.fs = { exists = function() return false end }

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
	dummy_lpeg_mt[op] = dummy_pat
end
package.loaded["lpeg"] = setmetatable({}, { __index = function() return dummy_pat end })
package.loaded["engine.Particles"] = { new = function() return {} end }

local mock_mobile = true
local mock_scale = 2.625
local mock_zoom = 1.40
local mock_safe = { x = 87, y = 90, w = 1572, h = 621, l = 87, t = 90, r = 55, b = 60 }
local mock_win_w, mock_win_h = 1714, 771
local mock_raw_w, mock_raw_h = 2400, 1080
local mock_time_ms = 1000
local real_os_exit = os.exit

local font_mt = { __index = {} }
local function make_font(h, cw)
	h = h or 22
	cw = cw or 10
	return setmetatable({
		size = function(_, s) return #(tostring(s or "")) * cw, h end,
		lineSkip = function() return h end,
		height = function() return h end,
		setStyle = function() end,
		draw = function(_, text)
			local w = #(tostring(text or "")) * cw
			return { { _tex = { toScreenFull = function() end }, w = w, h = h, _tex_w = math.max(1, w), _tex_h = h } }, 1, w
		end,
	}, font_mt)
end

local surface_mt = { __index = {} }
local function make_surface(w, h)
	w, h = w or 8, h or 8
	return setmetatable({
		alpha = function() end,
		getSize = function() return w, h end,
		erase = function() end,
		glTexture = function() return { toScreenFull = function() end, toScreenPrecise = function() end }, w, h, 1, 1, w, h end,
	}, surface_mt)
end

_G.config = { settings = { screen_zoom = mock_zoom, mobile_ui = true, tome = {} } }
_G.core = {
	game = {
		getPlatform = function() return mock_mobile and "Android" or "Linux" end,
		getTime = function() return mock_time_ms end,
		exit_engine = function(code) real_os_exit(code or 0) end,
	},
	display = {
		getSafeArea = function()
			return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h,
				mock_safe.l, mock_safe.t, mock_safe.r, mock_safe.b
		end,
		getDisplayScale = function() return mock_scale end,
		size = function() return mock_win_w, mock_win_h, true, false, mock_raw_w, mock_raw_h end,
		newFont = function(_, size) return make_font(size or 22, math.floor((size or 22) * 0.5)) end,
		loadImage = function() return make_surface(8, 8) end,
		newSurface = function(w, h) return make_surface(w, h) end,
		glTranslate = function() end,
		glScale = function() end,
		setMouseDrag = function() end,
	},
	key = {
		setCurrent = function() end,
		setTextInput = function() return true end,
		modState = function() return false end,
		addKeyHandler = function() end,
		addBind = function() end,
	},
	mouse = {
		setCurrent = function() end,
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
		touchCapable = function() return mock_mobile end,
	},
}
setmetatable(_G.core, { __index = function(t, k) local v = {}; rawset(t, k, v); return v end })

dofile("game/engines/default/engine/utils.lua")
require "engine.class"

local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new()
	return setmetatable({ virtuals = {}, actions = {}, commands = {}, ignores = {}, use_unicode = false, triggered = {} }, KeyBindMock)
end
function KeyBindMock:reset() self.virtuals, self.actions, self.commands, self.ignores = {}, {}, {}, {} end
function KeyBindMock:setCurrent() end
function KeyBindMock:addBind(name, fn) self.virtuals[name] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:addIgnore(k, v) self.ignores[k] = v end
function KeyBindMock:unicodeInput(v) self.use_unicode = v and true or false end
function KeyBindMock:triggerVirtual(name)
	self.triggered[#self.triggered + 1] = name
	if self.virtuals[name] then return self.virtuals[name]() end
end
package.loaded["engine.KeyBind"] = KeyBindMock

local Mouse = require "engine.Mouse"
local TouchManager = require "engine.TouchManager"
local Base = require "engine.ui.Base"
Base.sound = function() end
Base.ui_conf = {
	dark = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
}
Base.font = make_font(22, 10)
Base.font_h = 22
Base.font_bold = make_font(24, 11)
Base.font_bold_h = 24
Base.font_mono = make_font(22, 12)
Base.font_mono_w = 12
Base.font_mono_h = 22

-- Minimal Button & Textzone mocks for Dialog/MobileInputBar/ShowText
local last_textzone = nil
package.loaded["engine.ui.Button"] = {
	new = function(t)
		return { text = t.text, fct = t.fct, w = 80, h = 44, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function() end, display = function() end }
	end,
}
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		local lines = select(2, tostring(t.text or ""):gsub("\n", "\n")) + 1
		local natural_h = lines * 24
		local tz = {
			text = t.text,
			w = t.width or 200,
			h = t.auto_height and natural_h or (t.height or natural_h),
			auto_height = t.auto_height,
			scrollbar = t.scrollbar and { size = 1, max = 0, pos = 0, w = 12 } or nil,
			dest_area = { h = t.auto_height and natural_h or (t.height or natural_h) },
			max_display = natural_h,
			generated = 0,
			mouse = Mouse.new(),
			key = KeyBindMock.new(),
			setFocus = function() end,
			display = function() end,
		}
		function tz:generate()
			self.generated = self.generated + 1
			if self.scrollbar then
				self.scrollbar = { size = self.h, max = math.max(0, self.max_display - self.h), pos = 0, w = 12 }
			end
			if not self.auto_height then
				self.dest_area.h = self.h
			end
		end
		last_textzone = tz
		return tz
	end,
}

package.loaded["engine.Map"] = {
	TERRAIN = 1,
	OBJECT = 2,
	ACTOR = 3,
	display_x = 0,
	display_y = 0,
	tile_w = 64,
	tile_h = 64,
	viewport = { width = 1714, height = 771 },
}

package.loaded["engine.HotkeysIconsDisplay"] = {
	new = function(actor, x, y, w, h, bg, fn, fs, iw, ih)
		local self = {
			actor = actor, display_x = x, display_y = y, w = w, h = h, icon_w = iw, icon_h = ih,
			orient = "down", mobile_slot_offset = 0, calls = {},
		}
		function self:enableShadow() end
		function self:resize(rx, ry, rw, rh, riw, rih)
			self.display_x, self.display_y, self.w, self.h = rx, ry, rw, rh
			if riw then self.icon_w = riw end
			if rih then self.icon_h = rih end
		end
		function self:onMouse(button, mx, my, click)
			self.calls[#self.calls + 1] = { button = button, mx = mx, my = my, click = click }
		end
		return self
	end,
}

-- Lightweight Minimalist base class mock (so Mobile inherits a real class without loading 60 PNGs)
local MinimalistBase = {}
MinimalistBase.__index = MinimalistBase
function MinimalistBase.new(...)
	local o = setmetatable({}, MinimalistBase)
	o:init(...)
	return o
end
function MinimalistBase:init()
	self.locked = true
	self.sizes = {}
	self.places = { player = { x = 0, y = 0, scale = 1 }, hotkeys = { x = 0, y = 0, w = 100, h = 50, scale = 1 } }
	self.init_font_h = 20
	self.init_font_mono = "mono"
	self.init_size_mono = 12
	self._display_calls = 0
end
function MinimalistBase:activate()
	self:resizeIconsHotkeysToolbar()
	self.logdisplay = {
		w = 200, h = 100, display_x = 0, display_y = 0,
		resize = function(s, x, y, w, h) s.display_x, s.display_y, s.w, s.h = x, y, w, h end,
		display = function() end,
		onMouse = function(s, fn) s._on_mouse = fn end,
	}
end
function MinimalistBase:displayHotkeys()
	if game and game.mouse and not game.mouse:getZone("hotkeys") then
		game.mouse:registerZone(self.places.hotkeys.x, self.places.hotkeys.y, self.places.hotkeys.w, self.places.hotkeys.h, function() end, nil, "hotkeys", true)
	end
end
function MinimalistBase:display()
	self._display_calls = self._display_calls + 1
	self:displayHotkeys(1, self.places.hotkeys.x, self.places.hotkeys.y)
end
function MinimalistBase:setupMouse() end
function MinimalistBase:checkGameOption(name) return name ~= "log_lines" end
MinimalistBase._NAME = "mod.class.uiset.Minimalist"
MinimalistBase.isClassName = function(_, n) return n == "mod.class.uiset.Minimalist" end
package.loaded["mod.class.uiset.Minimalist"] = MinimalistBase

_G.game = {
	w = mock_win_w,
	h = mock_win_h,
	dialogs = {},
	registerDialog = function(self, d) self.dialogs[#self.dialogs + 1] = d end,
	unregisterDialog = function(self, d)
		for i = #self.dialogs, 1, -1 do
			if self.dialogs[i] == d then table.remove(self.dialogs, i) end
		end
	end,
	key = KeyBindMock.new(),
	mouse = Mouse.new(),
	onTickEnd = function(_, fn) fn() end,
	resizeMapViewport = function() end,
}

local MobileInputBar = require "engine.ui.MobileInputBar"
local Dialog = require "engine.ui.Dialog"
local Mobile = require "mod.class.uiset.Mobile"

-- =========================================================================
-- 1. N94: Decimal Numberbox validation in MobileInputBar
-- =========================================================================
test("N94: decimal Numberbox (min=0.1, max=5.0, step=0.1)", function()
	local bar = setmetatable({ source = { number = 1.0, min = 0.1, max = 5.0, step = 0.1 }, opts = {} }, { __index = MobileInputBar })
	assert_true(bar:isNumericSource(), "isNumericSource")

	local ok, val = bar:validateInput("0.5")
	assert_true(ok, "accepts 0.5")
	assert_eq(val, "0.5", "normalized 0.5")

	local ok2 = bar:validateInput(".5")
	assert_true(ok2, "accepts .5")

	local ok3 = bar:validateInput("5.")
	assert_true(ok3, "accepts 5.")

	local ok4 = bar:validateInput(" 2.25 ")
	assert_true(ok4, "accepts trimmed 2.25")

	assert_false(bar:validateInput("abc"), "rejects abc")
	assert_false(bar:validateInput("."), "rejects bare dot")
	assert_false(bar:validateInput("1.2.3"), "rejects multiple dots")
	assert_false(bar:validateInput("1e2"), "rejects scientific notation")
	assert_false(bar:validateInput("-0.5"), "rejects negative when min=0.1 >= 0")
	assert_false(bar:validateInput("0.0"), "rejects below min")
	assert_false(bar:validateInput("5.1"), "rejects above max")
	assert_false(bar:validateInput(""), "rejects empty")
end)

test("N94: decimal Numberbox with negative min allows negative", function()
	local bar = setmetatable({ source = { number = 0, min = -1.5, max = 1.5, step = 0.5 }, opts = {} }, { __index = MobileInputBar })
	local ok, val = bar:validateInput("-0.5")
	assert_true(ok, "accepts -0.5")
	assert_eq(val, "-0.5", "normalized -0.5")
	assert_false(bar:validateInput("-2.0"), "rejects below min")
end)

test("N94: integer GetQuantity stays strictly integer", function()
	local bar = setmetatable({ source = { number = 1, min = 1, max = 10, step = 1 }, opts = { input_type = "number" } }, { __index = MobileInputBar })
	assert_false(bar:validateInput("0.5"), "GetQuantity rejects 0.5")
	assert_false(bar:validateInput("5.0"), "GetQuantity rejects 5.0")
	local ok, val = bar:validateInput("5")
	assert_true(ok, "GetQuantity accepts 5")
	assert_eq(val, "5", "normalized 5")
end)

-- =========================================================================
-- 2. Dialog:simpleLongPopup clamping on mobile
-- =========================================================================
test("Dialog:simpleLongPopup clamps tall Textzone to safe.h and enables scrollbar", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	mock_safe = { x = 87, y = 90, w = 1572, h = 621, l = 87, t = 90, r = 55, b = 60 }
	local long_text = string.rep("Line of tutorial text.\n", 40) -- 41 * 24 = 984 > 621
	local d = Dialog:simpleLongPopup("Tutorial", long_text, 600)
	assert_true(last_textzone.h < mock_safe.h, "textzone.h clamped below safe.h")
	assert_true(last_textzone.h <= 500, "textzone.h leaves room for title/close button: " .. last_textzone.h)
	assert_eq(last_textzone.dest_area.h, last_textzone.h, "dest_area.h synced")
	assert_true(last_textzone.scrollbar ~= nil, "scrollbar enabled")
	assert_true(last_textzone.scrollbar.max > 0, "scrollbar.max > 0")
	assert_true(d.h <= mock_safe.h - 16, "dialog height fits inside safe.h")
	assert_false(d:hasMobileCloseButton(), "floating close button removed on mobile")
	assert_true(d:canMobileTapOutsideClose(), "simpleLongPopup dismissible by tap outside")
	game:unregisterDialog(d)
end)

test("Dialog:simpleLongPopup keeps scrollbar nil for short text", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	local d = Dialog:simpleLongPopup("Short", "Hello\nWorld", 400)
	assert_eq(last_textzone.scrollbar, nil, "short text has no scrollbar")
	game:unregisterDialog(d)
end)

-- =========================================================================
-- 3. Mobile 3x3 D-pad mapping & TouchManager integration
-- =========================================================================
test("Mobile.mapDpadPoint covers 8 directions, center wait, and deadzone", function()
	local w, h = 225, 225
	local cx, cy = 112.5, 112.5

	assert_eq((Mobile.mapDpadPoint(cx, cy, w, h)), "MOVE_STAY", "center -> MOVE_STAY")
	-- Deadzone annulus: cell_r=37.5, wait_r=27, outer_r=39.375
	assert_eq((Mobile.mapDpadPoint(cx + 33, cy, w, h)), nil, "deadzone -> nil")
	assert_eq((Mobile.mapDpadPoint(cx + 75, cy, w, h)), "MOVE_RIGHT", "E")
	assert_eq((Mobile.mapDpadPoint(cx + 75, cy + 75, w, h)), "MOVE_RIGHT_DOWN", "SE")
	assert_eq((Mobile.mapDpadPoint(cx, cy + 75, w, h)), "MOVE_DOWN", "S")
	assert_eq((Mobile.mapDpadPoint(cx - 75, cy + 75, w, h)), "MOVE_LEFT_DOWN", "SW")
	assert_eq((Mobile.mapDpadPoint(cx - 75, cy, w, h)), "MOVE_LEFT", "W")
	assert_eq((Mobile.mapDpadPoint(cx - 75, cy - 75, w, h)), "MOVE_LEFT_UP", "NW")
	assert_eq((Mobile.mapDpadPoint(cx, cy - 75, w, h)), "MOVE_UP", "N")
	assert_eq((Mobile.mapDpadPoint(cx + 75, cy - 75, w, h)), "MOVE_RIGHT_UP", "NE")
	-- Out of bounds
	assert_eq((Mobile.mapDpadPoint(-1, cy, w, h)), nil, "OOB left")
	assert_eq((Mobile.mapDpadPoint(w, cy, w, h)), nil, "OOB right")
end)

test("Mobile D-pad tap fires once, no fallthrough, hold does not repeat, dual-thumb independent", function()
	TouchManager:reset()
	local now = 1000
	TouchManager:setClock(function() return now end)
	local m = Mouse.new()
	m:setCurrent()
	game.mouse = m
	game.key = KeyBindMock.new()
	game.player = { hotkey_page = 1, nb_hotkey_pages = 7, changed = false }
	local playmap_clicks = 0
	m:registerZone(0, 0, mock_win_w, mock_win_h, function(btn, x, y, xr, yr, bx, by, ev)
		if ev == "button" then playmap_clicks = playmap_clicks + 1 end
	end, nil, "playmap")

	local ui = Mobile.new()
	ui:activate()
	ui:display(1)

	local dp = ui.layout.dpad
	local tx, ty = dp.x + 25, dp.y + dp.h / 2 -- left cell

	-- Single quick tap
	TouchManager:onTouch(m, 1, tx, ty, 0, 0, 1, false, false, 0, now)
	now = now + 80
	TouchManager:update(now)
	TouchManager:onTouch(m, 1, tx, ty, 0, 0, 0, true, false, 0, now)
	assert_eq(#game.key.triggered, 1, "exactly 1 action triggered")
	assert_eq(game.key.triggered[1], "MOVE_LEFT", "MOVE_LEFT triggered")
	assert_eq(playmap_clicks, 0, "no fallthrough to playmap")

	-- Long hold (>= 380ms) on outer cell triggers RUN_* once and does NOT emit TAP on release (29b)
	now = now + 100
	TouchManager:onTouch(m, 2, tx, ty, 0, 0, 1, false, false, 0, now)
	now = now + 500
	TouchManager:update(now)
	TouchManager:onTouch(m, 2, tx, ty, 0, 0, 0, true, false, 0, now)
	assert_eq(#game.key.triggered, 2, "hold fired RUN_LEFT once without extra tap on release")
	assert_eq(game.key.triggered[2], "RUN_LEFT", "RUN_LEFT triggered on hold")

	-- Dual-thumb: hold D-pad with finger 3 while tapping hotbar with finger 4
	local hk = ui.layout.hotkeys
	now = now + 100
	TouchManager:onTouch(m, 3, tx, ty, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouch(m, 4, hk.x + 20, hk.y + 20, 0, 0, 1, false, false, 0, now)
	assert_false(TouchManager:isPinching(), "D-pad + hotbar must not trigger pinch")
	now = now + 60
	TouchManager:onTouch(m, 4, hk.x + 20, hk.y + 20, 0, 0, 0, true, false, 0, now)
	assert_eq(#ui.hotkeys_display_icons.calls, 1, "hotbar tap succeeded while D-pad held")
	assert_eq(ui.hotkeys_display_icons.calls[1].click, true, "hotbar received click=true")
	-- Cancel finger 3
	TouchManager:onTouch(m, 3, tx, ty, 0, 0, 0, false, true, 0, now)
end)

-- =========================================================================
-- 4. Context pills visibility & placement
-- =========================================================================
test("Mobile context pills visibility and placement (left of hotbar)", function()
	local empty_player = { x = 5, y = 5, unused_stats = 0, unused_talents = 0, unused_generics = 0, unused_talents_types = 0 }
	local empty_level = { map = { getObject = function() return nil end, checkEntity = function() return nil end } }
	assert_eq(#Mobile.getContextPills(empty_player, empty_level), 0, "no pills on empty floor")

	local full_player = { x = 5, y = 5, unused_stats = 3, unused_talents = 0, unused_generics = 0, unused_talents_types = 0 }
	local full_level = { map = { getObject = function() return { name = "sword" } end, checkEntity = function() return true end } }
	local pills = Mobile.getContextPills(full_player, full_level)
	assert_eq(#pills, 2, "2 pills active")
	assert_eq(pills[1].action, "PICKUP_FLOOR", "pickup pill")
	assert_eq(pills[2].action, "CHANGE_LEVEL", "enter pill")

	local L = Mobile.computeLayout(mock_safe, { dpad_visible = true, hud_layout = "floating" })
	local placed = Mobile.layoutContextPills(pills, L.pill_bounds)
	assert_eq(#placed, 2, "2 pills placed")
	for i = 1, #placed do
		assert_inside(placed[i], L.safe, "pill " .. i)
		assert_true(placed[i].x + placed[i].w <= L.prev_btn.x, "pill " .. i .. " strictly left of hotbar")
		assert_true(placed[i].x >= L.bl_rect.x + L.bl_rect.w, "pill " .. i .. " strictly right of D-pad")
	end
end)

-- =========================================================================
-- 5. Hotkey pagination (2x6 and 2x5) + drag/right-click guard
-- =========================================================================
test("Mobile hotkey pagination wraps in 2x6 and covers slots 11-12 in 2x5", function()
	local p = {
		hotkey_page = 1,
		nb_hotkey_pages = 7,
		changed = false,
		prevHotkeyPage = function(s) s.hotkey_page = util.boundWrap(s.hotkey_page - 1, 1, s.nb_hotkey_pages) end,
		nextHotkeyPage = function(s) s.hotkey_page = util.boundWrap(s.hotkey_page + 1, 1, s.nb_hotkey_pages) end,
	}
	local ui = Mobile.new()
	ui:activate()
	ui.layout.hotkeys.cols = 6
	assert_eq(ui:getHotkeyPageLabel(p), "1/7", "2x6 initial label")
	ui:nextHotkeyPage(p)
	assert_eq(p.hotkey_page, 2, "2x6 next -> 2")
	ui:prevHotkeyPage(p)
	ui:prevHotkeyPage(p)
	assert_eq(p.hotkey_page, 7, "2x6 wrap -> 7")

	-- Narrow 2x5 mode
	p.hotkey_page = 1
	ui.hk_subpage = 0
	ui.layout.hotkeys.cols = 5
	assert_eq(ui:getHotkeyPageLabel(p), "1a/7", "2x5 1a")
	ui:nextHotkeyPage(p)
	assert_eq(p.hotkey_page, 1, "2x5 stays on page 1 for subpage b")
	assert_eq(ui.hotkeys_display_icons.mobile_slot_offset, 2, "2x5 subpage b offset=2 (shows 3..12)")
	assert_eq(ui:getHotkeyPageLabel(p), "1b/7", "2x5 1b")
	ui:nextHotkeyPage(p)
	assert_eq(p.hotkey_page, 2, "2x5 advances to page 2")
	assert_eq(ui.hotkeys_display_icons.mobile_slot_offset, 0, "2x5 offset reset to 0")
	ui:prevHotkeyPage(p)
	assert_eq(p.hotkey_page, 1, "2x5 prev -> page 1")
	assert_eq(ui.hotkeys_display_icons.mobile_slot_offset, 2, "2x5 prev -> subpage b")
end)

test("Mobile hotkeys zone blocks drag-off (button-down) and right-click deletion", function()
	local m = Mouse.new()
	game.mouse = m
	game.player = { hotkey_page = 1, nb_hotkey_pages = 7 }
	local ui = Mobile.new()
	ui:activate()
	ui:display(1)

	local hz = m:getZone("hotkeys")
	assert_true(hz ~= nil and hz._mobile_guarded, "hotkeys zone guarded")
	hz.fct("left", hz.x1 + 10, hz.y1 + 10, 0, 0, 10, 10, "button-down")
	hz.fct("left", hz.x1 + 10, hz.y1 + 10, 5, 5, 15, 15, "motion")
	hz.fct("right", hz.x1 + 10, hz.y1 + 10, 0, 0, 10, 10, "button")
	assert_eq(#ui.hotkeys_display_icons.calls, 0, "down/motion/right do not invoke onMouse")
	hz.fct("left", hz.x1 + 10, hz.y1 + 10, 0, 0, 10, 10, "button")
	assert_eq(#ui.hotkeys_display_icons.calls, 1, "left button invokes onMouse once")
end)

-- =========================================================================
-- 6. Layout bounds on Pixel 8a, narrow screen, collapsed states, tablet default
-- =========================================================================
test("Mobile.computeLayout fits strictly inside Pixel 8a safe_area without overlap", function()
	mock_scale = 2.625
	config.settings.screen_zoom = 1.40
	local safe = { x = 87, y = 90, w = 1572, h = 621 }
	local L = Mobile.computeLayout(safe, { dpad_visible = true, no_minimap = false, hud_layout = "floating" })

	assert_eq(L.hotkeys.cols, 6, "2x6 on Pixel 8a")
	assert_eq(L.hotkeys.rows, 2, "2 rows")
	assert_true(L.dpad.h >= 180 and L.dpad.h <= 240, "dpad height ~210-230: " .. L.dpad.h)

	local dp34 = util.dp(34)
	assert_true(L.menu_btn.w >= dp34 and L.menu_btn.h >= dp34, "menu_btn >= 34dp")
	assert_true(L.bag_btn.w >= dp34 and L.bag_btn.h >= dp34, "bag_btn >= 34dp")
	assert_true(L.skills_btn.w >= dp34 and L.skills_btn.h >= dp34, "skills_btn >= 34dp")
	assert_eq(L.look_btn, nil, "look_btn removed in 30c-2")

	for name, r in pairs({
		tl = L.tl_rect, tr = L.tr_rect, bl = L.bl_rect, br = L.br_rect,
		dpad = L.dpad, z = L.z_btn, r = L.r_btn, toggle = L.dpad_toggle,
		menu = L.menu_btn, bag = L.bag_btn, skills = L.skills_btn, minimap = L.minimap_rect,
		prev = L.prev_btn, next = L.next_btn, hotkeys = L.hotkeys, gamelog = L.places.gamelog,
	}) do
		assert_inside(r, safe, name)
	end

	assert_no_overlap(L.bl_rect, L.br_rect, "bl vs br")
	assert_no_overlap(L.tl_rect, L.tr_rect, "tl vs tr")
	assert_no_overlap(L.tl_rect, L.bl_rect, "tl vs bl")
	assert_no_overlap(L.tr_rect, L.br_rect, "tr vs br")
	assert_no_overlap(L.places.gamelog, L.bl_rect, "gamelog vs bl")
end)

test("Mobile.computeLayout degrades to 2x5 on narrow screen and preserves all 2 context pills (M2)", function()
	mock_scale = 2.625
	config.settings.screen_zoom = 1.40
	local safe = { x = 20, y = 20, w = 740, h = 520 }
	local L = Mobile.computeLayout(safe, { dpad_visible = true, no_minimap = false, hud_layout = "floating" })
	assert_eq(L.hotkeys.cols, 5, "degrades to 2x5 on narrow screen")
	assert_inside(L.bl_rect, safe, "narrow bl")
	assert_inside(L.br_rect, safe, "narrow br")
	assert_no_overlap(L.bl_rect, L.br_rect, "narrow bl vs br")

	local full_player = { x = 5, y = 5, unused_stats = 2 }
	local full_level = { map = { getObject = function() return {} end, checkEntity = function() return true end } }
	local pills = Mobile.getContextPills(full_player, full_level)
	local placed = Mobile.layoutContextPills(pills, L.pill_bounds)
	assert_eq(#placed, 2, "all 2 context pills preserved on narrow 740x520")
	for i = 1, #placed do
		local p = placed[i]
		assert_true(p.w > 0 and p.h > 0, "pill " .. i .. " clickable dimensions")
		assert_inside(p, safe, "narrow pill " .. i)
		assert_no_overlap(p, L.bl_rect, "narrow pill " .. i .. " vs bl")
		assert_no_overlap(p, L.br_rect, "narrow pill " .. i .. " vs br")
		assert_no_overlap(p, L.tr_rect, "narrow pill " .. i .. " vs tr")
		for j = i + 1, #placed do
			assert_no_overlap(p, placed[j], "narrow pill " .. i .. " vs " .. j)
		end
	end
end)

test("Mobile.computeLayout collapsed D-pad and collapsed minimap", function()
	local L = Mobile.computeLayout(mock_safe, { dpad_visible = false, no_minimap = true })
	assert_eq(L.dpad, nil, "no dpad when collapsed")
	assert_true(L.wait_btn ~= nil, "wait_btn shown when dpad collapsed")
	assert_inside(L.wait_btn, mock_safe, "wait_btn")
	assert_true(L.map_btn ~= nil, "map_btn shown when minimap collapsed")
	assert_inside(L.map_btn, mock_safe, "map_btn")
end)

test("Mobile defaults D-pad visible on phone and hidden on tablet, no duplicate zones on safe-area change", function()
	mock_raw_w, mock_raw_h, mock_scale = 2400, 1080, 2.625
	local phone_ui = Mobile.new()
	assert_true(phone_ui.dpad_visible, "phone defaults dpad_visible=true")

	mock_raw_w, mock_raw_h, mock_scale = 2560, 1600, 2.0
	local tablet_ui = Mobile.new()
	assert_false(tablet_ui.dpad_visible, "tablet defaults dpad_visible=false")

	-- Restore phone and test onSafeAreaChange
	mock_raw_w, mock_raw_h, mock_scale = 2400, 1080, 2.625
	local m = Mouse.new()
	game.mouse = m
	phone_ui:activate()
	phone_ui:syncMobileZones(m, true)
	local count1 = #m.areas
	mock_safe = { x = 55, y = 90, w = 1572, h = 621, l = 55, t = 90, r = 87, b = 60 }
	phone_ui:onSafeAreaChange()
	local count2 = #m.areas
	assert_eq(count2, count1, "onSafeAreaChange does not duplicate zones")
	assert_eq(phone_ui.layout.safe.x, 55, "layout safe.x updated to 55")
	assert_true(phone_ui.places.player.x >= 55 and phone_ui.places.player.x <= 75, "player anchored to updated safe.x")
end)

test("M1: running (__hidden) and resting simplePopup stop on any mobile tap without fallthrough", function()
	TouchManager:reset()
	local now = 5000
	TouchManager:setClock(function() return now end)
	mock_mobile = true
	config.settings.mobile_ui = true

	local base_mouse = Mouse.new()
	local playmap_clicks = 0
	base_mouse:registerZone(0, 0, mock_win_w, mock_win_h, function(btn, x, y, xr, yr, bx, by, ev)
		if ev == "button" then playmap_clicks = playmap_clicks + 1 end
	end, nil, "playmap")
	base_mouse:setCurrent()

	local active_mouse = base_mouse
	local orig_reg, orig_unreg, orig_mouse = game.registerDialog, game.unregisterDialog, game.mouse
	game.mouse = base_mouse
	game.dialogs = {}
	game.registerDialog = function(self, d)
		TouchManager:cancelAll("dialog_change")
		self.dialogs[#self.dialogs + 1] = d
		self.dialogs[d] = #self.dialogs
		if d.mouse then d.mouse:setCurrent() active_mouse = d.mouse end
	end
	game.unregisterDialog = function(self, d)
		if not self.dialogs[d] then return end
		TouchManager:cancelAll("dialog_change")
		for i = #self.dialogs, 1, -1 do
			if self.dialogs[i] == d then table.remove(self.dialogs, i) end
		end
		self.dialogs[d] = nil
		local top = self.dialogs[#self.dialogs]
		active_mouse = (top and top.mouse) or self.mouse
		active_mouse:setCurrent()
	end

	-- 1) Hidden running popup (like PlayerRun)
	local run_stopped = 0
	local run_dlg
	run_dlg = Dialog.new("Running...", 240, 100)
	run_dlg.__hidden = true
	run_dlg:setMobileTapStop(function()
		run_stopped = run_stopped + 1
		game:unregisterDialog(run_dlg)
	end)
	game:registerDialog(run_dlg)
	assert_true(active_mouse == run_dlg.mouse, "running dialog owns current mouse")

	-- Tap outside popup bounds (e.g. map corner)
	TouchManager:onTouch(active_mouse, 1, 100, 100, 0, 0, 1, false, false, 0, now)
	now = now + 50
	TouchManager:onTouch(active_mouse, 1, 100, 100, 0, 0, 0, true, false, 0, now)
	assert_eq(run_stopped, 1, "runStop called once on outside tap")
	assert_eq(#game.dialogs, 0, "running dialog unregistered")
	assert_true(active_mouse == base_mouse, "base mouse restored")
	assert_eq(playmap_clicks, 0, "no fallthrough to playmap on run stop")

	-- 2) Visible resting popup (like PlayerRest) - tap outside popup
	local rest_stopped = 0
	local rest_dlg
	rest_dlg = Dialog.new("Resting...", 260, 100)
	rest_dlg:setMobileTapStop(function()
		rest_stopped = rest_stopped + 1
		game:unregisterDialog(rest_dlg)
	end)
	game:registerDialog(rest_dlg)
	now = now + 100
	TouchManager:onTouch(active_mouse, 2, 50, 50, 0, 0, 1, false, false, 0, now)
	now = now + 50
	TouchManager:onTouch(active_mouse, 2, 50, 50, 0, 0, 0, true, false, 0, now)
	assert_eq(rest_stopped, 1, "restStop called once on outside tap")
	assert_eq(#game.dialogs, 0, "resting dialog unregistered")
	assert_true(active_mouse == base_mouse, "base mouse restored after rest stop")
	assert_eq(playmap_clicks, 0, "no fallthrough to playmap on rest stop")

	-- 3) Desktop mode does not register dialog_mobile_tap_stop
	mock_mobile = false
	config.settings.mobile_ui = false
	local pc_dlg = Dialog.new("Running...", 240, 100)
	pc_dlg:setMobileTapStop(function() end)
	assert_eq(pc_dlg.mouse:getZone("dialog_mobile_tap_stop"), nil, "desktop mode leaves tap-stop zone unregistered")
	mock_mobile = true
	config.settings.mobile_ui = true

	game.registerDialog, game.unregisterDialog, game.mouse = orig_reg, orig_unreg, orig_mouse
end)

test("N95/M3/N97: onMinimapToggled and display() sync layout and zones without rebuilding viewport or full_fbo", function()
	local m = Mouse.new()
	local orig_inited = game.inited
	local orig_resize = game.resizeMapViewport
	local orig_w, orig_h = game.w, game.h
	local resize_calls = 0
	game.inited = true
	game.mouse = m
	game.player = { hotkey_page = 1, nb_hotkey_pages = 7 }
	game.resizeMapViewport = function() resize_calls = resize_calls + 1 end
	local ui = Mobile.new()
	ui.no_minimap = false
	ui:onMinimapToggled()
	ui:activate()
	ui:syncMobileZones(m, true)
	local calls_after_activate = resize_calls
	assert_true(m:getZone("mobile_minimap") ~= nil, "mobile_minimap initially registered")
	assert_eq(m:getZone("mobile_map"), nil, "mobile_map initially absent")

	-- Simulate SHOW_MAP hiding minimap
	ui.no_minimap = true
	ui:onMinimapToggled()
	assert_eq(ui.layout.no_minimap, true, "layout.no_minimap synced")
	assert_eq(m:getZone("mobile_minimap"), nil, "mobile_minimap removed")
	assert_true(m:getZone("mobile_map") ~= nil, "mobile_map button registered")
	assert_eq(resize_calls, calls_after_activate, "onMinimapToggled must not call resizeMapViewport (M3/N97)")

	-- Simulate external mutation back to false without calling onMinimapToggled (inside display / active FBO)
	ui.no_minimap = false
	ui:display(1)
	assert_eq(ui.layout.no_minimap, false, "display() detected no_minimap=false")
	assert_true(m:getZone("mobile_minimap") ~= nil, "mobile_minimap restored")
	assert_eq(m:getZone("mobile_map"), nil, "mobile_map removed")
	assert_eq(resize_calls, calls_after_activate, "display() minimap sync must not call resizeMapViewport (M3/N97)")
	assert_eq(ui._in_display, nil, "_in_display restored after display()")

	-- Repeated applyMobileLayout at unchanged viewport size also skips resizeMapViewport
	ui:applyMobileLayout(true)
	assert_eq(resize_calls, calls_after_activate, "unchanged viewport size skips resizeMapViewport (M3)")

	-- N98: during display() (_in_display == true), changing viewport size without skip_viewport_resize must NOT call resizeMapViewport
	local orig_sw = mock_safe.w
	ui._in_display = true
	game.w = (orig_w or 1714) - 100
	mock_safe.w = orig_sw - 100
	ui:applyMobileLayout(true)
	assert_eq(resize_calls, calls_after_activate, "N98: changed viewport size during display() skips resizeMapViewport")
	ui._in_display = nil

	-- Actual viewport resize outside display() triggers resizeMapViewport once
	ui:applyMobileLayout(true)
	assert_eq(resize_calls, calls_after_activate + 1, "changed viewport size outside display() calls resizeMapViewport")

	mock_safe.w = orig_sw
	game.inited, game.resizeMapViewport, game.w, game.h = orig_inited, orig_resize, orig_w, orig_h
end)

print(string.format("\nBatch 29a tests: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
