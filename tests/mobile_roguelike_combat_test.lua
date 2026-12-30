-- Reuse the production Target, GameTargeting and Lightning fixture.
local function read(path)
	local f = assert(io.open(path))
	local text = f:read("*a")
	f:close()
	return text
end
local setup = assert(read("tests/mobile_b159_autofight_confirm_test.lua"):match("^(.-)%-%- A throwing addon"))
local Mobile, ui, g, p, map, beam, tm, mouse, shots, counts = assert(loadstring(setup .. [[
return Mobile,ui,g,p,map,beam,tm,mouse,shots,function() return starts,spent end
]], "Lightning fixture"))()
function g:registerDialog(d)
	tm:cancelAll("dialog_change")
	self.dialogs[1] = d
end
function g:unregisterDialog(d)
	assert(self.dialogs[1] == d)
	self.dialogs[1] = nil
end
local time = 100
local function finger(x,y,up,delay,cancel)
	time = time + delay
	tm:onTouch(mouse,1,x,y,0,0,1,up,cancel or false,1,time)
end
local function gesture(x,y,delay)
	finger(x,y,false,50)
	finger(x,y,true,delay or 40)
end
local hold = tm:getLongPressMs() + 50
local Hotkeys = require "engine.interface.PlayerHotkeys"
p.activateHotkey,p.hotkeyTalent = Hotkeys.activateHotkey,Hotkeys.hotkeyTalent
p.hotkey_page,p.hotkey = 1,{{"talent",beam.id}}
mouse:registerZone(0,0,g.w,g.h,function() end,nil,"playmap",true)
local hk = ui.layout.hotkeys
ui:displayHotkeys(1,hk.x,hk.y)
ui:syncMobileZones(mouse,true)
local sx,sy = hk.x+hk.slot_s/2,hk.y+hk.slot_s/2
gesture(sx,sy)
assert(ui:isTargeting() and ui._targeting_hotkey_slot==1)
ui:syncMobileZones(mouse)

-- Record the production slot and Cast rendering, including the actual border.
local quads, mark, cast
local draw, text, button = core.display.drawQuad,ui._drawCenteredText,ui._drawButton
core.display.drawQuad = function(...) quads[#quads+1]={...} end
ui._drawCenteredText = function(_,s) mark=s end
ui._drawButton = function(_,_,_,opts) cast=opts.color end
local function render(info, expected)
	quads, mark = {}, nil
	ui:_drawHotkeyAim(hk,p,info)
	ui:_drawTargetCast(ui.layout.targeting.cast_btn,"mobile_target_cast",info)
	assert(mark==expected)
	if not expected then assert(#quads==0) return end
	assert(#quads==5 and quads[1][1]==hk.x and quads[1][2]==hk.y)
	for i=1,3 do assert(quads[1][4+i]==math.floor(cast[i]*255)) end
end
render({valid=true},"OK")
render({valid=true,warning_text="Blocked"},"!")
render({valid=false},"X")
local session = g._target_session_id
g._target_session_id=session+1
render({valid=true},nil)
g._target_session_id=session
p.hotkey_page=2
render({valid=true},nil)
p.hotkey_page=1
p.hotkey[1][2]="changed"
render({valid=true},nil)
p.hotkey[1][2]=beam.id
local snap=ui._targeting_hotkey_snap
snap.player={}
render({valid=true},nil)
snap.player=p
snap.session=snap.session+1
render({valid=true},nil)
snap.session=snap.session-1
snap.slot,ui._targeting_hotkey_slot,p.hotkey[5]=5,5,p.hotkey[1]
ui._hk_slot_offset=4
render({valid=true},"OK")
ui._hk_slot_offset=0
snap.slot,ui._targeting_hotkey_slot=1,1
-- The overlay must use the same frame evaluation for both indicators.
local frame = Mobile.evaluateTarget(p,g.level,g.target)
frame.warning_text="Risk"
ui._frame_target_eval={layout=ui.layout,info=frame,rect=ui.layout.targeting.info_rect}
local evaluate=Mobile.evaluateTarget
Mobile.evaluateTarget=function() error("duplicate target evaluation") end
mark,cast=nil,nil
ui._drawCenteredText=function(_,s) if s=="!" then mark=s end end
ui._drawButton=function(_,_,_,opts) if opts.id=="mobile_target_cast" then cast=opts.color end end
ui:drawMobileOverlay()
assert(mark=="!" and cast[2]==0.74)
Mobile.evaluateTarget=evaluate
ui._frame_target_eval=nil
ui._drawCenteredText,ui._drawButton=text,button

-- Exercise real label texture fitting down to the smallest text badge.
local oldFont,oldCache=ui._label_font,ui._label_cache
local glyphs=0
ui._label_font,ui._label_cache={},{}
for _,s in ipairs{32,36,48} do
	for _,label in ipairs{"OK","!","X"} do
		ui._label_cache["t:"..label]={w=18,h=16,tw=18,th=16,t={
			toScreenFull=function(_,x,y,w,h)
				assert(x>=0 and y>=0 and w>0 and h>0 and x+w<=s and y+h<=s)
				glyphs=glyphs+1
			end,
		}}
	end
	local slot={x=0,y=0,cols=1,rows=1,slot_s=s}
	for _,info in ipairs{{valid=true},{valid=true,warning_text="Risk"},{valid=false}} do
		ui:_drawHotkeyAim(slot,p,info)
	end
end
assert(glyphs==18)
for _,s in ipairs{16,20,24,31} do
	local slot={x=0,y=0,cols=1,rows=1,slot_s=s}
	for i,info in ipairs{{valid=true},{valid=true,warning_text="Risk"},{valid=false}} do
		quads={}
		ui:_drawHotkeyAim(slot,p,info)
		local bg=quads[5]
		local pixels={}
		for j=6,#quads do
			local x,y,w,h=unpack(quads[j])
			assert(x>=bg[1] and y>=bg[2] and x+w<=bg[1]+bg[3] and y+h<=bg[2]+bg[4])
			for row=y,y+h-1 do
				pixels[row]=pixels[row] or {}
				for col=x,x+w-1 do pixels[row][col]=true end
			end
		end
		local u,v=bg[1]+math.floor((bg[3]-8)/2),bg[2]+math.floor((bg[4]-6)/2)
		if i==1 then assert(pixels[v][u+7] and pixels[v+5][u+2] and pixels[v+2][u] and not pixels[v][u+1])
		elseif i==2 then assert(pixels[v][u+3] and not pixels[v+4] and pixels[v+5][u+3])
		else assert(pixels[v][u+1] and pixels[v][u+6] and pixels[v+2][u+3] and pixels[v+5][u+6]) end
	end
end
assert(glyphs==18)
core.display.drawQuad=draw
ui._label_font,ui._label_cache=oldFont,oldCache

local function inspect(x)
	local gx,gy=(x-map.mx)*64+1,(10-map.my)*64+1
	gesture(gx,gy,hold)
	local card=assert(g.dialogs[1])
	assert(card.read_only and ui:isTargeting() and not ui._targeting_last_tap_tile and #shots==0)
	local body=card.textzone.text
	card:close()
	return body
end
assert(g:targetMouse("left",(15-map.mx)*64+1,(10-map.my)*64+1,nil,nil,"button"))
assert(ui._targeting_last_tap_tile)
assert(inspect(15):find(beam.name,1,true))
assert(not inspect(16):find(beam.name,1,true))
local gx,gy=(15-map.mx)*64+1,(10-map.my)*64+1
finger(gx,gy,false,50)
g._target_session_id=session+1
finger(gx,gy,true,hold)
assert(not g.dialogs[1] and #shots==0)
g._target_session_id=session
gesture(sx,sy)
local starts,spent=counts()
assert(not ui:isTargeting() and starts==1 and spent==1 and #shots==1 and shots[1][1]==15)

-- Finger one starts a cancel gesture on another slot. Finger two exits
-- targeting before finger one lifts. The instant talent must not fire.
local instant, menus = 0,0
local instantId = "T_TEST_INSTANT"
p.hotkey[2]={"talent",instantId}
p.talents[instantId]=1
p.talents_def[instantId]={id=instantId,name="Instant",mode="activated",no_energy=true,
	action=function() instant=instant+1 return true end}
local other=sx+hk.slot_s
local function beginAim()
	p.talents_cd={}
	ui:syncMobileZones(mouse,true)
	gesture(sx,sy)
	assert(ui:isTargeting())
	ui:syncMobileZones(mouse)
end
local function cancelSecond()
	local z=assert(mouse:getZone("mobile_target_cancel"))
	for _,up in ipairs{false,true} do
		time=time+30
		tm:onTouch(mouse,2,(z.x1+z.x2)/2,(z.y1+z.y2)/2,0,0,1,up,false,1,time)
	end
	assert(not ui:isTargeting())
end
beginAim()
finger(other,sy,false,50)
cancelSecond()
finger(other,sy,true,40)
assert(instant==0,"releasing the stale cancel gesture fired the instant talent")
function ui:openHotkeySlotMenu(slot,player)
	assert(slot==2 and player==p)
	menus=menus+1
end
beginAim()
finger(other,sy,false,50)
cancelSecond()
finger(other,sy,true,hold)
assert(menus==0)
beginAim()
for _,pair in ipairs{{g.target,"target_type"},{g.target.target_type,"msg"},{g,"target_co"},{g,"target_mode"}} do
	local obj,k=unpack(pair)
	local before=obj[k]
	finger(sx,sy,false,50)
	obj[k]={}
	finger(sx,sy,true,40)
	obj[k]=before
	assert(ui:isTargeting() and #shots==1,k)
end
gesture(other,sy)
assert(not ui:isTargeting() and instant==0)
ui:syncMobileZones(mouse,true)
for _,delay in ipairs{40,hold} do
	for _,pair in ipairs{{g,"player"},{g,"level"},{g.level,"map"},{g,"zone"},{g,"key"},
		{g,"_target_session_id"},{p,"dead"},{g.dialogs,1},{p.hotkey,2}} do
		local obj,k=unpack(pair)
		local before=obj[k]
		finger(other,sy,false,50)
		obj[k]=obj==p.hotkey and {"talent",beam.id} or {}
		finger(other,sy,true,delay)
		obj[k]=before
		assert(not ui:isTargeting() and instant==0 and menus==0,tostring(k))
	end
	finger(other,sy,false,50)
	mouse:getZone("hotkeys").fct(nil,other,sy,0,0,0,0,"out")
	finger(other,sy,true,delay)
	finger(other,sy,false,50)
	ui:syncMobileZones(mouse,true)
	finger(other,sy,true,delay)
	finger(other,sy,false,50)
	finger(other,sy,true,delay,true)
	assert(instant==0 and menus==0)
end
gesture(other,sy,hold)
assert(menus==1 and instant==0)
for _,stale in ipairs{true,false} do
	finger(other,sy,false,50)
	local current=g._target_session_id
	if stale then g._target_session_id=current+1 end
	tm:update(time+hold)
	g._target_session_id=current
	assert(menus==(stale and 1 or 2))
	finger(other,sy,true,hold+10)
	assert(menus==(stale and 1 or 2) and instant==0)
end
gesture(other,sy)
assert(instant==1)
mouse:receiveMouse("left",other,sy,true)
assert(instant==2)

-- Run the actual virtual commands, Player:playerUseItem and ActorInventory
-- up to the dialog constructor. The picker must await an explicit choice.
local gameSrc = read("game/modules/tome/class/Game.lua")
local commands = assert(gameSrc:match("(local not_wild = function.-\n\tend)"))
local inventory = assert(gameSrc:match("(SHOW_INVENTORY = function%(%)%s+if self.player.no_inventory_access.-\n\t\tend,)"))
local use = assert(gameSrc:match("(USE_ITEM = not_wild%(function.-\n\t\tend%),)"))
local binds = assert(loadstring("local self=...\n"..commands.."\nreturn {"..inventory..use.."}"))(g)
g.normal_key:addBinds(binds)
local playerUse = assert(read("game/modules/tome/class/Player.lua"):match("function _M:playerUseItem%(.-\nend"))
local show = assert(read("game/engines/default/engine/interface/ActorInventory.lua"):match("function _M:showEquipInven%(.-\nend"))
local dialogs, used, stopped = 0,0,0
local Show = {new=function(title,actor,filter,action)
	dialogs=dialogs+1
	assert(actor==p)
	return {filter=filter,action=action}
end}
assert(loadstring("local _M,ShowEquipInven=...\n"..playerUse.."\n"..show))(p,Show)
function p:getEncumberTitleUpdator(title) return function() return title end end
function p:playerUseObject() used=used+1 end
function p:runStop() self.running=nil stopped=stopped+1 end
function p:restStop() self.resting=nil stopped=stopped+1 end
g.logPlayer=function() end
g.zone={}
ui:syncMobileZones(mouse,true)
local bag = assert(mouse:getZone("mobile_bag"))
local x,y=(bag.x1+bag.x2)/2,(bag.y1+bag.y2)/2
local function close(filtered)
	local d=assert(g.dialogs[1])
	if filtered then
		assert(d.filter({canUseObject=function() return true end}))
		assert(not d.filter({canUseObject=function() return false end}))
	else assert(not d.filter) end
	g:unregisterDialog(d)
	assert(used==0 and not p.changed)
end
p.changed=nil
gesture(x,y)
close(false)
gesture(x,y,hold)
close(true)
finger(x,y,false,40)
tm:update(time+hold)
close(true)
finger(x,y,true,hold+10)
assert(dialogs==3 and not g.dialogs[1])
for _,delay in ipairs{40,hold} do
	for _,pair in ipairs{{g,"player"},{g,"level"},{g.level,"map"},{g,"zone"},{g,"key"},
		{g,"_target_session_id"},{p,"dead"},{g,"_tick_time_sliced"},{p,"no_inventory_access"},{g.dialogs,1}} do
		local obj,k=pair[1],pair[2]
		local before=obj[k]
		finger(x,y,false,50)
		obj[k]={}
		finger(x,y,true,delay)
		obj[k]=before
		assert(dialogs==3,tostring(k))
	end
	finger(x,y,false,50)
	ui:syncMobileZones(mouse,true)
	finger(x,y,true,delay)
	finger(x,y,false,50)
	tm:onTouchMotion(mouse,1,x+100,y,100,0,1,1,time+10)
	finger(x,y,true,delay)
	finger(x,y,false,50)
	finger(x,y,true,delay,true)
	assert(dialogs==3)
end
g.zone.wilderness=true
gesture(x,y,hold)
g.zone.wilderness=nil
finger(x,y,false,50)
g.key=g.targetmode_key
finger(x,y,true,hold)
g.key=g.normal_key
assert(dialogs==3)
finger(x,y,false,50)
g:registerDialog({})
g:unregisterDialog(g.dialogs[1])
finger(x,y,true,hold)
assert(dialogs==3)
p.running=true
gesture(x,y,hold)
p.resting=true
gesture(x,y)
assert(stopped==2 and dialogs==3 and used==0)
gesture(x,y,hold)
close(true)
assert(dialogs==4)
-- Only the picker's explicit selection callback may invoke playerUseObject.
gesture(x,y,hold)
local picker=assert(g.dialogs[1])
local usable={canUseObject=function() return true end}
assert(picker.filter(usable) and used==0)
assert(picker.action(usable,1,1) and used==1 and dialogs==5)
g:unregisterDialog(picker)
local en,zh=Mobile.buildTouchHelpText{zh=false},Mobile.buildTouchHelpText{zh=true}
assert(en:find("Hold Bag",1,true) and en:find("aim details",1,true))
assert(zh:find("OK",1,true) and zh:find("长按「包」",1,true))
print("Mobile combat and Bag gestures: PASS")
