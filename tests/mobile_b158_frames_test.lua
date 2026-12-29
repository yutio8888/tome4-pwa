-- Compare real HUD entry points with the stock clipped path, using recording textures.
local function noop() end
local function surface()
    return setmetatable({ lineSkip=function() return 16 end, size=function() return 16,16 end,
        getSize=function() return 16,16 end, glTexture=function() return {},16,16 end, setStyle=noop },{__index={}})
end
local now = 1000
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/thirdparty/?.lua;" .. package.path
_G.config = {settings={tome={}, screen_zoom=1, display_fps=60}}
_G.core = {fov={},game={getTime=function() return now end},display={
    newFont=surface,loadImage=surface,newSurface=surface,
    size=function() return 800,600,false,false,800,600,800,600 end}}
_G.fs = {exists=function() return true end, list=function() return {} end}
_G._t = function(s) return s end
_G.game = {level={},player={}}
_G.__uids = {}
_G.rng = { range=function(a) return a end, percent=function() return false end }
_G.colors = { hex1alpha=function() return {1,1,1,1} end }
_G.resolvers = {}
local pattern = {}
local function patternObj() return setmetatable({match=noop},pattern) end
pattern.__add,pattern.__mul,pattern.__sub,pattern.__pow=patternObj,patternObj,patternObj,patternObj
package.loaded.lpeg = setmetatable({}, {__index=function() return patternObj end})
_G.lpeg = package.loaded.lpeg
require "engine.class"
require "engine.utils"
util.isBrowser=function() return false end
local Base = require "engine.ui.Base"
local mobile=true
util.isMobileUI=function() return mobile end
package.loaded["engine.Shader"]={default={}}
for _,name in ipairs{"engine.Entity","engine.Tiles","engine.Map","mod.class.uiset.Minimalist"} do
	local t={}
	class.make(t)
	package.loaded[name]=t
end
local Icons=require "engine.HotkeysIconsDisplay"
local Mobile=require "class.uiset.Mobile"
local records, runs, last
local function record(id,...)
	if id~=last then runs=runs+1 end
	last=id
	records[#records+1]=id.."|"..table.concat({...},"|")
end
local function frame(side, prefix)
	local f={w=64,h=64}
	for i=1,9 do
		f["b"..i]={w=side,h=side,tw=side,th=side,t={toScreenPrecise=function(_,...) record(prefix..i,...) end}}
	end
	return f
end
local ui=setmetatable({_frames={slot=frame(16,"s"),btn=frame(8,"b"),btn_sel=frame(8,"p")},
	_btn_held={}, _btn_pressed={}, _label_cache={}, _label_font=nil}, {__index=Mobile})
Base.drawFontLine=function(_,_,text)
	return {w=56,h=40,tw=64,th=64,t={toScreenFull=function(_,...) record("text"..text,...) end}}
end
local hk={x=10.5,y=30.75,cols=6,rows=2,slot_s=40}
local dp={x=17,y=11,cell=40,gap=2}
local function slots() ui:_drawHotbarOutlines(hk,game.player) end
local function pad() ui:_drawDirectionCells(dp,100) end
local function capture(draw, reference)
	records,runs,last={},0,nil
	local clip=util.clipTexture
	if reference then util.clipTexture=function(...) return clip(...) end end
	draw()
	util.clipTexture=clip
	return records,runs
end
local function equal(draw, group)
	local ref, old=capture(draw,true)
	local got, new=capture(draw,false)
	if group then
		assert(old==group*9 and new==9 and #got==old)
		table.sort(ref)
		table.sort(got)
	end
	assert(table.concat(ref,"\n")==table.concat(got,"\n"))
end
for _,zoom in ipairs{1,2} do
	config.settings.screen_zoom=zoom
	equal(slots,12)
	equal(pad,9)
	ui._hk_slot_offset=2
	game.player.nb_hotkey_pages=1
	equal(slots,10)
	ui._hk_slot_offset=0
end
-- Check overlay order inside each cell, including scaled text and its shadow.
ui._label_font=surface()
local function perCell(draw,layout,cols,step)
	local function split(ref)
		local rows={}
		for _,s in ipairs(capture(draw,ref)) do
			local x,y=s:match("^[^|]+|([^|]+)|([^|]+)")
			local index=math.floor((tonumber(x)-math.floor(layout.x))/step)+cols*math.floor((tonumber(y)-math.floor(layout.y))/step)+1
			rows[index]=(rows[index] or "").."\n"..s
		end
		return table.concat(rows)
	end
	assert(split(true)==split(false))
end
perCell(slots,hk,6,40)
perCell(pad,dp,3,42)
ui._btn_pressed.mobile_dpad_5=101
equal(pad)
ui._btn_pressed={}
ui._btn_held.mobile_dpad_7=1
equal(pad)
ui._btn_held={}
game.mouse={drag=true}
equal(slots)
game.mouse.drag=nil
ui._hk_pressed_page_slot=1
equal(slots)
ui._hk_pressed_page_slot=nil
for _,size in ipairs{28,32,42.5} do hk.slot_s=size equal(slots) end
hk.slot_s=40
Base.ui="other"
equal(slots)
Base.ui="dark"
ui._frames.slot.ox=1
equal(slots)
ui._frames.slot.ox=nil
ui._frames.slot.b3.h=15
equal(slots)
ui._frames.slot.b3.h=16
local stock=Base.drawFrame
local calls=0
Base.drawFrame=function(...) calls=calls+1 return stock(...) end
capture(slots,false)
assert(calls==12)
Base.drawFrame=stock
local function clipped() Base:drawFrame(ui._frames.slot,3,4,1,1,1,1,40,40,0,0,0,8,{w=33,h=16}) end
equal(clipped)
local clippedCalls=capture(clipped,false)
assert(#clippedCalls == 6)
ui._drawCenteredText=function(_,text) record("custom"..text) end
equal(pad)
ui._drawCenteredText=nil
local icons=setmetatable({items={},display_x=0,display_y=0,icon_w=32,icon_h=32,
	frames={base=ui._frames.slot,fx=4,fy=4,w=40,h=40}}, {__index=Icons})
for i=1,3 do
	icons.items[i]={x=40*i,y=0,i=i,frame="ok",e={toScreen=function() record("entity"..i) end}}
end
local function drawIcons() icons:toScreen() end
equal(drawIcons)
mobile=false
equal(drawIcons)
print("12/10 slot and 9 direction grids: 108/90/81 draws, 9 texture runs; UV, tint, cell order and fallbacks passed")
