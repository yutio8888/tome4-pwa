-- Exercise production item use and modal input without booting a renderer.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
local Talents = require "engine.interface.ActorTalents"
require "engine.interface.ObjectActivable"
package.loaded["engine.DebugConsole"] = {}
package.loaded["tween"] = {}
package.loaded["engine.Shader"] = {}
core.display.getModesList = function() return {} end
local Game = require "engine.Game"
local root = "game/modules/tome/"
local function read(path)
	local file = assert(io.open(path))
	local text = file:read("*a")
	file:close()
	return text
end

-- Load complete methods verbatim, leaving unrelated module initialization out.
local function methods(file, target, names)
	local src = read(file)
	for _, name in ipairs(names) do
		local code = assert(src:match("(function _M:"..name.."%b().-\nend)"), name)
		assert(loadstring("local _M, Dialog = ...\n"..code, "@"..file))(target, Dialog)
	end
	return src
end
local Player = setmetatable({}, {__index=Talents})
local Object = {}
methods(root.."class/Player.lua", Player, {"playerUseItem", "playerUseObject"})
methods(root.."class/Object.lua", Object, {"use", "canUseObject", "useObject"})
methods("game/engines/default/engine/Actor.lua", Player, {"useEnergy"})
local actor = methods(root.."class/Actor.lua", Player, {"canBe", "doDrop", "transmoFilter", "transmoInven"})
Player.StatusTypesIsEffect, Player.StatusTypesIsBad = {}, {}
Player.StatusTypes = {worldport=assert(loadstring("return "..assert(actor:match("worldport=(function%(self%) [^\n]-end),"))))()}
local definitions = {}
local function newEntity(o) definitions[o.define_as] = o end
for code in read(root.."data/general/objects/quest-artifacts.lua"):gmatch('newEntity{ base = "BASE_ROD",.-\n}') do
	assert(loadstring("local newEntity = ...\n"..code))(newEntity)
end
local function noop() end
local function yes() return true end
local function attr(self, name) return self[name] end
Object.attr, Player.attr = attr, attr
Object.wornInven, Object.identify = noop, noop
function Object:getName() return self.name end
for _, name in ipairs{"breakLightningSpeed", "breakReloading", "breakSpacetimeTuning", "breakStealth", "sortInven"} do Player[name] = noop end
function Player:breakStepUp() self.breaks = self.breaks + 1 end
function Player:getInven() return self.pack end
function Player:hasEffect(id) return id == "recall" and self.effect end
function Player:setEffect(id, duration, opts)
	assert(id == "recall" and duration == 40 and not self.effect)
	self.effect = opts
end
function Player:removeEffect(id) assert(self:hasEffect(id)) self.effect = nil end
function Player:hasQuest(id) if id == "shertul-fortress" then return self end end
function Player:break_farportal() self.broken = self.broken + 1 end
function Player:incMoney(n) self.gold = self.gold + n end
function Player:removeObject(inv, i) return table.remove(self.pack, i) end
Player.transmoPricemod, Player.triggerHook = function() return 1 end, yes
local function loot()
	return {getPrice=function() return 5 end, getName=function() return "loot" end,
		forAllStack=function(o, f) f(o) end, check=noop}
end
local function setup(mobile, kind)
	reset(1920, 864, 2.26, mobile)
	for _, name in ipairs{"registerDialog", "unregisterDialog", "hasDialog"} do game[name] = Game[name] end
	game.energy_to_act, game.hasEntity, game.logPlayer, game.log, game.state = 1000, yes, noop, noop, {}
	game.zone = {force_farportal_recall=true}
	local floor = {}
	game.level = {data={no_worldport=true}, map={
		getObjectTotal=function() return #floor end,
		getObject=function(_, x, y, i) return floor[i] end,
		removeObject=function(_, x, y, i) return table.remove(floor, i) end,
	}}
	rng.percent = function(n) assert(n == 0 or n == 90) return n == 90 end
	local def = assert(definitions[kind or "ROD_OF_RECALL"])
	local o = setmetatable({power=def.max_power, use_power=def.use_power, name=def.name}, {__index=Object})
	local p = setmetatable({pack={o}, energy={value=1000}, player=true, EFF_RECALL="recall",
		has_transmo=1, breaks=0, broken=0, gold=0}, {__index=Player})
	game.player = p
	return p, o, floor
end

local now = 10000
local function answer(d, label, mobile)
	assert(game:hasDialog(d))
	if label == "EXIT" then d.key:triggerVirtual("EXIT") return end
	d:toScreen(d.display_x, d.display_y, 1)
	for _, u in ipairs(d.uis) do
		if u.ui.text == label then
			if mobile then
				local x, y = d.display_x+u.x+u.ui.w/2, d.display_y+u.y+u.ui.h/2
				now = now + 500
				Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
				Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now+42)
			else
				u.ui.fct()
			end
			assert(not game:hasDialog(d))
			return
		end
	end
	error("Missing button "..label)
end

local failures, total = 0, 0
local function check(name, ok, p, o, pending)
	total = total+1
	if not ok then failures = failures+1 end
	print(ok and "PASS" or "FAIL", name, "pending="..tostring(pending), "energy="..p.energy.value,
		"power="..o.power, "breaks="..p.breaks, "effect="..tostring(not not p.effect), "gold="..p.gold)
end
local function settled(p, o, spent, power)
	return not game.dialogs[1] and not p.__object_use_running and not p:talentDialogGet()
		and p.energy.value == (spent and 0 or 1000) and p.breaks == (spent and 1 or 0) and o.power == power
end
for _, mobile in ipairs{true, false} do
	local platform = mobile and "mobile " or "desktop "
	for _, label in ipairs{"Cancel", "Recall"} do
		local p, o = setup(mobile)
		p:playerUseItem(o, 1, "INVEN")
		local d = assert(game.dialogs[1])
		answer(d, "EXIT", mobile)
		assert(game:hasDialog(d))
		local pending = p.energy.value == 1000 and o.power == 400 and not p.effect and p.breaks == 0
		answer(d, label, mobile)
		local used = label == "Recall"
		check(platform..label, pending and settled(p, o, used, used and 198 or 400)
			and p.broken == (used and 1 or 0) and (not not (p.effect and p.effect.allow_override)) == used, p, o, pending)
	end
	for _, kind in ipairs{"floor", "pack", "default"} do
		for _, label in ipairs{"No", "EXIT", "Yes"} do
			local p, o, floor = setup(mobile, "TRANSMO_CHEST")
			local item = loot()
			if kind == "floor" then floor[1] = item
			elseif kind == "pack" then item.__transmo = true p.pack[2] = item
			else p.has_transmo = 2 end
			p:playerUseItem(o, 1, "INVEN")
			local pending = p.energy.value == 1000 and p.gold == 0 and p.breaks == 0 and not p.default_transmo_source
			answer(assert(game.dialogs[1]), label, mobile)
			local used = label == "Yes"
			check(platform..kind.." "..label, pending and settled(p, o, used, 1000)
				and p.gold == (used and kind ~= "default" and 5 or 0)
				and (p.default_transmo_source == o) == (used and kind == "default")
				and (floor[1] == item) == (not used and kind == "floor")
				and (p.pack[2] == item) == (not used and kind == "pack"), p, o, pending)
		end
	end
end
for _, kind in ipairs{"normal", "blocked", "active", "depleted", "reduced"} do
	local p, o = setup(true)
	if kind == "normal" then game.level.data.no_worldport = nil
	elseif kind == "blocked" then game.zone.force_farportal_recall = nil
	elseif kind == "active" then p.effect = {}
	elseif kind == "depleted" then o.power = 201
	else p.use_object_cooldown_reduce = 50 end
	p:playerUseItem(o, 1, "INVEN")
	if kind == "reduced" then answer(game.dialogs[1], "Recall", true) end
	local cost = ({normal=202, blocked=0, active=202, depleted=0, reduced=101})[kind]
	check(kind, settled(p, o, cost > 0, (kind == "depleted" and 201 or 400)-cost)
		and (not not p.effect) == (kind == "normal" or kind == "reduced"), p, o)
end
for _, label in ipairs{"Cancel", "Destroy", "stale"} do
	local p, o = setup(true)
	game.zone.wilderness = true
	p.pack[2] = loot()
	p:doDrop("INVEN", 2)
	local d = game.dialogs[1]
	answer(d, "EXIT", true)
	assert(game:hasDialog(d))
	if label == "stale" then p.pack[2] = loot() end
	answer(d, label == "Cancel" and "Cancel" or "Destroy", true)
	check("world map "..label, #p.pack == (label == "Destroy" and 1 or 2)
		and p.energy.value == (label == "Destroy" and 0 or 1000), p, o)
end

-- Confirm via the actual mobile backpack and exercise the engine veto contract.
local Equip = require "dialogs.ShowEquipInven"
methods("game/engines/default/engine/interface/ActorInventory.lua", Player, {"dropFloor"})
methods("game/engines/default/engine/Entity.lua", Object, {"check"})
methods(root.."class/Actor.lua", Player, {"onDropObject"})
Player.INVEN_INVEN = 1
function Player:getName() return "hero" end
for _, kind in ipairs{"rod", "chest", "ordinary", "cancel", "quantity cancel", "reordered", "replaced", "reduced stack"} do
	local p, o, floor = setup(true, kind == "chest" and "TRANSMO_CHEST" or nil)
	o.on_drop = definitions[kind == "chest" and "TRANSMO_CHEST" or "ROD_OF_RECALL"].on_drop
	local target = (kind == "rod" or kind == "chest") and o or loot()
	local count = (kind == "quantity cancel" or kind == "reduced stack") and 3 or 1
	target.getNumber = function() return count end
	p.pack[1] = target
	local sounds, callbacks = 0, 0
	game.logSeen, game.level.map.attrs = noop, noop
	game.playSound = function() sounds = sounds + 1 end
	game.level.map.addObject = function(_, x, y, item) table.insert(floor, item) return true, #floor end
	local bag = setmetatable({
		inven_actor=p, equip_actor=p, selected_obj=target, selected_inven=1, selected_worn=false,
		generateList=noop, _mobileRefreshAfterAction=function() callbacks = callbacks + 1 end,
	}, {__index=Equip})
	assert(bag:mobileDropAction())
	local d = assert(game.dialogs[1])
	local other = loot()
	if kind == "reordered" then table.insert(p.pack, 1, other)
	elseif kind == "replaced" then p.pack[1] = other end
	if kind == "quantity cancel" then d:cancelclick()
	elseif kind == "reduced stack" then count = 2 assert(d:okclick())
	else answer(d, kind == "cancel" and "No" or "Yes", true) end
	local dropped = kind == "ordinary" or kind == "reordered"
	local n = dropped and 1 or 0
	check("drop "..kind, not game.dialogs[1] and sounds == n and callbacks == n
		and #floor == n and (floor[1] == target) == dropped
		and p.energy.value == 1000*(1-n) and p.pack[1] == ((kind == "replaced" or kind == "reordered") and other or (not dropped and target or nil)), p, o)
end
-- Empty feedback and a confirmed floor batch with no eligible items do no work.
-- As in the popup reflow suite, supply whitespace tokens for the headless LPeg stub.
local originalSplit, originalBreak = string.split, core.display.getBreakTextAllCharacter
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local tokens = {}
	for token in self:gmatch("%S+%s*") do tokens[#tokens+1] = token end
	return tokens
end
for _, mobile in ipairs{true, false} do
	local platform = mobile and "mobile " or "desktop "
	for _, label in ipairs{"Close", "EXIT"} do
		local p, o, floor = setup(mobile, "TRANSMO_CHEST")
		p:playerUseItem(o, 1, "INVEN")
		local d = assert(game.dialogs[1])
		local message = false
		for _, u in ipairs(d.uis) do
			if u.ui.text == "You do not have any items to transmogrify in your chest or on the floor." then message = true end
		end
		assert(message, "Missing empty chest feedback")
		local pending = p.energy.value == 1000 and p.breaks == 0 and not p.energy.used
		answer(d, label, mobile)
		check(platform.."empty "..label, pending and settled(p, o, false, 1000) and not p.energy.used
			and #floor == 0 and #p.pack == 1 and p.pack[1] == o and p.gold == 0 and not p.default_transmo_source, p, o, pending)
	end
	for _, kind in ipairs{"filtered", "mixed"} do
		for _, label in ipairs{"No", "EXIT", "Yes"} do
			local p, o, floor = setup(mobile, "TRANSMO_CHEST")
			local free, quest, plot, protected = loot(), loot(), loot(), loot()
			free.getPrice = function() return 0 end
			quest.quest, plot.plot, protected.no_transmo = true, true, true
			floor[1], floor[2], floor[3], floor[4] = free, quest, plot, protected
			if kind == "mixed" then
				table.insert(floor, 2, loot())
				table.insert(floor, loot())
			end
			local before = {}
			for i, item in ipairs(floor) do before[i] = item end
			p:playerUseItem(o, 1, "INVEN")
			local pending = p.energy.value == 1000 and p.breaks == 0 and p.gold == 0 and #floor == #before
			answer(assert(game.dialogs[1]), label, mobile)
			local used = kind == "mixed" and label == "Yes"
			local expected = used and {free, quest, plot, protected} or before
			local intact = #floor == #expected
			for i, item in ipairs(expected) do intact = intact and floor[i] == item end
			check(platform..kind.." "..label, pending and intact and settled(p, o, used, 1000)
				and (not not p.energy.used) == used and p.gold == (used and 10 or 0)
				and #p.pack == 1 and p.pack[1] == o and not p.default_transmo_source, p, o, pending)
		end
	end
end
string.split, core.display.getBreakTextAllCharacter = originalSplit, originalBreak
print("Checks", total, "failures", failures)
assert(failures == 0)
