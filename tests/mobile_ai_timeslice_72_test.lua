-- Regression & equivalence tests for Batch 72:
-- 1. Mobile cooperative tick time-slicing (GameEnergyBased + GameTurnBased + Level + Game)
--    - 60-monster + 2-sublevel + global-entities strict equivalence (unsliced vs multi-slice)
--    - Mid-tick death (earlier/self/later), mid-tick summon (addEntity after), tick_loopback
--    - Trailing-entity removal between slices never wraps around to index 1
--    - Level change mid-slice safely clears stale cursor
--    - Budget selection (8 ms @ >=90 FPS, 12 ms @ <90 FPS, nil on desktop & bg checkpoint)
--    - Game.lua invariants: delayed logs only on completion, getAutoExploreBurstState,
--      onAppBackground skip, Game:loaded() cleanup
-- 2. ActorProject: lazy state table (0 alloc for function damtype, shared 1 table for non-fn)
--    + constant no_corner_block function (zero FNEW closure)
-- 3. Actor:canSee: default "nil/nil" fast key cache parity + non-default key isolation
-- 4. ActorAI:aiTalentTactics: cache read/write parity with callback mutation & aiDHash invalidation

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/thirdparty/?.lua;" .. package.path

local passed = 0
local failed = 0

local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

local function readFile(path)
	local f = assert(io.open(path, "rb"))
	local s = f:read("*a")
	f:close()
	return s
end

-- Helper: table.clone used by GameEnergyBased
function table.clone(t)
	local n = {}
	for k, v in pairs(t) do n[k] = v end
	return n
end

-- ============================================================================
-- 1. Mobile cooperative tick time-slicing: strict equivalence with 60 monsters
-- ============================================================================
do
	local mock_clock = 1000
	local is_mobile = false
	local mock_cfg = { settings = { display_fps = 120 } }
	local mock_pipe = { _bg_checkpoint_mode = false, saving = false, pipe = {} }
	local engine_game_tick_calls = 0

	_G.util = {
		isMobileUI = function() return is_mobile end,
		bound = function(v, lo, hi)
			if v < lo then return lo end
			if v > hi then return hi end
			return v
		end,
	}
	_G.config = mock_cfg
	_G.savefile_pipe = mock_pipe
	_G.core = {
		game = {
			getTime = function() return mock_clock end,
			checkError = function() return nil end,
		},
	}

	-- Minimal engine.Game stub (tracks how many times engine.Game.tick runs)
	local EngineGameStub = {}
	EngineGameStub.__index = EngineGameStub
	function EngineGameStub:init()
		self.__coroutines = {}
	end
	function EngineGameStub:loaded() end
	function EngineGameStub:tick()
		engine_game_tick_calls = engine_game_tick_calls + 1
	end

	package.loaded["engine.Game"] = EngineGameStub
	_G.engine = { Game = EngineGameStub }
	package.loaded["engine.Map"] = {}
	package.loaded["engine.GameEnergyBased"] = nil
	package.loaded["engine.GameTurnBased"] = nil
	package.loaded["engine.Level"] = nil

	local GameEnergyBased = require("engine.GameEnergyBased")
	local GameTurnBased = require("engine.GameTurnBased")
	local Level = require("engine.Level")
	_G.engine.GameEnergyBased = GameEnergyBased
	_G.engine.GameTurnBased = GameTurnBased

	-- Extract production Game:tick() body from game/modules/tome/class/Game.lua
	local game_src = readFile("game/modules/tome/class/Game.lua")
	local gt_start = assert(game_src:find("function _M:tick()", 1, true))
	local gt_end = assert(game_src:find("\n-- Game Log management functions:", gt_start, true))
	local gt_env = setmetatable({
		_M = {}, Checkpoint = require "class.MobileCheckpoint",
		engine = { Game = EngineGameStub, GameTurnBased = GameTurnBased },
		savefile_pipe = mock_pipe,
	}, { __index = _G })
	local gt_chunk = assert(loadstring(game_src:sub(gt_start, gt_end - 1), "Game_tick_72"))
	setfenv(gt_chunk, gt_env)
	gt_chunk()
	local prod_game_tick = gt_env._M.tick

	-- Extract production getAutoExploreBurstState() & onAppBackground()
	local ae_start = assert(game_src:find("function _M:getAutoExploreBurstState()", 1, true))
	local ae_end = assert(game_src:find("\nfunction _M:shakeScreen(", ae_start, true))
	local ae_env = setmetatable({ _M = {} }, { __index = _G })
	local ae_chunk = assert(loadstring(game_src:sub(ae_start, ae_end - 1), "Game_ae_72"))
	setfenv(ae_chunk, ae_env)
	ae_chunk()
	local prod_autoexplore = ae_env._M.getAutoExploreBurstState

	local bg_start = assert(game_src:find("function _M:onAppBackground()", 1, true))
	local bg_end = assert(game_src:find("\n--- Take a screenshot", bg_start, true))
	local bg_env = setmetatable({ _M = {}, savefile_pipe = mock_pipe, Checkpoint = require "class.MobileCheckpoint" }, { __index = _G })
	local bg_chunk = assert(loadstring(game_src:sub(bg_start, bg_end - 1), "Game_bg_72"))
	setfenv(bg_chunk, bg_env)
	bg_chunk()
	local prod_onAppBackground = bg_env._M.onAppBackground

	-- Deterministic scenario builder: 60 main-level actors + 2 sublevels (8 each) + 5 global entities
	local function runScenario(mobile_mode, fps_setting, do_mid_turn_mutations)
		is_mobile = mobile_mode
		mock_cfg.settings.display_fps = fps_setting
		mock_clock = 1000
		engine_game_tick_calls = 0

		local g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		g.getAutoExploreBurstState = prod_autoexplore
		g.onAppBackground = prod_onAppBackground

		local events = {}
		local delayed_flushes = {}
		local pending_msgs = {}
		local pending_dmgs = {}
		local on_turn_calls = 0
		local target_on_tick_calls = 0

		function g:targetOnTick() target_on_tick_calls = target_on_tick_calls + 1 end
		function g:onTickEndExists() return false end
		function g:getPlayer() return self.player end
		function g:displayDelayedLogMessages()
			if #pending_msgs > 0 then
				delayed_flushes[#delayed_flushes + 1] = "M:" .. table.concat(pending_msgs, ",")
				pending_msgs = {}
			end
		end
		function g:displayDelayedLogDamage()
			if #pending_dmgs > 0 then
				delayed_flushes[#delayed_flushes + 1] = "D:" .. table.concat(pending_dmgs, ",")
				pending_dmgs = {}
			end
		end
		function g:onTurn()
			on_turn_calls = on_turn_calls + 1
			events[#events + 1] = "onTurn:" .. tostring(self.turn)
		end

		local main_lvl = Level.new(1, {})
		local sub1 = Level.new(1, {})
		local sub2 = Level.new(1, {})
		main_lvl:addSublevel("s1", sub1)
		main_lvl:addSublevel("s2", sub2)
		g.level = main_lvl

		local actors_by_uid = {}
		local function makeActor(uid, start_energy, start_base, cost_ms, hook)
			local a = {
				uid = uid,
				name = "mob_" .. tostring(uid),
				energy = { value = start_energy, mod = 1, used = false },
				energyBase = start_base,
				global_speed = 1,
				canAct = function() return false end, -- mirror ToME4 Actor (ticked by Level, not game.entities)
				enoughEnergy = function(self) return self.energy.value >= 1000 end,
				actBase = function(self)
					self.energyBase = self.energyBase - 1000
					events[#events + 1] = "base:" .. tostring(self.uid)
				end,
				act = function(self, gm)
					mock_clock = mock_clock + cost_ms
					self.energy.value = self.energy.value - 1000
					self.energy.used = true
					events[#events + 1] = "act:" .. tostring(self.uid) .. ":" .. tostring(self.energy.value)
					pending_msgs[#pending_msgs + 1] = tostring(self.uid)
					pending_dmgs[#pending_dmgs + 1] = tostring(self.uid * 10)
					if hook then hook(self, gm) end
				end,
			}
			actors_by_uid[uid] = a
			return a
		end

		-- Create 60 main-level monsters with realistic mid-turn deaths, summons, and tick_loopback
		local summoned_done = false
		for uid = 1, 60 do
			local hook = nil
			if do_mid_turn_mutations then
				if uid == 12 then
					-- Self-death during act()
					hook = function(self)
						if main_lvl:hasEntity(self) then
							main_lvl:removeEntity(self)
							events[#events + 1] = "died_self:12"
						end
					end
				elseif uid == 18 then
					-- Kill an earlier entity (#5) AND a later entity (#40)
					hook = function()
						if main_lvl:hasEntity(actors_by_uid[5]) then
							main_lvl:removeEntity(actors_by_uid[5])
							events[#events + 1] = "killed:5"
						end
						if main_lvl:hasEntity(actors_by_uid[40]) then
							main_lvl:removeEntity(actors_by_uid[40])
							events[#events + 1] = "killed:40"
						end
					end
				elseif uid == 25 then
					-- Summon a brand-new monster right after #25 (tests Level.addEntity after + last_iteration.i)
					hook = function(self)
						if not summoned_done then
							summoned_done = true
							local sm = makeActor(999, 1000, 900, 2)
							main_lvl:addEntity(sm, self)
							events[#events + 1] = "summoned:999"
						end
					end
				elseif uid == 35 then
					-- Request tick_loopback once during turn 1
					hook = function(_, gm)
						if gm.turn == 0 and not gm._did_loopback_test then
							gm._did_loopback_test = true
							gm.tick_loopback = true
							events[#events + 1] = "req_loopback:35"
						end
					end
				end
			end
			local e = makeActor(uid, 950 + (uid % 3) * 50, 900, 2, hook)
			main_lvl:addEntity(e)
		end

		-- 2 sublevels with 8 actors each
		for uid = 101, 108 do sub1:addEntity(makeActor(uid, 950, 900, 2)) end
		for uid = 201, 208 do sub2:addEntity(makeActor(uid, 950, 900, 2)) end

		-- 5 global game.entities (canAct == true)
		local global_refs = {}
		for uid = 301, 305 do
			local ge = makeActor(uid, 950, 900, 1)
			ge.canAct = function() return true end
			global_refs[#global_refs + 1] = ge
			g:addEntity(ge)
		end

		local outer_ticks = 0
		local sliced_frames = 0
		local saw_ae_blocked = false
		local saw_bg_blocked = false
		local bg_requests = 0
		g.saveGame = function() bg_requests = bg_requests + 1 end
		local max_single_slice_ms = 0

		-- Run until 2 logical turns complete (turn 0 -> loopback -> turn 1 -> turn 2)
		while g.turn < 2 and outer_ticks < 200 do
			outer_ticks = outer_ticks + 1
			local t0 = mock_clock
			local ret = g:tick()
			local dt = mock_clock - t0
			if dt > max_single_slice_ms then max_single_slice_ms = dt end
			if g._tick_time_sliced then
				sliced_frames = sliced_frames + 1
				check(ret == false, "Sliced Game:tick() must return false so C renders a frame")
				-- Check auto-explore burst blocked during slice
				g.player = { dead = false, x = 1, y = 1, running = { explore = true } }
				g.level.map = {}
				local ae_ok = g:getAutoExploreBurstState()
				if ae_ok == false then saw_ae_blocked = true end
				-- Check onAppBackground skips checkpoint during slice
				g.save_name = "bench_save"
				assert(type(g.turn) == "number" and g.player and g.level)
				if g:onAppBackground() == false then saw_bg_blocked = true end
				assert(bg_requests == 0, "slice cannot invoke saveGame")
				g.player = nil
			end
		end

		local final_energies = {}
		for uid = 1, 60 do
			if actors_by_uid[uid] then
				final_energies[uid] = actors_by_uid[uid].energy.value .. "/" .. actors_by_uid[uid].energyBase
			end
		end

		return {
			turn = g.turn,
			on_turn_calls = on_turn_calls,
			engine_game_tick_calls = engine_game_tick_calls,
			target_on_tick_calls = target_on_tick_calls,
			events = table.concat(events, "|"),
			delayed_flushes = table.concat(delayed_flushes, "||"),
			final_energies = table.concat(final_energies, ","),
			outer_ticks = outer_ticks,
			sliced_frames = sliced_frames,
			saw_ae_blocked = saw_ae_blocked,
			saw_bg_blocked = saw_bg_blocked,
			max_single_slice_ms = max_single_slice_ms,
			g = g,
		}
	end

	local base = runScenario(false, 120, true)
	local mob120 = runScenario(true, 120, true)
	local mob60 = runScenario(true, 60, true)

	check(base.sliced_frames == 0 and base.outer_ticks == 1,
		"Desktop never slices: completes turn + loopback in 1 outer tick (got " .. tostring(base.outer_ticks) .. ")")
	check(mob120.sliced_frames >= 8,
		"Mobile 120 FPS slices heavy 60-monster turn into >=8 slices (got " .. tostring(mob120.sliced_frames) .. ")")
	check(mob60.sliced_frames >= 5 and mob60.sliced_frames < mob120.sliced_frames,
		"Mobile 60 FPS uses 12 ms budget (fewer slices than 8 ms @ 120 FPS: " .. tostring(mob60.sliced_frames) .. " vs " .. tostring(mob120.sliced_frames) .. ")")
	check(mob120.max_single_slice_ms <= 14 and mob60.max_single_slice_ms <= 18,
		"Mobile slice duration bounded near budget + tail entities (120Hz max=" .. tostring(mob120.max_single_slice_ms) .. "ms, 60Hz max=" .. tostring(mob60.max_single_slice_ms) .. "ms)")

	-- STRICT 100% EQUIVALENCE CHECKS (Desktop baseline vs Mobile 120Hz vs Mobile 60Hz)
	check(mob120.turn == base.turn and mob60.turn == base.turn and base.turn == 2,
		"Exact game.turn equivalence across desktop, mobile 120Hz, mobile 60Hz")
	check(mob120.on_turn_calls == base.on_turn_calls and mob60.on_turn_calls == base.on_turn_calls,
		"Exact onTurn() count equivalence")
	check(mob120.engine_game_tick_calls == base.engine_game_tick_calls and mob60.engine_game_tick_calls == base.engine_game_tick_calls,
		"engine.Game.tick() runs exact same number of times (once per logical tick, never repeated per slice)")
	check(mob120.target_on_tick_calls == base.target_on_tick_calls and mob60.target_on_tick_calls == base.target_on_tick_calls,
		"targetOnTick() runs exact same number of times (once per logical tick)")
	check(mob120.events == base.events and mob60.events == base.events,
		"100% IDENTICAL ordered entity action log (60 main + 16 sublevel + 5 global + deaths + summon + loopback)")
	check(mob120.final_energies == base.final_energies and mob60.final_energies == base.final_energies,
		"100% IDENTICAL final energy/energyBase values across all 60 actors")
	check(mob120.delayed_flushes == base.delayed_flushes and mob60.delayed_flushes == base.delayed_flushes,
		"100% IDENTICAL merged delayed message & damage log flushes")
	check(mob120.saw_ae_blocked and mob120.saw_bg_blocked,
		"During slice: getAutoExploreBurstState returns false and onAppBackground skips checkpoint")

	-- Test trailing-entity removal between slices NEVER wraps around to index 1!
	do
		is_mobile = true
		mock_cfg.settings.display_fps = 120
		mock_clock = 1000
		local g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		local lvl = Level.new(1, {})
		g.level = lvl
		local acted = {}
		local mobs = {}
		for uid = 1, 10 do
			local m = {
				uid = uid,
				energy = { value = 1000, mod = 1 },
				canAct = function() return false end,
				act = function(self)
					mock_clock = mock_clock + 5
					self.energy.value = self.energy.value - 1000
					acted[#acted + 1] = self.uid
				end,
			}
			mobs[uid] = m
			lvl:addEntity(m)
		end
		-- Slice 1: runs uid 1, 2 (10 ms >= 8 ms) and yields at i = 2
		g:tick()
		check(g._tick_time_sliced == true and #acted == 2 and acted[1] == 1 and acted[2] == 2,
			"Trailing-removal test: slice 1 yielded after uid 2")
		-- Remove ALL remaining entities (uid 3..10) between slices!
		for uid = 3, 10 do lvl:removeEntity(mobs[uid]) end
		-- Slice 2: resuming must finish turn cleanly WITHOUT wrapping around to re-run uid 1 or 2!
		g:tick()
		check(g._tick_time_sliced == nil and g.turn == 1 and #acted == 2,
			"Trailing-removal between slices finishes cleanly without wrap-around re-execution (acted=" .. tostring(#acted) .. ")")
	end

	-- Test mid-slice level change resets stale slice cleanly & Game:loaded() clears slice state
	do
		is_mobile = true
		mock_cfg.settings.display_fps = 120
		mock_clock = 1000
		local g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		local lvl1 = Level.new(1, {})
		local lvl2 = Level.new(2, {})
		g.level = lvl1
		local lvl2_acted = 0
		for uid = 1, 6 do
			lvl1:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self) mock_clock = mock_clock + 5; self.energy.value = self.energy.value - 1000 end,
			})
		end
		lvl2:addEntity({
			uid = 50, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) lvl2_acted = lvl2_acted + 1; self.energy.value = self.energy.value - 1000 end,
		})
		g:tick()
		check(g._tick_time_sliced == true and lvl1.last_iteration ~= nil, "Slice active on lvl1")
		-- Switch level externally
		g.level = lvl2
		g:tick()
		check(g._tick_time_sliced == nil and lvl1.last_iteration == nil and lvl2_acted == 1 and g.turn == 1,
			"Level switch mid-slice clears stale cursor on lvl1 and runs lvl2 cleanly")

		-- GameEnergyBased:loaded() clears any transient slice fields
		g._tick_time_sliced = true
		g._tick_slice_state = { phase = "main", mainlev = lvl2 }
		g:loaded()
		check(g._tick_time_sliced == nil and g._tick_slice_state == nil,
			"GameEnergyBased:loaded() clears transient slice state")
	end

	-- Budget helper check (bg checkpoint mode & _tick_slice_disabled disable slicing)
	do
		local g = GameTurnBased.new(nil, 1000, 100)
		is_mobile = true
		mock_cfg.settings.display_fps = 120
		check(g:getMobileTickSliceBudgetMs() == 8, "Budget is 8 ms at 120 FPS")
		mock_cfg.settings.display_fps = 90
		check(g:getMobileTickSliceBudgetMs() == 8, "Budget is 8 ms at 90 FPS")
		mock_cfg.settings.display_fps = 60
		check(g:getMobileTickSliceBudgetMs() == 12, "Budget is 12 ms at 60 FPS")
		g._tick_slice_disabled = true
		check(g:getMobileTickSliceBudgetMs() == nil, "Budget is nil while _tick_slice_disabled is set")
		g._tick_slice_disabled = nil
		mock_pipe._bg_checkpoint_mode = true
		check(g:getMobileTickSliceBudgetMs() == nil, "Budget is nil during headless bg checkpoint")
		mock_pipe._bg_checkpoint_mode = false
		is_mobile = false
		check(g:getMobileTickSliceBudgetMs() == nil, "Budget is nil on desktop")
	end

	-- ========================================================================
	-- 1B. Batch 72r Guard: R1-B1 complete-turn save boundary (Game:saveGame)
	-- ========================================================================
	do
		local sg_start = assert(game_src:find("function _M:saveGame()", 1, true))
		local sg_end = assert(game_src:find("\n--- Safe-point main-thread background checkpoint save", sg_start, true))
		local push_snapshots = {}
		local save_pipe = {
			_bg_checkpoint_mode = false,
			saving = false,
			pipe = {},
			push = function(_, name, kind, gm, _, _, opts)
				push_snapshots[#push_snapshots + 1] = {
					name = name,
					kind = kind,
					sliced = gm._tick_time_sliced,
					slice_state = gm._tick_slice_state,
					slice_disabled = gm._tick_slice_disabled,
					turn = gm.turn,
					last_iter = gm.level and gm.level.last_iteration,
					opts = opts,
				}
				return true
			end,
		}
		local sg_env = setmetatable({
			_M = {},
			savefile_pipe = save_pipe,
			config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
			engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
		}, { __index = _G })
		local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r"))
		setfenv(sg_chunk, sg_env)
		sg_chunk()
		local prod_saveGame = sg_env._M.saveGame

		is_mobile = true
		mock_cfg.settings.display_fps = 120
		mock_clock = 1000
		local g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		g.saveGame = prod_saveGame
		g.save_name = "test_b1"
		g.log = function() end
		local acted = {}
		local flushes = 0
		function g:targetOnTick() end
		function g:onTickEndExists() return false end
		function g:getPlayer() return nil end
		function g:registerHighscore() end
		function g:displayDelayedLogMessages() flushes = flushes + 1 end
		function g:displayDelayedLogDamage() end
		local lvl = Level.new(1, {})
		g.level = lvl
		for uid = 1, 10 do
			lvl:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self)
					mock_clock = mock_clock + 5
					self.energy.value = self.energy.value - 1000
					acted[#acted + 1] = self.uid
				end,
			})
		end

		-- Slice 1 yields after uid 2
		g:tick()
		check(g._tick_time_sliced == true and #acted == 2 and g.turn == 0,
			"R1-B1 setup: mid-slice yielded after 2/10 entities")

		-- Background checkpoint mode skips without blocking or pushing
		save_pipe._bg_checkpoint_mode = true
		g:saveGame()
		check(#push_snapshots == 0 and g._tick_time_sliced == true and #acted == 2,
			"R1-B1: saveGame() in _bg_checkpoint_mode skips cleanly during active slice")
		save_pipe._bg_checkpoint_mode = false

		-- Normal/menu/exit saveGame() synchronously completes pending slice BEFORE push
		g:saveGame()
		local snap = push_snapshots[1]
		check(#push_snapshots == 1 and snap ~= nil
			and snap.sliced == nil and snap.slice_state == nil and snap.slice_disabled == nil
			and snap.last_iter == nil and snap.turn == 1 and #acted == 10 and flushes == 1,
			"R1-B1: normal saveGame() finishes pending slice (all 10 acted, turn=1, clean cursor, logs flushed) before savefile_pipe:push")
	end

	-- ========================================================================
	-- 1C. Batch 72r Guard: R1-M1 / R2-M1 paused vs _tick_time_sliced & Party:setPlayer
	-- ========================================================================
	do
		-- Subtest 2a: external paused=true while player lacks energy -> auto-unpause, resume, 0 dup engine.Game.tick
		is_mobile = true
		mock_cfg.settings.display_fps = 120
		mock_clock = 1000
		engine_game_tick_calls = 0
		local g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		local acted = {}
		local flushes = 0
		g.player = { enoughEnergy = function() return false end }
		function g:targetOnTick() end
		function g:onTickEndExists() return false end
		function g:getPlayer() return self.player end
		function g:displayDelayedLogMessages() flushes = flushes + 1 end
		function g:displayDelayedLogDamage() end
		local lvl = Level.new(1, {})
		g.level = lvl
		for uid = 1, 6 do
			lvl:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self) mock_clock = mock_clock + 5; self.energy.value = self.energy.value - 1000; acted[#acted + 1] = self.uid end,
			})
		end
		g:tick()
		check(g._tick_time_sliced == true and engine_game_tick_calls == 1 and #acted == 2,
			"R1-M1/2a setup: yielded at 2/6 with 1 engine.Game.tick")
		g.paused = true
		while g.turn < 1 do g:tick() end
		check(g.paused == false and g._tick_time_sliced == nil and #acted == 6 and engine_game_tick_calls == 1 and flushes == 1,
			"R1-M1/2a: external pause with low-energy player auto-unpauses and finishes slice with 0 duplicate engine.Game.tick")

		-- Subtest 2b: external paused=true while player HAS energy -> clears _tick_time_sliced, preserves last_iteration
		mock_clock = 1000
		engine_game_tick_calls = 0
		g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		acted = {}
		flushes = 0
		g.player = { enoughEnergy = function() return true end }
		function g:targetOnTick() end
		function g:onTickEndExists() return false end
		function g:getPlayer() return self.player end
		function g:displayDelayedLogMessages() flushes = flushes + 1 end
		function g:displayDelayedLogDamage() end
		lvl = Level.new(1, {})
		g.level = lvl
		for uid = 1, 6 do
			lvl:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self) mock_clock = mock_clock + 5; self.energy.value = self.energy.value - 1000; acted[#acted + 1] = self.uid end,
			})
		end
		g:tick()
		check(g._tick_time_sliced == true and #acted == 2, "R1-M1/2b setup: yielded at 2/6")
		g.paused = true
		local paused_ret = g:tick()
		check(g.paused == true and g._tick_time_sliced == nil and lvl.last_iteration ~= nil
			and lvl.last_iteration.i == 2 and flushes == 1 and paused_ret ~= false,
			"R1-M1/2b: genuine pause drops _tick_time_sliced, keeps last_iteration cursor, flushes logs, does not return false")
		-- Unpause and finish remaining entities without re-running 1..2
		g.paused = false
		while g.turn < 1 do g:tick() end
		check(#acted == 6 and acted[1] == 1 and acted[3] == 3 and acted[6] == 6 and g._tick_time_sliced == nil,
			"R1-M1/2b: unpausing continues from entity 3..6 with zero duplicate runs")

		-- Subtest 2c: monster kills player (sets paused=true) during slice 2 -> immediately clears _tick_time_sliced
		mock_clock = 1000
		g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		acted = {}
		flushes = 0
		g.player = { enoughEnergy = function() return true end }
		function g:targetOnTick() end
		function g:onTickEndExists() return false end
		function g:getPlayer() return self.player end
		function g:displayDelayedLogMessages() flushes = flushes + 1 end
		function g:displayDelayedLogDamage() end
		lvl = Level.new(1, {})
		g.level = lvl
		for uid = 1, 6 do
			lvl:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self, gm)
					mock_clock = mock_clock + 5
					self.energy.value = self.energy.value - 1000
					acted[#acted + 1] = self.uid
					if self.uid == 3 then gm.paused = true end -- player killed / paused mid-slice 2
				end,
			})
		end
		g:tick() -- slice 1: uid 1, 2
		local kill_ret = g:tick() -- slice 2: uid 3 sets paused=true
		check(g.paused == true and g._tick_time_sliced == nil and flushes == 1 and kill_ret ~= false and #acted == 3,
			"R1-M1/2c: mid-slice pause/death in tickLevel clears _tick_time_sliced immediately and flushes delayed logs")

		-- Subtest 2d: Party:setPlayer() completes pending slice before switching controlled actor
		local party_src = readFile("game/modules/tome/class/Party.lua")
		local sp_start = assert(party_src:find("function _M:setPlayer(actor, bypass)", 1, true))
		local sp_end = assert(party_src:find("\nfunction _M:findSuitablePlayer(", sp_start, true))
		local sp_env = setmetatable({
			_M = {},
			_t = function(s) return s end,
			Map = { setViewerActor = function() end },
			__uids = {},
			mod = { class = { Player = { new = function(a) return a end } } },
		}, { __index = _G })
		local sp_chunk = assert(loadstring(party_src:sub(sp_start, sp_end - 1), "Party_setPlayer_72r"))
		setfenv(sp_chunk, sp_env)
		sp_chunk()
		local prod_setPlayer = sp_env._M.setPlayer

		mock_clock = 1000
		g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		acted = {}
		local hero = {
			uid = 1, __CLASSNAME = "mod.class.Player", no_party_class = true,
			enoughEnergy = function() return false end,
			move = function() end,
		}
		local ally = {
			uid = 2, __CLASSNAME = "mod.class.Player", no_party_class = true,
			enoughEnergy = function() return true end,
			move = function() end,
			sortHotkeys = function() end,
			getName = function() return "Ally" end,
			x = 3, y = 3,
		}
		g.player = hero
		g.uiset = { hotkeys_display = {} }
		g.logPlayer = function() end
		function g:targetOnTick() end
		function g:onTickEndExists() return false end
		function g:getPlayer() return self.player end
		function g:displayDelayedLogMessages() end
		function g:displayDelayedLogDamage() end
		function g:updateCurrentChar() end
		lvl = Level.new(1, { moveViewSurround = function() end })
		g.level = lvl
		for uid = 11, 16 do
			lvl:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self) mock_clock = mock_clock + 5; self.energy.value = self.energy.value - 1000; acted[#acted + 1] = self.uid end,
			})
		end
		local party = {
			player = hero,
			members = { [hero] = { control = "full" }, [ally] = { control = "full" } },
			m_list = { hero, ally },
			canControl = function(_, a) return not a.dead end,
			setPlayer = prod_setPlayer,
		}
		g:tick() -- yields after 2/6 monsters
		check(g._tick_time_sliced == true and #acted == 2, "Party:setPlayer setup: yielded mid-slice")
		local ok_sw = party:setPlayer(ally)
		check(ok_sw == true and g._tick_time_sliced == nil and #acted == 6 and g.turn == 1 and g.player == ally and g.paused == true,
			"Party:setPlayer completes pending slice (all 6 acted, turn=1) before switching control to ally")
	end

	-- ========================================================================
	-- 1D. Batch 72r Guard: R1-M2 sublevel deletion/replacement & R2-Nit-2 _slice_ctx reuse
	-- ========================================================================
	do
		-- Desktop: direct pairs(sublevels) parity - whichever sublevel runs first deletes the other,
		-- so ONLY 1 sublevel entity acts (exact pre-Batch 72 behavior).
		is_mobile = false
		mock_clock = 1000
		local gd = GameTurnBased.new(nil, 1000, 100)
		_G.game = gd
		local dmain = Level.new(1, {})
		local ds1 = Level.new(1, {})
		local ds2 = Level.new(1, {})
		local desktop_sub_acted = 0
		ds1:addEntity({
			uid = 1, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) desktop_sub_acted = desktop_sub_acted + 1; self.energy.value = 0; dmain.sublevels.s2 = nil end,
		})
		ds2:addEntity({
			uid = 2, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) desktop_sub_acted = desktop_sub_acted + 1; self.energy.value = 0; dmain.sublevels.s1 = nil end,
		})
		dmain:addSublevel("s1", ds1)
		dmain:addSublevel("s2", ds2)
		gd.level = dmain
		gd:tick()
		check(desktop_sub_acted == 1 and gd._slice_ctx == nil,
			"R1-M2/Desktop: sublevel deleting sibling sublevel executes only 1 entity and allocates zero _slice_ctx")

		-- Mobile slicing: deleting a queued sublevel skips it & clears its cursor; replacing a queued
		-- sublevel name with a new Level skips the old instance and runs the replacement cleanly.
		is_mobile = true
		mock_cfg.settings.display_fps = 120
		mock_clock = 1000
		local gm = GameTurnBased.new(nil, 1000, 100)
		_G.game = gm
		local mmain = Level.new(1, {})
		local msub_del = Level.new(1, {})
		local msub_old = Level.new(1, {})
		local msub_new = Level.new(1, {})
		local mobile_acted = {}
		local did_mutate = false
		-- Main level entities yield on entity 2, and entity 3 mutates sublevels right before sub phase
		for uid = 1, 3 do
			mmain:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self)
					mock_clock = mock_clock + 5
					self.energy.value = 0
					mobile_acted[#mobile_acted + 1] = "M" .. tostring(self.uid)
				end,
			})
		end
		-- Sublevel A runs first, deletes sub_del and replaces sub_rep with msub_new
		local msub_mut = Level.new(1, {})
		msub_mut:addEntity({
			uid = 900, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self)
				mock_clock = mock_clock + 10
				self.energy.value = 0
				mobile_acted[#mobile_acted + 1] = "MUT"
				if not did_mutate then
					did_mutate = true
					msub_del.last_iteration = { i = 1 }
					msub_old.last_iteration = { i = 1 }
					mmain.sublevels.sub_del = nil
					mmain.sublevels.sub_rep = msub_new
				end
			end,
		})
		msub_del:addEntity({
			uid = 901, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) self.energy.value = 0; mobile_acted[#mobile_acted + 1] = "DELETED_BAD" end,
		})
		msub_old:addEntity({
			uid = 902, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) self.energy.value = 0; mobile_acted[#mobile_acted + 1] = "OLD_BAD" end,
		})
		msub_new:addEntity({
			uid = 903, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) mock_clock = mock_clock + 5; self.energy.value = 0; mobile_acted[#mobile_acted + 1] = "NEW_OK" end,
		})
		mmain:addSublevel("sub_mut", msub_mut)
		mmain:addSublevel("sub_del", msub_del)
		mmain:addSublevel("sub_rep", msub_old)
		-- Inject an explicit deterministic sublevel queue at start of sub phase so order is sub_mut -> sub_del -> sub_rep
		gm.level = mmain
		gm._tick_time_sliced = true
		gm._tick_slice_state = {
			phase = "sub",
			mainlev = mmain,
			sublevels = {
				{ name = "sub_mut", level = msub_mut },
				{ name = "sub_del", level = msub_del },
				{ name = "sub_rep", level = msub_old },
			},
			sub_idx = 1,
			sub_resuming = false,
		}
		local safety = 0
		while gm.turn < 1 and safety < 20 do
			safety = safety + 1
			gm:tick()
		end
		local joined = table.concat(mobile_acted, ",")
		check(joined == "MUT,NEW_OK" and msub_del.last_iteration == nil and msub_old.last_iteration == nil,
			"R1-M2/Mobile: deleted sublevel skipped (cursor cleared), replaced sublevel runs NEW_OK and skips OLD_BAD (got " .. joined .. ")")

		-- R2-Nit-2: _slice_ctx reused across multiple mobile ticks
		local ctx1 = gm._slice_ctx
		gm:tick()
		local ctx2 = gm._slice_ctx
		check(ctx1 ~= nil and ctx1 == ctx2,
			"R2-Nit-2: mobile tick reuses single per-instance _slice_ctx table across turns")
	end

	-- ========================================================================
	-- 1E. Batch 72r Guard: R1-M3 Display RNG & FOV isolation during sliced renders
	-- ========================================================================
	do
		local dm_start = assert(game_src:find("local function displayMapSafe(", 1, true))
		local dm_end = assert(game_src:find("\n--- Called when screen resolution changes", dm_start, true))

		local function runDisplayRngTest(mobile_mode)
			is_mobile = mobile_mode
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000

			-- Deterministic LCG rng stub
			local seed = 1234567
			local rng_calls = 0
			local test_rng = {
				range = function(lo, hi)
					rng_calls = rng_calls + 1
					seed = (seed * 1103515245 + 12345) % 2147483648
					local span = (hi - lo) + 1
					return lo + (seed % span)
				end,
			}

			local dm_env = setmetatable({
				_M = {},
				rng = test_rng,
				config = { settings = { tome = { smooth_fov = false } } },
				core = { particles = { drawAlterings = function() end } },
			}, { __index = _G })
			local dm_chunk = assert(loadstring(game_src:sub(dm_start, dm_end - 1), "Game_displayMap_72r"))
			setfenv(dm_chunk, dm_env)
			dm_chunk()

			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.displayMap = dm_env._M.displayMap
			g.shake_time = 5
			g.shake_force = 3
			g.shake_x = 0
			g.shake_y = 0
			g.zone_name_s = true
			g.gestures = { update = function() end, display = function() end }

			local fov_updates = 0
			local map_displays = 0
			local ai_rolls = {}
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return nil end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			function g:updateFOV()
				if self._skip_redundant_map_fov then return end
				fov_updates = fov_updates + 1
			end

			local map = {
				finished = true,
				changed = true,
				display_x = 0,
				display_y = 0,
				viewport = { width = 800, height = 600 },
				_map = { toScreenLineGrids = function() end },
				displayEmotes = function() end,
				display = function(self_m)
					map_displays = map_displays + 1
					-- Mirror real engine/Map.lua:766 clearing self.changed = false
					self_m.changed = false
				end,
			}
			local lvl = Level.new(1, map)
			lvl.data = {}
			g.level = lvl

			for uid = 1, 8 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self)
						mock_clock = mock_clock + 5
						self.energy.value = 0
						ai_rolls[#ai_rolls + 1] = test_rng.range(1, 1000)
					end,
				})
			end

			local mid_slice_renders = 0
			local mid_slice_rng_leaks = 0
			local mid_slice_fov_leaks = 0
			local mid_slice_changed_lost = 0
			while g.turn < 1 do
				g:tick()
				if g._tick_time_sliced then
					local pre_rng = rng_calls
					local pre_fov = fov_updates
					g:displayMap(1, nil)
					mid_slice_renders = mid_slice_renders + 1
					if rng_calls ~= pre_rng then mid_slice_rng_leaks = mid_slice_rng_leaks + 1 end
					if fov_updates ~= pre_fov then mid_slice_fov_leaks = mid_slice_fov_leaks + 1 end
					if map.changed ~= true then mid_slice_changed_lost = mid_slice_changed_lost + 1 end
				end
			end
			-- Post-tick normal displayMap()
			g:displayMap(1, nil)

			return {
				seed = seed,
				rng_calls = rng_calls,
				shake_time = g.shake_time,
				shake_x = g.shake_x,
				shake_y = g.shake_y,
				fov_updates = fov_updates,
				map_changed_after = map.changed,
				ai_rolls = table.concat(ai_rolls, ","),
				mid_slice_renders = mid_slice_renders,
				mid_slice_rng_leaks = mid_slice_rng_leaks,
				mid_slice_fov_leaks = mid_slice_fov_leaks,
				mid_slice_changed_lost = mid_slice_changed_lost,
			}
		end

		local r_base = runDisplayRngTest(false)
		local r_mob = runDisplayRngTest(true)
		check(r_mob.mid_slice_renders >= 3
			and r_mob.mid_slice_rng_leaks == 0
			and r_mob.mid_slice_fov_leaks == 0
			and r_mob.mid_slice_changed_lost == 0,
			"R1-M3: mid-slice displayMap() consumes 0 RNG, defers updateFOV(), and preserves map.changed=true")
		check(r_mob.seed == r_base.seed
			and r_mob.rng_calls == r_base.rng_calls
			and r_mob.ai_rolls == r_base.ai_rolls
			and r_mob.shake_time == r_base.shake_time and r_mob.shake_time == 4
			and r_mob.shake_x == r_base.shake_x and r_mob.shake_y == r_base.shake_y
			and r_mob.fov_updates == 1 and r_mob.map_changed_after == false,
			"R1-M3: post-tick RNG stream, AI rolls, screen shake, and FOV update match unsliced baseline 100% bit-for-bit")
	end

	-- ========================================================================
	-- 1F. Batch 72r Guard: R1-M4 / R2-M2 self.level == nil mid-slice & targetOnTick
	-- ========================================================================
	do
		is_mobile = true
		mock_cfg.settings.display_fps = 120
		mock_clock = 1000
		local g = GameTurnBased.new(nil, 1000, 100)
		_G.game = g
		g.tick = prod_game_tick
		local target_ticks = 0
		function g:targetOnTick() target_ticks = target_ticks + 1 end
		function g:onTickEndExists() return false end
		function g:getPlayer() return nil end
		function g:displayDelayedLogMessages() end
		function g:displayDelayedLogDamage() end
		local lvl1 = Level.new(1, {})
		local lvl2 = Level.new(2, {})
		for uid = 1, 6 do
			lvl1:addEntity({
				uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self) mock_clock = mock_clock + 5; self.energy.value = 0 end,
			})
		end
		lvl2:addEntity({
			uid = 99, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
			act = function(self) self.energy.value = 0 end,
		})
		g.level = lvl1
		g:tick() -- yields mid-slice on lvl1
		check(g._tick_time_sliced == true and lvl1.last_iteration ~= nil and target_ticks == 1,
			"R1-M4 setup: yielded mid-slice on lvl1")

		-- Set level to nil mid-slice: Game:tick() top guard must clear slice immediately and NOT return false
		g.level = nil
		local nil_ret = g:tick()
		check(g._tick_time_sliced == nil and g._tick_slice_state == nil
			and lvl1.last_iteration == nil and nil_ret ~= false,
			"R1-M4: self.level == nil clears stale slice state and cursor immediately without returning false spin")

		-- Restoring a new level must run targetOnTick() normally
		g.level = lvl2
		g:tick()
		check(target_ticks == 2 and g.turn == 1 and g._tick_time_sliced == nil,
			"R2-M2: restoring new level after nil/level-change invokes targetOnTick() and ticks cleanly")
	end

	-- ========================================================================
	-- 1G. Batch 72r2 Guards: B1 (low-energy paused save & 64-round guard),
	--     M1 (reentrant Party:setPlayer / saveGame inside e:act),
	--     M2 (sublevel pause preserves phase without re-running main level energy),
	--     M3 (Mobile joystick repeat paused & anchor refreshed during slice)
	-- ========================================================================
	do
		local sg_start = assert(game_src:find("function _M:saveGame()", 1, true))
		local sg_end = assert(game_src:find("\n--- Safe-point main-thread background checkpoint save", sg_start, true))

		local party_src = readFile("game/modules/tome/class/Party.lua")
		local sp_start = assert(party_src:find("function _M:setPlayer(actor, bypass)", 1, true))
		local sp_end = assert(party_src:find("\nfunction _M:findSuitablePlayer(", sp_start, true))

		-- 72r2-B1a: slice yields -> external paused=true with low-energy player -> saveGame()
		-- must auto-unpause, finish all remaining entities (turn == 1), then push to savefile_pipe.
		do
			local push_count = 0
			local snap = nil
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function(_, _, _, gm)
					push_count = push_count + 1
					snap = { turn = gm.turn, sliced = gm._tick_time_sliced, state = gm._tick_slice_state, paused = gm.paused }
					return true
				end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r2_b1a"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r2_b1a"
			g.log = function() end
			g.player = { enoughEnergy = function() return false end }
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return self.player end
			function g:registerHighscore() end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			local lvl = Level.new(1, {})
			g.level = lvl
			local acted = {}
			for uid = 1, 6 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self) mock_clock = mock_clock + 5; self.energy.value = 0; acted[#acted + 1] = self.uid end,
				})
			end

			g:tick() -- yields after 2/6
			check(g._tick_time_sliced == true and #acted == 2 and g.turn == 0,
				"72r2-B1a setup: yielded after 2/6")
			g.paused = true -- external pause while player lacks energy
			g:saveGame()
			check(push_count == 1 and snap ~= nil and snap.turn == 1 and snap.sliced == nil and snap.state == nil and #acted == 6,
				"72r2-B1a: low-energy paused saveGame() auto-unpauses, drains remaining entities (turn=1), then pushes")
		end

		-- 72r2-B1b: stuck tick() exhausting 64-round guard -> finishPendingTickTimeSlice() returns false,
		-- state is NOT silently cleared, and savefile_pipe:push() is called 0 times!
		do
			local push_count = 0
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function() push_count = push_count + 1; return true end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r2_b1b"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			is_mobile = true
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r2_b1b"
			g.log = function() end
			function g:registerHighscore() end
			local lvl = Level.new(1, {})
			g.level = lvl
			g._tick_time_sliced = true
			g._tick_slice_state = { phase = "main", mainlev = lvl }
			local stuck_calls = 0
			function g:tick()
				stuck_calls = stuck_calls + 1
				-- Intentionally fails to clear _tick_time_sliced / _tick_slice_state
			end

			local ok_drain = g:finishPendingTickTimeSlice()
			check(ok_drain == false and stuck_calls == 64 and g._tick_time_sliced == true and g._tick_slice_state ~= nil,
				"72r2-B1b: 64-round guard exhaustion returns false without silently clearing slice state")
			local sg_ret = g:saveGame()
			check(sg_ret == false and push_count == 0 and g._tick_slice_state ~= nil,
				"72r2-B1b: saveGame() aborts and performs 0 savefile_pipe:push() calls when drain fails")
		end

		-- 72r2-M1: reentrant Party:setPlayer() and saveGame() inside entity #2's act() during slice resume
		-- must NOT recursively enter tick(); all 3 entities act exactly once and turn == 1 (never 2).
		do
			local push_count = 0
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function() push_count = push_count + 1; return true end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r2_m1"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			local sp_env = setmetatable({
				_M = {},
				_t = function(s) return s end,
				Map = { setViewerActor = function() end },
				__uids = {},
				mod = { class = { Player = { new = function(a) return a end } } },
			}, { __index = _G })
			local sp_chunk = assert(loadstring(party_src:sub(sp_start, sp_end - 1), "Party_setPlayer_72r2_m1"))
			setfenv(sp_chunk, sp_env)
			sp_chunk()

			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r2_m1"
			g.log = function() end
			g.logPlayer = function() end
			g.uiset = { hotkeys_display = {} }
			local hero = {
				uid = 10, __CLASSNAME = "mod.class.Player", no_party_class = true,
				enoughEnergy = function() return false end, move = function() end,
			}
			local ally = {
				uid = 11, __CLASSNAME = "mod.class.Player", no_party_class = true,
				enoughEnergy = function() return false end, move = function() end,
				sortHotkeys = function() end, getName = function() return "AllyM1" end, x = 2, y = 2,
			}
			g.player = hero
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return self.player end
			function g:registerHighscore() end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			local party = {
				player = hero,
				members = { [hero] = { control = "full" }, [ally] = { control = "full" } },
				m_list = { hero, ally },
				canControl = function(_, a) return not a.dead end,
				setPlayer = sp_env._M.setPlayer,
			}
			local lvl = Level.new(1, { moveViewSurround = function() end })
			g.level = lvl
			local act_counts = { 0, 0, 0 }
			local reentrant_drain_ret = nil
			for uid = 1, 3 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self, gm)
						mock_clock = mock_clock + 9 -- entity 1 triggers slice yield (9 >= 8 ms)
						self.energy.value = 0
						act_counts[self.uid] = act_counts[self.uid] + 1
						if self.uid == 2 then
							-- Reentrantly invoke finishPendingTickTimeSlice, Party:setPlayer, and saveGame inside e:act()!
							reentrant_drain_ret = gm:finishPendingTickTimeSlice()
							party:setPlayer(ally)
							gm:saveGame()
						end
					end,
				})
			end

			local loops = 0
			while g.turn < 1 and loops < 10 do
				loops = loops + 1
				g:tick()
			end
			check(reentrant_drain_ret == false
				and g.turn == 1
				and act_counts[1] == 1 and act_counts[2] == 1 and act_counts[3] == 1
				and g.player == ally
				and g._tick_in_progress == nil
				and g._tick_time_sliced == nil
				and g._tick_slice_state == nil,
				"72r2-M1: reentrant Party:setPlayer/saveGame inside resumed e:act() never recurses tick (acts=1/1/1, turn=" .. tostring(g.turn) .. ")")
		end

		-- 72r2-M2: main level finishes -> sublevel yields -> external full-energy pause ->
		-- unpause and finish -> main level entity energy stays 0 (NEVER re-granted +100) and turn == 1!
		do
			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			engine_game_tick_calls = 0
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			local player_energy_full = true
			g.player = { enoughEnergy = function() return player_energy_full end }
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return self.player end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end

			local main_lvl = Level.new(1, {})
			local sub_lvl = Level.new(1, {})
			local main_actor = {
				uid = 1, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self) mock_clock = mock_clock + 2; self.energy.value = 0 end,
			}
			main_lvl:addEntity(main_actor)
			local sub_acts = {}
			for uid = 201, 203 do
				sub_lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self)
						mock_clock = mock_clock + 9 -- forces yield after sub entity 201
						self.energy.value = 0
						sub_acts[#sub_acts + 1] = self.uid
					end,
				})
			end
			main_lvl:addSublevel("sub_m2", sub_lvl)
			g.level = main_lvl

			-- Slice 1: main_actor runs (energy -> 0), sub 201 runs and yields in phase="sub"
			g:tick()
			check(g._tick_time_sliced == true and g._tick_slice_state ~= nil and g._tick_slice_state.phase == "sub"
				and main_actor.energy.value == 0 and #sub_acts == 1,
				"72r2-M2 setup: yielded in phase='sub' with main_actor.energy=0")

			-- External full-energy pause
			g.paused = true
			local p_ret = g:tick()
			check(g.paused == true and g._tick_time_sliced == nil and g._tick_slice_state ~= nil
				and g._tick_slice_state.phase == "sub" and p_ret ~= false,
				"72r2-M2: full-energy pause clears _tick_time_sliced while preserving _tick_slice_state (phase='sub')")

			-- Player spends energy and unpauses -> resume must continue from sub 202..203 WITHOUT re-running main_lvl!
			player_energy_full = false
			local safety = 0
			while g.turn < 1 and safety < 10 do
				safety = safety + 1
				g:tick()
			end
			check(g.turn == 1 and main_actor.energy.value == 0
				and #sub_acts == 3 and sub_acts[1] == 201 and sub_acts[2] == 202 and sub_acts[3] == 203
				and g._tick_slice_state == nil and g._tick_time_sliced == nil,
				"72r2-M2: resuming after sublevel pause completes turn=1 with main_actor.energy=0 (got " .. tostring(main_actor.energy.value) .. ")")
		end

		-- 72r2-M3: Mobile joystick auto-repeat pauses & refreshes repeat anchor during _tick_time_sliced
		do
			local mob_src = readFile("game/modules/tome/class/uiset/Mobile.lua")
			local d_start = assert(mob_src:find("function _M:_dispatchJoystickDir(dir)", 1, true))
			local d_end = assert(mob_src:find("\nlocal function isKnownTrapAt(", d_start, true))
			local dispatched = {}
			local mock_game = {
				_tick_time_sliced = true,
				player = { dead = false, running = false, resting = false },
				dialogs = {},
			}
			local mob_env = setmetatable({
				_M = {},
				game = mock_game,
				isInputFrozenByWarning = function() return false end,
				stopRunningOrResting = function() return false end,
				triggerVirtual = function(dir) dispatched[#dispatched + 1] = dir end,
				nowMs = function() return 1000 end,
			}, { __index = _G })
			local mob_chunk = assert(loadstring(mob_src:sub(d_start, d_end - 1), "Mobile_joystick_72r2_m3"))
			setfenv(mob_chunk, mob_env)
			mob_chunk()

			local ui = {
				_joystick = {
					active = true,
					dir = "MOVE_RIGHT",
					consumed_until_up = false,
					next_repeat_t = 1000,
				},
				isTargeting = function() return false end,
				clearMapTapPreview = function() end,
				resetJoystickState = function(self) self._joystick.active = false end,
				_dispatchJoystickDir = mob_env._M._dispatchJoystickDir,
				_updateJoystickRepeat = mob_env._M._updateJoystickRepeat,
			}

			-- Advance repeat timestamps across multiple sliced frames: 0 dispatches & anchor refreshed!
			local r1 = ui:_updateJoystickRepeat(1050)
			local r2 = ui:_updateJoystickRepeat(1250)
			local r3 = ui:_dispatchJoystickDir("MOVE_RIGHT")
			check(r1 == false and r2 == false and r3 == false and #dispatched == 0
				and ui._joystick.active == true and ui._joystick.next_repeat_t == 1395,
				"72r2-M3: joystick repeat & direct dispatch paused during _tick_time_sliced and repeat anchor refreshed (next=" .. tostring(ui._joystick.next_repeat_t) .. ")")

			-- Immediately after slice finishes (t=1260 < 1395): NO burst catch-up!
			mock_game._tick_time_sliced = nil
			local r4 = ui:_updateJoystickRepeat(1260)
			check(r4 == false and #dispatched == 0,
				"72r2-M3: completing slice does not burst-fire accumulated joystick steps")

			-- Once normal 145 ms interval elapses (t=1400 >= 1395): resumes single clean step
			local r5 = ui:_updateJoystickRepeat(1400)
			check(r5 == true and #dispatched == 1 and dispatched[1] == "MOVE_RIGHT",
				"72r2-M3: joystick repeat resumes normally after refreshed interval")
		end

		-- ====================================================================
		-- 1H. Batch 72r3 Guards: B1 (deferred in-act save), M1a (main full-energy
		--     paused save drain), M1b (onAppBackground rejects main slice & false save),
		--     M2 (onQuit/onExit abort on saveGame() == false), N1 (depth check first)
		-- ====================================================================

		-- 72r3-B1: saveGame() called inside entity #2's act() of a resumed slice must NOT push
		-- before entity #3 acts; it defers and executes once all 3 entities finish (turn=1, last_iteration=nil).
		do
			local push_count = 0
			local push_snap = nil
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function(_, _, _, gm)
					push_count = push_count + 1
					push_snap = {
						turn = gm.turn,
						sliced = gm._tick_time_sliced,
						state = gm._tick_slice_state,
						last_iter = gm.level and gm.level.last_iteration,
					}
					return true
				end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r3_b1"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r3_b1"
			g.log = function() end
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return nil end
			function g:registerHighscore() end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			local lvl = Level.new(1, {})
			g.level = lvl
			local acted = {}
			local push_before_e3 = -1
			local in_act_save_ret = nil
			for uid = 1, 3 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self, gm)
						mock_clock = mock_clock + 9 -- entity 1 yields (9 >= 8 ms)
						self.energy.value = 0
						if self.uid == 3 then
							push_before_e3 = push_count
						end
						acted[#acted + 1] = self.uid
						if self.uid == 2 then
							in_act_save_ret = gm:saveGame()
						end
					end,
				})
			end

			local loops = 0
			while g.turn < 1 and loops < 10 do
				loops = loops + 1
				g:tick()
			end
			check(in_act_save_ret == false
				and push_before_e3 == 0
				and push_count == 1
				and push_snap ~= nil and push_snap.turn == 1 and push_snap.last_iter == nil
				and push_snap.sliced == nil and push_snap.state == nil
				and #acted == 3 and acted[1] == 1 and acted[2] == 2 and acted[3] == 3
				and g._deferred_save_after_slice == nil and g._tick_slice_finish_now == nil,
				"72r3-B1: in-act saveGame() during resumed slice defers push until entity 3 finishes (turn=1, last_iteration=nil)")
		end

		-- 72r3-M1a: main-level full-energy external pause + saveGame() drains all remaining entities
		-- (turn=1, _tick_slice_state=nil) before push and restores paused=true!
		do
			local push_count = 0
			local snap = nil
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function(_, _, _, gm)
					push_count = push_count + 1
					snap = {
						turn = gm.turn,
						state = gm._tick_slice_state,
						sliced = gm._tick_time_sliced,
						paused = gm.paused,
						last_iter = gm.level and gm.level.last_iteration,
					}
					return true
				end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r3_m1a"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r3_m1a"
			g.log = function() end
			g.player = { enoughEnergy = function() return true end }
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return self.player end
			function g:registerHighscore() end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			local lvl = Level.new(1, {})
			g.level = lvl
			local acted = {}
			for uid = 1, 6 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self) mock_clock = mock_clock + 5; self.energy.value = 0; acted[#acted + 1] = self.uid end,
				})
			end

			g:tick() -- yields after 2/6
			g.paused = true -- external full-energy pause
			g:tick() -- drops _tick_time_sliced while preserving _tick_slice_state (phase='main')
			check(g.paused == true and g._tick_time_sliced == nil and g._tick_slice_state ~= nil and #acted == 2,
				"72r3-M1a setup: paused mid-main with preserved _tick_slice_state")

			local sg_ret = g:saveGame()
			check(sg_ret == true and push_count == 1 and snap ~= nil
				and snap.turn == 1 and snap.state == nil and snap.sliced == nil
				and snap.last_iter == nil and snap.paused == true and #acted == 6 and g.paused == true,
				"72r3-M1a: main-level full-energy paused saveGame() drains all 6 entities (turn=1, state=nil), restores paused=true, then pushes")
		end

		-- 72r3-M1b: onAppBackground() rejects ANY pending _tick_slice_state (including paused phase='main')
		-- and aborts without draining or claiming success when saveGame() returns false.
		do
			local drain_calls = 0
			local push_calls = 0
			local bg_pipe = {
				_bg_checkpoint_mode = false,
				saving = false,
				pipe = {},
				push = function() push_calls = push_calls + 1; return true end,
				drainHeadless = function() drain_calls = drain_calls + 1; return true end,
			}
			local bg_env_r3 = setmetatable({
				Checkpoint = require "class.MobileCheckpoint",
				_M = {},
				savefile_pipe = bg_pipe,
			}, { __index = _G })
			local bg_chunk_r3 = assert(loadstring(game_src:sub(bg_start, bg_end - 1), "Game_bg_72r3_m1b"))
			setfenv(bg_chunk_r3, bg_env_r3)
			bg_chunk_r3()

			local g = GameTurnBased.new(nil, 1000, 100)
			g.onAppBackground = bg_env_r3._M.onAppBackground
			g.player = { dead = false }
			g.save_name = "test_72r3_m1b"
			g.turn = 42
			local old_game, old_pipe, old_clock = _G.game, gt_env.savefile_pipe, mock_clock
			g.getPlayer = function(self) return self.player end
			_G.game, gt_env.savefile_pipe = g, bg_pipe
			g.tick = prod_game_tick
			g.level = {}
			g.paused = true
			g.player.enoughEnergy = function() return true end
			g.targetOnTick = function() end
			g.displayDelayedLogMessages = function() end
			g.displayDelayedLogDamage = function() end
			g.onTickEndExists = function() return false end
			g._tick_slice_state = { phase = "main", mainlev = g.level }
			local requests, reject = 0, false
			g.saveGame = function(self)
				requests = requests + 1
				assert(bg_pipe._bg_checkpoint_mode)
				if reject then return false end
				return bg_pipe:push(self.save_name, "game", self)
			end
			local r_main = g:onAppBackground()
			g:tick()
			check(r_main == false and requests == 0 and drain_calls == 0 and push_calls == 0,
				"72r3-M1b: paused main slice blocks immediate and deferred saves")
			g.level.e_array, g.level.sublevels = {}, {}
			g.onTurn = function(self) self.paused = true end
			g.paused = false
			g:tick()
			g:tick()
			check(g.turn == 43 and not g._tick_slice_state and requests == 1 and push_calls == 1 and drain_calls == 0 and not bg_pipe._bg_checkpoint_mode,
				"72r3-M1b: completing the slice submits once without draining in foreground")
			mock_clock = mock_clock + 15000
			reject = true
			local r_false = g:onAppBackground()
			check(r_false == false and requests == 2 and drain_calls == 0 and push_calls == 1
				and bg_pipe._bg_checkpoint_mode == false,
				"72r3-M1b: rejected request restores mode without a push or drain")
			reject = false
			mock_clock = mock_clock + 15000
			g:onAppBackground()
			check(requests == 3 and push_calls == 2 and drain_calls == 1,
				"72r3-M1b: same turn remains eligible after a rejected request")
			_G.game, gt_env.savefile_pipe, mock_clock = old_game, old_pipe, old_clock
		end

		-- 72r3-M2: onQuit() and onExit() abort when saveGame() returns false (e.g. 64-round guard exhaustion),
		-- never invoking util.showMainMenu() or engine.GameTurnBased.onExit().
		do
			local oq_start = assert(game_src:find("function _M:onQuit()", 1, true))
			local oq_end = assert(game_src:find("\n--- Called when we leave the module", oq_start, true))
			local main_menu_calls = 0
			local exit_engine_calls = 0
			local force_wait_calls = 0
			local popup_msgs = {}
			local audio_calls = {}
			local pending_cb = nil
			local oq_env = setmetatable({
				_M = {},
				_t = function(s) return s end,
				Dialog = {
					yesnoPopup = function(_, _, _, cb) pending_cb = cb; return {} end,
					simplePopup = function(_, title, msg) popup_msgs[#popup_msgs + 1] = title .. ":" .. msg end,
				},
				savefile_pipe = {
					failure_count = 0,
					forceWait = function() force_wait_calls = force_wait_calls + 1; return true end,
				},
				util = { showMainMenu = function() main_menu_calls = main_menu_calls + 1 end },
				config = { settings = { audio = { enable = true } } },
				core = { sound = { enable = function(v) audio_calls[#audio_calls + 1] = v end } },
				engine = { GameTurnBased = { onExit = function() exit_engine_calls = exit_engine_calls + 1 end } },
			}, { __index = _G })
			local oq_chunk = assert(loadstring(game_src:sub(oq_start, oq_end - 1), "Game_onQuitExit_72r3_m2"))
			setfenv(oq_chunk, oq_env)
			oq_chunk()

			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = { _bg_checkpoint_mode = false, push = function() error("must not push") end },
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r3_m2"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			local g = GameTurnBased.new(nil, 1000, 100)
			g.onQuit = oq_env._M.onQuit
			g.onExit = oq_env._M.onExit
			g.saveGame = sg_env._M.saveGame
			g.player = { dead = false, runStop = function() end, restStop = function() end }
			function g:hasDialogUp() return false end
			local lvl = Level.new(1, {})
			g.level = lvl
			g._tick_time_sliced = true
			g._tick_slice_state = { phase = "main", mainlev = lvl }
			function g:tick() end -- stuck tick exhausts 64-round guard -> saveGame() returns false

			g:onQuit()
			pending_cb(true)
			check(main_menu_calls == 0 and force_wait_calls == 0 and #popup_msgs == 1 and g.quit_dialog == nil,
				"72r3-M2: onQuit() cancels return to main menu when saveGame() returns false")

			pending_cb = nil
			g:onExit()
			pending_cb(true)
			check(exit_engine_calls == 0 and force_wait_calls == 0 and #popup_msgs == 2 and g.quit_dialog == nil
				and audio_calls[#audio_calls] == true,
				"72r3-M2: onExit() cancels engine exit and restores audio when saveGame() returns false")
		end

		-- 72r3-N1: finishPendingTickTimeSlice() checks _tick_in_progress FIRST and returns false
		-- even on the first entity of a fresh tick where _tick_slice_state is still nil.
		do
			is_mobile = false
			local g = GameTurnBased.new(nil, 1000, 100)
			local lvl = Level.new(1, {})
			g.level = lvl
			local first_act_drain_ret = nil
			local depth_seen = 0
			lvl:addEntity({
				uid = 1, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
				act = function(self, gm)
					self.energy.value = 0
					depth_seen = gm._tick_in_progress or 0
					first_act_drain_ret = gm:finishPendingTickTimeSlice()
				end,
			})
			g:tick()
			check(depth_seen == 1 and first_act_drain_ret == false and g._tick_in_progress == nil,
				"72r3-N1: finishPendingTickTimeSlice() returns false inside first e:act() even when _tick_slice_state == nil")
		end

		-- ====================================================================
		-- 1I. Batch 72r4 Guards: B1 (first-slice & self.entities in-act deferred save)
		--     and M1 (coalesce nested in-act save with outer saveGame() drain)
		-- ====================================================================

		-- 72r4-B1: saveGame() inside first-slice entity #1 (before any _tick_slice_state exists)
		-- AND inside self.entities phase both return false with push_count == 0 mid-tick,
		-- then execute exactly 1 deferred push once the full tick completes (turn == 1).
		do
			local push_count = 0
			local push_snap = nil
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function(_, _, _, gm)
					push_count = push_count + 1
					push_snap = {
						turn = gm.turn,
						in_prog = gm._tick_in_progress,
						state = gm._tick_slice_state,
						last_iter = gm.level and gm.level.last_iteration,
					}
					return true
				end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r4_b1"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r4_b1"
			g.log = function() end
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return nil end
			function g:registerHighscore() end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			local lvl = Level.new(1, {})
			g.level = lvl
			local acted = {}
			local ret_e1, ret_ge = nil, nil
			local push_at_e2, push_at_ge = -1, -1
			for uid = 1, 2 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self, gm)
						mock_clock = mock_clock + 9 -- would exceed 8 ms budget unless _tick_slice_finish_now suppresses yield
						self.energy.value = 0
						if self.uid == 2 then push_at_e2 = push_count end
						acted[#acted + 1] = "L" .. tostring(self.uid)
						if self.uid == 1 then
							ret_e1 = gm:saveGame()
						end
					end,
				})
			end
			-- Global self.entities actor also calls saveGame() inside e:act()
			local global_ent = {
				uid = 500, energy = { value = 1000, mod = 1 }, canAct = function() return true end,
				act = function(self, gm)
					self.energy.value = 0
					push_at_ge = push_count
					acted[#acted + 1] = "G500"
					ret_ge = gm:saveGame()
				end,
			}
			g:addEntity(global_ent)

			g:tick()
			check(ret_e1 == false and ret_ge == false
				and push_at_e2 == 0 and push_at_ge == 0
				and push_count == 1
				and push_snap ~= nil and push_snap.turn == 1 and push_snap.in_prog == nil
				and push_snap.state == nil and push_snap.last_iter == nil
				and table.concat(acted, ",") == "L1,L2,G500"
				and g._deferred_save_after_slice == nil and g._tick_slice_finish_now == nil,
				"72r4-B1: first-slice entity #1 and self.entities in-act saveGame() defer and coalesce into 1 post-tick push (turn=1)")
		end

		-- 72r4-M1: entity #1 yields -> outer saveGame() drains slice -> entity #2 calls saveGame()
		-- inside resumed act() -> total savefile_pipe:push() calls MUST be exactly 1 (never 2)!
		do
			local push_count = 0
			local push_turns = {}
			local save_pipe = {
				_bg_checkpoint_mode = false,
				push = function(_, _, _, gm)
					push_count = push_count + 1
					push_turns[#push_turns + 1] = gm.turn
					return true
				end,
			}
			local sg_env = setmetatable({
				_M = {},
				savefile_pipe = save_pipe,
				config = { settings = { display_fps = 120, tome = { upload_charsheet = false } } },
				engine = { interface = { PlayerHotkeys = { updateQuickHotkeys = function() end } } },
			}, { __index = _G })
			local sg_chunk = assert(loadstring(game_src:sub(sg_start, sg_end - 1), "Game_saveGame_72r4_m1"))
			setfenv(sg_chunk, sg_env)
			sg_chunk()

			is_mobile = true
			mock_cfg.settings.display_fps = 120
			mock_clock = 1000
			local g = GameTurnBased.new(nil, 1000, 100)
			_G.game = g
			g.tick = prod_game_tick
			g.saveGame = sg_env._M.saveGame
			g.save_name = "test_72r4_m1"
			g.log = function() end
			function g:targetOnTick() end
			function g:onTickEndExists() return false end
			function g:getPlayer() return nil end
			function g:registerHighscore() end
			function g:displayDelayedLogMessages() end
			function g:displayDelayedLogDamage() end
			local lvl = Level.new(1, {})
			g.level = lvl
			local acted = {}
			local inner_save_ret = nil
			for uid = 1, 3 do
				lvl:addEntity({
					uid = uid, energy = { value = 1000, mod = 1 }, canAct = function() return false end,
					act = function(self, gm)
						mock_clock = mock_clock + 9 -- entity 1 yields (9 >= 8 ms)
						self.energy.value = 0
						acted[#acted + 1] = self.uid
						if self.uid == 2 then
							inner_save_ret = gm:saveGame()
						end
					end,
				})
			end

			g:tick() -- yields after entity 1
			check(g._tick_time_sliced == true and #acted == 1 and push_count == 0,
				"72r4-M1 setup: yielded after entity 1")

			local outer_ret = g:saveGame()
			check(outer_ret == true and inner_save_ret == false
				and push_count == 1 and push_turns[1] == 1 and g.turn == 1
				and #acted == 3 and g._saving_after_slice_drain == nil and g._deferred_save_after_slice == nil,
				"72r4-M1: outer saveGame() drain coalesces nested in-act saveGame() into exactly 1 push (got " .. tostring(push_count) .. ")")
		end
	end
end

-- ============================================================================
-- 2. ActorProject: lazy state table & constant no_corner_block closure check
-- ============================================================================
do
	local corner_cbs = {}
	local proj_states = {}

	package.loaded["engine.Map"] = { ACTOR = 1 }
	package.loaded["engine.Target"] = {
		getType = function(_, t)
			local copy = {}
			for k, v in pairs(t) do copy[k] = v end
			return copy
		end,
	}
	package.loaded["engine.DamageType"] = {
		projectingFor = function() end,
		get = function(_, dt)
			return {
				projector = function(src, px, py, damtype, dam, state)
					proj_states[#proj_states + 1] = state
					state.hits = (state.hits or 0) + 1
				end,
			}
		end,
	}
	_G.engine = { Map = { ACTOR = 1 } }
	_G.core = _G.core or {}
	_G.core.fov = {
		line = function(sx, sy, tx, ty)
			local stepped = false
			return {
				set_corner_block = function(_, cb) corner_cbs[#corner_cbs + 1] = cb end,
				step = function()
					if stepped then return nil, nil end
					stepped = true
					return tx, ty, false
				end,
			}
		end,
		calc_circle = function(cx, cy, w, h, rad, block_cb, apply_cb)
			apply_cb(nil, cx, cy)
			apply_cb(nil, cx + 1, cy)
			apply_cb(nil, cx, cy + 1)
		end,
		distance = function(x1, y1, x2, y2) return math.abs(x2 - x1) + math.abs(y2 - y1) end,
	}
	_G.game = {
		level = {
			map = setmetatable({
				w = 20, h = 20,
				isBound = function() return true end,
				checkAllEntities = function() return false end,
			}, {
				__call = function() return nil end,
			}),
		},
	}

	package.loaded["engine.interface.ActorProject"] = nil
	local ActorProject = require("engine.interface.ActorProject")

	local caster = setmetatable({
		x = 5, y = 5,
		check = function() end,
	}, { __index = ActorProject })

	-- Function damtype (AI projection): visits all tiles, uses constant no_corner_block, 0 state allocations
	local visited = 0
	caster:project({ type = "ball", radius = 1, ball = 1 }, 6, 5, function() visited = visited + 1 end, 10)
	caster:project({ type = "ball", radius = 1, ball = 1 }, 6, 5, function() visited = visited + 1 end, 10)
	check(visited == 6, "ActorProject function damtype visits all 3 tiles x 2 calls")
	check(#corner_cbs == 2 and corner_cbs[1] == corner_cbs[2] and corner_cbs[1]() == false,
		"ActorProject reuses constant no_corner_block function (zero FNEW closure allocation)")

	-- Non-function damtype: allocates exactly ONE shared state table across all tiles in a single project()
	proj_states = {}
	caster:project({ type = "ball", radius = 1, ball = 1 }, 6, 5, "FIRE", 50)
	check(#proj_states == 3 and type(proj_states[1]) == "table"
		and proj_states[1] == proj_states[2] and proj_states[2] == proj_states[3]
		and proj_states[1].hits == 3,
		"ActorProject non-function damtype shares a single lazily created state table across all projected tiles")

	-- Verify source allocates state lazily (`local state = nil`)
	local ap_src = readFile("game/engines/default/engine/interface/ActorProject.lua")
	check(ap_src:find("local state = nil", 1, true) ~= nil
		and ap_src:find("if not state then state = {} end", 1, true) ~= nil,
		"ActorProject defers state table creation to non-function damtype branch")
end

-- ============================================================================
-- 3. Actor:canSee default "nil/nil" fast key cache semantics
-- ============================================================================
do
	local actor_src = readFile("game/modules/tome/class/Actor.lua")
	local cs_start = assert(actor_src:find("function _M:canSee(actor, def, def_pct)", 1, true))
	local cs_end = assert(actor_src:find("\n--- Reset our own seeing cache", cs_start, true))
	local cs_env = setmetatable({ _M = {} }, { __index = _G })
	local cs_chunk = assert(loadstring(actor_src:sub(cs_start, cs_end - 1), "Actor_canSee_72"))
	setfenv(cs_chunk, cs_env)
	cs_chunk()
	local canSee = cs_env._M.canSee

	local nocache_calls = 0
	local observer = {
		canSee = canSee,
		canSeeNoCache = function(_, target, def, def_pct)
			nocache_calls = nocache_calls + 1
			if def == nil and def_pct == nil then return false, 0 end
			return true, def_pct or 100
		end,
	}
	local target = { uid = 77 }

	local r1, c1 = observer:canSee(target)
	local r2, c2 = observer:canSee(target)
	check(r1 == false and c1 == 0 and r2 == false and c2 == 0 and nocache_calls == 1,
		"Actor:canSee caches default (nil, nil) under 'nil/nil' including false results")
	check(observer.can_see_cache[target]["nil/nil"] ~= nil,
		"Actor:canSee uses exact 'nil/nil' key matching legacy tostring(nil)..'/'..tostring(nil)")

	local r3, c3 = observer:canSee(target, true, 50)
	local r4, c4 = observer:canSee(target, true, 50)
	check(r3 == true and c3 == 50 and r4 == true and c4 == 50 and nocache_calls == 2,
		"Actor:canSee isolates non-default (true, 50) under 'true/50' without colliding with 'nil/nil'")
end

-- ============================================================================
-- 4. ActorAI:aiTalentTactics localized tid_cache[tact] equivalence & mutation safety
-- ============================================================================
do
	local ai_src = readFile("game/modules/tome/class/interface/ActorAI.lua")
	check(ai_src:find("local tact_cache = cache_wt_values and tid_cache and tid_cache[tact] or nil", 1, true) ~= nil,
		"ActorAI:aiTalentTactics localizes tid_cache[tact] for read segment")
	check(ai_src:find("local post_tact_cache = tid_cache[tact]", 1, true) ~= nil,
		"ActorAI:aiTalentTactics re-reads tid_cache[tact] after external callbacks before caching")

	-- Runtime verification of production aiTalentTactics: cache hit, aiDHash invalidation,
	-- and callback replacing tid_cache[tact] table mid-evaluation
	local fn_start = assert(ai_src:find("function _M:aiTalentTactics(t, aitarget, target_list, tactic, tg, wt_mod)", 1, true))
	local fn_end = assert(ai_src:find("\n--- Sets the current AI target", fn_start, true))
	local ai_env = setmetatable({
		_M = {},
		DamageType = { FIRE = true },
		config = { settings = { cheat = false } },
		util = { bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end },
		game = { turn = 100, log = function() end },
		table = table,
		getLogDetailAI = function() return 0 end,
		isSingleKeyTactical = function() return false end,
	}, { __index = _G })
	local ai_chunk = assert(loadstring(ai_src:sub(fn_start, fn_end - 1), "ActorAI_aiTalentTactics_72"))
	setfenv(ai_chunk, ai_env)
	ai_chunk()
	local aiTalentTactics = ai_env._M.aiTalentTactics

	local val_evals = 0
	local swapped_table = nil
	local caster = {
		uid = 1, name = "Caster", x = 5, y = 5,
		AI_TACTICAL_CACHE_TURNS = 5,
		ai_state = { talent_in = 1, _tactical_cache_turns = 5 },
		AI_TACTICS = { attack = -1 },
		aiSubstDamtypes = {},
		attr = function() return nil end,
		reactionToward = function() return -100 end,
		combatGetDamageIncrease = function() return 20 end,
		combatGetResistPen = function() return 10 end,
		getTalentTarget = function() return nil end,
		getTalentRequiresTarget = function() return true end,
		getTalentTactical = function(_, t) return t.tactical end,
		hasHook = function() return false end,
		hasTalentCheck = function() return false end,
		triggerHook = function() end,
		fireTalentCheck = function() end,
		isTalentActive = function() return false end,
		aiTalentTargets = function() return nil end,
		aiTalentTactics = aiTalentTactics,
	}
	local foe = {
		uid = 2, name = "Foe", x = 6, y = 5,
		aiDHash = "hash_v1",
		attr = function() return nil end,
		combatGetResist = function() return 25 end,
		combatGetAffinity = function() return 0 end,
		canBe = function() return true, 100 end,
	}
	local tal = {
		id = "T_BENCH_FIRE",
		tactical = {
			attack = function(self_a, t_a, act_a)
				val_evals = val_evals + 1
				if val_evals == 2 then
					-- Simulate an external callback replacing tid_cache["attack"] mid-eval
					swapped_table = {}
					self_a._ai_tact_wt_cache[t_a.id]["attack"] = swapped_table
				end
				return { FIRE = 2 }
			end,
		},
	}

	-- Call 1: computes & caches under aiDHash = "hash_v1"
	local t1 = caster:aiTalentTactics(tal, foe, { [foe.uid] = foe })
	-- Simulate next turn (clear turn_procs cache, keep _ai_tact_wt_cache valid) -> must hit tid_cache[tact]
	caster._turn_ai_tactical = nil
	ai_env.game.turn = 101
	local t2 = caster:aiTalentTactics(tal, foe, { [foe.uid] = foe })
	check(val_evals == 1 and t1.attack ~= nil and math.abs(t1.attack - t2.attack) < 1e-9,
		"aiTalentTactics hits tid_cache[tact] cleanly with identical weight")

	-- Call 3: aiDHash changes -> cache invalidated -> callback swaps tid_cache["attack"] -> post-callback re-read writes to swapped_table!
	caster._turn_ai_tactical = nil
	ai_env.game.turn = 102
	foe.aiDHash = "hash_v2"
	local t3 = caster:aiTalentTactics(tal, foe, { [foe.uid] = foe })
	check(val_evals == 2 and math.abs(t3.attack - t1.attack) < 1e-9
		and swapped_table ~= nil and swapped_table[foe] ~= nil and swapped_table[foe.uid] == "hash_v2",
		"aiTalentTactics invalidates stale aiDHash and re-reads tid_cache[tact] after callback mutation")

	local game_src = readFile("game/modules/tome/class/Game.lua")
	local checkpoint_src = readFile("game/modules/tome/class/MobileCheckpoint.lua")
	check(game_src:find("return Checkpoint.background(self,", 1, true) ~= nil
		and game_src:find("Checkpoint.tick(self, savefile_pipe)", 1, true) ~= nil
		and checkpoint_src:find("return g._tick_time_sliced or g._tick_slice_state", 1, true) ~= nil
		and checkpoint_src:find("not sliced(g)", 1, true) ~= nil
		and game_src:find("self._tick_slice_state = nil\n\tself._tick_time_sliced = nil", 1, true) ~= nil,
		"Game.lua guards onAppBackground and clears transient slice state in Game:loaded()")
end

print(string.format("mobile_ai_timeslice_72_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
