-- Pure LuaJIT regression tests for Batch 84: Mobile Combat Safety & Readability
--   1. Low-HP Threshold-Crossing Anti-Hold Guard (Mobile.lua):
--      - Gradual chip/DOT crossing (0.35 -> 0.28) triggers once, cancels active joystick/D-pad
--        hold & repeat movement, triggers HP bar crimson flash/badge, does NOT block emergency
--        skill casting (activateHotkey / targeting), does NOT re-fire at 0.25 -> 0.20, re-arms
--        after healing above hysteresis (0.40) and fires again on next downward crossing.
--      - Negative-life (die_at = -200) effective-HP math verified (life 50/200 -> 62.5% safe;
--        life -100/200 -> 25% triggers).
--      - Initial load / actor switch already at 20% HP does NOT false-fire; actor death resets
--        cleanly; vanilla big-hit 2s disable_until freeze stays intact; ZERO fields added to player!
--   2. Monster Inspect Card Compact Tactical Summary (MobileMonsterInfo + MobileInspectCard):
--      - Real MobileMonsterInfo + MobileInspectCard verifying non-zero inc_damage (incl. .all),
--        resists_pen (incl. .all), and summon_time appear cleanly in Tactics tab (<= 2 lines,
--        summon_time prioritized over secondary damage bonuses, pixel-truncated cleanly across
--        640x360..1280x800 in en_US and zh_hans), omitted when zero/absent, wiped on visibility
--        loss/death, 0 rng.percent/rng.range calls (including uncached stealth/invis with real
--        Actor:canSee/canSeeNoCache), NEVER reads ai_target or enemy talents_cd!
--   3. Combat Log Action Turn-Separator Thin Line (Player.lua + LogDisplay.lua + Mobile.lua):
--      - Real LogDisplay verifying turn-separator entry renders a 1px horizontal divider quad
--        with proper fade alpha and clip bounds on mobile (isMobileUI() == true), ordinary
--        log("") does NOT render a divider, desktop (isMobileUI() == false) renders 0 divider
--        quads and keeps exact vanilla behavior, stored log string/history remain intact,
--        and Mobile floating log bounds respect compact separator row height.
-- Run with: /usr/bin/luajit tests/mobile_combat_qol_84_test.lua

local real_os_exit = os.exit
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f, err = loadfile(path)
		if f then return f end
		return "\n\tno file '" .. path .. "'"
	end
end)

local passed = 0
local failed = 0

local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

local function is_valid_utf8(s)
	local i, n = 1, #s
	while i <= n do
		local b = s:byte(i)
		if b < 0x80 then
			i = i + 1
		elseif b >= 0xC2 and b <= 0xDF then
			local b2 = s:byte(i + 1)
			if not b2 or b2 < 0x80 or b2 > 0xBF then return false end
			i = i + 2
		elseif b >= 0xE0 and b <= 0xEF then
			local b2, b3 = s:byte(i + 1), s:byte(i + 2)
			if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
			i = i + 3
		elseif b >= 0xF0 and b <= 0xF4 then
			local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
			if not b2 or not b3 or not b4 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
			i = i + 4
		else
			return false
		end
	end
	return true
end

local function is_ascii_only(s)
	for i = 1, #s do
		if s:byte(i) >= 0x80 then return false end
	end
	return true
end

local function count_keys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function snapshot_keys(t)
	local s = {}
	for k in pairs(t) do s[k] = true end
	return s
end

-- =========================================================================
-- Shared Harness & Strict RNG Traps
-- =========================================================================
local rng_calls = 0
_G.rng = {
	percent = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.percent() MUST NOT be called!")
	end,
	range = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.range() MUST NOT be called!")
	end,
}

_G._t = function(s) return s end
_G.forceprint = function() end
_G.fs = { exists = function() return false end }
_G.profile = { mod = {} }
_G.config = {
	settings = {
		locale = "en_US",
		mobile_ui = true,
		screen_zoom = 1,
		mobile_hud_layout = "floating",
		mobile_hud_scale = 1.0,
		mobile_dpad_visible = true,
		mobile_move_control = "joystick",
		tome = { log_fade = 3, life_lost_warning = 30 },
	},
}
package.loaded["config"] = _G.config
package.loaded["engine.FontPackage"] = {
	getFont = function() return "/data/font/DroidSans.ttf", 16 end,
	get = function() return { list = {} } end,
}

local mock_now = 10000
local mock_safe = { x = 0, y = 0, w = 800, h = 400 }
local mock_scale = 1.0
local draw_quads = {}

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function utf8PxWidth(s)
	local plain = tostring(s or ""):gsub("#[^#]*#", "")
	local px, i, n = 0, 1, #plain
	while i <= n do
		local b = plain:byte(i)
		if b >= 0xF0 then px = px + 14; i = i + 4
		elseif b >= 0xE0 then px = px + 14; i = i + 3
		elseif b >= 0xC0 then px = px + 10; i = i + 2
		else px = px + 8; i = i + 1
		end
	end
	return px
end

local font_mt = {}
font_mt.__index = font_mt
function font_mt:size(s) return utf8PxWidth(s), self._h end
function font_mt:lineSkip() return self._h end
function font_mt:getStyle() return "normal" end
function font_mt:setStyle() end
function font_mt:draw(text, max_w)
	local str = tostring(text or "")
	local lines = {}
	for line in (str .. "\n"):gmatch("([^\n]*)\n") do
		local w = utf8PxWidth(line)
		lines[#lines + 1] = {
			_tex = makeMockTex(math.min(max_w or 200, w), self._h),
			w = w, h = self._h,
			_tex_w = math.max(8, w), _tex_h = self._h,
			_dduids = {},
		}
	end
	if #lines == 0 then
		lines[1] = {
			_tex = makeMockTex(8, self._h),
			w = 8, h = self._h, _tex_w = 8, _tex_h = self._h,
			_dduids = {},
		}
	end
	return lines, #lines, max_w or 200
end

local function makeMockFont(fh)
	return setmetatable({ _h = fh or 16 }, font_mt)
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:erase() end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:updateTexture() end
function surface_mt:drawStringBlended(font, str, x, y)
	local tw, th = font:size(str)
	return nil, nil, nil, tw, th, x, y
end

_G.core = {
	display = {
		newFont = function(_, size) return makeMockFont(size or 16) end,
		size = function() return mock_safe.w, mock_safe.h, false, false, mock_safe.w, mock_safe.h end,
		getDisplayScale = function() return mock_scale end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		loadImage = function() return nil end,
		newSurface = function(w, h) return setmetatable({ w = w, h = h }, surface_mt) end,
		glTranslate = function() end,
		glScale = function() end,
		glScissor = function() return false, 0, 0, 0, 0 end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
	},
	game = { getTime = function() return mock_now end },
	key = { setClipboard = function() end, setCurrent = function() end, set_current_handler = function() end, modState = function() return false end },
	mouse = { set = function() end, getPos = function() return 0, 0 end, setCurrent = function() end, set_current_handler = function() end, setTouchMouseEvents = function() return true end },
}

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({ match = function() return nil end }, dummy_lpeg_mt) end
dummy_lpeg_mt.__add = dummy_pat
dummy_lpeg_mt.__sub = dummy_pat
dummy_lpeg_mt.__mul = dummy_pat
dummy_lpeg_mt.__pow = dummy_pat
dummy_lpeg_mt.__div = dummy_pat
dummy_lpeg_mt.__unm = dummy_pat
_G.util = {}
_G.lpeg = {
	P = dummy_pat, S = dummy_pat, R = dummy_pat, C = dummy_pat, Cs = dummy_pat,
	Ct = dummy_pat, Cg = dummy_pat, Cb = dummy_pat, V = dummy_pat, B = dummy_pat,
	anywhere = dummy_pat,
	locale = function() return setmetatable({}, { __index = function() return dummy_pat() end }) end,
	match = function() return nil end,
}
package.loaded["lpeg"] = _G.lpeg

require "engine.utils"
function string:toTString()
	local plain = tostring(self or ""):gsub("#[^#]*#", "")
	return tstring{ plain }
end
function string:tformat(...)
	return self:format(...)
end
function string:toString()
	return self
end
function string:removeColorCodes()
	return (self:gsub("#[^#]*#", ""))
end
function string:lpegSub()
	return self
end

util.isMobileUI = function() return config.settings.mobile_ui == true end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.max(1, math.floor(v * mock_scale + 0.5)) end
util.haptic = function() end

local mock_img = {
	getSize = function() return 8, 8 end,
	glTexture = function() return makeMockTex(8, 8), 8, 8 end,
}
package.loaded["engine.ui.Base"] = nil
local Base = require "engine.ui.Base"
Base.ui_conf = {
	minimalist = {
		frame_shadow = { x = 0, y = 0, a = 0 },
		frame_alpha = 1,
		frame_ox1 = -4, frame_ox2 = 4, frame_oy1 = -4, frame_oy2 = 4,
		title_bar = { x = 0, y = 0, w = 8, h = 24 },
	},
}
Base.ui = "minimalist"
Base.getUITexture = function(_, path)
	return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8 }
end
Base.drawFontLine = function(_, font, text)
	local w = utf8PxWidth(text)
	return { t = makeMockTex(w, 16), w = w, h = 16, tw = w, th = 16 }
end
Base.makeFrame = function(_, _, w, h)
	return { w = w, h = h, a = 1, b4 = { w = 4 }, b6 = { w = 4 }, b8 = { h = 4 }, b2 = { h = 4 } }
end
Base.drawFrame = function() end
Base.textureToScreen = function() end
Base.sound = function() end

local Shader = { default = {} }
package.loaded["engine.Shader"] = Shader
package.loaded["engine.Tiles"] = { loadImage = function() return mock_img end }

local Map = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4 }
package.loaded["engine.Map"] = Map

-- Minimal DamageType registry matching ToME4
local DamageType = {
	FIRE = "FIRE",
	COLD = "COLD",
	LIGHTNING = "LIGHTNING",
	PHYSICAL = "PHYSICAL",
	DARKNESS = "DARKNESS",
	BLIGHT = "BLIGHT",
	dam_def = {
		FIRE = { type = "FIRE", name = "fire", text_color = "#LIGHT_RED#" },
		COLD = { type = "COLD", name = "cold", text_color = "#1133F3#" },
		LIGHTNING = { type = "LIGHTNING", name = "lightning", text_color = "#ROYAL_BLUE#" },
		PHYSICAL = { type = "PHYSICAL", name = "physical", text_color = "#WHITE#" },
		DARKNESS = { type = "DARKNESS", name = "darkness", text_color = "#GREY#" },
		BLIGHT = { type = "BLIGHT", name = "blight", text_color = "#DARK_GREEN#" },
	},
	get = function(self, dt) return self.dam_def[dt] end,
}
package.loaded["engine.DamageType"] = DamageType

-- Load real engine.Mouse, engine.LogDisplay, engine.ui.Slider
local Mouse = require "engine.Mouse"
local LogDisplay = require "engine.LogDisplay"

-- =========================================================================
-- PART 1: Low-HP Threshold-Crossing Anti-Hold Guard (Mobile.lua)
-- =========================================================================
do
	-- Minimalist stub so real mod.class.uiset.Mobile loads cleanly
	local MinimalistStub = {
		init = function(self)
			self.places = { gamelog = { x = 8, y = 200, w = 260, h = 96, a = 1 } }
			self.sizes = {}
			self.locked = true
		end,
		activate = function() end,
		setupMouse = function() end,
		display = function() end,
		displayHotkeys = function(self, scale, bx, by)
			local hk = self.layout and self.layout.hotkeys
			if hk and game and game.mouse and not game.mouse:getZone("hotkeys") then
				game.mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
			end
		end,
		displayGameLog = function(self)
			if self.logdisplay and self.logdisplay.toScreen then
				self.logdisplay:toScreen()
			end
		end,
		resetPlaces = function(self)
			self.places = self.places or { gamelog = { x = 8, y = 200, w = 260, h = 96, a = 1 } }
		end,
	}
	package.loaded["mod.class.uiset.Minimalist"] = MinimalistStub
	package.loaded["engine.HotkeysIconsDisplay"] = { onMouse = function() end }
	package.loaded["engine.TouchManager"] = nil

	local Mobile = require "mod.class.uiset.Mobile"

	local triggered_actions = {}
	local activated_hotkeys = {}
	local target_actions = {}
	local run_stop_calls = 0

	local function makePlayer(life, max_life, die_at)
		local p = {
			name = "Hero",
			life = life,
			max_life = max_life,
			die_at = die_at or 0,
			dead = false,
			x = 5, y = 5,
			level = 10,
			money = 100,
			life_regen = 0,
			healing_factor = 1,
			running = nil,
			resting = nil,
			hotkey_page = 1,
			nb_hotkey_pages = 3,
			hotkey = {
				[1] = { "talent", "T_HEALING_INFUSION" },
				[2] = { "talent", "T_PHASE_DOOR" },
			},
			activateHotkey = function(self, slot)
				activated_hotkeys[#activated_hotkeys + 1] = slot
				return true
			end,
			runStop = function(self)
				run_stop_calls = run_stop_calls + 1
				self.running = nil
				return true
			end,
		}
		return p
	end

	local mouse = Mouse.new()
	local key_obj = {
		disable_until = nil,
		triggerVirtual = function(_, act)
			triggered_actions[#triggered_actions + 1] = act
		end,
	}
	local target_key = {
		triggerVirtual = function(_, act)
			target_actions[#target_actions + 1] = act
		end,
	}

	local p1 = makePlayer(35, 100, 0) -- 35% HP (safe)

	_G.game = {
		w = 800, h = 400, turn = 10,
		player = p1,
		dialogs = {},
		key = key_obj,
		mouse = mouse,
		targetmode_key = target_key,
		target = { target = {} },
		level = { map = nil },
		log = function() end,
		registerDialog = function() end,
		unregisterDialog = function() end,
		saveSettings = function() return true end,
	}

	local mob = Mobile.new()
	mob.logdisplay = LogDisplay.new(0, 0, 260, 96, 100, nil, 16)
	mob:syncMobileZones(mouse, true)

	local p1_initial_keys = snapshot_keys(p1)
	local p1_initial_count = count_keys(p1)

	-- 1a. Initialize armed at 35% HP (no trigger on first observation)
	mock_now = 10000
	local trig0 = mob:updateLowHpGuard(p1, mock_now)
	check(trig0 == false, "Low-HP guard initializes armed at 35% without triggering")
	check(mob._low_hp_guard ~= nil and mob._low_hp_guard.was_safe == true, "Low-HP guard state stored on Mobile UI with was_safe=true")
	check(count_keys(p1) == p1_initial_count, "Low-HP guard adds ZERO fields to player (init)")

	-- 1b. Start active joystick hold + pending auto-run + map tap preview
	local jz = mouse:getZone("mobile_joystick")
	check(jz ~= nil, "mobile_joystick zone registered in joystick mode")
	local dp = mob.layout.dpad
	local cx, cy = dp.x + dp.w * 0.5, dp.y + dp.h * 0.5
	jz.on_press(true, cx + 40, cy, nil, "finger_1")
	check(mob._joystick.active == true and mob._joystick.dir == "MOVE_RIGHT", "Joystick hold active moving right")
	check(#triggered_actions == 1 and triggered_actions[1] == "MOVE_RIGHT", "Initial joystick press dispatched MOVE_RIGHT")
	p1.running = { cnt = 2 }
	mob._map_tap_preview = { x = 6, y = 5, kind = "walk", player = p1 }

	-- 1c. Gradual chip/DOT crosses 35% -> 28%: triggers ONCE!
	p1.life = 28
	mock_now = 10300 -- past repeat timer (10000 + 260 = 10260), so display() order matters!
	local trig1 = mob:updateLowHpGuard(p1, mock_now)
	check(trig1 == true, "Low-HP guard triggers on downward crossing 0.35 -> 0.28")
	check(mob._joystick.active == false and mob._joystick.dir == nil and mob._joystick.next_repeat_t == 0,
		"Low-HP guard cancels active joystick hold and repeat timer")
	check(mob._map_tap_preview == nil, "Low-HP guard clears pending map tap preview")
	check(p1.running == nil and run_stop_calls == 1, "Low-HP guard cancels active auto-move running")

	-- Repeat tick and continued finger drag without lift MUST NOT move player
	local rep_fired = mob:_updateJoystickRepeat(mock_now + 500)
	check(rep_fired == false and #triggered_actions == 1, "Joystick repeat does not fire after Low-HP cancel")
	jz.on_touch_drag(cx + 45, cy, 0, 0, "move", 0, 0, "finger_1")
	check(mob._joystick.active == false and #triggered_actions == 1, "Held finger drag move ignored until finger lifts")
	-- Releasing the cancelled finger must not fire MOVE_STAY tap either
	jz.on_press(false, cx, cy, nil, "finger_1")
	jz.fct("left", cx, cy, 0, 0, dp.w * 0.5, dp.h * 0.5, "button")
	check(#triggered_actions == 1, "Releasing cancelled joystick finger does not fire stray MOVE_STAY")

	-- Flash active for ~1.5s and draws crimson border + warning badge on _drawPlayerCard
	local flash_on, rem = mob:isLowHpGuardFlashActive(mock_now + 200, p1)
	check(flash_on == true and rem > 0.5, "Low-HP flash active 200ms after trigger")
	draw_quads = {}
	mob:_drawPlayerCard(mob.layout, p1)
	local crimson_quads = 0
	for _, q in ipairs(draw_quads) do
		if q.r == 255 and q.g <= 70 and q.b <= 78 and q.a > 0 then
			crimson_quads = crimson_quads + 1
		end
	end
	check(crimson_quads >= 5, "Player card renders pulsing crimson HP highlight & warning pill quads")
	local flash_expired = mob:isLowHpGuardFlashActive(mock_now + 1600, p1)
	check(flash_expired == false, "Low-HP flash expires cleanly after 1500ms")

	-- 1d. Emergency skill casting (hotbar activateHotkey) AND targeting confirm are NOT blocked!
	check(key_obj.disable_until == nil and mouse.disable_until == nil, "Low-HP guard does NOT set global disable_until freeze")
	local hk_rect = mob.layout.hotkeys
	mob:displayHotkeys(1, hk_rect.x, hk_rect.y)
	local hz = mouse:getZone("hotkeys")
	check(hz ~= nil and hz._mobile_guarded == true, "Real hotkeys zone registered and mobile-guarded")
	-- Press and release slot 1 directly on hotbar zone
	local slot1_x = hk_rect.x + math.floor((hk_rect.slot_s or 40) * 0.5)
	local slot1_y = hk_rect.y + math.floor((hk_rect.slot_s or 40) * 0.5)
	hz.on_press(true, slot1_x, slot1_y, nil, "hk_f1")
	hz.on_press(false, slot1_x, slot1_y, nil, "hk_f1")
	hz.fct("left", slot1_x, slot1_y, 0, 0, slot1_x - hk_rect.x, slot1_y - hk_rect.y, "button")
	check(#activated_hotkeys == 1 and activated_hotkeys[1] == 1, "Emergency hotkey slot 1 casts immediately while Low-HP guard is active")

	-- Also verify display() runs updateLowHpGuard BEFORE _updateJoystickRepeat on the crossing frame!
	p1.life = 50
	mob:updateLowHpGuard(p1, mock_now + 1800) -- re-arm
	jz.on_press(true, cx + 40, cy, nil, "finger_disp")
	local acts_before_disp = #triggered_actions
	p1.life = 22 -- crosses <= 30%
	mock_now = mock_now + 2200 -- well past next_repeat_t!
	mob:display(1)
	check(mob._joystick.active == false and #triggered_actions == acts_before_disp,
		"display() runs Low-HP guard BEFORE _updateJoystickRepeat so expired repeat never fires a step")

	-- 1e. Fresh intentional joystick press AFTER releasing finger works again
	jz = mouse:getZone("mobile_joystick")
	local acts_before_fresh = #triggered_actions
	jz.on_press(true, cx - 40, cy, nil, "finger_2")
	check(mob._joystick.active == true and mob._joystick.dir == "MOVE_LEFT" and #triggered_actions == acts_before_fresh + 1,
		"Fresh intentional press after finger release works normally")
	mob:resetJoystickState()

	-- 1f. Staying low (0.25 -> 0.20) does NOT fire repeatedly; hysteresis band (0.32) does NOT re-arm
	p1.life = 25
	check(mob:updateLowHpGuard(p1, mock_now + 2000) == false, "No repeat trigger at 0.25")
	p1.life = 20
	check(mob:updateLowHpGuard(p1, mock_now + 2200) == false, "No repeat trigger at 0.20")
	p1.life = 32
	check(mob:updateLowHpGuard(p1, mock_now + 2400) == false, "Hysteresis band 0.32 does not trigger")
	check(mob._low_hp_guard.was_safe == false, "Hysteresis band 0.32 does NOT re-arm (must exceed 0.35)")
	p1.life = 28
	check(mob:updateLowHpGuard(p1, mock_now + 2600) == false, "Oscillation 0.32 -> 0.28 inside hysteresis does NOT flicker-trigger")

	-- 1g. Healing above hysteresis (0.40) re-arms, next downward crossing (0.29) triggers again!
	p1.life = 40
	check(mob:updateLowHpGuard(p1, mock_now + 3000) == false, "Healing to 0.40 does not trigger")
	check(mob._low_hp_guard.was_safe == true, "Healing to 0.40 re-arms Low-HP guard")
	p1.life = 29
	check(mob:updateLowHpGuard(p1, mock_now + 3200) == true, "Next downward crossing 0.40 -> 0.29 triggers again")

	-- 1h. 3x3 D-pad hold mode + REAL engine.TouchManager long-press ordering (R1-M1 + R2-M1):
	--     Both TouchManager:update() long-press AND TouchManager:onTouch() UP >= long_press_ms
	--     call dz.on_press(false) BEFORE dz.on_long_press() — must emit 0 RUN_*/MOVE_* after cancel!
	config.settings.mobile_move_control = "dpad"
	mob:syncMobileZones(mouse, true)
	local dz = mouse:getZone("mobile_dpad")
	check(dz ~= nil, "mobile_dpad zone registered in dpad mode")
	local rx = dp.x + dp.w * 0.85
	local ry = dp.y + dp.h * 0.50

	local TouchManager = require "engine.TouchManager"
	TouchManager:reset()
	local function tmDown(fid, x, y, t)
		TouchManager:onTouch(mouse, fid, x, y, 0, 0, 1, false, false, 1, t)
	end
	local function tmUp(fid, x, y, t)
		TouchManager:onTouch(mouse, fid, x, y, 0, 0, 0, true, false, 1, t)
	end

	-- Sanity check: real TouchManager long-press WITHOUT Low-HP cancel DOES fire RUN_RIGHT
	local before_sanity = #triggered_actions
	local t_s = mock_now + 3900
	tmDown(100, rx, ry, t_s)
	TouchManager:update(t_s + 600)
	tmUp(100, rx, ry, t_s + 650)
	check(#triggered_actions == before_sanity + 1 and triggered_actions[#triggered_actions] == "RUN_RIGHT",
		"Sanity: real TouchManager:update() fires RUN_RIGHT when NOT cancelled")

	-- Path A: TouchManager:update() fires long-press while finger held after Low-HP cancel
	p1.life = 50
	mob:updateLowHpGuard(p1, t_s + 700) -- re-arm
	local before_tm_a = #triggered_actions
	local t_a = t_s + 800
	tmDown(101, rx, ry, t_a)
	p1.life = 25
	check(mob:updateLowHpGuard(p1, t_a + 100) == true, "Low-HP triggers while holding 3x3 D-pad (TouchManager Path A)")
	TouchManager:update(t_a + 600) -- fires on_press(false) THEN on_long_press!
	check(#triggered_actions == before_tm_a,
		"Real TouchManager:update() long-press after Low-HP cancel emits 0 RUN_*/MOVE_*")
	tmUp(101, rx, ry, t_a + 650) -- finger up (CONSUMED)
	check(#triggered_actions == before_tm_a, "Lifting finger after cancelled TouchManager:update() emits 0 moves")
	-- Fresh tap after release works normally via real TouchManager
	tmDown(102, rx, ry, t_a + 700)
	tmUp(102, rx, ry, t_a + 760)
	check(#triggered_actions == before_tm_a + 1 and triggered_actions[#triggered_actions] == "MOVE_RIGHT",
		"Fresh TouchManager tap after Path A cancel fires MOVE_RIGHT normally")

	-- Path B: TouchManager:onTouch() UP at >= long_press_ms WITHOUT intervening update()
	p1.life = 50
	mob:updateLowHpGuard(p1, t_a + 900) -- re-arm
	local before_tm_b = #triggered_actions
	local t_b = t_a + 1000
	tmDown(103, rx, ry, t_b)
	p1.life = 22
	check(mob:updateLowHpGuard(p1, t_b + 100) == true, "Low-HP triggers while holding 3x3 D-pad (TouchManager Path B)")
	tmUp(103, rx, ry, t_b + 600) -- UP at >= long_press_ms without update()!
	check(#triggered_actions == before_tm_b,
		"Real TouchManager:onTouch() UP >= long_press_ms after Low-HP cancel emits 0 RUN_*/MOVE_*")
	-- Fresh tap after Path B release works normally
	tmDown(104, rx, ry, t_b + 700)
	tmUp(104, rx, ry, t_b + 760)
	check(#triggered_actions == before_tm_b + 1 and triggered_actions[#triggered_actions] == "MOVE_RIGHT",
		"Fresh TouchManager tap after Path B cancel fires MOVE_RIGHT normally")

	-- Path C: Short tap UP (< long_press_ms) after Low-HP cancel also emits 0 moves
	p1.life = 50
	mob:updateLowHpGuard(p1, t_b + 900) -- re-arm
	local before_tm_c = #triggered_actions
	local t_c = t_b + 1000
	tmDown(105, rx, ry, t_c)
	p1.life = 20
	check(mob:updateLowHpGuard(p1, t_c + 50) == true, "Low-HP triggers during short D-pad hold (Path C)")
	tmUp(105, rx, ry, t_c + 120)
	check(#triggered_actions == before_tm_c, "Short TouchManager UP after Low-HP cancel emits 0 moves")
	TouchManager:reset()

	-- 1h2. Desktop isolation (R1-M2): when util.isMobileUI() == false, Low-HP guard is 100% inert!
	config.settings.mobile_ui = false
	p1.life = 40
	p1.running = { cnt = 3 }
	local run_stops_before_desk = run_stop_calls
	check(mob:updateLowHpGuard(p1, t_c + 300) == false, "Desktop mode: updateLowHpGuard returns false at 40%")
	p1.life = 28
	check(mob:updateLowHpGuard(p1, t_c + 400) == false, "Desktop mode: 40% -> 28% does NOT trigger Low-HP guard")
	check(p1.running ~= nil and run_stop_calls == run_stops_before_desk,
		"Desktop mode: crossing 30% does NOT cancel player.running")
	check(mob:isLowHpGuardFlashActive(t_c + 450, p1) == false,
		"Desktop mode: Low-HP flash is strictly inactive")
	p1.running = nil
	config.settings.mobile_ui = true

	-- 1h3. Undefined global `now` safety (R2-N1): stray _G.now must never corrupt timestamps!
	_G.now = "STRAY_GLOBAL_NOW"
	p1.life = 50
	mob:onTargetModePreBegin()
	p1.life = 24
	mob:onTargetModePreBegin()
	check(mob._low_hp_guard ~= nil and type(mob._low_hp_guard.triggered_at) == "number",
		"onTargetModePreBegin uses nowMs() and ignores stray _G.now")
	_G.now = nil

	-- 1h4. 20-cell geometry matrix (R2-M2 + R2-N3): Low-HP badge strictly inside player_card & safe,
	--      0 overlap with map_effects_rect / tr_rect / party_rect / buffs_rect / bl_rect, dp-scaled!
	local function rectsOverlap(a, b)
		if not (a and b and (a.w or 0) > 0 and (a.h or 0) > 0 and (b.w or 0) > 0 and (b.h or 0) > 0) then
			return false
		end
		return a.x < (b.x + b.w) and (a.x + a.w) > b.x and a.y < (b.y + b.h) and (a.y + a.h) > b.y
	end
	local function rectInside(inner, outer)
		if not (inner and outer) then return false end
		return inner.x >= outer.x and inner.y >= outer.y
			and (inner.x + inner.w) <= (outer.x + outer.w)
			and (inner.y + inner.h) <= (outer.y + outer.h)
	end
	local badge_matrix = {
		{ w = 320,  h = 240, scale = 1.0 },
		{ w = 640,  h = 360, scale = 1.0 },
		{ w = 800,  h = 440, scale = 1.0 },
		{ w = 1371, h = 617, scale = 1.71 },
		{ w = 1280, h = 800, scale = 1.0 },
	}
	local prev_locale = config.settings.locale
	local prev_layout = config.settings.mobile_hud_layout
	local prev_scale = mock_scale
	local prev_safe = mock_safe
	for _, m in ipairs(badge_matrix) do
		for _, mode_lay in ipairs({ "floating", "sidebar" }) do
			for _, loc in ipairs({ "en_US", "zh_hans" }) do
				mock_safe = { x = 0, y = 0, w = m.w, h = m.h }
				mock_scale = m.scale
				_G.game.w, _G.game.h = m.w, m.h
				config.settings.mobile_hud_layout = mode_lay
				config.settings.locale = loc
				local L_mat = Mobile.computeLayout(mock_safe, {
					hud_layout = mode_lay,
					dpad_visible = true,
				})
				p1.life = 50
				mob:updateLowHpGuard(p1, mock_now)
				p1.life = 20
				mob:updateLowHpGuard(p1, mock_now + 10)
				mock_now = mock_now + 20
				mob:_drawPlayerCard(L_mat, p1)
				local b = mob._last_low_hp_badge_rect
				local tag = ("%dx%d dp=%.2f %s %s"):format(m.w, m.h, m.scale, mode_lay, loc)
				check(b ~= nil and b.w > 0 and b.h > 0, "Low-HP badge rendered (" .. tag .. ")")
				if b then
					check(rectInside(b, L_mat.player_card), "Low-HP badge strictly inside player_card (" .. tag .. ")")
					check(rectInside(b, L_mat.safe), "Low-HP badge strictly inside safe area (" .. tag .. ")")
					check(not rectsOverlap(b, L_mat.map_effects_rect), "Low-HP badge 0 overlap with map_effects_rect (" .. tag .. ")")
					check(not rectsOverlap(b, L_mat.tr_rect), "Low-HP badge 0 overlap with tr_rect (" .. tag .. ")")
					check(not rectsOverlap(b, L_mat.party_rect), "Low-HP badge 0 overlap with party_rect (" .. tag .. ")")
					check(not rectsOverlap(b, L_mat.buffs_rect), "Low-HP badge 0 overlap with buffs_rect (" .. tag .. ")")
					check(not rectsOverlap(b, L_mat.bl_rect), "Low-HP badge 0 overlap with bl_rect (" .. tag .. ")")
					if m.scale >= 1.7 then
						local min_dp_w = math.floor(util.dp(54))
						check(b.w >= min_dp_w, "Low-HP badge width scales with dp on HiDPI (" .. tag .. ", w=" .. b.w .. ")")
					end
				end
			end
		end
	end
	config.settings.locale = prev_locale
	config.settings.mobile_hud_layout = prev_layout
	mock_scale = prev_scale
	mock_safe = prev_safe
	_G.game.w, _G.game.h = mock_safe.w, mock_safe.h

	-- 1i. Negative-life build (die_at = -200): effective HP math
	local p_neg = makePlayer(50, 200, -200) -- eff = 250 / 400 = 0.625 (safe!)
	local p_neg_keys = snapshot_keys(p_neg)
	local p_neg_count = count_keys(p_neg)
	_G.game.player = p_neg
	check(math.abs(Mobile.computeEffectiveLifeRatio(p_neg) - 0.625) < 1e-6,
		"Negative-life ratio (50/200, die_at=-200) == 0.625")
	check(mob:updateLowHpGuard(p_neg, mock_now + 5000) == false, "Actor switch to p_neg initializes armed without firing")
	check(mob._low_hp_guard.was_safe == true, "p_neg at 62.5% effective HP is armed safe (no false trigger)")
	-- Dropping to life = 10 -> eff = 210 / 400 = 0.525 (still safe!)
	p_neg.life = 10
	check(mob:updateLowHpGuard(p_neg, mock_now + 5100) == false, "p_neg at life=10 (eff 52.5%) does NOT false-trigger")
	-- Dropping to life = -100 -> eff = 100 / 400 = 0.25 (<= 0.30 -> MUST trigger!)
	p_neg.life = -100
	check(math.abs(Mobile.computeEffectiveLifeRatio(p_neg) - 0.25) < 1e-6,
		"Negative-life ratio (-100/200, die_at=-200) == 0.25")
	check(mob:updateLowHpGuard(p_neg, mock_now + 5200) == true, "p_neg crossing into eff 25% DOES trigger Low-HP guard")
	check(count_keys(p_neg) == p_neg_count, "Zero fields added to negative-life player")
	for k in pairs(p_neg) do check(p_neg_keys[k], "No unexpected key on p_neg: " .. tostring(k)) end

	-- 1j. Initial load / actor switch already at 20% HP does NOT false-fire
	local p_low_load = makePlayer(20, 100, 0)
	_G.game.player = p_low_load
	check(mob:updateLowHpGuard(p_low_load, mock_now + 6000) == false, "Initial load/switch at 20% HP does NOT false-fire")
	check(mob._low_hp_guard.was_safe == false, "Loaded at 20% HP starts disarmed until healed > 35%")

	-- 1k. Actor death resets cleanly
	p_low_load.dead = true
	check(mob:updateLowHpGuard(p_low_load, mock_now + 6100) == false, "Dead player does not trigger")
	check(mob._low_hp_guard == nil, "Dead player resets _low_hp_guard cleanly")

	-- 1l. Vanilla big-hit 2s freeze (disable_until) is NEVER overridden or shortened!
	local p_bighit = makePlayer(80, 100, 0)
	_G.game.player = p_bighit
	mob:updateLowHpGuard(p_bighit, mock_now + 7000)
	local vanilla_until = mock_now + 9000
	key_obj.disable_until = vanilla_until
	mouse.disable_until = vanilla_until
	p_bighit.life = 20
	check(mob:updateLowHpGuard(p_bighit, mock_now + 7100) == true, "Low-HP guard triggers on big hit crossing 30%")
	check(key_obj.disable_until == vanilla_until and mouse.disable_until == vanilla_until,
		"Vanilla big-hit 2s disable_until freeze stays 100% intact")
	key_obj.disable_until = nil
	mouse.disable_until = nil

	-- 1m. Zero fields added to p1 across full lifecycle
	check(count_keys(p1) == p1_initial_count, "Zero persistent/extra fields added to p1")
	for k in pairs(p1) do check(p1_initial_keys[k], "No unexpected key on p1: " .. tostring(k)) end
	check(rng_calls == 0, "Zero RNG calls during Low-HP guard lifecycle")
end

-- =========================================================================
-- PART 2: Monster Inspect Card Compact Tactical Summary
-- =========================================================================
do
	package.loaded["engine.Chat"] = {}
	package.loaded["engine.Target"] = {}
	package.loaded["engine.interface.ActorTalents"] = {}
	local MobileMonsterInfo = require "mod.class.uiset.MobileMonsterInfo"
	local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"
	local Combat = require "mod.class.interface.Combat"

	-- Build a real-semantics Combat/Actor boss with ai_target & talents_cd poison traps!
	local ai_target_reads = 0
	local talents_cd_reads = 0
	local boss_backing = {
		__is_actor = true,
		name = "Pyromancer Boss",
		type = "humanoid",
		subtype = "human",
		rank = 4,
		level = 35,
		life = 800,
		max_life = 1000,
		life_regen = 2.5,
		healing_factor = 1,
		x = 12, y = 10,
		dead = false,
		summon_time = 6,
		inc_damage = { all = 15, FIRE = 45, COLD = 25, LIGHTNING = 10, PHYSICAL = 0, BLIGHT = -20 },
		resists_pen = { all = 10, FIRE = 35, DARKNESS = 20, PHYSICAL = 0 },
		resists = { FIRE = 50, COLD = -20 },
		resists_cap = { all = 70 },
		talents = { T_FLAME = 5 },
		talents_def = { T_FLAME = { id = "T_FLAME", name = "Flame", mode = "activated", type = { "spell/fire" } } },
		combatGetDamageIncrease = Combat.combatGetDamageIncrease,
		combatGetResistPen = Combat.combatGetResistPen,
		TextRank = function() return "Boss", "#VIOLET#" end,
		getName = function(self) return self.name end,
		attr = function(self, k) return rawget(self, k) end,
	}
	local boss = setmetatable(boss_backing, {
		__index = function(t, k)
			if k == "ai_target" or k == "aiSeeTargetPos" then
				ai_target_reads = ai_target_reads + 1
				error("SPOILER TRAP: MUST NEVER read " .. tostring(k))
			end
			if k == "talents_cd" then
				talents_cd_reads = talents_cd_reads + 1
				error("SPOILER TRAP: MUST NEVER read enemy talents_cd")
			end
			return rawget(t, k)
		end,
	})

	local viewer = {
		x = 10, y = 10,
		canSee = function() return true end,
		reactionToward = function() return -100 end,
	}

	local map_grid = {}
	local seens_grid = {}
	local function setTile(x, y, actor, seen)
		map_grid[x .. "," .. y] = actor
		seens_grid[x .. "," .. y] = seen
	end
	setTile(12, 10, boss, true)

	local mock_map = setmetatable({
		w = 50, h = 50,
		seens = function(x, y) return seens_grid[x .. "," .. y] == true end,
		remembers = function(x, y) return seens_grid[x .. "," .. y] == true end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR then return map_grid[x .. "," .. y] end
			return nil
		end,
	})

	_G.game = {
		w = 800, h = 400, turn = 50,
		player = viewer,
		level = { map = mock_map },
		dialogs = {},
		registerDialog = function() end,
		unregisterDialog = function() end,
	}

	-- 2a. Extraction accuracy (including .all and Combat.lua double-count avoidance for resists_pen.all!)
	config.settings.locale = "en_US"
	local model = MobileMonsterInfo.buildModel(boss, { viewer = viewer, tx = 12, ty = 10 })
	check(model ~= nil, "buildModel succeeds for boss")
	check(model.summon_time == 6, "summon_time extracted accurately (6)")
	check(#model.offense.inc_damage == 4, "inc_damage skips 0 and negative values, keeps positive entries")
	check(model.offense.inc_damage[1].type == "FIRE" and model.offense.inc_damage[1].value == 60,
		"inc_damage combines FIRE(45) + all(15) = +60% via real Combat:combatGetDamageIncrease")
	check(model.offense.inc_damage[2].type == "COLD" and model.offense.inc_damage[2].value == 40,
		"inc_damage combines COLD(25) + all(15) = +40%")
	check(model.offense.inc_damage[3].type == "LIGHTNING" and model.offense.inc_damage[3].value == 25,
		"inc_damage combines LIGHTNING(10) + all(15) = +25%")
	check(model.offense.inc_damage[4].type == "all" and model.offense.inc_damage[4].value == 15,
		"inc_damage includes All +15%")

	check(#model.offense.resists_pen == 3, "resists_pen skips 0 and keeps positive entries")
	check(model.offense.resists_pen[1].type == "FIRE" and model.offense.resists_pen[1].value == 45,
		"resists_pen combines FIRE(35) + all(10) = 45% via real Combat:combatGetResistPen")
	check(model.offense.resists_pen[2].type == "DARKNESS" and model.offense.resists_pen[2].value == 30,
		"resists_pen combines DARKNESS(20) + all(10) = 30%")
	check(model.offense.resists_pen[3].type == "all" and model.offense.resists_pen[3].value == 10,
		"resists_pen.all is 10% (NOT double-counted to 20%!)")

	-- 2a2. R1-N1: auto_highest_resists_pen branch in Combat:combatGetResistPen can return 71 -> MUST clamp to <= 70!
	local auto_pen_actor = {
		__is_actor = true, name = "Arcane Savant", rank = 4, level = 50,
		life = 500, max_life = 500, x = 14, y = 10,
		resists_pen = { COLD = 70, FIRE = 5 },
		auto_highest_resists_pen = { FIRE = 1 },
		combatGetResistPen = Combat.combatGetResistPen,
		getName = function(self) return self.name end,
	}
	check(auto_pen_actor:combatGetResistPen("FIRE") == 71,
		"Precondition: real Combat:combatGetResistPen returns 71 for auto_highest_resists_pen.FIRE=1 + COLD=70")
	local off_auto_pen = MobileMonsterInfo.extractOffense(auto_pen_actor)
	local fire_pen_val = nil
	for _, it in ipairs(off_auto_pen.resists_pen) do
		if it.type == "FIRE" then fire_pen_val = it.value end
	end
	check(fire_pen_val == 70, "extractOffense clamps combatGetResistPen return value to <= 70 (got " .. tostring(fire_pen_val) .. ")")

	-- 2a3. R1-N2: inc_damage.all displays raw inc_damage.all (matching CharacterSheet.lua:1643-1649) even with level penalty
	local lvl_pen_actor = {
		__is_actor = true, name = "Low-Level Mage", rank = 3, level = 5,
		life = 200, max_life = 200, x = 15, y = 10,
		inc_damage = { all = 25, FIRE = 30 },
		inc_damage_level_penalty = { end_level = 20, start_at = -10 },
		combatGetDamageIncrease = Combat.combatGetDamageIncrease,
		getName = function(self) return self.name end,
	}
	local off_lvl = MobileMonsterInfo.extractOffense(lvl_pen_actor)
	local all_inc_val, fire_inc_val = nil, nil
	for _, it in ipairs(off_lvl.inc_damage) do
		if it.type == "all" then all_inc_val = it.value end
		if it.type == "FIRE" then fire_inc_val = it.value end
	end
	check(all_inc_val == 25, "inc_damage.all uses raw inc_damage.all=25 matching CharacterSheet (got " .. tostring(all_inc_val) .. ")")
	check(fire_inc_val == math.floor(lvl_pen_actor:combatGetDamageIncrease("FIRE") + 0.5),
		"Specific inc_damage type still uses combatGetDamageIncrease (got " .. tostring(fire_inc_val) .. ")")

	-- 2b. Compact Tactical Summary strictly <= 2 lines, summon_time prioritized first, ASCII-safe in en_US
	local sum_en = MobileMonsterInfo.formatCompactTacticalSummary(model)
	check(#sum_en == 2, "Summary with summon + dmg + pen packs into strictly 2 lines")
	local plain1 = MobileMonsterInfo.stripColorCodes(sum_en[1])
	local plain2 = MobileMonsterInfo.stripColorCodes(sum_en[2])
	check(plain1:find("^Summon 6t |") ~= nil, "Line 1 prioritizes Summon 6t ahead of damage bonuses: " .. plain1)
	check(plain1:find("Fire %+60%%") ~= nil, "Line 1 includes top damage bonus Fire +60%: " .. plain1)
	check(plain1:find("Lightning") == nil, "Secondary 3rd damage bonus trimmed when sharing line with summon_time")
	check(plain2:find("Pen Fire 45%%") ~= nil and plain2:find("All 10%%") ~= nil,
		"Line 2 shows top penetrations cleanly: " .. plain2)
	check(is_ascii_only(plain1) and is_ascii_only(plain2), "English tactical summary is 100% ASCII-safe (zero tofu boxes)")

	-- 2c. Omitted completely when zero/absent
	local plain_mob = {
		__is_actor = true, name = "Rat", rank = 2, level = 1,
		life = 20, max_life = 20, x = 13, y = 10,
		inc_damage = { all = 0, FIRE = 0 },
		resists_pen = { all = 0 },
		summon_time = 0,
		getName = function(self) return self.name end,
	}
	local m_plain = MobileMonsterInfo.buildModel(plain_mob, { viewer = viewer, tx = 13, ty = 10 })
	check(m_plain.summon_time == nil, "summon_time=0 omitted")
	local sum_empty = MobileMonsterInfo.formatCompactTacticalSummary(m_plain)
	check(#sum_empty == 0, "Compact tactical summary completely omitted when zero/absent")
	local _, right_plain = MobileMonsterInfo.formatTacticsColumns(m_plain, 200, makeMockFont(16))
	check(not right_plain:find("Dmg") and not right_plain:find("Pen") and not right_plain:find("Summon"),
		"Plain monster Tactics tab has no Dmg/Pen/Summon noise")

	-- 2d. Real MobileInspectCard across narrow-to-wide resolutions (640x360 .. 1280x800) in en_US & zh_hans
	local resolutions = {
		{ w = 640, h = 360 },
		{ w = 800, h = 400 },
		{ w = 1280, h = 800 },
	}
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		for _, res in ipairs(resolutions) do
			mock_safe = { x = 0, y = 0, w = res.w, h = res.h }
			_G.game.w, _G.game.h = res.w, res.h
			local card = MobileInspectCard.new(100, 180, 12, 10, { safe = mock_safe })
			check(card._is_actor_card == true, ("Actor card created (%s %dx%d)"):format(loc, res.w, res.h))
			check(card.active_tab == "tactics", ("Default tab is Tactics (%s %dx%d)"):format(loc, res.w, res.h))
			local rt = card.tactics_right and card.tactics_right.text or ""
			local rt_plain = MobileMonsterInfo.stripColorCodes(rt)
			check(is_valid_utf8(rt_plain), ("Tactics right column valid UTF-8 (%s %dx%d)"):format(loc, res.w, res.h))
			if loc == "en_US" then
				check(rt_plain:find("Summon 6t", 1, true) ~= nil, ("Summon 6t visible in Tactics (%dx%d)"):format(res.w, res.h))
				check(rt_plain:find("Pen", 1, true) ~= nil, ("Pen visible in Tactics (%dx%d)"):format(res.w, res.h))
			else
				check(rt_plain:find("召唤 6回", 1, true) ~= nil, ("召唤 6回 visible in Tactics (%dx%d)"):format(res.w, res.h))
				check(rt_plain:find("穿透", 1, true) ~= nil, ("穿透 visible in Tactics (%dx%d)"):format(res.w, res.h))
			end
			-- Verify every line in right column respects column width via truncateToPx
			local col_w = card.tactics_right.w
			for line in (rt_plain .. "\n"):gmatch("([^\n]*)\n") do
				check(utf8PxWidth(line) <= col_w,
					("Tactics line fits within col_w=%d (%s %dx%d): %s"):format(col_w, loc, res.w, res.h, line))
			end
		end
	end

	-- 2e. Visibility loss & death immediately wipe tactical summary via _wipeActorState()
	config.settings.locale = "en_US"
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	local card_wipe = MobileInspectCard.new(100, 180, 12, 10, { safe = mock_safe })
	check(card_wipe.tactics_right.text:find("Summon 6t", 1, true) ~= nil, "Card has tactical summary before wipe")
	seens_grid["12,10"] = false
	card_wipe:innerDisplay(0, 0, 1, 0, 0)
	check(card_wipe._actor_model == nil and card_wipe.tactics_right.text == "",
		"Visibility loss immediately wipes _actor_model and tactical summary")

	seens_grid["12,10"] = true
	local card_dead = MobileInspectCard.new(100, 180, 12, 10, { safe = mock_safe })
	boss.dead = true
	card_dead:switchTab("details")
	check(card_dead._actor_model == nil and card_dead.tactics_right.text == "",
		"Actor death immediately wipes _actor_model and tactical summary")
	boss.dead = false

	-- 2f. Uncached stealth/invisible target with real Actor:canSee / canSeeNoCache semantics -> 0 RNG calls!
	local stealth_actor = {
		__is_actor = true,
		name = "Hidden Assassin",
		x = 11, y = 10,
		stealth = 50,
		inc_damage = { PHYSICAL = 80 },
		resists_pen = { PHYSICAL = 50 },
		summon_time = 4,
		attr = function(self, k) return rawget(self, k) end,
	}
	local invis_actor = {
		__is_actor = true,
		name = "Invisible Wraith",
		x = 11, y = 11,
		invisible = 40,
		inc_damage = { DARKNESS = 70 },
		attr = function(self, k) return rawget(self, k) end,
	}
	local real_like_player = {
		x = 10, y = 10,
		can_see_cache = {},
		canSeeNoCache = function()
			return rng.percent(50) -- would trip RNG trap if ever called!
		end,
		canSee = function(self, actor)
			return self:canSeeNoCache(actor)
		end,
		attr = function(self, k) return rawget(self, k) end,
		reactionToward = function() return -100 end,
	}
	setTile(11, 10, stealth_actor, true)
	setTile(11, 11, invis_actor, true)
	_G.game.player = real_like_player
	check(MobileInspectCard.isActorStrictlyVisible(stealth_actor, 11, 10, mock_map, real_like_player) == false,
		"Uncached stealth actor fails closed without calling canSeeNoCache/RNG")
	check(MobileInspectCard.isActorStrictlyVisible(invis_actor, 11, 11, mock_map, real_like_player) == false,
		"Uncached invisible actor fails closed without calling canSeeNoCache/RNG")
	local stealth_card = MobileInspectCard.new(100, 180, 11, 10, { safe = mock_safe })
	check(stealth_card._is_actor_card == false and stealth_card._actor_model == nil,
		"Stealth target does not open actor card or leak inc_damage/resists_pen/summon_time")

	check(ai_target_reads == 0, "Zero ai_target / aiSeeTargetPos reads")
	check(talents_cd_reads == 0, "Zero enemy talents_cd reads")
	check(rng_calls == 0, "Zero RNG calls across all Monster Inspect Card scenarios")
end

-- =========================================================================
-- PART 3: Combat Log Action Turn-Separator Thin Line
-- =========================================================================
do
	local Mobile = require "mod.class.uiset.Mobile"

	-- 3a. Mobile mode: tagged turn separator renders 1px hairline with proper fade & bounds;
	--     ordinary log("") does NOT render a divider!
	config.settings.mobile_ui = true
	mock_now = 20000
	local ld = LogDisplay.new(10, 20, 240, 100, 100, nil, 16)
	ld:enableFading(3)

	ld("Turn 1: You hit Orc for 40 damage.")
	-- Player regains turn (mirroring Player.lua:450)
	ld("")
	check(ld:markTurnSeparator() == true, "markTurnSeparator tags newest empty entry")
	ld("Turn 2: Orc misses you.")
	-- Ordinary flavor blank line (NOT tagged!)
	ld("")
	ld("Flavor text after ordinary blank line.")

	-- Verify stored log strings and history are 100% preserved!
	local hist = ld:getLog()
	check(#hist == 5, "Log history preserves all 5 entries")
	check(hist[2] == "" and hist[4] == "", "Both blank lines keep exact empty string '' in log history")
	local lines = ld:getLines(5)
	check(lines[2] == "" and lines[4] == "", "getLines() returns exact empty string '' unchanged")

	-- Render at full opacity (dt = 0 -> fade = 1)
	draw_quads = {}
	ld:toScreen()
	local div_quads = {}
	for _, q in ipairs(draw_quads) do
		if q.h == 1 then div_quads[#div_quads + 1] = q end
	end
	check(#div_quads == 1, "Mobile renders EXACTLY 1 divider quad (only turn separator, NOT ordinary log(''))")
	if #div_quads == 1 then
		local q = div_quads[1]
		check(q.x > ld.display_x and q.x + q.w < ld.display_x + ld.w,
			"Divider quad is inset cleanly within LogDisplay horizontal bounds")
		check(q.y >= ld.display_y and q.y < ld.display_y + ld.h,
			"Divider quad lies strictly within LogDisplay vertical clip bounds")
		check(q.a == 115, "Divider quad alpha is 115 at fade=1.0 (got " .. tostring(q.a) .. ")")
	end

	-- Verify compact row height on turn separator vs normal line
	local sep_entry = nil
	for i = 1, #ld.dlist do
		if ld.dlist[i].is_turn_separator then sep_entry = ld.dlist[i] break end
	end
	check(sep_entry ~= nil and sep_entry.row_h and sep_entry.row_h < ld.fh,
		"Turn separator uses compact vertical spacing (< fh)")

	-- Verify Mobile floating log tap visibility respects compact row_h
	check(Mobile.isFloatingLogTapVisible(ld, sep_entry.dh - ld.mouse.delegate_offset_y + 1, mock_now) == true,
		"Floating log tap visibility handles compact separator entry cleanly")

	-- Render at half-fade (fading=3 -> 3000ms..6000ms, at dt=4500ms fade=0.5)
	mock_now = 24500
	draw_quads = {}
	ld:toScreen()
	local half_quads = {}
	for _, q in ipairs(draw_quads) do
		if q.h == 1 then half_quads[#half_quads + 1] = q end
	end
	check(#half_quads == 1 and half_quads[1].a >= 56 and half_quads[1].a <= 59,
		"Divider quad scales alpha proportionally with fade=0.5 (got " .. tostring(half_quads[1] and half_quads[1].a) .. ")")

	-- Render after fully faded (dt=6500ms -> fade=0)
	mock_now = 26500
	draw_quads = {}
	ld:toScreen()
	local zero_quads = {}
	for _, q in ipairs(draw_quads) do
		if q.h == 1 then zero_quads[#zero_quads + 1] = q end
	end
	check(#zero_quads == 0, "Fully faded turn separator renders 0 divider quads")

	-- 3b. Desktop mode (isMobileUI() == false): 0 divider quads, exact vanilla row spacing!
	config.settings.mobile_ui = false
	mock_now = 20000
	draw_quads = {}
	ld:toScreen()
	local desk_quads = {}
	for _, q in ipairs(draw_quads) do
		if q.h == 1 then desk_quads[#desk_quads + 1] = q end
	end
	check(#desk_quads == 0, "Desktop mode renders 0 divider quads")
	for i = 1, #ld.dlist do
		check(ld.dlist[i].is_turn_separator == nil and ld.dlist[i].row_h == nil,
			"Desktop dlist entry #" .. i .. " uses exact vanilla full-height line")
	end

	-- 3c. Desktop markTurnSeparator() is a no-op leaving getLog(true) 100% metadata-free (R1-N3),
	--     and mobile markTurnSeparator() refuses to tag non-empty newest lines!
	ld("")
	check(ld:markTurnSeparator() == false, "Desktop mode: markTurnSeparator() returns false without tagging")
	local desk_extra = ld:getLog(true)
	check(desk_extra[1] and desk_extra[1].str == "" and desk_extra[1].src.is_turn_separator == nil,
		"Desktop mode: getLog(true) stays 100% free of is_turn_separator metadata")
	config.settings.mobile_ui = true
	ld("Non-empty message")
	check(ld:markTurnSeparator() == false, "Mobile mode: markTurnSeparator ignores non-empty newest line")
	check(ld.log[1].is_turn_separator == nil, "Non-empty line is never tagged as turn separator")

	-- 3d. Verify Player.lua actually wires markTurnSeparator gated by util.isMobileUI() right after game.log("")
	local pf = assert(io.open("game/modules/tome/class/Player.lua", "r"))
	local psrc = pf:read("*a")
	pf:close()
	check(psrc:find('if game%.uiset%.logdisplay:getNewestLine%(%) ~= "" then%s+game%.log%(""%)%s+if util and util%.isMobileUI and util%.isMobileUI%(%) and game%.uiset%.logdisplay%.markTurnSeparator then%s+game%.uiset%.logdisplay:markTurnSeparator%(%)') ~= nil,
		"Player.lua wires markTurnSeparator() strictly on mobile UI player-turn-regained separator")

	check(rng_calls == 0, "Zero RNG calls across all Combat Log Turn Separator scenarios")
end

print(("=== Batch 84 Mobile Combat QoL Tests: %d passed, %d failed ==="):format(passed, failed))
if failed > 0 then real_os_exit(1) end
