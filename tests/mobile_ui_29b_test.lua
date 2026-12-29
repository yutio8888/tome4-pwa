-- Pure LuaJIT unit tests for Batch 29b (strict two-stage targeting, 5 bypass seals,
-- targeting HUD & aim offset flip, MobileInspectCard modal docking & zero fallthrough,
-- D-pad hold RUN_*, map drag pan & zoom fix & Recenter pill, off-screen enemy indicators)
-- Run with: /usr/bin/luajit tests/mobile_ui_29b_test.lua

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

local function assert_eq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
	end
end

local function assert_true(val, msg)
	if not val then
		error(string.format("%s: expected truthy, got %s", msg or "assert_true", tostring(val)), 2)
	end
end

local function assert_false(val, msg)
	if val then
		error(string.format("%s: expected falsy, got %s", msg or "assert_false", tostring(val)), 2)
	end
end

local function assert_inside(rect, safe, label)
	assert_true(rect.x >= safe.x, label .. ".x (" .. rect.x .. ") < safe.x (" .. safe.x .. ")")
	assert_true(rect.y >= safe.y, label .. ".y (" .. rect.y .. ") < safe.y (" .. safe.y .. ")")
	assert_true(rect.x + rect.w <= safe.x + safe.w, label .. " right (" .. (rect.x + rect.w) .. ") > safe right (" .. (safe.x + safe.w) .. ")")
	assert_true(rect.y + rect.h <= safe.y + safe.h, label .. " bottom (" .. (rect.y + rect.h) .. ") > safe bottom (" .. (safe.y + safe.h) .. ")")
end

local function test(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		passed = passed + 1
		print("[PASS] " .. name)
	else
		failed = failed + 1
		print("[FAIL] " .. name .. "\n" .. tostring(err))
	end
end

-- Minimal globals & mocks
_G._t = function(s) return s end
_G.rng = {}
_G.util = {}
_G.engine = { interface = {} }
_G.fs = { exists = function() return false end }
_G.profile = { mod = {} }

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
	dummy_lpeg_mt[op] = dummy_pat
end
package.loaded["lpeg"] = setmetatable({}, { __index = function() return dummy_pat end })
package.loaded["engine.Particles"] = { new = function() return {} end }

local mock_mobile = true
local mock_scale = 2.625
local mock_zoom = 1.40
local mock_safe = { x = 87, y = 90, w = 1572, h = 621, l = 87, t = 90, r = 55, b = 60 }
local mock_win_w, mock_win_h = 1714, 771
local mock_raw_w, mock_raw_h = 2400, 1080
local mock_time_ms = 1000
local real_os_exit = os.exit

local font_mt = { __index = {} }
local function make_font(h, cw)
	h = h or 22
	cw = cw or 10
	return setmetatable({
		size = function(_, s) return #(tostring(s or "")) * cw, h end,
		lineSkip = function() return h end,
		height = function() return h end,
		setStyle = function() end,
		draw = function(_, text)
			local w = #(tostring(text or "")) * cw
			return { { _tex = { toScreenFull = function() end }, w = w, h = h, _tex_w = math.max(1, w), _tex_h = h } }, 1, w
		end,
	}, font_mt)
end

local surface_mt = { __index = {} }
local function make_surface(w, h)
	w, h = w or 8, h or 8
	return setmetatable({
		alpha = function() end,
		getSize = function() return w, h end,
		erase = function() end,
		glTexture = function() return { toScreenFull = function() end, toScreenPrecise = function() end }, w, h, 1, 1, w, h end,
	}, surface_mt)
end

_G.config = { settings = { screen_zoom = mock_zoom, mobile_ui = true, tome = {} } }
_G.core = {
	game = {
		getPlatform = function() return mock_mobile and "Android" or "Linux" end,
		getTime = function() return mock_time_ms end,
		exit_engine = function(code) real_os_exit(code or 0) end,
	},
	display = {
		getSafeArea = function()
			return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h,
				mock_safe.l, mock_safe.t, mock_safe.r, mock_safe.b
		end,
		getDisplayScale = function() return mock_scale end,
		size = function() return mock_win_w, mock_win_h, true, false, mock_raw_w, mock_raw_h end,
		newFont = function(_, size) return make_font(size or 22, math.floor((size or 22) * 0.5)) end,
		loadImage = function() return make_surface(8, 8) end,
		newSurface = function(w, h) return make_surface(w, h) end,
		glTranslate = function() end,
		glScale = function() end,
		setMouseDrag = function() end,
	},
	fov = {
		distance = function(x1, y1, x2, y2)
			return math.sqrt((x1 - x2)^2 + (y1 - y2)^2)
		end,
		line = function(x1, y1, x2, y2)
			local dx = x2 - x1
			local dy = y2 - y1
			local steps = math.max(math.abs(dx), math.abs(dy))
			local i = 0
			return {
				step = function()
					if i >= steps then return nil end
					i = i + 1
					return math.floor(x1 + dx * i / steps + 0.5), math.floor(y1 + dy * i / steps + 0.5)
				end,
				set_corner_block = function() end,
			}
		end,
	},
	key = {
		setCurrent = function() end,
		setTextInput = function() return true end,
		modState = function() return false end,
		addKeyHandler = function() end,
		addBind = function() end,
	},
	mouse = {
		setCurrent = function() end,
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
		set = function() end,
		touchCapable = function() return mock_mobile end,
	},
}
setmetatable(_G.core, { __index = function(t, k) local v = {}; rawset(t, k, v); return v end })

dofile("game/engines/default/engine/utils.lua")
require "engine.class"
_G.core.fov.line_base = _G.core.fov.line
_G.core.fov.line = function(x1, y1, x2, y2)
	local dx = x2 - x1
	local dy = y2 - y1
	local steps = math.max(math.abs(dx), math.abs(dy))
	local i = 0
	return {
		step = function()
			if i >= steps then return nil end
			i = i + 1
			return math.floor(x1 + dx * i / steps + 0.5), math.floor(y1 + dy * i / steps + 0.5)
		end,
		set_corner_block = function() end,
	}
end

local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new()
	return setmetatable({ virtuals = {}, actions = {}, commands = {}, ignores = {}, use_unicode = false, triggered = {}, hotkey_cb = nil }, KeyBindMock)
end
function KeyBindMock:reset() self.virtuals, self.actions, self.commands, self.ignores = {}, {}, {}, {} end
function KeyBindMock:setCurrent() end
function KeyBindMock:addBind(name, fn) self.virtuals[name] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t)
	for k, v in pairs(t) do
		self.commands[k] = v
		if type(k) == "table" then
			self.commands[table.concat(k, "+")] = v
		end
	end
end
function KeyBindMock:triggerCommand(name)
	if self.commands[name] then return self.commands[name]() end
end
function KeyBindMock:addIgnore(k, v) self.ignores[k] = v end
function KeyBindMock:unicodeInput(v) self.use_unicode = v and true or false end
function KeyBindMock:triggerVirtual(name)
	self.triggered[#self.triggered + 1] = name
	if self.virtuals[name] then return self.virtuals[name]() end
end
package.loaded["engine.KeyBind"] = KeyBindMock
_G.engine.KeyBind = KeyBindMock

local Mouse = require "engine.Mouse"
local TouchManager = require "engine.TouchManager"
local Base = require "engine.ui.Base"
Base.sound = function() end
Base.ui_conf = {
	dark = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
}
Base.font = make_font(22, 10)
Base.font_h = 22
Base.font_bold = make_font(24, 11)
Base.font_bold_h = 24
Base.font_mono = make_font(22, 12)
Base.font_mono_w = 12
Base.font_mono_h = 22

package.loaded["engine.ui.Button"] = {
	new = function(t)
		return { text = t.text, fct = t.fct, w = (t.width or 64) + 16, h = 44, can_focus = true, mouse = Mouse.new(), key = KeyBindMock.new(), setFocus = function() end, display = function() end }
	end,
}
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		local tz = {
			text = t.text, w = t.width or 200, h = t.height or 200,
			scrollbar = t.scrollbar and { size = t.height or 200, max = 100, pos = 0, w = 12 } or nil,
			dest_area = { h = t.height or 200 },
			mouse = Mouse.new(), key = KeyBindMock.new(),
			setFocus = function() end, display = function() end,
			touchScroll = function(s, dy) if s.scrollbar then s.scrollbar.pos = util.bound(s.scrollbar.pos - dy, 0, s.scrollbar.max) end end,
		}
		return tz
	end,
}
package.loaded["engine.Astar"] = { new = function() return { calc = function() return nil end } end }
package.loaded["engine.DirectPath"] = { new = function() return { calc = function() return nil end } end }

local MapMock = {
	TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5,
	display_x = 0, display_y = 0, tile_w = 64, tile_h = 64, zoom = 1,
	viewport = { width = 1714, height = 771, mwidth = 26, mheight = 12 },
	setViewerFaction = function() end,
}
package.loaded["engine.Map"] = MapMock
_G.engine.Map = MapMock

package.loaded["engine.Target"] = {
	new = function(_, source_actor)
		return {
			source_actor = source_actor,
			active = false,
			target_type = {},
			target = { x = source_actor.x, y = source_actor.y, entity = nil },
			setActive = function(s, v, typ) s.active = v s.target_type = typ or {} end,
			setSpot = function(s, x, y, how) s.target.x, s.target.y = x, y s.last_spot = { x, y, how } end,
			setSpotInMotion = function(s, x, y, how) s.last_motion = { x, y, how } end,
			freemove = function(s, dir)
				local dx, dy = 0, 0
				if dir == 4 or dir == 1 or dir == 7 then dx = -1 end
				if dir == 6 or dir == 3 or dir == 9 then dx = 1 end
				if dir == 8 or dir == 7 or dir == 9 then dy = -1 end
				if dir == 2 or dir == 1 or dir == 3 then dy = 1 end
				s.target.x = (s.target.x or 0) + dx
				s.target.y = (s.target.y or 0) + dy
			end,
			setDirFrom = function(s, dir, src)
				s.last_dir_from = { dir, src }
				s.target.x = src.x + (dir == 6 and 1 or (dir == 4 and -1 or 0))
				s.target.y = src.y + (dir == 2 and 1 or (dir == 8 and -1 or 0))
			end,
			scan = function() end,
		}
	end,
}

package.loaded["engine.HotkeysIconsDisplay"] = {
	new = function(actor, x, y, w, h, bg, fn, fs, iw, ih)
		return {
			actor = actor, display_x = x, display_y = y, w = w, h = h, icon_w = iw, icon_h = ih,
			orient = "down", mobile_slot_offset = 0, calls = {},
			enableShadow = function() end,
			resize = function(s, rx, ry, rw, rh, riw, rih) s.display_x, s.display_y, s.w, s.h = rx, ry, rw, rh end,
			onMouse = function(s, btn, mx, my, click) s.calls[#s.calls + 1] = { btn = btn, click = click } end,
		}
	end,
}

local MinimalistBase = {}
MinimalistBase.__index = MinimalistBase
function MinimalistBase.new(...) local o = setmetatable({}, MinimalistBase) o:init(...) return o end
function MinimalistBase:init()
	self.locked = true
	self.sizes = {}
	self.places = { player = { x = 0, y = 0, scale = 1 }, hotkeys = { x = 0, y = 0, w = 100, h = 50, scale = 1 } }
	self.init_font_h = 20
	self.init_font_mono = "mono"
	self.init_size_mono = 12
end
function MinimalistBase:activate()
	self:resizeIconsHotkeysToolbar()
	self.logdisplay = { w = 200, h = 100, resize = function() end, display = function() end, onMouse = function() end }
end
function MinimalistBase:displayHotkeys()
	if game and game.mouse and not game.mouse:getZone("hotkeys") then
		game.mouse:registerZone(self.places.hotkeys.x, self.places.hotkeys.y, self.places.hotkeys.w, self.places.hotkeys.h, function() end, nil, "hotkeys", true)
	end
end
function MinimalistBase:display() self:displayHotkeys(1, self.places.hotkeys.x, self.places.hotkeys.y) end
function MinimalistBase:setupMouse() end
MinimalistBase._NAME = "mod.class.uiset.Minimalist"
MinimalistBase.isClassName = function(_, n) return n == "mod.class.uiset.Minimalist" end
package.loaded["mod.class.uiset.Minimalist"] = MinimalistBase

_G.engine.interface.PlayerHotkeys = {
	bindAllHotkeys = function(_, key, cb)
		key.hotkey_cb = cb
	end,
}

local function makeMap(opts)
	opts = opts or {}
	local w = opts.w or 50
	local h = opts.h or 50
	local tw = opts.tile_w or 64
	local th = opts.tile_h or 64
	local zoom = opts.zoom or 1
	local m = {
		w = w, h = h, tile_w = tw, tile_h = th, zoom = zoom,
		display_x = 0, display_y = 0,
		mx = opts.mx or 0, my = opts.my or 0,
		viewport = { width = 1714, height = 771, mwidth = opts.mwidth or 20, mheight = opts.mheight or 12 },
		viewport_padding_2 = 0, viewport_padding_4 = 0, viewport_padding_6 = 0, viewport_padding_8 = 0,
		changed = false,
		scroll_calls = 0,
		grid = opts.grid or {},
		seens_fn = opts.seens or function() return true end,
		remembers_fn = opts.remembers or function() return true end,
	}
	m._map = { setScroll = function(_, sx, sy) m.scroll_calls = m.scroll_calls + 1 m.last_scroll = { sx, sy } end }
	m.seens = function(x, y) return m.seens_fn(x, y) end
	m.remembers = function(x, y) return m.remembers_fn(x, y) end
	function m:isBound(x, y) return x and y and x >= 0 and x < self.w and y >= 0 and y < self.h end
	function m:getMouseTile(gx, gy)
		return math.floor((gx - self.display_x) / (self.tile_w * self.zoom)) + self.mx,
			math.floor((gy - self.display_y) / (self.tile_h * self.zoom)) + self.my
	end
	function m:getTileToScreen(tx, ty, center)
		if not tx or not ty then return nil, nil end
		if center then tx = tx + 0.5 ty = ty + 0.5 end
		return (tx - self.mx) * self.tile_w * self.zoom + self.display_x,
			(ty - self.my) * self.tile_h * self.zoom + self.display_y
	end
	function m:moveViewSurround() return 0, 0 end
	function m:centerViewAround(x, y)
		self.mx = util.bound(x - math.floor(self.viewport.mwidth / 2), 0, math.max(0, self.w - self.viewport.mwidth))
		self.my = util.bound(y - math.floor(self.viewport.mheight / 2), 0, math.max(0, self.h - self.viewport.mheight))
		self.changed = true
		self.centered_calls = (self.centered_calls or 0) + 1
	end
	function m:getObject(x, y) return self.grid[x] and self.grid[x][y] and self.grid[x][y][MapMock.OBJECT] end
	function m:checkEntity(x, y, layer, prop)
		local e = self.grid[x] and self.grid[x][y] and self.grid[x][y][layer]
		return e and e[prop]
	end
	setmetatable(m, {
		__call = function(self, x, y, layer)
			return self.grid[x] and self.grid[x][y] and self.grid[x][y][layer]
		end,
	})
	return m
end

_G.game = {
	w = mock_win_w, h = mock_win_h, dialogs = {},
	registerDialog = function(self, d)
		TouchManager:cancelAll("dialog_change")
		self.dialogs[#self.dialogs + 1] = d
		self.dialogs[d] = #self.dialogs
		if d.mouse then d.mouse:setCurrent() end
	end,
	unregisterDialog = function(self, d)
		if not self.dialogs[d] then return end
		TouchManager:cancelAll("dialog_change")
		for i = #self.dialogs, 1, -1 do
			if self.dialogs[i] == d then table.remove(self.dialogs, i) end
		end
		self.dialogs[d] = nil
		local top = self.dialogs[#self.dialogs]
		local next_m = (top and top.mouse) or self.mouse
		if next_m then next_m:setCurrent() end
	end,
	key = KeyBindMock.new(),
	mouse = Mouse.new(),
	onTickEnd = function(_, fn) fn() end,
	resizeMapViewport = function() end,
	tooltipHide = function(self) self.tooltip_x, self.tooltip_y = nil, nil end,
	log = function() end,
}

local production_target = ... == "production_target"
if production_target then
	package.loaded["engine.Target"] = nil
	engine.Tiles = { loadImage = function() return make_surface() end }
	core.display.newSurface = make_surface
end

local GameTargeting = require "engine.interface.GameTargeting"
local PlayerMouse = require "engine.interface.PlayerMouse"
local Mobile = require "mod.class.uiset.Mobile"
local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"

local function makeTargetingHost(mobile, uiset)
	mock_mobile = mobile
	config.settings.mobile_ui = mobile
	local host = setmetatable({
		player = { x = 10, y = 10, reactionToward = function() return -100 end, canSee = function() return true end },
		normal_key = KeyBindMock.new(),
		level = { map = makeMap(), entities = {}, hasEntity = function() return true end },
		log = function() end,
		tooltip_x = nil, tooltip_y = nil,
		uiset = uiset,
	}, { __index = GameTargeting })
	if host.uiset == nil and mobile then
		host.uiset = {
			supports_mobile_target_confirmation = true,
			canConfirmMobileTarget = function()
				return Mobile.evaluateTarget(host.player, host.level, host.target).valid
			end,
		}
	end
	host.key = host.normal_key
	GameTargeting.init(host)
	GameTargeting.targetSetupKey(host)
	_G.game = host
	return host
end

if production_target then return Mobile, makeTargetingHost end

-- =========================================================================
-- 1. settings.lua defaults auto_accept_target = false on mobile
-- =========================================================================
test("settings.lua defaults auto_accept_target = false on mobile", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	config.settings.tome_init_settings_ran = nil
	config.settings.auto_accept_target = nil
	dofile("game/modules/tome/settings.lua")
	assert_eq(config.settings.auto_accept_target, false, "auto_accept_target defaults to false on mobile")
end)

-- =========================================================================
-- 2. GameTargeting 5 bypass paths sealed on mobile, preserved on desktop
-- =========================================================================
test("GameTargeting seals all 5 bypass paths on mobile", function()
	local g = makeTargetingHost(true)

	-- Enter targeting via coroutine with auto_accept_target = true (bypass 5)
	config.settings.auto_accept_target = true
	g.target.target.entity = nil
	g.target.target.x, g.target.target.y = 12, 10
	local co_res = nil
	local co = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, immediate_keys = false, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co), "coroutine started")
	assert_eq(coroutine.status(co), "suspended", "bypass 5: auto_accept_target did NOT auto-confirm on mobile")
	assert_true(g.key == g.targetmode_key, "still in targetmode_key")
	config.settings.auto_accept_target = false

	-- Bypass 1: re-pressing triggering hotkey does NOT accept
	g:targetTriggerHotkey(1)
	g.targetmode_key.hotkey_cb(1)
	assert_eq(coroutine.status(co), "suspended", "bypass 1: re-pressing trigger hotkey did NOT confirm")
	assert_true(g.key == g.targetmode_key, "still targeting after hotkey re-press")

	-- Bypass 2: immediate style MOVE_* and MOVE_STAY do NOT accept
	g.target_style = "immediate"
	g.targetmode_key:triggerVirtual("MOVE_RIGHT")
	assert_eq(coroutine.status(co), "suspended", "bypass 2: immediate MOVE_RIGHT did NOT confirm")
	g.targetmode_key:triggerVirtual("MOVE_STAY")
	assert_eq(coroutine.status(co), "suspended", "bypass 2: immediate MOVE_STAY did NOT confirm")

	-- Bypass 3: single left-click on map only moves preview reticle, does NOT accept
	g:targetMouse("left", 14 * 64 + 10, 10 * 64 + 10, nil, nil, "button")
	assert_eq(coroutine.status(co), "suspended", "bypass 3: left-click did NOT confirm")
	assert_eq(g.target.target.x, 14, "left-click moved reticle x to 14")
	assert_eq(g.target.target.y, 10, "left-click moved reticle y to 10")
	assert_true(g.target.last_motion ~= nil, "setSpotInMotion called on tap")

	-- Bypass 4: right-click does NOT cancel targeting
	g:targetMouse("right", 14 * 64 + 10, 10 * 64 + 10, nil, nil, "button")
	assert_eq(coroutine.status(co), "suspended", "bypass 4: right-click did NOT cancel")
	assert_true(g.key == g.targetmode_key, "still targeting after right-click")

	-- Explicit ACCEPT confirms
	g.targetmode_key:triggerVirtual("ACCEPT")
	assert_eq(coroutine.status(co), "dead", "explicit ACCEPT resumed coroutine")
	assert_eq(co_res[1], 14, "confirmed x=14")
	assert_eq(co_res[2], 10, "confirmed y=10")
	assert_true(g.key == g.normal_key, "restored normal_key")
end)

test("GameTargeting preserves desktop shortcuts when isMobileUI is false", function()
	local g = makeTargetingHost(false)
	config.settings.auto_accept_target = true
	g.target.target.entity = nil
	g.target.target.x, g.target.target.y = 12, 10
	local co_res = nil
	local co = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co))
	assert_eq(coroutine.status(co), "dead", "desktop auto_accept_target still confirms")
	assert_eq(co_res[1], 12)
	config.settings.auto_accept_target = false

	-- Desktop left-click confirms
	local co2 = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co2))
	g:targetMouse("left", 15 * 64 + 10, 10 * 64 + 10, nil, nil, "button")
	assert_eq(coroutine.status(co2), "dead", "desktop left-click confirms")
	assert_eq(co_res[1], 15)

	-- Desktop right-click cancels
	local co3 = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co3))
	g:targetMouse("right", 15 * 64 + 10, 10 * 64 + 10, nil, nil, "button")
	assert_eq(coroutine.status(co3), "dead", "desktop right-click cancels")
	assert_eq(co_res[1], nil)
end)

-- =========================================================================
-- 3. Targeting HUD: CAST / Cancel / invalid disable / aim offset flip / cycle / D-pad
-- =========================================================================
test("Mobile targeting aim point offsets upward by dp(44) and flips near safe.y", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	config.settings.screen_zoom = 1.40
	mock_scale = 2.625
	local off = math.floor(util.dp(44))
	local ax, ay = Mobile.computeTargetingAimPoint(600, 400, mock_safe)
	assert_eq(ax, 600, "x preserved")
	assert_eq(ay, 400 - off, "offset upward by dp(44) in middle")

	-- Near top safe edge (safe.y = 90) -> smoothly decays upward offset toward 0 (Batch 68: no 88dp jump)
	local ax2, ay2 = Mobile.computeTargetingAimPoint(600, mock_safe.y + 30, mock_safe)
	assert_true(ay2 >= mock_safe.y and ay2 <= mock_safe.y + 30, "aim decays smoothly near safe.y: " .. ay2)
	assert_true(ax2 >= mock_safe.x and ay2 < mock_safe.y + mock_safe.h, "clamped inside safe")
end)

test("Mobile.evaluateTarget detects invalid target, warnings, and directional AoE", function()
	-- HUD warnings now come from the engine traversal, not the input stub.
	local inputTarget = package.loaded["engine.Target"]
	package.loaded["engine.Target"] = nil
	require "engine.Target"
	local prev_locale = config.settings.locale
	config.settings.locale = "en_US"
	local map = makeMap()
	local player = {
		x = 10, y = 10,
		canSee = function() return true end,
		reactionToward = function(_, a) return a.hostile and -100 or 100 end,
	}
	local enemy = { x = 14, y = 10, name = "blue jelly", life = 25, max_life = 40, hostile = true }
	local ally = { x = 12, y = 10, name = "escort", life = 50, max_life = 50, hostile = false }
	map.grid[14] = { [10] = { [MapMock.ACTOR] = enemy } }
	map.grid[12] = { [10] = { [MapMock.ACTOR] = ally } }
	local level = { map = map }

	-- Valid enemy in range
	local info = Mobile.evaluateTarget(player, level, {
		target = { x = 14, y = 10, entity = enemy },
		target_type = { type = "bolt", range = 10, talent = { name = "Flame" } },
	})
	assert_true(info.valid, "valid enemy in range")
	assert_eq(info.skill_name, "Flame")
	assert_eq(info.warning_text, nil, "no warnings")
	assert_true(info.summary:find("blue jelly") and info.summary:find("Range 4/10") and info.summary:find("HP 25/40"), "summary formatted: " .. info.summary)

	-- Hit range is advisory on explicit confirmation
	local oor_hit = Mobile.evaluateTarget(player, level, {
		target = { x = 25, y = 10 },
		target_type = { type = "hit", range = 10 },
	})
	assert_true(oor_hit.valid, "out of range hit permits explicit confirmation")
	assert_true(oor_hit.warning_text:find("%[OUT OF RANGE%]") ~= nil, "[OUT OF RANGE] tag on hit")

	-- Out of range bolt/beam -> stays valid for angle aiming (ToME4 parity) + [OUT OF RANGE] warning
	local oor_bolt = Mobile.evaluateTarget(player, level, {
		target = { x = 25, y = 10 },
		target_type = { type = "bolt", range = 10 },
	})
	assert_true(oor_bolt.valid, "out of range bolt stays valid for angle aiming")
	assert_true(oor_bolt.warning_text:find("%[OUT OF RANGE%]") ~= nil, "[OUT OF RANGE] tag on bolt")

	local oor_beam = Mobile.evaluateTarget(player, level, {
		target = { x = 25, y = 10 },
		target_type = { type = "beam", range = 10 },
	})
	assert_true(oor_beam.valid, "out of range beam stays valid for angle aiming")
	assert_true(oor_beam.warning_text:find("%[OUT OF RANGE%]") ~= nil, "[OUT OF RANGE] tag on beam")

	-- A known wall blocks the path without executing a skill callback.
	map.grid[12][10][MapMock.TERRAIN] = {block_move=true}
	local blk = Mobile.evaluateTarget(player, level, {
		target = { x = 14, y = 10, entity = enemy },
		target_type = { type = "bolt", range = 10 },
	})
	assert_true(blk.warning_text:find("%[BLOCKED%]") ~= nil, "[BLOCKED] tag")

	map.grid[12][10][MapMock.TERRAIN] = nil
	-- Directly targeted ally is counted once.
	local fr = Mobile.evaluateTarget(player, level, {
		target = { x = 12, y = 10, entity = ally },
		target_type = { type = "bolt", range = 10, talent = {tactical={attack=1}} },
	})
	assert_true(fr.warning_text:find("May affect allies: 1") ~= nil, "ally count")

	-- Include the player in the projected circle.
	local circle = core.fov.calc_circle
	core.fov.calc_circle = function(_,_,_,_,_,_,apply) apply(nil,10,10) end
	local sa = Mobile.evaluateTarget(player, level, {
		target = { x = 11, y = 10 },
		target_type = { type = "ball", range = 10, ball = 3, talent = {tactical={attackarea=1}} },
	})
	core.fov.calc_circle = circle
	assert_true(sa.warning_text:find("May hit self") ~= nil, "self warning")

	-- Directional cone with range=0, cone=4 stays valid when aiming past 0
	local cone = Mobile.evaluateTarget(player, level, {
		target = { x = 16, y = 10 },
		target_type = { type = "cone", range = 0, cone = 4 },
	})
	assert_true(cone.valid, "directional cone stays valid")
	package.loaded["engine.Target"] = inputTarget
	config.settings.locale = prev_locale
end)

test("Mobile targeting HUD: CAST triggers ACCEPT only when valid, Cancel triggers EXIT far from CAST, D-pad sends RUN_*", function()
	TouchManager:reset()
	local now = 2000
	TouchManager:setClock(function() return now end)
	local m = Mouse.new()
	m:setCurrent()
	local map = makeMap()
	local e1 = { uid = 1, __is_actor = true, x = 13, y = 10, name = "jelly A", life = 10, max_life = 10 }
	local e2 = { uid = 2, __is_actor = true, x = 16, y = 10, name = "jelly B", life = 10, max_life = 10 }
	local tkey = KeyBindMock.new()
	local nkey = KeyBindMock.new()
	local target_obj = {
		target = { x = -1, y = 10, entity = nil }, -- outside the map
		target_type = { type = "hit", range = 10, talent = { name = "Flame" } },
		setSpot = function(s, x, y) s.target.x, s.target.y = x, y end,
		setSpotInMotion = function(s) s.motion_count = (s.motion_count or 0) + 1 end,
	}
	_G.game = {
		w = mock_win_w, h = mock_win_h, dialogs = {},
		mouse = m, key = tkey, normal_key = nkey, targetmode_key = tkey, target = target_obj,
		player = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7, canSee = function() return true end, reactionToward = function() return -100 end },
		level = { map = map, entities = { [1] = e1, [2] = e2 } },
		tooltipHide = function() end,
	}
	local playmap_clicks = 0
	m:registerZone(0, 0, mock_win_w, mock_win_h, function(_, _, _, _, _, _, _, ev)
		if ev == "button" then playmap_clicks = playmap_clicks + 1 end
	end, nil, "playmap")

	local ui = Mobile.new()
	ui:activate()
	ui:display(1)

	local T = ui.layout.targeting
	assert_inside(T.bar, mock_safe, "target bar")
	assert_inside(T.cast_btn, mock_safe, "cast_btn")
	assert_inside(T.cancel_btn, mock_safe, "cancel_btn")
	assert_inside(T.prev_btn, mock_safe, "prev_btn")
	assert_inside(T.next_btn, mock_safe, "next_btn")
	assert_eq(T.br_next_btn, nil, "br_next_btn removed in 30c-2")
	assert_true(m:getZone("mobile_target_info") ~= nil, "info strip registers read-only inspect tap zone (Batch 68)")
	assert_true(T.cast_btn.h >= 26, "CAST height >= 26: " .. T.cast_btn.h)
	assert_true(T.cast_btn.y + T.cast_btn.h <= ui.layout.hotkeys.y, "Targeting bar sits strictly above hotkeys")
	assert_true(T.cancel_btn.x + T.cancel_btn.w < T.cast_btn.x, "Cancel is separated left of CAST")
	assert_true(m:getZone("mobile_prev_page") ~= nil, "hotbar pagination remains active during targeting (Batch 35)")

	-- Tap CAST while target is outside the map -> disabled (no ACCEPT)
	local cx, cy = T.cast_btn.x + T.cast_btn.w / 2, T.cast_btn.y + T.cast_btn.h / 2
	TouchManager:onTouch(m, 1, cx, cy, 0, 0, 1, false, false, 0, now)
	now = now + 40
	TouchManager:onTouch(m, 1, cx, cy, 0, 0, 0, true, false, 0, now)
	assert_eq(#tkey.triggered, 0, "CAST disabled for invalid target")

	-- Tap Next to cycle to e1, then e2, then < back to e1
	ui:cycleTarget(1)
	assert_eq(target_obj.target.entity, e1, "cycleTarget(1) picks closest e1")
	ui:cycleTarget(1)
	assert_eq(target_obj.target.entity, e2, "cycleTarget(1) advances to e2")
	ui:cycleTarget(-1)
	assert_eq(target_obj.target.entity, e1, "cycleTarget(-1) returns to e1")

	-- Tap D-pad right in targeting mode -> RUN_RIGHT on targetmode_key
	local dp = ui.layout.dpad
	now = now + 50
	TouchManager:onTouch(m, 2, dp.x + dp.w - 20, dp.y + dp.h / 2, 0, 0, 1, false, false, 0, now)
	now = now + 40
	TouchManager:onTouch(m, 2, dp.x + dp.w - 20, dp.y + dp.h / 2, 0, 0, 0, true, false, 0, now)
	assert_eq(tkey.triggered[1], "RUN_RIGHT", "D-pad tap sends RUN_RIGHT in targeting")

	-- Tap D-pad center in targeting mode -> no-op
	now = now + 50
	TouchManager:onTouch(m, 3, dp.x + dp.w / 2, dp.y + dp.h / 2, 0, 0, 1, false, false, 0, now)
	now = now + 40
	TouchManager:onTouch(m, 3, dp.x + dp.w / 2, dp.y + dp.h / 2, 0, 0, 0, true, false, 0, now)
	assert_eq(#tkey.triggered, 1, "D-pad center is no-op in targeting")

	-- Long-press D-pad in targeting mode -> no-op
	now = now + 50
	TouchManager:onTouch(m, 4, dp.x + 20, dp.y + dp.h / 2, 0, 0, 1, false, false, 0, now)
	now = now + 500
	TouchManager:update(now)
	TouchManager:onTouch(m, 4, dp.x + 20, dp.y + dp.h / 2, 0, 0, 0, true, false, 0, now)
	assert_eq(#tkey.triggered, 1, "D-pad long-press is no-op in targeting")

	-- Drag on playmap during targeting moves reticle with offset, never clicks
	now = now + 50
	TouchManager:onTouch(m, 5, 800, 450, 0, 0, 1, false, false, 0, now)
	now = now + 30
	TouchManager:onTouchMotion(m, 5, 864, 450, 64, 0, 1, 0, now)
	now = now + 30
	TouchManager:onTouch(m, 5, 864, 450, 0, 0, 0, true, false, 0, now)
	assert_eq(playmap_clicks, 0, "targeting drag never emits playmap click")
	assert_true((target_obj.motion_count or 0) > 0, "targeting drag updated reticle")

	-- Read the live reticle even if the cached HUD still describes a prior frame.
	local inspected
	ui.openInspectCard = function(_, _, _, x, y, opts) inspected = {x, y, opts.read_only and opts.target_details} end
	target_obj.target.x, target_obj.target.y = 22, 11
	local ir = T.info_rect
	local ix, iy = ir.x + ir.w/2, ir.y + ir.h/2
	TouchManager:onTouch(m, 8, ix, iy, 0, 0, 1, false, false, 0, now+10)
	TouchManager:onTouch(m, 8, ix, iy, 0, 0, 0, true, false, 0, now+30)
	assert_true(inspected and inspected[1] == 22 and inspected[2] == 11 and inspected[3])
	assert_eq(#tkey.triggered, 1)
	assert_eq(playmap_clicks, 0)

	-- Tap CAST beyond nominal hit range -> ACCEPT
	target_obj.target.x, target_obj.target.y, target_obj.target.entity = 25, 10, nil
	now = now + 50
	TouchManager:onTouch(m, 6, cx, cy, 0, 0, 1, false, false, 0, now)
	now = now + 40
	TouchManager:onTouch(m, 6, cx, cy, 0, 0, 0, true, false, 0, now)
	assert_eq(tkey.triggered[2], "ACCEPT", "CAST triggers ACCEPT on valid target")

	-- Tap Cancel -> EXIT
	local kx, ky = T.cancel_btn.x + T.cancel_btn.w / 2, T.cancel_btn.y + T.cancel_btn.h / 2
	now = now + 50
	TouchManager:onTouch(m, 7, kx, ky, 0, 0, 1, false, false, 0, now)
	now = now + 40
	TouchManager:onTouch(m, 7, kx, ky, 0, 0, 0, true, false, 0, now)
	assert_eq(tkey.triggered[3], "EXIT", "Cancel triggers EXIT")
end)

-- =========================================================================
-- 4. MobileInspectCard: diagonal docking & lightweight modal outside-tap
-- =========================================================================
test("MobileInspectCard docks opposite tap half and outside tap closes with 0 playmap clicks", function()
	TouchManager:reset()
	local now = 4000
	TouchManager:setClock(function() return now end)
	local base_m = Mouse.new()
	base_m:setCurrent()
	local playmap_clicks = 0
	base_m:registerZone(0, 0, mock_win_w, mock_win_h, function(_, _, _, _, _, _, _, ev)
		if ev == "button" then playmap_clicks = playmap_clicks + 1 end
	end, nil, "playmap")

	local map = makeMap()
	local jelly = { __is_actor = true, x = 7, y = 5, name = "blue jelly", life = 18, max_life = 18 }
	map.grid[7] = { [5] = { [MapMock.ACTOR] = jelly, [MapMock.TERRAIN] = { name = "grass" } } }

	local active_m = base_m
	_G.game = {
		w = mock_win_w, h = mock_win_h, dialogs = {},
		mouse = base_m, key = KeyBindMock.new(),
		player = { x = 6, y = 5, canSee = function() return true end, reactionToward = function() return -100 end },
		level = { map = map },
		tooltip = {
			getTooltipAtMap = function()
				return { tstring{ {"color", "BLUE"}, "blue jelly", {"color", "LAST"} }, tstring{ "grass" } }
			end,
		},
		tooltipHide = function() end,
		registerDialog = function(self, d)
			TouchManager:cancelAll("dialog_change")
			self.dialogs[#self.dialogs + 1] = d
			self.dialogs[d] = #self.dialogs
			if d.mouse then d.mouse:setCurrent() active_m = d.mouse end
		end,
		unregisterDialog = function(self, d)
			if not self.dialogs[d] then return end
			TouchManager:cancelAll("dialog_change")
			for i = #self.dialogs, 1, -1 do if self.dialogs[i] == d then table.remove(self.dialogs, i) end end
			self.dialogs[d] = nil
			active_m = (#self.dialogs > 0 and self.dialogs[#self.dialogs].mouse) or self.mouse
			active_m:setCurrent()
		end,
	}

	local ui = Mobile.new()
	ui:activate()
	ui:syncMobileZones(base_m, true)

	-- Long-press left half of map_rect on tile (5, 5) (x = 500 < mid, y = 350) -> docks on RIGHT
	TouchManager:onTouch(active_m, 1, 500, 350, 0, 0, 1, false, false, 0, now)
	now = now + 400
	TouchManager:update(now)
	TouchManager:onTouch(active_m, 1, 500, 350, 0, 0, 0, true, false, 0, now)
	assert_eq(#game.dialogs, 1, "inspect card opened on long press")
	local card_l = game.dialogs[1]
	assert_eq(card_l.dock_side, "right", "left-half long press docks right")
	assert_true(card_l.display_x >= mock_safe.x + mock_safe.w * 0.5, "card x in right half")
	assert_inside({ x = card_l.display_x, y = card_l.display_y, w = card_l.w, h = card_l.h }, mock_safe, "right-docked card")
	assert_true(card_l.textzone.text:find("blue jelly") ~= nil, "rich tooltip text populated")
	assert_eq(card_l.actions[1].id, "attack", "adjacent hostile gets Attack button")
	assert_eq(card_l.actions[2].id, "inspect", "visible actor gets Inspect button")

	-- Tap outside card (x = 200, y = 300) -> closes card, 0 playmap clicks
	now = now + 50
	TouchManager:onTouch(active_m, 2, 200, 300, 0, 0, 1, false, false, 0, now)
	now = now + 40
	TouchManager:onTouch(active_m, 2, 200, 300, 0, 0, 0, true, false, 0, now)
	assert_eq(#game.dialogs, 0, "outside tap dismissed card")
	assert_eq(playmap_clicks, 0, "0 playmap clicks on outside dismiss")

	-- Right-half tap (x = 1300 > mid) -> docks on LEFT
	local r = MobileInspectCard.computeCardRect(1300, 350, mock_safe)
	assert_eq(r.side, "left", "right-half tap docks left")
	assert_true(r.x + r.w <= mock_safe.x + mock_safe.w * 0.5, "card in left half")
	assert_inside(r, mock_safe, "left-docked card")

	-- Distant hostile gets Move/Attack
	game.player.x = 1
	local acts = MobileInspectCard.buildActions(7, 5, game.player, game.level)
	assert_eq(acts[1].id, "move_attack", "distant hostile gets Move/Attack")
end)

-- =========================================================================
-- 5. D-pad hold: outer -> RUN_* (no TAP on release), center -> no-op
-- =========================================================================
test("Mobile D-pad hold triggers RUN_* on outer cells and no-op on center without extra TAP", function()
	TouchManager:reset()
	local now = 6000
	TouchManager:setClock(function() return now end)
	local m = Mouse.new()
	m:setCurrent()
	_G.game = {
		w = mock_win_w, h = mock_win_h, dialogs = {},
		mouse = m, key = KeyBindMock.new(),
		player = { x = 10, y = 10, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = makeMap() },
	}
	local ui = Mobile.new()
	ui:activate()
	ui:syncMobileZones(m, true)
	local dp = ui.layout.dpad

	-- Hold UP cell
	TouchManager:onTouch(m, 1, dp.x + dp.w / 2, dp.y + 15, 0, 0, 1, false, false, 0, now)
	now = now + 400
	TouchManager:update(now)
	assert_eq(#game.key.triggered, 1, "RUN_UP fired at 380ms+")
	assert_eq(game.key.triggered[1], "RUN_UP", "action is RUN_UP")
	now = now + 100
	TouchManager:onTouch(m, 1, dp.x + dp.w / 2, dp.y + 15, 0, 0, 0, true, false, 0, now)
	assert_eq(#game.key.triggered, 1, "release does not emit extra TAP")

	-- Hold center cell -> no-op
	now = now + 50
	TouchManager:onTouch(m, 2, dp.x + dp.w / 2, dp.y + dp.h / 2, 0, 0, 1, false, false, 0, now)
	now = now + 500
	TouchManager:update(now)
	TouchManager:onTouch(m, 2, dp.x + dp.w / 2, dp.y + dp.h / 2, 0, 0, 0, true, false, 0, now)
	assert_eq(#game.key.triggered, 1, "center hold emits nothing")
end)

-- =========================================================================
-- 6. Map drag pan, zoom scaling, and Recenter pill
-- =========================================================================
test("PlayerMouse:mouseScrollMap respects map.zoom and Mobile drag shows/hides Recenter pill", function()
	TouchManager:reset()
	local now = 8000
	TouchManager:setClock(function() return now end)

	local map = makeMap({ w = 80, h = 80, tile_w = 64, tile_h = 64, zoom = 0.5, mx = 30, my = 34, mwidth = 20, mheight = 12 })
	PlayerMouse:resetMouseScrollMap()
	-- At zoom=0.5, tile size is 32px. Dragging -96px in x should advance mx by +3 in one call.
	PlayerMouse:mouseScrollMap(map, -96, 0)
	assert_eq(map.mx, 33, "mouseScrollMap scaled by zoom=0.5 (+3 tiles)")
	PlayerMouse:mouseScrollMap(map, 16, 0) -- half tile, shouldn't move yet
	assert_eq(map.mx, 33, "sub-tile remainder held")
	PlayerMouse:mouseScrollMap(map, 16, 0) -- now 32px total -> -1
	assert_eq(map.mx, 32, "sub-tile remainder accumulated")

	-- Integrate with Mobile playmap drag
	map.zoom = 1
	map.mx, map.my = 30, 34 -- centered on player (40, 40) with mwidth=20, mheight=12
	local m = Mouse.new()
	m:setCurrent()
	local playmap_clicks = 0
	m:registerZone(0, 0, mock_win_w, mock_win_h, function(_, _, _, _, _, _, _, ev)
		if ev == "button" then playmap_clicks = playmap_clicks + 1 end
	end, nil, "playmap")
	local player = setmetatable({ x = 40, y = 40, hotkey_page = 1, nb_hotkey_pages = 7 }, { __index = PlayerMouse })
	_G.game = {
		w = mock_win_w, h = mock_win_h, dialogs = {},
		mouse = m, key = KeyBindMock.new(),
		player = player, level = { map = map },
		tooltipHide = function() end,
	}
	local ui = Mobile.new()
	ui:activate()
	ui:display(1)
	assert_false(ui._map_panned, "initially not panned")

	-- Drag finger left by 200px (~3 tiles)
	TouchManager:onTouch(m, 1, 900, 400, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m, 1, 700, 400, -200, 0, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m, 1, 700, 400, 0, 0, 0, true, false, 0, now)
	assert_eq(playmap_clicks, 0, "map drag never emits playmap click on lift")
	assert_eq(map.mx, 33, "map panned right by 3 tiles")
	assert_true(ui._map_panned, "map marked as panned")

	ui:display(1)
	local rz = m:getZone("mobile_pill_recenter")
	assert_true(rz ~= nil, "Recenter pill registered when panned > 1 tile")

	-- Tap Recenter pill
	local rx, ry = (rz.x1 + rz.x2) / 2, (rz.y1 + rz.y2) / 2
	now = now + 50
	TouchManager:onTouch(m, 2, rx, ry, 0, 0, 1, false, false, 0, now)
	now = now + 30
	TouchManager:onTouch(m, 2, rx, ry, 0, 0, 0, true, false, 0, now)
	assert_false(ui._map_panned, "Recenter cleared _map_panned")
	assert_eq(map.mx, 30, "map recentered on player x")
	assert_eq(map.my, 34, "map recentered on player y")
	ui:display(1)
	assert_eq(m:getZone("mobile_pill_recenter"), nil, "Recenter pill hidden after recenter")
end)

-- =========================================================================
-- 7. Off-screen discovered enemy edge indicators clamped inside safe_area
-- =========================================================================
test("Mobile.computeOffscreenIndicators filters visibility and clamps strictly inside safe_area", function()
	local map = makeMap({ w = 100, h = 100, tile_w = 64, tile_h = 64, zoom = 1, mx = 20, my = 20, mwidth = 20, mheight = 12 })
	local player = {
		x = 30, y = 26,
		canSee = function(_, e) return not e.invisible end,
		reactionToward = function(_, e) return e.hostile and -100 or 100 end,
	}
	local entities = {
		{ __is_actor = true, x = 31, y = 26, hostile = true }, -- on-screen (ignored)
		{ __is_actor = true, x = 5, y = 26, hostile = true },  -- off-screen left
		{ __is_actor = true, x = 70, y = 26, hostile = true }, -- off-screen right
		{ __is_actor = true, x = 30, y = 5, hostile = true },  -- off-screen top
		{ __is_actor = true, x = 30, y = 60, hostile = true }, -- off-screen bottom
		{ __is_actor = true, x = 5, y = 5, hostile = true, dead = true }, -- dead (ignored)
		{ __is_actor = true, x = 5, y = 5, hostile = true, invisible = true }, -- unseen (ignored)
		{ __is_actor = true, x = 5, y = 5, hostile = false }, -- friendly (ignored)
	}
	local inds = Mobile.computeOffscreenIndicators(player, { map = map, entities = entities }, mock_safe)
	assert_eq(#inds, 4, "exactly 4 off-screen visible hostile indicators")
	for i = 1, #inds do
		assert_inside(inds[i], mock_safe, "indicator " .. i)
		assert_true(inds[i].glyph ~= nil and inds[i].fallback ~= nil, "indicator has glyph & fallback")
	end
end)

-- =========================================================================
-- 8. Review regressions: M2 (HUD capability gate), M1 (keyboard accept guard),
--    M3 (fog-of-war leak), N99 (desktop mouseScrollMap), N100 (UTF-8 title)
-- =========================================================================
test("M2: mobile with Minimalist/Classic UISet (no CAST support) retains map click confirm", function()
	assert_eq(Mobile.supports_mobile_target_confirmation, true, "Mobile declares supports_mobile_target_confirmation")
	local g = makeTargetingHost(true, { _NAME = "mod.class.uiset.Minimalist" })
	g.target.target.entity = nil
	g.target.target.x, g.target.target.y = 12, 10
	local co_res = nil
	local co = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co))
	assert_eq(coroutine.status(co), "suspended", "targeting entered")
	-- Single left-click confirms on Minimalist/Classic even when isMobileUI() == true
	g:targetMouse("left", 14 * 64 + 10, 10 * 64 + 10, nil, nil, "button")
	assert_eq(coroutine.status(co), "dead", "Minimalist/Classic left-click still confirms on mobile")
	assert_eq(co_res[1], 14)

	-- Right-click still cancels when no CAST support
	local co2 = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co2))
	g:targetMouse("right", 14 * 64 + 10, 10 * 64 + 10, nil, nil, "button")
	assert_eq(coroutine.status(co2), "dead", "Minimalist/Classic right-click still cancels on mobile")
	assert_eq(co_res[1], nil)
end)

test("M1: keyboard confirms (_SPACE, Ctrl+Enter, TACTICAL_DISPLAY, ACCEPT) obey canConfirmMobileTarget", function()
	local g = makeTargetingHost(true)
	local real_ui = Mobile.new()
	g.uiset = real_ui
	g.target.target.entity = nil
	g.target.target.x, g.target.target.y = 11, 10 -- inside the minimum range
	local co_res = nil
	local co = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "hit", range = 10, min_range = 2, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co))
	assert_true(real_ui:canConfirmMobileTarget(), "minimum range is advisory")
	assert_true(Mobile.evaluateTarget(g.player, g.level, g.target).warning_text, "minimum range warning")
	g.target.target.x = -1
	assert_false(real_ui:canConfirmMobileTarget(), "out of bounds")

	-- All keyboard confirm bindings must reject invalid target
	g.targetmode_key:triggerCommand("_SPACE")
	g.targetmode_key:triggerCommand("_SPACE+ctrl")
	g.targetmode_key:triggerCommand("_RETURN+ctrl")
	g.targetmode_key:triggerCommand("_KP_ENTER+ctrl")
	g.targetmode_key:triggerVirtual("TACTICAL_DISPLAY")
	g.targetmode_key:triggerVirtual("ACCEPT")
	assert_eq(coroutine.status(co), "suspended", "no keyboard confirm resumes coroutine for invalid target")
	assert_true(g.key == g.targetmode_key, "still in targeting mode")

	-- Move into valid range -> _SPACE confirms
	g.target.target.x, g.target.target.y = 14, 10
	assert_true(real_ui:canConfirmMobileTarget(), "canConfirmMobileTarget true for in-range")
	g.targetmode_key:triggerCommand("_SPACE")
	assert_eq(coroutine.status(co), "dead", "_SPACE confirms valid target")
	assert_eq(co_res[1], 14)

	-- A plain hit request can be explicitly accepted beyond its nominal range.
	local hit = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "hit", range = 10 }) }
	end)
	assert_true(coroutine.resume(hit))
	g.target.target.x, g.target.target.y = 25, 10
	g.targetmode_key:triggerVirtual("ACCEPT")
	assert_eq(coroutine.status(hit), "dead", "ACCEPT resumes a distant hit request")
	assert_eq(co_res[1], 25)

	-- Ctrl+Enter also confirms valid target
	local co2 = coroutine.create(function()
		co_res = { g:targetGetForPlayer({ type = "bolt", range = 10, no_start_scan = true }) }
	end)
	assert_true(coroutine.resume(co2))
	g.target.target.x, g.target.target.y = 13, 10
	g.targetmode_key:triggerCommand("_RETURN+ctrl")
	assert_eq(coroutine.status(co2), "dead", "Ctrl+Enter confirms valid target")
	assert_eq(co_res[1], 13)
end)

test("M3: evaluateTarget does not leak actor name, HP, or faction when map.seens is false", function()
	local map = makeMap({
		seens = function() return false end,
		remembers = function(x, y) return x == 14 and y == 10 end,
	})
	local hidden_enemy = { x = 14, y = 10, name = "secret orc", life = 42, max_life = 100, hostile = true }
	local hidden_ally = { x = 15, y = 10, name = "secret escort", life = 50, max_life = 50, hostile = false }
	map.grid[14] = { [10] = { [MapMock.ACTOR] = hidden_enemy, [MapMock.TERRAIN] = { name = "grass" } } }
	map.grid[15] = { [10] = { [MapMock.ACTOR] = hidden_ally } }
	local player = {
		x = 10, y = 10,
		canSee = function() return true end, -- Actor:canSee does not check LOS
		reactionToward = function(_, a) return a.hostile and -100 or 100 end,
	}
	local level = { map = map }

	-- Remembered tile with unseen enemy (both via t.entity and map lookup)
	local info = Mobile.evaluateTarget(player, level, {
		target = { x = 14, y = 10, entity = hidden_enemy },
		target_type = { type = "bolt", range = 10 },
	})
	assert_eq(info.entity, nil, "unseen remembered enemy entity suppressed")
	assert_eq(info.target_name, "grass", "falls back to remembered terrain name")
	assert_eq(info.summary:find("secret orc"), nil, "enemy name not leaked")
	assert_eq(info.summary:find("HP"), nil, "enemy HP not leaked")

	-- Unremembered unseen tile with friendly actor -> no name, HP, or [FRIENDLY!] leak
	local info2 = Mobile.evaluateTarget(player, level, {
		target = { x = 15, y = 10, entity = hidden_ally },
		target_type = { type = "bolt", range = 10 },
	})
	assert_eq(info2.entity, nil, "unseen ally entity suppressed")
	assert_eq(info2.target_name, "(15, 10)", "unremembered tile shows coords")
	assert_eq(info2.summary:find("secret escort"), nil, "ally name not leaked")
	assert_true(info2.valid, "bolt aiming into fog stays valid")
	assert_eq(info2.visibility_text, "[OUT OF SIGHT]", "unseen bolt has only the fog label")
	assert_true(Mobile.formatTargetingBannerText(info2, 280):find(info2.visibility_text, 1, true),
		"unseen bolt shows visibility information even in a narrow banner")
	assert_eq(info2.warning_text, nil, "unseen ally must not change safety warnings")
	assert_eq(info2.visibility_text:find("FRIENDLY", 1, true), nil, "no ally disclosure in visibility text")

	-- N101 (1): target.entity == nil looks up map(tx, ty, Map.ACTOR) only when tile is seen
	local info3_unseen = Mobile.evaluateTarget(player, level, {
		target = { x = 14, y = 10, entity = nil },
		target_type = { type = "bolt", range = 10 },
	})
	assert_eq(info3_unseen.entity, nil, "N101: map lookup suppressed when unseen")
	assert_eq(info3_unseen.summary:find("secret orc"), nil, "N101: map lookup does not leak unseen actor name")

	map.seens_fn = function(x, y) return x == 14 and y == 10 end
	local info3_seen = Mobile.evaluateTarget(player, level, {
		target = { x = 14, y = 10, entity = nil },
		target_type = { type = "bolt", range = 10 },
	})
	assert_eq(info3_seen.entity, hidden_enemy, "N101: map lookup returns actor when tile is seen")

	-- N101 (2): target tile seen, but entity's own coordinates unseen -> suppress name/HP/faction warning
	map.seens_fn = function(x, y) return x == 16 and y == 10 end
	local stale_ally = { x = 22, y = 10, name = "off-los escort", life = 33, max_life = 60, hostile = false }
	local info4 = Mobile.evaluateTarget(player, level, {
		target = { x = 16, y = 10, entity = stale_ally },
		target_type = { type = "bolt", range = 10 },
	})
	assert_eq(info4.entity, nil, "N101: stale entity on unseen coord suppressed")
	assert_eq(info4.summary:find("off%-los escort"), nil, "N101: stale entity name not leaked")
	assert_eq(info4.summary:find("HP"), nil, "N101: stale entity HP not leaked")
	assert_eq(info4.warning_text, nil, "N101: stale entity faction warning not leaked")
end)

test("N99: PlayerMouse:mouseScrollMap keeps desktop path unchanged when isMobileUI is false", function()
	local map = makeMap({ w = 40, h = 40, tile_w = 64, tile_h = 64, zoom = 0.5, mx = 10, my = 10, mwidth = 20, mheight = 12 })
	mock_mobile = false
	config.settings.mobile_ui = false
	PlayerMouse:resetMouseScrollMap()
	-- Desktop ignores map.zoom and steps at most 1 tile per call (-192px with tile_w=64 -> +1)
	PlayerMouse:mouseScrollMap(map, -192, 0)
	assert_eq(map.mx, 11, "desktop mouseScrollMap steps 1 tile per call ignoring zoom")

	-- Restore mobile and verify zoom + multi-tile + clamping
	mock_mobile = true
	config.settings.mobile_ui = true
	PlayerMouse:resetMouseScrollMap()
	map.mx = 10
	PlayerMouse:mouseScrollMap(map, -96, 0)
	assert_eq(map.mx, 13, "mobile mouseScrollMap scales by zoom=0.5 and steps multiple tiles")
	PlayerMouse:mouseScrollMap(map, 5000, 0)
	assert_eq(map.mx, 0, "mobile mouseScrollMap clamps to map bounds")
end)

test("N100: MobileInspectCard.truncateUtf8 preserves UTF-8 codepoint boundaries", function()
	local function is_valid_utf8(s)
		local i, n = 1, #s
		while i <= n do
			local b = s:byte(i)
			if b < 0x80 then i = i + 1
			elseif b >= 0xC2 and b <= 0xDF then
				if i + 1 > n or s:byte(i+1) < 0x80 or s:byte(i+1) > 0xBF then return false end
				i = i + 2
			elseif b >= 0xE0 and b <= 0xEF then
				if i + 2 > n or s:byte(i+1) < 0x80 or s:byte(i+1) > 0xBF or s:byte(i+2) < 0x80 or s:byte(i+2) > 0xBF then return false end
				i = i + 3
			elseif b >= 0xF0 and b <= 0xF4 then
				if i + 3 > n or s:byte(i+1) < 0x80 or s:byte(i+1) > 0xBF or s:byte(i+2) < 0x80 or s:byte(i+2) > 0xBF or s:byte(i+3) < 0x80 or s:byte(i+3) > 0xBF then return false end
				i = i + 4
			else
				return false
			end
		end
		return true
	end

	assert_eq(MobileInspectCard.truncateUtf8("blue jelly", 21, 42), "blue jelly", "short ASCII unchanged")
	assert_eq(MobileInspectCard.truncateUtf8("123456789012345678901", 21, 42), "123456789012345678901", "exact 21 ASCII unchanged")
	assert_eq(MobileInspectCard.truncateUtf8("1234567890123456789012", 21, 42), "123456789012345678901...", "22 ASCII truncated with ...")

	local cn = "远古森林里的超级无敌大蓝色果冻史莱姆王" -- 18 CJK chars (54 bytes)
	local t_cn = MobileInspectCard.truncateUtf8(cn, 21, 42)
	assert_true(t_cn:sub(-3) == "...", "Chinese truncated ends with ...")
	assert_true(is_valid_utf8(t_cn), "Chinese truncated is valid UTF-8")
	assert_true(#t_cn - 3 <= 42, "Chinese prefix within max_bytes: " .. (#t_cn - 3))

	local mixed = "Elite精英Boss蓝色果冻史莱姆Lv99ExtraLongTitle"
	local t_mix = MobileInspectCard.truncateUtf8(mixed, 21, 42)
	assert_true(t_mix:sub(-3) == "...", "mixed truncated ends with ...")
	assert_true(is_valid_utf8(t_mix), "mixed truncated is valid UTF-8")
end)

print(string.format("\nBatch 29b tests: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
