-- Exercise the desktop actor description builder with an inspected actor.
local function read(path)
	local f = assert(io.open(path))
	local text = f:read("*a")
	f:close()
	return text
end
local setup = assert(read("tests/mobile_b160_talent_details_test.lua"):match("^(.-)for _, file in ipairs"))
local h, Talents, Combat, I18N, register, loadClass = assert(loadstring(setup ..
	"return h, Talents, Combat, I18N, register, loadClass", "B160 fixture"))()
local Info = require "mod.class.uiset.MobileMonsterInfo"
local Stats = loadClass("engine.interface.ActorStats", "game/engines/default/engine/interface/ActorStats.lua")
Stats:defineStat("Dexterity", "dex")
Stats:defineStat("Magic", "mag")
local Inscriptions = loadClass("mod.class.interface.ActorInscriptions", "game/modules/tome/class/interface/ActorInscriptions.lua")
local actorSource = read("game/modules/tome/class/Actor.lua")
local Actor = {resources_def={}}
for _, class in ipairs{Stats, Talents, Combat, Inscriptions} do
	for k,v in pairs(class) do if type(v)=="function" then Actor[k]=v end end
end
local function method(name,source)
	local body = assert((source or actorSource):match("(function _M:"..name.."%b().-\nend)"))
	setfenv(assert(loadstring(body,"@/mod/class/Actor.lua")),setmetatable({_M=Actor},{__index=_G}))()
end
method("getTalentFullDescription")
method("getReplacedSustains")
method("alterTalentLevelRaw")
package.loaded["mod.class.Actor"] = Actor
Talents.is_a_type = {}
package.loaded["mod.class.interface.ActorObjectUse"] = {max_object_use_talents=0}
local env = setmetatable({newTalent=register, newTalentType=function() end, Talents=Talents, DamageType=package.loaded["engine.DamageType"]}, {__index=_G})
local data = read("game/modules/tome/data/talents.lua")
local setupTalents = assert(data:match("(local tacticals = {}.-Talents.main_env = getfenv%(1%))"))
-- Open Art resolves display entities via Tiles:hasImage during registration.
package.loaded["engine.Tiles"] = {hasImage=function() return true end}
package.loaded["engine.Entity"] = {new=function(t) return t end}
package.loaded["engine.Astar"] = {}
setfenv(assert(loadstring(setupTalents,"@/data/talents.lua")),env)()
Talents.is_a_type = {}
for _, file in ipairs{"techniques/combat-techniques","techniques/2h-assault","spells/fire","spells/arcane","misc/inscriptions","misc/objects"} do
	local path = "/data/talents/"..file..".lua"
	setfenv(assert(loadstring(read("game/modules/tome"..path),"@"..path)),env)()
end
-- Register just the passive, without the adjacent summon templates.
local bones="/data/talents/spells/master-of-bones.lua"
local passive=assert(read("game/modules/tome"..bones):match('(newTalent{%s*name = "Shattered Remains".-\n})'))
setfenv(assert(loadstring(passive,"@"..bones)),env)()
local calls = 0
local function poison()
	calls = calls + 1
	error("unexpected access")
end
Actor.attr = function(self,key) return self[key] end
Actor.getTalentTypeMastery = function() return 1 end
Actor.triggerHook = function() end
method("getSpeed")
method("getTalentSpeed")
method("getTalentSpeedType")
method("getInven",read("game/engines/default/engine/interface/ActorInventory.lua"))
method("hasEffect",read("game/engines/default/engine/interface/ActorTemporaryEffects.lua"))
Actor.INVEN_MAINHAND,Actor.INVEN_OFFHAND=1,2
Actor.T_BLIGHTED_SUMMONING="T_BLIGHTED_SUMMONING"
Actor.STAT_MAG=Stats.STAT_MAG
method("getTalentCooldown")
local NPC = setmetatable({}, {__index=Actor})
local actor = setmetatable({
	stats={20,20}, inc_stats={0,0}, talents={}, talent_cd_reduction={all=1}, tmp={}, sustain_talents={},
	combat_physspeed=1.25, combat_spellspeed=1.15, combat={physspeed=0.9},
	talents_def=Talents.talents_def, talents_types_mastery={}, talents_cd=setmetatable({},{__index=poison}),
	inven={{{identify=poison, identified=false, name="SECRET",combat={physspeed=1.5}}},{}}, turn_procs={sentinel=1},
}, {__index=NPC})
local originalFormat, originalRng = string.format, rng
local function item(id)
	local t = assert(Talents.talents_def[id])
	actor.talents[id]=5
	return {id=id,talent=t,name=t.name,mode=t.mode,raw_level=5,eff_level=5}
end
local precise,flame,ray,cleave = item("T_PRECISE_STRIKES"),item("T_FLAME"),item("T_MANATHRUST"),item("T_FEARLESS_CLEAVE")
local regen = item("T_INFUSION:_REGENERATION_1")
local staff = item("T_COMMAND_STAFF")
regen.is_inscription = true
local name = regen.talent.short_name
actor.inscriptions = {name}
actor.inscriptions_data = {[name]={__id=1,heal=187,dur=5,cooldown=14,item_name="PRIVATE"}}
local function detail(it)
	return Info.sheetTalentDetails(actor,it,false)
end
local remains=item("T_SHATTERED_REMAINS")
local rush=item("T_RUSH")
flame.talent.is_spell=true
ray.talent.is_spell=true
local function parity(it,label)
	local expected=actor:getTalentFullDescription(it.talent):toString()
	local actual=detail(it)
	print(label,it.id,expected==actual,actor:getTalentSpeed(it.talent))
	assert(not actual:find("SECRET",1,true))
	return actual==expected
end
local summoner=setmetatable({
	__CLASSNAME="mod.class.NPC", talents={}, stats={10,47}, inc_stats={0,5},
	talents_cd={[flame.id]=98765},turn_procs={sentinel=1},
}, {__index=NPC})
actor.summoner=summoner
local base=actor:combatSpellpower()
local same=parity(flame,"summon without bonus")
summoner.talents[Actor.T_BLIGHTED_SUMMONING]=1
assert(actor:combatSpellpower()>base)
same=parity(flame,"summon with bonus") and same
assert(summoner.stats[2]==47 and summoner.turn_procs.sentinel==1 and summoner.talents_cd[flame.id]==98765)
actor.summoner=nil
local weapon=actor.inven[1][1]
for _,it in ipairs{precise,cleave,rush} do
	same=parity(it,"weapon") and same
	actor.inven[2][1]={combat={physspeed=1.75}}
	same=parity(it,"dual") and same
	actor.inven={{},{}}
	same=parity(it,"unarmed") and same
	actor.inven={{weapon},{}}
end
assert(same)
for _,locale in ipairs{"en_US","zh_hans"} do
	I18N:setLocale(locale)
	config.settings.locale = locale
	for _,it in ipairs{precise,flame,ray,cleave,remains} do
		local t=it.talent
		local info,damage=t.info,t.getDamage
		local function compare(value)
			actor.stats[1],actor.stats[2]=value,value
			local expected=actor:getTalentFullDescription(t):toString()
			local actual=detail(it)
			assert(actual==expected,it.id.." expected "..expected.." got "..actual)
			assert(actual:find(_t"Description: ",1,true))
			return actual
		end
		local low,high=compare(20),compare(65)
		assert((low~=high)==(it~=cleave))
		assert(t.info==info and t.getDamage==damage and actor.talents[it.id]==5)
		print(locale,it.id,"desktop parity")
	end
end
for _,it in ipairs{regen,staff} do
	local expected=actor:getTalentFullDescription(it.talent):toString()
	local text=detail(it)
	assert(text==expected and not text:find("PRIVATE"),it.id.." got "..text)
	print(it.id,"desktop parity")
end
assert(calls==0 and originalFormat==string.format and originalRng==rng)
h.checkSafety()

local function refused(it)
	local text = detail(it)
	assert(text:find("仅凭公开",1,true) or text:find("public talent data alone",1,true),text)
end
local reverse=remains.talent._getDamage
remains.talent._getDamage=poison
refused(remains)
remains.talent._getDamage=remains.talent._getArmor
refused(remains)
remains.talent._getDamage=reverse
actor.summoner={__CLASSNAME="unknown", knowTalent=poison, getMag=poison}
refused(flame)
actor.summoner=summoner
summoner.getMag=poison
refused(flame)
summoner.getMag=nil
actor.summoner=nil
local alias=precise.talent._info
precise.talent._info=poison
refused(precise)
precise.talent._info=alias
actor.getTalentFullDescription=poison
refused(precise)
actor.getTalentFullDescription=nil
refused{id=precise.id,talent={id=precise.id,info=poison}}
actor.inscriptions[1]=nil
refused(regen)
actor.inscriptions[1]=name
actor.__inscription_data_fake={heal=99999,dur=10}
assert(detail(regen):find("187",1,true))
actor.__inscription_data_fake=nil
staff.talent.is_object_use=true
refused(staff)
staff.talent.is_object_use=nil
local damage=flame.talent.getDamage
flame.talent.getDamage=poison
refused(flame)
flame.talent.getDamage=damage
actor.talents_cd[flame.id]=98765
assert(not detail(flame):find("98765",1,true))
local plain=flame.talent.info(actor,flame.talent)
local speed,random=Actor.getTalentSpeed,math.random
Actor.getTalentSpeed=function(self,t)
	self.talents[t.id]=99
	self.stats[1]=77
	self.turn_procs.sentinel=2
	t.getDamage=nil
	string.format=poison
	assert(math.random~=random)
	math.random()
end
assert(detail(flame)==plain)
Actor.getTalentSpeed=speed
assert(actor.stats[1]==65 and actor.turn_procs.sentinel==1 and actor.talents[flame.id]==5)
assert(actor.talents_cd[flame.id]==98765 and flame.talent.getDamage==damage)
assert(not actor.inven[1][1].identified)
assert(calls==0 and string.format==originalFormat and math.random==random and rng==originalRng)
h.checkSafety()

-- Check eligibility independently of whether a particular formula needs
-- equipment or additional parameters absent from this fixture.
local level=Actor.getTalentLevel
local entered
Actor.getTalentLevel=function(self,t,...)
	if t==Talents.talents_def[entered.id] then error("Expected a detached definition") end
	if type(t)=="table" and t.id==entered.id then entered.seen=true end
	return level(self,t,...)
end
local slots,objects=0,0
for id,t in pairs(Talents.talents_def) do
	local group=t.type[1]
	if t.is_inscription or group:match("/objects$") and not t.hide then
		local it=item(id)
		if t.is_inscription then
			local slot=assert(tonumber(t.short_name:match("_(%d)$")))
			actor.inscriptions={[slot]=t.short_name}
			actor.inscriptions_data={[t.short_name]={__id=slot}}
			slots=slots+1
		else
			objects=objects+1
		end
		entered={id=id}
		detail(it)
		assert(entered.seen,id)
	end
end
Actor.getTalentLevel=level
print("Eligible inscription and object definitions",slots,objects)
assert(slots==204 and objects==16)
assert(calls==0 and originalFormat==string.format and originalRng==rng)
h.checkSafety()

-- Register the original formulas and the shared archery range provider.
local Archery=loadClass("mod.class.interface.Archery","game/modules/tome/class/interface/Archery.lua")
for _,key in ipairs{"archery_range","hasArcheryWeapon","hasArcheryWeaponQS"} do Actor[key]=Archery[key] end
env.archery_range=Archery.archery_range
local function definition(file,name,prefix)
	local path="/data/talents/"..file..".lua"
	local source=read("game/modules/tome"..path)
	local body=assert(source:match('(newTalent{%s*name = "'..name..'".-\n})'),name)
	if prefix then body=assert(source:match(prefix))..body end
	setfenv(assert(loadstring(body,"@"..path)),env)()
end
definition("techniques/combat-training","Heavy Armour Training")
definition("techniques/duelist","Dual Weapon Mastery")
definition("gifts/antimagic","Resolve","(local function combatTalentPhysicalMindDamage.-\nend\n)")
definition("techniques/munitions","Explosive Shot")
definition("techniques/sniper","Snipe")
local shots="/data/talents/cunning/called-shots.lua"
setfenv(assert(loadstring(read("game/modules/tome"..shots),"@"..shots)),env)()
local kill=item("T_SKIRMISHER_THROAT_SMASHER")
local training,dual,resolve,shot,snipe=item("T_ARMOUR_TRAINING"),item("T_DUAL_WEAPON_MASTERY"),item("T_RESOLVE"),item("T_EXPLOSIVE_SHOT"),item("T_SNIPE")
for _,stat in ipairs{"str","cun","wil"} do
	Stats:defineStat(stat,stat)
	local index=Stats.stats_def[stat].id
	actor.stats[index],actor.inc_stats[index]=35,0
	local key="get"..stat:capitalize()
	Actor[key]=Stats[key]
end
Actor.INVEN_BODY,Actor.INVEN_QUIVER=3,4
Actor.INVEN_QS_MAINHAND,Actor.INVEN_QS_QUIVER=5,6
Actor.INVEN_INVEN=7
actor.inven={{},{},{},{},{},{},setmetatable({},{__index=poison})}
local good=true
local function gear(it,label)
	local expected=actor:getTalentFullDescription(it.talent):toString()
	env.mult,env.block,env.chance=11,12,13
	local actual=detail(it)
	assert(env.mult==11 and env.block==12 and env.chance==13)
	print(label,it.id,actual==expected)
	assert(not actual:find("SECRET",1,true) and not actual:find("98765",1,true))
	good=good and actual==expected
	return expected
end
local bare=gear(training,"bare")
actor.inven[3][1]={type="armor",subtype="heavy",name="SECRET",identify=poison}
local heavy=gear(training,"heavy")
actor.inven[3][1].subtype="massive"
assert(heavy~=bare and heavy~=gear(training,"massive"))
gear(resolve,"resolve")
local single=gear(dual,"no offhand")
actor.inven[1][1]=weapon
local knife={type="weapon",subtype="dagger",combat={dam=55,dammod={dex=1.1},physspeed=1.1},identify=poison,name="SECRET"}
actor.inven[2][1]=knife
assert(single~=gear(dual,"dual"))
actor.inven[2]={}
local bow={type="weapon",subtype="bow",name="SECRET",identified=false,identify=poison,getName=poison,
	archery_kind="bow",archery="arrow",combat={range=9,physspeed=1.3}}
local ammo={archery_ammo="arrow",combat={capacity=20}}
actor.inven[1][1]=bow
actor.archery_bonus_range=2
actor.talents_cd[shot.id]=98765
local empty=gear(shot,"no ammo")
actor.inven[4][1]={archery_ammo="sling",combat={}}
assert(empty==gear(shot,"wrong ammo"))
actor.inven[4][1]=ammo
assert(empty~=gear(shot,"bow") and actor:getTalentRange(shot.talent)==11)
gear(snipe,"snipe")
gear(kill,"kill shot")
local range,reverseRange=kill.talent.range,kill.talent._range
kill.talent._range=poison
refused(kill)
kill.talent._range=reverseRange
kill.talent.range=poison
refused(kill)
kill.talent.range=range
local exported=Archery.archery_range
Archery.archery_range=poison
refused(kill)
Archery.archery_range=exported
bow.combat.range=nil
refused(kill)
bow.combat.range=9
local getSpeed=Actor.getSpeed
local checked=false
Actor.getSpeed=function(self,kind)
	local projected=self:getInven("MAINHAND")[1]
	assert(projected~=bow and projected.combat~=bow.combat and not getmetatable(projected))
	assert(not projected.identify and not projected.getName and not projected.name and projected.identified==nil)
	assert(not pcall(self.getInven,self,"INVEN") and not pcall(self.getInven,self,7))
	assert(not pcall(function() return self.inven end))
	projected.combat.range=17
	checked=true
	return getSpeed(self,kind)
end
detail(kill)
assert(checked and bow.combat.range==9)
Actor.getSpeed=getSpeed
actor.inven[5],actor.inven[6]=actor.inven[1],actor.inven[4]
actor.inven[1],actor.inven[4]={},{}
actor.inven[5].worn,actor.inven[6].worn=false,false
actor.warden_swap=true
gear(snipe,"quickset")
assert(good)
assert(not bow.identified and bow.combat.range==9 and knife.combat.dammod.dex==1.1 and actor.talents_cd[shot.id]==98765)
assert(calls==0 and originalFormat==string.format and originalRng==rng)
h.checkSafety()

-- Exercise the actual anomaly and trap formulas, including nested trap summaries.
method("getShieldAmount")
Actor.getParadox=function(self) return self.paradox end
actor.paradox,actor.level=300,35
local function fileChunk(file,pattern)
	local path="/data/talents/"..file..".lua"
	local source=read("game/modules/tome"..path)
	if pattern then source=assert(source:match(pattern)) end
	setfenv(assert(loadstring(source,"@"..path)),env)()
end
fileChunk("chronomancy/chronomancer","(getParadoxModifier = .-getParadoxSpellpower = .-\nend)")
fileChunk("chronomancy/anomalies","(getAnomalyDamage = .*)")
fileChunk("cunning/cunning","(cuns_req_unlock = %b{})")
fileChunk("cunning/traps")
Actor.trap_effectiveness=Talents.trap_effectiveness
for _,id in ipairs{"T_TRAP_MASTERY","T_TRAP_PRIMING","T_TRAP_LAUNCHER"} do Actor[id]=id end
local player=setmetatable({player=true,talents={}}, {__index=NPC})
local state={unlocked_talents={}}
local unlock=assert(read("game/modules/tome/class/GameState.lua"):match("(function _M:unlockTalentCheck%b().-\nend)"))
setfenv(assert(loadstring(unlock)),setmetatable({_M=state},{__index=_G}))()
game.state=state
game.getPlayer=function() return player end
game.party={hasMember=function(_,who) return who==player end}
for id in pairs(env.trap_mastery_tids) do state.unlocked_talents[id]=true end
actor.trap_primed="T_SPRINGRAZOR_TRAP"
actor.talents[actor.trap_primed]=1
actor.turn_procs.trap_mastery_tid="sentinel"
local averages,percentages=0,0
local draw=math.random
-- Standalone LuaJIT has no native engine rng. Count calls and sample
-- the supplied bounds without resetting or replaying any sequence.
local api={
	avg=function(low,high,n)
		assert(n==3 and high>low)
		averages=averages+1
		local total=0
		for i=1,n do total=total+draw(math.floor(low),math.floor(high)) end
		return total/n
	end,
	percent=function(chance)
		assert(chance>=0 and chance<=100)
		percentages=percentages+1
		return draw(100)<=chance
	end,
}
rng=api
local passed=0
local function randomDescription(id,expectedAvg,expectedPct)
	local it=item(id)
	local a,p=averages,percentages
	env.dam="unchanged"
	local text=detail(it)
	if expectedPct==1 then assert(text:find(Talents.talents_def[actor.trap_primed].name,1,true)) end
	local ok=text:find(_t"Description: ",1,true) and averages-a==expectedAvg and percentages-p==expectedPct
	print(id,ok and "full" or "missing",averages-a,percentages-p)
	if ok then passed=passed+1 end
	assert(actor.turn_procs.trap_mastery_tid=="sentinel" and actor.talents[id]==5)
	assert(rng==api and string.format==originalFormat and math.random==draw and env.dam=="unchanged")
end
for _,suffix in ipairs{"BLINK","CALCIFY","DEUS_EX","DISPLACEMENT_SHIELD","ENTROPY","EVIL_TWIN",
	"FLAWED_DESIGN","HASTE","INTERSECTING_THREADS","PROBABILITY_TRAVEL","SLOW"} do
	randomDescription("T_ANOMALY_"..suffix,suffix=="PROBABILITY_TRAVEL" and 2 or 1,0)
end
randomDescription("T_TRAP_MASTERY",0,1)
randomDescription("T_TRAP_PRIMING",0,1)
assert(passed==13 and averages==12 and percentages==2)
local blink=item("T_ANOMALY_BLINK")
local mastery=item("T_TRAP_MASTERY")
local before=averages
refused{id=blink.id,talent={id=blink.id,info=poison}}
Info.sheetTalentDetails(actor,blink,true)
assert(averages==before)
local duration=env.getAnomalyDuration
env.getAnomalyDuration=poison
refused(blink)
env.getAnomalyDuration=duration
assert(calls==0 and averages==before)

-- Failure before info still permits the original body with a real roll.
actor.getTalentRange=poison
local body=detail(blink)
actor.getTalentRange=nil
assert(averages==before+1 and not body:find(_t"Description: ",1,true))
local avg=api.avg
local failures=0
api.avg=function()
	failures=failures+1
	string.format=poison
	error("failed engine roll")
end
refused(blink)
api.avg=avg
assert(failures>0 and rng==api and string.format==originalFormat and math.random==draw)

local launcher=Talents.talents_def.T_TRAP_LAUNCHER
local stealth=launcher.trapStealth
launcher.trapStealth=poison
refused(mastery)
launcher.trapStealth=stealth
local trap=Talents.talents_def[actor.trap_primed]
local short=trap.short_info
trap.short_info=poison
refused(mastery)
trap.short_info=short
assert(calls==0 and percentages==2)
state.unlocked_talents=nil
assert(detail(mastery):find(_t"Description: ",1,true))
assert(state.unlocked_talents==nil and percentages==3 and actor.turn_procs.trap_mastery_tid=="sentinel")
assert(actor.talents_cd[shot.id]==98765 and calls==0 and rng==api)
rng=originalRng
h.checkSafety()

-- Enemy-only edge cases. Compare the original formulas with the inspection view.
definition("techniques/thuggery","Skullcracker")
definition("psionic/mentalism","Psychometry")
definition("psionic/solipsism","Clarity")
local skull,psych,clarity=item("T_SKULLCRACKER"),item("T_PSYCHOMETRY"),item("T_CLARITY")
actor.warden_swap=nil
actor.combat_dam=17
Actor.INVEN_HEAD=8
actor.inven={[7]={worn=false,{power_source={nature=true},material_level=5}}}
gear(skull,"no head slot")
actor.inven[8]={worn=true}
gear(skull,"empty head slot")
local Object={}
local source=read("game/modules/tome/class/Object.lua")
for _,key in ipairs{"getPriceFlags","getPowerRank"} do
	local body=assert(source:match("(function _M:"..key.."%b().-\nend)"))
	setfenv(assert(loadstring(body,"@/mod/class/Object.lua")),setmetatable({_M=Object},{__index=_G}))()
end
Object.attr=Actor.attr
package.loaded["mod.class.Object"]=Object
local helm=setmetatable({name="SECRET",identify=poison,material_level=3,metallic=true,egoed=true,
	wielder={combat_armor=10,resists={FIRE=18}},power_source={psionic=true}}, {__index=Object})
actor.inven[8][1]=helm
local metal=gear(skull,"metal helm")
helm.metallic=nil
assert(gear(skull,"light helm")~=metal)
helm.getPriceFlags=poison
refused(skull)
helm.getPriceFlags=nil
actor.psychometry_power=98765
local bonus=gear(psych,"one worn")
actor.inven[1]={worn=true,{power_source={nature=true},material_level=1},{power_source={arcane=true}}}
assert(bonus~=gear(psych,"two worn"))
assert(actor.psychometry_power==98765 and helm.wielder.resists.FIRE==18)

local count=psych.talent.getPsychometryCount
psych.talent.getPsychometryCount=poison
refused(psych)
psych.talent.getPsychometryCount=count
local pack=actor.inven[7]
actor.inven[7]=setmetatable({worn=true, {power_source={nature=true},material_level=5}}, {__index=poison})
local safeBonus=detail(psych)
actor.inven[7]=pack
assert(safeBonus==actor:getTalentFullDescription(psych.talent):toString())

local c=clarity.talent
local previous,open,md5=c.info,fs.open,package.loaded.md5
local tail=" Exceptional focus on this talent can suppress your solipsism threshold."
local wrapper=assert(loadstring("local info,tail=..."..("\n"):rep(155)..[[return function(...)
	local res = info(...)
	if type(res) ~= "string" or #res < #tail or res:sub(-#tail) ~= tail then return res end
	local tr = _t(tail)
	if tr == tail then return res end
	return res:sub(1, -#tail - 1)..tr
end]],"@/hooks/chn-mod/load.lua"))
local digest="7d10b95eba9dc00104d37fa2c62c465b"
fs.open=function(path)
	if path=="/hooks/chn-mod/load.lua" then return {read=function() return path end,close=function() end} end
end
package.loaded.md5={sumhexa=function() return digest end}
c.info,c.__chn_clarity=wrapper(previous,tail),true
local translate=_t
_t=function(text,...) if text==tail then return " Translated tail." end return translate(text,...) end
actor.solipsism_threshold=0.3
assert(gear(clarity,"translated tail"):find("Translated tail",1,true))
actor.max_level=50
gear(clarity,"no tail")
_t=translate
digest="unknown"
refused(clarity)
digest="7d10b95eba9dc00104d37fa2c62c465b"
c.info=wrapper(poison,tail)
refused(clarity)
c.info,c.__chn_clarity,fs.open,package.loaded.md5=previous,nil,open,md5
assert(good and calls==0 and originalFormat==string.format and originalRng==rng)
h.checkSafety()
print("Enemy talent details: PASS")
