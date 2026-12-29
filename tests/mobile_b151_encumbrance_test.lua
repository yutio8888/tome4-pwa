-- Verify live encumbrance through real inventory dialogs, commands and drop callbacks.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
package.path = "game/engines/default/modules/?.lua;" .. package.path
core.display.getBreakTextAllCharacter = function() return false end
core.display.FBOActive = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end
require("engine.KeyBind").binds_loaded.chat = true
engine.version = {1,7,6}
local Touch = require "engine.TouchManager"
local KeyBind=require "engine.KeyBind"
for action,key in pairs{ACCEPT="_RETURN",EXIT="_ESCAPE",MOVE_UP="_UP",MOVE_DOWN="_DOWN",SHOW_INVENTORY="_i"} do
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
local I18N = require "engine.I18N"
local Dialog = require "engine.ui.Dialog"
-- Fixture fonts are tables, so Base can treat them as font specifications.
local newFont=core.display.newFont
core.display.newFont=function(path,size,...) return newFont(path or "/data/font/DroidSans.ttf",size or 16,...) end
local Equip = require "mod.dialogs.ShowEquipInven"
require "mod.dialogs.ShowInventory"
package.loaded["mod.dialogs.PartySendItem"] = {}
function require_first(name)
	return package.loaded[name] or {}
end
local Bag = require "engine.interface.ActorInventory"
local function noop() end
-- Isolate methods from unrelated talent, world and campaign initialization.
local function methods(path, names, env)
	local file = assert(io.open("game/"..path..".lua"))
	local src = file:read("*a")
	file:close()
	env = setmetatable(env or {}, {__index=_G})
	env._M = {}
	for name in names:gmatch("%S+") do
		local body = assert(src:match("function _M:"..name.."%b().-\nend"), name)
		setfenv(assert(loadstring(body,"@"..path.."."..name)),env)()
	end
	return env._M
end
local Actor = methods("modules/tome/class/Actor","getEncumbrance getMaxEncumbrance getEncumberTitleUpdator doDrop",{Dialog=Dialog})
local Object = methods("engines/default/engine/Object","getNumber forAllStack unstack")
local Player = methods("modules/tome/class/Player","playerDrop")

local function item(name,weight,n)
	local o = setmetatable({
		name=name, encumber=weight, type="misc", subtype="stone", color={255,255,255},
		getName=function(self) return self.name end, getShortName=function(self) return self.name end,
		stackable=function() return true end, isIdentified=function() return true end,
		canUseObject=noop, wornInven=noop, getTinker=noop, getDisplayColor=function(self) return self.color end,
		getDesc=function(self) return self.name:toTString() end, toScreen=noop,
		check=function(self,k) return self[k] end,
	}, {__index=Object})
	if n and n>1 then
		o.stacked={}
		for i=2,n do o.stacked[i-1]=item(name,weight) end
	end
	return o
end

local function actor(items)
	local a = setmetatable({
		name="Hero",player=true,INVEN_INVEN=1,INVEN_MAINHAND=2,
		inven={items,{id=2,worn=true,name="MAINHAND",max=1}},
		inven_def={{short_name="INVEN",name="Bag"},{short_name="MAINHAND",name="Hand",is_worn=true,infos={equipdoll_back="empty.png"}}},
		equipdoll="test",equipdolls={test={
			w=48,h=48,itemframe="slot",itemframe_sel="selected",ix=3,iy=3,iw=42,ih=42,
			doll_x=116,doll_y=232,doll_w=128,doll_h=128,list={MAINHAND={{weight=1,x=48,y=120}}},
		}},
		getName=function(self) return self.name end, getStr=function() return 10 end,max_encumber=12,
		attr=function(self,k) return self[k] end, hotkey={}, hotkey_page=1, nb_hotkey_pages=1,
		toScreen=noop,sortInven=noop,onDropObject=noop,clone=function() return {} end,
		energyUsed=0,useEnergy=function(self) self.energyUsed=self.energyUsed+1 end,
		playerDrop=Player.playerDrop,
	},{__index=function(_,key) return Actor[key] or Bag[key] end})
	a.inven_def.MAINHAND,a.inven_def.INVEN=a.inven_def[2],a.inven_def[1]
	items.id,items.name,items.max,items.worn=1,"INVEN",40,false
	return a
end
local function top() return game.dialogs[#game.dialogs] end
local function setup(mobile,items)
	util.isAndroid=function() return mobile end
	util.isMobileOffline=util.isAndroid
	reset(960,540,1,mobile)
	game.__mod_info={short_name="tome"}
	game.player=actor(items)
	game.tooltip={erase=noop}
	game.zone={}
	game.level={map={addObject=function(_,_,_,o) game.dropped=o return true end,attrs=noop}}
	game.party={countInventoryAble=function() return 1 end}
	game.hasEntity=function() return true end
	game.logSeen,game.playSound,game.log,game.tooltipDisplayAtMap=noop,noop,noop,noop
	game.getPlayer=function(self) return self.player end
	game.targetSetupKey=function(self) self.targetmode_key=KeyBind.new() end
	game.setupWASD,game.key.setupProfiler,game.triggerHook=noop,noop,noop
	game.hasDialogUp=function() return #game.dialogs>0 end
	game.player.runStop,game.player.restStop=noop,noop
	game.uiset=mobile and Mobile.new() or {getMainMenuItems=function() return {} end}
	Game.setupCommands(game)
	return game.player
end
-- Record the complete string handed to the real title texture builder.
local draw = Dialog.drawFontLine
function Dialog:drawFontLine(font,text,...)
	local tex = draw(self,font,text,...)
	tex.source = text
	return tex
end
local now=1000
local function tap(mouse,x,y)
	Touch:onMouseHandlerChanged(mouse)
	Touch:onTouch(mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(mouse,1,x,y,0,0,0,true,false,1,now+80)
	now=now+500
end
local function button(d,b)
	local u=assert(d.ui_by_ui[b])
	assert(top()==d and not u.hidden and not b.disabled)
	tap(d.mouse,d.display_x+u.x+b.w/2,d.display_y+u.y+b.h/2)
end
local function selectObject(d,o)
	local list=d.c_inven.c_inven
	for i,row in ipairs(list.list) do
		if row.object==o then
			list.sel=i
			list:onSelect(true)
			assert(d.cur_item.object==o)
			return
		end
	end
	error("Object missing from list")
end
local function drop(d,o,qty)
	selectObject(d,o)
	button(d,d.b_mobile_drop)
	local confirm=top()
	assert(confirm~=d)
	if qty then
		confirm:setQuantity(qty)
		button(confirm,confirm.b_ok)
	else
		button(confirm,confirm.uis[2].ui)
	end
end
local function check(d,a,enc,color,label)
	local max=a:getMaxEncumbrance()
	assert(top()==d and a:getEncumbrance()==enc)
	local expected=a:getEncumberTitleUpdator(label or _t"Inventory")()
	if a~=game.player then expected=a.name.." - "..expected end
	assert(expected:find("#"..color.."#",1,true))
	local v=math.min(enc,max)/max
	assert(math.abs(d.title_fill-d.iw*v)<0.001,"Stale title fill")
	for _,channel in ipairs{"r","g","b"} do
		assert(d.title_fill_color[channel]==util.lerp(colors.LIGHT_GREEN[channel],colors.LIGHT_RED[channel],v))
	end
	assert(d.title_tex.source==expected,"Displayed "..d.title_tex.source..", expected "..expected)
end
local function standalone()
	local rock = item("Rock",91)
	local owner = setup(true,{rock})
	game.zone.wilderness = true
	game.key:triggerVirtual("DROP_FLOOR")
	local window = assert(top())
	check(window,owner,91,"ff8a00",_t"Drop object")
	selectObject(window,rock)
	button(window,window.b_mobile_select)
	local warning = top()
	assert(warning~=window and owner:getEncumbrance()==91)
	button(warning,warning.uis[3].ui)
	check(window,owner,0,"00ff00",_t"Drop object")
	resize(640,360)
	window:reclampToSafeArea()
	check(window,owner,0,"00ff00",_t"Drop object")
end
standalone()
local stone,iron=item("Stone",15),item("Iron",95)
local a=setup(true,{stone,iron})
game.key:triggerVirtual("SHOW_INVENTORY")
local d=assert(top())
check(d,a,110,"ff0000")
drop(d,stone)
check(d,a,95,"ff8a00")
local function bagButton()
	game.uiset:syncMobileZones(game.mouse,true)
	local z=assert(game.mouse:getZone("mobile_bag"))
	tap(game.mouse,(z.x1+z.x2)/2,(z.y1+z.y2)/2)
	return assert(top())
end
local stack=item("Stack",10,4)
local lead=item("Lead",65)
a=setup(true,{lead,stack})
d=bagButton()
check(d,a,105,"ff0000")
selectObject(d,stack)
button(d,d.b_mobile_drop)
button(top(),top().b_cancel)
assert(stack:getNumber()==4 and a.energyUsed==0)
check(d,a,105,"ff0000")
drop(d,stack,1)
check(d,a,95,"ff8a00")
assert(d.selected_obj==stack and stack:getNumber()==3)
local function stackWeight()
	for _,row in ipairs(d.c_inven.c_inven.list) do if row.object==stack then return row.encumberance end end
end
assert(stackWeight()==30)
drop(d,stack,1)
check(d,a,85,"fcff00")
assert(stackWeight()==20)
drop(d,stack,2)
check(d,a,65,"00ff00")
drop(d,lead)
check(d,a,0,"00ff00")
assert(a.energyUsed==4 and #a.inven[1]==0 and game.turn==100)

-- The stack members need not weigh the same. Floor the combined total
-- including equipped items, not the individual stack contributions.
local mixed=item("Mixed",3.25,3)
mixed.stacked[1].encumber=1.5
mixed.stacked[2].encumber=5
a=setup(true,{mixed})
a.inven[2][1]=item("Worn",0.5)
d=bagButton()
check(d,a,10,"00ff00")
drop(d,mixed,2)
check(d,a,3,"00ff00")
assert(game.dropped:getNumber()==2 and mixed:getNumber()==1)

local function openMenu()
	game.key:triggerVirtual("EXIT")
	local m=assert(top())
	local list = m.c_list
	for i,row in ipairs(m.list) do
		if row._key=="mobile_inventory" then
			local x,y=m.display_x+m.uis[1].x+24,m.display_y+m.uis[1].y
			for j=1,math.max(0,i-list.max_display) do m.mouse:receiveMouse("wheeldown",x,y+12,true) end
			tap(m.mouse,x,y+(i-list.scroll+0.5)*list.fh)
			assert(top()~=m)
			return top()
		end
	end
	error("Missing inventory command")
end

local function choose(d,field,value)
	for i,row in ipairs(d.c_list.list) do
		if row[field]==value then
			d.c_list.sel=i
			d.key:receiveKey(d.key._RETURN,false,false,false,false)
			return
		end
	end
	error("Missing action "..field)
end
local function more(d,obj)
	selectObject(d,obj)
	button(d,d.b_mobile_more)
	choose(top(),"raw_more",true)
	choose(top(),"action","drop")
end
local function locale(lc)
	if lc~="en_US" then
		for _,path in ipairs{"game/engines/default/data/locales/engine/","game/modules/tome/data/locales/"} do
			local file=assert(loadfile(path..lc..".lua"))
			setfenv(file,setmetatable({locale=noop,section=noop,setFlag=noop,forceFontPackage=noop,
				t=function(...) I18N:t(lc,...) end},{__index=_G}))
			file()
		end
	end
	I18N:setLocale(lc)
end
for _,lc in ipairs{"zh_hans","zh_hant","en_US"} do
	locale(lc)
	local ring,helm=item("Ring",15),item("Helm",80)
	a=setup(true,{ring,helm})
	d=openMenu()
	check(d,a,95,"ff8a00")
	assert((d.title_tex.source:find("Encumbrance",1,true)~=nil)==(lc=="en_US"))
	more(d,ring)
	check(d,a,80,"fcff00")
	resize(760,540)
	d:reclampToSafeArea()
	check(d,a,80,"fcff00")
	drop(d,helm)
	resize(640,360)
	d:reclampToSafeArea()
	check(d,a,0,"00ff00")
end

local function keyboard()
	game.key:receiveKey(assert(game.key._i),false,false,false,false)
	return assert(top())
end
local plot,tagged,heavy,free = item("Plot",3),item("Tagged",4),item("Heavy",68),item("Free",0)
plot.plot,tagged.__tagged=true,true
a=setup(true,{plot,tagged,heavy,free})
d=keyboard()
check(d,a,75,"00ff00")
for _,o in ipairs{plot,tagged} do
	selectObject(d,o)
	assert(d.b_mobile_drop.disabled and not d:mobileDropAction())
end
selectObject(d,heavy)
button(d,d.b_mobile_drop)
button(top(),top().uis[3].ui)
check(d,a,75,"00ff00")
a.sleep=true
drop(d,heavy)
a.sleep=nil
check(d,a,75,"00ff00")
assert(a.energyUsed==0)
heavy.on_drop=true
drop(d,heavy)
check(d,a,75,"00ff00")
assert(not game.dropped)
heavy.on_drop=nil
drop(d,free)
assert(game.dropped==free)
check(d,a,75,"00ff00")

-- Delay destruction until the second confirmation, including cancellation.
game.zone.wilderness=true
drop(d,heavy)
assert(top()~=d and a:getEncumbrance()==75)
button(top(),top().uis[2].ui)
check(d,a,75,"00ff00")
drop(d,heavy)
a.max_encumber=22
button(top(),top().uis[3].ui)
check(d,a,7,"00ff00")
assert(d.title_tex.source:find("7/110",1,true))

-- The sheet may inspect an actor other than the currently controlled one.
game.zone.wilderness=false
local one,two=item("One",40),item("Two",20)
local other=actor({one,two})
other.name="Companion"
other.player=nil
local party=methods("modules/tome/class/Party","canControl setPlayer",{Map={setViewerActor=noop}})
game.party.player=a
game.party.members={[a]={control="full"},[other]={control="full"}}
game.party.hasMember=function(self,who) return self.members[who] end
game.party.canControl,game.party.setPlayer=party.canControl,party.setPlayer
game.level.hasEntity=function(_,who) return game.party:hasMember(who)~=nil end
game.level.map.moveViewSurround=noop
game.uiset.hotkeys_display={}
for _,who in ipairs{a,other} do
	who.__CLASSNAME="mod.class.Player"
	who.enoughEnergy,who.move,who.sortHotkeys=noop,noop,noop
end
game.real_starttime=os.time()
game.calendar={DAY=100,getDayOfYear=function() return 1 end,getMonthName=function() return "Allure" end}
game.level.map.seens=function() return true end
other.x,other.y=3,4
setmetatable(game.level.map,{__call=function() return other end})
a.canSee=function() return true end
package.loaded["engine.Map"].ACTOR=1
package.loaded["mod.class.interface.TooltipsData"]={}
mod.class.interface=mod.class.interface or {}
mod.class.interface.TooltipsData=package.loaded["mod.class.interface.TooltipsData"]
mod.class.Actor={StatusTypes={}}
local Sheet=require "mod.dialogs.CharacterSheet"
Sheet.drawDialog=noop
local inspected=Sheet.new(other)
game:registerDialog(inspected)
assert(inspected:isMobileInspectedActorValid() and not inspected._is_player_mobile)
assert(not inspected.ui_by_ui[inspected.b_show_equipment] or inspected.ui_by_ui[inspected.b_show_equipment].hidden)
inspected:showInventory()
assert(top()==inspected)
-- Even with the generic inventory restriction disabled, inspection is read-only.
local cheat=config.settings.cheat
config.settings.cheat=true
inspected.key.on_input("i")
config.settings.cheat=cheat
assert(top()==inspected and other:getEncumbrance()==60)
game:unregisterDialog(inspected)

assert(game.party:setPlayer(other))
assert(game.player==other and other.player and not a.player)
local controlled=Sheet.new(other)
game:registerDialog(controlled)
assert(controlled._is_player_mobile)
button(controlled,controlled.b_show_equipment)
d=assert(top())
check(d,other,60,"00ff00")
drop(d,one)
check(d,other,20,"00ff00")
more(d,two)
check(d,other,0,"00ff00")
assert(a:getEncumbrance()==7)

-- A directly opened companion inventory keeps the actor name in its title.
game:unregisterDialog(d)
game:unregisterDialog(controlled)
assert(game.party:setPlayer(a))
assert(game.player==a and not other.player)
other.inven[1][1],other.inven[1][2]=item("Pack",40),item("Tool",20)
d=other:showEquipInven(other:getEncumberTitleUpdator(_t"Inventory"),nil,noop)
check(d,other,60,"00ff00")
drop(d,other.inven[1][1])
check(d,other,20,"00ff00")
drop(d,other.inven[1][1])
check(d,other,0,"00ff00")
assert(a:getEncumbrance()==7)

-- Custom titles and selectors remain caller-owned, even on mobile.
local pebble=item("Pebble",1)
a=setup(true,{pebble})
d=Equip.new("Trade goods",a,nil,noop)
game:registerDialog(d)
drop(d,pebble)
assert(d.title_tex.source=="Trade goods" and d.title_fill==0)
local token=item("Token",12)
a=setup(true,{token})
d=Equip.new("Choose a token",a,function(o) return o==token end,noop)
game:registerDialog(d)
selectObject(d,token)
resize(640,360)
d:reclampToSafeArea()
assert(d.selected_obj==token and not d.ui_by_ui[d.b_mobile_drop] and not d.ui_by_ui[d.b_mobile_more])
assert(d.is_mobile_picker and not d:mobileDropAction() and d.title_tex.source=="Choose a token")
local peer=actor({item("Other",7)})
d=Equip.new("Exchange",a,nil,noop,nil,peer)
game:registerDialog(d)
assert(not d:mobileDropAction() and a:getEncumbrance()==12 and peer:getEncumbrance()==7)

-- Keep a nonzero scroll offset and a live stack selected across a split.
local many={}
for i=1,32 do many[i]=item(("Ball %02d"):format(i),1) end
local bundle=item("Bundle",2,3)
many[#many+1]=bundle
a=setup(true,many)
d=keyboard()
local list=d.c_inven.c_inven
selectObject(d,bundle)
list.scrollbar.pos=math.min(50,list.scrollbar.max)
local old=list.scrollbar.pos
assert(old>0)
button(d,d.b_mobile_drop)
local pressedFocus=d:getFocus()
local quantity=top()
quantity:setQuantity(1)
button(quantity,quantity.b_ok)
assert(pressedFocus==d:getFocus())
check(d,a,36,"00ff00")
assert(list.scrollbar.pos==old and d.selected_obj==bundle)
local function checkStable(d,a)
	local tex,focus=d.title_tex,d:getFocus()
	local scans=0
	local get=a.getEncumbrance
	a.getEncumbrance=function(self) scans=scans+1 return get(self) end
	for i=1,60 do
		d:display(1)
		d:toScreen(d.display_x,d.display_y,1)
	end
	assert(scans==0 and tex==d.title_tex and focus==d:getFocus())
	a.getEncumbrance=get
end
checkStable(d,a)
resize(640,360)
d:reclampToSafeArea()
list=d.c_inven.c_inven
assert(list.scrollbar.pos==old and list.list[list.sel].object==bundle and d.selected_obj==bundle)
assert(d:getFocus()==d.b_mobile_drop)
check(d,a,36,"00ff00")
checkStable(d,a)
-- The level transition bag has its own title and excludes chest objects.
local InventoryUI=require "engine.ui.Inventory"
package.loaded["engine.Tiles"].loadImage=core.display.loadImage
local loadFile=assert(io.open("game/modules/tome/load.lua"))
local tabs=assert(loadFile:read("*a"):match("InventoryUI%.default_tabslist = function%(self%).-\nend"))
loadFile:close()
setfenv(assert(loadstring(tabs,"@game/modules/tome/load.lua")),setmetatable({
	InventoryUI=InventoryUI,UIBase=require "engine.ui.Base",
},{__index=_G}))()
local gem,blade=item("Gem",40),item("Blade",9)
gem.__transmo=true
a=setup(true,{gem,blade})
a.has_transmo=true
a.transmoFilter=noop
a.transmoGetNumberItems=function() return 1 end
a.transmoGetName=function() return "Chest" end
a.transmoGetWord=function() return "transmute" end
a.transmoHelpPopup=noop
game.changeLevelCheck=function() return true end
local prior=bagButton()
prior.c_inven:switchTab{kind="weapons"}
prior.key:triggerVirtual("EXIT")
Game.changeLevel(game,2)
local recent,recentIndex=InventoryUI._last_tabs,InventoryUI._last_tabs_i
assert(recent[1].kind=="weapons")
d=assert(top())
check(d,a,9,"00ff00","Chest")
local bag=d.c_inven
assert(bag.c_tabs and bag.tab_filter(gem) and not bag.tab_filter(blade))
assert(#bag.c_inven.list==1 and bag.c_inven.list[1].object==gem)
resize(640,360)
d:reclampToSafeArea()
bag=d.c_inven
assert(bag.dont_update_last_tabs and bag.tab_filter(gem) and not bag.tab_filter(blade))
local function cursorKind(bag)
	local tabs=bag.c_tabs
	return tabs.dlist[tabs.sel_j][tabs.sel_i].data.kind
end
assert(cursorKind(bag)=="transmo","Wrong keyboard category after reflow")
d:setFocus(bag)
d.key:receiveKey(assert(d.key._TAB),false,false,false,false)
assert(cursorKind(bag)=="all" and bag._all_tabs_selected)
assert(InventoryUI._last_tabs==recent and InventoryUI._last_tabs_i==recentIndex)
bag:switchTab{kind="transmo"}
assert(#bag.c_inven.list==1 and bag.c_inven.list[1].object==gem)
drop(d,gem)
check(d,a,9,"00ff00","Chest")
assert(#bag.c_inven.list==0 and a.inven[1][1]==blade)
bag:switchTab{kind="all"}
assert(bag._all_tabs_selected and bag.tab_filter(blade))
assert(#bag.c_inven.list==1 and bag.c_inven.list[1].object==blade)
check(d,a,9,"00ff00","Chest")
more(d,blade)
check(d,a,0,"00ff00","Chest")
assert(InventoryUI._last_tabs==recent and InventoryUI._last_tabs_i==recentIndex)
a=setup(true,{})
local normal=bagButton()
assert(cursorKind(normal.c_inven)=="weapons")
normal.c_inven:switchTab{kind="all"}
normal.key:triggerVirtual("EXIT")

-- Reflow a live bag and hit the actual rows and action bar through TouchManager.
local function tapRow(d,obj)
	local bag=d.c_inven
	local list=bag.c_inven
	local u=d.ui_by_ui[bag]
	for y=1,list.h-1 do
		local _,row=list:rowAtY(y)
		if row and row.object==obj then
			tap(d.mouse,d.display_x+u.x+12,d.display_y+u.y+list.mouse.delegate_offset_y+y+4)
			assert(d.selected_obj==obj and top()==d)
			return
		end
	end
	error("No visible row")
end
stone,iron=item("Stone",15),item("Iron",95)
a=setup(true,{stone,iron})
d=bagButton()
local zones,exitBinding=#d.mouse.areas,d.key.virtuals.EXIT
tapRow(d,stone)
resize(640,360)
d:reclampToSafeArea()
check(d,a,110,"ff0000")
button(d,d.b_mobile_drop)
assert(top()~=d,"Drop tap did not open confirmation after shrinking")
button(top(),top().uis[3].ui)
check(d,a,110,"ff0000")

local function checkLayout(d)
	local bar=d.ui_by_ui[d.b_mobile_drop].y
	local resolve=d.mouse:getZone("dialog_body").touch_resolver
	for _,u in ipairs(d.uis) do
		local b=u.ui
		if not u.hidden and u.bottom==0 then
			assert(u.y==bar and u.y+b.h<=d.h)
			for _,dx in ipairs{1,b.w-1} do
				for _,dy in ipairs{1,b.h-1} do
					local hit=resolve(d.display_x+u.x+dx,d.display_y+u.y+dy)
					assert(hit and hit.widget==b,"Action corner intercepted")
				end
			end
		elseif not u.hidden then
			assert(u.y+b.h<bar,"Content crosses the action bar")
		end
	end
	local bag=d.c_inven
	local u=d.ui_by_ui[bag]
	local list=bag.c_inven
	assert(list.mouse.delegate_offset_y+list.h<=bag.h)
	if not u.hidden then
		local hit=resolve(d.display_x+u.x+12,d.display_y+u.y+bag.h-2)
		assert(hit and hit.widget==list)
	end
	assert(#d.mouse.areas==zones and d.key.virtuals.EXIT==exitBinding)
end
checkLayout(d)
assert(d.selected_obj==stone and a.energyUsed==0)
local corner=d.ui_by_ui[d.b_mobile_drop]
tap(d.mouse,d.display_x+corner.x+1,d.display_y+corner.y+1)
assert(top()~=d)
button(top(),top().uis[2].ui)
check(d,a,95,"ff8a00")
tapRow(d,iron)
button(d,d.b_mobile_more)
assert(top()~=d)
top().key:triggerVirtual("EXIT")
assert(top()==d and a.energyUsed==1)
button(d,d.b_mobile_compare)
assert(not d.mobile_compare)
local scale=core.display.getDisplayScale
core.display.getDisplayScale=function() return 1.5 end
d:reclampToSafeArea()
assert(not d._mobile_three_pane)
checkLayout(d)
core.display.getDisplayScale=function() return 2 end
d:reclampToSafeArea()
checkLayout(d)
button(d,d.c_equip_view_tab)
assert(d.mobile_equip_view_mode=="equipped")
resize(1280,720)
d:reclampToSafeArea()
assert(d._mobile_three_pane and d.mobile_equip_view_mode=="equipped")
checkLayout(d)
button(d,d.c_equip_view_tab)
tapRow(d,iron)
core.display.getDisplayScale=scale
for _,size in ipairs{{800,480},{640,360},{1280,720},{640,360}} do
	resize(unpack(size))
	d:reclampToSafeArea()
	checkLayout(d)
	check(d,a,95,"ff8a00")
	assert(d.selected_obj==iron and not d.mobile_compare and d:getFocus()==d.c_inven)
	local bag=d.c_inven
	d:reclampToSafeArea()
	assert(d.c_inven==bag)
end
local safe=core.display.getSafeArea
local function inset(x)
	core.display.getSafeArea=function() return x,8,590,336,x,8,50-x,16,x,8,590,336 end
	d:reclampToSafeArea()
	assert(d.display_x>=x and d.display_x+d.w<=x+590)
	checkLayout(d)
	check(d,a,95,"ff8a00")
end
local discarded=setmetatable({d.c_inven,d.c_desc,d.c_doll,d.b_mobile_drop,d.title_tex},{__mode="v"})
inset(12)
collectgarbage("collect")
collectgarbage("collect")
assert(not next(discarded),"Old inventory layout still referenced")
local shifted=d.c_inven
inset(38)
assert(shifted==d.c_inven)
core.display.getSafeArea=safe
d:reclampToSafeArea()
button(d,d.b_mobile_drop)
button(top(),top().uis[2].ui)
check(d,a,0,"00ff00")
assert(a.energyUsed==2 and #a.inven[1]==0)
button(d,d.b_mobile_close)
assert(not top())

-- Rebuilding a view must not transfer a pending selection to a replacement.
local worn=item("Worn",3)
a=setup(true,{stone})
a.inven[2][1]=worn
d=bagButton()
zones,exitBinding=#d.mouse.areas,d.key.virtuals.EXIT
tapRow(d,stone)
a.inven[1][1]=iron
resize(640,360)
d:reclampToSafeArea()
assert(not d.selected_obj and d.b_mobile_drop.disabled and not d:mobileDropAction())
check(d,a,98,"ff8a00")
d:setMobileEquipViewMode("doll")
d.c_doll:setInnerFocus(1)
assert(d.selected_obj==worn and d.selected_worn)
core.display.getDisplayScale=function() return 1.5 end
d:reclampToSafeArea()
assert(d.mobile_equip_view_mode=="doll" and d:getFocus()==d.c_doll)
assert(d.selected_obj==worn and d.c_doll:getItem()==worn)
checkLayout(d)
core.display.getDisplayScale=scale
d:reclampToSafeArea()
assert(d:getFocus()==d.c_doll and d.selected_obj==worn and d.selected_worn)
assert(a.energyUsed==0 and a.inven[1][1]==iron)
d.key:triggerVirtual("EXIT")
assert(not top())

-- Keep a previously visible row in view when the available height drops.
a=setup(true,many)
d=bagButton()
zones,exitBinding=#d.mouse.areas,d.key.virtuals.EXIT
list=d.c_inven.c_inven
local _,last=list:rowAtY(list.h-40)
local visible=assert(last.object)
tapRow(d,visible)
resize(640,360)
d:reclampToSafeArea()
assert(d.selected_obj==visible)
tapRow(d,visible)
checkLayout(d)

-- Resize the entire dialog stack while the category chooser has focus.
local safeChange=methods("engines/default/engine/Game","onSafeAreaChange").onSafeAreaChange
local function reflowStack(w,h)
	resize(w,h)
	safeChange(game)
end
local function categories(d,kind)
	local bag=d.c_inven
	local b=assert(bag.b_mobile_tabs_overflow)
	d:toScreen(d.display_x,d.display_y,1)
	local u=d.ui_by_ui[bag]
	tap(d.mouse,d.display_x+u.x+b.mouse.delegate_offset_x+b.w/2,d.display_y+u.y+b.h/2)
	local popup=top()
	assert(popup~=d and popup.c_list)
	for i,row in ipairs(popup.c_list.list) do
		if row.ov.data.kind==kind then
			popup.c_list.sel=i
			popup.c_list:onSelect()
			return popup
		end
	end
	error("Missing overflow category")
end
local boots,ring=item("Boots",4),item("Ring",3)
a=setup(true,{stone})
a.inven[2].max=2
a.inven[2][1],a.inven[2][2]=boots,ring
a.equipdolls.test.list.MAINHAND[2]={weight=2,x=48,y=180}
d=bagButton()
d:setMobileEquipViewMode("doll")
d.c_doll:setInnerFocus(2)
assert(d.selected_obj==ring and d.selected_worn)
button(d,d.b_mobile_more)
local actions=top()
assert(actions~=d and d:getFocus()==d.b_mobile_more and d.selected_obj==ring)
for _,factor in ipairs{1.5,1,1.5,1} do
	core.display.getDisplayScale=function() return factor end
	reflowStack(640,360)
	if top()==actions then actions.key:triggerVirtual("EXIT") end
	assert(d:getFocus()==d.b_mobile_more and d.selected_obj==ring)
	assert(d.c_doll:getItem()==ring and not d.ui_by_ui[d.c_doll].hidden,"Worn selection hidden")
	assert((not d.ui_by_ui[d.c_inven].hidden)==d._mobile_three_pane)
	check(d,a,22,"00ff00")
end
button(d,d.c_equip_view_tab)
assert(d.mobile_equip_view_mode=="equipped" and d.selected_obj==ring)
core.display.getDisplayScale=function() return 1.5 end
reflowStack(640,360)
assert(d.mobile_equip_view_mode=="equipped" and not d.ui_by_ui[d.c_equipped_list].hidden)
assert(d.c_equipped_list.list[d.c_equipped_list.sel].object==ring and d.selected_obj==ring)
core.display.getDisplayScale=scale

local quest,plain=item("Quest",11),item("Plain",5)
quest.quest=true
a=setup(true,{quest,plain})
d=bagButton()
core.display.getDisplayScale=function() return 2 end
reflowStack(640,360)
tapRow(d,plain)
local popup=categories(d,"quests")
local detached,oldList=d.c_inven,popup.c_list
core.display.getDisplayScale=scale
reflowStack(1280,720)
assert(top()==popup and popup.c_list~=oldList and detached~=d.c_inven)
assert(popup.c_list.list[popup.c_list.sel].ov.data.kind=="quests")
popup.key:receiveKey(popup.key._RETURN,false,false,false,false)
assert(top()==d and #d.c_inven.c_inven.list==1,"Choice missed the live bag")
assert(d.selected_obj==quest and d.cur_item==d.c_inven.c_inven.list[1])
assert(#detached.c_inven.list==2)
check(d,a,16,"00ff00")

assert(cursorKind(d.c_inven)=="quests")
local function narrowBag()
	core.display.getDisplayScale=function() return 2 end
	reflowStack(640,360)
end
narrowBag()
assert(d.selected_obj==quest and d.c_inven:getMobileOverflowActiveCount()==1)
local row=d.c_inven.c_tabs.dlist[1]
assert(row[d.c_inven.c_tabs.sel_i+1].data.kind=="all")
popup=categories(d,"misc")
core.display.getDisplayScale=scale
reflowStack(960,540)
button(popup,popup.uis[#popup.uis].ui)
assert(top()==d and d.selected_obj==quest and cursorKind(d.c_inven)=="quests")
assert(d.cur_item==d.c_inven.c_inven.list[1] and #d.c_inven.c_inven.list==1)
check(d,a,16,"00ff00")

-- The requested category can still be in overflow after several reflows.
narrowBag()
popup=categories(d,"misc")
reflowStack(800,480)
reflowStack(640,360)
assert(top()==popup)
popup.key:receiveKey(popup.key._RETURN,false,false,false,false)
assert(top()==d and d.c_inven:getMobileOverflowActiveCount()==1)
assert(d.selected_obj==plain and d.cur_item==d.c_inven.c_inven.list[1])
assert(#d.c_inven.c_inven.list==1 and a.energyUsed==0)
button(d,d.b_mobile_drop)
local confirm=top()
assert(confirm~=d)
core.display.getDisplayScale=scale
reflowStack(1280,720)
assert(top()==confirm and cursorKind(d.c_inven)=="misc")
button(confirm,confirm.uis[2].ui)
check(d,a,11,"00ff00")
assert(#a.inven[1]==1 and a.inven[1][1]==quest and a.energyUsed==1)
assert(#d.c_inven.c_inven.list==0 and not d.selected_obj and d.b_mobile_drop.disabled)
d.c_inven:switchTab{kind="all"}
narrowBag()
tapRow(d,quest)
popup=categories(d,"misc")
core.display.getDisplayScale=scale
reflowStack(1280,720)
popup.key:receiveKey(popup.key._RETURN,false,false,false,false)
assert(top()==d and cursorKind(d.c_inven)=="misc" and #d.c_inven.c_inven.list==0)
assert(not d.selected_obj and d.b_mobile_drop.disabled and not d:mobileDropAction())
check(d,a,11,"00ff00")
d.c_inven:switchTab{kind="all"}

local desk=item("Desktop",12)
a=setup(false,{desk})
d=keyboard()
assert(not d.is_mobile and type(d.title)=="string")
check(d,a,12,"00ff00")
d:use({object=desk,inven=1,item=1},"left","button")
top():use({action="drop"})
check(d,a,0,"00ff00")
print("Batch 151 live inventory encumbrance passed")
