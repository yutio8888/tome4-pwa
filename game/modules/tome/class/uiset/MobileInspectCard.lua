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
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Map = require "engine.Map"
local ok_mmi, MobileMonsterInfo = pcall(require, "mod.class.uiset.MobileMonsterInfo")
if not ok_mmi then
	MobileMonsterInfo = require "class.uiset.MobileMonsterInfo"
end

--- Lightweight modal tile/entity inspection card for Mobile HUD.
-- Docks diagonally away from the tap/long-press point, strictly clamped inside
-- safe_area. Visible actors use a structured landscape 2-column tactical card
-- with inline Tactics | Talents | Details tabs; non-actor tiles use a compact
-- single-column auto-shrinking card. Tapping outside dismisses the card without
-- passing through to playmap or consuming a game turn.
-- @classmod mod.class.uiset.MobileInspectCard
module(..., package.seeall, class.inherit(Dialog))

local function getSafeAreaSafe()
	local fn = util and (util.getHudSafeArea or util.getSafeArea)
	if fn then
		local s = fn()
		if s and s.w and s.h and s.w > 0 and s.h > 0 then
			return { x = math.floor(s.x or 0), y = math.floor(s.y or 0), w = math.floor(s.w), h = math.floor(s.h) }
		end
	end
	local w, h = (game and game.w) or 1280, (game and game.h) or 720
	return { x = 0, y = 0, w = math.floor(w), h = math.floor(h) }
end

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

local function isCallable(v)
	local tv = type(v)
	if tv == "function" then return true end
	if tv == "table" or tv == "userdata" then
		local mt = getmetatable(v)
		return type(mt) == "table" and type(mt.__call) == "function"
	end
	return false
end

--- Return normalized mobile monster inspect card style ("tactical" or "classic").
function _M.getInspectStyle()
	local s = config and config.settings
	if type(s) ~= "table" then return "tactical" end
	local raw = nil
	if type(s.tome) == "table" and s.tome.mobile_inspect_style ~= nil then
		raw = s.tome.mobile_inspect_style
	elseif s.mobile_inspect_style ~= nil then
		raw = s.mobile_inspect_style
	end
	return (raw == "classic") and "classic" or "tactical"
end

--- Single authoritative strict real-time actor visibility check (shared with Mobile.evaluateTarget).
-- Fail-closed and strictly ZERO-RNG: requires callable map, map.seens (note engine.Map uses
-- a callable table with __call), and player.canSee. Verifies actual map tile occupancy (supports
-- multi-tile actors while rejecting empty tiles, single-tile actors moved away, and actors replaced
-- by another entity), plus seens on both (tx, ty) and actor origin, and observation-only zero-RNG
-- visibility (never calls Actor:canSeeNoCache / checkHitOld / rng.percent).
function _M.isActorStrictlyVisible(actor, tx, ty, map, player)
	if type(actor) ~= "table" or actor.dead then return false end
	if not (map and tx and ty) then return false end
	local seens = map.seens
	if not isCallable(seens) or not seens(tx, ty) then return false end
	if not (type(player) == "table" and isCallable(player.canSee)) then return false end
	if not isCallable(map) then return false end
	if map(tx, ty, Map.ACTOR) ~= actor then return false end
	local ax, ay = actor.x or tx, actor.y or ty
	if (ax ~= tx or ay ~= ty) and not seens(ax, ay) then return false end
	if not MobileMonsterInfo.canSeeActorZeroRng(player, actor) then return false end
	return true
end

local function partToRichString(item)
	if not item then return nil end
	if type(item) == "string" then
		return item ~= "" and item or nil
	end
	if type(item) == "table" then
		if item.is_tstring or type(item.toString) == "function" then
			local s = item:toString()
			return (type(s) == "string" and s ~= "") and s or nil
		end
	end
	return nil
end

--- Compute safe-area clamped docked rectangle on the opposite horizontal half from tap_x.
-- Pure helper for unit testing.
-- When opts.is_actor is true, computes the 2-column landscape tactical card size
-- (cw = clamp(sw * 0.56, dp(340), dp(480)), ch = clamp(sh * 0.84, dp(230), sh - 16),
-- auto-shrinking for minimal-data ordinary monsters).
-- When opts is omitted or opts.is_actor is false, computes the compact single-column
-- non-actor card (cw = clamp(sw * 0.42, 220, dp(300)), ch in [dp(140), sh * 0.62]).
function _M.computeCardRect(tap_x, tap_y, safe, dp, opts)
	safe = safe or getSafeAreaSafe()
	dp = dp or (util and util.dp) or function(v) return v end
	opts = opts or {}
	local sx = math.floor(safe.x or 0)
	local sy = math.floor(safe.y or 0)
	local sw = math.max(1, math.floor(safe.w or 1280))
	local sh = math.max(1, math.floor(safe.h or 720))
	local pad = math.min(8, math.floor(math.min(sw, sh) * 0.1))
	local avail_w = math.max(1, sw - pad * 2)
	local avail_h = math.max(1, sh - pad * 2)

	local cw, ch
	if opts.is_actor then
		local min_w = math.min(math.floor(dp(340)), avail_w)
		local max_w = math.min(math.floor(dp(480)), avail_w)
		-- When the opposite screen half (accounting for Dialog mobile outer inset) can hold
		-- >= dp(340), keep the card strictly inside the opposite half without covering the tap.
		local dlg_pad_x = math.min(math.max(20, math.floor(dp(28))), math.floor(sw * 0.08))
		local half_w = math.floor(sw * 0.5) - math.max(pad, dlg_pad_x)
		if half_w >= min_w then
			max_w = math.min(max_w, half_w)
		end
		cw = util.bound(math.floor(sw * 0.56), min_w, math.max(min_w, max_w))
		cw = util.bound(cw, 1, avail_w)

		local min_h = math.min(math.floor(dp(230)), avail_h)
		local max_h = math.min(math.floor(sh * 0.84), avail_h)
		if max_h < min_h then max_h = avail_h end
		if type(opts.desired_h) == "number" and opts.desired_h > 0 then
			ch = util.bound(math.floor(opts.desired_h), min_h, max_h)
		else
			ch = util.bound(math.floor(sh * 0.84), min_h, max_h)
		end
		ch = util.bound(ch, 1, avail_h)
	else
		local min_w = math.min(220, avail_w)
		local max_w = math.min(math.floor(dp(300)), avail_w)
		cw = util.bound(math.floor(sw * 0.42), min_w, math.max(min_w, max_w))
		cw = util.bound(cw, 1, avail_w)

		local min_h = math.min(math.floor(dp(140)), avail_h)
		local max_h = math.min(math.floor(sh * 0.62), avail_h)
		if max_h < min_h then max_h = avail_h end
		if type(opts.desired_h) == "number" and opts.desired_h > 0 then
			ch = util.bound(math.floor(opts.desired_h), min_h, max_h)
		else
			ch = util.bound(math.floor(sh * 0.56), min_h, max_h)
		end
		ch = util.bound(ch, 1, avail_h)
	end

	cw = math.min(math.floor(cw), sw)
	ch = math.min(math.floor(ch), sh)

	local mid_x = sx + sw * 0.5
	local cx
	local side
	if (tap_x or mid_x) < mid_x then
		cx = sx + sw - pad - cw
		side = "right"
	else
		cx = sx + pad
		side = "left"
	end
	local cy = math.floor(sy + (sh - ch) * 0.5)
	cx = util.bound(math.floor(cx), sx, math.max(sx, sx + sw - cw))
	cy = util.bound(math.floor(cy), sy, math.max(sy, sy + sh - ch))

	return { x = cx, y = cy, w = cw, h = ch, side = side }
end

--- Collect non-actor ground layers (floor object, trap, terrain) strictly without calling
-- Actor:tooltip() or player:canSee() (zero RNG, zero force_id=true spoilers).
function _M.collectGroundTooltip(tmx, tmy, g)
	g = g or game
	if not (g and g.level and g.level.map and tmx and tmy) then return nil end
	local map = g.level.map
	local seen = isCallable(map.seens) and map.seens(tmx, tmy) and true or false
	local rem = isCallable(map.remembers) and map.remembers(tmx, tmy) and true or false
	if not (seen or rem) then return nil end

	local chunks = {}
	-- Floor object: strictly identification-aware (NEVER force_id=true!)
	if isCallable(map) then
		local o = map(tmx, tmy, Map.OBJECT)
		if type(o) == "table" then
			local desc = MobileMonsterInfo.getSafeObjectDesc(o, g.player)
			if type(desc) == "string" and desc ~= "" then
				chunks[#chunks + 1] = desc
			end
		end
	end

	-- Trap (only when seen AND Trap:tooltip() discloses it; NEVER fall back to ent:getName()/ent.name
	-- because Trap:tooltip() intentionally returns nil for traps unknown to game.player!)
	if seen then
		local trap_s = nil
		if type(map.checkEntity) == "function" then
			local ok, tt = pcall(map.checkEntity, map, tmx, tmy, Map.TRAP, "tooltip", map.actor_player or g.player)
			if ok then trap_s = partToRichString(tt) end
		elseif isCallable(map) then
			local trap = map(tmx, tmy, Map.TRAP)
			if type(trap) == "table" and type(trap.tooltip) == "function" then
				local ok_kn, known = true, false
				if type(trap.knownBy) == "function" then
					ok_kn, known = pcall(trap.knownBy, trap, map.actor_player or g.player)
				end
				if ok_kn and known then
					local ok_tt, tt = pcall(trap.tooltip, trap)
					if ok_tt then trap_s = partToRichString(tt) end
				end
			end
		end
		if trap_s then chunks[#chunks + 1] = trap_s end
	end

	-- Terrain (seen or remembered)
	do
		local terrain_s = nil
		if type(map.checkEntity) == "function" then
			local ok, tt = pcall(map.checkEntity, map, tmx, tmy, Map.TERRAIN, "tooltip", map.actor_player or g.player)
			if ok then terrain_s = partToRichString(tt) end
		end
		if not terrain_s and isCallable(map) then
			local ent = map(tmx, tmy, Map.TERRAIN)
			if type(ent) == "table" then
				local ename = (type(ent.getName) == "function" and select(2, pcall(ent.getName, ent))) or ent.name
				if type(ename) == "string" and ename ~= "" then terrain_s = ename end
			end
		end
		if terrain_s then chunks[#chunks + 1] = terrain_s end
	end

	if #chunks == 0 then return nil end
	return table.concat(chunks, "\n---\n")
end

--- Collect and flatten rich tooltip text for a map tile (zero RNG, zero Actor:tooltip force_id leak).
function _M.collectTileTooltip(tmx, tmy, g)
	g = g or game
	if not (g and g.level and g.level.map and tmx and tmy) then
		return mtr("Nothing visible here.", "此处视野之外。")
	end
	local map = g.level.map
	local player = g.player
	local seen = isCallable(map.seens) and map.seens(tmx, tmy) and true or false
	local rem = isCallable(map.remembers) and map.remembers(tmx, tmy) and true or false
	if not (seen or rem) then
		return mtr("Nothing visible here.", "此处视野之外。")
	end

	-- If tile contains an actor, NEVER call g.tooltip:getTooltipAtMap or Actor:tooltip()
	-- (which invokes player:canSee RNG and passes force_id=true on worn gear).
	local raw_actor = isCallable(map) and map(tmx, tmy, Map.ACTOR) or nil
	local ground = _M.collectGroundTooltip(tmx, tmy, g)
	if raw_actor then
		if seen and _M.isActorStrictlyVisible(raw_actor, tmx, tmy, map, player) then
			local model = MobileMonsterInfo.buildModel(raw_actor, { viewer = player, tx = tmx, ty = tmy })
			if _M.getInspectStyle() == "classic" then
				return MobileMonsterInfo.formatClassicTooltipText(model, ground, _M.font)
			end
			return MobileMonsterInfo.formatActorDetailsText(model, ground)
		end
		return ground or mtr("Nothing visible here.", "此处视野之外。")
	end

	if ground then return ground end

	-- Non-actor fallback for legacy tests that only provide g.tooltip.getTooltipAtMap
	local raw = nil
	if g.tooltip and g.tooltip.getTooltipAtMap then
		local prev_locked = g.tooltip.locked
		g.tooltip.locked = false
		local ok, res = pcall(g.tooltip.getTooltipAtMap, g.tooltip, tmx, tmy)
		g.tooltip.locked = prev_locked
		if ok then raw = res end
	end

	local chunks = {}
	if type(raw) == "table" and not raw.is_tstring then
		for i = 1, #raw do
			local s = partToRichString(raw[i])
			if s then chunks[#chunks + 1] = s end
		end
	else
		local s = partToRichString(raw)
		if s then chunks[#chunks + 1] = s end
	end

	if #chunks == 0 then
		return mtr("Nothing visible here.", "此处视野之外。")
	end
	return table.concat(chunks, "\n---\n")
end

--- Build contextual action buttons for a map tile (does not consume a turn until clicked).
function _M.buildActions(tmx, tmy, player, level)
	local actions = {}
	local map = level and level.map
	if not (map and player and tmx and tmy) then return actions end

	local seen = isCallable(map.seens) and map.seens(tmx, tmy) and true or false
	local rem = isCallable(map.remembers) and map.remembers(tmx, tmy) and true or false
	local on_player = (player.x == tmx and player.y == tmy)
	local actor = (seen and isCallable(map)) and map(tmx, tmy, Map.ACTOR) or nil
	if actor and not _M.isActorStrictlyVisible(actor, tmx, tmy, map, player) then actor = nil end
	local obj = (seen or rem) and map(tmx, tmy, Map.OBJECT) or nil
	local terrain = (seen or rem) and map(tmx, tmy, Map.TERRAIN) or nil
	local is_hostile = actor and actor ~= player and player.reactionToward and player:reactionToward(actor) < 0 or false

	local dist = nil
	if player.x and player.y then
		if type(core) == "table" and core.fov and core.fov.distance then
			dist = core.fov.distance(player.x, player.y, tmx, tmy)
		else
			dist = math.max(math.abs(player.x - tmx), math.abs(player.y - tmy))
		end
	end

	if is_hostile then
		if dist and dist <= 1 then
			actions[#actions + 1] = { id = "attack", label = mtr("Attack", "攻击"), actor = actor }
		else
			actions[#actions + 1] = { id = "move_attack", label = mtr("Move/Attack", "移动/攻击"), actor = actor }
		end
	elseif not on_player and (seen or rem) then
		actions[#actions + 1] = { id = "move", label = mtr("Move", "移动") }
	end

	if actor then
		actions[#actions + 1] = { id = "inspect", label = mtr("Inspect", "查看"), actor = actor }
	end

	if on_player and obj then
		actions[#actions + 1] = { id = "pickup", label = mtr("Pick Up", "拾取") }
	end
	if on_player and terrain and terrain.change_level then
		actions[#actions + 1] = { id = "enter", label = mtr("Enter", "进入") }
	end

	if seen or rem then
		actions[#actions + 1] = { id = "more", label = mtr("More...", "更多...") }
	end

	return actions
end

--- Truncate a UTF-8 string on codepoint boundaries without splitting multibyte sequences.
function _M.truncateUtf8(str, max_chars, max_bytes)
	if type(str) ~= "string" then return "" end
	max_chars = max_chars or 21
	max_bytes = max_bytes or 42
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
				return str:sub(1, last_end) .. "..."
			end
			chars = chars + 1
			last_end = next_end
			i = next_end + 1
		end
	end
	return str
end

local function makeActorTitle(model, max_px, font)
	if not model then return mtr("Inspect", "查看") end
	local meta = {}
	meta[#meta + 1] = "Lv." .. tostring(model.level_text or "??")
	if model.rank_name and model.rank_name ~= "" then
		meta[#meta + 1] = model.rank_name
	end
	if type(model.dist) == "number" then
		meta[#meta + 1] = (mtr("d:%d", "距:%d")):format(math.floor(model.dist + 0.5))
	end
	local suffix = "  " .. table.concat(meta, " · ")
	local raw_name = model.name or "?"
	local full = (model.rank_color or "#ANTIQUE_WHITE#") .. raw_name .. "#LAST#" .. suffix
	if font and max_px and max_px > 60 then
		return MobileMonsterInfo.truncateToPx(full, max_px, font)
	end
	return _M.truncateUtf8(raw_name .. suffix, 30, 64)
end

local function makeNonActorTitle(tmx, tmy, level)
	local map = level and level.map
	if map and tmx and tmy then
		local seen = map.seens and map.seens(tmx, tmy)
		local rem = map.remembers and map.remembers(tmx, tmy)
		local name
		if seen or rem then
			local o = isCallable(map) and map(tmx, tmy, Map.OBJECT) or nil
			if o then name = MobileMonsterInfo.getSafeObjectName(o) end
		end
		if not name and (seen or rem) then
			local g = map(tmx, tmy, Map.TERRAIN)
			if g then
				name = (type(g.getName) == "function" and g:getName())
					or (type(g.name) == "string" and _t and _t(g.name, "entity name"))
					or g.name
				if name == "exit to the worldmap" then
					name = mtr("exit to the worldmap", "前往世界地图的出口")
				end
			end
		end
		if type(name) == "string" and name ~= "" then
			name = name:gsub("#[^#]*#", "")
			return _M.truncateUtf8(name, 21, 42)
		end
	end
	return mtr("Inspect", "查看")
end

--- Align a Textzone height down to an integer multiple of line_h to avoid half-clipped bottom lines.
-- Pure helper for unit testing.
function _M.alignHeightToLineHeight(avail_h, line_h)
	local lh = (type(line_h) == "number" and line_h > 0) and math.floor(line_h) or 16
	local ah = (type(avail_h) == "number" and avail_h > 0) and math.floor(avail_h) or lh
	if ah < lh then return lh end
	return math.floor(ah / lh) * lh
end

local function countLines(text)
	if type(text) ~= "string" or text == "" then return 1 end
	local n = 1
	for _ in text:gmatch("\n") do n = n + 1 end
	return n
end

local function updateTextzoneContent(tz, new_text)
	if not tz then return end
	tz.text = new_text
	if tz.scrollbar then tz.scrollbar.pos = 0 end
	if type(tz.generate) == "function" then
		pcall(tz.generate, tz)
	end
end

function _M:_wipeActorState()
	self._inspected_actor = nil
	self._hp_actor = nil
	self._actor_model = nil
	self._hp_bar_rect = nil
	self._hp_text_key = nil
	self._hp_text_tex = nil
	-- Clear all actor-bearing cached actions and hide/disable action buttons
	self.actions = {}
	if type(self.action_buttons) == "table" then
		for i = 1, #self.action_buttons do
			local b = self.action_buttons[i]
			if b then
				b.fct = function() end
				if self.toggleDisplay then self:toggleDisplay(b, false) end
			end
		end
	end
	self.action_buttons = {}
	local safe_msg = mtr("Nothing visible here.", "此处视野之外。")
	self._classic_text = safe_msg
	if self.classic_zone then
		if type(self.classic_zone.erase) == "function" then
			pcall(self.classic_zone.erase, self.classic_zone)
		end
		if type(self.classic_zone.switchItem) == "function" then
			pcall(self.classic_zone.switchItem, self.classic_zone, "wiped", safe_msg:toTString(), true)
		end
	end
	updateTextzoneContent(self.tactics_left, safe_msg)
	updateTextzoneContent(self.tactics_right, "")
	updateTextzoneContent(self.talents_zone, safe_msg)
	updateTextzoneContent(self.textzone, safe_msg)
	local fallback_title = mtr("Inspect", "查看")
	self.title = fallback_title
	if self.updateTitle then
		self:updateTitle(fallback_title)
	end
end

function _M:switchTab(tab_id)
	if not self._is_actor_card or self._is_classic_actor then return end
	if tab_id ~= "tactics" and tab_id ~= "talents" and tab_id ~= "details" then return end

	-- Fail-closed visibility revalidation on every tab switch (independent of _hp_actor)
	local a = self._inspected_actor or self._hp_actor
	if a then
		local map = game and game.level and game.level.map
		local player = game and game.player
		if not _M.isActorStrictlyVisible(a, self.tmx, self.tmy, map, player) then
			self:_wipeActorState()
		end
	end

	self.active_tab = tab_id
	local show_tactics = (tab_id == "tactics")
	local show_talents = (tab_id == "talents")
	local show_details = (tab_id == "details")

	if self.tactics_left then self:toggleDisplay(self.tactics_left, show_tactics) end
	if self.tactics_right then self:toggleDisplay(self.tactics_right, show_tactics) end
	if self.talents_zone then self:toggleDisplay(self.talents_zone, show_talents) end
	if self.textzone then self:toggleDisplay(self.textzone, show_details) end

	-- Update tab label colors to highlight active segment
	if self.tab_buttons then
		local defs = {
			tactics = mtr("Tactics", "战术"),
			talents = mtr("Talents", "技能"),
			details = mtr("Details", "详情"),
		}
		for id, tb in pairs(self.tab_buttons) do
			local active = (id == tab_id)
			local col = active and "#GOLD#" or "#LIGHT_SLATE#"
			updateTextzoneContent(tb, col .. defs[id] .. "#LAST#")
		end
	end
end

function _M:init(tap_x, tap_y, tmx, tmy, opts)
	opts = opts or {}
	self.tap_x = tap_x
	self.tap_y = tap_y
	self.on_close = opts.on_close
	self.__showup = false

	local map = game and game.level and game.level.map
	if map and map.w and map.h then
		self.tmx = util.bound(tmx or 0, 0, math.max(0, map.w - 1))
		self.tmy = util.bound(tmy or 0, 0, math.max(0, map.h - 1))
	else
		self.tmx, self.tmy = tmx, tmy
	end

	local player = game and game.player
	local level = game and game.level
	local dp_fn = (util and util.dp) or function(v) return v end
	local safe = opts.safe or getSafeAreaSafe()

	self.read_only = opts.read_only and true or false
	self.actions = self.read_only and {} or _M.buildActions(self.tmx, self.tmy, player, level)

	-- Detect strictly visible actor for 2-column tactical card vs compact non-actor card
	local visible_actor = nil
	if map and self.tmx and self.tmy and map.seens and map.seens(self.tmx, self.tmy) then
		local a = map(self.tmx, self.tmy, Map.ACTOR)
		if a and _M.isActorStrictlyVisible(a, self.tmx, self.tmy, map, player) then
			visible_actor = a
		end
	end

	self._inspect_style = _M.getInspectStyle()
	self._is_actor_card = (visible_actor ~= nil)
	self._is_classic_actor = (visible_actor ~= nil and self._inspect_style == "classic")
	self._inspected_actor = visible_actor
	local model = nil
	local left_txt, right_txt, talents_txt = "", "", ""
	local detail_txt, classic_txt
	local aim = self.read_only and opts.target_details

	local desired_h = nil
	local est_lh = math.max(16, math.floor(dp_fn(16)))
	local chrome_h = 56
	local btn_reserve = (#self.actions > 0) and (math.max(40, math.floor(dp_fn(40))) + 10) or 0

	if visible_actor then
		model = MobileMonsterInfo.buildModel(visible_actor, { viewer = player, tx = self.tmx, ty = self.tmy })
		self._actor_model = model
		local ground_txt = _M.collectGroundTooltip(self.tmx, self.tmy)
		if self._is_classic_actor then
			classic_txt = MobileMonsterInfo.formatClassicTooltipText(model, ground_txt, self.font, { omit_card_header = true })
			if aim then classic_txt = aim .. "\n\n" .. classic_txt end
			local n_lines = countLines(classic_txt)
			desired_h = chrome_h + btn_reserve + math.max(6, math.min(n_lines + 2, 18)) * est_lh
		else
			left_txt, right_txt = MobileMonsterInfo.formatTacticsColumns(model, nil, nil)
			talents_txt = MobileMonsterInfo.formatTalentsText(model, nil, nil)
			detail_txt = MobileMonsterInfo.formatActorDetailsText(model, ground_txt)
			if aim then detail_txt = aim .. "\n\n" .. detail_txt end
			local tactics_lines = math.max(countLines(left_txt), countLines(right_txt))
			local talents_lines = countLines(talents_txt)
			local rich_lines = math.max(tactics_lines, math.min(talents_lines, 12))
			-- Ordinary white monsters with minimal data auto-shrink height cleanly
			local is_minimal = not model.psi_label and (model.rank or 2) <= 2
				and #(model.protections and model.protections.items or {}) == 0
				and #(model.effects and model.effects.buffs or {}) == 0
				and #(model.effects and model.effects.debuffs or {}) == 0
				and #(model.talents and model.talents.list or {}) <= 3
			if is_minimal then
				desired_h = chrome_h + math.floor(dp_fn(48)) + btn_reserve + math.max(4, tactics_lines + 1) * est_lh
			else
				desired_h = chrome_h + math.floor(dp_fn(48)) + btn_reserve + math.max(7, rich_lines + 2) * est_lh
			end
		end
	else
		if aim then
			-- Aiming details must not depend on occupants of an unseen tile.
			detail_txt = aim
			if map and map.seens and map.seens(self.tmx, self.tmy) then
				local ground = _M.collectGroundTooltip(self.tmx, self.tmy)
				if ground then detail_txt = detail_txt .. "\n" .. ground end
			end
		else
			detail_txt = _M.collectTileTooltip(self.tmx, self.tmy)
		end
		local n_lines = countLines(detail_txt)
		desired_h = chrome_h + btn_reserve + math.max(3, math.min(n_lines + 1, 14)) * est_lh
	end

	local rect = _M.computeCardRect(tap_x, tap_y, safe, dp_fn, {
		is_actor = self._is_actor_card,
		desired_h = desired_h,
	})
	self.dock_side = rect.side
	self.card_rect = rect

	local title
	if visible_actor and model then
		title = _M.truncateUtf8(model.name or "?", 18, 36)
	else
		if aim then
			title = _t("Target details")
		else
			title = makeNonActorTitle(self.tmx, self.tmy, level)
		end
	end

	Dialog.init(self, title, rect.w, rect.h, rect.x, rect.y, nil, nil, false)
	self.key:addBinds{
		EXIT = function() self:close() end,
	}
	-- Recompute iy/ih now that EXIT is registered (for mobile close button inset)
	self:resize(rect.w, rect.h, true)
	-- Apply compact rank-colored actor title (name + Lv.XX + rank + distance) without inflating rect.w
	if visible_actor and model then
		local close_reserve = math.max(44, math.floor(dp_fn(48))) * 2 + 16
		local title_px = math.max(100, (self.w or rect.w) - close_reserve)
		local rich_title = makeActorTitle(model, title_px, self.font_bold or self.font)
		self.title = rich_title
		if self.updateTitle then
			self:updateTitle(rich_title)
		end
	end

	local pad = 8
	local gap = 8
	local inner_w = math.max(120, (self.iw or (rect.w - 10)) - pad * 2)
	local inner_h = math.max(80, (self.ih or (rect.h - 48)) - pad * 2)

	-- Cap interactive action bar to a single sleek row (max 4 compact buttons)
	local max_cols = self._is_actor_card and 4 or 3
	if self._is_actor_card and #self.actions > max_cols then
		local trimmed = {}
		for i = 1, max_cols do trimmed[i] = self.actions[i] end
		self.actions = trimmed
	end

	local cols = math.max(1, math.min(#self.actions, max_cols))
	local rows = #self.actions > 0 and math.ceil(#self.actions / cols) or 0
	local btn_outer_w = math.max(52, math.floor((inner_w - gap * (cols - 1)) / cols))
	local btn_req_w = math.max(32, btn_outer_w - 16)
	local target_btn_h = math.max(40, math.floor(dp_fn(40)))
	local buttons = {}
	local btn_h = 0
	for i = 1, #self.actions do
		local act = self.actions[i]
		local btn_label = act.label
		if self._is_actor_card and act.id == "inspect" then
			btn_label = mtr("Full Sheet", "完整面板")
		end
		local b = Button.new{
			text = btn_label,
			width = btn_req_w,
			height = target_btn_h,
			fct = function() self:runAction(act) end,
		}
		buttons[i] = b
		if (b.h or 0) > btn_h then btn_h = b.h end
	end
	if rows > 0 then btn_h = math.max(btn_h, target_btn_h) end
	self.action_buttons = buttons

	local footer_h = rows > 0 and (rows * btn_h + (rows - 1) * gap + gap) or 0
	local line_h = (self.font_h and self.font_h > 0) and self.font_h or (self.font and self.font.lineSkip and self.font:lineSkip()) or 16

	self._hp_actor = nil
	self._hp_bar_rect = nil
	self._hp_text_key = nil
	self._hp_text_tex = nil
	self._tab_bar_rect = nil
	self._tactics_divider_x = nil
	self.tab_buttons = nil
	self.active_tab = nil
	self.classic_zone = nil
	self._classic_text = nil

	local uis = {}

	if visible_actor and model and self._is_classic_actor then
		-- Classic Mode: single-column scrollable TextzoneList body (no tab bar, no HP bar overlay)
		local raw_tz_h = math.max(16, inner_h - footer_h)
		local tz_h = math.min(raw_tz_h, _M.alignHeightToLineHeight(raw_tz_h, line_h))
		self._content_top = pad
		self._content_h = tz_h
		self._classic_text = classic_txt or ""

		self.classic_zone = TextzoneList.new{
			width = inner_w,
			height = tz_h,
			dest_area = { h = tz_h },
			scrollbar = true,
			can_focus = false,
		}
		local real_lh = (self.classic_zone and self.classic_zone.font_h and self.classic_zone.font_h > 0) and self.classic_zone.font_h or line_h
		if real_lh ~= line_h then
			local aligned_h = math.min(raw_tz_h, _M.alignHeightToLineHeight(raw_tz_h, real_lh))
			self._content_h = aligned_h
			self.classic_zone.h = aligned_h
			self.classic_zone.dest_area = { h = aligned_h }
			if self.classic_zone.generate then self.classic_zone:generate() end
		end
		self.classic_zone:switchItem("classic", self._classic_text:toTString(), true)
		uis[#uis + 1] = { left = pad, top = pad, ui = self.classic_zone }
	elseif visible_actor and model then
		-- Visible Actor Card: HP+Shield bar + 24dp 3-segment tab bar + 2-col Tactics / Talents / Details
		if type(visible_actor.life) == "number" and type(visible_actor.max_life) == "number" and visible_actor.max_life > 0 then
			self._hp_actor = visible_actor
		end
		local hp_bar_h = self._hp_actor and math.max(16, math.min(18, math.floor(dp_fn(17)))) or 0
		if self._hp_actor and dp_fn(17) > 18 then
			hp_bar_h = math.floor(dp_fn(17))
		end
		local hp_gap = self._hp_actor and 5 or 0
		if self._hp_actor then
			self._hp_bar_rect = { x = pad, y = pad, w = inner_w, h = hp_bar_h }
		end

		local tab_top = pad + hp_bar_h + hp_gap
		local tab_h = math.max(line_h + 4, math.floor(dp_fn(24)))
		local tab_gap = 6
		self._tab_bar_rect = { x = pad, y = tab_top, w = inner_w, h = tab_h }

		local tab_defs = {
			{ id = "tactics", label = mtr("Tactics", "战术") },
			{ id = "talents", label = mtr("Talents", "技能") },
			{ id = "details", label = mtr("Details", "详情") },
		}
		local seg_gap = 4
		local seg_w = math.max(40, math.floor((inner_w - seg_gap * 2) / 3))
		self.tab_buttons = {}
		self._tab_rects = {}
		for idx, td in ipairs(tab_defs) do
			local sx = pad + (idx - 1) * (seg_w + seg_gap)
			local w_this = (idx == 3) and math.max(40, inner_w - (seg_w + seg_gap) * 2) or seg_w
			self._tab_rects[td.id] = { x = sx, y = tab_top, w = w_this, h = tab_h }
			local active = (td.id == "tactics")
			local tz_tab = Textzone.new{
				width = w_this,
				height = tab_h,
				dest_area = { h = tab_h },
				text = (active and "#GOLD#" or "#LIGHT_SLATE#") .. td.label .. "#LAST#",
				can_focus = false,
				fct = function() self:switchTab(td.id) end,
			}
			tz_tab.can_focus_mouse = true
			self.tab_buttons[td.id] = tz_tab
			uis[#uis + 1] = { left = sx, top = tab_top, ui = tz_tab }
		end

		local content_top = tab_top + tab_h + tab_gap
		local raw_tz_h = math.max(16, inner_h - footer_h - hp_bar_h - hp_gap - tab_h - tab_gap)
		local tz_h = math.min(raw_tz_h, _M.alignHeightToLineHeight(raw_tz_h, line_h))

		local col_gap = 8
		local col_w = math.max(60, math.floor((inner_w - col_gap) * 0.5))
		local right_w = math.max(60, inner_w - col_w - col_gap)
		self._tactics_divider_x = pad + col_w + math.floor(col_gap * 0.5)
		self._content_top = content_top
		self._content_h = tz_h

		-- Format pixel-aware column & talent content with real font
		left_txt, right_txt = MobileMonsterInfo.formatTacticsColumns(model, math.max(48, col_w - 14), self.font)
		talents_txt = MobileMonsterInfo.formatTalentsText(model, math.max(80, inner_w - 18), self.font)

		self.tactics_left = Textzone.new{
			width = col_w,
			height = tz_h,
			dest_area = { h = tz_h },
			scrollbar = true,
			text = left_txt,
			can_focus = false,
		}
		self.tactics_right = Textzone.new{
			width = right_w,
			height = tz_h,
			dest_area = { h = tz_h },
			scrollbar = true,
			text = right_txt,
			can_focus = false,
		}
		self.talents_zone = Textzone.new{
			width = inner_w,
			height = tz_h,
			dest_area = { h = tz_h },
			scrollbar = true,
			text = talents_txt,
			can_focus = false,
		}
		self.textzone = Textzone.new{
			width = inner_w,
			height = tz_h,
			dest_area = { h = tz_h },
			scrollbar = true,
			text = detail_txt,
			can_focus = false,
		}

		local real_lh = (self.textzone and self.textzone.font_h and self.textzone.font_h > 0) and self.textzone.font_h or line_h
		if real_lh ~= line_h then
			local aligned_h = math.min(raw_tz_h, _M.alignHeightToLineHeight(raw_tz_h, real_lh))
			self._content_h = aligned_h
			for _, tz in ipairs({ self.tactics_left, self.tactics_right, self.talents_zone, self.textzone }) do
				tz.h = aligned_h
				tz.dest_area = { h = aligned_h }
				if tz.generate then tz:generate() end
			end
		end

		uis[#uis + 1] = { left = pad, top = content_top, ui = self.tactics_left }
		uis[#uis + 1] = { left = pad + col_w + col_gap, top = content_top, ui = self.tactics_right }
		uis[#uis + 1] = { left = pad, top = content_top, ui = self.talents_zone }
		uis[#uis + 1] = { left = pad, top = content_top, ui = self.textzone }
	else
		-- Non-Actor Tile: compact single-column card (no tabs, no HP bar)
		local raw_tz_h = math.max(16, inner_h - footer_h)
		local tz_h = math.min(raw_tz_h, _M.alignHeightToLineHeight(raw_tz_h, line_h))
		self.textzone = Textzone.new{
			width = inner_w,
			height = tz_h,
			dest_area = { h = tz_h },
			scrollbar = true,
			text = detail_txt,
			can_focus = false,
		}
		if self.textzone and self.textzone.font_h and self.textzone.font_h > 0 and self.textzone.font_h ~= line_h then
			local aligned_h = math.min(raw_tz_h, _M.alignHeightToLineHeight(raw_tz_h, self.textzone.font_h))
			self.textzone.h = aligned_h
			self.textzone.dest_area = { h = aligned_h }
			if self.textzone.generate then self.textzone:generate() end
		end
		uis[#uis + 1] = { left = pad, top = pad, ui = self.textzone }
	end

	for i = 1, #buttons do
		local row = math.floor((i - 1) / cols)
		local col = (i - 1) % cols
		local bx = pad + col * (btn_outer_w + gap)
		local by = pad + (rows - 1 - row) * (btn_h + gap)
		uis[#uis + 1] = { left = bx, bottom = by, ui = buttons[i] }
	end

	self:loadUI(uis)
	self:setupUI(false, false)

	if self._is_classic_actor then
		if self.classic_zone and self.classic_zone.scrollbar then
			self.classic_zone.scrollbar.pos = 0
		end
	elseif self._is_actor_card then
		self:switchTab(aim and "details" or "tactics")
		for _, tz in ipairs({ self.tactics_left, self.tactics_right, self.talents_zone, self.textzone }) do
			if tz and tz.scrollbar then tz.scrollbar.pos = 0 end
		end
	else
		if self.textzone and self.textzone.scrollbar then
			self.textzone.scrollbar.pos = 0
		end
	end
end

function _M:reclampToSafeArea()
	if Dialog.reclampToSafeArea then
		Dialog.reclampToSafeArea(self)
	end
	-- Keep body height strictly bounded above realized action buttons after any safe-area reclamp
	local pad = 8
	local gap = 8
	local inner_h = math.max(32, (self.ih or (self.h - 48)) - pad * 2)
	local btn_h = 0
	local n_btn = type(self.action_buttons) == "table" and #self.action_buttons or 0
	for i = 1, n_btn do
		local bh = self.action_buttons[i] and self.action_buttons[i].h or 0
		if bh > btn_h then btn_h = bh end
	end
	local footer_h = n_btn > 0 and (btn_h + gap) or 0
	if self._is_classic_actor and self.classic_zone then
		local inner_w = math.max(60, (self.iw or (self.w - 10)) - pad * 2)
		local avail_h = math.max(16, inner_h - footer_h)
		local lh = (self.classic_zone.font_h and self.classic_zone.font_h > 0) and self.classic_zone.font_h or 16
		local new_h = math.min(avail_h, _M.alignHeightToLineHeight(avail_h, lh))
		if new_h ~= self.classic_zone.h or inner_w ~= self.classic_zone.w then
			self.classic_zone.w = inner_w
			self.classic_zone.h = new_h
			self.classic_zone.dest_area = { h = new_h }
			self._content_h = new_h
			if self.classic_zone.generate then pcall(self.classic_zone.generate, self.classic_zone) end
			if type(self._classic_text) == "string" and self.classic_zone.switchItem then
				pcall(self.classic_zone.switchItem, self.classic_zone, "classic", self._classic_text:toTString(), true)
			end
			if self.uis and self._layoutUIs then self:_layoutUIs(3, true) end
		end
	elseif self._is_actor_card and not self._is_classic_actor and self._content_top then
		local avail_h = math.max(16, inner_h - footer_h - (self._content_top - pad))
		local lh = (self.textzone and self.textzone.font_h and self.textzone.font_h > 0) and self.textzone.font_h or 16
		local new_h = math.min(avail_h, _M.alignHeightToLineHeight(avail_h, lh))
		if new_h ~= self._content_h then
			self._content_h = new_h
			for _, tz in ipairs({ self.tactics_left, self.tactics_right, self.talents_zone, self.textzone }) do
				if tz then
					tz.h = new_h
					tz.dest_area = { h = new_h }
					if tz.generate then pcall(tz.generate, tz) end
				end
			end
			if self.uis and self._layoutUIs then self:_layoutUIs(3, true) end
		end
	end
end

function _M:generate()
	Dialog.generate(self)
	if self.mouse and self.mouse.getZone then
		local bg = self.mouse:getZone("dialog_bg")
		if bg then
			bg.capture_key = "mobile_inspect_bg"
			bg.pinchable = false
			bg.allow_down = false
			bg.touch_drag = false
			bg.on_long_press = function() end
			bg.fct = function(button, x, y, xrel, yrel, bx, by, event)
				if (button == "left" or button == "right") and event == "button" then
					self.key:triggerVirtual("EXIT")
				end
				return true
			end
		end
	end
end

function _M:innerDisplayBack(x, y, nb_keyframes, tx, ty)
	local inspected = self._inspected_actor or self._hp_actor
	local map = game and game.level and game.level.map
	local player = game and game.player
	if inspected and not _M.isActorStrictlyVisible(inspected, self.tmx, self.tmy, map, player) then
		self:_wipeActorState()
		return
	end
	if not (type(core) == "table" and core.display and core.display.drawQuad) then return end
	local ox = (x or 0) + (self.ix or 0)
	local oy = (y or 0) + (self.iy or 0)

	-- Draw 3-segment inline tab bar backdrop & active indicator BEHIND tab Textzone labels
	if self._is_actor_card and self._tab_rects then
		for id, tr in pairs(self._tab_rects) do
			local active = (self.active_tab == id)
			local tx0, ty0, tw0, th0 = ox + tr.x, oy + tr.y, tr.w, tr.h
			if active then
				core.display.drawQuad(tx0, ty0, tw0, th0, 56, 72, 98, 220)
				core.display.drawQuad(tx0, ty0 + th0 - 2, tw0, 2, 235, 195, 70, 255)
			else
				core.display.drawQuad(tx0, ty0, tw0, th0, 22, 26, 36, 170)
			end
		end
	end
end

function _M:innerDisplay(x, y, nb_keyframes, tx, ty)
	local inspected = self._inspected_actor or self._hp_actor
	local a = self._hp_actor
	local r = self._hp_bar_rect
	local map = game and game.level and game.level.map
	local player = game and game.player

	if inspected and not _M.isActorStrictlyVisible(inspected, self.tmx, self.tmy, map, player) then
		self:_wipeActorState()
		return
	end

	if not (type(core) == "table" and core.display and core.display.drawQuad) then return end
	local ox = (x or 0) + (self.ix or 0)
	local oy = (y or 0) + (self.iy or 0)

	-- Draw HP + Shield bar for visible actors
	if a and r then
		local max_l = (type(a.max_life) == "number" and a.max_life > 0) and a.max_life or nil
		if max_l then
			local cur_l = math.floor((a.life or 0) + 0.5)
			local ratio = util.bound((a.life or 0) / max_l, 0, 1)
			local bx = ox + r.x
			local by = oy + r.y
			local bw, bh = r.w, r.h
			local fr, fg, fb = 60, 200, 85
			if player and a ~= player and player.reactionToward then
				local react = player:reactionToward(a)
				if react < 0 then fr, fg, fb = 215, 52, 52
				elseif react == 0 then fr, fg, fb = 225, 185, 48
				end
			end
			core.display.drawQuad(bx - 1, by - 1, bw + 2, bh + 2, 10, 10, 14, 235)
			core.display.drawQuad(bx, by, bw, bh, 34, 16, 18, 225)
			local fw = math.floor(bw * ratio + 0.5)
			if fw > 0 then
				core.display.drawQuad(bx, by, fw, bh, fr, fg, fb, 255)
			end
			-- Subtle cyan overlay for active Damage Shield (never sums incompatible shield types)
			local prot = self._actor_model and self._actor_model.protections
			if prot and prot.damage_shield and prot.damage_shield.cur > 0 then
				local sh_ratio = util.bound(prot.damage_shield.cur / max_l, 0, 1)
				local sw_px = math.floor(bw * sh_ratio + 0.5)
				if sw_px > 0 then
					core.display.drawQuad(bx, by, sw_px, math.max(3, math.floor(bh * 0.35)), 90, 225, 245, 195)
				end
			end
			local label = (self._actor_model and self._actor_model.hp_banner and self._actor_model.hp_banner ~= "")
				and self._actor_model.hp_banner
				or ("%d/%d (%d%%)"):format(cur_l, math.floor(max_l + 0.5), math.floor(ratio * 100 + 0.5))
			if self._hp_text_key ~= label then
				self._hp_text_key = label
				local font = self.font_bold or self.font
				if font and self.drawFontLine then
					self._hp_text_tex = self:drawFontLine(font, label)
				end
			end
			local tex = self._hp_text_tex
			if tex and tex.t then
				local dw, dh, tw, th = tex.w, tex.h, tex.tw, tex.th
				local max_w = math.max(12, bw - 8)
				local max_h = math.max(8, bh - 2)
				if dw > max_w then local s = max_w / dw; dw, dh, tw, th = dw * s, dh * s, tw * s, th * s end
				if dh > max_h then local s = max_h / dh; dw, dh, tw, th = dw * s, dh * s, tw * s, th * s end
				local lx = math.floor(bx + (bw - dw) * 0.5)
				local ly = math.floor(by + (bh - dh) * 0.5)
				tex.t:toScreenFull(lx + 1, ly + 1, dw, dh, tw, th, 0, 0, 0, 0.85)
				tex.t:toScreenFull(lx, ly, dw, dh, tw, th, 1, 1, 1, 1)
			end
		end
	end

	-- Draw subtle vertical divider between the 2 columns on Tactics tab
	if self._is_actor_card and self.active_tab == "tactics" and self._tactics_divider_x and self._content_top and self._content_h then
		core.display.drawQuad(ox + self._tactics_divider_x, oy + self._content_top, 1, self._content_h, 255, 255, 255, 42)
	end
end

function _M:close()
	if self._closed then return end
	self._closed = true
	if game and game.unregisterDialog then
		game:unregisterDialog(self)
	end
	if type(self.on_close) == "function" then
		self.on_close()
	end
end

function _M:runAction(act)
	if self.read_only or not act then return end
	local tmx, tmy = self.tmx, self.tmy
	local tap_x, tap_y = self.tap_x, self.tap_y
	local map = game and game.level and game.level.map
	local player = game and game.player
	if act.actor and not _M.isActorStrictlyVisible(act.actor, tmx, tmy, map, player) then
		self:_wipeActorState()
		self:close()
		return
	end
	if act.id == "move" or act.id == "more" then
		if not map then
			self:close()
			return
		end
		local known = (isCallable(map.seens) and map.seens(tmx, tmy))
			or (isCallable(map.remembers) and map.remembers(tmx, tmy))
		if not known then
			self:close()
			return
		end
	end
	self:close()
	if not game then return end

	if act.id == "attack" or act.id == "move_attack" or act.id == "move" then
		if game.player and game.player.mouseMove then
			game.player:mouseMove(tmx, tmy, true)
		end
	elseif act.id == "inspect" then
		if act.actor then
			local CharacterSheet = require "mod.dialogs.CharacterSheet"
			game:registerDialog(CharacterSheet.new(act.actor, nil, { tx = tmx, ty = tmy }))
		end
	elseif act.id == "pickup" then
		if game.key and game.key.triggerVirtual then game.key:triggerVirtual("PICKUP_FLOOR") end
	elseif act.id == "enter" then
		if game.key and game.key.triggerVirtual then game.key:triggerVirtual("CHANGE_LEVEL") end
	elseif act.id == "more" then
		local MapMenu = require "mod.dialogs.MapMenu"
		game:registerDialog(MapMenu.new(tap_x or 0, tap_y or 0, tmx, tmy))
	end
end
