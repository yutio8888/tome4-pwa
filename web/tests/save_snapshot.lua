-- Included in the disposable --fast-paths add-on. Compare the real Web
-- copier with the engine's full traversal, then interrupt an open MEMFS ZIP.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local function upvalue(fn, key)
		for i = 1, 60 do
			local name, v = debug.getupvalue(fn, i)
			if name == key then return v end
			if not name then break end
		end
		error("Missing upvalue "..key)
	end
	assert(upvalue(class.cloneForSave, "browserClone"))
	local recurse = upvalue(class.cloneForSave, "clonerecursfull")
	local function reference(value) return recurse({}, value, true, true) end
	local bind = core.browser.bindSaveClone
	local builtin = {next, type, getmetatable, setmetatable}
	for i = 1, #builtin do
		local args = {unpack(builtin)}
		args[i] = function() end
		assert(not bind(unpack(args)))
	end

	local function fixture(clone)
		local redirects, calls = 0, {}
		local mt = {__index=function(_, k)
			calls[#calls+1] = k
			if k == "__CLASSNAME" then return "fake" end
			if k == "__SAVEINSTEAD" then redirects = redirects + 1; return calls.target end
		end}
		local key, target = {}, {__ATOMIC=true}
		calls.target = target
		local a, b = setmetatable({}, mt), setmetatable({}, mt)
		local threads = {}
		local obj = {a, b, target, key, {[key]=a}, {__threads=threads}, {__threads=target}}
		key.owner, target.back = obj, obj
		obj.self, obj[obj] = obj, target
		obj[false], obj[0], obj["__threads\0"] = false, true, {42}
		local copy, count = clone(obj)
		assert(copy ~= obj and copy.self == copy and copy[copy] == copy[3])
		assert(copy[1] == copy[2] and copy[1] == copy[3] and copy[1] ~= target and copy[1].back == copy)
		assert(copy[4] ~= key and copy[4].owner == copy and copy[5][copy[4]] == copy[1])
		assert(copy[6].__threads == threads and copy[7].__threads == copy[1])
		assert(copy[false] == false and copy[0] and copy["__threads\0"] ~= obj["__threads\0"])
		assert(count == 1 and redirects == 4)
		return table.concat(calls, ",")
	end
	assert(fixture(reference) == fixture(class.cloneForSave))
	local visible = {}
	local protected = setmetatable({}, {__metatable=visible})
	assert(getmetatable(class.cloneForSave(protected)) == visible)
	assert(not pcall(class.cloneForSave, setmetatable({}, {__metatable=false})))
	local deep = {__CLASSNAME="test"}
	local cursor = deep
	for i = 1, 160 do cursor[1] = {__ATOMIC=true}; cursor = cursor[1] end
	cursor.back = deep
	local copied, count = class.cloneForSave(deep)
	assert(count == 161)
	cursor = copied
	for i = 1, 160 do cursor = cursor[1] end
	assert(cursor.back == copied)

	local list = {{__ATOMIC=true}}
	local zone, level = {npc_list=list}, {entities_list=list}
	local root = {zone=zone, level=level, other=list, cloneForSave=class.cloneForSave}
	local function safe(o) return not o.custom end
	local slim, n = class.cloneForZoneSave(root, zone, safe, level)
	assert(slim and n == 1 and not slim.zone.npc_list and not slim.level.entities_list)
	assert(slim.other ~= list and slim.other[1] ~= list[1])
	local cached = {entities_list=list, perm_entities_list=list}
	root.floors = {cached, {entities_list=list}}
	local multi = assert(class.cloneForZoneSave(root, zone, safe, level, true, {[cached]=true}))
	assert(not multi.level.entities_list and not multi.floors[1].entities_list)
	assert(multi.floors[1].perm_entities_list == multi.other and multi.floors[2].entities_list == multi.other)
	assert(cached.entities_list == list and cached.perm_entities_list == list)
	root.floors = nil
	root.hidden = {__threads={}}
	assert(not class.cloneForZoneSave(root, zone, safe, level))
	root.hidden = {custom=true}
	assert(not class.cloneForZoneSave(root, zone, safe, level))

	-- Use the pipe's plain-table shortcut with sparse, zero-based and
	-- mixed keys. Pre-sizing must not change the legacy Lua array border.
	local function standard(t) return rawget(t, "__CLASSNAME") == nil end
	root.hidden = {__CLASSNAME=false}
	assert(not class.cloneForZoneSave(root, zone, standard, level, true))
	root.hidden = {}
	for mask = 1, 255 do
		local t = {[0]=false, marker=42}
		for i = 1, 8 do if math.floor(mask/2^(i-1))%2 == 1 then t[i] = i end end
		root.hidden[mask] = t
	end
	local original = reference(root)
	local compact = assert(class.cloneForZoneSave(root, zone, standard, level, true))
	for i, t in ipairs(compact.hidden) do
		assert(t ~= root.hidden[i] and #t == #original.hidden[i] and t[0] == false and t.marker == 42)
		for j = 1, 8 do assert(t[j] == original.hidden[i][j]) end
	end

	local serial = core.serial
	local path = "/save/qa-pipe.teag"
	local tmp = path..".tmp"
	assert(not fs.exists(path) and not fs.exists(tmp))
	fs.mkdir("/save")
	-- Force a frame break during log assembly, then verify the precise
	-- bytes including holes, tabs, empty lines and embedded NULs.
	local logPath = "/save/qa-pipe.log"
	assert(not fs.exists(logPath))
	local writer = require "engine.Savefile"
	local budget = writer.browserSaveBudgetMs
	local env = getfenv(budget)
	local oldGame = rawget(env, "game")
	local fake = {paused=true, player={}}
	env.game = fake
	assert(budget() == 6)
	for _, field in ipairs{"running", "resting"} do
		fake.player[field] = {}
		assert(budget() == 2)
		fake.player[field] = nil
	end
	for _, field in ipairs{"_tick_time_sliced", "_tick_slice_state"} do
		fake[field] = true
		assert(budget() == 2)
		fake[field] = nil
	end
	fake.paused = false
	assert(budget() == 2)
	fake.creating_player = true
	assert(budget() == 4)
	env.game = oldGame
	local writeLog = upvalue(writer.saveGame, "writeBrowserLog")
	local log, expected = {}, {}
	for i = 1, 321 do
		log[i] = i%2 == 1 and {[1]="a\0b",[3]="c\td"} or {}
		expected[i] = i%2 == 1 and "a\0b\tnil\tc\td\n" or "nil\n"
	end
	local thread = coroutine.create(writeLog)
	local time, clock, resumes = 0, core.game.getTime, 0
	core.game.getTime = function() time = time+5; return time end
	repeat
		assert(not fs.exists(logPath))
		assert(coroutine.resume(thread, logPath, log))
		resumes = resumes+1
	until coroutine.status(thread) == "dead"
	core.game.getTime = clock
	assert(resumes == 6)
	local logFile = assert(fs.open(logPath, "r"))
	assert(logFile:read(65536) == table.concat(expected))
	logFile:close()
	fs.delete(logPath)
	local function queue(members)
		local token = serial.beginArchive()
		local entry
		local function name() return entry end
		local function add() error("unexpected nested object") end
		local writer = serial.new(tmp, name, add)
		local data = {text=("archive payload"):rep(64)}
		for i = 1, members do
			entry = i == 1 and "main" or "member-"..i
			data.value = i
			assert(writer:toZip(data))
		end
		serial.endArchive()
		return token
	end
	local function contents()
		local f = assert(fs.open(path, "r"))
		local bytes = f:read(1024*1024)
		f:close()
		assert(bytes and bytes:sub(1, 2) == "PK")
		return bytes
	end
	local function completed(expect)
		local file, ok = serial.popSaveReturn()
		assert(file == path and ok == expect and not fs.exists(tmp))
		assert(not serial.popSaveReturn())
	end
	queue(1)
	serial.threadSave()
	completed(true)
	local old = contents()
	local token = queue(1200)
	serial.threadSave(true)
	assert(not serial.popSaveReturn(6) and contents() == old)
	assert(not serial.abortSave(tmp, token+1))
	assert(serial.abortSave(tmp, token))
	completed(false)
	assert(contents() == old)
	queue(1200)
	serial.threadSave(true)
	assert(not serial.popSaveReturn(0))
	assert(serial.waitSaveReturn(1))
	completed(true)
	assert(#contents() > #old)
	fs.delete(path)
	print("QA hook save snapshot PASS")
end)
