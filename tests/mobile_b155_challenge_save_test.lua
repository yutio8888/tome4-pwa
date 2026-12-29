-- Exercise real challenge generation, quest dispatch, party ownership, tick
-- ordering, rewards and save cloning without opening any player files.
package.path="game/engines/default/?.lua;"..package.path
local function noop() end
local function surface() return setmetatable({}, {__index={}}) end
local pattern={}
local function pat() return setmetatable({},pattern) end
pattern.__add,pattern.__mul,pattern.__pow=pat,pat,pat
package.loaded.lpeg=setmetatable({}, {__index=function() return pat end})
core={game={requestNextTick=noop},display={newSurface=surface,newFont=surface,getModesList=function() return {} end},
	serial={checkFormat=function() return true end},mouse={},fov={}}
config,engine,mod,fs,__uids={settings={tome={uiset_mode="Minimalist"}}},{},{class={}},{},{}
rng={range=function() return 3 end}
_t=function(s) return s end
require "engine.utils"
function rng.rarityTable(rewards)
	for _,r in ipairs(rewards) do if r.id=="class_pt" then return r end end
	error("class point unavailable")
end
string.tformat=string.format
util.isAndroid=function() return false end
local function source(path)
	local f=assert(io.open("game/modules/tome/"..path,"r"))
	local s=f:read("*a")
	f:close()
	return s
end
local function production(name)
	local path=name:gsub("%.","/")..".lua"
	local body=source(path)
	for dep in body:gmatch('require "([^"]+)"') do
		package.loaded[dep]=package.loaded[dep] or {}
	end
	assert(loadstring(body,"@/mod/"..path))("mod."..name)
	return assert(package.loaded["mod."..name])
end
local answer
package.loaded["engine.ui.Dialog"]={yesnoPopup=function(_,_,_,cb) answer=cb end}
for _,name in ipairs{"engine.Shader","engine.Particles","engine.Mouse","engine.DebugConsole","tween",
	"engine.Actor","engine.Map"} do package.loaded[name]={} end
require "engine.class"
local Entity=require "engine.Entity"
local Level=require "engine.Level"
local Quest=require "engine.Quest"
local Savefile=require "engine.Savefile"
local AI=require "engine.interface.ActorAI"
local Turns=require "engine.GameTurnBased"
Turns.loaded=noop
engine.interface.GameMusic,engine.interface.GameSound,engine.interface.GameTargeting={loaded=noop},{loaded=noop},{}
engine.KeyBind={new=noop}
package.loaded["mod.class.Zone"]={setup=noop}
package.loaded["engine.Map"].setViewerActor=noop
package.loaded["mod.class.uiset.Minimalist"]={new=noop}
local PartyQuest=production("class.interface.ActorPartyQuest")
local Party=production("class.Party")
local State=production("class.GameState")
local Game=production("class.Game")
-- Keep Entity cloning and attributes, replacing only unrelated combat services.
local function actorClass(name,quests)
	local classTable={_NAME=name}
	class.inherit(Entity,quests,AI)(classTable)
	mod.class[name:match("[^.]+$")]=classTable
	return classTable
end
local Player=actorClass("mod.class.Player",PartyQuest)
local NPC=actorClass("mod.class.NPC",PartyQuest)
function NPC:disappear() self.disappeared=true end
function NPC:removed() self.was_removed=true end
function NPC:setTarget(target) self.ai_target.actor=target end
function NPC:teleportRandom() self.teleported=true end
function NPC:getTalentFromId(tid) return {id=tid,no_npc_use=tid==2} end

-- Use the production challenge effect's callbacks with a minimal effect store.
local effect=assert(source("data/timed_effects/other.lua"):match('newEffect(%{\n%s*name = "ZONE_AURA_CHALLENGE".-\n%})'))
local aura=assert(loadstring("return "..effect))()
Player.EFF_ZONE_AURA_CHALLENGE=1
function Player:hasEffect(id) return self.tmp[id] end
function Player:setEffect(id,_,data) self.tmp[id]=data aura.activate(self,data) end
function Player:removeEffect(id)
	local eff=self.tmp[id]
	self.tmp[id]=nil
	if eff then aura.deactivate(self,eff) end
end
local function reset()
	local p=Player.new{name="hero",level=40,unused_talents=0,energy={value=10},inc_damage={all=5},
		max_life=100,inven={{Entity.new{name="sword"}}},talents={[1]=3,[2]=1},tmp={}}
	local ally=Player.new{name="ally"}
	local party=setmetatable({members={[p]={main=true},[ally]={}},m_list={p,ally}},{__index=Party})
	local state=State.new{}
	state.id_challenge={quests={},rewarded={},level_entering_id=1}
	state.findEventGrid=function() return 20,22 end
	local zone={infinite_dungeon=true,no_worldport=true}
	function zone:makeEntity() return NPC.new{name="target",rank=3,energy={},ai_target={}} end
	function zone:addEntity(level,a,kind,x,y)
		assert(kind=="actor")
		a.x,a.y=x,y
		level.entities[a.uid]=a
		level.e_array[#level.e_array+1]=a
	end
	game=setmetatable({party=party,player=p,state=state,zone=zone,turn=40,energy_per_tick=100,
		log=noop,bignews={say=noop},setupDisplayMode=noop,updateCurrentChar=noop},{__index=Game})
	return p,ally
end
local function enter(n,kind)
	local level=Level.new(n,{w=60,h=60,room_map={{room={zone=game.zone}}}})
	level.data={infinite_dungeon=true,id_challenge=kind}
	game.level=level
	answer=nil
	game.state:infiniteDungeonChallengeFinish(game.zone,level)
	return level
end
local function hunt(refuse)
	local level=enter(21,"headhunter")
	assert(#level.e_array==3 and game.state.id_challenge.quests.headhunter==1)
	answer(refuse)
	game:onTickEndExecute()
	local q=game.player:hasQuest("id-challenge-21")
	if not refuse then
		assert(q.to_kill==3 and q.nb_killed==0 and q.check_level==level)
		for _,m in ipairs(level.e_array) do assert(m.id_challenge_quest==q.id and m.on_die) end
	end
	return q,level
end

-- Count unique reachable objects in the actual save snapshot, including
-- references through table keys and a second reference to the same quest.
local function reachable(root,classname)
	local seen,count={},0
	local function walk(o)
		if type(o)~="table" or seen[o] then return end
		seen[o]=true
		if o.__CLASSNAME==classname then count=count+1 end
		for k,v in pairs(o) do walk(k) walk(v) end
	end
	walk(root:cloneForSave())
	return count
end
local p,ally=reset()
local q,first=hunt(false)
local retained=q.mlist~=nil
p.alias=q
local second=enter(22,"mirror-match")
local mirror=second.e_array[1]
local current=p:hasQuest("id-challenge-22")
assert(current.check_level==second and q.check_level==first and q.status==Quest.PENDING)
local levels=reachable(mirror,"engine.Level")
assert(not retained and levels==0,("headhunter mlist=%s, mirror levels=%d"):format(tostring(retained),levels))
assert(mirror.quests~=p.quests and mirror.alias==mirror.quests[q.id] and mirror.alias~=q)
-- NPC queries follow the main player, independently of the private save graph.
assert(mirror:hasQuest(current.id)==current and mirror:hasQuest(q.id)==q)
assert(p.quests[current.id]==current and p.quests[q.id]==q)
assert(mirror.quests[current.id]~=current and mirror.quests[current.id].id==current.id)
assert(not mirror.alias.check_level and not mirror.quests[current.id].check_level)
game:onTickEndExecute()
assert(q.status==Quest.FAILED and not q.check_level and current.check_level==second)
assert(current.status==Quest.PENDING and game.state.id_challenge.quests["mirror-match"]==1)
assert(mirror.ai=="none" and mirror.faction=="neutral" and mirror:attr("invulnerable")==1)
assert(mirror.max_life==200 and mirror.inc_damage.all==-15 and mirror.energy.value==0)
assert(mirror.inven[1][1]~=p.inven[1][1] and mirror.inven[1][1].name=="sword")
assert(mirror.talents[1]==3 and not mirror.talents[2] and p.talents[2]==1)
mirror:on_bump(p)
answer(false)
assert(mirror.ai=="tactical" and mirror.faction=="enemies" and mirror.ai_target.actor==p and mirror.teleported)
mirror:on_die(p)
assert(current.status==Quest.DONE and p.unused_talents==1 and not current.check_level)
current:check("on_challenge_success",p)
assert(p.unused_talents==1 and game.state.id_challenge.rewarded.class_pt==1)
-- Refusing removes the targets without granting a quest.
p=reset()
q,first=hunt(true)
assert(not q and not p:hasEffect(1))
for _,m in ipairs(first.e_array) do assert(m.disappeared and m.was_removed and not m.id_challenge_quest) end

-- Only successfully placed targets count, even below the rolled minimum.
p=reset()
game.state.findEventGrid=function(_,level)
	if #level.e_array==0 then return 20,22 end
end
first=enter(21,"headhunter")
answer(false)
game:onTickEndExecute()
q=p:hasQuest("id-challenge-21")
assert(#first.e_array==1 and q.to_kill==1 and not q.mlist and first.e_array[1].id_challenge_quest==q.id)
aura.callbackOnKill(p,p.tmp[1],first.e_array[1])
assert(q.nb_killed==1 and q.status==Quest.DONE and p.unused_talents==1)

-- Player kills use the aura. Party and summoned kills use the bound death
-- handler, which credits the main character via ActorPartyQuest.
p,ally=reset()
q,first=hunt(false)
local targets=first.e_array
targets[2].ai_target.actor=p
targets[1]:on_die(p)
assert(q.nb_killed==0)
aura.callbackOnKill(p,p.tmp[1],targets[1])
assert(q.nb_killed==1 and not targets[2].ai_target.actor and targets[2].energy.value==-100)
targets[2]:on_die(ally)
assert(q.nb_killed==2 and q.status==Quest.PENDING)
targets[3]:on_die({summoner=p})
assert(q.status==Quest.DONE and q.nb_killed==3 and not q.check_level and not p.tmp[1])
assert(p.unused_talents==1 and game.state.id_challenge.rewarded.class_pt==1)
assert(q:desc(p):find("3 / 3",1,true) and q.rewarded and q.reward_desc)
targets[3]:on_die(ally)
assert(q.nb_killed==3 and p.unused_talents==1)
local completed=q
for _,mode in ipairs{"elite","outsider","death","exit"} do
	p=reset()
	q,first=hunt(false)
	if mode=="elite" then
		aura.callbackOnKill(p,p.tmp[1],{rank=3,summoner=first.e_array[1]})
		assert(q.status==Quest.PENDING)
		aura.callbackOnKill(p,p.tmp[1],{rank=3})
	elseif mode=="outsider" then first.e_array[1]:on_die({})
	elseif mode=="death" then
		p.dead=true
		aura.callbackOnChangeLevel(p,p.tmp[1])
		p.dead=nil
	else
		-- A temporary side zone retains the original level until real exit.
		game.zone={no_worldport=true}
		game.level=Level.new(1,{})
		aura.callbackOnChangeLevel(p,p.tmp[1])
		game:onTickEndExecute()
		assert(q.check_level==first and q.status==Quest.PENDING)
		game.zone={infinite_dungeon=true}
		game.level=first
		aura.callbackOnChangeLevel(p,p.tmp[1])
		game:onTickEndExecute()
		assert(q.check_level==first and q.status==Quest.PENDING)
		game.level=Level.new(22,{})
		aura.callbackOnChangeLevel(p,p.tmp[1])
		game:onTickEndExecute()
	end
	assert(q.status==Quest.FAILED and not q.check_level and p.unused_talents==0,mode)
end

-- Feed class.load a synthetic legacy quest. Its table dependencies are
-- already in the Savefile cache and the callbacks use actual dumped bytecode.
local function legacyQuest(original,targets)
	local saved=original:cloneForSave()
	-- Resolve the same cached level as the rest of the live game graph.
	saved.check_level=original.check_level
	saved.mlist=targets
	local sf=Savefile.new("challenge")
	local body={"local d={} setLoaded('quest',d)"}
	for k,v in pairs(saved) do
		local value
		if type(v)=="function" then value=("loadstring(%q)"):format(string.dump(v))
		elseif type(v)=="table" then
			sf.loaded[k]=v
			value=("loadObject(%q)"):format(k)
		elseif type(v)=="string" then value=("%q"):format(v)
		else value=tostring(v) end
		body[#body+1]=("d[%q]=%s"):format(k,value)
	end
	body[#body+1]="return d"
	local decoded=class.load(table.concat(body,"\n"),"quest")
	sf:close()
	assert(decoded~=original and decoded.mlist==targets and decoded.on_kill_foe~=original.on_kill_foe)
	return decoded
end
local failed=legacyQuest(q,first.e_array)
local function loadHistory(old)
	local main,other=reset()
	main.quests={["id-challenge-21"]=old}
	game.player=other
	game:loaded()
	assert(main.quests["id-challenge-21"]==old)
	return main
end
for _,history in ipairs{failed,legacyQuest(completed,targets)} do
	local old=history:cloneForSave()
	local list=old.mlist
	assert(reachable(old,"mod.class.NPC")==3)
	local main=loadHistory(old)
	assert(not old.mlist and reachable(old,"mod.class.NPC")==0)
	assert(old.status==history.status and old.reward_desc==history.reward_desc and old:desc(main)==history:desc(main))
	for _,m in ipairs(list) do assert(not m.was_removed and not m.disappeared) end
end
for _,change in ipairs{
	function(o) o.status=Quest.PENDING end,
	function(o) o.status=Quest.COMPLETED end,
	function(o) o.check_level=first end,
	function(o) o.id="id-challenge-22" end,
	function(o) o.use_ui="other" end,
	function(o) o.to_kill=2 end,
	function(o) o.forbid_rewards[1]="other" end,
	function(o) o.nb_killed=-1 end,
	function(o) o.mlist[2].id_challenge_quest="id-challenge-22" end,
	function(o) o.mlist[1].is_headhunter_npc=nil end,
	function(o) o.mlist[3]=o.mlist[2] end,
	function(o) o.mlist.extra=true end,
	function(o) o.mlist[1].on_die=noop end,
	function(o) o.on_kill_foe=noop end,
	function(o) o.on_exit_check=noop end,
	function(o) o.plugin_callback=noop end,
} do
	local old=failed:cloneForSave()
	change(old)
	local list=old.mlist
	loadHistory(old)
	assert(old.mlist==list)
end
local getinfo=debug.getinfo
debug.getinfo=nil
loadHistory(failed)
debug.getinfo=getinfo
assert(failed.mlist==first.e_array)

-- Legacy active tasks and pending exits belong to the player. Cloning
-- only detaches the copied task, including aliases through other fields.
p=reset()
q,first=hunt(false)
q=legacyQuest(q,first.e_array)
p.quests[q.id]=q
game:loaded()
assert(q.mlist==first.e_array and q.check_level==first)
p.quests.other=Quest.new({id="other",check_level=Level.new(90,{})},p)
local plugin=q:cloneFull()
plugin.id="id-challenge-80"
plugin.on_exit_check=noop
plugin.check_level.level=80
p.quests[plugin.id]=plugin
mirror=enter(22,"mirror-match").e_array[1]
assert(not mirror.quests[q.id].mlist and not mirror.quests[q.id].check_level)
assert(q.mlist==first.e_array and q.check_level==first)
assert(mirror.quests.other.check_level.level==90 and mirror.quests[plugin.id].check_level.level==80)
game:onTickEndExecute()
assert(q.status==Quest.FAILED and not q.check_level and q.mlist==first.e_array)

-- Model a clone callback restoring shared quests after real deep cloning.
for _,shared in ipairs{"table","quest"} do
	p=reset()
	q,first=hunt(false)
	q.mlist=first.e_array
	p.cloneFull=function(self)
		local copy=Player.cloneFull(self)
		if shared=="table" then copy.quests=self.quests else copy.quests[q.id]=q end
		return copy
	end
	mirror=enter(22,"mirror-match").e_array[1]
	assert(mirror.quests[q.id]==q and q.check_level==first and q.mlist==first.e_array)
	assert(p.quests["id-challenge-22"].check_level==game.level)
end
print("B155 challenge save tests passed")
