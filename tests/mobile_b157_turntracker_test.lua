-- Exercise the real Mobile display chain with an independent desktop contract fixture.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
local class = require "engine.class"
local Mouse = require "engine.Mouse"
local base, UI = {}, {font_bold=true}
class.make(base)
package.loaded["mod.class.uiset.Minimalist"] = base
package.loaded["engine.ui.Base"] = UI
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.Map"] = {ACTOR=2}
_t = function(s) return s end
local width, height, density = 1280, 720, 1
core = {display={size=function() return width, height end}}
config = {settings={mobile_map_tap_mode_migrated_v2=true, tome={}}}
util = {dp=function(v) return math.floor(v*density+.5) end,
	bound=function(v,l,h) return math.min(h,math.max(l,v)) end}
local clock, clockDraw
local installed, frames, drawn = true, 0
function UI:drawFontLine(font, text)
	return {w=#text*7,h=14,tw=128,th=16,t={toScreenFull=function(_,x,y,w,h)
		if text:match("^%d%d:%d%d") then
			assert(font)
			clockDraw={text,x,y,w,h}
		end
		if text:find(" > ",1,true) then drawn={text,x,y,w,h} end
	end}}
end
function base:init()
	self:resetPlaces()
	if installed then
		self.turntracker = {}
		self.mhandle_pos = {turntracker={}}
	end
	if clock then
		self.mhandle_pos = self.mhandle_pos or {}
		self.mhandle_pos.wall_clock = {}
	end
end
function base:displayWallClock() error("desktop clock zone") end
function base:displayTurntracker() error("unsafe desktop draw") end
function base:display()
	frames = frames + 1
	if clock and not game.creating_player and not self.no_ui then
		local slot = self.places.wall_clock
		self:displayWallClock(slot.scale,slot.x,slot.y)
	end
	if installed and not game.creating_player and not self.no_ui then
		local slot = self.places.turntracker
		assert(slot.x == 0 and slot.y == 0 and slot.scale == 1)
		self:displayTurntracker(slot.scale, slot.x, slot.y)
		assert(not self.turntracker_highlight)
	end
end
local Mobile = require "class.uiset.Mobile"
local function actor(x, name, energy)
	return {x=x,y=2,uid=x,name=name,global_speed=1,energy={value=energy},life=10,max_life=10,
		__is_actor=true,getName=function(a) return a.name end}
end
local p, wolf, bat, hidden = actor(1,"Hero",1000),actor(2,"Wolf",400),actor(3,"Bat",800),actor(4,"Spy",999)
p.can_see_cache = {}
p.canSee = function() error("visibility must not roll RNG") end
hidden.stealth = 10
p.fov = {actors_dist={wolf,hidden,bat},actors={[wolf]={},[hidden]={},[bat]={}}}
local tiles = {p,wolf,bat,hidden}
local map = setmetatable({w=10,h=10,seens=function(x) return x ~= 5 end},
	{__call=function(_,x,y,l) assert(l==2) return tiles[x] end})
game = {zone={},level={map=map,entities=tiles},mouse=Mouse.new(),energy_to_act=1000,energy_per_tick=100,
	__mod_info={addons={turntracker={addon_version={1,1,0}}}}}
local function create()
	local ui = Mobile.new()
	for _, k in ipairs{"_drawSidebarBackdrop","_precomputeTargetingInfo","updateSustainWatch","updateLowHpGuard","_updateJoystickRepeat"} do
		ui[k] = function() end
	end
	function ui:drawMobileOverlay() self:_drawPlayerCard(self.layout, game.player) end
	return ui
end
local pending = game
package.loaded["mod.class.Game"] = {__mod_info=game.__mod_info}
game = nil
local ui = create()
game = pending
package.loaded["mod.class.Game"] = nil
game.creating_player=true
ui:display(1)
game.creating_player=nil
game.player=p
local function frame()
	drawn=nil
	local before=frames
	ui:display(1)
	assert(frames==before+1 and not game.mouse:getZone("turntracker1"))
	if drawn then
		local card=ui.layout.portrait
		assert(drawn[2]>=card.x and drawn[2]+drawn[4]<=card.x+card.w)
		assert(drawn[3]>=card.y and drawn[3]+drawn[5]<=card.y+card.h)
		assert(game.mouse:getZone("mobile_portrait"))
		return drawn[1]
	end
end
assert(frame()=="You > Bat > Wolf")
-- Two actors compete for the last slot, including insertion before a
-- previously tied pair. An earlier arrival must clear the old cutoff.
do
	local rat, bee = actor(6,"Rat",400), actor(7,"Bee",600)
	tiles[6], tiles[7] = rat, bee
	local old = p.fov.actors_dist
	p.fov.actors[rat], p.fov.actors[bee] = {}, {}
	p.fov.actors_dist = {bat,wolf,rat}
	assert(frame()=="~You > Bat > Wolf")
	width,height,density=800,480,2
	ui:resetPlaces()
	assert(frame()=="~You > Bat")
	width,height,density=1280,720,1
	ui:resetPlaces()
	p.fov.actors_dist = {rat,wolf,bat}
	assert(frame()=="~You > Bat > Rat")
	p.fov.actors_dist = {bat,wolf,rat,bee}
	assert(frame()=="You > Bat > Bee")
	p.can_see_cache[rat]={["nil/nil"]={false}}
	p.fov.actors_dist = {bat,wolf,rat}
	assert(frame()=="You > Bat > Wolf")
	p.can_see_cache[rat]=nil
	p.fov.actors_dist = old
	p.fov.actors[rat], p.fov.actors[bee] = nil,nil
	tiles[6], tiles[7] = nil,nil
end
local action
game.key={triggerVirtual=function(_,k) action=k end}
game.mouse:receiveMouse("left",drawn[2]+1,drawn[3]+1,true)
assert(action=="SHOW_CHARACTER_SHEET")
local original_count=#game.mouse.areas
for i=1,10 do assert(frame()=="You > Bat > Wolf") end
assert(#game.mouse.areas==original_count)
assert(not p.turn_tracker_entities and not wolf.turntracker_marker)
p.can_see_cache[bat]={["nil/nil"]={false}}
assert(frame()=="You > Wolf > You")
local expanded = game.mouse:getZone("mobile_portrait").y2
-- Equal gain after the player spends the current action. No e_array scan.
local saved_version=game.__mod_info.addons.turntracker.addon_version
game.__mod_info.addons.turntracker.addon_version=1
local unknown_version=create()
game.__mod_info.addons.turntracker.addon_version=saved_version
assert(unknown_version.displayTurntracker==base.displayTurntracker and not unknown_version.places.turntracker)
wolf.energy.value=0
for _,dims in ipairs{{1280,720,1,"~You > Wolf > You","You > You > You"},{800,480,2,"~You > Wolf","You > You"}} do
	width,height,density=dims[1],dims[2],dims[3]
	ui:resetPlaces()
	local order=frame()
	assert(order==dims[4], "tied turn: "..tostring(order))
	-- Slightly unequal ratios still reach the threshold on the same tick.
	p.global_speed=1.02
	assert(frame()==dims[4])
	p.global_speed=3
	assert(frame()==dims[5])
	p.global_speed=1
	wolf.energy.mod=0.25
	assert(frame()==dims[5])
	wolf.energy.mod=nil
	wolf.energy.value=1000
	assert(frame():find("You > Wolf",1,true))
	-- A future tie between two first actions can straddle the narrow cutoff.
	wolf.energy.value=bat.energy.value
	p.can_see_cache[bat]=nil
	local narrow=width==800
	assert(frame()==(narrow and "~You > Wolf" or "~You > Wolf > Bat"))
	p.fov.actors_dist={bat,hidden,wolf}
	assert(frame()==(narrow and "~You > Bat" or "~You > Bat > Wolf"))
	p.energy.value=0
	assert(frame()==(narrow and "~Bat > Wolf" or "~Bat > Wolf > You"))
	p.energy.value=1000
	p.fov.actors_dist={wolf,hidden,bat}
	p.can_see_cache[bat]={["nil/nil"]={false}}
	assert(frame()==(narrow and "You > Wolf" or "You > Wolf > You"))
	wolf.energy.value=0
end
width,height,density=1280,720,1
wolf.energy.value=400
ui:resetPlaces()
wolf.x=5
tiles[5]=wolf
assert(not frame())
assert(game.mouse:getZone("mobile_portrait").y2 < expanded)
wolf.x=2
tiles[5]=nil
wolf.global_speed=1e30
assert(frame()=="You > Wolf > Wolf")
for _,v in ipairs({0,-1,math.huge,0/0}) do
	wolf.global_speed=v
	assert(not frame())
end
wolf.global_speed=1
wolf.energy.mod=4
p.can_see_cache={}
assert(frame()=="~You > Wolf > Bat")
wolf.energy.mod=6
assert(frame()=="You > Wolf > Bat")
wolf.energy.mod=nil
local normal=game.level
game.level={map=setmetatable({seens=map.seens},{__call=function(_,x) if x==1 then return p end end})}
assert(not frame())
game.level=normal
game.dialogs={{}}
assert(not frame())
game.dialogs=nil
game.target={active=true}
assert(not frame())
game.target.active=false
game.targetmode_key=game.key
assert(not frame())
game.target=nil
game.zone.wilderness=true
assert(not frame())
game.zone.wilderness=nil
ui.no_ui=true
assert(not frame())
ui.no_ui=nil
ui.turntracker_highlight={hidden}
ui:resetPlaces()
assert(frame()=="You > Bat > Wolf")
assert(#game.mouse.areas==original_count)
for _,case in ipairs{{720,400,1},{1920,1080,2},{320,240,1},{180,120,2}} do
	width,height,density=unpack(case)
	ui:_resetMobilePlaces(true)
	local text=frame()
	if width>=720 then assert(text and text:find("Bat")) end
end
width,height,density=1280,720,1
game.mouse=Mouse.new()
p.changed=false
p.turn_tracker_entities={{a=hidden}}
ui=create()
assert(frame()=="You > Bat > Wolf" and p.turn_tracker_entities[1].a==hidden)
game.__mod_info.addons.turntracker.addon_version={2,0,0}
local unknown=create()
assert(unknown.displayTurntracker==base.displayTurntracker and not unknown.places.turntracker)
installed=false
game.__mod_info.addons={}
game.mouse=Mouse.new()
ui=create()
assert(not frame() and not ui.places.turntracker and ui.displayTurntracker==base.displayTurntracker)
for _, id in ipairs{"zomnibus", "zomnibus_lite"} do
	clock, installed = true, id == "zomnibus"
	game.__mod_info.addons = {[id]={short_name=id, superload=true, addon_version={17,9,7}}, turntracker={addon_version={1,1,0}}}
	game.mouse = Mouse.new()
	game.mouse:registerZone(0,0,120,20,function() end,nil,"wall_clock")
	config.settings.tome.wall_clock_format = ""
	local loaded = game
	package.loaded["mod.class.Game"], game = {__mod_info=game.__mod_info}, nil
	ui=create()
	game, package.loaded["mod.class.Game"] = loaded, nil
	frame()
	assert(not clockDraw and not game.mouse:getZone("wall_clock"))
	config.settings.tome.wall_clock_format = "%H:%M:%S"
	for _, dims in ipairs{{1280,720,1},{720,400,1},{1920,1080,2}} do
		width,height,density=unpack(dims)
		ui:resetPlaces()
		clockDraw=nil
		local turns=frame()
		local r=ui.layout.portrait
		assert(clockDraw and clockDraw[2]>=r.x and clockDraw[3]>=r.y and clockDraw[2]+clockDraw[4]<=r.x+r.w and clockDraw[3]+clockDraw[5]<=r.y+r.h)
		assert(not game.mouse:getZone("wall_clock") and (not installed or turns))
		if turns then assert(drawn[3]+drawn[5] <= clockDraw[3]) end
		action=nil
		game.mouse:receiveMouse("left",clockDraw[2]+1,clockDraw[3]+1,true)
		assert(action == "SHOW_CHARACTER_SHEET")
	end
	config.settings.tome.wall_clock_format = ""
	clockDraw=nil
	frame()
	assert(not clockDraw)
	game.__mod_info.addons[id].addon_version[3]=8
	assert(create().displayWallClock == base.displayWallClock)
end
print("B157b mobile turn order passed")
