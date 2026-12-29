-- Batch 66 regression tests: mobile touch parity for offline keyboard-only dialog operations
-- Covers:
--   1. ShowInventory: mobile select-then-confirm, Compare ON/OFF + cache invalidation, non-equippable safety, 320/800/1280 layout, desktop unchanged
--   2. ShowEquipment & ShowEquipInven: Compare ON/OFF, no self-to-self comparison, direct Bind/Unbind Hotkey (player-only + unidentified name safety)
--   3. Real Inventory + real ImageList: mobile Multi-select category combination, "All" reset, overflow touchScroll & paging, findTouchTarget routing
--   4. CharacterSheet: mobile Dump button (player-only) & always-accessible Levelup/Skill Tree at 0 points, 320/800/1280 layout, desktop unchanged
--   5. ShowChatLog: motion + button path pcall safety on throwing entity tooltip/getEntityKind/getName

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/modules/tome/class/?.lua;" .. package.path
table.insert(package.loaders, function(name)
	local sub = name:match("^mod%.(.+)$")
	if sub then
		local path = "game/modules/tome/" .. sub:gsub("%.", "/") .. ".lua"
		local fn = loadfile(path)
		if fn then return fn end
	end
end)

local passed = 0
local function check(cond, msg)
	if not cond then error("FAIL: " .. tostring(msg), 2) end
	passed = passed + 1
end

-- String & table helpers matching T-Engine globals
function string:tformat(...) return self:format(...) end
function string:toString() return self end
function string:toTString() return _G.tstring{ self } end
function string:removeColorCodes() return (self:gsub("#[^#]+#", "")) end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:bookCapitalize() return self:capitalize() end
function _G._t(s) return s end
function table.clone(t, deep)
	local r = {}
	for k, v in pairs(t) do
		if deep and type(v) == "table" then r[k] = table.clone(v, true) else r[k] = v end
	end
	return r
end
function table.merge(dst, src)
	for k, v in pairs(src) do dst[k] = v end
	return dst
end
function table.keys(t)
	local r = {}
	for k in pairs(t) do r[#r + 1] = k end
	return r
end

_G.tstring = setmetatable({}, {
	__call = function(_, init)
		local obj = { _buf = {} }
		if type(init) == "table" then
			for i = 1, #init do obj._buf[#obj._buf + 1] = tostring(init[i]) end
		end
		function obj:add(...)
			for i = 1, select("#", ...) do
				local v = select(i, ...)
				if v ~= true then self._buf[#self._buf + 1] = tostring(v) end
			end
		end
		function obj:merge(other)
			if type(other) == "table" and other._buf then
				for i = 1, #other._buf do self._buf[#self._buf + 1] = other._buf[i] end
			else
				self._buf[#self._buf + 1] = tostring(other)
			end
		end
		function obj:toString() return table.concat(self._buf, "") end
		function obj:toTString() return self end
		function obj:splitLines() return { self:toString() }, 120 end
		return setmetatable(obj, { __tostring = obj.toString })
	end,
})

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 100, g = 255, b = 100 },
	LIGHT_RED = { r = 255, g = 100, b = 100 },
	simple = function(c) return c end,
}

_G.config = { settings = { cheat = false, tome = { charsheet_talent_sorting = 1 } } }
package.loaded["config"] = _G.config
_G.profile = { auth = false, hash_valid = false }

local is_mobile_flag = true
local safe_w, safe_h = 800, 360
local ctrl_mod = false

_G.core = {
	display = {
		getSafeArea = function() return 0, 0, safe_w, safe_h end,
		size = function() return safe_w, safe_h end,
		FBOActive = function() return false end,
		drawQuad = function() end,
		newFont = function()
			return { lineSkip = function() return 18 end, size = function(_, s) return #(tostring(s or "")) * 7, 18 end }
		end,
		newSurface = function(w, h)
			return {
				erase = function() end,
				drawStringBlended = function() end,
				glTexture = function() return { toScreenFull = function() end }, w, h end,
				getSize = function() return w, h end,
			}
		end,
	},
	key = {
		modState = function(m) return m == "ctrl" and ctrl_mod or false end,
		setUnicodeInput = function() end,
	},
	mouse = {
		getPos = function() return 0, 0 end,
		setTouchMouseEvents = function() return true end,
	},
}

_G.util = {
	isMobileUI = function() return is_mobile_flag end,
	isZhHans = function() return false end,
	dp = function(v) return v end,
	getSafeArea = function() return { x = 0, y = 0, w = safe_w, h = safe_h } end,
	getHudSafeArea = function() return { x = 0, y = 0, w = safe_w, h = safe_h } end,
	bound = function(v, lo, hi) if v < lo then return lo elseif v > hi then return hi else return v end end,
	boundWrap = function(v, lo, hi) if v < lo then return hi elseif v > hi then return lo else return v end end,
	scroll = function(sel, scroll, nb) return scroll end,
	lerp = function(a, b, t) return a + (b - a) * t end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
}

local registered_dialogs = {}
local virtual_keys_triggered = {}
_G.game = {
	w = safe_w,
	h = safe_h,
	turn = 1000,
	total_playtime = 120,
	real_starttime = os.time(),
	calendar = { DAY = 100, getMonthName = function() return "Allure" end, getDayOfYear = function() return 1 end },
	dialogs = registered_dialogs,
	tooltip = { erase = function() end },
	tooltipDisplayAtMap = function(self, x, y, tt) self._last_tooltip = tt end,
	onTickEnd = function(self, fn) fn() end,
	saveSettings = function() end,
	log = function() end,
	key = {
		triggerVirtual = function(self, k) virtual_keys_triggered[#virtual_keys_triggered + 1] = k end,
	},
	registerDialog = function(self, d)
		registered_dialogs[#registered_dialogs + 1] = d
		if d.on_register then d:on_register() end
	end,
	unregisterDialog = function(self, d)
		for i = #registered_dialogs, 1, -1 do
			if registered_dialogs[i] == d then table.remove(registered_dialogs, i) end
		end
	end,
	hasDialog = function(self, d)
		for i = 1, #registered_dialogs do if registered_dialogs[i] == d then return true end end
		return false
	end,
	getPlayer = function(self) return self.player end,
}

require "engine.class"
local RealMouse = require "engine.Mouse"
package.loaded["engine.Mouse"] = RealMouse

-- KeyBind mock
local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new()
	return setmetatable({ commands = {}, binds = {} }, KeyBindMock)
end
function KeyBindMock:reset() self.commands = {}; self.binds = {} end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:addCommand(k, v) self.commands[k] = v end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.binds[k] = v end end
function KeyBindMock:addBind(k, v) self.binds[k] = v end
function KeyBindMock:unicodeInput() end
function KeyBindMock:triggerVirtual(k) if self.binds[k] then return self.binds[k]() end end
function KeyBindMock:receiveKey() return false end
package.loaded["engine.KeyBind"] = KeyBindMock

-- Base / Focusable / UIGroup / Slider / Tiles / FontPackage / Button / Separator / Textzone / TextzoneList / Tab / EquipDoll
local BaseMock = {}
BaseMock.__index = BaseMock
function BaseMock:init(t)
	self.mouse = RealMouse.new()
	self.key = KeyBindMock.new()
	self.font = core.display.newFont()
	self.font_h = 18
	self.font_w = 8
	self.font_bold = self.font
	self.font_bold_h = 18
	self.can_focus = true
	if self.generate then self:generate() end
end
function BaseMock:makeFrame() return { w = 16, h = 16 } end
function BaseMock:drawFrame() end
function BaseMock:sound() end
function BaseMock:makeKeyChar(i) return string.char(96 + ((i - 1) % 26) + 1) end
package.loaded["engine.ui.Base"] = BaseMock
package.loaded["engine.ui.Focusable"] = { setFocus = function(self, v) self.focused = v end }
package.loaded["engine.ui.UIGroup"] = {
	setInnerFocus = function(self, idx) self.focus_ui = self.uis and self.uis[idx] end,
	no_focus = function(self) self.focus_ui = nil end,
}
package.loaded["engine.ui.Slider"] = {
	new = function(t) return { size = t.size, max = t.max or 1, pos = 1, w = 12, display = function() end } end,
}
package.loaded["engine.Tiles"] = {
	loadImage = function()
		return {
			getSize = function() return 32, 32 end,
			glTexture = function() return { toScreenFull = function() end }, 32, 32 end,
		}
	end,
}
package.loaded["engine.FontPackage"] = { getFont = function() return "/data/font/DroidSans.ttf", 14 end }

local function makeButton(t)
	local b = {
		_kind = "Button",
		text = t.text or "",
		fct = t.fct,
		disabled = t.disabled or false,
		hide = t.hide or false,
		force_w = t.width,
		force_h = t.height,
		can_focus = true,
		mouse = RealMouse.new(),
		key = KeyBindMock.new(),
		display = function() end,
	}
	-- Mirror real Button.lua:34-100: consumes self.force_w (NOT self.rw) and overwrites self.rw
	function b:generate()
		local w = math.max(40, #(self.text or "") * 7)
		if self.force_w then w = self.force_w end
		self.rw = w
		self.w = w + 16
		self.h = self.force_h or 28
	end
	b:generate()
	b.mouse:registerZone(0, 0, b.w, b.h, function(button, x, y, xrel, yrel, bx, by, event)
		if button == "left" and event == "button" and not b.disabled and b.fct then b.fct() end
	end)
	return b
end
package.loaded["engine.ui.Button"] = { new = makeButton }
package.loaded["engine.ui.Separator"] = {
	new = function(t)
		if t.dir == "horizontal" then return { w = 6, h = t.size or 100, display = function() end } end
		return { w = t.size or 100, h = 6, display = function() end }
	end,
}
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		return {
			w = t.width or 120, h = t.height or 24, text = t.text or "",
			generate = function() end, display = function() end,
		}
	end,
}
package.loaded["engine.ui.TextzoneList"] = {
	new = function(t)
		local tz = {
			w = t.width or 200, h = t.height or 200,
			cur_item = nil, last_item = nil, last_text = nil, switch_count = 0,
			mouse = RealMouse.new(), key = KeyBindMock.new(),
			display = function() end,
		}
		-- Mirror production TextzoneList:erase() which clears list/display but preserves self.cur_item
		function tz:erase()
			self.erased = true
			self.last_text = nil
		end
		function tz:switchItem(item, text, force)
			if self.cur_item == item and not force then return end
			self.cur_item = item
			self.last_item = item
			self.last_text = text
			self.switch_count = self.switch_count + 1
		end
		return tz
	end,
}
package.loaded["engine.ui.Tab"] = {
	new = function(t)
		return {
			title = t.title or "", selected = t.default or false,
			w = math.max(54, #(t.title or "") * 6 + 12), h = 24,
			fct = t.fct, on_change = t.on_change,
			select = function(self, v) self.selected = v end,
			generate = function() end, display = function() end,
		}
	end,
}
package.loaded["engine.ui.SurfaceZone"] = {
	new = function(t)
		return {
			w = t.width or 200, h = t.height or 200, s = core.display.newSurface(t.width or 200, t.height or 200),
			mouse = RealMouse.new(), key = KeyBindMock.new(),
			update = function() end, display = function() end,
		}
	end,
}
package.loaded["engine.ui.ListColumns"] = {
	new = function(t)
		local lc = {
			w = t.width or 200, h = t.height or 200,
			list = t.list or {}, sel = 1, prevclick = nil,
			click_select = t.click_select,
			fct = t.fct, select = t.select,
			scrollbar = t.scrollbar and { pos = 0, max = 10 } or nil,
			mouse = RealMouse.new(), key = KeyBindMock.new(),
			can_focus = true,
			scroll_calls = 0,
			display = function() end,
		}
		function lc:setList(l)
			self.list = l or {}
			self.sel = #self.list > 0 and 1 or nil
			self.prevclick = nil
			self:onSelect()
		end
		function lc:onSelect()
			if self.select and self.sel and self.list[self.sel] then
				self.select(self.list[self.sel], self.sel)
			end
		end
		-- Mirror production ListColumns click_select two-tap behavior
		function lc:simulateTap(idx)
			self.sel = idx
			self:onSelect()
			local item = self.list[idx]
			if not item then return end
			if self.click_select then
				if self.prevclick ~= idx then
					self.prevclick = idx
					return
				end
			end
			if self.fct then self.fct(item, idx, "left", "button") end
		end
		function lc:touchScroll(dy)
			self.scroll_calls = self.scroll_calls + 1
			return true
		end
		return lc
	end,
}
package.loaded["engine.ui.EquipDoll"] = {
	new = function(t)
		return {
			w = 140, h = 220, actor = t.actor,
			fct = t.fct, on_select = t.on_select,
			mouse = RealMouse.new(), key = KeyBindMock.new(),
			can_focus = true,
			getItem = function(self)
				if self._get_item_fn then return self:_get_item_fn() end
				local inv = self.actor and self.actor.getInven and self.actor:getInven("MAINHAND")
				if inv and inv[1] then return inv[1], inv, 1 end
				return self._selected_obj, nil, nil
			end,
			generate = function() end, display = function() end,
		}
	end,
}
package.loaded["engine.ui.Empty"] = { new = function(t) return { w = t.width or 0, h = t.height or 0 } end }
package.loaded["engine.ui.Textbox"] = { new = function(t) return { w = t.width or 100, h = 24, text = "" } end }
package.loaded["engine.ui.Scroll"] = { new = function(t) return { w = 12, h = t.height or 100 } end }
package.loaded["engine.dialogs.GetQuantity"] = { new = function() return {} end }
package.loaded["engine.interface.PlayerHotkeys"] = { bindAllHotkeys = function() end }
_G.engine = _G.engine or {}
_G.engine.interface = { PlayerHotkeys = package.loaded["engine.interface.PlayerHotkeys"] }
package.loaded["mod.class.interface.TooltipsData"] = {}
_G.mod = { class = { Actor = { StatusTypes = { poison = true, stun = true } }, interface = { TooltipsData = {} } } }

-- Lightweight Dialog base class
local DialogBase = {}
DialogBase.__index = DialogBase
function DialogBase.new(title, w, h)
	local d = setmetatable({}, DialogBase)
	DialogBase.init(d, title, w, h)
	return d
end
function DialogBase:init(title, w, h)
	self.title = title
	self.w = math.floor(w or 400)
	self.h = math.floor(h or 300)
	self.iw = math.max(100, self.w - 16)
	self.ih = math.max(80, self.h - 32)
	self.ix = 8
	self.iy = 24
	self.display_x = 0
	self.display_y = 0
	self.font = core.display.newFont()
	self.font_h = 18
	self.font_w = 8
	self.font_bold = self.font
	self.key = KeyBindMock.new()
	self.mouse = RealMouse.new()
	self.uis = {}
	self.ui_by_ui = {}
end
local safe_pad_x = 20
function DialogBase:resize(w, h)
	-- Mirror real Dialog:resize() mobile safe-area clamping (pad_x=20 -> iw=270, pad_x=25 -> iw=260 at 320px)
	local rw = math.floor(w)
	local rh = math.floor(h)
	if is_mobile_flag then
		local max_w = math.max(240, safe_w - safe_pad_x * 2)
		local max_h = math.max(180, safe_h - 24)
		rw = math.min(rw, max_w)
		rh = math.min(rh, max_h)
	end
	self.w = rw
	self.h = rh
	self.iw = math.max(100, self.w - 10)
	self.ih = math.max(80, self.h - 28)
end
function DialogBase:loadUI(uis)
	self.uis = uis or {}
	self.ui_by_ui = {}
	for _, u in ipairs(self.uis) do
		if u.ui then
			local x = u.left
			if type(x) == "table" then x = (self.ui_by_ui[x] and (self.ui_by_ui[x].x + x.w)) or 0 end
			if not x and u.right then
				local r = type(u.right) == "table" and 0 or u.right
				x = self.iw - r - (u.ui.w or 0)
			end
			u.x = x or 0
			u.y = u.top or (u.bottom and (self.ih - u.bottom - (u.ui.h or 0))) or 0
			self.ui_by_ui[u.ui] = u
		end
	end
end
function DialogBase:setupUI() end
function DialogBase:mouseEvent() end
function DialogBase:setFocus(ui) self.focus_ui = ui and { ui = ui } or nil end
function DialogBase:updateTitle(t) self.title = t end
function DialogBase:triggerHook() end
function DialogBase:toggleDisplay(ui, show)
	if self.ui_by_ui[ui] then self.ui_by_ui[ui].hidden = not show end
	if ui then ui.hide = not show end
end
function DialogBase:simplePopup(title, text)
	local p = { _kind = "simplePopup", title = title, text = text }
	game:registerDialog(p)
	return p
end
function DialogBase:listPopup(title, text, list, w, h, fct)
	local p = { _kind = "listPopup", title = title, text = text, list = list, fct = fct }
	game:registerDialog(p)
	return p
end
function DialogBase:yesnoPopup(title, text, fct)
	local p = { _kind = "yesnoPopup", title = title, text = text, fct = fct }
	game:registerDialog(p)
	return p
end
package.loaded["engine.ui.Dialog"] = DialogBase

local function checkBarDisjoint(dlg, btns, tag)
	local rects = {}
	for _, b in ipairs(btns) do
		local entry = dlg.ui_by_ui[b]
		check(entry ~= nil, tag .. ": button registered in uis (" .. tostring(b.text) .. ")")
		if not entry.hidden then
			local x1 = entry.x
			local x2 = x1 + b.w
			rects[#rects + 1] = { x1 = x1, x2 = x2, name = b.text }
		end
	end
	table.sort(rects, function(a, b) return a.x1 < b.x1 end)
	check(rects[1].x1 >= 0 and rects[#rects].x2 <= dlg.iw,
		("%s: bar fits within [0, %d], got [%d, %d]"):format(tag, dlg.iw, rects[1].x1, rects[#rects].x2))
	for i = 1, #rects - 1 do
		check(rects[i].x2 <= rects[i + 1].x1,
			("%s: overlap between %s (%d..%d) and %s (%d..%d)"):format(
				tag, rects[i].name, rects[i].x1, rects[i].x2, rects[i + 1].name, rects[i + 1].x1, rects[i + 1].x2))
	end
end

local function makeTestObject(opts)
	local o = {
		name = opts.name or "Iron Sword",
		unid_name = opts.unid_name or "shiny longsword",
		identified = (opts.identified ~= false),
		subtype = opts.subtype or "longsword",
		type = opts.type or "weapon",
		slot = opts.slot,
		encumber = opts.encumber or 3,
		desc_calls = {},
	}
	function o:isIdentified() return self.identified end
	function o:getUnidentifiedName() return self.unid_name end
	function o:getName(t)
		if (t and t.force_id) or self.identified then
			return self.name
		end
		return self.unid_name
	end
	function o:getDisplayColor() return colors.WHITE end
	function o:forAllStack(fn) fn(self) end
	function o:wornInven() return self.slot end
	function o:canUseObject() return false end
	function o:getDesc(name_param, compare_with, never_compare, use_actor)
		self.desc_calls[#self.desc_calls + 1] = {
			force_compare = name_param and name_param.force_compare or false,
			compare_with = compare_with,
			never_compare = never_compare,
		}
		local tag = (name_param and name_param.force_compare and compare_with and #compare_with > 0) and "COMPARED" or "RAW"
		return _G.tstring{ self:getName() .. ":" .. tag }
	end
	return o
end

-- =========================================================================
-- 1. ShowInventory: mobile select-then-confirm, Compare toggle, non-equippable,
--    320x240 / 800x360 / 1280x800 zero-overlap, desktop unchanged
-- =========================================================================
local ShowInventory = require "mod.dialogs.ShowInventory"
local worn_sword = makeTestObject{ name = "Worn Steel Sword", slot = "MAINHAND" }
local bag_sword = makeTestObject{ name = "Voratun Longsword", slot = "MAINHAND" }
local bag_gem = makeTestObject{ name = "Ruby Gem", type = "gem", subtype = "gem", slot = nil }

local test_actor = {
	INVEN_INVEN = "INVEN",
	name = "Hero",
	player = true,
	level = 10,
	exp = 500,
	money = 42,
	unused_stats = 0,
	unused_talents = 0,
	unused_generics = 0,
	unused_talents_types = 0,
	hotkey = {},
	nb_hotkey_pages = 2,
	hotkey_page = 1,
	inven = {
		INVEN = { bag_sword, bag_gem },
		MAINHAND = { worn_sword, worn = true },
	},
	getInven = function(self, id) return self.inven[id] end,
	getEncumbrance = function() return 10 end,
	getMaxEncumbrance = function() return 100 end,
	getName = function(self) return self.name end,
	attr = function() return nil end,
	getExpChart = function() return 1000 end,
	getStr = function() return 20 end,
	getDex = function() return 15 end,
	getMag = function() return 12 end,
	getWil = function() return 14 end,
	getCun = function() return 11 end,
	getCon = function() return 18 end,
	toScreen = function() end,
	sortInven = function() end,
}
game.player = test_actor

is_mobile_flag = true
safe_w, safe_h = 800, 360
game.w, game.h = 800, 360
local picked_inv = nil
local si = ShowInventory.new("Choose Item", test_actor.inven.INVEN, nil, function(o, item) picked_inv = { o = o, item = item } end, test_actor)
game:registerDialog(si)

check(si.b_mobile_compare ~= nil and si.b_mobile_select ~= nil and si.b_mobile_cancel ~= nil,
	"1a: ShowInventory mobile creates Compare, Select, Cancel buttons")
check(si.mobile_compare == true and si.b_mobile_compare.text == "Compare: ON",
	"1b: ShowInventory mobile defaults to mobile_compare=true")
checkBarDisjoint(si, { si.b_mobile_compare, si.b_mobile_select, si.b_mobile_cancel }, "1c(ShowInventory 800x360)")

-- First tap via ListColumns click_select selects item and does NOT invoke action (Major-2)
local sword_entry = si.c_inven.c_inven.list[1]
si.c_inven.c_inven:simulateTap(1)
check(picked_inv == nil, "1d: first tap in ShowInventory mobile does NOT immediately invoke action")
check(si.b_mobile_select.disabled == false, "1e: Select button enabled after item selection")
local last_call = bag_sword.desc_calls[#bag_sword.desc_calls]
check(last_call and last_call.force_compare == true and last_call.compare_with and last_call.compare_with[1] == worn_sword,
	"1f: ShowInventory mobile passes force_compare=true and worn comparison target")
check(tostring(si.c_desc.last_text):find("COMPARED", 1, true) ~= nil, "1g: c_desc shows COMPARED desc")

-- Toggling Compare OFF invalidates cached item.desc and refreshes c_desc immediately
si.b_mobile_compare.fct()
check(si.mobile_compare == false and si.b_mobile_compare.text == "Compare: OFF",
	"1h: toggling Compare flips mobile_compare=false and updates button label")
check(tostring(si.c_desc.last_text):find("RAW", 1, true) ~= nil,
	"1i: toggling Compare OFF invalidates cached desc and shows RAW desc immediately")

-- Non-equippable item (Ruby Gem, wornInven()==nil) works cleanly with Compare ON
si.b_mobile_compare.fct() -- back ON
local gem_entry = si.c_inven.c_inven.list[2]
si:select(gem_entry, true)
check(tostring(si.c_desc.last_text):find("Ruby Gem:RAW", 1, true) ~= nil,
	"1j: non-equippable item renders cleanly without error when Compare is ON")

-- Second tap on same item confirms via click_select two-tap flow (Major-2)
si.c_inven.c_inven:simulateTap(2) -- 1st tap on gem -> selects only
check(picked_inv == nil, "1k0: first tap on second item does NOT invoke action")
si.c_inven.c_inven:simulateTap(2) -- 2nd tap on gem -> confirms!
check(picked_inv and picked_inv.o == bag_gem and not game:hasDialog(si),
	"1k1: second tap on same item in ShowInventory confirms and unregisters")

-- Tapping bottom Select button also confirms and unregisters dialog
picked_inv = nil
local si_btn = ShowInventory.new("Choose Item 2", test_actor.inven.INVEN, nil, function(o, item) picked_inv = { o = o, item = item } end, test_actor)
game:registerDialog(si_btn)
si_btn.c_inven.c_inven:simulateTap(1)
check(picked_inv == nil, "1k2: first tap on item 1 selects only")
si_btn.b_mobile_select.fct()
check(picked_inv and picked_inv.o == bag_sword and not game:hasDialog(si_btn),
	"1k: tapping Select invokes action and unregisters ShowInventory")

-- 320x240 compact + 480x360 + 1280x800 tablet zero-overlap
safe_w, safe_h = 320, 240
game.w, game.h = 320, 240
local si_320 = ShowInventory.new("Tiny", test_actor.inven.INVEN, nil, function() end, test_actor)
checkBarDisjoint(si_320, { si_320.b_mobile_compare, si_320.b_mobile_select, si_320.b_mobile_cancel }, "1l(ShowInventory 320x240)")
safe_w, safe_h = 480, 360
game.w, game.h = 480, 360
local si_480 = ShowInventory.new("Mid", test_actor.inven.INVEN, nil, function() end, test_actor)
checkBarDisjoint(si_480, { si_480.b_mobile_compare, si_480.b_mobile_select, si_480.b_mobile_cancel }, "1l2(ShowInventory 480x360)")
safe_w, safe_h = 1280, 800
game.w, game.h = 1280, 800
local si_1280 = ShowInventory.new("Tablet", test_actor.inven.INVEN, nil, function() end, test_actor)
checkBarDisjoint(si_1280, { si_1280.b_mobile_compare, si_1280.b_mobile_select, si_1280.b_mobile_cancel }, "1m(ShowInventory 1280x800)")

-- Desktop unchanged
is_mobile_flag = false
local desk_picked = nil
local si_desk = ShowInventory.new("Desktop", test_actor.inven.INVEN, nil, function(o) desk_picked = o end, test_actor)
check(si_desk.b_mobile_compare == nil and si_desk.b_mobile_select == nil,
	"1n: desktop ShowInventory creates no mobile buttons")
si_desk.c_inven.fct(si_desk.c_inven.c_inven.list[1], 1, "left", "button")
check(desk_picked == bag_sword, "1o: desktop ShowInventory single-click still invokes action immediately")

-- =========================================================================
-- 2. ShowEquipment & ShowEquipInven: Compare toggle, no self-to-self compare,
--    and ShowEquipInven direct Bind/Unbind Hotkey
-- =========================================================================
is_mobile_flag = true
safe_w, safe_h = 800, 360
game.w, game.h = 800, 360

local ring1 = makeTestObject{ name = "Gold Ring", slot = "FINGER" }
local ring2 = makeTestObject{ name = "Silver Ring", slot = "FINGER" }
test_actor.inven.FINGER = { ring1, ring2, worn = true }

local ShowEquipment = require "mod.dialogs.ShowEquipment"
local off_sword = makeTestObject{ name = "Off-Set Dagger", slot = "MAINHAND" }
test_actor.off_weapon_slots = false
test_actor.quickSwitchWeapons = function(self)
	self.off_weapon_slots = not self.off_weapon_slots
	if self.off_weapon_slots then
		self.inven.MAINHAND = { off_sword, worn = true }
	else
		self.inven.MAINHAND = { worn_sword, worn = true }
	end
end

local eq_picked = nil
local se = ShowEquipment.new("Pick Worn", test_actor, nil, function(o, inven, item) eq_picked = { o = o, inven = inven, item = item } end)
game:registerDialog(se)
check(se.b_mobile_compare ~= nil and se.b_mobile_select ~= nil and se.b_mobile_cancel ~= nil,
	"2a: ShowEquipment mobile creates Compare, Select, Cancel buttons")
check(se.cur_item and se.cur_item.object == worn_sword and se.c_desc.last_text ~= nil and se.b_mobile_select.disabled == false,
	"2a1: ShowEquipment mobile populates initial preview from c_doll:getItem() (Minor-Nit-1)")
checkBarDisjoint(se, { se.b_mobile_compare, se.b_mobile_select, se.b_mobile_cancel }, "2b(ShowEquipment 800x360)")

-- Selecting single worn sword must NOT self-compare and first tap must NOT fire action!
se.c_doll.fct({ object = worn_sword, inven = test_actor.inven.MAINHAND, item = 1 })
check(eq_picked == nil, "2c: ShowEquipment mobile first tap does NOT fire action")
local self_call = worn_sword.desc_calls[#worn_sword.desc_calls]
check(self_call and self_call.compare_with == nil and self_call.force_compare == false,
	"2d: ShowEquipment mobile NEVER self-compares a single worn item against itself")

-- B1: switchSets() invalidates old selection (re-selecting new set's item or nil if empty)
se:switchSets("off")
check(se.cur_item and se.cur_item.object == off_sword and se._mobile_tapped_item == nil,
	"2d1: B1 switchSets('off') replaces stale selection with active off-set item")
-- Switching to empty slot clears cur_item and disables b_mobile_select
local prev_mh = test_actor.inven.MAINHAND
test_actor.inven.MAINHAND = { worn = true }
se.c_doll._get_item_fn = function() return nil, nil, nil end
se:switchSets("main")
check(se.cur_item == nil and se.b_mobile_select.disabled == true and se.c_desc.last_text == nil,
	"2d2: B1 switchSets() with empty slot clears cur_item, disables Select, and erases desc")
se.c_doll._get_item_fn = nil
test_actor.inven.MAINHAND = prev_mh
test_actor.off_weapon_slots = false
test_actor.inven.MAINHAND = { worn_sword, worn = true }

-- B1: Revalidation guard in use() blocks stale item whose inven[item] ~= object
se.cur_item = { object = off_sword, inven = test_actor.inven.MAINHAND, item = 1 }
se:use(se.cur_item)
check(eq_picked == nil and se.cur_item == nil and se.b_mobile_select.disabled == true,
	"2d3: B1 ShowEquipment:use() rejects stale item where inven[item] ~= object")

-- Selecting ring1 (with distinct ring2 in FINGER) compares ONLY against ring2
se.c_doll.on_select(nil, test_actor.inven.FINGER, 1, ring1)
local ring_call = ring1.desc_calls[#ring1.desc_calls]
check(ring_call and ring_call.force_compare == true and ring_call.compare_with and #ring_call.compare_with == 1 and ring_call.compare_with[1] == ring2,
	"2e: ShowEquipment mobile compares worn ring against other distinct ring only")
-- M1: Compare toggle with production-faithful TextzoneList (erase preserves cur_item) MUST NOT blank desc!
se.b_mobile_compare.fct()
check(se.mobile_compare == false and se.c_desc.last_text ~= nil and tostring(se.c_desc.last_text):find("RAW", 1, true) ~= nil,
	"2f: M1 ShowEquipment Compare OFF switches to RAW desc without blanking (force=true)")
se.b_mobile_select.fct()
check(eq_picked and eq_picked.o == ring1 and eq_picked.inven == test_actor.inven.FINGER and not game:hasDialog(se),
	"2g: ShowEquipment Select confirms with (o, inven, item) and unregisters")

-- Major-2: ShowEquipment second tap on same item confirms cleanly
eq_picked = nil
local se2 = ShowEquipment.new("Pick Worn 2", test_actor, nil, function(o, inven, item) eq_picked = { o = o, inven = inven, item = item } end)
game:registerDialog(se2)
se2.c_doll.fct({ object = ring1, inven = test_actor.inven.FINGER, item = 1 }) -- 1st tap
check(eq_picked == nil, "2g1: ShowEquipment 1st tap on ring1 selects only")
se2.c_doll.fct({ object = ring1, inven = test_actor.inven.FINGER, item = 1 }) -- 2nd tap
check(eq_picked and eq_picked.o == ring1 and not game:hasDialog(se2),
	"2g2: ShowEquipment 2nd tap on ring1 confirms and unregisters")

-- ShowEquipInven: Compare toggle + Direct Bind/Unbind Hotkey
local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
local unid_wand = makeTestObject{ name = "Wand of Conjuration", unid_name = "elm wand", identified = false, type = "charm", slot = nil }
test_actor.inven.INVEN = { bag_sword, unid_wand }
local sei = ShowEquipInven.new("Inventory", test_actor, nil, function() end, nil, test_actor)
game:registerDialog(sei)
check(sei.b_mobile_compare ~= nil and sei.mobile_compare == true,
	"2h: ShowEquipInven mobile creates b_mobile_compare defaulting to true")

-- Select unworn sword -> compares against worn_sword; toggle Compare OFF -> RAW
sei:select({ object = bag_sword, inven = test_actor.INVEN_INVEN, item = 1 }, true)
check(tostring(sei.c_desc.last_text):find("COMPARED", 1, true) ~= nil,
	"2i: ShowEquipInven compares unworn item when mobile_compare=true")
sei.b_mobile_compare.fct()
check(sei.mobile_compare == false and tostring(sei.c_desc.last_text):find("RAW", 1, true) ~= nil,
	"2j: ShowEquipInven Compare OFF immediately refreshes to RAW desc")
sei.b_mobile_compare.fct() -- back ON

-- Worn single sword in ShowEquipInven must NOT self-compare
sei:select({ object = worn_sword, inven = test_actor.inven.MAINHAND, item = 1 }, true)
local sei_worn_call = worn_sword.desc_calls[#worn_sword.desc_calls]
check(sei_worn_call and sei_worn_call.compare_with == nil and sei_worn_call.force_compare == false,
	"2k: ShowEquipInven NEVER self-compares a single worn item")

-- M2: Direct Bind/Unbind Hotkey on unidentified item:
--     stores canonical force_id=true key ("Wand of Conjuration") matching Player:hotkeyInventory,
--     while displaying ONLY non-spoiler name ("elm wand") in title and confirmation popup!
sei:select({ object = unid_wand, inven = test_actor.INVEN_INVEN, item = 2 }, true)
registered_dialogs = {}
game.dialogs = registered_dialogs
sei:mobileMoreAction()
local more_popup = registered_dialogs[#registered_dialogs]
check(more_popup and more_popup._kind == "listPopup", "2l: More... opens listPopup for player item")
local bind_choice = nil
for _, it in ipairs(more_popup.list) do if it.bind_hotkey then bind_choice = it end end
check(bind_choice ~= nil, "2m: More... includes Bind to Hotkey for player item")
more_popup.fct(bind_choice)
local bind_dlg = sei._mobile_bind_dialog
check(bind_dlg and bind_dlg._slot_buttons and #bind_dlg._slot_buttons == 12,
	"2n: Bind to Hotkey opens 12-slot hotkey picker dialog")
check(tostring(bind_dlg.title):find("elm wand", 1, true) ~= nil and tostring(bind_dlg.title):find("Conjuration", 1, true) == nil,
	"2n1: M2 bind picker title shows non-spoiler unidentified name only")
registered_dialogs = {}
game.dialogs = registered_dialogs
bind_dlg._slot_buttons[3].fct()
check(test_actor.hotkey[3] and test_actor.hotkey[3][1] == "inventory" and test_actor.hotkey[3][2] == "Wand of Conjuration",
	"2o: M2 hotkey slot 3 stores canonical force_id=true key matching Player:hotkeyInventory")
local confirm_pop = registered_dialogs[#registered_dialogs]
check(confirm_pop and tostring(confirm_pop.text):find("Elm wand", 1, true) ~= nil and tostring(confirm_pop.text):find("Conjuration", 1, true) == nil,
	"2o1: M2 confirmation popup shows non-spoiler unidentified name only")

-- Re-opening More... now offers Unbind Hotkey -> clears slot 3
registered_dialogs = {}
game.dialogs = registered_dialogs
sei:mobileMoreAction()
local more_popup2 = registered_dialogs[#registered_dialogs]
local unbind_choice = nil
for _, it in ipairs(more_popup2.list) do if it.unbind_hotkey then unbind_choice = it end end
check(unbind_choice ~= nil, "2p: More... offers Unbind Hotkey once item is bound")
more_popup2.fct(unbind_choice)
check(test_actor.hotkey[3] == nil, "2q: Unbind Hotkey clears slot 3")

-- Non-player actor item must NEVER offer Bind or allow direct mobileUnbindItemHotkey (N2)
local npc_actor = {
	INVEN_INVEN = "INVEN",
	name = "Golem",
	player = false,
	hotkey = { [1] = { "inventory", "Voratun Longsword" } },
	inven = { INVEN = { bag_sword } },
	getInven = function(self, id) return self.inven[id] end,
	getEncumbrance = function() return 0 end,
	getMaxEncumbrance = function() return 100 end,
	getName = function(self) return self.name end,
	attr = function() return nil end,
}
local sei_npc = ShowEquipInven.new("Golem Bag", npc_actor, nil, function() end, nil, npc_actor)
check(sei_npc:_canMobileBindHotkey({ object = bag_sword, inven = npc_actor.INVEN_INVEN, item = 1 }) == false,
	"2r: non-player actor item is blocked from player hotkey binding")
check(sei_npc:mobileUnbindItemHotkey(bag_sword) == false and npc_actor.hotkey[1] ~= nil,
	"2s: N2 mobileUnbindItemHotkey rejects non-player actor")

-- R3: Display-name fallback NEVER leaks canonical force_id=true key when display name is nil
local nil_disp_obj = {
	getName = function(self, t)
		if t and t.force_id then return "Secret Artifact" end
		return nil
	end,
	getDesc = function() return _G.tstring{"desc"} end,
}
test_actor.inven.INVEN = { nil_disp_obj }
sei:select({ object = nil_disp_obj, inven = test_actor.INVEN_INVEN, item = 1 }, true)
sei:mobileBindHotkeyDialog({ object = nil_disp_obj, inven = test_actor.INVEN_INVEN, item = 1 })
check(sei._mobile_bind_dialog and tostring(sei._mobile_bind_dialog.title):find("Secret Artifact", 1, true) == nil
	and (tostring(sei._mobile_bind_dialog.title):find("Unidentified item", 1, true) ~= nil
		or tostring(sei._mobile_bind_dialog.title):find("Item", 1, true) ~= nil),
	"2t: R3 bind picker falls back safely and never leaks canonical force_id name")

-- R4: Two distinct unidentified items sharing identical visible name ("glowing potion"):
--     unbinding potion A must leave potion B's hotkey intact!
local pot_a = makeTestObject{ name = "Potion of Healing", unid_name = "glowing potion", identified = false }
local pot_b = makeTestObject{ name = "Potion of Speed", unid_name = "glowing potion", identified = false }
test_actor.hotkey[4] = { "inventory", "Potion of Healing" }
test_actor.hotkey[5] = { "inventory", "Potion of Speed" }
sei:mobileUnbindItemHotkey(pot_a)
check(test_actor.hotkey[4] == nil and test_actor.hotkey[5] and test_actor.hotkey[5][2] == "Potion of Speed",
	"2u: R4 unbinding one unidentified item leaves distinct same-appearance item's hotkey intact")
test_actor.hotkey[5] = nil
test_actor.inven.INVEN = { bag_sword, unid_wand }

-- =========================================================================
-- 3. Real Inventory + Real ImageList: Multi-select, "All" reset, overflow scroll/paging
-- =========================================================================
is_mobile_flag = true
package.loaded["engine.ui.ImageList"] = nil
package.loaded["engine.ui.Inventory"] = nil
local RealInventory = require "engine.ui.Inventory"

local w_obj = makeTestObject{ name = "Axe", type = "weapon", subtype = "battleaxe" }
local a_obj = makeTestObject{ name = "Helm", type = "armor", subtype = "head" }
local g_obj = makeTestObject{ name = "Diamond", type = "gem", subtype = "gem" }
local tabs_multi = {
	{ image = "all.png", kind = "all", filter = "all" },
	{ image = "wep.png", kind = "weapon", filter = function(o) return o.type == "weapon" end },
	{ image = "arm.png", kind = "armor", filter = function(o) return o.type == "armor" end },
	{ image = "gem.png", kind = "gem", filter = function(o) return o.type == "gem" end },
}
local inv_actor = { INVEN_INVEN = "INVEN", getInven = function() return { w_obj, a_obj, g_obj } end }
RealInventory._last_tabs = nil
local inv = RealInventory.new{ actor = inv_actor, inven = { w_obj, a_obj, g_obj }, width = 320, height = 260, tabslist = tabs_multi }

check(inv.b_mobile_multi ~= nil and inv.mobile_multi_select == false,
	"3a: Inventory mobile creates Multi toggle button defaulting to OFF")
-- Single-select weapon tab
inv.c_tabs.sel_j, inv.c_tabs.sel_i = 1, 2
inv.c_tabs:onUse("left")
check(#inv.inven_list == 1 and inv.inven_list[1].object == w_obj,
	"3b: normal single tap filters to weapons only")

-- Enable Multi mode -> tapping armor combines weapon + armor!
inv.b_mobile_multi.fct()
check(inv.mobile_multi_select == true and inv.c_tabs.mobile_multi_select == true,
	"3c: tapping Multi enables multi-select mode")
inv.c_tabs.sel_j, inv.c_tabs.sel_i = 1, 3
inv.c_tabs:onUse("left")
check(#inv.inven_list == 2, "3d: Multi mode combines weapon + armor categories (2 items)")

-- Tapping "All" tab resets filter to all 3 items and exits Multi mode cleanly
inv.c_tabs.sel_j, inv.c_tabs.sel_i = 1, 1
inv.c_tabs:onUse("left")
check(#inv.inven_list == 3 and inv.mobile_multi_select == false,
	"3e: tapping All resets filter to all 3 items and exits Multi mode cleanly")

-- Overflow tabs: 16 tabs in width=320, height=110 -> scrollbar + touchScroll + < > paging + findTouchTarget routing
local many_tabs = {}
for i = 1, 16 do
	many_tabs[i] = { image = "t" .. i .. ".png", kind = "k" .. i, filter = (i == 1) and "all" or function() return true end }
end
RealInventory._last_tabs = nil
local inv_ov = RealInventory.new{ actor = inv_actor, inven = { w_obj }, width = 320, height = 110, tabslist = many_tabs }
check(inv_ov.c_tabs and inv_ov.c_tabs.scrollbar ~= nil and inv_ov.c_tabs.scrollbar.max > 1,
	"3f: overflowing tabs create ImageList scrollbar with max > 1")
check(inv_ov.b_mobile_tabs_prev ~= nil and inv_ov.b_mobile_tabs_next ~= nil,
	"3g: overflowing tabs create mobile < and > paging buttons")
local old_scroll = inv_ov.c_tabs.scroll
inv_ov.b_mobile_tabs_next.fct()
check(inv_ov.c_tabs.scroll == old_scroll + 1, "3h: > paging button advances tab scroll row")
inv_ov.b_mobile_tabs_prev.fct()
check(inv_ov.c_tabs.scroll == old_scroll, "3i: < paging button returns tab scroll row")
inv_ov.c_tabs:touchScroll(-40)
check(inv_ov.c_tabs.scroll == old_scroll + 1, "3j: ImageList:touchScroll scrolls overflow tabs by touch drag")

local hit_tabs = inv_ov:findTouchTarget(10, 10)
local hit_list = inv_ov:findTouchTarget(10, inv_ov.c_tabs.h + 10)
check(hit_tabs and hit_tabs.widget == inv_ov.c_tabs and type(hit_tabs.touch_scroll) == "function",
	"3k: Inventory:findTouchTarget routes tab area touch to c_tabs")
check(hit_list and hit_list.widget == inv_ov.c_inven and type(hit_list.touch_scroll) == "function",
	"3l: Inventory:findTouchTarget routes list area touch to c_inven")

-- Desktop Inventory creates no mobile multi/paging controls
is_mobile_flag = false
local inv_desk = RealInventory.new{ actor = inv_actor, inven = { w_obj }, width = 320, height = 260, tabslist = tabs_multi }
check(inv_desk.b_mobile_multi == nil and inv_desk.b_mobile_tabs_next == nil,
	"3m: desktop Inventory creates no mobile tab controls")

-- =========================================================================
-- 4. CharacterSheet: mobile Dump (player-only) & always-accessible Levelup/Skill Tree
-- =========================================================================
package.loaded["mod.dialogs.Birther"] = {}
local CharacterSheet = require "mod.dialogs.CharacterSheet"
local orig_cs_draw = CharacterSheet.drawDialog
CharacterSheet.drawDialog = function(self) end

local dump_called = 0
local orig_cs_dump = CharacterSheet.dump
CharacterSheet.dump = function(self) dump_called = dump_called + 1 end

is_mobile_flag = true
safe_w, safe_h = 800, 360
game.w, game.h = 800, 360
test_actor.unused_stats = 0
test_actor.unused_talents = 0
test_actor.unused_generics = 0
test_actor.unused_talents_types = 0

local cs_zero = CharacterSheet.new(test_actor)
check(cs_zero.b_mobile_dump ~= nil, "4a: CharacterSheet mobile creates Dump button for player")
check(cs_zero.b_levelup ~= nil and not cs_zero.ui_by_ui[cs_zero.b_levelup].hidden,
	"4b: CharacterSheet mobile keeps Levelup/Skill Tree visible at 0 unused points for player")
check(cs_zero.b_levelup.text == "Skill Tree", "4c: button shows 'Skill Tree' when unused points == 0")
cs_zero.b_mobile_dump.fct()
check(dump_called == 1, "4d: tapping Dump calls self:dump()")
virtual_keys_triggered = {}
cs_zero.b_levelup.fct()
check(virtual_keys_triggered[#virtual_keys_triggered] == "LEVELUP",
	"4e: tapping Skill Tree triggers virtual LEVELUP bind")
checkBarDisjoint(cs_zero, { cs_zero.b_show_equipment, cs_zero.b_levelup, cs_zero.b_mobile_dump, cs_zero.b_talents_sorting, cs_zero.b_mobile_close },
	"4f(CharacterSheet 800x360)")

-- With unused points > 0 -> label is "Levelup"
test_actor.unused_talents = 1
local cs_pts = CharacterSheet.new(test_actor)
check(cs_pts.b_levelup.text == "Levelup", "4g: button shows 'Levelup' when unused points > 0")
test_actor.unused_talents = 0

-- 320x240 compact (real Dialog:resize -> iw=270 AND pad_x=25 -> iw=260), 480x360, & 1280x800 (Major-3/R2)
safe_w, safe_h = 320, 240
game.w, game.h = 320, 240
safe_pad_x = 20
local cs_320 = CharacterSheet.new(test_actor)
check(cs_320.b_levelup.text == "Talents", "4h: compact 320x240 uses short 'Talents' label")
checkBarDisjoint(cs_320, { cs_320.b_show_equipment, cs_320.b_levelup, cs_320.b_mobile_dump, cs_320.b_talents_sorting, cs_320.b_mobile_close },
	"4i(CharacterSheet 320x240 real iw=270)")

safe_pad_x = 25
local cs_260 = CharacterSheet.new(test_actor)
check(cs_260.iw == 260, "4i1: pad_x=25 produces iw=260 at 320px safe_w")
checkBarDisjoint(cs_260, { cs_260.b_show_equipment, cs_260.b_levelup, cs_260.b_mobile_dump, cs_260.b_talents_sorting, cs_260.b_mobile_close },
	"4i1(CharacterSheet 320x240 pad_x=25 iw=260)")
safe_pad_x = 20

safe_w, safe_h = 480, 360
game.w, game.h = 480, 360
local cs_480 = CharacterSheet.new(test_actor)
checkBarDisjoint(cs_480, { cs_480.b_show_equipment, cs_480.b_levelup, cs_480.b_mobile_dump, cs_480.b_talents_sorting, cs_480.b_mobile_close },
	"4i2(CharacterSheet 480x360)")

safe_w, safe_h = 1280, 800
game.w, game.h = 1280, 800
local cs_1280 = CharacterSheet.new(test_actor)
checkBarDisjoint(cs_1280, { cs_1280.b_show_equipment, cs_1280.b_levelup, cs_1280.b_mobile_dump, cs_1280.b_talents_sorting, cs_1280.b_mobile_close },
	"4j(CharacterSheet 1280x800)")

-- Major-1: no_levelup_access = 0 residual temp value MUST still show Levelup/Skill Tree; = 1 MUST hide it
local orig_attr = test_actor.attr
test_actor.no_levelup_access = 0
test_actor.attr = function(self, k) if k == "no_levelup_access" then return nil end return orig_attr(self, k) end
local cs_resid0 = CharacterSheet.new(test_actor)
check(not cs_resid0.ui_by_ui[cs_resid0.b_levelup].hidden,
	"4j1: Major-1 residual no_levelup_access=0 does NOT hide Levelup/Skill Tree")
test_actor.no_levelup_access = 1
test_actor.attr = function(self, k) if k == "no_levelup_access" then return 1 end return orig_attr(self, k) end
local cs_blocked = CharacterSheet.new(test_actor)
check(cs_blocked.ui_by_ui[cs_blocked.b_levelup].hidden == true,
	"4j2: Major-1 active no_levelup_access=1 hides Levelup/Skill Tree")
test_actor.no_levelup_access = nil
test_actor.attr = orig_attr

-- N4: dump() with fs.open returning nil shows error popup instead of crashing
CharacterSheet.dump = orig_cs_dump
_G.fs = { mkdir = function() end, open = function() return nil end }
registered_dialogs = {}
game.dialogs = registered_dialogs
local ok_dump_err, err_dump = pcall(function() cs_zero:dump() end)
check(ok_dump_err and #registered_dialogs == 1 and registered_dialogs[1]._kind == "simplePopup",
	"4j3: N4 CharacterSheet:dump() handles fs.open()==nil cleanly: " .. tostring(err_dump))
CharacterSheet.dump = function(self) dump_called = dump_called + 1 end

-- Non-player NPC inspection: NO Dump button, Levelup hidden!
local npc_sheet_actor = table.clone(test_actor)
npc_sheet_actor.player = false
local cs_npc = CharacterSheet.new(npc_sheet_actor)
check(cs_npc.b_mobile_dump == nil and cs_npc.ui_by_ui[cs_npc.b_levelup].hidden == true,
	"4k: CharacterSheet mobile hides Dump and Levelup when inspecting non-player actor")

-- Desktop CharacterSheet unchanged: no b_mobile_dump, b_levelup hidden at 0 points
is_mobile_flag = false
local cs_desk = CharacterSheet.new(test_actor)
check(cs_desk.b_mobile_dump == nil and cs_desk.ui_by_ui[cs_desk.b_levelup].hidden == true,
	"4l: desktop CharacterSheet has no Dump button and hides Levelup at 0 unused points")

CharacterSheet.drawDialog = orig_cs_draw
CharacterSheet.dump = orig_cs_dump

-- =========================================================================
-- 5. ShowChatLog: motion + button path pcall safety on throwing entity
-- =========================================================================
is_mobile_flag = true
local ShowChatLog = require "mod.dialogs.ShowChatLog"
local scl = setmetatable({ font_h = 16, iy = 0, ih = 380, dlist = {} }, { __index = ShowChatLog })
local bad_tt = {
	tooltip = function() error("corrupt tooltip") end,
	getEntityKind = function() error("corrupt kind") end,
	getName = function() error("corrupt name") end,
}
local bad_kind_good_tt = {
	tooltip = function() return _G.tstring{ "Partial Tooltip" } end,
	getEntityKind = function() error("corrupt kind") end,
	getName = function() return "Partial" end,
}
scl.dlist = { { dh = 0, d = { dduids = { [bad_tt] = true, [bad_kind_good_tt] = true } } } }

local ok_motion, err_motion = pcall(function()
	scl:mouseEvent("none", 10, 5, nil, nil, 10, 5, "motion")
end)
check(ok_motion, "5a: ShowChatLog motion handler catches throwing tooltip/getEntityKind: " .. tostring(err_motion))

local ok_btn, err_btn = pcall(function()
	scl:mouseEvent("left", 10, 5, nil, nil, 10, 5, "button")
end)
check(ok_btn, "5b: ShowChatLog button handler catches throwing getEntityKind/getName: " .. tostring(err_btn))

-- N5: desktop right-click on malformed throwing entity is also caught via pcall
is_mobile_flag = false
local ok_rbtn, err_rbtn = pcall(function()
	scl:mouseEvent("right", 10, 5, nil, nil, 10, 5, "button")
end)
check(ok_rbtn, "5c: N5 ShowChatLog desktop right-click catches throwing getEntityKind: " .. tostring(err_rbtn))

-- =========================================================================
-- 6. R1: Real production ListColumns.lua click_select stale-index protection
-- =========================================================================
do
	is_mobile_flag = true
	local orig_lc_mod = package.loaded["engine.ui.ListColumns"]
	package.loaded["engine.ui.ListColumns"] = nil
	util.minBound = function(v, lo, hi)
		if v < lo then return lo elseif v > hi then return hi else return v end
	end
	local RealListColumns = require "engine.ui.ListColumns"

	local item_a = { name = "Item A", object = { id = "A" }, h = 36 }
	local item_b = { name = "Item B", object = { id = "B" }, h = 36 }
	local used_items = {}
	local lc
	lc = setmetatable({
		w = 240, h = 200, fh = 24, row_height = 24,
		click_select = true,
		list = { item_a, item_b },
		columns = { { name = "Name", width = 100, display_prop = "name" } },
		sel = 1, prev_sel = 0, prevrow = 0,
		max_h = 100, max_h_columns = 24,
		mouse = RealMouse.new(),
		key = KeyBindMock.new(),
		font = core.display.newFont(),
		font_h = 18,
		selectColumn = function() end,
		generateRow = function(self, row) row.h = 36 end,
		rowAtY = function() return 1 end,
		onSelect = function() end,
		sound = function() end,
		fct = function(item)
			used_items[#used_items + 1] = item.object.id
			-- Simulate consuming item_a so item_b shifts into row 1!
			if item == item_a then
				lc:setList({ item_b }, true)
			end
		end,
	}, { __index = RealListColumns })
	lc:setupInput()

	-- Scenario A: Tap row 1 (item_a) -> setList shifts item_b into row 1 -> first tap on item_b MUST NOT fire fct!
	lc.mouse:receiveMouse("left", 10, 40, true)
	check(#used_items == 0 and lc.prevclick == 1 and lc.prevclick_item == item_a.object,
		"6a: R1 first tap on row 1 arms prevclick_item=item_a without firing fct")
	lc:setList({ item_b }, true)
	check(lc.prevclick == nil and lc.prevclick_item == nil,
		"6b: R1 setList() clears both prevclick and prevclick_item")
	lc.mouse:receiveMouse("left", 10, 40, true)
	check(#used_items == 0 and lc.prevclick == 1 and lc.prevclick_item == item_b.object,
		"6c: R1 first tap on shifted item_b at row 1 selects only (no accidental confirm)")
	lc.mouse:receiveMouse("left", 10, 40, true)
	check(#used_items == 1 and used_items[1] == "B",
		"6d: R1 second tap on item_b confirms cleanly")

	-- Scenario B: Double-tap item_a where fct consumes item_a and calls setList({item_b}):
	--             mouse handler must NOT re-arm prevclick=1 after onUse returns!
	used_items = {}
	lc:setList({ item_a, item_b }, true)
	lc.mouse:receiveMouse("left", 10, 40, true) -- 1st tap on item_a
	lc.mouse:receiveMouse("left", 10, 40, true) -- 2nd tap -> consumes item_a -> shifts item_b to row 1
	check(#used_items == 1 and used_items[1] == "A" and lc.prevclick == nil and lc.prevclick_item == nil,
		"6e: R1 double-tap consuming item_a leaves prevclick cleared (never re-armed onto shifted item_b)")
	lc.mouse:receiveMouse("left", 10, 40, true) -- 1st tap on shifted item_b
	check(#used_items == 1, "6f: R1 first tap on shifted item_b after consume does NOT accidentally confirm")

	package.loaded["engine.ui.ListColumns"] = orig_lc_mod
end

print(("mobile_dialog_keys_66_test: ALL %d CHECKS PASSED"):format(passed))
