-- Batch 61 root-cause regression tests for savefile self-reference corruption:
-- 1. Parent NPC with combat.self, fov.actors[self], fov.actors_dist[1], and inven child before __CLASSNAME
-- 2. Mutual NPC FOV back-references before __CLASSNAME (wolf <-> snake)
-- 3. Legacy fallback (no setLoaded -> class.LOAD_SELF in keys, values, key+value, cycles, and root isolation)
-- 4. Actor:loaded() self-healing on already-corrupted saves + real NPC:die()

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("  PASS: " .. name)
	else
		failed = failed + 1
		print("  FAIL: " .. name .. "\n    " .. tostring(err))
	end
end

local function assert_eq(a, b, msg)
	if a ~= b then
		error((msg or "assert_eq") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
	end
end

local function assert_true(v, msg)
	if not v then
		error((msg or "assert_true") .. ": expected truthy, got " .. tostring(v), 2)
	end
end

--------------------------------------------------------------------------------
-- Virtual filesystem & engine stubs
--------------------------------------------------------------------------------
_G._t = function(s) return s end
_G.config = { settings = {} }
_G.util = {
	steamCanCloud = function() return false end,
	send_error_backtrace = function() end,
	getval = function(v, ...)
		if type(v) == "function" then return v(...) end
		return v
	end,
}
_G.core = {
	serial = {
		checkFormat = function() return true end,
	},
	wait = {
		manualTick = function() end,
	},
	display = {
		forceRedraw = function() end,
	},
}

local vfs_files = {}
_G.fs = {
	open = function(path, mode)
		local data = vfs_files[path]
		if not data then return nil end
		local done = false
		return {
			read = function()
				if done then return nil end
				done = true
				return data
			end,
			close = function() end,
		}
	end,
}

package.preload["engine.ui.Dialog"] = function() return {} end

-- Load real engine.class and engine.Savefile
require("engine.class")
local Savefile = require("engine.Savefile")

-- Dummy classes referenced by serialized chunks
local DummyNPC = { __CLASSNAME = "test.DummyNPC", reactionToward = function() return 0 end }
local DummyObject = { __CLASSNAME = "test.DummyObject" }
local DummyLegacy = { __CLASSNAME = "test.DummyLegacy" }
package.preload["test.DummyNPC"] = function() return DummyNPC end
package.preload["test.DummyObject"] = function() return DummyObject end
package.preload["test.DummyLegacy"] = function() return DummyLegacy end

print("Running Batch 61 savefile self-reference & Actor:loaded() tests...")

--------------------------------------------------------------------------------
-- 1. Exact reproduction: parent NPC + child inventory item before __CLASSNAME
--------------------------------------------------------------------------------
test("Parent NPC self-refs (combat.self, fov.actors[self], fov.actors_dist[1]) survive child back-ref before __CLASSNAME", function()
	local sf = Savefile.new("test_save_1")
	vfs_files = {
		["/tmp/loadsave/391"] = [[
d={}
setLoaded('391', d)
d["combat"]={["self"]=loadObject('391'), ["dam"]=5}
d["fov"]={["actors"]={[loadObject('391')]={["sqdist"]=0}}, ["actors_dist"]={[1]=loadObject('391')}}
d["inven"]={[1]={[1]=loadObject('424')}}
d["__CLASSNAME"]="test.DummyNPC"
return d
]],
		["/tmp/loadsave/424"] = [[
d={}
setLoaded('424', d)
d["name"]="spinel"
d["in_inven"]={["actor"]=loadObject('391')}
d["__CLASSNAME"]="test.DummyObject"
return d
]],
	}

	local npc = sf:loadReal("391")
	assert_true(npc ~= nil, "npc loaded")
	local item = npc.inven[1][1]
	assert_true(item ~= nil, "child item loaded")
	assert_eq(item.name, "spinel", "child item name")
	assert_eq(item.in_inven.actor, npc, "child back-ref points to parent npc")

	-- Critical invariants: NONE of parent's self-refs were overwritten by child item!
	assert_eq(npc.combat.self, npc, "npc.combat.self == npc")
	assert_eq(npc.fov.actors_dist[1], npc, "npc.fov.actors_dist[1] == npc")
	assert_true(npc.fov.actors[npc] ~= nil, "npc.fov.actors[npc] exists")
	assert_eq(npc.fov.actors[npc].sqdist, 0, "npc.fov.actors[npc].sqdist == 0")
	assert_eq(npc.fov.actors[class.LOAD_SELF], nil, "no stray LOAD_SELF key in fov.actors")

	local key_count = 0
	for k in pairs(npc.fov.actors) do
		key_count = key_count + 1
		assert_eq(k, npc, "only key in fov.actors is npc")
	end
	assert_eq(key_count, 1, "exactly 1 key in fov.actors")
	sf:close()
end)

--------------------------------------------------------------------------------
-- 2. Mutual NPC FOV back-references before __CLASSNAME (wolf <-> snake)
--------------------------------------------------------------------------------
test("Mutual NPC FOV back-references before __CLASSNAME resolve cleanly without cross-corruption", function()
	local sf = Savefile.new("test_save_2")
	vfs_files = {
		["/tmp/loadsave/wolf"] = [[
d={}
setLoaded('wolf', d)
d["name"]="wolf"
d["combat"]={["self"]=loadObject('wolf')}
d["fov"]={
	["actors"]={[loadObject('wolf')]={["sqdist"]=0}, [loadObject('snake')]={["sqdist"]=4}},
	["actors_dist"]={[1]=loadObject('wolf'), [2]=loadObject('snake')}
}
d["__CLASSNAME"]="test.DummyNPC"
return d
]],
		["/tmp/loadsave/snake"] = [[
d={}
setLoaded('snake', d)
d["name"]="snake"
d["combat"]={["self"]=loadObject('snake')}
d["fov"]={
	["actors"]={[loadObject('snake')]={["sqdist"]=0}, [loadObject('wolf')]={["sqdist"]=4}},
	["actors_dist"]={[1]=loadObject('snake'), [2]=loadObject('wolf')}
}
d["__CLASSNAME"]="test.DummyNPC"
return d
]],
	}

	local wolf = sf:loadReal("wolf")
	local snake = wolf.fov.actors_dist[2]
	assert_eq(wolf.name, "wolf", "wolf name")
	assert_eq(snake.name, "snake", "snake name")
	assert_eq(wolf.combat.self, wolf, "wolf.combat.self == wolf")
	assert_eq(snake.combat.self, snake, "snake.combat.self == snake")
	assert_eq(wolf.fov.actors_dist[1], wolf, "wolf.fov.actors_dist[1] == wolf")
	assert_eq(wolf.fov.actors_dist[2], snake, "wolf.fov.actors_dist[2] == snake")
	assert_eq(snake.fov.actors_dist[1], snake, "snake.fov.actors_dist[1] == snake")
	assert_eq(snake.fov.actors_dist[2], wolf, "snake.fov.actors_dist[2] == wolf")
	assert_eq(wolf.fov.actors[wolf].sqdist, 0, "wolf sees self at 0")
	assert_eq(wolf.fov.actors[snake].sqdist, 4, "wolf sees snake at 4")
	assert_eq(snake.fov.actors[snake].sqdist, 0, "snake sees self at 0")
	assert_eq(snake.fov.actors[wolf].sqdist, 4, "snake sees wolf at 4")
	sf:close()
end)

--------------------------------------------------------------------------------
-- 3. Legacy fallback (no setLoaded -> LOAD_SELF in values, keys, key+value, cycles, root boundary)
--------------------------------------------------------------------------------
test("Legacy LOAD_SELF chunks resolve values, table keys, key+value, cycles, and respect in-flight root boundary", function()
	local sf = Savefile.new("test_save_3")
	vfs_files = {
		["/tmp/loadsave/parent_root"] = [[
d={}
setLoaded('parent_root', d)
d["sentinel"]={["val"]=loadObject('parent_root')}
d["child"]=loadObject('legacy_child')
d["__CLASSNAME"]="test.DummyNPC"
return d
]],
		["/tmp/loadsave/legacy_child"] = [[
d={}
-- Intentionally omit setLoaded('legacy_child', d) so loadObject('legacy_child') returns class.LOAD_SELF
d["self_val"]=loadObject('legacy_child')
d["by_key"]={[loadObject('legacy_child')]="ok_key"}
d["both_kv"]={[loadObject('legacy_child')]=loadObject('legacy_child')}
local cyc = {}
cyc.loop = cyc
cyc.me = loadObject('legacy_child')
d["cyclic"] = cyc
-- Back-reference to half-loaded parent_root (whose __CLASSNAME is not yet assigned)
d["parent_ref"] = loadObject('parent_root')
d["__CLASSNAME"]="test.DummyLegacy"
return d
]],
	}

	local parent = sf:loadReal("parent_root")
	local child = parent.child
	assert_true(child ~= nil, "legacy child loaded")
	assert_eq(child.self_val, child, "legacy LOAD_SELF value resolved")
	assert_eq(child.by_key[child], "ok_key", "legacy LOAD_SELF key resolved")
	assert_eq(child.by_key[class.LOAD_SELF], nil, "legacy LOAD_SELF key removed")
	assert_eq(child.both_kv[child], child, "legacy LOAD_SELF key+value both resolved")
	assert_eq(child.both_kv[class.LOAD_SELF], nil, "legacy LOAD_SELF key+value old key removed")
	assert_eq(child.cyclic.me, child, "legacy LOAD_SELF inside cyclic subtable resolved")
	assert_eq(child.cyclic.loop, child.cyclic, "cycle preserved without infinite recursion")
	assert_eq(child.parent_ref, parent, "child back-ref points to parent")
	assert_eq(parent.sentinel.val, parent, "parent root boundary prevented child resolveSelf from corrupting parent")
	sf:close()
end)

--------------------------------------------------------------------------------
-- 4. Actor:loaded() self-healing on pre-corrupted save + real NPC:die()
--------------------------------------------------------------------------------
test("Actor:loaded() self-heals corrupted fov.actors_dist, fov.actors, and combat.self; real NPC:die() succeeds", function()
	-- Extract and verify the real mod.class.Actor:loaded() implementation directly
	-- by loading Actor.lua's loaded() function in an isolated environment or via chunk
	local src_file = assert(io.open("game/modules/tome/class/Actor.lua", "r"))
	local actor_src = src_file:read("*a")
	src_file:close()

	local loaded_body = actor_src:match("(function _M:_sanitizeLoadedState%(%).-\nend)\n\nfunction _M:altered")
	assert_true(loaded_body ~= nil, "found _sanitizeLoadedState() + loaded() in game/modules/tome/class/Actor.lua")

	local engine_actor_loaded_called = 0
	local env = {
		_M = {},
		engine = {
			Actor = {
				loaded = function() engine_actor_loaded_called = engine_actor_loaded_called + 1 end,
			},
			Savefile = engine.Savefile,
		},
		type = type,
		pairs = pairs,
		rawget = rawget,
		math = math,
		table = table,
		getmetatable = getmetatable,
		setmetatable = setmetatable,
	}
	local fn = assert(loadstring(loaded_body, "Actor_loaded"))
	setfenv(fn, env)
	fn()
	local actor_loaded = env._M.loaded
	local actor_sanitize = env._M._sanitizeLoadedState
	assert_true(type(actor_loaded) == "function", "compiled Actor:loaded()")
	assert_true(type(actor_sanitize) == "function", "compiled Actor:_sanitizeLoadedState()")

	local spinel = { name = "spinel", __CLASSNAME = "mod.class.Object" }
	local stray_empty_key = {}
	local ally1 = {
		name = "ally1",
		__CLASSNAME = "mod.class.NPC",
		dead = false,
		reactionToward = function() return 100 end,
		checkAngered = function(self) self.angered = true end,
	}
	local ally2 = {
		name = "ally2",
		__CLASSNAME = "mod.class.NPC",
		dead = false,
		reactionToward = function() return 100 end,
		checkAngered = function(self) self.angered = true end,
	}
	local ally3 = {
		name = "ally3",
		__CLASSNAME = "mod.class.NPC",
		dead = false,
		reactionToward = function() return 100 end,
		checkAngered = function(self) self.angered = true end,
	}

	local regen_called = 0
	local npc = {
		name = "corrupted_ooze",
		__CLASSNAME = "mod.class.NPC",
		dead = false,
		faction = "enemies",
		rank = 1,
		fov_computed = true,
		fov_last_x = 12,
		fov_last_y = 34,
		fov = {
			actors_dist = { spinel, ally1, ally2, ally3 },
			actors = {
				[stray_empty_key] = { sqdist = 0 },
				[ally1] = { sqdist = 2 },
				[ally2] = { sqdist = 5 },
			},
		},
		combat = { self = spinel, dam = 4 },
		special_combat = { self = spinel, dam = 2 },
		reactionToward = function(_, target)
			if target == ally1 or target == ally2 or target == ally3 then return 100 end
			return -100
		end,
		attr = function() return false end,
		recomputeRegenResources = function() regen_called = regen_called + 1 end,
		_sanitizeLoadedState = actor_sanitize,
	}

	actor_loaded(npc)

	assert_eq(engine_actor_loaded_called, 1, "engine.Actor.loaded called")
	assert_eq(regen_called, 1, "recomputeRegenResources called")
	assert_eq(#npc.fov.actors_dist, 3, "corrupted spinel removed from fov.actors_dist")
	assert_eq(npc.fov.actors_dist[1], ally1, "valid actor 1 preserved in order")
	assert_eq(npc.fov.actors_dist[2], ally2, "valid actor 2 preserved in order")
	assert_eq(npc.fov.actors_dist[3], ally3, "valid actor 3 preserved in order")
	assert_eq(npc.fov.actors[stray_empty_key], nil, "stray {} key removed from fov.actors")
	assert_true(npc.fov.actors[ally1] ~= nil, "valid ally1 preserved in fov.actors")
	assert_true(npc.fov.actors[ally2] ~= nil, "valid ally2 preserved in fov.actors")
	assert_eq(getmetatable(npc.fov.actors).__mode, "k", "fov.actors has weak-key metatable")
	assert_eq(getmetatable(npc.fov.actors_dist).__mode, "v", "fov.actors_dist has weak-value metatable")
	assert_eq(npc.fov_computed, false, "fov_computed invalidated")
	assert_eq(npc.fov_last_x, -1, "fov_last_x invalidated")
	assert_eq(npc.fov_last_y, -1, "fov_last_y invalidated")
	assert_eq(npc.combat.self, npc, "combat.self repaired to npc")
	assert_eq(npc.special_combat.self, npc, "special_combat.self repaired to npc")

	-- Now verify real NPC:die() succeeds on this healed NPC and alerts all 3 allies
	local ActorStub = { die = function() return true end }
	_G.mod = { class = { Actor = ActorStub } }
	package.preload["mod.class.Actor"] = function() return ActorStub end
	package.preload["engine.Faction"] = function()
		return { get = function() return nil end, factionReaction = function() return 0 end, setFactionReaction = function() end }
	end
	package.preload["engine.Emote"] = function() return {} end
	package.preload["engine.Chat"] = function() return {} end
	package.preload["engine.Particles"] = function() return {} end
	_G.game = {
		level = { map = {}, hasEntity = function() return false end, removeEntity = function() end },
		state = { allowRodRecall = function() return false end },
	}
	local npc_chunk, npc_err = loadfile("game/modules/tome/class/NPC.lua")
	assert(npc_chunk, npc_err)
	npc_chunk("mod.class.NPC")
	local NPC = _G.mod.class.NPC
	setmetatable(npc, { __index = NPC })

	local killer = { name = "player", faction = "players", resolveSource = function(self) return self end }
	assert_true(npc:die(killer, {}), "real NPC:die() succeeds cleanly")
	assert_true(ally1.angered and ally2.angered and ally3.angered, "all 3 valid allies alerted on death")

	-- Weak-value GC hole in fov.actors_dist + legitimately shared combat table preserved
	local owner = { name = "owner_actor", __CLASSNAME = "mod.class.NPC" }
	local shared_combat = { self = owner, dam = 9 }
	owner.combat = shared_combat
	local holed_dist = { [1] = ally1, [3] = spinel, [4] = ally2 }
	local npc2 = {
		name = "holed_npc",
		__CLASSNAME = "mod.class.NPC",
		fov = { actors_dist = holed_dist, actors = {} },
		combat = shared_combat,
		recomputeRegenResources = function() end,
		_sanitizeLoadedState = actor_sanitize,
	}
	actor_loaded(npc2)
	assert_eq(#npc2.fov.actors_dist, 2, "entry after weak-value hole compacted and spinel removed")
	assert_eq(npc2.fov.actors_dist[1], ally1, "holed dist[1] == ally1")
	assert_eq(npc2.fov.actors_dist[2], ally2, "holed dist[2] == ally2")
	assert_eq(shared_combat.self, owner, "legitimately shared combat table owner preserved")

	-- Mutually-visible Actor A <-> Actor B during active Savefile load (isLoading() == true):
	-- B:loaded() runs while A does not yet have its metatable attached; deferred
	-- _sanitizeLoadedState() runs in delayLoad AFTER A receives its metatable,
	-- preserving A while stripping genuine mod.class.Object spinel!
	local sf_mut = Savefile.new("test_save_mut_actor")
	local actorA = {
		name = "actorA",
		__CLASSNAME = "mod.class.NPC",
		recomputeRegenResources = function() end,
		_sanitizeLoadedState = actor_sanitize,
	}
	-- Notice actorA does NOT have reactionToward yet (simulating half-loaded parent before setmetatable)!
	local actorB = {
		name = "actorB",
		__CLASSNAME = "mod.class.NPC",
		fov = {
			actors_dist = { actorA, spinel },
			actors = { [actorA] = { sqdist = 2 }, [spinel] = { sqdist = 1 } },
		},
		recomputeRegenResources = function() end,
		_sanitizeLoadedState = actor_sanitize,
	}
	sf_mut._in_load_real = 1
	actor_loaded(actorB)
	sf_mut._in_load_real = 0
	-- Before delayLoad runs, actorA has NOT been stripped!
	assert_eq(#actorB.fov.actors_dist, 2, "before delayLoad, actorB.fov.actors_dist not prematurely stripped")
	-- Now actorA finishes deserializing and receives its metatable with reactionToward:
	setmetatable(actorA, { __index = { reactionToward = function() return 100 end } })
	for i = 1, #sf_mut.delayLoad do
		sf_mut.delayLoad[i]:loaded()
	end
	assert_eq(#actorB.fov.actors_dist, 1, "after delayLoad, spinel stripped and actorA preserved")
	assert_eq(actorB.fov.actors_dist[1], actorA, "actorA preserved in actorB.fov.actors_dist")
	assert_true(actorB.fov.actors[actorA] ~= nil, "actorA preserved in actorB.fov.actors")
	assert_eq(actorB.fov.actors[spinel], nil, "spinel removed from actorB.fov.actors")

	-- When current_save is a writer (isLoading() == false), Actor:loaded() runs immediately
	local actorW = {
		name = "actorW",
		__CLASSNAME = "mod.class.NPC",
		fov = { actors_dist = { spinel, ally1 }, actors = {} },
		recomputeRegenResources = function() end,
		_sanitizeLoadedState = actor_sanitize,
	}
	assert_eq(sf_mut:isLoading(), false, "writer savefile isLoading() == false")
	actor_loaded(actorW)
	assert_eq(#actorW.fov.actors_dist, 1, "with writer savefile, Actor:loaded() sanitized immediately without deferring")
	sf_mut:close()
end)

--------------------------------------------------------------------------------
-- 5. Isolated registerLoadedRoot boundary, src==nil, nested key LOAD_SELF, mock savefile
--------------------------------------------------------------------------------
test("registerLoadedRoot isolates half-loaded parent with explicit LOAD_SELF independently of self_obj", function()
	local sf = Savefile.new("test_save_5")
	local parent = { sentinel = { ref = class.LOAD_SELF } }
	sf:registerLoadedRoot(parent)
	sf.loaded["raw_parent"] = parent
	vfs_files = {
		["/tmp/loadsave/raw_child"] = [[
d={}
d["nested_key"]={[ { inner = loadObject('raw_child') } ] = "found"}
d["back"] = loadObject('raw_parent')
d["__CLASSNAME"]="test.DummyLegacy"
return d
]],
	}
	local child = sf:loadReal("raw_child")
	assert_eq(child.back, parent, "child back-ref points to raw_parent")
	assert_eq(parent.sentinel.ref, class.LOAD_SELF, "parent's explicit LOAD_SELF untouched by child's resolveSelf")
	local found_inner = nil
	for k, v in pairs(child.nested_key) do
		if v == "found" then found_inner = k.inner end
	end
	assert_eq(found_inner, child, "LOAD_SELF inside non-root table key resolved to child")
	sf:close()
end)

test("class.load handles src==nil and mock current_save without registerLoadedRoot", function()
	local prev_save = engine.Savefile.current_save
	engine.Savefile.current_save = {
		loaded = {},
		addDelayLoad = function() end,
		loadReal = function() return nil end,
	}
	local chunk = [[
d={}
setLoaded('no_src', d)
d["ok"] = 123
d["__CLASSNAME"] = "test.DummyLegacy"
return d
]]
	local obj = class.load(chunk, nil)
	assert_true(obj ~= nil, "class.load(chunk, nil) succeeds")
	assert_eq(obj.ok, 123, "field preserved")
	assert_eq(engine.Savefile.current_save.loaded["no_src"], obj, "setLoaded populated mock savefile without registerLoadedRoot")
	engine.Savefile.current_save = prev_save
end)

print(("\nSavefile self-ref tests complete: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
