-- Regression test suite for Batch 77:
--   1. Bottom-left Plan A declutter: remove dpad_toggle from permanent HUD (floating & sidebar),
--      single sleek vertical column [Z, R] + combat gap + [Atk] beside D-pad, compact row when hidden,
--      persist mobile_dpad_visible in toggleDpad(), combat vs peaceful dimming on Z/R vs Atk.
--   2. Top-right declutter: hide floating +/- zoom buttons, default persistent minimap OFF on phone
--      floating (ON on tablet), single-row 4 buttons [Map][Bag][Skills][Menu] with narrow
--      2-row wrap guard, Menu entries (Toggle D-Pad, Persistent Minimap, Map Zoom picker), and
--      mobile_show_minimap persistence in Mobile.lua + GameOptions.lua.
--   3. Dark-metal subtle-bevel _drawButton styling (normal vs pressed bevel inversion, chamfered
--      backdrop, semantic border tint, UI:drawFrame fallback when drawQuad == nil, tiny/zero rects).
--   4. Desktop zero regression (isMobileUI() == false).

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
-- Harness
-- =========================================================================
local mock_mobile = true
local mock_dp_scale = 1.0
local mock_safe = { x = 0, y = 0, w = 800, h = 480 }
local mock_now = 10000
local saved_settings = {}
local draw_quad_calls = {}
local draw_frame_calls = {}
local last_list_popup = nil

_G._t = function(s) return s end
_G.config = {
	settings = {
		locale = "en_US",
		screen_zoom = 1,
		font_scale = 1,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
		tome = {},
	},
}
package.loaded["config"] = _G.config

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	BLACK = { r = 0, g = 0, b = 0 },
	GOLD = { r = 255, g = 215, b = 0 },
}
_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_mobile end,
	isZhHans = function() return type(config.settings.locale) == "string" and config.settings.locale:sub(1, 2) == "zh" end,
	dp = function(v) return math.floor(v * mock_dp_scale + 0.5) end,
	getDisplayScale = function() return mock_dp_scale end,
	getSafeArea = function() return mock_safe end,
	getHudSafeArea = function() return mock_safe end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v > hi then return lo end
		if v < lo then return hi end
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
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	haptic = function() end,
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
string.toTString = function(s) return { tostring(s) } end
string.toString = function(s) return tostring(s) end

local function makeFont(sz)
	sz = sz or 12
	local cw = math.max(5, math.floor(sz * 0.55))
	local lh = math.max(10, math.floor(sz * 1.25))
	return {
		lineSkip = function() return lh end,
		size = function(_, s)
			local clean = tostring(s or ""):gsub("#[^#]*#", "")
			return #clean * cw, lh
		end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		draw = function(_, s, w)
			local clean = tostring(s or ""):gsub("#[^#]*#", "")
			local tw = math.max(4, #clean * cw)
			if w and w > 0 then tw = math.min(tw, w) end
			return {
				{ w = tw, h = lh, _tex_w = tw, _tex_h = lh, _tex = { toScreenFull = function() end } },
			}, 1, tw
		end,
	}
end

_G.core = {
	display = {
		size = function() return mock_safe.w, mock_safe.h, 0, 0, 0, 0, mock_safe.w, mock_safe.h end,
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
			return { getSize = function() return 16, 16 end, glTexture = function() return { toScreenFull = function() end }, 16, 16 end }
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quad_calls[#draw_quad_calls + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		drawQuadPart = function() end,
		glScissor = function() end,
		glScale = function() end,
		glTranslate = function() end,
		forceRedraw = function() end,
	},
	key = { set_current_handler = function() end, modState = function() return false end, setTextInput = function() return true end },
	mouse = { set_current_handler = function() end, setTouchMouseEvents = function() return true end, get = function() return 0, 0, 0 end },
	game = { getTime = function() return mock_now end },
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
}
_G.fs = { exists = function(p) local f = io.open(p, "r"); if f then f:close(); return true end return false end }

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

package.loaded["engine.ui.Dialog"] = {
	listPopup = function(_, title, desc, items, w, h, fct)
		last_list_popup = { title = title, desc = desc, items = items, w = w, h = h, fct = fct }
		return last_list_popup
	end,
	yesnoPopup = function(_, title, text, fct) if fct then fct(true) end end,
	simplePopup = function() end,
}

package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.Shader"] = { default = {}, cleanup = function() end }
package.loaded["engine.Tiles"] = { new = function() return {} end, loadImage = function() return nil end }
package.loaded["engine.Entity"] = { new = function(t) return t end }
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

local Mobile = require "mod.class.uiset.Mobile"

local function resetGame(w, h)
	mock_safe = { x = 0, y = 0, w = w or 800, h = h or 480 }
	saved_settings = {}
	_G.game = {
		w = mock_safe.w,
		h = mock_safe.h,
		dialogs = {},
		key = KeyBind.new(),
		mouse = Mouse.new(),
		turn = 10,
		log = function() end,
		logPlayer = function() end,
		onTickEnd = function(_, fn) fn() end,
		saveSettings = function(_, name, data)
			saved_settings[name] = data
			return true
		end,
		registerDialog = function(self, d) self.dialogs[#self.dialogs + 1] = d; self.dialogs[d] = true end,
		unregisterDialog = function(self, d)
			for i = #self.dialogs, 1, -1 do if self.dialogs[i] == d then table.remove(self.dialogs, i) break end end
			self.dialogs[d] = nil
		end,
	}
end

if ... == "hud_fixture" then
	return Mobile, resetGame, rectsOverlap, rectInside, draw_quad_calls,
		function(scale) mock_dp_scale = scale end,
		function(w, h) mock_safe.w, mock_safe.h, game.w, game.h = w, h, w, h end
end

-- =========================================================================
-- SECTION 1: Plan A Bottom-Left Declutter (Floating & Sidebar)
-- =========================================================================
do
	mock_dp_scale = 1.0
	config.settings.mobile_show_minimap = nil
	config.settings.mobile_hud_layout = nil

	local resolutions = {
		{ name = "320x240",  safe = { x = 0, y = 0, w = 320, h = 240 } },
		{ name = "640x360",  safe = { x = 0, y = 0, w = 640, h = 360 } },
		{ name = "800x480",  safe = { x = 0, y = 0, w = 800, h = 480 } },
		{ name = "960x540",  safe = { x = 0, y = 0, w = 960, h = 540 } },
		{ name = "1280x720", safe = { x = 0, y = 0, w = 1280, h = 720 } },
		{ name = "1280x800", safe = { x = 0, y = 0, w = 1280, h = 800 } },
	}
	for _, sc in ipairs(resolutions) do
		-- Floating with D-pad visible
		local L = Mobile.computeLayout(sc.safe, { hud_layout = "floating", dpad_visible = true })
		check(L.dpad_toggle == nil, "Plan A (" .. sc.name .. " float vis=true): dpad_toggle == nil")
		check(L.z_btn ~= nil and L.r_btn ~= nil and L.autofight_btn ~= nil,
			"Plan A (" .. sc.name .. " float vis=true): Z, R, Atk all present")
		if L.dpad_visible and L.dpad then
			check(L.z_btn.x == L.r_btn.x and L.r_btn.x == L.autofight_btn.x,
				"Plan A (" .. sc.name .. "): Z/R/Atk form a single vertical column")
			local zr_gap = L.r_btn.y - (L.z_btn.y + L.z_btn.h)
			local combat_gap = L.autofight_btn.y - (L.r_btn.y + L.r_btn.h)
			check(zr_gap >= 0 and combat_gap >= zr_gap,
				string.format("Plan A (%s): combat_gap (%d) >= zr_gap (%d)", sc.name, combat_gap, zr_gap))
			if sc.safe.w >= 640 then
				check(combat_gap > zr_gap,
					string.format("Plan A (%s): clear visual separation gap (%d > %d)", sc.name, combat_gap, zr_gap))
				-- Strictly narrower than old 2-column cluster (dpad.w + gap + 2*max(cell,42) + dpad_gap)
				local old_2col_w = L.dpad.w + L.gap + 2 * math.max(L.dpad.cell, 42) + L.dpad.gap
				check(L.bl_rect.w < old_2col_w - 30,
					string.format("Plan A (%s): bl_rect.w (%d) saves >= 30px vs old 2-col (%d)", sc.name, L.bl_rect.w, old_2col_w))
			end
			local btns = { L.dpad, L.z_btn, L.r_btn, L.autofight_btn }
			for i = 1, #btns do
				check(rectInside(btns[i], sc.safe), "Plan A (" .. sc.name .. "): btn " .. i .. " inside safe")
				for j = i + 1, #btns do
					check(not rectsOverlap(btns[i], btns[j]), "Plan A (" .. sc.name .. "): zero overlap " .. i .. "/" .. j)
				end
			end
		end
		check(not rectsOverlap(L.bl_rect, L.br_rect), "Plan A (" .. sc.name .. "): bl_rect vs br_rect disjoint")

		-- Floating with D-pad hidden
		local L_off = Mobile.computeLayout(sc.safe, { hud_layout = "floating", dpad_visible = false })
		check(L_off.dpad_toggle == nil, "Plan A (" .. sc.name .. " float vis=false): dpad_toggle == nil")
		check(L_off.wait_btn ~= nil and L_off.z_btn ~= nil and L_off.r_btn ~= nil and L_off.autofight_btn ~= nil,
			"Plan A (" .. sc.name .. " float vis=false): Wait/Z/R/Atk row present")
		check(L_off.autofight_btn.x - (L_off.r_btn.x + L_off.r_btn.w) >= L_off.r_btn.x - (L_off.z_btn.x + L_off.z_btn.w),
			"Plan A (" .. sc.name .. " float vis=false): combat gap before Atk")
		check(not rectsOverlap(L_off.bl_rect, L_off.br_rect), "Plan A (" .. sc.name .. " vis=false): bl/br disjoint")
	end

	-- Sidebar mode also omits dpad_toggle
	for _, vis in ipairs({ true, false }) do
		local Lsb = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "sidebar", dpad_visible = vis })
		check(Lsb.is_sidebar and Lsb.dpad_toggle == nil,
			"Plan A (sidebar vis=" .. tostring(vis) .. "): dpad_toggle == nil")
		check(Lsb.z_btn ~= nil and Lsb.r_btn ~= nil and Lsb.autofight_btn ~= nil,
			"Plan A (sidebar vis=" .. tostring(vis) .. "): Z/R/Atk present")
	end

	-- syncMobileZones never registers stale mobile_dpad_toggle zone; toggleDpad persists setting
	resetGame(800, 480)
	local ui = Mobile.new()
	ui:syncMobileZones(game.mouse, true)
	check(game.mouse:getZone("mobile_dpad_toggle") == nil, "Plan A: syncMobileZones registers no mobile_dpad_toggle zone")
	check(game.mouse:getZone("mobile_z") ~= nil and game.mouse:getZone("mobile_r") ~= nil and game.mouse:getZone("mobile_autofight") ~= nil,
		"Plan A: Z, R, Atk zones registered")

	local prev_vis = ui.dpad_visible
	ui:toggleDpad()
	check(ui.dpad_visible == not prev_vis, "Plan A: toggleDpad flips dpad_visible")
	check(config.settings.mobile_dpad_visible == ui.dpad_visible, "Plan A: toggleDpad updates config.settings.mobile_dpad_visible")
	check(type(saved_settings["mobile_settings"]) == "string"
		and saved_settings["mobile_settings"]:find("mobile_dpad_visible = " .. tostring(ui.dpad_visible), 1, true) ~= nil,
		"Plan A: toggleDpad persists mobile_dpad_visible via saveSettings")
end

-- =========================================================================
-- SECTION 2: Top-Right Single-Row 4 Buttons, Default Minimap & Menu Zoom
-- =========================================================================
do
	mock_dp_scale = 1.0
	config.settings.mobile_show_minimap = nil
	config.settings.mobile_hud_layout = nil

	-- 2A. Phone floating defaults: persistent minimap OFF, +/- zoom buttons omitted, single-row 4 buttons
	for _, sc in ipairs({
		{ name = "640x360", safe = { x = 0, y = 0, w = 640, h = 360 } },
		{ name = "800x480", safe = { x = 0, y = 0, w = 800, h = 480 } },
		{ name = "960x540", safe = { x = 0, y = 0, w = 960, h = 540 } },
	}) do
		local L = Mobile.computeLayout(sc.safe, { hud_layout = "floating", dpad_visible = true })
		check(L.no_minimap == true and L.minimap_rect == nil,
			"Top-Right (" .. sc.name .. " phone default): persistent minimap OFF by default")
		check(L.zoom_in_btn == nil and L.zoom_out_btn == nil,
			"Top-Right (" .. sc.name .. " phone default): +/- zoom buttons hidden on floating HUD")
		check(L.map_btn ~= nil and L.bag_btn ~= nil and L.skills_btn ~= nil and L.menu_btn ~= nil,
			"Top-Right (" .. sc.name .. "): all 4 buttons [Map][Bag][Skills][Menu] present")
		check(L.map_btn.y == sc.safe.y and L.bag_btn.y == sc.safe.y and L.skills_btn.y == sc.safe.y and L.menu_btn.y == sc.safe.y,
			"Top-Right (" .. sc.name .. "): all 4 buttons sit in ONE horizontal top-right row")
		check(L.map_btn.x + L.map_btn.w < L.bag_btn.x
			and L.bag_btn.x + L.bag_btn.w < L.skills_btn.x
			and L.skills_btn.x + L.skills_btn.w < L.menu_btn.x,
			"Top-Right (" .. sc.name .. "): strict left-to-right order [Map][Bag][Skills][Menu]")
		check(L.tr_rect.h == L.menu_btn.h,
			"Top-Right (" .. sc.name .. "): tr_rect height equals single button row height (" .. L.tr_rect.h .. ")")
		check(not rectsOverlap(L.tr_rect, L.tl_rect) and not rectsOverlap(L.tr_rect, L.br_rect),
			"Top-Right (" .. sc.name .. "): zero overlap with tl_rect and br_rect")
	end

	-- 2B. Ultra-narrow 320x240 wraps cleanly to 2 compact rows without overlapping tl_rect
	local L_tiny = Mobile.computeLayout({ x = 0, y = 0, w = 320, h = 240 }, { hud_layout = "floating", dpad_visible = true })
	check(L_tiny.no_minimap == true and L_tiny.zoom_in_btn == nil and L_tiny.zoom_out_btn == nil,
		"Top-Right (320x240): minimap off and zoom buttons hidden")
	check(L_tiny.map_btn.y == L_tiny.menu_btn.y and L_tiny.bag_btn.y == L_tiny.skills_btn.y
		and L_tiny.bag_btn.y > L_tiny.menu_btn.y,
		"Top-Right (320x240): ultra-narrow screen wraps cleanly to 2 rows")
	check(not rectsOverlap(L_tiny.tr_rect, L_tiny.tl_rect) and not rectsOverlap(L_tiny.tr_rect, L_tiny.br_rect),
		"Top-Right (320x240): wrapped 2-row cluster avoids tl_rect and br_rect")

	-- Tablet defaults follow device dimensions across layouts.
	resetGame(1280, 800)
	local L_tab = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 800 }, { hud_layout = "floating" })
	check(L_tab.no_minimap == false and L_tab.minimap_rect ~= nil and L_tab.zoom_in_btn == nil and L_tab.zoom_out_btn == nil,
		"Top-Right (tablet 1280x800 floating): minimap ON by default, zoom buttons omitted")
	local L_sb = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "sidebar" })
	check(L_sb.is_sidebar and L_sb.no_minimap == false and L_sb.minimap_rect ~= nil,
		"Top-Right (sidebar 1280x720): minimap ON by default")
	resetGame(800, 360)
	assert(Mobile.computeLayout(mock_safe).no_minimap and config.settings.mobile_show_minimap == nil)

	-- 2D. Opt-in persistent minimap ON on phone floating -> [Minimap][Menu] row 1 + [Bag][Skills] row 2, still no +/-
	config.settings.mobile_show_minimap = true
	local L_mm_on = Mobile.computeLayout({ x = 0, y = 0, w = 800, h = 480 }, { hud_layout = "floating" })
	check(L_mm_on.no_minimap == false and L_mm_on.minimap_rect ~= nil and L_mm_on.map_btn == nil,
		"Top-Right (phone opt-in minimap ON): shows minimap_rect and hides collapsed map_btn")
	check(L_mm_on.zoom_in_btn == nil and L_mm_on.zoom_out_btn == nil,
		"Top-Right (phone opt-in minimap ON): still hides +/- zoom buttons")
	check(L_mm_on.bag_btn.y == L_mm_on.skills_btn.y and L_mm_on.bag_btn.y > L_mm_on.minimap_rect.y,
		"Top-Right (phone opt-in minimap ON): Bag/Skills sit cleanly on row 2")
	config.settings.mobile_show_minimap = nil

	-- 2E. Mobile:init() default + toggleMinimap() persistence + getMainMenuItems() + openMapZoomPicker()
	resetGame(800, 480)
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_show_minimap = nil
	local ui_m = Mobile.new()
	check(ui_m.no_minimap == true and ui_m.layout.no_minimap == true,
		"Mobile:init() on phone floating sets no_minimap = true by default")

	local menu_items = ui_m:getMainMenuItems()
	local by_key = {}
	for _, it in ipairs(menu_items) do by_key[it.key] = it end
	check(by_key.mobile_dpad ~= nil, "Menu includes Toggle D-Pad")
	check(by_key.mobile_minimap ~= nil and by_key.mobile_minimap[1]:find("Off", 1, true) ~= nil,
		"Menu includes Persistent Minimap: Off when hidden")
	check(by_key.mobile_map_zoom ~= nil and by_key.mobile_map_zoom[1]:find("100%%", 1) ~= nil,
		"Menu includes Map Zoom (100%)")

	-- Toggle minimap via Menu item -> persists mobile_show_minimap = true
	by_key.mobile_minimap[2]()
	check(ui_m.no_minimap == false and config.settings.mobile_show_minimap == true,
		"Menu Persistent Minimap toggle enables minimap and updates config")
	check(type(saved_settings["mobile_settings"]) == "string"
		and saved_settings["mobile_settings"]:find("mobile_show_minimap = true", 1, true) ~= nil,
		"toggleMinimap persists mobile_show_minimap = true")

	local menu_items2 = ui_m:getMainMenuItems()
	local mm_item2
	for _, it in ipairs(menu_items2) do if it.key == "mobile_minimap" then mm_item2 = it end end
	check(mm_item2 and mm_item2[1]:find("On", 1, true) ~= nil, "Menu updates Persistent Minimap label to On")

	-- Open Map Zoom picker via Menu item & test Zoom In / Reset / Direct preset
	last_list_popup = nil
	by_key.mobile_map_zoom[2]()
	check(last_list_popup ~= nil and #last_list_popup.items >= 6,
		"openMapZoomPicker opens popup with Zoom In / Reset / Zoom Out + zoom steps")
	last_list_popup.fct(last_list_popup.items[1]) -- Zoom In (+)
	check(ui_m.mobile_zoom > 1.0, "Map Zoom picker Zoom In increases mobile_zoom (got " .. tostring(ui_m.mobile_zoom) .. ")")
	last_list_popup.fct(last_list_popup.items[2]) -- Reset 100%
	check(math.abs(ui_m.mobile_zoom - 1.0) < 1e-6, "Map Zoom picker Reset 100% restores mobile_zoom = 1.0")
	last_list_popup.fct(last_list_popup.items[3]) -- Zoom Out (-)
	check(ui_m.mobile_zoom < 1.0, "Map Zoom picker Zoom Out decreases mobile_zoom (got " .. tostring(ui_m.mobile_zoom) .. ")")
	config.settings.mobile_hud_layout = nil
	config.settings.mobile_show_minimap = nil
end

-- =========================================================================
-- SECTION 3: Dark-Metal Subtle-Bevel _drawButton Polish
-- =========================================================================
do
	resetGame(800, 480)
	local ui_b = Mobile.new()
	ui_b._frames = { btn = { tag = "btn" }, btn_sel = { tag = "btn_sel" }, panel = { tag = "panel" } }

	-- 3A. Normal state: dark-metal chamfered backdrop + bright top bevel + dark bottom bevel + semantic border
	draw_quad_calls = {}
	draw_frame_calls = {}
	ui_b:_drawButton({ x = 20, y = 30, w = 48, h = 36 }, "Menu", { id = "b_test", color = { 0.40, 0.85, 0.50 }, alpha = 0.78 })
	check(#draw_quad_calls == 9, "Dark-metal normal button emits 9 chamfered/bevel/border quads (got " .. #draw_quad_calls .. ")")
	check(#draw_frame_calls == 0, "Dark-metal button uses drawQuad directly when available")
	-- Check bevel quads (indices 4 and 5): normal top bevel is light (r>200), bottom bevel is dark (r<20)
	local top_bevel_n = draw_quad_calls[4]
	local bot_bevel_n = draw_quad_calls[5]
	check(top_bevel_n and top_bevel_n.y == 31 and top_bevel_n.r >= 200,
		"Dark-metal normal button draws subtle bright 1px top highlight")
	check(bot_bevel_n and bot_bevel_n.y == 30 + 36 - 2 and bot_bevel_n.r <= 20,
		"Dark-metal normal button draws dark 1px bottom bevel")
	-- Check semantic perimeter border color (index 6) reflects opts.color green
	local border_top = draw_quad_calls[6]
	check(border_top and border_top.g > border_top.r and border_top.g > border_top.b,
		"Dark-metal perimeter border uses semantic green tint")

	-- 3B. Pressed state: bevel inverts (dark top inset shadow + bright bottom rim) & darker/stronger alpha
	draw_quad_calls = {}
	ui_b._btn_held["b_test"] = 1
	ui_b:_drawButton({ x = 20, y = 30, w = 48, h = 36 }, "Menu", { id = "b_test", color = { 0.40, 0.85, 0.50 }, alpha = 0.78 })
	local top_bevel_p = draw_quad_calls[4]
	local bot_bevel_p = draw_quad_calls[5]
	check(top_bevel_p and top_bevel_p.y == 31 and top_bevel_p.r <= 20,
		"Dark-metal pressed button inverts top bevel to dark inset shadow")
	check(bot_bevel_p and bot_bevel_p.y == 30 + 36 - 2 and bot_bevel_p.r >= 200,
		"Dark-metal pressed button inverts bottom bevel to light rim")
	ui_b._btn_held["b_test"] = nil

	-- 3C. Tiny (4x4) and zero/negative rects never crash
	draw_quad_calls = {}
	local ok_tiny = pcall(ui_b._drawButton, ui_b, { x = 5, y = 5, w = 4, h = 4 }, "X", { id = "tiny" })
	local ok_zero = pcall(ui_b._drawButton, ui_b, { x = 5, y = 5, w = 0, h = 0 }, "X", { id = "zero" })
	check(ok_tiny and ok_zero, "Dark-metal _drawButton handles tiny (4x4) and zero rects safely")

	-- 3D. Graceful fallback to UI:drawFrame when core.display.drawQuad is nil
	local orig_dq = core.display.drawQuad
	core.display.drawQuad = nil
	draw_frame_calls = {}
	local ok_fb = pcall(ui_b._drawButton, ui_b, { x = 10, y = 10, w = 40, h = 32 }, "Bag", { id = "fb" })
	core.display.drawQuad = orig_dq
	check(ok_fb and #draw_frame_calls == 1, "Dark-metal _drawButton falls back cleanly to UI:drawFrame when drawQuad is nil")
end

-- =========================================================================
-- SECTION 4: Combat vs Peaceful Dimming Semantics on Z / R / Atk
-- =========================================================================
do
	resetGame(800, 480)
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_show_minimap = nil
	local ui_c = Mobile.new()
	ui_c._drawPlayerCard = function() end
	ui_c._drawJoystick = function() end
	ui_c.isTargeting = function() return false end

	local has_hostile_flag = false
	ui_c._hasAutofightVisibleHostile = function() return has_hostile_flag end

	local drawn_btns = {}
	ui_c._drawButton = function(_, rect, label, opts)
		if opts and opts.id then
			drawn_btns[opts.id] = { rect = rect, label = label, alpha = opts.alpha, color = opts.color }
		end
	end

	game.player = { x = 10, y = 10, dead = false, running = false, resting = false, hotkey_page = 1, nb_hotkey_pages = 7 }
	game.level = { map = { zoom = 1.0, tile_w = 64, tile_h = 64 }, entities = {} }

	-- Peaceful state: Z/R bright, Atk dimmed
	has_hostile_flag = false
	drawn_btns = {}
	ui_c:drawMobileOverlay()
	check(drawn_btns.mobile_dpad_toggle == nil, "Combat/Peaceful: dpad_toggle is never drawn")
	check(drawn_btns.mobile_z and drawn_btns.mobile_z.alpha >= 0.75,
		"Peaceful: Z button is bright (alpha=" .. tostring(drawn_btns.mobile_z and drawn_btns.mobile_z.alpha) .. ")")
	check(drawn_btns.mobile_r and drawn_btns.mobile_r.alpha >= 0.75,
		"Peaceful: R button is bright (alpha=" .. tostring(drawn_btns.mobile_r and drawn_btns.mobile_r.alpha) .. ")")
	check(drawn_btns.mobile_autofight and drawn_btns.mobile_autofight.alpha <= 0.36,
		"Peaceful: Atk button is subtly dimmed (alpha=" .. tostring(drawn_btns.mobile_autofight and drawn_btns.mobile_autofight.alpha) .. ")")

	-- Combat state: Atk bright warm red-orange, Z/R smoothly dimmed
	has_hostile_flag = true
	drawn_btns = {}
	ui_c:drawMobileOverlay()
	check(drawn_btns.mobile_autofight and drawn_btns.mobile_autofight.alpha >= 0.85
		and drawn_btns.mobile_autofight.color and drawn_btns.mobile_autofight.color[1] >= 0.90,
		"Combat: Atk button is bright warm red-orange")
	check(drawn_btns.mobile_z and drawn_btns.mobile_z.alpha <= 0.38,
		"Combat: Z button smoothly dims (alpha=" .. tostring(drawn_btns.mobile_z and drawn_btns.mobile_z.alpha) .. ")")
	check(drawn_btns.mobile_r and drawn_btns.mobile_r.alpha <= 0.38,
		"Combat: R button smoothly dims (alpha=" .. tostring(drawn_btns.mobile_r and drawn_btns.mobile_r.alpha) .. ")")
	config.settings.mobile_hud_layout = nil
end

-- =========================================================================
-- SECTION 5: Desktop Zero Regression (isMobileUI() == false) & R1-N3
-- =========================================================================
do
	mock_mobile = false
	resetGame(1280, 720)
	config.settings.mobile_dpad_visible = nil
	config.settings.mobile_show_minimap = nil
	local ui_pc = Mobile.new()
	check(ui_pc:setMapZoom(1.25) == false, "Desktop: setMapZoom is a no-op when isMobileUI() == false")
	check(ui_pc:stepMapZoom(1) == false, "Desktop: stepMapZoom is a no-op when isMobileUI() == false")
	-- R1-N3: Direct toggleDpad()/toggleMinimap() on non-mobile never writes mobile_settings.cfg
	saved_settings = {}
	ui_pc:toggleDpad()
	ui_pc:toggleMinimap()
	check(saved_settings["mobile_settings"] == nil,
		"R1-N3: toggleDpad/toggleMinimap on desktop never writes mobile_settings")
	check(config.settings.mobile_dpad_visible == nil and config.settings.mobile_show_minimap == nil,
		"R1-N3: toggleDpad/toggleMinimap on desktop never mutates mobile config settings")
	mock_mobile = true
end

-- =========================================================================
-- SECTION 6: Batch 77r Audit Regression Probes (R1-M1/R2-N3, R1-N1..N2, R2-N1)
-- =========================================================================
do
	-- 6A. R1-M1 + R2-N3: Full ultra-narrow floating matrix (incl. 320x240 @ dp=1.5/2.0) + real syncMobileZones() / Mouse:getZone()
	local narrow_sizes = {
		{ w = 320, h = 240 },
		{ w = 360, h = 240 },
		{ w = 400, h = 240 },
		{ w = 480, h = 320 },
		{ w = 640, h = 360 },
		{ w = 800, h = 480 },
		{ w = 1280, h = 720 },
	}
	local dps = { 1.0, 1.25, 1.5, 2.0 }
	local scales = { 0.88, 1.0, 1.12 }
	local checked_combos = 0
	for _, sz in ipairs(narrow_sizes) do
		for _, dp in ipairs(dps) do
			mock_dp_scale = dp
			for _, sc in ipairs(scales) do
				for _, no_mm in ipairs({ true, false }) do
					for _, dvis in ipairs({ true, false }) do
						local safe = { x = 0, y = 0, w = sz.w, h = sz.h }
						local L = Mobile.computeLayout(safe, {
							hud_layout = "floating",
							dpad_visible = dvis,
							no_minimap = no_mm,
							hud_scale = sc,
						})
						local tag = string.format("%dx%d@%.2f sc=%.2f nomm=%s dvis=%s",
							sz.w, sz.h, dp, sc, tostring(no_mm), tostring(dvis))
						check(not rectsOverlap(L.tl_rect, L.tr_rect),
							"R1-M1 (" .. tag .. "): zero tl_rect vs tr_rect overlap")
						check(not rectsOverlap(L.bl_rect, L.br_rect),
							"R1-M1 (" .. tag .. "): zero bl_rect vs br_rect overlap")
						check(not rectsOverlap(L.tr_rect, L.br_rect),
							"R1-M1 (" .. tag .. "): zero tr_rect vs br_rect overlap")
						check(rectInside(L.tr_rect, safe),
							"R1-M1 (" .. tag .. "): tr_rect inside safe")
						if L.minimap_rect then
							check(not rectsOverlap(L.tl_rect, L.minimap_rect),
								"R1-M1 (" .. tag .. "): minimap_rect avoids tl_rect")
						end
						if L.map_btn then
							check(not rectsOverlap(L.tl_rect, L.map_btn),
								"R1-M1 (" .. tag .. "): map_btn avoids tl_rect")
						end
						check(not rectsOverlap(L.tl_rect, L.bag_btn),
							"R1-M1 (" .. tag .. "): bag_btn avoids tl_rect")
						checked_combos = checked_combos + 1
					end
				end
			end
		end
	end
	check(checked_combos == 336, "R1-M1: verified all 336 ultra-narrow/wide floating combos")

	-- Explicit real syncMobileZones() + Mouse:getZone() collision probe for the two exact reported cases
	local function zoneRect(z)
		return { x = z.x1, y = z.y1, w = z.x2 - z.x1, h = z.y2 - z.y1 }
	end
	for _, case in ipairs({
		{ name = "320x240@dp2.0 nomm=true",  dp = 2.0, sc = 1.0,  no_mm = true  },
		{ name = "320x240@dp1.5 sc=1.12 mm", dp = 1.5, sc = 1.12, no_mm = false },
	}) do
		mock_dp_scale = case.dp
		resetGame(320, 240)
		config.settings.mobile_hud_layout = "floating"
		config.settings.mobile_hud_scale = case.sc
		config.settings.mobile_show_minimap = not case.no_mm
		local ui_z = Mobile.new()
		ui_z:syncMobileZones(game.mouse, true)
		local zp = game.mouse:getZone("mobile_portrait")
		check(zp ~= nil, "R1-M1 (" .. case.name .. "): mobile_portrait zone registered")
		local pr = zp and zoneRect(zp)
		for _, zname in ipairs({ "mobile_menu", "mobile_bag", "mobile_skills", "mobile_map", "mobile_minimap" }) do
			local zr_raw = game.mouse:getZone(zname)
			if zr_raw and pr then
				check(not rectsOverlap(pr, zoneRect(zr_raw)),
					"R1-M1 (" .. case.name .. "): " .. zname .. " zone never overlaps mobile_portrait")
			end
		end
	end
	mock_dp_scale = 1.0
	config.settings.mobile_hud_layout = nil
	config.settings.mobile_hud_scale = nil
	config.settings.mobile_show_minimap = nil

	-- 6B. R1-N1: Stale player/uiset guard in openMapZoomPicker()
	resetGame(800, 480)
	local p_alive = { dead = false }
	local p_other = { dead = false }
	game.player = p_alive
	local ui_zm = Mobile.new()
	game.uiset = ui_zm
	ui_zm.mobile_zoom = 1.0

	last_list_popup = nil
	ui_zm:openMapZoomPicker()
	check(last_list_popup ~= nil, "R1-N1: openMapZoomPicker opened")
	-- Replace game.player before selecting Zoom In -> no-op!
	game.player = p_other
	last_list_popup.fct(last_list_popup.items[1])
	check(math.abs(ui_zm.mobile_zoom - 1.0) < 1e-6, "R1-N1: stale player switch blocks openMapZoomPicker mutation")

	-- Mark original player dead before selecting Zoom Out -> no-op!
	game.player = p_alive
	last_list_popup = nil
	ui_zm:openMapZoomPicker()
	p_alive.dead = true
	last_list_popup.fct(last_list_popup.items[3])
	check(math.abs(ui_zm.mobile_zoom - 1.0) < 1e-6, "R1-N1: dead player blocks openMapZoomPicker mutation")
	p_alive.dead = false

	-- Replace game.uiset before selecting Reset/Zoom In -> no-op!
	last_list_popup = nil
	ui_zm:openMapZoomPicker()
	game.uiset = {}
	last_list_popup.fct(last_list_popup.items[1])
	check(math.abs(ui_zm.mobile_zoom - 1.0) < 1e-6, "R1-N1: replaced uiset blocks openMapZoomPicker mutation")

	-- 6C. R1-N2: Clamp negative/out-of-range alpha to [0, 1] and skip text on tiny rects (< 8px)
	resetGame(800, 480)
	local ui_a = Mobile.new()
	ui_a._frames = { btn = { tag = "btn" }, btn_sel = { tag = "btn_sel" } }
	ui_a._label_font = makeFont(14)
	local text_draws = {}
	local orig_dfl = Base.drawFontLine
	Base.drawFontLine = function(_, font, text, w)
		local tw, th = font:size(text)
		return {
			w = tw, h = th, tw = math.max(1, tw), th = math.max(1, th),
			t = {
				toScreenFull = function(_, x, y, dw, dh, _, _, _, _, _, a)
					text_draws[#text_draws + 1] = { x = x, y = y, w = dw, h = dh, a = a }
				end,
			},
		}
	end
	-- Tiny 6x6 rect skips text completely
	text_draws = {}
	ui_a:_drawButton({ x = 10, y = 10, w = 6, h = 6 }, "Menu", { id = "tiny_txt", alpha = 0.8 })
	check(#text_draws == 0, "R1-N2: tiny rect (< 8px) skips centered text draw")
	-- Compact 14x10 rect scales text inside both width AND height
	text_draws = {}
	ui_a:_drawButton({ x = 10, y = 10, w = 14, h = 10 }, "Menu", { id = "small_txt", alpha = -0.5 })
	check(#text_draws == 2, "R1-N2: 14x10 rect draws scaled text with clamped alpha")
	if #text_draws == 2 then
		check(text_draws[2].w <= 10 and text_draws[2].h <= 8,
			string.format("R1-N2: text scaled to fit 14x10 rect (dw=%d, dh=%d)", text_draws[2].w, text_draws[2].h))
		check(text_draws[1].a >= 0 and text_draws[1].a <= 1 and text_draws[2].a >= 0 and text_draws[2].a <= 1,
			"R1-N2: negative input alpha clamped cleanly into [0, 1]")
	end
	-- UI:drawFrame fallback also receives clamped alpha in [0, 1]
	local orig_dq2 = core.display.drawQuad
	core.display.drawQuad = nil
	draw_frame_calls = {}
	ui_a:_drawButton({ x = 10, y = 10, w = 40, h = 32 }, "Bag", { id = "neg_fb", alpha = -2.0 })
	ui_a:_drawButton({ x = 10, y = 10, w = 40, h = 32 }, "Bag", { id = "hi_fb", alpha = 5.0 })
	core.display.drawQuad = orig_dq2
	Base.drawFontLine = orig_dfl
	check(#draw_frame_calls == 2 and draw_frame_calls[1].a == 0 and draw_frame_calls[2].a == 1,
		"R1-N2: UI:drawFrame fallback clamps alpha to [0, 1]")

	-- 6D. R2-N1: GameMenu KEY_RANK orders mobile_minimap & mobile_map_zoom right after mobile_dpad (above keybinds!)
	local gm_src = assert(io.open("game/engines/default/engine/dialogs/GameMenu.lua", "r")):read("*a")
	local r_dpad = tonumber(gm_src:match("mobile_dpad%s*=%s*([%d%.]+)"))
	local r_mm = tonumber(gm_src:match("mobile_minimap%s*=%s*([%d%.]+)"))
	local r_zoom = tonumber(gm_src:match("mobile_map_zoom%s*=%s*([%d%.]+)"))
	local r_exp = tonumber(gm_src:match("export_saves%s*=%s*([%d%.]+)"))
	check(r_dpad and r_mm and r_zoom and r_exp and r_dpad < r_mm and r_mm < r_zoom and r_zoom < r_exp,
		string.format("R2-N1: GameMenu KEY_RANK orders dpad(%s) < minimap(%s) < map_zoom(%s) < export_saves(%s)",
			tostring(r_dpad), tostring(r_mm), tostring(r_zoom), tostring(r_exp)))
end

-- Batch 107: exercise the frame-to-frame zone cache, including targeting transitions.
do
	local size = core.display.size
	mock_dp_scale = 2
	config.settings.mobile_show_minimap = nil
	for _, short in ipairs({599, 600}) do
		core.display.size = function() return 1280, 720, false, false, 2400, (1199 - short) * 2, 2400, short * 2 end
		local ui = Mobile.new()
		assert(ui.no_minimap == (short < 600) and ui.layout.no_minimap == ui.no_minimap)
		assert(config.settings.mobile_show_minimap == nil)
	end
	core.display.size = size
	local function geometry(r)
		return table.concat({r.x, r.y, r.w, r.h}, ",")
	end
	local function verifySlots(ui, player)
		local hk, seen = ui.layout.hotkeys, {}
		local info = ui:_getHotbarViewInfo(player)
		for view = 1, info.total_views do
			for sub = 0, info.is_narrow_5 and 1 or 0 do
				ui.hk_subpage = sub
				ui:_setHotbarView(player, view)
				for row = 0, hk.rows - 1 do
					for col = 0, hk.cols - 1 do
						local slot = Mobile.resolveHotkeySlotAt(hk.x + (col + 0.5) * hk.slot_s,
							hk.y + (row + 0.5) * hk.slot_s, hk, player.hotkey_page, ui:_getCurrentHotbarOffset())
						if slot then seen[slot] = true end
					end
				end
			end
		end
		for i = 1, 84 do assert(seen[i], "unreachable slot " .. i) end
	end
	local function scenario(v, scale, locale, pad, mm, preset)
		mock_dp_scale = v[3] or 1
		resetGame(v[1], v[2])
		mock_safe.x, mock_safe.y = 7, 3
		local s = config.settings
		s.locale, s.mobile_hud_scale, s.mobile_hud_layout = locale, scale, "sidebar"
		s.mobile_hotbar_layout, s.mobile_show_minimap, s.mobile_dpad_visible = preset, mm, pad
		local m, action, drawn = game.mouse
		local effects = {}
		package.loaded["mod.class.uiset.Minimalist"].handleEffect = function(_, _, id, _, _, _, _, _, bx, by)
			effects[#effects+1] = {id=id, x=bx, y=by}
		end
		local p = { x = 5, y = 5, hotkey_page = 1, nb_hotkey_pages = 7, runStop = function(self) self.running = false end }
		game.player, game.level = p, { map = { zoom = 1, tile_w = 64, tile_h = 64 }, entities = {} }
		p.tmp, p.sustain_talents = { haste = {}, stun = {} }, {}
		p.tempeffect_def = { haste = {status="beneficial"}, stun = {status="detrimental"} }
		game.party = {m_list={p, {}}}
		game.level.map.getObject = function() return {} end
		game.level.map.checkEntity = function() return true end
		game.key.triggerVirtual = function(_, name) action = name end
		m:registerZone(0, 0, game.w, game.h, function() error("map leak") end, nil, "playmap")
		local ui = Mobile.new()
		local L = ui.layout
		assert(L.no_minimap == not mm)
		assert(L.is_sidebar == (v[1] ~= 568))
		ui.performAutoFight = function() error("attack while targeting") end
		ui.openHotkeyPagePicker = function() action = "picker" end
		local draw = ui._drawButton
		ui._drawButton = function(self, r, label, opts)
			assert(not label:find("#", 1, true))
			drawn[opts.id] = opts.alpha
			return draw(self, r, label, opts)
		end
		local function tap(r, name)
			action = nil
			local hit = m:dispatchFirstMatching("left", r.x + r.w / 2, r.y + r.h / 2, nil, nil, "button")
			assert(hit and hit == m:getZone("mobile_" .. name), name)
			return action
		end
		local function pinned()
			return geometry(L.hotkeys) .. geometry(L.prev_btn) .. geometry(L.page_label) .. geometry(L.next_btn)
		end
		local before = pinned()
		local pool = ({standard="unused_stats", large="unused_talents", xlarge="unused_generics", max="unused_talents_types"})[preset]
		assert(not L.is_sidebar or L.hotkeys.rows > 4 or L.hotkeys.slot_s >= util.dp(40) - 1)
		for _, target in ipairs({false, true, false}) do
			game.targetmode_key, game.target = target and game.key or nil, target and {x=6, y=6} or nil
			for _, points in ipairs({1, 0}) do
				p[pool] = points
				drawn = {}
				ui:display(1)
				effects = {}
				ui:displayBuffs(L.places.buffs.scale, L.places.buffs.x, L.places.buffs.y)
				assert(#effects == 2 and effects[1].id == "stun" and effects[2].id == "haste")
				for _, e in ipairs(effects) do assert(e.x == L.map_effects_rect.x and e.y == L.map_effects_rect.y) end
				assert(ui.layout == L and before == pinned())
				assert(not L.zoom_in_btn and not L.zoom_out_btn and not m:getZone("mobile_zoom_in") and not m:getZone("mobile_zoom_out"))
				local controls = {L.player_card, L.dpad or L.wait_btn, L.z_btn, L.r_btn,
					L.autofight_btn, L.hotkeys, L.prev_btn, L.next_btn, L.page_label}
				if points > 0 then controls[#controls+1] = L.levelup_btn end
				if not (target and L.is_sidebar) then
					for _, r in ipairs({L.menu_btn, L.skills_btn, L.bag_btn, L.map_btn or L.minimap_rect}) do controls[#controls+1] = r end
				else
					for _, key in ipairs({"menu", "skills", "bag", "map"}) do
						assert(not m:getZone("mobile_" .. key) and not drawn["mobile_" .. key])
					end
					if mm then controls[#controls+1] = L.minimap_rect end
				end
				if target then
					local t = L.targeting
					for _, r in ipairs({t.cancel_btn, t.prev_btn, t.next_btn, t.cast_btn, t.info_rect}) do controls[#controls+1] = r end
					for _, key in ipairs({"z", "r", "autofight"}) do
						assert(drawn["mobile_" .. key] < 0.3 and not tap(L[key .. "_btn"], key))
					end
				end
				if L.is_sidebar then
					assert(L.party_rect.h > 0 and L.buffs_rect.h == 0)
					controls[#controls+1] = L.party_rect
				else
					local h = math.ceil(43 * L.pf_scale)
					controls[#controls+1] = {x=L.places.party.x, y=L.places.party.y, w=h*2, h=h}
				end
				controls[#controls+1] = L.map_effects_rect
				assert(#ui._active_pills == (target and 0 or 2))
				for _, pill in ipairs(ui._active_pills) do
					assert(pill.id ~= "levelup" and pill.h >= util.dp(26))
					controls[#controls+1] = pill
				end
				if L.places.gamelog.h > 1 then controls[#controls+1] = L.places.gamelog end
				for i, r in ipairs(controls) do
					for j = 1, i-1 do assert(not rectsOverlap(r, controls[j]), table.concat({v[1],scale,tostring(pad),tostring(mm),preset,i,j,geometry(r),geometry(controls[j])}," ")) end
				end
				assert(tap(L.page_label, "page_label") == "picker")
				assert(tap(L.player_card, "portrait") == "SHOW_CHARACTER_SHEET")
				if points > 0 then
					assert(L.levelup_btn.x - L.player_card.x - L.player_card.w >= util.dp(4))
				else
					assert(L.player_card.w == L.tl_rect.w and L.portrait.w == L.player_card.w)
				end
				assert((m:getZone("mobile_levelup") ~= nil) == (points > 0))
				assert((drawn.mobile_levelup ~= nil) == (points > 0))
				if points > 0 then
					p.running = true
					local result = tap(L.levelup_btn, "levelup")
					if target then assert(not result and p.running) else assert(result == "LEVELUP" and not p.running) end
					p.running = false
				end
				if L.is_sidebar then
					assert(L.map_rect.w >= L.safe.w * (L.is_tablet_canvas and 0.55 or 0.50))
					assert(L.br_rect.y == L.page_label.y and L.page_label.y + L.page_label.h < L.hotkeys.y)
					assert(L.br_rect.y + L.br_rect.h == L.z_btn.y + L.z_btn.h)
					assert(geometry(L.bl_rect) == geometry(L.dpad or L.wait_btn))
					local x = L.r_btn.x + L.r_btn.w
					assert(L.autofight_btn.x - x >= util.dp(10))
					tap({x=x, y=L.r_btn.y, w=L.autofight_btn.x-x, h=L.r_btn.h}, "right_rail_bg_bot")
				end
			end
		end
		verifySlots(ui, p)
	end
	for _, v in ipairs({{568,320},{640,360},{760,360},{800,360},{853,384},{1200,540},{1371,617,1.714},{2400,1080,2},{960,600}}) do
		for _, scale in ipairs({0.75, 1, 1.25}) do
			for _, lang in ipairs({"en_US","zh_hans"}) do
				for _, pad in ipairs({true,false}) do
					for _, mm in ipairs({false,true}) do
						for _, preset in ipairs({"standard","large","xlarge","max"}) do
							scenario(v, scale, lang, pad, mm, preset)
						end
					end
				end
			end
		end
	end
end

print(string.format("mobile_hud_declutter_77_test: %d PASSED, %d FAILED", passed, failed))
if failed > 0 then os.exit(1) end
