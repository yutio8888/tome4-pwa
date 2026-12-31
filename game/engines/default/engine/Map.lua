-- TE4 - T-Engine 4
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
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org
--
-- Modified 2026-12-18: bounded _check_entities source trie cache and
-- hit_warning particle rate limiting adapted from Faster ToME4 v0.2.13
-- (Yutio888, GPL-3.0-or-later).

require "engine.class"
local Entity = require "engine.Entity"
local Tiles = require "engine.Tiles"
local Particles = require "engine.Particles"
local Faction = require "engine.Faction"
local DamageType = require "engine.DamageType"

--- Represents a level map, handles display and various low level map work
-- @classmod engine.Map
module(..., package.seeall, class.make)

local type, next, pairs, ipairs, rawget = type, next, pairs, ipairs, rawget
local Entity_check = Entity.check

-- Keep a list of currently existing maps
-- this is a weak table so it doesn't prevents GC
__map_store = {}
setmetatable(__map_store, {__mode="k"})

--- The map vertical depth storage
zdepth = 20

--- The place of a terrain entity in a map grid
TERRAIN = 1
--- The place of a terrain entity in a map grid
TRAP = 50
--- The place of an actor entity in a map grid
ACTOR = 100
--- The place of a projectile entity in a map grid
PROJECTILE = 500
--- The place of an object entity in a map grid
OBJECT = 1000
--- The place of a trigger entity in a map grid
TRIGGER = 10000

--- The order of checks for checkAllEntities
searchOrder = { ACTOR, TERRAIN, PROJECTILE, TRAP, OBJECT }
searchOrderSort = function(a, b)
	if a == b then return false end
	if a == ACTOR then return true
	elseif b == ACTOR then return false
	elseif a == TERRAIN then return true
	elseif b == TERRAIN then return false
	elseif a == PROJECTILE then return true
	elseif b == PROJECTILE then return false
	elseif a == TRAP then return true
	elseif b == TRAP then return false
	elseif a == OBJECT then return true
	elseif b == OBJECT then return false
	else return a < b end
end

color_shown   = { 1, 1, 1, 1 }
color_obscure = { 0.6, 0.6, 0.6, 0.5 }
smooth_scroll = 0
zoom = 1

local function isFiniteNumber(v)
	return type(v) == "number" and math.abs(v) < math.huge
end

--- Returns the effective integer logical tile dimensions for this map instance.
-- Keeps Lua coordinate conversion aligned with the integer tile size passed to C core.map.
function _M:getZoomedTileSize(zoom_override, tile_w_override, tile_h_override)
	local z = zoom_override
	if z == nil then z = self.zoom end
	if not isFiniteNumber(z) or z <= 0 then
		z = (isFiniteNumber(_M.zoom) and _M.zoom > 0) and _M.zoom or 1
	end
	local tw = tile_w_override or self.tile_w or 64
	local th = tile_h_override or self.tile_h or 64
	return math.max(1, math.floor(tw * z + 0.5)), math.max(1, math.floor(th * z + 0.5))
end

grid_lines = {0, 0, 0, 0}
default_shader = false

faction_friend = "tactical_friend.png"
faction_neutral = "tactical_neutral.png"
faction_enemy = "tactical_enemy.png"
faction_danger = "tactical_danger.png"
faction_powerful = "tactical_powerful.png"
faction_self = "tactical_self.png"
faction_danger_check = function(self, e) return e.unique end

viewport_padding_4 = 0
viewport_padding_6 = 0
viewport_padding_2 = 0
viewport_padding_8 = 0

--- Sets the viewport size
-- Static
-- @param x screen coordinate where the map will be displayed (this has no impact on the real display). This is used to compute mouse clicks
-- @param y screen coordinate where the map will be displayed (this has no impact on the real display). This is used to compute mouse clicks
-- @param w width
-- @param h height
-- @param tile_w width of a single tile
-- @param tile_h height of a single tile
-- @param fontname font parameters, can be nil
-- @param fontsize font parameters, can be nil
-- @param allow_backcolor allow backcolor
function _M:setViewPort(x, y, w, h, tile_w, tile_h, fontname, fontsize, allow_backcolor, preserve_zoom)
	local otw, oth = self.tile_w, self.tile_h
	local ovw, ovh = self.viewport and self.viewport.width, self.viewport and self.viewport.height

	self.allow_backcolor = allow_backcolor
	self.display_x, self.display_y = math.floor(x), math.floor(y)
	local keep_zoom = preserve_zoom or (self ~= _M and rawget(self, "zoom") ~= nil)
	local zoom = (keep_zoom and isFiniteNumber(self.zoom) and self.zoom > 0) and self.zoom or 1
	local vw, vh = math.floor(w), math.floor(h)
	local ztw, zth = self:getZoomedTileSize(zoom, tile_w, tile_h)
	self.viewport = {width=vw, height=vh, mwidth=math.max(1, math.floor(vw/ztw)), mheight=math.max(1, math.floor(vh/zth))}
	self.tile_w, self.tile_h = tile_w, tile_h
	self.fontname, self.fontsize = fontname, fontsize
	self.zoom = zoom

	if otw ~= self.tile_w or oth ~= self.tile_h then print("[MAP] Reseting tiles caches") self:resetTiles() end
end

function _M:setupGridLines(size, r, g, b, a)
	self.grid_lines = {size, r, g, b, a}
end

function _M:setDefaultShader(shad)
	default_shader = shad
end

--- Setup a fbo/shader pair to display map effects
-- If not set this just uses plain quads
function _M:enableFBORenderer(shader)
	self._fbo_scale_x = 1
	self._fbo_scale_y = 1
	if not shader or not core.display.fboSupportsTransparency then self.fbo = nil return end
	local vw, vh = self.viewport.width, self.viewport.height
	self.fbo = nil
	if game and game.computeMapFBOSize then
		local pw, ph = game:computeMapFBOSize(vw, vh, self.display_x, self.display_y)
		if pw and ph then
			self.fbo = core.display.newFBO(pw, ph, 1, vw, vh)
			if self.fbo then
				self._fbo_scale_x = pw / vw
				self._fbo_scale_y = ph / vh
			end
		end
	end
	if not self.fbo then
		self.fbo = core.display.newFBO(vw, vh)
	end
	if not self.fbo then return end

	local Shader = require "engine.Shader"
	self.fbo_shader = Shader.new(shader)
	if not self.fbo_shader.shad then
		self.fbo = nil
		self._fbo_scale_x = 1
		self._fbo_scale_y = 1
		return
	end
end

--- Sets the map viewport padding, for scrolling purposes (defaults to 0)
-- Static
-- @param left left padding
-- @param right right padding
-- @param top top padding
-- @param bottom bottom padding
function _M:setBoundedPadding(left, right, top, bottom)
	self.viewport_padding_4 = left
	self.viewport_padding_6 = right
	self.viewport_padding_8 = top
	self.viewport_padding_2 = bottom
end

--- Sets zoom level
-- @param zoom nil to reset to default, otherwise a number to increment the zoom with
-- @param tmx make sure this coords are visible after zoom (can be nil)
-- @param tmy make sure this coords are visible after zoom (can be nil)
function _M:setZoom(zoom, tmx, tmy)
	if zoom ~= nil and not isFiniteNumber(zoom) then return end
	if not isFiniteNumber(tmx) or not isFiniteNumber(tmy) then tmx, tmy = nil, nil end
	local cur = (isFiniteNumber(self.zoom) and self.zoom > 0) and self.zoom or ((isFiniteNumber(_M.zoom) and _M.zoom > 0) and _M.zoom or 1)
	local target = (zoom == nil) and 1 or util.bound(cur + zoom, 0.1, 4)
	local ztw, zth = self:getZoomedTileSize(target)
	self.changed = true
	self.zoom = target
	if self.viewport then
		if self ~= _M and rawget(self, "viewport") == nil then
			self.viewport = {width=self.viewport.width, height=self.viewport.height, mwidth=self.viewport.mwidth, mheight=self.viewport.mheight}
		end
		self.viewport.mwidth = math.max(1, math.floor(self.viewport.width / ztw))
		self.viewport.mheight = math.max(1, math.floor(self.viewport.height / zth))
		print("[MAP] setting zoom level", target, self.viewport.mwidth, self.viewport.mheight)

		if self._map then
			self._map:setZoom(ztw, zth, self.viewport.mwidth, self.viewport.mheight)
			self:regenGridLines()
		end
	end
	if tmx and tmy then
		self:centerViewAround(tmx, tmy)
	elseif self._map then
		self:checkMapViewBounded()
	end
end

--- Sets an absolute zoom level on this map instance without mutating _M.zoom.
-- When anchor_x and anchor_y (screen coords) are provided, adjusts mx/my so the
-- tile beneath the anchor stays pinned (subject to map view bounds).
function _M:setZoomAbsolute(zoom, anchor_x, anchor_y)
	if not isFiniteNumber(zoom) then
		return (isFiniteNumber(self.zoom) and self.zoom > 0) and self.zoom or 1
	end
	if not isFiniteNumber(anchor_x) or not isFiniteNumber(anchor_y) then
		anchor_x, anchor_y = nil, nil
	end
	local target = util.bound(zoom, 0.1, 4)
	local ztw, zth = self:getZoomedTileSize(target)

	local anchor_tmx, anchor_tmy
	if anchor_x ~= nil and anchor_y ~= nil then
		anchor_tmx, anchor_tmy = self:getMouseTile(anchor_x, anchor_y)
	end

	self.changed = true
	self.zoom = target
	if self.viewport then
		if self ~= _M and rawget(self, "viewport") == nil then
			self.viewport = {width=self.viewport.width, height=self.viewport.height, mwidth=self.viewport.mwidth, mheight=self.viewport.mheight}
		end
		self.viewport.mwidth = math.max(1, math.floor(self.viewport.width / ztw))
		self.viewport.mheight = math.max(1, math.floor(self.viewport.height / zth))
		if self._map then
			self._map:setZoom(ztw, zth, self.viewport.mwidth, self.viewport.mheight)
			self:regenGridLines()
		end
	end

	if anchor_tmx and anchor_tmy and self.mx ~= nil and self.my ~= nil then
		local rel_x = anchor_x - (self.display_x or 0)
		local rel_y = anchor_y - (self.display_y or 0)
		local hex_off = (util and util.hexOffset) and util.hexOffset(anchor_tmx) or 0
		self.mx = anchor_tmx - math.floor(rel_x / ztw)
		self.my = anchor_tmy - math.floor(rel_y / zth - hex_off)
	end

	if self._map then
		self:checkMapViewBounded()
		if self._map.setScroll then
			self._map:setScroll(self.mx, self.my, 0)
		end
	end
	return target
end

--- Defines the "obscure" factor of unseen map
-- By default it is 0.6, 0.6, 0.6, 0.6
function _M:setObscure(r, g, b, a)
	self.color_obscure = {r, g, b, a}
	-- If we are used on a real map, set it locally
	if self._map then self._map:setObscure(unpack(self.color_obscure)) end
end

--- Defines the "shown" factor of seen map
-- By default it is 1, 1, 1, 1
function _M:setShown(r, g, b, a)
	self.color_shown = {r, g, b, a}
	-- If we are used on a real map, set it locally
	if self._map then self._map:setShown(unpack(self.color_shown)) end
end

--- Create the tile repositories
function _M:resetTiles()
	Entity:invalidateAllMO()
	self.tiles = Tiles.new(self.tile_w, self.tile_h, self.fontname, self.fontsize, true, self.allow_backcolor)
	self.tilesSurface = Tiles.new(self.tile_w, self.tile_h, self.fontname, self.fontsize, false, false)
	self.tilesTactic = Tiles.new(self.tile_w, self.tile_h, self.fontname, self.fontsize, true, false)
	self.tilesEffects = Tiles.new(self.tile_w, self.tile_h, self.fontname, self.fontsize, true, true)
end

--- Defines the faction of the person seeing the map
-- Usually this will be the player's faction. If you do not want to use tactical display, dont use it
function _M:setViewerFaction(faction)
	self.view_faction = faction
end

--- Defines the actor that sees the map
-- Usually this will be the player. This is used to determine invisibility/...
function _M:setViewerActor(player)
	self.actor_player = player
end

--- Creates a map
-- @param w width (in grids)
-- @param h height (in grids)
function _M:init(w, h)
	self.mx = 0
	self.my = 0
	self.w, self.h = w, h
	self.map = {}
	self.attrs = {}
	self.lites = {}
	self.seens = {}
	self.infovs = {}
	self.has_seens = {}
	self.remembers = {}
	self.effects = {}
	self.path_strings = {}
	self.path_strings_computed = {}
	for i = 0, w * h - 1 do self.map[i] = {} end

	self.particles = {}
	self.particles_todel = {}
	self.emotes = {}

	self:loaded()
end

--- Serialization
function _M:save()
	return class.save(self, {
		z_effects = true,
		z_particles = true,
		_z_cb_fn = true,
		_z_cb_active = true,
		fbo_shader = true,
		fbo = true,
		_check_entities = true,
		_check_entities_store = true,
		_dynamic_block_sight_cells = true,
		_dynamic_block_sight_count = true,
		_dynamic_block_sight_ready = true,
		_map = true,
		_fovcache = true,
		path_strings_computed = true,
		surface = true,
		finished = true,
		_stackmo = true,
		viewport = true,
		zoom = true,
		_mobile_zoom_applied = true,
	})
end

-- Only path caches have Lua-only consumers. Keep sight/ESP caches as native
-- userdata. Track writes here so AsciiMap and direct :set calls also expire
-- proofs. Tokens never reference the map or the cache, even indirectly.
local pathVersions = setmetatable({}, {__mode="k"})
local function newPathCache(w, h)
	local factory = core.fov.newCache
	local native = factory(w, h)
	-- A replacement factory can retain an alias and mutate the cache behind
	-- our back. luaopen_fov registers a zero-upvalue C function. LuaJIT
	-- also reports coroutine.wrap closures as C, but they have an upvalue.
	local info = type(factory) == "function" and debug and type(debug.getinfo) == "function"
		and debug.getinfo(factory, "Su")
	if not info or info.what ~= "C" or info.nups ~= 0 or type(native) ~= "userdata" then
		return native
	end
	local version = {}
	local function get(_, x, y)
		return native:get(x, y)
	end
	local function set(_, x, y, blocked)
		if version.token and native:get(x, y) ~= (not not blocked) then version.token = nil end
		return native:set(x, y, blocked)
	end
	local cache = {get=get, set=set}
	version.get, version.set = get, set
	pathVersions[cache] = version
	return cache
end

function _M.pathCacheToken(cache)
	local version = pathVersions[cache]
	if version and cache.get == version.get and cache.set == version.set then
		if not version.token then version.token = {} end
		return version.token
	end
end

-- Keep the dispatch proof outside the save graph. A native map holds the
-- callback in the registry, so the callback must only capture a weak owner.
local zDispatch = setmetatable({}, {__mode="k"})
local actualMeta = debug and debug.getmetatable
local stockZ, stockVisibility, stockParticles, stockEffects
local stockMap, stockSize = _M, _M.getZoomedTileSize
local loadedModules = package.loaded
local stockNext, stockPairs, stockType = next, pairs, type
local stockMath, stockFloor, stockMax, stockAbs = math, math.floor, math.max, math.abs
local builtinIteration = not (core and core.browser)
	or (core.browser.isBuiltinPairs and core.browser.isBuiltinPairs(stockPairs, stockNext))

-- Function identity alone would bless wrappers installed before require.
-- Check once against the pinned Linux and Android LuaJIT vmdef.ffnames.
-- pairs and coroutine.wrap closures both look like C with one upvalue.
local function stockZBuiltins()
	if not debug or type(debug.getinfo) ~= "function" then return false end
	local funcinfo = require("jit.util").funcinfo
	local function builtin(fn, id)
		local info = type(fn) == "function" and debug.getinfo(fn, "S")
		return info and info.what == "C" and funcinfo(fn).ffid == id
	end
	return builtin(stockNext, 4) and builtin(stockPairs, 5) and builtin(stockType, 3)
		and builtin(stockAbs, 38) and builtin(stockFloor, 39) and builtin(stockMax, 61)
		and builtin(actualMeta, 128)
end
local inspected, stockBuiltins = pcall(stockZBuiltins)

local function nativeMethods(map)
	if type(map) ~= "userdata" or type(actualMeta) ~= "function" then return end
	local mt = actualMeta(map)
	if type(mt) ~= "table" or rawget(mt, "__metatable") ~= nil then return end
	local methods = rawget(mt, "__index")
	if type(methods) == "table" and not actualMeta(methods) then return methods end
end

function _M:makeCMap()
	--util.show_backtrace()
	local ztw, zth = self:getZoomedTileSize()
	self._map = core.map.newMap(self.w, self.h, self.mx, self.my, self.viewport.mwidth, self.viewport.mheight, ztw, zth, self.zdepth, util.isHex() and 1 or 0)
	self._map:setObscure(unpack(self.color_obscure))
	self._map:setShown(unpack(self.color_shown))
	self._map:setupGridLines(unpack(self.grid_lines))
	self._map:setDefaultShader(default_shader)
	self._fovcache =
	{
		block_sight = core.fov.newCache(self.w, self.h),
		block_esp = core.fov.newCache(self.w, self.h),
		block_sense = core.fov.newCache(self.w, self.h),
		path_caches = {},
	}
	for i, ps in ipairs(self.path_strings) do
		self._fovcache.path_caches[ps] = newPathCache(self.w, self.h)
	end

	-- Cunning trick here!
	-- the callback we give to _map:zCallback is a function that references self
	-- but self contains _map so it would create a cyclic reference and prevent GC'ing
	-- thus we store a reference to a weak table and put self into it
	-- this way when self dies the weak reference dies and does not prevent GC'ing
	local weak = setmetatable({}, {__mode="v"})
	weak[1] = self

	local function callback(z, nb_keyframe, prevfbo)
		if weak[1] then
			return weak[1]:zDisplay(z, nb_keyframe, prevfbo)
		end
	end
	zDispatch[self] = nil
	if util and util.isBrowser and util.isBrowser() then
		self._z_cb_fn = callback
		self._z_cb_active = {}
		-- loaded() rebuilds the queues before its first draw. A resize,
		-- on the other hand, must reattach the existing layers now.
		if rawget(self, "z_effects") or rawget(self, "z_particles") then self:syncAllZCallbacks() end
		return
	end
	self._z_cb_fn = nil
	self._z_cb_active = nil
	local map = self._map
	local depth = self.zdepth
	local methods = inspected and stockBuiltins and type(depth) == "number"
		and depth > 0 and depth % 1 == 0 and nativeMethods(map)
	local register = methods and methods.zCallback
	local info = type(register) == "function" and debug and type(debug.getinfo) == "function"
		and debug.getinfo(register, "Su")
	for z = 0, depth - 1 do
		if z == 0 and info and info.what == "C" and info.nups == 0 then
			-- Old engines register normally and return nothing.
			local draw, scroll = methods.toScreen, methods.getScroll
			local token = register(map, z, callback, draw, scroll)
			if type(token) == "userdata" then
				zDispatch[self] = {map=map, callback=callback, token=token,
					draw=draw, scroll=scroll, depth=depth}
			end
		else
			map:zCallback(z, callback)
		end
	end
end

local function plainMap(self)
	local mt = actualMeta and actualMeta(self)
	return type(mt) == "table" and rawget(mt, "__metatable") == nil
		and rawget(mt, "__newindex") == nil and rawequal(rawget(mt, "__index"), stockMap)
		and rawequal(rawget(loadedModules, "engine.Map"), stockMap) and rawequal(_M, stockMap)
end

local function mapField(self, key)
	local value = rawget(self, key)
	if value == nil then return rawget(stockMap, key) end
	return value
end

-- A layer without built-in effects can still have work in an add-on
-- overriding any of zDisplay's callees. Inspect plain maps without
-- invoking an add-on's lookup function during the registration pass.
local function stockZLayers(self)
	if not builtinIteration or not plainMap(self)
		or mapField(self, "zDisplay") ~= stockZ or mapField(self, "calcEffectVisibility") ~= stockVisibility
		or mapField(self, "displayParticles") ~= stockParticles or mapField(self, "displayEffects") ~= stockEffects
		or mapField(self, "getZoomedTileSize") ~= stockSize
		or _G.next ~= stockNext or _G.pairs ~= stockPairs or _G.type ~= stockType
		or not rawequal(math, stockMath)
		or math.floor ~= stockFloor or math.max ~= stockMax or math.abs ~= stockAbs then return end
	local effects, particles = rawget(self, "z_effects"), rawget(self, "z_particles")
	if type(effects) ~= "table" or type(particles) ~= "table"
		or actualMeta(effects) or actualMeta(particles) then return end
	return effects, particles
end

-- nil means a nonstandard queue. Let the original callbacks handle it.
local function emptyZLayer(e, p)
	if type(e) ~= "table" or type(p) ~= "table" or actualMeta(e) or actualMeta(p) then return end
	return next(e) == nil and next(p) == nil
end

local function syncLayer(self, z, effects, particles)
	local want = not effects or not emptyZLayer(effects[z], particles[z])
	local active = self._z_cb_active
	if not active then
		active = {}
		self._z_cb_active = active
	end
	if want then
		if not active[z] then
			self._map:zCallback(z, self._z_cb_fn)
			active[z] = true
		end
	elseif active[z] then
		self._map:zCallback(z, nil)
		active[z] = nil
	end
end

function _M:syncZCallback(z)
	if not self._map or not self._z_cb_fn or type(z) ~= "number" or z < 0 or z >= self.zdepth or math.floor(z) ~= z then return end
	syncLayer(self, z, stockZLayers(self))
end
local stockSyncZCallback = _M.syncZCallback

function _M:syncAllZCallbacks()
	if not self._map or not self._z_cb_fn then return end
	if not plainMap(self) or mapField(self, "syncZCallback") ~= stockSyncZCallback then
		for z = 0, self.zdepth - 1 do self:syncZCallback(z) end
	else
		local effects, particles = stockZLayers(self)
		for z = 0, self.zdepth - 1 do syncLayer(self, z, effects, particles) end
	end
end

--- Regenetate grid lines definition if it changed
function _M:regenGridLines()
	if not self._map or not self.grid_lines then return end
	self._map:setupGridLines(unpack(self.grid_lines))
end

--- Reset default shader
function _M:resetDefaultShader()
	if not self._map then return end
	self._map:setDefaultShader(self.default_shader)
end

--- Adds a "path string" to the map
-- "Path strings" are strings defining what terrain an actor can cross. Their format is left to the module to decide (by overloading Actor:getPathString() )<br/>
-- They are totally optional as they re only used to compute A* paths and the likes and even then the algorithms still work without them, only slower<br/>
-- If you use them the block_move function of your Grid class must be able to handle either an actor or a "path string" as their third argument
function _M:addPathString(ps)
	for i, eps in ipairs(self.path_strings) do
		if eps == ps then return end
	end
	self.path_strings[#self.path_strings+1] = ps
	self.path_strings_computed[ps] = loadstring(ps)()
	if self._fovcache then self._fovcache.path_caches[ps] = newPathCache(self.w, self.h) end
end

-- has_seens closes over this map's dimensions. Keep the original callable
-- weakly, outside the saved graph, to identify unmodified browser maps.
local seenReaders = core and core.browser and setmetatable({}, {__mode="kv"})
function _M:loaded()
	self:makeCMap()
	__map_store[self] = true

	self.path_strings_computed = {}
	for i, ps in ipairs(self.path_strings) do
		self.path_strings_computed[ps] = loadstring(ps)()
	end

	self._seens_gen = (self._seens_gen or 0) + 1

	local mapseen = function(t, x, y, v)
		if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end
		local idx = x + y * self.w
		if v ~= nil then
			t[idx] = v
			self._map:setSeen(x, y, v)
			if v then self.has_seens[idx] = true end
			self._seens_gen = (self._seens_gen or 0) + 1
			self.changed = true
			return v
		end
		return t[idx]
	end
	local mapfov = function(t, x, y, v)
		if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end
		local idx = x + y * self.w
		if v ~= nil then
			t[idx] = v
			return v
		end
		return t[idx]
	end
	local maphasseen = function(t, x, y, v)
		if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end
		local idx = x + y * self.w
		if v ~= nil then
			t[idx] = v
			return v
		end
		return t[idx]
	end
	local mapremember = function(t, x, y, v)
		if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end
		local idx = x + y * self.w
		if v ~= nil then
			t[idx] = v
			self._map:setRemember(x, y, v)
			self.changed = true
			return v
		end
		return t[idx]
	end
	local maplite = function(t, x, y, v)
		if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end
		local idx = x + y * self.w
		if v ~= nil then
			t[idx] = v
			self._map:setLite(x, y, v)
			self.changed = true
			return v
		end
		return t[idx]
	end
	local mapattrs = function(t, x, y, k, v)
		if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end
		local idx = x + y * self.w
		local cell = t[idx]
		if v ~= nil then
			if not cell then cell = {}; t[idx] = cell end
			cell[k] = v
			return v
		end
		return cell and cell[k]
	end

	getmetatable(self).__call = _M.call
	setmetatable(self.lites, {__call = maplite})
	setmetatable(self.seens, {__call = mapseen})
	setmetatable(self.infovs, {__call = mapfov})
	setmetatable(self.has_seens, {__call = maphasseen})
	if seenReaders then seenReaders[self] = maphasseen end
	setmetatable(self.remembers, {__call = mapremember})
	setmetatable(self.attrs, {__call = mapattrs})

	self._check_entities = {}
	self._check_entities_store = {}
	self._dynamic_block_sight_cells = {}
	self._dynamic_block_sight_count = 0
	self._dynamic_block_sight_ready = false

	self.changed = true
	self.finished = true

	self.z_effects = {}
	self.z_particles = {}
	for z = 0, self.zdepth - 1 do self.z_effects[z] = {} self.z_particles[z] = {} end
	for i, e in ipairs(self.effects) do if e.overlay then self.z_effects[e.overlay.zdepth][e] = true end end
	for i, e in ipairs(self.particles) do if e.zdepth then self.z_particles[e.zdepth][e] = true end end
	self:syncAllZCallbacks()

	self:redisplay()
end

--- Recreate the internal map using new dimensions
function _M:recreate()
	if not self.finished then return end
	self:makeCMap()
	self.changed = true

	-- Update particles to the correct size
	for _, e in ipairs(self.particles) do
		e:loaded()
	end

	self:redisplay()
end

--- Redisplays the map, storing seen information
function _M:redisplay()
	self:checkMapViewBounded()
	self._map:setScroll(self.mx, self.my, 0)
	self._dynamic_block_sight_cells = {}
	self._dynamic_block_sight_count = 0
	self._dynamic_block_sight_ready = false
	for i = 0, self.w - 1 do for j = 0, self.h - 1 do
		self._map:setSeen(i, j, self.seens(i, j))
		self._map:setRemember(i, j, self.remembers(i, j))
		self._map:setLite(i, j, self.lites(i, j))
		self:updateMap(i, j)
	end end
	self._dynamic_block_sight_ready = true
end
local stockRedisplay = _M.redisplay

-- Schedules a redisplay, use this in places where multiple redisplays might happen on the same tick
function _M:scheduleRedisplay()
	game:onTickEnd(function() self:redisplay() end, "map_redisplay")
end

--- Closes things in the object to allow it to be garbage collected
-- Map objects are NOT automatically garbage collected because they contain FOV C structure, which themselves have a reference
-- to the map. Cyclic references! BAD BAD BAD !<br/>
-- The closing should be handled automatically by the Zone class so no bother for authors
function _M:close()
	if self.closed then return end
	for i = 0, self.w * self.h - 1 do
		for pos, e in pairs(self.map[i]) do
			if e and e._mo then
				e._mo:invalidate()
				e._mo = nil
				e._last_mo = nil
			end
			if e and e.add_displays then for i, se in ipairs(e.add_displays) do
				if se._mo then
					se._mo:invalidate()
					se._mo = nil
					se._last_mo = nil
				end
			end end
			if e then e:closeParticles() end
		end
	end
	self.closed = true
	self.changed = true
end

function _M:reopen(force)
	if not force and not self.closed then return end
	self:redisplay()
	self.closed = nil
	self.changed = true
end

--- Cleans the FOV infos (seens table)
function _M:cleanFOV()
	if not self.clean_fov then return end
	self.clean_fov = false
	local seens, infovs = self.seens, self.infovs
	local max_idx = self.w * self.h - 1
	for k in next, seens do
		if type(k) == "number" and k >= 0 and k <= max_idx and k % 1 == 0 then seens[k] = nil end
	end
	for k in next, infovs do
		if type(k) == "number" and k >= 0 and k <= max_idx and k % 1 == 0 then infovs[k] = nil end
	end
	self._seens_gen = (self._seens_gen or 0) + 1
	self._map:cleanSeen()
end

local checker_sources = setmetatable({}, {__mode = "k"})
local CHECKER_SOURCE_KEY = {}
local CHECKER_SOURCE_LIMIT = 128

local function buildCheckerSource(layers)
	local pieces = {[[return function(_check, _type) return function(self, x, y, what, ...) local e, p local m = self.map[x + y * self.w] ]]}
	local fstr = [[e = m[%s] if e then local c = e.check if c == _check then p = e[what] if p then if _type(p) == "function" then p = p(e, x, y, ...) end if p then return p end end else p = c(e, what, x, y, ...) if p then return p end end end ]]
	for i = 1, #layers do pieces[#pieces + 1] = fstr:format(layers[i]) end
	pieces[#pieces + 1] = [[end end]]
	return table.concat(pieces)
end

local function cachedCheckerSource(map, layers)
	if #layers > 32 then return buildCheckerSource(layers) end
	for i = 1, #layers do
		if type(layers[i]) ~= "number" or layers[i] ~= layers[i] then
			return buildCheckerSource(layers)
		end
	end
	local state = checker_sources[map]
	if not state then
		state = {root = {}, count = 0}
		checker_sources[map] = state
	end
	local node = state.root
	for i = 1, #layers do
		local key = layers[i]
		if not node[key] then node[key] = {} end
		node = node[key]
	end
	if node[CHECKER_SOURCE_KEY] then return node[CHECKER_SOURCE_KEY] end
	if state.count >= CHECKER_SOURCE_LIMIT then
		checker_sources[map] = nil
		return cachedCheckerSource(map, layers)
	end
	local code = buildCheckerSource(layers)
	node[CHECKER_SOURCE_KEY] = code
	state.count = state.count + 1
	return code
end

--- Updates the map on the given spot
-- This updates many things, from the C map object, the FOV caches, the minimap if it exists, ...
function _M:updateMap(x, y)
	if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h then return end

	-- Update minimap if any
	local mos = {}

	self._map:setImportant(x, y, false)
	if not self.updateMapDisplay then
		local g = self(x, y, TERRAIN)
		local o = self(x, y, OBJECT)
		local a = self(x, y, ACTOR)
		local t = self(x, y, TRAP)
		local p = self(x, y, PROJECTILE)

		if g then
			-- Update path caches from path strings
			for i = 1, #self.path_strings do
				local ps = self.path_strings[i]
				self._fovcache.path_caches[ps]:set(x, y, g:check("block_move", x, y, self.path_strings_computed[ps] or ps, false, true))
			end

			-- A tile set can choose a display-only variation without replacing
			-- grid entities, duplicating saved terrain or consuming game RNG.
			local variant = self.tiles and self.tiles.terrainDisplay
			local visual = variant and variant(g, x, y, self) or g
			visual:getMapObjects(self.tiles, mos, 1)
			g:setupMinimapInfo(visual._mo, self)
		end
		if t then
			-- Handles trap being known
			if not self.actor_player or t:knownBy(self.actor_player) then
				t:getMapObjects(self.tiles, mos, 4)
				t:setupMinimapInfo(t._mo, self)
			else
				t = nil
			end
		end
		if o then
			o:getMapObjects(self.tiles, mos, 7)
			o:setupMinimapInfo(o._mo, self)
			if self.object_stack_count then
				local mo = o:getMapStackMO(self, x, y)
				if mo then mos[9] = mo end
			end
		end
		if a then
			-- Handles invisibility and telepathy and other such things
			if not self.actor_player or self.actor_player:canSee(a) then
				a:getMapObjects(self.tiles, mos, 10)
				a:setupMinimapInfo(a._mo, self)

--				self._map:setImportant(x, y, true)
			end
		end
		if p then
			p:getMapObjects(self.tiles, mos, 13)
			p:setupMinimapInfo(p._mo, self)
		end
	else
		self:updateMapDisplay(x, y, mos)
	end

	-- Update entities checker for this spot
	-- This is to improve speed, we create a function for each spot that checks entities it knows are there
	-- This avoid a costly for iteration over a pairs() and this allows luajit to compile only code that is needed
	local cell_idx = x + y * self.w
	local sort = {}
	local has_dyn_sight = false
	for idx, e in pairs(self.map[cell_idx]) do
		sort[#sort+1] = idx
		if e and not has_dyn_sight then
			-- Walk metatable __index chain BEFORE touching e.check / e.block_sight
			-- so entities with dynamic getter __index functions, protected
			-- metatables, or deep/cyclic prototype chains fail closed without
			-- invoking getters prematurely.
			local dyn_mt = false
			local cur = e
			local exhausted = true
			for _ = 1, 16 do
				local mt = getmetatable(cur)
				if mt == nil then
					exhausted = false
					break
				end
				if type(mt) ~= "table" then
					dyn_mt = true
					exhausted = false
					break
				end
				local mt_idx = rawget(mt, "__index")
				local idx_t = type(mt_idx)
				if idx_t == "nil" then
					exhausted = false
					break
				elseif idx_t == "table" and mt_idx ~= cur then
					cur = mt_idx
				else
					dyn_mt = true
					exhausted = false
					break
				end
			end
			if exhausted then
				dyn_mt = true
			end
			if dyn_mt or e.check ~= Entity_check or type(e.block_sight) == "function" then
				has_dyn_sight = true
			end
		end
	end
	local dyn_cells = self._dynamic_block_sight_cells
	if dyn_cells then
		local prev_dyn = dyn_cells[cell_idx] == true
		if has_dyn_sight then
			if not prev_dyn then
				dyn_cells[cell_idx] = true
				self._dynamic_block_sight_count = (self._dynamic_block_sight_count or 0) + 1
			end
		elseif prev_dyn then
			dyn_cells[cell_idx] = nil
			self._dynamic_block_sight_count = math.max(0, (self._dynamic_block_sight_count or 1) - 1)
		end
	end
	table.sort(sort, searchOrderSort)
	local ce = cachedCheckerSource(self, sort)
	local fn = self._check_entities_store[ce]
	if not fn then
		fn = loadstring(ce)()(Entity_check, type)
		self._check_entities_store[ce] = fn
	end
	self._check_entities[cell_idx] = fn

	-- Cache the map objects in the C map
	self._map:setGrid(x, y, mos)

	-- Update FOV caches
	if self:checkAllEntities(x, y, "block_sight", self.actor_player) then self._fovcache.block_sight:set(x, y, true)
	else self._fovcache.block_sight:set(x, y, false) end
	if self:checkAllEntities(x, y, "block_esp", self.actor_player) then self._fovcache.block_esp:set(x, y, true)
	else self._fovcache.block_esp:set(x, y, false) end
	if self:checkAllEntities(x, y, "block_sense", self.actor_player) then self._fovcache.block_sense:set(x, y, true)
	else self._fovcache.block_sense:set(x, y, false) end
end
local stockMapUpdateMap = _M.updateMap

--- Sets/gets a value from the map
-- It is defined as the function metamethod, so one can simply do: mymap(x, y, Map.TERRAIN)
-- @param x position
-- @param y position
-- @param pos what kind of entity to set(Map.TERRAIN, Map.OBJECT, Map.ACTOR)
-- @param e the entity to set, if null it will return the current one
function _M:call(x, y, pos, e)
	if not x or not y or x < 0 or y < 0 or x >= self.w or y >= self.h or not pos then return end
	local idx = x + y * self.w
	local tile = self.map[idx]
	if e then
		tile[pos] = e
		if e.__position_aware then e.x = x e.y = y end
		self.changed = true

		self:updateMap(x, y)
	elseif tile then
		return tile[pos]
	end
end

-- Auto-explore already has linear indices for in-bounds neighbours.
-- Never bypass a replaced map or visibility accessor, including a
-- protected metatable that disguises its real __call.
local stockMapCall = _M.call
function _M:exploreArrays()
	if not seenReaders or type(self) ~= "table" or not plainMap(self)
		or rawget(actualMeta(self), "__call") ~= stockMapCall then return end
	local cells, seen = rawget(self, "map"), rawget(self, "has_seens")
	if type(cells) ~= "table" or actualMeta(cells) or type(seen) ~= "table" then return end
	local mt = actualMeta(seen)
	if mt and seenReaders[self] and rawget(mt, "__call") == seenReaders[self]
		and rawget(mt, "__index") == nil then return cells, seen end
end

--- Removes an entity
-- @param x position
-- @param y position
-- @param pos what kind of entity to set(Map.TERRAIN, Map.OBJECT, Map.ACTOR)
-- @param only only remove if the value was equal to that entity
function _M:remove(x, y, pos, only)
	if self.map[x + y * self.w] then
		local e = self.map[x + y * self.w][pos]
		if only and only ~= e then return end
		self.map[x + y * self.w][pos]= nil
		self:updateMap(x, y)
		self.changed = true
		return e
	end
end

--- Displays the minimap
-- @return a surface containing the drawn map
function _M:minimapDisplay(dx, dy, x, y, w, h, transp)
	self._map:toScreenMiniMap(dx, dy, x, y, w, h, transp or 0.6)
end

-- Only plain engine.Map instances with stock, side-effect-free empty layers.
-- Raw lookups avoid probing addon getters. Recheck both queues every display:
-- effects and particles can be inserted directly, including after loading.
local function emptyZPrefix(self, state)
	if not state or not rawequal(rawget(self, "_map"), state.map) then return 0 end
	local effects, particles = stockZLayers(self)
	if not effects then return 0 end
	local methods = nativeMethods(state.map)
	if not methods or methods.toScreen ~= state.draw or methods.getScroll ~= state.scroll
		or mapField(self, "zdepth") ~= state.depth
		or type(mapField(self, "tile_w")) ~= "number" or type(mapField(self, "tile_h")) ~= "number"
		or type(mapField(self, "zoom")) ~= "number" then return 0 end
	for z = 0, state.depth - 1 do
		local empty = emptyZLayer(effects[z], particles[z])
		if empty == nil then return 0 end
		if not empty then return z end
	end
	return state.depth
end

--- Displays the map on screen
-- @param x the coord where to start drawing, if null it uses self.display_x
-- @param y the coord where to start drawing, if null it uses self.display_y
-- @param nb_keyframe the number of keyframes elapsed since last draw
-- @param always_show tell the map code to force display unseed entities as remembered (used for smooth FOV shading)
-- @param prevfbo previous vertiex buffer object used in last display
function _M:display(x, y, nb_keyframe, always_show, prevfbo)
	nb_keyframes = nb_keyframes or 1
	local ox, oy = rawget(self, "display_x"), rawget(self, "display_y")
	self.display_x, self.display_y = x or self.display_x, y or self.display_y

	local visual_changed = self.changed or self._camera_changed
	local state = nil
	if self._z_cb_fn then
		self:syncAllZCallbacks()
		self._map:toScreen(self.display_x, self.display_y, nb_keyframe, always_show, visual_changed, prevfbo)
	else
		state = zDispatch[self]
		-- Nested displays use the legacy path. If the native call raises, leave
		-- this map conservative until makeCMap builds a fresh registration.
		if state and state.drawing then state = nil end
		if state then state.drawing = true end
		local prefix = emptyZPrefix(self, state)
		if prefix > 0 then
			state.draw(state.map, self.display_x, self.display_y, nb_keyframe, always_show,
				visual_changed, prevfbo, state.token, state.callback, prefix)
		else
			self._map:toScreen(self.display_x, self.display_y, nb_keyframe, always_show, visual_changed, prevfbo)
		end
	end

	if state then state.drawing = false end
	self.display_x, self.display_y = ox, oy

	self:removeParticleEmitters()

	-- If nothing changed, return the same surface as before
	if not visual_changed then return end
	self.changed = false
	self._camera_changed = false
	self.clean_fov = true
end

--- Called by the engine map draw code for each z-layer
function _M:zDisplay(z, nb_keyframe, prevfbo)
	self:calcEffectVisibility(z)
	self:displayParticles(z, nb_keyframe)
	self:displayEffects(z, prevfbo, nb_keyframe)
	return true
end

--- Sets checks if a grid lets sight pass through
-- Used by FOV code
function _M:opaque(x, y)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return false end
	local e = self.map[x + y * self.w][TERRAIN]
	if e and e:check("block_sight") then return true end
end

--- Sets checks if a grid lets ESP pass through
-- Used by FOV ESP code
function _M:opaqueESP(x, y)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return false end
	local e = self.map[x + y * self.w][TERRAIN]
	if e and e:check("block_esp") then return true end
end

--- Sets a grid as seen and remembered
-- Used by FOV code
function _M:apply(x, y, v)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	local idx = x + y * self.w
	self.infovs[idx] = true
	if self.lites[idx] then
		local sv = v or 1
		self.seens[idx] = sv
		self.has_seens[idx] = true
		self._seens_gen = (self._seens_gen or 0) + 1
		self._map:setSeen(x, y, sv)
		self.remembers[idx] = true
		self._map:setRemember(x, y, true)
	end
end

--- Sets a grid as seen, lited and remembered, if it is in the current FOV
-- Used by FOV code
function _M:applyExtraLite(x, y, v)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	local idx = x + y * self.w
	if not self.infovs[idx] then return end
	if self.lites[idx] or self:checkEntity(x, y, TERRAIN, "always_remember") then
		self.remembers[idx] = true
		self._map:setRemember(x, y, true)
	end
	local sv = v or 1
	self.seens[idx] = sv
	self.has_seens[idx] = true
	self._seens_gen = (self._seens_gen or 0) + 1
	self._map:setSeen(x, y, sv)
end

--- Sets a grid as seen, lited and remembered
-- Used by FOV code
function _M:applyLite(x, y, v)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	local idx = x + y * self.w
	if self.lites[idx] or self:checkEntity(x, y, TERRAIN, "always_remember") then
		self.remembers[idx] = true
		self._map:setRemember(x, y, true)
	end
	local sv = v or 1
	self.seens[idx] = sv
	self.has_seens[idx] = true
	self._seens_gen = (self._seens_gen or 0) + 1
	self._map:setSeen(x, y, sv)
end

--- Sets a grid as seen if ESP'ed
-- Used by FOV code
function _M:applyESP(x, y, v)
	if not self.actor_player then return end
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	local idx = x + y * self.w
	local a = self.map[idx][ACTOR]
	if a and self.actor_player:canSee(a, false, 0, true) then
		local sv = v or 1
		self.seens[idx] = sv
		self._seens_gen = (self._seens_gen or 0) + 1
		self._map:setSeen(x, y, sv)
	end
end

--- Check all entities of the grid for a property until it finds one/returns one
-- This will stop at the first entity with the given property (or if the property is a function, the return of the function that is not false/nil).
-- No guaranty is given about the iteration order
-- @param x position
-- @param y position
-- @param what property to check
function _M:checkAllEntities(x, y, what, ...)
	if not x or not y or x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	local idx = x + y * self.w
	if self.map[idx] then
		return self._check_entities[idx](self, x, y, what, ...)
	end
end
local stockMapCheckAllEntities = _M.checkAllEntities

-- A terrain write through stock Map:call already updates the native grid,
-- minimap, path and FOV caches. Custom maps and observer-dependent sight
-- can also need updates outside the edited rectangle.
function _M:canRefreshTerrainLocally()
	return core.browser and type(self) == "table" and plainMap(self)
		and rawget(actualMeta(self), "__call") == stockMapCall
		and rawget(self, "finished") and not rawget(self, "closed")
		and rawget(self, "_dynamic_block_sight_ready") == true
		and rawget(self, "_dynamic_block_sight_count") == 0
		and mapField(self, "updateMap") == stockMapUpdateMap
		and mapField(self, "updateMapDisplay") == nil
		and mapField(self, "checkAllEntities") == stockMapCheckAllEntities
		and mapField(self, "redisplay") == stockRedisplay
end

--- Returns true only when every cell on this map has been verified to have
-- observer-independent static block_sight (no function block_sight, custom check,
-- or dynamic __index), so _fovcache.block_sight is safe to share across observers.
function _M:hasStaticBlockSightCache()
	return self._dynamic_block_sight_ready == true
		and self.updateMap == stockMapUpdateMap
		and self.checkAllEntities == stockMapCheckAllEntities
		and self._dynamic_block_sight_cells ~= nil
		and self._dynamic_block_sight_count == 0
end

--- Check all entities of the grid for a property
-- This will iterate over all entities without stopping.
-- No guaranty is given about the iteration order
-- @param x position
-- @param y position
-- @param what property to check
-- @return a table containing all return values, indexed by the entities
function _M:checkAllEntitiesNoStop(x, y, what, ...)
	if not x or not y or x < 0 or x >= self.w or y < 0 or y >= self.h then return {} end
	local ret = {}
	local tile = self.map[x + y * self.w]
	if tile then
		-- Collect the keys so we can modify the table while iterating
		local keys = {}
		for k, _ in pairs(tile) do
			table.insert(keys, k)
		end
		-- Now iterate over the stored keys, checking if the entry exists
		for i = 1, #keys do
			local e = tile[keys[i]]
			if e then
				ret[e] = e:check(what, x, y, ...)
			end
		end
	end
	return ret
end

--- Check all entities of the grid for a property
-- This will iterate over all entities without stopping.
-- No guaranty is given about the iteration order
-- @param x position
-- @param y position
-- @param what property to check
-- @return a table containing all return values, indexed by a list of {layer, entity}
function _M:checkAllEntitiesLayersNoStop(x, y, what, ...)
	if not x or not y or x < 0 or x >= self.w or y < 0 or y >= self.h then return {} end
	local ret = {}
	local tile = self.map[x + y * self.w]
	if tile then
		-- Collect the keys so we can modify the table while iterating
		local keys = {}
		for k, _ in pairs(tile) do
			table.insert(keys, k)
		end
		-- Now iterate over the stored keys, checking if the entry exists
		for i = 1, #keys do
			local e = tile[keys[i]]
			if e then
				ret[{keys[i],e}] = e:check(what, x, y, ...)
			end
		end
	end
	return ret
end

--- Check all entities of the grid for a property, counting the results
-- This will iterate over all entities without stopping.
-- No guaranty is given about the iteration order
-- @param x position
-- @param y position
-- @param what property to check
-- @return the number of times the property returned a non false value
function _M:checkAllEntitiesCount(x, y, what, ...)
	if not x or not y or x < 0 or x >= self.w or y < 0 or y >= self.h then return 0 end
	local tile = self.map[x + y * self.w]
	local nb = 0
	if tile then
		local k, e = next(tile)
		while k do
			if e:check(what, x, y, ...) then nb = nb + 1 end
			k, e = next(tile, k)
		end
	end
	return nb
end

--- Check specified entity position of the grid for a property
-- @param x position
-- @param y position
-- @param pos entity position in the grid
-- @param what property to check
function _M:checkEntity(x, y, pos, what, ...)
	if not x or not y or x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	local tile = self.map[x + y * self.w]
	if tile then
		local e = tile[pos]
		if e then
			local check = e.check
			if check == Entity_check then
				local p = e[what]
				if p then
					if type(p) == "function" then p = p(e, x, y, ...) end
					if p then return p end
				end
			else
				local p = check(e, what, x, y, ...)
				if p then return p end
			end
		end
	end
end

--- See all grids
function _M:seeAll(x, y, w, h, v)
	if v == nil then v = true end
	for i = x, x + w - 1 do for j = y, y + h - 1 do
		self.seens[i + j * self.w] = v or 1
		self.has_seens[i + j * self.w] = true
		self._map:setSeen(i, j, 1)
	end end
	self._seens_gen = (self._seens_gen or 0) + 1
end

--- Lite all grids
function _M:liteAll(x, y, w, h, v)
	if v == nil then v = true end
	for i = x, x + w - 1 do for j = y, y + h - 1 do
		self.lites(i, j, v)
	end end
end

--- Remember all grids
function _M:rememberAll(x, y, w, h, v)
	if v == nil then v = true end
	for i = x, x + w - 1 do for j = y, y + h - 1 do
		self.remembers(i, j, v)
	end end
end

--- Apply function to all entities of all the map
function _M:applyAll(fct)
	for x = 0, self.w - 1 do for y = 0, self.h - 1 do
		local tile = self.map[x + y * self.w]
		if tile then
			-- Collect the keys so we can modify the table while iterating
			local keys = {}
			for k, _ in pairs(tile) do
				table.insert(keys, k)
			end
			-- Now iterate over the stored keys, checking if the entry exists
			for i = 1, #keys do
				local e = tile[keys[i]]
				if e then
					fct(x, y, keys[i], e)
				end
			end
		end
	end end
end

--- Sets the current view at a precise location
function _M:setScroll(x, y)
	if self.mx == x and self.my == y then return end
	self.mx = x
	self.my = y
	self.changed = true
	self:checkMapViewBounded()
end

--- Sets the current view area with the given coords at the center
function _M:centerViewAround(x, y)
	self.mx = x - math.floor(self.viewport.mwidth / 2)
	self.my = y - math.floor(self.viewport.mheight / 2)
	self.changed = true
	self:checkMapViewBounded()
end

--- Sets the current view area if x and y are out of bounds
function _M:moveViewSurround(x, y, marginx, marginy, ignore_padding)
	if not x or not y then return end
	local omx, omy = self.mx, self.my

	if ignore_padding then
		if marginx * 2 > self.viewport.mwidth then
			self.mx = x - math.floor(self.viewport.mwidth / 2)
			self.changed = true
		elseif self.mx + marginx >= x then
			self.mx = x - marginx
			self.changed = true
		elseif self.mx + self.viewport.mwidth - marginx <= x then
			self.mx = x - self.viewport.mwidth + marginx
			self.changed = true
		end
		if marginy * 2 > self.viewport.mheight then
			self.my = y - math.floor(self.viewport.mheight / 2)
			self.changed = true
		elseif self.my + marginy >= y then
			self.my = y - marginy
			self.changed = true
		elseif self.my + self.viewport.mheight - marginy  <= y then
			self.my = y - self.viewport.mheight + marginy
			self.changed = true
		end
	else
		if marginx * 2 + self.viewport_padding_4 + self.viewport_padding_6 > self.viewport.mwidth then
			self.mx = x - math.floor(self.viewport.mwidth / 2)
			self.changed = true
		elseif self.mx + marginx + self.viewport_padding_4 >= x then
			self.mx = x - marginx - self.viewport_padding_4
			self.changed = true
		elseif self.mx + self.viewport.mwidth - marginx - self.viewport_padding_6 <= x then
			self.mx = x - self.viewport.mwidth + marginx + self.viewport_padding_6
			self.changed = true
		end
		if marginy * 2 + self.viewport_padding_2 + self.viewport_padding_8 > self.viewport.mheight then
			self.my = y - math.floor(self.viewport.mheight / 2)
			self.changed = true
		elseif self.my + marginy + self.viewport_padding_8 >= y then
			self.my = y - marginy - self.viewport_padding_8
			self.changed = true
		elseif self.my + self.viewport.mheight - marginy - self.viewport_padding_2 <= y then
			self.my = y - self.viewport.mheight + marginy + self.viewport_padding_2
			self.changed = true
		end
	end
--[[
	if self.mx + marginx >= x or self.mx + self.viewport.mwidth - marginx <= x then
		self.mx = x - math.floor(self.viewport.mwidth / 2)
		self.changed = true
	end
	if self.my + marginy >= y or self.my + self.viewport.mheight - marginy <= y then
		self.my = y - math.floor(self.viewport.mheight / 2)
		self.changed = true
	end
]]
	self:checkMapViewBounded()
	return self.mx - omx, self.my - omy
end

--- Checks the map is bound to the screen (no "empty space" if the map is big enough)
function _M:checkMapViewBounded()
	if self.mx < - self.viewport_padding_4 then self.mx = - self.viewport_padding_4 self.changed = true end
	if self.my < - self.viewport_padding_8 then self.my = - self.viewport_padding_8 self.changed = true end
	if self.mx > self.w - self.viewport.mwidth + self.viewport_padding_6 then self.mx = self.w - self.viewport.mwidth + self.viewport_padding_6 self.changed = true end
	if self.my > self.h - self.viewport.mheight + self.viewport_padding_2 then self.my = self.h - self.viewport.mheight + self.viewport_padding_2 self.changed = true end

	-- Center if smaller than map viewport
	local centered = false
	if self.w + self.viewport_padding_4 + self.viewport_padding_6 < self.viewport.mwidth then self.mx = math.floor((self.w - self.viewport.mwidth) / 2) centered = true self.changed = true end
	if self.h + self.viewport_padding_8 + self.viewport_padding_2 < self.viewport.mheight then self.my = math.floor((self.h - self.viewport.mheight) / 2) centered = true self.changed = true end

	--   self._map:setScroll(self.mx, self.my, centered and 0 or self.smooth_scroll)
	self._map:setScroll(self.mx, self.my, self.smooth_scroll)
end

--- Scrolls the map in the given direction
function _M:scrollDir(dir)
	self.changed = true
	self.mx, self.my = util.coordAddDir(self.mx, self.my, dir)
	self.mx = util.bound(self.mx, 0, self.w - self.viewport.mwidth)
	self.my = util.bound(self.my, 0, self.h - self.viewport.mheight)
	self:checkMapViewBounded()
end

--- Gets the tile under the mouse
function _M:getMouseTile(mx, my)
--	if mx < self.display_x or my < self.display_y or mx >= self.display_x + self.viewport.width or my >= self.display_y + self.viewport.height then return end
	local ztw, zth = self:getZoomedTileSize()
	local tmx = math.floor((mx - self.display_x) / ztw) + self.mx
	local tmy = math.floor((my - self.display_y) / zth - util.hexOffset(tmx)) + self.my
	return tmx, tmy
end

--- Get the screen position corresponding to a tile
-- @param tx tile x position
-- @param tx tile y position
-- @param center true to return the center of the tile instead of the top/left corner
function _M:getTileToScreen(tx, ty, center)
	if not tx or not ty then return nil, nil end
	local hex_off = util.hexOffset(tx)
	if center then tx = tx + 0.5 ty = ty + 0.5 end
	local ztw, zth = self:getZoomedTileSize()
	local x = (tx - self.mx) * ztw + self.display_x
	local y = (ty - self.my + hex_off) * zth + self.display_y
	return x, y
end

--- Get the displayed screen position corresponding to a tile, including active smooth scroll offset
function _M:getDisplayedTileToScreen(tx, ty, center)
	local x, y = self:getTileToScreen(tx, ty, center)
	if not x or not y then return nil, nil end
	local sx, sy = 0, 0
	if self._map and self._map.getScroll then
		sx, sy = self._map:getScroll()
	end
	return x + (sx or 0), y + (sy or 0)
end

--- Get the tile under screen coordinates (mx, my), accounting for active smooth scroll offset
function _M:getDisplayedMouseTile(mx, my)
	local sx, sy = 0, 0
	if self._map and self._map.getScroll then
		sx, sy = self._map:getScroll()
	end
	return self:getMouseTile(mx - (sx or 0), my - (sy or 0))
end

--- Checks the given coords to see if they are in bound
function _M:isBound(x, y)
	if not x or not y or x < 0 or x >= self.w or y < 0 or y >= self.h then return false end
	return true
end

--- Checks the given coords to see if they are displayed on screen
function _M:isOnScreen(x, y)
	if x >= self.mx and x < self.mx + self.viewport.mwidth and y >= self.my and y < self.my + self.viewport.mheight then
		return true
	end
	return false
end

--- Get the screen offset where to start drawing (upper corner)
function _M:getScreenUpperCorner()
	local sx, sy = self._map:getScroll()
	local ztw, zth = self:getZoomedTileSize()
	local x = -self.mx * ztw + self.display_x + sx
	local y = -self.my * zth + self.display_y + sy
	return x, y
end

--- Import a map into the current one
-- @param map the map to import
-- @param dx coordinate where to import it in the current map
-- @param dy coordinate where to import it in the current map
-- @param sx coordinate where to start importing the map, defaults to 0
-- @param sy coordinate where to start importing the map, defaults to 0
-- @param sw size of the imported map to get, defaults to map size
-- @param sh size of the imported map to get, defaults to map size
function _M:import(map, dx, dy, sx, sy, sw, sh)
	sx = sx or 0
	sy = sy or 0
	sw = sw or map.w
	sh = sh or map.h
	-- import
	for i = sx, sx + sw - 1 do for j = sy, sy + sh - 1 do
		local x, y = dx + i, dy + j

		self.attrs[x + y * self.w] = map.attrs[i + j * map.w]
		self.map[x + y * self.w] = map.map[i + j * map.w]
		for z, e in pairs(self.map[x + y * self.w]) do
			if e.move then
				e.x = nil e.y = nil e:move(x, y, true)
			end
		end

		if self.room_map then
			self.room_map[x] = self.room_map[x] or {}
			self.room_map[x][y] = map.room_map[i][j]
		end
		self.remembers(x, y, map.remembers(i, j))
		self.seens(x, y, map.seens(i, j))
		self.lites(x, y, map.lites(i, j))

		self:updateMap(x, y)
	end end
	-- update the rooms list if needed
	if self.room_map and map.room_map then
		for i, room in ipairs(map.room_map.rooms) do
			room.x, room.y, room.cx, room.cy = room.x + dx, room.y + dy, room.cx + dx, room.cy + dy
			self.room_map.rooms[#self.room_map.rooms+1] = room
		end
		table.append(self.room_map.rooms_failed, map.room_map.rooms_failed)
	end
	self.changed = true
end

--- Import a map into the current one as an overlay, only replacing defined entities
-- @param map the map to import
-- @param dx coordinate where to import it in the current map
-- @param dy coordinate where to import it in the current map
-- @param sx coordinate where to start importing the map, defaults to 0
-- @param sy coordinate where to start importing the map, defaults to 0
-- @param sw size of the imported map to get, defaults to map size
-- @param sh size of the imported map to get, defaults to map size
function _M:overlay(map, dx, dy, sx, sy, sw, sh)
	sx = sx or 0
	sy = sy or 0
	sw = sw or map.w
	sh = sh or map.h
	-- overlay
	for i = sx, sx + sw - 1 do for j = sy, sy + sh - 1 do
		local x, y = dx + i, dy + j

		if map.attrs[i + j * map.w] then
			self.attrs[x + y * self.w] = self.attrs[x + y * self.w] or {}
			table.merge(self.attrs[x + y * self.w], map.attrs[i + j * map.w] or {})
		end
		for z, e in pairs(map.map[i + j * map.w] or {}) do
			self.map[x + y * self.w][z] = map.map[i + j * map.w][z]
			if e.move then
				e.x = nil e.y = nil e:move(x, y, true)
			end
		end

		if self.room_map then
			self.room_map[x] = self.room_map[x] or {}
			table.merge(self.room_map[x][y], map.room_map[i][j] or {})
		end
		self.remembers(x, y, map.remembers(i, j))
		self.seens(x, y, map.seens(i, j))
		self.lites(x, y, map.lites(i, j))

		self:updateMap(x, y)
	end end
	-- update the rooms list if needed
	if self.room_map and map.room_map then
		for i, room in ipairs(map.room_map.rooms) do
			room.x, room.y, room.cx, room.cy = room.x + dx, room.y + dy, room.cx + dx, room.cy + dy
			self.room_map.rooms[#self.room_map.rooms+1] = room
		end
		table.append(self.room_map.rooms_failed, map.room_map.rooms_failed)
	end

	self.changed = true
end

--- Adds a zone (temporary) effect
-- @param src the source actor
-- @param x the epicenter coords
-- @param y the epicenter coords
-- @param duration the number of turns to persist
-- @param damtype the DamageType to apply
-- @param dam the amount of damage
-- @param radius the radius of the effect
-- @param dir the numpad direction of the effect, 5 for a ball effect
-- @param angle the angle of the effect
-- @param overlay either a simple display entity to draw upon the map or a Particle class
-- @param update_fct optional function that will be called each time the effect is updated with the effect itself as parameter. Use it to change radius, move around ....
-- @param selffire percent chance to damage the source actor (default 100)
-- @param friendlyfire percent chance to damage friendly actors (default 100)
function _M:addEffect(src, x, y, duration, damtype, dam, radius, dir, angle, overlay, update_fct, selffire, friendlyfire)
	if selffire == nil then selffire = true end
	if friendlyfire == nil then friendlyfire = true end

	local grids

	-- Custom grids
	if type(angle) == "table" then
		grids = angle
		angle = nil
	-- Handle any angle
	elseif type(dir) == "table" then
		grids = core.fov.beam_any_angle_grids(x, y, radius, angle, dir.source_x or src.x or x, dir.source_y or src.y or y, dir.delta_x, dir.delta_y, true)
	-- Handle balls
	elseif dir == 5 then
		grids = core.fov.circle_grids(x, y, radius, true)
	-- Handle beams
	else
		grids = core.fov.beam_grids(x, y, radius, dir, angle, true)
	end

	local e = {
		__ATOMIC = true,
		src=src, x=x, y=y, duration=duration, damtype=damtype, dam=dam, radius=radius, dir=dir, angle=angle,
		overlay=overlay and (overlay.__ATOMIC or overlay.__CLASSNAME) and overlay,
		grids = grids,
		_grids_gen = 1,
		update_fct=update_fct, selffire=selffire, friendlyfire=friendlyfire,
	}

	local overlay_particle = nil
	if overlay and not overlay.__ATOMIC and not overlay.__CLASSNAME then
		overlay_particle = overlay
	elseif overlay then
		if overlay.overlay_particle then overlay_particle = overlay.overlay_particle end
	end

	while overlay_particle do
		e.particles = e.particles or {}
		if overlay_particle.stack then
			for _, def in ipairs(overlay_particle.stack) do
				e.particles[#e.particles+1] = self:particleEmitter(x, y, 1, def.type, def.args, def.shader, def.zdepth)
				e.particles[#e.particles].__map_effect = e
			end
			e.particles_only_one = true
		elseif overlay_particle.only_one then
			e.particles[#e.particles+1] = self:particleEmitter(x, y, 1, overlay_particle.type, overlay_particle.args, overlay_particle.shader, overlay_particle.zdepth)
			e.particles[#e.particles].__map_effect = e
			e.particles_only_one = true
		else
			e.fake_overlay = overlay_particle
			for lx, ys in pairs(grids) do
				for ly, _ in pairs(ys) do
					e.particles[#e.particles+1] = self:particleEmitter(lx, ly, 1, overlay_particle.type, overlay_particle.args, overlay_particle.shader, overlay_particle.zdepth)
					e.particles[#e.particles].__map_effect = e
				end
			end
		end
		overlay_particle = overlay_particle.overlay_particle
	end
	-- If nothing set, display on the last z-layer
	if e.overlay and not e.overlay.zdepth then e.overlay.zdepth = self.zdepth - 1 end

	table.insert(self.effects, e)
	if e.overlay then
		self.z_effects[e.overlay.zdepth][e] = true
		self:syncZCallback(e.overlay.zdepth)
	end

	self.changed = true
	return e
end

--- Marks a map effect's grid visibility cache dirty after external mutations to e.grids.
function _M:invalidateEffectVisibility(e)
	if type(e) == "table" then
		e._grids_gen = (e._grids_gen or 0) + 1
	end
end

-- ElectronicRU: I have no idea why rendering an empty FBO when map seens is empty causes so much distress to CPU. But for now let's maybe just no do it.
-- This serves two important purposes, the first is to show particles that are only_one, the second is to fix the pesky bug described above.
function _M:calcEffectVisibility(z)
	local z_effs = self.z_effects[z]
	if not z_effs or not _G.next(z_effs) then return end
	local seens_gen = self._seens_gen or 0
	local seens = self.seens
	for e, _ in pairs(z_effs) do
		local grids_gen = e._grids_gen or 0
		if not (e._seen_gen == seens_gen and e._seen_grids_gen == grids_gen and e._seen_grids_ref == e.grids and e.seen_grids) then
			local seen_grids = e.seen_grids
			if not seen_grids then
				seen_grids = {}
				e.seen_grids = seen_grids
			else
				for lx, col in pairs(seen_grids) do
					if e.grids[lx] then
						for ly, _ in pairs(col) do col[ly] = nil end
					else
						seen_grids[lx] = nil
					end
				end
			end
			local any_seen = false
			for lx, ys in pairs(e.grids) do
				local col = seen_grids[lx]
				local col_has = false
				for ly, _ in pairs(ys) do
					local sv = seens(lx, ly)
					if sv then
						if not col then
							col = {}
							seen_grids[lx] = col
						end
						col[ly] = sv
						col_has = true
					end
				end
				if col_has then
					any_seen = true
				elseif col then
					seen_grids[lx] = nil
				end
			end
			e.seen = any_seen
			e._seen_gen = seens_gen
			e._seen_grids_gen = grids_gen
			e._seen_grids_ref = e.grids
		end
	end
end

--- Display the overlay effects, called by self:display()
function _M:displayEffects(z, prevfbo, nb_keyframes)
	local z_effs = self.z_effects[z]
	local sx, sy = self._map:getScroll()
	local ztw, zth = self:getZoomedTileSize()
	for e, _ in _G.pairs(z_effs) do
		-- Dont bother with obviously out of screen stuff or invisible stuff
		if e.seen and e.overlay and e.overlay.zdepth == z and e.x + e.radius >= self.mx and e.x - e.radius < self.mx + self.viewport.mwidth and e.y + e.radius >= self.my and e.y - e.radius < self.my + self.viewport.mheight then
			local s = self.tilesEffects:get(e.overlay.display, e.overlay.color_r, e.overlay.color_g, e.overlay.color_b, e.overlay.color_br, e.overlay.color_bg, e.overlay.color_bb, e.overlay.image, e.overlay.alpha)

			-- If we dont have a special fbo/shader or no shader image to use, just display with simple quads
			if not self.fbo or not e.overlay.effect_shader then
				-- Now display each grids
				for lx, ys in pairs(e.seen_grids) do
					for ly, _ in pairs(ys) do
						s:toScreen(self.display_x + sx + (lx - self.mx) * ztw, self.display_y + sy + (ly - self.my) * zth, ztw, zth)
					end
				end
			-- We have a fbo/shader pair, so we display everything inside it and apply the shader to get nice borders and such
			else
				if not e.overlay.effect_shader_tex then
					e.overlay.effect_shader_tex = {}
					if type(e.overlay.effect_shader) == "table" then
						for i = 1, #e.overlay.effect_shader do
							e.overlay.effect_shader_tex[i] = Tiles:loadImage(e.overlay.effect_shader[i]):glTexture()
						end
						e.overlay.effect_shader_tex.cur = 1
						e.overlay.effect_shader_tex.cnt = 0
						e.overlay.effect_shader_tex.max = e.overlay.effect_shader.max
					else
						e.overlay.effect_shader_tex[1] = Tiles:loadImage(e.overlay.effect_shader):glTexture()
						e.overlay.effect_shader_tex.cur = 1
						e.overlay.effect_shader_tex.cnt = 0
						e.overlay.effect_shader_tex.max = 1
					end
				end

				self.fbo:use(true, 0, 0, 0, 0)
				-- Now display each grids
				for lx, ys in pairs(e.seen_grids) do
					for ly, _ in pairs(ys) do
						s:toScreen((lx - self.mx) * ztw, (ly - self.my) * zth, ztw, zth)
					end
				end
				self.fbo:use(false, prevfbo)
				e.overlay.effect_shader_tex[e.overlay.effect_shader_tex.cur]:bind(1, false)
				local fbo_sx = self._fbo_scale_x or 1
				local fbo_sy = self._fbo_scale_y or 1
				self.fbo_shader.shad:use(true)
				self.fbo_shader.shad:uniTileSize(ztw * fbo_sx, zth * fbo_sy)
				self.fbo_shader.shad:uniScrollOffset(0, 0)
				self.fbo:toScreen(self.display_x + sx, self.display_y + sy, self.viewport.width, self.viewport.height, self.fbo_shader.shad, 1, 1, 1, 1, true)
				self.fbo_shader.shad:use(false)

				e.overlay.effect_shader_tex.cnt = e.overlay.effect_shader_tex.cnt + nb_keyframes
				if e.overlay.effect_shader_tex.cnt >= e.overlay.effect_shader_tex.max then
					e.overlay.effect_shader_tex.cnt = e.overlay.effect_shader_tex.cnt - e.overlay.effect_shader_tex.max
					e.overlay.effect_shader_tex.cur = util.boundWrap(e.overlay.effect_shader_tex.cur + 1, 1, #e.overlay.effect_shader_tex)
				end
			end
		end
	end
end

--- Process the overlay effects, call it from your tick function
-- @param update_shape_only if true no damage is projected, no duration changes
function _M:processEffects(update_shape_only)
	local todel
	for i, e in ipairs(self.effects) do
		-- Run damage and decrease duration only on certain ticks
		if not update_shape_only and e.duration > 0 then
			for lx, ys in pairs(e.grids) do
				for ly, _ in pairs(ys) do
					local act = game.level.map(lx, ly, engine.Map.ACTOR)
					if act and act == e.src and not ((type(e.selffire) == "number" and rng.percent(e.selffire)) or (type(e.selffire) ~= "number" and e.selffire)) then
					elseif act and e.src and e.src.reactionToward and (e.src:reactionToward(act) >= 0) and not ((type(e.friendlyfire) == "number" and rng.percent(e.friendlyfire)) or (type(e.friendlyfire) ~= "number" and e.friendlyfire)) then
					-- Otherwise hit
					else
						e.src.__project_source = e -- intermediate projector source
						DamageType:get(e.damtype).projector(e.src, lx, ly, e.damtype, e.dam)
						e.src.__project_source = nil
					end
				end
			end

			e.duration = e.duration - 1
		end

		if e.duration <= 0 then
			todel = todel or {}
			table.insert(todel, i)
		elseif e.update_fct then
			-- Custom updates share a mutable removal queue, even on visual ticks.
			todel = todel or {}
			local changed_shape = e:update_fct(update_shape_only, todel, i)
			-- Always bump _grids_gen after custom update_fct in case it mutated e.grids in place.
			e._grids_gen = (e._grids_gen or 0) + 1
			if changed_shape then
				if type(dir) == "table" then e.grids = core.fov.beam_any_angle_grids(e.x, e.y, e.radius, e.angle, e.dir.source_x or e.src.x or e.x, e.dir.source_y or e.src.y or e.y, e.dir.delta_x, e.dir.delta_y, true)
				elseif e.dir == 5 then e.grids = core.fov.circle_grids(e.x, e.y, e.radius, true)
				else e.grids = core.fov.beam_grids(e.x, e.y, e.radius, e.dir, e.angle, true) end
				if e.particles then
					if e.particles_only_one then
						for i, p in ipairs(e.particles) do
							p:shiftCustom(self.tile_w * (p.x - e.x), self.tile_h * (p.y - e.y))
							p.x = e.x
							p.y = e.y
						end
					else
						for j, ps in ipairs(e.particles) do self:removeParticleEmitter(ps) end
						e.particles = {}
						for lx, ys in pairs(e.grids) do
							for ly, _ in pairs(ys) do
								e.particles[#e.particles+1] = self:particleEmitter(lx, ly, 1, e.fake_overlay.type, e.fake_overlay.args, nil, e.zdepth)
								e.particles[#e.particles].__map_effect = e
							end
						end
					end
				end
			end
		end
	end

	if not todel or #todel == 0 then return end
	table.sort(todel)
	for i = #todel, 1, -1 do
		local e = table.remove(self.effects, todel[i])
		if e.particles then
			for j, ps in ipairs(e.particles) do self:removeParticleEmitter(ps) end
		end
		if e.overlay then
			self.z_effects[e.overlay.zdepth][e] = nil
			self:syncZCallback(e.overlay.zdepth)
		end
	end
end

function _M:removeEffect(e)
	if e.particles then
		for j, ps in ipairs(e.particles) do self:removeParticleEmitter(ps) end
	end
	if e.overlay then
		self.z_effects[e.overlay.zdepth][e] = nil
		self:syncZCallback(e.overlay.zdepth)
	end
	for i, ee in ipairs(self.effects) do if ee == e then
		table.remove(self.effects, i)
		break
	end end
end

--- Returns the first effect matching the given damage type, if any
function _M:hasEffectType(x, y, type)
	for i, e in ipairs(self.effects) do
		if e.damtype == type and e.grids[x] and e.grids[x][y] then return e end
	end
end

-------------------------------------------------------------
-------------------------------------------------------------
-- Object functions
-------------------------------------------------------------
-------------------------------------------------------------
function _M:addObject(x, y, o)
	local i = self.OBJECT
	-- Find the first "hole"
	while self(x, y, i) do i = i + 1 end
	-- Fill it
	self(x, y, i, o)
	return true, i - self.OBJECT + 1
end

function _M:getObject(x, y, i)
	-- Compute the map stack position
	i = i - 1 + self.OBJECT
	return self(x, y, i)
end

function _M:getObjectTotal(x, y)
	-- Compute the map stack position
	local i = 1
	while self:getObject(x, y, i) do i = i + 1 end
	return i - 1
end

function _M:findObject(x, y, o)
	-- Compute the map stack position
	local i = 1
	while true do
		local oo = self:getObject(x, y, i)
		if not oo then break end
		if oo == o then return i end
		i = i + 1
	end
	return nil
end

function _M:removeObject(x, y, i)
	-- Compute the map stack position
	i = i - 1 + self.OBJECT
	if not self(x, y, i) then return false end
	-- Remove it
	self:remove(x, y, i)

	i = i + 1
	while self(x, y, i) do
		self(x, y, i - 1, self:remove(x, y, i))
		i = i + 1
	end

	return true
end

-------------------------------------------------------------
-------------------------------------------------------------
-- Particle projector
-------------------------------------------------------------
-------------------------------------------------------------

local HIT_WARNING_INTERVAL_MS = 500
local HIT_WARNING_TICK_PERIOD = 4294967296
local last_hit_warning = setmetatable({}, {__mode = "k"})

--- Add a new particle emitter
function _M:particleEmitter(x, y, radius, def, args, shader, zdepth)
	if def == "hit_warning" then
		local clock = core and core.game and core.game.getTime
		if type(clock) == "function" then
			local now = clock()
			if type(now) == "number" and now >= 0 and now < HIT_WARNING_TICK_PERIOD then
				local last = last_hit_warning[self]
				if last and (now - last) % HIT_WARNING_TICK_PERIOD < HIT_WARNING_INTERVAL_MS then
					return
				end
				last_hit_warning[self] = now
			end
		end
	end
	local e = Particles.new(def, radius, args, shader)
	e.x = x
	e.y = y
	e.zdepth = zdepth

	self.particles[#self.particles+1] = e
	if not e.zdepth then e.zdepth = self.zdepth - 1 end
	self.z_particles[e.zdepth][e] = true
	self:syncZCallback(e.zdepth)
	return e
end

--- Adds an existing particle emitter to the map
function _M:addParticleEmitter(e, x, y)
	for _, ea in ipairs(self.particles) do if ea==e then return false end end
	if x and y then e.x, e.y = x, y end
	self.particles[#self.particles+1] = e
	if not e.zdepth then e.zdepth = self.zdepth - 1 end
	self.z_particles[e.zdepth][e] = true
	self:syncZCallback(e.zdepth)
	return e
end

--- Removes a particle emitter from the map
function _M:removeParticleEmitter(e)
	for i = 1, #self.particles do if self.particles[i] == e then
		table.insert(self.particles_todel, i)
		return true
	end end
	return false
end

--- Now remove all t he ones registered for removal
function _M:removeParticleEmitters()
	if #self.particles_todel == 0 then return end
	table.sort(self.particles_todel)

	for i = #self.particles_todel, 1, -1 do
		local e = table.remove(self.particles, self.particles_todel[i])
		if e then
			self.z_particles[e.zdepth][e] = nil
			self:syncZCallback(e.zdepth)

			if e.on_remove then e:on_remove() end
			e.dead = true
		end
	end
	self.particles_todel = {}
end

--- Display the particle emitters, called by self:display()
function _M:displayParticles(z, nb_keyframes)
	local z_list = self.z_particles[z]
	if not z_list or not _G.next(z_list) then return end

	nb_keyframes = nb_keyframes or 1
	local dx, dy = self.display_x, self.display_y
	local ztw, zth = self:getZoomedTileSize()
	local eff_zoom = (isFiniteNumber(self.zoom) and self.zoom > 0) and self.zoom or 1
	local mx, my = self.mx, self.my
	local mx_end = mx + self.viewport.mwidth
	local my_end = my + self.viewport.mheight
	local scroll_x, scroll_y = self._map:getScroll()
	local scroll_adx, scroll_ady = -scroll_x / ztw, -scroll_y / zth
	local seens = self.seens
	local map_grid = self.map
	local map_w = self.w

	for e, _ in pairs(z_list) do
		if e.ps then
			local ex, ey = e.x, e.y
			if not (ex and ey) then
				self:removeParticleEmitter(e)
			else
				local r = e.radius
				local in_view = (ex + r >= mx) and (ex - r < mx_end) and (ey + r >= my) and (ey - r < my_end)
				local should_draw = in_view
				if nb_keyframes ~= 0 then
					local alive = e.ps:isAlive()
					if not alive then
						self:removeParticleEmitter(e)
						should_draw = false
					end
				end

				if should_draw then
					local show_particle = (seens(ex, ey) or e.always_visible)
					if not show_particle and e.__map_effect then
						local me = e.__map_effect
						if me.particles_only_one and me.seen then
							show_particle = true
						end
					end
					-- particles_to_screen returns immediately with zero side effects when show == false.
					if show_particle then
						local adx, ady
						local _mo = e._mo
						if not _mo then
							local cell = map_grid[ex + ey * map_w]
							_mo = cell and cell[TERRAIN] and cell[TERRAIN]._mo
						end
						if _mo then
							adx, ady = _mo:getMoveAnim(self._map, ex, ey)
						else
							adx, ady = scroll_adx, scroll_ady
						end
						e.ps:toScreen(dx + (adx + ex - mx + 0.5) * ztw, dy + (ady + ey - my + 0.5 + util.hexOffset(ex)) * zth, true, eff_zoom)
					end
				end
			end
		end
	end
end

-- Returns the compass direction from a vector
-- dx, dy = x change (+ is east), y change (+ is south)
-- I18N-TODO: It should be done with I18n support version
function _M:compassDirection(dx, dy)
	local dir = ""
	if dx == 0 and dy == 0 then
		return nil
	else
		local dydx, dxdy = dy/math.abs(dx), dx/math.abs(dy)
		if dydx <= -0.5 then dir = "north" elseif dydx >= 0.5 then dir="south" end
		if dxdy < -0.5 then dir = dir.."west"
		elseif dxdy > 0.5 then dir = dir.."east" end
	end
	return _t(dir)
end
-------------------------------------------------------------
-------------------------------------------------------------
-- Emotes
-------------------------------------------------------------
-------------------------------------------------------------

--- Adds an existing emote to the map
function _M:addEmote(e)
	if self.emotes[e] then return false end
	self.emotes[e] = true
	print("[EMOTE] added", e.text, e.x, e.y)
	return e
end

--- Removes an emote from the map
function _M:removeEmote(e)
	if not self.emotes[e] then return false end
	self.emotes[e] = nil
	return true
end

--- Display the emotes, called by self:display()
function _M:displayEmotes(nb_keyframes)
	if not next(self.emotes) then return end
	local del = {}
	local e = next(self.emotes)
	local sx, sy = self._map:getScroll()
	while e do
		-- Dont bother with obviously out of screen stuff
		if e.x >= self.mx and e.x < self.mx + self.viewport.mwidth and e.y >= self.my and e.y < self.my + self.viewport.mheight and self.seens(e.x, e.y) then
			e:display(self.display_x + sx + (e.x - self.mx + 0.5) * self.tile_w * self.zoom, self.display_y + sy + (e.y - self.my - 0.9) * self.tile_h * self.zoom)
		end

		for i = 1, nb_keyframes do
			if e:update() then
				del[#del+1] = e
				e.dead = true
				break
			end
		end

		e = next(self.emotes, e)
	end
	for i = 1, #del do self.emotes[del[i]] = nil end
end

stockZ, stockVisibility = _M.zDisplay, _M.calcEffectVisibility
stockParticles, stockEffects = _M.displayParticles, _M.displayEffects
