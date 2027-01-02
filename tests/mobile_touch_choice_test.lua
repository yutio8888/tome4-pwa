-- Run from the repository root. Only the screen, actors and game services are fixtures.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Base = require "engine.ui.Base"
Base.ui_conf.chat = Base.ui_conf.metal
local Dialog = require "engine.ui.Dialog"
local Mouse = require "engine.Mouse"
local Touch = require "engine.TouchManager"
local List = require "engine.ui.List"
local Columns = require "engine.ui.ListColumns"
local Inventory = require "engine.ui.Inventory"
local Quest = require "engine.Quest"
local Actor = require "engine.interface.ActorQuest"
local function noop() end
local function yes() return true end
core.display.FBOActive = function() return false end
for _, name in ipairs{"engine.Savefile","engine.Map","engine.Entity","engine.Shader",
	"mod.dialogs.elements.ChatPortrait","mod.dialogs.PartySendItem","engine.ui.ActorFrame",
	"engine.interface.ActorStats","engine.interface.ActorTalents","mod.class.interface.TooltipsData"} do
	package.loaded[name] = {}
end
local Chat = require "mod.dialogs.Chat"
local Reward = require "mod.class.EscortRewards"
local Use = require "mod.dialogs.UseItemDialog"
local Death = require "mod.dialogs.DeathDialog"
local failures, checks, clock = 0, 0, 1000
local function check(ok, label)
	checks = checks + 1
	if not ok then print("FAIL", label) failures = failures + 1 end
end
local function setup(scale)
	reset(1600, 800, scale or 1, true)
	profile = {}
end

-- Keep production widget routing with an explicit local origin.
local function route(d, w)
	d.uis = {{x=0,y=0,ui=w}}
	d.focus_ui = d.uis[1]
	d.display_x, d.display_y = 0, 0
	local m = Mouse.new()
	m:allowDownEvent(true)
	local zone = m:registerZone(0,0,w.w,w.h,function(...) d:mouseEvent(...) end)
	zone.touch_resolver = function(x,y) return d:findTouchTarget(x,y) end
	m:setCurrent()
	return m
end
local function tap(m, y, finish, mode, x)
	x = x or 50
	finish = finish or y
	clock = clock + 1500
	m:receiveTouch(1,x,y,0,0,1,false,false,1,clock)
	if mode == "switch" then m = Mouse.new() m:setCurrent() end
	if mode == "motion" then m:receiveTouchMotion(1,x,finish,0,finish-y,1,1,clock+21) end
	if type(mode) == "function" then mode() end
	m:receiveTouch(1,x,finish,0,0,0,true,mode=="cancel",1,clock+(mode=="hold" and 1100 or 42))
end

local function escort(mode, scale)
	setup(scale)
	local q = setmetatable({status=0,triggerHook=noop,check=noop},{__index=Quest})
	local accepted, lost, closed = 0, 0, 0
	local p = setmetatable({name="Hero",attr=noop,quests={escort=q},check=noop,
		registerEscorts=function(_,why) assert(why=="lost") lost=lost+1 end},{__index=Actor})
	game.player = p
	game.party = {findMember=function() return p end,addMember=function() accepted=accepted+1 end}
	game.unregisterDialog = function() closed=closed+1 Touch:cancelAll("dialog_change") end
	local npc = {antimagic_ok=true,quest_id="escort",ai_state={},disappear=noop,removed=noop}
	local node
	local chunk = assert(loadfile("game/modules/tome/data/chats/escort-quest-start.lua"))
	setfenv(chunk,setmetatable({npc=npc,text="Help",newChat=function(c) node=c end},{__index=_G}))()
	assert(#node.answers==2)
	local reward = mode:match("^reward")
	if reward then
		q.status = Quest.DONE
		p.stats_def = {{name="Strength",short_name="STR"},{name="Constitution",short_name="CON"}}
		npc.stats_def = p.stats_def
		p.inc_stats, p.onStatChange = {}, noop
		game.party.reward = function(_,title,action) action(p) end
		node.answers = Reward:rewardChatAnwsers(p,{stats={5,5}},"done",function(_,who,what,k,v,msg) q.reward_message=msg end)
	end
	local d = setmetatable({player=p,npc=npc,cur_id="welcome",iw=900,_mobile_show_side_portraits=true,
		chat={get=function() return node end,replace=function(_,s) return s end}},{__index=Chat})
	d:generateList()
	d._mobile_preview_mode = d:_hasMobilePreviewAnswers()
	assert((not not reward)==d._mobile_preview_mode)
	d.regen = game.unregisterDialog
	d:_buildMobileChatUIs(620)
	local v = d.c_list
	local m = route(d,v)
	local a,b = v.list[1].fh-1,v.list[2].start_h+1
	assert(b-a<=Touch:getSlop())
	if reward then
		tap(m,b)
		assert(v.prevclick_item==v.list[2] and not p.inc_stats[2])
		if mode=="reward-same" then
			tap(m,b)
			check(p.inc_stats[2]==5 and closed==1,mode)
		else
			tap(m,a,b)
			check(not p.inc_stats[2] and closed==0 and not v.prevclick_item and d._mobile_selected_item==v.list[2],mode)
		end
	elseif mode=="accept" then
		tap(m,a)
		check(accepted==1 and lost==0 and closed==1,mode)
	elseif mode=="reject" then
		tap(m,b)
		check(lost==1 and q.status==Quest.FAILED and closed==1,mode)
	else
		if mode=="gap" then a=a+4 end
		if mode=="drag" then a=a-30 mode="motion" end
		tap(m,a,b,mode)
		check(closed==0 and accepted==0 and lost==0 and q.status==0,mode.." status="..q.status)
	end
end
for _,scale in ipairs{1,2} do
	for _,mode in ipairs{"accept","reject","hold","cancel","switch","motion","release","gap","drag","reward-same","reward-cross"} do
		escort(mode,scale)
	end
end

-- Use and Blood of Life both execute immediately. Stop at the gameplay boundary.
for _,same in ipairs{false,true} do
	setup()
	local used = 0
	game.party = {countInventoryAble=function() return 1 end}
	local actor = {INVEN_INVEN=1,attr=noop,playerUseItem=function() used=used+1 end}
	local object = {canUseObject=yes,isIdentified=yes,wornInven=noop,getName=function() return "Item" end}
	local d = Use.new(false,actor,object,1,1,noop)
	assert(d.list[1].action=="use" and d.list[2].action=="drop")
	game:registerDialog(d)
	local l = d.c_list
	local m = route(d,l)
	tap(m,same and l.fh-2 or l.fh+1,l.fh-1)
	check(used==(same and 1 or 0),"item use "..used)

	setup()
	game.zone, game.state, game.saveGame = {}, {}, noop
	world = {gainAchievement=noop}
	local hero = {blood_life=true,attr=function(self,k) return self[k] end,hasEffect=noop,
		fireTalentCheck=noop,getTalentLevel=function() return 0 end,inventoryApplyAll=noop,check=noop,triggerHook=noop}
	d = setmetatable({actor=hero,cleanActor=noop,resurrectBasic=noop,restoreResources=noop},{__index=Death})
	d:generateList()
	assert(d.list[1].action=="blood_life" and d.list[2].action=="log")
	l = List.new{width=400,height=200,list=d.list,fct=function(item) d:use(item) end}
	m = route(d,l)
	tap(m,same and l.fh-2 or l.fh+1,l.fh-1)
	check(hero.blood_life==not same,"resurrection "..tostring(hero.blood_life))
end

for _,mode in ipairs{"cross","same","object","row","list","header","keyboard","nested"} do
	setup()
	local called = 0
	local l = Columns.new{width=300,height=240,scrollbar=true,click_select=true,mobile_preview=true,select=noop,
		columns={{name="Name",width=100,display_prop="name"}},
		list={{name="First",object={}},{name="Second",object={}}},
		fct=function() called=called+1 end}
	local d = setmetatable({},{__index=Dialog})
	local w,offset = l,0
	if mode=="nested" then
		offset = 37
		w = setmetatable({can_focus=true,mouse=Mouse.new(),w=l.w,h=l.h+offset,
			_last_ox=0,_last_oy=0,uis={{ui=l,x=0,y=offset}}},{__index=Inventory})
		l.mouse.delegate_offset_y = offset
		w.focus_ui = w.uis[1]
		w.mouse:registerZone(0,0,w.w,w.h,function(...) w:mouseEvent(...) end)
	end
	local m = route(d,w)
	local y = offset+l.row_height*(mode=="header" and 1 or 2)
	tap(m,y+1)
	assert(l.prevclick)
	if mode=="keyboard" then l.key:triggerVirtual("ACCEPT")
	elseif mode=="same" then tap(m,y+1)
	elseif mode=="object" then tap(m,y+1,y+1,function() l.list[2].object={} end)
	elseif mode=="row" then tap(m,y+1,y+1,function() l.list[2]={object=l.list[2].object,h=l.row_height} end)
	elseif mode=="list" then tap(m,y+1,y+1,function() l.list={l.list[1],l.list[2]} end)
	else tap(m,y-1,y+1) end
	local valid = mode=="same" or mode=="keyboard"
	check(called==(valid and 1 or 0) and (valid or not l.prevclick),"columns "..mode.." calls="..called)
end

for _,mode in ipairs{"cross","valid","drag","outside","replace","cancel","long"} do
	setup()
	local chosen
	local items = {}
	for i=1,28 do items[i]={name="Skill "..i} end
	local d = Dialog:listPopup("Skills","Pick one",items,400,300,function(item) chosen=item end)
	d:toScreen(d.display_x,d.display_y,1)
	d.mouse:setCurrent()
	local l = d.c_list
	local ui = d.ui_by_ui[l]
	local x,y = d.display_x+ui.x+20,d.display_y+ui.y
	local a,b = y+items[1].fh-1,y+items[2].start_h+1
	assert(b-a<=Touch:getSlop() and l.scrollbar)
	if mode=="valid" then tap(d.mouse,b,b,nil,x)
	elseif mode=="drag" then
		tap(d.mouse,b,y+2,"motion",x)
		assert(l.scroll>0 and Touch.inertia[l])
	elseif mode=="outside" then tap(d.mouse,y+1,y-1,nil,x)
	elseif mode=="replace" then tap(d.mouse,b,b,function() l:setList({items[1],items[2]}) end,x)
	else tap(d.mouse,a,b,mode=="long" and "hold" or mode,x) end
	check(mode=="valid" and chosen==items[2] or mode~="valid" and not chosen and game:hasDialog(d),"popup "..mode)
end

for _,same in ipairs{true,false} do
	setup()
	local items, chosen = {}, nil
	for i=1,24 do items[i]={name="Option "..i} end
	local d = Dialog:multiButtonPopup("Actions","Choose",items,340,260,function(it) chosen=it end)
	d:toScreen(d.display_x,d.display_y,1)
	d.mouse:setCurrent()
	local l = assert(d.c_choices_list)
	local ui = d.ui_by_ui[l]
	local y = d.display_y+ui.y
	local a,b = y+l.list[1].fh-1,y+l.list[2].start_h+1
	tap(d.mouse,same and b or a,b,nil,d.display_x+ui.x+20)
	check(chosen==(same and items[2] or nil),"multi-choice "..tostring(same))

	setup()
	local Config = require "mod.class.uiset.MobileTalentConfig"
	local applied = 0
	game.player.setTalentConfirmable = function(_,id,on)
		assert(id=="T_TEST" and on)
		applied=applied+1
	end
	d = Config.openTalentConfigMenu{actor=game.player,tid="T_TEST",talent={name="Skill",mode="activated"}}
	d:toScreen(d.display_x,d.display_y,1)
	d.mouse:setCurrent()
	l = d.c_list
	ui = d.ui_by_ui[l]
	y = d.display_y+ui.y
	a,b = y+l.list[1].fh-1,y+l.list[2].start_h+1
	tap(d.mouse,same and a or b,a,nil,d.display_x+ui.x+20)
	check(applied==(same and 1 or 0),"skill confirm "..applied)
end


-- The synthetic hover runs after release validation, before the click.
for _,mode in ipairs{"refresh","track","cancel","preview","preview-cross","tail"} do
	setup()
	local calls = 0
	local rows = {{name="First"},{name="Second"},{name="Third"}}
	local l = List.new{width=300,height=mode=="tail" and 240 or 80,scrollbar=true,list=rows,
		mobile_preview_select=mode=="preview" or mode=="preview-cross" or mode=="cancel",
		fct=function() calls=calls+1 end}
	local d = setmetatable({},{__index=Dialog})
	local m = route(d,l)
	if mode=="refresh" then
		l.on_select = function() l.list[1]={name="Replacement"} end
		tap(m,10)
	elseif mode=="track" then
		tap(m,10,10,nil,l.w-1)
	elseif mode=="tail" then
		tap(m,3*l.fh+1,3*l.fh-1)
	else
		tap(m,10)
		assert(l.prevclick_item==rows[1])
		if mode=="cancel" then tap(m,10,10,"cancel")
		elseif mode=="preview-cross" then tap(m,l.fh+1,l.fh-1)
		else tap(m,10) end
	end
	check(calls==(mode=="preview" and 1 or 0) and not l.prevclick_item,"list "..mode)
end
-- The painted scroll track is inside the mouse row in Columns and VariableList.
-- List explicitly excludes it. Exercise both the gesture and mouse contracts.
local Variable = require "engine.ui.VariableList"
for _,kind in ipairs{"columns","variable","list"} do
	for _,mode in ipairs{"mouse","tap","cross","drag"} do
		setup(2)
		local rows,chosen,calls = {},nil,0
		for i=1,8 do rows[i]={name="Choice "..i} end
		local function use(row) chosen=row calls=calls+1 end
		local l,b
		if kind=="columns" then
			l=Columns.new{width=366,height=274,item_height=108,scrollbar=true,
				columns={{name="Name",width=100,display_prop="name"}},list=rows,fct=use}
			b=2*l.row_height
		elseif kind=="variable" then
			l=Variable.new{width=366,max_height=274,min_item_h=108,min_items_shown=0,list=rows,fct=use}
			b=rows[2].start_h
		else
			l=List.new{width=366,height=274,scrollbar=true,list=rows,fct=use}
			b=l.fh
		end
		local x,y=l.w-1,b+math.floor(math.min(b,l.h-b)/2)
		assert(l.scrollbar and l.scrollbar.w>0 and y<l.h)
		local m=route(setmetatable({},{__index=Dialog}),l)
		if mode=="mouse" then m:receiveMouse("left",x,y,true)
		elseif mode=="tap" then tap(m,y,y,nil,x)
		elseif mode=="cross" then tap(m,b-1,b+1,nil,x)
		else
			tap(m,l.h-5,5,"motion",x)
			check((kind=="columns" and l.scrollbar.pos>0 or kind~="columns" and l.scroll>(kind=="list" and 1 or 0))
				and Touch.inertia[l],kind.." edge scroll")
		end
		local valid=kind~="list" and (mode=="mouse" or mode=="tap")
		check(calls==(valid and 1 or 0) and chosen==(valid and rows[2] or nil),kind.." right edge "..mode)
	end
end

-- A reflowed inventory can receive touches before its first display pass.
-- Delegate with the current dialog and bag offsets, leaving the render cache stale.
for _,mode in ipairs{"iron","cross","same","shift"} do
	reset(640,360,1,true)
	local stone,iron={name="Stone"},{name="Iron"}
	local rows={{name="Stone",object=stone},{name="Iron",object=iron}}
	if mode=="iron" then table.remove(rows,1) end
	local chosen,calls=nil,0
	local l=Columns.new{width=238,height=231,hide_columns=true,scrollbar=true,
		columns={{name="Name",width=100,display_prop="name"}},list=rows,
		fct=function(row) chosen=row.object calls=calls+1 end}
	local bag=setmetatable({can_focus=true,mouse=Mouse.new(),w=l.w,h=l.h+29,
		_last_ox=0,_last_oy=0,uis={{ui=l,x=0,y=29}}},{__index=Inventory})
	bag.focus_ui=bag.uis[1]
	l.mouse.delegate_offset_y=29
	bag.mouse:registerZone(0,0,bag.w,bag.h,function(...) bag:mouseEvent(...) end)
	local u={ui=bag,x=19,y=mode=="iron" and 25 or 11}
	local d=setmetatable({display_x=160,display_y=10,uis={u},focus_ui=u},{__index=Dialog})
	bag.mouse.delegate_offset_x,bag.mouse.delegate_offset_y=u.x,u.y
	local m=Mouse.new()
	m:allowDownEvent(true)
	local z=m:registerZone(d.display_x,d.display_y,400,320,function(...) d:mouseEvent(...) end)
	z.touch_resolver=function(x,y) return d:findTouchTarget(x-d.display_x,y-d.display_y) end
	m:setCurrent()
	local x,top=191,d.display_y+u.y+29
	local b=top+l.row_height
	if mode=="iron" then tap(m,top+5,top+5,nil,x)
	elseif mode=="same" then tap(m,b+1,b+1,nil,x)
	elseif mode=="cross" then tap(m,b-1,b+1,nil,x)
	else
		tap(m,b+1,b+1,function() u.y=u.y+2 bag.mouse.delegate_offset_y=u.y end,x)
	end
	local valid=mode=="iron" or mode=="same"
	check(calls==(valid and 1 or 0) and chosen==(valid and iron or nil),"inventory reflow "..mode)
end
print("checks",checks,"failed",failures)
assert(failures==0)
