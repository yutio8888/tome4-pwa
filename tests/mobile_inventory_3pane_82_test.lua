-- Batch 82 regression & 3-pane mobile ShowEquipInven verification suite (pure Lua, real production modules):
--   1. Full 3-pane layout geometry matrix across:
--      640x360, 720x360, 800x400, 800x440, 960x440, 1371x617 (1080p@3x HiDPI, dp=1.71),
--      1280x720, 1280x800 (dp=1 & dp=2) x {en_US, zh_hans}, using REAL ToME4 15-slot
--      default equipdoll (+ tinkers, PSIONIC_FOCUS, QUIVER) and alchemist_golem (GEM):
--      - _mobile_three_pane == true, _mobile_panes = { doll, middle, detail }
--      - c_doll and c_inven visible simultaneously (zero tab switching needed!)
--      - 0 overlap across all siblings AND every EquipDollFrame slot strictly within left Doll pane!
--      - High visible backpack row counts (reclaimed top tab row: >=6 on 640x360, >=7 on 800x400/1080p@3x, >=8 on 800x440/960x440/1280x800)
--      - Real d:toScreen() succeeds in BOTH "bag" and "equipped" middle modes.
--   2. Ultra-narrow 2-pane fallback (320x240, 420x300, 440x400):
--      - _mobile_three_pane == false, 3 view tabs + 0 overlap + compact_short_names=true + real d:toScreen().
--   3. Real Mouse:receiveMouse click routing on BOTH c_doll (occupied & empty slots) AND c_inven Row #1
--      in the SAME screen without switching tabs; Equipped toggle swaps middle pane while keeping c_doll visible;
--      c_inven:switchTab returns middle pane to "bag".
--   4. EquipDoll / EquipDollFrame compact_short_names=true:
--      - Renders item short names via drawItemShortName with compact font
--      - Caps long 4-ego Chinese affixes strictly to <= 2 lines with UTF-8/#COLOR#-safe ".." truncation
--      - Clamps ALL rendered affix text X & backdrop quads strictly inside EquipDoll horizontal bounds
--        (zero bleed from left/right edge slots into Middle Backpack pane!)
--      - Fail-closed anti-spoiler on unidentified, missing-isIdentified, and throwing-isIdentified items
--      - Backward compatibility for opt-in no_short_names=true & 100% untouched desktop mode.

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
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

_G.print = function() end
_G.forceprint = function() end
_G.profile = { auth = false, hash_valid = false }
_G.__uids = {}
_G._t = function(s) return s end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:toString() return self end
function string:toTString() return tstring{ self } end
function string:tformat(...) return self:format(...) end
function string:splitLines(max_w, font)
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
			extractLines = function(self) return { self } end,
			makeTexture = function(self, font, max_w) return font:draw(self:toString(), max_w) end,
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
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 80, b = 80 },
	LIGHT_BLUE = { r = 100, g = 160, b = 255 },
	AQUAMARINE = { r = 127, g = 255, b = 212 },
	simple = function(c) return { c.r, c.g, c.b } end,
}
_G.config = {
	settings = {
		locale = "en_US",
		cheat = false,
		mobile_ui = true,
		tome = { ui_theme3 = "metal" },
	},
}
package.loaded["config"] = _G.config

local mock_mobile = true
local mock_dp_scale = 1.0
local mock_safe = { x = 0, y = 0, w = 800, h = 400 }
local draw_quads = {}
local text_screen_draws = {}
local font_draw_log = {}

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_mobile end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	dp = function(v) return v * mock_dp_scale end,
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
	scroll = function(sel, scroll, max_display)
		if sel < scroll then return sel end
		if sel > scroll + max_display - 1 then return sel - max_display + 1 end
		return scroll
	end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	lerp = function(a, b, t) return a + (b - a) * t end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	clipOffset = function() return 0, 0, 0, 0 end,
	clipTexture = function() end,
}

-- UTF-8 aware glyph counter for realistic CJK + ASCII font wrapping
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

local function isValidUtf8(s)
	local i, n = 1, #s
	while i <= n do
		local b = s:byte(i)
		if b < 0x80 then
			i = i + 1
		elseif b >= 0xC2 and b <= 0xDF then
			if i + 1 > n then return false end
			local b2 = s:byte(i + 1)
			if b2 < 0x80 or b2 > 0xBF then return false end
			i = i + 2
		elseif b >= 0xE0 and b <= 0xEF then
			if i + 2 > n then return false end
			local b2, b3 = s:byte(i + 1), s:byte(i + 2)
			if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
			i = i + 3
		elseif b >= 0xF0 and b <= 0xF4 then
			if i + 3 > n then return false end
			local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
			if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
			i = i + 4
		else
			return false
		end
	end
	return true
end

local function makeFont(path, sz)
	sz = sz or 14
	local ascii_w = math.max(5, math.floor(sz * 0.55))
	local cjk_w = math.max(8, math.floor(sz * 0.95))
	local lh = math.max(11, math.floor(sz * 1.22))
	local function measureChars(chars)
		local w = 0
		for i = 1, #chars do
			w = w + ((#chars[i] > 1) and cjk_w or ascii_w)
		end
		return w
	end
	return {
		_path = path, _size = sz,
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		size = function(_, s)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			return measureChars(splitUtf8Chars(clean)), lh
		end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			font_draw_log[#font_draw_log + 1] = { text = str, font_sz = sz, max_w = max_w }
			local clean = str:gsub("#[^#]*#", "")
			local limit_w = math.max(cjk_w, max_w or 400)
			local lines = {}
			local mw = 0
			for para in (clean .. "\n"):gmatch("(.-)\n") do
				local chars = splitUtf8Chars(para)
				if #chars == 0 then
					local tex = {
						toScreenFull = function(_, dx, dy, dw, dh)
							text_screen_draws[#text_screen_draws + 1] = { text = "", x = dx, y = dy, w = dw, h = dh, font_sz = sz }
						end,
						toScreenPrecise = function() end,
					}
					lines[#lines + 1] = { w = 1, realw = 1, h = lh, _tex = tex, _tex_w = 1, _tex_h = lh, _dduids = {} }
				else
					local cur, cur_w = {}, 0
					for idx = 1, #chars do
						local ch = chars[idx]
						local cw = (#ch > 1) and cjk_w or ascii_w
						if #cur > 0 and cur_w + cw > limit_w then
							local chunk = table.concat(cur)
							local tw = cur_w
							if tw > mw then mw = tw end
							local tex = {
								toScreenFull = function(_, dx, dy, dw, dh)
									text_screen_draws[#text_screen_draws + 1] = { text = chunk, x = dx, y = dy, w = dw, h = dh, font_sz = sz }
								end,
								toScreenPrecise = function() end,
							}
							lines[#lines + 1] = { w = tw, realw = tw, h = lh, _tex = tex, _tex_w = math.max(1, tw), _tex_h = lh, _dduids = {} }
							cur, cur_w = { ch }, cw
						else
							cur[#cur + 1] = ch
							cur_w = cur_w + cw
						end
					end
					if #cur > 0 then
						local chunk = table.concat(cur)
						local tw = cur_w
						if tw > mw then mw = tw end
						local tex = {
							toScreenFull = function(_, dx, dy, dw, dh)
								text_screen_draws[#text_screen_draws + 1] = { text = chunk, x = dx, y = dy, w = dw, h = dh, font_sz = sz }
							end,
							toScreenPrecise = function() end,
						}
						lines[#lines + 1] = { w = tw, realw = tw, h = lh, _tex = tex, _tex_w = math.max(1, tw), _tex_h = lh, _dduids = {} }
					end
				end
			end
			if #lines == 0 then
				local tex = { toScreenFull = function() end, toScreenPrecise = function() end }
				lines[1] = { w = 1, realw = 1, h = lh, _tex = tex, _tex_w = 1, _tex_h = lh, _dduids = {} }
			end
			return lines, #lines, mw
		end,
	}
end

_G.core = {
	display = {
		size = function() return mock_safe.w, mock_safe.h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		newFont = function(path, sz) return makeFont(path, sz) end,
		newSurface = function(w, h)
			return {
				w = w, h = h,
				erase = function() end,
				glTexture = function() return { toScreenFull = function() end, toScreenPrecise = function() end }, w, h end,
			}
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
		FBOActive = function() return true end,
	},
	game = { getTime = function() return 1000 end },
	key = { set_current_handler = function() end, modState = function() return false end, setTextInput = function() return true end },
	mouse = { set_current_handler = function() end, setTouchMouseEvents = function() return true end, get = function() return 0, 0, 0 end },
}
_G.fs = { exists = function() return false end }

require "engine.class"
local FontPackage = require "engine.FontPackage"
FontPackage.getFont = function() return "/data/font/chinese.ttf", math.ceil(14 * mock_dp_scale) end

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local Base = require "engine.ui.Base"
Base.ui_conf = { metal = { frame_shadow = { x = 0, y = 0, a = 0 }, frame_ox1 = -8, frame_ox2 = 8, frame_oy1 = -8, frame_oy2 = 8 } }
Base.getUITexture = function()
	return { w = 8, h = 16, tw = 8, th = 16, t = { toScreenFull = function() end, toScreenPrecise = function() end } }
end
Base.makeFrame = function(_, _, w, h, iw, ih)
	local fw = w or ((iw or 20) + 8)
	local fh = h or ((ih or 20) + 8)
	local b = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 }
	return { w = fw, h = fh, a = 1, b1=b, b2=b, b3=b, b4=b, b5=b, b6=b, b7=b, b8=b, b9=b }
end
Base.drawFrame = function() end
Base.textureToScreen = function() end
Base.sound = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	local cw = (type(w) == "number" and w > 0) and math.min(tw, w) or tw
	return { w = cw, h = th, tw = math.max(1, cw), th = math.max(1, th), t = { toScreenFull = function() end } }
end
Base.font = makeFont("/data/font/chinese.ttf", 14)
Base.font_h = Base.font:lineSkip()
Base.font_bold = Base.font
Base.font_bold_h = Base.font_h
Base.font_mono = Base.font
Base.font_mono_w = Base.font:size(" ")
Base.font_mono_h = Base.font_h

package.loaded["engine.Tiles"] = {
	loadImage = function()
		return {
			getSize = function() return 32, 32 end,
			glTexture = function() return { toScreenFull = function() end, toScreenPrecise = function() end }, 32, 32 end,
		}
	end,
}
_G.engine = _G.engine or {}
_G.engine.interface = { PlayerHotkeys = { bindAllHotkeys = function() end } }

local Dialog = require "engine.ui.Dialog"
Dialog.font = Base.font
Dialog.font_h = Base.font_h
Dialog.font_bold = Base.font_bold
Dialog.font_bold_h = Base.font_bold_h

package.loaded["engine.dialogs.GetQuantity"] = { new = function() return {} end }
package.loaded["engine.dialogs.GetText"] = { new = function() return {} end }

local Inventory = require "engine.ui.Inventory"
local EquipDoll = require "engine.ui.EquipDoll"
local ShowEquipInven = require "mod.dialogs.ShowEquipInven"

local function resetGame(w, h)
	mock_safe = { x = 0, y = 0, w = w or 800, h = h or 400 }
	_G.game = {
		w = mock_safe.w, h = mock_safe.h, turn = 100,
		dialogs = {},
		key = KeyBind.new(),
		mouse = Mouse.new(),
		tooltip = { locked = false, empty = true, w = 200, erase = function() end },
		party = { countInventoryAble = function() return 1 end },
		onTickEnd = function(_, fn) fn() end,
		log = function() end,
		tooltipDisplayAtMap = function() end,
		getPlayer = function(self) return self.player end,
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
			if d.unload then d:unload() end
		end,
		hasDialog = function(self, d) return self.dialogs[d] == true end,
	}
end

local function makeObj(name, opts)
	opts = opts or {}
	return {
		name = name,
		short_name = opts.short_name,
		unid_name = opts.unid_name or ("unidentified " .. name),
		identified = (opts.identified ~= false),
		type = opts.type or "weapon",
		subtype = opts.subtype or "longsword",
		encumber = opts.encumber or 2,
		__transmo = opts.transmo or false,
		wielded = opts.wielded or false,
		is_tinker = opts.is_tinker or false,
		tinkered = opts.tinkered or false,
		_tinker = opts.attached_tinker,
		color = opts.color or { 255, 215, 0 },
		isIdentified = opts.isIdentified or function(self) return self.identified end,
		getUnidentifiedName = opts.getUnidentifiedName,
		getName = function(self, t)
			if (t and t.force_id) or self.identified then return self.name end
			return self.unid_name
		end,
		getShortName = function(self, t)
			if (t and t.force_id) or self.identified then return self.short_name or self.name end
			return self.unid_name
		end,
		getDisplayColor = function(self) return self.color end,
		getNumber = function() return opts.count or 1 end,
		wornInven = function() return opts.slot end,
		canUseObject = function() return opts.usable == true end,
		getTinker = function(self) return self._tinker end,
		forAllStack = function(self, fn) fn(self) end,
		getDesc = function(self, name_param, compare_with)
			local tag = (name_param and name_param.force_compare and compare_with and #compare_with > 0) and "COMPARED" or "RAW"
			return tstring{ self:getName() .. " [" .. tag .. "]" }
		end,
		getEntityFinalTexture = function()
			return { toScreenPrecise = function() end }
		end,
		toScreen = function() end,
	}
end

-- Exact ToME4 default + alchemist_golem equipdolls from game/modules/tome/load.lua!
local REAL_EQUIPDOLLS = {
	default = {
		w=48, h=48, itemframe="ui/equipdoll/itemframe48.png", itemframe_sel="ui/equipdoll/itemframe-sel48.png",
		ix=3, iy=3, iw=42, ih=42, doll_x=116, doll_y=168+64, doll_w=128, doll_h=128,
		list={
			PSIONIC_FOCUS = {{weight=1, x=48, y=48, subshift="left"}},
			MAINHAND = {{weight=2, x=48, y=120, subshift="left"}},
			OFFHAND = {{weight=3, x=48, y=192, subshift="left"}},
			BODY = {{weight=4, x=48, y=264, subshift="left"}},
			QUIVER = {{weight=5, x=48, y=336, subshift="left"}},
			FINGER = {{weight=6, x=48, y=408, subshift="left"}, {weight=7, x=124, y=408, text="bottom", subshift="left"}},
			LITE = {{weight=8, x=188, y=408, subshift="right"}},
			TOOL = {{weight=9, x=264, y=408, subshift="right", text="bottom"}},
			FEET = {{weight=10, x=264, y=336}},
			BELT = {{weight=11, x=264, y=264}},
			HANDS = {{weight=12, x=264, y=192}},
			CLOAK = {{weight=13, x=264, y=120}},
			NECK = {{weight=14, x=235, y=48, subshift="right", text="topright"}},
			HEAD = {{weight=15, x=150, y=35, subshift="left", text="bottom"}},
		},
	},
	alchemist_golem = {
		w=48, h=48, itemframe="ui/equipdoll/itemframe48.png", itemframe_sel="ui/equipdoll/itemframe-sel48.png",
		ix=3, iy=3, iw=42, ih=42, doll_x=116, doll_y=168+64, doll_w=128, doll_h=128,
		list={
			MAINHAND = {{weight=1, x=48, y=120}},
			OFFHAND = {{weight=2, x=48, y=192}},
			BODY = {{weight=3, x=48, y=264}},
			GEM = {{weight=4, x=264, y=120}, {weight=5, x=264, y=192}},
		},
	},
}

local function makeTabs()
	return {
		{ image = "w.png", kind = "weapons", desc = "Weapons", filter = function(o) return not o.__transmo and o.type == "weapon" end },
		{ image = "a.png", kind = "armors", desc = "Armors", filter = function(o) return not o.__transmo and o.type == "armor" end },
		{ image = "j.png", kind = "jewelry", desc = "Jewelry", filter = function(o) return not o.__transmo and o.type == "jewelry" end },
		{ image = "g.png", kind = "gems", desc = "Gems", filter = function(o) return not o.__transmo and o.type == "gem" end },
		{ image = "i.png", kind = "inscriptions", desc = "Inscriptions", filter = function(o) return not o.__transmo and o.type == "scroll" end },
		{ image = "m.png", kind = "misc", desc = "Misc", filter = "others" },
		{ image = "q.png", kind = "quests", desc = "Quests", filter = function(o) return not o.__transmo and (o.plot or o.quest) end },
		{ image = "t.png", kind = "transmo", desc = "Transmo Chest", filter = function(o) return o.__transmo end },
		{ image = "all.png", kind = "all", desc = "All", filter = "all" },
	}
end

local function makeFullActor(opts)
	opts = opts or {}
	local tinker = makeObj("Focus Lens", { is_tinker = true, tinkered = true, wielded = true, type = "tinker" })
	local main_sword = makeObj("龙血的暴风之雷霆炽焰陨铁大剑", {
		short_name = "#LIGHT_BLUE#龙血的暴风之雷霆炽焰陨铁大剑#LAST#",
		slot = "MAINHAND", type = "weapon", wielded = true, attached_tinker = tinker,
	})
	local cloak = makeObj("虚空行者的阴影抗性奥术斗篷", {
		short_name = "#GOLD#虚空行者的阴影抗性奥术斗篷#LAST#",
		slot = "CLOAK", type = "armor", wielded = true,
	})
	local head = makeObj("秘银守卫之头盔", {
		short_name = "#LIGHT_GREEN#秘银守卫之头盔#LAST#",
		slot = "HEAD", type = "armor", wielded = true,
	})
	local ring1 = makeObj("Ring of Power", { slot = "FINGER", type = "jewelry", wielded = true })
	local psi = makeObj("Mindstar of Clarity", { slot = "PSIONIC_FOCUS", type = "weapon", wielded = true })
	local quiver = makeObj("Stralite Arrows", { slot = "QUIVER", type = "ammo", wielded = true })
	local gem1 = makeObj("Bloodstone", { slot = "GEM", type = "gem", wielded = true })

	local bag_items = {
		makeObj("Copper Ring", { slot = "FINGER", type = "jewelry", encumber = 0.5 }),
		makeObj("Iron Greatsword", { slot = "MAINHAND", type = "weapon", encumber = 7 }),
		makeObj("Dwarven Axe", { slot = "MAINHAND", type = "weapon", transmo = true, encumber = 5 }),
		makeObj("Steel Boots", { slot = "FEET", type = "armor", encumber = 4 }),
		makeObj("Ruby Gem", { type = "gem", encumber = 0.2 }),
		makeObj("Healing Infusion", { type = "scroll", usable = true, encumber = 0.1 }),
		makeObj("Voratun Dagger", { slot = "MAINHAND", type = "weapon", encumber = 1.5 }),
		makeObj("Silk Cloak", { slot = "CLOAK", type = "armor", encumber = 1 }),
	}

	local slot_names = {
		"INVEN", "PSIONIC_FOCUS", "MAINHAND", "OFFHAND", "BODY", "QUIVER",
		"FINGER", "LITE", "TOOL", "FEET", "BELT", "HANDS", "CLOAK", "NECK", "HEAD", "GEM", "QS_MAINHAND",
	}
	local inven_def = {}
	local inven = {}
	for i, sname in ipairs(slot_names) do
		local is_worn = (sname ~= "INVEN")
		local max_s = (sname == "FINGER" or sname == "GEM") and 2 or (sname == "INVEN" and 30 or 1)
		inven_def[i] = { short_name = sname, name = sname:gsub("_", " "):lower():capitalize(), is_worn = is_worn, infos = { equipdoll_back = "empty.png" } }
		inven_def[sname] = inven_def[i]
		inven[i] = { worn = is_worn, id = i, name = sname, max = max_s }
	end
	for i, o in ipairs(bag_items) do inven[1][i] = o end
	inven[2][1] = psi
	inven[3][1] = main_sword
	inven[6][1] = quiver
	inven[7][1] = ring1 -- FINGER #1 occupied, FINGER #2 intentionally EMPTY!
	inven[13][1] = cloak
	inven[15][1] = head
	inven[16][1] = gem1

	local actor = {
		name = "Hero",
		player = true,
		INVEN_INVEN = 1,
		off_weapon_slots = false,
		hotkey = {},
		nb_hotkey_pages = 1,
		hotkey_page = 1,
		equipdoll = opts.equipdoll or "default",
		equipdolls = REAL_EQUIPDOLLS,
		inven_def = inven_def,
		inven = inven,
		toScreen = function() end,
		getName = function(self) return self.name end,
		getInven = function(self, id)
			if type(id) == "table" then return id end
			if type(id) == "string" then
				local def = self.inven_def[id]
				if def then
					for idx = 1, #self.inven_def do
						if self.inven_def[idx] == def then return self.inven[idx] end
					end
				end
			end
			return self.inven[id]
		end,
		attr = function(_, k)
			if k == "has_transmo" or k == "can_tinker" then return true end
			return nil
		end,
		transmoFilter = function() return true end,
		transmoGetWord = function() return "transmogrify" end,
		getEncumbrance = function() return 28 end,
		getMaxEncumbrance = function() return 100 end,
		doWear = function() end,
		doTakeoff = function() end,
		checkEncumbrance = function() end,
		sortInven = function() end,
	}
	if opts.no_quick_switch ~= true then
		actor.quickSwitchWeapons = function(self)
			self.off_weapon_slots = not self.off_weapon_slots
		end
	end
	return actor, {
		main_sword = main_sword, cloak = cloak, head = head, ring1 = ring1,
		psi = psi, quiver = quiver, bag_items = bag_items,
	}
end

local function assertStrictGeometry(d, label, cfg)
	if d.reclampToSafeArea then d:reclampToSafeArea() end
	check(d.w <= cfg[1] and d.h <= cfg[2],
		("%s fits %dx%d dp=%.2f (got %dx%d)"):format(label, cfg[1], cfg[2], cfg[3], d.w, d.h))
	local vis = {}
	local ix, iy = d.ix or 0, d.iy or 0
	for _, u in ipairs(d.uis or {}) do
		if u.ui and not u.hidden and not u.ui.hide then
			local ux, uy = u.x or 0, u.y or 0
			local uw, uh = u.ui.w or 0, u.ui.h or 0
			check(ux >= ix - 1 and uy >= iy - 1,
				("%s child (%d,%d) >= (%d,%d) at %dx%d dp=%.2f"):format(label, ux, uy, ix, iy, cfg[1], cfg[2], cfg[3]))
			check(ux + uw <= ix + d.iw + 1,
				("%s child right %d <= %d at %dx%d dp=%.2f"):format(label, ux + uw, ix + d.iw, cfg[1], cfg[2], cfg[3]))
			check(uy + uh <= iy + d.ih + 1,
				("%s child bottom %d <= %d at %dx%d dp=%.2f"):format(label, uy + uh, iy + d.ih, cfg[1], cfg[2], cfg[3]))
			vis[#vis + 1] = { x = ux, y = uy, w = uw, h = uh }
		end
	end
	for i = 1, #vis do
		for j = i + 1, #vis do
			local a, b = vis[i], vis[j]
			local ox = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
			local oy = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
			check(ox <= 0 or oy <= 0,
				("%s siblings #%d & #%d overlap (ox=%d, oy=%d) at %dx%d dp=%.2f"):format(label, i, j, ox, oy, cfg[1], cfg[2], cfg[3]))
		end
	end
	-- Verify every single EquipDollFrame slot (main + tinker) fits strictly inside the left Doll pane!
	if d._mobile_three_pane and d.c_doll and d.c_doll.uis then
		local doll_u = d.ui_by_ui[d.c_doll]
		local dpane = d._mobile_panes.doll
		for si, su in ipairs(d.c_doll.uis) do
			local sx = (doll_u.x - ix) + su.x
			local sy = (doll_u.y - iy) + su.y
			local sw, sh = su.ui.w or 0, su.ui.h or 0
			check(sx >= dpane.x and sx + sw <= dpane.x + dpane.w + 1,
				("%s doll slot #%d x[%d..%d] inside doll pane [%d..%d]"):format(label, si, sx, sx + sw, dpane.x, dpane.x + dpane.w))
			check(sy >= dpane.content_y and sy + sh <= dpane.y + dpane.h + 1,
				("%s doll slot #%d y[%d..%d] inside doll pane [%d..%d]"):format(label, si, sy, sy + sh, dpane.content_y, dpane.y + dpane.h))
		end
	end
end

-- =========================================================================
-- 1. Full 3-pane layout matrix across standard phones, HiDPI & tablets x {en_US, zh_hans}
-- =========================================================================
local measurements = {}
do
	mock_mobile = true
	Inventory.default_tabslist = makeTabs
	local MATRIX_3P = {
		{ 640,  360, 1.00, 6 },
		{ 720,  360, 1.00, 6 },
		{ 800,  400, 1.00, 7 },
		{ 800,  440, 1.00, 8 },
		{ 960,  440, 1.00, 8 },
		{ 1371, 617, 1.71, 7 }, -- 1080p @ 3x HiDPI
		{ 1280, 720, 1.00, 14 },
		{ 1280, 800, 1.00, 16 },
		{ 1280, 800, 2.00, 8 },
	}
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		for _, cfg in ipairs(MATRIX_3P) do
			mock_dp_scale = cfg[3]
			resetGame(cfg[1], cfg[2])
			Inventory._last_tabs = nil
			local actor = makeFullActor()
			game.player = actor
			local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
			local tag = ("3P(%s %dx%d dp=%.2f)"):format(loc, cfg[1], cfg[2], cfg[3])
			check(d._mobile_three_pane == true, tag .. " enables 3-pane mode")
			check(d._mobile_panes and d._mobile_panes.doll and d._mobile_panes.middle and d._mobile_panes.detail,
				tag .. " exposes _mobile_panes metadata")
			check(not d.ui_by_ui[d.c_doll].hidden and not d.ui_by_ui[d.c_inven].hidden,
				tag .. " shows c_doll and c_inven simultaneously")
			check(d.c_doll.compact_short_names == true and d.c_doll.no_short_names == false,
				tag .. " enables compact_short_names on persistent c_doll")
			assertStrictGeometry(d, tag .. "[bag]", cfg)

			local vis_rows = math.floor(d.c_inven.c_inven.h / d.c_inven.c_inven.row_height)
			check(vis_rows >= cfg[4],
				("%s visible bag rows >= %d (got %d, h=%d, rh=%d)"):format(tag, cfg[4], vis_rows, d.c_inven.c_inven.h, d.c_inven.c_inven.row_height))

			-- Real Dialog:toScreen in BOTH bag & equipped modes
			local ok1, err1 = pcall(function() d:toScreen(d.display_x or 0, d.display_y or 0, 1) end)
			check(ok1, tag .. " d:toScreen(bag): " .. tostring(err1))

			d:setMobileEquipViewMode("equipped")
			check(not d.ui_by_ui[d.c_doll].hidden and not d.ui_by_ui[d.c_equipped_list].hidden and d.ui_by_ui[d.c_inven].hidden,
				tag .. " equipped mode keeps c_doll visible and swaps middle pane")
			assertStrictGeometry(d, tag .. "[equipped]", cfg)
			local ok2, err2 = pcall(function() d:toScreen(d.display_x or 0, d.display_y or 0, 1) end)
			check(ok2, tag .. " d:toScreen(equipped): " .. tostring(err2))

			if loc == "zh_hans" then
				local p = d._mobile_panes
				measurements[#measurements + 1] = ("%dx%d@%.2f: iw=%d panes=%d/%d/%d doll=%dx%d(sc=%.2f) rows=%d"):format(
					cfg[1], cfg[2], cfg[3], d.iw, p.doll.w, p.middle.w, p.detail.w,
					d.c_doll.w, d.c_doll.h, d.c_doll.scale, vis_rows)
			end
		end
	end

	-- Extra actor variants: alchemist_golem (GEM slots) & actor without quickSwitchWeapons
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	local golem = makeFullActor({ equipdoll = "alchemist_golem", no_quick_switch = true })
	game.player = golem
	local d_golem = ShowEquipInven.new("Golem", golem, nil, function() end)
	check(d_golem._mobile_three_pane == true and d_golem.b_mobile_weapon_set == nil and d_golem.c_equip_view_tab ~= nil,
		"1g: alchemist_golem without quickSwitchWeapons renders clean 3-pane")
	assertStrictGeometry(d_golem, "3P(golem)", { 800, 400, 1.0 })
end

-- =========================================================================
-- 2. Ultra-narrow 2-pane fallback (320x240, 420x300, 440x400)
-- =========================================================================
do
	mock_mobile = true
	config.settings.locale = "zh_hans"
	Inventory.default_tabslist = makeTabs
	for _, cfg in ipairs({ {320, 240, 1.0}, {320, 240, 2.0}, {420, 300, 1.0}, {440, 400, 1.0} }) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		Inventory._last_tabs = nil
		local actor = makeFullActor()
		game.player = actor
		local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
		local tag = ("2P-fallback(%dx%d dp=%.1f)"):format(cfg[1], cfg[2], cfg[3])
		check(d._mobile_three_pane == false, tag .. " falls back to 2-pane")
		check(d.b_bag_view_tab ~= nil and d.c_equip_view_tab ~= nil and d.b_doll_view_tab ~= nil,
			tag .. " creates all 3 view tabs")
		check(d.c_doll.compact_short_names == true, tag .. " Doll tab also uses compact_short_names=true")
		for _, mode in ipairs({ "bag", "equipped", "doll" }) do
			d:setMobileEquipViewMode(mode)
			assertStrictGeometry(d, tag .. "[" .. mode .. "]", cfg)
			local ok, err = pcall(function() d:toScreen(d.display_x or 0, d.display_y or 0, 1) end)
			check(ok, tag .. " d:toScreen(" .. mode .. "): " .. tostring(err))
		end
	end
	mock_dp_scale = 1.0
end

-- =========================================================================
-- 3. Real Mouse:receiveMouse clicks on BOTH c_doll (occupied & empty) AND c_inven Row #1
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = makeTabs
	local actor, objs = makeFullActor()
	game.player = actor
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	d:toScreen(d.display_x or 0, d.display_y or 0, 1)

	-- Locate occupied MAINHAND frame and empty FINGER #2 frame inside c_doll
	local doll_u = d.ui_by_ui[d.c_doll]
	local main_frame_u, empty_finger_u
	for _, fu in ipairs(d.c_doll.uis) do
		if fu.ui and not fu.ui.secondary then
			if fu.ui.inven and fu.ui.inven.name == "MAINHAND" and fu.ui.item == 1 then
				main_frame_u = fu
			elseif fu.ui.inven and fu.ui.inven.name == "FINGER" and fu.ui.item == 2 then
				empty_finger_u = fu
			end
		end
	end
	check(main_frame_u ~= nil and empty_finger_u ~= nil, "3a: located real MAINHAND & empty FINGER#2 frames on c_doll")

	-- Click directly on occupied MAINHAND slot on persistent c_doll (ZERO tab switching!)
	local mx_main = (d.display_x or 0) + doll_u.x + main_frame_u.x + math.floor(main_frame_u.ui.w / 2)
	local my_main = (d.display_y or 0) + doll_u.y + main_frame_u.y + math.floor(main_frame_u.ui.h / 2)
	d.mouse:receiveMouse("left", mx_main, my_main, true)
	check(d.selected_obj == objs.main_sword and d.selected_worn == true,
		("3b: clicking MAINHAND on persistent c_doll selects main_sword (got %s)"):format(tostring(d.selected_obj and d.selected_obj.name)))
	check(d.b_mobile_primary.text == "卸下" and not d.b_mobile_primary.disabled,
		("3c: bottom primary action updates to '卸下' (got %s)"):format(tostring(d.b_mobile_primary.text)))
	check(d.mobile_equip_view_mode == "bag" and not d.ui_by_ui[d.c_inven].hidden,
		"3d: c_inven remains visible in middle pane while selecting on c_doll")

	-- Click directly on Row #1 of c_inven in the SAME screen without switching tabs!
	local inv_u = d.ui_by_ui[d.c_inven]
	local list_y_off = d.c_inven._tabs_bar_h or 28
	local mx_row1 = (d.display_x or 0) + inv_u.x + 40
	local my_row1 = (d.display_y or 0) + inv_u.y + list_y_off + 8
	d.mouse:receiveMouse("left", mx_row1, my_row1, true)
	local row1_obj = d.c_inven.c_inven.list[1] and d.c_inven.c_inven.list[1].object
	check(d.selected_obj == row1_obj and d.selected_worn == false,
		("3e: clicking Row #1 of c_inven directly selects backpack Row #1 (got %s, want %s)"):format(
			tostring(d.selected_obj and d.selected_obj.name), tostring(row1_obj and row1_obj.name)))

	-- Click directly on EMPTY FINGER #2 slot on persistent c_doll!
	local mx_emp = (d.display_x or 0) + doll_u.x + empty_finger_u.x + math.floor(empty_finger_u.ui.w / 2)
	local my_emp = (d.display_y or 0) + doll_u.y + empty_finger_u.y + math.floor(empty_finger_u.ui.h / 2)
	d.mouse:receiveMouse("left", mx_emp, my_emp, true)
	check(d.selected_obj == nil and d.b_mobile_primary.disabled == true,
		"3f: clicking empty FINGER#2 clears selected_obj & disables primary action")
	check(d.c_desc_header and tostring(d.c_desc_header.text):find("Finger", 1, true) ~= nil,
		("3g: clicking empty FINGER#2 shows slot title in header (got %q)"):format(tostring(d.c_desc_header and d.c_desc_header.text)))
	check(tostring(d.c_desc.cur_item):find("Empty", 1, true) ~= nil,
		("3h: clicking empty FINGER#2 shows empty slot hint in c_desc (got %q)"):format(tostring(d.c_desc.cur_item)))

	-- Toggle Equipped list button: switches middle pane to c_equipped_list while keeping c_doll visible, and back!
	d.c_equip_view_tab.fct()
	check(d.mobile_equip_view_mode == "equipped" and d.c_equip_view_tab.glow == 0.55
		and not d.ui_by_ui[d.c_doll].hidden and not d.ui_by_ui[d.c_equipped_list].hidden and d.ui_by_ui[d.c_inven].hidden,
		"3i: Equipped toggle switches middle pane to c_equipped_list with glow=0.55 while keeping c_doll visible")
	d.c_equip_view_tab.fct()
	check(d.mobile_equip_view_mode == "bag" and d.c_equip_view_tab.glow == nil
		and not d.ui_by_ui[d.c_doll].hidden and not d.ui_by_ui[d.c_inven].hidden and d.ui_by_ui[d.c_equipped_list].hidden,
		"3j: second Equipped toggle click returns middle pane to bag with glow=nil")
	d.c_equip_view_tab.fct()
	d.c_inven:switchTab{ kind = "transmo" }
	check(d.mobile_equip_view_mode == "bag" and d.c_equip_view_tab.glow == nil,
		"3k: c_inven:switchTab returns middle pane from equipped back to bag")
end

-- =========================================================================
-- 4. compact_short_names=true: <=2 lines, UTF-8/#COLOR#-safe truncation, strict X clamp, anti-spoiler
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(640, 360) -- Tightest 3-pane width: greatest stress test for X clamping & 2-line cap!
	Inventory._last_tabs = nil
	Inventory.default_tabslist = makeTabs
	local actor, objs = makeFullActor()
	game.player = actor
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)

	local doll_ox, doll_oy = 100, 50
	text_screen_draws = {}
	draw_quads = {}
	font_draw_log = {}
	d.c_doll:display(doll_ox, doll_oy, 1, doll_ox, doll_oy)

	check(#text_screen_draws > 0, ("4a: compact_short_names renders affix text lines (got %d)"):format(#text_screen_draws))
	local doll_min_x, doll_max_x = doll_ox, doll_ox + d.c_doll.w
	local doll_min_y, doll_max_y = doll_oy, doll_oy + d.c_doll.h
	for i, td in ipairs(text_screen_draws) do
		check(td.x >= doll_min_x and td.x + td.w <= doll_max_x + 1,
			("4b: affix line #%d (%q) X[%d..%d] strictly inside EquipDoll [%d..%d]"):format(i, td.text, td.x, td.x + td.w, doll_min_x, doll_max_x))
		check(td.y >= doll_min_y and td.y + td.h <= doll_max_y + 1,
			("4c: affix line #%d (%q) Y[%d..%d] strictly inside EquipDoll [%d..%d]"):format(i, td.text, td.y, td.y + td.h, doll_min_y, doll_max_y))
		check(td.font_sz <= 12, ("4d: compact affix font size <= 12px at dp=1 (got %d)"):format(td.font_sz))
		check(isValidUtf8(td.text), ("4e: truncated affix line #%d is valid UTF-8 (%q)"):format(i, td.text))
		check(td.text:find("#", 1, true) == nil, ("4f: no broken/unmatched #COLOR# fragment in rendered line #%d (%q)"):format(i, td.text))
	end
	for i, fu in ipairs(d.c_doll.uis) do
		if fu.ui and fu.ui.last_t then
			check(#fu.ui.last_t <= 2 and (fu.ui.last_t.nlines or #fu.ui.last_t) <= 2,
				("4g: frame #%d caps rendered affix lines strictly to <= 2 (got %d)"):format(i, #fu.ui.last_t))
		end
	end
	-- Verify long 4-ego Chinese MAINHAND weapon was cleanly truncated with ".." and <= 2 lines
	local main_f
	for _, fu in ipairs(d.c_doll.uis) do
		if fu.ui and not fu.ui.secondary and fu.ui.inven and fu.ui.inven.name == "MAINHAND" then main_f = fu.ui; break end
	end
	check(main_f and main_f.last_t and #main_f.last_t <= 2, "4h: 4-ego Chinese weapon capped to <= 2 lines")
	-- Verify backdrop quads (r=0,g=0,b=0,a=155) also stay inside doll bounds
	local backdrop_count = 0
	for i, q in ipairs(draw_quads) do
		if q.r == 0 and q.g == 0 and q.b == 0 and q.a == 155 then
			backdrop_count = backdrop_count + 1
			check(q.x >= doll_min_x and q.x + q.w <= doll_max_x + 1,
				("4i: affix backdrop #%d X[%d..%d] inside EquipDoll [%d..%d]"):format(i, q.x, q.x + q.w, doll_min_x, doll_max_x))
		end
	end
	check(backdrop_count == #text_screen_draws, ("4j: translucent dark backdrop drawn behind every affix line (%d == %d)"):format(backdrop_count, #text_screen_draws))

	-- Anti-spoiler fail-closed tests on EquipDollFrame compact_short_names=true!
	local unid_with_fn = makeObj("SECRET_EXCALIBUR", {
		identified = false,
		unid_name = "shiny blade",
		getUnidentifiedName = function() return "rusty sword" end,
		slot = "MAINHAND",
		wielded = true,
	})
	local throwing_item = makeObj("SECRET_THROWING_RING", {
		slot = "FINGER",
		wielded = true,
		isIdentified = function() error("boom") end,
	})
	local raw_only_item = {
		name = "SECRET_RAW_CLOAK",
		toScreen = function() end,
	}
	actor.inven[3][1] = unid_with_fn
	actor.inven[7][1] = throwing_item
	actor.inven[13][1] = raw_only_item
	for _, fu in ipairs(d.c_doll.uis) do if fu.ui and fu.ui.forceUpdate then fu.ui:forceUpdate() end end

	text_screen_draws = {}
	font_draw_log = {}
	local ok_unid, err_unid = pcall(function() d.c_doll:display(doll_ox, doll_oy, 1, doll_ox, doll_oy) end)
	check(ok_unid, "4k: compact_short_names tolerates throwing/missing isIdentified without crashing: " .. tostring(err_unid))
	local all_drawn = {}
	for _, td in ipairs(text_screen_draws) do all_drawn[#all_drawn + 1] = td.text end
	local joined = table.concat(all_drawn, " | ")
	check(joined:find("SECRET_EXCALIBUR", 1, true) == nil, "4l: unidentified item with getUnidentifiedName never leaks true name")
	check(joined:find("SECRET_THROWING_RING", 1, true) == nil, "4m: throwing isIdentified() fails closed without leaking raw .name")
	check(joined:find("SECRET_RAW_CLOAK", 1, true) == nil, "4n: missing isIdentified() fails closed without leaking raw .name")
	check(joined:find("未鉴定", 1, true) ~= nil, ("4o: fail-closed fallback renders safe '未鉴定' label (got %q)"):format(joined))
	check(joined:find("rusty", 1, true) ~= nil, ("4p: unidentified item uses getUnidentifiedName() (got %q)"):format(joined))

	-- Opt-in no_short_names=true backward compatibility
	local d_nosn = EquipDoll.new{ actor = actor, no_short_names = true, scale = 0.5 }
	check(d_nosn.no_short_names == true and d_nosn.compact_short_names == false,
		"4q: explicit no_short_names=true keeps compact_short_names=false")
	text_screen_draws = {}
	d_nosn:display(0, 0, 1, 0, 0)
	check(#text_screen_draws == 0, ("4r: explicit no_short_names=true renders 0 affix lines (got %d)"):format(#text_screen_draws))

	-- Desktop (isMobileUI() == false) untouched
	mock_mobile = false
	resetGame(1280, 800)
	local d_desk = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(d_desk.is_mobile == false and d_desk._mobile_three_pane == nil
		and d_desk.c_doll.compact_short_names == false and d_desk.c_doll.no_short_names == false,
		"4s: desktop ShowEquipInven & EquipDoll remain 100% untouched")
	check(d_desk.c_doll.title == nil and d_desk.c_doll.title_tex ~= nil,
		"4t: desktop EquipDoll preserves default title_tex")
end

-- =========================================================================
-- 5. Batch 82r regressions: R1-M1, R1-M2, R1-N1, R2-N1, R2-N2, R2-N3
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = makeTabs
	local actor = makeFullActor()
	game.player = actor
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)

	-- 5a. R1-N1: Mobile EquipDoll truly suppresses title & title_tex (mobile and false or nil bug fixed!)
	check(d.c_doll.title == false and d.c_doll.title_tex == nil,
		("5a: R1-N1 mobile 3-pane EquipDoll suppresses title (title=%s, title_tex=%s)"):format(tostring(d.c_doll.title), tostring(d.c_doll.title_tex)))
	resetGame(420, 300)
	game.player = actor
	local d_2p = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(d_2p.c_doll.title == false and d_2p.c_doll.title_tex == nil,
		"5a2: R1-N1 mobile 2-pane fallback EquipDoll also suppresses title & title_tex")

	-- 5b. R1-M1: Production Object:getName() fallback when isIdentified()==false & getUnidentifiedName()==nil
	resetGame(800, 400)
	game.player = actor
	local prod_unid_nil = {
		name = "SECRET_ITEM",
		toScreen = function() end,
		isIdentified = function() return false end,
		getUnidentifiedName = function() return nil end,
		-- Production Object:getName() starts from self.name when getUnidentifiedName() is nil
		getName = function(self) return self:getUnidentifiedName() or self.name end,
		getShortName = function(self) return self:getName() end,
		getDisplayColor = function(self) return self:isIdentified() and { 255, 215, 0 } or { 255, 255, 255 } end,
	}
	actor.inven[3][1] = prod_unid_nil
	local d_r1 = ShowEquipInven.new("Inventory", actor, nil, function() end)
	local main_f
	for _, fu in ipairs(d_r1.c_doll.uis) do
		if fu.ui and not fu.ui.secondary and fu.ui.inven and fu.ui.inven.name == "MAINHAND" then main_f = fu.ui; break end
	end
	text_screen_draws = {}
	draw_quads = {}
	main_f:display(100, 100, 1, 100, 100)
	local drawn_zh = {}
	for _, td in ipairs(text_screen_draws) do drawn_zh[#drawn_zh + 1] = td.text end
	local joined_zh = table.concat(drawn_zh, " ")
	check(joined_zh:find("SECRET_ITEM", 1, true) == nil and joined_zh:find("未鉴定", 1, true) ~= nil,
		("5b: R1-M1 unidentified item with nil getUnidentifiedName() never leaks SECRET_ITEM (zh got %q)"):format(joined_zh))
	-- Verify unidentified item gets neutral border (160,160,160), not gold/white rarity color
	local found_neutral = false
	for _, q in ipairs(draw_quads) do
		if q.r == 160 and q.g == 160 and q.b == 160 then found_neutral = true end
		check(not (q.r == 255 and q.g == 215 and q.b == 0), "5b2: R1-M2 unidentified item never draws gold rarity border")
	end
	check(found_neutral, "5b3: R1-M2 unidentified item draws neutral {160,160,160} border")

	config.settings.locale = "en_US"
	main_f:forceUpdate()
	text_screen_draws = {}
	main_f:display(100, 100, 1, 100, 100)
	local drawn_en = {}
	for _, td in ipairs(text_screen_draws) do drawn_en[#drawn_en + 1] = td.text end
	local joined_en = table.concat(drawn_en, " ")
	check(joined_en:find("SECRET_ITEM", 1, true) == nil and joined_en:find("?", 1, true) ~= nil,
		("5b4: R1-M1 English unidentified nil-unid fallback renders '?' without leaking SECRET_ITEM (got %q)"):format(joined_en))

	-- 5c. R1-M2: Full frame:display() with realistic getDisplayColor() calling self:isIdentified()
	-- Case 1: missing isIdentified
	local missing_id_obj = {
		name = "SECRET_MISSING_ID",
		toScreen = function() end,
		getDisplayColor = function(self) return self:isIdentified() and { 255, 215, 0 } or { 255, 255, 255 } end,
	}
	actor.inven[3][1] = missing_id_obj
	main_f:forceUpdate()
	draw_quads = {}
	local ok_m, err_m = pcall(function() main_f:display(100, 100, 1, 100, 100) end)
	check(ok_m, "5c1: R1-M2 frame:display() tolerates missing isIdentified with production getDisplayColor(): " .. tostring(err_m))

	-- Case 2: throwing isIdentified
	local throwing_id_obj = {
		name = "SECRET_THROW_ID",
		toScreen = function() end,
		isIdentified = function() error("isIdentified boom") end,
		getDisplayColor = function(self) return self:isIdentified() and { 255, 215, 0 } or { 255, 255, 255 } end,
	}
	actor.inven[3][1] = throwing_id_obj
	main_f:forceUpdate()
	local ok_t, err_t = pcall(function() main_f:display(100, 100, 1, 100, 100) end)
	check(ok_t, "5c2: R1-M2 frame:display() tolerates throwing isIdentified with production getDisplayColor(): " .. tostring(err_t))

	-- Case 3: identified object whose getDisplayColor() itself throws
	local throwing_col_obj = {
		name = "Identified Blade",
		toScreen = function() end,
		isIdentified = function() return true end,
		getShortName = function() return "Blade" end,
		getDisplayColor = function() error("color boom") end,
	}
	actor.inven[3][1] = throwing_col_obj
	main_f:forceUpdate()
	draw_quads = {}
	local ok_c, err_c = pcall(function() main_f:display(100, 100, 1, 100, 100) end)
	local has_fallback_col = false
	for _, q in ipairs(draw_quads) do if q.r == 160 and q.g == 160 and q.b == 160 then has_fallback_col = true end end
	check(ok_c and has_fallback_col, "5c3: R1-M2 frame:display() catches throwing getDisplayColor() and uses neutral fallback border: " .. tostring(err_c))

	-- 5d. R2-N1: Extreme font_scale=170% (font_h=34 -> Button.h=50) maintains 0 overlap above bottom action bar
	local Button = require "engine.ui.Button"
	local orig_base_font, orig_base_fh = Base.font, Base.font_h
	local orig_dlg_font, orig_dlg_fh = Dialog.font, Dialog.font_h
	local orig_btn_font, orig_btn_fh = Button.font, Button.font_h
	local big_font = makeFont("/data/font/chinese.ttf", 28) -- lineSkip() = 34 (font_scale ~170%)
	Base.font, Base.font_h = big_font, big_font:lineSkip()
	Dialog.font, Dialog.font_h = big_font, big_font:lineSkip()
	Button.font, Button.font_h = big_font, big_font:lineSkip()
	config.settings.locale = "zh_hans"
	for _, cfg in ipairs({ {800, 400, 1.0}, {640, 360, 1.0} }) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		Inventory._last_tabs = nil
		local a_big = makeFullActor()
		game.player = a_big
		local d_bigf = ShowEquipInven.new("Inventory", a_big, nil, function() end)
		check(d_bigf._mobile_btn_h >= big_font:lineSkip() + 16,
			("5d: R2-N1 extreme font_scale reserves btn_h >= font_h+16 (got %d >= %d) at %dx%d"):format(
				d_bigf._mobile_btn_h, big_font:lineSkip() + 16, cfg[1], cfg[2]))
		assertStrictGeometry(d_bigf, "R2-N1(font_scale=170%)", cfg)
	end
	Base.font, Base.font_h = orig_base_font, orig_base_fh
	Dialog.font, Dialog.font_h = orig_dlg_font, orig_dlg_fh
	Button.font, Button.font_h = orig_btn_font, orig_btn_fh

	-- 5e. R2-N2: Secondary tinker frame empty-tap forwarding & clean Tinker slot label
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	local a_tk = makeFullActor()
	game.player = a_tk
	local d_tk = ShowEquipInven.new("Inventory", a_tk, nil, function() end)
	d_tk:toScreen(d_tk.display_x or 0, d_tk.display_y or 0, 1)
	local doll_u = d_tk.ui_by_ui[d_tk.c_doll]
	local empty_tinker_u
	for _, fu in ipairs(d_tk.c_doll.uis) do
		if fu.ui and fu.ui.secondary and fu.ui.inven and fu.ui.inven.name == "CLOAK" then
			empty_tinker_u = fu
			break
		end
	end
	check(empty_tinker_u ~= nil, "5e1: R2-N2 located empty CLOAK secondary tinker frame")
	local tx = (d_tk.display_x or 0) + doll_u.x + empty_tinker_u.x + math.floor(empty_tinker_u.ui.w / 2)
	local ty = (d_tk.display_y or 0) + doll_u.y + empty_tinker_u.y + math.floor(empty_tinker_u.ui.h / 2)
	d_tk.mouse:receiveMouse("left", tx, ty, true)
	check(d_tk.selected_obj == nil and d_tk.b_mobile_primary.disabled == true,
		"5e2: R2-N2 tapping empty secondary tinker slot keeps selected_obj=nil & disables primary")
	check(d_tk.c_desc_header and tostring(d_tk.c_desc_header.text):find("插件", 1, true) ~= nil,
		("5e3: R2-N2 empty secondary tinker slot header distinguishes tinker sub-slot (zh got %q)"):format(tostring(d_tk.c_desc_header and d_tk.c_desc_header.text)))
	check(tostring(d_tk.c_desc.cur_item):find("插件", 1, true) ~= nil and tostring(d_tk.c_desc.cur_item):find("Empty", 1, true) ~= nil,
		("5e4: R2-N2 empty secondary tinker slot detail distinguishes tinker sub-slot (got %q)"):format(tostring(d_tk.c_desc.cur_item)))
	-- Tap the SAME empty secondary tinker slot again (already focused!) -> still invokes on_select cleanly
	config.settings.locale = "en_US"
	d_tk.mouse:receiveMouse("left", tx, ty, true)
	check(d_tk.c_desc_header and tostring(d_tk.c_desc_header.text):find("(Tinker)", 1, true) ~= nil,
		("5e5: R2-N2 repeat tap on focused empty secondary tinker slot forwards to on_select (en got %q)"):format(tostring(d_tk.c_desc_header and d_tk.c_desc_header.text)))

	-- 5f. R2-N3: Crisper HiDPI compact affix font (0.34 multiplier) with 0 X/Y bleed at 1371x617 (dp=1.71) & 1280x800 (dp=2.00)
	config.settings.locale = "zh_hans"
	for _, cfg in ipairs({ {1371, 617, 1.71}, {1280, 800, 2.00} }) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		Inventory._last_tabs = nil
		local a_hi = makeFullActor()
		game.player = a_hi
		local d_hi = ShowEquipInven.new("Inventory", a_hi, nil, function() end)
		local ox, oy = 50, 40
		text_screen_draws = {}
		draw_quads = {}
		d_hi.c_doll:display(ox, oy, 1, ox, oy)
		check(#text_screen_draws > 0, ("5f1: R2-N3 HiDPI %dx%d@%.2f renders affixes"):format(cfg[1], cfg[2], cfg[3]))
		for i, td in ipairs(text_screen_draws) do
			check(td.font_sz >= 12, ("5f2: R2-N3 HiDPI %dx%d@%.2f affix font crisper >= 12px (got %d)"):format(cfg[1], cfg[2], cfg[3], td.font_sz))
			check(td.x >= ox and td.x + td.w <= ox + d_hi.c_doll.w + 1,
				("5f3: R2-N3 HiDPI %dx%d@%.2f affix #%d X[%d..%d] inside [%d..%d]"):format(cfg[1], cfg[2], cfg[3], i, td.x, td.x + td.w, ox, ox + d_hi.c_doll.w))
			check(td.y >= oy and td.y + td.h <= oy + d_hi.c_doll.h + 1,
				("5f4: R2-N3 HiDPI %dx%d@%.2f affix #%d Y[%d..%d] inside [%d..%d]"):format(cfg[1], cfg[2], cfg[3], i, td.y, td.y + td.h, oy, oy + d_hi.c_doll.h))
		end
	end
	mock_dp_scale = 1.0
end

-- =========================================================================
-- 6. Batch 83: Decluttered filter bar (no Sort/Multi), adaptive 9/10-tab fit,
--    mandatory transmo+all pinning on overflow, and directly visible Transmogrify
--    on bottom action bar across resolutions x dp x font_scale x locales
-- =========================================================================
local b83_filter_logs = {}
local b83_action_logs = {}
do
	mock_mobile = true
	local Button = require "engine.ui.Button"

	local function makeVanillaTabs(with_tinkers, extra_mod_n)
		local list = {
			{ image = "w.png", kind = "weapons", desc = "Weapons", filter = function(o) return not o.__transmo and o.type == "weapon" end },
			{ image = "a.png", kind = "armors", desc = "Armors", filter = function(o) return not o.__transmo and o.type == "armor" end },
			{ image = "j.png", kind = "jewelry", desc = "Jewelry", filter = function(o) return not o.__transmo and o.type == "jewelry" end },
			{ image = "g.png", kind = "gems", desc = "Gems", filter = function(o) return not o.__transmo and o.type == "gem" end },
			{ image = "i.png", kind = "inscriptions", desc = "Inscriptions", filter = function(o) return not o.__transmo and o.type == "scroll" end },
		}
		if with_tinkers then
			list[#list + 1] = { image = "tk.png", kind = "tinker", desc = "Tinkers", filter = function(o) return o.is_tinker end }
		end
		list[#list + 1] = { image = "m.png", kind = "misc", desc = "Misc", filter = "others" }
		list[#list + 1] = { image = "q.png", kind = "quests", desc = "Quests", filter = function(o) return not o.__transmo and (o.plot or o.quest) end }
		list[#list + 1] = { image = "t.png", kind = "transmo", desc = "Transmo Chest", filter = function(o) return o.__transmo end }
		for m = 1, (extra_mod_n or 0) do
			local k = "mod_" .. m
			list[#list + 1] = { image = k .. ".png", kind = k, desc = "Mod " .. m, filter = function(o) return o.type == k end }
		end
		list[#list + 1] = { image = "all.png", kind = "all", desc = "All", filter = "all" }
		return list
	end

	-- 6a. Zero Sort/Multi & zero overflow for 9-tab and 10-tab vanilla across standard phones
	local STD_PHONES = {
		{ 640,  360, 1.00 },
		{ 720,  360, 1.00 },
		{ 800,  400, 1.00 },
		{ 800,  440, 1.00 },
		{ 960,  440, 1.00 },
		{ 1371, 617, 1.71 },
		{ 1280, 720, 1.00 },
		{ 1280, 800, 1.00 },
		{ 1280, 800, 2.00 },
	}
	config.settings.locale = "zh_hans"
	for _, cfg in ipairs(STD_PHONES) do
		mock_dp_scale = cfg[3]
		for _, spec in ipairs({ { false, 9 }, { true, 10 } }) do
			resetGame(cfg[1], cfg[2])
			Inventory._last_tabs = nil
			Inventory.default_tabslist = function() return makeVanillaTabs(spec[1], 0) end
			local actor = makeFullActor()
			game.player = actor
			local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
			local inv = d.c_inven
			local vis_row = inv.c_tabs and inv.c_tabs.dlist and inv.c_tabs.dlist[1] or {}
			local tag = ("6a(%dx%d@%.2f %dtabs)"):format(cfg[1], cfg[2], cfg[3], spec[2])
			check(inv.b_mobile_sort == nil and inv.b_mobile_multi == nil, tag .. " omits Sort & Multi buttons")
			check(inv.b_mobile_tabs_overflow == nil and #vis_row == spec[2],
				("%s fits ALL %d tabs with ZERO overflow (vis=%d, tile=%d, pad=%d, w=%d)"):format(
					tag, spec[2], #vis_row, inv.c_tabs.tile_w, inv.c_tabs.padding, inv.w))
			check(vis_row[#vis_row - 1] and vis_row[#vis_row - 1].data.kind == "transmo"
				and vis_row[#vis_row] and vis_row[#vis_row].data.filter == "all",
				tag .. " ends with transmo + all directly visible")
			assertStrictGeometry(d, tag, cfg)
			if spec[2] == 10 then
				b83_filter_logs[#b83_filter_logs + 1] = ("%dx%d@%.2f: mid_w=%d 10-tabs tile=%d pad=%d vis=%d ov=0"):format(
					cfg[1], cfg[2], cfg[3], inv.w, inv.c_tabs.tile_w, inv.c_tabs.padding, #vis_row)
			end
		end
	end

	-- 6b. Mandatory pinning of transmo + all under overflow (14/16 modded tabs, 640x360@2x, 320x240@1x/2x)
	local OV_CASES = {
		{ 640,  360, 1.00, 4 }, -- 14 tabs (overflows on 640x360)
		{ 800,  400, 1.00, 4 }, -- 14 tabs (overflows on 800x400)
		{ 1371, 617, 1.71, 6 }, -- 16 tabs (overflows on 1371x617@1.71)
		{ 640,  360, 2.00, 0 }, -- 10 tabs on 2x HiDPI 2-pane
		{ 320,  240, 1.00, 0 }, -- 10 tabs ultra-narrow
		{ 320,  240, 2.00, 0 }, -- 10 tabs ultra-narrow 2x
	}
	for _, c in ipairs(OV_CASES) do
		mock_dp_scale = c[3]
		resetGame(c[1], c[2])
		Inventory._last_tabs = nil
		Inventory.default_tabslist = function() return makeVanillaTabs(true, c[4]) end
		local actor = makeFullActor()
		game.player = actor
		local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
		local inv = d.c_inven
		local vis_row = inv.c_tabs and inv.c_tabs.dlist and inv.c_tabs.dlist[1] or {}
		local tag = ("6b(%dx%d@%.2f %dtabs)"):format(c[1], c[2], c[3], 10 + c[4])
		check(inv.b_mobile_sort == nil and inv.b_mobile_multi == nil, tag .. " omits Sort & Multi")
		check(inv.b_mobile_tabs_overflow ~= nil, tag .. " triggers overflow button")
		local transmo_pos, all_pos = nil, nil
		for idx, it in ipairs(vis_row) do
			if it.data and it.data.kind == "transmo" then transmo_pos = idx end
			if it.data and (it.data.filter == "all" or it.data.kind == "all") then all_pos = idx end
		end
		if #vis_row >= 2 then
			check(transmo_pos ~= nil and all_pos ~= nil and transmo_pos < all_pos,
				("%s pins BOTH transmo & all in natural order (vis=%d, ov=%d, t=%s, a=%s)"):format(
					tag, #vis_row, #(inv._overflow_tabs or {}), tostring(transmo_pos), tostring(all_pos)))
			check(vis_row[#vis_row - 1].data.kind == "transmo" and vis_row[#vis_row].data.filter == "all",
				tag .. " pins transmo then all at right end of visible row")
		else
			check(all_pos ~= nil, tag .. " pins all when vis_n == 1")
		end
		if inv._overflow_tabs then
			for _, ov in ipairs(inv._overflow_tabs) do
				if #vis_row >= 2 then
					check(ov.data.kind ~= "transmo" and ov.data.filter ~= "all",
						tag .. " never overflows transmo or all when vis_n >= 2")
				end
			end
		end
		assertStrictGeometry(d, tag, c)
	end

	-- 6c. Standalone Inventory vis_n == 2 (pins transmo+all) and vis_n == 1 (pins all)
	mock_dp_scale = 1.0
	resetGame(800, 400)
	local a_pin = makeFullActor()
	Inventory._last_tabs = nil
	local inv_v2 = Inventory.new{
		actor = a_pin, inven = a_pin:getInven("INVEN"), width = 90, height = 220,
		tabslist = makeVanillaTabs(true, 0), single_row_tabs = true, hide_multi_btn = true,
	}
	local row_v2 = inv_v2.c_tabs.dlist[1]
	check(#row_v2 == 2 and row_v2[1].data.kind == "transmo" and row_v2[2].data.filter == "all",
		("6c1: vis_n == 2 pins transmo + all (got %d: %s, %s)"):format(
			#row_v2, tostring(row_v2[1] and row_v2[1].data.kind), tostring(row_v2[2] and row_v2[2].data.kind)))
	local inv_v1 = Inventory.new{
		actor = a_pin, inven = a_pin:getInven("INVEN"), width = 62, height = 220,
		tabslist = makeVanillaTabs(true, 0), single_row_tabs = true, hide_multi_btn = true,
	}
	local row_v1 = inv_v1.c_tabs.dlist[1]
	check(#row_v1 == 1 and row_v1[1].data.filter == "all",
		("6c2: vis_n == 1 pins all (got %d: %s)"):format(#row_v1, tostring(row_v1[1] and row_v1[1].data.kind)))

	-- 6d. Bottom action bar: Transmogrify (立即转化) directly visible for BOTH 3-action chest items
	--     AND 3-action wearable+usable backpack items across resolutions x dp x font_scale x locales!
	local orig_base_font, orig_base_fh = Base.font, Base.font_h
	local orig_dlg_font, orig_dlg_fh = Dialog.font, Dialog.font_h
	local orig_btn_font, orig_btn_fh = Button.font, Button.font_h
	local FONT_SCALES = { { 100, 14 }, { 140, 20 }, { 170, 28 } }
	local BAR_MATRIX = {
		{ 320,  240, 1.00, false },
		{ 320,  240, 2.00, false },
		{ 640,  360, 1.00, true },
		{ 640,  360, 2.00, true },
		{ 800,  360, 1.00, true },
		{ 800,  360, 2.00, true },
		{ 800,  400, 1.00, true },
		{ 800,  400, 2.00, true },
		{ 960,  440, 1.00, true },
		{ 960,  440, 2.00, true },
		{ 1371, 617, 1.71, true },
		{ 1280, 800, 1.00, true },
		{ 1280, 800, 2.00, true },
	}
	for _, fs_cfg in ipairs(FONT_SCALES) do
		local fnt = makeFont("/data/font/chinese.ttf", fs_cfg[2])
		Base.font, Base.font_h = fnt, fnt:lineSkip()
		Dialog.font, Dialog.font_h = fnt, fnt:lineSkip()
		Button.font, Button.font_h = fnt, fnt:lineSkip()
		for _, loc in ipairs({ "en_US", "zh_hans" }) do
			config.settings.locale = loc
			local want_tr = (loc == "zh_hans") and "立即转化" or "Transmogrify"
			for _, cfg in ipairs(BAR_MATRIX) do
				mock_dp_scale = cfg[3]
				resetGame(cfg[1], cfg[2])
				Inventory._last_tabs = nil
				Inventory.default_tabslist = function() return makeVanillaTabs(true, 0) end
				local actor = makeFullActor()
				local chest_wep = makeObj("Chest Greataxe", { slot = "MAINHAND", type = "weapon", transmo = true, encumber = 6 })
				local usable_wear = makeObj("Rod of Sunburst", { slot = "TOOL", type = "charm", usable = true, transmo = false, encumber = 1 })
				actor.inven[1][#actor.inven[1] + 1] = chest_wep
				actor.inven[1][#actor.inven[1] + 1] = usable_wear
				game.player = actor
				local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
				local min_btn_w = math.floor(util.dp(52))

				for _, item_case in ipairs({ { "chest3", chest_wep }, { "wear_use3", usable_wear } }) do
					local entry = nil
					for _, e in ipairs(d.c_inven.inven_list) do
						if e.object == item_case[2] then entry = e; break end
					end
					d:select(entry, true)
					local tag = ("6d(%s %s %dx%d@%.2f fs=%d)"):format(loc, item_case[1], cfg[1], cfg[2], cfg[3], fs_cfg[1])
					assertStrictGeometry(d, tag, cfg)
					local u_drop = d.ui_by_ui[d.b_mobile_drop]
					local u_close = d.ui_by_ui[d.b_mobile_close]
					check(u_drop.x + d.b_mobile_drop.w <= u_close.x, tag .. " Drop strictly left of Close")
					if cfg[4] then
						check(not d.b_mobile_actions[3].hide and d.b_mobile_actions[3].text == want_tr
							and #(d._mobile_overflow_actions or {}) == 0,
							("%s keeps actions[3]='%s' directly visible (hide=%s, text=%s, ov=%d)"):format(
								tag, want_tr, tostring(d.b_mobile_actions[3].hide), tostring(d.b_mobile_actions[3].text), #(d._mobile_overflow_actions or {})))
						for bi = 1, 3 do
							check(d.b_mobile_actions[bi].w >= min_btn_w,
								("%s action[%d].w=%d >= dp(52)=%d"):format(tag, bi, d.b_mobile_actions[bi].w, min_btn_w))
						end
						if fs_cfg[1] == 100 and loc == "zh_hans" and item_case[1] == "chest3" then
							b83_action_logs[#b83_action_logs + 1] = ("%dx%d@%.2f: iw=%d act_w=%d more=%d drop=%d close=%d"):format(
								cfg[1], cfg[2], cfg[3], d.iw, d.b_mobile_actions[3].w, d.b_mobile_more.w, d.b_mobile_drop.w, d.b_mobile_close.w)
						end
					end
				end
			end
		end
	end
	Base.font, Base.font_h = orig_base_font, orig_base_fh
	Dialog.font, Dialog.font_h = orig_dlg_font, orig_dlg_fh
	Button.font, Button.font_h = orig_btn_font, orig_btn_fh

	-- 6e. Real mouse tap on compacted b_mobile_actions[3] (立即转化) on 640x360@2.0 triggers transmo yesnoPopup!
	mock_dp_scale = 2.0
	config.settings.locale = "zh_hans"
	resetGame(640, 360)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeVanillaTabs(true, 0) end
	local actor_tap = makeFullActor()
	local chest_tap = makeObj("Compact Chest Blade", { slot = "MAINHAND", type = "weapon", transmo = true, encumber = 5 })
	actor_tap.inven[1][#actor_tap.inven[1] + 1] = chest_tap
	game.player = actor_tap
	local d_tap = ShowEquipInven.new("Inventory", actor_tap, nil, function() end)
	local tap_e = nil
	for _, e in ipairs(d_tap.c_inven.inven_list) do if e.object == chest_tap then tap_e = e; break end end
	d_tap:select(tap_e, true)
	d_tap:toScreen(d_tap.display_x or 0, d_tap.display_y or 0, 1)
	local u_b3 = d_tap.ui_by_ui[d_tap.b_mobile_actions[3]]
	check(u_b3 and not u_b3.hidden and d_tap.b_mobile_actions[3].mouse.delegate_offset_x == u_b3.x,
		"6e1: compacted b_mobile_actions[3] syncs mouse.delegate_offset_x with live u.x")
	game.dialogs = {}
	local b3_mx = (d_tap.display_x or 0) + u_b3.x + math.floor(d_tap.b_mobile_actions[3].w / 2)
	local b3_my = (d_tap.display_y or 0) + u_b3.y + math.floor(d_tap.b_mobile_actions[3].h / 2)
	d_tap.mouse:receiveMouse("left", b3_mx, b3_my, true)
	local pop = game.dialogs[#game.dialogs]
	check(pop ~= nil and pop.title == "Transmogrify",
		("6e2: tapping compacted b_mobile_actions[3] opens transmo yesnoPopup (got %s)"):format(tostring(pop and pop.title)))

	-- 6f. Picker mode still hides More & Drop cleanly
	local d_pick = ShowEquipInven.new("Pick", actor_tap, function() return true end, function() return true end)
	check(d_pick.b_mobile_more.hide == true and d_pick.b_mobile_drop.hide == true,
		"6f: picker mode keeps More & Drop hidden")
	mock_dp_scale = 1.0
end

for _, line in ipairs(measurements) do
	io.stdout:write("  [layout] " .. line .. "\n")
end
for _, line in ipairs(b83_filter_logs) do
	io.stdout:write("  [filter83] " .. line .. "\n")
end
for _, line in ipairs(b83_action_logs) do
	io.stdout:write("  [action83] " .. line .. "\n")
end
io.stdout:write(("mobile_inventory_3pane_82_test: %d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
