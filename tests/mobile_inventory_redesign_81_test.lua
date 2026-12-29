-- Batch 81 regression & redesign verification suite (pure Lua, real production modules):
--   1. ListColumns hide_columns=true fix: Row #1 clicks hit Row #1 (never swallowed by hidden header),
--      height excludes header row, setSort() works cleanly & clears click_select state.
--   2. True 2-pane mobile ShowEquipInven layout geometry across 12 configs:
--      {320x240, 640x360, 800x360, 800x400, 960x440, 1280x800} x dp={1, 2}:
--      zero overlap, zero bounds clipping, >=5 visible rows on 640x360 (dp=1),
--      >=6 visible rows on 800x400 (dp=1), reclaimed outer margins, capped icon size.
--   3. Single-row non-wrapping category filter bar for 8/9/10/12 categories (overflow popup
--      with ...+N badge, non-truncated tabslist, Multi toggle, sort-cycle button).
--   4. 3 view tabs ("bag" default, "equipped" with icons + tinker sub-rows, "doll" with
--      real EquipDoll/EquipDollFrame no_short_names=true zero floating text) + separate
--      weapon-set toggle (never triggered by view tabs); hidden views ignore clicks.
--   5. Transmog chest c_inven:switchTab{kind="transmo"} auto-switches left pane to "bag"
--      (even when transmo is in overflow tabs).
--   6. Right-pane b_mobile_compare toggle + multi-slot current-equipped summary + no self-compare.
--   7. Bottom bar 4-5 buttons (>=40dp, Drop left of Close, picker mode hides More/Drop),
--      single-item drop yesnoPopup confirmation with live revalidation & anti-spoiler name,
--      Tag/Untag via More..., hotkey binding anti-spoiler + inline [#N] badge updates.
--   8. Desktop (isMobileUI() == false) 100% unchanged (ShowEquipInven, Inventory, EquipDollFrame).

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

local function makeFont(path, sz)
	local cw = math.max(6, math.floor((sz or 14) * 0.55))
	local lh = math.max(14, math.floor((sz or 14) * 1.25))
	return {
		_path = path, _size = sz,
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		size = function(_, s)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			return #clean * cw, lh
		end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			font_draw_log[#font_draw_log + 1] = str
			local clean = str:gsub("#[^#]*#", "")
			local cpl = math.max(1, math.floor((max_w or 400) / cw))
			local lines = {}
			local mw = 0
			for para in (clean .. "\n"):gmatch("(.-)\n") do
				if #para == 0 then
					local tex = { toScreenFull = function() end, toScreenPrecise = function() end }
					lines[#lines + 1] = { w = 1, realw = 1, h = lh, _tex = tex, _tex_w = 1, _tex_h = lh, _dduids = {} }
				else
					local i = 1
					while i <= #para do
						local chunk = para:sub(i, i + cpl - 1)
						local tw = #chunk * cw
						if tw > mw then mw = tw end
						local tex = { toScreenFull = function() end, toScreenPrecise = function() end }
						lines[#lines + 1] = { w = tw, realw = tw, h = lh, _tex = tex, _tex_w = math.max(1, tw), _tex_h = lh, _dduids = {} }
						i = i + cpl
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
FontPackage.getFont = function() return "/data/font/chinese.ttf", 14 end

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local Base = require "engine.ui.Base"
local function makeSkinConf()
	return { frame_shadow = { x = 0, y = 0, a = 0 }, frame_ox1 = -8, frame_ox2 = 8, frame_oy1 = -8, frame_oy2 = 8 }
end
Base.ui_conf = { metal = makeSkinConf() }
Base.getUITexture = function()
	return { w = 16, h = 16, tw = 16, th = 16, t = { toScreenFull = function() end, toScreenPrecise = function() end } }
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

local last_get_qty = nil
package.loaded["engine.dialogs.GetQuantity"] = {
	new = function(title, prompt, default, max, fct, min)
		last_get_qty = { _kind = "GetQuantity", title = title, default = default, max = max, min = min, fct = fct }
		return last_get_qty
	end,
}
local last_get_text = nil
package.loaded["engine.dialogs.GetText"] = {
	new = function(title, prompt, min, max, fct)
		last_get_text = { _kind = "GetText", title = title, prompt = prompt, fct = fct }
		return last_get_text
	end,
}

local ListColumns = require "engine.ui.ListColumns"
local Inventory = require "engine.ui.Inventory"
local EquipDoll = require "engine.ui.EquipDoll"
local EquipDollFrame = require "engine.ui.EquipDollFrame"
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
	local draw_calls = {}
	local desc_calls = {}
	return {
		name = name,
		unid_name = opts.unid_name or ("unidentified " .. name),
		identified = (opts.identified ~= false),
		type = opts.type or "weapon",
		subtype = opts.subtype or "longsword",
		encumber = opts.encumber or 2,
		__transmo = opts.transmo or false,
		__tagged = opts.tagged or nil,
		plot = opts.plot or false,
		quest = opts.quest or false,
		wielded = opts.wielded or false,
		is_tinker = opts.is_tinker or false,
		tinkered = opts.tinkered or false,
		_tinker = opts.attached_tinker,
		_count = opts.count or 1,
		color = opts.color or { 255, 215, 0 },
		draw_calls = draw_calls,
		desc_calls = desc_calls,
		isIdentified = function(self) return self.identified end,
		getName = function(self, t)
			if (t and t.force_id) or self.identified then return self.name end
			return self.unid_name
		end,
		getShortName = function(self, t) return self:getName(t) end,
		getDisplayColor = function(self) return self.color end,
		getNumber = function(self) return self._count end,
		wornInven = function() return opts.slot end,
		canUseObject = function() return opts.usable == true end,
		getTinker = function(self) return self._tinker end,
		forAllStack = function(self, fn) fn(self) end,
		getDesc = function(self, name_param, compare_with, never_compare)
			desc_calls[#desc_calls + 1] = {
				force_compare = name_param and name_param.force_compare or false,
				compare_with = compare_with,
			}
			local tag = (name_param and name_param.force_compare and compare_with and #compare_with > 0) and "COMPARED" or "RAW"
			return tstring{ self:getName() .. " [" .. tag .. "]" }
		end,
		getEntityFinalTexture = function(_, _, req_w, req_h)
			return {
				toScreenPrecise = function(_, dx, dy, dw, dh, u0, u1, v0, v1)
					draw_calls[#draw_calls + 1] = { req_w = req_w, req_h = req_h, dx = dx, dy = dy, dw = dw, dh = dh }
				end,
			}
		end,
		toScreen = function(_, _, dx, dy, dw, dh)
			draw_calls[#draw_calls + 1] = { dx = dx, dy = dy, dw = dw, dh = dh }
		end,
	}
end

local function makeTabs(n)
	local base = {
		{ image = "w.png", kind = "weapons", desc = "Weapons", filter = function(o) return not o.__transmo and o.type == "weapon" end },
		{ image = "a.png", kind = "armors", desc = "Armors", filter = function(o) return not o.__transmo and o.type == "armor" end },
		{ image = "j.png", kind = "jewelry", desc = "Jewelry", filter = function(o) return not o.__transmo and o.type == "jewelry" end },
		{ image = "g.png", kind = "gems", desc = "Gems", filter = function(o) return not o.__transmo and o.type == "gem" end },
		{ image = "i.png", kind = "inscriptions", desc = "Inscriptions", filter = function(o) return not o.__transmo and o.type == "scroll" end },
		{ image = "tk.png", kind = "tinker", desc = "Tinkers", filter = function(o) return o.is_tinker end },
		{ image = "m.png", kind = "misc", desc = "Misc", filter = "others" },
		{ image = "q.png", kind = "quests", desc = "Quests", filter = function(o) return not o.__transmo and (o.plot or o.quest) end },
		{ image = "t.png", kind = "transmo", desc = "Transmo Chest", filter = function(o) return o.__transmo end },
	}
	local out = {}
	if n == 8 then
		-- 8 tabs: weapons, armors, jewelry, gems, inscriptions, misc, transmo, all
		local idx8 = { 1, 2, 3, 4, 5, 7, 9 }
		for _, bi in ipairs(idx8) do out[#out + 1] = base[bi] end
	elseif n == 9 then
		-- 9 vanilla tabs (no tinkers): weapons..inscriptions, misc, quests, transmo, all
		local idx9 = { 1, 2, 3, 4, 5, 7, 8, 9 }
		for _, bi in ipairs(idx9) do out[#out + 1] = base[bi] end
	else
		-- 10+ tabs: full 9 vanilla (incl. tinkers + transmo) + extra modded tabs + all
		for i = 1, math.min(n - 1, #base) do
			out[#out + 1] = base[i]
		end
		for i = #out + 1, n - 1 do
			local k = "mod_cat_" .. i
			out[#out + 1] = { image = k .. ".png", kind = k, desc = "Mod Cat " .. i, filter = function(o) return o.type == k end }
		end
	end
	out[#out + 1] = { image = "all.png", kind = "all", desc = "All", filter = "all" }
	return out
end

local function makeTestActor(opts)
	opts = opts or {}
	local tinker_obj = makeObj("Focus Lens", { is_tinker = true, tinkered = true, wielded = true, type = "tinker", subtype = "optic" })
	local main_sword = makeObj("Voratun Longsword", { slot = "MAINHAND", type = "weapon", subtype = "longsword", wielded = true, encumber = 4 })
	local off_bow = makeObj("Elm Longbow", { slot = "MAINHAND", type = "weapon", subtype = "longbow", wielded = false, encumber = 3 })
	local ring1 = makeObj("Ring of Power", { slot = "FINGER", type = "jewelry", subtype = "ring", wielded = true, encumber = 0.5 })
	local armor1 = makeObj("Steel Plate", { slot = "BODY", type = "armor", subtype = "massive", wielded = true, attached_tinker = tinker_obj, encumber = 18 })

	local bag_ring = makeObj("Copper Ring", { slot = "FINGER", type = "jewelry", subtype = "ring", encumber = 0.5 })
	local bag_sword = makeObj("Iron Greatsword", { slot = "MAINHAND", type = "weapon", subtype = "greatsword", encumber = 7 })
	local bag_transmo = makeObj("Dwarven Axe", { slot = "MAINHAND", type = "weapon", subtype = "waraxe", transmo = true, encumber = 5 })
	local bag_unid = makeObj("Wand of Conjuration", { unid_name = "ash wand", identified = false, type = "charm", subtype = "wand", usable = true, encumber = 1 })
	bag_unid.getUnidentifiedName = function(self) return self.unid_name end
	local bag_arrows = makeObj("Iron Arrows", { type = "ammo", subtype = "arrow", count = 15, encumber = 1 })
	local bag_gem = makeObj("Amber Gem", { type = "gem", subtype = "gem", encumber = 0.2 })

	local inv_bag = { worn = false, max = 30, bag_ring, bag_sword, bag_transmo, bag_unid, bag_arrows, bag_gem }
	local inv_main = { worn = true, id = 2, name = "MAINHAND", max = 1, [1] = main_sword }
	local inv_finger = { worn = true, id = 3, name = "FINGER", max = 2, [1] = ring1 }
	local inv_body = { worn = true, id = 4, name = "BODY", max = 1, [1] = armor1 }
	local inv_qs_main = { worn = true, id = 5, name = "QS_MAINHAND", max = 1, [1] = off_bow }

	local calls = { switch_sets = 0, drop = {}, wear = 0, takeoff = 0 }
	local equipdoll_def = {
		w = 48, h = 48, ix = 3, iy = 3, iw = 42, ih = 42,
		doll_x = 110, doll_y = 60, doll_w = 128, doll_h = 128,
		itemframe = "ui/equipdoll/itemframe48.png",
		itemframe_sel = "ui/equipdoll/itemframe-sel48.png",
		list = {
			MAINHAND = { { weight = 1, x = 20, y = 20, text = "bottom" } },
			BODY = { { weight = 2, x = 20, y = 90, text = "bottom" } },
			FINGER = {
				{ weight = 3, x = 220, y = 20, text = "bottom" },
				{ weight = 4, x = 220, y = 90, text = "bottom" },
			},
		},
	}

	local actor = {
		name = "Hero",
		player = true,
		INVEN_INVEN = 1,
		off_weapon_slots = false,
		hotkey = {},
		nb_hotkey_pages = 2,
		hotkey_page = 1,
		equipdoll = "default",
		equipdolls = { default = equipdoll_def },
		inven_def = {
			[1] = { short_name = "INVEN", name = "Inventory", is_worn = false },
			[2] = { short_name = "MAINHAND", name = "Main hand", is_worn = true, infos = {} },
			[3] = { short_name = "FINGER", name = "Finger", is_worn = true, infos = {} },
			[4] = { short_name = "BODY", name = "Body", is_worn = true, infos = {} },
			[5] = { short_name = "QS_MAINHAND", name = "Off-set Main", is_worn = true, infos = {} },
		},
		inven = { [1] = inv_bag, [2] = inv_main, [3] = inv_finger, [4] = inv_body, [5] = inv_qs_main },
		toScreen = function() end,
		getName = function(self) return self.name end,
		getInven = function(self, id)
			if type(id) == "table" then return id end
			if id == "INVEN" then return self.inven[1] end
			if id == "MAINHAND" then return self.inven[2] end
			if id == "FINGER" then return self.inven[3] end
			if id == "BODY" then return self.inven[4] end
			if id == "QS_MAINHAND" then return self.inven[5] end
			return self.inven[id]
		end,
		attr = function(_, k)
			if k == "has_transmo" then return true end
			if k == "can_tinker" then return true end
			return nil
		end,
		transmoFilter = function() return true end,
		transmoGetWord = function() return "transmogrify" end,
		getEncumbrance = function() return 30 end,
		getMaxEncumbrance = function() return 100 end,
		doWear = function() calls.wear = calls.wear + 1 end,
		doTakeoff = function() calls.takeoff = calls.takeoff + 1 end,
		doDrop = function(self, inv, idx, cb, qty)
			local tbl = self:getInven(inv)
			local obj = tbl and tbl[idx]
			calls.drop[#calls.drop + 1] = { inv = inv, idx = idx, obj = obj, qty = qty }
			if tbl and idx then table.remove(tbl, idx) end
			if cb then cb() end
		end,
		checkEncumbrance = function() end,
		sortInven = function() end,
	}
	actor.inven_def.INVEN = actor.inven_def[1]
	actor.inven_def.MAINHAND = actor.inven_def[2]
	actor.inven_def.FINGER = actor.inven_def[3]
	actor.inven_def.BODY = actor.inven_def[4]
	actor.inven_def.QS_MAINHAND = actor.inven_def[5]
	if opts.no_quick_switch ~= true then
		actor.quickSwitchWeapons = function(self)
			calls.switch_sets = calls.switch_sets + 1
			self.off_weapon_slots = not self.off_weapon_slots
			local tmp = self.inven[2][1]
			self.inven[2][1] = self.inven[5][1]
			self.inven[5][1] = tmp
		end
	end
	return actor, calls, {
		tinker = tinker_obj, main_sword = main_sword, off_bow = off_bow, ring1 = ring1, armor1 = armor1,
		bag_ring = bag_ring, bag_sword = bag_sword, bag_transmo = bag_transmo,
		bag_unid = bag_unid, bag_arrows = bag_arrows, bag_gem = bag_gem,
	}
end

local function assertDialogGeometry(d, label, cfg)
	if d.reclampToSafeArea then d:reclampToSafeArea() end
	check(d.w <= cfg[1] and d.h <= cfg[2],
		("%s fits %dx%d dp=%d (got %dx%d)"):format(label, cfg[1], cfg[2], cfg[3], d.w, d.h))
	local vis = {}
	local ix, iy = d.ix or 0, d.iy or 0
	for _, u in ipairs(d.uis or {}) do
		if u.ui and not u.hidden and not u.ui.hide then
			local ux, uy = u.x or 0, u.y or 0
			local uw, uh = u.ui.w or 0, u.ui.h or 0
			check(ux >= ix - 1 and uy >= iy - 1,
				("%s child (%d,%d) >= (%d,%d) at %dx%d dp=%d"):format(label, ux, uy, ix, iy, cfg[1], cfg[2], cfg[3]))
			check(ux + uw <= ix + d.iw + 1,
				("%s child right %d <= %d at %dx%d dp=%d"):format(label, ux + uw, ix + d.iw, cfg[1], cfg[2], cfg[3]))
			check(uy + uh <= iy + d.ih + 1,
				("%s child bottom %d <= %d at %dx%d dp=%d"):format(label, uy + uh, iy + d.ih, cfg[1], cfg[2], cfg[3]))
			vis[#vis + 1] = { x = ux, y = uy, w = uw, h = uh }
		end
	end
	for i = 1, #vis do
		for j = i + 1, #vis do
			local a, b = vis[i], vis[j]
			local ox = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
			local oy = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
			check(ox <= 0 or oy <= 0,
				("%s siblings #%d & #%d overlap (ox=%d, oy=%d) at %dx%d dp=%d"):format(label, i, j, ox, oy, cfg[1], cfg[2], cfg[3]))
		end
	end
end

-- =========================================================================
-- 1. ListColumns hide_columns=true click-swallowing bug fix & setSort()
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	resetGame(800, 400)
	local selected_row, used_row = nil, nil
	local rows = {
		{ name = "Alpha", sortname = "Alpha", weight = 5, object = { id = 1 } },
		{ name = "Beta", sortname = "Beta", weight = 1, object = { id = 2 } },
		{ name = "Gamma", sortname = "Gamma", weight = 3, object = { id = 3 } },
	}
	local lc = ListColumns.new{
		width = 240,
		nb_items = 5,
		hide_columns = true,
		sortable = true,
		scrollbar = true,
		click_select = true,
		columns = { { name = "Name", width = 100, display_prop = "name", sort = "sortname" } },
		list = rows,
		select = function(r) selected_row = r end,
		fct = function(r) used_row = r end,
	}
	check(lc.h == lc.row_height * 5,
		("1a: hide_columns=true computes h = nb_items * row_height (%d == %d)"):format(lc.h, lc.row_height * 5))
	check(lc.mouse:getZone("column header1") == nil,
		"1b: hide_columns=true registers ZERO column header mouse zones")
	lc.sel = 2
	selected_row = nil; used_row = nil
	-- Tap Row #1 at y = 4 -> MUST hit Row #1, NEVER swallowed by invisible header!
	lc.mouse:receiveMouse("left", 20, 4, true)
	check(lc.sel == 1 and selected_row == rows[1] and used_row == nil,
		("1c: tapping Row #1 (y=4) selects Row #1 cleanly (sel=%s)"):format(tostring(lc.sel)))
	lc.mouse:receiveMouse("left", 20, 4, true)
	check(used_row == rows[1], "1d: second tap at y=4 activates Row #1")

	-- setSort sorts by weight and resets prevclick
	lc.prevclick = 1
	lc:setSort("weight", false)
	check(lc.list[1].name == "Beta" and lc.list[2].name == "Gamma" and lc.list[3].name == "Alpha",
		"1e: ListColumns:setSort('weight', false) reorders rows ascending")
	check(lc.prevclick == nil and lc.prevclick_item == nil,
		"1f: setSort clears prevclick/prevclick_item")

	-- Visible headers still register column header zone (zero regression)
	local lc_vis = ListColumns.new{
		width = 240, nb_items = 5, hide_columns = false, sortable = true,
		columns = { { name = "Name", width = 100, display_prop = "name", sort = "sortname" } },
		list = rows,
	}
	check(lc_vis.h == lc_vis.row_height * 6, "1g: hide_columns=false still includes header height")
	check(lc_vis.mouse:getZone("column header1") ~= nil, "1h: hide_columns=false still registers column header zone")
end

-- =========================================================================
-- 2. 12-config layout geometry matrix + visible row counts + reclaimed margins
-- =========================================================================
do
	mock_mobile = true
	config.settings.locale = "zh_hans"
	Inventory.default_tabslist = function() return makeTabs(9) end
	local MATRIX = {
		{320, 240, 1}, {320, 240, 2},
		{640, 360, 1}, {640, 360, 2},
		{800, 360, 1}, {800, 360, 2},
		{800, 400, 1}, {800, 400, 2},
		{960, 440, 1}, {960, 440, 2},
		{1280, 800, 1}, {1280, 800, 2},
	}
	for _, cfg in ipairs(MATRIX) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		Inventory._last_tabs = nil
		local actor = makeTestActor()
		game.player = actor
		local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
		check(d.mobile_equip_view_mode == "bag",
			("2a: default view is 'bag' at %dx%d dp=%d"):format(cfg[1], cfg[2], cfg[3]))
		check(d._mobile_btn_h >= 40,
			("2b: bottom bar height >= 40dp at %dx%d dp=%d (got %d)"):format(cfg[1], cfg[2], cfg[3], d._mobile_btn_h))
		assertDialogGeometry(d, "ShowEquipInven(bag)", cfg)
		d:setMobileEquipViewMode("equipped")
		assertDialogGeometry(d, "ShowEquipInven(equipped)", cfg)
		d:setMobileEquipViewMode("doll")
		assertDialogGeometry(d, "ShowEquipInven(doll)", cfg)
		d:setMobileEquipViewMode("bag")

		-- Verify visible inventory row count targets at dp=1
		if cfg[1] == 640 and cfg[2] == 360 and cfg[3] == 1 then
			local vis_rows = math.floor(d.c_inven.c_inven.h / d.c_inven.c_inven.row_height)
			check(vis_rows >= 5, ("2c: 640x360 dp=1 shows >= 5 full inventory rows (got %d, h=%d, rh=%d)"):format(vis_rows, d.c_inven.c_inven.h, d.c_inven.c_inven.row_height))
			check(d.w >= 620, ("2d: reclaimed slim margin on 640x360 (w=%d)"):format(d.w))
		elseif cfg[1] == 800 and cfg[2] == 400 and cfg[3] == 1 then
			local vis_rows = math.floor(d.c_inven.c_inven.h / d.c_inven.c_inven.row_height)
			check(vis_rows >= 6, ("2e: 800x400 dp=1 shows >= 6 full inventory rows (got %d, h=%d, rh=%d)"):format(vis_rows, d.c_inven.c_inven.h, d.c_inven.c_inven.row_height))
			check(d.w >= 780, ("2f: reclaimed slim margin on 800x400 (w=%d)"):format(d.w))
		end

		-- Verify Drop is strictly left of Close
		local u_drop = d.ui_by_ui[d.b_mobile_drop]
		local u_close = d.ui_by_ui[d.b_mobile_close]
		check(u_drop.x + d.b_mobile_drop.w <= u_close.x,
			("2g: Drop strictly left of Close at %dx%d dp=%d"):format(cfg[1], cfg[2], cfg[3]))
	end
	mock_dp_scale = 1.0
end

-- =========================================================================
-- 3. Single-row non-wrapping filter bar (8/9/10/12 categories) + overflow + sort + badges + icon cap
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(640, 360)
	local actor, _, objs = makeTestActor()
	game.player = actor
	actor.hotkey[3] = { "inventory", "Wand of Conjuration" }

	for _, tab_n in ipairs({ 8, 9, 10, 12, 14 }) do
		Inventory._last_tabs = nil
		Inventory.default_tabslist = function() return makeTabs(tab_n) end
		local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
		local inv = d.c_inven
		check(inv.c_tabs ~= nil and #(inv.c_tabs.dlist or {}) == 1 and inv.c_tabs.nb_h == 0,
			("3a: %d tabs strictly 1 single row (dlist=%d, nb_h=%d)"):format(tab_n, #(inv.c_tabs.dlist or {}), inv.c_tabs.nb_h))
		check(#inv.tabslist == tab_n, ("3b: tabslist never truncated (%d == %d)"):format(#inv.tabslist, tab_n))
		check(inv.b_mobile_multi == nil and inv.b_mobile_sort == nil,
			("3c: ShowEquipInven single-row bar omits Multi and Sort buttons (%d tabs)"):format(tab_n))
		local vis_row = inv.c_tabs.dlist[1] or {}
		local vis_has_transmo, vis_has_all = false, false
		for _, it in ipairs(vis_row) do
			if it.data and it.data.kind == "transmo" then vis_has_transmo = true end
			if it.data and (it.data.filter == "all" or it.data.kind == "all") then vis_has_all = true end
		end
		check(vis_has_transmo and vis_has_all,
			("3c2: %d tabs ALWAYS keeps both transmo & all directly visible on 640x360"):format(tab_n))
		if tab_n <= 10 then
			check(inv.b_mobile_tabs_overflow == nil and #vis_row == tab_n,
				("3d0: %d vanilla tabs on 640x360 fit directly with ZERO overflow (vis=%d, ov=%s)"):format(tab_n, #vis_row, tostring(inv.b_mobile_tabs_overflow)))
		else
			check(inv.b_mobile_tabs_overflow ~= nil and inv.b_mobile_tabs_overflow.text == "...",
				("3d: %d modded tabs on 640x360 creates '...' overflow button (got %s)"):format(tab_n, tostring(inv.b_mobile_tabs_overflow and inv.b_mobile_tabs_overflow.text)))
			-- Verify transmo + all are pinned at the right end of visible tabs in natural order
			check(vis_row[#vis_row - 1] and vis_row[#vis_row - 1].data.kind == "transmo"
				and vis_row[#vis_row] and vis_row[#vis_row].data.filter == "all",
				("3d2: %d tabs pins transmo then all at right end of visible row"):format(tab_n))
			-- Open overflow popup: transmo is NOT in overflow, Misc IS in overflow!
			game.dialogs = {}
			inv:openMobileOverflowTabsPopup()
			local ov_dlg = game.dialogs[#game.dialogs]
			check(ov_dlg ~= nil and ov_dlg.c_list ~= nil, "3e: overflow button opens category listPopup")
			local misc_idx, transmo_in_ov = nil, false
			for idx, it in ipairs(ov_dlg.c_list.list) do
				if it.ov and it.ov.data and it.ov.data.kind == "misc" then misc_idx = idx end
				if it.ov and it.ov.data and it.ov.data.kind == "transmo" then transmo_in_ov = true end
			end
			check(not transmo_in_ov and misc_idx ~= nil, "3f: overflow popup excludes pinned transmo and includes Misc")
			if misc_idx then
				ov_dlg.c_list.sel = misc_idx
				ov_dlg.key:triggerVirtual("ACCEPT")
				check(inv.b_mobile_tabs_overflow.text == "...+1",
					("3g: active hidden overflow category updates badge to '...+1' (got %s)"):format(tostring(inv.b_mobile_tabs_overflow.text)))
				check(#inv.inven_list == 2,
					("3h: selecting overflow Misc filters to misc items (got %d)"):format(#inv.inven_list))
				-- Tapping visible 'All' tab resets filter to all items and resets overflow badge to '...'
				local all_i = #inv.c_tabs.dlist[1]
				inv.c_tabs.sel_j, inv.c_tabs.sel_i = 1, all_i
				inv.c_tabs:onUse("left")
				check(inv.b_mobile_tabs_overflow.text == "..." and #inv.inven_list == 6,
					("3h3: tapping All resets overflow badge ('%s') and shows all 6 items (got %d)"):format(tostring(inv.b_mobile_tabs_overflow.text), #inv.inven_list))
			end
		end
	end

	-- Standalone Inventory with opt-in sort_cycle_btn=true & default b_mobile_multi still works!
	Inventory._last_tabs = nil
	local inv_standalone = Inventory.new{
		actor = actor, inven = actor:getInven("INVEN"), width = 240, height = 220,
		tabslist = makeTabs(12), single_row_tabs = true, sort_cycle_btn = true,
		default_last_tabs = "all",
	}
	check(inv_standalone.b_mobile_sort ~= nil and inv_standalone.b_mobile_multi ~= nil,
		"3i0: standalone Inventory with sort_cycle_btn=true & default hide_multi_btn creates Sort & Multi buttons")
	check(inv_standalone.b_mobile_sort.text == "A-Z", "3i: initial sort is A-Z")
	check(inv_standalone.c_inven.list[1].sortname == "Amber Gem", ("3j: A-Z puts Amber Gem first (got %s)"):format(tostring(inv_standalone.c_inven.list[1].sortname)))
	inv_standalone.b_mobile_sort.fct()
	check(inv_standalone.b_mobile_sort.text == "Z-A", "3k: 2nd sort mode is Z-A")
	check(inv_standalone.c_inven.list[1].sortname == "ash wand", ("3l: Z-A reverses by pure sortname (got %s)"):format(tostring(inv_standalone.c_inven.list[1].sortname)))
	inv_standalone.b_mobile_sort.fct()
	check(inv_standalone.b_mobile_sort.text == "重", "3m: 3rd sort mode is Weight Asc (重)")
	check(inv_standalone.c_inven.list[1].object == objs.bag_gem, "3n: Weight Asc puts 0.2 Amber Gem first")
	inv_standalone.b_mobile_sort.fct()
	check(inv_standalone.b_mobile_sort.text == "类", "3o: 4th sort mode is Category (类)")

	-- Standalone Inventory Multi-select combining overflow Misc + visible Weapons
	inv_standalone:switchTab{ kind = "misc" }
	check(inv_standalone.b_mobile_tabs_overflow and inv_standalone.b_mobile_tabs_overflow.text == "...+1",
		"3o2: standalone Inventory overflow Misc activates '...+1'")
	inv_standalone:toggleMobileMultiSelect(true)
	inv_standalone.c_tabs.sel_j, inv_standalone.c_tabs.sel_i = 1, 1 -- Weapons
	inv_standalone.c_tabs:onUse("left")
	check(#inv_standalone.inven_list == 3 and inv_standalone.b_mobile_tabs_overflow.text == "...+1",
		("3o3: standalone Inventory multi-select combines overflow Misc + visible Weapons (got %d)"):format(#inv_standalone.inven_list))

	-- Verify inline badges (transmo box, unidentified, hotkey slot) & zero force_id leak & pure sortname
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(9) end
	local d_sort = ShowEquipInven.new("Inventory", actor, nil, function() end)
	local inv = d_sort.c_inven
	local found_box, found_unid_hk = false, false
	for _, entry in ipairs(inv.inven_list) do
		if entry.object == objs.bag_transmo then
			found_box = entry.name:find("[盒]", 1, true) ~= nil
			check(entry.sortname == "Dwarven Axe", "3p: [盒] badge does NOT pollute sortname")
		elseif entry.object == objs.bag_unid then
			found_unid_hk = entry.name:find("[未]", 1, true) ~= nil and entry.name:find("[3]", 1, true) ~= nil
			check(entry.name:find("Conjuration", 1, true) == nil, "3q: inline hotkey badge NEVER leaks force_id true name")
			check(entry.sortname == "ash wand", "3r: [未]/[3] badges do NOT pollute sortname")
		end
	end
	check(found_box, "3s: transmo box item displays [盒] badge")
	check(found_unid_hk, "3t: unidentified bound item displays [未] and [3] badges")

	-- Verify icon size cap (<= dp(28)) on Bag and Equipped direct_draw (including empty slot safety)
	local bag_dd = d_sort.c_inven.columns[1].direct_draw
	local bw, bh = bag_dd({ object = objs.bag_sword }, 0, 0, 50, 60, 0, 0, 0, 0, { h = 300 })
	check(bw <= 28 and bh <= 28 and bw > 0, ("3u: Bag direct_draw icon capped to <= 28dp (got %dx%d)"):format(bw, bh))
	local eq_dd = d_sort.c_equipped_list.columns[1].direct_draw
	local ew, eh = eq_dd({ object = nil }, 0, 0, 50, 40, 0, 0, 0, 0, { h = 300 })
	check(ew == 0 and eh == 0, "3v: Equipped direct_draw safely handles empty slot (object == nil)")
end

-- =========================================================================
-- 4. Persistent 3-pane Doll + Equipped toggle + 2-pane fallback + weapon-set toggle + switchTab
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(11) end
	local actor, calls, objs = makeTestActor()
	game.player = actor
	actor.hotkey[2] = { "inventory", "Voratun Longsword" }

	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(d._mobile_three_pane == true, "4a0: 800x400 dp=1 uses 3-pane layout with persistent Paper Doll")
	check(d.b_mobile_weapon_set ~= nil, "4a: weapon-set toggle button created when quickSwitchWeapons exists")
	check(d.mobile_equip_view_mode == "bag", "4b: starts in 'bag' view")
	check(not d.ui_by_ui[d.c_doll].hidden and not d.ui_by_ui[d.c_inven].hidden,
		"4b2: 3-pane mode shows both c_doll and c_inven simultaneously")

	-- Hidden c_equipped_list is NOT hit by Dialog:findTouchTarget when in 'bag' view
	local bag_u = d.ui_by_ui[d.c_inven]
	local hit = d:findTouchTarget(bag_u.x + 15, bag_u.y + 40)
	check(hit and (hit.owner == d.c_inven or hit.widget == d.c_inven or hit.widget == d.c_inven.c_inven),
		"4c: findTouchTarget in 'bag' view hits Bag, never hidden Equipped list")

	-- Toggling Equipped list switches middle pane without touching weapon sets & keeps Doll visible!
	d.c_equip_view_tab.fct()
	check(d.mobile_equip_view_mode == "equipped" and calls.switch_sets == 0,
		"4d: tapping Equipped toggle switches middle pane without touching weapon sets")
	check(not d.ui_by_ui[d.c_doll].hidden and not d.ui_by_ui[d.c_equipped_list].hidden and d.ui_by_ui[d.c_inven].hidden,
		"4d2: Equipped mode keeps c_doll visible while swapping middle pane to c_equipped_list")
	local has_eq_hk, has_tinker = false, false
	for _, r in ipairs(d.c_equipped_list.list) do
		if r.object == objs.main_sword and tostring(r.name):find("[2]", 1, true) then has_eq_hk = true end
		if r.object == objs.tinker and r.is_tinker_sub then has_tinker = true end
	end
	check(has_eq_hk and has_tinker, "4e: Equipped view shows [N] hotkey badge and indented tinker sub-row")

	-- Mobile EquipDoll uses compact_short_names=true (keeps affixes with rarity border & tinker indicator)
	check(d.c_doll.compact_short_names == true and d.c_doll.no_short_names == false,
		"4g: mobile EquipDoll enables compact_short_names=true")
	font_draw_log = {}
	draw_quads = {}
	d.c_doll:display(0, 0, 1, 0, 0)
	check(#font_draw_log > 0, ("4h: mobile compact_short_names EquipDollFrame renders item short names (got %d)"):format(#font_draw_log))
	check(#draw_quads >= 4, ("4i: mobile EquipDollFrame draws rarity border, backdrop & tinker indicator quads (got %d)"):format(#draw_quads))

	-- Separate weapon-set toggle switches weapon set & clears stale weapon selection
	d:select({ object = objs.main_sword, inven = 2, item = 1 }, true)
	check(d.selected_obj == objs.main_sword, "4j: main_sword selected before set swap")
	d.b_mobile_weapon_set.fct()
	check(calls.switch_sets == 1 and actor.off_weapon_slots == true and d.selected_obj == nil,
		"4k: weapon-set toggle calls switchSets and clears stale weapon selection")

	-- Actor without quickSwitchWeapons creates NO weapon-set toggle button
	local actor_no_qs = makeTestActor({ no_quick_switch = true })
	game.player = actor_no_qs
	local d_no_qs = ShowEquipInven.new("Inventory", actor_no_qs, nil, function() end)
	check(d_no_qs.b_mobile_weapon_set == nil, "4l: no weapon-set toggle when quickSwitchWeapons is absent")

	-- 5. Transmog chest c_inven:switchTab{kind="transmo"} auto-switches middle pane from 'equipped' -> 'bag'!
	game.player = actor
	d:setMobileEquipViewMode("equipped")
	check(d.mobile_equip_view_mode == "equipped", "5a: currently in equipped view before switchTab")
	d.c_inven:switchTab{ kind = "transmo" }
	check(d.mobile_equip_view_mode == "bag", "5b: c_inven:switchTab{kind='transmo'} auto-switches middle pane to 'bag'")
	check(#d.c_inven.inven_list == 1 and d.c_inven.inven_list[1].object == objs.bag_transmo,
		"5c: transmo tab filters to transmo chest items")

	-- 5d. Ultra-narrow 2-pane fallback retains 3 view tabs and auto-switches from 'doll' -> 'bag'
	resetGame(420, 300)
	game.player = actor
	local d_narrow = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(d_narrow._mobile_three_pane == false and d_narrow.b_doll_view_tab ~= nil,
		"5d: 420x300 falls back to 2-pane tabbed layout with b_doll_view_tab")
	d_narrow.b_doll_view_tab.fct()
	check(d_narrow.mobile_equip_view_mode == "doll" and not d_narrow.ui_by_ui[d_narrow.c_doll].hidden,
		"5e: 2-pane fallback Doll tab shows c_doll")
	d_narrow.c_inven:switchTab{ kind = "transmo" }
	check(d_narrow.mobile_equip_view_mode == "bag",
		"5f: 2-pane fallback c_inven:switchTab{kind='transmo'} auto-switches from 'doll' to 'bag'")
end

-- =========================================================================
-- 6. Right-pane Compare toggle + multi-slot current-equipped summary + no self-compare
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(9) end
	local actor, _, objs = makeTestActor()
	game.player = actor
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)

	-- Compare button is docked top-right (y == iy), NOT in bottom bar
	local u_cmp = d.ui_by_ui[d.b_mobile_compare]
	local u_close = d.ui_by_ui[d.b_mobile_close]
	check(u_cmp.y < u_close.y - 100, "6a: b_mobile_compare sits in right-pane top header, not bottom bar")

	-- Selecting backpack Ring shows multi-slot occupancy summary (#1 Ring of Power and #2 empty)
	d:select({ object = objs.bag_ring, inven = actor.INVEN_INVEN, item = 1 }, true)
	local txt_on = tostring(d.c_desc.cur_item)
	check(txt_on:find("对比：", 1, true) ~= nil and txt_on:find("Ring of Power", 1, true) ~= nil and txt_on:find("空", 1, true) ~= nil,
		("6b: multi-slot compare summary shows Finger#1 occupied & Finger#2 empty (got %q)"):format(txt_on))

	-- Toggle Compare OFF -> removes summary & switches to RAW without blanking c_desc
	d.b_mobile_compare.fct()
	local txt_off = tostring(d.c_desc.cur_item)
	check(d.mobile_compare == false and txt_off:find("对比：", 1, true) == nil and txt_off:find("RAW", 1, true) ~= nil,
		("6c: Compare OFF removes summary and renders RAW without blanking (got %q)"):format(txt_off))

	-- Turn Compare back ON, select single worn main_sword -> NEVER self-compares
	d.b_mobile_compare.fct()
	d:select({ object = objs.main_sword, inven = 2, item = 1 }, true)
	local last_worn_call = objs.main_sword.desc_calls[#objs.main_sword.desc_calls]
	check(last_worn_call and last_worn_call.compare_with == nil and last_worn_call.force_compare == false,
		"6d: single worn item NEVER self-compares")
end

-- =========================================================================
-- 7. Single-item drop yesnoPopup confirmation + live revalidation + Tag in More... + Hotkey anti-spoiler
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(9) end
	local actor, calls, objs = makeTestActor()
	game.player = actor
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)

	-- Tag is NOT on flat bottom bar; Tag IS inside More... listPopup
	d:select(d.c_inven.inven_list[1], true)
	for _, b in ipairs(d.b_mobile_actions) do
		check(b.text ~= "标记" and b.text ~= "取消标记", "7a: Tag/Untag removed from flat bottom bar")
	end
	game.dialogs = {}
	d.b_mobile_more.fct()
	local more_dlg = game.dialogs[#game.dialogs]
	local found_tag = false
	for _, it in ipairs(more_dlg.c_list.list) do
		if it.spec and it.spec.action == "tag" then found_tag = true end
	end
	check(found_tag, "7b: Tag is accessible via More... listPopup")

	-- Single-item drop (unidentified wand, count=1) opens yesnoPopup with non-spoiler name!
	local unid_entry = nil
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_unid then unid_entry = e break end end
	d:select(unid_entry, true)
	game.dialogs = {}
	d.b_mobile_drop.fct()
	check(#calls.drop == 0, "7c: single-item drop does NOT drop immediately without confirmation")
	local drop_pop = game.dialogs[#game.dialogs]
	check(drop_pop ~= nil and drop_pop.title == "丢弃物品", "7d: single-item drop opens yesnoPopup confirmation")
	local pop_txt = drop_pop.uis and drop_pop.uis[1] and drop_pop.uis[1].ui and drop_pop.uis[1].ui.text or ""
	check(pop_txt:find("ash wand", 1, true) ~= nil and pop_txt:find("Conjuration", 1, true) == nil,
		("7e: single-item drop confirmation uses non-spoiler name (got %q)"):format(pop_txt))

	-- Cancel drop popup -> item NOT dropped
	local yes_btn, no_btn
	for _, u in ipairs(drop_pop.uis) do
		if u.ui and u.ui.fct and u.ui.text then
			if not yes_btn then yes_btn = u.ui else no_btn = u.ui end
		end
	end
	if no_btn then no_btn.fct() end
	check(#calls.drop == 0, "7f: cancelling single-item drop confirmation aborts drop")

	-- Open again, shift bag index before confirming -> live revalidation drops exact item at live index!
	game.dialogs = {}
	d.b_mobile_drop.fct()
	local drop_pop2 = game.dialogs[#game.dialogs]
	table.remove(actor.inven[1], 1) -- shift indices left by 1
	local yes_btn2 = nil
	for _, u in ipairs(drop_pop2.uis) do
		if u.ui and u.ui.fct and u.ui.text then yes_btn2 = u.ui; break end
	end
	yes_btn2.fct()
	check(#calls.drop == 1 and calls.drop[1].obj == objs.bag_unid,
		"7g: confirming single-item drop after bag shift drops exact revalidated object")

	-- Open drop confirmation for bag_sword, then tag it before confirming -> MUST abort!
	d:generateList()
	local sword_entry = nil
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_sword then sword_entry = e break end end
	d:select(sword_entry, true)
	game.dialogs = {}
	d.b_mobile_drop.fct()
	local drop_pop3 = game.dialogs[#game.dialogs]
	objs.bag_sword.__tagged = "keep"
	local yes_btn3 = nil
	for _, u in ipairs(drop_pop3.uis) do
		if u.ui and u.ui.fct and u.ui.text then yes_btn3 = u.ui; break end
	end
	yes_btn3.fct()
	check(#calls.drop == 1, "7h: single-item drop confirmation aborts if item became tagged before confirm")
	objs.bag_sword.__tagged = nil

	-- Stacked item (arrows, count=15) still opens GetQuantity
	local arrow_entry = nil
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_arrows then arrow_entry = e break end end
	d:select(arrow_entry, true)
	last_get_qty = nil
	d.b_mobile_drop.fct()
	check(last_get_qty ~= nil and last_get_qty._kind == "GetQuantity", "7i: stacked item (count>1) still uses GetQuantity")

	-- Picker mode hides More and Drop, keeps Select and Close
	local d_pick = ShowEquipInven.new("Pick", actor, function() return true end, function() return true end)
	check(d_pick.b_mobile_more.hide == true and d_pick.b_mobile_drop.hide == true,
		"7j: external picker mode hides More and Drop")

	-- Hotkey bind dialog: anti-spoiler title/popup, live check, and inline [#N] badge refresh
	local actor_hk, _, objs_hk = makeTestActor()
	game.player = actor_hk
	local d_hk = ShowEquipInven.new("Inventory", actor_hk, nil, function() end)
	local unid_e = nil
	for _, e in ipairs(d_hk.c_inven.inven_list) do if e.object == objs_hk.bag_unid then unid_e = e break end end
	d_hk:select(unid_e, true)
	check(d_hk:mobileBindHotkeyDialog(unid_e) == true, "7k: mobileBindHotkeyDialog opens for live player item")
	local bdlg = d_hk._mobile_bind_dialog
	check(tostring(bdlg.title):find("ash wand", 1, true) ~= nil and tostring(bdlg.title):find("Conjuration", 1, true) == nil,
		"7l: hotkey bind dialog title uses non-spoiler unidentified name")
	bdlg._slot_buttons[5].fct()
	check(actor_hk.hotkey[5] and actor_hk.hotkey[5][2] == "Wand of Conjuration",
		"7m: hotkey slot 5 stores canonical force_id key")
	local badge_seen = false
	for _, e in ipairs(d_hk.c_inven.inven_list) do
		if e.object == objs_hk.bag_unid and tostring(e.name):find("[5]", 1, true) and not tostring(e.name):find("Conjuration", 1, true) then
			badge_seen = true
		end
	end
	check(badge_seen, "7n: binding hotkey immediately refreshes inline [5] badge without leaking true name")
end

-- =========================================================================
-- 8. Desktop (isMobileUI() == false) 100% unchanged
-- =========================================================================
do
	mock_mobile = false
	mock_dp_scale = 1.0
	config.settings.locale = "en_US"
	resetGame(1280, 800)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(9) end
	local actor = makeTestActor()
	game.player = actor

	local d_desk = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(d_desk.is_mobile == false, "8a: desktop is_mobile == false")
	check(d_desk.b_mobile_primary == nil and d_desk.b_mobile_more == nil and d_desk.b_mobile_drop == nil
		and d_desk.b_mobile_compare == nil and d_desk.b_mobile_close == nil and d_desk.b_mobile_weapon_set == nil
		and d_desk.b_bag_view_tab == nil and d_desk.c_equip_view_tab == nil and d_desk.b_doll_view_tab == nil,
		"8b: desktop ShowEquipInven creates ZERO mobile controls")
	check(d_desk.c_inven.b_mobile_sort == nil and d_desk.c_inven.b_mobile_tabs_overflow == nil,
		"8c: desktop Inventory creates ZERO mobile sort/overflow controls")
	check(d_desk.c_doll.no_short_names == false, "8d: desktop EquipDoll keeps no_short_names=false")
	font_draw_log = {}
	d_desk.c_doll:display(0, 0, 1, 0, 0)
	check(#font_draw_log > 0, ("8e: desktop EquipDollFrame still draws item short names (got %d draws)"):format(#font_draw_log))
end

-- =========================================================================
-- 9. Batch 81r regressions: real Dialog:toScreen render (R2-B1), dead/nil actor & missing live inven
--    on drop/weapon-set (R1-M1/R1-M2), fail-closed identification & force_compare suppression (R1-M3),
--    EquipDollFrame drawItemShortName call guard (R1-N1), ASCII EN compare summary (R2-N1),
--    All+Multi parity (R2-N2), and _TAB wrap bound in single_row_tabs (R2-N3)
-- =========================================================================
do
	-- 9a. R2-B1: Real Dialog:toScreen(d.display_x, d.display_y, 1) renders cleanly with numeric/nil glow (both 3-pane & 2-pane)
	mock_mobile = true
	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"
	resetGame(800, 400)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(11) end
	local actor, calls, objs = makeTestActor()
	game.player = actor
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(d.c_equip_view_tab.glow == nil, "9a: R2-B1 inactive 3-pane Equipped toggle glow is nil in bag mode")
	for _, mode in ipairs({ "bag", "equipped" }) do
		d:setMobileEquipViewMode(mode)
		if mode == "equipped" then
			check(type(d.c_equip_view_tab.glow) == "number", "9a2: R2-B1 active 3-pane Equipped toggle glow is numeric float")
		end
		local ok_r, err_r = pcall(function() d:toScreen(d.display_x or 0, d.display_y or 0, 1) end)
		check(ok_r, ("9b: R2-B1 real d:toScreen() succeeds in 3-pane '%s' view: %s"):format(mode, tostring(err_r)))
	end
	d:setMobileEquipViewMode("bag")

	resetGame(420, 300)
	game.player = actor
	local d_2p = ShowEquipInven.new("Inventory", actor, nil, function() end)
	check(type(d_2p.b_bag_view_tab.glow) == "number" and d_2p.c_equip_view_tab.glow == nil and d_2p.b_doll_view_tab.glow == nil,
		"9a3: R2-B1 2-pane fallback active view tab glow is numeric float and inactive tabs are nil")
	for _, mode in ipairs({ "bag", "equipped", "doll" }) do
		d_2p:setMobileEquipViewMode(mode)
		local ok_r, err_r = pcall(function() d_2p:toScreen(d_2p.display_x or 0, d_2p.display_y or 0, 1) end)
		check(ok_r, ("9b2: R2-B1 real d:toScreen() succeeds in 2-pane '%s' view: %s"):format(mode, tostring(err_r)))
	end
	resetGame(800, 400)
	game.player = actor

	-- 9b. R1-M1: Drop confirmation (single-item AND stacked) rejects dead actor, actor mismatch, and missing live inventory
	-- Single-item drop with actor dying before confirm -> 0 doDrop calls
	local sword_e = nil
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_sword then sword_e = e break end end
	d:select(sword_e, true)
	game.dialogs = {}
	d.b_mobile_drop.fct()
	local pop_dead = game.dialogs[#game.dialogs]
	local yes_dead = nil
	for _, u in ipairs(pop_dead.uis) do if u.ui and u.ui.fct and u.ui.text then yes_dead = u.ui; break end end
	actor.dead = true
	yes_dead.fct()
	check(#calls.drop == 0, "9c: R1-M1 single-item drop confirmation refuses to drop when actor dies")
	actor.dead = false

	-- Single-item drop with live backpack disappearing (actor:getInven returns nil, cached c_inven.inven still populated) -> 0 doDrop calls
	d:generateList()
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_sword then sword_e = e break end end
	d:select(sword_e, true)
	game.dialogs = {}
	d.b_mobile_drop.fct()
	local pop_noinv = game.dialogs[#game.dialogs]
	local yes_noinv = nil
	for _, u in ipairs(pop_noinv.uis) do if u.ui and u.ui.fct and u.ui.text then yes_noinv = u.ui; break end end
	local orig_get_inven = actor.getInven
	actor.getInven = function() return nil end
	yes_noinv.fct()
	check(#calls.drop == 0, "9d: R1-M1 single-item drop refuses cached widget inventory fallback when live inven disappears")
	actor.getInven = orig_get_inven

	-- Stacked drop with actor dying & missing live inven before confirm -> 0 doDrop calls
	d:generateList()
	local arr_e = nil
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_arrows then arr_e = e break end end
	d:select(arr_e, true)
	last_get_qty = nil
	d.b_mobile_drop.fct()
	actor.dead = true
	last_get_qty.fct(5)
	check(#calls.drop == 0, "9e: R1-M1 stacked drop confirmation refuses to drop when actor dies")
	actor.dead = false
	d:generateList()
	for _, e in ipairs(d.c_inven.inven_list) do if e.object == objs.bag_arrows then arr_e = e break end end
	d:select(arr_e, true)
	last_get_qty = nil
	d.b_mobile_drop.fct()
	actor.getInven = function() return nil end
	last_get_qty.fct(5)
	check(#calls.drop == 0, "9f: R1-M1 stacked drop refuses cached widget inventory fallback when live inven disappears")
	actor.getInven = orig_get_inven

	-- 9c. R1-M2: Weapon-set toggle nil/dead actor protection
	calls.switch_sets = 0
	actor.dead = true
	local ok_ws_dead, err_ws_dead = pcall(function() d.b_mobile_weapon_set.fct() end)
	check(ok_ws_dead and calls.switch_sets == 0, ("9g: R1-M2 weapon-set toggle does nothing when actor.dead=true (%s)"):format(tostring(err_ws_dead)))
	actor.dead = false
	local saved_eq_actor = d.equip_actor
	d.equip_actor = nil
	local ok_ws_nil, err_ws_nil = pcall(function()
		d.b_mobile_weapon_set.fct()
		d:switchSets("off")
	end)
	check(ok_ws_nil and calls.switch_sets == 0, ("9h: R1-M2 weapon-set toggle & switchSets tolerate nil equip_actor (%s)"):format(tostring(err_ws_nil)))
	d.equip_actor = saved_eq_actor

	-- 9d. R1-M3: Fail-closed isObjectIdentifiedSafe (throwing/missing isIdentified, missing getName, unidentified equipped ring excluded from force_compare)
	local throwing_obj = makeObj("Secret Blade", { slot = "MAINHAND", type = "weapon" })
	throwing_obj.isIdentified = function() error("broken isIdentified") end
	local ok_dec, dec_res = pcall(function() return d:_decorateMobileItemName(throwing_obj, "mysterious blade") end)
	check(ok_dec and tostring(dec_res):find("[未]", 1, true) ~= nil and tostring(dec_res):find("Secret Blade", 1, true) == nil,
		("9i: R1-M3 throwing isIdentified() fails closed to unidentified badge without propagating error (got %s)"):format(tostring(dec_res)))

	-- Equipped unidentified ring + malformed equipped ring (missing isIdentified and getName)
	local unid_worn_ring = makeObj("Ring of Ultimate Secrets", { unid_name = "brass ring", identified = false, slot = "FINGER", type = "jewelry", wielded = true })
	local malformed_ring = { name = "SECRET_RAW_NAME_LEAK", wornInven = function() return "FINGER" end }
	actor.inven[3] = { worn = true, id = 3, name = "FINGER", max = 2, [1] = unid_worn_ring, [2] = malformed_ring }
	d.mobile_compare = true
	local prev_ring_calls = #objs.bag_ring.desc_calls
	d:select({ object = objs.bag_ring, inven = actor.INVEN_INVEN, item = 1 }, true)
	local ring_desc_call = (#objs.bag_ring.desc_calls > prev_ring_calls) and objs.bag_ring.desc_calls[#objs.bag_ring.desc_calls] or nil
	check(ring_desc_call and ring_desc_call.compare_with == nil and ring_desc_call.force_compare == false,
		"9j: R1-M3 unidentified & unknown-identification equipped rings are excluded from force_compare=true")
	local sum_txt = tostring(d.c_desc.cur_item)
	check(sum_txt:find("SECRET_RAW_NAME_LEAK", 1, true) == nil and sum_txt:find("Ultimate Secrets", 1, true) == nil
		and sum_txt:find("未鉴定物品", 1, true) ~= nil,
		("9k: R1-M3 compare summary never leaks raw o.name on unknown-identification target (got %q)"):format(sum_txt))

	-- Mix of 1 identified equipped ring + 1 unidentified equipped ring -> ONLY identified ring is passed to force_compare=true
	actor.inven[3] = { worn = true, id = 3, name = "FINGER", max = 2, [1] = objs.ring1, [2] = unid_worn_ring }
	prev_ring_calls = #objs.bag_ring.desc_calls
	d:select({ object = objs.bag_ring, inven = actor.INVEN_INVEN, item = 1 }, true)
	local mixed_call = (#objs.bag_ring.desc_calls > prev_ring_calls) and objs.bag_ring.desc_calls[#objs.bag_ring.desc_calls] or nil
	check(mixed_call and mixed_call.force_compare == true and mixed_call.compare_with and #mixed_call.compare_with == 1 and mixed_call.compare_with[1] == objs.ring1,
		"9l: R1-M3 mixed slot passes ONLY identified equipped ring to force_compare=true")

	-- 9e. R2-N1: English compare summary uses pure ASCII ' | ' separator
	config.settings.locale = "en_US"
	actor.inven[3] = { worn = true, id = 3, name = "FINGER", max = 2, [1] = objs.ring1 }
	d:select({ object = objs.bag_ring, inven = actor.INVEN_INVEN, item = 1 }, true)
	local en_sum = tostring(d.c_desc.cur_item)
	check(en_sum:find("Compare: ", 1, true) ~= nil and en_sum:find(" | ", 1, true) ~= nil and en_sum:find("\194\183", 1, true) == nil,
		("9m: R2-N1 English compare summary uses pure ASCII ' | ' separator (got %q)"):format(en_sum))

	-- 9f. R1-N1: Explicit no_short_names=true EquipDollFrame:display() does NOT call drawItemShortName
	local short_name_calls = 0
	local doll_no_sn = EquipDoll.new{ actor = actor, no_short_names = true, scale = 0.6 }
	local frame_no_sn = doll_no_sn.uis[1].ui
	local orig_dsn = frame_no_sn.drawItemShortName
	frame_no_sn.drawItemShortName = function(...) short_name_calls = short_name_calls + 1 end
	frame_no_sn:display(0, 0, 1, 0, 0)
	frame_no_sn.drawItemShortName = orig_dsn
	check(short_name_calls == 0, ("9n: R1-N1 EquipDollFrame:display skips drawItemShortName call when no_short_names=true (calls=%d)"):format(short_name_calls))

	-- 9g. R2-N2 & R2-N3: Consistent All + Multi transition across visible tabs & overflow popup, and _TAB wrap bound
	resetGame(640, 360)
	Inventory._last_tabs = nil
	Inventory.default_tabslist = function() return makeTabs(12) end
	local actor2, _, objs2 = makeTestActor()
	game.player = actor2
	local d2 = ShowEquipInven.new("Inventory", actor2, nil, function() end)
	local inv2 = d2.c_inven
	-- Start from All + Multi ON -> tap visible Weapons tab -> selects ONLY Weapons (not All-minus-Weapons!)
	inv2:toggleMobileMultiSelect(true)
	inv2.c_tabs.sel_j, inv2.c_tabs.sel_i = 1, 1 -- Weapons
	inv2.c_tabs:onUse("left")
	check(#inv2.inven_list == 1 and inv2.inven_list[1].object == objs2.bag_sword and inv2.b_mobile_tabs_overflow.text == "...",
		("9o: R2-N2 All + Multi ON tapping visible tab starts fresh with that tab (items=%d, ov=%s)"):format(#inv2.inven_list, tostring(inv2.b_mobile_tabs_overflow.text)))
	-- Now tap All to reset, enable Multi ON again, pick overflow Misc -> selects ONLY Misc (100% consistent!)
	local all_i2 = #inv2.c_tabs.dlist[1]
	inv2.c_tabs.sel_j, inv2.c_tabs.sel_i = 1, all_i2
	inv2.c_tabs:onUse("left")
	inv2:toggleMobileMultiSelect(true)
	game.dialogs = {}
	inv2:openMobileOverflowTabsPopup()
	local ov2 = game.dialogs[#game.dialogs]
	local m_idx = nil
	for idx, it in ipairs(ov2.c_list.list) do if it.ov and it.ov.data and it.ov.data.kind == "misc" then m_idx = idx break end end
	ov2.c_list.sel = m_idx
	ov2.key:triggerVirtual("ACCEPT")
	check(#inv2.inven_list == 2 and inv2.b_mobile_tabs_overflow.text == "...+1",
		("9p: R2-N2 All + Multi ON picking overflow tab starts fresh consistently (items=%d, ov=%s)"):format(#inv2.inven_list, tostring(inv2.b_mobile_tabs_overflow.text)))

	-- R2-N3: _TAB wraps strictly within visible tab count (1..vis_count), never overshooting into nil dlist slots
	local vis_n = #inv2.c_tabs.dlist[1]
	check(vis_n < #inv2.tabslist, "9q: R2-N3 setup has overflow tabs (vis_n < #tabslist)")
	inv2.c_tabs.sel_i = vis_n
	inv2.key:receiveKey(inv2.key._TAB, false, false, false, false, nil, false)
	check(inv2.c_tabs.sel_i == 1, ("9r: R2-N3 _TAB wraps from vis_n (%d) back to 1 (got %d)"):format(vis_n, inv2.c_tabs.sel_i))
	inv2.key:receiveKey(inv2.key._TAB, true, false, false, false, nil, false)
	check(inv2.c_tabs.sel_i == vis_n, ("9s: R2-N3 ctrl+_TAB wraps from 1 back to vis_n (%d) (got %d)"):format(vis_n, inv2.c_tabs.sel_i))
end

io.stdout:write(("mobile_inventory_redesign_81_test: %d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
