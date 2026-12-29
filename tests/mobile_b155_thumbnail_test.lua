-- Exercise the real ToME screenshot, map projection and boot preview without
-- a window. Only the display boundary maps logical coordinates to pixels.
package.path="game/engines/default/?.lua;"..package.path
local function noop() end
local pattern={}
local function pat() return setmetatable({},pattern) end
pattern.__add,pattern.__mul,pattern.__pow=pat,pat,pat
package.loaded.lpeg=setmetatable({}, {__index=function() return pat end})
local function surface() return setmetatable({}, {__index={}}) end
core={display={newSurface=surface,newFont=surface},game={},mouse={},fov={}}
engine={interface={GameMusic={},GameSound={},GameTargeting={}}}
mod,config,fs,rng={class={}},{settings={tome={}}},{},{}
_t=function(s) return s end
require "engine.utils"
require "engine.class"
local android=true
core.game.getPlatform=function() return android and "Android" or "Linux" end
local function production(name,file)
	local f=assert(io.open(file))
	local body=f:read("*a")
	f:close()
	for dep in body:gmatch('require "([^"]+)"') do package.loaded[dep]=package.loaded[dep] or {} end
	assert(loadstring(body,"@"..file))(name)
	return assert(package.loaded[name])
end
for _,name in ipairs{"Tiles","Particles","Faction","DamageType","Mouse","DebugConsole","Shader","ui.Dialog"} do
	package.loaded["engine."..name]={}
end
package.loaded.tween={}
core.display.getModesList=function() return {} end
__uids={}
local Map=require "engine.Map"
local Savefile=require "engine.Savefile"
require "engine.GameTurnBased"
local Game=production("mod.class.Game","game/modules/tome/class/Game.lua")
local Load=production("boot.dialogs.LoadGame","game/engines/default/modules/boot/dialogs/LoadGame.lua")

local display=core.display
local redraws,reads,rect,kind,pw,ph,zoom,windowW,windowH
local function size()
	return game.w,game.h,true,false,windowW,windowH,pw,ph
end
local function setup(width,height,scale,ww,wh)
	pw,ph,zoom=width,height,scale
	windowW,windowH=ww or pw,wh or ph
	local map=Map.castAs{w=90,h=80,mx=14,my=20,display_x=41,display_y=16,tile_w=64,tile_h=64,zoom=1}
	local zone={short_name="infinite-dungeon",infinite_dungeon=true,from_addon="base"}
	game=Game.castAs{w=windowW/zoom,h=windowH/zoom,zone=zone,player={x=26,y=25},
		level={map=map,data={short_name=zone.short_name,infinite_dungeon=true}}}
	display.size=size
	return map
end
function display.forceRedrawForScreenshot(flag)
	redraws=redraws+1
	kind=flag
end
-- sdl_get_png_screenshot rounds the endpoints independently on each axis.
local function pixel(x,scale) return math.floor(x*scale+0.5) end
local function get(x,y,w,h)
	reads=reads+1
	assert(redraws==1 and reads==1)
	assert(x>=0 and y>=0 and w>0 and h>0 and x+w<=game.w+1e-6 and y+h<=game.h+1e-6)
	local sx,sy=pw/(windowW/zoom),ph/(windowH/zoom)
	local left,top=pixel(x,sx),pixel(y,sy)
	rect={x=left,y=top,w=math.min(pw,pixel(x+w,sx))-left,h=math.min(ph,pixel(y+h,sy))-top}
	assert(rect.w>0 and rect.h>0)
	return "png"
end
display.getScreenshot=get
local function capture(flag)
	redraws,reads,kind,rect=0,0,nil,nil
	assert(game:takeScreenshot(flag)=="png")
	assert(redraws==1 and reads==1 and kind==flag)
	return rect
end
local function check(r,w,h)
	assert(r.w==w and r.h==h,("expected %dx%d, got %dx%d"):format(w,h,r.w,r.h))
end
local map=setup(2400,1080,1.4)
local r=capture(true)
check(r,800,360)
assert(r.x==777 and r.y==335)

-- Logical size, window size and the two physical scales can all differ.
local function projected(w,h)
	local x,y=map:getDisplayedTileToScreen(game.player.x,game.player.y,true)
	local sx,sy=pw/game.w,ph/game.h
	local shot=capture(true)
	assert(math.abs(shot.w-w)<1.01 and math.abs(shot.h-h)<1.01)
	assert(math.abs(shot.x-util.bound(x*sx-w/2,0,pw-w))<=1)
	assert(math.abs(shot.y-util.bound(y*sy-h/2,0,ph-h))<=1)
	return shot
end
map=setup(1920,1080,1.25,1280,720)
map.zoom=1.375
map.mx,map.my=21,23
local scrollX,scrollY=73,-31
map._map={getScroll=function() return scrollX,scrollY end}
projected(800,450)
android=false
core.browser={}
projected(800,450)
core.browser=nil
android=true
map=setup(1080,2400,1.4,720,1600)
projected(360,800)
map=setup(3840,2160,1.7)
projected(1280,720)
map=setup(2003,1011,1.33,1501,811)
map.zoom=0.83
projected(800,800*1011/2003)
-- Camera panning, corners of the world, and partially offscreen tiles.
map=setup(2400,1080,1.4)
map.zoom=2.5
for _,corner in ipairs{{0,0},{89,0},{0,79},{89,79}} do
	local x,y=unpack(corner)
	game.player.x,game.player.y=x,y
	map.mx,map.my=x,y
	map.display_x=x==0 and -78 or math.floor(game.w)-83
	map.display_y=y==0 and -78 or math.floor(game.h)-83
	local shot=projected(800,360)
	assert(shot.x==(x==0 and 0 or 1600) and shot.y==(y==0 and 0 or 720))
end
map.mx,map.my=0,0
r=projected(800,360)
assert(r.x==1600 and r.y==720)

-- Small screens retain the original half-screen framing. No user
-- screenshot or non-dungeon save should even query the physical size.
map=setup(1280,720,1)
check(capture(true),640,360)
map=setup(2400,1080,1.4)
local probes=0
display.size=function() probes=probes+1 error("size unavailable") end
check(capture(false),2400,1080)
check(capture(nil),2400,1080)
android=false
check(capture(true),1200,540)
android=true
game.zone.short_name="damp-cave-40"
check(capture(true),1200,540)
game.zone.short_name="infinite-dungeon"
game.zone.infinite_dungeon=false
check(capture(true),1200,540)
assert(probes==0)
game.zone.infinite_dungeon=true
local function legacy()
	local old=capture(true)
	check(old,1200,540)
	assert(old.x==577 and old.y==245)
end
legacy()
display.size=nil
legacy()
for _,dimensions in ipairs{
	{game.w,game.h,true,false,2400,1080},
	{game.w,game.h,true,false,2400,1080,2400},
	{game.w,game.h,true,false,2400,1080,0,1080},
	{game.w,game.h,true,false,2400,1080,2400,0/0},
	{game.w,game.h,true,false,2400,1080,math.huge,1080},
	{game.w,game.h,true,false,2400,1080,"2400",1080},
	{game.h,game.w,true,false,2400,1080,2400,1080},
} do
	display.size=function() return unpack(dimensions) end
	legacy()
end
display.size=size
game.level.data.short_name="side-zone"
legacy()
game.level.data.short_name="infinite-dungeon"
local data=game.level.data
game.level.data=nil
legacy()
game.level.data=data
for _,bad in ipairs{false, function() error("projection unavailable") end, function() return 0/0,12 end} do
	map.getDisplayedTileToScreen=bad
	legacy()
end
map.getDisplayedTileToScreen=nil
game.player.x=nil
r=capture(true)
check(r,1200,540)
assert(r.x==600 and r.y==270)
game.player=nil
check(capture(true),1200,540)
game.level=nil
check(capture(true),1200,540)
map=setup(2400,1080,1.4)
for _,fail in ipairs{function() end,function() error("readback failed") end} do
	redraws,reads=0,0
	display.getScreenshot=function() reads=reads+1 return fail() end
	assert(not game:takeScreenshot(true) and redraws==1 and reads==1)
end
display.getScreenshot=get

-- The writer accepts the image unchanged and optional previews use the
-- stored dimensions, including older saves and an absent screenshot.
local force=display.forceRedrawForScreenshot
display.forceRedrawForScreenshot=function() error("redraw unavailable") end
reads=0
assert(not game:takeScreenshot(true) and reads==0)
display.forceRedrawForScreenshot=force
local written
fs.mkdir=noop
fs.open=function(path,mode)
	assert(path=="/save/slot/cur.png" and mode=="w" and not written)
	return {write=function(_,data) written=data end,close=noop}
end
local sf=Savefile.new("slot")
sf:saveScreenshot(nil)
assert(not written)
redraws,reads=0,0
sf:saveScreenshot(game:takeScreenshot(true))
assert(written=="png")
sf:close()
local dialog={is_mobile=true,_mobile_desc_h=420,c_desc={w=420},ix=0,iw=420,cur_sel={}}
Load.innerDisplay(dialog,0,0)
for _,dims in ipairs{{1200,540},{800,360},{360,800}} do
	local drawn=false
	local texture={toScreenFull=function(_,x,y,w,h)
		assert(w<=400.01 and h<=420/1.7+0.01 and math.abs(w/h-dims[1]/dims[2])<1e-6)
		drawn=true
	end}
	dialog.cur_sel.screenshot={texture,1,1,w=dims[1],h=dims[2]}
	Load.innerDisplay(dialog,0,0)
	assert(drawn)
end
print("B155 dungeon thumbnail tests passed")
