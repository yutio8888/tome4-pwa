-- Exercise complete production classes. Only the filesystem, worker, renderer
-- and unrelated game dependencies are simulated. Never open a player archive.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
require "engine.class"
local function noop() end
local function new() return {} end
local android, now, wakes, shots = true, 0, 0, 0
local staged, replies, messages = {}, {}, {}
local hold, fail, missing, invalid, broken
local counts = {}
function string:capitalize() return self:sub(1,1):upper() .. self:sub(2) end
string.tformat = string.format
_t = function(s) return s end
util = {isAndroid=function() return android end, isMobileUI=function() return android end, steamCanCloud=function() return false end}
config = {settings={background_saves=true, tome={}}}
core = {
	game={resetLocale=noop, getTime=function() return now end, requestNextTick=function() wakes=wakes+1 end},
	display={redrawingForSavefileScreenshot=function() return false end},
	mouse={get=function() return 0,0 end}, key={modState=noop},
	serial={
		threadSave=function()
			for _, path in ipairs(staged) do table.insert(replies, 1, path) end
			staged = {}
		end,
		popSaveReturn=function()
			if hold==true or (hold and hold==replies[1]) then return end
			local path = table.remove(replies, 1)
			if path == missing then return path end
			return path, path ~= fail
		end,
		waitSaveReturn=function(ms) now = now + ms end,
	},
}
local objectCount, objectCost, manualTicks = 1, 0, 0
local beforeSaveObject
core.wait = {manualTick=function(n) manualTicks=manualTicks+n end}
local function serialize(self, obj)
	local path = obj.path
	counts[path] = (counts[path] or 0) + 1
	if path == broken then error("serialization") end
	local n = obj.size or (path=="game" and objectCount or 1)
	local index = 0
	local function save()
		index=index+1
		if index==broken then error("object serialization") end
		now=now+(type(objectCost)=="table" and objectCost[index] or objectCost)
	end
	obj.save=function()
		save()
		for i=2,n do self:addToProcess({save=save}) end
	end
	if beforeSaveObject then beforeSaveObject(self,obj) end
	assert(self:saveObject(obj, path..".tmp")==n)
	staged[#staged+1] = path
end
local archive = {
	nameSaveGame=function() return "game" end, nameSaveWorld=function() return "world" end,
	nameSaveZone=function() return "zone" end, nameSaveLevel=function() return "level" end,
	checkValidity=function(_, kind) return kind ~= invalid end,
}
local dialog = {yesnoPopup=function(_, _, _, cb) return cb end, simpleWaiter=function() return {done=noop} end}
package.loaded["engine.ui.Dialog"] = dialog
-- Exercise the real process stack and yield points with synthetic objects.
local Savefile = require "engine.Savefile"
function archive.new(name, cooperative)
	local writer = Savefile.new(name, cooperative)
	writer.saveGame, writer.saveWorld = serialize, serialize
	writer.saveZone, writer.saveLevel = serialize, serialize
	writer.checkValidity = archive.checkValidity
	return writer
end
package.loaded["engine.Savefile"] = archive
local Pipe = require "engine.SavefilePipe"
local checkpoint = require "class.MobileCheckpoint"
package.loaded["mod.class.MobileCheckpoint"] = checkpoint
engine.interface = {GameMusic={loaded=noop},GameSound={loaded=noop},GameTargeting={}}
package.loaded["engine.Mouse"] = {}
package.loaded["engine.DebugConsole"] = {}
package.loaded["engine.Shader"] = {cleanup=noop}
package.loaded.tween = {}
core.display.getModesList=new
core.game.checkError=noop
local Turns = require "engine.GameTurnBased"
Turns.loaded, Turns.display, Turns.onExit = noop, noop, noop
engine.Entity = {}
engine.interface.PlayerHotkeys = {updateQuickHotkeys=noop}
engine.KeyBind = {new=new}
engine.World = {}
mod = {class={interface={WorldAchievements={}}}}
package.loaded["mod.class.uiset.Mobile"] = {new=new}
package.loaded["mod.class.Zone"] = {setup=noop}
package.loaded["engine.Map"] = {setViewerActor=noop}
local function production(name)
	local file = "game/modules/tome/class/"..name..".lua"
	local src = assert(io.open(file))
	for dep in src:read("*a"):gmatch('require "([^"]+)"') do
		package.loaded[dep] = package.loaded[dep] or {}
	end
	src:close()
	local key = "mod.class."..name
	assert(loadfile(file))(key)
	return assert(package.loaded[key])
end
local Game, World = production("Game"), production("World")
local Party = production("Party")
local function clone(o) return {path=o.path,turn=o.turn,size=o.size}, o.size or 1 end
local function player() return {runStop=noop,restStop=noop,no_party_class=true,hotkeys_sorted=true,
	enoughEnergy=function() return true end,getName=function() return "member" end} end
local g = setmetatable({
	path="game", save_name="slot", turn=240, level={}, player=player(), dialogs={}, paused=true,
	registerHighscore=noop, cloneForSave=clone, saveVersion=noop, __coroutines={}, logPlayer=noop,
	takeScreenshot=function() shots=shots+1 end, onTickEndExists=noop, targetOnTick=function(self)
		local co = self:getCoroutine("savefilepipe")
		assert(not co or coroutine.status(co) ~= "dead", "stale registration after out-of-band drain")
	end,
	displayDelayedLogMessages=noop, displayDelayedLogDamage=noop, setupDisplayMode=noop, onTickEnd=noop,
	hasDialogUp=noop, syncAndroidForegroundFpsCap=noop, bignews={display=noop},
	log=function(fmt, text) if fmt == "%s" then messages[#messages+1]=text end end,
}, {__index=Game})
game = g
world = setmetatable({path="world",cloneForSave=clone}, {__index=World})
local p = Pipe.new()
savefile_pipe = p
local function frame()
	g.uiset = {display=noop,no_ui=true,hotkeys_display={}}
	g:display(1)
end
local function waitingFrames()
	local turn=g.turn
	for i=1,8 do
		assert(p.saving and p._waiting_native_io)
		local before=wakes
		frame()
		assert(wakes==before+1)
		assert(g:tick()==true, "paused native wait must return to SDL_WaitEvent")
		assert(g.turn==turn and g.paused)
	end
end
local function releaseOnFrame()
	local before=wakes
	hold=false
	frame()
	assert(wakes==before+1)
	assert(g:tick() and not p._waiting_native_io and not p.saving)
end
local function finish()
	for _=1,12 do
		if not p.co or coroutine.status(p.co) == "dead" then return end
		g:tick()
	end
	error("pipe stuck")
end
local function expect(text)
	frame()
	assert(g:checkpointToast(now) == text, tostring((g:checkpointToast(now))))
	local n = #messages
	frame()
	assert(n == #messages)
end
assert(g:onAppBackground() and #messages == 0 and shots == 0)
assert(g:tick() and not g:getCoroutine("savefilepipe"))
expect("Saved · game turn 240")
now=16000
assert(not g:onAppBackground())
frame()
assert(#messages==2 and messages[2]:find("10 turns") and counts.game==1 and counts.world==1)
g.turn=241
p.waiton={busy=true}
assert(not g:onAppBackground())
p.waiton=nil
p.unresolved_waiton={busy=true}
g:tick()
assert(#p.pipe==0)
p.unresolved_waiton=nil
g._tick_slice_state={mainlev=g.level}
g.turn=245
assert(not g:onAppBackground())
expect("Save pending · last saved at game turn 240")
g:tick()
assert(#p.pipe==0)
g._tick_slice_state=nil
g._tick_in_progress=1
g:tick()
assert(#p.pipe==0)
g._tick_in_progress=nil
config.settings.background_saves=false
frame()
assert(wakes>0 and g:tick()==false and #p.pipe==2 and counts.game==1)
assert(p.pipe[1].object.turn==245 and p.pipe[2].type=="world" and shots==0)
-- Both archives must yield even with ordinary background saves disabled.
hold=true
assert(not g:tick() and not p._waiting_native_io)
assert(counts.game==2 and counts.world==1 and #staged==0, "game serialization must yield")
assert(not g:tick() and not p._waiting_native_io)
assert(counts.world==2 and #staged==1 and staged[1]=="game", "world serialization must yield")
assert(g:tick() and p._waiting_native_io, "foreground save must sleep on native wait")
waitingFrames()
releaseOnFrame()
config.settings.background_saves=true
expect("Saved · game turn 245")
g.turn=246
assert(not g:onAppBackground())
g.turn=247
assert(not g:onAppBackground())
now=30999
g:tick()
assert(#p.pipe==0)
now=31000
g:tick()
assert(#p.pipe==2 and p.pipe[1].object.turn==247)
fail="world"
finish()
expect("Save failed · retry from Menu → Save Game")
assert(counts.world==4 and counts.game==3)
now=50000
g:tick()
assert(#p.pipe==0)
fail=nil
assert(g:saveGame())
finish()
expect("Saved · game turn 247")
assert(not g:onAppBackground() and shots==1)
fail="game"
g:saveGame()
finish()
fail=nil
assert(g:onAppBackground()) -- failed manual save cannot suppress the same turn
now=70000
g.turn=248
wakes=0
hold=true
assert(not g:onAppBackground() and now==72500)
expect("Save result unconfirmed")
assert(wakes>0)
waitingFrames()
assert(not g:onAppBackground())
g.turn=249
assert(not g:onAppBackground())
releaseOnFrame()
expect("Save pending · last saved at game turn 248")
now=85000
g:tick()
finish()
expect("Saved · game turn 249")
now=100000
g.turn=250
missing="world"
assert(not g:onAppBackground())
expect("Save result unconfirmed")
missing=nil
for _, mode in ipairs{"invalid","broken"} do
	now=now+15000
	if mode=="invalid" then invalid="game" else broken="world" end
	local before = #messages
	assert(not g:onAppBackground())
	if mode=="invalid" then
		expect("Save failed · retry from Menu → Save Game")
	else
		frame()
		assert(#messages==before and counts.world>0 and p.last_save_failed)
	end
	invalid, broken=nil,nil
end
for _, mode in ipairs{"dead","player","name","loaded","exit","birth"} do
	p.saving=true
	assert(not g:onAppBackground())
	p.saving=false
	if mode=="dead" then g.player.dead=true
	elseif mode=="player" then g.player=player()
	elseif mode=="name" then g.save_name=g.save_name.."x"
	elseif mode=="loaded" then g:loaded()
	elseif mode=="exit" then
		core.display.forceRedraw=noop
		g:onExit()
		g.quit_dialog(true)
		g.quit_dialog=nil
	else g.creating_player=true end
	frame()
	g.player.dead=nil
	g.creating_player=nil
	now=now+20000
	g:tick()
	assert(#p.pipe==0 and not g:checkpointToast(now), mode)
end
-- A manual save supersedes the previous generation while forceWait consumes
-- the old worker completion. Detached receipts cannot report on the new pair.
g.turn=300
hold=true
assert(not g:onAppBackground())
local old = assert(p.waiton.game.receipt)
local oldWorld = assert(p.waiton.world.receipt)
hold=false
g.turn=301
g:saveGame()
assert(old.result and oldWorld.result and #p.pipe==2 and p.pipe[1].receipt~=old)
fail="world"
finish()
fail=nil
expect("Save failed · retry from Menu → Save Game")
assert(messages[#messages-1]=="Last confirmed save at game turn 300" and messages[#messages]:find("10 turns"), "lost late paired success")
old.result=true
frame()
assert(g:checkpointToast(now)=="Save failed · retry from Menu → Save Game")
g:saveGame()
finish()
expect("Saved · game turn 301")
assert(not g:onAppBackground())

-- Use production party control and membership lookup. The controlled
-- actor can change while the main character and save slot remain stable.
local main, companion=g.player, player()
main.__te4_uuid="main"
g.party=setmetatable({player=main,members={[main]={main=true},[companion]={}},
	m_list={main,companion}}, {__index=Party})
now=now+15000
g.turn=302
assert(g:onAppBackground())
expect("Saved · game turn 302")
g.turn=303
assert(not g:onAppBackground())
assert(g.party:setPlayer(companion,true) and g.player==companion)
expect("Save pending · last saved at game turn 302")
assert(not g:onAppBackground())
now=now+15000
assert(g:tick()==false and #p.pipe==2)
finish()
expect("Saved · game turn 303")
assert(g.party:setPlayer(main,true))
now=now+15000
assert(not g:onAppBackground())
for _, change in ipairs{"uuid","main","dead","controller"} do
	p.saving=true
	g.turn=g.turn+1
	assert(not g:onAppBackground())
	p.saving=false
	assert(g.party:setPlayer(companion,true))
	if change=="uuid" then main.__te4_uuid="replacement"
	elseif change=="main" then
		g.party.members[main].main=nil
		g.party.members[companion].main=true
	elseif change=="dead" then main.dead=true
	else companion.dead=true end
	frame()
	g:tick()
	assert(#p.pipe==0 and not g:checkpointToast(now),change)
	main.dead, companion.dead=nil,nil
	g.party.members[main].main, g.party.members[companion].main=true,nil
	assert(g.party:setPlayer(main,true))
end
g.party=nil

-- Repeated duplicate pushes force the previous completion after begin.
-- Only the current pair and one predecessor may remain reachable.
g:loaded()
now=now+15000
g.turn=400
hold=true
assert(not g:onAppBackground())
hold=false
local receipts=setmetatable({}, {__mode="v"})
for i=1,8 do
	g.turn=400+i
	assert(g:saveGame() and #p.pipe==2)
	receipts[i]=p.pipe[1].receipt
end
collectgarbage("collect")
for i=1,6 do assert(not receipts[i], "obsolete generation retained") end
fail="world"
finish()
fail=nil
expect("Save failed · retry from Menu → Save Game")
assert(messages[#messages-1]=="Last confirmed save at game turn 407")

-- Manual saves still need a wake path after notification state is reset.
g:loaded()
g:saveGame()
hold=true
for i=1,3 do
	if p._waiting_native_io then break end
	assert(not g:tick() or p._waiting_native_io)
end
waitingFrames()
local acts, turn=0,g.turn
g.energy_to_act,g.energy_per_tick=1000,100
g.level.sublevels,g.entities={},{}
g.level.e_array={{energy={value=1000},act=function() acts=acts+1 end}}
g.onTurn=noop
g.paused=false
assert(not g:tick() and acts==1 and g.turn==turn+1 and p._waiting_native_io)
g.paused=true
releaseOnFrame()

-- The host baseline had 448 game objects plus one world object. Simulate
-- long gaps between frames and a frozen clock within each serialization slice.
g:loaded()
g.turn=500
p.saving=true
assert(not g:onAppBackground())
p.saving=false
objectCount=448
local initial=manualTicks
assert(g:tick()==false and #p.pipe==2)
frame()
expect("Save pending")
local logged=#messages
hold=true
for i=1,14 do
	now=now+300
	assert(not g:tick() and p.current_nb==32*i and #staged==0, "checkpoint object cap")
	frame()
	assert(#messages==logged, "active serialization must stay pending")
end
assert(not g:tick() and p.current_nb==449 and #staged==1)
assert(manualTicks-initial==449 and g:tick() and p._waiting_native_io)
frame()
assert(#messages==logged)
now=now+2500
expect("Save result unconfirmed")
releaseOnFrame()
expect("Saved · game turn 500")

-- A slice starts on resume, excludes time between frames and yields after
-- the last object even if the final batch is short.
local function slices(cost, expected, mobile, headless, class)
	android,objectCost,objectCount=mobile,cost,7
	local before,receipt=manualTicks,{}
	p:push(g.save_name,"game",g,class,nil,{headless=headless, receipt=receipt, skip_screenshot=true})
	for _,n in ipairs(expected) do
		now=now+100
		assert(not g:tick() and p.current_nb==n and #staged==0, "serialization slice boundary")
		assert(receipt.progress_ms==now and receipt.result==nil)
	end
	local last=now
	now=now+100
	assert(g:tick() and not p.saving and manualTicks-before==7)
	assert(receipt.progress_ms==last and receipt.result==true)
end
local individual={1,2,3,4,5,6,7}
for _,headless in ipairs{false,true} do
	slices(1,{3,6,7},true,headless)
	slices(8,individual,true,headless)
	slices(0,{7},true,headless)
	slices({2,-1,0,0,3,0,0},{2,5,7},true,headless)
	slices(0,individual,false,headless)
end
package.loaded["test.ExtensionSave"]=archive
slices(0,individual,true,false,"test.ExtensionSave")
package.loaded["test.ExtensionSave"]=nil

-- An ordinary save must advance both archives while paused on one turn.
do
	g:loaded()
	local turn,before=g.turn,manualTicks
	objectCount,world.size=652,33
	assert(g:saveGame() and #p.pipe==2)
	local a,b=p.pipe[1].receipt,p.pipe[2].receipt
	for i=1,21 do
		now=now+300
		assert(not g:tick() and p.current_nb==math.min(32*i,652) and #staged==0)
		assert(g.turn==turn and a.progress_ms==now and not b.progress_ms and not a.result)
		assert(not g:onAppBackground() and #p.pipe==1)
	end
	local last=now
	for _,n in ipairs{684,685} do
		now=now+300
		assert(not g:tick() and p.current_nb==n and #staged==1)
		assert(a.progress_ms==last and b.progress_ms==now and not b.result)
	end
	hold=true
	assert(g:tick() and p._waiting_native_io and manualTicks-before==685)
	now=now+300
	assert(g:tick() and b.progress_ms==now-300 and not a.result and not b.result)
	releaseOnFrame()
	assert(a.result and b.result and g.turn==turn and not g:onAppBackground())
	world.size=nil
end

-- Standard zone/level entries have no receipt. A failed native write must
-- restart the budget on a fresh writer and call the completion only once.
config.settings.cheat=true -- isolate retries from the follow-up game save
for _,kind in ipairs{"zone","level"} do
	local done,before=0,manualTicks
	fail=kind
	p:push("slot",kind,{path=kind,size=34,cloneForSave=clone},nil,function() done=done+1 end)
	local writer
	for attempt=1,2 do
		assert(not g:tick() and manualTicks-before==34*(attempt-1)+32)
		local entry=p._active_save_entry
		assert(not entry.receipt and entry.save~=writer)
		writer=entry.save
		assert(not g:tick() and manualTicks-before==34*attempt and #staged==0 and done==0)
	end
	fail=nil
	assert(g:tick() and done==1 and not p.last_save_failed and not p._active_save_entry)
end
config.settings.cheat=nil

-- Both pushes on one tick trigger one ordinary game/world pair.
do
	local turn,before=g.turn,manualTicks
	g.onTickEnd=nil
	objectCount=35
	for _,kind in ipairs{"zone","level"} do
		p:push(g.save_name,kind,{path=kind,size=33,cloneForSave=clone})
	end
	for _,n in ipairs{32,33,65,66,98,101,102} do
		assert(not g:tick() and manualTicks-before==n and g.turn==turn)
	end
	assert(g:tick() and not p.saving and not p.last_save_failed and g.turn==turn)
	g.onTickEnd=noop
end

-- An independent coroutine running between pipe ticks keeps one yield per
-- object and cannot advance the suspended entry's receipt.
do
	local receipt={}
	objectCount=33
	p:push(g.save_name,"game",g,nil,nil,{receipt=receipt,skip_screenshot=true})
	assert(not g:tick() and p.current_nb==32)
	local active=p._active_save_entry
	now=now+50
	local function independent()
		local writer=Savefile.new("other",true)
		local root={save=function() writer:addToProcess({save=noop}) end}
		local co=coroutine.create(function() return writer:saveObject(root,"other.tmp") end)
		for i=1,2 do
			assert(coroutine.resume(co) and coroutine.status(co)=="suspended")
		end
		local ok,n=coroutine.resume(co)
		assert(ok and n==2 and coroutine.status(co)=="dead")
		Savefile:setCurrent(active.save)
	end
	independent()
	p._active_save_entry=true
	independent()
	p._active_save_entry=active
	assert(receipt.progress_ms==now-50 and not receipt.result)
	assert(not g:tick() and receipt.progress_ms==now and #staged==0)
	assert(g:tick() and receipt.result)
end

-- Change one identity at a time after the production pipe installs its
-- entry. Resume the original worker even when the registered thread differs.
-- On stock Lua the protected writer runs in a child of that worker.
local writerOwner = _VERSION == "Lua 5.1" and not jit and require("engine.BrowserTalent").running or coroutine.running
for _,key in ipairs{"matched","current","co","save","object"} do
	local receipt={progress_ms=now-10}
	local initial=receipt.progress_ms
	local previousCount=objectCount
	objectCount=3
	p:push(g.save_name,"game",g,nil,nil,{receipt=receipt,skip_screenshot=true})
	local co,entry=p.co,p.pipe[1]
	local writer,root
	beforeSaveObject=function(self,obj)
		assert(Pipe.current==p and savefile_pipe==p and p.co==writerOwner())
		assert(p._active_save_entry==entry and entry.save==self and entry.object==obj)
		assert(entry.receipt==receipt and self.coroutine and android and objectCost==0)
		writer,root=self,obj
		if key=="current" then Pipe.current={}
		elseif key=="co" then p.co=coroutine.create(noop)
		elseif key=="save" then
			entry.save=Savefile.new(g.save_name,true)
			Savefile:setCurrent(self)
		elseif key=="object" then entry.object=clone(g) end
	end
	local matched=key=="matched"
	for i=1,matched and 1 or 3 do
		now=now+100
		assert(coroutine.resume(co))
		assert(writer and coroutine.status(co)=="suspended" and #staged==0,key)
		assert(p.current_nb==(matched and 3 or i),key)
		assert(receipt.progress_ms==(matched and now or initial) and receipt.result==nil,key)
	end
	beforeSaveObject=nil
	objectCount=previousCount
	Pipe.current,p.co,entry.save,entry.object=p,co,writer,root
	local last=receipt.progress_ms
	now=now+100
	assert(g:tick() and receipt.result and receipt.progress_ms==last and not p.saving,key)
end

-- An error on the first object after resume must not refresh progress or
-- finalize the partial archive. A new request starts with a clean stack.
do
	local receipt,before={},p.failure_count
	broken=33
	p:push(g.save_name,"game",g,nil,nil,{receipt=receipt,skip_screenshot=true})
	assert(not g:tick() and p.current_nb==32 and receipt.progress_ms==now)
	now=now+100
	assert(g:tick() and receipt.result==false and receipt.progress_ms==now-100)
	assert(p.failure_count==before+1 and not p._active_save_entry and #staged==0)
	broken=nil
	p:push(g.save_name,"game",g,nil,nil,{skip_screenshot=true})
	assert(not g:tick() and p.current_nb==32)
	assert(not g:tick() and p.current_nb==33)
	assert(g:tick() and not p.last_save_failed)
end
objectCount=7
-- Ordinary synchronous saves still finish in forceWait without suspending.
config.settings.background_saves=false
local beforeSync=manualTicks
local resume, resumes=coroutine.resume, {}
coroutine.resume=function(co,...)
	if co==p.co then resumes[co]=(resumes[co] or 0)+1 end
	return resume(co,...)
end
local syncSaved=g:saveGame()
coroutine.resume=resume
local workers=0
for co,n in pairs(resumes) do
	assert(n==1 and coroutine.status(co)=="dead", "synchronous serialization yielded")
	workers=workers+1
end
assert(workers==2 and syncSaved and not p.saving and #p.pipe==0 and manualTicks-beforeSync==8)
assert(not p.last_save_failed and coroutine.status(p.co)=="dead")
config.settings.background_saves=true
objectCount,objectCost=1,0

-- An explicit missing world boolean is unknown immediately, even with
-- fresh progress and the game archive still waiting for its native result.
g:loaded()
g.turn=501
p.saving=true
assert(not g:onAppBackground())
p.saving=false
assert(g:tick()==false)
hold,missing="game","world"
assert(not g:tick())
assert(not g:tick())
assert(g:tick() and p._waiting_native_io and p.waiton.game and not p.waiton.world)
expect("Save result unconfirmed")
releaseOnFrame()
missing=nil
expect("Save result unconfirmed")

-- A background timeout during serialization stays unknown on resumed work.
g:loaded()
objectCount,objectCost=3,1300
assert(not g:onAppBackground() and p._active_save_entry and not p._waiting_native_io)
expect("Save result unconfirmed")
assert(not g:tick())
expect("Save result unconfirmed")
objectCount,objectCost=1,0
finish()
expect("Saved · game turn 501")

-- Real locale rows, loaded without executing unrelated translation sections.
for _, lang in ipairs{"zh_hans","zh_hant"} do
	local f=assert(io.open("game/modules/tome/data/locales/"..lang..".lua"))
	local section=f:read("*a"):match('section "mod/class/MobileCheckpoint.lua"([^%z]+)')
	f:close()
	local rows={}
	for key, value in section:gmatch('t%("([^"]+)", "([^"]+)", "_t"%)') do rows[key]=value end
	_t=function(s) if s=="saving" then return s end return (assert(rows[s],s)) end
	g:loaded()
	g.turn=g.turn+1
	local inner, nested
	g.registerHighscore=function(self)
		if inner==nil then
			inner=self:onAppBackground()
			nested=self:saveGame()
		end
	end
	assert(g:onAppBackground() and inner==false and nested==false)
	g.registerHighscore=noop
	expect(rows["Saved · game turn %d"]:format(g.turn))
	g.turn=g.turn+1
	assert(not g:onAppBackground())
	expect(rows["Save pending · last saved at game turn %d"]:format(g.turn-1))
	now=now+15000
	g:tick()
	broken="game"
	finish()
	broken=nil
	expect(rows["Save failed · retry from Menu → Save Game"])
	g:saveGame()
	missing="game"
	finish()
	missing=nil
	expect(rows["Save result unconfirmed"])
end
g:loaded()
android=false
local before=shots
g:saveGame()
assert(not p.pipe[1].receipt and not p.pipe[2].receipt and shots==before+1 and g._last_bg_checkpoint_turn==g.turn)
hold=true
for i=1,3 do assert(not g:tick()) end
local desktopWakes=wakes
frame()
assert(p._waiting_native_io and wakes==desktopWakes)
hold=false
finish()
-- Follow the HUD game.log -> LogDisplay:call -> string.tformat path.
-- These messages never use the native URL matcher or font rasterizer.
local pattern={}
local function token() return pattern end
setmetatable(pattern,{__mul=token,__add=token,__pow=token,__sub=token})
lpeg={P=token,C=token,anywhere=token}
engine.ui={Base={}}
package.loaded["engine.ui.Base"]=engine.ui.Base
package.loaded["engine.ui.Slider"]={}
package.loaded["engine.FontPackage"]={forceId=noop}
function string:toString() return self end
fs={exists=function(file) local f=assert(io.open(file)) f:close() return true end}
util.loadfilemods=function(file,env) return setfenv(assert(loadfile(file)),env) end
local LogDisplay=require "engine.LogDisplay"
local I18N=require "engine.I18N"
local source="#LIGHT_RED#Save incomplete."
local simplified
for _,lang in ipairs{"zh_hans","zh_hant","en_US"} do
	if lang~="en_US" then I18N:loadLocale("game/engines/default/data/locales/engine/"..lang..".lua") end
	I18N:setLocale(lang)
	local translated=source:tformat()
	if lang=="en_US" then assert(translated==source)
	else
		assert(translated~=source and translated:match("^#LIGHT_RED#") and not translated:find("Save"))
		if lang=="zh_hans" then simplified=translated else assert(translated~=simplified) end
	end
	android=true
	g:loaded()
	g.turn=g.turn+1
	local log={log={},max_log=20}
	g.log=function(...) LogDisplay.call(log,...) end
	fail="world"
	assert(not g:onAppBackground() and p.last_save_failed)
	fail=nil
	frame()
	local red=0
	for _,line in ipairs(log.log) do
		if line.str:match("^#LIGHT_RED#") then
			red=red+1
			assert(line.str==translated)
		end
	end
	assert(red==1 and g:checkpointToast(now)==_t"Save failed · retry from Menu → Save Game")
end
-- A manual retry can run game and world in separate forceWait workers.
-- Check actual translated history as well as the foreground outcome.
I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
I18N:setLocale("zh_hans")
assert(_t"Save result unconfirmed"~="Save result unconfirmed")
local started=("Saving game..."):tformat()
assert(started~="Saving game...")
local done=("Saving done."):tformat()
local incomplete=source:tformat()
local function retryLog(background, failed, masked, both, mixed)
	config.settings.background_saves=background
	g:loaded()
	g.turn=g.turn+1
	local log={log={},max_log=40}
	g.log=function(...) LogDisplay.call(log,...) end
	p.saving=true
	assert(not g:onAppBackground())
	p.saving=false
	expect(_t"Save pending")
	local failures=p.failure_count
	local completed=0
	if mixed then
		p:push("other","game",{path="other",cloneForSave=clone},nil,function() completed=completed+1 end)
	end
	fail,missing,broken=failed,masked,both and "game" or nil
	assert(g:saveGame())
	finish()
	fail,missing,broken=nil,nil,nil
	assert(completed==(mixed and 1 or 0))
	local successes,errors,starts=0,0,0
	-- LogDisplay stores the newest entry first.
	for _,line in ipairs(log.log) do
		if line.str==started then starts=starts+1 end
		if line.str==done or line.str==incomplete then
			assert(starts==0, "save start appeared after the result")
		end
		if line.str==done then successes=successes+1 end
		if line.str:match("^#LIGHT_RED#") then
			assert(line.str==incomplete)
			errors=errors+1
		end
	end
	assert(starts==((background and not mixed) and 1 or 0), "only fully queued pairs need a start")
	assert(successes==((failed or masked) and 0 or 1), "incorrect success count for "..tostring(failed or masked))
	assert(errors==(failed and 1 or 0), "duplicate or missing failure summary")
	assert(p.failure_count==failures+(both and 2 or failed and 1 or 0))
	if failed then expect(_t"Save failed · retry from Menu → Save Game")
	elseif masked then expect(_t"Save result unconfirmed")
	else expect((_t"Saved · game turn %d"):tformat(g.turn)) end
end
for _,background in ipairs{false,true} do
	retryLog(background,"game")
	retryLog(background,nil,"game")
	retryLog(background,"world")
	retryLog(background,nil,"world")
	retryLog(background,"world",nil,true)
	retryLog(background)
end
-- A duplicate push drains the previous pair before queuing its replacement.
-- The new start must follow the previous result even in the same call.
local consecutive={log={},max_log=20}
g.log=function(...) LogDisplay.call(consecutive,...) end
assert(g:saveGame() and #p.pipe==2)
assert(g:saveGame() and #p.pipe==2)
assert(consecutive.log[1].str==started and consecutive.log[2].str==done and consecutive.log[3].str==started)
finish()
assert(#consecutive.log==4 and consecutive.log[1].str==done)

-- The queue limit splits the pair after the unrelated archive and game.
local limit=p.max_before_wait
p.max_before_wait=2
retryLog(true,"game",nil,false,true)
retryLog(true,nil,"game",false,true)
retryLog(true,nil,nil,false,true)
p.max_before_wait=limit

-- A first-worker failure must still cancel exit despite a successful world.
config.settings.background_saves=false
local exit=Turns.onExit
Turns.onExit=function() error("exit after failed game archive") end
local beforeExit=p.failure_count
fail="game"
g:onExit()
g.quit_dialog(true)
assert(not g.quit_dialog and p.failure_count==beforeExit+1)
fail=nil
Turns.onExit=exit
local standalone={log={},max_log=10}
g.log=function(...) LogDisplay.call(standalone,...) end
p:push("other","game",{path="other",cloneForSave=clone})
assert(#standalone.log==1 and standalone.log[1].str==done)
config.settings.background_saves=true
I18N:setLocale("en_US")
-- Desktop retains its original per-archive and summary logs.
android=false
local desktopLog={}
g.log=function(text) if text:match("^#LIGHT_RED#") then desktopLog[#desktopLog+1]=text end end
fail="world"
g:saveGame()
finish()
assert(desktopLog[1]=="#LIGHT_RED#Saving failed; previous save preserved.")
assert(desktopLog[2]=="#LIGHT_RED#Saving completed with errors; previous save preserved.")
print("B148 production checkpoint tests passed")
