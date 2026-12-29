-- Differential A* regression. Run from the repository root with Lua 5.1 or LuaJIT.
package.path = "game/engines/default/?.lua;" .. package.path
local function read(f)
	local s = f:read("*a")
	assert(f:close())
	return s
end
local revision = ... == "high_peak" and "fd7d294826" or "3889150d4c"
local function baseline(name)
	local s = read(assert(io.popen("git show "..revision..":game/engines/default/engine/"..name..".lua")))
	return assert(loadstring(s, "@baseline/"..name..".lua"))("baseline."..name) or package.loaded["baseline."..name]
end

require "engine.class"
for _, name in ipairs{"Entity","Tiles","Particles","Faction","DamageType"} do
	package.loaded["engine."..name] = {}
end
local reads, onExpansion = 0, nil
local function empty() end
core = {fov={
	distance=function(x,y,a,b) return math.max(math.abs(x-a), math.abs(y-b)) end,
	newCache=function(w)
		local data = {}
		local cache = newproxy(true)
		getmetatable(cache).__index = {
			get=function(_,x,y)
				reads = reads+1
				if onExpansion and reads==2 then onExpansion() end
				return not not data[x+y*w]
			end,
			set=function(_,x,y,v) data[x+y*w] = not not v end,
		}
		return cache
	end,
}}
if not jit then core.browser = dofile("web/tests/host_pairs.lua") end
util = {}
local utils = read(assert(io.open("game/engines/default/engine/utils.lua")))
local hex, jump = false, false
util.isHex = function() return hex end
local square = assert(utils:match("(function util.adjacentCoords.-\nend)"))
assert(loadstring("local is_hex=0\n"..square))()
local adjacent = util.adjacentCoords
util.adjacentCoords = function(x,y,cardinal)
	local coords = adjacent(x,y,cardinal)
	if jump and not cardinal then coords[10]={x+2,y} end
	if hex then
		local d = x%2 == 0 and 1 or 7
		coords[d], coords[d+2] = nil, nil
	end
	return coords
end
local Map = require "engine.Map"
-- Standalone LuaJIT has no luaopen_fov. Model its metadata only for this
-- private factory in Map's module environment. All wrappers are inspected
-- normally, including wrappers that return exactly the same userdata.
local factory = core.fov.newCache
local inspect = debug.getinfo
local mapEnv = getfenv(Map.addPathString)
mapEnv.debug = setmetatable({getinfo=function(fn, what)
	if fn == factory then return {what="C", nups=0} end
	return inspect(fn, what)
end}, {__index=debug})
local Actor = require "engine.Actor"
local Astar = require "engine.Astar"
local Old = baseline("Astar")
engine.Grid = {}
package.loaded["engine.Grid"] = engine.Grid
package.loaded["engine.ui.Dialog"] = {}
package.loaded["mod.class.interface.Combat"] = {}
assert(loadfile("game/modules/tome/class/Grid.lua"))("mod.class.Grid")
local Grid = package.loaded["mod.class.Grid"]
local function terrain(block)
	return {block_move=block, getMapObjects=empty, setupMinimapInfo=empty,
		check=function(self, what, ...)
			if type(self[what]) == "function" then return self[what](self, ...) end
			return self[what]
		end}
end
local wall, floor = terrain(nil), terrain(false)
wall.does_block_move = true
Grid.castAs(wall)
local function fixture(w,h,kind,M)
	M = M or Map
	local m = setmetatable({w=w,h=h,map={},path_strings={},path_strings_computed={},
		_map={setGrid=empty,setImportant=empty},_check_entities={},_check_entities_store={},
		has_seens=function(x,y) return (x+y)%3 ~= 0 end,
		_fovcache={path_caches={},block_sight=core.fov.newCache(w,h),
			block_sense=core.fov.newCache(w,h),block_esp=core.fov.newCache(w,h)}},
		{__index=M,__call=M.call})
	m:addPathString("")
	m.path_strings_computed[""] = {can_pass={}}
	for y=0,h-1 do for x=0,w-1 do
		m.map[x+y*w] = {}
		local blocked = kind=="maze" and x%4==2 and y%5~=x%5
			or x==w/2 and (kind=="sealed" or kind=="gap" and y~=58)
		m(x,y,M.TERRAIN,blocked and wall or floor)
	end end
	return m,setmetatable({ai_state={}}, {__index=Actor})
end

local function same(p,q)
	assert((not p)==(not q))
	if not p then return end
	assert(#p==#q)
	for i,v in ipairs(p) do assert(v.x==q[i].x and v.y==q[i].y) end
end
local function compare(old,new,...)
	local p = old:calc(...)
	same(p,new:calc(...))
	local x,y = new:calcFirstStep(...)
	assert(x==(p and p[1].x) and y==(p and p[1].y))
	return p
end
local function zero() return 0 end
local function nan() return 0/0 end
local function extra(x,y) return x+y~=5 end
for _,kind in ipairs{"direct","maze","sealed","hex","uncached"} do
	hex = kind=="hex"
	local m,a = fixture(10,9,kind)
	if kind=="uncached" then m._fovcache=nil end
	local old,new = Old.new(m,a),Astar.new(m,a)
	for i=0,399 do
		local heur = i%11==0 and nan or i%5==0 and zero or i%7==0 and new.heuristicDistance or nil
		compare(old,new,i%10,math.floor(i/10)%9,math.floor(i/9)%10,(i*5)%9,
			i%8==0,heur,i%6==0 and extra or nil,i%3==0)
	end
	compare(old,new,0,0,0,0)
	compare(old,new,0,0,-1,1)
end
hex=false

do
	local m,a = fixture(16,12,"sealed")
	local old,new = Old.new(m,a),Astar.new(m,a)
	jump=true
	assert(not new:calc(0,0,15,9,nil,nil,nil,true))
	assert(old:calc(0,0,15,9))
	compare(old,new,0,0,15,9)
	jump=false
	for _,mask in ipairs{false, {}, "locked", true} do
		local meta = {__index=function(_,k) error(k) end}
		if mask ~= true then meta.__metatable = mask end
		local custom = setmetatable({getPathString=Actor.getPathString}, meta)
		compare(Old.new(m,custom),Astar.new(m,custom),0,0,6,9)
	end
end

do
	local m,a = fixture(64,64,"gap")
	local old,new = Old.new(m,a),Astar.new(m,a)
	for i=0,9 do
		compare(old,new,6,i,52,10)
		compare(old,new,0,0,63,63,nil,zero)
	end
end

-- A protected subclass can present a normal instance metatable while
-- changing node numbering or retaining every return value from createPath.
do
	local m,a = fixture(16,12,"sealed")
	local normal = Astar.new(m,a)
	assert(not normal:calc(0,0,15,9))
	local function subclass(base, methods)
		local instance = base.new(m,a)
		return setmetatable(instance, {__metatable=getmetatable(instance),
			__index=setmetatable(methods, {__index=base})})
	end
	local function swap(n) return n==0 and 9 or n==9 and 0 or n end
	local custom = {
		toSingle=function(self,x,y) return swap(x+y*m.w) end,
		toDouble=function(self,n) return Astar.toDouble(self,swap(n)) end,
	}
	local shifted = subclass(Astar,custom)
	assert(shifted:calc(9,0,15,9))
	compare(subclass(Old,{toSingle=custom.toSingle,toDouble=custom.toDouble}),shifted,9,0,15,9)
	local exposed = subclass(Astar,{createPath=function(_,parents,stop) return parents,stop end})
	local parents,stop = exposed:calc(0,0,3,0)
	assert(stop==3 and parents[3]==2)
	local other = exposed:calc(3,0,0,0)
	assert(parents~=other and parents[3]==2 and not parents[0])
end

do
	local alias
	core.fov.newCache=function(...)
		alias=factory(...)
		return alias
	end
	local m,a=fixture(16,12,"sealed")
	core.fov.newCache=factory
	local search=Astar.new(m,a)
	assert(not Map.pathCacheToken(m._fovcache.path_caches[""]))
	assert(not search:calc(0,0,15,9))
	assert(not search:calc(0,0,15,9))
	alias:set(8,6,false)
	assert(search:calc(0,0,15,9))
end

do
	local m,a=fixture(16,12,"sealed")
	local advance, calls = next, 0
	next=function(...)
		calls=calls+1
		if calls==4 then m._fovcache.path_caches[""]:set(8,6,false) end
		return advance(...)
	end
	local name="instrumented.Astar"
	assert(loadfile("game/engines/default/engine/Astar.lua"))(name)
	local search=package.loaded[name].new(m,a)
	calls=10
	assert(not search:calc(0,0,15,9))
	calls=0
	local path=search:calc(0,0,15,9)
	next=advance
	assert(path and calls>=4)
end

-- Both wrappers appear to be C functions, and pairs returns the installed
-- next. Their coroutine upvalues distinguish them from the native iterators.
do
	local m,a=fixture(16,12,"sealed")
	local advance, iterate, calls = next, pairs, 100
	next=coroutine.wrap(function(t,k)
		while true do
			calls=calls+1
			if calls==20 then m._fovcache.path_caches[""]:set(8,6,false) end
			t,k=coroutine.yield(advance(t,k))
		end
	end)
	pairs=coroutine.wrap(function(t)
		while true do t=coroutine.yield(next,t,nil) end
	end)
	local name="wrapped.Astar"
	assert(loadfile("game/engines/default/engine/Astar.lua"))(name)
	local search=package.loaded[name].new(m,a)
	assert(not search:calc(0,0,15,9))
	calls=0
	local path=search:calc(0,0,15,9)
	next,pairs=advance,iterate
	assert(path and calls>=20)
end

local weak = setmetatable({}, {__mode="v"})
-- AsciiMap replaces the shared update method in place. Alternate ten
-- movement profiles through a multi-base actor on the same map.
do
	local original = Map.updateMap
	assert(loadfile("game/modules/tome/class/AsciiMap.lua"))()
	local actorSource = read(assert(io.open("game/modules/tome/class/Actor.lua")))
	local pathMethod = assert(actorSource:match("(function _M:getPathString%(%).-\nend)"))
	local tome, npc = {}, {}
	class.inherit(Actor,{})(tome)
	assert(loadstring("local _M=...\n"..pathMethod))(tome)
	package.loaded["mod.class.Actor"] = tome
	class.inherit(tome,{})(npc)
	local m=fixture(16,12,"sealed")
	local actor=npc.castAs({can_pass={}})
	local old,search=Old.new(m,actor),Astar.new(m,actor)
	local function selectProfile(i)
		actor.open_door=i%2==0
		actor.can_pass.ice=math.ceil(i/2)
	end
	for i=1,10 do
		selectProfile(i)
		m:addPathString(actor:getPathString())
	end
	for y=0,11 do m:updateMap(8,y) end
	local function check(i,hit)
		selectProfile(i)
		local path=old:calc(0,0,15,9)
		assert(not path)
		reads=0
		same(path,search:calc(0,0,15,9))
		assert(hit and reads==1 or not hit and reads>100)
	end
	for i=1,7 do check(i,false) end
	-- The first read checks the destination. Reenter on the first neighbor
	-- after the outer miss, so both searches publish the eighth proof.
	selectProfile(8)
	onExpansion=function()
		onExpansion=nil
		assert(not search:calc(0,0,15,9))
	end
	reads=0
	assert(not search:calc(0,0,15,9) and not onExpansion)
	-- Eight hits leave no room for a duplicate, including at the LRU end.
	for i=1,8 do check(i,true) end
	-- Refresh the oldest insertion. Profile 2 is now the only valid victim.
	check(1,true)
	check(9,false)
	check(1,true)
	for i=3,9 do check(i,true) end
	check(2,false)
	check(2,true)

	-- A change to one cache and a detached cache must both be pruned
	-- on the next hit, without invalidating the other profiles.
	local caches=m._fovcache.path_caches
	local expired=setmetatable({}, {__mode="v"})
	local function invalidate()
		selectProfile(3)
		local cache=caches[actor:getPathString()]
		expired[1]=Map.pathCacheToken(cache)
		cache:set(8,6,false)
		cache:set(8,6,true)
		selectProfile(4)
		local key=actor:getPathString()
		expired[2]=Map.pathCacheToken(caches[key])
		caches[key]=fixture(16,12,"sealed")._fovcache.path_caches[""]
	end
	invalidate()
	check(5,true)
	collectgarbage()
	collectgarbage()
	assert(not expired[1] and not expired[2])
	check(3,false)
	for i=6,9 do check(i,true) end
	check(4,false)

	local function cycle(reachable)
		for i=1,10 do
			selectProfile(i)
			local path=compare(old,search,0,0,15,9)
			assert((not not path)==reachable)
		end
	end
	cycle(false)
	m(8,6,Map.TERRAIN,floor)
	cycle(true)
	m(8,6,Map.TERRAIN,wall)
	cycle(false)
	weak[2]=m
	Map.updateMap=original
	package.loaded["mod.class.Actor"]=nil
end

local function keys(t)
	local list = {}
	for k in pairs(t) do list[#list+1]=k end
	table.sort(list)
	return table.concat(list,",")
end
local function mutations()
	local m,a = fixture(16,12,"sealed")
	local before = keys(m)..keys(a)
	local old,new = Old.new(m,a),Astar.new(m,a)
	local function failed()
		reads=0
		assert(not new:calc(0,0,15,9))
		return reads
	end
	assert(failed()>100 and failed()==1)
	compare(old,new,8,2,15,9) -- a blocked start can leave
	compare(old,new,0,0,15,9,true)
	new.use_cache=false
	assert(failed()>100)
	new.use_cache=nil
	a.pass_wall=true
	assert(failed()>100)
	a.pass_wall=nil
	local function trace(s)
		local events = {}
		local function record(_,sx,sy,x,y,u,v)
			events[#events+1]=table.concat({sx,sy,x,y,u,v},",")
			return 0
		end
		assert(not s:calc(0,0,15,9,nil,record,function(x,y)
			events[#events+1]=x..":"..y
			return true
		end))
		return table.concat(events,"|")
	end
	assert(trace(old)==trace(new))
	m:remove(8,4,Map.TERRAIN)
	m(8,4,Map.TERRAIN,floor)
	assert(new:calc(0,0,15,9))
	m(8,4,Map.TERRAIN,wall)
	assert(failed()>100 and failed()==1)
	local cache=m._fovcache.path_caches[""]
	cache:set(8,6,false)
	assert(new:calc(0,0,15,9))
	cache:set(8,6,true)
	assert(failed()>100 and failed()==1)
	m._fovcache.path_caches[""]=core.fov.newCache(m.w,m.h)
	assert(new:calc(0,0,15,9))
	m._fovcache.path_caches[""]=cache
	local door = terrain(function() return true end)
	m(8,4,Map.TERRAIN,floor)
	m(8,4,Map.TERRAIN,door)
	assert(failed()>100 and failed()>100)
	door.block_move=false
	m:updateMap(8,4)
	assert(new:calc(0,0,15,9))
	assert(keys(m)..keys(a)==before and next(a.ai_state)==nil)
	weak[1]=m
end
mutations()
collectgarbage()
collectgarbage()
assert(not weak[1] and not weak[2])

local m,a = fixture(18,18,"direct")
local old,new = Old.new(m,a),Astar.new(m,a)
local function nested(s,depth)
	local once = false
	return s:calc(0,0,15,15,nil,nil,function()
		if not once and depth>0 then
			once=true
			assert(nested(s,depth-1))
		end
		return true
	end)
end
same(nested(old,5),nested(new,5))
local marker={}
local function throwing() error(marker) end
for i=1,6 do
	local ok,err=pcall(new.calc,new,0,0,15,15,nil,i%2==0 and throwing or nil,throwing)
	assert(not ok and err==marker)
	compare(old,new,0,0,15,15)
end
m._fovcache=nil
m.checkEntity=throwing
local ok,err=pcall(new.calc,new,0,0,15,15)
assert(not ok and err==marker)
m.checkEntity=nil
compare(old,new,0,0,15,15)
print("Batch 119 A* differential and terrain checks passed")
