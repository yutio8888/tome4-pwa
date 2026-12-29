-- Run from the repository root. Set HIGH_PEAK_SHARD to 1 through 10 for 100,000 additional cases.
package.path = "game/engines/default/?.lua;" .. package.path
local function read(path, old)
	local f = old and assert(io.popen("git show fd7d294826:"..path)) or assert(io.open(path))
	local s = f:read("*a")
	assert(f:close())
	return s
end
-- Reuse the production Map, AsciiMap, hex, protected metatable, iterator,
-- aliasing, nested search and exception checks against this batch's base.
local shard = tonumber(os.getenv("HIGH_PEAK_SHARD"))
local browser
if not jit then browser = dofile("web/tests/host_pairs.lua") end
if not shard then
	-- Keep JIT trace references out of the nested suite's weak-key GC assertions.
	if jit then jit.off() end
	assert(loadfile("tests/mobile_ai_astar_119_test.lua"))("high_peak")
	if jit then jit.on() end
end
require "engine.class"
for _,name in ipairs{"Entity","Tiles","Particles","Faction","DamageType"} do
	package.loaded["engine."..name] = package.loaded["engine."..name] or {}
end
local Map = require "engine.Map"
core = {browser=browser, fov={distance=function(x,y,a,b) return math.max(math.abs(x-a),math.abs(y-b)) end}}
util = {isHex=function() return false end}
local adjacent = read("game/engines/default/engine/utils.lua"):match("(function util.adjacentCoords.-\nend)")
assert(loadstring("local is_hex=0\n"..adjacent))()
local file = "game/engines/default/engine/Astar.lua"
local function loadSearch(name, old, record)
	local src = read(file, old)
	if record then
		src = src:gsub("closed%[node%] = gen", "closed[node] = gen; record(node)")
		src = "local record = select(2, ...)\n"..src
	end
	assert(loadstring(src,"@"..name))(name,record)
	return package.loaded[name]
end
local Old, New = loadSearch("old.Astar",true),require "engine.Astar"
local function room(w,h,corridor)
	local door,row = w-8, math.floor(h/2)
	local actors, occupied = {}, {[door+row*w]=true}
	local cache = {get=function(_,x,y) return y~=row and (corridor or x==door) end}
	local map = setmetatable({w=w,h=h,_fovcache={path_caches={walk=cache}}},{__index=Map})
	for i=0,17 do
		local x = door - (corridor and i+1 or 4+i%3)
		local y = corridor and row or row-3+math.floor(i/3)
		actors[i+1] = {x=x,y=y,getPathString=function() return "walk" end,
			ai_state={tactic_leash_anchor={x=door+3,y=row}}}
		occupied[x+y*w] = true
	end
	return map,actors,function(x,y) return not occupied[x+y*w] end,door+3,row
end
local function bench(label,a,b,n)
	local function measure(f)
		local t = os.clock()
		for i=1,n do f() end
		return (os.clock()-t)*1000/n
	end
	local left,right={},{}
	a(); b()
	for i=1,5 do
		if i%2==0 then right[i],left[i]=measure(b),measure(a)
		else left[i],right[i]=measure(a),measure(b) end
	end
	table.sort(left); table.sort(right)
	print(("%s %.4f -> %.4f ms (%.3fx)"):format(label,left[3],right[3],left[3]/right[3]))
end

local trace, pos, expansions = {},0,0
local function save(n) trace[#trace+1]=n end
local function verify(n)
	pos=pos+1
	assert(trace[pos]==n)
end
local before = loadSearch("before.Astar",true,function(n) expansions=expansions+1; save(-1-n) end)
local after = loadSearch("after.Astar",false,function(n) verify(-1-n) end)
local function stress(w,h,total)
	local map,actors,check,tx,ty = room(w,h)
	local function run(cls,callback,method)
		for _,a in ipairs(actors) do
			local s=cls.new(map,a)
			assert(not s[method](s,a.x,a.y,tx,ty,nil,nil,callback))
		end
	end
	trace,pos,expansions={},0,0
	run(before,function(x,y) save(x+y*w); return check(x,y) end,"calc")
	assert(expansions==total,expansions)
	for _,method in ipairs{"calc","calcFirstStep"} do
		pos=0
		run(after,function(x,y) verify(x+y*w); return check(x,y) end,method)
		assert(pos==#trace)
	end
	print(w,h,expansions,#trace-expansions)
	bench(w.."x"..h,function() run(Old,check,"calc") end,function() run(New,check,"calc") end,1)
end
if not shard then
	stress(50,75,43866)
	stress(80,80,80406)
end

local function differential(count)
	local m,a,check = room(16,10)
	local old,new=Old.new(m,a[1]),New.new(m,a[1])
	local blocked = {}
	local function record(x,y) save(x+16*y); return check(x,y) and not blocked[x+16*y] end
	local function replay(x,y) verify(x+16*y); return check(x,y) and not blocked[x+16*y] end
	math.randomseed(126+(shard or 0))
	for i=1,count do
		local tile=math.random(0,159)
		blocked[tile]=not blocked[tile]
		local sx,sy,tx,ty=math.random(0,15),math.random(0,9),math.random(0,15),math.random(0,9)
		local cardinal=i%3==0
		local heur=i%5==0 and New.heuristicDistance or nil
		trace,pos={},0
		local p=old:calc(sx,sy,tx,ty,nil,heur,record,cardinal)
		local q=new:calc(sx,sy,tx,ty,nil,heur,replay,cardinal)
		assert(pos==#trace and (not p)==(not q))
		if p then
			assert(#p==#q)
			for j,v in ipairs(p) do assert(v.x==q[j].x and v.y==q[j].y) end
		end
		pos=0
		local x,y=new:calcFirstStep(sx,sy,tx,ty,nil,heur,replay,cardinal)
		assert(pos==#trace and x==(p and p[1].x) and y==(p and p[1].y))
	end
	print("Dynamic path and callback comparisons",count)
end
differential(shard and 10000 or 500)
if shard then return end

local function party(old)
	local ai={}
	local chunk=assert(loadstring(read("game/modules/tome/ai/party.lua",old)))
	setfenv(chunk,setmetatable({newAI=function(k,f) ai[k]=f end,engine={Astar=old and Old or New}},{__index=_G}))
	chunk()
	return ai.move_anchor
end
local follow, original = party(false),party(true)
local map,actors = room(50,75,true)
game={level={map=map}}
local function move(a,x,y) a.mx,a.my=x,y; return not a.fail end
local function fallback(a,x,y) a.fx,a.fy=x,y; return "fallback" end
local function group(f)
	for _,a in ipairs(actors) do f(a) end
end
for _,a in ipairs(actors) do
	a.move,a.moveDirection=move,fallback
	original(a)
	local x,y=a.mx,a.my
	a.mx,a.my=nil,nil
	follow(a)
	assert(a.mx==x and a.my==y and x==a.x+1 and y==a.y)
end
bench("18 followers",function() group(original) end,function() group(follow) end,100)
local a=actors[1]
local target=a.ai_state.tactic_leash_anchor
local firstCalls=0
debug.sethook(function()
	if debug.getinfo(2,"f").func==New.calcFirstStep then firstCalls=firstCalls+1 end
end,"c")
follow(a)
debug.sethook()
assert(firstCalls==1)
target.x=a.x+1
follow(a)
assert(a.mx==target.x)
a.fail=true
assert(follow(a)=="fallback" and a.fx==target.x and a.fy==target.y)
a.fail,a.mx,target.x=nil,nil,a.x
assert(follow(a)=="fallback" and a.mx==nil)
local calc,new=New.calc,New.new
New.calc=function() return {{x=11,y=12}} end
follow(a)
assert(a.mx==11 and a.my==12)
New.calc=calc
New.new=function(...)
	local obj=new(...)
	return setmetatable(obj,{__metatable=getmetatable(obj),__index=setmetatable({
		calc=function() return {{x=13,y=14}} end},{__index=New})})
end
follow(a)
assert(a.mx==13 and a.my==14)
New.new=new
local create=New.createPath
New.createPath=function() return {{x=15,y=16}} end
follow(a)
assert(a.mx==15 and a.my==16)
New.createPath=create
local api=getfenv(follow).engine
api.Astar={new=function() return {calc=function() return {{x=17,y=18}} end} end,
	canUseFirstStep=function() error("unexpected addon lookup") end}
follow(a)
assert(a.mx==17 and a.my==18)
api.Astar=New

-- An addon can replace path construction from inside the heuristic.
local function customFollow(cls,run)
	local closer=cls.heuristicCloserPath
	cls.heuristicCloserPath=function(search,...)
		search.createPath=function() return {{x=19,y=20}} end
		return closer(search,...)
	end
	a.mx,a.my=nil,nil
	target.x=a.x+2
	run(a)
	cls.heuristicCloserPath=closer
	return a.mx,a.my
end
local ox,oy=customFollow(Old,original)
local nx,ny=customFollow(New,follow)
assert(ox==19 and oy==20 and nx==ox and ny==oy,"custom heuristic bypassed")

-- Remove the key preceding false in next order. Stock 5.1 hashes zero
-- differently from LuaJIT, so use array slot 1 there. The legacy loop
-- terminates even though the heap still has numeric keys.
local function falseKey(cls)
	local first = jit and 0 or 1
	local adjacent=util.adjacentCoords
	util.adjacentCoords=function()
		local coords={}
		for i=1,65 do coords[i]={i,0} end
		return coords
	end
	local m,group=room(160,1)
	local search=cls.new(m,group[1])
	function search:toSingle(x)
		if x==1 then return false end
		if x==2 then return first end
		return 10000+x
	end
	function search:toDouble(n)
		if n==false then return 1,0 end
		if n==first then return 2,0 end
		return n-10000,0
	end
	local calls={}
	local path=search:calc(0,0,4,0,nil,function(_,_,_,_,_,x) return x==1 and 100 or x end,
		function(x,y) calls[#calls+1]=x; return true end)
	util.adjacentCoords=adjacent
	return path,calls
end
local p,calls=falseKey(Old)
local q,actual=falseKey(New)
assert(not p and #calls==130,#calls)
assert(q==p and #actual==#calls,#actual)
for i,x in ipairs(calls) do assert(x==actual[i]) end

-- Exercise the production portrait closures and sidebar with real mouse zones.
local Mouse=require "engine.Mouse"
local mouse=Mouse.new()
local draws,updates,overflow,quads,portraits=0,0,0,0,0
local function noop() end
local function font()
	return {size=function() return 10,8 end,draw=function()
		draws=draws+1
		return {{_tex={toScreenFull=noop},w=10,h=8,_tex_w=10,_tex_h=8}}
	end}
end
local Minimalist,Mobile={},{}
local frame={{toScreenFull=noop},40,40,nil,nil,40,40}
local dir="game/modules/tome/class/uiset/"
local function methods(class,name,pattern)
	local source=assert(read(dir..name..".lua"):match(pattern))
	local chunk=assert(loadstring(source))
	setfenv(chunk,setmetatable({_M=class,Minimalist=Minimalist,portrait=frame,portrait_unsel=frame,
		life_sha={},life_c={1,0,0}},{__index=_G}))
	chunk()
end
methods(Minimalist,"Minimalist","(function _M:displayParty.-\nend)")
methods(Mobile,"Mobile","(function _M:clearTextCache.-function _M:onLowMemory.-\nend)")
methods(Mobile,"Mobile","(function _M:partyOrientStep.-function _M:displayParty.-\nend)")
package.loaded["engine.ui.Dialog"]={listPopup=noop}
string.tformat=string.format
colors={WHITE={r=255,g=255,b=255}}
config={settings={}}
core.display={glScissor=noop,drawQuad=function() quads=quads+1 end}
local team={m_list={},members={},hasMember=function(t,p) return t.members[p] end}
for i=1,26 do
	local p={uid=i,life=10,max_life=10,level=1,unused_stats=0,unused_talents=0,unused_generics=0,
		unused_talents_types=0,changed=true,getName=function() return "minion" end,
		toScreen=function() portraits=portraits+1 end}
	if i>1 then p.summon_time=i end
	team.m_list[i],team.members[p]=p,{title="member"}
	mouse:registerZone(0,0,1,1,noop,nil,"party"..i)
end
mouse.updateZone=function(self,...)
	updates=updates+1
	return Mouse.updateZone(self,...)
end
mouse.unregisterZone=function(self,id)
	overflow=overflow+1
	return Mouse.unregisterZone(self,id)
end
game.party,game.mouse,game.player=team,mouse,team.m_list[1]
local ui=setmetatable({party={},locked=true,sizes={},places={party={scale=1,x=0,y=0}},
	layout={is_sidebar=true,party_rect={w=215,h=43}},buff_font_small=font(),computePadding=noop},{__index=Mobile})
for i=1,5 do
	ui:displayParty(1,i,0)
	assert(draws==4 and updates==5*i and overflow==21*i and quads==10*i and portraits==5*i)
	assert(#mouse.areas==5 and mouse:getZone("party5").x1==i+172 and mouse:getZone("party5").on_long_press)
	for j=6,26 do assert(not mouse:getZone("party"..j)) end
end
local tip,selected
game.tooltipDisplayAtMap=function(_,_,_,text) tip=text end
team.select=function(_,actor) selected=actor end
team.members[team.m_list[2]].control="full"
mouse:getZone("party2").fct("left",0,0,0,0,0,0,"button")
assert(selected==team.m_list[2] and tip:find("Turns remaining: 2"))
game.player.changed=false
ui:clearTextCache()
local direct=ui:_partyTimerLabel("2")
assert(draws==5 and direct.fw==10 and direct.fh==8 and not ui._party_labels)
ui:displayParty(1,0,0)
local scale=1
for _,change in ipairs{
	function() ui:onLowMemory() end,
	function() ui.buff_font_small=font() end,
	function() ui.layout.hud_scale=1.2 end,
	function() config.settings.mobile_hud_scale=1.2 end,
	function() config.settings.screen_zoom=2 end,
	function() config.settings.locale="fr" end,
	function() config.settings.font_scale=1.1 end,
	function() ui.layout=setmetatable({}, {__index=ui.layout}) end,
	function() scale=0.99 end,
	function() game.w=1024 end,
	function() game.h=768 end,
	function() colors.WHITE={r=255,g=255,b=255} end,
	function() colors.WHITE.r=230 end,
	function() colors={WHITE=colors.WHITE} end,
} do
	local n=draws
	change()
	ui:displayParty(scale,0,0)
	assert(draws==n+4)
end
for i=1,150 do team.m_list[2].summon_time=100+i; ui:displayParty(1,0,0) end
local size=0
for _ in pairs(ui._party_labels.entries) do size=size+1 end
assert(size==128 and not ui._party_labels.entries["101"])
ui.party,ui.partyOrientStep={},Mobile.partyOrientStep
setmetatable(ui,{__index=Minimalist})
ui._party_max_local_y=43
game.player.changed=true
draws=0
for i=1,5 do ui:displayParty(1,0,0) end
assert(draws==4)
ui.buff_font_small=font()
ui:displayParty(1,0,0)
assert(draws==8)
print("Party labels: 4 desktop draws (incremental cache + font invalidation), 4 mobile draws")
