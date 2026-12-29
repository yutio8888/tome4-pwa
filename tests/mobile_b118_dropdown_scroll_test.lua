-- Batch 118: real dialog hit testing, swipe capture and campaign selection.
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;" .. package.path
-- Mock minimal globals
_G._t = function(s) return s end

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
	dummy_lpeg_mt[op] = dummy_pat
end
package.loaded["lpeg"] = setmetatable({}, { __index = function() return dummy_pat end })
package.loaded["engine.Particles"] = { new = function() return {} end }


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
			return { { _tex = { toScreenFull = function() end }, w = w, h = h, _tex_w = math.max(1, w), _tex_h = h } }
		end,
	}, font_mt)
end

local function make_tex(w, h)
	return { toScreenFull = function() end }, w or 8, h or 8
end

local surface_mt = { __index = {} }
local function make_surface(w, h)
	w, h = w or 8, h or 8
	return setmetatable({
		alpha = function() end,
		getSize = function() return w, h end,
		glTexture = function() return make_tex(w, h) end,
	}, surface_mt)
end

-- Dialog key bindings
local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new()
	return setmetatable({ virtuals = {}, actions = {}, commands = {}, ignores = {}, use_unicode = false }, KeyBindMock)
end
function KeyBindMock:reset() self.virtuals, self.actions, self.commands, self.ignores = {}, {}, {}, {} end
function KeyBindMock:setCurrent() end
function KeyBindMock:addBind(name, fn) self.virtuals[name] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:addIgnore(k, v) self.ignores[k] = v end
function KeyBindMock:unicodeInput(v) self.use_unicode = v and true or false end
function KeyBindMock:triggerVirtual(name) if self.virtuals[name] then return self.virtuals[name]() end end
function KeyBindMock:receiveKey(sym, ...) if self.commands[sym] then return self.commands[sym](...) end end
package.loaded["engine.KeyBind"] = KeyBindMock

local safe = {x=21, y=15, w=640, h=240}
local row = 36
local now = 0
_G.config = {settings={mobile_ui=true}}
_G.core = {
	game = {getTime=function() return now end, getPlatform=function() return "Linux" end},
	display = {
		size=function() return 720, safe.h + 40 end,
		loadImage=function() return make_surface(8, 8) end,
		newSurface=make_surface, newFont=function() return make_font() end,
	},
	key = {modState=function() return false end},
	mouse = {get=function() return 0, 0, 0 end, setTouchMouseEvents=function() return true end},
}
_G.game = {
	w=720, h=280, dialogs={},
	registerDialog=function(self, d) assert(not self.dialogs[1]) d:reclampToSafeArea() self.dialogs[1]=d end,
	unregisterDialog=function(self, d) assert(self.dialogs[1]==d) self.dialogs[1]=nil end,
}
setmetatable(_G.core, { __index = function(t, k) local v = {}; rawset(t, k, v); return v end })
_G.rng = {}
_G.util = {}
_G.engine = {}
_G.fs = {}

-- Use the engine utility functions and widget implementations.
dofile("game/engines/default/engine/utils.lua")

local Base = require "engine.ui.Base"
Base.sound = function() end
Base.ui_conf = {
	dark = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
	simple = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
}
Base.font = make_font(22, 10)
Base.font_h = 22
Base.font_bold = make_font(24, 11)
Base.font_bold_h = 24
util.getHudSafeArea = function() return safe end
util.getSafeArea = function() return {x=0, y=0, w=game.w, h=game.h} end
util.dp = function(v) return v * row / 36 end
util.getMobileListDensityDp = function() return 36 end

local TouchManager = require "engine.TouchManager"
local Dropdown = require "engine.ui.Dropdown"
local List = require "engine.ui.List"

local function gesture(mouse, x, y, dy)
	now = now + 200
	TouchManager:onTouch(mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	if dy then
		y = y + dy
		TouchManager:onTouchMotion(mouse, 1, x, y, 0, dy, 1, 1, now + 50)
	end
	TouchManager:onTouch(mouse, 1, x, y, 0, 0, 1, true, false, 1, now + 90)
end

local function items(n)
	local t = {}
	for i = 1, n do t[i] = {name="Campaign " .. i} end
	t[n].name = "Embers of Rage"
	return t
end

local selected
local function dropdown(n)
	local dd = Dropdown.new{width=280, list=items(n), nb_items=n, fct=function(item) selected=item.name end}
	dd:positioned(0, 0, 420, safe.h - 15)
	return dd
end

local function resize(h)
	safe.h, game.h = h, h + 40
end

local cases = 0
local function reachLast(dd, n)
	local p, l = dd.popup, dd.c_list
	assert(p.frame.a >= 0.94 and p:canMobileTapOutsideClose())
	assert(p.display_y >= safe.y and p.display_y + p.h <= safe.y + safe.h)
	assert(p.display_x >= safe.x and p.display_x + p.w <= safe.x + safe.w)
	assert(l.fh == row and l.h <= p.ih and l.max_display * row == l.h)
	assert(l.max == n and l.max_display >= 1)
	local limit = n - l.max_display + 1
	if n > l.max_display then assert(limit >= 2 and l.scrollbar and l.scrollbar.max == limit - 1) end
	assert(l.scroll == 1)
	local x, top = p.display_x + p.ix + 100, p.display_y + p.iy
	selected = nil
	for i = 1, n * 2 do
		if l.scroll == limit then break end
		-- Even in a single-row popup, keep the whole drag inside the list.
		gesture(p.mouse, x, top + l.h - 3, -math.min(row, l.h - 6))
	end
	assert(l.scroll == limit and not selected)
	gesture(p.mouse, x, top + l.h - row / 2)
	assert(selected == "Embers of Rage" and not game.dialogs[1])
	cases = cases + 1
end

for _, h in ipairs{240,280,300,320,340,360,380,400,440,480,540,606} do
	for _, fh in ipairs{36,42,56,72,84,98} do
		row = fh
		for _, n in ipairs{4,5,6,8} do
			resize(h)
			local dd = dropdown(n)
			dd:showSelect()
			reachLast(dd, n)
			for _, height in ipairs{h - 40, h + 60} do
				dd.c_list:select(1)
				dd:showSelect()
				resize(height)
				dd.popup:reclampToSafeArea()
				reachLast(dd, n)
			end
		end
	end
end

-- A replacement list and new insets can both arrive while the popup is closed.
row = 72
resize(606)
local dd = dropdown(2)
dd.c_list.list = items(8)
dd.c_list:generate()
dd.c_list.sel = 10
dd.c_list._touch_scroll_acc = 45
resize(320)
dd:showSelect()
local l = dd.c_list
assert(dd.list == l.list and dd.nb_items == 8 and l._touch_scroll_acc == 0)
assert(l.sel == 8 and l.scroll == 9 - l.max_display and l.max_display == 3)
resize(240)
local active = dd.popup
dd.w = 240
dd:positioned(0, 0, 100, 150)
assert(dd.popup == active and dd.c_list.w == dd.w)
dd.popup:reclampToSafeArea()
l = dd.c_list
assert(l.sel == 8 and l.scroll == 7 and l.h <= dd.popup.ih and l.max_display == 2)
dd.popup.key:triggerVirtual("EXIT")
dd.c_list:select(1)
resize(606)
dd:showSelect()
assert(dd.c_list.max_display == 7)
reachLast(dd, 8)

-- Scale and insets can change together, or scale alone can change.
local scaled = dropdown(8)
scaled:showSelect()
row = 98
resize(200)
scaled.popup:reclampToSafeArea()
assert(scaled.c_list.fh == row and scaled.c_list.h == row and scaled.popup.ih >= row)
row = 36
scaled.popup:reclampToSafeArea()
assert(scaled.c_list.max_display == 3)
reachLast(scaled, 8)

-- Test both outward fractional drags and excess distance on landing.
l = List.new{width=200, height=2 * row + 10, list=items(5), scrollbar=true, fct=function() end}
l:touchScroll(35)
l:touchScroll(-row)
assert(l.scroll == 2 and l._touch_scroll_acc == 0)
l:touchScroll(-2 * row - 30)
assert(l.scroll == 4 and l._touch_scroll_acc == 0)
l:touchScroll(-35)
l:touchScroll(row)
assert(l.scroll == 3 and l._touch_scroll_acc == 0)
l.mouse:receiveMouse("left", 10, l.h - 3, true)
assert(l.sel == 4)

config.settings.mobile_ui = false
resize(240)
local desktop = dropdown(20)
desktop:showSelect()
assert(desktop.popup.frame.a == 0.7 and desktop.c_list.h > safe.h)
assert(desktop.c_list.max_display == 20 and not desktop.popup._mobileReflow)
assert(desktop.h == desktop.font_h + 6)
print(("Batch 118 passed: %d popup selections via TouchManager"):format(cases))
