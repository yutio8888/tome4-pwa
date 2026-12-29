-- Batch 54 comprehensive regression test:
--  1. Melee single-tile instant direction release (GameTargeting + Mobile joystick lock)
--  2. Right-rail hotkey enlargement + Bag/Skills <-> targeting bar swap + edge deadzone + same-slot release
--  3. Store door / beneficial / friendly trap excluded from isKnownTrapAt & _classifyMapTapTile
--  4. Smart map tap mode + one-time migration + damage alert + 2-action cooldown + universal trap/hazard guard
--  5. Peaceful town dynamic "Stores" context pill & store list dialog (auto-hides during town invasion)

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

-- Minimal environment mocks
_G._t = function(s) return s end
_G.string.tformat = function(s, ...) return s:format(...) end
_G.string.toTString = function(s) return s end

local mock_mobile = true
local mock_dp_scale = 1.4
local mock_now_ms = 1000
local haptics = {}

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isZhHans = function() return true end,
	dp = function(v) return v * mock_dp_scale end,
	sp = function(v) return v * mock_dp_scale end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	haptic = function(kind) haptics[#haptics + 1] = kind end,
	getHudSafeArea = function() return { x = 87, y = 8, w = 1627, h = 771 } end,
}

_G.core = {
	game = {
		getTime = function() return mock_now_ms end,
		getFrameTime = function() return mock_now_ms end,
	},
	display = {
		size = function() return 1720, 780 end,
		getSafeArea = function() return 87, 8, 1627, 771 end,
		drawQuad = function() end,
		newFont = function()
			return {
				size = function(_, s) return #(tostring(s or "")) * 7, 16 end,
				lineSkip = function() return 18 end,
				draw = function() return {} end,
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
		mobile_map_tap_mode = "confirm",
		mobile_map_tap_mode_migrated_v2 = false,
	},
}

-- Minimal engine class/module stubs
package.loaded["engine.class"] = true
_G.class = {
	make = function(m)
		m.__index = m
		function m.new(...)
			local o = setmetatable({}, m)
			if o.init then o:init(...) end
			return o
		end
		return m
	end,
	inherit = function(base)
		return function(m)
			setmetatable(m, { __index = base })
			m.__index = m
			function m.new(...)
				local o = setmetatable({}, m)
				if o.init then o:init(...) end
				return o
			end
			return m
		end
	end,
}

local latest_binds = nil
local latest_triggered = {}
_G.engine = {
	KeyBind = {
		new = function()
			latest_binds = {}
			return {
				addCommands = function() end,
				addBinds = function(_, t) for k, v in pairs(t) do latest_binds[k] = v end end,
				triggerVirtual = function(_, act)
					latest_triggered[#latest_triggered + 1] = act
					if latest_binds[act] then latest_binds[act]() end
				end,
			}
		end,
	},
}
package.loaded["engine.KeyBind"] = _G.engine.KeyBind
package.loaded["engine.Target"] = { new = function() return { target = {} } end }
package.loaded["engine.Map"] = { TERRAIN = 1, ACTOR = 2, OBJECT = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.MapEffect"] = {}
package.loaded["engine.Tiles"] = {}
package.loaded["engine.Entity"] = {}
package.loaded["engine.LogDisplay"] = {}
package.loaded["engine.ui.Base"] = {}
package.loaded["engine.HotkeysIconsDisplay"] = {
	new = function(_, x, y, w, h, _, _, _, iw, ih)
		return {
			x = x, y = y, w = w, h = h, iw = iw, ih = ih,
			enableShadow = function() end,
			resize = function(self, nx, ny, nw, nh) self.x, self.y, self.w, self.h = nx, ny, nw, nh end,
			onMouse = function(self) self.clicks = (self.clicks or 0) + 1 end,
			clicks = 0,
		}
	end,
}

local last_list_popup = nil
package.loaded["engine.ui.Dialog"] = {
	listPopup = function(_, title, desc, list, w, h, fct)
		last_list_popup = { title = title, desc = desc, list = list, fct = fct }
		return last_list_popup
	end,
}
package.loaded["mod.class.uiset.MobileInspectCard"] = {}
package.loaded["mod.class.uiset.Minimalist"] = setmetatable({
	init = function() end,
	setupMouse = function() end,
	displayHotkeys = function(self)
		if game and game.mouse and game.mouse.registerZone and not game.mouse:getZone("hotkeys") then
			local hk = self.layout and self.layout.hotkeys or { x = 0, y = 0, w = 120, h = 160 }
			game.mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys", false)
		end
	end,
}, { __index = _G })

local GameTargeting = require "engine.interface.GameTargeting"
local Mobile = require "class.uiset.Mobile"
local Map = require "engine.Map"

local function make_mock_mouse()
	local m = { areas = {}, by_name = {} }
	function m:registerZone(x, y, w, h, fct, mode, name, front)
		local z = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, name = name }
		if front then table.insert(self.areas, 1, z) else self.areas[#self.areas + 1] = z end
		if name then self.by_name[name] = z end
		return z
	end
	function m:unregisterZone(name)
		for i = #self.areas, 1, -1 do
			if self.areas[i].name == name then table.remove(self.areas, i) end
		end
		self.by_name[name] = nil
	end
	function m:getZone(name) return self.by_name[name] end
	return m
end

local saved_settings = {}
local game_logs = {}
_G.game = {
	w = 1720, h = 780, turn = 1, dialogs = {},
	mouse = make_mock_mouse(),
	saveSettings = function(_, k, v) saved_settings[k] = v end,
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
-- 1. One-time migration from legacy "confirm" -> "smart" (without clobbering manual choice)
--------------------------------------------------------------------------------
do
	config.settings.mobile_map_tap_mode = "confirm"
	config.settings.mobile_map_tap_mode_migrated_v2 = false
	saved_settings = {}

	local migrated = Mobile.migrateMapTapModeOnce()
	check(migrated == true, "T5: first migration runs")
	check(config.settings.mobile_map_tap_mode == "smart", "T5: legacy confirm migrates to smart")
	check(config.settings.mobile_map_tap_mode_migrated_v2 == true, "T5: migration flag set true")
	check(saved_settings["mobile_settings"] and saved_settings["mobile_settings"]:find('mobile_map_tap_mode = "smart"', 1, true) ~= nil,
		"T5: migration persisted to mobile_settings")

	-- Manual user switch back to confirm must NOT be overwritten
	config.settings.mobile_map_tap_mode = "confirm"
	local migrated2 = Mobile.migrateMapTapModeOnce()
	check(migrated2 == false, "T5: second migration is a no-op")
	check(config.settings.mobile_map_tap_mode == "confirm", "T5: manual confirm choice preserved")
	config.settings.mobile_map_tap_mode = "smart"
end

--------------------------------------------------------------------------------
-- 2. Task 2: Melee single-tile instant direction release + joystick lock
--------------------------------------------------------------------------------
do
	local set_dir_calls = {}
	local instant_cast_notified = 0
	local can_confirm = true

	local source_actor = { name = "Player", x = 5, y = 5 }
	local enemy_actor = { name = "Orc", x = 6, y = 5 }
	local fake_game = {
		player = source_actor,
		target_mode = "exclusive",
		target_style = "lock",
		target = {
			active = true,
			source_actor = source_actor,
			target = { x = 6, y = 5, entity = enemy_actor },
			target_type = { type = "hit", range = 1 },
			setDirFrom = function(self, dir, src)
				set_dir_calls[#set_dir_calls + 1] = { dir = dir, src = src }
			end,
			freemove = function() set_dir_calls[#set_dir_calls + 1] = { freemove = true } end,
			scan = function() set_dir_calls[#set_dir_calls + 1] = { scan = true } end,
			setSpot = function() end,
		},
		normal_key = { triggerVirtual = function() end },
		level = { map = { getTileToScreen = function() return 100, 100 end } },
		targetMode = function() end,
		uiset = {
			supports_mobile_target_confirmation = true,
			canConfirmMobileTarget = function() return can_confirm end,
			clearTargetingSessionState = function() end,
			onMobileMeleeDirInstantCast = function() instant_cast_notified = instant_cast_notified + 1 end,
		},
	}
	latest_triggered = {}
	GameTargeting.targetSetupKey(fake_game)
	local binds = latest_binds
	local triggered = latest_triggered

	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == true, "T2: range=1 is melee instant dir target")
	fake_game.target.target_type = { type = "bolt", range = 8 }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == false, "T2: ranged bolt (range=8) stays preview+confirm")
	fake_game.target.target_type = { type = "cone", range = 0, radius = 5 }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == false, "T2: self AoE (range=0) stays preview+confirm")
	-- M1 counter-examples: AoE at range=1 and ranged immediate_keys MUST be false
	fake_game.target.target_type = { type = "ball", range = 1, radius = 3 }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == false, "M1: ball range=1 radius=3 excluded")
	fake_game.target.target_type = { type = "cone", range = 1, radius = 5 }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == false, "M1: cone range=1 radius=5 excluded")
	fake_game.target.target_type = { type = "bolt", range = 8, immediate_keys = true }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == false, "M1: ranged immediate_keys (range=8) excluded")
	fake_game.target.target_type = { type = "hit", immediate_keys = true, range = 1 }
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == true, "T2: immediate_keys=true range=1 is melee instant dir target")

	-- Desktop mode must NEVER trigger mobile melee instant dir
	mock_mobile = false
	check(GameTargeting.isMobileMeleeInstantDirTarget(fake_game) == false, "T2: desktop mode unaffected")
	mock_mobile = true

	-- Fire MOVE_RIGHT (6) on melee range=1: uses source_actor (NOT target.entity!) and triggers ACCEPT
	fake_game.target.target_type = { type = "hit", range = 1 }
	latest_triggered = {}
	set_dir_calls = {}
	instant_cast_notified = 0
	binds.MOVE_RIGHT()
	check(#set_dir_calls == 1 and set_dir_calls[1].dir == 6 and set_dir_calls[1].src == source_actor,
		"T2: MOVE_RIGHT calls setDirFrom(6, source_actor), never target.entity")
	check(latest_triggered[1] == "ACCEPT", "T2: MOVE_RIGHT auto-triggers ACCEPT")
	check(instant_cast_notified == 1, "T2: notifies uiset:onMobileMeleeDirInstantCast()")

	-- RUN_LEFT (4) from D-pad/joystick also triggers instant release
	latest_triggered = {}
	set_dir_calls = {}
	binds.RUN_LEFT()
	check(#set_dir_calls == 1 and set_dir_calls[1].dir == 4 and set_dir_calls[1].src == source_actor,
		"T2: RUN_LEFT also calls setDirFrom(4, source_actor)")
	check(latest_triggered[1] == "ACCEPT", "T2: RUN_LEFT auto-triggers ACCEPT")

	-- MOVE_STAY must NEVER auto-confirm
	latest_triggered = {}
	binds.MOVE_STAY()
	check(#latest_triggered == 0, "T2: MOVE_STAY never auto-confirms")

	-- Invalid target (canConfirmMobileTarget == false) must NOT trigger ACCEPT
	can_confirm = false
	latest_triggered = {}
	binds.MOVE_UP()
	check(#latest_triggered == 0, "T2: invalid target does not auto-ACCEPT")
	can_confirm = true

	-- Joystick lock after melee instant cast + N2 dead/dialog reset priority
	local ui = Mobile.new()
	ui:resetJoystickState()
	ui._joystick.active = true
	ui._joystick.dir = "MOVE_RIGHT"
	ui._joystick.next_repeat_t = mock_now_ms
	ui:onMobileMeleeDirInstantCast()
	check(ui._joystick.consumed_until_up == true, "T2: joystick locked after melee instant cast")
	check(ui:_dispatchJoystickDir("MOVE_RIGHT") == false, "T2: locked joystick suppresses normal movement dispatch")
	game.player = { dead = false }
	game.dialogs = {}
	check(ui:_updateJoystickRepeat(mock_now_ms + 500) == false, "T2: locked joystick suppresses repeat ticks")
	check(ui._joystick.active == true, "N2: locked joystick stays active while alive & no dialog")
	game.dialogs = { { _fake = true } }
	check(ui:_updateJoystickRepeat(mock_now_ms + 600) == false and ui._joystick.active == false and ui._joystick.consumed_until_up == false,
		"N2: dialog opening resets joystick even while consumed_until_up is true")
	game.dialogs = {}
	ui:resetJoystickState()
	check(ui._joystick.consumed_until_up == false, "T2: resetJoystickState clears lock")
end

--------------------------------------------------------------------------------
-- 3. Task 3: Right-rail hotkey enlargement + Bag/Skills swap + deadzone + same-slot release
--------------------------------------------------------------------------------
do
	mock_dp_scale = 1.4
	local L = Mobile.computeLayout({ x = 87, y = 8, w = 1627, h = 771 }, { dpad_visible = true, no_minimap = false, hud_layout = "sidebar" })
	check(L.is_sidebar == true, "T3: Pixel 8a uses sidebar layout")
	check(L.hotkeys.slot_s >= util.dp(45), "N5/T3: reclaimed right-rail hotkeys slot_s >= dp(45) (got " .. tostring(L.hotkeys.slot_s) .. " vs dp45=" .. tostring(util.dp(45)) .. ")")
	check(L.targeting.block_rect.y == L.bag_btn.y, "T3: targeting bar overlays Bag/Skills row")
	check(L.targeting.block_rect.y + L.targeting.block_rect.h <= L.hotkeys.y, "T3: targeting bar strictly above hotkeys")

	-- Verify syncMobileZones hides mobile_bag/mobile_skills during targeting and restores when not targeting
	local ui = Mobile.new()
	ui.layout = L
	local m = make_mock_mouse()
	game.mouse = m
	game.target = { active = false }
	ui:syncMobileZones(m, true)
	check(m:getZone("mobile_bag") ~= nil and m:getZone("mobile_skills") ~= nil, "T3: Bag & Skills active outside targeting")
	check(m:getZone("mobile_target_cast") == nil, "T3: targeting cast inactive outside targeting")

	local orig_key = game.key
	local t_key = { triggerVirtual = function() end }
	game.targetmode_key = t_key
	game.target = { active = true }
	game.key = t_key
	ui:syncMobileZones(m, true)
	check(m:getZone("mobile_bag") == nil and m:getZone("mobile_skills") == nil, "T3: Bag & Skills hidden/disabled during sidebar targeting")
	check(m:getZone("mobile_target_cast") ~= nil and m:getZone("mobile_target_cancel") ~= nil, "T3: targeting buttons active during targeting")
	game.key = orig_key
	game.target = { active = false }

	-- Edge deadzone on resolveHotkeySlotAt
	local hk = L.hotkeys
	local s_center = Mobile.resolveHotkeySlotAt(hk.x + hk.slot_s * 0.5, hk.y + hk.slot_s * 0.5, hk, 1, 0, { deadzone = true })
	local s_edge = Mobile.resolveHotkeySlotAt(hk.x + 1, hk.y + hk.slot_s * 0.5, hk, 1, 0, { deadzone = true })
	check(s_center == 1, "T3: center of slot 1 resolves to 1 with deadzone")
	check(s_edge == nil, "T3: 1px inside slot edge rejected by deadzone")

	-- Same-slot press/release on real hotkey zone handler
	ui.hotkeys_display = { onMouse = function(self) self.clicks = (self.clicks or 0) + 1 end, clicks = 0 }
	ui.hotkeys_display_icons = { mobile_slot_offset = 0 }
	ui.sizes = {}
	game.player = { hotkey_page = 1, hotkey = {} }
	ui:displayHotkeys(1, 0, 0)
	local hz = m:getZone("hotkeys")
	check(hz ~= nil and hz._mobile_guarded == true, "T3: hotkey zone wrapped")

	local c1x, c1y = hk.x + hk.slot_s * 0.5, hk.y + hk.slot_s * 0.5
	local c2x, c2y = hk.x + hk.slot_s * 1.5, hk.y + hk.slot_s * 0.5
	-- Press slot 1, release slot 1 -> fires
	hz.on_press(true, c1x, c1y, nil, "f1")
	hz.on_press(false, c1x, c1y, nil, "f1")
	hz.fct("left", c1x, c1y, 0, 0, 0, 0, "button")
	check(ui.hotkeys_display.clicks == 1, "T3: same-slot press & release fires hotkey")

	-- Press slot 1, slide to slot 2 and release -> cancels cleanly
	hz.on_press(true, c1x, c1y, nil, "f2")
	hz.on_press(false, c2x, c2y, nil, "f2")
	hz.fct("left", c2x, c2y, 0, 0, 0, 0, "button")
	check(ui.hotkeys_display.clicks == 1, "T3: slide-off to neighbor slot cancels without firing")

	-- Press in deadzone, release in slot 1 -> cancels cleanly
	hz.on_press(true, hk.x + 1, c1y, nil, "f3")
	hz.on_press(false, c1x, c1y, nil, "f3")
	hz.fct("left", c1x, c1y, 0, 0, 0, 0, "button")
	check(ui.hotkeys_display.clicks == 1, "T3: press in deadzone cancels without firing")

	-- N3: zone_gen change between press and release MUST cancel cleanly
	hz.on_press(true, c1x, c1y, nil, "f4")
	ui._zone_gen = (ui._zone_gen or 0) + 1
	hz.on_press(false, c1x, c1y, nil, "f4")
	hz.fct("left", c1x, c1y, 0, 0, 0, 0, "button")
	check(ui.hotkeys_display.clicks == 1, "N3: zone rebuild between press & release cancels hotkey")

	-- N3: 2nd finger interleaving while 1st finger holds slot 1 does NOT corrupt armed slot
	hz.on_press(true, c1x, c1y, nil, "f5a")
	hz.on_press(true, c2x, c2y, nil, "f5b")
	hz.on_press(false, c2x, c2y, nil, "f5b")
	hz.on_press(false, c1x, c1y, nil, "f5a")
	hz.fct("left", c1x, c1y, 0, 0, 0, 0, "button")
	check(ui.hotkeys_display.clicks == 2, "N3: interleaved 2nd finger ignored; 1st finger same-slot release still fires")

	-- Major-1 (REAL TouchManager): full dual-finger DOWN/UP tap dispatch on hotkeys
	-- Finger A DOWN slot 1 -> Finger B DOWN slot 2 -> Finger B UP (must NOT fire slot 2 or break A!) -> Finger A UP fires slot 1
	local TouchManager = require "engine.TouchManager"
	core.mouse.setTouchMouseEvents = function() return true end
	TouchManager:cancelAll("test_reset")
	TouchManager._initialized = false
	m.receiveMouse = function(self, button, mx, my, isdown)
		if isdown then return end
		for i = 1, #self.areas do
			local z = self.areas[i]
			if mx >= z.x1 and mx < z.x2 and my >= z.y1 and my < z.y2 then
				if z.fct then z.fct(button, mx, my, 0, 0, mx - z.x1, my - z.y1, "button") end
				return
			end
		end
	end
	m.receiveMouseMotion = function() end
	local clicks_before = ui.hotkeys_display.clicks
	TouchManager:onTouch(m, 101, c1x, c1y, 0, 0, 1, false, false, 1, 1000) -- Finger A DOWN slot 1
	TouchManager:onTouch(m, 102, c2x, c2y, 0, 0, 1, false, false, 1, 1020) -- Finger B DOWN slot 2 (ignored)
	TouchManager:onTouch(m, 102, c2x, c2y, 0, 0, 0, true,  false, 1, 1040) -- Finger B UP slot 2 (must NOT tap!)
	check(ui.hotkeys_display.clicks == clicks_before, "Major-1 (TouchManager): 2nd finger UP on slot 2 does NOT fire or clear A")
	check(ui._hk_armed_slot == 1, "Major-1 (TouchManager): Finger A armed slot 1 preserved after Finger B UP")
	-- Also test Finger B DOWN/UP on the SAME slot 1 while Finger A holds slot 1
	TouchManager:onTouch(m, 103, c1x, c1y, 0, 0, 1, false, false, 1, 1050)
	TouchManager:onTouch(m, 103, c1x, c1y, 0, 0, 0, true,  false, 1, 1070)
	check(ui.hotkeys_display.clicks == clicks_before, "Major-1 (TouchManager): 2nd finger UP on same slot 1 does NOT prematurely fire")
	-- Finally Finger A UP on slot 1 fires cleanly!
	TouchManager:onTouch(m, 101, c1x, c1y, 0, 0, 0, true,  false, 1, 1090)
	check(ui.hotkeys_display.clicks == clicks_before + 1, "Major-1 (TouchManager): Finger A UP cleanly fires slot 1")
	TouchManager:cancelAll("test_done")
end

--------------------------------------------------------------------------------
-- 4. Task 4 & 5: Trap exclusion (stores/friendly) + Smart mode + Cooldown + Universal Hazard
--------------------------------------------------------------------------------
do
	config.settings.mobile_map_tap_mode = "smart"
	config.settings.mobile_map_tap_mode_migrated_v2 = true
	local ui = Mobile.new()
	local mr = ui.layout.map_rect

	local spotted_list = {}
	local player = {
		x = 5, y = 5, life = 100, max_life = 100,
		canSee = function() return true end,
		reactionToward = function(_, a) return a._reaction or -100 end,
		spotHostiles = function() return spotted_list end,
	}

	local store_door = { is_store = true, store = { inven = { { "sword" } } }, knownBy = function() return true end, name = "Weapon Store" }
	local beneficial_trap = { beneficial_trap = true, knownBy = function() return true end }
	local friendly_trap = { faction = "allied", _reaction = 100, knownBy = function() return true end }
	local hostile_trap = { faction = "enemies", _reaction = -100, knownBy = function() return true end }
	local lava_floor = { type = "floor", subtype = "lava", mindam = 15, maxdam = 30, on_stand = function() end }
	local normal_floor = { type = "floor", subtype = "grass" }
	local enemy = { x = 7, y = 5, dead = false, isActor = true, life = 40, _reaction = -100 }

	local traps = {
		["2,5"] = store_door,
		["3,5"] = beneficial_trap,
		["4,5"] = friendly_trap,
		["6,5"] = hostile_trap,
	}
	local terrains = {
		["8,5"] = lava_floor,
	}
	local actors = {
		["7,5"] = enemy,
	}

	local map = setmetatable({
		w = 20, h = 20, tile_w = 32, tile_h = 32, zoom = 1,
		seens = function() return true end,
		remembers = function() return true end,
		getDisplayedMouseTile = function(_, mx, my)
			return math.floor((mx - mr.x) / 32), math.floor((my - mr.y) / 32)
		end,
		checkEntity = function() return false end,
	}, {
		__call = function(_, x, y, layer)
			local key = x .. "," .. y
			if layer == Map.TRAP then return traps[key] end
			if layer == Map.TERRAIN then return terrains[key] or normal_floor end
			if layer == Map.ACTOR then return actors[key] end
			return nil
		end,
	})

	local function tilePx(tx, ty) return mr.x + tx * 32 + 16, mr.y + ty * 32 + 16 end

	game.player = player
	game.level = { map = map, entities = {} }
	game.turn = 10
	game.dialogs = {}
	game_logs = {}

	-- Task 4: Store door, beneficial trap, friendly trap are NOT traps; hostile trap IS trap
	check(Mobile.isKnownTrapAt(map, 2, 5, player) == false, "T4: store entrance is NOT a trap")
	check(Mobile.isKnownTrapAt(map, 3, 5, player) == false, "T4: beneficial trap is NOT a hostile trap")
	check(Mobile.isKnownTrapAt(map, 4, 5, player) == false, "T4: friendly faction trap is NOT a hostile trap")
	check(Mobile.isKnownTrapAt(map, 6, 5, player) == true, "T4: hostile known trap IS a trap")
	check(ui:_classifyMapTapTile(2, 5, map, player) == "walk", "T4: store entrance classifies as walk")
	check(ui:_classifyMapTapTile(6, 5, map, player) == "trap", "T4: hostile trap classifies as trap")
	check(ui:_classifyMapTapTile(8, 5, map, player) == "hazard", "T5: lava floor classifies as hazard")
	check(ui:_classifyMapTapTile(1, 5, map, player) == "walk", "T5: normal floor classifies as walk")

	-- Task 5: Smart mode safe -> single tap moves immediately on normal floor & store door
	local px1, py1 = tilePx(1, 5)
	local px2, py2 = tilePx(2, 5)
	check(ui:handleMobileMapTap(px1, py1) == false, "T5: smart safe mode single-tap moves immediately")
	check(ui:handleMobileMapTap(px2, py2) == false, "T4+T5: smart safe mode single-tap enters store door")

	-- Universal trap & hazard guard in smart-safe AND direct modes!
	local tx6, ty6 = tilePx(6, 5)
	local lx8, ly8 = tilePx(8, 5)
	check(ui:handleMobileMapTap(tx6, ty6) == true and ui._map_tap_preview.kind == "trap",
		"T5: smart-safe blocks known hostile trap")
	check(ui:handleMobileMapTap(lx8, ly8) == true and ui._map_tap_preview.kind == "hazard",
		"T5: smart-safe requires 1st preview on lava hazard")
	check(ui:handleMobileMapTap(lx8, ly8) == false,
		"T5: smart-safe confirms lava hazard on 2nd tap")

	config.settings.mobile_map_tap_mode = "direct"
	check(ui:handleMobileMapTap(tx6, ty6) == true and ui._map_tap_preview.kind == "trap",
		"T5: direct mode STILL blocks known hostile trap")
	check(ui:handleMobileMapTap(lx8, ly8) == true and ui._map_tap_preview.kind == "hazard",
		"T5: direct mode STILL requires 2nd tap on lava hazard")
	check(ui:handleMobileMapTap(lx8, ly8) == false,
		"T5: direct mode confirms lava hazard on 2nd tap")

	-- M2: direct mode MUST require 2nd tap on adjacent visible hostile AND on hostile standing on lava
	local adj_enemy = { x = 5, y = 4, dead = false, isActor = true, life = 30, _reaction = -100 }
	actors["5,4"] = adj_enemy
	local ax, ay = tilePx(5, 4)
	check(ui:handleMobileMapTap(ax, ay) == true and ui._map_tap_preview.kind == "hostile",
		"M2: direct mode requires 2nd tap on adjacent visible hostile")
	check(ui:handleMobileMapTap(ax, ay) == false,
		"M2: direct mode confirms adjacent hostile on 2nd tap")

	actors["8,5"] = { x = 8, y = 5, dead = false, isActor = true, life = 30, _reaction = -100 }
	check(ui:handleMobileMapTap(lx8, ly8) == true and ui._map_tap_preview.kind == "hostile_hazard",
		"M2: hostile standing on lava still requires hazard confirmation in direct mode")
	check(ui:handleMobileMapTap(lx8, ly8) == false,
		"M2: 2nd tap confirms hostile_hazard")
	actors["8,5"] = nil
	actors["5,4"] = nil

	-- M2: preview kind change on same tile (walk -> hostile) must NOT confirm stale preview
	config.settings.mobile_map_tap_mode = "confirm"
	check(ui:handleMobileMapTap(px1, py1) == true and ui._map_tap_preview.kind == "walk",
		"M2: 1st tap previews empty walkable tile")
	actors["1,5"] = { x = 1, y = 5, dead = false, isActor = true, life = 30, _reaction = -100 }
	check(ui:handleMobileMapTap(px1, py1) == true and ui._map_tap_preview.kind == "hostile",
		"M2: tile changing from walk to hostile forces fresh confirmation instead of confirming stale preview")
	actors["1,5"] = nil
	ui:clearMapTapPreview()

	-- Smart mode alert via spotHostiles + one-time log notice + 20-tick (2-turn) cooldown
	config.settings.mobile_map_tap_mode = "smart"
	spotted_list = { { actor = enemy } }
	game.turn = 110
	check(ui:handleMobileMapTap(px1, py1) == true, "T5: smart alert switches walkable tap to 2-tap confirm")
	check(#game_logs == 1, "T5: first alert logs one-time session notice")
	check(ui:handleMobileMapTap(px1, py1) == false, "T5: 2nd tap in smart alert confirms")

	-- Hostiles clear: sub-tick redraws (112, 115) must NOT prematurely expire cooldown!
	spotted_list = {}
	game.turn = 112
	local a112, st112 = ui:getSmartMapAlertState(player, game.level)
	check(a112 == true and st112.in_cooldown == true and st112.cooldown_left == 2, "M3: sub-tick 112 stays in cooldown step 1 (cd=2)")
	game.turn = 115
	local a115, st115 = ui:getSmartMapAlertState(player, game.level)
	check(a115 == true and st115.in_cooldown == true and st115.cooldown_left == 2, "M3: sub-tick 115 stays in cooldown step 1 (cd=2)")

	-- 20-tick cooldown: turn 120 (elapsed=10 -> cd=2), turn 130 (elapsed=20 -> cd=1), expires at turn 140 (elapsed=30 > 20)
	game.turn = 120
	local a12, st12 = ui:getSmartMapAlertState(player, game.level)
	check(a12 == true and st12.in_cooldown == true and st12.cooldown_left == 2, "T5: cooldown step 1 (2 actions left)")
	check(ui:handleMobileMapTap(px1, py1) == true, "T5: cooldown step 1 still requires confirm")
	ui:clearMapTapPreview()

	game.turn = 130
	local a13, st13 = ui:getSmartMapAlertState(player, game.level)
	check(a13 == true and st13.in_cooldown == true and st13.cooldown_left == 1, "T5: cooldown step 2 (1 action left)")
	check(ui:handleMobileMapTap(px1, py1) == true, "T5: cooldown step 2 still requires confirm")
	ui:clearMapTapPreview()

	game.turn = 140
	local a14, st14 = ui:getSmartMapAlertState(player, game.level)
	check(a14 == false and st14.in_cooldown == false, "T5: cooldown expires after 2 actions (20 ticks)")
	check(ui:handleMobileMapTap(px1, py1) == false, "T5: back to single-tap after cooldown")

	-- Damage trigger without visible hostiles
	player.life = 80
	game.turn = 150
	local a15, st15 = ui:getSmartMapAlertState(player, game.level)
	check(a15 == true and st15.damaged_now == true, "T5: life drop triggers smart alert even without spotHostiles")
	check(#game_logs == 1, "T5: session notice only logged once per session")

	-- N4: same-turn heal then damage (80 -> 100 -> 90) triggers alert via turn_peak_life
	game.turn = 180 -- let 20-tick cooldown expire (180 - 150 = 30 > 20)
	local a180 = ui:getSmartMapAlertState(player, game.level)
	check(a180 == false, "N4: baseline clear on turn 180")
	player.life = 100
	ui:getSmartMapAlertState(player, game.level)
	player.life = 90
	local a180_drop, st180 = ui:getSmartMapAlertState(player, game.level)
	check(a180_drop == true and st180.damaged_now == true, "N4: same-turn heal-then-damage (80->100->90) triggers alert")

	-- M3: shield absorption drop triggers alert even when player.life is unchanged!
	game.turn = 210 -- cooldown expired
	player.attr = function(self, k) if k == "damage_shield" then return true end return nil end
	player.damage_shield_absorb = 100
	player.damage_shield_absorb_max = 100
	local a210 = ui:getSmartMapAlertState(player, game.level)
	check(a210 == false, "M3: baseline clear with full shield")
	game.turn = 220
	player.damage_shield_absorb = 60 -- absorbed 40 damage, life untouched!
	local a220, st220 = ui:getSmartMapAlertState(player, game.level)
	check(a220 == true and st220.damaged_now == true, "M3: shield absorption drop triggers smart alert even when life unchanged")
	player.attr = nil
	player.damage_shield_absorb = nil
	player.damage_shield_absorb_max = nil
end

--------------------------------------------------------------------------------
-- 5. Task 6 & M3/M4: Real town-derth/zone.lua + live revalidation on store activation
--------------------------------------------------------------------------------
do
	-- M3: Load real game/modules/tome/data/zones/town-derth/zone.lua (no fake town=true!)
	local derth_chunk = assert(loadfile("game/modules/tome/data/zones/town-derth/zone.lua"))
	local derth_zone = derth_chunk()
	derth_zone.short_name = "town-derth"
	check(derth_zone.town == nil, "M3: real town-derth/zone.lua does NOT set town=true")
	check(Mobile.isTownZone(derth_zone) == true, "M3: real town-derth recognized via store_levels_by_restock / town-*")
	check(Mobile.isTownZone({ wilderness = true, short_name = "wilderness" }) == false, "M3: wilderness is NOT a town")

	local entered_stores = {}
	local store_a = {
		is_store = true, name = "Armour Shop",
		store = { inven = { { "a", "b", "c" } } },
		block_move = function(self, x, y, who, act)
			entered_stores[#entered_stores + 1] = { store = self.name, x = x, y = y, who = who, act = act }
		end,
	}
	local store_b = {
		is_store = true, name = "Weapon Shop",
		store = { inven = { { "w1" } } },
		block_move = function(self, x, y, who, act)
			entered_stores[#entered_stores + 1] = { store = self.name, x = x, y = y, who = who, act = act }
		end,
	}
	local barred_door = { is_store = true, name = "Barred Door", store = nil }

	local trap_cells = {
		["2,3"] = store_b,
		["5,4"] = store_a,
		["7,4"] = barred_door,
	}
	local town_map = setmetatable({ w = 10, h = 10 }, {
		__call = function(_, x, y, layer)
			if layer == Map.TRAP then return trap_cells[x .. "," .. y] end
			return nil
		end,
	})
	local player = {
		x = 1, y = 1, dead = false,
		reactionToward = function(_, e) return e._reaction or 0 end,
		spotHostiles = function() return {} end,
	}
	local friendly_npc = { isActor = true, dead = false, _reaction = 100 }
	local invader = { isActor = true, dead = false, _reaction = -100 }

	game.player = player
	game.zone = derth_zone
	game.turn = 30
	game.level = { map = town_map, entities = { [1] = friendly_npc } }

	local stores = Mobile.collectPeacefulTownStores(player, game.level)
	check(#stores == 2, "M3/T6: real town-derth collects 2 real stores and excludes barred door (got " .. tostring(#stores) .. ")")
	check(stores[1].name == "Armour Shop" and stores[1].count == 3, "T6: sorted by name with item count")
	check(stores[2].name == "Weapon Shop" and stores[2].count == 1, "T6: second store Weapon Shop (1)")

	local pills = Mobile.getContextPills(player, game.level, { alert_active = false })
	local found_store_pill = nil
	for _, p in ipairs(pills) do
		if p.id == "town_stores" then found_store_pill = p end
	end
	check(found_store_pill ~= nil and found_store_pill.action == "MOBILE_TOWN_STORES", "M3/T6: real peaceful Derth shows town_stores pill")

	-- Town invasion (hostile actor anywhere in level.entities on next turn) hides pill!
	game.turn = 40
	game.level.entities[2] = invader
	local pills_invaded = Mobile.getContextPills(player, game.level, { alert_active = false })
	local found_invaded = false
	for _, p in ipairs(pills_invaded) do
		if p.id == "town_stores" then found_invaded = true end
	end
	check(found_invaded == false, "T6: Derth invasion (alive hostile in level.entities) hides town_stores pill")

	-- Non-town zone hides pill
	game.level.entities[2] = nil
	game.zone = { short_name = "trollmire" }
	check(#Mobile.collectPeacefulTownStores(player, game.level) == 0, "T6: non-town dungeon hides stores pill")

	-- Open town stores dialog and activate store -> calls trap:block_move(x, y, player, true)
	game.zone = derth_zone
	local ui = Mobile.new()
	last_list_popup = nil
	ui:openTownStoresDialog()
	check(last_list_popup ~= nil and #last_list_popup.list == 2, "T6: openTownStoresDialog lists 2 stores")
	last_list_popup.fct(last_list_popup.list[1])
	check(#entered_stores == 1 and entered_stores[1].store == "Armour Shop"
		and entered_stores[1].x == 5 and entered_stores[1].y == 4
		and entered_stores[1].who == player and entered_stores[1].act == true,
		"T6: selecting store invokes trap:block_move(x, y, player, true)")

	-- M4: If store is replaced/removed or invasion begins BEFORE callback fires, activation is safely blocked!
	ui:openTownStoresDialog()
	trap_cells["5,4"] = barred_door
	last_list_popup.fct(last_list_popup.list[1])
	check(#entered_stores == 1, "M4: replaced/barred store entrance blocked at activation time")

	trap_cells["5,4"] = store_a
	ui:openTownStoresDialog()
	game.level.entities[2] = invader
	last_list_popup.fct(last_list_popup.list[1])
	check(#entered_stores == 1, "M4: invasion started while dialog open blocks store activation")
	game.level.entities[2] = nil
end

--------------------------------------------------------------------------------
-- 6. Batch 57 #4-M1: migrateMapTapModeOnce() persists even when _G.game == nil
--------------------------------------------------------------------------------
do
	local saved_game = _G.game
	local saved_engine_game = package.loaded["engine.Game"]
	local persisted = {}
	package.loaded["engine.Game"] = {
		saveSettings = function(_, name, data)
			persisted[#persisted + 1] = { name = name, data = data }
			return true
		end,
	}
	_G.game = nil
	config.settings.mobile_map_tap_mode = "confirm"
	config.settings.mobile_map_tap_mode_migrated_v2 = nil
	local migrated = Mobile.migrateMapTapModeOnce()
	check(migrated == true, "B57 #4-M1: migration runs when _G.game == nil")
	check(config.settings.mobile_map_tap_mode == "smart" and config.settings.mobile_map_tap_mode_migrated_v2 == true,
		"B57 #4-M1: config migrated to smart + migrated_v2=true")
	check(#persisted == 1 and persisted[1].name == "mobile_settings"
		and persisted[1].data:find('mobile_map_tap_mode = "smart"', 1, true) ~= nil
		and persisted[1].data:find("mobile_map_tap_mode_migrated_v2 = true", 1, true) ~= nil
		and Mobile._pending_map_tap_migration_data == nil,
		"B57 #4-M1: persisted via engine.Game.saveSettings when _G.game == nil and cleared pending")

	-- B57r M2: when saveSettings returns false (e.g. fs.open failed without throwing), keep pending data until activate() retries and succeeds
	package.loaded["engine.Game"] = {
		saveSettings = function() return false end,
	}
	config.settings.mobile_map_tap_mode = "confirm"
	config.settings.mobile_map_tap_mode_migrated_v2 = nil
	Mobile.migrateMapTapModeOnce()
	check(type(Mobile._pending_map_tap_migration_data) == "string",
		"B57r M2: saveSettings returning false retains _pending_map_tap_migration_data")
	_G.game = saved_game
	local retry_saves = 0
	local orig_save = _G.game.saveSettings
	_G.game.saveSettings = function(_, name, data)
		retry_saves = retry_saves + 1
		return true
	end
	local ui_retry = Mobile.new()
	if package.loaded["mod.class.uiset.Minimalist"] and not package.loaded["mod.class.uiset.Minimalist"].activate then
		package.loaded["mod.class.uiset.Minimalist"].activate = function() end
	end
	ui_retry.applyMobileLayout = function() end
	ui_retry:activate()
	check(retry_saves == 1 and Mobile._pending_map_tap_migration_data == nil,
		"B57r M2: activate() retries pending migration and clears on true")
	_G.game.saveSettings = orig_save
	package.loaded["engine.Game"] = saved_engine_game
end

print(("mobile_ui_54_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
