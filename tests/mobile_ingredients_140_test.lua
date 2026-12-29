-- Real Dialog, ListColumns, TextzoneList, Button and TouchManager on a headless display.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Ingredients = require "mod.dialogs.ShowIngredients"
local Touch = require "engine.TouchManager"
local I18N = require "engine.I18N"
local Base = require "engine.ui.Base"
local Button = require "engine.ui.Button"

local KeyBind = require "engine.KeyBind"
KeyBind:defineAction{type="ACCEPT", name="Accept", default={"sym:_RETURN:false:false:false:false"}}
KeyBind:defineAction{type="EXIT", name="Exit", default={"sym:_ESCAPE:false:false:false:false"}}

local function press(d, key)
	d.key:receiveKey(assert(d.key[key]),false,false,false,false)
end

local function translations(path, pattern)
	local f = assert(io.open(path))
	local chunk = assert(f:read("*a"):match(pattern))
	f:close()
	setfenv(assert(loadstring(chunk)), {t=function(...) I18N:t("zh_hans", ...) end})()
end
translations("game/engines/default/data/locales/engine/zh_hans.lua", '(t%("Close", [^\n]+)')
translations("game/modules/tome/data/locales/zh_hans.lua", 'section "mod%-tome/dialogs/ShowIngredients.lua"(.-)\nsection ')

local now = 1000
local function gesture(d, w, y, dy, xoffset, blank)
	local u = d.ui_by_ui[w]
	local x = d.display_x + u.x + math.floor(xoffset or w.w/2)
	y = d.display_y + u.y + math.floor(y or w.h/2)
	local hit = d.mouse:getZone("dialog_body").touch_resolver(x,y)
	if blank then assert(not hit.widget and hit.owner==d) else assert(hit.widget==w) end
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	if dy then
		y = y + dy
		Touch:onTouchMotion(d.mouse,1,x,y,0,dy,1,1,now+50)
	end
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+(dy and 300 or 40))
	now = now + 500
end

local function geometry(d)
	local l,t,b = d.c_list,d.c_desc,d.b_close
	local a,p,q = d.ui_by_ui[l],d.ui_by_ui[t],d.ui_by_ui[b]
	assert(l.h == d.ih and a.x+l.w < p.x and p.y == a.y)
	assert(t.h >= 3*t.font_h and t.h%t.font_h == 0 and t.h == t.dest_area.h)
	assert(p.y+t.h+util.dp(6) <= q.y and q.y+b.h == a.y+l.h)
	assert(q.x >= p.x and q.x+b.w == p.x+t.w)
	assert(b:isClassName(Button._NAME) and b.w == b.force_w+16 and b.h >= util.dp(46))
	assert(b.force_w >= b.iw and b.w >= util.dp(48))
	local safe = util.getHudSafeArea()
	assert(d.display_x+a.x >= safe.x and d.display_x+q.x+b.w <= safe.x+safe.w)
	assert(d.display_y+q.y+b.h <= safe.y+safe.h)
	assert(d:getFocus() == l and l.focused)
end

local function run(w,h,scale,zh,zoom)
	local lc = zh and "zh_hans" or "en_US"
	reset(w,h,scale,true,lc,140)
	I18N:setLocale(lc)
	config.settings.screen_zoom = zoom or 1
	config.settings.mobile_edge_mode = "cutout"
	core.display.getBreakTextAllCharacter = function() return zh end
	core.display.getSafeArea = function()
		-- Android supplies logical coordinates after scaling the 121px cutout.
		local x = zoom and math.ceil(121/zoom) or 24
		return x,0,game.w-x,game.h,x,0,0,0,x,0,game.w-x,game.h
	end
	local entity = {getDisplayString=function(_,rich) assert(rich) return tstring{{"uid",71}} end}
	local party = {ingredients={}}
	for i=1,32 do party.ingredients[i] = i end
	local body = (zh and "材料的完整说明。" or "Élément"):rep(45)..("\nMore"):rep(48).."#GREEN#END#LAST#"
	function party:getIngredient(i)
		return {display_entity=entity, name=(zh and "材料" or "Ash")..("%02d"):format(i),
			type=zh and "器官" or "Organ", desc=body}
	end
	game.mouse:registerZone(0,0,w,h,function() error("touch leaked to the game") end)
	local unregister = game.unregisterDialog
	function game:unregisterDialog(d)
		assert(self:hasDialog(d))
		Touch:onMouseHandlerChanged(self.mouse)
		return unregister(self,d)
	end
	local function open()
		Touch:cancelAll("dialog_change")
		local d = Ingredients.new(party)
		game:registerDialog(d)
		Touch:onMouseHandlerChanged(d.mouse)
		d:toScreen(d.display_x,d.display_y,1)
		geometry(d)
		return d
	end
	-- The fixture duplicates an oversized raw line for every visual row.
	-- Inspect the actual string handed to the font before that approximation.
	local font = Base.font
	local draw, text = font.draw
	function font:draw(str, ...)
		if str:find("#ANTIQUE_WHITE#",1,true) then text = str end
		return draw(self,str,...)
	end
	local d = open()
	font.draw = draw
	local l,t,b = d.c_list,d.c_desc,d.b_close
	assert(b.text == (zh and "关闭" or "Close"))
	assert(t.cur_item == l.list[1] and t.scrollbar.pos == 0)
	if zoom then assert(util.dp(104)==195 and t.w > d.iw*0.46) end
	assert(t.list[1].text == "#GOLD##UID:71:0#"..l.list[1].label)
	assert(text:find(_t"Quantity"..": #WHITE#1",1,true) and text:find(_t"Category",1,true))
	assert(text:find("\n\n#ANTIQUE_WHITE#",1,true))
	local para = assert(text:match("#ANTIQUE_WHITE#(.*)"))
	if zh then assert(para==body)
	else assert(para:find("\n",1,true) < para:find("\nMore",1,true) and para:gsub("\n","")==body:gsub("\n","")) end

	gesture(d,t)
	gesture(d,t,t.h+2,nil,nil,true)
	gesture(d,b,nil,-90)
	local u = d.ui_by_ui[b]
	d.mouse:receiveMouseMotion("none",d.display_x+u.x+10,d.display_y+u.y+10,0,0)
	assert(d:getFocus()==l and l.focused)
	press(d,"_TAB")
	assert(d:getFocus()==t and t.focused)
	press(d,"_PAGEDOWN")
	assert(t.scrollbar.pos==math.min(t.h,t.scrollbar.max) and t.scrollbar.pos>0)
	d.mouse:receiveMouseMotion("none",d.display_x+u.x+10,d.display_y+u.y+10,0,0)
	assert(d:getFocus()==t)
	press(d,"_END")
	assert(t.scrollbar.pos==t.scrollbar.max and l.sel==1 and t.cur_item==l.list[1])
	press(d,"_TAB")
	assert(d:getFocus()==l and l.focused)
	l.last_input_was_keyboard = false
	press(d,"_RETURN")
	assert(l.last_input_was_keyboard and game:hasDialog(d) and l.sel==1)
	press(d,"_TAB")
	assert(d:getFocus()==t)
	l.mouse:getZone("list area").touch_scroll(-100000)
	d:toScreen(d.display_x,d.display_y,1)
	gesture(d,l,l.h-l.row_height/2)
	assert(d:getFocus()==l and l.sel==32 and t.cur_item==l.list[32])
	local p = d.ui_by_ui[t]
	gesture(d,t,t.h-10,10+u.y-p.y-t.h+math.floor(b.h/2),u.x-p.x+b.w/2)
	assert(game:hasDialog(d) and d:getFocus()==l)
	gesture(d,t,nil,-60)
	assert(t.scrollbar.pos>0)
	t:touchScroll(-100000)
	assert(t.scrollbar.pos+t.h==t.max_h and t.list[#t.list].text:find("END",1,true))
	if w>800 then
		resize(800,480)
		d:reclampToSafeArea()
		d:toScreen(d.display_x,d.display_y,1)
		geometry(d)
		assert(t.cur_item==l.list[32] and t.scrollbar.pos+t.h==t.max_h)
	end
	gesture(d,b)
	assert(not game:hasDialog(d))
	party.ingredients = {}
	d = open()
	gesture(d,d.c_list,d.c_list.h-10)
	assert(not d.c_desc.cur_item and game:hasDialog(d))
	gesture(d,d.b_close)
	assert(not game:hasDialog(d))
	d = open()
	press(d,"_TAB")
	press(d,"_ESCAPE")
	assert(not game:hasDialog(d))
end

for _,zh in ipairs{false,true} do
	run(800,480,1.5,zh)
	run(960,540,2,zh)
	run(1280,720,2.5,zh)
	run(2400,1080,2.625,zh)
	run(1714,771,2.625,zh,1.4)
end
reset(1280,720,1,false,"en_US",100)
I18N:setLocale("en_US")
local d = Ingredients.new{ingredients={3},getIngredient=function()
	return {name="Ash", type="Organ", desc="Body", display_entity={getDisplayString=function() return tstring{{"uid",71}} end}}
end}
game:registerDialog(d)
assert(not d.b_close and not d.c_list.click_select and d.c_desc.h==d.ih)
assert(d.c_desc.list[1].text:find("#GOLD#Category:",1,true)==1)
d.key:triggerVirtual("EXIT")
assert(not game:hasDialog(d))
print("Mobile ingredients 140 passed")
