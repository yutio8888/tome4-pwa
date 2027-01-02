-- Command Staff must resolve once across chat replacements and terminal closes.
local reset=assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
-- This fixture skips engine/init.lua. Use the same yieldable talent
-- call as the browser on Lua 5.1 and native protected calls on LuaJIT.
if not jit then
	local bridge = require "engine.BrowserTalent"
	util.callTalentAction, util.talentCoroutine = bridge.call, bridge.running
end
local Talents=require "engine.interface.ActorTalents"
package.loaded["engine.DebugConsole"]={}
package.loaded["tween"]={}
package.loaded["engine.Shader"]={}
core.display.getModesList=function() return {} end
local Game=require "engine.Game"

local function read(path)
	local file = assert(io.open(path))
	local source = file:read("*a")
	file:close()
	return source
end

-- Load the production settlement methods without constructing a world.
local function methods(file, names)
	local methods = {}
	local source = read("game/"..file..".lua")
	for _, name in ipairs(names) do
		local body = assert(source:match("(function _M:"..name.."%b().-\nend)"), name)
		setfenv(assert(loadstring(body)), setmetatable({_M=methods}, {__index=_G}))()
	end
	return methods
end

-- Exercise the normal Lua chat loader and real dialog stack without portraits.
local function noop() end
package.loaded.Json2={}
package.loaded.slt2={}
package.loaded["engine.ui.ActorFrame"]={}
package.loaded["mod.dialogs.elements.ChatPortrait"]={}
package.loaded["engine.Map"]={}
package.loaded["engine.Entity"]={}
local Chat=require "engine.Chat"
local Dialog=require "mod.dialogs.Chat"
Chat.chat_dialog="mod.dialogs.Chat"
Chat.replace=function(_,text) return text end
Dialog.makeUI=noop
_G.class=require "engine.class"
local dt={get=function(_,key) return {name=key:lower()} end}
for _,key in ipairs{"FIRE","COLD","LIGHTNING","ARCANE","LIGHT","DARKNESS","TEMPORAL","PHYSICAL","BLIGHT","ACID"} do dt[key]=key end
package.loaded["engine.DamageType"]=dt
engine.DamageType=dt
local src=read("game/modules/tome/data/talents/misc/objects.lua")
local t=assert(loadstring('return '..assert(src:match('newTalent(%{%s*name = "Command Staff".-\n%})'))))()
t.id = "T_COMMAND_STAFF"
t.mode = "activated"
Talents.talents_def[t.id] = t

local actor=methods("modules/tome/class/Actor",{"postUseTalent","startTalentCooldown"})
setmetatable(actor,{__index=Talents})
for _, name in ipairs{
	"triggerHook", "breakStealth", "breakStepUp", "breakLightningSpeed", "breakReloading",
	"breakSpacetimeTuning", "fireTalentCheck", "hasEffect", "logTalentMessage",
	"isTalentConfirmable", "knowTalent", "breakChronoSpells",
} do actor[name] = noop end
actor.preUseTalent=function() return true end
actor.attr=function(_,k) return k=="zero_resource_cost" end
actor.getTalentSpeed=function() return 1 end
actor.useEnergy=function(a,n) a.cost=a.cost+n end
actor.getTalentCooldown=function(_,t) return t.cooldown end
local obj={}
obj.getName=function()return "staff" end
local body=assert(read("game/modules/tome/class/Object.lua"):match("(local standard_flavors = .-function _M:commandStaff%b().-\nend)"))
setfenv(assert(loadstring(body)),setmetatable({_M=obj,engine={DamageType=dt}},{__index=_G}))()
actor.findInAllInventoriesByObject=noop

-- Capture the inner action coroutine, not the outer useTalent wrapper.
local action=t.action
t.action=function(a,...)
	a.thread=coroutine.running()
	return action(a,...)
end
actor.clone=function() return {} end
actor.getInven=function(a) return a.main end
actor.takeoffObject=function(a) return a.main[1] end
actor.addObject=function(a,inv,o) assert(o==inv[1]); a.refresh=a.refresh+1 end
obj.getStaffPreferredElement=function(o) return o.preferred,"magestaff" end
local command=obj.commandStaff
function obj:commandStaff(...)
	self.calls=self.calls+1
	return command(self,...)
end

local function trial(mobile,route)
	reset(1280,800,1,mobile)
	for _,k in ipairs{"registerDialog","unregisterDialog","replaceDialog","hasDialog"} do game[k]=Game[k] end
	game.logNewest=noop
	game.energy_to_act=1000
	game.onTickEnd=noop
	local npc=route:match("^npc")
	local staff=setmetatable({
		wielder={learn_talent={[t.id]=1},combat_spellpower=30,combat_spellcrit=30},
		subtype="staff",name="staff",flavor_name="magestaff",calls=0,
		combat={element="COLD",dam=10,sentient=route:match("^sentient") and "telos_full"},
		flavors={magestaff=true},no_command=route=="sentient_locked" or route=="locked",
		preferred=route=="npc_same" and "COLD" or "FIRE",
	},{__index=obj})
	if route=="aspect" then
		staff.combat.element="FIRE"
		staff.flavors.vilestaff=true
	end
	local a=setmetatable({
		player=not npc,T_COMMAND_STAFF=t.id,talents_cd={},cost=0,sustain_talents={},turn_procs={},
		main={staff},refresh=0,ai_state={},hasStaffWeapon=function() return staff end,
	},{__index=actor})
	game.player=a
	local function choose(i)
		local d=assert(game.dialogs[1])
		local item=assert(d.list[i or #d.list])
		d:use(item)
		return d,item
	end
	local change = route=="aspect" or route=="commit" or route=="duplicate"
		or route=="sentient_change" or route=="npc_change"
	local config=route=="sentient_open" or route=="sentient_edit"
	local success=change or config
	a:useTalent(t.id)
	if not npc then
		assert(a:getCurrentTalentMode()=="active" and a.cost==0)
		if route=="first_cancel" then choose()
		elseif route=="first_close" then game:unregisterDialog(game.dialogs[1])
		elseif route=="locked" or route=="sentient_locked" then assert(#game.dialogs[1].list==1); choose()
		elseif route=="sentient_talk" then choose(1); choose(1); choose()
		elseif route=="aspect" then
			choose(2); choose(4)
			assert(staff.flavor_name=="vilestaff")
		elseif config then
			local d,item=choose(3)
			assert(a.cost==1000 and a.talents_cd[t.id]==5 and not a.talent_error,"configuration entry")
			d:use(item)
			assert(#game.dialogs==1)
			local w=game.dialogs[1]
			if route=="sentient_edit" then w:incStat(-1) end
			w.key:triggerVirtual("EXIT")
			assert(a.refresh==1 and staff.wielder.combat_spellpower==(route=="sentient_edit" and 27 or 30))
		else
			if route=="sentient_change" then choose(2) end
			local old,old_item=choose(1)
			if route=="back_cancel" then choose(5); choose()
			elseif route=="second_close" then game:unregisterDialog(game.dialogs[1])
			elseif route=="second_cancel" then choose()
			elseif route=="same" then choose(2)
			else
				local d,item=choose(1)
				if route=="duplicate" then d:use(item); old:use(old_item) end
			end
		end
	end
	local status=coroutine.status(a.thread)
	print("OUTCOME",route,mobile,#game.dialogs,status,a:getCurrentTalentMode(),a.cost,a.talents_cd[t.id],staff.combat.element,staff.calls)
	assert(not a.talent_error,a.talent_error and a.talent_error.err)
	assert(#game.dialogs==0 and status=="dead" and a:getCurrentTalentMode()=="none","unfinished action")
	assert(not a:talentDialogGet(),"stale talent dialog")
	assert(a.cost==(success and 1000 or 0) and a.talents_cd[t.id]==(success and 5 or nil),"cost or cooldown")
	assert(staff.calls==(change and 1 or 0) and staff.combat.element==(change and "FIRE" or "COLD"))
	if change then assert(staff.wielder.inc_damage.FIRE==10) end
	if not config then assert(not staff.factory_settings and not staff.wielder.mins,"premature configuration") end
end

local failures,total=0,0
for _,mobile in ipairs{true,false} do
	for _,route in ipairs{"first_cancel","first_close","second_cancel","back_cancel","second_close",
		"commit","duplicate","same","aspect","locked","sentient_change","sentient_talk","sentient_locked",
		"sentient_open","sentient_edit","npc_change","npc_same"} do
		total=total+1
		local ok,err=pcall(trial,mobile,route)
		if not ok then
			failures=failures+1
			print("FAIL",mobile,route,err)
			-- Isolate failed cases even when a broken wait retained its first page.
			local stack = Talents:talentDialogData()
			for k in pairs(stack) do stack[k] = nil end
		end
	end
end
assert(failures==0,failures.." failed of "..total)
print("Command Staff outcomes passed",total)
