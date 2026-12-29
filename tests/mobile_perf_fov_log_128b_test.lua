-- Run with Lua 5.1 or LuaJIT from the repository root. Exercise production class methods
-- without starting the graphics backend or loading a campaign.
package.path = "game/engines/default/?.lua;"..package.path
require "engine.class"
require "engine.I18N"
local function read(path)
	local f = assert(io.open(path))
	local text = f:read("*a")
	f:close()
	return text
end

-- Keep the engine's formatting and table helpers without initializing SDL.
local utils = read("game/engines/default/engine/utils.lua")
local function helper(name)
	local source = assert(utils:match("(function "..name.."%s*%b().-\nend)"))
	assert(loadstring(source))()
end
helper("table.update")
helper("table.getTable")
helper("string.capitalize")
assert(loadstring(assert(utils:match("(local function default_noun_sub.-function string.noun_sub.-\nend)"))))()
assert(loadstring(assert(utils:match("(tstring = {}.-setmetatable%(tstring, %b{}%))"))))()
local have_lpeg, lib = pcall(require, "lpeg")
if have_lpeg then
	lpeg = lpeg or lib
	helper("lpeg.anywhere")
	helper("string.lpegSub")
else
	-- Standalone LuaJIT often lacks the bundled LPeg. Model just the URL rule.
	local p = {match=function(_, s) return s:match("https?://[^ ]*") end}
	local function pattern() return p end
	setmetatable(p, {__mul=pattern, __add=pattern, __pow=pattern, __sub=pattern})
	lpeg = {P=pattern, C=pattern, anywhere=pattern}
	function string:lpegSub(_, repl) return self:gsub("https?://[^ ]*", repl) end
end

__uids = {}
engine.ui = {Base={}}
engine.GameTurnBased = {}
engine.interface = {GameMusic={}, GameSound={}, GameTargeting={}}
for _, key in ipairs{"GameTurnBased","interface.GameMusic","interface.GameSound","interface.GameTargeting",
	"ui.Base","ui.Gestures","ui.Dialog","KeyBind","Savefile","DamageType","Tiles","Level","Astar","DirectPath",
	"HighScores","FontPackage","DebugConsole","FlyingText","Calendar","Particles","Faction","Emote","Chat"} do
	package.loaded["engine."..key] = {}
end
package.loaded["engine.Map"] = {ACTOR=3}
package.loaded["engine.Shader"] = {default={}}
package.loaded["engine.ui.Slider"] = {new=function() return {w=5, display=function() end} end}
local Entity = require "engine.Entity"
local ActorFOV = require "engine.interface.ActorFOV"
local Effects = require "engine.interface.ActorTemporaryEffects"
mod = {class={Actor={}}}
class.inherit(Entity, ActorFOV, Effects)(mod.class.Actor)
package.loaded["mod.class.Actor"] = mod.class.Actor
for _, key in ipairs{"Zone","NicerTiles","GameState","Store","Trap","Grid","Party","Player","Tooltip","BigNews"} do
	package.loaded["mod.class."..key] = {}
end
package.loaded["mod.dialogs.Birther"] = {}
package.loaded["mod.dialogs.MapMenu"] = {}
package.preload["mod.class.MobileCheckpoint"] = assert(loadfile("game/modules/tome/class/MobileCheckpoint.lua"))
local function loadClass(key)
	local name = "mod.class."..key
	assert(loadfile("game/modules/tome/class/"..key..".lua"))(name)
	return package.loaded[name]
end
local NPC, Game = loadClass("NPC"), loadClass("Game")
local LogDisplay = require "engine.LogDisplay"
local function eq(actual, expected)
	if actual ~= expected then error(("expected %s, got %s"):format(tostring(expected), tostring(actual)),2) end
end
local function yes() return true end
local function distance(x, y, xx, yy) return math.max(math.abs(x-xx), math.abs(y-yy)) end
local now, mobile = 10, false
core = {game={getTime=function() return now end}, fov={distance=distance}, display={}}
util = {isMobileUI=function() return mobile end}
game = Game.castAs{turn=100, energy_to_act=1000, energy_per_tick=100, level={}}

-- Feed a fixed cell sequence through both Lua storage paths and the cached
-- native entry point. Native traversal is checked by the separate C test.
local function compute()
	local actor, other = ActorFOV.new(), ActorFOV.new()
	actor.x, actor.y, actor.__do_distance_map = 1, 1, true
	other.x, other.y = 1, 1
	local calls = ""
	local cells = {}
	local function record(a, seen) eq(seen, cells[1]) calls = calls..a.name end
	local function update(a, seen, d) eq(d, a.__sqdist) record(a,seen) end
	local function unit(name) return {name=name, check=Entity.check, seen_by=record, updateFOV=update} end
	local far, near, dead = unit("f"), unit("n"), unit("d")
	dead.dead = true
	cells[2], cells[3], cells[4] = near, far, dead
	game.level.map = setmetatable({w=8, h=8, _fovcache={block_sight={}}}, {
		__call=function(_, x, y, layer) eq(layer,3) return cells[x] end,
	})
	local function visit(apply)
		for _, x in ipairs{3,2,1,4} do apply(nil, x, 1, x-1, 0, (x-1)^2) end
	end
	core.fov.calc_circle = function(...) visit(select(7, ...)) end
	core.fov.calc_beam = function(...) visit(select(9, ...)) end
	core.fov.calc_default_fov = function(x, y, radius, block, cache, actors, list)
		list[1], actors[near] = near, {sqdist=1}
	end
	local sort = table.sort
	table.sort = function(t, key)
		eq(key,"__sqdist")
		sort(t, function(a,b) return a[key] < b[key] end)
	end
	local function capture(observer, i)
		calls = ""
		cells[1] = observer
		if i == 1 then observer:computeFOV(4,nil,nil,true)
		elseif i == 2 then observer:computeFOVBeam(4,nil,nil,nil,nil,true)
		else observer:computeFOV(4,nil,nil,true,false,true) end
		return observer.fov
	end
	local snapshots = {}
	for i=1,3 do
		local existing = capture(actor,i)
		-- An addon changing another observer's metatables must affect
		-- neither an existing snapshot nor a later recomputation.
		local changed = capture(other,i)
		for _, t in ipairs{changed.actors, changed.actors_dist} do
			local mt = getmetatable(t)
			mt.__index, mt.__mode = function() return "foreign" end, nil
			eq(t[99],"foreign")
		end
		local f = capture(actor,i)
		for _, snapshot in ipairs{existing,f} do
			eq(snapshot.actors_dist[1],near)
			eq(snapshot.actors[near].sqdist,1)
			eq(getmetatable(snapshot.actors).__mode, "k")
			eq(getmetatable(snapshot.actors_dist).__mode, "v")
			eq(snapshot.actors[99],nil)
			eq(snapshot.actors_dist[99],nil)
			snapshots[#snapshots+1] = snapshot
		end
		if i < 3 then
			eq(calls,"ffnn")
			eq(#f.actors_dist,2)
			eq(f.actors_dist[1], near)
			eq(f.actors_dist[2], far)
			local d = f.actors[far]
			eq(table.concat({d.x,d.y,d.dx,d.dy,d.sqdist},","),"3,1,2,0,4")
			eq(actor:distanceMap(3,1),102)
		end
	end
	table.sort = sort
	actor:updateFOV(near,1)
	eq(actor.fov_last_x,1)
	game.turn = 101
	actor:updateFOV(near,1)
	eq(actor.fov_last_x,-1)
	eq(actor.fov_last_y,-1)
	eq(actor.fov_last_change,100)
	near.dead, far.dead = true, true
	game.level.map = nil
	core.fov.calc_default_fov = nil
	return snapshots
end
-- Keep JIT traces from retaining weak keys or allocating in empty ticks.
if jit then jit.off() end
local snapshots = compute()
collectgarbage()
collectgarbage()
for _, f in ipairs(snapshots) do
	eq(next(f.actors),nil)
	eq(next(f.actors_dist),nil)
end

-- Exact call sequence, including the RNG boundary and addon overrides.
local function seen(case, expected)
	local trace = {}
	local function event(s) trace[#trace+1] = s end
	local target = {x=3, y=1, attr=function() return case=="stealth" end}
	local last = {x=3,y=1,turn=game.turn}
	local who = {
		x=2,y=1,ai_target={actor=target},ai_actors_seen={[target]=true},ai_state={target_last_seen=last},
		getRankTalkativeAdjust=function() event("rank") return 42 end,
		reactionToward=function() return -1 end, canSee=yes, aiSeeTargetPos=function() return 3,1 end,
	}
	local npc = NPC.castAs{
		x=1,y=1,sight=10,ai_target={},tmp={}, EFF_VAULTED=19, EFF_STEALTH_SKEPTICAL=20,
		removeEffect=function(_,id,silent,force) eq(id,19) assert(silent and force) event("remove") end,
		reactionToward=function() event("reaction") return 1 end,
		hasLOS=function() event("los") return true end,
		setEffect=function(_,id,dur,t) eq(id,20) eq(dur,3) eq(t.target.actor,target) event("effect") end,
		setTarget=function(_,t,l) eq(t,target) eq(l,last) event("pass") end,
	}
	game.party = {hasMember=function(_,a) eq(a,who) event("party") return case~="outsider" end}
	rng = {percent=function(p) eq(p,42) event("rng") return case~="quiet" end}
	local function custom(self,id) eq(self,npc) eq(id,19) event("custom") return true end
	if case=="self" then who,npc.hasEffect=npc,custom
	elseif case=="vaulted" or case=="outsider" then npc.tmp[19],npc.dont_pass_target={},true
	elseif case=="proxy" then
		npc.tmp = setmetatable({}, {__index=function(_,id) eq(id,19) event("lookup") return {} end})
		npc.dont_pass_target=true
	elseif case=="custom" then npc.hasEffect,npc.tmp,npc.dont_pass_target=custom,nil,true
	elseif case=="postload" then
		eq(npc.hasEffect, Effects.hasEffect)
		mod.class.Actor.hasEffect = custom
		npc.dont_pass_target = true
	elseif case=="no_tmp" then
		npc.tmp = nil
		assert(not pcall(npc.seen_by,npc,who))
		return
	elseif case=="preload" then
		mod.class.Actor.hasEffect = custom
		assert(loadfile("game/modules/tome/class/NPC.lua"))("mod.class.EarlyNPC")
		mod.class.EarlyNPC.castAs(npc)
		npc.hasEffect, npc.tmp, npc.dont_pass_target = custom, nil, true
		mod.class.Actor.hasEffect = Effects.hasEffect
	elseif case=="missing" then who.ai_target=nil
	elseif case=="gone" then target.x=nil
	elseif case=="unseen" then who.ai_actors_seen=nil
	elseif case=="same" then npc.ai_target.actor=target
	elseif case=="stale" then last.turn=game.turn-71
	elseif case=="disabled" then npc.dont_pass_target=true
	elseif case=="silent" then who.getRankTalkativeAdjust=nil
	end
	npc:seen_by(who)
	if case=="postload" then mod.class.Actor.hasEffect = Effects.hasEffect end
	eq(table.concat(trace," "),expected)
end
for _, case in ipairs{"self","missing","gone","unseen","same","disabled"} do seen(case,"") end
seen("vaulted","party remove")
seen("outsider","party")
seen("proxy","lookup party remove")
seen("custom","custom party remove")
seen("preload","custom party remove")
seen("postload","custom party remove")
seen("no_tmp","")
seen("quiet","rank rng")
seen("silent","reaction los pass")
seen("stale","rank rng reaction los")
seen("stealth","rank rng reaction los effect")
seen("pass","rank rng reaction los pass")

-- Use real LogDisplay admission, history, scrolling and rendering decisions.
-- Stub the native rasterizer with a deterministic two-line wrap fixture.
local draws, blits = {}, {}
local font = {lineSkip=function() return 10 end, getStyle=function() return 1 end,
	setStyle=function(_, s) eq(s,1) end}
function font:draw(text, width)
	eq(width,120)
	draws[#draws+1] = text
	local function row(value)
		return {w=10,h=10,_dduids={},_tex={toScreenFull=function(_, x, y)
			blits[#blits+1] = value.."@"..y
		end}}
	end
	if text=="wrapped" then return {row("top"),row("bottom")} end
	return {row(text)}
end
core.display.newFont = function() return font end
local function setup(max)
	local log = LogDisplay.new(0,0,120,20,max)
	game.uiset = {logdisplay=log}
	game.log = function(...) log(...) end
	game.logNewest = function() return log:getNewestLine() end
	game.logRollback = function(...) return log:rollback(...) end
	game.delayed_log_messages, game.delayed_log_damage = {}, {}
	game.level.map = {
		seens=function(x) return x and x>0 end,
		getTileToScreen=function(_,x,y) return x*10,y*10 end,
	}
	game.party = {hasMember=function(_,a) return a.member end}
	game.player = {name="Hero", x=1, y=1, player=true, canSee=function(_,a) return not a.hidden end}
	return log
end
local function monster(name) return {name=name,x=2,y=1,__is_actor=true} end
local output = print
print = function() end
local log = setup(20)
local hero, foe = game.player, monster("orc")
local trace = {}
local function record(...) trace[#trace+1] = table.concat({...},",") end
rng = {
	range=function(a,b) record("range",a,b) return 2 end,
	float=function(a,b) record("float",a,b) return (a+b)/2 end,
}
game.flyers = {add=function(_,x,y,d,dx,dy,s,c,crit)
	record("flyer",x,y,d,dx,dy,s,c[1],c[2],c[3],tostring(crit))
end}
local function flush()
	game:displayDelayedLogMessages()
	game:displayDelayedLogDamage()
end
game:delayedLogMessage(foe,hero,"say","old")
game:delayedLogMessage(foe,hero,"say","#Source# sees #Target# %d",2)
game:delayedLogDamage(hero,foe,12,"12 fire")
game:delayedLogDamage(hero,foe,-3,"3 heal",true)
game:delayedLogDamage(hero,foe,5,"5 cold")
flush()
game:delayedLogDamage(foe,hero,2.5,"2.5",false)
flush()
game:delayedLogDamage(foe,foe,-2,"2 healing")
flush()
game:delayedLogDamage(hero,foe,-4,"4 healing")
flush()
foe.dead = true
game:delayedLogDamage(hero,foe,8,"8")
flush()
eq(#log.log,6)
flush()
game.delayed_death_message = "Party lost"
flush()
eq(game.delayed_death_message,nil)
local player = "#fbd578#Hero#LAST#"
eq(table.concat(log:getLines(20),"\n"), table.concat({
	"Orc sees "..player.." 2",
	player.." hits Orc for 12 fire, 3 heal, 5 cold (#RED##{bold}#17#LAST##{normal}# total damage) #LIGHT_GREEN#[3 healing]#LAST#.",
	"Orc hits "..player.." for 2.5 damage.",
	"Orc receives 2 healing.",
	"Orc receives 4 healing from "..player..".",
	player.." hits Orc for 8 damage.",
	"#{bold}#"..player.." killed Orc!#{normal}#",
	"Party lost",
},"\n"))
eq(table.concat(trace," "), table.concat({
	"range,0,2 float,-3,-2 flyer,20,10,30,0.5,-2.5,-17,0,255,200,true",
	"range,0,2 float,-3,-2 flyer,10,10,30,0.5,2.5,-3,255,0,0,false",
	"range,0,2 float,-2.5,-1.5 flyer,20,10,30,0.5,-2,Kill (8)!,255,0,255,true",
}," "))
hero.__project_source = monster("bolt")
foe.hidden, foe.dead = true, nil
local partial = {total=8}
game.delayed_log_damage[hero] = {[hero.__project_source]={[foe]=partial}}
game:delayedLogDamage(hero,foe,7,"7")
eq(partial.total,15)
eq(partial.healing,0)
eq(partial.descs[1],"7")
flush()
eq(game.logNewest(),"Bolt hits Something for 7 damage.")
eq(#trace,9)
eq(#draws,0)

-- Distinct flyer draws in one flush must follow the queued table's own
-- iteration order, which depends on object keys and may vary between runs.
hero.__project_source = nil
local dead, alive = monster("troll"), monster("orc")
dead.dead, dead.x = true, 3
game:delayedLogDamage(hero,dead,6,"6")
game:delayedLogDamage(hero,alive,4,"4")
local expected, lines = {}, {}
for target in pairs(game.delayed_log_damage[hero][hero]) do
	if target == dead then
		expected[#expected+1] = "range,0,2 float,-2.5,-1.5 flyer,30,10,30,0.5,-2,Kill (6)!,255,0,255,true"
		lines[#lines+1] = player.." hits Troll for 6 damage."
	else
		expected[#expected+1] = "range,0,2 float,-3,-2 flyer,20,10,30,0.5,-2.5,-4,0,255,0,nil"
		lines[#lines+1] = player.." hits Orc for 4 damage."
	end
end
eq(#expected,2)
trace = {}
flush()
eq(table.concat(log:getLines(2)," "),table.concat(lines," "))
eq(table.concat(trace," "),table.concat(expected," "))
flush()

-- Empty ticks preserve queue identity and allocate nothing in the interpreter.
local messages, damage = game.delayed_log_messages, game.delayed_log_damage
collectgarbage()
collectgarbage("stop")
local start = collectgarbage("count")
for _=1,100 do flush() end
local used = collectgarbage("count")-start
collectgarbage("restart")
eq(messages,game.delayed_log_messages)
eq(damage,game.delayed_log_damage)
eq(used,0)

log = setup(3)
eq(game.logNewest(),nil)
log("link https://example.org note")
local text, link = game.logNewest()
eq(text,"link #LIGHT_BLUE##{italic}#https://example.org#{normal}##LAST# note")
eq(link.url,"https://example.org")
now = 20
log("httpx")
local _, anchor = game.logNewest()
eq(anchor.url,nil)
now = 30
log("%s","transient")
eq(log:getLogLast(),30)
eq(#log:getLog(false,20),1)
local removed = game.logRollback(anchor,{})
eq(removed[1].str,"transient")
eq(select(2,game.logNewest()),anchor)
log("wrapped")
eq(#draws,0)
log:toScreen()
eq(table.concat(draws,","),"wrapped")
eq(table.concat(blits,","),"bottom@10,top@0")
local cached = log.cache.wrapped
log:scrollUp(1)
log:toScreen()
eq(log.dlist[1].date,30)
eq(log.dlist[2].url,link.url)
eq(#draws,3)
log:scrollUp(-1)
log:toScreen()
eq(#draws,3)
log("new")
eq(#log.log,3)
eq(log.log[3],anchor)
game.logRollback(link)
eq(game.logNewest(),"new")
log("second")
log("third")
eq(log.cache.wrapped,cached)
eq(table.concat(log:getLines(99),","),"new,second,third")

-- A stock tstring is a format argument. An addon may also supply
-- tformat on the table itself, so the log receives a table after formatting.
local desktop = setup(3)
local rich = tstring{{"color","GOLD"},"https://example.org/path",{"color","LAST"}}
-- Only the system Lua 5.1 library needs explicit conversion. The Wasm
-- test in web/tests/fast_paths.lua exercises the engine's native %s.
desktop("%s", jit and rich or tostring(rich))
-- The existing URL matcher stops at a space, including any adjacent token.
local adjacent, first = game.logNewest()
eq(adjacent,"#GOLD##LIGHT_BLUE##{italic}#https://example.org/path#LAST##{normal}##LAST#")
eq(first.url,"https://example.org/path#LAST#")
rich[2] = "https://example.org/path "
rich.tformat = string.tformat
desktop(rich)
local rendered, entry = game.logNewest()
eq(rendered,"#GOLD##LIGHT_BLUE##{italic}#https://example.org/path#{normal}##LAST# #LAST#")
eq(entry.url,"https://example.org/path")
local clicks = {}
util.browserOpenUrl = function(url, options)
	eq(options.is_external,true)
	clicks[#clicks+1] = url
end
desktop:onMouse(function() error("URL click fell through to the log handler") end)
desktop:toScreen()
desktop:mouseEvent("left",5,15,0,0,5,15,"button")
eq(#clicks,1)
eq(clicks[1],entry.url)

mobile = true
log("")
assert(log:markTurnSeparator())
log:enableFading(1)
now = 1530
log:toScreen()
eq(log.dlist[1].row_h,5)
eq(log.dlist[2].dh,5)
eq(log.dlist[2].faded,0.5)
print = output
print("FOV, seen_by and delayed log regression checks passed")
