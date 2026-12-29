-- Run with lua5.1, then luajit. Exercise the same callbacks used by
-- targetGetForPlayer, talentDialog and talents invoked by usable items.
local bridge = dofile("game/engines/default/engine/BrowserTalent.lua")
assert(bridge.running() == nil)
assert(bridge.call(function() return "ready" end))

local target, finished, cost, cooldown, result
local function action()
	local ok, used, special = bridge.call(function()
		target = bridge.running()
		local x, y, entity = coroutine.yield()
		if not x then return nil end
		assert(x == 14 and y == 9 and entity == "wolf")
		-- Nested protected action and a second wait, with nil arguments.
		local ok2, answer, empty, marker = bridge.call(function()
			target = bridge.running()
			local a, b, c = coroutine.yield("choose", nil, 7)
			assert(a == "yes" and b == nil and c == "last")
			return "confirmed", nil, "mark"
		end)
		assert(ok2 and answer == "confirmed" and not empty and marker == "mark")
		return true, {ignore_cd = true}
	end)
	finished = finished + 1
	assert(ok, used)
	result = used
	if used then
		cost = cost + 1
		if not (special and special.ignore_cd) then cooldown = cooldown + 1 end
	end
end

finished, cost, cooldown = 0, 0, 0
local owner = coroutine.create(action)
assert(coroutine.resume(owner))
assert(target == owner and finished == 0)
assert(coroutine.resume(target, nil, nil, nil))
assert(finished == 1 and cost == 0 and not result)
assert(coroutine.status(owner) == "dead")

owner = coroutine.create(action)
assert(coroutine.resume(owner))
assert(target == owner)
local ok, stage, empty, value = coroutine.resume(target, 14, 9, "wolf")
assert(ok and stage == "choose" and not empty and value == 7)
assert(target == owner and coroutine.status(owner) == "suspended")
collectgarbage()
assert(coroutine.resume(target, "yes", nil, "last"))
assert(result and finished == 2 and cost == 1 and cooldown == 0)
assert(coroutine.status(owner) == "dead")

local function failure()
	local success, message = bridge.call(function()
		target = bridge.running()
		coroutine.yield()
		error("expected talent exception")
	end)
	assert(not success and message:match("expected talent exception") and message:match("stack traceback"))
	finished = finished + 1
end
owner = coroutine.create(failure)
assert(coroutine.resume(owner))
assert(target == owner and coroutine.resume(target))
assert(finished == 3 and coroutine.status(owner) == "dead")
print("Talent coroutine PASS: cancel, nested input, multiple results, cleanup, error after resume")
