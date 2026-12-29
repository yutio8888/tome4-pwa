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
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

-- Find a random spot
local x, y = game.state:findEventGrid(level)
if not x then return false end

local o
local r = rng.range(0, 99)
if r < 10 then
	o = game.state:generateRandart{lev=resolvers.current_level+10}
elseif r < 40 then
	o = game.zone:makeEntity(game.level, "object", 
			{tome={double_greater=10},  -- note that this can still generate uniques
			special=function(e) return (e.type and e.type ~= "scroll") and (e.egos or e.unique) end}
			, nil, true)
else
	o = game.zone:makeEntity(game.level, "object", 
			{tome={greater_normal=10},  -- note that this can still generate uniques
			special=function(e) return (e.type and e.type ~= "scroll") and (e.egos or e.unique) end}
			, nil, true)
end
r = 99 - r 
local ms
if rng.percent(r * 2) then
	ms = {}
	r = rng.range(0, 99)
	if r < 8 then
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {random_boss=true}, nil, true)
	elseif r < 25 then
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {random_elite=true}, nil, true)
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {random_elite=true}, nil, true)
	elseif r < 60 then
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {random_elite=true}, nil, true)
	else
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {}, nil, true)
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {}, nil, true)
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {}, nil, true)
		ms[#ms+1] = game.zone:makeEntity(game.level, "actor", {}, nil, true)
	end
end 

-- Build on the undecorated floor so generated borders never become permanent.
local floor = game.level.map(x, y, engine.Map.TERRAIN)
local g = (floor.__nice_tile_base or floor):cloneFull()
g.name = _t"glowing chest"
g.display='~' g.color_r=255 g.color_g=215 g.color_b=0 g.notice = true
g.always_remember = true g.special_minimap = {b=150, g=50, r=90}
g:removeAllMOs()
if engine.Map.tiles.nicer_tiles then
	g.add_displays = g.add_displays or {}
	g.add_displays[#g.add_displays+1] = mod.class.Grid.new{image="object/chest3.png", z=5}
end
g:altered()
g.special = true
g.chest_item = o
g.chest_guards = ms
g.block_move = function(self, x, y, who, act, couldpass)
	if not who or not who.player or not act then return false end
	if self.chest_opened then return false end

	require("engine.ui.Dialog"):yesnoPopup(_t"Glowing Chest", _t"Open the chest?", function(ret) if ret then
		-- Rebuild future borders from an opened chest, never from the decorated grid.
		local base = self.__nice_tile_base
		local item, guards = self.chest_item, self.chest_guards
		for _, tile in ipairs{self, base} do
			tile:altered()
			tile.chest_opened = true
			tile.chest_item = nil
			tile.chest_guards = nil
			tile.block_move = nil
			tile.special = nil
			tile.autoexplore_ignore = true
			tile.name = _t"glowing chest (opened)"

			for _, layer in ipairs(tile.add_displays or {}) do
				if layer.image == "object/chest3.png" then
					layer.image = "object/chestopen3.png"
					break
				end
			end
			tile:removeAllMOs()
		end
		self.__nice_tile_base = base
		if item then
			game.zone:addEntity(game.level, item, "object", x, y)
			game.logSeen(who, "#GOLD#An object rolls from the chest!")
			if guards then
				for _, m in ipairs(guards) do
					if game.level.data and game.level.data.special_level_faction then
						m.faction = game.level.data.special_level_faction
					end
					local mx, my = util.findFreeGrid(x, y, 5, true, {[engine.Map.ACTOR]=true})
					if mx then game.zone:addEntity(game.level, m, "actor", mx, my) end
				end
				game.logSeen(who, "#GOLD#But the chest was guarded!")
			end
		end
		game.level.map:updateMap(x, y)
	end end, _t"Open", _t"Leave")

	return false
end
game.zone:addEntity(game.level, g, "terrain", x, y)
if floor.__nice_tile_base and engine.Map.tiles.nicer_tiles then
	local tiles = require("mod.class.NicerTiles").new()
	tiles:handle(game.level, x, y, false)
	tiles:replaceAll(game.level)
end
print("[EVENT] glowing-chest placed at ", x, y)
return true
