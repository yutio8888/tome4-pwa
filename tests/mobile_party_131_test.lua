-- Use the shared headless display, real UI classes and the production input path.
local reset, viewport = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
local now = 1000
require("engine.KeyBind"):defineAction{type="ACCEPT", name="Accept action",
	default={"sym:_RETURN:false:false:false:false"}}

local function open(d)
	assert(d:isClassName(Dialog._NAME))
	if util.isMobileUI() then
		Touch:cancelAll("dialog_change")
		local iw, ih, w, h = d.iw, d.ih, d.w, d.h
		d:reclampToSafeArea()
		assert(d.w == w and d.h == h and d.iw == iw and d.ih == ih, d.title .. " changed on registration")
		assert(d:canMobileTapOutsideClose() == (not d.action))
		local safe = util.getHudSafeArea()
		assert(d.display_x >= safe.x and d.display_y >= safe.y)
		assert(d.display_x + w <= safe.x + safe.w and d.display_y + h <= safe.y + safe.h)
		for i, u in ipairs(d.uis) do
			local x, y = u.x - d.ix, u.y - d.iy
			local r, b = x + u.ui.w, y + u.ui.h
			assert(x >= 0 and y >= 0 and r <= iw and b <= ih and x < r and y < b,
				("%s #%d (%d,%d)-(%d,%d) outside %dx%d"):format(d.title,i,x,y,r,b,iw,ih))
			for j = 1, i-1 do
				local v = d.uis[j]
				assert(u.x >= v.x + v.ui.w or v.x >= u.x + u.ui.w or
					u.y >= v.y + v.ui.h or v.y >= u.y + u.ui.h,
					("%s overlap #%d and #%d"):format(d.title,i,j))
			end
		end
	end
	game:registerDialog(d)
	d:toScreen(d.display_x, d.display_y, 1)
	return d
end

local function click(d, widget, x, y)
	local u = assert(d.ui_by_ui[widget])
	x = d.display_x + u.x + (x or math.floor(widget.w / 2))
	y = d.display_y + u.y + (y or math.floor(widget.h / 2))
	if util.isMobileUI() then
		Touch:onMouseHandlerChanged(d.mouse)
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 50)
		now = now + 500
	else
		d.mouse:receiveMouseMotion("none", x, y, 0, 0)
		d:toScreen(d.display_x, d.display_y, 1)
		d.mouse:receiveMouse("left", x, y, false)
		d.mouse:receiveMouse("left", x, y, true)
	end
end

package.loaded["engine.Map"] = {}
package.loaded["engine.Shader"] = {}
package.loaded["engine.Particles"] = {}
function require_first() return {} end
local Inventory = require "engine.interface.ActorInventory"
__uids = {}
local Entity = require "engine.Entity"
for _, name in ipairs{"engine.interface.ActorStats", "engine.DamageType", "engine.interface.ActorResource", "mod.class.interface.Combat"} do
	package.loaded[name] = {}
end
engine.interface.ActorTalents = {isClassName=function() return false end}
package.loaded["engine.interface.ActorTalents"] = engine.interface.ActorTalents
engine.DamageType = package.loaded["engine.DamageType"]
local Object = require "mod.class.Object"
local Select = require "mod.dialogs.PartySelect"
local Order = require "mod.dialogs.PartyOrder"
local Send = require "mod.dialogs.PartySendItem"
local Reward = require "mod.dialogs.PartyRewardSelector"
package.loaded["mod.class.interface.PartyIngredients"] = {isClassName=function() return false end}
package.loaded["mod.class.interface.PartyLore"] = {isClassName=function() return false end}
local Party = require "mod.class.Party"
-- Repeated Chinese and English text with a unique end marker.
local long = ("\233\157\158\229\184\184\233\149\191\231\154\132\233\152\159\229\143\139\229\144\141\229\173\151 and a very long name "):rep(64) .. "END"
local function noop() end
local function actor(name)
	return setmetatable({name=name, getName=function(self) return self.name end, attr=Entity.attr,
		INVEN_INVEN=1, inven={{max=4, id=1, stack_limit=10}}, triggerHook=noop, sortInven=noop}, {__index=Inventory})
end

local function row(d, i)
	local l = d.uis[1].ui
	click(d,l,20,math.floor(l.fh * (i - l.scroll + 0.5)))
end

local function last(d)
	local l = d.c_list
	assert(l.h == l.max_display*l.fh and l.h <= d.ih and l.scrollbar)
	assert(d.mouse:getZone("dialog_body").touch_resolver)
	local u = d.ui_by_ui[l]
	local x, y = d.display_x + u.x + 20, d.display_y + u.y + l.h - 8
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouchMotion(d.mouse,1,x,y-l.fh,0,-l.fh,1,1,now+50)
	Touch:onTouch(d.mouse,1,x,y-l.fh,0,0,0,true,false,1,now+300)
	now = now + 500
	assert(l.scroll > 1 and game:hasDialog(d))
	l:touchScroll(-10000)
	assert(l.scroll+l.max_display-1 == #d.list)
	if l.h+2 < d.ih then click(d,l,20,l.h+2) end
	assert(game:hasDialog(d) and l.sel == 1)
	row(d,#d.list)
end

local function letter(d, key)
	d.key:unicodeInput(true)
	d.key:receiveKey(d.key.__TEXTINPUT,false,false,false,false,key)
end

local function accept(d)
	d.key:receiveKey(d.key._RETURN,false,false,false,false)
end

local function checkKeyboard(d, members)
	local l = d.c_list
	assert(d:getFocus()==l)
	accept(d)
	assert(game:hasDialog(d) and l.sel==1 and d.c_desc.text:find(members[1].name,1,true))
	click(d,d.c_desc)
	assert(d:getFocus()==d.c_desc)
	letter(d,"p")
	assert(d:getFocus()==l)
	assert(game:hasDialog(d) and l.sel==16 and l.scroll+l.max_display-1==16 and not d.c_confirm.disabled)
	local entry = d.list[16]
	d.list[16] = {name=entry.name, actor=members[3]}
	accept(d)
	click(d,d.c_confirm)
	assert(game:hasDialog(d))
	d.list[16] = entry
	entry.actor = members[3]
	accept(d)
	letter(d,"p")
	accept(d)
	assert(game:hasDialog(d))
	entry.actor = members[16]
	letter(d,"a")
end

local function exercise(w,h,scale,mobile,font)
	reset(w,h,scale,mobile,"en_US",font)
	if mobile then
		config.settings.mobile_edge_mode = font == 150 and "safe" or "cutout"
		core.display.getSafeArea = function()
			local sw, sh = game.w-72, game.h-32
			return 48,12,sw,sh,48,12,24,20,48,12,sw,sh
		end
	end
	game.hasEntity = function() return true end
	local logs = {}
	game.log = function(fmt,...) logs[#logs+1] = fmt:format(...) end
	local party = setmetatable({members={}, m_list={}}, {__index=Party})
	game.party = party
	function party:setPlayer(a) self.selected = a end
	function party:giveOrder(a,o) self.order = o end
	for i=1,16 do
		local a = actor(i==15 and long or "Ally "..i)
		party.members[a], party.m_list[i] = {control="full"}, a
	end
	local members = party.m_list
	local d = open(Select.new())
	if mobile then last(d) else row(d,16) end
	assert(party.selected == members[16] and not game:hasDialog(d))
	local a = members[15]
	a.ai_target = {actor=a}
	a.ai_state, a.ai_tactic = {tactic_leash=5}, {}
	local def = {orders={target=true, behavior=true, anchor=true, leash=true, talents=true, rename=true}}
	party.members[a].orders = def.orders
	d = open(Order.new(a,def))
	if mobile then assert(not d.c_confirm.disabled and d.c_desc.text:find("END")) end
	row(d,1)
	if mobile then
		assert(d.c_desc.text:gsub("\n",""):find(long,1,true) and not party.order)
		assert(d.c_desc.scrollbar.max > 0)
		d.c_desc:touchScroll(-99999)
		assert(d.c_desc.scrollbar.pos == d.c_desc.scrollbar.max)
		click(d,d.c_confirm)
	end
	assert(party.order=="target" and not game:hasDialog(d))
	d = open(Order.new(a,{orders={rename=true}}))
	if mobile then
		click(d,d.c_list,20,d.c_list.h+8)
		assert(game:hasDialog(d) and party.order=="target")
	end
	row(d,1)
	assert(party.order=="rename" and not game:hasDialog(d))
	d = open(Select.new())
	d.key:unicodeInput(true)
	d.key:receiveKey(d.key.__TEXTINPUT,false,false,false,false,"b")
	assert(party.selected==members[2] and not game:hasDialog(d))
	local rewards = 0
	d = open(Reward.new("Choose a reward", function(who)
		assert(who==members[16])
		rewards = rewards+1
	end))
	d:use(nil)
	d:use({actor=members[16]})
	assert(not d.key.virtuals.EXIT and rewards==0)
	if mobile then
		assert(d.c_confirm.disabled)
		checkKeyboard(d,members)
		last(d)
		row(d,16)
		assert(rewards==0 and d.c_desc.text:find(members[16].name,1,true))
		d.list[16].actor = members[3]
		click(d,d.c_confirm)
		assert(rewards==0)
		d.list[16].actor = members[16]
		party.members[members[16]] = nil
		accept(d)
		click(d,d.c_confirm)
		assert(rewards==0)
		party.members[members[16]] = {control="full"}
		viewport(800,480)
		d:reclampToSafeArea()
		assert(d.c_list.h<=d.ih and d.c_desc.dest_area.h==d.c_desc.h)
		if font==150 then accept(d) else click(d,d.c_confirm) end
		viewport(w,h)
	else letter(d,"p") end
	d:use(d.list[16])
	assert(rewards==1 and not game:hasDialog(d))
	if not mobile then
		local picked
		d = open(Reward.new("Choose a reward", function(who) picked=who end))
		row(d,2)
		assert(picked==members[2] and not game:hasDialog(d))
	end
	for i=1,15 do members[i].no_party_reward = true end
	party:reward("Single eligible member", function(who)
		assert(who == members[16])
		rewards = rewards+1
	end)
	assert(rewards==2 and #game.dialogs==0)
	local source = actor("Hero")
	game.player = source
	local object = setmetatable({__transmo=true, name="Secret", unided_name="Unknown "..long..long,
		stacking="stack", stacked={{},{}}, getDisplayString=function() return "" end}, {__index=Object})
	local effects, approvals = {}, 0
	local recipient = members[16]
	function source:triggerHook(t) effects[#effects+1] = t[1] end
	recipient.triggerHook = source.triggerHook
	function object:on_preaddobject(who,inv)
		assert(who==recipient and inv==who.inven[1])
		assert(source.inven[1][1]==self and self.__transmo)
		approvals = approvals+1
		return self.reject
	end
	local hook = object.on_preaddobject
	source.inven[1][1] = object
	members[1].sleep = 1
	members[2].inven[1].max = 0
	local calls=0
	d = open(Send.new(source,object,1,1,function(...) assert(select("#",...)==0) calls=calls+1 end))
	d:use(nil)
	if mobile then
		checkKeyboard(d,members)
		assert(d.c_desc.text:find("\n3 Unknown ") and not d.c_desc.text:find("Secret"))
		assert(not d.c_desc.text:find("3 3 ") and d.c_desc.scrollbar.max>0)
		row(d,1)
		assert(d.c_confirm.disabled and d.c_desc.text:find("SLEEPING"))
		click(d,d.c_confirm)
		assert(game:hasDialog(d) and calls==0)
		row(d,2)
		assert(d.c_confirm.disabled and d.c_desc.text:find("NO ROOM"))
		d.c_list:select(1)
		last(d)
		row(d,16)
		assert(calls==0 and source.inven[1][1]==object)
		members[16].inven[1].max = 0
		accept(d)
		click(d,d.c_confirm)
		assert(calls==0 and source.inven[1][1]==object)
		members[16].inven[1].max = 4
		source.inven[1][1] = {}
		click(d,d.c_confirm)
		assert(calls==0 and #members[16].inven[1]==0)
		source.inven[1][1] = object
		-- The recipient can run out of room after the UI checks capacity.
		function recipient:addObject(...)
			self.inven[1].max = 0
			local added = Inventory.addObject(self,...)
			self.inven[1].max = 4
			return added
		end
		click(d,d.c_confirm)
		recipient.addObject = nil
		assert(object.on_preaddobject==hook and approvals==0 and #effects==0 and logs[#logs]:find("Failure"))
		local fault = {}
		local function fail() error(fault) end
		object.on_preaddobject = fail
		letter(d,"p")
		local ok, err = pcall(accept,d)
		assert(not ok and err==fault and not d.done and object.on_preaddobject==fail)
		assert(source.inven[1][1]==object and #effects==0)
		object.on_preaddobject = hook
		object.on_preremoveobject = true
		click(d,d.c_confirm)
		assert(calls==0 and object.__transmo and source.inven[1][1]==object)
		assert(logs[#logs]:find("Failure"))
		object.on_preremoveobject = nil
		object.reject = true
		letter(d,"p")
		accept(d)
		assert(calls==0 and object.__transmo and source.inven[1][1]==object)
		assert(logs[#logs]:find("Failure") and #effects==0 and #members[16].inven[1]==0)
		object.reject=nil
		approvals=0
		if font==150 then accept(d) else click(d,d.c_confirm) end
	else letter(d,"p") end
	d:use(d.list[16])
	assert(approvals==1 and object.on_preaddobject==hook and #effects==2 and effects[1]=="Actor:onRemoveObject" and effects[2]=="Actor:onAddObject")
	assert(calls==1 and not object.__transmo and members[16].inven[1][1]==object and not source.inven[1][1])
	assert(object.in_inven.actor==recipient and object:getNumber()==3)
	-- A normal single item has no per-object hook or quantity prefix.
	local single = setmetatable({name="Stone", identified=true, getDisplayString=function() return "" end}, {__index=Object})
	source.inven[1][1] = single
	d = open(Send.new(source,single,1,1))
	if mobile then
		click(d,d.c_desc)
		assert(d:getFocus()==d.c_desc)
		letter(d,"p")
		assert(d:getFocus()==d.c_list and d.c_desc.text:find(members[16].name,1,true) and d.c_desc.text:find("\nStone"))
		accept(d)
	else row(d,16) end
	assert(not single.on_preaddobject and recipient.inven[1][2]==single and not source.inven[1][1])
	if mobile then
		local fault = {}
		local nextItem = setmetatable({name="Gem", identified=true}, {__index=Object})
		source.inven[1][1] = nextItem
		function recipient:triggerHook() error(fault) end
		d = open(Send.new(source,nextItem,1,1))
		letter(d,"p")
		local ok, err = pcall(accept,d)
		assert(not ok and err==fault and d.done and not nextItem.on_preaddobject)
		assert(not source.inven[1][1] and recipient.inven[1][3]==nextItem)
		accept(d)
		assert(#recipient.inven[1]==3 and d.done)
		d.key:triggerVirtual("EXIT")
	end
	assert(#game.dialogs==0)
	print("PASS",w,h,scale,font)
end
for _,font in ipairs{100,150} do
	exercise(800,480,1.5,true,font)
	exercise(960,540,2,true,font)
	exercise(1280,720,2.5,true,font)
	exercise(2400,1080,2.625,true,font)
end
exercise(1920,1080,1,false,100)
