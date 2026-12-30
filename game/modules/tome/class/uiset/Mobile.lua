-- ToME - Tales of Maj'Eyal
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.

require "engine.class"
local UI = require "engine.ui.Base"
local Minimalist = require "mod.class.uiset.Minimalist"
local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
local Map = require "engine.Map"

local _actor_resource_missing = false
local function getActorResourceModule()
	local mod_ar = package.loaded["engine.interface.ActorResource"]
	if mod_ar ~= nil then
		_actor_resource_missing = false
		return mod_ar or nil
	end
	if _actor_resource_missing then return nil end
	local ok_ar, loaded = pcall(require, "engine.interface.ActorResource")
	if ok_ar and loaded then return loaded end
	_actor_resource_missing = true
	return nil
end

--- Mobile touch HUD inheriting mod.class.uiset.Minimalist.
-- Reuses Minimalist map rendering, resource bars, buffs, party portraits,
-- minimap, combat log, and hotkey icon display while adding safe-area anchored
-- layout, discrete 3x3 D-pad (single-tap in 29a), 2x6/2x5 hotbar pagination,
-- compact top-right system buttons, and dynamic context action pills.
-- @classmod mod.class.uiset.Mobile
module(..., package.seeall, class.inherit(Minimalist))

_M.supports_minimap_toggle = true
_M.supports_mobile_target_confirmation = true

local DEFAULT_PF_W, DEFAULT_PF_H = 381, 191
local DEFAULT_MM_W, DEFAULT_MM_H = 242, 244
local DEFAULT_ZOOM_STEPS = { 0.625, 0.75, 1.0, 1.25, 1.5 }

-- Batch 78: Configurable mobile hotbar grid presets & max hotkey pages (desktop untouched)
local HOTBAR_LAYOUT_PRESETS = {
	standard = { key = "standard", float_rows = 2, float_cols = 6, side_cols = 3, side_rows = 4 },
	large    = { key = "large",    float_rows = 2, float_cols = 8, side_cols = 4, side_rows = 4 },
	xlarge   = { key = "xlarge",   float_rows = 3, float_cols = 6, side_cols = 4, side_rows = 5 },
	max      = { key = "max",      float_rows = 3, float_cols = 8, side_cols = 4, side_rows = 6 },
}
local SIDEBAR_HOTBAR_LADDER = {
	max      = { { 4, 6 }, { 4, 5 }, { 4, 4 }, { 3, 4 } },
	xlarge   = { { 4, 5 }, { 4, 4 }, { 3, 4 } },
	large    = { { 4, 4 }, { 3, 4 } },
	standard = { { 3, 4 } },
}
local FLOAT_HOTBAR_LADDER = {
	max      = { { 3, 8 }, { 3, 6 }, { 2, 8 }, { 2, 6 }, { 2, 5 } },
	xlarge   = { { 3, 6 }, { 2, 6 }, { 2, 5 } },
	large    = { { 2, 8 }, { 2, 6 }, { 2, 5 } },
}

function _M.normalizeHotbarLayout(val)
	if type(val) == "string" and HOTBAR_LAYOUT_PRESETS[val] then
		return val
	end
	return "standard"
end

function _M.normalizeHotkeyPages(val)
	local n = tonumber(val)
	if n == 8 or n == 10 then return n end
	return 7
end

function _M.getEffectiveMobileHotkeyPages(player)
	local p_pages = (type(player) == "table" and type(player.nb_hotkey_pages) == "number" and player.nb_hotkey_pages >= 1)
		and math.floor(player.nb_hotkey_pages) or nil
	if util and util.isMobileUI and util.isMobileUI() then
		local cfg_pages = 7
		if type(config) == "table" and type(config.settings) == "table" then
			cfg_pages = _M.normalizeHotkeyPages(config.settings.mobile_hotkey_pages)
		end
		if p_pages and (p_pages < 7 or p_pages > 10) then return p_pages end
		return cfg_pages
	end
	return p_pages or 7
end

function _M.applyMobileHotkeyPages(player, uiset)
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	if type(player) ~= "table" then return false end
	local pages = _M.getEffectiveMobileHotkeyPages(player)
	local prev_pages = player.nb_hotkey_pages
	local prev_page = player.hotkey_page
	player.nb_hotkey_pages = math.max(1, pages)
	local cur_page = math.max(1, math.floor(tonumber(player.hotkey_page) or 1))
	if cur_page > player.nb_hotkey_pages then
		cur_page = player.nb_hotkey_pages
		player.hotkey_page = cur_page
	end
	if type(uiset) == "table" and type(uiset._syncHotbarViewBounds) == "function" then
		uiset:_syncHotbarViewBounds(player)
	end
	if prev_pages ~= player.nb_hotkey_pages or prev_page ~= player.hotkey_page then
		player.changed = true
	end
	return true, player.nb_hotkey_pages
end

local function isFiniteNumber(v)
	return type(v) == "number" and math.abs(v) < math.huge
end

local function isZhLocale()
	return type(config) == "table" and type(config.settings) == "table" and type(config.settings.locale) == "string" and config.settings.locale:sub(1, 2) == "zh"
end

local function mobileLabel(en, zh)
	if isZhLocale() and zh then return zh end
	local s = _t and _t(en) or en
	return s
end

local function truncateUtf8(str, max_chars, max_bytes)
	if type(str) ~= "string" then return "" end
	max_chars = max_chars or 12
	max_bytes = max_bytes or 28
	local len = #str
	local chars = 0
	local i = 1
	local last_end = 0
	while i <= len do
		local b = str:byte(i)
		if b >= 0x80 and b <= 0xBF then
			i = i + 1
		else
			local clen = 1
			if b >= 0xF0 then clen = 4
			elseif b >= 0xE0 then clen = 3
			elseif b >= 0xC0 then clen = 2
			end
			local next_end = math.min(len, i + clen - 1)
			if chars >= max_chars or next_end > max_bytes then
				return str:sub(1, last_end) .. "…"
			end
			chars = chars + 1
			last_end = next_end
			i = next_end + 1
		end
	end
	return str
end

local function rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh)
	return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
end

local function pushIndicatorOutsideRects(ix, iy, badge, sx, sy, sw, sh, avoid_rects, margin)
	if type(avoid_rects) ~= "table" or #avoid_rects == 0 then return ix, iy end
	margin = margin or 2
	local max_x = math.max(sx, sx + sw - badge)
	local max_y = math.max(sy, sy + sh - badge)
	local orig_x, orig_y = ix, iy

	local function overlapsAny(px, py)
		for i = 1, #avoid_rects do
			local r = avoid_rects[i]
			if r and r.w and r.h and r.w > 0 and r.h > 0 then
				if rectsOverlap(px, py, badge, badge, r.x - margin, r.y - margin, r.w + margin * 2, r.h + margin * 2) then
					return true
				end
			end
		end
		return false
	end

	for _ = 1, 6 do
		local hit = nil
		for i = 1, #avoid_rects do
			local r = avoid_rects[i]
			if r and r.w and r.h and r.w > 0 and r.h > 0 then
				if rectsOverlap(ix, iy, badge, badge, r.x - margin, r.y - margin, r.w + margin * 2, r.h + margin * 2) then
					hit = r
					break
				end
			end
		end
		if not hit then break end

		local cands = {}
		local lx = hit.x - margin - badge
		if lx >= sx then cands[#cands + 1] = { lx, iy } end
		local rx = hit.x + hit.w + margin
		if rx <= max_x then cands[#cands + 1] = { rx, iy } end
		local ty = hit.y - margin - badge
		if ty >= sy then cands[#cands + 1] = { ix, ty } end
		local by = hit.y + hit.h + margin
		if by <= max_y then cands[#cands + 1] = { ix, by } end

		if #cands == 0 then break end

		local best_clear, best_clear_d = nil, math.huge
		local best_any, best_any_d = nil, math.huge
		for i = 1, #cands do
			local cx, cy = util.bound(cands[i][1], sx, max_x), util.bound(cands[i][2], sy, max_y)
			local d = (cx - orig_x) * (cx - orig_x) + (cy - orig_y) * (cy - orig_y)
			if not overlapsAny(cx, cy) then
				if d < best_clear_d then
					best_clear_d = d
					best_clear = { cx, cy }
				end
			elseif d < best_any_d then
				best_any_d = d
				best_any = { cx, cy }
			end
		end
		if best_clear then
			return math.floor(best_clear[1] + 0.5), math.floor(best_clear[2] + 0.5)
		elseif best_any then
			ix, iy = math.floor(best_any[1] + 0.5), math.floor(best_any[2] + 0.5)
		else
			break
		end
	end
	return util.bound(math.floor(ix + 0.5), sx, max_x), util.bound(math.floor(iy + 0.5), sy, max_y)
end

local SECTOR_MAP = {
	[0] = { action = "MOVE_RIGHT",      cell = 6 },
	[1] = { action = "MOVE_RIGHT_DOWN", cell = 3 },
	[2] = { action = "MOVE_DOWN",       cell = 2 },
	[3] = { action = "MOVE_LEFT_DOWN",  cell = 1 },
	[4] = { action = "MOVE_LEFT",       cell = 4 },
	[5] = { action = "MOVE_LEFT_UP",    cell = 7 },
	[6] = { action = "MOVE_UP",         cell = 8 },
	[7] = { action = "MOVE_RIGHT_UP",   cell = 9 },
}

local DPAD_CELLS = {
	{ col = 0, row = 0, cell = 7, action = "MOVE_LEFT_UP",    glyph = "↖", fallback = "NW" },
	{ col = 1, row = 0, cell = 8, action = "MOVE_UP",         glyph = "↑", fallback = "N"  },
	{ col = 2, row = 0, cell = 9, action = "MOVE_RIGHT_UP",   glyph = "↗", fallback = "NE" },
	{ col = 0, row = 1, cell = 4, action = "MOVE_LEFT",       glyph = "←", fallback = "W"  },
	{ col = 1, row = 1, cell = 5, action = "MOVE_STAY",       glyph = "·", fallback = "·", is_center = true },
	{ col = 2, row = 1, cell = 6, action = "MOVE_RIGHT",      glyph = "→", fallback = "E"  },
	{ col = 0, row = 2, cell = 1, action = "MOVE_LEFT_DOWN",  glyph = "↙", fallback = "SW" },
	{ col = 1, row = 2, cell = 2, action = "MOVE_DOWN",       glyph = "↓", fallback = "S"  },
	{ col = 2, row = 2, cell = 3, action = "MOVE_RIGHT_DOWN", glyph = "↘", fallback = "SE" },
}

local function nowMs()
	if type(core) == "table" and type(core.game) == "table" and core.game.getTime then
		local t = core.game.getTime()
		if type(t) == "number" and t == t then return t end
	end
	return 0
end

local function isInputFrozenByWarning()
	if type(game) ~= "table" then return false end
	local ku = game.key and game.key.disable_until
	local mu = game.mouse and game.mouse.disable_until
	if type(ku) ~= "number" and type(mu) ~= "number" then return false end
	local now = nowMs()
	if type(ku) == "number" and now < ku then return true end
	if type(mu) == "number" and now < mu then return true end
	return false
end

local function isTabletScreen(fallback)
	if not (type(core) == "table" and type(core.display) == "table" and core.display.size) then
		return fallback or false
	end
	local lw, lh, _, _, rw, rh, physical_w, physical_h = core.display.size()
	-- Window pixels can differ from the renderer resolution.
	if physical_w and physical_h and physical_w > 0 and physical_h > 0 then
		rw, rh = physical_w, physical_h
	end
	local scale = (util and util.getDisplayScale) and util.getDisplayScale() or 1
	if type(scale) ~= "number" or scale <= 0 then scale = 1 end
	local zoom = 1
	if type(config) == "table" and type(config.settings) == "table" and type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 0 then
		zoom = config.settings.screen_zoom
	end
	local pw = (rw and rw > 0) and rw or ((lw and lw > 0) and (lw * zoom) or 0)
	local ph = (rh and rh > 0) and rh or ((lh and lh > 0) and (lh * zoom) or 0)
	if pw <= 0 or ph <= 0 then return fallback or false end
	local short_dp = math.min(pw, ph) / scale
	return short_dp >= 600
end
_M.isTabletScreen = isTabletScreen

local function getSafeAreaSafe()
	local fn = util and (util.getHudSafeArea or util.getSafeArea)
	if fn then
		local s = fn()
		if s and s.w and s.h and s.w > 0 and s.h > 0 then
			return { x = math.floor(s.x or 0), y = math.floor(s.y or 0), w = math.floor(s.w), h = math.floor(s.h) }
		end
	end
	local w, h = 1280, 720
	if type(core) == "table" and type(core.display) == "table" and core.display.size then
		local dw, dh = core.display.size()
		if dw and dw > 0 then w = math.floor(dw) end
		if dh and dh > 0 then h = math.floor(dh) end
	end
	return { x = 0, y = 0, w = w, h = h }
end

local function stopRunningOrResting()
	local p = game and game.player
	if not p then return false end
	local stopped = false
	if p.running and p.runStop then p:runStop(_t"interrupted") stopped = true end
	if p.resting and p.restStop then p:restStop(_t"interrupted") stopped = true end
	return stopped
end

local function triggerVirtual(name)
	if not (game and game.key and game.key.triggerVirtual) then return end
	if name == "MOVE_STAY" and game.key.virtuals and not game.key.virtuals["MOVE_STAY"] and game.player and game.player.waitTurn then
		if not game.player.enoughEnergy or game.player:enoughEnergy() then
			game.player:waitTurn()
		end
		return
	end
	game.key:triggerVirtual(name)
end

--- Map a local point (bx, by) inside the 3x3 D-pad bounds [0, w) x [0, h)
-- to a virtual action and numpad cell id (1..9), or (nil, nil) in deadzone/outside.
function _M.mapDpadPoint(bx, by, w, h)
	if type(bx) ~= "number" or type(by) ~= "number" or not w or not h or w <= 0 or h <= 0 then
		return nil, nil
	end
	if bx < 0 or by < 0 or bx >= w or by >= h then
		return nil, nil
	end
	local cx, cy = w * 0.5, h * 0.5
	local dx, dy = bx - cx, by - cy
	local dist = math.sqrt(dx * dx + dy * dy)
	local cell_r = math.min(w, h) / 6.0
	local wait_r = cell_r * 0.72
	local outer_r = cell_r * 1.05
	if dist <= wait_r then
		return "MOVE_STAY", 5
	end
	if dist <= outer_r then
		return nil, nil
	end
	local ang = math.atan2(dy, dx)
	local sector = math.floor((ang + math.pi / 8) / (math.pi / 4)) % 8
	local entry = SECTOR_MAP[sector]
	if entry then
		return entry.action, entry.cell
	end
	return nil, nil
end

local JOYSTICK_DIRS = {
	{ action = "MOVE_RIGHT",      angle = 0,    dx = 1,  dy = 0 },
	{ action = "MOVE_RIGHT_DOWN", angle = 45,   dx = 1,  dy = 1 },
	{ action = "MOVE_DOWN",       angle = 90,   dx = 0,  dy = 1 },
	{ action = "MOVE_LEFT_DOWN",  angle = 135,  dx = -1, dy = 1 },
	{ action = "MOVE_LEFT",       angle = 180,  dx = -1, dy = 0 },
	{ action = "MOVE_LEFT_UP",    angle = -135, dx = -1, dy = -1 },
	{ action = "MOVE_UP",         angle = -90,  dx = 0,  dy = -1 },
	{ action = "MOVE_RIGHT_UP",   angle = -45,  dx = 1,  dy = -1 },
}
local JOYSTICK_DIR_ANGLES = {}
for i = 1, #JOYSTICK_DIRS do
	JOYSTICK_DIR_ANGLES[JOYSTICK_DIRS[i].action] = JOYSTICK_DIRS[i].angle
end

local DIR_TO_VIRTUAL = {
	[-1] = { [-1] = "MOVE_LEFT_UP",  [0] = "MOVE_LEFT",  [1] = "MOVE_LEFT_DOWN" },
	[0]  = { [-1] = "MOVE_UP",       [0] = "MOVE_STAY",  [1] = "MOVE_DOWN" },
	[1]  = { [-1] = "MOVE_RIGHT_UP", [0] = "MOVE_RIGHT", [1] = "MOVE_RIGHT_DOWN" },
}

local function dirToVirtual(dx, dy)
	local row = DIR_TO_VIRTUAL[dx]
	return row and row[dy] or nil
end

local function angleDiffDeg(a, b)
	local d = (a - b) % 360
	if d > 180 then d = d - 360 end
	return math.abs(d)
end

function _M.isJoystickMode()
	return type(config) == "table" and type(config.settings) == "table" and config.settings.mobile_move_control == "joystick"
end

--- Quantize a virtual joystick offset (dx, dy) into an 8-way MOVE_* action.
-- Returns nil inside the center deadzone. Applies +/-4.5 deg hysteresis around prev_dir (<= 27 deg).
function _M.quantizeJoystickDir(dx, dy, deadzone, prev_dir)
	if type(dx) ~= "number" or type(dy) ~= "number" then return nil end
	local dz = (type(deadzone) == "number" and deadzone > 0) and deadzone or 0
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < dz or dist <= 0 then return nil end
	local deg = math.atan2(dy, dx) * 180 / math.pi
	if prev_dir and JOYSTICK_DIR_ANGLES[prev_dir] ~= nil then
		if angleDiffDeg(deg, JOYSTICK_DIR_ANGLES[prev_dir]) <= 27 then
			return prev_dir
		end
	end
	local best_act, best_diff = nil, 999
	for i = 1, #JOYSTICK_DIRS do
		local diff = angleDiffDeg(deg, JOYSTICK_DIRS[i].angle)
		if diff < best_diff then
			best_diff = diff
			best_act = JOYSTICK_DIRS[i].action
		end
	end
	return best_act
end

--- Find the nearest strictly visible hostile actor for DCSS-style [Atk] autofight.
-- Zero fog-of-war leakage: uses MobileInspectCard.isActorStrictlyVisible semantics.
function _M.findNearestVisibleHostile(player, level)
	if not (player and level and level.map and level.entities and player.x and player.y) then
		return nil, nil
	end
	if type(player.reactionToward) ~= "function" then return nil, nil end
	local map = level.map
	local ok_ic, MobileInspectCard = pcall(require, "mod.class.uiset.MobileInspectCard")
	local strict_vis = (ok_ic and MobileInspectCard and MobileInspectCard.isActorStrictlyVisible) or nil
	local seens = map.seens
	local seens_callable = type(seens) == "function"
		or ((type(seens) == "table" or type(seens) == "userdata")
			and type(getmetatable(seens)) == "table" and type(getmetatable(seens).__call) == "function")
	if not seens_callable then return nil, nil end

	local best_e, best_cheb, best_d2, best_life, best_uid = nil, math.huge, math.huge, math.huge, math.huge
	for _, e in pairs(level.entities) do
		if e and e ~= player and e.__is_actor and not e.dead and e.x and e.y and seens(e.x, e.y) then
			if player:reactionToward(e) < 0 then
				local vis = false
				if strict_vis then
					vis = strict_vis(e, e.x, e.y, map, player) == true
				else
					-- N215: fail-closed fallback when MobileInspectCard is unavailable
					local Map = package.loaded["engine.Map"]
					local actor_layer = Map and Map.ACTOR
					local seen = (type(map.seens) == "function") and (map.seens(e.x, e.y) and true or false) or false
					local at_tile = (actor_layer ~= nil and type(map) == "table" and getmetatable(map) and getmetatable(map).__call)
						and (map(e.x, e.y, actor_layer) == e) or false
					local can_see = (type(player.canSee) == "function") and _M.isActorVisibleSafe(player, map, e) or false
					vis = seen and at_tile and can_see
				end
				if vis then
					local dx = e.x - player.x
					local dy = e.y - player.y
					local cheb = math.max(math.abs(dx), math.abs(dy))
					if cheb > 0 then
						local d2 = dx * dx + dy * dy
						local life = (type(e.life) == "number") and e.life or math.huge
						local uid = (type(e.uid) == "number") and e.uid or math.huge
						local better = false
						if cheb < best_cheb then better = true
						elseif cheb == best_cheb then
							if d2 < best_d2 then better = true
							elseif d2 == best_d2 then
								if life < best_life then better = true
								elseif life == best_life and uid < best_uid then better = true end
							end
						end
						if better then
							best_e, best_cheb, best_d2, best_life, best_uid = e, cheb, d2, life, uid
						end
					end
				end
			end
		end
	end
	if not best_e then return nil, nil end
	return best_e, best_cheb
end

local ARROW_SECTOR = {
	[0] = { glyph = "→", fallback = ">" },
	[1] = { glyph = "↘", fallback = "v" },
	[2] = { glyph = "↓", fallback = "v" },
	[3] = { glyph = "↙", fallback = "v" },
	[4] = { glyph = "←", fallback = "<" },
	[5] = { glyph = "↖", fallback = "^" },
	[6] = { glyph = "↑", fallback = "^" },
	[7] = { glyph = "↗", fallback = "^" },
}

local function gridDistance(x1, y1, x2, y2)
	if not (x1 and y1 and x2 and y2) then return nil end
	if type(core) == "table" and core.fov and core.fov.distance then
		return core.fov.distance(x1, y1, x2, y2)
	end
	return math.max(math.abs(x1 - x2), math.abs(y1 - y2))
end

--- Compute targeting aim screen point offset above the finger.
-- Smoothly decays the upward offset toward 0 near safe.y instead of abruptly jumping 2*dp(44).
-- Pure helper for unit testing.
function _M.computeTargetingAimPoint(fx, fy, safe, dp)
	dp = dp or (util and util.dp) or function(v) return v end
	local offset = math.floor(dp(44))
	local sx = math.floor((safe and safe.x) or 0)
	local sy = math.floor((safe and safe.y) or 0)
	local sw = math.max(1, math.floor((safe and safe.w) or 1280))
	local sh = math.max(1, math.floor((safe and safe.h) or 720))
	local y_in = fy or sy
	local dist_top = math.max(0, y_in - sy)
	local decay_zone = math.max(1, offset * 2)
	local eff_offset = (dist_top < decay_zone)
		and math.floor(offset * (dist_top / decay_zone) + 0.5)
		or offset
	local aim_x = util.bound(fx or sx, sx, sx + sw - 1)
	local aim_y = util.bound(y_in - eff_offset, sy, sy + sh - 1)
	return aim_x, aim_y
end

--- Compose targeting banner text; omits static filler on narrow banners and prioritizes warnings & multi-stage msg.
function _M.formatTargetingBannerText(info, ir_w, dp, font)
	if not info then return "" end
	dp = dp or (util and util.dp) or function(v) return v end
	local is_narrow = (type(ir_w) == "number") and (ir_w < math.max(360, math.floor(dp(420))))
	local text_parts = {}
	local function add(value)
		if value and value ~= "" then text_parts[#text_parts + 1] = value end
	end
	local compact = info.risk_text and is_narrow
	add(truncateUtf8(info.stage_msg, compact and 6 or 18, 54))
	add(compact and info.risk_text or info.warning_text)
	if not compact then add(info.visibility_text) end
	if info.valid then
		if info.tap_armed then
			add(mobileLabel("Tap same tile again"))
		elseif is_narrow then
			add(mobileLabel("Tap or CAST"))
		else
			add(mobileLabel("Preselected · Tap tile or CAST"))
		end
		if not is_narrow and game and game.isMobileMeleeInstantDirTarget and game:isMobileMeleeInstantDirTarget() then
			add(mobileLabel("Direction to strike"))
		end
	end
	if not is_narrow then
		local function detail(value)
			if not value or value == "" then return end
			-- Optional details must never force a smaller warning or action.
			if info.risk_text and not (font and font.size and ir_w and
				font:size(table.concat(text_parts, " · ").." · "..value) <= ir_w - 4) then return end
			add(value)
		end
		detail(truncateUtf8(info.target_name, 12, 36))
		detail(truncateUtf8(info.skill_name, 12, 36))
		detail(info.range_text)
	end
	return table.concat(text_parts, " · ")
end

-- Keep the risk and next action legible even with a large label font.
-- Measure before requesting textures. Only the selected text is rasterized.
function _M:_drawTargetingText(info, text, rect, r, g, b)
	local font = self._label_font
	local w = rect.w - 12
	local function fits(s)
		local width, height = font:size(s)
		return width <= w-4 or (height or rect.h) * (w-4) >= width * 15
	end
	if info.risk_text and font and font.size and not fits(text) then
		local risk = (info.ally_count or 0) > 0 and mobileLabel(info.self_hit and "Risk: %d allies + self" or "Risk: %d allies"):format(info.ally_count)
			or mobileLabel("May hit self")
		local action = mobileLabel(info.tap_armed and "Tap again" or "Tap or CAST")
		local stage = info.stage_msg and truncateUtf8(info.stage_msg,4,12).." " or ""
		text = stage..risk.." "..action
		if not fits(text) then
			if not fits(risk) and info.ally_count and info.ally_count > 0 then
				risk = mobileLabel(info.self_hit and "Allies %d + me!" or "Allies %d!"):format(info.ally_count)
			end
			if not fits(stage..action) then
				stage = info.stage_msg and truncateUtf8(info.stage_msg,2,6).." " or ""
			end
			local h = math.floor(rect.h/2)
			self:_drawCenteredText(risk, rect.x+6, rect.y, w, h, false, r,g,b,1)
			self:_drawCenteredText(stage..action, rect.x+6, rect.y+h, w, rect.h-h, false, r,g,b,1)
			return
		end
	end
	self:_drawCenteredText(text, rect.x+6, rect.y+1, w, rect.h-2, false, r,g,b,1)
end

local safeAoEBlockPath

local function activeTargetAction(player, target)
	if not (target and player and game and game.uiset and game.target == target and game.player == player) then return end
	local ctx = game.uiset._targeting_talent
	if ctx and ctx.player == player and ctx.stage == target.target_type and ctx.session == game._target_session_id
		and ctx.co == game.target_co and game.key == game.targetmode_key
		and player:getCurrentTalent() == ctx.id and player:getCurrentTalentModeLast() == "active" then
		return ctx
	end
end

local function projection(player, map, target, frame)
	if not (player and target and target.target_type and target.target and map and map.isBound and core and core.fov) then return end
	local ui = game and game.target == target and game.uiset or nil
	local ctx = activeTargetAction(player, target)
	return require("mod.class.uiset.MobileProjection").get(ui, _M, player, map, target, ctx and ctx.talent, frame)
end

local function isDefaultTargetBlockPath(fn)
	if fn == nil then return true end
	local Target = package.loaded["engine.Target"]
	if not Target then
		local ok_t, mod_t = pcall(require, "engine.Target")
		if ok_t then Target = mod_t end
	end
	local def_bp = Target and Target.defaults and Target.defaults.block_path
	return def_bp ~= nil and fn == def_bp
end

--- Evaluate current engine target for the targeting HUD bar and CAST enabled state.
-- The selection stays authoritative even when the advisory path stops early.
function _M.evaluateTarget(player, level, target_obj, frame_plan)
	local map = level and level.map
	local tt = (target_obj and target_obj.target_type) or {}
	local t = (target_obj and target_obj.target) or {}
	local tx, ty = t.x, t.y

	local skill_name
	if tt.talent then
		if player and player.getTalentDisplayName then
			skill_name = tostring(player:getTalentDisplayName(tt.talent))
		elseif tt.talent.name then
			skill_name = tostring(tt.talent.name)
		end
	elseif tt.__name then
		skill_name = tostring(tt.__name)
	elseif game and type(game.target_warning) == "string" then
		skill_name = game.target_warning
	else
		local ctx = activeTargetAction(player, target_obj)
		if ctx then skill_name = ctx.name end
	end
	if not skill_name or skill_name == "" then
		skill_name = mobileLabel("Target", "目标")
	else
		skill_name = skill_name:gsub("#[^#]*#", "")
	end

	local tile_seen = (tx and ty) and (not map or not map.seens or map.seens(tx, ty)) and true or false
	if tt.mobile_allow_out_of_range and not (map and map.seens) then tile_seen = false end
	local entity = nil
	if tt.mobile_allow_out_of_range and player and t.entity == player and tx == player.x and ty == player.y then
		entity = player
	elseif tile_seen then
		entity = t.entity
		local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
		local map_callable = (type(map) == "function") or (mt and mt.__call)
		if not entity and map and tx and ty and map_callable then
			entity = map(tx, ty, Map.ACTOR)
		end
		if entity then
			local ok_vis = (type(entity) == "table") and (not entity.dead)
				and (entity.x == tx and entity.y == ty)
			if ok_vis and map and map_callable and Map and Map.ACTOR and map(tx, ty, Map.ACTOR) ~= entity then
				ok_vis = false
			end
			if ok_vis and map and map.seens and not map.seens(tx, ty) then
				ok_vis = false
			end
			if ok_vis and not _M.isActorVisibleSafe(player, map, entity) then
				ok_vis = false
			end
			if not ok_vis then
				entity = nil
			end
		end
	end

	local start_x = tt.start_x or tt.x or (tt.source_actor and tt.source_actor.x) or (player and player.x)
	local start_y = tt.start_y or tt.y or (tt.source_actor and tt.source_actor.y) or (player and player.y)
	local dist = gridDistance(start_x, start_y, tx, ty)
	local dist_int = dist and math.floor(dist + 0.5) or nil

	local ttype = tt.type
	local aoe_r = math.max(
		(type(tt.radius) == "number" and tt.radius or 0),
		(type(tt.cone) == "number" and tt.cone or 0),
		(type(tt.widebeam) == "number" and tt.widebeam or 0),
		(type(tt.wall) == "number" and tt.wall or 0)
	)
	local is_self_aoe_type = (ttype == "cone" or ttype == "ball" or ttype == "widebeam" or ttype == "wall" or ttype == "doublecone")
	local is_directional_aoe = (tt.cone and tt.cone > 0) or (tt.widebeam and tt.widebeam > 0) or (tt.wall and tt.wall > 0)
		or (is_self_aoe_type and aoe_r > 0 and (tt.range == nil or tt.range == 0))
	local check_range = tt.range
	if tt.range == 0 then
		if (is_self_aoe_type or (tt.cone and tt.cone > 0) or (tt.widebeam and tt.widebeam > 0) or (tt.wall and tt.wall > 0)) and aoe_r > 0 then
			check_range = aoe_r
		else
			check_range = 0
		end
	elseif tt.range == nil and is_directional_aoe and aoe_r > 0 then
		check_range = aoe_r
	end
	-- Party orders assign a destination, not a projectile with a maximum range.
	if tt.mobile_allow_out_of_range and tt.range ~= 0 then check_range = nil end
	local display_range = check_range

	local warnings = {}
	local risk_text, ally_count, self_hit, retreat
	local visibility_text, aim_state
	local valid = true
	if not tx or not ty then
		valid = false
		warnings[#warnings + 1] = mobileLabel("[NO TARGET]", "[无目标]")
	elseif map and map.isBound and not map:isBound(tx, ty) then
		valid = false
		warnings[#warnings + 1] = mobileLabel("[OUT OF RANGE]", "[射程外]")
	else
		-- Explicit confirmation matches desktop. Skills decide how to handle
		-- range, while the warning still prevents automatic melee confirmation.
		if not tt.no_restrict and not tt.mobile_allow_out_of_range and check_range ~= nil and dist and dist > check_range then
			aim_state = "red"
			warnings[#warnings + 1] = mobileLabel("[OUT OF RANGE]", "[射程外]")
		end
		-- Target.block_path, ActorProject and Party.giveOrder own the actual
		-- knowledge, minimum range and visible actor rules after submission.
		if not tt.no_restrict and tt.min_range and dist and dist < tt.min_range then
			aim_state = "red"
			warnings[#warnings + 1] = mobileLabel("[TOO CLOSE]", "[过近]")
		end
		if not tile_seen then
			visibility_text = mobileLabel("[OUT OF SIGHT]")
		end
		local plan = frame_plan or projection(player, map, target_obj)
		if plan then
			retreat = plan.retreat
			aim_state = aim_state or plan.aim_state
			if plan.blocked then warnings[#warnings + 1] = mobileLabel("[BLOCKED]") end
			ally_count, self_hit = #plan.friends, plan.self_hit
			local first_risk = #warnings + 1
			if #plan.friends > 0 then
				warnings[#warnings + 1] = mobileLabel("May affect allies: %d"):format(#plan.friends)
			end
			if plan.self_hit then warnings[#warnings + 1] = mobileLabel("May hit self") end
			if #warnings >= first_risk then risk_text = table.concat(warnings, " ", first_risk) end
		end
	end

	local target_name
	if entity then
		if type(entity.getName) == "function" then
			target_name = tostring(entity:getName())
		elseif type(entity.name) == "string" and entity.name ~= "" then
			target_name = tostring((_t and _t(entity.name, "entity name")) or entity.name)
		else
			target_name = mobileLabel("Unknown", "未知")
		end
	elseif tx and ty then
		local tile_known = map and (((map.seens and map.seens(tx, ty)) or (map.remembers and map.remembers(tx, ty))) and true or false)
		if tile_known then
			local gname = nil
			local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
			local map_callable = (type(map) == "function") or (mt and mt.__call)
			if map_callable and Map and Map.TERRAIN then
				local grid = map(tx, ty, Map.TERRAIN)
				if type(grid) == "table" then
					if type(grid.getName) == "function" then
						gname = grid:getName()
					elseif type(grid.name) == "string" and grid.name ~= "" then
						gname = (_t and _t(grid.name, "entity name")) or grid.name
					end
				end
			end
			if (type(gname) ~= "string" or gname == "") and map.checkEntity and Map and Map.TERRAIN then
				local raw_gname = map:checkEntity(tx, ty, Map.TERRAIN, "name")
				if type(raw_gname) == "string" and raw_gname ~= "" then
					gname = (_t and _t(raw_gname, "entity name")) or raw_gname
				end
			end
			if type(gname) == "string" and gname ~= "" then
				if gname == "exit to the worldmap" then
					gname = mobileLabel("exit to the worldmap", "前往世界地图的出口")
				end
				target_name = gname
			end
		end
		target_name = target_name or ("(%d, %d)"):format(tx, ty)
	else
		target_name = mobileLabel("No target", "无目标")
	end
	target_name = target_name:gsub("#[^#]*#", "")

	local parts = { target_name }
	local range_lbl = isZhLocale() and "射程" or "Range"
	local range_text = nil
	if dist_int and display_range then
		range_text = ("%s %d/%d"):format(range_lbl, dist_int, math.floor(display_range))
		parts[#parts + 1] = range_text
	elseif dist_int then
		range_text = ("%s %d"):format(range_lbl, dist_int)
		parts[#parts + 1] = range_text
	end
	local life, max_life, reaction = nil, nil, nil
	if entity and type(entity.life) == "number" and type(entity.max_life) == "number" and entity.max_life > 0 then
		life = entity.life
		max_life = entity.max_life
		parts[#parts + 1] = mobileLabel("HP %d/%d", "生命 %d/%d"):format(math.floor(entity.life), math.floor(entity.max_life))
		if player and entity ~= player and player.reactionToward then
			local r = player:reactionToward(entity)
			reaction = (r < 0) and "hostile" or ((r == 0) and "neutral" or "friendly")
		else
			reaction = "friendly"
		end
	end

	local stage_msg = nil
	if retreat then
		stage_msg = mobileLabel("Straight away from target")
	elseif type(tt.msg) == "string" and tt.msg ~= "" then
		stage_msg = tt.msg:gsub("#[^#]*#", "")
	end

	return {
		skill_name = skill_name,
		stage_msg = stage_msg,
		target_name = target_name,
		summary = table.concat(parts, " · "),
		range_text = range_text,
		life = life,
		max_life = max_life,
		reaction = reaction,
		-- Only safety warnings inhibit instant directional melee.
		visibility_text = visibility_text,
		aim_state = aim_state,
		risk_text = risk_text, ally_count = ally_count, self_hit = self_hit,
		warnings = warnings,
		warning_text = #warnings > 0 and table.concat(warnings, " ") or nil,
		valid = valid,
		dist = dist_int,
		range = display_range,
		entity = entity,
		x = tx,
		y = ty,
	}
end

--- Return discrete zoom factors yielding integer logical tile sizes (always includes 1.0 fallback).
function _M.getZoomSteps(tile_w, tile_h)
	local tw = (type(tile_w) == "number" and tile_w > 0) and tile_w or 64
	local th = (type(tile_h) == "number" and tile_h > 0) and tile_h or tw
	local steps = {}
	for i = 1, #DEFAULT_ZOOM_STEPS do
		local z = DEFAULT_ZOOM_STEPS[i]
		local ztw = tw * z
		local zth = th * z
		if math.abs(ztw - math.floor(ztw + 0.5)) < 1e-6 and math.abs(zth - math.floor(zth + 0.5)) < 1e-6 then
			steps[#steps + 1] = z
		end
	end
	if #steps == 0 then
		steps[1] = 1.0
	end
	return steps
end

--- Snap a numeric zoom value to the closest discrete step and return (zoom, index).
function _M.snapZoomStep(zoom, steps)
	steps = steps or DEFAULT_ZOOM_STEPS
	if #steps == 0 then return 1.0, 1 end
	local z = isFiniteNumber(zoom) and zoom or 1.0
	local best_i, best_d = 1, math.huge
	for i = 1, #steps do
		local d = math.abs(steps[i] - z)
		if d < best_d - 1e-9 then
			best_d = d
			best_i = i
		end
	end
	return steps[best_i], best_i
end

--- Return true when the map viewport is offset more than 1 tile from the player's centered view.
function _M.isMapPannedFromPlayer(player, map)
	if not (player and player.x and player.y and map and map.viewport) then return false end
	local mw = map.viewport.mwidth or 0
	local mh = map.viewport.mheight or 0
	if mw <= 0 or mh <= 0 then return false end
	local pad4 = map.viewport_padding_4 or 0
	local pad6 = map.viewport_padding_6 or 0
	local pad8 = map.viewport_padding_8 or 0
	local pad2 = map.viewport_padding_2 or 0
	local cx = player.x - math.floor(mw / 2)
	local cy = player.y - math.floor(mh / 2)
	local map_w = map.w or mw
	local map_h = map.h or mh
	if cx < -pad4 then cx = -pad4 end
	if cy < -pad8 then cy = -pad8 end
	if cx > map_w - mw + pad6 then cx = map_w - mw + pad6 end
	if cy > map_h - mh + pad2 then cy = map_h - mh + pad2 end
	if map_w + pad4 + pad6 < mw then cx = math.floor((map_w - mw) / 2) end
	if map_h + pad8 + pad2 < mh then cy = math.floor((map_h - mh) / 2) end
	local mx = map.mx or cx
	local my = map.my or cy
	return math.abs(mx - cx) > 1 or math.abs(my - cy) > 1
end

local function readEntityAttr(ent, prop)
	if not ent then return nil end
	if type(ent.attr) == "function" then
		return ent:attr(prop)
	end
	local v = ent[prop]
	if v and v ~= 0 then return v end
	return nil
end

--- Safe cached actor visibility check with zero extra stealth/invis RNG calls.
-- Requires map.seens(e.x, e.y); consults player.can_see_cache when present and follows
-- exact Actor:canSeeNoCache() deterministic ordering (ESP -> Shadow Senses -> blind ->
-- concealment distance -> conservative false on uncached invisible/stealth) for real actors
-- even when can_see_cache is nil (e.g. right after load). Falls back to player:canSee(e)
-- only for lightweight test mocks that lack can_see_cache and canSeeNoCache.
function _M.isActorVisibleSafe(player, map, e)
	if not (e and e.x and e.y) then return false end
	if map and map.seens and not map.seens(e.x, e.y) then return false end
	if not player or e == player then return true end

	local has_cache = (type(player.can_see_cache) == "table")
	if has_cache then
		local ca = player.can_see_cache[e]
		local slot = ca and ca["nil/nil"]
		if type(slot) == "table" then
			return slot[1] and true or false
		end
	end

	local is_real_actor = has_cache or (type(player.canSeeNoCache) == "function")
	if is_real_actor or type(player.canSee) ~= "function" then
		-- 1. ESP check FIRST (matches Actor:canSeeNoCache lines 7524-7539; precedes blind/stealth/invis)
		if e.__is_actor then
			if player.esp_all and player.esp_all > 0 then return true end
			if type(player.esp) == "table" then
				local t = tostring(rawget(e, "type") or "???")
				local st = tostring(rawget(e, "subtype") or "???")
				if (player.esp[t] and player.esp[t] > 0) or (player.esp[t .. "/" .. st] and player.esp[t .. "/" .. st] > 0) then
					return true
				end
			end
		end

		-- 2. Shadow Senses (deterministic in Actor:canSeeNoCache lines 7541-7543)
		if e.is_doomed_shadow and type(player.knowTalent) == "function" and player.T_SHADOW_SENSES and player:knowTalent(player.T_SHADOW_SENSES) then
			return true
		end

		-- 3. Blindness (Actor:canSeeNoCache lines 7546-7549)
		if readEntityAttr(player, "blind") then
			return false
		end

		-- 4. Concealment deterministic distance check (Actor:canSeeNoCache lines 7552-7557)
		local conc = readEntityAttr(e, "concealment")
		if type(conc) == "number" and player.x and player.y then
			local dist = gridDistance(player.x, player.y, e.x, e.y)
			if dist and dist > conc then
				return false
			end
		end

		-- 5. Uncached invisible / stealth require rng.percent in canSeeNoCache -> conservative false (0 RNG)
		if readEntityAttr(e, "invisible") or readEntityAttr(e, "stealth") then
			return false
		end

		-- 6. Plain visible actor on a seen tile
		return true
	end

	return player:canSee(e) and true or false
end

local function getMapZoomedTileSize(map)
	if not map then return 64, 64 end
	if type(map.getZoomedTileSize) == "function" then
		local ztw, zth = map:getZoomedTileSize()
		if type(ztw) == "number" and ztw > 0 and type(zth) == "number" and zth > 0 then
			return ztw, zth
		end
	end
	local z = (type(map.zoom) == "number" and map.zoom > 0) and map.zoom or 1
	local tw = (type(map.tile_w) == "number" and map.tile_w > 0) and map.tile_w or 64
	local th = (type(map.tile_h) == "number" and map.tile_h > 0) and map.tile_h or tw
	return math.max(1, tw * z), math.max(1, th * z)
end

local function clampMapScroll(map, mx, my)
	if not (map and map.viewport) then return mx, my end
	local mw = map.viewport.mwidth or 0
	local mh = map.viewport.mheight or 0
	if mw <= 0 or mh <= 0 then return mx, my end
	local map_w = map.w or mw
	local map_h = map.h or mh
	local pad4 = map.viewport_padding_4 or 0
	local pad6 = map.viewport_padding_6 or 0
	local pad8 = map.viewport_padding_8 or 0
	local pad2 = map.viewport_padding_2 or 0
	if map_w + pad4 + pad6 < mw then
		mx = math.floor((map_w - mw) / 2)
	else
		if mx < -pad4 then mx = -pad4 end
		if mx > map_w - mw + pad6 then mx = map_w - mw + pad6 end
	end
	if map_h + pad8 + pad2 < mh then
		my = math.floor((map_h - mh) / 2)
	else
		if my < -pad8 then my = -pad8 end
		if my > map_h - mh + pad2 then my = map_h - mh + pad2 end
	end
	return math.floor(mx), math.floor(my)
end

--- Compute unobstructed map tile rectangle relative to (map.mx, map.my).
-- Sidebar mode never double-subtracts rails; floating mode accounts for HUD obstacles with minimum floors.
function _M.computeTargetSafeTileRect(map, layout)
	local vp = map and map.viewport
	local mw = math.max(1, math.floor((vp and vp.mwidth) or 15))
	local mh = math.max(1, math.floor((vp and vp.mheight) or 11))
	local left_pad, right_pad, top_pad, bottom_pad = 1, 1, 1, 1

	if layout and layout.is_sidebar then
		left_pad = (mw >= 3) and 1 or 0
		right_pad = (mw >= 3) and 1 or 0
		top_pad = (mh >= 3) and 1 or 0
		bottom_pad = (mh >= 3) and 1 or 0
		local info_r = layout.targeting and layout.targeting.info_rect
		if mh >= 3 and info_r and info_r.h and info_r.h > 0 then
			local _, zth = getMapZoomedTileSize(map)
			local need_pad = math.max(1, math.ceil((info_r.h + (layout.gap or 6)) / math.max(1, zth)))
			local min_vis_h = math.min(mh, math.max(3, math.floor(mh * 0.45)))
			local max_bot = math.max(0, mh - min_vis_h - top_pad)
			bottom_pad = math.min(need_pad, max_bot)
		end
	elseif layout then
		local ztw, zth = getMapZoomedTileSize(map)
		local vx = (map and map.display_x) or 0
		local vy = (map and map.display_y) or 0
		local vw = (vp and vp.width and vp.width > 0) and vp.width or (mw * ztw)
		local vh = (vp and vp.height and vp.height > 0) and vp.height or (mh * zth)
		local vx2 = vx + vw
		local vy2 = vy + vh

		local left_px, right_px, top_px, bottom_px = 0, 0, 0, 0
		local info_r = layout.targeting and layout.targeting.info_rect
		local safe_mid_y = (layout.safe and layout.safe.y and layout.safe.h)
			and (layout.safe.y + layout.safe.h * 0.5)
			or (vy + vh * 0.5)
		if info_r and info_r.y and info_r.h and info_r.h > 0 then
			if info_r.dock == "bottom" or info_r.y >= safe_mid_y then
				bottom_px = math.max(bottom_px, vy2 - info_r.y)
				if layout.safe and layout.safe.y then
					top_px = math.max(top_px, (layout.safe.y - vy) + 32)
				end
			else
				top_px = math.max(top_px, (info_r.y + info_r.h) - vy)
			end
		elseif layout.safe and layout.safe.y then
			top_px = math.max(top_px, (layout.safe.y - vy) + 32)
		end

		local bot_top_y = vy2
		local b1 = layout.bl_rect
		local b2 = layout.targeting and layout.targeting.block_rect
		local b3 = layout.br_rect
		if b1 and b1.y and b1.h and b1.h > 0 and b1.y < bot_top_y then bot_top_y = b1.y end
		if b2 and b2.y and b2.h and b2.h > 0 and b2.y < bot_top_y then bot_top_y = b2.y end
		if b3 and b3.y and b3.h and b3.h > 0 and b3.y < bot_top_y then bot_top_y = b3.y end
		if bot_top_y < vy2 then
			bottom_px = math.max(bottom_px, vy2 - bot_top_y)
		end

		if layout.safe then
			if layout.safe.x and layout.safe.x > vx then
				left_px = math.max(left_px, layout.safe.x - vx)
			end
			if layout.safe.x and layout.safe.w and (layout.safe.x + layout.safe.w) < vx2 then
				right_px = math.max(right_px, vx2 - (layout.safe.x + layout.safe.w))
			end
		end

		local tl, tr, bl = layout.tl_rect, layout.tr_rect, layout.bl_rect
		local br_r = (layout.targeting and layout.targeting.block_rect) or layout.br_rect
		if layout.handedness == "left" then tl, tr, bl, br_r = tr, tl, br_r, bl end
		local tl_w = tl and tl.x and tl.w and math.max(0, tl.x + tl.w - vx) or 0
		local bl_w = bl and bl.x and bl.w and math.max(0, bl.x + bl.w - vx) or 0
		local tr_w = tr and tr.x and math.max(0, vx2 - tr.x) or 0
		local br_w = (br_r and br_r.x) and math.max(0, vx2 - br_r.x) or 0
		if tl_w > 0 and bl_w > 0 then
			left_px = math.max(left_px, math.min(tl_w, bl_w))
		end
		if tr_w > 0 and br_w > 0 then
			right_px = math.max(right_px, math.min(tr_w, br_w))
		end

		left_pad = math.max(1, math.ceil(left_px / ztw))
		right_pad = math.max(1, math.ceil(right_px / ztw))
		top_pad = math.max(1, math.ceil(top_px / zth))
		bottom_pad = math.max(1, math.ceil(bottom_px / zth))

		local min_vis_w = math.min(mw, math.max(3, math.floor(mw * 0.5)))
		local min_vis_h = math.min(mh, math.max(3, math.floor(mh * 0.45)))
		local max_pad_x = math.max(0, mw - min_vis_w)
		if left_pad + right_pad > max_pad_x then
			local sum = left_pad + right_pad
			left_pad = math.floor(max_pad_x * (left_pad / sum))
			right_pad = max_pad_x - left_pad
		end
		local max_pad_y = math.max(0, mh - min_vis_h)
		if top_pad + bottom_pad > max_pad_y then
			local sum = top_pad + bottom_pad
			top_pad = math.floor(max_pad_y * (top_pad / sum))
			bottom_pad = max_pad_y - top_pad
		end
	else
		left_pad = (mw >= 3) and 1 or 0
		right_pad = (mw >= 3) and 1 or 0
		top_pad = (mh >= 3) and 1 or 0
		bottom_pad = (mh >= 3) and 1 or 0
	end

	local vis_w = math.max(1, mw - left_pad - right_pad)
	local vis_h = math.max(1, mh - top_pad - bottom_pad)
	local vis_cx = left_pad + math.floor(vis_w / 2)
	local vis_cy = top_pad + math.floor(vis_h / 2)
	return {
		mw = mw,
		mh = mh,
		left_pad = left_pad,
		right_pad = right_pad,
		top_pad = top_pad,
		bottom_pad = bottom_pad,
		vis_w = vis_w,
		vis_h = vis_h,
		vis_cx = vis_cx,
		vis_cy = vis_cy,
	}
end

function _M.isTileInViewport(tx, ty, map)
	if not (tx and ty and map and map.viewport) then return false end
	local mx = map.mx or 0
	local my = map.my or 0
	local mw = map.viewport.mwidth or 0
	local mh = map.viewport.mheight or 0
	if mw <= 0 or mh <= 0 then return false end
	return tx >= mx and tx < mx + mw and ty >= my and ty < my + mh
end

function _M.isTileInSafeRect(tx, ty, map, safe_rect, margin)
	if not (tx and ty and map) then return false end
	local sr = safe_rect or _M.computeTargetSafeTileRect(map, nil)
	local mx = map.mx or 0
	local my = map.my or 0
	local m = (type(margin) == "number" and margin > 0) and math.floor(margin) or 0
	local eff_mx = math.min(m, math.max(0, math.floor((sr.vis_w - 1) / 2)))
	local eff_my = math.min(m, math.max(0, math.floor((sr.vis_h - 1) / 2)))
	local x1 = mx + sr.left_pad + eff_mx
	local x2 = mx + sr.left_pad + sr.vis_w - 1 - eff_mx
	local y1 = my + sr.top_pad + eff_my
	local y2 = my + sr.top_pad + sr.vis_h - 1 - eff_my
	return tx >= x1 and tx <= x2 and ty >= y1 and ty <= y2
end

--- Compute single-step target framing camera scroll (mx, my). Pure function.
function _M.computeTargetCameraScroll(map, player, tx, ty, safe_rect, opts)
	local cur_mx = (map and map.mx) or 0
	local cur_my = (map and map.my) or 0
	if not (map and map.viewport and tx and ty) then
		return cur_mx, cur_my
	end
	local sr = safe_rect or _M.computeTargetSafeTileRect(map, opts and opts.layout)
	local px = player and player.x
	local py = player and player.y

	-- Rule 1: Zero-jitter no-op when both player and target are already safely inside safe_rect
	if px and py
		and _M.isTileInSafeRect(px, py, map, sr, 1)
		and _M.isTileInSafeRect(tx, ty, map, sr, 1) then
		return cur_mx, cur_my
	end

	-- Rule 2: Dual-fit (minimal clamp pan if close, centered midpoint if far jump)
	if px and py
		and math.abs(tx - px) <= math.max(0, sr.vis_w - 2)
		and math.abs(ty - py) <= math.max(0, sr.vis_h - 2) then
		local m_x = (math.abs(tx - px) <= sr.vis_w - 3 and sr.vis_w >= 5) and 1 or 0
		local m_y = (math.abs(ty - py) <= sr.vis_h - 3 and sr.vis_h >= 5) and 1 or 0
		local mx_lo = math.max(px, tx) - (sr.left_pad + sr.vis_w - 1 - m_x)
		local mx_hi = math.min(px, tx) - (sr.left_pad + m_x)
		local my_lo = math.max(py, ty) - (sr.top_pad + sr.vis_h - 1 - m_y)
		local my_hi = math.min(py, ty) - (sr.top_pad + m_y)
		local dx_box = (cur_mx < mx_lo) and (mx_lo - cur_mx) or ((cur_mx > mx_hi) and (cur_mx - mx_hi) or 0)
		local dy_box = (cur_my < my_lo) and (my_lo - cur_my) or ((cur_my > my_hi) and (cur_my - my_hi) or 0)
		local dist_box = math.max(dx_box, dy_box)
		local far_thresh = math.max(sr.vis_w, sr.vis_h) * 0.5
		local want_mx, want_my
		if dist_box <= far_thresh then
			want_mx = util.bound(cur_mx, mx_lo, mx_hi)
			want_my = util.bound(cur_my, my_lo, my_hi)
		else
			want_mx = math.floor((mx_lo + mx_hi) * 0.5 + 0.5)
			want_my = math.floor((my_lo + my_hi) * 0.5 + 0.5)
		end
		return clampMapScroll(map, want_mx, want_my)
	end

	-- Rule 3: Target-primary framing with bounded player-direction bias
	local keep_x = math.min(2, math.max(0, math.floor((sr.vis_w - 1) / 2)))
	local keep_y = math.min(2, math.max(0, math.floor((sr.vis_h - 1) / 2)))
	local min_mx_t = tx - (sr.left_pad + sr.vis_w - 1 - keep_x)
	local max_mx_t = tx - (sr.left_pad + keep_x)
	local min_my_t = ty - (sr.top_pad + sr.vis_h - 1 - keep_y)
	local max_my_t = ty - (sr.top_pad + keep_y)
	local want_mx = tx - sr.vis_cx
	local want_my = ty - sr.vis_cy
	if px and py then
		local max_bx = math.floor(sr.vis_w * 0.2)
		local max_by = math.floor(sr.vis_h * 0.2)
		local bx = util.bound(math.floor((px - tx) * 0.25), -max_bx, max_bx)
		local by = util.bound(math.floor((py - ty) * 0.25), -max_by, max_by)
		want_mx = util.bound(want_mx + bx, min_mx_t, max_mx_t)
		want_my = util.bound(want_my + by, min_my_t, max_my_t)
	end
	return clampMapScroll(map, want_mx, want_my)
end

--- Compute safe-area clamped edge indicators for visible hostile actors outside safe_area.
-- When avoid_rects is provided, pushes badges outside HUD rectangles while keeping them inside safe_area.
local function indicatorHostiles(player, level)
	local list = {}
	if not (player and level and level.map and level.entities) then return list end
	local map = level.map
	for _, e in pairs(level.entities) do
		if type(e) == "table" and e ~= player and e.__is_actor and not e.dead and e.x and e.y
			and player.reactionToward and player:reactionToward(e) < 0
			and (not map.seens or map.seens(e.x, e.y)) and (not player.canSee or player:canSee(e)) then
			list[#list+1] = e
		end
	end
	return list
end

function _M.computeOffscreenIndicators(player, level, safe, dp, avoid_rects, hostiles)
	local out = {}
	if not (player and level and level.entities and level.map and safe) then return out end
	local map = level.map
	local tile_to_screen = map.getDisplayedTileToScreen or map.getTileToScreen
	if not tile_to_screen then return out end
	dp = dp or (util and util.dp) or function(v) return v end
	local sx = math.floor(safe.x or 0)
	local sy = math.floor(safe.y or 0)
	local sw = math.max(32, math.floor(safe.w or 1280))
	local sh = math.max(32, math.floor(safe.h or 720))
	local badge = math.max(24, math.min(38, math.floor(dp(20))))
	local half = badge * 0.5
	local cx, cy = sx + sw * 0.5, sy + sh * 0.5
	local min_x, max_x = sx + half, sx + sw - half
	local min_y, max_y = sy + half, sy + sh - half

	for _, e in ipairs(hostiles or indicatorHostiles(player, level)) do
		if not e.dead and e.x and e.y and (not level.hasEntity or level:hasEntity(e)) then
			local ex, ey = tile_to_screen(map, e.x, e.y, true)
			if ex and ey and (ex < sx or ex > sx + sw or ey < sy or ey > sy + sh) then
				local dx, dy = ex - cx, ey - cy
				local tx_s = (dx > 0) and ((max_x - cx) / dx) or ((dx < 0) and ((min_x - cx) / dx) or math.huge)
				local ty_s = (dy > 0) and ((max_y - cy) / dy) or ((dy < 0) and ((min_y - cy) / dy) or math.huge)
				local t = math.min(tx_s, ty_s)
				if t ~= t or t == math.huge then t = 0 end
				local ix = util.bound(math.floor(cx + dx * t - half + 0.5), sx, sx + sw - badge)
				local iy = util.bound(math.floor(cy + dy * t - half + 0.5), sy, sy + sh - badge)
				if avoid_rects then
					ix, iy = pushIndicatorOutsideRects(ix, iy, badge, sx, sy, sw, sh, avoid_rects, 2)
				end
				local ang = math.atan2(dy, dx)
				local sector = math.floor((ang + math.pi / 8) / (math.pi / 4)) % 8
				local arrow = ARROW_SECTOR[sector] or ARROW_SECTOR[0]
				local dist = (player.x and player.y) and ((e.x - player.x)^2 + (e.y - player.y)^2) or (dx*dx + dy*dy)
				out[#out + 1] = {
					x = ix,
					y = iy,
					w = badge,
					h = badge,
					glyph = arrow.glyph,
					fallback = arrow.fallback,
					dist = dist,
					entity = e,
				}
			end
		end
	end
	if #out > 12 then
		table.sort(out, function(a, b) return a.dist < b.dist end)
		for i = #out, 13, -1 do out[i] = nil end
	end
	return out
end

local _weak_town_stores_cache = setmetatable({}, { __mode = "k" })
local _weak_worldmap_goto_cache = setmetatable({}, { __mode = "k" })
local _weak_visible_hostile_cache = setmetatable({}, { __mode = "k" })

local function getScopedCache(opts, field, weak_map, level)
	local uiset = (opts and opts.uiset) or (game and game.uiset)
	if type(uiset) == "table" then
		local c = uiset[field]
		if not c then
			c = {}
			uiset[field] = c
		end
		return c, false
	end
	if level then
		local c = weak_map[level]
		if not c then
			c = {}
			weak_map[level] = c
		end
		return c, true
	end
	return {}, false
end

local function cacheMatchesLevel(cache, is_weak, level)
	return is_weak or cache.level == level
end

local function cacheSetLevel(cache, is_weak, level)
	if not is_weak then
		cache.level = level
	end
end

local function isTownZone(zone)
	if type(zone) ~= "table" or zone.wilderness then return false end
	if zone.town == true then return true end
	if type(zone.store_levels_by_restock) == "table" then return true end
	if type(zone.short_name) == "string" and zone.short_name:find("^town%-") ~= nil then return true end
	return false
end
_M.isTownZone = isTownZone

local function hasHostileOnLevel(player, level)
	if not (player and level) then return false end
	if type(player.spotHostiles) == "function" then
		local ok_sh, spotted = pcall(player.spotHostiles, player)
		if ok_sh and type(spotted) == "table" and #spotted > 0 then
			return true
		end
	end
	if type(level.entities) == "table" and type(player.reactionToward) == "function" then
		for _, e in pairs(level.entities) do
			if type(e) == "table" and e ~= player and not e.dead and (e.isActor or e.life ~= nil) then
				local ok_r, react = pcall(player.reactionToward, player, e)
				if ok_r and type(react) == "number" and react < 0 then
					return true
				end
			end
		end
	end
	return false
end
_M.hasHostileOnLevel = hasHostileOnLevel

local function isStoreHostileToPlayer(ent, player)
	if not (ent and player) then return false end
	local fac = ent.store_faction or ent.chat_faction
	if not fac then return false end
	if type(player.reactionToward) == "function" then
		local ok_r, react = pcall(player.reactionToward, player, { faction = fac })
		if ok_r and type(react) == "number" and react < 0 then
			return true
		end
	end
	local Faction = package.loaded["engine.Faction"]
	if not Faction then
		local ok_f, mod_f = pcall(require, "engine.Faction")
		if ok_f then Faction = mod_f end
	end
	if Faction and type(Faction.factionReaction) == "function" and player.faction then
		local ok_fr, react = pcall(Faction.factionReaction, Faction, player.faction, fac)
		if ok_fr and type(react) == "number" and react < 0 then
			return true
		end
	end
	return false
end

local function isValidTownStoreEntity(e, layer, player)
	if type(e) ~= "table" or type(e.store) ~= "table" or type(e.block_move) ~= "function" then return false end
	if isStoreHostileToPlayer(e, player) then return false end
	if layer == (Map and Map.ACTOR) then
		if e == player or e.dead then return false end
		if player and type(player.reactionToward) == "function" then
			local ok_r, react = pcall(player.reactionToward, player, e)
			if ok_r and type(react) == "number" and react < 0 then
				return false
			end
		end
		return true
	end
	return e.is_store == true
end

--- Collect all real town store entrances on the current peaceful town level.
-- Returns {} if not a town, if any hostile actor is alive/visible on the level, or if no stores exist.
function _M.collectPeacefulTownStores(player, level, opts)
	if not (player and level and level.map and game and isTownZone(game.zone)) then
		return (opts and opts.summary_only) and 0 or {}
	end
	local map = level.map
	local cur_turn = (game and game.turn) or 0
	local force_rescan = (opts and opts.force_rescan == true)
	local summary_only = (opts and opts.summary_only == true)
	local cache, is_weak = getScopedCache(opts, "_town_stores_cache", _weak_town_stores_cache, level)

	if not force_rescan and cacheMatchesLevel(cache, is_weak, level) and cache.map == map
		and cache.turn == cur_turn and cache.player == player then
		if cache.has_hostile then
			return summary_only and 0 or {}
		end
		if summary_only then
			return cache.count or 0
		end
		if cache.out then
			return cache.out
		end
	end

	local has_hostile = hasHostileOnLevel(player, level)
	if has_hostile then
		cacheSetLevel(cache, is_weak, level)
		cache.map = map
		cache.turn = cur_turn
		cache.player = player
		cache.has_hostile = true
		cache.count = 0
		cache.raw_list = nil
		cache.out = {}
		return summary_only and 0 or {}
	end

	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	local map_callable = (mt and mt.__call) ~= nil
	local trap_layer = Map and Map.TRAP
	local actor_layer = Map and Map.ACTOR
	local raw_list = {}
	if map_callable and type(map.w) == "number" and type(map.h) == "number" then
		local seen = {}
		for x = 0, map.w - 1 do
			for y = 0, map.h - 1 do
				if trap_layer then
					local trap = map(x, y, trap_layer)
					if trap and not seen[trap] and isValidTownStoreEntity(trap, trap_layer, player) then
						seen[trap] = true
						raw_list[#raw_list + 1] = { entity = trap, trap = trap, layer = trap_layer, x = x, y = y }
					end
				end
				if actor_layer then
					local act = map(x, y, actor_layer)
					if act and not seen[act] and isValidTownStoreEntity(act, actor_layer, player) then
						seen[act] = true
						raw_list[#raw_list + 1] = { entity = act, trap = act, layer = actor_layer, x = x, y = y }
					end
				end
			end
		end
	end

	cacheSetLevel(cache, is_weak, level)
	cache.map = map
	cache.turn = cur_turn
	cache.player = player
	cache.has_hostile = false
	cache.count = #raw_list
	cache.raw_list = raw_list
	cache.out = nil

	if summary_only then
		return cache.count
	end
	if #raw_list == 0 then
		cache.out = {}
		return cache.out
	end

	local out = {}
	for i = 1, #raw_list do
		local entry = raw_list[i]
		local ent = entry.entity
		local layer = entry.layer
		local still_present = ent and isValidTownStoreEntity(ent, layer, player)
			and (not map_callable or not layer or map(entry.x, entry.y, layer) == ent)
		if still_present then
			local name = (type(ent.getName) == "function" and ent:getName())
				or (type(ent.name) == "string" and _t and _t(ent.name, "entity name"))
				or ent.name or mobileLabel("Store", "商店")
			local cnt = nil
			local st = ent.store
			if type(st) == "table" then
				local inv = (type(st.getInven) == "function") and st:getInven("INVEN") or (type(st.inven) == "table" and st.inven[1]) or nil
				if type(inv) == "table" and (#inv > 0 or st.last_filled ~= nil) then
					cnt = #inv
				end
			end
			out[#out + 1] = { entity = ent, trap = ent, layer = layer, x = entry.x, y = entry.y, name = tostring(name), count = cnt }
		end
	end
	table.sort(out, function(a, b) return a.name < b.name end)
	cache.count = #out
	cache.out = out
	return out
end

local function hasVisibleHostiles(player)
	if not player then return false end
	if type(player.spotHostiles) == "function" then
		local ok_sh, spotted = pcall(player.spotHostiles, player)
		if ok_sh and type(spotted) == "table" and #spotted > 0 then
			return true
		end
	end
	return false
end

local function hasVisibleHostilesCached(player, level, opts)
	if not (player and level) then return false end
	local map = level.map
	local cur_turn = (game and game.turn) or 0
	local uiset = (opts and opts.uiset) or (game and game.uiset)
	if type(uiset) == "table" and type(uiset._smart_alert) == "table" then
		local sa = uiset._smart_alert
		if sa.player == player and sa.level == level and sa.map == map and sa.turn == cur_turn then
			return sa.hostile_now == true
		end
	end
	local cache, is_weak = getScopedCache(opts, "_visible_hostile_cache", _weak_visible_hostile_cache, level)
	if cacheMatchesLevel(cache, is_weak, level) and cache.map == map and cache.turn == cur_turn and cache.player == player then
		return cache.hostile == true
	end
	local hostile = hasVisibleHostiles(player)
	cacheSetLevel(cache, is_weak, level)
	cache.map = map
	cache.turn = cur_turn
	cache.player = player
	cache.hostile = hostile
	return hostile
end

local function isTileExplored(map, x, y)
	local seen = (map.seens and map.seens(x, y)) and true or false
	local rem = (map.remembers and map.remembers(x, y)) and true or false
	return seen or rem
end

local function buildWorldmapWalkableCheck(player, map)
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	local map_callable = (mt and mt.__call) ~= nil
	return function(x, y)
		-- Strictly restrict worldmap quick-travel to explored tiles (never traverse unexplored fog)
		if not isTileExplored(map, x, y) then return false end
		-- Major-2: Explicitly block deep sea / ocean (does_block_move=true + can_pass.pass_water)
		-- even for actors with pass_water=1, while keeping walkable RIVER (no does_block_move).
		if map_callable and Map and Map.TERRAIN then
			local grid = map(x, y, Map.TERRAIN)
			if type(grid) == "table" and grid.does_block_move
				and type(grid.can_pass) == "table" and grid.can_pass.pass_water then
				return false
			end
		end
		if map_callable and Map and Map.TRAP then
			local trap = map(x, y, Map.TRAP)
			if trap and type(trap.knownBy) == "function" and trap:knownBy(player)
				and type(trap.canTrigger) == "function" and trap:canTrigger(x, y, player, true) then
				return false
			end
		end
		if player and type(player.attr) == "function" and not player:attr("no_breath") and map.checkEntity and Map and Map.TERRAIN then
			local air_level = map:checkEntity(x, y, Map.TERRAIN, "air_level")
			if air_level then
				local air_cond = map:checkEntity(x, y, Map.TERRAIN, "air_condition")
				if not air_cond or not (player.can_breath and player.can_breath[air_cond] and player.can_breath[air_cond] > 0) then
					return false
				end
			end
		end
		return true
	end
end

--- Fast early-exit same-landmass BFS probe (cached per (level, map, turn, player, px, py))
-- to decide whether to show the Worldmap "Go To" pill without showing empty pills on isolated continents.
function _M.hasWorldmapGotoDestinations(player, level, opts)
	if not (player and not player.dead and level and level.map and game and game.zone and game.zone.wilderness == true) then
		return false
	end
	local map = level.map
	local cur_turn = (game and game.turn) or 0
	local px, py = player.x, player.y
	local cache, is_weak = getScopedCache(opts, "_worldmap_goto_probe_cache", _weak_worldmap_goto_cache, level)
	if cacheMatchesLevel(cache, is_weak, level) and cache.map == map and cache.turn == cur_turn
		and cache.player == player and cache.px == px and cache.py == py then
		return cache.has_dest == true
	end
	if hasVisibleHostilesCached(player, level, opts) then
		cacheSetLevel(cache, is_weak, level)
		cache.map = map
		cache.turn = cur_turn
		cache.player = player
		cache.px = px
		cache.py = py
		cache.has_dest = false
		return false
	end
	local found = false
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	local terrain_layer = Map and Map.TERRAIN
	if mt and mt.__call and terrain_layer and type(map.w) == "number" and type(map.h) == "number"
		and type(px) == "number" and type(py) == "number" and px >= 0 and py >= 0 and px < map.w and py < map.h then
		local w, h = map.w, map.h
		local walkable_check = buildWorldmapWalkableCheck(player, map)
		local dist = {}
		dist[py * w + px] = 0
		local qx, qy = { px }, { py }
		local head, tail = 1, 1
		local dx8 = { -1, 0, 1, -1, 1, -1, 0, 1 }
		local dy8 = { -1, -1, -1, 0, 0, 1, 1, 1 }
		while head <= tail do
			local cx, cy = qx[head], qy[head]
			head = head + 1
			local cd = dist[cy * w + cx]
			for k = 1, 8 do
				local nx, ny = cx + dx8[k], cy + dy8[k]
				if nx >= 0 and ny >= 0 and nx < w and ny < h then
					local nidx = ny * w + nx
					if dist[nidx] == nil then
						if walkable_check(nx, ny) then
							local blocked = map.checkEntity and map:checkEntity(nx, ny, terrain_layer, "block_move", player, nil, true)
							if not blocked then
								local grid = map(nx, ny, terrain_layer)
								if type(grid) == "table" and grid.change_zone then
									found = true
									break
								end
								dist[nidx] = cd + 1
								tail = tail + 1
								qx[tail] = nx
								qy[tail] = ny
							else
								dist[nidx] = -1
							end
						else
							dist[nidx] = -1
						end
					end
				end
			end
			if found then break end
		end
	end
	cacheSetLevel(cache, is_weak, level)
	cache.map = map
	cache.turn = cur_turn
	cache.player = player
	cache.px = px
	cache.py = py
	cache.has_dest = found
	return found
end

local function directionLabel8(dx, dy)
	local zh = isZhLocale()
	if dx == 0 and dy == 0 then return zh and "此处" or "Here" end
	local deg = math.deg(math.atan2(dy, dx))
	if deg < 0 then deg = deg + 360 end
	local idx = (math.floor((deg + 22.5) / 45) % 8) + 1
	local zh_dirs = { "东", "东南", "南", "西南", "西", "西北", "北", "东北" }
	local en_dirs = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }
	return zh and zh_dirs[idx] or en_dirs[idx]
end

--- Collect explored worldmap change_zone entrances reachable by walking on the current landmass
-- via a single-pass 8-neighbor BFS (no deep-sea crossing, no fog traversal, no DirectPath).
-- Deduplicates multi-entrance zones AFTER BFS so the shortest reachable entrance always wins.
function _M.collectWorldmapGotoDestinations(player, level)
	if not (player and not player.dead and level and level.map and game and game.zone and game.zone.wilderness == true) then
		return {}
	end
	if hasVisibleHostiles(player) then
		return {}
	end
	local map = level.map
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	local terrain_layer = Map and Map.TERRAIN
	if not (mt and mt.__call and terrain_layer and type(map.w) == "number" and type(map.h) == "number") then
		return {}
	end
	local w, h = map.w, map.h
	local px, py = player.x, player.y
	if type(px) ~= "number" or type(py) ~= "number" or px < 0 or py < 0 or px >= w or py >= h then
		return {}
	end

	-- Collect ALL explored change_zone entrances without prematurely discarding alternate entrances
	local raw_entries = {}
	for x = 0, w - 1 do
		for y = 0, h - 1 do
			if (x ~= px or y ~= py) and isTileExplored(map, x, y) then
				local grid = map(x, y, terrain_layer)
				if type(grid) == "table" and grid.change_zone then
					raw_entries[#raw_entries + 1] = {
						x = x, y = y, grid = grid, change_zone = tostring(grid.change_zone),
					}
				end
			end
		end
	end
	if #raw_entries == 0 then return {} end

	-- Single-pass 8-neighbor BFS over explored walkable land on the current landmass
	local walkable_check = buildWorldmapWalkableCheck(player, map)
	local dist = {}
	local start_idx = py * w + px
	dist[start_idx] = 0
	local qx, qy = { px }, { py }
	local head, tail = 1, 1
	local dx8 = { -1, 0, 1, -1, 1, -1, 0, 1 }
	local dy8 = { -1, -1, -1, 0, 0, 1, 1, 1 }
	while head <= tail do
		local cx, cy = qx[head], qy[head]
		head = head + 1
		local cd = dist[cy * w + cx]
		for k = 1, 8 do
			local nx, ny = cx + dx8[k], cy + dy8[k]
			if nx >= 0 and ny >= 0 and nx < w and ny < h then
				local nidx = ny * w + nx
				if dist[nidx] == nil then
					if walkable_check(nx, ny) then
						local blocked = map.checkEntity and map:checkEntity(nx, ny, terrain_layer, "block_move", player, nil, true)
						if not blocked then
							dist[nidx] = cd + 1
							tail = tail + 1
							qx[tail] = nx
							qy[tail] = ny
						else
							dist[nidx] = -1
						end
					else
						dist[nidx] = -1
					end
				end
			end
		end
	end

	-- Keep the shortest reachable entrance per change_zone
	local best_by_zone = {}
	local zone_keys = {}
	for i = 1, #raw_entries do
		local entry = raw_entries[i]
		local steps = dist[entry.y * w + entry.x]
		if steps and steps > 0 then
			local prev = best_by_zone[entry.change_zone]
			if not prev or steps < prev.steps then
				if not prev then zone_keys[#zone_keys + 1] = entry.change_zone end
				local grid = entry.grid
				local raw_name = (type(grid.getName) == "function" and grid:getName())
					or (type(grid.name) == "string" and _t and _t(grid.name, "entity name"))
					or grid.name or entry.change_zone
				local clean_name = tostring(raw_name):gsub("#[^#]*#", "")
				local is_town = (entry.change_zone:find("^town%-") ~= nil) or (grid.is_town == true)
				best_by_zone[entry.change_zone] = {
					x = entry.x,
					y = entry.y,
					change_zone = entry.change_zone,
					name = clean_name,
					is_town = is_town,
					steps = steps,
					dir = directionLabel8(entry.x - px, entry.y - py),
				}
			end
		end
	end

	local reachable = {}
	for i = 1, #zone_keys do
		reachable[#reachable + 1] = best_by_zone[zone_keys[i]]
	end
	table.sort(reachable, function(a, b)
		if a.is_town ~= b.is_town then return a.is_town end
		if a.steps ~= b.steps then return a.steps < b.steps end
		return a.name < b.name
	end)
	return reachable
end

--- Return currently active dynamic context action pills for player & level.
function _M.getContextPills(player, level, opts)
	local pills = {}
	if not player then return pills end
	local map = level and level.map
	local px, py = player.x, player.y
	if map and px and py then
		local object = map.getObject and map:getObject(px, py, 1)
		if object then
			pills[#pills + 1] = {
				id = "pickup", object = object,
				label = mobileLabel("Pick Up", "拾取"),
				action = "PICKUP_FLOOR",
				color = { 1.0, 0.90, 0.55 },
			}
		end
		local destination = map.checkEntity and map:checkEntity(px, py, Map.TERRAIN, "change_level")
		if destination then
			pills[#pills + 1] = {
				id = "enter", destination = destination,
				label = mobileLabel("Enter", "进入"),
				action = "CHANGE_LEVEL",
				color = { 0.60, 0.92, 1.0 },
			}
		end
	end
	if opts and opts.map_panned and _M.isMapPannedFromPlayer(player, map) then
		pills[#pills + 1] = {
			id = "recenter",
			label = mobileLabel("Recenter", "回中"),
			action = "MOBILE_RECENTER",
			color = { 0.72, 0.88, 1.0 },
		}
	end
	if not (opts and opts.alert_active) then
		local store_count = _M.collectPeacefulTownStores(player, level, { summary_only = true, uiset = opts and opts.uiset })
		if store_count > 0 then
			pills[#pills + 1] = {
				id = "town_stores",
				label = mobileLabel(("Stores (%d)"):format(store_count), ("商店(%d)"):format(store_count)),
				action = "MOBILE_TOWN_STORES",
				color = { 1.0, 0.86, 0.45 },
			}
		elseif _M.hasWorldmapGotoDestinations(player, level, { uiset = opts and opts.uiset }) then
			pills[#pills + 1] = {
				id = "worldmap_goto",
				label = mobileLabel("Go To", "前往"),
				action = "MOBILE_WORLDMAP_GOTO",
				color = { 0.55, 0.90, 1.0 },
			}
		end
	end
	return pills
end

--- Keep the row inside the map. Prefer the player's surrounding tiles clear,
-- but allow the outer ring when every other position is blocked.
function _M.layoutContextPills(pills, bounds, obstacles, tile, font)
	if not pills or #pills == 0 or not bounds then return {} end
	local dp = bounds.dp or function(v) return v end
	local gap, margin = math.ceil(dp(6)), math.ceil(dp(8))
	local area = bounds.area
	local left = area and area.x + margin or bounds.left
	local right = area and area.x + area.w - margin or bounds.right
	local bottom = area and area.y + area.h - margin or bounds.bottom
	local top = area and area.y + margin or bounds.top
	local bl, br = bounds.bl, bounds.br
	if bl and br then
		if bl.x > br.x then bl, br = br, bl end
		obstacles = obstacles or { bounds.tl, bounds.tr }
	end
	local settings = config and config.settings or {}
	local anchor = settings.mobile_hud_context_anchor
	if anchor ~= "map_bottom_left" and anchor ~= "map_bottom_center" and anchor ~= "map_bottom_right" then
		anchor = settings.mobile_hud_handedness == "left" and "map_bottom_left" or "map_bottom_right"
	end
	local ordered = {}
	for _, p in ipairs(pills) do
		if p.id == "recenter" then table.insert(ordered, 1, p) else ordered[#ordered + 1] = p end
	end
	local function more(first)
		local n = #ordered - first + 1
		local list = {}
		for i = first, #ordered do list[#list + 1] = ordered[i] end
		return { id = "more", label = mobileLabel("More", "更多") .. "(" .. n .. ")", entries = list }
	end
	local function width(p)
		return math.ceil(font and font.size and font:size(p.label) or #p.label * 8)
	end
	local function blocked(x, y, w, h, ring)
		if tile and rectsOverlap(x, y, w, h, tile.x - tile.w * ring, tile.y - tile.h * ring,
			tile.w * (1 + 2 * ring), tile.h * (1 + 2 * ring)) then return true end
		for _, r in ipairs(obstacles or {}) do
			if r.w > 0 and r.h > 0 and rectsOverlap(x, y, w, h, r.x - margin, r.y - margin, r.w + 2 * margin, r.h + 2 * margin) then return true end
		end
	end
	local direct = { ordered[1], #ordered > 2 and more(2) or ordered[2] }
	local rows = { direct }
	if #ordered > 1 then rows[2] = { more(1) } end
	local candidates = { anchor, anchor == "map_bottom_left" and "map_bottom_right" or "map_bottom_left",
		anchor == "map_bottom_center" and "map_bottom_right" or "map_bottom_center" }
	local function fit(row, a, b, left, right, bottom)
		for ring = 1, 0, -1 do
			for _, side in ipairs(candidates) do
				for _, size in ipairs({48, 44}) do
					local h, pad = math.ceil(dp(size)), math.ceil(dp(size == 48 and 24 or 12))
					local aw, bw = math.max(h, a + pad), b and math.max(h, b + pad)
					local w = aw + (bw and bw + gap or 0)
					local x = side == "map_bottom_left" and left or side == "map_bottom_right" and right - w or math.floor((left + right - w) / 2)
					local y = bottom - h
					if x >= left and x + w <= right and y >= top and not blocked(x, y, w, h, ring) then
						local placed = {}
						for i, p in ipairs(row) do
							local pw = i == 1 and aw or bw
							local px = (side == "map_bottom_left") == (i == 1) and x or x + w - pw
							placed[i] = { x = px, y = y, w = pw, h = h, id = p.id, action = p.action,
								label = p.label, color = p.color, entries = p.entries }
						end
						return placed
					end
				end
			end
		end
	end
	for _, row in ipairs(rows) do
		local a, b = width(row[1]), row[2] and width(row[2])
		local placed
		if bl then
			placed = fit(row, a, b, bl.x + bl.w + margin, br.x - margin, bottom)
				or fit(row, a, b, left, right, math.min(bl.y, br.y) - margin)
		else
			placed = fit(row, a, b, left, right, bottom)
		end
		if placed then return placed end
	end
	return {}
end

--- Parse engine resource color definitions ({r,g,b}, #RRGGBB#, or #COLOR_NAME# via engine.colors).
local function parseResourceColor(raw)
	if type(raw) == "table" then
		local r, g, b = tonumber(raw[1] or raw.r), tonumber(raw[2] or raw.g), tonumber(raw[3] or raw.b)
		if isFiniteNumber(r) and isFiniteNumber(g) and isFiniteNumber(b) then
			if r >= 0 and g >= 0 and b >= 0 and r <= 1 and g <= 1 and b <= 1 and (r > 0 or g > 0 or b > 0) then
				r, g, b = math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5)
			end
			return { util.bound(math.floor(r + 0.5), 0, 255), util.bound(math.floor(g + 0.5), 0, 255), util.bound(math.floor(b + 0.5), 0, 255) }
		end
		return nil
	end
	if type(raw) ~= "string" or raw == "" then return nil end
	if raw:find("#.*#.*#") then return nil end
	local clean = raw:gsub("^#", ""):gsub("#$", ""):upper()
	if clean == "" or clean:find("#", 1, true) then return nil end
	local c_tbl = colors
	if type(c_tbl) ~= "table" then
		local ok_c, mod_c = pcall(require, "engine.colors")
		if ok_c and type(mod_c) == "table" then c_tbl = mod_c end
	end
	if type(c_tbl) == "table" and type(c_tbl[clean]) == "table" then
		local c = c_tbl[clean]
		local r, g, b = tonumber(c.r or c[1]), tonumber(c.g or c[2]), tonumber(c.b or c[3])
		if isFiniteNumber(r) and isFiniteNumber(g) and isFiniteNumber(b) then
			return { util.bound(math.floor(r + 0.5), 0, 255), util.bound(math.floor(g + 0.5), 0, 255), util.bound(math.floor(b + 0.5), 0, 255) }
		end
	end
	local h1, h2, h3 = clean:match("^(%x%x)(%x%x)(%x%x)$")
	if h1 and h2 and h3 then
		return { tonumber(h1, 16), tonumber(h2, 16), tonumber(h3, 16) }
	end
	return nil
end
_M.parseResourceColor = parseResourceColor

local PLAYER_RESOURCE_DEFS = {
	{ id = "stamina",     getter = "getStamina",     field = "stamina",     max_field = "max_stamina",     color = { 230, 175, 95 } },
	{ id = "mana",        getter = "getMana",        field = "mana",        max_field = "max_mana",        color = { 65, 145, 245 } },
	{ id = "vim",         getter = "getVim",         field = "vim",         max_field = "max_vim",         color = { 176, 86, 32 } },
	{ id = "psi",         getter = "getPsi",         field = "psi",         max_field = "max_psi",         color = { 70, 115, 235 } },
	{ id = "positive",    getter = "getPositive",    field = "positive",    max_field = "max_positive",    color = { 230, 190, 25 } },
	{ id = "negative",    getter = "getNegative",    field = "negative",    max_field = "max_negative",    color = { 105, 108, 118 } },
	{ id = "hate",        getter = "getHate",        field = "hate",        max_field = "max_hate",        color = { 230, 65, 175 } },
	{ id = "paradox",     getter = "getParadox",     field = "paradox",     max_field = "max_paradox",     color = { 55, 165, 185 }, pool_talent = "T_PARADOX_POOL" },
	{ id = "steam",       getter = "getSteam",       field = "steam",       max_field = "max_steam",       color = { 175, 190, 205 } },
	{ id = "equilibrium", getter = "getEquilibrium", field = "equilibrium", max_field = "max_equilibrium", color = { 85, 195, 105 }, pool_talent = "T_EQUILIBRIUM_POOL" },
	{ id = "soul",        getter = "getSoul",        field = "soul",        max_field = "max_soul",        color = { 175, 178, 185 } },
	{ id = "souls",       getter = "getSouls",       field = "souls",       max_field = "max_souls",       color = { 175, 178, 185 } },
	{ id = "insanity",    getter = "getInsanity",    field = "insanity",    max_field = "max_insanity",    color = { 195, 75, 215 } },
}

local RESOURCE_COLOR_BY_ID = {
	feedback = { 225, 215, 70 },
	paradox = { 55, 165, 185 },
	soul = { 175, 178, 185 },
	souls = { 175, 178, 185 },
}
for i = 1, #PLAYER_RESOURCE_DEFS do
	RESOURCE_COLOR_BY_ID[PLAYER_RESOURCE_DEFS[i].id] = PLAYER_RESOURCE_DEFS[i].color
end
local DLC_PREFER_DEF_COLOR = { insanity = true, steam = true }

local RESOURCE_ZH_LABELS = {
	stamina = "体力",
	mana = "法力",
	equilibrium = "失衡",
	vim = "活力",
	positive = "正能量",
	negative = "负能量",
	hate = "仇恨",
	paradox = "紊乱",
	psi = "超能",
	soul = "灵魂",
	souls = "灵魂",
	feedback = "反馈",
	steam = "蒸汽",
	insanity = "疯狂",
	air = "空气",
	ammo = "弹药",
	alchemist_gem = "炼金石",
}

local RESOURCE_ZH_SHORT = {
	stamina = "体",
	mana = "法",
	equilibrium = "衡",
	vim = "活",
	positive = "正",
	negative = "负",
	hate = "仇",
	paradox = "紊",
	psi = "灵",
	soul = "魂",
	souls = "魂",
	feedback = "反",
	steam = "汽",
	insanity = "狂",
	air = "气",
	ammo = "弹",
	alchemist_gem = "石",
}

local RESOURCE_EN_SHORT = {
	stamina = "Sta",
	mana = "Man",
	equilibrium = "Eq",
	vim = "Vim",
	positive = "Pos",
	negative = "Neg",
	hate = "Hat",
	paradox = "Par",
	psi = "Psi",
	soul = "Sol",
	souls = "Sol",
	feedback = "Fb",
	steam = "Stm",
	insanity = "Ins",
	air = "Air",
	ammo = "Amo",
	alchemist_gem = "Gem",
}

local function roundRegenTenths(vr)
	if type(vr) ~= "number" or not isFiniteNumber(vr) then return nil end
	return (vr >= 0) and math.floor(vr * 10 + 0.5) or -math.floor(-vr * 10 + 0.5)
end

local function formatRegenSuffix(vr)
	local tenths = roundRegenTenths(vr)
	if not tenths or tenths == 0 then return nil end
	return ("%+.1f"):format(tenths / 10)
end

local function formatResourceLabel(rname, res_def)
	local raw = (res_def and res_def.name) or rname or ""
	local translated = (type(_t) == "function" and raw ~= "") and _t(raw) or raw
	local label = tostring(translated):gsub("#[^#]*#", "")
	if isZhLocale() then
		local zh = RESOURCE_ZH_LABELS[rname]
		if zh and (label == "" or not label:find("[\128-\255]")) then
			label = zh
		end
	else
		if rname == "alchemist_gem" and label == "Alchemist Gems" then
			label = "Gems"
		elseif label ~= "" then
			label = label:sub(1, 1):upper() .. label:sub(2)
		end
	end
	if label == "" then return "" end
	return truncateUtf8(label, 6, 12)
end

local function formatCompactResourceLabel(rname, full_label)
	if isZhLocale() then
		if RESOURCE_ZH_SHORT[rname] then return RESOURCE_ZH_SHORT[rname] end
		if type(full_label) == "string" and #full_label > 0 then
			local b = full_label:byte(1)
			if b >= 0xF0 then return full_label:sub(1, 4)
			elseif b >= 0xE0 then return full_label:sub(1, 3)
			elseif b >= 0xC0 then return full_label:sub(1, 2)
			else return full_label:sub(1, 3) end
		end
	else
		if RESOURCE_EN_SHORT[rname] then return RESOURCE_EN_SHORT[rname] end
		if type(full_label) == "string" and #full_label > 0 then
			return full_label:sub(1, 3)
		end
	end
	return ""
end

local function composeBarText(lbl, val_text, regen_str)
	local base = (lbl ~= "") and (lbl .. " " .. val_text) or val_text
	if regen_str then
		return base .. " " .. regen_str
	end
	return base
end

local AIR_DEF = { name = "Air" }
local FEEDBACK_DEF = { name = "Feedback" }
local AMMO_DEF = { name = "Ammo" }
local GEMS_DEF = { name = "Alchemist Gems" }
local AIR_COLOR_LOW = { 235, 105, 70 }
local AIR_COLOR_OK = { 110, 205, 255 }
local AMMO_COLOR = { 210, 170, 95 }
local GEMS_COLOR = { 185, 130, 235 }
local FALLBACK_RES_COLOR = { 170, 185, 210 }

local function allocResourceSlot(out, idx)
	local pool = out._pool
	if not pool then
		pool = {}
		out._pool = pool
	end
	local entry = pool[idx]
	if not entry then
		entry = {}
		pool[idx] = entry
	end
	out[idx] = entry
	return entry
end

local function fillResourceEntry(entry, fmt_cache, player, rname, res_def, cur_v, max_v, ratio, regen, status_raw, color)
	local cur_r = math.floor((cur_v or 0) + 0.5)
	local max_r = (type(max_v) == "number") and math.floor(max_v + 0.5) or nil
	local regen_r = roundRegenTenths(regen)
	local loc = (type(config) == "table" and type(config.settings) == "table" and config.settings.locale) or ""
	local fc = fmt_cache and fmt_cache[rname] or nil
	local lbl, short_lbl, regen_str, text, compact_text, narrow_text
	if fc and fc.player == player and fc.locale == loc and fc.cur_r == cur_r
		and fc.max_r == max_r and fc.regen_r == regen_r and fc.status_raw == status_raw then
		narrow_text = fc.narrow_text
		lbl, short_lbl, regen_str, text, compact_text = fc.label, fc.short_label, fc.regen_text, fc.text, fc.compact_text
	else
		lbl = formatResourceLabel(rname, res_def)
		short_lbl = formatCompactResourceLabel(rname, lbl)
		local val_text
		if type(status_raw) == "string" and status_raw ~= "" then
			val_text = status_raw:gsub("%%%%", "%%")
		elseif max_r and max_r > 0 then
			val_text = ("%d/%d"):format(cur_r, max_r)
		else
			val_text = ("%d"):format(cur_r)
		end
		regen_str = formatRegenSuffix(regen)
		text = composeBarText(lbl, val_text, regen_str)
		compact_text = composeBarText(short_lbl, val_text, nil)
		-- In narrow columns the fill conveys the fraction. Preserve custom status text.
		if not status_raw and max_r and max_r > 0 then
			narrow_text = composeBarText(short_lbl, tostring(cur_r), nil)
		end
		if fmt_cache then
			if not fc then
				fc = {}
				fmt_cache[rname] = fc
			end
			fc.player = player
			fc.locale = loc
			fc.cur_r = cur_r
			fc.max_r = max_r
			fc.regen_r = regen_r
			fc.status_raw = status_raw
			fc.label = lbl
			fc.short_label = short_lbl
			fc.regen_text = regen_str
			fc.text = text
			fc.compact_text = compact_text
			fc.narrow_text = narrow_text
		end
	end
	entry.id = rname
	entry.label = lbl
	entry.short_label = short_lbl
	entry.cur = cur_v
	entry.max = max_v or 100
	entry.ratio = ratio
	entry.regen = regen
	entry.regen_text = regen_str
	entry.status_text = status_raw
	entry.text = text
	entry.compact_text = compact_text
	entry.narrow_text = narrow_text
	entry.color = color
end

local function appendAirResourceFirst(player, out, n, limit, fmt_cache)
	if n >= limit or type(player) ~= "table" then return n end
	local cur_air
	if type(player.getAir) == "function" then
		local ok, v = pcall(player.getAir, player)
		if ok and type(v) == "number" then cur_air = v end
	elseif type(player.air) == "number" then
		cur_air = player.air
	end
	local max_air = player.max_air
	if type(cur_air) == "number" and type(max_air) == "number" and max_air > 0 and cur_air < max_air then
		local ratio = util.bound(cur_air / max_air, 0, 1)
		local regen = (type(player.air_regen) == "number") and player.air_regen or nil
		n = n + 1
		local entry = allocResourceSlot(out, n)
		fillResourceEntry(entry, fmt_cache, player, "air", AIR_DEF,
			cur_air, max_air, ratio, regen, nil,
			(ratio < 0.35) and AIR_COLOR_LOW or AIR_COLOR_OK)
	end
	return n
end

-- M2: Collect Feedback pseudo-resource (Minimalist.lua:918-943) with negative decay.
local function appendFeedbackResourceInto(player, out, n, limit, fmt_cache)
	if n >= limit or type(player) ~= "table" then return n end
	if player._hide_resource_feedback then return n end
	for i = 1, n do
		if out[i] and out[i].id == "feedback" then return n end
	end
	local fb_talent = player.T_FEEDBACK_POOL or "T_FEEDBACK_POOL"
	if type(player.knowTalent) ~= "function" or not player:knowTalent(fb_talent) then return n end
	local max_fb
	if type(player.getMaxFeedback) == "function" then
		local ok, v = pcall(player.getMaxFeedback, player)
		if ok and type(v) == "number" then max_fb = v end
	end
	if type(max_fb) ~= "number" and type(player.psionic_feedback_max) == "number" then
		max_fb = player.psionic_feedback_max
	end
	if type(max_fb) ~= "number" or max_fb <= 0 then return n end
	local cur_fb = 0
	if type(player.getFeedback) == "function" then
		local ok, v = pcall(player.getFeedback, player)
		if ok and type(v) == "number" then cur_fb = v end
	elseif type(player.psionic_feedback) == "number" then
		cur_fb = player.psionic_feedback
	end
	local decay = 0
	if type(player.getFeedbackDecay) == "function" then
		local ok, v = pcall(player.getFeedbackDecay, player)
		if ok and type(v) == "number" then decay = v end
	elseif type(player.psionic_feedback_decay) == "number" then
		decay = player.psionic_feedback_decay
	end
	n = n + 1
	local entry = allocResourceSlot(out, n)
	fillResourceEntry(entry, fmt_cache, player, "feedback", FEEDBACK_DEF,
		cur_fb, max_fb, util.bound(cur_fb / max_fb, 0, 1), -decay, nil,
		RESOURCE_COLOR_BY_ID.feedback or { 225, 215, 70 })
	return n
end

local function appendAmmoResourceInto(player, out, n, limit, fmt_cache)
	if n >= limit or type(player) ~= "table" or type(player.getInven) ~= "function" then return n end
	local ok_q, quiver = pcall(player.getInven, player, "QUIVER")
	local ammo = (ok_q and type(quiver) == "table") and quiver[1] or nil
	if type(ammo) ~= "table" then return n end
	if ammo.type == "alchemist-gem" then
		local amt = (type(ammo.getNumber) == "function") and (ammo:getNumber() or 0) or (ammo.number or 1)
		n = n + 1
		local entry = allocResourceSlot(out, n)
		fillResourceEntry(entry, fmt_cache, player, "alchemist_gem",
			GEMS_DEF,
			amt, nil, amt > 0 and 1 or 0, nil, nil, GEMS_COLOR)
	elseif type(ammo.combat) == "table" and type(ammo.combat.shots_left) == "number" then
		local amt = ammo.combat.shots_left
		local cap = (type(ammo.combat.capacity) == "number" and ammo.combat.capacity > 0) and ammo.combat.capacity or nil
		local ratio = cap and util.bound(amt / cap, 0, 1) or (amt > 0 and 1 or 0)
		n = n + 1
		local entry = allocResourceSlot(out, n)
		fillResourceEntry(entry, fmt_cache, player, "ammo",
			AMMO_DEF,
			amt, cap, ratio, nil, nil, AMMO_COLOR)
	end
	return n
end

--- Collect active player resources (with pool talent known or max > 0) for the compact player card.
-- Accepts optional reusable out_buf and fmt_cache tables to avoid per-frame allocations.
function _M.collectPlayerResources(player, max_count, out_buf, fmt_cache)
	local out = out_buf or {}
	local n = 0
	if type(player) ~= "table" then
		for i = 1, #out do out[i] = nil end
		return out
	end
	local limit = max_count or 8

	n = appendAirResourceFirst(player, out, n, limit, fmt_cache)

	local ActorResource = getActorResourceModule()
	if ActorResource and type(ActorResource.resources_def) == "table" and #ActorResource.resources_def > 0 and type(player.knowTalent) == "function" then
		for _, res_def in ipairs(ActorResource.resources_def) do
			if n >= limit then break end
			local rname = res_def.short_name
			if rname and not res_def.hidden_resource and not player["_hide_resource_" .. rname]
				and res_def.talent and player:knowTalent(res_def.talent) then
				local get_fn = res_def.getFunction and player[res_def.getFunction]
				local max_fn = res_def.getMaxFunction and player[res_def.getMaxFunction]
				local cur_v = type(get_fn) == "function" and get_fn(player) or player[rname]
				local max_v = type(max_fn) == "function" and max_fn(player) or player["max_" .. rname]
				if type(cur_v) == "number" then
					local ratio
					if type(max_v) == "number" and max_v > 0 then
						ratio = util.bound(cur_v / max_v, 0, 1)
					elseif rname == "paradox" then
						-- Paradox routinely exceeds 100 (300-600+); scale over 0..600 with status_text fail %
						ratio = util.bound(cur_v / 600, 0, 1)
					else
						ratio = util.bound(cur_v / 100, 0, 1)
					end
					local status_raw = nil
					if res_def.status_text ~= nil then
						local ok_st, st = pcall(util.getval, res_def.status_text, player)
						if ok_st and type(st) == "string" and st ~= "" then
							status_raw = st
						end
					end
					local regen = (res_def.regen_prop and player[res_def.regen_prop]) or player[rname .. "_regen"]
					if type(regen) ~= "number" then regen = nil end
					local c
					if DLC_PREFER_DEF_COLOR[rname] then
						c = parseResourceColor(res_def.color) or RESOURCE_COLOR_BY_ID[rname]
					else
						c = RESOURCE_COLOR_BY_ID[rname] or parseResourceColor(res_def.color)
					end
					n = n + 1
					local entry = allocResourceSlot(out, n)
					fillResourceEntry(entry, fmt_cache, player, rname, res_def,
						cur_v, max_v, ratio, regen, status_raw, c or FALLBACK_RES_COLOR)
				end
			end
		end
		n = appendFeedbackResourceInto(player, out, n, limit, fmt_cache)
		n = appendAmmoResourceInto(player, out, n, limit, fmt_cache)
		for i = n + 1, #out do out[i] = nil end
		return out
	end

	for i = 1, #PLAYER_RESOURCE_DEFS do
		if n >= limit then break end
		local def = PLAYER_RESOURCE_DEFS[i]
		local max_v = player[def.max_field]
		local cur_v
		if type(player[def.getter]) == "function" then
			local ok, v = pcall(player[def.getter], player)
			if ok and type(v) == "number" then cur_v = v end
		elseif type(player[def.field]) == "number" then
			cur_v = player[def.field]
		end
		local regen = player[def.id .. "_regen"]
		if type(regen) ~= "number" then regen = nil end
		if type(max_v) == "number" and max_v > 0 and type(cur_v) == "number" then
			n = n + 1
			local entry = allocResourceSlot(out, n)
			fillResourceEntry(entry, fmt_cache, player, def.id, def,
				cur_v, max_v, util.bound(cur_v / max_v, 0, 1), regen, nil, def.color)
		elseif def.pool_talent and player[def.pool_talent] and type(player.knowTalent) == "function" and player:knowTalent(player[def.pool_talent]) and type(cur_v) == "number" then
			local denom = (def.id == "paradox") and 600 or 100
			n = n + 1
			local entry = allocResourceSlot(out, n)
			fillResourceEntry(entry, fmt_cache, player, def.id, def,
				cur_v, nil, util.bound(cur_v / denom, 0, 1), regen, nil, def.color)
		end
	end
	n = appendFeedbackResourceInto(player, out, n, limit, fmt_cache)
	n = appendAmmoResourceInto(player, out, n, limit, fmt_cache)
	for i = n + 1, #out do out[i] = nil end
	return out
end

--- Resolve an absolute hotkey slot (1..N) and 1-based page slot (1..12) from a screen point.
-- When opts.deadzone == true and slot_s >= 32, a narrow inner border inset rejects ambiguous edge taps.
function _M.resolveHotkeySlotAt(gx, gy, hk_layout, page, slot_offset, opts)
	if not (hk_layout and type(gx) == "number" and type(gy) == "number") then return nil, nil end
	local x, y, w, h = hk_layout.x or 0, hk_layout.y or 0, hk_layout.w or 0, hk_layout.h or 0
	if w <= 0 or h <= 0 or gx < x or gy < y or gx >= x + w or gy >= y + h then return nil, nil end
	local cols = math.max(1, hk_layout.cols or 6)
	local rows = math.max(1, hk_layout.rows or 2)
	local slot_s = (hk_layout.slot_s and hk_layout.slot_s > 0) and hk_layout.slot_s or (w / cols)
	local col = math.floor((gx - x) / slot_s)
	local row = math.floor((gy - y) / slot_s)
	if col < 0 or col >= cols or row < 0 or row >= rows then return nil, nil end
	if opts and opts.deadzone == true and slot_s >= 32 then
		local inset = math.min(4, math.max(2, math.floor(slot_s * 0.09)))
		local lx = (gx - x) - col * slot_s
		local ly = (gy - y) - row * slot_s
		if lx < inset or lx >= slot_s - inset or ly < inset or ly >= slot_s - inset then
			return nil, nil
		end
	end
	local idx = row * cols + col
	local per_view = cols * rows
	local off = (type(slot_offset) == "number" and slot_offset > 0) and math.floor(slot_offset) or 0
	local in_page = off + idx + 1
	if per_view <= 12 then
		if in_page < 1 or in_page > 12 then return nil, nil end
	else
		if idx < 0 or idx >= per_view then return nil, nil end
	end
	local cur_page = math.max(1, math.floor(page or 1))
	local slot = (cur_page - 1) * 12 + in_page
	local max_slot = opts and opts.max_slot
	if type(max_slot) == "number" and max_slot > 0 and slot > max_slot then
		return nil, nil
	end
	return slot, in_page
end

--- Compute slim targeting info strip rectangle, always pinned at bottom-center.
-- focus_screen_y is kept in the signature for backward compatibility and ignored.
function _M.computeTargetingInfoRect(safe, layout, focus_screen_y, dp)
	dp = dp or (util and util.dp) or function(v) return v end
	local sx = math.floor((safe and safe.x) or 0)
	local sy = math.floor((safe and safe.y) or 0)
	local sw = math.max(200, math.floor((safe and safe.w) or 1280))
	local sh = math.max(160, math.floor((safe and safe.h) or 720))
	local gap = (layout and layout.gap) or 6
	local info_h = math.max(28, math.min(math.floor(dp(30)), math.floor(sh * 0.09)))

	local left_bound = sx + gap
	local right_bound = sx + sw - gap
	if layout and layout.is_sidebar and layout.map_rect then
		local mr = layout.map_rect
		if not (mr.w and mr.h and mr.w >= 80 and mr.h >= info_h) then
			return nil
		end
		local max_w = math.floor(mr.w - gap * 2)
		if max_w < 80 then max_w = math.floor(mr.w) end
		if max_w < 80 then return nil end
		local iw = math.min(max_w, math.max(200, math.floor(mr.w * 0.86)))
		local ix = math.floor(mr.x + (mr.w - iw) * 0.5)
		local iy = math.floor(mr.y + mr.h - info_h)
		ix = util.bound(ix, mr.x, math.max(mr.x, mr.x + mr.w - iw))
		iy = util.bound(iy, mr.y, math.max(mr.y, mr.y + mr.h - info_h))
		return { x = ix, y = iy, w = math.floor(iw), h = math.floor(info_h), dock = "bottom" }
	end

	if layout then
		local bl, br = layout.bl_rect, (layout.targeting and layout.targeting.block_rect) or layout.br_rect
		if layout.handedness == "left" then bl, br = br, bl end
		if bl then left_bound = math.max(left_bound, bl.x + bl.w + gap) end
		if br then
			right_bound = math.min(right_bound, br.x - gap)
		end
	end

	local avail = right_bound - left_bound
	local want_w = math.min(sw - gap * 2, math.max(240, math.floor(sw * 0.48)))
	local iw, ix
	local iy = sy + sh - info_h
	if avail >= 200 then
		iw = math.min(avail, want_w)
		ix = math.floor(left_bound + (avail - iw) * 0.5)
	elseif avail >= 120 then
		-- Shrink cleanly to fit between opposing bottom HUD blocks without overlapping
		iw = math.floor(avail)
		ix = math.floor(left_bound)
	else
		-- Narrow safe area: place in the bottom-most clear vertical band avoiding bottom and top HUD rects
		iw = math.max(80, math.min(sw - gap * 2, want_w))
		ix = math.floor(sx + (sw - iw) * 0.5)
		local top_clear = sy
		local bot_clear = sy + sh - info_h
		local function xOverlaps(r)
			return r and r.w and r.h and r.w > 0 and r.h > 0 and ix < r.x + r.w and r.x < ix + iw
		end
		if layout then
			if xOverlaps(layout.tl_rect) then
				top_clear = math.max(top_clear, layout.tl_rect.y + layout.tl_rect.h + gap)
			end
			if xOverlaps(layout.tr_rect) then
				top_clear = math.max(top_clear, layout.tr_rect.y + layout.tr_rect.h + gap)
			end
			local b1 = layout.bl_rect
			local b2 = layout.targeting and layout.targeting.block_rect
			local b3 = layout.br_rect
			if xOverlaps(b1) then bot_clear = math.min(bot_clear, b1.y - gap - info_h) end
			if xOverlaps(b2) then bot_clear = math.min(bot_clear, b2.y - gap - info_h) end
			if xOverlaps(b3) then bot_clear = math.min(bot_clear, b3.y - gap - info_h) end
		end
		if top_clear <= bot_clear then
			iy = bot_clear
		else
			-- No full-width vertical band: clamp to horizontal band between left/right bounds
			local min_ix = math.max(sx, left_bound)
			local max_w = math.max(1, right_bound - left_bound)
			if max_w >= 80 then
				iw = max_w
				ix = min_ix
			else
				return nil
			end
		end
	end
	ix = util.bound(math.floor(ix), sx, math.max(sx, sx + sw - iw))
	iy = util.bound(math.floor(iy), sy, math.max(sy, sy + sh - info_h))
	return { x = ix, y = iy, w = math.floor(iw), h = math.floor(info_h), dock = "bottom" }
end

--- Compute safe-area anchored layout for all Mobile HUD elements.
-- Pure function (no side effects) so it can be unit-tested offline.
local function hasLevelupPoints(player)
	return player and ((player.unused_stats or 0) > 0 or (player.unused_talents or 0) > 0
		or (player.unused_generics or 0) > 0 or (player.unused_talents_types or 0) > 0) or false
end

-- Keep the outer anchor fixed while points are earned and spent between frames.
local function syncCardWidth(card, portrait, badge, active)
	if not (card and portrait and badge and badge.gap) then return end
	card.w = badge.x - card.x + (active and -badge.gap or badge.w)
	portrait.w = card.w
end

local function reserveLevelupBadge(card, portrait, dp, active)
	local w = math.min(math.floor(card.w * 0.24), math.floor(dp(card.w < dp(164) and 30 or 36)))
	local badge = { x = card.x + card.w - w, y = card.y, w = w, h = math.min(w + dp(6), card.h),
		gap = math.max(4, math.ceil(dp(4))) }
	syncCardWidth(card, portrait, badge, active)
	return badge
end

-- The legacy corner fields describe functional groups (movement and skills).
-- Translate each as a unit to preserve text, page order and D-pad directions.
local function finishFloatingLayout(L, anchor, dp)
	local safe, T, P = L.safe, L.targeting, L.places
	local gap, key = L.gap, math.ceil(dp(40))
	local right, bottom = safe.x + safe.w, safe.y + safe.h
	local mirrored = L.handedness == "left"
	local move_side = mirrored and "right" or "left"
	local function shift(dx, dy, ...)
		for _, r in pairs({...}) do
			if r then r.x, r.y = r.x + dx, r.y + dy end
		end
	end

	local dx = mirrored and safe.w - L.tl_rect.w or 0
	local sx = mirrored and L.tr_rect.w - safe.w or 0
	local hx = mirrored and L.br_rect.w - safe.w or 0
	local top = anchor == "top_left" or anchor == "top_right"
	local above_skills = anchor == "top_" .. L.handedness
	local below_skills = anchor == "bottom_" .. L.handedness
	local reserve = key + gap
	local extra = math.ceil(dp(4)) + math.ceil(dp(10))
	local row_w = key * 3 + extra
	local room = (above_skills or below_skills)
		and T.block_rect.y - L.tr_rect.y - L.tr_rect.h - gap or 0
	local move_top = top and not above_skills and L.bl_rect.y - L.tl_rect.y - L.tl_rect.h - gap >= reserve
		and row_w <= L.tl_rect.w
	local skill_row = room >= reserve and row_w <= L.tr_rect.w
	if below_skills then skill_row = room >= reserve and row_w <= L.br_rect.w end
	local dy = move_top and reserve or 0
	shift(dx, dy, L.tl_rect, L.player_card, L.portrait, L.levelup_btn, P.player, P.resources, P.party)
	if move_top and P.gamelog.y < L.tl_rect.y + L.tl_rect.h + gap then
		local delta = L.tl_rect.y + L.tl_rect.h + gap - P.gamelog.y
		P.gamelog.y, P.gamelog.h = P.gamelog.y + delta, math.max(0, P.gamelog.h - delta)
	end
	shift(sx, skill_row and top and reserve or 0,
		L.tr_rect, L.minimap_rect, P.minimap, L.map_btn, L.menu_btn, L.skills_btn, L.bag_btn)
	local hy = skill_row and below_skills and -reserve or 0
	shift(hx, hy, L.br_rect, L.hotkeys, P.hotkeys, L.prev_btn, L.next_btn, L.page_label)
	shift(mirrored and T.block_rect.w - safe.w or 0, hy, T.block_rect, T.cancel_btn, T.prev_btn, T.next_btn, T.cast_btn)
	if mirrored then
		shift(L.tr_rect.w - L.tl_rect.w, 0, L.map_effects_rect, P.buffs)
		P.gamelog.x = right - P.gamelog.w
		L.bl_rect.x = right - L.bl_rect.w
		local move = L.dpad or L.wait_btn
		move.x = right - move.w
		shift(L.bl_rect.x - L.z_btn.x, 0, L.z_btn, L.r_btn, L.autofight_btn)
	end
	if move_top or skill_row then
		local x = (anchor == "top_left" or anchor == "bottom_left") and safe.x or right - row_w
		local y = top and safe.y or bottom - key
		L.z_btn = { x = x, y = y, w = key, h = key }
		L.r_btn = { x = x + key + math.ceil(dp(4)), y = y, w = key, h = key }
		L.autofight_btn = { x = x + row_w - key, y = y, w = key, h = key }
		L.effective_zra_anchor = anchor
	else
		L.effective_zra_anchor = "bottom_" .. move_side
	end
	local z, a = L.z_btn, L.autofight_btn
	L.zra_rect = { x = z.x, y = z.y, w = a.x + a.w - z.x, h = a.y + a.h - z.y }
	T.info_rect = _M.computeTargetingInfoRect(safe, L, nil, dp)
	T.bar = T.info_rect
	return L
end

-- Context actions never participate in the sidebar log budget.
local function sidebarLogBounds(top, bottom, width, font_h, offscreen_y)
	local height = bottom - top
	if height < font_h + 4 then return offscreen_y, 1, 1 end
	return top, width, height
end

function _M.computeLayout(safe, opts)
	opts = opts or {}
	local sx = math.floor(safe.x or 0)
	local sy = math.floor(safe.y or 0)
	local sw = math.max(1, math.floor(safe.w or 1280))
	local sh = math.max(1, math.floor(safe.h or 720))
	local dp = opts.dp or (util and util.dp) or function(v) return v end
	local hud_scale = opts.hud_scale
	if hud_scale == nil and type(config) == "table" and type(config.settings) == "table" then
		hud_scale = config.settings.mobile_hud_scale
	end
	if not isFiniteNumber(hud_scale) then hud_scale = 1.0 end
	hud_scale = util.bound(hud_scale, 0.75, 1.25)
	local dpad_visible = (opts.dpad_visible ~= false)
	local mm_w_raw = opts.mm_w or DEFAULT_MM_W
	local mm_h_raw = opts.mm_h or DEFAULT_MM_H
	local log_font_h = math.max(14, math.floor(opts.log_font_h or 20))

	local dp34 = math.max(30, dp(34))
	local dp38 = math.max(34, dp(38))
	local dp40 = math.max(dp38, dp(40))
	local gap = math.max(4, math.min(dp(5), math.floor(sh * 0.014)))
	local dpad_gap = math.max(2, math.min(dp(3), math.floor(sh * 0.010)))
	local hk_border = 3

	local hud_layout = opts.hud_layout
	if hud_layout == nil and type(config) == "table" and type(config.settings) == "table" then
		hud_layout = config.settings.mobile_hud_layout
	end
	local is_tablet_canvas = (sw >= math.floor(dp(900)) and sh >= math.floor(dp(600)))
	local is_sidebar
	if hud_layout == "floating" then
		is_sidebar = false
	elseif hud_layout == "sidebar" and is_tablet_canvas then
		is_sidebar = (sw / sh >= 1.45) and (sw >= math.floor(dp(640)))
	else
		is_sidebar = (sw / sh >= 1.75) and (sw >= math.floor(dp(640)))
	end

	local no_minimap
	if opts.no_minimap ~= nil then
		no_minimap = (opts.no_minimap == true)
	elseif type(config) == "table" and type(config.settings) == "table" and config.settings.mobile_show_minimap ~= nil then
		no_minimap = not (config.settings.mobile_show_minimap == true)
	else
		no_minimap = not isTabletScreen(is_tablet_canvas)
	end

	-- Batch 78: Configurable mobile hotbar grid preset (default "standard" = 100% identical to Batch 77r)
	local hk_preset_raw = opts.hotbar_layout
	if hk_preset_raw == nil and type(config) == "table" and type(config.settings) == "table" then
		hk_preset_raw = config.settings.mobile_hotbar_layout
	end
	local hk_preset_key = _M.normalizeHotbarLayout(hk_preset_raw)
	local settings = config and config.settings or {}
	local mirrored = (opts.handedness or opts.hud_handedness or settings.mobile_hud_handedness) == "left"
	local anchor = opts.zra_anchor or opts.hud_zra_anchor or settings.mobile_hud_zra_anchor
	local move_side = mirrored and "right" or "left"
	local skill_side = mirrored and "left" or "right"
	local key_min = math.ceil(dp(40))

	-- =========================================================================
	-- SIDE-RAIL LAYOUT (wide landscape phones & explicit tablet sidebar: left rail | clean center map | right rail 3x4)
	-- =========================================================================
	if is_sidebar then
		local rail_pad = math.max(4, math.floor(dp(5)))
		local left_w = math.floor(util.bound(sw * 0.17, math.floor(dp(144)), math.floor(dp(220))))
		local right_w_max = is_tablet_canvas and math.floor(dp(260)) or math.floor(dp(250))
		local right_w = math.floor(util.bound(sw * 0.20, math.floor(dp(180)), right_w_max))
		-- Ensure center map viewport stays generous (at least 55% on tablets, 50% on phones)
		local max_rails = is_tablet_canvas and math.floor(sw * 0.45) or math.floor(sw * 0.50)
		if left_w + right_w > max_rails then
			right_w = math.min(right_w, max_rails - math.floor(dp(144)))
			local scale_r = max_rails / (left_w + right_w)
			left_w = math.max(120, math.floor(left_w * scale_r))
			right_w = math.max(136, math.floor(right_w * scale_r))
		end

		local left_rail = { x = sx, y = sy, w = left_w, h = sh }
		local right_rail = { x = sx + sw - right_w, y = sy, w = right_w, h = sh }
		-- Keep rail names physical and translate each functional group intact.
		local info, skills = left_rail, right_rail
		if mirrored then
			info.x, skills.x = sx + sw - left_w, sx
			left_rail, right_rail = skills, info
		end
		local map_rect = { x = sx + left_rail.w, y = sy, w = math.max(120, sw - left_w - right_w), h = sh }

		-- Left rail: Player card (top) -> optional combat log (mid) -> D-pad or Wait (bottom)
		local lx = info.x + rail_pad
		local lw = math.max(80, info.w - rail_pad * 2)
		local pf_scale = util.bound(sh / 760, 0.55, 0.90)
		local card_h = math.max(58, math.floor(dp(64)))
		local qgap, atk_gap = math.ceil(dp(4)), math.ceil(dp(10))
		local qbtn_h = math.max(key_min, math.min(math.floor(sh * 0.15), math.floor(dp(50) * (0.6 + 0.4 * hud_scale) + 0.5)))
		local on_info = (anchor == "top_" .. move_side or anchor == "bottom_" .. move_side)
			and lw >= key_min * 3 + qgap + atk_gap and sh >= dp(380)
		local at_top = (on_info and anchor == "top_" .. move_side) or anchor == "top_" .. skill_side
		local effective = (at_top and "top_" or "bottom_") .. (on_info and move_side or skill_side)
		local card_top = sy + rail_pad + (on_info and at_top and qbtn_h + gap or 0)
		local portrait = { x = lx, y = card_top, w = lw, h = card_h }
		local player_card = { x = lx, y = card_top, w = lw, h = card_h }
		local tl_rect = { x = lx, y = card_top, w = lw, h = math.min(math.floor(sh * 0.28), math.floor(dp(104))) }
		local party_x = lx
		local party_y = tl_rect.y + tl_rect.h + gap

		local badge = reserveLevelupBadge(player_card, portrait, dp, opts.has_levelup)
		local bottom_y = sy + sh - rail_pad
		local move_bottom = bottom_y - (on_info and not at_top and qbtn_h + gap or 0)
		local dpad, wait_btn
		if dpad_visible then
			local avail_dp_h = move_bottom - (tl_rect.y + tl_rect.h + gap)
			local max_cell_w = math.floor((lw - dpad_gap * 2) / 3)
			local max_cell_h = math.floor((avail_dp_h - dpad_gap * 2) / 3)
			local dpad_cell = math.max(22, math.min(math.floor(dp40 * hud_scale + 0.5), max_cell_w, max_cell_h))
			local d_size = dpad_cell * 3 + dpad_gap * 2
			local dp_x = lx + math.floor((lw - d_size) * 0.5)
			local dp_y = move_bottom - d_size
			dpad = { x = dp_x, y = dp_y, w = d_size, h = d_size, cell = dpad_cell, gap = dpad_gap }

		else
			wait_btn = { x = lx, y = move_bottom - qbtn_h, w = lw, h = qbtn_h }
		end
		local bl_rect = dpad or wait_btn

		local has_party = opts.has_party
		if has_party == nil then
			has_party = (game and game.party and game.party.m_list and #game.party.m_list >= 2) or false
		end
		local mid_top = tl_rect.y + tl_rect.h + gap
		local mid_bot = bl_rect.y - gap
		local buff_icon_px = math.max(24, math.min(math.floor(dp(26)), math.floor(lw / 5)))
		local buff_scale = util.bound(buff_icon_px / 40, 0.60, 1.05)
		local buff_row_h = math.max(24, math.ceil(40 * buff_scale))
		local party_row_h = math.max(24, math.ceil(43 * pf_scale))

		local party_h = (has_party and (mid_bot - mid_top) >= party_row_h) and party_row_h or 0
		party_x = lx
		party_y = mid_top
		local party_rect = { x = lx, y = party_y, w = lw, h = party_h, row_h = party_row_h }
		local after_party_y = (party_h > 0) and (party_y + party_h + gap) or mid_top
		local buffs_avail_h = math.max(0, mid_bot - after_party_y)
		local log_min_reserve = log_font_h * 2 + gap + 8
		local buffs_max_rows = math.max(0, math.min(3, math.floor((buffs_avail_h - log_min_reserve) / buff_row_h)))
		local buffs_h = buffs_max_rows * buff_row_h
		local buffs_x = lx
		local buffs_y = after_party_y
		local buffs_rect = { x = lx, y = buffs_y, w = lw, h = buffs_h, max_rows = buffs_max_rows, icon_px = buff_row_h, scale = buff_scale }

		-- Top edge of center map: dedicated compact strip for temporary effects (Debuffs first, Buffs after)
		local eff_icon_px = math.max(26, math.min(math.floor(dp(30)), math.floor((map_rect.w - gap * 2) / 8)))
		local eff_scale = util.bound(eff_icon_px / 40, 0.65, 1.05)
		local eff_row_h = math.max(26, math.ceil(40 * eff_scale))
		local map_effects_rect = {
			x = map_rect.x + gap,
			y = map_rect.y + gap,
			w = math.max(eff_row_h, map_rect.w - gap * 2),
			h = eff_row_h * 2,
			max_rows = 2,
			icon_px = eff_row_h,
			scale = eff_scale,
		}

		local log_top = (buffs_h > 0) and (buffs_y + buffs_h + gap) or after_party_y
		local log_y, log_w, log_h = sidebarLogBounds(log_top, mid_bot, lw, log_font_h, sy + sh)
		local pill_bounds = { area = map_rect, dp = dp }

		-- Anchor actions and hotkeys to the bottom. Target selection only replaces the system row.
		local rx = skills.x + rail_pad
		local rw = skills.w - rail_pad * 2
		local qx, width = on_info and lx or rx, on_info and lw or rw
		local qw = math.floor((width - qgap - atk_gap) / 3)
		local row_y = at_top and sy + rail_pad or bottom_y - qbtn_h
		local z_btn = { x = qx, y = row_y, w = qw, h = qbtn_h }
		local r_btn = { x = qx + qw + qgap, y = row_y, w = qw, h = qbtn_h }
		local ax = r_btn.x + qw + atk_gap
		local autofight_btn = { x = ax, y = row_y, w = qx + width - ax, h = qbtn_h }
		local qy = (on_info or at_top) and bottom_y or row_y

		local sys_h = math.floor(util.bound(sh * 0.10 * hud_scale, dp(32), dp(42)))
		local top = sy + rail_pad + (not on_info and at_top and qbtn_h + gap or 0)
		local count = no_minimap and 4 or 3
		local step = math.floor((rw + dpad_gap) / count)
		local function systemButton(index)
			local x = rx + step * (index - 1)
			return { x = x, y = top, w = index == count and rx + rw - x or step - dpad_gap, h = sys_h }
		end
		local map_btn = no_minimap and systemButton(1) or nil
		local bag_btn, skills_btn, menu_btn = systemButton(count - 2), systemButton(count - 1), systemButton(count)
		local page_h = math.floor(util.bound(sh * 0.105 * hud_scale, dp(36), dp(46)))
		local tr_bottom = top + sys_h
		local minimap_rect, mm_scale = nil, 0.45
		local sb_ladder = SIDEBAR_HOTBAR_LADDER[hk_preset_key] or SIDEBAR_HOTBAR_LADDER.standard
		-- Spend spare height on paging only after reserving readable rows and the natural minimap.
		local rows = sb_ladder[1][2]
		local map_limit = math.min(rw * 0.65, sh * 0.19)
		local map_h = no_minimap and 0 or math.floor(math.min(map_limit, mm_h_raw * 0.76, mm_h_raw * rw / mm_w_raw))
		local grid_budget = qy - tr_bottom - gap * 3 - hk_border * 2 - (no_minimap and 0 or gap)
		page_h = math.max(dp(28), math.min(page_h, grid_budget - map_h - dp(40) * rows))
		if not no_minimap then
			local budget = grid_budget - page_h - dp(40) * 4
			local box_h = math.min(map_limit, math.max(dp(34), budget))
			mm_scale = math.min(rw / mm_w_raw, box_h / mm_h_raw, 0.76)
			local w, h = math.floor(mm_w_raw * mm_scale), math.floor(mm_h_raw * mm_scale)
			minimap_rect = { x = rx + math.floor((rw - w) / 2), y = tr_bottom + gap, w = w, h = h }
			tr_bottom = minimap_rect.y + h
		end
		local tr_rect = { x = rx, y = top, w = rw, h = tr_bottom - top }
		local t_bar_h = sys_h
		local avail_hk_h = qy - (tr_bottom + gap) - page_h - gap * 2 - hk_border * 2
		local sb_cols, sb_rows = 3, 4
		local max_slot_w = math.floor((rw - hk_border * 2) / sb_cols)
		local max_slot_h = math.floor(avail_hk_h / sb_rows)
		local chosen_sb = false
		for li = 1, #sb_ladder do
			local cand_c = sb_ladder[li][1]
			local cand_r = sb_ladder[li][2]
			local cw = math.floor((rw - hk_border * 2) / cand_c)
			local ch = math.floor(avail_hk_h / cand_r)
			local minimum = li == #sb_ladder and 20 or math.max(20, math.floor(dp(cand_r > 4 and 36 or 40)))
			if cw >= minimum and ch >= minimum then
				sb_cols, sb_rows = cand_c, cand_r
				max_slot_w, max_slot_h = cw, ch
				chosen_sb = true
				break
			end
		end
		local sidebar_fits = chosen_sb and (max_slot_h >= 20) and (max_slot_w >= 20)
			and (tl_rect.y + tl_rect.h + gap <= bl_rect.y)
		if sidebar_fits then
		local sidebar_slot_cap = math.floor(dp(76) * hud_scale + 0.5)
		local slot_s = math.max(20, math.min(math.max(dp(40), sidebar_slot_cap), max_slot_w, max_slot_h))
		local hw = slot_s * sb_cols
		local hh = slot_s * sb_rows
		local hx = rx + math.floor((rw - hw) * 0.5)
		local hy = qy - gap - hk_border - hh
		local hotkeys = { x = hx, y = hy, w = hw, h = hh, cols = sb_cols, rows = sb_rows, slot_s = slot_s, icon_s = math.max(12, slot_s - 8), preset = hk_preset_key }
		local page_y = math.max(tr_bottom + gap, hy - hk_border - gap - page_h)
		local label_min = math.max(32, math.floor(rw * 0.22))
		local page_btn_w = math.min(math.max(32, math.floor(rw * 0.37)), math.floor((rw - label_min) / 2) - dpad_gap)
		local prev_btn = { x = rx, y = page_y, w = page_btn_w, h = page_h }
		local next_btn = { x = rx + rw - page_btn_w, y = page_y, w = page_btn_w, h = page_h }
		local label_x = rx + page_btn_w + dpad_gap
		local page_label = { x = label_x, y = page_y, w = next_btn.x - dpad_gap - label_x, h = page_h }
		local br_rect = { x = rx, y = page_y, w = rw, h = bottom_y - page_y }

		local t_y = bag_btn.y
		if hy - hk_border >= page_y + page_h + gap then
		local t_gap = math.max(2, dpad_gap)
		local t_nav_w = math.floor((rw - t_gap * 3) * 0.23)
		local t_cancel_w = t_nav_w
		local t_cast_w = rw - t_cancel_w - t_nav_w * 2 - t_gap * 3
		local t_cancel_btn = { x = rx, y = t_y, w = t_cancel_w, h = t_bar_h }
		local t_prev_btn = { x = t_cancel_btn.x + t_cancel_w + t_gap, y = t_y, w = t_nav_w, h = t_bar_h }
		local t_next_btn = { x = t_prev_btn.x + t_nav_w + t_gap, y = t_y, w = t_nav_w, h = t_bar_h }
		local cast_btn = { x = t_next_btn.x + t_nav_w + t_gap, y = t_y, w = t_cast_w, h = t_bar_h }
		local block_rect = { x = rx, y = t_y, w = rw, h = t_bar_h }
		local t_info_rect = _M.computeTargetingInfoRect(
			{ x = sx, y = sy, w = sw, h = sh },
			{ is_sidebar = true, map_rect = map_rect, gap = gap },
			nil,
			dp
		)
		local targeting = {
			bar = t_info_rect,
			info_rect = t_info_rect,
			block_rect = block_rect,
			cancel_btn = t_cancel_btn,
			prev_btn = t_prev_btn,
			next_btn = t_next_btn,
			cast_btn = cast_btn,
		}

		local places = {
			player = { x = lx, y = card_top, scale = pf_scale, a = 1 },
			resources = { x = lx, y = card_top, scale = pf_scale, a = 1 },
			minimap = { x = minimap_rect and minimap_rect.x or rx, y = minimap_rect and minimap_rect.y or top, scale = mm_scale, a = 1 },
			buffs = { x = buffs_x, y = buffs_y, scale = buff_scale, a = (buffs_h > 0) and 1 or 0 },
			party = { x = party_x, y = party_y, scale = pf_scale, a = (party_h > 0) and 1 or 0 },
			gamelog = { x = lx, y = log_y, w = log_w, h = log_h, scale = 1, a = (log_h > 1) and 1 or 0 },
			chatlog = { x = sx, y = sy, w = 1, h = 1, scale = 1, a = 0 },
			mainicons = { x = sx + sw, y = sy + sh, scale = 1, a = 0 },
			hotkeys = { x = hotkeys.x, y = hotkeys.y, w = hotkeys.w, h = hotkeys.h, scale = 1, a = 1 },
		}

		return {
			safe = { x = sx, y = sy, w = sw, h = sh },
			layout_mode = "sidebar",
			handedness = skill_side,
			effective_zra_anchor = effective,
			zra_rect = { x = qx, y = row_y, w = width, h = qbtn_h },
			is_sidebar = true,
			is_tablet_canvas = is_tablet_canvas,
			left_rail = left_rail,
			right_rail = right_rail,
			map_rect = map_rect,
			party_rect = party_rect,
			buffs_rect = buffs_rect,
			map_effects_rect = map_effects_rect,
			log_font_h = log_font_h,
			gap = gap,
			dpad_gap = dpad_gap,
			pf_scale = pf_scale,
			mm_scale = mm_scale,
			hud_scale = hud_scale,
			dpad_visible = dpad_visible,
			no_minimap = no_minimap,
			places = places,
			portrait = portrait,
			player_card = player_card,
			levelup_btn = badge,
			minimap_rect = minimap_rect,
			map_btn = map_btn,
			menu_btn = menu_btn,
			bag_btn = bag_btn,
			skills_btn = skills_btn,
			zoom_out_btn = nil,
			zoom_in_btn = nil,
			targeting = targeting,
			dpad = dpad,
			dpad_toggle = nil,
			z_btn = z_btn,
			r_btn = r_btn,
			autofight_btn = autofight_btn,
			wait_btn = wait_btn,
			hotkeys = hotkeys,
			prev_btn = prev_btn,
			next_btn = next_btn,
			page_label = page_label,
			pill_bounds = pill_bounds,
			tl_rect = tl_rect,
			tr_rect = tr_rect,
			bl_rect = bl_rect,
			br_rect = br_rect,
		}
		end
		end
	end

	-- Top-left: minimal compact player info card (replaces Minimalist 381x191 frame)
	local pf_scale = util.bound(sh / 760, 0.55, 0.90)
	local card_w_cap = is_tablet_canvas and math.floor(dp(280)) or math.floor(dp(188))
	local card_w = math.max(168, math.min(card_w_cap, math.floor(sw * 0.28)))
	local tl_h = math.min(math.floor(sh * 0.28), math.floor(dp(96)))
	local card_h = math.min(tl_h, math.max(58, math.floor(dp(64))))
	local portrait = { x = sx, y = sy, w = card_w, h = card_h }
	local player_card = { x = sx, y = sy, w = card_w, h = card_h }
	local badge = reserveLevelupBadge(player_card, portrait, dp, opts.has_levelup)
	local buffs_x = sx + card_w + gap
	local buffs_y = sy
	local party_x = sx
	local party_y = sy + math.floor(dp(106))
	local tl_rect = { x = sx, y = sy, w = math.min(sw, card_w), h = tl_h }

	-- Top-right: compact minimap (collapsible) + Menu, Bag and Use
	local sys_min = math.max(26, math.floor((is_tablet_canvas and dp(38) or dp34) * hud_scale + 0.5))
	local sys_max = math.max(sys_min, math.floor((is_tablet_canvas and dp(44) or dp38) * hud_scale + 0.5))
	local sys_h = math.min(sys_max, math.max(sys_min, math.floor(sh * 0.10 * hud_scale)))
	sys_h = math.min(sys_h, math.floor((sh - gap * 4) * 0.20))
	local sys_w = math.max(sys_h, math.floor(dp(42) * hud_scale + 0.5))
	local menu_w = math.max(sys_w, math.floor(dp(44) * hud_scale + 0.5))
	local mm_min = math.floor(82 * hud_scale + 0.5)
	local mm_max = math.floor(132 * hud_scale + 0.5)
	local mm_target = math.max(mm_min, math.min(mm_max, math.floor(sh * 0.21 * hud_scale)))
	local mm_scale = util.bound(mm_target / mm_w_raw, 0.30, 0.76)
	local mm_w = math.floor(mm_w_raw * mm_scale)
	local mm_h = math.floor(mm_h_raw * mm_scale)

	local menu_btn, minimap_rect, map_btn, row1_bottom, row1_left
	local row2_y, skills_btn, bag_btn
	local tl_right = tl_rect.x + tl_rect.w
	local tr_left, tr_bottom, tr_rect
	local eff_mm_scale = mm_scale
	local function rebuildTopRight(cur_sys_h, cur_no_mm)
		eff_mm_scale = mm_scale
		local max_tr_w = math.max(40, (sx + sw) - (tl_right + gap))
		if cur_no_mm then
			minimap_rect = nil
			-- Batch 77: Single sleek top-right row [ Map ][ Bag ][ Skills ][ Menu ]
			local sx_menu = sx + sw - menu_w
			local sx_skills = sx_menu - gap - sys_w
			local sx_bag = sx_skills - gap - sys_w
			local sx_map = sx_bag - gap - sys_w
			if sx_map >= tl_right + gap and sx_map >= sx then
				menu_btn = { x = sx_menu, y = sy, w = menu_w, h = cur_sys_h }
				skills_btn = { x = sx_skills, y = sy, w = sys_w, h = cur_sys_h }
				bag_btn = { x = sx_bag, y = sy, w = sys_w, h = cur_sys_h }
				map_btn = { x = sx_map, y = sy, w = sys_w, h = cur_sys_h }
				tr_left = map_btn.x
				tr_bottom = sy + cur_sys_h
				tr_rect = { x = tr_left, y = sy, w = (sx + sw) - tr_left, h = tr_bottom - sy }
				return
			end
		end
		-- 2-row layout (minimap ON or ultra-narrow wrap): clamp widths to remaining horizontal space right of tl_rect
		local w2 = math.max(16, math.min(sys_w, math.floor((max_tr_w - gap) / 2)))
		local mw2 = math.max(16, math.min(menu_w, math.max(w2, max_tr_w - gap - w2)))
		if w2 + gap + mw2 > max_tr_w then
			mw2 = math.max(16, max_tr_w - gap - w2)
		end
		menu_btn = { x = sx + sw - mw2, y = sy, w = mw2, h = cur_sys_h }
		if not cur_no_mm then
			local mm_w_eff = math.min(mm_w, math.max(24, max_tr_w - gap - mw2))
			local mm_ratio = (mm_w > 0) and (mm_w_eff / mm_w) or 1
			local mm_h_eff = math.max(24, math.floor(mm_h * mm_ratio + 0.5))
			eff_mm_scale = mm_scale * mm_ratio
			minimap_rect = { x = menu_btn.x - gap - mm_w_eff, y = sy, w = mm_w_eff, h = mm_h_eff }
			map_btn = nil
			row1_bottom = sy + math.max(cur_sys_h, mm_h_eff)
			row1_left = minimap_rect.x
		else
			map_btn = { x = menu_btn.x - gap - w2, y = sy, w = w2, h = cur_sys_h }
			minimap_rect = nil
			row1_bottom = sy + cur_sys_h
			row1_left = map_btn.x
		end
		row2_y = row1_bottom + gap
		skills_btn = { x = sx + sw - w2, y = row2_y, w = w2, h = cur_sys_h }
		bag_btn = { x = skills_btn.x - gap - w2, y = row2_y, w = w2, h = cur_sys_h }
		tr_left = math.min(row1_left, bag_btn.x)
		tr_bottom = row2_y + cur_sys_h
		tr_rect = { x = tr_left, y = sy, w = (sx + sw) - tr_left, h = tr_bottom - sy }
	end
	rebuildTopRight(sys_h, no_minimap)

	-- Bottom-left (Batch 77 Plan A): compact discrete 3x3 D-pad + sleek single column [Z, R] + gap + [Atk]
	-- (dpad_toggle moved to Menu -> Toggle D-Pad & Mobile Settings; compact row when D-pad hidden)
	local dpad_min = math.max(28, math.floor(34 * hud_scale + 0.5))
	local dpad_max = math.max(dpad_min, math.floor(dp(48) * hud_scale + 0.5))
	local dpad_cell_max_h = math.max(28, math.floor((sh - tl_rect.h - gap * 2 - dpad_gap * 2) / 3))
	local dpad_cell = math.max(dpad_min, math.min(dpad_max, math.floor(sh * 0.105 * hud_scale)))
	dpad_cell = math.max(28, math.min(math.max(key_min, dpad_cell), dpad_cell_max_h))
	local dpad, dpad_toggle, z_btn, r_btn, autofight_btn, wait_btn, bl_rect, btn_s
	dpad_toggle = nil
	local function rebuildBottomLeft(cell, vis)
		btn_s = cell
		local d_size = cell * 3 + dpad_gap * 2
		dpad, wait_btn, dpad_toggle = nil, nil, nil
		local want_combat_gap = math.max(dpad_gap * 2 + 4, math.floor(dp(10)))
		if vis then
			local dp_y = sy + sh - d_size
			dpad = { x = sx, y = dp_y, w = d_size, h = d_size, cell = cell, gap = dpad_gap }
			local col_x = sx + d_size + gap
			-- Clamp visual separation gap on tiny screens so buttons stay >= 26px whenever d_size allows
			local max_gap_for_min_btn = math.max(dpad_gap, d_size - dpad_gap - 26 * 3)
			local combat_gap = math.max(dpad_gap, math.min(want_combat_gap, max_gap_for_min_btn))
			local avail_h = math.max(36, d_size - dpad_gap - combat_gap)
			local available = dp_y + d_size - (tl_rect.y + tl_rect.h + gap)
			local col_bh = math.max(12, math.floor(avail_h / 3), math.min(btn_s, key_min, math.floor((available - dpad_gap - combat_gap) / 3)))
			dp_y = math.min(dp_y, sy + sh - 3 * col_bh - dpad_gap - combat_gap)
			z_btn = { x = col_x, y = dp_y, w = btn_s, h = col_bh }
			r_btn = { x = col_x, y = dp_y + col_bh + dpad_gap, w = btn_s, h = col_bh }
			autofight_btn = { x = col_x, y = sy + sh - col_bh, w = btn_s, h = col_bh }
			bl_rect = { x = sx, y = dp_y, w = (col_x + btn_s) - sx, h = sy + sh - dp_y }
		else
			local by = sy + sh - btn_s
			local row_combat_gap = math.max(dpad_gap, math.min(want_combat_gap, math.max(dpad_gap, math.floor(sw * 0.03))))
			wait_btn = { x = sx, y = by, w = btn_s, h = btn_s }
			z_btn = { x = wait_btn.x + btn_s + dpad_gap, y = by, w = btn_s, h = btn_s }
			r_btn = { x = z_btn.x + btn_s + dpad_gap, y = by, w = btn_s, h = btn_s }
			autofight_btn = { x = r_btn.x + btn_s + row_combat_gap, y = by, w = btn_s, h = btn_s }
			bl_rect = { x = sx, y = by, w = (autofight_btn.x + btn_s) - sx, h = btn_s }
		end
	end
	rebuildBottomLeft(dpad_cell, dpad_visible)

	-- Bottom-right: configurable floating hotbar (default "standard" 2x6 / 2x5 fallback;
	-- Batch 78 adds large 2x8, xlarge 3x6, max 3x8 with graceful step-down on narrow/short screens)
	local hk_gap = is_tablet_canvas and math.max(5, math.floor(dp(6))) or gap
	local min_center_gap = math.max(hk_gap * 2, 10)
	local max_br_w = math.max(120, sw - bl_rect.w - min_center_gap)
	local slot_min = math.max(28, math.floor(dp38 * hud_scale + 0.5))
	local slot_max = math.max(slot_min, math.floor((is_tablet_canvas and dp(60) or dp40) * hud_scale + 0.5))
	local t_bar_h_est = is_tablet_canvas
		and math.max(34, math.min(math.floor(dp(46)), math.floor(sh * 0.095)))
		or math.max(30, math.min(dp38, math.floor(sh * 0.095)))
	local hk_rows = 2
	local hk_cols = 6
	local slot_s, page_w

	if hk_preset_key == "standard" then
		slot_s = math.max(slot_min, math.min(slot_max, math.floor(sh * 0.11 * hud_scale)))
		slot_s = math.min(slot_s, math.floor((sh - tr_rect.h - hk_gap * 3 - hk_border * 2) / hk_rows))
		slot_s = math.max(28, slot_s)
		page_w = math.max(28, math.min(math.floor(dp(30)), slot_s))
		local needed_6 = slot_s * 6 + page_w * 2 + hk_gap * 2 + hk_border * 2
		if needed_6 > max_br_w then
			hk_cols = 5
			local needed_5 = slot_s * 5 + page_w * 2 + hk_gap * 2 + hk_border * 2
			if needed_5 > max_br_w then
				local per = math.max(28, math.floor((max_br_w - hk_gap * 2 - hk_border * 2 - page_w * 2) / hk_cols))
				slot_s = per
				page_w = math.min(page_w, per)
			end
		end
	else
		local fl_ladder = FLOAT_HOTBAR_LADDER[hk_preset_key] or FLOAT_HOTBAR_LADDER.large
		local min_readable_s = 24
		local base_page_w = math.max(24, math.min(math.floor(dp(28)), slot_max))
		local avail_v_all = math.max(48, sh - tr_rect.h - hk_gap * 3 - hk_border * 2)
		local picked = false
		for li = 1, #fl_ladder do
			local cr = fl_ladder[li][1]
			local cc = fl_ladder[li][2]
			local v_budget = (cr >= 3) and math.max(48, avail_v_all - t_bar_h_est - gap) or avail_v_all
			local max_s_h = math.floor(v_budget / cr)
			local cand_pw = math.min(base_page_w, math.max(20, max_s_h))
			local max_s_w = math.floor((max_br_w - hk_gap * 2 - hk_border * 2 - cand_pw * 2) / cc)
			local cand_s = math.min(slot_max, max_s_w, max_s_h)
			if cand_s >= min_readable_s then
				hk_rows, hk_cols = cr, cc
				slot_s = cand_s
				page_w = math.max(20, math.min(cand_pw, slot_s))
				picked = true
				break
			end
		end
		if not picked then
			hk_rows, hk_cols = 2, 5
			page_w = math.max(16, math.min(base_page_w, 28))
			local per_w = math.floor((max_br_w - hk_gap * 2 - hk_border * 2 - page_w * 2) / hk_cols)
			local per_h = math.floor(avail_v_all / hk_rows)
			slot_s = math.max(20, math.min(slot_max, per_w, per_h))
			page_w = math.min(page_w, slot_s)
		end
	end

	-- Fit the grid first. Only spend leftover width on larger page controls.
	local preferred_page = hk_preset_key == "standard" and dp(is_tablet_canvas and 44 or 40)
		or dp(is_tablet_canvas and 42 or 38)
	local page_room = math.floor((max_br_w - hk_gap * 2 - hk_border * 2 - hk_cols * slot_s) / 2)
	page_w = math.max(page_w, math.min(preferred_page, page_room))

	local prev_btn, page_label, next_btn, hotkeys, br_rect
	local function rebuildBottomRight(s, pw, cols, rows)
		rows = rows or hk_rows
		local hw = s * cols
		local hh = s * rows
		local icon_s = math.max(12, s - 8)
		local lh = math.min(math.max(18, dp(13)), math.floor(hh * 0.25))
		local nx = sx + sw - pw
		local hx = nx - hk_gap - hk_border - hw
		local hy = sy + sh - hh - hk_border
		local px = hx - hk_border - hk_gap - pw
		prev_btn = { x = px, y = hy, w = pw, h = hh }
		page_label = { x = nx, y = hy, w = pw, h = lh }
		next_btn = { x = nx, y = hy + lh + 2, w = pw, h = math.max(12, hh - lh - 2) }
		hotkeys = { x = hx, y = hy, w = hw, h = hh, cols = cols, rows = rows, slot_s = s, icon_s = icon_s, preset = hk_preset_key }
		br_rect = { x = px, y = hy - hk_border, w = (sx + sw) - px, h = (sy + sh) - (hy - hk_border) }
	end
	rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)

	-- M2: Guard against bottom-left / bottom-right overlap on ultra-narrow safe areas
	-- (e.g. 360x240 at hud_scale=1.12). Only triggers when actual overlap occurs.
	local min_bottom_gap = math.max(gap, 4)
	if bl_rect.x + bl_rect.w + min_bottom_gap > br_rect.x and hk_cols > 6 then
		hk_cols = 6
		rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
	end
	if bl_rect.x + bl_rect.w + min_bottom_gap > br_rect.x then
		hk_cols = 5
		local bl_cells = 4
		local row_cg = math.max(dpad_gap, math.min(math.max(dpad_gap * 2 + 4, math.floor(dp(10))), math.max(dpad_gap, math.floor(sw * 0.03))))
		local bl_overhead = dpad_visible and (dpad_gap * 2 + gap) or (dpad_gap * 2 + row_cg)
		local br_overhead = hk_gap * 2 + hk_border * 2
		local avail_px = sw - bl_overhead - br_overhead - min_bottom_gap
		-- Preserve quick-action reach before scaling both clusters on tiny canvases.
		local key_budget = avail_px - key_min * bl_cells
		if key_budget >= 16 * hk_cols + 24 and dpad_cell >= key_min then
			dpad_cell = key_min
			page_w = math.min(page_w, math.max(12, math.floor(key_budget / (hk_cols + 2))))
			slot_s = math.min(slot_s, math.floor((key_budget - page_w * 2) / hk_cols))
		end
		local cur_px = dpad_cell * bl_cells + slot_s * hk_cols + page_w * 2
		if cur_px > 0 and avail_px < cur_px then
			local ratio = math.max(0.35, avail_px / cur_px)
			dpad_cell = math.max(16, math.floor(dpad_cell * ratio))
			slot_s = math.max(20, math.floor(slot_s * ratio))
			page_w = math.max(16, math.min(slot_s, math.floor(page_w * ratio)))
		end
		while dpad_cell * bl_cells + slot_s * hk_cols + page_w * 2 > avail_px do
			if slot_s >= dpad_cell and slot_s > 16 then
				slot_s = slot_s - 1
			elseif dpad_cell > 14 then
				dpad_cell = dpad_cell - 1
			elseif page_w > 12 then
				page_w = page_w - 1
			else
				break
			end
		end
		if dpad_cell * bl_cells + slot_s * hk_cols + page_w * 2 > avail_px and dpad_visible then
			dpad_visible = false
		end
		rebuildBottomLeft(dpad_cell, dpad_visible)
		rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
	end

	-- N153: Guard against vertical overlap between top-right / bottom-right
	-- (e.g. wrapped system buttons on 400x240, dp=1.5, hud_scale=1.12, or 3-row hotbars) and top-left / bottom-left.
	local function rectsOverlapH(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w
	end
	local min_v_gap = math.max(gap, 4)
	if tr_rect.y + tr_rect.h + min_v_gap > br_rect.y and rectsOverlapH(tr_rect, br_rect) then
		local cur_sys_h = sys_h
		if hk_rows > 2 then
			hk_rows = 2
			rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
		end
		if tr_rect.y + tr_rect.h + min_v_gap > br_rect.y and rectsOverlapH(tr_rect, br_rect) and not no_minimap then
			no_minimap = true
			rebuildTopRight(cur_sys_h, no_minimap)
		end
		while tr_rect.y + tr_rect.h + min_v_gap > br_rect.y and rectsOverlapH(tr_rect, br_rect) do
			if slot_s > 16 and slot_s * hk_rows >= cur_sys_h then
				slot_s = slot_s - 1
				page_w = math.min(page_w, slot_s)
				rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
			elseif cur_sys_h > 18 then
				cur_sys_h = cur_sys_h - 1
				rebuildTopRight(cur_sys_h, no_minimap)
			elseif slot_s > 16 then
				slot_s = slot_s - 1
				page_w = math.min(page_w, slot_s)
				rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
			else
				break
			end
		end
		sys_h = cur_sys_h
	end
	if tl_rect.y + tl_rect.h + min_v_gap > br_rect.y and rectsOverlapH(tl_rect, br_rect) then
		if hk_rows > 2 then
			hk_rows = 2
			rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
		end
		while tl_rect.y + tl_rect.h + min_v_gap > br_rect.y and rectsOverlapH(tl_rect, br_rect) and slot_s > 16 do
			slot_s = slot_s - 1
			page_w = math.min(page_w, slot_s)
			rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
		end
	end
	if tl_rect.y + tl_rect.h + min_v_gap > bl_rect.y and rectsOverlapH(tl_rect, bl_rect) then
		local avail_bl_h = sh - tl_rect.h - min_v_gap
		if dpad_visible then
			local new_cell = math.floor((avail_bl_h - dpad_gap * 2) / 3)
			if new_cell < 16 then
				dpad_visible = false
				dpad_cell = math.max(16, math.min(dpad_cell, avail_bl_h))
			else
				dpad_cell = math.min(dpad_cell, new_cell)
			end
		else
			dpad_cell = math.max(16, math.min(dpad_cell, avail_bl_h))
		end
		rebuildBottomLeft(dpad_cell, dpad_visible)
	end

	-- Targeting HUD layout (floating mode): compact bar [Cancel] [<] [>] [CAST] pinned
	-- directly above hotbar so the hotbar stays visible and never jumps during targeting.
	local t_hgap = math.max(4, math.floor(dp(5)))
	local t_bar_h = t_bar_h_est
	local t_nav_w = is_tablet_canvas
		and math.max(34, math.min(math.floor(dp(44)), math.floor(sw * 0.08)))
		or math.max(28, math.min(math.floor(dp(36)), math.floor(sw * 0.08)))
	local t_cancel_w = is_tablet_canvas
		and math.max(56, math.min(math.floor(dp(78)), math.floor(sw * 0.14)))
		or math.max(48, math.min(math.floor(dp(64)), math.floor(sw * 0.14)))
	local t_cast_w = is_tablet_canvas
		and math.max(68, math.min(math.floor(dp(102)), math.floor(sw * 0.18)))
		or math.max(56, math.min(math.floor(dp(84)), math.floor(sw * 0.18)))
	-- Batch 78r: Constrain floating targeting buttons horizontally strictly right of bl_rect
	local t_min_x = math.max(sx, bl_rect.x + bl_rect.w + gap)
	local t_avail_w = math.max(40, (sx + sw) - t_min_x)
	local t_total_w = t_cancel_w + t_nav_w * 2 + t_cast_w + t_hgap * 3
	if t_total_w > t_avail_w then
		t_hgap = math.max(2, math.min(t_hgap, math.floor(t_avail_w * 0.02)))
		local usable = math.max(32, t_avail_w - t_hgap * 3)
		local sum_w = t_cancel_w + t_nav_w * 2 + t_cast_w
		local scale = usable / sum_w
		t_nav_w = math.max(8, math.floor(t_nav_w * scale))
		t_cancel_w = math.max(10, math.floor(t_cancel_w * scale))
		t_cast_w = math.max(10, usable - t_cancel_w - t_nav_w * 2)
		while t_cancel_w + t_nav_w * 2 + t_cast_w > usable do
			if t_cast_w >= t_cancel_w and t_cast_w > 8 then
				t_cast_w = t_cast_w - 1
			elseif t_cancel_w > 8 then
				t_cancel_w = t_cancel_w - 1
			elseif t_nav_w > 6 then
				t_nav_w = t_nav_w - 1
			else
				break
			end
		end
		t_total_w = t_cancel_w + t_nav_w * 2 + t_cast_w + t_hgap * 3
	end
	-- Batch 78 + 78r: Ensure targeting bar above 3-row/expanded hotbars never overlaps tr_rect or tl_rect
	local t_est_left = math.min(br_rect.x, (sx + sw) - t_total_w)
	local t_min_y = tr_rect.y + tr_rect.h + gap
	if t_est_left < tl_rect.x + tl_rect.w then
		t_min_y = math.max(t_min_y, tl_rect.y + tl_rect.h + gap)
	end
	if br_rect.y - gap - t_bar_h < t_min_y then
		if hk_rows > 2 then
			hk_rows = 2
			rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
		end
		local avail_t_h = br_rect.y - gap - t_min_y
		if avail_t_h < t_bar_h and avail_t_h >= 20 then
			t_bar_h = avail_t_h
		elseif avail_t_h < 20 then
			while br_rect.y - gap - 20 < t_min_y and slot_s > 16 do
				slot_s = slot_s - 1
				page_w = math.min(page_w, slot_s)
				rebuildBottomRight(slot_s, page_w, hk_cols, hk_rows)
			end
			t_bar_h = math.max(16, math.min(t_bar_h, math.max(16, br_rect.y - gap - t_min_y)))
		end
	end
	local t_y = math.max(t_min_y, br_rect.y - gap - t_bar_h)
	if t_y + t_bar_h > br_rect.y then
		t_bar_h = math.max(12, br_rect.y - gap - t_y)
	end
	local cast_btn = { x = sx + sw - t_cast_w, y = t_y, w = t_cast_w, h = t_bar_h }
	local t_next_btn = { x = cast_btn.x - t_hgap - t_nav_w, y = t_y, w = t_nav_w, h = t_bar_h }
	local t_prev_btn = { x = t_next_btn.x - t_hgap - t_nav_w, y = t_y, w = t_nav_w, h = t_bar_h }
	local t_cancel_btn = { x = math.max(t_min_x, t_prev_btn.x - t_hgap - t_cancel_w), y = t_y, w = t_cancel_w, h = t_bar_h }
	local block_left = math.min(br_rect.x, t_cancel_btn.x)
	local block_rect = { x = block_left, y = t_y, w = (sx + sw) - block_left, h = (sy + sh) - t_y }
	local targeting = {
		block_rect = block_rect,
		cancel_btn = t_cancel_btn,
		prev_btn = t_prev_btn,
		next_btn = t_next_btn,
		cast_btn = cast_btn,
	}

	-- Combat log summary above bottom-left (3 lines on phones, up to 6 lines on tablets; strictly clamped between tl_rect and bl_rect)
	local log_lines = is_tablet_canvas and 6 or 3
	local log_pad = is_tablet_canvas and 10 or 8
	local log_min_y = tl_rect.y + tl_rect.h + gap
	local log_max_y = bl_rect.y - gap
	local log_avail = log_max_y - log_min_y
	local log_h, log_y, log_a
	if log_avail >= log_font_h + 4 then
		log_h = math.min(log_font_h * log_lines + log_pad, log_avail)
		log_y = math.max(log_min_y, log_max_y - log_h)
		log_a = 1
	else
		log_h = 0
		log_y = sy + sh
		log_a = 0
	end
	local log_w = math.min(math.max(160, math.min(math.floor(sw * 0.42), 520)), block_rect.x - gap - sx, bl_rect.w)
	if log_h > 0 and log_y < tr_rect.y + tr_rect.h + gap then
		log_w = math.min(log_w, math.max(120, tr_rect.x - gap - sx))
	end

	local pill_bounds = { bl = bl_rect, br = br_rect, tl = tl_rect, tr = tr_rect, area = { x = sx, y = sy, w = sw, h = sh }, dp = dp }

	local eff_scale = util.bound(pf_scale * 0.88, 0.55, 0.85)
	local eff_icon_px = math.max(24, math.ceil(40 * eff_scale))
	local eff_max_right = (tr_rect and tr_rect.x or (sx + sw)) - gap
	local eff_w = math.max(0, eff_max_right - buffs_x)
	local map_effects_rect = {
		x = buffs_x,
		y = buffs_y,
		w = eff_w,
		h = eff_icon_px * 2,
		scale = eff_scale,
		icon_px = eff_icon_px,
		max_rows = 2,
	}

	local places = {
		player = { x = sx, y = sy, scale = pf_scale, a = 1 },
		resources = { x = sx, y = sy, scale = pf_scale, a = 1 },
		minimap = { x = minimap_rect and minimap_rect.x or (sx + sw - mm_w), y = sy, scale = eff_mm_scale, a = 1 },
		buffs = { x = buffs_x, y = buffs_y, scale = eff_scale, a = 1 },
		party = { x = party_x, y = party_y, scale = pf_scale, a = 1 },
		gamelog = { x = sx, y = log_y, w = log_w, h = log_h, scale = 1, a = log_a },
		chatlog = { x = sx, y = sy, w = 1, h = 1, scale = 1, a = 0 },
		mainicons = { x = sx + sw, y = sy + sh, scale = 1, a = 0 },
		hotkeys = { x = hotkeys.x, y = hotkeys.y, w = hotkeys.w, h = hotkeys.h, scale = 1, a = 1 },
	}

	return finishFloatingLayout({
		safe = { x = sx, y = sy, w = sw, h = sh },
		handedness = skill_side,
		layout_mode = "floating",
		is_sidebar = false,
		is_tablet_canvas = is_tablet_canvas,
		left_rail = nil,
		right_rail = nil,
		map_rect = nil,
		map_effects_rect = map_effects_rect,
		gap = gap,
		dpad_gap = dpad_gap,
		log_font_h = log_font_h,
		floating_log_lines = log_lines,
		floating_log_pad = log_pad,
		log_rect = places.gamelog,
		pf_scale = pf_scale,
		mm_scale = eff_mm_scale,
		hud_scale = hud_scale,
		dpad_visible = dpad_visible,
		no_minimap = no_minimap,
		places = places,
		portrait = portrait,
		player_card = player_card,
		levelup_btn = badge,
		minimap_rect = minimap_rect,
		map_btn = map_btn,
		menu_btn = menu_btn,
		bag_btn = bag_btn,
		skills_btn = skills_btn,
		zoom_out_btn = nil,
		zoom_in_btn = nil,
		targeting = targeting,
		dpad = dpad,
		dpad_toggle = nil,
		z_btn = z_btn,
		r_btn = r_btn,
		autofight_btn = autofight_btn,
		wait_btn = wait_btn,
		hotkeys = hotkeys,
		prev_btn = prev_btn,
		next_btn = next_btn,
		page_label = page_label,
		pill_bounds = pill_bounds,
		tl_rect = tl_rect,
		tr_rect = tr_rect,
		bl_rect = bl_rect,
		br_rect = br_rect,
	}, anchor, dp)
end

-- Turn Tracker 1.1.0 wraps Minimalist.display and calls this virtual method
-- inside its transform. Keep the wrapper and other extensions, but leave drawing
-- to the player card. Desktop hover zones and actor annotations have no owner here.
local function mobileTurnTracker(self)
	self.turntracker_highlight = nil
end

-- ZOmnibus calls this inside its desktop transform even when disabled.
-- Render the clock with the card instead, without a draggable mouse zone.
local function mobileWallClock()
	-- A restored game may not have been current during resetPlaces.
	local mouse = game.mouse
	if mouse and mouse:getZone("wall_clock") then mouse:unregisterZone("wall_clock") end
end

local function hasWallClock(addons, id)
	local add = addons and addons[id]
	local v = type(add) == "table" and add.addon_version
	return type(v) == "table" and add.short_name == id and add.superload
		and v[1] == 17 and v[2] == 9 and v[3] == 7
end

function _M:init()
	_M.migrateMapTapModeOnce()
	self.hk_subpage = 0
	if type(config) == "table" and type(config.settings) == "table" and config.settings.mobile_dpad_visible ~= nil then
		self.dpad_visible = (config.settings.mobile_dpad_visible == true)
	else
		self.dpad_visible = not isTabletScreen()
	end
	if type(config) == "table" and type(config.settings) == "table" and config.settings.mobile_show_minimap ~= nil then
		self.no_minimap = not (config.settings.mobile_show_minimap == true)
	else
		local safe = getSafeAreaSafe()
		local dp = util.dp or function(v) return v end
		self.no_minimap = not isTabletScreen(safe.w >= dp(900) and safe.h >= dp(600))
	end
	self.mobile_zoom = 1.0
	self._pinch_accum = 0
	self._pinch_token = nil
	if util and util.isMobileUI and util.isMobileUI() and type(config) == "table" and type(config.settings) == "table" then
		local saved_z = config.settings.mobile_map_zoom
		if isFiniteNumber(saved_z) and saved_z > 0 then
			self.mobile_zoom = _M.snapZoomStep(saved_z, DEFAULT_ZOOM_STEPS)
		end
	end
	self._cam_mode = "follow"
	self._map_panned = false
	self._panned_hostile = nil
	self._last_combat_target = nil
	self._pre_target_cam = nil
	self._cycle_anchor_entity = nil
	self._aoe_primary_hit_entity = nil
	self._aoe_selected_x = nil
	self._aoe_selected_y = nil
	self._blind_approach_steps = 0
	self._last_pan_level = nil
	self._last_pan_player = nil
	self._last_observed_life = nil
	self._low_hp_guard = nil
	self._sustain_watch = nil
	self._last_sustain_toast_rect = nil
	self._mobile_suppress_target_cam_snap = false
	self._map_tap_preview = nil
	self._pan_aborted = false
	self._pan_rx, self._pan_ry = 0, 0
	self._last_player_x, self._last_player_y = nil, nil
	self._inspect_card = nil
	self._target_info = nil
	self._mobile_zone_names = {}
	self._zone_gen = 0
	self._btn_pressed = {}
	self._btn_held = {}
	self._dpad_finger_cells = {}
	self._dpad_cancelled_fingers = {}
	self._dpad_hold_cancelled = nil
	self._dpad_suppress_next_tap = nil
	self._label_cache = {}
	self._label_cache_count = 0
	self._card_text_cache = {}
	self._last_card_h = nil
	self._frames = nil
	self._frames_ui = nil
	self._fonts_size = nil
	self._fonts_locale = nil
	self._has_glyph_font = false
	self._town_stores_cache = nil
	self._worldmap_goto_probe_cache = nil
	self._visible_hostile_cache = nil
	self._autofight_hostile_cache = nil

	Minimalist.init(self)
	-- Game:loaded constructs the HUD before the new game is necessarily current.
	local Game = package.loaded["mod.class.Game"] or game
	local addons = Game and Game.__mod_info and Game.__mod_info.addons
	if self.displayWallClock and self.mhandle_pos and self.mhandle_pos.wall_clock
		and (hasWallClock(addons, "zomnibus") or hasWallClock(addons, "zomnibus_lite")) then
		self.displayWallClock = mobileWallClock
	end
	if self.turntracker and self.mhandle_pos and self.mhandle_pos.turntracker and self.displayTurntracker then
		local tracker = addons and addons.turntracker
		local v = type(tracker) == "table" and tracker.addon_version
		if type(v) == "table" and v[1] == 1 and v[2] == 1 and v[3] == 0 then
			self.displayTurntracker = mobileTurnTracker
		end
	end

	-- Always keep HUD locked on mobile and ignore desktop uiset_minimalist saved positions
	self.locked = true
	self:resetPlaces()
	local _, h = core.display.size()
	self.map_h_stop = h or self.map_h_stop
end

function _M:syncAndroidGestureExclusionRects()
	if not (util and util.isAndroid and util.isAndroid()) then return false end
	if not (type(core) == "table" and type(core.game) == "table" and type(core.game.setAndroidGestureExclusionRects) == "function") then
		return false
	end
	local lay = self.layout
	if type(lay) ~= "table" then return false end

	local sx_scale, sy_scale = 1, 1
	if type(core.display) == "table" and type(core.display.size) == "function" then
		local lw, lh, _, _, _, _, pw, ph = core.display.size()
		if type(lw) == "number" and lw > 0 and type(pw) == "number" and pw > 0 then
			sx_scale = pw / lw
		end
		if type(lh) == "number" and lh > 0 and type(ph) == "number" and ph > 0 then
			sy_scale = ph / lh
		end
	end

	-- Prioritize active bottom-corner touch controls first so they stay within Android's 200dp/edge cap.
	local candidates = {
		lay.bl_rect,
		lay.br_rect,
		lay.tl_rect,
		lay.tr_rect,
		lay.zra_rect,
	}
	local rects = {}
	local sig_parts = {}
	for i = 1, #candidates do
		local r = candidates[i]
		if type(r) == "table" and type(r.x) == "number" and type(r.y) == "number"
				and type(r.w) == "number" and type(r.h) == "number" and r.w > 0 and r.h > 0 then
			local px = math.max(0, math.floor(r.x * sx_scale + 0.5))
			local py = math.max(0, math.floor(r.y * sy_scale + 0.5))
			local pw = math.max(1, math.floor(r.w * sx_scale + 0.5))
			local ph = math.max(1, math.floor(r.h * sy_scale + 0.5))
			rects[#rects + 1] = { x = px, y = py, w = pw, h = ph }
			sig_parts[#sig_parts + 1] = string.format("%d,%d,%d,%d", px, py, pw, ph)
		end
	end

	local sig = table.concat(sig_parts, ";")
	if sig == self._last_gesture_exclusion_sig then
		return false
	end
	self._last_gesture_exclusion_sig = sig
	pcall(core.game.setAndroidGestureExclusionRects, rects)
	return true
end

local function removeMapButton(self, mouse, name)
	-- Mouse keeps the last hovered callback even after unregisterZone.
	if mouse.last_m and mouse.last_m.name == name then mouse.last_m = nil end
	if mouse.unregisterZone then mouse:unregisterZone(name) end
	if self._btn_held then self._btn_held[name] = nil end
	if self._btn_pressed then self._btn_pressed[name] = nil end
end

function _M:_unregisterPillZones()
	local mouse = self._pill_mouse
	if not mouse then return end
	for _, p in ipairs(self._registered_pills) do
		removeMapButton(self, mouse, "mobile_pill_" .. p.id)
	end
	self._pill_mouse, self._registered_pills = nil, nil
end

function _M:_clearContextPills()
	self:_unregisterPillZones()
	self._active_pills, self._pill_snapshot = {}, nil
end

-- Compare actual object identities, including the terrain under a stationary
-- player. A new generation invalidates both held touches and open popups.
function _M:_contextSnapshot(actions)
	local player, level = game and game.player, game and game.level
	local map = level and level.map
	local x, y = player and player.x, player and player.y
	local session = game and game._target_session_id
	local mt = map and getmetatable(map)
	local terrain = x and y and mt and mt.__call and map(x, y, Map.TERRAIN)
	local prev = self._pill_snapshot
	if prev and prev.player == player and prev.level == level and prev.map == map and prev.terrain == terrain
		and prev.x == x and prev.y == y and prev.session == session and #prev.actions == #actions then
		local same = true
		for i, a in ipairs(actions) do
			local old = prev.actions[i]
			if a.id ~= old.id or a.label ~= old.label or a.object ~= old.object or a.destination ~= old.destination then
				same = false
				break
			end
		end
		if same then return prev end
	end
	self._pill_generation = (self._pill_generation or 0) + 1
	self._pill_snapshot = { player = player, level = level, map = map, terrain = terrain, x = x, y = y,
		session = session, actions = actions, generation = self._pill_generation }
	return self._pill_snapshot
end

function _M:_activateContextPill(p, snapshot)
	if not snapshot or self._pill_snapshot ~= snapshot or self:isTargeting() then return end
	local player, level = game.player, game.level
	if not player or player.dead or player ~= snapshot.player or level ~= snapshot.level then return end
	local live = _M.getContextPills(player, level, { map_panned = self._map_panned,
		alert_active = self:getSmartMapAlertState(player, level), uiset = self })
	if self:_contextSnapshot(live) ~= snapshot or stopRunningOrResting() then return end
	if p.entries then
		local items = {}
		for _, a in ipairs(p.entries) do items[#items + 1] = { name = a.label, pill = a } end
		local Dialog = require "engine.ui.Dialog"
		return Dialog:listPopup(mobileLabel("More", "更多"), mobileLabel("Choose an action", "选择操作"),
			items, 320, 240, function(item)
				if item and item.pill then self:_activateContextPill(item.pill, snapshot) end
			end)
	end
	for _, a in ipairs(live) do
		if a.id == p.id then
			if a.id == "recenter" then return self:recenterMap() end
			if a.id == "town_stores" then return self:openTownStoresDialog() end
			if a.id == "worldmap_goto" then return self:openWorldmapGotoDialog() end
			return triggerVirtual(a.action)
		end
	end
end

function _M:_placeContextPills(pills)
	local L = self.layout
	if #pills == 0 or self:isTargeting() then
		if self._pill_snapshot then self:_clearContextPills() end
		self._active_pills = {}
		return self._active_pills
	end
	local snapshot = self:_contextSnapshot(pills)
	local obstacles = {}
	local function avoid(r)
		if r then obstacles[#obstacles + 1] = r end
	end
	avoid(L.map_effects_rect)
	avoid(L.zra_rect)
	avoid(self._last_sustain_toast_rect)
	avoid(self._map_tap_preview and self._map_tap_preview.tile)
	for _, r in ipairs(self._offscreen_indicators or {}) do avoid(r) end
	if not L.is_sidebar then
		avoid(L.tl_rect)
		avoid(L.tr_rect)
		avoid(L.bl_rect)
		avoid(L.br_rect)
		avoid(L.places and L.places.gamelog)
	end
	local player, map = snapshot.player, snapshot.map
	local project = map and (map.getDisplayedTileToScreen or map.getTileToScreen)
	local tile
	if project and player and player.x and player.y then
		local x, y = project(map, player.x, player.y, false)
		local w, h = getMapZoomedTileSize(map)
		if x and y then tile = { x = x, y = y, w = w, h = h } end
	end
	local placed = _M.layoutContextPills(pills, L.pill_bounds, obstacles, tile, self._label_font)
	-- Compression can change which actions the overflow popup would contain.
	local count = placed[#placed] and placed[#placed].entries and #placed[#placed].entries or 0
	if snapshot.overflow and snapshot.overflow ~= count then
		self._pill_snapshot = nil
		snapshot = self:_contextSnapshot(pills)
	end
	snapshot.overflow = count
	for _, p in ipairs(placed) do
		p.capture_key = "mobile_pill_" .. p.id .. "_" .. snapshot.generation
		p.snapshot = snapshot
	end
	self._active_pills = placed
	return placed
end

function _M:resetPlaces()
	self:_resetMobilePlaces()
end

function _M:_resetMobilePlaces(minimap_override)
	self._last_zone_sig = nil
	self:_hidePreviewInspect()
	self:_clearContextPills()
	local prev_sidebar = self.layout and self.layout.is_sidebar or false
	local safe = getSafeAreaSafe()
	self.layout = _M.computeLayout(safe, {
		has_levelup = hasLevelupPoints(game and game.player),
		no_minimap = minimap_override,
		dpad_visible = self.dpad_visible,
		log_font_h = (self.logdisplay and self.logdisplay.fh) or self.init_font_h or 20,
	})
	if prev_sidebar and not self.layout.is_sidebar then
		self:_unregisterAllBuffZones()
		self._last_map_effects_strip = nil
	end
	self.effective_zra_anchor = self.layout.effective_zra_anchor
	self.no_minimap = self.layout.no_minimap
	if self.no_minimap and game and game.mouse and game.mouse.unregisterZone then
		game.mouse:unregisterZone("minimap")
	end
	self.places = self.layout.places
	if self.displayWallClock == mobileWallClock then
		self.places.wall_clock = {x=0, y=0, scale=1}
		if game and game.mouse and game.mouse.unregisterZone then game.mouse:unregisterZone("wall_clock") end
	end
	if self.displayTurntracker == mobileTurnTracker then
		self.places.turntracker = {x=0, y=0, scale=1, a=1}
	end
	if not (self.layout.hotkeys.cols == 5 and self.layout.hotkeys.rows == 2) then
		self.hk_subpage = 0
	end
	if game and game.player then
		self:_syncHotbarViewBounds(game.player)
	end
	self:syncAndroidGestureExclusionRects()
end

function _M:boundPlaces()
	-- Managed strictly by computeLayout within safe_area
end

function _M:saveSettings()
	-- Do not overwrite desktop tome.uiset_minimalist settings
end

function _M:switchLocked()
	self.locked = true
end

function _M:isLocked()
	return true
end

local function closeTopGameMenu()
	if not (game and type(game.dialogs) == "table" and type(game.unregisterDialog) == "function") then return end
	local top = game.dialogs[#game.dialogs]
	if top and (top.__CLASSNAME == "engine.dialogs.GameMenu" or top._NAME == "engine.dialogs.GameMenu") then
		game:unregisterDialog(top)
	end
end

local function hasQuickSwapSet(p)
	if type(p) ~= "table" or type(p.inven) ~= "table" then return false end
	if p.no_inventory_access or type(p.quickSwitchWeapons) ~= "function" then return false end
	local mh1 = p.INVEN_MAINHAND and p.inven[p.INVEN_MAINHAND]
	local mh2 = p.INVEN_QS_MAINHAND and p.inven[p.INVEN_QS_MAINHAND]
	local oh1 = p.INVEN_OFFHAND and p.inven[p.INVEN_OFFHAND]
	local oh2 = p.INVEN_QS_OFFHAND and p.inven[p.INVEN_QS_OFFHAND]
	if not (mh1 and mh2 and oh1 and oh2) then return false end
	local qs_keys = { p.INVEN_QS_MAINHAND, p.INVEN_QS_OFFHAND, p.INVEN_QS_PSIONIC_FOCUS, p.INVEN_QS_QUIVER }
	for i = 1, #qs_keys do
		local inv = qs_keys[i] and p.inven[qs_keys[i]]
		if type(inv) == "table" and #inv > 0 then return true end
	end
	return false
end

local function countControllablePartyMembers(party)
	if type(party) ~= "table" or type(party.m_list) ~= "table" then return 0 end
	local count = 0
	for i = 1, #party.m_list do
		local m = party.m_list[i]
		local def = party.members and party.members[m]
		if m and not m.dead and (not def or def.control == "full") then
			count = count + 1
		end
	end
	return count
end

--- Build dynamic, settings-aware bilingual Touch Controls Guide text.
function _M.buildTouchHelpText(opts)
	opts = opts or {}
	local s = (type(config) == "table" and type(config.settings) == "table") and config.settings or {}
	local zh
	if opts.zh ~= nil then zh = (opts.zh == true) else zh = isZhLocale() end
	local move_ctrl = opts.move_control or s.mobile_move_control or "dpad"
	local hud_layout = opts.hud_layout or s.mobile_hud_layout or "auto"
	local map_tap = opts.map_tap_mode or s.mobile_map_tap_mode or "smart"
	local lp_ms = tonumber(opts.long_press_ms or s.mobile_long_press_ms) or 380
	if lp_ms < 150 or lp_ms > 2000 or lp_ms ~= lp_ms then lp_ms = 380 end
	lp_ms = math.floor(lp_ms + 0.5)

	if zh then
		local move_lbl = (move_ctrl == "joystick") and "虚拟摇杆" or "方向键（D-Pad）"
		local layout_lbl = (hud_layout == "floating") and "悬浮全屏" or ((hud_layout == "sidebar") and "侧边栏" or "自动")
		local tap_lbl = (map_tap == "direct") and "单击直接移动"
			or ((map_tap == "disabled") and "已禁用地图点击移动"
				or ((map_tap == "confirm") and "始终点选预览，再点确认移动" or "智能（安全单击，遇敌二次确认）"))
		return table.concat({
			"#GOLD##{bold}#当前配置概览#{normal}##LAST#",
			("• 移动控制：#LIGHT_BLUE#%s#LAST#　• HUD 布局：#LIGHT_BLUE#%s#LAST#"):format(move_lbl, layout_lbl),
			("• 地图点击移动：#LIGHT_BLUE#%s#LAST#　• 长按触发：#LIGHT_BLUE#%dms#LAST#"):format(tap_lbl, lp_ms),
			"",
			"#GOLD##{bold}#一、移动与地图交互#{normal}##LAST#",
			("• 使用左下角%s移动/攻击；点击中心格原地等待 1 回合。"):format(move_lbl),
			("• 点击地图：%s；单指拖动地图平移视野；双指捏合缩放地图。"):format(tap_lbl),
			"• 预览时再点同一格才行动。点「查看」只看详情并清除预览。已知陷阱仍会阻止移动。",
			("• 长按地图任意格子（%dms）：弹出怪物/物品/地形查看卡。"):format(lp_ms),
			_t"• Explore (Z) and Rest (R) advance turns. Tap Stop to interrupt. Autofight stops at low HP.",
			"",
			"#GOLD##{bold}#二、技能栏与绑定#{normal}##LAST#",
			"• 单击技能格施放技能；瞄准状态下再次点击同一技能格或点「施放」确认。",
			"• 原技能格显示 OK（小格为对勾）可确认、! 有警告、X 不可用。长按当前目标查看瞄准详情。",
			"• 轻点「包」打开背包，长按「包」挑选可使用的物品。选中物品后才会使用。",
			(_t"• Long-press a skill or empty slot (%dms) to change its binding."):format(lp_ms),
			"• 绑定面板支持顶部「全部 / 主动 / 持续 / 物品」筛选，可绑定主动/持续技能、普通攻击与装备/背包中的可使用物品。",
			_t"• Tap the page number to jump to a page. Use the arrows to turn pages.",
			"",
			"#GOLD##{bold}#三、状态栏与小地图#{normal}##LAST#",
			"• 点击「图」或小地图打开全图，长按可显示或隐藏小地图。",
			"• 顶部状态条依次显示负面状态和增益；点击状态图标查看详情，状态溢出时点「+N」查看全览。",
			"• 点击左上角色卡打开角色属性；点击战斗日志打开完整消息日志。",
			"",
			"#GOLD##{bold}#四、弹窗与系统返回键#{normal}##LAST#",
			("• 在部分未单独定制长按的弹窗控件上长按（%dms）可仅悬停预览详情，松手不触发点击。"):format(lp_ms),
			"• 系统返回键等同 Esc：依次关闭当前弹窗、取消瞄准，或在主界面打开游戏菜单。",
		}, "\n")
	end

	local move_lbl = (move_ctrl == "joystick") and "Virtual Joystick" or "D-Pad"
	local layout_lbl = (hud_layout == "floating") and "Floating" or ((hud_layout == "sidebar") and "Sidebar" or "Auto")
	local tap_lbl = (map_tap == "direct") and "Single tap to move"
		or ((map_tap == "disabled") and "Map tap move disabled"
			or ((map_tap == "confirm") and "Always tap to preview, tap again to confirm" or "Smart (single tap when safe, confirm in danger)"))
	return table.concat({
		"#GOLD##{bold}#Current Setup#{normal}##LAST#",
		("• Movement: #LIGHT_BLUE#%s#LAST#  • HUD Layout: #LIGHT_BLUE#%s#LAST#"):format(move_lbl, layout_lbl),
		("• Map Tap Move: #LIGHT_BLUE#%s#LAST#  • Long-Press: #LIGHT_BLUE#%dms#LAST#"):format(tap_lbl, lp_ms),
		"",
		"#GOLD##{bold}#1. Movement & Map#{normal}##LAST#",
		("• Move or bump-attack with the bottom-left %s; tap center to wait 1 turn."):format(move_lbl),
		("• Map tap: %s. Single-finger drag pans the map; two-finger pinch zooms."):format(tap_lbl),
		"• Tap the same tile again to act. Inspect opens a read-only card and clears the preview. Known traps still block movement.",
		("• Long-press any map tile (%dms) to open the inspect card for monsters/items."):format(lp_ms),
		"• Explore (Z) and Rest (R) advance turns. Tap Stop to interrupt. Autofight stops at low HP.",
		"",
		"#GOLD##{bold}#2. Hotkeys & Binding#{normal}##LAST#",
		"• Tap a slot to activate; while targeting, tap the same slot again or [CAST] to confirm.",
		"• On the original slot, OK (a check mark on small slots) means ready to confirm, ! warns of risk and X means unavailable. Hold the target for aim details.",
		"• Tap Bag for inventory. Hold Bag to list usable items, then choose one to use it.",
		("• Long-press a skill or empty slot (%dms) to change its binding."):format(lp_ms),
		"• Filter by All / Active / Sustained / Items to bind talents, Attack, and usable equipment/backpack items.",
		"• Tap the page number to jump to a page. Use the arrows to turn pages.",
		"",
		"#GOLD##{bold}#3. Status & Minimap#{normal}##LAST#",
		"• Tap Map or the minimap for the full map. Long-press to show or hide the minimap.",
		"• The top strip shows debuffs followed by buffs; tap an icon for details or [+N] when overflowing for the full overview.",
		"• Tap the top-left player card for Character Sheet; tap the combat log for Message Log.",
		"",
		"#GOLD##{bold}#4. Dialogs & Back Key#{normal}##LAST#",
		("• Long-press (%dms) on standard dialog controls without custom long-press actions to preview tooltips without clicking."):format(lp_ms),
		"• System Back acts as Esc: closes dialogs, cancels targeting, or opens the Game Menu.",
	}, "\n")
end

-- Keep the footer outside the scroll viewport, including after a display change.
local function openHudDialog(Dialog, Button, title, flag, field, width_ratio, build)
	local function size()
		local safe = util.getHudSafeArea and util.getHudSafeArea() or game
		return math.floor(safe.w * width_ratio), math.floor(safe.h * 0.88)
	end
	local d = Dialog.new(title, size())
	d[flag] = true
	local function close() game:unregisterDialog(d) end
	d.key:addBinds{EXIT=close}
	local last_scale, last_w, last_h
	function d:_mobileReflow()
		local dp = util.dp or identityDp
		local w, h = size()
		local scale = dp(100)
		if last_scale == scale and last_w == w and last_h == h then return false end
		last_scale, last_w, last_h = scale, w, h
		if self.resize then self:resize(w, h, true) end
		local old = self[field]
		local focus = self.focus_ui_id
		local button = Button.new{
			text=mobileLabel("Close", "关闭"), fct=close,
			width=math.min(self.iw - 16, math.max(96, dp(104))), height=math.max(44, dp(46)),
		}
		-- VariableList rebuilds the shared items in place. Save the visible
		-- row before wrapping changes its pixel offset.
		local anchor, offset, visible
		if old and old.sel then
			local selected = old.list[old.sel]
			visible = selected.start_h < old.scroll + old.h and selected.start_h + selected.fh > old.scroll
			for _, item in ipairs(old.list) do
				if item.start_h + item.fh > old.scroll then
					anchor, offset = item, old.scroll - item.start_h
					break
				end
			end
		end
		local body = build(self, self.iw, math.max(1, self.ih - button.h - math.max(6, dp(6))), dp)
		if old then
			body.sel = old.sel
			local pos = anchor and anchor.start_h + math.min(offset, anchor.fh - 1) or old.scrollbar.pos
			if old == self.c_help_text and pos > 0 and pos == old.scrollbar.max then pos = body.scrollbar.max end
			if visible then
				local item = body.list[body.sel]
				pos = util.bound(pos, item.start_h + math.min(item.fh, body.h) - body.h, item.start_h)
			end
			pos = math.max(0, math.min(pos, body.scrollbar.max))
			body.scrollbar.pos = pos
			if body.scroll then body.scroll = pos end
		end
		self[field], self.b_close = body, button
		self:loadUI{
			{left=0, top=0, ui=body},
			{right=0, bottom=0, ui=button},
		}
		self:setupUI(false, false)
		if self.setFocus then self:setFocus(focus == 2 and button or body) end
		return true
	end
	d:_mobileReflow()
	game:registerDialog(d)
	return d
end

local function openHudDestinations(Dialog, Button, VariableList, title, flag, field, items, activate)
	return openHudDialog(Dialog, Button, title, flag, field, 0.78, function(d, w, h, dp)
		local list = VariableList.new{
			width=w, max_height=h, min_items_shown=0, scrollbar=true, list=items,
			display_prop=items[1].label and "label" or "name",
			min_item_h=math.max(44, dp(46)), item_pad_y=dp(6), item_pad_x=dp(10),
			item_gap=dp(6), button_style=true,
			-- Ignore synthetic motion before a tap. Hover selection can scroll a
			-- partially visible row away from the finger before button release.
			click_select=true, click_select_bypass=function() return true end,
			fct=function(item)
				game:unregisterDialog(d)
				activate(item)
			end,
		}
		if list.touchScroll then require("mod.dialogs.MobileNavigationList")(list) end
		return list
	end)
end

--- Open the built-in scrollable Touch Controls Guide dialog.
function _M:openTouchHelp()
	if not (game and type(game.registerDialog) == "function") then return nil end
	if type(game.dialogs) == "table" then
		for i = 1, #game.dialogs do
			if game.dialogs[i] and game.dialogs[i]._mobile_touch_help_dialog then
				return game.dialogs[i]
			end
		end
	end
	local Dialog = require "engine.ui.Dialog"
	local Textzone = require "engine.ui.Textzone"
	local Button = require "engine.ui.Button"
	local title = mobileLabel("Touch Controls Guide", "触控操作速查")
	local body_text = _M.buildTouchHelpText()

	if type(Dialog.init) ~= "function" or type(Dialog.setupUI) ~= "function" then
		if type(Dialog.simpleLongPopup) == "function" then
			return Dialog:simpleLongPopup(title, body_text, math.max(300, math.floor(((game and game.w) or 800) * 0.7)))
		elseif type(Dialog.simplePopup) == "function" then
			return Dialog:simplePopup(title, body_text)
		end
		return nil
	end

	return openHudDialog(Dialog, Button, title, "_mobile_touch_help_dialog", "c_help_text", 0.84, function(d, w, h)
		d._touch_help_text = body_text
		local line = Textzone.font_h
		if line and h >= line then h = h - h % line end
		return Textzone.new{width=w, height=h, scrollbar=true, text=body_text}
	end)
end

local function buildMobileSettingsData()
	local s = (type(config) == "table" and type(config.settings) == "table") and config.settings or {}
	local hud_scale = (type(s.mobile_hud_scale) == "number" and math.abs(s.mobile_hud_scale) < math.huge) and s.mobile_hud_scale or 1.0
	local dpad_str = (s.mobile_dpad_visible == nil) and "nil" or tostring(s.mobile_dpad_visible == true)
	local minimap_str = (s.mobile_show_minimap == nil) and "nil" or tostring(s.mobile_show_minimap == true)
	local lp_ms = (type(s.mobile_long_press_ms) == "number" and math.abs(s.mobile_long_press_ms) < math.huge) and math.floor(s.mobile_long_press_ms + 0.5) or 380
	local edge_mode = (s.mobile_edge_mode == "safe") and "safe" or "cutout"
	local hud_layout = (s.mobile_hud_layout == "floating" or s.mobile_hud_layout == "sidebar") and s.mobile_hud_layout or "auto"
	local zra, context = s.mobile_hud_zra_anchor, s.mobile_hud_context_anchor
	if zra ~= "top_left" and zra ~= "top_right" and zra ~= "bottom_left" and zra ~= "bottom_right" then zra = "auto" end
	if context ~= "map_bottom_left" and context ~= "map_bottom_center" and context ~= "map_bottom_right" then context = "auto" end
	local map_tap_mode = (s.mobile_map_tap_mode == "confirm" or s.mobile_map_tap_mode == "direct" or s.mobile_map_tap_mode == "disabled") and s.mobile_map_tap_mode or "smart"
	local map_tap_migrated_v2 = (s.mobile_map_tap_mode_migrated_v2 == true)
	local move_control = (s.mobile_move_control == "joystick") and "joystick" or "dpad"
	local raw_af_hp = tonumber(s.mobile_autofight_hp)
	local autofight_hp = (raw_af_hp == 0 or raw_af_hp == 40 or raw_af_hp == 50 or raw_af_hp == 60 or raw_af_hp == 75) and raw_af_hp or 60
	local density = (s.mobile_list_density == "compact" or s.mobile_list_density == "comfortable") and s.mobile_list_density or "standard"
	local haptics = (s.mobile_haptics == true)
	local hotbar_layout = _M.normalizeHotbarLayout(s.mobile_hotbar_layout)
	local hotkey_pages = _M.normalizeHotkeyPages(s.mobile_hotkey_pages)
	local raw_mq = (type(s.tome) == "table" and s.tome.mobile_map_quality) or s.mobile_map_quality
	local map_quality = (raw_mq == "balanced" or raw_mq == "performance" or raw_mq == "compat") and raw_mq or "native"
	return table.concat({
		("mobile_hud_scale = %.2f"):format(hud_scale),
		("mobile_dpad_visible = %s"):format(dpad_str),
		("mobile_show_minimap = %s"):format(minimap_str),
		("mobile_long_press_ms = %d"):format(lp_ms),
		("mobile_edge_mode = %q"):format(edge_mode),
		("mobile_hud_layout = %q"):format(hud_layout),
		("mobile_hud_handedness = %q"):format(s.mobile_hud_handedness == "left" and "left" or "right"),
		("mobile_hud_zra_anchor = %q"):format(zra),
		("mobile_hud_context_anchor = %q"):format(context),
		("mobile_map_tap_mode = %q"):format(map_tap_mode),
		("mobile_map_tap_mode_migrated_v2 = %s"):format(tostring(map_tap_migrated_v2)),
		("mobile_move_control = %q"):format(move_control),
		("mobile_joystick_repeat_ms = %d"):format(_M.joystickRepeatMs()),
		("mobile_autofight_hp = %d"):format(autofight_hp),
		("mobile_list_density = %q"):format(density),
		("mobile_haptics = %s"):format(tostring(haptics)),
		("mobile_hotbar_layout = %q"):format(hotbar_layout),
		("mobile_hotkey_pages = %d"):format(hotkey_pages),
		("mobile_map_quality = %q"):format(map_quality),
		"",
	}, "\n")
end

local function persistMobileSettings()
	local data = buildMobileSettingsData()
	local saved = false
	if game and type(game.saveSettings) == "function" then
		local ok_s, res_s = pcall(game.saveSettings, game, "mobile_settings", data)
		saved = (ok_s and res_s == true)
	else
		local ok_eg, EngineGame = pcall(require, "engine.Game")
		if ok_eg and type(EngineGame) == "table" and type(EngineGame.saveSettings) == "function" then
			local ok_s, res_s = pcall(EngineGame.saveSettings, nil, "mobile_settings", data)
			saved = (ok_s and res_s == true)
		end
	end
	return saved, data
end

-- Dialog:listPopup supplies a touch-sized VariableList and safe-area reflow.
function _M:openAutoFightPicker(player, choose_skill)
	player = player or (game and game.player)
	if not player or player.dead or player ~= game.player or self:isTargeting() then return end
	local context = self:_autoFightContext(player)
	local items = {}
	if choose_skill then
		for tid, level in pairs(player.talents or {}) do
			local t = level > 0 and player:getTalentFromId(tid)
			local kind = t and self:_autoFightSkill(player, t)
			if kind then
				local badge = kind == "direct" and mobileLabel("[Direct]", "[直用]") or mobileLabel("[Aim]", "[需瞄准]")
				items[#items + 1] = { name = badge .. " " .. tostring(t.name or tid), tid = tid }
			end
		end
		table.sort(items, function(a, b) return a.name < b.name end)
		if #items == 0 then items[1] = { name = mobileLabel("No offensive skills", "暂无攻击技能") } end
	else
		local enabled = self:_autoFightPlan(player).approach
		items[1] = { name = mobileLabel("By Current Weapon (Default)", "按当前武器（默认）"), action = "weapon" }
		items[2] = { name = mobileLabel("Bind Active Offensive Skill...", "绑定技能..."), action = "bind" }
		items[3] = { name = mobileLabel("Allow Melee Approach: ", "允许近战接敌：") ..
			(enabled and mobileLabel("ON", "开") or mobileLabel("OFF", "关")), action = "approach", value = not enabled }
		if player.mobile_autofight_mode == "talent" then
			local t = player:getTalentFromId(player.mobile_autofight_talent)
			items[4] = { name = mobileLabel("Clear Binding", "清除绑定") .. (t and t.name and (" · " .. tostring(t.name)) or ""), action = "clear" }
		end
	end
	return require("engine.ui.Dialog"):listPopup(mobileLabel("Auto-Attack", "自动攻击"), "", items, 420, 320, function(item)
		if not item or not game or game.player ~= player or player.dead or (game.uiset and game.uiset ~= self)
			or self:_autoFightContext(player) ~= context then return end
		if item.action == "bind" then
			self:openAutoFightPicker(player, true)
		elseif item.action == "approach" then
			player.mobile_autofight_melee_approach = item.value
		elseif item.action == "weapon" or item.action == "clear" then
			player.mobile_autofight_mode, player.mobile_autofight_talent = "weapon", nil
		elseif item.tid and player:knowTalent(item.tid) then
			local t = player:getTalentFromId(item.tid)
			if t and self:_autoFightSkill(player, t) then
				player.mobile_autofight_mode, player.mobile_autofight_talent = "talent", item.tid
			end
		end
	end)
end

function _M:openMapZoomPicker()
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog and Dialog.listPopup) then return nil end
	local orig_player = game and game.player
	local orig_uiset = self
	local map = game and game.level and game.level.map
	local steps = _M.getZoomSteps(map and map.tile_w, map and map.tile_h)
	local cur_z = (map and type(map.zoom) == "number" and map.zoom > 0) and map.zoom or (self.mobile_zoom or 1.0)
	local _, cur_i = _M.snapZoomStep(cur_z, steps)
	local items = {
		{ name = mobileLabel("Zoom In (+)", "放大 (+)"), action = "in" },
		{ name = mobileLabel("Reset 100%", "重置 100%"), action = "reset" },
		{ name = mobileLabel("Zoom Out (-)", "缩小 (-)"), action = "out" },
	}
	for i = 1, #steps do
		local pct = math.floor(steps[i] * 100 + 0.5)
		local mark = (i == cur_i) and "#GOLD#* " or "  "
		items[#items + 1] = {
			name = mark .. ("%d%%"):format(pct) .. "#LAST#",
			zoom = steps[i],
		}
	end
	local safe = getSafeAreaSafe()
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 480)
	return Dialog:listPopup(
		mobileLabel("Map Zoom", "地图缩放"),
		mobileLabel("Adjust map zoom level (pinch-to-zoom is also active on the map).", "调整地图缩放比例（在地图上也可随时双指捏合缩放）。"),
		items,
		math.min(math.max(220, sw - 48), math.max(300, math.floor(sw * 0.55))),
		math.min(math.max(200, sh - 64), math.max(260, math.floor(sh * 0.78))),
		function(item)
			if not item then return end
			if game and game.uiset ~= nil and game.uiset ~= orig_uiset then return end
			if orig_player and (orig_player.dead or not game or game.player ~= orig_player) then return end
			if item.action == "in" then
				self:stepMapZoom(1)
			elseif item.action == "out" then
				self:stepMapZoom(-1)
			elseif item.action == "reset" then
				self:setMapZoom(1.0)
			elseif type(item.zoom) == "number" then
				self:setMapZoom(item.zoom)
			end
		end
	)
end

function _M:openHotbarConfigPicker()
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog and Dialog.listPopup) then return nil end
	local orig_player = game and game.player
	local orig_uiset = (type(game) == "table" and game.uiset) or nil
	local had_uiset = (orig_uiset ~= nil)
	local cur_layout = _M.normalizeHotbarLayout(type(config) == "table" and config.settings and config.settings.mobile_hotbar_layout)
	local cur_pages = _M.normalizeHotkeyPages(type(config) == "table" and config.settings and config.settings.mobile_hotkey_pages)
	local active_mark = isZhLocale() and "#GOLD#★ " or "#GOLD#* "
	local items = {
		{
			name = ((cur_layout == "standard") and active_mark or "  ")
				.. mobileLabel("Grid: Standard (2x6 / 3x4 · 12)", "格数：标准（2x6 / 3x4 · 12格）") .. "#LAST#",
			hotbar_layout = "standard",
		},
		{
			name = ((cur_layout == "large") and active_mark or "  ")
				.. mobileLabel("Grid: Large (2x8 / 4x4 · 16)", "格数：大格数（2x8 / 4x4 · 16格）") .. "#LAST#",
			hotbar_layout = "large",
		},
		{
			name = ((cur_layout == "xlarge") and active_mark or "  ")
				.. mobileLabel("Grid: XL (3x6 / 4x5 · 18-20)", "格数：超大（3x6 / 4x5 · 18-20格）") .. "#LAST#",
			hotbar_layout = "xlarge",
		},
		{
			name = ((cur_layout == "max") and active_mark or "  ")
				.. mobileLabel("Grid: Max (3x8 / 4x6 · 24)", "格数：最大（3x8 / 4x6 · 24格）") .. "#LAST#",
			hotbar_layout = "max",
		},
		{
			name = ((cur_pages == 7) and active_mark or "  ")
				.. mobileLabel("Pages: 7 (84 slots, Default)", "总页数：7 页（84 格，默认）") .. "#LAST#",
			hotkey_pages = 7,
		},
		{
			name = ((cur_pages == 8) and active_mark or "  ")
				.. mobileLabel("Pages: 8 (96 slots)", "总页数：8 页（96 格）") .. "#LAST#",
			hotkey_pages = 8,
		},
		{
			name = ((cur_pages == 10) and active_mark or "  ")
				.. mobileLabel("Pages: 10 (120 slots)", "总页数：10 页（120 格）") .. "#LAST#",
			hotkey_pages = 10,
		},
	}
	local safe = getSafeAreaSafe()
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 480)
	return Dialog:listPopup(
		mobileLabel("Hotbar Grid & Pages", "快捷栏布局与页数"),
		mobileLabel("Adjust visible hotbar slots per page or total hotkey pages.", "调整快捷栏每页格数或总页数（立即生效）。"),
		items,
		math.min(math.max(240, sw - 48), math.max(340, math.floor(sw * 0.62))),
		math.min(math.max(220, sh - 64), math.max(280, math.floor(sh * 0.82))),
		function(item)
			if not item then return end
			if not (util and util.isMobileUI and util.isMobileUI()) then return end
			if had_uiset and (type(game) ~= "table" or game.uiset ~= orig_uiset) then return end
			if not had_uiset and type(game) == "table" and game.uiset ~= nil and game.uiset ~= self then return end
			if orig_player and (orig_player.dead or not game or game.player ~= orig_player) then return end
			if type(config) == "table" and type(config.settings) == "table" then
				if item.hotbar_layout then
					config.settings.mobile_hotbar_layout = _M.normalizeHotbarLayout(item.hotbar_layout)
				end
				if item.hotkey_pages then
					config.settings.mobile_hotkey_pages = _M.normalizeHotkeyPages(item.hotkey_pages)
				end
			end
			persistMobileSettings()
			if orig_player then
				_M.applyMobileHotkeyPages(orig_player, self)
			end
			self:applyMobileLayout(true)
			if util and util.haptic then util.haptic(0) end
		end
	)
end

function _M:getMainMenuItems()
	local p = game and game.player
	local items = {
		{ mobileLabel("Quest Log", "任务日志"), function() closeTopGameMenu(); triggerVirtual("SHOW_QUESTS") end, key = "mobile_quests" },
	}
	local snapshot = self._pill_snapshot
	if snapshot and #self._active_pills == 0 and not self:isTargeting() then
		for _, a in ipairs(snapshot.actions) do
			items[#items + 1] = { a.label, function()
				closeTopGameMenu()
				self:_activateContextPill(a, snapshot)
			end, key = "mobile_context_" .. a.id }
		end
	end
	if hasQuickSwapSet(p) then
		items[#items + 1] = { mobileLabel("Swap Weapons", "切换副武器"), function() closeTopGameMenu(); triggerVirtual("QUICK_SWITCH_WEAPON") end, key = "mobile_swap" }
	end
	if countControllablePartyMembers(game and game.party) >= 2 then
		items[#items + 1] = { mobileLabel("Select Party Member", "选择队友"), function() closeTopGameMenu(); triggerVirtual("SWITCH_PARTY") end, key = "mobile_party" }
	end
	local mm_on
	if self.no_minimap ~= nil then
		mm_on = not (self.no_minimap == true)
	elseif self.layout and self.layout.no_minimap ~= nil then
		mm_on = not (self.layout.no_minimap == true)
	else
		mm_on = false
	end
	local map = game and game.level and game.level.map
	local cur_z = (map and type(map.zoom) == "number" and map.zoom > 0) and map.zoom or (self.mobile_zoom or 1.0)
	local z_pct = math.floor(cur_z * 100 + 0.5)
	items[#items + 1] = { mobileLabel("Touch Controls Guide", "触控操作速查"), function() closeTopGameMenu(); self:openTouchHelp() end, key = "mobile_touch_help" }
	items[#items + 1] = { mobileLabel("Toggle D-Pad", "切换方向键"), function() closeTopGameMenu(); self:toggleDpad() end, key = "mobile_dpad" }
	items[#items + 1] = {
		mm_on and mobileLabel("Persistent Minimap: On", "常驻小地图：开")
			or mobileLabel("Persistent Minimap: Off", "常驻小地图：关"),
		function() closeTopGameMenu(); self:toggleMinimap() end,
		key = "mobile_minimap",
	}
	items[#items + 1] = {
		mobileLabel("Map Zoom (%d%%)", "地图缩放 (%d%%)"):format(z_pct),
		function() closeTopGameMenu(); self:openMapZoomPicker() end,
		key = "mobile_map_zoom",
	}
	items[#items + 1] = {
		mobileLabel("Hotbar Grid & Pages", "快捷栏布局与页数"),
		function() closeTopGameMenu(); self:openHotbarConfigPicker() end,
		key = "mobile_hotbar_config",
	}
	items[#items + 1] = { mobileLabel("Use Talents", "技能与法术"), function() closeTopGameMenu(); triggerVirtual("USE_TALENTS") end, key = "mobile_talents" }
	return items
end

function _M:toggleDpad()
	self.dpad_visible = not self.dpad_visible
	if util and util.isMobileUI and util.isMobileUI() then
		if type(config) == "table" and type(config.settings) == "table" then
			config.settings.mobile_dpad_visible = self.dpad_visible
		end
		persistMobileSettings()
	end
	self:resetJoystickState()
	self:applyMobileLayout(true)
end

local LOW_HP_GUARD_THRESHOLD = 0.30
local LOW_HP_GUARD_REARM = 0.35
local LOW_HP_GUARD_FLASH_MS = 1500
_M.LOW_HP_GUARD_THRESHOLD = LOW_HP_GUARD_THRESHOLD
_M.LOW_HP_GUARD_REARM = LOW_HP_GUARD_REARM
_M.LOW_HP_GUARD_FLASH_MS = LOW_HP_GUARD_FLASH_MS

local function computeLifeRatioRaw(cur_l, max_l, die_at)
	local denom = max_l - die_at
	if denom <= 0 then denom = max_l end
	return util.bound((cur_l - die_at) / denom, 0, 1)
end

--- Compute effective player HP ratio [0..1] accounting for negative-life die_at builds.
function _M.computeEffectiveLifeRatio(player)
	if type(player) ~= "table" then return nil end
	local max_l = (type(player.max_life) == "number" and player.max_life > 0) and player.max_life or nil
	local cur_l = type(player.life) == "number" and player.life or nil
	if not (max_l and cur_l) then return nil end
	local die_at = (type(player.die_at) == "number") and player.die_at or 0
	return computeLifeRatioRaw(cur_l, max_l, die_at)
end

function _M:resetJoystickState()
	local js = self._joystick
	if not js then
		self._joystick = {
			active = false, mode = nil, dir = nil, dragging = false,
			finger_key = nil, handoff_finger_key = nil,
			knob_dx = 0, knob_dy = 0,
			crossed_deadzone = false, last_press_crossed = false,
			consumed_until_up = false,
			next_repeat_t = 0,
			_press_handoff_dir = nil, _press_handoff_crossed = false,
			_press_handoff_consumed = false, _press_handoff_next_t = 0,
			_press_handoff_t = nil,
		}
		return
	end
	js.active = false
	js.mode = nil
	js.dir = nil
	js.dragging = false
	js.finger_key = nil
	js.handoff_finger_key = nil
	js.knob_dx = 0
	js.knob_dy = 0
	js.crossed_deadzone = false
	js.consumed_until_up = false
	js.next_repeat_t = 0
	js._press_handoff_dir = nil
	js._press_handoff_crossed = false
	js._press_handoff_consumed = false
	js._press_handoff_next_t = 0
	js._press_handoff_t = nil
end

--- Cancel active D-pad / virtual joystick holds, movement repeats, and pending auto-move/approach.
-- Requires the player to lift and press again before continuing directional movement, without
-- locking non-movement controls (hotbar skills, targeting, emergency inscriptions).
function _M:resetDpadHold()
	local was_js_active = (self._joystick and self._joystick.active) and true or false
	self:resetJoystickState()
	if was_js_active and self._joystick then
		-- Prevent the release of an already-active joystick gesture from firing MOVE_STAY on lift
		self._joystick.last_press_crossed = true
	end
	if type(self._dpad_finger_cells) == "table" and next(self._dpad_finger_cells) ~= nil then
		if type(self._dpad_cancelled_fingers) ~= "table" then
			self._dpad_cancelled_fingers = {}
		end
		for fk, cell in pairs(self._dpad_finger_cells) do
			self._dpad_cancelled_fingers[fk] = true
			self._dpad_finger_cells[fk] = nil
			if cell and type(self._btn_held) == "table" then
				local id = "mobile_dpad_" .. cell
				local next_n = (self._btn_held[id] or 0) - 1
				self._btn_held[id] = (next_n > 0) and next_n or nil
			end
		end
		self._dpad_hold_cancelled = true
	end
	self:clearMapTapPreview()
	local p = game and game.player
	if p and not p.dead and p.running and type(p.runStop) == "function" then
		p:runStop(_t"low life")
	end
end

function _M:resetLowHpGuard()
	self._low_hp_guard = nil
end

function _M:isLowHpGuardFlashActive(now, player)
	if not (util and util.isMobileUI and util.isMobileUI()) then
		return false, 0
	end
	local st = self._low_hp_guard
	if type(st) ~= "table" then return false, 0 end
	if player and st.player ~= player then return false, 0 end
	if st.player and st.player.dead then return false, 0 end
	now = now or nowMs()
	if type(st.flash_until) ~= "number" or now >= st.flash_until then
		return false, 0
	end
	local rem = util.bound((st.flash_until - now) / LOW_HP_GUARD_FLASH_MS, 0, 1)
	return true, rem
end

--- Ephemeral mobile-only low-HP threshold-crossing anti-hold guard.
-- Triggers ONLY on downward crossing from > 30% to <= 30% effective HP (accounting for die_at),
-- re-arming once effective HP recovers above 35%. Stores state strictly on the Mobile UI instance
-- (never on Player / Game / save objects), consumes zero RNG, and never locks hotkeys or overrides
-- vanilla big-hit disable_until freezes.
function _M:updateLowHpGuard(player, now)
	if not (util and util.isMobileUI and util.isMobileUI()) then
		self._low_hp_guard = nil
		return false
	end
	if type(player) ~= "table" or player.dead then
		self._low_hp_guard = nil
		return false
	end
	local ratio = _M.computeEffectiveLifeRatio(player)
	if ratio == nil then return false end
	now = now or nowMs()

	local st = self._low_hp_guard
	if type(st) ~= "table" or st.player ~= player then
		self._low_hp_guard = {
			player = player,
			was_safe = (ratio > LOW_HP_GUARD_THRESHOLD),
			flash_until = 0,
			triggered_at = 0,
			last_ratio = ratio,
		}
		return false
	end

	if st.was_safe and ratio <= LOW_HP_GUARD_THRESHOLD then
		st.was_safe = false
		st.triggered_at = now
		st.flash_until = now + LOW_HP_GUARD_FLASH_MS
		st.last_ratio = ratio
		self:resetDpadHold()
		return true
	elseif not st.was_safe and ratio > LOW_HP_GUARD_REARM then
		st.was_safe = true
	end
	st.last_ratio = ratio
	return false
end

local SUSTAIN_TOAST_MS = 3500
local SUSTAIN_HOTBAR_PULSE_MS = 4500
_M.SUSTAIN_TOAST_MS = SUSTAIN_TOAST_MS
_M.SUSTAIN_HOTBAR_PULSE_MS = SUSTAIN_HOTBAR_PULSE_MS

function _M:_syncHotbarDroppedSustains(dropped_until, now)
	local active_map = nil
	if type(dropped_until) == "table" then
		now = now or nowMs()
		for tid, exp in pairs(dropped_until) do
			if type(exp) == "number" and now < exp then
				if not active_map then active_map = {} end
				active_map[tid] = exp
			end
		end
	end
	if self.hotkeys_display then
		self.hotkeys_display.mobile_dropped_sustains = active_map
	end
	if self.hotkeys_display_icons and self.hotkeys_display_icons ~= self.hotkeys_display then
		self.hotkeys_display_icons.mobile_dropped_sustains = active_map
	end
end

function _M:resetSustainWatch()
	self._sustain_watch = nil
	self._last_sustain_toast_rect = nil
	self:_syncHotbarDroppedSustains(nil)
end

local function snapshotActiveSustains(player, dst)
	local out = dst or {}
	for k in pairs(out) do out[k] = nil end
	local st = type(player) == "table" and type(player.sustain_talents) == "table" and player.sustain_talents or nil
	if st then
		for tid, active in pairs(st) do
			if active then out[tid] = true end
		end
	end
	return out
end

local function resolveSustainTalentName(player, tid)
	local t = nil
	if type(player) == "table" then
		if type(player.getTalentFromId) == "function" then
			local ok, res = pcall(player.getTalentFromId, player, tid)
			if ok and type(res) == "table" then t = res end
		end
		if not t and type(player.talents_def) == "table" then
			t = player.talents_def[tid]
		end
	end
	if type(t) == "table" then
		if t.hide == "always" or t.hide == true then
			return nil, true
		end
		if type(t.name) == "string" and t.name ~= "" then
			return (t.name:gsub("#[^#]*#", "")), false
		end
	end
	local fallback = tostring(tid or "?"):gsub("^T_", ""):lower():gsub("_", " "):gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)
	return fallback, false
end

--- Outcome-driven notification that a player-initiated sustain deactivation COMPLETED.
-- Called strictly after sustain_talents[tid] has been cleared by a confirmed user-initiated
-- deactivation (never pre-execution, zero TTL, zero fields written to player/save objects).
function _M:recordCompletedIntentionalSustainOff(player, ab_or_tid)
	if not (util and util.isMobileUI and util.isMobileUI()) then
		return false
	end
	if type(player) ~= "table" or player.dead then
		return false
	end
	if game and game.player and player ~= game.player then
		return false
	end
	local tid = (type(ab_or_tid) == "table") and ab_or_tid.id or ab_or_tid
	if not tid then return false end
	-- Only suppress if the sustain is actually deactivated now
	if type(player.sustain_talents) == "table" and player.sustain_talents[tid] then
		return false
	end

	local sw = self._sustain_watch
	if type(sw) ~= "table" or sw.player ~= player then
		self._sustain_watch = {
			player = player,
			prev_sustains = snapshotActiveSustains(player),
			dropped_until = {},
			toast_text = nil,
			toast_until = 0,
			toast_at = 0,
		}
		self:_syncHotbarDroppedSustains(nil)
		return true
	end

	sw.prev_sustains[tid] = nil
	if type(sw.dropped_until) == "table" and sw.dropped_until[tid] then
		sw.dropped_until[tid] = nil
		self:_syncHotbarDroppedSustains(sw.dropped_until, nowMs())
	end
	return true
end

--- Ephemeral mobile-only watcher detecting unexpected sustain drops.
-- Stores state strictly on Mobile UI (never on Player/Game/save objects),
-- consumes zero RNG, never auto-recasts talents, and never writes to game.log.
function _M:updateSustainWatch(player, now)
	if not (util and util.isMobileUI and util.isMobileUI()) then
		self:resetSustainWatch()
		return nil
	end
	if type(player) ~= "table" or player.dead then
		self:resetSustainWatch()
		return nil
	end
	now = now or nowMs()
	local cur = type(player.sustain_talents) == "table" and player.sustain_talents or nil

	local sw = self._sustain_watch
	if type(sw) ~= "table" or sw.player ~= player then
		self._sustain_watch = {
			player = player,
			prev_sustains = snapshotActiveSustains(player),
			dropped_until = {},
			toast_text = nil,
			toast_until = 0,
			toast_at = 0,
		}
		self:_syncHotbarDroppedSustains(nil)
		return nil
	end

	-- Clear expired or reactivated dropped highlights immediately
	for tid, exp in pairs(sw.dropped_until) do
		if (cur and cur[tid]) or type(exp) ~= "number" or now >= exp then
			sw.dropped_until[tid] = nil
		end
	end

	-- Detect sustains that were active previously and are no longer active
	local dropped = nil
	for tid in pairs(sw.prev_sustains) do
		if not (cur and cur[tid]) then
			local tname, is_hidden = resolveSustainTalentName(player, tid)
			if not is_hidden and tname then
				if not dropped then dropped = {} end
				dropped[#dropped + 1] = { id = tid, name = tname }
				sw.dropped_until[tid] = now + SUSTAIN_HOTBAR_PULSE_MS
			end
		end
	end

	-- Refresh snapshot in place
	snapshotActiveSustains(player, sw.prev_sustains)

	if dropped and #dropped > 0 then
		table.sort(dropped, function(a, b)
			if a.name ~= b.name then return a.name < b.name end
			return tostring(a.id) < tostring(b.id)
		end)
		local lead_name = truncateUtf8(dropped[1].name, 22, 44)
		local text
		if #dropped == 1 then
			text = isZhLocale()
				and ("维持技失效：%s"):format(lead_name)
				or ("Sustain off: %s"):format(lead_name)
		else
			text = isZhLocale()
				and ("%d 个维持技失效：%s等"):format(#dropped, lead_name)
				or ("%d sustains off: %s..."):format(#dropped, lead_name)
		end
		sw.toast_text = text
		sw.toast_at = now
		sw.toast_until = now + SUSTAIN_TOAST_MS
	elseif type(sw.toast_until) == "number" and now >= sw.toast_until then
		sw.toast_text = nil
		sw.toast_until = 0
	end

	self:_syncHotbarDroppedSustains(sw.dropped_until, now)
	return dropped
end

function _M:isSustainToastActive(now, player)
	if not (util and util.isMobileUI and util.isMobileUI()) then
		return false, nil, 0
	end
	local sw = self._sustain_watch
	if type(sw) ~= "table" or not sw.toast_text then return false, nil, 0 end
	if player and sw.player ~= player then return false, nil, 0 end
	if sw.player and sw.player.dead then return false, nil, 0 end
	now = now or nowMs()
	if type(sw.toast_until) ~= "number" or now >= sw.toast_until then
		return false, nil, 0
	end
	local rem = util.bound((sw.toast_until - now) / SUSTAIN_TOAST_MS, 0, 1)
	return true, sw.toast_text, rem
end

--- Compute a non-blocking sustain-dropped toast rect strictly inside L.safe with
-- guaranteed 0 overlap against all active HUD rects (returns nil on ultra-cramped viewports).
function _M.computeSustainToastRect(L, text_w, dp_fn, opts)
	if type(L) ~= "table" or type(L.safe) ~= "table" then return nil end
	local safe = L.safe
	if not (safe.w and safe.h and safe.w > 0 and safe.h > 0) then return nil end
	dp_fn = dp_fn or (util and util.dp) or identityDp
	opts = opts or {}

	local gap = math.max(4, math.floor(dp_fn(4)))
	local toast_h = math.max(20, math.floor(dp_fn(22)))
	local min_w = math.max(96, math.floor(dp_fn(112)))
	local max_w = math.max(min_w, math.floor(dp_fn(300)))
	local pad_x = math.max(12, math.floor(dp_fn(16)))
	local want_w = (type(text_w) == "number" and text_w > 0) and (math.ceil(text_w) + pad_x) or math.floor(dp_fn(180))

	local function rectEffectiveH(r)
		if type(r) ~= "table" then return 0 end
		if type(r.h) == "number" and r.h > 0 then return r.h end
		if type(r.max_rows) == "number" and type(r.icon_px) == "number" and r.max_rows > 0 and r.icon_px > 0 then
			return r.max_rows * r.icon_px
		end
		return 0
	end

	local obstacles = {}
	local function addObs(r)
		if type(r) == "table" and (r.w or 0) > 0 then
			local rh = rectEffectiveH(r)
			if rh > 0 then
				obstacles[#obstacles + 1] = { x = r.x or 0, y = r.y or 0, w = r.w, h = rh }
			end
		end
	end
	addObs(L.zra_rect)
	addObs(L.tl_rect)
	addObs(L.player_card)
	addObs(L.tr_rect)
	addObs(L.map_effects_rect)
	addObs(L.bl_rect)
	addObs(L.br_rect)
	addObs(L.party_rect)
	addObs(L.buffs_rect)
	addObs(L.left_rail)
	addObs(L.right_rail)
	if L.log_rect and (L.log_rect.h or 0) > 1 and (L.log_rect.a == nil or L.log_rect.a > 0) then
		addObs(L.log_rect)
	end
	-- Keep the floating toast clear of the confirmation band across targeting transitions.
	if not L.is_sidebar and L.targeting and not opts.targeting then addObs(L.targeting.info_rect) end
	if opts.targeting == true and type(L.targeting) == "table" then
		addObs(L.targeting.block_rect)
		addObs(L.targeting.info_rect)
		addObs(L.targeting.bar)
		addObs(L.targeting.cancel_btn)
		addObs(L.targeting.prev_btn)
		addObs(L.targeting.next_btn)
		addObs(L.targeting.cast_btn)
	end

	local function rectsOverlap(a, b)
		return a.x < (b.x + b.w) and (a.x + a.w) > b.x and a.y < (b.y + b.h) and (a.y + a.h) > b.y
	end

	local cor_x = (L.is_sidebar and L.map_rect) and (L.map_rect.x + gap) or (safe.x + gap)
	local cor_x2 = (L.is_sidebar and L.map_rect) and (L.map_rect.x + L.map_rect.w - gap) or (safe.x + safe.w - gap)
	cor_x = math.max(safe.x + 2, math.floor(cor_x))
	cor_x2 = math.min(safe.x + safe.w - 2, math.floor(cor_x2))
	if cor_x2 - cor_x < min_w then return nil end

	local function tryBandY(y)
		y = math.floor(y)
		if y < safe.y + 2 or (y + toast_h) > (safe.y + safe.h - 2) then return nil end
		local segs = { { cor_x, cor_x2 } }
		for i = 1, #obstacles do
			local o = obstacles[i]
			if y < (o.y + o.h + gap) and (y + toast_h) > (o.y - gap) then
				local ox1 = o.x - gap
				local ox2 = o.x + o.w + gap
				local next_segs = {}
				for j = 1, #segs do
					local sx1, sx2 = segs[j][1], segs[j][2]
					if ox2 <= sx1 or ox1 >= sx2 then
						next_segs[#next_segs + 1] = segs[j]
					else
						if ox1 > sx1 then next_segs[#next_segs + 1] = { sx1, ox1 } end
						if ox2 < sx2 then next_segs[#next_segs + 1] = { ox2, sx2 } end
					end
				end
				segs = next_segs
				if #segs == 0 then return nil end
			end
		end
		local best_x1, best_x2, best_w = nil, nil, 0
		for i = 1, #segs do
			local sw = segs[i][2] - segs[i][1]
			if sw > best_w then
				best_w = sw
				best_x1, best_x2 = segs[i][1], segs[i][2]
			end
		end
		if not best_x1 or best_w < min_w then return nil end
		local tw = util.bound(want_w, min_w, math.min(max_w, best_w))
		local tx = math.floor((best_x1 + best_x2 - tw) * 0.5)
		local cand = { x = tx, y = y, w = tw, h = toast_h }
		if cand.x < safe.x or cand.y < safe.y or (cand.x + cand.w) > (safe.x + safe.w) or (cand.y + cand.h) > (safe.y + safe.h) then
			return nil
		end
		for i = 1, #obstacles do
			if rectsOverlap(cand, obstacles[i]) then return nil end
		end
		return cand
	end

	local top_clear = safe.y + gap
	for _, r in ipairs({ L.map_effects_rect, L.tr_rect }) do
		local rh = rectEffectiveH(r)
		if rh > 0 then
			top_clear = math.max(top_clear, math.floor((r.y or 0) + rh + gap))
		end
	end
	local tl_clear = safe.y + gap
	for _, r in ipairs({ L.tl_rect, L.player_card }) do
		if type(r) == "table" and (r.h or 0) > 0 then
			tl_clear = math.max(tl_clear, math.floor(r.y + r.h + gap))
		end
	end

	local candidates = {
		top_clear,
		safe.y + gap,
		tl_clear,
		math.floor(safe.y + (safe.h - toast_h) * 0.35),
		math.floor(safe.y + (safe.h - toast_h) * 0.50),
		math.floor(safe.y + (safe.h - toast_h) * 0.62),
	}
	for i = 1, #candidates do
		local rect = tryBandY(candidates[i])
		if rect then return rect end
	end
	return nil
end

function _M:_drawSustainDroppedToast(L, now, targeting)
	now = now or nowMs()
	self._last_sustain_toast_rect = nil
	local player = game and game.player
	local active, text, rem = self:isSustainToastActive(now, player)
	local ctx = self._af_context
	if not active and game and ctx and ctx.player == player and ctx.level == game.level and ctx.at and now - ctx.at < 1800 then
		active, text, rem = true, ctx.message, 1 - (now - ctx.at) / 1800
	end
	if not active and game and game.checkpointToast then
		text, rem = game:checkpointToast(now)
		active = text ~= nil
	end
	if not (active and text) then return end
	if not (type(core) == "table" and core.display and core.display.drawQuad) then return end

	local dp_fn = (util and util.dp) or identityDp
	local tex = self:_getCachedCardTex("sustain_toast", text)
	local rect = _M.computeSustainToastRect(L, tex and tex.w, dp_fn, { targeting = targeting })
	if not rect then return end
	self._last_sustain_toast_rect = rect

	local sw = self._sustain_watch
	local elapsed = (sw and type(sw.toast_at) == "number") and math.max(0, (now or nowMs()) - sw.toast_at) or 0
	local pulse = 0.5 + 0.5 * math.sin(elapsed * 0.014)
	local fade = math.min(1, (rem or 0) * 4)
	local dq = core.display.drawQuad
	dq(rect.x, rect.y, rect.w, rect.h, 46, 22, 14, math.floor(218 * fade + 0.5))
	local ba = math.floor((185 + 70 * pulse) * fade + 0.5)
	dq(rect.x, rect.y, rect.w, 1, 245, 155, 45, ba)
	dq(rect.x, rect.y + rect.h - 1, rect.w, 1, 245, 155, 45, ba)
	dq(rect.x, rect.y, 1, rect.h, 245, 155, 45, ba)
	dq(rect.x + rect.w - 1, rect.y, 1, rect.h, 245, 155, 45, ba)
	self:_drawCachedTexFit(tex, rect.x + 6, rect.y, math.max(8, rect.w - 12), rect.h, "center", 1.0, 0.90, 0.65, fade)
end

--- Lock current active joystick gesture after melee instant directional cast until finger lifts or returns to deadzone.
function _M:onMobileMeleeDirInstantCast()
	local js = self._joystick
	if js and js.active then
		js.consumed_until_up = true
		js.next_repeat_t = 0
	end
end

function _M:_dispatchJoystickDir(dir)
	if not dir then return false end
	if game and game._tick_time_sliced then return false end
	if isInputFrozenByWarning() then
		self:resetJoystickState()
		return false
	end
	if self._joystick and self._joystick.consumed_until_up then return false end
	if self:isTargeting() then
		if dir == "MOVE_STAY" then return false end
		local act = (game and game.isMobileMeleeInstantDirTarget and game:isMobileMeleeInstantDirTarget())
			and dir or ("RUN_" .. dir:sub(6))
		if game and game.targetmode_key and game.targetmode_key.triggerVirtual then
			game.targetmode_key:triggerVirtual(act)
		end
		return true
	end
	if stopRunningOrResting() then return true end
	self:clearMapTapPreview()
	triggerVirtual(dir)
	return true
end

function _M:isAdaptiveFpsBusy()
	if self._joystick and self._joystick.active then
		return true
	end
	if type(self._dpad_finger_cells) == "table" and next(self._dpad_finger_cells) ~= nil then
		return true
	end
	if type(self._btn_held) == "table" and next(self._btn_held) ~= nil then
		return true
	end
	return false
end

function _M.joystickRepeatMs()
	local ms = config and config.settings and config.settings.mobile_joystick_repeat_ms
	return (ms == 110 or ms == 95) and ms or 145
end

function _M:_updateJoystickRepeat(now)
	local js = self._joystick
	if not (js and js.active) then return false end
	if isInputFrozenByWarning() then
		self:resetJoystickState()
		return false
	end
	local player = game and game.player
	if not player or player.dead or (game and game.dialogs and #game.dialogs > 0) then
		self:resetJoystickState()
		return false
	end
	if js.consumed_until_up then return false end
	if not js.dir or not js.next_repeat_t or js.next_repeat_t <= 0 then
		return false
	end
	if player.running or player.resting or self:isTargeting() then
		return false
	end
	now = now or nowMs()
	if game and game._tick_time_sliced then
		-- Pause joystick auto-repeat while a cooperative tick slice is in flight and
		-- refresh the repeat anchor so completing the slice never burst-fires steps.
		if now >= js.next_repeat_t then
			js.next_repeat_t = now + _M.joystickRepeatMs()
		end
		return false
	end
	if now >= js.next_repeat_t then
		-- A fresh press may step during the warning, but holding must not repeat.
		if self._low_hp_guard and self:isLowHpGuardFlashActive(now, player) then return false end
		self:_dispatchJoystickDir(js.dir)
		js.next_repeat_t = js.consumed_until_up and 0 or (now + _M.joystickRepeatMs())
		return true
	end
	return false
end

local function isKnownTrapAt(map, x, y, player)
	if not map then return false end
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	if not (mt and mt.__call) then return false end
	local Map = package.loaded["engine.Map"]
	if not Map then
		local ok_m, mod_m = pcall(require, "engine.Map")
		if ok_m then Map = mod_m end
	end
	local trap_layer = Map and Map.TRAP
	if not trap_layer then return false end
	local trap = map(x, y, trap_layer)
	if not trap then return false end
	-- Batch 54: Store entrances, beneficial traps, and friendly faction traps are NOT hostile traps
	if trap.is_store or trap.store then return false end
	if trap.beneficial_trap then return false end
	if trap.faction and player and type(player.reactionToward) == "function" then
		local ok_r, react = pcall(player.reactionToward, player, trap)
		if ok_r and type(react) == "number" and react >= 0 then return false end
	end
	if type(trap.knownBy) == "function" then
		return trap:knownBy(player) and true or false
	end
	return true
end
_M.isKnownTrapAt = isKnownTrapAt

local function isTileStepBlocked(map, x, y, player, target)
	if not map then return true end
	if map.isBound and not map:isBound(x, y) then return true end
	local Map = package.loaded["engine.Map"]
	if not Map then
		local ok_m, mod_m = pcall(require, "engine.Map")
		if ok_m then Map = mod_m end
	end
	local terrain_layer = Map and Map.TERRAIN
	local actor_layer = Map and Map.ACTOR
	if terrain_layer and map.checkEntity and map:checkEntity(x, y, terrain_layer, "block_move", player) then
		return true
	end
	if actor_layer then
		local occ = map(x, y, actor_layer)
		if occ and occ ~= player and occ ~= target and _M.isActorVisibleSafe(player, map, occ) then
			return true
		end
	end
	return false
end

-- A bolt shape alone doesn't establish a single hit (e.g. Chain Lightning).
-- Only audited actions may receive a forced target. Re-read the shape even
-- for these actions: mastery and effective level can turn bolts into beams.
function _M:_autoFightSkill(player, t)
	if not t or not t.id or (t.mode and t.mode ~= "activated") then return end
	local shoot = t.id == player.T_SHOOT
	if not shoot then
		local tactics = t.tactical
		if type(tactics) ~= "table" or not (tactics.attack or tactics.ATTACK or tactics.attackarea or tactics.ATTACKAREA) then return end
		if t.requires_target ~= true or t.hide then return end
		-- Warden threading actions can switch gear before asking for a target.
		local tree = t.type and t.type[1]
		if tree == "chronomancy/bow-threading" or tree == "chronomancy/blade-threading" or tree == "chronomancy/threaded-combat" then return end
	end
	local ok, tg
	if player.getTalentTarget then ok, tg = pcall(player.getTalentTarget, player, t)
	elseif shoot then ok, tg = true, { type = "bolt" } end
	if not ok or type(tg) ~= "table" or not tg.type then return end
	-- Archery can override Shoot's nominal bolt with a beam on the launcher or quiver.
	if shoot and player.hasArcheryWeapon then
		for _, obj in pairs({player:hasArcheryWeapon()}) do
			local shape = type(obj) == "table" and obj.combat and obj.combat.tg_type
			if shape and shape ~= "bolt" then return "aim", tg end
		end
	end
	if (shoot or t.id == "T_MANATHRUST" or t.id == "T_FLAME") and tg.type == "bolt"
		and not (tg.radius or tg.multiple or tg.force_max_range or tg.block_path or tg.start_x or tg.start_y) then
		return "direct", tg
	end
	return "aim", tg
end

-- Keep the last successful drawing plan only. Compare values directly
-- (including object identities), without stringifying actors or effect tables.
local function previewMatches(ctx, player, plan, tg, range, ammo)
	local state = ctx.preview_state or {}
	ctx.preview_state = state
	local n, same = 0, ctx.preview ~= nil
	local function add(v)
		n = n + 1
		if state[n] ~= v then same = false end
		state[n] = v
	end
	local function effects(list)
		add(list)
		if type(list) ~= "table" then return end
		for id, params in pairs(list) do
			add(id)
			add(params)
			if type(params) == "table" then
				for k, v in pairs(params) do add(k) add(v) end
			end
		end
	end
	local target, settings = plan.target, config and config.settings or {}
	local opts = settings.tome or {}
	add(game.turn) add(player.x) add(player.y) add(player.changed)
	add(type(player.energy) == "table" and player.energy.value or player.energy) add(player.life) add(player.max_life)
	add(settings.mobile_autofight_hp) add(settings.locale)
	add(opts.immediate_melee_keys) add(opts.immediate_melee_keys_auto)
	add(player.mobile_autofight_mode) add(player.mobile_autofight_talent) add(plan.approach)
	add(ctx.confirmed) add(player.confused) add(player.silence) add(player.disarmed)
	add(plan.kind) add(plan.tid) add(plan.talent) add(player.talents and player.talents[plan.tid])
	add(target) add(target.x) add(target.y) add(target.life) add(target.changed)
	add(target.stealth) add(target.invisible) add(player.stealth) add(player.invisible)
	add(ctx.level.entities) add(ctx.count)
	add(ammo) add(ammo and ammo.infinite) add(ammo and ammo.combat and ammo.combat.shots_left)
	add(range) add(plan.aim) add(tg.type) add(tg.stop_block) add(tg.radius)
	add(tg.first_target) add(tg.simple_dir_request) add(tg.friendlyfire)
	add(player.mana) add(player.stamina) add(player.psi) add(player.vim)
	local resources = getActorResourceModule()
	if resources and resources.resources_def then
		for _, def in ipairs(resources.resources_def) do
			local key = def.short_name
			if key then add(player[key]) add(player["max_"..key]) end
		end
	end
	effects(player.tmp)
	effects(player.sustain_talents)
	effects(player.talents_cd)
	effects(target.tmp)
	if n ~= state.count then
		for i = n+1, state.count or 0 do state[i] = nil end
		state.count, same = n, false
	end
	if same then
		for _, cell in ipairs(ctx.preview_cells) do
			local actor = ctx.map(cell.x, cell.y, Map.ACTOR)
			if actor ~= cell.actor or (actor and not actor.dead and _M.isActorVisibleSafe(player, ctx.map, actor)) ~= cell.visible
				or safeAoEBlockPath(cell.probe, player, ctx.map, player.x, player.y, cell.x, cell.y) ~= cell.block then
				return false
			end
		end
	end
	return same
end

local function checkAutoFightSkill(ui, player, plan, ranged, dispatch)
	local zh = isZhLocale()
	local tid, target = plan.tid, plan.target
	local shoot = plan.kind == "shoot" or tid == player.T_SHOOT
	local t = tid and player:getTalentFromId(tid)
	plan.talent = t
	if not t or not player:knowTalent(tid) then
		if plan.kind == "shoot" then return zh and "未学会射击" or "Shoot not learned" end
		return zh and "绑定失效" or "Binding unavailable"
	end
	local function has(key) return player.attr and player:attr(key) end
	if has("encased") or has("encased_in_ice") then return zh and "被困，请手动操作" or "Encased. Act manually" end
	local shooter, ammunition
	if shoot then
		if not ranged then return zh and "需切换弓/投石索" or "Switch to bow/sling" end
		local main, ammo, off, focus = player:hasArcheryWeapon()
		if has("disarmed") or ammo == "disarmed" then return zh and "已被缴械" or "Disarmed" end
		shooter = main or off or focus
		if not shooter or type(ammo) ~= "table" then return zh and "需要匹配的弹药" or "Equip matching ammo" end
		if not (ammo.infinite or has("infinite_ammo")) and (tonumber(ammo.combat and ammo.combat.shots_left) or 0) <= 0 then
			return zh and "弹药耗尽" or "Out of ammo"
		end
		ammunition = ammo
		-- Mirror the dry-run resource check in archeryAcquireTargets.
		for _, launcher in pairs({main, off, focus}) do
			local costs = launcher.combat.use_resources
			local extra = ammo.combat and ammo.combat.use_resources
			if costs or extra then
				local total = table.mergeAdd(table.clone(costs or {}), extra or {})
				if not player:useResources(total, true) then return zh and "资源不足" or "Insufficient resources" end
			end
		end
		-- Shoot itself tries to switch to a reserve bow, even from a sling.
		if has("warden_swap") then
			local bow, _, _, psi = player:hasArcheryWeapon("bow")
			if not bow and not psi then return zh and "需切换弓" or "Switch to bow" end
		end
	end
	local mode, tg = ui:_autoFightSkill(player, t)
	if not mode then return zh and "绑定失效" or "Binding unavailable" end
	plan.aim = mode == "aim"
	local cd = player:isTalentCoolingDown(tid)
	if cd then
		plan.cooldown = tonumber(cd)
		return zh and "技能冷却中" or "On cooldown"
	end
	if has("stunned") then return zh and "已被震慑" or "Stunned" end
	if has("confused") then return zh and "已被混乱" or "Confused" end
	if has("silence") and (t.no_silence or t.is_spell) then return zh and "已被沉默" or "Silenced" end
	-- Arbitrary talent callbacks can depend on addon state. Keep eligibility live.
	if player.preUseTalent and not player:preUseTalent(t, true, true) then
		return zh and "资源不足或技能不可用" or "Insufficient resources or skill unavailable"
	end
	if not target then return zh and "视野内没有可见敌人。" or "No visible enemies in sight." end
	local range = shoot and ((player.archery_range and player:archery_range(t)) or (shooter.combat and shooter.combat.range))
		or tg.range or player:getTalentRange(t)
	if tg.range then range = math.min(range, tg.range) end
	local x, y = target.x, target.y
	local distance = core and core.fov and core.fov.distance and core.fov.distance(player.x, player.y, x, y)
		or math.sqrt((x-player.x)^2 + (y-player.y)^2)
	if distance > range or distance < (tg.min_range or 0) then return zh and "目标超出射程" or "Out of range" end
	local blocked = zh and "路径被阻挡" or "Path blocked"
	local ctx = plan.context
	if plan.preview and previewMatches(ctx, player, plan, tg, range, ammunition) then
		plan.reuse = ctx.preview
		return
	end
	if plan.preview then ctx.preview_cells = {} end
	if player.hasLOS and not player:hasLOS(x, y, nil, range) then return blocked end

	-- Test terrain through the engine's own line/corner walk. Avoid default
	-- bolt corner checks that call canSee and roll stealth. Complex footprints
	-- always require manual aim, regardless of which cells look empty.
	local map = game.level.map
	local bolt = tg.type == "bolt"
	local function blockPath(typ, lx, ly, corner)
		local block, hit, radius = safeAoEBlockPath(typ, player, map, player.x, player.y, lx, ly)
		if plan.preview then
			local actor = map(lx, ly, Map.ACTOR)
			local cells = ctx.preview_cells
			cells[#cells+1] = {x=lx, y=ly, actor=actor, block=block, probe={range=range},
				visible=actor and not actor.dead and _M.isActorVisibleSafe(player, map, actor)}
		end
		if (bolt or tg.stop_block) and not corner and (lx ~= x or ly ~= y) then
			local a = map(lx, ly, Map.ACTOR)
			if a and a ~= player and not a.dead then
				if _M.isActorVisibleSafe(player, map, a) then
					if player:reactionToward(a) < 0 then return true, true, true end
					plan.aim = true
				elseif dispatch and tg.friendlyfire ~= false and player:reactionToward(a) >= 0 then
					-- Physical collision still applies. Keep this out of HUD state and preview comparisons.
					plan.manual_only = true
				end
			end
		end
		return block, hit, radius
	end
	local probe = {type=bolt and "bolt" or "beam", range=range, actorblock=false, block_path=blockPath}
	local hit, _, _, tx, ty = player:canProject(probe, x, y)
	if not hit or tx ~= x or ty ~= y then return blocked end
	-- Player:getTarget can auto-accept a lone adjacent foe even without force_target.
	local opts = config and config.settings and config.settings.tome
	if (plan.aim or plan.manual_only) and range == 1 and opts and opts.immediate_melee_keys and opts.immediate_melee_keys_auto
		and not tg.first_target and not tg.simple_dir_request then
		return zh and "自动近战瞄准已开启，请手动操作" or "Auto-aim enabled. Act manually"
	end
end

function _M:_checkAutoFightSkill(player, plan, ranged, dispatch)
	-- A removed addon or an unusable target callback must not break the HUD.
	local ok, reason = pcall(checkAutoFightSkill, self, player, plan, ranged, dispatch)
	if not ok then reason = isZhLocale() and "绑定失效" or "Binding unavailable" end
	plan.reason = reason
end

-- The launcher expresses intent even when hasArcheryWeapon rejects its ammunition.
function _M:_autoFightContext(player)
	local function equipped(slot)
		local inv = player and player.getInven and player:getInven(player["INVEN_"..slot] or slot)
		return inv and inv[1]
	end
	local main, off, focus = equipped("MAINHAND"), equipped("OFFHAND"), equipped("PSIONIC_FOCUS")
	local quiver = equipped("QUIVER")
	local level = game and game.level
	local map = level and level.map
	local ctx = self._af_context
	if ctx and ctx.player == player and ctx.level == level and ctx.map == map
		and ctx.main == main and ctx.off == off and ctx.focus == focus and ctx.quiver == quiver then return ctx end
	if ctx then
		self._last_combat_target = nil
		self._autofight_hostile_cache = nil
		self._af_preview = nil
	end
	self._af_context = {player=player, level=level, map=map, main=main, off=off, focus=focus, quiver=quiver}
	return self._af_context
end

local function approachStep(player, target, cheb, ctx)
	local map = ctx.map
	local Map = package.loaded["engine.Map"]
	local function visible(x, y)
		return map.seens and map.seens(x, y)
	end
	local function allowed(x, y)
		if x == target.x and y == target.y then return true end
		if not visible(x, y) then return false end
		local occ = Map and Map.ACTOR and map(x, y, Map.ACTOR)
		return not (occ and _M.isActorVisibleSafe(player, map, occ)) and not isKnownTrapAt(map, x, y, player)
	end
	local px, py = player.x, player.y
	local tx, ty = target.x, target.y
	-- Cache only the proposed direction. Recheck occupancy, sight and traps on every use.
	local first = ctx.step
	if not first or not game.turn or first.turn ~= game.turn or first.px ~= px or first.py ~= py
		or first.tx ~= tx or first.ty ~= ty then
		first = {turn=game.turn, px=px, py=py, tx=tx, ty=ty}
		ctx.step = first
		local ok, Astar = pcall(require, "engine.Astar")
		if ok and Astar and Astar.new then
			local found, path = pcall(function()
				return Astar.new(map, player):calc(px, py, tx, ty, false, nil, allowed)
			end)
			if found and path and path[1] then first.x, first.y = path[1].x, path[1].y end
		end
	end
	local best_c, best_d2 = cheb, (tx-px)^2 + (ty-py)^2
	local dx, dy, trap
	local function consider(x, y)
		local c, d2 = math.max(math.abs(tx-x), math.abs(ty-y)), (tx-x)^2 + (ty-y)^2
		if c > best_c or (c == best_c and d2 >= best_d2) then return end
		if not visible(x, y) or isTileStepBlocked(map, x, y, player, target) then return end
		if isKnownTrapAt(map, x, y, player) then trap = true return end
		best_c, best_d2, dx, dy = c, d2, x-px, y-py
	end
	if first.x and first.y and math.abs(first.x-px) <= 1 and math.abs(first.y-py) <= 1 then
		consider(first.x, first.y)
	end
	if not dx then
		for x = px-1, px+1 do
			for y = py-1, py+1 do consider(x, y) end
		end
	end
	return dx, dy, trap
end

-- Both the HUD and the release handler resolve the same action without executing it.
function _M:_autoFightPlan(player, drawing, dispatch)
	local ctx = self:_autoFightContext(player)
	local function launcher(o) return o and (o.archery_kind or o.archery) end
	local hand = launcher(ctx.main) or launcher(ctx.off)
	local focus = launcher(ctx.focus)
	local melee = ctx.main and ctx.main.combat and not hand
	local ranged = hand or (focus and not melee)
	local approach = player.mobile_autofight_melee_approach
	if approach == nil then approach = melee and ctx.main.subtype ~= "staff" and not focus or false end
	local bound = player.mobile_autofight_mode == "talent"
	if not (bound or ranged) then ctx.preview = nil end
	local plan = {context=ctx, approach=approach, kind=bound and "skill" or ranged and "shoot" or "hold"}
	local zh = isZhLocale()
	if player.running or player.resting then ctx.preview = nil plan.kind = "stop" return plan end
	local target, cheb
	local last = ctx.confirmed
	if (bound or ranged) and last and last == self._last_combat_target and not last.dead
		and ctx.map and last.x and last.y and ctx.map(last.x, last.y, Map.ACTOR) == last
		and (not ctx.level.hasEntity or ctx.level:hasEntity(last))
		and _M.isActorVisibleSafe(player, ctx.map, last) and player:reactionToward(last) < 0 then
		target = last
	elseif drawing and game.turn then
		local entities = ctx.level and ctx.level.entities
		local count = entities and #(ctx.level.e_array or entities)
		if ctx.entities ~= entities or ctx.count ~= count then
			self._autofight_hostile_cache = nil
			ctx.entities, ctx.count = entities, count
		end
		local last_nearest = self._autofight_hostile_cache and self._autofight_hostile_cache.nearest
		if last_nearest and (last_nearest.dead or not last_nearest.x or not last_nearest.y
			or ctx.map(last_nearest.x, last_nearest.y, Map.ACTOR) ~= last_nearest
			or not _M.isActorVisibleSafe(player, ctx.map, last_nearest) or player:reactionToward(last_nearest) >= 0) then
			self._autofight_hostile_cache = nil
		end
		local _, nearest, distance = self:_hasAutofightVisibleHostile(player, ctx.level, ctx.map, game.turn)
		if nearest and not nearest.dead and _M.isActorVisibleSafe(player, ctx.map, nearest)
			and ctx.map(nearest.x, nearest.y, Map.ACTOR) == nearest and player:reactionToward(nearest) < 0 then
			target, cheb = nearest, distance
		end
	else
		target, cheb = _M.findNearestVisibleHostile(player, ctx.level)
	end
	plan.target = target
	local settings = config and config.settings or {}
	if bound or ranged then
		if bound then plan.tid = player.mobile_autofight_talent else plan.tid = player.T_SHOOT end
		plan.preview = drawing and not dispatch and game.turn ~= nil
		self:_checkAutoFightSkill(player, plan, (hand or focus) and true or false, dispatch)
		if plan.reuse then return plan.reuse end
		ctx.preview = plan.preview and not plan.reason and plan or nil
	elseif target and cheb then
		local per_actor = settings.tome and settings.tome.actor_based_movement_mode
		if player.attr and (player:attr("confused") or player:attr("encased") or player:attr("encased_in_ice")) then
			plan.reason = zh and "请手动操作" or "Act manually"
		elseif cheb == 1 then
			plan.kind, plan.dx, plan.dy = "attack", target.x-player.x, target.y-player.y
			if (per_actor and player.bump_attack_disabled) or (not per_actor and game.bump_attack_disabled) then
				plan.reason = zh and "碰撞攻击已关闭" or "Bump attack disabled"
			elseif player.attr and player:attr("warden_swap") and not player:hasDualWeapon()
				and player:hasDualWeapon(nil, nil, true) then
				-- T_ATTACK would switch to the reserve set before bumping.
				plan.reason = zh and "请手动切换武器" or "Switch weapons manually"
			end
		elseif not approach then
			plan.reason = zh and "原地待命，长按绑定技能或开启近战接敌" or "Hold ground. Long-press to bind or allow approach"
		elseif player.attr and player:attr("never_move") then
			plan.reason = zh and "无法移动" or "Cannot move"
		else
			local dx, dy, trap = approachStep(player, target, cheb, ctx)
			if dx then
				plan.kind, plan.dx, plan.dy = "move", dx, dy
			elseif trap then
				plan.reason = zh and "前方有陷阱" or "Trap ahead"
			else
				plan.reason = zh and "路径被阻挡" or "Path blocked"
			end
		end
	end
	if not target and not plan.reason then
		plan.reason = zh and "视野内没有可见敌人。" or "No visible enemies in sight."
	end
	local th = tonumber(settings.mobile_autofight_hp)
	if th ~= 0 and th ~= 40 and th ~= 50 and th ~= 75 then th = 60 end
	if th > 0 and player.life and player.max_life and player.max_life > 0 and player.life*100 <= th*player.max_life then
		plan.reason = (zh and "生命值 ≤ %d%%" or "Life <= %d%%"):format(th)
	end
	return plan
end

function _M:performAutoFight(player, preview)
	player = player or (game and game.player)
	if not (game and game.level and game.level.map and player and player == game.player) or player.dead
		or game._tick_time_sliced or (game.zone and game.zone.wilderness) or self:isTargeting()
		or (game.dialogs and #game.dialogs > 0) then return false end
	self:clearMapTapPreview()
	if player.running or player.resting then stopRunningOrResting() return false end
	local plan = self:_autoFightPlan(player, false, true)
	if preview and (preview.context ~= plan.context or preview.kind ~= plan.kind or preview.tid ~= plan.tid
		or preview.target ~= plan.target or preview.dx ~= plan.dx or preview.dy ~= plan.dy
		or preview.aim ~= plan.aim or preview.reason) then
		self._autofight_hostile_cache = nil
		plan.reason = plan.reason or (isZhLocale() and "状态已改变，请重试" or "Action changed. Tap again")
	end
	if plan.reason then
		local ctx, now = plan.context, nowMs()
		if ctx.message ~= plan.reason or now - ctx.at >= 900 then
			ctx.message, ctx.at = plan.reason, now
			if game.logPlayer then game.logPlayer(player, "%s", plan.reason) end
		end
		return false
	end
	if not plan.target then return false end
	if plan.kind == "move" and game.level.map(player.x + plan.dx, player.y + plan.dy, Map.ACTOR) then
		-- Do not reveal an unseen occupant through the preview or bump it on release.
		return false
	end
	if plan.tid then
		local used
		if plan.aim or plan.manual_only then
			local session = game._target_session_id or 0
			local request = plan.kind == "skill" and {tid=plan.tid, context=plan.context, talent=plan.talent}
			self._af_request = request
			local ok
			ok, used = pcall(player.useTalent, player, plan.tid)
			self._af_request = nil
			if not ok then error(used, 0) end
			-- A pending talent yields nil. Only claim the exclusive request
			-- opened by this dispatch, never a later cast of the same talent.
			if request and request.co and request.co == game.target_co and game._target_session_id == session + 1
				and self:isTargeting() and game.target_mode == "exclusive"
				and player.getCurrentTalent and player:getCurrentTalent() == plan.tid then
				self._af_preview = nil
				request.session, request.stage, request.zone = game._target_session_id, game.target.target_type, game.zone
				self._af_aim = request
			end
		else used = player:useTalent(plan.tid, nil, nil, nil, plan.target) end
		if not used then return false end
	elseif plan.dx then
		local act = dirToVirtual(plan.dx, plan.dy)
		if not act then return false end
		triggerVirtual(act)
	else return false end
	if util and util.haptic then util.haptic(plan.kind == "move" and 0 or 1) end
	return true
end

function _M:onMinimapToggled()
	-- Legacy SHOW_MAP can toggle the instance directly before activation.
	if not self._mobile_activated then self._pending_minimap_toggle = self.no_minimap end
	self:applyMobileLayout(true, true, self.no_minimap)
end

function _M:toggleMinimap()
	local cur_no_mm
	if self.no_minimap ~= nil then
		cur_no_mm = (self.no_minimap == true)
	elseif self.layout and self.layout.no_minimap ~= nil then
		cur_no_mm = (self.layout.no_minimap == true)
	else
		cur_no_mm = false
	end
	self.no_minimap = not cur_no_mm
	if util and util.isMobileUI and util.isMobileUI() then
		if type(config) == "table" and type(config.settings) == "table" then
			config.settings.mobile_show_minimap = not self.no_minimap
		end
		persistMobileSettings()
	end
	self:onMinimapToggled()
end

--- Open full-screen ShowMap directly on mobile (M20: bypass desktop 3-state SHOW_MAP cycle).
function _M:openFullMap()
	if not (game and game.level and game.level.map and type(game.registerDialog) == "function") then
		return nil
	end
	local ok_m, ShowMap = pcall(require, "mod.dialogs.ShowMap")
	if not (ok_m and ShowMap and type(ShowMap.new) == "function") then
		return nil
	end
	if type(game.dialogs) == "table" then
		local cls_name = ShowMap._NAME or ShowMap.__CLASSNAME
		for i = 1, #game.dialogs do
			local d = game.dialogs[i]
			if d and cls_name and d.__CLASSNAME == cls_name then
				return d
			end
		end
	end
	local ok_new, d = pcall(ShowMap.new)
	if not (ok_new and d) then return nil end
	game:registerDialog(d)
	return d
end

function _M:getMapSize()
	if self.layout and self.layout.is_sidebar and self.layout.map_rect then
		local mr = self.layout.map_rect
		return mr.x, mr.y, mr.w, mr.h
	end
	local w, h = core.display.size()
	return 0, 0, w, (self.map_h_stop or h or 80)
end

function _M:_desiredViewport()
	local w, h = core.display.size()
	local gh = (game and game.h and game.h > 0) and game.h or (h or 720)
	local gw = (game and game.w and game.w > 0) and game.w or (w or 1280)
	if self.layout and self.layout.is_sidebar and self.layout.map_rect then
		local mr = self.layout.map_rect
		return mr.x, mr.y, mr.w, mr.h
	end
	return 0, 0, gw, gh
end

function _M:flushPendingViewportResize()
	if not self._pending_viewport_resize or self._in_display then return false end
	if not (game and game.inited and game.resizeMapViewport) then return false end
	local vx, vy, vw, vh = self:_desiredViewport()
	self._pending_viewport_resize = false
	if self._last_viewport_x ~= vx or self._last_viewport_y ~= vy
		or self._last_viewport_w ~= vw or self._last_viewport_h ~= vh then
		self._last_viewport_x = vx
		self._last_viewport_y = vy
		self._last_viewport_w = vw
		self._last_viewport_h = vh
		self:clearMapTapPreview()
		self:clearTargetingLastTapTile()
		game:resizeMapViewport(vw, vh, vx, vy)
		return true
	end
	return false
end

function _M:activate()
	Minimalist.activate(self)
	if _M._pending_map_tap_migration_data then
		local data = _M._pending_map_tap_migration_data
		if game and type(game.saveSettings) == "function" then
			local ok_s, res_s = pcall(game.saveSettings, game, "mobile_settings", data)
			if ok_s and res_s == true then _M._pending_map_tap_migration_data = nil end
		end
	end
	if game and game.player then
		_M.applyMobileHotkeyPages(game.player, self)
	end
	self._mobile_activated = true
	self:applyMobileLayout(true, nil, self._pending_minimap_toggle)
	self._pending_minimap_toggle = nil
end

function _M:_getCurrentHotbarOffset()
	if self.hotkeys_display_icons and type(self.hotkeys_display_icons.mobile_slot_offset) == "number" then
		return math.max(0, math.floor(self.hotkeys_display_icons.mobile_slot_offset))
	end
	return math.max(0, math.floor(tonumber(self._hk_slot_offset) or 0))
end

function _M:_getHotbarViewInfo(player)
	local p = player or (game and game.player)
	local hk = self.layout and self.layout.hotkeys
	local cols = (hk and hk.cols) or 6
	local rows = (hk and hk.rows) or 2
	local per_view = cols * rows
	local total_pages = _M.getEffectiveMobileHotkeyPages(p)
	local total_slots = 12 * total_pages
	local preset = hk and hk.preset
	local is_standard_preset = (preset == "standard")
	local is_narrow_5 = (cols == 5 and (rows == 2 or is_standard_preset))
	local is_expanded = (per_view > 12) and (not is_standard_preset)
	local total_views = is_expanded and math.max(1, math.ceil(total_slots / per_view)) or total_pages
	local cur_page = math.max(1, math.min(total_pages, math.floor((p and tonumber(p.hotkey_page)) or 1)))
	local off = self:_getCurrentHotbarOffset()
	local cur_view
	if is_expanded then
		local start_slot = (cur_page - 1) * 12 + off + 1
		cur_view = util.bound(math.floor((start_slot - 1) / per_view) + 1, 1, total_views)
	else
		cur_view = cur_page
	end
	return {
		cols = cols,
		rows = rows,
		per_view = per_view,
		total_pages = total_pages,
		total_slots = total_slots,
		is_narrow_5 = is_narrow_5,
		is_expanded = is_expanded,
		total_views = total_views,
		cur_view = cur_view,
		cur_page = cur_page,
	}
end

function _M:_setHotbarView(player, view_idx)
	local p = player or (game and game.player)
	if not p then return end
	local info = self:_getHotbarViewInfo(p)
	local v = util.bound(math.floor(tonumber(view_idx) or 1), 1, info.total_views)
	local target_page, target_off
	if info.is_expanded then
		local start_slot = (v - 1) * info.per_view + 1
		target_page = math.floor((start_slot - 1) / 12) + 1
		target_off = (start_slot - 1) % 12
		self.hk_subpage = 0
	elseif info.is_narrow_5 then
		target_page = v
		target_off = (self.hk_subpage == 1) and 2 or 0
	else
		target_page = v
		target_off = 0
		self.hk_subpage = 0
	end
	if util and util.isMobileUI and util.isMobileUI() then
		if type(p.nb_hotkey_pages) ~= "number" or p.nb_hotkey_pages < info.total_pages then
			p.nb_hotkey_pages = info.total_pages
		end
	end
	if p.setHotkeyPage then
		p:setHotkeyPage(target_page)
	else
		p.hotkey_page = target_page
	end
	self._hk_slot_offset = target_off
	if self.hotkeys_display_icons then
		self.hotkeys_display_icons.mobile_slot_offset = target_off
		self.hotkeys_display_icons.mobile_max_slot = info.total_slots
	end
	self:_invalidateHotkeysDisplayHits()
	p.changed = true
end

function _M:_invalidateHotkeysDisplayHits()
	if self.hotkeys_display_icons then
		self.hotkeys_display_icons.clics = {}
		self.hotkeys_display_icons.dragclics = {}
		self.hotkeys_display_icons.cur_sel = nil
	end
	if self.hotkeys_display and self.hotkeys_display ~= self.hotkeys_display_icons then
		self.hotkeys_display.clics = {}
		self.hotkeys_display.dragclics = {}
		self.hotkeys_display.cur_sel = nil
	end
end

function _M:_syncHotbarViewBounds(player)
	local p = player or (game and game.player)
	local info = self:_getHotbarViewInfo(p)
	if p then
		self:_setHotbarView(p, info.cur_view)
	else
		local off = info.is_narrow_5 and ((self.hk_subpage == 1) and 2 or 0) or 0
		self._hk_slot_offset = off
		if self.hotkeys_display_icons then
			self.hotkeys_display_icons.mobile_slot_offset = off
			self.hotkeys_display_icons.mobile_max_slot = info.total_slots
		end
		self:_invalidateHotkeysDisplayHits()
	end
end

function _M:resizeIconsHotkeysToolbar(skip_viewport_resize)
	if not self.layout then self:resetPlaces() end
	local hk = self.layout.hotkeys
	local vx, vy, vw, vh = self:_desiredViewport()

	self.map_h_stop = vh
	self.map_h_stop_up = vh - hk.h
	self.map_h_stop_tooltip = self.map_h_stop_up

	if not self.hotkeys_display_icons then
		self.hotkeys_display_icons = HotkeysIconsDisplay.new(
			nil, hk.x, hk.y, hk.w, hk.h, nil,
			self.init_font_mono, self.init_size_mono, hk.icon_s, hk.icon_s
		)
		self.hotkeys_display_icons:enableShadow(0.6)
	else
		self.hotkeys_display_icons:resize(hk.x, hk.y, hk.w, hk.h, hk.icon_s, hk.icon_s)
	end
	self.hotkeys_display_icons.orient = "down"
	if game and game.player then
		_M.applyMobileHotkeyPages(game.player, self)
	else
		self:_syncHotbarViewBounds(nil)
	end

	if self.hotkeys_display_text and self.hotkeys_display_text.resize then
		self.hotkeys_display_text:resize(hk.x, hk.y, hk.w, hk.h)
	end

	self.hotkeys_display = self.hotkeys_display_icons
	if game then
		self.hotkeys_display.actor = game.player
		if game.player then game.player.changed = true end
		local vp_changed = (self._last_viewport_x ~= vx or self._last_viewport_y ~= vy
			or self._last_viewport_w ~= vw or self._last_viewport_h ~= vh)
		if not skip_viewport_resize and vp_changed then
			if self._in_display then
				self._pending_viewport_resize = true
				if not self._pending_viewport_scheduled and game.onTickEnd then
					self._pending_viewport_scheduled = true
					local owner_game, owner_ui = game, self
					game:onTickEnd(function()
						owner_ui._pending_viewport_scheduled = false
						if _G.game == owner_game and owner_game.uiset == owner_ui then
							owner_ui:flushPendingViewportResize()
						end
					end)
				end
			elseif game.inited and game.resizeMapViewport then
				self._pending_viewport_resize = false
				self._last_viewport_x = vx
				self._last_viewport_y = vy
				self._last_viewport_w = vw
				self._last_viewport_h = vh
				self:clearMapTapPreview()
				self:clearTargetingLastTapTile()
				game:resizeMapViewport(vw, vh, vx, vy)
			end
		end
	end
end

function _M:applyMobileLayout(resync_zones, skip_viewport_resize, minimap_override)
	self:resetJoystickState()
	-- Batch 39: Use a slightly more compact, readable font for the mobile sidebar combat log
	if self.logdisplay and not self._mobile_log_font_applied
		and type(core) == "table" and core.display and core.display.newFont and self.init_font then
		local compact_sz = math.max(12, math.floor((self.init_size_font or 16) * 0.82))
		local ok_f, f = pcall(core.display.newFont, self.init_font, compact_sz)
		if ok_f and f then
			self.logdisplay.font = f
			self.logdisplay.fsize = compact_sz
			if f.lineSkip then self.logdisplay.fh = f:lineSkip() end
			if self.logdisplay.cache then
				self.logdisplay.cache = setmetatable({}, { __mode = "v" })
			end
			self._mobile_log_font_applied = true
		end
	end
	self:_resetMobilePlaces(minimap_override)
	if self.logdisplay and self.logdisplay.resize then
		local gl = self.places.gamelog
		self.logdisplay:resize(0, 0, gl.w, gl.h)
		if self.logdisplay.display then self.logdisplay:display() end
	end
	if self.hotkeys_display_icons then
		self:resizeIconsHotkeysToolbar(skip_viewport_resize)
	elseif not skip_viewport_resize then
		self._pending_viewport_resize = true
		if self._in_display then
			if not self._pending_viewport_scheduled and game and game.onTickEnd then
				self._pending_viewport_scheduled = true
				local owner_game, owner_ui = game, self
				game:onTickEnd(function()
					owner_ui._pending_viewport_scheduled = false
					if _G.game == owner_game and owner_game.uiset == owner_ui then
						owner_ui:flushPendingViewportResize()
					end
				end)
			end
		else
			self:flushPendingViewportResize()
		end
	end
	if resync_zones and game and game.mouse then
		self:unregisterMobileZones(game.mouse)
		self:syncMobileZones(game.mouse, true)
	end
end

function _M:onSafeAreaChange()
	self._pending_minimap_toggle = nil
	self._label_cache = {}
	self._label_cache_count = 0
	self._card_text_cache = {}
	self._fonts_size = nil
	self:applyMobileLayout(true)
end

function _M:handleResolutionChange(w, h, ow, oh)
	self.map_h_stop = h or self.map_h_stop
	self:onSafeAreaChange()
	return true
end

--- Compute one-screen zero-scroll multi-column button grid geometry for the hotkey page picker.
-- Pure function (no side effects) so it can be deterministically verified across resolutions and dp scales.
function _M.computeHotkeyPageGridLayout(total, sw, sh, dp)
	total = math.max(1, math.floor(tonumber(total) or 7))
	sw = math.max(240, math.floor(tonumber(sw) or 800))
	sh = math.max(180, math.floor(tonumber(sh) or 480))
	local dp_fn
	if type(dp) == "function" then
		dp_fn = dp
	elseif type(dp) == "number" and isFiniteNumber(dp) and dp > 0 then
		local scale = dp
		dp_fn = function(v) return math.floor(v * scale + 0.5) end
	else
		dp_fn = (util and util.dp) or function(v) return v end
	end

	-- Respect mobile Dialog:resize tap-outside margins so reclampToSafeArea never clips the grid
	local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
	local max_dw = math.max(180, sw - pad_x * 2)
	local max_dh = math.max(120, sh - pad_y * 2)

	local chrome_x = 10
	local title_h = math.max(24, math.min(math.floor(dp_fn(34)), math.floor(max_dh * 0.22)))
	local chrome_y = title_h + 12
	local gap = math.max(4, math.min(math.floor(dp_fn(8)), math.floor(sw * 0.015)))
	local inner_pad = math.max(6, math.min(math.floor(dp_fn(10)), math.floor(sw * 0.02)))

	local cells_count = total + 1 -- pages 1..total + Close button
	local cols
	if sw < 360 then
		cols = (sw < 280) and 2 or 3
	elseif total <= 3 then
		cols = math.min(4, cells_count)
	else
		cols = 4
	end
	local rows = math.ceil(cells_count / cols)

	local max_grid_w = math.max(120, max_dw - chrome_x - inner_pad * 2)
	local max_grid_h = math.max(64, max_dh - chrome_y - inner_pad * 2)

	local want_cell_w = math.max(96, math.floor(dp_fn(124)))
	local want_grid_w = cols * want_cell_w + (cols - 1) * gap
	local grid_w = math.min(max_grid_w, math.max(math.min(max_grid_w, 240), want_grid_w))
	local cell_w = math.floor((grid_w - (cols - 1) * gap) / cols)
	grid_w = cell_w * cols + (cols - 1) * gap

	local min_touch_h = math.max(36, math.floor(dp_fn(44)))
	local want_cell_h = math.max(min_touch_h, math.floor(dp_fn(52)))
	local max_cell_h = math.floor((max_grid_h - (rows - 1) * gap) / rows)

	-- Modded total > 8 falls back to a scrollable list when rows cannot keep comfortable touch height
	local use_list_fallback = (total > 8 and max_cell_h < min_touch_h) or (max_cell_h < 24) or (cell_w < 48)
	local cell_h = math.max(24, math.min(want_cell_h, max_cell_h))
	local grid_h = cell_h * rows + (rows - 1) * gap

	local dw = math.min(max_dw, grid_w + chrome_x + inner_pad * 2)
	local dh = math.min(max_dh, grid_h + chrome_y + inner_pad * 2)

	local cells = {}
	for idx = 1, cells_count do
		local r = math.floor((idx - 1) / cols)
		local c = (idx - 1) % cols
		local cx = inner_pad + c * (cell_w + gap)
		local cy = inner_pad + r * (cell_h + gap)
		cells[idx] = {
			idx = idx,
			page = (idx <= total) and idx or nil,
			is_close = (idx == cells_count),
			row = r + 1,
			col = c + 1,
			x = cx,
			y = cy,
			w = cell_w,
			h = cell_h,
		}
	end

	return {
		total = total,
		cells_count = cells_count,
		cols = cols,
		rows = rows,
		cell_w = cell_w,
		cell_h = cell_h,
		gap = gap,
		inner_pad = inner_pad,
		grid_w = grid_w,
		grid_h = grid_h,
		dw = dw,
		dh = dh,
		max_dw = max_dw,
		max_dh = max_dh,
		compact_labels = (cell_w < math.floor(dp_fn(116))),
		use_list_fallback = use_list_fallback,
		cells = cells,
	}
end

function _M:openHotkeyPagePicker(player)
	local p = player or (game and game.player)
	if not p then return end
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog) then return end
	local vinfo = self:_getHotbarViewInfo(p)
	local total = vinfo.total_views
	local cur = vinfo.cur_view
	local counts = {}
	local ranges = {}
	for v = 1, total do
		local s_lo, s_hi
		if vinfo.is_expanded then
			s_lo = (v - 1) * vinfo.per_view + 1
			s_hi = math.min(vinfo.total_slots, v * vinfo.per_view)
		else
			s_lo = (v - 1) * 12 + 1
			s_hi = math.min(vinfo.total_slots, v * 12)
		end
		ranges[v] = { s_lo, s_hi }
		local cnt = 0
		if type(p.hotkey) == "table" then
			for s = s_lo, s_hi do
				if p.hotkey[s] then cnt = cnt + 1 end
			end
		end
		counts[v] = cnt
	end

	local function selectPage(pg)
		if not pg then return end
		if p.dead then return end
		if type(game) == "table" and game.player ~= p then return end
		self:clearTargetingSessionState()
		self.hk_subpage = 0
		self:_setHotbarView(p, pg)
		if util and util.haptic then util.haptic(0) end
	end

	local safe = getSafeAreaSafe()
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 480)
	local grid_layout = _M.computeHotkeyPageGridLayout(total, sw, sh, (util and util.dp) or nil)

	local ok_btn, Button = pcall(require, "engine.ui.Button")
	local can_grid = (type(Dialog.new) == "function" and type(Dialog.loadUI) == "function" and type(Dialog.setupUI) == "function")
		and ok_btn and Button and (type(Button.new) == "function")
		and (type(game) == "table" and type(game.registerDialog) == "function" and type(game.unregisterDialog) == "function")

	if can_grid and not grid_layout.use_list_fallback then
		local title = mobileLabel("Hotkey Pages", "技能栏翻页")
		local d = Dialog.new(title, grid_layout.dw, grid_layout.dh)
		d._mobile_hotkey_page_picker = true
		d._grid_layout = grid_layout
		if d.key and d.key.addBinds then
			d.key:addBinds{ EXIT = function() game:unregisterDialog(d) end }
		end

		local actual_iw = d.iw or (grid_layout.dw - 10)
		local actual_ih = d.ih or (grid_layout.dh - 46)
		local inner_pad = grid_layout.inner_pad
		local gap = grid_layout.gap
		local avail_w = math.max(80, actual_iw - inner_pad * 2)
		local avail_h = math.max(48, actual_ih - inner_pad * 2)
		local cell_w = math.min(grid_layout.cell_w, math.floor((avail_w - (grid_layout.cols - 1) * gap) / grid_layout.cols))
		local cell_h = math.min(grid_layout.cell_h, math.floor((avail_h - (grid_layout.rows - 1) * gap) / grid_layout.rows))
		local compact = grid_layout.compact_labels or (cell_w < 110)

		local created_btns = {}
		local page_buttons = {}
		local close_btn = nil
		local max_btn_w, max_btn_h = cell_w, cell_h
		for i = 1, #grid_layout.cells do
			local cell = grid_layout.cells[i]
			local btn_force_w = math.max(16, cell_w - 16)
			local btn
			if cell.page then
				local pg = cell.page
				local cnt = counts[pg] or 0
				local rng = ranges[pg]
				local lbl
				if vinfo.is_expanded and rng then
					if pg == cur then
						if compact then
							lbl = mobileLabel("#GOLD#* %d-%d (%d)#LAST#", "#GOLD#★ %d-%d (%d)#LAST#"):format(rng[1], rng[2], cnt)
						else
							lbl = (cnt > 0)
								and mobileLabel("#GOLD#* %d-%d (%d)#LAST#", "#GOLD#★ %d-%d (%d)#LAST#"):format(rng[1], rng[2], cnt)
								or mobileLabel("#GOLD#* %d-%d (0)#LAST#", "#GOLD#★ %d-%d (空)#LAST#"):format(rng[1], rng[2])
						end
					else
						if compact then
							lbl = (cnt > 0)
								and ("%d-%d (%d)"):format(rng[1], rng[2], cnt)
								or ("%d-%d"):format(rng[1], rng[2])
						else
							lbl = (cnt > 0)
								and mobileLabel("%d-%d (%d)", "%d-%d · %d"):format(rng[1], rng[2], cnt)
								or mobileLabel("%d-%d · -", "%d-%d · 空"):format(rng[1], rng[2])
						end
					end
				elseif pg == cur then
					if compact then
						lbl = (cnt > 0)
							and mobileLabel("#GOLD#* %d (%d)#LAST#", "#GOLD#★ %d (%d)#LAST#"):format(pg, cnt)
							or mobileLabel("#GOLD#* %d#LAST#", "#GOLD#★ %d#LAST#"):format(pg)
					else
						lbl = (cnt > 0)
							and mobileLabel("#GOLD#* P%d (%d)#LAST#", "#GOLD#★ 第%d页 (%d)#LAST#"):format(pg, cnt)
							or mobileLabel("#GOLD#* P%d (0)#LAST#", "#GOLD#★ 第%d页 (空)#LAST#"):format(pg)
					end
				else
					if compact then
						lbl = (cnt > 0)
							and mobileLabel("P%d (%d)", "%d (%d)"):format(pg, cnt)
							or mobileLabel("P%d", "%d · 空"):format(pg)
					else
						lbl = (cnt > 0)
							and mobileLabel("Page %d (%d)", "第%d页 · %d"):format(pg, cnt)
							or mobileLabel("Page %d · -", "第%d页 · 空"):format(pg)
					end
				end
				btn = Button.new{
					text = lbl,
					width = btn_force_w,
					height = cell_h,
					fct = function()
						selectPage(pg)
						game:unregisterDialog(d)
					end,
				}
				page_buttons[pg] = btn
			else
				btn = Button.new{
					text = mobileLabel("Close", "关闭"),
					width = btn_force_w,
					height = cell_h,
					fct = function()
						game:unregisterDialog(d)
					end,
				}
				close_btn = btn
			end
			created_btns[i] = btn
			if btn and type(btn.w) == "number" and btn.w > max_btn_w then max_btn_w = btn.w end
			if btn and type(btn.h) == "number" and btn.h > max_btn_h then max_btn_h = btn.h end
		end

		-- R2-N2: Verify real measured Button heights/widths fit inside dialog inner bounds;
		-- expand within safe viewport or fall back cleanly to scrollable listPopup when extreme fonts overflow.
		local used_w = max_btn_w * grid_layout.cols + (grid_layout.cols - 1) * gap
		local used_h = max_btn_h * grid_layout.rows + (grid_layout.rows - 1) * gap
		local need_iw = used_w + inner_pad * 2
		local need_ih = used_h + inner_pad * 2
		local grid_fits = true
		if need_iw > actual_iw or need_ih > actual_ih then
			local chrome_w = math.max(10, (d.w or grid_layout.dw) - actual_iw)
			local chrome_h = math.max(12, (d.h or grid_layout.dh) - actual_ih)
			local req_dw = math.max(d.w or grid_layout.dw, need_iw + chrome_w)
			local req_dh = math.max(d.h or grid_layout.dh, need_ih + chrome_h)
			if req_dw <= grid_layout.max_dw and req_dh <= grid_layout.max_dh and type(d.resize) == "function" then
				d:resize(req_dw, req_dh, true)
				actual_iw = d.iw or (req_dw - chrome_w)
				actual_ih = d.ih or (req_dh - chrome_h)
				if need_iw > actual_iw or need_ih > actual_ih then
					grid_fits = false
				end
			else
				grid_fits = false
			end
		end

		if grid_fits then
			local ox = math.max(0, math.floor((actual_iw - used_w) * 0.5))
			local oy = math.max(0, math.floor((actual_ih - used_h) * 0.5))
			local uis = {}
			for i = 1, #grid_layout.cells do
				local cell = grid_layout.cells[i]
				local cx = ox + (cell.col - 1) * (max_btn_w + gap)
				local cy = oy + (cell.row - 1) * (max_btn_h + gap)
				uis[#uis + 1] = { left = cx, top = cy, ui = created_btns[i] }
			end

			d._page_buttons = page_buttons
			d._close_button = close_btn
			d:loadUI(uis)
			d:setupUI(false, false)
			if d.setFocus then
				d:setFocus(page_buttons[cur] or page_buttons[1] or close_btn)
			end
			game:registerDialog(d)
			return d
		end
	end

	if not Dialog.listPopup then return end
	local items = {}
	for pg = 1, total do
		local cnt = counts[pg] or 0
		local rng = ranges[pg]
		local mark = (pg == cur) and "#GOLD#* " or "  "
		local lbl
		if vinfo.is_expanded and rng then
			lbl = (cnt > 0)
				and mobileLabel("Page %d [%d-%d] (%d bound)", "第 %d 页 [%d-%d]（已绑定 %d）"):format(pg, rng[1], rng[2], cnt)
				or mobileLabel("Page %d [%d-%d] (empty)", "第 %d 页 [%d-%d]（空）"):format(pg, rng[1], rng[2])
		else
			lbl = (cnt > 0)
				and mobileLabel("Page %d (%d bound)", "第 %d 页（已绑定 %d）"):format(pg, cnt)
				or mobileLabel("Page %d (empty)", "第 %d 页（空）"):format(pg)
		end
		items[#items + 1] = { name = mark .. lbl .. "#LAST#", page = pg }
	end
	return Dialog:listPopup(
		mobileLabel("Hotkey Pages", "技能栏翻页"),
		mobileLabel("Select a hotkey page to jump directly.", "选择要直接跳转的技能栏页码。"),
		items,
		math.min(math.max(220, sw - 48), math.max(320, math.floor(sw * 0.65))),
		math.min(math.max(200, sh - 64), math.max(260, math.floor(sh * 0.80))),
		function(item)
			if not item or not item.page then return end
			selectPage(item.page)
		end
	)
end

function _M:prevHotkeyPage(player)
	self:clearTargetingSessionState()
	local p = player or (game and game.player)
	if not p then return end
	local vinfo = self:_getHotbarViewInfo(p)
	if vinfo.is_expanded then
		local prev_v = (vinfo.cur_view <= 1) and vinfo.total_views or (vinfo.cur_view - 1)
		self:_setHotbarView(p, prev_v)
		return
	end
	local function stepPrevPage()
		local total = vinfo.total_pages
		local cur = vinfo.cur_page
		if p.prevHotkeyPage and (p.nb_hotkey_pages or 7) == total then
			p._in_mobile_hotkey_page_step = true
			local ok_step, err_step = pcall(p.prevHotkeyPage, p)
			p._in_mobile_hotkey_page_step = nil
			if not ok_step then error(err_step) end
		elseif p.setHotkeyPage then
			p:setHotkeyPage((cur <= 1) and total or (cur - 1))
		else
			p.hotkey_page = (cur <= 1) and total or (cur - 1)
		end
	end
	if vinfo.is_narrow_5 then
		if self.hk_subpage == 1 then
			self.hk_subpage = 0
		else
			self.hk_subpage = 1
			stepPrevPage()
		end
	else
		self.hk_subpage = 0
		stepPrevPage()
	end
	local off = (vinfo.is_narrow_5 and self.hk_subpage == 1) and 2 or 0
	self._hk_slot_offset = off
	if self.hotkeys_display_icons then
		self.hotkeys_display_icons.mobile_slot_offset = off
		self.hotkeys_display_icons.mobile_max_slot = vinfo.total_slots
	end
	self:_invalidateHotkeysDisplayHits()
	p.changed = true
end

function _M:nextHotkeyPage(player)
	self:clearTargetingSessionState()
	local p = player or (game and game.player)
	if not p then return end
	local vinfo = self:_getHotbarViewInfo(p)
	if vinfo.is_expanded then
		local next_v = (vinfo.cur_view >= vinfo.total_views) and 1 or (vinfo.cur_view + 1)
		self:_setHotbarView(p, next_v)
		return
	end
	local function stepNextPage()
		local total = vinfo.total_pages
		local cur = vinfo.cur_page
		if p.nextHotkeyPage and (p.nb_hotkey_pages or 7) == total then
			p._in_mobile_hotkey_page_step = true
			local ok_step, err_step = pcall(p.nextHotkeyPage, p)
			p._in_mobile_hotkey_page_step = nil
			if not ok_step then error(err_step) end
		elseif p.setHotkeyPage then
			p:setHotkeyPage((cur >= total) and 1 or (cur + 1))
		else
			p.hotkey_page = (cur >= total) and 1 or (cur + 1)
		end
	end
	if vinfo.is_narrow_5 then
		if self.hk_subpage == 0 then
			self.hk_subpage = 1
		else
			self.hk_subpage = 0
			stepNextPage()
		end
	else
		self.hk_subpage = 0
		stepNextPage()
	end
	local off = (vinfo.is_narrow_5 and self.hk_subpage == 1) and 2 or 0
	self._hk_slot_offset = off
	if self.hotkeys_display_icons then
		self.hotkeys_display_icons.mobile_slot_offset = off
		self.hotkeys_display_icons.mobile_max_slot = vinfo.total_slots
	end
	self:_invalidateHotkeysDisplayHits()
	p.changed = true
end

function _M:getHotkeyPageLabel(player)
	local p = player or (game and game.player)
	local vinfo = self:_getHotbarViewInfo(p)
	if vinfo.is_narrow_5 then
		return ("%d%s/%d"):format(vinfo.cur_page, self.hk_subpage == 1 and "b" or "a", vinfo.total_pages)
	end
	return ("%d/%d"):format(vinfo.cur_view, vinfo.total_views)
end

local function snapshotHotkeyBinding(player, slot, session_id)
	if not (player and slot) then return nil end
	local hk = player.hotkey and player.hotkey[slot]
	return {
		player = player,
		slot = slot,
		bind_type = (type(hk) == "table") and hk[1] or hk,
		bind_id = (type(hk) == "table") and hk[2] or nil,
		session = session_id or (game and game._target_session_id) or 0,
	}
end

local function hotkeySnapMatches(snap, player, slot, session_id)
	if not (snap and player and slot) then return false end
	if snap.player ~= player or snap.slot ~= slot then return false end
	if snap.session ~= (session_id or (game and game._target_session_id) or 0) then return false end
	local hk = player.hotkey and player.hotkey[slot]
	local cur_type = (type(hk) == "table") and hk[1] or hk
	local cur_id = (type(hk) == "table") and hk[2] or nil
	return cur_type == snap.bind_type and cur_id == snap.bind_id
end

function _M:clearTargetingLastTapTile()
	self._targeting_last_tap_tile = nil
end

function _M:clearTargetingSessionState()
	self._projection, self._subprojections = nil, nil
	if self._frame_target_eval_buf then self._frame_target_eval_buf.plan = nil end
	self._targeting_hotkey_snap = nil
	self._last_activated_hotkey_snap = nil
	self._targeting_hotkey_slot = nil
	self._last_activated_hotkey_slot = nil
	self._targeting_last_tap_tile = nil
end

function _M:_setCamMode(mode)
	local m = (mode == "free_pan" or mode == "targeting") and mode or "follow"
	self._cam_mode = m
	self._map_panned = (m == "free_pan")
	if m == "follow" then
		self._panned_hostile = nil
		self._blind_approach_steps = 0
	end
end

function _M:_isFreePanActive()
	if self._cam_mode == "targeting" then return false end
	return self._cam_mode == "free_pan" or self._map_panned == true
end

function _M:_resetCameraTrackingState(clear_combat_target)
	self._cam_mode = "follow"
	self._map_panned = false
	self._panned_hostile = nil
	self._pre_target_cam = nil
	self._cycle_anchor_entity = nil
	self._aoe_primary_hit_entity = nil
	self._aoe_selected_x = nil
	self._aoe_selected_y = nil
	self._blind_approach_steps = 0
	if clear_combat_target then
		self._last_combat_target = nil
		self._last_observed_life = nil
	end
end

function _M:_syncPanContext(player, level)
	if level ~= self._last_pan_level or player ~= self._last_pan_player then
		local player_changed = (player ~= self._last_pan_player)
		self._last_pan_level = level
		self._last_pan_player = player
		self:_resetCameraTrackingState(true)
		if player_changed then
			self:resetLowHpGuard()
			self:resetSustainWatch()
		end
		if player and not player.dead and type(player.life) == "number" then
			self._last_observed_life = player.life
		end
	elseif player and player.dead then
		self:_resetCameraTrackingState(true)
		self:resetLowHpGuard()
		self:resetSustainWatch()
	end
end

local function isTargetPathReachable(player, map, tt, ox, oy, tx, ty)
	if not (ox and oy and tx and ty) then return true end
	if ox == tx and oy == ty then return true end
	if tt.mobile_allow_out_of_range or tt.no_restrict or tt.pass_terrain then return true end
	if type(tt.block_path) ~= "function" then return true end
	local l = nil
	if type(core) == "table" and core.fov and type(core.fov.line) == "function" then
		l = core.fov.line(ox, oy, tx, ty)
	end
	if not (l and l.step) then return true end
	local use_safe = map and safeAoEBlockPath and isDefaultTargetBlockPath(tt.block_path)
	local function checkBlk(lx, ly)
		if use_safe then
			return safeAoEBlockPath(tt, player, map, ox, oy, lx, ly) and true or false
		end
		local ok_b, blk = pcall(tt.block_path, tt, lx, ly, true)
		return ok_b and blk and true or false
	end
	local stop_before = (tt.stop_before_target == true)
	local prev_x, prev_y = ox, oy
	for _ = 1, 80 do
		local lx, ly = l:step()
		if not lx or not ly then break end
		if lx == tx and ly == ty then
			if stop_before and (prev_x ~= ox or prev_y ~= oy) then
				if checkBlk(prev_x, prev_y) then return false end
			end
			return true
		end
		if checkBlk(lx, ly) then
			return false
		end
		prev_x, prev_y = lx, ly
	end
	return true
end

local function getClampedViewportCenter(map, safe_rect, fallback_x, fallback_y)
	if not (map and map.viewport) then
		return fallback_x, fallback_y
	end
	local cx = (map.mx or 0) + (safe_rect and safe_rect.vis_cx or math.floor((map.viewport.mwidth or 1) / 2))
	local cy = (map.my or 0) + (safe_rect and safe_rect.vis_cy or math.floor((map.viewport.mheight or 1) / 2))
	if map.w and map.w > 0 then cx = util.bound(cx, 0, map.w - 1) end
	if map.h and map.h > 0 then cy = util.bound(cy, 0, map.h - 1) end
	return cx, cy
end

local function resolveTargetOriginAndRange(player, t_type, tt)
	local ox = t_type.start_x or t_type.x or tt.start_x or tt.x
		or (t_type.source_actor and t_type.source_actor.x)
		or (tt.source_actor and tt.source_actor.x)
		or (player and player.x)
	local oy = t_type.start_y or t_type.y or tt.start_y or tt.y
		or (t_type.source_actor and t_type.source_actor.y)
		or (tt.source_actor and tt.source_actor.y)
		or (player and player.y)
	local eff_range = tt.range
	-- Actor scans iterate level.entities. Keep grid scan bounds finite.
	local scan_kind = t_type.scan_on or tt.scan_on
	if tt.mobile_allow_out_of_range and (not scan_kind or scan_kind == Map.ACTOR) then
		eff_range = math.huge
	end
	if eff_range == 0 or eff_range == nil then
		local aoe_r = math.max(
			(type(tt.cone) == "number" and tt.cone or 0),
			(type(tt.widebeam) == "number" and tt.widebeam or 0),
			(type(tt.radius) == "number" and tt.radius or 0),
			(type(tt.wall) == "number" and tt.wall or 0)
		)
		if aoe_r > 0 then eff_range = aoe_r end
	end
	if type(eff_range) ~= "number" or eff_range <= 0 then eff_range = 20 end
	local min_range = (type(tt.min_range) == "number" and tt.min_range > 0) and tt.min_range or 0
	return ox, oy, eff_range, min_range
end

function _M:frameTargetCamera(map, player, tx, ty, opts)
	local m = map or (game and game.level and game.level.map)
	local p = player or (game and game.player)
	if not (m and tx and ty) then return false end
	if not m.viewport then
		if m.centerViewAround then
			m:centerViewAround(tx, ty)
			if m._map and m._map.setScroll then m._map:setScroll(m.mx, m.my, 0) end
			return true
		end
		return false
	end
	local sr = _M.computeTargetSafeTileRect(m, self.layout)
	local new_mx, new_my = _M.computeTargetCameraScroll(m, p, tx, ty, sr, opts)
	if new_mx ~= m.mx or new_my ~= m.my then
		m.mx = new_mx
		m.my = new_my
		m.changed = true
		if m.checkMapViewBounded then
			m:checkMapViewBounded()
		end
		if m._map and m._map.setScroll then
			m._map:setScroll(m.mx, m.my, 0)
		end
		return true
	end
	return false
end

function _M:onTargetModePreBegin(typ)
	local player = game and game.player
	local level = game and game.level
	local map = level and level.map
	self:_syncPanContext(player, level)
	self:updateLowHpGuard(player)
	local was_panned = self:_isFreePanActive()
		and ((not map or not map.viewport) or _M.isMapPannedFromPlayer(player, map))
	self._pre_target_cam = {
		was_panned = was_panned and true or false,
		cam_mode = self._cam_mode or "follow",
		mx = map and map.mx,
		my = map and map.my,
		level = level,
		player = player,
	}
	self._cycle_anchor_entity = nil
	self._aoe_primary_hit_entity = nil
	self._aoe_selected_x = nil
	self._aoe_selected_y = nil
	self:_setCamMode("targeting")
end

-- Only change the expanded display type. The original request and the
-- entity returned to the talent must retain the engine's normal semantics.
local function keepManualSpot() end

local function setManualSpotDisplay(tt, default, manual)
	if tt.multiple then
		for _, sub in ipairs(tt) do setManualSpotDisplay(sub, default, manual) end
	elseif tt.display_default_target == default or tt.display_default_target == keepManualSpot then
		tt.display_default_target = manual and keepManualSpot or default
	end
end

function _M:prepareTargetHighlights(target)
	if game.target ~= target then return end
	-- A modal can temporarily own the keys while the target stays active.
	-- Do not fall through to unrestricted callbacks during that frame.
	if not self:isTargeting() then return true end
	local t, spot = target.target_type, target.target
	if not t or not spot then return true end
	local map, p = game.level.map, game.player
	if t.immediate_keys then
		-- Target:display still draws the directional arrows after this hook.
		-- Supply the same display origin Target:realDisplay normally sets.
		local source = t.source_actor or target.source_actor or p
		t.start_x = t.start_x or t.x or source.x
		t.start_y = t.start_y or t.y or source.y
	end
	local helper = require "mod.class.uiset.MobileProjection"
	local rect = self.layout and self.layout.map_rect
	if t.multiple then
		-- Each visible origin has independent geometry. The combined effect
		-- cannot be inferred from the individual display definitions.
		local cache = self._subprojections or {}
		self._subprojections = cache
		local changed = not cache.merged or #cache ~= #t
		for i,sub in ipairs(t) do
			local slot = cache[i] or {}
			cache[i] = slot
			slot.target, slot.target_type = spot, sub
			local plan = helper.get(slot, _M, p, map, slot, nil, nil, true)
			if slot.visible_plan ~= plan then changed = true end
			slot.visible_plan = plan
		end
		for i=#cache,#t+1,-1 do cache[i] = nil end
		if changed then
			local plans = {}
			for _,slot in ipairs(cache) do plans[#plans+1] = slot.visible_plan end
			cache.merged = target:mergeHighlights(plans)
		end
		return true, cache.merged, rect
	end
	local actor = spot.entity
	if t.display_default_target == package.loaded["engine.Target"].defaults.display_default_target
		and actor and not actor.dead and _M.isActorVisibleSafe(p,map,actor) then
		spot.x, spot.y = actor.x, actor.y
	end
	-- Mobile:display prepares the strip before Minimalist draws the map.
	-- Share that footprint only within this draw. Recheck after a FOV update.
	local frame = self._in_display and self._frame_target_eval
	local plan = projection(p,map,target,frame and frame.plan)
	if frame and frame.plan ~= plan then
		frame.plan = plan
		frame.info = _M.evaluateTarget(p, game.level, target, plan)
		self._target_info = frame.info
	end
	return true,plan,rect
end

function _M:displayTargetWarnings(plan,rect,tw,th)
	if plan.friends and #plan.friends > 0 then
		require("mod.class.uiset.MobileProjection").drawFriends(plan,rect,tw,th)
	end
end

function _M:onMobileTargetChanged(how)
	local target = game and game.target
	local tt = target and target.target_type
	local prev = self._targeting_last_tap_tile
	if prev and target and target.target and (prev.x ~= target.target.x or prev.y ~= target.target.y) then
		self:clearTargetingLastTapTile()
	end
	local Target = package.loaded["engine.Target"]
	local default = Target and Target.defaults and Target.defaults.display_default_target
	local manual = how == "mouse" or how == "touch" or how == "freemove" or how == "dir_from"
	if tt and default and (manual or how == "scan") then
		setManualSpotDisplay(tt, default, manual)
	end
	if self._mobile_suppress_target_cam_snap then
		return true
	end
	local player = game and game.player
	local level = game and game.level
	local map = level and level.map
	local t = game and game.target and game.target.target
	if not (map and t and t.x and t.y) then
		return true
	end
	if manual then
		self._aoe_primary_hit_entity = nil
		self._aoe_selected_x = nil
		self._aoe_selected_y = nil
	end
	if how == "mouse" then
		-- Single tap on map: never shift camera under finger
		return true
	end
	if how == "freemove" or how == "dir_from" then
		self._cycle_anchor_entity = nil
	end
	if how == "touch" or how == "freemove" or how == "dir_from" then
		if not map.viewport then return true end
		local sr = _M.computeTargetSafeTileRect(map, self.layout)
		if _M.isTileInSafeRect(t.x, t.y, map, sr, 1) then
			return true
		end
		local eff_mx = math.min(1, math.max(0, math.floor((sr.vis_w - 1) / 2)))
		local eff_my = math.min(1, math.max(0, math.floor((sr.vis_h - 1) / 2)))
		local cur_mx, cur_my = map.mx or 0, map.my or 0
		local x1 = cur_mx + sr.left_pad + eff_mx
		local x2 = cur_mx + sr.left_pad + sr.vis_w - 1 - eff_mx
		local y1 = cur_my + sr.top_pad + eff_my
		local y2 = cur_my + sr.top_pad + sr.vis_h - 1 - eff_my
		local dx = (t.x < x1) and (t.x - x1) or ((t.x > x2) and (t.x - x2) or 0)
		local dy = (t.y < y1) and (t.y - y1) or ((t.y > y2) and (t.y - y2) or 0)
		if how == "touch" then
			dx = util.bound(dx, -1, 1)
			dy = util.bound(dy, -1, 1)
		end
		local new_mx, new_my = clampMapScroll(map, cur_mx + dx, cur_my + dy)
		if new_mx ~= cur_mx or new_my ~= cur_my then
			map.mx = new_mx
			map.my = new_my
			map.changed = true
			if map.checkMapViewBounded then map:checkMapViewBounded() end
			if map._map and map._map.setScroll then map._map:setScroll(map.mx, map.my, 0) end
		end
		return true
	end
	if how == "scan" then
		self:frameTargetCamera(map, player, t.x, t.y)
		return true
	end
	return true
end

local function collectNonActorScanCandidates(player, map, tt, scan_kind, filter, ox, oy, eff_range, min_range)
	local tier_a, tier_b = {}, {}
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	local map_callable = (type(map) == "function") or (mt and mt.__call)
	if not (map_callable and ox and oy) then
		return tier_a, tier_b
	end
	local rad = math.max(eff_range or 20, 20)
	local x1 = math.max(0, ox - rad)
	local x2 = math.min((map.w or (ox + rad + 1)) - 1, ox + rad)
	local y1 = math.max(0, oy - rad)
	local y2 = math.min((map.h or (oy + rad + 1)) - 1, oy + rad)
	for x = x1, x2 do
		for y = y1, y2 do
			if (x ~= ox or y ~= oy) and (not map.seens or map.seens(x, y)) then
				local ent = map(x, y, scan_kind)
				if ent and (not filter or filter(ent)) then
					local d = gridDistance(ox, oy, x, y) or 9999
					local d_player = gridDistance(player.x, player.y, x, y) or d
					local has_los = (player.hasLOS and player:hasLOS(x, y)) and 1 or 0
					local in_range = (d <= eff_range and d >= min_range)
					local reachable = in_range and isTargetPathReachable(player, map, tt, ox, oy, x, y)
					local rec = {
						e = ent,
						raw = ent,
						tier = reachable and 1 or 2,
						d = d,
						d_player = d_player,
						has_los = has_los,
						uid = (type(ent) == "table" and ent.uid) or 0,
						x = x,
						y = y,
						in_vp = _M.isTileInViewport(x, y, map),
					}
					if reachable then
						tier_a[#tier_a + 1] = rec
					else
						tier_b[#tier_b + 1] = rec
					end
				end
			end
		end
	end
	return tier_a, tier_b
end

--- Zero-RNG read-only mirror of Target.defaults.block_path (for_highlights = true).
-- Uses _M.isActorVisibleSafe instead of source_actor:canSee to avoid stealth/invis RNG drift.
safeAoEBlockPath = function(tt, player, map, ox, oy, lx, ly)
	if map.isBound and not map:isBound(lx, ly) then
		return true, false, false
	elseif not tt.no_restrict then
		if tt.range ~= nil and ox and oy then
			local dist = gridDistance(ox, oy, lx, ly)
			if dist and dist > tt.range then return true, false, false end
		end
		local is_known = ((map.remembers and map.remembers(lx, ly)) or (map.seens and map.seens(lx, ly))) and true or false
		if tt.requires_knowledge and not is_known then
			return true, false, false
		end
		local trn_block, trn_pass
		if not tt.pass_terrain and map.checkEntity and Map and Map.TERRAIN then
			trn_block = map:checkEntity(lx, ly, Map.TERRAIN, "block_move") or false
			if trn_block then
				trn_pass = map:checkEntity(lx, ly, Map.TERRAIN, "pass_projectile") or false
				if not trn_pass then
					if not is_known then
						return false, "unknown", true
					else
						return true, true, false
					end
				end
			end
		end
		if tt.stop_block then
			local nb = 0
			if map.checkAllEntitiesCount then
				nb = map:checkAllEntitiesCount(lx, ly, "block_move") or 0
			elseif map.checkEntity and Map and Map.TERRAIN and map:checkEntity(lx, ly, Map.TERRAIN, "block_move") then
				nb = 1
			end
			if nb > 0 and map.checkEntity and Map and Map.TERRAIN then
				if trn_block == nil then trn_block = map:checkEntity(lx, ly, Map.TERRAIN, "block_move") end
				if trn_block and (tt.pass_terrain or (trn_pass == nil and map:checkEntity(lx, ly, Map.TERRAIN, "pass_projectile") or trn_pass)) then
					nb = nb - 1
				end
			end
			if nb > 0 and (tt.friendlyblock ~= nil or not tt.actorblock) then
				local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
				local a = ((type(map) == "function" or (mt and mt.__call)) and Map and Map.ACTOR) and map(lx, ly, Map.ACTOR) or nil
				if a then
					if tt.friendlyblock ~= nil and player and player.reactionToward and player:reactionToward(a) >= 0 then
						if not tt.friendlyblock then nb = nb - 1 end
					elseif not tt.actorblock then
						nb = nb - 1
					end
				end
			end
			if nb > 0 then
				if not is_known then
					return false, "unknown", true
				else
					local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
					local a = ((type(map) == "function" or (mt and mt.__call)) and Map and Map.ACTOR) and map(lx, ly, Map.ACTOR) or nil
					-- Keep `a ~= nil`: only an unseen Actor is hidden for highlights;
					-- non-actor blocking entities (e.g. closed doors/barriers) remain blocking, matching ActorProject.
					if nb == 1 and a and not _M.isActorVisibleSafe(player, map, a) then
						return false, true, true
					end
				end
				return true, true, true
			end
		end
		if not is_known then
			return false, "unknown", true
		end
	end
	return false, true, true
end

--- Zero-RNG read-only mirror of Target.defaults.block_radius (for_highlights = true).
local function safeAoEBlockRadius(tt, player, map, lx, ly)
	if map.isBound and not map:isBound(lx, ly) then return true end
	if tt.no_restrict then return false end
	local is_known = ((map.remembers and map.remembers(lx, ly)) or (map.seens and map.seens(lx, ly))) and true or false
	if tt.requires_knowledge and not is_known then return true end

	local blocked, trn_block, trn_pass = false, nil, nil
	if not tt.pass_terrain and map.checkEntity and Map and Map.TERRAIN then
		trn_block = map:checkEntity(lx, ly, Map.TERRAIN, "block_move") or false
		if trn_block then
			trn_pass = map:checkEntity(lx, ly, Map.TERRAIN, "pass_projectile") or false
			if not trn_pass then blocked = true end
		end
	end
	if not blocked and tt.stop_block then
		local nb = 0
		if map.checkAllEntitiesCount then
			nb = map:checkAllEntitiesCount(lx, ly, "block_move") or 0
		elseif map.checkEntity and Map and Map.TERRAIN and map:checkEntity(lx, ly, Map.TERRAIN, "block_move") then
			nb = 1
		end
		if nb > 0 and map.checkEntity and Map and Map.TERRAIN then
			if trn_block == nil then trn_block = map:checkEntity(lx, ly, Map.TERRAIN, "block_move") end
			if trn_block and (tt.pass_terrain or (trn_pass == nil and map:checkEntity(lx, ly, Map.TERRAIN, "pass_projectile") or trn_pass)) then
				nb = nb - 1
			end
		end
		if nb > 0 then
			local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
			local a = ((type(map) == "function" or (mt and mt.__call)) and Map and Map.ACTOR) and map(lx, ly, Map.ACTOR) or nil
			if a then
				if not _M.isActorVisibleSafe(player, map, a) then
					nb = nb - 1
				else
					if tt.friendlyblock == nil and not tt.actorblock then
						nb = nb - 1
					elseif tt.friendlyblock ~= nil and player and player.reactionToward and player:reactionToward(a) >= 0 then
						if not tt.friendlyblock then nb = nb - 1 end
					elseif not tt.actorblock then
						nb = nb - 1
					end
				end
			end
		end
		if nb > 0 then blocked = true end
	end
	if blocked and is_known then return true end
	return false
end

local ALLOWED_AOE_TYPES = {
	ball = true,
	beam = true,
	cone = true,
	widebeam = true,
}

--- Classify strict whitelist AoE shape ("ball" | "beam" | "cone" | "widebeam") or nil if ineligible.
function _M.classifyMobileAoEShape(t_type, tt, preview)
	t_type = type(t_type) == "table" and t_type or {}
	tt = type(tt) == "table" and tt or t_type
	if t_type.no_restrict or tt.no_restrict then return nil end
	if t_type.simple_dir_request or tt.simple_dir_request then return nil end
	if t_type.multiple or tt.multiple then return nil end
	if t_type.stop_before_target or tt.stop_before_target then return nil end
	if t_type.wall or tt.wall or t_type.type == "wall" or tt.type == "wall" then return nil end
	if t_type.triangle or tt.triangle then return nil end
	if t_type.filter ~= nil or tt.filter ~= nil then return nil end
	if not preview and (t_type.range == 0 or tt.range == 0) and type(tt.ball) == "number" and tt.ball > 0 then return nil end

	local raw_type = tt.type or t_type.type
	if raw_type ~= nil and not ALLOWED_AOE_TYPES[raw_type] then return nil end

	local Target = package.loaded["engine.Target"]
	if not Target then
		local ok_t, mod_t = pcall(require, "engine.Target")
		if ok_t then Target = mod_t end
	end
	local def_bp = Target and Target.defaults and Target.defaults.block_path
	local def_br = Target and Target.defaults and Target.defaults.block_radius
	if t_type.block_path ~= nil and t_type.block_path ~= def_bp then return nil end
	if tt.block_path ~= nil and tt.block_path ~= def_bp then return nil end
	if t_type.block_radius ~= nil and t_type.block_radius ~= def_br then return nil end
	if tt.block_radius ~= nil and tt.block_radius ~= def_br then return nil end

	local has_ball = (type(tt.ball) == "number" and tt.ball > 0)
	local has_cone = (type(tt.cone) == "number" and tt.cone > 0)
	local has_wide = (type(tt.widebeam) == "number" and tt.widebeam > 0)
	-- Note: Target:getType matches "beam" inside "widebeam", setting both line=true and widebeam>0.
	local has_beam = (tt.line == true) and not has_wide
	local count = (has_ball and 1 or 0) + (has_beam and 1 or 0) + (has_cone and 1 or 0) + (has_wide and 1 or 0)
	if count ~= 1 then return nil end

	if not (type(core) == "table" and type(core.fov) == "table" and type(core.fov.line) == "function") then
		return nil
	end
	if has_ball then
		if type(core.fov.calc_circle) ~= "function" then return nil end
		return "ball", tt.ball
	elseif has_beam then
		return "beam", 0
	elseif has_cone then
		if type(core.fov.calc_beam_any_angle) ~= "function" then return nil end
		return "cone", tt.cone
	elseif has_wide then
		if type(core.fov.calc_wide_beam) ~= "function" then return nil end
		return "widebeam", tt.widebeam
	end
	return nil
end

--- Simulate an AoE cast at (tx, ty) using zero-RNG projection geometry mirroring ActorProject.lua.
local function simulateAoECandidate(ctx, tx, ty)
	local shape = ctx.shape
	local ox, oy = ctx.ox, ctx.oy
	if (shape == "cone" or shape == "widebeam") and tx == ox and ty == oy then
		return { tx = tx, ty = ty, enemy_hits = 0, vetoed = false, hits_anchor = false, valid = false }
	end

	local tt = ctx.tt
	local player = ctx.player
	local map = ctx.map
	local stride = ctx.stride
	local hostile_at = ctx.hostile_at
	local friendly_at = ctx.friendly_at
	local anchor_e = ctx.anchor_e
	local self_can_hurt = ctx.self_can_hurt
	local friend_can_hurt = ctx.friend_can_hurt
	local act_exclude = ctx.act_exclude
	local grid_exclude = ctx.grid_exclude
	local map_w = map.w or 100
	local map_h = map.h or 100
	local force_max = tt.force_max_range and true or false

	local stop_x, stop_y = ox, oy
	local stop_radius_x, stop_radius_y = ox, oy
	local beam_xs, beam_ys = nil, nil
	if shape == "beam" or shape == "widebeam" then
		beam_xs, beam_ys = {}, {}
	end

	local l
	if player and type(player.lineFOV) == "function" and player.x and player.y then
		l = player:lineFOV(tx, ty, nil, nil, ox, oy)
	else
		l = core.fov.line(ox, oy, tx, ty)
	end
	if not (l and l.step) then
		return { tx = tx, ty = ty, enemy_hits = 0, vetoed = false, hits_anchor = false, valid = false }
	end
	if l.set_corner_block then
		l:set_corner_block(ctx.block_corner)
	end

	local lx, ly, blocked_corner_x, blocked_corner_y = l:step(force_max)
	if blocked_corner_x and (not map.isBound or map:isBound(blocked_corner_x, blocked_corner_y)) then
		stop_x, stop_y = blocked_corner_x, blocked_corner_y
		if beam_xs then
			beam_xs[1], beam_ys[1] = blocked_corner_x, blocked_corner_y
		end
	else
		local is_corner_blocked = false
		local steps = 0
		while lx and ly and steps < 80 do
			steps = steps + 1
			local block, hit, hit_radius = false, true, true
			if is_corner_blocked then
				block, hit, hit_radius = true, true, false
				lx, ly = stop_radius_x, stop_radius_y
			else
				block, hit, hit_radius = safeAoEBlockPath(tt, player, map, ox, oy, lx, ly)
			end
			if hit then
				stop_x, stop_y = lx, ly
				if beam_xs then
					local n = #beam_xs + 1
					beam_xs[n], beam_ys[n] = lx, ly
				end
			end
			if hit_radius then
				stop_radius_x, stop_radius_y = lx, ly
			end
			if block then break end
			lx, ly, is_corner_blocked = l:step(force_max)
			if not lx or not ly then break end
			if force_max and tt.range ~= nil then
				local d_step = gridDistance(ox, oy, lx, ly)
				if d_step and d_step > tt.range then
					break
				end
			end
		end
	end

	if tt.min_range then
		local stop_d = gridDistance(ox, oy, stop_x, stop_y)
		if stop_d and stop_d < tt.min_range then
			return { tx = tx, ty = ty, enemy_hits = 0, vetoed = false, hits_anchor = false, valid = false }
		end
	end

	local seen_grid = {}
	local enemy_hits = 0
	local vetoed = false
	local hits_anchor = false
	local primary_hit = nil
	local primary_d = nil

	local function onGrid(px, py)
		if px < 0 or py < 0 or px >= map_w or py >= map_h then return end
		if grid_exclude and grid_exclude[px] and grid_exclude[px][py] ~= nil then return end
		local k = py * stride + px
		if seen_grid[k] then return end
		seen_grid[k] = true
		if self_can_hurt and player and px == player.x and py == player.y
			and not (act_exclude and player.uid and act_exclude[player.uid]) then
			vetoed = true
		end
		if friend_can_hurt and friendly_at[k] then
			vetoed = true
		end
		local he = hostile_at[k]
		if he then
			enemy_hits = enemy_hits + 1
			if anchor_e and he == anchor_e then
				hits_anchor = true
				primary_hit = he
				primary_d = -1
			elseif not (anchor_e and primary_hit == anchor_e) then
				local hd = gridDistance(ox, oy, he.x, he.y) or 9999
				if not primary_hit
					or hd < primary_d
					or (hd == primary_d and ((he.uid or 0) < (primary_hit.uid or 0)
						or ((he.uid or 0) == (primary_hit.uid or 0) and (he.x < primary_hit.x or (he.x == primary_hit.x and he.y < primary_hit.y))))) then
					primary_hit = he
					primary_d = hd
				end
			end
		end
	end

	local function onFovGrid(_, px, py)
		onGrid(px, py)
	end

	if shape == "beam" then
		for i = 1, #beam_xs do
			onGrid(beam_xs[i], beam_ys[i])
		end
		onGrid(stop_x, stop_y)
	elseif shape == "ball" then
		core.fov.calc_circle(stop_radius_x, stop_radius_y, map_w, map_h, tt.ball, ctx.rad_blocker, onFovGrid, nil)
		onGrid(stop_x, stop_y)
	elseif shape == "cone" then
		core.fov.calc_beam_any_angle(stop_radius_x, stop_radius_y, map_w, map_h, tt.cone, tt.cone_angle or 55, ox, oy, tx - ox, ty - oy, ctx.rad_blocker, onFovGrid, nil)
		onGrid(stop_x, stop_y)
	elseif shape == "widebeam" then
		if tt.line and beam_xs then
			for i = 1, #beam_xs do
				onGrid(beam_xs[i], beam_ys[i])
			end
		end
		core.fov.calc_wide_beam(stop_radius_x, stop_radius_y, map_w, map_h, ox, oy, tt.widebeam, ctx.rad_blocker, onFovGrid, nil)
		onGrid(stop_x, stop_y)
	end

	local dist = gridDistance(ox, oy, tx, ty) or 9999
	local in_range = (dist <= ctx.effective_range) and (not tt.min_range or dist >= tt.min_range)
	local in_sight = (not map.seens or map.seens(tx, ty)) and true or false
	local key = ty * stride + tx
	return {
		tx = tx,
		ty = ty,
		key = key,
		dist = dist,
		in_range = in_range,
		in_sight = in_sight,
		on_enemy = (hostile_at[key] ~= nil),
		enemy_hits = enemy_hits,
		vetoed = vetoed,
		hits_anchor = hits_anchor,
		primary_hit = primary_hit,
		valid = true,
	}
end

local function isBetterAoECandidate(cand, best)
	if not best then return true end
	if cand.enemy_hits ~= best.enemy_hits then return cand.enemy_hits > best.enemy_hits end
	local c_irs = cand.in_range and cand.in_sight
	local b_irs = best.in_range and best.in_sight
	if c_irs ~= b_irs then return c_irs end
	if cand.in_range ~= best.in_range then return cand.in_range end
	if cand.on_enemy ~= best.on_enemy then return cand.on_enemy end
	if cand.dist ~= best.dist then return cand.dist < best.dist end
	if cand.tx ~= best.tx then return cand.tx < best.tx end
	return cand.ty < best.ty
end

--- Compute safe geometric AoE max-hit aim point for ball/beam/cone/widebeam (mobile P4 only).
-- Returns nil when base_target should be kept unchanged.
function _M.optimizeMobileAoETarget(player, level, tt, t_type, opts)
	opts = opts or {}
	local map = level and level.map
	if not (player and level and map) then return nil end
	local shape, aoe_r = _M.classifyMobileAoEShape(t_type, tt)
	if not shape then return nil end

	local ox, oy, effective_range, min_range = resolveTargetOriginAndRange(player, t_type, tt)
	if not (ox and oy) then return nil end

	local raw_range = tt.range
	local effective_reach
	if shape == "ball" then
		effective_reach = effective_range + aoe_r
	elseif shape == "cone" then
		effective_reach = (raw_range == 0) and aoe_r or (effective_range + aoe_r)
	elseif shape == "widebeam" then
		effective_reach = effective_range + aoe_r
	else
		effective_reach = effective_range
	end

	local act_exclude = tt.act_exclude or (type(t_type) == "table" and t_type.act_exclude) or nil
	local grid_exclude = tt.grid_exclude or (type(t_type) == "table" and t_type.grid_exclude) or nil
	local friend_can_hurt = (tt.friendlyfire ~= false) and not (type(tt.friendlyfire) == "number" and tt.friendlyfire <= 0)
	local self_raw_can_hurt = (tt.selffire ~= false) and not (type(tt.selffire) == "number" and tt.selffire <= 0)
	local self_is_friendly = (player and player.reactionToward and player:reactionToward(player) >= 0) and true or false
	local self_can_hurt = self_raw_can_hurt and (friend_can_hurt or not self_is_friendly)

	local map_w = map.w or 100
	local map_h = map.h or 100
	local stride = math.max(1, map_w) + 2

	-- Collect visible hostiles within effective_reach (cap at 16 closest) and friendlies when friend_can_hurt
	local all_h = {}
	local friendlies = {}
	local friendly_at = {}
	local friend_reach = effective_reach + aoe_r + 2
	if level.entities then
		for _, e in pairs(level.entities) do
			if type(e) == "table" and e ~= player and e.__is_actor and not e.dead and e.x and e.y then
				if not (act_exclude and e.uid and act_exclude[e.uid]) and _M.isActorVisibleSafe(player, map, e) then
					local d = gridDistance(ox, oy, e.x, e.y) or 9999
					local react = (player.reactionToward and player:reactionToward(e)) or -100
					if react < 0 and d <= effective_reach then
						all_h[#all_h + 1] = { e = e, d = d, uid = e.uid or 0, x = e.x, y = e.y }
					elseif friend_can_hurt and react >= 0 and d <= friend_reach then
						friendlies[#friendlies + 1] = e
						friendly_at[e.y * stride + e.x] = true
					end
				end
			end
		end
	end
	if #all_h == 0 then return nil end

	table.sort(all_h, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if a.uid ~= b.uid then return a.uid < b.uid end
		if a.x ~= b.x then return a.x < b.x end
		return a.y < b.y
	end)

	local MAX_H = 16
	local hostiles = {}
	local hostile_at = {}
	local anchor_e = opts.anchor_e
	local anchor_included = false
	for i = 1, math.min(#all_h, MAX_H) do
		local he = all_h[i].e
		hostiles[#hostiles + 1] = he
		hostile_at[he.y * stride + he.x] = he
		if he == anchor_e then anchor_included = true end
	end
	if anchor_e and not anchor_included and anchor_e.x and anchor_e.y
		and not anchor_e.dead and not (act_exclude and anchor_e.uid and act_exclude[anchor_e.uid])
		and _M.isActorVisibleSafe(player, map, anchor_e)
		and (gridDistance(ox, oy, anchor_e.x, anchor_e.y) or 9999) <= effective_reach then
		if #hostiles >= MAX_H then
			local dropped = hostiles[MAX_H]
			hostile_at[dropped.y * stride + dropped.x] = nil
			hostiles[MAX_H] = anchor_e
		else
			hostiles[#hostiles + 1] = anchor_e
		end
		hostile_at[anchor_e.y * stride + anchor_e.x] = anchor_e
	end

	local base_target = opts.base_target or anchor_e or hostiles[1]
	if not (base_target and base_target.x and base_target.y) then return nil end

	local ctx = {
		tt = tt,
		shape = shape,
		aoe_r = aoe_r,
		player = player,
		map = map,
		ox = ox,
		oy = oy,
		effective_range = effective_range,
		min_range = min_range,
		stride = stride,
		hostile_at = hostile_at,
		friendly_at = friendly_at,
		anchor_e = anchor_e,
		self_can_hurt = self_can_hurt,
		friend_can_hurt = friend_can_hurt,
		act_exclude = act_exclude,
		grid_exclude = grid_exclude,
		block_corner = function(_, bx, by)
			local b, h, hr = safeAoEBlockPath(tt, player, map, ox, oy, bx, by)
			return b and h and not hr
		end,
		rad_blocker = function(_, px, py)
			return safeAoEBlockRadius(tt, player, map, px, py)
		end,
	}

	local base_res = simulateAoECandidate(ctx, base_target.x, base_target.y)
	-- O(1) fast exit when only 1 hostile in reach and direct aim is already safe
	if #hostiles == 1 and not base_res.vetoed then
		return nil
	end

	local best = nil
	local eval_seen = {}
	local sim_count = 0
	local function considerCandidate(cx, cy)
		if cx < 0 or cy < 0 or cx >= map_w or cy >= map_h then return end
		local k = cy * stride + cx
		if eval_seen[k] then return end
		eval_seen[k] = true
		sim_count = sim_count + 1
		local res = (cx == base_target.x and cy == base_target.y) and base_res or simulateAoECandidate(ctx, cx, cy)
		if not res.valid or res.vetoed or res.enemy_hits <= 0 then return end
		if anchor_e and not res.hits_anchor then return end
		if isBetterAoECandidate(res, best) then
			best = res
		end
	end

	-- Always evaluate base_target first
	considerCandidate(base_target.x, base_target.y)

	if shape == "ball" then
		local r = math.floor(aoe_r)
		local MAX_BALL_VERIFY = 12
		local cands_x, cands_y = {}, {}
		if r <= 6 then
			local votes = {}
			local vote_keys = {}
			local covers_anchor = {}
			local rough_veto = {}
			for i = 1, #hostiles do
				local he = hostiles[i]
				for dx = -r, r do
					local cx = he.x + dx
					if cx >= 0 and cx < map_w then
						for dy = -r, r do
							local cy = he.y + dy
							if cy >= 0 and cy < map_h then
								local de = gridDistance(he.x, he.y, cx, cy)
								local d0 = gridDistance(ox, oy, cx, cy)
								if de <= r and d0 <= effective_range and (min_range <= 0 or d0 >= min_range) then
									local ok_know = (not tt.requires_knowledge)
										or ((map.seens and map.seens(cx, cy)) or (map.remembers and map.remembers(cx, cy)))
									if ok_know then
										local k = cy * stride + cx
										if not votes[k] then
											votes[k] = 1
											vote_keys[#vote_keys + 1] = k
										else
											votes[k] = votes[k] + 1
										end
										if he == anchor_e then covers_anchor[k] = true end
									end
								end
							end
						end
					end
				end
			end

			if self_can_hurt and player.x and player.y and not (act_exclude and player.uid and act_exclude[player.uid]) then
				for dx = -r, r do
					local cx = player.x + dx
					if cx >= 0 and cx < map_w then
						for dy = -r, r do
							local cy = player.y + dy
							if cy >= 0 and cy < map_h then
								local k = cy * stride + cx
								if votes[k] and gridDistance(player.x, player.y, cx, cy) <= r then
									rough_veto[k] = true
								end
							end
						end
					end
				end
			end
			if friend_can_hurt then
				for i = 1, #friendlies do
					local fe = friendlies[i]
					for dx = -r, r do
						local cx = fe.x + dx
						if cx >= 0 and cx < map_w then
							for dy = -r, r do
								local cy = fe.y + dy
								if cy >= 0 and cy < map_h then
									local k = cy * stride + cx
									if votes[k] and gridDistance(fe.x, fe.y, cx, cy) <= r then
										rough_veto[k] = true
									end
								end
							end
						end
					end
				end
			end

			local clean_keys, risky_keys = {}, {}
			for i = 1, #vote_keys do
				local k = vote_keys[i]
				if not anchor_e or covers_anchor[k] then
					if rough_veto[k] then
						risky_keys[#risky_keys + 1] = k
					else
						clean_keys[#clean_keys + 1] = k
					end
				end
			end
			local function sortVoteKeys(a, b)
				local va, vb = votes[a], votes[b]
				if va ~= vb then return va > vb end
				local oa, ob = (hostile_at[a] ~= nil), (hostile_at[b] ~= nil)
				if oa ~= ob then return oa end
				local ay = math.floor(a / stride); local ax = a - ay * stride
				local by = math.floor(b / stride); local bx = b - by * stride
				local da = gridDistance(ox, oy, ax, ay) or 9999
				local db = gridDistance(ox, oy, bx, by) or 9999
				if da ~= db then return da < db end
				if ax ~= bx then return ax < bx end
				return ay < by
			end
			table.sort(clean_keys, sortVoteKeys)
			table.sort(risky_keys, sortVoteKeys)

			local max_risky = math.min(#risky_keys, 3)
			local max_clean = math.min(#clean_keys, MAX_BALL_VERIFY - max_risky)
			if max_clean + max_risky < MAX_BALL_VERIFY then
				max_risky = math.min(#risky_keys, MAX_BALL_VERIFY - max_clean)
			end
			for i = 1, max_clean do
				local k = clean_keys[i]
				local cy = math.floor(k / stride)
				local cx = k - cy * stride
				cands_x[#cands_x + 1] = cx
				cands_y[#cands_y + 1] = cy
			end
			for i = 1, max_risky do
				local k = risky_keys[i]
				local cy = math.floor(k / stride)
				local cx = k - cy * stride
				cands_x[#cands_x + 1] = cx
				cands_y[#cands_y + 1] = cy
			end
		else
			-- Large-ball fallback (r > 6): enemy coords + pairwise midpoints
			local pts = {}
			local pt_seen = {}
			local function addPt(cx, cy)
				if cx < 0 or cy < 0 or cx >= map_w or cy >= map_h then return end
				local d0 = gridDistance(ox, oy, cx, cy)
				if d0 > effective_range or (min_range > 0 and d0 < min_range) then return end
				if tt.requires_knowledge and not ((map.seens and map.seens(cx, cy)) or (map.remembers and map.remembers(cx, cy))) then return end
				local k = cy * stride + cx
				if pt_seen[k] then return end
				pt_seen[k] = true
				local est = 0
				for i = 1, #hostiles do
					if gridDistance(hostiles[i].x, hostiles[i].y, cx, cy) <= r then est = est + 1 end
				end
				pts[#pts + 1] = { x = cx, y = cy, est = est, d = d0 }
			end
			for i = 1, #hostiles do
				addPt(hostiles[i].x, hostiles[i].y)
				for j = i + 1, #hostiles do
					local mx = math.floor((hostiles[i].x + hostiles[j].x) * 0.5 + 0.5)
					local my = math.floor((hostiles[i].y + hostiles[j].y) * 0.5 + 0.5)
					addPt(mx, my)
				end
			end
			table.sort(pts, function(a, b)
				if a.est ~= b.est then return a.est > b.est end
				if a.d ~= b.d then return a.d < b.d end
				if a.x ~= b.x then return a.x < b.x end
				return a.y < b.y
			end)
			for i = 1, math.min(#pts, MAX_BALL_VERIFY) do
				cands_x[#cands_x + 1] = pts[i].x
				cands_y[#cands_y + 1] = pts[i].y
			end
		end

		for i = 1, #cands_x do
			considerCandidate(cands_x[i], cands_y[i])
		end
	else
		-- beam / cone / widebeam: Enemy angular-wedge perimeter sweep
		local wedges = {}
		local direct_x, direct_y = {}, {}
		local perim_seen = {}
		for i = 1, #hostiles do
			local he = hostiles[i]
			if he.x ~= ox or he.y ~= oy then
				local ang = math.atan2(he.y - oy, he.x - ox)
				local d = math.max(1, gridDistance(ox, oy, he.x, he.y) or 1)
				local hw
				if shape == "beam" then
					hw = math.atan2(1.5, d)
				elseif shape == "cone" then
					hw = math.rad((tt.cone_angle or 55) * 0.5) + 0.14
				else
					hw = math.atan2((tt.widebeam or 1) + 1.5, d) + 0.08
				end
				wedges[#wedges + 1] = { ang = ang, hw = hw }
				local k = he.y * stride + he.x
				if not perim_seen[k] then
					perim_seen[k] = true
					direct_x[#direct_x + 1] = he.x
					direct_y[#direct_y + 1] = he.y
				end
			end
		end

		local function angleInWedges(px, py)
			if px == ox and py == oy then return false end
			local a = math.atan2(py - oy, px - ox)
			for i = 1, #wedges do
				local w = wedges[i]
				local diff = math.abs(a - w.ang)
				if diff > math.pi then diff = 2 * math.pi - diff end
				if diff <= w.hw then return true end
			end
			return false
		end

		local perim_x, perim_y = {}, {}
		local function addPerimeterRing(rad)
			local x1 = math.max(0, ox - rad)
			local x2 = math.min(map_w - 1, ox + rad)
			local y1 = math.max(0, oy - rad)
			local y2 = math.min(map_h - 1, oy + rad)
			local function tryPt(px, py)
				local k = py * stride + px
				if perim_seen[k] then return end
				if tt.requires_knowledge and not ((map.seens and map.seens(px, py)) or (map.remembers and map.remembers(px, py))) then return end
				if angleInWedges(px, py) then
					perim_seen[k] = true
					perim_x[#perim_x + 1] = px
					perim_y[#perim_y + 1] = py
				end
			end
			for px = x1, x2 do
				tryPt(px, y1)
				if y2 ~= y1 then tryPt(px, y2) end
			end
			for py = y1 + 1, y2 - 1 do
				tryPt(x1, py)
				if x2 ~= x1 then tryPt(x2, py) end
			end
		end

		local r_in = math.min(20, math.max(1, math.floor(effective_range)))
		addPerimeterRing(r_in)
		if not tt.requires_knowledge and effective_range >= 2 then
			local r_out = math.min(20, math.max(math.floor(effective_range) + 4, 12))
			if r_out > r_in then
				addPerimeterRing(r_out)
			end
		end

		local max_cands = (shape == "beam") and 48 or ((shape == "widebeam") and 18 or 36)
		for i = 1, #direct_x do
			if sim_count >= max_cands then break end
			considerCandidate(direct_x[i], direct_y[i])
		end

		local perim_budget = math.max(0, max_cands - sim_count)
		local n_perim = #perim_x
		if n_perim <= perim_budget then
			for i = 1, n_perim do
				considerCandidate(perim_x[i], perim_y[i])
			end
		elseif perim_budget > 0 then
			-- Deterministic even stride across angular perimeter points
			for i = 0, perim_budget - 1 do
				local idx = math.floor(i * n_perim / perim_budget) + 1
				considerCandidate(perim_x[idx], perim_y[idx])
			end
		end
	end

	if not best then return nil end

	local accept = false
	if anchor_e then
		accept = (best.enemy_hits > base_res.enemy_hits and best.enemy_hits >= 2)
			or (base_res.vetoed and best.enemy_hits >= 1)
	else
		accept = (best.enemy_hits >= 2 and best.enemy_hits > base_res.enemy_hits)
			or (base_res.vetoed and best.enemy_hits >= 1)
	end
	if not accept then return nil end

	local tile_ent = nil
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	if (type(map) == "function" or (mt and mt.__call)) and Map and Map.ACTOR then
		local a = map(best.tx, best.ty, Map.ACTOR)
		if a and _M.isActorVisibleSafe(player, map, a) then
			tile_ent = a
		end
	end
	best.entity = tile_ent
	return best
end

function _M:selectMobileInitialTarget(game_obj, typ)
	local g = game_obj or game
	local player = g and g.player
	local level = g and g.level
	local map = level and level.map
	local target_obj = g and g.target
	if not (player and level and map and target_obj and target_obj.target) then
		return false
	end

	local t_type = (type(typ) == "table" and typ) or (type(target_obj.target_type) == "table" and target_obj.target_type) or {}
	local tt = (type(target_obj.target_type) == "table" and target_obj.target_type) or t_type
	local pre = self._pre_target_cam
	local was_panned = (pre and pre.was_panned == true) and true or false
	local sr = _M.computeTargetSafeTileRect(map, self.layout)
	local vcx, vcy = getClampedViewportCenter(map, sr, player.x, player.y)

	local function applyLockedEntity(ent, suppress_cam)
		self._cycle_anchor_entity = ent
		target_obj.target.entity = ent
		target_obj.target.x = ent.x
		target_obj.target.y = ent.y
		local prev_sup = self._mobile_suppress_target_cam_snap
		self._mobile_suppress_target_cam_snap = true
		if target_obj.on_set_target then
			target_obj:on_set_target("scan")
		end
		self._mobile_suppress_target_cam_snap = prev_sup
		if not suppress_cam and target_obj.target.x and target_obj.target.y then
			self:frameTargetCamera(map, player, target_obj.target.x, target_obj.target.y)
		end
	end

	-- Player:getTarget temporarily forces party orders to self when encased.
	if tt.mobile_allow_out_of_range and tt.range == 0 then
		applyLockedEntity(player)
		return true
	end

	-- P0: Explicit no_start_scan contract -- never scan, never snap panned camera back to player
	if t_type.no_start_scan == true then
		if target_obj.target.entity and target_obj.target.entity.x and target_obj.target.entity.y then
			target_obj.target.x = target_obj.target.entity.x
			target_obj.target.y = target_obj.target.entity.y
		elseif target_obj.target.x == nil or target_obj.target.y == nil then
			target_obj.target.entity = nil
			if was_panned then
				target_obj.target.x, target_obj.target.y = vcx, vcy
			else
				target_obj.target.x, target_obj.target.y = player.x, player.y
			end
		end
		return true
	end

	-- P1: Explicit default_target (covers range=1 melee default_target=self, Phase Door stage 1, self-buffs)
	if t_type.default_target ~= nil or g.target_no_start_scan == true then
		local dt = t_type.default_target or target_obj.target.entity
		if dt and dt.x and dt.y then
			target_obj.target.entity = dt
			target_obj.target.x = dt.x
			target_obj.target.y = dt.y
			self._cycle_anchor_entity = dt
			if dt == player then
				self:frameTargetCamera(map, player, player.x, player.y)
			elseif not was_panned then
				self:frameTargetCamera(map, player, dt.x, dt.y)
			end
		end
		return true
	end

	-- P2: Free-aim / Teleport / Wall -- skip hostile scan and honor panned viewport
	-- Offensive teleport-strike talents (e.g. Shadowstep, Blink Blade) set both is_teleport and requires_target.
	local is_free_aim = (t_type.talent and t_type.talent.is_teleport and not t_type.talent.requires_target)
		or tt.type == "wall" or t_type.type == "wall"
		or (t_type.nolock == true and not t_type.can_autoaccept)
	if is_free_aim then
		self._cycle_anchor_entity = nil
		target_obj.target.entity = nil
		if was_panned then
			target_obj.target.x, target_obj.target.y = vcx, vcy
		else
			target_obj.target.x, target_obj.target.y = player.x, player.y
			self:frameTargetCamera(map, player, player.x, player.y)
		end
		return true
	end

	local ox, oy, eff_range, min_range = resolveTargetOriginAndRange(player, t_type, tt)

	-- P3: Friendly / Custom filter / Non-actor scan
	local scan_kind = t_type.scan_on or tt.scan_on or (Map and Map.ACTOR)
	local custom_filter = t_type.custom_scan_filter or tt.custom_scan_filter
	local is_friend_scan = (t_type.first_target == "friend")
	local is_non_actor_scan = (Map and Map.ACTOR and scan_kind ~= Map.ACTOR)
	if is_friend_scan or custom_filter ~= nil or is_non_actor_scan then
		local filter = custom_filter
		if not filter and not t_type.no_first_target_filter and not is_non_actor_scan then
			if is_friend_scan then
				filter = function(a) return not player.reactionToward or player:reactionToward(a) >= 0 end
			else
				filter = function(a) return player.reactionToward and player:reactionToward(a) < 0 end
			end
		end
		local tier_a, tier_b = {}, {}
		if not is_non_actor_scan and level.entities then
			for _, e in pairs(level.entities) do
				if type(e) == "table" and e ~= player and e.__is_actor and not e.dead and e.x and e.y then
					if _M.isActorVisibleSafe(player, map, e) and (not filter or filter(e)) then
						local d = gridDistance(ox, oy, e.x, e.y) or 9999
						local d_player = gridDistance(player.x, player.y, e.x, e.y) or d
						local has_los = (player.hasLOS and player:hasLOS(e.x, e.y)) and 1 or 0
						local in_range = (d <= eff_range and d >= min_range)
						local reachable = in_range and isTargetPathReachable(player, map, tt, ox, oy, e.x, e.y)
						local rec = {
							e = e, d = d, d_player = d_player, has_los = has_los,
							uid = e.uid or 0, x = e.x, y = e.y,
							in_vp = _M.isTileInViewport(e.x, e.y, map),
						}
						if reachable then tier_a[#tier_a + 1] = rec else tier_b[#tier_b + 1] = rec end
					end
				end
			end
		elseif is_non_actor_scan then
			tier_a, tier_b = collectNonActorScanCandidates(player, map, tt, scan_kind, filter, ox, oy, eff_range, min_range)
		end
		local pool = (#tier_a > 0) and tier_a or ((#tier_b > 0) and tier_b or nil)
		if pool then
			table.sort(pool, function(a, b)
				if was_panned and a.in_vp ~= b.in_vp then return a.in_vp end
				if was_panned and a.in_vp and b.in_vp then
					local da = (a.x - vcx) * (a.x - vcx) + (a.y - vcy) * (a.y - vcy)
					local db = (b.x - vcx) * (b.x - vcx) + (b.y - vcy) * (b.y - vcy)
					if da ~= db then return da < db end
				end
				if a.has_los ~= b.has_los then return a.has_los > b.has_los end
				if a.d_player ~= b.d_player then return a.d_player < b.d_player end
				if a.uid ~= b.uid then return a.uid < b.uid end
				if a.x ~= b.x then return a.x < b.x end
				return a.y < b.y
			end)
			local best = pool[1]
			if is_non_actor_scan then
				self._cycle_anchor_entity = best.raw
				target_obj.target.entity = best.raw
				target_obj.target.x = best.x
				target_obj.target.y = best.y
				local prev_sup = self._mobile_suppress_target_cam_snap
				self._mobile_suppress_target_cam_snap = true
				if target_obj.on_set_target then
					target_obj:on_set_target("scan")
				end
				self._mobile_suppress_target_cam_snap = prev_sup
				if target_obj.target.x and target_obj.target.y then
					self:frameTargetCamera(map, player, target_obj.target.x, target_obj.target.y)
				end
			else
				applyLockedEntity(best.e, false)
			end
		elseif is_friend_scan then
			target_obj.target.entity = player
			target_obj.target.x = player.x
			target_obj.target.y = player.y
			self._cycle_anchor_entity = player
			self:frameTargetCamera(map, player, player.x, player.y)
		else
			self._cycle_anchor_entity = nil
			target_obj.target.entity = nil
			if was_panned then
				target_obj.target.x, target_obj.target.y = vcx, vcy
			else
				target_obj.target.x, target_obj.target.y = player.x, player.y
			end
		end
		return true
	end

	-- P4: Standard offensive combat skills
	-- Special case: self-centered aura/nova (range == 0 with ball)
	if (t_type.range == 0 or tt.range == 0)
		and ((tt.ball and tt.ball > 0) or tt.type == "ball")
		and not (tt.cone and tt.cone > 0) and not (tt.widebeam and tt.widebeam > 0) then
		target_obj.target.entity = player
		target_obj.target.x = player.x
		target_obj.target.y = player.y
		self._cycle_anchor_entity = player
		self:frameTargetCamera(map, player, player.x, player.y)
		return true
	end

	-- Global world FOV candidate collection (never restricted to viewport)
	local no_filter = (t_type.no_first_target_filter == true)
	local tier_a, tier_b = {}, {}
	local tier_a_set, tier_b_set = {}, {}
	if level.entities then
		for _, e in pairs(level.entities) do
			if type(e) == "table" and e ~= player and e.__is_actor and not e.dead and e.x and e.y then
				local ok_rel = no_filter or (player.reactionToward and player:reactionToward(e) < 0)
				if ok_rel and _M.isActorVisibleSafe(player, map, e) then
					local d = gridDistance(ox, oy, e.x, e.y) or 9999
					local d_player = gridDistance(player.x, player.y, e.x, e.y) or d
					local has_los = (player.hasLOS and player:hasLOS(e.x, e.y)) and 1 or 0
					local in_range = (d <= eff_range and d >= min_range)
					local reachable = in_range and isTargetPathReachable(player, map, tt, ox, oy, e.x, e.y)
					local rec = {
						e = e,
						d = d,
						d_player = d_player,
						has_los = has_los,
						uid = e.uid or 0,
						x = e.x,
						y = e.y,
						in_vp = _M.isTileInViewport(e.x, e.y, map),
					}
					if reachable then
						tier_a[#tier_a + 1] = rec
						tier_a_set[e] = rec
					else
						tier_b[#tier_b + 1] = rec
						tier_b_set[e] = rec
					end
				end
			end
		end
	end

	local pool, pool_set
	if #tier_a > 0 then
		pool, pool_set = tier_a, tier_a_set
	elseif #tier_b > 0 then
		pool, pool_set = tier_b, tier_b_set
	end

	if not pool then
		self._cycle_anchor_entity = nil
		target_obj.target.entity = nil
		if was_panned then
			target_obj.target.x, target_obj.target.y = vcx, vcy
		else
			target_obj.target.x, target_obj.target.y = player.x, player.y
		end
		return true
	end

	local prev_combat = self._last_combat_target
	if not (prev_combat and pool_set[prev_combat]) then
		local cur_te = target_obj.target and target_obj.target.entity
		if cur_te and pool_set[cur_te] then
			prev_combat = cur_te
		else
			prev_combat = nil
		end
	end

	local chosen = nil
	local aoe_anchor_e = nil
	-- Priority 1: Red-arrow _panned_hostile inside current panned viewport
	if was_panned and self._panned_hostile and pool_set[self._panned_hostile] and pool_set[self._panned_hostile].in_vp then
		chosen = self._panned_hostile
		aoe_anchor_e = chosen
	-- Priority 2: _last_combat_target (or valid prev hostile) when not panned or still inside viewport
	elseif prev_combat and pool_set[prev_combat] and (not was_panned or pool_set[prev_combat].in_vp) then
		chosen = prev_combat
		if self._last_combat_target == chosen then
			aoe_anchor_e = chosen
		end
	-- Priority 3: When panned, best in-viewport candidate closest to unobstructed viewport center
	elseif was_panned then
		local best_vp = nil
		local best_vp_d2 = nil
		for i = 1, #pool do
			local rec = pool[i]
			if rec.in_vp then
				local d2 = (rec.x - vcx) * (rec.x - vcx) + (rec.y - vcy) * (rec.y - vcy)
				local better = false
				if not best_vp then
					better = true
				elseif d2 ~= best_vp_d2 then
					better = d2 < best_vp_d2
				elseif rec.has_los ~= best_vp.has_los then
					better = rec.has_los > best_vp.has_los
				elseif rec.d_player ~= best_vp.d_player then
					better = rec.d_player < best_vp.d_player
				elseif rec.uid ~= best_vp.uid then
					better = rec.uid < best_vp.uid
				elseif rec.x ~= best_vp.x then
					better = rec.x < best_vp.x
				else
					better = rec.y < best_vp.y
				end
				if better then
					best_vp = rec
					best_vp_d2 = d2
				end
			end
		end
		if best_vp then chosen = best_vp.e end
	end

	-- Priority 4: _last_combat_target even outside panned viewport (Escort Portal Scenario B)
	if not chosen and prev_combat and pool_set[prev_combat] then
		chosen = prev_combat
		if self._last_combat_target == chosen then
			aoe_anchor_e = chosen
		end
	end

	-- Priority 5: Global nearest candidate in active pool
	if not chosen then
		local best_g = pool[1]
		for i = 2, #pool do
			local rec = pool[i]
			local better = false
			if rec.has_los ~= best_g.has_los then
				better = rec.has_los > best_g.has_los
			elseif rec.d_player ~= best_g.d_player then
				better = rec.d_player < best_g.d_player
			elseif rec.uid ~= best_g.uid then
				better = rec.uid < best_g.uid
			elseif rec.x ~= best_g.x then
				better = rec.x < best_g.x
			else
				better = rec.y < best_g.y
			end
			if better then best_g = rec end
		end
		chosen = best_g.e
	end

	-- Batch 75: Safe geometric AoE max-hit optimization (ball, beam, cone, widebeam)
	local aoe_res = _M.optimizeMobileAoETarget(player, level, tt, t_type, {
		base_target = chosen,
		anchor_e = aoe_anchor_e,
	})
	if aoe_res then
		self._aoe_primary_hit_entity = aoe_res.primary_hit
		self._aoe_selected_x = aoe_res.tx
		self._aoe_selected_y = aoe_res.ty
		self._cycle_anchor_entity = aoe_res.primary_hit
		target_obj.target.entity = aoe_res.entity
		target_obj.target.x = aoe_res.tx
		target_obj.target.y = aoe_res.ty
		local prev_sup = self._mobile_suppress_target_cam_snap
		self._mobile_suppress_target_cam_snap = true
		if target_obj.on_set_target then
			target_obj:on_set_target("scan")
		end
		self._mobile_suppress_target_cam_snap = prev_sup
		local frame_x, frame_y = aoe_res.tx, aoe_res.ty
		if aoe_res.primary_hit and aoe_res.primary_hit.x and aoe_res.primary_hit.y then
			if not (aoe_res.in_range and aoe_res.in_sight) then
				frame_x, frame_y = aoe_res.primary_hit.x, aoe_res.primary_hit.y
			end
		end
		self:frameTargetCamera(map, player, frame_x, frame_y)
		return true
	end

	applyLockedEntity(chosen, false)
	return true
end

-- Target:getType returns the original container for multiple origins.
-- Copy only display definitions, retaining actor and talent identities.
local function copyTargetDisplay(tt)
	local copy = table.clone(tt)
	if tt.multiple then
		for i, sub in ipairs(tt) do copy[i] = copyTargetDisplay(sub) end
	end
	return copy
end

-- Only the next request from this coroutine may use the confirmed
-- Disengage origin. A failed first stage must not retain the coroutine.
local retreat_origins = setmetatable({}, {__mode="k"})

function _M:onTargetModeBegin(session_id)
	self._af_aim = nil
	local co = game and game.target_co
	local origin = co and retreat_origins[co]
	if co then retreat_origins[co] = nil end
	self._retreat_from = origin and origin.session+1 == session_id and origin or nil
	self._projection, self._subprojections = nil, nil
	if self._frame_target_eval_buf then self._frame_target_eval_buf.plan = nil end
	local target = game and game.target
	if target and target.target_type and target.target_type.multiple then
		target.target_type = copyTargetDisplay(target.target_type)
	end
	self:_clearContextPills()
	self:clearTargetingLastTapTile()
	local player = game and game.player
	-- getCurrentTalent reports the outermost action. Check the stack before
	-- a nested useTalent can yield and the outer action can unwind.
	local request = self._af_request
	local cur_co = (util and util.talentCoroutine) and util.talentCoroutine() or coroutine.running()
	if request and player == request.context.player and co and co == cur_co then
		local stack = player._temp_data and player._temp_data.current_talent
		if stack and #stack == 1 and stack[1] == request.tid
			and player.getCurrentTalentModeLast and player:getCurrentTalentModeLast() == "active" then
			request.co = co
		end
	end
	-- ActorTalents clears __talent_running as soon as the action yields.
	-- Remember the active action only for this exact request and coroutine.
	self._targeting_talent = nil
	local tt = target and target.target_type
	local running = player and player.__talent_running
	if tt and not tt.talent and not tt.__name and type(running) == "table" and running.id
		and (not tt.source_actor or tt.source_actor == player)
		and co and co == util.talentCoroutine() and session_id == game._target_session_id
		and player.getCurrentTalent and player:getCurrentTalent() == running.id
		and player.getCurrentTalentModeLast and player:getCurrentTalentModeLast() == "active" then
		local name = player.getTalentDisplayName and player:getTalentDisplayName(running) or running.name
		if name then
			self._targeting_talent = {player=player, stage=tt, session=session_id, co=game.target_co,
				id=running.id, name=tostring(name), talent=running}
		end
	end
	local last = self._last_activated_hotkey_snap
	if last and player and last.player == player then
		self._targeting_hotkey_snap = {
			player = last.player,
			slot = last.slot,
			bind_type = last.bind_type,
			bind_id = last.bind_id,
			session = session_id or (game and game._target_session_id) or 0,
		}
		self._targeting_hotkey_slot = last.slot
	else
		self._targeting_hotkey_snap = nil
		self._targeting_hotkey_slot = nil
	end
	self._last_activated_hotkey_snap = nil
	self._last_activated_hotkey_slot = nil
end

function _M:onTargetModeEnd(reason)
	self._af_aim = nil
	local action = self._targeting_talent
	local spot = game and game.target and game.target.target
	self._retreat_from = nil
	if reason == "accept" and action and action.co and action.player == game.player and action.id == game.player.T_DISENGAGE
		and action.co == game.target_co and action.session == game._target_session_id
		and spot and spot.entity and spot.entity ~= game.player and spot.x == spot.entity.x and spot.y == spot.entity.y
		and _M.isActorVisibleSafe(game.player,game.level.map,spot.entity) then
		retreat_origins[action.co] = {x=spot.x, y=spot.y, session=action.session}
	end
	self._projection, self._subprojections = nil, nil
	if self._frame_target_eval_buf then self._frame_target_eval_buf.plan = nil end
	self._targeting_talent = nil
	local pre = self._pre_target_cam
	local anchor = self._cycle_anchor_entity
	local aoe_ent = self._aoe_primary_hit_entity
	local aoe_x, aoe_y = self._aoe_selected_x, self._aoe_selected_y
	self._pre_target_cam = nil
	self._cycle_anchor_entity = nil
	self._aoe_primary_hit_entity = nil
	self._aoe_selected_x = nil
	self._aoe_selected_y = nil
	self:clearTargetingSessionState()

	local player = game and game.player
	local level = game and game.level
	local map = level and level.map

	if reason == "cancel" then
		if pre and pre.was_panned and pre.level == level and pre.player == player and map and pre.mx and pre.my then
			map.mx = pre.mx
			map.my = pre.my
			map.changed = true
			if map.checkMapViewBounded then map:checkMapViewBounded() end
			if map._map and map._map.setScroll then map._map:setScroll(map.mx, map.my, 0) end
			if (not map.viewport) or _M.isMapPannedFromPlayer(player, map) then
				self:_setCamMode("free_pan")
			else
				self:_setCamMode("follow")
			end
		elseif map and map.viewport and player and player.x and player.y then
			local sr = _M.computeTargetSafeTileRect(map, self.layout)
			if not _M.isTileInSafeRect(player.x, player.y, map, sr, 0) then
				self:recenterMap()
			else
				self:_setCamMode("follow")
			end
		else
			self:_setCamMode("follow")
		end
		return
	end

	-- Confirmed ("accept") or generic end: remember hostile combat target
	local t_xy = game and game.target and game.target.target
	local matched_aoe = (aoe_ent ~= nil and t_xy and t_xy.x == aoe_x and t_xy.y == aoe_y) and aoe_ent or nil
	local cur_e = (t_xy and t_xy.entity) or matched_aoe or anchor
	if cur_e and cur_e ~= player and cur_e.__is_actor and not cur_e.dead
		and player and player.reactionToward and player:reactionToward(cur_e) < 0
		and _M.isActorVisibleSafe(player, map, cur_e) then
		if reason == "accept" and (matched_aoe or (t_xy and t_xy.entity == cur_e)) then
			self:_autoFightContext(player).confirmed = cur_e
		end
		self._last_combat_target = cur_e
	end

	if map and map.viewport and player and player.x and player.y then
		local sr = _M.computeTargetSafeTileRect(map, self.layout)
		local player_in_safe = _M.isTileInSafeRect(player.x, player.y, map, sr, 0)
		local was_panned = pre and pre.was_panned == true
		if player_in_safe then
			if _M.isMapPannedFromPlayer(player, map) then
				self:_setCamMode("free_pan")
			else
				self:_setCamMode("follow")
			end
		elseif was_panned then
			self:_setCamMode("free_pan")
		else
			self:recenterMap()
		end
	else
		self:_setCamMode("follow")
	end
end

local function sameTargetTap(prev, x, y)
	local tt = game.target and game.target.target_type
	return prev and prev.x == x and prev.y == y and prev.player == game.player
		and prev.session == (game._target_session_id or 0) and prev.stage == tt
		and prev.talent == (tt and tt.talent) and prev.msg == (tt and tt.msg)
end

function _M:onMobileTargetMapTap(tmx, tmy, prev_tx, prev_ty)
	if not self:isTargeting() then return false end
	self._cycle_anchor_entity = nil
	self._aoe_primary_hit_entity = nil
	self._aoe_selected_x = nil
	self._aoe_selected_y = nil
	local prev = self._targeting_last_tap_tile
	self:clearTargetingLastTapTile()
	if not tmx or not tmy or not self:canConfirmMobileTarget() then return true end
	local unchanged = (prev_tx == nil and prev_ty == nil) or (prev_tx == tmx and prev_ty == tmy)
	if unchanged and sameTargetTap(prev, tmx, tmy) then
		if util and util.haptic then util.haptic(1) end
		if game.targetmode_key and game.targetmode_key.triggerVirtual then
			game.targetmode_key:triggerVirtual("ACCEPT")
		end
	else
		local tt = game.target and game.target.target_type
		self._targeting_last_tap_tile = {
			x = tmx, y = tmy, session = game._target_session_id or 0, player = game.player,
			stage = tt, talent = tt and tt.talent, msg = tt and tt.msg,
		}
	end
	return true
end

function _M:isTargeting()
	return game and game.targetmode_key and game.key == game.targetmode_key and game.target ~= nil or false
end

function _M:canConfirmMobileTarget()
	if not self:isTargeting() then return false end
	local t = game.target.target
	local map = game.level and game.level.map
	return t and t.x and t.y and map and (not map.isBound or map:isBound(t.x, t.y)) or false
end

function _M:_autoFightAim()
	local aim = self._af_aim
	if not aim then return end
	local player, stage = game.player, aim.stage
	if not self:isTargeting() or game.target_mode ~= "exclusive" or game.target_co ~= aim.co or game.zone ~= aim.zone
		or game._target_session_id ~= aim.session or not stage or game.target.target_type ~= stage
		or player ~= aim.context.player or player.dead or (stage.source_actor and stage.source_actor ~= player)
		or (type(stage.talent) == "table" and stage.talent.id and stage.talent.id ~= aim.tid)
		or player.mobile_autofight_mode ~= "talent" or player.mobile_autofight_talent ~= aim.tid
		or player:getCurrentTalent() ~= aim.tid or player:getTalentFromId(aim.tid) ~= aim.talent
		or not player:knowTalent(aim.tid) or self:_autoFightContext(player) ~= aim.context then
		self._af_aim = nil
		return
	end
	if game._tick_time_sliced or (game.zone and game.zone.wilderness) or (game.dialogs and #game.dialogs > 0) then return end
	return aim
end

function _M:_castMobileTarget()
	if not self:canConfirmMobileTarget() then return end
	self:clearTargetingSessionState()
	if util and util.haptic then util.haptic(1) end
	if game and game.targetmode_key and game.targetmode_key.triggerVirtual then
		game.targetmode_key:triggerVirtual("ACCEPT")
	end
end

function _M:cycleTarget(delta)
	if not self:isTargeting() then return false end
	self:clearTargetingLastTapTile()
	self._aoe_primary_hit_entity = nil
	self._aoe_selected_x = nil
	self._aoe_selected_y = nil
	local player = game and game.player
	local level = game and game.level
	local map = level and level.map
	if not (player and level and map) then return false end
	local tt = (game.target and game.target.target_type) or {}
	if tt.mobile_allow_out_of_range and tt.range == 0 then return false end
	local want_friend = (tt.first_target == "friend")
	local custom_filter = tt.custom_scan_filter
	local no_filter = (tt.no_first_target_filter == true)
	local scan_kind = tt.scan_on or (Map and Map.ACTOR)
	local is_non_actor_scan = (Map and Map.ACTOR and scan_kind ~= Map.ACTOR)
	local ox, oy, eff_range, min_range = resolveTargetOriginAndRange(player, tt, tt)
	local list = {}
	if is_non_actor_scan then
		local tier_a, tier_b = collectNonActorScanCandidates(player, map, tt, scan_kind, custom_filter, ox, oy, eff_range, min_range)
		for i = 1, #tier_a do
			local rec = tier_a[i]
			list[#list + 1] = { e = rec.raw, tier = 1, d = rec.d_player, uid = rec.uid, x = rec.x, y = rec.y }
		end
		for i = 1, #tier_b do
			local rec = tier_b[i]
			list[#list + 1] = { e = rec.raw, tier = 2, d = rec.d_player, uid = rec.uid, x = rec.x, y = rec.y }
		end
	elseif level.entities then
		for _, e in pairs(level.entities) do
			if type(e) == "table" and e.__is_actor and not e.dead and e.x and e.y then
				local ok_rel
				if custom_filter then
					ok_rel = (e ~= player or want_friend) and (custom_filter(e) and true or false)
				elseif no_filter then
					ok_rel = (e ~= player)
				elseif want_friend then
					ok_rel = (not player.reactionToward) or player:reactionToward(e) >= 0
				else
					ok_rel = e ~= player and player.reactionToward and player:reactionToward(e) < 0
				end
				if ok_rel and _M.isActorVisibleSafe(player, map, e) then
					local d_origin = gridDistance(ox, oy, e.x, e.y) or 9999
					local d_player = gridDistance(player.x, player.y, e.x, e.y) or 0
					local in_range = (d_origin <= eff_range and d_origin >= min_range)
					local reachable = in_range and isTargetPathReachable(player, map, tt, ox, oy, e.x, e.y)
					list[#list + 1] = {
						e = e,
						tier = reachable and 1 or 2,
						d = d_player,
						uid = e.uid or 0,
						x = e.x,
						y = e.y,
					}
				end
			end
		end
	end
	if #list == 0 then
		return false
	end
	-- Deterministic order: Tier A (in-range/reachable) before Tier B, never re-sorted by moving viewport
	table.sort(list, function(a, b)
		if a.tier ~= b.tier then return a.tier < b.tier end
		if a.d ~= b.d then return a.d < b.d end
		if a.uid ~= b.uid then return a.uid < b.uid end
		if a.x ~= b.x then return a.x < b.x end
		return a.y < b.y
	end)
	local anchor_e = self._cycle_anchor_entity
	local cur_e = anchor_e or (game.target.target and game.target.target.entity)
	local cur_x = game.target.target and game.target.target.x
	local cur_y = game.target.target and game.target.target.y
	local cur_idx = 0
	for i = 1, #list do
		if (cur_e and list[i].e == cur_e) or (not anchor_e and cur_x and cur_y and list[i].x == cur_x and list[i].y == cur_y) then
			cur_idx = i
			break
		end
	end
	local step = (delta and delta < 0) and -1 or 1
	local next_idx
	if cur_idx == 0 then
		next_idx = (step < 0) and #list or 1
	else
		next_idx = ((cur_idx - 1 + step) % #list) + 1
	end
	local chosen_item = list[next_idx]
	local chosen = chosen_item.e
	-- Keep _last_combat_target transactional: commit only on confirmed ACCEPT in onTargetModeEnd
	self._cycle_anchor_entity = chosen
	game.target.target.entity = chosen
	game.target.target.x = chosen_item.x
	game.target.target.y = chosen_item.y
	if game.target.on_set_target then
		game.target:on_set_target("scan")
	else
		self:frameTargetCamera(map, player, chosen_item.x, chosen_item.y)
	end
	if game.tooltipHide then game:tooltipHide() end
	map.changed = true
	return true
end

function _M:panCameraToHostile(ind)
	local e = ind and ind.entity
	local player = game and game.player
	local level = game and game.level
	local map = level and level.map
	if not (e and map and e.x and e.y) then return false end
	if e.dead then return false end
	if player and not _M.isActorVisibleSafe(player, map, e) then return false end
	if map.centerViewAround then
		map:centerViewAround(e.x, e.y)
	elseif map.moveViewSurround then
		map:moveViewSurround(e.x, e.y, 1000, 1000)
	else
		return false
	end
	if map._map and map._map.setScroll and map.mx and map.my then
		map._map:setScroll(map.mx, map.my, 0)
	end
	self:_syncPanContext(player, level)
	self:updateLowHpGuard(player)
	self:_setCamMode("free_pan")
	self._panned_hostile = e
	self._blind_approach_steps = 0
	map.changed = true
	return true
end

function _M:recenterMap()
	self:_setCamMode("follow")
	self._pan_rx, self._pan_ry = 0, 0
	local player = game and game.player
	local map = game and game.level and game.level.map
	if player and player.resetMouseScrollMap then
		player:resetMouseScrollMap()
	end
	if player and player.x and player.y and map then
		if map.centerViewAround then
			map:centerViewAround(player.x, player.y)
		elseif map.moveViewSurround then
			map:moveViewSurround(player.x, player.y, 8, 8)
		end
		if map._map and map._map.setScroll and map.mx and map.my then
			map._map:setScroll(map.mx, map.my, 0)
		end
	end
end

function _M:resetPinch()
	self._pinch_accum = 0
	self._pinch_token = nil
end

function _M:setMapZoom(target_zoom, anchor_x, anchor_y, opts)
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	if not isFiniteNumber(target_zoom) then return false end
	self:clearMapTapPreview()
	self:clearTargetingLastTapTile()
	local map = (opts and opts.map) or (game and game.level and game.level.map)
	local steps = _M.getZoomSteps(map and map.tile_w, map and map.tile_h)
	local z = _M.snapZoomStep(target_zoom, steps)
	self.mobile_zoom = z
	if not (opts and opts.no_save) and type(config) == "table" and type(config.settings) == "table" then
		config.settings.mobile_map_zoom = z
		if type(game) == "table" and type(game.saveSettings) == "function" then
			game:saveSettings("mobile_map_zoom", ("mobile_map_zoom = %s\n"):format(tostring(z)))
		end
	end
	if not map or not map.setZoomAbsolute then
		return true, z
	end
	local player = game and game.player
	local was_panned = self._map_panned == true
	local ax, ay = anchor_x, anchor_y
	if not isFiniteNumber(ax) or not isFiniteNumber(ay) then ax, ay = nil, nil end
	local explicit_anchor = (ax ~= nil and ay ~= nil)
	if not explicit_anchor then
		local tile_to_screen = map.getDisplayedTileToScreen or map.getTileToScreen
		if not was_panned and player and player.x and player.y and tile_to_screen then
			local px, py = tile_to_screen(map, player.x, player.y, true)
			if px and py then ax, ay = px, py end
		end
		if (not ax or not ay) and map.viewport then
			ax = (map.display_x or 0) + (map.viewport.width or 0) * 0.5
			ay = (map.display_y or 0) + (map.viewport.height or 0) * 0.5
		end
	end
	map:setZoomAbsolute(z, ax, ay)
	map._mobile_zoom_applied = z
	if not explicit_anchor and not was_panned and player and player.x and player.y and map.centerViewAround then
		map:centerViewAround(player.x, player.y)
		if map._map and map._map.setScroll then
			map._map:setScroll(map.mx, map.my, 0)
		end
	end
	self:_setCamMode(_M.isMapPannedFromPlayer(player, map) and "free_pan" or "follow")
	return true, z
end

function _M:stepMapZoom(delta, anchor_x, anchor_y)
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	local map = game and game.level and game.level.map
	local steps = _M.getZoomSteps(map and map.tile_w, map and map.tile_h)
	local cur_z = (map and type(map.zoom) == "number" and map.zoom > 0) and map.zoom or (self.mobile_zoom or 1.0)
	local _, cur_i = _M.snapZoomStep(cur_z, steps)
	local step = (delta and delta < 0) and -1 or 1
	local next_i = util.bound(cur_i + step, 1, #steps)
	local next_z = steps[next_i]
	if math.abs(next_z - cur_z) < 1e-6 and math.abs((self.mobile_zoom or 1.0) - next_z) < 1e-6 then
		return false
	end
	return self:setMapZoom(next_z, anchor_x, anchor_y)
end

function _M:syncMapZoom(map)
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	local m = map or (game and game.level and game.level.map)
	if not m or not m.setZoomAbsolute then return false end
	if rawget(m, "viewport") and Map.viewport and m ~= Map then
		m.viewport.width = Map.viewport.width
		m.viewport.height = Map.viewport.height
	end
	local steps = _M.getZoomSteps(m.tile_w, m.tile_h)
	local target = _M.snapZoomStep(self.mobile_zoom or 1.0, steps)
	local cur = (type(m.zoom) == "number" and m.zoom > 0) and m.zoom or 1.0
	local ztw = math.max(1, math.floor((m.tile_w or 64) * target + 0.5))
	local zth = math.max(1, math.floor((m.tile_h or 64) * target + 0.5))
	local want_mw = m.viewport and math.max(1, math.floor((m.viewport.width or 0) / ztw)) or nil
	local want_mh = m.viewport and math.max(1, math.floor((m.viewport.height or 0) / zth)) or nil
	local need = math.abs(cur - target) > 1e-4
		or (want_mw and m.viewport and (m.viewport.mwidth ~= want_mw or m.viewport.mheight ~= want_mh))
		or (m._mobile_zoom_applied ~= nil and m._mobile_zoom_applied ~= target)
	if not need then
		m._mobile_zoom_applied = target
		return false
	end
	return self:setMapZoom(target, nil, nil, { map = m, no_save = true })
end

function _M:setupMinimap(level)
	if Minimalist.setupMinimap then
		Minimalist.setupMinimap(self, level)
	end
	self._last_pan_level = level
	self._last_pan_player = game and game.player
	self:_resetCameraTrackingState(true)
	if self._last_pan_player and type(self._last_pan_player.life) == "number" then
		self._last_observed_life = self._last_pan_player.life
	end
	self._smart_alert = nil
	self._town_stores_cache = nil
	self._worldmap_goto_probe_cache = nil
	self._visible_hostile_cache = nil
	self._autofight_hostile_cache = nil
	self:resetPinch()
	self:syncMapZoom(level and level.map)
end

local HAZARDOUS_FLOOR_SUBTYPES = {
	lava = true,
	molten_lava = true,
	acid = true,
	poison = true,
}

local function isHazardousFloorAt(map, x, y, player)
	if not map then return false end
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	if not (mt and mt.__call) then return false end
	local terrain_layer = Map and Map.TERRAIN
	if not terrain_layer then return false end
	local grid = map(x, y, terrain_layer)
	if type(grid) ~= "table" then return false end
	if grid.change_level or grid.is_store or grid.store then return false end
	if grid.faction and player and type(player.reactionToward) == "function" then
		local ok_r, react = pcall(player.reactionToward, player, grid)
		if ok_r and type(react) == "number" and react >= 0 then
			return false
		end
	end
	if grid.is_hazard == true then
		return true
	end
	if type(grid.on_stand) == "function" then
		if (grid.type == "floor" and grid.subtype and HAZARDOUS_FLOOR_SUBTYPES[grid.subtype])
			or (type(grid.mindam) == "number" and grid.mindam > 0)
			or (type(grid.maxdam) == "number" and grid.maxdam > 0)
			or grid.DamageType ~= nil
			or grid.damage_type ~= nil
			or grid.dam_type ~= nil then
			return true
		end
	end
	return false
end
_M.isHazardousFloorAt = isHazardousFloorAt

--- Decide camera policy on player movement during FREE_PAN with 5 hard safety fuses.
-- Pure function for unit testing and Player:move delegation.
function _M.decideMoveCameraPolicy(params)
	params = params or {}
	local cam_mode = params.cam_mode or "follow"
	local moved = params.moved == true
	local force = params.force == true
	local running = params.running == true
	local ox, oy = params.ox, params.oy
	local nx, ny = params.nx, params.ny
	local map = params.map
	local player = params.player
	local level = params.level
	local sr = params.safe_rect or _M.computeTargetSafeTileRect(map, params.layout)
	local blind_steps = params.blind_steps or 0

	if force or running or cam_mode ~= "free_pan" or not (map and nx and ny) then
		return { action = "follow", next_blind_steps = 0, reason = "normal_follow" }
	end

	local in_safe = _M.isTileInSafeRect(nx, ny, map, sr, 0)
	if not moved then
		if not in_safe then
			return { action = "recenter", next_blind_steps = 0, reason = "blocked_offscreen" }
		end
		return { action = "hold", next_blind_steps = 0, reason = "blocked_onscreen" }
	end

	if in_safe then
		if not _M.isMapPannedFromPlayer(player, map) then
			return { action = "follow", next_blind_steps = 0, reason = "returned_center" }
		end
		return { action = "gentle_follow", next_blind_steps = 0, reason = "onscreen_pan_follow" }
	end

	-- Player moved while offscreen in FREE_PAN: check all 5 hard safety fuses
	-- Fuse 1: Tactical range & strict approach direction toward current safe viewport
	local sx1 = (map.mx or 0) + sr.left_pad
	local sx2 = sx1 + sr.vis_w - 1
	local sy1 = (map.my or 0) + sr.top_pad
	local sy2 = sy1 + sr.vis_h - 1
	local function distToSafeRect(x, y)
		local cx = util.bound(x, sx1, sx2)
		local cy = util.bound(y, sy1, sy2)
		local dx = x - cx
		local dy = y - cy
		return dx * dx + dy * dy, math.max(math.abs(dx), math.abs(dy))
	end
	local old_d2 = (ox and oy) and distToSafeRect(ox, oy) or math.huge
	local new_d2, new_cheb = distToSafeRect(nx, ny)
	local tactical_span = math.max((player and player.sight) or 10, math.max(sr.mw or 15, sr.mh or 11)) + 2
	if new_cheb > tactical_span then
		return { action = "recenter", next_blind_steps = 0, reason = "fuse1_beyond_tactical_span" }
	end
	if not (new_d2 < old_d2) then
		return { action = "recenter", next_blind_steps = 0, reason = "fuse1_not_approaching" }
	end

	-- Fuse 2: Blind-step cap (max 3 consecutive moves while still offscreen)
	local next_steps = blind_steps + 1
	if next_steps > 3 then
		return { action = "recenter", next_blind_steps = 0, reason = "fuse2_blind_step_cap" }
	end

	-- Fuse 3: Offscreen close-range visible threat (Chebyshev <= 4 and outside viewport)
	if level and level.entities and player and player.reactionToward then
		for _, e in pairs(level.entities) do
			if type(e) == "table" and e ~= player and e.__is_actor and not e.dead and e.x and e.y then
				if player:reactionToward(e) < 0 and _M.isActorVisibleSafe(player, map, e) then
					local cheb = math.max(math.abs(e.x - nx), math.abs(e.y - ny))
					if cheb <= 4 and not _M.isTileInViewport(e.x, e.y, map) then
						return { action = "recenter", next_blind_steps = 0, reason = "fuse3_offscreen_threat" }
					end
				end
			end
		end
	end

	-- Fuse 4: Known trap or hazardous floor on destination or next tile in step direction
	if (_M.isKnownTrapAt and _M.isKnownTrapAt(map, nx, ny, player))
		or (_M.isHazardousFloorAt and _M.isHazardousFloorAt(map, nx, ny, player)) then
		return { action = "recenter", next_blind_steps = 0, reason = "fuse4_trap_or_hazard" }
	end
	if ox and oy then
		local step_dx = (nx > ox) and 1 or ((nx < ox) and -1 or 0)
		local step_dy = (ny > oy) and 1 or ((ny < oy) and -1 or 0)
		if step_dx ~= 0 or step_dy ~= 0 then
			local next_x, next_y = nx + step_dx, ny + step_dy
			if (_M.isKnownTrapAt and _M.isKnownTrapAt(map, next_x, next_y, player))
				or (_M.isHazardousFloorAt and _M.isHazardousFloorAt(map, next_x, next_y, player)) then
				return { action = "recenter", next_blind_steps = 0, reason = "fuse4_next_trap_or_hazard" }
			end
		end
	end

	-- Fuse 5: Taking damage offscreen
	if params.prev_life ~= nil and player and type(player.life) == "number" and player.life < params.prev_life then
		return { action = "recenter", next_blind_steps = 0, reason = "fuse5_damage_offscreen" }
	end

	return { action = "hold", next_blind_steps = next_steps, reason = "approach_hold" }
end

function _M:onMobilePlayerMoved(player, ox, oy, moved, force)
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	if self.supports_mobile_target_confirmation ~= true then return false end
	if not (player and game and player == game.player) then return false end
	local level = game.level
	local map = level and level.map
	if not map then return false end
	self:_syncPanContext(player, level)
	self:updateLowHpGuard(player)

	if self._cam_mode == "targeting" then
		return false
	end

	local sr = _M.computeTargetSafeTileRect(map, self.layout)
	local effective_mode = self:_isFreePanActive() and "free_pan" or (self._cam_mode or "follow")
	local res = _M.decideMoveCameraPolicy({
		cam_mode = effective_mode,
		moved = moved == true,
		force = force == true,
		running = (player.running ~= nil and player.running ~= false),
		ox = ox,
		oy = oy,
		nx = player.x,
		ny = player.y,
		map = map,
		player = player,
		level = level,
		safe_rect = sr,
		blind_steps = self._blind_approach_steps or 0,
		prev_life = self._last_observed_life,
	})
	self._blind_approach_steps = res.next_blind_steps
	if type(player.life) == "number" then
		self._last_observed_life = player.life
	end

	local handled = false
	if res.action == "follow" then
		self:_setCamMode("follow")
		handled = false
	elseif res.action == "recenter" then
		self:recenterMap()
		handled = true
	elseif res.action == "hold" then
		if effective_mode == "free_pan" then
			self:_setCamMode("free_pan")
		end
		handled = true
	elseif res.action == "gentle_follow" then
		if not _M.isTileInSafeRect(player.x, player.y, map, sr, 1) and map.moveViewSurround then
			map:moveViewSurround(player.x, player.y, 2, 2)
		end
		if _M.isMapPannedFromPlayer(player, map) then
			self:_setCamMode("free_pan")
		else
			self:_setCamMode("follow")
		end
		handled = true
	end

	return handled
end

--- One-time migration from legacy default "confirm" / nil to new "smart" default.
function _M.migrateMapTapModeOnce()
	if not (type(config) == "table" and type(config.settings) == "table") then return false end
	local s = config.settings
	if s.mobile_map_tap_mode_migrated_v2 == true then return false end
	if s.mobile_map_tap_mode == nil or s.mobile_map_tap_mode == "confirm" then
		s.mobile_map_tap_mode = "smart"
	end
	s.mobile_map_tap_mode_migrated_v2 = true
	local saved, data = persistMobileSettings()
	if not saved then
		_M._pending_map_tap_migration_data = data
	else
		_M._pending_map_tap_migration_data = nil
	end
	return true
end

function _M.getMapTapMode()
	local mode = (type(config) == "table" and type(config.settings) == "table" and config.settings.mobile_map_tap_mode) or "smart"
	if mode ~= "smart" and mode ~= "confirm" and mode ~= "direct" and mode ~= "disabled" then
		return "smart"
	end
	return mode
end

--- Compute smart map-tap alert state (cached per turn) with life+shield damage detection & 20-tick (2-turn) cooldown.
-- Returns alert_active (bool), state_table.
-- Pass allow_slice_cache = true ONLY from passive HUD rendering; real input paths
-- must leave it false/nil so enemy/projectile visibility is never stale.
function _M:getSmartMapAlertState(player, level, allow_slice_cache)
	player = player or (game and game.player)
	level = level or (game and game.level)
	if not (player and level) then
		return false, nil
	end
	local st = self._smart_alert
	if not st then
		st = {
			player = nil, level = nil, turn = nil,
			last_life = nil, turn_peak_life = nil,
			last_shield = nil, turn_peak_shield = nil,
			last_alert_turn = nil,
			hostile_now = false, damaged_now = false,
			in_cooldown = false, cooldown_left = 0,
			alert_active = false, notified_this_session = false,
		}
		self._smart_alert = st
	end
	local cur_life = tonumber(player.life)
	local max_life = tonumber(player.max_life)
	local life_metrics
	if self._in_display and self._frame_life_metrics and self._frame_life_metrics_player == player then
		life_metrics = self._frame_life_metrics
	else
		life_metrics = _M.computePlayerLifeBarMetrics(player)
		if self._in_display then
			self._frame_life_metrics = life_metrics
			self._frame_life_metrics_player = player
		end
	end
	local cur_shield = (life_metrics and life_metrics.shield) or 0
	local turn = (game and type(game.turn) == "number") and game.turn or 0

	local map = level.map
	if st.player ~= player or st.level ~= level or st.map ~= map or (st.turn ~= nil and turn < st.turn) then
		st.player = player
		st.level = level
		st.map = map
		st.turn = nil
		st.last_life = cur_life
		st.turn_peak_life = cur_life
		st.last_shield = cur_shield
		st.turn_peak_shield = cur_shield
		st.last_alert_turn = nil
		st.hostile_now = false
		st.damaged_now = false
		st.in_cooldown = false
		st.cooldown_left = 0
		st.alert_active = false
	end

	local sliced = (allow_slice_cache == true) and (game and game._tick_time_sliced == true) and (st.turn ~= nil)
	if st.turn ~= turn and not sliced then
		local prev_ref = st.turn_peak_life or st.last_life
		local took_life_damage = (prev_ref ~= nil and cur_life ~= nil and cur_life < prev_ref
			and (not max_life or cur_life < max_life))
		local prev_shield_ref = st.turn_peak_shield or st.last_shield
		local took_shield_damage = (prev_shield_ref ~= nil and cur_shield < prev_shield_ref)
		local took_damage = took_life_damage or took_shield_damage
		st.last_life = cur_life
		st.turn_peak_life = cur_life
		st.last_shield = cur_shield
		st.turn_peak_shield = cur_shield

		local hostile_now = false
		if type(player.spotHostiles) == "function" then
			local ok_sh, spotted = pcall(player.spotHostiles, player)
			if ok_sh and type(spotted) == "table" and #spotted > 0 then
				hostile_now = true
			end
		elseif level.map and level.entities then
			hostile_now = (_M.findNearestVisibleHostile(player, level) ~= nil)
		end

		st.hostile_now = hostile_now
		st.damaged_now = took_damage
		if hostile_now or took_damage then
			st.last_alert_turn = turn
			st.alert_active = true
			st.in_cooldown = false
			st.cooldown_left = 0
			if not self._smart_alert_notified and _M.getMapTapMode() == "smart" then
				self._smart_alert_notified = true
				st.notified_this_session = true
				if game and type(game.log) == "function" then
					game.log(mobileLabel(
						"#GOLD#Hostile spotted: map tap switched to tap-to-confirm (long-press to inspect).#LAST#",
						"#GOLD#发现敌人：地图点击已切换为二次确认（长按查看详情）。#LAST#"
					))
				end
			end
		elseif st.last_alert_turn ~= nil then
			local elapsed = math.max(0, turn - st.last_alert_turn)
			if elapsed <= 20 then
				st.alert_active = true
				st.in_cooldown = true
				st.cooldown_left = (elapsed <= 10) and 2 or 1
			else
				st.alert_active = false
				st.in_cooldown = false
				st.cooldown_left = 0
			end
		else
			st.alert_active = false
			st.in_cooldown = false
			st.cooldown_left = 0
		end
		st.turn = turn
	else
		-- Same-turn peak tracking: catches heal-then-damage or shield-then-damage within the same turn
		local same_turn_damaged = false
		if cur_life ~= nil then
			if st.turn_peak_life == nil or cur_life > st.turn_peak_life then
				st.turn_peak_life = cur_life
			elseif cur_life < st.turn_peak_life and (not max_life or cur_life < max_life) then
				st.turn_peak_life = cur_life
				same_turn_damaged = true
			end
			st.last_life = cur_life
		end
		if st.turn_peak_shield == nil or cur_shield > st.turn_peak_shield then
			st.turn_peak_shield = cur_shield
		elseif cur_shield < st.turn_peak_shield then
			st.turn_peak_shield = cur_shield
			same_turn_damaged = true
		end
		st.last_shield = cur_shield
		if same_turn_damaged then
			st.damaged_now = true
			st.last_alert_turn = turn
			st.alert_active = true
			st.in_cooldown = false
			st.cooldown_left = 0
		end
	end

	return st.alert_active, st
end

function _M:openTownStoresDialog()
	local player = game and game.player
	local level = game and game.level
	local orig_zone = game and game.zone
	local orig_map = level and level.map
	local stores = _M.collectPeacefulTownStores(player, level, { force_rescan = true, uiset = self })
	if #stores == 0 then return nil end
	if not (game and type(game.registerDialog) == "function") then return nil end

	local Dialog = require "engine.ui.Dialog"
	local ok_vl, VariableList = pcall(require, "engine.ui.VariableList")
	local ok_btn, Button = pcall(require, "engine.ui.Button")
	local title = mobileLabel("Town Stores", "城镇商店")

	local function activateStore(entry)
		local ent = entry and (entry.entity or entry.trap)
		if not (ent and type(ent.block_move) == "function") then return end
		if not (game and game.player == player and not player.dead) then return end
		if game.zone ~= orig_zone or game.level ~= level or not (level and level.map == orig_map) then return end
		if not isTownZone(orig_zone) or hasHostileOnLevel(player, level) then
			if game.log then
				game.log(mobileLabel("#LIGHT_RED#Cannot enter store while enemies are present.#LAST#", "#LIGHT_RED#附近有敌对目标，无法快捷进入商店。#LAST#"))
			end
			return
		end
		local mt = (type(orig_map) == "table" or type(orig_map) == "userdata") and getmetatable(orig_map) or nil
		local layer = (entry and entry.layer) or (Map and Map.TRAP)
		if mt and mt.__call and layer then
			if orig_map(entry.x, entry.y, layer) ~= ent or not isValidTownStoreEntity(ent, layer, player) then
				if game.log then
					game.log(mobileLabel("#LIGHT_RED#This store entrance is no longer available.#LAST#", "#LIGHT_RED#该商店入口已不可用。#LAST#"))
				end
				return
			end
		elseif not isValidTownStoreEntity(ent, layer, player) then
			return
		end
		ent:block_move(entry.x, entry.y, player, true)
	end

	local items = {}
	for i = 1, #stores do
		local st = stores[i]
		local label = st.count and ("%s (%d)"):format(st.name, st.count) or st.name
		items[#items + 1] = { name = label, entry = st }
	end

	if not (ok_vl and VariableList and ok_btn and Button and type(Dialog.init) == "function" and type(Dialog.setupUI) == "function") then
		if type(Dialog.listPopup) == "function" then
			return Dialog:listPopup(title, mobileLabel("Select a store to visit:", "选择要进入的商店："), items, 340, 320, function(item)
				if item and item.entry then activateStore(item.entry) end
			end, true)
		end
		return nil
	end

	return openHudDestinations(Dialog, Button, VariableList, title, "_mobile_town_stores_dialog", "c_stores", items,
		function(item) activateStore(item.entry) end)
end

function _M:openWorldmapGotoDialog()
	local player = game and game.player
	local level = game and game.level
	local orig_zone = game and game.zone
	local orig_map = level and level.map
	local dests = _M.collectWorldmapGotoDestinations(player, level)
	if #dests == 0 then
		if game and game.log then
			game.log(mobileLabel("#YELLOW#No reachable explored destinations on this landmass.#LAST#", "#YELLOW#当前大陆暂无已探索且可步行抵达的目的地。#LAST#"))
		end
		return nil
	end
	if not (game and type(game.registerDialog) == "function") then return nil end

	local Dialog = require "engine.ui.Dialog"
	local ok_vl, VariableList = pcall(require, "engine.ui.VariableList")
	local ok_btn, Button = pcall(require, "engine.ui.Button")
	local title = mobileLabel("Travel To", "前往地点")

	local function startTravel(dest)
		if not (dest and game and game.player == player and not player.dead) then return end
		if player.x == dest.x and player.y == dest.y then return end
		if game.zone ~= orig_zone or not (orig_zone and orig_zone.wilderness == true) then return end
		if game.level ~= level or not (level and level.map == orig_map) then return end
		if hasVisibleHostiles(player) then
			if game.log then
				game.log(mobileLabel("#LIGHT_RED#Hostiles in sight; travel aborted.#LAST#", "#LIGHT_RED#视野内发现敌对巡逻队，已中止前往。#LAST#"))
			end
			return
		end
		if not isTileExplored(orig_map, dest.x, dest.y) then return end
		-- Minor-2: Revalidate destination terrain still has the expected change_zone at activation time
		local mt = (type(orig_map) == "table" or type(orig_map) == "userdata") and getmetatable(orig_map) or nil
		if mt and mt.__call and Map and Map.TERRAIN then
			local g = orig_map(dest.x, dest.y, Map.TERRAIN)
			if type(g) ~= "table" or tostring(g.change_zone or "") ~= dest.change_zone then
				if game.log then
					game.log(mobileLabel("#YELLOW#This destination is no longer available.#LAST#", "#YELLOW#该地点入口已失效。#LAST#"))
				end
				return
			end
		end
		local ok_a, Astar = pcall(require, "engine.Astar")
		if not (ok_a and Astar and type(Astar.new) == "function") then return end
		local astar = Astar.new(orig_map, player)
		-- use_has_seen=false + walkable_check enforces explored land & blocks deep sea even with pass_water
		local path = astar:calc(player.x, player.y, dest.x, dest.y, false, nil, buildWorldmapWalkableCheck(player, orig_map))
		if type(path) ~= "table" or #path == 0 then
			if game.log then
				game.log(mobileLabel("#YELLOW#No walkable explored route to this location.#LAST#", "#YELLOW#暂无已探索的步行路径可抵达该地点。#LAST#"))
			end
			return
		end
		table.insert(path, 1, { x = player.x, y = player.y })
		if self:_isFreePanActive() then
			self:recenterMap()
		end
		if type(player.runFollow) == "function" then
			player:runFollow(path)
		end
	end

	local items = {}
	for i = 1, #dests do
		local d = dests[i]
		local dname = tostring(d.name or "")
		if d.is_town then
			dname = dname:gsub("%s*（城镇）%s*$", ""):gsub("%s*%(城镇%)%s*$", ""):gsub("%s*%([Tt]own%)%s*$", "")
		end
		local tag = d.is_town and mobileLabel("[Town] ", "[城镇] ") or ""
		local distance = isZhLocale() and ("%s · %d格"):format(d.dir, d.steps) or ("%s · %d"):format(d.dir, d.steps)
		items[#items + 1] = {
			name = tag .. dname .. " · " .. distance,
			label = tag .. dname .. "\n#LIGHT_BLUE#" .. distance .. "#LAST#",
			dest = d,
		}
	end

	if not (ok_vl and VariableList and ok_btn and Button and type(Dialog.init) == "function" and type(Dialog.setupUI) == "function") then
		if type(Dialog.listPopup) == "function" then
			return Dialog:listPopup(title, mobileLabel("Select a reachable destination:", "选择可步行前往的目的地："), items, 360, 340, function(item)
				if item and item.dest then startTravel(item.dest) end
			end, true)
		end
		return nil
	end

	return openHudDestinations(Dialog, Button, VariableList, title, "_mobile_worldmap_goto_dialog", "c_dests", items,
		function(item) startTravel(item.dest) end)
end

function _M:_unregisterPreviewZone()
	local mouse = self._preview_mouse
	if not mouse then return end
	removeMapButton(self, mouse, "mobile_preview_inspect")
	self._preview_mouse = nil
end

function _M:_hidePreviewInspect()
	self:_unregisterPreviewZone()
	self._preview_inspect = nil
end

function _M:clearMapTapPreview()
	self:_hidePreviewInspect()
	self._map_hint_rect = nil
	self._map_tap_preview = nil
end

function _M:_isMapTapPreviewValid(p)
	if type(p) ~= "table" then return false end
	if not (game and game.player and game.level) then return false end
	if p.player ~= game.player or p.level ~= game.level or p.map ~= game.level.map then return false end
	if p.turn ~= game.turn then return false end
	if p.px ~= game.player.x or p.py ~= game.player.y then return false end
	if self:isTargeting() then return false end
	if game.dialogs and #game.dialogs > 0 then return false end
	return true
end

function _M:_classifyMapTapTile(tx, ty, map, player)
	local seen = (map.seens and map.seens(tx, ty)) and true or false
	local remembered = (map.remembers and map.remembers(tx, ty)) and true or false
	local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
	local map_callable = (mt and mt.__call) ~= nil

	local is_hostile = false
	if seen and map_callable then
		local actor = map(tx, ty, Map.ACTOR)
		if actor and actor ~= player and not actor.dead then
			local visible = true
			local ok_ic, MobileInspectCard = pcall(require, "mod.class.uiset.MobileInspectCard")
			if ok_ic and MobileInspectCard and MobileInspectCard.isActorStrictlyVisible then
				visible = MobileInspectCard.isActorStrictlyVisible(actor, tx, ty, map, player)
			elseif player.canSee then
				visible = player:canSee(actor)
			end
			if visible and player.reactionToward and player:reactionToward(actor) < 0 then
				is_hostile = true
			end
		end
	end
	-- P2: Adjacent (dist == 1) visible hostile on a known trap allows melee bump without stepping onto the trap.
	if is_hostile and player and type(player.x) == "number" and type(player.y) == "number" then
		local dist = math.max(math.abs(tx - player.x), math.abs(ty - player.y))
		if dist == 1 then
			return "hostile"
		end
	end
	if (seen or remembered) and map_callable then
		if isKnownTrapAt(map, tx, ty, player) then
			return "trap"
		end
	end
	if is_hostile then
		return "hostile"
	end
	if (seen or remembered) and map_callable then
		if isHazardousFloorAt(map, tx, ty, player) then
			return "hazard"
		end
	end
	if seen or remembered then
		if map.checkEntity then
			local ok_blk, blocked = pcall(map.checkEntity, map, tx, ty, Map.TERRAIN, "block_move", player, nil, true)
			if ok_blk and blocked then return "blocked" end
		end
		return "walk"
	end
	return "unknown"
end

--- Handle mobile touch tap on playmap (smart / confirm / direct / disabled).
-- Returns true if the tap was consumed (previewed or blocked), false to proceed with normal move/attack/auto-shoot.
function _M:handleMobileMapTap(mx, my)
	local mode = _M.getMapTapMode()

	local level = game and game.level
	local map = level and level.map
	local player = game and game.player
	if not (map and player) then
		self:clearMapTapPreview()
		return mode ~= "direct"
	end

	-- Explicit viewport bounds check (Map:getMouseTile does not enforce viewport bounds)
	local L = self.layout
	if L and L.is_sidebar and L.map_rect then
		local mr = L.map_rect
		if mx < mr.x or mx >= mr.x + mr.w or my < mr.y or my >= mr.y + mr.h then
			self:clearMapTapPreview()
			return true
		end
	elseif map.viewport and map.viewport.width and map.viewport.height then
		local vx = map.display_x or 0
		local vy = map.display_y or 0
		if mx < vx or mx >= vx + map.viewport.width or my < vy or my >= vy + map.viewport.height then
			self:clearMapTapPreview()
			return true
		end
	end

	if mode == "disabled" then
		self:clearMapTapPreview()
		return true
	end

	local mouse_to_tile = map.getDisplayedMouseTile or map.getMouseTile
	if not mouse_to_tile then
		self:clearMapTapPreview()
		return mode ~= "direct"
	end
	local tx, ty = mouse_to_tile(map, mx, my)
	if not tx or not ty or tx < 0 or ty < 0 or (map.w and tx >= map.w) or (map.h and ty >= map.h) then
		self:clearMapTapPreview()
		return true
	end

	-- Tapping player's own tile clears preview instead of accidentally triggering waitTurn()
	if tx == player.x and ty == player.y then
		self:clearMapTapPreview()
		return true
	end

	local kind = self:_classifyMapTapTile(tx, ty, map, player)

	-- Universal safety guard across ALL modes (including direct and smart-safe):
	-- known hostile traps are blocked with preview; hazardous floors (even under a hostile!)
	-- and adjacent visible hostiles require 2nd tap confirmation with matching kind.
	if kind == "trap" then
		self:clearMapTapPreview()
		self._map_tap_preview = {
			x = tx, y = ty, kind = "trap",
			level = level, map = map, turn = game.turn,
			px = player.x, py = player.y, player = player, mode = mode,
		}
		return true
	end

	local seen_or_rem = ((map.seens and map.seens(tx, ty)) or (map.remembers and map.remembers(tx, ty))) and true or false
	local tile_is_hazard = (kind == "hazard") or (seen_or_rem and _M.isHazardousFloorAt and _M.isHazardousFloorAt(map, tx, ty, player))
	local effective_kind = (tile_is_hazard and kind == "hostile") and "hostile_hazard" or (tile_is_hazard and "hazard" or kind)
	local prev = self._map_tap_preview
	local confirmed_same = self:_isMapTapPreviewValid(prev) and prev.x == tx and prev.y == ty and prev.kind == effective_kind
	local is_adjacent_hostile = (kind == "hostile") and (math.max(math.abs(tx - player.x), math.abs(ty - player.y)) <= 1)

	if tile_is_hazard or is_adjacent_hostile then
		if confirmed_same then
			self:clearMapTapPreview()
			return false
		end
		self:clearMapTapPreview()
		self._map_tap_preview = {
			x = tx, y = ty, kind = effective_kind,
			level = level, map = map, turn = game.turn,
			px = player.x, py = player.y, player = player, mode = mode,
		}
		return true
	end

	if mode == "direct" then
		self:clearMapTapPreview()
		return false
	end

	if confirmed_same then
		self:clearMapTapPreview()
		return false
	end

	if mode == "smart" then
		-- During an active cooperative tick slice, never bypass tap-to-confirm
		-- with cached HUD state (and avoid running mid-slice spotHostiles RNG).
		if game and game._tick_time_sliced == true then
			-- Fall through to tap-to-confirm preview conservatively
		else
			local alert_active = (self.getSmartMapAlertState and self:getSmartMapAlertState(player, level, false)) and true or false
			if not alert_active and kind ~= "hostile" then
				self:clearMapTapPreview()
				return false
			end
		end
	end

	self:clearMapTapPreview()
	self._map_tap_preview = {
		x = tx, y = ty, kind = effective_kind,
		level = level, map = map, turn = game.turn,
		px = player.x, py = player.y, player = player, mode = mode,
	}
	return true
end

function _M:onPlaymapPinch(nb_fingers, cx, cy, d_rot, d_pinch)
	self:clearMapTapPreview()
	self._targeting_last_tap_tile = nil
	if not (util and util.isMobileUI and util.isMobileUI()) then return false end
	if not isFiniteNumber(d_pinch) or d_pinch == 0 then return false end
	if not isFiniteNumber(cx) or not isFiniteNumber(cy) then cx, cy = nil, nil end
	local ok_tm, TouchManager = pcall(require, "engine.TouchManager")
	if ok_tm and TouchManager then
		local tok = TouchManager.pinch
		if tok ~= self._pinch_token then
			self._pinch_token = tok
			self._pinch_accum = 0
		end
	end
	if self:isTargeting() then return false end
	stopRunningOrResting()
	self._pinch_accum = (self._pinch_accum or 0) + d_pinch
	-- The browser reports movement per finger, half the change in separation.
	-- Keep a short, deliberate pinch usable on a narrow phone viewport.
	local distance = (util.isBrowser and util.isBrowser()) and 18 or 32
	local threshold = math.max(16, util.dp and util.dp(distance) or distance)
	local changed = false
	while self._pinch_accum >= threshold do
		self._pinch_accum = self._pinch_accum - threshold
		if self:stepMapZoom(1, cx, cy) then
			changed = true
		else
			self._pinch_accum = 0
			break
		end
	end
	while self._pinch_accum <= -threshold do
		self._pinch_accum = self._pinch_accum + threshold
		if self:stepMapZoom(-1, cx, cy) then
			changed = true
		else
			self._pinch_accum = 0
			break
		end
	end
	return changed
end

function _M:openInspectCard(tap_x, tap_y, tmx, tmy, extra_opts)
	if self._inspect_card and not self._inspect_card._closed then
		self._inspect_card:close()
	end
	if not (game and game.registerDialog and game.level and game.level.map) then return nil end
	local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"
	local opts = {
		on_close = function()
			self._inspect_card = nil
		end,
		read_only = (extra_opts and extra_opts.read_only) and true or false,
	}
	if opts.read_only and extra_opts.target_details and self:isTargeting() then
		local info = _M.evaluateTarget(game.player, game.level, game.target)
		if info.valid and info.x == tmx and info.y == tmy then
			local lines = {info.skill_name, ("(%d, %d)"):format(tmx, tmy)}
			lines[#lines + 1] = info.stage_msg
			lines[#lines + 1] = info.range_text
			lines[#lines + 1] = info.warning_text
			lines[#lines + 1] = info.visibility_text
			opts.target_details = table.concat(lines, "\n")
		end
	end
	local card = MobileInspectCard.new(tap_x, tap_y, tmx, tmy, opts)
	self._inspect_card = card
	game:registerDialog(card)
	return card
end

function _M:onPlaymapLongPress(gx, gy)
	self:clearTargetingLastTapTile()
	self:clearMapTapPreview()
	if not (game and game.level and game.level.map) then return end
	local map = game.level.map
	local mouse_to_tile = map.getDisplayedMouseTile or map.getMouseTile
	if not mouse_to_tile then return end
	local tmx, tmy = mouse_to_tile(map, gx, gy)
	if not (tmx and tmy) then return end
	if self:isTargeting() then
		-- Allow read-only inspection during targeting without breaking targeting state
		local spot = game.target.target
		local current = spot and spot.x == tmx and spot.y == tmy
		local card = self:openInspectCard(gx, gy, tmx, tmy, { read_only = true, target_details = current })
		if card and util and util.haptic then util.haptic(2) end
		return
	end
	if stopRunningOrResting() then return end
	if game.tooltipHide and not (game.tooltip and game.tooltip.locked) then
		game:tooltipHide()
	end
	local card = self:openInspectCard(gx, gy, tmx, tmy)
	if card and util and util.haptic then util.haptic(2) end
end

function _M:onPlaymapTouchDrag(gx, gy, dx, dy, phase)
	local map = game and game.level and game.level.map
	local player = game and game.player
	if self:isTargeting() then
		self:clearTargetingLastTapTile()
		self._cycle_anchor_entity = nil
		self._aoe_primary_hit_entity = nil
		self._aoe_selected_x = nil
		self._aoe_selected_y = nil
		local mouse_to_tile = map and (map.getDisplayedMouseTile or map.getMouseTile)
		if (phase == "start" or phase == "move") and mouse_to_tile and game.target then
			local safe = (self.layout and self.layout.safe) or getSafeAreaSafe()
			local aim_x, aim_y = _M.computeTargetingAimPoint(gx, gy, safe)
			local tmx, tmy = mouse_to_tile(map, aim_x, aim_y)
			if tmx and tmy then
				if map.w and map.h then
					tmx = util.bound(tmx, 0, math.max(0, map.w - 1))
					tmy = util.bound(tmy, 0, math.max(0, map.h - 1))
				end
				if game.target.setSpot then game.target:setSpot(tmx, tmy, "touch") end
				if game.target.setSpotInMotion then game.target:setSpotInMotion(tmx, tmy, "touch") end
				if game.tooltipHide then game:tooltipHide() end
				map.changed = true
			end
		end
		return
	end

	if phase == "start" then
		self:clearMapTapPreview()
		if stopRunningOrResting() then
			self._pan_aborted = true
			return
		end
		self._pan_aborted = false
		self._pan_rx, self._pan_ry = 0, 0
		if player and player.resetMouseScrollMap then player:resetMouseScrollMap() end
		if game and game.tooltipHide and not (game.tooltip and game.tooltip.locked) then
			game:tooltipHide()
		end
	elseif phase == "end" or phase == "cancel" then
		self._pan_aborted = false
		self._pan_rx, self._pan_ry = 0, 0
		self:resetPinch()
		if player and player.resetMouseScrollMap then player:resetMouseScrollMap() end
		return
	end

	if self._pan_aborted or not map then return end
	local omx, omy = map.mx, map.my
	if player and player.mouseScrollMap then
		player:mouseScrollMap(map, dx or 0, dy or 0)
	elseif map.mx and map.my then
		local zoom = (type(map.zoom) == "number" and map.zoom > 0) and map.zoom or 1
		local tw = math.max(1, (map.tile_w or 64) * zoom)
		local th = math.max(1, (map.tile_h or 64) * zoom)
		self._pan_rx = self._pan_rx + (dx or 0)
		self._pan_ry = self._pan_ry + (dy or 0)
		while self._pan_rx >= tw do map.mx = map.mx - 1 self._pan_rx = self._pan_rx - tw end
		while self._pan_rx <= -tw do map.mx = map.mx + 1 self._pan_rx = self._pan_rx + tw end
		while self._pan_ry >= th do map.my = map.my - 1 self._pan_ry = self._pan_ry - th end
		while self._pan_ry <= -th do map.my = map.my + 1 self._pan_ry = self._pan_ry + th end
		if map.mx ~= omx or map.my ~= omy then
			if map._map and map._map.setScroll then map._map:setScroll(map.mx, map.my, 0) end
			map._camera_changed = true
		end
	end
	if map.mx ~= omx or map.my ~= omy then
		self:_syncPanContext(player, game and game.level)
		self._panned_hostile = nil
		self._blind_approach_steps = 0
		if _M.isMapPannedFromPlayer(player, map) then
			self:_setCamMode("free_pan")
		else
			self:_setCamMode("follow")
		end
	end
end

-- TouchManager releases the visual press before dispatching a hold or tap.
-- A cancelled drag has no dispatch, so don't retain its scene in the zone.
local function captureGesture(c)
	if not game then c.active = false return end
	c.player, c.level, c.map = game.player, game.level, game.level and game.level.map
	c.zone, c.session, c.key = game.zone, game._target_session_id, game.key
	c.active = c.player and not c.player.dead and c.map ~= nil and not game._tick_time_sliced
		and not (game.dialogs and #game.dialogs > 0)
end

local function consumeGesture(c)
	local active = c.active
	c.active = false
	return active and game and game.player and not game.player.dead and c.player == game.player
		and game.level and c.level == game.level and c.map and c.map == game.level.map
		and c.zone == game.zone and c.session == game._target_session_id and c.key == game.key
		and not game._tick_time_sliced and not (game.dialogs and #game.dialogs > 0)
end

function _M:_ensurePlaymapHooks(mouse)
	local m = mouse or (game and game.mouse)
	if not (m and m.getZone) then return end
	local pz = m:getZone("playmap")
	if pz and not pz._mobile_29b_hooked then
		pz._mobile_29b_hooked = true
		pz.capture_key = "playmap"
		local capture = setmetatable({}, {__mode="v"})
		local press = pz.on_press
		pz.on_press = function(pressed, ...)
			if pressed then captureGesture(capture) end
			if press then press(pressed, ...) end
		end
		pz.on_long_press = function(gx, gy)
			if consumeGesture(capture) then self:onPlaymapLongPress(gx, gy) end
		end
		pz.on_touch_drag = function(gx, gy, dx, dy, phase) self:onPlaymapTouchDrag(gx, gy, dx, dy, phase) end
	end
	if pz and not pz._mobile_29c_hooked then
		pz._mobile_29c_hooked = true
		pz.pinchable = true
		pz.on_pinch = function(nb_fingers, cx, cy, d_rot, d_pinch)
			self:onPlaymapPinch(nb_fingers, cx, cy, d_rot, d_pinch)
		end
	end
end

function _M:_ensureAssets()
	if not self._frames or self._frames_ui ~= UI.ui then
		local ok_p, panel = pcall(UI.makeFrame, UI, "ui/tooltip/", 64, 64)
		local btn = UI:makeFrame("ui/button", 64, 64)
		self._frames = {
			btn = btn,
			btn_sel = UI:makeFrame("ui/button_sel", 64, 64),
			slot = UI:makeFrame("ui/icon-frame/frame", 64, 64),
			panel = (ok_p and panel) or btn,
		}
		self._frames_ui = UI.ui
		self._label_cache = {}
		self._label_cache_count = 0
	end
	local want_sz = math.max(14, util.sp and util.sp(10) or 16)
	local cur_locale = (type(config) == "table" and type(config.settings) == "table" and config.settings.locale) or ""
	local cur_pix_scale = "100x100"
	if type(core) == "table" and core.display and core.display.size then
		local ok_sz, lw, lh, _, _, rw, rh, pw, ph = pcall(core.display.size)
		if ok_sz then
			local phys_w = (type(pw) == "number" and pw > 0) and pw or rw
			local phys_h = (type(ph) == "number" and ph > 0) and ph or rh
			local log_w = (type(lw) == "number" and lw > 0) and lw or (game and game.w)
			local log_h = (type(lh) == "number" and lh > 0) and lh or (game and game.h)
			if type(phys_w) == "number" and phys_w > 0 and type(log_w) == "number" and log_w > 0 and
			   type(phys_h) == "number" and phys_h > 0 and type(log_h) == "number" and log_h > 0 then
				cur_pix_scale = string.format("%dx%d",
					math.floor((phys_w / log_w) * 100 + 0.5),
					math.floor((phys_h / log_h) * 100 + 0.5))
			end
		end
	end
	if self._fonts_size ~= want_sz or self._fonts_locale ~= cur_locale or self._fonts_pix_scale ~= cur_pix_scale then
		self._fonts_size = want_sz
		self._fonts_locale = cur_locale
		self._fonts_pix_scale = cur_pix_scale
		self._label_cache = {}
		self._label_cache_count = 0
		self._card_text_cache = {}
		local font_path = "/data/font/DroidSans-Bold.ttf"
		local ok_fp, FontPackage = pcall(require, "engine.FontPackage")
		if ok_fp and FontPackage and FontPackage.getFont then
			local ok_gf, fp = pcall(FontPackage.getFont, FontPackage, "default")
			if ok_gf and type(fp) == "string" and fp ~= "" then
				font_path = fp
			end
		end
		local ok, f = pcall(core.display.newFont, font_path, want_sz)
		self._label_font = (ok and f) or UI.font_bold
		local gsz = math.max(18, util.sp and util.sp(15) or 24)
		self._has_glyph_font = false
		if type(fs) == "table" and fs.exists and fs.exists("/data/font/FSEX300.ttf") then
			local gok, gf = pcall(core.display.newFont, "/data/font/FSEX300.ttf", gsz)
			if gok and gf then
				self._glyph_font = gf
				self._has_glyph_font = true
			end
		end
		if not self._has_glyph_font then
			self._glyph_font = self._label_font
		end
	end
end

function _M:clearTextCache()
	self._party_labels = nil
	self._label_cache = {}
	self._label_cache_count = 0
	self._card_text_cache = {}
	if self._text_cache then self._text_cache = {} end
end

function _M:onLowMemory()
	self:clearTextCache()
end

function _M:_drawCenteredText(text, x, y, w, h, use_glyph, r, g, b, a)
	local font = (use_glyph and self._has_glyph_font) and self._glyph_font or self._label_font
	if not font or not text or text == "" then return end
	if not w or not h or w < 8 or h < 8 then return end
	local key = (use_glyph and self._has_glyph_font and "g:" or "t:") .. text
	local tex = self._label_cache[key]
	if not tex then
		if (self._label_cache_count or 0) >= 160 then
			self._label_cache = {}
			self._label_cache_count = 0
		end
		tex = UI:drawFontLine(font, text)
		if font.size then
			local fw, fh = font:size(text)
			tex.fw = fw or tex.w
			tex.fh = fh or tex.h
		else
			tex.fw, tex.fh = tex.w, tex.h
		end
		self._label_cache[key] = tex
		self._label_cache_count = (self._label_cache_count or 0) + 1
	end
	if not tex or not tex.t then return end
	local dw, dh = tex.w, tex.h
	if dw <= 0 or dh <= 0 or tex.tw <= 0 or tex.th <= 0 then return end
	local max_w = math.max(4, w - 4)
	local max_h = math.max(4, h - 2)
	if dw > max_w then
		local s = max_w / dw
		dw = math.max(1, math.floor(dw * s))
		dh = math.max(1, math.floor(dh * s))
	end
	if dh > max_h then
		local s = max_h / dh
		dw = math.max(1, math.floor(dw * s))
		dh = math.max(1, math.floor(dh * s))
	end
	-- Preserve the original UV extent after rounding each destination axis.
	local tw = dw == tex.w and tex.tw or tex.tw * dw / tex.w
	local th = dh == tex.h and tex.th or tex.th * dh / tex.h
	local tx = math.floor(x + (w - dw) * 0.5)
	local ty = math.floor(y + (h - dh) * 0.5)
	local alpha = util.bound(tonumber(a) or 1, 0, 1)
	if alpha <= 0 then return end
	tex.t:toScreenFull(tx + 1, ty + 1, dw, dh, tw, th, 0, 0, 0, 0.75 * alpha)
	tex.t:toScreenFull(tx, ty, dw, dh, tw, th, r or 1, g or 1, b or 1, alpha)
end

function _M:_drawButton(rect, label, opts)
	if not rect then return end
	local rw = math.floor(rect.w or 0)
	local rh = math.floor(rect.h or 0)
	if rw <= 0 or rh <= 0 then return end
	local rx = math.floor(rect.x or 0)
	local ry = math.floor(rect.y or 0)
	local now = self._frame_now or nowMs()
	local id = opts and opts.id
	local held_n = id and self._btn_held and self._btn_held[id] or 0
	local pressed = id and ((held_n > 0) or (self._btn_pressed[id] and now < self._btn_pressed[id])) or false
	local c = opts and opts.color
	local cr = (c and c[1]) or 0.72
	local cg = (c and c[2]) or 0.80
	local cb = (c and c[3]) or 0.92
	local raw_alpha = pressed and ((opts and opts.pressed_alpha) or 0.92) or ((opts and opts.alpha) or 0.72)
	local alpha = util.bound(tonumber(raw_alpha) or 0.72, 0, 1)
	local dq = (type(core) == "table" and core.display and core.display.drawQuad) or nil
	if dq then
		-- Batch 77: Dark-metal translucent backdrop with 1px chamfered corners, subtle bevel, and semantic border
		local scale_a = util.bound(alpha / 0.72, 0.35, 1.18)
		local bg_a = util.bound(math.floor((pressed and 215 or 165) * scale_a + 0.5), 40, 235)
		local tint_w = pressed and 42 or 20
		local base_r = pressed and 20 or 14
		local base_g = pressed and 26 or 18
		local base_b = pressed and 38 or 26
		local fr = util.bound(math.floor(base_r + cr * tint_w + 0.5), 0, 255)
		local fg = util.bound(math.floor(base_g + cg * tint_w + 0.5), 0, 255)
		local fb = util.bound(math.floor(base_b + cb * tint_w + 0.5), 0, 255)
		local br = util.bound(math.floor(cr * 255 + 0.5), 0, 255)
		local bg = util.bound(math.floor(cg * 255 + 0.5), 0, 255)
		local bb = util.bound(math.floor(cb * 255 + 0.5), 0, 255)
		local ba = util.bound(math.floor((pressed and 240 or 190) * scale_a + 0.5), 50, 245)
		if rw >= 6 and rh >= 6 then
			-- Chamfered backdrop (insets 1px on outer corners)
			dq(rx + 1, ry, rw - 2, rh, fr, fg, fb, bg_a)
			dq(rx, ry + 1, 1, rh - 2, fr, fg, fb, bg_a)
			dq(rx + rw - 1, ry + 1, 1, rh - 2, fr, fg, fb, bg_a)
			-- Subtle 1px top/bottom bevel (inverts when pressed)
			if pressed then
				dq(rx + 1, ry + 1, rw - 2, 1, 4, 6, 10, util.bound(math.floor(155 * alpha + 0.5), 25, 195))
				dq(rx + 1, ry + rh - 2, rw - 2, 1, 215, 228, 245, util.bound(math.floor(55 * alpha + 0.5), 14, 90))
			else
				dq(rx + 1, ry + 1, rw - 2, 1, 220, 232, 248, util.bound(math.floor(42 * alpha + 0.5), 10, 75))
				dq(rx + 1, ry + rh - 2, rw - 2, 1, 4, 6, 10, util.bound(math.floor(130 * alpha + 0.5), 20, 175))
			end
			-- Crisp 1px semantic perimeter border
			dq(rx + 1, ry, rw - 2, 1, br, bg, bb, ba)
			dq(rx + 1, ry + rh - 1, rw - 2, 1, br, bg, bb, ba)
			dq(rx, ry + 1, 1, rh - 2, br, bg, bb, ba)
			dq(rx + rw - 1, ry + 1, 1, rh - 2, br, bg, bb, ba)
		else
			dq(rx, ry, rw, rh, fr, fg, fb, bg_a)
			dq(rx, ry, rw, 1, br, bg, bb, ba)
			dq(rx, ry + rh - 1, rw, 1, br, bg, bb, ba)
		end
	else
		local frame = pressed and self._frames and self._frames.btn_sel or (self._frames and self._frames.btn)
		if frame then
			UI:drawFrame(frame, rx, ry, cr, cg, cb, alpha, rw, rh)
		end
	end
	if rw >= 8 and rh >= 8 then
		local tc = opts and opts.text_color
		local tr = (tc and tc[1]) or 1
		local tg = (tc and tc[2]) or 1
		local tb = (tc and tc[3]) or 1
		self:_drawCenteredText(label, rx, ry + (pressed and 1 or 0), rw, rh, opts and opts.use_glyph, tr, tg, tb, util.bound(alpha + 0.25, 0, 1))
	end
end

function _M:displayPlayer()
	-- Replaced by compact minimal player card in drawMobileOverlay
end

function _M:displayResources()
	-- Replaced by compact minimal player card in drawMobileOverlay
end

function _M:displayToolbar()
	-- Replaced by Mobile top-right buttons (Menu / Bag / Skills); padlock hidden
end

function _M:_getCachedCardTex(slot, text, max_w, max_h)
	if not text or text == "" then return nil end
	self._card_text_cache = self._card_text_cache or {}
	local entry = self._card_text_cache[slot]
	if entry and entry.text == text and entry.max_w == max_w and entry.max_h == max_h then
		return entry.tex
	end
	local font = self._label_font or UI.font_bold
	if not font then return nil end
	-- Reserve the normal line height for the name. A byte limit alone
	-- shrinks a long name to a few pixels next to level and gold.
	local label = text
	if max_w and max_h and (type(font) == "table" or type(font) == "userdata") and font.size then
		local width, height = font:size(label)
		local limit = max_w * math.max(1, (height or max_h) / max_h) * 1.1
		for n = 9, 1, -1 do
			if width <= limit then break end
			label = truncateUtf8(text, n, 24)
			width = font:size(label)
		end
	end
	local tex = UI:drawFontLine(font, label)
	self._card_text_cache[slot] = { text = text, tex = tex, max_w = max_w, max_h = max_h }
	return tex
end

function _M:_drawCachedTexFit(tex, x, y, w, h, align, r, g, b, a, no_shadow)
	if not (tex and tex.t and w > 0 and h > 0) then return end
	local dw, dh, tw, th = tex.w, tex.h, tex.tw, tex.th
	local max_w = math.max(8, w)
	local max_h = math.max(6, h)
	if dw > max_w then
		local s = max_w / dw
		dw, dh, tw, th = dw * s, dh * s, tw * s, th * s
	end
	if dh > max_h then
		local s = max_h / dh
		dw, dh, tw, th = dw * s, dh * s, tw * s, th * s
	end
	local tx
	if align == "left" then
		tx = math.floor(x)
	elseif align == "right" then
		tx = math.floor(x + w - dw)
	else
		tx = math.floor(x + (w - dw) * 0.5)
	end
	local ty = math.floor(y + (h - dh) * 0.5)
	local alpha = a or 1
	if not no_shadow then
		tex.t:toScreenFull(tx + 1, ty + 1, dw, dh, tw, th, 0, 0, 0, 0.8 * alpha)
	end
	tex.t:toScreenFull(tx, ty, dw, dh, tw, th, r or 1, g or 1, b or 1, alpha)
end

function _M:_drawBar(x, y, w, h, ratio, fr, fg, fb, bg_r, bg_g, bg_b, slot_key, label, overlay_opts)
	if not (type(core) == "table" and core.display and core.display.drawQuad) then return end
	local dq = core.display.drawQuad
	dq(x - 1, y - 1, w + 2, h + 2, 8, 10, 14, 225)
	dq(x, y, w, h, bg_r or 26, bg_g or 20, bg_b or 24, 220)
	local fw = math.floor(w * util.bound(ratio or 0, 0, 1) + 0.5)
	if fw > 0 then
		dq(x, y, fw, h, fr, fg, fb, 255)
	end
	if type(overlay_opts) == "table" then
		if overlay_opts.shield_ratio and overlay_opts.shield_ratio > 0 then
			local sw = math.max(2, math.floor(w * util.bound(overlay_opts.shield_ratio, 0, 1) + 0.5))
			dq(x, y, sw, h, 190, 205, 220, 150)
		end
		if overlay_opts.zero_tick_ratio and w >= 2 then
			local zx = util.bound(x + math.floor(w * util.bound(overlay_opts.zero_tick_ratio, 0, 1)), x, x + w - 2)
			dq(zx, y, 2, h, 0, 0, 0, 235)
		end
	end
	if slot_key and label then
		local tex = self:_getCachedCardTex(slot_key, label)
		local tc = type(overlay_opts) == "table" and overlay_opts.text_color or nil
		-- Batch 58 U5 / N2: 4-way dark outline without redundant per-pass drop shadows (5 texture draws total)
		self:_drawCachedTexFit(tex, x + 1, y, w - 4, h, "center", 0, 0, 0, 0.85, true)
		self:_drawCachedTexFit(tex, x + 3, y, w - 4, h, "center", 0, 0, 0, 0.85, true)
		self:_drawCachedTexFit(tex, x + 2, y - 1, w - 4, h, "center", 0, 0, 0, 0.85, true)
		self:_drawCachedTexFit(tex, x + 2, y + 1, w - 4, h, "center", 0, 0, 0, 0.85, true)
		self:_drawCachedTexFit(tex, x + 2, y, w - 4, h, "center",
			tc and tc[1] or 1, tc and tc[2] or 1, tc and tc[3] or 1, 1, true)
	end
end

local function identityDp(v) return v end

-- Predict standard actions from current energy. Only the first three can
-- appear, even with extreme speeds or a large surplus of stored energy.
local function turnOrder(self, player, width)
	local map = game.level and game.level.map
	local fov = player.fov
	local cost, tick = game.energy_to_act, game.energy_per_tick
	if not map or not map.seens or not game.zone or game.zone.wilderness or player.dead
		or not player.x or not player.y or map(player.x, player.y, Map.ACTOR) ~= player
		or not fov or not fov.actors or not fov.actors_dist or #fov.actors_dist == 0
		or not isFiniteNumber(cost) or cost <= 0
		or not isFiniteNumber(tick) or tick <= 0 or (game.dialogs and #game.dialogs > 0)
		or (game.target and game.target.active) or self:isTargeting() then return end

	local times, actors, rounds = {}, {}, {}
	local cutoffTie = false
	local function include(a)
		local energy, speed = a.energy, a.global_speed
		if type(energy) ~= "table" or not isFiniteNumber(energy.value) or not isFiniteNumber(speed) then return end
		local mod = energy.mod or 1
		if not isFiniteNumber(mod) or mod <= 0 then return end
		local gain = tick * speed * mod
		if not isFiniteNumber(gain) or gain <= 0 then return end
		-- tickLevel grants energy only below cost and calls act once per pass.
		local value, t = energy.value, 0
		for n = 1, 3 do
			local ticks = math.max(0, math.ceil((cost - value) / gain))
			t = t + math.max(n == 1 and 0 or 1, ticks)
			if not isFiniteNumber(t) or (times[3] and t > times[3]) then break end
			value = value + ticks * gain - cost
			-- Without walking e_array, prefer a first action to a repeat
			-- on a future tie. Stable insertion keeps the current player first.
			local oldTick, oldActor = times[3], actors[3]
			local i = #times + 1
			while i > 1 and (times[i-1] > t or (t > 0 and times[i-1] == t and rounds[i-1] > n)) do
				if i <= 3 then times[i], actors[i], rounds[i] = times[i-1], actors[i-1], rounds[i-1] end
				i = i - 1
			end
			if i > 3 then
				if t == oldTick and t > 0 and a ~= oldActor then cutoffTie = true end
				break
			end
			times[i], actors[i], rounds[i] = t, a, n
			-- An insertion may evict a tied actor or move the cutoff earlier.
			if times[3] ~= oldTick then
				cutoffTie = false
			elseif oldTick and oldTick > 0 and actors[3] ~= oldActor then
				cutoffTie = true
			end
		end
		return true
	end
	include(player)
	local other
	for i = 1, #fov.actors_dist do
		local a = fov.actors_dist[i]
		if a and a ~= player and fov.actors[a] and not a.dead and a.x and a.y
			and map(a.x, a.y, Map.ACTOR) == a and _M.isActorVisibleSafe(player, map, a) then
			other = include(a) or other
		end
	end
	if not other or not actors[2] then return end
	local count = width < 132 and 2 or 3
	local names = {}
	for i = 1, math.min(count, #actors) do
		local a = actors[i]
		local name = a == player and mobileLabel("You", "你") or a:getName()
		names[i] = truncateUtf8(name:gsub("[#%c]", " "), width < 100 and 3 or 5, 20)
	end
	-- FOV order cannot resolve future scheduling ties, even when the
	-- third actor is clipped from the narrow card.
	local tied = cutoffTie or (times[1] > 0 and times[1] == times[2] and actors[1] ~= actors[2])
		or (times[2] > 0 and times[2] == times[3] and actors[2] ~= actors[3])
	return (tied and "~" or "") .. table.concat(names, " > ")
end

function _M:_computePlayerCardHeight(player, L)
	local dp_fn = (util and util.dp) or identityDp
	local pad = math.max(5, math.floor(dp_fn(5)))
	local row_gap = math.max(3, math.floor(dp_fn(3)))
	local hdr_h = math.max(15, math.floor(dp_fn(14)))
	local hp_h = math.max(15, math.floor(dp_fn(15)))
	local xp_h = math.max(4, math.floor(dp_fn(4)))
	self._res_list_buf = self._res_list_buf or {}
	self._res_fmt_cache = self._res_fmt_cache or {}
	local resources = _M.collectPlayerResources(player, 8, self._res_list_buf, self._res_fmt_cache)
	if #resources > 8 then
		for i = 9, #resources do resources[i] = nil end
	end
	local res_cols = (#resources >= 4) and 2 or 1
	local res_h = (res_cols == 2) and math.max(12, math.floor(dp_fn(12))) or math.max(13, math.floor(dp_fn(13)))
	local base_h = pad + hdr_h + row_gap + hp_h + row_gap + xp_h + pad
	local res_step = row_gap + res_h
	-- N214: On ultra-short screens, clamp resource rows so player card never overlaps bl_rect (preserving air bar first)
	if L and L.bl_rect and (L.player_card or L.tl_rect) then
		local top_y = (L.player_card and L.player_card.y) or (L.tl_rect and L.tl_rect.y) or 0
		local max_card_h = math.max(base_h, L.bl_rect.y - (L.gap or 6) - top_y)
		local max_res_rows = math.max(0, math.floor((max_card_h - base_h) / res_step))
		local max_res = max_res_rows * res_cols
		if #resources > max_res then
			for i = max_res + 1, #resources do resources[i] = nil end
		end
	end
	local res_rows = (#resources > 0) and math.ceil(#resources / res_cols) or 0
	local card_h = base_h + res_rows * res_step
	if self.displayTurntracker == mobileTurnTracker then
		local card = L and L.player_card
		local h = card_h + row_gap + hdr_h
		local fits = card and card.w >= math.max(64, 2 * pad + 48) and card.x + card.w <= L.safe.x + L.safe.w
			and card.y + h <= L.safe.y + L.safe.h
			and (not L.bl_rect or card.y + h + (L.gap or 6) <= L.bl_rect.y)
		if fits then
			local can_reuse_order = (game and game._tick_time_sliced == true)
				and self._turn_order_player == player and self._turn_order_level == (game and game.level)
				and self._turn_order_w == card.w
			if not can_reuse_order then
				self._turn_order = turnOrder(self, player, (card.w - 2 * pad) / math.max(1, dp_fn(100) / 100))
				self._turn_order_player = player
				self._turn_order_level = game and game.level
				self._turn_order_w = card.w
			end
			if self._turn_order then card_h = h end
		else
			self._turn_order = nil
			self._turn_order_player = nil
			self._turn_order_level = nil
			self._turn_order_w = nil
		end
	end
	if self.displayWallClock == mobileWallClock then
		local fmt = config.settings.tome.wall_clock_format
		local card = L and L.player_card
		local h = card_h + row_gap + hdr_h
		self._show_clock = false
		if type(fmt) == "string" and fmt ~= "" and card and card.w >= 2 * pad + 48
			and card.x + card.w <= L.safe.x + L.safe.w and card.y + h <= L.safe.y + L.safe.h
			and (not L.bl_rect or card.y + h + (L.gap or 6) <= L.bl_rect.y) then
			local now = os.time()
			if now ~= self._clock_time or fmt ~= self._clock_format then
				self._clock_time, self._clock_format = now, fmt
				self._clock_text = os.date(fmt, now)
			end
			if type(self._clock_text) == "string" and self._clock_text ~= "" then
				self._show_clock, card_h = true, h
			end
		end
	end
	return card_h, resources, pad, row_gap, hdr_h, hp_h, xp_h, res_h, res_cols
end

--- Format compact HP bar text including negative-HP die_at threshold and shield/regen.
function _M.formatPlayerLifeText(player, lm, inner_w)
	lm = lm or _M.computePlayerLifeBarMetrics(player)
	local hp_label = isZhLocale() and "生命" or "HP"
	local raw_lr = (type(player.life_regen) == "number") and player.life_regen or 0
	local hf = util.bound((type(player.healing_factor) == "number" and player.healing_factor or 1), 0, 2.5)
	local hp_regen_str = formatRegenSuffix(raw_lr * hf)
	local hp_val = ("%d/%d"):format(math.floor(lm.cur + 0.5), math.floor(lm.max + 0.5))
	if lm.cur < 0 and type(lm.die_at) == "number" and lm.die_at < 0 then
		hp_val = ("%s (%d)"):format(hp_val, math.floor(lm.die_at + 0.5))
	end
	if lm.shield > 0 then
		hp_val = ("%s +%d"):format(hp_val, math.floor(lm.shield + 0.5))
	end
	local regen_for_bar = hp_regen_str
	if (lm.shield > 0 or lm.cur < 0) and (inner_w or 160) < 150 then regen_for_bar = nil end
	return composeBarText(hp_label, hp_val, regen_for_bar)
end

--- Compute player HP bar metrics (shield absorption, negative-life dark red, die_at ratio), aligned with Minimalist.lua.
function _M.computePlayerLifeBarMetrics(player)
	local max_l = (type(player.max_life) == "number" and player.max_life > 0) and player.max_life or 1
	local cur_l = type(player.life) == "number" and player.life or 0
	local die_at = (type(player.die_at) == "number") and player.die_at or 0
	local denom = max_l - die_at
	if denom <= 0 then denom = max_l end
	local life_ratio = computeLifeRatioRaw(cur_l, max_l, die_at)
	local is_negative = cur_l < 0
	local bar_color = is_negative and { 110, 20, 20 } or { 215, 38, 38 }

	local shield, max_shield = 0, 0
	if type(player.attr) == "function" then
		if player:attr("time_shield") then
			shield = shield + (tonumber(player.time_shield_absorb) or 0)
			max_shield = max_shield + (tonumber(player.time_shield_absorb_max) or 0)
		end
		if player:attr("damage_shield") then
			shield = shield + (tonumber(player.damage_shield_absorb) or 0)
			max_shield = max_shield + (tonumber(player.damage_shield_absorb_max) or 0)
		end
		if player:attr("displacement_shield") then
			shield = shield + (tonumber(player.displacement_shield) or 0)
			max_shield = max_shield + (tonumber(player.displacement_shield_max) or 0)
		end
		if player:attr("disruption_shield_power") then
			shield = shield + (tonumber(player.disruption_shield_power) or 0)
			if type(player.callTalent) == "function" and player.T_DISRUPTION_SHIELD then
				local ok_ds, dm = pcall(player.callTalent, player, player.T_DISRUPTION_SHIELD, "getMaxAbsorb")
				if ok_ds and type(dm) == "number" then max_shield = max_shield + dm end
			end
		end
	end
	if type(player.isTalentActive) == "function" and player.T_HIEMAL_SHIELD then
		local ok_hs, necroshield = pcall(player.isTalentActive, player, player.T_HIEMAL_SHIELD)
		if ok_hs and type(necroshield) == "table" then
			shield = shield + (tonumber(necroshield.shield) or 0)
			max_shield = max_shield + (tonumber(necroshield.original_shield) or 0)
		end
	end
	if shield < 0 then shield = 0 end
	local shield_denom = (max_shield > 0) and max_shield or max_l
	local shield_ratio = (shield > 0) and util.bound(shield / math.max(1, shield_denom), 0, 1) or 0
	local zero_tick_ratio = (die_at < 0 and denom > 0) and util.bound((-die_at) / denom, 0, 1) or nil

	return {
		cur = cur_l,
		max = max_l,
		die_at = die_at,
		life_ratio = life_ratio,
		is_negative = is_negative,
		bar_color = bar_color,
		shield = shield,
		max_shield = max_shield,
		shield_ratio = shield_ratio,
		zero_tick_ratio = zero_tick_ratio,
	}
end

--- Compute compact Low-HP warning badge rect anchored strictly inside the player card's own bounds
-- with dp-scaled readable width so it never overlaps map_effects_rect, tr_rect, or other HUD zones.
function _M.computeLowHpBadgeRect(card_rect, safe, hdr_h, pad, text_w, dp_fn)
	if type(card_rect) ~= "table" then return nil end
	dp_fn = dp_fn or (util and util.dp) or identityDp
	local cx = math.floor(card_rect.x or 0)
	local cy = math.floor(card_rect.y or 0)
	local cw = math.max(1, math.floor(card_rect.w or 0))
	local ch = math.max(1, math.floor(card_rect.h or 0))
	local inset = math.min(2, math.floor(cw * 0.05))
	local avail_w = math.max(1, cw - inset * 2)
	local avail_h = math.max(1, ch - inset * 2)
	local min_w = math.min(avail_w, math.max(44, math.floor(dp_fn(54))))
	local max_w = math.min(avail_w, math.max(min_w, math.floor(dp_fn(116))))
	local pad_x = math.max(8, math.floor(dp_fn(12)))
	local want_w = (type(text_w) == "number" and text_w > 0) and (math.ceil(text_w) + pad_x) or min_w
	local pill_w = util.bound(want_w, min_w, max_w)
	local want_h = math.max((hdr_h or 14) + 2, math.floor(dp_fn(16)))
	local pill_h = util.bound(want_h, 1, avail_h)
	local pill_x = cx + cw - inset - pill_w
	local pill_y = cy + math.min(math.max(inset, (pad or 4) - 1), math.max(inset, ch - inset - pill_h))
	if type(safe) == "table" and safe.w and safe.h and safe.w > 0 and safe.h > 0 then
		pill_w = math.min(pill_w, math.max(1, math.floor(safe.w)))
		pill_h = math.min(pill_h, math.max(1, math.floor(safe.h)))
		pill_x = util.bound(pill_x, safe.x, math.max(safe.x, safe.x + safe.w - pill_w))
		pill_y = util.bound(pill_y, safe.y, math.max(safe.y, safe.y + safe.h - pill_h))
	end
	return { x = pill_x, y = pill_y, w = pill_w, h = pill_h }
end

function _M:_drawPlayerCard(L, player)
	if not (L and L.player_card and player) then return end
	local card_h, resources, pad, row_gap, hdr_h, hp_h, xp_h, res_h, res_cols
	local cached = self._frame_card_metrics
	local pre_synced = false
	if cached and cached.valid and cached.player == player and cached.layout == L then
		card_h, resources, pad, row_gap, hdr_h, hp_h, xp_h, res_h, res_cols =
			cached[1], cached[2], cached[3], cached[4], cached[5], cached[6], cached[7], cached[8], cached[9]
		pre_synced = cached.synced
	else
		card_h, resources, pad, row_gap, hdr_h, hp_h, xp_h, res_h, res_cols = self:_computePlayerCardHeight(player, L)
	end
	res_cols = res_cols or ((#resources >= 4) and 2 or 1)
	syncCardWidth(L.player_card, L.portrait, L.levelup_btn, hasLevelupPoints(player))
	local card_x = L.player_card.x
	local card_y = L.player_card.y
	local card_w = L.player_card.w
	local inner_w = math.max(40, card_w - pad * 2)
	L.player_card.h = card_h
	if L.portrait then
		L.portrait.x = card_x
		L.portrait.y = card_y
		L.portrait.w = card_w
		L.portrait.h = card_h
	end
	if L.tl_rect then
		L.tl_rect.w = L.levelup_btn and L.levelup_btn.x + L.levelup_btn.w - card_x or card_w
		L.tl_rect.h = card_h
	end
	if L.is_sidebar then
		if not pre_synced then
			self:_syncLeftRailVerticalLayout(L, card_y + card_h)
		end
	else
		if self.places and self.places.party then
			self.places.party.y = card_y + card_h + (L.gap or 6)
		end
		if not pre_synced then
			self:_syncFloatingGamelogLayout(L, card_y + card_h)
		end
	end
	self._last_card_h = card_h

	if type(core) == "table" and core.display and core.display.drawQuad then
		core.display.drawQuad(card_x, card_y, card_w, card_h, 12, 16, 24, 185)
		-- Thin border
		core.display.drawQuad(card_x, card_y, card_w, 1, 95, 110, 140, 210)
		core.display.drawQuad(card_x, card_y + card_h - 1, card_w, 1, 95, 110, 140, 210)
		core.display.drawQuad(card_x, card_y, 1, card_h, 95, 110, 140, 210)
		core.display.drawQuad(card_x + card_w - 1, card_y, 1, card_h, 95, 110, 140, 210)
	elseif self._frames and self._frames.panel then
		UI:drawFrame(self._frames.panel, card_x, card_y, 0.14, 0.18, 0.26, 0.84, card_w, card_h)
	end

	local cy = card_y + pad
	local ix = card_x + pad

	-- Row 1: name + Lv.X + gold
	local raw_name = (player.getName and player:getName()) or player.name or ""
	raw_name = tostring(raw_name):gsub("#", "＃")
	local short_name = truncateUtf8(raw_name, 10, 24)
	local lv = math.floor(tonumber(player.level) or 1)
	local gold = math.floor(tonumber(player.money) or 0)
	local meta_str = isZhLocale() and ("Lv.%d 金币 %d"):format(lv, gold) or ("Lv.%d Gold %d"):format(lv, gold)
	local narrow = inner_w < (util.dp or identityDp)(154)
	if narrow and (res_cols == 2 or gold >= 1000) then
		meta_str = (isZhLocale() and "L%d 金%d" or "L%d %dg"):format(lv, gold)
	end
	local meta_w = math.floor(inner_w * (narrow and 0.57 or 0.50))
	local name_w = math.max(20, inner_w - meta_w - 4)
	local name_tex = self:_getCachedCardTex("name", short_name, name_w, hdr_h)
	local meta_tex = self:_getCachedCardTex("meta", meta_str)
	self:_drawCachedTexFit(name_tex, ix, cy, name_w, hdr_h, "left", 0.96, 0.97, 1.0, 1)
	self:_drawCachedTexFit(meta_tex, ix + name_w + 4, cy, meta_w, hdr_h, "right", 1.0, 0.88, 0.38, 1)
	cy = cy + hdr_h + row_gap

	-- Row 2: thin XP progress bar (above HP)
	local xp_ratio = 0
	if type(player.exp) == "number" and type(player.getExpChart) == "function" then
		local ok, need = pcall(player.getExpChart, player, lv + 1)
		if ok and type(need) == "number" and need > 0 then
			xp_ratio = util.bound(player.exp / need, 0, 1)
		end
	end
	self:_drawBar(ix, cy, inner_w, xp_h, xp_ratio, 235, 185, 50, 18, 22, 34, nil, nil)
	cy = cy + xp_h + row_gap

	-- Row 3: bold HP bar with shield overlay, negative-life dark red + die_at threshold, and effective per-turn regen
	local lm
	if self._in_display and self._frame_life_metrics and self._frame_life_metrics_player == player then
		lm = self._frame_life_metrics
	else
		lm = _M.computePlayerLifeBarMetrics(player)
		if self._in_display then
			self._frame_life_metrics = lm
			self._frame_life_metrics_player = player
		end
	end
	local hp_str = _M.formatPlayerLifeText(player, lm, inner_w)
	local hp_overlay = (lm.shield_ratio > 0 or lm.zero_tick_ratio) and {
		shield_ratio = lm.shield_ratio,
		zero_tick_ratio = lm.zero_tick_ratio,
		text_color = (lm.shield > 0) and { 1.0, 0.94, 0.62 } or nil,
	} or nil
	self:_drawBar(ix, cy, inner_w, hp_h, lm.life_ratio, lm.bar_color[1], lm.bar_color[2], lm.bar_color[3], 42, 14, 14, "hp", hp_str, hp_overlay)
	-- Batch 84: Low-HP threshold-crossing brief pulsing crimson border + compact non-blocking badge
	-- anchored strictly inside the player card's own bounds (zero overlap with map_effects/tr_rect).
	self._last_low_hp_badge_rect = nil
	local now_hp = nowMs()
	local low_hp_flash, low_hp_rem = self:isLowHpGuardFlashActive(now_hp, player)
	if low_hp_flash and type(core) == "table" and core.display and core.display.drawQuad then
		local dq = core.display.drawQuad
		local st_hp = self._low_hp_guard
		local elapsed = (st_hp and type(st_hp.triggered_at) == "number") and math.max(0, now_hp - st_hp.triggered_at) or 0
		local pulse = 0.5 + 0.5 * math.sin(elapsed * 0.020)
		local fade = math.min(1, (low_hp_rem or 0) * 3)
		local ba = math.floor((145 + 110 * pulse) * fade + 0.5)
		local bw = 2
		dq(ix - bw, cy - bw, inner_w + bw * 2, bw, 255, 42, 54, ba)
		dq(ix - bw, cy + hp_h, inner_w + bw * 2, bw, 255, 42, 54, ba)
		dq(ix - bw, cy, bw, hp_h, 255, 42, 54, ba)
		dq(ix + inner_w, cy, bw, hp_h, 255, 42, 54, ba)
		dq(ix, cy, inner_w, hp_h, 255, 55, 65, math.floor((35 + 45 * pulse) * fade + 0.5))

		local warn_str = isZhLocale() and "血量危急！" or "Low HP!"
		local warn_tex = self:_getCachedCardTex("low_hp_warn", warn_str)
		local dp_fn_hp = (util and util.dp) or identityDp
		local badge = _M.computeLowHpBadgeRect(L.player_card, L.safe, hdr_h, pad, warn_tex and warn_tex.w, dp_fn_hp)
		if badge then
			self._last_low_hp_badge_rect = badge
			dq(badge.x, badge.y, badge.w, badge.h, 96, 12, 18, math.floor(220 * fade + 0.5))
			local pba = math.floor((185 + 70 * pulse) * fade + 0.5)
			dq(badge.x, badge.y, badge.w, 1, 255, 70, 78, pba)
			dq(badge.x, badge.y + badge.h - 1, badge.w, 1, 255, 70, 78, pba)
			dq(badge.x, badge.y, 1, badge.h, 255, 70, 78, pba)
			dq(badge.x + badge.w - 1, badge.y, 1, badge.h, 255, 70, 78, pba)
			self:_drawCachedTexFit(warn_tex, badge.x + 4, badge.y, math.max(8, badge.w - 8), badge.h, "center", 1.0, 0.92, 0.78, fade)
		end
	end
	cy = cy + hp_h

	-- Row 4+: active resources (1-column full width for <= 3 resources; 2-column compact grid for >= 4)
	if res_cols == 2 and #resources > 0 then
		local dp_fn = (util and util.dp) or identityDp
		local col_gap = math.max(3, math.floor(dp_fn(4)))
		local left_w = math.max(24, math.floor((inner_w - col_gap) / 2))
		local right_w = math.max(24, inner_w - left_w - col_gap)
		local n_rows = math.ceil(#resources / 2)
		for r = 1, n_rows do
			cy = cy + row_gap
			local idx_l = (r - 1) * 2 + 1
			local res_l = resources[idx_l]
			if res_l then
				local c = res_l.color
				self:_drawBar(ix, cy, left_w, res_h, res_l.ratio, c[1], c[2], c[3], 18, 22, 30, "res_" .. res_l.id, (narrow and res_l.narrow_text) or res_l.compact_text or res_l.text)
			end
			local idx_r = idx_l + 1
			local res_r = resources[idx_r]
			if res_r then
				local c = res_r.color
				self:_drawBar(ix + left_w + col_gap, cy, right_w, res_h, res_r.ratio, c[1], c[2], c[3], 18, 22, 30, "res_" .. res_r.id, (narrow and res_r.narrow_text) or res_r.compact_text or res_r.text)
			end
			cy = cy + res_h
		end
	else
		for i = 1, #resources do
			cy = cy + row_gap
			local res = resources[i]
			local c = res.color
			self:_drawBar(ix, cy, inner_w, res_h, res.ratio, c[1], c[2], c[3], 18, 22, 30, "res_" .. res.id, res.text)
			cy = cy + res_h
		end
	end
	if self._turn_order then
		local tex = self:_getCachedCardTex("turn_order", self._turn_order)
		self:_drawCachedTexFit(tex, ix, cy + row_gap, card_w - pad * 2, hdr_h, "left", 0.55, 0.9, 1, 1)
		cy = cy + row_gap + hdr_h
	end
	if self._show_clock then
		local tex = self:_getCachedCardTex("wall_clock", self._clock_text)
		self:_drawCachedTexFit(tex, ix, cy + row_gap, card_w - pad * 2, hdr_h, "left", 1, 1, 1, 1)
	end
end

-- M3: Keep floating-mode combat log strictly below dynamic player card and above bl_rect.
function _M:_syncFloatingGamelogLayout(L, card_bottom_y)
	if not (L and not L.is_sidebar) then return end
	local gap = L.gap or 6
	local log_font_h = L.log_font_h or (self.logdisplay and self.logdisplay.font_h) or self.init_font_h or 16
	local log_lines = L.floating_log_lines or (L.is_tablet_canvas and 6 or 3)
	local log_pad = L.floating_log_pad or (L.is_tablet_canvas and 10 or 8)
	local min_log_h = log_font_h + 4
	local log_min_y = card_bottom_y + gap
	if game and game.party and game.party.m_list and #game.party.m_list >= 2 then
		log_min_y = log_min_y + math.ceil(43 * (L.pf_scale or 1)) + gap
	end
	local log_max_y = (L.bl_rect and (L.bl_rect.y - gap))
		or ((L.safe and (L.safe.y + L.safe.h)) or 600)
	local info = L.targeting and self:isTargeting() and L.targeting.info_rect
	if info and L.places and L.places.gamelog and info.x < L.places.gamelog.x + L.places.gamelog.w and info.x + info.w > L.places.gamelog.x then
		log_max_y = math.min(log_max_y, info.y - gap)
	end
	local avail_h = log_max_y - log_min_y
	local new_h, new_y, new_a
	if avail_h >= min_log_h then
		new_h = math.min(log_font_h * log_lines + log_pad, avail_h)
		new_y = math.max(log_min_y, log_max_y - new_h)
		new_a = 1
	else
		new_h = 0
		new_y = (L.safe and (L.safe.y + L.safe.h)) or 9999
		new_a = 0
	end

	local targets = {}
	if type(L.log_rect) == "table" then targets[#targets + 1] = L.log_rect end
	if L.places and type(L.places.gamelog) == "table" and L.places.gamelog ~= L.log_rect then
		targets[#targets + 1] = L.places.gamelog
	end
	if self.places and type(self.places.gamelog) == "table"
		and self.places.gamelog ~= L.log_rect
		and (not L.places or self.places.gamelog ~= L.places.gamelog) then
		targets[#targets + 1] = self.places.gamelog
	end

	local resized = false
	local resize_w, resize_h = nil, nil
	for i = 1, #targets do
		local gl = targets[i]
		if gl.h ~= new_h then resized = true end
		gl.y = new_y
		gl.h = new_h
		gl.a = new_a
		if not resize_w and gl.w and gl.w > 0 then
			resize_w, resize_h = gl.w, new_h
		end
	end
	if resized and resize_w and resize_h and resize_h > 0 and self.logdisplay and self.logdisplay.resize then
		self.logdisplay:resize(0, 0, resize_w, resize_h)
	end
end

--- Compute live fade value (0..1) for a LogDisplay dlist entry.
local function computeLogEntryFade(log, entry, now)
	if not entry then return 0 end
	local fade = 1
	if entry.faded ~= nil then
		fade = entry.faded
	end
	if log and log.fading and log.fading > 0 and entry.date and now then
		local dt = now - entry.date
		local live
		if dt < log.fading * 1000 then live = 1
		elseif dt < log.fading * 2000 then live = (log.fading * 2000 - dt) / (log.fading * 1000)
		else live = 0 end
		if entry.faded == nil or live < fade then fade = live end
	end
	return fade
end

--- Return whether a local-Y tap on a Floating-mode LogDisplay hits a visible (non-faded) line.
function _M.isFloatingLogTapVisible(log, local_by, now)
	if not (log and type(log.dlist) == "table" and #log.dlist > 0) then return false end
	now = now or nowMs()
	local fh = log.fh or 16
	local off_y = (log.mouse and log.mouse.delegate_offset_y) or 0
	for i = 1, #log.dlist do
		local entry = log.dlist[i]
		if entry and entry.dh then
			local top = entry.dh - off_y
			local eh = entry.row_h or fh
			if local_by >= top and local_by < top + eh then
				return computeLogEntryFade(log, entry, now) > 0.05
			end
		end
	end
	return false
end

local function computeVisibleFloatingLogBounds(log, now)
	if not (log and type(log.dlist) == "table" and #log.dlist > 0) then
		return nil, nil, 0
	end
	now = now or nowMs()
	local fh = log.fh or 16
	local min_y, max_y, max_alpha = nil, nil, 0
	for i = 1, #log.dlist do
		local entry = log.dlist[i]
		if entry and entry.dh then
			local a = computeLogEntryFade(log, entry, now)
			if a > 0.05 then
				local eh = entry.row_h or fh
				if not min_y or entry.dh < min_y then min_y = entry.dh end
				if not max_y or (entry.dh + eh) > max_y then max_y = entry.dh + eh end
				if a > max_alpha then max_alpha = a end
			end
		end
	end
	return min_y, max_y, max_alpha
end

function _M:displayGameLog(scale, bx, by)
	-- Minimalist draws the map (including rotating cursors and arrows) just
	-- before the log. Mask both rails here even when the log itself is hidden.
	if self.layout and self.layout.is_sidebar and game and game.target and (game.target.active or self:isTargeting()) then
		self:_drawSidebarBackdrop(self.layout, bx, by, 255)
	end
	local gl = self.places and self.places.gamelog
	if gl and ((gl.a ~= nil and gl.a <= 0) or (gl.h ~= nil and gl.h <= 1)) then
		if game and game.mouse and game.mouse.unregisterZone then
			game.mouse:unregisterZone("gamelog")
		end
		return
	end
	local L = self.layout
	local log = self.logdisplay
	-- P0-7: In Sidebar mode, disable fade-out (fading=0 keeps lines permanently legible without triggering scrollbar);
	-- in Floating mode, restore normal fade-out so stale lines clear cleanly.
	if log then
		if L and L.is_sidebar then
			if log.fading ~= 0 then
				log.fading = 0
			end
		elseif L and not L.is_sidebar then
			local want_fade = (type(config) == "table" and type(config.settings) == "table"
				and type(config.settings.tome) == "table" and config.settings.tome.log_fade) or 3
			if log.fading == 0 then
				log.fading = want_fade
			end
		end
	end

	-- Draw subtle backdrop behind visible Floating log lines (both tablet and phone) for legibility over snow/lava.
	-- Minimalist:display() already calls glTranslate(gamelog.x, gamelog.y, 0) before displayGameLog(), so quads
	-- must be drawn in local gamelog coordinates (origin (0, 0) == screen (gx, gy)).
	local floating_vis_computed = false
	local vis_top, vis_bot, vis_alpha = nil, nil, 0
	if L and not L.is_sidebar then
		vis_top, vis_bot, vis_alpha = computeVisibleFloatingLogBounds(log, nowMs())
		floating_vis_computed = true
	end
	if L and not L.is_sidebar and gl and gl.w and gl.h and gl.w > 1 and gl.h > 1 then
		local dq = type(core) == "table" and core.display and core.display.drawQuad
		if dq then
			local safe = L.safe
			local gx = bx or gl.x or 0
			local gy = by or gl.y or 0
			if L.is_tablet_canvas then
				local bx_q = -4
				local by_q = -3
				local bw_q = math.floor(gl.w + 8)
				local bh_q = math.floor(gl.h + 6)
				if safe then
					local min_x, min_y = safe.x - gx, safe.y - gy
					local max_x, max_y = (safe.x + safe.w) - gx, (safe.y + safe.h) - gy
					if bx_q < min_x then bw_q = bw_q - (min_x - bx_q); bx_q = min_x end
					if by_q < min_y then bh_q = bh_q - (min_y - by_q); by_q = min_y end
					if bx_q + bw_q > max_x then bw_q = max_x - bx_q end
					if by_q + bh_q > max_y then bh_q = max_y - by_q end
				end
				if bw_q > 2 and bh_q > 2 then
					dq(bx_q, by_q, bw_q, bh_q, 10, 12, 16, 148)
					dq(bx_q, by_q, bw_q, 1, 75, 90, 118, 130)
					dq(bx_q, by_q + bh_q - 1, bw_q, 1, 75, 90, 118, 130)
					dq(bx_q, by_q, 1, bh_q, 75, 90, 118, 130)
					dq(bx_q + bw_q - 1, by_q, 1, bh_q, 75, 90, 118, 130)
				end
			elseif vis_top and vis_bot and vis_alpha > 0.05 then
				local bx_q = -3
				local by_q = math.floor(vis_top - 2)
				local bw_q = math.floor(gl.w + 6)
				local bh_q = math.floor((vis_bot - vis_top) + 4)
				if safe then
					local min_x, min_y = safe.x - gx, safe.y - gy
					local max_x, max_y = (safe.x + safe.w) - gx, (safe.y + safe.h) - gy
					if bx_q < min_x then bw_q = bw_q - (min_x - bx_q); bx_q = min_x end
					if by_q < min_y then bh_q = bh_q - (min_y - by_q); by_q = min_y end
					if bx_q + bw_q > max_x then bw_q = max_x - bx_q end
					if by_q + bh_q > max_y then bh_q = max_y - by_q end
				end
				if bw_q > 2 and bh_q > 2 then
					dq(bx_q, by_q, bw_q, bh_q, 10, 12, 16, math.floor(128 * vis_alpha + 0.5))
				end
			end
		end
	end

	local log_was_changed = (log and log.changed) and true or false
	Minimalist.displayGameLog(self, scale, bx, by)

	-- P0-7: In Floating mode, let faded/empty combat log areas pass touches & clicks through to playmap!
	if L and not L.is_sidebar and game and game.mouse then
		if not floating_vis_computed or log_was_changed then
			vis_top, vis_bot, vis_alpha = computeVisibleFloatingLogBounds(log, nowMs())
		end
		if not (vis_top and vis_bot and vis_alpha > 0.05) then
			if game.mouse.unregisterZone then
				game.mouse:unregisterZone("gamelog")
			end
		elseif game.mouse.getZone then
			local gz = game.mouse:getZone("gamelog")
			if gz then
				local gx = bx or (gl and gl.x) or 0
				local gy = by or (gl and gl.y) or 0
				local s = scale or 1
				local vis_h = math.max(1, vis_bot - vis_top)
				if game.mouse.updateZone then
					game.mouse:updateZone("gamelog", gx, gy + vis_top * s, (log and log.w) or (gl and gl.w) or 1, vis_h, nil, s)
				end
				gz._mobile_vis_top = vis_top
				gz._mobile_log_gy = gy
				gz._mobile_log_scale = s
				if not gz._mobile_floating_wrapped then
					local orig_fct = gz.fct
					gz._mobile_floating_wrapped = true
					gz.is_active = function()
						if self.layout and self.layout.is_sidebar then return true end
						local vt, vb, va = computeVisibleFloatingLogBounds(self.logdisplay, nowMs())
						return (vt ~= nil and vb ~= nil and va > 0.05)
					end
					gz.fct = function(button, mx, my, xrel, yrel, lbx, lby, event)
						local adj_lby = lby
						if self.layout and not self.layout.is_sidebar then
							local base_gy = gz._mobile_log_gy or ((self.places and self.places.gamelog and self.places.gamelog.y) or 0)
							local zs = gz._mobile_log_scale or 1
							local ly = ((my or 0) - base_gy) / math.max(0.01, zs)
							if not _M.isFloatingLogTapVisible(self.logdisplay, ly, nowMs()) then
								return false
							end
							if type(adj_lby) == "number" then
								adj_lby = adj_lby + (gz._mobile_vis_top or 0)
							end
						end
						if orig_fct then
							return orig_fct(button, mx, my, xrel, yrel, lbx, adj_lby, event)
						end
					end
				end
			end
		end
	elseif L and L.is_sidebar and game and game.mouse and game.mouse.getZone then
		local gz = game.mouse:getZone("gamelog")
		if gz then
			gz._mobile_vis_top = 0
		end
	end
end

function _M:displayChatLog()
	-- Hidden on Mobile to preserve viewport space
end

function _M:buffOrientStep(orient, bx, by, scale, x, y, w, h, next)
	local L = self.layout
	if L and L.is_sidebar and L.buffs_rect and (orient == "down" or orient == "up") then
		x = x + w
		if (x + w) * scale > L.buffs_rect.w + 1 or next then
			x = 0
			y = y + h * (orient == "down" and 1 or -1)
		end
		return x, y
	end
	return Minimalist.buffOrientStep(self, orient, bx, by, scale, x, y, w, h, next)
end

function _M:_unregisterAllPartyZones()
	local m = game and game.mouse
	if not (m and m.unregisterZone) then return end
	if type(self.party) == "table" then
		for _, d in pairs(self.party) do
			if type(d) == "table" and d[2] then m:unregisterZone(d[2]) end
		end
	end
	if game and game.party and type(game.party.m_list) == "table" then
		for i = 1, #game.party.m_list do
			local a = game.party.m_list[i]
			if a and a.uid then m:unregisterZone("party" .. a.uid) end
		end
	end
end

function _M:partyOrientStep(orient, bx, by, scale, x, y, w, h)
	local L = self.layout
	if L and L.is_sidebar and L.party_rect and (orient == "down" or orient == "up") then
		x = x + w
		if (x + w) * scale > L.party_rect.w + 1 then
			x = 0
			y = y + h
		end
		return x, y
	end
	return Minimalist.partyOrientStep(self, orient, bx, by, scale, x, y, w, h)
end

local function findNamedMouseZone(m, zname)
	if not (m and zname) then return nil end
	if type(m.getZone) == "function" then
		return m:getZone(zname)
	end
	if type(m.areas_name) == "table" and m.areas_name[zname] then
		return m.areas_name[zname]
	end
	if type(m.areas) == "table" then
		for i = 1, #m.areas do
			local z = m.areas[i]
			if z and z.name == zname then return z end
		end
	end
	return nil
end

local function runMobilePartyLongPress(zone)
	local a = zone and zone._m_party_actor
	local party = game and game.party
	if not (a and not a.dead and party) then return end
	if zone._m_party_owner and zone._m_party_owner ~= party then return end
	if party.hasMember and not party:hasMember(a) then return end
	if party.members and not party.members[a] then return end
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog and Dialog.listPopup) then return end
	local def = (party.members and party.members[a]) or zone._m_party_def
	if util and util.haptic then util.haptic(2) end
	local actions = {}
	local can_order
	if type(party.canOrder) == "function" then
		can_order = party:canOrder(a, false) and true or false
	else
		can_order = (def and def.orders) and true or false
	end
	if can_order and type(party.giveOrders) == "function" then
		actions[#actions + 1] = {
			name = mobileLabel("Give Orders", "下达指令"),
			action = "orders",
		}
	end
	actions[#actions + 1] = {
		name = mobileLabel("Inspect", "查看属性"),
		action = "inspect",
	}
	local can_control
	if type(party.canControl) == "function" then
		can_control = party:canControl(a, false) and true or false
	else
		can_control = (def and def.control == "full") and true or false
	end
	if can_control and a ~= game.player and type(party.setPlayer) == "function" then
		actions[#actions + 1] = {
			name = mobileLabel("Take Control", "切换控制"),
			action = "control",
		}
	end
	local aname = (a.getName and a:getName())
		or (type(a.name) == "string" and _t and _t(a.name, "entity name"))
		or a.name or tostring(a.uid)
	Dialog:listPopup(
		aname,
		mobileLabel("Choose party member action:", "选择队友操作："),
		actions, 320, 260,
		function(sel)
			if not sel or a.dead or party ~= (game and game.party) or (party.members and not party.members[a]) then return end
			if sel.action == "orders" and party.giveOrders and (not party.canOrder or party:canOrder(a, false)) then
				party:giveOrders(a)
			elseif sel.action == "inspect" then
				local ok_cs, CS = pcall(require, "mod.dialogs.CharacterSheet")
				if ok_cs and CS and CS.new and game and game.registerDialog then
					game:registerDialog(CS.new(a))
				end
			elseif sel.action == "control" and party.setPlayer and (not party.canControl or party:canControl(a, false)) then
				party:setPlayer(a)
			end
		end
	)
end

function _M:_attachMobilePartyLongPressZones()
	local m = game and game.mouse
	local party = game and game.party
	if not (m and party and type(party.m_list) == "table") then return end
	local party_cache = self.party
	local m_list = party.m_list
	local members = party.members

	for i = 1, #m_list do
		local a = m_list[i]
		if a and a.uid and not a.dead then
			local entry = party_cache and party_cache[a]
			local zname = (entry and entry[2]) or ("party" .. a.uid)
			local z = findNamedMouseZone(m, zname)
			if z and (not z.on_long_press or z.on_long_press == z._m_party_long_press) then
				z._m_party_actor = a
				z._m_party_owner = party
				z._m_party_def = members and members[a] or nil
				if not z._m_party_long_press then
					z._m_party_long_press = function()
						return runMobilePartyLongPress(z)
					end
				end
				z.on_long_press = z._m_party_long_press
			end
		end
	end
end

-- Portrait closures are rebuilt when the player changes. Keep only the
-- current font/style generation and at most 128 countdown textures per HUD.
function _M:_partyTimerLabel(text)
	local c = self._party_labels
	local label = c and c.entries[text]
	if label then return label end
	local font, white = c and c.font or self.buff_font_small, c or colors.WHITE
	local fw, fh = font:size(text)
	label = font:draw(text, fw, white.r, white.g, white.b, true)[1]
	label.fw, label.fh = fw, fh
	if not c then return label end
	local slot = c.next
	if c.order[slot] then c.entries[c.order[slot]] = nil end
	c.order[slot], c.entries[text] = text, label
	c.next = slot % 128 + 1
	return label
end

function _M:displayParty(scale, bx, by)
	local c = self._party_labels
	local settings = config and config.settings or {}
	local white = colors and colors.WHITE or {}
	local hud = self.layout and self.layout.hud_scale
	local w, h = game and game.w, game and game.h
	if not c or c.w ~= w or c.h ~= h or c.font ~= self.buff_font_small or c.layout ~= self.layout or c.scale ~= scale
		or c.hud ~= hud or c.mobile_scale ~= settings.mobile_hud_scale or c.zoom ~= settings.screen_zoom
		or c.locale ~= settings.locale or c.font_scale ~= settings.font_scale or c.palette ~= colors
		or c.white ~= white or c.r ~= white.r or c.g ~= white.g or c.b ~= white.b then
		self._party_labels = {entries={}, order={}, next=1, w=w, h=h, font=self.buff_font_small, layout=self.layout,
			scale=scale, hud=hud, mobile_scale=settings.mobile_hud_scale, zoom=settings.screen_zoom,
			locale=settings.locale, font_scale=settings.font_scale, palette=colors, white=white,
			r=white.r, g=white.g, b=white.b}
	end
	local L = self.layout
	if L and L.is_sidebar and L.party_rect then
		if L.party_rect.h <= 0 or (self.places and self.places.party and self.places.party.a == 0) then
			self:_unregisterAllPartyZones()
			return
		end
		self._party_max_local_y = L.party_rect.h / math.max(0.1, scale or 1)
		Minimalist.displayParty(self, scale, bx, by)
		self._party_max_local_y = nil
		self:_attachMobilePartyLongPressZones()
		return
	end
	self._party_max_local_y = nil
	if L and L.bl_rect and by then
		-- A mirrored party can wrap after only a few portraits.
		local bottom = L.bl_rect.y
		local log = L.places and L.places.gamelog
		if log and log.h > 1 and log.a ~= 0 then bottom = math.min(bottom, log.y) end
		self._party_max_local_y = math.max(0, bottom - by - L.gap) / math.max(0.1, scale or 1)
	end
	local ret = Minimalist.displayParty(self, scale, bx, by)
	self._party_max_local_y = nil
	self:_attachMobilePartyLongPressZones()
	return ret
end

function _M:_unregisterSustainBuffZones()
	local m = game and game.mouse
	if not (m and m.unregisterZone) then return end
	if type(self._active_sustain_buff_zones) == "table" then
		for zname in pairs(self._active_sustain_buff_zones) do
			m:unregisterZone(zname)
		end
		self._active_sustain_buff_zones = {}
	end
	if type(self.pbuff) == "table" then
		for _, d in pairs(self.pbuff) do
			if type(d) == "table" and d[2] then m:unregisterZone(d[2]) end
		end
	end
	local player = game and game.player
	if player and type(player.sustain_talents) == "table" then
		for tid, act in pairs(player.sustain_talents) do
			if act then m:unregisterZone("pbuff" .. tid) end
		end
	end
	m:unregisterZone("mobile_buff_overflow_sustain")
end

function _M:_unregisterTempBuffZones()
	local m = game and game.mouse
	if not (m and m.unregisterZone) then return end
	if type(self._active_temp_buff_zones) == "table" then
		for zname in pairs(self._active_temp_buff_zones) do
			m:unregisterZone(zname)
		end
		self._active_temp_buff_zones = {}
	end
	if type(self.tbuff) == "table" then
		for _, d in pairs(self.tbuff) do
			if type(d) == "table" and d[2] then m:unregisterZone(d[2]) end
		end
	end
	local player = game and game.player
	if player and type(player.tmp) == "table" then
		for eff_id in pairs(player.tmp) do
			m:unregisterZone("tbuff" .. eff_id)
		end
	end
	m:unregisterZone("mobile_buff_overflow_temp")
end

function _M:_unregisterAllBuffZones()
	self:_unregisterSustainBuffZones()
	self:_unregisterTempBuffZones()
end

function _M:_syncLeftRailVerticalLayout(L, card_bottom_y)
	if not (L and L.is_sidebar and L.buffs_rect and self.places) then return end
	local gap = L.gap or 6
	local lx = L.buffs_rect.x
	local lw = L.buffs_rect.w
	local mid_top = card_bottom_y + gap
	local mid_bot = (L.bl_rect and L.bl_rect.y or (L.safe.y + L.safe.h)) - gap
	local log_font_h = (self.logdisplay and self.logdisplay.fh) or L.log_font_h or self.init_font_h or 20
	local has_party = (game and game.party and game.party.m_list and #game.party.m_list >= 2) or false
	local party_row_h = (L.party_rect and L.party_rect.row_h) or math.max(24, math.ceil(43 * (L.pf_scale or 0.75)))
	local party_h = (has_party and (mid_bot - mid_top) >= party_row_h) and party_row_h or 0
	if L.party_rect then
		L.party_rect.y = mid_top
		L.party_rect.h = party_h
	end
	if self.places.party then
		self.places.party.y = mid_top
		self.places.party.a = (party_h > 0) and 1 or 0
	end
	if party_h <= 0 then
		self:_unregisterAllPartyZones()
	end

	local after_party_y = (party_h > 0) and (mid_top + party_h + gap) or mid_top
	local buffs_avail_h = math.max(0, mid_bot - after_party_y)
	local row_h = L.buffs_rect.icon_px or 26
	local log_min_reserve = log_font_h * 2 + gap + 8
	local max_rows = math.max(0, math.min(3, math.floor((buffs_avail_h - log_min_reserve) / row_h)))
	-- Left rail buffs_rect is dedicated to active sustain_talents (temporary effects live on map_effects_rect).
	-- Reclaim all unused sustain rows (0..3) so combat log gets maximum space when fewer sustains are active.
	local used_rows = max_rows
	local player = game and game.player
	if player and type(player.sustain_talents) == "table" then
		local active_sustains = 0
		for _, act in pairs(player.sustain_talents) do
			if act then active_sustains = active_sustains + 1 end
		end
		local buff_cols = math.max(1, math.floor(lw / math.max(1, row_h)))
		local rows_needed = (active_sustains == 0) and 0 or math.ceil(active_sustains / buff_cols)
		used_rows = math.min(max_rows, rows_needed)
	end
	local buffs_h = used_rows * row_h
	L.buffs_rect.y = after_party_y
	L.buffs_rect.h = buffs_h
	L.buffs_rect.max_rows = used_rows
	if self.places.buffs then
		self.places.buffs.y = after_party_y
		self.places.buffs.a = (buffs_h > 0) and 1 or 0
	end
	if buffs_h <= 0 then
		self:_unregisterSustainBuffZones()
	end

	local log_top = (buffs_h > 0) and (after_party_y + buffs_h + gap) or after_party_y
	local offscreen_y = L.safe and (L.safe.y + L.safe.h) or 9999
	local log_y, log_w, log_h = sidebarLogBounds(log_top, mid_bot, lw, log_font_h, offscreen_y)
	if self.places.gamelog then
		local gl = self.places.gamelog
		local resized = (gl.w ~= log_w or gl.h ~= log_h)
		gl.x = lx
		gl.y = log_y
		gl.w = log_w
		gl.h = log_h
		gl.a = (log_h > 1) and 1 or 0
		if resized and self.logdisplay and self.logdisplay.resize then
			self.logdisplay:resize(0, 0, gl.w, gl.h)
		end
	end

end

function _M:_confirmCancelTempEffect(player, eff_id, eff_name, on_removed, expected)
	if not (player and eff_id) then return end
	if player ~= (game and game.player) or player.dead then return end
	if player.hasEffect and not player:hasEffect(eff_id) then return end
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog and Dialog.yesnoPopup) then return end
	local instance = player.tmp and player.tmp[eff_id]
	if expected and expected ~= instance then return end
	local title = tostring(eff_name or eff_id)
	Dialog:yesnoPopup(title, ("Really cancel %s?"):tformat(title), function(ret)
		if ret and player == (game and game.player) and not player.dead
			and player.hasEffect and player:hasEffect(eff_id) and player.removeEffect
			and (not instance or player.tmp[eff_id] == instance) then
			player:removeEffect(eff_id)
			if type(on_removed) == "function" then on_removed() end
		end
	end)
end

function _M:_formatTempEffectDetail(player, eff_id, e, p)
	local ename = tostring((e and e.desc) or eff_id)
	if e and type(e.display_desc) == "function" then
		local ok_n, dn = pcall(e.display_desc, self, p)
		if ok_n and dn then ename = tostring(dn) end
	end
	local dur = (type(p) == "table" and p.dur) and (" (" .. tostring(p.dur) .. ")") or ""
	local long_desc = ""
	if e and type(e.long_desc) == "function" then
		local ok_d, dtxt = pcall(e.long_desc, player, p)
		if ok_d and dtxt then long_desc = tostring(dtxt) end
	elseif e and e.long_desc then
		long_desc = tostring(e.long_desc)
	end
	return ename, ename .. dur, (long_desc ~= "" and long_desc or ename)
end

local function finishMobileZoneChain(zone, depth_key, prev_depth, ok, ...)
	zone[depth_key] = prev_depth
	if not ok then error((...), 0) end
	return ...
end

local function clearMobileZoneChain(chain)
	if not chain then return end
	for i = #chain, 1, -1 do
		chain[i] = nil
	end
end

local function pushMobileZoneHandler(chain, fn, wrapper)
	if type(fn) ~= "function" or fn == wrapper then return end
	if chain[#chain] == fn then return end
	for i = #chain, 1, -1 do
		if chain[i] == fn then
			table.remove(chain, i)
			break
		end
	end
	chain[#chain + 1] = fn
end

function _M:_attachMobileTempEffectZone(player, eff_id, e, p, allow_remove, base_fct)
	local m = game and game.mouse
	local zone = findNamedMouseZone(m, "tbuff" .. eff_id)
	if not zone then return end

	local pending_base = base_fct or zone._m_pending_base_fct
	zone._m_pending_base_fct = nil

	if not zone._m_fct_chain then zone._m_fct_chain = {} end
	if not zone._m_press_chain then zone._m_press_chain = {} end
	if zone._m_fct_depth == nil then
		if type(pending_base) == "function" and pending_base ~= zone._m_wrapped_fct then
			zone._m_base_fct = pending_base
		end
		if zone.fct == nil then
			if zone._m_wrapped_fct ~= nil then
				zone._m_base_fct = nil
				clearMobileZoneChain(zone._m_fct_chain)
			end
		elseif zone.fct ~= zone._m_wrapped_fct and zone.fct ~= zone._m_base_fct then
			if zone._m_wrapped_fct == nil and zone._m_base_fct == nil then
				zone._m_base_fct = zone.fct
			else
				pushMobileZoneHandler(zone._m_fct_chain, zone.fct, zone._m_wrapped_fct)
			end
		end
	end
	if zone._m_press_depth == nil then
		if zone.on_press == nil then
			if zone._m_on_press ~= nil then
				clearMobileZoneChain(zone._m_press_chain)
			end
		elseif zone.on_press ~= zone._m_on_press then
			pushMobileZoneHandler(zone._m_press_chain, zone.on_press, zone._m_on_press)
		end
	end
	-- Keep capture identity per effect application so duration/charge refreshes
	-- preserve an in-flight long press while a replaced application cancels it.
	local same_app = zone._m_p == p and zone._m_player == player and zone._m_eff_id == eff_id
		and zone._m_e == e and zone._m_allow_remove == allow_remove and zone._m_uiset == self
	local capture = (same_app and zone._m_capture) or {}
	zone._m_capture = capture
	zone._m_uiset = self
	zone._m_player = player
	zone._m_eff_id = eff_id
	zone._m_e = e
	zone._m_p = p
	zone._m_allow_remove = allow_remove
	local meta = zone._mobile_effect
	if not meta then
		meta = {}
		zone._mobile_effect = meta
	end
	meta.base = zone._m_base_fct
	meta.capture = capture
	if not zone._m_wrapped_fct then
		zone._m_wrapped_fct = function(button, mx, my, xrel, yrel, bx, by, event, ...)
			local chain = zone._m_fct_chain
			local prev_depth = zone._m_fct_depth
			if prev_depth ~= nil then
				if prev_depth >= 1 then
					local nxt = chain[prev_depth]
					if nxt and nxt ~= zone._m_wrapped_fct then
						zone._m_fct_depth = prev_depth - 1
						return finishMobileZoneChain(zone, "_m_fct_depth", prev_depth, pcall(nxt, button, mx, my, xrel, yrel, bx, by, event, ...))
					end
				elseif prev_depth == 0 then
					local base = zone._m_base_fct
					if base and base ~= zone._m_wrapped_fct then
						zone._m_fct_depth = -1
						return finishMobileZoneChain(zone, "_m_fct_depth", prev_depth, pcall(base, button, mx, my, xrel, yrel, bx, by, event, ...))
					end
				end
				return
			end
			if event == "button" or event == "out" then
				zone._m_press_eff_id = nil
			end
			local u = zone._m_uiset
			local pl = zone._m_player
			local eid = zone._m_eff_id
			local ef = zone._m_e
			local ep = zone._m_p
			local allow = zone._m_allow_remove
			if event == "button" and button == "left" and not xrel and not yrel then
				if pl ~= (game and game.player) or pl.dead then return true end
				if type(pl.tmp) == "table" and ep ~= nil and pl.tmp[eid] ~= ep then return true end
				local cur_p = (type(pl.tmp) == "table") and pl.tmp[eid] or ep
				if pl.hasEffect and not pl:hasEffect(eid) then return true end
				local ename, title, desc = u:_formatTempEffectDetail(pl, eid, ef, cur_p)
				local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
				if ok_dlg and Dialog then
					local pw = math.min(500, math.max(260, math.floor(((game and game.w) or 800) * 0.65)))
					if allow and Dialog.yesnoLongPopup then
						Dialog:yesnoLongPopup(title, desc, pw, function(ret)
							if ret then
								u:_confirmCancelTempEffect(pl, eid, ename, nil, cur_p)
							end
						end, mobileLabel("Cancel Effect", "取消效果"), mobileLabel("Close", "关闭"))
					elseif Dialog.simpleLongPopup then
						Dialog:simpleLongPopup(title, desc, pw)
					elseif Dialog.simplePopup then
						Dialog:simplePopup(title, desc)
					end
					return true
				end
			end
			local n = #chain
			if n >= 1 then
				local top = chain[n]
				if top and top ~= zone._m_wrapped_fct then
					zone._m_fct_depth = n - 1
					return finishMobileZoneChain(zone, "_m_fct_depth", nil, pcall(top, button, mx, my, xrel, yrel, bx, by, event, ...))
				end
			else
				local base = zone._m_base_fct
				if base and base ~= zone._m_wrapped_fct then
					zone._m_fct_depth = -1
					return finishMobileZoneChain(zone, "_m_fct_depth", nil, pcall(base, button, mx, my, xrel, yrel, bx, by, event, ...))
				end
			end
		end
		zone._m_on_press = function(pressed, ...)
			local chain = zone._m_press_chain
			local prev_depth = zone._m_press_depth
			if prev_depth ~= nil then
				if prev_depth >= 1 then
					local nxt = chain[prev_depth]
					if nxt and nxt ~= zone._m_on_press then
						zone._m_press_depth = prev_depth - 1
						return finishMobileZoneChain(zone, "_m_press_depth", prev_depth, pcall(nxt, pressed, ...))
					end
				end
				return
			end
			-- TouchManager invokes on_press(false, ...) BEFORE on_long_press(...),
			-- so snapshot _m_press_eff_id on press-down and preserve it until
			-- on_long_press or a tap/out event consumes it.
			if pressed then
				zone._m_press_eff_id = zone._m_eff_id
			end
			local n = #chain
			if n >= 1 then
				local top = chain[n]
				if top and top ~= zone._m_on_press then
					zone._m_press_depth = n - 1
					return finishMobileZoneChain(zone, "_m_press_depth", nil, pcall(top, pressed, ...))
				end
			end
		end
		zone._m_long_press = function()
			local press_eid = zone._m_press_eff_id
			zone._m_press_eff_id = nil
			if press_eid ~= nil and zone._m_eff_id ~= press_eid then return end
			local u = zone._m_uiset
			local pl = zone._m_player
			local eid = zone._m_eff_id
			local ef = zone._m_e
			local ep = zone._m_p
			if not zone._m_allow_remove then return end
			if pl ~= (game and game.player) or pl.dead then return end
			if type(pl.tmp) == "table" and ep ~= nil and pl.tmp[eid] ~= ep then return end
			if pl.hasEffect and not pl:hasEffect(eid) then return end
			local cur_p = (type(pl.tmp) == "table") and pl.tmp[eid] or ep
			local ename = u:_formatTempEffectDetail(pl, eid, ef, cur_p)
			if util and util.haptic then util.haptic(2) end
			u:_confirmCancelTempEffect(pl, eid, ename, nil, cur_p)
		end
	end
	zone.fct = zone._m_wrapped_fct
	zone.capture_key = capture
	zone.pinchable = false
	zone.allow_down = false
	zone.touch_drag = false
	zone.on_press = zone._m_on_press
	if not zone.on_long_press or zone.on_long_press == zone._m_long_press then
		zone.on_long_press = zone._m_long_press
	end
end

function _M:handleEffect(player, eff_id, e, p, x, y, hs, bx, by, is_first, scale, allow_remove)
	if self._buffs_max_local_y and (y + hs) > self._buffs_max_local_y + 1 then
		if game and game.mouse and game.mouse.unregisterZone then
			game.mouse:unregisterZone("tbuff" .. eff_id)
		end
		return
	end
	local ret = Minimalist.handleEffect(self, player, eff_id, e, p, x, y, hs, bx, by, is_first, scale, allow_remove)
	local z = findNamedMouseZone(game and game.mouse, "tbuff" .. eff_id)
	self:_attachMobileTempEffectZone(player, eff_id, e, p, allow_remove, z and z.fct or nil)
	return ret
end

function _M:openMobileSustainDetailDialog(player, tid, t, displayName, on_after_deactivate)
	if not (player and tid) then return end
	if player ~= (game and game.player) or player.dead then return end
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog) then return end
	local t_def = t or (player.getTalentFromId and player:getTalentFromId(tid))
	local tname = tostring(displayName or (t_def and t_def.name) or tid)
	local desc = tname
	if t_def and player.getTalentFullDescription then
		local ok_d, td = pcall(player.getTalentFullDescription, player, t_def)
		if ok_d and td then desc = tostring(td) end
	end
	local sw = (game and game.w) or 800
	local detail_w = math.min(500, math.max(260, math.floor(sw * 0.65)))
	local can_deact = not (t_def and t_def.cant_deactivate)
	if can_deact and Dialog.yesnoLongPopup then
		Dialog:yesnoLongPopup(tname, desc, detail_w, function(ret)
			if ret and Dialog.yesnoPopup then
				Dialog:yesnoPopup(tname, mobileLabel("Deactivate %s?", "确认关闭持续技能 %s？"):format(tname), function(ok)
					if not ok then return end
					if player ~= (game and game.player) or player.dead then return end
					local cur_t = player.getTalentFromId and player:getTalentFromId(tid) or nil
					if cur_t and cur_t.cant_deactivate then return end
					if player.isTalentActive and player:isTalentActive(tid) and player.useTalent then
						player:useTalent(tid)
						if not (type(player.sustain_talents) == "table" and player.sustain_talents[tid]) then
							self:recordCompletedIntentionalSustainOff(player, tid)
						end
						if type(on_after_deactivate) == "function"
							and player == (game and game.player) and not player.dead
							and not player:isTalentActive(tid)
							and (not game.dialogs or #game.dialogs == 0) then
							on_after_deactivate()
						end
					end
				end)
			end
		end, mobileLabel("Deactivate Sustain", "关闭持续技能"), mobileLabel("Close", "关闭"))
	elseif Dialog.simpleLongPopup then
		Dialog:simpleLongPopup(tname, desc, detail_w)
	elseif Dialog.simplePopup then
		Dialog:simplePopup(tname, desc)
	end
end

function _M:openAllStatusOverviewDialog()
	local player = game and game.player
	if not player then return end
	local ok_dlg, Dialog = pcall(require, "engine.ui.Dialog")
	if not (ok_dlg and Dialog and Dialog.listPopup) then return end

	local bad_list, good_list, sustain_list = {}, {}, {}
	if type(player.tmp) == "table" and type(player.tempeffect_def) == "table" then
		for eff_id, p in pairs(player.tmp) do
			local e = player.tempeffect_def[eff_id]
			if e then
				local entry = { id = eff_id, e = e, p = p }
				if e.status == "detrimental" then
					bad_list[#bad_list + 1] = entry
				else
					good_list[#good_list + 1] = entry
				end
			end
		end
	end
	if type(player.sustain_talents) == "table" then
		for tid, act in pairs(player.sustain_talents) do
			if act then
				sustain_list[#sustain_list + 1] = { tid = tid, act = act }
			end
		end
	end
	table.sort(bad_list, function(a, b) return tostring(a.id) < tostring(b.id) end)
	table.sort(good_list, function(a, b) return tostring(a.id) < tostring(b.id) end)
	table.sort(sustain_list, function(a, b) return tostring(a.tid) < tostring(b.tid) end)

	local items = {}
	local function addEffectSection(header, entries, color_tag)
		if #entries == 0 then return end
		items[#items + 1] = { name = color_tag .. header .. "#LAST#", is_header = true }
		for _, ent in ipairs(entries) do
			local e, p = ent.e, ent.p
			local ename, title, long_desc = self:_formatTempEffectDetail(player, ent.id, e, p)
			local allow_remove = (e.status == "beneficial" and not e.no_player_remove)
				or (type(config) == "table" and type(config.settings) == "table" and config.settings.cheat)
				or false
			local cancel_tag = allow_remove and (" " .. mobileLabel("[Cancelable]", "[可取消]")) or ""
			items[#items + 1] = {
				name = color_tag .. "  " .. title .. cancel_tag .. "#LAST#",
				title = title,
				eff_name = ename,
				desc = long_desc,
				kind = "effect",
				eff_id = ent.id,
				params = p,
				allow_remove = allow_remove,
			}
		end
	end
	addEffectSection(mobileLabel("[Debuffs]", "【负面状态】"), bad_list, "#LIGHT_RED#")
	addEffectSection(mobileLabel("[Temporary Buffs]", "【临时增益】"), good_list, "#LIGHT_GREEN#")
	if #sustain_list > 0 then
		items[#items + 1] = { name = "#GOLD#" .. mobileLabel("[Sustained Talents]", "【持续技能】") .. "#LAST#", is_header = true }
		for _, ent in ipairs(sustain_list) do
			local t = player.getTalentFromId and player:getTalentFromId(ent.tid) or nil
			local tname = (t and t.name) or tostring(ent.tid)
			if t and t.getDisplayName then
				local ok_n, dn = pcall(t.getDisplayName, player, t, player:isTalentActive(ent.tid))
				if ok_n and dn then tname = tostring(dn) end
			end
			local desc = tname
			if t and player.getTalentFullDescription then
				local ok_d, td = pcall(player.getTalentFullDescription, player, t)
				if ok_d and td then desc = tostring(td) end
			end
			items[#items + 1] = {
				name = "#GOLD#  " .. tname .. "#LAST#",
				title = tname,
				desc = desc,
				kind = "sustain",
				tid = ent.tid,
			}
		end
	end
	if #items == 0 then
		items[1] = { name = mobileLabel("(No active effects)", "（当前无激活状态）"), is_header = true }
	end

	local sw = (game and game.w) or 800
	local sh = (game and game.h) or 480
	local pw = math.min(540, math.max(260, math.floor(sw * 0.65)))
	local ph = math.min(500, math.max(220, math.floor(sh * 0.78)))
	Dialog:listPopup(
		mobileLabel("Active Effects & Sustains", "当前状态与持续技能"),
		mobileLabel("Tap any entry to inspect, cancel a beneficial effect, or deactivate a sustain.", "点击任意状态查看说明、提前取消增益或关闭持续技能。"),
		items, pw, ph,
		function(item)
			if not item or item.is_header then return end
			local detail_w = math.min(500, pw)
			if item.kind == "effect" and (player ~= (game and game.player) or player.dead
				or not player.tmp or player.tmp[item.eff_id] ~= item.params) then return end
			if item.kind == "effect" and item.allow_remove and Dialog.yesnoLongPopup then
				Dialog:yesnoLongPopup(item.title or item.name, item.desc or "", detail_w, function(ret)
					if ret then
						self:_confirmCancelTempEffect(player, item.eff_id, item.eff_name or item.title, function()
							self:openAllStatusOverviewDialog()
						end, item.params)
					end
				end, mobileLabel("Cancel Effect", "取消效果"), mobileLabel("Close", "关闭"))
			elseif item.kind == "sustain" and Dialog.yesnoLongPopup then
				local t_def = player.getTalentFromId and player:getTalentFromId(item.tid) or nil
				local can_deact = not (t_def and t_def.cant_deactivate)
				if can_deact then
					Dialog:yesnoLongPopup(item.title or item.name, item.desc or "", detail_w, function(ret)
						if ret and Dialog.yesnoPopup then
							local tname = tostring(item.title or item.tid)
							Dialog:yesnoPopup(tname, mobileLabel("Deactivate %s?", "确认关闭持续技能 %s？"):format(tname), function(ok)
								if not ok then return end
								if player ~= (game and game.player) or player.dead then return end
								local cur_t = player.getTalentFromId and player:getTalentFromId(item.tid) or nil
								if cur_t and cur_t.cant_deactivate then return end
								if player.isTalentActive and player:isTalentActive(item.tid) and player.useTalent then
									player:useTalent(item.tid)
									if not (type(player.sustain_talents) == "table" and player.sustain_talents[item.tid]) then
										self:recordCompletedIntentionalSustainOff(player, item.tid)
									end
									-- Only reopen overview if deactivation completed cleanly without opening a pending dialog or killing player
									if player == (game and game.player) and not player.dead
										and not player:isTalentActive(item.tid)
										and (not game.dialogs or #game.dialogs == 0) then
										self:openAllStatusOverviewDialog()
									end
								end
							end)
						end
					end, mobileLabel("Deactivate Sustain", "关闭持续技能"), mobileLabel("Close", "关闭"))
				elseif Dialog.simpleLongPopup then
					Dialog:simpleLongPopup(item.title or item.name, item.desc or "", detail_w)
				end
			elseif Dialog.simpleLongPopup then
				Dialog:simpleLongPopup(item.title or item.name, item.desc or "", detail_w)
			elseif Dialog.simplePopup then
				Dialog:simplePopup(item.title or item.name, item.desc or "")
			end
		end
	)
end

function _M:_drawOverflowBadge(x, y, sz, count, zone_name, is_temp)
	local dq = type(core) == "table" and core.display and core.display.drawQuad
	if dq then
		if is_temp then
			dq(x + 1, y + 1, sz - 2, sz - 2, 28, 36, 52, 225)
			dq(x + 1, y + 1, sz - 2, 1, 220, 175, 80, 235)
			dq(x + 1, y + sz - 2, sz - 2, 1, 220, 175, 80, 235)
			dq(x + 1, y + 1, 1, sz - 2, 220, 175, 80, 235)
			dq(x + sz - 2, y + 1, 1, sz - 2, 220, 175, 80, 235)
		else
			dq(x + 1, y + 1, sz - 2, sz - 2, 34, 34, 20, 225)
			dq(x + 1, y + 1, sz - 2, 1, 210, 185, 70, 230)
			dq(x + 1, y + sz - 2, sz - 2, 1, 210, 185, 70, 230)
			dq(x + 1, y + 1, 1, sz - 2, 210, 185, 70, 230)
			dq(x + sz - 2, y + 1, 1, sz - 2, 210, 185, 70, 230)
		end
	end
	if self._drawCenteredText then
		self:_drawCenteredText("+" .. tostring(count), x, y, sz, sz, false, 255, 230, 130, 255)
	end
	local m = game and game.mouse
	if m and m.registerZone then
		local cb = function(button, mx, my, xrel, yrel, bx_z, by_z, event)
			if event == "button" and button == "left" then
				self:openAllStatusOverviewDialog()
				return true
			end
		end
		local updated = m.updateZone and m:updateZone(zone_name, x, y, sz, sz, cb, 1)
		local z = updated and m.getZone and m:getZone(zone_name) or nil
		if not updated then
			z = m:registerZone(x, y, sz, sz, cb, nil, zone_name, true, 1)
		end
		if type(z) == "table" then
			z.capture_key = zone_name
			z.pinchable = false
			z.allow_down = false
			z.touch_drag = false
		end
	end
end

local function cmpTempEffectId(a, b)
	return tostring(a.id) < tostring(b.id)
end

local function cmpSustainTalentId(a, b)
	return tostring(a.tid) < tostring(b.tid)
end

local function allocFloatEntry(pool, pn)
	local ent = pool[pn]
	if not ent then
		ent = {}
		pool[pn] = ent
	end
	return ent
end

-- Minimalist builds draw closures around font:draw(...)[1]. Give it a
-- per-HUD font adapter so changing one duration can reuse another's texture.
function _M:_buffLabelFont(font)
	if not font then return end
	local cache = self._buff_labels
	if cache.fonts[font] then return cache.fonts[font] end
	local entries = {}
	local adapter = {
		size = function(_, text) return font:size(text) end,
		draw = function(_, text, width, r, g, b, blended)
			if type(text) ~= "string" or #text > 12 or text:find("[#%c]") then
				return font:draw(text, width, r, g, b, blended)
			end
			local key = r..":"..g..":"..b..":"..text
			if entries[key] then return entries[key] end
			local lines = font:draw(text, width, r, g, b, blended)
			local slot = cache.next
			local old = cache.order[slot]
			if old then old.entries[old.key] = nil end
			cache.order[slot] = {entries=entries, key=key}
			cache.next = slot % 128 + 1
			entries[key] = lines
			return lines
		end,
	}
	cache.fonts[font] = adapter
	return adapter
end

function _M:_prepareBuffCache(player, scale)
	local c = self._buff_labels
	local settings = config and config.settings or {}
	local white = colors and colors.WHITE or {}
	if not c or self._buff_cache_player ~= player or c.layout ~= self.layout or c.scale ~= scale
		or c.w ~= game.w or c.h ~= game.h or c.zoom ~= settings.screen_zoom or c.locale ~= settings.locale
		or c.font_scale ~= settings.font_scale or c.normal ~= self.buff_font or c.small ~= self.buff_font_small
		or c.medium ~= self.buff_font_smallmed or c.r ~= white.r or c.g ~= white.g or c.b ~= white.b then
		self:_unregisterAllBuffZones()
		self.pbuff, self.tbuff, self._floating_tbuff_keys = {}, {}, {}
		self._cached_sustain_list, self._cached_temp_ordered, self._cached_float_unified = nil, nil, nil
		self._buff_cache_player = player
		self._buff_labels = {fonts={}, order={}, next=1, layout=self.layout, scale=scale,
			w=game.w, h=game.h, zoom=settings.screen_zoom, locale=settings.locale, font_scale=settings.font_scale,
			normal=self.buff_font, small=self.buff_font_small, medium=self.buff_font_smallmed,
			r=white.r, g=white.g, b=white.b}
		return
	end
	local m = game.mouse
	for tid in pairs(self.pbuff) do
		if not (player.sustain_talents and player.sustain_talents[tid]) then
			self.pbuff[tid] = nil
			if m and m.unregisterZone then m:unregisterZone("pbuff"..tid) end
		end
	end
	for id, key in pairs(self._floating_tbuff_keys) do
		if not (player.tmp and player.tmp[id] and player.tempeffect_def and player.tempeffect_def[id]) then
			self.tbuff[key], self._floating_tbuff_keys[id] = nil, nil
			if m and m.unregisterZone then m:unregisterZone("tbuff"..id) end
		end
	end
end

function _M:_drawCachedEffect(player, ent, x, y, hs, bx, by, scale, removable)
	local id, e, p = ent.id, ent.e, ent.p
	local charges = e.charges and tostring(e.charges(player, p)) or "0"
	local key = id..":"..((p.dur or 0)+1)..":"..charges
	local keys = self._floating_tbuff_keys
	if keys[id] and keys[id] ~= key then self.tbuff[keys[id]] = nil end
	keys[id] = key
	local entry = self.tbuff[key]
	if entry and entry.params == p and entry.effect == e and entry.removable == removable and entry.status == e.status
		and entry.decrease == e.decrease and entry.small == e.charges_smallfont and entry.charges == e.charges then
		local cached_fct = entry._mobile_base_fct or entry[4]
		local m = game.mouse
		if not m:updateZone(entry[2], bx+x*scale, by+y*scale, hs, hs, cached_fct, scale) then
			m:unregisterZone(entry[2])
			m:registerZone(bx+x*scale, by+y*scale, hs, hs, cached_fct, nil, entry[2], true, scale)
		end
		entry[3](x, y)
		local z_after = findNamedMouseZone(m, entry[2])
		local base_fct = (z_after and type(z_after.fct) == "function") and z_after.fct or cached_fct
		if z_after then z_after._m_pending_base_fct = base_fct end
		return base_fct
	end
	self.tbuff[key] = nil
	-- Keep the real HUD as the receiver for effect callbacks. Restore its
	-- fonts even when an addon throws while constructing the tooltip.
	local c = self._buff_labels
	self.buff_font, self.buff_font_small, self.buff_font_smallmed =
		self:_buffLabelFont(c.normal), self:_buffLabelFont(c.small), self:_buffLabelFont(c.medium)
	local ok, err = pcall(Minimalist.handleEffect, self, player, id, e, p, x, y, hs, bx, by, false, scale, removable)
	self.buff_font, self.buff_font_small, self.buff_font_smallmed = c.normal, c.small, c.medium
	if not ok then error(err, 0) end
	entry = self.tbuff[key]
	local z_after = findNamedMouseZone(game and game.mouse, "tbuff" .. id)
	local base_fct = (z_after and type(z_after.fct) == "function") and z_after.fct or (entry and entry[4]) or nil
	if z_after then z_after._m_pending_base_fct = base_fct end
	if entry then
		entry.params, entry.effect, entry.removable, entry.status = p, e, removable, e.status
		entry.decrease, entry.small, entry.charges = e.decrease, e.charges_smallfont, e.charges
		entry._mobile_base_fct = base_fct
	end
	return base_fct
end

-- Both effect layouts use the same transform as the main buff strip.
local function enterBuffStrip(d, x, y, scale)
	if d and d.glTranslate and d.glScale then
		d.glTranslate(x, y, 0)
		d.glScale(scale, scale, scale)
	end
end

local function leaveBuffStrip(d, x, y)
	if d and d.glScale and d.glTranslate then
		d.glScale()
		d.glTranslate(-x, -y, 0)
	end
end

function _M:displayBuffs(scale, bx, by)
	local L = self.layout
	if L and L.is_sidebar and L.buffs_rect then
		local player = game and game.player
		if not player then
			self:_unregisterAllBuffZones()
			self._buff_cache_player = nil
			return
		end
		local m = game and game.mouse
		self:_prepareBuffCache(player, scale)
		local d = type(core) == "table" and core.display or nil
		local shader = (type(Shader) == "table" and Shader.default and Shader.default.textoutline and Shader.default.textoutline.shad) or nil
		local hs = 40
		local s_scale = scale or L.buffs_rect.scale or 1
		local sustain_overflow_info = nil

		-- 1. Left-rail sustained talents (L.buffs_rect), with membership-keyed sort cache
		local sustains = self._cached_sustain_list
		local sustain_cache_valid = (sustains ~= nil and self._cached_sustain_player == player and type(self._cached_sustain_set) == "table")
		if sustain_cache_valid then
			local count = 0
			if type(player.sustain_talents) == "table" then
				for tid, act in pairs(player.sustain_talents) do
					if act then
						count = count + 1
						if not self._cached_sustain_set[tid] then
							sustain_cache_valid = false
							break
						end
					end
				end
			end
			if count ~= #sustains then sustain_cache_valid = false end
		end
		if not sustain_cache_valid then
			sustains = {}
			local sset = {}
			if type(player.sustain_talents) == "table" then
				for tid, act in pairs(player.sustain_talents) do
					if act then
						sustains[#sustains + 1] = { tid = tid, act = act }
						sset[tid] = true
					end
				end
			end
			table.sort(sustains, function(a, b) return tostring(a.tid) < tostring(b.tid) end)
			self._cached_sustain_list = sustains
			self._cached_sustain_set = sset
			self._cached_sustain_player = player
			self._sustain_sort_count = (self._sustain_sort_count or 0) + 1
		else
			for idx = 1, #sustains do
				sustains[idx].act = player.sustain_talents[sustains[idx].tid]
			end
		end

		if L.buffs_rect.h <= 0 or #sustains == 0 then
			self:_unregisterSustainBuffZones()
		else
			local cell_px = L.buffs_rect.icon_px or math.ceil(hs * s_scale)
			local cols = math.max(1, math.floor(L.buffs_rect.w / math.max(1, cell_px)))
			local max_rows = L.buffs_rect.max_rows or math.floor(L.buffs_rect.h / math.max(1, cell_px))
			local max_slots = math.max(0, max_rows * cols)
			local draw_count = #sustains
			local overflow_n = 0
			if #sustains > max_slots then
				if max_slots >= 1 then
					draw_count = max_slots - 1
					overflow_n = #sustains - draw_count
				else
					draw_count = 0
					overflow_n = #sustains
				end
			end
			local next_sustain_zones = {}
			for idx = 1, draw_count do
				local tid = sustains[idx].tid
				local act = sustains[idx].act
				local col = (idx - 1) % cols
				local row = math.floor((idx - 1) / cols)
				local lx = col * hs
				local ly = row * hs
				if not self.pbuff[tid] or self.pbuff[tid].activation ~= act or (type(act) == "table" and act.__update_display) then
					local t = player.getTalentFromId and player:getTalentFromId(tid) or nil
					if t then
						if type(act) == "table" and act.__update_display and m and m.unregisterZone then
							m:unregisterZone("pbuff" .. tid)
							act.__update_display = false
						end
						local displayName = t.name
						if t.getDisplayName then displayName = t.getDisplayName(player, t, player:isTalentActive(tid)) end
						local overlay = nil
						if t.iconOverlay then
							overlay = {}
							overlay.fct = function(ox, oy, ov)
								local o, fnt = t.iconOverlay(player, t, act)
								local font = self[fnt or "buff_font_small"]
								if not ov.txt or ov.str ~= o or ov.font ~= font then
									ov.str, ov.font = o, font
									ov.txt = o and font and font.draw and self:_buffLabelFont(font):draw(o, 40, colors.WHITE.r, colors.WHITE.g, colors.WHITE.b, true)[1]
									if ov.txt then ov.txt.fw, ov.txt.fh = font:size(o) end
								end
								local txt = ov.txt
								if not txt then return end
								if shader then
									shader:use(true)
									shader:uniOutlineSize(1, 1)
									shader:uniTextSize(txt._tex_w, txt._tex_h)
								else
									txt._tex:toScreenFull(ox+4+2 + (32 - txt.fw)/2, oy+4+2 + (32 - txt.fh)/2, txt.w, txt.h, txt._tex_w, txt._tex_h, 0, 0, 0, 0.7)
								end
								txt._tex:toScreenFull(ox+4 + (32 - txt.fw)/2, oy+4 + (32 - txt.fh)/2, txt.w, txt.h, txt._tex_w, txt._tex_h)
								if shader then shader:use(false) end
							end
						end
						local desc_fct = function(button, mx, my, xrel, yrel, bxz, byz, event)
							if event == "button" and button == "left" and not xrel and not yrel then
								self:openMobileSustainDetailDialog(player, tid, t, displayName)
								return true
							end
						end
						self.pbuff[tid] = {tid, "pbuff"..tid, activation=act, function(rx, ry)
							if d and d.drawQuad then d.drawQuad(rx+4, ry+4, 32, 32, 0, 0, 0, 255) end
							if t.display_entity and t.display_entity.toScreen and self.hotkeys_display_icons then
								t.display_entity:toScreen(self.hotkeys_display_icons.tiles, rx+4, ry+4, 32, 32)
							end
							if overlay then overlay.fct(rx, ry, overlay) end
							if self.buffs_base and UI and UI.drawFrame then
								UI:drawFrame(self.buffs_base, rx, ry, 0.6, 0.6, 0, 1)
							end
						end, desc_fct}
					end
				end
				if self.pbuff[tid] then
					if m and m.updateZone and m.registerZone then
						if not m:updateZone("pbuff"..tid, bx + lx * s_scale, by + ly * s_scale, hs, hs, self.pbuff[tid][4], s_scale) then
							if m.unregisterZone then m:unregisterZone("pbuff"..tid) end
							m:registerZone(bx + lx * s_scale, by + ly * s_scale, hs, hs, self.pbuff[tid][4], nil, "pbuff"..tid, true, s_scale)
						end
						next_sustain_zones["pbuff"..tid] = true
					end
					self.pbuff[tid][3](lx, ly)
				end
			end
			if m and m.unregisterZone then
				if type(self._active_sustain_buff_zones) == "table" then
					for zname in pairs(self._active_sustain_buff_zones) do
						if not next_sustain_zones[zname] then m:unregisterZone(zname) end
					end
				end
				for idx = draw_count + 1, #sustains do
					m:unregisterZone("pbuff" .. sustains[idx].tid)
				end
			end
			self._active_sustain_buff_zones = next_sustain_zones
			if overflow_n > 0 and max_slots >= 1 then
				local oidx = max_slots - 1
				local ocol = oidx % cols
				local orow = math.floor(oidx / cols)
				sustain_overflow_info = {
					x = bx + ocol * cell_px,
					y = by + orow * cell_px,
					sz = cell_px,
					count = overflow_n,
				}
			elseif m and m.unregisterZone then
				m:unregisterZone("mobile_buff_overflow_sustain")
			end
		end

		-- 2. Center map-top temporary effects strip (L.map_effects_rect): Debuffs first, Buffs after (membership-keyed sort cache)
		local eff_rect = L.map_effects_rect
		local ordered = self._cached_temp_ordered
		local temp_cache_valid = (ordered ~= nil and self._cached_temp_player == player and type(self._cached_temp_set) == "table")
		if temp_cache_valid then
			local count = 0
			if type(player.tmp) == "table" and type(player.tempeffect_def) == "table" then
				for eff_id in pairs(player.tmp) do
					local e = player.tempeffect_def[eff_id]
					if e then
						count = count + 1
						if self._cached_temp_set[eff_id] ~= (e.status or "") then
							temp_cache_valid = false
							break
						end
					end
				end
			end
			if count ~= #ordered then temp_cache_valid = false end
		end
		if not temp_cache_valid then
			local bad_list, good_list = {}, {}
			local tset = {}
			if type(player.tmp) == "table" and type(player.tempeffect_def) == "table" then
				for eff_id, p in pairs(player.tmp) do
					local e = player.tempeffect_def[eff_id]
					if e then
						local entry = { id = eff_id, e = e, p = p }
						tset[eff_id] = e.status or ""
						if e.status == "detrimental" then
							bad_list[#bad_list + 1] = entry
						else
							good_list[#good_list + 1] = entry
						end
					end
				end
			end
			table.sort(bad_list, function(a, b) return tostring(a.id) < tostring(b.id) end)
			table.sort(good_list, function(a, b) return tostring(a.id) < tostring(b.id) end)
			ordered = {}
			for _, ent in ipairs(bad_list) do ordered[#ordered + 1] = ent end
			for _, ent in ipairs(good_list) do ordered[#ordered + 1] = ent end
			self._cached_temp_ordered = ordered
			self._cached_temp_set = tset
			self._cached_temp_player = player
			self._temp_sort_count = (self._temp_sort_count or 0) + 1
		else
			for idx = 1, #ordered do
				local ent = ordered[idx]
				ent.p = player.tmp[ent.id]
				ent.e = player.tempeffect_def[ent.id]
			end
		end

		local has_screen_work = (sustain_overflow_info ~= nil) or (eff_rect ~= nil and #ordered > 0)
		if eff_rect == nil or #ordered == 0 then
			self:_unregisterTempBuffZones()
			self._last_map_effects_strip = nil
		end

		if has_screen_work then
			-- Temporarily undo parent (bx, by, s_scale) transform to draw in screen coordinates
			leaveBuffStrip(d, bx, by)

			if sustain_overflow_info then
				self:_drawOverflowBadge(
					sustain_overflow_info.x, sustain_overflow_info.y,
					sustain_overflow_info.sz, sustain_overflow_info.count,
					"mobile_buff_overflow_sustain", false)
			end

			if eff_rect and #ordered > 0 then
				local strip_x = eff_rect.x
				local strip_y = eff_rect.y
				-- Avoid overlapping targeting info banner only when an explicit top-docked banner overlaps strip (M4 + B76r)
				local T = L.targeting
				if self.isTargeting and self:isTargeting() and T and T.info_rect and L.map_rect then
					local ir = T.info_rect
					if ir.dock ~= "bottom" and ir.y < L.map_rect.y + L.map_rect.h * 0.5 and strip_y < ir.y + ir.h then
						strip_y = math.max(strip_y, ir.y + ir.h + (L.gap or 6))
					end
				end
				local eff_scale = eff_rect.scale or 0.75
				local eff_row_h = eff_rect.icon_px or math.ceil(hs * eff_scale)
				local cols = math.max(1, math.floor(eff_rect.w / math.max(1, eff_row_h)))
				local max_slots = math.max(0, (eff_rect.max_rows or 2) * cols)
				local draw_count = #ordered
				local overflow_n = 0
				if #ordered > max_slots then
					if max_slots >= 1 then
						draw_count = max_slots - 1
						overflow_n = #ordered - draw_count
					else
						draw_count = 0
						overflow_n = #ordered
					end
				end
				local used_slots = draw_count + ((overflow_n > 0 and max_slots >= 1) and 1 or 0)
				local drawn_rows = (used_slots > 0) and math.ceil(used_slots / cols) or 0
				local drawn_cols = (used_slots > 0) and math.min(used_slots, cols) or 0
				if drawn_cols > 0 and drawn_rows > 0 and d and d.drawQuad then
					local pad = 3
					local bg_x = strip_x - pad
					local bg_y = strip_y - pad
					local bg_w = drawn_cols * eff_row_h + pad * 2
					local bg_h = drawn_rows * eff_row_h + pad * 2
					d.drawQuad(bg_x, bg_y, bg_w, bg_h, 10, 14, 22, 160)
					d.drawQuad(bg_x, bg_y, bg_w, 1, 80, 100, 130, 165)
					d.drawQuad(bg_x, bg_y + bg_h - 1, bg_w, 1, 80, 100, 130, 165)
					d.drawQuad(bg_x, bg_y, 1, bg_h, 80, 100, 130, 165)
					d.drawQuad(bg_x + bg_w - 1, bg_y, 1, bg_h, 80, 100, 130, 165)
				end

				local next_temp_zones = {}
				if draw_count > 0 then
					enterBuffStrip(d, strip_x, strip_y, eff_scale)
					for idx = 1, draw_count do
						local ent = ordered[idx]
						local col = (idx - 1) % cols
						local row = math.floor((idx - 1) / cols)
						local allow_remove = (ent.e.status == "beneficial" and not ent.e.no_player_remove)
							or (type(config) == "table" and type(config.settings) == "table" and config.settings.cheat)
							or false
						local base_fct = self:_drawCachedEffect(player, ent,
							col * hs, row * hs, hs, strip_x, strip_y, eff_scale, allow_remove)
						self:_attachMobileTempEffectZone(player, ent.id, ent.e, ent.p, allow_remove, base_fct)
						next_temp_zones["tbuff" .. ent.id] = true
					end
					leaveBuffStrip(d, strip_x, strip_y)
				end

				if m and m.unregisterZone then
					if type(self._active_temp_buff_zones) == "table" then
						for zname in pairs(self._active_temp_buff_zones) do
							if not next_temp_zones[zname] then m:unregisterZone(zname) end
						end
					end
					for idx = draw_count + 1, #ordered do
						m:unregisterZone("tbuff" .. ordered[idx].id)
					end
				end
				self._active_temp_buff_zones = next_temp_zones
				if overflow_n > 0 and max_slots >= 1 then
					local oidx = max_slots - 1
					local ocol = oidx % cols
					local orow = math.floor(oidx / cols)
					self:_drawOverflowBadge(
						strip_x + ocol * eff_row_h, strip_y + orow * eff_row_h,
						eff_row_h, overflow_n,
						"mobile_buff_overflow_temp", true)
				elseif m and m.unregisterZone then
					m:unregisterZone("mobile_buff_overflow_temp")
				end

				self._last_map_effects_strip = {
					x = strip_x, y = strip_y,
					cols = drawn_cols, rows = drawn_rows,
					count = draw_count, overflow = overflow_n,
				}
			end

			-- Restore parent (bx, by, s_scale) transform expected by Minimalist.display()
			enterBuffStrip(d, bx, by, s_scale)
		end
		return
	end
	if L and not L.is_sidebar and L.map_effects_rect then
		local player = game and game.player
		local m = game and game.mouse
		if m and m.unregisterZone then
			m:unregisterZone("mobile_buff_overflow_sustain")
		end
		if not player then
			self:_unregisterAllBuffZones()
			self._buff_cache_player = nil
			self._last_map_effects_strip = nil
			return
		end
		self:_prepareBuffCache(player, scale)
		local d = type(core) == "table" and core.display or nil
		local shader = (type(Shader) == "table" and Shader.default and Shader.default.textoutline and Shader.default.textoutline.shad) or nil
		local hs = 40
		local s_scale = scale or (L.places and L.places.buffs and L.places.buffs.scale) or 1
		local eff_rect = L.map_effects_rect

		-- Build Debuff-first unified Floating strip with membership-keyed cache & pooled buffers (zero per-frame allocs on steady frames)
		local unified = self._cached_float_unified
		local float_cache_valid = (unified ~= nil and self._cached_float_player == player
			and type(self._cached_float_temp_set) == "table" and type(self._cached_float_sus_set) == "table")
		if float_cache_valid then
			local tcount, scount = 0, 0
			if type(player.tmp) == "table" and type(player.tempeffect_def) == "table" then
				for eff_id in pairs(player.tmp) do
					local e = player.tempeffect_def[eff_id]
					if e then
						tcount = tcount + 1
						if self._cached_float_temp_set[eff_id] ~= (e.status or "") then
							float_cache_valid = false
							break
						end
					end
				end
			end
			if float_cache_valid and type(player.sustain_talents) == "table" then
				for tid, act in pairs(player.sustain_talents) do
					if act then
						scount = scount + 1
						if not self._cached_float_sus_set[tid] then
							float_cache_valid = false
							break
						end
					end
				end
			end
			if float_cache_valid and (tcount + scount) ~= #unified then
				float_cache_valid = false
			end
		end
		if not float_cache_valid then
			local bad_list = self._float_bad_buf or {}
			local good_list = self._float_good_buf or {}
			local sustain_list = self._float_sus_buf or {}
			local pool = self._float_entry_pool or {}
			unified = self._float_unified_buf or {}
			local tset = self._cached_float_temp_set or {}
			local sset = self._cached_float_sus_set or {}
			self._float_bad_buf = bad_list
			self._float_good_buf = good_list
			self._float_sus_buf = sustain_list
			self._float_entry_pool = pool
			self._float_unified_buf = unified
			self._cached_float_temp_set = tset
			self._cached_float_sus_set = sset
			for k in pairs(tset) do tset[k] = nil end
			for k in pairs(sset) do sset[k] = nil end
			local bn, gn, sn, pn = 0, 0, 0, 0
			if type(player.tmp) == "table" and type(player.tempeffect_def) == "table" then
				for eff_id, p in pairs(player.tmp) do
					local e = player.tempeffect_def[eff_id]
					if e then
						pn = pn + 1
						local ent = allocFloatEntry(pool, pn)
						ent.kind, ent.id, ent.e, ent.p, ent.tid, ent.act = "temp", eff_id, e, p, nil, nil
						tset[eff_id] = e.status or ""
						if e.status == "detrimental" then
							bn = bn + 1; bad_list[bn] = ent
						else
							gn = gn + 1; good_list[gn] = ent
						end
					end
				end
			end
			if type(player.sustain_talents) == "table" then
				for tid, act in pairs(player.sustain_talents) do
					if act then
						pn = pn + 1
						local ent = allocFloatEntry(pool, pn)
						ent.kind, ent.id, ent.e, ent.p, ent.tid, ent.act = "sustain", nil, nil, nil, tid, act
						sset[tid] = true
						sn = sn + 1; sustain_list[sn] = ent
					end
				end
			end
			for i = bn + 1, #bad_list do bad_list[i] = nil end
			for i = gn + 1, #good_list do good_list[i] = nil end
			for i = sn + 1, #sustain_list do sustain_list[i] = nil end
			if bn > 1 then table.sort(bad_list, cmpTempEffectId) end
			if gn > 1 then table.sort(good_list, cmpTempEffectId) end
			if sn > 1 then table.sort(sustain_list, cmpSustainTalentId) end
			local un = 0
			for i = 1, bn do un = un + 1; unified[un] = bad_list[i] end
			for i = 1, gn do un = un + 1; unified[un] = good_list[i] end
			for i = 1, sn do un = un + 1; unified[un] = sustain_list[i] end
			for i = un + 1, #unified do unified[i] = nil end
			self._cached_float_unified = unified
			self._cached_float_player = player
		else
			for idx = 1, #unified do
				local ent = unified[idx]
				if ent.kind == "temp" then
					ent.p = player.tmp[ent.id]
					ent.e = player.tempeffect_def[ent.id]
				else
					ent.act = player.sustain_talents[ent.tid]
				end
			end
		end

		if #unified == 0 or (eff_rect.w or 0) <= 0 then
			self:_unregisterAllBuffZones()
			self._last_map_effects_strip = nil
			return
		end

		local strip_x = eff_rect.x
		local strip_y = eff_rect.y
		local max_right = (L.handedness ~= "left" and L.tr_rect and (L.tr_rect.x - (L.gap or 4))) or (strip_x + eff_rect.w)
		local avail_w = math.max(0, math.min(eff_rect.w, max_right - strip_x))
		local T = L.targeting
		if self.isTargeting and self:isTargeting() and T and T.info_rect and L.safe then
			local ir = T.info_rect
			if ir.dock ~= "bottom" and ir.y < L.safe.y + L.safe.h * 0.5 and strip_y < ir.y + ir.h then
				strip_y = math.max(strip_y, ir.y + ir.h + (L.gap or 6))
			end
		end
		local eff_scale = eff_rect.scale or 0.75
		local eff_row_h = eff_rect.icon_px or math.ceil(hs * eff_scale)
		local cols = math.floor(avail_w / math.max(1, eff_row_h))
		if cols < 1 then
			self:_unregisterAllBuffZones()
			self._last_map_effects_strip = nil
			return
		end
		local max_slots = math.max(0, (eff_rect.max_rows or 2) * cols)
		local draw_count = #unified
		local overflow_n = 0
		if #unified > max_slots then
			if max_slots >= 1 then
				draw_count = max_slots - 1
				overflow_n = #unified - draw_count
			else
				draw_count = 0
				overflow_n = #unified
			end
		end
		local used_slots = draw_count + ((overflow_n > 0 and max_slots >= 1) and 1 or 0)
		local drawn_rows = (used_slots > 0) and math.ceil(used_slots / cols) or 0
		local drawn_cols = (used_slots > 0) and math.min(used_slots, cols) or 0

		leaveBuffStrip(d, bx, by)

		if drawn_cols > 0 and drawn_rows > 0 and d and d.drawQuad then
			local pad = 3
			local bg_x = strip_x - pad
			local bg_y = strip_y - pad
			local bg_w = math.min(drawn_cols * eff_row_h + pad * 2, math.max(1, max_right - bg_x))
			local bg_h = drawn_rows * eff_row_h + pad * 2
			d.drawQuad(bg_x, bg_y, bg_w, bg_h, 10, 14, 22, 160)
			d.drawQuad(bg_x, bg_y, bg_w, 1, 80, 100, 130, 165)
			d.drawQuad(bg_x, bg_y + bg_h - 1, bg_w, 1, 80, 100, 130, 165)
			d.drawQuad(bg_x, bg_y, 1, bg_h, 80, 100, 130, 165)
			d.drawQuad(bg_x + bg_w - 1, bg_y, 1, bg_h, 80, 100, 130, 165)
		end

		local next_temp_zones = self._float_next_temp_zones or {}
		local next_sustain_zones = self._float_next_sustain_zones or {}
		self._float_next_temp_zones = next_temp_zones
		self._float_next_sustain_zones = next_sustain_zones
		for k in pairs(next_temp_zones) do next_temp_zones[k] = nil end
		for k in pairs(next_sustain_zones) do next_sustain_zones[k] = nil end

		if draw_count > 0 then
			enterBuffStrip(d, strip_x, strip_y, eff_scale)
			for idx = 1, draw_count do
				local ent = unified[idx]
				local col = (idx - 1) % cols
				local row = math.floor((idx - 1) / cols)
				local lx, ly = col * hs, row * hs
				if ent.kind == "temp" then
					local allow_remove = (ent.e.status == "beneficial" and not ent.e.no_player_remove)
						or (type(config) == "table" and type(config.settings) == "table" and config.settings.cheat)
						or false
					local base_fct = self:_drawCachedEffect(player, ent,
						lx, ly, hs, strip_x, strip_y, eff_scale, allow_remove)
					self:_attachMobileTempEffectZone(player, ent.id, ent.e, ent.p, allow_remove, base_fct)
					next_temp_zones["tbuff" .. ent.id] = true
				else
					local tid = ent.tid
					local act = ent.act
					if not self.pbuff[tid] or self.pbuff[tid].activation ~= act or (type(act) == "table" and act.__update_display) then
						local t = player.getTalentFromId and player:getTalentFromId(tid) or nil
						if t then
							if type(act) == "table" and act.__update_display and m and m.unregisterZone then
								m:unregisterZone("pbuff" .. tid)
								act.__update_display = false
							end
							local displayName = t.name
							if t.getDisplayName then displayName = t.getDisplayName(player, t, player:isTalentActive(tid)) end
							local overlay = nil
							if t.iconOverlay then
								overlay = {}
								overlay.fct = function(ox, oy, ov)
									local cur_act = player.sustain_talents and player.sustain_talents[tid] or act
									local o, fnt = t.iconOverlay(player, t, cur_act)
									local font = self[fnt or "buff_font_small"]
									if not ov.txt or ov.str ~= o or ov.font ~= font then
										ov.str, ov.font = o, font
										ov.txt = o and font and font.draw and self:_buffLabelFont(font):draw(o, 40, colors.WHITE.r, colors.WHITE.g, colors.WHITE.b, true)[1]
										if ov.txt then ov.txt.fw, ov.txt.fh = font:size(o) end
									end
									local txt = ov.txt
									if not txt then return end
									if shader then
										shader:use(true)
										shader:uniOutlineSize(1, 1)
										shader:uniTextSize(txt._tex_w, txt._tex_h)
									else
										txt._tex:toScreenFull(ox+4+2 + (32 - txt.fw)/2, oy+4+2 + (32 - txt.fh)/2, txt.w, txt.h, txt._tex_w, txt._tex_h, 0, 0, 0, 0.7)
									end
									txt._tex:toScreenFull(ox+4 + (32 - txt.fw)/2, oy+4 + (32 - txt.fh)/2, txt.w, txt.h, txt._tex_w, txt._tex_h)
									if shader then shader:use(false) end
								end
							end
							local desc_fct = function(button, mx, my, xrel, yrel, bxz, byz, event)
								if event == "button" and button == "left" and not xrel and not yrel then
									self:openMobileSustainDetailDialog(player, tid, t, displayName)
									return true
								end
							end
							self.pbuff[tid] = {tid, "pbuff"..tid, activation=act, function(rx, ry)
								if d and d.drawQuad then d.drawQuad(rx+4, ry+4, 32, 32, 0, 0, 0, 255) end
								if t.display_entity and t.display_entity.toScreen and self.hotkeys_display_icons then
									t.display_entity:toScreen(self.hotkeys_display_icons.tiles, rx+4, ry+4, 32, 32)
								end
								if overlay then overlay.fct(rx, ry, overlay) end
								if self.buffs_base and UI and UI.drawFrame then
									UI:drawFrame(self.buffs_base, rx, ry, 0.6, 0.6, 0, 1)
								end
							end, desc_fct}
						end
					end
					if self.pbuff[tid] then
						local zname = "pbuff" .. tid
						if m and m.updateZone and m.registerZone then
							local updated = m:updateZone(zname, strip_x + lx * eff_scale, strip_y + ly * eff_scale, hs, hs, self.pbuff[tid][4], eff_scale)
							local z = updated and m.getZone and m:getZone(zname) or nil
							if not updated then
								if m.unregisterZone then m:unregisterZone(zname) end
								z = m:registerZone(strip_x + lx * eff_scale, strip_y + ly * eff_scale, hs, hs, self.pbuff[tid][4], nil, zname, true, eff_scale)
							end
							if type(z) == "table" then
								z.capture_key = zname
								z.pinchable = false
								z.allow_down = false
								z.touch_drag = false
							end
							next_sustain_zones[zname] = true
						end
						self.pbuff[tid][3](lx, ly)
					end
				end
			end
			leaveBuffStrip(d, strip_x, strip_y)
		end

		if m and m.unregisterZone then
			if type(self._active_temp_buff_zones) == "table" then
				for zname in pairs(self._active_temp_buff_zones) do
					if not next_temp_zones[zname] then m:unregisterZone(zname) end
				end
			end
			if type(self._active_sustain_buff_zones) == "table" then
				for zname in pairs(self._active_sustain_buff_zones) do
					if not next_sustain_zones[zname] then m:unregisterZone(zname) end
				end
			end
		end
		local prev_t = self._active_temp_buff_zones or {}
		local prev_s = self._active_sustain_buff_zones or {}
		for k in pairs(prev_t) do prev_t[k] = nil end
		for k in pairs(next_temp_zones) do prev_t[k] = true end
		for k in pairs(prev_s) do prev_s[k] = nil end
		for k in pairs(next_sustain_zones) do prev_s[k] = true end
		self._active_temp_buff_zones = prev_t
		self._active_sustain_buff_zones = prev_s

		if overflow_n > 0 and max_slots >= 1 then
			local oidx = max_slots - 1
			local ocol = oidx % cols
			local orow = math.floor(oidx / cols)
			self:_drawOverflowBadge(
				strip_x + ocol * eff_row_h, strip_y + orow * eff_row_h,
				eff_row_h, overflow_n,
				"mobile_buff_overflow_temp", true)
		elseif m and m.unregisterZone then
			m:unregisterZone("mobile_buff_overflow_temp")
		end

		local strip_info = self._last_map_effects_strip or {}
		strip_info.x = strip_x
		strip_info.y = strip_y
		strip_info.w = drawn_cols * eff_row_h
		strip_info.right = strip_x + drawn_cols * eff_row_h
		strip_info.cols = drawn_cols
		strip_info.rows = drawn_rows
		strip_info.count = draw_count
		strip_info.overflow = overflow_n
		strip_info.order = unified
		self._last_map_effects_strip = strip_info

		enterBuffStrip(d, bx, by, s_scale)
		return
	end
	self._buffs_max_local_y = nil
	return Minimalist.displayBuffs(self, scale, bx, by)
end

local ORIENT_DOWN = { orient = "down" }
local ORIENT_RIGHT = { orient = "right" }

function _M:displayHotkeys(scale, bx, by)
	-- Batch 35: keep hotkeys pinned and interactive during targeting (no hiding/drawer jump)
	self.sizes.hotkeys = ORIENT_DOWN
	-- Minimalist.display already translates to the grid origin. Keep the metal
	-- rim local so no desktop nine-slice textures extend into adjacent controls.
	local hk = self.layout.hotkeys
	local grid = self.hotkeys_display
	local dq = core and core.display and core.display.drawQuad
	if grid and grid.toScreen then
		if dq then
			dq(-2, -2, hk.w + 4, hk.h + 4, 68, 81, 99, 255)
			dq(-1, -1, hk.w + 2, hk.h + 2, 13, 17, 24, 255)
		end
		local ox, oy = grid.display_x, grid.display_y
		grid.orient, grid.display_x, grid.display_y = "down", 0, 0
		grid:toScreen()
		grid.display_x, grid.display_y = ox, oy
		if self.computePadding then self:computePadding("hotkeys", bx, by, bx + hk.w * scale, by + hk.h * scale) end
	end
	local mouse = game and game.mouse
	if mouse and mouse.registerZone and not (mouse.updateZone and mouse:updateZone("hotkeys", hk.x, hk.y, hk.w, hk.h, nil, scale)) then
		if not mouse:getZone("hotkeys") then
			mouse:registerZone(hk.x, hk.y, hk.w, hk.h, nil, nil, "hotkeys", true, scale)
		end
	end

	-- Batch 51b: Instant press-state highlight overlay on the currently held hotkey cell
	local hk_rect = self.layout and self.layout.hotkeys
	if hk_rect and self._hk_pressed_page_slot and self._hk_pressed_gen == (self._zone_gen or 0) then
		local cols = math.max(1, hk_rect.cols or 6)
		local rows = math.max(1, hk_rect.rows or 2)
		local slot_s = (hk_rect.slot_s and hk_rect.slot_s > 0) and hk_rect.slot_s or ((hk_rect.w or 0) / cols)
		local off = self:_getCurrentHotbarOffset()
		local idx0 = self._hk_pressed_page_slot - off - 1
		local col = idx0 % cols
		local row = math.floor(idx0 / cols)
		if idx0 >= 0 and col >= 0 and col < cols and row >= 0 and row < rows and slot_s > 0 then
			local rx = math.floor(hk_rect.x - bx + col * slot_s + 0.5)
			local ry = math.floor(hk_rect.y - by + row * slot_s + 0.5)
			local rw = math.max(1, math.floor(slot_s + 0.5))
			local rh = rw
			if self._frames and self._frames.btn_sel then
				UI:drawFrame(self._frames.btn_sel, rx, ry, 1.0, 0.92, 0.65, 0.92, rw, rh)
			end
			if type(core) == "table" and core.display and core.display.drawQuad then
				local dq = core.display.drawQuad
				dq(rx + 2, ry + 2, math.max(1, rw - 4), math.max(1, rh - 4), 255, 225, 130, 58)
				local bw = 2
				dq(rx, ry, rw, bw, 255, 220, 95, 240)
				dq(rx, ry + rh - bw, rw, bw, 255, 220, 95, 240)
				dq(rx, ry, bw, rh, 255, 220, 95, 240)
				dq(rx + rw - bw, ry, bw, rh, 255, 220, 95, 240)
			end
		end
	end

	-- Wrap the hotkeys zone handler once so drag-off & right-click cannot silently delete hotkeys
	if game and game.mouse and game.mouse.getZone then
		local hz = game.mouse:getZone("hotkeys")
		if hz and not hz._mobile_guarded then
			hz._mobile_guarded = true
			hz.capture_key = "mobile_hotkeys"
			hz.single_finger_only = true
			hz.pinchable = false
			hz.allow_down = false
			hz.touch_drag = false
			hz.is_active = nil
			-- A visual release precedes both synthesized taps and long presses.
			-- Never reinterpret a stale targeting gesture as a new activation.
			local down
			local function consumePress(slot)
				local snap = down
				down = nil
				local armed = self._hk_armed_active and self._hk_armed_slot == slot
					and self._hk_armed_gen == (self._zone_gen or 0)
				self._hk_armed_active = false
				self._hk_armed_slot = nil
				self._hk_armed_finger = nil
				if not armed or not snap or not game or not hotkeySnapMatches(snap, game.player, slot) then return false end
				local stage = game.target and game.target.target_type
				return not game.player.dead and not (game.dialogs and #game.dialogs > 0)
					and game.mouse and game.mouse:getZone("hotkeys") == hz
					and snap.level == game.level and snap.map == (game.level and game.level.map)
					and snap.zone == game.zone and snap.mode == game.target_mode
					and snap.key == game.key and snap.targeting == self:isTargeting()
					and (not snap.targeting or (snap.target == game.target and snap.co == game.target_co
						and snap.stage == stage and snap.talent == (stage and stage.talent) and snap.msg == (stage and stage.msg)))
			end
			hz.on_press = function(pressed, gx, gy, _, finger_key)
				if pressed then
					-- N3: ignore second finger while another finger owns hotkey press
					if self._hk_pressed_finger ~= nil and finger_key ~= nil and self._hk_pressed_finger ~= finger_key then
						return
					end
					local hk = self.layout and self.layout.hotkeys
					local player = game and game.player
					local page = (player and player.hotkey_page) or 1
					local off = self:_getCurrentHotbarOffset()
					local max_slot = 12 * _M.getEffectiveMobileHotkeyPages(player)
					local slot, page_slot = _M.resolveHotkeySlotAt(gx, gy, hk, page, off, { deadzone = true, max_slot = max_slot })
					self._hk_armed_active = true
					self._hk_armed_slot = slot
					self._hk_armed_finger = finger_key
					self._hk_armed_gen = self._zone_gen or 0
					down = snapshotHotkeyBinding(player, slot)
					if down then
						-- Cancelled drags have no dispatch. Do not retain the old scene.
						setmetatable(down, {__mode="v"})
						down.level, down.map = game.level, game.level and game.level.map
						down.zone, down.mode = game.zone, game.target_mode
						down.key, down.targeting = game.key, self:isTargeting()
						if down.targeting then
							local stage = game.target.target_type
							down.target, down.co, down.stage = game.target, game.target_co, stage
							down.talent, down.msg = stage and stage.talent, stage and stage.msg
						end
					end
					if slot and page_slot then
						self._hk_pressed_slot = slot
						self._hk_pressed_page_slot = page_slot
						self._hk_pressed_finger = finger_key
						self._hk_pressed_gen = self._zone_gen or 0
					else
						self._hk_pressed_slot = nil
						self._hk_pressed_page_slot = nil
						self._hk_pressed_finger = finger_key
					end
				else
					if not finger_key or not self._hk_pressed_finger or self._hk_pressed_finger == finger_key then
						self._hk_pressed_slot = nil
						self._hk_pressed_page_slot = nil
						self._hk_pressed_finger = nil
					end
				end
			end
			hz.on_long_press = function(gx, gy)
				self._hk_pressed_slot = nil
				self._hk_pressed_page_slot = nil
				self._hk_pressed_finger = nil
				local player = game and game.player
				local slot = player and _M.resolveHotkeySlotAt(gx, gy, self.layout and self.layout.hotkeys,
					player.hotkey_page or 1, self:_getCurrentHotbarOffset(),
					{deadzone=true, max_slot=12 * _M.getEffectiveMobileHotkeyPages(player)})
				if consumePress(slot) then self:onHotkeysLongPress(gx, gy) end
			end
			hz.fct = function(button, mx, my, xrel, yrel, lbx, lby, event)
				if event == "out" then
					down = nil
					self._hk_pressed_slot = nil
					self._hk_pressed_page_slot = nil
					self._hk_pressed_finger = nil
					self._hk_armed_active = false
					self._hk_armed_slot = nil
					self._hk_armed_finger = nil
					if self.hotkeys_display then self.hotkeys_display.cur_sel = nil end
					return true
				end
				if button == "right" then
					return true
				end
				if button == "wheelup" and event == "button" then
					self:prevHotkeyPage()
					return true
				end
				if button == "wheeldown" and event == "button" then
					self:nextHotkeyPage()
					return true
				end
				if button == "left" and event == "button" then
					local player = game and game.player
					local hk = self.layout and self.layout.hotkeys
					local page = (player and player.hotkey_page) or 1
					local off = self:_getCurrentHotbarOffset()
					local max_slot = 12 * _M.getEffectiveMobileHotkeyPages(player)
					local slot = hk and _M.resolveHotkeySlotAt(mx, my, hk, page, off, { deadzone = true, max_slot = max_slot }) or nil
					local TouchManager = package.loaded["engine.TouchManager"]
					local touch = self._hk_armed_active
					if TouchManager and type(TouchManager.isSynthesizing) == "function" then touch = TouchManager:isSynthesizing() end
					local captured = consumePress(slot)
					if not slot or (touch and not captured) then
						if self.hotkeys_display then self.hotkeys_display.cur_sel = nil end
						return true
					end

					if self:isTargeting() then
						local sess = (game and game._target_session_id) or 0
						if slot and hotkeySnapMatches(self._targeting_hotkey_snap, player, slot, sess) then
							-- Double-tap same slot (verified player + slot + binding + session): confirm cast when valid
							if self:canConfirmMobileTarget() then
								self:clearTargetingSessionState()
								if util and util.haptic then util.haptic(1) end
								if game and game.targetmode_key and game.targetmode_key.triggerVirtual then
									game.targetmode_key:triggerVirtual("ACCEPT")
								end
							end
						else
							-- Tapped a different slot or stale binding: safely cancel current targeting
							self:clearTargetingSessionState()
							if game and game.targetmode_key and game.targetmode_key.triggerVirtual then
								game.targetmode_key:triggerVirtual("EXIT")
							end
						end
						if self.hotkeys_display then self.hotkeys_display.cur_sel = nil end
						return true
					end

					if stopRunningOrResting() then
						if self.hotkeys_display then self.hotkeys_display.cur_sel = nil end
						return true
					end
					self:clearMapTapPreview()
					local prev_sess = (game and game._target_session_id) or 0
					local act_snap = snapshotHotkeyBinding(player, slot, prev_sess)
					self._last_activated_hotkey_snap = act_snap
					self._last_activated_hotkey_slot = slot
					local hd = self.hotkeys_display
					local is_custom_hd_spy = hd and type(hd.onMouse) == "function" and hd.onMouse ~= HotkeysIconsDisplay.onMouse
					if not is_custom_hd_spy and player and type(player.activateHotkey) == "function" then
						local hk_entry = type(player.hotkey) == "table" and player.hotkey[slot]
						if hk_entry and (hk_entry[1] == "talent" or hk_entry[1] == "inventory") then
							local was_sustain = (hk_entry[1] == "talent") and type(player.sustain_talents) == "table" and player.sustain_talents[hk_entry[2]] and true or false
							player:activateHotkey(slot)
							if was_sustain and not (type(player.sustain_talents) == "table" and player.sustain_talents[hk_entry[2]]) then
								self:recordCompletedIntentionalSustainOff(player, hk_entry[2])
							end
						end
					elseif hd and type(hd.onMouse) == "function" then
						hd:onMouse("left", mx, my, true, nil, function() return false end)
					end
					if self.hotkeys_display then self.hotkeys_display.cur_sel = nil end
					self._last_activated_hotkey_snap = nil
					self._last_activated_hotkey_slot = nil
					if not self:isTargeting() then
						self:clearTargetingSessionState()
					end
					return true
				end
				return true
			end
		end
	end
end

function _M:onHotkeysLongPress(gx, gy)
	if self:isTargeting() then
		self:clearTargetingLastTapTile()
		return false
	end
	local player = game and game.player
	local hk = self.layout and self.layout.hotkeys
	if not (player and hk) then return false end
	local page = player.hotkey_page or 1
	local off = self:_getCurrentHotbarOffset()
	local max_slot = 12 * _M.getEffectiveMobileHotkeyPages(player)
	local slot = _M.resolveHotkeySlotAt(gx, gy, hk, page, off, { deadzone = true, max_slot = max_slot })
	if not slot then return false end
	self:openHotkeySlotMenu(slot, player)
	return true
end

local function isHotkeySlotUnchanged(orig_player, orig_slot, orig_kind, orig_id)
	if not (game and game.player == orig_player) then return false end
	local cur = orig_player.hotkey and orig_player.hotkey[orig_slot] or nil
	local cur_kind = cur and cur[1] or nil
	local cur_id = cur and cur[2] or nil
	return cur_kind == orig_kind and cur_id == orig_id
end

local BASE_ACTION_ORDER = {
	T_ATTACK = 1,
	T_SHOOT = 2,
	T_RELOAD = 3,
}

local function isTalentHotkeyBindable(t)
	if t == nil or t.mode == "passive" or t.is_object_use then return false end
	if t.hide == "always" then
		return BASE_ACTION_ORDER[t.id] ~= nil
			or (type(t.type) == "table" and t.type[1] == "base/class")
	end
	return true
end

local function isObjectHotkeyBindable(o)
	if type(o) ~= "table" or o.__transmo then return false end
	if type(o.canUseObject) == "function" then
		local ok, usable = pcall(o.canUseObject, o)
		if ok then return usable == true end
	end
	return o.use_power ~= nil or o.use_talent ~= nil or o.use_simple ~= nil
end

-- M1: Vanilla inventory hotkey key uses force_id=true (matches Player.lua & HotkeysIconsDisplay.lua).
local function getObjectBindKey(o)
	if type(o) ~= "table" then return nil end
	if type(o.getName) == "function" then
		local ok, key = pcall(o.getName, o, { no_add_name = true, force_id = true, no_count = true })
		if ok and type(key) == "string" and key ~= "" then return key end
	end
	if type(o.name) == "string" and o.name ~= "" then return o.name end
	return nil
end

-- M1: UI display name NEVER passes force_id=true so unidentified item true names are never leaked.
local function getObjectDisplayName(o)
	if type(o) ~= "table" then return nil end
	if type(o.getName) == "function" then
		local ok, disp = pcall(o.getName, o, { no_add_name = true, no_count = true })
		if ok and type(disp) == "string" and disp ~= "" then return disp end
	end
	if type(o.name) == "string" and o.name ~= "" then return o.name end
	return nil
end

local function buildTalentTreeOrderMap(player)
	local tree_rank = {}
	local in_tree_idx = {}
	local defs = player and player.talents_types_def
	local has_know_tt = (player and type(player.knowTalentType) == "function")
	if type(defs) == "table" then
		for i = 1, #defs do
			local tt = defs[i]
			if type(tt) == "table" and type(tt.type) == "string" then
				-- N2: Align with LevelupDialog: known/unlocked trees before unknown, class before generic, then definition order
				local known_tree = true
				if has_know_tt then
					local ok, k = pcall(player.knowTalentType, player, tt.type)
					if ok then known_tree = (k and true or false) end
				end
				tree_rank[tt.type] = (known_tree and 0 or 1000000) + (tt.generic and 100000 or 0) + i
				if type(tt.talents) == "table" then
					for j = 1, #tt.talents do
						local td = tt.talents[j]
						if type(td) == "table" and td.id and not in_tree_idx[td.id] then
							in_tree_idx[td.id] = j
						end
					end
				end
			end
		end
	end
	return tree_rank, in_tree_idx
end

local function playerHasBindableInventoryItem(player, item_key)
	if type(player) ~= "table" or type(item_key) ~= "string" or item_key == "" then return false end
	if type(player.inven) == "table" then
		local backpack_id = player.INVEN_INVEN
		for inv_id, inven in pairs(player.inven) do
			if type(inven) == "table" and (inven.worn == true or inv_id == backpack_id) then
				for i = 1, #inven do
					local o = inven[i]
					if isObjectHotkeyBindable(o) and getObjectBindKey(o) == item_key then
						return true
					end
				end
			end
		end
	end
	if type(player.findInAllInventories) == "function" then
		local ok, o = pcall(player.findInAllInventories, player, item_key, { no_add_name = true, force_id = true, no_count = true })
		if ok and o and isObjectHotkeyBindable(o) then return true end
	end
	return false
end

local function collectBindableTalentsForPicker(player, slot)
	local pages = _M.getEffectiveMobileHotkeyPages(player)
	local max_slots = 12 * pages
	local bound_talent_map = {}
	local bound_inv_map = {}
	if type(player.hotkey) == "table" then
		for i = 1, max_slots do
			local hk = player.hotkey[i]
			if hk and hk[1] == "talent" and hk[2] and not bound_talent_map[hk[2]] then
				bound_talent_map[hk[2]] = i
			elseif hk and hk[1] == "inventory" and hk[2] and not bound_inv_map[hk[2]] then
				bound_inv_map[hk[2]] = i
			end
		end
	end
	local cur = player.hotkey and player.hotkey[slot] or nil
	local cur_kind = cur and cur[1] or nil
	local cur_id = cur and cur[2] or nil

	local tree_rank, in_tree_idx = buildTalentTreeOrderMap(player)
	local has_know_tt = (type(player.knowTalentType) == "function")
	local items = {}

	if type(player.talents) == "table" and type(player.getTalentFromId) == "function" then
		for tid, lvl in pairs(player.talents) do
			if type(lvl) == "number" and lvl > 0 then
				local t = player:getTalentFromId(tid)
				if isTalentHotkeyBindable(t) then
					local name = tostring(t.name or tid):gsub("#[^#]*#", "")
					local ttype = (type(t.type) == "table" and type(t.type[1]) == "string") and t.type[1] or ""
					local tier = (type(t.type) == "table" and type(t.type[2]) == "number") and t.type[2] or 99
					local is_sustained = (t.mode == "sustained")
					local is_base = (BASE_ACTION_ORDER[tid] ~= nil) or (ttype == "base/class") or (ttype == "technique/archery-base")
					local is_inscription = (ttype:sub(1, 13) == "inscriptions/")
					local category = is_sustained and "sustained" or "active"
					local group_rank
					if is_sustained then
						group_rank = 30
					elseif is_base then
						group_rank = 5
					elseif is_inscription then
						group_rank = 20
					else
						group_rank = 10
					end
					local tree_known = true
					if has_know_tt and ttype ~= "" and not is_base and not is_inscription then
						local ok_k, k = pcall(player.knowTalentType, player, ttype)
						if ok_k then tree_known = (k and true or false) end
					end
					local base_order = BASE_ACTION_ORDER[tid] or (is_base and 10 or 99)
					items[#items + 1] = {
						kind = "talent",
						id = tid,
						tid = tid,
						name = name,
						talent = t,
						display_entity = t.display_entity,
						action = "bind",
						category = category,
						is_sustained = is_sustained,
						is_item = false,
						is_cur_slot = (cur_kind == "talent" and cur_id == tid),
						bound_slot = bound_talent_map[tid],
						_group_rank = group_rank,
						_base_order = base_order,
						_tree_known = tree_known,
						_tree_rank = tree_rank[ttype] or 999999,
						_tree_name = ttype,
						_tier = tier,
						_in_tree_idx = in_tree_idx[tid] or 9999,
					}
				end
			end
		end
	end

	-- Collect usable worn equipment (inven.worn == true) & backpack (INVEN_INVEN) items,
	-- deduplicated by vanilla force_id=true hotkey key while displaying non-spoiler getName() (M1 + N1)
	local function isObjectIdentifiedSafe(o)
		if type(o) ~= "table" or type(o.isIdentified) ~= "function" then return false end
		local ok, res = pcall(o.isIdentified, o)
		return ok and res == true
	end

	local function resolveBindableObjectIcons(actor, o)
		if not o then return nil, nil, nil end
		local obj_icon = (type(o.toScreen) == "function") and o or nil
		local is_id = isObjectIdentifiedSafe(o)
		local ut = nil
		if is_id and o.use_talent and o.use_talent.id and actor and type(actor.getTalentFromId) == "function" then
			ut = actor:getTalentFromId(o.use_talent.id)
			if ut and ut.display_entity then
				return ut.display_entity, obj_icon, ut
			end
		end
		return obj_icon, nil, ut
	end

	if type(player.inven) == "table" and not player.no_inventory_access then
		local seen_items = {}
		local backpack_id = player.INVEN_INVEN
		local function scanInven(inven, is_equipped)
			if type(inven) ~= "table" then return end
			for i = 1, #inven do
				local o = inven[i]
				if isObjectHotkeyBindable(o) then
					local key = getObjectBindKey(o)
					if key then
						local disp_raw = getObjectDisplayName(o) or key
						local clean_name = tostring(disp_raw):gsub("#[^#]*#", "")
						local existing = seen_items[key]
						if not existing then
							local disp_ent, sub_ent, use_t = resolveBindableObjectIcons(player, o)
							seen_items[key] = {
								kind = "inventory",
								id = key,
								name = clean_name,
								object = o,
								display_entity = disp_ent,
								sub_entity = sub_ent,
								use_talent = use_t,
								action = "bind",
								category = "item",
								is_sustained = false,
								is_item = true,
								is_equipped = is_equipped and true or false,
								is_cur_slot = (cur_kind == "inventory" and cur_id == key),
								bound_slot = bound_inv_map[key],
								_group_rank = 40,
								_base_order = 99,
								_tree_known = true,
								_tree_rank = 999999,
								_tree_name = "",
								_tier = is_equipped and 1 or 2,
								_in_tree_idx = 9999,
							}
						elseif is_equipped and not existing.is_equipped then
							local disp_ent, sub_ent, use_t = resolveBindableObjectIcons(player, o)
							existing.is_equipped = true
							existing.object = o
							existing.name = clean_name
							existing._tier = 1
							existing.display_entity = disp_ent
							existing.sub_entity = sub_ent
							existing.use_talent = use_t
						end
					end
				end
			end
		end

		-- N1: Strictly treat inven.worn == true as equipped; skip non-worn swap/special inventories
		local worn_keys = {}
		for inv_id, inv in pairs(player.inven) do
			if inv_id ~= backpack_id and type(inv) == "table" and inv.worn == true then
				worn_keys[#worn_keys + 1] = inv_id
			end
		end
		table.sort(worn_keys, function(a, b) return tostring(a) < tostring(b) end)
		for i = 1, #worn_keys do
			scanInven(player.inven[worn_keys[i]], true)
		end
		if backpack_id and player.inven[backpack_id] then
			scanInven(player.inven[backpack_id], false)
		end

		for _, entry in pairs(seen_items) do
			items[#items + 1] = entry
		end
	end

	table.sort(items, function(a, b)
		if a.is_cur_slot ~= b.is_cur_slot then return a.is_cur_slot end
		if a._group_rank ~= b._group_rank then return a._group_rank < b._group_rank end
		if a._group_rank == 5 then
			if a._base_order ~= b._base_order then return a._base_order < b._base_order end
		elseif a._group_rank == 40 then
			if a.is_equipped ~= b.is_equipped then return a.is_equipped end
			if a.name ~= b.name then return a.name < b.name end
			return tostring(a.id) < tostring(b.id)
		else
			if a._tree_known ~= b._tree_known then return a._tree_known end
			if a._tree_rank ~= b._tree_rank then return a._tree_rank < b._tree_rank end
			if a._tree_name ~= b._tree_name then return a._tree_name < b._tree_name end
			if a._tier ~= b._tier then return a._tier < b._tier end
			if a._in_tree_idx ~= b._in_tree_idx then return a._in_tree_idx < b._in_tree_idx end
		end
		if tostring(a.id) ~= tostring(b.id) then return tostring(a.id) < tostring(b.id) end
		return tostring(a.name) < tostring(b.name)
	end)
	return items
end

_M.collectBindableHotkeysForPicker = collectBindableTalentsForPicker

local function tryCommitHotkeyBind(orig_player, orig_slot, orig_kind, orig_id, bind_kind, bind_id)
	bind_kind = bind_kind or "talent"
	if not bind_id then return false end
	if not isHotkeySlotUnchanged(orig_player, orig_slot, orig_kind, orig_id) then return false end
	if bind_kind == "talent" then
		if type(orig_player.knowTalent) == "function" then
			if not orig_player:knowTalent(bind_id) then return false end
		else
			local lvl = orig_player.talents and orig_player.talents[bind_id]
			if not (type(lvl) == "number" and lvl > 0) then return false end
		end
		local t = (type(orig_player.getTalentFromId) == "function") and orig_player:getTalentFromId(bind_id) or nil
		if not isTalentHotkeyBindable(t) then return false end
	elseif bind_kind == "inventory" then
		if orig_player.no_inventory_access then return false end
		if not playerHasBindableInventoryItem(orig_player, bind_id) then return false end
	else
		return false
	end
	local pages = _M.getEffectiveMobileHotkeyPages(orig_player)
	local max_slots = 12 * pages
	if type(orig_slot) ~= "number" or orig_slot < 1 or orig_slot > max_slots then return false end
	orig_player.hotkey = orig_player.hotkey or {}
	for i = 1, max_slots do
		local hk = orig_player.hotkey[i]
		if hk and hk[1] == bind_kind and hk[2] == bind_id then
			orig_player.hotkey[i] = nil
		end
	end
	orig_player.hotkey[orig_slot] = { bind_kind, bind_id }
	orig_player.changed = true
	return true
end

local function tryCommitTalentBind(orig_player, orig_slot, orig_kind, orig_id, tid)
	return tryCommitHotkeyBind(orig_player, orig_slot, orig_kind, orig_id, "talent", tid)
end

local function tryCommitSlotUnbind(orig_player, orig_slot, orig_kind, orig_id)
	if not isHotkeySlotUnchanged(orig_player, orig_slot, orig_kind, orig_id) then return false end
	local pages = _M.getEffectiveMobileHotkeyPages(orig_player)
	local max_slots = 12 * pages
	if type(orig_slot) ~= "number" or orig_slot < 1 or orig_slot > max_slots then return false end
	orig_player.hotkey = orig_player.hotkey or {}
	orig_player.hotkey[orig_slot] = nil
	orig_player.changed = true
	return true
end

local function canUseIconGridPicker(Dialog)
	return type(Dialog) == "table" and type(Dialog.init) == "function" and type(Dialog.setupUI) == "function"
		and game and type(game.registerDialog) == "function"
end

function _M:openBindTalentForSlot(slot, player, snapshot)
	player = player or (game and game.player)
	if not (player and slot) then return nil end
	player.hotkey = player.hotkey or {}
	local orig_player = player
	local orig_slot = slot
	local orig_kind, orig_id
	if snapshot and snapshot.has_snapshot then
		orig_kind = snapshot.orig_kind
		orig_id = snapshot.orig_id
	else
		local cur = player.hotkey[slot]
		orig_kind = cur and cur[1] or nil
		orig_id = cur and cur[2] or nil
	end
	local items = collectBindableTalentsForPicker(player, slot)
	local Dialog = require "engine.ui.Dialog"
	local title = isZhLocale() and ("绑定技能或物品到槽位 %d"):format(slot) or ("Bind talent or item to slot %d"):format(slot)
	if #items == 0 then
		if Dialog.simplePopup then
			Dialog:simplePopup(title, isZhLocale() and "暂无可绑定技能或物品。" or "No bindable talents or usable items.")
		end
		return nil
	end
	if canUseIconGridPicker(Dialog) then
		local ok_p, Picker = pcall(require, "mod.dialogs.MobileHotkeyPicker")
		if ok_p and Picker and type(Picker.new) == "function" then
			local ok_new, d = pcall(Picker.new, {
				player = player,
				slot = slot,
				title = title,
				items = items,
				has_cur = false,
				on_bind = function(bind_id, bind_kind)
					tryCommitHotkeyBind(orig_player, orig_slot, orig_kind, orig_id, bind_kind or "talent", bind_id)
				end,
			})
			if ok_new and d then
				local ok_reg = pcall(game.registerDialog, game, d)
				if ok_reg then return d end
				if type(game.hasDialog) == "function" and game:hasDialog(d) and type(game.unregisterDialog) == "function" then
					pcall(game.unregisterDialog, game, d)
				end
			end
		end
	end
	local prompt = isZhLocale() and "选择要绑定的技能或可使用物品：" or "Select a talent or usable item:"
	local dp_fn = (util and util.dp) or function(v) return v end
	local pw = math.max(260, math.floor(dp_fn(260)))
	local ph = math.max(220, math.floor(dp_fn(260)))
	local d = Dialog:listPopup(title, prompt, items, pw, ph, function(item)
		if not item then return end
		local bind_id = item.id or item.tid
		if not bind_id then return end
		tryCommitHotkeyBind(orig_player, orig_slot, orig_kind, orig_id, item.kind or "talent", bind_id)
	end)
	return d
end

function _M:openHotkeySlotMenu(slot, player)
	player = player or (game and game.player)
	if not (player and slot) then return nil end
	player.hotkey = player.hotkey or {}
	local orig_player = player
	local orig_slot = slot
	local cur = player.hotkey[slot]
	local orig_kind = cur and cur[1] or nil
	local orig_id = cur and cur[2] or nil

	local items = collectBindableTalentsForPicker(player, slot)
	local Dialog = require "engine.ui.Dialog"
	local title = isZhLocale() and ("技能槽 %d"):format(slot) or ("Hotkey Slot %d"):format(slot)
	if #items == 0 and not cur then
		if Dialog.simplePopup then
			Dialog:simplePopup(title, isZhLocale() and "暂无可绑定技能或物品。" or "No bindable talents or usable items.")
		end
		return nil
	end

	local cur_name = nil
	if cur then
		cur_name = tostring(cur[2] or ""):gsub("#[^#]*#", "")
		if cur[1] == "talent" and type(player.getTalentFromId) == "function" then
			local t = player:getTalentFromId(cur[2])
			if t and t.name then cur_name = tostring(t.name):gsub("#[^#]*#", "") end
		elseif cur[1] == "inventory" then
			-- M1: Display non-spoiler item name instead of force_id internal bind key
			local found_disp = nil
			for i = 1, #items do
				if items[i].kind == "inventory" and items[i].id == cur[2] and items[i].name then
					found_disp = items[i].name
					break
				end
			end
			if not found_disp and type(player.findInAllInventories) == "function" then
				local ok_f, obj = pcall(player.findInAllInventories, player, cur[2], { no_add_name = true, force_id = true, no_count = true })
				if ok_f and obj then
					local disp = getObjectDisplayName(obj)
					if disp then found_disp = tostring(disp):gsub("#[^#]*#", "") end
				end
			end
			if found_disp then
				cur_name = found_disp
			else
				-- P2: Dropped/missing item must never fall back to force_id internal key (prevents unidentified spoiler)
				cur_name = mobileLabel("Unheld Item", "未持有物品")
			end
		end
	end

	if canUseIconGridPicker(Dialog) then
		local ok_p, Picker = pcall(require, "mod.dialogs.MobileHotkeyPicker")
		if ok_p and Picker and type(Picker.new) == "function" then
			local ok_new, d = pcall(Picker.new, {
				player = player,
				slot = slot,
				title = title,
				items = items,
				has_cur = (cur ~= nil),
				cur_name = cur_name,
				cur_kind = orig_kind,
				cur_id = orig_id,
				on_bind = function(bind_id, bind_kind)
					tryCommitHotkeyBind(orig_player, orig_slot, orig_kind, orig_id, bind_kind or "talent", bind_id)
				end,
				on_unbind = function()
					tryCommitSlotUnbind(orig_player, orig_slot, orig_kind, orig_id)
				end,
			})
			if ok_new and d then
				local ok_reg = pcall(game.registerDialog, game, d)
				if ok_reg then
					if util and util.haptic then util.haptic(2) end
					return d
				end
				if type(game.hasDialog) == "function" and game:hasDialog(d) and type(game.unregisterDialog) == "function" then
					pcall(game.unregisterDialog, game, d)
				end
			end
		end
	end

	local list = {}
	if cur then
		list[#list + 1] = {
			name = isZhLocale() and "解除绑定（清空此槽位）" or "Unbind (Clear slot)",
			action = "unbind",
		}
	end
	for i = 1, #items do
		list[#list + 1] = items[i]
	end
	local desc = cur
		and (isZhLocale() and ("当前绑定：%s（选择新技能或物品替换，或解除绑定）"):format(cur_name)
			or ("Currently bound: %s (pick a talent/item or unbind)"):format(cur_name))
		or (isZhLocale() and "选择要绑定的技能或可使用物品：" or "Select a talent or usable item:")

	local dp_fn = (util and util.dp) or function(v) return v end
	local pw = math.max(260, math.floor(dp_fn(260)))
	local ph = math.max(220, math.floor(dp_fn(260)))
	local popup = Dialog:listPopup(title, desc, list, pw, ph, function(item)
		if not item then return end
		if item.action == "unbind" then
			tryCommitSlotUnbind(orig_player, orig_slot, orig_kind, orig_id)
		else
			local bind_id = item.id or item.tid
			if bind_id then
				tryCommitHotkeyBind(orig_player, orig_slot, orig_kind, orig_id, item.kind or "talent", bind_id)
			end
		end
	end)
	if popup and util and util.haptic then util.haptic(2) end
	return popup
end

local DPAD_TINT_CENTER = { 0.95, 0.88, 0.72 }
local DPAD_TINT_DIR = { 0.82, 0.88, 0.98 }
local LEVELUP_COLOR = { 0.65, 1, 0.65 }
local SYS_BTN_COLOR = { 0.66, 0.76, 0.92 }
local WAIT_BTN_COLOR = { 0.95, 0.88, 0.72 }
local Z_COLOR_ON = { 0.45, 0.95, 0.55 }
local Z_COLOR_OFF = { 0.46, 0.86, 0.56 }
local R_COLOR_ON = { 0.45, 0.80, 1.0 }
local R_COLOR_OFF = { 0.48, 0.76, 0.98 }
local AF_COLOR_COMBAT = { 0.96, 0.40, 0.24 }
local AF_COLOR_IDLE = { 0.50, 0.54, 0.62 }
local CANCEL_BTN_COLOR = { 0.95, 0.42, 0.40 }
local DPAD_CELL_IDS = {}
for _i = 1, #DPAD_CELLS do
	DPAD_CELL_IDS[DPAD_CELLS[_i].cell] = "mobile_dpad_" .. DPAD_CELLS[_i].cell
end
local SCRATCH_BTN_OPTS = {}
local function btnOpts(id, alpha, color, use_glyph, pressed_alpha, text_color)
	SCRATCH_BTN_OPTS.id = id
	SCRATCH_BTN_OPTS.alpha = alpha
	SCRATCH_BTN_OPTS.color = color
	SCRATCH_BTN_OPTS.use_glyph = use_glyph
	SCRATCH_BTN_OPTS.pressed_alpha = pressed_alpha
	SCRATCH_BTN_OPTS.text_color = text_color
	return SCRATCH_BTN_OPTS
end

local OFFSCREEN_IND_TTL_MS = 100

local function isCachedIndicatorEntityValid(e, player, level, map)
	if type(e) ~= "table" or e == player or e.dead or not e.x or not e.y then
		return false
	end
	if level and level.entities and e.uid ~= nil and level.entities[e.uid] ~= e then
		return false
	end
	if not (player and player.reactionToward and player:reactionToward(e) < 0) then
		return false
	end
	if map and map.seens and not map.seens(e.x, e.y) then
		return false
	end
	if player.canSee and not player:canSee(e) then
		return false
	end
	return true
end

function _M:_getOffscreenIndicators(player, level, map, L, targeting, avoid_rects, now)
	local c = self._ind_cache
	if not c then
		c = { avoid = {} }
		self._ind_cache = c
	end
	local safe = L and L.safe
	local px = player and player.x
	local py = player and player.y
	local mx = map and map.mx
	local my = map and map.my
	local dx = map and map.display_x
	local dy = map and map.display_y
	local scx, scy
	if map and map._map and map._map.getScroll then
		scx, scy = map._map:getScroll()
	end
	local zoom = map and map.zoom
	local turn = game and game.turn
	local sx = safe and safe.x
	local sy = safe and safe.y
	local sw = safe and safe.w
	local sh = safe and safe.h
	local avoid_n = avoid_rects and #avoid_rects or 0

	local entities = level and level.entities
	local count = entities and #(level.e_array or entities)
	local changed = player and player.changed
	local target = self._last_combat_target
	-- During mid-turn cooperative slices, avoid full entity-table scans on
	-- every 16ms frame; the first non-sliced frame immediately refreshes.
	if game and game._tick_time_sliced == true and c.list ~= nil
		and now ~= nil and c.ts ~= nil and now >= c.ts and (now - c.ts) < 150
		and c.player == player and c.level == level and c.map == map
		and c.mx == mx and c.my == my and c.dx == dx and c.dy == dy
		and c.scx == scx and c.scy == scy and c.zoom == zoom
		and c.layout == L and c.targeting == targeting
		and c.target == target and c.avoid_n == avoid_n then
		local avoid_same = true
		if avoid_n > 0 then
			local ca = c.avoid
			for i = 1, avoid_n do
				local r = avoid_rects[i]
				local base = (i - 1) * 4
				if ca[base + 1] ~= (r and r.x) or ca[base + 2] ~= (r and r.y)
					or ca[base + 3] ~= (r and r.w) or ca[base + 4] ~= (r and r.h) then
					avoid_same = false
					break
				end
			end
		end
		if avoid_same then
			return c.list
		end
	end
	-- Bound staleness for same-turn visibility changes without an actor change flag.
	local reuse = c.hostiles and c.player == player and c.px == px and c.py == py
		and c.level == level and c.map == map and c.turn == turn and c.changed == changed
		and c.entities == entities and c.count == count and c.target == target
		and c.tx == (target and target.x) and c.ty == (target and target.y)
		and now and c.scanned and now >= c.scanned and now - c.scanned < 300
	if not reuse then
		c.hostiles = indicatorHostiles(player, level)
		c.entities, c.count, c.changed, c.scanned = entities, count, changed, now
		c.target, c.tx, c.ty = target, target and target.x, target and target.y
	end
	local hit = reuse and c.list ~= nil
		and now ~= nil and c.ts ~= nil and now >= c.ts and (now - c.ts) < OFFSCREEN_IND_TTL_MS
		and c.player == player and c.px == px and c.py == py
		and c.level == level and c.map == map
		and c.mx == mx and c.my == my and c.dx == dx and c.dy == dy
		and c.scx == scx and c.scy == scy and c.zoom == zoom
		and c.turn == turn and c.layout == L and c.targeting == targeting
		and c.safe_x == sx and c.safe_y == sy and c.safe_w == sw and c.safe_h == sh
		and c.avoid_n == avoid_n
	if hit and avoid_n > 0 then
		local ca = c.avoid
		for i = 1, avoid_n do
			local r = avoid_rects[i]
			local base = (i - 1) * 4
			if ca[base + 1] ~= (r and r.x) or ca[base + 2] ~= (r and r.y)
				or ca[base + 3] ~= (r and r.w) or ca[base + 4] ~= (r and r.h) then
				hit = false
				break
			end
		end
	end
	if hit then
		local cl = c.list
		for i = 1, #cl do
			local ind = cl[i]
			local e = ind and ind.entity
			if not isCachedIndicatorEntityValid(e, player, level, map)
				or e.x ~= ind._cached_x or e.y ~= ind._cached_y then
				c.hostiles = indicatorHostiles(player, level)
				hit = false
				break
			end
		end
	end
	if hit then
		return c.list
	end
	local list = _M.computeOffscreenIndicators(player, level, safe, nil, avoid_rects, c.hostiles)
	for i = 1, #list do
		local ind = list[i]
		local e = ind and ind.entity
		if e then
			ind._cached_x, ind._cached_y = e.x, e.y
		end
	end
	c.list = list
	c.ts = now
	c.player, c.px, c.py = player, px, py
	c.level, c.map = level, map
	c.mx, c.my, c.dx, c.dy, c.scx, c.scy, c.zoom = mx, my, dx, dy, scx, scy, zoom
	c.turn, c.layout, c.targeting = turn, L, targeting
	c.safe_x, c.safe_y, c.safe_w, c.safe_h = sx, sy, sw, sh
	c.avoid_n = avoid_n
	local ca = c.avoid
	for i = 1, avoid_n do
		local r = avoid_rects[i]
		local base = (i - 1) * 4
		ca[base + 1] = r and r.x
		ca[base + 2] = r and r.y
		ca[base + 3] = r and r.w
		ca[base + 4] = r and r.h
	end
	return list
end

function _M:_drawSidebarBackdrop(L, bx, by, opacity)
	if L and L.is_sidebar and L.left_rail and L.right_rail and type(core) == "table" and core.display and core.display.drawQuad then
		local win_w, win_h = core.display.size()
		local gw = (game and game.w and game.w > 0) and game.w or (win_w or (L.safe.x + L.safe.w))
		local gh = (game and game.h and game.h > 0) and game.h or (win_h or (L.safe.y + L.safe.h))
		local lr_right = L.left_rail.x + L.left_rail.w
		local rr_left = L.right_rail.x
		local x, y = -(bx or 0), -(by or 0)
		opacity = opacity or 232
		-- Left rail backdrop (from x=0 through left_rail right edge, covering cutout)
		core.display.drawQuad(x, y, lr_right, gh, 10, 13, 20, opacity)
		core.display.drawQuad(x + lr_right - 1, y, 1, gh, 75, 90, 120, 210)
		-- Right rail backdrop (from right_rail left edge through gw)
		core.display.drawQuad(x + rr_left, y, math.max(0, gw - rr_left), gh, 10, 13, 20, opacity)
		core.display.drawQuad(x + rr_left, y, 1, gh, 75, 90, 120, 210)
	end
end

function _M:_hasAutofightVisibleHostile(player, level, map, cur_turn)
	if not (player and not player.dead and level) then return false end
	map = map or level.map
	cur_turn = (cur_turn ~= nil) and cur_turn or ((game and game.turn) or 0)
	local afc = self._autofight_hostile_cache
	local now = nowMs()
	if game and game._tick_time_sliced == true and afc
		and afc.at and now >= afc.at and (now - afc.at) < 150
		and afc.level == level and afc.map == map and afc.player == player then
		return afc.has_enemy == true, afc.nearest, afc.cheb
	end
	-- Instant actions can change the nearest enemy without advancing the turn.
	if afc and afc.changed == player.changed
		and afc.at and now - afc.at < 100 and afc.px == player.x and afc.py == player.y
		and (not afc.nearest or (not afc.nearest.dead and afc.tx == afc.nearest.x and afc.ty == afc.nearest.y))
		and afc.level == level and afc.map == map and afc.turn == cur_turn and afc.player == player then
		return afc.has_enemy == true, afc.nearest, afc.cheb
	end
	local nearest, cheb = _M.findNearestVisibleHostile(player, level)
	local has_enemy = nearest ~= nil
	self._autofight_hostile_cache = {
		level = level,
		map = map,
		turn = cur_turn,
		player = player,
		changed = player.changed,
		has_enemy = has_enemy, nearest = nearest, cheb = cheb,
		at = now, px = player.x, py = player.y, tx = nearest and nearest.x, ty = nearest and nearest.y,
	}
	return has_enemy, nearest, cheb
end

function _M.targetOutlineColor(info)
	if not info.valid or info.aim_state == "red" then return 255,0,0 end
	if info.aim_state == "unknown" or info.aim_state == "warning" or info.visibility_text then return 255,255,0 end
	return 64,144,255
end

local function drawTileHighlight(area, x, y, w, h, r, g, b, fill, edge)
	local x0, y0 = math.floor(x), math.floor(y)
	local x1, y1 = x0 + math.max(8, math.floor(w)), y0 + math.max(8, math.floor(h))
	if area then
		x0, y0 = math.max(x0, area.x), math.max(y0, area.y)
		x1, y1 = math.min(x1, area.x + area.w), math.min(y1, area.y + area.h)
	end
	local tw, th = x1 - x0, y1 - y0
	if tw <= 0 or th <= 0 then return end
	local bw = math.min(2, tw, th)
	local dq = core.display.drawQuad
	dq(x0, y0, tw, th, r, g, b, fill)
	dq(x0, y0, tw, bw, r, g, b, edge)
	dq(x0, y1 - bw, tw, bw, r, g, b, edge)
	dq(x0, y0, bw, th, r, g, b, edge)
	dq(x1 - bw, y0, bw, th, r, g, b, edge)
end

local function castStatus(info)
	if not info.valid then return "X", 0.42, 0.44, 0.48 end
	if info.warning_text then return "!", 1.0, 0.74, 0.28 end
	return "OK", 0.34, 0.90, 0.46
end

function _M:_drawTargetCast(rect, id, info)
	local _, r, g, b = castStatus(info)
	self:_drawButton(rect, mobileLabel("CAST", "施放"), {
		id = id,
		color = {r, g, b},
		text_color = info.valid and {1, 1, 1} or {0.75, 0.75, 0.78},
		alpha = info.valid and 0.94 or 0.52,
	})
end

function _M:_drawHotkeyAim(hk, player, info)
	local slot = self._targeting_hotkey_slot
	if not hotkeySnapMatches(self._targeting_hotkey_snap, player, slot) then return end
	local idx = slot - ((player.hotkey_page or 1) - 1) * 12 - self:_getCurrentHotbarOffset() - 1
	if idx < 0 or idx >= hk.cols * hk.rows or slot > 12 * _M.getEffectiveMobileHotkeyPages(player) then return end
	local s = hk.slot_s
	local x, y = hk.x + idx % hk.cols * s, hk.y + math.floor(idx / hk.cols) * s
	local mark, r, g, b = castStatus(info)
	local dq = core.display.drawQuad
	local bw = math.max(2, math.floor(s / 24))
	r, g, b = math.floor(r * 255), math.floor(g * 255), math.floor(b * 255)
	dq(x, y, s, bw, r, g, b, 245)
	dq(x, y + s - bw, s, bw, r, g, b, 245)
	dq(x, y, bw, s, r, g, b, 245)
	dq(x + s - bw, y, bw, s, r, g, b, 245)
	-- Leave the central cooldown and the bottom-right count visible.
	local w, h = math.max(10, math.floor(s * 0.48)), math.max(8, math.floor(s * 0.32))
	dq(x + bw, y + s - bw - h, w, h, 10, 14, 20, 245)
	if s < 32 then
		-- Pixel strokes stay legible in an 8 by 6 area without a symbol font.
		local u = x + bw + math.floor((w - 8) / 2)
		local v = y + s - bw - h + math.floor((h - 6) / 2)
		if mark == "!" then
			dq(u+3, v, 2, 4, 255, 255, 255, 255)
			dq(u+3, v+5, 2, 1, 255, 255, 255, 255)
		elseif mark == "X" then
			for i=0,4 do
				dq(u+1+i, v+i, 2, 2, 255, 255, 255, 255)
				dq(u+5-i, v+i, 2, 2, 255, 255, 255, 255)
			end
		else
			for i=0,6 do
				dq(u+i, v+4-math.abs(i-2), 2, 2, 255, 255, 255, 255)
			end
		end
		return
	end
	self:_drawCenteredText(mark, x + bw, y + s - bw - h, w, h, false, 1, 1, 1, 1)
end

function _M:_drawAutoFightButton(rect, plan, has_enemy, targeting, info)
	if targeting and info and self:_autoFightAim() then
		return self:_drawTargetCast(rect, "mobile_autofight", info)
	end
	local kind = plan and plan.kind
	local color = has_enemy and AF_COLOR_COMBAT or AF_COLOR_IDLE
	local alpha = targeting and 0.24 or (has_enemy or kind == "stop") and 0.88 or 0.34
	local label = kind == "shoot" and mobileLabel("SHT", "射") or kind == "move" and mobileLabel("MOV", "进")
		or kind == "attack" and mobileLabel("ATK", "攻") or kind == "stop" and mobileLabel("Stop", "停")
		or mobileLabel("HLD", "停")
	local t = kind == "skill" and plan.talent
	local icon = t and t.display_entity
	local tiles = self.hotkeys_display_icons and self.hotkeys_display_icons.tiles
	local draw_icon = icon and icon.toScreen
	if kind == "skill" then
		label = mobileLabel("SKL", "技")
		if t and t.name then
			local name = tostring(t.name):gsub("#[^#]*#", "")
			label = name:match("^%a%a%a") or name:match("^.[\128-\191]*") or label
		end
	end
	self:_drawButton(rect, draw_icon and "" or label, btnOpts("mobile_autofight", alpha, color, nil, targeting and 0.24 or nil))
	if not plan or targeting then return end
	local x, y, w, h = rect.x, rect.y, rect.w, rect.h
	local size = math.min(w, h) - 4
	local dq = core.display and core.display.drawQuad
	if draw_icon and size > 0 then
		local ix, iy = x + math.floor((w-size)/2), y + math.floor((h-size)/2)
		icon:toScreen(tiles, ix, iy, size, size)
		if plan.reason and dq then dq(ix, iy, size, size, 0, 0, 0, 145) end
	end
	local badge = math.max(10, math.floor(size * 0.45))
	if kind == "skill" then
		if dq then dq(x, y, badge, badge, 12, 18, 26, 220) end
		self:_drawCenteredText(mobileLabel("+", "定"), x, y, badge, badge, false, 0.7, 0.9, 1, 1)
	end
	local status = plan.cooldown and plan.cooldown > 0 and tostring(plan.cooldown)
		or plan.reason and "×" or plan.aim and "⚠"
	if status and (kind == "skill" or kind == "shoot" or kind == "attack" or kind == "move") then
		local bw = math.min(w, math.floor(badge * 1.3))
		local bx, by = x + w - bw, y + h - badge
		if dq then dq(bx, by, bw, badge, 12, 18, 26, 235) end
		if status == "⚠" and dq then
			-- Bundled fonts lack U+26A0. Draw the triangle behind a plain exclamation mark.
			for row = 0, badge - 1 do
				local inset = math.floor((badge - row - 1) * bw / (2 * badge))
				dq(bx + inset, by + row, bw - inset * 2, 1, 255, 181, 38, 255)
			end
			self:_drawCenteredText("!", bx, by + 2, bw, badge - 2, false, 0, 0, 0, 1)
		else
			self:_drawCenteredText(status, bx, by, bw, badge, false, 1, 1, 1, 1)
		end
	end
end

function _M:_autoActionLabel(rect, active, label, short)
	if active then return isZhLocale() and _t"Stop action" or "Stop" end
	local font = self._label_font
	if not rect or not font or not font.size then return short end
	-- Use the same four-pixel inset as _drawCenteredText, before scaling.
	local cached = self._label_cache and self._label_cache["t:" .. label]
	local width = cached and cached.fw or font:size(label)
	return width <= rect.w - 4 and label or short
end

function _M:_drawHotkeyPageButton(rect, text)
	self:_drawButton(rect, "", btnOpts("mobile_page_label", 0.72, SYS_BTN_COLOR))
	local x, y, w, h = rect.x, rect.y, rect.w, rect.h
	local size = math.max(2, math.min(6, math.floor(math.min(w, h) / 6)))
	local tw, th = w, h
	local cx, cy
	local font = self._label_font
	local cached = self._label_cache and self._label_cache["t:" .. text]
	local width = cached and cached.fw or (font and font.size and font:size(text)) or w
	-- Stack the marker on narrow floating controls if that leaves a full line.
	if width > w - 2 * size - 6 and h >= size + 11 then
		th = h - size - 2
		cx, cy = x + math.floor(w / 2), y + th
	else
		size = math.min(size, math.floor((w - 8) / 2))
		tw = w - 2 * size
		cx, cy = x + tw + size - 1, y + math.floor((h - size) / 2)
	end
	self:_drawCenteredText(text, x, y, tw, th, false, 0.90, 0.94, 1.0, 0.92)
	-- Some bundled fonts lack a down triangle.
	local quad = core.display.drawQuad
	if quad then
		for row = 0, size - 1 do
			local half = size - row - 1
			quad(cx - half, cy + row, half * 2 + 1, 1, 181, 208, 234, 230)
		end
	end
end

local stockCenteredText = _M._drawCenteredText
local slotTint = {0.55, 0.60, 0.70}
local directionTints = {[5]=DPAD_TINT_CENTER}

function _M:_canGroupMobileFrames()
	return UI.tryDrawFrameGrid and self._drawCenteredText == stockCenteredText
		and not (game and game.mouse and game.mouse.drag)
		and not self._hk_pressed_page_slot and not (self.hotkeys_display and self.hotkeys_display.cur_sel)
end

function _M:_drawHotbarOutlines(hk, player)
	local page = (player and player.hotkey_page) or 1
	local off = self:_getCurrentHotbarOffset()
	local base_slot = (page - 1) * 12 + off
	local max_slot = 12 * _M.getEffectiveMobileHotkeyPages(player)
	local hk_map = player and player.hotkey
	local any_bound = false
	if hk_map then
		for r = 0, hk.rows - 1 do
			for c = 0, hk.cols - 1 do
				local slot_idx = base_slot + r * hk.cols + c + 1
				if slot_idx <= max_slot and hk_map[slot_idx] then
					any_bound = true
					break
				end
			end
			if any_bound then break end
		end
	end
	if any_bound then
		local sbatch = self._empty_slot_batch
		if not sbatch then sbatch = {}; self._empty_slot_batch = sbatch end
		local sn = 0
		for r = 0, hk.rows - 1 do
			for c = 0, hk.cols - 1 do
				local slot_idx = base_slot + r * hk.cols + c + 1
				if slot_idx <= max_slot and not hk_map[slot_idx] then
					sn = sn + 1
					local sp = sbatch[sn]
					if not sp then sp = {}; sbatch[sn] = sp end
					sp.x, sp.y = hk.x + c * hk.slot_s, hk.y + r * hk.slot_s
					sp.w, sp.h = hk.slot_s, hk.slot_s
					sp.r, sp.g, sp.b, sp.a = 0.55, 0.60, 0.70, 0.28
				end
			end
		end
		if sn > 0 then
			if UI.drawFrameBatch then
				UI:drawFrameBatch(self._frames.slot, sbatch, sn)
			else
				for i = 1, sn do
					local sp = sbatch[i]
					UI:drawFrame(self._frames.slot, sp.x, sp.y, sp.r, sp.g, sp.b, sp.a, sp.w, sp.h)
				end
			end
			for i = 1, sn do
				local sp = sbatch[i]
				self:_drawCenteredText("+", sp.x, sp.y, sp.w, sp.h, false, 0.65, 0.72, 0.85, 0.38)
			end
		end
		return
	end
	local count = math.min(max_slot - base_slot, hk.cols * hk.rows)
	local grouped = count > 1 and self:_canGroupMobileFrames() and
		UI:tryDrawFrameGrid(self._frames.slot, hk.x, hk.y, hk.slot_s, hk.cols, count, 0, slotTint, 0.28)
	for r = 0, hk.rows - 1 do
		for c = 0, hk.cols - 1 do
			local slot_idx = base_slot + r * hk.cols + c + 1
			if slot_idx <= max_slot then
				local sx0 = hk.x + c * hk.slot_s
				local sy0 = hk.y + r * hk.slot_s
				if not grouped then
					UI:drawFrame(self._frames.slot, sx0, sy0, 0.55, 0.60, 0.70, 0.28, hk.slot_s, hk.slot_s)
				end
				self:_drawCenteredText("+", sx0, sy0, hk.slot_s, hk.slot_s, false, 0.65, 0.72, 0.85, 0.38)
			end
		end
	end
end

function _M:_drawDirectionCells(dp, now)
	local grouped = self:_canGroupMobileFrames()
	if grouped then
		for i = 1, #DPAD_CELLS do
			local id = DPAD_CELL_IDS[DPAD_CELLS[i].cell]
			if (self._btn_held and (self._btn_held[id] or 0) > 0)
				or (self._btn_pressed[id] and now < self._btn_pressed[id]) then
				grouped = false
				break
			end
		end
	end
	if grouped then
		grouped = UI:tryDrawFrameGrid(self._frames.btn, dp.x, dp.y, dp.cell, 3, 9, dp.gap, DPAD_TINT_DIR, 0.48, directionTints)
	end
	for i = 1, #DPAD_CELLS do
		local info = DPAD_CELLS[i]
		local cx = dp.x + info.col * (dp.cell + dp.gap)
		local cy = dp.y + info.row * (dp.cell + dp.gap)
		local cell_id = DPAD_CELL_IDS[info.cell] or ("mobile_dpad_" .. info.cell)
		local held_n = self._btn_held and self._btn_held[cell_id] or 0
		local pressed = (held_n > 0) or (self._btn_pressed[cell_id] and now < self._btn_pressed[cell_id])
		local frame = pressed and self._frames.btn_sel or self._frames.btn
		local tint = info.is_center and DPAD_TINT_CENTER or DPAD_TINT_DIR
		local alpha = pressed and 0.86 or 0.48
		if not grouped then UI:drawFrame(frame, cx, cy, tint[1], tint[2], tint[3], alpha, dp.cell, dp.cell) end
		local lbl = self._has_glyph_font and info.glyph or info.fallback
		self:_drawCenteredText(lbl, cx, cy, dp.cell, dp.cell, self._has_glyph_font, 1, 1, 1, pressed and 1 or 0.88)
	end
end

local function previewKnown(p)
	local map = p.map
	return not (game.target and game.target.active) and (not game.normal_key or game.key == game.normal_key)
		and not (p.player.dead or p.player.running or p.player.resting or game._tick_time_sliced)
		and p.kind ~= "unknown" and (not map.isBound or map:isBound(p.x, p.y))
		and ((map.seens and map.seens(p.x, p.y)) or (map.remembers and map.remembers(p.x, p.y)))
end

local function previewStyle(kind, compact)
	if compact then
		if kind == "trap" then return 245,155,45, mobileLabel("Trap · D-pad", "陷阱！用方向键") end
		if kind == "hazard" or kind == "hostile_hazard" then return 250,120,45, mobileLabel("Hazard! Retap tile", "危险！再点同格") end
		return 170,180,195, mobileLabel("Tap same tile", "再点同格确认")
	end
	if kind == "hostile" then return 235,65,65, mobileLabel("Tap same tile to attack", "再点同格攻击") end
	if kind == "hostile_hazard" then return 250,95,45, mobileLabel("Hazard! Tap same tile to attack", "危险地形！再点同格攻击") end
	if kind == "trap" then return 245,155,45, mobileLabel("Known trap (use D-pad)", "已知陷阱（请用方向键进入）") end
	if kind == "hazard" then return 250,120,45, mobileLabel("Hazard! Tap same tile to move", "危险地形！再点同格移动") end
	if kind == "walk" then return 65,225,195, mobileLabel("Tap same tile to move", "再点同格移动") end
	return 170,180,195, mobileLabel("Tap same tile to confirm", "再点同格确认")
end

function _M:_drawPreviewTile(p, L)
	local map = p.map
	local project = map.getDisplayedTileToScreen or map.getTileToScreen
	local tile = p.tile or {}
	p.tile = nil
	if not project or not (core and core.display and core.display.drawQuad) then return end
	local x, y = project(map, p.x, p.y, false)
	local w, h = getMapZoomedTileSize(map)
	local area = L.map_rect or L.safe
	if not x or not y or not rectsOverlap(x,y,w,h,area.x,area.y,area.w,area.h) then return end
	tile.x, tile.y, tile.w, tile.h = x, y, w, h
	p.tile = tile
	p.r, p.g, p.b, p.hint = previewStyle(p.kind)
	drawTileHighlight(L.map_rect, x, y, w, h, p.r, p.g, p.b, 46, 235)
end

-- Try the bottom center and both edges before moving above a blocker.
-- Only jump to obstacle boundaries, never search individual pixels.
local function previewPosition(area, obstacles, w, h, gap, compact)
	local left, right = area.x + gap, area.x + area.w - gap - w
	if left > right then return end
	local y = area.y + area.h - gap - h
	while y >= area.y + gap do
		local next_y
		for side = 1, compact and 3 + #obstacles or 3 do
			local edge = obstacles[side-3]
			local x = edge and math.ceil(edge.x + edge.w + gap)
				or side == 1 and math.floor((left + right)/2) or side == 2 and left or right
			x = util.bound(x, left, right)
			local above
			for i = 1, #obstacles do
				local r = obstacles[i]
				if r and r.w > 0 and r.h > 0 and rectsOverlap(x-gap,y-gap,w+2*gap,h+2*gap,r.x,r.y,r.w,r.h) then
					above = math.floor(r.y - h - gap)
					break
				end
			end
			if not above then return x, y end
			next_y = math.max(next_y or above, above)
		end
		y = next_y
	end
end

function _M:_drawPreviewHint(p, L, pills)
	local area = L.map_rect or L.safe
	local dp = (L.pill_bounds and L.pill_bounds.dp) or util.dp or identityDp
	local gap = math.max(3, math.floor(dp(4)))
	local project = p.map.getDisplayedTileToScreen or p.map.getTileToScreen
	local player = p.player_tile or {}
	p.player_tile = player
	player.x, player.y = project(p.map, p.px, p.py, false)
	player.w, player.h = p.tile.w, p.tile.h
	local obs = p.obstacles or {}
	p.obstacles = obs
	obs[1], obs[2] = p.tile, player.x and player.y and player or false
	obs[3], obs[4], obs[5] = L.zra_rect or false, L.map_effects_rect or false, self._last_sustain_toast_rect or false
	obs[6], obs[7], obs[8], obs[9] = L.tl_rect or false, L.tr_rect or false, L.bl_rect or false, L.br_rect or false
	obs[10] = L.log_rect or false
	local n = 10
	-- Minimalist wraps and clips the portrait row before registering its
	-- scaled hit boxes. Only live zones correspond to visible portraits.
	if not L.is_sidebar and self.party and game.mouse then
		local portraits = p.portraits or {}
		p.portraits = portraits
		for actor, entry in pairs(self.party) do
			local z = not actor.dead and findNamedMouseZone(game.mouse, entry[2])
			if z then
				n = n + 1
				local r = portraits[n] or {}
				portraits[n], obs[n] = r, r
				r.x, r.y, r.w, r.h = z.x1, z.y1, z.x2 - z.x1, z.y2 - z.y1
			end
		end
	end
	for _, r in ipairs(pills) do n=n+1 obs[n]=r end
	for _, r in ipairs(self._offscreen_indicators) do n=n+1 obs[n]=r end
	for i=n+1,#obs do obs[i]=nil end

	local h, bw = math.ceil(dp(46)), math.ceil(dp(72))
	local w = math.min(math.floor(dp(220)), area.w - 2*gap - bw - gap)
	local x, y
	local label = p.hint
	if w >= dp(160) and previewKnown(p) then
		x, y = previewPosition(area, obs, w + gap + bw, h, gap)
		if not x and w > dp(160) then
			w = math.floor(dp(160))
			x, y = previewPosition(area, obs, w + gap + bw, h, gap)
		end
	end
	if x then
		local bx = x + w + gap
		local button = p.button
		if not button or button ~= self._preview_inspect or button.x ~= bx or button.y ~= y or button.w ~= bw or button.h ~= h then
			self:_hidePreviewInspect()
			button = {x=bx, y=y, w=bw, h=h}
			p.button, self._preview_inspect = button, button
		end
		self:_drawButton(button, mobileLabel("Inspect", "查看"), btnOpts("mobile_preview_inspect", 0.90, SYS_BTN_COLOR))
	else
		self:_hidePreviewInspect()
		h = math.max(20, math.floor(dp(26)))
		w = math.min(math.floor(dp(220)), area.w - 2*gap)
		x, y = previewPosition(area, obs, w, h, gap)
		if not x then
			w = math.min(w, math.floor(dp(128)))
			x, y = previewPosition(area, obs, w, h, 1)
		end
		if not x then
			-- Keep a warning even between the rails of a very small HUD.
			w, h = math.min(w, math.floor(dp(72))), math.max(16, math.floor(dp(16)))
			x, y = previewPosition(area, obs, w, h, 1, true)
			label = select(4, previewStyle(p.kind, true))
		end
		if not x or w < 20 then return end
	end
	local hint = p.hint_rect or {}
	hint.x, hint.y, hint.w, hint.h = x, y, w, h
	p.hint_rect, self._map_hint_rect = hint, hint
	local dq = core.display.drawQuad
	dq(x, y, w, h, 12, 16, 26, 200)
	dq(x, y, w, 1, p.r, p.g, p.b, 220)
	dq(x, y+h-1, w, 1, p.r, p.g, p.b, 220)
	self:_drawCenteredText(label, x+6, y, w-12, h, false, p.r/255, p.g/255, p.b/255, 1)
end

function _M:drawMobileOverlay(frame_now, guards_synced)
	if not self.layout then self:resetPlaces() end
	self:_ensureAssets()
	local L = self.layout
	local player = game and game.player
	local level = game and game.level
	local map = level and level.map
	local now = frame_now or nowMs()
	self._frame_now = now
	local targeting = self:isTargeting()

	self:_syncPanContext(player, level)
	if not guards_synced then
		self:updateLowHpGuard(player, now)
		self:updateSustainWatch(player, now)
	end
	if player and player.x and player.y then
		self._last_player_x, self._last_player_y = player.x, player.y
	end
	-- Fuse 5: Taking damage while offscreen in FREE_PAN immediately recenters on player
	if player and type(player.life) == "number" then
		local prev_life = self._last_observed_life
		self._last_observed_life = player.life
		if prev_life ~= nil and player.life < prev_life and not targeting and self:_isFreePanActive() and map and map.viewport then
			local sr = _M.computeTargetSafeTileRect(map, L)
			if not _M.isTileInSafeRect(player.x, player.y, map, sr, 0) then
				self:recenterMap()
			end
		end
	end
	if not targeting and self:_isFreePanActive() and map and not _M.isMapPannedFromPlayer(player, map) then
		self:_setCamMode("follow")
	end
	if self._last_combat_target then
		local lct = self._last_combat_target
		if lct.dead or (level and level.hasEntity and not level:hasEntity(lct)) then
			self._last_combat_target = nil
		end
	end
	if self._panned_hostile then
		local ph = self._panned_hostile
		if ph.dead or (level and level.hasEntity and not level:hasEntity(ph)) then
			self._panned_hostile = nil
		end
	end

	if targeting then
		self:clearMapTapPreview()
		if self._targeting_hotkey_snap and (self._targeting_hotkey_snap.player ~= player
			or self._targeting_hotkey_snap.session ~= ((game and game._target_session_id) or 0)) then
			self._targeting_hotkey_snap = nil
			self._targeting_hotkey_slot = nil
		end
	else
		self:clearTargetingSessionState()
	end

	local smart_alert_active, smart_alert_st
	if not targeting and player and level then
		smart_alert_active, smart_alert_st = self:getSmartMapAlertState(player, level, true)
	end

	-- Zero-footprint smart-mode alert border around map viewport (fades during 2-action cooldown)
	if smart_alert_active and _M.getMapTapMode() == "smart" and type(core) == "table" and core.display and core.display.drawQuad then
		local vr = (L.is_sidebar and L.map_rect) or L.safe
		if vr and vr.w > 4 and vr.h > 4 then
			local ba = 190
			if smart_alert_st and smart_alert_st.in_cooldown then
				ba = (smart_alert_st.cooldown_left == 1) and 70 or 115
			end
			local dq = core.display.drawQuad
			local bw = 2
			dq(vr.x, vr.y, vr.w, bw, 250, 175, 45, ba)
			dq(vr.x, vr.y + vr.h - bw, vr.w, bw, 250, 175, 45, ba)
			dq(vr.x, vr.y, bw, vr.h, 250, 175, 45, ba)
			dq(vr.x + vr.w - bw, vr.y, bw, vr.h, 250, 175, 45, ba)
		end
	end

	local mid_slice = (game and game._tick_time_sliced == true)
	if L.autofight_btn and not targeting and player and not player.dead and map and not (game.zone and game.zone.wilderness)
		and not (game.dialogs and #game.dialogs > 0) then
		local plan
		if mid_slice and self._af_preview and self._af_preview.context
			and self._af_preview.context.player == player
			and self._af_preview.context.level == level and self._af_preview.context.map == map then
			plan = self._af_preview
			if plan.target and (plan.target.dead
				or (level and level.hasEntity and not level:hasEntity(plan.target))
				or (player.reactionToward and player:reactionToward(plan.target) >= 0)) then
				plan = nil
				self._af_preview = nil
			end
		else
			plan = self:_autoFightPlan(player, true)
			self._af_preview = plan
		end
		local target = plan and plan.target
		local project = map.getDisplayedTileToScreen or map.getTileToScreen
		if target and project and core.display.drawQuad and not self._map_tap_preview and _M.isActorVisibleSafe(player, map, target) then
			local tw, th = getMapZoomedTileSize(map)
			local tx, ty = project(map, target.x, target.y, false)
			if tx and ty then drawTileHighlight(L.map_rect, tx, ty, tw, th, 255, 185, 76, 0, 160) end
			if plan.kind == "move" and plan.dx and plan.dy and not plan.reason then
				local sx, sy = project(map, player.x + plan.dx, player.y + plan.dy, false)
				if sx and sy then drawTileHighlight(L.map_rect, sx, sy, tw, th, 115, 206, 255, 30, 120) end
			end
		end
	else
		self._af_preview = nil
	end

	local reuse_slice_pills = mid_slice and not targeting and self._active_pills ~= nil
		and self._active_pills_player == player and self._active_pills_level == level
		and self._active_pills_layout == L and self._active_pills_zone_gen == (self._zone_gen or 0)
		and self._active_pills_map_panned == (self._map_panned == true)
	local pills = targeting and {} or (reuse_slice_pills and self._active_pills or _M.getContextPills(player, level, { map_panned = self._map_panned, alert_active = smart_alert_active, uiset = self }))
	self._map_hint_rect = nil
	if self._map_tap_preview then
		local p = self._map_tap_preview
		if not self:_isMapTapPreviewValid(p) or p.mode ~= _M.getMapTapMode() then
			self:clearMapTapPreview()
		else
			self:_drawPreviewTile(p, L)
		end
	end

	-- Minimal compact top-left player info card
	self:_drawPlayerCard(L, player)

	-- N148 / M4: Reuse current-frame precomputed targeting info strip rect if available
	local target_info, target_info_rect
	if targeting and L.targeting then
		local T = L.targeting
		local pre = self._frame_target_eval
		if pre and pre.layout == L then
			target_info = pre.info
			target_info_rect = pre.rect
		else
			target_info = _M.evaluateTarget(player, level, game and game.target)
			self._target_info = target_info

			local focus_y = nil
			local tile_to_screen = map and (map.getDisplayedTileToScreen or map.getTileToScreen)
			if tile_to_screen then
				if target_info.x and target_info.y then
					local _, ty = tile_to_screen(map, target_info.x, target_info.y, true)
					if ty then focus_y = ty end
				end
				if not focus_y and player and player.x and player.y then
					local _, py = tile_to_screen(map, player.x, player.y, true)
					if py then focus_y = py end
				end
			end
			target_info_rect = _M.computeTargetingInfoRect(L.safe, L, focus_y)
			T.info_rect = target_info_rect
			T.bar = target_info_rect
		end
	end

	-- Off-screen discovered hostile edge indicators (cached/throttled)
	local avoid_rects = self._avoid_rects
	if not avoid_rects then
		avoid_rects = {}
		self._avoid_rects = avoid_rects
	end
	local avoid_n = 0
	if targeting and L.targeting and not L.is_sidebar then
		avoid_n = 3
		avoid_rects[1] = L.tl_rect
		avoid_rects[2] = L.targeting.block_rect
		avoid_rects[3] = L.bl_rect
		if L.targeting.info_rect then
			avoid_n = 4
			avoid_rects[4] = L.targeting.info_rect
		end
	else
		avoid_n = 4
		avoid_rects[1] = L.tl_rect
		avoid_rects[2] = L.tr_rect
		avoid_rects[3] = L.bl_rect
		avoid_rects[4] = L.br_rect
		if targeting and L.targeting and L.targeting.info_rect then
			avoid_n = 5
			avoid_rects[5] = L.targeting.info_rect
		end
	end
	if L.zra_rect then
		avoid_n = avoid_n + 1
		avoid_rects[avoid_n] = L.zra_rect
	end
	for i = avoid_n + 1, #avoid_rects do
		avoid_rects[i] = nil
	end
	local indicators = self:_getOffscreenIndicators(player, level, map, L, targeting, avoid_rects, now)
	self._offscreen_indicators = indicators
	local ind_frame = self._frames and (self._frames.btn_sel or self._frames.btn)
	if ind_frame then
		for i = 1, #indicators do
			local ind = indicators[i]
			UI:drawFrame(ind_frame, ind.x, ind.y, 0.95, 0.24, 0.20, 0.88, ind.w, ind.h)
			local lbl = self._has_glyph_font and ind.glyph or ind.fallback
			self:_drawCenteredText(lbl, ind.x, ind.y, ind.w, ind.h, self._has_glyph_font, 1, 0.96, 0.90, 1)
		end
	end
	self:_syncOffscreenIndicatorZones(game and game.mouse, indicators)

	if self._frames and self._frames.slot and L.hotkeys then
		self:_drawHotbarOutlines(L.hotkeys, player)
	end

	if targeting and target_info and self._targeting_hotkey_slot and L.hotkeys and core and core.display and core.display.drawQuad then
		self:_drawHotkeyAim(L.hotkeys, player, target_info)
	end

	if L.levelup_btn and hasLevelupPoints(player) then
		self:_drawButton(L.levelup_btn, mobileLabel("UP", "升"), btnOpts("mobile_levelup",
			targeting and 0.35 or 0.86 + 0.12 * math.sin(now / 320), LEVELUP_COLOR, nil, targeting and 0.35 or nil))
	end
	if not (targeting and L.is_sidebar) then
		self:_drawButton(L.menu_btn, mobileLabel("Menu", "菜单"), btnOpts("mobile_menu", 0.78, SYS_BTN_COLOR))
		self:_drawButton(L.bag_btn, mobileLabel("Bag", "包"), btnOpts("mobile_bag", 0.74, SYS_BTN_COLOR))
		self:_drawButton(L.skills_btn, mobileLabel("Use", "技"), btnOpts("mobile_skills", 0.74, SYS_BTN_COLOR))
		if L.no_minimap and L.map_btn then
			self:_drawButton(L.map_btn, mobileLabel("Map", "图"), btnOpts("mobile_map", 0.74, SYS_BTN_COLOR))
		end
	end

	-- Bottom-left D-pad / Virtual Joystick or collapsed row
	if L.dpad_visible and L.dpad then
		if _M.isJoystickMode() then
			self:_drawJoystick(L.dpad)
		else
			self:_drawDirectionCells(L.dpad, now)
		end
	elseif L.wait_btn then
		self:_drawButton(L.wait_btn, mobileLabel("Wait", L.is_sidebar and "等 1 回合" or "等待"), btnOpts("mobile_wait", 0.68, WAIT_BTN_COLOR))
	end

	local running = player and player.running
	local resting = player and player.resting
	local wide_thresh = math.floor(((util and util.dp) and util.dp(68) or 68))
	local function isWideBtn(r) return r and r.w and r.w >= wide_thresh end
	local has_enemy = false
	if not targeting and player and not player.dead and level and not (game and game.zone and game.zone.wilderness)
		and not (game and game.dialogs and #game.dialogs > 0) then
		has_enemy = self:_hasAutofightVisibleHostile(player, level, level.map, (game and game.turn) or 0)
	end
	if L.dpad_toggle then
		local toggle_lbl = L.dpad_visible
			and (isWideBtn(L.dpad_toggle) and mobileLabel("Hide", "收起") or mobileLabel("Pad-", "收"))
			or (isWideBtn(L.dpad_toggle) and mobileLabel("Show", "展开") or mobileLabel("Pad+", "展"))
		self:_drawButton(L.dpad_toggle, toggle_lbl, btnOpts("mobile_dpad_toggle", 0.62, SYS_BTN_COLOR))
	end
	self:_drawButton(L.z_btn, self:_autoActionLabel(L.z_btn, running, _t"Explore", "Z"), btnOpts(
		"mobile_z",
		targeting and 0.24 or running and 0.88 or ((has_enemy or smart_alert_active) and 0.36 or 0.78),
		running and Z_COLOR_ON or Z_COLOR_OFF, nil, targeting and 0.24 or nil
	))
	self:_drawButton(L.r_btn, self:_autoActionLabel(L.r_btn, resting, _t"Rest", "R"), btnOpts(
		"mobile_r",
		targeting and 0.24 or resting and 0.88 or (has_enemy and 0.36 or 0.78),
		resting and R_COLOR_ON or R_COLOR_OFF, nil, targeting and 0.24 or nil
	))
	if L.autofight_btn then
		self:_drawAutoFightButton(L.autofight_btn, self._af_preview, has_enemy, targeting, target_info)
	end

	-- Always draw hotbar pagination (hotbar stays pinned during targeting)
	self:_drawButton(L.prev_btn, "<", btnOpts("mobile_prev_page", 0.72, SYS_BTN_COLOR))
	self:_drawButton(L.next_btn, ">", btnOpts("mobile_next_page", 0.72, SYS_BTN_COLOR))
	if L.page_label then
		self:_drawHotkeyPageButton(L.page_label, self:getHotkeyPageLabel(player))
	end

	self:_drawSustainDroppedToast(L, now, targeting)
	if targeting and L.targeting then
		if self._pill_snapshot then self:_clearContextPills() end
		self._active_pills = {}
		local T = L.targeting
		local info = target_info or _M.evaluateTarget(player, level, game and game.target)
		local ir = target_info_rect or T.info_rect

		-- Only supply a selection marker when Target has no native cursor.
		local tile_to_screen = map and (map.getDisplayedTileToScreen or map.getTileToScreen)
		local cursor = game.target and game.target.cursor
		if not (cursor and cursor.toScreen) and info and info.x and info.y and tile_to_screen
			and type(core) == "table" and core.display and core.display.drawQuad then
			local tsx, tsy = tile_to_screen(map, info.x, info.y, false)
			if tsx and tsy then
				local ztw, zth = 64, 64
				if map.getZoomedTileSize then
					ztw, zth = map:getZoomedTileSize()
				elseif map.tile_w and map.tile_h then
					local z = (type(map.zoom) == "number" and map.zoom > 0) and map.zoom or 1
					ztw, zth = map.tile_w * z, map.tile_h * z
				end
				local in_vp = true
				if L.is_sidebar and L.map_rect then
					local mr = L.map_rect
					in_vp = (tsx + ztw > mr.x and tsx < mr.x + mr.w and tsy + zth > mr.y and tsy < mr.y + mr.h)
				end
				if in_vp then
					local hr, hg, hb = _M.targetOutlineColor(info)
					drawTileHighlight(L.map_rect, tsx, tsy, ztw, zth, hr, hg, hb, 36, 240)
				end
			end
		end

		-- The status strip opens read-only details.
		if ir then
			if type(core) == "table" and core.display and core.display.drawQuad then
				core.display.drawQuad(ir.x, ir.y, ir.w, ir.h, 12, 16, 26, 152)
				core.display.drawQuad(ir.x, ir.y, ir.w, 1, 95, 115, 150, 170)
				core.display.drawQuad(ir.x, ir.y + ir.h - 1, ir.w, 1, 95, 115, 150, 170)
			elseif self._frames and self._frames.panel then
				UI:drawFrame(self._frames.panel, ir.x, ir.y, 0.16, 0.20, 0.30, 0.62, ir.w, ir.h)
			end

			info.tap_armed = sameTargetTap(self._targeting_last_tap_tile, info.x, info.y)
			local strip_text = _M.formatTargetingBannerText(info, ir.w - 12, nil, self._label_font)
			local tr, tg, tb = 0.96, 0.97, 1.0
			if info.warning_text then tr, tg, tb = 1.0, 0.72, 0.36 end
			if not info.valid then tr, tg, tb = 1.0, 0.45, 0.42 end

			local has_hp = not info.risk_text and ir.w >= math.max(360, math.floor(util.dp and util.dp(420) or 420)) and info.entity and info.life and info.max_life and info.max_life > 0
			if has_hp then
				local bar_w = math.max(58, math.min(110, math.floor(ir.w * 0.22)))
				local bar_h = math.max(10, math.min(14, ir.h - 10))
				local bar_x = ir.x + ir.w - bar_w - 8
				local bar_y = math.floor(ir.y + (ir.h - bar_h) * 0.5)
				local txt_w = math.max(40, bar_x - ir.x - 12)
				self:_drawCenteredText(strip_text, ir.x + 6, ir.y + 1, txt_w, ir.h - 2, false, tr, tg, tb, 1)
				local fr, fg, fb = 60, 200, 85
				if info.reaction == "hostile" then fr, fg, fb = 220, 48, 48
				elseif info.reaction == "neutral" then fr, fg, fb = 230, 190, 45
				end
				local hp_lbl = ("%d/%d"):format(math.floor(info.life + 0.5), math.floor(info.max_life + 0.5))
				self:_drawBar(bar_x, bar_y, bar_w, bar_h, info.life / info.max_life, fr, fg, fb, 36, 14, 16, "target_hp", hp_lbl)
			else
				self:_drawTargetingText(info, strip_text, ir, tr, tg, tb)
			end
		end

		-- Targeting controls: [Cancel] [<] [>] [CAST]
		self:_drawButton(T.cancel_btn, L.is_sidebar and "X" or mobileLabel("Cancel", "取消"), btnOpts("mobile_target_cancel", 0.90, CANCEL_BTN_COLOR))
		self:_drawButton(T.prev_btn, "<", btnOpts("mobile_target_prev", 0.88, CANCEL_BTN_COLOR))
		self:_drawButton(T.next_btn, ">", btnOpts("mobile_target_next", 0.88, CANCEL_BTN_COLOR))
		self:_drawTargetCast(T.cast_btn, "mobile_target_cast", info)
	else
		self._target_info = nil

		-- Dynamic context pills
		local placed = reuse_slice_pills and self._active_pills or self:_placeContextPills(pills)
		self._active_pills_player = player
		self._active_pills_level = level
		self._active_pills_layout = L
		self._active_pills_zone_gen = self._zone_gen or 0
		self._active_pills_map_panned = (self._map_panned == true)
		local preview = self._map_tap_preview
		if preview and preview.tile then self:_drawPreviewHint(preview, L, placed) end
		if not self._map_hint_rect then self:_hidePreviewInspect() end
		for i = 1, #placed do
			local p = placed[i]
			self:_drawButton(p, p.label, { id = "mobile_pill_" .. p.id, color = p.color, alpha = 0.86 })
		end
	end
end

local function bumpBtnHeld(self, id, delta)
	if not id then return end
	if not self._btn_held then self._btn_held = {} end
	local next_n = (self._btn_held[id] or 0) + delta
	if next_n > 0 then
		self._btn_held[id] = next_n
	else
		self._btn_held[id] = nil
	end
end

function _M:_drawJoystick(dp)
	if not (dp and type(core) == "table" and core.display and core.display.drawQuad) then return end
	local dq = core.display.drawQuad
	local js = self._joystick
	local active = js and js.active
	local active_dir = active and js.dir or nil
	local x, y, w, h = dp.x, dp.y, dp.w, dp.h
	local cx, cy = x + w * 0.5, y + h * 0.5
	local radius = math.min(w, h) * 0.5

	-- Translucent dark base pad & crisp border
	dq(x, y, w, h, 14, 18, 28, active and 185 or 140)
	local br, bg, bb, ba = active and 130 or 90, active and 175 or 115, active and 235 or 150, active and 220 or 170
	dq(x, y, w, 1, br, bg, bb, ba)
	dq(x, y + h - 1, w, 1, br, bg, bb, ba)
	dq(x, y, 1, h, br, bg, bb, ba)
	dq(x + w - 1, y, 1, h, br, bg, bb, ba)

	-- 8 outer directional ticks (active direction highlighted in warm gold)
	local tick_r = math.max(12, radius - 8)
	local tick_s = 6
	for i = 1, #JOYSTICK_DIRS do
		local d = JOYSTICK_DIRS[i]
		local rad = d.angle * math.pi / 180
		local tx = math.floor(cx + math.cos(rad) * tick_r - tick_s * 0.5)
		local ty = math.floor(cy + math.sin(rad) * tick_r - tick_s * 0.5)
		if active_dir == d.action then
			dq(tx - 1, ty - 1, tick_s + 2, tick_s + 2, 255, 210, 75, 245)
		else
			dq(tx, ty, tick_s, tick_s, 120, 140, 175, 135)
		end
	end

	-- Center deadzone indicator box
	local dz_r = math.max(10, math.floor(radius * 0.28))
	local dz_x, dz_y, dz_s = math.floor(cx - dz_r), math.floor(cy - dz_r), dz_r * 2
	dq(dz_x, dz_y, dz_s, dz_s, 28, 36, 52, 110)
	dq(dz_x, dz_y, dz_s, 1, 95, 115, 145, 145)
	dq(dz_x, dz_y + dz_s - 1, dz_s, 1, 95, 115, 145, 145)
	dq(dz_x, dz_y, 1, dz_s, 95, 115, 145, 145)
	dq(dz_x + dz_s - 1, dz_y, 1, dz_s, 95, 115, 145, 145)
	self:_drawCenteredText("·", dz_x, dz_y, dz_s, dz_s, false, 0.85, 0.9, 1.0, 0.78)

	-- Sliding thumb knob (snaps back to center on release)
	local kdx = (active and js.knob_dx) or 0
	local kdy = (active and js.knob_dy) or 0
	local knob_r = math.max(12, math.floor(radius * 0.28))
	local kx = math.floor(cx + kdx - knob_r)
	local ky = math.floor(cy + kdy - knob_r)
	local ks = knob_r * 2
	if active and active_dir then
		dq(kx, ky, ks, ks, 70, 165, 240, 215)
		dq(kx, ky, ks, 2, 255, 220, 110, 245)
		dq(kx, ky + ks - 2, ks, 2, 255, 220, 110, 245)
		dq(kx, ky, 2, ks, 255, 220, 110, 245)
		dq(kx + ks - 2, ky, 2, ks, 255, 220, 110, 245)
	else
		dq(kx, ky, ks, ks, 62, 78, 108, active and 200 or 155)
		dq(kx, ky, ks, 1, 150, 175, 215, 200)
		dq(kx, ky + ks - 1, ks, 1, 150, 175, 215, 200)
		dq(kx, ky, 1, ks, 150, 175, 215, 200)
		dq(kx + ks - 1, ky, 1, ks, 150, 175, 215, 200)
	end
end

function _M:unregisterMobileZones(mouse)
	if self._preview_mouse then self:_unregisterPreviewZone() end
	if self._pill_mouse then self:_unregisterPillZones() end
	self._zone_gen = (self._zone_gen or 0) + 1
	self._hk_pressed_slot = nil
	self._hk_pressed_page_slot = nil
	self._hk_pressed_finger = nil
	self._hk_armed_active = false
	self._hk_armed_slot = nil
	self._hk_armed_finger = nil
	self._hk_armed_gen = nil
	self:resetJoystickState()
	local m = mouse or (game and game.mouse)
	if not m or not m.unregisterZone then return end
	for i = 1, #self._mobile_zone_names do
		m:unregisterZone(self._mobile_zone_names[i])
	end
	self._mobile_zone_names = {}
	if type(self._offscreen_ind_zones) == "table" then
		for i = 1, #self._offscreen_ind_zones do
			m:unregisterZone(self._offscreen_ind_zones[i])
		end
		self._offscreen_ind_zones = {}
	end
	if type(self._offscreen_ind_targets) == "table" then
		for i = 1, #self._offscreen_ind_targets do
			self._offscreen_ind_targets[i] = nil
		end
	end
	if type(self._offscreen_ind_rects) == "table" then
		for i = 1, #self._offscreen_ind_rects do
			self._offscreen_ind_rects[i] = nil
		end
	end
	self._offscreen_ind_zone_gen = nil
	self._offscreen_ind_last_count = nil
	self._btn_held = {}
	self._dpad_finger_cells = {}
	self._dpad_cancelled_fingers = {}
	self._dpad_hold_cancelled = nil
	self._dpad_suppress_next_tap = nil
end

local OFFSCREEN_IND_ZNAMES = {}
local function getOffscreenIndZoneName(i)
	local name = OFFSCREEN_IND_ZNAMES[i]
	if not name then
		name = "mobile_offscreen_ind_" .. i
		OFFSCREEN_IND_ZNAMES[i] = name
	end
	return name
end

function _M:_syncOffscreenIndicatorZones(mouse, indicators)
	local m = mouse or (game and game.mouse)
	if not (m and m.registerZone and m.unregisterZone) then return end
	local prev = self._offscreen_ind_zones
	if not prev then
		prev = {}
		self._offscreen_ind_zones = prev
	end
	local count = (type(indicators) == "table") and #indicators or 0
	local zgen = self._zone_gen or 0
	local rects = self._offscreen_ind_rects
	if not rects then
		rects = {}
		self._offscreen_ind_rects = rects
	end
	local targets = self._offscreen_ind_targets
	if not targets then
		targets = {}
		self._offscreen_ind_targets = targets
	end

	-- Callbacks read targets by slot, so retargeting alone needs no mouse write.
	local same_registry = self._offscreen_ind_zone_gen == zgen and self._offscreen_ind_mouse == m
	self._offscreen_ind_mouse = m
	for i = count + 1, #prev do
		m:unregisterZone(prev[i])
		prev[i] = nil
		targets[i] = nil
	end
	local cbs = self._offscreen_ind_cbs
	if not cbs then
		cbs = {}
		self._offscreen_ind_cbs = cbs
	end
	for i = 1, count do
		local ind = indicators[i]
		targets[i] = ind
		local base = (i - 1) * 4
		if not same_registry or not prev[i] or rects[base + 1] ~= ind.x or rects[base + 2] ~= ind.y
			or rects[base + 3] ~= ind.w or rects[base + 4] ~= ind.h then
			rects[base + 1] = ind.x
			rects[base + 2] = ind.y
			rects[base + 3] = ind.w
			rects[base + 4] = ind.h

			local zname = getOffscreenIndZoneName(i)
			local cb = cbs[i]
			if not cb then
				cb = function(button, mx, my, xrel, yrel, bx, by, event)
					if button == "left" and event == "button" then
						local cur = self._offscreen_ind_targets and self._offscreen_ind_targets[i]
						if cur then
							self:panCameraToHostile(cur)
						end
					end
					return true
				end
				cbs[i] = cb
			end
			local updated = m.updateZone and m:updateZone(zname, ind.x, ind.y, ind.w, ind.h, cb, 1)
			local z = updated and m.getZone and m:getZone(zname) or nil
			if not updated then
				z = m:registerZone(ind.x, ind.y, ind.w, ind.h, cb, nil, zname, true, 1)
			end
			if type(z) == "table" then
				z.capture_key = zname
				z.pinchable = false
				z.allow_down = false
				z.touch_drag = false
			end
			prev[i] = zname
		end
	end
	self._offscreen_ind_zone_gen = zgen
	self._offscreen_ind_last_count = count
end

function _M:_registerTouchButton(mouse, name, rect, on_tap, capture_key, transient)
	if not rect or rect.w <= 0 or rect.h <= 0 then return end
	local zgen = self._zone_gen or 0
	local z
	local fct = function(button, mx, my, xrel, yrel, bx, by, event)
		if button == "left" and event == "button" then
			if transient and mouse.getZone and mouse:getZone(name) ~= z then return true end
			if rect.snapshot and (self._pill_snapshot ~= rect.snapshot or self:isTargeting()) then return true end
			self._btn_pressed[name] = nowMs() + 110
			on_tap(bx, by)
		end
		return true
	end
	z = mouse:registerZone(rect.x, rect.y, rect.w, rect.h, fct, nil, name, true)
	if z then
		z.capture_key = capture_key or name
		z.pinchable = false
		z.allow_down = false
		z.touch_drag = false
		z.on_long_press = function()
			if self:isTargeting() then self:clearTargetingLastTapTile() end
		end
		z.on_press = function(pressed)
			if (self._zone_gen or 0) ~= zgen then return end
			if transient and mouse.getZone and mouse:getZone(name) ~= z then return end
			if rect.snapshot and self._pill_snapshot ~= rect.snapshot then return end
			bumpBtnHeld(self, name, pressed and 1 or -1)
		end
	end
	if not transient then self._mobile_zone_names[#self._mobile_zone_names + 1] = name end
	return z
end

function _M:_registerPreviewInspect(mouse, rect)
	local capture = setmetatable({}, {__mode="v"})
	local z
	local function current()
		local p = self._map_tap_preview
		if p and p.button == rect and self._preview_inspect == rect and self:_isMapTapPreviewValid(p)
			and game.mouse == mouse and mouse:getZone("mobile_preview_inspect") == z
			and p.mode == _M.getMapTapMode() and previewKnown(p) then return p end
	end
	local function begin()
		captureGesture(capture)
		capture.preview = current()
		if capture.preview then capture.x, capture.y = capture.preview.x, capture.preview.y end
	end
	z = self:_registerTouchButton(mouse, "mobile_preview_inspect", rect, function()
		local tm = package.loaded["engine.TouchManager"]
		if not (tm and tm.isSynthesizing and tm:isSynthesizing()) then begin() end
		if not consumeGesture(capture) then return end
		local p = current()
		if not p or p ~= capture.preview or p.x ~= capture.x or p.y ~= capture.y then return end
		local project = p.map.getDisplayedTileToScreen or p.map.getTileToScreen
		if not project then return end
		local x, y = project(p.map, p.x, p.y, true)
		if not x or not y then return end
		self:clearMapTapPreview()
		self:openInspectCard(x, y, p.x, p.y, {read_only=true})
	end, nil, true)
	if not z then return end
	self._preview_mouse = mouse
	z.capture_key, z.single_finger_only = z, true
	local press = z.on_press
	z.on_press = function(pressed)
		press(pressed)
		-- TouchManager releases the visual press before dispatching the tap.
		if pressed then begin() end
	end
	z.on_long_press = function() capture.active = false end
end

function _M:_registerBagButton(mouse, rect)
	local generation = self._zone_gen
	local capture = setmetatable({}, {__mode="v"})
	local function dispatch(hold)
		if generation ~= self._zone_gen or not game or self:isTargeting() then return end
		local tm = package.loaded["engine.TouchManager"]
		if not hold and not (tm and tm.isSynthesizing and tm:isSynthesizing()) then
			-- Physical clicks have no touch DOWN callback.
			captureGesture(capture)
			capture.moving = false
		end
		if not consumeGesture(capture) or stopRunningOrResting() or capture.moving then return end
		triggerVirtual(hold and "USE_ITEM" or "SHOW_INVENTORY")
	end
	local z = self:_registerTouchButton(mouse, "mobile_bag", rect, function() dispatch(false) end)
	if not z then return end
	z.capture_key, z.single_finger_only = z, true
	local press = z.on_press
	z.on_press = function(pressed)
		press(pressed)
		if pressed then
			captureGesture(capture)
			capture.active = capture.active and not self:isTargeting() and not capture.player.no_inventory_access
			capture.moving = capture.active and (capture.player.running or capture.player.resting) and true or false
		end
	end
	z.on_long_press = function() dispatch(true) end
end

function _M:_registerAutoFightButton(mouse, rect)
	-- TouchManager handles drag cancellation and consumes long presses. Also
	-- reject stale releases if the zone was rebuilt or equipment changed.
	local generation = self._zone_gen
	local held, context, preview, targeting, aim
	local function valid()
		local player = game and game.player
		return not targeting and not held and generation == self._zone_gen and player and not player.dead and not self:isTargeting()
			and (not context or context == self:_autoFightContext(player))
	end
	local zone = self:_registerTouchButton(mouse, "mobile_autofight", rect, function()
		if targeting then
			if not held and generation == self._zone_gen and aim and aim == self:_autoFightAim() then
				aim = nil
				self:_castMobileTarget()
			end
			return
		end
		local shown = preview or self._af_preview
		if valid() and shown then self:performAutoFight(nil, shown) end
	end)
	if not zone then return end
	zone.capture_key = zone
	zone.single_finger_only = true
	local press = zone.on_press
	zone.on_press = function(pressed)
		press(pressed)
		if pressed then
			held, preview = false, self._af_preview
			targeting = self:isTargeting()
			aim = targeting and self:canConfirmMobileTarget() and self:_autoFightAim()
			context = not targeting and game and game.player and self:_autoFightContext(game.player)
		end
	end
	zone.on_long_press = function()
		if targeting then aim = nil return end
		if not valid() then return end
		held = true
		self:openAutoFightPicker(game.player)
	end
	return zone
end

-- Map actions can appear, move or disappear on a joystick step. Keep
-- their lifetimes independent of the fixed HUD and its captured fingers.
function _M:_syncMapActionZones(mouse, pills)
	if self._preview_inspect and self._preview_mouse ~= mouse then
		if self._preview_mouse then self:_unregisterPreviewZone() end
		self:_registerPreviewInspect(mouse, self._preview_inspect)
	end
	local old = self._registered_pills
	if #pills == 0 then
		if old then self:_unregisterPillZones() end
		return
	end
	if old and self._pill_mouse == mouse and #old == #pills then
		local same = true
		for i, p in ipairs(pills) do
			local prev = old[i]
			if prev.capture_key ~= p.capture_key or prev.x ~= p.x or prev.y ~= p.y or prev.w ~= p.w or prev.h ~= p.h then
				same = false
				break
			end
		end
		if same then return end
	end
	self:_unregisterPillZones()
	self._registered_pills, self._pill_mouse = pills, mouse
	for _, p in ipairs(pills) do
		self:_registerTouchButton(mouse, "mobile_pill_" .. p.id, p, function()
			self:_activateContextPill(p, p.snapshot)
		end, p.capture_key, true)
	end
end

function _M:syncMobileZones(mouse, force)
	local m = mouse or (game and game.mouse)
	if not m or not m.registerZone then return end
	if not self.layout then self:resetPlaces() end
	self:_ensurePlaymapHooks(m)
	local L = self.layout
	local targeting = self:isTargeting()
	local pills = targeting and {} or (self._active_pills or {})

	-- Flat scalar fingerprint of currently active mobile mode, card height,
	-- and targeting info rect (zero per-frame string allocations).
	local card_h = (L.portrait and L.portrait.h) or 0
	local is_joy = _M.isJoystickMode() and true or false
	local ir = (targeting and L.targeting and L.targeting.info_rect) or nil
	local ir_x = ir and (ir.x or 0) or -1
	local ir_y = ir and (ir.y or 0) or -1
	local ir_w = ir and (ir.w or 0) or -1
	local ir_h = ir and (ir.h or 0) or -1
	local has_levelup_points = hasLevelupPoints(game and game.player)
	syncCardWidth(L.player_card, L.portrait, L.levelup_btn, has_levelup_points)
	local sig = self._last_zone_sig
	local same_sig = sig and sig.levelup == has_levelup_points and sig.targeting == targeting and sig.is_joy == is_joy
		and sig.card_h == card_h and sig.ir_x == ir_x and sig.ir_y == ir_y and sig.ir_w == ir_w and sig.ir_h == ir_h

	-- Re-register if forced or a non-mobile zone was inserted above us.
	local top_non_mobile = m.areas and m.areas[1] and (not m.areas[1].name or m.areas[1].name:sub(1, 7) ~= "mobile_")
	if not force and not top_non_mobile and same_sig and #self._mobile_zone_names > 0 then
		if not targeting then self:_syncMapActionZones(m, pills) end
		return
	end
	if not sig then
		sig = {}
		self._last_zone_sig = sig
	end
	sig.levelup = has_levelup_points
	sig.targeting = targeting
	sig.is_joy = is_joy
	sig.card_h = card_h
	sig.ir_x = ir_x
	sig.ir_y = ir_y
	sig.ir_w = ir_w
	sig.ir_h = ir_h
	self:unregisterMobileZones(m)

	-- Keep playmap strictly bounded to map_rect in sidebar mode (full screen in floating)
	if m.getZone then
		local pz = m:getZone("playmap")
		if pz then
			if L.is_sidebar and L.map_rect then
				local mr = L.map_rect
				pz.x1, pz.y1, pz.x2, pz.y2 = mr.x, mr.y, mr.x + mr.w, mr.y + mr.h
			else
				local win_w, win_h = core.display.size()
				local gw = (game and game.w and game.w > 0) and game.w or (win_w or (L.safe.x + L.safe.w))
				local gh = (game and game.h and game.h > 0) and game.h or (win_h or (L.safe.y + L.safe.h))
				pz.x1, pz.y1, pz.x2, pz.y2 = 0, 0, gw, gh
			end
		end
	end

	-- M6/N187: Register empty-rail click blockers and explicitly demote them to the tail of
	-- m.areas (engine.Mouse:registerZone always prepends at index 1) so interactive Minimalist
	-- zones inside rails (gamelog, party, buffs, hotkeys) remain clickable while empty rail
	-- space absorbs clicks (playmap is already strictly bounded to map_rect).
	if L.is_sidebar and L.left_rail and L.right_rail then
		local absorb = function() return true end
		local function moveZoneToBack(mouse, zone)
			if not (mouse and mouse.areas and zone) then return end
			for i = #mouse.areas, 1, -1 do
				if mouse.areas[i] == zone then
					table.remove(mouse.areas, i)
					mouse.areas[#mouse.areas + 1] = zone
					return
				end
			end
		end
		local function addRailBlocker(name, r)
			if not r or r.w <= 0 or r.h <= 0 then return end
			local bz = m:registerZone(r.x, r.y, r.w, r.h, absorb, nil, name, false)
			if bz then
				bz.capture_key = name
				bz.pinchable = false
				bz.allow_down = false
				bz.touch_drag = false
				bz.on_long_press = function() end
				moveZoneToBack(m, bz)
			end
			self._mobile_zone_names[#self._mobile_zone_names + 1] = name
		end
		local move, skill = L.left_rail, L.right_rail
		if L.handedness == "left" then move, skill = skill, move end
		addRailBlocker("mobile_left_rail_bg", move)
		if L.hotkeys then
			local hk = L.hotkeys
			local rr = skill
			local top_h = math.max(0, hk.y - rr.y)
			if top_h > 0 then
				addRailBlocker("mobile_right_rail_bg_top", { x = rr.x, y = rr.y, w = rr.w, h = top_h })
			end
			local bot_y = hk.y + hk.h
			local bot_h = math.max(0, (rr.y + rr.h) - bot_y)
			if bot_h > 0 then
				addRailBlocker("mobile_right_rail_bg_bot", { x = rr.x, y = bot_y, w = rr.w, h = bot_h })
			end
		else
			addRailBlocker("mobile_right_rail_bg", skill)
		end
	end

	-- Portrait -> CharacterSheet
	self:_registerTouchButton(m, "mobile_portrait", L.portrait, function()
		triggerVirtual("SHOW_CHARACTER_SHEET")
	end)

	if has_levelup_points then
		self:_registerTouchButton(m, "mobile_levelup", L.levelup_btn, function()
			if self:isTargeting() or not hasLevelupPoints(game.player) then return end
			stopRunningOrResting()
			triggerVirtual("LEVELUP")
		end)
	end

	if not targeting or not L.is_sidebar or L.minimap_rect then
		local held = false
		local mz = self:_registerTouchButton(m, L.no_minimap and "mobile_map" or "mobile_minimap",
			L.map_btn or L.minimap_rect, function()
				if held or self:isTargeting() then return end
				stopRunningOrResting()
				self:openFullMap()
			end)
		if mz then
			mz.on_long_press = function()
				if held or self:isTargeting() then return end
				held = true
				if util and util.haptic then util.haptic(0) end
				self:toggleMinimap()
			end
		end
	end
	if not (targeting and L.is_sidebar) then
		self:_registerTouchButton(m, "mobile_menu", L.menu_btn, function()
			triggerVirtual("EXIT")
		end)
		self:_registerBagButton(m, L.bag_btn)
		self:_registerTouchButton(m, "mobile_skills", L.skills_btn, function()
			triggerVirtual("USE_TALENTS")
		end)
	end
	-- D-pad or Virtual 8-way Joystick
	if L.dpad_visible and L.dpad then
		local dp = L.dpad
		if _M.isJoystickMode() then
			local cx, cy = dp.x + dp.w * 0.5, dp.y + dp.h * 0.5
			local radius = math.min(dp.w, dp.h) * 0.5
			local deadzone = math.max(10, radius * 0.28)
			local max_knob = math.max(12, radius - math.max(12, radius * 0.28))
			local function clampKnob(dx, dy)
				local dist = math.sqrt(dx * dx + dy * dy)
				if dist > max_knob and dist > 0 then
					local s = max_knob / dist
					return dx * s, dy * s
				end
				return dx, dy
			end
			if not self._joystick then self:resetJoystickState() end
			local jz = self:_registerTouchButton(m, "mobile_joystick", dp, function(bx, by)
				if isInputFrozenByWarning() then
					self:resetJoystickState()
					return
				end
				local js = self._joystick
				if js and js.active then return end
				if _M.quantizeJoystickDir((bx or (dp.w * 0.5)) - dp.w * 0.5, (by or (dp.h * 0.5)) - dp.h * 0.5, deadzone, nil) ~= nil then
					if js then js.last_press_crossed = false end
					return
				end
				if js and js.last_press_crossed then
					js.last_press_crossed = false
					return
				end
				if self:isTargeting() then return end
				if stopRunningOrResting() then return end
				self:clearMapTapPreview()
				triggerVirtual("MOVE_STAY")
			end, "mobile_joystick")
			if jz then
				local jz_gen = self._zone_gen or 0
				jz.single_finger_only = true
				jz.touch_drag = true
				jz.hold_no_long_press = true
				jz.pinchable = false
				jz.allow_down = false
				jz.on_long_press = nil
				jz.on_press = function(pressed, gx, gy, _, finger_key)
					if (self._zone_gen or 0) ~= jz_gen then return end
					if not self._joystick then self:resetJoystickState() end
					local js = self._joystick
					if pressed then
						if isInputFrozenByWarning() then
							self:resetJoystickState()
							return
						end
						-- M17: capture strictly one finger; ignore any second finger while owned
						if js.finger_key ~= nil then return end
						local now = nowMs()
						local dx, dy = (gx or cx) - cx, (gy or cy) - cy
						local kdx, kdy = clampKnob(dx, dy)
						local dir = _M.quantizeJoystickDir(dx, dy, deadzone, nil)
						js.active = true
						js.mode = "press"
						js.dragging = false
						js.finger_key = finger_key
						js.handoff_finger_key = nil
						js.knob_dx, js.knob_dy = kdx, kdy
						js.dir = dir
						js.crossed_deadzone = (dir ~= nil)
						js.last_press_crossed = (dir ~= nil)
						js.consumed_until_up = false
						js._press_handoff_t = nil
						if dir then
							self:_dispatchJoystickDir(dir)
							if util and util.haptic then util.haptic(0) end
							js.next_repeat_t = js.consumed_until_up and 0 or (now + 260)
						else
							js.next_repeat_t = 0
						end
					else
						if not js.active or js.finger_key ~= finger_key then return end
						local saved_dir = js.dir
						local saved_crossed = js.crossed_deadzone
						local saved_consumed = js.consumed_until_up
						local saved_next_t = js.next_repeat_t
						local saved_t = nowMs()
						js._press_handoff_dir = saved_dir
						js._press_handoff_crossed = saved_crossed
						js._press_handoff_consumed = saved_consumed
						js._press_handoff_next_t = saved_next_t
						js._press_handoff_t = saved_t
						if js.mode == "press" then
							self:resetJoystickState()
							-- Preserve handoff token for immediate PENDING -> DRAGGING transition of the same finger
							js.handoff_finger_key = finger_key
							js._press_handoff_dir = saved_dir
							js._press_handoff_crossed = saved_crossed
							js._press_handoff_consumed = saved_consumed
							js._press_handoff_next_t = saved_next_t
							js._press_handoff_t = saved_t
						end
					end
				end
				jz.on_touch_drag = function(gx, gy, _, _, phase, _, _, finger_key)
					if (self._zone_gen or 0) ~= jz_gen then return end
					if not self._joystick then self:resetJoystickState() end
					local js = self._joystick
					if phase == "end" or phase == "cancel" then
						if js.finger_key ~= finger_key then return end
						js._press_handoff_dir = nil
						js._press_handoff_crossed = false
						js._press_handoff_consumed = false
						js._press_handoff_next_t = 0
						js._press_handoff_t = nil
						self:resetJoystickState()
						return
					end
					if isInputFrozenByWarning() then
						self:resetJoystickState()
						return
					end
					if phase == "start" then
						local can_claim
						if finger_key ~= nil then
							-- M17: real touch finger must already own the press or handoff; rejected 2nd finger cannot hijack later
							can_claim = (finger_key == js.finger_key) or (finger_key == js.handoff_finger_key)
						else
							can_claim = (js.finger_key == nil and js.handoff_finger_key == nil)
						end
						if not can_claim then return end
						local now = nowMs()
						local prev_dir = js.dir
						local was_crossed = js.crossed_deadzone
						if js._press_handoff_t and (now - js._press_handoff_t) <= 80 and finger_key ~= nil and finger_key == js.handoff_finger_key then
							prev_dir = js._press_handoff_dir
							was_crossed = js._press_handoff_crossed
							js.consumed_until_up = js._press_handoff_consumed == true
							js.next_repeat_t = js._press_handoff_next_t or 0
							js._press_handoff_t = nil
						end
						js.finger_key = finger_key
						js.handoff_finger_key = nil
						js.dragging = true
						local dx, dy = (gx or cx) - cx, (gy or cy) - cy
						local kdx, kdy = clampKnob(dx, dy)
						local dir = _M.quantizeJoystickDir(dx, dy, deadzone, prev_dir)
						js.active = true
						js.mode = "drag"
						js.knob_dx, js.knob_dy = kdx, kdy
						js.dir = dir
						if dir then
							js.crossed_deadzone = true
							js.last_press_crossed = true
							if js.consumed_until_up then
								js.next_repeat_t = 0
							elseif not was_crossed then
								self:_dispatchJoystickDir(dir)
								if util and util.haptic then util.haptic(0) end
								js.next_repeat_t = js.consumed_until_up and 0 or (now + 260)
							elseif dir ~= prev_dir then
								self:_dispatchJoystickDir(dir)
								js.next_repeat_t = js.consumed_until_up and 0 or (now + 180)
							elseif not js.next_repeat_t or js.next_repeat_t <= 0 then
								js.next_repeat_t = now + 260
							end
						else
							js.consumed_until_up = false
							js.crossed_deadzone = false
							js.next_repeat_t = 0
						end
					elseif phase == "move" then
						if not js.dragging or js.finger_key ~= finger_key then return end
						local now = nowMs()
						local prev_dir = js.dir
						local was_crossed = js.crossed_deadzone
						local dx, dy = (gx or cx) - cx, (gy or cy) - cy
						local kdx, kdy = clampKnob(dx, dy)
						local dir = _M.quantizeJoystickDir(dx, dy, deadzone, prev_dir)
						js.active = true
						js.mode = "drag"
						js.knob_dx, js.knob_dy = kdx, kdy
						js.dir = dir
						if dir then
							js.crossed_deadzone = true
							js.last_press_crossed = true
							if js.consumed_until_up then
								js.next_repeat_t = 0
							elseif not was_crossed then
								self:_dispatchJoystickDir(dir)
								if util and util.haptic then util.haptic(0) end
								js.next_repeat_t = js.consumed_until_up and 0 or (now + 260)
							elseif dir ~= prev_dir then
								self:_dispatchJoystickDir(dir)
								js.next_repeat_t = js.consumed_until_up and 0 or (now + 180)
							elseif not js.next_repeat_t or js.next_repeat_t <= 0 then
								js.next_repeat_t = now + 260
							end
						else
							js.consumed_until_up = false
							js.crossed_deadzone = false
							js.next_repeat_t = 0
						end
					end
				end
			end
		else
			local dz = self:_registerTouchButton(m, "mobile_dpad", dp, function(bx, by)
				if isInputFrozenByWarning() then
					self:resetJoystickState()
					return
				end
				if self._dpad_suppress_next_tap or self._dpad_hold_cancelled then
					self._dpad_suppress_next_tap = nil
					self._dpad_hold_cancelled = nil
					return
				end
				local action, cell = _M.mapDpadPoint(bx, by, dp.w, dp.h)
				if not action then return end
				self._btn_pressed["mobile_dpad_" .. cell] = nowMs() + 110
				if self:isTargeting() then
					if action == "MOVE_STAY" then return end
					local act = (game and game.isMobileMeleeInstantDirTarget and game:isMobileMeleeInstantDirTarget())
						and action or ("RUN_" .. action:sub(6))
					if game and game.targetmode_key and game.targetmode_key.triggerVirtual then
						game.targetmode_key:triggerVirtual(act)
					end
					return
				end
				if stopRunningOrResting() then return end
				self:clearMapTapPreview()
				triggerVirtual(action)
			end, "mobile_dpad")
			if dz then
				local dz_gen = self._zone_gen or 0
				dz.on_press = function(pressed, gx, gy, _, finger_key)
					if (self._zone_gen or 0) ~= dz_gen then return end
					if not self._dpad_finger_cells then self._dpad_finger_cells = {} end
					if not self._dpad_cancelled_fingers then self._dpad_cancelled_fingers = {} end
					local fk = finger_key or "_default"
					if pressed then
						self._dpad_cancelled_fingers[fk] = nil
						self._dpad_hold_cancelled = nil
						self._dpad_suppress_next_tap = nil
						local prev = self._dpad_finger_cells[fk]
						if prev then bumpBtnHeld(self, "mobile_dpad_" .. prev, -1) end
						local bx, by = (gx or 0) - dp.x, (gy or 0) - dp.y
						local _, cell = _M.mapDpadPoint(bx, by, dp.w, dp.h)
						self._dpad_finger_cells[fk] = cell
						if cell then bumpBtnHeld(self, "mobile_dpad_" .. cell, 1) end
					else
						if self._dpad_cancelled_fingers[fk] then
							self._dpad_cancelled_fingers[fk] = nil
							self._dpad_suppress_next_tap = true
							if next(self._dpad_cancelled_fingers) == nil then
								self._dpad_hold_cancelled = nil
							end
						end
						local prev = self._dpad_finger_cells[fk]
						if prev then
							self._dpad_finger_cells[fk] = nil
							bumpBtnHeld(self, "mobile_dpad_" .. prev, -1)
						end
					end
				end
				dz.on_long_press = function(gx, gy)
					if isInputFrozenByWarning() then
						self:resetJoystickState()
						return
					end
					if self._dpad_suppress_next_tap or self._dpad_hold_cancelled then
						self._dpad_suppress_next_tap = nil
						self._dpad_hold_cancelled = nil
						return
					end
					if self:isTargeting() then
						self:clearTargetingLastTapTile()
						return
					end
					local bx, by = gx - dp.x, gy - dp.y
					local action, cell = _M.mapDpadPoint(bx, by, dp.w, dp.h)
					if not action or action == "MOVE_STAY" then return end
					self._btn_pressed["mobile_dpad_" .. cell] = nowMs() + 220
					if stopRunningOrResting() then return end
					self:clearMapTapPreview()
					triggerVirtual("RUN_" .. action:sub(6))
				end
			end
		end
	elseif L.wait_btn then
		self:_registerTouchButton(m, "mobile_wait", L.wait_btn, function()
			if self:isTargeting() then return end
			if stopRunningOrResting() then return end
			self:clearMapTapPreview()
			triggerVirtual("MOVE_STAY")
		end)
	end

	-- D-pad toggle (only when layout provides one), Z (auto-explore), R (rest), Auto-attack
	if L.dpad_toggle then
		self:_registerTouchButton(m, "mobile_dpad_toggle", L.dpad_toggle, function()
			self:toggleDpad()
		end)
	end
	self:_registerTouchButton(m, "mobile_z", L.z_btn, function()
		if self:isTargeting() then return end
		if stopRunningOrResting() then return end
		self:clearMapTapPreview()
		if self:_isFreePanActive() then self:recenterMap() end
		triggerVirtual("RUN_AUTO")
	end)
	self:_registerTouchButton(m, "mobile_r", L.r_btn, function()
		if self:isTargeting() then return end
		if stopRunningOrResting() then return end
		self:clearMapTapPreview()
		if self:_isFreePanActive() then self:recenterMap() end
		triggerVirtual("REST")
	end)
	if L.autofight_btn then
		self:_registerAutoFightButton(m, L.autofight_btn)
	end

	-- Hotbar pagination always active (hotbar stays pinned during targeting)
	self:_registerTouchButton(m, "mobile_prev_page", L.prev_btn, function()
		self:prevHotkeyPage()
	end)
	self:_registerTouchButton(m, "mobile_next_page", L.next_btn, function()
		self:nextHotkeyPage()
	end)
	if L.page_label then
		self:_registerTouchButton(m, "mobile_page_label", L.page_label, function()
			self:openHotkeyPagePicker()
		end)
	end

	if targeting and L.targeting then
		local T = L.targeting
		if T.info_rect then
			self:_registerTouchButton(m, "mobile_target_info", T.info_rect, function()
				if not self:canConfirmMobileTarget() then return end
				local info = game.target.target
				if info and info.x and info.y then
					local ir = T.info_rect
					self:openInspectCard(ir.x + math.floor(ir.w * 0.5), ir.y + math.floor(ir.h * 0.5), info.x, info.y, { read_only = true, target_details = true })
				end
			end)
		end
		self:_registerTouchButton(m, "mobile_target_cancel", T.cancel_btn, function()
			if not self:isTargeting() then return end
			self:clearTargetingSessionState()
			if game and game.targetmode_key and game.targetmode_key.triggerVirtual then
				game.targetmode_key:triggerVirtual("EXIT")
			end
		end)
		self:_registerTouchButton(m, "mobile_target_prev", T.prev_btn, function()
			self:cycleTarget(-1)
		end)
		self:_registerTouchButton(m, "mobile_target_next", T.next_btn, function()
			self:cycleTarget(1)
		end)
		self:_registerTouchButton(m, "mobile_target_cast", T.cast_btn, function()
			self:_castMobileTarget()
		end)
	else
		self:_syncMapActionZones(m, pills)
	end

	-- Re-sync active offscreen hostile indicator zones after full mobile zone rebuild so there is zero 1-frame dropout
	if type(self._offscreen_indicators) == "table" and #self._offscreen_indicators > 0 then
		self:_syncOffscreenIndicatorZones(m, self._offscreen_indicators)
	end
end

function _M:setupMouse(mouse)
	Minimalist.setupMouse(self, mouse)
	if self.logdisplay and self.logdisplay.onMouse then
		self.logdisplay:onMouse(function(item, sub_es, button, event, x, y, xrel, yrel, bx, by)
			if button == "left" and event == "button" then
				if self.layout and not self.layout.is_sidebar then
					if not item or (item.faded and item.faded <= 0.05) then
						return false
					end
				end
				triggerVirtual("SHOW_MESSAGE_LOG")
			end
		end)
	end
	self._offscreen_indicators = nil
	self:unregisterMobileZones(mouse)
	self:syncMobileZones(mouse, true)
end

function _M:_precomputeTargetingInfo(L)
	local eval_buf = self._frame_target_eval_buf
	if not eval_buf then
		eval_buf = {}
		self._frame_target_eval_buf = eval_buf
	end
	eval_buf.layout = nil
	eval_buf.plan = nil
	eval_buf.info = nil
	eval_buf.rect = nil
	self._frame_target_eval = nil
	if not (L and L.targeting and self.isTargeting and self:isTargeting()) then return end
	local player = game and game.player
	local level = game and game.level
	local map = level and level.map
	local T = L.targeting
	local target_info = _M.evaluateTarget(player, level, game and game.target)
	self._target_info = target_info
	local focus_y = nil
	local tile_to_screen = map and (map.getDisplayedTileToScreen or map.getTileToScreen)
	if tile_to_screen then
		if target_info.x and target_info.y then
			local _, ty = tile_to_screen(map, target_info.x, target_info.y, true)
			if ty then focus_y = ty end
		end
		if not focus_y and player and player.x and player.y then
			local _, py = tile_to_screen(map, player.x, player.y, true)
			if py then focus_y = py end
		end
	end
	local target_info_rect = _M.computeTargetingInfoRect(L.safe, L, focus_y)
	T.info_rect = target_info_rect
	T.bar = target_info_rect
	eval_buf.layout = L
	eval_buf.plan = self._projection
	eval_buf.info = target_info
	eval_buf.rect = target_info_rect
	self._frame_target_eval = eval_buf
end

function _M:display(nb_keyframes)
	local prev_in_display = self._in_display
	self._in_display = true
	self._frame_life_metrics = nil
	self._frame_life_metrics_player = nil
	if game and game.player and util and util.isMobileUI and util.isMobileUI() then
		local want_pages = _M.getEffectiveMobileHotkeyPages(game.player)
		if game.player ~= self._last_hk_pages_player or game.player.nb_hotkey_pages ~= want_pages then
			self._last_hk_pages_player = game.player
			_M.applyMobileHotkeyPages(game.player, self)
		end
	end
	if self.layout and self.no_minimap ~= nil and self.layout.no_minimap ~= (self.no_minimap == true) then
		self:onMinimapToggled()
	end
	-- Enforce horizontal hotkeys/buffs/party and vertical resources before Minimalist draws (hoisted tables, zero allocs)
	self.sizes = self.sizes or {}
	self.sizes.hotkeys = ORIENT_DOWN
	self.sizes.buffs = ORIENT_DOWN
	self.sizes.party = ORIENT_DOWN
	self.sizes.resources = ORIENT_RIGHT

	local card_buf = self._frame_card_metrics_buf
	if not card_buf then
		card_buf = {}
		self._frame_card_metrics_buf = card_buf
	end
	card_buf.valid = false
	card_buf.player = nil
	card_buf.layout = nil
	card_buf.synced = false

	-- M3: Draw side-rail backdrop BEFORE Minimalist.display() so rail icons/minimap/log/buffs render on top
	if not ((game and game.creating_player) or self.no_ui) then
		if not self.layout then self:resetPlaces() end
		-- M8/M3: Pre-sync dynamic player card height & dependent stack (sidebar rail or floating log) BEFORE Minimalist.display()
		self._frame_card_metrics = card_buf
		if self.layout and self.layout.player_card and game and game.player then
			local card_h, resources, pad, row_gap, hdr_h, hp_h, xp_h, res_h, res_cols = self:_computePlayerCardHeight(game.player, self.layout)
			self.layout.player_card.h = card_h
			if self.layout.portrait then self.layout.portrait.h = card_h end
			if self.layout.tl_rect then self.layout.tl_rect.h = card_h end
			if self.layout.is_sidebar then
				self:_syncLeftRailVerticalLayout(self.layout, self.layout.player_card.y + card_h)
			else
				if self.places and self.places.party then
					self.places.party.y = self.layout.player_card.y + card_h + (self.layout.gap or 6)
				end
				self:_syncFloatingGamelogLayout(self.layout, self.layout.player_card.y + card_h)
			end
			card_buf[1] = card_h
			card_buf[2] = resources
			card_buf[3] = pad
			card_buf[4] = row_gap
			card_buf[5] = hdr_h
			card_buf[6] = hp_h
			card_buf[7] = xp_h
			card_buf[8] = res_h
			card_buf[9] = res_cols
			card_buf.player = game.player
			card_buf.layout = self.layout
			card_buf.synced = true
			card_buf.valid = true
		end
		self:_precomputeTargetingInfo(self.layout)
		self:updateSustainWatch(game and game.player, nowMs())
		if not (game and game.target and (game.target.active or self:isTargeting())) then
			self:_drawSidebarBackdrop(self.layout)
		end
	end

	local disp_player = game and game.player
	if disp_player and disp_player.changed and not (game and game._tick_time_sliced) then
		self._player_change_gen = (self._player_change_gen or 0) + 1
	end
	Minimalist.display(self, nb_keyframes)

	if (game and game.creating_player) or self.no_ui then
		card_buf.valid = false
		self._frame_target_eval = nil
		self._frame_now = nil
		self._frame_life_metrics = nil
		self._frame_life_metrics_player = nil
		self:resetJoystickState()
		self:resetSustainWatch()
		self:unregisterMobileZones()
		self._in_display = prev_in_display
		return
	end

	local now_disp = nowMs()
	self._frame_now = now_disp
	self:updateLowHpGuard(game and game.player, now_disp)
	self:_updateJoystickRepeat(now_disp)
	self:drawMobileOverlay(now_disp, true)
	self:syncMobileZones(game and game.mouse)
	card_buf.valid = false
	self._frame_target_eval = nil
	self._frame_now = nil
	self._frame_life_metrics = nil
	self._frame_life_metrics_player = nil
	self._in_display = prev_in_display
end
