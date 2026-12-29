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
-- Modified 2026-12-18: bounded bytecode cache for particle script loadfile
-- adapted from Faster ToME4 v0.2.13 (Yutio888, GPL-3.0-or-later).

require "engine.class"
local Tiles = require "engine.Tiles"

--- Handles a particles system
-- Used by engine.Map
-- @classmod engine.Particles
module(..., package.seeall, class.make)

local __particles_gl = {}
setmetatable(__particles_gl, {__mode="v"})

--- Make a particle emitter
function _M:init(def, radius, args, shader)
	self.args = args or {}
	self.def = def
	self.radius = radius or 1
	self.shader = shader

	self:loaded()
end

--- Serialization
function _M:save()
	return class.save(self, {
		ps = true,
		gl_texture = true,
		_shader = true,
	})
end

function _M:cloned()
	self.ps = nil
	self.subps = nil
	self._loaded_tile_w = nil
	self._loaded_tile_h = nil
	self:loaded()
end

local particle_code_cache, particle_code_order, particle_code_slot = {}, {}, 1
local PARTICLE_CODE_CACHE_LIMIT = 256

local function cachedLoadfile(path)
	if (config and config.settings and config.settings.cheat) or type(path) ~= "string" then
		particle_code_cache, particle_code_order, particle_code_slot = {}, {}, 1
		return loadfile(path)
	end
	local entry = particle_code_cache[path]
	if entry then
		if entry.in_use then
			return loadfile(path)
		end
		if entry.fn then
			return entry.fn, nil, entry.env, entry
		end
		local f, err = loadstring(entry.code, "@" .. path)
		if f then
			setfenv(f, entry.env)
			return f
		end
		particle_code_cache[path] = nil
	end
	local f, err = loadfile(path)
	if type(f) == "function" then
		if not debug.getupvalue(f, 1) then
			if particle_code_order[particle_code_slot] then
				particle_code_cache[particle_code_order[particle_code_slot]] = nil
			end
			local env = getfenv(f)
			entry = {fn = f, env = env}
			particle_code_cache[path] = entry
			particle_code_order[particle_code_slot] = path
			particle_code_slot = particle_code_slot % PARTICLE_CODE_CACHE_LIMIT + 1
			return f, nil, env, entry
		end
	end
	return f, err
end

local function getEffectiveParticlesDensity()
	local user_density = (type(config) == "table" and type(config.settings) == "table" and config.settings.particles_density) or 100
	if user_density <= 0 then
		return user_density
	end
	if not (util and util.isMobileUI and util.isMobileUI()) then
		return user_density
	end
	local map_particles = game and game.level and game.level.map and game.level.map.particles
	if type(map_particles) == "table" then
		local active = #map_particles
		if active > 220 then
			return math.min(user_density, math.max(20, math.floor(user_density * 0.35)))
		elseif active > 120 then
			return math.min(user_density, math.max(20, math.floor(user_density * 0.5)))
		end
	end
	return user_density
end

function _M:loaded()
	local tw = engine and engine.Map and engine.Map.tile_w
	local th = engine and engine.Map and engine.Map.tile_h
	if self.ps then
		if self._loaded_tile_w == tw and self._loaded_tile_h == th then
			return
		end
		self:dieDisplay()
	end
	if not self.args then self.args = {} end
	local base_size = nil
	local gl = nil
	local islast = false
	local sub_particle = self.args.sub_particle
	local sub_particle_args = self.args.sub_particle_args
	if type(self.def) == "string" then	
		local path = "/data/gfx/particles/"..self.def..".lua"
		if not config.settings.cheat and not particle_code_cache[path] and not fs.exists(path) then
			print("[PARTICLES] system"..self.def.." does not exist, replacing with dummy")
			self.def = "dummy"
			path = "/data/gfx/particles/dummy.lua"
		end
		
		local f, err, restore_env, cache_entry = cachedLoadfile(path)
		if not f and err then error(err) end
		local t = self.args or {}
		local _
		if cache_entry then cache_entry.in_use = true end
		setfenv(f, setmetatable(t, {__index=_G}))
		local ok, r1, _, _, r4 = pcall(f)
		setmetatable(t, nil)
		if restore_env then setfenv(f, restore_env) end
		if cache_entry then cache_entry.in_use = nil end
		if not ok then error(r1, 0) end
		gl = r4

		if t.use_shader then self.shader = t.use_shader end
		if t.alterscreen then islast = true end
		if t.toback then self.toback = true end
		if t.sub_particle then sub_particle = t.sub_particle end
		if t.sub_particle_args then sub_particle_args = t.sub_particle_args end
		if t.can_shift then self.can_shift = true end
	else
		if not config.settings.cheat then
			print("[PARTICLES] unsupported particle type: "..type(self.def).."; replacing with dummy")
			self.def = "dummy"
			return self:loaded()
		else
			error("unsupported particle type: "..type(self.def))
		end
	end

	gl = gl or "particle"
	local tiles = (engine.Map and engine.Map.tiles) or Tiles
	local pfx = tiles.prefix or "/data/gfx/"
	local cache_key = pfx..gl
	if not __particles_gl[cache_key] then
		local s = nil
		if pfx == Tiles.OPEN_ART_PREFIX then
			-- Keep the original prefix so Tiles can enforce pack-only lookup.
			s = tiles:loadImage(gl..".png", "particle")
		else
			if pfx ~= "/data/gfx/" then s = core.display.loadImage(pfx..gl..".png") end
			if not s then s = core.display.loadImage("/data/gfx/"..gl..".png") end
		end
		if s then __particles_gl[cache_key] = s:glTexture() end
	end
	if not __particles_gl[cache_key] then __particles_gl[cache_key] = core.display.loadImage("/data/gfx/particle.png"):glTexture() end
	gl = __particles_gl[cache_key]

	-- Zoom accordingly
	self.base_size = base_size
	self:updateZoom()

	-- Serialize arguments for passing into the particles threads
	local args = table.serialize(self.args or {}, nil, true)
	args = args.."tile_w="..engine.Map.tile_w.."\ntile_h="..engine.Map.tile_h

	self.update = fct

	local sha = nil
	if self.shader then
		if not self._shader then
			local Shader = require 'engine.Shader'
			self._shader = Shader.new(self.shader.type, self.shader)
		end

		sha = self._shader.shad
	end

	self.ps = core.particles.newEmitter("/data/gfx/particles/"..self.def..".lua", args, self.zoom, getEffectiveParticlesDensity(), gl, sha, islast)
	self.gl_texture = gl
	self._loaded_tile_w = engine and engine.Map and engine.Map.tile_w
	self._loaded_tile_h = engine and engine.Map and engine.Map.tile_h

	if sub_particle then
		self:setSub(sub_particle, 1, sub_particle_args)
	end
end

function _M:setSub(def, radius, args, shader)
	self.subps = _M.new(def, radius, args, shader)
	self.ps:setSub(self.subps.ps)
end

function _M:updateZoom()
	self.zoom = self.zoom or 1
	if self.base_size then
		self.zoom = ((engine.Map.tile_w + engine.Map.tile_h) / 2) / self.base_size
	end
end

function _M:checkDisplay()
	if self.ps then return end
	self:loaded()
end

function _M:dieDisplay()
	if not self.ps then return end
	self.ps:die()
	self.ps = nil
end

function _M:shift(map, mo)
	if not self.can_shift then return end

	local adx, ady = mo:getWorldPos()
	if self._adx then
		self.ps:shift(self._adx - adx, self._ady - ady)
	end					
	self._adx, self._ady = adx, ady
end

function _M:shiftCustom(dx, dy)
	if not self.can_shift then return end

	self.ps:shift(dx, dy)
end
