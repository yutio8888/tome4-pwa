-- Production log, Mobile/Minimalist, Mouse and TouchManager with native endpoints stubbed.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;"..package.path
local function noop() end
local function identity(x) return x end
local now, mobile, draws = 1000, true, 0
local pins = {}
local function font()
	return {lineSkip=function() return 16 end, getStyle=noop, setStyle=noop, draw=function(_, text)
		draws = draws + 1
		local rows = {{text=text, _dduids={}, _tex={toScreenFull=noop}}}
		pins[#pins+1] = rows
		return rows
	end}
end
core = {game={getTime=function() return now end}, display={newFont=font, drawQuad=noop, glScissor=noop,
	loadImage=function() return {glTexture=function() return {toScreenFull=noop},40,40,nil,nil,40,40 end} end},
	mouse={get=function() return 0,0,0 end, set_current_handler=noop, setTouchMouseEvents=function() return true end}}
config = {settings={tome={}}}
fs = {exists=function() return true end}
util = {isMobileUI=function() return mobile end, dp=identity}
_t = identity
string.tformat, string.toString = string.format, identity
table.ts, table.keys = identity, function() return {} end
local pattern = {}
local function patt() return setmetatable({},pattern) end
pattern.__mul, pattern.__add, pattern.__pow, pattern.__sub = patt,patt,patt,patt
lpeg = {P=patt, C=patt, anywhere=patt}
local class = require "engine.class"
local Mouse = require "engine.Mouse"
local function stub(name, t)
	t = t or {}
	class.make(t)
	package.loaded[name] = t
	return t
end
engine.ui = {Base=stub("engine.ui.Base",{ui="fixture",drawFrame=noop})}
package.loaded["engine.ui.Slider"] = {new=function() return {w=8,display=noop} end}
package.loaded["engine.Shader"] = {default={},new=function() return {} end}
local Log = require "engine.LogDisplay"
game = {_tick_time_sliced=true, level={}, mouse=Mouse.new()}
local log = Log.new(0,0,300,80,100)
local hit, builds = nil, 0
log:onMouse(function(item) hit=item end)
for i=1,32 do
	now = 1000+16*(i-1)
	local old = log.dlist
	log("line "..i)
	log:toScreen()
	if old ~= log.dlist then builds=builds+1 end
	log:mouseEvent("none",10,70,1,0,10,70,"motion")
	assert(hit == log.dlist[1] and hit.dh == 64 and log:getNewestLine()=="line "..i)
	assert(hit.item.text=="line "..(1+13*math.floor((i-1)/13)))
end
assert(builds==3 and #log:getLog()==32)
game._tick_time_sliced=false
log:toScreen()
assert(hit.item.text=="line 27" and log.dlist[1].item.text=="line 32" and draws==16)
game._tick_time_sliced=true
local function append(text)
	log(text)
	log:toScreen()
end
append("a")
now=now+199
append("b")
assert(log.changed and log.dlist[1].item.text=="a")
now=now+1
log:toScreen()
assert(not log.changed and log.dlist[1].item.text=="b")
append("c")
log:scrollUp(1)
log:toScreen()
assert(not log.changed and log.dlist[1].item.text=="b")
append("d")
log:resize(0,0,200,32)
log:toScreen()
assert(#log.dlist==2 and log.dlist[1].item.text=="c")
log:rollback(2)
log:toScreen()
assert(log.dlist[1].item.text=="a")
log:empty()
log:toScreen()
assert(#log.dlist==0 and log.scroll==0)
append("first")
assert(log.dlist[1].item.text=="first")
log:enableFading(1)
for _,t in ipairs{1,0/0,math.huge,false} do
	now=t
	append("clock")
	assert(not log.changed)
end
now=3000
append("mobile")
append("desktop")
mobile=false
log:toScreen()
assert(log.dlist[1].item.text=="desktop")
mobile=true
game._tick_time_sliced=false
print("32 log writes, 3 sliced builds, 16 font calls including flush")

for _,name in ipairs{"mod.class.uiset.UISet","mod.class.interface.TooltipsData","mod.class.Tooltip",
	"engine.DebugConsole","engine.HotkeysDisplay","engine.HotkeysIconsDisplay","engine.ActorsSeenDisplay",
	"engine.LogFlasher","engine.FlyingText","engine.interface.ActorResource","engine.Map"} do stub(name) end
package.loaded["engine.FontPackage"]={get=noop}
local detail, confirm, released
local Dialog = {listPopup=noop, yesnoLongPopup=function(_,_,_,_,fn) detail=fn end,
	yesnoPopup=function(_,_,_,fn) assert(released); confirm=fn end}
package.loaded["engine.ui.Dialog"]=Dialog
colors=setmetatable({}, {__index=function() return {r=255,g=255,b=255} end})
package.loaded["mod.class.uiset.Minimalist"]=require "class.uiset.Minimalist"
local Mobile = require "class.uiset.Mobile"
local ui=setmetatable({locked=true, party={}, sizes={}, places={party={scale=1,x=0,y=0}},
	layout={},computePadding=noop,partyOrientStep=function(_,_,_,_,_,x,y) return x+43,y end,
	buff_font_small=font(),hotkeys_display_icons={},mhandle={}}, {__index=Mobile})
local party={members={},m_list={},hasMember=function(t,a) return t.members[a] end}
local names, handlers, tip=0,{},nil
game.party=party
game.tooltipDisplayAtMap=function(_,_,_,text) tip=text end
for i=1,20 do
	local a={uid=i,life=10,max_life=10,level=1,changed=true,unused_stats=0,unused_talents=0,
		unused_generics=0,unused_talents_types=0,toScreen=noop,getName=function() names=names+1 return "Ally" end}
	party.m_list[i],party.members[a]=a,{title="member"}
end
game.player=party.m_list[1]
for i=1,5 do
	ui:displayParty(1,0,0)
	for j=1,20 do handlers[game.mouse:getZone("party"..j).on_long_press]=true end
end
local n=0
for _ in pairs(handlers) do n=n+1 end
assert(n==20 and names==0)
local ally=party.m_list[2]
ally.life=4
party.members[ally]={title="new"}
game.mouse:receiveMouseMotion("none",45,5,0,0)
assert(tip:find("40%%") and tip:find("new"))
local custom=0
ui.party[ally][3]=function() custom=custom+1 end
ui:displayParty(1,0,0)
assert(custom==1)
ally.dead=true
ui:displayParty(1,0,0)
assert(not game.mouse:getZone("party2"))
print("20 party hold callbacks over 5 frames, no eager names")

game.mouse=Mouse.new()
local tm=require "engine.TouchManager"
game.mouse:setCurrent()
local p=game.player
local descriptions=0
local e={desc="Test",subtype={},type="magic",status="beneficial",decrease=0,display_entity={toScreen=noop},
	long_desc=function(_,params) descriptions=descriptions+1 return tostring(params.value) end}
p.tmp,p.tempeffect_def,p.sustain_talents={[1]={dur=3,value=1}},{e},{}
function p:hasEffect(id) return self.tmp[id] end
function p:removeEffect(id) self.tmp[id]=nil end
local function frame(x)
	ui:_prepareBuffCache(p,1)
	local ent={id=1,p=p.tmp[1],e=e}
	ui:_drawCachedEffect(p,ent,x or 0,0,40,0,0,1,true)
	ui:_attachMobileTempEffectZone(p,1,e,ent.p,true)
	return game.mouse:getZone("tbuff1")
end
local z=frame()
local cb=z.fct
assert(frame().fct==cb and descriptions==0)
z.on_press=function(pressed) released=not pressed end
local function finger(up,t) tm:onTouch(game.mouse,1,10,10,0,0,1,up,false,1,t) end
finger(false,1000)
frame()
finger(true,1040)
assert(detail and descriptions==1)
p.tmp[1]={dur=3,value=2}
detail(true)
assert(not confirm)
frame()
finger(false,2000)
p.tmp[1]={dur=3,value=3}
frame()
finger(true,2600)
assert(not confirm)
finger(false,3000)
frame()
finger(true,3600)
assert(confirm and released)
p.tmp[1]={dur=3,value=4}
confirm(true)
assert(p.tmp[1].value==4)
frame()
game.mouse:receiveMouseMotion("none",10,10,0,0)
assert(tip:find("4"))
print("Effect tap, release before hold, reapplication and delayed confirmation passed")
-- A changed draw closure must not cancel a hold on the same application.
confirm=nil
local key, base=z.capture_key,z._mobile_effect.base
finger(false,4000)
p.tmp[1].dur=2
p.tmp[1].value=45
frame()
assert(base~=z._mobile_effect.base)
tm:update(4500)
local held=confirm~=nil and released and z.capture_key==key
local delivered=confirm
finger(true,4600)
assert(confirm==delivered)
game.mouse:receiveMouseMotion("none",10,10,0,0)
assert(tip:find("45"))

local choose, row
function Dialog:listPopup(_,_,items,_,_,fn)
	choose,row=fn,items[2]
end
local function overview()
	confirm,detail=nil,nil
	ui:openAllStatusOverviewDialog()
	assert(row.kind=="effect")
end
overview()
choose(row)
p.tmp[1]={dur=2,value=46}
detail(true)
local rejected=confirm==nil
assert(held and rejected, ("duration hold=%s, stale overview rejected=%s"):format(tostring(held),tostring(rejected)))
overview()
p.tmp[1]={dur=2,value=47}
choose(row)
assert(not detail)
overview()
choose(row)
detail(true)
assert(confirm)
p.tmp[1]={dur=2,value=48}
confirm(true)
assert(p.tmp[1].value==48)
overview()
choose(row)
detail(true)
confirm(true)
assert(not p.tmp[1])
p.tmp[1]={dur=2,value=48}

-- Exercise the UP-only long press path with a charge refresh.
ui.buff_font=font()
ui.buff_font.size=function() return 8,12 end
e.charges=function(_,params) return params.value end
z=frame()
z.on_press=function(pressed) released=not pressed end
key,base=z.capture_key,z._mobile_effect.base
confirm=nil
finger(false,5000)
p.tmp[1].value=49
frame()
assert(base~=z._mobile_effect.base and key==z.capture_key)
finger(true,5600)
assert(confirm and released)
confirm=nil
finger(false,6000)
frame(50)
finger(true,6600)
assert(not confirm)
frame()
finger(false,7000)
game.player={}
finger(true,7600)
assert(not confirm)
game.player=p
print("Duration and charge holds, moved cells, player switch and stale overview passed")

-- A delegated addon callback must not recurse into a mutable base pointer.
local prior, forwarded = z.fct, 0
z.fct=function(...) forwarded=forwarded+1 return prior(...) end
local hold=function() end
z.on_long_press=hold
ui:_attachMobileTempEffectZone(p,1,e,p.tmp[1],true)
game.mouse:receiveMouseMotion("none",10,10,0,0)
assert(forwarded==1 and z.on_long_press==hold)
local stale=z.fct
game.player={}
detail=nil
stale("left",10,10,nil,nil,10,10,"button")
assert(not detail)
