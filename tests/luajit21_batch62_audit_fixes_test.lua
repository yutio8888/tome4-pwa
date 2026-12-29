-- Batch 62 / 62r regression tests:
-- Exercises REAL production Lua code for serialization, clone/load lifecycle,
-- SavefilePipe failure handling, Module save preservation, Particles cloning,
-- strict weak ordering (including equivalence transitivity), pairs() safety,
-- and hash-order determinism.

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("  PASS: " .. name)
	else
		failed = failed + 1
		print("  FAIL: " .. name .. "\n    " .. tostring(err))
	end
end

local function assert_eq(a, b, msg)
	if a ~= b then
		error((msg or "assert_eq") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
	end
end

local function assert_true(v, msg)
	if not v then
		error((msg or "assert_true") .. ": expected truthy, got " .. tostring(v), 2)
	end
end

-- Check ALL strict weak ordering axioms:
-- irreflexivity, asymmetry, transitivity, AND transitivity of incomparability (equivalence).
local function assert_strict_weak_order(items, cmp, label)
	local function equiv(x, y)
		return (not cmp(x, y)) and (not cmp(y, x))
	end
	for i = 1, #items do
		assert_eq(cmp(items[i], items[i]), false, label .. ": irreflexivity failed at " .. i)
		for j = 1, #items do
			if cmp(items[i], items[j]) then
				assert_eq(cmp(items[j], items[i]), false, label .. ": asymmetry failed for (" .. i .. "," .. j .. ")")
			end
		end
	end
	for i = 1, #items do
		for j = 1, #items do
			for k = 1, #items do
				if cmp(items[i], items[j]) and cmp(items[j], items[k]) then
					assert_eq(cmp(items[i], items[k]), true,
						label .. ": transitivity failed for (" .. i .. "," .. j .. "," .. k .. ")")
				end
				if equiv(items[i], items[j]) and equiv(items[j], items[k]) then
					assert_eq(equiv(items[i], items[k]), true,
						label .. ": equivalence transitivity failed for (" .. i .. "," .. j .. "," .. k .. ")")
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Minimal engine stubs
--------------------------------------------------------------------------------
_G._t = function(s) return s end
_G.config = { settings = { tome = {} } }
_G.util = {
	steamCanCloud = function() return false end,
	send_error_backtrace = function() end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	bound = function(v, lo, hi) if v < lo then return lo elseif v > hi then return hi else return v end end,
}

local serial_new_mode = "tozip_fail"
_G.core = {
	serial = {
		checkFormat = function() return true end,
		new = function()
			if serial_new_mode == "new_fail" then
				error("simulated serial.new failure")
			end
			return {
				toZip = function() error("simulated toZip failure") end,
			}
		end,
	},
	wait = { manualTick = function() end, enableManualTick = function() end },
	display = { forceRedraw = function() end },
	game = { getTime = function() return 0 end },
}
_G.fs = {
	open = function(path)
		if path == "/tmp/loadsave/bad_obj" then
			local done = false
			return {
				read = function()
					if done then return nil end
					done = true
					return "d={}\nsetLoaded('bad_obj', d)\nerror('corrupt chunk')\nreturn d"
				end,
				close = function() end,
			}
		elseif path == "/tmp/loadsave/read_err_obj" then
			return {
				read = function() return nil, "disk I/O error" end,
				close = function() end,
			}
		end
		return nil
	end,
}

package.preload["engine.ui.Dialog"] = function() return {} end

require("engine.class")
local Savefile = require("engine.Savefile")

print("Running Batch 62/62r production-code regression tests...")

--------------------------------------------------------------------------------
-- 1. class.lua: false key, __SAVEINSTEAD, save() mt restore (new & toZip), DFS post-order cloneReloaded
--------------------------------------------------------------------------------
test("cloneFull/cloneForSave preserves boolean false key and shared __SAVEINSTEAD clones without live leak", function()
	local target = { __CLASSNAME = "test.Target", val = 77 }
	local proxy1 = { __CLASSNAME = "test.Proxy", __SAVEINSTEAD = target }
	local proxy2 = { __CLASSNAME = "test.Proxy", __SAVEINSTEAD = target }
	local root = setmetatable({
		__CLASSNAME = "test.Root",
		[false] = "false_val",
		[true] = "true_val",
		after = "kept",
		a = proxy1,
		b = proxy2,
	}, { __index = class })

	local c_full = root:cloneFull()
	assert_eq(c_full[false], "false_val", "cloneFull preserves [false] key")
	assert_eq(c_full[true], "true_val", "cloneFull preserves [true] key")
	assert_eq(c_full.after, "kept", "cloneFull preserves keys after false")

	local c_save, nb = root:cloneForSave()
	assert_eq(c_save[false], "false_val", "cloneForSave preserves [false] key")
	assert_eq(c_save.a, c_save.b, "shared __SAVEINSTEAD proxies point to same cloned table")
	assert_true(c_save.a ~= target, "cloned __SAVEINSTEAD is NOT live target")
	assert_eq(c_save.a.val, 77, "cloned __SAVEINSTEAD copied fields")
	assert_eq(nb, 2, "object count nb counts Root + Target once")

	local c_cust = root:cloneCustom({
		[false] = false,
		after = { k = "renamed", v = "override" },
	})
	assert_eq(c_cust[false], nil, "cloneCustom skipped [false] via alt=false")
	assert_eq(c_cust.renamed, "override", "cloneCustom applied key+val substitution")
end)

test("class:cloneReloaded() uses true DFS post-order so root always loads before children even with back-edges", function()
	local order = {}
	local ParentCls = {
		__CLASSNAME = "test.CRParent",
		loaded = function(self) order[#order + 1] = "parent:" .. self.id end,
	}
	local ChildCls = {
		__CLASSNAME = "test.CRChild",
		loaded = function(self) order[#order + 1] = "child:" .. self.id end,
	}
	local ObjCls = {
		__CLASSNAME = "test.CRObj",
		loadNoDelay = true,
		loaded = function(self)
			order[#order + 1] = "obj:" .. self.id
			if self.owner then self.owner.entities[self.id .. "_added"] = true end
		end,
	}
	package.preload["test.CRParent"] = function() return ParentCls end
	package.preload["test.CRChild"] = function() return ChildCls end
	package.preload["test.CRObj"] = function() return ObjCls end

	-- Test multiple key patterns to prove hash-order independence with child->parent back-edge
	for _, keyname in ipairs({ "a_child", "z_child", "m_child", "child_99" }) do
		order = {}
		local parent = setmetatable({ __CLASSNAME = "test.CRParent", id = "P", entities = {} }, { __index = class })
		local child = { __CLASSNAME = "test.CRChild", id = "C", back_to_parent = parent }
		local obj = { __CLASSNAME = "test.CRObj", id = "O", owner = parent }
		parent[keyname] = child
		parent.dup_child = child
		parent.entities[1] = obj

		parent:cloneReloaded()

		assert_eq(#order, 3, keyname .. ": each unique object loaded once")
		assert_eq(order[1], "obj:O", keyname .. ": loadNoDelay ran first")
		assert_eq(order[2], "parent:P", keyname .. ": root parent ALWAYS ran before child despite back-edge")
		assert_eq(order[3], "child:C", keyname .. ": child ran after parent")
	end
end)

test("class:save() restores metatable on both core.serial.new() error and s:toZip() error", function()
	local sf = Savefile.new("test_save_mt")
	sf.current_save_zip = "fake.zip"
	local mt = { __index = class, tag = "orig_mt" }
	local obj = setmetatable({ __CLASSNAME = "test.SaveErr" }, mt)

	serial_new_mode = "new_fail"
	local ok1, err1 = pcall(function() obj:save() end)
	assert_eq(ok1, false, "save() propagates serial.new error")
	assert_true(tostring(err1):find("simulated serial.new failure", 1, true) ~= nil, "serial.new error preserved")
	assert_eq(getmetatable(obj), mt, "metatable restored after serial.new error")

	serial_new_mode = "tozip_fail"
	local ok2, err2 = pcall(function() obj:save() end)
	assert_eq(ok2, false, "save() propagates toZip error")
	assert_true(tostring(err2):find("simulated toZip failure", 1, true) ~= nil, "toZip error preserved")
	assert_eq(getmetatable(obj), mt, "metatable restored after toZip error")
	sf:close()
end)

--------------------------------------------------------------------------------
-- 2. Savefile error cleanup, REAL Module.lua save preservation, REAL SavefilePipe retry/failure
--------------------------------------------------------------------------------
test("Savefile:loadReal() handles chunk error, missing file, and PhysFS read error cleanly", function()
	local sf = Savefile.new("test_err_cleanup")
	assert_eq(sf:loadReal("bad_obj"), nil, "chunk error returns nil")
	assert_eq(sf.loaded["bad_obj"], nil, "failed object cleared from self.loaded")
	assert_eq(sf.load_failed, true, "load_failed set on chunk error")

	sf.load_failed = false
	sf.last_load_error = nil
	assert_eq(sf:loadReal("nonexistent_obj"), nil, "missing file returns nil")
	assert_eq(sf.load_failed, true, "load_failed set on missing file")
	assert_true(sf.last_load_error:find("missing savefile object", 1, true) ~= nil, "missing file error recorded")

	sf.load_failed = false
	sf.last_load_error = nil
	assert_eq(sf:loadReal("read_err_obj"), nil, "read error returns nil")
	assert_eq(sf.load_failed, true, "load_failed set on PhysFS read error")
	assert_true(sf.last_load_error:find("disk I/O error", 1, true) ~= nil, "PhysFS read error recorded")

	-- Savefile:loadGame() returns nil when a child object is missing (self.load_failed == true)
	local sf_g = Savefile.new("test_loadgame_missing_child")
	local orig_open = _G.fs.open
	local orig_getRealPath = _G.fs.getRealPath
	local orig_mount = _G.fs.mount
	local orig_umount = _G.fs.umount
	local unmounted, popup_done = 0, 0
	package.loaded["engine.ui.Dialog"].simpleWaiter = function()
		return { done = function() popup_done = popup_done + 1 end }
	end
	package.preload["test.DummyGame"] = function() return { __CLASSNAME = "test.DummyGame" } end
	_G.fs.getRealPath = function() return "/fake/game.teag" end
	_G.fs.mount = function() end
	_G.fs.umount = function() unmounted = unmounted + 1 end
	_G.fs.open = function(path)
		if path == "/tmp/loadsave/main" then
			local done = false
			return {
				read = function()
					if done then return nil end
					done = true
					return "d={}\nsetLoaded('main', d)\nd.__CLASSNAME='test.DummyGame'\nd.child=loadObject('missing_child')\nreturn d"
				end,
				close = function() end,
			}
		end
		return nil
	end
	local lg, lg_err = sf_g:loadGame()
	assert_eq(lg, nil, "loadGame returns nil when child object is missing")
	assert_true(tostring(lg_err):find("missing savefile object", 1, true) ~= nil, "loadGame error mentions missing child")
	assert_eq(unmounted, 1, "loadGame unmounted archive on failure")
	assert_eq(popup_done, 1, "loadGame closed waiter popup on failure")
	_G.fs.open = orig_open
	_G.fs.getRealPath = orig_getRealPath
	_G.fs.mount = orig_mount
	_G.fs.umount = orig_umount
	sf_g:close()
	sf:close()
end)

test("Module.lua real load branch preserves save dir & aborts on load failure or incomplete dir, deletes only on new_game", function()
	local mod_f = assert(io.open("game/engines/default/engine/Module.lua", "r"))
	local mod_src = mod_f:read("*a")
	mod_f:close()
	local block = assert(mod_src:match("(\tlocal save = engine%.Savefile%.new%(_G%.game%.save_name%).-\n\tsave:close%(%))\n\tcore%.wait%.enableManualTick%(false%)"))
	local runner_src = "return function(new_game)\n" .. block .. "\n\t_G.game:prerun()\n\t_G.game:run()\n\treturn true\nend"

	local function run_module_branch(opts)
		local deleted, shown_menu, show_menu_arg, prerun_called, reboot_msg = 0, 0, nil, 0, nil
		local save_obj = {
			save_dir = "/save/hero/",
			last_load_error = opts.load_err,
			check = function() return opts.has_game_teag end,
			loadGame = function() return opts.loaded_game, function() end end,
			delete = function() deleted = deleted + 1 end,
			close = function() end,
		}
		local env = {
			_G = {
				game = {
					save_name = "hero",
					prerun = function() prerun_called = prerun_called + 1 end,
					run = function() end,
				},
			},
			engine = { Savefile = { new = function() return save_obj end } },
			core = {
				wait = { enableManualTick = function() end },
				game = { setRebootMessage = function(m) reboot_msg = m end },
			},
			util = { showMainMenu = function(no_reboot) shown_menu = shown_menu + 1; show_menu_arg = no_reboot end },
			fs = { list = function() return opts.dir_files or {} end },
			print = function() end,
			tostring = tostring,
			type = type,
		}
		local fn = assert(loadstring(runner_src, "Module_load_branch"))
		setfenv(fn, env)
		local ok = fn()(opts.new_game)
		return ok, deleted, shown_menu, show_menu_arg, prerun_called, reboot_msg
	end

	-- Case A: Existing save fails loadGame() -> NO delete, NO prerun, aborts via showMainMenu(false)
	local okA, delA, menuA, argA, preA, msgA = run_module_branch({ new_game = false, has_game_teag = true, loaded_game = nil, load_err = "bad format" })
	assert_eq(okA, false, "Case A aborts")
	assert_eq(delA, 0, "Case A does NOT delete existing save")
	assert_eq(menuA, 1, "Case A returns to main menu")
	assert_eq(argA, false, "Case A calls util.showMainMenu(false) to reboot cleanly")
	assert_eq(preA, 0, "Case A does NOT call game:prerun()")
	assert_true(msgA and msgA:find("preserved", 1, true) ~= nil, "Case A sets reboot message")

	-- Case B: Missing game.teag but leftover files in save_dir -> NO delete, NO prerun, aborts via showMainMenu(false)
	local okB, delB, menuB, argB, preB = run_module_branch({ new_game = false, has_game_teag = false, dir_files = { "game.teag.tmp", "level-1.teal" } })
	assert_eq(okB, false, "Case B aborts")
	assert_eq(delB, 0, "Case B does NOT delete leftover files")
	assert_eq(menuB, 1, "Case B returns to main menu")
	assert_eq(argB, false, "Case B calls util.showMainMenu(false) to reboot cleanly")
	assert_eq(preB, 0, "Case B does NOT call game:prerun()")

	-- Case C: Explicit new_game = true -> DOES delete and proceeds
	local okC, delC, menuC, _, preC = run_module_branch({ new_game = true, has_game_teag = true })
	assert_eq(okC, true, "Case C proceeds")
	assert_eq(delC, 1, "Case C deletes on explicit new_game")
	assert_eq(menuC, 0, "Case C does not abort")
	assert_eq(preC, 1, "Case C runs prerun")
end)

test("SavefilePipe drains full multi-archive batch before retrying, skips on_done & Saving done on final failure", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local events = {}
	local pops = {
		{ "/save/hero/game.teag", false },
		{ "/save/hero/level.teal", true },
		{ "/save/hero/game.teag", false },
	}
	local pop_i = 0
	local on_end_game, on_end_level, on_done_called = 0, 0, 0
	local logged = {}
	local FakeSavefile = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveLevel = function() return "level.teal" end,
		new = function(_, name)
			local z = "/save/hero/game.teag.tmp"
			return {
				current_save_zip = z,
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp"; events[#events + 1] = "save_game" end,
				saveLevel = function(self) self.current_save_zip = "/save/hero/level.teal.tmp"; events[#events + 1] = "save_level" end,
				close = function() end,
			}
		end,
	}
	package.preload["test.FakeSavefilePipeSF"] = function() return FakeSavefile end
	package.loaded["test.FakeSavefilePipeSF"] = FakeSavefile

	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe

	_G.config.settings.background_saves = true
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.core.serial = {
		checkFormat = function() return true end,
		popSaveReturn = function()
			pop_i = pop_i + 1
			local e = pops[pop_i]
			if not e then return nil end
			events[#events + 1] = "pop:" .. e[1] .. ":" .. tostring(e[2])
			return e[1], e[2]
		end,
		threadSave = function() events[#events + 1] = "threadSave" end,
	}
	_G.game = {
		log = function(s) logged[#logged + 1] = s end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end

	SavefilePipe.current = nil
	local pipe = SavefilePipe.new("test.FakeSavefilePipeSF", 6)
	_G.savefile_pipe = pipe
	local dummyObj = { cloneForSave = function(s) return {}, 1 end }
	pipe:push("hero", "game", dummyObj, "test.FakeSavefilePipeSF", function() on_end_game = on_end_game + 1 end)
	pipe:push("hero", "level", dummyObj, "test.FakeSavefilePipeSF", function() on_end_level = on_end_level + 1 end)
	pipe:pushGeneric("post_batch", function() on_done_called = on_done_called + 1 end)

	local ok_wait, err_wait = pipe:forceWait()
	assert_eq(ok_wait, false, "forceWait returns false on permanent failure")
	assert_true(err_wait ~= nil, "forceWait returns error string on permanent failure")

	-- Verify batch isolation: level popped BEFORE game retry save started!
	local idx_pop_lvl, idx_second_save_game = nil, nil
	local save_game_seen = 0
	for i, ev in ipairs(events) do
		if ev == "pop:/save/hero/level.teal:true" then idx_pop_lvl = i end
		if ev == "save_game" then
			save_game_seen = save_game_seen + 1
			if save_game_seen == 2 then idx_second_save_game = i end
		end
	end
	assert_true(idx_pop_lvl ~= nil and idx_second_save_game ~= nil and idx_pop_lvl < idx_second_save_game,
		"level archive drained before game retry started")
	assert_eq(on_end_level, 1, "succeeded level ran on_end")
	assert_eq(on_end_game, 0, "failed game skipped on_end")
	assert_eq(on_done_called, 1, "external on_done callback still runs even when an archive fails (T3)")
	for i = 1, #logged do
		assert_true(logged[i] ~= "Saving done.", "must not log 'Saving done.' when any save failed")
	end

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

test("Batch 62r3 S1/S2/S3: retry yield blocks forceWait, MD5 runs once on retry success, failed save cancels onExit/onQuit", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.game = {
		log = function() end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}

	-- S1 + S3: archive fails attempt #1, yields mid-retry serialization when #pipe==0 and waiton is empty,
	-- forceWait() MUST still block until retry finishes, and MD5 generic runs ONCE!
	local md5_runs = 0
	local retry_yielded = false
	local retry_completed = false
	local save_attempt = 0
	local pops = {
		{ "/save/hero/game.teag", false },
		{ "/save/hero/game.teag", true },
	}
	local pop_i = 0
	local thread_saves = 0
	local YieldingSF = {
		nameSaveGame = function() return "game.teag" end,
		new = function()
			return {
				current_save_zip = "/save/hero/game.teag.tmp",
				checkValidity = function() return true end,
				saveGame = function(self)
					save_attempt = save_attempt + 1
					if save_attempt == 2 then
						retry_yielded = true
						coroutine.yield() -- yield while #pipe==0 and waiton is empty!
						retry_completed = true
					end
					_G.savefile_pipe:pushGeneric("saveGame_md5", function() md5_runs = md5_runs + 1 end)
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.YieldingSF"] = YieldingSF
	_G.config.settings.background_saves = true
	_G.core.serial = {
		checkFormat = function() return true end,
		popSaveReturn = function()
			pop_i = pop_i + 1
			local e = pops[pop_i]
			if not e then return nil end
			return e[1], e[2]
		end,
		threadSave = function() thread_saves = thread_saves + 1 end,
	}
	SavefilePipe.current = nil
	local pipe = SavefilePipe.new("test.YieldingSF", 6)
	_G.savefile_pipe = pipe
	local dummyObj = { cloneForSave = function() return {}, 1 end }
	pipe:push("hero", "game", dummyObj, "test.YieldingSF")

	-- Resume until it yields inside retry serialization (where #pipe==0 and next(waiton)==nil)
	local steps = 0
	while not retry_yielded and steps < 20 do
		steps = steps + 1
		local ok, err = coroutine.resume(pipe.co)
		assert_true(ok, "resume before retry yield succeeded: " .. tostring(err))
	end
	assert_eq(retry_yielded, true, "yielded inside retry serialization")
	assert_eq(#pipe.pipe, 0, "#pipe == 0 during retry yield")
	assert_eq(next(pipe.waiton), nil, "waiton empty during retry yield")
	assert_eq(retry_completed, false, "retry not yet finished before forceWait")

	-- Now forceWait() MUST block until retry finishes and second threadSave() completes!
	local ok_w, err_w = pipe:forceWait()
	assert_eq(ok_w, true, "forceWait succeeded after retry")
	assert_eq(err_w, nil, "no error after successful retry")
	assert_eq(retry_completed, true, "forceWait blocked until retry serialization finished")
	assert_eq(thread_saves, 2, "threadSave called twice (initial + retry)")
	assert_eq(md5_runs, 1, "S3: pushGeneric MD5 ran EXACTLY once (not twice!)")

	-- S3 permanent failure: MD5 runs 0 times
	md5_runs = 0
	save_attempt = 0
	pop_i = 0
	pops = { { "/save/hero/game.teag", false }, { "/save/hero/game.teag", false } }
	SavefilePipe.current = nil
	local pipe_fail = SavefilePipe.new("test.YieldingSF", 6)
	_G.savefile_pipe = pipe_fail
	pipe_fail:push("hero", "game", dummyObj, "test.YieldingSF")
	local ok_f = pipe_fail:forceWait()
	assert_eq(ok_f, false, "permanent retry failure returns false")
	assert_eq(md5_runs, 0, "S3: MD5 runs 0 times on permanent failure")

	-- S2: Real mod.class.Game.onExit & onQuit with BOTH background_saves=true and background_saves=false
	local g_f = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local g_src = g_f:read("*a")
	g_f:close()
	local q_body = assert(g_src:match("(function _M:onQuit%(%).-\nend)\n\nfunction _M:onExit"))
	local e_body = assert(g_src:match("(function _M:onExit%(%).-\nend)\n\n%-%-"))

	for _, bg in ipairs({ true, false }) do
		_G.config.settings.background_saves = bg
		pop_i = 0
		save_attempt = 0
		pops = { { "/save/hero/game.teag", false }, { "/save/hero/game.teag", false } }
		SavefilePipe.current = nil
		local sp = SavefilePipe.new("test.YieldingSF", 6)
		_G.savefile_pipe = sp

		local popup_calls, show_menu_calls, base_exit_calls, music_stop_calls = 0, 0, 0, 0
		local audio_states = {}
		local pending_cb = nil
		local env = {
			_M = {},
			_t = function(s) return s end,
			xpcall = xpcall,
			pcall = pcall,
			error = error,
			debug = debug,
			config = { settings = { audio = { enable = true } } },
			core = { sound = { enable = function(v) audio_states[#audio_states + 1] = v end } },
			util = { showMainMenu = function() show_menu_calls = show_menu_calls + 1 end },
			savefile_pipe = sp,
			engine = { GameTurnBased = { onExit = function() base_exit_calls = base_exit_calls + 1 end } },
			Dialog = {
				yesnoPopup = function(_, _, _, cb) pending_cb = cb; return "dlg" end,
				simplePopup = function() popup_calls = popup_calls + 1 end,
			},
		}
		local qfn = assert(loadstring(q_body .. "\n" .. e_body, "Game_quit_exit"))
		setfenv(qfn, env)
		qfn()

		local mock_g = {
			player = { dead = false, runStop = function() end, restStop = function() end },
			hasDialogUp = function() return false end,
			saveGame = function() sp:push("hero", "game", dummyObj, "test.YieldingSF") end,
			playAndStopMusic = function() music_stop_calls = music_stop_calls + 1 end,
		}
		env._M.onExit(mock_g)
		assert_eq(mock_g.quit_dialog, "dlg", "quit_dialog set before confirmation")
		pending_cb(true)
		assert_eq(base_exit_calls, 0, "bg=" .. tostring(bg) .. ": onExit cancelled on failed save")
		assert_eq(music_stop_calls, 0, "bg=" .. tostring(bg) .. ": playAndStopMusic NOT called on failed save")
		assert_eq(mock_g.quit_dialog, nil, "bg=" .. tostring(bg) .. ": quit_dialog cleared on failed save")
		assert_eq(audio_states[#audio_states], true, "bg=" .. tostring(bg) .. ": audio restored on failed save")
		assert_eq(popup_calls, 1, "bg=" .. tostring(bg) .. ": failure popup shown on onExit")

		-- Now test onQuit with same failed save
		pop_i = 0
		save_attempt = 0
		pending_cb = nil
		env._M.onQuit(mock_g)
		assert_eq(mock_g.quit_dialog, "dlg", "onQuit quit_dialog set before confirmation")
		pending_cb(true)
		assert_eq(show_menu_calls, 0, "bg=" .. tostring(bg) .. ": onQuit cancelled showMainMenu on failed save")
		assert_eq(mock_g.quit_dialog, nil, "bg=" .. tostring(bg) .. ": quit_dialog cleared on onQuit failure")
		assert_eq(popup_calls, 2, "bg=" .. tostring(bg) .. ": failure popup shown on onQuit")
	end

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

--------------------------------------------------------------------------------
-- 3. REAL Particles:cloned() vs repeated Particles:loaded(), Object:loaded(), Game:loaded()
--------------------------------------------------------------------------------
test("Particles:loaded() is idempotent on same instance, while Particles:cloned() allocates a new independent emitter", function()
	local emitter_seq = 0
	local orig_particles = _G.core.particles
	local orig_loadImage = _G.core.display.loadImage
	local orig_exists = _G.fs.exists
	local orig_loadfile = _G.loadfile
	local orig_table_serialize = table.serialize

	_G.core.particles = {
		newEmitter = function()
			emitter_seq = emitter_seq + 1
			return { id = emitter_seq, die = function() end }
		end,
	}
	_G.core.display.loadImage = function() return { glTexture = function() return "tex" end } end
	_G.fs.exists = function() return true end
	_G.loadfile = function(path)
		if path == "/data/gfx/particles/test_fx.lua" then
			return function() return {}, {}, 1, "particle", false end
		end
		return orig_loadfile(path)
	end
	table.serialize = function() return "" end
	_G.engine = _G.engine or {}
	_G.engine.Map = { tile_w = 64, tile_h = 64 }

	local Particles = require("engine.Particles")
	local p = Particles.new("test_fx", 1, {})
	assert_eq(emitter_seq, 1, "Particles.new created emitter #1")
	local orig_ps = p.ps

	-- Repeated :loaded() on same instance with SAME tile size MUST be idempotent
	p:loaded()
	assert_eq(emitter_seq, 1, "second p:loaded() with same tile size did not create duplicate emitter")
	assert_eq(p.ps, orig_ps, "same emitter handle kept")

	-- Tile size change (Map:recreate()) MUST dieDisplay old emitter and create resized emitter
	local die_calls = 0
	orig_ps.die = function() die_calls = die_calls + 1 end
	_G.engine.Map.tile_w = 48
	_G.engine.Map.tile_h = 48
	p:loaded()
	assert_eq(die_calls, 1, "tile size change disposed old emitter")
	assert_eq(emitter_seq, 2, "tile size change created resized emitter #2")
	assert_true(p.ps ~= orig_ps, "resized emitter handle updated")

	-- Cloned particle system MUST create a new independent emitter
	local clone_p = setmetatable({ def = p.def, radius = p.radius, args = {}, ps = p.ps, _loaded_tile_w = 48, _loaded_tile_h = 48 }, { __index = Particles })
	clone_p:cloned()
	assert_eq(emitter_seq, 3, "clone:cloned() created new emitter #3")
	assert_true(clone_p.ps ~= p.ps, "clone has independent native emitter")

	_G.core.particles = orig_particles
	_G.core.display.loadImage = orig_loadImage
	_G.fs.exists = orig_exists
	_G.loadfile = orig_loadfile
	table.serialize = orig_table_serialize
end)

test("Object:loaded() defers game:addEntity into final _G.game via delayLoad", function()
	local EntityStub = { loaded = function() end }
	_G.engine = _G.engine or {}
	_G.engine.Entity = EntityStub
	package.preload["engine.Entity"] = function() return EntityStub end
	local Object = require("engine.Object")

	local temp_game = { added = {}, hasEntity = function(s, e) return s.added[e] == true end, addEntity = function(s, e) s.added[e] = true end }
	local real_game = { added = {}, hasEntity = function(s, e) return s.added[e] == true end, addEntity = function(s, e) s.added[e] = true end }
	_G.game = temp_game

	local sf = Savefile.new("test_obj_delay")
	local obj = setmetatable({ name = "sword" }, { __index = Object })
	sf._in_load_real = 1
	obj:loaded()
	sf._in_load_real = 0
	assert_eq(temp_game.added[obj], nil, "not added to temporary discarded game while isLoading()==true")

	_G.game = real_game
	for i = 1, #sf.delayLoad do sf.delayLoad[i]:loaded() end
	assert_eq(real_game.added[obj], true, "registered into final loaded _G.game")

	-- When current_save is a writer (isLoading() == false), Object:loaded() registers immediately
	local obj2 = setmetatable({ name = "shield" }, { __index = Object })
	obj2:loaded()
	assert_eq(real_game.added[obj2], true, "with writer savefile, Object:loaded() registers immediately")
	sf:close()
end)

test("Game:save() persists _is_chronoworld_snapshot, Game:loaded() pre-marks legacy _chronoworlds, and engine.Game:loaded() protects mouse:setCurrent()", function()
	local g_f = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local g_src = g_f:read("*a")
	g_f:close()
	local save_body = assert(g_src:match("(function _M:save%(%).-\nend)"))
	local saved_fields_arg = nil
	local senv = {
		_M = {},
		os = { time = function() return 100 end },
		class = { save = function(_, fields) saved_fields_arg = fields end },
	}
	local sfn = assert(loadstring(save_body, "Game_save"))
	setfenv(sfn, senv)
	sfn()
	senv._M.save({ real_starttime = 0, defaultSavedFields = function(_, t) return t end })
	assert_eq(saved_fields_arg._is_chronoworld_snapshot, true, "tome/class/Game:save() allow-lists _is_chronoworld_snapshot")

	local loaded_body = assert(g_src:match("(function _M:loaded%(%).-\nend)\n\nfunction _M:computeAttachementSpotsFromTable"))

	local viewer_calls, zone_setup_calls = 0, 0
	local old_game = { player = { faction = "old" } }
	local nested_cw = { player = { faction = "nested_cw" } }
	local legacy_cw = { player = { faction = "legacy_cw" }, _chronoworlds = { deep = nested_cw } }
	nested_cw._chronoworlds = { loop = legacy_cw } -- self-cycle to verify cycle safety (S5)
	local new_live_game = {
		player = { faction = "players" },
		_chronoworlds = { prev = legacy_cw },
		always_target = true,
		setupDisplayMode = function() end,
		onTickEnd = function() end,
	}
	local chrono_snap = {
		_is_chronoworld_snapshot = true,
		player = { faction = "chronoworld_old" },
		always_target = true,
		setupDisplayMode = function() end,
		onTickEnd = function() end,
	}
	local env = {
		_M = {},
		_G = { game = old_game },
		pairs = pairs, type = type,
		config = { settings = { tome = {} } },
		util = { isMobileUI = function() return false end },
		require = function() return { new = function() return {} end } end,
		engine = {
			GameTurnBased = { loaded = function() end },
			interface = { GameMusic = { loaded = function() end }, GameSound = { loaded = function() end } },
			KeyBind = { new = function() return {} end },
		},
		Zone = { setup = function() zone_setup_calls = zone_setup_calls + 1 end },
		Entity = {},
		Map = {
			setViewerActor = function() viewer_calls = viewer_calls + 1 end,
			setViewerFaction = function() viewer_calls = viewer_calls + 1 end,
		},
	}
	local fn = assert(loadstring(loaded_body, "Game_loaded"))
	setfenv(fn, env)
	fn()

	-- Chronomancy snapshot MUST NOT touch Map or Zone globals
	env._M.loaded(chrono_snap)
	assert_eq(viewer_calls, 0, "chronoworld snapshot skipped Map globals")
	assert_eq(zone_setup_calls, 0, "chronoworld snapshot skipped Zone globals")

	-- Normal loaded game initializes Map & Zone globals AND pre-marks legacy _chronoworlds entries
	env._M.loaded(new_live_game)
	assert_eq(viewer_calls, 2, "normal live game initialized Map viewer actor & faction")
	assert_eq(zone_setup_calls, 1, "normal live game initialized Zone:setup")
	assert_eq(legacy_cw._is_chronoworld_snapshot, true, "live Game:loaded() pre-marked legacy _chronoworlds entry")
	assert_eq(nested_cw._is_chronoworld_snapshot, true, "live Game:loaded() recursively marked nested _chronoworlds entry (S5)")

	-- REAL engine/Game.lua:loaded() skips mouse:setCurrent() when _is_chronoworld_snapshot == true
	local eg_f = assert(io.open("game/engines/default/engine/Game.lua", "r"))
	local eg_src = eg_f:read("*a")
	eg_f:close()
	local eg_body = assert(eg_src:match("(function _M:loaded%(%).-\nend)\n\n%-%-"))
	local mouse_set_calls = 0
	local egenv = {
		_M = {},
		core = { display = { size = function() return 800, 600, false end } },
		config = { settings = { gamma_correction = 100 } },
		engine = {
			Key = { current = {} },
			Mouse = { new = function() return { setCurrent = function() mouse_set_calls = mouse_set_calls + 1 end } end },
		},
	}
	local egfn = assert(loadstring(eg_body, "engine_Game_loaded"))
	setfenv(egfn, egenv)
	egfn()
	egenv._M.loaded({ _is_chronoworld_snapshot = true, setGamma = function() end })
	assert_eq(mouse_set_calls, 0, "engine.Game:loaded() skipped mouse:setCurrent() for chronoworld snapshot")
	egenv._M.loaded({ setGamma = function() end })
	assert_eq(mouse_set_calls, 1, "engine.Game:loaded() called mouse:setCurrent() for live game")
end)

--------------------------------------------------------------------------------
-- 4. REAL production table.sort comparators (all 5 files) + full strict weak order
--------------------------------------------------------------------------------
test("All 5 REAL production table.sort comparators satisfy full strict weak ordering (incl. equivalence transitivity)", function()
	-- 4a. REAL CharacterSheet.lua sort_tt
	local cs_f = assert(io.open("game/modules/tome/dialogs/CharacterSheet.lua", "r"))
	local cs_src = cs_f:read("*a")
	cs_f:close()
	local cs_body = assert(cs_src:match("%-%- Decide what sorting method to use\n(\t\t\tif self%.talent_sorting == 1 then.-end)\n\t\t\t%-%- Sort the talent type stuff"))
	local cs_fn = assert(loadstring("local sort_tt\n" .. cs_body .. "\nreturn sort_tt", "CharacterSheet_sort_tt"))
	local sort_rank = { "^technique/", "^spell/", "^cunning/" }
	local tt_items = {
		{ type_name = "technique/combat" },
		{ type_name = "technique/archery" },
		{ type_name = "technique/archery" },
		{ type_name = "spell/fire" },
		{ type_name = "spell/air" },
		{ type_name = "wild-gift/harmony" },
	}
	for _, mode in ipairs({ 1, 3 }) do
		setfenv(cs_fn, { self = { talent_sorting = mode }, sort_rank = sort_rank, ipairs = ipairs, _t = function(s) return s end })
		local sort_tt = cs_fn()
		assert_strict_weak_order(tt_items, sort_tt, "CharacterSheet.sort_tt(mode=" .. mode .. ")")
	end

	-- 4b. REAL Map.lua searchOrderSort
	local map_f = assert(io.open("game/engines/default/engine/Map.lua", "r"))
	local map_src = map_f:read("*a")
	map_f:close()
	local sos_body = assert(map_src:match("(searchOrderSort = function%(a, b%).-\nend)"))
	local menv = { ACTOR = 10, TERRAIN = 0, PROJECTILE = 500, TRAP = 100, OBJECT = 1000 }
	local mfn = assert(loadstring(sos_body, "searchOrderSort"))
	setfenv(mfn, menv)
	mfn()
	assert_strict_weak_order({ menv.OBJECT, menv.TRAP, menv.TERRAIN, menv.ACTOR, menv.PROJECTILE, menv.ACTOR }, menv.searchOrderSort, "Map.searchOrderSort")

	-- 4c. REAL DisplayResolution.lua comparator
	local dr_f = assert(io.open("game/engines/default/engine/dialogs/DisplayResolution.lua", "r"))
	local dr_src = dr_f:read("*a")
	dr_f:close()
	local dr_cmp_body = assert(dr_src:match("table%.sort%(l, (function%(a,b%).-\n\tend)%)"))
	local avail = {
		a = { 1280, 720, false },
		b = { 1280, 800, true },
		c = { 1920, 720, false },
		d = { 1280, 720, true },
		e = { 1280, 720, false },
	}
	local dr_fn = assert(loadstring("return " .. dr_cmp_body, "DisplayResolution_cmp"))
	setfenv(dr_fn, { game = { available_resolutions = avail } })
	assert_strict_weak_order({ "a", "b", "c", "d", "e" }, dr_fn(), "DisplayResolution")

	-- 4d. REAL HighScores.lua comparator
	local hs_f = assert(io.open("game/engines/default/engine/HighScores.lua", "r"))
	local hs_src = hs_f:read("*a")
	hs_f:close()
	local hs_cmp_body = assert(hs_src:match("table%.sort%(scores, (function%(a,b%).-end)%)"))
	local hs_fn = assert(loadstring("return " .. hs_cmp_body, "HighScores_cmp"))
	setfenv(hs_fn, { math = math })
	local hs_cmp = hs_fn()
	local scores = { { score = 100 }, { score = nil }, { score = 50 }, { score = nil }, { score = 0 }, { score = 50 } }
	assert_strict_weak_order(scores, hs_cmp, "HighScores")

	-- 4e. REAL utils.lua cmp_multitype + table.orderedPairs
	local u_f = assert(io.open("game/engines/default/engine/utils.lua", "r"))
	local u_src = u_f:read("*a")
	u_f:close()
	local cmp_body = assert(u_src:match("(local function cmp_multitype%(op1, op2%).-\nend\n\nfunction table%.orderedPairs%(t%).-\n\tend\nend)"))
	local uenv = { type = type, tostring = tostring, pairs = pairs, table = { sort = table.sort } }
	local ufn = assert(loadstring(cmp_body .. "\nreturn cmp_multitype, table.orderedPairs", "utils_cmp"))
	setfenv(ufn, uenv)
	local cmp_mt, orderedPairs = ufn()
	assert_strict_weak_order({ true, false, true, false, 1, 2, "a", "b" }, cmp_mt, "utils.cmp_multitype")
	local bt = { [true] = 1, [false] = 2, a = 3, [1] = 4 }
	local seen_b = {}
	for k in orderedPairs(bt) do seen_b[#seen_b + 1] = k end
	assert_eq(#seen_b, 4, "orderedPairs visits all 4 mixed-type keys")
end)

--------------------------------------------------------------------------------
-- 5. REAL ActorObjectUse (nested + error + nil cleanup), getPathString, horror on_die, Entity:resolve, GameState
--------------------------------------------------------------------------------
test("ActorObjectUse avoids self.talents mutation, handles nested same-ID error recovery, and clears empty override table", function()
	local ActorTalents = require("engine.interface.ActorTalents")
	package.preload["engine.interface.ActorInventory"] = function() return {} end
	local aou_chunk, aou_err = loadfile("game/modules/tome/class/interface/ActorObjectUse.lua")
	assert(aou_chunk, aou_err)
	aou_chunk("mod.class.interface.ActorObjectUse")
	local ActorObjectUse = _G.mod.class.interface.ActorObjectUse

	local actor = {
		talents = { T_OBJ_1 = 1, T_OBJ_2 = 1, T_NORMAL = 2 },
		talents_def = {
			T_FIREBALL = {
				id = "T_FIREBALL",
				outer_probe = function(self)
					assert_eq(rawget(self.talents, "T_FIREBALL"), nil, "self.talents untouched in outer")
					assert_eq(self:getTalentLevelRaw("T_FIREBALL"), 5, "outer sees level 5")
					local ok = pcall(function() self:callObjectTalent("T_OBJ_2", "inner_err") end)
					assert_eq(ok, false, "inner error propagated")
					assert_eq(self:getTalentLevelRaw("T_FIREBALL"), 5, "outer level 5 restored after inner error")
					return 5
				end,
				inner_err = function(self)
					assert_eq(self:getTalentLevelRaw("T_FIREBALL"), 9, "inner sees level 9")
					error("boom")
				end,
			},
		},
		object_talent_data = {
			T_OBJ_1 = { tid = "T_FIREBALL", talent_level = 5 },
			T_OBJ_2 = { tid = "T_FIREBALL", talent_level = 9 },
		},
		getTalentFromId = function(self, id) return self.talents_def[id] end,
		getTalentLevelRaw = ActorTalents.getTalentLevelRaw,
		callObjectTalent = ActorObjectUse.callObjectTalent,
	}

	local visited = 0
	for tid in pairs(actor.talents) do
		visited = visited + 1
		if tid == "T_OBJ_1" then
			assert_eq(actor:callObjectTalent("T_OBJ_1", "outer_probe"), 5, "outer_probe returned 5")
		end
	end
	assert_eq(visited, 3, "all 3 talents visited cleanly")
	assert_eq(actor:getTalentLevelRaw("T_FIREBALL"), 0, "override restored to 0")
	assert_eq(actor._object_talent_levels, nil, "empty _object_talent_levels cleaned up to nil")
end)

test("Actor:getPathString() is deterministic regardless of can_pass insertion order", function()
	local a_f = assert(io.open("game/modules/tome/class/Actor.lua", "r"))
	local a_src = a_f:read("*a")
	a_f:close()
	local gps_body = assert(a_src:match("(function _M:getPathString%(%).-\nend)"))
	local env = { _M = {}, pairs = pairs, table = table }
	local fn = assert(loadstring(gps_body, "getPathString"))
	setfenv(fn, env)
	fn()

	local a1 = { open_door = true, can_pass = { pass_wall = 1, pass_tree = 2, pass_water = 3 } }
	local a2 = { open_door = true, can_pass = { pass_water = 3, pass_wall = 1, pass_tree = 2 } }
	assert_eq(env._M.getPathString(a1), env._M.getPathString(a2), "identical path string")
	assert_eq(env._M.getPathString(a1), "return {open_door=true,can_pass={pass_tree=2,pass_wall=1,pass_water=3,}}", "alphabetical key order")
end)

test("Headless Horror real eye on_die removes exact _eye_damtype even when resists.all & debuffs exist", function()
	local h_f = assert(io.open("game/modules/tome/data/general/npcs/horror.lua", "r"))
	local h_src = h_f:read("*a")
	h_f:close()
	local eye_block = assert(h_src:match('define_as = "BASE_NPC_ELDRICTH_EYE".-(on_die = function%(self, src%).-\n\tend,)'))
	local fn = assert(loadstring("return { " .. eye_block .. " }", "horror_eye_on_die"))
	setfenv(fn, { pairs = pairs, next = next })
	local eye_on_die = fn().on_die

	local summoner = {
		is_headless_horror = true,
		resists = { all = 90, FIRE = 100, COLD = 100 },
		eyes = {},
	}
	local eye = {
		dead = true,
		summoner = summoner,
		_eye_damtype = "FIRE",
		-- Simulate debuffs/resists.all appearing first in eye.resists hash table
		resists = { all = -20, DARKNESS = -10, FIRE = 100 },
		logCombat = function() end,
	}
	local live_eye = { dead = false }
	summoner.eyes[eye] = true
	summoner.eyes[live_eye] = true

	eye_on_die(eye, {})
	assert_eq(summoner.resists.FIRE, nil, "exact _eye_damtype FIRE removed")
	assert_eq(summoner.resists.COLD, 100, "other eye resist COLD untouched")
	assert_eq(summoner.resists.all, 60, "resists.all decremented by 30 (never wiped)")
end)

test("Entity:resolve() runs sparse integer __resolve_instant and pass-2 keys in ascending order; GameState upgrades boss equip after b[1]=nil", function()
	local log = {}
	local e_f = assert(io.open("game/engines/default/engine/Entity.lua", "r"))
	local e_src = e_f:read("*a")
	e_f:close()
	local res_body = assert(e_src:match("(function _M:resolve%(t, last, on_entity, key_chain%).-\n\tif on_entity then return end)")) .. "\nend"
	local env = {
		_M = {},
		pairs = pairs, type = type, math = math, table = table, error = error, tostring = tostring,
		resolvers = {
			calc = {
				inst = function(e) log[#log + 1] = "inst:" .. e.tag; return e.tag end,
				step = function(e) log[#log + 1] = "step:" .. e.tag; return nil end,
			},
		},
	}
	local fn = assert(loadstring(res_body, "Entity_resolve"))
	setfenv(fn, env)
	fn()

	local ent = {
		[5] = { __resolver = "inst", __resolve_last = true, __resolve_instant = true, tag = "inst_5" },
		[2] = { __resolver = "inst", __resolve_last = true, __resolve_instant = true, tag = "inst_2" },
		[4] = { __resolver = "step", __resolve_last = true, tag = "attachtinker_4" },
		[3] = { __resolver = "step", __resolve_last = true, tag = "equip_3" },
	}
	env._M.resolve(ent, ent, true)
	assert_eq(log[1], "inst:inst_2", "integer __resolve_instant [2] ran before [5]")
	assert_eq(log[2], "inst:inst_5", "integer __resolve_instant [5] ran before non-instant")
	assert_eq(log[3], "step:equip_3", "integer key [3] ran before [4]")
	assert_eq(log[4], "step:attachtinker_4", "integer key [4] ran last")

	-- REAL GameState.lua boss equip upgrade loop with sparse b[1] == nil
	local gs_f = assert(io.open("game/modules/tome/class/GameState.lua", "r"))
	local gs_src = gs_f:read("*a")
	gs_f:close()
	local gs_loop = assert(gs_src:match("(\tlocal b_int_keys = {}.-\t\t\tend\n\t\tend\n\tend)"))
	local gs_fn = assert(loadstring("return function(b, data)\n" .. gs_loop .. "\nend", "GameState_boss_equip"))
	setfenv(gs_fn, { pairs = pairs, ipairs = ipairs, type = type, math = math, table = table })
	local boss = {
		[1] = nil, -- cleared by pass-1 resolver!
		[3] = { __resolver = "equip", { id = true, { name = "iron sword", id = true, ego_chance = 10 } } },
	}
	gs_fn()(boss, { loot_quality = "boss" })
	assert_eq(boss[3][1].id, nil, "boss equip resolver found despite b[1]==nil")
	assert_eq(boss[3][1][1].tome_drops, "boss", "boss equip item upgraded to boss quality")
	assert_eq(boss[3][1][1].force_drop, true, "boss equip item force_drop enabled")
end)

--------------------------------------------------------------------------------
-- 6. Batch 62r4 regression tests (T1..T8, Major-1..3)
--------------------------------------------------------------------------------
test("Batch 62r4 T1/T4: multi-archive game-fail + world-succeed cancels onExit/onQuit; onQuit exception clears quit_dialog", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.game = {
		log = function() end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}

	local g_f = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local g_src = g_f:read("*a")
	g_f:close()
	local q_body = assert(g_src:match("(function _M:onQuit%(%).-\nend)\n\nfunction _M:onExit"))
	local e_body = assert(g_src:match("(function _M:onExit%(%).-\nend)\n\n%-%-"))

	local pops, pop_i = {}, 0
	local MultiSF = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveWorld = function() return "world.teaw" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp" end,
				saveWorld = function(self) self.current_save_zip = "/save/world.teaw.tmp" end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.MultiSF62r4"] = MultiSF
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function() return true end,
		popSaveReturn = function()
			pop_i = pop_i + 1
			local e = pops[pop_i]
			if not e then return nil end
			return e[1], e[2]
		end,
		threadSave = function() end,
	}

	-- Test BOTH background_saves=false (sync drain after game, then world succeeds!)
	-- AND background_saves=true with max_before_wait=1 (forced drain between game and world)
	for _, cfg_case in ipairs({ { bg = false, max_w = 6 }, { bg = true, max_w = 1 }, { bg = true, max_w = 6 } }) do
		_G.config.settings.background_saves = cfg_case.bg
		SavefilePipe.current = nil
		local sp = SavefilePipe.new("test.MultiSF62r4", cfg_case.max_w)
		_G.savefile_pipe = sp
		local dummyObj = { cloneForSave = function() return {}, 1 end }

		local popup_calls, show_menu_calls, base_exit_calls, music_stop_calls = 0, 0, 0, 0
		local audio_states = {}
		local pending_cb = nil
		local env = {
			_M = {},
			_t = function(s) return s end,
			xpcall = xpcall, pcall = pcall, error = error, debug = debug,
			config = { settings = { audio = { enable = true } } },
			core = { sound = { enable = function(v) audio_states[#audio_states + 1] = v end } },
			util = { showMainMenu = function() show_menu_calls = show_menu_calls + 1 end },
			savefile_pipe = sp,
			engine = { GameTurnBased = { onExit = function() base_exit_calls = base_exit_calls + 1 end } },
			Dialog = {
				yesnoPopup = function(_, _, _, cb) pending_cb = cb; return "dlg" end,
				simplePopup = function() popup_calls = popup_calls + 1 end,
			},
		}
		local qfn = assert(loadstring(q_body .. "\n" .. e_body, "Game_quit_exit_62r4"))
		setfenv(qfn, env)
		qfn()

		local mock_g = {
			player = { dead = false, runStop = function() end, restStop = function() end },
			hasDialogUp = function() return false end,
			saveGame = function()
				sp:push("hero", "game", dummyObj, "test.MultiSF62r4")
				sp:push("world", "world", dummyObj, "test.MultiSF62r4")
			end,
			playAndStopMusic = function() music_stop_calls = music_stop_calls + 1 end,
		}

		-- onExit: game fails both attempts, world succeeds!
		pop_i = 0
		if cfg_case.bg and cfg_case.max_w > 1 then
			pops = {
				{ "/save/hero/game.teag", false },
				{ "/save/world.teaw", true },
				{ "/save/hero/game.teag", false },
			}
		else
			pops = {
				{ "/save/hero/game.teag", false },
				{ "/save/hero/game.teag", false },
				{ "/save/world.teaw", true },
			}
		end
		env._M.onExit(mock_g)
		pending_cb(true)
		assert_eq(base_exit_calls, 0, "T1 onExit cancelled despite later world success (bg=" .. tostring(cfg_case.bg) .. ",max=" .. cfg_case.max_w .. ")")
		assert_eq(music_stop_calls, 0, "T1 playAndStopMusic skipped")
		assert_eq(mock_g.quit_dialog, nil, "T1 quit_dialog cleared on onExit failure")
		assert_eq(audio_states[#audio_states], true, "T1 audio restored")
		assert_eq(popup_calls, 1, "T1 failure popup shown on onExit")

		-- onQuit: same multi-archive game-fail + world-succeed
		pop_i = 0
		pending_cb = nil
		env._M.onQuit(mock_g)
		pending_cb(true)
		assert_eq(show_menu_calls, 0, "T1 onQuit cancelled despite later world success")
		assert_eq(mock_g.quit_dialog, nil, "T1 quit_dialog cleared on onQuit failure")
		assert_eq(popup_calls, 2, "T1 failure popup shown on onQuit")
	end

	-- T4: onQuit exception clears quit_dialog before rethrowing
	local pending_cb = nil
	local env_err = {
		_M = {},
		_t = function(s) return s end,
		xpcall = xpcall, pcall = pcall, error = error, debug = debug,
		savefile_pipe = { failure_count = 0, forceWait = function() return true end },
		util = { showMainMenu = function() end },
		Dialog = {
			yesnoPopup = function(_, _, _, cb) pending_cb = cb; return "dlg" end,
			simplePopup = function() end,
		},
	}
	local qfn2 = assert(loadstring(q_body, "Game_quit_err_62r4"))
	setfenv(qfn2, env_err)
	qfn2()
	local g_err = {
		player = { dead = false, runStop = function() end, restStop = function() end },
		hasDialogUp = function() return false end,
		saveGame = function() error("simulated saveGame crash") end,
	}
	env_err._M.onQuit(g_err)
	local ok_q, err_q = pcall(pending_cb, true)
	assert_eq(ok_q, false, "T4 onQuit propagates exception")
	assert_true(tostring(err_q):find("simulated saveGame crash", 1, true) ~= nil, "T4 original error preserved")
	assert_eq(g_err.quit_dialog, nil, "T4 quit_dialog cleared on onQuit exception")

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

test("Batch 62r4 T2/T3/T6/T8/Major-3: serialization abort, background error recovery, external vs archive generics, reentrant push", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.game = {
		log = function() end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}

	-- 1) Serialization error mid-archive calls abortSave(.tmp), cleans pipe, allows next normal save
	local aborted_paths = {}
	local ser_mode = "throw"
	local pops, pop_i = {}, 0
	local AbortSF = {
		nameSaveGame = function() return "game.teag" end,
		new = function()
			return {
				current_save_zip = "/save/hero/game.teag.tmp",
				checkValidity = function() return true end,
				saveGame = function(self)
					if ser_mode == "throw" then
						error("cyclic plain table")
					end
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.AbortSF62r4"] = AbortSF
	_G.config.settings.background_saves = true
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function(p) aborted_paths[#aborted_paths + 1] = p; return true end,
		popSaveReturn = function()
			pop_i = pop_i + 1
			local e = pops[pop_i]
			if not e then return nil end
			return e[1], e[2]
		end,
		threadSave = function() end,
	}
	SavefilePipe.current = nil
	local sp = SavefilePipe.new("test.AbortSF62r4", 6)
	_G.savefile_pipe = sp
	local dummyObj = { cloneForSave = function() return {}, 1 end }
	sp:push("hero", "game", dummyObj, "test.AbortSF62r4")
	local ok1 = sp:forceWait()
	assert_eq(ok1, false, "serialization failure returns false")
	assert_eq(#aborted_paths, 1, "core.serial.abortSave called on mid-archive error")
	assert_eq(aborted_paths[1], "/save/hero/game.teag.tmp", "abortSave received .tmp path")
	assert_eq(sp.saving, false, "saving reset to false")
	assert_eq(#sp.pipe, 0, "pipe cleared")
	assert_eq(sp.failure_count, 1, "failure_count incremented")

	-- Next normal save succeeds cleanly (no poisoned pipe!)
	ser_mode = "ok"
	pop_i = 0
	pops = { { "/save/hero/game.teag", true } }
	sp:push("hero", "game", dummyObj, "test.AbortSF62r4")
	local ok2 = sp:forceWait()
	assert_eq(ok2, true, "subsequent normal save succeeds after aborted save")

	-- 2) Background unhandled error (threadSave throws) cleans pipe & drains external on_done
	local ext_profile_runs = 0
	_G.core.serial.threadSave = function() error("threadSave boom") end
	SavefilePipe.current = nil
	local sp_bg = SavefilePipe.new("test.AbortSF62r4", 6)
	_G.savefile_pipe = sp_bg
	sp_bg:push("hero", "game", dummyObj, "test.AbortSF62r4")
	sp_bg:pushGeneric("saveGenericProfile", function() ext_profile_runs = ext_profile_runs + 1 end)
	-- Simulate background tick resuming coroutine directly (NOT forceWait)
	local ok_res = coroutine.resume(sp_bg.co)
	assert_eq(ok_res, true, "doThread xpcall caught unhandled error cleanly")
	assert_eq(sp_bg.saving, false, "bg error reset saving=false")
	assert_eq(#sp_bg.pipe, 0, "bg error cleared pipe")
	assert_eq(sp_bg.failure_count, 1, "bg error incremented failure_count")
	assert_eq(ext_profile_runs, 1, "bg error still drained external PlayerProfile on_done")
	local ok_after = sp_bg:forceWait()
	assert_eq(ok_after, false, "forceWait after bg failure returns false (never false success)")

	-- 3) T3 + T6: external profile pushGeneric while save yields is preserved across retry/failure,
	--    and reentrant push from on_done drains before doThread exits!
	local md5_runs, profile_runs, reentrant_saved = 0, 0, 0
	local yielded_once = false
	local YieldExtSF = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveWorld = function() return "world.teaw" end,
		new = function()
			return {
				current_save_zip = "/save/hero/game.teag.tmp",
				checkValidity = function() return true end,
				saveGame = function(self)
					self.current_save_zip = "/save/hero/game.teag.tmp"
					if not yielded_once then
						yielded_once = true
						coroutine.yield()
					end
					_G.savefile_pipe:pushGeneric("saveGame_md5", function() md5_runs = md5_runs + 1 end)
				end,
				saveWorld = function(self)
					self.current_save_zip = "/save/world.teaw.tmp"
					reentrant_saved = reentrant_saved + 1
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.YieldExtSF62r4"] = YieldExtSF
	_G.core.serial.threadSave = function() end
	pop_i = 0
	pops = {
		{ "/save/hero/game.teag", false },
		{ "/save/hero/game.teag", false },
		{ "/save/world.teaw", true },
	}
	SavefilePipe.current = nil
	local sp_ext = SavefilePipe.new("test.YieldExtSF62r4", 6)
	_G.savefile_pipe = sp_ext
	sp_ext:push("hero", "game", dummyObj, "test.YieldExtSF62r4")
	-- Resume once so it yields inside saveGame (while _active_save_entry ~= nil!)
	coroutine.resume(sp_ext.co)
	-- Main thread calls pushGeneric("saveGenericProfile") while coroutine is yielded!
	sp_ext:pushGeneric("saveGenericProfile", function()
		profile_runs = profile_runs + 1
		-- T6: reentrantly push a world save from on_done!
		sp_ext:push("world", "world", dummyObj, "test.YieldExtSF62r4")
	end)
	local ok_ext = sp_ext:forceWait()
	assert_eq(ok_ext, false, "overall batch reflects game failure")
	assert_eq(md5_runs, 0, "archive MD5 skipped on permanent failure")
	assert_eq(profile_runs, 1, "T3: external saveGenericProfile ran ONCE (not hijacked or wiped)")
	assert_eq(reentrant_saved, 1, "T6: reentrant world save pushed from on_done drained before doThread exit")
	assert_eq(#sp_ext.pipe, 0, "T6: pipe empty after reentrant drain")

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

test("Batch 62r4 T7: chronoworld back-reference to live root does not mark live root as snapshot", function()
	local g_f = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local g_src = g_f:read("*a")
	g_f:close()
	local loaded_body = assert(g_src:match("(function _M:loaded%(%).-\nend)\n\nfunction _M:computeAttachementSpotsFromTable"))
	local live = {
		player = { faction = "players" },
		setupDisplayMode = function() end,
		onTickEnd = function() end,
	}
	local cw = { _chronoworlds = { back_to_root = live } }
	live._chronoworlds = { snap = cw }
	local env = {
		_M = {}, _G = { game = live }, pairs = pairs, type = type,
		config = { settings = { tome = {} } },
		util = { isMobileUI = function() return false end },
		require = function() return { new = function() return {} end } end,
		engine = {
			GameTurnBased = { loaded = function() end },
			interface = { GameMusic = { loaded = function() end }, GameSound = { loaded = function() end } },
			KeyBind = { new = function() return {} end },
		},
		Zone = { setup = function() end },
		Entity = {},
		Map = { setViewerActor = function() end, setViewerFaction = function() end },
	}
	local fn = assert(loadstring(loaded_body, "Game_loaded_T7"))
	setfenv(fn, env)
	fn()
	env._M.loaded(live)
	assert_eq(cw._is_chronoworld_snapshot, true, "chronoworld snapshot marked")
	assert_eq(live._is_chronoworld_snapshot, nil, "T7: live root NOT marked as chronoworld snapshot despite back-ref")
end)

--------------------------------------------------------------------------------
-- 7. Batch 62r5 regression tests (U2, U3, U4, U5, U6, U10, U11)
--------------------------------------------------------------------------------
test("Batch 62r5 U3: SavefilePipe:doLoad() recovers baseobject from active serialization, waiton, and retry_batch", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.game = {
		log = function() end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}

	local disk_loads = 0
	local stage = "init"
	local pops, pop_i = {}, 0
	local base_level = { name = "level_1_live", cloneForSave = function() return {}, 1 end }
	local DoLoadSF = {
		nameSaveLevel = function() return "level-1.teal" end,
		nameLoadLevel = function() return "level-1.teal" end,
		getCurrent = function() return nil end,
		setCurrent = function() end,
		new = function()
			return {
				current_save_zip = "/save/hero/level-1.teal.tmp",
				checkValidity = function() return true end,
				saveLevel = function(self)
					self.current_save_zip = "/save/hero/level-1.teal.tmp"
					if stage == "active" then
						coroutine.yield() -- suspend inside _active_save_entry
					end
				end,
				loadLevel = function() disk_loads = disk_loads + 1; return nil end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.DoLoadSF62r5"] = DoLoadSF
	_G.config.settings.background_saves = true
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function() return true end,
		popSaveReturn = function()
			pop_i = pop_i + 1
			local e = pops[pop_i]
			if not e then return nil end
			return e[1], e[2]
		end,
		threadSave = function() end,
	}
	SavefilePipe.current = nil
	local sp = SavefilePipe.new("test.DoLoadSF62r5", 6)
	_G.savefile_pipe = sp

	-- Stage 1: active serialization (_active_save_entry)
	stage = "active"
	pops = { nil, { "/save/hero/level-1.teal", false }, nil }
	sp:push("hero", "level", base_level, "test.DoLoadSF62r5")
	coroutine.resume(sp.co) -- yields inside saveLevel
	assert_eq(#sp.pipe, 0, "pipe drained into _active_save_entry")
	assert_true(sp._active_save_entry ~= nil, "_active_save_entry set")
	assert_eq(sp:doLoad("hero", "level", "test.DoLoadSF62r5"), base_level, "U3: doLoad recovered from _active_save_entry")

	-- Stage 2: waiton (popSaveReturn returned nil -> yielded waiting for worker)
	stage = "waiton"
	coroutine.resume(sp.co) -- finishes saveLevel, calls threadSave, yields on popSaveReturn==nil
	assert_true(sp.waiton and next(sp.waiton) ~= nil, "entry in waiton")
	assert_eq(sp:doLoad("hero", "level", "test.DoLoadSF62r5"), base_level, "U3: doLoad recovered from waiton")

	-- Stage 3 (V13): real retry transition (fail attempt #1 -> enter retry_batch -> yield during retry serialization)
	stage = "retry_yield"
	local retry_yielded = false
	DoLoadSF.new = function()
		return {
			current_save_zip = "/save/hero/level-1.teal.tmp",
			checkValidity = function() return true end,
			saveLevel = function(self)
				self.current_save_zip = "/save/hero/level-1.teal.tmp"
				if stage == "retry_yield" and not retry_yielded then
					retry_yielded = true
					coroutine.yield() -- suspend inside retry serialization while retry_batch holds entry
				end
			end,
			loadLevel = function() disk_loads = disk_loads + 1; return nil end,
			close = function() end,
		}
	end
	coroutine.resume(sp.co) -- pops ("/save/hero/level-1.teal", false), moves to retry_batch, begins retry saveLevel and yields
	assert_true(retry_yielded, "V13: real retry serialization yielded")
	assert_true(sp.retry_batch and #sp.retry_batch == 1, "V13: entry is genuinely in retry_batch")
	assert_eq(sp:doLoad("hero", "level", "test.DoLoadSF62r5"), base_level, "V13: doLoad recovered from real retry_batch/_active_save_entry transition")
	-- Also verify pure retry_batch recovery when _active_save_entry is nil
	local saved_active = sp._active_save_entry
	sp._active_save_entry = nil
	assert_eq(sp:doLoad("hero", "level", "test.DoLoadSF62r5"), base_level, "U3/V13: doLoad recovered from retry_batch alone")
	sp._active_save_entry = saved_active
	assert_eq(disk_loads, 0, "doLoad never fell through to disk across all 3 stages")

	-- W10: Resume retry coroutine to completion and assert final queue cleanliness
	pops[4] = { "/save/hero/level-1.teal", true }
	local ok_done = sp:forceWait()
	assert_eq(ok_done, true, "W10: retry completed cleanly")
	assert_eq(#sp.pipe, 0, "W10: pipe empty after completion")
	assert_eq(sp.waiton, nil, "W10: waiton nil after completion")
	assert_eq(sp.retry_batch, nil, "W10: retry_batch nil after completion")
	assert_eq(sp._active_save_entry, nil, "W10: _active_save_entry nil after completion")
	assert_eq(sp.saving, false, "W10: saving false after completion")

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

test("Batch 62r5 U2/U4/U5/U6/U10/U11: pre-dispatch abort, post-dispatch drain, reentrant push in exceptional cleanup, missing zip path", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.game = {
		log = function() end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}

	-- Scenario A: Pre-dispatch exception (A serialized into waiton, then threadSave throws)
	-- + external on_done reentrantly pushes archive C with its own archive_on_done MD5!
	local aborted, c_md5_runs, c_saved = {}, 0, 0
	local thread_calls = 0
	local pops, pop_i = { { "/save/hero/world.teaw", true } }, 0
	local RecSF = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveWorld = function() return "world.teaw" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp" end,
				saveWorld = function(self)
					self.current_save_zip = "/save/hero/world.teaw.tmp"
					c_saved = c_saved + 1
					_G.savefile_pipe:pushGeneric("world_md5", function() c_md5_runs = c_md5_runs + 1 end)
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.RecSF62r5"] = RecSF
	_G.config.settings.background_saves = true
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function(p) aborted[#aborted + 1] = p; return true end,
		popSaveReturn = function()
			pop_i = pop_i + 1
			local e = pops[pop_i]
			if not e then return nil end
			return e[1], e[2]
		end,
		threadSave = function()
			thread_calls = thread_calls + 1
			if thread_calls == 1 then error("pre-dispatch fail") end
		end,
	}
	SavefilePipe.current = nil
	local sp = SavefilePipe.new("test.RecSF62r5", 6)
	_G.savefile_pipe = sp
	local dummyObj = { cloneForSave = function() return {}, 1 end }
	sp:push("hero", "game", dummyObj, "test.RecSF62r5")
	sp:pushGeneric("ext_reentrant", function()
		sp:push("hero", "world", dummyObj, "test.RecSF62r5")
	end)
	local ok_a = sp:forceWait()
	assert_eq(ok_a, false, "U4: overall forceWait still reflects earlier failure")
	assert_eq(sp.failure_count, 1, "U4: failure_count == 1")
	assert_eq(#aborted, 1, "U2/U10: pre-dispatch exception aborted staged .tmp archive")
	assert_eq(aborted[1], "/save/hero/game.teag.tmp", "U2/U10: aborted exact staged .tmp path")
	assert_eq(c_saved, 1, "U4: reentrant push during exceptional cleanup drained")
	assert_eq(c_md5_runs, 1, "U5: reentrant healthy batch ran its own archive_on_done MD5")

	-- Scenario B: Post-dispatch on_end throws on A -> pcall isolates it so B still finishes cleanly!
	local b_ended = 0
	_G.core.serial.threadSave = function() end
	pop_i = 0
	pops = { { "/save/hero/game.teag", true }, { "/save/hero/world.teaw", true } }
	SavefilePipe.current = nil
	local sp_b = SavefilePipe.new("test.RecSF62r5", 6)
	_G.savefile_pipe = sp_b
	sp_b:push("hero", "game", dummyObj, "test.RecSF62r5", function() error("on_end boom") end)
	sp_b:push("hero", "world", dummyObj, "test.RecSF62r5", function() b_ended = b_ended + 1 end)
	local ok_b = sp_b:forceWait()
	assert_eq(ok_b, true, "Minor-2: on_end error isolated without marking valid archive failed")
	assert_eq(b_ended, 1, "Minor-2: second archive B still completed after A's on_end threw")

	-- Scenario C: Post-dispatch unhandled exception (e.g. popSaveReturn throws on 1st call) ->
	-- recovery MUST drain remaining in-flight archive B via popSaveReturn() without calling abortSave()!
	local aborted_c = {}
	local pop_calls_c = 0
	_G.core.serial.abortSave = function(p) aborted_c[#aborted_c + 1] = p; return true end
	_G.core.serial.popSaveReturn = function()
		pop_calls_c = pop_calls_c + 1
		if pop_calls_c == 1 then error("transient pop error") end
		if pop_calls_c == 2 then return "/save/hero/game.teag", true end
		if pop_calls_c == 3 then return "/save/hero/world.teaw", true end
		return nil
	end
	SavefilePipe.current = nil
	local sp_d = SavefilePipe.new("test.RecSF62r5", 6)
	_G.savefile_pipe = sp_d
	sp_d:push("hero", "game", dummyObj, "test.RecSF62r5")
	sp_d:push("hero", "world", dummyObj, "test.RecSF62r5")
	local ok_d = sp_d:forceWait()
	assert_eq(ok_d, false, "U2: post-dispatch unhandled error marks batch failed")
	assert_eq(#aborted_c, 0, "U2: post-dispatch recovery does not abort already-dispatched archives")
	assert_eq(pop_calls_c, 3, "U2: post-dispatch recovery drained all in-flight archives from popSaveReturn")

	-- Scenario D: Missing current_save_zip path fails cleanly (U6/U11)
	local NilZipSF = {
		nameSaveGame = function() return "game.teag" end,
		new = function()
			return {
				current_save_zip = nil,
				saveGame = function() end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.NilZipSF62r5"] = NilZipSF
	SavefilePipe.current = nil
	local sp_c = SavefilePipe.new("test.NilZipSF62r5", 6)
	_G.savefile_pipe = sp_c
	sp_c:push("hero", "game", dummyObj, "test.NilZipSF62r5")
	local ok_c = sp_c:forceWait()
	assert_eq(ok_c, false, "U6/U11: missing current_save_zip fails cleanly")
	assert_eq(sp_c.failure_count, 1, "U6/U11: failure_count incremented")
	assert_eq(sp_c.pipe_types.game and sp_c.pipe_types.game.hero, nil, "U6/U11: pipe_types cleared")

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

test("Batch 62r6 V4/V5/V6: recovery preserves new pushes, unresolved_waiton blocks overlap until drained, and on_end same-archive re-push is safe", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	_G.game = {
		log = function() end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}
	local dummyObj = { cloneForSave = function() return {}, 1 end }
	_G.config.settings.background_saves = true

	-- V4: Push brand-new save B while post-dispatch exceptional recovery is yielding on popSaveReturn()
	local b_saved, b_ended = 0, 0
	local pop_step_v4 = 0
	local V4SF = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveWorld = function() return "world.teaw" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp" end,
				saveWorld = function(self)
					self.current_save_zip = "/save/hero/world.teaw.tmp"
					b_saved = b_saved + 1
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.V4SF62r6"] = V4SF
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function() return true end,
		threadSave = function() end,
		popSaveReturn = function()
			pop_step_v4 = pop_step_v4 + 1
			if pop_step_v4 == 1 then error("boom in wait loop") end
			if pop_step_v4 == 2 then return nil end -- yield during recovery drain!
			if pop_step_v4 == 3 then return "/save/hero/game.teag", true end
			if pop_step_v4 == 4 then return "/save/hero/world.teaw", true end
			return nil
		end,
	}
	SavefilePipe.current = nil
	local sp4 = SavefilePipe.new("test.V4SF62r6", 6)
	_G.savefile_pipe = sp4
	sp4:push("hero", "game", dummyObj, "test.V4SF62r6")
	coroutine.resume(sp4.co) -- throws at pop_step_v4==1, enters recovery drain, yields at pop_step_v4==2
	assert_true(sp4.saving, "V4: coroutine suspended inside post-dispatch recovery drain")
	-- Push brand-new save B while recovery is yielded!
	sp4:push("hero", "world", dummyObj, "test.V4SF62r6", function() b_ended = b_ended + 1 end)
	local ok_v4 = sp4:forceWait()
	assert_eq(ok_v4, false, "V4: overall forceWait reflects initial failure")
	assert_eq(b_saved, 1, "V4: newly pushed save B was NOT discarded during recovery")
	assert_eq(b_ended, 1, "V4: newly pushed save B completed cleanly in next iteration")

	-- V5: popSaveReturn throws during recovery drain -> unresolved_waiton preserves archive & prevents overlapping dispatch until drained
	local dispatch_calls_v5, pop_step_v5 = 0, 0
	local world_saves_v5 = 0
	local V5SF = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveWorld = function() return "world.teaw" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp" end,
				saveWorld = function(self)
					self.current_save_zip = "/save/hero/world.teaw.tmp"
					world_saves_v5 = world_saves_v5 + 1
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.V5SF62r6"] = V5SF
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function() return true end,
		threadSave = function() dispatch_calls_v5 = dispatch_calls_v5 + 1 end,
		popSaveReturn = function()
			pop_step_v5 = pop_step_v5 + 1
			if pop_step_v5 <= 3 then error("persistent pop error " .. pop_step_v5) end
			if pop_step_v5 == 4 then return "/save/hero/game.teag", true end
			if pop_step_v5 == 5 then return "/save/hero/world.teaw", true end
			return nil
		end,
	}
	SavefilePipe.current = nil
	local sp5 = SavefilePipe.new("test.V5SF62r6", 6)
	_G.savefile_pipe = sp5
	sp5:push("hero", "game", dummyObj, "test.V5SF62r6")
	local ok_v5_1 = sp5:forceWait() -- pop #1 fails batch, pop #2 fails recovery drain -> stored in unresolved_waiton
	assert_eq(ok_v5_1, false, "V5: first forceWait fails")
	assert_true(sp5.unresolved_waiton and sp5.unresolved_waiton["/save/hero/game.teag"] ~= nil, "V5: unresolved_waiton retained unconsumed archive")
	assert_eq(dispatch_calls_v5, 1, "V5: only 1 dispatch so far")
	-- Push world save while popSaveReturn still throws once more (pop #3): must NOT dispatch overlapping save!
	sp5:push("hero", "world", dummyObj, "test.V5SF62r6")
	local ok_v5_2 = sp5:forceWait()
	assert_eq(ok_v5_2, false, "V5: second forceWait blocked while unresolved drain fails")
	assert_eq(world_saves_v5, 0, "V5: new save NOT serialized/dispatched while unresolved_waiton blocked")
	assert_eq(dispatch_calls_v5, 1, "V5: no overlapping threadSave while unresolved_waiton blocked")
	-- Now popSaveReturn recovers (pop #4 drains unresolved game.teag, then world.teaw serializes & pops #5)!
	local ok_v5_3 = sp5:forceWait()
	assert_eq(ok_v5_3, true, "V5: forceWait succeeds once unresolved_waiton drains and world completes")
	assert_eq(sp5.unresolved_waiton, nil, "V5: unresolved_waiton cleared after drain")
	assert_eq(world_saves_v5, 1, "V5: queued world save completed after unresolved drain")
	assert_eq(dispatch_calls_v5, 2, "V5: world save dispatched cleanly after drain")

	-- V6: p.on_end() re-pushes SAME (savename, type) from inside save coroutine -> pipe_types preserved, no waiton overwrite, completes cleanly
	local game_saves_v6, repush_ended_v6, pop_step_v6 = 0, 0, 0
	local marker_seen_during_repush = nil
	local V6SF = {
		nameSaveGame = function() return "game.teag" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self)
					self.current_save_zip = "/save/hero/game.teag.tmp"
					game_saves_v6 = game_saves_v6 + 1
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.V6SF62r6"] = V6SF
	_G.core.serial = {
		checkFormat = function() return true end,
		abortSave = function() return true end,
		threadSave = function() end,
		popSaveReturn = function()
			pop_step_v6 = pop_step_v6 + 1
			if pop_step_v6 == 1 then return "/save/hero/game.teag", true end
			if pop_step_v6 == 2 then return "/save/hero/game.teag", true end
			return nil
		end,
	}
	SavefilePipe.current = nil
	local sp6 = SavefilePipe.new("test.V6SF62r6", 6)
	_G.savefile_pipe = sp6
	sp6:push("hero", "game", dummyObj, "test.V6SF62r6", function()
		-- Re-push the exact same (savename, type) inside on_end!
		sp6:push("hero", "game", dummyObj, "test.V6SF62r6", function()
			repush_ended_v6 = repush_ended_v6 + 1
		end)
		marker_seen_during_repush = sp6.pipe_types.game and sp6.pipe_types.game.hero
	end)
	local ok_v6 = sp6:forceWait()
	assert_eq(ok_v6, true, "V6: same-archive re-push from on_end succeeded")
	assert_eq(marker_seen_during_repush, true, "V6: pipe_types marker set for re-pushed archive")
	assert_eq(game_saves_v6, 2, "V6: both original and re-pushed archives serialized")
	assert_eq(repush_ended_v6, 1, "V6: re-pushed archive ran its own on_end")
	assert_eq(sp6.pipe_types.game and sp6.pipe_types.game.hero, nil, "V6: pipe_types cleared after second archive finished")

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

test("Batch 62r7 W2/W3/W4/W5/W9: unresolved false-completion preserves failure, canonical/ref-counted pipe_types & waiton collision guard, beginArchive token rollback", function()
	if not string.capitalize then
		string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
	end
	local SavefilePipe = require("engine.SavefilePipe")
	local orig_core_serial = _G.core.serial
	local orig_core_game = _G.core.game
	local orig_game = _G.game
	local orig_bg = _G.config.settings.background_saves
	local orig_sp_global = _G.savefile_pipe
	package.loaded["engine.ui.Dialog"].simpleWaiter = function() return { done = function() end } end
	_G.core.game = { getTime = function() return 0 end, resetLocale = function() end }
	local logs = {}
	_G.game = {
		log = function(msg) logs[#logs + 1] = tostring(msg) end,
		getPlayer = function() return nil end,
		takeScreenshot = function() return nil end,
		saveVersion = function() return 1 end,
		registerCoroutine = function() end,
	}
	local dummyObj = { cloneForSave = function() return {}, 1 end }
	_G.config.settings.background_saves = true

	-- W2: unresolved_waiton drains (archive, false) with NO new saves in self.pipe ->
	-- forceWait() MUST return false, increment failure_count, and NOT log "Saving done."!
	local pop_w2 = 0
	local W2SF = {
		nameSaveGame = function() return "game.teag" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp" end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.W2SF62r7"] = W2SF
	_G.core.serial = {
		checkFormat = function() return true end,
		beginArchive = function() return 1 end,
		abortSave = function() return true end,
		threadSave = function() end,
		popSaveReturn = function()
			pop_w2 = pop_w2 + 1
			if pop_w2 <= 2 then error("pop fail " .. pop_w2) end
			if pop_w2 == 3 then return "/save/hero/game.teag", false end
			return nil
		end,
	}
	SavefilePipe.current = nil
	local sp2 = SavefilePipe.new("test.W2SF62r7", 6)
	_G.savefile_pipe = sp2
	sp2:push("hero", "game", dummyObj, "test.W2SF62r7")
	local ok_w2_1 = sp2:forceWait()
	assert_eq(ok_w2_1, false, "W2: initial forceWait failed into unresolved_waiton")
	local fail_before = sp2.failure_count
	logs = {}
	-- Drain unresolved_waiton with ZERO new saves in sp2.pipe
	local ok_w2_2 = sp2:forceWait()
	assert_eq(ok_w2_2, false, "W2: draining failed unresolved_waiton with no new saves returns false")
	assert_true(sp2.failure_count > fail_before, "W2: failure_count incremented on failed unresolved completion")
	assert_eq(sp2.unresolved_waiton, nil, "W2: unresolved_waiton cleared after draining")
	for _, m in ipairs(logs) do
		assert_true(m ~= "Saving done.", "W2: 'Saving done.' MUST NOT be logged when only draining unresolved failure")
	end

	-- W3 + W5 + W9: Canonical colliding names ("Hero"/"hero" and "A B"/"A_B") + two same-archive replacements from on_end
	local w3_dispatches = 0
	local w3_saves = 0
	local w3_pops, w3_pop_i = {}, 0
	local W3SF = {
		nameSaveGame = function() return "game.teag" end,
		new = function(name)
			local short = tostring(name):gsub("[^a-zA-Z0-9_-.]", "_"):lower()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self)
					self.current_save_zip = "/save/" .. short .. "/game.teag.tmp"
					w3_saves = w3_saves + 1
					w3_pops[#w3_pops + 1] = { "/save/" .. short .. "/game.teag", true }
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.W3SF62r7"] = W3SF
	_G.core.serial = {
		checkFormat = function() return true end,
		beginArchive = function() return 10 end,
		abortSave = function() return true end,
		threadSave = function() w3_dispatches = w3_dispatches + 1 end,
		popSaveReturn = function()
			w3_pop_i = w3_pop_i + 1
			local e = w3_pops[w3_pop_i]
			if not e then return nil end
			return e[1], e[2]
		end,
	}
	SavefilePipe.current = nil
	local sp3 = SavefilePipe.new("test.W3SF62r7", 6)
	_G.savefile_pipe = sp3
	-- Queue "Hero" and "A B", and from "Hero"'s on_end push TWO colliding copies ("hero" + "HERO")
	local repush_count = 0
	local marker_after_first_repush = nil
	sp3:push("Hero", "game", dummyObj, "test.W3SF62r7", function()
		sp3:push("hero", "game", dummyObj, "test.W3SF62r7", function()
			repush_count = repush_count + 1
			-- Second copy ("HERO") is still pending in pipe -> pipe_types.game.hero MUST stay true (W5)!
			marker_after_first_repush = sp3.pipe_types.game and sp3.pipe_types.game.hero
		end)
		sp3:push("HERO", "game", dummyObj, "test.W3SF62r7", function()
			repush_count = repush_count + 1
		end)
	end)
	sp3:push("A B", "game", dummyObj, "test.W3SF62r7")
	-- Pushing "A_B" collides canonically with "A B" -> triggers forceWait() automatically inside push()
	sp3:push("A_B", "game", dummyObj, "test.W3SF62r7")
	local ok_w3 = sp3:forceWait()
	assert_eq(ok_w3, true, "W3/W5: all canonical colliding & ref-counted saves completed cleanly")
	assert_eq(repush_count, 2, "W3/W5: both re-pushed colliding copies completed")
	assert_eq(marker_after_first_repush, true, "W5: ref-counted pipe_types stayed true while second copy was still pending")
	assert_eq(w3_saves, 5, "W3/W5: all 5 archives serialized without waiton overwrite")
	assert_eq(sp3.pipe_types.game and sp3.pipe_types.game.hero, nil, "W5: pipe_types.game.hero cleared after all copies done")
	assert_eq(sp3.pipe_types.game and sp3.pipe_types.game.a_b, nil, "W5: pipe_types.game.a_b cleared after all copies done")

	-- W3 / X2: custom colliding current_save_zip with exact C conjunctive && abortSave semantics
	local col_staging = {}
	local col_ready = {}
	local col_ready_i = 0
	local col_aborts = {}
	local col_dispatches = 0
	local col_s1_done, col_s2_done = 0, 0
	local cur_col_gen = 0
	local ColSF = {
		nameSaveGame = function() return "shared.teag" end,
		nameSaveWorld = function() return "shared.teag" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self)
					self.current_save_zip = "/save/shared/shared.teag.tmp"
					col_staging[#col_staging + 1] = { path = "/save/shared/shared.teag.tmp", final = "/save/shared/shared.teag", gen = cur_col_gen }
				end,
				saveWorld = function(self)
					self.current_save_zip = "/save/shared/shared.teag.tmp"
					col_staging[#col_staging + 1] = { path = "/save/shared/shared.teag.tmp", final = "/save/shared/shared.teag", gen = cur_col_gen }
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.ColSF62r7"] = ColSF
	local gen_seq = 100
	_G.core.serial = {
		checkFormat = function() return true end,
		beginArchive = function() gen_seq = gen_seq + 1; cur_col_gen = gen_seq; return gen_seq end,
		endArchive = function() cur_col_gen = 0 end,
		abortSave = function(p, g)
			col_aborts[#col_aborts + 1] = { path = p, gen = g }
			local kept = {}
			local removed = false
			for i = 1, #col_staging do
				local item = col_staging[i]
				local match = (p == nil or item.path == p) and (g == nil or item.gen == g)
				if match then
					removed = true
				else
					kept[#kept + 1] = item
				end
			end
			col_staging = kept
			return removed
		end,
		threadSave = function()
			col_dispatches = col_dispatches + 1
			for i = 1, #col_staging do
				col_ready[#col_ready + 1] = { col_staging[i].final, true }
			end
			col_staging = {}
		end,
		popSaveReturn = function()
			col_ready_i = col_ready_i + 1
			local e = col_ready[col_ready_i]
			if not e then return nil end
			return e[1], e[2]
		end,
	}
	SavefilePipe.current = nil
	local sp_col = SavefilePipe.new("test.ColSF62r7", 6)
	_G.savefile_pipe = sp_col
	sp_col:push("s1", "game", dummyObj, "test.ColSF62r7", function() col_s1_done = col_s1_done + 1 end)
	sp_col:push("s2", "world", dummyObj, "test.ColSF62r7", function() col_s2_done = col_s2_done + 1 end)
	local ok_col = sp_col:forceWait()
	assert_eq(ok_col, true, "W3/X2: custom colliding zip paths serialized in separate dispatches")
	assert_eq(#col_aborts, 1, "W3/X2: colliding second archive aborted its staged copy before re-queueing")
	assert_eq(col_aborts[1].path, nil, "X1/X2: generation-scoped rollback passed nil path")
	assert_eq(col_aborts[1].gen, 102, "X1/X2: aborted ONLY colliding gen 102, preserving gen 101")
	assert_eq(col_dispatches, 2, "W3/X2: colliding archives dispatched in 2 separate batches")
	assert_eq(col_s1_done, 1, "X2: first archive on_end ran once")
	assert_eq(col_s2_done, 1, "X2: second archive on_end ran once")
	assert_eq(sp_col.waiton, nil, "X2: zero leftover waiton")

	-- X3: unresolved_waiton drains (A, false) followed by healthy queued world save pushing archive_on_done MD5 ->
	-- world MD5 MUST run once while forceWait() returns false and failure_count incremented!
	local x3_md5_runs = 0
	local x3_pop_i = 0
	local X3SF = {
		nameSaveGame = function() return "game.teag" end,
		nameSaveWorld = function() return "world.teaw" end,
		new = function()
			return {
				current_save_zip = "",
				checkValidity = function() return true end,
				saveGame = function(self) self.current_save_zip = "/save/hero/game.teag.tmp" end,
				saveWorld = function(self)
					self.current_save_zip = "/save/hero/world.teaw.tmp"
					_G.savefile_pipe:pushGeneric("world_md5_x3", function() x3_md5_runs = x3_md5_runs + 1 end)
				end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.X3SF62r8"] = X3SF
	_G.core.serial = {
		checkFormat = function() return true end,
		beginArchive = function() return 200 end,
		endArchive = function() end,
		abortSave = function() return true end,
		threadSave = function() end,
		popSaveReturn = function()
			x3_pop_i = x3_pop_i + 1
			if x3_pop_i <= 2 then error("x3 pop fail " .. x3_pop_i) end
			if x3_pop_i == 3 then return "/save/hero/game.teag", false end
			if x3_pop_i == 4 then return "/save/hero/world.teaw", true end
			return nil
		end,
	}
	SavefilePipe.current = nil
	local sp_x3 = SavefilePipe.new("test.X3SF62r8", 6)
	_G.savefile_pipe = sp_x3
	sp_x3:push("hero", "game", dummyObj, "test.X3SF62r8")
	assert_eq(sp_x3:forceWait(), false, "X3: first forceWait leaves game in unresolved_waiton")
	local x3_fail_before = sp_x3.failure_count
	sp_x3:push("hero", "world", dummyObj, "test.X3SF62r8")
	local ok_x3 = sp_x3:forceWait()
	assert_eq(ok_x3, false, "X3: overall forceWait preserves unresolved failure")
	assert_true(sp_x3.failure_count > x3_fail_before, "X3: failure_count incremented for failed unresolved archive")
	assert_eq(x3_md5_runs, 1, "X3: healthy world archive still ran its archive_on_done MD5 callback")

	-- X6 + X7: normalized doLoad("hero") recovers pending "Hero" AND repeated clearPipeType does not underflow
	local hero_obj = { name = "hero_live", cloneForSave = function() return {}, 1 end }
	local X7SF = {
		nameSaveLevel = function() return "level-1.teal" end,
		nameLoadLevel = function() return "level-1.teal" end,
		getCurrent = function() return nil end,
		setCurrent = function() end,
		new = function()
			return {
				current_save_zip = "/save/hero/level-1.teal.tmp",
				checkValidity = function() return true end,
				saveLevel = function(self) self.current_save_zip = "/save/hero/level-1.teal.tmp" end,
				loadLevel = function() error("must not hit disk") end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.X7SF62r8"] = X7SF
	_G.core.serial = {
		checkFormat = function() return true end,
		beginArchive = function() return 300 end,
		endArchive = function() end,
		abortSave = function() return true end,
		threadSave = function() end,
		popSaveReturn = function() return nil end,
	}
	SavefilePipe.current = nil
	local sp_x7 = SavefilePipe.new("test.X7SF62r8", 6)
	_G.savefile_pipe = sp_x7
	sp_x7:push("Hero", "level", hero_obj, "test.X7SF62r8")
	assert_eq(sp_x7:doLoad("hero", "level", "test.X7SF62r8"), hero_obj, "X7: doLoad('hero') recovered pending 'Hero' save")
	-- Simulate second colliding entry in pipe + double-clear of first entry during exceptional cleanup (X6)
	sp_x7.pipe_type_counts.level.hero = 2
	local e1 = sp_x7.pipe[1]
	sp_x7._active_save_entry = e1
	sp_x7.retry_batch = { e1 }
	-- Trigger unhandled exception in coroutine by making threadSave throw while e1 is in waiton + retry_batch + _active_save_entry
	_G.core.serial.threadSave = function()
		sp_x7._active_save_entry = e1
		sp_x7.retry_batch = { e1 }
		error("x6 triple-ref boom")
	end
	assert_eq(sp_x7:forceWait(), false, "X6: exceptional recovery completed")
	assert_eq(sp_x7.pipe_types.level.hero, true, "X6: triple-referenced entry only decremented pipe_type_counts ONCE (count 2 -> 1)")
	assert_eq(sp_x7.pipe_type_counts.level.hero, 1, "X6: remaining count is exactly 1")

	-- W4: Custom Savefile calls beginArchive() + stages payloads, then returns with current_save_zip = nil ->
	-- abortSave(nil, stage_gen) MUST be invoked with exact stage_gen token!
	local w4_aborts = {}
	local w4_gen = 777
	local W4SF = {
		nameSaveGame = function() return "game.teag" end,
		new = function()
			return {
				current_save_zip = nil,
				saveGame = function() end,
				close = function() end,
			}
		end,
	}
	package.loaded["test.W4SF62r7"] = W4SF
	_G.core.serial = {
		checkFormat = function() return true end,
		beginArchive = function() return w4_gen end,
		abortSave = function(p, g) w4_aborts[#w4_aborts + 1] = { path = p, gen = g }; return true end,
		threadSave = function() end,
		popSaveReturn = function() return nil end,
	}
	SavefilePipe.current = nil
	local sp4 = SavefilePipe.new("test.W4SF62r7", 6)
	_G.savefile_pipe = sp4
	sp4:push("hero", "game", dummyObj, "test.W4SF62r7")
	local ok_w4 = sp4:forceWait()
	assert_eq(ok_w4, false, "W4: missing current_save_zip fails cleanly")
	assert_eq(#w4_aborts, 1, "W4: abortSave invoked for missing current_save_zip")
	assert_eq(w4_aborts[1].path, nil, "W4: abortSave called with nil path")
	assert_eq(w4_aborts[1].gen, 777, "W4: abortSave called with exact stage_gen token")

	SavefilePipe.current = nil
	_G.core.serial = orig_core_serial
	_G.core.game = orig_core_game
	_G.game = orig_game
	_G.config.settings.background_saves = orig_bg
	_G.savefile_pipe = orig_sp_global
end)

print(("\nBatch 62/62r audit tests complete: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
