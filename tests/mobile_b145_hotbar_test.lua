-- Real HUD, hotkey paging, input routing and dialogs on a headless display.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
package.loaded["engine.Map"] = {TERRAIN=1, TRAP=2, ACTOR=3, OBJECT=4, PROJECTILE=5}
package.loaded["mod.class.uiset.Minimalist"] = {init=function() end}
package.loaded["engine.HotkeysIconsDisplay"] = {}
local Mobile = require "mod.class.uiset.Mobile"
local Hotkeys = require "engine.interface.PlayerHotkeys"
local Touch = require "engine.TouchManager"
local Quest = require "engine.Quest"
local Events = require "mod.class.interface.PlayerQuestPopup"
local I18N = require "engine.I18N"
local KeyBind = require "engine.KeyBind"
KeyBind:defineAction{type="EXIT", name="Exit", default={"sym:_ESCAPE:false:false:false:false"}}
util.isAndroid = function() return config.settings.mobile_ui end
util.isMobileOffline = util.isAndroid
local function loadTranslations(lc)
	I18N:setLocale(lc)
	if lc=="en_US" then return end
	local f = assert(loadfile("game/modules/tome/data/locales/"..lc..".lua"))
	local function ignore() end
	setfenv(f,setmetatable({
		locale=function(id) assert(id==lc) end, section=ignore, setFlag=ignore, forceFontPackage=ignore,
		t=function(src,dst,tag) I18N:t(lc,src,dst,tag) end,
	},{__index=_G}))
	f()
end

local now = 1000
local function tap(mouse, x, y, drag, hold)
	Touch:onMouseHandlerChanged(mouse)
	Touch:onTouch(mouse,1,x,y,0,0,1,false,false,1,now)
	if drag then
		Touch:onTouchMotion(mouse,1,x,y-80,0,-80,1,1,now+60)
		y=y-80
	end
	Touch:onTouch(mouse,1,x,y,0,0,0,true,false,1,now+(hold and 700 or 100))
	now=now+900
end

local function overlaps(a,b)
	return a.x<b.x+b.w and b.x<a.x+a.w and a.y<b.y+b.h and b.y<a.y+a.h
end

local roundedFloatingPage = false
local function checkPage(ui,p)
	local L=ui.layout
	local box=L.page_label
	assert(not overlaps(box,L.prev_btn) and not overlaps(box,L.next_btn) and not overlaps(box,L.hotkeys))
	local zone=assert(game.mouse:getZone("mobile_page_label"))
	assert(zone.x1==box.x and zone.y1==box.y and zone.x2==box.x+box.w and zone.y2==box.y+box.h)
	local original=core.display.drawQuad
	for _,n in ipairs{7,1234,12345} do
		p.nb_hotkey_pages,p.hotkey_page=n,n
		local text=ui:getHotkeyPageLabel()
		assert(text:find("/"..n,1,true))
		local quads,glyphs={},{}
		local function bounds(x,y,w,h)
			assert(x>=box.x and y>=box.y and x+w<=box.x+box.w and y+h<=box.y+box.h)
			assert(w>0 and h>0)
			return {x=x,y=y,w=w,h=h}
		end
		core.display.drawQuad=function(x,y,w,h) quads[#quads+1]=bounds(x,y,w,h) end
		-- Feed measured glyph dimensions through the production fit and shadow path.
		local w,h=ui._label_font:size(text)
		local tw,th=w+17,h+9
		ui._label_cache["t:"..text]={w=w,h=h,tw=tw,th=th,fw=w,fh=h,t={
			toScreenFull=function(_,x,y,dw,dh,denomW,denomH)
				local g=bounds(x,y,dw,dh)
				assert(denomW>0 and denomH>0)
				g.u,g.v=dw/denomW,dh/denomH
				glyphs[#glyphs+1]=g
			end,
		}}
		ui:_drawHotkeyPageButton(box,text)
		assert(#glyphs==2 and #quads>=11)
		local shadow,face=glyphs[1],glyphs[2]
		assert(shadow.x==face.x+1 and shadow.y==face.y+1 and shadow.w==face.w and shadow.h==face.h)
		if not L.is_sidebar and n>=1234 and face.w<w and face.w*h~=face.h*w then
			roundedFloatingPage=true
		end
		for i,g in ipairs(glyphs) do
			assert(math.abs(g.u-w/tw)<1e-9 and math.abs(g.v-h/th)<1e-9,
				("Cropped %s for %s in %dx%d: %dx%d -> %dx%d"):format(
					i==1 and "shadow" or "face",text,box.w,box.h,w,h,g.w,g.h))
		end
		assert(quads[6].y==box.y and quads[7].y==box.y+box.h-1)
		for i=10,#quads do
			local q=quads[i]
			if i>10 then assert(q.w==quads[i-1].w-2 and q.y==quads[i-1].y+1) end
			assert(not overlaps(q,glyphs[1]) and not overlaps(q,glyphs[2]))
		end
		assert(quads[#quads].w==1)
		ui._label_cache["t:"..text]=nil
	end
	core.display.drawQuad=original
	p.nb_hotkey_pages,p.hotkey_page=7,1
end

local function hud(lc,layout,w,h,scale,pct)
	reset(w,h,scale,true,lc,pct)
	config.settings.mobile_hud_layout=layout
	config.settings.mobile_hotbar_layout="standard"
	config.settings.mobile_hotkey_pages=7
	config.settings.mobile_show_minimap=false
	local p=setmetatable({x=5,y=5,nb_hotkey_pages=7},{__index=Hotkeys})
	p:init()
	p.hotkey[49]={"inventory","Test item"}
	for i=50,52 do p.hotkey[i]={"talent","T_TEST"..i} end
	game.player,game.level=p,{map={zoom=1,tile_w=64,tile_h=64},entities={}}
	local ui=Mobile.new()
	game.uiset=ui
	ui._drawPlayerCard=function() end
	ui.hotkeys_display_icons={clics={true},dragclics={true}}
	local L=ui.layout
	assert(L.is_sidebar==(layout=="sidebar"))
	local function hit(rect,drag)
		tap(game.mouse,rect.x+math.floor(rect.w/2),rect.y+math.floor(rect.h/2),drag)
	end
	local help=Mobile.buildTouchHelpText{long_press_ms=420}
	for _,line in ipairs{
		_t"• Tap the page number to jump to a page. Use the arrows to turn pages.",
		_t"• Explore (Z) and Rest (R) advance turns. Tap Stop to interrupt. Autofight stops at low HP.",
		(_t"• Long-press a skill or empty slot (%dms) to change its binding."):format(420),
	} do
		assert(help:find(line,1,true))
		assert((line:find("[a-z] [a-z]")~=nil)==(lc=="en_US"))
	end
	local labels={}
	local draw=ui._drawButton
	function ui:_drawButton(r,label,opts)
		if opts and opts.id then labels[opts.id]=label end
		return draw(self,r,label,opts)
	end
	local starts,stops=0,0
	game.key:addBind("RUN_AUTO",function() starts=starts+1 p.running=true end)
	game.key:addBind("REST",function() starts=starts+1 p.resting=true end)
	function p:runStop() stops=stops+1 self.running=false end
	function p:restStop() stops=stops+1 self.resting=false end
	ui:syncMobileZones(game.mouse,true)
	ui:drawMobileOverlay()
	checkPage(ui,p)
	local font=ui._label_font
	local z,r=_t"Explore",_t"Rest"
	local stop=lc=="en_US" and "Stop" or _t"Stop action"
	assert((z=="Explore")== (lc=="en_US") and (r=="Rest")== (lc=="en_US"))
	local function idle()
		assert(labels.mobile_z==(font:size(z)<=L.z_btn.w-4 and z or "Z"))
		assert(labels.mobile_r==(font:size(r)<=L.r_btn.w-4 and r or "R"))
	end
	idle()
	local zw,rw=L.z_btn.w,L.r_btn.w
	for _,delta in ipairs{0,-1} do
		L.z_btn.w,L.r_btn.w=font:size(z)+4+delta,font:size(r)+3-delta
		ui:drawMobileOverlay()
		idle()
	end
	L.z_btn.w,L.r_btn.w=zw,rw
	hit(L.z_btn,true)
	assert(starts==0)
	hit(L.z_btn)
	ui:drawMobileOverlay()
	assert(p.running and labels.mobile_z==stop and labels.mobile_r~=stop)
	hit(L.z_btn)
	hit(L.r_btn)
	ui:drawMobileOverlay()
	assert(p.resting and labels.mobile_r==stop and labels.mobile_z~=stop)
	hit(L.r_btn)
	ui:drawMobileOverlay()
	idle()
	assert(starts==2 and stops==2)
	hit(L.z_btn)
	ui:drawMobileOverlay()
	hit(L.autofight_btn)
	assert(not p.running and starts==3 and stops==3)
	hit(L.page_label)
	local d=assert(game.dialogs[1])
	assert(d._mobile_hotkey_page_picker and d:getFocus()==d._page_buttons[1])
	local current=d._page_buttons[1].text
	assert(current:find("#GOLD#",1,true) and (current:find("*",1,true) or current:find("★",1,true)))
	d.key:receiveKey(d.key._ESCAPE,false,false,false,false)
	assert(#game.dialogs==0 and p.hotkey_page==1)
	hit(L.page_label)
	d=assert(game.dialogs[1])
	local b=d._page_buttons[5]
	assert(b.text:find("4",1,true))
	local u=d.ui_by_ui[b]
	tap(d.mouse,d.display_x+u.x+b.w/2,d.display_y+u.y+b.h/2)
	assert(#game.dialogs==0 and p.hotkey_page==5 and p.changed and not next(ui.hotkeys_display_icons.clics))
	local hk=L.hotkeys
	local slot=Mobile.resolveHotkeySlotAt(hk.x+1,hk.y+1,hk,p.hotkey_page,ui:_getCurrentHotbarOffset())
	assert(slot==49 and p.hotkey[slot][1]=="inventory")
	local used
	function p:findInAllInventories(name) return name,2,3 end
	function p:playerUseItem(o,item,inven) assert(item==2 and inven==3) used=o end
	ui.sizes={}
	ui:displayHotkeys(1,hk.x,hk.y)
	local x,y=hk.x+hk.slot_s/2,hk.y+hk.slot_s/2
	local bound
	function ui:openHotkeySlotMenu(id,player) assert(player==p) bound=id end
	tap(game.mouse,x,y,true)
	assert(not used and not bound and p.hotkey[slot][1]=="inventory")
	tap(game.mouse,x,y,false,true)
	assert(not used and bound==slot)
	tap(game.mouse,x,y)
	assert(used=="Test item")
	game.target,game.targetmode_key={},game.key
	ui:syncMobileZones(game.mouse,true)
	hit(L.z_btn)
	hit(L.r_btn)
	hit(L.autofight_btn)
	assert(starts==3 and stops==3)
	local label=ui:getHotkeyPageLabel()
	hit(L.next_btn)
	assert(ui:getHotkeyPageLabel()~=label and ui:isTargeting())
	hit(L.prev_btn)
	assert(ui:getHotkeyPageLabel()==label and ui:isTargeting())
	hit(L.page_label)
	d=assert(game.dialogs[1])
	assert(d:getFocus()==d._page_buttons[5])
	d.key:receiveKey(d.key._ESCAPE,false,false,false,false)
	assert(ui:getHotkeyPageLabel()==label and ui:isTargeting())
	print("PASS",lc,layout,w,h,font:height())
end

local function quests(lc,mobile)
	reset(960,540,1,mobile,lc,100)
	local q={name="Trial",id="trial"}
	local message,news,queued
	game.player=setmetatable({hasQuest=function(_,id) assert(id==q.id) return q end},{__index=Events})
	game.logPlayer=function(player,format,name)
		assert(player==game.player and name==q.name)
		message=format:tformat(name)
	end
	game.bignews={saySimple=function(_,duration,format,name) assert(duration==60 and name==q.name) news=true end}
	function game:onTickEndGet(id) assert(id=="quest_popups") return queued end
	function game:onTickEnd(f,id) assert(id=="quest_popups") queued=f end
	for _,enabled in ipairs{false,true} do
		config.settings.tome.quest_popup=enabled
		for _,status in ipairs{-1,Quest.PENDING,Quest.COMPLETED,Quest.DONE,Quest.FAILED} do
			message,news,queued=nil,false,nil
			if status==-1 then game.player:on_quest_grant(q)
			else game.player:on_quest_status(q,status,status==Quest.PENDING) end
			assert(message:find("Trial",1,true))
			assert((message:find("→",1,true)~=nil)==mobile)
			assert((message:lower():find("j",1,true)~=nil)==not mobile)
			if mobile then assert((message:find("Menu",1,true)~=nil)==(lc=="en_US")) end
			assert(news~=enabled and (queued~=nil)==enabled)
			if enabled then
				queued()
				local d=assert(game.dialogs[1])
				assert(d.quest==q)
				game:unregisterDialog(d)
			end
		end
	end
end

package.loaded["engine.Shader"]={default={}}
local skins=require("engine.ui.Base").ui_conf
skins.quest,skins["quest-fail"]=skins.metal,skins.metal
for _,lc in ipairs{"zh_hans","zh_hant","en_US"} do
	loadTranslations(lc)
	quests(lc,true)
	quests(lc,false)
	hud(lc,"floating",800,440,1,170)
	hud(lc,"floating",568,320,1,100)
	hud(lc,"sidebar",2400,1080,2.625,100)
	hud(lc,"sidebar",1200,540,1.25,170)
end

-- Keep text and marker inside even the smallest floating page controls.
for _,size in ipairs{{320,240},{480,270},{640,360}} do
	reset(size[1],size[2],1,true,"en_US",170)
	config.settings.mobile_hud_layout="floating"
	local ui=Mobile.new()
	ui:_ensureAssets()
	ui:syncMobileZones(game.mouse,true)
	checkPage(ui,game.player)
end
assert(roundedFloatingPage, "Missing a narrow floating page with unequal rounded scale factors")

-- Check unchanged, height-limited and sequential width/height fits.
local tex={w=43,h=29,tw=64,th=32,t={}}
local probe=setmetatable({_label_font={},_label_cache={["t:test"]=tex}},{__index=Mobile})
for _,case in ipairs{{60,36,43,29},{60,12,14,10},{34,12,15,10}} do
	local w,h,expectedW,expectedH=unpack(case)
	local draws=0
	function tex.t:toScreenFull(x,y,dw,dh,tw,th)
		local offset=1-draws
		assert(dw==expectedW and dh==expectedH)
		assert(x==math.floor((w-dw)/2)+offset and y==math.floor((h-dh)/2)+offset)
		assert(math.abs(dw/tw-43/64)<1e-9 and math.abs(dh/th-29/32)<1e-9)
		if dw==43 and dh==29 then assert(tw==64 and th==32) end
		draws=draws+1
	end
	probe:_drawCenteredText("test",0,0,w,h)
	assert(draws==2)
end
