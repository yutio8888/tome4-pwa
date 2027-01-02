-- Regression test suite for Batch 78:
--   1. Configurable mobile hotbar grid size presets ("standard" 12, "large" 16, "xlarge" 18-20, "max" 24, "compact" 30, "dense" 36)
--      across both floating and sidebar layouts and a full multi-resolution x dp x hud_scale matrix.
--   2. Configurable mobile max hotkey pages (7 = 84, 8 = 96, 10 = 120 slots), non-destructive shrinking,
--      real HotkeysIconsDisplay:display() + onMouse() + PlayerHotkeys parity across pages 8..10,
--      view-based pagination, trailing-slot clamping, and long-press bind/unbind on slot 119.
--   3. In-game GameMenu quick entry ("mobile_hotbar_config", KEY_RANK = 34.8), openHotbarConfigPicker
--      stale-context guards, ASCII English active markers, and desktop isolation.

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
local saved_settings = {}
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
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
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
		drawQuad = function() end,
		drawQuadPart = function() end,
		glScissor = function() end,
		glScale = function() end,
		glTranslate = function() end,
		forceRedraw = function() end,
	},
	key = { set_current_handler = function() end, modState = function() return false end, setTextInput = function() return true end },
	mouse = { set_current_handler = function() end, setTouchMouseEvents = function() return true end, get = function() return 0, 0, 0 end },
	game = { getTime = function() return 10000 end },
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
Base.drawFrame = function() end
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

local Dialog = require "engine.ui.Dialog"
Dialog.font = Base.font
Dialog.font_h = Base.font_h
Dialog.font_bold = Base.font_bold
Dialog.font_bold_h = Base.font_bold_h

local orig_dialog_listPopup = Dialog.listPopup
local function captureListPopup()
	last_list_popup = nil
	Dialog.listPopup = function(_, title, desc, items, w, h, fct)
		last_list_popup = { title = title, desc = desc, items = items, w = w, h = h, fct = fct }
		return last_list_popup
	end
end
local function restoreListPopup()
	Dialog.listPopup = orig_dialog_listPopup
end

package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.Shader"] = { default = {}, cleanup = function() end }
package.loaded["engine.Tiles"] = { new = function(w, h) return { w = w, h = h } end, loadImage = function() return nil end }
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
	init = function(self) self.sizes = self.sizes or {} end,
	activate = function(self) self.sizes = self.sizes or {}; if self.resizeIconsHotkeysToolbar then self:resizeIconsHotkeysToolbar() end end,
	display = function() end,
	displayHotkeys = function() end,
	displayBuffs = function() end,
	handleEffect = function() end,
}

local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
local PlayerHotkeys = require "engine.interface.PlayerHotkeys"
local Mobile = require "mod.class.uiset.Mobile"
local GameMenu = require "engine.dialogs.GameMenu"

local function resetGame(w, h)
	mock_safe = { x = 0, y = 0, w = w or 800, h = h or 480 }
	saved_settings = {}
	_G.game = {
		w = mock_safe.w,
		h = mock_safe.h,
		__mod_info = { short_name = "tome" },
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

-- =========================================================================
-- SECTION 1: Full Multi-Resolution x DP x Scale x Preset x Mode Matrix
-- =========================================================================
do
	local presets = { "standard", "large", "xlarge", "max", "compact", "dense" }
	local sizes = {
		{ name = "320x240",  w = 320,  h = 240 },
		{ name = "640x360",  w = 640,  h = 360 },
		{ name = "720x360",  w = 720,  h = 360 },
		{ name = "800x400",  w = 800,  h = 400 },
		{ name = "960x440",  w = 960,  h = 440 },
		{ name = "1280x720", w = 1280, h = 720 },
		{ name = "1280x800", w = 1280, h = 800 },
	}
	local dps = { 1.0, 1.5, 2.0 }
	local scales = { 0.85, 1.0, 1.12 }
	local modes = { "floating", "sidebar" }

	local checked_cases = 0
	for _, preset in ipairs(presets) do
		for _, mode in ipairs(modes) do
			for _, sz in ipairs(sizes) do
				for _, dp in ipairs(dps) do
					mock_dp_scale = dp
					for _, sc in ipairs(scales) do
						local safe = { x = 0, y = 0, w = sz.w, h = sz.h }
						local L = Mobile.computeLayout(safe, {
							hud_layout = mode,
							hotbar_layout = preset,
							dpad_visible = true,
							hud_scale = sc,
						})
						local tag = string.format("%s/%s/%s@%.1f/s%.2f", preset, mode, sz.name, dp, sc)
						check(L.hotkeys ~= nil and L.hotkeys.cols >= 3 and L.hotkeys.rows >= 2 and L.hotkeys.slot_s >= 16,
							"Matrix (" .. tag .. "): valid hotkeys layout")
						check(rectInside(L.tl_rect, safe), "Matrix (" .. tag .. "): tl_rect inside safe")
						check(rectInside(L.tr_rect, safe), "Matrix (" .. tag .. "): tr_rect inside safe")
						check(rectInside(L.bl_rect, safe), "Matrix (" .. tag .. "): bl_rect inside safe")
						check(rectInside(L.br_rect, safe), "Matrix (" .. tag .. "): br_rect inside safe")
						check(not rectsOverlap(L.tl_rect, L.tr_rect), "Matrix (" .. tag .. "): tl vs tr disjoint")
						check(not rectsOverlap(L.bl_rect, L.br_rect), "Matrix (" .. tag .. "): bl vs br disjoint")
						check(not rectsOverlap(L.tr_rect, L.br_rect), "Matrix (" .. tag .. "): tr vs br disjoint")
						check(not rectsOverlap(L.tl_rect, L.bl_rect), "Matrix (" .. tag .. "): tl vs bl disjoint")
						if L.targeting and L.targeting.block_rect then
							local tb = L.targeting.block_rect
							check(rectInside(tb, safe), "Matrix (" .. tag .. "): targeting.block_rect inside safe")
							if not L.is_sidebar then
								check(not rectsOverlap(tb, L.tr_rect),
									"Matrix (" .. tag .. "): floating targeting.block_rect never overlaps tr_rect")
							end
						end
						checked_cases = checked_cases + 1
					end
				end
			end
		end
	end
	check(checked_cases == 756, "Matrix: verified all 756 preset x mode x res x dp x scale combos")

	-- Compare capacities in the same safe area, including high-density fallback.
	for _, size in ipairs({{1920,864}, {1280,800}, {1280,720}, {720,360}, {320,240}}) do
		local safe = {x=32, y=8, w=size[1]-48, h=size[2]-16}
		for _, mode in ipairs({"auto", "sidebar", "floating"}) do
			for _, hand in ipairs({"left", "right"}) do
				for _, scale in ipairs({1, 2, 2.5, 3}) do
					local opts = {hud_layout=mode, handedness=hand, dpad_visible=true,
						dp=function(v) return math.floor(v * scale + 0.5) end}
					local last = 0
					for _, key in ipairs({"max", "compact", "dense"}) do
						opts.hotbar_layout = key
						local hk = Mobile.computeLayout(safe, opts).hotkeys
						local count = hk.cols * hk.rows
						assert(count >= last and rectInside(hk, safe), key .. " capacity and insets")
						if count > 24 then assert(hk.slot_s >= opts.dp(24)) end
						if size[1] >= 1280 and scale == 1 then
							assert(count == ({max=24, compact=30, dense=36})[key])
						end
						last = count
					end
				end
			end
		end
	end

	-- Verify exact preset dimensions realized on spacious floating & sidebar screens
	mock_dp_scale = 1.0
	local fl_expect = {
		standard = { 6, 2 },
		large    = { 8, 2 },
		xlarge   = { 6, 3 },
		max      = { 8, 3 },
		compact  = { 10, 3 },
		dense    = { 12, 3 },
	}
	for pkey, dim in pairs(fl_expect) do
		local L = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 800 }, { hud_layout = "floating", hotbar_layout = pkey })
		check(L.hotkeys.cols == dim[1] and L.hotkeys.rows == dim[2],
			string.format("Floating preset %s yields %dx%d (got %dx%d)", pkey, dim[1], dim[2], L.hotkeys.cols, L.hotkeys.rows))
	end
	local sb_expect = {
		standard = { 3, 4 },
		large    = { 4, 4 },
		xlarge   = { 4, 5 },
		max      = { 4, 6 },
		compact  = { 5, 6 },
		dense    = { 6, 6 },
	}
	for pkey, dim in pairs(sb_expect) do
		local L = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "sidebar", hotbar_layout = pkey })
		check(L.is_sidebar and L.hotkeys.cols == dim[1] and L.hotkeys.rows == dim[2],
			string.format("Sidebar preset %s yields %dx%d (got %dx%d)", pkey, dim[1], dim[2], L.hotkeys.cols, L.hotkeys.rows))
	end

	-- Verify "max" preset on compact sidebar phone steps down cleanly without breaking sidebar mode
	local L_sb_compact = Mobile.computeLayout({ x = 0, y = 0, w = 720, h = 360 }, { hud_layout = "sidebar", hotbar_layout = "max" })
	check(L_sb_compact.is_sidebar == true and L_sb_compact.hotkeys.slot_s >= 20,
		"Sidebar max preset on compact 720x360 steps down cleanly without breaking sidebar")
end

-- =========================================================================
-- SECTION 2: Unified Slot Addressing, Pagination & Real HotkeysIconsDisplay Parity
-- =========================================================================
do
	mock_dp_scale = 1.0
	local dummy_icon = { toScreen = function() end }

	local function makeTestPlayer(pages)
		local activated = {}
		local talents = {}
		local hotkey = {}
		local total_slots = 12 * pages
		for s = 1, total_slots do
			local tid = "T_SLOT_" .. s
			talents[tid] = { id = tid, name = "Skill " .. s, mode = "activated", display_entity = dummy_icon }
			hotkey[s] = { "talent", tid }
		end
		return {
			changed = true,
			hotkey_page = 1,
			nb_hotkey_pages = pages,
			hotkey = hotkey,
			talents = {},
			talents_cd = {},
			sustain_talents = {},
			_activated = activated,
			getTalentFromId = function(_, tid) return talents[tid] end,
			isTalentCoolingDown = function() return nil end,
			isTalentActive = function() return false end,
			preUseTalent = function() return true end,
			setHotkeyPage = function(self, v) self.hotkey_page = v; self.changed = true end,
			nextHotkeyPage = function(self) self.hotkey_page = util.boundWrap(self.hotkey_page + 1, 1, self.nb_hotkey_pages); self.changed = true end,
			prevHotkeyPage = function(self) self.hotkey_page = util.boundWrap(self.hotkey_page - 1, 1, self.nb_hotkey_pages); self.changed = true end,
			activateHotkey = function(self, slot) self._activated[#self._activated + 1] = slot end,
		}
	end

	-- Batch 116: exercise real zone dispatch, including the four-pixel slot deadzone.
	do
		resetGame(1200, 540)
		config.settings.mobile_hud_layout = "sidebar"
		config.settings.mobile_hotbar_layout = "standard"
		config.settings.mobile_show_minimap = false
		local p = makeTestPlayer(7)
		game.player = p
		local ui = Mobile.new()
		game.uiset = ui
		ui:activate()
		local L, m = ui.layout, game.mouse
		local hk = L.hotkeys
		assert(hk.slot_s >= 72 and ui.hotkeys_display_icons.icon_w == hk.slot_s - 8)
		m:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
		ui:displayHotkeys(1, hk.x, hk.y)
		ui:syncMobileZones(m, true)
		local picks = 0
		ui.openHotkeyPagePicker = function() picks = picks + 1 end
		for _, edge in ipairs({0, 1}) do
			local function tap(r)
				m:receiveMouse("left", r.x + edge * (r.w - 1), r.y + edge * (r.h - 1), true)
			end
			tap(L.next_btn)
			assert(p.hotkey_page == 2)
			tap(L.prev_btn)
			assert(p.hotkey_page == 1)
			tap(L.page_label)
			assert(picks == edge + 1 and p.hotkey_page == 1)
		end
		local zone = m:getZone("hotkeys")
		local function slotTap(x, y, expected)
			p._activated = {}
			zone.on_press(true, x, y)
			zone.on_press(false, x, y)
			m:receiveMouse("left", x, y, true)
			assert(p._activated[1] == expected and not p._activated[2])
		end
		local size = hk.slot_s
		for i = 0, hk.cols * hk.rows - 1 do
			local x, y = hk.x + i % hk.cols * size, hk.y + math.floor(i / hk.cols) * size
			slotTap(x, y, nil)
			slotTap(x + size - 1, y + 5, nil)
			slotTap(x + 4, y + 4, i + 1)
			slotTap(x + size - 5, y + size - 5, i + 1)
		end
		config.settings.mobile_show_minimap = nil
	end

	-- Narrow fallback still needs the full two rows, including the last column.
	for _, preset in ipairs({"compact", "dense"}) do
		for _, width in ipairs({290, 296, 303, 310, 317, 320}) do
			resetGame(width, 240)
			config.settings.mobile_hud_layout = "floating"
			config.settings.mobile_hotbar_layout = preset
			game.player = makeTestPlayer(7)
			local ui = Mobile.new()
			ui:activate()
			local hk, hd = ui.layout.hotkeys, ui.hotkeys_display_icons
			hd:display()
			check(hd.frames.w == hk.slot_s and hd.frames.h == hk.slot_s
				and hd.max_cols == hk.cols and hd.max_rows == hk.rows and #hd.items == hk.cols * hk.rows,
				preset .. " fallback icon stride matches touch grid at " .. width)
			local seen = {}
			for step = 1, 14 do
				hd:display()
				for _, item in ipairs(hd.items) do
					local x = hk.x + item.x + math.floor(hk.slot_s / 2)
					local y = hk.y + item.y + math.floor(hk.slot_s / 2)
					assert(Mobile.resolveHotkeySlotAt(x, y, hk, game.player.hotkey_page,
						ui:_getCurrentHotbarOffset(), {deadzone=true, max_slot=84}) == item.i)
					seen[item.i] = true
				end
				ui:nextHotkeyPage(game.player)
			end
			for slot = 1, 84 do assert(seen[slot], preset .. " missing fallback slot " .. slot) end
		end
	end

	-- Test per_view = 12, 16, 18, 20, 24, 30, 36 x pages = 7, 8, 10
	local configs = {
		{ mode = "floating", w = 1280, h = 800, preset = "standard", expect_pv = 12 },
		{ mode = "floating", w = 1280, h = 800, preset = "large",    expect_pv = 16 },
		{ mode = "floating", w = 1280, h = 800, preset = "xlarge",   expect_pv = 18 },
		{ mode = "sidebar",  w = 1280, h = 720, preset = "xlarge",   expect_pv = 20 },
		{ mode = "floating", w = 1280, h = 800, preset = "max",      expect_pv = 24 },
	}
	for _, mode in ipairs({"floating", "sidebar"}) do
		for _, hand in ipairs({"left", "right"}) do
			for preset, count in pairs({compact=30, dense=36}) do
				configs[#configs+1] = {mode=mode, w=1280, h=720, preset=preset, hand=hand, expect_pv=count}
			end
		end
	end
	for _, cfg in ipairs(configs) do
		for _, pages in ipairs({ 7, 8, 10 }) do
			resetGame(cfg.w, cfg.h)
			config.settings.mobile_hud_handedness = cfg.hand
			config.settings.mobile_hud_layout = cfg.mode
			config.settings.mobile_hotbar_layout = cfg.preset
			config.settings.mobile_hotkey_pages = pages
			local p = makeTestPlayer(pages)
			game.player = p

			local ui = Mobile.new()
			ui:activate()
			local hk = ui.layout.hotkeys
			local pv = hk.cols * hk.rows
			local total_slots = 12 * pages
			local total_views = (pv > 12) and math.ceil(total_slots / pv) or pages
			local tag = string.format("%s(%d)/p%d", cfg.preset, pv, pages)
			check(pv == cfg.expect_pv, "Parity (" .. tag .. "): per_view matches expected " .. cfg.expect_pv)
			check(ui:getHotkeyPageLabel(p) == ("1/" .. total_views),
				"Parity (" .. tag .. "): initial label is 1/" .. total_views .. " (got " .. ui:getHotkeyPageLabel(p) .. ")")

			local mouse, hd = game.mouse, ui.hotkeys_display_icons
			if cfg.hand then
				game.uiset = ui
				mouse:setCurrent()
				mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
				ui:displayHotkeys(1, hk.x, hk.y)
				ui:syncMobileZones(mouse, true)
			end

			-- Walk every view via nextHotkeyPage and verify HotkeysIconsDisplay:display() + onMouse() + resolveHotkeySlotAt parity
			for v = 1, total_views do
				check(ui:getHotkeyPageLabel(p) == (v .. "/" .. total_views),
					"Parity (" .. tag .. " v" .. v .. "): label matches")
				local start_slot = (pv > 12) and ((v - 1) * pv + 1) or ((v - 1) * 12 + 1)
				local end_slot = math.min(total_slots, start_slot + pv - 1)
				local expect_count = end_slot - start_slot + 1

				p.changed = true
				local ok_d, err_d = pcall(ui.hotkeys_display_icons.display, ui.hotkeys_display_icons)
				check(ok_d, "Parity (" .. tag .. " v" .. v .. "): HotkeysIconsDisplay:display() clean (" .. tostring(err_d) .. ")")
				check(#ui.hotkeys_display_icons.items == expect_count,
					string.format("Parity (%s v%d): item count %d == %d (no phantom trailing slots)",
						tag, v, #ui.hotkeys_display_icons.items, expect_count))
				check(ui.hotkeys_display_icons.items[1].i == start_slot
					and ui.hotkeys_display_icons.items[expect_count].i == end_slot,
					string.format("Parity (%s v%d): flat slot span [%d..%d] matches [%d..%d]",
						tag, v, ui.hotkeys_display_icons.items[1].i, ui.hotkeys_display_icons.items[expect_count].i,
						start_slot, end_slot))

				if cfg.hand then
					for i = 0, pv - 1 do
						local id, item = start_slot + i, hd.items[i + 1]
						local x, y = (i % hk.cols) * hk.slot_s, math.floor(i / hk.cols) * hk.slot_s
						local gx, gy = hk.x + x + math.floor(hk.slot_s / 2), hk.y + y + math.floor(hk.slot_s / 2)
						local before, t = #p._activated, id * 500
						mouse:receiveTouch(1, gx, gy, 0, 0, 1, false, false, 1, t)
						mouse:receiveTouch(1, gx, gy, 0, 0, 0, true, false, 1, t + 40)
						local drag = hd.dragclics[id]
						if id <= total_slots then
							assert(item.i == id and item.x == x and item.y == y and drag[1] == x and drag[2] == y)
							assert(#p._activated == before + 1 and p._activated[before+1] == id, tag .. " touch " .. id)
						else
							assert(not item and not drag and #p._activated == before, tag .. " hole " .. id)
						end
					end
				end

				-- Verify click on first and last valid slot matches resolveHotkeySlotAt and activates identical slot
				local off = ui:_getCurrentHotbarOffset()
				local first_gx = hk.x + math.floor(hk.slot_s * 0.5)
				local first_gy = hk.y + math.floor(hk.slot_s * 0.5)
				local res_first = Mobile.resolveHotkeySlotAt(first_gx, first_gy, hk, p.hotkey_page, off, { deadzone = true, max_slot = total_slots })
				check(res_first == start_slot, "Parity (" .. tag .. " v" .. v .. "): resolveHotkeySlotAt first cell == " .. start_slot)
				p._activated = {}
				local prev_act = #p._activated
				ui.hotkeys_display_icons:onMouse("left", first_gx, first_gy, true)
				check(#p._activated == prev_act + 1 and p._activated[#p._activated] == start_slot,
					"Parity (" .. tag .. " v" .. v .. "): onMouse activates exact first slot " .. start_slot)

				local last_idx = expect_count - 1
				local lc = last_idx % hk.cols
				local lr = math.floor(last_idx / hk.cols)
				local last_gx = hk.x + lc * hk.slot_s + math.floor(hk.slot_s * 0.5)
				local last_gy = hk.y + lr * hk.slot_s + math.floor(hk.slot_s * 0.5)
				local res_last = Mobile.resolveHotkeySlotAt(last_gx, last_gy, hk, p.hotkey_page, off, { deadzone = true, max_slot = total_slots })
				check(res_last == end_slot, "Parity (" .. tag .. " v" .. v .. "): resolveHotkeySlotAt last valid cell == " .. end_slot)
				ui.hotkeys_display_icons:onMouse("left", last_gx, last_gy, true)
				check(p._activated[#p._activated] == end_slot,
					"Parity (" .. tag .. " v" .. v .. "): onMouse activates exact last slot " .. end_slot)

				-- If partial trailing view, verify phantom cell returns nil and activates nothing
				if expect_count < pv then
					local pc = expect_count % hk.cols
					local pr = math.floor(expect_count / hk.cols)
					local ph_gx = hk.x + pc * hk.slot_s + math.floor(hk.slot_s * 0.5)
					local ph_gy = hk.y + pr * hk.slot_s + math.floor(hk.slot_s * 0.5)
					local res_ph = Mobile.resolveHotkeySlotAt(ph_gx, ph_gy, hk, p.hotkey_page, off, { deadzone = true, max_slot = total_slots })
					check(res_ph == nil, "Parity (" .. tag .. " v" .. v .. "): trailing phantom cell resolves nil")
					local before_ph = #p._activated
					ui.hotkeys_display_icons:onMouse("left", ph_gx, ph_gy, true)
					check(#p._activated == before_ph, "Parity (" .. tag .. " v" .. v .. "): trailing phantom cell does not activate")
				end

				if cfg.hand and v == total_views then
					local src, dst = p.hotkey[start_slot], p.hotkey[end_slot]
					Mouse.dragged = {payload={kind="talent", id=src[2], source_hotkey_slot=start_slot}}
					hd:onMouse("drag-end", last_gx, last_gy, true)
					check(Mouse.dragged.used and p.hotkey[end_slot][2] == src[2] and p.hotkey[start_slot] == dst,
						tag .. " drag swaps absolute slots on last view")
					Mouse.dragged = nil
				end
				ui:nextHotkeyPage(p)
			end
			-- Wrapped back to view 1; prev wraps to total_views
			check(ui:getHotkeyPageLabel(p) == ("1/" .. total_views), "Parity (" .. tag .. "): next wraps to 1/" .. total_views)
			ui:prevHotkeyPage(p)
			check(ui:getHotkeyPageLabel(p) == (total_views .. "/" .. total_views),
				"Parity (" .. tag .. "): prev wraps 1 -> " .. total_views)

			-- Page picker opens zero-scroll grid with exact total_views buttons and jumps to view 2 & last view
			local pdlg = ui:openHotkeyPagePicker(p)
			check(pdlg ~= nil and pdlg._mobile_hotkey_page_picker == true
				and pdlg._page_buttons and #pdlg._page_buttons == total_views,
				"Parity (" .. tag .. "): openHotkeyPagePicker shows all " .. total_views .. " views in zero-scroll grid")
			pdlg._page_buttons[2].fct()
			check(ui:getHotkeyPageLabel(p) == ("2/" .. total_views),
				"Parity (" .. tag .. "): page picker jumps directly to view 2")
			if cfg.hand then
				ui:openHotkeyPagePicker(p)._page_buttons[total_views].fct()
				hd:display()
				assert(hd.items[#hd.items].i == total_slots and ui:getHotkeyPageLabel(p) == total_views .. "/" .. total_views)
			end
		end
	end

	config.settings.mobile_hud_handedness = nil

	-- Verify real PlayerHotkeys:bindAllHotkeys & hotkeyAutoTalents with nb_hotkey_pages = 10
	local ph_actor = setmetatable({
		nb_hotkey_pages = 10,
		hotkey_page = 1,
		hotkey = {},
		talents = { T_AUTO_100 = 1 },
		getTalentFromId = function(_, tid) return { id = tid, name = "Auto100", mode = "activated" } end,
	}, { __index = PlayerHotkeys })
	for i = 1, 99 do ph_actor.hotkey[i] = { "talent", "T_FILL_" .. i } end
	local bound_keys = {}
	local ok_bind, err_bind = pcall(ph_actor.bindAllHotkeys, ph_actor, { addBind = function(_, k) bound_keys[k] = true end }, function() end)
	check(ok_bind, "PlayerHotkeys:bindAllHotkeys succeeds with nb_hotkey_pages = 10 (" .. tostring(err_bind) .. ")")
	ph_actor:hotkeyAutoTalents()
	check(ph_actor.hotkey[100] and ph_actor.hotkey[100][2] == "T_AUTO_100",
		"PlayerHotkeys:hotkeyAutoTalents assigns into slot 100 when nb_hotkey_pages = 10")

	-- Long-press bind & unbind on slot 119 (page 10)
	resetGame(1280, 800)
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_hotbar_layout = "max"
	config.settings.mobile_hotkey_pages = 10
	local p10 = {
		changed = false,
		hotkey_page = 1,
		nb_hotkey_pages = 10,
		hotkey = {},
		talents = { T_FLAME = 1 },
		knowTalent = function(self, tid) return (self.talents[tid] or 0) > 0 end,
		getTalentFromId = function(_, tid)
			if tid == "T_FLAME" then return { id = "T_FLAME", name = "Flame", mode = "activated", display_entity = dummy_icon } end
		end,
	}
	game.player = p10
	local ui10 = Mobile.new()
	ui10:activate()
	ui10:prevHotkeyPage(p10) -- jumps to view 5 (slots 97..120)
	local hk10 = ui10.layout.hotkeys
	-- Slot 119 is idx = 22 -> row 2, col 6 (0-based)
	local gx119 = hk10.x + 6 * hk10.slot_s + math.floor(hk10.slot_s * 0.5)
	local gy119 = hk10.y + 2 * hk10.slot_s + math.floor(hk10.slot_s * 0.5)
	local orig_dlg_init = Dialog.init
	captureListPopup()
	Dialog.init = nil -- force listPopup path for direct assertion
	local lp_ok = ui10:onHotkeysLongPress(gx119, gy119)
	check(lp_ok == true and last_list_popup ~= nil, "Page 10: long-press on slot 119 opens slot bind menu")
	last_list_popup.fct(last_list_popup.items[1]) -- bind T_FLAME
	check(p10.hotkey[119] and p10.hotkey[119][2] == "T_FLAME", "Page 10: binding T_FLAME into slot 119 succeeds")
	ui10:onHotkeysLongPress(gx119, gy119)
	last_list_popup.fct(last_list_popup.items[1]) -- unbind
	check(p10.hotkey[119] == nil, "Page 10: unbinding slot 119 succeeds")
	for _, preset in ipairs({"compact", "dense"}) do
		config.settings.mobile_hotbar_layout = preset
		ui10:applyMobileLayout(true)
		ui10:_setHotbarView(p10, ui10:_getHotbarViewInfo(p10).total_views)
		local hk = ui10.layout.hotkeys
		local idx = 118 % (hk.cols * hk.rows)
		local x = hk.x + (idx % hk.cols + 0.5) * hk.slot_s
		local y = hk.y + (math.floor(idx / hk.cols) + 0.5) * hk.slot_s
		for _, bind in ipairs({true, false}) do
			last_list_popup = nil
			assert(ui10:onHotkeysLongPress(x, y) and last_list_popup)
			last_list_popup.fct(last_list_popup.items[1])
			check(bind and p10.hotkey[119] and p10.hotkey[119][2] == "T_FLAME" or not bind and not p10.hotkey[119],
				preset .. " long press toggles slot 119")
		end
	end
	Dialog.init = orig_dlg_init
	restoreListPopup()
end

-- =========================================================================
-- SECTION 3: Non-Destructive Shrinking (10 -> 7) & Desktop Isolation
-- =========================================================================
do
	resetGame(1280, 800)
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_hotbar_layout = "standard"
	config.settings.mobile_hotkey_pages = 10
	local p = {
		hotkey_page = 10,
		nb_hotkey_pages = 10,
		hotkey = { [1] = { "talent", "T_A" }, [95] = { "talent", "T_HIGH_95" }, [120] = { "talent", "T_HIGH_120" } },
		changed = false,
	}
	game.player = p
	local ui = Mobile.new()
	ui:activate()
	check(p.nb_hotkey_pages == 10 and p.hotkey_page == 10, "Shrink test: starts at 10 pages, page 10")

	-- Shrink back to 7 pages: clamps active page to 7 WITHOUT deleting hotkey[95] or hotkey[120]!
	config.settings.mobile_hotkey_pages = 7
	Mobile.applyMobileHotkeyPages(p, ui)
	check(p.nb_hotkey_pages == 7 and p.hotkey_page == 7, "Shrink 10 -> 7: clamps nb_hotkey_pages and hotkey_page to 7")
	check(p.hotkey[95] and p.hotkey[95][2] == "T_HIGH_95" and p.hotkey[120] and p.hotkey[120][2] == "T_HIGH_120",
		"Shrink 10 -> 7: non-destructive — preserves bindings in slots 85..120")

	-- Re-expanding to 10 restores access immediately
	config.settings.mobile_hotkey_pages = 10
	Mobile.applyMobileHotkeyPages(p, ui)
	check(p.nb_hotkey_pages == 10 and p.hotkey[120][2] == "T_HIGH_120", "Re-expand 7 -> 10: high bindings intact")

	-- Desktop isolation (isMobileUI() == false)
	mock_mobile = false
	local p_pc = { hotkey_page = 1, nb_hotkey_pages = 7, hotkey = {}, changed = false }
	local ok_pc = Mobile.applyMobileHotkeyPages(p_pc, ui)
	check(ok_pc == false and p_pc.nb_hotkey_pages == 7,
		"Desktop isolation: applyMobileHotkeyPages is a no-op and keeps nb_hotkey_pages == 7")

	-- Desktop HotkeysIconsDisplay strictly caps at 7 pages even if mobile_hotkey_pages == 10
	local pc_hkd = HotkeysIconsDisplay.new({
		changed = true,
		hotkey_page = 7,
		nb_hotkey_pages = 10,
		hotkey = {},
		getTalentFromId = function() return nil end,
	}, 0, 0, 600, 120, { 0, 0, 0 }, "/data/font/DroidSansMono.ttf", 10, 40, 40)
	pc_hkd:display()
	check(#pc_hkd.items == 12 and pc_hkd.items[12].i == 84,
		"Desktop isolation: HotkeysIconsDisplay caps strictly at 7 pages (slot 84) on desktop")
	mock_mobile = true
end

-- =========================================================================
-- SECTION 4: GameMenu Quick Entry (KEY_RANK), openHotbarConfigPicker & Stale Guards
-- =========================================================================
do
	resetGame(800, 480)
	config.settings.locale = "en_US"
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_hotbar_layout = "standard"
	config.settings.mobile_hotkey_pages = 7
	local p = { hotkey_page = 1, nb_hotkey_pages = 7, hotkey = {}, changed = false }
	game.player = p
	local ui = Mobile.new()
	game.uiset = ui
	ui:activate()

	-- Menu item present and ranked directly after mobile_map_zoom in real GameMenu.new
	local mitems = ui:getMainMenuItems()
	local has_cfg = false
	for _, it in ipairs(mitems) do
		if it.key == "mobile_hotbar_config" then has_cfg = true end
	end
	check(has_cfg, "Menu includes mobile_hotbar_config quick entry")

	local menu_actions = { "resume", "save", "video" }
	for _, it in ipairs(mitems) do menu_actions[#menu_actions + 1] = it end
	local gm = GameMenu.new(menu_actions)
	local pos = {}
	for i, it in ipairs(gm.list) do
		if it._key then pos[it._key] = i end
	end
	check(pos.mobile_dpad and pos.mobile_minimap and pos.mobile_map_zoom and pos.mobile_hotbar_config and pos.video
		and pos.mobile_dpad < pos.mobile_minimap
		and pos.mobile_minimap < pos.mobile_map_zoom
		and pos.mobile_map_zoom < pos.mobile_hotbar_config
		and pos.mobile_hotbar_config < pos.video,
		"GameMenu KEY_RANK orders dpad < minimap < map_zoom < hotbar_config < video")

	-- openHotbarConfigPicker: English uses ASCII '*' (zero U+2605 star!) and applies grid + pages cleanly
	captureListPopup()
	ui:openHotbarConfigPicker()
	check(last_list_popup ~= nil and #last_list_popup.items == 9,
		"openHotbarConfigPicker lists 6 grid presets + 3 page counts")
	for _, it in ipairs(last_list_popup.items) do
		check(it.name:find("★", 1, true) == nil,
			"openHotbarConfigPicker (en_US) uses ASCII '*' with zero U+2605 star: " .. tostring(it.name))
	end
	check(last_list_popup.items[1].name:find("*", 1, true) ~= nil and last_list_popup.items[7].name:find("*", 1, true) ~= nil,
		"openHotbarConfigPicker marks active Standard grid & 7 pages with ASCII '*'")

	for i, key in ipairs({"standard", "large", "xlarge", "max", "compact", "dense"}) do
		local item = last_list_popup.items[i]
		check(item.hotbar_layout == key and Mobile.normalizeHotbarLayout(key) == key, "Grid choice " .. key)
	end
	for i, pages in ipairs({7, 8, 10}) do
		check(last_list_popup.items[i+6].hotkey_pages == pages, "Logical pages " .. pages)
	end
	check(Mobile.normalizeHotbarLayout(nil) == "standard" and Mobile.normalizeHotbarLayout("unknown") == "standard",
		"Missing and unknown grid settings retain the default")

	ui:_setHotbarView(p, 6)
	for i, key in ipairs({"compact", "dense"}) do
		local count = i == 1 and 30 or 36
		local en = last_list_popup
		assert(en.items[i+4].name:find(tostring(count)) and not en.items[4].name:find("Max"))
		config.settings.locale = "zh_hans"
		ui:openHotbarConfigPicker()
		local it = last_list_popup.items[i+4]
		assert(it.name ~= en.items[i+4].name and it.name:find(tostring(count)) and en.desc ~= last_list_popup.desc)
		local anchor = (p.hotkey_page - 1) * 12 + ui:_getCurrentHotbarOffset()
		saved_settings = {}
		last_list_popup.fct(it)
		local first = (p.hotkey_page - 1) * 12 + ui:_getCurrentHotbarOffset()
		check(ui.layout.hotkeys.preset == key and saved_settings.mobile_settings:find('mobile_hotbar_layout = "' .. key .. '"', 1, true)
			and first <= anchor and anchor < first + ui:_getHotbarViewInfo(p).per_view, key .. " persists and retains anchor")
		config.settings.locale = "en_US"
		ui:openHotbarConfigPicker()
		assert(last_list_popup.items[i+4].name:find("*", 1, true))
	end

	-- Select Large (16) -> persists and updates layout immediately
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[2])
	check(config.settings.mobile_hotbar_layout == "large", "openHotbarConfigPicker sets mobile_hotbar_layout = 'large'")
	check(ui.layout.hotkeys.cols == 8 and ui.layout.hotkeys.rows == 2,
		"openHotbarConfigPicker immediately updates floating hotkeys to 2x8")
	check(type(saved_settings["mobile_settings"]) == "string"
		and saved_settings["mobile_settings"]:find('mobile_hotbar_layout = "large"', 1, true) ~= nil,
		"openHotbarConfigPicker persists mobile_hotbar_layout")

	-- Select Pages: 10 (120) -> updates player.nb_hotkey_pages & persists
	ui:openHotbarConfigPicker()
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[9])
	check(config.settings.mobile_hotkey_pages == 10 and p.nb_hotkey_pages == 10,
		"openHotbarConfigPicker sets mobile_hotkey_pages = 10 and applies to player")
	check(type(saved_settings["mobile_settings"]) == "string"
		and saved_settings["mobile_settings"]:find("mobile_hotkey_pages = 10", 1, true) ~= nil,
		"openHotbarConfigPicker persists mobile_hotkey_pages")

	-- Stale player / dead player / replaced uiset / desktop guards abort mutations cleanly
	ui:openHotbarConfigPicker()
	game.player = { hotkey_page = 1, nb_hotkey_pages = 7 }
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[1])
	check(config.settings.mobile_hotbar_layout == "large" and saved_settings["mobile_settings"] == nil,
		"openHotbarConfigPicker stale player guard aborts mutation & persistence")

	game.player = p
	ui:openHotbarConfigPicker()
	p.dead = true
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[1])
	check(config.settings.mobile_hotbar_layout == "large" and saved_settings["mobile_settings"] == nil,
		"openHotbarConfigPicker dead player guard aborts mutation & persistence")
	p.dead = false

	ui:openHotbarConfigPicker()
	game.uiset = {}
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[1])
	check(config.settings.mobile_hotbar_layout == "large" and saved_settings["mobile_settings"] == nil,
		"openHotbarConfigPicker replaced uiset guard aborts mutation & persistence")
	game.uiset = ui

	ui:openHotbarConfigPicker()
	mock_mobile = false
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[1])
	check(config.settings.mobile_hotbar_layout == "large" and saved_settings["mobile_settings"] == nil,
		"openHotbarConfigPicker desktop guard aborts mutation & persistence")
	mock_mobile = true

	-- R1-N1: Setting game.uiset = nil after opening rejects callback without mutating config/player/saves
	game.player = p
	game.uiset = ui
	local pages_before = p.nb_hotkey_pages
	ui:openHotbarConfigPicker()
	game.uiset = nil
	saved_settings = {}
	last_list_popup.fct(last_list_popup.items[1]) -- grid standard
	last_list_popup.fct(last_list_popup.items[7]) -- pages 7
	check(config.settings.mobile_hotbar_layout == "large"
		and config.settings.mobile_hotkey_pages == 10
		and p.nb_hotkey_pages == pages_before
		and saved_settings["mobile_settings"] == nil,
		"R1-N1: openHotbarConfigPicker rejects callback when game.uiset becomes nil")
	game.uiset = ui
	restoreListPopup()
end

-- =========================================================================
-- 10. Batch 78r (R1-M1): Desktop restore safety for mobile pages 8..10
-- =========================================================================
do
	local dummy_icon = { toScreen = function() end }
	local talents = {}
	local hotkey = {}
	for s = 1, 12 do
		local tid = "T_D_" .. s
		talents[tid] = { id = tid, name = "D" .. s, mode = "activated", display_entity = dummy_icon }
		hotkey[s] = { "talent", tid }
	end
	talents["T_M_100"] = { id = "T_M_100", name = "Mobile100", mode = "activated", display_entity = dummy_icon }
	hotkey[100] = { "talent", "T_M_100" }

	local p = setmetatable({
		changed = true,
		hotkey_page = 9,
		nb_hotkey_pages = 10,
		hotkey = hotkey,
		talents = {},
		talents_cd = {},
		sustain_talents = {},
		getTalentFromId = function(_, tid) return talents[tid] end,
		isTalentCoolingDown = function() return nil end,
		isTalentActive = function() return false end,
		preUseTalent = function() return true end,
	}, { __index = PlayerHotkeys })

	resetGame(1280, 720)
	game.player = p
	game.uiset = nil
	mock_mobile = false

	local hd = HotkeysIconsDisplay.new(p, 0, 0, 480, 40, nil, "mono", 12, 32, 32)
	hd.orient = "down"
	local ok_d, err_d = pcall(hd.display, hd)
	check(ok_d, "R1-M1: Desktop display() of mobile page-9 save succeeds (" .. tostring(err_d) .. ")")
	check(#hd.items == 12, "R1-M1: Desktop display() renders 12 icons instead of blank bar (got " .. tostring(#hd.items) .. ")")
	check(hd.items[1] and hd.items[1].i == 1 and hd.items[12] and hd.items[12].i == 12,
		"R1-M1: Desktop display() falls back cleanly to valid page 1 slots 1..12")

	-- Desktop PlayerHotkeys paging strictly stays within 1..7 and preserves hotkey[100]
	p:nextHotkeyPage()
	check(p.hotkey_page == 2, "R1-M1: Desktop nextHotkeyPage from mobile page 9 moves to valid page 2 (got " .. tostring(p.hotkey_page) .. ")")
	p.hotkey_page = 10
	p:prevHotkeyPage()
	check(p.hotkey_page == 7, "R1-M1: Desktop prevHotkeyPage from mobile page 10 wraps to valid page 7 (got " .. tostring(p.hotkey_page) .. ")")
	for step = 1, 10 do
		p:nextHotkeyPage()
		check(p.hotkey_page >= 1 and p.hotkey_page <= 7,
			"R1-M1: Desktop nextHotkeyPage step " .. step .. " stays in 1..7 (got " .. tostring(p.hotkey_page) .. ")")
	end
	p:setHotkeyPage(9)
	check(p.hotkey_page == 7, "R1-M1: Desktop setHotkeyPage(9) clamps to 7 (got " .. tostring(p.hotkey_page) .. ")")
	p:setHotkeyPage(0)
	check(p.hotkey_page == 1, "R1-M1: Desktop setHotkeyPage(0) clamps to 1 (got " .. tostring(p.hotkey_page) .. ")")
	check(p.hotkey[100] and p.hotkey[100][2] == "T_M_100",
		"R1-M1: Desktop restore & paging preserves mobile binding at hotkey[100]")
	mock_mobile = true
end

-- =========================================================================
-- 11. Batch 78r (R1-M2): Stale clics never cast wrong slot before redraw
-- =========================================================================
do
	resetGame(1280, 800)
	mock_mobile = true
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_hotbar_layout = "large" -- 2x8 = 16 slots/view
	config.settings.mobile_hotkey_pages = 7       -- 84 slots -> 6 views (view 6 = 81..84)
	local dummy_icon = { toScreen = function() end }
	local talents, hotkey, activated = {}, {}, {}
	for s = 1, 84 do
		local tid = "T_STALE_" .. s
		talents[tid] = { id = tid, name = "S" .. s, mode = "activated", display_entity = dummy_icon }
		hotkey[s] = { "talent", tid }
	end
	local p = setmetatable({
		changed = true,
		hotkey_page = 1,
		nb_hotkey_pages = 7,
		hotkey = hotkey,
		talents = {},
		talents_cd = {},
		sustain_talents = {},
		getTalentFromId = function(_, tid) return talents[tid] end,
		isTalentCoolingDown = function() return nil end,
		isTalentActive = function() return false end,
		preUseTalent = function() return true end,
		activateHotkey = function(_, slot) activated[#activated + 1] = slot end,
	}, { __index = PlayerHotkeys })
	game.player = p

	local ui = Mobile.new()
	game.uiset = ui
	ui:activate()
	-- Register hotkeys zone via displayHotkeys (wraps zone handler)
	local hk = ui.layout.hotkeys
	game.mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
	ui:displayHotkeys(1, hk.x, hk.y)
	local hz = game.mouse:getZone("hotkeys")
	check(hz ~= nil and hz._mobile_guarded, "R1-M2: hotkeys zone guarded")

	-- Render view 1 so clics is populated with slots 1..16
	p.changed = true
	ui.hotkeys_display_icons:display()
	check(ui.hotkeys_display_icons.clics[1] ~= nil, "R1-M2: view 1 display populated clics[1]")

	-- Page to view 2 (slots 17..32) WITHOUT calling display()
	ui:nextHotkeyPage(p)
	check(next(ui.hotkeys_display_icons.clics) == nil,
		"R1-M2: nextHotkeyPage immediately invalidates stale HotkeysIconsDisplay.clics")

	local gx1 = hk.x + math.floor(hk.slot_s * 0.5)
	local gy1 = hk.y + math.floor(hk.slot_s * 0.5)
	hz.fct("left", gx1, gy1, 0, 0, gx1 - hk.x, gy1 - hk.y, "button")
	check(#activated == 1 and activated[1] == 17,
		"R1-M2: Tapping slot 1 on view 2 BEFORE redraw casts slot 17 (got " .. tostring(activated[1]) .. ")")

	-- Jump to partial view 6 (slots 81..84) WITHOUT redraw; phantom cell 5 (slot 85) must be rejected
	ui:prevHotkeyPage(p) -- back to view 1
	ui:prevHotkeyPage(p) -- wraps to view 6 (81..84)
	check(ui:getHotkeyPageLabel(p) == "6/6", "R1-M2: wrapped to partial view 6/6")
	local ph_gx = hk.x + 4 * hk.slot_s + math.floor(hk.slot_s * 0.5)
	local ph_gy = hk.y + math.floor(hk.slot_s * 0.5)
	activated = {}
	hz.fct("left", ph_gx, ph_gy, 0, 0, ph_gx - hk.x, ph_gy - hk.y, "button")
	ui.hotkeys_display_icons:onMouse("left", ph_gx, ph_gy, true)
	check(#activated == 0,
		"R1-M2: Phantom slot beyond 84 rejected before redraw via both Mobile touch and direct onMouse")
end

-- =========================================================================
-- 12. Batch 78r (R1-M3): Native PlayerHotkeys & scroll-wheel view parity
-- =========================================================================
do
	resetGame(1280, 800)
	mock_mobile = true
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_hotbar_layout = "large" -- 16 slots/view
	config.settings.mobile_hotkey_pages = 7       -- 84 slots -> 6 views
	local p = setmetatable({
		changed = true,
		hotkey_page = 1,
		nb_hotkey_pages = 7,
		hotkey = {},
		talents = {},
	}, { __index = PlayerHotkeys })
	game.player = p

	local ui = Mobile.new()
	game.uiset = ui
	ui:activate()

	-- Native PlayerHotkeys:nextHotkeyPage delegates cleanly to 16-slot view math
	p:nextHotkeyPage()
	check(p.hotkey_page == 2 and ui.hotkeys_display_icons.mobile_slot_offset == 4
		and ui:getHotkeyPageLabel(p) == "2/6",
		"R1-M3: Native player:nextHotkeyPage steps 1..16 -> 17..32 (page=2, off=4, label=2/6)")
	for _ = 1, 4 do p:nextHotkeyPage() end
	check(p.hotkey_page == 7 and ui.hotkeys_display_icons.mobile_slot_offset == 8
		and ui:getHotkeyPageLabel(p) == "6/6",
		"R1-M3: Native player:nextHotkeyPage reaches view 6/6 (81..84)")
	p:nextHotkeyPage()
	check(p.hotkey_page == 1 and ui.hotkeys_display_icons.mobile_slot_offset == 0
		and ui:getHotkeyPageLabel(p) == "1/6",
		"R1-M3: Native player:nextHotkeyPage wraps 81..84 -> 1..16 with offset=0")
	p:prevHotkeyPage()
	check(p.hotkey_page == 7 and ui.hotkeys_display_icons.mobile_slot_offset == 8
		and ui:getHotkeyPageLabel(p) == "6/6",
		"R1-M3: Native player:prevHotkeyPage wraps 1..16 -> 81..84")

	-- HotkeysIconsDisplay scroll wheel delegates to Mobile view math
	ui.hotkeys_display_icons:onMouse("wheeldown", 0, 0, true)
	check(p.hotkey_page == 1 and ui.hotkeys_display_icons.mobile_slot_offset == 0
		and ui:getHotkeyPageLabel(p) == "1/6",
		"R1-M3: HotkeysIconsDisplay wheeldown wraps view 6 -> view 1 (offset=0)")
	ui.hotkeys_display_icons:onMouse("wheelup", 0, 0, true)
	check(p.hotkey_page == 7 and ui.hotkeys_display_icons.mobile_slot_offset == 8
		and ui:getHotkeyPageLabel(p) == "6/6",
		"R1-M3: HotkeysIconsDisplay wheelup wraps view 1 -> view 6")

	-- Standard 12-slot and narrow 2x5 modes have zero recursion through real PlayerHotkeys
	config.settings.mobile_hotbar_layout = "standard"
	ui:applyMobileLayout(false, true)
	p.hotkey_page = 1
	ui.hk_subpage = 0
	p:nextHotkeyPage()
	check(p.hotkey_page == 2, "R1-M3: Standard 12-slot native nextHotkeyPage advances 1 -> 2 with zero recursion")
	p:prevHotkeyPage()
	check(p.hotkey_page == 1, "R1-M3: Standard 12-slot native prevHotkeyPage steps 2 -> 1 with zero recursion")

	-- Desktop keeps vanilla 12-slot paging
	mock_mobile = false
	p.hotkey_page = 1
	p:nextHotkeyPage()
	check(p.hotkey_page == 2, "R1-M3: Desktop native nextHotkeyPage steps 12-slot page 1 -> 2")
	ui.hotkeys_display_icons:onMouse("wheeldown", 0, 0, true)
	check(p.hotkey_page == 3, "R1-M3: Desktop wheeldown steps 12-slot page 2 -> 3")
	mock_mobile = true
end

-- =========================================================================
-- 13. Batch 78r (R1-M4 + R2-N1 + R2-N2): Exhaustive real syncMobileZones()
--     active-touch-zone overlap audit across 6,048 matrix configurations
-- =========================================================================
do
	local function zoneOverlap(a, b)
		return a.x1 < b.x2 and b.x1 < a.x2 and a.y1 < b.y2 and b.y1 < a.y2
	end
	local sizes = {
		{ 320, 240 }, { 640, 360 }, { 720, 360 }, { 800, 400 },
		{ 960, 440 }, { 1280, 720 }, { 1280, 800 },
	}
	local dps = { 1.0, 1.5, 2.0 }
	local hss = { 0.85, 1.0, 1.12 }
	local modes = { "floating", "sidebar" }
	local presets = { "standard", "large", "xlarge", "max", "compact", "dense" }

	local zone_overlap_count = 0
	local rect_overlap_count = 0
	local portrait_overflow_count = 0
	local cases = 0
	for _, sz in ipairs(sizes) do
		for _, dpv in ipairs(dps) do
			for _, hs in ipairs(hss) do
				for _, mode in ipairs(modes) do
					for _, pre in ipairs(presets) do
						for _, nomm in ipairs({ true, false }) do
							for _, dvis in ipairs({ true, false }) do
								local safe = { x = 0, y = 0, w = sz[1], h = sz[2] }
								local L = Mobile.computeLayout(safe, {
									dp = function(v) return math.floor(v * dpv + 0.5) end,
									hud_scale = hs, hud_layout = mode, hotbar_layout = pre,
									no_minimap = nomm, dpad_visible = dvis,
								})
								if L.portrait and L.tl_rect and not rectInside(L.portrait, L.tl_rect) then
									portrait_overflow_count = portrait_overflow_count + 1
								end
								if not L.is_sidebar and L.targeting then
									local br = L.targeting.block_rect
									local ir = L.targeting.info_rect
									if (br and (rectsOverlap(br, L.tl_rect) or rectsOverlap(br, L.portrait)
											or rectsOverlap(br, L.tr_rect) or rectsOverlap(br, L.bl_rect)))
										or (ir and (rectsOverlap(ir, L.tl_rect) or rectsOverlap(ir, L.portrait)
											or rectsOverlap(ir, L.tr_rect) or rectsOverlap(ir, L.bl_rect)
											or (br and rectsOverlap(ir, br)))) then
										rect_overlap_count = rect_overlap_count + 1
									end
								end
								for _, tgt in ipairs({ false, true }) do
									cases = cases + 1
									local m = Mouse.new()
									_G.game = { w = sz[1], h = sz[2], mouse = m }
									local ui = setmetatable({
										layout = L, _mobile_zone_names = {}, _btn_pressed = {}, _btn_held = {},
										_active_pills = {}, isTargeting = function() return tgt end,
										_ensurePlaymapHooks = function() end,
									}, { __index = Mobile })
									ui:syncMobileZones(m, true)
									local zones = {}
									for _, z in ipairs(m.areas) do
										if z.name and not z.name:find("_rail_bg") then
											zones[#zones + 1] = z
										end
									end
									if L.hotkeys then
										zones[#zones + 1] = {
											name = "hotkeys",
											x1 = L.hotkeys.x, y1 = L.hotkeys.y,
											x2 = L.hotkeys.x + L.hotkeys.w, y2 = L.hotkeys.y + L.hotkeys.h,
										}
									end
									for i = 1, #zones do
										for j = i + 1, #zones do
											if zoneOverlap(zones[i], zones[j]) then
												zone_overlap_count = zone_overlap_count + 1
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end
	check(cases == 6048, "R1-M4: Audited all 6,048 full-matrix syncMobileZones configurations (got " .. cases .. ")")
	check(portrait_overflow_count == 0,
		"R1-M4: L.portrait enclosed inside L.tl_rect across all configurations (overflows=" .. portrait_overflow_count .. ")")
	check(rect_overlap_count == 0,
		"R1-M4/R2-N1/R2-N2: Floating targeting block_rect & info_rect disjoint from tl/portrait/tr/bl (overlaps=" .. rect_overlap_count .. ")")
	check(zone_overlap_count == 0,
		"R1-M4/R2-N1/R2-N2: Zero functional active touch-zone overlaps across all 6,048 normal+targeting configs (overlaps=" .. zone_overlap_count .. ")")
end

-- =========================================================================
-- 14. Batch 78r2 (R1-M1 + R1-N1): Real Mouse:receiveMouse wheel routing on
--     Mobile-wrapped hotkeys zone + Desktop allocation cap (<= 84)
-- =========================================================================
do
	-- R1-M1: Real Mouse:receiveMouse("wheeldown"/"wheelup") on Mobile-wrapped hotkeys zone
	resetGame(1280, 800)
	mock_mobile = true
	config.settings.mobile_hud_layout = "floating"
	config.settings.mobile_hotbar_layout = "large" -- 2x8 = 16 slots/view
	config.settings.mobile_hotkey_pages = 7       -- 84 slots -> 6 views
	local p = setmetatable({
		changed = true,
		hotkey_page = 1,
		nb_hotkey_pages = 7,
		hotkey = {},
		talents = {},
	}, { __index = PlayerHotkeys })
	game.player = p

	local ui = Mobile.new()
	game.uiset = ui
	ui:activate()
	local hk = ui.layout.hotkeys
	game.mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
	ui:displayHotkeys(1, hk.x, hk.y)
	local hz = game.mouse:getZone("hotkeys")
	check(hz ~= nil and hz._mobile_guarded, "R1-M1(r2): Mobile-wrapped hotkeys zone registered")

	local mx = hk.x + math.floor(hk.w * 0.5)
	local my = hk.y + math.floor(hk.h * 0.5)
	-- Press (isup=false) must not double-step; release (isup=true) steps once
	game.mouse:receiveMouse("wheeldown", mx, my, false)
	check(ui:getHotkeyPageLabel(p) == "1/6", "R1-M1(r2): wheeldown press does not step early")
	game.mouse:receiveMouse("wheeldown", mx, my, true)
	check(ui:getHotkeyPageLabel(p) == "2/6" and p.hotkey_page == 2 and ui.hotkeys_display_icons.mobile_slot_offset == 4,
		"R1-M1(r2): Mouse:receiveMouse wheeldown steps 1/6 -> 2/6 (page=2, off=4)")

	-- Step to tail view 6/6 and wrap cleanly 6/6 -> 1/6 and 1/6 -> 6/6
	for _ = 1, 4 do game.mouse:receiveMouse("wheeldown", mx, my, true) end
	check(ui:getHotkeyPageLabel(p) == "6/6" and p.hotkey_page == 7 and ui.hotkeys_display_icons.mobile_slot_offset == 8,
		"R1-M1(r2): Mouse:receiveMouse wheeldown reaches tail view 6/6")
	game.mouse:receiveMouse("wheeldown", mx, my, true)
	check(ui:getHotkeyPageLabel(p) == "1/6" and p.hotkey_page == 1 and ui.hotkeys_display_icons.mobile_slot_offset == 0,
		"R1-M1(r2): Mouse:receiveMouse wheeldown wraps 6/6 -> 1/6 with offset=0")
	game.mouse:receiveMouse("wheelup", mx, my, false)
	check(ui:getHotkeyPageLabel(p) == "1/6", "R1-M1(r2): wheelup press does not step early")
	game.mouse:receiveMouse("wheelup", mx, my, true)
	check(ui:getHotkeyPageLabel(p) == "6/6" and p.hotkey_page == 7 and ui.hotkeys_display_icons.mobile_slot_offset == 8,
		"R1-M1(r2): Mouse:receiveMouse wheelup wraps 1/6 -> 6/6")

	-- R1-N1: Desktop addNewHotkey() & hotkeyAutoTalents() cap allocation to <= 84 on mobile 10-page save
	mock_mobile = false
	local desk_hotkey = {}
	for s = 1, 84 do desk_hotkey[s] = { "talent", "T_FILL_" .. s } end
	desk_hotkey[100] = { "talent", "T_MOBILE_100" }
	local desk_talents = { T_NEW_AUTO = 1 }
	local dp_actor = setmetatable({
		nb_hotkey_pages = 10,
		hotkey_page = 1,
		hotkey = desk_hotkey,
		talents = desk_talents,
		getTalentFromId = function(_, tid)
			return { id = tid, name = tid, mode = "activated" }
		end,
	}, { __index = PlayerHotkeys })

	dp_actor:addNewHotkey("talent", "T_NEW_MANUAL")
	dp_actor:addNewHotkey("inventory", "Healing Infusion")
	dp_actor:hotkeyAutoTalents()
	check(dp_actor.hotkey[85] == nil and dp_actor.hotkey[86] == nil and dp_actor.hotkey[87] == nil,
		"R1-N1(r2): Desktop addNewHotkey/hotkeyAutoTalents never allocate into unreachable slots 85..120")
	check(dp_actor.hotkey[100] and dp_actor.hotkey[100][2] == "T_MOBILE_100",
		"R1-N1(r2): Desktop allocation cap preserves existing mobile hotkey[100]")

	-- On mobile, slot 85 IS allocated normally when nb_hotkey_pages = 10
	mock_mobile = true
	dp_actor:addNewHotkey("talent", "T_MOBILE_NEW")
	check(dp_actor.hotkey[85] and dp_actor.hotkey[85][2] == "T_MOBILE_NEW",
		"R1-N1(r2): Mobile addNewHotkey still allocates into slot 85 when nb_hotkey_pages = 10")
end

-- Six 39px slots fit only with narrower paging controls.
do
	local L = Mobile.computeLayout({x = 0, y = 0, w = 495, h = 360}, {
		hud_layout = "floating", hotbar_layout = "standard", hud_scale = 1,
	})
	assert(L.hotkeys.cols == 6 and L.hotkeys.slot_s == 39)
	assert(L.prev_btn.w >= 30 and L.prev_btn.w < 40 and L.next_btn.w == L.prev_btn.w)
end

-- Batch 116: verify both requested layouts and their compact fallbacks.
local function auditPaging(w, h, mode, preset, hidden, scale, hand, anchor)
	local safe = {x = 7, y = 9, w = w, h = h}
	local L = Mobile.computeLayout(safe, {
		hud_layout = mode, hotbar_layout = preset, no_minimap = hidden,
		hud_scale = scale, handedness = hand, zra_anchor = anchor,
	})
	local tag = table.concat({w, h, mode, preset, tostring(hidden), scale, hand, anchor}, " ")
	local hk, prev, next_btn, label = L.hotkeys, L.prev_btn, L.next_btn, L.page_label
	local corners = {L.tl_rect, L.tr_rect, L.bl_rect, L.br_rect}
	for i, r in ipairs(corners) do
		assert(rectInside(r, safe), tag)
		for j = 1, i - 1 do assert(not rectsOverlap(r, corners[j]), tag) end
	end
	if L.is_sidebar then
		assert(L.tr_rect.y + L.tr_rect.h + L.gap <= prev.y and prev.y == L.br_rect.y, tag)
		assert(prev.y + prev.h + L.gap == hk.y - 3, tag)
		assert(label.y == prev.y and next_btn.y == prev.y and prev.w == next_btn.w and prev.h == next_btn.h, tag)
		assert(label.w >= math.max(32, math.floor(L.br_rect.w * 0.22)), tag)
		if w == 1200 and hidden and scale == 1 then
			assert(hk.slot_s >= (preset == "standard" and 72 or 54), tag)
			assert(prev.w >= 82 and prev.h >= 44 and label.w >= 40, tag)
		end
	elseif mode == "sidebar" and w >= 640 then
		error("Lost sidebar " .. tag)
	elseif mode == "floating" and w >= 1200 then
		local target = (L.is_tablet_canvas and 44 or 40) - (preset == "standard" and 0 or 2)
		assert(prev.w == target and next_btn.w == target, tag)
	end
	for _, targeting in ipairs({true, false}) do
		local m = Mouse.new()
		game.mouse = m
		local ui = setmetatable({
			layout = L, _mobile_zone_names = {}, _btn_pressed = {}, _btn_held = {},
			_active_pills = {}, isTargeting = function() return targeting end,
			_ensurePlaymapHooks = function() end,
		}, {__index = Mobile})
		ui:syncMobileZones(m, true)
		local active = {hk}
		assert(rectInside(hk, safe), tag)
		for _, z in ipairs(m.areas) do
			if z.name and not z.name:find("_rail_bg") then
				local r = {x = z.x1, y = z.y1, w = z.x2 - z.x1, h = z.y2 - z.y1}
				assert(rectInside(r, safe), tag .. z.name)
				for _, other in ipairs(active) do assert(not rectsOverlap(r, other), tag .. z.name) end
				active[#active + 1] = r
			end
		end
	end
end

for _, size in ipairs({{1200,540}, {1280,800}, {1920,1200}, {720,360}, {640,320}, {360,240}}) do
	resetGame(size[1], size[2])
	for _, mode in ipairs({"sidebar", "floating"}) do
		for _, preset in ipairs({"standard", "large", "xlarge", "max"}) do
			for _, hidden in ipairs({true, false}) do
				for _, scale in ipairs({0.85, 1, 1.25}) do
					for _, hand in ipairs({"left", "right"}) do
						for _, anchor in ipairs({"top_left", "top_right", "bottom_left", "bottom_right", "auto"}) do
							auditPaging(size[1], size[2], mode, preset, hidden, scale, hand, anchor)
						end
					end
				end
			end
		end
	end
end

print(string.format("mobile_hotbar_sizing_78_test: %d PASSED, %d FAILED", passed, failed))
if failed > 0 then os.exit(1) end
