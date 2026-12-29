-- A Lua 5.1 xpcall cannot yield. Run just the protected part of the
-- talent in a child coroutine. Targeting and dialog callbacks must resume
-- its owner so that cost, cooldown, error handling and cleanup still run.
local owners = setmetatable({}, {__mode = "kv"})
local function running()
	local co = coroutine.running()
	return owners[co] or co
end

local function pack(...)
	return {n = select("#", ...), ...}
end

local function call(fn)
	local owner = running()
	if not owner then return xpcall(fn, debug.traceback) end

	local co = coroutine.create(fn)
	owners[co] = owner
	local result = pack(coroutine.resume(co))
	while result[1] and coroutine.status(co) == "suspended" do
		result = pack(coroutine.resume(co, coroutine.yield(unpack(result, 2, result.n))))
	end
	owners[co] = nil
	if not result[1] then return false, debug.traceback(co, result[2]) end
	return unpack(result, 1, result.n)
end

return {running = running, call = call}
