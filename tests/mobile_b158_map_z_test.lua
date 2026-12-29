-- Real Map loading, queue construction and display. Only the native binding
-- is recorded here. The runtime and renderer selftests exercise C dispatch.
package.path = "game/engines/default/?.lua;" .. package.path
require "engine.class"
for _,name in ipairs{"Entity","Tiles","Particles","Faction","DamageType"} do
	package.loaded["engine."..name] = {}
end
local function noop() end
util = {isHex=function() return false end}
if ... == "browser" then core = {browser=dofile("web/tests/host_pairs.lua")} end
local Map = require "engine.Map"
Map.viewport = {mwidth=2, mheight=2}
Map.tile_w, Map.tile_h, Map.zdepth = 32, 32, 4
local draws, lists, capable, marker = {}, {}, true, newproxy()
local methods = {setObscure=noop, setShown=noop, setupGridLines=noop,
	setDefaultShader=noop, setScroll=noop, setSeen=noop, setRemember=noop,
	setLite=noop, setImportant=noop, setGrid=noop, getScroll=function() return 0,0 end}
function methods:zCallback(z, cb, draw, scroll)
	assert(type(cb)=="function" and not lists[self][z])
	lists[self][z]=cb
	if capable and z==0 and draw==methods.toScreen and scroll==methods.getScroll then return marker end
end
local previous, nested = {}, nil
function methods:toScreen(...)
	local x,y,k,show,changed,prev,key,cb,prefix=...
	assert(x==11 and y==22 and k==3 and show==true and prev==previous)
	if prefix then
		assert(select("#",...)==9 and key==marker and cb==lists[self][0])
	else
		assert(select("#",...)==6)
	end
	if nested then local f=nested; nested=nil; f() end
	draws[#draws+1]=prefix or 0
	for z=0,3 do
		local f=assert(lists[self][z])
		if z >= (prefix or 0) then assert(f(z,k,prev)==true) end
	end
end
core={map={newMap=function()
	local map=newproxy(true)
	getmetatable(map).__index=methods
	lists[map]={}
	return map
end}, fov={newCache=function() return {set=noop} end}}
local info=debug.getinfo
local register=methods.zCallback
local function bindingInfo(f,...)
	if f==register then return {what="C",nups=0} end
	return info(f,...)
end
debug.getinfo=bindingInfo
local m=Map.new(2,2)
local function show(n)
	-- Without LuaJIT's builtin metadata, the native binding must
	-- dispatch every layer, including after a reload or a resize.
	if not jit then n = 0 end
	m:display(11,22,3,true,previous)
	assert(draws[#draws]==n, "expected "..n..", got "..draws[#draws])
end
if ... == "browser" then
	util.isBrowser = function() return true end
	local changes, layers = 0, {}
	function methods:zCallback(z, cb, ...)
		assert(select("#", ...) == 0 and z >= 0 and z < 4)
		assert(not lists[self][z] ~= not cb, "redundant layer registration")
		lists[self][z] = cb
		changes = changes + 1
	end
	function methods:toScreen(x, y, k, show, changed, prev, ...)
		assert(select("#", ...) == 0 and k == 3 and prev == previous)
		layers = {}
		for z=0,3 do
			local cb = lists[self][z]
			if cb then
				layers[#layers+1] = z
				assert(cb(z, k, prev))
			end
		end
	end
	local function draw(expected)
		m:display(11,22,3,true,previous)
		assert(table.concat(layers) == expected, "expected layers "..expected..", got "..table.concat(layers))
	end
	m = Map.new(2,2)
	draw("")
	local effect = {grids={},overlay={zdepth=1}}
	local particle = {zdepth=2}
	m.z_effects[1][effect] = true
	m:addParticleEmitter(particle)
	draw("12")
	assert(changes == 2 and effect._seen_gen and effect.seen == false)
	m.effects = {effect}
	local old = m._map
	m:loaded()
	draw("12")
	assert(lists[old][1] ~= lists[m._map][1])
	m:removeParticleEmitter(particle)
	draw("12")
	draw("1")
	m.z_effects[1][effect] = nil
	draw("")
	local n = changes
	draw("")
	assert(changes == n)
	-- Add-ons can wrap the methods zDisplay delegates to, leaving
	-- zDisplay itself unchanged. Empty layers still run their hooks.
	for _,name in ipairs{"zDisplay","calcEffectVisibility","displayParticles","displayEffects","getZoomedTileSize"} do
		local original = Map[name]
		for _,owner in ipairs{m, Map} do
			local calls = 0
			owner[name] = function(self, ...)
				calls = calls + 1
				return original(self, ...)
			end
			draw("0123")
			assert(calls == 4, name)
			if owner == m then m[name] = nil else Map[name] = original end
			draw("")
		end
	end
	local checked = {}
	m.syncZCallback = function(self, z)
		checked[#checked+1] = z
		return Map.syncZCallback(self, z)
	end
	draw("")
	assert(table.concat(checked) == "0123")
	m.syncZCallback = nil
	local mt = getmetatable(m)
	local reads, syncReads = 0, 0
	setmetatable(m, {__index=function(_, key)
		if key == "displayEffects" then reads = reads + 1 end
		if key == "syncZCallback" then syncReads = syncReads + 1 end
		return Map[key]
	end, __metatable=mt})
	draw("0123")
	assert(reads == 4, "extra getter call during registration")
	assert(syncReads == 4, "dynamic registration getter must run once per layer")
	debug.setmetatable(m, mt)
	draw("")
	for _, key in ipairs{"next", "pairs"} do
		local saved, calls = _G[key], 0
		_G[key] = function(...) calls = calls + 1; return saved(...) end
		draw("0123")
		_G[key] = saved
		assert(calls == (key == "next" and 8 or 4))
		draw("")
	end
	setmetatable(m.z_effects, {__metatable=false})
	draw("0123")
	debug.setmetatable(m.z_effects, nil)
	setmetatable(m.z_particles[1], {__metatable=false})
	draw("1")
	m.z_particles[1] = {}
	draw("")
	m.z_effects[2] = nil
	local ok, err = pcall(draw, "2")
	assert(not ok and tostring(err):find("pairs"), "malformed layer skipped")
	m.z_effects[2] = {}
	draw("")
	print("B158 browser map z dispatch passed")
	return
end
show(4)
nested=function() show(0) end
show(4)
package.loaded["engine.Map"]={}
show(0)
package.loaded["engine.Map"]=Map
local particle={zdepth=2}
m.z_particles[2][particle]=true
show(2)
local effect={grids={},overlay={zdepth=1}}
m.z_effects[1][effect]=true
show(1)
assert(effect._seen_gen and effect.seen==false)
m.effects={effect}
m.particles={particle}
local old=m._map
m:loaded()
show(1)
assert(lists[old][0]~=lists[m._map][0])
m.effects={}
m:loaded()
show(2)
m.particles_todel={1}
show(2)
show(4)
for _,name in ipairs{"zDisplay","calcEffectVisibility","displayParticles","displayEffects","getZoomedTileSize"} do
	local orig=Map[name]
	local calls=0
	local function hook(self,z,a,b)
		calls=calls+1
		if name=="zDisplay" then assert(z==calls-1 and a==3 and b==previous) end
		if name=="displayEffects" then assert(a==previous and b==3) end
		return orig(self,z,a,b)
	end
	m[name]=hook
	show(0)
	assert(calls==4)
	m[name]=nil
	Map[name]=hook
	calls=0
	show(0)
	assert(calls==4)
	Map[name]=orig
end
local meta=getmetatable(Map)
local original=Map.displayParticles
local reads=0
Map.displayParticles=nil
setmetatable(Map,{__index=function(_,key)
	if key=="displayParticles" then reads=reads+1; return original end
	return meta.__index[key]
end})
show(0)
assert(reads==4)
setmetatable(Map,meta)
Map.displayParticles=original
local scroll=methods.getScroll
methods.getScroll=function() return scroll() end
show(0)
methods.getScroll=scroll
local draw=methods.toScreen
methods.toScreen=function(...) return draw(...) end
show(0)
methods.toScreen=draw
local mt=getmetatable(m)
setmetatable(m,{__index=function(_,k) return Map[k] end,__metatable=mt})
show(0)
debug.setmetatable(m,mt)
setmetatable(m.z_particles[0],{__metatable=false})
show(0)
m.z_particles[0]={}
setmetatable(m.z_effects,{__metatable={}})
show(0)
debug.setmetatable(m.z_effects,nil)
show(4)
-- The recording binding propagates errors that native lua_pcall reports.
-- A malformed layer must reach the original pairs call, not disappear.
m.z_effects[2]=nil
local ok,err=pcall(show,0)
assert(not ok and tostring(err):find("pairs") and draws[#draws]==0)
m.z_effects[2]={}
m:makeCMap()
show(4)
local current=m._map
m._map=old
show(0)
m._map=current
methods.zCallback=function(self,z,f,...)
	assert(select("#",...)==0)
	return register(self,z,f)
end
m:makeCMap()
show(0)
methods.zCallback=register
capable=false
m:makeCMap()
show(0)
capable=true
m:makeCMap()
show(4)
nested=function() error("native tail failure") end
assert(not pcall(show,4))
show(0)
m:makeCMap()
show(4)
debug.getinfo=info
local weak=setmetatable({m},{__mode="v"})
m=nil
collectgarbage()
collectgarbage()
assert(weak[1]==nil, "native callbacks retained the map")
-- Reload the real module after installing an addon. Hook only the native
-- registration probe after require, leaving builtin inspection untouched.
local failures={}
local function checkCase(name,run)
	local ok,err=pcall(run)
	if not ok then failures[#failures+1]=name..": "..tostring(err) end
end
local function reload(depth)
	package.loaded["engine.Map"],engine.Map=nil,nil
	Map=require "engine.Map"
	Map.viewport={mwidth=2,mheight=2}
	Map.tile_w,Map.tile_h,Map.zdepth=32,32,depth
	debug.getinfo=bindingInfo
	m=Map.new(2,2)
	debug.getinfo=info
end
checkCase("numeric string",function()
	reload("4")
	show(0)
end)
for _,spec in ipairs{{_G,"next",8},{_G,"pairs",4},{math,"floor",8},{math,"max",8},{math,"abs",4}} do
	local t,key,count=unpack(spec)
	local orig=t[key]
	local calls=0
	local function wrapper(...)
		calls=calls+1
		return orig(...)
	end
	for _,when in ipairs{"before","after"} do
		checkCase(key.." "..when,function()
			if when=="before" then t[key]=wrapper end
			reload(4)
			t[key]=wrapper
			calls=0
			show(0)
			assert(calls==count,"expected "..count.." calls, got "..calls)
		end)
		t[key]=orig
		debug.getinfo=info
	end
end
-- Like builtin pairs, coroutine.wrap reports a C closure with one upvalue.
local origPairs=pairs
checkCase("wrapped C iterator",function()
	local hits=0
	pairs=coroutine.wrap(function(t)
		while true do
			hits=hits+1
			t=coroutine.yield(origPairs(t))
		end
	end)
	reload(4)
	hits=0
	show(0)
	assert(hits==4)
end)
pairs=origPairs
debug.getinfo=info
local jitUtil=package.loaded["jit.util"]
checkCase("missing builtin metadata",function()
	package.loaded["jit.util"]={}
	reload(4)
	show(0)
end)
package.loaded["jit.util"]=jitUtil
checkCase("missing debug info at load",function()
	debug.getinfo=nil
	reload(4)
	show(0)
end)
debug.getinfo=info
reload(4)
show(4)
m.zdepth="4"
show(0)
m.zdepth=4
show(4)
assert(#failures==0,table.concat(failures,"\n"))
print("B158 map z dispatch passed")
