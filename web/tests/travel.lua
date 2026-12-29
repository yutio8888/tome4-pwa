-- Temporary campaign for measuring ordinary rest, rest before exploring,
-- pathfinding, interruption and travel while real town NPCs take turns.
local class = require "engine.class"
-- Compare order as well as membership. The AI breaks distance ties in
-- insertion order, and a delayed trap can survive reuse of both waves.
local function verifyFrontier(m)
	-- A line held by a live projectile must only qualify for the compact
	-- campaign save with the original wrapper AND the native line.
	local line = core.fov.line(1, 1, 4, 5, false)
	assert(util.isStockFovLine(line))
	local native = line.line
	line.line = setmetatable({}, {__index=function() error("untrusted line") end})
	assert(not util.isStockFovLine(line))
	line.line = native
	line.__CLASSNAME = false
	assert(not util.isStockFovLine(line))
	line.__CLASSNAME = nil
	local mt = getmetatable(line)
	local proxy = newproxy()
	debug.setmetatable(proxy, mt)
	assert(not util.isStockFovLine(proxy))
	mt.__newindex = function() error("untrusted write") end
	assert(not util.isStockFovLine(line))
	mt.__newindex = nil
	mt.__index = function() error("untrusted wrapper") end
	assert(not util.isStockFovLine(line))

	local function upvalue(f, key)
		for i = 1, 60 do
			local name, value = debug.getupvalue(f, i)
			if name == key then return value end
			if not name then break end
		end
		error("missing upvalue "..key)
	end
	local explore = require("mod.class.interface.PlayerExplore").autoExplore
	upvalue(explore, "generateNodeFunctions")()
	local original = upvalue(explore, "getNextNodes")
	local factory = upvalue(explore, "squareFrontier")
	local expand = assert(factory(m))
	assert(not factory{w=2,h=40} and not factory{w=65,h=2})
	local function equal(a, b)
		for field = 0, 4 do assert(a[field] == b[field], "frontier field "..field) end
	end
	local function compare(nodes)
		local reference = {{}, {}}
		for _, node in ipairs(nodes) do original[node[4]](node, reference[1], reference[2]) end
		local fast = expand(nodes)
		for group = 1, 2 do
			assert(fast[group].n == #reference[group])
			for i, node in ipairs(reference[group]) do equal(node, fast[group][i]) end
		end
		return fast
	end
	local mixed = {}
	for dir = 1, 9 do
		local dx, dy = (dir-1)%3-1, 1-math.floor((dir-1)/3)
		for _, x in ipairs{0, 1, m.w-2, m.w-1} do
			for _, y in ipairs{0, 1, m.h-2, m.h-1} do
				-- Directional generators assume that the predecessor exists.
				if m:isBound(x-dx, y-dy) then
					local node = {[0]=x, y, x+y*m.w, dir+67, dir}
					compare{node}
					mixed[#mixed+1] = node
				end
			end
		end
	end
	local candidate = compare(mixed)[1][1]
	local delayed = upvalue(explore, "keepNode")(candidate)
	local copy = {[0]=candidate[0], unpack(candidate)}
	compare{}
	compare{{[0]=2, 3, 2+3*m.w, 0, 5}}
	assert(candidate[3] ~= copy[3])
	equal(delayed, copy)

	local readers = require("engine.Map").exploreArrays
	local cells, seen = readers(m)
	assert(cells == m.map and seen == m.has_seens)
	for _, test in ipairs{{m,"__call"}, {seen,"__call"}, {seen,"__index"}} do
		local mt, key = getmetatable(test[1]), test[2]
		local original = mt[key]
		mt[key] = function() error("invoked custom reader while probing") end
		local accepted = readers(m)
		mt[key] = original
		assert(not accepted and readers(m))
	end
	return #mixed
end

-- Repeated digging must not invalidate the wall shared with a remote
-- cell. Compare the live sight, ESP and path caches with a full rebuild.
local function verifyTerrain(level, m, floor, y)
	local tiles, x = game.nicer_tiles, 12
	assert(m:canRefreshTerrainLocally())
	local path = "return {can_pass={}}"
	m:addPathString(path)
	local wall = floor:clone()
	wall.type, wall.image, wall.add_displays = "wall", "terrain/granite_wall_top_01.png", nil
	wall.does_block_move, wall.block_sight, wall.block_esp = true, true, true
	wall:removeAllMOs(true)
	for i = x-4,x+4 do for j = y-4,y+4 do m(i,j,m.TERRAIN,wall) end end
	m(x+6,y,m.TERRAIN,wall)
	local shared = wall._mo
	local function check(blocked)
		local cache = m._fovcache
		assert(cache.block_sight:get(x,y) == blocked and cache.block_esp:get(x,y) == blocked)
		assert(cache.path_caches[path]:get(x,y) == blocked)
		assert((not not m:checkAllEntities(x,y,"block_sight",game.player)) == blocked)
		assert(m(x+6,y,m.TERRAIN)._mo == shared and shared:isValid())
	end
	local elapsed = 0
	for _, blocked in ipairs{false, true} do
		local t = core.game.getTime()
		for i = x-1,x+1 do for j = y-1,y+1 do
			m(i,j,m.TERRAIN,blocked and wall or floor)
			tiles:updateAround(level,i,j)
		end end
		elapsed = elapsed + core.game.getTime() - t
		assert(m(x-3,y,m.TERRAIN).__oa_base == wall)
		check(blocked)
		m:redisplay()
		check(blocked)
	end
	for i = x-4,x+4 do for j = y-4,y+4 do m(i,j,m.TERRAIN,floor) end end
	m(x+6,y,m.TERRAIN,floor)
	local full = 0
	local original = m.redisplay
	m.redisplay = function(self) full = full + 1; original(self) end
	tiles:updateAround(level,x,y)
	m.redisplay = nil
	assert(full == 1, "lost custom map redisplay")
	wall.block_sight = function() return true end
	m(x,y,m.TERRAIN,wall)
	assert(not m:canRefreshTerrainLocally(), "dynamic sight")
	m(x,y,m.TERRAIN,floor)
	assert(m:canRefreshTerrainLocally())
	return elapsed
end

-- Exercise the active HUD's insets without moving the live camera or player.
local function verifyDesktopEdges(m)
	if core.browser.touch or not core.browser.displaySize then return end
	local view = setmetatable({_map={setScroll=function() end}}, {__index=m})
	local margin = config.settings.tome.scroll_dist
	local panels = game.uiset.sizes
	for _,x in ipairs{0, m.w-1} do
		for _,y in ipairs{0, math.floor(m.h/2), m.h-1} do
			view:moveViewSurround(x, y, margin, margin)
			local px, py = view:getTileToScreen(x, y, true)
			assert(px >= 0 and py >= 0 and px < game.w and py < game.h, "player off screen")
			local tx, ty = view:getMouseTile(px, py)
			assert(tx == x and ty == y, "misaligned mouse at map edge")
			for name,box in pairs(panels) do
				assert(px < box.x1 or px >= box.x2 or py < box.y1 or py >= box.y2,
					"player covered by " .. name)
			end
			if x == 0 and y == math.floor(m.h/2) then
				assert(view.mx == 0, "unnecessary west edge padding: " .. view.mx)
			end
		end
	end
	print("QA hook desktop edges", game.w, game.h)
end

class:bindHook("ToME:load", function()
	local Game, Player = require "mod.class.Game", require "mod.class.Player"
	local wait, display, moved, act = Player.waitTurn, Game.display, Player.runMoved, Player.act
	local now = core.game.getTime
	local phases = {"setup", "rest", "before", "explore", "interrupt", "cancel",
		"danger-rest", "danger-move", "town", "town-rest", "town-explore"}
	local phase, active, start, base, steps, rests = 0
	local row, left, right
	local town, actions, enemy

	local function setup(p)
		local l, m = game.level, game.level.map
		verifyDesktopEdges(m)
		row, left, right = math.floor(m.h/2), 2, m.w-3
		-- Remove encounters and random scenery only in the test level.
		for i = #l.e_array,1,-1 do
			local e = l.e_array[i]
			if e ~= p then l:removeEntity(e) end
		end
		local floor = assert(game.zone.grid_list.FLOOR)
		for y = 0,m.h-1 do for x = 0,m.w-1 do
			m(x,y,m.TERRAIN,floor)
			if m(x,y,m.TRAP) then m:remove(x,y,m.TRAP) end
			while m:getObject(x,y,1) do m:removeObject(x,y,1) end
			m.has_seens(x,y,true)
		end end
		local terrain = verifyTerrain(l,m,floor,row)
		p:move(left,row,true)
		p:playerFOV()
		print("QA pace ready", m.w,m.h,p.x,p.y,config.settings.display_fps,verifyFrontier(m),terrain)
	end

	local function begin(label,p)
		active, start, base, steps, rests = label, now(), game.turn, 0, 0
		actions = 0
		print("QA pace begin", label,p.x,p.y, game:getCoroutine("savefilepipe") and 1 or 0)
	end

	local function command(self, invoke)
		assert(not active)
		phase = phase + 1
		local label = phases[phase]
		if label == "rest" or label == "before" or label == "interrupt" or label == "danger-rest" or label == "town-rest" then
			begin(label,self)
			local turns = label == "interrupt" and 500 or 40
			self.talents_cd[assert(self.T_STUNNING_BLOW)] = turns
			if label == "before" then
				config.settings.tome.rest_before_explore = true
				invoke("RUN_AUTO")
				assert(self.resting and self.resting.rest_before_explore_auto)
			else
				invoke("REST")
				assert(self.resting)
			end
			return
		end
		if label == "explore" or label == "cancel" or label == "danger-move" or label == "town-explore" then
			local m = game.level.map
			if label == "town-explore" then
				-- Derth is already known. Start in the middle so RUN_AUTO
				-- must find a route back to the real wilderness exit.
				local x,y = util.findFreeGrid(24,24,5,true,{[m.ACTOR]=true,[m.TRAP]=true})
				assert(x and y)
				self:move(x,y,true)
				assert(self.x == x and self.y == y)
				self:playerFOV()
			else
				assert(self.x == left)
				m.has_seens(right,row,false)
			end
			self.talents_cd[self.T_STUNNING_BLOW] = nil
			begin(label,self)
			config.settings.tome.rest_before_explore = false
			invoke("RUN_AUTO")
			assert(self.running and self.running.explore)
			return
		end
		error("unexpected travel command")
	end

	function Player:waitTurn(...)
		if self ~= game.player then return wait(self,...) end
		if phase == 0 then
			phase = 1
			setup(self)
			if not util.isMobileUI() then
				-- The desktop test uses the real R and Z bindings. Set up
				-- each scenario only when the expected key is dispatched.
				local function watch(action)
					local original = assert(game.key.virtuals[action])
					game.key.virtuals[action] = function()
						command(self, function(expected)
							assert(action == expected)
							original()
						end)
					end
				end
				watch("REST")
				watch("RUN_AUTO")
			end
			return
		end
		if phases[phase+1] == "town" and not active then
			phase = phase+1
			rng.seed(417)
			math.randomseed(417)
			game:changeLevel(1,"town-derth",{direct_switch=true})
			assert(game.zone.short_name == "town-derth")
			local NPC = require "mod.class.NPC"
			local act = NPC.act
			function NPC:act(...)
				if active then actions = actions+1 end
				return act(self,...)
			end
			town = true
			return
		end
		assert(util.isMobileUI())
		command(self, function(key) game.key:triggerVirtual(key) end)
	end

	-- Reveal a real hostile before the fifth decision. Leave spotHostiles,
	-- restCheck, runCheck and the stop handlers in charge of the result.
	function Player:act(...)
		if self == game.player and not enemy and
			((active == "danger-rest" and self.resting and self.resting.cnt == 4)
			or (active == "danger-move" and steps == 4)) then
			enemy = require("mod.class.NPC").new{
				name="Sentry", type="training", subtype="dummy", faction="enemies",
				display="T", color=colors.GREY, image="npc/lure.png", desc="Sentry",
				level_range={1,1}, max_life=10000, life_rating=0, never_move=1,
			}
			enemy:resolve()
			enemy:resolve(nil, true)
			game.zone:addEntity(game.level, enemy, "actor", self.x, self.y+1)
			enemy.energy.value = -100000
			self:playerFOV()
			assert(self:reactionToward(enemy) < 0 and self:canSee(enemy) and game.level.map.seens(enemy.x, enemy.y))
		end
		return act(self,...)
	end

	local stop = Player.restStop
	function Player:restStop(...)
		if self == game.player and self.resting then rests = self.resting.cnt end
		return stop(self,...)
	end
	function Player:runMoved(...)
		if self == game.player and active then
			steps = steps+1
			print("QA pace step",steps,self.x,self.y)
		end
		return moved(self,...)
	end
	function Game:display(...)
		local result = display(self,...)
		if town and self == game and self.paused and not self.dialogs[1] and not self:getCoroutine("savefilepipe") then
			town = nil
			print("QA hook town", self.zone.short_name)
		end
		if active and self == game and self.paused and not self._tick_slice_state and not self._tick_time_sliced
			and self.player:enoughEnergy() and not self.player.resting and not self.player.running then
			local p = self.player
			if active == "town-explore" then
				local map = self.level.map
				assert(map(p.x,p.y,map.TERRAIN).change_zone, "missed town exit")
			end
			print("QA pace end",active,now()-start,self.turn-base,rests,steps,p.x,p.y,actions)
			if active == "danger-rest" or active == "danger-move" then
				assert(enemy and self.turn-base == 40, "failed to stop on the first turn with a visible enemy")
				self.level:removeEntity(enemy)
				enemy = nil
			end
			if active == "explore" or active == "cancel" then
				p:move(left,row,true)
				p:playerFOV()
			end
			active = nil
		end
		return result
	end
end)
