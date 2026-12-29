-- Real dialog, widget and input code with the headless display fixture.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
package.path = "game/engines/default/modules/?.lua;" .. package.path
package.loaded["engine.Shader"] = {default={}}
package.loaded["engine.Tiles"] = {loadImage=function() return core.display.newSurface(128,128) end}
package.loaded["engine.Map"] = {zdepth=4}
local Base = require "engine.ui.Base"
Base.ui_conf.achievement = {frame_ox1=-16, frame_ox2=16, frame_oy1=-16, frame_oy2=16}
package.loaded["engine.FontPackage"].getFont = function() return "fixture", Base.font._h end
local Touch = require "engine.TouchManager"
local List = require "engine.ui.List"
local Graphic = require "mod.dialogs.GraphicMode"
local Send = require "mod.dialogs.PartySendItem"
local New = require "boot.dialogs.NewGame"
local Achievement = require "engine.dialogs.Achievement"
local Module = require "engine.Module"
local Ingredients = require "mod.dialogs.ShowIngredients"
package.loaded["mod.class.uiset.Minimalist"] = {}
package.loaded["engine.HotkeysIconsDisplay"] = {}
local Mobile = require "mod.class.uiset.Mobile"
local I18N = require "engine.I18N"

local function read(file)
	local f = assert(io.open(file))
	local s = f:read("*a")
	f:close()
	return s
end
local init = read("game/modules/tome/init.lua")
local tome = {name="T.o.M.E", version={1,7,6}, long_name=assert(init:match('long_name = "(.-)"')),
	description=assert(init:match('description = %[%[\n(.-)%]%]'))}
local other = {name="Example", version={1,0,0}, long_name="Example", description=("Other details\n"):rep(90)}
function Module:listModules() return {{versions={tome}},{versions={other}}} end

local function open(d)
	Touch:cancelAll("dialog_change")
	game:registerDialog(d)
	d:reclampToSafeArea()
	d:toScreen(d.display_x,d.display_y,1)
	return d
end
local now = 1000
local function tap(d,w,y,blank)
	local u = assert(d.ui_by_ui[w])
	local x = d.display_x + u.x + math.floor(w.w/2)
	y = d.display_y + u.y + math.floor(y or w.h/2)
	local hit = d.mouse:getZone("dialog_body").touch_resolver(x,y)
	if blank then assert(not hit.widget) else assert(hit.widget == w) end
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+40)
	now = now+500
end
local function atEnd(t)
	assert(t.h >= t.font_h and t.h % t.font_h == 0 and t.h == t.dest_area.h)
	assert(t.scrollbar.max > 0 and t.scrollbar.pos == t.scrollbar.max)
	assert(t.scrollbar.pos+t.h == (t.max_h or t.max_display))
	assert(t.scrollbar.pos % t.font_h == 0)
end
local function start(screen,lc)
	reset(screen[1],screen[2],screen[3],true,lc,100)
	config.settings.mobile_edge_mode="cutout"
	core.display.getSafeArea=function()
		return 48,12,game.w-66,game.h-32,48,12,18,20,48,12,game.w-66,game.h-32
	end
	I18N:setLocale(lc)
end
local function reading(screen,lc)
	start(screen,lc)
	local d=open(New.new())
	local t=d.c_desc
	assert(t.cur_item==d.list[1] and t.scrollbar.pos==0)
	assert(t.cur_item.details:toString():find(_t(tome.long_name),1,true))
	tap(d,d.c_list,1.5*d.c_list.fh)
	assert(t.cur_item==d.list[2])
	t:touchScroll(-100000)
	atEnd(t)
	resize(800,480)
	d:reclampToSafeArea()
	assert(t.cur_item==d.list[2] and d.c_list.sel==2)
	atEnd(t)
	tap(d,d.c_list,d.c_list.fh/2)
	assert(t.scrollbar.pos==0)
	d.key:triggerVirtual("EXIT")
	start(screen,lc)
	d=open(Achievement.new("Achievement",{name="Last Instant",desc=_t(tome.description):rep(4)}))
	t=d.uis[3].ui
	assert(t.scrollbar.pos==0)
	t:touchScroll(-100000)
	atEnd(t)
	resize(800,480)
	d:reclampToSafeArea()
	atEnd(d.uis[3].ui)
	tap(d,d.uis[4].ui)
	assert(not game:hasDialog(d))
end

-- Inspect both the mobile fill and the skin fallback, including stale fades.
local function checkHighlight(l, index)
	local original, quad = List.drawFrame, core.display.drawQuad
	local expectedY = index and (index-l.scroll)*l.fh
	for _, fallback in ipairs{false,true} do
		local fills, frames = 0, 0
		List.drawFrame = function(self,frame,x,y,...)
			if frame == self.frame_sel or frame == self.frame_usel then
				assert(fallback and y == expectedY and select("#",...) == 0)
				frames = frames+1
			end
			return original(self,frame,x,y,...)
		end
		core.display.drawQuad = function(x,y,w,h,r,g,b,a)
			assert(index, "unexpected recipient highlight or fade")
			assert(y >= expectedY and y+h <= expectedY+l.fh)
			if w == l.w and h == l.fh then
				assert(x == 0 and y == expectedY and a == 255)
				fills = fills+1
			end
		end
		if fallback then core.display.drawQuad = nil end
		l:display(0,0,1)
		List.drawFrame, core.display.drawQuad = original, quad
		assert(fills == (index and not fallback and 1 or 0))
		assert(frames == (index and fallback and 1 or 0))
	end
end

local function nativeWrapping()
	local Text = require "mod.dialogs.MobileDialogText"
	local original = core.display.getBreakTextAllCharacter
	local text = "#GOLD#".._t(tome.long_name):gsub("%s",""):rep(8).."#LAST#"
	core.display.getBreakTextAllCharacter = function() return true end
	assert(Text.wrapWords({size=function() error("unexpected measurement") end},text,48)==text)
	core.display.getBreakTextAllCharacter = function() return false end
	local wrapped = Text.wrapWords(Base.font,text,48)
	assert(wrapped:find("\n") and wrapped:gsub("\n","")==text)
	core.display.getBreakTextAllCharacter = original
end

local function menus(screen,lc)
	start(screen,lc)
	config.settings.tome = {gfx={tiles="shockbolt",size="64"}}
	local d=open(Graphic.new())
	local l=d.c_list
	assert(l.max_display==2 and not l.scrollbar and l.h==2*l.fh and l.fh>=44)
	assert(d.uis[4].hidden and d.ih-l.h-d.uis[2].ui.h<=12)
	tap(d,l,l.h+3,true)
	tap(d,l,l.h-5)
	assert(d.cur_sel=="main" and l.sel==2)
	tap(d,d.uis[2].ui)
	assert(d.cur_sel=="size" and l.max==5)
	resize(800,480)
	d:reclampToSafeArea()
	l:touchScroll(-100000)
	tap(d,l,l.h-4)
	assert(l.sel==5 and l.scroll+l.max_display==6)
	tap(d,d.uis[3].ui)
	assert(d.cur_sel=="main" and l.sel==1 and not l.scrollbar)
	tap(d,d.uis[3].ui)
	assert(not game:hasDialog(d))

	local pack = Graphic.tiles_packs.shockbolt
	local name = pack.name
	pack.name = "#GOLD#"..(lc == "en_US" and "VeryWideTile" or _t(tome.long_name):gsub("%s","")):rep(36).."END#LAST#"
	d=open(Graphic.new())
	local label=d.uis[4].ui
	assert(not d.uis[4].hidden and label.text:gsub("\n",""):find("END"))
	assert(label.text:gsub("\n","")==d.list[1].name)
	assert(label.text:find("#GOLD#",1,true) and label.text:find("#LAST#",1,true))
	for word in label.text:gmatch("%S+") do
		assert(label.font:size(word.." ") <= label.w-label.scrollbar.w)
		assert(not word:find("^[\128-\191]"))
	end
	label:touchScroll(-100000)
	atEnd(label)
	tap(d,d.c_list,d.c_list.h-3)
	assert(d.uis[4].hidden)
	tap(d,d.uis[3].ui)
	pack.name = name

	start(screen,lc)
	local actors={}
	for i=1,2 do
		actors[i]={name="Guardian "..i,getInven=function() return {} end,
			attr=function(_,key) return i==2 and key=="sleep" end,
			canAddToInven=function() return i==1 end}
	end
	actors[3]={name="Guardian 3 "..("Long"):rep(16),getInven=actors[2].getInven,
		attr=actors[2].attr,canAddToInven=actors[2].canAddToInven}
	game.party={m_list=actors}
	d=open(Send.new({}, {getName=function() return "Stone" end},1,1))
	l=d.c_list
	local t,b=d.c_desc,d.c_confirm
	local warning = d.list[2]
	assert(warning.label:find("#YELLOW#",1,true) and warning.label:find("#LAST#",1,true))
	assert(warning.label:find("Guardian 2",1,true))
	assert(l.font:size(warning.label)<=l.w-l.frame_sel.b4.w-l.frame_sel.b6.w)
	checkHighlight(l,nil)
	assert(b.disabled and not l.scrollbar and t.scrollbar.max==0)
	assert(t.text:find(_t"Tap a recipient, then confirm.",1,true) and not t.text:find("Guardian"))
	assert(t.text:find(_t"Item",1,true) and t.text:find("Stone"))
	tap(d,b)
	assert(game:hasDialog(d) and b.disabled)
	tap(d,l,l.h-2)
	checkHighlight(l,3)
	assert(d.list[3].label:find("#YELLOW#!#LAST# Guardian 3",1,true))
	assert(b.disabled and t.text:gsub("\n",""):find(actors[3].name,1,true))
	tap(d,l,1.5*l.fh)
	checkHighlight(l,2)
	assert(b.disabled and t.text:find("Guardian 2") and t.text:find(d.list[2].warning,1,true))
	tap(d,l,l.fh/2)
	assert(not b.disabled and not t.text:find("a%)") and t.text:find("Guardian 1"))
	assert(t.text:find(_t"Recipient",1,true))
	checkHighlight(l,1)
	resize(800,480)
	d:reclampToSafeArea()
	checkHighlight(l,1)
	-- Change the actor in place without moving the cursor or firing on_select.
	local uses, builds = 0, 0
	function d:use() uses = uses+1 end
	local generate = t.generate
	function t:generate(...)
		builds = builds+1
		return generate(self,...)
	end
	local function frame() d:toScreen(d.display_x,d.display_y,1) end
	local function cleared()
		assert(l.sel == 1 and not l.prevclick and not l.prevclick_item and b.disabled)
		assert(t.text:find(_t"Tap a recipient, then confirm.",1,true) and not t.text:find("Guardian"))
		assert(t.text:find("Stone") and t.scrollbar.pos == 0)
		checkHighlight(l,nil)
		tap(d,b)
		l.key:triggerVirtual("ACCEPT")
		assert(uses == 0 and b.disabled and game:hasDialog(d))
		d.list[1].actor = actors[1]
		frame()
		assert(b.disabled and not t.text:find("Guardian"))
		-- Restoring the actor must not silently rearm the old confirmation.
		l.key:triggerVirtual("ACCEPT")
		assert(uses == 0 and not b.disabled and t.text:find("Guardian 1"))
		checkHighlight(l,1)
	end
	frame()
	assert(builds == 0)
	d.list[1].actor = actors[2]
	resize(800,440)
	d:reclampToSafeArea()
	cleared()
	resize(800,480)
	d:reclampToSafeArea()
	tap(d,l,l.fh/2)
	assert(l.prevclick_item == d.list[1] and not b.disabled)
	local before = builds
	d.list[1].actor = actors[2]
	frame()
	assert(builds == before+1)
	frame()
	assert(builds == before+1)
	cleared()
	d.list[1].actor = actors[2]
	checkHighlight(l,nil)
	d.list[2].actor = actors[3]
	l:select(2)
	assert(b.disabled and l.list[1].focus_decay)
	checkHighlight(l,nil)
	resize(800,440)
	d:reclampToSafeArea()
	checkHighlight(l,nil)
	d.list[1].actor, d.list[2].actor = actors[1], actors[2]
	checkHighlight(l,nil)
	l.key:triggerVirtual("MOVE_UP")
	checkHighlight(l,1)
	l.key:triggerVirtual("MOVE_DOWN")
	checkHighlight(l,2)
	tap(d,l,l.fh/2)
	assert(not b.disabled)
	checkHighlight(l,1)
	d.key:triggerVirtual("EXIT")
	assert(d.done and not game:hasDialog(d))
	checkHighlight(l,nil)
end

local function help(screen,lc)
	start(screen,lc)
	local d=Mobile:openTouchHelp()
	local t=d.c_help_text
	assert(t.scrollbar.pos==0 and t.h%t.font_h==0)
	assert(d.ui_by_ui[t].y+t.h<d.ui_by_ui[d.b_close].y)
	t:touchScroll(-100000)
	if t.max_display>t.h then atEnd(t) else assert(t.scrollbar.pos==0) end
	resize(800,440)
	d:reclampToSafeArea()
	if t.max_display<=t.h then d.c_help_text:touchScroll(-100000) end
	atEnd(d.c_help_text)
	tap(d,d.b_close)
	assert(not game:hasDialog(d))
end

local function ingredients(screen,lc)
	start(screen,lc)
	local party={ingredients={91,123456789,-1}}
	local entity={getDisplayString=function() return tstring{{"uid",71}} end}
	function party:getIngredient(i)
		return {display_entity=entity,name=(_t"Ingredient"):rep(24)..i,type=(_t"Category"):rep(18),desc=("Full description\n"):rep(35)}
	end
	-- The display fixture normally ignores UID widths and bold style.
	local font=Base.font
	local size, bold=font.size,false
	function font:setStyle(style) bold=style=="bold" end
	function font:size(text)
		local width,h=size(self,text)
		if tostring(text):find("#UID:",1,true) then width=width+self:lineSkip() end
		return bold and math.ceil(width*1.25) or width,h
	end
	local d=open(Ingredients.new(party))
	local list=d.c_list
	local function check()
		local sum=0
		for i,col in ipairs(list.columns) do
			local budget=col.width-2*col.frame_sel.b4.w
			sum=sum+col.width
			assert(list.mouse:getZone("column header"..i).x2==sum)
			font:setStyle("bold")
			assert(col.name==_t(({"Ingredient","Category","Quantity"})[i]))
			assert(font:size(col.name)<=budget)
			font:setStyle("normal")
			for _,item in ipairs(list.list) do
				local value=col.display_prop(item)
				assert(font:size(value)<=budget and not item.cells[i].display_offset)
				if i==1 then assert(value:find("#UID:71:0#",1,true)==1) end
				local full=({item.name:toString(),item.cat,item.nb})[i]
				if i<3 and font:size(full)>budget then assert(value:sub(-3)=="...") else assert(value==full) end
			end
		end
		assert(sum+list.scrollbar.w==list.w)
	end
	check()
	tap(d,list,2.5*list.row_height)
	local current=d.c_desc.cur_item
	assert(current==list.list[2] and current.nb=="123456789")
	resize(800,480)
	d:reclampToSafeArea()
	check()
	assert(d.c_desc.cur_item==current)
	local function details()
		local text={}
		for _,line in ipairs(d.c_desc.list) do text[#text+1]=line.text end
		return table.concat(text)
	end
	assert(details():find(current.label,1,true) and details():find(current.cat,1,true))
	local desc=d.c_desc
	local cached=desc.items[current]
	tap(d,list,1.5*list.row_height)
	tap(d,list,2.5*list.row_height)
	assert(desc.items[current]==cached)
	local generated,generateRow=0,list.generateRow
	function list:generateRow(...)
		generated=generated+1
		return generateRow(self,...)
	end
	local w,h=desc.w,desc.h
	d:generateList()
	assert(desc.w==w and desc.h==h and desc.items[current]==nil)
	assert(generated==#list.list and desc.cur_item==list.list[1])
	local reused=list.list[1]
	local old=desc.items[reused]
	desc:touchScroll(-1000)
	assert(desc.scrollbar.pos>0)
	desc.scroll_inertia=7
	reused.nb,reused.quantity="73",73
	local select=d.select
	local calls=0
	function d:select(item)
		if item then
			calls=calls+1
			assert(not self.c_desc.cur_item and not next(self.c_desc.items))
			assert(desc.scrollbar.pos==0 and desc.scroll==0 and desc.scroll_inertia==0)
		end
		return select(self,item)
	end
	generated=0
	list:setList(list.list,true)
	d.select,list.generateRow=select,generateRow
	assert(calls==1 and generated==#list.list and desc.cur_item==reused)
	assert(desc.items[reused]~=old and details():find("73",1,true))
	party.ingredients={999999999999999}
	d:generateList()
	local row=list.list[1]
	assert(row.nb=="999999999999999")
	local value=list.columns[3].display_prop(row)
	assert((value=="..." or value==row.nb) and details():find(row.nb,1,true))
	assert(not row.cells[3].display_offset)
	party.ingredients={1e60,123456789,-1}
	d:generateList()
	assert(list.columns[3].display_prop(list.list[1])=="...")
	assert(list.columns[3].display_prop(list.list[2])=="123456789")
	assert(list.columns[3].display_prop(list.list[3])=="inf")
	assert(details():find(list.list[1].nb,1,true))
	d.key:triggerVirtual("EXIT")
end

local screens={{800,480,1.5},{960,540,2},{1280,720,2.5},{2400,1080,2.625}}
for _,lc in ipairs{"en_US","zh_hans","zh_hant"} do
	if lc~="en_US" then
		-- Boot must resolve both exact init.lua strings before ToME loads.
		local env={locale=function() end,section=function() end,t=function(...) I18N:t(lc,...) end}
		setfenv(assert(loadfile("game/engines/default/modules/boot/data/locales/"..lc..".lua")),env)()
		I18N:setLocale(lc)
		assert(_t(tome.long_name)~=tome.long_name and _t(tome.description)~=tome.description)
		-- Only evaluate the relevant dialog sections of the large module locale.
		local data=read("game/modules/tome/data/locales/"..lc..".lua")
		for _,name in ipairs{"GraphicMode","PartySendItem","TrapsSelect","ShowIngredients"} do
			local chunk=assert(data:match('section "mod%-tome/dialogs/'..name..'.lua"(.-)\nsection '))
			setfenv(assert(loadstring(chunk)),env)()
		end
		assert(_t"Back"~="Back" and _t"Toggle"~="Toggle")
		nativeWrapping()
	end
	for _,screen in ipairs(screens) do
		reading(screen,lc)
		menus(screen,lc)
		help(screen,lc)
		ingredients(screen,lc)
	end
	print("PASS",lc)
end
