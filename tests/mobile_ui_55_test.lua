-- Batch 55 regression test:
--  1. Worldmap dynamic "Go To" (前往) context pill using single-pass BFS + REAL engine.Astar (use_has_seen=false + walkable_check):
--     - Shown only on wilderness with explored change_zone outside player tile and zero visible patrols
--     - Towns sorted before dungeons, then by walking step count
--     - Explored locations across ocean or behind unexplored fog are strictly excluded (no teleport / no DirectPath)
--     - Clicking invokes player:runFollow(path) with prepended start tile, and aborts if patrol appears before activation
--  2. Resource color parser (parseResourceColor) + core resource palette (paradox, soul, hate, vim, negative, etc.)
--     + DLC/custom res_def.color parsing (#RRGGBB#, #COLOR_NAME#, {r,g,b})
--  3. Life bar shield overlay (time/damage/displacement/disruption/hiemal shields) & negative-life dark red + die_at tick

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

_G._t = function(s) return s end
_G.string.tformat = function(s, ...) return s:format(...) end
_G.string.toTString = function(s) return s end

_G.colors = {
	GOLD = { r = 255, g = 215, b = 0 },
	VIOLET = { r = 238, g = 130, b = 238 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
}

_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return true end,
	isHex = function() return false end,
	adjacentCoords = function(x, y)
		return {
			[1] = { x - 1, y + 1 }, [2] = { x, y + 1 }, [3] = { x + 1, y + 1 },
			[4] = { x - 1, y },                         [6] = { x + 1, y },
			[7] = { x - 1, y - 1 }, [8] = { x, y - 1 }, [9] = { x + 1, y - 1 },
		}
	end,
	dp = function(v) return v end,
	sp = function(v) return v end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	haptic = function() end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 960, h = 440 } end,
}

local drawn_quads = {}
_G.core = {
	game = { getTime = function() return 1000 end, getFrameTime = function() return 1000 end },
	display = {
		size = function() return 960, 440 end,
		getSafeArea = function() return 0, 0, 960, 440 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			drawn_quads[#drawn_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		newFont = function()
			return {
				size = function(_, s) return #(tostring(s or "")) * 7, 16 end,
				lineSkip = function() return 18 end,
				draw = function() return { w = 40, h = 16, _tex = { toScreenFull = function() end } } end,
				setStyle = function() end,
			}
		end,
	},
	key = { setCurrent = function() end },
	mouse = { get = function() return 0, 0 end },
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x2 - x1), math.abs(y2 - y1)) end },
}

_G.config = {
	settings = {
		mobile_ui = true,
		locale = "zh_hans",
		tome = {},
		mobile_hud_layout = "sidebar",
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
	},
}

_G.class = require "engine.class"
package.loaded["engine.Map"] = { TERRAIN = 1, ACTOR = 2, OBJECT = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.MapEffect"] = {}
package.loaded["engine.Tiles"] = {}
package.loaded["engine.Entity"] = {}
package.loaded["engine.LogDisplay"] = {}
package.loaded["engine.ui.Base"] = {}
package.loaded["engine.HotkeysIconsDisplay"] = { new = function() return { enableShadow = function() end } end }
package.loaded["mod.class.uiset.MobileInspectCard"] = {}
package.loaded["mod.class.uiset.Minimalist"] = setmetatable({
	init = function() end,
	setupMouse = function() end,
}, { __index = _G })

local last_list_popup = nil
package.loaded["engine.ui.Dialog"] = {
	listPopup = function(_, title, desc, list, w, h, fct)
		last_list_popup = { title = title, desc = desc, list = list, fct = fct }
		return last_list_popup
	end,
}

local Map = require "engine.Map"
local Mobile = require "class.uiset.Mobile"

local game_logs = {}
_G.game = {
	w = 960, h = 440, turn = 1, dialogs = {},
	log = function(msg) game_logs[#game_logs + 1] = msg end,
	registerDialog = function(self, d) self.dialogs[#self.dialogs + 1] = d end,
	unregisterDialog = function(self, d)
		for i = #self.dialogs, 1, -1 do
			if self.dialogs[i] == d then table.remove(self.dialogs, i) end
		end
	end,
	key = { triggerVirtual = function() end },
}

--------------------------------------------------------------------------------
-- 1. Worldmap "Go To" (前往) using REAL engine.Astar (land-only + explored-only)
--------------------------------------------------------------------------------
do
	-- 12x6 worldmap:
	--   Column x=2, y=1 is walkable RIVER (WATER_BASE, NO does_block_move -> MUST be walkable!)
	--   Column x=6 is deep ocean (WATER_BASE_DEEP: does_block_move=true, can_pass={pass_water=1})
	--     Even when player has pass_water=1, deep ocean MUST be blocked!
	--   Player at (1, 1) on Continent A
	--   (3, 1): Trollmire (dungeon, explored, reachable in 2 steps via RIVER at (2,1))
	--   (5, 3): Derth (town-derth, explored, reachable in 4 steps)
	--   (1, 0): Angolwen main city (mountain-ringed/blocked, closer Chebyshev=1!) + (4, 2): Angolwen Portal (same change_zone, reachable!)
	--   (4, 5): Fogged Dungeon (explored tile, but ring around it is unexplored -> NOT reachable!)
	--   (9, 2): Sunwall across deep ocean (explored, Continent B -> NOT reachable even with pass_water!)
	--   (2, 2): Unexplored Ruins (not explored -> hidden!)
	local grass = { name = "Plains", does_block_move = false }
	local river = { name = "river", subtype = "water" }
	local ocean = { name = "sea of Eyal", does_block_move = true, can_pass = { pass_water = 1 } }
	local mountain = { name = "mountain", does_block_move = true }
	local trollmire = { name = "Trollmire", change_zone = "trollmire", getName = function() return "巨魔沼泽" end }
	local derth = { name = "Derth", change_zone = "town-derth", getName = function() return "德斯镇" end }
	local angolwen_blocked = { name = "Angolwen", change_zone = "town-angolwen", does_block_move = true, getName = function() return "安格文" end }
	local angolwen_portal = { name = "Angolwen Portal", change_zone = "town-angolwen", getName = function() return "安格文传送门" end }
	local fogged_dung = { name = "Fogged Cave", change_zone = "fogged-cave", getName = function() return "迷雾洞穴" end }
	local far_east_town = { name = "Sunwall", change_zone = "town-gates-of-morning", getName = function() return "晨曦之门" end }
	local unseen_ruins = { name = "Hidden Ruins", change_zone = "hidden-ruins", getName = function() return "隐藏废墟" end }

	local specials = {
		["2,1"] = river,
		["3,1"] = trollmire,
		["5,3"] = derth,
		["1,0"] = angolwen_blocked,
		["4,2"] = angolwen_portal,
		["4,5"] = fogged_dung,
		["9,2"] = far_east_town,
		["2,2"] = unseen_ruins,
	}

	local function isExploredCell(x, y)
		if x == 2 and y == 2 then return false end
		-- Fog barrier around (4, 5)
		if y == 4 and x >= 3 and x <= 5 then return false end
		if y == 5 and (x == 3 or x == 5) then return false end
		return true
	end

	local world_map = setmetatable({
		w = 12, h = 6,
		_fovcache = { path_caches = {} },
		seens = function(x, y) return isExploredCell(x, y) end,
		remembers = function(x, y) return isExploredCell(x, y) end,
		has_seens = function(x, y) return isExploredCell(x, y) end,
		isBound = function(self, x, y) return x >= 0 and y >= 0 and x < self.w and y < self.h end,
		checkAllEntities = function(self, x, y, prop, who)
			if prop == "block_move" then
				if x == 1 and y == 0 then return true end
				-- Simulate pass_water=1 actor: engine block_move returns false on ocean!
				if x == 6 then return not (who and who.can_pass and who.can_pass.pass_water) end
			end
			return false
		end,
		checkEntity = function(self, x, y, layer, prop, who)
			if prop == "block_move" then
				if x == 1 and y == 0 then return true end
				if x == 6 then return not (who and who.can_pass and who.can_pass.pass_water) end
			end
			return false
		end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.TERRAIN then
				if x == 6 then return ocean end
				return specials[x .. "," .. y] or grass
			end
			return nil
		end,
	})

	local followed_paths = {}
	local spotted_patrols = {}
	local player = {
		x = 1, y = 1, dead = false,
		can_pass = { pass_water = 1 }, -- Major-2: actor CAN walk on water, yet deep sea MUST still be blocked!
		attr = function() return nil end,
		getPathString = function() return "default" end,
		spotHostiles = function() return spotted_patrols end,
		canMove = function() return true end,
		runFollow = function(_, path) followed_paths[#followed_paths + 1] = path end,
	}

	game.player = player
	game.zone = { wilderness = true, short_name = "wilderness" }
	game.level = { map = world_map, entities = {} }
	game.turn = 10

	-- Pill shown on peaceful wilderness
	check(Mobile.hasWorldmapGotoDestinations(player, game.level) == true, "B55: wilderness with explored zones shows Go To")
	local pills = Mobile.getContextPills(player, game.level, { alert_active = false })
	local goto_pill = nil
	for _, p in ipairs(pills) do
		if p.id == "worldmap_goto" then goto_pill = p end
	end
	check(goto_pill ~= nil and goto_pill.action == "MOBILE_WORLDMAP_GOTO", "B55: worldmap_goto pill present")

	-- Patrol in sight hides pill!
	game.turn = 20
	spotted_patrols = { { actor = { name = "Orc Patrol" } } }
	check(Mobile.hasWorldmapGotoDestinations(player, game.level) == false, "B55: visible patrol hides Go To pill")
	game.turn = 30
	spotted_patrols = {}

	-- Non-wilderness hides pill!
	game.zone = { wilderness = false, short_name = "trollmire" }
	check(Mobile.hasWorldmapGotoDestinations(player, game.level) == false, "B55: dungeon hides Go To pill")
	game.zone = { wilderness = true, short_name = "wilderness" }

	-- Single-pass BFS reachability:
	--   1. Angolwen Portal (town, steps=3) — closer blocked Angolwen at (1,0) did NOT shadow reachable portal at (4,2)!
	--   2. Derth (town, steps=4)
	--   3. Trollmire (dungeon, steps=2, traversing walkable RIVER at (2,1))
	--   Across-deep-sea Sunwall (even with pass_water=1!), fog-isolated Fogged Cave, unseen Ruins ALL excluded!
	local dests = Mobile.collectWorldmapGotoDestinations(player, game.level)
	check(#dests == 3, "B55r: 3 reachable destinations (Angolwen Portal, Derth, Trollmire); deep sea blocked even with pass_water=1 (got " .. tostring(#dests) .. ")")
	check(dests[1].change_zone == "town-angolwen" and dests[1].x == 4 and dests[1].y == 2 and dests[1].steps == 3,
		"Major-3: blocked closer entrance (1,0) does not shadow reachable portal (4,2)")
	check(dests[2].change_zone == "town-derth" and dests[2].is_town == true and dests[2].steps == 4,
		"B55r: Derth sorted 2nd among towns (steps=4)")
	check(dests[3].change_zone == "trollmire" and dests[3].is_town == false and dests[3].steps == 2,
		"Major-2: Trollmire reachable in 2 steps across walkable RIVER")

	-- Open dialog and select Derth -> invokes player:runFollow(path) with prepended player start tile
	local ui = Mobile.new()
	last_list_popup = nil
	ui:openWorldmapGotoDialog()
	check(last_list_popup ~= nil and #last_list_popup.list == 3, "B55r: openWorldmapGotoDialog lists 3 reachable entries")
	last_list_popup.fct(last_list_popup.list[2])
	check(#followed_paths == 1, "B55: selecting destination calls player:runFollow(path)")
	local fp = followed_paths[1]
	check(fp[1].x == 1 and fp[1].y == 1 and fp[#fp].x == 5 and fp[#fp].y == 3,
		"B55: path starts at player (1,1) and ends at Derth (5,3)")

	-- Minor-2: If destination terrain change_zone is removed/replaced before user clicks, travel aborts safely!
	ui:openWorldmapGotoDialog()
	specials["5,3"] = grass
	last_list_popup.fct(last_list_popup.list[2])
	check(#followed_paths == 1, "Minor-2: mutated/removed destination change_zone aborts runFollow")
	specials["5,3"] = derth

	-- If patrol enters sight before user clicks destination, travel aborts safely!
	ui:openWorldmapGotoDialog()
	spotted_patrols = { { actor = { name = "Ambush" } } }
	last_list_popup.fct(last_list_popup.list[2])
	check(#followed_paths == 1, "B55: patrol appearing before selection aborts runFollow")
	spotted_patrols = {}
end

--------------------------------------------------------------------------------
-- 2. Resource color parsing & aligned palette
--------------------------------------------------------------------------------
do
	local c_hex = Mobile.parseResourceColor("#1A2B3C#")
	check(c_hex and c_hex[1] == 0x1A and c_hex[2] == 0x2B and c_hex[3] == 0x3C, "B55: parseResourceColor #RRGGBB#")
	local c_name = Mobile.parseResourceColor("#GOLD#")
	check(c_name and c_name[1] == 255 and c_name[2] == 215 and c_name[3] == 0, "B55: parseResourceColor #COLOR_NAME#")
	local c_tbl = Mobile.parseResourceColor({ 0.5, 1.0, 0.0 })
	check(c_tbl and c_tbl[1] == 128 and c_tbl[2] == 255 and c_tbl[3] == 0, "B55: parseResourceColor normalized {r,g,b}")
	check(Mobile.parseResourceColor("not_a_color") == nil, "B55: invalid color returns nil")
	check(Mobile.parseResourceColor("#FF#00#00#") == nil, "Minor-4: malformed multi-# color rejected")
	check(Mobile.parseResourceColor({ 0/0, 100, 100 }) == nil, "Minor-4: NaN color table rejected")
	check(Mobile.parseResourceColor({ math.huge, 100, 100 }) == nil, "Minor-4: Inf color table rejected")

	-- Inject mock ActorResource with paradox, soul, hate, vim, negative, and a custom DLC resource
	package.loaded["engine.interface.ActorResource"] = {
		resources_def = {
			{ short_name = "paradox", name = "Paradox", talent = "T_P", getFunction = "getParadox", max_v = 600 },
			{ short_name = "soul", name = "Soul", talent = "T_S", getFunction = "getSoul" },
			{ short_name = "hate", name = "Hate", talent = "T_H", getFunction = "getHate" },
			{ short_name = "vim", name = "Vim", talent = "T_V", getFunction = "getVim" },
			{ short_name = "negative", name = "Negative", talent = "T_N", getFunction = "getNegative" },
			{ short_name = "insanity", name = "Insanity", talent = "T_I", getFunction = "getInsanity", color = "#VIOLET#" },
			{ short_name = "mod_custom", name = "Aether", talent = "T_C", getFunction = "getAether", color = "#102030#" },
		},
	}
	local p = {
		knowTalent = function() return true end,
		getParadox = function() return 300 end, max_paradox = 600,
		getSoul = function() return 5 end, max_soul = 10,
		getHate = function() return 40 end, max_hate = 100,
		getVim = function() return 50 end, max_vim = 100,
		getNegative = function() return 20 end, max_negative = 100,
		getInsanity = function() return 60 end, max_insanity = 100,
		getAether = function() return 25 end, max_mod_custom = 100,
	}
	local res = Mobile.collectPlayerResources(p, 10)
	local by_id = {}
	for _, r in ipairs(res) do by_id[r.id] = r.color end
	check(by_id.paradox and by_id.paradox[1] == 55 and by_id.paradox[2] == 165 and by_id.paradox[3] == 185, "B55: paradox cyan-blue")
	check(by_id.soul and by_id.soul[1] == 175 and by_id.soul[2] == 178 and by_id.soul[3] == 185, "B55: soul silver-grey")
	check(by_id.hate and by_id.hate[1] == 230 and by_id.hate[2] == 65 and by_id.hate[3] == 175, "B55: hate magenta")
	check(by_id.vim and by_id.vim[1] == 176 and by_id.vim[2] == 86 and by_id.vim[3] == 32, "B55: vim burnt amber")
	check(by_id.negative and by_id.negative[1] == 105 and by_id.negative[2] == 108 and by_id.negative[3] == 118, "B55: negative cool dark grey")
	check(by_id.insanity and by_id.insanity[1] == 238 and by_id.insanity[2] == 130 and by_id.insanity[3] == 238, "B55: insanity parsed from res_def.color #VIOLET#")
	check(by_id.mod_custom and by_id.mod_custom[1] == 0x10 and by_id.mod_custom[2] == 0x20 and by_id.mod_custom[3] == 0x30, "B55: custom DLC/mod resource parsed from #102030#")
end

--------------------------------------------------------------------------------
-- 3. Life bar shield overlay & negative-life dark red + die_at ratio
--------------------------------------------------------------------------------
do
	local p_pos = {
		life = 80, max_life = 100, die_at = 0,
		attr = function(_, k) return k == "damage_shield" and 1 or nil end,
		damage_shield_absorb = 50, damage_shield_absorb_max = 100,
	}
	local m_pos = Mobile.computePlayerLifeBarMetrics(p_pos)
	check(m_pos.is_negative == false and m_pos.bar_color[1] == 215 and m_pos.bar_color[2] == 38, "B55: positive life is bright red")
	check(m_pos.shield == 50 and m_pos.max_shield == 100 and math.abs(m_pos.shield_ratio - 0.5) < 0.001, "B55: damage_shield ratio = 0.5")
	check(m_pos.zero_tick_ratio == nil, "B55: die_at==0 has no zero tick")

	local p_neg = {
		life = -50, max_life = 100, die_at = -100,
		attr = function(_, k)
			if k == "time_shield" then return 1 end
			if k == "damage_shield" then return 1 end
			return nil
		end,
		time_shield_absorb = 30, time_shield_absorb_max = 60,
		damage_shield_absorb = 20, damage_shield_absorb_max = 40,
	}
	local m_neg = Mobile.computePlayerLifeBarMetrics(p_neg)
	check(m_neg.is_negative == true and m_neg.bar_color[1] == 110 and m_neg.bar_color[2] == 20 and m_neg.bar_color[3] == 20,
		"B55: negative life switches to dark red {110, 20, 20}")
	check(math.abs(m_neg.life_ratio - 0.25) < 0.001, "B55: life_ratio uses (life-die_at)/(max_life-die_at) = 50/200 = 0.25")
	check(m_neg.shield == 50 and m_neg.max_shield == 100 and math.abs(m_neg.shield_ratio - 0.5) < 0.001,
		"B55: stacked time_shield + damage_shield sums accurately")
	check(m_neg.zero_tick_ratio and math.abs(m_neg.zero_tick_ratio - 0.5) < 0.001,
		"B55: negative die_at exposes zero_tick_ratio = 100/200 = 0.5")

	-- Smoke draw _drawPlayerCard with negative life + shield to confirm silver-blue shield quad & dark red bar quad
	local ui = Mobile.new()
	drawn_quads = {}
	ui:_drawPlayerCard(ui.layout, p_neg)
	local saw_dark_red, saw_shield_quad, saw_zero_tick = false, false, false
	for _, q in ipairs(drawn_quads) do
		if q.r == 110 and q.g == 20 and q.b == 20 then saw_dark_red = true end
		if q.r == 190 and q.g == 205 and q.b == 220 and q.a == 150 then saw_shield_quad = true end
		if q.r == 0 and q.g == 0 and q.b == 0 and q.w == 2 then saw_zero_tick = true end
	end
	check(saw_dark_red, "B55: _drawPlayerCard renders dark red bar when life < 0")
	check(saw_shield_quad, "B55: _drawPlayerCard renders translucent silver-blue shield overlay")
	check(saw_zero_tick, "B55: _drawPlayerCard renders die_at zero tick")

	-- Minor-4: narrow card (inner_w < 150) with active shield MUST hide hp_regen suffix (no Lua ternary nil bug)
	local captured_hp_label = nil
	local orig_draw_bar = ui._drawBar
	ui._drawBar = function(self, x, y, w, h, ratio, fr, fg, fb, br, bg, bb, slot_key, label, overlay_opts)
		if slot_key == "hp" then captured_hp_label = label end
		return orig_draw_bar(self, x, y, w, h, ratio, fr, fg, fb, br, bg, bb, slot_key, label, overlay_opts)
	end
	p_pos.life_regen = 3.5
	local narrow_layout = { player_card = { x = 0, y = 0, w = 120, h = 60 }, is_sidebar = false }
	ui:_drawPlayerCard(narrow_layout, p_pos)
	check(captured_hp_label ~= nil and captured_hp_label:find("+50", 1, true) ~= nil and captured_hp_label:find("+3.5", 1, true) == nil,
		"Minor-4: narrow card with shield hides regen suffix (got " .. tostring(captured_hp_label) .. ")")
	local wide_layout = { player_card = { x = 0, y = 0, w = 220, h = 60 }, is_sidebar = false }
	ui:_drawPlayerCard(wide_layout, p_pos)
	check(captured_hp_label ~= nil and captured_hp_label:find("+50", 1, true) ~= nil and captured_hp_label:find("+3.5", 1, true) ~= nil,
		"Minor-4: wide card with shield keeps regen suffix (got " .. tostring(captured_hp_label) .. ")")
	ui._drawBar = orig_draw_bar
end

print(("mobile_ui_55_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
