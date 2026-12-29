-- Use the shared headless display, real UI classes and the production input path.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.FBOActive = function() return false end
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end
local Dialog = require "engine.ui.Dialog"
local ListColumns = require "engine.ui.ListColumns"
local Touch = require "engine.TouchManager"
-- Native string processing and field-name table sorting are absent in the fixture.
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
local sort = table.sort
function table.sort(t, key)
	if type(key) == "string" then return sort(t, function(a,b) return a[key] < b[key] end) end
	return sort(t, key)
end

function core.display.getSafeArea()
	local w,h = core.display.size()
	return 48,16,w-72,h-40,48,16,24,24,40,0,w-40,h
end

local now = 1000
local function open(d)
	Touch:cancelAll("dialog_change")
	if util.isMobileUI() then d:reclampToSafeArea() end
	game:registerDialog(d)
	d:toScreen(d.display_x,d.display_y,1)
	return d
end

local function input(d, widget, y, kind)
	local u = assert(d.ui_by_ui[widget])
	local x = d.display_x + u.x + 20
	y = d.display_y + u.y + math.floor(y)
	if kind == "motion" then
		d.mouse:receiveMouseMotion("none",x,y,0,0)
		return
	end
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	if kind == "drag" then
		y = y - 90
		Touch:onTouchMotion(d.mouse,1,x,y,0,-90,1,1,now+50)
	end
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+(kind == "hold" and 800 or 100))
	now = now + 1300
end

local function tools(n)
	local items = {}
	for i=1,n do
		local o = {encumber=1, name=("Tool %02d"):format(i), subtype="tool", use_power={}}
		function o:forAllStack(f) f(self) end
		function o:isIdentified() return true end
		function o:getName() return self.name:toTString() end
		function o:getDisplayColor() return {255,255,255} end
		function o:getDesc() return string.rep(self.name.." long description "..string.char(229,183,165,229,133,183).."\n",40):toTString() end
		function o:getObjectCooldown() return 0 end
		function o:toScreen() end
		items[i] = o
	end
	return items
end

local function exercise(w,h,scale)
	reset(w,h,scale,true,"zh_hans",150)
	config.settings.mobile_edge_mode = "cutout"
	local a, bag, ready = {INVEN_INVEN=1, INVEN_SWIFT_HANDS=2}, tools(25), tools(1)
	function a:attr() end
	function a:getInven(i) return i == 1 and bag or ready end
	function a:canWearObject() return true end
	local used
	local d = open(require("mod.dialogs.SwiftHandsUse").new(nil,bag,nil,
		function(o,i) assert(not used and o == bag[i]) used = i end,a))
	local list = d.c_list
	local zone = assert(list.mouse:getZone("list area"))
	local r = list.row_height
	assert(d.c_desc.cur_item == list.list[1])
	local updates, select = 0, d.select
	function d:select(item) updates = updates + 1 return select(self,item) end
	input(d,list,r*1.5)
	assert(list.prevclick == 1)
	input(d,list,r*2.5,"hold")
	assert(list.sel == 2 and d.c_desc.cur_item == list.list[2] and not list.prevclick)
	input(d,list,r*2.5,"motion")
	d:toScreen(d.display_x,d.display_y,1)
	assert(updates == 1 and not used)
	input(d,list,r*1.5)
	assert(not used and list.prevclick == 1 and updates == 2)
	list.key:triggerVirtual("MOVE_DOWN")
	input(d,list,list.h-12,"drag")
	d:toScreen(d.display_x,d.display_y,1)
	assert(list.scrollbar.pos == 90 and list.sel == 2 and not used)
	zone.touch_scroll(-100000)
	d:toScreen(d.display_x,d.display_y,1)
	input(d,list,list.h-10,"hold")
	assert(list.sel == #bag and d.c_desc.cur_item == list.list[#bag] and not used)
	input(d,list,list.h-10)
	assert(not used)
	input(d,list,list.h-10)
	assert(used == #bag)

	d = open(require("mod.dialogs.SwiftHands").new(a))
	list = d.c_list
	input(d,list,r*1.5)
	assert(d:getFocus() == list and list.prevclick == 1)
	d.key:receiveKey(d.key._TAB,false,false,false,false)
	assert(d:getFocus() == d.c_tools, "Tab did not move to readied tools")
	assert(d.c_desc.cur_item == d.c_tools.list[1], "Tab left the inventory preview visible")
	assert(not list.prevclick and not d.c_tools.prevclick)
	input(d,list,r*1.5)
	assert(list.prevclick == 1 and d.c_desc.cur_item == list.list[1])
	input(d,d.c_tools,math.min(r*1.5,d.c_tools.h-4),"hold")
	assert(d.c_desc.cur_item == d.c_tools.list[1])
	input(d,list,r*1.5)
	assert(d.c_desc.cur_item == list.list[1] and list.prevclick == 1)
	local moved
	function a:addObject(dest,o)
		assert(dest == bag and o == ready[1] and d.c_desc.cur_item.object == o)
		moved = o
		return false
	end
	function a:talentDialogReturn() end
	d.key:receiveKey(d.key._TAB,false,false,false,false)
	assert(not moved and d.c_desc.cur_item == d.c_tools.list[1])
	d:getFocus().key:triggerVirtual("ACCEPT")
	assert(moved == ready[1])
	list:setList({list.list[1]},true)
	input(d,list,r*1.5)
	input(d,list,list.h-4)
	assert(not list.prevclick and list.sel == 1)
	input(d,d.b_close,d.b_close.h/2)
	assert(not game:hasDialog(d))
	print("PASS mobile column previews",w,h,scale)
end

exercise(800,480,1.5)
exercise(960,540,2)
exercise(1280,720,2.5)
exercise(2400,1080,2.625)

reset(1280,720,1.5,true,"en_US",100)
local bag = tools(5)
local actor = {INVEN_INVEN=1, inven={bag}}
function actor:getEncumbrance() return 1 end
function actor:getMaxEncumbrance() return 10 end
colors.LIGHT_GREEN, colors.LIGHT_RED = {r=0,g=255,b=0}, {r=255,g=0,b=0}
game.player = actor
local used
local d = open(require("mod.dialogs.ShowInventory").new("Bag",bag,nil,function(o) used = o end,actor))
local function holdInventory(inv,i)
	local list = inv.c_inven
	assert(list:isClassName(ListColumns._NAME))
	input(d,inv,list.mouse.delegate_offset_y + list.max_h_columns + (i-0.5)*list.row_height,"hold")
	assert(not used and list.sel == i and d.cur_item == list.list[i])
end
holdInventory(d.c_inven,2)
assert(d.c_desc.cur_item == d.cur_item.desc)
resize(800,480)
d:_mobileReflow()
d:toScreen(d.display_x,d.display_y,1)
holdInventory(d.c_inven,3)
local target = d.cur_item.object
input(d,d.b_mobile_select,d.b_mobile_select.h/2)
assert(used == target and not game:hasDialog(d))

-- A failed detail must leave neither the previous nor the attempted tool usable.
used = nil
d = open(require("mod.dialogs.ShowInventory").new("Bag",bag,nil,function(o) used = o end,actor))
local inv = d.c_inven.c_inven
local rowY = inv.mouse.delegate_offset_y + inv.max_h_columns + 1.5*inv.row_height
local second = inv.list[2].object
assert(d.cur_item == inv.list[1] and not d.b_mobile_select.disabled)
local getDesc, attempts = second.getDesc, 0
function second:getDesc(...)
	attempts = attempts + 1
	if attempts <= 2 then error("injected detail failure") end
	return getDesc(self,...)
end
for i=1,2 do
	local ok, err = pcall(input,d,d.c_inven,rowY)
	now = now + 1300
	assert(not ok and tostring(err):find("injected detail failure",1,true))
	assert(attempts == i and not d.cur_item and d.b_mobile_select.disabled)
	assert(not inv.prevclick and not d.c_desc.cur_item)
	input(d,d.b_mobile_select,d.b_mobile_select.h/2)
	assert(not used and game:hasDialog(d))
end
input(d,d.c_inven,rowY)
assert(attempts == 3 and not used and inv.prevclick == 2)
assert(d.cur_item == inv.list[2] and d.c_desc.cur_item == d.cur_item.desc and not d.b_mobile_select.disabled)
input(d,d.c_inven,rowY)
assert(used == second and not game:hasDialog(d))

actor.lore_defs, actor.additional_lore_nb, actor.lore_known = bag, 0, {true,true,true}
function actor:getLore(i)
	return {order=i, name="Lore "..i, category="Notes", lore=string.rep("Page "..i.."\n",50)}
end
d = open(require("mod.dialogs.ShowLore").new("Lore",actor))
input(d,d.c_list,d.c_list.row_height*2.5,"hold")
assert(d.selected_item == d.c_list.list[2] and d.c_desc.cur_item == d.selected_item)
assert(#game.dialogs == 1 and not d.c_list.prevclick)
d:search("missing")
assert(not d.selected_item and not d.c_desc.cur_item and d.c_desc.scrollbar.max == 0)
d:search("")
assert(d.selected_item == d.c_list.list[1])
input(d,d.b_close,d.b_close.h/2)

package.loaded["engine.Map"] = {}
reset(1280,720,1.5,true,"en_US",100)
used, actor.money, game.player = nil, 100, actor
function actor:getInven() return bag end
game.party = {hasMember=function() return true end}
local stock = tools(3)
local shop = {INVEN_INVEN=1, inven={stock}, store={purse=100}, getInven=function() return stock end}
d = open(require("mod.dialogs.ShowStore").new("Shop",stock,bag,nil,nil,
	function() error("preview traded an item") end,function() return "" end,
	function() return 10,100 end,true,true,nil,shop,actor))
assert(d._mobile_three_pane)
holdInventory(d.c_store,2)
assert(d.selected_side == "store" and d.selected_obj == stock[2])
holdInventory(d.c_inven,2)
assert(d.selected_side == "inven" and d.selected_obj == bag[2])
holdInventory(d.c_store,2)
assert(d.selected_side == "store" and d.selected_obj == stock[2] and #game.dialogs == 1)

-- Legacy click-only callbacks remain isolated from motion. A callback that
-- replaces the target during confirmation must not activate the replacement.
local calls, actions = 0, 0
local list = ListColumns.new{width=300,height=240,scrollbar=true,sortable=true,
	columns={{name="Name",width=100,display_prop="name"}},click_select=true,
	list={{name="First"},{name="Second"}},fct=function() actions=actions+1 end}
local y = list.row_height*2.5
list.on_select = function() calls = calls + 1 end
list.mouse:receiveMouseMotion("none",20,y,0,0)
assert(list.sel == 2 and calls == 0)
list.mouse:receiveMouse("left",20,y,true)
assert(list.prevclick == 2 and calls == 1)
list.on_select = function() list.sel = 1 end
list.mouse:receiveMouse("left",20,y,true)
assert(actions == 0 and not list.prevclick)
list.mobile_preview = true
list.on_select = function()
	calls = calls + 1
	assert(calls == 2)
	list:setList(list.list,true)
end
list.mouse:receiveMouseMotion("none",20,y,0,0)
assert(calls == 2 and not list.prevclick)
list.on_select = function() list.sel = 1 end
list.key:triggerVirtual("ACCEPT")
assert(actions == 0)
list.on_select = function() end
list.key:triggerVirtual("ACCEPT")
assert(actions == 1)
-- Failed previews must retry even when the pointer stays on the same row.
local failure, attempts = {}, 0
local first = list.row_height*1.5
list.mouse:receiveMouse("left",20,first,true)
assert(list.prevclick == 1)
list.on_select = function()
	attempts = attempts + 1
	if attempts <= 3 then error(failure) end
end
local ok, err = pcall(list.onSelect,list)
assert(not ok and err == failure and not list.prevclick and not list.prevclick_item)
for i=1,2 do
	ok, err = pcall(list.mouse.receiveMouse,list.mouse,"left",20,first,true)
	assert(not ok and err == failure and not list.prevclick and not list._preview_row and actions == 1)
end
list.mouse:receiveMouse("left",20,first,true)
assert(attempts == 4 and list.prevclick == 1 and actions == 1)
list.mouse:receiveMouse("left",20,first,true)
assert(attempts == 4 and actions == 2)
-- A shared pane may already report the row as current before rendering fails.
list.mobile_preview = function() return true end
list.on_select = function(row) row.object = {} end
list:onSelect()
assert(not list._preview_row and not list._preview_object)
list.on_select = function() error(failure) end
ok, err = pcall(list.mouse.receiveMouse,list.mouse,"left",20,first,true)
assert(not ok and err == failure and not list.prevclick and actions == 2)
print("PASS inventory, lore, store and callback guards")
