-- Batch 110 production-fidelity regression suite:
--   1. M-05: MobileMonsterInfo.extractEquipment / getSafeObjectName with real zh_hans.lua & real Object:getName
--   2. M-06a: ListColumns mobile high-contrast selection (WCAG AA >= 4.5:1 across all item quality colors, desktop untouched)
--   3. M-06b: Full affixed inscription name in Store & Inventory detail panes (zh_hans & en_US, #-safe, no Batch 105b regressions)
--   4. M-23: Store empty middle column hint + MobileCompare (+5) no-break & clean line packing
--   5. M-20 + M-16: ShowPickupFloor mobile MobileCompare, widened Enc. column, and 1200x540 -> 320x240 -> 1200x540 reflow
--   6. M-24: ShowInventory & ShowEquipment 1200x540 -> 320x240 -> 1200x540 reflow + safe MobileCompare reads
--   7. M-21: MobileInspectCard unified Full Sheet / 完整面板 label + Classic zh_hans 生命:/徒手伤害:/header dedup
-- Run with: /usr/bin/luajit tests/mobile_b110_store_monster_test.lua

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	local sub = modname:match("^mod%.(.+)$")
	if sub then
		local path = "game/modules/tome/" .. sub:gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

-- Strict RNG trap: 0 RNG calls allowed across all Batch 110 paths.
local rng_calls = 0
_G.rng = {
	percent = function() rng_calls = rng_calls + 1; error("RNG TRAP") end,
	range = function() rng_calls = rng_calls + 1; error("RNG TRAP") end,
	chance = function() rng_calls = rng_calls + 1; error("RNG TRAP") end,
}

_G.print = function() end
_G.forceprint = function() end
_G.profile = { auth = false, hash_valid = false, mod = {} }
_G.__uids = {}

function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:toString() return self end
function string:tformat(...) return self:format(...) end
function string:splitLines(max_w)
	local clean = self:gsub("#[^#]*#", "")
	local cw = 7
	local cpl = math.max(1, math.floor((max_w or 200) / cw))
	local out = {}
	for para in (clean .. "\n"):gmatch("(.-)\n") do
		if #para == 0 then
			out[#out + 1] = ""
		else
			local i = 1
			while i <= #para do
				out[#out + 1] = para:sub(i, i + cpl - 1)
				i = i + cpl
			end
		end
	end
	if #out == 0 then out[1] = "" end
	return out, math.min(max_w or 200, #clean * cw)
end

function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deep and table.clone(v, true) or v end
	return r
end
function table.merge(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do dst[k] = v end
	return dst
end
function table.keys(t)
	local ks = {}
	for k in pairs(t) do ks[#ks + 1] = k end
	return ks
end

local function new_tstring(t)
	t = t or {}
	return setmetatable(t, {
		__index = {
			is_tstring = true,
			add = function(self, ...) for i = 1, select("#", ...) do self[#self + 1] = select(i, ...) end return self end,
			merge = function(self, other)
				if type(other) == "table" then for i = 1, #other do self[#self + 1] = other[i] end
				elseif other ~= nil then self[#self + 1] = tostring(other) end
				return self
			end,
			toString = function(self)
				local p = {}
				for i = 1, #self do
					local v = self[i]
					if type(v) == "string" then p[#p + 1] = v elseif v == true then p[#p + 1] = "\n" end
				end
				return table.concat(p, "")
			end,
			maxWidth = function(self, font) return (font:size(self:toString())) end,
			toTString = function(self) return self end,
			splitLines = function(self, max_w, font)
				local raw = self:toString()
				local lines, mw = raw:splitLines(max_w, font)
				local out = {}
				for i = 1, #lines do out[i] = new_tstring{ lines[i] } end
				return out, mw
			end,
		},
		__tostring = function(self) return self:toString() end,
	})
end
_G.tstring = setmetatable({
	from = function(s) return (type(s) == "table" and s.is_tstring) and s or new_tstring{ tostring(s or "") } end,
	new = function(t) return new_tstring(t) end,
}, {
	__call = function(_, t) return new_tstring(t) end,
})
function string:toTString()
	local out = new_tstring{}
	local parts = {}
	for line in (tostring(self) .. "\n"):gmatch("([^\n]*)\n") do
		parts[#parts + 1] = line
	end
	for i = 1, #parts do
		if i > 1 then out:add(true) end
		if parts[i] ~= "" then out:add(parts[i]) end
	end
	return out
end

local mock_mobile = true
local mock_dp_scale = 1.0
local mock_safe = { x = 0, y = 0, w = 1200, h = 540 }
local mock_font_scale = 100
local drawn_quads = {}
local drawn_frames = {}
local drawn_textures = {}

_G.config = {
	settings = {
		locale = "zh_hans",
		mobile_ui = true,
		screen_zoom = 1,
		font_scale = 100,
		tome = { ui_theme3 = "metal", mobile_inspect_style = "classic" },
	},
}
package.loaded["config"] = _G.config

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_mobile end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	dp = function(v)
		if not v or v == 0 then return 0 end
		return math.max(1, math.floor(v * mock_dp_scale + 0.5))
	end,
	getMobileListDensityDp = function() return 36 end,
	bound = function(v, lo, hi)
		if lo and v < lo then return lo end
		if hi and v > hi then return hi end
		return v
	end,
	minBound = function(v, lo, hi)
		if hi and v > hi then v = hi end
		if lo and v < lo then v = lo end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
	lerp = function(a, b, t) return a + (b - a) * t end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	clipOffset = function() return 0, 0, 0, 0 end,
	clipTexture = function() end,
	haptic = function() end,
	loadfilemods = function(f, env)
		local fn = loadfile(f)
		if fn and env then setfenv(fn, env) end
		return fn
	end,
}

-- Real filesystem bridge for I18N loading real zh_hans.lua
_G.fs = {
	exists = function(p)
		local f = io.open(p, "r")
		if f then f:close(); return true end
		return false
	end,
	open = function(p, mode) return io.open(p, mode) end,
	list = function() return {} end,
}

local I18N = require "engine.I18N"
I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
local cur_locale = "zh_hans"
I18N:setLocale("zh_hans")

local function setLocale(loc)
	cur_locale = loc
	config.settings.locale = loc
	I18N:setLocale(loc)
end

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 80, b = 80 },
	LIGHT_BLUE = { r = 100, g = 160, b = 255 },
	AQUAMARINE = { r = 127, g = 255, b = 212 },
	YELLOW = { r = 255, g = 255, b = 0 },
	GREY = { r = 160, g = 160, b = 160 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

local function splitUtf8Chars(s)
	local chars = {}
	local i, n = 1, #s
	while i <= n do
		local b = s:byte(i)
		local step = (b >= 240) and 4 or ((b >= 224) and 3 or ((b >= 192) and 2 or 1))
		chars[#chars + 1] = s:sub(i, math.min(n, i + step - 1))
		i = i + step
	end
	return chars
end

local function makeMockTex(w, h, tag)
	return {
		w = w, h = h, tw = math.max(1, w), th = math.max(1, h), _tag = tag,
		toScreenFull = function(self, x, y, dw, dh)
			drawn_textures[#drawn_textures + 1] = { tag = self._tag, x = x, y = y, w = dw, h = dh }
		end,
		toScreenPrecise = function() end,
	}
end

local function makeFont(sz)
	sz = sz or 14
	local ascii_w = math.max(5, math.floor(sz * 0.55))
	local cjk_w = math.max(8, math.floor(sz * 0.95))
	local lh = math.max(12, math.floor(sz * 1.25))
	local function measure(chars)
		local w = 0
		for i = 1, #chars do w = w + ((#chars[i] > 1) and cjk_w or ascii_w) end
		return w
	end
	return {
		_size = sz,
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		size = function(_, s)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			return measure(splitUtf8Chars(clean)), lh
		end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			local limit_w = math.max(cjk_w, max_w or 400)
			local lines = {}
			local mw = 0
			for para in (clean .. "\n"):gmatch("(.-)\n") do
				local chars = splitUtf8Chars(para)
				if #chars == 0 then
					lines[#lines + 1] = { w = 1, realw = 1, h = lh, _tex = makeMockTex(1, lh), _tex_w = 1, _tex_h = lh, _dduids = {} }
				else
					local cur, cur_w = {}, 0
					for idx = 1, #chars do
						local ch = chars[idx]
						local cw = (#ch > 1) and cjk_w or ascii_w
						if #cur > 0 and cur_w + cw > limit_w then
							if cur_w > mw then mw = cur_w end
							lines[#lines + 1] = { w = cur_w, realw = cur_w, h = lh, _tex = makeMockTex(cur_w, lh), _tex_w = math.max(1, cur_w), _tex_h = lh, _dduids = {} }
							cur, cur_w = { ch }, cw
						else
							cur[#cur + 1] = ch
							cur_w = cur_w + cw
						end
					end
					if #cur > 0 then
						if cur_w > mw then mw = cur_w end
						lines[#lines + 1] = { w = cur_w, realw = cur_w, h = lh, _tex = makeMockTex(cur_w, lh), _tex_w = math.max(1, cur_w), _tex_h = lh, _dduids = {} }
					end
				end
			end
			if #lines == 0 then
				lines[1] = { w = 1, realw = 1, h = lh, _tex = makeMockTex(1, lh), _tex_w = 1, _tex_h = lh, _dduids = {} }
			end
			return lines, #lines, mw
		end,
	}
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:erase() end
function surface_mt:merge() end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:updateTexture() end

_G.core = {
	display = {
		newFont = function(_, size) return makeFont(size or 14) end,
		size = function() return mock_safe.w, mock_safe.h, false, false, mock_safe.w, mock_safe.h end,
		getDisplayScale = function() return mock_dp_scale end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			drawn_quads[#drawn_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		drawQuadPart = function() end,
		loadImage = function() return nil end,
		newSurface = function(w, h) return setmetatable({ w = w, h = h }, surface_mt) end,
		glTranslate = function() end,
		glScale = function() end,
		FBOActive = function() return true end,
	},
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
	game = { getTime = function() return 1000 end },
	key = { setClipboard = function() end, setCurrent = function() end, set_current_handler = function() end, modState = function() return false end, addIgnore = function() end },
	mouse = { get = function() return 0, 0, 0 end, getPos = function() return 0, 0 end, set = function() end, setCurrent = function() end, set_current_handler = function() end },
	text = { setTextInput = function() end },
}

package.loaded["engine.FontPackage"] = {
	getFont = function()
		local sz = math.max(10, math.floor(14 * (mock_font_scale / 100) + 0.5))
		return "/data/font/DroidSans.ttf", sz
	end,
	get = function() return { list = {} } end,
}
package.loaded["engine.Particles"] = { new = function() return { ps = { isAlive = function() return false end, toScreen = function() end }, dieDisplay = function() end } end }
package.loaded["engine.Tiles"] = {
	loadImage = function()
		return {
			getSize = function() return 32, 32 end,
			glTexture = function() return makeMockTex(32, 32), 32, 32 end,
		}
	end,
}
local Map = { TERRAIN = 0, TRAP = 1, OBJECT = 2, ACTOR = 3, tiles = { loadImage = function() return nil end } }
package.loaded["engine.Map"] = Map
package.loaded["engine.Module"] = {}
package.loaded["engine.DamageType"] = {
	dam_def = { PHYSICAL = { name = "physical", text_color = "#WHITE#" } },
	get = function(self, k) return self.dam_def[k] or { name = tostring(k):lower(), text_color = "#WHITE#" } end,
}

local Base = require "engine.ui.Base"
Base.ui_conf = {
	metal = {
		frame_shadow = { x = 0, y = 0, a = 0 },
		frame_alpha = 1,
		frame_ox1 = -4, frame_ox2 = 4, frame_oy1 = -4, frame_oy2 = 4,
		title_bar = { x = 0, y = 0, w = 8, h = 24 },
	},
}
Base.ui = "metal"
Base.getUITexture = function() return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8, realw = 8, realh = 8 } end
Base.makeFrame = function(_, name, w, h, iw, ih)
	local fw = w or ((iw or 20) + 8)
	local fh = h or ((ih or 20) + 8)
	local b = { w = 4, h = 4, t = makeMockTex(4, 4), tw = 4, th = 4 }
	return { _name = name, w = fw, h = fh, a = 1, b1=b, b2=b, b3=b, b4=b, b5=b, b6=b, b7=b, b8=b, b9=b }
end
Base.drawFrame = function(_, frame, x, y)
	drawn_frames[#drawn_frames + 1] = { name = frame and frame._name, x = x, y = y }
end
Base.textureToScreen = function() end
Base.sound = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	-- Match real sdl_font_draw: when explicit width w is supplied, the rendered surface width is w.
	local cw = (type(w) == "number" and w > 0) and w or tw
	return { w = cw, h = th, tw = math.max(1, cw), th = math.max(1, th), t = makeMockTex(cw, th, text) }
end

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local ListColumns = require "engine.ui.ListColumns"
local Inventory = require "engine.ui.Inventory"
local Separator = require "engine.ui.Separator"
local Tab = require "engine.ui.Tab"
local EquipDoll = require "engine.ui.EquipDoll"
local Mouse = require "engine.Mouse"
local KeyBind = require "engine.KeyBind"

local MobileCompare = require "mod.class.uiset.MobileCompare"
local MobileMonsterInfo = require "mod.class.uiset.MobileMonsterInfo"
local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"
local ShowStore = require "mod.dialogs.ShowStore"
local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
local EngineShowPickupFloor = require "engine.dialogs.ShowPickupFloor"
local ShowPickupFloor = require "mod.dialogs.ShowPickupFloor"
local ShowInventory = require "mod.dialogs.ShowInventory"
local ShowEquipment = require "mod.dialogs.ShowEquipment"

local function setFontScale(scale)
	mock_font_scale = scale
	config.settings.font_scale = scale
	local sz = math.max(10, math.floor(14 * (scale / 100) + 0.5))
	local f = makeFont(sz)
	local lh = f:lineSkip()
	for _, cls in ipairs({ Base, Dialog, Button, Textzone, TextzoneList, ListColumns, Inventory, Separator, Tab, EquipDoll, ShowStore, ShowEquipInven, EngineShowPickupFloor, ShowPickupFloor, ShowInventory, ShowEquipment, MobileInspectCard }) do
		cls.font = f
		cls.font_h = lh
		cls.font_bold = f
		cls.font_bold_h = lh
		cls.font_mono = f
		cls.font_mono_h = lh
	end
end
setFontScale(100)

-- Mirror C sdl_font_draw #TAG# scanner to assert zero parity corruption or stray '#'
local function simulateSdlFontDraw(s)
	local out = {}
	local i, len = 1, #s
	while i <= len do
		local c = s:sub(i, i)
		if c == "#" then
			local j = s:find("#", i + 1, true)
			if not j then
				break -- C stops drawing on unclosed '#'
			end
			i = j + 1
		else
			out[#out + 1] = c
			i = i + 1
		end
	end
	return table.concat(out)
end

local function verifyDialogBounds(dlg, label)
	local visible = {}
	for i, u in ipairs(dlg.uis or {}) do
		if u and not u.hidden and u.ui and not u.ui.hide then
			local rx = u.x - (dlg.ix or 0)
			local ry = u.y - (dlg.iy or 0)
			local rw = u.ui.w or 0
			local rh = u.ui.h or 0
			check(rw > 0 and rh > 0, ("%s ui#%d positive dims (%dx%d)"):format(label, i, rw, rh))
			check(rx >= -1, ("%s ui#%d non-negative x (got %d)"):format(label, i, rx))
			check(ry >= -1, ("%s ui#%d non-negative y (got %d)"):format(label, i, ry))
			check(rx + rw <= (dlg.iw or 0) + 1, ("%s ui#%d fits iw (%d+%d <= %d)"):format(label, i, rx, rw, dlg.iw or 0))
			check(ry + rh <= (dlg.ih or 0) + 1, ("%s ui#%d fits ih (%d+%d <= %d)"):format(label, i, ry, rh, dlg.ih or 0))
			visible[#visible + 1] = { idx = i, x = rx, y = ry, w = rw, h = rh }
		end
	end
	for a = 1, #visible do
		for b = a + 1, #visible do
			local A, B = visible[a], visible[b]
			local disjoint = (A.x + A.w <= B.x + 1) or (B.x + B.w <= A.x + 1)
				or (A.y + A.h <= B.y + 1) or (B.y + B.h <= A.y + 1)
			check(disjoint, ("%s overlap ui#%d (%d,%d,%dx%d) vs ui#%d (%d,%d,%dx%d)"):format(
				label, A.idx, A.x, A.y, A.w, A.h, B.idx, B.x, B.y, B.w, B.h))
		end
	end
	check(dlg.display_x >= mock_safe.x and dlg.display_y >= mock_safe.y,
		("%s inside safe origin"):format(label))
	check(dlg.display_x + dlg.w <= mock_safe.x + mock_safe.w + 1 and dlg.display_y + dlg.h <= mock_safe.y + mock_safe.h + 1,
		("%s inside safe bounds (%dx%d in %dx%d)"):format(label, dlg.w, dlg.h, mock_safe.w, mock_safe.h))
	local ok_ts, err_ts = pcall(dlg.toScreen, dlg, dlg.display_x, dlg.display_y, 1)
	check(ok_ts, ("%s toScreen() succeeds (%s)"):format(label, tostring(err_ts)))
end

local function resetGame(w, h, dp_scale, locale, font_scale)
	mock_safe = { x = 0, y = 0, w = w or 1200, h = h or 540 }
	mock_dp_scale = dp_scale or 1.0
	setLocale(locale or "zh_hans")
	setFontScale(font_scale or 100)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function()
		return {
			{ image = "metal-ui/inven_tabs/weapons.png", kind = "weapons", desc = "Weapons", filter = function(o) return o.type == "weapon" end },
			{ image = "metal-ui/inven_tabs/inscriptions.png", kind = "inscriptions", desc = "Inscriptions", filter = function(o) return o.type == "scroll" end },
			{ image = "metal-ui/inven_tabs/misc.png", kind = "misc", desc = "Misc", filter = "others" },
			{ image = "metal-ui/inven_tabs/all.png", kind = "all", desc = "All", filter = "all" },
		}
	end
	local g = {
		w = mock_safe.w, h = mock_safe.h,
		dialogs = {},
		key = KeyBind.new(),
		mouse = Mouse.new(),
		tooltip = { max = 200, w = 200, locked = false, empty = true, erase = function() end },
		tooltipDisplayAtMap = function() end,
		onTickEnd = function(_, fn) fn() end,
		log = function() end,
		registerDialog = function(self, d)
			self.dialogs[#self.dialogs + 1] = d
			self.dialogs[d] = true
			if d.reclampToSafeArea then d:reclampToSafeArea() end
			if d.on_register then d:on_register() end
		end,
		unregisterDialog = function(self, d)
			for i = #self.dialogs, 1, -1 do
				if self.dialogs[i] == d then table.remove(self.dialogs, i) break end
			end
			self.dialogs[d] = nil
		end,
	}
	_G.game = g
	return g
end

-- =========================================================================
-- 1. M-05: MobileMonsterInfo.extractEquipment with REAL Object:getName & zh_hans.lua
-- =========================================================================
do
	-- Extract REAL Object:getDisplayColor, Object:getName, Object:getShortName from Object.lua
	local obj_src = assert(io.open("game/modules/tome/class/Object.lua", "r")):read("*a")
	local gdc_src = assert(obj_src:match("(function _M:getDisplayColor%(.-end)\n\nfunction _M:resolveSource"))
	local gn_src = assert(obj_src:match("(function _M:getName%(t%).-end)\n\n%-%-%- Gets the short name"))
	local gsn_src = assert(obj_src:match("(function _M:getShortName%(t%).-end)\n\n%-%-%- Gets the"))
	local obj_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(gdc_src .. "\n" .. gn_src .. "\n" .. gsn_src, "RealObjectNames")), obj_env)()

	local function makeRealEquipObj(spec)
		local o = {
			name = spec.name,
			short_name = spec.short_name,
			unided_name = spec.unided_name,
			keywords = spec.keywords,
			egoed = spec.egoed,
			_identified = (spec.identified ~= false),
			getNumber = function() return 1 end,
			isIdentified = function(self) return self._identified end,
			getUnidentifiedName = function(self) return self.unided_name end,
			getDisplayString = function() return "#UID:999:0#" end,
			descAttribute = function(_, a) return tostring(a) end,
			getDisplayColor = obj_env._M.getDisplayColor,
			getName = obj_env._M.getName,
			getShortName = obj_env._M.getShortName,
		}
		return o
	end

	setLocale("zh_hans")
	local eq_actor = {
		inven_def = {
			[1] = { name = "在主手", short_name = "MAINHAND", is_worn = true, is_shown_equip = true },
			[2] = { name = "在副手", short_name = "OFFHAND", is_worn = true, is_shown_equip = true },
			[3] = { name = "在身上", short_name = "BODY", is_worn = true, is_shown_equip = true },
			[4] = { name = "在照明", short_name = "LITE", is_worn = true, is_shown_equip = true },
			[5] = { name = "在手指", short_name = "FINGER", is_worn = true, is_shown_equip = true },
			[6] = { name = "在手指", short_name = "FINGER2", is_worn = true, is_shown_equip = true },
			[7] = { name = "在颈部", short_name = "NECK", is_worn = true, is_shown_equip = true },
		},
		inven = {
			[1] = { worn = true, makeRealEquipObj{ name = "iron longsword", short_name = "iron" } },
			[2] = { worn = true, makeRealEquipObj{ name = "iron shield", short_name = "iron" } },
			[3] = { worn = true, makeRealEquipObj{ name = "iron mail armour", short_name = "iron" } },
			[4] = { worn = true, makeRealEquipObj{ name = "brass lantern", short_name = "brass" } },
			-- Zone:applyEgo composes _t(" of clarity", "entity name") .. _t("copper ring", "entity name") -> "清晰之铜戒指"
			[5] = { worn = true, makeRealEquipObj{ name = _t(" of clarity", "entity name") .. _t("copper ring", "entity name"), short_name = "copper", egoed = true, keywords = { clarity = true } } },
			-- Also verify addon-translated ego name "清晰的铜戒指" is preserved verbatim (never reduced to "铜制, 清晰")
			[6] = { worn = true, makeRealEquipObj{ name = "清晰的铜戒指", short_name = "copper", egoed = true, keywords = { clarity = true } } },
			[7] = { worn = true, {
				name = "SECRET_EGO_AMULET",
				short_name = "SECRET_SHORT",
				unided_name = "glittering amulet",
				isIdentified = function() return false end,
				getUnidentifiedName = function(self) return self.unided_name end,
				getName = function() error("TRAP: getName on unidentified gear!") end,
				getShortName = function() error("TRAP: getShortName on unidentified gear!") end,
			} },
		},
	}

	local slots = MobileMonsterInfo.extractEquipment(eq_actor, "main", false)
	check(#slots == 7, "M-05: extracted all 7 slots")
	local want_zh = {
		[1] = "铁剑",
		[2] = "铁盾",
		[3] = "铁锁甲",
		[4] = "黄铜灯笼",
		[5] = "清晰之铜戒指",
		[6] = "清晰的铜戒指",
	}
	for idx, expected in pairs(want_zh) do
		local plain = MobileMonsterInfo.stripColorCodes(slots[idx].display_name)
		check(plain == expected, ("M-05 slot#%d expected %q, got %q (raw=%q)"):format(idx, expected, plain, slots[idx].display_name))
		check(not slots[idx].display_name:find("UID:", 1, true), ("M-05 slot#%d omits inline sprite UID tag"):format(idx))
	end
	-- Unidentified gear fails closed with 0 traps & 0 leaks
	check(slots[7].identified == false and slots[7].display_name == "glittering amulet"
		and not slots[7].display_name:find("SECRET", 1, true),
		"M-05: unidentified gear fails closed without calling getName/getShortName: " .. tostring(slots[7].display_name))

	-- Missing/throwing isIdentified & missing getName fallback to getShortName
	local fallback_obj = { isIdentified = function() return true end, getShortName = function() return "fallback dagger" end }
	check(MobileMonsterInfo.getSafeObjectName(fallback_obj) == "fallback dagger",
		"M-05: falls back to getShortName when getName is absent")
	local hash_obj = { isIdentified = function() return true end, getName = function() return "#00FF80#铁盾 #1#LAST#" end }
	check(MobileMonsterInfo.getSafeObjectName(hash_obj) == "#00FF80#铁盾 1#LAST#",
		"M-05: sanitizes stray '#' in identified object name")
	local missing_id = { name = "SECRET", getName = function() error("TRAP") end }
	check(MobileMonsterInfo.getSafeObjectName(missing_id) == "未鉴定物品",
		"M-05: missing isIdentified fails closed in zh_hans")
end

-- =========================================================================
-- 2. M-06a: ListColumns Mobile High-Contrast Selection (WCAG AA >= 4.5:1)
-- =========================================================================
do
	local function relLum(r, g, b)
		local function lin(c)
			local s = c / 255
			if s <= 0.03928 then return s / 12.92 end
			return ((s + 0.055) / 1.055) ^ 2.4
		end
		return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
	end
	local function contrastRatio(bg, fg)
		local l1, l2 = relLum(bg.r, bg.g, bg.b), relLum(fg[1], fg[2], fg[3])
		if l1 < l2 then l1, l2 = l2, l1 end
		return (l1 + 0.05) / (l2 + 0.05)
	end

	local quality_colors = {
		{ name = "white",         rgb = { 255, 255, 255 }, min_cr = 6.0 },
		{ name = "green_00FF90",  rgb = { 0, 255, 144 },   min_cr = 6.0 },
		{ name = "green_00FF80",  rgb = { 0, 255, 128 },   min_cr = 6.0 },
		{ name = "gold",          rgb = { 255, 215, 0 },   min_cr = 6.0 },
		{ name = "orange",        rgb = { 255, 119, 0 },   min_cr = 6.0 },
		{ name = "light_blue",    rgb = { 100, 160, 255 }, min_cr = 6.0 },
		{ name = "light_red",     rgb = { 255, 80, 80 },   min_cr = 4.5 },
		{ name = "legendary_red", rgb = { 255, 64, 0 },    min_cr = 4.5 },
		{ name = "blue_0080FF",   rgb = { 0, 128, 255 },   min_cr = 4.5 },
		{ name = "purple_8d55ff", rgb = { 141, 85, 255 },  min_cr = 4.5 },
	}
	local function compositeOver(rgba, backing)
		local a = (rgba.a or 255) / 255
		return {
			r = rgba.r * a + backing.r * (1 - a),
			g = rgba.g * a + backing.g * (1 - a),
			b = rgba.b * a + backing.b * (1 - a),
		}
	end
	local backing_404040 = { r = 0x40, g = 0x40, b = 0x40 }
	for _, bg_entry in ipairs({
		{ label = "MOBILE_SEL_BG", bg = ListColumns.MOBILE_SEL_BG },
		{ label = "MOBILE_USEL_BG", bg = ListColumns.MOBILE_USEL_BG },
	}) do
		check(type(bg_entry.bg) == "table", "M-06a: " .. bg_entry.label .. " defined")
		local comp_bg = compositeOver(bg_entry.bg, backing_404040)
		for _, fg in ipairs(quality_colors) do
			local cr_raw = contrastRatio(bg_entry.bg, fg.rgb)
			local cr_comp = contrastRatio(comp_bg, fg.rgb)
			check(cr_raw >= fg.min_cr, ("M-06a: %s standalone vs %s WCAG CR = %.2f:1 >= %.1f:1"):format(bg_entry.label, fg.name, cr_raw, fg.min_cr))
			check(cr_comp >= fg.min_cr, ("R1-M4: %s composited over #404040 vs %s WCAG CR = %.2f:1 >= %.1f:1"):format(bg_entry.label, fg.name, cr_comp, fg.min_cr))
		end
	end

	-- Mobile drawRow draws dark fill + border via drawQuad, NOT pale selector-sel frame
	mock_mobile = true
	resetGame(800, 440, 1.0, "zh_hans", 100)
	local lc = ListColumns.new{
		width = 240, height = 160, scrollbar = true,
		columns = {
			{ name = "Name", width = 70, display_prop = "name" },
			{ name = "Price", width = 30, display_prop = "price" },
		},
		list = {
			{ name = "灵能者的回复纹身", price = "29.27", color = { 0, 255, 144 } },
			{ name = "铁质长剑", price = "12", color = { 255, 255, 255 } },
		},
		fct = function() end,
	}
	lc.focused = true
	lc.sel = 1
	drawn_quads = {}
	drawn_frames = {}
	lc:drawRow(lc.list[1], 1, 0, 10, 40, 0, 0, 0, 0, { w = 240, h = 160 })
	check(#drawn_quads >= 5, "M-06a mobile: selected row draws fill + 4 border quads (got " .. #drawn_quads .. ")")
	check(drawn_quads[1].r == ListColumns.MOBILE_SEL_BG.r and drawn_quads[1].g == ListColumns.MOBILE_SEL_BG.g and drawn_quads[1].b == ListColumns.MOBILE_SEL_BG.b,
		"M-06a mobile: fill quad uses MOBILE_SEL_BG")
	local used_pale_sel = false
	for _, fr in ipairs(drawn_frames) do
		if fr.name == "ui/selector-sel" or fr.name == "ui/selector" then used_pale_sel = true end
	end
	check(not used_pale_sel, "M-06a mobile: selected row skips pale ui/selector-sel frame")

	-- Desktop drawRow MUST remain 100% untouched (uses drawFrame, 0 drawQuad)
	mock_mobile = false
	drawn_quads = {}
	drawn_frames = {}
	lc:drawRow(lc.list[1], 1, 0, 10, 40, 0, 0, 0, 0, { w = 240, h = 160 })
	check(#drawn_quads == 0, "M-06a desktop: 0 drawQuad calls (desktop 100% untouched)")
	check(#drawn_frames >= 2 and drawn_frames[1].name == "ui/selector-sel", "M-06a desktop: uses original ui/selector-sel frame")
	mock_mobile = true
end

-- =========================================================================
-- 3. M-06b + M-23: Full Affixed Inscription Name, Store Empty Column Hint, (+5) No-Break
-- =========================================================================
do
	local g = resetGame(1200, 540, 1.0, "zh_hans", 100)
	local sentinel = { keep = true }
	local player = {
		name = "Hero", dead = false, money = 250,
		INVEN_INVEN = 1,
		__inscription_data_fake = sentinel,
		inven_def = { { short_name = "INVEN", name = "背包" } },
		inven = { [1] = {}, INVEN = {} },
		max_inscriptions = 3,
		inscriptions = { [1] = "INFUSION:_REGENERATION_1", [2] = "INFUSION:_WILD_2" },
		inscriptions_data = {
			["INFUSION:_REGENERATION_1"] = { cooldown = 16, heal = 100, dur = 5 },
			["INFUSION:_WILD_2"] = { cooldown = 10, power = 14, dur = 3, what = { physical = true } },
		},
		talents_def = {
			["T_INFUSION:_REGENERATION_1"] = { name = "纹身：回复" },
			["T_INFUSION:_WILD_2"] = { name = "纹身：野性" },
		},
		getStat = function() return 20 end,
		getInven = function(self, id) return self.inven[id] or self.inven[1] end,
		attr = function() return nil end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	g.player = player

	local function makeAffixedScroll(name, color_tag, tal, idata)
		return {
			name = name, type = "scroll", subtype = "infusion", encumber = 0.1,
			add_name = " (#INSCRIPTION#)",
			power_source = { nature = true },
			isIdentified = function() return true end,
			inscription_talent = tal,
			inscription_data = idata,
			forAllStack = function(self, f) f(self) end,
			getDisplayColor = function() return { 0, 255, 128 }, color_tag end,
			getEntityFinalTexture = function() return makeMockTex(24, 24) end,
			toScreen = function() end,
			getName = function(self, opts)
				if not opts or not opts.no_add_name then error("TRAP: unsafe getName without no_add_name!") end
				if opts.do_color then return color_tag .. self.name .. "#LAST#" end
				return self.name
			end,
			getDesc = function() error("TRAP: getDesc on inscription scroll!") end,
			_price_buy = 29.27,
		}
	end

	local regen_affixed = makeAffixedScroll("灵能者的回复纹身", "#00FF80#", "INFUSION:_REGENERATION",
		{ cooldown = 13, heal = 112, dur = 5 })
	local wild_affixed = makeAffixedScroll("潜行者#1的野性纹身", "#00FF80#", "INFUSION:_WILD",
		{ cooldown = 13, power = 19, dur = 3, what = { physical = true } })

	local store_inv = { regen_affixed, wild_affixed }
	local store_actor = {
		name = "商店", INVEN_INVEN = 1,
		inven = { [1] = store_inv, INVEN = store_inv },
		store = { purse = 150 },
		getInven = function(self) return store_inv end,
	}
	local descprice = function(_, o) return o._price_buy or 10, player.money end

	-- ShowStore with EMPTY player bag (middle column empty!)
	local st = ShowStore.new("商店", store_inv, {}, nil, nil, function() end, function() return "" end, descprice, true, true, nil, store_actor, player)
	g:registerDialog(st)
	check(st._mobile_three_pane == true, "M-23: 1200x540 opens 3-pane store")
	check(st:getMobileEmptyInvenHint() == "背包（无可售物品）",
		"M-23 (zh): empty middle column hint is '背包（无可售物品）' (got " .. tostring(st:getMobileEmptyInvenHint()) .. ")")
	drawn_textures = {}
	st:toScreen(st.display_x, st.display_y, 1)
	local hint_draw = nil
	for _, dt in ipairs(drawn_textures) do
		if type(dt.tag) == "string" and dt.tag:find("背包（无可售物品）", 1, true) then
			hint_draw = dt
		end
	end
	check(hint_draw ~= nil, "M-23 (zh): ShowStore renders empty middle column hint texture when player bag is empty")
	-- R2-M1: Verify true visual horizontal centering (NOT full-width left-aligned surface) & cache invalidation on font scale change
	-- Note: Dialog:toScreen translates GL to dialog center (w/2, h/2), so widget x is ui.x - dlg.w/2.
	local inv_ui_entry = st.ui_by_ui[st.c_inven]
	local inv_gl_x = (inv_ui_entry and inv_ui_entry.x or 0) - math.floor((st.w or 0) / 2)
	local inv_w = st.c_inven.w or 0
	if hint_draw then
		check(hint_draw.w < inv_w - 20, ("R2-M1: empty hint texture width matches text (%d < %d - 20)"):format(hint_draw.w, inv_w))
		local center_err = math.abs((hint_draw.x + hint_draw.w * 0.5) - (inv_gl_x + inv_w * 0.5))
		check(center_err <= 1.5, ("R2-M1: empty hint is truly centered inside middle pane (err=%.2fpx)"):format(center_err))
	end
	local key_100 = st._mobile_empty_hint_key
	local h_100 = hint_draw and hint_draw.h or 0
	setFontScale(140)
	st.font = ShowStore.font
	st.font_h = ShowStore.font_h
	drawn_textures = {}
	st:toScreen(st.display_x, st.display_y, 1)
	local hint_draw_140 = nil
	for _, dt in ipairs(drawn_textures) do
		if type(dt.tag) == "string" and dt.tag:find("背包（无可售物品）", 1, true) then
			hint_draw_140 = dt
		end
	end
	check(st._mobile_empty_hint_key ~= key_100 and hint_draw_140 ~= nil and hint_draw_140.h > h_100,
		("R2-M1: empty hint cache invalidates on font scale change (h: %d -> %d)"):format(h_100, hint_draw_140 and hint_draw_140.h or 0))
	setFontScale(100)
	st.font = ShowStore.font
	st.font_h = ShowStore.font_h

	setLocale("en_US")
	check(st:getMobileEmptyInvenHint() == "Inventory (no items to sell)",
		"M-23 (en): empty middle column hint is 'Inventory (no items to sell)'")
	setLocale("zh_hans")

	-- Full affixed inscription names in ShowStore detail + no breakable space before (+5) + zero '#' corruption
	local rendered = nil
	local orig_sw = st.c_desc.switchItem
	st.c_desc.switchItem = function(self, k, d, f) rendered = tostring(d); return orig_sw(self, k, d, f) end

	st:updateMobileDetail({ object = regen_affixed })
	local drawn_regen = simulateSdlFontDraw(rendered)
	check(drawn_regen:find("灵能者的回复纹身", 1, true) ~= nil, "M-06b: Store detail shows full affixed name '灵能者的回复纹身'")
	check(rendered:find("#00FF80#灵能者的回复纹身#WHITE#", 1, true) ~= nil, "M-06b: preserves ego color with #WHITE# reset")
	check(not drawn_regen:find("铭文 / ", 1, true) and not drawn_regen:find("1 回合", 1, true) and not drawn_regen:find("距离：自身", 1, true),
		"M-06b: does not reintroduce removed Batch 105b lines")
	check(player.__inscription_data_fake == sentinel, "M-06b: __inscription_data_fake sentinel untouched")

	st:updateMobileDetail({ object = wild_affixed })
	local drawn_wild = simulateSdlFontDraw(rendered)
	check(drawn_wild:find("潜行者 1的野性纹身", 1, true) ~= nil, "M-06b: adversarial '#' in affixed inscription name sanitized cleanly without truncating")
	check(rendered:find("冷却 13(#LIGHT_RED#+3#LAST#)", 1, true) ~= nil, "M-23: no breakable space before (+3)")
	check(rendered:find("减伤 19(#LIGHT_GREEN#+5#LAST#)", 1, true) ~= nil, "M-23: no breakable space before (+5)")
	-- R2-M3: One compare stat per line; under zh_hans break_all_chars=true at 170% font scale (150px col),
	-- no (+N)/(-N)/(0) delta token ever splits across lines!
	local wild_cmp = MobileCompare.buildInscriptionCompareSummary(player, wild_affixed)
	local cmp_lines = {}
	for line in (wild_cmp .. "\n"):gmatch("(.-)\n") do
		cmp_lines[#cmp_lines + 1] = MobileCompare.sanitizePlainText(line)
	end
	check(#cmp_lines == 4, ("R2-M3: header + 3 individual stat lines (got %d):\n%s"):format(#cmp_lines, tostring(wild_cmp)))
	local f170 = makeFont(math.floor(14 * 1.7 + 0.5))
	local narrow_col_w = 160
	for i = 2, #cmp_lines do
		local p = cmp_lines[i]
		check(not p:find("%d %([%+%-0]"), "M-23: no space between number and delta paren on line: " .. p)
		check(not p:find("|", 1, true), "R2-M3: single stat per line (no packed '|'): " .. p)
		local wrapped = f170:draw(p, narrow_col_w)
		check(#wrapped == 1, ("R2-M3: stat line %q fits without mid-delta wrap at 170%% in %dpx (lines=%d)"):format(p, narrow_col_w, #wrapped))
	end

	-- ShowEquipInven also shows full affixed inscription name cleanly
	local eq_dlg = setmetatable({
		is_mobile = true, mobile_compare = true,
		equip_actor = player, inven_actor = player,
		c_desc = { erase = function() end, switchItem = function(_, _, d) rendered = tostring(d) end },
	}, { __index = ShowEquipInven })
	eq_dlg:updateMobileDetail({ object = regen_affixed, inven = nil })
	check(simulateSdlFontDraw(rendered):find("灵能者的回复纹身", 1, true) ~= nil,
		"M-06b: Inventory detail shows full affixed name '灵能者的回复纹身'")
	check(player.__inscription_data_fake == sentinel, "M-06b: Inventory keeps sentinel untouched")
end

-- =========================================================================
-- 4. M-20 + M-16: ShowPickupFloor MobileCompare, Widened Enc. Column & Dynamic Shrink Reflow
-- =========================================================================
do
	local g = resetGame(1200, 540, 1.0, "zh_hans", 100)
	local worn_ring = {
		name = "铜戒指", type = "jewelry", subtype = "ring", encumber = 0.1,
		isIdentified = function() return true end,
		getName = function(self) return self.name end,
		wornInven = function() return "FINGER" end,
	}
	local worn_unid = {
		name = "SECRET_WORN_RING", type = "jewelry", subtype = "ring", encumber = 0.1,
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "暗淡的戒指" end,
		getName = function() error("TRAP: getName on unidentified worn ring") end,
		wornInven = function() return "FINGER" end,
	}
	local floor_inscr = {
		name = "灵能者的回复纹身", type = "scroll", subtype = "infusion", encumber = 0.1,
		isIdentified = function() return true end,
		inscription_talent = "INFUSION:_REGENERATION",
		inscription_data = { cooldown = 13, heal = 112, dur = 5 },
		forAllStack = function(self, f) f(self) end,
		getDisplayColor = function() return { 0, 255, 128 }, "#00FF80#" end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		getName = function(self, opts)
			if not opts or not opts.no_add_name then error("TRAP: floor inscription unsafe getName") end
			if opts.do_color then return "#00FF80#" .. self.name .. "#LAST#" end
			return self.name
		end,
		getDesc = function() error("TRAP: floor inscription getDesc") end,
	}
	local floor_ring_cmp = nil
	local floor_ring = {
		name = "金戒指", type = "jewelry", subtype = "ring", encumber = 0.1,
		isIdentified = function() return true end,
		forAllStack = function(self, f) f(self) end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		wornInven = function() return "FINGER" end,
		getName = function(self) return self.name end,
		getDesc = function(self, np, cmp)
			floor_ring_cmp = cmp
			return tstring{ "金戒指属性" }
		end,
	}
	local floor_unid_traps = 0
	local floor_unid = {
		name = "SECRET_FLOOR_ARTIFACT", type = "weapon", subtype = "longsword", encumber = 3,
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "粗糙的长剑" end,
		forAllStack = function(self, f) f(self) end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		getName = function() floor_unid_traps = floor_unid_traps + 1; error("TRAP") end,
		getDesc = function() floor_unid_traps = floor_unid_traps + 1; error("TRAP") end,
	}
	local floor = { floor_inscr, floor_ring, floor_unid }
	local actor = {
		name = "Hero",
		inven_def = { { short_name = "FINGER", name = "手指" } },
		inven = { FINGER = { worn = true, max = 2, [1] = worn_ring, [2] = worn_unid } },
		max_inscriptions = 3,
		inscriptions = { [1] = "INFUSION:_REGENERATION_1" },
		inscriptions_data = { ["INFUSION:_REGENERATION_1"] = { cooldown = 16, heal = 100, dur = 5 } },
		talents_def = { ["T_INFUSION:_REGENERATION_1"] = { name = "纹身：回复" } },
		getStat = function() return 20 end,
		getInven = function(self, id) return self.inven[id] end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	g.player = actor
	g.level = { map = { getObject = function(_, _, _, idx) return floor[idx] end } }

	local d = ShowPickupFloor.new("拾取", 5, 5, nil, function() end, nil, actor)
	g:registerDialog(d)

	-- Widened Enc. column on mobile (fixed >= 44px, NOT cramped 8%!)
	local enc_col = d.c_list.columns[#d.c_list.columns]
	check(enc_col and enc_col.display_prop == "encumberance" and (enc_col.width or 0) >= 44,
		"M-20: mobile ShowPickupFloor Enc. column widened >= 44px (got " .. tostring(enc_col and enc_col.width) .. ")")

	-- Floor inscription detail uses MobileCompare (full affixed name + delta compare, 0 getDesc trap)
	check(d.selected_obj == floor_inscr, "M-20: first floor item selected")
	local inscr_txt = simulateSdlFontDraw(tostring(d.list[1].desc))
	check(inscr_txt:find("灵能者的回复纹身", 1, true) ~= nil and inscr_txt:find("冷却 13(-3)", 1, true) ~= nil,
		"M-20: floor inscription uses MobileCompare detail + compare")

	-- Floor ring compares ONLY against identified worn_ring (skips worn_unid)
	d:select(d.list[2])
	check(floor_ring_cmp ~= nil and #floor_ring_cmp == 1 and floor_ring_cmp[1] == worn_ring,
		"M-20: floor ring compares only against identified worn ring")
	local ring_txt = simulateSdlFontDraw(tostring(d.list[2].desc))
	check(ring_txt:find("铜戒指", 1, true) ~= nil and not ring_txt:find("SECRET_WORN_RING", 1, true),
		"M-20: floor ring summary skips unidentified worn ring without SECRET leak")

	-- Unidentified floor item fails closed (0 traps, 0 SECRET)
	d:select(d.list[3])
	local unid_txt = simulateSdlFontDraw(tostring(d.list[3].desc))
	check(floor_unid_traps == 0 and unid_txt:find("粗糙的长剑", 1, true) ~= nil and not unid_txt:find("SECRET_FLOOR_ARTIFACT", 1, true),
		"M-20: unidentified floor item fails closed with 0 traps")

	-- Dynamic shrink/expand reflow: 1200x540 -> 320x240 -> 1200x540
	verifyDialogBounds(d, "ShowPickupFloor 1200x540")
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
	d:reclampToSafeArea()
	verifyDialogBounds(d, "ShowPickupFloor shrunk 320x240")
	check(d.selected_obj == floor_unid, "M-16: ShowPickupFloor preserves selection across shrink")
	mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
	d:reclampToSafeArea()
	verifyDialogBounds(d, "ShowPickupFloor expanded 1200x540")
	check(d.selected_obj == floor_unid, "M-16: ShowPickupFloor preserves selection across expand")

	-- R2-M2 + R1-N1: Enc. column dynamically fits header & "123.45" at 100%, 140%, 150%, 170% font scales and 1.5x density (including 360x240!)
	for _, spec in ipairs({
		{ fs = 100, dp = 1.0, w = 1200, h = 540 },
		{ fs = 140, dp = 1.0, w = 1200, h = 540 },
		{ fs = 170, dp = 1.0, w = 1200, h = 540 },
		{ fs = 140, dp = 1.5, w = 1200, h = 540 },
		{ fs = 150, dp = 1.5, w = 360,  h = 240 },
		{ fs = 170, dp = 1.5, w = 360,  h = 240 },
	}) do
		mock_safe = { x = 0, y = 0, w = spec.w, h = spec.h }; g.w, g.h = spec.w, spec.h
		mock_dp_scale = spec.dp
		setFontScale(spec.fs)
		local ds = ShowPickupFloor.new("拾取", 5, 5, nil, function() end, nil, actor)
		g:registerDialog(ds)
		verifyDialogBounds(ds, ("ShowPickupFloor %dx%d fs=%d%% dp=%.1f"):format(spec.w, spec.h, spec.fs, spec.dp))
		local ec = ds.c_list.columns[#ds.c_list.columns]
		local nc = nil
		for _, col in ipairs(ds.c_list.columns) do
			if col.display_prop == "sortname" then nc = col; break end
		end
		local need_w = math.max(ds.font:size(_t("Enc.")), ds.font:size("123.45"))
		check(ec and ec.display_prop == "encumberance" and (ec.width - 16) >= need_w,
			("R2-M2 (%dx%d fs=%d%% dp=%.1f): Enc. inner width %d >= needed %d"):format(spec.w, spec.h, spec.fs, spec.dp, (ec and ec.width or 0) - 16, need_w))
		check((ec and ec.width or 0) >= math.floor(util.dp(44)),
			("R1-N1 (%dx%d fs=%d%% dp=%.1f): Enc. width %d >= dp(44)=%d"):format(spec.w, spec.h, spec.fs, spec.dp, ec and ec.width or 0, math.floor(util.dp(44))))
		check(nc and (nc.width or 0) >= 48,
			("R2-M2 (%dx%d fs=%d%% dp=%.1f): Name col width %d >= 48"):format(spec.w, spec.h, spec.fs, spec.dp, nc and nc.width or 0))
	end
	mock_dp_scale = 1.0
	setFontScale(100)

	-- R1-M1: Standalone engine/dialogs/ShowPickupFloor populates c_desc across resize stages and stays fail-closed on unidentified
	do
		mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
		local eng_unid_traps = 0
		local eng_id = {
			name = "铁剑", type = "weapon", subtype = "longsword", encumber = 3,
			isIdentified = function() return true end,
			forAllStack = function(self, f) f(self) end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			getEntityFinalTexture = function() return makeMockTex(24, 24) end,
			toScreen = function() end,
			getName = function(self) return self.name end,
			getDesc = function() return tstring{ "引擎直连描述：铁剑" } end,
		}
		local eng_unid = {
			name = "SECRET_ENGINE_FLOOR", type = "weapon", subtype = "longsword", encumber = 3,
			isIdentified = function() return false end,
			getUnidentifiedName = function() return "粗糙长剑" end,
			forAllStack = function(self, f) f(self) end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			getEntityFinalTexture = function() return makeMockTex(24, 24) end,
			toScreen = function() end,
			getName = function() eng_unid_traps = eng_unid_traps + 1; error("TRAP") end,
			getDesc = function() eng_unid_traps = eng_unid_traps + 1; error("TRAP") end,
		}
		local eng_floor = { eng_id, eng_unid }
		g.level = { map = { getObject = function(_, _, _, idx) return eng_floor[idx] end } }
		local allow_id = true
		local picked_eng = {}
		local eng_d = EngineShowPickupFloor.new("拾取", 5, 5, function(o) return (o ~= eng_id) or allow_id end, function(o) picked_eng[#picked_eng + 1] = o end, nil, actor)
		g:registerDialog(eng_d)
		eng_d:select(eng_d.list[1])
		check(eng_d.c_desc.list ~= nil and #eng_d.c_desc.list > 0, "R1-M1: standalone engine ShowPickupFloor renders identified desc initially")
		mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
		eng_d:reclampToSafeArea()
		check(eng_d.c_desc.list ~= nil and #eng_d.c_desc.list > 0, "R1-M1: standalone engine ShowPickupFloor preserves identified desc after shrink")
		mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
		eng_d:reclampToSafeArea()
		check(eng_d.c_desc.list ~= nil and #eng_d.c_desc.list > 0, "R1-M1: standalone engine ShowPickupFloor preserves identified desc after expand")

		-- Unidentified item on standalone engine ShowPickupFloor stays fail-closed (0 traps, safe desc rendered)
		eng_d:select(eng_d.list[2])
		check(eng_unid_traps == 0 and eng_d.c_desc.list ~= nil and #eng_d.c_desc.list > 0,
			"R1-M1: standalone engine ShowPickupFloor unidentified fails closed with safe placeholder")

		-- R1-M2: When filter changes to reject previously selected object, neither reflow, Pickup button,
		-- direct use(), NOR KeyBind:receiveKey() keyboard shortcut can invoke action on the excluded object!
		eng_d:select(eng_d.list[1])
		check(eng_d.selected_obj == eng_id and not eng_d.b_mobile_pickup.disabled, "R1-M2 setup: eng_id selected")
		local stale_char = eng_d.list[1].char
		local stale_entry = eng_d.list[1]
		allow_id = false
		-- Test real KeyBind:receiveKey() BEFORE reflow (while stale_char is still mapped in self.list.chars)
		eng_d.key:receiveKey(0, false, false, false, false, stale_char, false)
		check(#picked_eng == 0, "R1-M2: KeyBind:receiveKey() shortcut refuses filtered-out object")
		-- Test direct use(stale_entry) boundary guard
		check(eng_d:use(stale_entry) == false and #picked_eng == 0, "R1-M2: direct use() refuses filtered-out object")
		-- Test reflow clears filtered-out selection and disables Pickup
		allow_id = true
		eng_d:generateList()
		eng_d:select(eng_d.list[1])
		allow_id = false
		mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
		eng_d:reclampToSafeArea()
		check(eng_d.selected_obj == nil and eng_d.b_mobile_pickup.disabled == true,
			"R1-M2: reflow clears filtered-out object and disables Pickup")
		check(eng_d:mobilePickupSelected() == false and #picked_eng == 0,
			"R1-M2: Pickup cannot invoke action for filtered-out object")
		mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
	end

	-- Desktop ShowPickupFloor remains 100% untouched
	mock_mobile = false
	local desk_floor = { floor_ring }
	g.level = { map = { getObject = function(_, _, _, idx) return desk_floor[idx] end } }
	local d_desk = ShowPickupFloor.new("Pickup", 5, 5, nil, function() end, nil, actor)
	check(d_desk.is_mobile == false and #d_desk.c_list.columns == 5, "M-20 desktop: ShowPickupFloor keeps 5 desktop columns")
	mock_mobile = true
end

-- =========================================================================
-- 5. M-24: ShowInventory & ShowEquipment 1200x540 -> 320x240 -> 1200x540 Reflow + MobileCompare
-- =========================================================================
do
	local g = resetGame(1200, 540, 1.0, "zh_hans", 140)
	local unid_traps = 0
	local ring_worn_1 = {
		name = "红宝石戒指", type = "jewelry", subtype = "ring", encumber = 0.1,
		isIdentified = function() return true end,
		wornInven = function() return "FINGER" end,
		getName = function(self) return self.name end,
		getShortName = function(self) return "红宝石" end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		getDesc = function() return tstring{ "红宝石戒指属性" } end,
	}
	local ring_worn_2_unid = {
		name = "SECRET_EQUIPPED_RING", type = "jewelry", subtype = "ring", encumber = 0.1,
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "神秘戒指" end,
		wornInven = function() return "FINGER" end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		getName = function() unid_traps = unid_traps + 1; error("TRAP") end,
		getDesc = function() unid_traps = unid_traps + 1; error("TRAP") end,
	}
	local bag_unid = {
		name = "SECRET_BAG_SWORD", type = "weapon", subtype = "longsword", encumber = 3,
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "锈剑" end,
		forAllStack = function(self, f) f(self) end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		getName = function() unid_traps = unid_traps + 1; error("TRAP") end,
		getDesc = function() unid_traps = unid_traps + 1; error("TRAP") end,
	}
	local bag_inscr = {
		name = "灵能者的回复纹身", type = "scroll", subtype = "infusion", encumber = 0.1,
		isIdentified = function() return true end,
		inscription_talent = "INFUSION:_REGENERATION",
		inscription_data = { cooldown = 13, heal = 112, dur = 5 },
		forAllStack = function(self, f) f(self) end,
		getDisplayColor = function() return { 0, 255, 128 }, "#00FF80#" end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		toScreen = function() end,
		getName = function(self, opts)
			if not opts or not opts.no_add_name then error("TRAP: unsafe bag getName") end
			if opts.do_color then return "#00FF80#" .. self.name .. "#LAST#" end
			return self.name
		end,
		getDesc = function() error("TRAP: bag inscription getDesc") end,
	}
	local bag_inv = { bag_inscr, bag_unid }
	local finger_inv = { name = 2, worn = true, max = 2, [1] = ring_worn_1, [2] = ring_worn_2_unid }
	local actor = {
		name = "Hero",
		INVEN_INVEN = 1,
		INVEN_FINGER = 2,
		off_weapon_slots = false,
		inven_def = {
			[1] = { short_name = "INVEN", name = "背包" },
			[2] = { short_name = "FINGER", name = "手指", is_worn = true, max = 2, infos = {} },
		},
		inven = { [1] = bag_inv, INVEN = bag_inv, FINGER = finger_inv, [2] = finger_inv },
		equipdoll = "default",
		equipdolls = {
			default = {
				w = 48, h = 48, itemframe = "ui/equipdoll/itemframe48.png",
				itemframe_sel = "ui/equipdoll/itemframe-sel48.png",
				ix = 3, iy = 3, iw = 42, ih = 42,
				doll_x = 116, doll_y = 168 + 64, doll_w = 128, doll_h = 128,
				list = {
					FINGER = { { weight = 1, x = 48, y = 48 }, { weight = 2, x = 48, y = 120 } },
				},
			},
		},
		getInven = function(self, id) return self.inven[id] or self.inven[1] end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
		getStat = function() return 20 end,
		toScreen = function() end,
	}
	g.player = actor

	-- 5a. ShowInventory: 1200x540 -> 320x240 -> 1200x540
	local inv_d = ShowInventory.new("选择物品", bag_inv, nil, function() end, actor)
	g:registerDialog(inv_d)
	verifyDialogBounds(inv_d, "ShowInventory 1200x540")
	-- Check bag inscription and unidentified item safety (look up by object identity after ListColumns sort)
	local entry_inscr, entry_unid = nil, nil
	for _, it in ipairs(inv_d.c_inven.inven_list or {}) do
		if it.object == bag_inscr then entry_inscr = it end
		if it.object == bag_unid then entry_unid = it end
	end
	check(entry_inscr ~= nil and entry_unid ~= nil, "M-24 ShowInventory: both items listed")
	inv_d:select(entry_unid, true)
	check(unid_traps == 0, "M-24 ShowInventory: unidentified item triggers 0 getDesc/getName traps")
	inv_d:select(entry_inscr, true)
	check(simulateSdlFontDraw(tostring(inv_d.cur_item.desc)):find("灵能者的回复纹身", 1, true) ~= nil,
		"M-24 ShowInventory: renders inscription with full affixed name")

	mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
	inv_d:reclampToSafeArea()
	verifyDialogBounds(inv_d, "ShowInventory shrunk 320x240")
	check(inv_d.cur_item and inv_d.cur_item.object == bag_inscr, "M-24 ShowInventory: preserves selection on shrink")

	mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
	inv_d:reclampToSafeArea()
	verifyDialogBounds(inv_d, "ShowInventory expanded 1200x540")
	check(inv_d.cur_item and inv_d.cur_item.object == bag_inscr, "M-24 ShowInventory: preserves selection on expand")

	-- 5b. ShowEquipment: 1200x540 -> 320x240 -> 1200x540 + safe unidentified read
	local eq_d = ShowEquipment.new("选择装备", actor, nil, function() end)
	g:registerDialog(eq_d)
	verifyDialogBounds(eq_d, "ShowEquipment 1200x540")
	eq_d:select({ item = 2, inven = finger_inv, object = ring_worn_2_unid }, true)
	check(unid_traps == 0, "M-24 ShowEquipment: unidentified worn item triggers 0 getDesc/getName traps")
	eq_d:select({ item = 1, inven = finger_inv, object = ring_worn_1 }, true)

	mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
	eq_d:reclampToSafeArea()
	verifyDialogBounds(eq_d, "ShowEquipment shrunk 320x240")
	check(eq_d.cur_item and eq_d.cur_item.object == ring_worn_1, "M-24 ShowEquipment: preserves selection on shrink")

	mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
	eq_d:reclampToSafeArea()
	verifyDialogBounds(eq_d, "ShowEquipment expanded 1200x540")
	check(eq_d.cur_item and eq_d.cur_item.object == ring_worn_1, "M-24 ShowEquipment: preserves selection on expand")

	-- R2-N2: Narrow tab fallback uses "主套"/"副套" (never "主手"/"副手")
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
	eq_d:reclampToSafeArea()
	if eq_d.c_main_set and eq_d.c_main_set.title then
		check(eq_d.c_main_set.title ~= "主手" and eq_d.c_off_set.title ~= "副手",
			("R2-N2: narrow equipment tabs do not conflate weapon sets with hands (%s / %s)"):format(
				tostring(eq_d.c_main_set.title), tostring(eq_d.c_off_set.title)))
	end

	-- R1-M3: ShowEquipment reflow MUST NOT restore a filtered-out slot and MUST NOT invoke action for it
	mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
	local allow_ring1 = true
	local eq_actions = {}
	local eq_filt = ShowEquipment.new("选择装备", actor, function(o)
		if o == ring_worn_1 then return allow_ring1 end
		return false
	end, function(o) eq_actions[#eq_actions + 1] = o end)
	g:registerDialog(eq_filt)
	check(eq_filt.cur_item and eq_filt.cur_item.object == ring_worn_1 and not eq_filt.b_mobile_select.disabled,
		"R1-M3 setup: allowed ring_worn_1 selected")
	allow_ring1 = false
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }; g.w, g.h = 320, 240
	eq_filt:reclampToSafeArea()
	check(eq_filt.cur_item == nil and eq_filt.b_mobile_select.disabled == true,
		"R1-M3: ShowEquipment reflow rejects filtered-out slot and disables Select")
	eq_filt:use({ item = 1, inven = finger_inv, object = ring_worn_1 })
	check(#eq_actions == 0, "R1-M3: ShowEquipment use() refuses filtered-out object")
	mock_safe = { x = 0, y = 0, w = 1200, h = 540 }; g.w, g.h = 1200, 540
end

-- =========================================================================
-- 6. M-21: MobileInspectCard Unified Button + MobileMonsterInfo Classic zh_hans Polish
-- =========================================================================
do
	local g = resetGame(800, 440, 1.0, "zh_hans", 100)
	local bear = {
		__is_actor = true,
		name = "棕熊",
		type = "animal", subtype = "bear",
		rank = 2, level = 6,
		life = 120, max_life = 150, life_regen = 0.5,
		x = 6, y = 5, dead = false,
		inven = {},
		combat = { dam = 14 },
		getName = function(self) return self.name end,
		isUnarmed = function() return true end,
		TextRank = function() return "normal", "#ANTIQUE_WHITE#" end,
		getCombatStats = function(_, kind)
			if kind == "barehand" then return { dmg = 14, atk = 8, archery = false } end
			return nil
		end,
		combatArmor = function() return 4 end,
		combatArmorHardiness = function() return 30 end,
		combatDefense = function() return 6 end,
	}
	local player = {
		x = 5, y = 5, dead = false,
		reactionToward = function() return -100 end,
		canSee = function() return true end,
		canSeeNoCache = function() return true end,
	}
	g.player = player
	local map = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
	}, {
		__call = function(_, tx, ty, layer)
			if tx == 6 and ty == 5 and layer == Map.ACTOR then return bear end
			return nil
		end,
	})
	g.level = { map = map }

	-- Standalone formatClassicTooltipText keeps Name, Rank, Level, Distance AND uses 生命: & 徒手伤害:
	local model = MobileMonsterInfo.buildModel(bear, { viewer = player, tx = 6, ty = 5 })
	local standalone_zh = MobileMonsterInfo.stripColorCodes(MobileMonsterInfo.formatClassicTooltipText(model))
	check(standalone_zh:find("棕熊", 1, true) ~= nil, "M-21 standalone (zh): keeps actor name")
	check(standalone_zh:find("阶位:", 1, true) ~= nil and standalone_zh:find("等级:", 1, true) ~= nil,
		"M-21 standalone (zh): keeps Rank & Level")
	check(standalone_zh:find("距离: 1", 1, true) ~= nil, "M-21 standalone (zh): keeps Distance")
	check(standalone_zh:find("生命: 120/150", 1, true) ~= nil and standalone_zh:find("HP:", 1, true) == nil,
		"M-21 (zh): uses '生命:' instead of mixed 'HP:'")
	check(standalone_zh:find("徒手伤害: 14", 1, true) ~= nil and standalone_zh:find("徒手 伤害:", 1, true) == nil,
		"M-21 (zh): trims extra space in '徒手伤害:'")

	-- MobileInspectCard Classic & Tactical modes unify button label to '完整面板' / 'Full Sheet'
	for _, style in ipairs({ "classic", "tactical" }) do
		config.settings.tome.mobile_inspect_style = style
		for _, loc in ipairs({ "zh_hans", "en_US" }) do
			setLocale(loc)
			local card = MobileInspectCard.new(100, 200, 6, 5, { safe = mock_safe })
			local want_lbl = (loc == "zh_hans") and "完整面板" or "Full Sheet"
			local has_btn = false
			for _, b in ipairs(card.action_buttons or {}) do
				if b.text == want_lbl then has_btn = true end
			end
			check(has_btn, ("M-21 (%s/%s): unified inspect button is %q"):format(style, loc, want_lbl))
			if style == "classic" and loc == "zh_hans" then
				local body_p = MobileMonsterInfo.stripColorCodes(card._classic_text or "")
				check(body_p:find("棕熊", 1, true) == nil and body_p:find("阶位:", 1, true) == nil and body_p:find("距离:", 1, true) == nil,
					"M-21 classic card (zh): omits redundant title/rank/level/distance already in card title")
				check(body_p:find("生命: 120/150", 1, true) ~= nil and body_p:find("徒手伤害: 14", 1, true) ~= nil,
					"M-21 classic card (zh): preserves 生命: and 徒手伤害: in card body")
			end
		end
	end
end

check(rng_calls == 0, "Batch 110: ZERO RNG calls across all checks")

io.write(("Batch 110 store/bag/monster tests: %d passed, %d failed\n"):format(passed, failed))
if failed > 0 then os.exit(1) end
