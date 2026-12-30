-- Isolated replay of a stopped projectile and the stock summon-on-hit path.
local E,T="game/engines/default/engine/","game/modules/tome/"
local function read(path)
  local f=assert(io.open(path,"rb"))
  local s=assert(f:read("*a")); f:close(); return s
end
local function nop() end
local function yes() return true end
local function run(path,src,env)
  return setfenv(assert(loadstring(src,"@"..path)),env)()
end
-- Load stock bodies with their original source locations.
local function extract(path,first,last,env)
  local src=read(path)
  local a=assert(src:find(first,1,true),first)
  local b=assert(src:find(last,a+#first,true),last)
  return run(path,src:sub(1,a-1):gsub("[^\n]","")..src:sub(a,b-1),env)
end
local function method(path,k,out,env)
  local key="function _M:"..k.."("
  local src=read(path)
  local first=assert(src:find(key,1,true))
  local stop=assert(src:find("\nend",first,true))
  env._M=out
  run(path,src:sub(1,first-1):gsub("[^\n]","")..src:sub(first,stop+3),env)
end
local m={ACTOR=3,w=30,h=30,checkAllEntities=nop,lites=yes,particleEmitter=nop}
local target={x=8,y=8}
setmetatable(m,{__call=function(_,x,y) if x==8 and y==8 then return target end end})
local level={map=m,entities={},addEntity=function(self,e) self.entities[e]=e end,removeEntity=function(self,e) self.entities[e]=nil end}
local game={level=level,zone={},logSeen=nop}
local proj,actor,arrow={},{},{}
local c={}
local env=setmetatable({game=game, Map=m,engine={Map=m},rng={},class={inherit=nop},
    config={settings={tome={smooth_move=0}}}, core={fov={}},module=nop,
    util={findFreeGrid=function() return 7,8 end}, _t=function(s)return s end,
    doWardenWeaponSwap=nop,checkWardenFocus=function() return target end,
    newTalent=function(t) c[t.name]=t end,
    require=function(name)
      if name=="engine.Map" then return m end
      if name=="engine.Target" then return {getType=function(_,tg) return tg end} end
      if name=="engine.DamageType" then return {projectingFor=nop} end
      return {}
    end},{__index=_G})
env._M=proj;run(E.."interface/ActorProject.lua",read(E.."interface/ActorProject.lua"),env)
method(E.."Projectile.lua","act",arrow,env)
method(E.."Actor.lua","move",actor,env)
method(E.."Zone.lua","addEntity",game.zone,env)
method(T.."class/NPC.lua","lineFOV",actor,env)
extract(T.."data/talents/misc/misc.lua","-- Default melee attack","--mindslayer resource",env)
local tc=T.."data/talents/chronomancy/threaded-combat.lua"
local src=read(tc)
run(tc,src,env)
local talent=assert(c["Warden's Call"])
local function line()
  local next=true
  return {set_corner_block=nop,step=function() if next then next=false;return target.x,target.y end end}
end
env.core.fov.line=line
-- Real object/actor clone code. Empty loadout, deterministic focus and hit.
package.path="game/engines/default/?.lua;"..package.path
local class=require "engine.class"
table.NIL_MERGE={}
for _,name in ipairs{"clone","merge","update"} do
  run(E.."utils.lua",assert(read(E.."utils.lua"):match("function table%."..name.."%b().-\nend")),env)
end
string.tformat=string.format
string.capitalize=function(s) return s end
env._M=actor
extract(E.."Actor.lua","_M.clone_nodes =", "--- Setup minimap color",env)
extract(T.."class/Actor.lua","_M.clone_nodes =", "-- Use distance maps",env)
env.engine.interface={ActorFOV={init=nop},ActorAI={init=nop}}
env.mod={class={NPC={castAs=nop}}}
env.util.bound=function(n,lo,hi) return math.max(lo,math.min(hi,n)) end
extract(T.."data/talents/chronomancy/chronomancer.lua","makeParadoxClone = function", "-- Make sure we don't run concurrent",env)
local spawns,rolls,accepted,callbacks
local make=env.makeParadoxClone
env.makeParadoxClone=function(...)
  local clone=make(...)
  spawns=spawns+1
  return clone
end
actor.cloneCustom=class.cloneCustom
actor.removeAllMOs=nop;actor.removeTimedEffectsOnClone=nop
actor.getName=function() return "test" end
actor.combatTalentLimit=function() return 50 end
actor.added=nop
actor.check=function(self,key,...) if self[key] then return self[key](self,...) end end
actor.addedToLevel=function(self,...) self:on_added_to_level(...) end
actor.attr=nop; actor.knowTalent=nop
actor.getTalentTarget=function() return {type="hit",range=1} end
actor.getTarget=function(self) return self.blended_target.x,self.blended_target.y end
actor.attackTarget=function(_,t) assert(t==target); accepted=accepted+1 end
actor.canProject=proj.canProject
setmetatable(actor,{__index=proj})
setmetatable(target,{__index=actor})
level.data={}
function level:hasEntity(e) return self.entities[e]~=nil end
method(E.."interface/ActorLife.lua","takeHit",actor,env)
method(E.."interface/ActorLife.lua","die",actor,env)
method(T.."class/interface/Archery.lua","archeryAcquireTargets",actor,env)
local actorPath=T.."class/Actor.lua"
local code=read(actorPath)
local stores=assert(code:match("local sustainCallbackCheck = (%b{})"))
env.sustainCallbackCheck=run(actorPath,"return "..stores,env)
extract(actorPath,"local callbackSnapshots =","--- Generate an iterator to invoke all registered callbacks",env)
actor.T_ATTACK,actor.T_SHOOT="attack","shoot"
actor.triggerHook,actor.getInven,actor.hasEffect,actor.isTalentActive=nop,nop,nop,nop
actor.getTalentFromId,actor.archeryDefaultProjectileVisual,actor.combatSpeed=nop,nop,nop
actor.canMove,actor.hasLOS=yes,yes
actor.hasArcheryWeapon=function() return {name="Bow",combat={range=6}}, {name="Arrow",combat={shots_left=1}} end
actor.forceUseTalent=function(self,id)
  if id=="attack" then return c.Attack.action(self,c.Attack) end
  assert(id=="shoot" and self.x and self.y)
  accepted=accepted+1
end
actor.callTalent=function(self,id,event,...)
  assert(id==talent.short_name)
  callbacks=callbacks+1
  return talent[event](self,talent,...)
end
game.energy_to_act=1000
env.core.key={modState=nop}
env.core.fov.distance=function(x,y,tx,ty)
  assert(x and y and tx and ty,"missing attack coordinates")
  return math.max(math.abs(x-tx),math.abs(y-ty))
end
env.util.getval=function() return 6 end
env.rng.range=function(lo) return lo end
m.isBound=yes
local function setup(event,spent,chance)
  spawns,rolls,accepted,callbacks=0,0,0,0
  env.rng.percent=function(value)
    assert(value==50)
    rolls=rolls+1
    return chance
  end
  level.entities={}
  target.life,target.die_at=100,0
  local source=setmetatable({__CLASSNAME="mod.class.NPC",x=5,y=8,turn_procs={wardens_call=spent},
    life=15,max_life=15,die_at=0,level=1,sight=10,talents={},talents_cd={},sustain_talents={}}, {__index=actor})
  source[env.sustainCallbackCheck[event]]={__priorities={1},__sorted={{1,"talent",1,talent.short_name}}}
  level:addEntity(source)
  return source
end
local function check(source,hit,spent,chance)
  local eligible=hit and not source.dead and not spent
  local triggered=eligible and chance
  assert(callbacks==1 and rolls==(eligible and 1 or 0))
  assert(spawns==(triggered and 1 or 0) and accepted==spawns)
  assert(source.turn_procs.wardens_call==(triggered or spent))
  assert(not source.__project_source)
  assert(level:hasEntity(source)==not source.dead)
  for e in pairs(level.entities) do assert(e==source and not source.dead) end
end

-- Resolve a deterministic physical hit at the damage endpoint of a real
-- stopped projectile. Killing the shooter must not cancel the original hit.
local function replay(dead,hit,spent,chance)
  local source=setup("callbackOnArcheryAttack",spent,chance)
  local attempts=0
  local def={start_x=5,start_y=8,x=8,y=8,typ={line_function=line(),block_path=function() return true,true,true end},
    tg={},damtype=function(x,y,_,caster)
      assert(caster==source and x==target.x and y==target.y and level:hasEntity(caster.__project_source))
      attempts=attempts+1
      if hit then target:takeHit(7,caster) end
      caster:fireTalentCheck("callbackOnArcheryAttack",target,hit)
    end}
  local a=setmetatable({src=source,x=7,y=8,project={def=def},enoughEnergy=yes,
    move=function(self,x,y) self.x,self.y=x,y;return true end},{__index=arrow})
  level:addEntity(a)
  if dead then assert(source:takeHit(20,target)) end
  assert(a:act())
  assert(a.dead and not level:hasEntity(a))
  assert(not a:act())
  assert(attempts==1 and target.life==(hit and 93 or 100))
  check(source,hit,spent,chance)
end
-- Run the production attack tail from reactive damage through the
-- post-hit callbacks. The defender retaliates against an adjacent attacker.
local combat=T.."class/interface/Combat.lua"
local prefix,tail=read(combat):match("^(.-)(%-%- Reactive target on_melee_hit damage.-\nend)")
local melee=run(combat,prefix:gsub("[^\n]","").."return function(self,target,hitted,DamageType) "..tail,env)
local function retaliate(damage)
  local source=setup("callbackOnMeleeAttack",nil,true)
  source.x=7
  target.on_melee_hit={physical=damage}
  local physical={projector=function(src,x,y,typ,amount)
    assert(src==target and x==source.x and y==source.y and typ=="physical")
    source:takeHit(amount,src)
  end}
  assert(melee(source,target,true,{get=function() return physical end}))
  assert(source.life==15-damage and (source.dead==true)==(damage>=15))
  check(source,true,nil,true)
end
retaliate(1)
retaliate(20)
local flags={false,true}
for _,dead in ipairs(flags) do
  for _,hit in ipairs(flags) do
    for _,chance in ipairs(flags) do
      replay(dead,hit,nil,chance)
      replay(dead,hit,true,chance)
    end
  end
end
print("Warden's Call: 16 projectile and 2 melee retaliation cases passed")
