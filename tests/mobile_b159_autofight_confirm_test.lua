-- Headless targeting with production Target, GameTargeting and talent actions.
local Mobile, host = assert(loadfile("tests/mobile_ui_29b_test.lua"))("production_target")
if not jit then
	-- The headless host loads utils.lua without engine/init.lua. Install
	-- the same yieldable action bridge as Wasm before loading ActorTalents.
	local bridge = require "engine.BrowserTalent"
	util.callTalentAction, util.talentCoroutine = bridge.call, bridge.running
end
package.loaded["engine.DamageType"] = {}
local Project = require "engine.interface.ActorProject"
local ui = Mobile.new()
local g = host(true, ui)
local p, map, key = g.player, g.level.map, g.targetmode_key
config.settings.locale = "en_US"
string.tformat=string.format
local f = assert(io.open("game/modules/tome/class/Player.lua"))
local method = assert(f:read("*a"):match("function _M:getTarget%(typ%).-\nend"))
f:close()
assert(loadstring("local _M = ...\n"..method))(p)
function p:attr(k) return self[k] end
function p:getTalentLevel() return 1 end
function p:getTalentRange(t) return t.range end
function p:getTalentTarget(t) return t.target(self,t) end
function p:combatTalentSpellDamage() return 30 end
function p:spellCrit(n) return n end
function g:playSoundNear() end
function map:particleEmitter() end
function map:checkAllEntitiesCount() return 0 end
map.seens_fn = function(x) return x <= 12 end
map.remembers_fn = function() return false end
local shots = {}
function p:project(tt,x,y) shots[#shots+1] = {x,y,tt} end
local function spell(file, name)
	local env = setmetatable({
		thaumaturgyCheck = function() return false end,
		thaumaturgyBeamDamage = function(_,d) return d end,
		DamageType = {}, rng = {avg=function(a) return a end},
		core = {shader={active=function() return false end}},
	}, {__index=_G})
	local selected
	env.newTalent = function(t) if t.name == name then selected = t end end
	setfenv(assert(loadfile("game/modules/tome/data/talents/spells/"..file..".lua")), env)()
	return assert(selected)
end
local beam = spell("air","Lightning")
local Talents = require "engine.interface.ActorTalents"
local tm = require "engine.TouchManager"
local mouse = require("engine.Mouse").new()
g.w,g.h,g.mouse,g.dialogs=1714,771,mouse,{}
mouse:setCurrent()
beam.id,beam.mode="T_LIGHTNING","activated"
Talents.talents_def[beam.id]=beam
setmetatable(p,{__index=Talents})
p.talents,p.talents_cd={[beam.id]=1},{}
p.mobile_autofight_mode,p.mobile_autofight_talent="talent",beam.id
p.life,p.max_life=100,100
p.canProject=Project.canProject
local starts,spent=0,0
function p:preUseTalent() return true end
function p:postUseTalent(_,ret) if ret then spent=spent+1 end return ret end
function p:logTalentMessage() starts=starts+1 end
function g.logNewest() return nil,1 end
local foe={x=12,y=10,uid=2,name="Foe",life=10,max_life=10,__is_actor=true}
map.grid[12]={[10]={[engine.Map.ACTOR]=foe}}
g.level.entities={foe}
local time=1000
local function touch(up,delay,name)
	time=time+delay
	local z=assert(mouse:getZone(name or "mobile_autofight"))
	tm:onTouch(mouse,1,(z.x1+z.x2)/2,(z.y1+z.y2)/2,0,0,1,up,false,1,time)
end
local function tap(name)
	touch(false,100,name)
	touch(true,45,name)
end
local function start()
	ui:syncMobileZones(mouse,true)
	ui._af_preview=ui:_autoFightPlan(p,true)
	assert(ui._af_preview.aim and not ui._af_preview.reason,ui._af_preview.reason)
	tap()
	assert(ui:isTargeting() and g.target_co)
	ui._af_preview=nil
	ui:syncMobileZones(mouse)
end
-- A throwing addon must not retain the request or replace its error object.
do
	local failure = {}
	function p:useTalent(tid)
		assert(ui._af_request and tid == beam.id)
		error(failure, 0)
	end
	local ok, err = pcall(ui.performAutoFight, ui, p)
	p.useTalent = nil -- Restore the inherited implementation for the next tap.
	assert(not ok and err == failure)
	assert(ui._af_request == nil, "failed autofight retained its request")
end
start()
assert(starts==1 and spent==0 and #shots==0)
assert(g:targetMouse("left",(15-map.mx)*64+1,(11-map.my)*64+1,nil,nil,"button"))
assert(g.target.target.x==15 and g.target.target.y==11)
tap()
assert(#shots==1 and shots[1][1]==15 and shots[1][2]==11, "second autofight tap did not cast at the current spot")
assert(not ui:isTargeting() and starts==1 and spent==1 and #key.triggered==1 and key.triggered[1]=="ACCEPT")

assert(p.talents_cd[beam.id])
p.talents_cd={} -- Begin independent gesture cases after cooldown.
local function cancel()
	tap("mobile_target_cancel")
	assert(not ui:isTargeting() and not ui._af_aim)
end
local function noCast()
	local n=#key.triggered
	tap()
	assert(ui:isTargeting() and #key.triggered==n and #shots==1)
end
local function appearance()
	local result
	ui._drawButton=function(_,_,label,opts) result={label,opts.alpha,opts.color[1]} end
	ui:_drawAutoFightButton(ui.layout.autofight_btn,nil,false,true,Mobile.evaluateTarget(p,g.level,g.target))
	ui._drawButton=nil
	return unpack(result)
end

start()
local label,alpha=appearance()
assert(label=="CAST" and alpha==0.94)
g.target.target.x=-1
noCast()
assert(select(2,appearance())==0.52)
touch(false,100)
g.target:setSpot(12,10)
touch(true,45)
assert(ui:isTargeting() and #shots==1)
touch(false,100)
tm:onTouchMotion(mouse,1,1,1,100,100,1,1,time+10)
touch(true,45)
assert(ui:isTargeting() and #shots==1)
touch(false,100)
tm:update(time+600)
touch(true,650)
assert(ui:isTargeting() and #shots==1 and #g.dialogs==0)
touch(false,100)
ui:syncMobileZones(mouse,true)
touch(true,45)
assert(ui:isTargeting() and #shots==1)
cancel()

-- The same skill launched via PlayerHotkeys owns a different confirmation route.
local Hotkeys=require "engine.interface.PlayerHotkeys"
p.activateHotkey,p.hotkeyTalent=Hotkeys.activateHotkey,Hotkeys.hotkeyTalent
p.hotkey_page,p.hotkey=1,{{"talent",beam.id}}
local hk=ui.layout.hotkeys
ui:displayHotkeys(1,hk.x,hk.y)
ui:syncMobileZones(mouse,true)
for _,up in ipairs{false,true} do
	time=time+45
	tm:onTouch(mouse,1,hk.x+hk.slot_s/2,hk.y+hk.slot_s/2,0,0,1,up,false,1,time)
end
assert(ui:isTargeting() and ui._targeting_hotkey_slot==1)
ui:syncMobileZones(mouse)
assert(select(2,appearance())==0.24)
noCast()
cancel()

-- Stale releases after binding, actor and scene changes cannot accept.
for _,change in ipairs{"binding","player","level","talent","session","zone","stage"} do
	start()
	touch(false,100)
	local level,session,zone,stage=g.level,g._target_session_id,g.zone,g.target.target_type
	if change=="binding" then p.mobile_autofight_talent="other"
	elseif change=="player" then g.player={}
	elseif change=="level" then g.level={map=map}
	elseif change=="zone" then g.zone={}
	elseif change=="stage" then g.target.target_type={}
	elseif change=="talent" then p.talents[beam.id]=nil
	else g._target_session_id=session+1 end
	touch(true,45)
	g.level,g.player,g._target_session_id,g.zone,g.target.target_type=level,p,session,zone,stage
	p.mobile_autofight_talent,p.talents[beam.id]=beam.id,1
	noCast()
	cancel()
end

-- The normal target warning owns the decision even when triggered here.
local Dialog=require "engine.ui.Dialog"
local answer
function Dialog:yesnoPopup(_,_,fn) answer=fn end
start()
g.target:setSpot(p.x,p.y)
tap()
assert(answer and #shots==1 and spent==1)
answer(true)
assert(not ui:isTargeting() and #shots==1 and spent==1)

-- Only the first request belongs to the button, even in the same coroutine.
local action=beam.action
beam.action=function(actor,t)
	local x=actor:getTarget(actor:getTalentTarget(t))
	if x then return action(actor,t) end
end
start()
local co,session=g.target_co,g._target_session_id
tap()
assert(ui:isTargeting() and g.target_co==co and g._target_session_id==session+1)
ui:syncMobileZones(mouse)
noCast()
cancel()
beam.action=action

-- A use confirmation can return without creating any target. Do not arm
-- a future unrelated request just because its talent id matches.
function g:getGenericTextTiles() return "" end
function p:getTalentDisplayName(t) return t.name end
p.player,p.talents_confirm_use=true,{[beam.id]=true}
ui:syncMobileZones(mouse,true)
ui._af_preview=ui:_autoFightPlan(p,true)
answer=nil
tap()
assert(answer and not ui:isTargeting())
answer(false)
assert(ui:isTargeting())
ui:syncMobileZones(mouse)
noCast()
tap("mobile_target_cast")
assert(#shots==2 and spent==2 and not ui:isTargeting())
-- A fast second touch can arrive before the HUD has rebuilt its zones.
p.talents_confirm_use=nil
p.talents_cd={}
for _,layout in ipairs{"sidebar","floating"} do
	ui.layout=Mobile.computeLayout({x=0,y=0,w=g.w,h=g.h},{hud_layout=layout,dpad_visible=true,hud_scale=1})
	ui:syncMobileZones(mouse,true)
	ui._af_preview=ui:_autoFightPlan(p,true)
	local before,casts=starts,#shots
	tap()
	assert(ui:isTargeting() and #shots==casts)
	tap()
	assert(not ui:isTargeting() and #shots==casts+1 and starts==before+1)
	tap()
	assert(not ui:isTargeting() and #shots==casts+1 and starts==before+1)
	p.talents_cd={}
end
-- A nested request can have no talent field. With useTalent the outer
-- action can even unwind before the button sees the targeting coroutine.
local inner={id="T_INNER",name="Inner",mode="activated"}
Talents.talents_def[inner.id]=inner
p.talents[inner.id]=1
function inner.prepare() end
local hits=0
local function request(actor)
	local x=actor:getTarget{type="beam",range=10}
	if x then hits=hits+1 return true end
end
function inner.action(actor)
	local stack=actor._temp_data.current_talent
	assert(actor:getCurrentTalent()==beam.id and stack[#stack]==inner.id)
	return request(actor)
end
local misfires={}
for _,method in ipairs{"useTalent","callTalent"} do
	beam.action=function(actor)
		if method=="useTalent" then return actor:useTalent(inner.id) end
		return actor:callTalent(inner.id,"action")
	end
	start()
	assert(not g.target.target_type.talent and p:getCurrentTalent()==beam.id)
	local before=#key.triggered
	tap()
	if not ui:isTargeting() or #key.triggered~=before or hits~=0 then
		misfires[#misfires+1]=method
	else
		assert(not ui._af_aim and select(2,appearance())==0.24)
		if method=="useTalent" then
			tap("mobile_target_cast")
			assert(not ui:isTargeting() and hits==1)
		else
			cancel()
			assert(hits==0)
		end
	end
	p.talents_cd={}
	hits=0
end
assert(#misfires==0,"outer button accepted nested aim: "..table.concat(misfires,", "))

-- A completed helper clears __talent_running before a direct untagged aim.
beam.action=function(actor)
	actor:callTalent(inner.id,"prepare")
	assert(not actor.__talent_running)
	return request(actor)
end
start()
assert(select(1,appearance())=="CAST")
tap()
assert(not ui:isTargeting() and hits==1)
beam.action=action
print("B159 autofight confirmation passed")
