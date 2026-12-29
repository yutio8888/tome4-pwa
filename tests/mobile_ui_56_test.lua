-- Batch 56 regression tests: Major-2 through Major-8 + P2 polish
package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path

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
_G.forceprint = function() end
_G.config = {
	settings = {
		locale = "zh_hans",
		mobile_hud_layout = "sidebar",
		mobile_hud_scale = 1.0,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
	},
}

local mock_mobile = true
_G.util = {
	isMobileUI = function() return mock_mobile end,
	dp = function(v) return v end,
	bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 800, h = 480 } end,
	haptic = function() end,
}

_G.core = {
	display = {
		size = function() return 800, 480 end,
		getSafeArea = function() return 0, 0, 800, 480 end,
		newFont = function()
			return {
				lineSkip = function() return 16 end,
				size = function(_, s) return (#tostring(s)) * 8, 16 end,
				setStyle = function() end,
				draw = function(_, s)
					local out = {}
					for line in (tostring(s) .. "\n"):gmatch("(.-)\n") do
						out[#out + 1] = { w = #line * 8, h = 16, _tex = { toScreenFull = function() end }, _tex_w = #line * 8, _tex_h = 16 }
					end
					return out
				end,
			}
		end,
		drawQuad = function() end,
		forceRedraw = function() end,
	},
	game = {
		getTime = function() return 1000 end,
		setTouchMouseEvents = function() return true end,
	},
	mouse = {
		get = function() return 0, 0, 0 end,
		allowDownEvent = function() end,
	},
}

_G.game = {
	w = 800, h = 480, turn = 100,
	dialogs = {},
	log = function() end,
	registerDialog = function() end,
	unregisterDialog = function() end,
	saveSettings = function() end,
}

local Map = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4 }
package.loaded["engine.Map"] = Map
package.loaded["engine.ui.Base"] = {
	init = function() end,
	makeFrame = function() return {} end,
	drawFrame = function() end,
	drawFontLine = function(_, font, text)
		local clean = tostring(text):gsub("#[^#]*#", "")
		return { w = #clean * 8, h = 16 }
	end,
	textureToScreen = function() end,
	sound = function() end,
}
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function(self) self.places = {} end,
	setupMinimap = function() end,
}
package.loaded["mod.class.uiset.MobileInspectCard"] = {
	isActorStrictlyVisible = function() return true end,
}
package.loaded["engine.HotkeysIconsDisplay"] = {}
package.loaded["engine.Target"] = { new = function() return { target = {} } end }

local latest_binds, latest_triggered
local mock_keybind = {
	new = function()
		return {
			addCommands = function() end,
			addBinds = function(_, b) latest_binds = b end,
			triggerVirtual = function(_, k) latest_triggered[#latest_triggered + 1] = k end,
		}
	end,
}
package.loaded["engine.KeyBind"] = mock_keybind
_G.engine = _G.engine or {}
_G.engine.KeyBind = mock_keybind

local last_list_popup
package.loaded["engine.ui.Dialog"] = {
	listPopup = function(_, title, text, list, w, h, fct)
		last_list_popup = { title = title, text = text, list = list, fct = fct }
		return last_list_popup
	end,
	simplePopup = function() end,
	simpleWaiterTip = function()
		local p = { done_called = 0 }
		p.done = function(self) self.done_called = self.done_called + 1 end
		return p
	end,
}
package.loaded["engine.ui.VariableList"] = nil
package.loaded["engine.ui.Button"] = nil

require "engine.class"
local Mobile = require "class.uiset.Mobile"
local GameTargeting = require "engine.interface.GameTargeting"

--------------------------------------------------------------------------------
-- 1. Major-2: isHazardousFloorAt (decorative LAVA_FLOOR vs damaging lava vs friendly)
--------------------------------------------------------------------------------
do
	local player = {
		faction = "players",
		reactionToward = function(_, g) return g._react or -100 end,
	}
	local grids = {
		["1,1"] = { type = "floor", subtype = "lava" }, -- decorative LAVA_FLOOR (no on_stand!)
		["2,1"] = { type = "floor", subtype = "lava", on_stand = function() end, DamageType = "FIRE" }, -- real damaging lava (capital DamageType)
		["3,1"] = { type = "floor", subtype = "lava", on_stand = function() end, DamageType = "FIRE", faction = "players", _react = 100 }, -- friendly floor
		["4,1"] = { type = "floor", subtype = "grass", is_hazard = true }, -- explicit is_hazard
		["5,1"] = { type = "floor", subtype = "grass", on_stand = function() end, DamageType = "ACID" }, -- non-subtype on_stand + DamageType
	}
	local map = setmetatable({ w = 10, h = 10 }, {
		__call = function(_, x, y, layer)
			if layer == Map.TERRAIN then return grids[x .. "," .. y] end
			return nil
		end,
	})
	check(Mobile.isHazardousFloorAt(map, 1, 1, player) == false, "M2: decorative LAVA_FLOOR without on_stand is NOT hazardous")
	check(Mobile.isHazardousFloorAt(map, 2, 1, player) == true, "M2: real lava with on_stand + DamageType IS hazardous")
	check(Mobile.isHazardousFloorAt(map, 3, 1, player) == false, "M2: friendly-faction floor is NOT hazardous")
	check(Mobile.isHazardousFloorAt(map, 4, 1, player) == true, "M2: explicit is_hazard=true remains hazardous")
	check(Mobile.isHazardousFloorAt(map, 5, 1, player) == true, "M2: generic floor with on_stand + DamageType IS hazardous")
end

--------------------------------------------------------------------------------
-- 2. Major-3: 20-tick cooldown, sub-tick stability, turn rollback, shield drop
--------------------------------------------------------------------------------
do
	local ui = Mobile.new()
	local spotted = { { actor = { name = "Orc" } } }
	local player = {
		life = 100, max_life = 100,
		damage_shield_absorb = 50, damage_shield_absorb_max = 50,
		attr = function(_, k) return k == "damage_shield" end,
		spotHostiles = function() return spotted end,
	}
	local lvl = { map = {}, entities = {} }
	game.player = player
	game.level = lvl
	game.turn = 100

	local a0 = ui:getSmartMapAlertState(player, lvl)
	check(a0 == true, "M3: alert active at turn 100")

	spotted = {}
	game.turn = 103
	local a103, st103 = ui:getSmartMapAlertState(player, lvl)
	check(a103 == true and st103.in_cooldown and st103.cooldown_left == 2, "M3: sub-tick 103 stays cd=2")

	game.turn = 110
	local a110, st110 = ui:getSmartMapAlertState(player, lvl)
	check(a110 == true and st110.in_cooldown and st110.cooldown_left == 2, "M3: turn 110 (elapsed=10) stays cd=2")

	game.turn = 120
	local a120, st120 = ui:getSmartMapAlertState(player, lvl)
	check(a120 == true and st120.in_cooldown and st120.cooldown_left == 1, "M3: turn 120 (elapsed=20) stays cd=1")

	game.turn = 121
	local a121, st121 = ui:getSmartMapAlertState(player, lvl)
	check(a121 == false and not st121.in_cooldown, "M3: turn 121 (elapsed=21 > 20) clears cooldown")

	-- Same-turn shield drop (life stays 100)
	player.damage_shield_absorb = 30
	local a_sh, st_sh = ui:getSmartMapAlertState(player, lvl)
	check(a_sh == true and st_sh.damaged_now == true, "M3: same-turn shield drop triggers alert")

	-- Turn rollback (e.g. save reload) resets alert state cleanly
	game.turn = 50
	local a_rb, st_rb = ui:getSmartMapAlertState(player, lvl)
	check(a_rb == false and st_rb.last_alert_turn == nil, "M3: turn rollback resets stale alert state")
end

--------------------------------------------------------------------------------
-- 3. Major-4 & Major-6: Town stores cache, town-irkkk NPC stores, hostile faction filter, hide (0)
--------------------------------------------------------------------------------
do
	local spot_calls = 0
	local activated = {}
	local npc_store = {
		name = "Yeek Merchant",
		dead = false,
		store = { inven = { {} }, last_filled = nil }, -- unvisited empty store -> count should be nil (no "(0)")
		block_move = function(self, x, y, who) activated[#activated + 1] = { self.name, x, y, who } end,
	}
	local hostile_store = {
		is_store = true,
		name = "Hostile Zigur Shop",
		store_faction = "zigur",
		store = { inven = { { "item1" } }, last_filled = 10 },
		block_move = function() end,
	}
	local filled_store = {
		is_store = true,
		name = "Armour Shop",
		store = { inven = { { "a", "b" } }, last_filled = 10 },
		block_move = function(self, x, y, who) activated[#activated + 1] = { self.name, x, y, who } end,
	}
	local map = setmetatable({ w = 8, h = 8 }, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR and x == 2 and y == 2 then return npc_store end
			if layer == Map.TRAP and x == 3 and y == 3 then return hostile_store end
			if layer == Map.TRAP and x == 4 and y == 4 then return filled_store end
			return nil
		end,
	})
	local player = {
		x = 1, y = 1, dead = false, faction = "players",
		spotHostiles = function() spot_calls = spot_calls + 1; return {} end,
		reactionToward = function(_, e)
			if e and e.faction == "zigur" then return -100 end
			return 100
		end,
	}
	local ui = Mobile.new()
	game.uiset = ui
	game.player = player
	game.zone = { short_name = "town-irkkk" }
	game.level = { map = map, entities = {} }
	game.turn = 300

	local cnt1 = Mobile.collectPeacefulTownStores(player, game.level, { summary_only = true, uiset = ui })
	local calls_after_1 = spot_calls
	local cnt2 = Mobile.collectPeacefulTownStores(player, game.level, { summary_only = true, uiset = ui })
	check(cnt1 == 2 and cnt2 == 2, "M6: town-irkkk finds 2 stores (1 NPC + 1 trap) and filters hostile faction store")
	check(spot_calls == calls_after_1, "M4: same-turn summary_only town store check hits O(1) cache without spotHostiles()")

	local full = Mobile.collectPeacefulTownStores(player, game.level, { force_rescan = true, uiset = ui })
	check(#full == 2, "M6: full rescan returns 2 stores")
	check(full[1].name == "Armour Shop" and full[1].count == 2, "M6: filled store shows count=2")
	check(full[2].name == "Yeek Merchant" and full[2].count == nil and full[2].layer == Map.ACTOR,
		"M6: unvisited NPC store hides (0) (count==nil) and records Map.ACTOR layer")

	last_list_popup = nil
	ui:openTownStoresDialog()
	check(last_list_popup ~= nil and #last_list_popup.list == 2, "M6: openTownStoresDialog lists NPC + trap store")
	check(last_list_popup.list[2].name == "Yeek Merchant", "M6: unvisited store label has no misleading (0)")
	last_list_popup.fct(last_list_popup.list[2])
	check(#activated == 1 and activated[1][1] == "Yeek Merchant" and activated[1][2] == 2 and activated[1][3] == 2,
		"M6: clicking NPC store validates Map.ACTOR layer and invokes block_move")
end

--------------------------------------------------------------------------------
-- 4. Major-7 & Major-4: Worldmap isolated continent early-exit BFS + -1 pruning + cache
--------------------------------------------------------------------------------
do
	local grass = { name = "Plains" }
	local ocean = { name = "Ocean", does_block_move = true, can_pass = { pass_water = 1 } }
	local far_zone = { name = "Far Town", change_zone = "town-sunwall" }
	local ocean_checks = 0
	local spot_calls = 0

	local wmap = setmetatable({
		w = 8, h = 5,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function(_, x, y, layer, prop)
			if prop == "block_move" then return x == 3 end
			return false
		end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.TERRAIN then
				if x == 3 then
					ocean_checks = ocean_checks + 1
					return ocean
				end
				if x == 6 and y == 2 then return far_zone end
				return grass
			end
			return nil
		end,
	})
	local player = {
		x = 1, y = 2, dead = false,
		attr = function() return nil end,
		spotHostiles = function() spot_calls = spot_calls + 1; return {} end,
	}
	local ui = Mobile.new()
	game.uiset = ui
	game.player = player
	game.zone = { wilderness = true, short_name = "wilderness" }
	game.level = { map = wmap, entities = {} }
	game.turn = 400

	local has1 = Mobile.hasWorldmapGotoDestinations(player, game.level, { uiset = ui })
	local calls1 = spot_calls
	local has2 = Mobile.hasWorldmapGotoDestinations(player, game.level, { uiset = ui })
	check(has1 == false and has2 == false, "M7: isolated continent with only cross-ocean zone returns false (no empty Go To pill)")
	check(spot_calls == calls1, "M4: same-turn hasWorldmapGotoDestinations hits cache without re-running spotHostiles()")
	check(ocean_checks <= 5, "M7: impassable ocean column pruned via dist=-1 (checked <= 5 times, got " .. ocean_checks .. ")")
end

--------------------------------------------------------------------------------
-- 5. Major-5: pill_sig includes (x,y,w,h) + packPills multi-row non-overlap
--------------------------------------------------------------------------------
do
	local pills = {
		{ id = "a", label = "A", action = "A" },
		{ id = "b", label = "B", action = "B" },
		{ id = "c", label = "C", action = "C" },
		{ id = "d", label = "D", action = "D" },
	}
	-- Tight height fits a single row with overflow.
	local placed = Mobile.layoutContextPills(pills, {
		left = 0, right = 180, top = 0, bottom = 44,
		pill_w = 85, pill_h = 30, gap = 6, min_w = 60,
	})
	check(#placed == 2 and placed[2].id == "more" and #placed[2].entries == 3 and placed[1].h == 44, "M5: 4 pills fit via overflow")
	local overlap = false
	for i = 1, #placed do
		for j = i + 1, #placed do
			local a, b = placed[i], placed[j]
			if a.x < b.x + b.w and a.x + a.w > b.x and a.y < b.y + b.h and a.y + a.h > b.y then
				overlap = true
			end
		end
	end
	check(not overlap, "M5: single-row packing has ZERO overlap")

	local ui = Mobile.new()
	local regs = 0
	local mock_mouse = {
		areas = {},
		registerZone = function(self, x, y, w, h, fct, _, name)
			regs = regs + 1
			local z = { name = name }
			table.insert(self.areas, 1, z)
			return z
		end,
		unregisterZone = function(self, name)
			for i = #self.areas, 1, -1 do
				if self.areas[i].name == name then table.remove(self.areas, i) end
			end
		end,
		getZone = function() return nil end,
	}
	ui._active_pills = { { id = "pickup", label = "Pick", action = "PICKUP_FLOOR", x = 100, y = 200, w = 80, h = 40 } }
	ui:syncMobileZones(mock_mouse, false)
	local regs1 = regs
	-- Same id, same coords -> no re-register
	ui:syncMobileZones(mock_mouse, false)
	check(regs == regs1, "M5: identical pill coords skip re-registration")
	-- Same id, moved y -> MUST re-register!
	ui._active_pills = { { id = "pickup", label = "Pick", action = "PICKUP_FLOOR", x = 100, y = 260, w = 80, h = 40 } }
	ui:syncMobileZones(mock_mouse, false)
	check(regs > regs1, "M5: moved pill coords invalidate pill_sig and re-register zones")
end

--------------------------------------------------------------------------------
-- 6. Major-8 & Batch 56r M1: GameTargeting excludes range==0/nil, respects start_x/start_y,
--    dot-calls real Mobile.evaluateTarget(player, level, target), blocks auto-ACCEPT on [FRIENDLY!]
--------------------------------------------------------------------------------
do
	local set_dir_calls = {}
	local eval_calls = {}
	local friendly_actor = { name = "Escort", dead = false, life = 50, max_life = 50 }
	local hostile_actor = { name = "Orc", dead = false, life = 40, max_life = 40 }
	local target_actors = {}
	local tmap = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
		getTileToScreen = function() return 100, 100 end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR then return target_actors[x .. "," .. y] end
			return nil
		end,
	})
	local player = {
		x = 5, y = 5,
		canSee = function() return true end,
		reactionToward = function(_, a) return (a == friendly_actor) and 100 or -100 end,
	}
	local fg = {
		player = player,
		target_mode = "exclusive",
		target_style = "lock",
		target = {
			active = true,
			source_actor = player,
			target = { x = 6, y = 5 },
			target_type = { type = "hit", range = 0, immediate_keys = true },
			setDirFrom = function(self, dir, src)
				set_dir_calls[#set_dir_calls + 1] = { dir = dir, src = src }
			end,
			freemove = function() end,
			scan = function() end,
			setSpot = function() end,
		},
		normal_key = { triggerVirtual = function() end },
		level = { map = tmap },
		targetMode = function() end,
		uiset = {
			supports_mobile_target_confirmation = true,
			canConfirmMobileTarget = function() return true end,
			-- Wrap real production Mobile.evaluateTarget while asserting exact dot-call arg identities!
			evaluateTarget = function(p_arg, lvl_arg, tgt_arg)
				eval_calls[#eval_calls + 1] = { p = p_arg, lvl = lvl_arg, tgt = tgt_arg }
				return Mobile.evaluateTarget(p_arg, lvl_arg, tgt_arg)
			end,
			clearTargetingSessionState = function() end,
			onMobileMeleeDirInstantCast = function() end,
		},
	}
	latest_triggered = {}
	GameTargeting.targetSetupKey(fg)
	local binds = latest_binds

	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"M8: encased_in_ice (range=0, immediate_keys=true) is EXCLUDED from melee instant dir")
	fg.target.target_type = { type = "hit", range = nil, immediate_keys = true }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"B56r M1: immediate_keys=true with range=nil is EXCLUDED from melee instant dir")

	-- Respects start_x / start_y + passes exact (player, level, target) to real Mobile.evaluateTarget!
	fg.target.target_type = { type = "hit", range = 1, start_x = 12, start_y = 14 }
	fg.target.target = { x = 13, y = 14 }
	target_actors["13,14"] = hostile_actor
	set_dir_calls = {}
	eval_calls = {}
	latest_triggered = {}
	binds.MOVE_RIGHT()
	check(#set_dir_calls == 1 and set_dir_calls[1].src.x == 12 and set_dir_calls[1].src.y == 14,
		"M8: start_x/start_y overrides source_actor origin")
	check(#eval_calls == 1 and eval_calls[1].p == player and eval_calls[1].lvl == fg.level and eval_calls[1].tgt == fg.target,
		"B56r M1: dot-call passes exact (player, level, target) to Mobile.evaluateTarget (no self shift)")
	check(latest_triggered[1] == "ACCEPT", "M8/B56r M1: real Mobile.evaluateTarget on hostile target auto-ACCEPTs")

	-- Friendly actor on tile triggers real Mobile.evaluateTarget [FRIENDLY!] -> preview only, NO auto-ACCEPT!
	fg.target.target_type = { type = "hit", range = 1, friendlyfire = true }
	fg.target.target = { x = 6, y = 5 }
	target_actors["6,5"] = friendly_actor
	latest_triggered = {}
	binds.MOVE_RIGHT()
	check(#latest_triggered == 0, "M8/B56r M1: real Mobile.evaluateTarget on friendly actor blocks auto-ACCEPT (preview only)")

	-- Batch 57 #3-M1: Nature's Touch (is_heal + first_target="friend") and Nature's Equilibrium stage 2
	-- must NEVER enter melee instant dir (both with and without immediate_melee_keys)!
	fg.target.target_type = { type = "hit", range = 1, first_target = "friend", talent = { is_heal = true } }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"B57 #3-M1: Nature's Touch (is_heal, range=1) excluded without immediate_melee_keys")
	fg.target.target_type = { type = "hit", range = 1, first_target = "friend", immediate_keys = true, _orig_first_target = "friend", talent = { is_heal = true } }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"B57 #3-M1: Nature's Touch excluded with immediate_melee_keys")
	fg.target.target_type = { type = "hit", range = 1, first_target = "friend" }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"B57 #3-M1: Nature's Equilibrium stage 2 (first_target='friend', no immediate_keys) excluded")
	fg.target.target_type = { type = "hit", range = 1, first_target = "friend", immediate_keys = true, _orig_first_target = "friend" }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"B57 #3-M1: Nature's Equilibrium stage 2 (_orig_first_target='friend', immediate_keys=true) excluded")
	fg.target.target_type = { type = "hit", range = 1, ball = 2 }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fg) == false,
		"B57 #3-M1: direct geometry field ball excluded")
	-- Direct typ.x / typ.y origin support
	fg.target.target_type = { type = "hit", range = 1, x = 9, y = 7 }
	fg.target.target = { x = 10, y = 7 }
	target_actors["10,7"] = hostile_actor
	set_dir_calls = {}
	latest_triggered = {}
	binds.MOVE_RIGHT()
	check(#set_dir_calls == 1 and set_dir_calls[1].src.x == 9 and set_dir_calls[1].src.y == 7,
		"B57 #3-M1: typ.x/typ.y origin respected")
end

--------------------------------------------------------------------------------
-- 6b. Batch 56r Major-3 & Batch 57 #4-M2: Real cache invalidation on map/player/turn/weak-fallback
--------------------------------------------------------------------------------
do
	local ui = Mobile.new()
	local spot_calls = 0
	local spotted = {}
	local map1 = setmetatable({
		w = 4, h = 4,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function() return false end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.TERRAIN and x == 2 and y == 1 then return { name = "Town", change_zone = "town-derth" } end
			if layer == Map.TERRAIN then return { name = "Plains" } end
			return nil
		end,
	})
	local map2 = setmetatable({
		w = 4, h = 4,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function() return false end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.TERRAIN and x == 2 and y == 1 then return { name = "Town", change_zone = "town-derth" } end
			if layer == Map.TERRAIN then return { name = "Plains" } end
			return nil
		end,
	})
	local lvl = { map = map1, entities = {} }
	local player = {
		x = 1, y = 1, dead = false, life = 100, max_life = 100,
		attr = function() return nil end,
		spotHostiles = function() spot_calls = spot_calls + 1; return spotted end,
	}
	local player2 = {
		x = 1, y = 1, dead = false, life = 100, max_life = 100,
		attr = function() return nil end,
		spotHostiles = function() spot_calls = spot_calls + 1; return { { actor = { name = "P2Foe" } } } end,
	}
	game.uiset = ui
	game.player = player
	game.zone = { wilderness = true, short_name = "wilderness" }
	game.level = lvl
	game.turn = 500

	-- Populate _smart_alert on map1
	local a1 = ui:getSmartMapAlertState(player, lvl)
	check(a1 == false, "B56r M3: _smart_alert clear on map1")

	-- Swap level.map to map2 on the EXACT SAME level & turn, with a hostile now present!
	lvl.map = map2
	spotted = { { actor = { name = "Ambush" } } }
	local calls_before = spot_calls
	local a2 = ui:getSmartMapAlertState(player, lvl)
	check(a2 == true and spot_calls > calls_before, "B56r M3: replacing level.map invalidates _smart_alert on same turn")

	-- Directly verify _visible_hostile_cache invalidation on map swap (clear _smart_alert + _worldmap_goto_probe_cache)
	ui._smart_alert = nil
	ui._worldmap_goto_probe_cache = nil
	ui._visible_hostile_cache = nil
	lvl.map = map1
	spotted = {}
	check(Mobile.hasWorldmapGotoDestinations(player, lvl, { uiset = ui }) == true, "B57 #4-M2: cache primed on map1")
	check(ui._visible_hostile_cache and ui._visible_hostile_cache.map == map1, "B57 #4-M2: _visible_hostile_cache bound to map1")
	ui._worldmap_goto_probe_cache = nil
	lvl.map = map2
	spotted = { { actor = { name = "Patrol" } } }
	check(Mobile.hasWorldmapGotoDestinations(player, lvl, { uiset = ui }) == false
		and ui._visible_hostile_cache.map == map2,
		"B57 #4-M2: replacing level.map invalidates _visible_hostile_cache on same turn")

	-- Player switch invalidates cache on same level/map/turn
	ui._worldmap_goto_probe_cache = nil
	lvl.map = map1
	spotted = {}
	check(Mobile.hasWorldmapGotoDestinations(player, lvl, { uiset = ui }) == true, "B57 #4-M2: player1 sees Go To")
	check(Mobile.hasWorldmapGotoDestinations(player2, lvl, { uiset = ui }) == false, "B57 #4-M2: switching to player2 invalidates cache")

	-- Weak-keyed fallback path (uiset = nil) works and invalidates on player switch
	game.uiset = nil
	check(Mobile.hasWorldmapGotoDestinations(player, lvl) == true, "B57 #4-M2: weak-keyed fallback (uiset=nil) works for player1")
	check(Mobile.hasWorldmapGotoDestinations(player2, lvl) == false, "B57 #4-M2: weak-keyed fallback invalidates on player2")
	game.uiset = ui

	-- Real non-wilderness _hasAutofightVisibleHostile() cache invalidation across map / player / turn
	game.zone = { wilderness = false, short_name = "trollmire" }
	local foe = { x = 2, y = 1, dead = false, __is_actor = true, isActor = true, life = 20 }
	local af_lvl
	local function makeAfMap()
		return setmetatable({ w = 4, h = 4, seens = function() return true end }, {
			__call = function(_, x, y, layer)
				if layer == Map.ACTOR and x == 2 and y == 1 and af_lvl and af_lvl.entities[1] == foe then
					return foe
				end
				return nil
			end,
		})
	end
	local af_map1 = makeAfMap()
	local af_map2 = makeAfMap()
	af_lvl = { map = af_map1, entities = {} }
	local af_p1 = { x = 1, y = 1, dead = false, canSee = function() return true end, reactionToward = function() return -100 end }
	local af_p2 = { x = 1, y = 1, dead = false, canSee = function() return true end, reactionToward = function() return 100 end }
	check(ui:_hasAutofightVisibleHostile(af_p1, af_lvl, af_map1, 600) == false, "B57 #4-M2: autofight false on empty af_map1")
	af_lvl.entities = { [1] = foe }
	check(ui:_hasAutofightVisibleHostile(af_p1, af_lvl, af_map1, 600) == false, "B57 #4-M2: autofight hits cache on same (lvl,map,turn,player)")
	af_lvl.map = af_map2
	check(ui:_hasAutofightVisibleHostile(af_p1, af_lvl, af_map2, 600) == true, "B57 #4-M2: autofight invalidates on map swap")
	-- N2: same (af_p1, af_lvl, af_map2) with only turn changing 600 -> 610 invalidates cache
	af_lvl.entities = {}
	check(ui:_hasAutofightVisibleHostile(af_p1, af_lvl, af_map2, 600) == true, "B57r N2: same turn=600 still hits cache")
	check(ui:_hasAutofightVisibleHostile(af_p1, af_lvl, af_map2, 610) == false, "B57r N2: turn 600->610 invalidates cache for same (player,level,map)")
	af_lvl.entities = { [1] = foe }
	check(ui:_hasAutofightVisibleHostile(af_p1, af_lvl, af_map2, 620) == true, "B57r N2: turn 610->620 picks up foe")
	check(ui:_hasAutofightVisibleHostile(af_p2, af_lvl, af_map2, 620) == false, "B57 #4-M2: autofight invalidates on player switch")

	-- setupMinimap clears _smart_alert without causing duplicate session alert logs
	local alert_logs = 0
	local orig_log = game.log
	game.log = function() alert_logs = alert_logs + 1 end
	ui._smart_alert = nil
	ui._smart_alert_notified = nil
	spotted = { { actor = { name = "Foe" } } }
	ui:getSmartMapAlertState(player, lvl)
	check(ui._smart_alert ~= nil and alert_logs == 1, "B57: first alert logs once")
	ui:setupMinimap(lvl)
	check(ui._smart_alert == nil, "B56r M3: setupMinimap clears _smart_alert")
	ui:getSmartMapAlertState(player, lvl)
	check(alert_logs == 1, "B57: setupMinimap floor change does NOT re-spam session alert log")
	game.log = orig_log

	-- B57 #4-M2: openHotkeySlotMenu dropped unidentified item must NOT leak force_id internal key
	local drop_player = {
		hotkey = { [1] = { "inventory", "Secret Artifact of Doom" } },
		findInAllInventories = function() return nil end,
		talents = {},
	}
	local captured_cur_name = nil
	local orig_picker = package.loaded["mod.dialogs.MobileHotkeyPicker"]
	package.loaded["mod.dialogs.MobileHotkeyPicker"] = {
		new = function(opts)
			captured_cur_name = opts.cur_name
			return { _mock = true }
		end,
	}
	local orig_dlg_init = package.loaded["engine.ui.Dialog"].init
	local orig_dlg_setup = package.loaded["engine.ui.Dialog"].setupUI
	package.loaded["engine.ui.Dialog"].init = function() end
	package.loaded["engine.ui.Dialog"].setupUI = function() end
	ui:openHotkeySlotMenu(1, drop_player)
	package.loaded["engine.ui.Dialog"].init = orig_dlg_init
	package.loaded["engine.ui.Dialog"].setupUI = orig_dlg_setup
	package.loaded["mod.dialogs.MobileHotkeyPicker"] = orig_picker
	check(captured_cur_name ~= nil and captured_cur_name ~= "Secret Artifact of Doom",
		"B57 #4-M2: dropped item hotkey menu hides force_id internal key (got " .. tostring(captured_cur_name) .. ")")
end

--------------------------------------------------------------------------------
-- 7. P2 fixes: Zone.lua 5x xpcall, adjacent hostile-on-trap, air clamp, 2-col compact_text,
--    Button #GOLD# centering, TouchManager hover guard
--------------------------------------------------------------------------------
do
	-- P2.1: Zone:getLevel wraps all 5 simpleWaiterTip branches in xpcall and calls popup:done() on error
	local popups = {}
	package.loaded["engine.ui.Dialog"].simpleWaiterTip = function()
		local p = { done_called = 0 }
		p.done = function(self) self.done_called = self.done_called + 1 end
		popups[#popups + 1] = p
		return p
	end
	package.loaded["engine.Level"] = {}
	package.loaded["engine.Generator"] = {}
	package.loaded["engine.Entity"] = {}
	package.loaded["engine.interface.ObjectIdentify"] = {}
	_G.savefile_pipe = { doLoad = function() error("corrupt_save") end }
	local Zone = require "engine.Zone"
	local modes = { "zone_temporary", "zone", "memory", true, false }
	for idx, pers in ipairs(modes) do
		local z = setmetatable({
			short_name = "testzone",
			leaveLevel = function() end,
			getLoadTips = function() return nil end,
			getLevelData = function() return { persistent = pers } end,
			temp_memory_levels = { [1] = { map = { recreate = function() error("boom_temp") end } } },
			memory_levels = { [1] = { map = { recreate = function() error("boom_zone") end } } },
			newLevel = function() error("boom_new") end,
		}, { __index = Zone })
		local fake_g = {
			save_name = "test",
			memory_levels = { ["testzone-1"] = { map = { recreate = function() error("boom_mem") end } } },
			setLevel = function() end,
		}
		local before = #popups
		local ok = pcall(Zone.getLevel, z, fake_g, 1, nil, true)
		check(ok == false, "P2 Zone branch " .. idx .. " rethrows error")
		check(#popups == before + 1 and popups[#popups].done_called == 1,
			"P2 Zone branch " .. idx .. " calls popup:done() on error")
	end

	-- P2.2: Adjacent hostile on known trap -> "hostile"; non-adjacent hostile on known trap -> "trap"
	local ui = Mobile.new()
	local player = { x = 5, y = 5, canSee = function() return true end, reactionToward = function() return -100 end }
	local trap = { faction = "enemies", knownBy = function() return true end }
	local enemy = { dead = false }
	local tmap = setmetatable({
		seens = function() return true end,
		remembers = function() return true end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.TRAP and (x == 6 or x == 7) and y == 5 then return trap end
			if layer == Map.ACTOR and (x == 6 or x == 7) and y == 5 then return enemy end
			return nil
		end,
	})
	check(ui:_classifyMapTapTile(6, 5, tmap, player) == "hostile", "P2: adjacent (dist=1) hostile on known trap -> hostile")
	check(ui:_classifyMapTapTile(7, 5, tmap, player) == "trap", "P2: non-adjacent (dist=2) hostile on known trap -> trap")

	-- P2.3: collectPlayerResources clamps air to max_count and omits regen on compact_text
	package.loaded["engine.interface.ActorResource"] = nil
	local rp = {
		air = 50, max_air = 100, air_regen = -2.0,
		mana = 80, max_mana = 100, mana_regen = 1.5,
		stamina = 60, max_stamina = 100, stamina_regen = 2.0,
		equilibrium = 10, max_equilibrium = 100, equilibrium_regen = -0.5,
		vim = 40, max_vim = 100, vim_regen = 0.5,
	}
	local res4 = Mobile.collectPlayerResources(rp, 3)
	check(#res4 == 3 and res4[1].id == "air", "P2: collectPlayerResources with air clamps strictly to max_count=3")
	check(res4[2].text:find("+", 1, true) ~= nil, "P2: single-col text retains +regen suffix")
	check(res4[2].compact_text:find("+", 1, true) == nil, "P2: 2-col compact_text omits +regen suffix")

	-- P2.4: unregisterMobileZones clears _hk_armed_* and _updateJoystickRepeat clears next_repeat_t on consumed_until_up
	ui._hk_armed_active = true
	ui._hk_armed_slot = 3
	ui:unregisterMobileZones({ unregisterZone = function() end })
	check(ui._hk_armed_active == false and ui._hk_armed_slot == nil, "P2: unregisterMobileZones clears _hk_armed_*")

	ui:resetJoystickState()
	ui._joystick.active = true
	ui._joystick.dir = "MOVE_RIGHT"
	ui._joystick.next_repeat_t = 900
	ui._dispatchJoystickDir = function(self) self._joystick.consumed_until_up = true end
	game.player = { dead = false }
	game.dialogs = {}
	ui:_updateJoystickRepeat(1000)
	check(ui._joystick.next_repeat_t == 0, "P2: _updateJoystickRepeat sets next_repeat_t=0 when consumed_until_up")

	-- P2.5: TouchManager:_emitHoverPreview skips unfocusable widget
	local TouchManager = require "engine.TouchManager"
	local motion_called = 0
	local fake_m = { receiveMouseMotion = function() motion_called = motion_called + 1 end }
	game.mouse = fake_m
	TouchManager:_emitHoverPreview(fake_m, 10, 10, { widget = { can_focus = false, can_focus_mouse = false } })
	check(motion_called == 0, "P2: _emitHoverPreview skips unfocusable widget")
	TouchManager:_emitHoverPreview(fake_m, 10, 10, { widget = { can_focus = true } })
	check(motion_called == 1, "P2: _emitHoverPreview fires for focusable widget")

	-- P2.6: Button #GOLD# centering matches plain text width
	local Button = require "engine.ui.Button"
	local font = core.display.newFont()
	local b_plain = setmetatable({ text = "[Active]", force_w = 120, font = font, mouse = { reset = function() end, registerZone = function() end }, key = { reset = function() end, addBind = function() end } }, { __index = Button })
	local b_gold = setmetatable({ text = "#GOLD#[Active]#LAST#", force_w = 120, font = font, mouse = { reset = function() end, registerZone = function() end }, key = { reset = function() end, addBind = function() end } }, { __index = Button })
	b_plain:generate()
	b_gold:generate()
	check(b_gold._text_ox == b_plain._text_ox and b_gold._text_ox > 0,
		("P2: #GOLD# button _text_ox (%s) matches plain button (%s)"):format(tostring(b_gold._text_ox), tostring(b_plain._text_ox)))
end

print(("mobile_ui_56_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
