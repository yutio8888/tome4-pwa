local print = print
-- Exercise production store actions, inventory transfer, and both popup layouts.
local function read(path)
	local f = assert(io.open(path))
	local text = f:read("*a")
	f:close()
	return text
end

-- Reuse just the setup from the store suite, without running its cases.
local fixture = read("tests/mobile_store_ui_90_test.lua")
local prefix = fixture:sub(1, assert(fixture:find("local function clickInventoryRow", 1, true))-1)
local reset, makeActor, makeObj, click, resize = assert(loadstring(prefix .. [[
return resetEnv, makeActorAndStore, makeObj, clickWidgetCenter, function(w)
	mock_safe.w = w
	game.w = w
end
]]))()

package.loaded["engine.Shader"] = {}
function require_first(name)
	if name == "mod.dialogs.ShowStore" then return require(name) end
	return {}
end
package.loaded["engine.DebugConsole"] = {}
package.loaded.tween = {}
core.display.getModesList = function() return {} end
local Game = require "engine.Game"
local Store = require "mod.class.Store"
local Inventory = require "engine.interface.ActorInventory"
local Object = require "engine.Object"
assert(loadstring(assert(read("game/engines/default/engine/utils.lua"):match("function math.round%b().-\nend"))))()

-- Use the game's object pricing and actor money changes without loading a world.
local function method(class, name)
	local code = read("game/modules/tome/class/"..class..".lua")
	local body = assert(code:match("function _M:"..name.."%b().-\nend"))
	local methods = {}
	setfenv(assert(loadstring(body)), setmetatable({_M=methods}, {__index=_G}))()
	return methods[name]
end
local getPrice = method("Object", "getPrice")
local incMoney = method("Actor", "incMoney")
world = {gainAchievement=function() end}

local function item(name, price)
	local o = makeObj(name, {cost=price})
	o.stacking = name
	o.getPrice = getPrice
	o.check = function() end
	o.identify = function(self) self.identified = true end
	o.getTypeOrder = function() return 1 end
	o.getSubtypeOrder = o.getTypeOrder
	o.getNumber, o.forAllStack = Object.getNumber, Object.forAllStack
	return setmetatable(o, {__index=Object})
end

local function holder(actor, methods)
	setmetatable(actor, {__index=methods})
	local get = actor.getInven
	actor.getInven = function(self, id)
		if type(id) == "table" then return id end
		return get(self, id)
	end
	actor.invenStackLimit = function() return 99 end
	actor.onAddObject = function() end
	actor.onRemoveObject = function() end
end

local function trial(narrow, buy, route)
	local g = reset(narrow and 400 or 960, 740, 2)
	g.registerDialog, g.unregisterDialog, g.hasDialog = Game.registerDialog, Game.unregisterDialog, Game.hasDialog
	g.hasEntity = function() return true end
	local single = route:match("^single")
	local target, other = item("A", 3), item("B", 40)
	local middle, top = item("A", 7), item("A", 11)
	if not single then target.stacked = {middle, top} end
	local src, dest = {target, other, max=50}, {max=50}
	local actor, store = makeActor{bag_inv=buy and dest or src, store_inv=buy and src or dest, money=100}
	holder(actor, Inventory)
	holder(store, Store)
	actor.level = 10
	actor.incMoney = incMoney
	g.playSound = function() end
	store.store.buy_percent, store.store.sell_percent = 100, 100
	store.allow_sell, store.allow_buy = true, true
	g.player = actor
	store:interact(actor)
	local d = assert(g.dialogs[1])
	if not buy then d:setMobileViewMode("inven") end
	local pane = buy and d.c_store or d.c_inven
	d:mobileSelectFrom(buy and "store" or "inven", pane.inven_list[1])
	assert(d.selected_obj == target)
	assert(not d.b_mobile_trade.disabled)
	click(d, d.b_mobile_trade)
	local q = assert(g.dialogs[2])
	local function unchanged()
		assert(#g.dialogs==1 and g.dialogs[1]==d)
		assert(#dest==0 and actor.money==100 and target:getNumber()==3)
	end
	if not single then
		assert(q.c_box)
		q.c_box.text, q.c_box.number = "2", 2
		if route=="quantity_cancel" then
			q:cancelclick()
			unchanged()
			return
		end
		if route=="quantity_money" then
			actor:incMoney(-95)
			assert(q:okclick())
			assert(#g.dialogs==1 and actor.money==5 and #dest==0 and target:getNumber()==3)
			return
		end
		if route=="quantity_swap" then src[1],src[2] = other,target end
		assert(q:okclick())
	end
	local p = assert(g.dialogs[2])
	local primary, cancel = p.uis[2].ui, p.uis[3].ui
	assert((p.uis[2].hcenter~=nil)==narrow, "unexpected layout")
	local quote = single and 3 or 18
	assert(p.uis[1].ui.text:find(("%.2f gold"):format(quote),1,true))
	if route=="reflow" or route=="reflow_valid" then
		resize(narrow and 960 or 400)
		d:reclampToSafeArea()
		p:reclampToSafeArea()
		assert(d.selected_obj==target, "lost selection during reflow")
		assert((p.uis[2].hcenter~=nil)~=narrow and p.uis[2].ui==primary and p.uis[3].ui==cancel)
	end
	if route=="single_cancel" then
		click(p,cancel)
		assert(#g.dialogs==1 and actor.money==100 and #dest==0 and src[1]==target)
		return
	end
	if route=="cancel" or route=="exit" then
		if route=="cancel" then click(p,cancel) else p.key:triggerVirtual("EXIT") end
		unchanged()
		return
	end
	if route=="price" or route=="reflow" or route=="key_price" then top.cost=17 end
	if route=="single_price" then target.cost=4 end
	if route=="dead" then actor.dead=true end
	if route=="tag" then target.__tagged=true end
	if route=="money" then actor:incMoney(-95) end
	if route=="swap" then src[1],src[2] = other,target end
	if route=="shrink" then target.stacked=nil end
	if route=="replace" then src[1]=item("A",3) end
	local money, count = actor.money, target:getNumber()
	local valid = route=="valid" or route=="single" or route=="swap" or route=="quantity_swap" or route=="reflow_valid"
	if route=="key_price" then primary.key:triggerVirtual("ACCEPT") else click(p,primary) end
	local moved = dest[1] and dest[1]:getNumber() or 0
	print(narrow and "stacked" or "row", buy and "buy" or "sell", route, money, actor.money, count, moved, p._te4_store_guarded)
	assert(not g:hasDialog(p))
	if valid then
		assert(moved==(single and 1 or 2) and actor.money==money+(buy and -quote or quote))
		if single then
			assert(dest[1]==target and src[1]==other)
		else
			assert(dest[1]==top and dest[1].stacked[1]==middle)
			assert(src[1]==target and src[2]==other and target:getNumber()==1)
			assert(d.selected_obj==target, "lost selection")
		end
	else
		assert(#dest==0 and actor.money==money and target:getNumber()==count, "invalid trade committed")
	end
end

local total, failures = 0, 0
for _, narrow in ipairs{false,true} do
	for _, buy in ipairs{true,false} do
		for _, route in ipairs{"single","valid","quantity_cancel","exit","cancel","swap","quantity_swap",
			"replace","shrink","price","single_price","key_price","reflow","reflow_valid","dead",buy and "money" or "tag",buy and "quantity_money" or "single_cancel"} do
			total = total+1
			local ok, err = pcall(trial,narrow,buy,route)
			if not ok then
				failures = failures+1
				print("FAIL",narrow,buy,route,err)
			end
		end
	end
end
print("Trade confirmation",total-failures,total)
assert(failures==0)
