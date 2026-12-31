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

require "engine.class"

--- Handles tiles
-- Used by engine.Map to reduce processing needed. Module authors wont use it directly mostly.
-- @classmod engine.Tiles
module(..., package.seeall, class.make)

prefix = "/data/gfx/"
base_prefix = "/data/gfx/"
OPEN_ART_PREFIX = "/data/gfx/open_art/"
use_images = true
force_back_color = nil
sharp_scaling = nil

tilesets = {}
tilesets_texs = {}
function _M:loadTileset(file)
	if config.settings.disable_tilesets then return end
	if not fs.exists(file) then print("Tileset file "..file.." does not exists.") return end
	local f, err = loadfile(file)
	if err then error(err) end
	local env = {}
	local ts = {}
	setfenv(f, setmetatable(ts, {__index={_G=ts}}))
	local ok, err = pcall(f)
	if not ok then error(err) end
	if ts.__width > core.display.glMaxTextureSize() or ts.__height > core.display.glMaxTextureSize() then
		print("[TILESET] Refusing tileset "..file.." due to texture size "..ts.__width.."x"..ts.__height.." over max of "..core.display.glMaxTextureSize())
		return
	end
	for k, e in pairs(ts) do self.tilesets[k] = e end
end

local loadAliasTable
function _M:init(w, h, fontname, fontsize, texture, allow_backcolor)
	self.allow_backcolor = allow_backcolor
	self.texture = texture
	self.w, self.h = w, h
	self.font = core.display.newFont(fontname or "/data/font/DroidSansMono.ttf", fontsize or 14)
	self.repo = {}
	self.texture_store = {}
	self.terrainDisplay, self.actorImage = nil, nil
	if core.browser and self.prefix == OPEN_ART_PREFIX then
		local pack = loadAliasTable(self.prefix)
		if pack and pack.newTerrainDisplay then
			self.terrainDisplay = pack.newTerrainDisplay()
			self.actorImage = pack.actorImage
		end
	end
end

function concatPrefix(prefix, image_file)
	if image_file:sub(1, 1) == "/" then
		return image_file
	else
		return prefix..image_file
	end
end

function baseImageFile(image_file)
	local _, _, addon, rfile = image_file:find("^([^+]+)%+(.+)$")
	if addon and rfile then
		return "/data-"..addon.."/gfx/"..rfile
	else
		return concatPrefix(base_prefix, image_file)
	end
end

local alias_cache = {}
loadAliasTable = function(prefix)
	local cached = alias_cache[prefix]
	if cached ~= nil then return cached or nil end
	local path = prefix .. "aliases.lua"
	if fs.exists(path) then
		local f, err = loadfile(path)
		if f then
			local ok, res = pcall(f)
			if ok and type(res) == "table" then
				if core.browser and prefix == OPEN_ART_PREFIX and fs.exists(prefix.."terrain/amber/cedar.png") then
					local install = assert(loadfile(prefix.."amber.lua"))()
					res.newTerrainDisplay, res.actorImage = install(res.exact, prefix)
				end
				alias_cache[prefix] = res
				return res
			end
		end
	end
	alias_cache[prefix] = false
	return nil
end

local function resolvePrefixAlias(prefix, image)
	local tbl = loadAliasTable(prefix)
	if not tbl or type(image) ~= "string" then return nil end
	if tbl.exact and tbl.exact[image] then
		return concatPrefix(prefix, tbl.exact[image])
	end
	if tbl.patterns then
		for i = 1, #tbl.patterns do
			local rule = tbl.patterns[i]
			if image:find(rule[1]) then
				return concatPrefix(prefix, rule[2])
			end
		end
	end
	return nil
end

-- Explicit Shockbolt references and the replaced icon sets must stay in the
-- pack, even if aliases.lua is absent. Shared UI and addon paths keep their
-- usual base lookup.
local function packImage(prefix, image)
	if prefix == OPEN_ART_PREFIX then
		local rel = image:match("^/data/gfx/(.+)") or image
		local logical = rel:match("^shockbolt/+(.*)")
		if logical then return logical, true end
		if rel:find("^effects/") or rel:find("^talents/") or rel:find("^class%-icons/") then
			return rel, true
		end
	end
	return image, false
end

local function lookupPack(prefix, image, lookup)
	local result = lookup(concatPrefix(prefix, image))
	if result then return result end
	local aliased = resolvePrefixAlias(prefix, image)
	if aliased then return lookup(aliased) end
end

local miss_logged = {}
local function lookupImage(prefix, image, lookup, log_misses, usage)
	local logical, pack_only = packImage(prefix, image)
	-- Some modules use one path for both an inventory stack and a projectile.
	-- Resolve the particle variant before a direct hit on the inventory icon.
	if usage == "particle" then
		local aliases = loadAliasTable(prefix)
		local variants = aliases and aliases.particles
		logical = (variants and variants[logical]) or logical
	end
	local result = lookupPack(prefix, logical, lookup)
	if result then return result end
	if not pack_only and image:sub(1, 10) == "shockbolt/" and loadAliasTable(prefix) then
		result = lookupPack(prefix, image:sub(11), lookup)
		if result then return result end
	end
	if log_misses and (pack_only or loadAliasTable(prefix)) and not miss_logged[image] then
		miss_logged[image] = true
		print("[OPEN_ART MISS]", pack_only and "blocked base fallback:" or "falling back to base:", image)
	end
	if pack_only then return nil end
	-- ASCII maps still need icons in dialogs. The web build ships those
	-- under Open Art, as a fallback for incomplete local GFX packs too.
	-- Keep shared files first and leave add-on paths to their owner.
	if core.browser and (prefix == "/data/gfx/ascii/" or prefix == "/data/gfx/ascii_full/"
		or (core.browser.gfx and prefix == "/data/gfx/shockbolt/")) and not image:find("+", 1, true) then
		return lookup(baseImageFile(image)) or lookupImage(OPEN_ART_PREFIX, image, lookup, false, usage)
	end
	return lookup(baseImageFile(image))
end

function _M:hasImage(image)
	return not not lookupImage(self.prefix, image, fs.exists)
end

function _M:loadImage(image, usage)
	return lookupImage(self.prefix, image, core.display.loadImage, true, usage)
end

-- The 1.7.6 packer places terrain on a 68-pixel grid with four pixels
-- of empty space per 64-pixel cell. Preserve the exact UVs and scale.
local function padTerrain(sets, name, surface, w, h)
	local pad = core.browser and core.browser.padTile
	if not pad or not name:match("^/data/gfx/ts%-gfx%-terrain%d+%.png$") then return false end
	-- Validate the layout before touching any pixels. A densely packed
	-- replacement sheet may use the same name but have no gutters.
	local regions = {}
	for _, tile in pairs(sets) do
		if type(tile) == "table" and tile.set == name then
			if type(tile.x) ~= "number" or type(tile.y) ~= "number" or
				type(tile.w) ~= "number" or type(tile.h) ~= "number" then return false end
			-- The atlas stores normalized coordinates with six decimals.
			local x, y = math.floor(tile.x*w + 0.5), math.floor(tile.y*h + 0.5)
			if x % 68 ~= 0 or y % 68 ~= 0 or tile.w % 68 == 0 or tile.h % 68 == 0 then return false end
			regions[#regions + 1] = {x, y, tile.w, tile.h}
		end
	end
	for _, region in ipairs(regions) do pad(surface, unpack(region)) end
	return true
end

function _M:checkTileset(image, base)
	-- A base atlas hit would bypass both the direct replacement and its aliases.
	if self.prefix == OPEN_ART_PREFIX then
		if base then return end
		image = packImage(self.prefix, image)
	end
	local f
	if not base then f = concatPrefix(self.prefix, image)
	else f = baseImageFile(image) end
	if not self.tilesets[f] then
		if not base then return self:checkTileset(image, true) end
		return
	end
	local d = self.tilesets[f]
	print("Loading tile from tileset", f)
	local cache_key = d.set .. (self.sharp_scaling and ":sharp" or ":smooth")
	local tex = self.tilesets_texs[cache_key]
	if not tex then
		local surface, w, h = core.display.loadImage(d.set)
		if not surface then return end
		local clamp = padTerrain(self.tilesets, d.set, surface, w, h)
		tex = surface:glTexture(self.sharp_scaling, clamp)
		self.tilesets_texs[cache_key] = tex
		print("Loading tileset", d.set)
	end
	return tex, d.factorx, d.factory, d.x, d.y, d.w, d.h
end

function _M:get(char, fr, fg, fb, br, bg, bb, image, alpha, do_outline, allow_tileset, force_texture_repeat)
	if self.force_back_color then br, bg, bb, alpha = self.force_back_color.r, self.force_back_color.g, self.force_back_color.b, self.force_back_color.a end

	alpha = alpha or 0
	char = char or ''
	local dochar = char
	local fgidx = 65536 * fr + 256 * fg + fb
	local bgidx
	if br and bg and bb and br >= 0 and bg >= 0 and bb >= 0 then
		bgidx = 65536 * br + 256 * bg + bb
	else
		bgidx = "none"
	end

	if (self.use_images or not dochar) and image then char = image end

	if self.repo[char] and self.repo[char][fgidx] and self.repo[char][fgidx][bgidx] then
		local s = self.repo[char][fgidx][bgidx]
		return s[1], s[2], s[3], s[4], s[5], s[6], s[7]
	else
		local s, sw, sh, w, h
		local is_image = false
		if (self.use_images or not dochar) and image and #image > 4 then
			if allow_tileset and self.texture then
				local ts, fx, fy, tsx, tsy, tw, th = self:checkTileset(image)
				if ts then
					self.repo[char] = self.repo[char] or {}
					self.repo[char][fgidx] = self.repo[char][fgidx] or {}
					self.repo[char][fgidx][bgidx] = {ts, fx, fy, tw, th, tsx, tsy}
					return ts, fx, fy, tw, th, tsx, tsy
				end
			end
			print("Loading tile", image)
			s = self:loadImage(image)
			if s then is_image = true end
		end

		local pot_width = math.pow(2, math.ceil(math.log(self.w-0.1) / math.log(2.0)))
		local pot_height = math.pow(2, math.ceil(math.log(self.h-0.1) / math.log(2.0)))

		if not s then
			local w, h = self.font:size(dochar)
			if not self.allow_backcolor or br < 0 then br = nil end
			if not self.allow_backcolor or bg < 0 then bg = nil end
			if not self.allow_backcolor or bb < 0 then bb = nil end
			if not self.allow_backcolor then alpha = 0 end

			s = core.display.newTile(pot_width, pot_height, self.font, dochar, (pot_width - w) / 2, (pot_height - h) / 2, fr, fg, fb, br or 0, bg or 0, bb or 0, alpha, self.use_images)
		end

		if self.texture then
			w, h = s:getSize()
			s, sw, sh = s:glTexture(self.sharp_scaling, not force_texture_repeat)
			sw, sh = w / sw, h / sh
			if not is_image and do_outline then
				if type(do_outline) == "boolean" then
					s = s:makeOutline(2*pot_width/self.w, 2*pot_height/self.h, pot_width, pot_height, 0, 0, 0, 1) or s
				else
					s = s:makeOutline(do_outline.x*pot_width/self.w, do_outline.y*pot_height/self.h, pot_width, pot_height, do_outline.r, do_outline.g, do_outline.b, do_outline.a) or s
				end
			end
		else
			sw, sh = s:getSize()
			w, h = sw, sh
		end

		self.repo[char] = self.repo[char] or {}
		self.repo[char][fgidx] = self.repo[char][fgidx] or {}
		self.repo[char][fgidx][bgidx] = {s, sw, sh, w, h, 0, 0}
		return s, sw, sh, w, h
	end
end

function _M:clean()
	self.repo = {}
	self.texture_store = {}
	collectgarbage("collect")
end
