-- Run from the repository root. Optional arguments: [callbacks|npc|map|isolation] [base].
local bench, base = ...
local E, T = "game/engines/default/engine/", "game/modules/tome/"
local function read(path, old)
	local f = assert(old and io.popen("git show b821c6a448:"..path) or io.open(path))
	local text = f:read("*a")
	assert(f:close() and #text > 0)
	return text
end
package.path = "game/engines/default/?.lua;"..package.path
local Class = require "engine.class"
local utils = read(E.."utils.lua")
local function noop() end
local function yes() return true end
local function identity(_, v) return v end
local engine = {interface={}, ui={}}
local damage, members = {}, {}
local game = {__mod_info={short_name="tome", addons={}}, level={}, player={},
	party={members=members}, energy_to_act=1, logPlayer=noop}
local modules = {["engine.DamageType"]=damage, ["mod.class.interface.ActorAI"]={aiDHashProps={},aiOHashProps={}}}
local env = setmetatable({
	module=noop, class={inherit=noop, hasHook=Class.hasHook, triggerHook=Class.triggerHook}, engine=engine, mod={class={interface={}}},
	require=function(name) return modules[name] or {} end, print=noop,
	game=game, config={settings={tome={}}}, core={game={requestNextTick=noop},shader={active=noop}, fov={}}, rng={avg=identity, percent=noop},
	util={getval=function(v) return v end}, table=setmetatable({NIL_MERGE={}}, {__index=table}),
}, {__index=_G})
for _, name in ipairs{"table.clone","table.merge","table.getTable","table.removeFromList","table.listify","ipairsclone"} do
	local src = assert(utils:match("function "..name.."%b().-\nend"))
	setfenv(assert(loadstring(src)), env)()
end
local function loadModule(name, path, m)
	m = m or {}
	modules[name] = m
	m._M = m
	setmetatable(m, {__index=env})
	local chunk = path:gsub("^game/modules/tome/", "/mod/"):gsub("^game/engines/default/", "/")
	setfenv(assert(loadstring(read(path, base=="base"), "@"..chunk)), m)(name)
	return m
end
local Map = loadModule("engine.Map", E.."Map.lua")
engine.Map = Map
local Talents = loadModule("engine.interface.ActorTalents", E.."interface/ActorTalents.lua")
local Effects = loadModule("engine.interface.ActorTemporaryEffects", E.."interface/ActorTemporaryEffects.lua")
engine.interface.ActorTalents = Talents
local Entity = loadModule("engine.Entity", E.."Entity.lua", {__uids={}})
engine.Actor = loadModule("engine.Actor", E.."Actor.lua")
local Combat = loadModule("mod.class.interface.Combat", T.."class/interface/Combat.lua")
local inherited = {resources_def={}, temporary_values_conf={}, staticInitActorAI=noop,
	hasHook=Class.hasHook, triggerHook=Class.triggerHook, attr=noop,
	getTarget=function(self)
		if self.failLog then self.failLog[1]={str="failed"} return end
		return 2,3
	end,
	getStr=function(self) if self.weigh then self:weigh() end return 10 end,
	spellCrit=Combat.spellCrit, combatSpellCrit=function() return 25 end,
	combatTalentSpellDamage=function() return 10 end,
	combatTalentScale=function() return 1 end, getTalentLevel=function() return 1 end,
	project=function(self,...) if self.observe then return self:observe(...) end end,
	canProject=function() return true,2,3 end}
for _, m in ipairs{Entity,engine.Actor,Talents,Effects} do
	for k,v in pairs(m) do if not inherited[k] and k~="_M" then inherited[k]=v end end
end
local Actor = loadModule("mod.class.Actor", T.."class/Actor.lua", inherited)
env.mod.class.Actor = Actor
local NPC = loadModule("mod.class.NPC", T.."class/NPC.lua")
env.mod.class.NPC = NPC

-- Exercise the stock UI closures and their actual LogDisplay methods without
-- initializing a window. Load game services with the same PhysFS paths.
local function method(target, path, signature, chunk)
	local code = assert(read(path):match("function _M"..signature.."%b().-\nend"), signature)
	setfenv(assert(loadstring(code,"@"..chunk)), setmetatable({_M=target},{__index=env}))()
end
method(game.party,T.."class/Party.lua",":hasMember","/mod/class/Party.lua")
method(game,E.."Game.lua",":onTickEnd","/engine/Game.lua")
method(game,T.."class/Game.lua","%.logSeen","/mod/class/Game.lua")
method(game,T.."class/Game.lua",":playSoundNear","/mod/class/Game.lua")
local ui = {logdisplay={log={}}}
game.uiset = ui
for _,name in ipairs{":getNewestLine",":rollback"} do
	method(ui.logdisplay,E.."LogDisplay.lua",name,"/engine/LogDisplay.lua")
end
local logCode = assert(read(T.."class/uiset/Classic.lua"):match("(game.log = function.-game.logPlayer = [^\n]+)"))
setfenv(assert(loadstring("local self=...\n"..logCode,"@/mod/class/uiset/Classic.lua")),env)(ui)
local methods = setmetatable({}, {__index=Actor})
for k,v in pairs(NPC) do methods[k]=v end
local function actor(player)
	local a = setmetatable({name="caster", __CLASSNAME="mod.class.NPC", x=1, y=1, player=player,
		inven={}, energy={value=10000}, turn_procs={resetting_talents=true}, talent_cd_reduction={}}, {__index=methods})
	Talents.init(a, {})
	Effects.init(a)
	return a
end

-- Load stock spell bodies under their PhysFS chunk name.
local air = "/data/talents/spells/air.lua"
local spells = setmetatable({DamageType=damage, thaumaturgyCheck=noop, thaumaturgyBeamDamage=identity,
	newTalent=function(t)
		t.id, t.mode = t.name, t.mode or "activated"
		t._ai_parsed, t.no_energy = true,true
		Talents.talents_def[t.id] = t
	end}, {__index=env})
setfenv(assert(loadstring(read(T..air:sub(2)), "@"..air)), spells)()
local bolt, wind = Talents.talents_def.Lightning, Talents.talents_def["Feather Wind"]
game.level.map = {particleEmitter=noop,seens=noop}
local event = "callbackOnHit"
local function talent(a, id, priority, fn)
	local t = {id=id, [event]=fn, callbackPriorities={[event]=priority}}
	Talents.talents_def[id] = t
	a:registerCallbacks(t, id, "talent")
	return t
end
local function map()
	local m = setmetatable({effects={}, w=5, h=5, map={}, z_effects={}}, {__index=Map, __call=noop})
	game.level.map = m
	return m
end
env._t = function(s) return s end
string.capitalize = string.capitalize or function(s) return s end

-- All three casts start without a post-use callback or cooldown hook.
-- A critical hit may suspend immediately or install a later suspension.
local function criticalCast(stage)
	local a = actor()
	a.turn_procs.auto_spell_crit = true
	local caller = coroutine.running()
	local cast, suspended, finished
	local function pause()
		suspended = coroutine.running()
		assert(suspended == cast)
		assert(coroutine.yield() == "continue")
		finished = true
	end
	local crit = {id="crit", callbackOnCrit=function(self, _, kind, damage, chance)
		assert(self==a and kind=="spell" and damage==15 and chance==25)
		assert(self:getCurrentTalentMode()=="active" and not cast)
		cast = coroutine.running()
		if stage=="crit" then
			pause()
		elseif stage=="post" then
			local post = {id="late_post", callbackOnTalentPost=function(who, _, t)
				assert(who==a and t==bolt)
				pause()
			end}
			Talents.talents_def[post.id] = post
			self:registerCallbacks(post,post.id,"talent")
		else
			Class:bindHook("Actor:startTalentCooldown", function(who, data)
				if who==a then
					assert(data.t==bolt)
					pause()
				end
			end)
		end
	end}
	Talents.talents_def[crit.id] = crit
	a:registerCallbacks(crit,crit.id,"talent")
	assert(not a:hasTalentCheck("callbackOnTalentPost") and not Class:hasHook("Actor:startTalentCooldown"))
	assert(a:useTalent(bolt.id,nil,nil,nil,nil,true)==nil)
	assert(suspended and suspended~=caller and coroutine.status(suspended)=="suspended" and not finished)
	assert(not a.__talent_running and not a.talent_error and not a.talents_cd[bolt.id])
	local ok, ret = coroutine.resume(suspended,"continue")
	assert(ok, ret)
	assert(ret==true and finished and coroutine.status(suspended)=="dead")
	assert(not a.talent_error and not a.__talent_running and a.talents_cd[bolt.id]==3)
	assert(a:getCurrentTalentMode()=="none" and a:getCurrentTalentModeLast()=="none")
	assert(#a._temp_data.current_talent_mode==0 and #a._temp_data.current_talent==0)
end

-- Run these probes against either revision with "isolation [base]".
local function isolation()
	for _, change in ipairs{"remove", "append"} do
		local a, visits, first = actor(), {}, true
		local function visit(_, t) visits[#visits+1] = t.id end
		talent(a,"A",0,function(self,t)
			visit(self,t)
			if not first then return end
			first = false
			if change=="remove" then
				table.remove(self.talents_on_hit.__sorted, 2)
			else
				self:addTemporaryValue({"talents_on_hit","__sorted"}, {[4]={3,"talent","D","D"}})
			end
		end)
		talent(a,"B",1,visit)
		talent(a,"C",2,visit)
		Talents.talents_def.D = {id="D",[event]=visit}
		a:fireTalentCheck(event)
		assert(table.concat(visits)=="ABC")
		visits = {}
		a:fireTalentCheck(event)
		assert(table.concat(visits)==(change=="remove" and "AC" or "ABCD"))
	end

	-- A yielded hook must suspend only the inner talent. Resume that thread
	-- independently and require the rest of the transaction to complete.
	local thread, resumed
	local function pause()
		thread = assert(coroutine.running())
		coroutine.yield()
		resumed = true
	end
	local function checkYield(a, verbose, target, expected)
		thread, resumed = nil, false
		assert(a:useTalent(bolt.id,nil,nil,nil,target,not verbose)==nil)
		assert(thread and coroutine.status(thread)=="suspended" and not a.__talent_running)
		local ok, result = coroutine.resume(thread)
		assert(ok, result)
		assert(resumed and result==(expected~=false) and coroutine.status(thread)=="dead")
	end
	for _, name in ipairs{"preUseTalent","postUseTalent","logTalentMessage","startTalentCooldown","getTalentCooldown"} do
		local original = rawget(methods,name)
		methods[name] = function() pause() return name=="getTalentCooldown" and 3 or true end
		checkYield(actor(), name=="logTalentMessage")
		methods[name] = original
	end
	local a = actor()
	a.getTarget = function() pause() return 2,3 end
	if jit then checkYield(a) end
	local newest, rollback = game.logNewest, game.logRollback
	game.logNewest = pause
	checkYield(actor())
	game.logNewest = newest
	game.logRollback = pause
	-- A failed cast rolls back only if the newest log entry changed.
	local failed = actor()
	failed.failLog = ui.logdisplay.log
	checkYield(failed,false,nil,false)
	failed.failLog[1], game.logRollback = nil, rollback
	for _, name in ipairs{"callbackOnTalentPre","callbackOnTalentPost"} do
		local t = {id=name,[name]=pause}
		local caster = actor()
		Talents.talents_def[name]=t
		caster:registerCallbacks(t,name,"talent")
		checkYield(caster)
	end

	local outer
	a = actor()
	a.observe = function() assert(coroutine.running()~=outer) pause() end
	outer = coroutine.create(function()
		assert(a:useTalent(bolt.id,nil,nil,true,nil,true)==nil)
		return "complete"
	end)
	if jit then
		thread, resumed = nil, false
		local ok, result = coroutine.resume(outer)
		assert(ok and result=="complete" and coroutine.status(outer)=="dead")
		assert(thread and coroutine.resume(thread) and resumed)
	end

	-- Only LuaJIT supports yielding from inside the protected spell body.
	if jit then criticalCast("crit") end
	criticalCast("post")
	criticalCast("cooldown")

	-- The real hook registry persists, so run this probe last.
	Class:bindHook("Actor:startTalentCooldown", pause)
	assert(Class:hasHook("Actor:startTalentCooldown"))
	checkYield(actor())
end
if bench=="isolation" then
	isolation()
	print("Isolation probes passed", base or "head")
	return
end

if bench then
	local run
	if bench == "callbacks" then
		local a = actor()
		local function hit(_, _, cb) cb.value = cb.value + 1 end
		for i=1,8 do talent(a, i, i, hit) end
		local cb = {value=0}
		run = function()
			cb.value = 0
			for i=1,1000 do a:fireTalentCheck(event, cb, a, nil) end
			assert(cb.value==8000)
		end
	elseif bench == "npc" then
		local a = actor()
		local n = 0
		a.observe = function() n=n+1 end
		run = function()
			n=0
			for i=1,1000 do assert(a:useTalent(bolt.id,nil,nil,true,nil,true)) end
			assert(n==1000)
		end
	elseif bench == "map" then
		local m, src = map(), {}
		local dt = {projector=noop}
		damage.get = function() return dt end
		for i=1,25 do m.effects[i] = {src=src, duration=1e9, grids={{true}}} end
		run = function()
			for i=1,10 do m:processEffects(true) end
			m:processEffects(false)
		end
	else error(bench) end

	local ffi = require "ffi"
	ffi.cdef "int clock_gettime(int, long *);"
	local ts = ffi.new("long[2]")
	local function wall()
		assert(ffi.C.clock_gettime(1, ts)==0)
		return tonumber(ts[0])+tonumber(ts[1])*1e-9
	end
	for i=1,10 do run() end
	local cpu, elapsed, heap = {}, {}, {}
	local rounds = bench=="map" and 1000 or 3
	for sample=1,9 do
		collectgarbage()
		collectgarbage("stop")
		local start, t, mem = wall(), os.clock(), collectgarbage("count")
		for i=1,rounds do run() end
		local used, delta, duration = os.clock()-t, collectgarbage("count")-mem, wall()-start
		cpu[sample], elapsed[sample], heap[sample] = used*1000/rounds, duration*1000/rounds, delta/rounds
		collectgarbage("restart")
	end
	table.sort(cpu) table.sort(elapsed) table.sort(heap)
	print(("%s %s CPU %.6f ms wall %.6f ms %.3f KiB"):format(bench,base or "head",cpu[5],elapsed[5],heap[5]))
	return
end

do
	local a = actor()
	Talents.talents_def.trigger_test = {id="trigger_test",trigger=function() return 42, "extra" end}
	assert(a:callTalentFirst("trigger_test")==42)
	local confirm, casts = nil, 0
	a.player = true
	a.talents_confirm_use[bolt.id] = true
	a.observe = function() assert(coroutine.running()) casts=casts+1 end
	string.tformat = string.tformat or string.format
	game.getGenericTextTiles = function() return "" end
	modules["engine.ui.Dialog"] = {yesnoPopup=function(_,_,_,fn) confirm=fn end}
	assert(a:useTalent(bolt.id,nil,nil,nil,nil,true)==nil and confirm)
	confirm(true)
	assert(casts==0 and not a.talents_cd[bolt.id] and not a.__talent_running)
	confirm=nil
	assert(a:useTalent(bolt.id,nil,nil,nil,nil,true)==nil and confirm)
	confirm(false)
	assert(casts==1 and a.talents_cd[bolt.id]==3 and not a.__talent_running)
end

local trace = {}
local function mark(x) trace[#trace+1] = x end
local function expect(s)
	local got = table.concat(trace, ",")
	assert(got==s, got.." ~= "..s)
	trace = {}
end
do
	local a, old = actor(), {}
	a.__project_source = old
	assert(not a:fireTalentCheck(event))
	local obj = {name="object"}
	function obj:check(ev, who, arg)
		assert(ev==event and who==a and a.__project_source==self)
		assert((arg=="live" and not a.__object_use_running) or a.__object_use_running==self)
		mark("obj")
		return self
	end
	local eff = {[event]=function(who, p)
		assert(who==a and p==a.tmp.E and a.__project_source==p)
		mark("eff")
	end, callbackPriorities={[event]=-3}}
	local own = {name="own", __self_callbacks={[event]=function(who)
		assert(who==a and a.__project_source==old)
		mark("own")
	end}}
	local reg = {[event]=yes}
	Effects.tempeffect_def.E, a.tmp.E = eff, {}
	a:registerCallbacks(reg, own, "self")
	a:registerCallbacks(reg, obj, "object")
	a:registerCallbacks(eff, "E", "effect")
	a.sustain_talents.Z = {}
	talent(a, "Z", 2, function(who)
		assert(who.__project_source==a.sustain_talents.Z)
		mark("Z")
		return false
	end)
	assert(a:fireTalentCheck(event)==obj)
	assert(a.__project_source==old and not a.__object_use_running)
	expect("eff,obj,own,Z")
	local iter = a:iterCallbacks(event)
	local f, priority, kind = iter()
	assert(priority==-3 and kind=="effect")
	f()
	for invoke in iter do invoke("live") end
	expect("eff,obj,own,Z")
	assert(a.__project_source==old and a:getCurrentTalentMode()=="none")
	-- Unlike fireTalentCheck, the public iterator follows the current list.
	iter = a:iterCallbacks(event)
	iter()()
	a:unregisterCallbacks(reg, obj)
	iter()()
	expect("eff,own")
	local function fail() error("callback error") end
	obj.check = fail
	a:registerCallbacks(reg, obj, "object")
	local ok, err = pcall(a.fireTalentCheck, a, event)
	assert(not ok and err:find("callback error"))
	-- A thrown object check historically leaves these fields at the failing object.
	assert(a.__project_source==obj and a.__object_use_running==obj)
	expect("eff")
end
do
	local a = actor()
	local function record(_, t, depth, ...)
		assert(select("#", ...)==2 and select(2, ...)=="end")
		mark(t.id..depth)
	end
	local b = talent(a,"B",1,record)
	local c = talent(a,"C",2,record)
	talent(a,"A",0,function(self,t,depth,...)
		record(self,t,depth,...)
		if depth==0 then
			self:unregisterCallbacks(b,"B")
			talent(self,"D",1,record)
			self:fireTalentCheck(event,1,...)
		elseif depth==1 then
			self:unregisterCallbacks(c,"C")
			talent(self,"E",2,record)
			self:fireTalentCheck(event,2,...)
		end
	end)
	a:fireTalentCheck(event,0,nil,"end")
	expect("A0,A1,A2,D2,E2,D1,C1,B0,C0")
	local function override(self, id, ev, ...)
		assert(ev==event and select("#",...)==3 and select(3,...)==nil)
		mark(id)
		return id, true
	end
	a.callTalent = override
	assert(a:fireTalentCheck(event,1,2,nil)=="E")
	expect("A,D,E")
	a.callTalent = nil
	a.talents_on_hit = {C="talent", B="talent"}
	assert(a:hasTalentCheck(event))
	a:fireTalentCheck(event,3,nil,"end")
	expect("B3,C3")
	assert(a.talents_on_hit.__priorities.B==0)
	a:unregisterCallbacks(b,"B")
	a:unregisterCallbacks(c,"C")
	assert(not a.talents_on_hit and not a:hasTalentCheck(event))
	assert(not a:iterCallbacks(event)())
	b[event] = function() return nil, 3, false, nil end
	local function check(...) assert(select("#",...)==3 and select(2,...)==3 and select(3,...)==false) end
	check(a:callTalent("B", event))
	b[event] = function() return nil end
	assert(select("#",a:callTalent("B",event))==0)
end

local function restored(a)
	assert(a.__talent_running==nil and a:getCurrentTalentMode()=="none" and not a:getCurrentTalent())
	assert(rawget(a,"getTarget")==nil and a.talents[bolt.id]==2)
end
for _, player in ipairs{false,true} do
	local a = actor(player)
	a.talents[bolt.id] = 2
	local target = {x=4,y=1}
	function a:observe(tg,x,y)
		assert(coroutine.running())
		assert(self.__talent_running==bolt and self:getCurrentTalentMode()=="active")
		assert(x==4 and y==1 and self.talents[bolt.id]==7)
		mark("bolt")
	end
	assert(a:useTalent(bolt.id,nil,7,nil,target,true))
	assert(a.talents_cd[bolt.id]==3 and not a:useTalent(bolt.id,nil,7,nil,target,true))
	expect("bolt")
	restored(a)
	function a:weigh()
		assert(coroutine.running() and self.__talent_running==wind)
		mark("wind")
	end
	local spark = {dieDisplay=function() mark("spark") end}
	a.__particles, a.defineDisplayCallback = {[spark]=true}, noop
	wind.sustain_lists = {"list",{"group","list"}}
	local p = a:useTalent(wind.id,nil,5,nil,nil,true)
	assert(a.sustain_talents[wind.id]==p and p.name==wind.name and #p.__tmpvals==4)
	assert(a.list[1]==wind.id and a.group.list[1]==wind.id)
	p.__tmpparticles={spark}
	a.talents_cd[wind.id]=1
	assert(a:useTalent(wind.id,nil,5,"ignore_check_only",nil,true))
	assert(not next(a.__particles) and not a.compute_vals[1] and not p.__tmpvals and not p.__tmpparticles and not a.sustain_talents[wind.id])
	assert(a.talents_cd[wind.id]==10 and #a.list==0 and #a.group.list==0)
	expect("wind,spark,wind")
	restored(a)

	function a:observe() error("test projection") end
	local ok, err = pcall(a.useTalent,a,bolt.id,nil,7,true,target,true)
	assert(not ok and err:find("test projection") and a.talent_error[bolt.id]==bolt)
	restored(a)
	function a:observe() error(false) end
	assert(a:useTalent(bolt.id,nil,7,true,target,true)==nil)
	restored(a)
	local newest, rollback = game.logNewest, game.logRollback
	local line = 10
	game.logNewest = function() return "", line end
	game.logRollback = function(n) assert(n==10) mark("rollback") end
	a._silent_talent_failure = true
	function a:getTalentTarget() line=11 end
	local post = methods.postUseTalent
	methods.postUseTalent = function(_,_,ret)
		assert(coroutine.running())
		mark("post")
		return ret
	end
	assert(a:useTalent(bolt.id,nil,7,true,{y=2},true)==false and not a.talent_error)
	methods.postUseTalent = post
	expect("rollback,post")
	restored(a)
	game.logNewest, game.logRollback = newest, rollback
end

do
	local a = actor()
	local function suspended()
		assert(coroutine.running())
		mark("co")
	end
	a.observe = suspended
	members[a]={control="full"}
	assert(a:useTalent(bolt.id,nil,nil,true,nil,true,true))
	members[a]=nil
	local player = game.player
	game.player = a
	assert(a:useTalent(bolt.id,nil,nil,true,nil,true))
	game.player = player
	bolt.confirm = true
	assert(a:useTalent(bolt.id,nil,nil,true,nil,true,true))
	bolt.confirm = nil
	game.__mod_info.addons.example = true
	assert(a:useTalent(bolt.id,nil,nil,true,nil,true))
	game.__mod_info.addons.example = nil
	assert(actor():useTalent(bolt.id,a,nil,true,nil,true))
	expect("co,co,co,co,co")
end

-- Stock Lua 5.1 cannot yield across xpcall.
if jit then
	local a = actor()
	local d = {}
	game.hasDialog = yes
	local t = {id="dialog", _ai_parsed=true, type={"test"}, no_energy=true, mode="activated", action=function(self)
		assert(self:talentDialog(d)=="done")
		mark("resumed")
		return true
	end}
	Talents.talents_def[t.id] = t
	assert(a:useTalent(t.id,nil,9,nil,nil,true)==nil)
	assert(a.talents[t.id]==9 and not a.__talent_running)
	a:talentDialogReturn("done")
	d:unload()
	assert(not a.talents[t.id] and a:getCurrentTalentMode()=="none")
	expect("resumed")
end

-- Unknown talent definitions stay resumable even for NPCs.
for _, player in ipairs{false,true} do
	local a = actor(player)
	a.preUseTalent, a.postUseTalent = Talents.preUseTalent, Talents.postUseTalent
	local outerThread
	local outer = {id="outer", mode="activated", cooldown=10}
	local inner = {id="inner", mode="activated", action=function(self)
		assert(coroutine.running() and coroutine.running()~=outerThread)
		assert(self:getCurrentTalent()=="outer" and self.__talent_running.id=="inner")
		mark("inner")
		return true
	end}
	Talents.talents_def.outer, Talents.talents_def.inner = outer, inner
	outer.onAIGetTarget = function(self,t)
		assert(self==a and t==outer)
		return 9, 8
	end
	local old = function() return 3, 4 end
	a.getTarget = old
	outer.action = function(self,t)
		outerThread = assert(coroutine.running())
		local x,y=self:getTarget()
		assert(player and x==1 and y==2 or not player and x==9 and y==8)
		assert(self:useTalent(inner.id,nil,nil,nil,nil,true))
		assert(not self.__talent_running and self:getCurrentTalentModeLast()=="active")
		return 42, {ignore_cd=true}
	end
	outer.post_action = function(self,t)
		assert(self.getTarget==old and not self.talents.outer and not self.__talent_running)
		mark("post_action")
	end
	assert(a:useTalent(outer.id,nil,3,nil,{x=1,y=2},true)==42 and not a.talents_cd.outer)
	expect("inner,post_action")
	outer.action = function() error("outer error") end
	assert(not pcall(a.useTalent,a,outer.id,nil,3,nil,{x=1,y=2},true))
	assert(a.getTarget==old and not a.talents.outer and not a.__talent_running and a:getCurrentTalentMode()=="none")
	assert(a.talent_error.outer==outer)
end

do
	local m = map()
	local src = {reactionToward=function() mark("reaction") return 1 end}
	local dt = {projector=function(who,x,y,id,v)
		assert(who==src and who.__project_source.dam==v and x==1 and y==1 and id=="fire")
		mark("hit"..v)
	end}
	damage.get = function() return dt end
	getmetatable(m).__call = function() return src end
	env.rng.percent = function(n) mark("rng"..n) return true end
	m.removeParticleEmitter = function(_, p) mark("remove"..p) end
	local function effect(n,d)
		local e = {dam=n, duration=d, src=src, damtype="fire", grids={{true}}, selffire=25, friendlyfire=50}
		m.effects[n]=e
		return e
	end
	local e1,e2,e3 = effect(1,1),effect(2,2),effect(3,3)
	e1.particles, e1.overlay = {"one"}, {zdepth=1}
	m.z_effects[1] = {[e1]=true}
	e2.particles={"two"}
	local queue
	function e2:update_fct(visual,q,i)
		assert(i==2 and q~=queue)
		queue=q
		mark(visual and "v2" or "u2")
	end
	function e3:update_fct(visual,q,i)
		assert(q==queue and i==3)
		if not visual then q[#q+1]=2 end
		mark(visual and "v3" or "u3")
		return visual
	end
	e3.dir, e3.x, e3.y, e3.particles_only_one=5,1,1,true
	m.tile_w,m.tile_h=16,8
	e3.particles={{x=2,y=3,shiftCustom=function(_,dx,dy) assert(dx==16 and dy==16) mark("shift") end}}
	env.core.fov.circle_grids = function() mark("shape") return {{true}} end
	m:processEffects(true)
	assert(e1.duration==1 and e2.duration==2 and e3.duration==3 and e3.particles[1].x==1)
	expect("v2,v3,shape,shift")
	m:processEffects(false)
	assert(#m.effects==1 and m.effects[1]==e3 and e3.duration==2 and not m.z_effects[1][e1])
	assert(not src.__project_source and e2._grids_gen==2 and e3._grids_gen==2)
	expect("rng25,reaction,rng50,hit1,rng25,reaction,rng50,hit2,u2,rng25,reaction,rng50,hit3,u3,removetwo,removeone")
	e3.duration, e3.particles = 0,nil
	m:processEffects(true)
	assert(#m.effects==0)
	m.map[7]={{check=function(_,what,x,y,z) return what=="test" and x==2 and y==1 and z==42 end},{check=noop},{check=yes}}
	assert(m:checkAllEntitiesCount(2,1,"test",42)==2)
	assert(m:checkAllEntitiesCount(2,1,"other")==1 and m:checkAllEntitiesCount(-1,1,"test")==0)
end
game.level.map = {particleEmitter=noop,seens=noop}
env.rng.percent = noop
isolation()
print("Talent execution, callbacks and map effects passed")
