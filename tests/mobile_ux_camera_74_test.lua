-- Batch 74 regression tests:
-- Fix 1: Targeting info banner always pinned at top-center
-- Fix 2: Terrain & actor names localized via Grid:getName() / _t(..., "entity name")
-- Fix 3: Full 1..7 hotkey bar paging (no trailing empty page skip)
-- Fix 4: Mobile smart target-locking, three-state camera, single-step framing,
--        FREE_PAN approach-hold + 5 hard safety fuses, zero RNG drift, zero desktop regression

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f, err = loadfile(path)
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

-- Deterministic Chinese translation table for entity name tests
local mock_locale = "zh_hans"
local zh_entity_names = {
	["grass"] = "草地",
	["floor"] = "地板",
	["wall"] = "墙壁",
	["skeleton mage"] = "骷髅法师",
	["orc warrior"] = "兽人战士",
}
_G._t = function(s, tag)
	if mock_locale == "zh_hans" and tag == "entity name" and zh_entity_names[s] then
		return zh_entity_names[s]
	end
	return s
end
_G.forceprint = function() end
_G.tstring = function(x) return tostring(x) end

_G.config = {
	settings = {
		locale = "zh_hans",
		mobile_ui = true,
		mobile_hud_layout = "floating",
		mobile_hud_scale = 1.0,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
		tome = { scroll_dist = 8 },
		auto_accept_target = false,
	},
}

local mock_mobile = true
_G.util = {
	talentCoroutine = coroutine.running,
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
		local map_d = {
			[1] = { -1, 1 }, [2] = { 0, 1 }, [3] = { 1, 1 },
			[4] = { -1, 0 }, [5] = { 0, 0 }, [6] = { 1, 0 },
			[7] = { -1, -1 }, [8] = { 0, -1 }, [9] = { 1, -1 },
		}
		local d = map_d[dir] or { 0, 0 }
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

-- Real Bresenham-like line stepper + FOV helpers for production Target / Mobile / GameTargeting
local function makeLine(x1, y1, x2, y2)
	local cx, cy = x1, y1
	return {
		step = function()
			if cx == x2 and cy == y2 then return nil, nil end
			if cx < x2 then cx = cx + 1 elseif cx > x2 then cx = cx - 1 end
			if cy < y2 then cy = cy + 1 elseif cy > y2 then cy = cy - 1 end
			return cx, cy
		end,
	}
end

_G.core = {
	fov = {
		distance = function(x1, y1, x2, y2)
			return math.max(math.abs(x1 - x2), math.abs(y1 - y2))
		end,
		line = makeLine,
		calc_circle = function(sx, sy, w, h, rad, apply)
			for x = math.max(0, sx - rad), math.min(w - 1, sx + rad) do
				for y = math.max(0, sy - rad), math.min(h - 1, sy + rad) do
					if math.max(math.abs(x - sx), math.abs(y - sy)) <= rad then
						apply(nil, x, y)
					end
				end
			end
		end,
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
				draw = function(_, s)
					return { { w = #tostring(s) * 8, h = 16, _tex = { toScreenFull = function() end }, _tex_w = #tostring(s) * 8, _tex_h = 16 } }
				end,
			}
		end,
		drawQuad = function() end,
		forceRedraw = function() end,
		newSurface = function()
			return {
				erase = function() end,
				glTexture = function() return {} end,
			}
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

-- Stubs for engine visuals/UI dependencies not needed for headless logic tests
package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.ui.Base"] = {
	init = function() end,
	makeFrame = function() return {} end,
	drawFrame = function() end,
	drawFontLine = function(_, font, text)
		local clean = tostring(text):gsub("#[^#]*#", "")
		return { w = #clean * 8, h = 16 }
	end,
	textureToScreen = function() end,
	sound = function() end,
}
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function(self) self.places = {} end,
	setupMinimap = function() end,
}
package.loaded["mod.class.uiset.MobileInspectCard"] = {
	isActorStrictlyVisible = function(e, tx, ty, map, player)
		if not (e and not e.dead and e.x == tx and e.y == ty) then return false end
		if map and map.seens and not map.seens(tx, ty) then return false end
		if player and player.canSee and not player:canSee(e) then return false end
		return true
	end,
}
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.DamageType"] = { get = function() return {} end }
package.loaded["mod.class.interface.Combat"] = { logCombat = function() end }
package.loaded["engine.Grid"] = {
	init = function(self, t)
		if type(t) == "table" then
			for k, v in pairs(t) do self[k] = v end
		end
	end,
}
_G.engine = _G.engine or {}
_G.engine.Grid = package.loaded["engine.Grid"]
_G.engine.Tiles = {
	loadImage = function()
		return { glTexture = function() return {} end }
	end,
}

-- Minimal KeyBind class that supports addCommands / addBinds / triggerVirtual / setCurrent
local KeyBind = {}
KeyBind.__index = KeyBind
function KeyBind.new()
	return setmetatable({ binds = {}, cmds = {}, triggered = {} }, KeyBind)
end
function KeyBind:addCommands(c)
	for k, v in pairs(c or {}) do self.cmds[k] = v end
end
function KeyBind:addBinds(b)
	for k, v in pairs(b or {}) do self.binds[k] = v end
end
function KeyBind:setCurrent() end
function KeyBind:triggerVirtual(k)
	self.triggered[#self.triggered + 1] = k
	if self.binds[k] then self.binds[k]() end
end
package.loaded["engine.KeyBind"] = KeyBind
_G.engine.KeyBind = KeyBind

local next_yesno_notok = false
local yesno_calls = 0
local last_list_popup = nil
local DialogStub = {
	listPopup = function(_, title, desc, items, w, h, fct)
		last_list_popup = { title = title, desc = desc, items = items, w = w, h = h, fct = fct }
		return last_list_popup
	end,
	yesnoPopup = function(_, title, text, fct)
		yesno_calls = yesno_calls + 1
		if fct then fct(next_yesno_notok) end
	end,
	simplePopup = function() end,
}
package.loaded["engine.ui.Dialog"] = DialogStub

-- Production Map viewport/scroll helpers wired into our test map builder
local Map = {
	TERRAIN = 1,
	OBJECT = 2,
	ACTOR = 3,
	TRAP = 4,
	PROJECTILE = 5,
	display_x = 0,
	display_y = 0,
	tile_w = 64,
	tile_h = 64,
	setViewerFaction = function() end,
	viewport = { width = 1280, height = 720, mwidth = 20, mheight = 12 },
}
package.loaded["engine.Map"] = Map
_G.engine.Map = Map

-- Load real production Map methods for scroll/bounds math
local function makeProdMap(opts)
	opts = opts or {}
	local w = opts.w or 60
	local h = opts.h or 60
	local mw = opts.mwidth or 20
	local mh = opts.mheight or 12
	local tw = opts.tile_w or 64
	local th = opts.tile_h or 64
	local zoom = opts.zoom or 1
	local scroll_calls = {}
	local move_surround_calls = {}
	local grid = {}
	local m = {
		w = w, h = h,
		mx = opts.mx or 0, my = opts.my or 0,
		display_x = opts.display_x or 0, display_y = opts.display_y or 0,
		tile_w = tw, tile_h = th, zoom = zoom,
		smooth_scroll = opts.smooth_scroll or 10,
		viewport = { width = mw * tw * zoom, height = mh * th * zoom, mwidth = mw, mheight = mh },
		viewport_padding_2 = opts.pad2 or 0,
		viewport_padding_4 = opts.pad4 or 0,
		viewport_padding_6 = opts.pad6 or 0,
		viewport_padding_8 = opts.pad8 or 0,
		changed = false,
		_grid = grid,
		_scroll_calls = scroll_calls,
		_move_surround_calls = move_surround_calls,
		_map = {
			setScroll = function(_, mx, my, smooth)
				scroll_calls[#scroll_calls + 1] = { mx = mx, my = my, smooth = smooth }
			end,
			getScroll = function() return 0, 0 end,
		},
		seens_fn = opts.seens or function() return true end,
		remembers_fn = opts.remembers or function() return false end,
		attrs_map = {},
	}
	m.seens = function(x, y) return m.seens_fn(x, y) end
	m.remembers = function(x, y) return m.remembers_fn(x, y) end
	m.attrs = function(x, y, k, v)
		local key = tostring(x) .. "," .. tostring(y) .. ":" .. tostring(k)
		if v ~= nil then m.attrs_map[key] = v end
		return m.attrs_map[key]
	end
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
	function m:getZoomedTileSize()
		return self.tile_w * self.zoom, self.tile_h * self.zoom
	end
	function m:checkMapViewBounded()
		if self.mx < -self.viewport_padding_4 then self.mx = -self.viewport_padding_4 end
		if self.my < -self.viewport_padding_8 then self.my = -self.viewport_padding_8 end
		if self.mx > self.w - self.viewport.mwidth + self.viewport_padding_6 then
			self.mx = self.w - self.viewport.mwidth + self.viewport_padding_6
		end
		if self.my > self.h - self.viewport.mheight + self.viewport_padding_2 then
			self.my = self.h - self.viewport.mheight + self.viewport_padding_2
		end
		if self.w + self.viewport_padding_4 + self.viewport_padding_6 < self.viewport.mwidth then
			self.mx = math.floor((self.w - self.viewport.mwidth) / 2)
		end
		if self.h + self.viewport_padding_8 + self.viewport_padding_2 < self.viewport.mheight then
			self.my = math.floor((self.h - self.viewport.mheight) / 2)
		end
		self._map:setScroll(self.mx, self.my, self.smooth_scroll)
	end
	function m:centerViewAround(x, y)
		self.mx = x - math.floor(self.viewport.mwidth / 2)
		self.my = y - math.floor(self.viewport.mheight / 2)
		self.changed = true
		self:checkMapViewBounded()
	end
	function m:moveViewSurround(x, y, marginx, marginy, ignore_padding)
		move_surround_calls[#move_surround_calls + 1] = { x = x, y = y, mx = marginx, my = marginy, ign = ignore_padding }
		local omx, omy = self.mx, self.my
		if marginx * 2 > self.viewport.mwidth then
			self.mx = x - math.floor(self.viewport.mwidth / 2)
		elseif self.mx + marginx >= x then
			self.mx = x - marginx
		elseif self.mx + self.viewport.mwidth - marginx <= x then
			self.mx = x - self.viewport.mwidth + marginx
		end
		if marginy * 2 > self.viewport.mheight then
			self.my = y - math.floor(self.viewport.mheight / 2)
		elseif self.my + marginy >= y then
			self.my = y - marginy
		elseif self.my + self.viewport.mheight - marginy <= y then
			self.my = y - self.viewport.mheight + marginy
		end
		self:checkMapViewBounded()
		return self.mx - omx, self.my - omy
	end
	function m:getMouseTile(mx_px, my_px)
		local ztw, zth = self:getZoomedTileSize()
		return math.floor((mx_px - self.display_x) / ztw) + self.mx,
			math.floor((my_px - self.display_y) / zth) + self.my
	end
	function m:getTileToScreen(tx, ty, center)
		if not tx or not ty then return nil, nil end
		if center then tx = tx + 0.5; ty = ty + 0.5 end
		local ztw, zth = self:getZoomedTileSize()
		return (tx - self.mx) * ztw + self.display_x, (ty - self.my) * zth + self.display_y
	end
	return setmetatable(m, {
		__call = function(self, x, y, layer)
			return self._grid[x] and self._grid[x][y] and self._grid[x][y][layer]
		end,
	})
end

-- Load real production modules
local Target = require "engine.Target"
local GameTargeting = require "engine.interface.GameTargeting"
local Grid = require "mod.class.Grid"
local Mobile = require "mod.class.uiset.Mobile"

-- Extract real production Player:move function from Player.lua
local function loadProdPlayerMove()
	local f = assert(io.open("game/modules/tome/class/Player.lua", "r"))
	local src = f:read("*a")
	f:close()
	local s_idx = assert(src:find("function _M:move%(x, y, force%)"), "Player:move not found")
	local e_idx = assert(src:find("\nfunction _M:actBase%(%)", s_idx), "Player:actBase not found")
	local chunk_src = "local _M = {}\n" .. src:sub(s_idx, e_idx - 1) .. "\nreturn _M.move\n"
	local fn = assert(loadstring(chunk_src, "Player_move_prod"))
	return fn()
end
local prodPlayerMove = loadProdPlayerMove()

-- Extract real production Actor:canSee, Actor:canSeeNoCache, and Entity:attr
local function loadProdActorVisibility()
	local f = assert(io.open("game/modules/tome/class/Actor.lua", "r"))
	local src = f:read("*a")
	f:close()
	local s_idx = assert(src:find("function _M:canSeeNoCache%(actor, def, def_pct%)"), "Actor:canSeeNoCache not found")
	local e_idx = assert(src:find("\n--- Reset our own seeing cache", s_idx), "Actor:resetCanSeeCache not found")
	local chunk_src = "local _M = {}\n" .. src:sub(s_idx, e_idx - 1) .. "\nreturn _M\n"
	local fn = assert(loadstring(chunk_src, "Actor_canSee_prod"))
	return fn()
end
local prodActorVis = loadProdActorVisibility()

local function loadProdEntityAttr()
	local f = assert(io.open("game/engines/default/engine/Entity.lua", "r"))
	local src = f:read("*a")
	f:close()
	local s_idx = assert(src:find("function _M:attr%(prop, v, fix%)"), "Entity:attr not found")
	local e_idx = assert(src:find("\n--- Loads a list of entities", s_idx), "Entity:loadList not found")
	local chunk_src = "local _M = {}\n" .. src:sub(s_idx, e_idx - 1) .. "\nreturn _M.attr\n"
	local fn = assert(loadstring(chunk_src, "Entity_attr_prod"))
	return fn()
end
local prodEntityAttr = loadProdEntityAttr()

local rng_percent_calls = 0
_G.rng = {
	percent = function(p)
		rng_percent_calls = rng_percent_calls + 1
		return true
	end,
}

_G.mod = {
	class = {
		Actor = {
			move = function(self, x, y, force)
				if self._bump_attack_next_move then
					self._bump_attack_next_move = false
					return true -- real engine.Actor:move returns true on bump-attack without changing x, y
				end
				if self._block_next_move then
					self._block_next_move = false
					return false
				end
				self.x, self.y = x, y
				return true
			end,
		},
	},
}
_G.Map = Map

-- Helper to construct a real GameTargeting + Mobile host
local function makeGameHost(opts)
	opts = opts or {}
	local map = makeProdMap(opts.map or { w = 80, h = 80, mwidth = 20, mheight = 12, mx = 20, my = 24 })
	local player = {
		x = opts.px or 30, y = opts.py or 30,
		sight = opts.sight or 10,
		life = opts.life or 100, max_life = 100,
		faction = "players",
		__is_actor = true,
		reactionToward = function(_, other)
			if not other then return 0 end
			if other.friendly then return 100 end
			return -100
		end,
		hasLOS = function(_, x, y) return true end,
		canSee = function(_, e) return true end,
		enoughEnergy = function() return true end,
		move = prodPlayerMove,
	}
	if opts.with_can_see_cache then
		player.can_see_cache = {}
	end
	local entities = {}
	local level = {
		map = map,
		entities = entities,
		hasEntity = function(self, e)
			for _, v in pairs(self.entities) do
				if v == e then return true end
			end
			return false
		end,
	}
	local function addEntity(e)
		e.uid = e.uid or (#entities + 100)
		entities[e.uid] = e
		if e.__is_actor and e.x and e.y then
			map:setEntity(e.x, e.y, Map.ACTOR, e)
		end
		if player.can_see_cache and e._cached_seen ~= nil then
			player.can_see_cache[e] = { ["nil/nil"] = { e._cached_seen, 100 } }
		end
		return e
	end

	local ui = setmetatable({
		supports_mobile_target_confirmation = true,
		_cam_mode = "follow",
		_map_panned = false,
		_panned_hostile = nil,
		_last_combat_target = nil,
		_pre_target_cam = nil,
		_cycle_anchor_entity = nil,
		_blind_approach_steps = 0,
		_last_pan_level = level,
		_last_pan_player = player,
		_last_observed_life = player.life,
		_mobile_zone_names = {},
		_btn_pressed = {},
		_btn_held = {},
		_label_cache = {},
		_label_cache_count = 0,
		_frames = { btn = {}, btn_sel = {}, panel = {} },
		_drawPlayerCard = function() end,
		_drawButton = function() end,
		_drawCenteredText = function() end,
		resetPlaces = function() end,
	}, { __index = Mobile })
	ui.layout = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, {
		hud_layout = opts.hud_layout or "sidebar",
		dpad_visible = true,
	})

	local host = setmetatable({
		w = 1280, h = 720,
		turn = 10,
		dialogs = {},
		player = player,
		level = level,
		zone = { wilderness = false },
		uiset = ui,
		normal_key = KeyBind.new(),
		log = function() end,
		logPlayer = function() end,
		tooltipHide = function() end,
	}, { __index = GameTargeting })
	_G.game = host
	GameTargeting.init(host)
	GameTargeting.targetSetupKey(host)
	host.key = host.normal_key
	return host, ui, player, level, map, addEntity
end

-- =========================================================================
-- 1. Fix 1 / B76 Fix 4: Targeting Info Banner Always Pinned Bottom-Center
-- =========================================================================
do
	local safe = { x = 80, y = 10, w = 1200, h = 680 }
	local L_float = Mobile.computeLayout(safe, { hud_layout = "floating", dpad_visible = true })
	local r_upper = Mobile.computeTargetingInfoRect(safe, L_float, safe.y + 40)
	local r_lower = Mobile.computeTargetingInfoRect(safe, L_float, safe.y + 600)
	check(r_upper ~= nil and r_lower ~= nil, "Fix 1/B76: floating rect non-nil")
	check(r_upper.dock == "bottom" and r_lower.dock == "bottom", "Fix 1/B76: floating always docks bottom for upper and lower focus Y")
	check(r_upper.y == safe.y + safe.h - r_upper.h and r_lower.y == safe.y + safe.h - r_lower.h, "Fix 1/B76: floating anchored at safe bottom")
	check(r_upper.x == r_lower.x and r_upper.w == r_lower.w, "Fix 1/B76: floating position/width invariant across focus Y")
	local function overlaps(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end
	check(not overlaps(r_upper, L_float.tl_rect), "Fix 1/B76: floating banner never overlaps tl_rect")
	check(not overlaps(r_upper, L_float.tr_rect), "Fix 1/B76: floating banner never overlaps tr_rect")
	check(not overlaps(r_upper, L_float.bl_rect), "Fix 1/B76: floating banner never overlaps bl_rect")
	check(not overlaps(r_upper, L_float.targeting.block_rect), "Fix 1/B76: floating banner never overlaps targeting.block_rect")

	local L_side = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = true })
	local s_upper = Mobile.computeTargetingInfoRect(safe, L_side, safe.y + 30)
	local s_lower = Mobile.computeTargetingInfoRect(safe, L_side, safe.y + 620)
	check(s_upper.dock == "bottom" and s_lower.dock == "bottom", "Fix 1/B76: sidebar always docks bottom")
	check(s_upper.y == L_side.map_rect.y + L_side.map_rect.h - s_upper.h
		and s_lower.y == L_side.map_rect.y + L_side.map_rect.h - s_lower.h,
		"Fix 1/B76: sidebar anchored at map_rect bottom")
	check(s_upper.x >= L_side.map_rect.x and s_upper.x + s_upper.w <= L_side.map_rect.x + L_side.map_rect.w,
		"Fix 1/B76: sidebar banner clamped inside map_rect")

	local cramped_side = Mobile.computeTargetingInfoRect(safe, { is_sidebar = true, map_rect = { x = 0, y = 0, w = 60, h = 200 }, gap = 6 }, 50)
	check(cramped_side == nil, "Fix 1: sidebar returns nil when map_rect width < 80")

	local cramped_float = Mobile.computeTargetingInfoRect(
		{ x = 0, y = 0, w = 240, h = 180 },
		{
			gap = 6,
			tl_rect = { x = 0, y = 0, w = 100, h = 100 },
			tr_rect = { x = 140, y = 0, w = 100, h = 100 },
			bl_rect = { x = 0, y = 90, w = 100, h = 90 },
			br_rect = { x = 140, y = 90, w = 100, h = 90 },
		},
		30
	)
	check(cramped_float == nil, "Fix 1: floating returns nil when cramped < 80")
end

-- =========================================================================
-- 2. Fix 2: Localize Terrain & Entity Names in Targeting Banner
-- =========================================================================
do
	mock_locale = "zh_hans"
	config.settings.locale = "zh_hans"

	-- Real Grid:getName() via callable map
	local map = makeProdMap({
		seens = function(x, y) return x == 5 and y == 5 or x == 6 and y == 5 or x == 8 and y == 5 end,
		remembers = function(x, y) return x == 7 and y == 5 end,
	})
	local g_grass = setmetatable({ name = "grass" }, { __index = Grid })
	local g_floor = setmetatable({ name = "floor" }, { __index = Grid })
	local g_exit = setmetatable({ name = "exit to the worldmap" }, { __index = Grid })
	local g_hidden = setmetatable({ name = "wall" }, { __index = Grid })
	map:setEntity(5, 5, Map.TERRAIN, g_grass)
	map:setEntity(7, 5, Map.TERRAIN, g_floor)
	map:setEntity(8, 5, Map.TERRAIN, g_exit)
	map:setEntity(9, 5, Map.TERRAIN, g_hidden)

	local player = { x = 4, y = 5, canSee = function() return true end }
	local ev_grass = Mobile.evaluateTarget(player, { map = map }, { target = { x = 5, y = 5 }, target_type = { range = 10 } })
	check(ev_grass.target_name == "草地", "Fix 2: real Grid:getName() localizes grass terrain name")

	local ev_floor = Mobile.evaluateTarget(player, { map = map }, { target = { x = 7, y = 5 }, target_type = { range = 10 } })
	check(ev_floor.target_name == "地板", "Fix 2: remembered floor localized via Grid:getName()")

	local ev_exit = Mobile.evaluateTarget(player, { map = map }, { target = { x = 8, y = 5 }, target_type = { range = 10 } })
	check(ev_exit.target_name == "前往世界地图的出口", "Fix 2: exit to the worldmap localized")

	-- Unseen & unremembered tile must NOT leak terrain name
	local ev_unseen = Mobile.evaluateTarget(player, { map = map }, { target = { x = 9, y = 5 }, target_type = { range = 10 } })
	check(ev_unseen.target_name == "(9, 5)" and ev_unseen.target_name:find("wall") == nil and ev_unseen.target_name:find("墙壁") == nil,
		"Fix 2: unseen and unremembered tile does not leak terrain name")

	-- Non-callable mock map with only checkEntity still translates via _t(..., "entity name")
	local mock_map = {
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function(_, x, y, layer, prop)
			if layer == Map.TERRAIN and prop == "name" then return "floor" end
		end,
	}
	local ev_mock = Mobile.evaluateTarget(player, { map = mock_map }, { target = { x = 5, y = 5 }, target_type = { range = 10 } })
	check(ev_mock.target_name == "地板", "Fix 2: non-callable mock map checkEntity fallback translates floor")

	-- Actor without getName translates .name via _t(..., "entity name")
	local actor_raw = { x = 6, y = 5, name = "skeleton mage", life = 40, max_life = 80 }
	map:setEntity(6, 5, Map.ACTOR, actor_raw)
	local ev_actor = Mobile.evaluateTarget(player, { map = map }, { target = { x = 6, y = 5, entity = actor_raw }, target_type = { range = 10 } })
	check(ev_actor.target_name == "骷髅法师", "Fix 2: actor without getName translates raw name")
end

-- =========================================================================
-- 3. Fix 3: Full 1/7 ~ 7/7 Hotkey Paging (cols=6 and cols=5) + Picker
-- =========================================================================
do
	local ui = setmetatable({ _mobile_zone_names = {}, hk_subpage = 0 }, { __index = Mobile })
	ui.layout = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "floating", dpad_visible = true })
	ui.layout.hotkeys.cols = 6
	local p = {
		hotkey_page = 1, nb_hotkey_pages = 7,
		hotkey = { [1] = { "talent", "T_A" }, [13] = { "talent", "T_B" } }, -- pages 3..7 empty
		setHotkeyPage = function(self, pg) self.hotkey_page = pg end,
		nextHotkeyPage = function(self) self.hotkey_page = util.boundWrap(self.hotkey_page + 1, 1, self.nb_hotkey_pages) end,
		prevHotkeyPage = function(self) self.hotkey_page = util.boundWrap(self.hotkey_page - 1, 1, self.nb_hotkey_pages) end,
	}
	local seq6 = { ui:getHotkeyPageLabel(p) }
	for _ = 1, 7 do
		ui:nextHotkeyPage(p)
		seq6[#seq6 + 1] = ui:getHotkeyPageLabel(p)
	end
	check(table.concat(seq6, ",") == "1/7,2/7,3/7,4/7,5/7,6/7,7/7,1/7",
		"Fix 3: cols=6 next cycles full 1/7..7/7->1/7 (got " .. table.concat(seq6, ",") .. ")")

	ui:prevHotkeyPage(p)
	check(ui:getHotkeyPageLabel(p) == "7/7", "Fix 3: cols=6 prev wraps 1/7 -> 7/7")

	-- cols=5 subpages: 1a -> 1b -> 2a -> ... -> 7a -> 7b -> 1a
	p.hotkey_page = 1
	ui.hk_subpage = 0
	ui.layout.hotkeys.cols = 5
	local seq5 = { ui:getHotkeyPageLabel(p) }
	for _ = 1, 14 do
		ui:nextHotkeyPage(p)
		seq5[#seq5 + 1] = ui:getHotkeyPageLabel(p)
	end
	check(table.concat(seq5, ",") == "1a/7,1b/7,2a/7,2b/7,3a/7,3b/7,4a/7,4b/7,5a/7,5b/7,6a/7,6b/7,7a/7,7b/7,1a/7",
		"Fix 3: cols=5 next cycles full 1a..7b->1a (got " .. table.concat(seq5, ",") .. ")")
	ui:prevHotkeyPage(p)
	check(ui:getHotkeyPageLabel(p) == "7b/7", "Fix 3: cols=5 prev wraps 1a/7 -> 7b/7")

	-- openHotkeyPagePicker lists all 1..7 pages
	last_list_popup = nil
	ui:openHotkeyPagePicker(p)
	check(last_list_popup ~= nil and #last_list_popup.items == 7, "Fix 3: openHotkeyPagePicker lists all 7 pages")
	last_list_popup.fct(last_list_popup.items[6])
	check(p.hotkey_page == 6 and ui.hk_subpage == 0, "Fix 3: selecting page 6 jumps directly to page 6")
end

-- =========================================================================
-- 4A. Fix 4: Zero-RNG Production-Fidelity Visibility (R1-M1, R1-M2, R2-N2)
-- =========================================================================
do
	local host, ui, player, level, map, addEntity = makeGameHost({ with_can_see_cache = true })
	local can_see_nocache_calls = 0
	player.attr = prodEntityAttr
	player.canSee = prodActorVis.canSee
	player.canSeeNoCache = function(self, ...)
		can_see_nocache_calls = can_see_nocache_calls + 1
		return prodActorVis.canSeeNoCache(self, ...)
	end
	player.combatSeeInvisible = function() return 10 end
	player.combatSeeStealth = function() return 10 end
	player.checkHitOld = function() return true, 50 end

	local e_vis = addEntity({ x = 33, y = 30, __is_actor = true, attr = prodEntityAttr, _cached_seen = true })
	local e_hid = addEntity({ x = 34, y = 30, __is_actor = true, attr = prodEntityAttr, _cached_seen = false })
	local e_stealth = addEntity({ x = 35, y = 30, __is_actor = true, type = "humanoid", subtype = "orc", stealth = 20, attr = prodEntityAttr })
	local e_invis = addEntity({ x = 35, y = 31, __is_actor = true, type = "undead", subtype = "skeleton", invisible = 20, attr = prodEntityAttr })
	local e_conc_near = addEntity({ x = 33, y = 30, __is_actor = true, concealment = 4, attr = prodEntityAttr }) -- dist 3 <= 4
	local e_conc_far = addEntity({ x = 36, y = 30, __is_actor = true, concealment = 4, attr = prodEntityAttr }) -- dist 6 > 4
	local e_normal_uncached = addEntity({ x = 36, y = 31, __is_actor = true, attr = prodEntityAttr })

	rng_percent_calls = 0
	-- With populated/empty can_see_cache
	check(Mobile.isActorVisibleSafe(player, map, e_vis) == true, "Fix 4 RNG: cached visible actor returns true")
	check(Mobile.isActorVisibleSafe(player, map, e_hid) == false, "Fix 4 RNG: cached hidden actor returns false")
	check(Mobile.isActorVisibleSafe(player, map, e_stealth) == false, "Fix 4 RNG: uncached stealthed actor returns false without RNG")
	check(Mobile.isActorVisibleSafe(player, map, e_invis) == false, "Fix 4 RNG: uncached invisible actor returns false without RNG")
	check(Mobile.isActorVisibleSafe(player, map, e_conc_near) == true, "Fix 4 RNG: close concealment (dist<=conc) is deterministically visible")
	check(Mobile.isActorVisibleSafe(player, map, e_conc_far) == false, "Fix 4 RNG: far concealment (dist>conc) is deterministically hidden")
	check(Mobile.isActorVisibleSafe(player, map, e_normal_uncached) == true, "Fix 4 RNG: uncached plain actor on seen tile returns true")

	-- R1-M1: Real Actor right after load with can_see_cache == nil MUST NOT call canSeeNoCache/rng.percent!
	player.can_see_cache = nil
	check(Mobile.isActorVisibleSafe(player, map, e_stealth) == false, "R1-M1: can_see_cache=nil stealthed enemy fails closed without RNG")
	check(Mobile.isActorVisibleSafe(player, map, e_invis) == false, "R1-M1: can_see_cache=nil invisible enemy fails closed without RNG")
	check(Mobile.isActorVisibleSafe(player, map, e_conc_near) == true, "R1-M1: can_see_cache=nil close concealment still visible")
	check(Mobile.isActorVisibleSafe(player, map, e_normal_uncached) == true, "R1-M1: can_see_cache=nil plain actor visible")

	-- R1-M2: ESP checked BEFORE blind and BEFORE stealth/invis!
	player.blind = 1
	check(Mobile.isActorVisibleSafe(player, map, e_normal_uncached) == false, "R1-M2: blind player without ESP cannot see plain actor")
	player.esp = { ["undead/skeleton"] = 1 }
	check(Mobile.isActorVisibleSafe(player, map, e_invis) == true, "R1-M2: type/subtype ESP sees invisible actor even while blind")
	check(Mobile.isActorVisibleSafe(player, map, e_stealth) == false, "R1-M2: non-matching ESP does not see humanoid stealth actor")
	player.esp = nil
	player.esp_all = 1
	check(Mobile.isActorVisibleSafe(player, map, e_stealth) == true, "R1-M2: esp_all sees stealthed actor even while blind")

	-- R1-M2 + Fuse 3: esp_all detects offscreen close stealthed enemy and trips Fuse 3 recenter!
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24 -- viewport [24..39]
	local e_esp_ambush = addEntity({ x = 18, y = 30, __is_actor = true, stealth = 50, attr = prodEntityAttr, uid = 299 })
	local fuse_res = Mobile.decideMoveCameraPolicy({
		cam_mode = "free_pan", moved = true, force = false, running = false,
		ox = 19, oy = 30, nx = 20, ny = 30,
		map = map, player = player, level = level,
		safe_rect = Mobile.computeTargetSafeTileRect(map, ui.layout),
		blind_steps = 0,
	})
	check(fuse_res.action == "recenter" and fuse_res.reason == "fuse3_offscreen_threat",
		"R1-M2 Fuse 3: esp_all stealthed offscreen enemy triggers Fuse 3 safety recenter")
	e_esp_ambush.dead = true

	check(can_see_nocache_calls == 0, "R1-M1: zero canSeeNoCache calls across all real-actor visibility probes")
	check(rng_percent_calls == 0, "R1-M1: zero rng.percent calls across all real-actor visibility probes")

	-- R2/R1-b74r2 Major 1: cycleTarget() empty-list path NEVER calls target:scan (0 RNG on stealth, never locks ally!)
	do
		local h2, u2, p2, lvl2, m2, add2 = makeGameHost({ px = 20, py = 20 })
		p2.attr = prodEntityAttr
		p2.canSee = prodActorVis.canSee
		p2.canSeeNoCache = function(self, ...)
			can_see_nocache_calls = can_see_nocache_calls + 1
			return prodActorVis.canSeeNoCache(self, ...)
		end
		p2.combatSeeInvisible = function() return 10 end
		p2.combatSeeStealth = function() return 10 end
		p2.checkHitOld = function() return true, 50 end
		local e_st = add2({ x = 23, y = 20, __is_actor = true, stealth = 30, attr = prodEntityAttr, uid = 601 })
		local e_ally2 = add2({ x = 22, y = 20, __is_actor = true, friendly = true, attr = prodEntityAttr, uid = 602 })

		-- Case 1: can_see_cache == nil with only uncached stealthed enemy + friendly ally on offensive bolt
		p2.can_see_cache = nil
		h2:targetMode("exclusive", nil, nil, { type = "bolt", range = 10 })
		h2.target.target.x, h2.target.target.y, h2.target.target.entity = 25, 20, nil
		u2._cycle_anchor_entity = nil
		local rng_before = rng_percent_calls
		local nocache_before = can_see_nocache_calls
		check(u2:cycleTarget(1) == false, "B74r2 M1: cycleTarget returns false with only uncached stealthed enemy and ally (cache=nil)")
		check(rng_percent_calls == rng_before and can_see_nocache_calls == nocache_before,
			"B74r2 M1: empty cycleTarget makes 0 rng.percent / canSeeNoCache calls (cache=nil)")
		check(h2.target.target.x == 25 and h2.target.target.y == 20 and h2.target.target.entity == nil and u2._cycle_anchor_entity == nil,
			"B74r2 M1: empty cycleTarget leaves target and anchor unchanged and does not lock ally (cache=nil)")

		-- Case 2: can_see_cache == {} (empty cache table)
		p2.can_see_cache = {}
		check(u2:cycleTarget(1) == false, "B74r2 M1: cycleTarget returns false with only uncached stealthed enemy and ally (cache={})")
		check(rng_percent_calls == rng_before and can_see_nocache_calls == nocache_before,
			"B74r2 M1: empty cycleTarget makes 0 rng.percent / canSeeNoCache calls (cache={})")
		check(h2.target.target.x == 25 and h2.target.target.y == 20 and h2.target.target.entity == nil and u2._cycle_anchor_entity == nil,
			"B74r2 M1: empty cycleTarget leaves target and anchor unchanged (cache={})")

		-- Case 3: Only friendly ally present (stealthed enemy dead) on offensive bolt
		e_st.dead = true
		local sentinel = { x = 25, y = 20 }
		u2._cycle_anchor_entity = sentinel
		check(u2:cycleTarget(1) == false, "B74r2 M1: offensive bolt with only friendly ally returns false")
		check(h2.target.target.entity ~= e_ally2 and h2.target.target.entity == nil
			and h2.target.target.x == 25 and h2.target.target.y == 20 and u2._cycle_anchor_entity == sentinel,
			"B74r2 M1: offensive bolt does not lock friendly ally and preserves coords/anchor")
		h2.targetmode_key:triggerVirtual("EXIT")
	end
end

-- =========================================================================
-- 4B. Fix 4: Safe Viewport Rect & Dual-Framing Pure Math
-- =========================================================================
do
	-- Sidebar mode: never double-subtract rails (1-tile inset only)
	local map_s = makeProdMap({ w = 80, h = 80, mwidth = 16, mheight = 12, mx = 22, my = 24 })
	local L_s = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "sidebar", dpad_visible = true })
	local sr_s = Mobile.computeTargetSafeTileRect(map_s, L_s)
	check(sr_s.left_pad == 1 and sr_s.right_pad == 1 and sr_s.top_pad == 1 and sr_s.bottom_pad == 1,
		"Fix 4B: sidebar safe rect uses 1-tile inset (no rail double-subtraction)")
	check(sr_s.vis_w == 14 and sr_s.vis_h == 10, "Fix 4B: sidebar vis_w=14 vis_h=10")

	-- Floating mode: respects HUD obstacles and enforces minimum floors even on zoomed small screens
	local map_f = makeProdMap({ w = 80, h = 80, mwidth = 10, mheight = 6, tile_w = 128, tile_h = 128, mx = 20, my = 20 })
	local L_f = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "floating", dpad_visible = true })
	local sr_f = Mobile.computeTargetSafeTileRect(map_f, L_f)
	check(sr_f.vis_w >= 5 and sr_f.vis_h >= 3, "Fix 4B: floating safe rect enforces minimum floors on zoomed screen")

	-- Framing Rule 1: Both player and target inside safe_rect -> 0 movement
	local p = { x = 28, y = 29 }
	local mx1, my1 = Mobile.computeTargetCameraScroll(map_s, p, 33, 30, sr_s)
	check(mx1 == map_s.mx and my1 == map_s.my, "Fix 4B Rule 1: both in safe_rect -> 0 camera movement")

	-- Framing Rule 2a: Dual-fit nearby -> minimal clamp pan
	map_s.mx, map_s.my = 24, 24 -- player (28,29) inside, target (38,29) at right edge (mx+14 = 38)
	local mx2, my2 = Mobile.computeTargetCameraScroll(map_s, p, 38, 29, sr_s)
	check(mx2 == 25 and my2 == 24, "Fix 4B Rule 2a: nearby dual-fit performs minimal 1-tile clamp pan (got " .. tostring(mx2) .. "," .. tostring(my2) .. ")")

	-- Framing Rule 2b: Dual-fit far jump (Escort Portal 25 tiles away) -> centered midpoint
	map_s.mx, map_s.my = 55, 55
	local mx3, my3 = Mobile.computeTargetCameraScroll(map_s, p, 34, 29, sr_s)
	local mid_screen_x = ((p.x + 34) * 0.5) - mx3
	check(math.abs(mid_screen_x - sr_s.vis_cx) <= 1, "Fix 4B Rule 2b: far jump centers midpoint of player & target (mx=" .. tostring(mx3) .. ")")

	-- Framing Rule 3: Target too far to dual-fit -> target centered with bounded player bias, >=2 tiles inside safe_rect
	map_s.mx, map_s.my = 22, 24
	local mx4, my4 = Mobile.computeTargetCameraScroll(map_s, p, 52, 29, sr_s)
	local t_screen_x = 52 - mx4
	check(t_screen_x >= sr_s.left_pad + 2 and t_screen_x <= sr_s.left_pad + sr_s.vis_w - 1 - 2,
		"Fix 4B Rule 3: far target kept >=2 tiles inside safe_rect (screen_x=" .. tostring(t_screen_x) .. ")")
	check(t_screen_x > sr_s.vis_cx, "Fix 4B Rule 3: camera biases slightly toward player on left (screen_x=" .. tostring(t_screen_x) .. " > vis_cx=" .. tostring(sr_s.vis_cx) .. ")")
end

-- =========================================================================
-- 4C. Fix 4: 5-Tier Smart Target Priority, Skill Contracts, Cancel Restore, & Floor Tap
-- =========================================================================
do
	-- Priority 1: Red-arrow _panned_hostile in panned viewport beats closer enemy near player
	local host, ui, player, level, map, addEntity = makeGameHost({ px = 20, py = 20, map = { w = 80, h = 80, mwidth = 16, mheight = 12, mx = 12, my = 14 } })
	local e_near = addEntity({ x = 23, y = 20, __is_actor = true, name = "near orc", uid = 101 })
	local e_far = addEntity({ x = 38, y = 20, __is_actor = true, name = "far archer", uid = 102 })
	local e_far2 = addEntity({ x = 36, y = 20, __is_actor = true, name = "far2", uid = 103 })

	-- Tap red offscreen arrow -> pans to e_far (38, 20)
	check(ui:panCameraToHostile({ entity = e_far }) == true, "Fix 4C: panCameraToHostile succeeds")
	check(ui._cam_mode == "free_pan" and ui._map_panned == true and ui._panned_hostile == e_far,
		"Fix 4C: panCameraToHostile sets free_pan & _panned_hostile")
	local panned_mx, panned_my = map.mx, map.my

	-- Enter targeting with ranged bolt (range=20) -> MUST lock e_far (Priority 1), NOT e_near!
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == e_far, "Fix 4C P1: red-arrow _panned_hostile wins over closer enemy near player")
	check(Mobile.isTileInViewport(e_far.x, e_far.y, map), "Fix 4C P1: camera keeps panned hostile in viewport")

	-- Cancel (EXIT) restores exact pre-targeting FREE_PAN camera!
	host.targetmode_key:triggerVirtual("EXIT")
	check(ui._cam_mode == "free_pan" and ui._map_panned == true, "Fix 4C Cancel: returns to free_pan")
	check(map.mx == panned_mx and map.my == panned_my, "Fix 4C Cancel: restores exact pre-targeting (mx, my)")

	-- Priority 2: Accept sets _last_combat_target; non-targeting floor tap does NOT wipe it; Boss continuity holds!
	ui:recenterMap()
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == e_near, "Fix 4C P5: when centered with no prior target, picks nearest visible hostile")
	ui:cycleTarget(1) -- cycle to next target -> e_far2 (dist 16)
	local boss = host.target.target.entity
	check(boss == e_far2, "Fix 4C cycleTarget: advances deterministically by distance")
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(ui._last_combat_target == boss, "Fix 4C Accept: records _last_combat_target")

	-- Simulate non-targeting floor tap (sets game.target.target.entity = nil)
	host:targetMouse("left", 10, 10, nil, nil, "button")
	check(host.target.target.entity == nil, "Fix 4C: non-targeting floor tap cleared game.target.target.entity")
	check(ui._last_combat_target == boss, "Fix 4C: non-targeting floor tap preserves ui._last_combat_target")

	-- Re-enter targeting (not panned) -> Priority 2 keeps locking Boss!
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == boss, "Fix 4C P2: Boss continuity holds despite non-targeting floor tap")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Priority 3: Deliberate FREE_PAN (manual drag away from _last_combat_target to view e_far) overrides Boss!
	ui._last_combat_target = e_near
	map:centerViewAround(e_far.x, e_far.y)
	ui._panned_hostile = nil
	ui:_setCamMode("free_pan")
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == e_far, "Fix 4C P3: deliberate FREE_PAN picks in-viewport enemy closest to viewport center")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Priority 4: Escort Portal Scenario B (FREE_PAN 25 tiles away to empty viewport -> falls back to _last_combat_target!)
	ui._last_combat_target = e_near
	map:centerViewAround(65, 65) -- empty region
	ui._panned_hostile = nil
	ui:_setCamMode("free_pan")
	local escort_mx, escort_my = map.mx, map.my
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == e_near, "Fix 4C P4: Escort Portal empty viewport falls back to _last_combat_target")
	check(Mobile.isTileInViewport(e_near.x, e_near.y, map) and Mobile.isTileInViewport(player.x, player.y, map),
		"Fix 4C P4: dual-fit jump frames both player and _last_combat_target")
	host.targetmode_key:triggerVirtual("EXIT")
	check(map.mx == escort_mx and map.my == escort_my and ui._cam_mode == "free_pan",
		"Fix 4C P4 Cancel: returns straight back to Escort Portal view")

	-- Tier A (in-range & unobstructed) beats Tier B (out-of-range or wall-blocked)
	ui:recenterMap()
	ui._last_combat_target = nil
	host.target.target.entity = nil
	local e_blocked_close = addEntity({ x = 22, y = 20, __is_actor = true, uid = 99 })
	-- Make (21,20) block bolt path, while e_open_mid at (20,24) has clear path within range 6
	local e_open_mid = addEntity({ x = 20, y = 24, __is_actor = true, uid = 104 })
	host:targetMode("exclusive", nil, nil, {
		type = "bolt",
		range = 6,
		block_path = function(_, lx, ly, for_hl)
			return lx == 21 and ly == 20
		end,
	})
	check(host.target.target.entity == e_open_mid, "Fix 4C Tier A vs B: unobstructed in-range target beats closer wall-blocked target")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Skill Contract P2: nolock teleport/blink skips hostile scan and preserves panned camera + centers reticle in panned view
	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	local blink_mx, blink_my = map.mx, map.my
	host:targetMode("exclusive", nil, nil, { type = "hit", range = 30, nolock = true, talent = { is_teleport = true } })
	check(host.target.target.entity == nil, "Fix 4C P2 nolock: does not lock hostile entity")
	check(map.mx == blink_mx and map.my == blink_my, "Fix 4C P2 nolock: keeps panned camera untouched")
	check(Mobile.isTileInViewport(host.target.target.x, host.target.target.y, map),
		"Fix 4C P2 nolock: places reticle inside panned viewport")
	-- freemove inside panned viewport does NOT snap camera back to player
	host.target:freemove(6)
	check(map.mx == blink_mx and map.my == blink_my, "Fix 4C P2 freemove: stays inside panned viewport without snapping to player")
	-- Single tap ("mouse") does NOT slip camera
	local tx_px, ty_px = map:getTileToScreen(52, 50, true)
	host:targetMouse("left", tx_px, ty_px, nil, nil, "button")
	check(map.mx == blink_mx and map.my == blink_my, "Fix 4C mouse tap: zero camera slip on single tap")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Skill Contract P0: no_start_scan never scans or snaps panned camera
	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	host.target.target.entity = nil
	host.target.target.x, host.target.target.y = nil, nil
	host:targetMode("exclusive", nil, nil, { type = "hit", range = 10, no_start_scan = true })
	check(host.target.target.entity == nil and map.mx == blink_mx and map.my == blink_my,
		"Fix 4C P0 no_start_scan: skips scan and preserves panned camera")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Skill Contract P1: default_target = player frames player (melee / Phase Door stage 1)
	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	host:targetMode("exclusive", nil, nil, { type = "hit", range = 1, default_target = player })
	check(host.target.target.entity == player and Mobile.isTileInViewport(player.x, player.y, map),
		"Fix 4C P1 default_target=player: targets player and frames player")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Skill Contract P3: first_target == "friend" targets visible friendly or falls back to player
	ui:recenterMap()
	host:targetMode("exclusive", nil, nil, { type = "hit", range = 10, first_target = "friend" })
	check(host.target.target.entity == player, "Fix 4C P3 friend: falls back to player when no other friendly")
	host.targetmode_key:triggerVirtual("EXIT")
	local e_ally = addEntity({ x = 22, y = 21, __is_actor = true, friendly = true, uid = 105 })
	host:targetMode("exclusive", nil, nil, { type = "hit", range = 10, first_target = "friend" })
	check(host.target.target.entity == e_ally, "Fix 4C P3 friend: locks visible friendly ally")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Skill Contract P2 (wall) & P4 (range=0 ball self-aura)
	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	local wall_mx, wall_my = map.mx, map.my
	host:targetMode("exclusive", nil, nil, { type = "wall", range = 10, halflength = 2 })
	check(host.target.target.entity == nil and map.mx == wall_mx and map.my == wall_my,
		"Fix 4C P2 wall: skips hostile scan and preserves panned camera")
	host.targetmode_key:triggerVirtual("EXIT")

	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	host:targetMode("exclusive", nil, nil, { type = "ball", range = 0, radius = 3 })
	check(host.target.target.entity == player and Mobile.isTileInViewport(player.x, player.y, map),
		"Fix 4C P4 self-aura: range=0 ball locks player and frames player")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Accept on offscreen enemy while panned keeps camera on engaged enemy in free_pan
	ui:panCameraToHostile({ entity = e_far })
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == e_far, "Fix 4C Accept panned: locks panned offscreen enemy")
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(ui._last_combat_target == e_far and ui._cam_mode == "free_pan" and Mobile.isTileInViewport(e_far.x, e_far.y, map),
		"Fix 4C Accept panned: keeps camera framed on offscreen enemy in free_pan and records _last_combat_target")

	-- Manual drag clears stale _panned_hostile
	ui:panCameraToHostile({ entity = e_far })
	check(ui._panned_hostile == e_far, "Fix 4C drag: _panned_hostile set before manual drag")
	ui:onPlaymapTouchDrag(400, 300, 0, 0, "start")
	ui:onPlaymapTouchDrag(200, 300, -192, 0, "move")
	ui:onPlaymapTouchDrag(200, 300, 0, 0, "end")
	check(ui._panned_hostile == nil and ui._cam_mode == "free_pan",
		"Fix 4C drag: manual pan drag clears _panned_hostile while staying in free_pan")

	-- R1-M4 Path B: cycleTarget + EXIT cancel MUST NOT overwrite _last_combat_target!
	ui:recenterMap()
	ui._last_combat_target = e_near
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(host.target.target.entity == e_near, "R1-M4 Path B: starts on _last_combat_target (Enemy A)")
	ui:cycleTarget(1)
	check(host.target.target.entity == e_open_mid, "R1-M4 Path B: cycleTarget browses to next enemy by distance (Enemy B)")
	check(ui._last_combat_target == e_near, "R1-M4 Path B: browsing via cycleTarget does not overwrite _last_combat_target")
	host.targetmode_key:triggerVirtual("EXIT")
	check(ui._last_combat_target == e_near, "R1-M4 Path B: EXIT cancel preserves original _last_combat_target (Enemy A)")

	-- R1-M4 Path A: Self-target yesnoPopup clicking "No" (notok=true) fires "cancel" and restores panned camera!
	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	ui._last_combat_target = e_near
	local pre_self_mx, pre_self_my = map.mx, map.my
	local co_res = nil
	local end_reasons_log = {}
	local orig_end = ui.onTargetModeEnd
	ui.onTargetModeEnd = function(self_u, reason)
		end_reasons_log[#end_reasons_log + 1] = reason
		return orig_end(self_u, reason)
	end
	next_yesno_notok = true
	yesno_calls = 0
	local co_self_no = coroutine.create(function()
		co_res = { host:targetGetForPlayer({ type = "bolt", range = 10, default_target = player }) }
	end)
	assert(coroutine.resume(co_self_no))
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(yesno_calls == 1, "R1-M4 Path A: self-target triggers yesnoPopup")
	check(end_reasons_log[#end_reasons_log] == "cancel", "R1-M4 Path A: clicking No on self-target fires onTargetModeEnd('cancel')")
	check(map.mx == pre_self_mx and map.my == pre_self_my and ui._cam_mode == "free_pan",
		"R1-M4 Path A: clicking No restores pre-targeting FREE_PAN camera")
	check(ui._last_combat_target == e_near, "R1-M4 Path A: clicking No preserves _last_combat_target")
	check(co_res and co_res[1] == nil and co_res[2] == nil and co_res[3] == nil,
		"R1-M4 Path A: coroutine resumed with nil target on No")
	-- Clicking Yes (notok=false) fires onTargetModeEnd('accept') BEFORE coroutine resumes!
	next_yesno_notok = false
	local ended_before_resume = false
	local co_self_yes = coroutine.create(function()
		local rx, ry = host:targetGetForPlayer({ type = "bolt", range = 10, default_target = player })
		ended_before_resume = (end_reasons_log[#end_reasons_log] == "accept") and (rx == player.x and ry == player.y)
	end)
	assert(coroutine.resume(co_self_yes))
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(ended_before_resume, "R1-M4 Path A: clicking Yes runs onTargetModeEnd('accept') before resuming coroutine")
	ui.onTargetModeEnd = orig_end

	-- R2-M1: Offensive teleport-strike (is_teleport + requires_target) auto-locks nearest enemy; pure teleport stays free-aim
	ui:recenterMap()
	ui._last_combat_target = nil
	host.target.target.entity = nil
	host:targetMode("exclusive", nil, nil, {
		type = "hit", range = 10,
		talent = { name = "Shadowstep", is_teleport = true, requires_target = true },
	})
	check(host.target.target.entity == e_blocked_close, "R2-M1: Shadowstep (is_teleport + requires_target) auto-locks nearest enemy")
	host.targetmode_key:triggerVirtual("EXIT")
	map:centerViewAround(50, 50)
	ui:_setCamMode("free_pan")
	local pure_tp_mx, pure_tp_my = map.mx, map.my
	host:targetMode("exclusive", nil, nil, {
		type = "hit", range = 20,
		talent = { name = "Phase Door", is_teleport = true },
	})
	check(host.target.target.entity == nil and map.mx == pure_tp_mx and map.my == pure_tp_my,
		"R2-M1: pure destination teleport (is_teleport without requires_target) stays free-aim in panned view")
	host.targetmode_key:triggerVirtual("EXIT")

	-- R1-M3: Unified scan_on layer contract (Map.PROJECTILE initial lock + cycleTarget never switches to Actor!)
	ui:recenterMap()
	local proj1 = { uid = 501, name = "arrow1" }
	local proj2 = { uid = 502, name = "arrow2" }
	map:setEntity(24, 20, Map.PROJECTILE, proj1)
	map:setEntity(26, 20, Map.PROJECTILE, proj2)
	host:targetMode("exclusive", nil, nil, {
		type = "bolt", range = 10, scan_on = Map.PROJECTILE, no_first_target_filter = true,
	})
	check(host.target.target.entity == proj1 and host.target.target.x == 24 and host.target.target.y == 20,
		"R1-M3: initial lock selects nearest Map.PROJECTILE")
	check(ui:cycleTarget(1) == true and host.target.target.entity == proj2 and host.target.target.x == 26,
		"R1-M3: cycleTarget(1) advances strictly to second Map.PROJECTILE")
	check(ui:cycleTarget(-1) == true and host.target.target.entity == proj1 and host.target.target.x == 24,
		"R1-M3: cycleTarget(-1) wraps back to first Map.PROJECTILE without touching Actors")
	map:setEntity(24, 20, Map.PROJECTILE, nil)
	map:setEntity(26, 20, Map.PROJECTILE, nil)
	host.target.target.entity = nil
	check(ui:cycleTarget(1) == false and host.target.target.entity == nil,
		"R1-M3: with zero projectiles cycleTarget returns false and never falls back to Actor")
	host.targetmode_key:triggerVirtual("EXIT")

	-- R1-N5: targetGetForPlayer with string typ does not crash indexing nil
	local str_typ_ok = false
	local co_str = coroutine.create(function()
		local rx, ry = host:targetGetForPlayer("Select target")
		str_typ_ok = (rx ~= nil and ry ~= nil)
	end)
	local ok_r1, err_r1 = coroutine.resume(co_str)
	check(ok_r1, "R1-N5: targetGetForPlayer(string) enters targeting without nil-index crash (" .. tostring(err_r1) .. ")")
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(str_typ_ok, "R1-N5: targetGetForPlayer(string) resumes cleanly on ACCEPT")

	-- R2-N1: freemove and dir_from clear _cycle_anchor_entity
	ui:recenterMap()
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20 })
	check(ui._cycle_anchor_entity ~= nil, "R2-N1: initial target sets _cycle_anchor_entity")
	host.target:freemove(6)
	check(ui._cycle_anchor_entity == nil, "R2-N1: freemove clears _cycle_anchor_entity")
	ui:cycleTarget(1)
	check(ui._cycle_anchor_entity ~= nil, "R2-N1: cycleTarget sets _cycle_anchor_entity again")
	host.target:setDirFrom(6, player)
	check(ui._cycle_anchor_entity == nil, "R2-N1: dir_from clears _cycle_anchor_entity")
	host.targetmode_key:triggerVirtual("EXIT")

	-- Skill Contract stop_before_target + cycleTarget index stability
	ui:recenterMap()
	ui._last_combat_target = nil
	host.target.target.entity = nil
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 20, stop_before_target = true, source_actor = player })
	local first_anchor = ui._cycle_anchor_entity
	check(first_anchor ~= nil, "Fix 4C stop_before_target: records _cycle_anchor_entity")
	check(host.target.target.x ~= first_anchor.x or host.target.target.y ~= first_anchor.y,
		"Fix 4C stop_before_target: steps reticle 1 tile back toward player")
	ui:cycleTarget(1)
	check(ui._cycle_anchor_entity ~= first_anchor, "Fix 4C stop_before_target: cycleTarget advances cleanly using _cycle_anchor_entity")
	host.targetmode_key:triggerVirtual("EXIT")
end

-- =========================================================================
-- 4D. Fix 4: FREE_PAN Movement Approach-Hold + 5 Hard Safety Fuses + Triggers
-- =========================================================================
do
	local host, ui, player, level, map, addEntity = makeGameHost({
		px = 20, py = 30,
		map = { w = 80, h = 80, mwidth = 16, mheight = 12, mx = 24, my = 24 },
	})
	-- Safe rect is x in [25..38], y in [25..34]. Player at (20, 30) is 5 tiles left of safe rect (within tactical span 18).
	ui:_setCamMode("free_pan")

	-- Context pill "Recenter" stays visible even under combat alert!
	local pills = Mobile.getContextPills(player, level, { map_panned = ui._map_panned, alert_active = true, uiset = ui })
	local has_recenter = false
	for _, p in ipairs(pills) do if p.id == "recenter" then has_recenter = true end end
	check(has_recenter, "Fix 4D: Recenter pill stays visible during combat alert while panned")

	-- Step 1, 2, 3 approaching right toward panned viewport -> HOLD camera (zero moveViewSurround snap!)
	local init_mx, init_my = map.mx, map.my
	local ms_before = #map._move_surround_calls
	for step = 1, 3 do
		host.turn = host.turn + 1
		player:move(player.x + 1, player.y, false)
		check(map.mx == init_mx and map.my == init_my and ui._cam_mode == "free_pan" and ui._blind_approach_steps == step,
			"Fix 4D: approach step " .. step .. " holds panned camera")
	end
	check(#map._move_surround_calls == ms_before, "Fix 4D: Player:move skipped moveViewSurround during approach-hold")

	-- Step 4 while still offscreen (player at 23 -> 24, safe rect starts at 25) -> Fuse 2 (Blind-Step Cap) trips recenter!
	host.turn = host.turn + 1
	player:move(player.x + 1, player.y, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false and ui._blind_approach_steps == 0,
		"Fix 4D Fuse 2: 4th consecutive blind step trips safety recenter")
	check(Mobile.isTileInViewport(player.x, player.y, map), "Fix 4D Fuse 2: camera recentered on player")

	-- Fuse 1a: Moving away/sideways while offscreen -> immediate recenter
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	host.turn = host.turn + 1
	player:move(19, 30, false) -- away
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D Fuse 1a: moving away trips immediate recenter")

	-- Fuse 1b: Escort portal far pan (beyond tactical span) -> even approaching step trips recenter
	player.x, player.y = 10, 30
	map.mx, map.my = 50, 24 -- 40 tiles away > tactical_span (18)
	ui:_setCamMode("free_pan")
	host.turn = host.turn + 1
	player:move(11, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D Fuse 1b: beyond tactical span trips immediate recenter")

	-- Blocked bump while offscreen -> immediate recenter
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	player._block_next_move = true
	player:move(21, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D: blocked bump while offscreen trips immediate recenter")

	-- Fuse 3: Offscreen close-range visible threat (cheb <= 4 outside viewport) -> immediate recenter
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	local e_ambush = addEntity({ x = 18, y = 30, __is_actor = true, uid = 201 }) -- dist 3 from (21,30), outside viewport [24..39]
	host.turn = host.turn + 1
	player:move(21, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D Fuse 3: offscreen close-range threat trips immediate recenter")
	e_ambush.dead = true

	-- Fuse 4: Known hostile trap or hazardous floor -> immediate recenter
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	map:setEntity(21, 30, Map.TERRAIN, { is_hazard = true, type = "floor", subtype = "lava" })
	host.turn = host.turn + 1
	player:move(21, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D Fuse 4: hazardous floor trips immediate recenter")
	map:setEntity(21, 30, Map.TERRAIN, nil)

	-- Fuse 4b: Known hostile trap ahead on next tile -> immediate recenter
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	map:setEntity(22, 30, Map.TRAP, { knownBy = function() return true end })
	host.turn = host.turn + 1
	player:move(21, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D Fuse 4b: adjacent known trap ahead trips immediate recenter")
	map:setEntity(22, 30, Map.TRAP, nil)

	-- R1-N2: Hazardous floor (lava) ahead on next tile -> Fuse 4 immediate recenter!
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	map:setEntity(22, 30, Map.TERRAIN, { is_hazard = true, type = "floor", subtype = "lava" })
	host.turn = host.turn + 1
	player:move(21, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false, "R1-N2 Fuse 4c: hazardous floor ahead on next tile trips immediate recenter")
	map:setEntity(22, 30, Map.TERRAIN, nil)

	-- R1-N1: Same-turn move followed by same-turn bump-attack collision (moved=true, nx==ox) trips offscreen recenter!
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	host.turn = host.turn + 1
	player:move(21, 30, false)
	check(ui._cam_mode == "free_pan" and ui._blind_approach_steps == 1, "R1-N1: first step holds free_pan")
	-- Same turn, bump-attack returns moved=true with zero displacement -> MUST trigger offscreen recenter!
	player._bump_attack_next_move = true
	player:move(22, 30, false)
	check(ui._cam_mode == "follow" and ui._map_panned == false,
		"R1-N1: same-turn bump collision (moved=true, nx==ox) triggers offscreen safety recenter")

	-- R1-N1: Recursive tryPlayerSlide fires onMobilePlayerMoved exactly once (blind_steps == 1, zero moveViewSurround)
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	local ms_before_slide = #map._move_surround_calls
	player._block_next_move = true
	player.doPlayerSlide = true
	player.tryPlayerSlide = function() return 21, 30 end
	host.turn = host.turn + 1
	player:move(21, 31, false)
	player.tryPlayerSlide = nil
	check(player.x == 21 and player.y == 30, "R1-N1 slide: player slid to (21,30)")
	check(ui._cam_mode == "free_pan" and ui._blind_approach_steps == 1,
		"R1-N1 slide: recursive slide increments _blind_approach_steps exactly once")
	check(#map._move_surround_calls == ms_before_slide,
		"R1-N1 slide: inner recursive Player:move does not call moveViewSurround")

	-- R1-N3: Player death cleanly resets camera and combat refs
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	ui._panned_hostile = { x = 35, y = 30, __is_actor = true }
	ui._last_combat_target = { x = 35, y = 30, __is_actor = true }
	ui._pre_target_cam = { was_panned = true }
	ui._cycle_anchor_entity = { x = 35, y = 30 }
	ui._blind_approach_steps = 2
	player.dead = true
	ui:drawMobileOverlay()
	check(ui._cam_mode == "follow" and ui._map_panned == false
		and ui._panned_hostile == nil and ui._last_combat_target == nil
		and ui._pre_target_cam == nil and ui._cycle_anchor_entity == nil
		and ui._blind_approach_steps == 0,
		"R1-N3: player death clears all camera and combat target tracking refs")
	player.dead = false

	-- R1-N4: Opting out (supports_mobile_target_confirmation == false) leaves Mobile state untouched
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	ui.supports_mobile_target_confirmation = false
	local ms_before_optout = #map._move_surround_calls
	player:move(21, 30, false)
	check(#map._move_surround_calls == ms_before_optout + 1,
		"R1-N4: opt-out Player:move falls back to vanilla moveViewSurround")
	check(ui._blind_approach_steps == 0, "R1-N4: opt-out Player:move does not mutate _blind_approach_steps")
	ui._last_combat_target = nil
	local e_opt = addEntity({ x = 23, y = 30, __is_actor = true, uid = 288 })
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 10 })
	check(ui._pre_target_cam == nil, "R1-N4: opt-out targetMode skips onTargetModePreBegin")
	host.targetmode_key:triggerVirtual("ACCEPT")
	check(ui._last_combat_target == nil, "R1-N4: opt-out targetMode skips onTargetModeEnd mutation")
	e_opt.dead = true
	-- B74r2 N1: targetGetForPlayer(string) works without nil-index crash in opt-out mode
	ui.supports_mobile_target_confirmation = false
	local co_opt_str = coroutine.create(function()
		host:targetGetForPlayer("select")
	end)
	local ok_opt_str, err_opt_str = coroutine.resume(co_opt_str)
	check(ok_opt_str, "B74r2 N1: opt-out targetGetForPlayer(string) does not crash (" .. tostring(err_opt_str) .. ")")
	host.targetmode_key:triggerVirtual("EXIT")
	ui.supports_mobile_target_confirmation = true

	-- Fuse 5: Taking damage offscreen in drawMobileOverlay -> immediate recenter
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	player.life = 100
	ui._last_observed_life = 100
	ui:_setCamMode("free_pan")
	player.life = 82
	ui:drawMobileOverlay()
	check(ui._cam_mode == "follow" and ui._map_panned == false, "Fix 4D Fuse 5: HP drop while offscreen trips immediate recenter")

	-- Walking into safe viewport resets blind_steps and gently follows without snapping; walking to center clears _map_panned
	player.x, player.y = 24, 30
	map.mx, map.my = 24, 24 -- safe rect x in [25..38]; center is x=32
	ui:_setCamMode("free_pan")
	ui._blind_approach_steps = 2
	host.turn = host.turn + 1
	player:move(25, 30, false) -- enters safe rect!
	check(ui._blind_approach_steps == 0 and ui._cam_mode == "free_pan",
		"Fix 4D: entering safe viewport resets blind_steps and keeps gentle pan mode")
	for x = 26, 32 do
		host.turn = host.turn + 1
		player:move(x, 30, false)
	end
	check(ui._cam_mode == "follow" and ui._map_panned == false,
		"Fix 4D: walking to viewport center naturally returns to follow mode")

	-- Explicit recenter triggers: running / force / level change / player switch
	player.x, player.y = 20, 30
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	player.running = { path = {} }
	host.turn = host.turn + 1
	player:move(21, 30, false)
	check(ui._cam_mode == "follow", "Fix 4D: player.running returns to follow")
	player.running = nil

	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	host.turn = host.turn + 1
	player:move(22, 30, true) -- force teleport/knockback
	check(ui._cam_mode == "follow", "Fix 4D: force move returns to follow")

	-- Level switch resets camera & combat target in drawMobileOverlay
	map.mx, map.my = 24, 24
	ui:_setCamMode("free_pan")
	ui._last_combat_target = { x = 30, y = 30, __is_actor = true }
	host.level = { map = map, entities = {} }
	ui:drawMobileOverlay()
	check(ui._cam_mode == "follow" and ui._map_panned == false and ui._last_combat_target == nil,
		"Fix 4D: level switch cleanly resets pan and _last_combat_target")
end

-- =========================================================================
-- 4E. Desktop Zero Regression Check (isMobileUI() == false)
-- =========================================================================
do
	mock_mobile = false
	config.settings.mobile_ui = false
	local host, ui, player, level, map, addEntity = makeGameHost({
		px = 20, py = 30,
		map = { w = 80, h = 80, mwidth = 16, mheight = 12, mx = 24, my = 24 },
	})
	ui:_setCamMode("free_pan")
	local ms_before = #map._move_surround_calls
	player:move(21, 30, false)
	check(#map._move_surround_calls == ms_before + 1, "Fix 4E Desktop: Player:move always calls vanilla moveViewSurround")

	-- Desktop GameTargeting uses vanilla scan & on_set_target moveViewSurround(1,1,true)
	local e_d = addEntity({ x = 23, y = 30, __is_actor = true, uid = 301 })
	local ms_before_tgt = #map._move_surround_calls
	host:targetMode("exclusive", nil, nil, { type = "bolt", range = 10 })
	check(host.target.target.entity == e_d, "Fix 4E Desktop: vanilla target:scan locks enemy")
	check(#map._move_surround_calls > ms_before_tgt, "Fix 4E Desktop: vanilla on_set_target calls moveViewSurround")
	host.targetmode_key:triggerVirtual("EXIT")

	-- B74r2 N1: Desktop targetGetForPlayer(string) does not crash in vanilla do_scan branch
	local co_desk_str = coroutine.create(function()
		host:targetGetForPlayer("select")
	end)
	local ok_desk_str, err_desk_str = coroutine.resume(co_desk_str)
	check(ok_desk_str, "B74r2 N1: desktop targetGetForPlayer(string) does not crash (" .. tostring(err_desk_str) .. ")")
	host.targetmode_key:triggerVirtual("EXIT")

	mock_mobile = true
	config.settings.mobile_ui = true
end

if failed > 0 then
	io.stderr:write(string.format("mobile_ux_camera_74_test: %d PASSED, %d FAILED\n", passed, failed))
	os.exit(1)
end
print(string.format("mobile_ux_camera_74_test: ALL %d CHECKS PASSED", passed))
