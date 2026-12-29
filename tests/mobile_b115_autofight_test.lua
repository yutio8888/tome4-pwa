-- Batch 115. Exercise the production talent, archery, projection and touch contracts.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
_G._t = function(s) return s end
_G.config = {settings = {mobile_ui = true, locale = "en_US"}}
_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	dp = function(n) return n end,
	bound = function(n, lo, hi) return math.min(hi, math.max(lo, n)) end,
}
local now = 0
_G.core = {
	game = {getTime = function() return now end, getFrameTime = function() return now end},
	mouse = {get=function() return 0,0,0 end, setTouchMouseEvents=function() return true end},
	display = {drawQuad = function() end},
	fov = {distance = function(x,y,u,v) return math.sqrt((x-u)^2+(y-v)^2) end},
}
function table.get(t, i) if t then return t[i] end end
function table.update(dst, src)
	for k,v in pairs(src) do if dst[k] == nil then dst[k] = v end end
	return dst
end
function table.clone(t) return table.update({}, t) end

function table.mergeAdd(dst, src)
	for k,v in pairs(src) do dst[k] = (dst[k] or 0) + v end
	return dst
end
local class = require "engine.class"
for _, name in ipairs {
	"engine.ui.Base", "engine.HotkeysIconsDisplay", "engine.Shader", "engine.Particles",
	"engine.ui.Button", "engine.ui.Textzone", "engine.ui.TextzoneList", "engine.DamageType", "engine.Chat",
} do package.loaded[name] = {} end
local Dialog = {}
class.make(Dialog)
package.loaded["engine.ui.Dialog"] = Dialog
local base = {}
class.make(base)
package.loaded["mod.class.uiset.Minimalist"] = base
_G.__uids = {}
_G.engine = {Map = {ACTOR=2, TERRAIN=1, TRAP=3}}
package.loaded["engine.Map"] = engine.Map
local Entity = require "engine.Entity"
local Mouse = require "engine.Mouse"
local Talents = require "engine.interface.ActorTalents"
local Project = require "engine.interface.ActorProject"
local Archery = require "class.interface.Archery"
package.loaded["mod.class.uiset.MobileInspectCard"] = require "class.uiset.MobileInspectCard"
local Mobile = require "class.uiset.Mobile"

-- Load the actual spell descriptors, so level and thaumaturgy change their live footprint.
local function loadTalent(file, name, id)
	local chunk = assert(loadfile("game/modules/tome/data/talents/"..file..".lua"))
	local env = setmetatable({
		archery_range = Archery.archery_range,
		thaumaturgyCheck = function(p) return p.wide end,
		newTalent = function(t)
			if t.name ~= name then return end
			t.id, t.mode, t.is_spell = id, "activated", file:match("^spells/") ~= nil
			Talents.talents_def[id] = t
		end,
	}, {__index = _G})
	setfenv(chunk, env)()
	return assert(Talents.talents_def[id])
end
local shoot = loadTalent("techniques/archery", "Shoot", "T_SHOOT")
local bolt = loadTalent("spells/arcane", "Manathrust", "T_MANATHRUST")
local lightning = loadTalent("spells/air", "Lightning", "T_LIGHTNING")
local ball = loadTalent("spells/fire", "Fireflash", "T_FIREFLASH")

local ui = setmetatable({_btn_pressed={}, _btn_held={}, _mobile_zone_names={}}, {__index=Mobile})
local gear = {}
local moves, casts, log = {}, {}, ""
local p = setmetatable({
	x=2, y=2, life=100, max_life=100, mana=100, talents={}, talents_cd={},
	attr=Entity.attr, hasArcheryWeapon=Archery.hasArcheryWeapon, archery_range=Archery.archery_range,
	getInven=function(_, name) return gear[name] end,
	getTalentLevel=Talents.getTalentLevelRaw,
	spellFriendlyFire=function() return true end,
	getTalentRadius=function() return 2 end,
	reactionToward=function(_, e) return e.hostile and -1 or 0 end,
	canSee=function(_, e) return e and not e.hidden end,
	canProject=Project.canProject,
	project=function() error("a preview must never project") end,
	preUseTalent=function(self,t) return self.mana >= (t.mana or 0) end,
	useTalent=function(_, tid, ...)
		casts[#casts+1]={tid=tid, target=select(4,...), argc=select("#",...)}
		return true
	end,
	runStop=function(self) self.running=nil end,
	restStop=function(self) self.resting=nil end,
	auto_shoot_talent="desktop",
}, {__index=Talents})
for id in pairs(Talents.talents_def) do p[id], p.talents[id] = id, 1 end
-- The fixtures use straight or 45 degree rays only.
function p:lineFOV(tx,ty)
	local x,y = self.x,self.y
	return {set_corner_block=function() end, step=function()
		if x == tx and y == ty then return end
		x,y = x+util.bound(tx-x,-1,1), y+util.bound(ty-y,-1,1)
		return x,y
	end}
end
local enemy = {__is_actor=true, hostile=true, x=3, y=2, life=50, uid=1}
local far = {__is_actor=true, hostile=true, x=7, y=2, life=100, uid=2}
local ally = {__is_actor=true, x=4, y=2, life=50, uid=3, summoner=p}
local wall
local map = setmetatable({
	w=30, h=30, isBound=function() return true end, seens=function() return true end,
	remembers=function() return true end,
	checkEntity=function(_, x,y,layer,prop) return x==wall and prop=="block_move" end,
	checkAllEntitiesCount=function(self,x,y) return self(x,y,engine.Map.ACTOR) and 1 or 0 end,
}, {__call=function(_, x,y,layer)
	if layer == engine.Map.ACTOR then
		for _,e in ipairs(game.level.entities) do if not e.absent and e.x==x and e.y==y then return e end end
	end
end})
_G.game = {player=p, level={map=map, entities={enemy}}, uiset=ui, dialogs={}, zone={}, mouse=Mouse.new(),
	key={triggerVirtual=function(_, k) moves[#moves+1]=k end},
	logPlayer=function(_,fmt,...) log=fmt:format(...) end}
assert(Mobile.isActorVisibleSafe(p,map,enemy))

local function plan(kind)
	local action = ui:_autoFightPlan(game.player)
	assert(action.kind == kind, action.kind.." expected "..kind)
	return action
end
local function stop(reason, preview)
	local m, n = #moves, #casts
	now, log = now+2000, ""
	ui:performAutoFight(nil,preview)
	assert(m==#moves and n==#casts, "unexpected action: "..tostring(reason))
	if reason then assert(log:find(reason,1,true), log.." expected "..reason) end
end
local function fire(t, target, preview)
	local m,n = #moves,#casts
	ui:performAutoFight(nil, preview)
	assert(#moves==m and #casts==n+1, "expected "..t.name.." got "..log)
	local cast = casts[#casts]
	assert(cast.tid == t.id and cast.target == target)
	assert(cast.argc == (target and 4 or 0), "forced argument in manual aim")
end
local function step(key)
	local m,n = #moves,#casts
	ui:performAutoFight()
	assert(#moves==m+1 and #casts==n and moves[#moves]==key, "expected "..key.." got "..log)
end

local bow = {{type="weapon",subtype="longbow",archery="arrow",archery_kind="bow",combat={range=6}}}
local ammo = {{archery_ammo="arrow", combat={shots_left=5}}}
local sword = {{type="weapon",subtype="longsword",combat={}}}
gear.MAINHAND,gear.QUIVER = bow,ammo
plan("shoot")
fire(shoot,enemy)
ammo[1].combat.tg_type="beam"
assert(plan("shoot").aim and ui:_autoFightSkill(p,shoot)=="aim")
fire(shoot,nil)
ammo[1].combat.tg_type=nil
p.encased_in_ice=1
stop("Encased")
p.encased_in_ice=nil
bow[1].combat.use_resources={mana=2}
ammo[1].combat.use_resources={mana=3}
p.useResources=function(_,costs,check)
	assert(check and costs.mana==5)
	return false
end
stop("Insufficient resources")
assert(bow[1].combat.use_resources.mana==2)
bow[1].combat.use_resources,ammo[1].combat.use_resources=nil,nil
gear.QUIVER=nil
stop("ammo")
gear.QUIVER=ammo
ammo[1].combat.shots_left=0
stop("Out of ammo")
p.infinite_ammo=1
fire(shoot,enemy)
p.disarmed=1
stop("Disarmed")
p.disarmed=nil
p.talents[shoot.id]=nil
stop("not learned")
p.talents[shoot.id]=1
p.life=60
stop("Life <= 60%")
p.life=100
enemy.x,enemy.y=7,7
stop("Out of range")
enemy.y=2
wall=5
stop("Path blocked")
wall=nil
game.level.entities={enemy,ally}
local function checkFriendlyPath(t, foe)
	assert(foe.x==7 and foe.y==2 and ally.x==4 and ally.y==2)
	ally.name,ally.hidden="Stealthed escort",true
	log=""
	local preview=ui:_autoFightPlan(p,true)
	assert(preview.target==foe and not preview.aim and not preview.manual_only and not preview.reason)
	local message,at=preview.context.message,preview.context.at
	fire(t,nil,preview)
	assert(log=="" and preview.context.message==message and preview.context.at==at, "hidden ally leaked through feedback")
	ally.hidden=nil
	preview=ui:_autoFightPlan(p,true)
	assert(preview.target==foe and preview.aim and not preview.reason)
	fire(t,nil,preview)
end
checkFriendlyPath(shoot,enemy)
game.level.entities={enemy}
gear.MAINHAND,gear.OFFHAND,gear.QS_MAINHAND=sword,sword,bow
local preview=plan("move")
p.mobile_autofight_mode,p.mobile_autofight_talent="talent",shoot.id
stop("Switch to bow/sling")
assert(gear.MAINHAND==sword and gear.QS_MAINHAND==bow)
p.mobile_autofight_mode,p.mobile_autofight_talent=nil,nil
p.never_move=1
stop("Cannot move")
p.never_move=nil
p.life=60
stop("Life <= 60%")
p.life=100
enemy.x=3
stop(nil,preview)
p.life=60
stop("Life <= 60%")
p.life=100
game.bump_attack_disabled=true
stop("Bump attack disabled")
game.bump_attack_disabled=nil
plan("attack")
p.warden_swap=1
p.hasDualWeapon=function(_,_,_,quick) return quick end
stop("Switch weapons manually")
p.warden_swap=nil
step("MOVE_RIGHT")
enemy.x=7
gear.OFFHAND,gear.PSIONIC_FOCUS,p.psi_focus_combat=nil,bow,1
plan("hold")
stop("Long-press")
gear.PSIONIC_FOCUS=nil
gear.MAINHAND={{type="weapon",subtype="staff",combat={}}}
plan("hold")
stop("Long-press")
gear.MAINHAND=nil
plan("hold")
stop("Long-press")

local items, choose
function Dialog:listPopup(title, desc, rows, w, h, callback)
	items,choose=rows,callback
end
local function selectRow(key, text)
	for _,item in ipairs(items) do
		if (item.action or item.tid)==key then
			if text then assert(item.name:find(text,1,true),item.name) end
			return choose(item)
		end
	end
	error("Missing option "..key)
end
ui:openAutoFightPicker()
selectRow("approach","OFF")
assert(p.mobile_autofight_melee_approach==true)
plan("move")
step("MOVE_RIGHT")
ui:openAutoFightPicker()
selectRow("approach","ON")
stop("Long-press")
enemy.x=3
step("MOVE_RIGHT")
local rect={x=0,y=0,w=60,h=60}
ui:_registerAutoFightButton(game.mouse,rect)
local zone=assert(game.mouse:getZone("mobile_autofight"))
local m,n=#moves,#casts
local tm = require "engine.TouchManager"
ui._af_preview=plan("attack")
items=nil
tm:onTouch(game.mouse,1,10,10,0,0,1,false,false,1,100)
tm:onTouchMotion(game.mouse,1,90,10,80,0,1,1,130)
tm:update(1100)
tm:onTouch(game.mouse,1,90,10,0,0,1,true,false,1,1200)
assert(not items and #moves==m and #casts==n)
tm:onTouch(game.mouse,1,10,10,0,0,1,false,false,1,1300)
tm:update(2400)
tm:onTouch(game.mouse,1,10,10,0,0,1,true,false,1,2500)
assert(items and #moves==m and #casts==n)
items=nil
tm:onTouch(game.mouse,1,10,10,0,0,1,false,false,1,2600)
tm:onTouch(game.mouse,1,10,10,0,0,1,true,false,1,2650)
assert(#moves==m+1 and #casts==n)
m=#moves
zone.on_press(true)
gear.MAINHAND=bow
zone.on_long_press()
zone.on_press(false)
zone.fct("left",10,10,0,0,10,10,"button")
assert(not items and m==#moves and n==#casts, "a weapon swap cancels a held touch")
gear.MAINHAND=nil
zone.on_press(true)
zone.on_long_press()
zone.on_press(false)
zone.fct("left",10,10,0,0,10,10,"button")
assert(m==#moves and n==#casts)
selectRow("bind")
local hasAim
for _,item in ipairs(items) do
	if item.tid==lightning.id then hasAim=item.name:find("[Aim] Lightning",1,true) end
end
assert(hasAim)
selectRow(bolt.id,"[Direct] Manathrust")
assert(p.mobile_autofight_mode=="talent" and p.mobile_autofight_talent==bolt.id)
fire(bolt,enemy)

local badges, icons={},0
ui.hotkeys_display_icons={tiles={}}
bolt.display_entity={toScreen=function(_, tiles)
	assert(tiles==ui.hotkeys_display_icons.tiles)
	icons=icons+1
end}
function ui:_drawButton() end
function ui:_drawCenteredText(label, x,y,w,h,bold,r,g,b)
	badges[label]={r,g,b}
end
local function render()
	badges={}
	local action=plan("skill")
	ui:_drawAutoFightButton(rect,action,true,false)
	assert(badges["+"])
	return action
end
p.talents_cd[bolt.id]=4
assert(render().cooldown==4 and badges["4"] and icons==1)
stop("cooldown")
p.talents_cd[bolt.id]=nil
p.mana=0
assert(render().reason and badges["×"])
stop("resources")
p.mana=100
p.silence=1
stop("Silenced")
p.silence=nil
p.stunned=1
stop("Stunned")
p.stunned=nil
p.talents[bolt.id]=nil
stop("Binding unavailable")
p.talents[bolt.id]=1
Talents.talents_def[bolt.id]=nil
stop("Binding unavailable")
Talents.talents_def[bolt.id]=bolt
p.life=60
stop("Life <= 60%")
local draw=core.display.drawQuad
core.display.drawQuad=nil
ui:_drawSustainDroppedToast({},nil,false)
core.display.drawQuad=draw
config.settings.locale="zh_hans"
stop("生命值 ≤ 60%")
config.settings.locale="en_US"
p.life=100
p.running={}
stop()
assert(not p.running)
p.resting={}
stop()
assert(not p.resting)

game.level.entities={enemy,far}
game.turn=100
assert(ui:_autoFightPlan(p,true).target==enemy)
enemy.dead=true
assert(ui:_autoFightPlan(p,true).target==far)
enemy.dead=nil
now=now+200
assert(ui:_autoFightPlan(p,true).target==enemy)
game.turn=nil
p.encased=1
stop("Encased")
p.encased=nil
p.mobile_autofight_talent=lightning.id
config.settings.tome={immediate_melee_keys=true,immediate_melee_keys_auto=true}
lightning.range=1
stop("Auto-aim")
lightning.range=10
config.settings.tome=nil
p.mobile_autofight_talent=bolt.id
game.target={target={x=far.x,y=far.y,entity=far}}
enemy.x,enemy.y=2,3
ui:onTargetModeEnd("accept")
fire(bolt,far)

-- A single-grid hit can reach a confirmed target behind another visible enemy.
enemy.x,enemy.y=4,2
local hit = {id="T_TEST_HIT", name="Ranged hit", mode="activated", requires_target=true,
	tactical={ATTACK=1}, range=8, target={type="hit", range=8}}
Talents.talents_def[hit.id],p.talents[hit.id],p.mobile_autofight_talent=hit,1,hit.id
local backRow=render()
assert(backRow.target==far and not backRow.reason and backRow.aim and not badges["×"], backRow.reason)
fire(hit,nil,backRow)
hit.target.stop_block=true
stop("Path blocked")
Talents.talents_def[hit.id],p.talents[hit.id],p.mobile_autofight_talent=nil,nil,bolt.id
stop("Path blocked")
enemy.x,enemy.y=2,3
far.absent=true
fire(bolt,enemy)
far.absent=nil
far.hidden=true
fire(bolt,enemy)
far.hidden=nil
game.level={map=map,entities={enemy,far}}
fire(bolt,enemy)
game.level.entities={far,ally}
assert(p.talents[bolt.id]==1)
checkFriendlyPath(bolt,far)
local function aim(t)
	p.mobile_autofight_talent=t.id
	local amber=false
	core.display.drawQuad=function(x,y,w,h,r,g,b)
		if r==255 and g==181 and b==38 then amber=true end
	end
	assert(render().aim and badges["!"] and amber)
	fire(t,nil)
end
aim(bolt)
p.talents[bolt.id]=3
aim(bolt)
aim(lightning)
p.wide,ally.y=true,3
aim(lightning)
aim(ball)
game.player={x=2,y=2,life=100,max_life=100,canSee=p.canSee,reactionToward=p.reactionToward}
plan("hold")
assert(not game.player.mobile_autofight_talent)
game.player=p
assert(plan("skill").tid==ball.id)
local name=ball.name
ball.name=nil
ui:openAutoFightPicker()
assert(items[4].name=="Clear Binding")
ball.name=name
selectRow("clear")
assert(p.mobile_autofight_mode=="weapon" and not p.mobile_autofight_talent)
assert(p.auto_shoot_talent=="desktop")
print("PASS: Batch 115 mobile autofight")
