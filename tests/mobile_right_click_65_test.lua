-- High-fidelity regression suite for Batch 65 + 65r:
-- Android Mobile Right-Click Feature Parity (Offline Single-Player Only)
-- + Touch-Friendly Dialog:listPopup() & LanguageSelect.
-- Uses REAL engine.Mouse, REAL engine.TouchManager + Dialog:findTouchTarget(),
-- and REAL Dialog:listPopup() + MobileHotkeyPicker:openTalentConfig().

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f = io.open(path, "r")
		if f then
			f:close()
			return assert(loadfile(path))
		end
	end
end)

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

-- Minimal localization & string helpers
_G._t = function(s) return s end
function string:tformat(...) return self:format(...) end
function string:toTString()
	local s = self
	return setmetatable({ s }, {
		__index = {
			toString = function() return s end,
			splitLines = function() return { s }, #s * 8 end,
		},
		__tostring = function() return s end,
	})
end
function string:capitalize()
	return self:sub(1, 1):upper() .. self:sub(2)
end
function _G.tstring(t)
	local buf = {}
	if type(t) == "table" then
		for i = 1, #t do buf[#buf + 1] = tostring(t[i]) end
	end
	local obj = { _buf = buf }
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
	return setmetatable(obj, { __tostring = obj.toString })
end

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	RED = { r = 255, g = 60, b = 60 },
	TEAL = { r = 0, g = 200, b = 200 },
	VIOLET = { r = 200, g = 100, b = 255 },
	YELLOW = { r = 255, g = 255, b = 0 },
	LIGHT_BLUE = { r = 120, g = 180, b = 255 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
	simple = function(c) return c end,
}

_G.config = { settings = { cheat = false, tome = { mobile_map_tap_mode = "confirm" } } }
package.loaded["config"] = _G.config
_G.profile = { auth = false, hash_valid = false }

local safe_w, safe_h = 900, 420
local now_ms = 1000
_G.core = {
	display = {
		getSafeArea = function() return 0, 0, safe_w, safe_h end,
		drawQuad = function() end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
	},
	key = { modState = function() return false end },
	mouse = { set_current_handler = function() end, reset_current_handler = function() end, setTouchMouseEvents = function() return true end },
	game = { getTime = function() return now_ms end },
}

local is_mobile_flag = true
local haptic_calls = {}
_G.util = {
	isBrowser = function() return false end,
	isMobileUI = function() return is_mobile_flag end,
	isZhHans = function() return false end,
	dp = function(v) return v end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	getHudSafeArea = function() return { x = 0, y = 0, w = safe_w, h = safe_h } end,
	getSafeArea = function() return 0, 0, safe_w, safe_h end,
	haptic = function(k) haptic_calls[#haptic_calls + 1] = k end,
}

-- Load REAL engine.class, REAL engine.Mouse, and REAL engine.TouchManager!
require "engine.class"
local RealMouse = require "engine.Mouse"
local TouchManager = require "engine.TouchManager"

local function makeKey()
	local k = { binds = {}, cmds = {}, virtuals = {}, actions = {} }
	function k:reset() self.binds = {} self.cmds = {} self.virtuals = {} end
	function k:addBind(name, fn) self.binds[name] = fn; self.virtuals[name] = fn end
	function k:addBinds(t) for n, fn in pairs(t) do self.binds[n] = fn; self.virtuals[n] = fn end end
	function k:addCommand(name, fn) self.cmds[name] = fn end
	function k:addCommands(t) for n, fn in pairs(t) do self.cmds[n] = fn end end
	function k:triggerVirtual(name) if self.binds[name] then return self.binds[name]() end end
	function k:unicodeInput() end
	return k
end

-- Stub visual UI widgets (recording exact constructor args including height, min_items_shown, etc.)
local last_created = {}

local function makeWidgetClass(kind)
	local M = {}
	function M.new(t)
		local o = {}
		o._ctor_args = {}
		for k, v in pairs(t or {}) do
			o[k] = v
			o._ctor_args[k] = v
		end
		o._kind = kind
		o.w = o.width or (o.text and (#tostring(o.text) * 8 + 16)) or 100
		o.h = o.height or o.max_height or 24
		if kind == "Textzone" and o.auto_height then o.h = 28 end
		if kind == "Textzone" and o.scrollbar == true then o.scrollbar = { pos = 0, max = 0, w = 16 } end
		if kind == "Separator" then o.w = o.size or 8; o.h = 4 end
		if kind == "Button" then o.h = o.height or 32 end
		if kind == "VariableList" then
			-- Mirror real VariableList.lua:126-128 height calculation including min_items_shown!
			o.sel = (#(o.list or {}) > 0) and 1 or nil
			local item_h = math.max(20, o.min_item_h or 20)
			local min_shown = (o.min_items_shown ~= nil) and o.min_items_shown or 3
			local minh = 0
			local sh = 0
			for i = 1, #(o.list or {}) do
				sh = sh + item_h + (i > 1 and (o.item_gap or 0) or 0)
				if i <= min_shown then minh = sh end
			end
			o._total_h = sh
			o.h = math.max(minh, math.min(o.max_height or 1000000, sh))
			if sh > o.h then o.scrollbar = { pos = 0, max = sh } end
		end
		if kind == "List" or kind == "ListColumns" then
			o.sel = (#(o.list or {}) > 0) and 1 or nil
		end
		o.mouse = RealMouse.new()
		o.key = makeKey()
		o.can_focus = (kind ~= "GenericContainer")
		local cb_select = o.select
		o._cb_select = cb_select
		function o:generate() end
		function o:onSelect()
			if self._cb_select and self.list and self.sel and self.list[self.sel] then
				self._cb_select(self.list[self.sel], self.sel)
			end
		end
		function o:select(idx)
			self.sel = idx
			self:onSelect()
		end
		function o:drawItem() end
		function o:drawTree() end
		last_created[kind] = o
		return o
	end
	return M
end

package.loaded["engine.ui.Textzone"] = makeWidgetClass("Textzone")
package.loaded["engine.ui.TextzoneList"] = makeWidgetClass("TextzoneList")
package.loaded["engine.ui.Separator"] = makeWidgetClass("Separator")
package.loaded["engine.ui.List"] = makeWidgetClass("List")
package.loaded["engine.ui.VariableList"] = makeWidgetClass("VariableList")
package.loaded["engine.ui.ListColumns"] = makeWidgetClass("ListColumns")
package.loaded["engine.ui.Button"] = makeWidgetClass("Button")
package.loaded["engine.ui.Checkbox"] = makeWidgetClass("Checkbox")
package.loaded["engine.ui.Slider"] = makeWidgetClass("Slider")
package.loaded["engine.ui.GenericContainer"] = makeWidgetClass("GenericContainer")
package.loaded["engine.ui.Base"] = { init = function(self) self.mouse = RealMouse.new(); self.key = makeKey() end }
package.loaded["engine.ui.Focusable"] = {}
package.loaded["engine.ui.UIGroup"] = {}
package.loaded["engine.Tiles"] = { new = function() return {} end }
package.loaded["engine.FontPackage"] = { get = function() return {} end }
package.loaded["engine.dialogs.GetQuantity"] = {}
package.loaded["mod.class.Object"] = {}

local registered_dialogs = {}
local opened_charsheets = {}
local charsheet_should_throw = false
package.loaded["mod.dialogs.CharacterSheet"] = {
	new = function(actor)
		if charsheet_should_throw then error("corrupt actor sheet") end
		local cs = { _kind = "CharacterSheet", actor = actor }
		opened_charsheets[#opened_charsheets + 1] = actor
		return cs
	end,
}

_G.game = {
	w = safe_w,
	h = safe_h,
	old_zone_name = "Test Zone",
	mouse = RealMouse.new(),
	dialogs = registered_dialogs,
	registerDialog = function(self, d)
		registered_dialogs[#registered_dialogs + 1] = d
	end,
	unregisterDialog = function(self, d)
		for i = #registered_dialogs, 1, -1 do
			if registered_dialogs[i] == d then table.remove(registered_dialogs, i) end
		end
	end,
	hasDialog = function(self, d)
		for i = 1, #registered_dialogs do
			if registered_dialogs[i] == d then return true end
		end
		return false
	end,
	tooltipDisplayAtMap = function(self, x, y, text)
		self._last_tooltip = text
	end,
	targetMode = function() end,
	onTickEnd = function(self, fn) if fn then fn() end end,
	log = function() end,
}

local DialogBase = require "engine.ui.Dialog"
local stub_font = { size = function(_, s) return #tostring(s) * 8, 16 end, lineSkip = function() return 16 end }
DialogBase.font = stub_font
DialogBase.font_bold = stub_font
DialogBase.font_h = 16
function DialogBase:init(title, w, h)
	self.title = title
	self.w = w or 300
	self.h = h or 200
	self.display_x = 0
	self.display_y = 0
	self.ix = 8
	self.iy = 24
	self.iw = math.max(100, self.w - 16)
	self.ih = math.max(100, self.h - 32)
	self.key = makeKey()
	self.mouse = RealMouse.new()
	self.uis = {}
	self.font = stub_font
	self.font_bold = stub_font
	self.font_h = 16
end
function DialogBase:loadUI(t)
	self.uis = t
	for _, u in ipairs(t) do
		u.x = (u.left or 0)
		u.y = (u.top or 0)
	end
end
function DialogBase:setFocus(u) self.focus_ui = u end
function DialogBase:setupUI() end
function DialogBase:mouseEvent() end
function DialogBase:simplePopup(title, text)
	local d = { _kind = "simplePopup", title = title, text = text }
	registered_dialogs[#registered_dialogs + 1] = d
	return d
end
function DialogBase:simpleLongPopup(title, text, w)
	local d = { _kind = "simpleLongPopup", title = title, text = text, w = w }
	registered_dialogs[#registered_dialogs + 1] = d
	return d
end
function DialogBase:yesnoPopup(title, text, fct)
	local d = { _kind = "yesnoPopup", title = title, text = text, fct = fct }
	registered_dialogs[#registered_dialogs + 1] = d
	return d
end
function DialogBase:yesnoLongPopup(title, text, w, fct, yes_text, no_text)
	local d = { _kind = "yesnoLongPopup", title = title, text = text, w = w, fct = fct, yes_text = yes_text, no_text = no_text }
	registered_dialogs[#registered_dialogs + 1] = d
	return d
end
function DialogBase:triggerHook() end
function DialogBase:makeKeyChar(i) return string.char(96 + ((i - 1) % 26) + 1) end

-- =========================================================================
-- 1. Dialog:listPopup() mobile clamping (360px safe height), select_fct=true,
--    unregister-before-callback, empty-list safety, & desktop unchanged
-- =========================================================================
is_mobile_flag = true
safe_w, safe_h = 640, 360
game.w, game.h = safe_w, safe_h
local picked = nil
local unregistered_before_cb = false
local lp_list = {
	{ name = "Alpha", id = 1 },
	{ name = "Beta", id = 2 },
	{ name = "Gamma", id = 3 },
	{ name = "Delta", id = 4 },
	{ name = "Epsilon", id = 5 },
}
local d_short
d_short = DialogBase:listPopup("Pick One", "Choose carefully:", lp_list, 260, 200, function(it)
	picked = it
	unregistered_before_cb = (d_short ~= nil) and (not game:hasDialog(d_short))
end, true) -- pass boolean true for select_fct (N6)
check(d_short.c_list and d_short.c_list._kind == "VariableList", "1a: mobile listPopup uses VariableList")
check(d_short.c_list.min_items_shown == 0, "1b: mobile listPopup passes min_items_shown=0 (M3)")
check(d_short.c_list.h <= d_short.c_list.max_height, "1c: mobile listPopup height strictly <= max_height in 360px safe area")
d_short.c_list:select(1) -- must NOT throw even though select_fct == true!
d_short.key:triggerVirtual("ACCEPT")
check(picked and picked.id == 1, "1d: mobile listPopup ACCEPT invokes fct(item)")
check(unregistered_before_cb, "1e: mobile listPopup unregisters BEFORE invoking fct(item)")

local item_fct_called = nil
local d_mob2 = DialogBase:listPopup("No Desc", "", {
	{ name = "Custom", id = 2, fct = function(it) item_fct_called = it.id end },
}, 260, 200, function() picked = "wrong" end)
check(d_mob2.c_desc == nil and #d_mob2.uis == 1, "1f: mobile listPopup skips desc/separator when text is empty")
d_mob2.c_list.sel = 1
d_mob2.key:triggerVirtual("ACCEPT")
check(item_fct_called == 2, "1g: mobile listPopup item.fct takes precedence")
game:unregisterDialog(d_mob2)

local exit_called = false
local d_empty = DialogBase:listPopup("Empty", "Nothing here", {}, 260, 200, function(it) exit_called = (it == nil) end)
d_empty.key:triggerVirtual("ACCEPT")
check(game:hasDialog(d_empty), "1h: empty listPopup ACCEPT is safe no-op")
d_empty.key:triggerVirtual("EXIT")
check(exit_called and not game:hasDialog(d_empty), "1i: mobile listPopup EXIT invokes fct() and unregisters")

is_mobile_flag = false
last_created.List = nil
local d_desk = DialogBase:listPopup("Desktop", "Desc", lp_list, 300, 200, function() end)
check(last_created.List ~= nil and last_created.List._kind == "List", "1j: desktop listPopup still uses classic List")
game:unregisterDialog(d_desk)

safe_w, safe_h = 900, 420
game.w, game.h = safe_w, safe_h

-- =========================================================================
-- 2. LanguageSelect.lua mobile button_style & min_items_shown=0
-- =========================================================================
is_mobile_flag = true
local LanguageSelect = require "engine.dialogs.LanguageSelect"
local ls = LanguageSelect.new()
check(ls.c_list and ls.c_list.button_style == true and ls.c_list.min_items_shown == 0 and ls.c_list.min_item_h >= 44,
	"2a: LanguageSelect uses button_style, min_items_shown=0, >=44dp on mobile")
is_mobile_flag = false
local ls_desk = LanguageSelect.new()
check(ls_desk.c_list and not ls_desk.c_list.button_style, "2b: LanguageSelect desktop unchanged")

-- =========================================================================
-- 3. SentientWeapon.lua passes height into Button.new (Major-1/N3)
-- =========================================================================
is_mobile_flag = true
local fake_weapon = {
	name = "Voice of Telos",
	unused_stats = 2,
	wielder = { combat_spellpower = 12, combat_spellcrit = 4 },
	factory_settings = {
		mins = { combat_spellpower = 6, combat_spellcrit = 2 },
		maxes = { combat_spellpower = 24, combat_spellcrit = 10 },
	},
}
local fake_player_sw = {
	clone = function(self) return self end,
	getInven = function() return {} end,
	takeoffObject = function() return fake_weapon end,
	addObject = function() end,
}
game.player = fake_player_sw
local SentientWeapon = require "mod.dialogs.SentientWeapon"
local sw_mob = SentientWeapon.new({ actor = fake_player_sw, o = fake_weapon })
check(sw_mob.b_dec and sw_mob.b_inc and sw_mob.b_done, "3a: SentientWeapon mobile has - / + / Done buttons")
check(sw_mob.b_dec._ctor_args.height >= 44 and sw_mob.b_inc._ctor_args.height >= 44 and sw_mob.b_done._ctor_args.height >= 44,
	"3b: SentientWeapon passes height >= 44 directly into Button.new (Major-1)")
sw_mob.c_list.fct(sw_mob.c_list.list[2], 2, "left")
check(sw_mob.sel == 2 and fake_weapon.wielder.combat_spellcrit == 4, "3c: mobile tap selects without auto-increment")
sw_mob.b_inc.fct()
check(fake_weapon.wielder.combat_spellcrit == 5 and fake_weapon.unused_stats == 1, "3d: + increments stat")
sw_mob.b_dec.fct()
check(fake_weapon.wielder.combat_spellcrit == 4 and fake_weapon.unused_stats == 2, "3e: - decrements stat")

is_mobile_flag = false
local sw_desk = SentientWeapon.new({ actor = fake_player_sw, o = fake_weapon })
check(sw_desk.b_dec == nil, "3f: SentientWeapon desktop unchanged")

-- =========================================================================
-- 4. REAL MobileHotkeyPicker:openTalentConfig() (NO on_configure override!)
--    + Confirm/Auto-Use toggles + on_recover_focus() detail refresh
-- =========================================================================
is_mobile_flag = true
local fake_talents = {
	T_FLAME = { id = "T_FLAME", name = "Flame", mode = "activated" },
	T_PASSIVE = { id = "T_PASSIVE", name = "Armor Training", mode = "passive" },
}
local auto_state = { T_FLAME = nil }
local confirm_state = { T_FLAME = false }
local picker_player = {
	getTalentFromId = function(self, tid) return fake_talents[tid] end,
	isTalentAuto = function(self, t) return auto_state[t.id] end,
	isTalentConfirmable = function(self, t) return confirm_state[t.id] == true end,
	setTalentConfirmable = function(self, tid, v) confirm_state[tid] = v end,
	checkSetTalentAuto = function(self, tid, en, mode) auto_state[tid] = en and mode or nil end,
}
local MobileHotkeyPicker = require "mod.dialogs.MobileHotkeyPicker"
local mhp = MobileHotkeyPicker.new{
	player = picker_player,
	slot = 1,
	items = {
		{ id = "T_FLAME", name = "Flame", kind = "talent", talent = fake_talents.T_FLAME, is_cur_slot = true },
		{ id = "T_PASSIVE", name = "Armor Training", kind = "talent", talent = fake_talents.T_PASSIVE },
		{ id = "OBJ_1", name = "Healing Infusion", kind = "inventory", is_item = true, category = "item" },
	},
	has_cur = true,
	cur_name = "Flame",
	cur_kind = "talent",
	cur_id = "T_FLAME",
}
check(mhp.b_config ~= nil and not mhp.b_config.disabled, "4a: Auto/Confirm enabled for active talent")
registered_dialogs = {}
mhp.b_config.fct() -- exercises REAL openTalentConfig() lightweight Dialog:listPopup!
local cfg_dlg = registered_dialogs[#registered_dialogs]
check(cfg_dlg and cfg_dlg.c_list and #cfg_dlg.c_list.list == 6, "4b: openTalentConfig opens 6-item Confirm+AutoUse listPopup")
-- Pick item 1: set-confirm
cfg_dlg.c_list.sel = 1
cfg_dlg.key:triggerVirtual("ACCEPT")
check(confirm_state.T_FLAME == true, "4c: selecting Confirm enables talent confirmation")
check(mhp.c_desc and tostring(mhp.c_desc.text):find("Confirm: #YELLOW#On"), "4d: detail text refreshes immediately")
-- Pick Auto-Use mode 3 via second openTalentConfig + test on_recover_focus()
mhp.b_config.fct()
cfg_dlg = registered_dialogs[#registered_dialogs]
cfg_dlg.c_list.sel = 4 -- mode 3 ("enemies visible")
cfg_dlg.key:triggerVirtual("ACCEPT")
check(auto_state.T_FLAME == 3, "4e: selecting Auto-Use mode 3 updates player state")
auto_state.T_FLAME = 5 -- simulate external secondary popup change
mhp:on_recover_focus()
check(tostring(mhp.c_desc.text):find("When out of combat"), "4f: on_recover_focus() refreshes Auto-Use detail text")
mhp:selectIndex(2)
check(mhp.b_config.disabled == true, "4g: Auto/Confirm disabled for passive talent")
mhp:selectIndex(3)
check(mhp.b_config.disabled == true, "4h: Auto/Confirm disabled for inventory item")

-- =========================================================================
-- 5. ShowChatLog Game Log tap + pcall safety on corrupt actor (N5)
-- =========================================================================
is_mobile_flag = true
package.loaded["engine.ui.Tab"] = makeWidgetClass("Tab")
package.loaded["engine.ui.Textbox"] = makeWidgetClass("Textbox")
package.loaded["engine.ui.Empty"] = makeWidgetClass("Empty")
package.loaded["engine.ui.Scroll"] = makeWidgetClass("Scroll")
local ShowChatLog = require "mod.dialogs.ShowChatLog"
local actor_a = { name = "Skeleton Archer", getName = function(s) return s.name end, getEntityKind = function() return "actor" end, tooltip = function() return _G.tstring{"Skeleton"} end }
local actor_b = { name = "Orc Warrior", getName = function(s) return s.name end, getEntityKind = function() return "actor" end, tooltip = function() return _G.tstring{"Orc"} end }
local scl = setmetatable({ font_h = 16, iy = 0, ih = 380, dlist = {} }, { __index = ShowChatLog })

opened_charsheets = {}
scl.dlist = { { dh = 0, d = { dduids = { [actor_a] = true } } } }
scl:mouseEvent("left", 10, 5, nil, nil, 10, 5, "button")
check(#opened_charsheets == 1 and opened_charsheets[1] == actor_a, "5a: 1 actor opens CharacterSheet")

-- Corrupt actor throwing in CharacterSheet.new must be caught cleanly via pcall
charsheet_should_throw = true
scl:mouseEvent("left", 10, 5, nil, nil, 10, 5, "button")
charsheet_should_throw = false
check(#opened_charsheets == 1, "5b: CharacterSheet.new failure caught safely without crashing")

registered_dialogs = {}
scl.dlist = { { dh = 0, d = { dduids = { [actor_a] = true, [actor_b] = true } } } }
scl:mouseEvent("left", 10, 5, nil, nil, 10, 5, "button")
local multi_dlg = registered_dialogs[#registered_dialogs]
check(multi_dlg and multi_dlg.c_list and #multi_dlg.c_list.list == 2, "5c: 2 actors open listPopup")
multi_dlg.c_list.sel = 1
multi_dlg.key:triggerVirtual("ACCEPT")
check(#opened_charsheets == 2 and opened_charsheets[2] == actor_b, "5d: listPopup opens chosen actor")

-- =========================================================================
-- 6. REAL TouchManager + Dialog:findTouchTarget() + ShowMap drag panning (B2)
-- =========================================================================
is_mobile_flag = true
local ShowMap = require "mod.dialogs.ShowMap"
game.level = { map = { w = 300, h = 200, moveViewSurround = function() end } }
game.minimap_scroll_x = 10
game.minimap_scroll_y = 10
local sm_big = ShowMap.new()
sm_big.display_x = 50
sm_big.display_y = 30
sm_big.w = sm_big._mobile_mw + 32
sm_big.h = sm_big._mobile_mh + 64
registered_dialogs = { sm_big }
game.dialogs = registered_dialogs

-- Hit test through REAL Dialog:findTouchTarget()!
local hit = sm_big:findTouchTarget(100, 80)
check(hit and type(hit.on_touch_drag) == "function" and hit.no_wheel_fallback == true,
	"6a: Dialog:findTouchTarget forwards mc.on_touch_drag and sets no_wheel_fallback=true (B2)")

-- Drive REAL TouchManager drag from screen (600, 200) -> (576, 188) (dx=-24, dy=-12)
-- With bsize=3, dx=-24 -> +8 tiles, dy=-12 -> +4 tiles (NOT -200 from passing gx as dx!)
local bsz = sm_big.bsize
sm_big._mobile_preview = { x = 5, y = 5 }
-- Register dialog frame zone with touch_resolver matching real Dialog:setupUI()
local dz = sm_big.mouse:registerZone(sm_big.display_x, sm_big.display_y, sm_big.w, sm_big.h, function() end, nil, "dialog_frame")
dz.touch_resolver = function(gx, gy)
	return sm_big:findTouchTarget(gx - sm_big.display_x, gy - sm_big.display_y)
end
TouchManager:reset()
TouchManager:onMouseHandlerChanged(sm_big.mouse)
local start_x, start_y = sm_big.display_x + 120, sm_big.display_y + 80
TouchManager:onTouch(sm_big.mouse, 1, start_x, start_y, 0, 0, 1.0, false, false, 1, 1000)
TouchManager:onTouchMotion(sm_big.mouse, 1, start_x - bsz * 6, start_y - bsz * 4, -bsz * 6, -bsz * 4, 1.0, 1, 1020)
TouchManager:onTouchMotion(sm_big.mouse, 1, start_x - bsz * 8, start_y - bsz * 5, -bsz * 2, -bsz * 1, 1.0, 1, 1040)
TouchManager:onTouch(sm_big.mouse, 1, start_x - bsz * 8, start_y - bsz * 5, 0, 0, 0.0, true, false, 1, 1060)
check(sm_big._mobile_preview == nil, "6b: real TouchManager drag clears _mobile_preview")
check(game.minimap_scroll_x == 18 and game.minimap_scroll_y == 15,
	("6c: real TouchManager drag pans by exact tile steps (+8,+5), got (%d,%d)"):format(game.minimap_scroll_x, game.minimap_scroll_y))

-- Normal-sized map does NOT attach on_touch_drag
game.level = { map = { w = 20, h = 15, moveViewSurround = function() end } }
local sm_small = ShowMap.new()
local hit_small = sm_small:findTouchTarget(20, 20)
check(hit_small and hit_small.on_touch_drag == nil, "6d: normal-sized ShowMap does not attach on_touch_drag")

-- =========================================================================
-- 7. MapMenu cross-level/dead cheat-move invalidation & CreateItem alt_uis
-- =========================================================================
package.loaded["engine.Map"] = { TERRAIN = 1, TRAP = 2, OBJECT = 3, ACTOR = 4, PROJECTILE = 5 }
local MapMenu = require "mod.dialogs.MapMenu"
config.settings.cheat = true
local moved_to = nil
local target_actor = {
	uid = 99,
	name = "Dummy Orc",
	dead = false,
	getName = function(s) return s.name end,
	die = function(self) self.dead = true end,
	move = function(self, x, y, force) moved_to = { x = x, y = y, force = force } end,
}
game.zone = { wilderness = false }
game.player = { x = 1, y = 1, canSee = function() return true end, talents = {} }
game.party = { canControl = function() return false end, canOrder = function() return false end }
local level1 = {
	hasEntity = function(self, e) return e == target_actor and not e.dead end,
	map = setmetatable({ w = 30, h = 30 }, {
		__call = function(self, x, y, kind)
			if x == 5 and y == 5 and kind == 4 then return target_actor end
			if kind == 1 then return {} end
			return nil
		end,
	}),
}
local level2 = {
	hasEntity = function() return false end,
	map = setmetatable({ w = 30, h = 30 }, { __call = function(self, x, y, kind) return kind == 1 and {} or nil end }),
}
game.level = level1
local mm = MapMenu.new(100, 100, 5, 5)
local move_item = nil
for _, it in ipairs(mm.list) do if it.action == "cheat-move" then move_item = it end end
mm:use(move_item)
check(game._cheat_move_actor == target_actor and game._cheat_move_level == level1,
	"7a: MapMenu cheat-move records actor and level")

-- Switching level invalidates cheat-move automatically (M2/Major-4)
game.level = level2
local mm_l2 = MapMenu.new(100, 100, 8, 9)
local found_place = false
for _, it in ipairs(mm_l2.list) do if it.action == "cheat-place" then found_place = true end end
check(not found_place and game._cheat_move_actor == nil and game._cheat_move_level == nil,
	"7b: cross-level MapMenu auto-clears stale _cheat_move_actor")

-- Same-level valid placement succeeds and clears _cheat_move_actor after move
game.level = level1
mm:use(move_item)
local mm_empty = MapMenu.new(100, 100, 8, 9)
local place_item = nil
for _, it in ipairs(mm_empty.list) do if it.action == "cheat-place" then place_item = it end end
check(place_item ~= nil, "7c: same-level empty tile offers cheat-place")
mm_empty:use(place_item)
check(moved_to and moved_to.x == 8 and moved_to.y == 9 and game._cheat_move_actor == nil,
	"7d: cheat-place moves actor and clears _cheat_move_actor")
config.settings.cheat = false

-- CreateItem alt_uis retains b_refresh & non-overlapping o_list.top (Major-6/N4)
is_mobile_flag = true
game.zone.object_list = { { name = "Iron Dagger", define_as = "IRON_DAGGER", rarity = 1 } }
game.zone.finishEntity = function(self, level, kind, e)
	return { name = e.name, identified = true, getDesc = function() return "sample" end }
end
_G.fs = { exists = function() return false end, list = function() return {} end }
local CreateItem = require "mod.dialogs.debug.CreateItem"
local ci = CreateItem.new()
check(ci.b_refresh ~= nil, "7e: CreateItem mobile creates b_refresh")
local base_list_entry = ci.base_uis[1]
check(base_list_entry.top >= math.max(ci.get_global.h, ci.b_refresh.h) + 10,
	"7f: CreateItem base_uis o_list.top does not overlap b_refresh")
if not table.clone then
	function table.clone(t, deep)
		local r = {}
		for k, v in pairs(t) do
			if deep and type(v) == "table" then r[k] = table.clone(v, true) else r[k] = v end
		end
		return r
	end
end
ci.get_global.on_change(true) -- toggle to alt_uis
local alt_has_refresh = false
for _, u in ipairs(ci.alt_uis or {}) do if u.ui == ci.b_refresh then alt_has_refresh = true end end
check(alt_has_refresh and ci.alt_uis[1].top >= math.max(ci.get_global.h, ci.b_refresh.h) + 10,
	"7g: CreateItem alt_uis retains b_refresh and non-overlapping o_list.top")

-- =========================================================================
-- 8. REAL engine.Mouse (areas/areas_name/getZone, NO m.zones!) for Mobile.lua
--    tbuff lazy detail + early cancel + sustain pending-dialog guard + party long-press
-- =========================================================================
is_mobile_flag = true
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.Shader"] = {}
package.loaded["mod.class.uiset.UISet"] = {}
package.loaded["engine.interface.GameTargeting"] = {}
package.loaded["mod.class.Player"] = {}
package.loaded["mod.class.uiset.Minimalist"] = {
	handleEffect = function(self, player, eff_id, e, p, x, y, hs, bx, by, is_first, scale, allow_remove)
		game.mouse:registerZone(bx + x, by + y, hs, hs, function() end, nil, "tbuff" .. eff_id)
	end,
	displayParty = function(self, scale, bx, by)
		for i, a in ipairs(game.party.m_list) do
			game.mouse:registerZone(bx, by + (i - 1) * 40, 40, 40, function() end, nil, "party" .. a.uid)
		end
	end,
	partyOrientStep = function() return 0, 0 end,
}
local Mobile = require "mod.class.uiset.Mobile"
local mob_ui = setmetatable({}, { __index = Mobile })

local long_desc_calls = 0
local active_effects = { EFF_SPEED = { dur = 5 }, EFF_STUN = { dur = 3 } }
local active_sustains = { T_SHIELD = true }
local eff_defs = {
	EFF_SPEED = { desc = "Haste", status = "beneficial", long_desc = function() long_desc_calls = long_desc_calls + 1; return "Move faster" end },
	EFF_STUN = { desc = "Stunned", status = "detrimental", long_desc = function() return "Cannot act" end },
}
local sustain_opens_pending_dialog = false
local test_player = {
	uid = 1,
	dead = false,
	tmp = active_effects,
	tempeffect_def = eff_defs,
	sustain_talents = active_sustains,
	hasEffect = function(self, id) return active_effects[id] ~= nil end,
	removeEffect = function(self, id) active_effects[id] = nil end,
	getTalentFromId = function(self, tid) return { id = tid, name = "Arcane Shield" } end,
	isTalentActive = function(self, tid) return active_sustains[tid] == true end,
	useTalent = function(self, tid)
		if sustain_opens_pending_dialog then
			game:registerDialog({ _kind = "pending_confirm" })
		else
			active_sustains[tid] = nil
		end
	end,
}
game.player = test_player
game.mouse = RealMouse.new() -- REAL engine.Mouse (has areas/areas_name/getZone, NO zones!)

mob_ui:handleEffect(test_player, "EFF_SPEED", eff_defs.EFF_SPEED, active_effects.EFF_SPEED, 0, 0, 32, 0, 0, false, 1, true)
check(long_desc_calls == 0, "8a: _attachMobileTempEffectZone is lazy (0 long_desc calls per frame!)")
local z_speed = game.mouse:getZone("tbuffEFF_SPEED")
check(z_speed ~= nil and type(z_speed.on_long_press) == "function",
	"8b: REAL engine.Mouse:getZone finds tbuff zone with on_long_press (B1)")

-- Short tap formats detail lazily & opens yesnoLongPopup
registered_dialogs = {}
game.dialogs = registered_dialogs
z_speed.fct("left", 5, 5, nil, nil, 5, 5, "button")
check(long_desc_calls == 1, "8c: detail formatted lazily on tap")
check(registered_dialogs[#registered_dialogs]._kind == "yesnoLongPopup", "8d: cancellable tbuff tap opens yesnoLongPopup")

-- Long-press triggers haptic + yesnoPopup confirmation -> removes effect
haptic_calls = {}
registered_dialogs = {}
game.dialogs = registered_dialogs
z_speed.on_long_press()
check(haptic_calls[#haptic_calls] == 2 and registered_dialogs[#registered_dialogs]._kind == "yesnoPopup",
	"8e: long-press on cancellable tbuff opens yesnoPopup")
registered_dialogs[#registered_dialogs].fct(true)
check(active_effects.EFF_SPEED == nil, "8f: confirming cancel removes effect")

-- Sustain deactivation when useTalent opens a pending dialog must NOT reopen overview on top (M1/Major-5)
sustain_opens_pending_dialog = true
registered_dialogs = {}
game.dialogs = registered_dialogs
mob_ui:openAllStatusOverviewDialog()
local ov = registered_dialogs[#registered_dialogs]
local sus_idx = nil
for i, it in ipairs(ov.c_list.list) do if it.tid == "T_SHIELD" then sus_idx = i end end
check(sus_idx ~= nil, "8g: overview lists sustain")
ov.c_list.sel = sus_idx
ov.key:triggerVirtual("ACCEPT")
local sus_det = registered_dialogs[#registered_dialogs]
sus_det.fct(true)
local sus_conf = registered_dialogs[#registered_dialogs]
registered_dialogs = {}
game.dialogs = registered_dialogs
sus_conf.fct(true)
check(#registered_dialogs == 1 and registered_dialogs[1]._kind == "pending_confirm",
	"8h: overview does NOT reopen on top when useTalent opens a pending dialog (M1/Major-5)")

-- Party portrait long-press against REAL engine.Mouse:getZone + canOrder/canControl gating
local ordered_actor, controlled_actor = nil, nil
local ally = { uid = 777, dead = false, name = "Alchemist Golem", getName = function(s) return s.name end }
game.party = {
	m_list = { test_player, ally },
	members = {
		[test_player] = { control = "full", orders = false },
		[ally] = { control = "full", orders = true },
	},
	canOrder = function(self, a) return a == ally end,
	canControl = function(self, a) return a == ally end,
	giveOrders = function(self, a) ordered_actor = a end,
	setPlayer = function(self, a) controlled_actor = a end,
}
game.mouse = RealMouse.new()
mob_ui:displayParty(1, 0, 0)
local z_ally = game.mouse:getZone("party777")
check(z_ally ~= nil and type(z_ally.on_long_press) == "function",
	"8i: REAL engine.Mouse:getZone finds party777 with on_long_press (B1)")
registered_dialogs = {}
game.dialogs = registered_dialogs
z_ally.on_long_press()
local pmenu = registered_dialogs[#registered_dialogs]
check(pmenu and pmenu.c_list and #pmenu.c_list.list == 3, "8j: party long-press opens 3-action menu")
pmenu.c_list.sel = 1
pmenu.key:triggerVirtual("ACCEPT")
check(ordered_actor == ally, "8k: Give Orders invokes game.party:giveOrders(a)")

-- R1: explicit false from canOrder/canControl is NOT overridden by truthy def.orders/def.control
game.party.canOrder = function() return false end
game.party.canControl = function() return false end
game.mouse = RealMouse.new()
mob_ui:displayParty(1, 0, 0)
local z_ally_denied = game.mouse:getZone("party777")
registered_dialogs = {}
game.dialogs = registered_dialogs
z_ally_denied.on_long_press()
local pmenu_denied = registered_dialogs[#registered_dialogs]
check(pmenu_denied and pmenu_denied.c_list and #pmenu_denied.c_list.list == 1 and pmenu_denied.c_list.list[1].action == "inspect",
	"8l: R1 explicit false from canOrder/canControl is never overridden by def.orders/def.control")

-- R2: MobileHotkeyPicker narrow header includes compact Auto/Confirm status badge
local MobileHotkeyPicker = require "mod.dialogs.MobileHotkeyPicker"
local mhp_narrow = MobileHotkeyPicker.new(picker_player, 1, function() end)
local nhdr = mhp_narrow:_formatNarrowHeader({
	kind = "talent",
	tid = "T_RUSH",
	name = "Rush",
	talent = picker_player:getTalentFromId("T_RUSH"),
})
check(nhdr:find("Auto:", 1, true) ~= nil and nhdr:find("Confirm:", 1, true) ~= nil,
	"8m: R2 MobileHotkeyPicker:_formatNarrowHeader includes Auto/Confirm status badge")

-- R3: ShowChatLog wraps throwing getEntityKind() and getName() inside pcall
local bad_kind_entity = {
	getEntityKind = function() error("corrupt kind") end,
	getName = function() return "BadKind" end,
}
local bad_name_actor = {
	getEntityKind = function() return "actor" end,
	getName = function() error("corrupt name") end,
	name = "FallbackActor",
}
local ok_actor = {
	getEntityKind = function() return "actor" end,
	getName = function() return "GoodActor" end,
}
scl.dlist = { { dh = 0, d = { dduids = { [bad_kind_entity] = true, [bad_name_actor] = true, [ok_actor] = true } } } }
registered_dialogs = {}
game.dialogs = registered_dialogs
local ok_r3, err_r3 = pcall(function()
	scl:mouseEvent("left", 10, 5, nil, nil, 10, 5, "button")
end)
check(ok_r3 and #registered_dialogs == 1 and registered_dialogs[1].c_list and #registered_dialogs[1].c_list.list == 2,
	"8n: R3 ShowChatLog safely ignores throwing getEntityKind and survives throwing getName: " .. tostring(err_r3))

-- M2: Verify Game.lua desktop Ctrl+Shift+Alt+right-click cheat move/place matches MapMenu.lua contract
do
	local f = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local game_src = f:read("*a")
	f:close()
	local s_idx = assert(game_src:find("-- Cheat kill", 1, true), "M2: Cheat kill block found in Game.lua")
	local snippet = game_src:sub(s_idx, s_idx + 1200)
	check(snippet:find("game._cheat_move_level = game.level", 1, true) ~= nil,
		"8o: M2 Game.lua sets game._cheat_move_level = game.level on desktop cheat-move")
	check(snippet:find("game._cheat_move_level == game.level", 1, true) ~= nil
		and snippet:find("game.level:hasEntity(act)", 1, true) ~= nil
		and snippet:find("not game.level.map(tmx, tmy, Map.ACTOR)", 1, true) ~= nil,
		"8p: M2 Game.lua validates level, hasEntity, and destination occupancy on desktop cheat-place")
end

-- =========================================================================
-- 9. LevelupDialog mobile Detailed/Simple talent description toggle ('x' equiv)
-- =========================================================================
_G.lpeg = {
	R = function() local p = {}; setmetatable(p, { __add = function() return p end, __mul = function() return p end, __pow = function() return p end }); return p end,
	P = function() local p = {}; setmetatable(p, { __add = function() return p end, __mul = function() return p end, __pow = function() return p end }); return p end,
	S = function() local p = {}; setmetatable(p, { __add = function() return p end, __mul = function() return p end, __pow = function() return p end }); return p end,
}
_G.mod = _G.mod or {}
_G.mod.class = _G.mod.class or {}
_G.mod.class.interface = _G.mod.class.interface or {}
_G.mod.class.interface.TooltipsData = _G.mod.class.interface.TooltipsData or {}
package.loaded["mod.class.interface.TooltipsData"] = _G.mod.class.interface.TooltipsData
package.loaded["engine.ui.UIContainer"] = { new = function(t) return t or {} end }
package.loaded["engine.ui.Empty"] = { new = function(t) return { w = (t and t.width) or 0, h = (t and t.height) or 0 } end }
package.loaded["engine.DamageType"] = {}
package.loaded["engine.FontPackage"] = { getFont = function() return "/data/font/DroidSans.ttf", 14 end }
core.display.newFont = core.display.newFont or function()
	return { lineSkip = function() return 18 end, size = function(_, s) return #(s or "") * 8, 18 end }
end
core.display.size = core.display.size or function() return game.w, game.h end
util.getval = util.getval or function(v, ...) if type(v) == "function" then return v(...) end return v end
package.loaded["mod.dialogs.elements.StatusBox"] = { new = function(t) return { w = (t and t.width) or 100, h = 24 } end }
package.loaded["mod.dialogs.elements.TalentTrees"] = {
	new = function(t)
		local o = {
			w = (t and t.width) or 120,
			h = (t and t.height) or 200,
			updateTooltip = function(self) self._tooltip_updated = (self._tooltip_updated or 0) + 1 end,
			redrawAllItems = function() end,
		}
		return o
	end,
}
_G.engine = _G.engine or {}
_G.engine.Birther = { birth_descriptor_def = {} }

local saved_settings = {}
game.saveSettings = function(self, k, v) saved_settings[k] = v end
game.uiset = game.uiset or {}
game.uiset.hotkeys_display_icons = {}
config.settings.tome = { show_detailed_talents_desc = false }

local function make_levelup_actor()
	local tdef = { id = "T_SLASH", name = "Slash", points = 5, mode = "activated" }
	local function make_tstr(s)
		local obj = { s }
		function obj:toTString() return self end
		function obj:tokenize() return self end
		function obj:merge(o) return self end
		function obj:diffWith() return make_tstr(s) end
		return obj
	end
	local a = {
		uid = 501,
		level = 5,
		name = "Hero",
		unused_stats = 3,
		unused_talents = 2,
		unused_generics = 1,
		unused_talents_types = 1,
		unused_prodigies = 0,
		inscriptions_slots_added = 0,
		max_inscriptions = 3,
		talents = { T_SLASH = 2 },
		talents_types = { ["technique/combat"] = true },
		talents_types_mastery = {},
		talents_types_def = { ["technique/combat"] = { name = "Combat", description = "desc", min_lev = 0, talents = { tdef } } },
		getName = function(self) return self.name end,
		getTalentFromId = function(self, tid) return tdef end,
		getTalentLevelRaw = function(self, t) return 2 end,
		getTalentLevel = function(self, t) return 2 end,
		getTalentReqDesc = function(self, tid, add) return make_tstr("Req") end,
		getTalentFullDescription = function(self, t, add) return make_tstr("Desc+" .. tostring(add or 0)) end,
		knowTalentType = function() return true end,
		capLastLearntTalents = function() end,
		lastLearntTalentsMax = function() return 4 end,
		getTalentMastery = function() return 1.0 end,
		alterTalentLevelRaw = function(self, t, traw) return traw end,
		clone = function(self)
			local c = {}
			for k, v in pairs(self) do c[k] = v end
			return c
		end,
	}
	return a
end

-- Wrap tstring:diffMulti for advanced mode rendering in test harness
local orig_tstring = _G.tstring
_G.tstring = setmetatable({}, {
	__call = function(_, t)
		local obj = orig_tstring(t)
		obj.diffMulti = function(_, list, cb)
			local res = _G.tstring{}
			res:add("MULTI(" .. tostring(#list) .. ")")
			return res
		end
		return obj
	end,
})
_G.tstring.diffMulti = function(_, list)
	local res = _G.tstring{}
	res:add("MULTI(" .. tostring(#list) .. ")")
	return res
end

local LevelupDialog = require "mod.dialogs.LevelupDialog"
local orig_lu_genlist = LevelupDialog.generateList
LevelupDialog.generateList = function(self)
	self.ctree = {}
	self.gtree = {}
	self.tree_stats = {}
end

local function check_levelup_bar_disjoint(ld, tag)
	local items = {}
	local bar_btns = { ld.b_mobile_minus, ld.b_mobile_primary or ld.b_mobile_plus, ld.b_mobile_detail, ld.b_mobile_cancel, ld.b_mobile_confirm }
	if ld.b_mobile_unlock then bar_btns[#bar_btns + 1] = ld.b_mobile_unlock end
	if ld.t_mobile_sel then bar_btns[#bar_btns + 1] = ld.t_mobile_sel end
	local lookup = {}
	for _, b in ipairs(bar_btns) do lookup[b] = true end
	for _, entry in ipairs(ld.uis or {}) do
		if lookup[entry.ui] then
			local x1 = entry.left or (entry.right and (ld.iw - entry.right - entry.ui.w)) or 0
			local x2 = x1 + entry.ui.w
			items[#items + 1] = { x1 = x1, x2 = x2, name = entry.ui.text or "sel" }
		end
	end
	table.sort(items, function(a, b) return a.x1 < b.x1 end)
	check(#items == #bar_btns, tag .. ": all bottom bar widgets placed")
	check(items[1].x1 >= 0 and items[#items].x2 <= ld.iw, tag .. ": bottom bar fits within dialog inner width")
	for i = 1, #items - 1 do
		check(items[i].x2 <= items[i + 1].x1,
			("%s: no overlap between %s (%d..%d) and %s (%d..%d)"):format(
				tag, tostring(items[i].name), items[i].x1, items[i].x2, tostring(items[i + 1].name), items[i + 1].x1, items[i + 1].x2))
	end
end

-- 9a: Ultra-narrow mobile 320x240 (compact Dtl:OFF/ON label + zero overlap)
is_mobile_flag = true
safe_w, safe_h = 320, 240
game.w, game.h = 320, 240
local ld_320 = LevelupDialog.new(make_levelup_actor())
check(ld_320.b_mobile_detail ~= nil and ld_320.b_mobile_detail.text == "Dtl:OFF",
	"9a0: 320x240 LevelupDialog uses compact Dtl:OFF label (R4)")
check_levelup_bar_disjoint(ld_320, "9a1(320x240)")

-- 9a: Narrow mobile 800x360
safe_w, safe_h = 800, 360
game.w, game.h = 800, 360
local ld_narrow = LevelupDialog.new(make_levelup_actor())
check(ld_narrow.b_mobile_detail ~= nil, "9a: LevelupDialog mobile creates b_mobile_detail")
check(ld_narrow.b_mobile_detail.text == "Detail: OFF", "9b: initial label reflects show_detailed_talents_desc=false")
check_levelup_bar_disjoint(ld_narrow, "9c(800x360)")

-- Track c_desc updates when tapping b_mobile_detail with a selected talent
local desc_switches = {}
ld_narrow.c_desc.erase = function() end
ld_narrow.c_desc.switchItem = function(self, item, text)
	desc_switches[#desc_switches + 1] = text.toString and text:toString() or tostring(text)
end
ld_narrow.selected_item = { talent = "T_SLASH", rawname = "Slash" }

-- Tap toggle -> ON
ld_narrow.b_mobile_detail.fct()
check(config.settings.tome.show_detailed_talents_desc == true, "9d: tapping b_mobile_detail enables detailed desc")
check(saved_settings["tome.show_detailed_talents_desc"] == "tome.show_detailed_talents_desc = true\n",
	"9e: tapping b_mobile_detail persists setting via game:saveSettings")
check(ld_narrow.b_mobile_detail.text == "Detail: ON", "9f: button label updates to Detail: ON")
check(#desc_switches == 1 and desc_switches[1]:find("MULTI", 1, true) ~= nil,
	"9g: tapping b_mobile_detail refreshes c_desc with advanced multi-level description")
check(desc_switches[1]:find("Press 'x'", 1, true) == nil and desc_switches[1]:find("Tap 'Detail'", 1, true) ~= nil,
	"9h: mobile talent desc replaces desktop Press 'x' hint with mobile Tap 'Detail' hint")

-- Tap toggle again -> OFF
ld_narrow.b_mobile_detail.fct()
check(config.settings.tome.show_detailed_talents_desc == false and ld_narrow.b_mobile_detail.text == "Detail: OFF",
	"9i: second tap toggles back to simple mode and Detail: OFF")
check(#desc_switches == 2 and desc_switches[2]:find("Press 'x'", 1, true) == nil and desc_switches[2]:find("Tap 'Detail'", 1, true) ~= nil,
	"9j: simple mobile talent desc uses mobile hint")

-- 9k: Tablet 1280x800 zero overlap
safe_w, safe_h = 1280, 800
game.w, game.h = 1280, 800
local ld_tab = LevelupDialog.new(make_levelup_actor())
check_levelup_bar_disjoint(ld_tab, "9k(1280x800)")

-- 9l: Desktop unchanged (no b_mobile_detail, keeps Press 'x' hint)
is_mobile_flag = false
local ld_pc = LevelupDialog.new(make_levelup_actor())
check(ld_pc.b_mobile_detail == nil, "9l: desktop LevelupDialog does not create b_mobile_detail")
local pc_tstr = ld_pc:getTalentDesc({ talent = "T_SLASH", rawname = "Slash" })
local pc_desc = pc_tstr.toString and pc_tstr:toString() or tostring(pc_tstr)
check(pc_desc:find("Press 'x'", 1, true) ~= nil, "9m: desktop LevelupDialog retains Press 'x' prompt")
LevelupDialog.generateList = orig_lu_genlist

print(("mobile_right_click_65_test: ALL %d CHECKS PASSED"):format(passed))
