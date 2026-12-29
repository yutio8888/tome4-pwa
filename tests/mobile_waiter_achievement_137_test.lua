-- Production widgets and input routing with a headless display and wait loop.
local reset, viewport = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Base = require "engine.ui.Base"
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
package.loaded["engine.Shader"] = {default={}}
package.loaded["engine.Tiles"] = {loadImage=function() return core.display.newSurface(128,128) end}
local Achievement = require "engine.dialogs.Achievement"
Base.ui_conf.achievement = {frame_ox1=-16, frame_ox2=16, frame_oy1=-16, frame_oy2=16}
Base.ui_conf.metal.title_bar = {x=0,y=-18,w=4,h=25}
Base.ui_conf.dark = Base.ui_conf.metal
local font = getmetatable(Base.font)
local extra = 0
function font:height() return self._h + extra end
function font:lineSkip() return self._h + 2*extra end
local draw = font.draw
function font:draw(str, w, ...)
	local lines, n, width = draw(self, str, w and math.ceil(w * 16 / self._h), ...)
	for _,line in ipairs(lines) do
		line.w, line.h = math.floor(line.w * self._h / 16), self:lineSkip()
		-- Keep the original UV extent independent of Dialog's destination size.
		line._tex_w, line._tex_h = line.w + 17, line.h + 9
		line._tex.u, line._tex.v = line.w / line._tex_w, line.h / line._tex_h
		line._tex.source_w = line.w
	end
	return lines, n, width
end
package.loaded["engine.FontPackage"].getFont = function() return "fixture", Base.font._h end

local rects, drawWait, count, manual, ticks, disabled
local function surface(w,h)
	local s = core.display.newSurface(w,h)
	function s:glTexture()
		return {toScreenFull=function(_,x,y,w,h) rects[#rects+1]={x=x,y=y,w=w,h=h} end},1,1,0,0,w,h
	end
	return s
end
fs.exists = function(path) return path:find("dark-ui/waiter/",1,true) ~= nil end
core.display.loadImage = function(path)
	if path:find("dark-ui/waiter/",1,true) and path:find("_basic.png") then return surface(64,48) end
	if path:find("_basic.png") then return surface(62,47) end
	return surface(32,32)
end
core.display.drawStringBlendedNewSurface = function(f,s) return surface(f:size(s),f:height()) end
core.display.forceRedraw = function() end
core.wait = {
	enable=function(n,fn) count,drawWait,disabled=n,fn(),false end,
	disable=function() disabled=true end,
	enableManualTick=function(v) manual=v end,
	manualTick=function(v) ticks=v end,
	addMaxTicks=function(n) assert(n==100) end,
	getTicks=function() return 100,100 end,
	drawLastFrame=function() end,
}

local function read(path)
	local f = assert(io.open("game/modules/tome/"..path))
	local s = f:read("*a")
	f:close()
	return s
end
local en = assert(read("init.lua"):match("text=%[%[(In the Age of Pyre the giant golem.-)%]%]"))
local zh = assert(read("data/locales/zh_hans.lua"):match('t%("In the Age of Pyre the giant golem.-", "(.-)", "init.lua load_tips"'))
local quest = assert(read("data/achievements/quests.lua"):match('id = "AOADS_SELFLESS".-desc = _t%[%[(.-)%]%]'))
local safe = util.getHudSafeArea
util.getHudSafeArea = function()
	local a = safe()
	return {x=a.x+34,y=a.y+12,w=a.w-54,h=a.h-26}
end
local function bounds(d)
	d:toScreen(d.display_x,d.display_y,1)
	local s = util.getHudSafeArea()
	assert(d.display_x>=s.x and d.display_y>=s.y and d.display_x+d.w<=s.x+s.w and d.display_y+d.h<=s.y+s.h)
	assert(d.mouse:getZone("dialog_body") and d.title_tex.w<=d.iw)
	for _,r in ipairs(d.uis) do
		assert(r.x>=d.ix and r.y>=d.iy and r.x+r.ui.w<=d.ix+d.iw and r.y+r.ui.h<=d.iy+d.ih)
	end
end
local function checkTitle(d)
	local calls = 0
	local tex = d.title_tex.t
	function tex:toScreenFull(x,y,w,h,rw,rh)
		calls = calls + 1
		assert(math.abs(w/rw-self.u)<1e-9 and math.abs(h/rh-self.v)<1e-9, "Title sampling changed")
		x,y = x+math.floor(d.w/2), y+math.floor(d.h/2)
		local safe = util.getHudSafeArea()
		assert(x>=0 and x+w<=d.w and y+d.display_y>=safe.y and y+h<=d.uis[1].y)
	end
	bounds(d)
	assert(calls==2, "Expected title shadow and foreground")
end

local function waiter(tip, known, omit, shrink)
	local chinese = tip==zh
	local text = chinese and "正在读取楼层，请稍候……" or "Please wait while loading the level... "
	local title = chinese and "正在读取楼层" or tip and "Loading level" or "Yiilkgur's Library of Lost Mysteries"
	if tip then tip = "#{italic}##ANTIQUE_WHITE#"..tip.."#WHITE##{normal}#" end
	local register = game.registerDialog
	if shrink then
		game.registerDialog = function(self,d)
			checkTitle(d)
			viewport(800,480)
			d:reclampToSafeArea()
			register(self,d)
		end
	end
	local d = Dialog:simpleWaiterTip(title,text,tip,nil,10000,known)
	game.registerDialog = register
	assert(count==10000 and not d:canMobileTapOutsideClose() and not d.key.virtuals.EXIT)
	if not tip and extra>0 then assert(d.title_tex.t.source_w>d.iw) end
	local function check()
		checkTitle(d)
		assert(d.uis[1].ui.text==text and #d.uis==(tip and not omit and 4 or 2))
		if #d.uis==4 then assert(d.uis[3].ui.text==tip) end
		local bottom = d.iy
		for i=1,#d.uis-1 do
			local row = d.uis[i]
			assert(row.y>=bottom and not row.ui.scrollbar)
			if row.ui.text then assert(row.ui.h==row.ui.max_display) end
			bottom = row.y+row.ui.h
		end
		rects={}
		drawWait()
		assert(#rects==(known and 6 or 4))
		local dark = Base.ui=="dark"
		assert(rects[3].w==(dark and 64 or 62) and rects[3].h==(dark and 48 or 47))
		assert(rects[1].h==32 and rects[2].h==32)
		if known then assert(rects[5].h==Base.font:height() and rects[6].y+2==rects[5].y) end
		for _,r in ipairs(rects) do
			local x,y=r.x-d.display_x,r.y-d.display_y
			assert(x>=d.ix and x+r.w<=d.ix+d.iw and y>=bottom and y+r.h<=d.iy+d.ih)
		end
	end
	check()
	-- Native wait keeps one draw closure, including the captured bar coordinates.
	local first = rects[1]
	if game.w>800 then
		viewport(800,480)
		d:reclampToSafeArea()
		checkTitle(d)
		rects={}
		drawWait()
		assert(rects[1].x==first.x and rects[1].y==first.y and rects[1].w==first.w)
	end
	d:manual()
	d:manualStep(7)
	assert(manual and ticks==7)
	local fired=false
	d:timeout(0,function() fired=true end)
	drawWait()
	assert(fired and disabled and not game:hasDialog(d))
	d:done()
end

local now=1000
local function tap(d,x,y)
	Touch:onMouseHandlerChanged(d.mouse)
	x,y=d.display_x+x,d.display_y+y
	Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
	Touch:onTouch(d.mouse,1,x,y,0,0,0,true,false,1,now+40)
	now=now+500
end
local function achievement(desc,long)
	local d = Achievement.new("New Achievement",{name="Last Instant of Sanity",desc=desc,huge=true,image="medal.png"})
	bounds(d)
	local w,h=d.w,d.h
	game:registerDialog(d)
	d:reclampToSafeArea()
	assert(d.w==w and d.h==h and d.ui=="achievement" and d.uis[2].ui.file=="medal.png")
	if game.w>800 then viewport(800,480) d:reclampToSafeArea() end
	bounds(d)
	local t,b=d.uis[3],d.uis[4]
	assert(t.ui.text:find(desc,1,true) and t.y+t.ui.h<b.y and b.ui.h>=44)
	if long then
		local x,y=d.display_x+t.x+25,d.display_y+t.y+90
		Touch:onMouseHandlerChanged(d.mouse)
		Touch:onTouch(d.mouse,1,x,y,0,0,1,false,false,1,now)
		Touch:onTouchMotion(d.mouse,1,x,y-48,0,-48,1,1,now+50)
		Touch:onTouch(d.mouse,1,x,y-48,0,0,0,true,false,1,now+300)
		now=now+500
		assert(t.ui.scrollbar.pos==48 and game:hasDialog(d))
		local zone=t.ui.mouse.areas[1]
		zone.touch_scroll(-100000)
		assert(t.ui.scrollbar.pos>0 and t.ui.scrollbar.pos+t.ui.h==t.ui.max_display)
		d:toScreen(d.display_x,d.display_y,1)
	else
		assert(not t.ui.scrollbar and d.h<game.h)
	end
	tap(d,8,b.y+8)
	assert(game:hasDialog(d))
	tap(d,b.x+b.ui.w/2,b.y+b.ui.h/2)
	assert(not game:hasDialog(d))
end
for _,v in ipairs{{800,480,1.5},{960,540,1},{1280,720,2.5},{2400,1080,3}} do
	local function start() reset(v[1],v[2],v[3],true,"en_US",175) end
	start() waiter(en)
	start() waiter(zh,100)
	start() waiter(nil,100)
	start() achievement(quest,false)
	start() achievement(string.rep(zh.."\n"..quest.."\n",15),true)
end
reset(800,480,1.5,true,"en_US",250)
waiter(en,100)
waiter(zh,100)
waiter(nil,100)
waiter(string.rep(en,30),100,true)
Base:changeDefault("dark")
extra=5
reset(1280,720,2.5,true,"zh_CN",250)
Base.font_h, Base.font_bold_h = Base.font:lineSkip(), Base.font_bold:lineSkip()
for _,widget in ipairs{Dialog,require("engine.ui.Waiter"),require("engine.ui.Textzone")} do
	Base.inherited(widget,Base)
end
waiter(zh,100,false,true)
waiter(nil,100)
extra=0
Base:changeDefault("metal")
reset(800,480,1.5,true,"en_US",250)
local short=Achievement.new("New Achievement",{name="Test",desc="Done"})
game:registerDialog(short)
assert(short.h<game.h*0.8 and short:canMobileTapOutsideClose())
short.key:triggerVirtual("ACCEPT")
assert(not game:hasDialog(short))
reset(1280,720,1,false,"en_US")
local d=Achievement.new("New Achievement",{name="Test",desc=quest})
assert(#d.uis==3 and d.uis[3].ui.w==500)
local plain=Dialog:simpleWaiter("Saving","Saving...")
assert(plain.uis[1].ui.w==410 and plain.uis[2].ui.size==400)
plain:done()
local tipped=Dialog:simpleWaiterTip("Loading","Loading...",en,320)
assert(#tipped.uis==4 and tipped.uis[4].ui.size==320 and tipped.uis[3].ui.text==en)
tipped:done()
-- Only the single redraw during a synchronous Web level change can skip
-- the animated wait hook. The regular and nested paths keep their hook.
local previous, nested = core.browser, false
core.browser = {}
core.wait.isWaiting = function() return nested end
for _, case in ipairs{{nil,true,false}, {en,true,false}, {en,false,false}, {en,true,true}} do
	count, drawWait, nested = nil, nil, case[3]
	local popup = Dialog:simpleWaiterTip("Level", "Loading...", case[1], 320, 1234, nil, case[2])
	assert(game:hasDialog(popup))
	if case[2] and not nested then
		assert(not count and not drawWait and popup.__showup == false)
	else
		assert(count == 1234 and drawWait)
	end
	popup:done()
	assert(not game:hasDialog(popup))
end
core.browser = previous
print("Mobile achievement and waiter checks passed")
