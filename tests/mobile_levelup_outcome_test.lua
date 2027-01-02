-- Reuse the headless dialog environment, without running the layout suite.
local function read(path)
	local f = assert(io.open(path))
	local src = f:read("*a")
	f:close()
	return src
end
local setup = assert(read("tests/mobile_levelup_ui_91_test.lua"):match("^(.-)local function clickWidget"))
local reset, actor, Levelup = assert(loadstring(setup.."\nreturn resetEnv, makeRichActor, LevelupDialog"))()
local function method(src, name, env)
	local body = assert(src:match("function _M:"..name.."(%b().-\nend)"))
	return setfenv(assert(loadstring("local _M = ...; function _M:"..name..body.."; return _M."..name)), env)(env)
end
local tome = "game/modules/tome/"
local source = read(tome.."class/Actor.lua")
local replace = method(read("game/engines/default/engine/class.lua"), "replaceWith", setmetatable({}, {__index=_G}))
local engineSource = read("game/engines/default/engine/interface/ActorTalents.lua")
local function open(birth, tracked)
	local g = reset(800, 440, 1, true, "en_US", 100)
	local a = actor()
	g.player = a
	local base = {}
	local env = setmetatable({talents_def=a.talents_def, engine={interface={ActorTalents=base}}}, {__index=_G})
	for _, name in ipairs{"learnTalent", "unlearnTalent", "talentTemporaryValue"} do
		base[name] = method(engineSource, name, env)
	end
	a.talentTemporaryValue = base.talentTemporaryValue
	a.talents_auto, a.talents_learn_vals = {}, {}
	for _, name in ipairs{"learnTalent","unlearnTalent","startTalentCooldown","capLastLearntTalents","lastLearntTalentsMax"} do
		a[name] = method(source, name, env)
	end
	local function noop() end
	a.registerCallbacks, a.unregisterCallbacks, a.recomputeRegenResources, a.fireTalentCheck = noop, noop, noop, noop
	a.tmp, a.resource_pool_refs, a.talents_cd = {}, {}, {}
	function a:getTalentFromId(id) return type(id) == "table" and id or self.talents_def[id] end
	function a:getTalentCooldown(t) return t.cooldown end
	function a:hasEffect() return self.redux end
	function a:removeEffect() self.redux = nil end
	a.triggerHook = noop
	for _, t in pairs(a.talents_def) do t.dont_provide_pool = true end
	a.life, a.max_life, a.die_at = 80, 100, 0
	local clone = a.clone
	function a:clone()
		local c = clone(self)
		c.life, c.max_life, c.die_at = self.life, self.max_life, self.die_at
		return c
	end
	if tracked then a.last_learnt_talents.class[1] = "T_SLASH" end
	if birth then g.party = {members={[a]=true}, hasMember=function(_, member) return member == a end} end
	a.replaceWith = replace
	return a, Levelup.new(a, nil, birth)
end

local failures = 0
local function test(label, f)
	local ok, err = pcall(f)
	io.write(label, " ", ok and "PASS" or tostring(err), "\n")
	if not ok then failures = failures + 1 end
end

for _, scenario in ipairs{"learn", "refund", "blocked", "redux"} do
	test("cooldown "..scenario, function()
		local a, d = open()
		local t = a.talents_def.T_BASH
		t.mode, t.cooldown = "activated", 5
		if scenario == "redux" then a.redux = {max_cd=10} end
		if scenario == "blocked" then a.canLearnTalent = function() return false end end
		local item = d.ctree[1].nodes[2]
		d.c_ctree:selectItem(item)
		d:mobileSelectItem(item, d.c_ctree)
		if scenario == "blocked" then
			assert(not d:mobileApplySelected(true))
			d:learnTalent(t.id, true) -- Direct failed attempt, bypassing the mobile button guard.
		else
			assert(d:mobileApplySelected(true))
		end
		if scenario == "refund" or scenario == "redux" then
			assert(d:mobileApplySelected(false) and not d:hasPendingChanges())
		end
		assert(d:mobileConfirm())
		assert(a.unused_talents == (scenario == "learn" and 1 or 2))
		assert(a:knowTalent(t.id) == (scenario == "learn"))
		assert(scenario ~= "redux" or a.redux, "refunded talent consumed Redux")
		assert(a.talents_cd[t.id] == (scenario == "learn" and 5 or nil), "cooldown "..tostring(a.talents_cd[t.id]))
	end)
end

test("discard Blurred Mortality", function()
	local a, d = open()
	local t = a.talents_def.T_BASH
	local block = assert(read(tome.."data/talents/spells/necrosis.lua"):match("newTalent(%b{})"))
	local passive = setfenv(assert(loadstring("return "..block)), {type=type, math=math, checkLifeThreshold=function() end})()
	function a:combatTalentStatDamage() return 30 end
	function a:addTemporaryValue(key, delta) self[key] = self[key] + delta return delta end
	t.passives, t.getLifeBonus, t.getLifeLostFactor = passive.passives, passive.getLifeBonus, passive.getLifeLostFactor
	t.no_unlearn_last = passive.no_unlearn_last
	d:learnTalent(t.id, true)
	assert(a.die_at == -30 and a.max_life == 85)
	function d:yesnocancelPopup(_, _, cb) cb(false, false) end
	d:mobileCancel()
	assert(not a:knowTalent(t.id) and a.unused_talents == 2 and a.max_life == 100)
	assert(a.die_at == 0, "discard retained die_at "..a.die_at)
end)

test("same-pool replacement through resize and close", function()
	local a, d = open(true, true)
	local calls = 0
	-- The new talent is absent from undo history, but the spent rank was tracked.
	local t = a.talents_def.T_BASH
	t.no_unlearn_last = true
	t.cooldown = 5
	local hook = assert(read(tome.."data/talents/cunning/traps.lua"):match('name = "Trap Mastery".-on_levelup_close = (function%b().-\n\tend),'))
	t.on_levelup_close = assert(loadstring("return "..hook))()
	game.turn = 0
	a.turn_procs = {}
	function a:isClassName() return false end
	function a:forceUseTalent(id, opts)
		assert(id == t.id and opts.ignore_cd and opts.ignore_energy)
		calls = calls + 1
	end
	d:learnTalent("T_SLASH", false)
	d:learnTalent("T_BASH", true)
	assert(a.unused_talents == 2 and d:hasPendingChanges())
	d:resizeMobileLevelup(600, 320, true, false)
	function d:yesnocancelPopup(_, _, cb) self.answer = cb end
	d:mobileCancel()
	d.answer(false, true)
	assert(calls == 0 and d:hasPendingChanges())
	d:mobileCancel()
	d.answer(true, false)
	assert(a.turn_procs.free_trap_mastery and not a.talents_cd[t.id])
	assert(calls == 1 and a:knowTalent("T_BASH") and not a:knowTalent("T_SLASH"))
end)

test("prodigy cross-row release", function()
	local g = reset(1200, 540, 1, true, "en_US", 100)
	local a = actor{level=25, unused_prodigies=1}
	g.player = a
	for i, stat in ipairs{"strength","dexterity","constitution","magic","willpower","cunning","strength"} do
		local id = "T_UBER_"..i
		a.talents_types["uber/"..stat] = true
		a.talents_def[id] = {id=id, name=stat..i, type={"uber/"..stat, 1}, uber=true,
			display_entity=engine.Entity.new{image=stat..".png"}}
	end
	local pending = {}
	local d = require("mod.dialogs.UberTalent").new(a, pending)
	local w = d.c_list
	w:display(0, 0, 1, 0, 0)
	local first, second = w.mousezones[1], w.mousezones[2]
	assert(first.i == second.i and first.j ~= second.j)
	local tm = require "engine.TouchManager"
	tm:onMouseHandlerChanged(d.mouse)
	core.mouse.setTouchMouseEvents = function() return true end
	assert(tm:ensureMobileInput())
	local now = 1000
	local function tap(from, to)
		local x = d.display_x + d.ui_by_ui[w].x + 12
		local y = d.display_y + d.ui_by_ui[w].y
		assert(tm:_resolveTarget(d.mouse, x, y + from).widget == w)
		d.mouse:receiveTouch(1, x, y + from, 0, 0, 1, false, false, 1, now)
		d.mouse:receiveTouch(1, x, y + to, 0, 0, 0, true, false, 1, now + 60)
		now = now + 500
	end
	local y = second.y1 + 1
	assert(y - first.y2 <= tm:getSlop())
	tap(y, y)
	assert(d.selected_item == second.item and not next(pending))
	tap(first.y2, y)
	assert(a.unused_prodigies == 1 and not next(pending), "cross-row spent prodigy point")
	tap(y, y)
	assert(a.unused_prodigies == 1)
	tap(y, y)
	assert(a.unused_prodigies == 0 and pending[second.item.talent])
	tap(y, y)
	tap(y, y)
	assert(a.unused_prodigies == 1 and pending[second.item.talent] == false)
end)

assert(failures == 0, failures.." failed")
