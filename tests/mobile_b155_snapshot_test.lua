-- Real ToME game, static zone, save pipe and serializer entry points.
-- Give chunks their PhysFS names, including the built-in zone callbacks.
local function noop() end
local function chunk(path, virtual)
	local f=assert(io.open(path))
	local src=f:read("*a")
	f:close()
	return assert(loadstring(src,"@"..virtual)),src
end

table.insert(package.loaders,2,function(name)
	if name:match("^engine%.") then
		local path="/"..name:gsub("%.","/")..".lua"
		return (chunk("game/engines/default"..path,path))
	end
end)
local pattern={}
local function pat() return setmetatable({},pattern) end
pattern.__add,pattern.__mul,pattern.__pow=pat,pat,pat
package.loaded.lpeg=setmetatable({}, {__index=function() return pat end})
local function surface() return setmetatable({}, {__index={}}) end
core={game={getTime=function() return 50 end,resetLocale=noop,requestNextTick=noop},mouse={},fov={},
	display={newSurface=surface,newFont=surface,getModesList=function() return {} end,forceRedraw=noop},
	wait={manualTick=noop,enableManualTick=noop},serial={}}
chunk("game/thirdparty/config.lua","/config.lua")()
assert(config.loadString("background_saves=true; tome.upload_charsheet=false"))
assert(type(getmetatable(config.settings).__index)=="function" and type(getmetatable(config.settings.tome).__index)=="function")
rng,engine,mod,fs,__uids={},{},{class={}},{},{}
_t=function(s) return s end
require "engine.utils"
string.tformat=string.format
local android=true
util.isAndroid=function() return android end
util.isMobileUI=util.isAndroid
util.steamCanCloud=function() return false end
local function waiter() return {done=noop} end
package.loaded["engine.ui.Dialog"]={simpleWaiter=waiter,simpleWaiterTip=waiter}
for _,name in ipairs{"Map","Astar","Particles","DamageType","Mouse","DebugConsole"} do
	package.loaded["engine."..name]={}
end
package.loaded.tween={}
require "engine.class"
core.shader={active=function() return true end}
local Shader=require "engine.Shader"
local Savefile=require "engine.Savefile"
local Pipe=require "engine.SavefilePipe"
local Level=require "engine.Level"
local Entity=require "engine.Entity"
local Zone=require "engine.Zone"
require "engine.GameTurnBased"
engine.interface={}
engine.interface.GameMusic,engine.interface.GameSound,engine.interface.GameTargeting={},{},{}
engine.interface.PlayerHotkeys={quickhotkeys={},updateQuickHotkeys=noop}
local function tome(name)
	local f,src=chunk("game/modules/tome/class/"..name..".lua","/mod/class/"..name..".lua")
	for dep in src:gmatch('require "([^"]+)"') do package.loaded[dep]=package.loaded[dep] or {} end
	local key="mod.class."..name
	package.loaded[key]=f(key) or package.loaded[key]
	return assert(package.loaded[key])
end
local Tome=tome("Zone")
local Party=tome("Party")
tome("MobileCheckpoint")
local Game=tome("Game")
Game.__mod_info={short_name="tome",version={1,7,6},addons={}}
Tome.npc_class,Tome.grid_class,Tome.object_class,Tome.trap_class=Entity,Entity,Entity,Entity
local base="/data/zones/infinite-dungeon/"
local lists={npc_list="npcs",grid_list="grids",object_list="objects",trap_list="traps"}
fs.exists=function(path) return path:sub(1,#base)==base and path~=base.."events.lua" end
fs.getRealPath=noop
function loadfile(path)
	if path=="/mod/class/NicerTilesOverlays.lua" then return (chunk("game/modules/tome/class/NicerTilesOverlays.lua",path)) end
	if path==base.."zone.lua" then return (chunk("game/modules/tome"..path,path)) end
	assert(fs.exists(path),path)
	return loadstring('newEntity{name="template",define_as="BASE"}',"@"..path)
end
local function resetPipe()
	Pipe.current=nil
	savefile_pipe=Pipe.new()
	return savefile_pipe
end
resetPipe()
local player={level=20,runStop=noop,restStop=noop,name="Hero",
	descriptor={subrace="Human",subclass="Fighter",difficulty="Normal",permadeath="Adventure",world="Infinite"}}
local party=Party.castAs{__ATOMIC=true,members={[player]={main=true}},m_list={player}}
game=Game.castAs{__ATOMIC=true,save_name="slot",turn=42,state={},__coroutines={},player=player,
	last_update=os.time(),log=noop,registerHighscore=noop,saveVersion=noop,takeScreenshot=noop,
	isAddonActive=function() return false end,party=party}
local zone=Tome.new("infinite-dungeon")
game.zone=zone
game.level=Level.new(20,{})
rng.float=function() return 1 end
rng.range=function(low) return low end
rng.normal=function(mean) return mean end
rng.table=function(list) return list[1] end
game.state.infiniteDungeonChallenge=noop
game.level.data=zone:getLevelData(20)
game.level.last_iteration=42
for key in pairs(lists) do
	assert(zone._no_save_fields[key] and not game.level.data[key])
	for i=1,32 do zone[key][i+1]=Entity.new{name=key..i} end
end
local function request(background)
	local pipe=resetPipe()
	pipe._bg_checkpoint_mode=background
	assert(game:saveGame())
	local entry=assert(pipe.pipe[1])
	assert(entry.baseobject==game and entry.nb_objects==pipe.total_nb)
	return entry.object,entry
end
local full,count=game:cloneForSave()
local slim,entry=request()
print("Full and queued object counts",count,entry.nb_objects)
assert(entry.nb_objects==count-4*33,"filtered prototypes still cloned")
for key in pairs(lists) do
	assert(slim.zone[key]==nil and full.zone[key]~=zone[key] and full.zone[key].BASE~=zone[key].BASE)
	assert(slim.zone._no_save_fields[key] and zone[key].BASE)
end

assert(slim.zone._no_save_fields~=zone._no_save_fields)
assert(game:cloneForSave(zone).zone.npc_list and zone:cloneFull().npc_list and zone:cloneCustom().npc_list)

-- Stand in for native toZip: record the exact filtered fields and follow
-- class references using Savefile's real object queue.
local records={}
function core.serial.new(zip,name,add,allow,deny,extra)
	return {toZip=function(_,o)
		local row={}
		records[o]=row
		for k,v in pairs(o) do
			if (not allow or allow[k]~=nil) and (not deny or deny[k]==nil) and (not extra or extra[k]==nil) then
				row[k]=v
				if type(v)=="table" and v.__CLASSNAME then add(v) end
			end
		end
	end}
end
local function serialize(g)
	local sf=Savefile.new("slot")
	assert(sf:saveObject(g,"game.teag")==4)
	sf:close()
	assert(records[g].zone==g.zone and records[g].level==g.level)
	assert(not records[g.level].last_iteration and game.level.last_iteration==42)
	for key in pairs(lists) do assert(records[g.zone][key]==nil) end
	assert(not records[g.zone]._no_save_fields and records[g.zone].short_name=="infinite-dungeon")
end
serialize(full)
serialize(slim)
local function equivalent(a,b,seen)
	if type(a)~="table" then assert(a==b) return end
	if seen[a] then assert(seen[a]==b) return end
	seen[a]=b
	a,b=records[a] or a,records[b] or b
	for k,v in pairs(a) do
		if type(k)=="table" then assert(k==full.player) k=slim.player end
		equivalent(v,b[k],seen)
	end
	for k in pairs(b) do
		if type(k)=="table" then assert(k==slim.player) k=full.player end
		assert(a[k]~=nil)
	end
end
-- The game updates its play time at serialization.
records[full].total_playtime=records[slim].total_playtime
equivalent(full,slim,{})

-- Real pipe retry and exit wait. Native storage and platform metadata are
-- in memory; both attempts must use the very same isolated snapshot.
assert(slim:getSaveDescription().name=="Hero" and slim:isLoadable() and not slim:isTainted())
assert(slim:getPlayer(true)==slim.player and slim.party:findMember{main=true}==slim.player)
fs.mkdir,fs.mount,fs.umount=noop,noop,noop
truncate_printlog,get_printlog=noop,function() return {} end
fs.open=function() return {write=noop,close=noop} end
fs.getRealPath=function(path) if path=="/save/slot/game.teag" then return path end end
local attempts=0
core.serial.threadSave=function() attempts=attempts+1 end
core.serial.popSaveReturn=function() return "/save/slot/game.teag",attempts>1 end
for _,background in ipairs{false,true} do
	attempts=0
	local copy,p=request(background)
	assert(not copy.zone.npc_list and p.receipt and (p.cooperative==true)==background)
	assert(savefile_pipe:doLoad("slot","game")==game)
	assert(savefile_pipe:drainHeadless(2500))
	assert(attempts==2 and p.receipt.result and p.object==copy and records[copy.zone])
end
-- Excluded from Game:save. Neither the probe nor a discarded candidate may
-- invoke plugin lookups that the ordinary clone would not have made.
local failures={}
local function regression(label,probe)
	local ok,err=pcall(probe)
	if not ok then failures[#failures+1]=label.." "..tostring(err) end
end
local calls={}
game.scratch=setmetatable({__CLASSNAME="addon.Scratch"}, {__index=function(_,key)
	calls[key]=(calls[key] or 0)+1
	if key=="save" or key=="onSaving" then error("unexpected lookup "..key) end
end})
for _,key in ipairs{"save","onSaving"} do
	if key=="onSaving" then game.scratch.save=class.save end
	calls={}
	game:cloneForSave()
	local baseline=calls
	calls={}
	regression("excluded "..key,function()
		local copy=request()
		assert(savefile_pipe:drainHeadless(2500))
		assert(not records[copy].scratch and not calls.save and not calls.onSaving)
		for k,n in pairs(calls) do assert(n==baseline[k],k) end
		for k,n in pairs(baseline) do assert(n==calls[k],k) end
	end)
end
game.scratch=nil
-- A table-valued chain can also end at an untrusted function. No probe
-- should execute that function or trust an advertised metatable.
local reads=0
local function trap(_,key)
	if key=="loadList" or key=="save" or key=="onSaving" or key=="infinite_dungeon" then
		reads=reads+1
		error("unexpected inherited lookup "..key)
	end
end
local indirect=setmetatable({}, {__index=trap})
game.scratch=setmetatable({__CLASSNAME="addon.Nested"}, {__index=indirect})
assert(request().zone.npc_list)
game.scratch=nil
zone.npc_class=setmetatable({}, {__index=trap,__metatable={__index=Entity}})
assert(request().zone.npc_list)
zone.npc_class=nil
local data=game.level.data
game.level.data=indirect
assert(request().zone.npc_list)
game.level.data=data
assert(reads==0)
assert(not request().zone.npc_list)

for _,key in ipairs{"getSaveDescription","isLoadable","isTainted","getPlayer","findMember"} do
	local owner=key=="findMember" and party or game
	local original=owner[key]
	local checked=false
	owner.zone=zone
	owner[key]=function(self,...)
		if self~=owner then
			assert(self.zone.npc_list.BASE and self.zone.npc_list~=zone.npc_list)
			checked=true
		end
		return original(self,...)
	end
	regression(key,function()
		local copy=request()
		assert(savefile_pipe:drainHeadless(2500) and checked and copy.zone.npc_list)
	end)
	owner[key]=nil
	if owner==party then party.zone=nil end
end

-- Encounter B through the templates before A. An ordinary clone memoizes
-- C for B, whereas visiting A first would copy B itself (one hop only).
local c={marker="C"}
local b={__ATOMIC=true,__SAVEINSTEAD=c,marker="B"}
local a={__ATOMIC=true,__SAVEINSTEAD=b}
zone.npc_list.chain=b
local oldState=game.state
game.state={zone,a}
regression("chain",function()
	local ordinary=game:cloneForSave()
	assert(ordinary.state[2]==ordinary.zone.npc_list.chain and ordinary.state[2].marker=="C")
	local copy=request()
	assert(copy.state[2].marker=="C",copy.state[2].marker)
	assert(copy.state[2]==copy.zone.npc_list.chain)
end)
-- Conversely, when the skipped edge reaches A first, the one-hop clone
-- of B is already memoized before the retained reference to B is visited.
zone.npc_list.chain=a
game.state={zone,b}
regression("reverse chain",function()
	local ordinary=game:cloneForSave()
	assert(ordinary.state[2]==ordinary.zone.npc_list.chain and ordinary.state[2].marker=="B")
	local copy=request()
	assert(copy.state[2].marker=="B",copy.state[2].marker)
	assert(copy.state[2]==copy.zone.npc_list.chain)
end)
zone.npc_list.chain=nil
local nested={[a]=true}
nested.loop=nested
zone.grid_list.extra={nested,nested}
regression("nested key",function()
	local ordinary=game:cloneForSave()
	assert(ordinary.state[2].marker=="B" and ordinary.zone.grid_list.extra[1][ordinary.state[2]])
	local copy=request()
	assert(copy.state[2].marker=="B",copy.state[2].marker)
	local extra=copy.zone.grid_list.extra
	assert(extra[1][copy.state[2]] and extra[1]==extra[2] and extra[1].loop==extra[1])
end)
zone.grid_list.extra=nil
-- Replacement lookup can follow inheritance even though cloning only
-- iterates raw fields. The outer redirect leads to a plain container of A.
zone.trap_list.proxy=setmetatable({}, {__index={__ATOMIC=true,__SAVEINSTEAD={inside=a}}})
regression("inherited redirect",function()
	local ordinary=game:cloneForSave()
	assert(ordinary.state[2].marker=="B")
	local copy=request()
	assert(copy.state[2]==copy.zone.trap_list.proxy.inside and copy.state[2].marker=="B")
end)
game.state,zone.trap_list.proxy=oldState,nil
assert(#failures==0,table.concat(failures," / "))

-- No retained redirect means no inspection of omitted lists. With a
-- redirect, an unknown index must cause fallback before any plugin lookup.
local lookups=0
zone.object_list.unknown=setmetatable({}, {__index=function() lookups=lookups+1 end})
assert(not request().zone.object_list and lookups==0)
game.state={zone,b}
game:cloneForSave()
local expected=lookups
lookups=0
assert(request().zone.object_list and expected>0 and lookups==expected)
zone.object_list.unknown=nil

-- Use the real tile replacement path with a shared single-hop redirect.
-- Scanning its cyclic container must neither deep-copy the entire list
-- nor make the shared retained edge point back into the live graph.
local NicerTiles=tome("NicerTiles")
local Map=require "engine.Map"
Map.tiles={nicer_tiles=true}
local tile=Entity.new{name="floor",define_as="FLOOR",nice_tiler={method="replace"}}
NicerTiles.new():handle({map=function() return tile end},1,1)
local original=assert(tile.__SAVEINSTEAD)
assert(original.__ntl and not original.__SAVEINSTEAD)
local shared={[tile]=original}
shared.loop=shared
zone.grid_list.extra={shared,shared}
game.state={zone,tile,shared,original}
local optimized=request()
assert(not optimized.zone.grid_list and optimized.state[2]==optimized.state[4])
assert(optimized.state[2]~=original and optimized.state[3]~=shared)
assert(optimized.state[3][optimized.state[2]]==optimized.state[2] and optimized.state[3].loop==optimized.state[3])
-- A later save must inspect the changed template graph again.
zone.grid_list.extra[3]={__ATOMIC=true,__SAVEINSTEAD=tile}
assert(request().zone.grid_list)
game.state,zone.grid_list.extra=oldState,nil

-- Stop at the first rejected memo miss. Only the private rejection marker
-- permits fallback; a business error must reach the original caller.
local first,last={},{}
local root=Game.castAs{first,last}
local visits=0
assert(not class.cloneForZoneSave(root,zone,function(o)
	visits=visits+1
	assert(o~=last)
	return o~=first
end))
assert(visits==2)
local ok,err=pcall(class.cloneForZoneSave,root,zone,function(o)
	if o==first then error(last,0) end
	return true
end)
assert(not ok and err==last)

-- The production delayed shader has a functional index for "shad" only.
game.shader=Shader.new("resources",{delay_load=true})
local shaderCopy=request()
assert(not shaderCopy.zone.npc_list and shaderCopy.shader~=game.shader)
assert(rawget(game.shader,"old_meta") and rawget(shaderCopy.shader,"old_meta"))
game.shader.onSaving=noop
assert(request().zone.npc_list)
game.shader.onSaving=nil
setmetatable(game.shader,{__index=trap})
assert(request().zone.npc_list and reads==0)
game.shader=nil
local exited=false
engine.GameTurnBased.onExit=function() exited=true end
package.loaded["engine.ui.Dialog"].yesnoPopup=function(_,_,_,cb) return cb end
game.hasDialogUp=function() return false end
resetPipe()
game:onExit()
game.quit_dialog(true)
assert(exited and not savefile_pipe.last_save_failed)
game.quit_dialog=nil
fs.getRealPath=noop

-- Aliases, old level data, equipment, keys and replacements remain real
-- independent copies, even when they point into the omitted lists.
local npc=zone.npc_list.BASE
local other=zone:cloneForSave()
game.level.data.npc_list=zone.npc_list
game.level.data.grid_list={old=Entity.new{name="old"}}
game.level.entities[1]=npc
player.equipment=zone.object_list.BASE
player.quest={zone=zone,other=other,trap_list=zone.trap_list,[zone]=npc,[false]=true}
player.quest.self=player.quest
player.quest[npc]=zone.npc_list
player.replacement={__ATOMIC=true,__SAVEINSTEAD=player.equipment}
player.zone_ref={__ATOMIC=true,__SAVEINSTEAD=zone}
local copy,p=request()
local q=copy.player.quest
assert(not copy.zone.npc_list and q.zone==copy.zone and copy.player.zone_ref==copy.zone)
assert(q.self==q and q[false] and q[copy.zone]==copy.level.entities[1])
assert(q[copy.level.entities[1]]==copy.level.data.npc_list and copy.level.data.npc_list.BASE==copy.level.entities[1])
assert(q.other~=other and q.other.npc_list.BASE~=other.npc_list.BASE and q.other.npc_list.BASE)
assert(copy.level.data.grid_list.old.name=="old" and copy.level.data.grid_list.old~=game.level.data.grid_list.old)
assert(copy.player.replacement==copy.player.equipment and copy.player.equipment~=player.equipment)
assert(q.trap_list~=zone.trap_list and q.trap_list.BASE~=zone.trap_list.BASE)
local _,all=game:cloneForSave()
assert(p.nb_objects==all-65)
npc.name="changed"
assert(copy.level.entities[1].name=="template" and request().level.entities[1].name=="changed")
player.quest,player.replacement,player.zone_ref,player.equipment=nil,nil,nil,nil
game.level.data.npc_list,game.level.data.grid_list,game.level.entities[1]=nil,nil,nil

local function complete(c)
	for key in pairs(lists) do
		assert(c.zone[key] and c.zone[key]~=game.zone[key] and c.zone[key].BASE~=game.zone[key].BASE,key)
	end
end
local function overridden(t,k,v)
	local old=rawget(t,k)
	t[k]=v
	complete(request())
	t[k]=old
end
-- No positive decision persists from one save into the next.
overridden(zone,"__keep_zone_lists",true)
overridden(zone,"reload_lists",true)
overridden(zone,"reload_lists",false)
overridden(zone,"from_addon","other")
overridden(zone,"embed_lists",noop)
overridden(zone,"levels",{[20]={grid_list={special=true}}})
overridden(zone,"loadBaseLists",noop)
overridden(Tome,"load",noop)
overridden(Tome,"loaded",noop)
overridden(Tome,"onLoadZoneFile",noop)
overridden(zone,"getBaseName",function() return base end)
overridden(zone,"npc_class",{loadList=noop})
overridden(zone,"alter_level_data",noop)
overridden(zone,"_no_save_fields",nil)
overridden(zone,"__CLASSNAME","engine.Zone")
overridden(zone,"infinite_dungeon",false)
overridden(game.level.data,"infinite_dungeon",false)
overridden(game.level.data,"short_name","other")
overridden(game,"_is_chronoworld_snapshot",true)
overridden(game,"__threads",zone.grid_list)
overridden(game,"defaultSavedFields",noop)
overridden(game,"__CLASSNAME","other.Game")
overridden(Game.__mod_info,"short_name","other")
overridden(fs,"exists",function() return false end)
overridden(debug,"getinfo",nil)
overridden(class,"cloneForZoneSave",nil)
overridden(Zone,"canSkipDungeonLists",nil)
overridden(Savefile,"saveGame",noop)
overridden(Savefile,"saveObject",noop)
overridden(Savefile,"new",noop)
overridden(Savefile,"init",noop)
overridden(Entity,"loadList",noop)
overridden(game,"save",Game.saveGame)
overridden(game.level,"onSaving",Level.loaded)
local fakeZone=zone:cloneForSave()
setmetatable(fakeZone,{__index=setmetatable({},{__index=Tome})})
overridden(game,"zone",fakeZone)
for key,stem in pairs(lists) do
	overridden(zone._no_save_fields,key,nil)
	overridden(zone[key].__loaded_files,base..stem..".lua",nil)
end
for _,t in ipairs{game,zone,game.level} do
	overridden(t,"save",noop)
	overridden(t,"onSaving",noop)
end
-- A separate archived class could inspect its zone at save time.
local observer=Entity.new{name="observer"}
observer.zone=zone
game.state.observer=observer
overridden(observer,"save",noop)
overridden(observer,"onSaving",noop)
game.state.observer=nil
local customCalls=0
overridden(game,"cloneForSave",function(self,...)
	assert(select("#",...)==0)
	customCalls=customCalls+1
	return class.cloneForSave(self)
end)
assert(customCalls==1)
local alternate=zone:cloneForSave()
alternate.marker=true
zone.__SAVEINSTEAD=alternate
local replaced=request()
assert(replaced.zone.marker and replaced.zone.npc_list and replaced.zone~=alternate)
zone.__SAVEINSTEAD=nil

-- Dynamic definitions can reuse every static function and file.
for _,mode in ipairs{"implicit","explicit"} do
	Zone:enableLastPersistZones(3)
	local def=loadfile(base.."zone.lua")()
	if mode=="explicit" then def.reload_lists=true end
	game.zone=Tome.new("infinite-dungeon",def)
	game.zone._no_save_fields=zone._no_save_fields
	complete(request())
end
game.zone=zone
local restored=zone:cloneForSave()
restored._no_save_fields=nil
restored:loaded()
game.zone=restored
assert(not request().zone.npc_list)
game.zone=zone
android=false
complete(request())
android=true
local exported
party.setPlayer=noop
player.saveUUID=function() exported=game end
config.settings.tome.upload_charsheet=true
complete(request())
complete(exported)
config.settings.tome.upload_charsheet=false
party.setPlayer,player.saveUUID=nil,nil
local realSettings=config.settings.tome
config.settings.tome=setmetatable({}, {__index=function() error("unexpected setting lookup") end})
complete(request(true))
config.settings.tome=realSettings

-- Standalone and foreign writer requests retain the original calling contract.
local opts={snapshot_zone=zone,receipt={}}
complete(resetPipe():push("slot","game",game))
complete(resetPipe():push("slot","game",game,nil,nil,{snapshot_zone=zone}))
complete(resetPipe():push("slot","game",game,nil,nil,{snapshot_zone=other,receipt={}}))
complete(resetPipe():push("slot","game",game,"engine.Savefile",nil,opts))
complete(resetPipe():push("other","game",game,nil,nil,opts))
complete(resetPipe():push("slot","game",game,nil,noop,opts))
complete(resetPipe():push("slot","game",game:cloneForSave(),nil,nil,opts))
local independent=resetPipe():push("slot","zone",zone,nil,nil,opts)
assert(independent.npc_list and independent.npc_list~=zone.npc_list)
local pipe=resetPipe()
Pipe.current={}
complete(pipe:push("slot","game",game,nil,nil,opts))
pipe=resetPipe()
savefile_pipe={}
complete(pipe:push("slot","game",game,nil,nil,opts))
package.loaded["test.writer"]={nameSaveGame=function(self,root,...)
	assert(root==game and select("#",...)==0)
	return "game.teag"
end}
pipe=resetPipe()
pipe.saveclass="test.writer"
complete(pipe:push("slot","game",game,nil,nil,opts))
assert(not request().zone.npc_list)
print("B155 dungeon snapshot tests passed")
