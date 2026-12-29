-- Batch 50 unit tests:
-- 1. Game:getAutoExploreBurstState() gates & Player:runMoved() serial increment
-- 2. Player:spotHostiles() single calc_circle pass (actors first, projectiles after)
-- 3. Game:displayMap() redundant FOV suppression & exception safety
-- 4. Shader:cleanup() per-second throttling
-- 5. Mobile.lua Buff/Sustain sort cache hit & invalidation

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
_G.class = require("engine.class")

--------------------------------------------------------------------------------
-- 1. Game:getAutoExploreBurstState() & Game:displayMap() redundant FOV suppression
--------------------------------------------------------------------------------
local game_src = assert(io.open("game/modules/tome/class/Game.lua", "r")):read("*a")
local u_start = assert(game_src:find("function _M:updateFOV()", 1, true))
local u_end = assert(game_src:find("\nfunction _M:display(nb_keyframes)", u_start, true))
local game_snippet = "local _M = {}\n" .. game_src:sub(u_start, u_end - 1) .. "\nreturn _M\n"

local mock_mobile = true
local game_env = setmetatable({
	util = { isMobileUI = function() return mock_mobile end },
	config = { settings = { tome = { smooth_fov = false } } },
	core = { particles = { drawAlterings = function() end }, game = { getTime = function() return 0 end } },
	rng = { range = function() return 0 end },
	_2DNoise = { bind = function() end },
}, { __index = _G })
local TomeGameFns = assert(setfenv(assert(loadstring(game_snippet, "Game.lua:burst+displayMap")), game_env))()

local run_stop_dlg = { __hidden = true, title = "Running..." }
local rest_stop_dlg = { __hidden = true, title = "Resting..." }
local g = {
	paused = false,
	dialogs = { run_stop_dlg },
	turn = 10,
	level = { map = { finished = true, changed = true, viewport = { width = 800, height = 600 }, display_x = 0, display_y = 0, displayEmotes = function() end }, data = {} },
	player = { x = 5, y = 5, dead = false, running = { explore = true, dialog = run_stop_dlg }, _autoexplore_move_serial = 7 },
	updateFOV = TomeGameFns.updateFOV,
	getAutoExploreBurstState = TomeGameFns.getAutoExploreBurstState,
	displayMap = TomeGameFns.displayMap,
	updateZoneName = function() end,
	displayEmotes = function() end,
	zone_name_s = true,
	flyers = { display = function() end },
	gestures = { display = function() end, update = function() end },
}

-- B1: Hidden running.dialog registered in game.dialogs MUST be allowed!
local elig, ser, sess1 = g:getAutoExploreBurstState()
check(elig == true and ser == 7 and sess1 >= 1, "B1: Mobile running.explore with running.dialog in game.dialogs is burst-eligible")

-- B1: Stacking an escort/popup dialog on top of running.dialog MUST immediately block!
g.dialogs = { run_stop_dlg, { name = "Escort" } }
elig = g:getAutoExploreBurstState()
check(elig == false, "B1: Extra dialog on top of running.dialog immediately blocks burst")

-- B1: Hidden resting.dialog registered in game.dialogs MUST be allowed for rest_before_explore_auto
g.player.running = nil
g.player.resting = { rest_before_explore_auto = true, dialog = rest_stop_dlg }
g.dialogs = { rest_stop_dlg }
local sess2
elig, ser, sess2 = g:getAutoExploreBurstState()
check(elig == true and sess2 ~= sess1, "B1/M1: rest_before_explore_auto with resting.dialog is eligible and increments session_id")

-- M1: Real coordinate change increments move_serial; level or player switch changes session_id
g.player.x = 6
local ser2, sess3
elig, ser2, sess3 = g:getAutoExploreBurstState()
check(elig == true and ser2 == ser + 1 and sess3 == sess2, "M1: real player coordinate move increments move_serial")

local old_level = g.level
g.level = { map = old_level.map, data = {} }
local sess4
elig, _, sess4 = g:getAutoExploreBurstState()
check(elig == true and sess4 ~= sess3, "M1: level switch immediately changes session_id")

-- N320: Weak-value session refs detect distinct instances even with identical __tostring
local same_str_mt = { __tostring = function() return "SAME_LEVEL_STR" end }
g.level = setmetatable({ map = old_level.map, data = {} }, same_str_mt)
local sess5
elig, _, sess5 = g:getAutoExploreBurstState()
g.level = setmetatable({ map = old_level.map, data = {} }, same_str_mt)
local sess6
elig, _, sess6 = g:getAutoExploreBurstState()
check(elig == true and sess6 ~= sess5, "N320: distinct level instances with identical __tostring still increment session_id")
check(getmetatable(g._burst_session_refs).__mode == "v", "N320: _burst_session_refs uses weak-value metatable")
g.level = old_level

g.player.resting = { rest_before_explore_auto = false, dialog = rest_stop_dlg }
elig = g:getAutoExploreBurstState()
check(elig == false, "Manual rest without rest_before_explore_auto is NOT burst-eligible")

g.player.running = { explore = true, dialog = run_stop_dlg }
g.dialogs = { run_stop_dlg }
mock_mobile = false
elig = g:getAutoExploreBurstState()
check(elig == false, "Desktop (isMobileUI=false) is NEVER burst-eligible")
game_env.core.browser = {}
check(g:getAutoExploreBurstState(), "Desktop browser can explore without the touch layout")
g.player.running = nil
g.dialogs = {rest_stop_dlg}
check(not g:getAutoExploreBurstState(), "Browser does not accelerate an arbitrary restInit")
local rest = g.player.resting
rest.web_manual_rest = true
check(g:getAutoExploreBurstState(), "Ordinary REST is eligible on Web")
for key, value in pairs{rest_turns=30, on_end=function() end, on_very_end=function() end} do
	rest[key] = value
	check(not g:getAutoExploreBurstState(), "Never accelerate timed or callback-driven REST: "..key)
	rest[key] = nil
end
for key, value in pairs{creating_player=true, _tick_time_sliced=true, _tick_slice_state={},
	target_co={}, target_mode="exclusive", __coroutines={savefilepipe={}}} do
	g[key] = value
	check(not g:getAutoExploreBurstState(), "Web REST stops on "..key)
	g[key] = nil
end
g.dialogs[2] = {name="Encounter"}
check(not g:getAutoExploreBurstState(), "Web REST stops on an extra dialog")
g.dialogs[2] = nil
mock_mobile = true
check(g:getAutoExploreBurstState(), "Web REST also works with touch")
game_env.core.browser = nil
check(not g:getAutoExploreBurstState(), "A saved Web REST flag never changes native manual rest")
g.player.running = { explore = true, dialog = run_stop_dlg }
g.dialogs = { run_stop_dlg }
mock_mobile = true

g.paused = true
elig = g:getAutoExploreBurstState()
check(elig == false, "Paused game is NOT burst-eligible")
g.paused = false

g.player.dead = true
elig = g:getAutoExploreBurstState()
check(elig == false, "Dead player blocks burst")
g.player.dead = false

-- Test Game:displayMap() suppresses redundant C->Lua updateFOV callback inside map:display()
local fov_calls = 0
g.player.playerFOV = function() fov_calls = fov_calls + 1 end
g.level.map.display = function()
	-- Simulate C map_to_screen calling back game:updateFOV()
	g:updateFOV()
end
g.level.map._map = { toScreenLineGrids = function() end }
g:displayMap(1, nil)
check(fov_calls == 1, "displayMap() calls playerFOV once and suppresses redundant C callback (got " .. fov_calls .. ")")
check(g._skip_redundant_map_fov == false, "_skip_redundant_map_fov cleanly reset to false after displayMap()")

-- Test exception safety: error inside map:display() still resets _skip_redundant_map_fov
g.level.map.display = function() error("boom") end
local ok_err = pcall(g.displayMap, g, 1, nil)
check(ok_err == false and g._skip_redundant_map_fov == false, "Exception inside map:display() still resets _skip_redundant_map_fov")

-- M2: No stale _fov_fresh_level strong reference left on player; subsequent displayMap always recomputes FOV
fov_calls = 0
g.level.map.display = function() g:updateFOV() end
g:displayMap(1, nil)
check(fov_calls == 1, "M2: displayMap always runs updateFOV when map.changed is true (no unsafe skip)")
check(g.player._fov_fresh_level == nil, "M2: player never retains strong _fov_fresh_level reference")

--------------------------------------------------------------------------------
-- 2. Player:spotHostiles() single calc_circle pass & Player:runMoved() serial
--------------------------------------------------------------------------------
local player_src = assert(io.open("game/modules/tome/class/Player.lua", "r")):read("*a")
local sh_start = assert(player_src:find("local function spotHostiles(", 1, true))
local sh_end = assert(player_src:find("\n_M.spotHostiles = spotHostiles", sh_start, true))
local rm_start = assert(player_src:find("function _M:runMoved()", 1, true))
local rm_end = assert(player_src:find("\n--- Called after stopping running", rm_start, true))
local p_snippet = "local _M = {}\n" .. player_src:sub(sh_start, sh_end - 1) .. "\n_M.spotHostiles = spotHostiles\n" .. player_src:sub(rm_start, rm_end - 1) .. "\nreturn _M\n"

local calc_circle_calls = 0
local enemy_actor = { getName = function() return "Orc" end }
local incoming_proj = {
	src = enemy_actor,
	start_x = 10, start_y = 5,
	project = { def = { x = 5, y = 5 } },
	getName = function() return "Firebolt" end,
}
local mock_map = setmetatable({
	w = 20, h = 20, ACTOR = 1, PROJECTILE = 2,
	opaque = function() return false end,
	seens = function() return true end,
	particleEmitter = function() end,
}, {
	__call = function(_, x, y, layer)
		if x == 8 and y == 5 and layer == 1 then return enemy_actor end
		if x == 7 and y == 5 and layer == 2 then return incoming_proj end
		return nil
	end,
})
local p_env = setmetatable({
	core = {
		fov = {
			calc_circle = function(cx, cy, w, h, rad, block_fn, apply_fn)
				calc_circle_calls = calc_circle_calls + 1
				-- Visit projectile tile BEFORE actor tile to verify actors are still returned before projectiles!
				apply_fn(nil, 7, 5)
				apply_fn(nil, 8, 5)
			end,
			distance = function(x1, y1, x2, y2) return math.sqrt((x2 - x1)^2 + (y2 - y1)^2) end,
		},
	},
	game = { turn = 42, level = { map = mock_map } },
}, { __index = _G })
local PlayerFns = assert(setfenv(assert(loadstring(p_snippet, "Player.lua:spotHostiles+runMoved")), p_env))()

local p = {
	x = 5, y = 5, sight = 10,
	running = { explore = true },
	reactionToward = function() return -100 end,
	canSee = function() return true end,
	playerFOV = function() end,
}
local spotted = PlayerFns.spotHostiles(p, false)
check(calc_circle_calls == 1, "spotHostiles() invokes core.fov.calc_circle ONLY ONCE (got " .. calc_circle_calls .. ")")
check(#spotted == 2, "spotHostiles() finds both hostile actor and incoming projectile")
check(spotted[1].actor == enemy_actor and spotted[2].projectile == incoming_proj,
	"spotHostiles() preserves exact order: actors first, projectiles after")

PlayerFns.runMoved(p)
check(p._autoexplore_move_serial == 1 and p._fov_fresh_level == nil, "runMoved() increments serial on initial move and stores no _fov_fresh_level")
-- Calling runMoved at same (x,y) (e.g. busy) does NOT increment move_serial
PlayerFns.runMoved(p)
check(p._autoexplore_move_serial == 1, "M1: runMoved() without coordinate change does not increment move_serial")
-- Moving to new (x,y) increments move_serial
p.x = 6
PlayerFns.runMoved(p)
check(p._autoexplore_move_serial == 2, "M1: runMoved() at new coordinate increments _autoexplore_move_serial to 2")

--------------------------------------------------------------------------------
-- 3. Shader:cleanup() per-second throttle
--------------------------------------------------------------------------------
local shader_src = assert(io.open("game/engines/default/engine/Shader.lua", "r")):read("*a")
local sc_start = assert(shader_src:find("function _M:cleanup()", 1, true))
local sc_end = assert(shader_src:find("\n--- Make a shader", sc_start, true))
local sc_snippet = "local _M = {}\n" .. shader_src:sub(sc_start, sc_end - 1) .. "\nreturn _M\n"

local mock_sec = 1000
local sc_env = setmetatable({
	os = { time = function() return mock_sec end },
	print = function() end,
}, { __index = _G })
local ShaderFns = assert(setfenv(assert(loadstring(sc_snippet, "Shader.lua:cleanup")), sc_env))()

local sh_obj = {
	progs = { a = { dieat = 999 }, b = { dieat = 1005 } },
	progsreset = { a = true, b = true },
	cleanup = ShaderFns.cleanup,
}
sh_obj:cleanup()
check(sh_obj.progs.a == nil and sh_obj.progs.b ~= nil, "Shader:cleanup() removes expired shader on first call in second 1000")
-- Inject another expired shader in the SAME second: throttled until second advances
sh_obj.progs.c = { dieat = 999 }
sh_obj:cleanup()
check(sh_obj.progs.c ~= nil, "Shader:cleanup() throttles redundant scan within same second")
mock_sec = 1001
sh_obj:cleanup()
check(sh_obj.progs.c == nil, "Shader:cleanup() runs again once os.time() advances")

--------------------------------------------------------------------------------
-- 4. Mobile.lua Buff/Sustain sort cache hit & invalidation
--------------------------------------------------------------------------------
_G.core = {
	display = {
		size = function() return 1707, 771, false, false, 2400, 1080, 2400, 1080 end,
		drawQuad = function() end,
		glTranslate = function() end,
		glScale = function() end,
	},
	game = { getTime = function() return 1000 end },
}
_G.util = {
	isMobileUI = function() return true end,
	dp = function(v) return v * 1.44 end,
	sp = function(v) return v * 1.44 end,
	bound = function(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end,
	getHudSafeArea = function() return { x = 80, y = 0, w = 1627, h = 771 } end,
}
_G.config = { settings = { locale = "zh_hans", mobile_hud_layout = "sidebar", mobile_dpad_visible = true } }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 } }
_G._t = function(s) return s end
package.loaded["engine.ui.Base"] = { drawFrame = function() end }
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.Map"] = { viewport = { width = 1000, height = 700 } }
local draw_order = {}
package.loaded["mod.class.uiset.Minimalist"] = {
	handleEffect = function(_, _, eff_id, e) draw_order[#draw_order + 1] = eff_id .. ":" .. tostring(e.status) end,
	displayBuffs = function() end,
}
package.loaded["class.uiset.Mobile"] = nil
local Mobile = require("class.uiset.Mobile")

local L = Mobile.computeLayout({ x = 80, y = 0, w = 1627, h = 771 }, { hud_layout = "sidebar", dpad_visible = true, hud_scale = 1.0 })
local m_mouse = { registerZone = function() end, updateZone = function() return true end, unregisterZone = function() end }
local ui = setmetatable({ layout = L, pbuff = {}, tbuff = {}, hotkeys_display_icons = { tiles = {} }, buffs_base = {}, _drawCenteredText = function() end }, { __index = Mobile })
_G.game = {
	w = 1707, h = 771, mouse = m_mouse, tooltipDisplayAtMap = function() end,
	player = {
		changed = false,
		sustain_talents = { T_A = true, T_B = true },
		tmp = { EFF_GOOD = { dur = 5 }, EFF_BAD = { dur = 3 } },
		tempeffect_def = { EFF_GOOD = { status = "beneficial" }, EFF_BAD = { status = "detrimental" } },
		getTalentFromId = function(_, tid) return { name = tid, display_entity = { toScreen = function() end } } end,
		getTalentFullDescription = function() return "d" end,
	},
}

ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(ui._sustain_sort_count == 1 and ui._temp_sort_count == 1, "Initial displayBuffs builds & sorts both caches once")
-- 2nd frame with unchanged membership -> cache hit, zero re-sort!
draw_order = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(ui._sustain_sort_count == 1 and ui._temp_sort_count == 1, "Unchanged buff membership reuses sort cache (no re-sort)")
check(draw_order[1] == "EFF_BAD:detrimental" and draw_order[2] == "EFF_GOOD:beneficial", "Cached order keeps Debuff before Buff")
-- Add new debuff -> immediately invalidates & re-sorts with Debuffs still first
_G.game.player.tmp.EFF_A_DEBUFF = { dur = 2 }
_G.game.player.tempeffect_def.EFF_A_DEBUFF = { status = "detrimental" }
draw_order = {}
ui:displayBuffs(L.buffs_rect.scale, L.buffs_rect.x, L.buffs_rect.y)
check(ui._temp_sort_count == 2 and ui._sustain_sort_count == 1, "Adding temp effect re-sorts temp cache only")
check(draw_order[1] == "EFF_A_DEBUFF:detrimental" and draw_order[2] == "EFF_BAD:detrimental" and draw_order[3] == "EFF_GOOD:beneficial",
	"Re-sorted order places all Debuffs before Buffs")

print(string.format("mobile_autoexplore_50_test: ALL %d CHECKS PASSED", passed))
