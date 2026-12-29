-- Batch 32c unit tests: cherry-picked Faster ToME4 v0.2.13 pure-Lua optimizations.
-- Runs directly under /usr/bin/luajit from the repository root.

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path

local passed, failed = 0, 0
local scenarios_passed, scenarios_failed = 0, 0

local function assert_eq(a, b, msg)
	if a ~= b then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (got %s, expected %s)\n", msg or "", tostring(a), tostring(b)))
	else
		passed = passed + 1
	end
end

local function assert_true(v, msg)
	if not v then
		failed = failed + 1
		io.stderr:write(string.format("FAIL: %s (expected truthy, got %s)\n", msg or "", tostring(v)))
	else
		passed = passed + 1
	end
end

local function test(name, fn)
	local before_failed = failed
	local ok, err = pcall(fn)
	if not ok then
		failed = failed + 1
		scenarios_failed = scenarios_failed + 1
		io.stderr:write(string.format("ERROR in %s: %s\n", name, tostring(err)))
	elseif failed > before_failed then
		scenarios_failed = scenarios_failed + 1
	else
		scenarios_passed = scenarios_passed + 1
		print("PASS: " .. name)
	end
end

-- Minimal shared engine globals expected by engine modules
_G._t = function(s) return s end
_G.config = { settings = { cheat = false, screen_zoom = 1, font_scale = 1, locale = "zh_hans" } }
package.loaded["config"] = _G.config
_G.core = {
	fov = {
		distance = function(x1, y1, x2, y2)
			return math.max(math.abs(x2 - x1), math.abs(y2 - y1))
		end,
	},
	display = {},
	wait = { manualTick = function() end },
	game = { getTime = function() return 0 end },
}
_G.require_first = function(...)
	for i = 1, select("#", ...) do
		local ok, m = pcall(require, select(i, ...))
		if ok then return m end
	end
end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
}
_G.util = _G.util or {}
function _G.util.bound(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end
function _G.table.merge(dst, src)
	for k, v in pairs(src) do dst[k] = v end
	return dst
end

local hex_mode = false
function _G.util.isHex() return hex_mode end
local adj_calls = 0
function _G.util.adjacentCoords(x, y, no_diagonals)
	adj_calls = adj_calls + 1
	if hex_mode then
		-- Real 6-neighbor hex adjacency with odd/even column parity
		if x % 2 == 0 then
			return {
				[2] = { x, y + 1 }, [8] = { x, y - 1 },
				[4] = { x - 1, y }, [6] = { x + 1, y },
				[7] = { x - 1, y - 1 }, [9] = { x + 1, y - 1 },
			}
		else
			return {
				[2] = { x, y + 1 }, [8] = { x, y - 1 },
				[4] = { x - 1, y }, [6] = { x + 1, y },
				[1] = { x - 1, y + 1 }, [3] = { x + 1, y + 1 },
			}
		end
	end
	if no_diagonals then
		return {
			[4] = { x - 1, y }, [6] = { x + 1, y },
			[2] = { x, y + 1 }, [8] = { x, y - 1 },
		}
	end
	return {
		[1] = { x - 1, y + 1 }, [2] = { x, y + 1 }, [3] = { x + 1, y + 1 },
		[4] = { x - 1, y },                         [6] = { x + 1, y },
		[7] = { x - 1, y - 1 }, [8] = { x, y - 1 }, [9] = { x + 1, y - 1 },
	}
end

-- Stub engine.Map before requiring engine.Astar so Astar gets Map.TERRAIN
local StubMap = { TERRAIN = 1 }
package.loaded["engine.Map"] = StubMap

--------------------------------------------------------------------------------
-- 1. Astar: indexed min-heap vs linear scan equivalence & neighbor offset cache
--------------------------------------------------------------------------------
test("Astar min-heap matches reference linear scan on open_count >= 64 maze + neighbor cache", function()
	local Astar = require "engine.Astar"

	-- Reference linear-scan A* implementation (original 1.7.6 semantics)
	local function reference_calc(astar, sx, sy, tx, ty, use_has_seen, heuristic, add_check, forbid_diagonals)
		local heur = heuristic or astar.heuristicCloserPath
		local start = astar:toSingle(sx, sy)
		local stop = astar:toSingle(tx, ty)
		local open = { [start] = true }
		local closed = {}
		local g_score = { [start] = 0 }
		heur(astar, sx, sy, sx, sy, tx, ty)
		local f_score = { [start] = heur(astar, sx, sy, sx, sy, tx, ty) }
		local came_from = {}
		local cache = astar.map._fovcache.path_caches[astar.actor:getPathString()]
		local function checkPos(node, nx, ny)
			local nnode = astar:toSingle(nx, ny)
			if not closed[nnode] and astar.map:isBound(nx, ny) and not cache:get(nx, ny) and (not add_check or add_check(nx, ny)) then
				local tent_g = g_score[node] + 1
				local better = false
				if not open[nnode] then open[nnode] = true; better = true
				elseif tent_g < g_score[nnode] then better = true end
				if better then
					came_from[nnode] = node
					g_score[nnode] = tent_g
					f_score[nnode] = tent_g + heur(astar, sx, sy, tx, ty, nx, ny)
				end
			end
		end
		while next(open) do
			local node, lowest = nil, 999999999999999
			local n = next(open)
			while n do
				if f_score[n] < lowest then node = n; lowest = f_score[n] end
				n = next(open, n)
			end
			if node == stop then return astar:createPath(came_from, stop) end
			open[node] = nil
			closed[node] = true
			local x, y = astar:toDouble(node)
			for _, coord in pairs(util.adjacentCoords(x, y, forbid_diagonals)) do
				checkPos(node, coord[1], coord[2])
			end
		end
	end

	-- 40x40 grid with vertical wall forcing a wide frontier (> 64 open nodes)
	local W, H = 40, 40
	local blocked = {}
	for y = 0, H - 1 do
		if y ~= H - 2 then blocked[20 + y * W] = true end
		if y ~= 1 then blocked[10 + y * W] = true end
		if y ~= H - 3 then blocked[30 + y * W] = true end
	end
	local map = {
		w = W, h = H,
		isBound = function(self, x, y) return x >= 0 and y >= 0 and x < self.w and y < self.h end,
		_fovcache = {
			path_caches = {
				walk = { get = function(_, x, y) return blocked[x + y * W] == true end },
			},
		},
	}
	local actor = { getPathString = function() return "walk" end }
	local a = Astar.new(map, actor)

	-- Zero heuristic forces full Dijkstra expansion with massive ties (> 100 open nodes)
	local zero_heur = function() return 0 end

	hex_mode = false
	adj_calls = 0
	local got = a:calc(1, 1, 38, 38, false, zero_heur, nil, false)
	local calls_non_hex = adj_calls
	local expected = reference_calc(a, 1, 1, 38, 38, false, zero_heur, nil, false)

	assert_true(got ~= nil and expected ~= nil, "both Astar paths should exist")
	assert_eq(#got, #expected, "heap Astar path length equals reference")
	for i = 1, #expected do
		assert_eq(got[i].x, expected[i].x, "path x matches at step " .. i)
		assert_eq(got[i].y, expected[i].y, "path y matches at step " .. i)
	end
	assert_eq(calls_non_hex, 1, "non-hex neighbor offsets cached after first adjacentCoords call")

	-- Also test default heuristicCloserPath + hex fallback
	local got2 = a:calc(1, 1, 38, 38, false, nil, nil, false)
	local exp2 = reference_calc(a, 1, 1, 38, 38, false, nil, nil, false)
	assert_eq(#got2, #exp2, "default heuristic path length matches")

	hex_mode = true
	adj_calls = 0
	local got_hex = a:calc(1, 1, 5, 5, false, nil, nil, true)
	assert_true(got_hex ~= nil and #got_hex > 0, "hex mode path found")
	assert_true(adj_calls > 1, "hex mode does not cache square offsets")
	hex_mode = false
end)

--------------------------------------------------------------------------------
-- 2. class.lua: clonerecursfull & class:save callback reuse
--------------------------------------------------------------------------------
test("class.clonerecursfull handles cycles, table keys, primitives, __threads, __SAVEINSTEAD", function()
	local class = require "engine.class"
	local Base = {}
	class.make(Base)

	local key_tbl = { tag = "k" }
	local shared = { val = 42 }
	local replaced = { name = "replacement" }
	local atomic = { __ATOMIC = true, __SAVEINSTEAD = replaced, ignored = true }
	local obj = setmetatable({
		num = 123,
		str = "hello",
		flag = true,
		[key_tbl] = shared,
		other = shared,
		__threads = { live = true },
		ref_atomic = atomic,
	}, { __index = Base })
	obj.self_cycle = obj

	local cloned, count = obj:cloneForSave()
	assert_true(cloned ~= obj, "cloned root is new table")
	assert_eq(cloned.self_cycle, cloned, "self cycle preserved")
	assert_eq(cloned.num, 123, "primitive number preserved")
	assert_eq(cloned.str, "hello", "primitive string preserved")
	assert_eq(cloned.flag, true, "primitive boolean preserved")
	assert_eq(cloned.__threads, obj.__threads, "__threads table not deep-cloned")
	assert_eq(cloned.ref_atomic.name, "replacement", "__SAVEINSTEAD followed")

	-- Verify table key was cloned and mapped to the same cloned `shared` value
	local found_key, found_val
	for k, v in pairs(cloned) do
		if type(k) == "table" and k.tag == "k" then
			found_key, found_val = k, v
		end
	end
	assert_true(found_key ~= nil and found_key ~= key_tbl, "table key deep-cloned")
	assert_eq(found_val, cloned.other, "shared table value memoized across key/field")
	assert_true(count >= 0, "object count returned")
end)

test("class:save reuses callbacks per Savefile without cross-writing objects", function()
	local class = require "engine.class"
	local Base = {}
	class.make(Base)

	local saved_records = {}
	local seen_namers, seen_adders = {}, {}
	_G.core = _G.core or {}
	_G.core.serial = {
		new = function(zip, namer, adder, allow, disallow, no_save)
			return {
				toZip = function(_, obj)
					seen_namers[#seen_namers + 1] = namer
					seen_adders[#seen_adders + 1] = adder
					local name = namer(obj)
					adder(obj)
					saved_records[#saved_records + 1] = { zip = zip, name = name, obj_id = obj.id }
				end,
			}
		end,
	}

	local function make_sf(zip_name)
		local sf = { current_save_zip = zip_name, processed = {} }
		function sf:getFileName(t) return zip_name .. ":" .. tostring(t.id) end
		function sf:addToProcess(t) self.processed[#self.processed + 1] = t.id end
		return sf
	end

	local sf1 = make_sf("zip1")
	local sf2 = make_sf("zip2")
	_G.engine = _G.engine or {}
	_G.engine.Savefile = { current_save = sf1 }

	local o1 = setmetatable({ id = "A" }, { __index = Base })
	local o2 = setmetatable({ id = "B" }, { __index = Base })
	local o3 = setmetatable({ id = "C" }, { __index = Base })

	o1:save()
	o2:save()
	_G.engine.Savefile.current_save = sf2
	o3:save()
	_G.engine.Savefile.current_save = sf1
	o1:save()

	assert_eq(seen_namers[1], seen_namers[2], "same Savefile reuses namer closure")
	assert_eq(seen_adders[1], seen_adders[2], "same Savefile reuses adder closure")
	assert_true(seen_namers[1] ~= seen_namers[3], "different Savefile uses distinct namer closure")
	assert_eq(seen_namers[1], seen_namers[4], "switching back to sf1 reuses sf1 namer")

	assert_eq(saved_records[1].name, "zip1:A", "sf1 saved o1")
	assert_eq(saved_records[2].name, "zip1:B", "sf1 saved o2")
	assert_eq(saved_records[3].name, "zip2:C", "sf2 saved o3 without cross-write")
	assert_eq(saved_records[4].name, "zip1:A", "sf1 saved o1 again without cross-write")
	assert_eq(#sf1.processed, 3, "sf1 processed 3 objects")
	assert_eq(#sf2.processed, 1, "sf2 processed 1 object")
	assert_eq(sf2.processed[1], "C", "sf2 processed only C")
end)

--------------------------------------------------------------------------------
-- 3. Savefile: short decimal getFileName & batched delayLoad prepend order
--------------------------------------------------------------------------------
test("Savefile getFileName uses short decimal IDs and preserves main", function()
	_G.fs = { open = function() return nil end, list = function() return {} end }
	_G.core.wait = { manualTick = function() end }
	package.loaded["engine.ui.Dialog"] = {}
	local Savefile = require "engine.Savefile"

	local sf = Savefile.new("hero")
	local main_obj = { __CLASSNAME = "mod.class.Game" }
	local npc1 = { __CLASSNAME = "mod.class.NPC" }
	local npc2 = { __CLASSNAME = "mod.class.NPC" }
	sf.current_save_main = main_obj

	assert_eq(sf:getFileName(main_obj), "main", "main object always named 'main'")
	assert_eq(sf:getFileName(npc1), "1", "first table gets '1'")
	assert_eq(sf:getFileName(npc2), "2", "second table gets '2'")
	assert_eq(sf:getFileName(npc1), "1", "repeated lookup returns cached '1'")

	sf:close()
	sf:init("hero")
	sf.current_save_main = main_obj
	assert_eq(sf:getFileName(npc2), "1", "counter resets after close/init")
end)

test("Savefile loadReal batched delayLoad matches table.insert(1, o) order exactly", function()
	local Savefile = require "engine.Savefile"
	local class = require "engine.class"

	local orig_class_load = class.load
	local sf = Savefile.new("delaytest")
	sf.delayLoad = { "PRE1", "PRE2" }

	_G.fs = {
		open = function(_, path)
			return {
				_read = false,
				read = function(self)
					if self._read then return nil end
					self._read = true
					return "dummy"
				end,
				close = function() end,
			}
		end,
	}
	class.load = function()
		sf:addDelayLoad("D1")
		sf:addDelayLoad("D2")
		sf:addDelayLoad("D3")
		return { ok = true }
	end

	local res = sf:loadReal("obj1")
	class.load = orig_class_load

	assert_true(res and res.ok, "loadReal returned object")
	-- Original table.insert(q, 1, D1) -> {D1, PRE1, PRE2}; D2 -> {D2, D1, PRE1, PRE2}; D3 -> {D3, D2, D1, PRE1, PRE2}
	local expected = { "D3", "D2", "D1", "PRE1", "PRE2" }
	assert_eq(#sf.delayLoad, #expected, "delayLoad length matches")
	for i = 1, #expected do
		assert_eq(sf.delayLoad[i], expected[i], "delayLoad[" .. i .. "] order matches")
	end
end)

--------------------------------------------------------------------------------
-- 4. HotkeysIconsDisplay: cache hit, 512 eviction, invalidation, mobile_slot_offset
--------------------------------------------------------------------------------
test("HotkeysIconsDisplay caches text draws, evicts at 512, invalidates on zoom/resize, keeps mobile_slot_offset", function()
	package.loaded["engine.Shader"] = { default = {} }
	package.loaded["engine.Entity"] = { new = function(t) return t end }
	package.loaded["engine.Tiles"] = { new = function() return {} end }
	package.loaded["engine.ui.Base"] = { makeFrame = function() return {} end }

	local draw_calls = 0
	local function make_font(name)
		local style = "normal"
		return {
			_name = name,
			setStyle = function(_, s) style = s end,
			getStyle = function() return style end,
			lineSkip = function() return 12 end,
			size = function(_, s) return math.max(1, #tostring(s) * 8), 12 end,
			draw = function(_, text, w, r, g, b, no_lf)
				draw_calls = draw_calls + 1
				return { { _tex = { id = draw_calls, text = text }, w = w, h = 12, _tex_w = w, _tex_h = 12 } }
			end,
		}
	end

	_G.core.display = {
		newFont = function(fn, sz) return make_font(fn .. ":" .. sz) end,
		newSurface = function()
			return {
				erase = function() end,
				merge = function() end,
				glTexture = function() return {}, 64, 64 end,
			}
		end,
		getTextBlended = function() return true end,
		getBreakTextAllCharacter = function() return false end,
	}
	_G.game = {
		key = {
			findBoundKeys = function(_, k) return k end,
			formatKeyString = function(_, k) return k:gsub("HOTKEY_", "K") end,
		},
	}

	local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
	local actor = {
		changed = true,
		hotkey_page = 1,
		hotkey = {
			[1] = { "talent", "T_ONE" },
			[2] = { "talent", "T_TWO" },
			[3] = { "talent", "T_THREE" },
			[4] = { "talent", "T_FOUR" },
		},
		talents_cd = { T_THREE = 5 },
		getTalentFromId = function(_, tid) return { id = tid, display_entity = { id = tid } } end,
		isTalentCoolingDown = function(self, t) return self.talents_cd[t.id] end,
		getTalentCooldown = function() return 10 end,
		isTalentActive = function() return false end,
		preUseTalent = function() return true end,
	}

	local disp = HotkeysIconsDisplay.new(actor, 0, 0, 500, 64, nil, nil, 10, 40, 40)
	disp.mobile_slot_offset = 2

	draw_calls = 0
	disp:display()
	local first_calls = draw_calls
	assert_true(first_calls > 0, "initial display rasterizes hotkey texts")
	-- mobile_slot_offset = 2 skips slots 1 and 2, so first displayed item is slot 3!
	assert_eq(disp.items[1].i, 3, "mobile_slot_offset skips first 2 slots")
	assert_true(disp.items[1].gtxt ~= nil and disp.items[1].gtxt.fw ~= nil, "cooldown gtxt rendered with fw")

	-- Second display with identical state: 0 new font:draw calls!
	draw_calls = 0
	disp:display()
	assert_eq(draw_calls, 0, "second display hits text cache with 0 font:draw calls")

	-- Mutating returned gtxt must not corrupt cached entry
	disp.items[1].gtxt.custom_mut = 999
	disp:display()
	assert_eq(disp.items[1].gtxt.custom_mut, nil, "cached line returned as shallow copy")

	-- Changing screen_zoom invalidates cache
	config.settings.screen_zoom = 1.5
	draw_calls = 0
	disp:display()
	assert_eq(draw_calls, first_calls, "screen_zoom change invalidates hotkey text cache")

	-- resize() invalidates cache
	draw_calls = 0
	disp:resize(0, 0, 500, 64, 40, 40)
	disp:display()
	assert_eq(draw_calls, first_calls, "resize invalidates hotkey text cache")

	-- Eviction at 512 entries: push 520 distinct cooldown strings, ensure earliest is evicted
	draw_calls = 0
	for cd = 1, 520 do
		actor.talents_cd.T_THREE = cd
		disp:display()
	end
	assert_true(draw_calls >= 520 and draw_calls <= 540, "520 unique cooldowns miss (+ bounded keybind re-draws on FIFO wrap)")
	draw_calls = 0
	actor.talents_cd.T_THREE = 520
	disp:display()
	assert_eq(draw_calls, 0, "most recent cooldown still cached")
	actor.talents_cd.T_THREE = 1
	disp:display()
	assert_eq(draw_calls, 1, "oldest cooldown evicted past 512 limit")
	config.settings.screen_zoom = 1
end)

--------------------------------------------------------------------------------
-- 5. pre-init.lua: printlog 5000-entry ring buffer wrap & truncate
--------------------------------------------------------------------------------
test("pre-init.lua printlog ring buffer wraps at 5000 and truncates cleanly", function()
	local env = setmetatable({
		print = function() end,
		rng = { avg = function(a, b) return (a + b) / 2 end, range = function(a) return a end, normal = function(a) return a end },
		package = { path = "", moonpath = "" },
		math = math, os = os, pairs = pairs, ipairs = ipairs, tostring = tostring, table = table,
	}, { __index = _G })
	local chunk = assert(loadfile("game/loader/pre-init.lua"))
	setfenv(chunk, env)
	chunk()

	for i = 1, 5010 do
		env.print("line", i)
	end
	local log = env.get_printlog()
	assert_eq(#log, 5000, "ring buffer caps at 5000 entries")
	assert_eq(log[1][2], "11", "oldest surviving entry after 5010 prints is 11")
	assert_eq(log[5000][2], "5010", "newest entry is 5010")

	local count_ipairs = 0
	for _ in ipairs(log) do count_ipairs = count_ipairs + 1 end
	assert_eq(count_ipairs, 5000, "get_printlog returns plain array compatible with ipairs")

	env.truncate_printlog(10)
	local log2 = env.get_printlog()
	assert_eq(#log2, 10, "truncate_printlog(10) keeps newest 10")
	assert_eq(log2[1][2], "5001", "first after truncate(10) is 5001")
	assert_eq(log2[10][2], "5010", "last after truncate(10) is 5010")

	env.truncate_printlog(0)
	assert_eq(#env.get_printlog(), 0, "truncate_printlog(0) empties buffer")
end)

--------------------------------------------------------------------------------
-- 6. Map.lua: _check_entities source trie cache & hit_warning 500 ms rate limit
--------------------------------------------------------------------------------
test("Map _check_entities cache & hit_warning 500ms rate limit", function()
	-- Unstub engine.Map and load the real engine/Map.lua
	package.loaded["engine.Map"] = nil
	package.loaded["engine.Particles"] = {
		new = function(def, r, args, sh) return { def = def, r = r, args = args } end,
	}
	package.loaded["engine.MapEffect"] = {}
	package.loaded["engine.Tiles"] = {}

	local fake_time = 1000
	_G.core.game = { getTime = function() return fake_time end }
	local Map = require "engine.Map"

	-- Test hit_warning rate limit
	local m = setmetatable({
		particles = {},
		zdepth = 5,
		z_particles = { [4] = {} },
	}, { __index = Map })

	local e1 = m:particleEmitter(1, 1, 1, "hit_warning", { angle = 0 })
	assert_true(e1 ~= nil, "first hit_warning emitted")
	fake_time = 1200
	local e2 = m:particleEmitter(1, 1, 1, "hit_warning", { angle = 90 })
	assert_eq(e2, nil, "hit_warning within 500ms suppressed")
	local e_other = m:particleEmitter(1, 1, 1, "blood", {})
	assert_true(e_other ~= nil, "non-hit_warning particle unaffected")
	fake_time = 1500
	local e3 = m:particleEmitter(1, 1, 1, "hit_warning", { angle = 180 })
	assert_true(e3 ~= nil, "hit_warning emitted at +500ms")

	-- 32-bit wrap-around check
	fake_time = 4294967200
	assert_true(m:particleEmitter(1, 1, 1, "hit_warning") ~= nil, "emitted near 32-bit wrap")
	fake_time = 100 -- elapsed = (100 - 4294967200) % 2^32 = 196ms < 500ms
	assert_eq(m:particleEmitter(1, 1, 1, "hit_warning"), nil, "suppressed across 32-bit wrap")
	fake_time = 450 -- elapsed = 546ms >= 500ms
	assert_true(m:particleEmitter(1, 1, 1, "hit_warning") ~= nil, "emitted after 500ms across wrap")

	-- Test _check_entities source cache hit & 128-layout bound via updateMap
	local entity = {
		check = function(_, what) return what == "block_sight" end,
		getMapObjects = function() end,
		setupMinimapInfo = function() end,
	}
	local m2 = setmetatable({
		w = 4, h = 4,
		map = {},
		path_strings = {},
		path_strings_computed = {},
		_map = { setImportant = function() end, setGrid = function() end },
		_check_entities = {},
		_check_entities_store = {},
		_fovcache = {
			block_sight = { set = function() end },
			block_esp = { set = function() end },
			block_sense = { set = function() end },
		},
		updateMapDisplay = function() end,
	}, { __index = Map })

	m2.map[0] = { [1] = entity }
	m2:updateMap(0, 0)
	local fn1 = m2._check_entities[0]
	assert_true(type(fn1) == "function", "updateMap builds checker function")
	assert_eq(fn1(m2, 0, 0, "block_sight"), true, "checker function returns entity check result")

	m2.map[1] = { [1] = entity }
	m2:updateMap(1, 0)
	assert_eq(m2._check_entities[1], fn1, "identical layer layout reuses cached checker function")

	-- Exceed 128 distinct layouts to verify cache resets without error
	for i = 1, 135 do
		m2.map[2] = { [i] = entity }
		m2:updateMap(2, 0)
		assert_eq(m2._check_entities[2](m2, 2, 0, "block_sight"), true, "layout " .. i .. " works after cache reset")
	end
end)

--------------------------------------------------------------------------------
-- 7. Particles.lua & Shader.lua: bytecode cache isolation & cheat bypass
--------------------------------------------------------------------------------
test("Particles and Shader bytecode cache isolates environments and bypasses in cheat mode", function()
	local load_counts = {}
	local orig_loadfile = _G.loadfile
	_G.loadfile = function(path)
		load_counts[path] = (load_counts[path] or 0) + 1
		if path:find("missing") then return nil, "not found" end
		if path:find("/particles/") then
			return loadstring("base_size = (scale or 1) * 32; return {}, function() end, 1, 'particle', false")
		else
			return loadstring("return { frag = 'x', args = { val = arg_val or 0 } }")
		end
	end

	_G.fs = { exists = function(p) return not p:find("missing") end }
	_G.core.display.loadImage = function() return { glTexture = function() return {} end } end
	_G.core.particles = { newEmitter = function() return {} end }
	_G.core.shader = { active = function() return true end, allow = function() return true end }
	_G.table.serialize = function() return "" end
	package.loaded["engine.Map"].tile_w = 64
	package.loaded["engine.Map"].tile_h = 64

	package.loaded["engine.Particles"] = nil
	package.loaded["engine.Shader"] = nil
	local Particles = require "engine.Particles"
	local Shader = require "engine.Shader"

	config.settings.cheat = false
	local p1 = setmetatable({ def = "test_fx", args = { scale = 2 }, updateZoom = function() end }, { __index = Particles })
	p1:loaded()
	local p2 = setmetatable({ def = "test_fx", args = { scale = 3 }, updateZoom = function() end }, { __index = Particles })
	p2:loaded()
	assert_eq(load_counts["/data/gfx/particles/test_fx.lua"], 1, "Particles loadfile cached after first load")
	assert_eq(p1.args.base_size, 64, "p1 env isolated (scale=2)")
	assert_eq(p2.args.base_size, 96, "p2 env isolated (scale=3)")

	-- Cheat mode bypasses and clears cache
	config.settings.cheat = true
	local p3 = setmetatable({ def = "test_fx", args = { scale = 4 }, updateZoom = function() end }, { __index = Particles })
	p3:loaded()
	assert_eq(load_counts["/data/gfx/particles/test_fx.lua"], 2, "cheat mode bypasses Particles bytecode cache")
	config.settings.cheat = false

	-- Shader bytecode cache + missing fallback not cached as nil
	local seen_uniforms = {}
	local function make_shader(name, val)
		return setmetatable({
			name = name,
			totalname = name .. ":" .. tostring(val),
			args = { arg_val = val },
			createProgram = function() return { id = val } end,
			setUniform = function(_, k, v) seen_uniforms[#seen_uniforms + 1] = { k = k, v = v } end,
		}, { __index = Shader })
	end
	make_shader("my_shad", 10):loaded()
	make_shader("my_shad", 20):loaded()
	assert_eq(load_counts["/data/gfx/shaders/my_shad.lua"], 1, "Shader loadfile cached across totalnames")
	assert_eq(seen_uniforms[1].v, 10, "first shader env isolated")
	assert_eq(seen_uniforms[2].v, 20, "second shader env isolated")

	config.settings.cheat = true
	make_shader("my_shad", 30):loaded()
	assert_eq(load_counts["/data/gfx/shaders/my_shad.lua"], 2, "cheat mode bypasses Shader bytecode cache")
	config.settings.cheat = false

	_G.loadfile = orig_loadfile
end)

--------------------------------------------------------------------------------
-- 8. ActorInventory: compacts o.in_inven.id to numeric id after hook sees table
--------------------------------------------------------------------------------
test("ActorInventory compacts o.in_inven.id after hook sees original table id", function()
	package.loaded["engine.interface.ActorInventory"] = nil
	local ActorInventory = require "engine.interface.ActorInventory"

	local inven_tbl = { id = 3, max = 20 }
	local custom_tbl = { id = 99 }
	local hook_saw_id
	local actor = setmetatable({
		inven = { [3] = inven_tbl },
		triggerHook = function(_, h)
			hook_saw_id = h.o.in_inven.id
		end,
	}, { __index = ActorInventory })

	local item = {}
	actor:onAddObject(item, inven_tbl, 1)
	assert_eq(hook_saw_id, inven_tbl, "hook observed original table inven_id")
	assert_eq(item.in_inven.id, 3, "standard container compacted to numeric id 3")
	assert_eq(actor:getInven(item.in_inven.id), inven_tbl, "getInven resolves numeric id back to inven_tbl")

	-- Non-standard container (not in self.inven[id]) is NOT compacted
	local item2 = {}
	actor:onAddObject(item2, custom_tbl, 1)
	assert_eq(item2.in_inven.id, custom_tbl, "non-standard container left untouched")
end)

--------------------------------------------------------------------------------
-- 9. Particle forever=false fix & ShowChatLog scroll cache
--------------------------------------------------------------------------------
test("dreamhammer and notice_enemy particle scripts return forever=false", function()
	local env1 = setmetatable({ tx = 1, ty = 1, sx = 0, sy = 0, tile = "t" }, { __index = _G })
	local f1 = assert(loadfile("game/modules/tome/data/gfx/particles/dreamhammer.lua"))
	setfenv(f1, env1)
	local _, _, _, _, forever1 = f1()
	assert_eq(forever1, false, "dreamhammer.lua forever flag is false")

	local env2 = setmetatable({ rng = { float = function(a) return a end } }, { __index = _G })
	local f2 = assert(loadfile("game/modules/tome/data/gfx/particles/notice_enemy.lua"))
	setfenv(f2, env2)
	local _, _, _, _, forever2 = f2()
	assert_eq(forever2, false, "notice_enemy.lua forever flag is false")
end)

test("ShowChatLog:setScroll caches font:draw, invalidates on zoom/locale/style, and bypasses #UID:", function()
	local DialogStub = {}
	require("engine.class").make(DialogStub)
	package.loaded["engine.ui.Dialog"] = DialogStub
	package.loaded["engine.ui.Tab"] = {}
	package.loaded["engine.Mouse"] = {}
	package.loaded["engine.ui.Slider"] = {}
	local ShowChatLog = require "dialogs.ShowChatLog"

	local draw_count = 0
	local cur_style = "normal"
	local dlg = setmetatable({
		iw = 410,
		max = 4,
		max_display = 2,
		scrollbar = { max = 2 },
		line_size = setmetatable({}, { __mode = "k" }),
		lines = {
			{ str = "hello" },
			{ str = "world" },
			{ str = "中文日志" },
			{ str = "Saw #UID:42:hero# here!" },
		},
		font = {
			getStyle = function() return cur_style end,
			draw = function(_, s)
				draw_count = draw_count + 1
				return { { _tex = s, w = 50, h = 14, _tex_w = 64, _tex_h = 16 } }
			end,
		},
	}, { __index = ShowChatLog })

	config.settings.screen_zoom = 1
	config.settings.font_scale = 1
	config.settings.locale = "zh_hans"
	dlg:setScroll(0) -- draws lines 1..3 (breaks when #dlist > max_display=2)
	assert_eq(draw_count, 3, "initial setScroll(0) draws 3 visible lines")

	-- Scrolling to 1 shows lines 2..4: lines 2..3 hit cache, line 4 (#UID:) draws
	dlg:setScroll(1)
	assert_eq(draw_count, 4, "setScroll(1) caches lines 2..3 and draws #UID: line 4")

	-- Scroll back to 0 (all cached -> +0) then back to 1 (#UID: line 4 bypasses cache -> +1)
	dlg:setScroll(0)
	assert_eq(draw_count, 4, "setScroll(0) hits cache for lines 1..3")
	dlg:setScroll(1)
	assert_eq(draw_count, 5, "second visit to setScroll(1) bypasses cache for #UID: line 4")

	-- screen_zoom change invalidates cache (+3 draws for lines 1..3)
	config.settings.screen_zoom = 1.25
	dlg:setScroll(0)
	assert_eq(draw_count, 8, "screen_zoom change invalidates ShowChatLog cache")

	-- locale change invalidates cache (N165)
	config.settings.locale = "en_US"
	dlg:setScroll(0)
	assert_eq(draw_count, 11, "locale change invalidates ShowChatLog cache")

	-- font style change invalidates cache (N165)
	cur_style = "bold"
	dlg:setScroll(0)
	assert_eq(draw_count, 14, "font style change invalidates ShowChatLog cache")

	config.settings.screen_zoom = 1
	config.settings.locale = "zh_hans"
end)

--------------------------------------------------------------------------------
-- 10. N166/N167 regressions: Astar hex 6-neighbor, heap decrease-key, NaN guard
--------------------------------------------------------------------------------
test("Astar real 6-neighbor hex parity, explicit heap decrease-key, and all-NaN safe nil (N166/N167)", function()
	local Astar = require "engine.Astar"

	local function ref_calc(astar, sx, sy, tx, ty, heuristic, forbid_diagonals)
		local heur = heuristic or astar.heuristicCloserPath
		local start = astar:toSingle(sx, sy)
		local stop = astar:toSingle(tx, ty)
		local open = { [start] = true }
		local closed = {}
		local g_score = { [start] = 0 }
		heur(astar, sx, sy, sx, sy, tx, ty)
		local f_score = { [start] = heur(astar, sx, sy, sx, sy, tx, ty) }
		local came_from = {}
		local cache = astar.map._fovcache.path_caches[astar.actor:getPathString()]
		local function checkPos(node, nx, ny)
			local nnode = astar:toSingle(nx, ny)
			if not closed[nnode] and astar.map:isBound(nx, ny) and not cache:get(nx, ny) then
				local tent_g = g_score[node] + 1
				local better = false
				if not open[nnode] then open[nnode] = true; better = true
				elseif tent_g < g_score[nnode] then better = true end
				if better then
					came_from[nnode] = node
					g_score[nnode] = tent_g
					f_score[nnode] = tent_g + heur(astar, sx, sy, tx, ty, nx, ny)
				end
			end
		end
		while next(open) do
			local node, lowest = nil, math.huge
			local n = next(open)
			while n do
				if f_score[n] < lowest then node = n; lowest = f_score[n] end
				n = next(open, n)
			end
			if not node then return nil end
			if node == stop then return astar:createPath(came_from, stop) end
			open[node] = nil
			closed[node] = true
			local x, y = astar:toDouble(node)
			for _, coord in pairs(util.adjacentCoords(x, y, forbid_diagonals)) do
				checkPos(node, coord[1], coord[2])
			end
		end
	end

	-- 10a. Real 6-neighbor hex grid with obstacle wall across even/odd columns
	local W, H = 16, 16
	local blocked = {}
	for y = 0, H - 1 do
		if y ~= 12 then blocked[7 + y * W] = true end
	end
	local map = {
		w = W, h = H,
		isBound = function(self, x, y) return x >= 0 and y >= 0 and x < self.w and y < self.h end,
		_fovcache = { path_caches = { walk = { get = function(_, x, y) return blocked[x + y * W] == true end } } },
	}
	local actor = { getPathString = function() return "walk" end }
	local a = Astar.new(map, actor)

	hex_mode = true
	adj_calls = 0
	local hex_got = a:calc(1, 2, 13, 2, false, nil, nil, false)
	local hex_adj_calls = adj_calls
	local hex_exp = ref_calc(a, 1, 2, 13, 2, nil, false)
	hex_mode = false

	assert_true(hex_got ~= nil and hex_exp ~= nil, "6-neighbor hex path found")
	assert_true(hex_adj_calls > 10, "hex mode calls live parity-dependent adjacentCoords")
	assert_eq(#hex_got, #hex_exp, "hex path length matches reference")
	for i = 1, #hex_exp do
		assert_eq(hex_got[i].x, hex_exp[i].x, "hex x matches step " .. i)
		assert_eq(hex_got[i].y, hex_exp[i].y, "hex y matches step " .. i)
	end

	-- 10b. Explicit heap activation (open_count >= 64) + decrease-key re-relaxation
	local W2, H2 = 30, 30
	local blocked2 = {}
	for y = 2, 26 do blocked2[15 + y * W2] = true end
	local map2 = {
		w = W2, h = H2,
		isBound = function(self, x, y) return x >= 0 and y >= 0 and x < self.w and y < self.h end,
		_fovcache = { path_caches = { walk = { get = function(_, x, y) return blocked2[x + y * W2] == true end } } },
	}
	local a2 = Astar.new(map2, actor)

	-- Inadmissible heuristic with deep pocket scores + large open frontier (> 64)
	-- forces decrease-key on already-open nodes after the indexed heap is active.
	local heur_calls = 0
	local decrease_heur = function(_, _, _, tx, ty, cx, cy)
		heur_calls = heur_calls + 1
		if cx < 15 then return 0 end -- expands wide left side (> 64 open nodes)
		return math.abs(tx - cx) * 3 + math.abs(ty - cy) * 3
	end
	local dk_got = a2:calc(5, 14, 24, 14, false, decrease_heur, nil, true)
	local dk_exp = ref_calc(a2, 5, 14, 24, 14, decrease_heur, true)
	assert_true(heur_calls > 200, "large frontier expanded well past HEAP_THRESHOLD=64")
	assert_true(dk_got ~= nil and dk_exp ~= nil, "decrease-key path found")
	assert_eq(#dk_got, #dk_exp, "decrease-key heap path length matches reference")
	for i = 1, #dk_exp do
		assert_eq(dk_got[i].x, dk_exp[i].x, "decrease-key x matches step " .. i)
		assert_eq(dk_got[i].y, dk_exp[i].y, "decrease-key y matches step " .. i)
	end

	-- 10c. All-NaN heuristic safely returns nil instead of open[nil] = nil (N166)
	local nan_heur = function() return 0 / 0 end
	local nan_res = a2:calc(1, 1, 3, 3, false, nan_heur, nil, false)
	assert_eq(nan_res, nil, "all-NaN heuristic safely returns nil")
end)

--------------------------------------------------------------------------------
-- 11. N167 regressions: nested loadReal delayLoad & cross-version save round-trip
--------------------------------------------------------------------------------
test("Savefile nested loadReal delayLoad matches table.insert(1, o) order exactly (N167)", function()
	local Savefile = require "engine.Savefile"
	local class = require "engine.class"

	local orig_class_load = class.load
	local sf = Savefile.new("nested_delay")
	sf.delayLoad = { "PRE1", "PRE2" }

	_G.fs = {
		open = function(path)
			return {
				_read = false,
				read = function(self)
					if self._read then return nil end
					self._read = true
					return path
				end,
				close = function() end,
			}
		end,
	}

	class.load = function(content)
		if content:find("outer") then
			sf:addDelayLoad("O1")
			sf:loadReal("inner")
			sf:addDelayLoad("O2")
			return { tag = "outer" }
		else
			sf:addDelayLoad("I1")
			sf:addDelayLoad("I2")
			return { tag = "inner" }
		end
	end

	local res = sf:loadReal("outer")
	class.load = orig_class_load

	assert_eq(res.tag, "outer", "outer object loaded")
	-- Original sequence of table.insert(q, 1, x): O1, I1, I2, O2
	local expected = { "O2", "I2", "I1", "O1", "PRE1", "PRE2" }
	assert_eq(#sf.delayLoad, #expected, "nested delayLoad length matches")
	for i = 1, #expected do
		assert_eq(sf.delayLoad[i], expected[i], "nested delayLoad[" .. i .. "] matches")
	end
end)

test("Savefile + class.load cross-version round-trip (legacy long names + short decimal + mixed) (N167)", function()
	local Savefile = require "engine.Savefile"
	local class = require "engine.class"

	_G.core.serial = _G.core.serial or {}
	_G.core.serial.checkFormat = function() return true end

	-- Minimal class registered in package.loaded for class.load()
	local DummyNPC = { __CLASSNAME = "test.DummyNPC" }
	class.make(DummyNPC)
	package.loaded["test.DummyNPC"] = DummyNPC

	local function make_mem_fs(files)
		return {
			open = function(path)
				local data = files[path]
				if not data then return nil end
				return {
					_done = false,
					read = function(self)
						if self._done then return nil end
						self._done = true
						return data
					end,
					close = function() end,
				}
			end,
		}
	end

	-- 11a. Legacy save using long hex names + new short decimal names mixed together
	local sf = Savefile.new("crossver")
	local prefix = sf.load_dir
	local npc_new_a = { __CLASSNAME = "test.DummyNPC" }
	local npc_new_b = { __CLASSNAME = "test.DummyNPC" }
	local main_stub = { __CLASSNAME = "test.DummyNPC" }
	sf.current_save_main = main_stub
	local name_a = sf:getFileName(npc_new_a)
	local name_b = sf:getFileName(npc_new_b)
	assert_eq(name_a, "1", "new short decimal name 1")
	assert_eq(name_b, "2", "new short decimal name 2")

	local legacy_name = "test.DummyNPC-0xdeadbeef"
	local mem_files = {
		[prefix .. "main"] = string.format(
			'd = { __CLASSNAME = "test.DummyNPC", tag = "root", old_ref = loadObject(%q), new_a = loadObject(%q), new_b = loadObject(%q) }\nreturn d',
			legacy_name, name_a, name_b
		),
		[prefix .. legacy_name] = 'd = { __CLASSNAME = "test.DummyNPC", tag = "legacy_npc" }\nreturn d',
		[prefix .. name_a] = 'd = { __CLASSNAME = "test.DummyNPC", tag = "new_npc_1" }\nreturn d',
		[prefix .. name_b] = 'd = { __CLASSNAME = "test.DummyNPC", tag = "new_npc_2" }\nreturn d',
	}
	_G.fs = make_mem_fs(mem_files)
	Savefile:setCurrent(sf)

	local loaded_root = sf:loadReal("main")
	assert_eq(loaded_root.tag, "root", "main loaded")
	assert_eq(loaded_root.old_ref.tag, "legacy_npc", "legacy long-named object resolved")
	assert_eq(loaded_root.new_a.tag, "new_npc_1", "short decimal '1' resolved without cross-write")
	assert_eq(loaded_root.new_b.tag, "new_npc_2", "short decimal '2' resolved without cross-write")
	assert_true(loaded_root.old_ref ~= loaded_root.new_a and loaded_root.new_a ~= loaded_root.new_b, "all 3 distinct objects preserved")
	package.loaded["test.DummyNPC"] = nil
end)

--------------------------------------------------------------------------------
-- 12. N167 regression: Game:onSavefilePushed same-tick coalescing
--------------------------------------------------------------------------------
test("Game:onSavefilePushed coalesces same-tick zone/level saves and fires again next tick (N167)", function()
	local f = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local src = f:read("*a")
	f:close()
	local snippet = assert(
		src:match("(local latest_save_tokens.-function _M:onSavefilePushed.-\nend)\n"),
		"onSavefilePushed snippet not found in Game.lua"
	)
	local M = {}
	local env = setmetatable({
		_M = M,
		config = { settings = { cheat = false } },
		setmetatable = setmetatable,
	}, { __index = _G })
	local chunk = assert(loadstring(snippet, "@Game_onSavefilePushed"))
	setfenv(chunk, env)
	chunk()

	local saves = 0
	local g = {
		on_tick_end = { fcts = {} },
		onTickEnd = function(self, fn)
			local q = (self.on_tick_end_custom or self.on_tick_end).fcts
			q[#q + 1] = fn
		end,
		saveGame = function() saves = saves + 1 end,
	}
	local function run_tick()
		local q = g.on_tick_end.fcts
		g.on_tick_end.fcts = {}
		for i = 1, #q do q[i]() end
	end

	-- Tick 1: multiple zone/level pushes coalesce into 1 saveGame()
	M.onSavefilePushed(g, "s", "zone")
	M.onSavefilePushed(g, "s", "level")
	M.onSavefilePushed(g, "s", "zone")
	M.onSavefilePushed(g, "s", "world") -- ignored kind
	run_tick()
	assert_eq(saves, 1, "3 same-tick zone/level pushes coalesced to 1 saveGame()")

	-- Tick 2: next tick triggers saveGame() normally
	M.onSavefilePushed(g, "s", "level")
	run_tick()
	assert_eq(saves, 2, "next tick triggers saveGame() again")

	-- Cheat mode suppresses saveGame()
	env.config.settings.cheat = true
	M.onSavefilePushed(g, "s", "zone")
	run_tick()
	assert_eq(saves, 2, "cheat mode suppresses onSavefilePushed saveGame()")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_passed, scenarios_failed, passed, failed))
if failed > 0 then os.exit(1) end
