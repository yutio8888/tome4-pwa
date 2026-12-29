-- Headless targeting with production Target, GameTargeting and talent actions.
local Mobile, host = assert(loadfile("tests/mobile_ui_29b_test.lua"))("production_target")
package.loaded["engine.DamageType"] = {}
local Project = require "engine.interface.ActorProject"
local ui = Mobile.new()
local g = host(true, ui)
-- Engine startup installs the browser bridge on stock Lua 5.1, where
-- xpcall cannot yield while a talent is waiting for the next tap.
if not jit then
	local bridge = require "engine.BrowserTalent"
	util.callTalentAction, util.talentCoroutine = bridge.call, bridge.running
end
local p, map, key = g.player, g.level.map, g.targetmode_key
config.settings.locale = "en_US"
local f = assert(io.open("game/modules/tome/class/Player.lua"))
local method = assert(f:read("*a"):match("function _M:getTarget%(typ%).-\nend"))
f:close()
assert(loadstring("local _M = ...\n"..method))(p)
function p:attr(k) return self[k] end
function p:getTalentLevel() return 1 end
function p:getTalentRange(t) return t.range end
function p:getTalentTarget(t) return t.target(self,t) end
function p:combatTalentScale(_, n) return n end
function p:combatTalentSpellDamage() return 30 end
function p:spellCrit(n) return n end
function p:setEffect(_, _, data) self.eye = data end
function g:playSoundNear() end
function map:particleEmitter() end
function map:checkAllEntitiesCount() return 0 end
map.seens_fn = function(x) return x <= 12 end
map.remembers_fn = function() return false end
local shots = {}
function p:project(tt,x,y) shots[#shots+1] = {x,y,tt} end
function p:canProject(tt,x,y)
	self.request = {x,y,tt}
	local hit,ex,ey = Project.canProject(self,tt,x,y)
	self.stop = {ex,ey}
	return hit,ex,ey
end

local function spell(file, name)
	local env = setmetatable({
		thaumaturgyCheck = function() return false end,
		thaumaturgyBeamDamage = function(_,d) return d end,
		DamageType = {}, rng = {avg=function(a) return a end},
		core = {shader={active=function() return false end}},
	}, {__index=_G})
	local selected
	env.newTalent = function(t) if t.name == name then selected = t end end
	setfenv(assert(loadfile("game/modules/tome/data/talents/spells/"..file..".lua")), env)()
	return assert(selected)
end
local eye, beam = spell("divination","Arcane Eye"), spell("air","Lightning")
local function start(fn)
	local co = coroutine.create(fn)
	assert(coroutine.resume(co))
	assert(coroutine.status(co) == "suspended")
	return co
end
local function tap(x,y)
	assert(g:targetMouse("left", (x-map.mx)*64+1, (y-map.my)*64+1, nil,nil,"button"))
	assert(g.target.target.x == x and g.target.target.y == y)
end
local function preview() return Mobile.evaluateTarget(p,g.level,g.target) end
map.grid[12] = {[10]={[engine.Map.TERRAIN]={block_move=true}}}
local co = start(function() assert(eye.action(p,eye)) end)
tap(18,10)
assert(preview().visibility_text:find("OUT OF SIGHT",1,true) and not p.eye)
tap(18,10)
assert(coroutine.status(co) == "dead" and p.eye.x == 18 and p.eye.y == 10)
assert(p.request[1] == 18 and p.request[3].pass_terrain and #key.triggered == 1)

-- A blocked beam still receives the original coordinate before projection.
co = start(function() assert(beam.action(p,beam)) end)
tap(18,10)
assert(preview().warning_text:find("BLOCKED",1,true))
key:triggerCommand("_RETURN+ctrl")
assert(coroutine.status(co) == "dead" and #shots == 1 and shots[1][1] == 18 and p.stop[1] == 12)
shots = {}
map.grid[12] = nil
co = start(function() assert(beam.action(p,beam)) end)
tap(35,10)
tap(35,14)
assert(#shots == 0 and preview().valid)
tap(35,14)
assert(coroutine.status(co) == "dead" and #shots == 1 and #key.triggered == 2)
assert(shots[1][1] == 35 and shots[1][2] == 14 and shots[1][3].type == "beam")
-- The fixture uses Euclidean distance and a rounded line step.
assert(p.request[1] == 35 and p.request[2] == 14 and p.stop[1] == 19 and p.stop[2] == 11)

local result
local function request(tt)
	return start(function() result = {p:getTarget(tt)} end)
end
-- Drive the real action wrapper: __talent_running disappears on yield.
g.w, g.h = 1714, 779
function g:registerDialog(card) self.card = card end
function g:unregisterDialog(card) assert(card == self.card) self.card = nil end
local Talents = require "engine.interface.ActorTalents"
eye.id, eye.mode = "T_ARCANE_EYE", "activated"
Talents.talents_def[eye.id] = eye
setmetatable(p, {__index=Talents})
function p:preUseTalent() return true end
function p:postUseTalent(_,ret) return ret end
function p:isTalentCoolingDown() return false end
function g.logNewest() return nil, 1 end
p:useTalent(eye.id,nil,nil,true,nil,true,true)
assert(not p.__talent_running and p:getCurrentTalent() == eye.id)
assert(g.target.target_type.nowarning and not g.target.target_type.talent and not g.target_warning)
assert(preview().skill_name == eye.name)
ui:clearTargetingSessionState() -- hotbar paging clears input, not the active action
assert(preview().skill_name == eye.name)
tap(18,10)
local eye_card = ui:openInspectCard(100,200,18,10,{read_only=true,target_details=true})
assert(eye_card.textzone.text:find(eye.name,1,true) and eye_card.textzone.text:find("Range 8/100",1,true))
eye_card:close()
local session, action = g._target_session_id, g.target_co
g._target_session_id = session+1
assert(preview().skill_name ~= eye.name)
g._target_session_id, g.target_co = session,nil
assert(preview().skill_name ~= eye.name)
g.target_co = action
key:triggerVirtual("EXIT")
assert(not ui._targeting_talent and not p:getCurrentTalent())

-- No warning for fog alone. Friendly fire and minimum range still stop
-- automatic release, even if the target is not visible.
local seen = map.seens_fn
map.seens_fn = function(x) return x == p.x end
local function strike()
	local cast = request({type="hit",range=1,default_target=p})
	assert(preview().skill_name ~= eye.name)
	key:triggerVirtual("MOVE_RIGHT")
	assert(coroutine.status(cast) == "dead" and result[1] == 11 and result[2] == 10)
end
strike()
local actor = {x=11,y=10,name="Secret",life=1,max_life=2,__is_actor=true}
map.grid[11] = {[10]={[engine.Map.ACTOR]=actor}}
strike()
local reaction = p.reactionToward
p.reactionToward = function() return 1 end
co = request({type="hit",range=1,default_target=p})
key:triggerVirtual("MOVE_RIGHT")
local fog = preview()
assert(coroutine.status(co) == "suspended" and fog.visibility_text and not fog.warning_text)
assert(not fog.entity and not fog.summary:find(actor.name,1,true))
key:triggerVirtual("EXIT")
p.reactionToward = reaction
map.grid[11] = nil
co = request({type="hit",range=1,min_range=2,default_target=p})
key:triggerVirtual("MOVE_RIGHT")
assert(coroutine.status(co) == "suspended" and preview().warning_text and preview().visibility_text)
key:triggerVirtual("EXIT")
-- A bolt into fog only previews, regardless of occupancy or faction.
local function aimBolt(direction)
	local cast = request({type="bolt",range=1,default_target=p,talent={tactical={attack=1}}})
	key:triggerVirtual(direction)
	return cast
end
local baseline
for _, occupant in ipairs{"empty","hostile","friendly"} do
	map.grid[11] = occupant ~= "empty" and {[10]={[engine.Map.ACTOR]=actor}} or nil
	p.reactionToward = function() return occupant == "friendly" and 1 or -1 end
	co = aimBolt(occupant == "hostile" and "RUN_RIGHT" or "MOVE_RIGHT")
	local info = preview()
	assert(coroutine.status(co) == "suspended" and info.x == 11 and info.y == 10)
	assert(info.valid and info.visibility_text and not info.warning_text and not info.entity and not info.reaction)
	local label = Mobile.formatTargetingBannerText(info,700,function(v) return v end)
	baseline = baseline or label
	assert(label == baseline and not label:find(actor.name,1,true))
	if occupant == "empty" then
		tap(11,10)
		assert(coroutine.status(co) == "suspended")
		tap(11,10)
	else
		key:triggerCommand("_SPACE")
	end
	assert(coroutine.status(co) == "dead" and result[1] == 11 and result[2] == 10)
end
map.seens_fn = seen
co = aimBolt("MOVE_RIGHT")
assert(coroutine.status(co) == "suspended" and preview().warning_text)
key:triggerVirtual("EXIT")
p.reactionToward = reaction
map.grid[11] = nil
assert(coroutine.status(aimBolt("MOVE_RIGHT")) == "dead" and result[1] == 11 and result[2] == 10)

co = request({type="beam",talent=beam,msg="Choose endpoint",range=10,nolock=true})
tap(18,10)
local stage_card = ui:openInspectCard(100,200,18,10,{read_only=true,target_details=true})
assert(stage_card.textzone.text:find("Lightning\n(18, 10)\nChoose endpoint\nRange 8/10",1,true))
stage_card:close()
key:triggerVirtual("EXIT")

local tt = {type="hit",range=10,min_range=2,requires_knowledge=true,mobile_require_visible_actor=true}
co = request(tt)
tap(11,10)
key:triggerCommand("_SPACE")
assert(result[1] == 11 and select("#",Project.canProject(p,tt,unpack(result))) == 0)
co = request(tt)
tap(18,10)
local empty = preview()
local function details()
	local card = ui:openInspectCard(100, 200, 18, 10, {read_only=true,target_details=true})
	assert(card.read_only and #card.actions == 0 and ui:isTargeting())
	local text = card.textzone.text
	card:close()
	assert(text:find("(18, 10)",1,true) and text:find("Range 8/10",1,true) and text:find("OUT OF SIGHT",1,true))
	return text
end
local empty_text = details()
local hidden = {x=18,y=10,name="Secret",life=20,max_life=20,__is_actor=true}
map.grid[18] = {[10]={[engine.Map.ACTOR]=hidden}}
ui:onPlaymapTouchDrag(0,0,0,0,"end")
tap(18,10)
assert(coroutine.status(co) == "suspended" and details() == empty_text)
local masked = preview()
assert(masked.valid and not masked.entity and masked.summary == empty.summary and masked.warning_text == empty.warning_text)
hidden.x = 11
g.target.target_type.display_default_target(g.target,{})
assert(g.target.target.x == 18)
hidden.x = 18
key:triggerVirtual("ACCEPT")
assert(result[1] == 18 and not p:canProject(tt,18,10) and p.stop[1] == 12)

local multi = {multiple=true,nolock=true,{type="beam",range=10},{type="beam",range=15}}
co = request(multi)
tap(18,10)
hidden.x = 11
for i, sub in ipairs(g.target.target_type) do
	sub.display_default_target(g.target,{})
	assert(g.target.target.x == 18 and multi[i].display_default_target == engine.Target.defaults.display_default_target)
end
hidden.x = 18
tap(18,10)
assert(result[1] == 18 and coroutine.status(co) == "dead")

p.encased = true
co = request({type="hit",range=10,mobile_allow_out_of_range=true})
tap(18,10)
tap(18,10)
assert(result[1] == p.x and result[2] == p.y and result[3] == p)
p.encased = nil

local stage = {type="hit",msg="First",default_target=hidden}
co = start(function()
	local x,y = p:getTarget(stage)
	assert(x == 18 and y == 10)
	result = {p:getTarget(stage)}
end)
tap(18,10)
tap(18,10)
assert(coroutine.status(co) == "suspended" and not ui._targeting_last_tap_tile)
tap(18,10)
g.target.target_type.msg = "Second"
tap(18,10)
local original = g.player
g.player = {}
tap(18,10)
g.player = original
tap(18,10)
ui.openInspectCard = function(_,_,_,_,_,opts) assert(opts.read_only) end
ui:onPlaymapLongPress(1,1)
tap(18,10)
assert(coroutine.status(co) == "suspended")
key:triggerVirtual("EXIT")
assert(not result[1] and not ui._targeting_last_tap_tile)
for _,w in ipairs{260,700} do
	local info = {valid=true,stage_msg="Second"}
	assert(Mobile.formatTargetingBannerText(info,w,function(v) return v end):find("CAST"))
	info.tap_armed = true
	assert(Mobile.formatTargetingBannerText(info,w,function(v) return v end):find("same tile"))
end

-- Both update and release paths must disarm a previous tap before the
-- zone-specific handler runs, including zones with no action in targeting.
local tm, mouse = require "engine.TouchManager", require("engine.Mouse").new()
tm:reset()
mouse:setCurrent()
g.mouse, g.dialogs = mouse, {}
local now = 1000
tm:setClock(function() return now end)
local function hold(name, update)
	co = request({type="beam",range=10,nolock=true})
	ui:syncMobileZones(mouse,true)
	local z = assert(mouse:getZone(name),name)
	local x,y
	for i=z.x1+1,z.x2-1,4 do
		for j=z.y1+1,z.y2-1,4 do
			if tm:_resolveTarget(mouse,i,j).zone == z then x,y = i,j break end
		end
		if x then break end
	end
	assert(x,name)
	tap(18,10)
	assert(ui._targeting_last_tap_tile)
	tm:onTouch(mouse,1,x,y,0,0,1,false,false,0,now)
	now = now + tm:getLongPressMs()+1
	if update then
		tm:update(now)
		assert(not ui._targeting_last_tap_tile,name)
	end
	tm:onTouch(mouse,1,x,y,0,0,0,true,false,0,now)
	assert(not ui._targeting_last_tap_tile,name)
	tap(18,10)
	assert(coroutine.status(co) == "suspended" and ui._targeting_last_tap_tile,name)
	key:triggerVirtual("EXIT")
	now = now + 100
end
for _,layout in ipairs{"floating","sidebar"} do
	ui.layout = Mobile.computeLayout({x=0,y=0,w=1600,h=800},{hud_layout=layout,no_minimap=false})
	if layout == "floating" then
		hold("mobile_minimap",true)
		hold("mobile_autofight",false)
	else
		hold("mobile_left_rail_bg",true)
	end
end

-- Exercise Mouse synthesis and production HUD capture through TouchManager.
local playmap = mouse:registerZone(0,0,1600,800,function(button,x,y,dx,dy,_,_,event)
	return g:targetMouse(button,x,y,dx,dy,event)
end,nil,"playmap")
local function touch(id,x,y,up,cancel)
	now = now + 15
	tm:onTouch(mouse,id,x,y,0,0,up and 0 or 1,up,cancel,0,now)
end
local function click(x,y)
	touch(1,x,y,false)
	touch(1,x,y,true)
end
local function center(name)
	local z = assert(mouse:getZone(name))
	local x,y = (z.x1+z.x2)/2,(z.y1+z.y2)/2
	assert(tm:_resolveTarget(mouse,x,y).zone == z,name)
	return x,y
end
map.seens_fn = function(x) return x == p.x end
co = aimBolt("MOVE_RIGHT")
ui:syncMobileZones(mouse,true)
assert(coroutine.status(co) == "suspended")
click(center("mobile_target_cast"))
assert(coroutine.status(co) == "dead" and result[1] == 11 and result[2] == 10)
map.seens_fn = seen

for _,gesture in ipairs{"drag","release","cancel","cancelAll","pinch","mixed","edgeHold"} do
	co = request({type="beam",range=10,nolock=true})
	ui:syncMobileZones(mouse,true)
	local ax,ay = 800,400
	assert(tm:_resolveTarget(mouse,ax,ay).zone == playmap)
	local x,y = center("mobile_target_info")
	local dx = tm:getSlop()+10
	click(ax,ay)
	local first = assert(ui._targeting_last_tap_tile)
	local before = #key.triggered
	if gesture == "edgeHold" then
		-- Leave the strip without crossing drag slop. The timer consumes
		-- the hold, but the original zone must not receive its callback.
		local strip = assert(mouse:getZone("mobile_target_info"))
		local inside, outside = strip.y1+1, strip.y1-1
		assert(tm:getSlop() > 2 and tm:_resolveTarget(mouse,x,inside).zone == strip)
		local previous = strip.on_long_press
		strip.on_long_press = function() error("long press outside the strip") end
		touch(1,x,inside,false)
		now = now + 15
		tm:onTouchMotion(mouse,1,x,outside,0,-2,1,0,now)
		local _,finger = next(tm.fingers)
		assert(finger.state == "PENDING_TAP" and ui._targeting_last_tap_tile == first)
		assert(not tm:_isSameTargetAt(mouse,finger.target,x,outside))
		now = now + tm:getLongPressMs()
		tm:update(now)
		assert(finger.state == "CONSUMED" and not ui._targeting_last_tap_tile,gesture)
		touch(1,x,outside,true)
		strip.on_long_press = previous
	elseif gesture == "pinch" then
		touch(1,ax,ay,false)
		touch(2,ax+dx,ay,false)
		assert(tm:isPinching())
		touch(1,ax,ay,true,true)
		touch(2,ax+dx,ay,true)
		assert(not tm:isPinching())
	else
		touch(1,x,y,false)
		if gesture == "drag" then
			now = now + 15
			tm:onTouchMotion(mouse,1,x+dx,y,dx,0,1,0,now)
			assert(not ui._targeting_last_tap_tile)
		elseif gesture == "cancelAll" then
			tm:cancelAll("focus_lost")
		elseif gesture == "mixed" then
			touch(2,ax,ay,false)
			touch(2,ax,ay,true)
			assert(coroutine.status(co) == "suspended" and not ui._targeting_last_tap_tile)
		end
		local cancel = gesture == "cancel" or gesture == "mixed"
		touch(1,cancel and x or x+dx,y,true,cancel)
	end
	assert(not ui._targeting_last_tap_tile and #key.triggered == before,gesture)
	click(ax,ay)
	assert(coroutine.status(co) == "suspended" and ui._targeting_last_tap_tile,gesture)
	click(ax,ay)
	assert(coroutine.status(co) == "dead" and #key.triggered == before+1,gesture)
	assert(result[1] == first.x and result[2] == first.y)
end

g = host(false)
g.target.target.entity = nil
co = start(function() result = {g:targetGetForPlayer({type="hit",no_start_scan=true})} end)
assert(g:targetMouse("left",18*64,10*64,nil,nil,"button"))
assert(coroutine.status(co) == "dead" and result[1] == 18)
local function ignore() end
for _,locale in ipairs{"zh_hant","zh_hans"} do
	local labels = {}
	local env = {locale=ignore, section=ignore, forceFontPackage=ignore, setFlag=ignore,
		t=function(k,v,ctx) if ctx == "_t" then labels[k] = v end end}
	setfenv(assert(loadfile("game/modules/tome/data/locales/"..locale..".lua")),env)()
	config.settings.locale = locale
	_G._t = function(k) return assert(labels[k],k) end
	for _,width in ipairs{260,700} do
		local info = {valid=true}
		local first = Mobile.formatTargetingBannerText(info,width,function(v) return v end)
		info.tap_armed = true
		local second = Mobile.formatTargetingBannerText(info,width,function(v) return v end)
		assert(first ~= second and not first:find("CAST") and second == labels["Tap same tile again"])
	end
	assert(labels["Target details"] and labels["Direction to strike"] and labels["[OUT OF SIGHT]"])
end
print("Batch 144a targeting passed")
