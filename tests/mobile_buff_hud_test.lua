-- Tests for Plan A + Plan B mobile Buff/Debuff split HUD:
-- 1. Left-rail sustains (compact 24-26dp, 0..3 elastic rows, 0 sustains = 0 rows even with temp effects)
-- 2. Center map-top temporary effects strip (Debuffs first, Buffs after, 0 temp = 0 drawn, targeting banner avoidance)
-- 3. +N overflow badges for both sustains (35+) and temp effects (65+), stale zone cleanup, and overview dialog

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
_G.class = require("engine.class")

local draw_quads = {}
local handled_effects = {}
local popup_calls = {}

_G.core = {
	display = {
		size = function() return 1707, 771, false, false, 2400, 1080, 2400, 1080 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		glTranslate = function() end,
		glScale = function() end,
		newFont = function() return { size = function(_, s) return #s * 8, 16 end, lineSkip = function() return 16 end } end,
	},
	game = { getTime = function() return 1000 end },
}

local dp_scale = 1.44
_G.util = {
	isMobileUI = function() return true end,
	dp = function(v) return v * dp_scale end,
	sp = function(v) return v * dp_scale end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	getHudSafeArea = function() return { x = 80, y = 0, w = 1627, h = 771 } end,
}
_G.config = { settings = { locale = "zh_hans", mobile_hud_layout = "sidebar", mobile_dpad_visible = true } }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 } }
_G._t = function(s) return s end

local function make_mouse_mock()
	local m = { zones = {} }
	function m:registerZone(x, y, w, h, cb, _, name)
		local z = { x = x, y = y, w = w, h = h, cb = cb, name = name }
		self.zones[name] = z
		return z
	end
	function m:updateZone(name, x, y, w, h, cb)
		if not self.zones[name] then return false end
		local z = self.zones[name]
		z.x, z.y, z.w, z.h = x, y, w, h
		if cb then z.cb = cb end
		return true
	end
	function m:unregisterZone(name)
		self.zones[name] = nil
	end
	function m:getZone(name)
		return self.zones[name]
	end
	return m
end

package.loaded["engine.ui.Base"] = {
	drawFrame = function() end,
	drawFontLine = function(_, _, s) return { _tex = { toScreenFull = function() end }, w = #s * 8, h = 16, realw = #s * 8, realh = 16 } end,
}
package.loaded["engine.ui.Dialog"] = {
	listPopup = function(_, title, subtitle, list, w, h, cb)
		popup_calls[#popup_calls + 1] = { title = title, subtitle = subtitle, list = list, w = w, h = h, cb = cb }
	end,
	simpleLongPopup = function(_, title, desc)
		popup_calls[#popup_calls + 1] = { long_title = title, long_desc = desc }
	end,
}
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.Map"] = { viewport = { width = 1000, height = 700 } }
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function(self)
		self.places = {
			party = { x = 0, y = 0, a = 0, scale = 1 },
			buffs = { x = 0, y = 0, a = 1, scale = 1 },
			gamelog = { x = 0, y = 0, w = 200, h = 200, a = 1 },
		}
		self.sizes = { buffs = { orient = "down" } }
		self.pbuff = {}
		self.tbuff = {}
	end,
	handleEffect = function(self, player, eff_id, e, p, lx, ly, hs, bx, by, is_first, scale, allow_remove)
		handled_effects[#handled_effects + 1] = {
			id = eff_id, status = e.status, lx = lx, ly = ly, bx = bx, by = by, scale = scale, allow_remove = allow_remove,
		}
		if game and game.mouse then
			game.mouse:registerZone(bx + lx * scale, by + ly * scale, hs * scale, hs * scale, function() end, nil, "tbuff" .. eff_id)
		end
	end,
	displayBuffs = function() end,
}

local Mobile = require("class.uiset.Mobile")

--------------------------------------------------------------------------------
-- 1. Layout & elastic 0..3 sustain rows
--------------------------------------------------------------------------------
local safe = { x = 80, y = 0, w = 1627, h = 771 }
local L = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
check(L.is_sidebar, "Sidebar layout active")
check(L.buffs_rect ~= nil, "buffs_rect present")
check(L.map_effects_rect ~= nil, "map_effects_rect present")
check(L.buffs_rect.icon_px >= 24 and L.buffs_rect.icon_px <= 42, "Compact sustain icon_px (" .. tostring(L.buffs_rect.icon_px) .. ")")
check(L.buffs_rect.max_rows >= 2 and L.buffs_rect.max_rows <= 3, "Sustain max_rows up to 3 (got " .. tostring(L.buffs_rect.max_rows) .. ")")
check(L.map_effects_rect.x >= L.map_rect.x and L.map_effects_rect.x + L.map_effects_rect.w <= L.map_rect.x + L.map_rect.w,
	"map_effects_rect horizontally inside map_rect")
check(L.map_effects_rect.y >= L.map_rect.y and L.map_effects_rect.max_rows == 2,
	"map_effects_rect at top of map_rect with max_rows=2")

local ui = setmetatable({
	layout = L,
	places = {
		party = { x = L.party_rect.x, y = L.party_rect.y, a = 0, scale = L.pf_scale },
		buffs = { x = L.buffs_rect.x, y = L.buffs_rect.y, a = 1, scale = L.buffs_rect.scale },
		gamelog = { x = L.places.gamelog.x, y = L.places.gamelog.y, w = L.places.gamelog.w, h = L.places.gamelog.h, a = 1 },
	},
	pbuff = {},
	tbuff = {},
	hotkeys_display_icons = { tiles = {} },
	buffs_base = {},
	_drawCenteredText = function() end,
}, { __index = Mobile })

-- 0 sustains + 5 temp effects -> left rail buffs_rect.h MUST be 0 (temp effects don't occupy left rail!)
local mouse = make_mouse_mock()
_G.game = {
	w = 1707, h = 771,
	mouse = mouse,
	player = {
		sustain_talents = {},
		tmp = {
			EFF_BURN = { dur = 4 },
			EFF_STUN = { dur = 2 },
			EFF_HASTE = { dur = 6 },
			EFF_SHIELD = { dur = 5 },
			EFF_REGEN = { dur = 8 },
		},
		tempeffect_def = {
			EFF_BURN = { desc = "Burning", status = "detrimental" },
			EFF_STUN = { desc = "Stunned", status = "detrimental" },
			EFF_HASTE = { desc = "Haste", status = "beneficial" },
			EFF_SHIELD = { desc = "Damage Shield", status = "beneficial" },
			EFF_REGEN = { desc = "Regeneration", status = "beneficial" },
		},
		getTalentFromId = function(_, tid)
			return { name = tid, display_entity = { toScreen = function() end } }
		end,
		getTalentFullDescription = function(_, t) return "Desc of " .. t.name end,
	},
	tooltipDisplayAtMap = function() end,
}

ui:_syncLeftRailVerticalLayout(L, L.player_card.y + L.player_card.h)
check(L.buffs_rect.h == 0 and L.buffs_rect.max_rows == 0,
	"0 sustains (even with 5 temp effects) -> left rail buffs_rect.h == 0")

-- 25 active sustains -> expands elastically up to 3 rows while keeping >= 2 lines of combat log
local sust25 = {}
for i = 1, 25 do sust25[string.format("T_S_%02d", i)] = true end
_G.game.player.sustain_talents = sust25
ui:_syncLeftRailVerticalLayout(L, L.player_card.y + L.player_card.h)
check(L.buffs_rect.max_rows >= 2 and L.buffs_rect.max_rows <= 3,
	"25 sustains expands left rail up to 3 rows (got " .. tostring(L.buffs_rect.max_rows) .. ")")
check(ui.places.gamelog.h >= (L.log_font_h or 18) * 2,
	"Combat log retains >= 2 lines even at max sustain rows (h=" .. tostring(ui.places.gamelog.h) .. ")")

--------------------------------------------------------------------------------
-- 2. Map-top temporary effects strip: Debuffs strictly before Buffs + targeting avoidance + 0-temp hide
--------------------------------------------------------------------------------
handled_effects = {}
draw_quads = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(#handled_effects == 5, "All 5 temp effects drawn on map-top strip")
check(handled_effects[1].status == "detrimental" and handled_effects[2].status == "detrimental",
	"Detrimental Debuffs strictly sorted first (slots 1..2)")
check(handled_effects[3].status == "beneficial" and handled_effects[4].status == "beneficial" and handled_effects[5].status == "beneficial",
	"Beneficial Buffs strictly follow Debuffs (slots 3..5)")
check(ui._last_map_effects_strip.y == L.map_effects_rect.y, "Normal mode strip sits at map_effects_rect.y")

-- M4: Targeting banner in upper half of map via real L.targeting.info_rect (precomputed before Minimalist.display) shifts strip down
ui.isTargeting = function() return true end
L.targeting = L.targeting or {}
L.targeting.info_rect = { x = L.map_rect.x + 20, y = L.map_rect.y + 8, w = 400, h = 52 }
handled_effects = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(ui._last_map_effects_strip.y >= L.map_rect.y + 8 + 52 + (L.gap or 6),
	"M4: real L.targeting.info_rect at top shifts map-top effects strip below banner (y=" .. tostring(ui._last_map_effects_strip.y) .. ")")
-- When targeting bar moves to bottom half of map, strip immediately returns to top
L.targeting.info_rect = { x = L.map_rect.x + 20, y = L.map_rect.y + L.map_rect.h - 60, w = 400, h = 52 }
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(ui._last_map_effects_strip.y == L.map_effects_rect.y,
	"M4: L.targeting.info_rect in lower half restores strip to map_effects_rect.y")
ui.isTargeting = function() return false end

-- M5.2: beneficial + no_player_remove=true MUST have allow_remove == false
_G.game.player.tmp = { EFF_LOCKED = { dur = 5 }, EFF_FREE = { dur = 5 } }
_G.game.player.tempeffect_def = {
	EFF_LOCKED = { desc = "Locked Buff", status = "beneficial", no_player_remove = true },
	EFF_FREE = { desc = "Free Buff", status = "beneficial" },
}
handled_effects = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
local locked_allow, free_allow
for _, he in ipairs(handled_effects) do
	if he.id == "EFF_LOCKED" then locked_allow = he.allow_remove end
	if he.id == "EFF_FREE" then free_allow = he.allow_remove end
end
check(locked_allow == false and free_allow == true,
	"M5.2: beneficial no_player_remove=true sets allow_remove=false while removable beneficial sets true")

-- 0 temp effects -> strip hidden (0 drawn) and all tbuff zones unregistered
_G.game.player.tmp = {}
handled_effects = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(#handled_effects == 0 and ui._last_map_effects_strip == nil, "0 temp effects draws nothing on map-top strip")
check(mouse:getZone("tbuffEFF_BURN") == nil and mouse:getZone("tbuffEFF_HASTE") == nil,
	"0 temp effects unregisters all stale tbuff zones")

--------------------------------------------------------------------------------
-- 3. Overflow +N badges (35 sustains & 65 temp effects) + overview dialog
--------------------------------------------------------------------------------
local sust35 = {}
for i = 1, 35 do sust35[string.format("T_S_%02d", i)] = true end
local tmp65, def65 = {}, {}
for i = 1, 65 do
	local id = string.format("EFF_%02d", i)
	tmp65[id] = { dur = i }
	def65[id] = { desc = "Effect " .. i, status = (i <= 10) and "detrimental" or "beneficial" }
end
_G.game.player.sustain_talents = sust35
_G.game.player.tmp = tmp65
_G.game.player.tempeffect_def = def65
ui:_syncLeftRailVerticalLayout(L, L.player_card.y + L.player_card.h)
handled_effects = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)

local z_ov_s = mouse:getZone("mobile_buff_overflow_sustain")
local z_ov_t = mouse:getZone("mobile_buff_overflow_temp")
check(z_ov_s ~= nil, "35 sustains registers mobile_buff_overflow_sustain +N badge")
check(z_ov_t ~= nil, "65 temp effects registers mobile_buff_overflow_temp +N badge")
check(ui._last_map_effects_strip.overflow > 0, "65 temp effects reports positive overflow count")
check(mouse:getZone("tbuffEFF_65") == nil, "Truncated temp effect EFF_65 has no stale zone")

-- Click +N badge -> opens full overview dialog with all 3 sections
popup_calls = {}
z_ov_t.cb("left", z_ov_t.x + 4, z_ov_t.y + 4, 0, 0, 4, 4, "button")
check(#popup_calls == 1, "Clicking +N badge opens Dialog:listPopup")
local items = popup_calls[1].list
local has_debuff_hdr, has_buff_hdr, has_sust_hdr = false, false, false
for _, it in ipairs(items) do
	if it.name:find("负面状态", 1, true) then has_debuff_hdr = true end
	if it.name:find("临时增益", 1, true) then has_buff_hdr = true end
	if it.name:find("持续技能", 1, true) then has_sust_hdr = true end
end
check(has_debuff_hdr and has_buff_hdr and has_sust_hdr, "Overview popup includes Debuffs, Temporary Buffs, and Sustained Talents sections")
check(#items == 3 + 65 + 35, "Overview popup lists all 65 temp effects + 35 sustains + 3 headers (got " .. tostring(#items) .. ")")

-- M3 / M5.1: +N badge keeps stable zone object & capture_key across repeated displayBuffs frames
local z_before = mouse:getZone("mobile_buff_overflow_temp")
check(z_before ~= nil and z_before.capture_key == "mobile_buff_overflow_temp", "M3: +N badge has stable capture_key")
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
local z_after = mouse:getZone("mobile_buff_overflow_temp")
check(z_after == z_before and z_after.capture_key == "mobile_buff_overflow_temp",
	"M3: +N badge updates in-place across 2 frames (same zone table, no unregister/re-register churn)")

-- M5.3: Switching controlled player clears stale pbuff/tbuff caches & zones
local player2 = {
	sustain_talents = { T_P2 = true },
	tmp = {},
	tempeffect_def = {},
	getTalentFromId = function(_, tid) return { name = "P2:" .. tid, display_entity = { toScreen = function() end } } end,
	getTalentFullDescription = function(_, t) return "P2 desc " .. t.name end,
}
_G.game.player = player2
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(mouse:getZone("pbuffT_S_01") == nil and mouse:getZone("pbuffT_P2") ~= nil,
	"M5.3: switching controlled player clears old player pbuff zones and registers new player sustain")
check(mouse:getZone("mobile_buff_overflow_temp") == nil,
	"M5.3: switching to player with 0 temp effects clears temp overflow zone")

-- N313: Tight vertical space (70px available, log_font_h=20 -> reserve=54px) guarantees >=2 log lines (0 sustain rows)
local L_tight = Mobile.computeLayout({ x = 80, y = 0, w = 1627, h = 771 }, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
local ui_tight = setmetatable({
	layout = L_tight,
	places = {
		party = { x = L_tight.party_rect.x, y = L_tight.party_rect.y, a = 0, scale = 1 },
		buffs = { x = L_tight.buffs_rect.x, y = L_tight.buffs_rect.y, a = 1, scale = 1 },
		gamelog = { x = L_tight.places.gamelog.x, y = L_tight.places.gamelog.y, w = L_tight.places.gamelog.w, h = 100, a = 1 },
	},
	logdisplay = { fh = 20 },
	pbuff = {}, tbuff = {},
}, { __index = Mobile })
-- Position card_bottom_y so only 70px remains above bl_rect
local tight_card_bottom = L_tight.bl_rect.y - (L_tight.gap or 6) * 2 - 70
ui_tight:_syncLeftRailVerticalLayout(L_tight, tight_card_bottom)
check(L_tight.buffs_rect.max_rows == 0 and L_tight.buffs_rect.h == 0,
	"N313: tight 70px space reserves >=2 log lines instead of squeezing log out")

-- N314: Switching from sidebar to floating via resetPlaces() clears all buff/overflow zones
_G.config.settings.mobile_hud_layout = "floating"
mouse:registerZone(10, 10, 30, 30, function() end, nil, "mobile_buff_overflow_temp")
ui:resetPlaces()
check(not ui.layout.is_sidebar, "N314: switched to floating layout")
check(mouse:getZone("mobile_buff_overflow_temp") == nil and ui._last_map_effects_strip == nil,
	"N314: sidebar -> floating clears overflow zones and _last_map_effects_strip")

-- N317: Real engine.Mouse + engine.TouchManager DOWN -> displayBuffs x2 -> UP triggers +N popup once,
-- and badge disappearing mid-press cancels tap cleanly
do
	_G.config.settings.mobile_hud_layout = "sidebar"
	_G.core.mouse = {
		setCursor = function() end,
		get = function() return 0, 0, 0 end,
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
	}
	local EngineMouse = require("engine.Mouse")
	local tm = require("engine.TouchManager")
	local real_mouse = EngineMouse.new()
	real_mouse:setCurrent()
	tm:ensureMobileInput()
	tm:onMouseHandlerChanged(real_mouse)

	local L_tm = Mobile.computeLayout({ x = 80, y = 0, w = 1627, h = 771 }, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
	local ui_tm = setmetatable({
		layout = L_tm,
		places = {
			party = { x = L_tm.party_rect.x, y = L_tm.party_rect.y, a = 0, scale = L_tm.pf_scale },
			buffs = { x = L_tm.buffs_rect.x, y = L_tm.buffs_rect.y, a = 1, scale = L_tm.buffs_rect.scale },
			gamelog = { x = L_tm.places.gamelog.x, y = L_tm.places.gamelog.y, w = L_tm.places.gamelog.w, h = L_tm.places.gamelog.h, a = 1 },
		},
		pbuff = {}, tbuff = {}, hotkeys_display_icons = { tiles = {} }, buffs_base = {}, _drawCenteredText = function() end,
	}, { __index = Mobile })
	_G.game = {
		w = 1707, h = 771, mouse = real_mouse, tooltipDisplayAtMap = function() end,
		player = {
			sustain_talents = {},
			tmp = tmp65,
			tempeffect_def = def65,
			getTalentFromId = function(_, tid) return { name = tid, display_entity = { toScreen = function() end } } end,
			getTalentFullDescription = function() return "d" end,
		},
	}
	ui_tm:displayBuffs(L_tm.buffs_rect.scale, L_tm.buffs_rect.x, L_tm.buffs_rect.y)
	local badge_z = real_mouse:getZone("mobile_buff_overflow_temp")
	check(badge_z ~= nil, "N317: real engine.Mouse has mobile_buff_overflow_temp zone")
	local cx = (badge_z.x1 + badge_z.x2) * 0.5
	local cy = (badge_z.y1 + badge_z.y2) * 0.5

	popup_calls = {}
	tm:onTouch(real_mouse, 10, cx, cy, 0, 0, 1.0, false, false, 1, 1000)
	ui_tm:displayBuffs(L_tm.buffs_rect.scale, L_tm.buffs_rect.x, L_tm.buffs_rect.y)
	ui_tm:displayBuffs(L_tm.buffs_rect.scale, L_tm.buffs_rect.x, L_tm.buffs_rect.y)
	tm:onTouch(real_mouse, 10, cx, cy, 0, 0, 1.0, true, false, 1, 1050)
	check(#popup_calls == 1, "N317: TouchManager DOWN -> displayBuffs x2 -> UP opens +N overview popup exactly once (got " .. #popup_calls .. ")")

	-- Mid-press badge removal: UP must NOT fire popup
	popup_calls = {}
	tm:onTouch(real_mouse, 11, cx, cy, 0, 0, 1.0, false, false, 1, 1100)
	_G.game.player.tmp = {}
	ui_tm:displayBuffs(L_tm.buffs_rect.scale, L_tm.buffs_rect.x, L_tm.buffs_rect.y)
	tm:onTouch(real_mouse, 11, cx, cy, 0, 0, 1.0, true, false, 1, 1150)
	check(#popup_calls == 0, "N317: removing +N badge mid-press prevents stale UP trigger")
end

-- N318: Real Mobile:display() precomputes L.targeting.info_rect BEFORE Minimalist.display() -> displayBuffs()
do
	local MinimalistStub = package.loaded["mod.class.uiset.Minimalist"]
	local orig_min_display = MinimalistStub.display
	local L_disp = Mobile.computeLayout({ x = 80, y = 0, w = 1627, h = 771 }, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
	local focus_screen_y = 650 -- target in lower half -> targeting info bar placed in TOP half of map!
	local mock_map = {
		getDisplayedTileToScreen = function(_, tx, ty) return L_disp.map_rect.x + 200, focus_screen_y end,
	}
	local m_disp = make_mouse_mock()
	_G.game = {
		w = 1707, h = 771, mouse = m_disp,
		target = { active = true, target = { x = 10, y = 10 } },
		level = { map = mock_map },
		player = {
			x = 5, y = 5, life = 100, max_life = 100, level = 1, exp = 0, getExpChart = function() return 100 end,
			sustain_talents = {},
			tmp = { EFF_STUN = { dur = 3 } },
			tempeffect_def = { EFF_STUN = { desc = "Stun", status = "detrimental" } },
		},
		tooltipDisplayAtMap = function() end,
	}
	local ui_disp = setmetatable({
		layout = L_disp,
		places = {
			party = { x = L_disp.party_rect.x, y = L_disp.party_rect.y, a = 0, scale = L_disp.pf_scale },
			buffs = { x = L_disp.buffs_rect.x, y = L_disp.buffs_rect.y, a = 1, scale = L_disp.buffs_rect.scale },
			gamelog = { x = L_disp.places.gamelog.x, y = L_disp.places.gamelog.y, w = L_disp.places.gamelog.w, h = L_disp.places.gamelog.h, a = 1 },
		},
		pbuff = {}, tbuff = {}, hotkeys_display_icons = { tiles = {} }, buffs_base = {},
		isTargeting = function() return true end,
		_drawSidebarBackdrop = function() end,
		_updateJoystickRepeat = function() end,
		drawMobileOverlay = function() end,
		syncMobileZones = function() end,
		_drawCenteredText = function() end,
	}, { __index = Mobile })

	local observed_strip_ys = {}
	MinimalistStub.display = function(self_ui)
		self_ui:displayBuffs(L_disp.buffs_rect.scale, L_disp.buffs_rect.x, L_disp.buffs_rect.y)
		observed_strip_ys[#observed_strip_ys + 1] = self_ui._last_map_effects_strip and self_ui._last_map_effects_strip.y
	end

	-- Frame 1: target in lower half -> banner pinned at bottom -> top effects strip never shifts!
	focus_screen_y = 650
	ui_disp:display(1)
	check(L_disp.targeting.info_rect ~= nil and L_disp.targeting.info_rect.dock == "bottom"
		and L_disp.targeting.info_rect.y == L_disp.map_rect.y + L_disp.map_rect.h - L_disp.targeting.info_rect.h,
		"N318/B76: frame 1 precomputed targeting banner pinned at bottom")
	check(observed_strip_ys[1] == L_disp.map_effects_rect.y,
		"N318/B76: frame 1 map-top effects strip stays stationary when targeting banner docks bottom")

	-- Frame 2: target moves to upper half -> banner stays pinned at bottom -> strip stays stationary!
	focus_screen_y = 100
	ui_disp:display(1)
	check(L_disp.targeting.info_rect.dock == "bottom"
		and L_disp.targeting.info_rect.y == L_disp.map_rect.y + L_disp.map_rect.h - L_disp.targeting.info_rect.h,
		"N318/B76: frame 2 targeting banner remains pinned at bottom")
	check(observed_strip_ys[2] == L_disp.map_effects_rect.y,
		"N318/B76: frame 2 map-top effects strip stays stationary with bottom-pinned banner")

	-- Frame 3: targeting ends -> strip remains at map_effects_rect.y with zero vertical jump!
	ui_disp.isTargeting = function() return false end
	ui_disp:display(1)
	check(observed_strip_ys[3] == L_disp.map_effects_rect.y,
		"N318/B76: frame 3 map-top effects strip stays stationary when targeting ends")

	MinimalistStub.display = orig_min_display
end

print(string.format("mobile_buff_hud_test: ALL %d CHECKS PASSED", passed))
