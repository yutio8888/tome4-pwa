-- Headless production Inventory, ListColumns, dialog and touch dispatch.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.FBOActive = function() return false end
core.display.getBreakTextAllCharacter = function() return false end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end

reset(800,480,1.5,true,"en_US",100)
local Touch = require "engine.TouchManager"
local Inventory = require "engine.ui.Inventory"
local Show = require "mod.dialogs.ShowInventory"
local bag = {}
local function add(name, level, kind, sub, transmo)
	local o = {name=name, material_level=level, type=kind or "weapon", subtype=sub or "staff",
		__transmo=transmo, encumber=1}
	function o:isIdentified() return true end
	function o:getName() return self.name end
	function o:getDisplayColor() return {255,255,255} end
	function o:forAllStack(f) f(self) end
	function o:getDesc() return self.name:toTString() end
	bag[#bag+1] = o
	return o
end
local low = add("A",1)
local excluded = add("B",5)
local high = add("C",5)
local gem = add("D",5,"gem","blue")
local none = add("E")
local rune = add("F",2,"scroll","rune")
local rescue = add("G",nil,"tool","misc",true)
local rare = add("H",5)
rare.rare = true
for i=1,20 do add("Z"..i,2) end
local actor = {INVEN_INVEN=1,inven={bag}}
function actor:getEncumbrance() return 1 end
function actor:getMaxEncumbrance() return 50 end
game.player = actor
colors.LIGHT_GREEN, colors.LIGHT_RED = {r=0,g=255,b=0}, {r=255,g=0,b=0}
game.__mod_info = {addons={}}
config.settings.tome = {tier_sorting=true}
local used
local function open()
	local d = Show.new("Bag",bag,function(o) return o ~= excluded end,function(o,i)
		assert(o == bag[i])
		used = o
	end,actor)
	game:registerDialog(d)
	d:toScreen(d.display_x,d.display_y,1)
	return d,d.c_inven.c_inven
end
local d,list = open()
assert(not list.list[1].tier)
game:unregisterDialog(d)

game.__mod_info.addons.inv_tiers = {short_name="inv_tiers",addon_version={1,2,0},superload=true}
d,list = open()
assert(not list.list[1].tier)
game:unregisterDialog(d)

-- Model a superload which supplies desktop columns only when none were passed.
game.__mod_info.addons.inv_tiers = {short_name="inv_tiers",addon_version={1,1,0},superload=true}
local generate = Inventory.generate
function Inventory:generate()
	self.columns = self.columns or {{name="T",display_prop="tier",sort="tier_sort",width=100}}
	return generate(self)
end
function Inventory:generateList() error("unsafe desktop generator") end
d,list = open()
local rows = list.list
assert(rows[1].object == rescue and rows[1].tier == "-" and rows[1].tier_sort == -1000000)
assert(rows[2].object == rune and rows[3].object == rare and rows[4].object == high)
assert(rows[#rows-2].object == low and rows[#rows-1].object == gem and rows[#rows].object == none)
assert(rows.chars[rows[1].char] == 1 and rows[4].tier_sort == -51015)
assert(#rows == #bag-1 and rows[4].tier == 5 and rows[4].item == 3)
assert(d.cur_item == rows[1] and d.c_desc.cur_item == rows[1].desc)
game:unregisterDialog(d)

local unknown = add("Secret",5)
function unknown:isIdentified() return false end
function unknown:getUnidentifiedName() return "Unidentified" end
function unknown:getName() error("identification leak") end
function unknown:getDesc() error("detail leak") end
local tinker = add("Part",2,"tinker","part",true)
local salve = add("Salve",3,"misc","salve",true)
local stone = add("Stone",1,"gem","red",true)
local sword = add("Sword",2,"weapon","longsword",true)
d,list = open()
local byObject = {}
for _,row in ipairs(list.list) do byObject[row.object] = row end
assert(byObject[unknown].tier == "-" and byObject[unknown].tier_sort == 0)
for _,o in ipairs{tinker,salve,stone} do assert(byObject[o].tier_sort == -1000000) end
assert(byObject[sword].tier_sort == -21010)
game:unregisterDialog(d)
for i=1,5 do table.remove(bag) end

config.settings.tome.tier_sorting = false
d,list = open()
local inv = d.c_inven
local u = d.ui_by_ui[inv]
local now = 1000
local function tap(x,y)
	x,y = d.display_x+u.x+math.floor(x),d.display_y+u.y+list.mouse.delegate_offset_y+math.floor(y)
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+100)
	now = now+1200
	d:toScreen(d.display_x,d.display_y,1)
end
local x,tier = 0
for i,c in ipairs(list.columns) do
	if c.display_prop == "tier" then tier = x+c.width/2 assert(list.list[1].cells[i].w <= c.width) end
	assert(c.width > 0)
	x = x+c.width
end
assert(tier and x+list.scrollbar.w <= list.w+1 and not list.hide_columns)
local h = list.row_height
assert(list.list[1].object == low)
tap(20,h*1.5)
assert(list.prevclick == 1)
tap(tier,h/2)
assert(list.list[1].object == rescue and not list.prevclick and not used)
assert(d.cur_item.object == low and list.list[list.sel] == d.cur_item and list.scrollbar.pos > 0)
local selected = list.list[list.sel]
list.prevclick, list.prevclick_item = list.sel, selected
tap(tier,h/2)
assert(list.sort_reverse and list.list[#list.list].object == rescue and not list.prevclick and not list.prevclick_item)
assert(list.list[list.sel] == selected and not used)
tap(tier,h/2)
assert(not list.sort_reverse and list.list[1].object == rescue and list.list[list.sel] == selected)
list:touchScroll(100000)
d:toScreen(d.display_x,d.display_y,1)
tap(20,h*1.5)
assert(d.cur_item.object == rescue and d.c_desc.cur_item == d.cur_item.desc and not used)
d:toggleMobileCompare()
assert(d.cur_item.object == rescue)
tap(20,h*1.5)
assert(used == rescue and bag[1] == low and bag[7] == rescue and not high.tier_sort)

-- Exercise the main bag with its own column definitions, selection and reflow.
local function noop() end
local font = core.display.newFont
core.display.newFont = function(path,size,...) return font(path or "test",size or 16,...) end
require "engine.interface.PlayerHotkeys"
game.tooltip = {erase=noop}
game.party = {countInventoryAble=function() return 1 end}
actor.name,actor.hotkey,actor.inven_def = "Hero",{},{{short_name="INVEN",name="Bag"}}
actor.equipdolls = {default={w=48,h=48,ix=3,iy=3,iw=42,ih=42,doll_x=100,doll_y=100,list={}}}
actor.attr,actor.toScreen = noop,noop
function actor:getInven(id) if id == 1 or id == "INVEN" then return bag end end
for _,o in ipairs(bag) do o.wornInven,o.canUseObject,o.toScreen = noop,noop,noop end
Inventory.default_tabslist = function()
	return {{kind="tools",filter=function() return true end,image="tools.png",desc="Tools"},
		{kind="all",filter="all",image="all.png",desc="All"}}
end
d = require("mod.dialogs.ShowEquipInven").new("Inventory",actor,nil,noop)
game:registerDialog(d)
d:toScreen(d.display_x,d.display_y,1)
inv,list = d.c_inven,d.c_inven.c_inven
u = d.ui_by_ui[inv]
tap(list.columns[1].width+list.columns[2].width/2,list.row_height/2)
assert(list.list[1].object == rescue)
list:touchScroll(100000)
d:toScreen(d.display_x,d.display_y,1)
tap(20,list.row_height*1.5)
assert(d.selected_obj == rescue and d.cur_item.item == 7 and d:getFocus() == inv)
resize(640,360)
d:_mobileReflow()
assert(d.c_inven.c_inven.list[1].object == rescue and d.selected_obj == rescue)
list = d.c_inven.c_inven
list:selectColumn(2, false, true)
assert(list.sort_reverse and list.list[list.sel].object == rescue)
resize(800,440)
d:_mobileReflow()
list = d.c_inven.c_inven
assert(list.sort_reverse and list.list[#list.list].object == rescue and d.selected_obj == rescue)
list:selectColumn(2, false, false)
assert(not list.sort_reverse and list.list[1].object == rescue)
local first, selected = list.list[1], list.sel
list:selectColumn(2,true,true)
assert(list.sort_reverse and list.list[1] == first and list.sel == selected)
list:selectColumn(2,false,true,true)
assert(list.sort_reverse and list.list[#list.list] == first and list.sel == selected)
print("PASS mobile inventory tiers")
