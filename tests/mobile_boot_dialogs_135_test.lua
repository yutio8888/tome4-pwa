-- Exercise the boot dialogs using production widgets, Mouse and TouchManager.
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
local New = require "boot.dialogs.NewGame"
local Module = require "engine.Module"
local latest = {}
package.loaded["mod.dialogs.LoadGame"] = {findLatestCompatibleSave=function() return latest end}
local count, incompatible, launched = 20, true
function Module:listModules()
	local result = {}
	for i=1,count do
		local versions = {}
		for j=1,2 do
			versions[j] = {name="Module "..i, long_name=("Long module name 模块说明 "):rep(5)..i,
				version={123,45,3-j}, description=("Details 说明 "..i.."\n"):rep(90).."END",
				no_get_name=true, incompatible=incompatible or i%2 == 0}
		end
		result[i] = {versions=versions}
	end
	return result
end
function Module:instanciate(mod, name, new, load)
	assert(name=="player" and new and load==false and not launched)
	launched = mod
end

local now = 1000
local function tap(d, w, y, blank)
	local u = assert(d.ui_by_ui[w])
	local x = d.display_x + u.x + math.floor(w.w/2)
	y = d.display_y + u.y + math.floor(y or w.h/2)
	local hit = d.mouse:getZone("dialog_body").touch_resolver(x,y)
	if blank then assert(not hit or hit.widget ~= w) else assert(hit.widget == w) end
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse, 1, x,y,0,0,0,true,false,1,now+50)
	now = now + 500
end

local function drag(d, w, distance)
	local u = d.ui_by_ui[w]
	local x,y = d.display_x+u.x+30, d.display_y+u.y+w.h-4
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x,y,0,0,1,false,false,1,now)
	Touch:onTouchMotion(d.mouse, 1, x,y-distance,0,-distance,1,1,now+50)
	Touch:onTouch(d.mouse, 1, x,y-distance,0,0,0,true,false,1,now+300)
	now = now + 500
end

local function layout(d, first)
	local w,h = d.w,d.h
	d:reclampToSafeArea()
	if first then assert(w == d.w and h == d.h) end
	local safe = util.getHudSafeArea()
	assert(d.display_x >= safe.x and d.display_x+d.w <= safe.x+safe.w)
	assert(d.display_y >= safe.y and d.display_y+d.h <= safe.y+safe.h)
	for i,u in ipairs(d.uis) do
		if not u.absolute then
			assert(u.x >= d.ix and u.y >= d.iy and u.x+u.ui.w <= d.ix+d.iw and u.y+u.ui.h <= d.iy+d.ih)
			assert(u.ui.w > 0 and u.ui.h > 0)
			for j=1,i-1 do
				local v=d.uis[j]
				assert(u.x >= v.x+v.ui.w or v.x >= u.x+u.ui.w or u.y >= v.y+v.ui.h or v.y >= u.y+u.ui.h)
			end
		end
	end
	d:toScreen(d.display_x,d.display_y,1)
end

local function menu(m,first)
	layout(m, first)
	assert(#m.list==7 and m.list[1].is_continue and not m.c_news_btn and not m.c_profile_btn)
	local l=m.c_list
	assert(l.max_display*l.fh==l.h and l.fh >= util.dp(44))
	local used
	for i,item in ipairs(m.list) do item.fct=function() used=i end end
	l:touchScroll(10000)
	for i=1,7 do
		if i>l.max_display then
			drag(m,l,l.fh)
			assert(used==i-1)
		end
		tap(m,l,(i-l.scroll+0.5)*l.fh)
		assert(used==i)
	end
end

local function exercise(w,h,scale,font)
	reset(w,h,scale,true,"en_US",font)
	core.display.getSafeArea=function()
		return 32,8,game.w-48,game.h-20,32,8,16,12,32,8,game.w-48,game.h-20
	end
	config.settings.mobile_edge_mode=font==100 and "safe" or "cutout"
	count,incompatible,latest=20,true,{}
	local m=Main.new()
	game:registerDialog(m)
	menu(m,true)
	local d=New.new()
	game:registerDialog(d)
	layout(d,true)
	if w==2400 then
		resize(800,480)
		layout(d)
	end
	local l,desc=d.c_list,d.c_desc
	assert(desc.cur_item==d.list[1])
	tap(d,l,l.fh/2)
	assert(not launched)
	l:touchScroll(-10000)
	assert(l.scroll+l.max_display-1==count)
	for i=1,2 do tap(d,l,l.h-l.fh/2) end
	assert(not launched and desc.cur_item==d.list[count])
	local text=desc.cur_item.details:toString()
	assert(text:find("123.45.2",1,true) and text:find("not compatible") and text:find("END"))
	drag(d,desc,48)
	assert(desc.scrollbar.pos==48)
	desc.mouse.areas[1].touch_scroll(-10000)
	assert(desc.scrollbar.pos==desc.max_h-desc.h and desc.scrollbar.pos>0)
	tap(d,d.c_start)
	assert(launched==d.list[count].mod)
	launched=nil
	tap(d,d.c_switch)
	assert(#d.list==40 and desc.cur_item==d.list[1] and l.scroll==1 and desc.scrollbar.pos==0)
	tap(d,d.c_compat)
	assert(#d.list==0 and d.c_start.disabled and desc.cur_item==0 and desc.scrollbar.max==0)
	assert(not l.prevclick_item and l.scroll==1)
	tap(d,l,10,true)
	tap(d,d.c_start)
	assert(not launched)
	count,incompatible=1,false
	tap(d,d.c_switch)
	assert(#d.list==1 and not launched and not d.c_start.disabled)
	tap(d,l,l.fh+4,true)
	l.key:triggerVirtual("ACCEPT")
	assert(launched==d.list[1].mod)
	launched=nil
	d.key:triggerVirtual("EXIT")
	assert(not game:hasDialog(d))
	menu(m)
	latest=nil
	m:refreshContinueEntry(false)
	assert(#m.list==6)
	game:unregisterDialog(m)
	local single=New.new()
	game:registerDialog(single)
	assert(not game:hasDialog(single) and launched==single.list[1].mod)
	launched=nil
	print("PASS",w,h,scale,font)
end
for _,font in ipairs{100,150} do
	exercise(800,480,1.5,font)
	exercise(960,540,2,font)
	exercise(1280,720,2.5,font)
	exercise(2400,1080,2.625,font)
end
reset(1920,1080,1,false)
count=2
local d=New.new()
assert(not d.c_start and d.list[1].zone and not d.c_list.click_select)
game:registerDialog(d)
d:toScreen(d.display_x,d.display_y,1)
local l=d.c_list
local x=d.display_x+d.ui_by_ui[l].x+20
local y=d.display_y+d.ui_by_ui[l].y+l.max_h_columns+math.floor(1.5*l.row_height)
d.mouse:receiveMouseMotion("none",x,y,0,0)
d:toScreen(d.display_x,d.display_y,1)
d.mouse:receiveMouse("left",x,y,false)
d.mouse:receiveMouse("left",x,y,true)
assert(launched==d.list[2])
print("PASS desktop")

local function shrink(picker)
	reset(2400,1080,2.625,true,"en_US",150)
	count,latest,launched=20,{},nil
	local d=picker and New.new() or Main.new()
	game:registerDialog(d)
	layout(d,true)
	local l=d.c_list
	local used
	if not picker then d.list[7].fct=function() used=true end end
	l:select(7)
	assert(l.scroll==1 and l.max_display>=7)
	resize(800,480)
	d:reclampToSafeArea()
	assert(l.scrollbar.pos==l.scroll-1)
	layout(d)
	assert(l.sel==7 and l.scroll+l.max_display-1==7 and l.scrollbar.pos==l.scroll-1)
	l.key:triggerVirtual("ACCEPT")
	if picker then assert(launched==d.list[7].mod) else assert(used) end
	launched=nil
	l:touchScroll(10000)
	assert(l.scroll==1 and l.max_display<7)
	resize(640,360)
	layout(d)
	assert(l.scroll==1 and l.scrollbar.pos==0 and l.h>=l.fh)
	if picker then
		tap(d,l,l.fh/2)
		tap(d,d.c_start)
		assert(launched==d.list[1].mod)
		tap(d,d.c_switch)
		assert(#d.list==40)
		tap(d,d.c_compat)
		assert(#d.list==20)
	end
end
shrink(false)
shrink(true)
print("PASS selection visibility and compact filters")

-- Only the production checkNew path is needed; no character or save is created.
for _,name in ipairs{"engine.NameGenerator","engine.NameGenerator2","engine.Savefile","engine.Tiles",
	"engine.CharacterVaultSave","mod.class.Object","mod.dialogs.OptionTree","engine.Entity"} do
	package.loaded[name]=package.loaded[name] or {}
end
require("engine.Birther").birth_descriptor_def.subclass={}
local Birther=require "mod.dialogs.Birther"

local function clickButton(d,label)
	d:reclampToSafeArea()
	d:toScreen(d.display_x,d.display_y,1)
	for _,u in ipairs(d.uis) do
		if u.ui.text==label then
			if util.isMobileUI() then return tap(d,u.ui) end
			local x=d.display_x+u.x+math.floor(u.ui.w/2)
			local y=d.display_y+u.y+math.floor(u.ui.h/2)
			d.mouse:receiveMouseMotion("none",x,y,0,0)
			d.mouse:receiveMouse("left",x,y,false)
			d.mouse:receiveMouse("left",x,y,true)
			return
		end
	end
	error("Missing button "..label)
end

local function answer(choice,conflict)
	local popup=game.dialogs[#game.dialogs]
	assert(popup.title==(conflict and "Antimagic Magic combo" or "Overwrite character?"))
	assert(popup:getFocus().text=="No")
	if choice=="EXIT" then popup.key:triggerVirtual("EXIT")
	else clickButton(popup,conflict and choice=="Yes" and "Yes I'm sure" or choice) end
	assert(not game:hasDialog(popup))
end

local function confirmations(mobile)
	reset(960,540,mobile and 2 or 1,mobile)
	count,launched=2,nil
	local picker=New.new()
	game:registerDialog(picker)
	local mod=mobile and picker.list[1].mod or picker.list[1]
	mod.short_name,mod.no_get_name="sample",false
	local name="Test Hero!"
	function Module:instanciate(selected,text,new,load)
		assert(selected==mod and text==name and new and load==nil and not launched)
		launched=selected
	end
	for _,choice in ipairs{"EXIT","No","Yes","unused"} do
		local checked=false
		fs.exists=function(path)
			assert(path=="/sample/save/Test_Hero_/game.teag")
			checked=true
			return choice~="unused"
		end
		if mobile then tap(picker,picker.c_start) else picker.c_list.key:triggerVirtual("ACCEPT") end
		local prompt=game.dialogs[#game.dialogs]
		assert(prompt:isClassName("engine.dialogs.GetText"))
		prompt:setText(name)
		clickButton(prompt,"Accept")
		assert(checked and not game:hasDialog(prompt))
		if choice~="unused" then
			assert(not launched)
			answer(choice)
		end
		assert((launched==mod)==(choice=="Yes" or choice=="unused"))
		assert(#game.dialogs==1)
		launched=nil
	end
	game:unregisterDialog(picker)
	for _,conflict in ipairs{false,true} do
		local birth={c_name={text=name}, descriptors={}, actor={getTalentTypeFrom=function() return {is_spell=true} end}}
		if conflict then birth.descriptors={{copy={forbid_arcane=true},talents_types={spell=true}}} end
		for _,choice in ipairs{"EXIT","No","Yes"} do
			local checks,calls=0,0
			fs.exists=function(path)
				assert(path=="/save/Test_Hero_/game.teag")
				checks=checks+1
				return not conflict
			end
			Birther.checkNew(birth,function() calls=calls+1 end)
			assert(calls==0)
			answer(choice,conflict)
			assert(checks==((not conflict or choice=="Yes") and 1 or 0))
			assert(calls==(choice=="Yes" and 1 or 0) and #game.dialogs==0)
		end
	end
	print("PASS named modules and confirmations",mobile and "mobile" or "desktop")
end
confirmations(true)
confirmations(false)
