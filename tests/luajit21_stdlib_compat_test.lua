-- Batch 59 regression tests:
-- 1. LuaJIT 2.0.2 -> 2.1 stdlib compatibility shims in game/loader/pre-init.lua (math.mod, string.gfind)
-- 2. Direct math.fmod usage in physical.lua (4 effects) & ftp.lua even when math.mod is nil
-- 3. Dropdown.lua paired button-down guard (fixes U1 cross-module tap-through)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

local function approx(a, b)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 1e-6
end

--------------------------------------------------------------------------------
-- 1. Real load of game/loader/pre-init.lua restores math.mod and string.gfind
--------------------------------------------------------------------------------
do
	local orig_math_mod = math.mod
	local orig_str_gfind = string.gfind
	local orig_path = package.path
	local orig_print = print
	local orig_os = { execute = os.execute, getenv = os.getenv, remove = os.remove, rename = os.rename }

	math.mod = nil
	string.gfind = nil
	_G.rng = { avg = function(a, b) return (a + b) / 2 end }
	_G.print = function() end -- quiet pre-init banner

	local chunk, err = loadfile("game/loader/pre-init.lua")
	assert(chunk, "failed to load pre-init.lua: " .. tostring(err))
	chunk()

	-- Restore non-shim globals altered by pre-init
	package.path = orig_path
	_G.print = orig_print
	os.execute, os.getenv, os.remove, os.rename = orig_os.execute, orig_os.getenv, orig_os.remove, orig_os.rename

	check(math.mod == math.fmod, "pre-init.lua sets math.mod = math.fmod")
	check(approx(math.mod(0.6, 1), 0.6), "math.mod(0.6, 1) == 0.6")
	check(approx(math.mod(7, 3), 1), "math.mod(7, 3) == 1")
	check(string.gfind == string.gmatch, "pre-init.lua sets string.gfind = string.gmatch")
	local parts = {}
	for tok in string.gfind("a/b/c", "[^/]+") do parts[#parts + 1] = tok end
	check(#parts == 3 and parts[1] == "a" and parts[2] == "b" and parts[3] == "c",
		"string.gfind('a/b/c', '[^/]+') yields a, b, c")

	-- Leave clean state for test 2
	math.mod = orig_math_mod
	string.gfind = orig_str_gfind
end

--------------------------------------------------------------------------------
-- 2. physical.lua 4 effects work even with math.mod == nil
--------------------------------------------------------------------------------
do
	local saved_math_mod = math.mod
	math.mod = nil

	local effects = {}
	local env = setmetatable({
		_t = function(s) return s end,
		_G = _G,
		util = {
			bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
		},
		DamageType = setmetatable({}, { __index = function(_, k) return k end }),
		Stats = setmetatable({}, { __index = function(_, k) return k end }),
		Particles = { new = function() return {} end },
		Map = setmetatable({}, { __index = function(_, k) return k end }),
		Actor = {},
		Entity = {},
		TemporaryEffects = {},
		newEffect = function(t)
			if type(t) == "table" and t.name then
				effects[t.name] = t
			end
		end,
		load = function() end,
		require = function() return setmetatable({}, { __index = function(_, k) return k end }) end,
	}, { __index = _G })

	-- Load physical.lua directly to get the exact real effect functions
	local chunk, err = loadfile("game/modules/tome/data/timed_effects/physical.lua")
	assert(chunk, "failed to load physical.lua: " .. tostring(err))
	setfenv(chunk, env)
	chunk()

	local actor = {
		attr = function() return false end,
		isUnarmed = function() return true end,
	}

	-- EFF_DUAL_WEAPON_DEFENSE
	local dwd = effects.DUAL_WEAPON_DEFENSE
	assert(dwd and dwd.deflectchance, "missing DUAL_WEAPON_DEFENSE")
	check(approx(dwd.deflectchance(actor, { deflects = 0.4, chance = 50 }), 20),
		"DUAL_WEAPON_DEFENSE fractional deflects=0.4, chance=50 -> 20 (with math.mod=nil)")
	check(approx(dwd.deflectchance(actor, { deflects = 1.5, chance = 50 }), 50),
		"DUAL_WEAPON_DEFENSE deflects=1.5, chance=50 -> 50 (with math.mod=nil)")

	-- EFF_PARRY
	local parry = effects.PARRY
	assert(parry and parry.deflectchance, "missing PARRY")
	check(approx(parry.deflectchance(actor, { deflects = 0.4, chance = 60 }, 1), 24),
		"PARRY fractional deflects=0.4, chance=60 -> 24 (with math.mod=nil)")
	check(approx(parry.deflectchance(actor, { deflects = 0.4, chance = 60 }, 0.5), 12),
		"PARRY fractional deflects=0.4, chance=60, adj=0.5 -> 12 (with math.mod=nil)")
	check(approx(parry.deflectchance(actor, { deflects = 1.5, chance = 120 }, 1), 100),
		"PARRY deflects=1.5, chance=120 -> clamped to 100 (with math.mod=nil)")

	-- EFF_COUNTER_ATTACKING
	local ca = effects.COUNTER_ATTACKING
	assert(ca and ca.counterchance, "missing COUNTER_ATTACKING")
	check(approx(ca.counterchance(actor, { counterattacks = 0.4, chance = 80 }), 32),
		"COUNTER_ATTACKING fractional counterattacks=0.4, chance=80 -> 32 (with math.mod=nil)")
	check(approx(ca.counterchance(actor, { counterattacks = 1.5, chance = 80 }), 80),
		"COUNTER_ATTACKING counterattacks=1.5, chance=80 -> 80 (with math.mod=nil)")

	-- EFF_DEFENSIVE_GRAPPLING
	local dg = effects.DEFENSIVE_GRAPPLING
	assert(dg and dg.throwchance, "missing DEFENSIVE_GRAPPLING")
	check(approx(dg.throwchance(actor, { throws = 0.4, chance = 75 }), 30),
		"DEFENSIVE_GRAPPLING fractional throws=0.4, chance=75 -> 30 (with math.mod=nil)")
	check(approx(dg.throwchance(actor, { throws = 1.5, chance = 75 }), 75),
		"DEFENSIVE_GRAPPLING throws=1.5, chance=75 -> 75 (with math.mod=nil)")

	-- ftp.lua source has no math.mod and uses math.fmod
	local f = assert(io.open("game/thirdparty/socket/ftp.lua", "r"))
	local ftp_src = f:read("*a")
	f:close()
	check(ftp_src:find("math.mod(", 1, true) == nil and ftp_src:find("math.fmod(port, 256)", 1, true) ~= nil,
		"ftp.lua replaced math.mod(port, 256) with math.fmod(port, 256)")

	math.mod = saved_math_mod
end

--------------------------------------------------------------------------------
-- 3. Dropdown.lua paired button-down guard driven by REAL engine.Mouse (U1 / M1 / N1 / N2)
--------------------------------------------------------------------------------
do
	package.path = "game/engines/default/?.lua;game/?.lua;" .. package.path
	_G.util = {
		isMobileUI = function() return true end,
		dp = function(v) return v end,
		getSafeArea = function() return { x = 0, y = 0, w = 800, h = 480 } end,
	}
	_G.game = { w = 800, h = 480, registerDialog = function() end, unregisterDialog = function() end }
	_G.core = {
		game = { getTime = function() return 1000 end },
		mouse = { set_current_handler = function() end },
	}
	package.loaded["engine.TouchManager"] = {
		isSynthesizing = function() return true end,
		onPhysicalMouse = function() end,
		onMouseHandlerChanged = function() end,
		cancelAll = function() end,
		ensureMobileInput = function() end,
	}

	require "engine.class"
	local Mouse = require "engine.Mouse"
	local accept_cb = nil
	package.loaded["engine.ui.Base"] = {
		init = function(self, t)
			self.mouse = Mouse.new()
			self.key = {
				reset = function() end,
				addBind = function(_, k, cb) if k == "ACCEPT" then accept_cb = cb end end,
			}
			self.font_h = 16
			self.ui_conf = {}
			if self.generate then self:generate() end
		end,
		makeFrame = function(_, _, w, h) return { w = w, h = h, a = 1, b4 = { w = 4 } } end,
		sound = function() end,
	}
	package.loaded["engine.ui.List"] = {
		new = function(t) return { list = t.list, sel = 1, w = t.width, h = 44, fh = 44, font_h = 16 } end,
	}
	package.loaded["engine.ui.Dialog"] = {
		new = function() return { frame = { a = 1 }, loadUI = function() end, setupUI = function() end, key = { addBind = function() end } } end,
	}

	local Dropdown = require "engine.ui.Dropdown"
	local dd = Dropdown.new{ width = 200, fct = function() end, list = { { name = "Maj'Eyal" } }, nb_items = 1 }
	local show_count = 0
	dd.showSelect = function() show_count = show_count + 1 end

	check(dd.mouse.allow_down == true, "Dropdown: real engine.Mouse has allow_down == true")
	check(dd.mouse.areas[1] and dd.mouse.areas[1].allow_out_events == true,
		"Dropdown: real engine.Mouse zone has allow_out_events == true")

	-- Orphan release without button-down (cross-module tap-through) MUST NOT open dropdown
	dd.mouse:receiveMouse("left", 10, 10, true)
	check(show_count == 0, "Dropdown (real Mouse): orphan button release without button-down does not open")

	-- Paired button-down + button release (matches desktop click and TouchManager:_emitTap) MUST open dropdown
	dd.mouse:receiveMouseMotion("none", 10, 10, 0, 0)
	dd.mouse:receiveMouse("left", 10, 10, false)
	dd.mouse:receiveMouse("left", 10, 10, true)
	check(show_count == 1, "Dropdown (real Mouse): paired button-down + button opens dropdown")

	-- Second orphan release after normal click MUST NOT re-open
	dd.mouse:receiveMouse("left", 10, 10, true)
	check(show_count == 1, "Dropdown (real Mouse): subsequent orphan button release does not re-open")

	-- button-down followed by moving pointer out of zone triggers real "out" event and cancels press
	dd.mouse:receiveMouseMotion("none", 10, 10, 0, 0)
	dd.mouse:receiveMouse("left", 10, 10, false)
	dd.mouse:receiveMouseMotion("left", 250, 10, 240, 0)
	dd.mouse:receiveMouse("left", 10, 10, true)
	check(show_count == 1, "Dropdown (real Mouse): button-down + real out event + button does not open")

	-- button-down followed by focus loss cancels press
	dd.mouse:receiveMouse("left", 10, 10, false)
	dd:on_focus_change(false)
	dd.mouse:receiveMouse("left", 10, 10, true)
	check(show_count == 1, "Dropdown (real Mouse): button-down + focus loss + button does not open")

	-- Keyboard ACCEPT still opens dropdown
	assert(accept_cb, "missing ACCEPT bind")
	accept_cb()
	check(show_count == 2, "Dropdown (real Mouse): keyboard ACCEPT still opens dropdown")

	-- End-to-end through REAL Dialog:mouseEvent() (Batch 59r2 M1 / N1)
	package.loaded["engine.ui.Dialog"] = nil
	package.loaded["engine.KeyBind"] = { receiveKey = function() end }
	package.loaded["engine.ui.Separator"] = {}
	package.loaded["engine.ui.Button"] = {}
	package.loaded["engine.ui.Textzone"] = {}
	package.loaded["engine.ui.Image"] = {}
	local RealDialog = require "engine.ui.Dialog"
	dd.can_focus = true
	dd.mouse.delegate_offset_x = 20
	dd.mouse.delegate_offset_y = 30
	local dlg = setmetatable({
		uis = { { x = 20, y = 30, ui = dd } },
		focus_ui = nil,
		focus_ui_id = 0,
		particles = {},
		setFocus = function() end,
		no_focus = function() end,
	}, { __index = RealDialog })

	-- 1. Orphan release via Dialog:mouseEvent() does not open
	dlg:mouseEvent("left", 40, 40, nil, nil, 40, 40, "button")
	check(show_count == 2, "Dialog:mouseEvent -> Dropdown: orphan release does not open")

	-- 2. Paired down + up inside Dropdown via Dialog:mouseEvent() opens
	dlg:mouseEvent("left", 40, 40, nil, nil, 40, 40, "button-down")
	dlg:mouseEvent("left", 40, 40, nil, nil, 40, 40, "button")
	check(show_count == 3, "Dialog:mouseEvent -> Dropdown: paired down + up opens")

	-- 3. Press inside Dropdown -> drag to Dialog blank area -> drag back -> release MUST NOT open
	dlg:mouseEvent("left", 40, 40, nil, nil, 40, 40, "button-down")
	dlg:mouseEvent("left", 300, 300, 260, 260, 300, 300, "motion")
	dlg:mouseEvent("left", 40, 40, -260, -260, 40, 40, "motion")
	dlg:mouseEvent("left", 40, 40, nil, nil, 40, 40, "button")
	check(show_count == 3, "Dialog:mouseEvent -> Dropdown: down -> blank area -> back -> up does NOT open")
end

print(("luajit21_stdlib_compat_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
