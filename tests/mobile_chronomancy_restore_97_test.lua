-- Exercise the production loader order with one-cell levels and a headless display.
local function noop() end
local engine = "game/engines/default/engine/"
local tome = "game/modules/tome/"
local gamefile = tome.."class/Game.lua"
local data = tome.."data/"
local function read(path)
	local f = assert(io.open(path))
	local s = f:read("*a")
	f:close()
	return s
end

local function execute(path, source, class, bindings)
	bindings = bindings or {}
	bindings._M = class
	bindings.print = noop
	return setfenv(assert(loadstring(source, "@"..path)), setmetatable(bindings, {__index=_G}))()
end

local function methods(path, class, names, bindings)
	local source = read(path)
	for name in names:gmatch("%S+") do
		local body = assert(source:match("(function _M:"..name.."%b().-\nend)"), name)
		execute(path, body, class, bindings)
	end
end

local function identity(x) return x end
_t = identity
string.tformat = string.format
table.clone = function(t)
	local copy = {}
	for k,v in pairs(t) do copy[k] = v end
	return copy
end

local mobile, current, keyboard, mouse, chat
local depth, waits = 0, 0
local Game, Map, Actor = {TICK_RESCHEDULE={}}, {tiles={}, TERRAIN=1, ACTOR=100}, {tempeffect_def={}}
package.loaded["mod.class.Game"] = Game
package.loaded["engine.Map"] = Map
_G.Map = Map
config = {settings={tome={gfx={tiles="ascii", size="32x32"}, scroll_dist=8}}}
util = {
	isMobileUI=function() return mobile end,
	isMobileOffline=function() return mobile end,
	isBrowser=function() return false end,
}
profile = {chat={setupOnGame=noop}}
core = {
	game={requestNextTick=noop, set_current_game=function(g) current = g end},
	wait={disable=function() depth = depth - 1 assert(depth >= 0) end},
	display={forceRedraw=noop, drawStringBlendedNewSurface=function()
		return {glTexture=noop, getSize=function() return 1,1 end}
	end},
}
local Waiter = {}
methods(engine.."ui/Waiter.lua", Waiter, "getWaitDisplay")
Dialog = {}
function Dialog:simpleWaiter()
	local d = setmetatable({done=function(self) game:unregisterDialog(self) end}, {__index={unload=noop,cleanup=noop}})
	game.dialogs[1], game.dialogs[d] = d, 1
	Waiter:getWaitDisplay(d)
	depth, waits = depth + 1, waits + 1
	return d
end
package.loaded["engine.TouchManager"] = {cancelAll=noop}
methods(engine.."Game.lua", Game, "unregisterDialog")

local function input(kind)
	return {setupRebootKeys=noop, setCurrent=function(self)
		if kind == "key" then keyboard = self else mouse = self end
	end}
end
_G.engine = {
	GameTurnBased={loaded=function(g) g.dialogs = {} g.mouse = input("mouse") end},
	interface={GameMusic={loaded=noop}, GameSound={loaded=noop}, GameTargeting={init=noop}},
	KeyBind={new=function() return input("key") end},
}
Zone, Entity, Tiles = {setup=function(self,t) self.on_setup=t.on_setup end}, {}, {}
Calendar, Tooltip, BigNews = {new=noop}, {new=noop}, {new=noop}
FontPackage = {getFont=function() return "",12 end, get=function() return {setStyle=noop} end}
FlyingText = {new=function() return {enableShadow=noop} end}
NicerTiles = {new=function() return {postProcessLevelTilesOnLoad=noop} end}
colors = {simple=function() return {} end}

local function ui(name, parent)
	local class = setmetatable({activate=noop, getMapSize=function() return 0,0,640,480 end,
		_resetCameraTrackingState=noop, resetPinch=noop, syncMapZoom=noop}, {__index=parent})
	function class.new()
		return setmetatable({mode=name, hotkeys_display={}, npcs_display={}}, {__index=class})
	end
	methods(tome.."class/uiset/"..name..".lua", class,
		name == "Minimalist" and "applyMinimapGridSize setupMinimap" or "setupMinimap", {Minimalist=parent})
	package.loaded["mod.class.uiset."..name] = class
	return class
end
ui("Mobile", ui("Minimalist"))
ui("Classic")

local classfile = engine.."class.lua"
execute(classfile, assert(read(classfile):match("(local function clonerecursfull.-function _M:cloneFull.-\nend)")), Game)
methods(classfile, Game, "cloneReloaded")
methods(engine.."Game.lua", Game, "setCurrent onTickEnd onTickEndExecute onTickEndCapture")
methods(gamefile, Game, "chronoClone chronoCancel loaded runReal setupDisplayMode setupMiniMap")
execute(gamefile, assert(read(gamefile):match("(function _M:chronoRestore.-\nend)")), Game)
for name in ("saveSettings saveGame computeAttachementSpots computeFacings createMapGridLines setFlyingText rebuildCalendar setupCommands setupMouse updateCurrentChar playMusic logSeen logPlayer playSoundNear"):gmatch("%S+") do
	Game[name] = noop
end
function Game:getPlayer() return self.player end
function Game:createFBOs()
	self.fbo_map = self.level.map.finished and self.level.map._map
end

local mapfile = engine.."Map.lua"
local bindings = {__map_store={}, TERRAIN=1, TRAP=50, ACTOR=100, PROJECTILE=500, OBJECT=1000}
methods(mapfile, Map, "loaded syncAllZCallbacks recreate redisplay call setViewerActor", bindings)
execute(mapfile, assert(read(mapfile):match("(local checker_sources.-function _M:updateMap.-\nend)")), Map, bindings)
Map.checkMapViewBounded, Map.checkAllEntities, Map.particleEmitter = noop, noop, noop
Map.resetTiles, Map.setViewPort = noop, noop
function Map:makeCMap()
	local cache = {set=noop}
	self._fovcache = {block_sight=cache, block_esp=cache, block_sense=cache}
	self._map = {
		setScroll=noop, setRemember=noop, setLite=noop, setImportant=noop,
		setSeen=function(native,x,y,v) native.seen = v end,
		setGrid=function(native) native.drawn = true end,
		setupMiniMapGridSize=function(native,size) native.grid = size end,
	}
end
function Map:moveViewSurround(x,y,dx,dy)
	assert(self.finished and self(0,0,1) and x==0 and y==0 and dx==8 and dy==8)
	self._map.centered = true
end
local function level()
	local terrain = {getMapObjects=noop, setupMinimapInfo=noop}
	local map = setmetatable({__CLASSNAME="engine.Map", w=1, h=1, zdepth=1, path_strings={},
		effects={}, particles={}, lites={}, seens={}, infovs={}, has_seens={}, remembers={}, attrs={},
		map={[0]={[1]=terrain}}}, {__index=Map})
	map:loaded()
	return {map=map, entities={}, data={}}
end

local function definition(path, register, name)
	local source = read(data..path)
	local body = assert(source:match(register..'(%{%s*name = "'..name..'".-\n%})'), name)
	return execute(path, "return "..body)
end
local threads = definition("talents/chronomancy/chronomancy.lua", "newTalent", "See the Threads")
local revision = definition("talents/uber/mag.lua", "uberTalent", "Revisionist History")
local cease = definition("talents/chronomancy/timeline-threading.lua", "newTalent", "Cease to Exist")
methods(engine.."interface/ActorTemporaryEffects.lua", Actor, "setEffect timedEffects removeEffect hasEffect effectTemporaryValue")
for _,name in ipairs{"SEE_THREADS", "REVISIONIST_HISTORY"} do
	local effect = definition("timed_effects/other.lua", "newEffect", name)
	effect.decrease = 1
	Actor["EFF_"..name], Actor.tempeffect_def[name] = name, effect
end
checkTimeline = noop
getExtensionModifier = function(_,_,v) return v end
getParadoxSpellpower = noop
Actor.canSee = function() return true end
Actor.combatTalentScale = function(_,_,min) return min end
Actor.attr, Actor.check, Actor.knowTalent, Actor.learnTalent = noop, noop, noop, noop
Actor.updateMainShader, Actor.addTemporaryValue, Actor.removeTemporaryValue = noop, noop, noop
Actor.T_REVISIONIST_HISTORY = "revision"
function Actor:startTalentCooldown(id) self.talents_cd[id] = true end
function Actor:resetMainShader() self.reset = true end
Chat = {new=function(id, npc, player, params)
	assert(id=="chronomancy-see-threads" and player==game.player)
	return {invoke=function()
		local path = data.."chats/"..id..".lua"
		execute(path, read(path), nil, {turns=params.turns, newChat=function(c) chat=c end})
	end}
end}

local function start(mode)
	mobile, chat = mode=="Mobile", nil
	config.settings.tome.uiset_mode = mode=="Classic" and mode or nil
	game = setmetatable({__CLASSNAME="mod.class.Game", level=level(), levels={extra=level()},
		dialogs={}, key=input("key"), mouse=input("mouse"),
		player=setmetatable({x=0,y=0,tmp={},talents_cd={}}, {__index=Actor})}, {__index=Game})
	game.level.sublevels = {alternate=level()}
	game:setCurrent()
	game.key:setCurrent()
	game.mouse:setCurrent()
	Map:setViewerActor(game.player)
end

local function active()
	assert(depth==0 and current==game and keyboard==game.key and mouse==game.mouse)
	assert(Map.actor_player==game.player)
end
local function playable(mode)
	active()
	assert(game.inited and game.player.reset and game.uiset.mode==mode)
	assert(game.uiset.hotkeys_display.actor==game.player)
	if mobile then assert(game.uiset._last_pan_player==game.player) end
	for _,l in ipairs{game.level,game.levels.extra,game.level.sublevels.alternate} do
		assert(l.map.finished and l.map(0,0,1)==l.map.map[0][1] and l.map._map.drawn)
	end
	local native = game.level.map._map
	assert(native.centered and native.grid==(mode=="Classic" and 4 or 3) and native==game.fbo_map)
end

local function cast(mode)
	start(mode)
	assert(threads.action(game.player, threads))
	game:onTickEndExecute()
	assert(game._chronoworlds.see_threads_base.level.map.finished)
	active()
end
local function expire(n)
	local old = game
	local eff = game.player:hasEffect("SEE_THREADS")
	assert(eff.thread==n)
	game.result = n
	for turn=1,eff.dur+1 do game.player:timedEffects() end
	if n<3 then
		game:onTickEnd(function() error("stale callback") end)
	end
	game:onTickEndExecute()
	if n<3 then
		assert(old~=game and not game.result)
		old.level.map.seens(0,0,false)
		game.level.map.seens(0,0,true)
		assert(game.level.map._map.seen and not old.level.map._map.seen)
	else
		assert(old==game and chat and #chat.answers==3)
	end
end

-- Run just the relevant branches of the death dialog and actor death handler.
local deathfile = tome.."dialogs/DeathDialog.lua"
local death = execute(deathfile, "return function() "..assert(read(deathfile):match('elseif act == "threads" then(.-)elseif act == "easy_mode"')).." end")
local actorfile = tome.."class/Actor.lua"
local kill = execute(actorfile, "return function(self) "..assert(read(actorfile):match("(if self:hasEffect%(self.EFF_CEASE_TO_EXIST%) then.-\n\tend)")).." end")

local function ceaseToExist(mode)
	start(mode)
	local target = {EFF_CEASE_TO_EXIST="cease", combatSpellResist=noop, getMapObjects=noop, setupMinimapInfo=noop}
	function target:setEffect(id,dur,p) self.effect = p end
	function target:hasEffect(id) return self.effect end
	function target:removeEffect(id) self.effect = nil end
	function target:getName() return {capitalize=noop} end
	function target:die(src) assert(src==game.player and not self.effect) self.dead=true end
	game.level.entities[1] = target
	game.level.map(0,0,Map.ACTOR,target)
	local player = game.player
	player.getTalentTarget = noop
	player.getTarget = function() return 0,0 end
	player.canProject = function() return true,0,0 end
	player.checkHit = function() return true end
	player.getTalentFromId = function() return cease end
	assert(cease.action(player,cease))
	game:onTickEndExecute()
	kill(target)
	game:onTickEndExecute()
	playable(mode)
	game:onTickEndExecute()
	assert(game.level.entities[1].dead and not target.dead)
end

local function failure(mode, late)
	start(mode)
	local old, before = game, waits
	assert(not game:chronoRestore("missing",true))
	game._chronoworlds = {}
	assert(not game:chronoRestore("missing",true) and waits==before)
	game:chronoClone("test")
	local snapshot = game._chronoworlds.test
	assert(snapshot.levels.extra.map.finished and snapshot.level.sublevels.alternate.map.finished)
	local injected = false
	if late then
		function snapshot.player:resetMainShader()
			assert(current==snapshot and keyboard==snapshot.key and mouse==snapshot.mouse)
			injected = true
			error("injected shader error")
		end
	else
		function snapshot:cloneReloaded()
			assert(not self.level.map.finished and not self.levels.extra.map.finished)
			assert(not self.level.sublevels.alternate.map.finished)
			injected = true
			error("injected reload error")
		end
	end
	local ok, result = pcall(game.chronoRestore,game,"test",true)
	assert(injected and (not ok or result==false))
	active()
	assert(game==old and not next(old.dialogs) and old._chronoworlds.test==snapshot and snapshot._is_chronoworld_snapshot)
end

local function nestedLevels(mode)
	start(mode)
	local root, other = game.level, level()
	game.levels[2] = other
	root.sublevels.a = level()
	root.sublevels.a.sublevels = {b=level()}
	root.sublevels.a.sublevels.b.sublevels = {back=root}
	other.sublevels = {c=level()}
	other.sublevels.c.sublevels = {back=other}
	local function maps(g)
		return {g.level, g.level.sublevels.a, g.level.sublevels.a.sublevels.b,
			g.levels[2], g.levels[2].sublevels.c}
	end
	local probed = false
	game.zone = {on_loaded=function()
		for _,l in ipairs(maps(game)) do assert(l.map.finished == nil) end
		probed = true
	end}
	game:chronoClone("nested")
	local old = game
	assert(game:chronoRestore("nested", true) and probed)
	for _,l in ipairs(maps(old)) do assert(l.map.finished) end
	for _,l in ipairs(maps(game)) do assert(l.map.finished and l.map(0,0,1)) end
	playable(mode)
end

local function staleQueue(mode, capture)
	start(mode)
	game:chronoClone("switch")
	local old = game
	local function stale() error("outgoing callback survived the switch") end
	if capture then
		old:onTickEnd(stale, "normal")
		old:onTickEndCapture({})
	end
	local ran = false
	old:onTickEnd(function()
		assert(not ran)
		ran = true
		old:onTickEnd(stale, "queued")
		return old.TICK_RESCHEDULE
	end)
	old:onTickEnd(function() assert(old:chronoRestore("switch", true)) end)
	old:onTickEnd(stale)
	old:onTickEndExecute()
	assert(ran and old ~= game)
	local queue = old.on_tick_end_custom or old.on_tick_end
	assert(not next(queue.names) and not next(queue.fcts))
	old:onTickEndExecute()
	old:onTickEndCapture(nil)
	old:onTickEndExecute()
	assert(not next(old.on_tick_end.names) and not next(old.on_tick_end.fcts))
	playable(mode)
end

local function cancellation(mode)
	start(mode)
	game._chronoworlds = {a={}, b={}}
	assert(game:chronoCancel(nil,"a") and game._chronoworlds.b)
	assert(game:chronoCancel(nil,"b") and game._chronoworlds == nil)

	-- An already queued deactivation may observe an empty registry.
	cast(mode)
	game.player:removeEffect("SEE_THREADS")
	game._chronoworlds = {}
	local before = waits
	game:onTickEndExecute()
	assert(waits==before and not chat)
	active()

	-- A restored base without the effect cannot start another thread.
	cast(mode)
	game._chronoworlds.see_threads_base.player.tmp.SEE_THREADS = nil
	game.player:removeEffect("SEE_THREADS")
	game:onTickEndExecute()
	playable(mode)
	assert(not game._chronoworlds and not game.player:hasEffect("SEE_THREADS"))
end

for _,mode in ipairs{"Mobile","Minimalist","Classic"} do
	for choice=1,3 do
		cast(mode)
		for n=1,3 do expire(n) playable(mode) end
		chat.answers[choice].action(nil,game.player)
		playable(mode)
		assert(game.result==choice and game._chronoworlds==nil and not game.player:hasEffect("SEE_THREADS"))
	end
	for thread=1,3 do
		cast(mode)
		for n=1,thread-1 do expire(n) end
		assert(game.player:hasEffect("SEE_THREADS").thread == thread)
		local base = game._chronoworlds.see_threads_base
		game.player.dead = true
		death()
		game:onTickEndExecute()
		game:onTickEndExecute()
		playable(mode)
		assert(game==base and not chat and not game.player.dead)
		assert(not game.player:hasEffect("SEE_THREADS") and game._chronoworlds==nil)
	end
	nestedLevels(mode)
	staleQueue(mode, false)
	staleQueue(mode, true)
	cancellation(mode)

	start(mode)
	revision.action(game.player,revision)
	game:onTickEndExecute()
	game.result = "discard"
	revision.action(game.player,revision)
	game:onTickEndExecute()
	playable(mode)
	assert(not game.result and not game._chronoworlds and game.player.talents_cd.revision)

	ceaseToExist(mode)
	failure(mode,false)
	failure(mode,true)
end
print("Batch 97 Chronomancy restoration passed")
