-- Drive the production EXIT command and game menu through real widgets and touch routing.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
package.path = "game/engines/default/modules/?.lua;" .. package.path
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end
require("engine.KeyBind").binds_loaded.chat = true
engine.version = {1,7,6}
local Touch = require "engine.TouchManager"
local Main = require "boot.dialogs.MainMenu"
package.loaded["mod.dialogs.LoadGame"]={findLatestCompatibleSave=function() end}
local KeyBind=require "engine.KeyBind"
for action,key in pairs{ACCEPT="_RETURN",EXIT="_ESCAPE",MOVE_UP="_UP",MOVE_DOWN="_DOWN"} do
	KeyBind:defineAction{type=action,name=action,default={"sym:"..key..":false:false:false:false"}}
end
require "engine.interface.PlayerHotkeys"
for name in ([[
engine.GameTurnBased engine.interface.GameMusic engine.interface.GameSound engine.interface.GameTargeting
engine.Savefile engine.DamageType mod.class.Zone engine.Tiles engine.Map engine.Level mod.dialogs.Birther
engine.Astar engine.DirectPath engine.Shader engine.HighScores mod.class.NicerTiles mod.class.GameState
mod.class.Store mod.class.Trap mod.class.Grid mod.class.Actor mod.class.Party mod.class.Player mod.class.NPC
engine.Entity engine.DebugConsole engine.FlyingText mod.class.Tooltip mod.class.BigNews engine.Calendar
mod.dialogs.MapMenu engine.HotkeysIconsDisplay
]]):gmatch("%S+") do package.loaded[name]=package.loaded[name] or {} end
engine.GameTurnBased=package.loaded["engine.GameTurnBased"]
for _,name in ipairs{"GameMusic","GameSound","GameTargeting"} do
	engine.interface[name]=package.loaded["engine.interface."..name]
end
package.loaded["engine.ui.Gestures"]={new=function() return {} end}
package.loaded["mod.class.uiset.Minimalist"]={init=function() end}
local Mobile=require "mod.class.uiset.Mobile"
local Game=require "mod.class.Game"
local I18N=require "engine.I18N"
for _,path in ipairs{"game/engines/default/data/locales/engine/","game/modules/tome/data/locales/"} do
	local f=assert(loadfile(path.."zh_hans.lua"))
	local function ignore() end
	setfenv(f,setmetatable({locale=ignore,section=ignore,setFlag=ignore,forceFontPackage=ignore,
		t=function(src,dst,tag) I18N:t("zh_hans",src,dst,tag) end},{__index=_G}))
	f()
end
I18N:setLocale("zh_hans")
local backup,extension
core.game.hasImportBackup=function() return backup end
local function setup(mobile,w,h,scale,pct)
	reset(w or 2400,h or 1080,scale or 2.625,mobile,"zh_hans",pct or 100)
	game.__mod_info={short_name="tome"}
	game.tooltip={}
	game.targetSetupKey=function(self) self.targetmode_key=KeyBind.new() end
	game.setupWASD=function() end
	game.key.setupProfiler=function() end
	game.hasDialogUp=function() return #game.dialogs>0 end
	game.onQuit,game.onExit=Game.onQuit,Game.onExit
	game.player.runStop,game.player.restStop=function() end,function() end
	game.uiset=mobile and Mobile.new() or {getMainMenuItems=function() return {} end}
	game.triggerHook=function(_,hook)
		if hook[1]=="Game:alterGameMenu" and extension then extension(hook) end
	end
	Game.setupCommands(game)
end
local function top() return game.dialogs[#game.dialogs] end
local function press(d,key) d.key:receiveKey(assert(d.key[key]),false,false,false,false) end
local function open()
	assert(not top())
	game.key:triggerVirtual("EXIT")
	local d=assert(top())
	d:reclampToSafeArea()
	return d
end
local expected={
	"resume","save","mobile_charsheet","mobile_quests","mobile_settings","mobile_touch_help","mobile_dpad",
	"quit","exit","lore","ingredients","achievements","mobile_inventory","mobile_talents",
	"mobile_minimap","mobile_map_zoom","mobile_hotbar_config","game_options","video","sound","language",
	"export_saves","import_saves","export_log",
}
local function checkOrder(d,keys)
	assert(#d.list==#keys,#d.list)
	for i,k in ipairs(keys) do assert(d.list[i]._key==k,i.." expected "..k.." got "..tostring(d.list[i]._key)) end
end
setup(true)
local d=open()
checkOrder(d,expected)
assert(d.c_list.max_display==9,d.c_list.max_display)

local function range(menu)
	local l=menu.c_list
	local safe=util.getHudSafeArea()
	assert(menu.display_x>=safe.x and menu.display_x+menu.w<=safe.x+safe.w)
	assert(menu.display_y>=safe.y and menu.display_y+menu.h<=safe.y+safe.h)
	assert(l.h==l.max_display*l:mobileRowHeight() and l.w==menu.iw)
	local title=("%d-%d / %d"):format(l.scroll,l.scroll+l.max_display-1,#l.list)
	local draw=menu.drawFontLine
	local seen
	menu.drawFontLine=function(self,font,text,...)
		local tex=draw(self,font,text,...)
		assert(text==title,text)
		tex.t.toScreenFull=function(_,x,y,w,h)
			assert(y>=menu.uis[1].y+l.h and y+h<=menu.iy+menu.ih)
			assert(x>=menu.ix and x+w<=menu.ix+menu.iw and w>0 and h>0)
			seen=text
		end
		return tex
	end
	local changed=menu._rangeFirst~=l.scroll or menu._rangeLast~=l.scroll+l.max_display-1
	menu:innerDisplay(0,0)
	menu.drawFontLine=draw
	if changed then assert(seen==title) end
	assert(top()==menu)
	return title
end
assert(range(d)=="1-9 / 24")
local now=1000
local function gesture(menu,x,y,dy,fling,dx)
	local mouse=menu.mouse
	Touch:onMouseHandlerChanged(mouse)
	Touch:onTouch(mouse,1,x,y,0,0,1,false,false,1,now)
	if dy then
		Touch:onTouchMotion(mouse,1,x+(dx or 0),y+dy,dx or 0,dy,1,1,now+50)
	end
	Touch:onTouch(mouse,1,x+(dx or 0),y+(dy or 0),0,0,0,true,false,1,now+(fling and 80 or 240))
	now=now+600
end
local function point(menu,row,offset)
	local l=menu.c_list
	assert(row>=l.scroll and row<l.scroll+l.max_display)
	return menu.display_x+menu.uis[1].x+(offset or 30),menu.display_y+menu.uis[1].y+math.floor((row-l.scroll+0.5)*l.fh)
end
local function tap(menu,row)
	gesture(menu,point(menu,row))
end
local function button(menu,b)
	local u=assert(menu.ui_by_ui[b])
	gesture(menu,menu.display_x+u.x+b.w/2,menu.display_y+u.y+b.h/2)
end
local l=d.c_list
gesture(d,d.display_x+d.ix+20,d.display_y+d.iy+l.h+1)
assert(top()==d and l.sel==1)
press(d,"_END")
assert(l.sel==24 and range(d)=="16-24 / 24")
press(d,"_HOME")
press(d,"_DOWN")
assert(l.sel==2 and range(d)=="1-9 / 24")
local x,y=point(d,6)
d.mouse:receiveMouse("wheeldown",x,y,true)
assert(range(d)=="2-10 / 24")
d.mouse:receiveMouse("wheelup",x,y,true)
assert(range(d)=="1-9 / 24")
gesture(d,x,y,-2*l.fh)
assert(range(d)=="3-11 / 24")
gesture(d,x,y,-l.fh,true)
assert(Touch.inertia[l])
tap(d,l.scroll)
assert(not Touch.inertia[l] and range(d)=="4-12 / 24")
local sx,sy=point(d,l.scroll,l.w-1)
gesture(d,sx,sy)
assert(range(d)=="4-12 / 24")
-- Even a short slip from the scrollbar into a row is not a tap.
gesture(d,sx-l.scrollbar.w+1,sy,0,false,-4)
assert(range(d)=="4-12 / 24")
d.mouse:receiveMouse("left",sx,sy,false)
d.mouse:receiveMouseMotion("left",x,sy,-40,0)
d.mouse:receiveMouse("left",x,sy,true)
assert(range(d)=="4-12 / 24")
d.mouse:receiveMouse("left",x,sy,false)
d.mouse:receiveMouseMotion("left",x,sy+l.fh,0,l.fh)
d.mouse:receiveMouse("left",x,sy+l.fh,true)
assert(range(d)=="4-12 / 24")
gesture(d,sx,sy,2*l.fh)
assert(range(d)=="2-10 / 24")
press(d,"_HOME")
for i=1,8 do press(d,"_DOWN") end
assert(l.sel==9)
resize(1280,640)
d:reclampToSafeArea()
range(d)
assert(l.max_display<9 and l.sel==9 and l.scroll+l.max_display-1==9)
resize(2400,1080)
d:reclampToSafeArea()
press(d,"_HOME")
x,y=point(d,8)
gesture(d,x,y,-5*l.fh)
assert(range(d)=="6-14 / 24" and l.sel==1)
resize(1280,640)
d:reclampToSafeArea()
range(d)
assert(l.sel==1 and l.scroll==6)
resize(2400,1080)
d:reclampToSafeArea()
assert(range(d)=="6-14 / 24")
press(d,"_ESCAPE")
assert(not top())

-- Count attempted actions without letting a bad tap leave the menu.
do
	local menu=open()
	local list,mouse=menu.c_list,menu.mouse
	local fired,failures={},{}
	for _,item in ipairs(menu.list) do
		local key=item._key
		item.fct=function() fired[#fired+1]=key end
	end
	local function expect(case,key)
		if #fired~=(key and 1 or 0) or fired[1]~=key then
			failures[#failures+1]=case.." fired ["..table.concat(fired,",").."]"
		end
		fired={}
	end
	local left=menu.display_x+menu.uis[1].x
	local topY=menu.display_y+menu.uis[1].y
	local boundary=topY+7*list.fh
	local footer=topY+list.h+1
	local px,py=point(menu,8)
	gesture(menu,px,boundary-2,4)
	expect("D-pad to main menu")
	gesture(menu,px,boundary+2,-4)
	expect("main menu to D-pad")
	gesture(menu,px,footer,-4)
	gesture(menu,left-2,py,0,false,4)
	expect("touch from outside list")
	gesture(menu,px,py,3,false,2)
	expect("same-row slip","quit")
	local function physical(x1,y1,x2,y2)
		mouse:receiveMouse("left",x1,y1,false)
		mouse:receiveMouse("left",x2,y2,true)
	end
	physical(0,0,px,py)
	expect("outside press")
	physical(px,footer,px,footer-3)
	expect("footer press")
	physical(px,py,0,0)
	physical(0,0,px,py)
	expect("stale press after outside release")
	mouse:receiveMouse("left",px,py,true)
	expect("unpaired release")
	physical(px,boundary-2,px,boundary+2)
	expect("physical cross-row slip")
	physical(px,py,px+2,py+3)
	expect("physical same-row slip","quit")

	-- Motion outside the widget is only delivered to the dialog mouse.
	local function excursion(label,x,y,awayX,awayY,key)
		mouse:receiveMouse("left",x,y,false)
		mouse:receiveMouseMotion("left",awayX,awayY,awayX-x,awayY-y)
		mouse:receiveMouseMotion("left",x,y,x-awayX,y-awayY)
		mouse:receiveMouse("left",x,y,true)
		expect(label)
		physical(x,y,x,y)
		expect(label.." next click",key)
	end
	excursion("left edge",left+1,py,left-1,py,"quit")
	excursion("right edge",px,py,left+list.w+1,py,"quit")
	excursion("footer",px,footer-3,px,footer,"exit")
	excursion("outside window",px,py,-5,-5,"quit")
	local bar=left+list.w-list.scrollbar.w
	excursion("scrollbar",bar-4,py,bar,py,"quit")
	excursion("adjacent row",px,boundary+1,px,boundary-1,"quit")
	excursion("same row drag",px,py,px+util.dp(9),py,"quit")
	excursion("diagonal drag",px,py,px+util.dp(6),py+util.dp(6),"quit")
	mouse:receiveMouse("left",px,py,false)
	mouse:receiveMouseMotion("left",px+2,py+2,2,2)
	mouse:receiveMouse("left",px+2,py+2,true)
	expect("physical motion inside row","quit")

	local function oneFling()
		if not (Touch.inertia[list] and next(Touch.inertia)==list and not next(Touch.inertia,list)) then
			failures[#failures+1]="expected one list fling at "..list.scroll
		end
	end
	for _,edge in ipairs{{"_HOME",1,1},{"_END",-1,24}} do
		press(menu,edge[1])
		gesture(menu,px,py,edge[2]*list.fh,true)
		Touch:update(Touch.last_update_t+32)
		oneFling()
		tap(menu,edge[3])
		expect(edge[1].." outward fling",expected[edge[3]])
		assert(not next(Touch.inertia))
	end
	press(menu,"_HOME")
	gesture(menu,px,py,-3*list.fh,true)
	oneFling()
	gesture(menu,px,py,list.fh,true)
	assert(list.scroll==3)
	oneFling()
	tap(menu,3)
	expect("stop reverse fling")
	assert(not next(Touch.inertia))
	tap(menu,3)
	expect("tap after stop","mobile_charsheet")
	local track=left+list.w-1
	gesture(menu,track,py,-list.fh,true)
	oneFling()
	gesture(menu,track,py)
	expect("scrollbar stops fling")
	assert(not next(Touch.inertia))
	gesture(menu,px,py,-list.fh,true)
	tap(menu,list.scroll)
	gesture(menu,px,py,list.fh)
	assert(list.scroll==4 and not next(Touch.inertia))
	expect("drag after stop")
	gesture(menu,px,py,-list.fh,true)
	oneFling()
	physical(px,py,px,py)
	expect("physical stop")
	assert(not next(Touch.inertia))
	physical(px,py,px,py)
	expect("physical tap after stop",expected[list.scroll+7])
	press(menu,"_HOME")
	gesture(menu,px,py,-3*list.fh,true)
	Touch:update(Touch.last_update_t+40)
	assert(list.scroll>4)
	oneFling()
	local stopped=list.scroll
	tap(menu,stopped)
	Touch:update(Touch.last_update_t+40)
	assert(list.scroll==stopped and not next(Touch.inertia))
	expect("stop ticking list")
	assert(#failures==0,table.concat(failures," / "))
	press(menu,"_ESCAPE")
end

-- Preserve conditional shortcuts and the original callbacks installed by hooks.
local p=game.player
p.INVEN_MAINHAND,p.INVEN_OFFHAND,p.INVEN_QS_MAINHAND,p.INVEN_QS_OFFHAND=1,2,3,4
p.inven={{},{},{{}},{}}
p.quickSwitchWeapons=function() end
game.party={m_list={p,{}},members={}}
local function dynamic(swap,party,rollback)
	local keys={}
	for i,key in ipairs(expected) do
		keys[#keys+1]=key
		if key=="mobile_quests" then
			if swap then keys[#keys+1]="mobile_swap" end
			if party then keys[#keys+1]="mobile_party" end
		elseif key=="import_saves" and rollback then keys[#keys+1]="rollback_saves" end
	end
	return keys
end
d=open()
checkOrder(d,dynamic(true,true,false))
assert(range(d)=="1-9 / 26")
press(d,"_ESCAPE")
backup=true
p.no_inventory_access=true
d=open()
checkOrder(d,dynamic(false,true,true))
press(d,"_ESCAPE")
p.no_inventory_access=false
game.party.members[game.party.m_list[2]]={control="no"}
d=open()
checkOrder(d,dynamic(true,false,true))
press(d,"_ESCAPE")
game.party.members={}
local ran
extension=function(hook)
	for _,entry in ipairs(hook.menu) do
		if type(entry)=="table" then entry[1]="Same name" end
	end
	table.insert(hook.menu,1,{"Inventory",function() hook.unregister() ran="first" end})
	table.insert(hook.menu,{"Character Sheet",function() hook.unregister() ran="last" end,key="addon_action"})
end
d=open()
local all=dynamic(true,true,true)
assert(#d.list==#all+2)
for i,key in ipairs(all) do assert(d.list[i]._key==key) end
assert(not d.list[#all+1]._key and d.list[#all+1].name=="Inventory")
assert(d.list[#all+2]._key=="addon_action")
press(d,"_END")
assert(range(d)=="21-29 / 29")
tap(d,#d.list)
assert(not top() and ran=="last")
d=open()
press(d,"_END")
press(d,"_UP")
press(d,"_RETURN")
assert(not top() and ran=="first")
backup,extension=nil,nil
for i,name in ipairs{"SHOW_CHARACTER_SHEET","SHOW_QUESTS","QUICK_SWITCH_WEAPON","SWITCH_PARTY"} do
	game.key:addBind(name,function() ran=name end)
	d=open()
	tap(d,i+2)
	assert(not top() and ran==name)
end

-- Exercise the original save action and both production leave confirmations.
setup(true)
d=open()
x,y=point(d,1)
d.mouse:receiveMouse("left",x,y,false)
d.mouse:receiveMouse("left",x,y,true)
assert(not top())
local saved,main,exited,waits=0,0,0,0
local failure
util.showMainMenu=function() main=main+1 end
engine.GameTurnBased.onExit=function() exited=exited+1 end
game.saveGame=function() saved=saved+1 return failure~="start" end
savefile_pipe={failure_count=0,forceWait=function(self)
	waits=waits+1
	if failure=="async" then self.failure_count=self.failure_count+1 end
	return failure~="wait"
end}
d=open()
press(d,"_RETURN")
assert(not top() and saved==0)
d=open()
tap(d,2)
assert(not top() and saved==1)
for _,index in ipairs{8,9} do
	local function leave()
		local menu=open()
		tap(menu,index)
		assert(not game:hasDialog(menu) and top() and top()==game.quit_dialog)
		return top()
	end
	local before=saved
	local oldmain,oldexit=main,exited
	press(leave(),"_ESCAPE")
	assert(not top() and not game.quit_dialog and saved==before)
	local confirm=leave()
	button(confirm,confirm.uis[3].ui)
	assert(not top() and not game.quit_dialog and saved==before)
	for _,reason in ipairs{"start","wait","async"} do
		failure=reason
		local prevwait=waits
		confirm=leave()
		button(confirm,confirm.uis[2].ui)
		before=before+1
		assert(saved==before and waits==prevwait+(failure=="start" and 0 or 1))
		assert(main==oldmain and exited==oldexit and not game.quit_dialog)
		assert(top() and top().title==_t"Saving failed")
		press(top(),"_ESCAPE")
		assert(not top())
	end
	failure=nil
	confirm=leave()
	button(confirm,confirm.uis[2].ui)
	assert(saved==before+1 and not game.quit_dialog and not top())
	assert(main==oldmain+(index==8 and 1 or 0) and exited==oldexit+(index==9 and 1 or 0))
end

for _,size in ipairs{{320,240,1,170},{800,440,1.5,150},{1714,771,1.875,170}} do
	setup(true,unpack(size))
	d=open()
	checkOrder(d,expected)
	range(d)
	press(d,"_END")
	range(d)
	assert(d.c_list.scroll+d.c_list.max_display-1==24)
	press(d,"_ESCAPE")
end

-- Boot creates the same GameMenu class with its own action set.
setup(true)
game.__mod_info.short_name="boot"
local home=Main.new()
game:registerDialog(home)
for _,item in ipairs(home.list) do if item.name==_t"Options" then item.fct() break end end
d=top()
assert(d~=home and d.c_list and not rawget(d,"innerDisplay"))
local keys={}
for i,item in ipairs(d.list) do if item._key then keys[item._key]=i end end
assert(keys.resume==1 and keys.patch_manager and keys.import_saves<keys.patch_manager and not keys.mobile_settings)
press(d,"_ESCAPE")
assert(top()==home)

setup(false,1024,768,1,100)
d=open()
assert(not rawget(d,"innerDisplay") and not d._mobileLayout and not d.c_list.findTouchTarget)
assert(d.list[1]._key=="resume" and d.list[2].name==_t"Show Achievements")
assert(d.list[5].name==_t"Inventory" and d.list[6].name==_t"Character Sheet")
assert(not d.list[6]._key and d.list[7]._key=="keybinds")
assert(d.list[#d.list-2]._key=="save" and d.list[#d.list-1]._key=="quit" and d.list[#d.list]._key=="exit")
press(d,"_ESCAPE")
assert(not top())
print("Batch 146 game menu passed")
