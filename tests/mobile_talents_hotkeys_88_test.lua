-- Batch 88 Regression Suite: Mobile UseTalents & MobileHotkeyPicker Ergonomics
-- Exercises REAL production engine.ui.Dialog, Button, Textzone, TextzoneList,
-- TreeList, VariableList, Slider, Separator, Mouse, KeyBind, MobileTalentConfig,
-- UseTalents, and MobileHotkeyPicker across screen sizes, DPI scales, locales,
-- and Batch 78 expanded hotbar view grids (12/16/18/20/24 slots, 7/8/10 pages).

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/modules/tome/class/?.lua;" .. package.path

local orig_require = require
_G.require = function(name)
	if type(name) == "string" and name:sub(1, 4) == "mod." then
		return orig_require(name:sub(5))
	end
	return orig_require(name)
end

-- =========================================================================
-- Test Assertions & Counters
-- =========================================================================
local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

local function assert_eq(a, b, msg)
	if a == b then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write(("FAIL: %s (got %s, expected %s)\n"):format(tostring(msg), tostring(a), tostring(b)))
	end
end

local function assert_ge(a, b, msg)
	if a >= b then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write(("FAIL: %s (got %s, expected >= %s)\n"):format(tostring(msg), tostring(a), tostring(b)))
	end
end

local function assert_le(a, b, msg)
	if a <= b then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write(("FAIL: %s (got %s, expected <= %s)\n"):format(tostring(msg), tostring(a), tostring(b)))
	end
end

local function assert_ascii_only(str, msg)
	local clean = tostring(str or ""):gsub("#[^#]*#", "")
	local bad_byte = nil
	for i = 1, #clean do
		local b = clean:byte(i)
		if b >= 0x80 then
			bad_byte = b
			break
		end
	end
	if bad_byte then
		failed = failed + 1
		io.stderr:write(("FAIL: %s (non-ASCII byte 0x%02X in %q)\n"):format(tostring(msg), bad_byte, clean))
	else
		passed = passed + 1
	end
end

-- =========================================================================
-- Minimal Engine Shims (driving real production engine.ui.* widgets)
-- =========================================================================
local rng_calls = 0
local orig_math_random = math.random
math.random = function(...)
	rng_calls = rng_calls + 1
	return orig_math_random(...)
end

function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do
		out[k] = (deep and type(v) == "table") and table.clone(v, true) or v
	end
	return setmetatable(out, getmetatable(t))
end
function table.reverse(t)
	local out = {}
	for k, v in pairs(t) do out[v] = k end
	return out
end
function table.merge(dst, src)
	for k, v in pairs(src or {}) do dst[k] = v end
	return dst
end
function table.append(dst, src)
	for i = 1, #(src or {}) do dst[#dst + 1] = src[i] end
	return dst
end

_G._t = function(s)
	if s == "Bind" and config.settings.locale == "zh_hans" then return "灵能捆绑" end
	return s
end
function string:tformat(...) return self:format(...) end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:toTString() return _G.tstring{ self } end
function string:toString() return self end
function string:split(sep)
	local out = {}
	for part in self:gmatch("[^" .. (sep or "\n") .. "]+") do
		out[#out + 1] = part
	end
	return out
end

local tstring_mt = {}
tstring_mt.__index = tstring_mt
function tstring_mt:add(v)
	self[#self + 1] = v
	return self
end
function tstring_mt:toString()
	local parts = {}
	for i = 1, #self do
		local v = self[i]
		if type(v) == "string" then
			parts[#parts + 1] = v
		end
	end
	return table.concat(parts)
end
tstring_mt.__tostring = tstring_mt.toString
function tstring_mt:splitLines(max_w, font)
	local w = self:maxWidth(font)
	return { self }, math.min(w, max_w or w)
end
function tstring_mt:maxWidth(font)
	local s = self:toString()
	if font and font.size then
		local w = font:size(s)
		return w
	end
	return #s * 8
end
function tstring_mt:drawOnSurface(s, max_w, max_h, font)
	return 1
end
_G.tstring = setmetatable({
	from = function(v)
		if getmetatable(v) == tstring_mt then return v end
		return setmetatable({ tostring(v or "") }, tstring_mt)
	end,
}, {
	__call = function(_, t)
		return setmetatable(t or {}, tstring_mt)
	end,
})

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 96, b = 96 },
	LIGHT_BLUE = { r = 96, g = 180, b = 255 },
	YELLOW = { r = 255, g = 255, b = 0 },
	SALMON = { r = 250, g = 128, b = 114 },
	GREY = { r = 160, g = 160, b = 160 },
	GOLD = { r = 255, g = 215, b = 0 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

local is_mobile_flag = true
local is_zh_flag = false
local dp_scale = 1.0
local safe_area = { x = 0, y = 0, w = 800, h = 440 }

_G.config = { settings = { locale = "en_US", tome = {} } }
package.loaded["config"] = _G.config
_G.profile = { auth = true, hash_valid = true, chat = { uc_ext = { sendTalentLink = function() end } } }

_G.util = {
	bound = function(v, mn, mx)
		if v < mn then return mn end
		if v > mx then return mx end
		return v
	end,
	minBound = function(v, mn, mx)
		if v < mn then return mn end
		if mx and v > mx then return mx end
		return v
	end,
	isMobileUI = function() return is_mobile_flag end,
	isZhHans = function() return is_zh_flag end,
	dp = function(v) return v * dp_scale end,
	getHudSafeArea = function() return safe_area end,
	getSafeArea = function() return safe_area.x, safe_area.y, safe_area.w, safe_area.h end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	hexToColor = function() return 255, 255, 255 end,
	isHex = function() return false end,
}

local drawn_badge_texts = {}
local drawn_quads = 0

local function makeTexture(w, h)
	return {
		w = w, h = h,
		toScreen = function() end,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function makeSurface(w, h)
	local s = { w = math.max(1, w or 16), h = math.max(1, h or 16) }
	function s:getSize() return self.w, self.h end
	function s:erase() end
	function s:merge() end
	function s:drawStringBlended() return 0, 0 end
	function s:drawColorStringBlended() return 0, 0 end
	function s:glTexture() return makeTexture(self.w, self.h), self.w, self.h end
	function s:updateTexture() end
	return s
end

local function measureUtf8Width(str, sz)
	local w = 0
	local i, len = 1, #str
	while i <= len do
		local b = str:byte(i)
		if b < 0x80 then
			w = w + sz * 0.52
			i = i + 1
		elseif b >= 0xF0 then
			w = w + sz * 1.0
			i = i + 4
		elseif b >= 0xE0 then
			w = w + sz * 1.0
			i = i + 3
		elseif b >= 0xC0 then
			w = w + sz * 0.75
			i = i + 2
		else
			i = i + 1
		end
	end
	return math.floor(w + 0.5)
end

local function makeFont(sz, line_skip)
	local f = { _sz = sz or 16, _ls = line_skip or ((sz or 16) + 3) }
	function f:setStyle() end
	function f:lineSkip() return self._ls end
	function f:height() return self._sz end
	function f:size(txt)
		local s = tostring(txt or ""):gsub("#[^#]*#", "")
		local w = math.max(8, measureUtf8Width(s, self._sz))
		return w, self._ls
	end
	function f:draw(txt, max_w)
		local s = tostring(txt or "")
		drawn_badge_texts[#drawn_badge_texts + 1] = s
		local clean = s:gsub("#[^#]*#", "")
		local eff_max = (type(max_w) == "number" and max_w > 0) and max_w or 100000
		local nlines = 0
		local max_line_w = 0
		local pos = 1
		while true do
			local nl = clean:find("\n", pos, true)
			local seg = nl and clean:sub(pos, nl - 1) or clean:sub(pos)
			local seg_w = (#seg == 0) and 0 or math.max(8, measureUtf8Width(seg, self._sz))
			local wrapped = math.max(1, math.ceil(seg_w / eff_max))
			nlines = nlines + wrapped
			local lw = math.min(seg_w, eff_max)
			if lw > max_line_w then max_line_w = lw end
			if not nl then break end
			pos = nl + 1
		end
		if nlines < 1 then nlines = 1 end
		local tex = makeTexture(max_line_w, self._ls)
		local out = {}
		for i = 1, nlines do
			out[i] = {
				w = max_line_w, h = self._ls,
				_tex = tex, _tex_w = max_line_w, _tex_h = self._ls,
				realw = max_line_w, str = s,
			}
		end
		return out, nlines, max_line_w
	end
	return f
end

local FONT_SCALE_PROFILES = {
	[50]  = { sz = 10, ls = 13 },
	[100] = { sz = 16, ls = 19 },
	[140] = { sz = 22, ls = 28 },
	[170] = { sz = 27, ls = 34 },
	[200] = { sz = 32, ls = 38 },
	[300] = { sz = 48, ls = 56 },
}

_G.core = {
	display = {
		size = function() return safe_area.w, safe_area.h end,
		getSafeArea = function() return safe_area.x, safe_area.y, safe_area.w, safe_area.h end,
		newFont = function(_, sz) return makeFont(sz) end,
		newSurface = function(w, h) return makeSurface(w, h) end,
		loadImage = function() return makeSurface(16, 16) end,
		drawQuad = function() drawn_quads = drawn_quads + 1 end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
		glRotate = function() end,
		glColor = function() end,
	},
	mouse = {
		get = function() return 0, 0, 0 end,
		reset = function() end,
	},
	key = {
		setUnicode = function() end,
		modState = function() return false end,
	},
	game = {
		getTime = function() return 1000 end,
	},
}

_G.fs = { exists = function() return true end }

-- Stub engine.Entity, engine.Tiles, engine.FontPackage, PlayerHotkeys cleanly
package.loaded["engine.Entity"] = {
	new = function(t)
		t = t or {}
		return {
			image = t.image,
			getDisplayString = function() return "[icon]" end,
			getMapObjects = function() end,
			toScreen = function() end,
		}
	end,
}

package.loaded["engine.Tiles"] = {
	new = function()
		return {
			use_images = true,
			get = function() return makeTexture(64, 64), 64, 64 end,
		}
	end,
}

local cur_font_sz, cur_font_ls = 16, 19
package.loaded["engine.FontPackage"] = {
	getFont = function(_, name) return "/data/font/DroidSans.ttf", cur_font_sz end,
}

package.loaded["engine.interface.PlayerHotkeys"] = {
	bindAllHotkeys = function() end,
}

-- Load REAL engine.class, Key, KeyBind, Mouse, UI widgets
require "engine.class"
_G.engine = _G.engine or {}
_G.engine.interface = _G.engine.interface or {}
_G.engine.interface.PlayerHotkeys = package.loaded["engine.interface.PlayerHotkeys"]
local Base = require "engine.ui.Base"
Base.ui = "metal"
Base.ui_conf = setmetatable({}, {
	__index = function()
		return {
			frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
			title_x = 0, title_y = 0,
			b7 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b8 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b9 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b4 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b5 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b6 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b1 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b2 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
			b3 = { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 },
		}
	end,
})
Base.font = makeFont(16, 19)
Base.font_h = 19
Base.font_mono = Base.font
Base.font_mono_h = 19
Base.font_bold = Base.font
Base.font_bold_h = 19
Base.getUITexture = function() return { t = makeTexture(16, 16), w = 16, h = 16, tw = 16, th = 16 } end
Base.makeFrame = function(_, _, w, h)
	local b = { t = makeTexture(16, 16), w = 4, h = 4, tw = 4, th = 4 }
	return {
		w = w or 16, h = h or 16, ox1 = -5, ox2 = 5, oy1 = -5, oy2 = 5,
		b1 = b, b2 = b, b3 = b, b4 = b, b5 = b, b6 = b, b7 = b, b8 = b, b9 = b,
		b = {},
	}
end
Base.drawFrame = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	return { t = makeTexture(tw, th), w = tw, h = th, tw = tw, th = th }
end
Base.textureToScreen = function() end
Base.sound = function() end

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local TreeList = require "engine.ui.TreeList"
local VariableList = require "engine.ui.VariableList"
local MobileTalentConfig = require "mod.class.uiset.MobileTalentConfig"
local UseTalents = require "mod.dialogs.UseTalents"
local MobileHotkeyPicker = require "mod.dialogs.MobileHotkeyPicker"

local FONT_CLASSES = { Base, Dialog, Button, Textzone, TextzoneList, TreeList, VariableList, UseTalents, MobileHotkeyPicker }
local function setFontScale(scale_pct)
	local prof = FONT_SCALE_PROFILES[scale_pct] or FONT_SCALE_PROFILES[100]
	cur_font_sz, cur_font_ls = prof.sz, prof.ls
	local f = makeFont(prof.sz, prof.ls)
	for _, cls in ipairs(FONT_CLASSES) do
		cls.font = f
		cls.font_h = prof.ls
		cls.font_mono = f
		cls.font_mono_h = prof.ls
		cls.font_bold = f
		cls.font_bold_h = prof.ls
	end
end
setFontScale(100)

-- =========================================================================
-- Game & Actor Helpers
-- =========================================================================
local registered_dialogs = {}
local unregistered_dialogs = {}
local mock_hotbar_info = { per_view = 12, is_expanded = false, cols = 6, rows = 2 }

local function resetGame(w, h, dp, zh)
	dp_scale = dp or 1.0
	is_zh_flag = zh and true or false
	config.settings.locale = is_zh_flag and "zh_hans" or "en_US"
	safe_area = { x = 0, y = 0, w = w, h = h }
	registered_dialogs = {}
	unregistered_dialogs = {}
	drawn_badge_texts = {}
	_G.game = {
		w = w, h = h,
		dialogs = registered_dialogs,
		uiset = {
			hotkeys_display_icons = { tiles = { id = "real_tiles" } },
			_getHotbarViewInfo = function() return mock_hotbar_info end,
			recordCompletedIntentionalSustainOff = function() end,
		},
		registerDialog = function(_, d)
			registered_dialogs[#registered_dialogs + 1] = d
		end,
		unregisterDialog = function(_, d)
			unregistered_dialogs[#unregistered_dialogs + 1] = d
			for i = #registered_dialogs, 1, -1 do
				if registered_dialogs[i] == d then
					table.remove(registered_dialogs, i)
					break
				end
			end
			local last = registered_dialogs[#registered_dialogs]
			if last and type(last.on_recover_focus) == "function" then
				last:on_recover_focus()
			end
		end,
		hasDialog = function(_, d)
			for i = 1, #registered_dialogs do
				if registered_dialogs[i] == d then return true end
			end
			return false
		end,
		onTickEnd = function(_, fn) fn() end,
	}
end

local function makeActor(pages)
	local toscreen_calls = {}
	local talents_def = {
		T_FLAME = {
			id = "T_FLAME", name = "Flame", mode = "activated",
			display_entity = {
				getDisplayString = function() return "" end,
				getMapObjects = function() end,
				toScreen = function(_, tiles, x, y, w, h)
					toscreen_calls[#toscreen_calls + 1] = { tiles = tiles, x = x, y = y, w = w, h = h }
				end,
			},
		},
		T_SHIELD = {
			id = "T_SHIELD", name = "Arcane Shield", mode = "sustained",
			display_entity = {
				getDisplayString = function() return "" end,
				getMapObjects = function() end,
				toScreen = function(_, tiles, x, y, w, h)
					toscreen_calls[#toscreen_calls + 1] = { tiles = tiles, x = x, y = y, w = w, h = h }
				end,
			},
		},
		T_PASSIVE = {
			id = "T_PASSIVE", name = "Armour Training", mode = "passive",
			display_entity = {
				getDisplayString = function() return "" end,
				getMapObjects = function() end,
				toScreen = function() end,
			},
		},
	}
	local confirm_map = {}
	local auto_map = {}
	local used = {}
	local actor = {
		name = "Hero",
		nb_hotkey_pages = pages or 7,
		hotkey_page = 1,
		hotkey = {},
		talents_def = talents_def,
		sustain_talents = {},
		changed = false,
		_toscreen_calls = toscreen_calls,
		_used = used,
		_confirm_map = confirm_map,
		_auto_map = auto_map,
		getName = function(self) return self.name end,
		knowTalent = function(_, tid) return talents_def[tid] ~= nil end,
		getTalentFromId = function(_, tid) return talents_def[tid] end,
		isTalentCoolingDown = function() return false end,
		preUseTalent = function() return true end,
		isTalentActive = function(self, tid) return self.sustain_talents[tid] == true end,
		isTalentConfirmable = function(_, t)
			local id = type(t) == "table" and t.id or t
			return confirm_map[id] == true
		end,
		setTalentConfirmable = function(_, tid, v)
			confirm_map[tid] = v and true or false
		end,
		isTalentAuto = function(_, t)
			local id = type(t) == "table" and t.id or t
			return auto_map[id]
		end,
		checkSetTalentAuto = function(_, tid, en, mode)
			auto_map[tid] = en and mode or nil
		end,
		getTalentFullDescription = function(_, t)
			return _G.tstring{ "Full description for " .. tostring(t.name) .. "\nDeals fire damage over 3 turns." }
		end,
		useTalent = function(_, tid)
			used[#used + 1] = tid
		end,
		playerLevelup = function() end,
	}
	return actor
end

local function rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh)
	return not (ax + aw <= bx or bx + bw <= ax or ay + ah <= by or by + bh <= ay)
end

local function uiRect(dlg, ui_obj)
	local entry = dlg.ui_by_ui and dlg.ui_by_ui[ui_obj]
	if not entry then return nil end
	return entry.x - (dlg.ix or 0), entry.y - (dlg.iy or 0), ui_obj.w or 0, ui_obj.h or 0
end

local RESOLUTIONS = {
	{ name = "320x240",        w = 320,  h = 240, dp = 1.0  },
	{ name = "640x360",        w = 640,  h = 360, dp = 1.0  },
	{ name = "800x440",        w = 800,  h = 440, dp = 1.0  },
	{ name = "1371x617_1.71",  w = 1371, h = 617, dp = 1.71 },
	{ name = "1280x800",       w = 1280, h = 800, dp = 1.0  },
}

-- =========================================================================
-- SECTION 1: MobileTalentConfig Slot Badges & Headers (12 vs 16/18/20/24)
-- =========================================================================
print("--- Section 1: Unambiguous Slot Badges & Headers (12/16/18/20/24) ---")
resetGame(1371, 617, 1.71, false)

-- Standard 12-slot grid
mock_hotbar_info = { per_view = 12, is_expanded = false, cols = 6, rows = 2 }
assert_eq(MobileTalentConfig.formatSlotBadge(1), "1-1", "12-slot slot 1 badge -> 1-1")
assert_eq(MobileTalentConfig.formatSlotBadge(12), "1-12", "12-slot slot 12 badge -> 1-12")
assert_eq(MobileTalentConfig.formatSlotBadge(17), "2-5", "12-slot slot 17 badge -> 2-5")
assert_eq(MobileTalentConfig.formatSlotBadge(120), "10-12", "12-slot slot 120 badge -> 10-12")
assert_eq(MobileTalentConfig.formatSlotHeader(17), "Slot 2-5 [17]", "12-slot en header")
assert_ascii_only(MobileTalentConfig.formatSlotHeader(17), "12-slot en header ASCII")
is_zh_flag = true
assert_eq(MobileTalentConfig.formatSlotHeader(17), "槽位 2-5 [17]", "12-slot zh header")
is_zh_flag = false

-- Batch 78 Expanded grids: 16, 18, 20, 24 across slots 1..120
local expanded_cases = {
	{ pv = 16, slot = 17,  en = "View 2-1 [17]",   zh = "视图 2-1 [17]",   last_en = "View 8-8 [120]"  },
	{ pv = 18, slot = 19,  en = "View 2-1 [19]",   zh = "视图 2-1 [19]",   last_en = "View 7-12 [120]" },
	{ pv = 20, slot = 21,  en = "View 2-1 [21]",   zh = "视图 2-1 [21]",   last_en = "View 6-20 [120]" },
	{ pv = 24, slot = 25,  en = "View 2-1 [25]",   zh = "视图 2-1 [25]",   last_en = "View 5-24 [120]" },
}
for _, ec in ipairs(expanded_cases) do
	mock_hotbar_info = { per_view = ec.pv, is_expanded = true }
	is_zh_flag = false
	assert_eq(MobileTalentConfig.formatSlotBadge(ec.slot), "S" .. ec.slot, ("pv=%d badge"):format(ec.pv))
	assert_eq(MobileTalentConfig.formatSlotHeader(ec.slot), ec.en, ("pv=%d en header"):format(ec.pv))
	assert_ascii_only(MobileTalentConfig.formatSlotHeader(ec.slot), ("pv=%d en header ASCII"):format(ec.pv))
	assert_eq(MobileTalentConfig.formatSlotBadge(120), "S120", ("pv=%d slot 120 badge"):format(ec.pv))
	assert_eq(MobileTalentConfig.formatSlotHeader(120), ec.last_en, ("pv=%d slot 120 header"):format(ec.pv))
	is_zh_flag = true
	assert_eq(MobileTalentConfig.formatSlotHeader(ec.slot), ec.zh, ("pv=%d zh header"):format(ec.pv))
	-- Verify all 1..120 slots produce valid unambiguous SN badges without error or '#'
	for s = 1, 120 do
		local b = MobileTalentConfig.formatSlotBadge(s)
		if b ~= ("S" .. s) then
			check(false, ("pv=%d slot %d unexpected badge %s"):format(ec.pv, s, tostring(b)))
		end
	end
	passed = passed + 1
end
mock_hotbar_info = { per_view = 12, is_expanded = false, cols = 6, rows = 2 }
is_zh_flag = false

-- =========================================================================
-- SECTION 2: UseTalents Clean Mobile Auto/Confirm Menu + Hooks + Legacy Mouse
-- =========================================================================
print("--- Section 2: UseTalents Clean Mobile Auto/Confirm Menu ---")
is_mobile_flag = true
resetGame(1371, 617, 1.71, false)
local actor = makeActor(10)
game.player = actor

local ut = UseTalents.new(actor)
local flame_item = ut:findItemByTalentId("T_FLAME")
check(flame_item ~= nil, "UseTalents finds T_FLAME")
ut:select(flame_item)

-- Register paired UseTalents:generate + UseTalents:use hook on dialog instance
local mod_hook_used = nil
ut.triggerHook = function(_, data)
	if data[1] == "UseTalents:generate" then
		data.menu[#data.menu + 1] = { name = "Addon Custom Action", what = "addon-custom-op" }
		-- Simulate a desktop addon injecting desktop-only entries that must be filtered on mobile
		data.menu[#data.menu + 1] = { name = "Link in chat", what = "chat-link" }
		data.menu[#data.menu + 1] = { name = "Hotkey 42", what = 42 }
		data.menu[#data.menu + 1] = { name = "Bind to left mouse click (on a target)", what = "left" }
		data.menu[#data.menu + 1] = { name = "Bind to middle mouse click (on a target)", what = "middle" }
	elseif data[1] == "UseTalents:use" then
		mod_hook_used = { what = data.what, tid = data.talent and data.talent.id, item = data.item }
	end
end

-- Open mobile Auto/Confirm menu (with NO legacy mouse binds initially)
registered_dialogs = {}
ut:mobileAutoSelected()
local cfg_dlg = registered_dialogs[#registered_dialogs]
check(cfg_dlg and cfg_dlg.c_list and cfg_dlg.c_list.list, "UseTalents mobile Auto/Confirm opens listPopup")
local mlist = cfg_dlg.c_list.list
-- Expected: 1 confirm + 5 auto modes + 1 valid addon entry = 7 (0 Hotkey N, 0 Left/Middle, 0 Link in chat, 0 legacy mouse)
assert_eq(#mlist, 7, "Clean mobile Auto/Confirm has 6 core + 1 valid addon entry (no desktop bloat)")
for i, entry in ipairs(mlist) do
	local plain = tostring(entry.name):gsub("#[^#]*#", "")
	check(not plain:match("^Hotkey %d+$"), "No desktop Hotkey N row: " .. plain)
	check(not plain:find("left mouse click", 1, true), "No Left mouse bind row: " .. plain)
	check(not plain:find("middle mouse click", 1, true), "No Middle mouse bind row: " .. plain)
	check(not plain:find("Link in chat", 1, true), "No offline Link in chat row: " .. plain)
	check(entry.what ~= "clear-legacy-mouse", "No legacy mouse cleanup row when unbound")
	assert_ascii_only(entry.name, "en_US Auto/Confirm row " .. i .. " is strictly ASCII")
end

-- 1-tap apply & return: select Confirm (row 1)
cfg_dlg.c_list.sel = 1
cfg_dlg.key:triggerVirtual("ACCEPT")
assert_eq(actor._confirm_map.T_FLAME, true, "1-tap Confirm enables setTalentConfirmable")
assert_eq(actor.changed, true, "actor.changed set after Confirm toggle")
check(not game:hasDialog(cfg_dlg), "1-tap apply immediately closes popup (no extra [Done] tap)")

-- Re-open: Confirm is now highlighted with ASCII '* ' in en_US
registered_dialogs = {}
ut:mobileAutoSelected()
cfg_dlg = registered_dialogs[#registered_dialogs]
check(cfg_dlg.c_list.list[1].name:find("* ", 1, true) ~= nil, "en_US active Confirm highlighted with ASCII '* '")
assert_ascii_only(cfg_dlg.c_list.list[1].name, "en_US active Confirm strictly ASCII")
-- Test all 5 auto-use modes + active highlight + explicit Disable auto-use
for mode = 1, 5 do
	cfg_dlg.c_list.sel = mode + 1
	cfg_dlg.key:triggerVirtual("ACCEPT")
	assert_eq(actor._auto_map.T_FLAME, mode, "1-tap enables auto-use mode " .. mode)
	check(not game:hasDialog(cfg_dlg), "mode " .. mode .. " closes immediately on 1 tap")

	-- Re-open and verify active highlight + explicit Disable auto-use row
	registered_dialogs = {}
	ut:mobileAutoSelected()
	cfg_dlg = registered_dialogs[#registered_dialogs]
	check(cfg_dlg.c_list.list[mode + 1].name:find("* ", 1, true) ~= nil, "active auto mode " .. mode .. " highlighted with '* '")
	assert_eq(cfg_dlg.c_list.list[7].what, "auto-dis", "explicit Disable auto-use row present when auto-use active")
	assert_ascii_only(cfg_dlg.c_list.list[mode + 1].name, "active auto mode " .. mode .. " strictly ASCII")
end
-- Tap explicit Disable auto-use row (row 7) -> disables in 1 tap
cfg_dlg.c_list.sel = 7
cfg_dlg.key:triggerVirtual("ACCEPT")
assert_eq(actor._auto_map.T_FLAME, nil, "1-tap Disable auto-use clears auto mode")

-- Test zh_hans active highlight uses '★ '
is_zh_flag = true
actor._auto_map.T_FLAME = 2
registered_dialogs = {}
ut:mobileAutoSelected()
cfg_dlg = registered_dialogs[#registered_dialogs]
check(cfg_dlg.c_list.list[1].name:find("★ ", 1, true) ~= nil, "zh_hans active Confirm uses '★ '")
check(cfg_dlg.c_list.list[3].name:find("★ ", 1, true) ~= nil, "zh_hans active Auto mode 2 uses '★ '")
-- Tapping active mode row itself also disables auto-use in 1 tap
cfg_dlg.c_list.sel = 3
cfg_dlg.key:triggerVirtual("ACCEPT")
assert_eq(actor._auto_map.T_FLAME, nil, "1-tap on active auto row disables auto-use")
is_zh_flag = false

-- Test paired UseTalents:use hook dispatch for valid third-party addon entry
registered_dialogs = {}
ut:mobileAutoSelected()
cfg_dlg = registered_dialogs[#registered_dialogs]
local addon_idx = nil
for i, e in ipairs(cfg_dlg.c_list.list) do
	if e.what == "addon-custom-op" then addon_idx = i; break end
end
check(addon_idx ~= nil, "Valid third-party addon entry preserved in mobile Auto/Confirm menu")
cfg_dlg.c_list.sel = addon_idx
cfg_dlg.key:triggerVirtual("ACCEPT")
check(mod_hook_used and mod_hook_used.what == "addon-custom-op" and mod_hook_used.tid == "T_FLAME",
	"Paired UseTalents:use hook dispatched for custom addon entry")

-- Test legacy desktop mouse-binding cleanup ONLY when bound on imported save
actor.auto_shoot_talent = "T_FLAME"
actor.auto_shoot_midclick_talent = "T_FLAME"
registered_dialogs = {}
ut:mobileAutoSelected()
cfg_dlg = registered_dialogs[#registered_dialogs]
local legacy_idx = nil
for i, e in ipairs(cfg_dlg.c_list.list) do
	if e.what == "clear-legacy-mouse" then legacy_idx = i; break end
end
check(legacy_idx ~= nil, "Legacy mouse cleanup row appears when auto_shoot_talent/midclick set")
cfg_dlg.c_list.sel = legacy_idx
cfg_dlg.key:triggerVirtual("ACCEPT")
assert_eq(actor.auto_shoot_talent, nil, "Legacy auto_shoot_talent cleared")
assert_eq(actor.auto_shoot_midclick_talent, nil, "Legacy auto_shoot_midclick_talent cleared")

-- =========================================================================
-- SECTION 3: UseTalents Right-Pane Icon Header & mobileBindSelected Layout
--            Across {320x240, 640x360, 800x440, 1371x617 dp=1.71, 1280x800} x {en_US, zh_hans}
-- =========================================================================
print("--- Section 3: UseTalents Right-Pane Icon 0-Overlap & Bind Grid 0-Overflow ---")
local layout_report = {}

for _, res in ipairs(RESOLUTIONS) do
	for _, zh in ipairs({ false, true }) do
		local tag = res.name .. (zh and "_zh" or "_en")
		is_mobile_flag = true
		resetGame(res.w, res.h, res.dp, zh)
		local a = makeActor(10)
		a.hotkey[17] = { "talent", "T_FLAME" }
		a.auto_shoot_talent = "T_FLAME"
		game.player = a

		local d = UseTalents.new(a)
		assert_eq(d.b_mobile_bind.text, zh and "绑定" or "Bind", tag .. ": hotkey bind label")
		local item = d:findItemByTalentId("T_FLAME")
		d:select(item)

		-- Exercise REAL innerDisplay -> entity:toScreen()!
		a._toscreen_calls = {}
		d.cur_item.entity.toScreen = function(_, tiles, x, y, w, h)
			a._toscreen_calls[#a._toscreen_calls + 1] = { tiles = tiles, x = x, y = y, w = w, h = h }
		end
		d:innerDisplay(0, 0, 1)

		local dx, dy, dw, dh = uiRect(d, d.c_desc)
		check(dx ~= nil, tag .. ": UseTalents c_desc placed")
		assert_eq(d.c_desc.h, d.c_desc.dest_area.h, tag .. ": c_desc height matches dest_area.h")
		assert_ge(dx, 0, tag .. ": c_desc left >= 0")
		assert_ge(dy, 0, tag .. ": c_desc top >= 0")
		assert_le(dx + dw, d.iw, tag .. ": c_desc right <= iw")
		assert_le(dy + dh, d.ih, tag .. ": c_desc bottom <= ih")

		if res.w == 320 and res.h == 240 then
			-- Ultra-short screen omits redundant icon so detail text keeps full vertical space
			assert_eq(#a._toscreen_calls, 0, tag .. ": ultra-short omits redundant right-pane icon")
			assert_eq(dy, 0, tag .. ": ultra-short c_desc starts at top=0")
		else
			assert_eq(#a._toscreen_calls, 1, tag .. ": right-pane icon rendered via real toScreen()")
			local tc = a._toscreen_calls[1]
			local ix_rel = tc.x - (d.ix or 0)
			local iy_rel = tc.y - (d.iy or 0)
			check(not rectsOverlap(ix_rel, iy_rel, tc.w, tc.h, dx, dy, dw, dh),
				tag .. (": icon (%d,%d %dx%d) does NOT overlap c_desc (%d,%d %dx%d)"):format(ix_rel, iy_rel, tc.w, tc.h, dx, dy, dw, dh))
			assert_le(iy_rel + tc.h, dy, tag .. ": icon strictly above c_desc")
			assert_ge(ix_rel, 0, tag .. ": icon inside inner left")
			assert_le(ix_rel + tc.w, d.iw, tag .. ": icon inside inner right")
			if d.c_mobile_hdr then
				local hx, hy, hw, hh = uiRect(d, d.c_mobile_hdr)
				check(not rectsOverlap(hx, hy, hw, hh, dx, dy, dw, dh), tag .. ": c_mobile_hdr disjoint from c_desc")
				check(not rectsOverlap(hx, hy, hw, hh, ix_rel, iy_rel, tc.w, tc.h), tag .. ": c_mobile_hdr disjoint from icon")
			end
		end

		-- Bottom action bar disjoint from c_desc & c_list
		local bar_btns = { d.b_mobile_use, d.b_mobile_bind, d.b_mobile_auto, d.b_mobile_levelup, d.b_mobile_close }
		for bi = 1, #bar_btns do
			local bx, by, bw, bh = uiRect(d, bar_btns[bi])
			check(not rectsOverlap(bx, by, bw, bh, dx, dy, dw, dh), tag .. ": action btn " .. bi .. " disjoint from c_desc")
		end

		-- mobileBindSelected() 0-overflow & pairwise disjoint across 7/8/10 pages
		for _, page_cnt in ipairs({ 7, 8, 10 }) do
			a.nb_hotkey_pages = page_cnt
			a.hotkey_page = 1
			d:mobileBindSelected()
			local bd = d._mobile_bind_dialog
			check(bd ~= nil and #bd._slot_buttons == 12, tag .. " p=" .. page_cnt .. ": bind dialog has 12 slot buttons")
			assert_eq(bd._pages, page_cnt, tag .. " p=" .. page_cnt .. ": bind dialog respects nb_hotkey_pages")

			local all_b = {}
			for i = 1, 12 do all_b[#all_b + 1] = bd._slot_buttons[i] end
			all_b[#all_b + 1] = bd._unbind_button
			if bd._prev_button then all_b[#all_b + 1] = bd._prev_button end
			if bd._next_button then all_b[#all_b + 1] = bd._next_button end

			for i = 1, #all_b do
				local ax, ay, aw, ah = uiRect(bd, all_b[i])
				assert_ge(ax, 0, tag .. " bind btn " .. i .. " lx >= 0")
				assert_ge(ay, 0, tag .. " bind btn " .. i .. " ly >= 0")
				assert_le(ax + aw, bd.iw, tag .. " bind btn " .. i .. " right <= iw")
				assert_le(ay + ah, bd.ih, tag .. " bind btn " .. i .. " bottom <= ih")
				for j = i + 1, #all_b do
					local bx, by, bw, bh = uiRect(bd, all_b[j])
					check(not rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh),
						tag .. (" bind btns %d & %d pairwise disjoint"):format(i, j))
				end
			end

			-- Navigate to last page via '<' wrap and verify slot 12*pages!
			bd._prev_button.fct()
			assert_eq(bd._slot_buttons[12]._slot, 12 * page_cnt,
				tag .. " p=" .. page_cnt .. ": '<' wraps to last slot " .. (12 * page_cnt))
			bd._next_button.fct()
			assert_eq(bd._slot_buttons[1]._slot, 1,
				tag .. " p=" .. page_cnt .. ": '>' wraps back to slot 1")
			game:unregisterDialog(bd)
		end

		-- Verify Unbind in mobileBindSelected clears BOTH hotkey slots AND legacy mouse bindings!
		a.nb_hotkey_pages = 10
		a.hotkey[119] = { "talent", "T_FLAME" }
		a.auto_shoot_talent = "T_FLAME"
		a.auto_shoot_midclick_talent = "T_FLAME"
		d:mobileBindSelected()
		d._mobile_bind_dialog._unbind_button.fct()
		assert_eq(a.hotkey[17], nil, tag .. ": Unbind clears slot 17")
		assert_eq(a.hotkey[119], nil, tag .. ": Unbind clears slot 119 (page 10)")
		assert_eq(a.auto_shoot_talent, nil, tag .. ": Unbind clears legacy auto_shoot_talent")
		assert_eq(a.auto_shoot_midclick_talent, nil, tag .. ": Unbind clears legacy auto_shoot_midclick_talent")

		if not zh then
			local icon_info = d._mobile_icon_rect and ("%dx%d@y=%d"):format(d._mobile_icon_rect.w, d._mobile_icon_rect.h, d._mobile_icon_rect.y) or "omitted"
			layout_report[#layout_report + 1] = ("UseTalents %-14s: iw=%d ih=%d hdr_h=%d desc_top=%d desc_h=%d icon=%s"):format(
				res.name, d.iw, d.ih, d._mobile_hdr_h or 0, d._mobile_desc_top or 0, d.c_desc.h, icon_info)
		end
	end
end

-- =========================================================================
-- SECTION 4: UseTalents Desktop Zero Regression
-- =========================================================================
print("--- Section 4: UseTalents Desktop Zero Regression ---")
is_mobile_flag = false
resetGame(1280, 800, 1.0, false)
local pc_actor = makeActor(7)
pc_actor.hotkey[17] = { "talent", "T_FLAME" }
game.player = pc_actor
local pc_ut = UseTalents.new(pc_actor)
assert_eq(pc_ut.b_mobile_use, nil, "Desktop UseTalents has no mobile action bar")
assert_eq(pc_ut.c_mobile_hdr, nil, "Desktop UseTalents has no mobile header widget")
local pc_flame = pc_ut:findItemByTalentId("T_FLAME")
assert_eq(pc_flame.hotkey(pc_flame), "H.Key 17", "Desktop hotkey column keeps 'H.Key 17'")
-- Desktop right-click keeps vanilla menu with Hotkey N & mouse binds & Link in chat
registered_dialogs = {}
pc_ut:use(pc_flame, "right")
local pc_menu = registered_dialogs[#registered_dialogs]
local pc_list_widget = pc_menu and (pc_menu.c_list or (pc_menu.uis and pc_menu.uis[3] and pc_menu.uis[3].ui))
local has_pc_left, has_pc_hk1, has_pc_chat = false, false, false
for _, e in ipairs((pc_list_widget and pc_list_widget.list) or {}) do
	if e.what == "left" then has_pc_left = true end
	if e.what == 1 then has_pc_hk1 = true end
	if e.what == "chat-link" then has_pc_chat = true end
end
check(has_pc_left and has_pc_hk1 and has_pc_chat, "Desktop right-click menu preserved unchanged")
-- Desktop left-click casts immediately
pc_ut.c_list.fct(pc_flame, 1, "left")
assert_eq(pc_actor._used[1], "T_FLAME", "Desktop left-click casts talent immediately")

-- =========================================================================
-- SECTION 5: MobileHotkeyPicker Button Heights (>= 42dp / >= 36dp), 0-Overlap,
--            Batch 78 Badges, Single-Tap Config, 2-Tap Bind, Dual Icon & Anti-Spoiler
-- =========================================================================
print("--- Section 5: MobileHotkeyPicker Responsive Heights, Badges & Contracts ---")
is_mobile_flag = true

local function makePickerFixture(actor)
	local sub_calls = 0
	local main_calls = 0
	local tal_ent = {
		toScreen = function() main_calls = main_calls + 1 end,
	}
	local obj_ent = {
		toScreen = function() sub_calls = sub_calls + 1 end,
	}
	local unid_obj = {
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "shining rod" end,
		getDesc = function() return "A mysterious glowing rod." end,
		toScreen = function() sub_calls = sub_calls + 1 end,
	}
	local items = {
		{
			id = "T_FLAME", tid = "T_FLAME", name = "Flame", kind = "talent",
			category = "active", talent = actor.talents_def.T_FLAME,
			display_entity = tal_ent, is_cur_slot = true,
		},
		{
			id = "T_SHIELD", tid = "T_SHIELD", name = "Arcane Shield", kind = "talent",
			category = "sustained", is_sustained = true, talent = actor.talents_def.T_SHIELD,
			display_entity = tal_ent, bound_slot = 17,
		},
		{
			id = "rod of recall", name = "shining rod", kind = "inventory",
			category = "item", is_item = true, is_equipped = true,
			object = unid_obj, display_entity = tal_ent, sub_entity = obj_ent,
			use_talent = { name = "Recall" }, bound_slot = 120,
		},
	}
	return items, function() return main_calls, sub_calls end
end

for _, res in ipairs(RESOLUTIONS) do
	resetGame(res.w, res.h, res.dp, false)
	mock_hotbar_info = { per_view = 16, is_expanded = true, cols = 8, rows = 2 }
	local pa = makeActor(10)
	game.player = pa
	local items, getCalls = makePickerFixture(pa)
	local picker = MobileHotkeyPicker.new{
		player = pa,
		slot = 17,
		title = "Hotkey Slot 17",
		items = items,
		has_cur = true,
		cur_name = "Flame",
		cur_kind = "talent",
		cur_id = "T_FLAME",
	}

	-- Expanded title clarifies BOTH View & logical slot ([17])
	assert_eq(picker.title, "View 2-1 [17]", res.name .. ": expanded picker title is 'View 2-1 [17]'")
	assert_ascii_only(picker.title, res.name .. ": picker title ASCII-only")

	-- Measure ALL 4 bottom buttons: MUST be >= 42dp (never 16-19dp at dp=1.71!)
	local footer_btns = { picker.b_bind, picker.b_config, picker.b_unbind, picker.b_close }
	local min_footer_dp = math.huge
	for i, b in ipairs(footer_btns) do
		check(b ~= nil, res.name .. ": footer button " .. i .. " exists")
		local bh_dp = b.h / res.dp
		if bh_dp < min_footer_dp then min_footer_dp = bh_dp end
		assert_ge(bh_dp, 41.5, res.name .. (": footer btn %d height %.2fdp >= 42dp"):format(i, bh_dp))
	end

	-- Measure ALL 4 top filter buttons: MUST be >= 36dp!
	check(picker.filter_btns ~= nil, res.name .. ": filter bar present")
	local min_filter_dp = math.huge
	local filter_list = {
		picker.filter_btns.all,
		picker.filter_btns.active,
		picker.filter_btns.sustained,
		picker.filter_btns.item,
	}
	for i, fb in ipairs(filter_list) do
		check(fb ~= nil, res.name .. ": filter button " .. i .. " exists")
		local fh_dp = fb.h / res.dp
		if fh_dp < min_filter_dp then min_filter_dp = fh_dp end
		assert_ge(fh_dp, 35.5, res.name .. (": filter btn %d height %.2fdp >= 36dp"):format(i, fh_dp))
	end

	-- Grid has ample height & zero overlap across all widgets in picker.uis
	check(picker.c_grid and picker.c_grid.h >= 44, res.name .. ": grid height ample (" .. tostring(picker.c_grid and picker.c_grid.h) .. ")")
	local all_widgets = {}
	for _, u in ipairs(picker.uis) do
		local x, y, w, h = u.x - (picker.ix or 0), u.y - (picker.iy or 0), u.ui.w or 0, u.ui.h or 0
		assert_ge(x, 0, res.name .. ": picker widget lx >= 0")
		assert_ge(y, 0, res.name .. ": picker widget ly >= 0")
		assert_le(x + w, picker.iw, res.name .. ": picker widget right <= iw")
		assert_le(y + h, picker.ih, res.name .. ": picker widget bottom <= ih")
		all_widgets[#all_widgets + 1] = { x = x, y = y, w = w, h = h }
	end
	for i = 1, #all_widgets do
		for j = i + 1, #all_widgets do
			local a, b = all_widgets[i], all_widgets[j]
			check(not rectsOverlap(a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h),
				res.name .. (": picker widgets %d & %d disjoint"):format(i, j))
		end
	end

	-- reclampToSafeArea() preserves 0 overlap
	picker:reclampToSafeArea()
	for _, u in ipairs(picker.uis) do
		local x, y, w, h = u.x - (picker.ix or 0), u.y - (picker.iy or 0), u.ui.w or 0, u.ui.h or 0
		assert_le(x + w, picker.iw, res.name .. ": post-reclamp right <= iw")
		assert_le(y + h, picker.ih, res.name .. ": post-reclamp bottom <= ih")
	end

	-- Display grid: verifies dual item/talent icons + 'S17' / 'S120' corner badges (zero misleading '2-5'!)
	drawn_badge_texts = {}
	picker.c_grid:display(0, 0, 1, 0, 0)
	local mc, sc = getCalls()
	check(mc >= 3 and sc >= 1, res.name .. ": dual talent + sub_entity item thumbnails rendered")
	local saw_17, saw_120, saw_misleading_2_5 = false, false, false
	for _, txt in ipairs(drawn_badge_texts) do
		if txt == "S17" then saw_17 = true end
		if txt == "S120" then saw_120 = true end
		if txt == "2-5" then saw_misleading_2_5 = true end
	end
	check(saw_17, res.name .. ": expanded grid renders unambiguous 'S17' badge")
	check(saw_120, res.name .. ": expanded grid renders unambiguous 'S120' badge")
	check(not saw_misleading_2_5, res.name .. ": expanded grid NEVER renders misleading '2-5'")

	-- Detail text & narrow header checks (ASCII-safe + expanded View header + unidentified anti-spoiler)
	picker:selectIndex(2)
	if picker.c_desc then
		check(tostring(picker.c_desc.text):find("View 2-1 [17]", 1, true) ~= nil,
			res.name .. ": detail text shows 'View 2-1 [17]' for expanded slot 17")
		assert_ascii_only(picker.c_desc.text, res.name .. ": detail text strictly ASCII in en_US")
	end
	if picker.c_narrow_hdr then
		check(tostring(picker.c_narrow_hdr.text):find("[S17]", 1, true) ~= nil,
			res.name .. ": narrow header shows '[S17]' for expanded slot 17")
		assert_ascii_only(picker.c_narrow_hdr.text, res.name .. ": narrow header strictly ASCII in en_US")
	end

	-- Unidentified item anti-spoiler check
	picker:selectIndex(3)
	if picker.c_desc then
		check(tostring(picker.c_desc.text):find("shining rod", 1, true) ~= nil, res.name .. ": shows non-spoiler 'shining rod'")
		check(tostring(picker.c_desc.text):find("rod of recall", 1, true) == nil, res.name .. ": NEVER leaks force_id 'rod of recall'")
		check(tostring(picker.c_desc.text):find("View 8-8 [120]", 1, true) ~= nil, res.name .. ": slot 120 shows 'View 8-8 [120]'")
	end

	layout_report[#layout_report + 1] = ("Picker     %-14s: iw=%d ih=%d footer_min=%.1fdp filter_min=%.1fdp grid_h=%d"):format(
		res.name, picker.iw, picker.ih, min_footer_dp, min_filter_dp, picker.c_grid.h)
end

-- Verify standard 12-slot MobileHotkeyPicker keeps "2-5" badge & standard title
resetGame(1371, 617, 1.71, false)
mock_hotbar_info = { per_view = 12, is_expanded = false, cols = 6, rows = 2 }
local p12 = makeActor(7)
game.player = p12
local items12 = makePickerFixture(p12)
local bind_received = nil
local picker12 = MobileHotkeyPicker.new{
	player = p12,
	slot = 1,
	items = items12,
	has_cur = true,
	cur_name = "Flame",
	cur_kind = "talent",
	cur_id = "T_FLAME",
	on_bind = function(id, kind) bind_received = { id = id, kind = kind } end,
}
assert_eq(picker12.title, "Hotkey Slot 1", "12-slot standard picker keeps 'Hotkey Slot 1' title")
drawn_badge_texts = {}
picker12.c_grid:display(0, 0, 1, 0, 0)
local saw_2_5 = false
for _, txt in ipairs(drawn_badge_texts) do
	if txt == "2-5" then saw_2_5 = true end
end
check(saw_2_5, "12-slot grid renders standard '2-5' badge for slot 17")

-- Route openTalentConfig() through shared single-tap menu
p12.auto_shoot_talent = "T_FLAME"
registered_dialogs = {}
picker12:selectIndex(1)
picker12:openTalentConfig()
local pcfg = registered_dialogs[#registered_dialogs]
check(pcfg and pcfg.c_list, "MobileHotkeyPicker:openTalentConfig opens shared single-tap listPopup")
-- Mode 4 is at index 5
pcfg.c_list.sel = 5
pcfg.key:triggerVirtual("ACCEPT")
assert_eq(p12._auto_map.T_FLAME, 4, "MobileHotkeyPicker 1-tap sets auto mode 4")
assert_eq(p12.changed, true, "MobileHotkeyPicker sets p.changed = true")
check(tostring(picker12.c_desc.text):find("enemies visible & adjacent", 1, true) ~= nil,
	"MobileHotkeyPicker refreshes detail text immediately")

-- Verify 1st tap preview -> 2nd tap bind contract + inventory vs talent discrimination
assert_eq(picker12.user_tapped_idx, nil, "pre-selection is NOT treated as first tap")
picker12:onTapGridItem(picker12.items[1], 1)
assert_eq(bind_received, nil, "1st tap on pre-selected item previews without binding")
picker12:onTapGridItem(picker12.items[3], 3)
assert_eq(bind_received, nil, "1st tap on item 3 previews without binding")
picker12:onTapGridItem(picker12.items[3], 3)
check(bind_received and bind_received.kind == "inventory" and bind_received.id == "rod of recall",
	"2nd tap on inventory item commits kind='inventory' with force_id key")

-- Verify ultra-short graceful scaling via real Dialog:reclampToSafeArea() keeps 0 overlap
dp_scale = 1.0
safe_area = { x = 0, y = 0, w = 200, h = 150 }
game.w, game.h = 200, 150
picker12:reclampToSafeArea()
assert_le(picker12.w, 200, "reclamp clamps picker.w <= 200")
assert_le(picker12.h, 150, "reclamp clamps picker.h <= 150")
local ultra_widgets = {}
for _, u in ipairs(picker12.uis) do
	local x, y, w, h = u.x - (picker12.ix or 0), u.y - (picker12.iy or 0), u.ui.w or 0, u.ui.h or 0
	assert_ge(x, 0, "ultra-compact widget lx >= 0")
	assert_ge(y, 0, "ultra-compact widget ly >= 0")
	assert_le(x + w, picker12.iw, "ultra-compact widget right <= iw")
	assert_le(y + h, picker12.ih, "ultra-compact widget bottom <= ih")
	ultra_widgets[#ultra_widgets + 1] = { x = x, y = y, w = w, h = h }
end
for i = 1, #ultra_widgets do
	for j = i + 1, #ultra_widgets do
		local a, b = ultra_widgets[i], ultra_widgets[j]
		check(not rectsOverlap(a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h),
			("ultra-compact widgets %d & %d disjoint"):format(i, j))
	end
end

-- =========================================================================
-- SECTION 6: Round-1 Review Fixes (R1-M1, R1-M2, R1-M3, R2-M1/M2/M3, R2-N2/N3)
-- =========================================================================
print("--- Section 6: Liveness Guards, Deferred Auto Focus Recovery, & Font-Scale Matrix ---")

-- 6a. R1-M1: Dead actor & replaced game.player produce 0 mutations in UseTalents & MobileTalentConfig
do
	is_mobile_flag = true
	setFontScale(100)
	resetGame(1371, 617, 1.71, false)
	local a1 = makeActor(7)
	a1.hotkey[1] = { "talent", "T_FLAME" }
	a1.auto_shoot_talent = "T_FLAME"
	a1.auto_shoot_midclick_talent = "T_FLAME"
	game.player = a1

	local ut1 = UseTalents.new(a1)
	local f_item = ut1:findItemByTalentId("T_FLAME")
	ut1:select(f_item)
	local hook_called = 0
	ut1.triggerHook = function(_, data)
		if data[1] == "UseTalents:generate" then
			data.menu[#data.menu + 1] = { name = "Mod Op", what = "mod-op" }
		elseif data[1] == "UseTalents:use" then
			hook_called = hook_called + 1
		end
	end

	-- Open bind dialog & config menu while alive, then kill actor BEFORE callback fires!
	ut1:mobileBindSelected()
	local bd_dead = ut1._mobile_bind_dialog
	registered_dialogs = { ut1 }
	ut1:mobileAutoSelected()
	local cfg_dead = registered_dialogs[#registered_dialogs]
	a1.changed = false
	a1.dead = true

	-- Dead actor: bind button, unbind button, defineHotkey, confirm/auto/legacy/hook all produce 0 mutations!
	bd_dead._slot_buttons[5].fct()
	assert_eq(a1.hotkey[5], nil, "R1-M1: dead actor rejects slot bind")
	bd_dead._unbind_button.fct()
	assert_eq(a1.hotkey[1] and a1.hotkey[1][2], "T_FLAME", "R1-M1: dead actor rejects Unbind")
	assert_eq(a1.auto_shoot_talent, "T_FLAME", "R1-M1: dead actor preserves legacy auto_shoot_talent")
	assert_eq(a1.auto_shoot_midclick_talent, "T_FLAME", "R1-M1: dead actor preserves legacy midclick")
	ut1:defineHotkey(6)
	assert_eq(a1.hotkey[6], nil, "R1-M1: dead actor rejects defineHotkey")
	cfg_dead.c_list.sel = 1
	cfg_dead.key:triggerVirtual("ACCEPT")
	assert_eq(a1._confirm_map.T_FLAME, nil, "R1-M1: dead actor rejects confirm toggle")
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({ actor = a1, tid = "T_FLAME", hook_host = ut1 }, { what = "auto-en-2", mode = 2 }), false, "R1-M1: dead actor rejects auto-use toggle")
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({ actor = a1, tid = "T_FLAME", hook_host = ut1 }, { what = "clear-legacy-mouse" }), false, "R1-M1: dead actor rejects legacy mouse cleanup")
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({ actor = a1, tid = "T_FLAME", hook_host = ut1 }, { what = "mod-op" }), false, "R1-M1: dead actor rejects hook dispatch")
	assert_eq(a1._auto_map.T_FLAME, nil, "R1-M1: dead actor auto map untouched")
	assert_eq(hook_called, 0, "R1-M1: dead actor hook never called")
	assert_eq(a1.changed, false, "R1-M1: dead actor changed flag untouched")

	-- Replaced game.player: alive actor a2 replaced by a3 BEFORE callback fires -> 0 mutations!
	local a2 = makeActor(7)
	a2.hotkey[1] = { "talent", "T_FLAME" }
	a2.auto_shoot_talent = "T_FLAME"
	local a3 = makeActor(7)
	game.player = a2
	local ut2 = UseTalents.new(a2)
	ut2:select(ut2:findItemByTalentId("T_FLAME"))
	ut2:mobileBindSelected()
	local bd_rep = ut2._mobile_bind_dialog
	registered_dialogs = { ut2 }
	ut2:mobileAutoSelected()
	local cfg_rep = registered_dialogs[#registered_dialogs]
	a2.changed = false
	game.player = a3 -- replaced!

	bd_rep._slot_buttons[4].fct()
	assert_eq(a2.hotkey[4], nil, "R1-M1: replaced game.player rejects bind")
	bd_rep._unbind_button.fct()
	assert_eq(a2.hotkey[1] and a2.hotkey[1][2], "T_FLAME", "R1-M1: replaced game.player rejects unbind")
	assert_eq(a2.auto_shoot_talent, "T_FLAME", "R1-M1: replaced game.player preserves legacy mouse bind")
	cfg_rep.c_list.sel = 2 -- auto-en-1
	cfg_rep.key:triggerVirtual("ACCEPT")
	assert_eq(a2._auto_map.T_FLAME, nil, "R1-M1: replaced game.player rejects auto-use toggle")
	assert_eq(a2.changed, false, "R1-M1: replaced game.player changed flag untouched")
end

-- 6b. R1-M2: MobileHotkeyPicker rejects dead & replaced players on 2nd-tap bind, Bind btn, and Unbind btn
do
	resetGame(1371, 617, 1.71, false)
	local pm = makeActor(7)
	pm.hotkey[1] = { "talent", "T_FLAME" }
	game.player = pm
	local bind_cnt, unbind_cnt = 0, 0
	local items_m = makePickerFixture(pm)
	local pk = MobileHotkeyPicker.new{
		player = pm,
		slot = 1,
		items = items_m,
		has_cur = true,
		cur_name = "Flame",
		cur_kind = "talent",
		cur_id = "T_FLAME",
		on_bind = function() bind_cnt = bind_cnt + 1 end,
		on_unbind = function() unbind_cnt = unbind_cnt + 1 end,
	}
	-- Dead player
	pm.dead = true
	pk:onTapGridItem(pk.items[2], 2) -- 1st tap preview
	pk:onTapGridItem(pk.items[2], 2) -- 2nd tap bind -> MUST reject!
	assert_eq(bind_cnt, 0, "R1-M2: dead player rejects 2nd-tap bind")
	assert_eq(pk:commitBind(pk.items[2]), false, "R1-M2: dead player rejects commitBind")
	assert_eq(pk:commitUnbind(), false, "R1-M2: dead player rejects commitUnbind")
	assert_eq(unbind_cnt, 0, "R1-M2: dead player never invokes on_unbind")

	-- Replaced game.player
	pm.dead = false
	local pm2 = makeActor(7)
	local pk2 = MobileHotkeyPicker.new{
		player = pm,
		slot = 1,
		items = items_m,
		has_cur = true,
		cur_name = "Flame",
		cur_kind = "talent",
		cur_id = "T_FLAME",
		on_bind = function() bind_cnt = bind_cnt + 1 end,
		on_unbind = function() unbind_cnt = unbind_cnt + 1 end,
	}
	game.player = pm2
	pk2:onTapGridItem(pk2.items[2], 2)
	pk2:onTapGridItem(pk2.items[2], 2)
	assert_eq(bind_cnt, 0, "R1-M2: replaced player rejects 2nd-tap bind")
	assert_eq(pk2:commitUnbind(), false, "R1-M2: replaced player rejects commitUnbind")
	assert_eq(unbind_cnt, 0, "R1-M2: replaced player never invokes on_unbind")
end

-- 6c. R1-M3: Deferred Actor:checkSetTalentAuto confirmation refreshes UseTalents header on focus recovery
do
	resetGame(1371, 617, 1.71, false)
	local ad = makeActor(7)
	local pending_yesno_cb = nil
	local deferred_yesno_dlg = nil
	ad.checkSetTalentAuto = function(self, tid, en, mode)
		if en and mode and mode >= 2 then
			-- Realistic ToME4 deferred warning dialog for modes 2-5
			deferred_yesno_dlg = Dialog.new("Auto-use warning", 300, 140)
			pending_yesno_cb = function(accepted)
				if accepted then self._auto_map[tid] = mode end
				game:unregisterDialog(deferred_yesno_dlg)
			end
			game:registerDialog(deferred_yesno_dlg)
		else
			self._auto_map[tid] = en and mode or nil
		end
	end
	game.player = ad
	local utd = UseTalents.new(ad)
	game:registerDialog(utd)
	utd:select(utd:findItemByTalentId("T_FLAME"))
	check(tostring(utd.c_mobile_hdr.text):find("Off", 1, true) ~= nil, "R1-M3: header initially shows Off")

	-- Case 1: User cancels deferred warning -> header stays Off
	utd:mobileAutoSelected()
	local cfg1 = registered_dialogs[#registered_dialogs]
	cfg1.c_list.sel = 4 -- mode 3 ("When enemies visible")
	cfg1.key:triggerVirtual("ACCEPT")
	check(pending_yesno_cb ~= nil, "R1-M3: deferred warning opened for mode 3")
	assert_eq(ad._auto_map.T_FLAME, nil, "R1-M3: mode 3 not yet applied before yesno decision")
	pending_yesno_cb(false)
	assert_eq(ad._auto_map.T_FLAME, nil, "R1-M3: cancel leaves auto mode nil")
	check(tostring(utd.c_mobile_hdr.text):find("Auto: #GREY#Off", 1, true) ~= nil, "R1-M3: header stays Off on cancel")

	-- Case 2: User accepts deferred warning -> on_recover_focus updates header immediately!
	pending_yesno_cb = nil
	utd:mobileAutoSelected()
	local cfg2 = registered_dialogs[#registered_dialogs]
	cfg2.c_list.sel = 4 -- mode 3
	cfg2.key:triggerVirtual("ACCEPT")
	pending_yesno_cb(true)
	assert_eq(ad._auto_map.T_FLAME, 3, "R1-M3: accept sets auto mode 3")
	check(tostring(utd.c_mobile_hdr.text):find("enemies visible", 1, true) ~= nil
		or tostring(utd.c_mobile_hdr.text):find("Foe", 1, true) ~= nil,
		"R1-M3: on_recover_focus immediately refreshes UseTalents header to mode 3")
end

-- 6d. R2-M1, R2-M2, R2-M3, R2-N2, R2-N3: Full {res} x {fs=100,140,170} x {en_US,zh_hans} Matrix
--     + real toScreen() + real Mouse:receiveMouse on Unbind center + missing-name anti-spoiler
local FONT_SCALES = { 100, 140, 170 }
for _, fs_pct in ipairs(FONT_SCALES) do
	setFontScale(fs_pct)
	for _, res in ipairs(RESOLUTIONS) do
		for _, zh in ipairs({ false, true }) do
			local tag = ("%s_fs%d_%s"):format(res.name, fs_pct, zh and "zh" or "en")
			is_mobile_flag = true
			resetGame(res.w, res.h, res.dp, zh)
			mock_hotbar_info = { per_view = 16, is_expanded = true, cols = 8, rows = 2 }

			-- UseTalents full layout + 0 overlap + 0 header clipping + real toScreen()
			local a = makeActor(10)
			a._auto_map.T_FLAME = 4 -- longest mode ("When enemies visible & adjacent")
			a._confirm_map.T_FLAME = true
			a.hotkey[17] = { "talent", "T_FLAME" }
			game.player = a
			local utm = UseTalents.new(a)
			utm:select(utm:findItemByTalentId("T_FLAME"))

			-- Real Dialog:toScreen() smoke check
			local ok_ts, err_ts = pcall(utm.toScreen, utm, 0, 0, 1)
			check(ok_ts, tag .. ": UseTalents:toScreen() succeeds (" .. tostring(err_ts) .. ")")

			-- Pairwise disjoint across ALL widgets in utm.uis (R2-M3: 2-row bottom bar at 320x240 @ fs=140/170!)
			local ut_rects = {}
			for _, u in ipairs(utm.uis) do
				local x, y, w, h = u.x - (utm.ix or 0), u.y - (utm.iy or 0), u.ui.w or 0, u.ui.h or 0
				assert_ge(x, 0, tag .. ": ut widget lx >= 0")
				assert_ge(y, 0, tag .. ": ut widget ly >= 0")
				assert_le(x + w, utm.iw, tag .. ": ut widget right <= iw")
				assert_le(y + h, utm.ih, tag .. ": ut widget bottom <= ih")
				ut_rects[#ut_rects + 1] = { x = x, y = y, w = w, h = h }
			end
			for i = 1, #ut_rects do
				for j = i + 1, #ut_rects do
					local r1, r2 = ut_rects[i], ut_rects[j]
					check(not rectsOverlap(r1.x, r1.y, r1.w, r1.h, r2.x, r2.y, r2.w, r2.h),
						tag .. (": ut widgets %d & %d disjoint"):format(i, j))
				end
			end

			-- R2-M2: c_mobile_hdr fits Auto/Confirm status with 0 vertical clipping & c_desc >= 60px
			if not (res.w == 320 and res.h == 240) then
				check(utm.c_mobile_hdr ~= nil, tag .. ": c_mobile_hdr present")
				assert_ge(utm.c_desc.h, 60, tag .. ": c_desc height >= 60")
				assert_le(utm.c_mobile_hdr.max_display or 0, utm.c_mobile_hdr.h or 0,
					tag .. (": c_mobile_hdr no clipping (%d <= %d)"):format(utm.c_mobile_hdr.max_display or 0, utm.c_mobile_hdr.h or 0))
				local htxt = tostring(utm.c_mobile_hdr.text)
				check(htxt:find(zh and "自动" or "Auto:", 1, true) ~= nil, tag .. ": header shows Auto status")
				check(htxt:find(zh and "确认" or "Conf", 1, true) ~= nil, tag .. ": header shows Confirm status")
			end

			-- R2-M1: mobileBindSelected() 0 overflow & 0 overlap (switches to 6x2 at 320x240 @ fs=140/170!)
			utm:mobileBindSelected()
			local bd = utm._mobile_bind_dialog
			check(bd ~= nil and #bd._slot_buttons == 12, tag .. ": bind popup has 12 slots")
			local bd_rects = {}
			for _, u in ipairs(bd.uis) do
				local x, y, w, h = u.x - (bd.ix or 0), u.y - (bd.iy or 0), u.ui.w or 0, u.ui.h or 0
				assert_ge(x, 0, tag .. ": bind widget lx >= 0")
				assert_ge(y, 0, tag .. ": bind widget ly >= 0")
				assert_le(x + w, bd.iw, tag .. ": bind widget right <= iw")
				assert_le(y + h, bd.ih, tag .. ": bind widget bottom <= ih")
				bd_rects[#bd_rects + 1] = { x = x, y = y, w = w, h = h }
			end
			for i = 1, #bd_rects do
				for j = i + 1, #bd_rects do
					local r1, r2 = bd_rects[i], bd_rects[j]
					check(not rectsOverlap(r1.x, r1.y, r1.w, r1.h, r2.x, r2.y, r2.w, r2.h),
						tag .. (": bind widgets %d & %d disjoint"):format(i, j))
				end
			end
			if res.w == 320 and res.h == 240 and fs_pct >= 140 then
				assert_eq(bd._cols, 6, tag .. ": 320x240 @ fs=" .. fs_pct .. " switches bind grid to 6x2")
				assert_eq(bd._rows, 2, tag .. ": 320x240 @ fs=" .. fs_pct .. " uses 2 slot rows")
				-- Click Unbind button center via REAL Mouse:receiveMouse!
				local ue = bd.ui_by_ui[bd._unbind_button]
				local cx = math.floor(ue.x + bd._unbind_button.w * 0.5)
				local cy = math.floor(ue.y + bd._unbind_button.h * 0.5)
				bd.mouse:receiveMouse("left", cx, cy, true, nil, { button = "left" })
				assert_eq(a.hotkey[17], nil, tag .. ": real Mouse:receiveMouse on Unbind center clears hotkey")
			else
				game:unregisterDialog(bd)
			end

			-- MobileHotkeyPicker across {res} x {fs} x {en_US, zh_hans} + real toScreen() + R2-N2
			local items_fs = makePickerFixture(a)
			-- Add an unidentified item with missing name to verify safeItemDisplayName anti-spoiler
			items_fs[#items_fs + 1] = {
				id = "secret wand of recall", name = nil, kind = "inventory",
				category = "item", is_item = true, bound_slot = 25,
			}
			local pkf = MobileHotkeyPicker.new{
				player = a,
				slot = 17,
				title = zh and "技能槽 17" or "Hotkey Slot 17",
				items = items_fs,
				has_cur = true,
				cur_name = "Flame",
				cur_kind = "talent",
				cur_id = "T_FLAME",
			}
			assert_eq(pkf.title, zh and "视图 2-1 [17]" or "View 2-1 [17]", tag .. ": picker expanded title localized")
			local ok_pts, err_pts = pcall(pkf.toScreen, pkf, 0, 0, 1)
			check(ok_pts, tag .. ": MobileHotkeyPicker:toScreen() succeeds (" .. tostring(err_pts) .. ")")

			local pk_rects = {}
			for _, u in ipairs(pkf.uis) do
				local x, y, w, h = u.x - (pkf.ix or 0), u.y - (pkf.iy or 0), u.ui.w or 0, u.ui.h or 0
				assert_ge(x, 0, tag .. ": picker widget lx >= 0")
				assert_ge(y, 0, tag .. ": picker widget ly >= 0")
				assert_le(x + w, pkf.iw, tag .. ": picker widget right <= iw")
				assert_le(y + h, pkf.ih, tag .. ": picker widget bottom <= ih")
				pk_rects[#pk_rects + 1] = { x = x, y = y, w = w, h = h }
			end
			for i = 1, #pk_rects do
				for j = i + 1, #pk_rects do
					local r1, r2 = pk_rects[i], pk_rects[j]
					check(not rectsOverlap(r1.x, r1.y, r1.w, r1.h, r2.x, r2.y, r2.w, r2.h),
						tag .. (": picker widgets %d & %d disjoint"):format(i, j))
				end
			end
			if res.w == 320 and res.h == 240 and fs_pct == 170 then
				assert_eq(pkf.filter_btns, nil, tag .. ": R2-N2 omits filter bar at 320x240 @ fs=170%")
				assert_ge(pkf.c_grid.h, 72, tag .. ": R2-N2 preserves c_grid.h >= 72 at 320x240 @ fs=170%")
			end

			-- Missing-name inventory item must NEVER leak force_id 'secret wand of recall'
			pkf:selectIndex(4)
			local inspect_txt = pkf.c_desc and tostring(pkf.c_desc.text) or tostring(pkf.c_narrow_hdr and pkf.c_narrow_hdr.text or "")
			check(inspect_txt:find("secret wand of recall", 1, true) == nil, tag .. ": missing-name item NEVER leaks item.id")
			check(inspect_txt:find(zh and "未鉴定物品" or "Unidentified item", 1, true) ~= nil, tag .. ": missing-name item uses safe fallback")
		end
	end
end
setFontScale(100)

-- =========================================================================
-- SECTION 7: Round-2 Review Fixes (R1-M1/R2-N1, R1-M2, R1-N1, R1-N2)
-- =========================================================================
print("--- Section 7: Party Removal, Cleared Player, Deferred YesNo Guard, Unid Obj & Forced c_desc ---")

-- 7a. R1-M1 / R2-N1 / R3-M1: Production Party:hasMember() membership tables, removal & cleared player
do
	is_mobile_flag = true
	setFontScale(100)
	resetGame(1371, 617, 1.71, false)
	local leader = makeActor(7)
	local ally = makeActor(7)
	ally.name = "Golem"
	ally.hotkey[2] = { "talent", "T_FLAME" }
	ally.auto_shoot_talent = "T_FLAME"
	ally.auto_shoot_midclick_talent = "T_FLAME"
	-- Production Party:hasMember(a) returns self.members[a] (a truthy definition table, NOT boolean true!)
	local members = {
		[leader] = { control = "full" },
		[ally] = { control = "full" },
	}
	game.player = leader
	game.party = {
		members = members,
		hasMember = function(self, a) return self.members[a] end,
	}

	local ut_ally = UseTalents.new(ally)
	assert_eq(ut_ally._actor_was_in_party, true, "R3-M1: captureActorContext recognizes truthy Party:hasMember table")
	local a_item = ut_ally:findItemByTalentId("T_FLAME")
	ut_ally:select(a_item)
	local hook_hits = 0
	ut_ally.triggerHook = function(_, data)
		if data[1] == "UseTalents:generate" then
			data.menu[#data.menu + 1] = { name = "Ally Mod", what = "ally-mod" }
		elseif data[1] == "UseTalents:use" then
			hook_hits = hook_hits + 1
		end
	end

	-- Live non-player party member (with membership table) PASSES liveness and mutates cleanly
	check(ut_ally:_isActorLiveForMutation(), "R3-M1: live party member with definition table passes isActorLiveForMutation")
	ut_ally:defineHotkey(7)
	assert_eq(ally.hotkey[7] and ally.hotkey[7][2], "T_FLAME", "R3-M1: live party member binds hotkey cleanly")
	ally.hotkey[7] = nil
	ally.hotkey[2] = { "talent", "T_FLAME" }
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({
		actor = ally, tid = "T_FLAME", orig_game_player = leader, was_player = false, was_in_party = true,
	}, { what = "set-confirm" }), true, "R3-M1: live party member toggles confirm cleanly")
	assert_eq(ally._confirm_map.T_FLAME, true, "R3-M1: live party member confirm applied")
	ally._confirm_map.T_FLAME = nil
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({
		actor = ally, tid = "T_FLAME", orig_game_player = leader, was_player = false, was_in_party = true,
	}, { what = "auto-en-1", mode = 1 }), true, "R3-M1: live party member sets auto mode cleanly")
	assert_eq(ally._auto_map.T_FLAME, 1, "R3-M1: live party member auto mode applied")
	ally._auto_map.T_FLAME = nil

	-- Open bind & config dialogs while ally is still in party
	ut_ally:mobileBindSelected()
	local bd_ally = ut_ally._mobile_bind_dialog
	check(bd_ally ~= nil, "R1-M1: live party member opens bind dialog")
	registered_dialogs = { ut_ally }
	ut_ally:mobileAutoSelected()
	local cfg_ally = registered_dialogs[#registered_dialogs]
	check(cfg_ally ~= nil, "R1-M1: live party member opens Auto/Confirm menu")

	-- Remove ally from party while game.player (leader) stays unchanged!
	ally.changed = false
	members[ally] = nil

	bd_ally._slot_buttons[5].fct()
	assert_eq(ally.hotkey[5], nil, "R1-M1: removed party member rejects slot bind")
	bd_ally._unbind_button.fct()
	assert_eq(ally.hotkey[2] and ally.hotkey[2][2], "T_FLAME", "R1-M1: removed party member rejects unbind")
	assert_eq(ally.auto_shoot_talent, "T_FLAME", "R1-M1: removed party member preserves legacy auto_shoot_talent")
	assert_eq(ally.auto_shoot_midclick_talent, "T_FLAME", "R1-M1: removed party member preserves legacy midclick")
	ut_ally:defineHotkey(6)
	assert_eq(ally.hotkey[6], nil, "R1-M1: removed party member rejects defineHotkey")
	cfg_ally.c_list.sel = 1
	cfg_ally.key:triggerVirtual("ACCEPT")
	assert_eq(ally._confirm_map.T_FLAME, nil, "R1-M1: removed party member rejects confirm toggle")
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({ actor = ally, tid = "T_FLAME", hook_host = ut_ally, orig_game_player = leader, was_player = false, was_in_party = true }, { what = "auto-en-1", mode = 1 }), false, "R1-M1: removed party member rejects auto toggle")
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({ actor = ally, tid = "T_FLAME", hook_host = ut_ally, orig_game_player = leader, was_player = false, was_in_party = true }, { what = "clear-legacy-mouse" }), false, "R1-M1: removed party member rejects legacy cleanup")
	assert_eq(MobileTalentConfig.applyTalentConfigChoice({ actor = ally, tid = "T_FLAME", hook_host = ut_ally, orig_game_player = leader, was_player = false, was_in_party = true }, { what = "ally-mod" }), false, "R1-M1: removed party member rejects addon hook dispatch")
	assert_eq(hook_hits, 0, "R1-M1: removed party member never runs UseTalents:use hook")
	assert_eq(ally.changed, false, "R1-M1: removed party member changed stays false")

	-- Removing current player from game.party blocks MobileHotkeyPicker Bind, 2nd-tap, and Unbind!
	local pk_p_binds, pk_p_unbinds = 0, 0
	local pk_party = MobileHotkeyPicker.new{
		player = leader,
		slot = 1,
		items = makePickerFixture(leader),
		has_cur = true,
		cur_name = "Flame",
		cur_kind = "talent",
		cur_id = "T_FLAME",
		on_bind = function() pk_p_binds = pk_p_binds + 1 end,
		on_unbind = function() pk_p_unbinds = pk_p_unbinds + 1 end,
	}
	assert_eq(pk_party._player_was_in_party, true, "R3-M1: MobileHotkeyPicker captures was_in_party=true for membership table")
	members[leader] = nil
	pk_party:onTapGridItem(pk_party.items[2], 2)
	pk_party:onTapGridItem(pk_party.items[2], 2) -- 2nd tap bind -> blocked!
	assert_eq(pk_party:commitBind(pk_party.items[2]), false, "R3-M1: player removed from party blocks MobileHotkeyPicker Bind")
	assert_eq(pk_party:commitUnbind(), false, "R3-M1: player removed from party blocks MobileHotkeyPicker Unbind")
	assert_eq(pk_p_binds, 0, "R3-M1: player removed from party never calls on_bind")
	assert_eq(pk_p_unbinds, 0, "R3-M1: player removed from party never calls on_unbind")

	-- Throwing Party:hasMember() fails closed cleanly
	members[leader] = { control = "full" }
	game.party = {
		hasMember = function() error("party corrupted") end,
	}
	assert_eq(MobileTalentConfig.isActorLiveForMutation(leader, { orig_game_player = leader, was_player = true, was_in_party = true }), false,
		"R3-M1: throwing Party:hasMember fails closed in MobileTalentConfig")
	assert_eq(pk_party:commitBind(pk_party.items[2]), false,
		"R3-M1: throwing Party:hasMember fails closed in MobileHotkeyPicker")

	-- R4-M1: Throwing Party:hasMember() DURING INITIAL CAPTURE fails closed even if it later stops throwing!
	for _, recovers_later in ipairs({ false, true }) do
		local rtag = recovers_later and "recovers_later" or "still_throws"
		local p_err = makeActor(7)
		p_err.hotkey[1] = { "talent", "T_FLAME" }
		p_err.auto_shoot_talent = "T_FLAME"
		p_err.auto_shoot_midclick_talent = "T_FLAME"
		p_err.set_auto_calls = 0
		p_err.setTalentAuto = function(self, tid, en, opt)
			self.set_auto_calls = self.set_auto_calls + 1
			self._auto_map[tid] = en and opt or nil
		end
		local err_yesno_cb = nil
		local saved_yesno_long = Dialog.yesnoLongPopup
		Dialog.yesnoLongPopup = function(_, title, text, w, fct)
			err_yesno_cb = fct
			return { title = title, text = text }
		end
		p_err.checkSetTalentAuto = function(self, tid, v, opt)
			if v then
				Dialog:yesnoLongPopup("Automatic use", "Are you sure?", 500, function(ret)
					if ret then self:setTalentAuto(tid, true, opt) end
				end)
			else
				self:setTalentAuto(tid, false)
			end
		end

		game.player = p_err
		game.party = {
			hasMember = function() error("initial capture boom") end,
		}
		local ut_err = UseTalents.new(p_err)
		local err_hook_hits = 0
		ut_err.triggerHook = function(_, data)
			if data[1] == "UseTalents:use" then err_hook_hits = err_hook_hits + 1 end
		end
		ut_err:select(ut_err:findItemByTalentId("T_FLAME"))
		assert_eq(ut_err._party_capture_failed, true, "R4-M1 [" .. rtag .. "]: UseTalents records party_capture_failed")

		local pk_err_binds, pk_err_unbinds = 0, 0
		local pk_err = MobileHotkeyPicker.new{
			player = p_err,
			slot = 1,
			items = makePickerFixture(p_err),
			has_cur = true,
			cur_name = "Flame",
			cur_kind = "talent",
			cur_id = "T_FLAME",
			on_bind = function() pk_err_binds = pk_err_binds + 1 end,
			on_unbind = function() pk_err_unbinds = pk_err_unbinds + 1 end,
		}
		assert_eq(pk_err._party_capture_failed, true, "R4-M1 [" .. rtag .. "]: MobileHotkeyPicker records party_capture_failed")

		local err_ctx = MobileTalentConfig.captureActorContext(p_err, {
			actor = p_err, tid = "T_FLAME", hook_host = ut_err,
		})
		assert_eq(err_ctx.party_capture_failed, true, "R4-M1 [" .. rtag .. "]: captureActorContext records party_capture_failed")

		if recovers_later then
			game.party = {
				members = { [p_err] = { control = "full" } },
				hasMember = function(self, a) return self.members[a] end,
			}
		end

		p_err.changed = false
		-- UseTalents: bind, unbind, confirm, auto, legacy cleanup, addon hook, deferred yesno all fail closed!
		ut_err:defineHotkey(5)
		assert_eq(p_err.hotkey[5], nil, "R4-M1 [" .. rtag .. "]: UseTalents defineHotkey blocked")
		ut_err:mobileBindSelected()
		assert_eq(ut_err._mobile_bind_dialog, nil, "R4-M1 [" .. rtag .. "]: UseTalents mobileBindSelected blocked")
		assert_eq(MobileTalentConfig.openTalentConfigMenu(err_ctx), nil, "R4-M1 [" .. rtag .. "]: openTalentConfigMenu blocked")
		assert_eq(MobileTalentConfig.applyTalentConfigChoice(err_ctx, { what = "set-confirm" }), false, "R4-M1 [" .. rtag .. "]: confirm blocked")
		assert_eq(MobileTalentConfig.applyTalentConfigChoice(err_ctx, { what = "auto-en-3", mode = 3 }), false, "R4-M1 [" .. rtag .. "]: deferred auto blocked")
		assert_eq(err_yesno_cb, nil, "R4-M1 [" .. rtag .. "]: deferred yesno popup not even opened")
		assert_eq(MobileTalentConfig.applyTalentConfigChoice(err_ctx, { what = "clear-legacy-mouse" }), false, "R4-M1 [" .. rtag .. "]: legacy cleanup blocked")
		assert_eq(MobileTalentConfig.applyTalentConfigChoice(err_ctx, { what = "ally-mod" }), false, "R4-M1 [" .. rtag .. "]: addon hook blocked")
		assert_eq(p_err._confirm_map.T_FLAME, nil, "R4-M1 [" .. rtag .. "]: confirm untouched")
		assert_eq(p_err.set_auto_calls, 0, "R4-M1 [" .. rtag .. "]: setTalentAuto never called")
		assert_eq(p_err.auto_shoot_talent, "T_FLAME", "R4-M1 [" .. rtag .. "]: legacy auto_shoot_talent preserved")
		assert_eq(p_err.auto_shoot_midclick_talent, "T_FLAME", "R4-M1 [" .. rtag .. "]: legacy midclick preserved")
		assert_eq(err_hook_hits, 0, "R4-M1 [" .. rtag .. "]: addon hook never invoked")
		assert_eq(p_err.changed, false, "R4-M1 [" .. rtag .. "]: actor.changed stays false")

		-- MobileHotkeyPicker: Bind button, 2nd-tap bind, Unbind button, and openTalentConfig all fail closed!
		pk_err:onTapGridItem(pk_err.items[2], 2)
		pk_err:onTapGridItem(pk_err.items[2], 2)
		assert_eq(pk_err:commitBind(pk_err.items[2]), false, "R4-M1 [" .. rtag .. "]: MobileHotkeyPicker Bind blocked")
		assert_eq(pk_err:commitUnbind(), false, "R4-M1 [" .. rtag .. "]: MobileHotkeyPicker Unbind blocked")
		assert_eq(pk_err:openTalentConfig(), false, "R4-M1 [" .. rtag .. "]: MobileHotkeyPicker openTalentConfig blocked")
		assert_eq(pk_err_binds, 0, "R4-M1 [" .. rtag .. "]: MobileHotkeyPicker on_bind never called")
		assert_eq(pk_err_unbinds, 0, "R4-M1 [" .. rtag .. "]: MobileHotkeyPicker on_unbind never called")

		Dialog.yesnoLongPopup = saved_yesno_long
	end

	-- Also verify: even when was_in_party == false (non-member player during init), a LIVE throwing hasMember STILL fails closed!
	local p_live_err = makeActor(7)
	game.player = p_live_err
	game.party = {
		members = {},
		hasMember = function(self, a) return self.members[a] end,
	}
	local pk_le = MobileHotkeyPicker.new{
		player = p_live_err,
		slot = 1,
		items = makePickerFixture(p_live_err),
		has_cur = true,
		cur_name = "Flame",
		cur_kind = "talent",
		cur_id = "T_FLAME",
	}
	assert_eq(pk_le._player_was_in_party, false, "R4-M1: non-member player captures was_in_party=false")
	assert_eq(pk_le._party_capture_failed, false, "R4-M1: clean capture has party_capture_failed=false")
	game.party = { hasMember = function() error("runtime throw") end }
	assert_eq(pk_le:commitBind(pk_le.items[2]), false, "R4-M1: runtime throwing hasMember fails closed even when was_in_party=false")
	assert_eq(pk_le:commitUnbind(), false, "R4-M1: runtime throwing hasMember blocks Unbind even when was_in_party=false")
	assert_eq(MobileTalentConfig.isActorLiveForMutation(p_live_err, { orig_game_player = p_live_err, was_player = true, was_in_party = false }), false,
		"R4-M1: runtime throwing hasMember fails closed in MobileTalentConfig even when was_in_party=false")

	-- Cleared game.player = nil fails closed in BOTH UseTalents/MobileTalentConfig AND MobileHotkeyPicker
	local p_clr = makeActor(7)
	p_clr.hotkey[1] = { "talent", "T_FLAME" }
	game.player = p_clr
	game.party = nil
	local ut_clr = UseTalents.new(p_clr)
	ut_clr:select(ut_clr:findItemByTalentId("T_FLAME"))
	ut_clr:mobileBindSelected()
	local bd_clr = ut_clr._mobile_bind_dialog
	registered_dialogs = { ut_clr }
	ut_clr:mobileAutoSelected()
	local cfg_clr = registered_dialogs[#registered_dialogs]

	local bind_clr, unbind_clr = 0, 0
	local pk_clr = MobileHotkeyPicker.new{
		player = p_clr,
		slot = 1,
		items = makePickerFixture(p_clr),
		has_cur = true,
		cur_name = "Flame",
		cur_kind = "talent",
		cur_id = "T_FLAME",
		on_bind = function() bind_clr = bind_clr + 1 end,
		on_unbind = function() unbind_clr = unbind_clr + 1 end,
	}

	p_clr.changed = false
	game.player = nil -- cleared!
	bd_clr._slot_buttons[3].fct()
	assert_eq(p_clr.hotkey[3], nil, "R1-M1: cleared game.player=nil rejects UseTalents bind")
	bd_clr._unbind_button.fct()
	assert_eq(p_clr.hotkey[1] and p_clr.hotkey[1][2], "T_FLAME", "R1-M1: cleared game.player=nil rejects UseTalents unbind")
	cfg_clr.c_list.sel = 1
	cfg_clr.key:triggerVirtual("ACCEPT")
	assert_eq(p_clr._confirm_map.T_FLAME, nil, "R1-M1: cleared game.player=nil rejects confirm toggle")
	assert_eq(p_clr.changed, false, "R1-M1: cleared game.player=nil leaves changed=false")

	assert_eq(pk_clr:commitBind(pk_clr.items[2]), false, "R1-M1: cleared game.player=nil rejects MobileHotkeyPicker bind")
	assert_eq(pk_clr:commitUnbind(), false, "R1-M1: cleared game.player=nil rejects MobileHotkeyPicker unbind")
	assert_eq(pk_clr:openTalentConfig(), false, "R1-M1: cleared game.player=nil rejects MobileHotkeyPicker openTalentConfig")
	assert_eq(bind_clr, 0, "R1-M1: cleared game.player=nil never calls on_bind")
	assert_eq(unbind_clr, 0, "R1-M1: cleared game.player=nil never calls on_unbind")
end

-- 7b. R1-M2: Deferred Actor:checkSetTalentAuto -> real Dialog:yesnoLongPopup boundary revalidation
do
	resetGame(1371, 617, 1.71, false)
	local captured_yesno_cb = nil
	local orig_yesno_long = Dialog.yesnoLongPopup
	Dialog.yesnoLongPopup = function(_, title, text, w, fct)
		captured_yesno_cb = fct
		return { title = title, text = text }
	end

	local function makeRealisticAutoActor()
		local a = makeActor(7)
		a.set_auto_calls = 0
		a.setTalentAuto = function(self, tid, en, opt)
			self.set_auto_calls = self.set_auto_calls + 1
			self._auto_map[tid] = en and opt or nil
		end
		-- Mirrors Actor.lua:7112-7137 checkSetTalentAuto -> Dialog:yesnoLongPopup
		a.checkSetTalentAuto = function(self, tid, v, opt)
			if v then
				Dialog:yesnoLongPopup("Automatic use", "Are you sure?", 500, function(ret)
					if ret then self:setTalentAuto(tid, true, opt) end
				end)
			else
				self:setTalentAuto(tid, false)
			end
		end
		return a
	end

	-- Case 1: Actor dies AFTER warning popup opens, BEFORE user clicks Yes -> 0 mutations!
	local a_dead = makeRealisticAutoActor()
	game.player = a_dead
	game.party = nil
	captured_yesno_cb = nil
	local on_chg_dead = 0
	local ctx_dead = MobileTalentConfig.captureActorContext(a_dead, {
		actor = a_dead, tid = "T_FLAME",
		on_changed = function() on_chg_dead = on_chg_dead + 1 end,
	})
	MobileTalentConfig.applyTalentConfigChoice(ctx_dead, { what = "auto-en-3", mode = 3 })
	check(captured_yesno_cb ~= nil, "R1-M2: Dialog:yesnoLongPopup captured for deferred auto-use")
	a_dead.changed = false
	a_dead.dead = true
	captured_yesno_cb(true) -- User clicks Yes AFTER death
	assert_eq(a_dead.set_auto_calls, 0, "R1-M2: dead actor before Yes -> 0 setTalentAuto calls")
	assert_eq(a_dead._auto_map.T_FLAME, nil, "R1-M2: dead actor before Yes -> auto mode untouched")
	assert_eq(a_dead.changed, false, "R1-M2: dead actor before Yes -> changed stays false")
	assert_eq(on_chg_dead, 0, "R1-M2: dead actor before Yes -> on_changed not called")

	-- Case 2: game.player replaced OR cleared AFTER warning popup opens, BEFORE Yes -> 0 mutations!
	for _, next_gp in ipairs({ makeActor(7), false }) do
		local a_rep = makeRealisticAutoActor()
		game.player = a_rep
		captured_yesno_cb = nil
		local ctx_rep = MobileTalentConfig.captureActorContext(a_rep, { actor = a_rep, tid = "T_FLAME" })
		MobileTalentConfig.applyTalentConfigChoice(ctx_rep, { what = "auto-en-4", mode = 4 })
		a_rep.changed = false
		game.player = next_gp or nil
		captured_yesno_cb(true)
		assert_eq(a_rep.set_auto_calls, 0, "R1-M2: player replaced/cleared before Yes -> 0 setTalentAuto calls")
		assert_eq(a_rep._auto_map.T_FLAME, nil, "R1-M2: player replaced/cleared before Yes -> auto mode untouched")
		assert_eq(a_rep.changed, false, "R1-M2: player replaced/cleared before Yes -> changed stays false")
	end

	-- Case 3: Party member removed AFTER warning popup opens, BEFORE Yes -> 0 mutations!
	local p_lead = makeActor(7)
	local p_mem = makeRealisticAutoActor()
	local pm_map = {
		[p_lead] = { control = "full" },
		[p_mem] = { control = "full" },
	}
	game.player = p_lead
	game.party = { members = pm_map, hasMember = function(self, a) return self.members[a] end }
	captured_yesno_cb = nil
	local ctx_pm = MobileTalentConfig.captureActorContext(p_mem, { actor = p_mem, tid = "T_FLAME" })
	assert_eq(ctx_pm.was_in_party, true, "R3-M1: deferred auto captures was_in_party=true for membership table")
	MobileTalentConfig.applyTalentConfigChoice(ctx_pm, { what = "auto-en-5", mode = 5 })
	p_mem.changed = false
	pm_map[p_mem] = nil
	captured_yesno_cb(true)
	assert_eq(p_mem.set_auto_calls, 0, "R1-M2: removed party member before Yes -> 0 setTalentAuto calls")
	assert_eq(p_mem._auto_map.T_FLAME, nil, "R1-M2: removed party member before Yes -> auto mode untouched")
	assert_eq(p_mem.changed, false, "R1-M2: removed party member before Yes -> changed stays false")

	-- Case 4: Live actor clicking Yes commits cleanly & invokes on_changed!
	local a_ok = makeRealisticAutoActor()
	game.player = a_ok
	game.party = nil
	captured_yesno_cb = nil
	local on_chg_ok = 0
	local ctx_ok = MobileTalentConfig.captureActorContext(a_ok, {
		actor = a_ok, tid = "T_FLAME",
		on_changed = function() on_chg_ok = on_chg_ok + 1 end,
	})
	MobileTalentConfig.applyTalentConfigChoice(ctx_ok, { what = "auto-en-3", mode = 3 })
	a_ok.changed = false
	captured_yesno_cb(true)
	assert_eq(a_ok.set_auto_calls, 1, "R1-M2: live actor clicking Yes calls setTalentAuto once")
	assert_eq(a_ok._auto_map.T_FLAME, 3, "R1-M2: live actor clicking Yes sets mode 3")
	assert_eq(a_ok.changed, true, "R1-M2: live actor clicking Yes sets actor.changed = true")
	assert_eq(on_chg_ok, 1, "R1-M2: live actor clicking Yes invokes on_changed")

	Dialog.yesnoLongPopup = orig_yesno_long
	assert_eq(Dialog.yesnoLongPopup, orig_yesno_long, "R1-M2: Dialog.yesnoLongPopup restored cleanly")
end

-- 7c. R1-N1: Unidentified item.obj with 'SECRET' in item.name NEVER leaks in wide OR narrow picker
do
	local secret_cases = {
		{
			label = "isIdentified=false + getUnidentifiedName",
			obj = {
				isIdentified = function() return false end,
				getUnidentifiedName = function() return "~glowing &wand~" end,
			},
			expect_en = "glowing wand",
			expect_zh = "glowing wand",
		},
		{
			label = "isIdentified throws + no getUnidentifiedName",
			obj = {
				isIdentified = function() error("boom") end,
			},
			expect_en = "Unidentified item",
			expect_zh = "未鉴定物品",
		},
		{
			label = "isIdentified missing + no getUnidentifiedName",
			obj = {},
			expect_en = "Unidentified item",
			expect_zh = "未鉴定物品",
		},
	}

	for _, sc in ipairs(secret_cases) do
		for _, cfg in ipairs({
			{ w = 1371, h = 617, dp = 1.71, zh = false, mode = "wide_en" },
			{ w = 320,  h = 240, dp = 1.0,  zh = false, mode = "narrow_en" },
			{ w = 1371, h = 617, dp = 1.71, zh = true,  mode = "wide_zh" },
			{ w = 320,  h = 240, dp = 1.0,  zh = true,  mode = "narrow_zh" },
		}) do
			resetGame(cfg.w, cfg.h, cfg.dp, cfg.zh)
			local ap = makeActor(7)
			game.player = ap
			local pk_sec = MobileHotkeyPicker.new{
				player = ap,
				slot = 1,
				items = {
					{
						id = "SECRET_BIND_KEY",
						name = "SECRET Artifact of Spoiling",
						kind = "inventory",
						category = "item",
						is_item = true,
						obj = sc.obj,
					},
				},
			}
			local txt = pk_sec.c_desc and tostring(pk_sec.c_desc.text) or tostring(pk_sec.c_narrow_hdr and pk_sec.c_narrow_hdr.text or "")
			local expect = cfg.zh and sc.expect_zh or sc.expect_en
			check(txt:find("SECRET", 1, true) == nil, ("R1-N1 [%s / %s]: SECRET never appears"):format(sc.label, cfg.mode))
			check(txt:find(expect, 1, true) ~= nil, ("R1-N1 [%s / %s]: displays %q"):format(sc.label, cfg.mode, expect))
		end
	end
end

-- 7d. R1-N2: UseTalents:on_recover_focus() forces c_desc:createItem() regeneration on same item
do
	is_mobile_flag = true
	setFontScale(100)
	resetGame(1371, 617, 1.71, false)
	local af = makeActor(7)
	af.getTalentFullDescription = function(self, t)
		local am = self._auto_map[t.id]
		return _G.tstring{ "Desc for " .. t.name .. " [auto=" .. tostring(am or "off") .. "]" }
	end
	game.player = af
	local utf = UseTalents.new(af)
	local it_f = utf:findItemByTalentId("T_FLAME")
	utf:select(it_f)

	local create_item_calls = 0
	local orig_create = utf.c_desc.createItem
	utf.c_desc.createItem = function(self, item, text)
		create_item_calls = create_item_calls + 1
		return orig_create(self, item, text)
	end

	-- Simulate deferred checkSetTalentAuto mutating auto mode before UseTalents regains focus
	af._auto_map.T_FLAME = 3
	utf:on_recover_focus()
	assert_eq(create_item_calls, 1, "R1-N2: on_recover_focus() forces c_desc:createItem() even when cur_item unchanged")
	check(tostring(it_f.desc):find("[auto=3]", 1, true) ~= nil, "R1-N2: refreshed item.desc reflects new auto mode")
end

-- =========================================================================
-- SECTION 8: Batch 101c (P1 #12) Live Active Sustain, Remaining Cooldown &
--            Availability in MobileHotkeyPicker (Grid, Wide Detail, Narrow Header & Details Popup)
-- =========================================================================
print("--- Section 8: Batch 101c Live Status in MobileHotkeyPicker ---")
do
	local B101C_RESOLUTIONS = {
		{ name = "320x240",  w = 320,  h = 240, dp = 1.0, expect_wide = false },
		{ name = "640x360",  w = 640,  h = 360, dp = 1.0, expect_wide = true  },
		{ name = "800x440",  w = 800,  h = 440, dp = 1.0, expect_wide = true  },
		{ name = "1280x800", w = 1280, h = 800, dp = 1.0, expect_wide = true  },
	}
	local B101C_SCALES = { 50, 100, 200, 300 }

	local function makeLiveActor()
		local a = makeActor(7)
		a.talents_def.T_SUST_OFF = {
			id = "T_SUST_OFF", name = "Frost Armor", mode = "sustained",
			display_entity = { getDisplayString = function() return "" end, getMapObjects = function() end, toScreen = function() end },
		}
		a.talents_def.T_UNAVAIL = {
			id = "T_UNAVAIL", name = "Meteor Crash", mode = "activated", no_silence = true,
			display_entity = { getDisplayString = function() return "" end, getMapObjects = function() end, toScreen = function() end },
		}
		a.talents_def.T_STEALTH = {
			id = "T_STEALTH", name = "Stealth", mode = "sustained",
			on_pre_use = function()
				-- Mirrors cunning/stealth.lua:73 RNG consumption during preUseTalent
				local _ = math.random(1, 100)
				return true
			end,
			display_entity = { getDisplayString = function() return "" end, getMapObjects = function() end, toScreen = function() end },
		}
		a.talents_def.T_SNIPER = {
			id = "T_SNIPER", name = "Aim", mode = "activated",
			on_pre_use = function(self)
				self.on_preuse_checking_resources = true
				error("simulated resource callback throw")
			end,
			display_entity = { getDisplayString = function() return "" end, getMapObjects = function() end, toScreen = function() end },
		}
		a.talents_cd = { T_FLAME = 3.2, T_SHIELD = 0 }
		a.forbid_talents = {}
		a.silence = 1 -- unambiguously blocks T_UNAVAIL (no_silence = true)
		a.sustain_talents.T_SHIELD = { id = 99 } -- truthy sustain table (as in real ToME4)
		a.sustain_talents.T_SUST_OFF = nil
		a._auto_map.T_SHIELD = 1
		a._confirm_map.T_SHIELD = true
		a._pre_use_calls = 0
		a._on_pre_use_calls = 0
		a.isTalentActive = function(self, tid)
			return self.sustain_talents[tid]
		end
		a.isTalentCoolingDown = function(self, t)
			local id = type(t) == "table" and t.id or t
			local cd = self.talents_cd[id]
			if cd and cd > 0 then return cd end
			return false
		end
		-- Production-faithful Actor:preUseTalent trap: invokes on_pre_use (consumes RNG / mutates on_preuse_checking_resources)
		a.preUseTalent = function(self, t, silent, fake)
			self._pre_use_calls = self._pre_use_calls + 1
			if type(t) == "table" and type(t.on_pre_use) == "function" then
				self._on_pre_use_calls = self._on_pre_use_calls + 1
				return t.on_pre_use(self, t, silent, fake)
			end
			return true
		end
		return a
	end

	local function makeLiveItems(a, secret_calls, obj_hook_calls)
		return {
			{ id = "T_SHIELD", kind = "talent", name = "Arcane Shield", category = "sustained", is_sustained = true, bound_slot = 2, talent = a.talents_def.T_SHIELD },
			{ id = "T_SUST_OFF", kind = "talent", name = "Frost Armor", category = "sustained", is_sustained = true, talent = a.talents_def.T_SUST_OFF },
			{ id = "T_FLAME", kind = "talent", name = "Flame", category = "active", is_cur_slot = true, talent = a.talents_def.T_FLAME },
			{ id = "T_UNAVAIL", kind = "talent", name = "Meteor Crash", category = "active", talent = a.talents_def.T_UNAVAIL },
			{
				id = "ITEM_CD", kind = "inventory", category = "item", is_item = true, is_equipped = true,
				name = "Torque of Psychoportation",
				object = {
					isIdentified = function() return true end,
					power = 3,
					power_regen = 1,
					use_power = { name = "teleport", power = 10 },
					getObjectCooldown = function()
						if obj_hook_calls then obj_hook_calls.n = obj_hook_calls.n + 1 end
						return 7
					end,
				},
			},
			{
				id = "ITEM_SECRET", kind = "inventory", category = "item", is_item = true,
				name = "SECRET Staff",
				obj = {
					isIdentified = function() return false end,
					power = 1,
					power_regen = 1,
					use_power = { name = "SECRET", power = 10 },
					getObjectCooldown = function()
						secret_calls.n = secret_calls.n + 1
						return 9
					end,
				},
			},
			{ id = "T_STEALTH", kind = "talent", name = "Stealth", category = "sustained", is_sustained = true, talent = a.talents_def.T_STEALTH },
			{ id = "T_SNIPER", kind = "talent", name = "Aim", category = "active", talent = a.talents_def.T_SNIPER },
		}
	end

	for _, res in ipairs(B101C_RESOLUTIONS) do
		for _, fs in ipairs(B101C_SCALES) do
			for _, zh in ipairs({ false, true }) do
				local tag = ("B101c_Picker[%s fs=%d %s]"):format(res.name, fs, zh and "zh" or "en")
				is_mobile_flag = true
				setFontScale(fs)
				resetGame(res.w, res.h, res.dp, zh)
				local a = makeLiveActor()
				game.player = a
				local secret_calls = { n = 0 }
				local obj_hook_calls = { n = 0 }
				local items = makeLiveItems(a, secret_calls, obj_hook_calls)
				local pk = MobileHotkeyPicker.new{
					player = a,
					slot = 1,
					items = items,
					has_cur = true,
					cur_name = "Flame",
					cur_kind = "talent",
					cur_id = "T_FLAME",
				}
				game:registerDialog(pk)

				-- Render grid to verify live badge overlays ("ON"/"开", "4t"/"4回", "N/A"/"不可", "7t"/"7回")
				drawn_badge_texts = {}
				pk.c_grid:display(0, 0, 1, 0, 0)
				local badges_joined = table.concat(drawn_badge_texts, " | ")
				if zh then
					check(badges_joined:find("开", 1, true) ~= nil, tag .. ": grid renders active sustain badge '开'")
					check(badges_joined:find("4回", 1, true) ~= nil, tag .. ": grid renders rounded-up cooldown badge '4回'")
				else
					check(badges_joined:find("ON", 1, true) ~= nil, tag .. ": grid renders active sustain badge 'ON'")
					check(badges_joined:find("4t", 1, true) ~= nil, tag .. ": grid renders rounded-up cooldown badge '4t'")
				end

				-- Check each item's detail text (wide pane OR narrow Details popup!)
				local function readDetailFor(idx)
					pk:selectIndex(idx)
					if pk.c_desc then
						return tostring(pk.c_desc.text or "")
					else
						check(pk.b_details ~= nil, tag .. ": narrow layout exposes Details button")
						registered_dialogs = { pk }
						pk.b_details.fct()
						local pop = registered_dialogs[#registered_dialogs]
						check(pop ~= nil and pop ~= pk, tag .. ": Details button opens popup")
						local txt = pop and pop.uis and pop.uis[1] and pop.uis[1].ui and tostring(pop.uis[1].ui.text or "") or ""
						if pop and pop ~= pk then game:unregisterDialog(pop) end
						return txt
					end
				end

				-- 1. Active sustain (T_SHIELD): active status independent of mode, binding, auto & confirm!
				local shield_det = readDetailFor(1)
				if zh then
					check(shield_det:find("持续中（已开启）", 1, true) ~= nil, tag .. ": active sustain shows 持续中（已开启）")
					check(shield_det:find("持续技能", 1, true) ~= nil, tag .. ": mode 持续技能 preserved")
					check(shield_det:find("1-2", 1, true) ~= nil, tag .. ": binding 1-2 preserved")
					check(shield_det:find("冷却完毕即用", 1, true) ~= nil and shield_det:find("确认：", 1, true) ~= nil,
						tag .. ": auto & confirm preserved independently")
				else
					check(shield_det:find("Sustaining (Active)", 1, true) ~= nil, tag .. ": active sustain shows Sustaining (Active)")
					check(shield_det:find("Sustained", 1, true) ~= nil, tag .. ": mode Sustained preserved")
					check(shield_det:find("1-2", 1, true) ~= nil, tag .. ": binding 1-2 preserved")
					check(shield_det:find("Auto:", 1, true) ~= nil and shield_det:find("Confirm:", 1, true) ~= nil,
						tag .. ": auto & confirm preserved independently")
					assert_ascii_only(shield_det, tag .. ": active sustain detail strictly ASCII")
				end
				if pk.c_narrow_hdr then
					local nh = tostring(pk.c_narrow_hdr.text or "")
					check(nh:find(zh and "[持续中]" or "[Active]", 1, true) ~= nil, tag .. ": narrow header shows active sustain marker")
				end

				-- 2. Inactive sustain (T_SUST_OFF): distinctly shows Inactive / 未开启 (NOT Sustaining)
				local off_det = readDetailFor(2)
				if zh then
					check(off_det:find("未开启", 1, true) ~= nil and off_det:find("持续中", 1, true) == nil,
						tag .. ": inactive sustain shows 未开启 (distinct from 持续中)")
				else
					check(off_det:find("Inactive", 1, true) ~= nil and off_det:find("Sustaining", 1, true) == nil,
						tag .. ": inactive sustain shows Inactive (distinct from Sustaining)")
					assert_ascii_only(off_det, tag .. ": inactive sustain detail strictly ASCII")
				end

				-- 3. Cooling down active talent (T_FLAME, cd=3.2 -> 4 turns)
				local cd_det = readDetailFor(3)
				if zh then
					check(cd_det:find("冷却：4 回合", 1, true) ~= nil, tag .. ": cooldown shows 冷却：4 回合")
				else
					check(cd_det:find("Cooldown: 4 turns", 1, true) ~= nil, tag .. ": cooldown shows Cooldown: 4 turns")
					assert_ascii_only(cd_det, tag .. ": cooldown detail strictly ASCII")
				end
				if pk.c_narrow_hdr then
					local nh = tostring(pk.c_narrow_hdr.text or "")
					check(nh:find(zh and "[冷却4回合]" or "[CD:4t]", 1, true) ~= nil, tag .. ": narrow header shows cooldown")
				end

				-- 4. Unambiguously unavailable talent (T_UNAVAIL, no_silence=true & player.silence=1)
				local unav_det = readDetailFor(4)
				check(unav_det:find(zh and "不可用" or "Unavailable", 1, true) ~= nil,
					tag .. ": silenced no_silence talent shows Unavailable/不可用 via pure field read")

				-- 5. Identified item on cooldown (pure numeric power 3/10 regen 1 -> 7 turns, 0 hook calls)
				local item_det = readDetailFor(5)
				check(item_det:find(zh and "冷却：7 回合" or "Cooldown: 7 turns", 1, true) ~= nil,
					tag .. ": identified item shows 7-turn cooldown from pure power/regen fields")
				assert_eq(obj_hook_calls.n, 0, tag .. ": identified item never invokes getObjectCooldown hook")

				-- 6. Unidentified item NEVER probed for cooldown and NEVER leaks SECRET
				local sec_det = readDetailFor(6)
				check(sec_det:find("SECRET", 1, true) == nil, tag .. ": unidentified item never leaks SECRET")
				assert_eq(secret_calls.n, 0, tag .. ": unidentified item never calls getObjectCooldown")

				-- 7-8. R1-B1: Stealth (RNG on_pre_use) & Aim (throwing resource callback) NEVER trigger preUseTalent
				local _ = readDetailFor(7)
				local aim_det = readDetailFor(8)
				check(aim_det:find("Ready", 1, true) == nil and aim_det:find("就绪", 1, true) == nil,
					tag .. ": unknown availability never falsely reports Ready/就绪")
				check(aim_det:find(zh and "无冷却" or "Off cooldown", 1, true) ~= nil,
					tag .. ": active talent without cooldown reports Off cooldown / 无冷却")

				-- Strictly read-only: ZERO useTalent, ZERO preUseTalent, ZERO on_pre_use, ZERO RNG, nil on_preuse_checking_resources!
				assert_eq(#a._used, 0, tag .. ": live status queries never execute useTalent")
				assert_eq(a._pre_use_calls, 0, tag .. ": R1-B1 never calls preUseTalent")
				assert_eq(a._on_pre_use_calls, 0, tag .. ": R1-B1 never invokes on_pre_use")
				assert_eq(a.on_preuse_checking_resources, nil, tag .. ": R1-B1 leaves on_preuse_checking_resources nil")
			end
		end
	end

	-- Edge case: simultaneous active sustain + singular 1-turn cooldown + forbid_talents + removed/dead actor fail-closed
	setFontScale(100)
	resetGame(800, 440, 1.0, false)
	local a_edge = makeLiveActor()
	a_edge.talents_cd.T_SHIELD = 1
	a_edge.forbid_talents.T_SHIELD = true
	local party_members = { [a_edge] = { control = "full" } }
	game.player = a_edge
	game.party = {
		members = party_members,
		hasMember = function(self, act) return self.members[act] end,
	}
	local pk_edge = MobileHotkeyPicker.new{
		player = a_edge, slot = 1,
		items = {
			{ id = "T_SHIELD", kind = "talent", name = "Arcane Shield", category = "sustained", is_sustained = true, talent = a_edge.talents_def.T_SHIELD },
			{ id = "T_STEALTH", kind = "talent", name = "Stealth", category = "sustained", is_sustained = true, talent = a_edge.talents_def.T_STEALTH },
			{ id = "T_SNIPER", kind = "talent", name = "Aim", category = "active", talent = a_edge.talents_def.T_SNIPER },
		},
	}
	local ed_txt = tostring(pk_edge.c_desc.text or "")
	check(ed_txt:find("Sustaining (Active)", 1, true) ~= nil and ed_txt:find("Cooldown: 1 turn", 1, true) ~= nil
		and ed_txt:find("Unavailable", 1, true) ~= nil,
		"B101c_Picker[edge]: active sustain + singular 1-turn cooldown + forbid_talents coexist cleanly")
	assert_eq(a_edge._pre_use_calls, 0, "R1-B1[edge]: 0 preUseTalent calls")
	assert_eq(a_edge.on_preuse_checking_resources, nil, "R1-B1[edge]: on_preuse_checking_resources stays nil")

	-- R1-B1: Removed actor from game.party skips live status probing completely (0 callbacks on removed actor)
	local removed_obj_checks = 0
	local obj_item = {
		id = "OBJ_REMOVED", kind = "inventory", category = "item", is_item = true,
		name = "Wand",
		object = {
			isIdentified = function() removed_obj_checks = removed_obj_checks + 1; return true end,
			power = 0, power_regen = 1, use_power = { power = 5 },
		},
	}
	party_members[a_edge] = nil -- remove actor from party!
	assert_eq(pk_edge:_getLiveItemStatus(pk_edge.items[1]), nil, "R1-B1: removed party actor skips talent status probing")
	assert_eq(pk_edge:_getLiveItemStatus(obj_item), nil, "R1-B1: removed party actor skips object status probing")
	assert_eq(removed_obj_checks, 0, "R1-B1: removed party actor executes 0 callbacks on item objects")
	local ok_rem_draw = pcall(function() pk_edge.c_grid:display(0, 0, 1, 0, 0) end)
	check(ok_rem_draw, "R1-B1: grid display succeeds cleanly after actor removed from party")
	assert_eq(a_edge._pre_use_calls, 0, "R1-B1: removed party actor never calls preUseTalent")

	-- Dead actor also skips live status probing cleanly
	party_members[a_edge] = { control = "full" }
	a_edge.dead = true
	assert_eq(pk_edge:_getLiveItemStatus(pk_edge.items[1]), nil, "R1-B1: dead actor skips live status probing")

	-- R1-B1 (batch101cr2): Tapping another talent on a party-removed actor NEVER calls getTalentFullDescription,
	-- resource callbacks, or mutates actor.talents (works in both wide & narrow layouts)!
	for _, layout_cfg in ipairs({
		{ name = "wide",   w = 800, h = 440 },
		{ name = "narrow", w = 320, h = 240 },
	}) do
		setFontScale(100)
		resetGame(layout_cfg.w, layout_cfg.h, 1.0, false)
		local a_rem = makeLiveActor()
		a_rem.talents = { T_SHIELD = 1 } -- T_SNIPER intentionally absent (nil)
		local desc_calls, res_calls, info_calls = 0, 0, 0
		a_rem.talents_def.T_SNIPER.info = function()
			info_calls = info_calls + 1
			return "Should never run"
		end
		-- Production-faithful getTalentFullDescription that touches actor.talents & invokes a throwing resource check
		a_rem.getTalentFullDescription = function(self, t)
			desc_calls = desc_calls + 1
			local prev = self.talents[t.id]
			self.talents[t.id] = prev or 1
			if t.id == "T_SNIPER" then
				res_calls = res_calls + 1
				error("resource callback threw before restoring actor.talents")
			end
			self.talents[t.id] = prev
			return _G.tstring{ "Desc for " .. tostring(t.name) }
		end
		local rem_party = { [a_rem] = { control = "full" } }
		game.player = a_rem
		game.party = {
			members = rem_party,
			hasMember = function(self, act) return self.members[act] end,
		}
		local iconless_obj_id_calls = 0
		local pk_rem = MobileHotkeyPicker.new{
			player = a_rem, slot = 1,
			items = {
				{ id = "T_SHIELD", kind = "talent", name = "Arcane Shield", category = "sustained", is_sustained = true, talent = a_rem.talents_def.T_SHIELD },
				{ id = "T_SNIPER", kind = "talent", name = "Aim", category = "active", talent = a_rem.talents_def.T_SNIPER },
				-- Iconless talent & iconless object (no display_entity / toScreen) to exercise TalentIconGrid fallback text path
				{ id = "T_ICONLESS", kind = "talent", name = "Zap", category = "active" },
				{
					id = "OBJ_ICONLESS", kind = "inventory", name = "SECRET Wand", category = "item", is_item = true,
					object = {
						isIdentified = function() iconless_obj_id_calls = iconless_obj_id_calls + 1; return false end,
						getUnidentifiedName = function() iconless_obj_id_calls = iconless_obj_id_calls + 1; return "glowing wand" end,
					},
				},
			},
		}
		-- Reset counters after initial open while actor was still live
		desc_calls, res_calls, info_calls, iconless_obj_id_calls = 0, 0, 0, 0

		-- Remove actor from party, then tap another talent (T_SNIPER) and exercise refresh/filter/details + iconless grid display!
		rem_party[a_rem] = nil
		pk_rem:onTapGridItem(pk_rem.items[2], 2)
		pk_rem:selectIndex(2)
		pk_rem:_refreshCurrentDetail()
		drawn_badge_texts = {}
		local ok_grid_draw, err_grid_draw = pcall(function() pk_rem.c_grid:display(0, 0, 1, 0, 0) end)
		check(ok_grid_draw, ("R1-B1[%s]: iconless grid display on removed actor succeeds without error (%s)"):format(layout_cfg.name, tostring(err_grid_draw)))
		local drawn_joined = table.concat(drawn_badge_texts, " | ")
		check(drawn_joined:find("Z", 1, true) ~= nil, ("R1-B1[%s]: iconless talent renders clean fallback 'Z'"):format(layout_cfg.name))
		check(drawn_joined:find("U", 1, true) ~= nil and drawn_joined:find("S", 1, true) == nil,
			("R1-B1[%s]: iconless object renders safe fallback 'U' without leaking SECRET"):format(layout_cfg.name))
		assert_eq(iconless_obj_id_calls, 0, ("R1-B1[%s]: iconless object grid fallback invokes 0 object callbacks on removed actor"):format(layout_cfg.name))
		pk_rem:setFilter("active")
		if pk_rem.b_details then pk_rem.b_details.fct() end
		pk_rem.c_grid:display(0, 0, 1, 0, 0)

		assert_eq(desc_calls, 0, ("R1-B1[%s]: removed actor receives 0 getTalentFullDescription calls on tap"):format(layout_cfg.name))
		assert_eq(res_calls, 0, ("R1-B1[%s]: removed actor receives 0 resource callbacks"):format(layout_cfg.name))
		assert_eq(info_calls, 0, ("R1-B1[%s]: removed actor receives 0 talent.info calls"):format(layout_cfg.name))
		assert_eq(a_rem.talents.T_SNIPER, nil, ("R1-B1[%s]: actor.talents.T_SNIPER stays nil (unmutated)"):format(layout_cfg.name))
		local fallback_txt = pk_rem.c_desc and tostring(pk_rem.c_desc.text or "") or tostring(pk_rem.c_narrow_hdr and pk_rem.c_narrow_hdr.text or "")
		check(fallback_txt:find("Aim", 1, true) ~= nil, ("R1-B1[%s]: removed actor renders safe plain fallback name"):format(layout_cfg.name))
	end
end

-- Verify ZERO RNG consumption across the entire test suite
assert_eq(rng_calls, 0, "Batch 88 code consumes ZERO RNG")

-- Print measured layout summary
print("--- Layout Measurements ---")
for _, line in ipairs(layout_report) do
	print("  " .. line)
end

print(("=== Batch 88 Mobile UseTalents & MobileHotkeyPicker Tests: %d passed, %d failed ==="):format(passed, failed))
if failed > 0 then os.exit(1) end
