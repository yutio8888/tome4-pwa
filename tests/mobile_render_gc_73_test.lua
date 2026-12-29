-- Regression tests for Batch 73:
-- 1. Map:calcEffectVisibility dirty-gen caching + in-place reuse + update_fct invalidation
-- 2. Map:displayParticles empty early-exit, viewport culling, off-screen dead cleanup,
--    unseen skip, and seen/particles_only_one draw parity + Map:displayEmotes early-exit
-- 3. Game:displayMap hoisted displayMapSafe + displayEmotes(nb_keyframes) typo fix
-- 4. FlyingText: bounded 96-entry FIFO texture cache, style/locale/scale isolation,
--    reused _dels, L.safe direct read, and error transform cleanup
-- 5. pre-init.lua: mobile GC (pause=160, stepmul=200) vs desktop GC (pause=100, stepmul=400)
-- 6. init.lua & Particles.lua: mobile default density=60, desktop=100, and mobile adaptive
--    emitter-count density scaling (>120 -> 50%, >220 -> 35%, floor 20, 0 preserved)
-- 7. Mobile.lua: _syncOffscreenIndicatorZones O(1) skip & callback reuse, syncMobileZones
--    scalar fingerprint (zero steady-state string format), and single floating-log bounds pass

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

-- ============================================================================
-- 1 & 2. Production engine.Map: calcEffectVisibility, displayParticles, displayEmotes
-- ============================================================================
do
	local map_src = readFile("game/engines/default/engine/Map.lua")

	-- Extract production methods cleanly from Map.lua into a testable Map table
	local function loadMapSnippet(start_pat, end_pat, name, extra_env)
		local s = assert(map_src:find(start_pat, 1, true), "not found: " .. start_pat)
		local e = assert(map_src:find(end_pat, s, true), "not found: " .. end_pat)
		local env = setmetatable(extra_env or { _M = {} }, { __index = _G })
		env._M = env._M or {}
		local chunk = assert(loadstring(map_src:sub(s, e - 1), name))
		setfenv(chunk, env)
		chunk()
		return env._M
	end

	local m_env = {
		_M = {},
		TERRAIN = 1,
		ACTOR = 2,
		isFiniteNumber = function(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end,
		util = { hexOffset = function() return 0 end },
		DamageType = { get = function() return { projector = function() end } end },
		rng = { percent = function() return true end },
		core = { fov = { circle_grids = function() return {} end } },
	}
	loadMapSnippet("function _M:cleanFOV()", "\nlocal checker_sources", "Map_cleanFOV_73", m_env)
	loadMapSnippet("function _M:apply(x, y, v)", "\n--- Check all entities", "Map_apply_73", m_env)
	loadMapSnippet("function _M:seeAll(x, y, w, h, v)", "\n--- Lite all grids", "Map_seeAll_73", m_env)
	loadMapSnippet("function _M:invalidateEffectVisibility(e)", "\n--- Display the overlay effects", "Map_calcEff_73", m_env)
	loadMapSnippet("function _M:processEffects(update_shape_only)", "\nfunction _M:removeEffect(e)", "Map_procEff_73", m_env)
	loadMapSnippet("function _M:displayParticles(z, nb_keyframes)", "\n-- Returns the compass", "Map_dispPart_73", m_env)
	do
		local ds = assert(map_src:find("function _M:displayEmotes(nb_keyframes)", 1, true))
		local env = setmetatable({ _M = m_env._M }, { __index = _G })
		local chunk = assert(loadstring(map_src:sub(ds), "Map_dispEmote_73"))
		setfenv(chunk, env)
		chunk()
	end

	-- Helper to build a lightweight Map instance with real production methods
	local function makeMap()
		local seens_reads = 0
		local get_scroll_calls = 0
		local removed_emitters = {}
		local m = setmetatable({
			w = 20, h = 20,
			mx = 0, my = 0,
			display_x = 10, display_y = 20,
			tile_w = 32, tile_h = 32, zoom = 1,
			viewport = { mwidth = 10, mheight = 10, width = 320, height = 320 },
			map = {},
			lites = {},
			seens = {},
			infovs = {},
			has_seens = {},
			remembers = {},
			effects = {},
			z_effects = { [0] = {}, [1] = {} },
			z_particles = { [0] = {}, [1] = {} },
			emotes = {},
			clean_fov = true,
			_seens_gen = 1,
			_map = {
				setSeen = function() end,
				setRemember = function() end,
				cleanSeen = function() end,
				getScroll = function()
					get_scroll_calls = get_scroll_calls + 1
					return 0, 0
				end,
			},
			getZoomedTileSize = function(self) return self.tile_w * self.zoom, self.tile_h * self.zoom end,
			checkEntity = function() return false end,
			removeParticleEmitter = function(_, e) removed_emitters[#removed_emitters + 1] = e end,
		}, { __index = m_env._M })
		for i = 0, m.w * m.h - 1 do
			m.map[i] = {}
			m.lites[i] = true
		end
		setmetatable(m.seens, {
			__call = function(t, x, y, v)
				if v ~= nil then
					t[x + y * m.w] = v
					m._seens_gen = (m._seens_gen or 0) + 1
					return v
				end
				seens_reads = seens_reads + 1
				return t[x + y * m.w]
			end,
		})
		return m, function() return seens_reads end, function() return get_scroll_calls end, removed_emitters
	end

	-- 1a. calcEffectVisibility: empty layer early exit, steady-frame 0 reads & table reuse,
	--     FOV change invalidation, and custom update_fct in-place grids mutation invalidation
	do
		local m, getReads = makeMap()
		m:calcEffectVisibility(0)
		check(getReads() == 0, "calcEffectVisibility: empty z_effects[0] does 0 seens reads")

		local eff = {
			duration = 5,
			grids = { [2] = { [2] = true, [3] = true }, [3] = { [2] = true } },
			_grids_gen = 1,
		}
		m.z_effects[1][eff] = true
		m.effects[1] = eff

		m:apply(2, 2, 1)
		m:calcEffectVisibility(1)
		local first_table = eff.seen_grids
		local first_col2 = eff.seen_grids[2]
		check(eff.seen == true and eff.seen_grids[2][2] == 1 and eff.seen_grids[2][3] == nil and eff.seen_grids[3] == nil,
			"calcEffectVisibility: initial visibility exact")

		-- Steady frame: 0 additional seens reads, exact same seen_grids table
		local reads_after_first = getReads()
		m:calcEffectVisibility(1)
		m:calcEffectVisibility(1)
		check(getReads() == reads_after_first and eff.seen_grids == first_table,
			"calcEffectVisibility: steady frames skip recompute (0 seens reads, same seen_grids table)")

		-- FOV update via apply(3, 2, 1): bumps _seens_gen -> recomputes reusing first_table & first_col2
		m:apply(3, 2, 1)
		m:calcEffectVisibility(1)
		check(eff.seen == true and eff.seen_grids == first_table and eff.seen_grids[2] == first_col2
			and eff.seen_grids[3] and eff.seen_grids[3][2] == 1,
			"calcEffectVisibility: FOV update recomputes visibility in place reusing seen_grids & column table")

		-- cleanFOV(): clears visibility
		m.clean_fov = true
		m:cleanFOV()
		m:calcEffectVisibility(1)
		check(eff.seen == false and next(eff.seen_grids) == nil,
			"calcEffectVisibility: cleanFOV invalidates cache and clears eff.seen")

		-- seeAll(): restores visibility
		m:seeAll(2, 2, 2, 2, 1)
		m:calcEffectVisibility(1)
		check(eff.seen == true and eff.seen_grids[2][2] == 1 and eff.seen_grids[2][3] == 1,
			"calcEffectVisibility: seeAll invalidates cache and marks grids seen")

		-- processEffects with update_fct mutating e.grids IN PLACE (returning false)
		m.seens(5, 5, 1)
		m:calcEffectVisibility(1)
		eff.update_fct = function(self_e)
			self_e.grids[5] = { [5] = true }
			return false -- mutated in place without returning true!
		end
		m:processEffects(true) -- update_shape_only=true
		m:calcEffectVisibility(1)
		check(eff.seen_grids[5] and eff.seen_grids[5][5] == 1,
			"calcEffectVisibility: custom update_fct in-place e.grids mutation invalidates cache via _grids_gen")

		-- R1-M2: external in-place e.grids addition (Frost Treads pattern) + invalidateEffectVisibility(e)
		m.seens(7, 7, 1)
		m:calcEffectVisibility(1)
		eff.grids[7] = { [7] = true }
		m:invalidateEffectVisibility(eff)
		m:calcEffectVisibility(1)
		check(eff.seen_grids[7] and eff.seen_grids[7][7] == 1,
			"R1-M2: invalidateEffectVisibility(e) immediately refreshes visibility after external in-place e.grids add")

		-- R1-M2: whole-table replacement e.grids = {} (Player:onEnterLevel pattern) invalidates automatically
		-- via e._seen_grids_ref ~= e.grids even before explicit invalidation
		eff.grids = {}
		m:calcEffectVisibility(1)
		check(eff.seen == false and next(eff.seen_grids) == nil,
			"R1-M2: whole-table replacement e.grids = {} auto-invalidates cache via _seen_grids_ref")

		local frost_src = readFile("game/modules/tome/data/general/objects/boss-artifacts-maj-eyal.lua")
		local player_src = readFile("game/modules/tome/class/Player.lua")
		check(frost_src:find("game.level.map:invalidateEffectVisibility(e)", 1, true) ~= nil,
			"R1-M2: Frost Treads calls map:invalidateEffectVisibility(e) after mutating e.grids")
		check(player_src:find("level.map:invalidateEffectVisibility(eff)", 1, true) ~= nil,
			"R1-M2: Player:onEnterLevel calls level.map:invalidateEffectVisibility(eff) after clearing eff.grids")
	end

	-- 2a. displayParticles: empty early-exit, off-screen culling, dead cleanup, unseen skip, seen & particles_only_one draw
	do
		local m, _, getScrolls, removed = makeMap()
		m:displayParticles(0, 1)
		check(getScrolls() == 0, "displayParticles: empty z_particles early-exits with 0 getScroll() calls")

		local move_anim_calls = {}
		local to_screen_calls = {}
		local is_alive_calls = {}
		local function makeEmitter(id, x, y, radius, alive, always_vis, map_eff)
			local em = {
				id = id, x = x, y = y, radius = radius, always_visible = always_vis,
				__map_effect = map_eff,
				_mo = {
					getMoveAnim = function()
						move_anim_calls[id] = (move_anim_calls[id] or 0) + 1
						return 0, 0
					end,
				},
				ps = {
					isAlive = function()
						is_alive_calls[id] = (is_alive_calls[id] or 0) + 1
						return alive
					end,
					toScreen = function(_, sx, sy, show, z)
						to_screen_calls[id] = (to_screen_calls[id] or 0) + 1
					end,
				},
			}
			m.z_particles[1][em] = true
			return em
		end

		m:apply(4, 4, 1)
		local p_off_alive = makeEmitter("off_alive", 18, 18, 1, true, false)
		local p_off_dead = makeEmitter("off_dead", 18, 18, 1, false, false)
		local p_in_unseen = makeEmitter("in_unseen", 2, 2, 1, true, false)
		local p_in_seen = makeEmitter("in_seen", 4, 4, 1, true, false)
		local p_only_one = makeEmitter("only_one", 2, 2, 1, true, false, { particles_only_one = true, seen = true })

		-- nb_keyframes == 0: no isAlive, off-screen & unseen skip getMoveAnim and toScreen
		m:displayParticles(1, 0)
		check((is_alive_calls.off_alive or 0) == 0 and (is_alive_calls.off_dead or 0) == 0,
			"displayParticles(nb_keyframes=0): skips isAlive()")
		check((move_anim_calls.off_alive or 0) == 0 and (move_anim_calls.in_unseen or 0) == 0
			and (to_screen_calls.off_alive or 0) == 0 and (to_screen_calls.in_unseen or 0) == 0,
			"displayParticles: off-screen and unseen particles skip getMoveAnim and toScreen")
		check((to_screen_calls.in_seen or 0) == 1 and (to_screen_calls.only_one or 0) == 1,
			"displayParticles: visible and particles_only_one(seen) emitters draw normally")

		-- nb_keyframes == 1: off-screen dead emitter IS cleaned up via isAlive() + removeParticleEmitter
		m:displayParticles(1, 1)
		check(#removed == 1 and removed[1] == p_off_dead
			and (move_anim_calls.off_dead or 0) == 0 and (to_screen_calls.off_dead or 0) == 0,
			"displayParticles(nb_keyframes=1): off-screen dead emitter cleaned up without getMoveAnim/toScreen")
		check((to_screen_calls.in_seen or 0) == 2 and (to_screen_calls.only_one or 0) == 2,
			"displayParticles(nb_keyframes=1): visible emitters draw on every frame")

		-- 2b. displayEmotes empty early-exit
		local sc_before = getScrolls()
		m:displayEmotes(1)
		check(getScrolls() == sc_before, "displayEmotes: empty self.emotes early-exits with 0 getScroll() calls")
	end
end

-- ============================================================================
-- 3. Game.lua: hoisted displayMapSafe & displayEmotes(nb_keyframes or 1) typo fix
-- ============================================================================
do
	local game_src = readFile("game/modules/tome/class/Game.lua")
	local hoist_pos = game_src:find("local function displayMapSafe(self, map, changed, defer_fov", 1, true)
	local dm_pos = game_src:find("function _M:displayMap(nb_keyframes, prev_fbo)", 1, true)
	check(hoist_pos ~= nil and dm_pos ~= nil and hoist_pos < dm_pos,
		"Game.lua hoists displayMapSafe above Game:displayMap (zero per-frame closure)")
	check(game_src:find("map:displayEmotes(nb_keyframes or 1)", 1, true) ~= nil
		and game_src:find("map:displayEmotes(nb_keyframe or 1)", 1, true) == nil,
		"Game.lua fixes map:displayEmotes(nb_keyframes or 1) typo")
end

-- ============================================================================
-- 4. Production engine.FlyingText: bounded 96 FIFO cache, L.safe, reused _dels
-- ============================================================================
do
	local font_draw_calls = 0
	local safe_area_calls = 0
	local translate_x, translate_y = 0, 0
	local scale_active = false
	local scissor_state = false

	_G.config = { settings = { font_scale = 100, locale = "en_US" } }
	_G.util = {
		isMobileUI = function() return true end,
		bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
		getSafeArea = function()
			safe_area_calls = safe_area_calls + 1
			return { x = 0, y = 0, w = 800, h = 600 }
		end,
	}
	local fail_next_draw = false
	_G.core = {
		display = {
			newFont = function(name)
				return {
					name = name,
					lineSkip = function() return 14 end,
					draw = function(_, str, maxw, r, g, b)
						font_draw_calls = font_draw_calls + 1
						return {
							{
								w = #str * 8, h = 14, _tex_w = 64, _tex_h = 16,
								_tex = {
									toScreenFull = function()
										if fail_next_draw then error("boom_tex") end
									end,
								},
							},
						}
					end,
				}
			end,
			glTranslate = function(dx, dy) translate_x = translate_x + dx; translate_y = translate_y + dy end,
			glScale = function(s) scale_active = (s ~= nil) end,
			glScissor = function(on) local prev = scissor_state; scissor_state = on; return prev, 0, 0, 0, 0 end,
		},
	}
	-- Minimal string:toTString() helper matching engine
	function string:toTString()
		local s = self
		return { maxWidth = function() return #s * 8 end }
	end
	_G.game = {
		h = 600,
		uiset = {
			layout = {
				is_sidebar = false,
				player_card = { x = 0, y = 0, w = 200, h = 80 },
				safe = { x = 0, y = 0, w = 800, h = 580 },
			},
		},
	}

	package.loaded["engine.FlyingText"] = nil
	local FlyingText = require("engine.FlyingText")
	local ft = FlyingText.new()

	-- Cache hit for identical string + color; miss for different color
	local f1 = ft:add(100, 100, 10, 0, -1, "-42", { 255, 0, 0 })
	local f2 = ft:add(120, 100, 10, 0, -1, "-42", { 255, 0, 0 })
	local f3 = ft:add(140, 100, 10, 0, -1, "-42", { 0, 255, 0 })
	check(font_draw_calls == 2 and f1.item == f2.item and f1.item ~= f3.item,
		"FlyingText: caches identical text+color (1 draw) and isolates distinct colors (2 draws)")

	-- Scale / locale change invalidates cache
	config.settings.font_scale = 125
	local f4 = ft:add(100, 100, 10, 0, -1, "-42", { 255, 0, 0 })
	check(font_draw_calls == 3 and f4.item ~= f1.item,
		"FlyingText: font_scale change invalidates texture cache")
	config.settings.locale = "zh_hans"
	local f5 = ft:add(100, 100, 10, 0, -1, "-42", { 255, 0, 0 })
	check(font_draw_calls == 4 and f5.item ~= f4.item,
		"FlyingText: locale change invalidates texture cache")

	-- FIFO eviction cap at 96 entries
	ft:empty()
	local before_fifo = font_draw_calls
	for i = 1, 97 do
		ft:add(100, 100, 5, 0, 0, "hit_" .. tostring(i), { 255, 255, 255 })
	end
	-- Entry #1 was evicted by #97 -> requesting "hit_1" re-draws; "hit_97" still hits cache
	local after_97 = font_draw_calls
	ft:add(100, 100, 5, 0, 0, "hit_97", { 255, 255, 255 })
	local after_hit97 = font_draw_calls
	ft:add(100, 100, 5, 0, 0, "hit_1", { 255, 255, 255 })
	check(after_97 == before_fifo + 97 and after_hit97 == after_97 and font_draw_calls == after_97 + 1,
		"FlyingText: bounded 96-entry FIFO cache keeps recent entry and evicts oldest")

	-- display(): uses L.safe directly (0 util.getSafeArea calls) and reuses self._dels across frames
	ft:empty()
	local dels_ref = ft._dels
	ft:add(100, 50, 2, 0, -1, "OK", { 255, 255, 255 })
	ft:display(1)
	ft:display(1)
	check(safe_area_calls == 0 and ft._dels == dels_ref and next(ft.flyers) == nil and #ft._dels == 0,
		"FlyingText:display uses L.safe directly (0 getSafeArea), reuses _dels, and expires flyers cleanly")

	-- Exception safety: restores glTranslate/glScale/glScissor on draw error
	_G.game.uiset.layout.is_sidebar = true
	_G.game.uiset.layout.map_rect = { x = 10, y = 10, w = 400, h = 300 }
	ft:add(100, 100, 2, 0, 0, "ERR", { 255, 0, 0 })
	fail_next_draw = true
	local ok_err = pcall(ft.display, ft, 1)
	fail_next_draw = false
	check(ok_err == false and translate_x == 0 and translate_y == 0 and scale_active == false and scissor_state == false,
		"FlyingText:display unwinds glTranslate, glScale, and glScissor cleanly on error")
end

-- ============================================================================
-- 5. pre-init.lua: mobile GC tuning vs desktop GC parity
-- ============================================================================
do
	local pre_src = readFile("game/loader/pre-init.lua")
	local gc_s = assert(pre_src:find("-- Setup the GC", 1, true))
	local gc_e = assert(pre_src:find("-- Setup correct lua path", gc_s, true))
	local gc_snippet = pre_src:sub(gc_s, gc_e - 1)

	local function runGcSnippet(platform_name, env_mobile)
		local calls = {}
		local env = setmetatable({
			core = { game = { getPlatform = function() return platform_name end } },
			os = { getenv = function(k) return k == "TE4_MOBILE_UI" and env_mobile or nil end },
			collectgarbage = function(cmd, arg) calls[cmd] = arg or true end,
		}, { __index = _G })
		local fn = assert(loadstring(gc_snippet, "pre_init_gc_73"))
		setfenv(fn, env)
		fn()
		return calls
	end

	local desk = runGcSnippet("Linux", nil)
	local andr = runGcSnippet("Android", nil)
	local env_mob = runGcSnippet("Linux", "1")
	check(desk.setpause == 100 and desk.setstepmul == 400 and desk.restart == true,
		"pre-init.lua keeps desktop GC at pause=100, stepmul=400")
	check(andr.setpause == 160 and andr.setstepmul == 200 and andr.restart == true,
		"pre-init.lua tunes Android GC to pause=160, stepmul=200")
	check(env_mob.setpause == 160 and env_mob.setstepmul == 200,
		"pre-init.lua tunes TE4_MOBILE_UI=1 GC to pause=160, stepmul=200")
end

-- ============================================================================
-- 6. init.lua default & production engine.Particles adaptive density scaling
-- ============================================================================
do
	local init_src = readFile("game/engines/default/engine/init.lua")
	check(init_src:find('if not loaded_config_files["particles_density.cfg"] then\n\t\tconfig.settings.particles_density = 60', 1, true) ~= nil,
		"init.lua sets mobile first-run default particles_density = 60 while respecting saved cfg")
	check(init_src:find("particles_density = 100", 1, true) ~= nil,
		"init.lua keeps desktop default particles_density = 100")

	-- Drive production engine.Particles:loaded() to verify effective density passed to core.particles.newEmitter
	local emitter_densities = {}
	local is_mobile_ui = false
	local active_particles = {}

	_G.util = { isMobileUI = function() return is_mobile_ui end }
	_G.config = { settings = { cheat = false, particles_density = 100 } }
	_G.fs = { exists = function() return true end }
	_G.engine = { Map = { tile_w = 64, tile_h = 64 } }
	_G.game = { level = { map = { particles = active_particles } } }
	_G.table.serialize = function() return "" end
	_G.loadfile = function() return function() return nil, nil, nil, "particle", nil end end
	_G.core = {
		display = { loadImage = function() return { glTexture = function() return {} end } end },
		particles = {
			newEmitter = function(_, _, _, density)
				emitter_densities[#emitter_densities + 1] = density
				return { die = function() end }
			end,
		},
	}

	package.loaded["engine.Particles"] = nil
	local Particles = require("engine.Particles")

	-- Desktop with 300 active emitters: untouched 100
	for i = 1, 300 do active_particles[i] = true end
	is_mobile_ui = false
	config.settings.particles_density = 100
	Particles.new("fire", 1, {})
	check(emitter_densities[#emitter_densities] == 100,
		"Particles: desktop keeps exact user density=100 even with 300 active emitters")

	-- Mobile scaling thresholds
	is_mobile_ui = true
	config.settings.particles_density = 80
	for i = 51, 300 do active_particles[i] = nil end -- 50 active
	Particles.new("fire", 1, {})
	check(emitter_densities[#emitter_densities] == 80,
		"Particles: mobile <=120 emitters uses full user density (80)")

	for i = 51, 150 do active_particles[i] = true end -- 150 active (>120)
	Particles.new("fire", 1, {})
	check(emitter_densities[#emitter_densities] == 40,
		"Particles: mobile >120 emitters scales 80 -> 40 (50%)")

	for i = 151, 250 do active_particles[i] = true end -- 250 active (>220)
	Particles.new("fire", 1, {})
	check(emitter_densities[#emitter_densities] == 28,
		"Particles: mobile >220 emitters scales 80 -> 28 (35%)")

	-- Mobile user_density == 0 preserved; user_density == 10 never raised to 20
	config.settings.particles_density = 0
	Particles.new("fire", 1, {})
	check(emitter_densities[#emitter_densities] == 0,
		"Particles: mobile preserves user_density == 0")

	config.settings.particles_density = 10
	Particles.new("fire", 1, {})
	check(emitter_densities[#emitter_densities] == 10,
		"Particles: mobile never raises density above user_density=10")
end

-- ============================================================================
-- 7. Mobile.lua: _syncOffscreenIndicatorZones, syncMobileZones, floating log
-- ============================================================================
do
	local mob_src = readFile("game/modules/tome/class/uiset/Mobile.lua")

	-- 7a. _syncOffscreenIndicatorZones & unregisterMobileZones (O(1) skip, callback reuse, R1-N1 target cleanup)
	local o_start = assert(mob_src:find("function _M:unregisterMobileZones(mouse)", 1, true))
	local o_end = assert(mob_src:find("\nfunction _M:_registerTouchButton(", o_start, true))
	local o_env = setmetatable({ _M = {} }, { __index = _G })
	local o_chunk = assert(loadstring(mob_src:sub(o_start, o_end - 1), "Mobile_offscreen_73"))
	setfenv(o_chunk, o_env)
	o_chunk()

	local reg_calls, upd_calls, unreg_calls = 0, 0, 0
	local zones = {}
	local mock_mouse = {
		registerZone = function(_, x, y, w, h, cb, _, name)
			reg_calls = reg_calls + 1
			zones[name] = { x = x, y = y, w = w, h = h, cb = cb }
			return zones[name]
		end,
		updateZone = function(_, name, x, y, w, h, cb)
			if not zones[name] then return false end
			upd_calls = upd_calls + 1
			zones[name].x, zones[name].y, zones[name].w, zones[name].h, zones[name].cb = x, y, w, h, cb
			return true
		end,
		getZone = function(_, name) return zones[name] end,
		unregisterZone = function(_, name) unreg_calls = unreg_calls + 1; zones[name] = nil end,
	}
	local panned = nil
	local ui = {
		_zone_gen = 1,
		_mobile_zone_names = {},
		resetJoystickState = function() end,
		panCameraToHostile = function(_, ind) panned = ind end,
		unregisterMobileZones = o_env._M.unregisterMobileZones,
		_syncOffscreenIndicatorZones = o_env._M._syncOffscreenIndicatorZones,
	}

	local ind1_a = { x = 10, y = 20, w = 30, h = 30, tag = "A" }
	ui:_syncOffscreenIndicatorZones(mock_mouse, { ind1_a })
	local first_cb = zones["mobile_offscreen_ind_1"].cb
	check(reg_calls == 1 and upd_calls == 0, "Mobile offscreen indicator: initial register calls registerZone once")

	-- Steady frame with identical rect but fresh indicator table: 0 register/update calls, target updated!
	local ind1_b = { x = 10, y = 20, w = 30, h = 30, tag = "B" }
	ui:_syncOffscreenIndicatorZones(mock_mouse, { ind1_b })
	check(reg_calls == 1 and upd_calls == 0,
		"Mobile offscreen indicator: steady frame takes O(1) skip path (0 register/update)")
	first_cb("left", 15, 25, 0, 0, 0, 0, "button")
	check(panned == ind1_b, "Mobile offscreen indicator: cached callback routes to latest target B")

	-- Rect changed: calls updateZone reusing the EXACT same callback closure (0 new closures)
	local ind1_c = { x = 14, y = 24, w = 30, h = 30, tag = "C" }
	ui:_syncOffscreenIndicatorZones(mock_mouse, { ind1_c })
	check(upd_calls == 1 and zones["mobile_offscreen_ind_1"].cb == first_cb,
		"Mobile offscreen indicator: rect change updates zone reusing same callback closure")

	-- R1-N1: unregisterMobileZones clears _offscreen_ind_targets & _offscreen_ind_rects (no retained entities)
	-- while keeping reusable _offscreen_ind_cbs intact
	ui:unregisterMobileZones(mock_mouse)
	check(next(ui._offscreen_ind_targets) == nil and next(ui._offscreen_ind_rects) == nil
		and ui._offscreen_ind_cbs[1] == first_cb and ui._offscreen_ind_zone_gen == nil,
		"R1-N1: unregisterMobileZones clears stale indicator entity targets & rects while retaining callbacks")

	-- 7b. syncMobileZones flat scalar fingerprint (no pill_sig string formatting)
	local smz_start = assert(mob_src:find("function _M:syncMobileZones(mouse, force)", 1, true))
	local smz_end = assert(mob_src:find("self:unregisterMobileZones(m)", smz_start, true))
	local smz_head = mob_src:sub(smz_start, smz_end)
	check(smz_head:find("self._last_zone_sig", 1, true) ~= nil
		and smz_head:find(":format(", 1, true) == nil
		and smz_head:find("pill_sig", 1, true) == nil,
		"Mobile:syncMobileZones uses flat scalar _last_zone_sig comparison with zero string formatting")

	-- 7c. R2-Nit-1: displayGameLog computes floating log bounds once on steady frames, and
	-- refreshes immediately on the first frame of a new log message (log.changed == true)
	local dgl_start = assert(mob_src:find("local floating_vis_computed = false", 1, true))
	local dgl_end = assert(mob_src:find("gz.is_active = function()", dgl_start, true))
	local dgl_body = mob_src:sub(dgl_start, dgl_end)
	local count_bounds_calls = 0
	for _ in dgl_body:gmatch("computeVisibleFloatingLogBounds%(") do
		count_bounds_calls = count_bounds_calls + 1
	end
	check(dgl_body:find("local log_was_changed = (log and log.changed) and true or false", 1, true) ~= nil
		and dgl_body:find("if not floating_vis_computed or log_was_changed then", 1, true) ~= nil
		and count_bounds_calls == 2,
		"R2-Nit-1: Mobile:displayGameLog keeps single bounds pass on steady frames and refreshes immediately when log.changed")

	-- Runtime probe of Mobile:displayGameLog() for steady vs new-log first frame
	local dgl_fn_start = assert(mob_src:find("function _M:displayGameLog(scale, bx, by)", 1, true))
	local dgl_fn_end = assert(mob_src:find("\nfunction _M:displayChatLog()", dgl_fn_start + 1, true))
	local bounds_calls = 0
	local updated_zones = {}
	local unregistered_zones = 0
	local log_obj = { fading = 3, changed = false, w = 300, has_new_lines = false }
	local mock_gamelog_zone = { fct = function() end }
	local dgl_env = setmetatable({
		_M = {},
		nowMs = function() return 1000 end,
		computeVisibleFloatingLogBounds = function(lg)
			bounds_calls = bounds_calls + 1
			if lg.has_new_lines then return 10, 50, 1.0 end
			return nil, nil, 0
		end,
		Minimalist = {
			displayGameLog = function(self_u)
				-- Mirror real LogDisplay:display clearing log.changed and materializing new lines
				if self_u.logdisplay.changed then
					self_u.logdisplay.changed = false
					self_u.logdisplay.has_new_lines = true
				end
			end,
		},
		config = { settings = { tome = { log_fade = 3 } } },
		core = { display = { drawQuad = function() end } },
		game = {
			mouse = {
				unregisterZone = function() unregistered_zones = unregistered_zones + 1 end,
				getZone = function(_, name) return name == "gamelog" and mock_gamelog_zone or nil end,
				updateZone = function(_, name, x, y, w, h) updated_zones[#updated_zones + 1] = { name = name, y = y, h = h } end,
			},
		},
	}, { __index = _G })
	local dgl_fn_chunk = assert(loadstring(mob_src:sub(dgl_fn_start, dgl_fn_end - 1), "Mobile_dgl_73r"))
	setfenv(dgl_fn_chunk, dgl_env)
	dgl_fn_chunk()

	local ui_dgl = {
		layout = { is_sidebar = false, is_tablet_canvas = false, safe = { x = 0, y = 0, w = 800, h = 600 } },
		places = { gamelog = { x = 0, y = 100, w = 300, h = 120 } },
		logdisplay = log_obj,
		displayGameLog = dgl_env._M.displayGameLog,
	}
	-- Steady empty frame (log.changed == false): 1 bounds call, unregisters faded zone
	ui_dgl:displayGameLog(1, 0, 100)
	check(bounds_calls == 1 and unregistered_zones == 1 and #updated_zones == 0,
		"R2-Nit-1 runtime: steady frame computes floating log bounds exactly once")

	-- New log arrives (log.changed == true): refreshes immediately on frame 1 so gamelog zone updates!
	bounds_calls = 0
	log_obj.changed = true
	ui_dgl:displayGameLog(1, 0, 100)
	check(bounds_calls == 2 and #updated_zones == 1 and updated_zones[1].y == 110 and updated_zones[1].h == 40,
		"R2-Nit-1 runtime: new log (log.changed=true) refreshes gamelog zone on frame 1 with zero 1-frame lag")
end

print(string.format("mobile_render_gc_73_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
