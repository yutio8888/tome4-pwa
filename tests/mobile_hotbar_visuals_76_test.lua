-- Regression test suite for Batch 76:
--   Fix 1: Visually distinguish item-activated talents vs native talents on mobile hotbar
--          (distinct bronze-gold frame, bottom-left mini item thumbnail / dot, cooldown frame preservation,
--           unidentified non-spoiler, desktop 100% zero regression).
--   Fix 2: Show attached talent icon + bottom-left mini item thumbnail & detail line in MobileHotkeyPicker
--          (initial scan + equipped upgrade overwrite, unidentified non-spoiler).
--   Fix 3: One-screen zero-scroll multi-column button grid for Hotkey Page Picker
--          (pure layout geometry across resolutions/dp + real Dialog/Button interaction + modded total & fallback).
--   Fix 4: Bottom-pinned targeting info banner (dock = "bottom") so top Buff/Debuff strip never jumps,
--          plus bottom-dock awareness in computeTargetSafeTileRect.

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/thirdparty/?.lua;game/?.lua;" .. package.path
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

local function rectsOverlap(a, b)
	return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local function rectInside(inner, outer)
	return inner.x >= outer.x and inner.y >= outer.y
		and (inner.x + inner.w) <= (outer.x + outer.w)
		and (inner.y + inner.h) <= (outer.y + outer.h)
end

-- =========================================================================
-- Harness: real production UI / Dialog / Button / HotkeysIconsDisplay / Mobile / MobileHotkeyPicker
-- =========================================================================
local mock_mobile = true
local mock_dp_scale = 1.0
local mock_safe = { x = 0, y = 0, w = 800, h = 480 }
local mock_locale = "en_US"
local haptic_calls = {}
local draw_quad_calls = {}
local draw_quad_part_calls = {}
local draw_frame_calls = {}

_G._t = function(s) return s end
_G.config = {
	settings = {
		locale = "en_US",
		screen_zoom = 1,
		font_scale = 1,
		tome = {
			hotkey_icons = true,
			hotkey_icons_size = 48,
		},
	},
}
package.loaded["config"] = _G.config
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	BLACK = { r = 0, g = 0, b = 0 },
	GOLD = { r = 255, g = 215, b = 0 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
	LIGHT_GREEN = { r = 144, g = 238, b = 144 },
}
_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_mobile end,
	isZhHans = function() return type(config.settings.locale) == "string" and config.settings.locale:sub(1, 2) == "zh" end,
	dp = function(v) return math.floor(v * mock_dp_scale + 0.5) end,
	getSafeArea = function() return mock_safe end,
	getHudSafeArea = function() return mock_safe end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	minBound = function(v, lo, hi)
		if v < lo then return lo end
		if hi and v > hi then return hi end
		return v
	end,
	maxBound = function(v, lo, hi)
		if hi and v > hi then return hi end
		if lo and v < lo then return lo end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v > hi then return lo end
		if v < lo then return hi end
		return v
	end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	haptic = function(kind) haptic_calls[#haptic_calls + 1] = kind end,
}

table.clone = function(t)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = v end
	return r
end
table.merge = function(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do dst[k] = v end
	return dst
end
table.update = function(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do
		if dst[k] == nil then dst[k] = v end
	end
	return dst
end
table.reverse = function(t)
	local r = {}
	for k, v in pairs(t) do r[v] = k end
	return r
end
string.split = function(self, sep)
	local out = {}
	for part in tostring(self):gmatch("[^" .. (sep or "%s") .. "]+") do
		out[#out + 1] = part
	end
	return out
end
string.toTString = function(s) return { tostring(s) } end
string.toString = function(s) return tostring(s) end

local function makeFont(sz)
	sz = sz or 12
	local style = "normal"
	local cw = math.max(5, math.floor(sz * 0.55))
	local lh = math.max(10, math.floor(sz * 1.25))
	return {
		lineSkip = function() return lh end,
		size = function(_, s)
			local clean = tostring(s or ""):gsub("#[^#]*#", "")
			return #clean * cw, lh
		end,
		setStyle = function(_, st) style = st or "normal" end,
		getStyle = function() return style end,
		draw = function(_, s, w)
			local clean = tostring(s or ""):gsub("#[^#]*#", "")
			local tw = math.max(4, #clean * cw)
			if w and w > 0 then tw = math.min(tw, w) end
			return {
				{
					w = tw, h = lh,
					_tex_w = tw, _tex_h = lh,
					_tex = { toScreenFull = function() end },
				},
			}, 1, tw
		end,
	}
end

_G.core = {
	display = {
		size = function() return mock_safe.w, mock_safe.h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getTextBlended = function() return true end,
		getBreakTextAllCharacter = function() return false end,
		newFont = function(_, sz) return makeFont(sz) end,
		newSurface = function(w, h)
			return {
				w = w, h = h,
				erase = function() end,
				merge = function() end,
				glTexture = function() return { toScreenFull = function() end }, w, h end,
			}
		end,
		loadImage = function()
			return {
				getSize = function() return 16, 16 end,
				glTexture = function() return { toScreenFull = function() end }, 16, 16 end,
			}
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quad_calls[#draw_quad_calls + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		drawQuadPart = function(x, y, w, h, angle, r, g, b, a)
			draw_quad_part_calls[#draw_quad_part_calls + 1] = { x = x, y = y, w = w, h = h, angle = angle, r = r, g = g, b = b, a = a }
		end,
		glScissor = function() end,
		glScale = function() end,
		glTranslate = function() end,
		forceRedraw = function() end,
	},
	key = {
		set_current_handler = function() end,
		modState = function() return false end,
		setTextInput = function() return true end,
	},
	mouse = {
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
	},
	game = {
		getTime = function() return 1000 end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
	},
}
_G.fs = {
	exists = function(p) local f = io.open(p, "r"); if f then f:close(); return true end return false end,
}

local FontPackage = require "engine.FontPackage"
FontPackage.getFont = function() return "/data/font/DroidSans.ttf", 14 end
FontPackage.forceId = function() end

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local Base = require "engine.ui.Base"
local function makeSkinConf()
	return { frame_shadow = { x = 0, y = 0, a = 0 }, frame_ox1 = -8, frame_ox2 = 8, frame_oy1 = -8, frame_oy2 = 8 }
end
Base.ui_conf = { metal = makeSkinConf(), parchment = makeSkinConf(), deathbox = makeSkinConf() }
Base.getUITexture = function() return { w = 16, h = 16, tw = 16, th = 16, t = { toScreenFull = function() end } } end
Base.makeFrame = function(_, _, w, h, iw, ih)
	local fw, fh = w or ((iw or 20) + 8), h or ((ih or 20) + 8)
	local b = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 }
	return { w = fw, h = fh, a = 1, b1=b, b2=b, b3=b, b4=b, b5=b, b6=b, b7=b, b8=b, b9=b }
end
Base.drawFrame = function(_, frame, x, y, r, g, b, a, w, h)
	draw_frame_calls[#draw_frame_calls + 1] = { frame = frame, x = x, y = y, r = r, g = g, b = b, a = a, w = w, h = h }
end
Base.textureToScreen = function() end
Base.sound = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	return { w = math.min(tw, w or tw), h = th, tw = math.max(1, tw), th = math.max(1, th), t = { toScreenFull = function() end } }
end
Base.font = makeFont(14)
Base.font_h = Base.font:lineSkip()
Base.font_bold = Base.font
Base.font_bold_h = Base.font_h
Base.font_mono = Base.font
Base.font_mono_w = Base.font:size(" ")
Base.font_mono_h = Base.font_h

local Dialog = require "engine.ui.Dialog"
Dialog.font = Base.font
Dialog.font_h = Base.font_h
Dialog.font_bold = Base.font_bold
Dialog.font_bold_h = Base.font_bold_h

local Button = require "engine.ui.Button"
local Map = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.Map"] = Map
package.loaded["engine.Shader"] = { default = {}, cleanup = function() end }
package.loaded["engine.Tiles"] = {
	new = function(w, h) return { w = w, h = h } end,
	loadImage = function() return nil end,
}
package.loaded["engine.Entity"] = {
	new = function(t)
		t.toScreen = t.toScreen or function() end
		return t
	end,
}
package.loaded["engine.ui.ActorFrame"] = { new = function(t) return t end }
package.loaded["engine.LogFlasher"] = { new = function() return {} end }
package.loaded["engine.FlyingText"] = { new = function() return {} end }
package.loaded["engine.Tooltip"] = { new = function() return {} end }
package.loaded["engine.Target"] = { new = function() return {} end }
package.loaded["engine.DebugConsole"] = { new = function() return {} end }
package.loaded["mod.class.uiset.UISet"] = { init = function() end }
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function() end,
	display = function() end,
	displayHotkeys = function() end,
	displayBuffs = function() end,
	handleEffect = function() end,
}

local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
local Mobile = require "mod.class.uiset.Mobile"
local MobileHotkeyPicker = require "mod.dialogs.MobileHotkeyPicker"

local function resetGame(w, h)
	mock_safe = { x = 0, y = 0, w = w or 800, h = h or 480 }
	_G.game = {
		w = mock_safe.w,
		h = mock_safe.h,
		dialogs = {},
		key = KeyBind.new(),
		mouse = Mouse.new(),
		log = function() end,
		logPlayer = function() end,
		onTickEnd = function(_, fn) fn() end,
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
	_G.game.key.formatKeyString = function(_, s) return tostring(s or "1") end
	_G.game.key.findBoundKeys = function() return "1" end
end

local function makeMockEntity(tag, calls_log)
	local e = { _tag = tag }
	e.toScreen = function(self, tiles, x, y, w, h)
		calls_log[#calls_log + 1] = { tag = tag, x = x, y = y, w = w, h = h }
	end
	return e
end

-- =========================================================================
-- SECTION 1: Fix 1 — HotkeysIconsDisplay Mobile vs Desktop Visual Distinction
-- =========================================================================
do
	resetGame(800, 480)
	local toscreen_calls = {}
	local t_flame_icon = makeMockEntity("talent:T_FLAME", toscreen_calls)
	local t_shield_icon = makeMockEntity("talent:T_SHIELD", toscreen_calls)
	local t_torque_icon = makeMockEntity("talent:T_TELEKINETIC_BLAST", toscreen_calls)
	local t_secret_icon = makeMockEntity("talent:T_SECRET_BLAST", toscreen_calls)

	local obj_torque = {
		name = "iron torque of mindblast",
		wielded = true,
		use_talent = { id = "T_TELEKINETIC_BLAST" },
		power = 20, max_power = 20,
		_cd = 0,
		_identified = true,
		getNumber = function() return 1 end,
		isIdentified = function(self) return self._identified end,
		getObjectCooldown = function(self) return self._cd end,
		toScreen = function(self, tiles, x, y, w, h)
			toscreen_calls[#toscreen_calls + 1] = { tag = "obj:torque", x = x, y = y, w = w, h = h }
		end,
	}
	local obj_torque_cd = {
		name = "steel torque on cooldown",
		wielded = true,
		use_talent = { id = "T_TELEKINETIC_BLAST" },
		power = 10, max_power = 20,
		_cd = 6,
		_identified = true,
		getNumber = function() return 1 end,
		isIdentified = function(self) return self._identified end,
		getObjectCooldown = function(self) return self._cd end,
		toScreen = function(self, tiles, x, y, w, h)
			toscreen_calls[#toscreen_calls + 1] = { tag = "obj:torque_cd", x = x, y = y, w = w, h = h }
		end,
	}
	local obj_wand_power = {
		name = "wand of conjuration",
		wielded = false,
		use_no_wear = true,
		use_power = { name = "conjure", power = 10 },
		power = 20, max_power = 20,
		_cd = 0,
		getNumber = function() return 2 end,
		isIdentified = function() return true end,
		getObjectCooldown = function(self) return self._cd end,
		toScreen = function(self, tiles, x, y, w, h)
			toscreen_calls[#toscreen_calls + 1] = { tag = "obj:wand", x = x, y = y, w = w, h = h }
		end,
	}
	local obj_unid = {
		name = "strange charm",
		wielded = true,
		use_talent = { id = "T_SECRET_BLAST" },
		power = 20, max_power = 20,
		_cd = 0,
		getNumber = function() return 1 end,
		isIdentified = function() return false end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(self, tiles, x, y, w, h)
			toscreen_calls[#toscreen_calls + 1] = { tag = "obj:unid", x = x, y = y, w = w, h = h }
		end,
	}
	local obj_disabled = {
		name = "silenced torque",
		wielded = true,
		use_talent = { id = "T_BLOCKED" },
		power = 20, max_power = 20,
		getNumber = function() return 1 end,
		isIdentified = function() return true end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(self, tiles, x, y, w, h)
			toscreen_calls[#toscreen_calls + 1] = { tag = "obj:disabled", x = x, y = y, w = w, h = h }
		end,
	}

	local talents = {
		T_FLAME = { id = "T_FLAME", name = "Flame", display_entity = t_flame_icon },
		T_SHIELD = { id = "T_SHIELD", name = "Shielding", display_entity = t_shield_icon },
		T_TELEKINETIC_BLAST = { id = "T_TELEKINETIC_BLAST", name = "Telekinetic Blast", display_entity = t_torque_icon },
		T_SECRET_BLAST = { id = "T_SECRET_BLAST", name = "Secret Blast", display_entity = t_secret_icon },
		T_BLOCKED = { id = "T_BLOCKED", name = "Blocked Blast", display_entity = t_torque_icon },
	}
	local inv_map = {
		["iron torque of mindblast"] = obj_torque,
		["steel torque on cooldown"] = obj_torque_cd,
		["wand of conjuration"] = obj_wand_power,
		["strange charm"] = obj_unid,
		["silenced torque"] = obj_disabled,
	}
	local actor = {
		changed = true,
		hotkey_page = 1,
		hotkey = {
			[1] = { "talent", "T_FLAME" },
			[2] = { "talent", "T_SHIELD" },
			[3] = { "inventory", "iron torque of mindblast" },
			[4] = { "inventory", "steel torque on cooldown" },
			[5] = { "inventory", "wand of conjuration" },
			[6] = { "inventory", "strange charm" },
			[7] = { "inventory", "silenced torque" },
		},
		talents_cd = {},
		sustain_talents = { T_SHIELD = true },
		getTalentFromId = function(_, tid) return talents[tid] end,
		isTalentCoolingDown = function() return nil end,
		isTalentActive = function(self, tid) return self.sustain_talents[tid] == true end,
		preUseTalent = function(_, t) return t and t.id ~= "T_BLOCKED" end,
		findInAllInventories = function(_, name) return inv_map[name] end,
	}

	local hkd = HotkeysIconsDisplay.new(actor, 10, 20, 460, 120, { 0, 0, 0 }, "/data/font/DroidSansMono.ttf", 10, 48, 48)

	-- 1A. Mobile mode
	mock_mobile = true
	toscreen_calls = {}
	draw_quad_calls = {}
	draw_frame_calls = {}
	actor.changed = true
	hkd:toScreen()

	-- Slot 1: native active talent -> green "ok", not inventory, no sub_entity
	local it1 = hkd.items[1]
	check(it1.frame == "ok" and it1.is_inventory == false and it1.sub_entity == nil,
		"Fix 1 (mobile): native active talent keeps green ok frame and nil sub_entity")
	-- Slot 2: native sustained talent -> yellow "sustain", not inventory
	local it2 = hkd.items[2]
	check(it2.frame == "sustain" and it2.is_inventory == false and it2.sub_entity == nil,
		"Fix 1 (mobile): native sustained talent keeps yellow sustain frame")
	-- Slot 3: ready wielded use_talent item -> bronze-gold "item" frame, main=talent icon, sub_entity=object
	local it3 = hkd.items[3]
	check(it3.e == t_torque_icon and it3.sub_entity == obj_torque and it3.is_inventory == true and it3.frame == "item",
		"Fix 1 (mobile): ready wielded use_talent item uses talent icon + sub_entity + bronze-gold item frame")
	-- Slot 4: wielded use_talent item on cooldown -> keeps red "cooldown" frame (NOT overwritten by sustain/item!)
	local it4 = hkd.items[4]
	check(it4.e == t_torque_icon and it4.sub_entity == obj_torque_cd and it4.is_inventory == true and it4.frame == "cooldown",
		"Fix 1 (mobile): cooling-down wielded use_talent item preserves red cooldown frame")
	-- Slot 5: use_power item -> primary=object, sub_entity=nil, frame="item", count badge "x2"
	local it5 = hkd.items[5]
	check(it5.e == obj_wand_power and it5.sub_entity == nil and it5.is_inventory == true and it5.frame == "item" and it5.badge_br_txt == "x2",
		"Fix 1 (mobile): use_power item keeps object icon, nil sub_entity, item frame, x2 badge")
	-- Slot 6: unidentified use_talent item -> ZERO spoiler (primary=object, sub_entity=nil)
	local it6 = hkd.items[6]
	check(it6.e == obj_unid and it6.sub_entity == nil and it6.is_inventory == true and it6.frame == "item",
		"Fix 1 (mobile): unidentified item does NOT leak use_talent icon or set sub_entity")
	-- Slot 7: wielded item failing preUseTalent -> disabled
	local it7 = hkd.items[7]
	check(it7.frame == "disabled" and it7.sub_entity == obj_disabled,
		"Fix 1 (mobile): wielded item failing preUseTalent stays disabled")

	-- Verify actual frame colors passed to UI:drawFrame
	local fr3 = draw_frame_calls[3]
	check(fr3 and math.abs(fr3.r - 0.82) < 0.01 and math.abs(fr3.g - 0.58) < 0.01 and math.abs(fr3.b - 0.18) < 0.01,
		"Fix 1 (mobile): slot 3 draws bronze-gold item frame color")
	local fr4 = draw_frame_calls[4]
	check(fr4 and math.abs(fr4.r - 0.6) < 0.01 and fr4.g == 0 and fr4.b == 0,
		"Fix 1 (mobile): slot 4 draws red cooldown frame color")

	-- Verify bottom-left mini object thumbnail geometry inside icon box for slot 3 & slot 4,
	-- and verify wand (slot 5) & unidentified charm (slot 6) only call object:toScreen ONCE (no double icon!)
	local torque_draws, wand_draws, unid_draws = {}, {}, {}
	for _, c in ipairs(toscreen_calls) do
		if c.tag == "obj:torque" then torque_draws[#torque_draws + 1] = c end
		if c.tag == "obj:wand" then wand_draws[#wand_draws + 1] = c end
		if c.tag == "obj:unid" then unid_draws[#unid_draws + 1] = c end
	end
	check(#torque_draws == 1, "Fix 1 (mobile): use_talent item draws mini object thumbnail once")
	if #torque_draws == 1 then
		local ix0 = hkd.display_x + it3.x + hkd.frames.fx
		local iy0 = hkd.display_y + it3.y + hkd.frames.fy
		local td = torque_draws[1]
		local icon_box = { x = ix0, y = iy0, w = hkd.icon_w, h = hkd.icon_h }
		check(rectInside(td, icon_box), "Fix 1 (mobile): mini item thumbnail strictly inside icon bounds")
		check(td.x <= ix0 + 4 and td.y + td.h >= iy0 + hkd.icon_h - 4,
			"Fix 1 (mobile): mini item thumbnail anchored bottom-left")
		check(td.w < hkd.icon_w * 0.5 and td.h < hkd.icon_h * 0.5,
			"Fix 1 (mobile): mini item thumbnail compact (< 50% of icon)")
	end
	check(#wand_draws == 1, "Fix 1 (mobile): use_power item renders object icon once (no duplicate mini icon)")
	check(#unid_draws == 1, "Fix 1 (mobile): unidentified item renders object icon once (no duplicate mini icon)")

	-- Verify subtle warm-gold dot quad drawn for slot 5 (wand)
	local ix5 = hkd.display_x + it5.x + hkd.frames.fx
	local iy5 = hkd.display_y + it5.y + hkd.frames.fy
	local found_gold_dot = false
	for _, q in ipairs(draw_quad_calls) do
		if q.r == 235 and q.g == 185 and q.b == 70 and q.x >= ix5 and q.x <= ix5 + 6 and q.y >= iy5 + hkd.icon_h - 14 then
			found_gold_dot = true
			break
		end
	end
	check(found_gold_dot, "Fix 1 (mobile): use_power item draws bottom-left warm-gold indicator dot")

	-- 1B. Desktop zero regression (isMobileUI() == false)
	mock_mobile = false
	toscreen_calls = {}
	draw_quad_calls = {}
	draw_frame_calls = {}
	actor.changed = true
	hkd:toScreen()

	check(hkd.items[3].frame == "sustain" and hkd.items[3].sub_entity == nil,
		"Fix 1 (desktop): wielded item retains vanilla sustain frame and nil sub_entity")
	check(hkd.items[4].frame == "sustain" and hkd.items[4].sub_entity == nil,
		"Fix 1 (desktop): cooling-down wielded item retains 100% vanilla sustain behavior")
	check(hkd.items[5].frame == "ok" and hkd.items[5].sub_entity == nil,
		"Fix 1 (desktop): non-wielded item retains vanilla ok frame")
	local desktop_sub_draws = 0
	for _, c in ipairs(toscreen_calls) do
		if c.tag == "obj:torque" or c.tag == "obj:torque_cd" then
			desktop_sub_draws = desktop_sub_draws + 1
		end
	end
	check(desktop_sub_draws == 0, "Fix 1 (desktop): zero mini item thumbnail draws on desktop")
	local desktop_gold_quads = 0
	for _, q in ipairs(draw_quad_calls) do
		if q.r == 235 and q.g == 185 and q.b == 70 then desktop_gold_quads = desktop_gold_quads + 1 end
	end
	check(desktop_gold_quads == 0, "Fix 1 (desktop): zero mobile gold badge/dot quads on desktop")
	mock_mobile = true
end

-- =========================================================================
-- SECTION 2: Fix 2 — MobileHotkeyPicker Attached Talent Icon & Detail Line
-- =========================================================================
do
	resetGame(960, 540)
	local picker_draws = {}
	local t_blast_ent = makeMockEntity("talent:T_MIND_BLAST", picker_draws)
	local t_unid_ent = makeMockEntity("talent:T_HIDDEN_SPELL", picker_draws)

	local function makeObj(opts)
		local o = {
			name = opts.name,
			key = opts.key or opts.name,
			use_talent = opts.use_talent,
			use_power = opts.use_power,
			use_no_wear = opts.use_no_wear,
			_identified = (opts.identified ~= false),
			desc = opts.desc or "Item description.",
			getName = function(self, t)
				if t and t.force_id then return self.key end
				return self.name
			end,
			isIdentified = function(self) return self._identified end,
			toScreen = function(self, tiles, x, y, w, h)
				picker_draws[#picker_draws + 1] = { tag = "obj:" .. self.name, x = x, y = y, w = w, h = h }
			end,
		}
		return o
	end

	local o_torque_eq = makeObj{
		name = "iron torque of mindblast",
		key = "iron torque of mindblast",
		use_talent = { id = "T_MIND_BLAST" },
		identified = true,
	}
	local o_wand_bp = makeObj{
		name = "wand of sparks",
		key = "wand of sparks",
		use_power = { name = "zap" },
		use_no_wear = true,
		identified = true,
	}
	local o_unid_bp = makeObj{
		name = "unidentified charm",
		key = "charm of hidden spell",
		use_talent = { id = "T_HIDDEN_SPELL" },
		use_no_wear = true,
		identified = false,
	}
	-- Duplicate key: backpack copy (unidentified) + equipped copy (identified) to verify upgrade path!
	local o_dup_bp = makeObj{
		name = "unidentified totem",
		key = "totem of mindblast",
		use_talent = { id = "T_MIND_BLAST" },
		use_no_wear = true,
		identified = false,
	}
	local o_dup_eq = makeObj{
		name = "totem of mindblast",
		key = "totem of mindblast",
		use_talent = { id = "T_MIND_BLAST" },
		identified = true,
	}

	local talents = {
		T_MIND_BLAST = { id = "T_MIND_BLAST", name = "Mind Blast", display_entity = t_blast_ent },
		T_HIDDEN_SPELL = { id = "T_HIDDEN_SPELL", name = "Hidden Spell", display_entity = t_unid_ent },
	}
	-- Note: worn inventories are scanned before backpack in production; we also test backpack-first
	-- upgrade directly by putting o_dup_bp in a second scan order check below.
	local player = {
		INVEN_INVEN = "INVEN",
		talents = {},
		hotkey = {},
		getTalentFromId = function(_, tid) return talents[tid] end,
		inven = {
			TOOL = { worn = true, o_torque_eq, o_dup_eq },
			INVEN = { worn = false, o_wand_bp, o_unid_bp, o_dup_bp },
		},
	}

	local items = Mobile.collectBindableHotkeysForPicker(player, 1)
	local by_id = {}
	for _, it in ipairs(items) do by_id[it.id] = it end

	local it_torque = by_id["iron torque of mindblast"]
	check(it_torque ~= nil and it_torque.display_entity == t_blast_ent and it_torque.sub_entity == o_torque_eq
		and it_torque.use_talent == talents.T_MIND_BLAST,
		"Fix 2: identified use_talent item resolves display_entity=talent, sub_entity=object, use_talent=ut")

	local it_wand = by_id["wand of sparks"]
	check(it_wand ~= nil and it_wand.display_entity == o_wand_bp and it_wand.sub_entity == nil and it_wand.use_talent == nil,
		"Fix 2: use_power item keeps display_entity=object and nil sub_entity/use_talent")

	local it_unid = by_id["charm of hidden spell"]
	check(it_unid ~= nil and it_unid.display_entity == o_unid_bp and it_unid.sub_entity == nil and it_unid.use_talent == nil,
		"Fix 2: unidentified use_talent item does NOT leak talent icon or use_talent")

	-- Verify upgrade path specifically when backpack copy is seen before equipped copy
	-- (e.g. if a non-INVEN_INVEN worn slot upgrades an existing unequipped entry)
	local player_upgrade = {
		INVEN_INVEN = "INVEN",
		talents = {},
		hotkey = {},
		getTalentFromId = function(_, tid) return talents[tid] end,
		inven = {
			-- Two worn tables where first has unequipped? Actually scanInven(worn, true) runs before backpack,
			-- and if backpack has key first, worn would upgrade; let's verify both cases cleanly:
			TOOL = { worn = true, o_dup_eq },
			INVEN = { worn = false, o_dup_bp },
		},
	}
	local items_up = Mobile.collectBindableHotkeysForPicker(player_upgrade, 1)
	local it_dup = items_up[1]
	check(it_dup and it_dup.is_equipped == true and it_dup.display_entity == t_blast_ent
		and it_dup.sub_entity == o_dup_eq and it_dup.use_talent == talents.T_MIND_BLAST,
		"Fix 2: deduplicated equipped item preserves attached talent icon, sub_entity, and use_talent")

	-- Verify MobileHotkeyPicker TalentIconGrid:display + _formatDetailText + _formatNarrowHeader
	config.settings.locale = "en_US"
	local picker = MobileHotkeyPicker.new{
		player = player,
		slot = 1,
		items = { it_torque, it_wand, it_unid },
	}
	for k in pairs(picker_draws) do picker_draws[k] = nil end
	draw_quad_calls = {}
	picker.c_grid:display(10, 20, 1, 10, 20)

	local main_blast_draw, sub_torque_draw, wand_grid_draws, unid_grid_draws = nil, nil, 0, 0
	for _, d in ipairs(picker_draws) do
		if d.tag == "talent:T_MIND_BLAST" then main_blast_draw = d end
		if d.tag == "obj:iron torque of mindblast" then sub_torque_draw = d end
		if d.tag == "obj:wand of sparks" then wand_grid_draws = wand_grid_draws + 1 end
		if d.tag == "obj:unidentified charm" then unid_grid_draws = unid_grid_draws + 1 end
	end
	check(main_blast_draw ~= nil, "Fix 2: TalentIconGrid renders primary attached talent icon for use_talent item")
	check(sub_torque_draw ~= nil, "Fix 2: TalentIconGrid renders bottom-left mini item thumbnail for use_talent item")
	if main_blast_draw and sub_torque_draw then
		check(rectInside(sub_torque_draw, main_blast_draw),
			"Fix 2: TalentIconGrid mini item thumbnail stays strictly inside primary icon bounds")
		check(sub_torque_draw.x <= main_blast_draw.x + 3 and sub_torque_draw.y + sub_torque_draw.h >= main_blast_draw.y + main_blast_draw.h - 3,
			"Fix 2: TalentIconGrid mini item thumbnail anchored bottom-left")
		-- Ensure no overlap with bottom-right category dot (dot = max(5, floor(tile * 0.14)))
		local dot = math.max(5, math.floor(picker.c_grid.tile * 0.14))
		local dot_rect = {
			x = 10 + picker.c_grid.tile - dot - 3,
			y = 20 + picker.c_grid.tile - dot - 3,
			w = dot, h = dot,
		}
		check(not rectsOverlap(sub_torque_draw, dot_rect),
			"Fix 2: TalentIconGrid mini item thumbnail never overlaps bottom-right category dot")
	end
	check(wand_grid_draws == 1, "Fix 2: TalentIconGrid draws use_power item icon once (no duplicate sub_entity)")
	check(unid_grid_draws == 1, "Fix 2: TalentIconGrid draws unidentified item icon once (no spoiler)")

	-- Detail text & narrow header (en_US)
	local detail_en = picker:_formatDetailText(it_torque)
	check(detail_en:find("Activates: #GOLD#Mind Blast#LAST#", 1, true) ~= nil,
		"Fix 2 (en_US): _formatDetailText includes attached talent name for identified use_talent item")
	local narrow_en = picker:_formatNarrowHeader(it_torque)
	check(narrow_en:find("Activates: Mind Blast", 1, true) ~= nil,
		"Fix 2 (en_US): _formatNarrowHeader includes attached talent name")

	local detail_unid = picker:_formatDetailText(it_unid)
	check(detail_unid:find("Hidden Spell", 1, true) == nil and detail_unid:find("Activates:", 1, true) == nil,
		"Fix 2: _formatDetailText never spoils unidentified item's hidden talent")
	local detail_wand = picker:_formatDetailText(it_wand)
	check(detail_wand:find("Activates:", 1, true) == nil,
		"Fix 2: _formatDetailText omits Activates line for non-talent use_power item")

	-- Detail text (zh_hans)
	config.settings.locale = "zh_hans"
	local detail_zh = picker:_formatDetailText(it_torque)
	check(detail_zh:find("附带技能：#GOLD#Mind Blast#LAST#", 1, true) ~= nil,
		"Fix 2 (zh_hans): _formatDetailText includes localized attached talent line")
	config.settings.locale = "en_US"
end

-- =========================================================================
-- SECTION 3: Fix 3 — One-Screen Zero-Scroll Hotkey Page Grid Dialog
-- =========================================================================
do
	-- 3A. Pure geometry verification across resolutions and dp scales
	local matrix = {
		{ sw = 320,  sh = 240, dp = 1.0, expect_min_h = 36 },
		{ sw = 640,  sh = 360, dp = 1.0, expect_min_h = 44 },
		{ sw = 640,  sh = 360, dp = 1.5, expect_min_h = 66 },
		{ sw = 640,  sh = 360, dp = 2.0, expect_min_h = 88 },
		{ sw = 800,  sh = 480, dp = 1.0, expect_min_h = 44 },
		{ sw = 800,  sh = 480, dp = 1.5, expect_min_h = 66 },
		{ sw = 800,  sh = 480, dp = 2.0, expect_min_h = 88 },
		{ sw = 960,  sh = 540, dp = 1.0, expect_min_h = 44 },
		{ sw = 960,  sh = 540, dp = 1.5, expect_min_h = 66 },
		{ sw = 960,  sh = 540, dp = 2.0, expect_min_h = 88 },
		{ sw = 1280, sh = 720, dp = 1.0, expect_min_h = 44 },
		{ sw = 1280, sh = 720, dp = 1.5, expect_min_h = 66 },
		{ sw = 1280, sh = 720, dp = 2.0, expect_min_h = 88 },
		{ sw = 1280, sh = 800, dp = 1.0, expect_min_h = 44 },
		{ sw = 1280, sh = 800, dp = 1.5, expect_min_h = 66 },
		{ sw = 1280, sh = 800, dp = 2.0, expect_min_h = 88 },
	}
	for _, c in ipairs(matrix) do
		local g = Mobile.computeHotkeyPageGridLayout(7, c.sw, c.sh, c.dp)
		local tag = string.format("%dx%d@%.1f", c.sw, c.sh, c.dp)
		check(g.use_list_fallback == false, "Fix 3 (" .. tag .. "): 7 pages fit in zero-scroll grid")
		check(g.cells_count == 8 and #g.cells == 8, "Fix 3 (" .. tag .. "): 7 pages + Close = 8 cells")
		check(g.dw <= g.max_dw and g.dh <= g.max_dh, "Fix 3 (" .. tag .. "): dialog fits inside safe bounds")
		check(g.cell_h >= c.expect_min_h,
			string.format("Fix 3 (%s): touch height %d >= %d", tag, g.cell_h, c.expect_min_h))
		if c.sw >= 640 then
			check(g.cols == 4 and g.rows == 2, "Fix 3 (" .. tag .. "): 4x2 grid for landscape phones/tablets")
		end
		-- Verify zero pairwise overlap & all cells inside inner grid bounds
		local inner_box = { x = 0, y = 0, w = g.grid_w + g.inner_pad * 2, h = g.grid_h + g.inner_pad * 2 }
		for i = 1, #g.cells do
			check(rectInside(g.cells[i], inner_box), "Fix 3 (" .. tag .. "): cell " .. i .. " inside grid bounds")
			for j = i + 1, #g.cells do
				check(not rectsOverlap(g.cells[i], g.cells[j]),
					"Fix 3 (" .. tag .. "): cells " .. i .. " and " .. j .. " do not overlap")
			end
		end
	end

	-- 3B. Real Dialog + Button interaction (page 6, page 7, Close, EXIT)
	mock_dp_scale = 1.0
	resetGame(800, 480)
	haptic_calls = {}
	local cleared_targeting = 0
	local p = {
		hotkey_page = 1,
		nb_hotkey_pages = 7,
		hotkey = { [1] = { "talent", "T_A" }, [2] = { "talent", "T_B" }, [61] = { "talent", "T_P6" } },
		changed = false,
		setHotkeyPage = function(self, pg) self.hotkey_page = pg end,
	}
	game.player = p
	local ui = setmetatable({
		_mobile_zone_names = {},
		hk_subpage = 1,
		hotkeys_display_icons = { mobile_slot_offset = 2 },
		clearTargetingSessionState = function() cleared_targeting = cleared_targeting + 1 end,
	}, { __index = Mobile })

	local dlg = ui:openHotkeyPagePicker(p)
	check(dlg ~= nil and dlg._mobile_hotkey_page_picker == true, "Fix 3: openHotkeyPagePicker returns real grid dialog")
	check(game:hasDialog(dlg), "Fix 3: grid dialog registered in game")
	check(dlg._page_buttons and #dlg._page_buttons == 7 and dlg._close_button ~= nil,
		"Fix 3: grid dialog contains all 7 page buttons plus Close button")
	-- Verify zero overlap & inside dialog inner area for real placed UI widgets
	local d_inner = { x = dlg.ix, y = dlg.iy, w = dlg.iw, h = dlg.ih }
	local placed = {}
	for _, entry in ipairs(dlg.uis) do
		local r = { x = entry.x, y = entry.y, w = entry.ui.w, h = entry.ui.h }
		placed[#placed + 1] = r
		check(rectInside(r, d_inner),
			string.format("Fix 3: real button (%d,%d,%dx%d) fits inside dialog inner (%d,%d,%dx%d)",
				r.x, r.y, r.w, r.h, d_inner.x, d_inner.y, d_inner.w, d_inner.h))
	end
	for i = 1, #placed do
		for j = i + 1, #placed do
			check(not rectsOverlap(placed[i], placed[j]),
				"Fix 3: real placed buttons " .. i .. " and " .. j .. " do not overlap")
		end
	end

	-- Click page 6 directly
	dlg._page_buttons[6].fct()
	check(p.hotkey_page == 6, "Fix 3: clicking page 6 button sets hotkey_page = 6")
	check(ui.hk_subpage == 0 and ui.hotkeys_display_icons.mobile_slot_offset == 0,
		"Fix 3: clicking page 6 resets hk_subpage and mobile_slot_offset to 0")
	check(p.changed == true and cleared_targeting == 1, "Fix 3: marks player.changed and clears targeting state")
	check(#haptic_calls >= 1, "Fix 3: triggers light haptic on page switch")
	check(not game:hasDialog(dlg), "Fix 3: closes dialog after page 6 click")

	-- Click page 7 directly
	p.changed = false
	ui.hk_subpage = 1
	ui.hotkeys_display_icons.mobile_slot_offset = 2
	local dlg7 = ui:openHotkeyPagePicker(p)
	dlg7._page_buttons[7].fct()
	check(p.hotkey_page == 7 and ui.hk_subpage == 0 and ui.hotkeys_display_icons.mobile_slot_offset == 0 and p.changed == true,
		"Fix 3: clicking page 7 switches directly to page 7")
	check(not game:hasDialog(dlg7), "Fix 3: closes dialog after page 7 click")

	-- EXIT closes without mutating page
	local dlg_exit = ui:openHotkeyPagePicker(p)
	dlg_exit.key:triggerVirtual("EXIT")
	check(p.hotkey_page == 7 and not game:hasDialog(dlg_exit), "Fix 3: EXIT closes without changing hotkey_page")

	-- Close button closes without mutating page
	local dlg_close = ui:openHotkeyPagePicker(p)
	dlg_close._close_button.fct()
	check(p.hotkey_page == 7 and not game:hasDialog(dlg_close), "Fix 3: Close button closes without changing hotkey_page")

	-- 3C. Modded total = 12 (tall screen fits in grid; compact high-dp falls back cleanly to listPopup)
	local g12_big = Mobile.computeHotkeyPageGridLayout(12, 1280, 720, 1.0)
	check(g12_big.use_list_fallback == false and g12_big.cells_count == 13 and g12_big.dw <= g12_big.max_dw and g12_big.dh <= g12_big.max_dh,
		"Fix 3: modded total=12 fits cleanly in 4x4 grid on 1280x720")

	local g12_cramped = Mobile.computeHotkeyPageGridLayout(12, 640, 360, 2.0)
	check(g12_cramped.use_list_fallback == true,
		"Fix 3: modded total=12 at 640x360@2x cleanly triggers listPopup fallback instead of overflowing")

	mock_dp_scale = 2.0
	resetGame(640, 360)
	local p12 = { hotkey_page = 1, nb_hotkey_pages = 12, hotkey = {}, setHotkeyPage = function(self, pg) self.hotkey_page = pg end }
	game.player = p12
	local popup_capture = nil
	local orig_lp = Dialog.listPopup
	Dialog.listPopup = function(_, title, desc, items, w, h, fct)
		popup_capture = { title = title, items = items, w = w, h = h, fct = fct }
		return popup_capture
	end
	ui:openHotkeyPagePicker(p12)
	check(popup_capture ~= nil and #popup_capture.items == 12,
		"Fix 3: modded total=12 on cramped screen falls back to Dialog:listPopup with all 12 pages")
	popup_capture.fct(popup_capture.items[11])
	check(p12.hotkey_page == 11, "Fix 3: listPopup fallback switches to page 11")

	-- 3D. Fallback when Dialog.new / Button is absent (lightweight mock harness)
	mock_dp_scale = 1.0
	resetGame(800, 480)
	game.player = p
	local orig_dlg_mod = package.loaded["engine.ui.Dialog"]
	popup_capture = nil
	package.loaded["engine.ui.Dialog"] = {
		listPopup = function(_, title, desc, items, w, h, fct)
			popup_capture = { title = title, items = items, w = w, h = h, fct = fct }
			return popup_capture
		end,
	}
	ui:openHotkeyPagePicker(p)
	check(popup_capture ~= nil and #popup_capture.items == 7,
		"Fix 3: falls back cleanly to Dialog:listPopup when Dialog.new is absent")
	popup_capture.fct(popup_capture.items[3])
	check(p.hotkey_page == 3, "Fix 3: minimal Dialog stub fallback jumps to page 3")
	package.loaded["engine.ui.Dialog"] = orig_dlg_mod
	Dialog.listPopup = orig_lp
end

-- =========================================================================
-- SECTION 4: Fix 4 — Bottom-Pinned Targeting Info Banner & Stationary Buff Strip
-- =========================================================================
do
	mock_dp_scale = 1.0
	local sizes = {
		{ name = "640x360",  safe = { x = 0, y = 0, w = 640, h = 360 } },
		{ name = "800x480",  safe = { x = 0, y = 0, w = 800, h = 480 } },
		{ name = "960x540",  safe = { x = 24, y = 8, w = 912, h = 524 } },
		{ name = "1280x720", safe = { x = 40, y = 8, w = 1200, h = 704 } },
		{ name = "1280x800", safe = { x = 0, y = 0, w = 1280, h = 800 } },
		{ name = "1619x748", safe = { x = 87, y = 8, w = 1619, h = 748 } },
	}
	for _, sc in ipairs(sizes) do
		for _, mode in ipairs({ "floating", "sidebar" }) do
			local L = Mobile.computeLayout(sc.safe, { hud_layout = mode, dpad_visible = true })
			local r_up = Mobile.computeTargetingInfoRect(sc.safe, L, sc.safe.y + 30)
			local r_dn = Mobile.computeTargetingInfoRect(sc.safe, L, sc.safe.y + sc.safe.h - 30)
			local tag = sc.name .. "/" .. mode
			check(r_up ~= nil and r_dn ~= nil, "Fix 4 (" .. tag .. "): info_rect non-nil")
			check(r_up.dock == "bottom" and r_dn.dock == "bottom",
				"Fix 4 (" .. tag .. "): always pins dock=bottom for upper & lower focus")
			check(r_up.x == r_dn.x and r_up.y == r_dn.y and r_up.w == r_dn.w and r_up.h == r_dn.h,
				"Fix 4 (" .. tag .. "): geometry invariant across focus_screen_y")
			if not L.is_sidebar then
				check(not rectsOverlap(r_up, L.tl_rect), "Fix 4 (" .. tag .. "): no overlap with tl_rect")
				check(not rectsOverlap(r_up, L.tr_rect), "Fix 4 (" .. tag .. "): no overlap with tr_rect")
				check(not rectsOverlap(r_up, L.bl_rect), "Fix 4 (" .. tag .. "): no overlap with bl_rect")
				check(not rectsOverlap(r_up, L.targeting.block_rect),
					"Fix 4 (" .. tag .. "): no overlap with targeting.block_rect")
			else
				check(rectInside(r_up, L.map_rect), "Fix 4 (" .. tag .. "): sidebar info_rect inside map_rect")
				check(r_up.y == L.map_rect.y + L.map_rect.h - r_up.h,
					"Fix 4 (" .. tag .. "): sidebar info_rect anchored at map_rect bottom")
			end
		end
	end

	-- Verify floating top Buff/Debuff strip NEVER shifts vertically when entering/exiting targeting!
	resetGame(960, 540)
	local L_fl = Mobile.computeLayout(mock_safe, { hud_layout = "floating", dpad_visible = true })
	local targeting_active = false
	local buff_player = {
		changed = true,
		tmp = {
			EFF_STUN = { dur = 3 },
			EFF_REGEN = { dur = 5 },
		},
		tempeffect_def = {
			EFF_STUN = { status = "detrimental", name = "Stunned", display_entity = { toScreen = function() end } },
			EFF_REGEN = { status = "beneficial", name = "Regeneration", display_entity = { toScreen = function() end } },
		},
		sustain_talents = {},
	}
	_G.game.player = buff_player
	local ui_fl = setmetatable({
		layout = L_fl,
		places = L_fl.places,
		_mobile_zone_names = {},
		isTargeting = function() return targeting_active end,
		handleEffect = function() end,
	}, { __index = Mobile })

	local bp = L_fl.places.buffs
	targeting_active = false
	ui_fl:displayBuffs(bp.scale, bp.x, bp.y)
	local y_normal = ui_fl._last_map_effects_strip and ui_fl._last_map_effects_strip.y

	targeting_active = true
	L_fl.targeting.info_rect = Mobile.computeTargetingInfoRect(mock_safe, L_fl, 40)
	ui_fl:displayBuffs(bp.scale, bp.x, bp.y)
	local y_target_up = ui_fl._last_map_effects_strip and ui_fl._last_map_effects_strip.y

	L_fl.targeting.info_rect = Mobile.computeTargetingInfoRect(mock_safe, L_fl, 500)
	ui_fl:displayBuffs(bp.scale, bp.x, bp.y)
	local y_target_dn = ui_fl._last_map_effects_strip and ui_fl._last_map_effects_strip.y

	targeting_active = false
	ui_fl:displayBuffs(bp.scale, bp.x, bp.y)
	local y_after = ui_fl._last_map_effects_strip and ui_fl._last_map_effects_strip.y

	check(y_normal ~= nil and y_normal == y_target_up and y_target_up == y_target_dn and y_target_dn == y_after,
		string.format("Fix 4: floating top buff strip never jumps on targeting (normal=%s, up=%s, dn=%s, after=%s)",
			tostring(y_normal), tostring(y_target_up), tostring(y_target_dn), tostring(y_after)))

	-- Verify computeTargetSafeTileRect treats bottom-docked info_rect as bottom_pad, NOT giant top_pad!
	local map_mock = {
		display_x = 0, display_y = 0,
		tile_w = 64, tile_h = 64, zoom = 1.0,
		viewport = { mwidth = 15, mheight = 10, width = 960, height = 640 },
	}
	local L_safe = {
		safe = { x = 0, y = 0, w = 960, h = 640 },
		targeting = {
			info_rect = { x = 240, y = 610, w = 480, h = 30, dock = "bottom" },
		},
	}
	local sr = Mobile.computeTargetSafeTileRect(map_mock, L_safe)
	check(sr.top_pad == 1, "Fix 4: bottom-docked info_rect does not inflate top_pad (got " .. tostring(sr.top_pad) .. ")")
	check(sr.bottom_pad >= 1 and sr.vis_h >= 7,
		"Fix 4: bottom-docked info_rect preserves generous visible vertical band (vis_h=" .. tostring(sr.vis_h) .. ")")
end

-- =========================================================================
-- SECTION 5: Batch 76r Audit Regression Probes (R1-M1..M4, R2-M1..M2, Nits)
-- =========================================================================
do
	-- 5A. R1-M1 + R1-M2 + R1-N3 + R1-N4: HotkeysIconsDisplay fail-closed identification,
	-- nil talent preUseTalent guard, cnt==0 disabled precedence, nil drawQuad guard, small icon clamp (R1-N1)
	resetGame(800, 480)
	mock_mobile = true
	local calls_r = {}
	local secret_icon = makeMockEntity("talent:T_SECRET", calls_r)
	local real_icon = makeMockEntity("talent:T_REAL", calls_r)
	local talent_lookup_calls = {}
	local pre_use_calls = 0

	local obj_no_id_fn = {
		name = "no isIdentified object",
		wielded = true,
		use_talent = { id = "T_SECRET" },
		power = 10, max_power = 10,
		getNumber = function() return 1 end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(_, _, x, y, w, h) calls_r[#calls_r + 1] = { tag = "obj:no_id_fn", x = x, y = y, w = w, h = h } end,
	}
	local obj_throwing_id = {
		name = "throwing isIdentified object",
		wielded = true,
		use_talent = { id = "T_SECRET" },
		power = 10, max_power = 10,
		getNumber = function() return 1 end,
		isIdentified = function() error("boom in isIdentified") end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(_, _, x, y, w, h) calls_r[#calls_r + 1] = { tag = "obj:throwing_id", x = x, y = y, w = w, h = h } end,
	}
	local obj_unknown_talent = {
		name = "unknown talent object",
		wielded = true,
		use_talent = { id = "T_DOES_NOT_EXIST" },
		power = 10, max_power = 10,
		getNumber = function() return 1 end,
		isIdentified = function() return true end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(_, _, x, y, w, h) calls_r[#calls_r + 1] = { tag = "obj:unknown_t", x = x, y = y, w = w, h = h } end,
	}
	local obj_zero_cnt = {
		name = "depleted torque",
		wielded = true,
		use_talent = { id = "T_REAL" },
		power = 10, max_power = 10,
		getNumber = function() return 0 end,
		isIdentified = function() return true end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(_, _, x, y, w, h) calls_r[#calls_r + 1] = { tag = "obj:zero_cnt", x = x, y = y, w = w, h = h } end,
	}
	local obj_small_stack = {
		name = "compact stack torque",
		wielded = true,
		use_talent = { id = "T_REAL" },
		power = 10, max_power = 10,
		getNumber = function() return 2 end,
		isIdentified = function() return true end,
		getObjectCooldown = function() return 0 end,
		toScreen = function(_, _, x, y, w, h) calls_r[#calls_r + 1] = { tag = "obj:small_stack", x = x, y = y, w = w, h = h } end,
	}

	local r_talents = {
		T_SECRET = { id = "T_SECRET", name = "Secret Power", display_entity = secret_icon },
		T_REAL = { id = "T_REAL", name = "Real Power", display_entity = real_icon },
	}
	local r_inv = {
		["no isIdentified object"] = obj_no_id_fn,
		["throwing isIdentified object"] = obj_throwing_id,
		["unknown talent object"] = obj_unknown_talent,
		["depleted torque"] = obj_zero_cnt,
		["compact stack torque"] = obj_small_stack,
	}
	local r_actor = {
		changed = true,
		hotkey_page = 1,
		hotkey = {
			[1] = { "inventory", "no isIdentified object" },
			[2] = { "inventory", "throwing isIdentified object" },
			[3] = { "inventory", "unknown talent object" },
			[4] = { "inventory", "depleted torque" },
			[5] = { "inventory", "compact stack torque" },
		},
		talents_cd = {},
		getTalentFromId = function(_, tid)
			talent_lookup_calls[tid] = (talent_lookup_calls[tid] or 0) + 1
			return r_talents[tid]
		end,
		preUseTalent = function(_, ab)
			-- Strict production contract: real Actor:preUseTalent indexes ab immediately!
			if not ab then error("attempt to index local 'ab' (a nil value)") end
			pre_use_calls = pre_use_calls + 1
			return true
		end,
		findInAllInventories = function(_, name) return r_inv[name] end,
	}

	local hkd_r = HotkeysIconsDisplay.new(r_actor, 0, 0, 400, 120, { 0, 0, 0 }, "/data/font/DroidSansMono.ttf", 10, 48, 48)
	local ok_disp, err_disp = pcall(hkd_r.toScreen, hkd_r)
	check(ok_disp, "R1-M1/M2: HotkeysIconsDisplay:toScreen does not crash on missing/throwing isIdentified or unknown talent (" .. tostring(err_disp) .. ")")
	check(hkd_r.items[1].e == obj_no_id_fn and hkd_r.items[1].sub_entity == nil,
		"R1-M1: object missing isIdentified fails closed (no talent icon leak)")
	check(hkd_r.items[2].e == obj_throwing_id and hkd_r.items[2].sub_entity == nil,
		"R1-M1: object whose isIdentified throws fails closed without crash")
	check((talent_lookup_calls["T_SECRET"] or 0) == 0,
		"R1-M1: unidentified/failing objects never call getTalentFromId on mobile")
	check(hkd_r.items[3].e == obj_unknown_talent and hkd_r.items[3].frame == "disabled",
		"R1-M2: unknown wielded use_talent marks disabled without passing nil to preUseTalent")
	check(hkd_r.items[4].frame == "disabled",
		"R1-N3: cnt==0 item stays disabled on mobile even when wielded with use_talent")

	-- R1-N4: cur_sel highlight guarded when core.display.drawQuad is nil
	local orig_dq = core.display.drawQuad
	core.display.drawQuad = nil
	hkd_r.cur_sel = 1
	local ok_nodq, err_nodq = pcall(hkd_r.toScreen, hkd_r)
	core.display.drawQuad = orig_dq
	check(ok_nodq, "R1-N4: cur_sel drawQuad nil guard prevents crash (" .. tostring(err_nodq) .. ")")

	-- R1-N1: Tiny icon (< 24px) falls back to dot; compact icon (28px) scales sub_s cleanly
	local hkd_tiny = HotkeysIconsDisplay.new(r_actor, 0, 0, 300, 80, { 0, 0, 0 }, "/data/font/DroidSansMono.ttf", 10, 22, 22)
	calls_r = {}
	r_actor.changed = true
	hkd_tiny:toScreen()
	local tiny_sub = 0
	for _, c in ipairs(calls_r) do
		if c.tag == "obj:small_stack" then tiny_sub = tiny_sub + 1 end
	end
	check(tiny_sub == 0, "R1-N1: icon_w < 24 renders crisp dot instead of colliding sub_entity thumbnail")

	local hkd_compact = HotkeysIconsDisplay.new(r_actor, 0, 0, 300, 80, { 0, 0, 0 }, "/data/font/DroidSansMono.ttf", 10, 28, 28)
	calls_r = {}
	r_actor.changed = true
	hkd_compact:toScreen()
	local compact_sub = nil
	for _, c in ipairs(calls_r) do
		if c.tag == "obj:small_stack" then compact_sub = c end
	end
	check(compact_sub ~= nil and compact_sub.w <= 10 and compact_sub.h <= 10,
		"R1-N1: compact 28px icon scales sub_entity thumbnail cleanly (w=" .. tostring(compact_sub and compact_sub.w) .. ")")

	-- R1-M1 in Mobile.collectBindableHotkeysForPicker (missing / throwing isIdentified)
	local p_failclosed = {
		INVEN_INVEN = "INVEN",
		talents = {},
		hotkey = {},
		getTalentFromId = function(_, tid) return r_talents[tid] end,
		inven = {
			TOOL = { worn = true, obj_no_id_fn, obj_throwing_id },
			INVEN = { worn = false },
		},
	}
	local ok_col, col_items = pcall(Mobile.collectBindableHotkeysForPicker, p_failclosed, 1)
	check(ok_col and type(col_items) == "table" and #col_items == 2,
		"R1-M1: collectBindableHotkeysForPicker survives missing/throwing isIdentified")
	for _, it in ipairs(col_items or {}) do
		check(it.sub_entity == nil and it.use_talent == nil and it.display_entity == it.object,
			"R1-M1: picker entry fails closed for " .. tostring(it.name))
	end

	-- 5B. R1-N2: Ultra-narrow TalentIconGrid tile (24px & 28px) never overlaps top-left Cur badge
	local narrow_draws = {}
	local sub_obj = makeMockEntity("obj:narrow_sub", narrow_draws)
	local main_ent = makeMockEntity("talent:narrow_main", narrow_draws)
	local picker_u = MobileHotkeyPicker.new{
		player = p_failclosed,
		slot = 1,
		items = {
			{ kind = "inventory", id = "narrow_item", name = "Torque", display_entity = main_ent, sub_entity = sub_obj, is_cur_slot = true, is_item = true },
		},
	}
	for _, tsz in ipairs({ 24, 28, 32 }) do
		picker_u.c_grid.tile = tsz
		for k in pairs(narrow_draws) do narrow_draws[k] = nil end
		draw_quad_calls = {}
		picker_u.c_grid:display(10, 20, 1, 10, 20)
		local cur_bh = math.max(12, math.floor(tsz * 0.28))
		local cur_rect = { x = 10 + 2, y = 20 + 2, w = math.min(tsz - 4, math.max(22, math.floor(tsz * 0.56))), h = cur_bh }
		for _, d in ipairs(narrow_draws) do
			if d.tag == "obj:narrow_sub" then
				check(not rectsOverlap(d, cur_rect),
					"R1-N2: TalentIconGrid sub_entity at tile=" .. tsz .. " does not overlap Cur badge")
			end
		end
		if tsz < 32 then
			-- Verify gold indicator dot drawn strictly below Cur badge when sub_s < 10
			local dot_ok = false
			for _, q in ipairs(draw_quad_calls) do
				if q.r == 235 and q.g == 185 and q.b == 70 then
					check(not rectsOverlap(q, cur_rect), "R1-N2: gold indicator at tile=" .. tsz .. " never overlaps Cur badge")
					dot_ok = true
				end
			end
			check(dot_ok, "R1-N2: ultra-narrow tile=" .. tsz .. " still renders bottom-left gold indicator")
		end
	end

	-- 5C. R1-M3 + R2-M1: Full displayBuffs() matrix across 20:9 compact/normal phones & dp scales (0px shift!)
	local buff_matrix = {
		{ w = 640,  h = 360 },
		{ w = 720,  h = 360 },
		{ w = 800,  h = 360 },
		{ w = 800,  h = 400 },
		{ w = 960,  h = 540 },
		{ w = 1280, h = 720 },
	}
	for _, res in ipairs(buff_matrix) do
		for _, dps in ipairs({ 1.0, 1.2, 1.5 }) do
			for _, mode in ipairs({ "floating", "sidebar" }) do
				mock_dp_scale = dps
				resetGame(res.w, res.h)
				local Lm = Mobile.computeLayout(mock_safe, { hud_layout = mode, dpad_visible = true })
				local targ = false
				local pm = {
					changed = true,
					tmp = { EFF_STUN = { dur = 3 }, EFF_REGEN = { dur = 4 } },
					tempeffect_def = {
						EFF_STUN = { status = "detrimental", name = "Stunned", display_entity = { toScreen = function() end } },
						EFF_REGEN = { status = "beneficial", name = "Regen", display_entity = { toScreen = function() end } },
					},
					sustain_talents = {},
				}
				game.player = pm
				local uim = setmetatable({
					layout = Lm,
					places = Lm.places,
					_mobile_zone_names = {},
					isTargeting = function() return targ end,
					handleEffect = function() end,
				}, { __index = Mobile })
				local bp = Lm.places.buffs
				targ = false
				uim:displayBuffs(bp.scale, bp.x, bp.y)
				local y0 = uim._last_map_effects_strip and uim._last_map_effects_strip.y
				targ = true
				Lm.targeting.info_rect = Mobile.computeTargetingInfoRect(mock_safe, Lm, 30)
				uim:displayBuffs(bp.scale, bp.x, bp.y)
				local y1 = uim._last_map_effects_strip and uim._last_map_effects_strip.y
				local mtag = string.format("%dx%d@%.1f/%s", res.w, res.h, dps, mode)
				check(y0 ~= nil and y1 == y0,
					string.format("R1-M3/R2-M1 (%s): 0px buff strip shift on targeting (y0=%s, y1=%s, info_y=%s)",
						mtag, tostring(y0), tostring(y1), tostring(Lm.targeting.info_rect and Lm.targeting.info_rect.y)))
			end
		end
	end
	mock_dp_scale = 1.0

	-- 5D. R1-M4 + R2-M2 + R2-N2: Live player revalidation, ASCII English label, oversized Button.h handling
	resetGame(800, 480)
	config.settings.locale = "en_US"
	local p_orig = { hotkey_page = 1, nb_hotkey_pages = 7, hotkey = { [1] = { "talent", "T_A" } }, changed = false }
	local p_new = { hotkey_page = 2, nb_hotkey_pages = 7, hotkey = {}, changed = false }
	game.player = p_orig
	local ui_stale = setmetatable({
		_mobile_zone_names = {},
		hk_subpage = 1,
		hotkeys_display_icons = { mobile_slot_offset = 2 },
		clearTargetingSessionState = function() error("should not clear targeting for stale/dead player") end,
	}, { __index = Mobile })

	local dlg_en = ui_stale:openHotkeyPagePicker(p_orig)
	check(dlg_en ~= nil and dlg_en._page_buttons and dlg_en._page_buttons[1], "R2-M2: English grid picker opened")
	local cur_txt = dlg_en._page_buttons[1].text or ""
	check(cur_txt:find("★", 1, true) == nil and cur_txt:find("*", 1, true) ~= nil,
		"R2-M2: English current-page label uses ASCII '*' and never U+2605 star (got: " .. tostring(cur_txt) .. ")")

	-- Replace game.player before clicking page 6 -> zero mutation, dialog closes!
	game.player = p_new
	local ok_stale1, err_stale1 = pcall(dlg_en._page_buttons[6].fct)
	check(ok_stale1, "R1-M4: clicking stale picker after player switch does not crash (" .. tostring(err_stale1) .. ")")
	check(p_orig.hotkey_page == 1 and p_new.hotkey_page == 2 and ui_stale.hk_subpage == 1
		and ui_stale.hotkeys_display_icons.mobile_slot_offset == 2 and p_orig.changed == false,
		"R1-M4: stale player switch causes zero mutation to old/new player or UI")
	check(not game:hasDialog(dlg_en), "R1-M4: stale picker dialog still closes cleanly")

	-- Dead player before clicking page 5 -> zero mutation, dialog closes!
	game.player = p_orig
	local dlg_dead = ui_stale:openHotkeyPagePicker(p_orig)
	p_orig.dead = true
	local ok_dead, err_dead = pcall(dlg_dead._page_buttons[5].fct)
	check(ok_dead, "R1-M4: clicking picker for dead player does not crash (" .. tostring(err_dead) .. ")")
	check(p_orig.hotkey_page == 1 and ui_stale.hk_subpage == 1 and p_orig.changed == false,
		"R1-M4: dead player causes zero mutation")
	check(not game:hasDialog(dlg_dead), "R1-M4: dead player picker still closes cleanly")
	p_orig.dead = nil

	-- R2-N2: Extreme Button.h that overflows max safe height falls back cleanly to Dialog:listPopup
	resetGame(640, 360)
	game.player = p_orig
	local orig_btn_new = Button.new
	local orig_lp2 = Dialog.listPopup
	local lp_fallback_called = false
	Dialog.listPopup = function(_, title, desc, items, w, h, fct)
		lp_fallback_called = true
		return { title = title, items = items, fct = fct }
	end
	Button.new = function(opts)
		local b = orig_btn_new(opts)
		b.h = 180 -- Extreme font height: 2 rows * 180 = 360 > max_dh (328)
		return b
	end
	local res_huge = ui_stale:openHotkeyPagePicker(p_orig)
	check(lp_fallback_called == true and res_huge and res_huge.items and #res_huge.items == 7,
		"R2-N2: extreme Button.h exceeding max_dh falls back cleanly to Dialog:listPopup instead of clipping")

	-- R2-N2: Moderately taller Button.h expands dialog cleanly within max_dh without clipping
	lp_fallback_called = false
	Button.new = function(opts)
		local b = orig_btn_new(opts)
		b.h = 90 -- 2 rows * 90 + gap + chrome < max_dh (328), > initial dh (~178)
		return b
	end
	local dlg_exp = ui_stale:openHotkeyPagePicker(p_orig)
	Button.new = orig_btn_new
	Dialog.listPopup = orig_lp2
	check(lp_fallback_called == false and dlg_exp ~= nil and dlg_exp._mobile_hotkey_page_picker == true,
		"R2-N2: moderately tall Button.h expands dialog within safe bounds instead of clipping")
	if dlg_exp and dlg_exp.uis then
		local exp_inner = { x = dlg_exp.ix, y = dlg_exp.iy, w = dlg_exp.iw, h = dlg_exp.ih }
		for _, entry in ipairs(dlg_exp.uis) do
			local r = { x = entry.x, y = entry.y, w = entry.ui.w, h = entry.ui.h }
			check(rectInside(r, exp_inner), "R2-N2: expanded dialog keeps every tall button inside inner bounds")
		end
		game:unregisterDialog(dlg_exp)
	end

	-- 5E. R1-N5: Sidebar computeTargetSafeTileRect reserves bottom_pad for tall banner on small tile
	local map_small_tile = {
		display_x = 0, display_y = 0,
		tile_w = 32, tile_h = 32, zoom = 1.0,
		viewport = { mwidth = 20, mheight = 12, width = 640, height = 384 },
	}
	local L_sb_tall = {
		is_sidebar = true,
		gap = 6,
		targeting = { info_rect = { x = 100, y = 339, w = 400, h = 45, dock = "bottom" } },
	}
	local sr_sb = Mobile.computeTargetSafeTileRect(map_small_tile, L_sb_tall)
	check(sr_sb.bottom_pad == 2 and sr_sb.top_pad == 1 and sr_sb.vis_h == 9,
		string.format("R1-N5: sidebar 45px banner on 32px tile reserves bottom_pad=2 (got %d, vis_h=%d)",
			sr_sb.bottom_pad, sr_sb.vis_h))

	-- 5F. R2-N1: computeTargetingInfoRect respects br_rect even when layout.targeting is nil (no ipairs nil-hole)
	local narrow_safe = { x = 0, y = 0, w = 480, h = 360 }
	local L_no_targeting = {
		gap = 6,
		tl_rect = { x = 0, y = 0, w = 200, h = 70 },
		tr_rect = { x = 260, y = 0, w = 220, h = 90 },
		bl_rect = { x = 0, y = 240, w = 200, h = 120 },
		br_rect = { x = 260, y = 200, w = 220, h = 160 }, -- taller than bl_rect, targeting == nil!
	}
	local r_no_t = Mobile.computeTargetingInfoRect(narrow_safe, L_no_targeting, 50)
	check(r_no_t ~= nil and not rectsOverlap(r_no_t, L_no_targeting.br_rect) and not rectsOverlap(r_no_t, L_no_targeting.bl_rect),
		"R2-N1: narrow computeTargetingInfoRect respects br_rect when layout.targeting is nil")
end

print(string.format("mobile_hotbar_visuals_76_test: %d PASSED, %d FAILED", passed, failed))
if failed > 0 then os.exit(1) end
