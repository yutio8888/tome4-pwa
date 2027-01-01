-- Exercise the real command, level checks, transmutation and both event queues.
-- Supply a static city and record the encounter instead of running AI or rendering.
local function noop() end
local function yes() return true end
local function read(path)
	local file = assert(io.open(path))
	local source = file:read("*a")
	file:close()
	return source
end

local Map = {TERRAIN=1, ACTOR=100}
local Zone, Dialog = {}, {}
local env = setmetatable({
	print=noop, _t=function(s) return s end, colors={}, load=noop,
	config={settings={tome={}}}, core={game={requestNextTick=noop, getTime=os.clock}, particles={flushLast=noop}},
	world={seenZone=noop}, util={isMobileUI=yes}, module=noop, class={inherit=noop},
	engine={Map=Map, interface={PlayerHotkeys={bindAllHotkeys=noop}}},
}, {__index=_G})
local modules = {
	["engine.Map"]=Map, ["mod.class.Zone"]=Zone, ["engine.ui.Dialog"]=Dialog,
	["engine.ui.Gestures"]={new=noop}, ["engine.TouchManager"]={cancelAll=noop},
}
env.require = function(name) return modules[name] or {} end
env._M = env
setfenv(assert(loadfile("game/modules/tome/class/Game.lua")), env)()

local function methods(path, names, target)
	local source = read("game/engines/default/engine/"..path..".lua")
	for name in names:gmatch("%S+") do
		local code = assert(source:match("function _M:"..name.."%b().-\nend"), name)
		setfenv(assert(loadstring("local _M = ...\n"..code)), env)(target)
	end
end
methods("Game", "onTickEnd onTickEndExecute registerDialog unregisterDialog", env)
local Player = {}
methods("interface/ActorTemporaryEffects", "hasEffect", Player)

local source = "/data/zones/unhallowed-morass/grids.lua"
local grids = read("game/modules/tome"..source)
local home
env.newEntity = function(grid) if grid.define_as == "RIFT_HOME" then home = grid end end
setfenv(assert(loadstring(grids, "@"..source)), env)()
assert(home and home.change_level_check)
local destination = "town-point-zero-1"
local function restored(fn)
	-- The saved terrain and each queued callback can be separate Lua prototypes.
	assert(debug.getinfo(fn, "u").nups == 0)
	return setfenv(assert(loadstring(string.dump(fn))), env)
end

local function dialog()
	local d = {cleanup=noop, unload=noop, c_inven={switchTab=function(_, tab) assert(tab.kind == "transmo") end}}
	env.game:registerDialog(d)
	return d
end
function Dialog:simpleLongPopup(title)
	assert(title == "Point Zero")
	dialog()
end
function Zone.new(name)
	assert(name == "town-point-zero")
	return {short_name=name, base_level=1, _level_generation_count=1, _max_level_generation_count=10,
		runPostGeneration=noop, getLevel=function(_, g, n)
			assert(n == 1)
			g.level = {level=n, data={}, map=setmetatable({reopen=noop}, {__call=noop}),
				addEntity=noop, entities={{faction="keepers-of-reality", removeEffect=noop,
					setEffect=function(_, _, duration) assert(duration == 20) g.buffs = g.buffs + 1 end}},
				pickSpot=function(_, filter)
					assert(filter.type == "pop")
					if filter.subtype == "defiler" then return {x=26, y=36} end
					assert(filter.subtype == "player-attack")
					return {x=24, y=32}
				end}
			return g.level, false
		end,
		makeEntityByName=function(_, level, kind, id, force)
			assert(level == env.game.level and kind == "actor" and id == "TEMPORAL_DEFILER" and force)
			return {setTarget=function(_, p) assert(p == env.game.player) end}
		end,
		addEntity=function(_, level, _, kind, x, y)
			assert(level == env.game.level and kind == "actor" and x == 26 and y == 36)
			env.game.spawns = env.game.spawns + 1
		end}
end

local function setup(old, transmo)
	local grid = {}
	for k, v in pairs(home) do grid[k] = v end
	local p = setmetatable({x=2, y=3, level=1, tmp={}, tempeffect_def={}, can_change_zone=true, can_change_level=true,
		EFF_PARADOX_CLONE=1, EFF_IMMINENT_PARADOX_CLONE=2, enoughEnergy=yes, attr=function(self, k) return self[k] end,
		canMove=yes, move=function(self, x, y) self.x, self.y = x, y end, isTalentActive=noop,
		onLeaveLevel=noop, onEnterLevel=noop, onEnterLevelEnd=noop, resetMoveAnim=noop,
		has_transmo=transmo, transmoGetNumberItems=function() return 1 end, transmoGetName=noop,
		getEncumberTitleUpdator=function() return noop end, showEquipInven=dialog, transmoHelpPopup=noop,
		getInven=function() return {{__transmo=true}} end, transmoInven=function(self) self.converted = true end,
	}, {__index=Player})
	local key = {virtuals={}, setupProfiler=noop, addCommands=noop, unicodeInput=noop, setCurrent=noop,
		addBinds=function(self, binds) self.use = binds.CHANGE_LEVEL or self.use end}
	local g = setmetatable({
		player=p, party={findMember=function() return p end, leftLevel=noop}, turn=100, difficulty=2,
		level={level=3, map=function() return grid end}, zone={short_name="unhallowed-morass", leaveLevel=noop, leave=noop},
		key=key, targetmode_key=key, targetSetupKey=noop, setupWASD=noop, visited_zones={}, dialogs={}, TICK_RESCHEDULE={},
		onRegisterDialog=noop, onUnregisterDialog=noop, playAndStopMusic=noop, setupMiniMap=noop, triggerHook=noop, state={zoneCheckBackupGuardian=noop},
		nicer_tiles={postProcessLevelTiles=noop}, spawns=0, buffs=0, checks=0, messages={}, order={},
	}, {__index=env})
	env.game = g
	g.logPlayer = function(_, msg) table.insert(g.messages, msg) end
	function g:changeLevelCheck(...)
		self.checks = self.checks + 1
		return env.changeLevelCheck(self, ...)
	end
	function g:onTickEnd(...)
		table.insert(self.order, 3)
		return env.onTickEnd(self, ...)
	end
	g:setupCommands()
	-- Populate legacy entries by running the actual B166 terrain check directly.
	local marker = {}
	g:onLevelLoad(destination, function(_, _, data) assert(data == marker) table.insert(g.order, 1) end, marker)
	for i = 1, old do
		grid.change_level_check = restored(grid.change_level_check)
		grid:change_level_check(p)
		local list = g.on_level_load_fcts[destination]
		for j = 2, #list do list[j].fct = restored(list[j].fct) end
	end
	-- A different function with the same source and definition span must survive.
	local lines = ""
	if old > 0 then
		local info = debug.getinfo(g.on_level_load_fcts[destination][2].fct, "S")
		lines = ("\n"):rep(info.linedefined - 1).."return function(zone, level)"..("\n"):rep(info.lastlinedefined - info.linedefined)
	else
		lines = "return function() "
	end
	local neighbor = assert(loadstring(lines.."table.insert(game.order, 2) end", "@"..source))
	g:onLevelLoad(destination, setfenv(neighbor, env)())
	g:onLevelLoad("another-zone-1", function() error("wrong destination") end)
	return g, grid, assert(key.use)
end

local function run(old, denied, transmo)
	local g, _, use = setup(old, transmo)
	local p, pending = g.player, g.on_level_load_fcts[destination]
	local before = old + 2
	assert(#pending == before)
	p.last_kill_turn = 100
	for i = 1, denied do
		g.turn = 100 + (i-1)*10
		use()
		assert(#g.messages == i and g.messages[i]:find("after a kill", 1, true))
		assert(#pending == before, "denied return registered an encounter")
	end
	g.turn = 130
	use()
	assert(g.checks == denied + 1)
	if transmo then
		assert(#g.dialogs == 1 and g.dialogs[1].no_use_allowed and #pending == before)
		g:unregisterDialog(g.dialogs[1])
		assert(p.converted)
	end
	assert(not g.on_level_load_fcts[destination] and #g.on_level_load_fcts["another-zone-1"] == 1)
	assert(table.concat(g.order) == (old > 0 and "132" or "123"), "changed callback order")
	assert(#g.on_tick_end.fcts == 1 and #g.dialogs == 0)
	g:onTickEndExecute()
	g:onTickEndExecute()
	assert(g.spawns == 1 and g.buffs == 1 and p.x == 24 and p.y == 32)
	assert(#g.dialogs == 1)
	g:unregisterDialog(g.dialogs[1])
	assert(#g.dialogs == 0)
end
run(0, 0)
run(0, 1)
run(0, 3, true)
run(1, 0)
run(4, 2, true)

-- Even identical code with explicit data belongs to a separate registration.
local g, grid, use = setup(2, false)
local list = g.on_level_load_fcts[destination]
list[2].data = false
use()
assert(#g.on_tick_end.fcts == 2 and table.concat(g.order) == "1332")

g, grid, use = setup(0, false)
g.on_level_load_fcts = nil
use()
g:onTickEndExecute()
assert(g.spawns == 1 and #g.dialogs == 1)

g, grid, use = setup(1, true)
local p = g.player
local pending = g.on_level_load_fcts[destination]
for _, field in ipairs{"can_change_level", "can_change_zone"} do
	p[field] = false
	use()
	p[field] = true
end
for id = 1, 2 do
	p.tmp[id], p.tempeffect_def[id] = {}, {status="beneficial"}
	use()
	p.tmp[id] = nil
end
assert(#g.messages == 4 and #pending == 3 and #g.dialogs == 0)
p.enoughEnergy = noop
g.log = noop
use()
assert(g.checks == 4 and #pending == 3)
p.enoughEnergy = yes
use()
assert(#g.dialogs == 1)
g.level = {}
g:unregisterDialog(g.dialogs[1])
assert(p.converted and #pending == 3 and not g.on_tick_end)

-- Other terrain may perform its own action or veto before ordinary checks.
g, grid, use = setup(0, false)
grid.define_as = "OTHER"
g.player.can_change_zone = false
local calls = 0
grid.change_level_check = function()
	calls = calls + 1
	assert(g.checks == 0)
	return calls == 1
end
use()
assert(calls == 1 and g.checks == 0)
use()
assert(calls == 2 and g.checks == 1 and #g.messages == 1)
print("Point Zero return checks passed")
