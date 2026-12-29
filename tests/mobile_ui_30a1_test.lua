-- Pure LuaJIT unit tests for Batch 30a-1:
--   - LevelupDialog (mobile layout, select-only, +/-/Unlock/Confirm/Cancel, boundary disable, PC isolation)
--   - ShowEquipInven (mobile layout, select-only, dynamic primary action, More..., Drop, force_compare, identity revalidation, PC isolation)
--   - ShowPickupFloor (mobile layout, select-only, Pick Up / Pick Up All, identity revalidation, PC isolation)
--   - ShowStore (mobile layout, select-only, dynamic Buy/Sell, identity revalidation, PC isolation)
--   - Dropdown (mobile safe-area height clamp)
-- Run with: /usr/bin/luajit tests/mobile_ui_30a1_test.lua

package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f, err = loadfile(path)
		if f then return f end
		return "\n\tno file '" .. path .. "'"
	end
end)

local passed, failed = 0, 0
local real_os_exit = os.exit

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

-- Globals & mocks
_G._t = function(s) return s end
_G.rng = {}
_G.util = {}
_G.engine = { interface = {}, Birther = { birth_descriptor_def = {} } }
_G.mod = { class = { interface = { TooltipsData = {} } } }
_G.fs = { exists = function() return false end }
_G.profile = { auth = false, mod = {} }
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 100, b = 100 },
	LIGHT_BLUE = { r = 100, g = 180, b = 255 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
	dummy_lpeg_mt[op] = dummy_pat
end
_G.lpeg = setmetatable({}, { __index = function() return dummy_pat end })
package.loaded["lpeg"] = _G.lpeg

-- Minimal tstring & string helpers
local tstring_mt = {}
tstring_mt.__index = tstring_mt
function tstring_mt:add(...) return self end
function tstring_mt:merge(...) return self end
function tstring_mt:tokenize(...) return self end
function tstring_mt:diffWith(...) return self end
function tstring_mt:toString() return self._str or "" end
function _G.tstring(t)
	local s = ""
	if type(t) == "table" then
		for _, v in ipairs(t) do
			if type(v) == "string" then s = s .. v end
		end
	elseif type(t) == "string" then
		s = t
	end
	return setmetatable({ _str = s }, tstring_mt)
end
function string.toTString(s) return _G.tstring(tostring(s)) end
function string.tformat(s, ...) return string.format(s, ...) end
function string.capitalize(s) return s:sub(1,1):upper() .. s:sub(2) end
function string.removeColorCodes(s) return s:gsub("#[^#]*#", "") end

local mock_mobile = true
local mock_scale = 2.625
local mock_zoom = 1.40
local mock_safe = { x = 87, y = 90, w = 1572, h = 621, l = 87, t = 90, r = 55, b = 60 }
local mock_win_w, mock_win_h = 1714, 771

local font_mt = { __index = {} }
local function make_font(h, cw)
	h = h or 20
	cw = cw or 9
	return setmetatable({
		size = function(_, s) return #(tostring(s or "")) * cw, h end,
		lineSkip = function() return h end,
		height = function() return h end,
		setStyle = function() end,
		draw = function(_, text)
			local w = #(tostring(text or "")) * cw
			return { { _tex = { toScreenFull = function() end, toScreenPrecise = function() end }, w = w, h = h, _tex_w = math.max(1, w), _tex_h = h } }, 1, w
		end,
	}, font_mt)
end

local surface_mt = { __index = {} }
local function make_surface(w, h)
	w, h = w or 16, h or 16
	return setmetatable({
		alpha = function() end,
		getSize = function() return w, h end,
		erase = function() end,
		updateTexture = function() end,
		glTexture = function()
			return { toScreenFull = function() end, toScreenPrecise = function() end }, w, h, 1, 1, w, h
		end,
	}, surface_mt)
end

_G.config = { settings = { screen_zoom = mock_zoom, mobile_ui = true, tome = {} } }
_G.core = {
	game = {
		getPlatform = function() return mock_mobile and "Android" or "Linux" end,
		getTime = function() return 1000 end,
		exit_engine = function(c) real_os_exit(c or 0) end,
	},
	display = {
		getSafeArea = function()
			return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h,
				mock_safe.l, mock_safe.t, mock_safe.r, mock_safe.b
		end,
		getDisplayScale = function() return mock_scale end,
		size = function() return mock_win_w, mock_win_h, true, false, 2400, 1080 end,
		newFont = function(_, size) return make_font(size or 20, math.floor((size or 20) * 0.5)) end,
		loadImage = function() return make_surface(16, 16) end,
		newSurface = function(w, h) return make_surface(w, h) end,
		glScissor = function() end,
		drawQuad = function() end,
		FBOActive = function() return false end,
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
		set = function() end,
		touchCapable = function() return mock_mobile end,
	},
}
setmetatable(_G.core, { __index = function(t, k) local v = {}; rawset(t, k, v); return v end })

dofile("game/engines/default/engine/utils.lua")
require "engine.class"
_G.core.display.newFont = function(_, size) return make_font(size or 20, math.floor((size or 20) * 0.5)) end

-- Stub dependencies
package.loaded["engine.FontPackage"] = { getFont = function() return "default.ttf", 18 end }
package.loaded["engine.DamageType"] = {}
package.loaded["mod.class.interface.TooltipsData"] = _G.mod.class.interface.TooltipsData
package.loaded["engine.Tiles"] = {
	new = function()
		return { loadImage = function() return make_surface(32, 32) end }
	end,
}
package.loaded["engine.Map"] = {
	tiles = { loadImage = function() return make_surface(16, 16) end },
}
_G.engine.Entity = {
	new = function(t)
		t = t or {}
		t.getMapObjects = function() end
		t.toScreen = function() end
		return t
	end,
}
package.loaded["engine.Entity"] = _G.engine.Entity
_G.engine.interface.PlayerHotkeys = { bindAllHotkeys = function() end }

local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new()
	return setmetatable({ virtuals = {}, commands = {}, triggered = {}, _LCTRL = 1, _RCTRL = 2 }, KeyBindMock)
end
function KeyBindMock:reset() self.virtuals = {}; self.commands = {} end
function KeyBindMock:setCurrent() end
function KeyBindMock:unicodeInput() end
function KeyBindMock:addBind(n, fn) self.virtuals[n] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:triggerVirtual(n)
	self.triggered[#self.triggered + 1] = n
	if type(self.virtuals[n]) == "function" then return self.virtuals[n]() end
end
package.loaded["engine.KeyBind"] = KeyBindMock
_G.engine.KeyBind = KeyBindMock

local Mouse = require "engine.Mouse"
local Base = require "engine.ui.Base"
Base.sound = function() end
Base.ui_conf = {
	dark = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
	simple = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
}
Base.font = make_font(20, 9)
Base.font_h = 20
Base.font_bold = make_font(22, 10)
Base.font_bold_h = 22
Base.font_mono = make_font(20, 10)
Base.font_mono_w = 10
Base.font_mono_h = 20
Base.getUITexture = function() return { t = { toScreenFull = function() end }, w = 16, h = 16, tw = 16, th = 16 } end
Base.makeFrame = function(_, _, w, h)
	local b = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 }
	return { w = w or 10, h = h or 10, b2 = b, b4 = b, b6 = b, b8 = b, b1 = b, b3 = b, b7 = b, b9 = b, b5 = b, ox1 = 0, ox2 = 0, oy1 = 0, oy2 = 0 }
end
Base.drawFrame = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	return { t = { toScreenFull = function() end }, w = math.min(tw, w or tw), h = th, tw = math.max(1, tw), th = math.max(1, th) }
end
Base.textureToScreen = function() end

-- Stub lightweight UI elements that aren't under test
local SliderMock = {}
SliderMock.__index = SliderMock
function SliderMock.new(t) return setmetatable({ w = 12, h = t.size or 100, size = t.size or 100, max = t.max or 0, pos = 0, sel = { w = 12, h = 12 } }, SliderMock) end
function SliderMock:display() end
package.loaded["engine.ui.Slider"] = SliderMock

local SepMock = {}
SepMock.__index = SepMock
function SepMock.new(t)
	local is_h = (t.dir == "horizontal")
	return setmetatable({ w = is_h and 4 or (t.size or 10), h = is_h and (t.size or 10) or 4, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end }, SepMock)
end
package.loaded["engine.ui.Separator"] = SepMock

local EmptyMock = {}
EmptyMock.__index = EmptyMock
function EmptyMock.new(t) return setmetatable({ w = t.width or 0, h = t.height or 0, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end }, EmptyMock) end
package.loaded["engine.ui.Empty"] = EmptyMock

local TabMock = {}
TabMock.__index = TabMock
function TabMock.new(t) return setmetatable({ w = 80, h = 32, selected = t.default, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end }, TabMock) end
package.loaded["engine.ui.Tab"] = TabMock

local CheckboxMock = {}
CheckboxMock.__index = CheckboxMock
function CheckboxMock.new(t)
	return setmetatable({ w = 140, h = 32, checked = t.default, on_change = t.on_change, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end }, CheckboxMock)
end
package.loaded["engine.ui.Checkbox"] = CheckboxMock

local StatusBoxMock = {}
StatusBoxMock.__index = StatusBoxMock
function StatusBoxMock.new(t)
	return setmetatable({ w = t.width or 200, h = 24, mouse = Mouse.new(), key = KeyBindMock.new(), setTextColor = function(s, m) s.last_msg = m end, display = function() end }, StatusBoxMock)
end
package.loaded["mod.dialogs.elements.StatusBox"] = StatusBoxMock

local TextzoneMock = {}
TextzoneMock.__index = TextzoneMock
function TextzoneMock.new(t)
	return setmetatable({ w = t.width or 100, h = t.height or 30, text = t.text or "", mouse = Mouse.new(), key = KeyBindMock.new(), generate = function() end, display = function() end }, TextzoneMock)
end
package.loaded["engine.ui.Textzone"] = TextzoneMock

local UIContainerMock = {}
UIContainerMock.__index = UIContainerMock
function UIContainerMock.new(t) return setmetatable({ w = t.width or 100, h = t.height or 100, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end }, UIContainerMock) end
package.loaded["engine.ui.UIContainer"] = UIContainerMock

-- Mock GetQuantity
local last_get_qty = nil
package.loaded["engine.dialogs.GetQuantity"] = {
	new = function(title, prompt, default, max, fct, min)
		last_get_qty = { title = title, default = default, max = max, min = min, fct = fct }
		return last_get_qty
	end,
}

-- Faithful ListColumnsMock for Inventory & ShowPickupFloor:
-- replicates setList() resetting prev_sel = 0 and display() firing onSelect() when prev_sel ~= sel and not click_select.
local ListColumnsMock = {}
ListColumnsMock.__index = ListColumnsMock
function ListColumnsMock.new(t)
	local o = setmetatable({
		w = t.width or 200, h = t.height or 200, list = t.list or {}, sel = 1,
		prev_sel = 0, prevrow = 0, click_select = t.click_select, delay = t.delay,
		fct = t.fct, on_select = t.select, scrollbar = t.scrollbar and SliderMock.new{size=t.height} or nil,
		mouse = Mouse.new(), key = KeyBindMock.new(),
		on_select_count = 0,
	}, ListColumnsMock)
	return o
end
function ListColumnsMock:setList(list)
	self.list = list or {}
	if #self.list > 0 then
		self.sel = util.minBound(self.sel, 1, #self.list)
	else
		self.sel = 1
	end
	self.prevrow = 0
	self.prev_sel = 0
end
function ListColumnsMock:onSelect()
	if self.only_display then return end
	local row = self.list[self.sel]
	if not row then return end
	self.on_select_count = self.on_select_count + 1
	if self.on_select then self.on_select(row, self.sel) end
end
function ListColumnsMock:display()
	if not self.delay and self.prev_sel ~= self.sel then
		self.prev_sel = self.sel
		if not self.click_select then self:onSelect() end
	end
end
function ListColumnsMock:touchScroll(dy)
	if self.scrollbar then self.scrollbar.pos = math.max(0, (self.scrollbar.pos or 0) - (dy or 0)) end
end
package.loaded["engine.ui.ListColumns"] = ListColumnsMock

-- Mock EquipDoll for ShowEquipInven (supports configurable natural size for N109)
local mock_doll_nat_w, mock_doll_nat_h = 388, 532
local EquipDollMock = {}
EquipDollMock.__index = EquipDollMock
function EquipDollMock.new(t)
	local sc = t.scale or 1
	local nw = (t.equipdoll and t.equipdoll._nat_w) or mock_doll_nat_w
	local nh = (t.equipdoll and t.equipdoll._nat_h) or mock_doll_nat_h
	local o = setmetatable({
		w = math.floor(nw * sc), h = math.floor(nh * sc), scale = sc,
		actor = t.actor, fct = t.fct, on_select = t.on_select,
		drag_enable = t.drag_enable, uis = {},
		mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end,
	}, EquipDollMock)
	return o
end
function EquipDollMock:getItem() return nil end
package.loaded["engine.ui.EquipDoll"] = EquipDollMock

-- Minimal real modules under test
local Button = require "engine.ui.Button"
local TextzoneList = require "engine.ui.TextzoneList"
local Inventory = require "engine.ui.Inventory"
local List = require "engine.ui.List"
local Dialog = require "engine.ui.Dialog"
Dialog.generate = function(self) self.mouse = self.mouse or Mouse.new() end
Dialog.loadUI = function(self, uis)
	self.uis = {}
	for i, u in ipairs(uis) do
		self.uis[i] = { ui = u.ui, x = u.left or 0, y = u.top or 0, spec = u }
	end
end
Dialog.setupUI = function(self) end
Dialog.setFocus = function(self, ui) self.focus_ui = { ui = ui } end
Dialog.toggleDisplay = function() end
Dialog.replaceUI = function(self, old, new)
	for _, u in ipairs(self.uis) do if u.ui == old then u.ui = new end end
end
Dialog.triggerHook = function() end
Dialog.updateTitle = function(self, t) self.title = t end
Dialog.simplePopup = function(self, title, msg) self._last_popup = { title = title, msg = msg } end
Dialog.simpleLongPopup = function(self, title, msg) self._last_popup = { title = title, msg = msg } end
local last_yesno = nil
local last_yesno_long = nil
Dialog.yesnoPopup = function(self, title, msg, fct)
	last_yesno = { title = title, msg = msg, fct = fct }
	self._last_yn = last_yesno
end
Dialog.yesnoLongPopup = function(self, title, msg, w, fct)
	last_yesno_long = { title = title, msg = msg, w = w, fct = fct }
	self._last_ynl = last_yesno_long
end
Dialog.yesnocancelPopup = function(self, title, msg, fct) self._last_ync = { title = title, msg = msg, fct = fct } end
Dialog.makeKeyChar = function(_, i) return string.char(string.byte('a') + (i - 1)) end

local Dropdown = require "engine.ui.Dropdown"
local TalentTrees = require "mod.dialogs.elements.TalentTrees"
local LevelupDialog = require "mod.dialogs.LevelupDialog"
local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
local ShowPickupFloor = require "mod.dialogs.ShowPickupFloor"
local ShowStore = require "mod.dialogs.ShowStore"

local function reset_game(overrides)
	local g = {
		w = mock_win_w, h = mock_win_h,
		registered = {}, unregistered = {},
		tooltip = { max = 300, w = 300, empty = true, locked = false },
		uiset = { hotkeys_display_icons = { tiles = {} } },
		registerDialog = function(s, d) s.registered[#s.registered + 1] = d end,
		unregisterDialog = function(s, d) s.unregistered[#s.unregistered + 1] = d end,
		tooltipDisplayAtMap = function(s, x, y, str) s.last_tooltip = { x = x, y = y, str = str } end,
		onTickEnd = function(_, fn) fn() end,
		log = function() end,
		logPlayer = function() end,
		level = { map = { updateMap = function() end, getObject = function() return nil end } },
	}
	for k, v in pairs(overrides or {}) do g[k] = v end
	_G.game = g
	return g
end

local function make_obj(name, opts)
	opts = opts or {}
	local o = {
		name = name,
		subtype = opts.subtype or "misc",
		type = opts.type or "misc",
		encumber = opts.encumber or 1,
		wielded = opts.wielded or false,
		tagged = opts.tagged or false,
		__tagged = opts.tagged or false,
		plot = opts.plot or false,
		no_drop = opts.no_drop or false,
		__transmo = opts.transmo or false,
		_slot = opts.slot,
		_usable = opts.usable or false,
		_count = opts.count or 1,
		last_desc_calls = {},
	}
	function o:getName() return self.name end
	function o:isIdentified() return opts.identified ~= false end
	function o:getDisplayColor() return { 255, 255, 255 } end
	function o:forAllStack(fn) fn(self) end
	function o:wornInven() return self._slot end
	function o:canUseObject() return self._usable end
	function o:getNumber() return self._count end
	function o:toScreen() end
	function o:getDesc(name_param, compare_with)
		self.last_desc_calls[#self.last_desc_calls + 1] = { name_param = name_param, compare_with = compare_with }
		return tstring{"Desc: " .. self.name}
	end
	return o
end

-- =========================================================================
-- 1. LevelupDialog: mobile controls, select-only, +/-/Unlock/Confirm/Cancel
-- =========================================================================
test("LevelupDialog: mobile +/-/Unlock/Confirm/Cancel & select-only; PC unchanged", function()
	local function make_actor()
		local a = {
			uid = 1, name = "Hero", level = 1, player = true,
			unused_stats = 2, unused_talents = 1, unused_generics = 1, unused_talents_types = 1, unused_prodigies = 0,
			inscriptions_slots_added = 2,
			STAT_STR = 1, STAT_DEX = 2, STAT_CON = 3, STAT_MAG = 4, STAT_WIL = 5, STAT_CUN = 6,
			stats = { [1]=10, [2]=10, [3]=10, [4]=10, [5]=10, [6]=10 },
			stats_def = {
				[1]={name="Strength", description="STR"}, [2]={name="Dexterity", description="DEX"},
				[3]={name="Constitution", description="CON"}, [4]={name="Magic", description="MAG"},
				[5]={name="Willpower", description="WIL"}, [6]={name="Cunning", description="CUN"},
			},
			inc_resource_multi = {},
			talents = { T_SLASH = 1 },
			talents_types = { ["technique/combat"] = true, ["technique/locked"] = false, ["cunning/survival"] = true },
			__hidden_talent_types = {},
			__increased_talent_types = {},
			last_learnt_talents = { class = {}, generic = {} },
			mastery = { ["technique/combat"] = 1.0, ["technique/locked"] = 1.0, ["cunning/survival"] = 1.0 },
		}
		local t_slash = { id="T_SLASH", name="Slash", points=5, type={"technique/combat", 1}, generic=false, display_entity=engine.Entity.new{image="slash.png"} }
		local t_hide = { id="T_HIDE", name="Hide", points=5, type={"cunning/survival", 1}, generic=true, display_entity=engine.Entity.new{image="hide.png"} }
		a.talents_def = { T_SLASH = t_slash, T_HIDE = t_hide }
		a.talents_types_def = {
			[1] = { type="technique/combat", name="Combat", generic=false, description="desc", talents={ t_slash } },
			[2] = { type="technique/locked", name="Locked", generic=false, description="desc", talents={} },
			[3] = { type="cunning/survival", name="Survival", generic=true, description="desc", talents={ t_hide } },
			["technique/combat"] = nil, ["technique/locked"] = nil, ["cunning/survival"] = nil,
		}
		a.talents_types_def["technique/combat"] = a.talents_types_def[1]
		a.talents_types_def["technique/locked"] = a.talents_types_def[2]
		a.talents_types_def["cunning/survival"] = a.talents_types_def[3]
		function a:getName() return self.name end
		function a:getStat(sid) return self.stats[sid] end
		function a:isStatMax() return false end
		function a:incStat(sid, v) self.stats[sid] = self.stats[sid] + v end
		function a:knowTalentType(tt) return self.talents_types[tt] == true end
		function a:learnTalentType(tt) self.talents_types[tt] = true end
		function a:unlearnTalentType(tt) self.talents_types[tt] = false end
		function a:getTalentTypeMastery(tt) return self.mastery[tt] or 1.0 end
		function a:setTalentTypeMastery(tt, v) self.mastery[tt] = v end
		function a:getTalentTypeFrom(tt) return self.talents_types_def[tt] end
		function a:getTalentFromId(tid) return self.talents_def[tid] end
		function a:knowTalent(tid) return (self.talents[tid] or 0) > 0 end
		function a:getTalentLevelRaw(tid) return self.talents[tid] or 0 end
		function a:getTalentLevel(tid) return self.talents[tid] or 0 end
		function a:alterTalentLevelRaw(_, v) return v end
		function a:canLearnTalent(t) return self:knowTalentType(t.type[1]) end
		function a:learnTalent(tid, _, _, opts)
			self.talents[tid] = (self.talents[tid] or 0) + 1
			if not (opts and opts.no_unlearn) then
				local lst = self.talents_def[tid].generic and self.last_learnt_talents.generic or self.last_learnt_talents.class
				lst[#lst + 1] = tid
			end
		end
		function a:unlearnTalent(tid) self.talents[tid] = math.max(0, (self.talents[tid] or 0) - 1) end
		function a:lastLearntTalentsMax() return 4 end
		function a:capLastLearntTalents() end
		function a:getTalentReqDesc() return tstring{"Req"} end
		function a:getTalentFullDescription() return tstring{"Full"} end
		function a:udpateSustains() return {} end
		function a:removeAllMOs() end
		function a:clone()
			local c = make_actor()
			c.unused_stats, c.unused_talents, c.unused_generics, c.unused_talents_types = self.unused_stats, self.unused_talents, self.unused_generics, self.unused_talents_types
			for k, v in pairs(self.stats) do c.stats[k] = v end
			for k, v in pairs(self.talents) do c.talents[k] = v end
			for k, v in pairs(self.talents_types) do c.talents_types[k] = v end
			for k, v in pairs(self.__increased_talent_types) do c.__increased_talent_types[k] = v end
			return c
		end
		function a:replaceWith(b)
			self.unused_stats, self.unused_talents, self.unused_generics, self.unused_talents_types = b.unused_stats, b.unused_talents, b.unused_generics, b.unused_talents_types
			for k, v in pairs(b.stats) do self.stats[k] = v end
			for k, v in pairs(b.talents) do self.talents[k] = v end
			for k, v in pairs(b.talents_types) do self.talents_types[k] = v end
			self.__increased_talent_types = {}
			for k, v in pairs(b.__increased_talent_types) do self.__increased_talent_types[k] = v end
		end
		return a
	end

	mock_mobile = true
	config.settings.mobile_ui = true
	local g = reset_game()
	local actor = make_actor()
	local finished = false
	local d = LevelupDialog.new(actor, function() finished = true end)

	assert_true(d.is_mobile, "mobile mode active")
	assert_true(d.b_mobile_minus.h >= util.dp(34), "minus button >= dp(34)")
	assert_true(d.b_mobile_primary.h >= util.dp(34), "primary button >= dp(34)")
	assert_eq(d.b_mobile_plus, d.b_mobile_primary, "b_mobile_plus aliases merged contextual primary button")
	assert_eq(d.b_mobile_unlock, nil, "separate b_mobile_unlock merged into contextual primary button")
	assert_true(d.b_mobile_detail.h >= util.dp(34), "detail button >= dp(34)")
	assert_true(d.b_mobile_confirm.h >= util.dp(34), "confirm button >= dp(34)")
	assert_true(d.b_mobile_cancel.h >= util.dp(34), "cancel button >= dp(34)")
	assert_true(d.b_mobile_minus.disabled, "minus disabled initially")
	assert_true(d.b_mobile_primary.disabled, "primary disabled initially")
	assert_true(d.c_stat.select_only, "c_stat is select_only on mobile")
	assert_true(d.c_ctree.select_only, "c_ctree is select_only on mobile")
	assert_true(d.c_gtree.select_only, "c_gtree is select_only on mobile")
	assert_true(d.c_stat.scrollbar ~= nil, "c_stat has scrollbar on mobile")

	-- Select STR: can + (2 unused), cannot - (at baseline 10)
	local str_item = d.tree_stats[1].nodes[1]
	d:mobileSelectItem(str_item, d.c_stat)
	assert_false(d.b_mobile_plus.disabled, "STR + enabled")
	assert_true(d.b_mobile_minus.disabled, "STR - disabled at baseline")
	d.b_mobile_plus.fct()
	assert_eq(actor.stats[1], 11, "STR increased to 11")
	assert_eq(actor.unused_stats, 1, "unused_stats decremented")
	assert_false(d.b_mobile_minus.disabled, "STR - now enabled after +")
	d.b_mobile_minus.fct()
	assert_eq(actor.stats[1], 10, "STR refunded to 10")
	assert_true(d.b_mobile_minus.disabled, "STR - disabled again at baseline")

	-- Select class talent T_SLASH: +1 then refund
	local slash_item = d.ctree[1].nodes[1]
	d:mobileSelectItem(slash_item, d.c_ctree)
	assert_false(d.b_mobile_plus.disabled, "T_SLASH + enabled")
	d.b_mobile_plus.fct()
	assert_eq(actor.talents.T_SLASH, 2, "T_SLASH -> 2")
	assert_eq(actor.unused_talents, 0, "unused_talents -> 0")
	assert_true(d.b_mobile_plus.disabled, "T_SLASH + disabled with 0 pts")
	assert_false(d.b_mobile_minus.disabled, "T_SLASH - enabled")
	d.b_mobile_minus.fct()
	assert_eq(actor.talents.T_SLASH, 1, "T_SLASH refunded -> 1")

	-- Select locked category: mobileApplySelected(true) must NOT unlock (N107); contextual primary unlocks, then refund
	local locked_cat = d.ctree[2]
	d:mobileSelectItem(locked_cat, d.c_ctree)
	assert_false(d:mobileApplySelected(true), "N107: mobileApplySelected(true) does not unlock category")
	assert_false(actor:knowTalentType("technique/locked"), "category still locked after mobileApplySelected(true)")
	assert_false(d.b_mobile_primary.disabled, "Contextual primary button enabled for locked category")
	assert_true(d.b_mobile_primary.text == "Unlock (1 Cat)" or d.b_mobile_primary.text == "Unl(1)",
		"contextual primary label indicates Unlock cost")
	d.b_mobile_primary.fct()
	assert_true(actor:knowTalentType("technique/locked"), "category unlocked")
	assert_eq(actor.unused_talents_types, 0, "category point spent")
	assert_true(d.b_mobile_primary.disabled, "Contextual primary disabled with 0 cat pts")
	assert_false(d:mobileUnlockSelected(), "N107: mobileUnlockSelected does not bypass disabled")
	assert_false(d.b_mobile_minus.disabled, "minus enabled to undo unlock")
	d.b_mobile_minus.fct()
	assert_false(actor:knowTalentType("technique/locked"), "category unlock reverted")

	-- N107: direct mobileApplySelected(false) on stat at baseline does not bypass disabled
	d:mobileSelectItem(str_item, d.c_stat)
	assert_false(d:mobileApplySelected(false), "N107: mobileApplySelected(false) blocked at baseline")
	assert_eq(actor.stats[1], 10, "STR unchanged")

	-- Make a change and press Cancel -> N107 unified confirmation popup with EXIT
	d:mobileSelectItem(str_item, d.c_stat)
	d.b_mobile_plus.fct()
	assert_eq(actor.stats[1], 11)
	d._last_ync = nil
	d.b_mobile_cancel.fct()
	assert_true(d._last_ync ~= nil, "N107: Cancel with pending changes prompts yesnocancelPopup")
	assert_eq(#g.unregistered, 0, "dialog stays open awaiting confirmation")
	-- Choosing Cancel inside popup keeps dialog open and keeps pending change
	d._last_ync.fct(false, true)
	assert_eq(#g.unregistered, 0, "dialog stays open on popup cancel")
	assert_eq(actor.stats[1], 11)
	-- Choosing No inside popup discards changes and closes
	d._last_ync.fct(false, false)
	assert_eq(actor.stats[1], 10, "Cancel->No restores actor stats")
	assert_eq(actor.unused_stats, 2, "Cancel->No restores unused_stats")
	assert_true(finished, "on_finish called on Cancel->No")
	assert_eq(g.unregistered[1], d, "dialog unregistered on Cancel->No")

	-- Cancel with NO pending changes closes immediately without popup
	local g_clean = reset_game()
	local d_clean = LevelupDialog.new(make_actor())
	d_clean.b_mobile_cancel.fct()
	assert_eq(d_clean._last_ync, nil, "no popup when no pending changes")
	assert_eq(g_clean.unregistered[1], d_clean, "closes immediately when clean")

	-- Make a change and press Confirm -> keeps change
	local actor2 = make_actor()
	local g2 = reset_game()
	local d2 = LevelupDialog.new(actor2)
	d2:mobileSelectItem(d2.tree_stats[1].nodes[1], d2.c_stat)
	d2.b_mobile_plus.fct()
	d2.b_mobile_confirm.fct()
	assert_eq(actor2.stats[1], 11, "Confirm keeps actor stats")
	assert_eq(g2.unregistered[1], d2, "dialog unregistered on Confirm")

	-- PC mode: no mobile bar, not select_only
	mock_mobile = false
	config.settings.mobile_ui = false
	reset_game()
	local d_pc = LevelupDialog.new(make_actor())
	assert_false(d_pc.is_mobile, "PC mode is_mobile false")
	assert_eq(d_pc.b_mobile_minus, nil, "PC has no mobile minus button")
	assert_false(d_pc.c_ctree.select_only, "PC c_ctree is not select_only")
end)

-- =========================================================================
-- 2. ShowEquipInven: select-only, dynamic primary, More..., Drop, identity revalidation
-- =========================================================================
test("ShowEquipInven: mobile select-only, dynamic primary, More/Drop, force_compare, identity revalidation", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	local sword = make_obj("Iron Sword", { slot = "MAINHAND", type = "weapon" })
	local armor = make_obj("Leather Armor", { slot = "BODY", type = "armor" })
	local potion = make_obj("Healing Infusion", { usable = true })
	local tagged = make_obj("Quest Ring", { slot = "FINGER", tagged = true })
	local plot_item = make_obj("Staff of Absorption", { plot = true })
	local nodrop_item = make_obj("Cursed Stone", { no_drop = true })
	local worn_helm = make_obj("Iron Helm", { slot = "HEAD", wielded = true })
	local worn_dagger = make_obj("Steel Dagger", { slot = "MAINHAND", type = "weapon", wielded = true })
	local inven_tbl = { worn = false, id = 1, name = "INVEN", max = 20, sword, armor, potion, tagged, plot_item, nodrop_item }
	local head_tbl = { worn = true, id = 2, name = "HEAD", worn_helm }
	local main_tbl = { worn = true, id = 3, name = "MAINHAND", worn_dagger }
	local body_tbl = { worn = true, id = 4, name = "BODY" }
	local finger_tbl = { worn = true, id = 5, name = "FINGER" }

	local calls = { wear = 0, takeoff = 0, drop = 0, use = 0, action = 0 }
	local actor = {
		name = "Hero", uid = 1, INVEN_INVEN = 1, inven_def = { {}, {} },
		inven = { [1] = inven_tbl, [2] = head_tbl, [3] = main_tbl, [4] = body_tbl, [5] = finger_tbl },
		attr = function() return false end,
		getInven = function(s, id)
			if id == "INVEN" or id == 1 then return inven_tbl end
			if id == "HEAD" or id == 2 then return head_tbl end
			if id == "MAINHAND" or id == 3 then return main_tbl end
			if id == "BODY" or id == 4 then return body_tbl end
			if id == "FINGER" or id == 5 then return finger_tbl end
		end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
		doWear = function() calls.wear = calls.wear + 1 end,
		doTakeoff = function() calls.takeoff = calls.takeoff + 1 end,
		doDrop = function(_, _, _, cb) calls.drop = calls.drop + 1; if cb then cb() end end,
		playerUseItem = function() calls.use = calls.use + 1 end,
	}
	reset_game({ player = actor })
	local d = ShowEquipInven.new("Inventory", actor, nil, function(o)
		calls.action = calls.action + 1
		calls.last_action_obj = o
	end)
	d.c_doll.uis = { { ui = { inven = head_tbl, item = 1, getItem = function() return worn_helm end } } }

	assert_true(d.is_mobile, "mobile active")
	assert_true(d.b_mobile_primary.h >= util.dp(34), "primary btn >= dp(34)")
	assert_true(d.b_mobile_more.h >= util.dp(34), "more btn >= dp(34)")
	assert_true(d.b_mobile_drop.h >= util.dp(34), "drop btn >= dp(34)")
	assert_false(d.c_doll.drag_enable, "drag disabled on mobile")

	-- Single-tap (fct) on sword only selects, does NOT execute action
	d.c_inven.fct(d.c_inven.inven_list[1], "left", "button")
	assert_eq(calls.action, 0, "tap does not trigger action")
	assert_eq(calls.wear, 0, "tap does not wear")
	assert_eq(d.b_mobile_primary.text, "Wield", "weapon primary label is Wield")
	assert_false(d.b_mobile_primary.disabled, "Wield enabled")
	assert_false(d.b_mobile_drop.disabled, "Drop enabled for untagged bag item")
	assert_true(sword.last_desc_calls[#sword.last_desc_calls].name_param.force_compare, "force_compare enabled on mobile detail")

	-- Armor -> Wear
	d:select(d.c_inven.inven_list[2])
	assert_eq(d.b_mobile_primary.text, "Wear", "armor primary label is Wear")

	-- Usable potion -> Use
	d:select(d.c_inven.inven_list[3])
	assert_eq(d.b_mobile_primary.text, "Use", "potion primary label is Use")

	-- Tagged / plot / no_drop items -> Drop disabled (N108)
	d:select(d.c_inven.inven_list[4])
	assert_true(d.b_mobile_drop.disabled, "Drop disabled for tagged item")
	d:select(d.c_inven.inven_list[5])
	assert_true(d.b_mobile_drop.disabled, "N108: Drop disabled for plot item")
	assert_false(d:mobileDropAction(), "N108: mobileDropAction blocked for plot item")
	d:select(d.c_inven.inven_list[6])
	assert_false(d.b_mobile_drop.disabled, "Batch 53: starter no_drop item is droppable on mobile (matches vanilla)")

	-- Worn item -> Take off, Drop disabled
	d.c_doll.fct({ inven = head_tbl, item = 1, object = worn_helm }, "left", "button")
	assert_eq(d.b_mobile_primary.text, "Take off", "worn primary label is Take off")
	assert_true(d.b_mobile_drop.disabled, "Drop disabled for worn item")
	d.b_mobile_primary.fct()
	assert_eq(calls.takeoff, 1, "Take off executed")

	-- More... opens listPopup with Tag and More options... -> selecting More options... calls action with exact selected object
	d:select(d.c_inven.inven_list[1])
	d.b_mobile_more.fct()
	local more_dlg = game.registered[#game.registered]
	assert_true(more_dlg ~= nil and more_dlg.c_list ~= nil, "More... opens listPopup")
	local raw_more_idx = nil
	for idx, it in ipairs(more_dlg.c_list.list) do
		if it.raw_more then raw_more_idx = idx; break end
	end
	assert_true(raw_more_idx ~= nil, "More... popup offers More options...")
	more_dlg.c_list.sel = raw_more_idx
	more_dlg.key:triggerVirtual("ACCEPT")
	assert_eq(calls.action, 1, "More... -> More options... calls action")
	assert_eq(calls.last_action_obj, sword, "More... passed sword")

	-- M1: Object-identity revalidation across generateList() + multiple display() frames
	d:select(d.c_inven.inven_list[1])
	d.c_inven._last_x = 100
	table.remove(inven_tbl, 1)
	d:generateList()
	for _ = 1, 5 do
		d.c_inven:display(100, 100, 0, 100, 100)
	end
	assert_eq(d.selected_obj, nil, "M1: selected_obj stays nil after generateList + 5 display frames")
	assert_true(d.b_mobile_drop.disabled, "Drop disabled after sword disappeared")
	local ok_drop = d:mobileDropAction()
	assert_false(ok_drop, "mobileDropAction returns false when stale")
	assert_eq(calls.drop, 0, "armor was NOT accidentally dropped")

	-- M1: When selected item remains (shifted from index 2 to index 1), it stays selected with updated index
	d:select(d.c_inven.inven_list[2]) -- potion
	assert_eq(d.selected_obj, potion)
	table.remove(inven_tbl, 1) -- remove armor
	d:generateList()
	for _ = 1, 3 do d.c_inven:display(100, 100, 0, 100, 100) end
	assert_eq(d.selected_obj, potion, "M1: potion remains selected after index shift")
	assert_eq(d.cur_item.item, 1, "M1: potion index updated to 1")

	-- PC mode: direct tap triggers self.action
	mock_mobile = false
	config.settings.mobile_ui = false
	reset_game({ player = actor })
	local pc_actions = 0
	local d_pc = ShowEquipInven.new("Inventory", actor, nil, function() pc_actions = pc_actions + 1 end)
	assert_false(d_pc.is_mobile, "PC mode false")
	assert_eq(d_pc.b_mobile_primary, nil, "PC has no mobile buttons")
	d_pc.c_inven.fct(d_pc.c_inven.inven_list[1], "left", "button")
	assert_eq(pc_actions, 1, "PC tap calls action directly")
end)

-- =========================================================================
-- 3. ShowPickupFloor: select-only, Pick Up / Pick Up All, identity revalidation
-- =========================================================================
test("ShowPickupFloor: mobile select-only, Pick Up / All, identity revalidation", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	local o1 = make_obj("Dagger", { slot = "MAINHAND" })
	local o2 = make_obj("Gem")
	local floor = { o1, o2 }
	local actor = {
		getInven = function() return {} end,
		getEncumbrance = function() return 0 end,
		getMaxEncumbrance = function() return 100 end,
	}
	local g = reset_game({
		player = actor,
		level = { map = { getObject = function(_, _, _, idx) return floor[idx] end } },
	})
	local picked = {}
	local d = ShowPickupFloor.new("Pickup", 5, 5, nil, function(o, idx)
		picked[#picked + 1] = o
		table.remove(floor, idx)
	end, nil, actor)

	assert_true(d.is_mobile, "mobile active")
	assert_true(d.b_mobile_pickup.h >= util.dp(34), "Pick Up >= dp(34)")
	assert_true(d.b_mobile_takeall.h >= util.dp(34), "Pick Up All >= dp(34)")
	assert_eq(d.selected_obj, o1, "first item selected initially")
	assert_true(o1.last_desc_calls[#o1.last_desc_calls].name_param.force_compare, "force_compare enabled")

	-- Tap o2 in list -> selects only, does NOT pick up
	d.c_list.fct(d.list[2])
	assert_eq(#picked, 0, "tap does not pick up")
	assert_eq(d.selected_obj, o2, "o2 selected")

	-- Remove o2 externally (e.g. another effect), refresh + 5 display() frames -> Pick Up must NOT pick up o1
	table.remove(floor, 2)
	d:generateList()
	for _ = 1, 5 do d.c_list:display() end
	assert_eq(d.selected_obj, nil, "M1: pickup selection stays nil after 5 display frames")
	assert_false(d:mobilePickupSelected(), "stale selection does not pick up")
	assert_eq(#picked, 0, "o1 NOT accidentally picked up")
	assert_true(d.b_mobile_pickup.disabled, "Pick Up disabled when selection cleared")

	-- Pick Up All picks remaining o1 and closes dialog
	d.b_mobile_takeall.fct()
	assert_eq(#picked, 1, "Pick Up All picked o1")
	assert_eq(picked[1], o1)
	assert_eq(g.unregistered[#g.unregistered], d, "dialog closed on Pick Up All")
end)

-- =========================================================================
-- 4. ShowStore: select-only, dynamic Buy/Sell, identity revalidation
-- =========================================================================
test("ShowStore: mobile select-only, dynamic Buy/Sell, identity revalidation", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	local shop_item = make_obj("Longsword", { slot = "MAINHAND" })
	local bag_item = make_obj("Old Boots", { slot = "FEET" })
	local bag_item2 = make_obj("Torch")
	local store_inv = { shop_item }
	local actor_inv = { bag_item, bag_item2 }
	local store_actor = { INVEN_INVEN = 1, store = { purse = 500 } }
	local player_actor = { INVEN_INVEN = 1, money = 200, getInven = function() return {} end }
	reset_game({ player = player_actor })

	local trades = {}
	local d = ShowStore.new("Store", store_inv, actor_inv, nil, nil, function(what, o)
		trades[#trades + 1] = { what = what, obj = o }
	end, function() return "" end, function() return 10 end, true, true, nil, store_actor, player_actor)

	assert_true(d.is_mobile, "mobile active")
	assert_true(d.b_mobile_trade.h >= util.dp(34), "trade btn >= dp(34)")
	assert_true(d.b_mobile_close.h >= util.dp(34), "close btn >= dp(34)")

	-- Tap store item -> selects only, label Buy with dynamic price
	d.c_store.fct(d.c_store.inven_list[1], "left", "button")
	assert_eq(#trades, 0, "tap does not buy")
	assert_eq(d.b_mobile_trade.text, "Buy 10g", "label is Buy with dynamic price")
	assert_false(d.b_mobile_trade.disabled, "Buy enabled")
	d.b_mobile_trade.fct()
	assert_eq(#trades, 1)
	assert_eq(trades[1].what, "buy")
	assert_eq(trades[1].obj, shop_item)

	-- Tap inventory item -> label Sell with dynamic price
	d.c_inven.fct(d.c_inven.inven_list[1], "left", "button")
	assert_eq(#trades, 1, "tap does not sell")
	assert_eq(d.b_mobile_trade.text, "Sell +10g", "label is Sell with dynamic price")
	assert_false(d.b_mobile_trade.disabled, "Sell enabled")

	-- M1: Remove bag_item externally, updateStore + 5 display() frames -> stays nil & never flips side
	table.remove(actor_inv, 1)
	d.c_inven._last_x = 100
	d.c_store._last_x = 10
	d:updateStore()
	for _ = 1, 5 do
		d.c_inven:display(100, 100, 0, 100, 100)
		d.c_store:display(10, 100, 0, 10, 100)
	end
	assert_eq(d.selected_obj, nil, "M1: stale store selection stays nil after display frames")
	assert_eq(d.selected_side, "inven", "M1: selected_side not flipped to store by display()")
	assert_true(d.b_mobile_trade.disabled, "Sell disabled when selection cleared")
	assert_false(d:mobileTradeAction(), "stale trade blocked")
	assert_eq(#trades, 1, "bag_item2 NOT accidentally sold")

	-- allow_buy = false disables Buy button
	d.allow_buy = false
	d.c_store.fct(d.c_store.inven_list[1], "left", "button")
	assert_true(d.b_mobile_trade.disabled, "Buy disabled when allow_buy=false")
end)

-- =========================================================================
-- 5. Dropdown: clamps tall list height to safe_area on mobile
-- =========================================================================
test("Dropdown: clamps popup list height inside safe_area on mobile", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	reset_game()
	local items = {}
	for i = 1, 30 do items[i] = { name = "Option " .. i } end
	local dd = Dropdown.new{ width = 200, list = items, nb_items = 30, fct = function() end }
	dd:positioned(0, 0, 100, 100)
	assert_true(dd.c_list.h <= mock_safe.h - 32, "dropdown list height clamped to safe_area")
	assert_true(dd.c_list.scrollbar ~= nil, "dropdown enables scrollbar when clamped")
end)

-- =========================================================================
-- 6. M2 & N108 & N109: live inventory, GetQuantity delayed callback, Store, playerUseItem, EquipDoll scale & picker
-- =========================================================================
test("M2/N108/N109: live inventory & delayed callbacks, playerUseItem 3-arg, EquipDoll scale, picker mode", function()
	mock_mobile = true
	config.settings.mobile_ui = true

	-- Live inventory shift without generateList() + GetQuantity delayed Drop callback
	local arrows = make_obj("Iron Arrows", { count = 10 })
	local dummy = make_obj("Pebble")
	local elixir = make_obj("Elixir", { usable = true })
	local inven_tbl = { worn = false, id = 1, name = "INVEN", max = 20, dummy, arrows, elixir }
	local dropped = {}
	local use_calls = {}
	local use_should_succeed = false
	local actor = {
		name = "Hero", uid = 1, INVEN_INVEN = 1, inven_def = { {} },
		inven = { [1] = inven_tbl },
		attr = function() return false end,
		getInven = function(_, id) if id == "INVEN" or id == 1 then return inven_tbl end end,
		getEncumbrance = function() return 0 end,
		getMaxEncumbrance = function() return 100 end,
		doDrop = function(_, inv, idx, cb, qty)
			dropped[#dropped + 1] = { inv = inv, idx = idx, obj = inven_tbl[idx], qty = qty }
			if cb then cb() end
		end,
		playerUseItem = function(_, ...)
			local argc = select("#", ...)
			local o, idx, inv = ...
			use_calls[#use_calls + 1] = { argc = argc, o = o, idx = idx, inv = inv }
			return use_should_succeed
		end,
	}
	local g = reset_game({ player = actor })
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)

	-- Select arrows (index 2), remove dummy so arrows shifts to index 1 WITHOUT calling generateList()
	d:select(d.c_inven.inven_list[2])
	assert_eq(d.selected_obj, arrows)
	last_get_qty = nil
	d:mobileDropAction()
	assert_true(last_get_qty ~= nil, "GetQuantity opened for stacked arrows")
	table.remove(inven_tbl, 1) -- arrows is now at live index 1!
	last_get_qty.fct(3)
	assert_eq(#dropped, 1, "delayed drop executed")
	assert_eq(dropped[1].idx, 1, "M2: delayed drop re-located arrows to live index 1")
	assert_eq(dropped[1].obj, arrows, "M2: dropped arrows, not wrong item")
	assert_eq(dropped[1].qty, 3)

	-- Open GetQuantity again, then SHRINK stack below requested qty -> must abort (no silent clamp!)
	d:select(d.c_inven.inven_list[1]) -- arrows (count=10)
	last_get_qty = nil
	d:mobileDropAction()
	arrows._count = 2
	last_get_qty.fct(5)
	assert_eq(#dropped, 1, "M2: shrunk stack aborted delayed drop instead of silently clamping")
	assert_eq(d.selected_obj, nil, "M2: selection cleared after shrunk-stack abort")

	-- Open GetQuantity again, then mark arrows as plot / __tagged -> must abort!
	arrows._count = 10
	d:select(d.c_inven.inven_list[1])
	last_get_qty = nil
	d:mobileDropAction()
	arrows.plot = true
	last_get_qty.fct(2)
	assert_eq(#dropped, 1, "M2: plot item aborted delayed drop")
	arrows.plot = false
	d:select(d.c_inven.inven_list[1])
	last_get_qty = nil
	d:mobileDropAction()
	arrows.__tagged = true
	last_get_qty.fct(2)
	assert_eq(#dropped, 1, "M2: __tagged item aborted delayed drop")
	arrows.__tagged = false

	-- Open GetQuantity again, then DELETE arrows before confirming -> must abort!
	d:select(d.c_inven.inven_list[1]) -- arrows
	last_get_qty = nil
	d:mobileDropAction()
	table.remove(inven_tbl, 1) -- arrows deleted, elixir is now at index 1
	last_get_qty.fct(2)
	assert_eq(#dropped, 1, "M2: deleted arrows aborted delayed drop (elixir safe)")
	assert_eq(d.selected_obj, nil, "M2: selection cleared after abort")

	-- N108: playerUseItem called with strictly 3 args; false keeps dialog open, true closes it
	d:select(d.c_inven.inven_list[1]) -- elixir
	use_should_succeed = false
	d:mobilePrimaryAction()
	assert_eq(#use_calls, 1)
	assert_eq(use_calls[1].argc, 3, "N108: playerUseItem called with strictly 3 arguments")
	assert_eq(#g.unregistered, 0, "N108: failed playerUseItem does not close dialog")
	use_should_succeed = true
	d:select(d.c_inven.inven_list[1])
	d:mobilePrimaryAction()
	assert_eq(#g.unregistered, 1, "N108: succeeded playerUseItem closes dialog")

	-- N109: non-388x532 EquipDoll scales dynamically within max_doll_w/max_doll_h
	local g2 = reset_game({ player = actor })
	local d_big = ShowEquipInven.new("Inventory", actor, nil, function() end, nil, nil, { _nat_w = 600, _nat_h = 900 })
	local max_doll_w = math.max(160, math.floor(d_big.iw * 0.26))
	local max_doll_h = math.max(100, (d_big.ih - math.max(34, math.floor(util.dp(34))) - 4) - 4)
	assert_true(d_big.c_doll.w <= max_doll_w, "N109: 600x900 doll scaled width fits max_doll_w")
	assert_true(d_big.c_doll.h <= max_doll_h, "N109: 600x900 doll scaled height fits max_doll_h")

	-- N109: external picker mode (filter ~= nil) shows Select, hides More/Drop, invokes action
	local picked_obj = nil
	local d_pick = ShowEquipInven.new("Use which gem?", actor, function() return true end, function(o)
		picked_obj = o
		return true
	end)
	assert_true(d_pick.is_mobile_picker, "N109: picker mode detected when filter ~= nil")
	assert_true(d_pick.b_mobile_more.hide, "N109: More... hidden in picker mode")
	assert_true(d_pick.b_mobile_drop.hide, "N109: Drop hidden in picker mode")
	assert_false(d_pick:mobileMoreAction(), "N109: mobileMoreAction blocked in picker mode")
	assert_false(d_pick:mobileDropAction(), "N109: mobileDropAction blocked in picker mode")
	d_pick:select(d_pick.c_inven.inven_list[1])
	assert_eq(d_pick.b_mobile_primary.text, "Select", "N109: primary button says Select")
	assert_true(d_pick:mobilePrimaryAction(), "N109: Select executes caller action")
	assert_eq(picked_obj, elixir, "N109: caller action received selected object")

	-- M2: ShowPickupFloor live floor re-lookup without generateList() + takeAll mid-loop shift
	local f1 = make_obj("Coin")
	local f2 = make_obj("Ring")
	local floor = { f1, f2 }
	local p_actor = { getInven = function() return {} end, getEncumbrance = function() return 0 end, getMaxEncumbrance = function() return 100 end }
	reset_game({ player = p_actor, level = { map = { getObject = function(_, _, _, idx) return floor[idx] end } } })
	local taken = {}
	local dp = ShowPickupFloor.new("Pickup", 1, 1, nil, function(o, idx)
		taken[#taken + 1] = { o = o, idx = idx, live = floor[idx] }
		table.remove(floor, idx)
	end, nil, p_actor)
	dp:select(dp.list[2]) -- f2
	table.remove(floor, 1) -- f2 shifts to live index 1 WITHOUT generateList()
	dp:mobilePickupSelected()
	assert_eq(#taken, 1)
	assert_eq(taken[1].o, f2, "M2: floor pickup got f2")
	assert_eq(taken[1].idx, 1, "M2: floor pickup re-located to live index 1")
	assert_eq(taken[1].live, f2)

	-- M2: ShowPickupFloor:takeAll() mid-loop shift re-locates remaining objects by identity
	local t1, t2, t3 = make_obj("A"), make_obj("B"), make_obj("C")
	local floor2 = { t1, t2, t3 }
	local extra = make_obj("Intruder")
	reset_game({ player = p_actor, level = { map = { getObject = function(_, _, _, idx) return floor2[idx] end } } })
	local taken2 = {}
	local dp2 = ShowPickupFloor.new("Pickup", 2, 2, nil, function(o, idx)
		taken2[#taken2 + 1] = { o = o, idx = idx, live = floor2[idx] }
		table.remove(floor2, idx)
		if o == t3 then
			-- Insert an intruder at index 1 mid-loop, shifting t1->2, t2->3
			table.insert(floor2, 1, extra)
		end
	end, nil, p_actor)
	dp2:takeAll()
	assert_eq(#taken2, 3, "N112: takeAll picked all 3 snapshotted items")
	for i = 1, 3 do
		assert_eq(taken2[i].o, taken2[i].live, "N112: takeAll picked exact object after mid-loop shift")
	end
	assert_eq(floor2[1], extra, "N112: intruder inserted mid-loop was NOT picked up by stale index")
end)

-- =========================================================================
-- 7. M2: engine.Store delayed GetQuantity & yesnoPopup callbacks revalidate live index
-- =========================================================================
test("M2: engine.Store delayed buy/sell callbacks revalidate live index on mobile", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	_G.require_first = function(a, b) return require(a) end
	package.loaded["engine.Entity"] = _G.engine.Entity
	local Store = require "engine.Store"

	local s_other = make_obj("Shield", { count = 1 })
	local s_arrows = make_obj("Bolts", { count = 10 })
	local store_inv = { s_other, s_arrows }
	local player_inv = {}
	local transfers = {}
	local updated = 0
	local mock_dlg = { updateStore = function() updated = updated + 1 end }
	local st = setmetatable({
		name = "Shop",
		store = { purse = 500 },
		allow_buy = true, allow_sell = true,
		getInven = function() return store_inv end,
		onBuy = function() end, onSell = function() end,
		tryBuy = function(_, _, _, _, nb) return nb end,
		trySell = function(_, _, _, _, nb) return nb end,
		transfer = function(_, src, dst, idx, nb)
			transfers[#transfers + 1] = { obj = src:getInven("INVEN")[idx], idx = idx, nb = nb }
		end,
		descObject = function() return "" end,
		descObjectPrice = function() return 5 end,
	}, { __index = Store })
	local who = { getInven = function() return player_inv end, money = 100 }
	reset_game({ player = who })

	-- Shifted index before yesnoPopup confirm -> re-located to index 1
	last_yesno = nil
	st:doBuy(who, s_arrows, 2, 4, mock_dlg)
	assert_true(last_yesno ~= nil, "yesnoPopup opened")
	table.remove(store_inv, 1) -- s_arrows shifts 2 -> 1
	last_yesno.fct(true)
	assert_eq(#transfers, 1, "buy succeeded at shifted index")
	assert_eq(transfers[1].idx, 1, "M2: Store doBuy re-located to live index 1")
	assert_eq(transfers[1].obj, s_arrows)

	-- Deleted item before yesnoPopup confirm -> aborted and updateStore called
	last_yesno = nil
	st:doBuy(who, s_arrows, 1, 2, mock_dlg)
	store_inv[1] = s_other -- replaced by different object!
	last_yesno.fct(true)
	assert_eq(#transfers, 1, "M2: Store doBuy aborted when object missing/replaced")
	assert_true(updated >= 2, "M2: updateStore called on abort")

	-- Shrunk stack before yesnoPopup confirm -> aborted
	s_arrows._count = 1
	store_inv[1] = s_arrows
	last_yesno = nil
	st:doBuy(who, s_arrows, 1, 1, mock_dlg)
	s_arrows._count = 0
	last_yesno.fct(true)
	assert_eq(#transfers, 1, "M2: Store doBuy aborted when stack shrunk below nb")

	-- ShowStore interact GetQuantity delayed callback with shifted index
	local s_pot = make_obj("Potion", { count = 5 })
	store_inv[1] = s_other
	store_inv[2] = s_pot
	st.INVEN_INVEN = 1
	who.INVEN_INVEN = 1
	st:interact(who, "Shop")
	local opened_dlg = game.registered[#game.registered]
	opened_dlg:mobileSelectFrom("store", opened_dlg.c_store.inven_list[2])
	last_get_qty = nil
	last_yesno = nil
	opened_dlg:mobileTradeAction()
	assert_true(last_get_qty ~= nil, "M2: GetQuantity opened for stacked store item")
	table.remove(store_inv, 1) -- s_pot shifts 2 -> 1 while GetQuantity is open
	last_get_qty.fct(2)
	assert_true(last_yesno ~= nil, "M2: GetQuantity re-located s_pot and opened yesnoPopup")
	last_yesno.fct(true)
	assert_eq(#transfers, 2, "M2: stacked buy completed after shift")
	assert_eq(transfers[2].idx, 1, "M2: transfer used live index 1")
	assert_eq(transfers[2].obj, s_pot)

	-- N112: engine.Store interact GetQuantity shrunk stack -> aborts without calling doBuy
	local s_gem = make_obj("Ruby", { count = 5 })
	store_inv[1] = s_gem
	opened_dlg:updateStore()
	opened_dlg:mobileSelectFrom("store", opened_dlg.c_store.inven_list[1])
	last_get_qty = nil
	last_yesno = nil
	local dobuy_calls = 0
	local orig_dobuy = st.doBuy
	st.doBuy = function(...) dobuy_calls = dobuy_calls + 1 return orig_dobuy(...) end
	opened_dlg:mobileTradeAction()
	assert_true(last_get_qty ~= nil, "GetQuantity opened for Ruby")
	s_gem._count = 2
	last_get_qty.fct(4)
	assert_eq(dobuy_calls, 0, "N112: shrunk stack during GetQuantity aborts before doBuy")
	assert_eq(last_yesno, nil, "N112: yesnoPopup not opened when GetQuantity shrunk")
	st.doBuy = orig_dobuy

	-- N112: mod.class.Store overridden doSell (shifted index -> succeeds; missing/shrunk -> aborts)
	local ModStore = require "mod.class.Store"
	local p_junk = make_obj("Junk", { count = 1 })
	local p_ring = make_obj("Gold Ring", { count = 3 })
	local pinv = { p_junk, p_ring }
	local sinv = {}
	local mod_transfers = {}
	local mod_updated = 0
	local mst = setmetatable({
		name = "ToME Shop",
		store = { purse = 500 },
		getInven = function() return sinv end,
		trySell = function(_, _, _, _, nb) return nb, nb * 10 end,
		onSell = function() end,
		findInInventory = function() return nil end,
		transfer = function(_, src, dst, idx, nb)
			mod_transfers[#mod_transfers + 1] = { obj = src:getInven("INVEN")[idx], idx = idx, nb = nb }
		end,
	}, { __index = ModStore })
	local mwho = {
		getInven = function() return pinv end,
		money = 0,
		incMoney = function(s, v) s.money = s.money + v end,
	}
	local mdlg = { updateStore = function() mod_updated = mod_updated + 1 end }
	last_yesno = nil
	mst:doSell(mwho, p_ring, 2, 2, mdlg)
	assert_true(last_yesno ~= nil, "ModStore doSell opened yesnoPopup")
	table.remove(pinv, 1) -- p_ring shifts 2 -> 1
	last_yesno.fct(true)
	assert_eq(#mod_transfers, 1, "N112: ModStore doSell succeeded after shift")
	assert_eq(mod_transfers[1].idx, 1, "N112: ModStore doSell re-located to index 1")
	assert_eq(mod_transfers[1].obj, p_ring)
	-- Missing/replaced
	last_yesno = nil
	mst:doSell(mwho, p_ring, 1, 1, mdlg)
	pinv[1] = p_junk
	last_yesno.fct(true)
	assert_eq(#mod_transfers, 1, "N112: ModStore doSell aborted when replaced")
	-- Shrunk stack
	p_ring._count = 2
	pinv[1] = p_ring
	last_yesno = nil
	mst:doSell(mwho, p_ring, 1, 2, mdlg)
	p_ring._count = 1
	last_yesno.fct(true)
	assert_eq(#mod_transfers, 1, "N112: ModStore doSell aborted when stack shrunk")
	assert_true(mod_updated >= 3, "N112: ModStore doSell called updateStore on abort")
end)

-- =========================================================================
-- 8. N112: Actor:doDrop wilderness yesnoLongPopup revalidates live index on mobile
-- =========================================================================
test("N112: Actor:doDrop wilderness destroy callback revalidates live index on mobile", function()
	mock_mobile = true
	config.settings.mobile_ui = true

	-- Load the exact _M:doDrop method body from game/modules/tome/class/Actor.lua
	local lines = {}
	local in_fn = false
	for line in io.lines("game/modules/tome/class/Actor.lua") do
		if line:match("^function _M:doDrop%(") then in_fn = true end
		if in_fn then
			lines[#lines + 1] = line
			if line == "end" then break end
		end
	end
	assert_true(#lines > 10, "extracted real Actor:doDrop source")
	local env = { _M = {}, Dialog = Dialog, util = util, _t = _t, type = type }
	local chunk = assert(loadstring(table.concat(lines, "\n"), "Actor:doDrop"))
	setfenv(chunk, env)
	chunk()
	local real_doDrop = env._M.doDrop

	local a_other = make_obj("Other")
	local a_target = make_obj("Target", { count = 4 })
	local inv = { a_other, a_target }
	local removed = {}
	local refreshed = 0
	local fake_dlg = { is_mobile = true, c_doll = {}, c_inven = {}, generateList = function() refreshed = refreshed + 1 end }
	env.game = {
		zone = { wilderness = true },
		dialogs = { fake_dlg },
		log = function() end,
		logPlayer = function() end,
		logSeen = function() end,
		playSound = function() end,
		level = { map = { addObject = function() end } },
	}
	local actor = {
		attr = function() return false end,
		getInven = function() return inv end,
		removeObject = function(_, _, idx, all)
			local obj = inv[idx]
			if not obj then return nil, true end
			if type(all) == "number" and all < obj._count then
				obj._count = obj._count - all
				local split = make_obj(obj.name, { count = all })
				removed[#removed + 1] = { idx = idx, obj = obj, split = split, all = all, finish = false }
				return split, false
			end
			table.remove(inv, idx)
			removed[#removed + 1] = { idx = idx, obj = obj, all = all, finish = true }
			return obj, true
		end,
		sortInven = function() end,
		useEnergy = function() end,
	}
	a_target.check = function() return false end
	a_other.check = function() return false end

	-- Case 1: inventory shifts before confirm, partial stack (4 -> destroy 2) -> passes nb=2, 2 remain
	last_yesno_long = nil
	real_doDrop(actor, 1, 2, nil, 2)
	assert_true(last_yesno_long ~= nil, "wilderness yesnoLongPopup opened")
	table.remove(inv, 1) -- a_target shifts 2 -> 1
	last_yesno_long.fct(false) -- false == Destroy in Actor:doDrop
	assert_eq(#removed, 1, "original target partially destroyed after shift")
	assert_eq(removed[1].idx, 1)
	assert_eq(removed[1].obj, a_target)
	assert_eq(removed[1].all, 2, "N113: removeObject received nb=2 for partial stack")
	assert_eq(removed[1].finish, false, "N113: partial stack did not remove whole slot")
	assert_eq(inv[1], a_target, "N113: remaining stack stays in inventory")
	assert_eq(a_target._count, 2, "N113: 2 items remain in stack")

	-- Case 1b: full stack (4 -> destroy 4) -> passes all=true and removes whole slot
	a_target._count = 4
	inv = { a_target }
	last_yesno_long = nil
	real_doDrop(actor, 1, 1, nil, 4)
	last_yesno_long.fct(false)
	assert_eq(#removed, 2, "N113: full stack destroyed")
	assert_eq(removed[2].all, true, "N113: removeObject received all=true for full stack")
	assert_eq(removed[2].finish, true, "N113: full stack removed from slot")
	assert_eq(#inv, 0, "N113: inventory empty after full stack destroy")

	-- Case 2: target removed & replaced by a_other before confirm -> aborts, refreshes dialog, does NOT destroy a_other
	a_target._count = 4
	inv = { a_target }
	last_yesno_long = nil
	real_doDrop(actor, 1, 1, nil, 2)
	inv[1] = a_other
	last_yesno_long.fct(false)
	assert_eq(#removed, 2, "replacement a_other NOT destroyed")
	assert_eq(refreshed, 1, "active mobile ShowEquipInven refreshed on abort")
	assert_eq(inv[1], a_other)

	-- Case 3: target stack shrunk below nb -> aborts
	a_target._count = 4
	inv = { a_target }
	last_yesno_long = nil
	real_doDrop(actor, 1, 1, nil, 3)
	a_target._count = 1
	last_yesno_long.fct(false)
	assert_eq(#removed, 2, "shrunk target NOT destroyed")
	assert_eq(refreshed, 2)

	-- Case 4: target becomes plot -> aborts (no_drop starter items remain droppable per vanilla)
	a_target._count = 4
	last_yesno_long = nil
	real_doDrop(actor, 1, 1, nil, 1)
	a_target.plot = true
	last_yesno_long.fct(false)
	assert_eq(#removed, 2, "plot target NOT destroyed")
	assert_eq(refreshed, 3)
end)

-- =========================================================================
-- 9. N114: UseItemDialog drop revalidates live index, stack count, and eligibility on mobile
-- =========================================================================
test("N114: UseItemDialog drop callback revalidates live index, count, and eligibility on mobile", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	package.loaded["engine.Savefile"] = {}
	package.loaded["mod.dialogs.PartySendItem"] = {}
	_G.engine.ui = { Dialog = Dialog }
	local UseItemDialog = require "mod.dialogs.UseItemDialog"
	reset_game({ party = { countInventoryAble = function() return 1 end } })

	local u_other = make_obj("Other")
	local u_arrows = make_obj("Arrows", { count = 6 })
	u_arrows.isIdentified = function() return true end
	u_other.isIdentified = function() return true end
	local uinv = { u_other, u_arrows }
	local dropped = {}
	local onuse_calls = 0
	local uactor = {
		INVEN_INVEN = 1,
		attr = function() return false end,
		getInven = function() return uinv end,
		doDrop = function(_, inv, idx, cb, qty)
			dropped[#dropped + 1] = { inv = inv, idx = idx, obj = uinv[idx], qty = qty }
			if cb then cb() end
		end,
	}

	-- Shift index during GetQuantity -> re-locates to live index 1
	local ud = UseItemDialog.new(false, uactor, u_arrows, 2, 1, function() onuse_calls = onuse_calls + 1 end)
	last_get_qty = nil
	ud:use({ action = "drop" })
	assert_true(last_get_qty ~= nil, "GetQuantity opened by UseItemDialog")
	table.remove(uinv, 1) -- u_arrows shifts 2 -> 1
	last_get_qty.fct(3)
	assert_eq(#dropped, 1, "N114: drop executed after shift")
	assert_eq(dropped[1].idx, 1, "N114: drop used live index 1")
	assert_eq(dropped[1].obj, u_arrows)
	assert_eq(dropped[1].qty, 3)

	-- Shrink stack below qty during GetQuantity -> aborts and refreshes via onuse
	u_arrows._count = 6
	local prev_onuse = onuse_calls
	local ud2 = UseItemDialog.new(false, uactor, u_arrows, 1, 1, function() onuse_calls = onuse_calls + 1 end)
	last_get_qty = nil
	ud2:use({ action = "drop" })
	u_arrows._count = 2
	last_get_qty.fct(4)
	assert_eq(#dropped, 1, "N114: shrunk stack aborted UseItemDialog drop")
	assert_eq(onuse_calls, prev_onuse + 1, "N114: onuse called to refresh parent on abort")

	-- Become __tagged / plot -> aborts
	u_arrows._count = 6
	u_arrows.__tagged = true
	last_get_qty.fct(2)
	assert_eq(#dropped, 1, "N114: tagged item aborted UseItemDialog drop")
	u_arrows.__tagged = false
end)

print(string.format("\nBatch 30a-1 tests: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
