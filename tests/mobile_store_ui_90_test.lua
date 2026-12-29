-- Batch 90 production-fidelity regression suite for Mobile ShowStore:
--   1. Adaptive 3-col (>= dp(680)) vs Memory 2-col (< dp(680)) layout
--   2. Real Mouse:receiveMouse() routing (0 tab switch in 3-col; memory selection + scroll restore in 2-col; numeric glow=0.55)
--   3. Persistent Top Info Strip (Gold / Encumbrance / Purse, en_US & zh_hans, zero clipping at font_scale 100/140/170)
--   4. Clean Bag Filter Bar (single_row_tabs, hide_multi_btn, sort_cycle_btn=false, hide_columns, All/Transmo pinned)
--   5. Minimal 2-Button Bottom Bar (dynamic Buy <price> / Sell +<price> / disabled states + Close, realized Button.h measurement)
--   6. Batch 85 safety continuity (fail-closed unidentified anti-spoiler, static zero-mutation inscription detail, 0 RNG)
--   7. Live actor/party/inventory/object/GetQuantity/yesnoPopup trade guards (dead, replaced player, truthy party table, removed, throwing hasMember, vanished object)
--   8. Full geometry matrix: {320x240, 640x360, 800x440, 1371x617@1.71, 1280x800@1.0, 1280x800@2.0} x {en_US, zh_hans} x {font_scale=100, 140, 170} (0 overflow, 0 overlap, reclampToSafeArea, toScreen)
--   9. Desktop (isMobileUI() == false) 100% untouched.
--
-- Run with: /usr/bin/luajit tests/mobile_store_ui_90_test.lua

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

-- Strict RNG trap: Batch 90 & Batch 85 inspect/render/trade UI MUST consume 0 RNG.
local rng_calls = 0
_G.rng = {
	percent = function() rng_calls = rng_calls + 1; error("RNG TRAP: rng.percent()") end,
	range = function() rng_calls = rng_calls + 1; error("RNG TRAP: rng.range()") end,
	chance = function() rng_calls = rng_calls + 1; error("RNG TRAP: rng.chance()") end,
}

local real_print = print
_G.print = function() end
_G.forceprint = function() end
_G._t = function(s) return s end
_G.fs = { exists = function() return false end }
_G.profile = { auth = false, hash_valid = false, mod = {} }
_G.__uids = {}

function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:toString() return self end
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

_G.config = {
	settings = {
		locale = "en_US",
		mobile_ui = true,
		screen_zoom = 1,
		font_scale = 100,
		tome = { ui_theme3 = "metal" },
	},
}
package.loaded["config"] = _G.config

local mock_mobile = true
local mock_dp_scale = 1.0
local mock_safe = { x = 0, y = 0, w = 800, h = 440 }
local mock_now = 12000
local mock_font_scale = 100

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
	scroll = function(sel, scroll, max_display)
		if sel < scroll then return sel end
		if sel > scroll + max_display - 1 then return sel - max_display + 1 end
		return scroll
	end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	clipOffset = function() return 0, 0, 0, 0 end,
	clipTexture = function() end,
	haptic = function() end,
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

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = math.max(1, w), th = math.max(1, h),
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function makeFont(sz, line_height)
	sz = sz or 14
	local ascii_w = math.max(5, math.floor(sz * 0.55))
	local cjk_w = math.max(8, math.floor(sz * 0.95))
	local lh = line_height or math.max(12, math.floor(sz * 1.25))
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
					lines[#lines + 1] = { w = 1, h = lh, _tex = makeMockTex(1, lh), _tex_w = 1, _tex_h = lh, _dduids = {} }
				else
					local cur, cur_w = {}, 0
					for idx = 1, #chars do
						local ch = chars[idx]
						local cw = (#ch > 1) and cjk_w or ascii_w
						if #cur > 0 and cur_w + cw > limit_w then
							if cur_w > mw then mw = cur_w end
							lines[#lines + 1] = { w = cur_w, h = lh, _tex = makeMockTex(cur_w, lh), _tex_w = math.max(1, cur_w), _tex_h = lh, _dduids = {} }
							cur, cur_w = { ch }, cw
						else
							cur[#cur + 1] = ch
							cur_w = cur_w + cw
						end
					end
					if #cur > 0 then
						if cur_w > mw then mw = cur_w end
						lines[#lines + 1] = { w = cur_w, h = lh, _tex = makeMockTex(cur_w, lh), _tex_w = math.max(1, cur_w), _tex_h = lh, _dduids = {} }
					end
				end
			end
			if #lines == 0 then
				lines[1] = { w = 1, h = lh, _tex = makeMockTex(1, lh), _tex_w = 1, _tex_h = lh, _dduids = {} }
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
		drawQuad = function() end,
		drawQuadPart = function() end,
		loadImage = function() return nil end,
		newSurface = function(w, h) return setmetatable({ w = w, h = h }, surface_mt) end,
		glTranslate = function() end,
		glScale = function() end,
		FBOActive = function() return true end,
	},
	game = { getTime = function() return mock_now end },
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
package.loaded["engine.Map"] = { tiles = { loadImage = function() return nil end } }
package.loaded["engine.Module"] = {}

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
Base.getUITexture = function() return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8 } end
Base.makeFrame = function(_, _, w, h, iw, ih)
	local fw = w or ((iw or 20) + 8)
	local fh = h or ((ih or 20) + 8)
	local b = { w = 4, h = 4, t = makeMockTex(4, 4), tw = 4, th = 4 }
	return { w = fw, h = fh, a = 1, b1=b, b2=b, b3=b, b4=b, b5=b, b6=b, b7=b, b8=b, b9=b }
end
Base.drawFrame = function() end
Base.textureToScreen = function() end
Base.sound = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	local cw = (type(w) == "number" and w > 0) and math.min(tw, w) or tw
	return { w = cw, h = th, tw = math.max(1, cw), th = math.max(1, th), t = makeMockTex(cw, th) }
end

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local ListColumns = require "engine.ui.ListColumns"
local Inventory = require "engine.ui.Inventory"
local Separator = require "engine.ui.Separator"
local GetQuantity = require "engine.dialogs.GetQuantity"
local Mouse = require "engine.Mouse"
local KeyBind = require "engine.KeyBind"
local MobileCompare = require "mod.class.uiset.MobileCompare"
local ShowStore = require "mod.dialogs.ShowStore"

local function setFontScale(scale, line_height)
	mock_font_scale = scale
	config.settings.font_scale = scale
	local sz = math.max(10, math.floor(14 * (scale / 100) + 0.5))
	local f = makeFont(sz, line_height)
	local lh = f:lineSkip()
	for _, cls in ipairs({ Base, Dialog, Button, Textzone, TextzoneList, ListColumns, Inventory, Separator, GetQuantity, ShowStore }) do
		cls.font = f
		cls.font_h = lh
		cls.font_bold = f
		cls.font_bold_h = lh
		cls.font_mono = f
		cls.font_mono_h = lh
	end
end
setFontScale(100)

-- Vanilla ToME4 Bag tabs (matching game/modules/tome/load.lua)
local function makeVanillaTabs(inv_self)
	local tabslist = {
		{ image = "metal-ui/inven_tabs/weapons.png",      kind = "weapons",      desc = "All kinds of weapons",         filter = function(o) return not o.__transmo and o.type == "weapon" end },
		{ image = "metal-ui/inven_tabs/armors.png",       kind = "armors",       desc = "All kinds of armours",         filter = function(o) return not o.__transmo and o.type == "armor" end },
		{ image = "metal-ui/inven_tabs/jewelry.png",      kind = "jewelry",      desc = "Rings and Amulets",            filter = function(o) return not o.__transmo and o.type == "jewelry" end },
		{ image = "metal-ui/inven_tabs/gems.png",         kind = "gems",         desc = "Gems",                         filter = function(o) return not o.__transmo and o.type == "gem" end },
		{ image = "metal-ui/inven_tabs/inscriptions.png", kind = "inscriptions", desc = "Infusions, Runes, ...",        filter = function(o) return not o.__transmo and o.type == "scroll" end },
		{ image = "metal-ui/inven_tabs/misc.png",         kind = "misc",         desc = "Miscellaneous",                filter = "others" },
		{ image = "metal-ui/inven_tabs/quests.png",       kind = "quests",       desc = "Quest and plot related items", filter = function(o) return not o.__transmo and (o.plot or o.quest) end },
	}
	if inv_self.actor and inv_self.actor.attr and inv_self.actor:attr("has_transmo") then
		tabslist[#tabslist + 1] = { image = "metal-ui/inven_tabs/chest.png", kind = "transmo", desc = "Transmogrification Chest", filter = function(o) return o.__transmo end }
	end
	tabslist[#tabslist + 1] = { image = "metal-ui/inven_tabs/all.png", kind = "all", desc = "All", filter = "all" }
	return tabslist
end

local function makeObj(name, opts)
	opts = opts or {}
	local nb = opts.nb or 1
	local o = {
		name = name,
		type = opts.type or "weapon",
		subtype = opts.subtype or "longsword",
		cost = opts.cost or 20,
		encumber = opts.encumber or 2,
		__transmo = opts.transmo or nil,
		__tagged = opts.tagged or nil,
		inscription_talent = opts.inscription_talent,
		inscription_data = opts.inscription_data,
		_nb = nb,
		_identified = (opts.identified ~= false),
		_unided = opts.unided_name,
		_slot = opts.slot,
		_price_buy = opts.price_buy,
		_price_sell = opts.price_sell,
		isIdentified = function(self) return self._identified end,
		getUnidentifiedName = opts.unided_name and function(self) return self._unided end or nil,
		getName = function(self) return self.name end,
		getShortName = function(self) return self.name end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getNumber = function(self) return self._nb end,
		wornInven = function(self) return self._slot end,
		getEntityFinalTexture = function() return makeMockTex(24, 24) end,
		getEntityFinalSurface = function() return setmetatable({ w = 32, h = 32 }, surface_mt) end,
		toScreen = function() end,
		forAllStack = function(self, fn) fn(self) end,
		getDesc = function(self, name_param, compare_with)
			if opts.on_get_desc then opts.on_get_desc(name_param, compare_with) end
			return tstring{ "Description for " .. self.name }
		end,
	}
	return o
end

local function resetEnv(w, h, dp_scale, locale, font_scale)
	mock_safe = { x = 0, y = 0, w = w or 800, h = h or 440 }
	mock_dp_scale = dp_scale or 1.0
	config.settings.locale = locale or "en_US"
	setFontScale(font_scale or 100)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = makeVanillaTabs
	local g = {
		w = mock_safe.w,
		h = mock_safe.h,
		turn = 100,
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

local function makeActorAndStore(opts)
	opts = opts or {}
	local worn_ring_id = makeObj("Copper Ring", { type = "jewelry", subtype = "ring", slot = "FINGER", identified = true })
	local worn_ring_unid = makeObj("SECRET RING OF DOOM", { type = "jewelry", subtype = "ring", slot = "FINGER", identified = false, unided_name = "banded ring" })
	worn_ring_unid.getName = function() error("TRAP: getName on unidentified worn ring!") end

	local bag_inv = opts.bag_inv or {
		makeObj("Old Boots", { type = "armor", subtype = "feet", slot = "FEET", price_sell = 12.5, encumber = 3 }),
		makeObj("Iron Dagger", { type = "weapon", subtype = "dagger", slot = "MAINHAND", price_sell = 8, encumber = 1.5 }),
		makeObj("Dwarven Axe", { type = "weapon", subtype = "battleaxe", slot = "MAINHAND", transmo = true, price_sell = 25, encumber = 6 }),
		makeObj("Tagged Heirloom", { type = "jewelry", subtype = "ring", slot = "FINGER", tagged = true, price_sell = 15, encumber = 0.2 }),
		makeObj("Zero Value Rock", { type = "misc", subtype = "rock", price_sell = 0, encumber = 1 }),
		makeObj("Ruby Gem", { type = "gem", subtype = "gem", price_sell = 18, encumber = 0.2 }),
		makeObj("Leather Cap", { type = "armor", subtype = "head", slot = "HEAD", price_sell = 6, encumber = 2 }),
		makeObj("Steel Shield", { type = "armor", subtype = "shield", slot = "OFFHAND", price_sell = 14, encumber = 5 }),
	}
	local store_inv = opts.store_inv or {
		makeObj("Steel Longsword", { type = "weapon", subtype = "longsword", slot = "MAINHAND", price_buy = 38, encumber = 4 }),
		makeObj("Gold Ring", { type = "jewelry", subtype = "ring", slot = "FINGER", price_buy = 55, encumber = 0.1 }),
		makeObj("Expensive Voratun Plate", { type = "armor", subtype = "heavy", slot = "BODY", price_buy = 500, encumber = 18 }),
		makeObj("Healing Infusion", { type = "scroll", subtype = "infusion", price_buy = 30, encumber = 0.1, inscription_talent = "INFUSION:_HEALING", inscription_data = { cooldown = 10, heal = 145 } }),
		makeObj("Stack of Arrows", { type = "ammo", subtype = "arrow", price_buy = 10, nb = 5, encumber = 1 }),
		makeObj("Elven Cloak", { type = "armor", subtype = "cloak", slot = "CLOAK", price_buy = 42, encumber = 1 }),
		makeObj("Mithril Helm", { type = "armor", subtype = "head", slot = "HEAD", price_buy = 64, encumber = 3 }),
		makeObj("Traveler Boots", { type = "armor", subtype = "feet", slot = "FEET", price_buy = 28, encumber = 2 }),
	}

	local enc_cur = opts.enc or 22
	local enc_max = opts.max_enc or 110
	local actor = {
		name = "Hero",
		player = true,
		dead = false,
		money = opts.money or 200,
		INVEN_INVEN = 1,
		inven_def = {
			{ short_name = "INVEN", name = "In inventory" },
			{ short_name = "FINGER", name = "Finger" },
			{ short_name = "MAINHAND", name = "Main hand" },
		},
		inven = {
			[1] = bag_inv,
			INVEN = bag_inv,
			FINGER = { worn = true, max = 2, [1] = worn_ring_id, [2] = worn_ring_unid },
			MAINHAND = { worn = true, max = 1 },
		},
		max_inscriptions = 3,
		inscriptions = { [1] = "INFUSION:_HEALING_1", [2] = "RUNE:_SHIELDING_2" },
		inscriptions_data = {
			["INFUSION:_HEALING_1"] = { cooldown = 13, heal = 110 },
			["RUNE:_SHIELDING_2"] = { cooldown = 15, power = 160, dur = 4 },
		},
		talents_def = {
			["T_INFUSION:_HEALING_1"] = {
				name = "Healing Infusion",
				info = function() error("TRAP: dynamic talent info()!") end,
				short_info = function() error("TRAP: dynamic short_info()!") end,
			},
			["T_RUNE:_SHIELDING_2"] = {
				name = "Shielding Rune",
				info = function() error("TRAP: dynamic talent info()!") end,
			},
		},
		preUseTalent = function() error("TRAP: preUseTalent()!") end,
		getInven = function(self, id)
			if id == "INVEN" or id == 1 then return self.inven[1] end
			return self.inven[id]
		end,
		attr = function(self, k)
			if k == "has_transmo" then return true end
			return nil
		end,
		getEncumbrance = function() return enc_cur end,
		getMaxEncumbrance = function() return enc_max end,
		_setEnc = function(v) enc_cur = v end,
	}

	local store_actor = {
		name = "Derth Armory",
		INVEN_INVEN = 1,
		inven = { [1] = store_inv, INVEN = store_inv },
		store = { purse = opts.purse or 150 },
		getInven = function(self, id)
			if id == "INVEN" or id == 1 then return self.inven[1] end
			return nil
		end,
	}

	local descprice = function(what, o)
		if what == "buy" then return o._price_buy or o.cost or 10, actor.money end
		return o._price_sell ~= nil and o._price_sell or math.floor((o.cost or 10) * 0.5), actor.money
	end

	return actor, store_actor, store_inv, bag_inv, descprice, worn_ring_id
end

local function clickWidgetCenter(dlg, widget)
	local u = dlg.ui_by_ui[widget]
	assert(u, "widget not in dialog ui_by_ui")
	local gx = (dlg.display_x or 0) + u.x + math.floor((widget.w or 10) * 0.5)
	local gy = (dlg.display_y or 0) + u.y + math.floor((widget.h or 10) * 0.5)
	dlg.mouse:receiveMouse("left", gx, gy, true)
end

local function clickInventoryRow(dlg, inv_widget, row_idx)
	local u = dlg.ui_by_ui[inv_widget]
	assert(u, "inv_widget not in dialog ui_by_ui")
	local lc = inv_widget.c_inven
	local list_top_y = (inv_widget._tabs_bar_h and inv_widget._tabs_bar_h > 0) and inv_widget._tabs_bar_h or (inv_widget.c_tabs and inv_widget.c_tabs.h or 0)
	local hdr_h = lc.hide_columns and 0 or (lc.row_height or 20)
	local sb_pos = (lc.scrollbar and lc.scrollbar.pos) or 0
	local row_y_in_lc = hdr_h + (row_idx - 1) * (lc.row_height or 36) - sb_pos + math.floor((lc.row_height or 36) * 0.5)
	local gx = (dlg.display_x or 0) + u.x + math.floor(inv_widget.w * 0.5)
	local gy = (dlg.display_y or 0) + u.y + list_top_y + row_y_in_lc
	dlg.mouse:receiveMouse("left", gx, gy, true)
end

local function verifyDialogGeometry(dlg, label)
	local visible = {}
	for i, u in ipairs(dlg.uis) do
		if not u.hidden and u.ui and not u.ui.hide then
			local rx = u.x - (dlg.ix or 0)
			local ry = u.y - (dlg.iy or 0)
			local rw = u.ui.w or 0
			local rh = u.ui.h or 0
			check(rw > 0 and rh > 0, ("%s ui#%d positive dims (%dx%d)"):format(label, i, rw, rh))
			check(rx >= -1, ("%s ui#%d x >= 0 (got %d)"):format(label, i, rx))
			check(ry >= -1, ("%s ui#%d y >= 0 (got %d)"):format(label, i, ry))
			check(rx + rw <= dlg.iw + 1, ("%s ui#%d x+w <= iw (%d <= %d)"):format(label, i, rx + rw, dlg.iw))
			check(ry + rh <= dlg.ih + 1, ("%s ui#%d y+h <= ih (%d <= %d)"):format(label, i, ry + rh, dlg.ih))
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
	-- Must fit inside safe area
	check(dlg.display_x >= mock_safe.x and dlg.display_y >= mock_safe.y,
		("%s inside safe origin (%d,%d >= %d,%d)"):format(label, dlg.display_x, dlg.display_y, mock_safe.x, mock_safe.y))
	check(dlg.display_x + dlg.w <= mock_safe.x + mock_safe.w + 1 and dlg.display_y + dlg.h <= mock_safe.y + mock_safe.h + 1,
		("%s inside safe bounds (%d<=%d, %d<=%d)"):format(label, dlg.display_x + dlg.w, mock_safe.x + mock_safe.w, dlg.display_y + dlg.h, mock_safe.y + mock_safe.h))
	-- Real toScreen() must succeed
	local ok_ts, err_ts = pcall(dlg.toScreen, dlg, dlg.display_x, dlg.display_y, 1)
	check(ok_ts, ("%s toScreen() cleanly succeeds (%s)"):format(label, tostring(err_ts)))
end

-- =========================================================================
-- 1. 3-Col Simultaneous Layout (800x440, 1371x617@1.71, 1280x800@1.0)
--    Zero tab switching, clean Bag filter bar, real Mouse:receiveMouse()
-- =========================================================================
do
	for _, spec in ipairs({
		{ name = "800x440@1.0",   w = 800,  h = 440, dp = 1.0 },
		{ name = "1371x617@1.71", w = 1371, h = 617, dp = 1.71 },
		{ name = "1280x800@1.0",  w = 1280, h = 800, dp = 1.0 },
	}) do
		mock_mobile = true
		local g = resetEnv(spec.w, spec.h, spec.dp, "en_US", 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
		local trades = {}
		local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function(what, o, idx)
			trades[#trades + 1] = { what = what, obj = o, idx = idx }
		end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		check(d._mobile_three_pane == true, spec.name .. ": 3-col active (iw=" .. d.iw .. " >= dp(680)=" .. util.dp(680) .. ")")
		check(d.b_mobile_tab_store == nil and d.b_mobile_tab_inven == nil, spec.name .. ": no view toggle tabs in 3-col")
		check(not d.ui_by_ui[d.c_store].hidden and not d.ui_by_ui[d.c_inven].hidden and not d.ui_by_ui[d.c_desc].hidden,
			spec.name .. ": Shop, Bag, and Detail simultaneously visible")

		-- Verify clean Batch 83 Bag filter bar options
		check(d.c_inven.single_row_tabs == true, spec.name .. ": c_inven single_row_tabs=true")
		check(d.c_inven.hide_multi_btn == true, spec.name .. ": c_inven hide_multi_btn=true")
		check(d.c_inven.sort_cycle_btn == false, spec.name .. ": c_inven sort_cycle_btn=false")
		check(d.c_inven.hide_columns == true, spec.name .. ": c_inven hide_columns=true")
		check(d.c_inven.b_mobile_multi == nil and d.c_inven.b_mobile_sort == nil,
			spec.name .. ": zero [A-Z]/[M] clutter buttons on Bag filter bar")
		if d.c_inven.c_tabs and d.c_inven.c_tabs.dlist and d.c_inven.c_tabs.dlist[1] then
			local has_all, has_transmo = false, false
			for _, tab in ipairs(d.c_inven.c_tabs.dlist[1]) do
				if tab.data and (tab.data.filter == "all" or tab.data.kind == "all") then has_all = true end
				if tab.data and tab.data.kind == "transmo" then has_transmo = true end
			end
			check(has_all and has_transmo, spec.name .. ": All and Transmo pinned on visible Bag tab row")
		end

		-- Minimal 2-button bottom bar check
		local bottom_btns = 0
		for _, u in ipairs(d.uis) do
			if u.bottom ~= nil then bottom_btns = bottom_btns + 1 end
		end
		check(bottom_btns == 2, spec.name .. ": bottom bar has strictly 2 buttons (Buy/Sell + Close)")
		check(d.b_mobile_trade.h >= util.dp(38), spec.name .. ": trade btn height >= 38dp")
		check(d.b_mobile_close.h >= util.dp(38), spec.name .. ": close btn height >= 38dp")

		-- Top info strip displays Gold, Encumbrance, Purse
		check(d.c_mobile_info ~= nil and d.c_mobile_info.text:find("200", 1, true) ~= nil
			and d.c_mobile_info.text:find("22/110", 1, true) ~= nil
			and d.c_mobile_info.text:find("150", 1, true) ~= nil,
			spec.name .. ": top info strip shows Gold/Enc/Purse (" .. tostring(d.c_mobile_info and d.c_mobile_info.text) .. ")")

		d:toScreen(d.display_x, d.display_y, 1)

		-- Real Mouse:receiveMouse tap on Shop Row #1 -> selects only, updates button to "Buy 38g"
		clickInventoryRow(d, d.c_store, 1)
		check(#trades == 0, spec.name .. ": tapping Shop row does not auto-buy")
		check(d.selected_side == "store" and d.selected_obj == store_inv[1], spec.name .. ": Shop row #1 selected")
		check(d.b_mobile_trade.text == "Buy 38g" and not d.b_mobile_trade.disabled,
			spec.name .. ": dynamic button shows 'Buy 38g' (got " .. tostring(d.b_mobile_trade.text) .. ")")

		-- Tap Buy button via real Mouse:receiveMouse
		clickWidgetCenter(d, d.b_mobile_trade)
		check(#trades == 1 and trades[1].what == "buy" and trades[1].obj == store_inv[1],
			spec.name .. ": clicking Buy button executes buy for Steel Longsword")

		-- Immediately tap Bag Row #1 (0 tab switches!) -> selects only, updates button to "Sell +..."
		clickInventoryRow(d, d.c_inven, 1)
		local sel_bag = d.c_inven.inven_list[1] and d.c_inven.inven_list[1].object
		check(#trades == 1, spec.name .. ": tapping Bag row does not auto-sell")
		check(d.selected_side == "inven" and d.selected_obj == sel_bag,
			spec.name .. ": Bag row #1 directly selectable in 3-col with 0 tab switches")
		check(d.b_mobile_trade.text:find("^Sell %+") ~= nil and not d.b_mobile_trade.disabled,
			spec.name .. ": dynamic button shows 'Sell +<price>' (got " .. tostring(d.b_mobile_trade.text) .. ")")

		-- Tap Close button via real Mouse:receiveMouse -> triggers EXIT
		clickWidgetCenter(d, d.b_mobile_close)
		check(g.dialogs[d] == nil, spec.name .. ": Close button unregisters dialog via Mouse:receiveMouse")

		verifyDialogGeometry(d, spec.name)
	end
end

-- =========================================================================
-- 2. Memory 2-Col Layout (640x360, 320x240)
--    Shop(N) <-> Bag(M) remembers selected item identity + scroll offset
--    Active tab uses numeric glow = 0.55 (never boolean) & toScreen passes
-- =========================================================================
do
	for _, spec in ipairs({
		{ name = "640x360@1.0", w = 640, h = 360, dp = 1.0 },
		{ name = "320x240@1.0", w = 320, h = 240, dp = 1.0 },
	}) do
		mock_mobile = true
		local g = resetEnv(spec.w, spec.h, spec.dp, "en_US", 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
		local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function() end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		check(d._mobile_three_pane == false, spec.name .. ": 2-col active (iw=" .. d.iw .. " < dp(680)=" .. util.dp(680) .. ")")
		check(d.b_mobile_tab_store ~= nil and d.b_mobile_tab_inven ~= nil, spec.name .. ": Shop/Bag view tabs created")
		check(d.mobile_store_view_mode == "store", spec.name .. ": starts on Shop tab")
		check(not d.ui_by_ui[d.c_store].hidden and d.ui_by_ui[d.c_inven].hidden, spec.name .. ": Shop visible, Bag hidden initially")

		-- Active tab glow MUST be numeric 0.55, inactive nil (NEVER boolean!)
		check(type(d.b_mobile_tab_store.glow) == "number" and d.b_mobile_tab_store.glow == 0.55,
			spec.name .. ": active Shop tab glow is numeric 0.55")
		check(d.b_mobile_tab_inven.glow == nil, spec.name .. ": inactive Bag tab glow is nil")
		check(d.b_mobile_tab_store.text:find("Shop%(8%)", 1) ~= nil, spec.name .. ": Shop tab shows count Shop(8)")
		check(d.b_mobile_tab_inven.text:find("Bag%(8%)", 1) ~= nil, spec.name .. ": Bag tab shows count Bag(8)")

		verifyDialogGeometry(d, spec.name .. ":Shop")

		-- Scroll Shop and select item #4 (Healing Infusion)
		local st_sb = d.c_store.c_inven.scrollbar
		local want_store_scroll = math.min(72, math.max(0, st_sb.max or 0))
		st_sb.pos = want_store_scroll
		d:mobileSelectFrom("store", d.c_store.inven_list[4])
		local target_shop_obj = d.c_store.inven_list[4].object
		check(d.selected_obj == target_shop_obj, spec.name .. ": selected Shop item #4")

		-- Click Bag(8) tab via real Mouse:receiveMouse
		clickWidgetCenter(d, d.b_mobile_tab_inven)
		check(d.mobile_store_view_mode == "inven", spec.name .. ": switched to Bag tab via Mouse:receiveMouse")
		check(d.ui_by_ui[d.c_store].hidden and not d.ui_by_ui[d.c_inven].hidden, spec.name .. ": Bag visible, Shop hidden")
		check(type(d.b_mobile_tab_inven.glow) == "number" and d.b_mobile_tab_inven.glow == 0.55,
			spec.name .. ": active Bag tab glow is numeric 0.55")
		check(d.b_mobile_tab_store.glow == nil, spec.name .. ": inactive Shop tab glow is nil")
		verifyDialogGeometry(d, spec.name .. ":Bag")

		-- Scroll Bag and select item #5
		local inv_sb = d.c_inven.c_inven.scrollbar
		local want_inven_scroll = math.min(90, math.max(0, inv_sb.max or 0))
		inv_sb.pos = want_inven_scroll
		d:mobileSelectFrom("inven", d.c_inven.inven_list[5])
		local target_bag_obj = d.c_inven.inven_list[5].object
		check(d.selected_obj == target_bag_obj, spec.name .. ": selected Bag item #5")

		-- Switch back to Shop(8) -> MUST restore target_shop_obj AND want_store_scroll!
		clickWidgetCenter(d, d.b_mobile_tab_store)
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.selected_side == "store" and d.selected_obj == target_shop_obj,
			spec.name .. ": switching back to Shop restores exact remembered object identity")
		check(st_sb.pos == want_store_scroll,
			spec.name .. ": switching back to Shop restores exact scroll offset (" .. tostring(st_sb.pos) .. " == " .. tostring(want_store_scroll) .. ")")

		-- Switch back to Bag(8) -> MUST restore target_bag_obj AND want_inven_scroll!
		clickWidgetCenter(d, d.b_mobile_tab_inven)
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.selected_side == "inven" and d.selected_obj == target_bag_obj,
			spec.name .. ": switching back to Bag restores exact remembered object identity")
		check(inv_sb.pos == want_inven_scroll,
			spec.name .. ": switching back to Bag restores exact scroll offset (" .. tostring(inv_sb.pos) .. " == " .. tostring(want_inven_scroll) .. ")")

		-- Externally remove remembered Shop item, switch to Shop -> stale selection cleared safely
		for i = #store_inv, 1, -1 do
			if store_inv[i] == target_shop_obj then table.remove(store_inv, i) break end
		end
		d:updateStore()
		clickWidgetCenter(d, d.b_mobile_tab_store)
		check(d.selected_obj == nil and d.b_mobile_trade.disabled == true,
			spec.name .. ": vanished remembered Shop item clears selection & disables Buy")
		check(d.b_mobile_tab_store.text:find("Shop%(7%)", 1) ~= nil,
			spec.name .. ": Shop tab count updates to Shop(7) after removal")

		-- Bag category filter updates Bag(M) count dynamically (when c_tabs exists on 640x360)
		if d.c_inven.c_tabs then
			d.c_inven:switchTab({ kind = "weapons" })
			check(d.b_mobile_tab_inven.text:find("Bag%(1%)", 1) ~= nil,
				spec.name .. ": Bag tab count updates dynamically to Bag(1) on weapons filter (got " .. tostring(d.b_mobile_tab_inven.text) .. ")")
		end
	end
end

-- =========================================================================
-- 3. Dynamic Trade Button States (en_US & zh_hans) + Top Info Strip Live Update
-- =========================================================================
do
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, loc, 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore({ money = 100, purse = 150 })
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
		local trades = {}
		local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function(what, o)
			trades[#trades + 1] = { what = what, obj = o }
		end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		-- Affordable shop item (38g <= 100g)
		d:mobileSelectFrom("store", d.c_store.inven_list[1])
		check(not d.b_mobile_trade.disabled, loc .. ": affordable Buy enabled")
		check(d.b_mobile_trade.text == (loc == "zh_hans" and "购买 38金" or "Buy 38g"),
			loc .. ": affordable Buy label (" .. tostring(d.b_mobile_trade.text) .. ")")

		-- Unaffordable shop item (500g > 100g)
		d:mobileSelectFrom("store", d.c_store.inven_list[3])
		check(d.b_mobile_trade.disabled == true, loc .. ": unaffordable Buy disabled")
		check(d.b_mobile_trade.text == (loc == "zh_hans" and "金币不足 500" or "Need 500g"),
			loc .. ": unaffordable Buy label (" .. tostring(d.b_mobile_trade.text) .. ")")
		clickWidgetCenter(d, d.b_mobile_trade)
		check(#trades == 0, loc .. ": clicking disabled unaffordable Buy executes 0 trades")

		-- allow_buy = false
		d.allow_buy = false
		d:mobileSelectFrom("store", d.c_store.inven_list[1])
		check(d.b_mobile_trade.disabled == true, loc .. ": allow_buy=false disables Buy")
		check(d.b_mobile_trade.text == (loc == "zh_hans" and "无法购买" or "Cannot Buy"),
			loc .. ": disallowed Buy label (" .. tostring(d.b_mobile_trade.text) .. ")")
		d.allow_buy = true

		-- Sellable bag item (Old Boots, 12.5g)
		local boots_entry, tagged_entry, zero_entry
		for _, e in ipairs(d.c_inven.inven_list) do
			if e.object.name == "Old Boots" then boots_entry = e
			elseif e.object.name == "Tagged Heirloom" then tagged_entry = e
			elseif e.object.name == "Zero Value Rock" then zero_entry = e end
		end
		d:mobileSelectFrom("inven", boots_entry)
		check(not d.b_mobile_trade.disabled, loc .. ": sellable bag item enabled")
		check(d.b_mobile_trade.text == (loc == "zh_hans" and "出售 +12.5金" or "Sell +12.5g"),
			loc .. ": sellable label (" .. tostring(d.b_mobile_trade.text) .. ")")

		-- Tagged bag item -> disabled Cannot Sell
		d:mobileSelectFrom("inven", tagged_entry)
		check(d.b_mobile_trade.disabled == true, loc .. ": tagged item unsellable")
		check(d.b_mobile_trade.text == (loc == "zh_hans" and "不可出售" or "Cannot Sell"),
			loc .. ": tagged item label (" .. tostring(d.b_mobile_trade.text) .. ")")

		-- Zero-price bag item -> disabled Cannot Sell
		d:mobileSelectFrom("inven", zero_entry)
		check(d.b_mobile_trade.disabled == true, loc .. ": zero-price item unsellable")

		-- Live top info strip updates when actor.money & encumbrance change
		actor.money = 345.5
		actor._setEnc(98)
		d:updateStore()
		check(d.c_mobile_info.text:find("345.5", 1, true) ~= nil and d.c_mobile_info.text:find("98/110", 1, true) ~= nil,
			loc .. ": top info strip refreshes live on updateStore (" .. tostring(d.c_mobile_info.text) .. ")")
	end
end

-- =========================================================================
-- 4. Batch 85 Safety Continuity: Unidentified Protection & Static Inscription Detail
-- =========================================================================
do
	mock_mobile = true
	local g = resetEnv(800, 440, 1.0, "en_US", 100)
	local actor, store_actor, store_inv, bag_inv, descprice, worn_ring_id = makeActorAndStore()
	g.player = actor

	-- Sentinel on actor.__inscription_data_fake MUST remain untouched
	local SENTINEL = { keep = true }
	rawset(actor, "__inscription_data_fake", SENTINEL)

	-- Unidentified items across missing / throwing / false_no_unid / false_with_unid
	local unid_calls = { getDesc = 0, getName = 0, getShortName = 0 }
	local function makeTrapUnid(name, mode)
		local o = {
			name = name, type = "weapon", subtype = "sword", cost = 50, encumber = 2,
			wornInven = function() return "MAINHAND" end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			getNumber = function() return 1 end,
			forAllStack = function(self, fn) fn(self) end,
			getName = function(self)
				unid_calls.getName = unid_calls.getName + 1
				return self.unided_name or self.name
			end,
			getShortName = function(self)
				unid_calls.getShortName = unid_calls.getShortName + 1
				return self:getName()
			end,
			getDesc = function()
				unid_calls.getDesc = unid_calls.getDesc + 1
				error("TRAP: getDesc() MUST NOT be called on unidentified item!")
			end,
		}
		if mode == "throwing" then o.isIdentified = function() error("boom") end
		elseif mode == "false_no_unid" then o.isIdentified = function() return false end
		elseif mode == "false_with_unid" then
			o.isIdentified = function() return false end
			o.getUnidentifiedName = function() return "plain iron blade" end
		end
		return o
	end

	local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function() end, function() return "" end, descprice, true, true, nil, store_actor, actor)
	g:registerDialog(d)

	-- Wrap c_desc:switchItem to verify force=true and inspect rendered text
	local last_desc_text, last_force
	local orig_switch = d.c_desc.switchItem
	d.c_desc.switchItem = function(self, item, create_if_needed, force)
		last_desc_text = create_if_needed and tostring(create_if_needed) or ""
		last_force = force
		return orig_switch(self, item, create_if_needed, force)
	end

	for _, mode in ipairs({ "missing", "throwing", "false_no_unid", "false_with_unid" }) do
		local uo = makeTrapUnid("SECRET ARTIFACT " .. mode, mode)
		d:mobileSelectFrom("store", { object = uo })
		d.b_mobile_compare.fct()
		check(not last_desc_text:find("SECRET", 1, true), "Unidentified detail remains safe with comparison off")
		d.b_mobile_compare.fct()
		check(unid_calls.getDesc == 0 and unid_calls.getName == 0 and unid_calls.getShortName == 0,
			"Batch 85 unid (" .. mode .. "): 0 calls to getDesc/getName/getShortName")
		check(not last_desc_text:find("SECRET", 1, true), "Batch 85 unid (" .. mode .. "): zero SECRET leak")
		check(last_force == true, "Batch 85 unid (" .. mode .. "): switchItem force=true")
	end

	-- Identified wearable Gold Ring: compares ONLY against identified worn_ring_id (excludes worn_ring_unid)
	local ring_cmp_targets = nil
	local shop_ring = makeObj("Gold Ring", {
		type = "jewelry", subtype = "ring", slot = "FINGER", identified = true,
		on_get_desc = function(np, cmp) ring_cmp_targets = cmp end,
	})
	d:mobileSelectFrom("store", { object = shop_ring })
	check(d.mobile_compare and d.b_mobile_compare.text == "Compare: ON", "Comparison starts enabled")
	last_force = nil
	d.b_mobile_compare.fct()
	check(last_force and not ring_cmp_targets and not last_desc_text:find("Compare", 1, true)
		and last_desc_text:find("Description for Gold Ring", 1, true) and last_desc_text:find("Price:", 1, true),
		"Same ring immediately renders its original description and metadata without comparison")
	d.b_mobile_compare.fct()
	check(ring_cmp_targets ~= nil and #ring_cmp_targets == 1 and ring_cmp_targets[1] == worn_ring_id,
		"Batch 85 wearable: compare_with excludes unidentified worn ring")
	check(last_desc_text:find("Compare: Finger[1] Copper Ring | Finger (unid, skipped) banded ring", 1, true) ~= nil,
		"Batch 85 wearable: prepends safe compare summary without SECRET")
	check(not last_desc_text:find("SECRET", 1, true), "Batch 85 wearable: zero SECRET leak")
	check(last_force == true, "Batch 85 wearable: switchItem force=true")

	-- Identified inscription scroll: static detail + delta compare, 0 fake mutation, 0 dynamic getDesc/info, 0 RNG
	local scroll_obj = store_inv[4]
	scroll_obj.getDesc = function() error("TRAP: getDesc() on inscription scroll!") end
	scroll_obj.getName = function(self, opts)
		if not opts or not opts.no_add_name then error("TRAP: getName() without no_add_name on inscription scroll!") end
		return self.name
	end
	d:mobileSelectFrom("store", { object = scroll_obj })
	d.b_mobile_compare.fct()
	check(not last_desc_text:find("Compare", 1, true) and not last_desc_text:find("+35", 1, true)
		and last_desc_text:find("145", 1, true), "Inscription retains static detail without deltas")
	d.b_mobile_compare.fct()
	check(rawget(actor, "__inscription_data_fake") == SENTINEL,
		"Batch 85 inscription: actor.__inscription_data_fake sentinel 100% preserved")
	check(last_desc_text:find("Compare Inscription [1] Healing Infusion:", 1, true) ~= nil
		and last_desc_text:find("CD 10(#LIGHT_GREEN#-3#LAST#)", 1, true) ~= nil
		and last_desc_text:find("Heal 145(#LIGHT_GREEN#+35#LAST#)", 1, true) ~= nil,
		"Batch 85 inscription: static delta comparison rendered cleanly (" .. tostring(last_desc_text) .. ")")
	check(last_force == true, "Batch 85 inscription: switchItem force=true")
	check(rng_calls == 0, "Batch 85: ZERO RNG calls")
end

-- =========================================================================
-- 5. Live Actor / Party / Inventory / Object / GetQuantity / yesnoPopup Safety
-- =========================================================================
do
	-- 5a. Dead actor, replaced game.player, removed from party, throwing hasMember, vanished object
	local cases = {
		{ name = "dead_actor", mutate = function(g, actor) actor.dead = true end },
		{ name = "replaced_game_player", mutate = function(g, actor) g.player = { name = "Clone", money = 999 } end },
		{ name = "removed_from_party", mutate = function(g, actor) g.party.hasMember = function() return nil end end },
		{ name = "throwing_hasMember", mutate = function(g, actor) g.party.hasMember = function() error("party corrupted") end end },
		{ name = "vanished_store_obj", mutate = function(g, actor, store_inv) table.remove(store_inv, 1) end },
		{ name = "swapped_live_inven", mutate = function(g, actor) actor.inven[1] = {} end, side = "inven" },
	}
	for _, tc in ipairs(cases) do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, "en_US", 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member_table = true } or nil end }
		local mutations = 0
		local d = ShowStore.new("Store", store_inv, bag_inv, nil, nil, function()
			mutations = mutations + 1
		end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		if tc.side == "inven" then
			d:mobileSelectFrom("inven", d.c_inven.inven_list[1])
		else
			d:mobileSelectFrom("store", d.c_store.inven_list[1])
		end
		tc.mutate(g, actor, store_inv, bag_inv)
		local ok_trade = d:mobileTradeAction()
		check(ok_trade == false and mutations == 0,
			"Liveness guard (" .. tc.name .. "): blocks trade with 0 mutations")
	end

	-- 5b. Throwing hasMember during initial capture fails closed
	do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, "en_US", 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		g.player = actor
		g.party = { hasMember = function() error("init throw") end }
		local mutations = 0
		local d = ShowStore.new("Store", store_inv, bag_inv, nil, nil, function()
			mutations = mutations + 1
		end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)
		d:mobileSelectFrom("store", d.c_store.inven_list[1])
		check(d.b_mobile_trade.disabled == true, "Init throwing hasMember disables trade button")
		check(d:mobileTradeAction() == false and mutations == 0, "Init throwing hasMember blocks trade with 0 mutations")
	end

	-- 5c. Party member with truthy membership table (e.g. Golem while Alchemist is game.player) is allowed,
	--     and blocked immediately if removed from party!
	do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, "en_US", 100)
		local alchemist = { name = "Alchemist", dead = false }
		local golem, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		golem.name = "Golem"
		g.player = alchemist
		local in_party = true
		g.party = { hasMember = function(_, a) return (a == golem and in_party) and { is_member_tbl = true } or nil end }
		local trades = 0
		local d = ShowStore.new("Store", store_inv, bag_inv, nil, nil, function() trades = trades + 1 end,
			function() return "" end, descprice, true, true, nil, store_actor, golem)
		g:registerDialog(d)
		d:mobileSelectFrom("store", d.c_store.inven_list[1])
		check(not d.b_mobile_trade.disabled, "Truthy party table allows party member trade")
		check(d:mobileTradeAction() == true and trades == 1, "Party member trade succeeds while in party")
		in_party = false
		check(d:mobileTradeAction() == false and trades == 1, "Party member trade blocked immediately once removed from party")
	end

	-- 5d. Real GetQuantity + yesnoPopup delayed callback liveness & stack-count guard
	do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, "en_US", 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
		local completed_buys = {}

		local action_fn = function(what, o, item)
			if what == "buy" and o:getNumber() > 1 then
				local q = GetQuantity.new("Buy quantity", "How many?", o:getNumber(), o:getNumber(), function(qty)
					Dialog:yesnoPopup("Buy", "Confirm buy?", function(ok)
						if ok then
							completed_buys[#completed_buys + 1] = { obj = o, qty = qty }
						end
					end, "Buy", "Cancel")
				end, 1)
				g:registerDialog(q)
			end
		end

		local d = ShowStore.new("Store", store_inv, bag_inv, nil, nil, action_fn, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		-- Select Stack of Arrows (nb = 5)
		local arrows = store_inv[5]
		d:mobileSelectFrom("store", d.c_store.inven_list[5])
		check(d:mobileTradeAction() == true, "GetQuantity opened for stacked item")
		local q_dlg = g.dialogs[#g.dialogs]
		check(q_dlg ~= nil and q_dlg.c_box ~= nil, "Real GetQuantity dialog registered")

		-- Valid flow: confirm qty=3 -> yesnoPopup -> click Buy -> completes!
		q_dlg.c_box.text = "3"
		q_dlg.c_box.number = 3
		q_dlg:okclick()
		local yn_dlg = g.dialogs[#g.dialogs]
		check(yn_dlg ~= nil and yn_dlg ~= d and yn_dlg ~= q_dlg, "Chained yesnoPopup registered")
		local ok_btn
		for _, u in ipairs(yn_dlg.uis) do
			if u.left ~= nil and u.bottom ~= nil and u.ui and u.ui.fct then ok_btn = u.ui break end
		end
		check(ok_btn ~= nil, "Found yesnoPopup confirm button")
		ok_btn.fct()
		check(#completed_buys == 1 and completed_buys[1].obj == arrows and completed_buys[1].qty == 3,
			"Live GetQuantity -> yesnoPopup stack buy completes cleanly (qty=3)")

		-- Race 1: Stack shrinks from 5 to 2 while GetQuantity is open with qty=4 -> blocked!
		d:mobileTradeAction()
		local q_dlg2 = g.dialogs[#g.dialogs]
		q_dlg2.c_box.text = "4"
		q_dlg2.c_box.number = 4
		arrows._nb = 2
		q_dlg2:okclick()
		check(#completed_buys == 1 and g.dialogs[#g.dialogs] == d,
			"GetQuantity guard blocks trade when stack shrunk below requested qty")
		arrows._nb = 5

		-- Race 2: Actor dies while yesnoPopup is open -> confirming closes popup & executes 0 mutations!
		d:mobileTradeAction()
		local q_dlg3 = g.dialogs[#g.dialogs]
		q_dlg3.c_box.text = "2"
		q_dlg3.c_box.number = 2
		q_dlg3:okclick()
		local yn_dlg3 = g.dialogs[#g.dialogs]
		local ok_btn3
		for _, u in ipairs(yn_dlg3.uis) do
			if u.left ~= nil and u.bottom ~= nil and u.ui and u.ui.fct then ok_btn3 = u.ui break end
		end
		actor.dead = true
		ok_btn3.fct()
		check(#completed_buys == 1, "yesnoPopup guard blocks trade when actor died while popup was open")
		check(g.dialogs[yn_dlg3] == nil and g.dialogs[d] == nil, "Dead actor unregisters popup and ShowStore cleanly")
	end
end

-- =========================================================================
-- 6. Full Geometry Matrix:
--    {320x240, 640x360, 800x440, 1371x617@1.71, 1280x800@1.0, 1280x800@2.0}
--    x {en_US, zh_hans} x {font_scale = 100, 140, 170}
-- =========================================================================
do
	local resolutions = {
		{ name = "320x240",       w = 320,  h = 240, dp = 1.0,  expect_3col = false },
		{ name = "640x360",       w = 640,  h = 360, dp = 1.0,  expect_3col = false },
		{ name = "800x440",       w = 800,  h = 440, dp = 1.0,  expect_3col = true  },
		{ name = "1371x617@1.71", w = 1371, h = 617, dp = 1.71, expect_3col = true  },
		{ name = "1280x800@1.0",  w = 1280, h = 800, dp = 1.0,  expect_3col = true  },
		{ name = "1280x800@2.0",  w = 1280, h = 800, dp = 2.0,  expect_3col = false },
	}
	for _, r in ipairs(resolutions) do
		for _, loc in ipairs({ "en_US", "zh_hans" }) do
			for _, fscale in ipairs({ 100, 140, 170 }) do
				mock_mobile = true
				local label = ("%s/%s/fs%d"):format(r.name, loc, fscale)
				local g = resetEnv(r.w, r.h, r.dp, loc, fscale)
				local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore({ money = 12345.5, purse = 500 })
				g.player = actor
				g.party = { hasMember = function(_, a) return (a == actor) and { m = true } or nil end }
				local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function() end, function() return "" end, descprice, true, true, nil, store_actor, actor)
				g:registerDialog(d)

				check(d._mobile_three_pane == r.expect_3col,
					label .. ": adaptive mode match (got 3col=" .. tostring(d._mobile_three_pane) .. ")")

				-- Verify top info strip has zero clipping (either 1 line or scaled single_tex)
				local info_tz = d.c_mobile_info
				local single_ok = (info_tz._mobile_single_tex ~= nil) or (type(info_tz.list) == "table" and #info_tz.list <= 1)
				check(single_ok, label .. ": top info strip is single-row with zero clipping")

				-- Select a shop item so dynamic Buy <price> is active, verify geometry + toScreen
				d:mobileSelectFrom("store", d.c_store.inven_list[1])
				verifyDialogGeometry(d, label .. ":store")

				-- In 2-col mode also verify Bag tab active geometry + toScreen
				if not d._mobile_three_pane then
					d:setMobileViewMode("inven")
					d:mobileSelectFrom("inven", d.c_inven.inven_list[1])
					verifyDialogGeometry(d, label .. ":inven")
				end

				-- Verify reclampToSafeArea preserves 0 overflow & 0 overlap
				d:reclampToSafeArea()
				verifyDialogGeometry(d, label .. ":reclamp")
			end
		end
	end
end

-- =========================================================================
-- 7. Desktop (isMobileUI() == false) 100% Untouched
-- =========================================================================
do
	mock_mobile = false
	config.settings.mobile_ui = false
	local g = resetEnv(1280, 800, 1.0, "en_US", 100)
	local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
	g.player = actor
	local desktop_trades = {}
	local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function(what, o, idx)
		desktop_trades[#desktop_trades + 1] = { what = what, obj = o, idx = idx }
	end, function() return "" end, descprice, true, true, nil, store_actor, actor)

	check(d.is_mobile == false, "Desktop: is_mobile == false")
	check(d.c_mobile_info == nil, "Desktop: no mobile top info strip")
	check(d.b_mobile_trade == nil and d.b_mobile_close == nil, "Desktop: no mobile bottom buttons")
	check(d.b_mobile_tab_store == nil and d.b_mobile_tab_inven == nil, "Desktop: no mobile view tabs")
	check(d.c_desc == nil, "Desktop: no mobile detail pane")
	check(#d.uis == 3, "Desktop: classic 3 UI elements (c_store, c_inven, vsep)")
	check(d:getStoreTitle():find("pays up to 150.00 gold, Your Gold: 200.00", 1, true) ~= nil,
		"Desktop: classic title includes purse & gold (" .. tostring(d:getStoreTitle()) .. ")")

	-- Classic char column preserved
	local has_char_store, has_char_inven = false, false
	for _, c in ipairs(d.c_store.columns) do if c.display_prop == "char" then has_char_store = true end end
	for _, c in ipairs(d.c_inven.columns) do if c.display_prop == "char" then has_char_inven = true end end
	check(has_char_store and has_char_inven, "Desktop: classic char columns untouched")
	check(d.c_inven.single_row_tabs == false, "Desktop: c_inven single_row_tabs disabled")
	check(d.c_inven.hide_columns == false, "Desktop: c_inven hide_columns disabled")

	-- Classic use() executes buy/sell directly
	d:setFocus(d.c_store)
	d:use(d.c_store.inven_list[1])
	check(#desktop_trades == 1 and desktop_trades[1].what == "buy" and desktop_trades[1].obj == store_inv[1],
		"Desktop: classic use() buys directly when c_store focused")
	d:setFocus(d.c_inven)
	d:use(d.c_inven.inven_list[1])
	check(#desktop_trades == 2 and desktop_trades[2].what == "sell",
		"Desktop: classic use() sells directly when c_inven focused")

	check(rng_calls == 0, "Desktop + all suites: ZERO RNG calls")
end

-- =========================================================================
-- 8. R1-M1 & R1-N1: Stack Quantity Total Price Revalidation & Negative Price Guard
-- =========================================================================
do
	-- 8a. 200 gold -> buy qty 3 @ 10g -> drop gold to 15 before yesnoPopup confirm -> 0 transfer, gold stays 15
	mock_mobile = true
	local g = resetEnv(800, 440, 1.0, "en_US", 100)
	local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore({ money = 200 })
	g.player = actor
	g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
	local transferred = 0
	local arrows = store_inv[5] -- Stack of Arrows: nb=5, price_buy=10
	local function makeStackBuyAction()
		return function(what, o, item)
			if what == "buy" and o:getNumber() > 1 then
				local q = GetQuantity.new("Buy quantity", "How many?", o:getNumber(), o:getNumber(), function(qty)
					Dialog:yesnoPopup("Buy", "Confirm buy?", function(ok)
						if ok then
							-- Simulate production Store:doBuy transfer-before-money-deduct bug!
							transferred = transferred + qty
							local tot = (store_actor.getObjectPrice and store_actor:getObjectPrice(o, "buy", qty)) or (descprice("buy", o) * qty)
							if actor.money >= tot then
								actor.money = actor.money - tot
							end
						end
					end, "Buy", "Cancel")
				end, 1)
				g:registerDialog(q)
			elseif what == "buy" then
				Dialog:yesnoPopup("Buy", "Confirm single buy?", function(ok)
					if ok then
						transferred = transferred + 1
						local p = descprice("buy", o)
						actor.money = actor.money - p
					end
				end, "Buy", "Cancel")
			end
		end
	end

	local d = ShowStore.new("Store", store_inv, bag_inv, nil, nil, makeStackBuyAction(), function() return "" end, descprice, true, true, nil, store_actor, actor)
	g:registerDialog(d)
	d:mobileSelectFrom("store", d.c_store.inven_list[5])
	check(d:mobileTradeAction() == true, "R1-M1: opens GetQuantity for stack of 5 arrows @ 10g")
	local q1 = g.dialogs[#g.dialogs]
	q1.c_box.text = "3"; q1.c_box.number = 3
	q1:okclick()
	local yn1 = g.dialogs[#g.dialogs]
	local ok1
	for _, u in ipairs(yn1.uis) do if u.left ~= nil and u.bottom ~= nil and u.ui and u.ui.fct then ok1 = u.ui break end end
	check(ok1 ~= nil, "R1-M1: yesnoPopup registered for qty=3")
	-- Drop gold from 200 to 15 (enough for 1 unit @ 10g, NOT enough for 3 units @ 30g!)
	actor.money = 15
	ok1.fct()
	check(transferred == 0 and actor.money == 15,
		("R1-M1: gold drop to 15 before yesnoPopup blocks qty=3 @ 10g (transferred=%d, money=%s)"):format(transferred, tostring(actor.money)))

	-- 8b. Same gold drop BEFORE GetQuantity:okclick()
	actor.money = 200
	d:updateStore()
	d:mobileSelectFrom("store", d.c_store.inven_list[5])
	check(d:mobileTradeAction() == true, "R1-M1: reopens GetQuantity")
	local q2 = g.dialogs[#g.dialogs]
	q2.c_box.text = "3"; q2.c_box.number = 3
	actor.money = 15
	q2:okclick()
	check(transferred == 0 and actor.money == 15 and g.dialogs[#g.dialogs] == d,
		"R1-M1: gold drop to 15 before GetQuantity okclick blocks qty=3 @ 10g cleanly")

	-- 8c. Heterogeneous stack total price check (fallback via obj.stacked/forAllStack AND via store_actor:getObjectPrice)
	for _, use_store_method in ipairs({ false, true }) do
		local g2 = resetEnv(800, 440, 1.0, "en_US", 100)
		local sub1 = makeObj("Arrow A", { type = "ammo", subtype = "arrow", price_buy = 5 })
		local sub2 = makeObj("Arrow B", { type = "ammo", subtype = "arrow", price_buy = 12 })
		local sub3 = makeObj("Arrow C", { type = "ammo", subtype = "arrow", price_buy = 20 })
		local hetero_stack = makeObj("Hetero Arrows", { type = "ammo", subtype = "arrow", price_buy = 50 })
		hetero_stack.stacked = { sub1, sub2, sub3 }
		hetero_stack.getNumber = function(self) return 1 + #self.stacked end
		hetero_stack.forAllStack = function(self, fct)
			if fct(self) then return end
			for i, so in ipairs(self.stacked) do
				if fct(so, i) then break end
			end
		end
		-- Top 3 items are sub3(20) + sub2(12) + sub1(5) = 37g; top 1 item is sub3(20g)
		local actor2, store_actor2, _, bag_inv2, dp2 = makeActorAndStore({ money = 200, store_inv = { hetero_stack } })
		g2.player = actor2
		g2.party = { hasMember = function(_, a) return (a == actor2) and { m = true } or nil end }
		if use_store_method then
			store_actor2.getObjectPrice = function(_, o, what, nb)
				if o.stacked then
					local take = math.min(nb or 1, #o.stacked + 1)
					local tot = 0
					o:forAllStack(function(so, i)
						if (i or 0) > #o.stacked - take then tot = tot + (so._price_buy or 10) end
					end)
					return tot, take
				end
				return o._price_buy or 10, 1
			end
		end
		local hetero_buys = 0
		local d2 = ShowStore.new("Store", { hetero_stack }, bag_inv2, nil, nil, function(what, o)
			local q = GetQuantity.new("Qty", "How many?", 3, 4, function(qty)
				Dialog:yesnoPopup("Buy", "Confirm?", function(ok)
					if ok then hetero_buys = hetero_buys + qty end
				end, "Buy", "Cancel")
			end, 1)
			g2:registerDialog(q)
		end, function() return "" end, dp2, true, true, nil, store_actor2, actor2)
		g2:registerDialog(d2)
		d2:mobileSelectFrom("store", d2.c_store.inven_list[1])
		local tag = use_store_method and "store:getObjectPrice" or "forAllStack-fallback"

		-- Drop gold to 36 (1g short of 37g heterogeneous total!) before confirm -> blocked!
		d2:mobileTradeAction()
		local qh = g2.dialogs[#g2.dialogs]
		qh.c_box.text = "3"; qh.c_box.number = 3
		qh:okclick()
		local ynh = g2.dialogs[#g2.dialogs]
		local okh
		for _, u in ipairs(ynh.uis) do if u.left ~= nil and u.bottom ~= nil and u.ui and u.ui.fct then okh = u.ui break end end
		actor2.money = 36
		okh.fct()
		check(hetero_buys == 0, "R1-M1 (" .. tag .. "): heterogeneous stack total 37g blocked at 36g")

		-- Raise gold to exact 37g -> succeeds!
		actor2.money = 37
		d2:updateStore()
		d2:mobileSelectFrom("store", d2.c_store.inven_list[1])
		d2:mobileTradeAction()
		local qh2 = g2.dialogs[#g2.dialogs]
		qh2.c_box.text = "3"; qh2.c_box.number = 3
		qh2:okclick()
		local ynh2 = g2.dialogs[#g2.dialogs]
		local okh2
		for _, u in ipairs(ynh2.uis) do if u.left ~= nil and u.bottom ~= nil and u.ui and u.ui.fct then okh2 = u.ui break end end
		okh2.fct()
		check(hetero_buys == 3, "R1-M1 (" .. tag .. "): heterogeneous stack total 37g succeeds at exact 37g")
	end

	-- 8d. R1-N1: Negative purchase price rejected; intentional price == 0 free stock allowed
	do
		local g3 = resetEnv(800, 440, 1.0, "en_US", 100)
		local neg_item = makeObj("Cursed Negative Sword", { price_buy = -25 })
		local free_item = makeObj("Free Promotional Torch", { price_buy = 0 })
		local actor3, store_actor3, store_inv3, bag_inv3, dp3 = makeActorAndStore({ money = 50, store_inv = { neg_item, free_item } })
		g3.player = actor3
		g3.party = { hasMember = function(_, a) return (a == actor3) and { m = true } or nil end }
		local buy_log = {}
		local d3 = ShowStore.new("Store", store_inv3, bag_inv3, nil, nil, function(what, o)
			buy_log[#buy_log + 1] = o
		end, function() return "" end, dp3, true, true, nil, store_actor3, actor3)
		g3:registerDialog(d3)

		d3:mobileSelectFrom("store", d3.c_store.inven_list[1])
		check(d3.b_mobile_trade.disabled == true and d3.b_mobile_trade.text == "Cannot Buy",
			"R1-N1: negative purchase price disables Buy with 'Cannot Buy' (got " .. tostring(d3.b_mobile_trade.text) .. ")")
		check(d3:mobileTradeAction() == false and #buy_log == 0, "R1-N1: negative purchase price blocked with 0 mutations")

		d3:mobileSelectFrom("store", d3.c_store.inven_list[2])
		check(d3.b_mobile_trade.disabled == false and d3.b_mobile_trade.text == "Buy 0g",
			"R1-N1: intentional free stock (price==0) stays enabled ('Buy 0g', got " .. tostring(d3.b_mobile_trade.text) .. ")")
		check(d3:mobileTradeAction() == true and #buy_log == 1 and buy_log[1] == free_item,
			"R1-N1: intentional free stock (price==0) executes cleanly")
	end
end

-- =========================================================================
-- 9. R1-M2: Adversarial Unidentified Objects in REAL Shop & Bag Inventory Lists
-- =========================================================================
do
	local function makeAdversarialUnidVariants(prefix)
		local function mk(mode)
			local o = {
				name = "SECRET_" .. prefix .. "_" .. mode,
				type = "weapon",
				subtype = "longsword",
				cost = 40,
				encumber = 2,
				wornInven = function() return "MAINHAND" end,
				getNumber = function() return 1 end,
				getEntityFinalTexture = function() return makeMockTex(24, 24) end,
				forAllStack = function(self, fn) fn(self) end,
				-- Models production Object:getName() / getDisplayColor() that crash on missing/throwing isIdentified or leak self.name!
				getName = function(self)
					if not self:isIdentified() then
						return self.unided_name or self.name
					end
					return self.name
				end,
				getDisplayColor = function(self)
					if not self:isIdentified() then return { 255, 255, 255 } end
					return { 255, 165, 0 }
				end,
				getDesc = function(self)
					error("TRAP: getDesc() MUST NOT be called on unidentified item " .. mode)
				end,
			}
			if mode == "missing_id" then
				o.isIdentified = nil
			elseif mode == "throwing_id" then
				o.isIdentified = function() error("isIdentified boom") end
			elseif mode == "false_no_unid" then
				o.isIdentified = function() return false end
			elseif mode == "nil_no_unid" then
				o.isIdentified = function() return nil end
			elseif mode == "false_nil_unid" then
				o.isIdentified = function() return false end
				o.getUnidentifiedName = function() return nil end
			end
			return o
		end
		return {
			mk("missing_id"),
			mk("throwing_id"),
			mk("false_no_unid"),
			mk("nil_no_unid"),
			mk("false_nil_unid"),
		}
	end

	for _, layout in ipairs({
		{ name = "3col-800x440", w = 800, h = 440, dp = 1.0, expect_3col = true },
		{ name = "2col-640x360", w = 640, h = 360, dp = 1.0, expect_3col = false },
	}) do
		mock_mobile = true
		local g = resetEnv(layout.w, layout.h, layout.dp, "en_US", 100)
		local shop_unids = makeAdversarialUnidVariants("SHOP")
		local bag_unids = makeAdversarialUnidVariants("BAG")
		-- Snapshot original raw getName/getDisplayColor references to assert 0 persistent mutation
		local orig_getname = {}
		local orig_getcolor = {}
		for _, o in ipairs(shop_unids) do orig_getname[o] = rawget(o, "getName"); orig_getcolor[o] = rawget(o, "getDisplayColor") end
		for _, o in ipairs(bag_unids) do orig_getname[o] = rawget(o, "getName"); orig_getcolor[o] = rawget(o, "getDisplayColor") end

		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore({
			store_inv = shop_unids,
			bag_inv = bag_unids,
		})
		g.player = actor

		local ok_new, d_or_err = pcall(ShowStore.new, "Store", store_inv, bag_inv, nil, nil, function() end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		check(ok_new, "R1-M2 (" .. layout.name .. "): ShowStore.new succeeds with all 5 adversarial unid variants (" .. tostring(d_or_err) .. ")")
		if ok_new then
			local d = d_or_err
			g:registerDialog(d)
			check(d._mobile_three_pane == layout.expect_3col, "R1-M2 (" .. layout.name .. "): expected layout mode")

			-- Verify ZERO SECRET disclosures in Shop AND Bag list rows + detail pane
			local function auditSide(side, pane)
				check(#pane.inven_list == 5, "R1-M2 (" .. layout.name .. "/" .. side .. "): all 5 items listed")
				for i, entry in ipairs(pane.inven_list) do
					local nm = tostring(entry.name or "")
					local sn = tostring(entry.sortname or "")
					check(not nm:find("SECRET", 1, true) and not sn:find("SECRET", 1, true),
						("R1-M2 (%s/%s#%d): zero SECRET in list row (name=%s, sortname=%s)"):format(layout.name, side, i, nm, sn))
					-- Capture detail pane text on selection
					local detail_text = ""
					local orig_sw = d.c_desc.switchItem
					d.c_desc.switchItem = function(self, item, create_if_needed, force)
						detail_text = tostring(create_if_needed or "")
						return orig_sw(self, item, create_if_needed, force)
					end
					d:mobileSelectFrom(side, entry)
					d.c_desc.switchItem = orig_sw
					check(not detail_text:find("SECRET", 1, true),
						("R1-M2 (%s/%s#%d): zero SECRET in detail pane"):format(layout.name, side, i))
				end
			end

			auditSide("store", d.c_store)
			if not d._mobile_three_pane then d:setMobileViewMode("inven") end
			auditSide("inven", d.c_inven)

			-- Also verify updateStore() & direct c_inven:generateList() keep rows sealed
			local ok_upd, err_upd = pcall(function()
				d:updateStore()
				d.c_inven:generateList()
				d.c_store:generateList()
			end)
			check(ok_upd, "R1-M2 (" .. layout.name .. "): updateStore & direct generateList succeed (" .. tostring(err_upd) .. ")")
			for _, e in ipairs(d.c_store.inven_list) do
				check(not tostring(e.name):find("SECRET", 1, true), "R1-M2 (" .. layout.name .. "): post-updateStore Shop row has 0 SECRET")
			end
			for _, e in ipairs(d.c_inven.inven_list) do
				check(not tostring(e.name):find("SECRET", 1, true), "R1-M2 (" .. layout.name .. "): post-updateStore Bag row has 0 SECRET")
			end
			verifyDialogGeometry(d, "R1-M2:" .. layout.name)

			-- Verify zero persistent mutation to objects
			for _, o in ipairs(shop_unids) do
				check(rawget(o, "getName") == orig_getname[o] and rawget(o, "getDisplayColor") == orig_getcolor[o],
					"R1-M2 (" .. layout.name .. "): zero persistent mutation on shop object")
			end
			for _, o in ipairs(bag_unids) do
				check(rawget(o, "getName") == orig_getname[o] and rawget(o, "getDisplayColor") == orig_getcolor[o],
					"R1-M2 (" .. layout.name .. "): zero persistent mutation on bag object")
			end
		end
	end
end

-- =========================================================================
-- 10. R2-M1: Memory 2-Col + Bag Category Filter Never Resurrects Hidden Item
-- =========================================================================
do
	mock_mobile = true
	local g = resetEnv(640, 360, 1.0, "en_US", 100)
	local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
	g.player = actor
	g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
	local trades = 0
	local d = ShowStore.new("Store", store_inv, bag_inv, nil, nil, function() trades = trades + 1 end,
		function() return "" end, descprice, true, true, nil, store_actor, actor)
	g:registerDialog(d)

	check(d._mobile_three_pane == false, "R2-M1: 640x360 is 2-col mode")
	-- Switch to Bag tab (All filter active) and select Old Boots (armor)
	clickWidgetCenter(d, d.b_mobile_tab_inven)
	local armor_entry
	for _, e in ipairs(d.c_inven.inven_list) do
		if e.object and e.object.name == "Old Boots" then armor_entry = e break end
	end
	check(armor_entry ~= nil, "R2-M1: found Old Boots (armor) under Bag All tab")
	d:mobileSelectFrom("inven", armor_entry)
	check(d.selected_obj == armor_entry.object and not d.b_mobile_trade.disabled,
		"R2-M1: Old Boots selected & Sell enabled under All tab")

	-- Track detail updates
	local last_detail = ""
	local orig_sw = d.c_desc.switchItem
	d.c_desc.switchItem = function(self, item, create_if_needed, force)
		last_detail = tostring(create_if_needed or "")
		return orig_sw(self, item, create_if_needed, force)
	end

	-- 10a. Real touch tap on the Weapons category tab icon via Mouse:receiveMouse()
	local inv_u = d.ui_by_ui[d.c_inven]
	local tabs = d.c_inven.c_tabs
	check(tabs ~= nil and tabs.dlist and tabs.dlist[1] and tabs.dlist[1][1] and tabs.dlist[1][1].data.kind == "weapons",
		"R2-M1: located real weapons tab icon at slot 1")
	local tabs_x = (d.display_x or 0) + inv_u.x + (tabs.mouse.delegate_offset_x or 0) + math.floor((tabs.tile_w or 24) * 0.5)
	local tabs_y = (d.display_y or 0) + inv_u.y + (tabs.mouse.delegate_offset_y or 0) + math.floor((tabs.tile_h or 24) * 0.5)
	d.mouse:receiveMouse("left", tabs_x, tabs_y, true)

	check(d.selected_obj == nil, "R2-M1: tapping weapons tab clears hidden armor selected_obj")
	check(d._mobile_side_memory.inven.obj == nil, "R2-M1: tapping weapons tab clears remembered hidden armor")
	check(d.b_mobile_trade.disabled == true, "R2-M1: Sell disabled when armor filtered out")
	check(not last_detail:find("Old Boots", 1, true), "R2-M1: detail pane does not show filtered-out Old Boots")

	-- Switch Shop -> Bag -> Old Boots MUST NOT be resurrected!
	clickWidgetCenter(d, d.b_mobile_tab_store)
	last_detail = ""
	clickWidgetCenter(d, d.b_mobile_tab_inven)
	check(d.selected_obj == nil, "R2-M1: Shop -> Bag does NOT resurrect filtered-out armor")
	check(d.b_mobile_trade.disabled == true, "R2-M1: Sell remains disabled after Shop -> Bag round-trip")
	check(not last_detail:find("Old Boots", 1, true), "R2-M1: detail pane does not resurrect hidden armor")
	check(d:mobileTradeAction() == false and trades == 0, "R2-M1: mobileTradeAction blocked with 0 trades")

	-- 10b. Programmatic switchTab({ kind = "weapons" }) also never retains hidden armor (and empty quests tab clears selection)
	d.c_inven:switchTab({ kind = "all" })
	for _, e in ipairs(d.c_inven.inven_list) do
		if e.object and e.object.name == "Old Boots" then armor_entry = e break end
	end
	d:mobileSelectFrom("inven", armor_entry)
	d.c_inven:switchTab({ kind = "weapons" })
	check(d.selected_obj ~= armor_entry.object and d._mobile_side_memory.inven.obj ~= armor_entry.object,
		"R2-M1: programmatic switchTab('weapons') never retains hidden armor")
	d.c_inven:switchTab({ kind = "quests" })
	check(d.selected_obj == nil and d._mobile_side_memory.inven.obj == nil and d.b_mobile_trade.disabled == true,
		"R2-M1: empty category switchTab('quests') clears selection & disables Sell")
end

-- =========================================================================
-- SDL3_ttf can produce 33-pixel lines at 170%, leaving less than a button height in the body.
for _, title_h in ipairs({30, 33}) do
	mock_mobile = true
	local g = resetEnv(360, 240, 1, "zh_hans", 170)
	setFontScale(170, 33)
	ShowStore.font_bold_h = title_h
	local actor, store, shop, bag, price = makeActorAndStore()
	g.player = actor
	local d = ShowStore.new("Shop", shop, bag, nil, nil, function() end, function() return "" end, price, true, true, nil, store, actor)
	g:registerDialog(d)
	local y = d.ui_by_ui[d.c_desc].y - d.iy
	local bottom = y + d.c_desc.h
	local compare = d.ui_by_ui[d.b_mobile_compare]
	check(d.font_h == 33 and d.b_mobile_compare.h == 49 and y == compare.y - d.iy + 49,
		"Large font leaves no gap below the compare button")
	if title_h == 30 then
		check(d.ih == 170 and y == 119 and bottom == 120, "Detail occupies [119,120) in a 170px interior")
	end
	for _, button in ipairs({d.b_mobile_trade, d.b_mobile_close}) do
		local top = d.ui_by_ui[button].y - d.iy
		check(top == d.ih - button.h and bottom <= top, ("Detail ends at %d before %s at %d"):format(bottom, button.text, top))
	end
	verifyDialogGeometry(d, "Large store font with title height " .. title_h)
end

for _, scale in ipairs({100, 140, 170}) do
	mock_mobile = true
	local g = resetEnv(1200, 540, 1, "zh_hans", scale)
	local actor, store, shop, bag, price = makeActorAndStore()
	g.player = actor
	local d = ShowStore.new("Shop", shop, bag, nil, nil, function() end, function() return "" end, price, true, true, nil, store, actor)
	g:registerDialog(d)
	check(d.b_mobile_compare.text == "对比:开", "Wide store comparison starts enabled")
	d.b_mobile_compare.fct()
	for _, size in ipairs({{1200,540}, {800,440}, {640,320}, {360,240}, {1200,540}}) do
		g.w, g.h = size[1], size[2]
		mock_safe = {x=0, y=0, w=g.w, h=g.h}
		d:reclampToSafeArea()
		d:updateStore()
		local btn, detail = d.b_mobile_compare, d._mobile_panes.detail
		local entry = d.ui_by_ui[btn]
		local x = entry.x - d.ix
		check(d.mobile_compare == false and btn.text == (btn.w < 78 and "比:关" or "对比:关"),
			"Disabled comparison persists across resize and store refresh")
		check(x >= detail.x and x + btn.w == d.iw and d.ui_by_ui[d.c_desc].y == entry.y + btn.h + 2,
			"Compare stays inside the detail pane above the description")
		local header = d.c_desc_header
		if header then
			local hx = d.ui_by_ui[header].x - d.ix
			check(hx == detail.x and hx + header.w <= x, "Detail header fits beside compare")
		end
		verifyDialogGeometry(d, ("Compare %dx%d at %d"):format(g.w, g.h, scale))
	end
end

-- 11. R2-M2: Full Layout Rebuild on reclampToSafeArea() (3col <-> 2col & Shrink)
-- =========================================================================
do
	local transitions = {
		{ name = "800x440->640x360",  w1 = 800, h1 = 440, w2 = 640, h2 = 360, e1 = true,  e2 = false, pick_side = "inven" },
		{ name = "640x360->800x440",  w1 = 640, h1 = 360, w2 = 800, h2 = 440, e1 = false, e2 = true,  pick_side = "store" },
		{ name = "800x440->720x400",  w1 = 800, h1 = 440, w2 = 720, h2 = 400, e1 = true,  e2 = false, pick_side = "store" },
		{ name = "640x360->320x240",  w1 = 640, h1 = 360, w2 = 320, h2 = 240, e1 = false, e2 = false, pick_side = "inven" },
	}
	for _, tr in ipairs(transitions) do
		mock_mobile = true
		local g = resetEnv(tr.w1, tr.h1, 1.0, "en_US", 100)
		local actor, store_actor, store_inv, bag_inv, descprice = makeActorAndStore()
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
		local d = ShowStore.new("Store: Armory", store_inv, bag_inv, nil, nil, function() end, function() return "" end, descprice, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		check(d._mobile_three_pane == tr.e1, "R2-M2 (" .. tr.name .. "): initial mode match")
		-- Remember items on both sides before reclamp
		local shop_mem_obj = d.c_store.inven_list[2].object
		local bag_mem_obj = d.c_inven.inven_list[1].object
		d:mobileSelectFrom("store", d.c_store.inven_list[2])
		if not d._mobile_three_pane and tr.pick_side == "inven" then
			d:setMobileViewMode("inven")
		end
		if tr.pick_side == "inven" then
			d:mobileSelectFrom("inven", d.c_inven.inven_list[1])
		end
		local expected_obj = (tr.pick_side == "inven") and bag_mem_obj or shop_mem_obj

		-- Mutate safe area & display dimensions, then call reclampToSafeArea()
		mock_safe = { x = 0, y = 0, w = tr.w2, h = tr.h2 }
		g.w, g.h = tr.w2, tr.h2
		d:reclampToSafeArea()

		check(d._mobile_three_pane == tr.e2, "R2-M2 (" .. tr.name .. "): rebuilt mode match (got 3col=" .. tostring(d._mobile_three_pane) .. ")")
		check(d.c_mobile_info.w == d.iw, "R2-M2 (" .. tr.name .. "): top info strip resized to new iw (" .. tostring(d.c_mobile_info.w) .. "==" .. tostring(d.iw) .. ")")
		check(d.selected_side == tr.pick_side and d.selected_obj == expected_obj,
			"R2-M2 (" .. tr.name .. "): preserved selected_side & selected_obj across rebuild")
		check(d._mobile_side_memory.store.obj == shop_mem_obj,
			"R2-M2 (" .. tr.name .. "): preserved store side memory across rebuild")
		if tr.pick_side == "inven" then
			check(d._mobile_side_memory.inven.obj == bag_mem_obj,
				"R2-M2 (" .. tr.name .. "): preserved bag side memory across rebuild")
			if not d._mobile_three_pane then
				check(d.mobile_store_view_mode == "inven" and not d.ui_by_ui[d.c_inven].hidden,
					"R2-M2 (" .. tr.name .. "): 2-col rebuild opens on active Bag tab")
			end
		end
		verifyDialogGeometry(d, "R2-M2:" .. tr.name)

		-- EXIT / Close button MUST still work after rebuild!
		clickWidgetCenter(d, d.b_mobile_close)
		check(g.dialogs[d] == nil, "R2-M2 (" .. tr.name .. "): Close button still exits cleanly after rebuild")
	end
end

-- =========================================================================
-- 12. R2-N1: No Sliver Category Column on Narrow 3-Col Panes (800x440)
-- =========================================================================
do
	-- 800x440 3-col: omits Category sliver so Name gets full width
	mock_mobile = true
	local g1 = resetEnv(800, 440, 1.0, "en_US", 100)
	local actor1, store_actor1, store_inv1, bag_inv1, dp1 = makeActorAndStore()
	g1.player = actor1
	local d1 = ShowStore.new("Store", store_inv1, bag_inv1, nil, nil, function() end, function() return "" end, dp1, true, true, nil, store_actor1, actor1)
	g1:registerDialog(d1)
	local has_cat_narrow_store, has_cat_narrow_inven = false, false
	for _, c in ipairs(d1.c_store.columns) do if c.display_prop == "cat" then has_cat_narrow_store = true end end
	for _, c in ipairs(d1.c_inven.columns) do if c.display_prop == "cat" then has_cat_narrow_inven = true end end
	check(not has_cat_narrow_store and not has_cat_narrow_inven,
		"R2-N1: 800x440 3-col omits narrow sliver Category column (Name gets 100% remaining width)")
	check(#d1.c_store.columns == 3 and #d1.c_inven.columns == 3,
		"R2-N1: 800x440 3-col uses clean 3 columns (Icon, Name, Price)")

	-- 1280x800 3-col: wide enough for readable Category column (>= min_cat_w)
	local g2 = resetEnv(1280, 800, 1.0, "en_US", 100)
	local actor2, store_actor2, store_inv2, bag_inv2, dp2 = makeActorAndStore()
	g2.player = actor2
	local d2 = ShowStore.new("Store", store_inv2, bag_inv2, nil, nil, function() end, function() return "" end, dp2, true, true, nil, store_actor2, actor2)
	g2:registerDialog(d2)
	local cat_col_w = 0
	for _, c in ipairs(d2.c_store.columns) do if c.display_prop == "cat" then cat_col_w = c.width end end
	check(cat_col_w >= 48, "R2-N1: 1280x800 3-col includes readable Category column (w=" .. tostring(cat_col_w) .. " >= 48)")

	local g3 = resetEnv(320, 240, 1.0, "en_US", 170)
	local actor3, store3, stock3, bag3, price3 = makeActorAndStore()
	g3.player = actor3
	local d3 = ShowStore.new("Store", stock3, bag3, nil, nil, function() end, function() return "" end, price3, true, true, nil, store3, actor3)
	g3:registerDialog(d3)
	verifyDialogGeometry(d3, "Narrow shop with 170% font")
	for _, list in ipairs{d3.c_store, d3.c_inven} do
		local cols = list.columns
		check(#cols == 2 and cols[1].display_prop == "name" and cols[2].name == "Price",
			"Keep a price next to the name on narrow panes, even with 170% font")
	end

	check(rng_calls == 0, "All Round-1 regression sections: ZERO RNG calls")
end

-- =========================================================================
-- 13. batch90r2: Stale Quote Lock on yesnoPopup Confirm & Unid Prep Restore
-- =========================================================================
do
	-- 13a. R1-M1 (batch90r2): 200g -> heterogeneous stack 3 + 25 + 2 (qty=3, quoted 30g)
	--      -> drop gold to 15g AND swap 25g member to 1g (live total 6g <= 15g)
	--      -> confirm yesnoPopup -> 0 items transferred, gold stays 15g!
	for _, use_store_method in ipairs({ false, true }) do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, "en_US", 100)
		local m_low = makeObj("Cheap Arrow", { type = "ammo", subtype = "arrow", price_buy = 2 })
		local m_mid = makeObj("Costly Arrow", { type = "ammo", subtype = "arrow", price_buy = 25 })
		local m_swap = makeObj("Swapped 1g Arrow", { type = "ammo", subtype = "arrow", price_buy = 1 })
		local hstack = makeObj("Base Arrow", { type = "ammo", subtype = "arrow", price_buy = 3 })
		hstack.stacked = { m_mid, m_low } -- qty=3 total: 3 + 25 + 2 = 30g
		hstack.getNumber = function(self) return 1 + #self.stacked end
		hstack.forAllStack = function(self, fct)
			if fct(self) then return end
			for i, so in ipairs(self.stacked) do
				if fct(so, i) then break end
			end
		end

		local actor, store_actor, _, bag_inv, dp = makeActorAndStore({ money = 200, store_inv = { hstack } })
		g.player = actor
		g.party = { hasMember = function(_, a) return (a == actor) and { member = true } or nil end }
		if use_store_method then
			store_actor.getObjectPrice = function(_, o, what, nb)
				if o.stacked then
					local take = math.min(nb or 1, #o.stacked + 1)
					local tot = 0
					o:forAllStack(function(so, i)
						if (i or 0) > #o.stacked - take then tot = tot + (so._price_buy or 10) end
					end)
					return tot, take
				end
				return o._price_buy or 10, 1
			end
		end

		local transferred = 0
		local d = ShowStore.new("Store", { hstack }, bag_inv, nil, nil, function(what, o)
			local q = GetQuantity.new("Qty", "How many?", 3, 3, function(qty)
				-- Models mod/class/Store.lua:193-215: quoted price captured in closure!
				local quoted_price = 30
				Dialog:yesnoPopup("Buy", ("Buy %d for %0.2f gold?"):format(qty, quoted_price), function(ok)
					if ok then
						transferred = transferred + qty
						if actor.money >= quoted_price then
							actor.money = actor.money - quoted_price
						end
					end
				end, "Buy", "Cancel")
			end, 1)
			g:registerDialog(q)
		end, function() return "" end, dp, true, true, nil, store_actor, actor)
		g:registerDialog(d)

		local tag = use_store_method and "store:getObjectPrice" or "forAllStack-fallback"
		d:mobileSelectFrom("store", d.c_store.inven_list[1])
		check(d:mobileTradeAction() == true, "batch90r2 R1-M1 (" .. tag .. "): opens GetQuantity")
		local q_dlg = g.dialogs[#g.dialogs]
		q_dlg.c_box.text = "3"; q_dlg.c_box.number = 3
		q_dlg:okclick()
		local yn_dlg = g.dialogs[#g.dialogs]
		local ok_btn
		for _, u in ipairs(yn_dlg.uis) do
			if u.left ~= nil and u.bottom ~= nil and u.ui and u.ui.fct then ok_btn = u.ui break end
		end
		check(ok_btn ~= nil, "batch90r2 R1-M1 (" .. tag .. "): yesnoPopup registered with locked 30g quote")

		-- Drop gold to 15g AND swap 25g member -> 1g member (live total drops from 30g to 6g <= 15g!)
		actor.money = 15
		hstack.stacked[1] = m_swap
		ok_btn.fct()

		check(transferred == 0 and actor.money == 15,
			("batch90r2 R1-M1 (%s): stale 30g quote rejected after swap to 6g + gold drop to 15g (transferred=%d, money=%s)"):format(
				tag, transferred, tostring(actor.money)))
		check(g.dialogs[yn_dlg] == nil, "batch90r2 R1-M1 (" .. tag .. "): rejected yesnoPopup closed cleanly")
	end

	-- 13b. R1-N1 (batch90r2): If object #2 throws during withSafeUnidentifiedInvenNames prep loop,
	--      object #1's raw getName & getDisplayColor slots are unconditionally restored!
	do
		mock_mobile = true
		local g = resetEnv(800, 440, 1.0, "en_US", 100)
		local orig_getname_1 = function(self) return self.name end
		local orig_getcolor_1 = function() return { 255, 165, 0 } end
		local unid_obj_1 = {
			name = "SECRET_OBJ_1",
			type = "weapon",
			subtype = "longsword",
			cost = 25,
			encumber = 2,
			isIdentified = function() return false end,
			getName = orig_getname_1,
			getDisplayColor = orig_getcolor_1,
			getNumber = function() return 1 end,
			forAllStack = function(self, fn) fn(self) end,
		}
		local exploding_obj_2 = setmetatable({}, {
			__index = function() error("prep __index explosion") end,
		})
		local actor, store_actor, _, bag_inv, dp = makeActorAndStore({
			store_inv = { unid_obj_1, exploding_obj_2 },
		})
		g.player = actor

		local ok_prep, err_prep = pcall(ShowStore.new, "Store", { unid_obj_1, exploding_obj_2 }, bag_inv, nil, nil,
			function() end, function() return "" end, dp, true, true, nil, store_actor, actor)
		check(not ok_prep and tostring(err_prep):find("prep __index explosion", 1, true) ~= nil,
			"batch90r2 R1-N1: throwing __index in object #2 surfaces error cleanly")
		check(rawget(unid_obj_1, "getName") == orig_getname_1,
			"batch90r2 R1-N1: object #1 raw getName unconditionally restored after prep error")
		check(rawget(unid_obj_1, "getDisplayColor") == orig_getcolor_1,
			"batch90r2 R1-N1: object #1 raw getDisplayColor unconditionally restored after prep error")
	end

	check(rng_calls == 0, "batch90r2: ZERO RNG calls")
end

real_print(string.format("=== Batch 90 Mobile ShowStore Tests: %d passed, %d failed ===", passed, failed))
if failed > 0 then os.exit(1) end
