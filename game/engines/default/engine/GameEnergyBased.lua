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
require "engine.Game"

--- A game type that gives each entities energy  
-- When an entity reaches an energy level it is allowed to act (it calls the entity"s "act" method)
-- @inherit engine.Game
-- @classmod engine.GameEnergyBased
module(..., package.seeall, class.inherit(engine.Game))

--- Setup the game
-- @param[type=Key] keyhandler the default keyhandler for this game
-- @number energy_to_act how much energy does an entity need to act
-- @number energy_per_tick how much energy does an entity receives per game tick. This is multiplied by the entity energy.mod property
function _M:init(keyhandler, energy_to_act, energy_per_tick)
	self.energy_to_act, self.energy_per_tick = energy_to_act or 1000, energy_per_tick or 100
	engine.Game.init(self, keyhandler)

	self.turn = 0
	self.entities = {}
	self:loaded()
end

--- The function called after the game has loaded
function _M:loaded()
	engine.Game.loaded(self)

	-- Loading the game has defined new uids for entities, yet we hard referenced the old ones
	-- So we fix it
	local nes = {}
	for uid, e in pairs(self.entities) do
		nes[e.uid] = e
	end
	self.entities = nes

	-- Setup the entities repository as a weak value table, when the entities are no more used anywhere else they disappear from there too
	setmetatable(self.entities, {__mode="v"})
	self._tick_slice_state = nil
	self._tick_time_sliced = nil
	self._tick_slice_disabled = nil
	self._tick_slice_finish_now = nil
	self._tick_in_progress = nil
	self._frame_tick_start_ms = nil
	self._frame_tick_end_ms = nil
end

local function getSliceClockMs()
	local c = core
	local g = c and c.game
	local fn = g and g.getTime
	if fn then
		return fn()
	end
	return nil
end

--- Returns the mobile cooperative tick soft budget in milliseconds, or nil when disabled.
-- Note: this is a soft budget checked at atomic entity boundaries (after e:act(self));
-- a single expensive entity may exceed the budget before yielding.
function _M:getMobileTickSliceBudgetMs()
	local is_browser = (util and util.isBrowser and util.isBrowser()) and true or false
	if not is_browser and not (util and util.isMobileUI and util.isMobileUI()) then
		return nil
	end
	if self._tick_slice_disabled or self._tick_slice_finish_now or self._disable_tick_time_slice then
		return nil
	end
	if type(savefile_pipe) == "table" and savefile_pipe._bg_checkpoint_mode then
		return nil
	end
	local fps = (type(config) == "table" and type(config.settings) == "table" and tonumber(config.settings.display_fps)) or 60
	if is_browser then
		if fps >= 60 then
			local ema = self._display_ema_ms
			if type(ema) == "number" then
				-- At 4 ms a busy fight paid for another full map and HUD
				-- redraw every few actors. Keep at least the initial 6 ms
				-- for a normal turn. The travel batch can grant less.
				local b = math.floor(11.0 - ema + 0.5)
				if b < 6 then b = 6 elseif b > 9 then b = 9 end
				return b
			end
			return 6
		end
		return 10
	end
	if fps >= 90 then
		return 8
	end
	return 12
end

function _M:clearTickTimeSlice(clear_iterations)
	local st = self._tick_slice_state
	if clear_iterations and st then
		if st.mainlev and st.mainlev.last_iteration then
			st.mainlev.last_iteration = nil
		end
		if type(st.sublevels) == "table" then
			for _, entry in ipairs(st.sublevels) do
				local sub = type(entry) == "table" and entry.level or entry
				if sub and sub.last_iteration then sub.last_iteration = nil end
			end
		end
	end
	self._tick_slice_state = nil
	self._tick_time_sliced = nil
	self._tick_slice_finish_now = nil
	self._frame_tick_start_ms = nil
	self._frame_tick_end_ms = nil
end

--- Synchronously completes an in-flight cooperative tick time-slice (e.g. before
-- saving or switching controlled party member) so no half-tick state is persisted
-- or split across actors. Returns true when safe to proceed (with _tick_slice_state
-- guaranteed nil), or false if called reentrantly inside an active tick or if the
-- bounded drain guard is exhausted.
function _M:finishPendingTickTimeSlice()
	if (self._tick_in_progress or 0) > 0 then
		-- Never re-enter self:tick() while already executing inside e:act().
		return false
	end
	if not self._tick_time_sliced and self._tick_slice_state == nil then return true end
	if not self.level or (self._tick_slice_state and self._tick_slice_state.mainlev ~= self.level) then
		self:clearTickTimeSlice(true)
		return true
	end

	local restore_paused = false
	if self.paused then
		local player = self.getPlayer and self:getPlayer() or nil
		if player and not player:enoughEnergy() then
			-- Low-energy external pause: auto-unpause and drain the pending turn to completion.
			self.paused = false
		else
			-- Full-energy pause with pending slice (main or sublevel): temporarily unpause to
			-- finish all remaining entities and turn tail, then restore paused = true.
			restore_paused = true
			self.paused = false
		end
	end

	local prev_disabled = self._tick_slice_disabled
	local prev_loopback = nil
	if restore_paused and self.tick_loopback then
		prev_loopback = self.tick_loopback
		self.tick_loopback = nil
	end
	self._tick_slice_disabled = true
	local ok, err = pcall(function()
		local guard = 0
		while (self._tick_time_sliced or self._tick_slice_state ~= nil) and self.level and not self.paused and guard < 64 do
			guard = guard + 1
			self:tick()
		end
	end)
	self._tick_slice_disabled = prev_disabled
	if prev_loopback then
		self.tick_loopback = prev_loopback
	end
	if restore_paused then
		self.paused = true
	end
	if not ok then
		error(err, 0)
	end
	if not self._tick_time_sliced and self._tick_slice_state == nil then
		return true
	end
	-- Bounded drain guard exhausted or slice still incomplete: do NOT silently clear state.
	return false
end

-- Only one main-VM tick can claim the native budget at a time. Keep
-- its scratch data outside the serialized game and the legacy slice cache.
local batch_slice_ctx = {}

local function runEnergyTickBody(self)
	local st = self._tick_slice_state
	if st then
		-- Abort stale slice if the active main level changed between frames.
		if st.mainlev ~= self.level then
			self:clearTickTimeSlice(true)
			st = nil
		end
	end

	-- Clear the active yield flag immediately upon entering/resuming tick so e:act()
	-- never observes a stale _tick_time_sliced = true during reentrant callbacks.
	self._tick_time_sliced = nil

	local resuming_tick = (st ~= nil)
	local budget_ms = self:getMobileTickSliceBudgetMs()

	-- Fast desktop / non-slicing path: preserve original direct pairs(sublevels)
	-- iteration with zero temporary snapshot or slice_ctx table allocations.
	if not budget_ms and not resuming_tick then
		engine.Game.tick(self)

		if self.level then
			self:tickLevel(self.level)
			local mainlev = self.level

			for name, level in pairs(self.level.sublevels) do
				self.level = level
				self:tickLevel(level)
				if self.level ~= level then mainlev = self.level end
			end
			self.level = mainlev
		end

		if next(self.entities) ~= nil then
			local arr = table.clone(self.entities)
			for i, e in pairs(arr) do
				e = self.entities[i]
				if e and e.act and e.energy then
					if e.energy.value < self.energy_to_act then
						e.energy.value = (e.energy.value or 0) + self.energy_per_tick * (e.energy.mod or 1) * (e.global_speed or 1)
					end
					if e.energy.value >= self.energy_to_act then
						e.energy.used = false
						e:act(self)
					end
				end
			end
		end

		self.turn = self.turn + 1
		self:onTurn()
		return
	end

	local slice_start = budget_ms and getSliceClockMs() or nil
	local slice_ctx = nil
	if budget_ms and slice_start then
		local remaining = core and core.game and core.game._mobileTurnRemainingMs
		local shared = self._tick_in_progress == 1 and type(remaining) == "function" and remaining(self, budget_ms)
		local effective_start = slice_start
		if shared then
			slice_ctx = batch_slice_ctx
			budget_ms = shared -- zero still yields at the first safe boundary
			self._frame_tick_start_ms = nil
			self._frame_tick_end_ms = nil
		else
			-- Fallback when running without native turn batch (e.g. Lua unit tests):
			-- share the frame's tick start ONLY across back-to-back burst ticks
			-- (gap <= 2 ms after previous tick end) so a skipped Game:display() on
			-- 120/144/240 Hz or 30 FPS browsers cannot leak stale timestamps.
			if self._display_frame_gen ~= nil then
				local prev_start = self._frame_tick_start_ms
				local prev_end = self._frame_tick_end_ms
				if prev_start ~= nil and prev_end ~= nil
					and slice_start >= prev_end and (slice_start - prev_end) <= 2
					and slice_start >= prev_start and (slice_start - prev_start) < 1000 then
					effective_start = prev_start
				else
					self._frame_tick_start_ms = slice_start
					self._frame_tick_end_ms = nil
				end
			end
			slice_ctx = self._slice_ctx
			if not slice_ctx then
				slice_ctx = {}
				self._slice_ctx = slice_ctx
			end
		end
		slice_ctx.start_ms = effective_start
		slice_ctx.budget_ms = budget_ms
		slice_ctx.yielded = false
	end

	if not resuming_tick then
		engine.Game.tick(self)
	end

	-- Give some energy to entities
	if self.level then
		local mainlev = resuming_tick and st.mainlev or self.level
		local phase = resuming_tick and st.phase or "main"

		if phase == "main" then
			if slice_ctx then
				slice_ctx.yielded = false
			end
			self:tickLevel(mainlev, slice_ctx, resuming_tick)
			if slice_ctx and slice_ctx.yielded then
				self._tick_slice_state = {
					phase = "main",
					mainlev = mainlev,
				}
				self._tick_time_sliced = true
				self._frame_tick_start_ms = nil
				self._frame_tick_end_ms = nil
				return
			end
			mainlev = self.level
			phase = "sub"
		end

		if phase == "sub" then
			local sublevels = nil
			local sub_idx = 1
			local sub_resuming = false
			if resuming_tick and st.phase == "sub" then
				sublevels = st.sublevels
				sub_idx = st.sub_idx or 1
				sub_resuming = (st.sub_resuming == true)
			elseif mainlev and type(mainlev.sublevels) == "table" and next(mainlev.sublevels) ~= nil then
				sublevels = {}
				for sub_name, sub_lev in pairs(mainlev.sublevels) do
					sublevels[#sublevels + 1] = { name = sub_name, level = sub_lev }
				end
			end

			if sublevels then
				while sub_idx <= #sublevels do
					local entry = sublevels[sub_idx]
					local live_sub = entry and mainlev and type(mainlev.sublevels) == "table" and mainlev.sublevels[entry.name] or nil
					if not live_sub then
						-- Sublevel removed during an earlier slice: clear stale cursor and skip.
						if entry and entry.level and entry.level.last_iteration then
							entry.level.last_iteration = nil
						end
					else
						local use_resuming = sub_resuming
						if live_sub ~= entry.level then
							-- Sublevel name was replaced by a new Level instance: clear old cursor and run new sublevel cleanly.
							if entry.level and entry.level.last_iteration then
								entry.level.last_iteration = nil
							end
							entry.level = live_sub
							use_resuming = false
						end

						if slice_ctx and not self._tick_slice_finish_now and not use_resuming and not (self.can_pause and self.paused) then
							local now = getSliceClockMs()
							if now and (now - slice_ctx.start_ms) >= slice_ctx.budget_ms then
								self.level = mainlev
								self._tick_slice_state = {
									phase = "sub",
									mainlev = mainlev,
									sublevels = sublevels,
									sub_idx = sub_idx,
									sub_resuming = false,
								}
								self._tick_time_sliced = true
								self._frame_tick_start_ms = nil
								self._frame_tick_end_ms = nil
								return
							end
						end

						self.level = live_sub
						if slice_ctx then
							slice_ctx.yielded = false
						end
						self:tickLevel(live_sub, slice_ctx, use_resuming)
						if self.level ~= live_sub then mainlev = self.level end
						if slice_ctx and slice_ctx.yielded then
							self.level = mainlev
							self._tick_slice_state = {
								phase = "sub",
								mainlev = mainlev,
								sublevels = sublevels,
								sub_idx = sub_idx,
								sub_resuming = true,
							}
							self._tick_time_sliced = true
							self._frame_tick_start_ms = nil
							self._frame_tick_end_ms = nil
							return
						end
					end
					sub_resuming = false
					sub_idx = sub_idx + 1
				end
			end
			self.level = mainlev
		end
	end

	self._tick_slice_state = nil
	self._tick_time_sliced = nil
	self._tick_slice_finish_now = nil

	if next(self.entities) ~= nil then
		local arr = table.clone(self.entities)
		for i, e in pairs(arr) do
			e = self.entities[i]
			if e and e.act and e.energy then
				if e.energy.value < self.energy_to_act then
					e.energy.value = (e.energy.value or 0) + self.energy_per_tick * (e.energy.mod or 1) * (e.global_speed or 1)
				end
				if e.energy.value >= self.energy_to_act then
					e.energy.used = false
					e:act(self)
				end
			end
		end
	end

	self.turn = self.turn + 1
	self:onTurn()
	if self.paused then
		self._frame_tick_start_ms = nil
		self._frame_tick_end_ms = nil
	elseif self._frame_tick_start_ms ~= nil then
		self._frame_tick_end_ms = getSliceClockMs()
	end
end

--- Give energy and act if needed
function _M:tick()
	self._tick_in_progress = (self._tick_in_progress or 0) + 1
	local ok, err = pcall(runEnergyTickBody, self)
	local depth = (self._tick_in_progress or 1) - 1
	self._tick_in_progress = depth > 0 and depth or nil
	if not ok then
		self._frame_tick_start_ms = nil
		self._frame_tick_end_ms = nil
		error(err, 0)
	end
end

--- Run tick on a level
-- @param[type=Level] level
-- @param[type=table, optional] slice_ctx mobile cooperative time-slice context
-- @param[type=boolean, optional] resuming_slice true when continuing a yielded slice
function _M:tickLevel(level, slice_ctx, resuming_slice)
	local i, e = 1, nil
	local arr = level.e_array
	resuming_slice = resuming_slice == true

	if level.last_iteration then
		i = level.last_iteration.i + 1
		if i < 1 then i = 1 end

		if i > #arr then
			level.last_iteration = nil
			if resuming_slice then
				return
			end
			i = 1
		else
			level.last_iteration = nil
		end
--		print("=====LEVEL", level.level, level.sublevel_id, "resuming tick loop at ", i, arr[i].name)
	end

	level.last_iteration = {}  -- mark as iterating
	local iter = level.last_iteration
	local finished = true
	while i <= #arr do
		e = arr[i]
		iter.e, iter.i = e, i
		if e and e.act and e.energy then
			local acted = false
			if e.actBase and e.energyBase then
				if e.energyBase < self.energy_to_act then
					e.energyBase = e.energyBase + self.energy_per_tick
				end
				if e.energyBase >= self.energy_to_act then
					acted = true
					e:actBase(self)
				end
			end

--			print("<ENERGY", e.name, e.uid, "::", e.energy.value, self.paused, "::", e.player)
			if e.energy.value < self.energy_to_act then
				e.energy.value = (e.energy.value or 0) + self.energy_per_tick * (e.energy.mod or 1) * (e.global_speed or 1)
			end
			if e.energy.value >= self.energy_to_act then
				e.energy.used = false
				acted = true
				e:act(self)
			end
--			print(">ENERGY", e.name, e.uid, "::", e.energy.value, self.paused, "::", e.player)

			if self.can_pause and self.paused then
				finished = false
--				print("====LEVEL", level.level, level.sublevel_id, "pausing tick loop at ", i, e.name)
				break
			end

			if slice_ctx and (acted or slice_ctx.budget_ms <= 0) and not self._tick_slice_finish_now and self.level == level and iter.i < #arr then
				local now = getSliceClockMs()
				if now and (now - slice_ctx.start_ms) >= slice_ctx.budget_ms then
					finished = false
					slice_ctx.yielded = true
					break
				end
			end
		end
		i = iter.i + 1
	end
	if finished then level.last_iteration = nil end
end

--- Called every game turns
-- Does nothing, you can override it
function _M:onTurn()
end

--- Adds an entity to the game
-- This differs from Level:addEntity in that it's not specific to actors and the entities are not bound to
-- the current level. Also they are stored in a *WEAK* table, so this wont hold them from garbage
-- collecting if they are not
-- @param[type=Entity] e
function _M:addEntity(e)
	if not e.canAct or not e:canAct() then return end
	if self.entities[e.uid] and self.entities[e.uid] ~= e then error("Entity "..e.uid.." already present in the game and not the same") end
	self.entities[e.uid] = e
end

--- Removes an entity from the game
-- @param[type=Entity] e
function _M:removeEntity(e)
	if not e.canAct or not e:canAct() then return end
	if not self.entities[e.uid] then error("Entity "..e.uid.." not present in the game") end
	self.entities[e.uid] = nil
end

--- Does the game have this entity ?
-- @param[type=Entity] e
function _M:hasEntity(e)
	return self.entities[e.uid]
end
