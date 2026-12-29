-- Exercise the shipping draw closures, mouse registry and preview code with
-- counting stand-ins only at the display, font and actor boundaries.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;"..package.path
local function noop() end
local function identity(v) return v end
local mobile, now = true, 0
_G.util = {isMobileUI=function() return mobile end, dp=identity,
	bound=function(n,a,b) return math.max(a, math.min(n,b)) end}
_G._t = identity
string.tformat = string.format
table.ts = identity
table.keys = function(t) local a = {} for k in pairs(t) do a[#a+1] = k end return a end
_G.config = {settings={mobile_ui=true}}
_G.core = {game={getTime=function() return now end}, display={drawQuad=noop},
	mouse={get=function() return 0,0,0 end, setTouchMouseEvents=noop}}
_G.colors = {WHITE={r=255,g=255,b=255}}
colors.ANTIQUE_WHITE = colors.WHITE
local class = require "engine.class"
local Mouse = require "engine.Mouse"
local Map = {ACTOR=2, TERRAIN=1}
package.loaded["engine.Map"] = Map
package.loaded["engine.Shader"] = {default={}}
package.loaded["engine.ui.Base"] = {drawFrame=noop}
package.loaded["engine.Tiles"] = {}
_G.__uids = {}
package.loaded["engine.Particles"] = {}
local Entity = require "engine.Entity"
package.loaded["engine.interface.ActorResource"] = {resources_def={{short_name="mana"}}}
local Hotkeys = require "engine.HotkeysIconsDisplay"
local Minimalist = {}
class.make(Minimalist)
package.loaded["mod.class.uiset.Minimalist"] = Minimalist
local file = assert(io.open("game/modules/tome/class/uiset/Minimalist.lua"))
local source = file:read("*a")
file:close()
local chunk = assert(source:match("(function _M:handleEffect%(.-)\nfunction _M:displayBuffs"))
local env = setmetatable({_M=Minimalist, Shader=package.loaded["engine.Shader"],
	UI=package.loaded["engine.ui.Base"], frames_colors={ok={1,1,1}}}, {__index=_G})
setfenv(assert(loadstring(chunk)), env)()
local builds, draws, icons = 0, 0, 0
local build = Minimalist.handleEffect
function Minimalist:handleEffect(...)
	builds = builds+1
	return build(self, ...)
end
local Mobile = require "class.uiset.Mobile"
local function font()
	return {size=function() return 10,12 end, setStyle=noop, draw=function()
		draws = draws+1
		return {{_tex={toScreenFull=noop}, w=10,h=12,_tex_w=16,_tex_h=16}}
	end}
end
local entity = {toScreen=function() icons = icons+1 end}
local effect = {desc="Shield", type="magic", subtype={}, status="beneficial", decrease=1,
	charges=function(_,p) return p.charges end, long_desc=function() return "Shield" end, display_entity=entity}
local sustain = {name="Focus",display_entity=entity,iconOverlay=function(_,_,act) return act.text end}
_G.game = {w=1280,h=720,turn=1,key={formatKeyString=function() return "A" end,findBoundKeys=noop}}
for _, sidebar in ipairs{true,false} do
	local p = {tmp={},tempeffect_def={},sustain_talents={},changed=true,getTalentFromId=function() return sustain end}
	game.mouse, game.player = Mouse.new(), p
	for i=1,10 do
		p.tmp[i], p.tempeffect_def[i], p.sustain_talents[i] = {dur=4,charges=7},effect,{text="5/5"}
	end
	local ui = setmetatable({layout={is_sidebar=sidebar, buffs_rect={x=0,y=0,w=400,h=80},
		map_effects_rect={x=0,y=90,w=1000,h=80,scale=1}}, now=0, locked=true,
		buff_font=font(),buff_font_small=font(),buff_font_smallmed=font(),hotkeys_display_icons={tiles={}}},
		{__index=Mobile})
	local function frame() ui:displayBuffs(1,0,0) end
	draws, builds, icons = 0,0,0
	frame()
	assert(draws==3 and builds==10 and icons==20)
	for x=1,10 do p.x=x frame() end
	assert(draws==3 and builds==10 and icons==220)
	for cycle=1,2 do
		for duration=4,1,-1 do
			for _,params in pairs(p.tmp) do params.dur=duration-1 end
			frame()
		end
		assert(draws==7)
	end
	p.tmp[1].charges, p.sustain_talents[1].text = 8,"4/5"
	frame()
	assert(draws==9)
	assert(game.mouse:getZone("tbuff1") and game.mouse:getZone("pbuff1"))
	local key = ui._floating_tbuff_keys[1]
	p.tmp[1],p.sustain_talents[1] = nil,nil
	frame()
	assert(not ui.tbuff[key] and not ui.pbuff[1] and not ui._floating_tbuff_keys[1])
	assert(not game.mouse:getZone("tbuff1") and not game.mouse:getZone("pbuff1"))
	config.settings.font_scale = (config.settings.font_scale or 1)+1
	frame()
	assert(draws==12)
	game.w=game.w+1
	frame()
	assert(draws==15)
	ui.buff_font_small=font()
	frame()
	assert(draws==18)
	for i=1,160 do p.tmp[2].dur=i frame() end
	assert(#ui._buff_labels.order==128)
end

local scans, los, rays, scroll = 0,0,0,0
local enemy = {uid=1,__is_actor=true,x=6,y=2}
local map = setmetatable({seens=function() return true end, _map={getScroll=function() return scroll,scroll end},
	getDisplayedTileToScreen=function(_,x,y) return 200+x-scroll,y+scroll end},
	{__call=function(_,x,y,layer) if layer==Map.ACTOR and x==enemy.x and y==enemy.y then return enemy end end})
local level = {map=map,entities={enemy}}
local bow, ammo = {archery_kind="bow",combat={range=10}}, {combat={shots_left=10}}
local p = {attr=Entity.attr,x=2,y=2,life=100,max_life=100,mana=90,tmp={},T_SHOOT="T_SHOOT",
	reactionToward=function() scans=scans+1 return -1 end,canSee=function() return true end,
	getInven=function(_,slot) return {slot=="MAINHAND" and bow or slot=="QUIVER" and ammo or nil} end,
	hasArcheryWeapon=function() return bow,ammo end,knowTalent=function() return true end,
	isTalentCoolingDown=function(self) return self.cd end,
	getTalentTarget=function() return {type="bolt",range=10} end,
	preUseTalent=function(self) return self.mana>0 end,
	hasLOS=function() los=los+1 return true end,
	canProject=function(_,probe,x,y) rays=rays+1 probe.block_path(probe,x,y) return true,nil,nil,x,y end}
local shoot = {id="T_SHOOT"}
local spell = {id="T_FLAME", tactical={attack=1}, requires_target=true}
function p:getTalentFromId(id) return id=="T_SHOOT" and shoot or spell end
local ui = setmetatable({}, {__index=Mobile})
game.player, game.level = p, level
local layout = {safe={x=0,y=0,w=100,h=100}}
local function indicators()
	local list = ui:_getOffscreenIndicators(p,level,map,layout,false,nil,now)
	assert(#list==1)
	return list[1].y
end
local originalPairs, iterations = pairs, 0
_G.pairs = function(t)
	if t == level.entities then iterations = iterations+1 end
	return originalPairs(t)
end
local y = indicators()
local last_y
for i=1,12 do scroll,now=i,i*16 last_y=indicators() end
assert(iterations==1 and scans==1 and last_y~=y)
game.turn=2 indicators()
p.x=3 indicators()
_G.pairs = originalPairs
assert(iterations==3 and scans==3)

local mouse, writes = Mouse.new(), 0
function mouse:updateZone(...)
	writes = writes+1
	return Mouse.updateZone(self, ...)
end
local badges = {{x=1,y=2,w=24,h=24,entity=enemy},{x=2,y=3,w=24,h=24}}
ui:_syncOffscreenIndicatorZones(mouse,badges)
ui:_syncOffscreenIndicatorZones(mouse,badges)
assert(writes==2)
badges[2].x=3
ui:_syncOffscreenIndicatorZones(mouse,badges)
assert(writes==3)

local function preview()
	local a=ui:_autoFightPlan(p,true)
	assert(a.target==enemy and not a.reason, a.reason)
	return a
end
local first=preview()
for i=1,12 do scroll,now=i,now+16 assert(first==preview()) end
assert(los==1 and rays==1)
local function invalidated()
	local before=rays
	preview()
	assert(rays==before+1 and los==rays)
end
bow={archery_kind="bow",combat={range=10}} invalidated()
ammo.combat.shots_left=9 invalidated()
p.mobile_autofight_mode,p.mobile_autofight_talent="talent","T_FLAME" invalidated()
p.cd=2 assert(ui:_autoFightPlan(p,true).cooldown==2)
p.cd=nil invalidated()
p.mana=80 invalidated()
p.mana=0 assert(ui:_autoFightPlan(p,true).reason)
p.mana=80 invalidated()
p.tmp.sight={dur=2} invalidated()
p.tmp.sight.dur=1 invalidated()
p.stealth=1 invalidated()
p.confused=1 assert(ui:_autoFightPlan(p,true).reason)
p.confused=nil invalidated()
p.mobile_autofight_mode,p.mobile_autofight_talent=nil,nil invalidated()
ammo.combat.shots_left=0 assert(ui:_autoFightPlan(p,true).reason)
ammo.combat.shots_left=3 invalidated()
p.changed=true invalidated()
p.life=75 invalidated()
config.settings.mobile_autofight_hp=40 invalidated()
enemy.x=8 invalidated()
enemy={uid=2,__is_actor=true,x=8,y=2}
level.entities={enemy} invalidated()
game.turn=3 invalidated()
p.x=4 invalidated()
local erases=0
local hd=setmetatable({actor={changed=true,hotkey={},hotkey_page=1},frames={w=32,h=32},max_cols=1,max_rows=1,
	font=font(),surface={erase=function() erases=erases+1 end},bgcolor={0,0,0}}, {__index=Hotkeys})
hd:display()
assert(erases==0)
mobile=false
hd:display()
assert(erases==1)
print("Batch 123A passed: both layouts, movement, scroll, preview invalidation and hotkey surfaces")
