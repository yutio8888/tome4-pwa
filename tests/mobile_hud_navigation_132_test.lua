-- Real dialogs, widgets, mouse zones and touch routing with a headless display.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Map = {TERRAIN=1, TRAP=2, ACTOR=3, OBJECT=4, PROJECTILE=5}
package.loaded["engine.Map"] = Map
package.loaded["mod.class.uiset.Minimalist"] = {}
package.loaded["engine.HotkeysIconsDisplay"] = {}
local Mobile = require "mod.class.uiset.Mobile"
local Menu = require "mod.dialogs.MapMenu"
local Touch = require "engine.TouchManager"
local hud = setmetatable({_isFreePanActive=function() return false end}, {__index=Mobile})
local visited, path, moved, target
local now = 1000
local function gesture(d, widget, y, dy, x, fling)
	local u = assert(d.ui_by_ui[widget])
	x, y = d.display_x + u.x + (x or 24), d.display_y + u.y + y
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	if dy then Touch:onTouchMotion(d.mouse, 1, x, y+dy, 0, dy, 1, 1, now+60) end
	Touch:onTouch(d.mouse, 1, x, y+(dy or 0), 0, 0, 0, true, false, 1, now+(fling and 80 or 320))
	now = now + 600
end

local function flingAndStop(d, list)
	gesture(d,list,list.h-5,-55,nil,true)
	assert(Touch.inertia[list])
	gesture(d,list,20)
	assert(not Touch.inertia[list] and game:hasDialog(d))
	gesture(d,list,20,nil,list.w-2)
	assert(game:hasDialog(d) and not visited and not moved and not path)
end

local function check(d)
	local safe = util.getHudSafeArea()
	assert(d.display_x >= safe.x and d.display_y >= safe.y)
	assert(d.display_x+d.w <= safe.x+safe.w and d.display_y+d.h <= safe.y+safe.h)
	local zone = assert(d.mouse:getZone("dialog_body"))
	assert(zone.x1 == d.display_x and zone.y1 == d.display_y and zone.x2 == zone.x1+d.w and zone.y2 == zone.y1+d.h)
	local body = d.uis[1].ui
	assert(zone.touch_resolver(zone.x1+d.ix+20, zone.y1+d.iy+10).widget == body)
	for _, u in ipairs(d.uis) do
		assert(u.x >= d.ix and u.y >= d.iy and u.x+u.ui.w <= d.ix+d.iw and u.y+u.ui.h <= d.iy+d.ih)
	end
	if d.b_close then
		assert(d.b_close.h >= util.dp(44) and d.b_close.w >= util.dp(44))
		assert(d.uis[1].y+body.h < d.uis[2].y)
	else
		assert(body.h == body.max_display*body.fh)
	end
	d:toScreen(d.display_x, d.display_y, 1)
end

local function layout(d)
	check(d)
	local w, h = d.w, d.h
	d:reclampToSafeArea()
	assert(d.w == w and d.h == h)
	check(d)
	resize(800, 440)
	d:reclampToSafeArea()
	check(d)
end

util.getHudSafeArea = function() return {x=65, y=18, w=game.w-87, h=game.h-31} end
package.loaded["engine.Astar"] = {new=function() return {calc=function(_, sx, sy, x, y, seen, _, walk)
	assert(not seen and type(walk) == "function")
	return {{x=x, y=y}}
end} end}
local function setup(w,h,scale,locale,mobile)
	Touch:cancelAll("dialog_change")
	reset(w,h,scale,mobile,locale)
	visited, path, moved, target = nil, nil, nil, nil
	local stores, destinations = {}, {}
	local name = locale == "zh_CN" and ("古老的远方城镇"):rep(12) or ("Ancient land beyond the mountains "):rep(9)
	for i=1,18 do
		local entity = {store={}, is_store=true, block_move=function(_, x) visited=x end}
		local label = (i <= 3 or i == 18) and name or "Shop "..i
		stores[i] = {name=label, count=2, x=i, y=2, entity=entity, layer=Map.TRAP}
		destinations[i] = {name=label, dir="NW", steps=i, is_town=true, x=i, y=2, change_zone="town"}
	end
	Mobile.collectPeacefulTownStores = function() return stores end
	Mobile.collectWorldmapGotoDestinations = function() return destinations end
	game.level = {entities={}, map=setmetatable({w=40,h=40,seens=function() return true end}, {
		__call=function(_,x,y,layer)
			if layer == Map.TERRAIN then return {change_zone="town"} end
			if layer == Map.TRAP then return stores[x].entity end
		end})}
	game.player = {x=1,y=1,runFollow=function(_,p) path=p end, mouseMove=function(_,x,y,force) moved={x,y,force} end}
	game.targetMode = function(_, active) target=active end
	game.zone = {wilderness=true}
end

for _, v in ipairs{{800,480,1.5},{960,540,2},{1280,720,2.5},{2400,1080,2.625}} do
	for _, locale in ipairs{"en_US","zh_CN"} do
		local function start() setup(v[1],v[2],v[3],locale,true) end
		start()
		local help = hud:openTouchHelp()
		assert(help == hud:openTouchHelp())
		layout(help)
		local text = help.c_help_text
		gesture(help,text,100,-55)
		assert(text.scrollbar.pos > 0 and text.dest_area.h == text.h)
		gesture(help,help.b_close,20)
		assert(not game:hasDialog(help))
		help = hud:openTouchHelp()
		assert(help.c_help_text.scrollbar.pos == 0)
		help.key:triggerVirtual("EXIT")

		for _, town in ipairs{true,false} do
			start()
			if town then game.zone={town=true} end
			local function open() return town and hud:openTownStoresDialog() or hud:openWorldmapGotoDialog() end
			local d = open()
			layout(d)
			local list = d.c_stores or d.c_dests
			local last = list.list[18]
			assert(#last._texs > 1)
			if town then assert(last.name:find(" (2)",1,true))
			else assert(last.label:find("\n#LIGHT_BLUE#NW · 18",1,true)) end
			flingAndStop(d,list)
			assert(list.scroll > 0 and game:hasDialog(d) and not visited and not path)
			list:touchScroll(list.scroll-list.list[4].start_h+3)
			gesture(d,list,1)
			assert(game:hasDialog(d))
			list:touchScroll(-99999)
			assert(list.scroll+list.h == last.start_h+last.fh)
			gesture(d,list,list.h-12)
			assert(not game:hasDialog(d))
			if town then assert(visited == 18) else assert(path[1].x == 1 and path[2].x == 18) end
			visited, path = nil,nil
			d = open()
			gesture(d,d.b_close,20)
			assert(not game:hasDialog(d) and not visited and not path)
		end

		start()
		local extra = {}
		for i=1,18 do extra[i]={name="Extra "..i, fct=function() visited=i end} end
		local d = Menu.new(game.w,game.h,5,6,extra)
		game:registerDialog(d)
		layout(d)
		local list = d.c_list
		flingAndStop(d,list)
		gesture(d,list,list.h-5,-list.fh)
		assert(list.scroll > 1 and not moved and not visited)
		list:touchScroll(-99999)
		gesture(d,list,list.h-10)
		assert(game:hasDialog(d) and not moved)
		gesture(d,list,list.h-list.fh-10)
		assert(moved[1]==5 and moved[2]==6 and moved[3] and not target)
		d = Menu.new(0,0,5,6,extra)
		game:registerDialog(d)
		check(d)
		d.mouse:receiveMouse("right",d.display_x+20,d.display_y+d.iy+10,false)
		d.mouse:receiveMouse("right",d.display_x+20,d.display_y+d.iy+10,true)
		assert(not game:hasDialog(d) and not visited)
	end
end
-- A fling with no room left in its direction must not cost a tap.
for _, mode in ipairs{"short", "top", "bottom"} do
	for _, map in ipairs{false,true} do
		setup(960,540,2,"en_US",true)
		local d
		if map then
			local extra = {}
			for i=1,mode == "short" and 1 or 18 do
				extra[i]={name="Extra "..i, fct=function() visited=i end}
			end
			d = Menu.new(300,300,5,6,extra)
			game:registerDialog(d)
		else
			local first = Mobile.collectWorldmapGotoDestinations()[1]
			if mode == "short" then Mobile.collectWorldmapGotoDestinations=function() return {first} end end
			d = hud:openWorldmapGotoDialog()
		end
		local list = d.c_list or d.c_dests
		local bottom = mode == "bottom"
		if bottom then list:touchScroll(-99999) end
		gesture(d,list,bottom and list.h-5 or 5,bottom and -55 or 55,nil,true)
		assert(Touch.inertia[list])
		gesture(d,list,bottom and (list.h-10-(list.fh or 0)) or 10)
		assert(not game:hasDialog(d))
		if map then
			assert((bottom and moved) or (not bottom and visited == 1))
		else
			assert(path[2].x == (bottom and 18 or 1))
		end
	end
end

-- Keep keyboard selections visible but do not undo a deliberate scroll.
for _, away in ipairs{false,true} do
	setup(2400,1080,2,"en_US",true)
	local d = hud:openWorldmapGotoDialog()
	for i=1,6 do d.c_dests.key:triggerVirtual("MOVE_DOWN") end
	if away then d.c_dests:touchScroll(-99999) end
	resize(800,440)
	d:reclampToSafeArea()
	local list = d.c_dests
	local item = list.list[7]
	assert(list.sel == 7 and list.scroll == list.scrollbar.pos)
	if away then assert(list.scroll >= item.start_h + item.fh)
	else assert(list.scroll <= item.start_h and list.scroll + list.h >= item.start_h + item.fh) end
	d.key:triggerVirtual("EXIT")

	setup(2400,1080,2,"en_US",true)
	local extra = {}
	for i=1,18 do extra[i]={name="Extra "..i, fct=function() visited=i end} end
	d = Menu.new(300,300,5,6,extra)
	game:registerDialog(d)
	list = d.c_list
	for i=1,6 do list.key:triggerVirtual("MOVE_DOWN") end
	if away then
		list.key:triggerVirtual("MOVE_UP")
		list:touchScroll(-99999)
	end
	resize(800,440)
	d:reclampToSafeArea()
	assert(list.sel == (away and 6 or 7) and list.scrollbar.pos == list.scroll - 1)
	if away then assert(list.scroll > 6)
	else assert(list.scroll <= 7 and list.scroll + list.max_display > 7) end
	assert(not visited and not moved)
	d.key:triggerVirtual("EXIT")
end

-- A real generated talent row previews the original map spot, including
-- after reflow. Cancelling clears targeting without firing the talent.
setup(1280,720,2.5,"en_US",true)
game.zone = {}
game.uiset = hud
local talent = {id=1, name="Bolt", mode="activated", requires_target=true,
	display_entity={getDisplayString=function() return "" end}}
local p = game.player
p.talents, p.nb_hotkey_pages, p.hotkey = {[1]=1}, 1, {}
function p:getTalentFromId() return talent end
function p:getTalentDisplayName(t) return t.name end
function p:getTalentTarget() return {type="bolt",range=7} end
function p:getTalentRange() return 7 end
function p:getTalentRadius() return 0 end
function p:isTalentCoolingDown() return false end
function p:preUseTalent() return true end
function p:getTalentRequiresTarget() return true end
local spot, fired
game.target = {setSpot=function(_,x,y,how) spot={x,y,how} end}
function p:useTalent(id, _, _, _, actor) fired={id,actor} end
local function preview()
	local d = Menu.new(300,300,5,6)
	game:registerDialog(d)
	d.c_list.key:triggerVirtual("MOVE_UP")
	assert(target and spot[1]==5 and spot[2]==6 and spot[3]=="forced")
	return d
end
local menu = preview()
resize(800,480)
menu:reclampToSafeArea()
assert(target and menu.list[menu.c_list.sel].talent == talent)
menu.key:triggerVirtual("EXIT")
assert(not fired and not target and not game:hasDialog(menu))
menu = preview()
menu.c_list:touchScroll(-9999)
gesture(menu,menu.c_list,menu.c_list.h-10)
assert(fired[1]==1 and fired[2].x==5 and fired[2].y==6 and not target)

setup(1280,720,1,"en_US",false)
local desktop = Menu.new(500,300,5,6,{name="Extra",fct=function() visited=true end})
game:registerDialog(desktop)
desktop.c_list.key:triggerVirtual("ACCEPT")
assert(visited and not moved)
print("Mobile HUD navigation passed")
