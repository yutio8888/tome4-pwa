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
local Astar = require"engine.Astar"
local DirectPath = require"engine.DirectPath"
local Map = require "engine.Map"

--- Handles player default mouse actions
-- Defines some methods to help use the mouse in an uniform way in all modules
-- @classmod engine.generator.interface.PlayerMouse
module(..., package.seeall, class.make)

--- Runs to the clicked mouse spot
-- if no monsters in sight it will try to make an A* path, if it fails it will do a direct path<br/>
-- if there are monsters in sight it will move one stop in the direct path direction<br/>
-- this method requires to use PlayerRun interface
-- @param tmx the coords clicked
-- @param tmy the coords clicked
-- @param spotHostiles a function taking only the player as a parameter that must return true if hostiles are in sight
-- @param astar_check nil or a function to check each tile on the astar path for passability
-- @param force_move force movement even if mouse_move is disabled
function _M:mouseMove(tmx, tmy, spotHostiles, astar_check, force_move)
	if not self.x or not self.y or not tmx or not tmy then return end
	tmx = util.bound(tmx, 0, game.level.map.w - 1)
	tmy = util.bound(tmy, 0, game.level.map.h - 1)

	if config.settings.cheat and core.key.modState("ctrl") then
		game.log("[CHEAT] teleport to %dx%d", tmx, tmy)
		self:move(tmx, tmy, true)
	else
		-- Just spend a turn
		if self.x == tmx and self.y == tmy then
			if self.waitTurn then self:waitTurn()
			else self:useEnergy() end
			return
		end

		-- If hostiles, attack!
		-- Expand logic for clarity
		local test_actor = game.level.map(tmx, tmy, Map.ACTOR)
		local test_hostile = spotHostiles and spotHostiles(self)
		local test_adjacent = core.fov.distance(self.x, self.y, tmx, tmy) == 1
		if ((config.settings.mouse_move or force_move) and (test_hostile or test_adjacent)) or (not config.settings.mouse_move and test_adjacent and test_actor) then
			local l = line.new(self.x, self.y, tmx, tmy)
			local nx, ny = l()
			self:move(nx or self.x, ny or self.y)
			return
		end

		if config.settings.mouse_move or force_move then
			local a = Astar.new(game.level.map, self)
			local recheck = false
			if type(astar_check) == "table" then recheck = astar_check.recheck astar_check = astar_check.astar_check end
			local path = a:calc(self.x, self.y, tmx, tmy, true, nil, astar_check)
			if recheck and not path then path = a:calc(self.x, self.y, tmx, tmy, true, nil, nil) end
			-- No Astar path ? just be dumb and try direct line
			if not path then
				local d = DirectPath.new(game.level.map, self)
				path = d:calc(self.x, self.y, tmx, tmy, true)
			end

			if path then
				-- Should we just try to move in the direction, aka: attack!
				if path[1] and game.level.map:checkAllEntities(path[1].x, path[1].y, "block_move", self) then self:move(path[1].x, path[1].y) return end

				 -- Insert the player coords, running needs to find the player
				table.insert(path, 1, {x=self.x, y=self.y})

				-- Move along the projected A* path
				self:runFollow(path)
			end
		end
	end
end

local moving_around = false
local derivx, derivy = 0, 0

--- Reset accumulated sub-tile scroll remainder
function _M:resetMouseScrollMap()
	derivx, derivy = 0, 0
end

--- Handles mouse scrolling the map
-- @param map the Map to scroll
-- @param xrel the x movement velocity, gotten from a mouse event
-- @param yrel the y movement velocity, gotten from a mouse event
function _M:mouseScrollMap(map, xrel, yrel)
	if util and util.isMobileUI and util.isMobileUI() then
		if not map then return end
		local zoom = (type(map.zoom) == "number" and map.zoom > 0) and map.zoom or 1
		local tw = math.max(1, (map.tile_w or 1) * zoom)
		local th = math.max(1, (map.tile_h or 1) * zoom)
		local omx, omy = map.mx, map.my
		derivx = derivx + xrel
		derivy = derivy + yrel
		while derivx >= tw do
			map.mx = map.mx - 1
			derivx = derivx - tw
		end
		while derivx <= -tw do
			map.mx = map.mx + 1
			derivx = derivx + tw
		end
		while derivy >= th do
			map.my = map.my - 1
			derivy = derivy - th
		end
		while derivy <= -th do
			map.my = map.my + 1
			derivy = derivy + th
		end
		if map.viewport and map.w and map.h then
			local pad4 = map.viewport_padding_4 or 0
			local pad6 = map.viewport_padding_6 or 0
			local pad8 = map.viewport_padding_8 or 0
			local pad2 = map.viewport_padding_2 or 0
			local mw = map.viewport.mwidth or 0
			local mh = map.viewport.mheight or 0
			if mw > 0 then
				if map.w + pad4 + pad6 < mw then
					map.mx = math.floor((map.w - mw) / 2)
				else
					map.mx = util.bound(map.mx, -pad4, map.w - mw + pad6)
				end
			end
			if mh > 0 then
				if map.h + pad8 + pad2 < mh then
					map.my = math.floor((map.h - mh) / 2)
				else
					map.my = util.bound(map.my, -pad8, map.h - mh + pad2)
				end
			end
		end
		if map.mx ~= omx or map.my ~= omy then
			if map._map and map._map.setScroll then
				map._map:setScroll(map.mx, map.my, 0)
			end
			map._camera_changed = true
		end
		return
	end
	derivx = derivx + xrel
	derivy = derivy + yrel
	map.changed = true
	if derivx >= map.tile_w then
		map.mx = map.mx - 1
		derivx = derivx - map.tile_w
	elseif derivx <= -map.tile_w then
		map.mx = map.mx + 1
		derivx = derivx + map.tile_w
	end
	if derivy >= map.tile_h then
		map.my = map.my - 1
		derivy = derivy - map.tile_h
	elseif derivy <= -map.tile_h then
		map.my = map.my + 1
		derivy = derivy + map.tile_h
	end
	map._map:setScroll(map.mx, map.my, 0)
end

--- Handles global mouse event
-- This will handle events like this:
-- Left click: player mouse movement
-- Shift + left click: map scroll
-- Any other click: pass on the click as a key event, to allow actions to be bound to the mouse
--
-- @param key the Key object to which to pass the event if not treated, this should be your game default key handler probably
-- @param allow_move true if this will allow player movement (you should use it to check that you are not in targetting mode)
-- @param button the mouse button that was pressed
-- @param mx absolute x
-- @param my absolute y
-- @param xrel relative x
-- @param yrel relative y
-- @param event click event
function _M:mouseHandleDefault(key, allow_move, button, mx, my, xrel, yrel, event)
	if not game.level then return end
	local map = game.level.map
	local tmx, tmy
	if map.getDisplayedMouseTile then
		tmx, tmy = map:getDisplayedMouseTile(mx, my)
	else
		tmx, tmy = map:getMouseTile(mx, my)
	end

	-- Batch 58 M1: On touch-synthesized taps, ignore sticky Shift modifier (e.g. after Gboard uppercase input);
	-- desktop physical mouse Shift+left behavior stays 100% unchanged.
	local TouchManager = package.loaded["engine.TouchManager"]
	local is_touch_synth = (TouchManager and type(TouchManager.isSynthesizing) == "function" and TouchManager:isSynthesizing()) and true or false
	local shift_held = (not is_touch_synth) and core.key.modState("shift")

	-- Move
	if button == "left" and not shift_held and not moving_around and not xrel and not yrel and event == "button" then
		if allow_move then self:mouseMove(tmx, tmy) end

	-- Move map around
	elseif button == "left" and xrel and yrel and shift_held and event == "motion" then
		self:mouseScrollMap(game.level.map, xrel, yrel)
		moving_around = true
	-- Zoom map
--	elseif config.settings.cheat and button == "wheelup" then
--		game.level.map:setZoom(0.1, tmx, tmy)
--	elseif config.settings.cheat and button == "wheeldown" then
--		game.level.map:setZoom(-0.1, tmx, tmy)
	-- Pass any other buttons to the keybinder
	elseif button ~= "none" and not xrel and not yrel and event == "button" then
		key:receiveKey(button, core.key.modState("ctrl") and true or false, shift_held and true or false, core.key.modState("alt") and true or false, core.key.modState("meta") and true or false, nil, false, nil, true)
	end

	if not xrel and not yrel then moving_around = false end
end

