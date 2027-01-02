-- Real travel commands, level checks, dialog inputs and transition ordering.
-- Stub graphics, campaign generation and the party members' individual AI.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for word in self:gmatch("%S+%s*") do words[#words+1] = word end
	return words
end
require("engine.KeyBind"):defineAction{type="EXIT", name="EXIT", default={
	"sym:_ESCAPE:false:false:false:false", "sym:_AC_BACK:false:false:false:false"}}

local function noop() end
local function yes() return true end
local function identity(t) return t end
local function read(path)
	local f = assert(io.open(path..".lua"))
	local s = f:read("*a")
	f:close()
	return s
end
local root, engineRoot = "game/modules/tome/", "game/engines/default/engine/"
local data = root.."data/"
local Zone, Map = {}, {TERRAIN=1, ACTOR=100}
local env = setmetatable({
	print=noop, _t=identity, load=noop, module=noop, class={inherit=noop, new=identity},
	colors={}, mod={class={Grid={new=identity}, NPC={new=function(t) t.resolve=noop return t end}}},
	engine={Map=Map, Quest={COMPLETED=1, DONE=100, FAILED=101}, interface={PlayerHotkeys={bindAllHotkeys=noop}}},
	world={seenZone=noop, gainAchievement=function() game.awards = game.awards + 1 end},
	core={game={requestNextTick=noop, getTime=os.clock}, particles={flushLast=noop},
		fov={distance=function(x,y,a,b) return math.max(math.abs(x-a), math.abs(y-b)) end}},
}, {__index=_G})
local modules = {
	["engine.Map"]=Map, ["mod.class.Zone"]=Zone, ["engine.ui.Dialog"]=require "engine.ui.Dialog",
	["engine.ui.Gestures"]={new=noop}, ["engine.TouchManager"]=require "engine.TouchManager",
	["engine.Chat"]={new=function(id)
		assert(id == "east-portal-end")
		return {invoke=function() game.chats = game.chats + 1 end}
	end},
}
env.require = function(id) return modules[id] or {} end
env._M = env
setfenv(assert(loadfile(root.."class/Game.lua")), env)()
local function compile(code)
	return setfenv(assert(loadstring(code)), env)
end
local function methods(path, names, target)
	local s = read(path)
	for name in names:gmatch("%S+") do
		compile("local _M=...\n"..assert(s:match("function _M:"..name.."%b().-\nend"),name))(target)
	end
end
local Player, Party = {}, {}
methods(engineRoot.."Game", "onTickEnd onTickEndExecute registerDialog unregisterDialog", env)
methods(engineRoot.."interface/ActorTemporaryEffects", "hasEffect", Player)
methods(root.."class/Party", "leftLevel", Party)
local function grid(zone, id)
	for body in read(data.."zones/"..zone.."/grids"):gmatch("newEntity(%b{})") do
		if body:find('define_as = "'..id..'"', 1, true) then return compile("return "..body)() end
	end
	error(id)
end
local function zoneData(name) return setfenv(assert(loadfile(data.."zones/"..name.."/zone.lua")), env)() end

local spots = {
	["rel-tunnel"]={x=31,y=47}, ["halfling-ruins"]={x=37,y=32}, ["demon-plane-arrival"]={x=59,y=13},
	["farportal-player"]={x=7,y=19}, ["tannen-remove"]={x=10,y=19}, ["farportal-npc"]={x=9,y=19},
}
local function level(name, n)
	local map = setmetatable({reopen=noop, particleEmitter=noop}, {__call=function(_, x, y, layer)
		if name == "source" and layer == Map.TERRAIN then return game.grid end
	end})
	return {level=n, map=map, data={}, entities={}, addEntity=noop, hasEntity=noop,
		pickSpot=function(_, filter)
			if name == "wilderness" or name == "town-last-hope" then return assert(spots[filter.subtype]) end
		end}
end
function Zone.new(name)
	return {short_name=name, wilderness=name=="wilderness", base_level=1, runPostGeneration=noop,
		_level_generation_count=1, _max_level_generation_count=10, leaveLevel=noop, leave=noop,
		addEntity=function() game.added = game.added + 1 end,
		getLevel=function(_, g, n)
			if g.fail then return nil end
			g.level = level(name, n)
			return g.level, false
		end}
end
local function setup(mobile)
	reset(960, 540, 1, mobile ~= false, "en_US", 100)
	local g = setmetatable(game, {__index=env})
	local p = setmetatable({x=1,y=1, player=true, level=1, tmp={}, tempeffect_def={}, descriptor={race="Yeek"},
		can_change_level=true, can_change_zone=true, enoughEnergy=yes, canMove=yes, isTalentActive=noop,
		move=function(self,x,y) self.x,self.y=x,y end, onLeaveLevel=noop, onEnterLevel=noop, resetMoveAnim=noop,
		onEnterLevelEnd=noop, quests={["lightning-overload"]={}}, hasQuest=function(self,k) return self.quests[k] end,
		attr=function(self,k,d) if d then self[k]=(self[k] or 0)+d end return self[k] end,
		setQuestStatus=function(_,id,status,sub) g.outcomes[sub or id] = status end,
		isQuestStatus=function(_,_,_,sub) return sub=="tempest-entrance" end,
		transmoGetNumberItems=function() return 1 end, transmoGetName=noop, transmoHelpPopup=noop,
		getEncumberTitleUpdator=function() return noop end, getInven=function() return {} end,
		showEquipInven=function()
			local d={cleanup=noop, c_inven={switchTab=noop}}
			g:registerDialog(d)
			return d
		end,
	}, {__index=Player})
	g.player, g.zone, g.level = p, Zone.new("source"), level("source",1)
	g.party = {members={[p]={keep_between_levels=true}}, m_list={p}, findMember=function() return p end,
		leftLevel=Party.leftLevel, knownLore=yes, removeMember=function(self,a) self.members[a]=nil end}
	g.difficulty, g.turn, g.calendar = 2, 100, {HOUR=360}
	g.visited_zones, g.state, g.nicer_tiles = {}, {zoneCheckBackupGuardian=noop}, {postProcessLevelTiles=noop}
	g.setupMiniMap, g.playAndStopMusic, g.triggerHook, g.log = noop, noop, noop, noop
	g.onRegisterDialog, g.onUnregisterDialog = noop, noop
	g.registerDialog, g.unregisterDialog, g.onTickEnd = env.registerDialog, env.unregisterDialog, env.onTickEnd
	g.messages, g.outcomes, g.added, g.chats, g.awards = {}, {}, 0, 0, 0
	g.logPlayer = function(_,msg) table.insert(g.messages,msg) end
	g.changeLevelFailure = function(self,lev,z,params,_,oz,ol)
		self.zone, self.level = oz, ol
		self.retry = function() self.fail=false self:changeLevelReal(lev,z,params) end
	end
	g.key = {virtuals={}, setupProfiler=noop, addCommands=noop, unicodeInput=noop, setCurrent=noop,
		addBinds=function(self, binds) self.use = binds.CHANGE_LEVEL or self.use end}
	g.targetmode_key, g.targetSetupKey, g.setupWASD = g.key, noop, noop
	g:setupCommands()
	return g,p,assert(g.key.use)
end
local touch = require "engine.TouchManager"
local tapTime = 1000
local function tap(label)
	local d=assert(game.dialogs[#game.dialogs])
	if label=="Back" then
		d.key:receiveKey(270,false,false,false,false,nil,false)
	else
		local button
		for b,u in pairs(d.ui_by_ui) do
			if b.text==label then
				button=b
				local x,y=d.display_x+u.x+math.floor(b.w/2),d.display_y+u.y+math.floor(b.h/2)
				if util.isMobileUI() then
					tapTime = tapTime + 500
					d.mouse:receiveTouch(1,x,y,0,0,1,false,false,1,tapTime)
					local _, finger = next(touch.fingers)
					assert(finger and finger.mouse == d.mouse and finger.target.widget == b and game:hasDialog(d),label)
					d.mouse:receiveTouch(1,x,y,0,0,0,true,false,1,tapTime+60)
				else
					d.mouse:receiveMouse("left",x,y,false)
					assert(d.mouse.status.left and game:hasDialog(d),label)
					d.mouse:receiveMouse("left",x,y,true)
				end
				assert(not d.mouse.status.left and not b.mouse.status.left,label)
				assert(not next(touch.fingers) and touch.cursor_buttons == 0 and not touch:isSynthesizing(),label)
				break
			end
		end
		assert(button,label)
	end
	assert(not game:hasDialog(d))
end
local function portal(zone,id,label)
	local p=game.player
	if zone=="tannen-tower" then
		local q={}
		setfenv(assert(loadfile(data.."quests/east-portal.lua")),setmetatable(q,{__index=env}))()
		p.quests["east-portal"]=q
	end
	grid(zone,id):on_move(1,1,p)
	tap(label)
end
local failures=0
local function test(name,fn)
	local ok,err=pcall(fn)
	print((ok and "PASS " or "FAIL ")..name..(err and ": "..tostring(err) or ""))
	if not ok then failures=failures+1 end
end
for _,route in ipairs{{"demon-plane","PORTAL_BACK","wilderness"},{"tannen-tower","PORTAL_BACK","town-last-hope"},
	{"tutorial-combat-stats","PORTAL_BACK","tutorial"},{"tutorial-combat-stats","PORTAL_BACK_2","tutorial"}} do
	test(route[1].." "..route[2],function()
		for _,mobile in ipairs{true,false} do
			for _,label in ipairs{"Enter","Stay","Back"} do
				local g,p=setup(mobile)
				portal(route[1],route[2],label)
				assert(g.zone.short_name==(label=="Enter" and route[3] or "source"),label)
				if label=="Enter" and route[1]=="tannen-tower" then assert(g.added==1 and g.chats==1 and p.x==7) end
				if label=="Enter" and route[1]=="demon-plane" then assert(p.x==59 and p.y==13) end
			end
		end
	end)
end
-- The old quest stored both travel and scene setup in a single function.
-- Recreate that definition with its original chunk name and saved line range.
local questPath = "/data/quests/east-portal.lua"
local questSource = read(data.."quests/east-portal")
local oldSource = questSource:gsub("back_to_last_hope = function%(self%).-arrive_last_hope = function%(who%)", [[back_to_last_hope = function(self)
	-- TP last hope
	game:changeLevel(1, "town-last-hope", {direct_switch=true})]])
local function oldTower(mobile)
	local g,p = setup(mobile)
	local q = setmetatable({id="east-portal"}, {__index=env})
	setfenv(assert(loadstring(oldSource, "@"..questPath)), q)()
	assert(not q.arrive_last_hope)
	local saved = setfenv(assert(loadstring(string.dump(q.back_to_last_hope))), env)
	q.back_to_last_hope = saved
	p.quests[q.id] = q
	local door = grid("tannen-tower","PORTAL_BACK")
	setfenv(door.on_move, setmetatable({_G=env, loadfile=function(path)
		assert(path == questPath)
		return loadstring(questSource, "@"..path)
	end}, {__index=env}))
	return g,p,function(label)
		door:on_move(1,1,g.player)
		tap(label)
		assert(p.quests[q.id] == q and q.back_to_last_hope == saved and not q.arrive_last_hope)
	end
end
for _,reason in ipairs{"can_change_zone","can_change_level","EFF_PARADOX_CLONE","EFF_IMMINENT_PARADOX_CLONE"} do
	test("Saved tower quest denied: "..reason,function()
		local g,p,enter = oldTower(true)
		if reason == "can_change_zone" then
			-- The controlled golem uses the main character's quest.
			local golem = setmetatable({can_change_level=true, tmp={}}, {__index=Player})
			methods(root.."class/interface/ActorPartyQuest", "hasQuest", golem)
			g.player = golem
		elseif reason == "can_change_level" then
			p.can_change_level = nil
		else
			p[reason], p.tmp[reason] = reason, {}
		end
		enter("Enter")
		assert(g.zone.short_name=="source" and p.x==1 and g.chats==0 and g.added==0 and #g.messages==1,reason)
		g.player, p.can_change_level, p.tmp = p, true, {}
		enter("Enter")
		assert(g.zone.short_name=="town-last-hope" and g.chats==1 and g.added==1 and p.x==7)
	end)
end
test("Saved tower quest normal and cancelled returns",function()
	for _,mobile in ipairs{true,false} do
		local g,p,enter = oldTower(mobile)
		enter("Back")
		enter("Stay")
		assert(g.zone.short_name=="source" and #g.messages==0 and g.added==0 and g.chats==0)
		enter("Enter")
		assert(g.zone.short_name=="town-last-hope" and p.x==7 and p.y==19 and g.chats==1 and g.added==1 and #g.messages==1)
	end
end)
test("Saved tower quest retries only at destination",function()
	for _,redirect in ipairs{false,true} do
		local g,p,enter = oldTower(true)
		if redirect then g.zone.on_leave=function() return 1,"alternate" end end
		g.fail=true
		enter("Enter")
		assert(g.zone.short_name=="source" and g.chats==0 and g.added==0)
		g.retry()
		local count=redirect and 0 or 1
		assert(g.zone.short_name==(redirect and "alternate" or "town-last-hope"))
		assert(g.chats==count and g.added==count and #g.messages==count)
	end
end)
test("Custom tower return remains in control",function()
	local g,p=setup()
	local q={calls=0}
	function q:back_to_last_hope() self.calls=self.calls+1 end
	p.quests["east-portal"]=q
	grid("tannen-tower","PORTAL_BACK"):on_move(1,1,p)
	tap("Enter")
	assert(q.calls==1 and g.zone.short_name=="source" and g.chats==0)
end)
test("Tower denied",function()
	local g,p=setup()
	p.can_change_zone=nil
	portal("tannen-tower","PORTAL_BACK","Enter")
	assert(g.zone.short_name=="source" and g.chats==0 and g.added==0 and #g.messages==1)
end)
test("Tower generation failure and retry",function()
	local g,p=setup()
	g.fail=true
	portal("tannen-tower","PORTAL_BACK","Enter")
	assert(g.added==0 and g.chats==0 and g.zone.short_name=="source")
	g.retry()
	assert(g.chats==1 and g.added==1 and p.x==7 and p.y==19)
end)
test("Tower redirected by exit hook",function()
	local g=setup()
	g.zone.on_leave=function() return 1,"alternate" end
	portal("tannen-tower","PORTAL_BACK","Enter")
	assert(g.zone.short_name=="alternate" and g.chats==0 and g.added==0)
end)
test("Redirect followed by generation retry does not start the tower scene",function()
	local g=setup()
	g.zone.on_leave=function() return 1,"alternate" end
	g.fail=true
	portal("tannen-tower","PORTAL_BACK","Enter")
	g.retry()
	assert(g.zone.short_name=="alternate" and g.chats==0 and g.added==0)
end)
test("Demon return denied",function()
	local g,p=setup()
	p.last_kill_turn=g.turn
	portal("demon-plane","PORTAL_BACK","Enter")
	assert(#g.messages==1 and not (g.on_level_load_fcts or {})["wilderness-1"])
end)
test("Demon transmutation",function()
	for _,stale in ipairs{false,true} do
		local g,p=setup()
		p.has_transmo=true
		portal("demon-plane","PORTAL_BACK","Enter")
		assert(#g.messages==0 and not (g.on_level_load_fcts or {})["wilderness-1"])
		if stale then g.level={} end
		g:unregisterDialog(g.dialogs[1])
		assert(g.zone.short_name==(stale and "source" or "wilderness") and #g.messages==(stale and 0 or 1))
	end
end)
for _,name in ipairs{"fearscape-portal","naga-portal"} do
	test(name,function()
		for _,action in ipairs{"Destroy","Back","Enter","stairs","denied","denied stairs","failed"} do
			local g,p,use=setup()
			local old=g.level
			local grid={change_level=1,change_zone="invasion",altered=noop,real_change=function()return Zone.new("invasion")end}
			g.grid=grid
			local s=read(data.."general/events/"..name)
			compile("local g=...\n"..assert(s:match("(g.break_portal = function.-\nend)\n\ngame.zone:addEntity")))(grid)
			if action=="denied" or action=="denied stairs" then p.can_change_zone=nil end
			if action=="failed" then g.fail=true end
			if action=="stairs" or action=="denied stairs" then use() else
				grid:on_move(1,1,p)
				tap((action=="denied" or action=="failed") and "Enter" or action)
			end
			local entered=action=="Enter" or action=="stairs"
			assert((not not grid.broken)==(entered or action=="Destroy"),action)
			assert(p.planetary_orbit==(entered and name=="fearscape-portal" and 1 or nil))
			if entered then assert(g.zone.temp_shift_level==old and not grid.change_level) end
			if action=="failed" then
				g.retry()
				assert(grid.broken and g.zone.temp_shift_level==old)
				assert(p.planetary_orbit==(name=="fearscape-portal" and 1 or nil))
			end
		end
	end)
end
test("Rel tunnel overrides the default only on actual passage",function()
	for _,take in ipairs{true,false} do
		local g,p,use=setup()
		local s=read(data.."maps/zones/halfling-ruins-last")
		g.grid=compile("return "..assert(s:match("quickEntity%('>', (%b{})")))()
		zoneData("halfling-ruins").on_enter(4,1,true)
		local calls=0
		g:onLevelLoad("wilderness-1",function()calls=calls+1 end)
		p.last_kill_turn=g.turn
		use() use()
		assert(#g.on_level_load_fcts["wilderness-1"]==2)
		g.turn=130
		if not take then g.grid={change_level=1,change_zone="wilderness"} end
		use()
		assert(calls==1 and p.x==(take and 31 or 37) and p.y==(take and 47 or 32))
	end
end)
for _,id in ipairs{"SHERTUL_FORTRESS_DRY","SHERTUL_FORTRESS_FLOOD"} do
	test(id,function()
		local g,p,use=setup()
		g.grid=grid("lake-nur",id)
		g.party.knownLore=noop
		use()
		assert(g.zone.short_name=="source" and not g.outcomes.entered)
		g.party.knownLore=yes
		p.last_kill_turn=g.turn
		use()
		assert(not g.outcomes.entered and #g.messages==2)
		g.turn=130
		g.zone.on_leave=function()return nil,nil,true end
		use()
		assert(not g.outcomes.entered)
		g.zone.on_leave=nil
		p.has_transmo=true
		use()
		assert(not g.outcomes.entered)
		g:unregisterDialog(g.dialogs[1])
		assert(g.outcomes.entered==1 and g.zone.short_name=="shertul-fortress")
	end)
end
for _,entry in ipairs{true,false} do
	test(entry and "Tempest ascent" or "Tempest descent",function()
		local g,p,use=setup()
		if entry then g.grid=grid("wilderness","TEMPEST_PEAK") else
			g.zone.makeEntityByName=function()return {change_level=1,change_zone="wilderness"} end
			g.zone.addEntity=function(_,_,terrain)g.grid=terrain end
			zoneData("tempest-peak").on_enter(1)
		end
		p.can_change_zone=nil
		use() use()
		assert(g.turn==100 and #g.dialogs==0 and not p.quests["lightning-overload"].walked)
		p.can_change_zone=true
		p.last_kill_turn=100
		use()
		assert(g.turn==100 and g.zone.short_name=="source")
		g.turn=130
		g.zone.on_leave=function() return nil,nil,true end
		use()
		assert(g.turn==130 and #g.dialogs==0)
		g.zone.on_leave=nil
		g.fail=true
		use()
		assert(g.turn==130 and not p.quests["lightning-overload"].walked)
		g.retry()
		assert(g.turn==1930 and g.zone.short_name==(entry and "tempest-peak" or "wilderness"))
		if entry then assert(p.quests["lightning-overload"].walked and #g.dialogs==1) end
	end)
end
test("Crypt escort veto precedes party departure",function()
	local g,p,use=setup()
	local crypt=zoneData("crypt-kryl-feijan")
	setmetatable(g.zone,{__index=crypt})
	g.zone.short_name="crypt-kryl-feijan"
	g.grid={change_level=1,change_zone="wilderness"}
	local summon={disappear=function(self)self.gone=true end}
	table.insert(g.party.m_list,summon)
	g.party.members[summon]={temporary_level=true}
	local melinda={define_as="MELINDA",x=5,y=1}
	g.level.entities={melinda}
	use()
	assert(g.zone.short_name=="crypt-kryl-feijan" and #g.dialogs==1)
	assert(g.party.members[summon] and not summon.gone and g.awards==0 and not g.outcomes["kryl-feijan-escape"])
	g:unregisterDialog(g.dialogs[1])
	melinda.x=2
	use()
	assert(g.zone.short_name=="wilderness" and summon.gone and g.awards==1)
	assert(g.outcomes["kryl-feijan-escape"]==100)
end)
assert(failures==0,failures.." travel outcome tests failed")
