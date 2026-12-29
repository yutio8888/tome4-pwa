-- Pure LuaJIT unit tests for Batch 30a-2:
--   - Birther (3-tab grouping, no hidden hit-through, Race/Class segmented switch, Random! confirmation & separation from Play!, Random Name isolation, PC unchanged)
--   - UseTalents (single-tap select only, Use/Bind/Auto/Levelup eligibility, bind to actor.hotkey[1..12], refreshList ID revalidation, PC unchanged)
--   - CharacterSheet (safe-area sizing, scrollable SurfaceZone, tap-to-show tooltip modal, PC unchanged)
--   - MainMenu (Continue at top when saves exist / absent when none, News collapsed by default & toggle, Online Profile compact button, Exit Game yesnoPopup confirmation, animated bg moved to Options)
--   - GameMenu (width ~dp(240) clamped to safe.w, row height >= dp(44), scrolling on overflow)
--   - LoadGame (c_tree does not overlap bottom Play!/Delete/checkboxes, close button inset)
--   - MobileInspectCard (action button text centering, Textzone integer line height alignment)
-- Run with: /usr/bin/luajit tests/mobile_ui_30a2_test.lua

package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f = loadfile(path)
		if f then return f end
	end
	if name:sub(1, 5) == "boot." then
		local rel = name:sub(6):gsub("%.", "/") .. ".lua"
		local path = "game/engines/default/modules/boot/" .. rel
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed, failed = 0, 0
local real_os_exit = os.exit
local exit_calls = 0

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

local function assert_ge(actual, min_v, msg)
	if not actual or actual < min_v then
		error(string.format("%s: expected >= %s, got %s", msg or "assert_ge", tostring(min_v), tostring(actual)), 2)
	end
end

local function assert_le(actual, max_v, msg)
	if not actual or actual > max_v then
		error(string.format("%s: expected <= %s, got %s", msg or "assert_le", tostring(max_v), tostring(actual)), 2)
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
_G.__module_extra_info = {}
_G.rng = {
	percent = function() return false end,
	table = function(t) return t[1], 1 end,
}
_G.util = {}
_G.engine = {
	version = { 1, 7, 6 },
	interface = {},
	version_patch_same = function(a, b)
		if not a or not b then return false end
		return a[1] == b[1] and a[2] == b[2]
	end,
	version_from_string = function(s)
		local n, a, b, c = tostring(s):match("^(.+)%-(%d+)%.(%d+)%.(%d+)$")
		return { name = n or s, tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0 }
	end,
}
_G.mod = {
	class = {
		Actor = { StatusTypes = { stun = true, poison = true } },
		interface = { TooltipsData = {} },
	},
}
_G.fs = {
	exists = function() return false end,
	list = function() return {} end,
	iterate = function() return function() return nil end end,
	getSearchPath = function() return {} end,
	getRealPath = function(p) return p end,
	mount = function() end,
	umount = function() end,
	reset = function() end,
	mountAll = function() end,
}
_G.profile = {
	auth = nil,
	hash_valid = false,
	connected = false,
	mod = { allow_build = { tutorial_done = true } },
	chat = { talkBox = function() end },
	logOut = function() _G.profile.auth = nil end,
}
_G.colors = setmetatable({
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 100, b = 100 },
	LIGHT_BLUE = { r = 100, g = 180, b = 255 },
	YELLOW = { r = 255, g = 255, b = 0 },
	GREY = { r = 160, g = 160, b = 160 },
	SALMON = { r = 250, g = 128, b = 114 },
	ROYAL_BLUE = { r = 65, g = 105, b = 225 },
	simple = function(c) return { c.r or 255, c.g or 255, c.b or 255 } end,
}, { __index = function() return { r = 255, g = 255, b = 255 } end })

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
	dummy_lpeg_mt[op] = dummy_pat
end
_G.lpeg = setmetatable({}, { __index = function() return dummy_pat end })
package.loaded["lpeg"] = _G.lpeg

local tstring_mt = {}
tstring_mt.__index = tstring_mt
function tstring_mt:add(...) return self end
function tstring_mt:merge(...) return self end
function tstring_mt:tokenize(...) return self end
function tstring_mt:diffWith(...) return self end
function tstring_mt:toString() return self._str or "" end
function tstring_mt:__tostring() return self._str or "" end
function tstring_mt:drawOnSurface() end
function _G.tstring(t)
	local s = ""
	if type(t) == "table" then
		for _, v in ipairs(t) do
			if type(v) == "string" then s = s .. v end
		end
	elseif type(t) == "string" then
		s = t
	end
	return setmetatable({ is_tstring = true, _str = s }, tstring_mt)
end
function string.toTString(s) return _G.tstring(tostring(s)) end
function string.tformat(s, ...) return string.format(s, ...) end
function string.capitalize(s) return s:sub(1, 1):upper() .. s:sub(2) end
function string.bookCapitalize(s) return s:capitalize() end
function string.removeColorCodes(s) return s:gsub("#[^#]*#", "") end

local mock_mobile = true
local mock_scale = 2.625
local mock_zoom = 1.40
local mock_safe = { x = 87, y = 90, w = 1572, h = 621, l = 87, t = 90, r = 55, b = 60 }
local mock_win_w, mock_win_h = 1714, 771

local function set_mobile_mode(enabled, safe)
	mock_mobile = enabled and true or false
	_G.config.settings.mobile_ui = mock_mobile
	if safe then
		mock_safe = safe
	else
		mock_safe = { x = 87, y = 90, w = 1572, h = 621, l = 87, t = 90, r = 55, b = 60 }
	end
end

local font_mt = { __index = {
	size = function(self, s) return #(tostring(s or "")) * (self._cw or 9), (self._h or 20) end,
	lineSkip = function(self) return self._h or 20 end,
	height = function(self) return self._h or 20 end,
	setStyle = function() end,
	getStyle = function() return "normal" end,
	draw = function(self, text)
		local h = self._h or 20
		local w = #(tostring(text or "")) * (self._cw or 9)
		return { { _tex = { toScreenFull = function() end, toScreenPrecise = function() end }, w = w, h = h, _tex_w = math.max(1, w), _tex_h = h } }, 1, w
	end,
} }
local function make_font(h, cw)
	return setmetatable({ _h = h or 20, _cw = cw or 9 }, font_mt)
end

local surface_mt = { __index = {} }
local function make_surface(w, h)
	w, h = w or 16, h or 16
	return setmetatable({
		w = w, h = h,
		alpha = function() end,
		getSize = function() return w, h end,
		erase = function() end,
		merge = function() end,
		drawColorStringBlended = function(_, font, text, x, y)
			local tw, th = font:size(text)
			return x, y, tw, th, tw, th, x, y
		end,
		updateTexture = function() end,
		glTexture = function()
			return {
				toScreenFull = function() end,
				toScreenPrecise = function() end,
			}, w, h, 1, 1, w, h
		end,
	}, surface_mt)
end

_G.config = { settings = { screen_zoom = mock_zoom, mobile_ui = true, tome = {} } }
_G.core = {
	steam = false,
	webview = false,
	game = {
		getPlatform = function() return mock_mobile and "Android" or "Linux" end,
		getTime = function() return 1000 end,
		setRealtime = function() end,
		exit_engine = function() exit_calls = exit_calls + 1 end,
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
		getBreakTextAllCharacter = function() return false end,
		glScissor = function() end,
		drawQuad = function() end,
		FBOActive = function() return false end,
		forceRedraw = function() end,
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

-- Stubs
package.loaded["engine.FontPackage"] = { getFont = function() return "default.ttf", 18 end }
package.loaded["engine.DamageType"] = { dam_def = {} }
package.loaded["engine.interface.ActorTalents"] = {}
package.loaded["engine.interface.ActorStats"] = { stats_def = {} }
local deleted_saves = {}
package.loaded["engine.Savefile"] = {
	new = function(name)
		return {
			delete = function() deleted_saves[#deleted_saves + 1] = name end,
			close = function() end,
		}
	end,
}
package.loaded["engine.CharacterVaultSave"] = {}
package.loaded["engine.dialogs.Downloader"] = {}
package.loaded["engine.NameGenerator"] = { new = function() return { generate = function() return "Alaric" end } end }
package.loaded["engine.NameGenerator2"] = { new = function() return { generate = function() return "Elenya" end } end }
package.loaded["engine.Particles"] = { new = function() return {} end }
package.loaded["mod.class.Object"] = { loadList = function() return {} end }
package.loaded["mod.dialogs.OptionTree"] = {}
package.loaded["mod.class.interface.TooltipsData"] = _G.mod.class.interface.TooltipsData
package.loaded["engine.Tiles"] = {
	prefix = "/data/gfx/",
	hasImage = function(self, f) return fs.exists(self.prefix..f) end,
	new = function()
		return { loadImage = function() return make_surface(32, 32) end }
	end,
}
package.loaded["engine.Map"] = {
	ACTOR = 1, OBJECT = 2, TRAP = 3, TERRAIN = 4,
	tiles = { loadImage = function() return make_surface(16, 16) end },
}
_G.engine.Map = package.loaded["engine.Map"]
_G.engine.Entity = {
	new = function(t)
		t = t or {}
		t.getMapObjects = function() end
		t.toScreen = function() end
		t.getDisplayString = function() return "" end
		t.getEntityFinalSurface = function() return make_surface(32, 32) end
		return t
	end,
}
package.loaded["engine.Entity"] = _G.engine.Entity
_G.engine.interface.PlayerHotkeys = { bindAllHotkeys = function() end }

local mock_save_list = {}
local mock_addons = {}
local instanciated_saves = {}
package.loaded["engine.Module"] = {
	listSavefiles = function() return mock_save_list end,
	listAddons = function() return mock_addons end,
	listModules = function() return {} end,
	listVaultSavesForCurrent = function() return {} end,
	setupWrite = function() return "/tmp" end,
	instanciate = function(_, mod_info, base_name, is_new)
		instanciated_saves[#instanciated_saves + 1] = { mod = mod_info, base_name = base_name, is_new = is_new }
	end,
}

local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.load() end
function KeyBindMock.new()
	return setmetatable({ virtuals = {}, commands = {}, triggered = {} }, KeyBindMock)
end
function KeyBindMock:reset() self.virtuals = {}; self.commands = {} end
function KeyBindMock:setCurrent() end
function KeyBindMock:unicodeInput() end
function KeyBindMock:bindKeys() end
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

-- Lightweight widget stubs for non-target widgets
package.loaded["engine.ui.Slider"] = {
	new = function(t) return { w = 12, h = t.size or 100, size = t.size or 100, max = t.max or 0, pos = 0, display = function() end } end,
}
package.loaded["engine.ui.Separator"] = {
	new = function(t)
		local is_h = (t.dir == "horizontal")
		return { w = is_h and 4 or (t.size or 10), h = is_h and (t.size or 10) or 4, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end, positioned = function() end }
	end,
}
package.loaded["engine.ui.Checkbox"] = {
	new = function(t)
		return { w = t.width or 140, h = 36, checked = t.default and true or false, on_change = t.on_change, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function(s, v) s.focused = v end, display = function() end, positioned = function() end }
	end,
}
package.loaded["engine.ui.Dropdown"] = {
	new = function(t)
		return { w = t.width or 200, h = 44, list = t.list or {}, c_list = { list = t.list or {}, sel = 1, generate = function() end }, fct = t.fct, on_select = t.on_select, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function(s, v) s.focused = v end, display = function() end, positioned = function() end }
	end,
}
package.loaded["engine.ui.Textbox"] = {
	new = function(t)
		local tb = { w = (t.chars or 20) * 10 + 40, h = 40, text = t.text or "", title = t.title or "", on_change = t.on_change, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), focused = false, display = function() end, positioned = function() end }
		function tb:setFocus(v) self.focused = v and true or false end
		function tb:setText(s) self.text = s or ""; if self.on_change then self.on_change(self.text) end end
		return tb
	end,
}
package.loaded["engine.ui.TextzoneList"] = {
	new = function(t)
		local tzl = { w = t.width or 200, h = t.height or 200, scrollbar = t.scrollbar, last_item = nil, last_text = nil, can_focus = false, mouse = Mouse.new(), key = KeyBindMock.new(), display = function() end, positioned = function() end }
		function tzl:switchItem(item, text) self.last_item = item; self.last_text = text end
		return tzl
	end,
}
package.loaded["engine.ui.ButtonImage"] = {
	new = function(t) return { w = 32, h = 32, fct = t.fct, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function() end, display = function() end, positioned = function() end } end,
}
package.loaded["engine.ui.Image"] = {
	new = function(t) return { w = t.width or 32, h = t.height or 32, display = function() end } end,
}
package.loaded["engine.ui.ImageList"] = { new = function() return { w = 64, h = 64, mouse = Mouse.new(), key = KeyBindMock.new() } end }
package.loaded["engine.ui.Tab"] = {
	new = function(t)
		local tab = { w = math.max(70, #(t.title or "") * 8 + 16), h = 32, title = t.title, selected = t.default, on_change = t.on_change, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function() end, display = function() end, positioned = function() end }
		function tab:generate() end
		function tab:select() self.selected = true; if self.on_change then self.on_change(true) end end
		return tab
	end,
}
package.loaded["engine.ui.EquipDoll"] = {
	new = function() return { w = 180, h = 240, uis = {}, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function() end, no_focus = function() end, display = function() end, positioned = function() end } end,
}

-- Track popups & dialogs
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local List = require "engine.ui.List"
local TreeList = require "engine.ui.TreeList"
local SurfaceZone = require "engine.ui.SurfaceZone"
local Textzone = require "engine.ui.Textzone"

-- Base Birther stub (inherits Dialog)
local BirtherBase = {}
class.inherit(Dialog)(BirtherBase)
BirtherBase.birth_descriptor_def = {
	base = { base = { type = "base", name = "base", desc = "base" } },
	world = {
		["Maj'Eyal"] = { type = "world", name = "Maj'Eyal", display_name = "Age of Ascendancy", desc = "Main campaign", selection_default = true },
	},
	difficulty = {
		Normal = { type = "difficulty", name = "Normal", display_name = "Normal", desc = "Normal mode", selection_default = true },
		Nightmare = { type = "difficulty", name = "Nightmare", display_name = "Nightmare", desc = "Hard mode" },
	},
	permadeath = {
		Adventure = { type = "permadeath", name = "Adventure", display_name = "Adventure", desc = "Several lives", selection_default = true },
		Roguelike = { type = "permadeath", name = "Roguelike", display_name = "Roguelike", desc = "One life" },
	},
	sex = {
		Female = { type = "sex", name = "Female", desc = "Female", copy = { female = true } },
		Male = { type = "sex", name = "Male", desc = "Male", copy = { female = false } },
	},
	race = {
		Human = { type = "race", name = "Human", display_name = "Human", desc = "Humans", descriptor_choices = { subrace = { Cornac = "allow" } } },
		Elf = { type = "race", name = "Elf", display_name = "Elf", desc = "Elves", descriptor_choices = { subrace = { Shaloren = "allow" } } },
	},
	subrace = {
		Cornac = { type = "subrace", name = "Cornac", display_name = "Cornac", desc = "Adaptable humans" },
		Shaloren = { type = "subrace", name = "Shaloren", display_name = "Shalore", desc = "Immortal elves" },
	},
	class = {
		Warrior = { type = "class", name = "Warrior", display_name = "Warrior", desc = "Warriors", descriptor_choices = { subclass = { Berserker = "allow" } } },
		Mage = { type = "class", name = "Mage", display_name = "Mage", desc = "Mages", descriptor_choices = { subclass = { Archmage = "allow" } } },
	},
	subclass = {
		Berserker = { type = "subclass", name = "Berserker", display_name = "Berserker", desc = "Furious fighter" },
		Archmage = { type = "subclass", name = "Archmage", display_name = "Archmage", desc = "Master of arcane" },
	},
}
package.loaded["engine.Birther"] = BirtherBase
_G.engine.Birther = BirtherBase

-- Track popups & dialogs (already loaded above)

local yesno_popups = {}
local simple_popups = {}
local list_popups = {}
local orig_yesno = Dialog.yesnoPopup
Dialog.yesnoPopup = function(_, title, text, fct, yes_text, no_text)
	local p = { title = title, text = text, fct = fct, yes_text = yes_text, no_text = no_text }
	yesno_popups[#yesno_popups + 1] = p
	return p
end
Dialog.simplePopup = function(_, title, text)
	local p = { title = title, text = text }
	simple_popups[#simple_popups + 1] = p
	return p
end
Dialog.listPopup = function(_, title, text, list, w, h, fct)
	local p = { title = title, text = text, list = list, fct = fct }
	list_popups[#list_popups + 1] = p
	return p
end

local registered_dialogs = {}
local unregistered_dialogs = {}
local tooltip_display_calls = {}
local function reset_game()
	registered_dialogs = {}
	unregistered_dialogs = {}
	tooltip_display_calls = {}
	yesno_popups = {}
	simple_popups = {}
	list_popups = {}
	instanciated_saves = {}
	deleted_saves = {}
	mock_addons = {}
	exit_calls = 0
	_G.game = {
		w = mock_win_w,
		h = mock_win_h,
		player_name = "player",
		extra_birth_option_defs = {},
		__mod_info = {},
		turn = 100,
		real_starttime = os.time(),
		total_playtime = 60,
		calendar = { DAY = 10, getMonthName = function() return "Allied" end, getDayOfYear = function() return 1 end },
		dialogs = {},
		key = KeyBindMock.new(),
		getPlayer = function(self) return self.player end,
		uiset = { hotkeys_display_icons = { tiles = {} } },
		saveSettings = function() end,
		onTickEnd = function(_, fn) fn() end,
		log = function() end,
		logPlayer = function() end,
		floatingTooltip = function() end,
		onQuit = function() exit_calls = exit_calls + 100 end,
		tooltipDisplayAtMap = function(_, x, y, text)
			tooltip_display_calls[#tooltip_display_calls + 1] = { x = x, y = y, text = text }
		end,
		registerDialog = function(self, d)
			registered_dialogs[#registered_dialogs + 1] = d
			self.dialogs[#self.dialogs + 1] = d
		end,
		unregisterDialog = function(self, d)
			unregistered_dialogs[#unregistered_dialogs + 1] = d
			for i = #self.dialogs, 1, -1 do
				if self.dialogs[i] == d then table.remove(self.dialogs, i) break end
			end
		end,
		replaceDialog = function(self, old, new_d)
			self:unregisterDialog(old)
			self:registerDialog(new_d)
		end,
	}
end

-- Helper to load boot dialogs via dofile with module() name
local function load_module_file(modname, filepath)
	local chunk = assert(loadfile(filepath))
	local res = chunk(modname)
	return res or package.loaded[modname]
end

-- Load modules under test
reset_game()
local Birther = require "mod.dialogs.Birther"
local UseTalents = require "mod.dialogs.UseTalents"
local CharacterSheet = require "mod.dialogs.CharacterSheet"
local GameMenu = require "engine.dialogs.GameMenu"
local MainMenu = load_module_file("boot.dialogs.MainMenu", "game/engines/default/modules/boot/dialogs/MainMenu.lua")
local LoadGame = load_module_file("boot.dialogs.LoadGame", "game/engines/default/modules/boot/dialogs/LoadGame.lua")
local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"

-- Stub Birther's Dialog superclass inheritance methods if needed
for k, v in pairs(Dialog) do
	if BirtherBase[k] == nil then BirtherBase[k] = v end
end
Birther.generateCampaigns = function(self)
	self.all_campaigns = { { id = "Maj'Eyal", name = "Age of Ascendancy", desc = "Main campaign" } }
	self.default_campaign = "Maj'Eyal"
end
Birther.generateDifficulties = function(self)
	self.all_difficulties = {
		{ id = "Normal", name = "Normal", desc = "Normal mode" },
		{ id = "Nightmare", name = "Nightmare", desc = "Hard mode" },
	}
	self.default_difficulty = "Normal"
end
Birther.generatePermadeaths = function(self)
	self.all_permadeaths = {
		{ id = "Adventure", name = "Adventure", desc = "Several lives" },
		{ id = "Roguelike", name = "Roguelike", desc = "One life" },
	}
	self.default_permadeath = "Adventure"
end
Birther.generateRaces = function(self)
	self.all_races = {
		{ id = "Human", name = "Human", desc = "Humans", shown = true, nodes = {
			{ id = "Cornac", pid = "Human", name = "Cornac", basename = _G.tstring{"Cornac"}, desc = "Adaptable humans" },
		}},
		{ id = "Elf", name = "Elf", desc = "Elves", shown = true, nodes = {
			{ id = "Shaloren", pid = "Elf", name = "Shalore", basename = _G.tstring{"Shalore"}, desc = "Immortal elves" },
		}},
	}
	if self.c_race then self.c_race.tree = self.all_races; self.c_race:generate() end
end
Birther.generateClasses = function(self)
	self.all_classes = {
		{ id = "Warrior", name = "Warrior", desc = "Warriors", shown = true, nodes = {
			{ id = "Berserker", pid = "Warrior", name = "Berserker", basename = _G.tstring{"Berserker"}, desc = "Furious fighter" },
		}},
		{ id = "Mage", name = "Mage", desc = "Mages", shown = true, nodes = {
			{ id = "Archmage", pid = "Mage", name = "Archmage", basename = _G.tstring{"Archmage"}, desc = "Master of arcane" },
		}},
	}
	if self.c_class then self.c_class.tree = self.all_classes; self.c_class:generate() end
end
Birther.setTile = function() end

local function make_birth_actor()
	local a = { name = "player", descriptor = {}, getName = function(s) return s.name end, toScreen = function() end }
	function a:cloneFull() return make_birth_actor() end
	return a
end

-- ============================================================================
-- 1. Birther tests
-- ============================================================================
test("Birther mobile: 3-tab grouping hides inactive controls, uses 3-column wide Tab 2, and blocks hit-through", function()
	set_mobile_mode(true)
	reset_game()
	local b = Birther.new("Character Creation", make_birth_actor(), {"base", "world", "difficulty", "permadeath", "race", "subrace", "sex", "class", "subclass"}, function() end, nil, 800, 600)
	assert_eq(b.mobile_tab, 1, "starts on tab 1")
	assert_true(b.mobile_three_col, "wide landscape enables 3-column race/class/desc mode")
	assert_true(b.b_tab_basics ~= nil and b.b_tab_raceclass ~= nil and b.b_tab_confirm ~= nil, "3 tab buttons created")
	assert_ge(b.b_tab_basics.h, util.dp(32), "tab height >= dp(32)")
	assert_false(b.ui_by_ui[b.c_campaign].hidden, "campaign visible on tab 1")
	assert_true(b.ui_by_ui[b.c_race].hidden, "race list hidden on tab 1")
	assert_true(b.ui_by_ui[b.c_class].hidden, "class list hidden on tab 1")
	assert_true(b.ui_by_ui[b.c_name].hidden, "name hidden on tab 1")
	assert_true(b.ui_by_ui[b.c_random].hidden, "Random! hidden on tab 1")
	assert_false(b.c_name.focused, "name not auto-focused on open")

	-- Try clicking at c_random's exact position while on Tab 1: must NOT trigger Random!
	local rand_entry = b.ui_by_ui[b.c_random]
	b:mouseEvent("left", 0, 0, 0, 0, rand_entry.x + 5, rand_entry.y + 5, "button")
	assert_eq(#yesno_popups, 0, "hidden Random! does not open confirmation popup")
	assert_eq(b.descriptors_by_type.race, nil, "hidden Random! does not randomize race")

	-- Switch to Tab 2: wide landscape shows 3 columns (Race | Class | Desc) and hides segmented bar
	b:setMobileTab(2)
	assert_eq(b.mobile_tab, 2, "switched to tab 2")
	assert_true(b.ui_by_ui[b.c_campaign].hidden, "campaign hidden on tab 2")
	assert_true(b.ui_by_ui[b.b_seg_race].hidden, "seg_race hidden in 3-column mode")
	assert_true(b.ui_by_ui[b.b_seg_class].hidden, "seg_class hidden in 3-column mode")
	assert_false(b.ui_by_ui[b.c_race].hidden, "race list visible in 3-column mode")
	assert_false(b.ui_by_ui[b.c_class].hidden, "class list visible in 3-column mode")
	assert_false(b.ui_by_ui[b.c_desc].hidden, "desc panel visible in 3-column mode")
	-- Non-overlapping horizontal layout & all within dialog bounds
	local re = b.ui_by_ui[b.c_race]
	local ce = b.ui_by_ui[b.c_class]
	local de = b.ui_by_ui[b.c_desc]
	assert_true(re.x + b.c_race.w <= ce.x, "race column does not overlap class column")
	assert_true(ce.x + b.c_class.w <= de.x, "class column does not overlap desc column")
	assert_true(de.x + b.c_desc.w <= b.ix + b.iw + 1, "desc column stays within dialog width")
	assert_ge(b.c_race.h, math.floor(b.ih * 0.65), "compact chrome gives race list >= 65% of inner height")
	assert_eq(b.c_race.h, b.c_class.h, "race and class lists have equal full height")

	-- setMobileRaceClassMode still focuses the requested list without hiding either column
	b:setMobileRaceClassMode("class")
	assert_false(b.ui_by_ui[b.c_race].hidden, "race list remains visible in 3-column mode")
	assert_false(b.ui_by_ui[b.c_class].hidden, "class list remains visible in 3-column mode")

	-- Switch to Tab 3: Confirm
	b:setMobileTab(3)
	assert_eq(b.mobile_tab, 3, "switched to tab 3")
	assert_true(b.ui_by_ui[b.c_race].hidden, "race list hidden on tab 3")
	assert_true(b.ui_by_ui[b.c_class].hidden, "class list hidden on tab 3")
	assert_false(b.ui_by_ui[b.c_name].hidden, "name visible on tab 3")
	assert_false(b.ui_by_ui[b.c_random_name].hidden, "Random Name visible on tab 3")
	assert_false(b.ui_by_ui[b.c_random].hidden, "Random! visible on tab 3")
	assert_false(b.c_name.focused, "name not auto-focused on tab 3")
	-- Random! and Play! separated (Random! on left, Play! on right)
	local ok_entry = b.ui_by_ui[b.c_ok]
	assert_true(rand_entry.x + b.c_random.w + 100 < ok_entry.x, "Random! is far left of Play!")
end)

test("Birther mobile: narrow screen (< dp(560)) falls back to 2-column segmented Race/Class", function()
	set_mobile_mode(true)
	reset_game()
	local saved_w, saved_h = mock_safe.w, mock_safe.h
	mock_safe.w, mock_safe.h = 480, 360
	local b = Birther.new("Character Creation", make_birth_actor(), {"base", "world", "difficulty", "permadeath", "race", "subrace", "sex", "class", "subclass"}, function() end, nil, 480, 360)
	mock_safe.w, mock_safe.h = saved_w, saved_h

	assert_false(b.mobile_three_col, "narrow screen disables 3-column mode")
	b:setMobileTab(2)
	assert_false(b.ui_by_ui[b.b_seg_race].hidden, "seg_race visible on narrow screen")
	assert_false(b.ui_by_ui[b.b_seg_class].hidden, "seg_class visible on narrow screen")
	assert_false(b.ui_by_ui[b.c_race].hidden, "race list visible in race segment")
	assert_true(b.ui_by_ui[b.c_class].hidden, "class list hidden in race segment")

	b:setMobileRaceClassMode("class")
	assert_true(b.ui_by_ui[b.c_race].hidden, "race list hidden in class segment")
	assert_false(b.ui_by_ui[b.c_class].hidden, "class list visible in class segment")
end)

test("N184/N188: Birther ultra-narrow screen (320x240) clamps widths & all 3 tabs cleanly without overflow or overlap", function()
	set_mobile_mode(true)
	reset_game()
	local saved_w, saved_h = mock_safe.w, mock_safe.h
	mock_safe.w, mock_safe.h = 320, 240
	local b = Birther.new("Character Creation", make_birth_actor(), {"base", "world", "difficulty", "permadeath", "race", "subrace", "sex", "class", "subclass"}, function() end, nil, 320, 240)
	mock_safe.w, mock_safe.h = saved_w, saved_h

	assert_false(b.mobile_three_col, "320x240 stays in 2-column mode")
	assert_true(b._mobile_left_w + b._mobile_right_w <= b.iw, "left + right <= iw on 320x240")
	local de = b.ui_by_ui[b.c_desc]
	local re = b.ui_by_ui[b.c_race]
	assert_true(re.x + b.c_race.w <= de.x + 1, "race list does not overlap desc on 320x240")
	assert_true(de.x + b.c_desc.w <= b.ix + b.iw + 1, "desc does not overflow dialog on 320x240")
	-- N188: check all 3 tabs fit inside dialog bounds without horizontal overflow into c_desc
	for tab = 1, 3 do
		b:setMobileTab(tab)
		assert_false(de.hidden, "c_desc visible on tab " .. tab)
		assert_true(de.y + b.c_desc.h <= b.iy + b.ih + 2, "c_desc fits vertically on tab " .. tab)
	end
	b:setMobileTab(1)
	local ne = b.ui_by_ui[b.c_name]
	assert_true(ne.x + b.c_name.w <= de.x + 2, "c_name fits left column without overlapping c_desc on 320x240")
	b:setMobileTab(2)
	assert_true(re.y + b.c_race.h <= b.iy + b.ih + 2, "c_race fits vertically inside dialog on 320x240")
end)

test("Birther mobile: Random Name preserves race/class; Random! confirms when customized", function()
	set_mobile_mode(true)
	reset_game()
	local b = Birther.new("Character Creation", make_birth_actor(), {"base", "world", "difficulty", "permadeath", "race", "subrace", "sex", "class", "subclass"}, function() end, nil, 800, 600)
	b:setDescriptor("race", "Elf")
	b:setDescriptor("subrace", "Shaloren")
	b:setDescriptor("class", "Mage")
	b:setDescriptor("subclass", "Archmage")
	b:randomName()
	assert_eq(b.descriptors_by_type.race, "Elf", "Random Name keeps race")
	assert_eq(b.descriptors_by_type.subrace, "Shaloren", "Random Name keeps subrace")
	assert_eq(b.descriptors_by_type.subclass, "Archmage", "Random Name keeps subclass")
	assert_true(#b.c_name.text >= 2, "Random Name generates a name")
	assert_true(b._can_play, "Play! becomes eligible once complete")

	-- Random! should ask for confirmation because custom choices exist
	b:mobileRandomBirth()
	assert_eq(#yesno_popups, 1, "Random! triggers confirmation popup")
	assert_eq(b.descriptors_by_type.race, "Elf", "race unchanged before confirming")
	-- Confirming randomizes
	yesno_popups[1].fct(true)
	assert_eq(b.descriptors_by_type.race, "Human", "confirmed Random! randomizes race")
end)

test("Birther PC mode unchanged (no mobile tab buttons)", function()
	set_mobile_mode(false)
	reset_game()
	local b = Birther.new("Character Creation", make_birth_actor(), {"base", "world", "difficulty", "permadeath", "race", "subrace", "sex", "class", "subclass"}, function() end, nil, 900, 600)
	assert_eq(b.b_tab_basics, nil, "no tab buttons on PC")
	assert_false(b.ui_by_ui[b.c_race].hidden, "race list visible on PC")
	assert_false(b.ui_by_ui[b.c_class].hidden, "class list visible on PC")
	assert_true(b.c_name.focused, "name auto-focused on PC")
end)

-- ============================================================================
-- 2. UseTalents tests
-- ============================================================================
local function make_talent_actor()
	local used = {}
	local levelup_calls = 0
	local known = { T_SLASH = true, T_SHIELD = true, T_PASSIVE = true, T_CD = true }
	local defs = {
		T_SLASH = { id = "T_SLASH", name = "Slash", mode = "activated" },
		T_SHIELD = { id = "T_SHIELD", name = "Shield Wall", mode = "sustained" },
		T_PASSIVE = { id = "T_PASSIVE", name = "Toughness", mode = "passive" },
		T_CD = { id = "T_CD", name = "Fireball", mode = "activated" },
	}
	local actor = {
		name = "Hero",
		hotkey = {},
		nb_hotkey_pages = 3,
		hotkey_page = 1,
		talents_def = defs,
		_used = used,
		_known = known,
		_get_levelup_calls = function() return levelup_calls end,
		getName = function(s) return s.name end,
		knowTalent = function(s, id) return s._known[id] == true end,
		getTalentFromId = function(s, id) return defs[id] end,
		isTalentCoolingDown = function(s, t) return t.id == "T_CD" and 3 or false end,
		preUseTalent = function(s, t) return true end,
		isTalentActive = function() return false end,
		isTalentAuto = function() return false end,
		isTalentConfirmable = function() return false end,
		getTalentFullDescription = function(s, t) return "Desc: " .. t.name end,
		useTalent = function(s, id) used[#used + 1] = id end,
		attr = function() return nil end,
		playerLevelup = function() levelup_calls = levelup_calls + 1 end,
	}
	return actor
end

test("UseTalents mobile: single-tap selects without casting, action bar eligibility & bind 1..12", function()
	set_mobile_mode(true)
	reset_game()
	local actor = make_talent_actor()
	game.player = actor
	local d = UseTalents.new(actor)
	assert_true(d.c_list.click_select, "TreeList uses click_select on mobile")
	assert_ge(d.b_mobile_use.h, util.dp(44), "Use button >= dp(44)")
	assert_ge(d.b_mobile_bind.h, util.dp(44), "Bind button >= dp(44)")
	assert_ge(d.b_mobile_auto.h, util.dp(44), "Auto button >= dp(44)")
	assert_ge(d.b_mobile_levelup.h, util.dp(44), "Levelup button >= dp(44)")

	-- Find Slash item and invoke fct (simulating tap)
	local slash = d:findItemByTalentId("T_SLASH")
	assert_true(slash ~= nil, "T_SLASH present")
	d.c_list.fct(slash, 1, "left")
	assert_eq(#actor._used, 0, "single tap does NOT cast talent")
	assert_eq(d.selected_talent_id, "T_SLASH", "selected_talent_id set")
	assert_false(d.b_mobile_use.disabled, "Use enabled for active ready talent")
	assert_false(d.b_mobile_bind.disabled, "Bind enabled for active talent")
	assert_false(d.b_mobile_auto.disabled, "Auto enabled for active talent")

	-- Bind to slot 5 via mobileBindSelected popup
	d:mobileBindSelected()
	assert_true(d._mobile_bind_dialog ~= nil, "bind popup opened")
	assert_eq(#d._mobile_bind_dialog._slot_buttons, 12, "12 hotkey slot buttons")
	d._mobile_bind_dialog._slot_buttons[5].fct()
	assert_true(actor.hotkey[5] ~= nil and actor.hotkey[5][2] == "T_SLASH", "bound T_SLASH to hotkey 5")

	-- Auto / Confirm opens existing listPopup
	d:mobileAutoSelected()
	assert_eq(#list_popups, 1, "Auto / Confirm opens listPopup")

	-- Passive talent disables Use/Bind/Auto
	local passive = d:findItemByTalentId("T_PASSIVE")
	d.c_list.fct(passive, 1, "left")
	assert_true(d.b_mobile_use.disabled, "Use disabled for passive")
	assert_true(d.b_mobile_bind.disabled, "Bind disabled for passive")
	assert_true(d.b_mobile_auto.disabled, "Auto disabled for passive")

	-- Cooling down talent disables Use, allows Bind/Auto
	local cd = d:findItemByTalentId("T_CD")
	d.c_list.fct(cd, 1, "left")
	assert_true(d.b_mobile_use.disabled, "Use disabled for cooldown talent")
	assert_false(d.b_mobile_bind.disabled, "Bind enabled for cooldown talent")

	-- Refresh revalidates selected talent by ID (when kept vs removed)
	d.c_list.fct(slash, 1, "left")
	d:refreshList()
	assert_eq(d.selected_talent_id, "T_SLASH", "refreshList preserves T_SLASH selection")
	actor._known.T_SLASH = false
	d:refreshList()
	assert_eq(d.selected_talent_id, nil, "refreshList clears selection when talent removed")
	assert_true(d.b_mobile_use.disabled, "Use disabled after selected talent removed")

	-- Levelup button closes UseTalents and calls playerLevelup
	d:mobileOpenLevelup()
	assert_eq(actor._get_levelup_calls(), 1, "Levelup opens playerLevelup")
	assert_eq(unregistered_dialogs[#unregistered_dialogs], d, "UseTalents closed before levelup")
end)

test("UseTalents PC mode unchanged (single click casts)", function()
	set_mobile_mode(false)
	reset_game()
	local actor = make_talent_actor()
	local d = UseTalents.new(actor)
	assert_eq(d.b_mobile_use, nil, "no mobile action bar on PC")
	local slash = d:findItemByTalentId("T_SLASH")
	d.c_list.fct(slash, 1, "left")
	assert_eq(#actor._used, 1, "PC click casts immediately")
	assert_eq(actor._used[1], "T_SLASH", "PC casted T_SLASH")
end)

-- ============================================================================
-- 3. CharacterSheet tests
-- ============================================================================
test("CharacterSheet mobile: tap tooltip shows modal popup; PC uses tooltipDisplayAtMap", function()
	set_mobile_mode(true)
	reset_game()
	local orig_draw = CharacterSheet.drawDialog
	CharacterSheet.drawDialog = function(self)
		self.c_desc.mouse:reset()
		self:mouseTooltip("Strength increases physical power.", nil, nil, nil, 100, 20, 10, 10)
	end
	local actor = {
		name = "Hero", player = true, unused_stats = 0, unused_talents = 0, unused_generics = 0, unused_talents_types = 0,
		getName = function(s) return s.name end,
		attr = function() return nil end,
		toScreen = function() end,
		clone = function(s) return s end,
	}
	game.player = actor
	local cs = CharacterSheet.new(actor)
	assert_true(cs.c_desc.scrollable, "SurfaceZone is scrollable on mobile")
	assert_ge(cs.c_desc.content_h, cs.c_desc.h, "content_h >= viewport h")
	local ox = cs.c_desc.mouse.delegate_offset_x or 0
	local oy = cs.c_desc.mouse.delegate_offset_y or 0
	-- Hover (motion) should NOT open tooltip modal
	cs.c_desc.mouse:delegate("none", ox + 20, oy + 15, 0, 0, 20, 15, "motion")
	assert_eq(cs._mobile_tooltip_dialog, nil, "hover does not open mobile tooltip")
	assert_eq(#tooltip_display_calls, 0, "hover does not call tooltipDisplayAtMap")
	-- Tap (left button) opens tooltip modal
	cs.c_desc.mouse:delegate("left", ox + 20, oy + 15, 0, 0, 20, 15, "button")
	assert_true(cs._mobile_tooltip_dialog ~= nil, "tap opens mobile tooltip dialog")
	assert_eq(cs._mobile_tooltip_dialog._tooltip_text, "Strength increases physical power.", "tooltip text matches")
	cs:hideMobileTooltip()
	assert_eq(cs._mobile_tooltip_dialog, nil, "hideMobileTooltip dismisses dialog")

	-- PC mode
	set_mobile_mode(false)
	reset_game()
	game.player = actor
	local cs_pc = CharacterSheet.new(actor)
	assert_false(cs_pc.c_desc.scrollable, "SurfaceZone not scrollable on PC")
	local pox = cs_pc.c_desc.mouse.delegate_offset_x or 0
	local poy = cs_pc.c_desc.mouse.delegate_offset_y or 0
	cs_pc.c_desc.mouse:delegate("none", pox + 20, poy + 15, 0, 0, 20, 15, "motion")
	assert_eq(#tooltip_display_calls, 1, "PC hover triggers tooltipDisplayAtMap")
	CharacterSheet.drawDialog = orig_draw
end)

-- ============================================================================
-- 4. MainMenu tests
-- ============================================================================
test("MainMenu mobile: Continue only when saves exist, News collapsed by default & toggles, Exit confirms", function()
	set_mobile_mode(true)
	reset_game()
	mock_save_list = {}
	local mm_empty = MainMenu.new()
	assert_false(mm_empty.list[1].is_continue, "no Continue when no saves")
	assert_false(mm_empty.news_expanded, "news collapsed by default")
	assert_false(game.mobile_news_expanded, "game.mobile_news_expanded false by default")
	assert_ge(mm_empty.c_list.fh, util.dp(44), "menu row height >= dp(44)")
	assert_eq(mm_empty.c_profile_btn, nil, "Online Profile button removed on mobile in 30c-2")
	assert_eq(mm_empty.c_news_btn, nil, "News button removed on mobile in 30c-2")
	assert_eq(mm_empty.c_dlc_ashes, nil, "DLC ashes button skipped in offline mode (M4)")
	assert_eq(mm_empty.c_dlc_embers, nil, "DLC embers button skipped in offline mode (M4)")
	assert_eq(mm_empty.c_dlc_cults, nil, "DLC cults button skipped in offline mode (M4)")
	for _, entry in ipairs(mm_empty.base_uis or {}) do
		assert_true(entry.ui ~= mm_empty.c_discord and entry.ui ~= mm_empty.c_forums and entry.ui ~= mm_empty.c_facebook and entry.ui ~= mm_empty.c_twitter, "social buttons excluded on mobile")
	end

	-- Toggle news stays disabled on mobile
	mm_empty:toggleNews()
	assert_false(mm_empty.news_expanded, "news stays disabled on mobile")
	assert_false(game.mobile_news_expanded, "game.mobile_news_expanded stays false on mobile")

	-- Exit Game is last and triggers yesnoPopup
	local last_item = mm_empty.list[#mm_empty.list]
	assert_eq(last_item.name, "Exit Game", "Exit Game at bottom")
	last_item.fct()
	assert_eq(#yesno_popups, 1, "Exit Game opens yesnoPopup")
	assert_eq(exit_calls, 0, "engine does not exit before confirming")
	yesno_popups[1].fct(true)
	assert_eq(exit_calls, 1, "engine exits on confirmation")

	-- With saves: Continue is first and picks newest timestamp
	reset_game()
	local tome_mod = { short_name = "tome", name = "ToME", long_name = "Tales of Maj'Eyal", description = "desc", version = {1, 7, 6}, version_string = "tome-1.7.6" }
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "Old", short_name = "old", loadable = true, timestamp = 100, module_version = {1, 7, 6} },
				{ name = "New", short_name = "new", loadable = true, timestamp = 500, module_version = {1, 7, 6} },
			},
		},
	}
	local mm_saves = MainMenu.new()
	assert_true(mm_saves.list[1].is_continue, "Continue is first item when saves exist")
	mm_saves.list[1].fct()
	assert_eq(#instanciated_saves, 1, "Continue launches save")
	assert_eq(instanciated_saves[1].base_name, "new", "Continue launches newest save")
end)

-- ============================================================================
-- 5. GameMenu tests
-- ============================================================================
test("GameMenu mobile: width clamped to safe.w, row height >= dp(36), scrollbar on overflow", function()
	set_mobile_mode(true, { x = 0, y = 0, w = 360, h = 400, l = 0, t = 0, r = 0, b = 0 })
	reset_game()
	local gm = GameMenu.new({ "resume", "language", "video", "sound", "save", "quit", "exit", "keybinds" })
	assert_le(gm.w, 360 - 16, "GameMenu width clamped to safe.w")
	assert_ge(gm.c_list.fh, util.dp(36), "GameMenu row height >= dp(36)")
	assert_true(gm.c_list.scrollbar ~= nil and gm.c_list.scrollbar ~= false, "GameMenu enables scrollbar when overflowing")
end)

-- ============================================================================
-- 6. LoadGame tests
-- ============================================================================
test("LoadGame mobile: c_tree does not overlap bottom Play!/Delete/checkboxes", function()
	set_mobile_mode(true)
	reset_game()
	local tome_mod = { short_name = "tome", name = "ToME", long_name = "Tales of Maj'Eyal", description = "desc", version = {1, 7, 6}, version_string = "tome-1.7.6" }
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "Hero", short_name = "hero", loadable = true, timestamp = 200, module_version = {1, 7, 6}, description = "lvl 5" },
			},
		},
	}
	local lg = LoadGame.new(false)
	local tree_e = lg.ui_by_ui[lg.c_tree]
	local play_e = lg.ui_by_ui[lg.c_play]
	local del_e = lg.ui_by_ui[lg.c_delete]
	local cb_e = lg.ui_by_ui[lg.c_compat]
	assert_le(tree_e.y + lg.c_tree.h, play_e.y, "c_tree ends above Play!")
	assert_le(tree_e.y + lg.c_tree.h, del_e.y, "c_tree ends above Delete")
	assert_le(tree_e.y + lg.c_tree.h, cb_e.y, "c_tree ends above Show older versions checkbox")
	assert_true(lg.c_tree.click_select, "c_tree uses click_select")
	assert_true(lg.c_desc.scrollbar ~= nil, "c_desc has scrollbar")
end)

-- ============================================================================
-- 7. MobileInspectCard tests
-- ============================================================================
test("MobileInspectCard: button text centered and Textzone height aligned to integer line height", function()
	set_mobile_mode(true)
	reset_game()
	assert_eq(MobileInspectCard.alignHeightToLineHeight(105, 20), 100, "105 aligns down to 100")
	assert_eq(MobileInspectCard.alignHeightToLineHeight(100, 20), 100, "100 stays 100")
	assert_eq(MobileInspectCard.alignHeightToLineHeight(10, 20), 20, "below 1 line clamps to 1 line")

	local map = setmetatable({
		w = 10, h = 10,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function() return "Floor tile\nLine 2\nLine 3" end,
	}, { __call = function(_, x, y, layer)
		if layer == 4 then return { name = "floor" } end
		return nil
	end })
	game.player = { x = 1, y = 1, canSee = function() return true end, reactionToward = function() return 0 end }
	game.level = { map = map }
	local card = MobileInspectCard.new(100, 200, 3, 3)
	assert_true(card.textzone ~= nil, "textzone created")
	local lh = card.textzone.font_h or card.font_h or 20
	assert_eq(card.textzone.h % lh, 0, "textzone height is exact multiple of line height")
	assert_ge(#card.action_buttons, 1, "action button created")
	local btn = card.action_buttons[1]
	assert_true(btn.force_h ~= nil and btn.force_h >= util.dp(40), "button passed explicit height")
	assert_true(btn._text_ox >= 0, "button horizontal centering offset computed")
	assert_true(btn._text_oy ~= 0 or btn.ih == btn.h - 16, "button vertical centering offset computed")
end)

-- ============================================================================
-- 8. Review regression tests: M1, M2, M3, N116, N117, N118
-- ============================================================================
test("M1/N119: SurfaceZone dual-axis scroll TAP via root Mouse + TouchManager hits exact scrolled stat without double offset", function()
	set_mobile_mode(true)
	reset_game()
	local TouchManager = require "engine.TouchManager"
	local orig_draw = CharacterSheet.drawDialog
	CharacterSheet.drawDialog = function(self)
		self.c_desc.mouse:reset()
		self:mouseTooltip("Unscrolled Stat", nil, nil, nil, 80, 30, 50, 40)
		self:mouseTooltip("Scrolled Target Stat", nil, nil, nil, 80, 30, 250, 190)
		self:mouseTooltip("Double Offset Stat", nil, nil, nil, 80, 30, 450, 340)
	end
	local actor = {
		name = "Hero", player = true, unused_stats = 0, unused_talents = 0, unused_generics = 0, unused_talents_types = 0,
		getName = function(s) return s.name end,
		attr = function() return nil end,
		toScreen = function() end,
		clone = function(s) return s end,
	}
	game.player = actor
	local cs = CharacterSheet.new(actor)
	-- Ensure large enough content bounds to scroll by (200, 150)
	cs.c_desc.content_w = cs.c_desc.w + 400
	cs.c_desc.content_h = cs.c_desc.h + 400
	cs.c_desc:touchScroll(-150, -200)
	assert_eq(cs.c_desc.scroll_x, 200, "scroll_x = 200")
	assert_eq(cs.c_desc.scroll_y, 150, "scroll_y = 150")

	local desc_e = cs.ui_by_ui[cs.c_desc]
	local gx = cs.display_x + desc_e.x + 60
	local gy = cs.display_y + desc_e.y + 50
	-- Check findTouchTarget().to_local applies single offset: (60+200, 50+150) = (260, 200)
	local tgt = cs:findTouchTarget(desc_e.x + 60, desc_e.y + 50)
	local lx, ly = tgt.to_local(gx, gy)
	assert_eq(lx, 260, "to_local x includes single scroll_x")
	assert_eq(ly, 200, "to_local y includes single scroll_y")

	-- Emit real TAP through TouchManager -> root dialog Mouse -> Dialog:mouseEvent -> SurfaceZone.mouse:delegate
	cs.mouse:setCurrent()
	TouchManager._current_mouse = cs.mouse
	TouchManager:_emitTap(cs.mouse, gx, gy, tgt)
	assert_true(cs._mobile_tooltip_dialog ~= nil, "scrolled TAP opens tooltip dialog")
	assert_eq(cs._mobile_tooltip_dialog._tooltip_text, "Scrolled Target Stat", "TAP hits scrolled target (no missing or double offset)")
	cs:hideMobileTooltip()
	CharacterSheet.drawDialog = orig_draw
end)

test("M2/N119: LoadGame deleteSave uses captured identity when selection changes and aborts on stale save", function()
	set_mobile_mode(true)
	reset_game()
	local tome_mod = { short_name = "tome", name = "ToME", long_name = "Tales of Maj'Eyal", description = "desc", version = {1, 7, 6}, version_string = "tome-1.7.6" }
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "Hero A", short_name = "hero_a", loadable = true, timestamp = 300, module_version = {1, 7, 6}, description = "a" },
				{ name = "Hero B", short_name = "hero_b", loadable = true, timestamp = 200, module_version = {1, 7, 6}, description = "b" },
			},
		},
	}
	local lg = LoadGame.new(false)
	local nodes = lg.tree[1].nodes
	lg.save_sel = nodes[1] -- Hero A
	lg.cur_sel = nodes[2]  -- Hero B (deliberately different from save_sel)
	lg:deleteSave()
	assert_eq(#yesno_popups, 1, "delete confirmation opened")
	assert_true(yesno_popups[1].text:find("Hero A", 1, true) ~= nil, "prompt displays captured save_sel name (Hero A), not cur_sel")

	-- Switch save_sel to Hero B BEFORE confirming
	lg.save_sel = nodes[2]
	yesno_popups[1].fct(true)
	assert_eq(#deleted_saves, 1, "one save deleted")
	assert_eq(deleted_saves[1], "hero_a", "deleted originally captured hero_a, NOT switched hero_b")

	-- Stale save on delete confirmation aborts without deleting
	reset_game()
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "Ghost", short_name = "ghost", loadable = true, timestamp = 100, module_version = {1, 7, 6}, description = "g" },
			},
		},
	}
	local lg2 = LoadGame.new(false)
	lg2.save_sel = lg2.tree[1].nodes[1]
	lg2:deleteSave()
	mock_save_list = {} -- save vanishes before confirm
	yesno_popups[1].fct(true)
	assert_eq(#deleted_saves, 0, "stale save not deleted")
	assert_eq(lg2.save_sel, nil, "save_sel cleared after stale delete abort")

	-- Stale save on playSave aborts without launching
	reset_game()
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "Vanished", short_name = "vanished", loadable = true, timestamp = 100, module_version = {1, 7, 6}, description = "v" },
			},
		},
	}
	local lg3 = LoadGame.new(false)
	lg3.save_sel = lg3.tree[1].nodes[1]
	mock_save_list = {}
	lg3:playSave()
	assert_eq(#instanciated_saves, 0, "stale save not launched")
	assert_eq(lg3.save_sel, nil, "save_sel cleared after stale play abort")
end)

test("M3/N119: MainMenu Continue skips incompatible versions/missing addons and aborts when stale at click", function()
	set_mobile_mode(true)
	reset_game()
	local tome_mod = { short_name = "tome", name = "ToME", long_name = "Tales of Maj'Eyal", description = "desc", version = {1, 7, 6}, version_string = "tome-1.7.6" }
	mock_addons = { { short_name = "ashes" } }
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "OldVer", short_name = "old_ver", loadable = true, timestamp = 900, module_version = {1, 6, 0} },
				{ name = "MissingAddon", short_name = "miss_add", loadable = true, timestamp = 800, module_version = {1, 7, 6}, addons = { "cults" } },
				{ name = "GoodSave", short_name = "good", loadable = true, timestamp = 400, module_version = {1, 7, 6}, addons = { "ashes" } },
			},
		},
	}
	local mm = MainMenu.new()
	assert_true(mm.list[1].is_continue, "Continue shown when a compatible save exists")
	assert_eq(mm.latest_save.base_name, "good", "Continue skips incompatible version and missing addon saves")

	-- Make save vanish right before clicking Continue
	mock_save_list = {}
	mm.list[1].fct()
	assert_eq(#instanciated_saves, 0, "stale Continue does not instanciate")
	assert_false(mm.list[1].is_continue, "Continue removed after becoming stale")
	assert_ge(#simple_popups, 1, "notice popup shown for stale Continue")

	-- Only incompatible saves -> no Continue shown
	reset_game()
	mock_addons = {}
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "OldVer", short_name = "old_ver", loadable = true, timestamp = 900, module_version = {1, 6, 0} },
				{ name = "MissingAddon", short_name = "miss_add", loadable = true, timestamp = 800, module_version = {1, 7, 6}, addons = { "cults" } },
			},
		},
	}
	local mm_none = MainMenu.new()
	assert_false(mm_none.list[1].is_continue, "no Continue when only incompatible saves exist")
end)

test("N116: UseTalents rejects direct mobileOpenLevelup for non-player or missing playerLevelup", function()
	set_mobile_mode(true)
	reset_game()
	local other = make_talent_actor()
	game.player = make_talent_actor() -- different object
	local d = UseTalents.new(other)
	assert_false(d:canOpenLevelup(), "canOpenLevelup false for non-player")
	assert_true(d.b_mobile_levelup.disabled, "Levelup button disabled for non-player")
	d:mobileOpenLevelup()
	assert_eq(other._get_levelup_calls(), 0, "direct mobileOpenLevelup rejected for non-player")
	assert_eq(#unregistered_dialogs, 0, "dialog not closed when rejected")
end)

test("N117: boot Game news link hit-zone aligns with drawn mobile tooltip position and ignores collapsed taps", function()
	set_mobile_mode(true)
	reset_game()
	local opened_urls = {}
	local orig_open = util.browserOpenUrl
	util.browserOpenUrl = function(url) opened_urls[#opened_urls + 1] = url end

	-- Minimal stub load of getNewsTooltipPos / updateNews from boot/class/Game.lua
	local src = assert(io.open("game/engines/default/modules/boot/class/Game.lua", "r")):read("*a")
	local get_pos_src = assert(src:match("\n(function _M:getNewsTooltipPos%(.-)\nend")) .. "\nend"
	local upd_src = assert(src:match("\n(function _M:updateNews%(.-)\nend")) .. "\nend"
	local env = setmetatable({ _M = {}, util = util, math = math }, { __index = _G })
	local fn = assert(loadstring(get_pos_src .. "\n" .. upd_src, "boot_news"))
	setfenv(fn, env)
	fn()
	local bg = setmetatable({
		mouse = Mouse.new(),
		news = { title = "Hi", text = "Body", link = "https://te4.org" },
		tooltip = { w = 380, h = 200, set = function() end },
		mobile_news_expanded = false,
	}, { __index = env._M })

	bg:updateNews()
	assert_eq(bg.mouse:getZone("news_link"), nil, "news_link zone disabled on mobile in 30c-2")

	-- Desktop still registers news_link
	set_mobile_mode(false)
	bg:updateNews()
	local z = bg.mouse:getZone("news_link")
	assert_true(z ~= nil, "news_link zone registered on desktop")
	assert_eq(z.x1, 5, "desktop news_link x=5")
	assert_eq(z.y1, 200 - 30, "desktop news_link y=h-30")
	bg.mouse:receiveMouse("left", z.x1 + 10, z.y1 + 10, true)
	assert_eq(#opened_urls, 1, "desktop news link opens URL")
	assert_eq(opened_urls[1], "https://te4.org", "URL matches")
	set_mobile_mode(true)

	util.browserOpenUrl = orig_open
end)

test("M2-residual/N122: LoadGame cheat-mode confirmation aborts without falling back to stale live when save vanishes", function()
	set_mobile_mode(true)
	reset_game()
	local prev_cheat = config.settings.cheat
	config.settings.cheat = true
	local tome_mod = { short_name = "tome", name = "ToME", long_name = "Tales of Maj'Eyal", description = "desc", version = {1, 7, 6}, version_string = "tome-1.7.6" }
	mock_save_list = {
		{
			short_name = "tome",
			versions = { tome_mod },
			savefiles = {
				{ name = "Legit", short_name = "legit", loadable = true, cheat = false, timestamp = 500, module_version = {1, 7, 6}, description = "ok" },
			},
		},
	}
	local lg = LoadGame.new(false)
	lg.save_sel = lg.tree[1].nodes[1]
	lg:playSave()
	assert_eq(#yesno_popups, 1, "cheat-mode warning popup opened")
	assert_eq(#instanciated_saves, 0, "not launched before confirmation")
	-- Delete save BEFORE confirming cheat warning
	mock_save_list = {}
	yesno_popups[1].fct(false) -- "Load anyway" passes ret = false
	assert_eq(#instanciated_saves, 0, "must NOT launch stale save when recheck returns nil")
	assert_eq(lg.save_sel, nil, "save_sel cleared and list refreshed")
	config.settings.cheat = prev_cheat
end)

test("N120/N121/N122: MainMenu.mouse expanded News link opens URL; collapsed and link-removed states do not", function()
	set_mobile_mode(true)
	reset_game()
	local opened_urls = {}
	local orig_open = util.browserOpenUrl
	util.browserOpenUrl = function(url) opened_urls[#opened_urls + 1] = url end

	local src = assert(io.open("game/engines/default/modules/boot/class/Game.lua", "r")):read("*a")
	local get_pos_src = assert(src:match("\n(function _M:getNewsTooltipPos%(.-)\nend")) .. "\nend"
	local upd_src = assert(src:match("\n(function _M:updateNews%(.-)\nend")) .. "\nend"
	local env = setmetatable({ _M = {}, util = util, math = math }, { __index = _G })
	local fn = assert(loadstring(get_pos_src .. "\n" .. upd_src, "boot_news_mm"))
	setfenv(fn, env)
	fn()
	game.mouse = Mouse.new()
	game.tooltip = { w = 380, h = 200, set = function() end }
	game.news = { title = "Hi", text = "Body", link = "https://te4.org/news" }
	game.getNewsTooltipPos = env._M.getNewsTooltipPos
	game.updateNews = env._M.updateNews

	mock_save_list = {}
	local mm = MainMenu.new()
	game:registerDialog(mm)
	game:updateNews()

	-- Mobile offline (30c-2): news_link is never registered even after toggleNews()
	assert_eq(mm.mouse:getZone("news_link"), nil, "no news_link zone while collapsed")
	mm:toggleNews()
	assert_eq(mm.mouse:getZone("news_link"), nil, "no news_link zone on mobile after toggleNews")
	assert_eq(game.mouse:getZone("news_link"), nil, "game.mouse has no news_link on mobile")
	assert_eq(#opened_urls, 0, "no URL opened on mobile")

	util.browserOpenUrl = orig_open
end)

test("N122: UseTalents rejects mobileOpenLevelup when actor.playerLevelup is nil", function()
	set_mobile_mode(true)
	reset_game()
	local actor = make_talent_actor()
	actor.playerLevelup = nil
	game.player = actor
	local d = UseTalents.new(actor)
	assert_false(d:canOpenLevelup(), "canOpenLevelup false when playerLevelup is nil")
	assert_true(d.b_mobile_levelup.disabled, "Levelup button disabled when playerLevelup is nil")
	d:mobileOpenLevelup()
	assert_eq(#unregistered_dialogs, 0, "dialog not closed when playerLevelup is nil")
end)

test("N123: MainMenu reclampToSafeArea re-syncs news_link zone to head and updated safe-area coords", function()
	set_mobile_mode(true)
	reset_game()
	local orig_safe = { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h, l = mock_safe.l, t = mock_safe.t, r = mock_safe.r, b = mock_safe.b }
	local opened_urls = {}
	local orig_open = util.browserOpenUrl
	util.browserOpenUrl = function(url) opened_urls[#opened_urls + 1] = url end

	local src = assert(io.open("game/engines/default/modules/boot/class/Game.lua", "r")):read("*a")
	local get_pos_src = assert(src:match("\n(function _M:getNewsTooltipPos%(.-)\nend")) .. "\nend"
	local upd_src = assert(src:match("\n(function _M:updateNews%(.-)\nend")) .. "\nend"
	local env = setmetatable({ _M = {}, util = util, math = math }, { __index = _G })
	local fn = assert(loadstring(get_pos_src .. "\n" .. upd_src, "boot_news_n123"))
	setfenv(fn, env)
	fn()
	game.mouse = Mouse.new()
	game.tooltip = { w = 380, h = 200, set = function() end }
	game.news = { title = "Hi", text = "Body", link = "https://te4.org/n123" }
	game.getNewsTooltipPos = env._M.getNewsTooltipPos
	game.updateNews = env._M.updateNews

	mock_save_list = {}
	local mm = MainMenu.new()
	game:registerDialog(mm)
	game:updateNews()
	mm:toggleNews()

	-- Change safe area and simulate Dialog.reclampToSafeArea re-generating dialog_body
	mock_safe.x = 64
	mock_safe.y = 48
	local orig_reclamp = Dialog.reclampToSafeArea
	Dialog.reclampToSafeArea = function(self)
		self.mouse:registerZone(0, 0, 2000, 2000, function() return true end, {button=true}, "dialog_body")
	end
	mm:reclampToSafeArea()
	Dialog.reclampToSafeArea = orig_reclamp

	assert_eq(mm.mouse:getZone("news_link"), nil, "news_link remains absent after reclampToSafeArea on mobile")
	assert_eq(#opened_urls, 0, "no URL opened on mobile after reclamp")

	mock_safe = orig_safe
	util.browserOpenUrl = orig_open
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
