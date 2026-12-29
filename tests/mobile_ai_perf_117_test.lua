-- Standalone Lua 5.1 / LuaJIT regressions. Benchmarks (G|U|empty|four [base]) require LuaJIT.
if not jit then dofile("web/tests/host_pairs.lua") end
local E, T = "game/engines/default/engine/", "game/modules/tome/"
package.path = "game/engines/default/?.lua;"..package.path
require "engine.class"
local function source(path, base)
	local f = assert(base and io.popen("git show 935d7e39a9:"..path) or io.open(path))
	local s = f:read("*a")
	f:close()
	assert(#s > 0, path)
	return s
end
local utils = source(E.."utils.lua")
for _, name in ipairs{"clone","update"} do
	assert(loadstring(assert(utils:match("function table%."..name.."%b().-\nend")), "@"..E.."utils.lua"))()
end
local function yes() return true end
local function noop() end
local function one() return 1 end
local function distance(x,y,u,v) return math.max(math.abs(x-u),math.abs(y-v)) end
local line = {}
function line:set_corner_block(f) self.corner = f end
function line:step()
	if self.x < self.last then
		self.x = self.x + 1
		return self.x, self.y
	end
end
local line_mt = {__index=line}
local function ray(x,y,u) return setmetatable({x=x,y=y,last=u}, line_mt) end
local function circle(x,y,w,h,r,block,visit,data)
	for i=x-r,x+r do
		for j=y-r,y+r do
			if (i-x)^2+(j-y)^2 <= r*r and not block(data,i,j) then visit(data,i,j) end
		end
	end
end
local function cone(x,y,w,h,r,angle,sx,sy,dx,dy,block,visit,data)
	for i=x,x+r do if not block(data,i,y) then visit(data,i,y) end end
end
local function getval(x,...)
	if type(x) == "function" then return x(...) end
	return x
end
local function setup(base, debugLibrary)
	local enemy = {uid=2,x=10,y=4,name="enemy",life=90,max_life=100,die_at=0,level=30,__CLASSNAME="Actor"}
	local ally = table.clone(enemy)
	ally.uid, ally.y = 3, 5
	local map = {w=32,h=32,remembers=yes,isBound=yes,checkEntity=noop,checkAllEntities=noop,
		checkAllEntitiesCount=function(_,x,y) return x==10 and y==4 and 1 or 0 end}
	setmetatable(map,{__call=function(m,x,y)
		if x==10 and y==4 then return enemy end
		if x==10 and y==5 then return ally end
		if x==4 and y==4 then return m.actor end
	end})
	local modules, ais = {}, {}
	local engine = {Map={ACTOR=3,TERRAIN=1},interface={}}
	modules["engine.Map"] = engine.Map
	modules["engine.DamageType"] = {projectingFor=noop}
	local game = {turn=0,level={map=map}}
	local rng = {
		float=function(a,b) return a+math.random()*(b-a) end,
		chance=function(n) return math.random(n)==1 end,
		percent=function(n) return math.random(100)<=n end,
		tableRemove=function(t) return table.remove(t, math.random(#t)) end,
	}
	local env = setmetatable({package={loaded=modules},engine=engine, game=game, rng=rng, config={settings={}},
		core={fov={line=ray,distance=distance,calc_circle=circle,calc_beam_any_angle=cone}},
		util={getval=getval,isHex=noop,bound=function(x,l,h) return math.max(l,math.min(h,x)) end},
		module=noop,class={inherit=noop},require=function(n) return modules[n] or {} end,
		newAI=function(n,f) ais[n]=f end},{__index=_G})
	env.debug = debugLibrary
	local function load(name,path,old)
		local m = {}
		modules[name] = m
		setfenv(assert(loadstring(source(path,old),"@"..path)),setmetatable({_M=m},{__index=env}))(name)
		return m
	end
	-- ToME loads these interfaces before the targeting and projection modules.
	for _, n in ipairs{"ActorTemporaryEffects","ActorAI"} do
		engine.interface[n] = load("engine.interface."..n,E.."interface/"..n..".lua",base)
	end
	engine.Target = load("engine.Target",E.."Target.lua",base)
	engine.interface.ActorProject = load("engine.interface.ActorProject",E.."interface/ActorProject.lua",base)
	local actor = load("ActorAI",T.."class/interface/ActorAI.lua")
	for _, m in pairs(engine.interface) do table.update(actor,m) end
	for _, path in ipairs{T.."ai/improved_tactical.lua",T.."ai/improved_talented.lua",E.."ai/talented.lua"} do load(path,path) end
	local talents = {}
	local tactics = {"attack","attackarea","disable","heal","escape","buff"}
	local function weight() return 2 end
	local function tactical(_,t) return t.weights end
	for i=1,28 do
		local k = (i-1)%6+1
		local tg = ({ {type="bolt",range=10},{type="ball",range=10,radius=2},{type="beam",range=10} })[k]
		local weights = {[tactics[k]]=k==3 and weight or 2}
		talents[i]={id=i,name="skill"..i,mode="activated",target=tg,requires_target=k<=3,range=10,
			weights=weights,tactical=i%2==0 and tactical or weights}
	end
	table.update(actor,{uid=1,name="caster",x=4,y=4,level=30,sight=10,life=60,max_life=100,die_at=0,
		global_speed=1,__CLASSNAME="Actor",resources_def={{short_name="air",getFunction="getAir",getMinFunction="getMin",
		getMaxFunction="getAir",regen_prop="air_regen"}},air_regen=1,getAir=function() return 100 end,getMin=noop,
		fireTalentCheck=noop,triggerHook=noop,attr=noop,check=noop,hasAmmo=noop,knowTalent=noop,regenLife=noop,isTalentActive=noop,combatMovementSpeed=one,
		aiCanFleeDmapKeepLos=noop,aiGridDamage=function() return 0,0 end,combatLimit=one,
		getTalentFromId=function(_,i) return talents[i] end,getTalentSpeed=one,
		getTalentTarget=function(_,t) return t.target end,getTalentRange=function(_,t) return t.range end,
		getTalentRadius=function(_,t) return t.target and t.target.radius or 0 end,
		getTalentRequiresTarget=function(_,t) return t.requires_target end,
		isTalentCoolingDown=function(_,t) return t.id%5==0 end,preUseTalent=yes,
		reactionToward=function(_,target) return target==enemy and -1 or 1 end,
		useTalent=function(a,id) a.energy.used=true a.used=id return true end})
	actor.aiPreUseTalent=yes
	function actor:runAI(n,...)
		if n=="target_simple" then return true end
		return assert(ais[n],n)(self,...)
	end
	actor._NAME="TestActor"
	class.make(actor)
	local function new(i)
		local a = actor.castAs({x=4,y=4,ai_state={talent_in=1},ai_target={actor=enemy},ai_tactic={},ai_state_volatile={},
			energy={},turn_procs={},talents={},tmp={},fov={actors_dist={},actors={}}})
		for id=1,12+8*((i-1)%3) do a.talents[id]=3 end
		map.actor=a
		return a
	end
	return env,new,enemy,talents
end

local function benchmark(kind,base)
	local ffi = require "ffi"
	ffi.cdef[[int clock_gettime(int, long*);]]
	local time = ffi.new("long[2]")
	local function now()
		ffi.C.clock_gettime(1,time)
		return tonumber(time[0])*1000+tonumber(time[1])/1e6
	end
	local env,new = setup(base)
	local actors = {}
	local ai = ({G="improved_tactical",U="improved_talented_simple"})[kind]
	for i=1,ai and 40 or 240 do
		local a = new(i)
		actors[i]=a
		if kind=="four" then
			for k=1,4 do a.tmp[k]={dur=10000} a.tempeffect_def[k]={decrease=1} end
		end
	end
	local function batch()
		env.game.turn=env.game.turn+10
		for _,a in ipairs(actors) do
			if ai then
				env.game.level.map.actor=a
				a.turn_procs={}
				a._turn_ai_tactical=nil
				a.energy.used=false
				a:runAI(ai)
				assert(a.energy.used)
			else a:timedEffects() end
		end
	end
	math.randomseed(17)
	for i=1,20 do batch() end
	collectgarbage()
	collectgarbage("stop")
	local heap=collectgarbage("count")
	for i=1,5 do batch() end
	heap=(collectgarbage("count")-heap)/5
	collectgarbage("restart")
	collectgarbage()
	local times,sum={},0
	for i=1,400 do
		local start=now()
		batch()
		times[i]=now()-start
		sum=sum+times[i]
	end
	table.sort(times)
	print(kind,base and "base" or "current",sum/400,times[200],times[380],heap)
end
if arg[1] then return benchmark(arg[1],arg[2]=="base") end

local function pack(...) return {n=select("#",...),...} end
local function equal(a,b)
	assert(type(a)==type(b),type(a).." vs "..type(b))
	if type(a)=="table" then
		for k,v in pairs(a) do equal(v,b[k]) end
		for k in pairs(b) do assert(a[k]~=nil,k) end
	else assert(a==b,tostring(a).." vs "..tostring(b)) end
end

local function exercise(base)
	math.randomseed(17)
	local env,new,enemy,talents=setup(base)
	local a=new(1)
	local target=env.engine.Target
	local map=env.game.level.map
	local events={}
	local function log(...) events[#events+1]=pack(...) end
	local function expand(t)
		local result=target:getType(t)
		assert(result~=t)
		for k,v in pairs(target.defaults) do if type(v)=="function" and result[k]==v then result[k]=k end end
		log(result)
	end
	for _,kind in ipairs{"hit","bolt","beam","ball","cone","wall","widebeam","triangle","boltball","unknown"} do
		expand({type=kind,radius=2,tri_points={1,2},tri_src="left",halflength=3,selffire=false,friendlyfire=false,actorblock=false})
		expand({type=kind})
	end
	env.util.isHex=yes
	expand({type="wall",halflength=3})
	expand(setmetatable({type="bolt"},{__index={range=1}}))
	local multiple={multiple=true,{type="bolt"},{type="ball",radius=2}}
	assert(target:getType(multiple)==multiple and multiple[1].stop_block and multiple[2].ball==2)
	local first=target:getType{type="hit"}
	first.source_actor,first.grids,first.filter,first.start=a,{},noop,{}
	local second=target:getType{type="hit"}
	assert(not (second.source_actor or second.grids or second.filter or second.start))
	target.defaults.range=7
	expand({type="hit"})
	target.defaults.range=nil
	local bolt=target.types_def.bolt
	target.types_def.bolt=function(dest) dest.stop_block=false end
	expand({type="bolt"})
	target.types_def.bolt=bolt
	target.types_def.olt=function(dest) dest.custom=true end
	expand({type="bolt"})
	target.types_def.olt=nil

	local saved
	function a:check(name,t,x,y,callback)
		log(name,x,y)
		if name=="on_project_init" then saved=callback end
	end
	function map:checkAllEntities(x,y,name)
		log(name,x,y)
	end
	env.rng.percent=function(n) log("percent",n) return math.random(100)<=n end
	local function damage(x,y) log("hit",x,y) end
	for _,kind in ipairs{"hit","bolt","beam","ball","cone"} do
		local t={type=kind,radius=2,range=10,friendlyfire=75,grid_exclude={[5]={[4]=true}}}
		local result=pack(a:canProject(t,10,4))
		assert(result.n==5)
		log(result,pack(a:project(t,10,4,damage)))
		t.min_range=7
		assert(select("#",a:canProject(t,10,4))==0 and select("#",a:project(t,10,4,damage))==0)
	end
	a:project({type="hit",selffire=50},4,4,damage)
	a:project({type="beam"},10,4,function(x,y)
		if x==6 then a:project({type="ball",radius=1},7,4,damage) end
		damage(x,y)
	end)
	local token={}
	local ok,err=pcall(a.project,a,{type="ball",radius=1},10,4,function() error(token) end)
	assert(not ok and err==token)
	local tg={type="ball",radius=2,friendlyfire=false,selffire=false}
	local targets,s,f,original=a:aiTalentTargets(talents[2],enemy,tg,true)
	assert(s==0 and f==0 and original==tg and #targets==2)
	log(targets[1].uid,targets[2].uid)
	local callback=saved
	local other=a:aiTalentTargets(talents[1],enemy)
	assert(#other==1 and other[1]==enemy)
	callback(10,4)
	assert(#targets==3 and #other==1)
	assert(a:aiTalentTargets(talents[4],enemy)==a)
	log(a:aiGetAvailableTalents(enemy))

	local def=a.tempeffect_def
	local removed={}
	function a:removeEffect(id)
		removed[#removed+1]=id
		self.tmp[id]=nil
	end
	a:timedEffects()
	local function expire(self,p)
		log("timeout",p.id)
		self.tmp[4]={dur=9}
		self.tmp[2]=nil
		return true
	end
	for id=1,4 do
		def[id]={on_timeout=expire,decrease=1}
		if id<4 then a.tmp[id]={id=id,dur=1} end
	end
	a:timedEffects()
	equal(removed,{3,2,1})
	assert(a.tmp[4].dur==9)
	local actor=new(2)
	for _,name in ipairs{"improved_tactical","improved_talented_simple"} do
		actor.energy.used=false
		actor:runAI(name)
		assert(actor.energy.used)
		log(name,actor.used,math.random())
	end
	return events
end
-- Source distributions may omit history. Keep the contract assertions active there.
local current=exercise(false)
local hasBase=os.execute("git cat-file -e 935d7e39a9^{commit} 2>/dev/null")==0
if hasBase then
	equal(exercise(true),current)
else
	print("Skipping historical differential (base commit unavailable)")
end

-- Preloaded utility wrappers must see each expansion.
for _,key in ipairs{"clone","update"} do
	local original,calls=table[key],0
	table[key]=function(...) calls=calls+1 return original(...) end
	local custom=setup(false)
	calls=0
	custom.engine.Target:getType{type="bolt"}
	assert(calls==1)
	table[key]=original
end
-- Missing debug metadata must disable optimization without breaking module load.
for _,getinfo in ipairs{noop,function() return {} end} do
	local custom=setup(false,{getinfo=getinfo})
	assert(custom.engine.Target:getType{type="ball",radius=3}.ball==3)
end

local function modChecks(base)
	local env,new,_,talents=setup(base)
	local actor=new(1)
	local index=getmetatable(actor).__index
	assert(index.__CLASS and getmetatable(index) and actor.__CLASSNAME=="TestActor")
	talents[2].target=talents[1].target
	local map=env.game.level.map
	local calls=0
	function index:lineFOV(x,y)
		calls=calls+1
		if map.blocked then
			return {set_corner_block=noop,step=function() return nil,nil,x+1,y end}
		end
		return ray(self.x,self.y,x,y)
	end
	-- Hide the real class and its lineFOV override from metatable probes.
	getmetatable(actor).__metatable={__index={}}
	function actor:preUseTalent(t)
		map.blocked=t.id==2
		return true
	end
	local available=actor:aiGetAvailableTalents(actor,nil,{1,1})
	assert(calls==2 and #available==1 and available[1]==1)

	local original=pairs
	local ball,tmp={type="ball"},{}
	local hooks,timeouts=0,0
	pairs=function(t)
		if t==ball then return original{type="ball",radius=4} end
		if t==tmp then
			hooks=hooks+1
			return original{virtual={dur=2}}
		end
		return original(t)
	end
	-- Exercise both a replacement after loading and a preloaded wrapper.
	local custom,make=setup(base)
	for _,factory in ipairs{new,make} do
		local a=factory(1)
		a.tmp=tmp
		a.tempeffect_def.virtual={decrease=1,on_timeout=function() timeouts=timeouts+1 end}
		a:timedEffects()
	end
	local result=custom.engine.Target:getType(ball)
	pairs=original
	assert(result.radius==4 and result.ball==4)
	assert(hooks==2 and timeouts==2)

	-- A replacement next must never be called to probe the effect table.
	local advance=next
	next=function(t,k)
		assert(t~=tmp,"custom next invoked by idle shortcut")
		return advance(t,k)
	end
	local _,preloaded=setup(base)
	for _,factory in ipairs{new,preloaded} do
		local a=factory(1)
		a.tmp=tmp
		a:timedEffects()
	end
	next=error
	local _,withCOverride=setup(base)
	withCOverride(1):timedEffects()
	next=advance
end
modChecks(false)
if hasBase then modChecks(true) end

local env,new=setup(false)
local a=new(1)
-- Disable trace allocation sinking when measuring idle effects.
if jit then jit.off(a.timedEffects,true) end
collectgarbage()
collectgarbage("stop")
local before=collectgarbage("count")
for i=1,1000 do a:timedEffects() end
local delta=collectgarbage("count")-before
collectgarbage("restart")
assert(delta<1,"idle timedEffects heap growth: "..delta)
print("Batch 117 AI projection regressions passed")
