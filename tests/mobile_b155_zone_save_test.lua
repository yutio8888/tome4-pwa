-- Exercise the real save filters, archive traversal and delayed class loaders.
-- Only native serialization, virtual files and unrelated UI services are stubbed.
package.path = "game/engines/default/?.lua;"..package.path
local function noop() end
local function surface() return setmetatable({}, {__index={}}) end
local pattern = {}
local function pat() return setmetatable({}, pattern) end
pattern.__add, pattern.__mul, pattern.__pow = pat, pat, pat
package.loaded.lpeg = setmetatable({}, {__index=function() return pat end})
core = {
	game={}, display={newSurface=surface, newFont=surface, forceRedraw=noop},
	wait={manualTick=noop, enableManualTick=noop}, serial={checkFormat=function() return true end},
	mouse={}, fov={},
}
rng, engine, fs, config = {}, {}, {}, {settings={}}
_t = function(s) return s end
require "engine.utils"
util.steamCanCloud = function() return false end
local function waiter() return {done=noop} end
package.loaded["engine.ui.Dialog"] = {simpleWaiter=waiter,simpleWaiterTip=waiter}
for _,name in ipairs{"Map","Astar","Shader","Particles","DamageType"} do
	package.loaded["engine."..name] = {}
end
require "engine.class"
local Savefile = require "engine.Savefile"
local Pipe = require "engine.SavefilePipe"
local Level = require "engine.Level"
__uids = {}
local Entity = require "engine.Entity"
local Zone = require "engine.Zone"
assert(loadfile("game/modules/tome/class/Zone.lua"))("mod.class.Zone")
local Tome = require "mod.class.Zone"
for _,c in ipairs{Zone,Tome} do
	c.npc_class, c.grid_class, c.object_class, c.trap_class = Entity, Entity, Entity, Entity
end
game = {save_name="slot", state={}, saveVersion=function() return true end,
	getPlayer=function() return {level=20} end, isAddonActive=function() return false end}
savefile_pipe = Pipe.new()

local files, archives, mounted = {}, {}, nil
function loadfile(path)
	if files[path] then return loadstring(files[path], "@"..path) end
	if path=="/data/zones/infinite-dungeon/zone.lua" then
		-- PhysFS names Lua chunks after the virtual path, not the host file.
		local f=assert(io.open("game/modules/tome/data/zones/infinite-dungeon/zone.lua","r"))
		local source=f:read("*a")
		f:close()
		return loadstring(source,"@"..path)
	end
	error("unexpected file "..path)
end
fs = {
	exists=function(path) return files[path]~=nil or path=="/data/zones/infinite-dungeon/zone.lua" end,
	getRealPath=function(path) if archives[path] then return path end end,
	mount=function(path) mounted=assert(archives[path]) end,
	umount=function() mounted=nil end,
	open=function(path,mode)
		assert(mode=="r")
		local data=mounted[path:match("/tmp/loadsave/(.+)")]
		if data then return {read=function() local s=data data=nil return s end,close=noop} end
	end,
}

-- The native boundary receives the real class.save filters. As in serial.c
-- apply them only to root keys, including the separate instance exclusion.
function core.serial.new(zip,name,add,allow,deny,extra)
	local function encode(value)
		if type(value)=="string" then return string.format("%q",value) end
		if type(value)=="function" then return "loadstring("..encode(string.dump(value))..")" end
		if type(value)~="table" then return tostring(value) end
		if value.__CLASSNAME then
			add(value)
			return "loadObject("..encode(name(value))..")"
		end
		local parts={}
		for k,v in pairs(value) do parts[#parts+1]="["..encode(k).."]="..encode(v) end
		return "{"..table.concat(parts,",").."}"
	end
	return {toZip=function(_,obj)
		local id=name(obj)
		local out={"local d={} setLoaded("..encode(id)..",d)"}
		for k,v in pairs(obj) do
			if (not allow or allow[k]~=nil) and (not deny or deny[k]==nil) and (not extra or extra[k]==nil) then
				out[#out+1]="d["..encode(k).."]="..encode(v)
			end
		end
		archives[zip][id]=table.concat(out,"\n").."\nreturn d"
	end}
end

local function write(obj,path)
	local sf=Savefile.new("slot")
	archives[path]={}
	local snapshot=obj:cloneForSave()
	local count=sf:saveObject(snapshot,path)
	sf:close()
	return count,archives[path].main
end
local function roundtrip(obj)
	local path="/save/slot/game.teag"
	write(obj,path)
	local sf=Savefile.new("slot")
	local copy,delay=sf:loadGame()
	assert(copy,delay)
	delay()
	sf:close()
	return copy
end

local lists={npc_list="npcs", grid_list="grids", object_list="objects", trap_list="traps"}
local function define(base)
	files[base.."zone.lua"]=[[return {max_level=10,levels={[2]={detail={second=true}}},
		detail={first=true},persistent="zone",on_loaded=function(self)
			self.loads=(self.loads or 0)+1
		end}]]
	for _,stem in pairs(lists) do
		files[base..stem..".lua"]='newEntity{name="'..stem..'",define_as="BASE"}'
	end
end
local base="/data/zones/regular/"
define(base)
define("/data-example/zones/extra/")
for _,stem in pairs(lists) do
	files["/data/zones/infinite-dungeon/"..stem..".lua"]=files[base..stem..".lua"]
end
local function check(zone,filtered)
	for key in pairs(lists) do
		assert(zone[key],key)
		assert((zone._no_save_fields[key]==true)==filtered,zone.short_name.." filter "..key)
	end
end

-- An implicit dynamic definition can use exactly the same files as a
-- static zone. Its level-specific lists must still merge on every reload.
for _,legacy in ipairs{false,true} do
	Zone:enableLastPersistZones(3)
	local overrides={}
	for key in pairs(lists) do overrides[key]={special=Entity.new{name=key}} end
	local dynamic=Tome.new("regular",{max_level=3,levels={[2]=overrides}})
	assert(dynamic.__keep_zone_lists==true)
	if legacy then dynamic.__keep_zone_lists=nil end
	for generation=0,2 do
		check(dynamic,false)
		local data=dynamic:getLevelData(2)
		for key,file in pairs(lists) do
			assert(dynamic[key].__loaded_files[base..file..".lua"])
			assert(data[key].BASE==dynamic[key].BASE)
			assert(data[key].special==dynamic.levels[2][key].special and data[key].special.name==key)
		end
		local members,main=write(dynamic,"collision")
		assert(members==9 and not Zone._no_save_fields.npc_list)
		assert((main:find("__keep_zone_lists",1,true)~=nil)==(not legacy or generation>0))
		dynamic=roundtrip(dynamic)
	end
end
-- Reusing the definition's callback defeats a filename-only heuristic.
-- New zones carry an explicit opt-out even without per-level overrides.
local callback=loadfile(base.."zone.lua")().on_loaded
for _,mode in ipairs{"new","no-callback","mixed","levels","previously-filtered"} do
	Zone:enableLastPersistZones(3)
	local dynamic=Tome.new("regular",{max_level=3,on_loaded=callback})
	if mode~="new" then dynamic.__keep_zone_lists=nil end
	if mode=="no-callback" then dynamic.on_loaded=nil
	elseif mode=="mixed" then dynamic.on_leave=noop
	elseif mode=="levels" or mode=="previously-filtered" then
		dynamic.levels[2]={npc_list={special="unique"}}
		if mode=="previously-filtered" then
			dynamic._no_save_fields=table.clone(Zone._no_save_fields)
			for key in pairs(lists) do dynamic._no_save_fields[key]=true end
		end
	end
	for i=1,2 do
		dynamic=roundtrip(dynamic)
		check(dynamic,false)
		if mode=="levels" or mode=="previously-filtered" then
			assert(dynamic:getLevelData(2).npc_list.special=="unique")
		end
	end
end
Zone:enableLastPersistZones(3)

local z=Tome.new("regular")
check(z,true)
assert(z.loads==1)
local timeline=z:cloneFull()
timeline:cloneReloaded()
assert(not timeline.__keep_zone_lists)
check(roundtrip(timeline),true)
local first=z._no_save_fields
local count,main=write(z,"fresh")
assert(count==1 and not main:find("_no_save_fields",1,true))
for i=1,2 do
	z=roundtrip(z)
	check(z,true)
	assert(z._no_save_fields~=first and z._no_save_fields._tmp_data and z._no_save_fields.temp_memory_levels)
	assert(z.loads==i+1 and z.npc_list.BASE==z.npc_list[1])
	local data=z:getLevelData(2)
	assert(data.detail.first and data.detail.second)
	for key in pairs(lists) do assert(data[key]==nil,key) end
	assert(write(z,"resaved")==1)
end

-- The actual campaign definition uses the implicit static policy.
local id=roundtrip(Tome.new("infinite-dungeon"))
assert(id.infinite_dungeon and id.reload_lists==nil)
check(id,true)
assert(write(id,"id")==1)
assert(debug.getinfo(id.alter_level_data,"S").source=="@/data/zones/infinite-dungeon/zone.lua")
local extra=roundtrip(Tome.new("example+extra"))
assert(extra.from_addon=="example" and extra:getBaseName()=="/data-example/zones/extra/")
check(extra,true)
Zone:enableLastPersistZones(3)
local basic=roundtrip(Zone.new("regular"))
assert(basic.__CLASSNAME=="engine.Zone" and z.__CLASSNAME=="mod.class.Zone")
check(basic,true)
Zone:enableLastPersistZones(3)
assert(rawget(Zone._no_save_fields,"npc_list")==nil and Tome._no_save_fields==Zone._no_save_fields)

-- Class and instance exclusions must survive independently. Re-running
-- loaded also occurs when restoring cloned timelines.
local inherited={temp_memory_levels=true,_tmp_data=true,private=true}
Tome._no_save_fields=inherited
local custom=roundtrip(id)
assert(custom._no_save_fields.private and custom._no_save_fields~=inherited)
local own={private=true,temporary=true}
custom._no_save_fields=own
custom:loaded()
check(custom,true)
assert(custom._no_save_fields.temporary and custom._no_save_fields.private)
assert(not own.npc_list and not inherited.npc_list and not z._no_save_fields.private)
Tome._no_save_fields=nil

-- Reproduce an old resave with the instance filter missing and an older
-- independent set in the current level. Only new levels drop the copies.
local old=id:cloneFull()
old._no_save_fields=nil
assert(not old.__keep_zone_lists)
-- Use the real ID layout callback with deterministic generation inputs.
rng.float=function() return 1 end
rng.range=function(low) return low end
rng.normal=function(mean) return mean end
rng.table=function(list) return list[1] end
game.state.infiniteDungeonChallenge=noop
local getinfo=debug.getinfo
debug.getinfo=nil
local uncertain=roundtrip(old)
debug.getinfo=getinfo
check(uncertain,false)
check(roundtrip(uncertain),false)
local level=Level.new(1,{marker="map",w=1,h=1,map={},close=function(self) self.closed=true end})
level.data=old:getLevelData(1)
level.data.custom={npc_list={local_item=true}}
old:loadBaseLists()
-- Carry both roots in one graph without a persistent level cache.
level.zone=old
assert(write(level,"legacy")==10)
local past=roundtrip(level)
local restored=past.zone
check(restored,true)
assert(past.map.marker=="map" and past.data.custom.npc_list.local_item)
for key in pairs(lists) do
	assert(past.data[key].BASE~=restored[key].BASE)
	assert(not restored:getLevelData(2)[key])
end
assert(write(past,"legacy-resaved")==6)
-- Replace only procedural map generation. Exercise normal leave, removal,
-- level data creation, reopening and a second load on the following floor.
game.leaveLevel=noop
local generate=Tome.newLevel
function Tome:newLevel(data,lev)
	local nextLevel=Level.new(lev,{w=1,h=1,map={},close=function(self) self.closed=true end,
		reopen=function(self) self.opened=true end})
	nextLevel.zone,nextLevel.data=self,data
	game.level=nextLevel
	return nextLevel
end
for lev=2,3 do
	game.level=past
	local nextLevel,fresh=past.zone:getLevel(game,lev,lev-1)
	assert(fresh and past.map.closed and nextLevel.map.opened)
	assert(nextLevel.data.infinite_dungeon and nextLevel.data.generator.actor.nb_npc)
	assert(write(nextLevel,"next")==2)
	past=roundtrip(nextLevel)
	check(past.zone,true)
end
Tome.newLevel=generate
game.level=nil

-- A persistent event owns its non-reloadable lists and the return path to
-- its parent. Loading the archive, copying the returned zone and reusing
-- the recent-zone cache must not run the parent loader more than once.
local function fixed()
	local def={max_level=1,persistent="zone",reload_lists=false}
	for key in pairs(lists) do def[key]={Entity.new{name=key}} end
	return def
end
local cave=Tome.new("damp-cave-40",fixed())
check(cave,false)
cave.temp_shift_zone=z
cave.temp_shift_level=Level.new(2,{marker="outside"})
cave.temp_shift_level.data=z:getLevelData(2)
cave.memory_levels={[1]=Level.new(1,{marker="inside"})}
cave.memory_levels[1].data=cave:getLevelData(1)
local function teaz(zone)
	local path="/save/slot/"..Savefile:nameSaveZone(zone)
	write(zone,path)
	Zone:enableLastPersistZones(3)
	local loaded=Tome.new(zone.short_name)
	local cached=Tome.new(zone.short_name)
	assert(loaded~=cached and cached.npc_list==loaded.npc_list and cached.loads==loaded.loads)
	assert(cached._no_save_fields==loaded._no_save_fields)
	return cached
end
local parent=teaz(z)
assert(parent.loads==z.loads+1)
check(parent,true)
local back=teaz(cave)
check(back,false)
check(back.temp_shift_zone,true)
assert(back.temp_shift_zone.loads==z.loads+1 and back.temp_shift_level.map.marker=="outside")
assert(back.memory_levels[1].map.marker=="inside")
for key in pairs(lists) do
	assert(back[key][1].name==key and back.memory_levels[1].data[key][1]==back[key][1])
end
assert(write(back,"event")==8)

-- A pending save resolves to the live base object without delayed loading.
Zone:enableLastPersistZones(3)
savefile_pipe.pipe[1]={type="zone",savename="slot",id=Savefile:nameSaveZone(z),baseobject=z}
local pending=Tome.new("regular")
savefile_pipe.pipe[1]=nil
assert(pending.loads==z.loads and pending.npc_list==z.npc_list)
check(pending,true)

-- The dynamic embed contract rebuilds from saved definitions and callbacks.
local function embedded(reload)
	return {max_level=1,reload_lists=reload,
		__embed_lists_def={npc_list="actor",grid_list="exit",object_list="gem",trap_list="pit"},
		__alter_back_custom=function(self) self.grid_list.back="outside" end,
		embed_lists=function(self)
			self.embeds=(self.embeds or 0)+1
			for k,v in pairs(self.__embed_lists_def) do self[k]={v} end
			self:__alter_back_custom()
		end}
end
for _,reload in ipairs{true,"implicit"} do
	local name=reload==true and "dragon" or "example+extra"
	Zone:enableLastPersistZones(3)
	local def=embedded(reload==true and true or nil)
	local dynamic=Tome.new(name,def)
	check(dynamic,reload==true)
	local copy=roundtrip(dynamic)
	check(copy,reload==true)
	assert(copy.embeds==2 and copy.grid_list.back=="outside" and copy.npc_list[1]=="actor")
	assert(copy.__embed_lists_def.trap_list=="pit" and copy.__alter_back_custom)
end

-- Unknown origin, incomplete provenance and a conflicting source never
-- acquire new exclusions just because the inherited loader runs.
local transient=Tome.new("unregistered",{max_level=1})
check(roundtrip(transient),false)
for _,mode in ipairs{"partial","foreign","unknown","addon","loader"} do
	local legacy=z:cloneFull()
	legacy._no_save_fields=nil
	if mode=="partial" then legacy.trap_list=nil
	elseif mode=="foreign" then legacy.grid_list.__loaded_files={["/data/custom.lua"]=true}
	elseif mode=="addon" then legacy.from_addon="other"
	elseif mode=="loader" then
		legacy.loadBaseLists=function(self)
			self.custom_loads=(self.custom_loads or 0)+1
			self.npc_list.custom=true
		end
	else legacy.npc_list.__loaded_files=nil end
	local copy=roundtrip(legacy)
	check(copy,false)
	if mode=="loader" then
		assert(copy.custom_loads==1 and copy.npc_list.custom and write(copy,"custom")==5)
	end
end

-- Start every provenance probe from the same eligible legacy ID archive.
-- No level override, previous opt-out or unrelated callback can mask a guard.
local function legacyID()
	local zone=id:cloneFull()
	zone._no_save_fields=nil
	assert(not next(zone.levels) and not zone.__keep_zone_lists and zone.from_addon=="base")
	local path=zone:getBaseName()
	assert(fs.exists(path.."zone.lua") and zone.loadBaseLists==Zone.loadBaseLists)
	assert(debug.getinfo(zone.alter_level_data,"S").source=="@"..path.."zone.lua")
	for key,stem in pairs(lists) do
		assert(zone[key].__loaded_files[path..stem..".lua"]==true)
	end
	return zone
end
local eligible=legacyID()
assert(write(eligible,"eligible")==5)
local filtered=roundtrip(eligible)
check(filtered,true)
assert(write(filtered,"filtered")==1)
for _,mode in ipairs{"partial","foreign","unknown","addon"} do
	local zone=legacyID()
	if mode=="partial" then zone.trap_list=nil
	elseif mode=="foreign" then zone.grid_list.__loaded_files={["/data/custom.lua"]=true}
	elseif mode=="unknown" then zone.npc_list.__loaded_files=nil
	elseif mode=="addon" then zone.from_addon="other" end
	local copy=roundtrip(zone)
	check(copy,false)
	assert(write(copy,"retained")==5,mode)
end

-- Override only the inherited method during load. No extra function is
-- serialized on the zone, so the callback source check still succeeds.
local alternate=legacyID()
local original=rawget(Tome,"loadBaseLists")
local calls=0
function Tome:loadBaseLists()
	calls=calls+1
	Zone.loadBaseLists(self)
end
local retained=roundtrip(alternate)
Tome.loadBaseLists=original
assert(calls==1 and retained.loadBaseLists==Zone.loadBaseLists)
check(retained,false)
assert(write(retained,"alternate")==5)
print("B155 zone save tests passed")
