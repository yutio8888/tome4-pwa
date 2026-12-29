-- Use the shared headless display, real UI classes and the production input path.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end

local Dialog = require "engine.ui.Dialog"
local ListColumns = require "engine.ui.ListColumns"
local TextzoneList = require "engine.ui.TextzoneList"
local Touch = require "engine.TouchManager"
local now = 1000

local fullScreen = core.display.getSafeArea
function core.display.getSafeArea()
	local w, h = core.display.size()
	return 48, 16, w-72, h-40, 48, 16, 24, 24, 40, 0, w-40, h
end

local function open(d, reflow)
	assert(d:isClassName(Dialog._NAME) and d.c_list:isClassName(ListColumns._NAME))
	if util.isMobileUI() then
		Touch:cancelAll("dialog_change")
		local iw, ih, w, h = d.iw, d.ih, d.w, d.h
		d:reclampToSafeArea()
		assert(d.w == w and d.h == h and d.iw == iw and d.ih == ih, d.title .. " changed on registration")
		assert(d:canMobileTapOutsideClose())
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
	if not reflow then game:registerDialog(d) end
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

local function row(d, list, i, x)
	local columns = list:isClassName(ListColumns._NAME)
	local top = columns and (list.hide_columns and 0 or list.max_h_columns) or 0
	local h = columns and list.row_height or list.fh
	local y = top + math.floor((i - 0.5) * h)
	assert(y < list.h)
	click(d, list, x or 16, y)
end

-- Long presses send only motion. Check the selection before another draw or tap.
local function preview(d, i, hold)
	local list = d.c_list
	local u = d.ui_by_ui[list]
	local x = d.display_x + u.x + 32
	local y = d.display_y + u.y + list.max_h_columns + math.floor((i - 0.5) * list.row_height)
	if hold then
		Touch:onMouseHandlerChanged(d.mouse)
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 800)
		now = now + 1300
	else
		d.mouse:receiveMouseMotion("none", x, y, 0, 0)
	end
	assert(list.sel == i)
end

local function scrollDesc(d, item)
	local desc = d.c_desc
	assert(desc:isClassName(TextzoneList._NAME) and desc.cur_item == item and desc.dest_area.h == desc.h)
	assert(desc.scrollbar and desc.scrollbar.max > 0 and desc.scrollbar.pos == 0)
	local x = d.display_x + d.ui_by_ui[desc].x + 50
	local y = d.display_y + d.ui_by_ui[desc].y + 100
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	Touch:onTouchMotion(d.mouse, 1, x, y - 48, 0, -48, 1, 1, now + 50)
	Touch:onTouch(d.mouse, 1, x, y - 48, 0, 0, 0, true, false, 1, now + 300)
	now = now + 500
	assert(desc.scrollbar.pos == math.min(48,desc.scrollbar.max) and desc.cur_item == item and game:hasDialog(d))
	local zone = desc.mouse.areas[1]
	zone.touch_scroll(-100000)
	assert(desc.scrollbar.pos == desc.max_h - desc.h)
	zone.touch_scroll(100000)
	assert(desc.scrollbar.pos == 0)
end

local Ingredients = require "mod.dialogs.ShowIngredients"
local Weapon = require "mod.dialogs.SentientWeapon"

local function shrink(d)
	resize(800,480)
	d:reclampToSafeArea()
	open(d, true)
end

local function ingredients(mobile, small)
	local entity = {getDisplayString=function(_, rich) assert(rich) return tstring{{"uid", 1}} end}
	local party = {ingredients={}}
	for i=1,30 do party.ingredients[i] = i end
	party.ingredients[30] = 123456789
	party.ingredients[31] = -1
	function party:getIngredient(i)
		return {name=("Very long ingredient 材料名称 %02d"):format(32-i), type="An unusually long category 类别名称很长 "..i,
			display_entity=entity, desc=function() return ("Long description 材料说明 "):rep(250).."END" end}
	end
	local d = open(Ingredients.new(party))
	local list, desc = d.c_list, d.c_desc
	assert(desc.cur_item == list.list[1])
	if mobile then
		preview(d,2,true)
		assert(desc.cur_item == list.list[2], "long press left stale ingredient details")
		preview(d,1,false)
		assert(desc.cur_item == list.list[1], "hover left stale ingredient details")
		local function sort(i)
			local z = assert(list.mouse:getZone("column header"..i))
			click(d,list,(z.x1+z.x2)/2,(z.y1+z.y2)/2)
			assert(list.cur_col == i and desc.cur_item == list.list[list.sel])
		end
		row(d,list,2)
		assert(desc.cur_item == list.list[2])
		scrollDesc(d,list.list[2])
		sort(2)
		sort(1)
		sort(3)
		assert(list.list[2].nb == "2" and list.list[30].nb == "123456789" and list.list[31].nb == "inf")
		sort(3)
		assert(list.list[1].nb == "inf")
		sort(3)
		local z = assert(list.mouse:getZone("list area"))
		local x = d.display_x + d.ui_by_ui[list].x + 45
		local y = d.display_y + d.ui_by_ui[list].y + list.h - 20
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
		Touch:onTouchMotion(d.mouse, 1, x, y-90, 0, -90, 1, 1, now+50)
		Touch:onTouch(d.mouse, 1, x, y-90, 0, 0, 0, true, false, 1, now+300)
		now = now + 500
		assert(list.scrollbar.pos > 0 and list.sel == 2 and desc.cur_item == list.list[2])
		z.touch_scroll(-100000)
		d:toScreen(d.display_x,d.display_y,1)
		click(d,list,30,list.h - list.row_height/2)
		local last = list.list[31]
		assert(list.sel == 31 and desc.cur_item == last)
		if not small then shrink(d) end
		assert(list.sel == 31 and desc.cur_item == last and list.cur_col == 3)
		click(d,list,30,list.h - list.row_height/2)
		assert(list.sel == 31 and desc.cur_item == last)
		assert(list.scrollbar.h == list.h-list.row_height)
		assert(list:rowAtY(list.h-1) == 31)
		scrollDesc(d,last)
		local text = {}
		for _, line in ipairs(desc.list) do text[#text+1] = line.text end
		for _, field in ipairs{last.label,last.cat,"inf","END"} do assert(table.concat(text):find(field,1,true),field) end
		list.key:triggerVirtual("MOVE_UP")
		assert(desc.cur_item == list.list[30])
		local found
		for _, line in ipairs(desc.list) do
			if line.text:find("123456789",1,true) then found = true end
		end
		assert(found)
		click(d,list,30,list.h - list.row_height/2)
		assert(list.sel == 31)
		d:generateList()
		assert(list.sel == 1 and list.scrollbar.pos == 0 and list.cur_col == 3)
		assert(desc.cur_item == list.list[1] and desc.cur_item.nb == "1")
		d:toScreen(d.display_x,d.display_y,1)
		preview(d,2,false)
		assert(desc.cur_item == list.list[2])
		list:setList({})
		assert(not desc.cur_item and #desc.list == 0 and desc.scrollbar.max == 0)
		click(d,list,20,list.h-5)
		assert(not desc.cur_item)
		party.ingredients = {[31]=-1}
		d:generateList()
		assert(desc.cur_item == list.list[1])
		click(d,list,20,list.h-5)
		assert(desc.cur_item == list.list[1])
	end
	d.key:triggerVirtual("EXIT")
	if mobile then
		party.ingredients = {}
		d = open(Ingredients.new(party))
		assert(not d.c_desc.cur_item)
		d.key:triggerVirtual("EXIT")
	end
end

local function weapon(mobile, small)
	local stats = {combat_spellpower=12,combat_spellcrit=4}
	local obj = {name="Voice of Telos",unused_stats=2,wielder=stats,combat={},
		factory_settings={mins={combat_spellpower=9,combat_spellcrit=4},maxes={combat_spellpower=21,combat_spellcrit=5}}}
	local inv, finished = {}, 0
	function game.player:clone() return {} end
	function game.player:getInven(id) assert(id=="MAINHAND") return inv end
	function game.player:takeoffObject(i,n) assert(i==inv and n==1) return obj end
	function game.player:addObject(i,o) assert(i==inv and o==obj) finished=finished+1 end
	local d = open(Weapon.new{actor=game.player,o=obj})
	local list = d.c_list
	local denied = 0
	function d:simplePopup() denied=denied+1 end
	if mobile then
		assert(list.mouse:getZone("list area").y2 == list.h)
		obj.factory_settings.maxes.combat_spellcrit = 6
		preview(d,2,true)
		assert(d.sel==2 and d.c_points.text:find("Spellcrit") and obj.unused_stats==2)
		for i=1,2 do
			click(d,d.b_inc)
			assert(stats.combat_spellpower==12 and stats.combat_spellcrit==4+i and obj.unused_stats==2-i)
		end
		for i=1,2 do
			click(d,d.b_dec)
			assert(stats.combat_spellpower==12 and stats.combat_spellcrit==6-i and obj.unused_stats==i)
		end
		obj.factory_settings.maxes.combat_spellcrit = 5
		preview(d,1,false)
		assert(d.sel==1 and d.c_points.text:find("Spellpower"))
		click(d,d.b_inc)
		assert(stats.combat_spellpower==15 and stats.combat_spellcrit==4)
		click(d,d.b_dec)
		assert(stats.combat_spellpower==12 and stats.combat_spellcrit==4)
		row(d,list,2)
		row(d,list,2)
		assert(d.sel==2 and list.sel==2 and obj.unused_stats==2 and d.c_points.text:find("Spellcrit"))
		if not small then shrink(d) end
		assert(d.sel==2 and list.sel==2 and d.id=="combat_spellcrit")
		preview(d,1,true)
		assert(d.id=="combat_spellpower")
		preview(d,2,false)
		assert(d.id=="combat_spellcrit")
		assert(list.row_height >= list.font_h and list.h >= list.row_height * 2)
		assert(d.b_inc.h >= util.dp(44))
		if list.h > 2*list.row_height+2 then click(d,list,10,list.h-1) end
		click(d,d.b_dec)
		assert(denied==1)
		click(d,d.b_inc)
		assert(stats.combat_spellcrit==5 and list.list[2].val==5 and obj.unused_stats==1 and list.sel==2)
		click(d,d.b_inc)
		assert(denied==2)
		click(d,d.b_dec)
		assert(stats.combat_spellcrit==4 and obj.unused_stats==2 and d.sel==2)
		list.key:triggerVirtual("MOVE_UP")
		assert(d.sel==1 and d.c_points.text:find("Spellpower"))
		click(d,d.b_dec)
		assert(stats.combat_spellpower==9 and obj.unused_stats==3)
		click(d,d.b_inc)
		assert(stats.combat_spellpower==12 and obj.unused_stats==2)
	else
		assert(not d.b_inc and list.all_clicks)
		row(d,list,1)
		assert(stats.combat_spellpower==15)
		local u = d.ui_by_ui[list]
		local x, y = d.display_x + u.x + 16, d.display_y + u.y + list.row_height * 1.5
		d.mouse:receiveMouse("right", x, y, false)
		d.mouse:receiveMouse("right", x, y, true)
		assert(stats.combat_spellpower==12)
	end
	list.key:triggerVirtual("MOVE_RIGHT")
	list.key:triggerVirtual("MOVE_RIGHT")
	list.key:triggerVirtual("MOVE_RIGHT")
	assert(stats.combat_spellpower==18 and obj.unused_stats==0 and denied==(mobile and 3 or 1))
	list.key:triggerVirtual("MOVE_LEFT")
	assert(stats.combat_spellpower==15 and obj.unused_stats==1)
	if mobile then click(d,d.b_done) else list.key:triggerVirtual("ACCEPT") end
	assert(finished==1 and not game:hasDialog(d))
end

local function exercise(w,h,scale,mode,font)
	for _, test in ipairs{ingredients,weapon} do
		reset(w,h,scale,mode~="desktop","en_US",font)
		config.settings.mobile_edge_mode = mode
		test(util.isMobileUI(), w==800)
		assert(#game.dialogs==0)
	end
	print("PASS", w,h,scale,mode,font)
end
for _, mode in ipairs{"cutout","safe"} do
	for _, font in ipairs{100,150} do
		exercise(800,480,1.5,mode,font)
		exercise(960,540,2,mode,font)
		exercise(1280,720,2.5,mode,font)
		exercise(2400,1080,2.625,mode,font)
	end
end
core.display.getSafeArea = fullScreen
exercise(800,480,1.5,"safe",150)
exercise(1280,720,2.5,"safe",100)
exercise(1920,1080,1,"desktop",100)
