-- Disposable local test add-on. Let the unmodified zone generator and
-- monster AI drive a fight. The first wait sets up the encounter.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Game, Player, NPC = require "mod.class.Game", require "mod.class.Player", require "mod.class.NPC"
	local wait, act, display = Player.waitTurn, NPC.act, Game.display
	local clock, remaining = core.game.getTime, assert(core.game._mobileTurnRemainingMs)
	local zone, preparing, started, turn, actions, sequence, saving
	local setupDialog = {
		["engine.dialogs.Achievement"]=true, ["engine.ui.Dialog"]=true,
		["mod.dialogs.QuestPopup"]=true,
	}

	local function surround(player)
		local map, moved = game.level.map, 0
		for _, foe in pairs(game.level.entities) do
			if foe.x and foe.ai and foe.ai_target and foe.reactionToward and not foe.never_move
				and foe:reactionToward(player) < 0 then
				local x, y = util.findFreeGrid(player.x, player.y, 8, true, {[map.ACTOR]=true, [map.TRAP]=true})
				if x and y then
					foe:move(x, y, true)
					if map(x, y, map.ACTOR) == foe then
						foe:setTarget(player)
						moved = moved + 1
						if moved == 12 then break end
					end
				end
			end
		end
		player:playerFOV()
		print("QA hook crowd", moved, player.level, game.zone.short_name, config.settings.display_fps)
	end

	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		assert(not started and not preparing, "overlapping wait input")
		if not zone then
			self.invulnerable = 1
			self:forceLevelup(50)
			game:changeLevel(3, "high-peak", {direct_switch=true})
			-- Fearscape otherwise moves just the caster and player to a
			-- different level, ending the group encounter mid-sample.
			game.zone.no_planechange = true
			zone, preparing = game.level, clock()
			-- A random lore item can be found on the landing tile. Exercise
			-- its real close binding before timing, even on maps without one.
			require("mod.dialogs.LorePopup").new({name="QA", lore="High Peak"}, game.w * 0.6, 0.8, function(source)
				assert(source == "popup" and not game.tooltip.inhibited)
				print("QA hook setup lore PASS")
			end)
			return
		end
		assert(game.level == zone and not self.dead, "lost the combat fixture")
		sequence, actions = sequence + 1, 0
		saving = game:getCoroutine("savefilepipe") and 1 or 0
		turn, started = game.turn, clock()
		return wait(self, ...)
	end

	-- Observe only the existing call. Never consume the C budget before
	-- the energy loop can claim it, and never supply a replacement budget.
	function core.game._mobileTurnRemainingMs(owner, ms)
		local left = remaining(owner, ms)
		if started and owner == game and left then
			assert(left >= 0 and left <= ms)
			print("QA budget", sequence, ms, left)
		end
		return left
	end

	function NPC:act(...)
		if started then actions = actions + 1 end
		return act(self, ...)
	end

	function Game:display(...)
		-- Forced levelling queues achievement and quest dialogs.
		if preparing and self == game then
			local dialog = self.dialogs[#self.dialogs]
			if dialog and dialog.__CLASSNAME == "mod.dialogs.LorePopup" then
				dialog.key:triggerVirtual("EXIT")
			elseif dialog and setupDialog[dialog.__CLASSNAME] then
				self:unregisterDialog(dialog)
			elseif not dialog and clock() - preparing > 500 and self.paused then
				preparing, sequence = nil, 0
				surround(self.player)
			end
		elseif sequence and self == game then
			-- A late achievement can consume the next tap after a kill.
			-- Close that notification only. Never retry input or dismiss
			-- a quest, script error or unexpected dialog during the fight.
			local dialog = self.dialogs[#self.dialogs]
			if dialog and dialog.__CLASSNAME == "engine.dialogs.Achievement" then
				print("QA hook combat achievement", sequence)
				self:unregisterDialog(dialog)
			end
		end
		local result = display(self, ...)
		if started and self == game and self.paused and not self._tick_time_sliced
			and not self._tick_slice_state and self.player:enoughEnergy() then
			assert(self.level == zone, "changed level during the sample")
			assert(not self.player.dead, "lost the test character")
			assert(self.turn > turn, "wait did not advance game time")
			print("QA hook action", sequence, self.turn - turn, actions, clock() - started,
				math.floor(collectgarbage("count")), saving)
			started = nil
		end
		return result
	end
end)
