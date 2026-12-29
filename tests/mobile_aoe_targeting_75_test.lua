-- Batch 75 regression tests: Mobile Safe Geometric AoE Max-Hit Targeting (ball, beam, cone, widebeam)
-- Uses real Mobile, GameTargeting, Target, Actor:canSee/canSeeNoCache, Entity:attr, and a pure-Lua
-- FOV_SHAPE_CIRCLE_ROUND mirror matching src/fov_distance.h (plus Bresenham line with 4-tuple corner-block
-- return matching src/fov.c:880-889, calc_circle, calc_beam_any_angle, and utils.lua calc_wide_beam).

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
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

_G._t = function(s) return s end
_G.forceprint = function() end
_G.config = {
	settings = {
		locale = "en_US",
		mobile_ui = true,
		mobile_hud_layout = "sidebar",
		mobile_hud_scale = 1.0,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
		tome = { scroll_dist = 8 },
		auto_accept_target = false,
	},
}

local mock_mobile = true
_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return false end,
	dp = function(v) return v end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
	dirToCoord = function(dir)
		local d = ({
			[1] = { -1, 1 }, [2] = { 0, 1 }, [3] = { 1, 1 },
			[4] = { -1, 0 }, [5] = { 0, 0 }, [6] = { 1, 0 },
			[7] = { -1, -1 }, [8] = { 0, -1 }, [9] = { 1, -1 },
		})[dir] or { 0, 0 }
		return d[1], d[2]
	end,
	hexOffset = function() return 0 end,
	isHex = function() return false end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 1280, h = 720 } end,
	haptic = function() end,
}

table.clone = function(t)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = v end
	return r
end
table.update = function(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do
		if dst[k] == nil then dst[k] = v end
	end
	return dst
end

-- Pure-Lua FOV_SHAPE_CIRCLE_ROUND distance mirror matching src/fov_distance.h (default in ToME4),
-- with switchable square mode for explicit sanity testing.
local fov_distance_mode = "circle"
local function fovDistance(x1, y1, x2, y2)
	local dx = math.abs(x1 - x2)
	local dy = math.abs(y1 - y2)
	if fov_distance_mode == "square" then
		return math.max(dx, dy)
	end
	return math.floor(math.sqrt(dx * dx + dy * dy) + 0.5)
end

local function makeBresenhamLine(x0, y0, x1, y1)
	local dx = math.abs(x1 - x0)
	local dy = math.abs(y1 - y0)
	local sx = (x0 < x1) and 1 or ((x0 > x1) and -1 or 0)
	local sy = (y0 < y1) and 1 or ((y0 > y1) and -1 or 0)
	local err = dx - dy
	local cx, cy = x0, y0
	local done = (x0 == x1 and y0 == y1)
	local corner_fn = nil
	local l = {}
	function l:set_corner_block(fn) corner_fn = fn end
	function l:step(force_max)
		if done and not force_max then return nil, nil, nil, nil end
		if dx == 0 and dy == 0 then return nil, nil, nil, nil end
		local ox, oy = cx, cy
		local e2 = 2 * err
		local nx, ny = cx, cy
		if e2 > -dy then
			err = err - dy
			nx = nx + sx
		end
		if e2 < dx then
			err = err + dx
			ny = ny + sy
		end
		if corner_fn and nx ~= ox and ny ~= oy then
			if corner_fn(nil, nx, oy) and corner_fn(nil, ox, ny) then
				cx, cy = nx, ny
				if cx == x1 and cy == y1 then done = true end
				-- Real 4-tuple return (lx, ly, blocked_corner_x, blocked_corner_y) matching src/fov.c:880-889
				return cx, cy, nx, oy
			end
		end
		cx, cy = nx, ny
		if cx == x1 and cy == y1 then done = true end
		return cx, cy, nil, nil
	end
	return l
end

-- Simple line-of-sight check from (sx, sy) to (tx, ty) for circle/cone radius blockers
local function isRadiusTileVisible(sx, sy, tx, ty, block)
	if sx == tx and sy == ty then return true end
	if not block then return true end
	local l = makeBresenhamLine(sx, sy, tx, ty)
	local lx, ly = l:step(false)
	while lx and ly do
		if lx == tx and ly == ty then return true end
		if block(nil, lx, ly) then return false end
		lx, ly = l:step(false)
	end
	return true
end

local function fovCalcCircle(cx, cy, w, h, radius, block, apply)
	local r = math.floor(radius or 0)
	for x = math.max(0, cx - r), math.min(w - 1, cx + r) do
		for y = math.max(0, cy - r), math.min(h - 1, cy + r) do
			if fovDistance(cx, cy, x, y) <= r then
				if isRadiusTileVisible(cx, cy, x, y, block) then
					apply(nil, x, y)
				end
			end
		end
	end
end

local function fovCalcBeamAnyAngle(cx, cy, w, h, radius, angle_deg, ox, oy, dir_x, dir_y, block, apply)
	if dir_x == 0 and dir_y == 0 then return end
	local r = math.floor(radius or 0)
	local target_ang = math.atan2(dir_y, dir_x)
	local half_ang = math.rad((angle_deg or 55) * 0.5)
	for x = math.max(0, cx - r), math.min(w - 1, cx + r) do
		for y = math.max(0, cy - r), math.min(h - 1, cy + r) do
			local d = fovDistance(cx, cy, x, y)
			if d > 0 and d <= r then
				local a = math.atan2(y - cy, x - cx)
				local diff = math.abs(a - target_ang)
				if diff > math.pi then diff = 2 * math.pi - diff end
				if diff <= half_ang + 1e-6 then
					if isRadiusTileVisible(cx, cy, x, y, block) then
						apply(nil, x, y)
					end
				end
			end
		end
	end
end

-- Exact mirror of game/engines/default/engine/utils.lua:2809 core.fov.calc_wide_beam
local function fovCalcWideBeam(x, y, w, h, sx, sy, radius, block, apply)
	local tgts = {}
	local dist = fovDistance(sx, sy, x, y)
	local path = {}
	local l = makeBresenhamLine(sx, sy, x, y)
	local lx, ly = l:step(false)
	while lx and ly do
		path[#path + 1] = { x = lx, y = ly }
		lx, ly = l:step(false)
	end
	for _, p in ipairs(path) do
		if not (dist > 1 and p.x == x and p.y == y) then
			fovCalcCircle(p.x, p.y, w, h, radius, block, function(_, ppx, ppy)
				tgts[ppy * w + ppx] = { x = ppx, y = ppy }
			end)
		end
	end
	for _, p in pairs(tgts) do
		apply(nil, p.x, p.y)
	end
end

_G.core = {
	fov = {
		distance = fovDistance,
		line = makeBresenhamLine,
		calc_circle = fovCalcCircle,
		calc_beam_any_angle = fovCalcBeamAnyAngle,
		calc_wide_beam = fovCalcWideBeam,
		calc_beam = function(sx, sy, w, h, rad, dir, angle, apply)
			for x = math.max(0, sx - rad), math.min(w - 1, sx + rad) do
				for y = math.max(0, sy - rad), math.min(h - 1, sy + rad) do
					apply(nil, x, y)
				end
			end
		end,
	},
	display = {
		size = function() return 1280, 720 end,
		getSafeArea = function() return 0, 0, 1280, 720 end,
		newFont = function()
			return {
				lineSkip = function() return 16 end,
				size = function(_, s) return (#tostring(s)) * 8, 16 end,
				setStyle = function() end,
				draw = function(_, s) return { { w = #tostring(s) * 8, h = 16, _tex = { toScreenFull = function() end } } } end,
			}
		end,
		drawQuad = function() end,
		forceRedraw = function() end,
		newSurface = function()
			return { erase = function() end, glTexture = function() return {} end }
		end,
	},
	game = {
		getTime = function() return 1000 end,
		setTouchMouseEvents = function() return true end,
	},
	mouse = {
		get = function() return 100, 100, 0 end,
		set = function() end,
		allowDownEvent = function() end,
	},
}

require "engine.class"

package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.ui.Base"] = {
	init = function() end,
	makeFrame = function() return {} end,
	drawFrame = function() end,
	drawFontLine = function(_, font, text) return { w = #tostring(text) * 8, h = 16 } end,
	textureToScreen = function() end,
	sound = function() end,
}
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function(self) self.places = {} end,
	setupMinimap = function() end,
}
package.loaded["mod.class.uiset.MobileInspectCard"] = {
	isActorStrictlyVisible = function(e, tx, ty, map, player)
		error("evaluateTarget MUST NOT invoke MobileInspectCard.isActorStrictlyVisible (which calls player:canSee / RNG)!")
	end,
}
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.ui.Dialog"] = {
	listPopup = function() end,
	yesnoPopup = function(_, _, _, fct) if fct then fct(false) end end,
	simplePopup = function() end,
}

local KeyBind = {}
KeyBind.__index = KeyBind
function KeyBind.new()
	return setmetatable({ binds = {}, cmds = {}, triggered = {} }, KeyBind)
end
function KeyBind:addCommands(c) for k, v in pairs(c or {}) do self.cmds[k] = v end end
function KeyBind:addBinds(b) for k, v in pairs(b or {}) do self.binds[k] = v end end
function KeyBind:setCurrent() end
function KeyBind:triggerVirtual(k)
	self.triggered[#self.triggered + 1] = k
	if self.binds[k] then self.binds[k]() end
end
package.loaded["engine.KeyBind"] = KeyBind

local Map = {
	TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5,
	display_x = 0, display_y = 0, tile_w = 64, tile_h = 64,
	setViewerFaction = function() end,
	viewport = { width = 1280, height = 720, mwidth = 20, mheight = 12 },
}
package.loaded["engine.Map"] = Map
_G.engine = _G.engine or {}
_G.engine.KeyBind = KeyBind
_G.engine.Map = Map
_G.engine.Tiles = { loadImage = function() return { glTexture = function() return {} end } end }

-- Load real production Actor:canSee / canSeeNoCache and Entity:attr
local function loadProdActorVisibility()
	local f = assert(io.open("game/modules/tome/class/Actor.lua", "r"))
	local src = f:read("*a")
	f:close()
	local s_idx = assert(src:find("function _M:canSeeNoCache%(actor, def, def_pct%)"))
	local e_idx = assert(src:find("\n--- Reset our own seeing cache", s_idx))
	return assert(loadstring("local _M = {}\n" .. src:sub(s_idx, e_idx - 1) .. "\nreturn _M\n", "Actor_vis"))()
end
local prodActorVis = loadProdActorVisibility()

local function loadProdEntityAttr()
	local f = assert(io.open("game/engines/default/engine/Entity.lua", "r"))
	local src = f:read("*a")
	f:close()
	local s_idx = assert(src:find("function _M:attr%(prop, v, fix%)"))
	local e_idx = assert(src:find("\n--- Loads a list of entities", s_idx))
	return assert(loadstring("local _M = {}\n" .. src:sub(s_idx, e_idx - 1) .. "\nreturn _M.attr\n", "Entity_attr"))()
end
local prodEntityAttr = loadProdEntityAttr()

local rng_percent_calls = 0
_G.rng = {
	percent = function()
		rng_percent_calls = rng_percent_calls + 1
		return true
	end,
}

local Target = require "engine.Target"
local GameTargeting = require "engine.interface.GameTargeting"
local Mobile = require "mod.class.uiset.Mobile"

local function makeProdMap(opts)
	opts = opts or {}
	local w = opts.w or 60
	local h = opts.h or 60
	local mw = opts.mwidth or 20
	local mh = opts.mheight or 12
	local grid = {}
	local m = {
		w = w, h = h,
		mx = opts.mx or 0, my = opts.my or 0,
		display_x = 0, display_y = 0,
		tile_w = 64, tile_h = 64, zoom = 1,
		smooth_scroll = 0,
		viewport = { width = mw * 64, height = mh * 64, mwidth = mw, mheight = mh },
		viewport_padding_2 = 0, viewport_padding_4 = 0,
		viewport_padding_6 = 0, viewport_padding_8 = 0,
		changed = false,
		_grid = grid,
		_map = { setScroll = function() end, getScroll = function() return 0, 0 end },
		seens_fn = opts.seens or function() return true end,
		remembers_fn = opts.remembers or function() return false end,
	}
	m.seens = function(x, y) return m.seens_fn(x, y) end
	m.remembers = function(x, y) return m.remembers_fn(x, y) end
	function m:setEntity(x, y, layer, ent)
		grid[x] = grid[x] or {}
		grid[x][y] = grid[x][y] or {}
		grid[x][y][layer] = ent
	end
	function m:checkEntity(x, y, layer, prop)
		local e = grid[x] and grid[x][y] and grid[x][y][layer]
		if not e then return nil end
		local v = e[prop]
		if type(v) == "function" then return v(e) end
		return v
	end
	function m:checkAllEntitiesCount(x, y, prop)
		local cell = grid[x] and grid[x][y]
		if not cell then return 0 end
		local cnt = 0
		for _, e in pairs(cell) do
			if e and e[prop] then cnt = cnt + 1 end
		end
		return cnt
	end
	function m:isBound(x, y)
		return x ~= nil and y ~= nil and x >= 0 and x < self.w and y >= 0 and y < self.h
	end
	function m:getZoomedTileSize() return 64, 64 end
	function m:checkMapViewBounded()
		if self.mx < 0 then self.mx = 0 end
		if self.my < 0 then self.my = 0 end
		if self.mx > self.w - self.viewport.mwidth then self.mx = self.w - self.viewport.mwidth end
		if self.my > self.h - self.viewport.mheight then self.my = self.h - self.viewport.mheight end
	end
	function m:centerViewAround(x, y)
		self.mx = x - math.floor(self.viewport.mwidth / 2)
		self.my = y - math.floor(self.viewport.mheight / 2)
		self:checkMapViewBounded()
	end
	function m:moveViewSurround(x, y, marginx, marginy)
		local omx, omy = self.mx, self.my
		if self.mx + marginx >= x then self.mx = x - marginx
		elseif self.mx + self.viewport.mwidth - marginx <= x then self.mx = x - self.viewport.mwidth + marginx end
		if self.my + marginy >= y then self.my = y - marginy
		elseif self.my + self.viewport.mheight - marginy <= y then self.my = y - self.viewport.mheight + marginy end
		self:checkMapViewBounded()
		return self.mx - omx, self.my - omy
	end
	function m:getTileToScreen(tx, ty, center)
		if not tx or not ty then return nil, nil end
		if center then tx = tx + 0.5; ty = ty + 0.5 end
		return (tx - self.mx) * 64, (ty - self.my) * 64
	end
	return setmetatable(m, {
		__call = function(self, x, y, layer)
			return self._grid[x] and self._grid[x][y] and self._grid[x][y][layer]
		end,
	})
end

local function makeHost(opts)
	opts = opts or {}
	local map = makeProdMap(opts.map or { w = 60, h = 60, mwidth = 20, mheight = 12, mx = 10, my = 14 })
	local can_see_nocache_calls = 0
	local player = {
		uid = 1,
		x = opts.px or 20, y = opts.py or 20,
		sight = 10, life = 100, max_life = 100,
		faction = "players",
		__is_actor = true,
		attr = prodEntityAttr,
		canSee = prodActorVis.canSee,
		canSeeNoCache = function(self, ...)
			can_see_nocache_calls = can_see_nocache_calls + 1
			return prodActorVis.canSeeNoCache(self, ...)
		end,
		combatSeeInvisible = function() return 10 end,
		combatSeeStealth = function() return 10 end,
		checkHitOld = function() return true, 50 end,
		reactionToward = function(self, other)
			if not other then return 0 end
			if other == self or other.friendly then return 100 end
			if other.neutral then return 0 end
			return -100
		end,
		hasLOS = function() return true end,
	}
	if opts.can_see_cache ~= "nil" then
		player.can_see_cache = {}
	end
	local entities = {}
	local level = {
		map = map,
		entities = entities,
		hasEntity = function(self, e)
			for _, v in pairs(self.entities) do if v == e then return true end end
			return false
		end,
	}
	local next_uid = 100
	local function addActor(e)
		next_uid = next_uid + 1
		e.uid = e.uid or next_uid
		e.__is_actor = true
		e.block_move = (e.block_move ~= false)
		e.attr = e.attr or prodEntityAttr
		entities[e.uid] = e
		if e.x and e.y then
			map:setEntity(e.x, e.y, Map.ACTOR, e)
		end
		return e
	end
	local function addWall(x, y)
		map:setEntity(x, y, Map.TERRAIN, { block_move = true, block_sight = true, name = "wall" })
	end

	local ui = setmetatable({
		supports_mobile_target_confirmation = true,
		_cam_mode = "follow",
		_map_panned = false,
		_last_pan_level = level,
		_last_pan_player = player,
		_last_observed_life = player.life,
		_mobile_zone_names = {},
		_btn_pressed = {},
		_btn_held = {},
		_label_cache = {},
		_label_cache_count = 0,
		_frames = { btn = {}, btn_sel = {}, panel = {} },
		resetPlaces = function() end,
	}, { __index = Mobile })
	ui.layout = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "sidebar", dpad_visible = true })

	local host = setmetatable({
		w = 1280, h = 720, turn = 1, dialogs = {},
		player = player, level = level, zone = {}, uiset = ui,
		normal_key = KeyBind.new(),
		log = function() end, tooltipHide = function() end,
	}, { __index = GameTargeting })
	_G.game = host
	GameTargeting.init(host)
	GameTargeting.targetSetupKey(host)
	host.key = host.normal_key
	return host, ui, player, level, map, addActor, addWall, function() return can_see_nocache_calls end
end

-- =========================================================================
-- 1. Ball Dual-Voting: Empty Floor Tile Center of 3-Enemy Triangle (Circle + Square)
-- =========================================================================
do
	-- 1a. Default ToME4 FOV_SHAPE_CIRCLE_ROUND:
	-- Triangle with vertices (21, 18), (21, 22), (24, 20):
	-- Empty center (22, 20) has circle distances round(sqrt(5))=2, round(sqrt(5))=2, 2 -> hits ALL 3!
	-- No enemy vertex covers all 3 (dist((21,18),(24,20)) = round(sqrt(13)) = 4 > 2),
	-- and no pairwise midpoint covers all 3 ((21,20) is dist 3 from (24,20); (23,20) is dist 3 from (21,18)).
	local host, ui, player, level, map, addActor = makeHost({ px = 18, py = 20 })
	local e1 = addActor({ x = 21, y = 18, name = "orc1" })
	local e2 = addActor({ x = 21, y = 22, name = "orc2" })
	local e3 = addActor({ x = 24, y = 20, name = "orc3" })

	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2 })
	check(host.target.target.x == 22 and host.target.target.y == 20,
		"Ball dual-voting (circle): selects unique empty center (22,20) hitting all 3 triangle enemies (got " .. tostring(host.target.target.x) .. "," .. tostring(host.target.target.y) .. ")")
	check(host.target.target.entity == nil, "Ball dual-voting: empty tile target.entity is nil")
	check(ui._aoe_primary_hit_entity == e1 or ui._aoe_primary_hit_entity == e2 or ui._aoe_primary_hit_entity == e3,
		"Ball dual-voting: records primary visible hit enemy for combat memory")

	-- Confirming ACCEPT on empty AoE tile commits _last_combat_target!
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(ui._last_combat_target == e1 or ui._last_combat_target == e2 or ui._last_combat_target == e3,
		"Ball ACCEPT on empty floor tile commits primary hit enemy to _last_combat_target")

	-- 1b. Square-distance mode sanity check
	fov_distance_mode = "square"
	local host_sq, _, _, _, _, add_sq = makeHost({ px = 15, py = 20 })
	add_sq({ x = 20, y = 18, name = "sq1" })
	add_sq({ x = 20, y = 22, name = "sq2" })
	add_sq({ x = 24, y = 20, name = "sq3" })
	host_sq:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2 })
	check(host_sq.target.target.x == 22 and host_sq.target.target.y == 20,
		"Ball dual-voting (square): selects unique empty center (22,20) hitting all 3 enemies")
	host_sq.targetmode_key:triggerVirtual("EXIT")
	fov_distance_mode = "circle"
end

-- =========================================================================
-- 2. Ball with stop_block = true (Fireball Early Detonation Simulation)
-- =========================================================================
do
	local host, ui, player, level, map, addActor = makeHost({ px = 10, py = 20 })
	-- Front enemy at (14, 20) blocks straight bolt path to (16, 20), while (16, 22) and (16, 20) are behind it.
	-- Aiming directly at (16, 20) detonates early at (14, 20) (dist 2 from (16,22) is 2, wait: let's put e2 at (17, 20) and e3 at (17, 22) with r=2!)
	-- Direct aim at (17, 20) hits blocker e1 at (14, 20) -> early detonate at (14, 20), dist to (17, 20) is 3 > 2 -> only 1 hit!
	-- Aiming at empty tile (15, 21) bypasses (14, 20) cleanly -> detonates at (15, 21), dist to e1(14,20)=1, e2(17,20)=2, e3(17,22)=2 -> ALL 3 hits!
	local e1 = addActor({ x = 14, y = 20, name = "front_orc" })
	local e2 = addActor({ x = 17, y = 20, name = "back_orc1" })
	local e3 = addActor({ x = 17, y = 22, name = "back_orc2" })

	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, stop_block = true })
	local tx, ty = host.target.target.x, host.target.target.y
	check(tx ~= 14 or ty ~= 20, "Fireball stop_block=true: avoids early detonation on front blocker")
	check(fovDistance(tx, ty, e1.x, e1.y) <= 2 and fovDistance(tx, ty, e2.x, e2.y) <= 2 and fovDistance(tx, ty, e3.x, e3.y) <= 2,
		"Fireball stop_block=true: selects unobstructed aim point (" .. tostring(tx) .. "," .. tostring(ty) .. ") hitting all 3 enemies")
	host.targetmode_key:triggerVirtual("EXIT")
end

-- =========================================================================
-- 3. Beam Beyond-Range / Beyond-FOV Bresenham Slope + Safe Camera Framing
-- =========================================================================
do
	-- Player at (10, 20), FOV sight radius = 8 (tiles with dist > 8 are UNSEEN fog-of-war!)
	local host, ui, player, level, map, addActor = makeHost({
		px = 10, py = 20,
		map = {
			w = 60, h = 60, mwidth = 16, mheight = 12, mx = 2, my = 14,
			seens = function(x, y) return fovDistance(10, 20, x, y) <= 8 end,
		},
	})
	-- Place 2 enemies where aiming at either enemy tile alone misses the other (without force_max_range, or Bresenham slope):
	-- From (10, 20):
	--   Aiming at e1(13, 20) -> hits (11,20),(12,20),(13,20) [1 hit]
	--   Aiming at e2(17, 21) -> Bresenham dx=7, dy=1: (11,20),(12,20),(13,20),(14,21),(15,21),(16,21),(17,21) -> wait let's check e1(14,20), e2(16,21):
	--     To (16,21) dx=6, dy=1: err=5 -> (11,20) err=4 -> (12,20) err=3 -> (13,20) err=2 -> (14,21) MISSES (14,20)!
	--     To (20,21) dx=10, dy=1 (beyond FOV=8 AND range=8!): err=9 -> (11,20) e=8 -> (12,20) e=7 -> (13,20) e=6 -> (14,20) e=5 -> (15,20) e=4 -> (16,21) HITS BOTH e1(14,20) AND e2(16,21)!
	local e1 = addActor({ x = 14, y = 20, name = "beam_orc1" })
	local e2 = addActor({ x = 16, y = 21, name = "beam_orc2" })

	host:targetMode("exclusive", nil, nil, { type = "beam", range = 8 })
	local tx, ty = host.target.target.x, host.target.target.y
	check(tx > 16, "Beam slope tuning: picks extended perimeter aim point past e2 (got " .. tostring(tx) .. "," .. tostring(ty) .. ")")
	-- Verify the chosen Bresenham beam actually skewers BOTH e1 and e2 within range 8!
	local l = makeBresenhamLine(10, 20, tx, ty)
	local hit1, hit2 = false, false
	local lx, ly = l:step(false)
	while lx and ly and fovDistance(10, 20, lx, ly) <= 8 do
		if lx == e1.x and ly == e1.y then hit1 = true end
		if lx == e2.x and ly == e2.y then hit2 = true end
		lx, ly = l:step(false)
	end
	check(hit1 and hit2, "Beam slope tuning: extended aim point skewers BOTH enemies within range 8")
	-- Camera MUST frame visible hit enemy (and keep player visible), NOT pan out into dark fog-of-war!
	check(Mobile.isTileInViewport(e1.x, e1.y, map) and Mobile.isTileInViewport(player.x, player.y, map),
		"Beam extended aim: camera frames visible hit enemies/player instead of dark fog-of-war")
	host.targetmode_key:triggerVirtual("EXIT")
end

-- =========================================================================
-- 4. Cone & Widebeam Off-Axis Aim + Friendly Avoidance
-- =========================================================================
do
	-- 4a. Cone (range=0, radius=6, cone_angle=55, default selffire=false):
	-- Two enemies at +22 deg and -22 deg from east: aiming at either enemy misses the other (~44 deg apart > 27.5 deg half-angle),
	-- while aiming straight east at empty space (26, 20) catches BOTH!
	local host, ui, player, level, map, addActor = makeHost({ px = 20, py = 20 })
	local c1 = addActor({ x = 25, y = 18, name = "cone_top" })    -- atan2(-2, 5) = -21.8 deg
	local c2 = addActor({ x = 25, y = 22, name = "cone_bot" })    -- atan2(+2, 5) = +21.8 deg

	host:targetMode("exclusive", nil, nil, { type = "cone", range = 0, radius = 6, cone_angle = 55 })
	local tx, ty = host.target.target.x, host.target.target.y
	check(ty == 20 and tx > 20, "Cone off-axis: aims at empty center line (y=20) to catch both enemies (got " .. tostring(tx) .. "," .. tostring(ty) .. ")")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 4b. Cone friendly avoidance: ally at (25, 22) (replace c2 with ally) and enemy c1 at (25, 18) with friendlyfire=true:
	-- Aiming directly at c1(25, 18) has cone [-49.3, +5.7] -> safe? Wait: put ally at (25, 19) so direct aim at c1(25, 18) hits ally!
	-- Shifting cone angle further north (around (25, 14) / (-50 deg)) hits c1(25, 18) while excluding ally(25, 19)!
	c2.dead = true
	map:setEntity(25, 22, Map.ACTOR, nil)
	local ally = addActor({ x = 25, y = 19, friendly = true, name = "escort" })
	host:targetMode("exclusive", nil, nil, { type = "cone", range = 0, radius = 6, cone_angle = 55, friendlyfire = true })
	local ctx, cty = host.target.target.x, host.target.target.y
	local hit_c1, hit_ally = false, false
	fovCalcBeamAnyAngle(20, 20, map.w, map.h, 6, 55, 20, 20, ctx - 20, cty - 20, nil, function(_, gx, gy)
		if gx == c1.x and gy == c1.y then hit_c1 = true end
		if gx == ally.x and gy == ally.y then hit_ally = true end
	end)
	check(hit_c1 and not hit_ally, "Cone friendly avoidance: shifts angle to hit enemy while avoiding escort (aim=" .. tostring(ctx) .. "," .. tostring(cty) .. ")")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 4c. Widebeam (real ToME4 contract: range=8, radius=1, selffire=false): two enemies offset at (25, 19) and (25, 21) -> aiming along empty y=20 catches BOTH!
	local host2, ui2, p2, lvl2, map2, add2 = makeHost({ px = 20, py = 20 })
	local w1 = add2({ x = 25, y = 19, name = "wide1" })
	local w2 = add2({ x = 25, y = 21, name = "wide2" })
	host2:targetMode("exclusive", nil, nil, { type = "widebeam", range = 8, radius = 1, selffire = false })
	local wtx, wty = host2.target.target.x, host2.target.target.y
	local hw1, hw2 = false, false
	fovCalcWideBeam(wtx, wty, map2.w, map2.h, 20, 20, 1, nil, function(_, gx, gy)
		if gx == w1.x and gy == w1.y then hw1 = true end
		if gx == w2.x and gy == w2.y then hw2 = true end
	end)
	check(hw1 and hw2, "Widebeam off-axis: selects center path catching both offset enemies (aim=" .. tostring(wtx) .. "," .. tostring(wty) .. ")")
	host2.targetmode_key:triggerVirtual("EXIT")
end

-- =========================================================================
-- 5. Exact friendlyfire / selffire / act_exclude Differentiation
-- =========================================================================
do
	local host, ui, player, level, map, addActor = makeHost({ px = 15, py = 20 })
	local e1 = addActor({ x = 20, y = 18, name = "e1" })
	local e2 = addActor({ x = 20, y = 22, name = "e2" })
	local escort = addActor({ x = 20, y = 20, friendly = true, name = "escort" })
	-- Aiming at (20, 20) (on top of escort) hits BOTH e1 and e2 (dist=2), plus escort!
	-- Safe shot avoiding escort can only hit 1 enemy (e.g. (20, 17) hits e1 only, dist to escort is 3 > 2).

	-- 5a. friendlyfire = false -> MUST freely aim over escort to hit BOTH enemies!
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = false })
	check(fovDistance(host.target.target.x, host.target.target.y, e1.x, e1.y) <= 2
		and fovDistance(host.target.target.x, host.target.target.y, e2.x, e2.y) <= 2,
		"friendlyfire=false: freely targets across ally to hit both enemies")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 5b. friendlyfire = 0 (Spellcraft) -> SAFE, MUST hit BOTH enemies!
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = 0 })
	check(fovDistance(host.target.target.x, host.target.target.y, e1.x, e1.y) <= 2
		and fovDistance(host.target.target.x, host.target.target.y, e2.x, e2.y) <= 2,
		"friendlyfire=0 (Spellcraft): freely targets across ally to hit both enemies")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 5c. friendlyfire = true -> MUST veto hitting escort (shifts away to safe tile hitting e1 without escort)!
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = true })
	check(fovDistance(host.target.target.x, host.target.target.y, escort.x, escort.y) > 2,
		"friendlyfire=true: vetoes hitting escort and shifts to safe offset")
	check(fovDistance(host.target.target.x, host.target.target.y, e1.x, e1.y) <= 2
		or fovDistance(host.target.target.x, host.target.target.y, e2.x, e2.y) <= 2,
		"friendlyfire=true: shifted safe offset still hits an enemy")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 5d. friendlyfire = 35 (partial risk) -> MUST veto hitting escort!
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = 35 })
	check(fovDistance(host.target.target.x, host.target.target.y, escort.x, escort.y) > 2,
		"friendlyfire=35: partial risk vetoes hitting escort")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 5e. act_exclude = { [escort.uid] = true } -> escort excluded, MUST NOT veto!
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = true, act_exclude = { [escort.uid] = true } })
	check(fovDistance(host.target.target.x, host.target.target.y, e1.x, e1.y) <= 2
		and fovDistance(host.target.target.x, host.target.target.y, e2.x, e2.y) <= 2,
		"act_exclude: excluded ally does not veto max-hit AoE")
	host.targetmode_key:triggerVirtual("EXIT")

	-- 5f. selffire = true vs selffire = false / 0 when enemy is adjacent to player!
	local host_s, ui_s, ps, lvls, maps, add_s = makeHost({ px = 20, py = 20 })
	local adj_e = add_s({ x = 22, y = 20, name = "adj_orc" })
	-- Direct aim at (22, 20) with r=2 hits player (20, 20)! Safe shift to (23, 20) or (24, 20) hits adj_e without hitting player!
	host_s:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, selffire = true })
	check(fovDistance(host_s.target.target.x, host_s.target.target.y, ps.x, ps.y) > 2
		and fovDistance(host_s.target.target.x, host_s.target.target.y, adj_e.x, adj_e.y) <= 2,
		"selffire=true: shifts ball away from player while still hitting adjacent enemy")
	host_s.targetmode_key:triggerVirtual("EXIT")

	host_s:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, selffire = 50 })
	check(fovDistance(host_s.target.target.x, host_s.target.target.y, ps.x, ps.y) > 2
		and fovDistance(host_s.target.target.x, host_s.target.target.y, adj_e.x, adj_e.y) <= 2,
		"selffire=50: partial self-fire risk shifts ball away from player")
	host_s.targetmode_key:triggerVirtual("EXIT")

	host_s:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, selffire = false })
	check(host_s.target.target.x == adj_e.x and host_s.target.target.y == adj_e.y,
		"selffire=false: keeps direct aim on adjacent enemy without unnecessary shift")
	host_s.targetmode_key:triggerVirtual("EXIT")

	-- 5g. When ALL possible shots splash an ally -> keep base target (no override) so HUD shows warning!
	local host_v, ui_v, pv, lvlv, mapv, add_v = makeHost({ px = 15, py = 20 })
	local lone_e = add_v({ x = 22, y = 20, name = "trapped_orc" })
	-- Surround lone_e on all 4 sides within r=2 with allies so every ball hitting lone_e hits an ally
	add_v({ x = 20, y = 20, friendly = true })
	add_v({ x = 24, y = 20, friendly = true })
	add_v({ x = 22, y = 18, friendly = true })
	add_v({ x = 22, y = 22, friendly = true })
	host_v:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = true })
	check(host_v.target.target.x == lone_e.x and host_v.target.target.y == lone_e.y and host_v.target.target.entity == lone_e,
		"All-vetoed fallback: keeps Batch 74 base target when every shot splashes an ally")
	host_v.targetmode_key:triggerVirtual("EXIT")
	-- 5h. Wall-shielded ally: wall blocks ball radius splash to ally, so risky-distance tile is still verified safe!
	local host_w, ui_w, pw, lvlw, mapw, add_w, add_wall = makeHost({ px = 20, py = 17 })
	local we1 = add_w({ x = 18, y = 20, name = "wall_e1" })
	local we2 = add_w({ x = 22, y = 20, name = "wall_e2" })
	-- Horizontal wall at y=21 shields ally at (20, 22); player at (20, 17) with selffire=true blocks y=18,19.
	-- Only (20, 20) avoids self-fire AND hits both we1 & we2; it is Chebyshev dist 2 from ally (rough_veto),
	-- but exact calc_circle radius blocker proves wall shields the ally!
	for wx = 17, 23 do add_wall(wx, 21) end
	add_w({ x = 20, y = 22, friendly = true, name = "shielded_ally" })
	host_w:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, friendlyfire = true, selffire = true })
	check(host_w.target.target.x == 20 and host_w.target.target.y == 20,
		"Wall-shielded ally: rough_veto tile is verified safe through wall and hits both enemies (got " .. tostring(host_w.target.target.x) .. "," .. tostring(host_w.target.target.y) .. ")")
	host_w.targetmode_key:triggerVirtual("EXIT")

	-- 5i. Keep each aim fixed while toggling friendly fire. The positive
	-- controls prove that the attack qualifies for risk inference.
	local host_sc, ui_sc, psc, lvlsc, mapsc, add_sc = makeHost({ px = 20, py = 20 })
	local adj_sc = add_sc({ x = 21, y = 20, name = "adj_sc" })
	local ally_sc = add_sc({ x = 22, y = 20, friendly = true, name = "ally_sc" })
	local attack_sc = { name = "Area attack", tactical = { attackarea = 2 } }
	host_sc:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, talent = attack_sc, friendlyfire = 0, selffire = true })
	check(host_sc.target.target.x == adj_sc.x and host_sc.target.target.y == adj_sc.y,
		"R1-N1 Spellcraft friendlyfire=0 + selffire=true: keeps direct aim on adjacent enemy without unnecessary shift")
	host_sc.target.target_type.friendlyfire = true
	local exposed_sc = Mobile.evaluateTarget(psc, lvlsc, host_sc.target)
	check(exposed_sc.ally_count == 1 and exposed_sc.self_hit and exposed_sc.warning_text == "May affect allies: 1 May hit self",
		"R2-N1 aiming at the enemy warns about both the nearby ally and the caster")
	host_sc.target.target_type.friendlyfire = 0
	local ev_sc_self = Mobile.evaluateTarget(psc, lvlsc, host_sc.target)
	check(ev_sc_self.warning_text == nil,
		"R2-N1 friendlyfire=0 suppresses both warnings even with selffire=true")
	host_sc.targetmode_key:triggerVirtual("EXIT")

	local direct_sc = {
		target = { x = ally_sc.x, y = ally_sc.y, entity = ally_sc },
		target_type = Target:getType({ type = "ball", range = 10, radius = 2, talent = attack_sc, friendlyfire = true, selffire = 0 }),
	}
	local exposed_friend = Mobile.evaluateTarget(psc, lvlsc, direct_sc)
	check(exposed_friend.ally_count == 1 and not exposed_friend.self_hit and exposed_friend.warning_text == "May affect allies: 1",
		"R2-N1 aiming at the ally with selffire=0 warns only about the ally")
	direct_sc.target_type.friendlyfire = 0
	local ev_sc_friend = Mobile.evaluateTarget(psc, lvlsc, direct_sc)
	check(ev_sc_friend.warning_text == nil,
		"R2-N1 friendlyfire=0 and selffire=0 produce no warnings")

	-- 5j. R1-N4: grid_exclude uses key-existence (~= nil), matching ActorProject.lua pairs() removal
	local host_ge, _, pge, lvlge, mapge, add_ge = makeHost({ px = 18, py = 20 })
	add_ge({ x = 21, y = 18, name = "ge1" })
	add_ge({ x = 21, y = 22, name = "ge2" })
	add_ge({ x = 24, y = 20, name = "ge3" })
	local res_ge = Mobile.optimizeMobileAoETarget(pge, lvlge,
		Target:getType({ type = "ball", range = 10, radius = 2, grid_exclude = { [24] = { [20] = false } } }),
		{ type = "ball", range = 10, radius = 2, grid_exclude = { [24] = { [20] = false } } },
		{})
	check(res_ge ~= nil and res_ge.enemy_hits == 2,
		"R1-N4 grid_exclude: value=false key still excludes grid from AoE hit count (got " .. tostring(res_ge and res_ge.enemy_hits) .. ")")

	-- 5k. R1-N2: Pure beam zero-length stop_x, stop_y parity (selffire=true on origin hits self)
	local host_zb, _, pzb, lvlzb, mapzb, add_zb = makeHost({ px = 20, py = 20 })
	add_zb({ x = 21, y = 20, name = "zb1" })
	add_zb({ x = 22, y = 20, name = "zb2" })
	local res_zb = Mobile.optimizeMobileAoETarget(pzb, lvlzb,
		Target:getType({ type = "beam", range = 0, selffire = true }),
		{ type = "beam", range = 0, selffire = true },
		{})
	check(res_zb == nil, "R1-N2: zero-length beam evaluates stop_x,stop_y (origin) without falsely claiming hits")

	-- 5l. R1-N3: Non-actor block_move entity (e.g. closed door/barrier on Map.OBJECT) blocks stop_block path
	local host_na, _, pna, lvlna, mapna, add_na = makeHost({ px = 10, py = 20 })
	local na1 = add_na({ x = 16, y = 20, name = "behind_door1" })
	local na2 = add_na({ x = 16, y = 22, name = "behind_door2" })
	mapna:setEntity(14, 20, Map.OBJECT, { block_move = true, name = "closed_door" })
	local res_na = Mobile.optimizeMobileAoETarget(pna, lvlna,
		Target:getType({ type = "ball", range = 10, radius = 2, stop_block = true }),
		{ type = "ball", range = 10, radius = 2, stop_block = true },
		{ base_target = na1 })
	check(res_na ~= nil and res_na.enemy_hits == 2 and res_na.ty ~= 20,
		"R1-N3 non-actor blocker: closed door blocks straight path to (16,20) so optimizer routes around it (aim=" .. tostring(res_na and res_na.tx) .. "," .. tostring(res_na and res_na.ty) .. ")")

	-- 5m. R1-M3: 4-tuple corner-block test (diagonal wall corner blocks diagonal projectile)
	local host_cb, _, pcb, lvlcb, mapcb, add_cb, add_wall_cb = makeHost({ px = 20, py = 20 })
	add_wall_cb(21, 20)
	add_wall_cb(20, 21)
	local cb1 = add_cb({ x = 22, y = 22, name = "corner_e1" })
	local cb2 = add_cb({ x = 22, y = 23, name = "corner_e2" })
	local res_cb = Mobile.optimizeMobileAoETarget(pcb, lvlcb,
		Target:getType({ type = "ball", range = 10, radius = 1, selffire = false }),
		{ type = "ball", range = 10, radius = 1, selffire = false },
		{ base_target = cb1 })
	check(res_cb == nil, "R1-M3 4-tuple corner-block: diagonal walls at (21,20)+(20,21) stop diagonal shot at corner")
end

-- =========================================================================
-- 6. Anchor Preservation (Boss Focus-Fire Continuity)
-- =========================================================================
do
	local host, ui, player, level, map, addActor = makeHost({ px = 15, py = 20 })
	local boss = addActor({ x = 25, y = 20, name = "boss" })
	-- 3 trash mobs clustered far from boss at (19, 15), (20, 15), (21, 15)
	addActor({ x = 19, y = 15, name = "trash1" })
	addActor({ x = 20, y = 15, name = "trash2" })
	addActor({ x = 21, y = 15, name = "trash3" })

	ui._last_combat_target = boss
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 12, radius = 2 })
	check(host.target.target.x == boss.x and host.target.target.y == boss.y,
		"Anchor preservation: does NOT abandon focused Boss for 3 unrelated trash mobs")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Add 2 adds near Boss at (27, 19) and (27, 21) -> shifting 1 tile to (26, 20) hits Boss + both adds (3 hits covering Boss!)
	local add1 = addActor({ x = 27, y = 19, name = "add1" })
	local add2 = addActor({ x = 27, y = 21, name = "add2" })
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 14, radius = 2 })
	check(fovDistance(host.target.target.x, host.target.target.y, boss.x, boss.y) <= 2
		and fovDistance(host.target.target.x, host.target.target.y, add1.x, add1.y) <= 2
		and fovDistance(host.target.target.x, host.target.target.y, add2.x, add2.y) <= 2,
		"Anchor preservation: shifts 1 tile to hit focused Boss plus 2 nearby adds")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Adjacent escort next to Boss -> shifts away from escort while STILL hitting Boss!
	add1.dead = true; map:setEntity(27, 19, Map.ACTOR, nil)
	add2.dead = true; map:setEntity(27, 21, Map.ACTOR, nil)
	local b_escort = addActor({ x = 24, y = 20, friendly = true, name = "boss_escort" })
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 14, radius = 2, friendlyfire = true })
	check(fovDistance(host.target.target.x, host.target.target.y, boss.x, boss.y) <= 2
		and fovDistance(host.target.target.x, host.target.target.y, b_escort.x, b_escort.y) > 2,
		"Anchor preservation: shifts safely to still hit Boss while avoiding adjacent escort")
	host.targetmode_key:triggerVirtual("EXIT")
end

-- =========================================================================
-- 7. Zero-RNG & Fog-of-War Safety
-- =========================================================================
do
	local host, ui, player, level, map, addActor, _, getNoCacheCalls = makeHost({
		px = 15, py = 20,
		can_see_cache = "nil", -- test with can_see_cache == nil
		map = {
			w = 60, h = 60, mwidth = 20, mheight = 12, mx = 10, my = 14,
			seens = function(x, y) return x <= 22 end, -- x > 22 is unseen fog-of-war!
		},
	})
	local vis_e = addActor({ x = 20, y = 20, name = "visible_orc" })
	-- Uncached stealthed & invisible enemies clustered at (21, 18) & (22, 18), plus fog-of-war enemies at (23, 20), (24, 20)
	addActor({ x = 21, y = 18, stealth = 30, name = "stealthed_rogue" })
	addActor({ x = 22, y = 18, invisible = 30, name = "invis_stalker" })
	addActor({ x = 23, y = 20, name = "fog_orc1" })
	addActor({ x = 24, y = 20, name = "fog_orc2" })

	local rng_before = rng_percent_calls
	local nc_before = getNoCacheCalls()
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, stop_block = true })
	check(host.target.target.x == vis_e.x and host.target.target.y == vis_e.y,
		"Zero-RNG & FoW (cache=nil): unseen/stealthed/invisible enemies are never counted as AoE hits")
	check(rng_percent_calls == rng_before and getNoCacheCalls() == nc_before,
		"Zero-RNG (cache=nil): 0 rng.percent and 0 canSeeNoCache calls during AoE optimization")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Repeat with empty can_see_cache = {}
	player.can_see_cache = {}
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, stop_block = true })
	check(host.target.target.x == vis_e.x and host.target.target.y == vis_e.y,
		"Zero-RNG & FoW (cache={}): unseen/stealthed/invisible enemies are never counted")
	check(rng_percent_calls == rng_before and getNoCacheCalls() == nc_before,
		"Zero-RNG (cache={}): 0 rng.percent and 0 canSeeNoCache calls during AoE optimization")
	host.targetmode_key:triggerVirtual("EXIT")

	-- R1-M1: Uncached stealthed & invisible enemies DIRECTLY ON THE LINE OF FIRE (isTargetPathReachable + evaluateTarget)!
	for _, cache_mode in ipairs({ "nil", "empty" }) do
		local h_lof, u_lof, p_lof, lvl_lof, m_lof, add_lof, _, get_nc_lof = makeHost({
			px = 20, py = 20,
			can_see_cache = (cache_mode == "nil") and "nil" or "empty",
		})
		add_lof({ x = 22, y = 20, stealth = 40, name = "lof_stealth" })
		add_lof({ x = 23, y = 20, invisible = 40, name = "lof_invis" })
		add_lof({ x = 25, y = 20, name = "vis_t1" })
		add_lof({ x = 25, y = 22, name = "vis_t2" })

		local r0 = rng_percent_calls
		local nc0 = get_nc_lof()
		h_lof:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, stop_block = true })
		local ev_lof = Mobile.evaluateTarget(p_lof, lvl_lof, h_lof.target)
		check(ev_lof ~= nil and ev_lof.valid == true,
			"R1-M1 (" .. cache_mode .. "): evaluateTarget succeeds cleanly with stealthed/invis actors on line of fire")
		check(rng_percent_calls == r0 and get_nc_lof() == nc0,
			"R1-M1 (" .. cache_mode .. "): 0 rng.percent and 0 canSeeNoCache calls through full targetMode + evaluateTarget")
		h_lof.targetmode_key:triggerVirtual("EXIT")
	end

	-- B75r2 Major 1: Uncached stealthed & invisible actor directly ON the final AoE aim tile (22, 20)!
	-- Verifies 0 rng.percent and 0 canSeeNoCache across targetMode + evaluateTarget + canConfirmMobileTarget,
	-- and confirms the hidden actor on (22, 20) is never leaked into ev.entity or ev.target_name!
	for _, cache_mode in ipairs({ "nil", "empty" }) do
		for _, hide_kind in ipairs({ "stealth", "invisible" }) do
			local h_aim, u_aim, p_aim, lvl_aim, m_aim, add_aim, _, get_nc_aim = makeHost({
				px = 18, py = 20,
				can_see_cache = (cache_mode == "nil") and "nil" or "empty",
			})
			add_aim({ x = 21, y = 18, name = "tri_e1" })
			add_aim({ x = 21, y = 22, name = "tri_e2" })
			add_aim({ x = 24, y = 20, name = "tri_e3" })
			local hidden_center = add_aim({
				x = 22, y = 20,
				stealth = (hide_kind == "stealth") and 40 or nil,
				invisible = (hide_kind == "invisible") and 40 or nil,
				name = "Secret Assassin",
			})

			local r0 = rng_percent_calls
			local nc0 = get_nc_aim()
			h_aim:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2 })
			check(h_aim.target.target.x == 22 and h_aim.target.target.y == 20 and h_aim.target.target.entity == nil,
				"B75r2 M1 (" .. cache_mode .. "/" .. hide_kind .. "): AoE still picks center (22,20) without leaking hidden actor")
			local ev_aim = Mobile.evaluateTarget(p_aim, lvl_aim, h_aim.target)
			local can_cf = u_aim:canConfirmMobileTarget()
			check(ev_aim ~= nil and ev_aim.valid == true and ev_aim.entity == nil and can_cf == true,
				"B75r2 M1 (" .. cache_mode .. "/" .. hide_kind .. "): evaluateTarget & canConfirmMobileTarget suppress hidden actor on aim tile")
			check(ev_aim.target_name ~= "Secret Assassin" and ev_aim.summary:find("Secret Assassin") == nil,
				"B75r2 M1 (" .. cache_mode .. "/" .. hide_kind .. "): hidden actor name is never leaked")
			check(rng_percent_calls == r0 and get_nc_aim() == nc0,
				"B75r2 M1 (" .. cache_mode .. "/" .. hide_kind .. "): 0 rng.percent and 0 canSeeNoCache calls across targetMode + evaluateTarget + canConfirmMobileTarget")
			h_aim.targetmode_key:triggerVirtual("EXIT")
		end
	end

	-- B75r2 Minor-Nit 1: Independent base_target (#17 outside nearest 16) counts against widebeam max_cands=18 budget!
	do
		local h_b, _, p_b, lvl_b, m_b, add_b = makeHost({ px = 25, py = 25, map = { w = 60, h = 60, mwidth = 20, mheight = 12, mx = 15, my = 19 } })
		-- 16 close enemies spread around player + enemy #17 far away at (43, 25) (dist 18 <= range 20)
		for i = 1, 16 do
			local ang = (i - 1) * (2 * math.pi / 16)
			local ex = math.floor(25 + math.cos(ang) * (3 + (i % 4)) + 0.5)
			local ey = math.floor(25 + math.sin(ang) * (3 + (i % 4)) + 0.5)
			add_b({ x = ex, y = ey, name = "wb_near_" .. i })
		end
		local e17 = add_b({ x = 43, y = 25, name = "wb_far_17" })
		local wb_calls = 0
		local orig_wb = core.fov.calc_wide_beam
		core.fov.calc_wide_beam = function(...)
			wb_calls = wb_calls + 1
			return orig_wb(...)
		end
		local wb_t = { type = "widebeam", range = 20, radius = 2, selffire = false }
		Mobile.optimizeMobileAoETarget(p_b, lvl_b, Target:getType(wb_t), wb_t, { base_target = e17 })
		core.fov.calc_wide_beam = orig_wb
		check(wb_calls <= 18, "B75r2 N1: widebeam with independent 17th base_target runs <= 18 simulations (got " .. tostring(wb_calls) .. ")")
	end
end

-- =========================================================================
-- 8. Exclusions & Desktop Zero Regression
-- =========================================================================
do
	local host, ui, player, level, map, addActor = makeHost({ px = 15, py = 20 })
	addActor({ x = 20, y = 18, name = "o1" })
	addActor({ x = 20, y = 22, name = "o2" })
	addActor({ x = 24, y = 20, name = "o3" })

	-- Whitelist rejections
	check(Mobile.classifyMobileAoEShape({ type = "wall", halflength = 3 }, Target:getType({ type = "wall", halflength = 3 })) == nil, "Excludes wall")
	check(Mobile.classifyMobileAoEShape({ type = "triangle", tri_points = 3 }, Target:getType({ type = "triangle", tri_points = 3 })) == nil, "Excludes triangle")
	check(Mobile.classifyMobileAoEShape({ multiple = true, { type = "ball", radius = 2 } }, { multiple = true }) == nil, "Excludes multiple")
	check(Mobile.classifyMobileAoEShape({ type = "ball", radius = 2, stop_before_target = true }, Target:getType({ type = "ball", radius = 2, stop_before_target = true })) == nil, "Excludes stop_before_target")
	check(Mobile.classifyMobileAoEShape({ type = "ball", radius = 2, filter = function() return true end }, Target:getType({ type = "ball", radius = 2, filter = function() return true end })) == nil, "Excludes custom filter")
	check(Mobile.classifyMobileAoEShape({ type = "ball", radius = 2, block_path = function() return false, true, true end }, Target:getType({ type = "ball", radius = 2, block_path = function() return false, true, true end })) == nil, "Excludes custom block_path")
	check(Mobile.classifyMobileAoEShape({ type = "ball", radius = 2, block_radius = function() return false end }, Target:getType({ type = "ball", radius = 2, block_radius = function() return false end })) == nil, "Excludes custom block_radius")
	check(Mobile.classifyMobileAoEShape({ type = "ball", range = 0, radius = 3 }, Target:getType({ type = "ball", range = 0, radius = 3 })) == nil, "Excludes range=0 self-nova ball")
	check(Mobile.classifyMobileAoEShape({ type = "beam_ball", range = 10, radius = 2 }, Target:getType({ type = "beam_ball", range = 10, radius = 2 })) == nil, "Excludes combo multi-shape (beam+ball)")

	-- R1-M2: Excludes no_restrict (prevents extended beam from hitting distant uncollected friendlies)
	local nr_t = { type = "beam", range = 4, no_restrict = true, friendlyfire = true }
	check(Mobile.classifyMobileAoEShape(nr_t, Target:getType(nr_t)) == nil, "R1-M2: excludes no_restrict beam")
	local h_nr, _, _, _, _, add_nr = makeHost({ px = 15, py = 20 })
	local nr_e1 = add_nr({ x = 18, y = 20, name = "nr_e1" })
	add_nr({ x = 19, y = 21, name = "nr_e2" })
	add_nr({ x = 27, y = 20, friendly = true, name = "distant_ally" })
	h_nr:targetMode("exclusive", nil, nil, nr_t)
	check(h_nr.target.target.entity == nr_e1 and h_nr.target.target.x == 18 and h_nr.target.target.y == 20,
		"R1-M2: no_restrict beam skips AoE override and keeps base target without shooting distant ally")
	h_nr.targetmode_key:triggerVirtual("EXIT")

	-- R2-M1: Excludes compound types ("ballbolt" Pound, "hitball" Fearless Cleave) & simple_dir_request
	local pound_t = { type = "ballbolt", range = 6, radius = 2 }
	local cleave_t = { type = "hitball", range = 1, radius = 1, simple_dir_request = true }
	local sdr_t = { type = "ball", range = 6, radius = 2, simple_dir_request = true }
	check(Mobile.classifyMobileAoEShape(pound_t, Target:getType(pound_t)) == nil, "R2-M1: excludes ballbolt (Pound)")
	check(Mobile.classifyMobileAoEShape(cleave_t, Target:getType(cleave_t)) == nil, "R2-M1: excludes hitball (Fearless Cleave)")
	check(Mobile.classifyMobileAoEShape(sdr_t, Target:getType(sdr_t)) == nil, "R2-M1: excludes simple_dir_request")
	host:targetMode("exclusive", nil, nil, pound_t)
	check(host.target.target.entity ~= nil, "R2-M1: ballbolt (Pound) stays locked on enemy entity (never empty floor)")
	host.targetmode_key:triggerVirtual("EXIT")
	host:targetMode("exclusive", nil, nil, cleave_t)
	check(host.target.target.entity ~= nil, "R2-M1: hitball (Fearless Cleave) stays locked on enemy entity")
	host.targetmode_key:triggerVirtual("EXIT")

	-- nolock teleport ball remains free-aim P2 (never locks or AoE-optimizes enemies)
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2, nolock = true })
	check(host.target.target.x == player.x and host.target.target.y == player.y and host.target.target.entity == nil,
		"Excludes nolock teleport ball (stays free-aim P2)")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Desktop (isMobileUI() == false) 100% unchanged: targets nearest enemy, NEVER empty center (22, 20)
	mock_mobile = false
	config.settings.mobile_ui = false
	host.target.target.entity = nil
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 10, radius = 2 })
	check(host.target.target.entity ~= nil and not (host.target.target.x == 22 and host.target.target.y == 20),
		"Desktop zero regression: vanilla scan locks enemy directly without mobile AoE override")
	host.targetmode_key:triggerVirtual("EXIT")
	mock_mobile = true
	config.settings.mobile_ui = true
end

-- =========================================================================
-- 9. Performance Micro-Benchmark (16 enemies + 6 friendlies across all 4 shapes)
-- =========================================================================
do
	local host, ui, player, level, map, addActor = makeHost({ px = 20, py = 20 })
	for i = 1, 16 do
		local ang = (i - 1) * (2 * math.pi / 16)
		local ex = math.floor(20 + math.cos(ang) * (4 + (i % 5)) + 0.5)
		local ey = math.floor(20 + math.sin(ang) * (4 + (i % 5)) + 0.5)
		addActor({ x = ex, y = ey, name = "bench_e" .. i })
	end
	for i = 1, 6 do
		local ang = (i - 0.5) * (2 * math.pi / 6)
		local fx = math.floor(20 + math.cos(ang) * 5 + 0.5)
		local fy = math.floor(20 + math.sin(ang) * 5 + 0.5)
		addActor({ x = fx, y = fy, friendly = true, name = "bench_f" .. i })
	end

	local specs = {
		{ label = "ball", t = { type = "ball", range = 10, radius = 3, friendlyfire = true } },
		{ label = "beam", t = { type = "beam", range = 10, friendlyfire = true } },
		{ label = "cone", t = { type = "cone", range = 0, radius = 7, cone_angle = 55, friendlyfire = true } },
		{ label = "widebeam", t = { type = "widebeam", range = 10, radius = 1, selffire = false, friendlyfire = true } },
	}
	local N_ITERS = 25
	local timings = {}
	for _, sp in ipairs(specs) do
		local tt = Target:getType(sp.t)
		-- Warm up JIT
		Mobile.optimizeMobileAoETarget(player, level, tt, sp.t, {})
		local t0 = os.clock()
		for _ = 1, N_ITERS do
			Mobile.optimizeMobileAoETarget(player, level, tt, sp.t, {})
		end
		local ms = ((os.clock() - t0) / N_ITERS) * 1000
		timings[#timings + 1] = string.format("%s=%.3fms", sp.label, ms)
		check(ms < 10.0, "Perf " .. sp.label .. " well within budget (" .. string.format("%.3fms", ms) .. ")")
	end
	print("Batch 75 micro-benchmark (16 enemies + 6 friendlies): " .. table.concat(timings, ", "))
end

if failed > 0 then
	io.stderr:write(string.format("mobile_aoe_targeting_75_test: %d PASSED, %d FAILED\n", passed, failed))
	os.exit(1)
end
print(string.format("mobile_aoe_targeting_75_test: ALL %d CHECKS PASSED", passed))
