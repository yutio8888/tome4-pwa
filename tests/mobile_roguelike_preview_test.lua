-- Real Mouse, TouchManager, Mobile overlay and read-only card.
local Mobile, host = assert(loadfile("tests/mobile_ui_29b_test.lua"))("production_target")
local tm = require "engine.TouchManager"
local ui = Mobile.new()
local dialogs = game
local g = host(true, ui)
local p, map = g.player, g.level.map
g.registerDialog,g.unregisterDialog = dialogs.registerDialog,dialogs.unregisterDialog
g.w,g.h,g.mouse,g.dialogs,g.turn = 1600,720,dialogs.mouse,{},40
local mouse = g.mouse
mouse:setCurrent()
p.x,p.y,p.life,p.max_life = 27,33,100,100
map.mx,map.my,map.display_x,map.display_y = 15,28,-15,8
map.viewport.width,map.viewport.height = 1600,720
map.remembers_fn = function() return false end
config.settings.locale,config.settings.mobile_map_tap_mode = "en_US","confirm"
util.dp = function(v) return v*2 end
ui.layout = Mobile.computeLayout({x=0,y=0,w=g.w,h=g.h},{hud_layout="sidebar",dpad_visible=true})
local actions=0
mouse:registerZone(0,0,g.w,g.h,function(button,x,y,_,_,_,_,event)
	if button=="left" and event=="button" and not ui:handleMobileMapTap(x,y) then actions=actions+1 end
end,nil,"playmap",true)
local time=1000
local function touch(x,y,up,dt,cancel,id)
	time=time+(dt or 42)
	tm:onTouch(mouse,id or 1,x,y,0,0,1,up,cancel or false,1,time)
end
local function tap(x,y,dt)
	touch(x,y,false)
	touch(x,y,true,dt)
end
local quads, labels
local text=ui._drawCenteredText
function ui:_drawCenteredText(s,...)
	labels[s]=true
	return text(self,s,...)
end
core.display.drawQuad=function(...) quads[#quads+1]={...} end
local function frame()
	quads,labels={},{}
	ui:drawMobileOverlay()
	ui:syncMobileZones(mouse)
	return mouse:getZone("mobile_preview_inspect")
end
local function overlaps(a,b)
	return a and b and a.x<b.x+b.w and b.x<a.x+a.w and a.y<b.y+b.h and b.y<a.y+a.h
end
frame()
tap(913,680)
local z=frame()
local hint=assert(ui._map_hint_rect)
local tile={x=881,y=648,w=64,h=64}
assert(not overlaps(hint,tile),("covered tile at 913,680 with %d,%d %dx%d"):format(hint.x,hint.y,hint.w,hint.h))
local function center(zone)
	return (zone.x1+zone.x2)/2,(zone.y1+zone.y2)/2
end
local function checkButton(zone)
	local L=ui.layout
	local b=assert(ui._preview_inspect)
	assert(zone and zone.x1==b.x and zone.y1==b.y and zone.x2==b.x+b.w and zone.y2==b.y+b.h)
	assert(b.w>=util.dp(44) and b.h>=util.dp(44) and labels.Inspect)
	local hint=ui._map_hint_rect
	local bg,btn=false,false
	for _,q in ipairs(quads) do
		if q[1]==hint.x and q[2]==hint.y and q[3]==hint.w and q[4]==hint.h then bg=true end
		if q[1]==b.x+1 and q[2]==b.y and q[3]==b.w-2 and q[4]==b.h then btn=true end
	end
	assert(bg and btn and not overlaps(hint,b))
	for _,box in ipairs{hint,b} do
		local area=L.map_rect or L.safe
		assert(box.x>=area.x and box.y>=area.y and box.x+box.w<=area.x+area.w and box.y+box.h<=area.y+area.h)
		for _,k in ipairs{"tl_rect","tr_rect","bl_rect","br_rect","map_effects_rect","zra_rect","log_rect"} do
			assert(not overlaps(box,L[k]),k)
		end
		for _,r in ipairs(ui._active_pills) do assert(not overlaps(box,r)) end
		for _,r in ipairs(ui._offscreen_indicators) do assert(not overlaps(box,r)) end
		for _,entity in ipairs{p,ui._map_tap_preview} do
			local tx,ty=map:getTileToScreen(entity.x,entity.y,false)
			assert(not overlaps(box,{x=tx,y=ty,w=64,h=64}))
		end
	end
	return center(zone)
end
local x,y=checkButton(z)
print(("Bottom tile preview: hint %d,%d %dx%d, Inspect %d,%d %dx%d"):format(
	hint.x,hint.y,hint.w,hint.h,z.x1,z.y1,z.x2-z.x1,z.y2-z.y1))
assert(labels["Tap same tile to move"])
assert(frame()==z)
touch(x,y,false)
assert(frame()==z)
touch(x,y,true)
local function checkCard(tx,ty)
	local card=assert(g.dialogs[1])
	assert(card.read_only and #card.actions==0 and card.tmx==tx and card.tmy==ty)
	local px,py=map:getTileToScreen(tx,ty,true)
	assert(card.tap_x==px and card.tap_y==py)
	assert(not ui._map_tap_preview and not mouse:getZone("mobile_preview_inspect"))
	card:close()
	assert(not g.dialogs[1] and actions==0 and g.turn==40)
	return card
end
checkCard(29,38)
tap(913,680)
assert(actions==0 and ui._map_tap_preview)
z=frame()
tap(913,680)
assert(actions==1 and not ui._map_tap_preview and not mouse:getZone("mobile_preview_inspect"))
actions=0
local hold=tm:getLongPressMs()+50
tap(913,680,hold)
assert(g.dialogs[1] and not g.dialogs[1].read_only)
g.dialogs[1]:close()
assert(not ui._map_tap_preview)
local function preview()
	ui:clearMapTapPreview()
	tap(913,680)
	local z=assert(frame())
	return checkButton(z)
end
for _,pair in ipairs{{g,"turn"},{g,"player"},{p,"x"},{p,"dead"},{p,"running"},{p,"resting"},{g.target,"active"},{g,"level"},{g.level,"map"},
	{g,"zone"},{g,"key"},{g,"_target_session_id"},{g,"_tick_time_sliced"},{g.dialogs,1},
	{config.settings,"mobile_map_tap_mode","disabled"},{map,"seens_fn",function() return false end}} do
	local x,y=preview()
	local obj,key,value=unpack(pair)
	local old=obj[key]
	touch(x,y,false)
	obj[key]=value or {}
	touch(x,y,true)
	obj[key]=old
	assert(not ui._inspect_card and not g.dialogs[1] and actions==0,key)
end
for _,mode in ipairs{"drag","cancel","long","pinch","switch","target","rebuild","dialog"} do
	local x,y=preview()
	touch(x,y,false)
	if mode=="drag" then tm:onTouchMotion(mouse,1,x+180,y,180,0,1,1,time+10)
	elseif mode=="pinch" then ui:onPlaymapPinch(2,800,360,0,0)
	elseif mode=="switch" then
		touch(977,360,false,42,false,2)
		touch(977,360,true,42,false,2)
		assert(ui._map_tap_preview.x==30 and not mouse:getZone("mobile_preview_inspect"))
		frame()
	elseif mode=="target" then g.key=g.targetmode_key
	elseif mode=="rebuild" then ui:syncMobileZones(mouse,true)
	elseif mode=="dialog" then local d={} g:registerDialog(d) g:unregisterDialog(d) end
	touch(x,y,true,mode=="long" and hold or 42,mode=="cancel")
	g.key=g.normal_key
	assert(not g.dialogs[1] and actions==0,mode)
end
-- Scroll offsets can change between draw and release.
x,y=preview()
touch(x,y,false)
function map:getDisplayedTileToScreen(tx,ty,center)
	local sx,sy=self:getTileToScreen(tx,ty,center)
	return sx+6,sy-5
end
touch(x,y,true)
assert(g.dialogs[1].tap_x==919 and g.dialogs[1].tap_y==675)
g.dialogs[1]:close()
map.getDisplayedTileToScreen=nil
-- Two map fingers can start a pinch while a preview is visible.
preview()
touch(812,356,false)
touch(980,356,false,42,false,2)
assert(tm.pinch)
tm:onTouchMotion(mouse,2,982,356,2,0,1,1,time+10)
tm:onTouchGesture(mouse,2,897,356,0,0.001)
touch(982,356,true,42,false,2)
touch(812,356,true)
assert(not ui._map_tap_preview and not mouse:getZone("mobile_preview_inspect") and actions==0)
-- A known tile with a hostile uses the same read-only path. A remembered
-- tile permits inspection of the ground without disclosing a live actor.
local foe={x=30,y=33,name="Sentry",life=20,max_life=20,uid=7,__is_actor=true}
map.grid[30]={[33]={[engine.Map.ACTOR]=foe}}
ui:clearMapTapPreview()
tap(977,360)
z=frame()
assert(ui._map_tap_preview.kind=="hostile" and labels["Tap same tile to attack"])
tap(checkButton(z))
checkCard(30,33)
map.seens_fn=function() return false end
map.remembers_fn=function() return true end
tap(977,360)
z=frame()
assert(ui._map_tap_preview.kind=="walk")
tap(checkButton(z))
local card=checkCard(30,33)
assert(not card.textzone.text:find("Sentry",1,true))
map.remembers_fn=function() return false end
tap(977,360)
assert(not frame() and not labels.Inspect and ui._map_tap_preview.kind=="unknown")
map.seens_fn=function() return true end
map.grid[30]=nil
local cell={}
map.grid[29]={[38]=cell}
for _,mode in ipairs{"direct","smart","disabled","confirm"} do
	ui:clearMapTapPreview()
	config.settings.mobile_map_tap_mode=mode
	assert(ui:handleMobileMapTap(913,680)==(mode=="confirm" or mode=="disabled"))
	assert((ui._map_tap_preview~=nil)==(mode=="confirm"))
	ui:clearMapTapPreview()
	cell[engine.Map.TRAP]={knownBy=function() return true end}
	for i=1,2 do
		assert(ui:handleMobileMapTap(913,680))
		if mode~="disabled" then
			checkButton(frame())
			assert(labels["Known trap (use D-pad)"])
		else assert(not frame()) end
	end
	cell[engine.Map.TRAP]=nil
	cell[engine.Map.TERRAIN]={is_hazard=true}
	assert(ui:handleMobileMapTap(913,680))
	if mode~="disabled" then
		checkButton(frame())
		assert(labels["Hazard! Tap same tile to move"])
		assert(not ui:handleMobileMapTap(913,680))
	end
	cell[engine.Map.TERRAIN]=nil
end
-- Real context controls and map insets take precedence over the shortcut.
map.grid[27]={[33]={[engine.Map.OBJECT]={name="Potion"},[engine.Map.TERRAIN]={change_level=1}}}
for _,style in ipairs{"sidebar","floating"} do
	ui.layout=Mobile.computeLayout({x=36,y=16,w=1520,h=686},{hud_layout=style,dpad_visible=true})
	ui:syncMobileZones(mouse,true)
	assert(ui:handleMobileMapTap(913,680))
	z=frame()
	assert(#ui._active_pills>0)
	x,y=checkButton(z)
	tap(x,y)
	checkCard(29,38)
end
map.grid[27]=nil
-- Use Minimalist's portrait layout and actual scaled Mouse bounds.
do
	local base=require "mod.class.uiset.Minimalist"
	local file=assert(io.open("game/modules/tome/class/uiset/Minimalist.lua"))
	local src=assert(file:read("*a"):match("(function _M:partyOrientStep.-)function _M:displayPlayer"))
	file:close()
	local function noop() end
	local portrait={{toScreenFull=noop},40,40,nil,nil,40,40}
	assert(loadstring("local _M,portrait=... local portrait_unsel,life_c,life_sha=portrait,{1,0,0},{} "..src))(base,portrait)
	core.display.glScissor=noop
	local party={members={},m_list={},hasMember=function(t,a) return t.members[a] end}
	for i=1,20 do
		local actor={uid=i,life=10,max_life=10,unused_stats=0,unused_talents=0,unused_generics=0,
			unused_talents_types=0,toScreen=noop}
		party.m_list[i],party.members[actor]=actor,{}
	end
	g.party=party
	g.w,g.h=960,500
	local L=Mobile.computeLayout({x=0,y=0,w=g.w,h=g.h},{hud_layout="floating",dpad_visible=true})
	ui.layout,ui.places,ui.sizes,ui.party,ui.locked=L,L.places,{},{},true
	ui.computePadding=noop
	local loc=L.places.party
	frame()
	map.display_x,map.display_y=590-928,370-480
	ui:displayParty(loc.scale,loc.x,loc.y)
	assert(mouse:getZone("party1") and mouse:getZone("party13"))
	assert(ui:handleMobileMapTap(590,370))
	frame()
	assert(ui._map_hint_rect)
	for i=1,20 do
		local a=mouse:getZone("party"..i)
		if a then
			local r={x=a.x1,y=a.y1,w=a.x2-a.x1,h=a.y2-a.y1}
			assert(not overlaps(ui._map_hint_rect,r) and not overlaps(ui._preview_inspect,r),"covered portrait "..i)
		end
	end
	ui:clearMapTapPreview()
	ui:_unregisterAllPartyZones()
	g.party=nil
	g.w,g.h=1600,720
	map.display_x,map.display_y=-15,8
end
-- The first joystick step dismisses Inspect. Neither that removal nor a
-- displaced pickup button returning to its anchor may reset the held stick.
do
	local settings=config.settings
	local old=settings.mobile_move_control
	settings.mobile_move_control="joystick"
	ui.layout=Mobile.computeLayout({x=0,y=0,w=1600,h=720},{hud_layout="sidebar",dpad_visible=true})
	ui:syncMobileZones(mouse,true)
	local steps=0
	g.key:addBind("MOVE_RIGHT",function()
		steps=steps+1
		-- Stay on the pickup for one bump, then move off it on repeat.
		if steps>1 or not map.grid[27] then p.x=p.x+1 end
		g.turn=g.turn+1
	end)
	frame()
	local fixed=#ui._mobile_zone_names
	local bag=assert(mouse:getZone("mobile_bag"))
	for _,pickup in ipairs{false,true} do
		if pickup then map.grid[27]={[33]={[engine.Map.OBJECT]={name="Potion"}}} end
		frame()
		local tx,ty=913,680
		local anchor=mouse:getZone("mobile_pill_pickup")
		local generation=ui._zone_gen
		if pickup then tx,ty=center(assert(anchor)) end
		assert(ui:handleMobileMapTap(tx,ty))
		checkButton(frame())
		assert(ui._zone_gen==generation and #ui._mobile_zone_names==fixed)
		local moved=mouse:getZone("mobile_pill_pickup")
		if pickup then assert(moved and (anchor.x1~=moved.x1 or anchor.y1~=moved.y1)) end
		local stick=assert(mouse:getZone("mobile_joystick"))
		local gen=ui._zone_gen
		local x,y=stick.x2-10,(stick.y1+stick.y2)/2
		steps=0
		touch(x,y,false)
		assert(steps==1 and not ui._map_tap_preview)
		local due=ui._joystick.next_repeat_t
		assert(not frame())
		ui:_updateJoystickRepeat(due)
		assert(steps==2,"held stick stopped after preview dismissal")
		assert(stick==mouse:getZone("mobile_joystick") and gen==ui._zone_gen)
		if pickup then assert(mouse:getZone("mobile_pill_pickup").x1==anchor.x1) end
		frame()
		assert(not mouse:getZone("mobile_pill_pickup") and not ui._registered_pills)
		assert(stick==mouse:getZone("mobile_joystick") and gen==ui._zone_gen)
		ui:_updateJoystickRepeat(due+Mobile.joystickRepeatMs())
		assert(steps==3)
		touch(x,y,true,500,pickup)
		frame()
		ui:_updateJoystickRepeat(due+1000)
		assert(steps==3 and not ui._joystick.active and not g.dialogs[1] and actions==0)
		assert(p.x==(pickup and 29 or 30) and g.turn==43)
		p.x,g.turn=27,40
	end
	g.key.virtuals.MOVE_RIGHT=nil
	map.grid[27]=nil
	for i=1,4 do
		local x,y=preview()
		mouse:receiveMouse("left",x,y,true)
		checkCard(29,38)
		assert(not ui._preview_mouse and not mouse.last_m)
		assert(mouse:getZone("mobile_bag")==bag and #ui._mobile_zone_names==fixed)
	end
	settings.mobile_move_control=old
end
-- Reduce the safe canvas through the automatic floating fallback.
for _,style in ipairs{"sidebar","floating"} do
	for _,w in ipairs{1280,960,800,640,540,480,420,320} do
		local h=math.floor(w*0.46)
		local L=Mobile.computeLayout({x=0,y=0,w=w,h=h},{hud_layout=style,dpad_visible=true})
		ui.layout=L
		local mr=L.map_rect or L.safe
		ui:clearMapTapPreview()
		map.display_x,map.display_y=math.floor(mr.x+mr.w/2)-928,h-696
		cell[engine.Map.TRAP]={knownBy=function() return true end}
		local tx,ty=map:getTileToScreen(29,38,true)
		assert(ui:handleMobileMapTap(tx,ty))
		z=frame()
		local r=ui._map_hint_rect
		assert(r and not overlaps(r,ui._map_tap_preview.tile))
		assert(labels["Known trap (use D-pad)"] or labels["Trap · D-pad"])
		assert(r.x>=mr.x and r.y>=mr.y and r.x+r.w<=mr.x+mr.w and r.y+r.h<=mr.y+mr.h)
		if w<=640 then
			assert(not z and not ui._preview_inspect and not labels.Inspect)
		elseif w>=960 then
			checkButton(z)
		end
	end
end
-- A resize can remove the button without replacing the preview. Its
-- previous bounds must not intercept touches or dispatch a stale release.
ui:clearMapTapPreview()
map.display_x,map.display_y=-15,8
ui.layout=Mobile.computeLayout({x=0,y=0,w=1600,h=720},{hud_layout="sidebar"})
assert(ui:handleMobileMapTap(913,680))
x,y=checkButton(frame())
local pending=ui._map_tap_preview
touch(x,y,false)
ui.layout=Mobile.computeLayout({x=0,y=0,w=480,h=220},{hud_layout="floating"})
map.display_x,map.display_y=240-928,220-696
assert(not frame() and ui._map_hint_rect and ui._map_tap_preview==pending)
touch(x,y,true)
assert(not g.dialogs[1] and actions==0)
assert(Mobile.buildTouchHelpText({zh=false}):find("Tap the same tile",1,true))
assert(Mobile.buildTouchHelpText({zh=true}):find("\230\159\165\231\156\139",1,true))
print("Mobile preview inspection passed")
