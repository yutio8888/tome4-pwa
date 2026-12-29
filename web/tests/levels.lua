-- Installed only in a disposable add-on. Each tap visits a generated
-- level or returns to a marked level through the regular game path.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Game, Player = require "mod.class.Game", require "mod.class.Player"
	local wait, display, defer = Player.waitTurn, Game.display, assert(Game.deferLevelGC)
	local clock, gc = core.game.getTime, collectgarbage
	local route = {2,3,2,1,1,2,3,2,1}
	local seq, started, elapsed, generation, finished = 0, nil, nil, 0, 0
	local steps, maxStep = 0, 0
	local resumed
	local dismiss = {
		["engine.dialogs.Achievement"]=true, ["mod.dialogs.QuestPopup"]=true,
		["engine.dialogs.Chat"]=true, ["mod.dialogs.Chat"]=true, ["engine.ui.Dialog"]=true,
	}

	function Game:deferLevelGC()
		generation = generation + 1
		return defer(self)
	end
	local function watch(op, ...)
		if op == "collect" or not op then
			assert(not debug.getinfo(2, "S").source:find("/engine/Zone.lua", 1, true), "blocking zone GC")
		elseif op == "step" and debug.getinfo(2, "f").func == display then
			local p = game.player
			assert(game.paused and not game:getCoroutine("savefilepipe") and not (p.running or p.resting))
			local t = clock()
			local done = gc(op, ...)
			steps, maxStep = steps + 1, math.max(maxStep, clock() - t)
			if done then finished = generation end
			return done
		end
		return gc(op, ...)
	end
	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		assert(not started and seq < #route, "unexpected level input")
		if seq == 0 and game.level.qa_visited then
			assert(game.zone.short_name == "high-peak" and game.level.level == 1)
			local floors = game.zone.memory_levels
			local function check(level, id)
				assert(level.qa_visited and level.level == id, "lost cached floor")
				assert(level:getEntitiesList("qa_permanent").floor == id, "lost permanent list")
				assert(not level:getEntitiesList("qa_transient"), "serialized transient list")
			end
			check(game.level, 1)
			check(floors[2], 2)
			check(floors[3], 3)
			-- Encode the same frame twice outside the timed save requests.
			-- The browser will compare decoded pixels, not compressed bytes.
			local png = core.display.getScreenshot
			local x, y = math.floor(game.w/2)-100, math.floor(game.h/2)-60
			local function sample(name, bytes)
				local path = "/save/qa-"..name..".png"
				assert(bytes and not fs.exists(path))
				local file = assert(fs.open(path, "w"))
				file:write(bytes)
				file:close()
			end
			sample("normal", png(x, y, 201, 121))
			sample("preview", png(x, y, 201, 121, true))
			local previous = floors[2]
			game:changeLevel(2, nil, {direct_switch=true})
			assert(game.level == previous, "regenerated cached floor on resume")
			check(game.level, 2)
			resumed = true
			return
		end
		if seq == 0 then
			rng.seed(479)
			math.randomseed(479)
			self.invulnerable = 1
			game.level.qa_visited = true
			_G.collectgarbage = watch
		end
		seq = seq+1
		local last = generation
		started = clock()
		game:changeLevel(route[seq], seq == 5 and "high-peak" or nil, {direct_switch=true})
		elapsed = clock() - started
		assert(generation > last and not core.wait.isWaiting(), "level GC or waiter lifecycle")
		local level, hit = game.level, seq == 3 or seq == 4 or seq >= 8
		assert(game.zone.short_name == (seq < 5 and "trollmire" or "high-peak") and level.level == route[seq])
		assert((level.qa_visited == true) == hit, "unexpected level recreation")
		level.qa_visited = true
		if seq >= 5 and not hit then
			level:setEntitiesList("qa_permanent", {floor=level.level}, true)
			level:setEntitiesList("qa_transient", {floor=level.level})
		end
	end
	function Game:display(...)
		local dlg = self.dialogs[#self.dialogs]
		if (elapsed or resumed) and dlg then
			if dlg.__CLASSNAME == "mod.dialogs.LorePopup" then
				-- Close via the binding so the tooltip is enabled again.
				dlg.key:triggerVirtual("EXIT")
			elseif dismiss[dlg.__CLASSNAME] then
				self:unregisterDialog(dlg)
			end
		end
		local ret = display(self, ...)
		if elapsed and not self.dialogs[1] and not self:getCoroutine("savefilepipe") then
			local p, map = self.player, self.level.map
			assert(not p.dead and map(p.x, p.y, map.ACTOR) == p)
			print("QA pace level", seq, elapsed, clock()-started, math.floor(gc("count")))
			started, elapsed = nil, nil
		end
		if seq == #route and not started and finished == generation and _G.collectgarbage == watch then
			_G.collectgarbage = gc
			print("QA pace collected", steps, maxStep, math.floor(gc("count")))
		end
		if resumed and not self.dialogs[1] and not self:getCoroutine("savefilepipe") then
			local p, map = self.player, self.level.map
			assert(not p.dead and map(p.x, p.y, map.ACTOR) == p and not core.wait.isWaiting())
			resumed = nil
			print("QA pace resumed", self.level.level)
		end
		return ret
	end
end)
