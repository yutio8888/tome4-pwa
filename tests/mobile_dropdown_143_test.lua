-- Exercise stock skin selection, frame composition and real dialog touch routing.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Base = require "engine.ui.Base"
setfenv(assert(loadfile("game/engines/default/data/gfx/ui/definitions/default.lua")), Base.ui_conf)()
local Dialog = require "engine.ui.Dialog"
local Dropdown = require "engine.ui.Dropdown"
local Button = require "engine.ui.Button"
local Touch = require "engine.TouchManager"
local now = 1000
local function gesture(d, x, y, dy)
	assert(game.dialogs[#game.dialogs] == d and d.mouse:getZone("dialog_body").touch_resolver)
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	if dy then
		y = y + dy
		Touch:onTouchMotion(d.mouse, 1, x, y, 0, dy, 1, 1, now+30)
	end
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now+60)
	now = now + 500
end

local quads
local function record(...) quads[#quads+1] = {...} end
local function arrow(dd, expected)
	local l = dd.c_list
	local item = l.list[l.sel]
	local tex = item and item._tex
	local measures, draws = 0, 0
	local size = l.font.size
	l.font.size = function(...) measures = measures+1 return size(...) end
	if tex then
		-- Native font:draw can return a padded line spanning the entire list.
		tex.w, tex.tw = dd.w, 1024
		tex.t.toScreenFull = function(_, x, y, w, h, tw, th)
			assert(w == dd.w and h == tex.h and tw == 1024 and th == tex.th)
			draws = draws+1
		end
	end
	for i=1,2 do
		quads = {}
		dd:display(10, 20, 1)
		assert((#quads >= 5) == expected)
		if not expected then assert(#quads == 0) end
		for j,q in ipairs(quads) do
			assert(q[1] > 10+dd.frame_sel.b4.w+size(l.font,item.name))
			assert(q[1]+q[3] <= 10+dd.w-dd.frame_sel.b6.w and q[4]==1 and q[8]==255)
			assert(q[2] >= 20 and q[2] < 20+dd.h and q[3] == 2*(#quads-j)+1)
			if j>1 then assert(q[1]==quads[j-1][1]+1 and q[2]==quads[j-1][2]+1) end
		end
	end
	l.font.size = size
	assert(measures <= 1 and (not tex or draws >= 2))
end

local function paint(dd)
	local p,l = dd.popup,dd.c_list
	local safe = util.getHudSafeArea()
	assert(p.display_x >= safe.x and p.display_x+p.w <= safe.x+safe.w)
	assert(p.display_y >= safe.y and p.display_y+p.h <= safe.y+safe.h)
	local body, labels, border
	p.b7.t.toScreenFull = function() border=true end
	p.b5.t.toScreenFull = function(_,x,y,w,h,tw,th,r,g,b,a)
		assert(a==1 and tw==8 and th==8)
		body = {x=x,y=y,w=w,h=h}
	end
	labels,quads = 0,{}
	for _,item in ipairs(l.list) do
		item._tex.t.toScreenFull = function(_,x,y,w,h)
			assert(body and x>=body.x and y>=body.y and y+h<=body.y+body.h)
			assert(x+math.min(w,l.font:size(item.name))<=body.x+body.w)
			labels = labels+1
		end
	end
	p:toScreen(p.display_x,p.display_y,1)
	assert(border and labels>=l.max_display)
	for _,q in ipairs(quads) do
		if q[3]==l.w and q[4]==l.fh and q[8]==255 then return end
	end
	error("Missing selected row fill")
end

local function scenario(w,h,scale,skin)
	reset(w,h,scale,true,"zh_CN")
	Base:changeDefault(skin)
	core.display.drawQuad = record
	util.getHudSafeArea = function() return {x=43,y=9,w=game.w-60,h=game.h-20} end
	local chosen, tutorial
	local items = {{name="探索模式"},{name="Adventure"},{name="永久死亡模式"}}
	local dd = Dropdown.new{width=300,list=items,nb_items=3,fct=function(item) chosen=item end}
	local button = Button.new{text="Tutorial",width=130,height=dd.h,fct=function() tutorial=true end}
	local parent = Dialog.new(nil,320,dd.h*2+40,80,30)
	parent:loadUI{{left=0,top=0,ui=dd},{left=140,top=dd.h+12,ui=button}}
	parent:setupUI(true,true)
	game:registerDialog(parent)
	local p,l = dd.popup,dd.c_list
	assert(p.ui==(skin=="dark" and "darksimple" or "simple"))
	l:select(2)
	arrow(dd,true)
	local u = parent.ui_by_ui[dd]
	gesture(parent,parent.display_x+u.x+dd.w-1,parent.display_y+u.y+dd.h/2)
	paint(dd)
	local x,y = p.display_x+p.ix+200,p.display_y+p.iy+l.fh/2
	assert(parent:findTouchTarget(x-parent.display_x,y-parent.display_y).widget==button)
	assert(p:findTouchTarget(x-p.display_x,y-p.display_y).widget==l)
	gesture(p,x,y)
	assert(chosen==items[1] and not tutorial and not game:hasDialog(p))
	parent:setFocus(button)
	parent:setFocus(dd)
	arrow(dd,true)
	dd.key:triggerVirtual("ACCEPT")
	paint(dd)
	gesture(p,1,1)
	assert(not game:hasDialog(p) and chosen==items[1] and not tutorial)
	dd:showSelect()
	resize(540,60+2*l.fh)
	dd.w=240
	dd:generate()
	dd:positioned(0,0,450,180)
	p:reclampToSafeArea()
	assert(dd.popup==p and l.max_display<3)
	paint(dd)
	x,y=p.display_x+p.ix+100,p.display_y+p.iy
	chosen=nil
	gesture(p,x,y+l.h+1)
	assert(game:hasDialog(p) and not chosen)
	for i=1,6 do
		if l.scroll+l.max_display-1==3 then break end
		gesture(p,x,y+l.h-3,-math.min(l.fh,l.h-6))
	end
	assert(l.scroll+l.max_display-1==3 and not chosen)
	gesture(p,x,y+l.h-l.fh/2)
	assert(chosen==items[3] and not tutorial)
	dd:showSelect()
	l:select(1)
	p.key:triggerVirtual("EXIT")
	assert(chosen==items[3] and not game:hasDialog(p))
	u=parent.ui_by_ui[button]
	gesture(parent,parent.display_x+u.x+50,parent.display_y+u.y+10)
	assert(tutorial)
end

scenario(800,480,1.5,"dark")
scenario(960,540,1,"metal")
scenario(1280,720,2.5,"dark")
scenario(2400,1080,2.5,"dark")

local function check(width,label,mobile,api,skin)
	reset(800,480,1.5,mobile)
	Base:changeDefault(skin)
	core.display.drawQuad = api
	local dd=Dropdown.new{width=width,list=label and {{name=label}} or {},nb_items=1,fct=function() end}
	dd:positioned(0,0,100,100)
	arrow(dd,false)
	if not mobile then
		assert(dd.popup.frame.a==(skin=="dark" and 0.82 or 0.7))
		dd.key:triggerVirtual("ACCEPT")
		assert(game:hasDialog(dd.popup))
		dd.popup.key:triggerVirtual("EXIT")
		assert(not game:hasDialog(dd.popup))
	end
end
check(24,"A",true,record,"dark")
check(200,string.rep("Adventure ",10),true,record,"dark")
check(200,string.rep("永久死亡",10),true,record,"dark")
check(200,nil,true,record,"dark")
check(200,"A",true,nil,"dark")
check(200,"A",false,record,"dark")
check(200,"A",false,record,"metal")
print("Batch 143 dropdown tests passed")
