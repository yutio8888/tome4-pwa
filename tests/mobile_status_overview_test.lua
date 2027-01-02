-- Real status rows, touch dispatch and the B170 actor description builder.
local function read(file)
	local f=assert(io.open(file))
	local s=f:read("*a")
	f:close()
	return s
end
local setup=assert(read("tests/mobile_enemy_talent_details_test.lua"):match("^(.-)local remains=item"))
local h,actor,it,Actor,unsafeAccesses=assert(loadstring(setup.."return h,actor,precise,Actor,function() return calls end","B170 fixture"))()
local Info=require "mod.class.uiset.MobileMonsterInfo"
local Touch=require "engine.TouchManager"
local Dialog=require "engine.ui.Dialog"
core.mouse.setTouchMouseEvents=function() return true end
local failed=0
local function check(ok,label)
	if not ok then print("FAIL",label);failed=failed+1 end
end
local now=10000
local function tap(d,x,y)
	now=now+500
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+40)
end

-- Keep the fixture's map occupant and use real talent methods on it.
local boss=h.boss
for k in pairs(Actor) do if type(boss[k])=="function" then boss[k]=nil end end
for k,v in pairs(actor) do boss[k]=v end
setmetatable(boss,getmetatable(actor))
boss.sustain_talents[it.id]={}
boss.talents_cd[it.id]=98765
local expected=Info.sanitizeMarkup(boss:getTalentFullDescription(it.talent):toString())
local details,calls=Info.sheetTalentDetails,0
Info.sheetTalentDetails=function(who,row,trusted)
	assert(who==boss and row.id==it.id and not trusted)
	calls=calls+1
	return details(who,row,trusted)
end
local sheet=h.sheet.new(boss,"general")
local w=sheet.c_desc
local pos=sheet.ui_by_ui[w]
local row,keyRow
for _,r in ipairs(h.draws()) do
	if r.text:find(it.name,1,true) then
		if r.text:find("#GOLD#",1,true) and not row then row=r
		elseif r.text:find("%(") then keyRow=r end
	end
end
assert(row and calls==0,"expected a lazy sustain row")
local function tapRow(row)
	w:touchScroll(w.scroll_y-math.max(0,row.y-30),0)
	game.dialogs={sheet}
	tap(sheet,sheet.display_x+pos.x+row.x+4,sheet.display_y+pos.y+row.y-w.scroll_y+4)
	local tip=sheet._mobile_tooltip_dialog
	if tip and util.isBrowser() then
		check(tip.w > util.dp(340) and tip.w < game.w and tip.title == it.name, "expanded Web sustain")
	end
	sheet:hideMobileTooltip()
	return tip and tip._tooltip_text
end
local text=tapRow(row)
check(text==expected and calls==1 and not text:find("98765"),"enemy sustain desktop parity")
assert(keyRow)
local isBrowser=util.isBrowser
util.isBrowser=function() return true end
check(tapRow(keyRow)==expected and calls==2,"key sustain parity")
util.isBrowser=isBrowser
boss.sustain_talents[it.id]={}
check(not tapRow(row),"replacement sustain")
h.visible(nil)
check(not tapRow(row) and sheet._mobile_inspect_actor_lost,"lost visibility")
assert(calls==2 and unsafeAccesses()==0 and boss.talents_cd[it.id]==98765 and boss.turn_procs.sentinel==1)
Info.sheetTalentDetails=details
game.dialogs={}
h.checkSafety()

-- Load the production Minimalist zone callback with graphics endpoints stubbed.
local function noop() end
for _,name in ipairs{"mod.class.uiset.UISet","mod.class.Tooltip","engine.DebugConsole",
	"engine.HotkeysDisplay","engine.ActorsSeenDisplay","engine.LogDisplay","engine.LogFlasher",
	"engine.FlyingText","engine.interface.ActorResource"} do
	if not package.loaded[name] then
		package.loaded[name]={}
		require("engine.class").make(package.loaded[name])
	end
end
package.loaded["engine.Shader"]={default={},new=noop}
core.display.loadImage=function() return {glTexture=function() return {},40,40 end} end
core.display.drawQuad=noop
colors=setmetatable({}, {__index=function() return {r=255,g=255,b=255} end})
local utils=read("game/engines/default/engine/utils.lua")
for _,key in ipairs{"table.keys","table.ts","string.capitalize"} do
	assert(loadstring(assert(utils:match("(function "..key.."%b().-\nend)"))))()
end
package.loaded["engine.HotkeysIconsDisplay"]={}
local Mobile=require "mod.class.uiset.Mobile"
local ui=setmetatable({},{__index=Mobile})
local function effect(file,id)
	local src=read("game/modules/tome/data/timed_effects/"..file..".lua")
	local body=assert(src:match('newEffect(%{%s*name = "'..id..'".-\n%})'))
	return assert(loadstring("return "..body))()
end
local rage=effect("physical","BERSERKER_RAGE")
local tempo=effect("physical","RELENTLESS_TEMPO")
local stop=effect("other","TIME_STOP")
local def={name="Sustain"}
local removed,used=0,0
local p={tmp={A={dur=1,power=12},B={dur=2,stacks=3},C={dur=1,power=100}},
	tempeffect_def={A=rage,B=tempo,C=stop},EFF_TIME_STOP="C",energy={value=1000},
	sustain_talents={T={}},getTalentFromId=function() return def end,
	isTalentActive=function(self,id) return self.sustain_talents[id] end,
	getTalentFullDescription=function() return "Active talent" end,
	useTalent=function() used=used+1 end,
	hasEffect=function(self,id) return self.tmp[id] end,
	removeEffect=function() removed=removed+1 end}
game.player=p
local _,title=ui:_formatTempEffectDetail(p,"A",rage,p.tmp.A)
check(title==rage.desc.." (12.0%)","non-decreasing percentage")
_,title=ui:_formatTempEffectDetail(p,"B",tempo,p.tmp.B)
check(title==tempo.desc.." (3, 3)","duration and stacks")
-- A non-positive charge expires Time Stop during play. Merely inspecting
-- the icon or overview should neither expire it nor display a negative count.
for _,energy in ipairs{500,1000,1999,2000,3000} do
	p.energy.value=energy
	for _,titleOnly in ipairs{true,false} do
		_,title=ui:_formatTempEffectDetail(p,"C",stop,p.tmp.C,titleOnly)
		local suffix=energy>=3000 and " (2, 2)" or energy>=2000 and " (2, 1)" or " (2)"
		check(title==stop.desc..suffix and removed==0 and p.energy.value==energy,
			"read-only time stop at "..energy.." energy")
	end
end
p.energy.value=1000
local shield={desc="Shield",status="beneficial",decrease=1,charges=function() return 275 end,
	display_desc=function(who) assert(who==p);return "Barrier" end}
p.tempeffect_def.D,p.tmp.D=shield,{dur=0}
_,title=ui:_formatTempEffectDetail(p,"D",shield,p.tmp.D)
check(title=="Barrier (1, 275)","dynamic name and shield amount")
for _,flag in ipairs{"hide","internal","no_display"} do
	p.tempeffect_def[flag],p.tmp[flag]={[flag]=true,desc="Hidden"},{dur=1}
end

-- Use the real mobile list and touch a section header before choosing a row.
function game:registerDialog(d) table.insert(self.dialogs,d) end
function game:unregisterDialog(d) assert(table.remove(self.dialogs)==d) end
local function overview()
	ui:openAllStatusOverviewDialog()
	local d=game.dialogs[#game.dialogs]
	local l=d.c_list
	local u=d.ui_by_ui[l]
	local function choose(i)
		local row=l.list[i]
		l.scroll=math.max(0,math.min(l.scrollbar and l.scrollbar.max or 0,row.start_h))
		tap(d,d.display_x+u.x+16,d.display_y+u.y+row.start_h-l.scroll+16)
	end
	return d,l.list,choose
end
local d,rows,choose=overview()
for _,r in ipairs(rows) do
	check(not r.name:find("Hidden"),"hidden effect")
	if r.eff_id=="A" then check(not r.allow_remove,"no_remove") end
	if r.eff_id=="B" then check(r.allow_remove and r.title==tempo.desc.." (3, 3)","overview title") end
	if r.eff_id=="C" then check(r.title==stop.desc.." (2)","no expired charge on overview") end
end
check(removed==0,"overview cannot remove time stop")
choose(1)
check(game.dialogs[1]==d,"header remains open")
if game.dialogs[1]==d then d.key:triggerVirtual("EXIT") end
local realChoice=Dialog.yesnoLongPopup
local detail,confirm,detailTitle
function Dialog:yesnoLongPopup(title,_,_,cb) detail,detailTitle=cb,title end
function Dialog:yesnoPopup(_,_,cb) confirm=cb end
local _,effects,selectEffect=overview()
for index,item in ipairs(effects) do
	if item.eff_id=="D" then
		assert(item.title=="Barrier (1, 275)")
		p.tmp.D.dur=3
		selectEffect(index)
		break
	end
end
assert(detail and detailTitle=="Barrier (4, 275)")
detail(false)
assert(not confirm and removed==0)
for _,flag in ipairs{"no_remove","no_player_remove"} do
	ui:_confirmCancelTempEffect(p,"D","Barrier",nil,p.tmp.D)
	assert(confirm)
	shield[flag]=true
	confirm(true)
	check(removed==0,"recheck "..flag)
	shield[flag]=nil
	confirm=nil
end
for _,viaList in ipairs{false,true} do
	detail,confirm=nil,nil
	if viaList then
		local dialog,list,selectRow=overview()
		selectRow(#list)
		assert(#game.dialogs==0)
	else
		ui:openMobileSustainDetailDialog(p,"T",def)
	end
	assert(detail)
	detail(true)
	assert(confirm)
	p.sustain_talents.T={}
	confirm(true)
	check(used==0,"stale sustain confirmation")
end
-- A stale list or a finger spanning a replacement must not select the new activation.
detail,confirm=nil,nil
local _,list,chooseLast=overview()
p.sustain_talents.T={}
chooseLast(#list)
check(not detail and not confirm,"stale overview selection")
local Mouse=require "engine.Mouse"
game.mouse=Mouse.new()
p.tmp={hide={dur=1},internal={dur=2},no_display={dur=3}}
p.talents_def={T=def,U={name="Hidden",hide="always"}}
p.sustain_talents.U={}
function p:getTalentFromId(id) return self.talents_def[id] end
for _,sidebar in ipairs{true,false} do
	ui.layout={is_sidebar=sidebar,buffs_rect={w=160,h=40},map_effects_rect={x=0,y=0,w=160,scale=1}}
	local function draw() ui:displayBuffs(1,0,0) end
	draw()
	check(not ui._last_map_effects_strip or ui._last_map_effects_strip.count==1,"hidden effects excluded")
	check(game.mouse:getZone("pbuffT") and not game.mouse:getZone("pbuffU"),"sustain visibility")
	detail=nil
	now=now+500
	Touch:onTouch(game.mouse,1,10,10,0,0,1,false,false,1,now)
	p.sustain_talents.T={}
	draw()
	Touch:onTouch(game.mouse,1,10,10,0,0,0,true,false,1,now+40)
	check(not detail,"stale HUD tap")
	detail=nil
	tap(game,10,10)
	check(detail,"fresh HUD tap")
	def.hide=true
	draw()
	check(not game.mouse:getZone("pbuffT"),"hidden HUD zone")
	def.hide=nil
end
-- Use the real effect registry and registration wrapper for both HUD routes.
local Eff=require "engine.interface.ActorTemporaryEffects"
local env=setmetatable({
	TemporaryEffects=Eff,newEffect=function(t) Eff:newEffect(t) end,
	fs={exists=function() return false end},Tiles={hasImage=function() return true end},
	Entity={new=function() return {} end},print=function() end,
},{__index=_G})
local wrapper=assert(read("game/modules/tome/data/timed_effects.lua"):match("(local resolveSource = function.-return oldNewEffect%(self, t%)%s*end)"))
setfenv(assert(loadstring(wrapper,"@/data/timed_effects.lua")),env)()
local function register(file,name)
	local path="/data/timed_effects/"..file..".lua"
	local body=assert(read("game/modules/tome"..path):match('(newEffect%s*{[^\n]*\n%s*name = "'..name..'".-\n})'))
	setfenv(assert(loadstring(body,"@"..path)),env)()
	return Eff.tempeffect_def["EFF_"..name]
end
local panic=register("mental","PANICKED")
local clock=register("other","TIME_STOP")
local speed=register("magical","CELERITY")
p.tempeffect_def,p.sustain_talents,p.EFF_TIME_STOP=Eff.tempeffect_def,{},clock.id
game.mouse=Mouse.new()
local font={draw=function() return {{_tex={toScreenFull=noop}}} end,size=function() return 10,12 end}
ui.buff_font,ui.buff_font_small,ui.buff_font_smallmed=font,font,font
ui.hotkeys_display_icons,ui.tbuff={},{}
require("engine.ui.Base").drawFrame=noop
local function drawEffect(e,removable)
	e.display_entity={toScreen=noop}
	ui:handleEffect(p,e.id,e,p.tmp[e.id],0,0,40,0,0,false,1,removable)
end
local cut=register("physical","CUT")
-- Exercise both real long popups. Model the measured body width in the B80 font.
do
	local choice=Dialog.yesnoLongPopup
	Dialog.yesnoLongPopup=realChoice
	local Textzone=require "engine.ui.Textzone"
	local oldFont,oldHeight=Textzone.font,Textzone.font_h
	local body,width
	local metrics=setmetatable({},{__index=oldFont})
	function metrics:size(s)
		if s==body then return width,27 end
		return oldFont:size(s)
	end
	function metrics:draw(s,limit,...)
		if s==body and width>limit then s="first\nlast" end
		return oldFont:draw(s,limit,...)
	end
	Textzone.font,Textzone.font_h=metrics,27
	local function inspect(e,viaList,measured,want,stack,custom)
		local params={dur=2,power=7.25,speed=.12,charges=3}
		p.tmp={[e.id]=params}
		body,width=custom or e.long_desc(p,params),measured
		if custom then
			function ui:_formatTempEffectDetail(...)
				local name,title=Mobile._formatTempEffectDetail(self,...)
				return name,title,custom
			end
		end
		if viaList then
			local _,entries,selectRow=overview()
			assert(entries[2].eff_id==e.id)
			selectRow(2)
		else
			game.mouse=Mouse.new()
			ui.tbuff={}
			drawEffect(e,e==speed)
			tap(game,10,10)
		end
		ui._formatTempEffectDetail=nil
		local popup=assert(game.dialogs[1])
		assert(popup.display_x>=0 and popup.display_x+popup.w<=util.getHudSafeArea().w)
		local tz=popup.uis[1].ui
		assert(tz.text==body and tz.font==metrics and tz.font_h==27)
		check(tz.w==want and tz.max==(width>want and 2 or 1),
			("HUD %s %s: measured %d, expected %d, got %d (%d lines)"):format(
			e.id,viaList and "overview" or "icon",width,want,tz.w,tz.max))
		assert(#popup.uis==(e==speed and 3 or 2))
		if e==speed then
			local a,b=popup.uis[2],popup.uis[3]
			assert(stack and a.y+a.ui.h<=b.y or not stack and a.x+a.ui.w<=b.x)
		end
		popup.key:triggerVirtual("EXIT")
		assert(#game.dialogs==0 and removed==0)
	end
	for _,viaList in ipairs{false,true} do
		inspect(cut,viaList,516,516)
		inspect(speed,viaList,516,520)
		inspect(speed,viaList,526,526)
		inspect(cut,viaList,537,537)
		inspect(cut,viaList,538,510)
	end
	-- Web widths are viewport-based. Test the gutter for each button
	-- layout without reverting to the native 500-unit cap.
	util.isBrowser=function() return true end
	local web=Dialog.webDetailWidth(util.getHudSafeArea().w)
	assert(web>500)
	for _,viaList in ipairs{false,true} do
		inspect(cut,viaList,web+16,web+16)
		inspect(speed,viaList,web+16,web+20)
		inspect(speed,viaList,web+26,web+26)
		inspect(cut,viaList,web+38,web+10)
	end
	util.isBrowser=isBrowser
	inspect(cut,false,516,510,false,"#RED#Marked#LAST#")
	inspect(cut,false,516,510,false,"First\nSecond")
	-- The HUD safe area can be narrower than the game viewport.
	h.resize(586,901,1,100)
	game.w=2000
	inspect(cut,false,516,510)
	h.resize(200,901,1,100)
	inspect(speed,false,286,176,true)
	h.resize(2000,901,1,100)
	Textzone.font,Textzone.font_h=oldFont,oldHeight
	Dialog.yesnoLongPopup=choice
	game.mouse=Mouse.new()
	ui.tbuff={}
end
local body,heading
function Dialog:simpleLongPopup(title,text) heading,body=title,text end
local sourceCalls=0
local source={__CLASSNAME="mod.class.NPC",name="PRIVATE SOURCE"}
local params={src=source,dur=2,chance=43}
p.tmp={[panic.id]=params}
local function bind()
	drawEffect(panic,false)
end
bind()
local reference=panic.long_desc(p,{src={getName=function() return _t"something" end},chance=43})
-- Observe the actual stock provider without substituting a test callback.
local descriptions=0
debug.sethook(function()
	if debug.getinfo(2,"f").func==panic.long_desc then descriptions=descriptions+1 end
end,"c")
ui:_formatTempEffectDetail(p,panic.id,panic,params,true)
local eager=descriptions
ui:_formatTempEffectDetail(p,panic.id,panic,params)
debug.sethook()
check(eager==0 and descriptions==1,"only detail requests run the stock body")
for _,throws in ipairs{false,true} do
	function source:getName()
		sourceCalls=sourceCalls+1
		if throws then error("Hidden source access") end
		return self.name
	end
	for _,viaList in ipairs{false,true} do
		body,heading=nil,nil
		local route=viaList and "overview" or "icon"
		if viaList then
			local _,entries,selectRow=overview()
			assert(entries[2].eff_id==panic.id)
			selectRow(2)
		else
			tap(game,10,10)
		end
		check(body==reference and not body:find(source.name,1,true) and heading==panic.desc.." (3)",route.." redacted panic description")
		check(sourceCalls==0 and p.tmp[panic.id]==params and params.src==source,route.." source isolation")
	end
end
-- Physical motion and non-left clicks reach Minimalist through Mobile's binding.
local tip
function game:tooltipDisplayAtMap(_,_,text) tip=text end
local function rightClick()
	game.mouse:receiveMouse("right",10,10,false)
	game.mouse:receiveMouse("right",10,10,true)
end
local function hover() game.mouse:receiveMouseMotion("none",10,10,0,0) end
local function slide()
	now=now+500
	Touch:onTouch(game.mouse,1,10,10,0,0,1,false,false,1,now)
	Touch:onTouch(game.mouse,1,90,10,80,0,1,false,false,1,now+20)
	Touch:onTouch(game.mouse,1,90,10,0,0,0,true,false,1,now+40)
end
params.save_string,params.amount_decreased,params.maximum,params.total_dur="Save",2,5,3
local reduction=("%s reduced the duration of this effect by %d turns, from %d to %d."):tformat("Save",2,5,3)
local expectedTip=("#{bold}##GOLD#%s\n(%s: %s)#WHITE##{normal}#\n"):format(panic.desc,_t(panic.type),_t("fear","effect subtype"))..reference.." "..reduction
for _,throws in ipairs{false,true} do
	function source:getName()
		sourceCalls=sourceCalls+1
		if throws then error("Hidden source access") end
		return self.name
	end
	for _,event in ipairs{hover,rightClick} do
		tip=nil
		local before=sourceCalls
		local ok=pcall(event)
		check(ok and tip==expectedTip and sourceCalls==before,event==hover and "private hover" or "private right click")
	end
end
tip,body=nil,nil
tap(game,10,10)
check(not tip and body==reference,"synthesized motion skips hover")
body=nil
slide()
check(not tip and not body,"slide off icon")
local old=panic.long_desc
local foreign=0
local function untrusted() foreign=foreign+1 return source.name end
panic.long_desc,panic.display_desc,panic.charges=untrusted,untrusted,untrusted
body=nil
hover()
check(foreign==0 and not tip:find(source.name,1,true),"untrusted hover callbacks")
foreign=0
tap(game,10,10)
check(foreign==0 and body==panic.desc and heading==panic.desc.." (3)","untrusted HUD callbacks")
panic.long_desc,panic.display_desc,panic.charges=old,nil,nil
body=nil
now=now+500
Touch:onTouch(game.mouse,1,10,10,0,0,1,false,false,1,now)
p.tmp[panic.id]={src=source,dur=3,chance=51}
bind()
Touch:onTouch(game.mouse,1,10,10,0,0,0,true,false,1,now+40)
check(not body,"stale registered icon")
local _,_,selectRow=overview()
p.tmp[panic.id]=params
selectRow(2)
check(not body,"stale registered overview")
p.tmp={[clock.id]={dur=1,power=50},[speed.id]={dur=2,speed=.12,charges=3}}
for _,energy in ipairs{1000,3000} do
	p.energy.value=energy
	local _,clockTitle,clockBody=ui:_formatTempEffectDetail(p,clock.id,clock,p.tmp[clock.id])
	check(clockTitle==clock.desc..(energy==1000 and " (2)" or " (2, 2)") and clockBody==clock.long_desc(p,p.tmp[clock.id])
		and p.energy.value==energy and removed==0,"registered time stop")
end
local sp=p.tmp[speed.id]
local _,speedTitle,speedBody=ui:_formatTempEffectDetail(p,speed.id,speed,sp)
check(speedTitle==speed.display_desc(p,sp).." (3, 3)" and speedBody==speed.long_desc(p,sp),"registered dynamic effect")
game.mouse=Mouse.new()
drawEffect(speed,true)
confirm=nil
rightClick()
assert(confirm and tip:find(speed.display_desc(p,sp),1,true) and tip:find(speedBody,1,true))
confirm(false)
assert(removed==0)
rightClick()
speed.no_player_remove=true
confirm(true)
check(removed==0,"right click rechecks removal permission")
speed.no_player_remove=nil
local before=removed
rightClick()
p.tmp[speed.id]={dur=3,charges=1,speed=.12}
confirm(true)
tip,confirm=nil,nil
hover()
rightClick()
check(not tip and not confirm and removed==before,"stale physical callbacks")
p.tmp[speed.id]=sp
rightClick()
assert(confirm)
before=removed
confirm(true)
check(removed==before+1,"right click cancels the current application")
game.mouse=Mouse.new()
p.energy.value=3000
drawEffect(clock,false)
p.energy.value=1000
before=removed
hover()
check(removed==before and tip:find(clock.long_desc(p,p.tmp[clock.id]),1,true),"hover does not expire time stop")
drawEffect(clock,false)
check(removed==before+1,"normal HUD refresh still expires time stop")
local dominated=register("mental","DOMINATED")
local dom={dur=4,armorChange=-11,defenseChange=-14,resistPenetration=23,src=source}
p.tmp={[dominated.id]=dom}
game.mouse=Mouse.new()
drawEffect(dominated,false)
local redacted=dominated.long_desc(p,{armorChange=-11,defenseChange=-14,resistPenetration=23,
	src={getName=function() return _t"something" end}})
local function inspectDomination()
	tip=nil
	hover()
	return tip and tip:find(redacted,1,true)
end
local reads=sourceCalls
local ok,found=pcall(inspectDomination)
check(ok and found and sourceCalls==reads,"domination hover preserves stats without source access")

-- Desktop retains its original provider and cached tooltip.
function source:getName() return "Visible" end
local desktop={tbuff={},hotkeys_display_icons={},buff_font=font}
game.mouse=Mouse.new()
local Minimalist=require "mod.class.uiset.Minimalist"
Minimalist.handleEffect(desktop,p,dominated.id,dominated,dom,0,0,40,0,0,false,1,false)
hover()
assert(tip:find(dominated.long_desc(p,dom),1,true))
-- Record the native surface limit and the final sampling rectangles, including shadows.
do
	local fear=register("mental","HEIGHTEN_FEAR")
	local frenzy=register("physical","BERSERKER_RAGE")
	local layers=string.char(228,184,137,229,177,130)
	local draws,boxes,originX,originY=0,{}
	local icon={toScreen=function(_,_,x,y) originX,originY=x-4,y-4 end}
	local function badgeFont(width,height)
		local function size(_,s) return s==layers and 56 or math.ceil(#s*width),height end
		return {size=size,draw=function(_,s,w)
			draws=draws+1
			local fw=size(nil,(s:gsub("#.-#","")))
			check(w>=fw,"clipped surface "..s.." width "..w.." needs "..fw)
			local line={w=w,realw=fw,h=height,_tex_w=w+11.5,_tex_h=height+6.5}
			line._tex={toScreenFull=function(_,x,y,dw,dh,tw,th,r,g,b,a)
				x,y=x-originX,y-originY
				check(dw>0 and dh>0 and dw==math.floor(dw) and dh==math.floor(dh),"integer size")
				check(math.abs(dw/tw-fw/line._tex_w)<1e-6 and math.abs(dh/th-height/line._tex_h)<1e-6,"badge UV")
				check(x>=0 and y>=0 and x+dw<=40 and y+dh<=40,"badge bounds "..s)
				if a~=0.7 then
					boxes[#boxes+1]={s=s,x=x,y=y,w=dw,h=dh,green=r==0 and g==1}
				end
			end}
			return {line}
		end}
	end
	local shader=require "engine.Shader"
	local old=shader.default.textoutline
	local function sample(side,scale,d,params,first,second,sustain)
		game.mouse=Mouse.new()
		ui.layout={is_sidebar=side,buffs_rect={x=0,y=0,w=160,h=80},map_effects_rect={x=0,y=0,w=160,scale=scale}}
		ui.buff_font,ui.buff_font_small,ui.buff_font_smallmed=badgeFont(16.75,34),badgeFont(11,23),badgeFont(10,19)
		d.display_entity=icon
		if not sustain then p.tempeffect_def={[d.id]=d} end
		p.tmp=sustain and {} or {[d.id]=params}
		p.sustain_talents=sustain and {T={}} or {}
		p.changed=true
		boxes={}
		ui:displayBuffs(1,0,0)
		local zone=assert(game.mouse:getZone(sustain and "pbuffT" or "tbuff"..d.id))
		local span=side and sustain and 40 or 40*scale
		check(zone.x2-zone.x1==span and zone.y2-zone.y1==span,"unchanged hit area")
		local a,b=boxes[1],boxes[2]
		check(#boxes==(second and 2 or 1) and a.s==first,"badge text "..first)
		if second then
			if second:find("#",1,true) then check(b.w==10,"exclude markup from fit") end
			check(b.s==second and b.green and not a.green and a.x>b.x and a.y<b.y,"two corners")
			check(a.x>=b.x+b.w+2 or b.y>=a.y+a.h+2,"badge separation")
		elseif first=="3.0%" then
			check(a.green and a.w>=32 and a.h>=16,"readable percentage")
		elseif first=="7" then
			check(a.w==17 and a.h==34 and math.abs(a.x+a.w/2-20)<=1,"single duration")
		end
		local n=draws
		boxes={}
		ui:displayBuffs(1,0,0)
		check(draws==n and boxes[1].s==first,"badge cache")
	end
	def.display_entity=icon
	def.iconOverlay=function() return "12345" end
	for _,side in ipairs{true,false} do
		for _,scale in ipairs{0.55,1,1.45} do
			shader.default.textoutline=scale==1 and {shad={use=noop,uniOutlineSize=noop,uniTextSize=noop}} or nil
			sample(side,scale,frenzy,{dur=1,power=3},"3.0%")
			sample(side,scale,fear,{dur=4,turns_left=3},"5","#ORANGE#3#LAST#")
			sample(side,scale,cut,{dur=4,power=7},"5","7")
			sample(side,scale,cut,{dur=122,power=12345},"123","12345")
			sample(side,scale,panic,{dur=6},"7")
			sample(side,scale,{id="badge",decrease=1,charges=function() return layers end},{dur=9},"10",layers)
			sample(side,scale,def,{},"12345",nil,true)
		end
	end
	shader.default.textoutline=old
end
assert(failed==0,failed)
print("Mobile status overview: PASS")
