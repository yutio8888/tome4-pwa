-- Executed as a disposable test add-on in the actual Emscripten VM.
local function upvalue(fn, key)
	for i = 1, 60 do
		local name, value = debug.getupvalue(fn, i)
		if name == key then return value end
		if not name then break end
	end
	error("Missing upvalue: "..key)
end

local function checkEntityResolution()
	-- Resolution skips scalar values inside the VM. Iteration must retain
	-- the original key identity and order, including the boolean false.
	local Entity = require "engine.Entity"
	local each = assert(upvalue(Entity.resolve, "tablePairs"))
	local source = {[false]={}, [1]="skip", [2]={}, [{}]={}, other={}, number=3, fn=print}
	local expected, n = {}, 0
	for k, v in pairs(source) do
		if type(v) == "table" then expected[#expected+1] = k end
	end
	for k, v in each(source) do
		n = n+1
		assert(k == expected[n] and v == source[k])
	end
	assert(n == 4 and not core.browser.isBuiltinPairs(pairs, next, tostring))
	-- A module or add-on can replace pairs after the class has loaded.
	local env = getfenv(Entity.resolve)
	local old, visited = rawget(env, "pairs"), false
	local custom = setmetatable({__ATOMIC=true}, {__index=function(_, k)
		if k == "__resolver" then visited = true end
	end})
	env.pairs = function(t)
		assert(t == source)
		return next, {custom=custom}, nil
	end
	Entity.resolve({}, source, false, {})
	env.pairs = old
	assert(visited)

	-- Only skip walks whose recursive calls cannot run custom code.
	local plain = assert(core.browser.hasStaticProperties)
	assert(upvalue(Entity.resolve, "staticProps") == plain)
	local methods = {resolve=Entity.resolve}
	local grid = setmetatable({__CLASSNAME="mod.class.Grid", unique=true, name="sample",
		nice_tiler={base={"FLOOR", 20, 0, 12}}, __particles={}}, {__index=methods})
	local identified, leveled, calls = 0, 0, 0
	function grid:resolveIdentify() identified = identified+1 end
	function grid:resolveLevel() leveled = leveled+1 end
	assert(plain(grid, Entity.resolve))
	grid:resolve()
	grid:resolve(nil, true)
	assert(identified == 1 and leveled == 1 and grid.unique == "sample")
	local base = grid.nice_tiler.base
	base.rule = {__resolver="qa_missing_resolver"}
	assert(not plain(grid, Entity.resolve))
	local ok, err = pcall(grid.resolve, grid)
	assert(not ok and tostring(err):find("qa_missing_resolver", 1, true))
	base.rule = nil
	base[5] = {}
	assert(not plain(grid, Entity.resolve))
	base[5] = nil
	base.loop = base
	assert(not plain(grid, Entity.resolve))
	base.loop = nil
	base.deep = {one={two={}}}
	assert(not plain(grid, Entity.resolve))
	base.deep = nil
	base.many = {}
	for i = 1, 129 do base.many[i] = true end
	assert(not plain(grid, Entity.resolve))
	base.many = nil
	setmetatable(base, {__index=function() error("unexpected lookup") end})
	assert(not plain(grid, Entity.resolve))
	setmetatable(base, nil)
	methods.resolve = function() calls = calls+1 end
	assert(not plain(grid, Entity.resolve))
	Entity.resolve(grid)
	assert(calls == 2)
	methods.resolve = Entity.resolve
	local clone = table.clone
	table.clone = function(...) calls = calls+1 return clone(...) end
	grid:resolve()
	table.clone = clone
	assert(calls == 5 and plain(grid, Entity.resolve))
	local visitedGrid = false
	env.pairs = function(t)
		if t == grid then visitedGrid = true end
		return next, t, nil
	end
	grid:resolve()
	env.pairs = old
	assert(visitedGrid, "ignored grid iterator override")
	setmetatable(grid, {__index=function() error("unexpected lookup") end})
	assert(not plain(grid, Entity.resolve))
end

local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Astar, Map, Actor = require "engine.Astar", require "engine.Map", require "engine.Actor"
	local Target = require "engine.Target"
	local Effects = require "engine.interface.ActorTemporaryEffects"
	checkEntityResolution()
	-- Generator diagnostics also run on stock Lua, where %s rejects tables.
	local marker = setmetatable({__ATOMIC=true}, {__tostring=function() return "marker" end})
	assert(string.fromValue(marker) == '{"marker, ATOMIC"}')
	local rich = tstring{{"color", "GOLD"}, "message", {"color", "LAST"}}
	assert(("%s"):tformat(rich) == "#GOLD#message#LAST#")
	rich[2] = ("abc"):rep(100)
	assert(("%s:%03d:%.3s"):format(rich, 9, marker) == rich:toString()..":009:mar")
	assert(("%s,%s,%s"):format(nil, true, false) == "nil,true,false")
	assert(("%s"):format({}):sub(1, 7) == "table: ")
	assert(not pcall(string.format, "%s"))
	local bad_meta = setmetatable({}, {__tostring=function() return {} end})
	assert(not pcall(string.format, "%s", bad_meta))
	assert(not pcall(string.format, "%d", marker))
	assert(pairs({}) == next and core.browser.isBuiltinPairs(pairs, next))
	assert(not core.browser.isBuiltinPairs(coroutine.wrap(function() end), next))
	assert(not core.browser.isBuiltinPairs(pairs, function() end))
	assert(upvalue(Effects.timedEffects, "trusted"))
	local NPC = require "mod.class.NPC"
	local TomeActor = require "mod.class.Actor"
	local TomeGrid = require "mod.class.Grid"
	assert(upvalue(NPC.seen_by, "stockHasEffect") == TomeActor.hasEffect,
		"NPC.seen_by stockHasEffect fast path did not activate on Lua 5.1")

	-- Verify Actor:reactionToward fast path & override fallbacks
	do
		local p = setmetatable({ name = "hero", faction = "players" }, { __index = TomeActor })
		local e = setmetatable({ name = "foe", faction = "enemies" }, { __index = TomeActor })
		local ally = setmetatable({ name = "ally", faction = "players" }, { __index = TomeActor })
		assert(p:reactionToward(ally) == 100 and p:reactionToward(e) == -100 and e:reactionToward(p) == -100)
		local summ = setmetatable({ name = "pet", faction = "enemies", summoner = p }, { __index = TomeActor })
		assert(p:reactionToward(summ) == 100 and summ:reactionToward(e) == -100)
		summ.hated_by_summoner = 1
		assert(p:reactionToward(summ) == -100 and summ:reactionToward(p) == -100)
		summ.hated_by_summoner = 0
		assert(p:reactionToward(summ) == 100)
		ally.hates_everybody = 1
		assert(p:reactionToward(ally) == -100 and ally:reactionToward(ally) == 100)
		ally.hates_everybody = nil
		p.reaction_actor = { ally = -120 }
		assert(p:reactionToward(ally) == -20 and ally:reactionToward(p) == -20)
		p.reaction_actor = { ally = -250 }
		assert(p:reactionToward(ally) == -100)
		p.reaction_actor = nil
		-- Overridden attr and reactionToward must bypass fast paths cleanly
		local custom = setmetatable({ name = "custom", faction = "players",
			attr = function(self, k) return k == "hates_everybody" and 1 or nil end }, { __index = TomeActor })
		assert(p:reactionToward(custom) == -100)
		local custom2 = setmetatable({ name = "custom2", faction = "players",
			reactionToward = function() return -42 end }, { __index = TomeActor })
		assert(p:reactionToward(custom2) == -42)
	end

	-- Verify Grid:block_move(x, y) fast path for nil actor
	do
		local g_floor = setmetatable({ does_block_move = false }, { __index = TomeGrid })
		local g_wall = setmetatable({ does_block_move = true }, { __index = TomeGrid })
		local g_door = setmetatable({ does_block_move = false, door_opened = "FLOOR" }, { __index = TomeGrid })
		assert(g_floor:block_move(0, 0) == false)
		assert(g_wall:block_move(0, 0) == true)
		assert(g_door:block_move(0, 0) == true)
	end
	local n = 0
	for _ in pairs(upvalue(Target.getType, "plans")) do n = n + 1 end
	assert(n == 7, "Target plans did not initialize")

	local w, h = 50, 75
	local map = setmetatable({w=w, h=h, map={}, path_strings={}, path_strings_computed={},
		_fovcache={path_caches={}}}, {__index=Map})
	map:addPathString("")
	local cache = map._fovcache.path_caches[""]
	local wall, floor = {block_move=true}, {block_move=false}
	for y = 0, h-1 do for x = 0, w-1 do
		map.map[x+y*w] = {[Map.TERRAIN]=x == w/2 and wall or floor}
		cache:set(x, y, x == w/2)
	end end
	local route = Astar.new(map, setmetatable({ai_state={}}, {__index=Actor}))
	local function blocked()
		-- Only instrument the fixture coroutine. Keep the engine's own hook.
		local reads = 0
		local task = coroutine.create(function() return route:calc(0, 0, w-1, h-3) end)
		debug.sethook(task, function()
			if debug.getinfo(2, "f").func == cache.get then reads = reads + 1 end
		end, "c")
		local ok, result = coroutine.resume(task)
		debug.sethook(task)
		assert(ok, result)
		assert(not result and coroutine.status(task) == "dead")
		return reads
	end
	local first, second = blocked(), blocked()
	assert(first > w*h and second == 1, "No cached unreachable result")
	for _, key in ipairs{"next", "pairs"} do
		local saved = _G[key]
		_G[key] = function(...) return saved(...) end
		local ok, reads = pcall(blocked)
		_G[key] = saved
		assert(ok, reads)
		assert(reads > 1, "Reused a proof with a replacement "..key)
	end
	map.map[w/2+4*w][Map.TERRAIN] = floor
	cache:set(w/2, 4, false)
	local path = assert(route:calc(0, 0, w-1, h-3), "Stale result after opening wall")
	local x, y = route:calcFirstStep(0, 0, w-1, h-3)
	assert(path[1].x == x and path[1].y == y)

	-- Verify C map_set_z_callback bounds checks & timedEffects zero-alloc fast path in Wasm VM
	do
		local cmap = core.map.newMap(4, 4, 0, 0, 4, 4, 32, 32, 4, 0)
		local noop_cb = function() end
		assert(pcall(cmap.zCallback, cmap, 0, noop_cb))
		assert(pcall(cmap.zCallback, cmap, 3, noop_cb))
		assert(pcall(cmap.zCallback, cmap, 0, nil))
		assert(pcall(cmap.zCallback, cmap, 3, nil))
		for _, bad in ipairs{-1, 4, 1.5, 0/0, math.huge, -math.huge} do
			assert(not pcall(cmap.zCallback, cmap, bad, noop_cb), "expected zCallback error for z=" .. tostring(bad))
			assert(not pcall(cmap.zCallback, cmap, bad, nil), "expected zCallback unset error for z=" .. tostring(bad))
		end
		local layers = setmetatable({_map=cmap, zdepth=4, _z_cb_fn=noop_cb,
			_z_cb_active={}, z_particles={}, z_effects={}}, {__index=Map})
		for z = 0, 3 do layers.z_particles[z], layers.z_effects[z] = {}, {} end
		layers:syncAllZCallbacks()
		assert(not next(layers._z_cb_active), "empty stock layers are still registered")
		layers.displayParticles = noop_cb
		layers:syncAllZCallbacks()
		for z = 0, 3 do assert(layers._z_cb_active[z], "missed add-on particle hook") end
		layers.displayParticles = nil
		layers:syncAllZCallbacks()
		assert(not next(layers._z_cb_active), "stale add-on particle hook")
		layers.z_effects[1][marker], layers.z_particles[3][marker] = true, true
		layers:syncAllZCallbacks()
		for z = 0, 3 do assert((not not layers._z_cb_active[z]) == (z == 1 or z == 3)) end
		layers.z_effects[1][marker], layers.z_particles[3][marker] = nil, nil
		layers:syncAllZCallbacks()
		assert(not next(layers._z_cb_active), "stale direct queue entries")
		local reads = 0
		setmetatable(layers, {__index=function(_, key)
			if key == "syncZCallback" then reads = reads + 1 end
			return Map[key]
		end})
		layers:syncAllZCallbacks()
		assert(reads == 4, "dynamic layer lookup was bypassed")
		for z = 0, 3 do assert(layers._z_cb_active[z], "missed dynamic layer") end
		local orig_defs = Effects.tempeffect_def
		Effects.tempeffect_def = { __TEST_AURA = { decrease = 0 } }
		local dummy = setmetatable({ tmp = { __TEST_AURA = { dur = 10 } } }, { __index = Effects })
		-- The loader's instruction hook can draw a wait dialog in the
		-- middle of the sample. Isolate only this fixed-length loop, leaving
		-- the engine thread's hook and the zero-allocation check intact.
		local sample = coroutine.create(function()
			local function run200()
				for _ = 1, 200 do dummy:timedEffects() end
			end
			run200() -- warm the exact same stack after the full collection
			local before = collectgarbage("count")
			run200()
			return before, collectgarbage("count")
		end)
		debug.sethook(sample)
		collectgarbage("collect")
		collectgarbage("stop")
		local ok, m0, m1 = coroutine.resume(sample)
		collectgarbage("restart")
		Effects.tempeffect_def = orig_defs
		assert(ok, m0)
		assert(coroutine.status(sample) == "dead" and dummy.tmp.__TEST_AURA.dur == 10)
		assert(m1 == m0, "Wasm timedEffects permanent-aura fast path allocated "..((m1-m0)*1024).." bytes")
	end
	print("QA hook fast paths PASS", n, first, second, #path)
end)
