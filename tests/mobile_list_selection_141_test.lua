-- Real widget, slider, mouse and touch paths with a recording display.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end
local Base = require "engine.ui.Base"
local List = require "engine.ui.List"
local Tree = require "engine.ui.TreeList"
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
-- Slider owns its skin independently of the parent widget. Each fixture
-- includes the padded texture dimensions returned by make_texture_for_surface.
local Slider = require "engine.ui.Slider"
local skins = {
	dark   = {{16,24,16,32}, {16,24,16,32}, {16,16,16,16}, {24,24,32,32}},
	metal  = {{16,16,16,16}, {16,16,16,16}, {16,16,16,16}, {24,24,32,32}},
	stone  = {{8,14,8,16}, {8,14,8,16}, {8,8,8,8}, {24,19,32,32}},
	simple = {{4,7,4,8}, {3,5,4,8}, {8,1,8,1}, {8,5,8,8}},
}
local parts = {["ui/scrollbar_top.png"]=1, ["ui/scrollbar_bottom.png"]=2,
	["ui/scrollbar.png"]=3, ["ui/scrollbar-sel.png"]=4}
function Slider:getUITexture(file)
	local w,h,tw,th = unpack(skins[self.ui][parts[file]])
	return {t={toScreenFull=function() end}, w=w, h=h, tw=tw, th=th}
end
local quads, bars, frames
local function record(...) quads[#quads+1] = {...} end
local function paint(l, fallback)
	quads, bars, frames = {}, {}, {}
	core.display.drawQuad = record
	if fallback then core.display.drawQuad = nil end
	l.drawFrame = function(self, frame, ...)
		frames[#frames+1] = frame
		return Base.drawFrame(self, frame, ...)
	end
	if l.scrollbar then
		for _, name in ipairs{"top","middle","bottom","sel"} do
			local bar, tex = l.scrollbar, l.scrollbar[name]
			tex.t.toScreenFull = function(_, x, y, w, h, rw, rh)
				if util.isMobileUI() then
					local left = 10+l.w-bar.w
					assert(x >= left and w > 0 and x+w <= 10+l.w)
					assert(y >= 20 and h > 0 and y+h <= 20+l.h)
					if name == "sel" then
						assert(w % 1 == 0 and h % 1 == 0 and x == left+math.floor((bar.w-w)/2))
						assert(math.abs(w/rw-tex.w/tex.tw) < 1e-9 and math.abs(h/rh-tex.h/tex.th) < 1e-9)
						assert(math.abs(w*tex.h-h*tex.w) <= math.max(tex.h,tex.w))
						local compact = l.h <= bar.top.h+bar.bottom.h+tex.h
						assert(#bars == (compact and 0 or 3))
						if not compact then assert(w == bar.w) end
						if bar.pos == 0 then assert(y == 20+(compact and 0 or bar.top.h)) end
						if bar.pos == bar.max then assert(y+h == 20+l.h-(compact and 0 or bar.bottom.h)) end
					else
						assert(rw == tex.tw and rh == tex.th)
					end
				elseif name == "sel" then
					assert(w == tex.w and h == tex.h and rw == tex.tw and rh == tex.th)
					assert(x == 10+l.w-bar.w-(tex.w-bar.top.w)/2)
				end
				bars[#bars+1] = name
			end
		end
	end
	l:display(10,20,1)
	l.drawFrame = nil
	if l.scrollbar then
		for _, name in ipairs{"top","middle","bottom","sel"} do
			l.scrollbar[name].t.toScreenFull = function() end
		end
	end
	core.display.drawQuad = record
end

local function lum(r,g,b)
	local function linear(c)
		c = c/255
		return c <= 0.04045 and c/12.92 or ((c+0.055)/1.055)^2.4
	end
	return .2126*linear(r)+.7152*linear(g)+.0722*linear(b)
end
local function contrast(q)
	assert(q[8] == 255)
	local bg = lum(q[5], q[6], q[7])
	for _, rgb in ipairs{{255,255,255},{170,170,170},{0,255,144},{141,85,255},{0,128,255},{255,64,0}} do
		assert((lum(unpack(rgb))+.05)/(bg+.05) >= 4.5)
	end
end

local function rows()
	return {{name="Adventure",color={255,255,255}}, {name="Roguelike"}, {name="Dark ink",color={0,0,0}}}
end

local now = 1000
local function check(w,h,scale,skin)
	reset(w,h,scale,true)
	core.display.getSafeArea = function() return 28,8,w-48,h-16,0,0,0,0,28,8,w-48,h-16 end
	Base.ui_conf[skin] = Base.ui_conf[skin] or Base.ui_conf.metal
	Slider.ui = skin
	local used, selected, count = nil,nil,0
	local l = List.new{width=240,nb_items=3,ui=skin,list=rows(),scrollbar=true,
		select=function(item) selected=item count=count+1 end, fct=function(item) used=item end}
	local d = Dialog.new("Modes",300,l.h+24)
	d:loadUI{{left=0,top=0,ui=l}}
	d:setFocus(l)
	d:setupUI()
	d:reclampToSafeArea()
	game:registerDialog(d)
	d:toScreen(d.display_x,d.display_y,1)
	assert(d.mouse:getZone("dialog_body").touch_resolver and d.display_x >= 28)
	assert(l.scrollbar.ui == skin)
	assert(l.focused and l.sel == 1 and selected == l.list[1])
	paint(l)
	assert(#bars == 0 and #quads == 5 and quads[1][3] == l.w and quads[1][4] == l.fh)
	contrast(quads[1])
	local bright = quads[2][8]
	l.focused = false
	paint(l)
	assert(#bars == 0 and quads[2][8] < bright)
	contrast(quads[1])
	l.focused = true
	local u = d.ui_by_ui[l]
	local x,y = d.display_x+u.x+30,d.display_y+u.y+l.fh+6
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+50)
	now = now + 500
	assert(used == l.list[2] and selected == used)
	l.key:triggerVirtual("MOVE_DOWN")
	assert(l.sel == 3 and used == l.list[2])
	paint(l)
	local light = quads[#quads-4]
	assert(lum(light[5],light[6],light[7]) > .5 and light[8] == 255)
	assert(quads[#quads-5][8] <= 24 and l.list[2].focus_decay == l.focus_decay_max-1)
	game:unregisterDialog(d)
	local calls = count
	resize(640,360)
	l:resizeMobile(140,l.fh,true)
	l.focused = false
	l.mouse.areas[1].touch_scroll(-10000)
	paint(l)
	assert(bars[#bars] == "sel" and l.scrollbar.pos == 2 and l.sel == 3 and count == calls)
	l.mouse:receiveMouse("left",30,6,true)
	assert(used == l.list[3])
	l:resizeMobile(140,6,true)
	paint(l)
	assert(#bars == 1 and bars[1] == "sel" and quads[1][4] == 6)
	paint(l,true)
	assert(#bars == 1 and bars[1] == "sel")
	l:resizeMobile(140,4*l.fh,true)
	assert(not l:mobileHitTest(139,3*l.fh+1,"button"))
	paint(l,true)
	assert(frames[#frames] == l.frame_usel and #bars == 0)
end
check(800,480,1.5,"metal")
check(960,540,1,"dark")
check(1280,720,2.5,"stone")
check(2400,1080,3,"simple")

reset(800,480,1.5,true)
local function leaves()
	local items = rows()
	items[1].color = nil
	items[3].color = function() return {0,0,0} end
	return items
end
local group = {name="Group",nodes=leaves(),shown=false}
group.nodes[1].name = ("Long label "..string.char(0xe9,0xbe,0x99)):rep(20)
local used
local t = Tree.new{width=191,height=116,tree={group},scrollbar=true,
	columns={{width=65,display_prop="name"},{width=35,display_prop="name"}},
	fct=function(item) used=item end}
t.focused = true
paint(t)
assert(#bars == 0 and quads[1][3]+quads[5][3] == t.w-8)
contrast(quads[1])
t.mouse:receiveMouse("left",4,5,true)
assert(group.shown and t.max == 4)
t.key:triggerVirtual("MOVE_DOWN")
paint(t)
assert(#bars == 4 and group.focus_decay == t.focus_decay_max-1 and quads[1][8] == quads[2][8])
t.focused = false
t.mobile_split_col = 2
paint(t)
assert(quads[#quads][3] == 1 and quads[#quads][8] == 70 and quads[#quads-1][8] == 42)
t.mouse.areas[1].touch_scroll(-10000)
paint(t)
assert(t.scrollbar.max == t.scrollbar.pos and t.scroll+t.max_display-1 == 4)
t.mobile_split_col = nil
t.mouse:receiveMouse("left",50,(t.max_display-1)*t.fh+3,true)
assert(used == group.nodes[3])
t:treeExpand(false,group)
paint(t)
assert(#bars == 0 and t.scroll == 1)
local c = Tree.new{width=180,height=100,tree=leaves(),sel_by_col=true,
	columns={{width=60,display_prop="name"},{width=40,display_prop="name"}},fct=function() end}
c.mouse:receiveMouse("left",140,4,true)
paint(c)
assert(c.cur_col == 2 and #quads == 5 and quads[1][1] == 118 and quads[1][3] == 72)
paint(c,true)
assert(frames[1] == c.columns[2].frame_usel)

-- A one-row tree can specify row count alone. Exercise the actual dark skin
-- cap and thumb dimensions, which cannot fit the full slider at this scale.
Slider.ui = "dark"
local one = Tree.new{width=120,nb_items=1,scrollbar=true,tree=leaves(),
	columns={{width=100,display_prop="name"}}}
local bar = one.scrollbar
assert(bar.ui == "dark" and bar.w == 16)
one:touchScroll(-10000)
paint(one)
assert(#bars == 1 and bars[1] == "sel" and bar.pos == 2)
one.ui = "custom"
one.focused = true
one.scroll = 1
paint(one)
assert(#quads == 0 and frames[1] == one.columns[1].frame_sel)

local function pointer(l, x, y, button)
	l.mouse:receiveMouseMotion("none",x,y,0,0)
	l.mouse:receiveMouse(button or "left",x,y,false)
	l.mouse:receiveMouse(button or "left",x,y,true)
end

local function checkTrack(class, skin, height)
	reset(800,480,1,true)
	Slider.ui = skin
	local items, activated, changes = {},nil,0
	for i=1,9 do items[i] = {name="Choice "..i} end
	local l = class.new{width=170,height=height,ui="metal",scrollbar=true,tree=items,list=items,
		columns={{width=60,display_prop="name"},{width=40,display_prop="name"}},
		select=function() changes=changes+1 end, fct=function(item) activated=item end}
	local bar = l.scrollbar
	assert(bar.ui == skin and bar.w == skins[skin][3][1] and l.max > l.max_display)
	local edge = l.w-bar.w
	local y = math.min(l.h-1,l.fh+3)
	paint(l)
	assert(bars[#bars] == "sel" and bar.pos == 0)
	local sel, before = l.sel, changes
	pointer(l,edge,y)
	pointer(l,l.w-1,y)
	assert(l.sel == sel and not activated and changes == before)
	l.mouse:receiveMouse("wheeldown",edge,y,true)
	assert(l.scroll == 2 and l.sel == sel and not activated and changes == before)
	l.mouse:receiveMouse("wheelup",edge,y,true)
	assert(l.scroll == 1)
	if height == 144 then
		l.mobile_preview_select = true
		pointer(l,edge,y)
		pointer(l,edge,y)
		assert(l.sel == sel and not activated and changes == before and not l.prevclick)
		l.mobile_preview_select = false
		if class == Tree then
			l.mobile_split_col = 2
			pointer(l,l.w-1,y)
			assert(not l._mobile_split_armed_item and not activated and changes == before)
			l.mobile_split_col = nil
			l.click_select = true
			pointer(l,edge,y)
			assert(l.sel == sel and not activated and changes == before)
			l.click_select = false
		end
		local d = Dialog.new("Track",240,190)
		d:loadUI{{left=0,top=0,ui=l}}
		d:setFocus(l)
		d:setupUI()
		d:reclampToSafeArea()
		game:registerDialog(d)
		d:toScreen(d.display_x,d.display_y,1)
		assert(d.mouse:getZone("dialog_body").touch_resolver)
		local u = d.ui_by_ui[l]
		local x,ty = d.display_x+u.x+l.w-2,d.display_y+u.y+l.h-10
		Touch:onMouseHandlerChanged(d.mouse)
		Touch:onTouch(d.mouse,1,x,ty,0,0,1,false,false,1,now)
		Touch:onTouch(d.mouse,1,x,ty,0,0,0,true,false,1,now+50)
		assert(l.sel == sel and not activated and changes == before)
		now = now+500
		Touch:onTouch(d.mouse,1,x,ty,0,0,1,false,false,1,now)
		Touch:onTouchMotion(d.mouse,1,x,ty-96,0,-96,1,1,now+50)
		Touch:onTouch(d.mouse,1,x,ty-96,0,0,0,true,false,1,now+300)
		now = now+500
		assert(l.scroll > 1 and l.sel == sel and not activated and changes == before)
		game:unregisterDialog(d)
	end
	l:touchScroll(-10000)
	paint(l)
	assert(bars[#bars] == "sel" and bar.pos == bar.max)
	pointer(l,edge,l.h-1)
	assert(not activated and changes == before)
	pointer(l,edge-1,l.h-1)
	assert(activated == items[#items])
	if height == 144 then
		activated = nil
		l:setList({items[1],items[2]})
		paint(l)
		assert(#bars == 0)
		pointer(l,l.w-1,l.fh+1)
		assert(activated == items[2])
		activated = nil
		local noBar = class.new{width=170,height=height,tree=items,list=items,
			columns={{width=100,display_prop="name"}},fct=function(item) activated=item end}
		pointer(noBar,noBar.w-1,noBar.fh+1)
		assert(activated == items[2])
	end
end
for _, skin in ipairs{"dark","metal","stone","simple"} do
	for _, class in ipairs{List,Tree} do
		for _, height in ipairs{144,36,6,1} do checkTrack(class,skin,height) end
	end
end

Slider.ui = "metal"
reset(960,540,1,false)
local desktop = List.new{width=200,height=120,list=rows(),scrollbar=true}
desktop.focused = true
paint(desktop)
assert(#quads == 0 and #bars == 4 and frames[1] == desktop.frame_sel)
paint(c)
assert(#quads == 0 and frames[1] == c.columns[2].frame_usel)
print("PASS mobile list selection, scrollbars and desktop frames")
