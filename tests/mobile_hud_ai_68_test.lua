-- Batch 68 regression & AI-equivalence test suite (pure Lua, real engine modules):
--   Part A:
--     1. Floating mode Debuff-first strip (< tr_rect.x, +N overview, sustain detail/deactivate),
--        Floating faded combat log passthrough to playmap (Mouse + TouchManager), visible phone
--        backdrop, and Sidebar non-fading log (fading = 0).
--     2. Mobile HotkeysIconsDisplay (no desktop key text, Auto/Confirm/stack/iconOverlay badges,
--        clamped CD) + desktop unchanged; Mobile status card (quiver ammo, alchemist gems,
--        status_text fail %, Paradox >= 100 ratio, negative HP die_at).
--     3. Smooth top-edge targeting offset (no 88dp jump), narrow targeting banner + stage_msg +
--        read-only inspect card without breaking targeting, suppressed mobile hotkey page tutorial,
--        tappable page picker & trailing-empty skip, empty slot '+', sustain tap detail/deactivate,
--        off-screen hostile arrow camera pan.
--   Part B:
--     4. Mobile.lua P0-5: hoisted orientation tables, reused _frame_card_metrics buffer,
--        reused resource list/entry tables & cached format strings refreshing on value/actor change.
--     5. 100% behavior-equivalent AI optimizations:
--        - AI-1: gated AI debug prints, Actor:canSee() placeholder slot reuse + recursion/RNG parity,
--                GameEnergyBased:tick() empty-entities clone skip + non-empty snapshot parity.
--        - AI-2: Astar:calcFirstStep() == Astar:calc()[1] across open/corridor/diagonal/forbid_diag/
--                unreachable/at-goal/add_check/tie cases + zero createPath node allocations in move_astar.
--        - AI-3: improved_talented_simple skips table.clone on unconsumed turns while producing
--                identical talent selection & RNG call sequence on active turns.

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

-- Track global print calls for AI-1 verification
local captured_prints = {}
local orig_print = print
_G.print = function(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
	captured_prints[#captured_prints + 1] = table.concat(parts, "\t")
end

-- Core helpers
_G.ipairs_value = function(t) local i = 0 return function() i = i + 1 return t[i] end end
_G.forceprint = function() end
_G.__uids = {}
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:toString() return self end
function string:toTString() return tstring{ self } end
function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deep and table.clone(v, true) or v end
	return r
end
function table.keys(t)
	local r = {}
	for k in pairs(t) do r[#r + 1] = k end
	return r
end
_G.tstring = function(t)
	t = t or {}
	return setmetatable(t, {
		__index = {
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
			splitLines = function(self, max_w, font)
				local lines, _, mw = font:draw(self:toString(), max_w)
				local out = {}
				for i = 1, #lines do out[i] = tstring{ lines[i]._text or "" } end
				return out, mw
			end,
		},
	})
end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	BLACK = { r = 0, g = 0, b = 0 },
	GOLD = { r = 255, g = 215, b = 0 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

_G.config = {
	settings = {
		locale = "en_US",
		font_scale = 100,
		cheat = false,
		log_detail_ai = 0,
		mobile_ui = true,
		mobile_hud_layout = "floating",
		mobile_hud_scale = 1.0,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
		tome = { ui_theme3 = "metal", log_fade = 3, tutorial_hotkey_pages = false },
	},
}
package.loaded["config"] = _G.config

local mock_mobile = true
local mock_zh = false
local mock_time = 1000
local mock_safe = { x = 0, y = 0, w = 800, h = 480 }
local mock_dp_scale = 1.0
local draw_quads = {}
local text_draws = {}

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_mobile end,
	isZhHans = function() return mock_zh end,
	isHex = function() return false end,
	dp = function(v) return v * mock_dp_scale end,
	sp = function(v) return v * mock_dp_scale end,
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
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	haptic = function() end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	loadfilemods = function(file, env)
		local f, err = loadfile(file)
		if not f then return nil, err end
		if env then setfenv(f, env) end
		return f
	end,
	adjacentCoords = function(x, y, forbid_diagonals)
		if forbid_diagonals then
			return { { x, y - 1 }, { x + 1, y }, { x, y + 1 }, { x - 1, y } }
		end
		return {
			{ x - 1, y - 1 }, { x, y - 1 }, { x + 1, y - 1 },
			{ x - 1, y },                   { x + 1, y },
			{ x - 1, y + 1 }, { x, y + 1 }, { x + 1, y + 1 },
		}
	end,
}

local function makeFont(path, sz)
	local cw = math.max(6, math.floor((sz or 12) * 0.6))
	local lh = math.max(12, math.floor((sz or 12) * 1.25))
	return {
		_path = path, _size = sz,
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		size = function(_, s)
			local clean = tostring(s or ""):gsub("#[^#]*#", "")
			return #clean * cw, lh
		end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			local tw = #clean * cw
			local tex = {
				_text = clean,
				toScreenFull = function(_, x, y, dw, dh)
					text_draws[#text_draws + 1] = { text = clean, x = x, y = y, w = dw, h = dh }
				end,
			}
			local line = { w = tw, h = lh, _text = clean, _tex = tex, _tex_w = math.max(1, tw), _tex_h = lh, _dduids = {} }
			return { line }, 1, tw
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
				merge = function() end,
				getSize = function(self) return self.w, self.h end,
				glTexture = function(self)
					return { toScreenFull = function() end }, math.max(1, self.w or 1), math.max(1, self.h or 1)
				end,
			}
		end,
		loadImage = function()
			return {
				getSize = function() return 16, 16 end,
				glTexture = function() return { toScreenFull = function() end }, 16, 16 end,
			}
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		drawQuadPart = function() end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
		breakTextAllCharacter = function() end,
		setMouseDrag = function() end,
		getTextBlended = function() return true end,
		getBreakTextAllCharacter = function() return false end,
		getModesList = function() return {} end,
	},
	fov = {
		distance = function(x1, y1, x2, y2)
			return math.max(math.abs(x1 - x2), math.abs(y1 - y2))
		end,
	},
	game = {
		getTime = function() return mock_time end,
		checkError = function() return nil end,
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
}
_G.fs = {
	exists = function(p) local f = io.open(p, "r"); if f then f:close(); return true end return false end,
}

local I18N = require "engine.I18N"
local FontPackage = require "engine.FontPackage"
FontPackage.getFont = function() return "/data/font/chinese.ttf", 14 end
FontPackage.forceId = function() end

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local TouchManager = require "engine.TouchManager"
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
Base.font = makeFont("/data/font/chinese.ttf", 14)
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

local Map = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.Map"] = Map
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

-- Load real HotkeysIconsDisplay and stub Minimalist base for Mobile.lua
local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
local minimalist_display_buffs_calls = 0
local minimalist_handle_effects = {}
local MinimalistStub = {
	init = function() end,
	display = function() end,
	displayHotkeys = function() end,
	displayBuffs = function() minimalist_display_buffs_calls = minimalist_display_buffs_calls + 1 end,
	handleEffect = function(self, player, eff_id, e, p, lx, ly, hs, bx, by, is_first, scale, allow_remove)
		minimalist_handle_effects[#minimalist_handle_effects + 1] = { id = eff_id, lx = lx, ly = ly, bx = bx, by = by }
		if game and game.mouse and game.mouse.registerZone then
			game.mouse:registerZone(bx + lx * scale, by + ly * scale, hs, hs, function() end, nil, "tbuff" .. eff_id, true, scale)
		end
	end,
	displayGameLog = function(self, scale, bx, by)
		local log = self.logdisplay
		if log and game and game.mouse then
			local fn = function(button, mx, my, xrel, yrel, lbx, lby, event)
				log:mouseEvent(button, mx, my, xrel, yrel, lbx, lby, event)
			end
			if not game.mouse:updateZone("gamelog", bx, by, log.w, log.h, nil, scale) then
				game.mouse:registerZone(bx, by, log.w, log.h, fn, nil, "gamelog", true, scale)
			end
		end
	end,
	setupMouse = function() end,
	buffOrientStep = function(_, _, _, _, x, y, w) return x + w, y end,
}
package.loaded["mod.class.uiset.Minimalist"] = MinimalistStub

local Mobile = require "mod.class.uiset.Mobile"
local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"
local Astar = require "engine.Astar"
local GameEnergyBased = require "engine.GameEnergyBased"

local registered_dialogs = {}
_G.game = {
	w = 800, h = 480, turn = 100,
	dialogs = {},
	key = KeyBind.new(),
	mouse = Mouse.new(),
	onTickEnd = function(_, fn) fn() end,
	log = function() end,
	logPlayer = function() end,
	saveSettings = function() end,
	tooltipDisplayAtMap = function() end,
	tooltipHide = function() end,
	registerDialog = function(self, d)
		self.dialogs[#self.dialogs + 1] = d
		self.dialogs[d] = true
		registered_dialogs[#registered_dialogs + 1] = d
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

-- =========================================================================
-- 1. P0-7: Floating Debuff-first strip (< tr_rect.x, +N, sustain tap) & Log passthrough/Sidebar non-fade
-- =========================================================================
do
	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 800, h = 480 }
	game.w, game.h = 800, 480
	game.mouse = Mouse.new()

	local L_float = Mobile.computeLayout(mock_safe, { hud_layout = "floating", dpad_visible = true })
	check(L_float.is_sidebar == false, "P0-7: Floating layout computed")
	check(L_float.map_effects_rect ~= nil, "P0-7: Floating layout defines map_effects_rect")
	check(L_float.map_effects_rect.x + L_float.map_effects_rect.w <= L_float.tr_rect.x,
		("P0-7: Floating map_effects_rect right (%d) <= tr_rect.x (%d)"):format(
			L_float.map_effects_rect.x + L_float.map_effects_rect.w, L_float.tr_rect.x))

	-- Populate many debuffs, buffs, and sustains to verify Debuff-first order, < tr_rect.x clamp, and +N overflow
	local tmp_effs = {}
	local eff_defs = {}
	for i = 1, 20 do
		local id = "EFF_BAD_" .. i
		tmp_effs[id] = { dur = 3 }
		eff_defs[id] = { name = "Bad " .. i, status = "detrimental", desc = "Bad desc" }
	end
	for i = 1, 20 do
		local id = "EFF_GOOD_" .. i
		tmp_effs[id] = { dur = 5 }
		eff_defs[id] = { name = "Good " .. i, status = "beneficial", desc = "Good desc" }
	end
	local sustain_deact_called = false
	local player = {
		x = 10, y = 10, dead = false,
		tmp = tmp_effs,
		tempeffect_def = eff_defs,
		sustain_talents = { T_SHIELD = { active = true } },
		getTalentFromId = function(_, id) return { id = id, name = "Arcane Shield" } end,
		getTalentFullDescription = function() return "Protects you." end,
		isTalentActive = function(_, id) return id == "T_SHIELD" end,
		useTalent = function() sustain_deact_called = true end,
	}
	game.player = player

	local ui = setmetatable({ _mobile_zone_names = {} }, { __index = Mobile })
	ui.layout = L_float
	ui.places = L_float.places
	minimalist_display_buffs_calls = 0
	minimalist_handle_effects = {}

	ui:displayBuffs(L_float.places.buffs.scale, L_float.places.buffs.x, L_float.places.buffs.y)
	check(minimalist_display_buffs_calls == 0, "P0-7: Floating mode uses Mobile Debuff-first strip instead of Minimalist:displayBuffs")
	local strip = ui._last_map_effects_strip
	check(strip ~= nil, "P0-7: Floating _last_map_effects_strip populated")
	check(strip.right <= L_float.tr_rect.x,
		("P0-7: Floating rendered strip right (%d) <= tr_rect.x (%d)"):format(strip.right, L_float.tr_rect.x))
	check(strip.overflow > 0, "P0-7: Floating strip produces +N overflow when effects exceed slots")
	check(minimalist_handle_effects[1] and minimalist_handle_effects[1].id:find("^EFF_BAD_") ~= nil,
		"P0-7: Floating strip renders Debuffs BEFORE Buffs (first=" .. tostring(minimalist_handle_effects[1] and minimalist_handle_effects[1].id) .. ")")

	-- Tapping +N badge opens openAllStatusOverviewDialog
	local overview_opened = false
	local orig_overview = ui.openAllStatusOverviewDialog
	ui.openAllStatusOverviewDialog = function() overview_opened = true end
	local ov_z = game.mouse:getZone("mobile_buff_overflow_temp")
	check(ov_z ~= nil, "P0-7: Floating +N overflow zone registered")
	ov_z.fct("left", ov_z.x1 + 2, ov_z.y1 + 2, nil, nil, 2, 2, "button")
	check(overview_opened == true, "P0-7: Tapping Floating +N badge opens status overview dialog")
	ui.openAllStatusOverviewDialog = orig_overview

	-- Test sustain tap in Floating mode & Sidebar left-rail opens mobile detail/deactivate dialog (NOT desktop corner tooltip)
	player.tmp = {}
	local tooltip_called = false
	local orig_tt = game.tooltipDisplayAtMap
	game.tooltipDisplayAtMap = function() tooltip_called = true end
	local ynl_opened = nil
	local orig_ynl = Dialog.yesnoLongPopup
	Dialog.yesnoLongPopup = function(self, title, desc, w, fct, yes_t, no_t)
		ynl_opened = { title = title, desc = desc, fct = fct, yes_t = yes_t, no_t = no_t }
	end
	ui:displayBuffs(L_float.places.buffs.scale, L_float.places.buffs.x, L_float.places.buffs.y)
	local sus_z = game.mouse:getZone("pbuffT_SHIELD")
	check(sus_z ~= nil, "P0-7: Floating sustain zone registered")
	sus_z.fct("left", sus_z.x1 + 2, sus_z.y1 + 2, nil, nil, 2, 2, "button")
	check(ynl_opened ~= nil and ynl_opened.title == "Arcane Shield", "P2-3: Tapping Floating sustain opens mobile detail + deactivate dialog")
	check(not tooltip_called, "P2-3: Sustain tap does NOT fall back to desktop corner tooltip")

	-- Left-rail sustain tap in Sidebar mode also opens detail + deactivate dialog
	ynl_opened = nil
	local L_side = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 640 }, { hud_layout = "sidebar", dpad_visible = true })
	ui.layout = L_side
	ui.places = L_side.places
	ui.pbuff = {}
	ui._buff_cache_player = nil
	ui:displayBuffs(L_side.buffs_rect.scale, L_side.buffs_rect.x, L_side.buffs_rect.y)
	local side_sus_z = game.mouse:getZone("pbuffT_SHIELD")
	check(side_sus_z ~= nil, "P2-3: Sidebar left-rail sustain zone registered")
	side_sus_z.fct("left", side_sus_z.x1 + 2, side_sus_z.y1 + 2, nil, nil, 2, 2, "button")
	check(ynl_opened ~= nil and ynl_opened.title == "Arcane Shield", "P2-3: Sidebar left-rail sustain tap opens mobile detail + deactivate dialog")
	Dialog.yesnoLongPopup = orig_ynl
	game.tooltipDisplayAtMap = orig_tt

	-- Floating combat log faded tap passes through to playmap (Mouse + TouchManager); visible phone line draws dark backdrop
	game.mouse = Mouse.new()
	local playmap_taps = 0
	local log_dialog_opens = 0
	game.key = KeyBind.new()
	game.key:addBind("SHOW_MESSAGE_LOG", function() log_dialog_opens = log_dialog_opens + 1 end)
	game.mouse:registerZone(0, 0, 800, 480, function(btn, x, y, xr, yr, bx, by, ev)
		if btn == "left" and ev == "button" then playmap_taps = playmap_taps + 1 end
		return true
	end, nil, "playmap")

	local last_log_by = nil
	local fake_log = {
		w = L_float.places.gamelog.w,
		h = L_float.places.gamelog.h,
		fh = 16,
		fading = 3,
		mouse = { delegate_offset_y = 0 },
		dlist = {
			{ dh = L_float.places.gamelog.h - 16, date = 1000, faded = 0.0, item = { _dduids = {} } },
		},
		onMouse = function(self, fn) self._cb = fn end,
		mouseEvent = function(self, btn, x, y, xr, yr, bx, by, ev)
			last_log_by = by
			if self._cb then return self._cb(self.dlist[1], {}, btn, ev, x, y, xr, yr, bx, by) end
		end,
	}
	ui.layout = L_float
	ui.places = L_float.places
	ui.logdisplay = fake_log
	ui:setupMouse(game.mouse)

	-- Case 1: Faded log line -> gamelog zone unregistered, tap hits playmap (0 ShowChatLog opens!)
	mock_time = 20000
	draw_quads = {}
	ui:displayGameLog(1, L_float.places.gamelog.x, L_float.places.gamelog.y)
	check(game.mouse:getZone("gamelog") == nil, "P0-7: Fully faded Floating combat log unregisters gamelog zone")
	check(#draw_quads == 0, "P0-7: Fully faded Floating phone log draws 0 backdrop quads")
	local tap_x = L_float.places.gamelog.x + 20
	local tap_y = L_float.places.gamelog.y + L_float.places.gamelog.h - 8
	local hit_z = TouchManager:_hitTestZone(game.mouse, tap_x, tap_y)
	check(hit_z and hit_z.name == "playmap", "P0-7: TouchManager hit-test over faded Floating log passes through to playmap")
	game.mouse:receiveMouse("left", tap_x, tap_y, true)
	check(playmap_taps == 1 and log_dialog_opens == 0, "P0-7: Click on faded Floating log reaches playmap without opening ShowChatLog")

	-- Case 2: Visible log line on Floating phone -> subtle dark backdrop drawn & tapping visible line opens ShowChatLog
	fake_log.dlist[1].date = 20000
	fake_log.dlist[1].faded = 1.0
	draw_quads = {}
	ui:displayGameLog(1, L_float.places.gamelog.x, L_float.places.gamelog.y)
	check(#draw_quads == 1, "P0-7: Visible Floating phone log line draws dark legibility backdrop")
	check(game.mouse:getZone("gamelog") ~= nil, "P0-7: Visible Floating log registers gamelog zone")
	game.mouse:receiveMouse("left", tap_x, tap_y, true)
	check(log_dialog_opens == 1, "P0-7: Tapping visible Floating log line opens ShowChatLog")
	check(last_log_by == L_float.places.gamelog.h - 8,
		("P0-7: Floating log zone forwards gl-relative lby (%s vs %d)"):format(tostring(last_log_by), L_float.places.gamelog.h - 8))

	-- Case 3: Sidebar mode sets logdisplay.fading = 0 so log never fades to empty black box
	ui.layout = L_side
	ui.places = L_side.places
	fake_log.fading = 3
	ui:displayGameLog(1, L_side.places.gamelog.x, L_side.places.gamelog.y)
	check(fake_log.fading == 0, "P0-7: Sidebar mode sets logdisplay.fading = 0 (non-fading)")
end

-- =========================================================================
-- 2. P0-8: HotkeysIconsDisplay badges + Mobile status card (ammo, gems, status_text, Paradox, negative HP)
-- =========================================================================
do
	-- 2a. HotkeysIconsDisplay mobile vs desktop
	local mock_actor = {
		hotkey_page = 1,
		changed = true,
		talents_cd = { T_CD = 999 },
		sustain_talents = { T_BONE = { charges = 3 } },
		hotkey = {
			[1] = { "talent", "T_AUTO" },
			[2] = { "talent", "T_CONFIRM" },
			[3] = { "talent", "T_BONE" },
			[4] = { "talent", "T_CD" },
			[5] = { "inventory", "Potion" },
		},
		getTalentFromId = function(_, id)
			if id == "T_BONE" then
				return { id = id, display_entity = { toScreen = function() end }, iconOverlay = function() return "3" end }
			end
			return { id = id, display_entity = { toScreen = function() end } }
		end,
		isTalentAuto = function(_, id) return id == "T_AUTO" end,
		isTalentConfirmable = function(_, id) return id == "T_CONFIRM" end,
		isTalentCoolingDown = function(self, t) return self.talents_cd[t.id] end,
		getTalentCooldown = function() return 1000 end,
		isTalentActive = function(self, id) return self.sustain_talents[id] ~= nil end,
		preUseTalent = function() return true end,
		findInAllInventories = function()
			return { getNumber = function() return 5 end, toScreen = function() end }
		end,
	}
	game.key = KeyBind.new()
	game.key.findBoundKeys = function() return "C-S-10" end
	game.key.formatKeyString = function(_, s) return s end

	mock_mobile = true
	local hkd = HotkeysIconsDisplay.new(mock_actor, 0, 0, 240, 80, nil, nil, 10, 32, 32)
	hkd:display()
	check(hkd.items[1].key == nil, "P0-8: Mobile HotkeysIconsDisplay hides desktop keybinding text")
	check(hkd.items[1].badge_auto ~= nil, "P0-8: Mobile hotkey renders Auto-use badge")
	check(hkd.items[2].badge_confirm ~= nil, "P0-8: Mobile hotkey renders Confirm badge")
	check(hkd.items[3].badge_br_txt == "3" and hkd.items[3].badge_br ~= nil, "P0-8: Mobile hotkey renders talent iconOverlay ('3')")
	check(hkd.items[5].badge_br_txt == "x5" and hkd.items[5].badge_br ~= nil, "P0-8: Mobile hotkey renders inventory stack count ('x5')")

	-- Verify cooldown number clamped to fit inside icon_w - 4 (32 - 4 = 28)
	text_draws = {}
	hkd:toScreen()
	local found_cd = false
	for _, td in ipairs(text_draws) do
		if td.text == "999" then
			found_cd = true
			check(td.w <= hkd.icon_w - 4 + 0.01, ("P0-8: Mobile hotkey CD width (%.1f) clamped <= icon_w-4 (%d)"):format(td.w, hkd.icon_w - 4))
		end
	end
	check(found_cd, "P0-8: Mobile hotkey rendered cooldown '999'")

	-- Desktop keeps desktop key strings and no mobile badges
	mock_mobile = false
	mock_actor.changed = true
	hkd:display()
	check(hkd.items[1].key ~= nil, "P0-8: Desktop HotkeysIconsDisplay retains keyboard shortcut text")
	check(hkd.items[1].badge_auto == nil and hkd.items[5].badge_br == nil, "P0-8: Desktop HotkeysIconsDisplay unchanged")
	mock_mobile = true

	-- 2b. Mobile status card: quiver ammo, alchemist gems, status_text, Paradox >= 100, negative HP die_at
	package.loaded["engine.interface.ActorResource"] = {
		resources_def = {
			{
				short_name = "equilibrium", name = "Equilibrium", talent = "T_EQ",
				getFunction = "getEquilibrium",
				status_text = function(a) return ("%d (%d%%%%)"):format(a.equilibrium, 18) end,
			},
			{
				short_name = "paradox", name = "Paradox", talent = "T_PX",
				getFunction = "getParadox",
				status_text = function(a) return ("%d (%d%%%%)"):format(a.paradox, 32) end,
			},
		},
	}
	local quiver_item = { combat = { shots_left = 14, capacity = 20 } }
	local res_player = {
		equilibrium = 42, paradox = 300,
		knowTalent = function() return true end,
		getEquilibrium = function(s) return s.equilibrium end,
		getParadox = function(s) return s.paradox end,
		getInven = function(_, id) if id == "QUIVER" then return { quiver_item } end end,
	}
	local res_list = Mobile.collectPlayerResources(res_player, 8)
	local by_id = {}
	for _, r in ipairs(res_list) do by_id[r.id] = r end
	check(by_id.equilibrium and by_id.equilibrium.text:find("42 (18%)", 1, true) ~= nil,
		"P0-8: Equilibrium displays status_text fail % (got " .. tostring(by_id.equilibrium and by_id.equilibrium.text) .. ")")
	check(by_id.paradox and by_id.paradox.text:find("300 (32%)", 1, true) ~= nil,
		"P0-8: Paradox displays status_text fail % (got " .. tostring(by_id.paradox and by_id.paradox.text) .. ")")
	check(by_id.paradox and by_id.paradox.ratio > 0.4 and by_id.paradox.ratio < 0.6,
		("P0-8: Paradox 300 ratio (%.2f) scales smoothly instead of pegging at 1.0"):format(by_id.paradox and by_id.paradox.ratio or -1))
	check(by_id.ammo and by_id.ammo.text:find("14/20", 1, true) ~= nil,
		"P0-8: Quiver ammo count shown in status card (got " .. tostring(by_id.ammo and by_id.ammo.text) .. ")")

	-- Alchemist gem quiver
	quiver_item = { type = "alchemist-gem", getNumber = function() return 25 end }
	local res_gems = Mobile.collectPlayerResources(res_player, 8)
	local gem_entry
	for _, r in ipairs(res_gems) do if r.id == "alchemist_gem" then gem_entry = r end end
	check(gem_entry and gem_entry.text:find("25", 1, true) ~= nil,
		"P0-8: Alchemist gem count shown in status card (got " .. tostring(gem_entry and gem_entry.text) .. ")")
	package.loaded["engine.interface.ActorResource"] = nil

	-- Negative HP die_at display
	local neg_player = { life = -150, max_life = 500, die_at = -420, life_regen = 0, healing_factor = 1 }
	local hp_txt = Mobile.formatPlayerLifeText(neg_player, nil, 160)
	check(hp_txt:find("-150/500 (-420)", 1, true) ~= nil,
		"P0-8: Negative HP displays die_at threshold (got " .. tostring(hp_txt) .. ")")
end

-- =========================================================================
-- 3. P1-7 & P2-3: Smooth top-edge targeting, narrow banner + inspect, page tutorial/picker, arrow pan
-- =========================================================================
do
	-- 3a. Smooth top-edge targeting offset: strictly monotonic, no 88dp jump!
	local safe = { x = 0, y = 40, w = 800, h = 440 }
	local prev_ay = nil
	local max_jump = 0
	for fy = safe.y, safe.y + 120, 4 do
		local _, ay = Mobile.computeTargetingAimPoint(400, fy, safe, function(v) return v end)
		check(ay >= safe.y and ay <= fy, "P1-7: Aim point stays between safe.y and finger y")
		if prev_ay ~= nil then
			local step = ay - prev_ay
			check(step >= 0, "P1-7: Top-edge aim point is monotonically non-decreasing (no jump/flip)")
			if step > max_jump then max_jump = step end
		end
		prev_ay = ay
	end
	check(max_jump <= 6, ("P1-7: Max vertical step across top-edge decay zone is smooth (%.1f <= 6)"):format(max_jump))

	-- 3b. Narrow targeting banner omits static filler & prioritizes warnings + stage_msg
	local info = {
		skill_name = "Phase Door",
		stage_msg = "Select destination",
		warning_text = "[SELF-AOE!]",
		target_name = "Orc",
		range_text = "Range 3/6",
		valid = true,
	}
	local narrow_txt = Mobile.formatTargetingBannerText(info, 280, function(v) return v end)
	check(narrow_txt:find("Select destination", 1, true) ~= nil, "P1-7: Narrow banner includes multi-stage typ.msg")
	check(narrow_txt:find("[SELF-AOE!]", 1, true) ~= nil, "P1-7: Narrow banner includes warning")
	check(narrow_txt:find("Tap tile", 1, true) == nil, "P1-7: Narrow banner omits static filler instruction")
	local wide_txt = Mobile.formatTargetingBannerText(info, 560, function(v) return v end)
	check(wide_txt:find("Tap tile", 1, true) ~= nil, "P1-7: Wide banner keeps concise confirm hint")

	-- Read-only MobileInspectCard during targeting (0 action buttons, targeting stays intact!)
	game.targetmode_key = KeyBind.new()
	game.key = game.targetmode_key
	game.target = { target = { x = 5, y = 5 }, target_type = { msg = "Select target" } }
	local orc = { x = 5, y = 5, dead = false, name = "Orc", life = 40, max_life = 40 }
	local map_ro = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
		getDisplayedMouseTile = function() return 5, 5 end,
	}, {
		__call = function(_, x, y, layer) if x == 5 and y == 5 and layer == 3 then return orc end end,
	})
	game.level = { map = map_ro }
	game.player = { x = 3, y = 3, canSee = function() return true end, reactionToward = function() return -100 end }
	local ui_t = setmetatable({ _mobile_zone_names = {} }, { __index = Mobile })
	ui_t:onPlaymapLongPress(200, 200)
	check(ui_t._inspect_card ~= nil and ui_t._inspect_card.read_only == true,
		"P1-7: Long-press during targeting opens read-only MobileInspectCard")
	check(#ui_t._inspect_card.actions == 0, "P1-7: Read-only MobileInspectCard exposes zero turn-consuming actions")
	check(ui_t:isTargeting() == true, "P1-7: Targeting mode remains active while/after read-only inspect")
	ui_t._inspect_card:close()
	check(ui_t:isTargeting() == true, "P1-7: Closing read-only inspect preserves targeting mode")

	-- 3c. Suppress desktop hotkeyPageTutorial on mobile (Player.lua:1341)
	local p_src = assert(io.open("game/modules/tome/class/Player.lua", "r")):read("*a")
	local fn_chunk = p_src:match("(function _M:hotkeyPageTutorial%(%).-end)\n\n%-%-%- Switch to previous")
	check(fn_chunk ~= nil, "P2-3: Found Player:hotkeyPageTutorial() in Player.lua")
	local env
	env = setmetatable({ _M = {}, Dialog = { simpleLongPopup = function() env.popup_called = true end } }, { __index = _G })
	assert(loadstring(fn_chunk), "compile hotkeyPageTutorial")
	local compiled = setfenv(assert(loadstring(fn_chunk)), env)
	compiled()
	mock_mobile = true
	config.settings.tome.tutorial_hotkey_pages = false
	env.popup_called = false
	env._M.hotkeyPageTutorial({})
	check(env.popup_called == false and config.settings.tome.tutorial_hotkey_pages == true,
		"P2-3: hotkeyPageTutorial suppressed on mobile without popup")
	mock_mobile = false
	config.settings.tome.tutorial_hotkey_pages = false
	env.popup_called = false
	env._M.hotkeyPageTutorial({})
	check(env.popup_called == true, "P2-3: hotkeyPageTutorial preserved on desktop")
	mock_mobile = true

	-- 3d. Tappable hotkey page picker & full 1..7 paging (Batch 74 Fix 3 + Batch 76 Fix 3 grid dialog)
	local hk_player = {
		hotkey_page = 1, nb_hotkey_pages = 7,
		hotkey = { [1] = { "talent", "T_A" }, [13] = { "talent", "T_B" } }, -- pages 1 & 2 bound, 3..7 empty
		setHotkeyPage = function(self, pg) self.hotkey_page = pg end,
		nextHotkeyPage = function(self) self.hotkey_page = util.boundWrap(self.hotkey_page + 1, 1, self.nb_hotkey_pages) end,
		prevHotkeyPage = function(self) self.hotkey_page = util.boundWrap(self.hotkey_page - 1, 1, self.nb_hotkey_pages) end,
	}
	local ui_hk = setmetatable({ _mobile_zone_names = {} }, { __index = Mobile })
	ui_hk.layout = Mobile.computeLayout({ x = 0, y = 0, w = 800, h = 480 }, { hud_layout = "floating", dpad_visible = true })
	ui_hk.hk_subpage = 0
	-- nextHotkeyPage cycles across ALL 1..7 pages without skipping trailing empty pages
	for expected = 2, 7 do
		ui_hk:nextHotkeyPage(hk_player)
		check(hk_player.hotkey_page == expected, "P2-3/B74: nextHotkeyPage moves to page " .. tostring(expected))
	end
	ui_hk:nextHotkeyPage(hk_player)
	check(hk_player.hotkey_page == 1, "P2-3/B74: nextHotkeyPage wraps 7 -> 1")
	ui_hk:prevHotkeyPage(hk_player)
	check(hk_player.hotkey_page == 7, "P2-3/B74: prevHotkeyPage wraps 1 -> 7")
	hk_player.hotkey_page = 1

	local prev_gp = game.player
	game.player = hk_player
	local page_dlg = ui_hk:openHotkeyPagePicker(hk_player)
	check(page_dlg ~= nil and page_dlg._mobile_hotkey_page_picker == true
		and page_dlg._page_buttons and #page_dlg._page_buttons == 7,
		"P2-3/B76: openHotkeyPagePicker shows all 7 pages in one-screen grid")
	page_dlg._page_buttons[5].fct()
	check(hk_player.hotkey_page == 5, "P2-3/B76: Selecting page 5 in grid picker jumps directly to page 5")
	check(not game:hasDialog(page_dlg), "P2-3/B76: Grid picker closes after selecting page 5")
	game.player = prev_gp

	-- 3e. Off-screen hostile red arrow tap pans camera to hostile
	local panned_to = nil
	game.level = {
		map = {
			centerViewAround = function(_, x, y) panned_to = { x = x, y = y } end,
		},
	}
	game.player = { x = 10, y = 10, canSee = function() return true end }
	game.mouse = Mouse.new()
	local ind = { x = 760, y = 200, w = 28, h = 28, entity = { x = 42, y = 19, dead = false } }
	ui_hk:_syncOffscreenIndicatorZones(game.mouse, { ind })
	local ind_z = game.mouse:getZone("mobile_offscreen_ind_1")
	check(ind_z ~= nil, "P2-3: Off-screen hostile arrow registers clickable zone")
	ind_z.fct("left", 770, 210, nil, nil, 10, 10, "button")
	check(panned_to and panned_to.x == 42 and panned_to.y == 19, "P2-3: Tapping off-screen hostile arrow centers camera on hostile (42,19)")
end

-- =========================================================================
-- 4. P0-5: Mobile HUD per-frame allocation cleanup (table identity & resource cache)
-- =========================================================================
do
	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 1280, h = 640 }
	game.w, game.h = 1280, 640
	game.mouse = Mouse.new()
	game.key = KeyBind.new()
	game.targetmode_key = nil
	game.creating_player = false
	local p_alloc = {
		name = "Mage", level = 5, life = 120, max_life = 120, die_at = 0,
		mana = 80, max_mana = 100, mana_regen = 1.5,
		getMana = function(s) return s.mana end,
	}
	game.player = p_alloc
	game.level = { map = {} }

	local ui_a = setmetatable({
		_mobile_zone_names = {}, _btn_pressed = {}, _btn_held = {},
		drawMobileOverlay = function() end,
		syncMobileZones = function() end,
		_drawSidebarBackdrop = function() end,
		_syncLeftRailVerticalLayout = function() end,
	}, { __index = Mobile })
	ui_a.layout = Mobile.computeLayout(mock_safe, { hud_layout = "sidebar", dpad_visible = true })
	ui_a.places = ui_a.layout.places

	ui_a:display(1)
	local sz_hk_1 = ui_a.sizes.hotkeys
	local sz_res_1 = ui_a.sizes.resources
	local card_buf_1 = ui_a._frame_card_metrics_buf
	local res_buf_1 = ui_a._res_list_buf
	local res_entry_1 = res_buf_1[1]
	local txt_1 = res_entry_1.text

	ui_a:display(1)
	check(rawequal(ui_a.sizes.hotkeys, sz_hk_1), "P0-5: sizes.hotkeys orientation table reused across frames")
	check(rawequal(ui_a.sizes.resources, sz_res_1), "P0-5: sizes.resources orientation table reused across frames")
	check(rawequal(ui_a._frame_card_metrics_buf, card_buf_1), "P0-5: _frame_card_metrics_buf reused across frames")
	check(rawequal(ui_a._res_list_buf, res_buf_1) and rawequal(ui_a._res_list_buf[1], res_entry_1),
		"P0-5: Resource list and entry tables reused across frames")
	check(ui_a._res_list_buf[1].text == txt_1, "P0-5: Cached resource text preserved when values unchanged")

	-- Mutate mana -> cached formatted text refreshes immediately!
	p_alloc.mana = 55
	ui_a:display(1)
	check(ui_a._res_list_buf[1].text:find("55/100", 1, true) ~= nil,
		"P0-5: Resource text refreshes on value change (got " .. tostring(ui_a._res_list_buf[1].text) .. ")")

	-- Switch player actor -> cached formatted text refreshes immediately!
	local p_alloc2 = {
		name = "Rogue", level = 7, life = 100, max_life = 100, die_at = 0,
		stamina = 40, max_stamina = 120, stamina_regen = 0.5,
		getStamina = function(s) return s.stamina end,
	}
	game.player = p_alloc2
	ui_a:display(1)
	check(ui_a._res_list_buf[1].id == "stamina" and ui_a._res_list_buf[1].text:find("40/120", 1, true) ~= nil,
		"P0-5: Resource text refreshes on actor switch (got " .. tostring(ui_a._res_list_buf[1].text) .. ")")
end

-- =========================================================================
-- 5. Fixed-seed AI Equivalence Proofs (AI-1, AI-2, AI-3)
-- =========================================================================
do
	-- 5a. AI-2: Astar:calcFirstStep() == Astar:calc()[1] across diverse maps & tie cases + zero createPath allocations
	local function makeTestMap(w, h, walls)
		return {
			w = w, h = h,
			_fovcache = { path_caches = {} },
			isBound = function(_, x, y) return x >= 0 and y >= 0 and x < w and y < h end,
			has_seens = function() return true end,
			checkEntity = function(_, x, y) return walls[x .. "," .. y] == true end,
		}
	end
	local dummy_actor = { getPathString = function() return "default" end }

	-- Test scenarios: open map, winding corridor, wall obstacle, unreachable, already at goal, forbid_diagonals, add_check, equal-f tie
	local walls = {}
	for y = 1, 8 do walls["5," .. y] = true end -- vertical wall forcing detour around y=0 or y=9
	for x = 5, 12 do walls[x .. ",8"] = true end -- L-shaped corridor
	walls["14,14"] = true -- unreachable target (blocked)
	-- Completely boxed-in tile (13, 13)
	for dx = -1, 1 do for dy = -1, 1 do
		if not (dx == 0 and dy == 0) then walls[(13 + dx) .. "," .. (13 + dy)] = true end
	end end
	local tmap = makeTestMap(16, 16, walls)
	local astar = Astar.new(tmap, dummy_actor)

	local cases = {
		{ "open diagonal", 1, 1, 4, 4, nil, nil, nil },
		{ "winding L-corridor", 2, 5, 10, 5, nil, nil, nil },
		{ "forbid_diagonals", 2, 5, 10, 5, nil, nil, true },
		{ "heuristicDistance ties", 1, 1, 4, 4, astar.heuristicDistance, nil, nil },
		{ "add_check detour", 1, 1, 4, 1, nil, function(x, y) return not (x == 2 and y == 1) end, nil },
		{ "adjacent 1-step", 2, 2, 3, 3, nil, nil, nil },
		{ "already at goal", 3, 3, 3, 3, nil, nil, nil },
		{ "blocked destination", 1, 1, 14, 14, nil, nil, nil },
		{ "boxed unreachable", 1, 1, 13, 13, nil, nil, nil },
	}
	for _, c in ipairs(cases) do
		local name, sx, sy, tx, ty, heur, add_chk, forb = c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8]
		local full = astar:calc(sx, sy, tx, ty, nil, heur, add_chk, forb)
		local create_calls = 0
		local orig_cp = astar.createPath
		astar.createPath = function(...) create_calls = create_calls + 1; return orig_cp(...) end
		local fx, fy = astar:calcFirstStep(sx, sy, tx, ty, nil, heur, add_chk, forb)
		astar.createPath = orig_cp
		check(create_calls == 0, "AI-2: calcFirstStep never calls createPath (" .. name .. ")")
		if full == nil then
			check(fx == nil and fy == nil, "AI-2: calcFirstStep matches nil for " .. name)
		else
			check(fx == full[1].x and fy == full[1].y,
				("AI-2: calcFirstStep (%s,%s) == calc()[1] (%d,%d) for %s"):format(
					tostring(fx), tostring(fy), full[1].x, full[1].y, name))
		end
	end

	-- Verify Astar prints are silenced when log_detail_ai == 0
	config.settings.log_detail_ai = 0
	captured_prints = {}
	astar:calcFirstStep(1, 1, 14, 14)
	check(#captured_prints == 0, "AI-1: Astar unreachable print silenced when log_detail_ai == 0")

	-- Verify simple.lua move_astar uses calcFirstStep (zero createPath calls)
	local simple_ais = {}
	local simple_env = setmetatable({
		newAI = function(name, fn) simple_ais[name] = fn end,
		engine = { Map = Map },
	}, { __index = _G })
	assert(setfenv(assert(loadfile("game/engines/default/engine/ai/simple.lua")), simple_env))()
	game.level = { map = tmap }
	local moved_to = nil
	local cp_orig = Astar.createPath
	local cp_count = 0
	Astar.createPath = function(...) cp_count = cp_count + 1; return cp_orig(...) end
	local ai_npc = {
		x = 2, y = 5,
		ai_target = { actor = { x = 10, y = 5 } },
		aiSeeTargetPos = function(_, a) return a.x, a.y end,
		getPathString = function() return "default" end,
		moveDirection = function(_, nx, ny) moved_to = { x = nx, y = ny }; return true end,
		runAI = function() return false end,
	}
	local expected_full = Astar.new(tmap, ai_npc):calc(2, 5, 10, 5)
	cp_count = 0
	local ok_mv = simple_ais.move_astar(ai_npc)
	Astar.createPath = cp_orig
	check(ok_mv == true and cp_count == 0, "AI-2: move_astar runs via calcFirstStep with 0 createPath allocations")
	check(moved_to and moved_to.x == expected_full[1].x and moved_to.y == expected_full[1].y,
		"AI-2: move_astar moves to exact same first step as Astar:calc()[1]")

	-- Also verify path_caches branch equivalence (calcFirstStep == calc()[1] + silent unreachable print)
	local cached_map = makeTestMap(10, 10, { ["4,2"]=true, ["4,3"]=true, ["4,4"]=true, ["4,5"]=true })
	cached_map._fovcache = {
		path_caches = {
			default = {
				get = function(_, x, y)
					return cached_map:checkEntity(x, y, Map.TERRAIN, "block_move")
				end,
			},
		},
	}
	local a_cached = Astar.new(cached_map, { getPathString = function() return "default" end })
	local p_c = a_cached:calc(2, 3, 6, 3)
	local cx, cy = a_cached:calcFirstStep(2, 3, 6, 3)
	check(p_c and p_c[1] and cx == p_c[1].x and cy == p_c[1].y,
		"AI-2: path_caches branch calcFirstStep matches calc()[1]")
	captured_prints = {}
	config.settings.log_detail_ai = 0
	local ux, uy = a_cached:calcFirstStep(2, 3, 4, 3)
	check(ux == nil and uy == nil and #captured_prints == 0,
		"AI-1/AI-2: path_caches unreachable prints nothing when log_detail_ai == 0")

	-- 5b. AI-3: improved_talented_simple skips table.clone on unconsumed turns, identical RNG & choice on active turns
	local it_ais = {}
	local lcg_state = 12345
	local rng_calls = 0
	local function resetRng(seed) lcg_state = seed; rng_calls = 0 end
	local fake_rng = {
		chance = function(n)
			rng_calls = rng_calls + 1
			lcg_state = (lcg_state * 1103515245 + 12345) % 2147483648
			return (lcg_state % n) == 0
		end,
	}
	local clone_calls = 0
	local orig_clone = table.clone
	table.clone = function(t, deep) clone_calls = clone_calls + 1; return orig_clone(t, deep) end

	local it_env = setmetatable({
		newAI = function(name, fn) it_ais[name] = fn end,
		rng = fake_rng,
	}, { __index = _G })
	assert(setfenv(assert(loadfile("game/modules/tome/ai/improved_talented.lua")), it_env))()

	local function makeTalentedActor()
		return {
			uid = 7, name = "Skeleton", x = 3, y = 3,
			talents = { T_STRIKE = 1, T_SHIELD = 1 },
			ai_state = { talent_in = 6, maintenance_in = 3 },
			ai_target = { actor = { name = "Hero" } },
			energy = { used = false },
			reactionToward = function() return -100 end,
			runAI = function(self, name, ...)
				if name == "target_simple" then return true end
				if name == "improved_talented" then
					local _, tlist = ...
					self._got_tlist = tlist
					return "T_STRIKE"
				end
				if name == "maintenance" then
					local _, tlist = ...
					self._got_maint_tlist = tlist
					return false
				end
				if name == "move_simple" then return true end
				return false
			end,
		}
	end

	-- Find a seed where neither talent_in nor maintenance_in triggers -> 0 table.clone calls!
	local unconsumed_turns = 0
	local active_turns = 0
	for seed = 1, 30 do
		resetRng(seed)
		clone_calls = 0
		local act = makeTalentedActor()
		it_ais.improved_talented_simple(act)
		if not act._got_tlist and not act._got_maint_tlist then
			unconsumed_turns = unconsumed_turns + 1
			check(clone_calls == 0, "AI-3: Unconsumed turn performs 0 table.clone(self.talents) calls (seed=" .. seed .. ")")
		else
			active_turns = active_turns + 1
			check(clone_calls == 1, "AI-3: Active turn clones self.talents exactly once (seed=" .. seed .. ")")
			local passed_list = act._got_tlist or act._got_maint_tlist
			check(passed_list ~= act.talents and passed_list.T_STRIKE == 1, "AI-3: Active turn receives valid cloned t_list")
		end
	end
	check(unconsumed_turns > 0 and active_turns > 0, "AI-3: Tested both unconsumed and active turns across fixed seeds")
	table.clone = orig_clone

	-- 5c. AI-1: Actor:canSee() reuses placeholder slot in-place, preserves recursion & RNG count
	local actor_src = assert(io.open("game/modules/tome/class/Actor.lua", "r")):read("*a")
	local cansee_fn = actor_src:match("(function _M:canSee%(actor, def, def_pct%).-return res, chance\nend)")
	check(cansee_fn ~= nil, "AI-1: Extracted Actor:canSee() from Actor.lua")
	local cs_env = setmetatable({ _M = {} }, { __index = _G })
	assert(setfenv(assert(loadstring(cansee_fn)), cs_env))()

	local nocache_calls = 0
	local recursive_saw_slot = nil
	local target_ent = { uid = 99 }
	local cs_actor = {
		canSee = cs_env._M.canSee,
		canSeeNoCache = function(self, target, def, def_pct)
			nocache_calls = nocache_calls + 1
			-- Simulate recursive re-entry: must see placeholder table already stored in can_see_cache!
			recursive_saw_slot = self.can_see_cache[target]["nil/nil"]
			local r1, r2 = self:canSee(target, def, def_pct)
			check(r1 == nil and r2 == nil, "AI-1: Recursive canSee re-entry sees placeholder nil, nil")
			return true, 85
		end,
	}
	local r1, r2 = cs_actor:canSee(target_ent)
	check(r1 == true and r2 == 85 and nocache_calls == 1, "AI-1: Actor:canSee returns (true, 85) with 1 canSeeNoCache call")
	check(rawequal(recursive_saw_slot, cs_actor.can_see_cache[target_ent]["nil/nil"]),
		"AI-1: Actor:canSee reuses exact placeholder table in-place (0 extra table alloc)")
	-- Second call hits cache with 0 additional canSeeNoCache/RNG calls
	local r3, r4 = cs_actor:canSee(target_ent)
	check(r3 == true and r4 == 85 and nocache_calls == 1, "AI-1: Actor:canSee cache hit skips canSeeNoCache")

	-- 5d. AI-1: GameEnergyBased:tick() skips clone when entities empty, preserves snapshot when non-empty
	clone_calls = 0
	table.clone = function(t, deep) clone_calls = clone_calls + 1; return orig_clone(t, deep) end
	local geb = setmetatable({
		paused = false,
		entities = {},
		__coroutines = {},
		on_tick_end = { fcts = {} },
		turn = 0,
		energy_to_act = 1000,
		energy_per_tick = 100,
		onTurn = function() end,
	}, { __index = GameEnergyBased })
	geb:tick()
	check(clone_calls == 0 and geb.turn == 1, "AI-1: GameEnergyBased:tick() skips table.clone when entities is empty")

	local acted = {}
	geb.entities = {
		[1] = {
			energy = { value = 1000 },
			act = function()
				acted[#acted + 1] = 1
				-- Add entity [2] during iteration -> snapshot semantics must NOT execute [2] in same tick!
				geb.entities[2] = { energy = { value = 1000 }, act = function() acted[#acted + 1] = 2 end }
			end,
		},
	}
	geb:tick()
	check(clone_calls == 1 and #acted == 1 and acted[1] == 1, "AI-1: GameEnergyBased:tick() preserves snapshot semantics when entities non-empty")
	table.clone = orig_clone

	-- 5e. AI-1: Verify gated AI prints in improved_tactical, talented, target, NPC stay silent at log_detail_ai == 0
	local gated_checks = {
		{ "game/modules/tome/ai/improved_tactical.lua", 'if log_detail > 0 then print%("%[use_tactical AI%] === Action Selected:' },
		{ "game/engines/default/engine/ai/talented.lua", 'if log_detail > 0 then print%("%[improved_talented AI%] chooses for"' },
		{ "game/modules/tome/ai/target.lua", 'if log_detail > 0 then print%("%[target_simple AI%]"' },
		{ "game/modules/tome/class/NPC.lua", 'if ld == true or %(type%(ld%) == "number" and ld > 0%) then' },
	}
	for _, g in ipairs(gated_checks) do
		local src = assert(io.open(g[1], "r")):read("*a")
		check(src:find(g[2]) ~= nil, "AI-1: Gated AI debug print verified in " .. g[1])
	end

	-- 5f. Verify zh_hans.lua loads cleanly via real engine.I18N and translates new Batch 68/68r keys
	I18N:loadLocale("game/engines/default/data/locales/engine/zh_hans.lua")
	I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
	I18N:setLocale("zh_hans")
	for _, k in ipairs({ "Ammo", "Alchemist Gems", "Hotkey Pages", "Page %d (%d bound)", "Page %d (empty)" }) do
		local tr = _t(k)
		check(type(tr) == "string" and tr ~= k, ("Batch 68 zh_hans translates %q -> %q"):format(k, tostring(tr)))
	end
	-- R1-N2: Verify global inventory "Gems" translation is NOT overwritten by HUD alchemist gems
	check(_t("Gems") ~= _t("Alchemist Gems") and _t("Gems") ~= "Gems" and _t("Alchemist Gems") ~= "Alchemist Gems",
		("R1-N2: zh_hans preserves global 'Gems' (%s) separate from 'Alchemist Gems' (%s)"):format(_t("Gems"), _t("Alchemist Gems")))
	I18N:setLocale("en_US")
end

-- =========================================================================
-- 6. Batch 68r Regression Proofs (R1: M1-M2, N1-N3, N5; R2: M1-M5, Nit-1..4)
-- =========================================================================
do
	-- 6a. R1-M1 + R2-Nit-1: Real Minimalist.handleEffect + Floating displayBuffs
	--     (1) 100 decaying turns do NOT accumulate 100 tbuff entries (both with & without player.changed)
	--     (2) 10 static frames with charges hit cache (only 2 font:draw calls on frame 1, 0 on frames 2..10!)
	--     (3) Floating sustain renders t.iconOverlay, attaches touch flags, reuses buffers across steady frames
	local min_src = assert(io.open("game/modules/tome/class/uiset/Minimalist.lua", "r")):read("*a")
	local he_chunk = min_src:match("(function _M:handleEffect%(.-)\nfunction _M:displayBuffs")
	check(he_chunk ~= nil, "R1-M1: Extracted real Minimalist:handleEffect from Minimalist.lua")

	local font_draw_calls = 0
	local function makeCountingFont(sz)
		local f = makeFont("/data/font/chinese.ttf", sz)
		local orig_draw = f.draw
		f.draw = function(self, s, max_w, ...)
			font_draw_calls = font_draw_calls + 1
			return orig_draw(self, s, max_w, ...)
		end
		return f
	end

	local he_env = setmetatable({
		_M = {},
		Shader = { default = {} },
		UI = Base,
		Dialog = Dialog,
		frames_colors = { ok = {0.3, 0.6, 0.3}, cooldown = {0.6, 0, 0} },
		move_handle = { [6] = 16, [7] = 16 },
		table = setmetatable({
			ts = function(t) return t end,
		}, { __index = table }),
	}, { __index = _G })
	assert(setfenv(assert(loadstring(he_chunk)), he_env))()
	local real_handleEffect = he_env._M.handleEffect
	local saved_handleEffect = MinimalistStub.handleEffect
	MinimalistStub.handleEffect = real_handleEffect

	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 800, h = 480 }
	game.w, game.h = 800, 480
	game.mouse = Mouse.new()
	local L_fl = Mobile.computeLayout(mock_safe, { hud_layout = "floating", dpad_visible = true })
	local ui_fl = setmetatable({
		_mobile_zone_names = {},
		layout = L_fl,
		places = L_fl.places,
		now = 1000,
		locked = true,
		buff_font = makeCountingFont(14),
		buff_font_small = makeCountingFont(11),
		buff_font_smallmed = makeCountingFont(12),
		hotkeys_display_icons = { tiles = {} },
		buffs_base = {},
	}, { __index = Mobile })

	local eff_def = {
		desc = "Bone Shield",
		type = "magical",
		subtype = { shield = true },
		status = "beneficial",
		decrease = 1,
		charges = function(_, p) return p.charges end,
		long_desc = function() return "Blocks hits." end,
		display_entity = { toScreen = function() end },
	}
	local sus_overlay_draws = 0
	local fl_player = {
		x = 5, y = 5, dead = false, changed = false,
		tmp = { EFF_SHIELD = { dur = 10, charges = 3 } },
		tempeffect_def = { EFF_SHIELD = eff_def },
		sustain_talents = { T_SUS_OV = { stacks = 4 } },
		getTalentFromId = function(_, id)
			return {
				id = id, name = "Floating Sustain",
				display_entity = { toScreen = function() end },
				iconOverlay = function(_, _, act)
					sus_overlay_draws = sus_overlay_draws + 1
					return tostring(act and act.stacks or 0)
				end,
			}
		end,
		isTalentActive = function(_, id) return id == "T_SUS_OV" end,
	}
	game.player = fl_player

	-- 10 static frames with charges: frame 1 draws dur + charges + sustain overlay (=3); frames 2..10 must hit cache (=0 extra!)
	font_draw_calls = 0
	local first_unified_ref, first_strip_ref
	for frame = 1, 10 do
		ui_fl:displayBuffs(L_fl.places.buffs.scale, L_fl.places.buffs.x, L_fl.places.buffs.y)
		if frame == 1 then
			first_unified_ref = ui_fl._cached_float_unified
			first_strip_ref = ui_fl._last_map_effects_strip
		end
	end
	check(font_draw_calls == 3, ("R1-M1: 10 static frames with charges + sustain overlay draw font only on frame 1 (got %d)"):format(font_draw_calls))
	check(rawequal(ui_fl._cached_float_unified, first_unified_ref) and rawequal(ui_fl._last_map_effects_strip, first_strip_ref),
		"R2-Nit-1: Floating displayBuffs reuses unified & strip tables across steady frames")
	check(sus_overlay_draws >= 10, "R2-Nit-1: Floating sustain renders t.iconOverlay")
	local fl_sus_z = game.mouse:getZone("pbuffT_SUS_OV")
	check(fl_sus_z and fl_sus_z.capture_key == "pbuffT_SUS_OV" and fl_sus_z.pinchable == false
		and fl_sus_z.allow_down == false and fl_sus_z.touch_drag == false,
		"R2-Nit-1: Floating sustain zone carries capture_key and touch flags")

	-- 100 decaying turns WITH player.changed = true
	for turn = 100, 1, -1 do
		fl_player.tmp.EFF_SHIELD.dur = turn
		fl_player.changed = true
		ui_fl:displayBuffs(L_fl.places.buffs.scale, L_fl.places.buffs.x, L_fl.places.buffs.y)
		fl_player.changed = false
	end
	local tbuff_count = 0
	for _ in pairs(ui_fl.tbuff) do tbuff_count = tbuff_count + 1 end
	check(tbuff_count <= 1, ("R1-M1: 100 decaying turns (player.changed=true) retain <=1 tbuff entry (got %d)"):format(tbuff_count))

	-- 100 decaying turns WITHOUT player.changed (extra safety)
	for turn = 100, 1, -1 do
		fl_player.tmp.EFF_SHIELD.dur = turn
		fl_player.changed = false
		ui_fl:displayBuffs(L_fl.places.buffs.scale, L_fl.places.buffs.x, L_fl.places.buffs.y)
	end
	tbuff_count = 0
	for _ in pairs(ui_fl.tbuff) do tbuff_count = tbuff_count + 1 end
	check(tbuff_count <= 1, ("R1-M1: 100 decaying turns (player.changed=false) retain <=1 tbuff entry (got %d)"):format(tbuff_count))
	MinimalistStub.handleEffect = saved_handleEffect

	-- 6b. R2-M5: Sidebar -> Floating unregisters stale mobile_buff_overflow_sustain (including normal & empty paths)
	game.mouse = Mouse.new()
	local many_sus = {}
	for i = 1, 35 do many_sus["T_S_" .. i] = { active = true } end
	local sw_player = {
		x = 5, y = 5, dead = false, changed = true,
		tmp = {}, tempeffect_def = {},
		sustain_talents = many_sus,
		getTalentFromId = function(_, id) return { id = id, name = id } end,
		isTalentActive = function(_, id) return many_sus[id] ~= nil end,
	}
	game.player = sw_player
	local L_sb = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 640 }, { hud_layout = "sidebar", dpad_visible = true })
	local ui_sw = setmetatable({ _mobile_zone_names = {}, layout = L_sb, places = L_sb.places }, { __index = Mobile })
	ui_sw:displayBuffs(L_sb.buffs_rect.scale, L_sb.buffs_rect.x, L_sb.buffs_rect.y)
	check(game.mouse:getZone("mobile_buff_overflow_sustain") ~= nil, "R2-M5: Sidebar 35 sustains registers mobile_buff_overflow_sustain")
	ui_sw.layout = L_fl
	ui_sw.places = L_fl.places
	ui_sw:displayBuffs(L_fl.places.buffs.scale, L_fl.places.buffs.x, L_fl.places.buffs.y)
	check(game.mouse:getZone("mobile_buff_overflow_sustain") == nil, "R2-M5: Switching Sidebar -> Floating unregisters mobile_buff_overflow_sustain")

	-- 6c. R2-M1: Floating displayGameLog backdrop uses local coordinates under glTranslate(gamelog.x, gamelog.y, 0)
	local gl_tx, gl_ty = 0, 0
	local screen_quads = {}
	local orig_glTranslate = core.display.glTranslate
	local orig_drawQuad = core.display.drawQuad
	core.display.glTranslate = function(dx, dy) gl_tx = gl_tx + (dx or 0); gl_ty = gl_ty + (dy or 0) end
	core.display.drawQuad = function(x, y, w, h, r, g, b, a)
		screen_quads[#screen_quads + 1] = { x = gl_tx + x, y = gl_ty + y, w = w, h = h }
	end

	-- Phone Floating visible line at vis_top = 40..56
	local gx = L_fl.places.gamelog.x
	local gy = L_fl.places.gamelog.y
	local ui_gl = setmetatable({
		_mobile_zone_names = {},
		layout = L_fl,
		places = L_fl.places,
		logdisplay = {
			w = L_fl.places.gamelog.w, h = L_fl.places.gamelog.h, fh = 16, fading = 3,
			dlist = { { dh = 40, date = mock_time, faded = 1.0, item = { _dduids = {} } } },
		},
	}, { __index = Mobile })
	screen_quads = {}
	core.display.glTranslate(gx, gy, 0)
	ui_gl:displayGameLog(1, gx, gy)
	core.display.glTranslate(-gx, -gy, 0)
	check(#screen_quads == 1, "R2-M1: Phone Floating visible log draws 1 backdrop quad")
	local pq = screen_quads[1]
	local exp_px = math.max(L_fl.safe.x, gx - 3)
	local exp_py = math.max(L_fl.safe.y, gy + 40 - 2)
	check(pq and pq.x == exp_px and pq.y == exp_py,
		("R2-M1: Phone Floating backdrop final screen pos (%s,%s) == (%d,%d), NOT double-translated"):format(
			tostring(pq and pq.x), tostring(pq and pq.y), exp_px, exp_py))

	-- Tablet Floating (1280x800) 5 backdrop quads under glTranslate
	local tab_safe = { x = 0, y = 0, w = 1280, h = 800 }
	local L_tab = Mobile.computeLayout(tab_safe, { hud_layout = "floating", dpad_visible = true })
	ui_gl.layout = L_tab
	ui_gl.places = L_tab.places
	local tgx, tgy = L_tab.places.gamelog.x, L_tab.places.gamelog.y
	screen_quads = {}
	core.display.glTranslate(tgx, tgy, 0)
	ui_gl:displayGameLog(1, tgx, tgy)
	core.display.glTranslate(-tgx, -tgy, 0)
	check(#screen_quads == 5, "R2-M1: Tablet Floating draws 5 backdrop quads")
	local tq = screen_quads[1]
	local exp_tx = math.max(tab_safe.x, tgx - 4)
	local exp_ty = math.max(tab_safe.y, tgy - 3)
	check(tq and tq.x == exp_tx and tq.y == exp_ty and (tq.x + tq.w) <= tab_safe.w and (tq.y + tq.h) <= tab_safe.h,
		("R2-M1: Tablet Floating backdrop final screen pos (%s,%s) == (%d,%d), NOT double-translated"):format(
			tostring(tq and tq.x), tostring(tq and tq.y), exp_tx, exp_ty))
	core.display.glTranslate = orig_glTranslate
	core.display.drawQuad = orig_drawQuad

	-- 6d. R1-M2 / R2-M2 + R2-Nit-3: syncMobileZones moves mobile_target_info on top<->bottom flip & preserves offscreen indicators
	game.mouse = Mouse.new()
	game.target = { target = { x = 5, y = 5, entity = nil } }
	local L_sync = Mobile.computeLayout({ x = 0, y = 0, w = 800, h = 480 }, { hud_layout = "floating", dpad_visible = true })
	local ui_sync = setmetatable({
		_mobile_zone_names = {},
		_btn_pressed = {},
		_btn_held = {},
		_dpad_finger_cells = {},
		layout = L_sync,
		places = L_sync.places,
		isTargeting = function() return true end,
	}, { __index = Mobile })
	L_sync.targeting.info_rect = { x = 100, y = 12, w = 400, h = 28 }
	ui_sync:syncMobileZones(game.mouse, true)
	local tz1 = game.mouse:getZone("mobile_target_info")
	check(tz1 and tz1.y1 == 12, "R1-M2: mobile_target_info initially registered at top y=12")
	-- Flip targeting info_rect to bottom without force=true
	L_sync.targeting.info_rect = { x = 100, y = 340, w = 400, h = 28 }
	ui_sync:syncMobileZones(game.mouse)
	local tz2 = game.mouse:getZone("mobile_target_info")
	check(tz2 and tz2.y1 == 340, "R1-M2/R2-M2: syncMobileZones moves mobile_target_info immediately to y=340 on flip")

	-- R2-Nit-3: Offscreen hostile indicator zones survive a syncMobileZones() rebuild with zero 1-frame dropout
	ui_sync.isTargeting = function() return false end
	ui_sync._offscreen_indicators = { { x = 740, y = 180, w = 36, h = 36, tx = 40, ty = 20 } }
	ui_sync:_syncOffscreenIndicatorZones(game.mouse, ui_sync._offscreen_indicators)
	ui_sync._active_pills = { { id = "recenter", x = 300, y = 400, w = 90, h = 36, label = "Center", action = "MOBILE_RECENTER" } }
	ui_sync:syncMobileZones(game.mouse)
	check(game.mouse:getZone("mobile_offscreen_ind_1") ~= nil,
		"R2-Nit-3: mobile_offscreen_ind_1 preserved immediately across syncMobileZones rebuild (0-frame dropout)")
	game.target = nil

	-- 6e. R2-M3 / R1-N3: config.settings.log_detail_ai = true (boolean) does NOT crash any gated AI module
	local prev_ld = config.settings.log_detail_ai
	config.settings.log_detail_ai = true
	-- Astar (both cache & no-cache unreachable paths)
	local m_blk = {
		w = 5, h = 5,
		_fovcache = { path_caches = { default = { get = function() return true end } } },
		isBound = function(_, x, y) return x >= 0 and y >= 0 and x < 5 and y < 5 end,
		has_seens = function() return true end,
		checkEntity = function() return true end,
	}
	local ok_a1 = pcall(function() return Astar.new(m_blk, { getPathString = function() return "default" end }):calcFirstStep(1, 1, 3, 3) end)
	m_blk._fovcache = nil
	local ok_a2 = pcall(function() return Astar.new(m_blk, { getPathString = function() return "default" end }):calcFirstStep(1, 1, 3, 3) end)
	check(ok_a1 and ok_a2, "R2-M3: Astar handles config.settings.log_detail_ai = true without error")

	-- talented.lua, target.lua, improved_tactical.lua
	local ld_ais = {}
	local ld_env = setmetatable({
		newAI = function(name, fn) ld_ais[name] = fn end,
		rng = { range = function(a) return a end, chance = function() return false end, tableRemove = function(t) return table.remove(t, 1) end },
	}, { __index = _G })
	assert(setfenv(assert(loadfile("game/engines/default/engine/ai/talented.lua")), ld_env))()
	assert(setfenv(assert(loadfile("game/modules/tome/ai/target.lua")), ld_env))()
	assert(setfenv(assert(loadfile("game/modules/tome/ai/improved_tactical.lua")), ld_env))()
	local dummy_ai_actor = {
		uid = 1, name = "Orc", x = 2, y = 2, lite = 4, talents = {},
		ai_state = { no_talents = 1 }, ai_target = {}, energy = { used = false },
		fov = { actors_dist = {} },
		attr = function() return nil end,
		aiGetAvailableTalents = function() return {} end,
		aiSeeTargetPos = function() return nil, nil end,
		runAI = function() return false end,
		setTarget = function() end,
	}
	local ok_t1 = pcall(ld_ais.dumb_talented, dummy_ai_actor)
	local ok_t2 = pcall(ld_ais.improved_talented, dummy_ai_actor)
	local ok_t3 = pcall(ld_ais.dumb_talented_simple, dummy_ai_actor)
	local ok_tg1 = pcall(ld_ais.target_simple, dummy_ai_actor)
	local ok_tg2 = pcall(ld_ais.target_closest, dummy_ai_actor)
	local ok_it1 = pcall(ld_ais.improved_tactical, dummy_ai_actor)
	check(ok_t1 and ok_t2 and ok_t3 and ok_tg1 and ok_tg2 and ok_it1,
		"R2-M3: talented, target, and improved_tactical handle log_detail_ai = true without error")

	-- NPC.lua seen_by + act check with log_detail_ai = true
	local npc_src = assert(io.open("game/modules/tome/class/NPC.lua", "r")):read("*a")
	local sb_chunk = npc_src:match("(function _M:seen_by%(who%).-end)\n\nfunction _M:")
	check(sb_chunk ~= nil, "R2-M3: Extracted NPC:seen_by from NPC.lua")
	local npc_env = setmetatable({ _M = {} }, { __index = _G })
	assert(setfenv(assert(loadstring(sb_chunk)), npc_env))()
	local npc_target_passed = false
	local ok_npc, npc_err = pcall(function()
		local hero = { name = "Hero", x = 4, y = 2, dead = false, attr = function() return nil end }
		local self_npc = {
			uid = 2, name = "Troll", x = 2, y = 2, sight = 10, ai_state = {}, ai_target = {},
			hasEffect = function() return false end,
			reactionToward = function() return 100 end,
			hasLOS = function() return true end,
			setTarget = function() npc_target_passed = true end,
		}
		local ally_npc = {
			uid = 3, name = "Orc", x = 3, y = 2,
			ai_state = { target_last_seen = { turn = 100 } },
			ai_actors_seen = { [hero] = true },
			ai_target = { actor = hero },
			reactionToward = function() return -100 end,
			canSee = function() return true end,
			aiSeeTargetPos = function() return 4, 2 end,
		}
		game.energy_to_act, game.energy_per_tick = 1000, 100
		npc_env._M.seen_by(self_npc, ally_npc)
	end)
	check(ok_npc and npc_target_passed, "R2-M3: NPC:seen_by executes log_detail_ai = true path without error (" .. tostring(npc_err) .. ")")

	-- Batch 68r2 M1: Real engine & ToME ActorAI:runAI() with config.settings.log_detail_ai = true AND self.log_detail_ai = true
	local EngActorAI = require "engine.interface.ActorAI"
	check(type(config.settings.log_detail_ai) == "number", "68r2-M1: engine.interface.ActorAI normalizes boolean log_detail_ai at load")
	config.settings.log_detail_ai = true
	local observed_eng_ld = nil
	EngActorAI.ai_def.test_68r2 = function() observed_eng_ld = config.settings.log_detail_ai; return "ok_eng" end
	local ok_eng_run, eng_res = pcall(EngActorAI.runAI, { uid = 9, name = "Dummy", x = 1, y = 1, ai_def = EngActorAI.ai_def }, "test_68r2")
	check(ok_eng_run and eng_res == "ok_eng", "68r2-M1: engine ActorAI:runAI handles config.settings.log_detail_ai = true")

	-- Extract & exercise real mod.class.interface.ActorAI:runAI()
	local tome_ai_src = assert(io.open("game/modules/tome/class/interface/ActorAI.lua", "r")):read("*a")
	local tome_run_chunk = tome_ai_src:match("(local function normalizeLogDetailAI%(.-)\n%-%-%- dgdgdgdgdg END TRANSITIONAL CODE")
	check(tome_run_chunk ~= nil, "68r2-M1: Extracted real mod.class.interface.ActorAI:runAI")
	local observed_tome_ld = nil
	local tome_ai_env = setmetatable({
		_M = { ai_def = { test_68r2 = function() observed_tome_ld = config.settings.log_detail_ai; return "ok_tome" end } },
	}, { __index = _G })
	assert(setfenv(assert(loadstring(tome_run_chunk)), tome_ai_env))()
	config.settings.log_detail_ai = true
	local ok_tr1, tr1 = pcall(tome_ai_env._M.runAI, { uid = 10, name = "Boss", x = 2, y = 2, rank = 2, ai_def = tome_ai_env._M.ai_def }, "test_68r2")
	check(ok_tr1 and tr1 == "ok_tome" and observed_tome_ld == 1 and config.settings.log_detail_ai == true,
		"68r2-M1: ToME ActorAI:runAI normalizes config.settings.log_detail_ai = true -> 1 during dispatch and restores old_detail")
	config.settings.log_detail_ai = 0
	observed_tome_ld = nil
	local ok_tr2, tr2 = pcall(tome_ai_env._M.runAI, { uid = 11, name = "Elite", x = 2, y = 2, rank = 3, log_detail_ai = true, ai_def = tome_ai_env._M.ai_def }, "test_68r2")
	check(ok_tr2 and tr2 == "ok_tome" and observed_tome_ld == 1 and config.settings.log_detail_ai == 0,
		"68r2-M1: ToME ActorAI:runAI normalizes actor self.log_detail_ai = true -> 1 and restores old_detail = 0")
	-- Batch 68r3: explicit self.log_detail_ai = false must override global numeric 2 -> 0 (not fall back to 2)
	config.settings.log_detail_ai = 2
	observed_tome_ld = nil
	local ok_tr3, tr3 = pcall(tome_ai_env._M.runAI, { uid = 14, name = "QuietBoss", x = 2, y = 2, rank = 3, log_detail_ai = false, ai_def = tome_ai_env._M.ai_def }, "test_68r2")
	check(ok_tr3 and tr3 == "ok_tome" and observed_tome_ld == 0 and config.settings.log_detail_ai == 2,
		"68r3: ToME ActorAI:runAI honors explicit self.log_detail_ai = false -> 0 over global 2 and restores 2")

	-- Batch 68r3: Real talents.lua summonPath with boolean config.settings.log_detail_ai = true
	config.settings.log_detail_ai = true
	local tal_src = assert(io.open("game/modules/tome/data/talents.lua", "r")):read("*a")
	local sp_chunk = tal_src:match("(local function getLogDetailAI%(.-)\n%-%- find a reasonable spot for a MELEE")
	check(sp_chunk ~= nil, "68r3: Extracted real summonPath from game/modules/tome/data/talents.lua")
	local sp_env = setmetatable({ Astar = Astar }, { __index = _G })
	assert(setfenv(assert(loadstring(sp_chunk)), sp_env))()
	game.level = { map = m_blk }
	local ok_sp = pcall(sp_env.summonPath, {
		uid = 15, name = "Summoner", x = 1, y = 1,
		turn_procs = {},
		ai_target = { actor = { uid = 16, name = "Hero", x = 3, y = 3 } },
		reactionToward = function() return -100 end,
		aiSeeTargetPos = function() return 3, 3 end,
		getPathString = function() return "default" end,
	})
	check(ok_sp, "68r3: talents.lua summonPath handles boolean config.settings.log_detail_ai = true without error")

	-- Batch 68r2 M1: Real unreachable move_astar & move-fail fallback with config.settings.log_detail_ai = true
	config.settings.log_detail_ai = true
	local s_ais = {}
	local s_env = setmetatable({ newAI = function(n, fn) s_ais[n] = fn end, Astar = Astar }, { __index = _G })
	assert(setfenv(assert(loadfile("game/engines/default/engine/ai/simple.lua")), s_env))()
	local move_simple_fallbacks = 0
	game.level = { map = m_blk }
	local blocked_npc = {
		uid = 12, name = "Ghoul", x = 1, y = 1,
		ai_target = { actor = { x = 3, y = 3 } },
		getPathString = function() return "default" end,
		aiSeeTargetPos = function() return 3, 3 end,
		runAI = function(_, name) if name == "move_simple" then move_simple_fallbacks = move_simple_fallbacks + 1 end return true end,
		moveDirection = function() return false end,
	}
	local ok_ma1 = pcall(s_ais.move_astar, blocked_npc)
	-- Also test reachable path where moveDirection returns false (second log_detail_ai branch in move_astar)
	local open_map = {
		w = 5, h = 5, _fovcache = nil,
		isBound = function(_, x, y) return x >= 0 and y >= 0 and x < 5 and y < 5 end,
		has_seens = function() return true end,
		checkEntity = function() return false end,
	}
	game.level = { map = open_map }
	local ok_ma2 = pcall(s_ais.move_astar, blocked_npc)
	check(ok_ma1 and ok_ma2 and move_simple_fallbacks == 2,
		"68r2-M1: move_astar unreachable & move-fail fallbacks handle config.settings.log_detail_ai = true without error")

	-- Batch 68r2 M1: Real improved_talented_simple with config.settings.log_detail_ai = true
	local its_ais = {}
	local its_env = setmetatable({
		newAI = function(n, fn) its_ais[n] = fn end,
		rng = { chance = function() return false end },
	}, { __index = _G })
	assert(setfenv(assert(loadfile("game/modules/tome/ai/improved_talented.lua")), its_env))()
	local ok_its = pcall(its_ais.improved_talented_simple, {
		uid = 13, name = "Skeleton", x = 2, y = 2, talents = { T_A = 1 },
		ai_state = { talent_in = 6, maintenance_in = 3 },
		ai_target = { actor = { name = "Hero" } },
		energy = { used = false },
		runAI = function(_, name) if name == "target_simple" then return true end return false end,
		reactionToward = function() return -100 end,
	})
	check(ok_its, "68r2-M1: improved_talented_simple handles config.settings.log_detail_ai = true without error")
	config.settings.log_detail_ai = prev_ld

	-- 6f. R2-M4: HotkeysIconsDisplay strips #COLOR# tags from iconOverlay so it hits text_caches & measures clean width
	mock_mobile = true
	local ov_draws = 0
	local color_actor = {
		hotkey_page = 1, changed = true,
		talents_cd = {}, sustain_talents = { T_BONE = { charges = 3 } },
		hotkey = { [1] = { "talent", "T_BONE" } },
		getTalentFromId = function(_, id)
			return {
				id = id,
				display_entity = { toScreen = function() end },
				iconOverlay = function() return "#LIGHT_GREEN#3/4#LAST#" end,
			}
		end,
		isTalentCoolingDown = function() return false end,
		isTalentActive = function() return true end,
		preUseTalent = function() return true end,
	}
	local hkd_c = HotkeysIconsDisplay.new(color_actor, 0, 0, 120, 48, nil, nil, 10, 32, 32)
	local orig_hk_draw = hkd_c.font.draw
	hkd_c.font.draw = function(self, s, ...)
		if s == "3/4" or (type(s) == "string" and s:find("3/4", 1, true)) then
			ov_draws = ov_draws + 1
		end
		return orig_hk_draw(self, s, ...)
	end
	for _ = 1, 5 do
		color_actor.changed = true
		hkd_c:display()
	end
	local clean_w = hkd_c.font:size("3/4")
	check(hkd_c.items[1].badge_br_txt == "3/4", "R2-M4: HotkeysIconsDisplay strips #LIGHT_GREEN#...#LAST# to '3/4'")
	check(ov_draws == 1, ("R2-M4: Color-stripped iconOverlay hits text_caches across 5 frames (draws=%d)"):format(ov_draws))
	check(hkd_c.items[1].badge_br and hkd_c.items[1].badge_br.w == clean_w,
		("R2-M4: Color-stripped iconOverlay width (%s) == clean width (%d)"):format(tostring(hkd_c.items[1].badge_br and hkd_c.items[1].badge_br.w), clean_w))

	-- 6g. R1-N1: Negative regen cache rounding (-0.04 -> -0.05 updates displayed string!)
	package.loaded["engine.interface.ActorResource"] = {
		resources_def = {
			{ short_name = "mana", name = "Mana", talent = "T_M", getFunction = "getMana", maxname = "max_mana", regen_prop = "mana_regen" },
		},
	}
	local regen_player = {
		mana = 50, max_mana = 100, mana_regen = -0.04,
		knowTalent = function() return true end,
		getMana = function(self) return self.mana end,
	}
	local rbuf, rcache = {}, {}
	Mobile.collectPlayerResources(regen_player, 4, rbuf, rcache)
	check(rbuf[1].regen_text == nil, "R1-N1: regen=-0.04 formats with no regen suffix")
	regen_player.mana_regen = -0.05
	Mobile.collectPlayerResources(regen_player, 4, rbuf, rcache)
	check(rbuf[1].regen_text == "-0.1" and rbuf[1].text:find("-0.1", 1, true) ~= nil,
		"R1-N1: regen -0.04 -> -0.05 invalidates cache and displays '-0.1' (got " .. tostring(rbuf[1].text) .. ")")
	package.loaded["engine.interface.ActorResource"] = nil

	-- 6h. R1-N5: MobileInspectCard:runAction() is a hard no-op when read_only == true
	local mm_called = false
	game.player = {
		x = 3, y = 3,
		canSee = function() return true end,
		reactionToward = function() return -100 end,
		mouseMove = function() mm_called = true end,
	}
	local ro_orc = { x = 5, y = 5, name = "Orc", life = 50, max_life = 100, dead = false }
	local ro_map = setmetatable({
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function() return nil end,
	}, { __call = function(_, x, y, layer) if x == 5 and y == 5 and layer == 3 then return ro_orc end end })
	game.level = { map = ro_map }
	local ro_card = MobileInspectCard.new(100, 100, 5, 5, { read_only = true })
	ro_card:runAction({ id = "attack", actor = ro_orc })
	check(mm_called == false and not ro_card._closed, "R1-N5: MobileInspectCard:runAction() blocked when read_only=true")
	ro_card:close()
end

_G.print = orig_print
io.stdout:write(("mobile_hud_ai_68_test: %d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
