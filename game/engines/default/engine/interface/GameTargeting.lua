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
require "engine.KeyBind"
local Dialog = require "engine.ui.Dialog"
local Map = require "engine.Map"
local Target = require "engine.Target"

local function isMobileUI()
	return util and util.isMobileUI and util.isMobileUI() or false
end

local function isStrictMobileTargeting(self)
	return isMobileUI() and self and self.uiset and self.uiset.supports_mobile_target_confirmation == true or false
end

--- Handles default targeting interface & display
-- @classmod engine.generator.interface.GameTargeting
module(..., package.seeall, class.make)

--- True when strict mobile targeting is active for a melee/single-tile adjacent target
-- (allows instant directional release via 8-way D-pad/joystick while keeping ranged & AoE in preview+confirm).
function _M:isMobileMeleeInstantDirTarget()
	if not isStrictMobileTargeting(self) then return false end
	if tostring(self.target_mode) ~= "exclusive" then return false end
	local typ = self.target and self.target.target_type
	if type(typ) ~= "table" then return false end
	if type(typ.radius) == "number" and typ.radius > 0 then return false end
	if typ.cone_angle ~= nil then return false end
	if typ.ball or typ.cone or typ.widebeam or typ.wall or typ.triangle then return false end
	if typ.talent and typ.talent.is_heal then return false end
	if typ._orig_first_target == "friend" then return false end
	if typ.first_target == "friend" and not typ.immediate_keys then return false end
	if typ.type ~= nil and typ.type ~= "hit" and typ.type ~= "bolt" then return false end
	if typ.range == 1 then return true end
	return false
end

--- Initializes targeting
function _M:init()
	self.target = Target.new(Map, self.player)
	self.target.target.entity = self.player
	self.old_tmx, self.old_tmy = 0, 0
	self.target_style = "lock"

	-- Allow scrolling when targetting
	local game_self = self
	self.target.on_set_target = function(self, how)
		if how ~= "mouse" and game_self and game_self.uiset and game_self.uiset.clearTargetingLastTapTile then
			game_self.uiset:clearTargetingLastTapTile()
		end
		if self.target and self.target_type and self.target.x and self.active and self.target_type.stop_before_target and how == "scan" then
			local start_x = self.target_type.start_x or self.target_type.x or self.target_type.source_actor and self.target_type.source_actor.x or self.x
			local start_y = self.target_type.start_y or self.target_type.y or self.target_type.source_actor and self.target_type.source_actor.y or self.y
			local l = core.fov.line(self.target.x, self.target.y, start_x, start_y)
			local lx, ly = l:step()
			if lx and ly then
				self.target.x = lx
				self.target.y = ly
				self.target.entity = game.level.map(self.target.x, self.target.y, engine.Map.ACTOR)
			end
		end

		if self.key ~= self.targetmode_key then return end
		if isStrictMobileTargeting(game_self) and game_self.uiset and game_self.uiset.onMobileTargetChanged then
			if game_self.uiset:onMobileTargetChanged(how) then return end
		end
		local dx, dy = game.level.map:moveViewSurround(self.target.x, self.target.y, 1, 1, true)
		if not isMobileUI() and how == "mouse" and (dx ~= 0 or dy ~= 0) then
			local cx, cy = core.mouse.get()
			core.mouse.set(cx - game.level.map.tile_w * dx, cy - game.level.map.tile_h * dy)
		end
	end
end

--- Maintain the current target each tick
-- Make sure the target still exists
function _M:targetOnTick()
	if self.target.target.entity and not self.level:hasEntity(self.target.target.entity) then self.target.target.entity = false end
end

--- Display the tooltip, if any
function _M:targetDisplayTooltip(dx, dy, force, nb_keyframes)
	-- Tooltip is displayed over all else
	if self.level and self.level.map and self.level.map.finished then
		local tmx, tmy
		-- Display a tooltip if available
		if self.tooltip_x then
			if type(self.tooltip_x) == "table" then
				self.tooltip:toScreen(self.tooltip.last_display_x, self.tooltip.last_display_y, nb_keyframes)
			else
				local map = self.level.map
				if map.getDisplayedMouseTile then
					tmx, tmy = map:getDisplayedMouseTile(self.tooltip_x, self.tooltip_y)
				else
					tmx, tmy = map:getMouseTile(self.tooltip_x, self.tooltip_y)
				end
				self.tooltip:displayAtMap(tmx, tmy, dx, dy, nil, force, nb_keyframes)
			end
		end

		-- Move target around
		if self.old_tmx ~= tmx or self.old_tmy ~= tmy then
			if not (self.target_mode and self.target_no_move_tooltip) then
				self.target.target.x, self.target.target.y = tmx, tmy
			end
		end
		self.old_tmx, self.old_tmy = tmx, tmy
	end
end

--- Forces the tooltip to pop with the given text
function _M:tooltipDisplayAtMap(x, y, text, extra, force, nb_keyframes)
	self.tooltip:displayAtMap(nil, nil, x, y, text, force, nb_keyframes)
	if extra and type(extra) == "table" then
		if extra.up then self.tooltip.last_display_y = self.tooltip.last_display_y - self.tooltip.h end
	end
	self.tooltip_x = {}
end

--- Forces to hide the tooltip
function _M:tooltipHide()
	self.tooltip_x = nil
end

--- Enter/leave targeting mode
-- This is the "meat" of this interface, do not expect to understand it easily, it mixes some nasty stuff
-- This require the Game to have both a "key" field (this is the default) and a "normal_key" field<br/>
-- It will switch over to a special keyhandler and then restore the "normal_key" one
function _M:targetMode(v, msg, co, typ, end_reason)
	local old = self.target_mode
	self.target_mode = v

	if not v then
		Map:setViewerFaction((self.always_target == true or self.always_target == "old") and self.player.faction or nil)
		if msg then self.log(type(msg) == "string" and msg or _t"Tactical display disabled. Press shift+'t' to enable.") end
		self.level.map.changed = true
		self.targetmode_trigger_hotkey = nil
		self.target_no_start_scan = nil
		self.target:setActive(false)

		if tostring(old) == "exclusive" then
			local base_reason = end_reason
			if not base_reason then
				base_reason = (self.target and self.target.target and (self.target.target.x ~= nil or self.target.target.y ~= nil or self.target.target.entity ~= nil))
					and "accept" or "cancel"
			end
			local x, y, e = self.target.target.x, self.target.target.y, self.target.target.entity
			local fct = function(notok)
				if notok then
					self.target.target.entity = nil
					self.target.target.x = nil
					self.target.target.y = nil
					x, y, e = nil, nil, nil
				end

				self.key = self.normal_key
				self.key:setCurrent()
				if isStrictMobileTargeting(self) and self.uiset and self.uiset.onTargetModeEnd then
					self.uiset:onTargetModeEnd(notok and "cancel" or base_reason)
				end
				if self.target_co then
					local co = self.target_co
					self.target_co = nil
					self.target.target.x, self.target.target.y, self.target.target.entity = x, y, e
					local ok, err = coroutine.resume(co, self.target.target.x, self.target.target.y, self.target.target.entity)
					if not ok and err then print(debug.traceback(co)) error(err) end
				end
			end
			if self.target_warning and self.target.target.x == self.player.x and self.target.target.y == self.player.y then
				Dialog:yesnoPopup(type(self.target_warning) == "string" and self.target_warning or _t"Target yourself?", _t"Are you sure you want to target yourself?", fct, _t"No", _t"Yes", nil, true)
			else
				fct(false)
			end
		elseif isStrictMobileTargeting(self) and self.uiset and self.uiset.onTargetModeEnd then
			self.uiset:onTargetModeEnd(end_reason)
		end
	else
		Map:setViewerFaction(self.player.faction)
		if msg then self.log(type(msg) == "string" and msg or _t"Tactical display enabled. Press shift+'t' to disable.") end
		self.level.map.changed = true
		self.target:setActive(true, typ)
		self.target_style = "lock"
		self.target_warning = true
		self.target_no_move_tooltip = true
		if type(typ) == "table" and typ.no_move_tooltip then
			self.target_no_move_tooltip = true
		end
		if type(typ) == "table" and typ.talent then
			self.target_warning = typ.talent.name
		elseif type(typ) == "table" and typ.__name then
			self.target_warning = typ.__name
		end

		-- Exclusive mode means we disable the current key handler and use a specific one
		-- that only allows targetting and resumes talent coroutine when done
		if tostring(v) == "exclusive" then
			self.target_co = co
			self.key = self.targetmode_key
			self.key:setCurrent()

			local mobile_handled = false
			if isStrictMobileTargeting(self) and self.uiset and self.uiset.onTargetModePreBegin then
				self.uiset:onTargetModePreBegin(typ)
			end
			if isStrictMobileTargeting(self) and self.uiset and self.uiset.selectMobileInitialTarget then
				mobile_handled = self.uiset:selectMobileInitialTarget(self, typ) == true
			end

			if not mobile_handled then
				local do_scan = true
				if type(typ) == "table" and typ.no_start_scan then
					do_scan = false
				else
					if self.target_no_start_scan
					   or (
					       self.target.target.entity and
					       self.level.map.seens(self.target.target.entity.x, self.target.target.entity.y) and
					       self.player ~= self.target.target.entity
					      ) then

						if type(typ) == "table" and typ.first_target ~= "friend" and self.target.target and self.target.target.entity and self.player:reactionToward(self.target.target.entity) >= 0 then
						else
							do_scan = false
						end
					end
				end
				if do_scan then
					local filter = nil
					if type(typ) == "table" and typ.custom_scan_filter then
						filter = typ.custom_scan_filter
					elseif not (type(typ) == "table" and typ.no_first_target_filter) then
						if type(typ) == "table" and typ.first_target and typ.first_target == "friend" then
							filter = function(a) return self.player:reactionToward(a) >= 0 end
						else
							filter = function(a) return self.player:reactionToward(a) < 0 end
						end
					end
					self.target:scan(5, nil, self.player.x, self.player.y, filter, self.target.target_type and type(self.target.target_type) == "table" and self.target.target_type.scan_on)
				end
				if self.target.target.entity and self.target.target.entity.x and self.target.target.entity.y then self.target.target.x, self.target.target.y = self.target.target.entity.x, self.target.target.entity.y end
			end
		end
		if self.target.target.x and not isStrictMobileTargeting(self) then
			self.tooltip_x, self.tooltip_y = self.level.map:getTileToScreen(self.target.target.x, self.target.target.y)
		elseif isStrictMobileTargeting(self) then
			self.tooltip_x, self.tooltip_y = nil, nil
		end
		self._target_session_id = (self._target_session_id or 0) + 1
		if isStrictMobileTargeting(self) and self.uiset and self.uiset.onTargetModeBegin then
			self.uiset:onTargetModeBegin(self._target_session_id)
		end
	end
end

function _M:targetTriggerHotkey(i)
	self.targetmode_trigger_hotkey = i
end

--- This setups the default keybindings for targeting
function _M:targetSetupKey()
	local accept = function()
		if isStrictMobileTargeting(self) and self.uiset.canConfirmMobileTarget and not self.uiset:canConfirmMobileTarget() then
			return
		end
		self:targetMode(false, false, nil, nil, "accept")
		self.tooltip_x, self.tooltip_y = nil, nil
	end

	self.targetmode_key = engine.KeyBind.new()
	self.targetmode_key:addCommands{ _SPACE=accept, [{"_SPACE","ctrl"}]=accept, [{"_RETURN","ctrl"}]=accept, [{"_KP_ENTER","ctrl"}]=accept }
	
	if engine.interface and engine.interface.PlayerHotkeys then
		engine.interface.PlayerHotkeys:bindAllHotkeys(self.targetmode_key, function(i)
			if isStrictMobileTargeting(self) then return end
			if self.targetmode_trigger_hotkey == i then accept() end
		end)
	end

	local function clear_mobile_last_tap()
		if self.uiset and self.uiset.clearTargetingLastTapTile then
			self.uiset:clearTargetingLastTapTile()
		end
	end

	local function try_mobile_melee_instant_dir(dir)
		if not _M.isMobileMeleeInstantDirTarget(self) then return false end
		local typ = self.target and self.target.target_type
		local base_src = (type(typ) == "table" and typ.source_actor) or self.target.source_actor or self.player
		local has_custom_xy = type(typ) == "table" and (typ.start_x ~= nil or typ.start_y ~= nil or typ.x ~= nil or typ.y ~= nil)
		local ox = (type(typ) == "table" and (typ.start_x or typ.x)) or (base_src and base_src.x)
		local oy = (type(typ) == "table" and (typ.start_y or typ.y)) or (base_src and base_src.y)
		local origin = (has_custom_xy and type(ox) == "number" and type(oy) == "number")
			and { x = ox, y = oy }
			or base_src
		self.target:setDirFrom(dir, origin)
		if self.uiset and type(self.uiset.canConfirmMobileTarget) == "function" then
			if not self.uiset:canConfirmMobileTarget() then
				return true
			end
		end
		-- A range-one bolt aimed into fog needs explicit confirmation.
		-- Check the tile before inspecting occupants. Ordinary hits retain
		-- their directional release and the friendly-fire safeguards below.
		local t_xy = self.target.target
		local map = self.level and self.level.map
		if typ.type == "bolt" and not (t_xy and t_xy.x and t_xy.y and map and map.seens and map.seens(t_xy.x, t_xy.y)) then
			return true
		end
		-- Major-8 / B56r M1: Never auto-ACCEPT on friendly-fire warning or friendly/non-hostile actor; preview only.
		-- Note: Mobile.evaluateTarget(player, level, target_obj) is a static dot-call function (no self)!
		if self.uiset and type(self.uiset.evaluateTarget) == "function" then
			local info = self.uiset.evaluateTarget(self.player, self.level, self.target)
			if type(info) == "table" and (info.warning_text ~= nil or info.reaction == "friendly") then
				return true
			end
		end
		if t_xy and t_xy.x and t_xy.y and map then
			local mt = (type(map) == "table" or type(map) == "userdata") and getmetatable(map) or nil
			if mt and mt.__call and Map and Map.ACTOR then
				local a = map(t_xy.x, t_xy.y, Map.ACTOR)
				if a and a ~= self.player and not a.dead
					and self.player and type(self.player.reactionToward) == "function" then
					local ok_r, react = pcall(self.player.reactionToward, self.player, a)
					if ok_r and type(react) == "number" and react >= 0 then
						return true
					end
				end
			end
		end
		if self.uiset and type(self.uiset.clearTargetingSessionState) == "function" then
			self.uiset:clearTargetingSessionState()
		end
		if self.uiset and type(self.uiset.onMobileMeleeDirInstantCast) == "function" then
			self.uiset:onMobileMeleeDirInstantCast()
		end
		if util and util.haptic then util.haptic(1) end
		self.targetmode_key:triggerVirtual("ACCEPT")
		return true
	end

	local function freemove_dir(dir)
		clear_mobile_last_tap()
		if try_mobile_melee_instant_dir(dir) then return end
		self.target:freemove(dir)
		if not isStrictMobileTargeting(self) then
			self.tooltip_x, self.tooltip_y = self.level.map:getTileToScreen(self.target.target.x, self.target.target.y)
		end
	end

	local function move_dir(dir)
		clear_mobile_last_tap()
		if try_mobile_melee_instant_dir(dir) then return end
		if self.target_style == "lock" then
			self.target:scan(dir, nil, nil, nil, nil, self.target.target_type and type(self.target.target_type) == "table" and self.target.target_type.scan_on)
		elseif self.target_style == "immediate" then
			self.target:setDirFrom(dir, self.target.target.entity or self.player)
			if not isStrictMobileTargeting(self) then
				self.targetmode_key:triggerVirtual("ACCEPT")
				return
			end
		else
			self.target:freemove(dir)
		end
		if not isStrictMobileTargeting(self) then
			self.tooltip_x, self.tooltip_y = self.level.map:getTileToScreen(self.target.target.x, self.target.target.y)
		end
	end

	self.targetmode_key:addBinds
	{
		TACTICAL_DISPLAY = accept,
		ACCEPT = accept,
		EXIT = function()
			self.target.target.entity = nil
			self.target.target.x = nil
			self.target.target.y = nil
			self:targetMode(false, false, nil, nil, "cancel")
			self.tooltip_x, self.tooltip_y = nil, nil
		end,
		-- Targeting movement
		RUN_LEFT = function() freemove_dir(4) end,
		RUN_RIGHT = function() freemove_dir(6) end,
		RUN_UP = function() freemove_dir(8) end,
		RUN_DOWN = function() freemove_dir(2) end,
		RUN_LEFT_DOWN = function() freemove_dir(1) end,
		RUN_RIGHT_DOWN = function() freemove_dir(3) end,
		RUN_LEFT_UP = function() freemove_dir(7) end,
		RUN_RIGHT_UP = function() freemove_dir(9) end,

		MOVE_LEFT = function() move_dir(4) end,
		MOVE_RIGHT = function() move_dir(6) end,
		MOVE_UP = function() move_dir(8) end,
		MOVE_DOWN = function() move_dir(2) end,
		MOVE_LEFT_DOWN = function() move_dir(1) end,
		MOVE_RIGHT_DOWN = function() move_dir(3) end,
		MOVE_LEFT_UP = function() move_dir(7) end,
		MOVE_RIGHT_UP = function() move_dir(9) end,
		MOVE_STAY = function()
			clear_mobile_last_tap()
			if self.target_style == "immediate" then
				self.target:setDirFrom(5, self.target.target.entity or self.player)
				if not isStrictMobileTargeting(self) then
					self.targetmode_key:triggerVirtual("ACCEPT")
					return
				end
			else
				self.target:setSpot(self.target.source_actor.x, self.target.source_actor.y, "freemove")
			end
			if not isStrictMobileTargeting(self) then
				self.tooltip_x, self.tooltip_y = self.level.map:getTileToScreen(self.target.target.x, self.target.target.y)
			end
		end,
		SCREENSHOT = function() self.normal_key:triggerVirtual("SCREENSHOT") end,
	}
end

--- Handle mouse event for targeting
-- @return true if the event was handled
function _M:targetMouse(button, mx, my, xrel, yrel, event)
	if not self.level then return end

	local strict = isStrictMobileTargeting(self)
	-- Move tooltip (skip during strict mobile targeting so hover tooltip does not cover CAST/HUD)
	if not (strict and self.key == self.targetmode_key) then
		self.tooltip_x, self.tooltip_y = mx, my
	else
		self.tooltip_x, self.tooltip_y = nil, nil
	end
	local prev_tx, prev_ty = self.target.target and self.target.target.x, self.target.target and self.target.target.y
	local map = self.level.map
	local tmx, tmy
	if map.getDisplayedMouseTile then
		tmx, tmy = map:getDisplayedMouseTile(mx, my)
	else
		tmx, tmy = map:getMouseTile(mx, my)
	end
	self.target:setSpot(tmx, tmy, "mouse")
	if self.key == self.targetmode_key then
		-- Target with mouse
		if button == "none" and xrel and yrel and event == "motion" then
			self.target:setSpotInMotion(tmx, tmy, "mouse")
		-- Accept target (in strict mobile targeting, 1st tap moves reticle; 2nd tap on same tile confirms)
		elseif button == "left" and not xrel and not yrel and event == "button" then
			if strict then
				self.target:setSpotInMotion(tmx, tmy, "mouse")
				if self.uiset and self.uiset.onMobileTargetMapTap then
					self.uiset:onMobileTargetMapTap(tmx, tmy, prev_tx, prev_ty)
				end
			else
				self:targetMode(false, false)
				self.tooltip_x, self.tooltip_y = nil, nil
			end
		-- Cancel target (in strict mobile targeting, only explicit Cancel / EXIT exits targeting)
		elseif not xrel and not yrel and event == "button" then
			if not strict then
				self.target.target.entity = nil
				self.target.target.x = nil
				self.target.target.y = nil
				self:targetMode(false, false)
				self.tooltip_x, self.tooltip_y = nil, nil
			end
		end
		return true
	end
end

--- Player requests a target
-- This method should be called by your Player:getTarget() method, it will handle everything
-- @param typ the targeting parameters
function _M:targetGetForPlayer(typ)
	if self.target.forced then return unpack(self.target.forced) end
	local owner = util.talentCoroutine()
	if owner and typ then
		local msg
		self.target_no_start_scan = nil
		if type(typ) == "string" then msg, typ = typ, nil
		elseif type(typ) == "table" then
			if typ.default_target then
				self.target.target.entity = typ.default_target
				self.target_no_start_scan = true
			end
			msg = typ.msg
		end
		self:targetMode("exclusive", msg, owner, typ)
		local is_tbl = (type(typ) == "table")
		if is_tbl and typ.nowarning then self.target_warning = false end
		if not isStrictMobileTargeting(self) and self.target.target.x and config.settings.auto_accept_target and (not is_tbl or (not typ.immediate_keys and (not typ.nolock or typ.can_autoaccept) and (not typ.nowarning or typ.can_autoaccept) and (not typ.no_restrict or typ.can_autoaccept))) then
			self.target_co = nil
			self:targetMode(false, false, nil, nil, "accept") self.tooltip_x, self.tooltip_y = nil, nil
			return self.target.target.x, self.target.target.y, self.target.target.entity
		end
		if is_tbl and typ.immediate_keys then self.target_style = "immediate" end
		if is_tbl and typ.nolock then self.target_style = "free" end
		return coroutine.yield()
	end
	return self.target.target.x, self.target.target.y, self.target.target.entity
end

--- Player wants to set its target
-- This method should be called by your Player:setTarget() method, it will handle everything
function _M:targetSetForPlayer(target)
	self.target.target.entity = target
	self.target.target.x = (type(target) == "table" and target.x) or nil
	self.target.target.y = (type(target) == "table" and target.y) or nil
end
