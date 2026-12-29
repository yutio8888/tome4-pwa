-- Pure LuaJIT unit tests for Batch 29c (Map:setZoom / setZoomAbsolute / setViewPort,
-- discrete integer-pixel zoom steps, pinch anchoring & threshold/reset, [-] / [+] buttons,
-- Target.lua instance zoom lookup, level-change persistence, PC isolation, and M3 invariant).
-- Run with: /usr/bin/luajit tests/mobile_ui_29c_test.lua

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

local function assert_near(actual, expected, eps, msg)
	eps = eps or 1e-6
	if type(actual) ~= "number" or math.abs(actual - expected) > eps then
		error(string.format("%s: expected ~%s, got %s", msg or "assert_near", tostring(expected), tostring(actual)), 2)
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
	assert_true(rect.x >= safe.x, label .. ".x < safe.x")
	assert_true(rect.y >= safe.y, label .. ".y < safe.y")
	assert_true(rect.x + rect.w <= safe.x + safe.w, label .. " right > safe right")
	assert_true(rect.y + rect.h <= safe.y + safe.h, label .. " bottom > safe bottom")
end

local function assert_no_overlap(a, b, label)
	local sep = (a.x + a.w <= b.x) or (b.x + b.w <= a.x) or (a.y + a.h <= b.y) or (b.y + b.h <= a.y)
	assert_true(sep, label .. " overlap detected")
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

package.loaded["engine.Entity"] = { invalidateAllMO = function() end }
package.loaded["engine.Tiles"] = { new = function() return {} end }
package.loaded["engine.Particles"] = { new = function() return {} end }
package.loaded["engine.Faction"] = {}
package.loaded["engine.DamageType"] = { get = function() return { projector = function() end } end }
package.loaded["engine.Astar"] = { new = function() return { calc = function() return nil end } end }
package.loaded["engine.DirectPath"] = { new = function() return { calc = function() return nil end } end }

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

local function makeCMapMock(w, h, mx, my, mw, mh, tw, th)
	local cm = {
		w = w, h = h, mx = mx, my = my, mwidth = mw, mheight = mh, tile_w = tw, tile_h = th,
		zoom_calls = {}, scroll_calls = {}, grid_lines_calls = 0,
	}
	function cm:setZoom(ntw, nth, nmw, nmh)
		self.tile_w, self.tile_h, self.mwidth, self.mheight = ntw, nth, nmw, nmh
		self.zoom_calls[#self.zoom_calls + 1] = { tw = ntw, th = nth, mw = nmw, mh = nmh }
	end
	function cm:setScroll(nx, ny, smooth)
		self.mx, self.my = nx, ny
		self.scroll_calls[#self.scroll_calls + 1] = { mx = nx, my = ny, smooth = smooth }
	end
	function cm:getScroll() return self.scroll_px or 0, self.scroll_py or 0 end
	function cm:setObscure() end
	function cm:setShown() end
	function cm:setupGridLines() self.grid_lines_calls = self.grid_lines_calls + 1 end
	function cm:setDefaultShader() end
	function cm:zCallback() end
	function cm:setSeen() end
	function cm:setRemember() end
	function cm:setLite() end
	function cm:setGrid() end
	function cm:setupMiniMapGridSize() end
	return cm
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
		glMatrix = function() end,
		glTranslate = function() end,
		glRotate = function() end,
		glScale = function() end,
		setMouseDrag = function() end,
	},
	map = {
		newMap = function(w, h, mx, my, mw, mh, tw, th)
			return makeCMapMock(w, h, mx, my, mw, mh, tw, th)
		end,
	},
	fov = {
		newCache = function() return {} end,
		distance = function(x1, y1, x2, y2) return math.sqrt((x1 - x2)^2 + (y1 - y2)^2) end,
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

local Map = require "engine.Map"
Map:setViewPort(0, 0, mock_win_w, mock_win_h, 64, 64, nil, 22, false)

local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new() return setmetatable({ virtuals = {}, triggered = {} }, KeyBindMock) end
function KeyBindMock:setCurrent() end
function KeyBindMock:addBind(n, fn) self.virtuals[n] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:triggerVirtual(n) self.triggered[#self.triggered + 1] = n end
package.loaded["engine.KeyBind"] = KeyBindMock
_G.engine.KeyBind = KeyBindMock

local Mouse = require "engine.Mouse"
local TouchManager = require "engine.TouchManager"
local Base = require "engine.ui.Base"
Base.sound = function() end
Base.ui_conf = { dark = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 } }
Base.font = make_font(22, 10)
Base.font_h = 22
Base.font_bold = make_font(24, 11)
Base.font_bold_h = 24
Base.font_mono = make_font(22, 12)
Base.font_mono_w = 12
Base.font_mono_h = 22

package.loaded["engine.HotkeysIconsDisplay"] = {
	new = function(actor, x, y, w, h, bg, fn, fs, iw, ih)
		return {
			actor = actor, display_x = x, display_y = y, w = w, h = h, icon_w = iw, icon_h = ih,
			orient = "down", mobile_slot_offset = 0,
			enableShadow = function() end,
			resize = function(s, rx, ry, rw, rh) s.display_x, s.display_y, s.w, s.h = rx, ry, rw, rh end,
			onMouse = function() end,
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
function MinimalistBase:displayHotkeys() end
function MinimalistBase:display() self:displayHotkeys(1, 0, 0) end
function MinimalistBase:setupMouse() end
function MinimalistBase:setupMinimap(level)
	if level and level.map and level.map._map and level.map._map.setupMiniMapGridSize then
		level.map._map:setupMiniMapGridSize(3)
	end
end
MinimalistBase._NAME = "mod.class.uiset.Minimalist"
MinimalistBase.isClassName = function(_, n) return n == "mod.class.uiset.Minimalist" end
package.loaded["mod.class.uiset.Minimalist"] = MinimalistBase

local Mobile = require "mod.class.uiset.Mobile"

local function makeRealMap(w, h, mx, my)
	Map:setViewPort(0, 0, mock_win_w, mock_win_h, 64, 64, nil, 22, false)
	local m = setmetatable({
		w = w or 120, h = h or 120,
		mx = mx or 40, my = my or 40,
		map = {},
		seens = setmetatable({}, { __call = function() return true end }),
		remembers = setmetatable({}, { __call = function() return true end }),
		lites = setmetatable({}, { __call = function() return true end }),
		changed = false,
		finished = true,
		path_strings = {},
		path_strings_computed = {},
		particles = {},
		particles_todel = {},
		emotes = {},
		effects = {},
	}, { __index = Map, __call = Map.call })
	m._map = makeCMapMock(m.w, m.h, m.mx, m.my, Map.viewport.mwidth, Map.viewport.mheight, Map.tile_w, Map.tile_h)
	return m
end

-- =========================================================================
-- 1. Map:setZoom & setZoomAbsolute write instance field only, clamp, no _M pollution
-- =========================================================================
test("Map:setZoom and setZoomAbsolute clamp zoom and do not pollute Map._M.zoom", function()
	local m1 = makeRealMap()
	local m2 = makeRealMap()
	assert_eq(Map.zoom, 1, "Map.zoom starts at 1")

	local z_lo = m1:setZoomAbsolute(0.01)
	assert_near(z_lo, 0.1, 1e-6, "clamped to min 0.1")
	assert_near(m1.zoom, 0.1, 1e-6, "m1.zoom updated")
	assert_eq(Map.zoom, 1, "Map.zoom unpolluted after setZoomAbsolute")
	assert_eq(m2.zoom, 1, "m2.zoom unaffected by m1")

	local z_hi = m1:setZoomAbsolute(99)
	assert_near(z_hi, 4.0, 1e-6, "clamped to max 4.0")

	m1:setZoomAbsolute(1.0)
	m1:setZoom(-0.25)
	assert_near(m1.zoom, 0.75, 1e-6, "incremental setZoom works on instance")
	assert_eq(Map.zoom, 1, "Map.zoom unpolluted after incremental setZoom")
	assert_eq(m1._map.tile_w, 48, "C map tile_w synced to 48")
	assert_eq(m1._map.tile_h, 48, "C map tile_h synced to 48")
	assert_eq(m1.viewport.mwidth, math.floor(mock_win_w / 48), "viewport.mwidth updated")
	assert_eq(Map.viewport.mwidth, math.floor(mock_win_w / 64), "Map.viewport.mwidth unpolluted")
	assert_true(m1._map.grid_lines_calls >= 1, "regenGridLines invoked after setZoom")
end)

-- =========================================================================
-- 2. Map:setViewPort preserves existing instance self.zoom
-- =========================================================================
test("Map:setViewPort preserves instance self.zoom while class reset stays 1", function()
	local m = makeRealMap()
	m:setZoomAbsolute(0.75)
	m:setViewPort(0, 0, 1200, 600, 64, 64, nil, 22, false)
	assert_near(m.zoom, 0.75, 1e-6, "instance zoom preserved across setViewPort")
	assert_eq(m.viewport.mwidth, math.floor(1200 / 48), "mwidth uses preserved zoom")
	assert_eq(m.viewport.mheight, math.floor(600 / 48), "mheight uses preserved zoom")

	-- Class-level setViewPort without preserve_zoom resets to 1
	Map.zoom = 1.5
	Map:setViewPort(0, 0, mock_win_w, mock_win_h, 64, 64, nil, 22, false)
	assert_eq(Map.zoom, 1, "class setViewPort resets Map.zoom to 1")
end)

-- =========================================================================
-- 3. Map:setZoomAbsolute keeps anchored tile pinned under pinch midpoint
-- =========================================================================
test("Map:setZoomAbsolute keeps tile under (anchor_x, anchor_y) pinned", function()
	local m = makeRealMap(200, 200, 60, 50)
	local anchors = {
		{ 320, 200 },
		{ 900, 410 },
		{ 1400, 600 },
		{ 128, 64 },
	}
	for _, a in ipairs(anchors) do
		m.mx, m.my = 60, 50
		m:setZoomAbsolute(1.0)
		local before_x, before_y = m:getMouseTile(a[1], a[2])
		for _, z in ipairs({ 0.75, 0.625, 1.25, 1.5, 1.0 }) do
			m:setZoomAbsolute(z, a[1], a[2])
			local after_x, after_y = m:getMouseTile(a[1], a[2])
			assert_eq(after_x, before_x, string.format("anchor (%d,%d) z=%s tx pinned", a[1], a[2], z))
			assert_eq(after_y, before_y, string.format("anchor (%d,%d) z=%s ty pinned", a[1], a[2], z))
		end
	end
end)

-- =========================================================================
-- 4. Map:makeCMap honors instance zoom and getScreenUpperCorner does not double-scale scroll
-- =========================================================================
test("Map:makeCMap honors instance zoom and getScreenUpperCorner matches zoomed scroll", function()
	local m = makeRealMap(100, 100, 20, 20)
	m:setZoomAbsolute(0.75)
	m:makeCMap()
	assert_eq(m._map.tile_w, 48, "makeCMap passes zoomed tile_w=48")
	assert_eq(m._map.tile_h, 48, "makeCMap passes zoomed tile_h=48")

	m._map.scroll_px = 12
	m._map.scroll_py = -8
	local ux, uy = m:getScreenUpperCorner()
	assert_eq(ux, -20 * 48 + 12, "getScreenUpperCorner x uses scroll px directly")
	assert_eq(uy, -20 * 48 - 8, "getScreenUpperCorner y uses scroll py directly")
end)

-- =========================================================================
-- 5. Mobile discrete zoom steps, layout bounds, [-] / [+] buttons, and M3 invariant
-- =========================================================================
test("Mobile zoom steps, removed zoom controls and stepping, zero resizeMapViewport in display", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	config.settings.mobile_map_zoom = nil
	TouchManager:reset()
	local now = 1000
	TouchManager:setClock(function() return now end)

	local steps64 = Mobile.getZoomSteps(64, 64)
	assert_eq(#steps64, 5, "5 integer-pixel steps for 64x64")
	assert_near(steps64[1], 0.625)
	assert_near(steps64[2], 0.75)
	assert_near(steps64[3], 1.0)
	assert_near(steps64[4], 1.25)
	assert_near(steps64[5], 1.5)

	local steps17 = Mobile.getZoomSteps(17, 17)
	assert_eq(#steps17, 1, "odd tile size falls back to {1.0}")
	assert_near(steps17[1], 1.0)

	local map = makeRealMap(120, 120, 40, 40)
	local m = Mouse.new()
	m:setCurrent()
	m:registerZone(0, 0, mock_win_w, mock_win_h, function() end, nil, "playmap")

	local resize_in_display = 0
	local ui
	_G.game = {
		w = mock_win_w, h = mock_win_h, inited = true, dialogs = {},
		mouse = m, key = KeyBindMock.new(),
		player = { x = 50, y = 50, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = map },
		resizeMapViewport = function()
			if ui and ui._in_display then resize_in_display = resize_in_display + 1 end
		end,
	}

	ui = Mobile.new()
	ui:activate()
	ui:display(1)

	local L = ui.layout
	assert_eq(L.zoom_out_btn, nil)
	assert_eq(L.zoom_in_btn, nil)
	assert_eq(m:getZone("mobile_zoom_in"), nil)
	assert_eq(m:getZone("mobile_zoom_out"), nil)
	assert_no_overlap(L.tl_rect, L.tr_rect, "tl vs tr")

	-- 1.0 -> 0.75 -> 0.625 -> clamp 0.625
	ui:stepMapZoom(-1)
	assert_near(map.zoom, 0.75, 1e-6, "step down -> 0.75")
	assert_near(config.settings.mobile_map_zoom, 0.75, 1e-6, "mobile_map_zoom persisted")
	ui:stepMapZoom(-1)
	assert_near(map.zoom, 0.625, 1e-6, "step down -> 0.625")
	ui:stepMapZoom(-1)
	assert_near(map.zoom, 0.625, 1e-6, "step down clamped at 0.625")

	-- 0.625 -> 0.75 -> 1.0 -> 1.25 -> 1.5 -> clamp 1.5
	ui:stepMapZoom(1)
	assert_near(map.zoom, 0.75, 1e-6)
	ui:stepMapZoom(1)
	assert_near(map.zoom, 1.0, 1e-6)
	ui:stepMapZoom(1)
	assert_near(map.zoom, 1.25, 1e-6)
	ui:stepMapZoom(1)
	assert_near(map.zoom, 1.5, 1e-6)
	ui:stepMapZoom(1)
	assert_near(map.zoom, 1.5, 1e-6, "step up clamped at 1.5")

	ui:display(1)
	assert_eq(resize_in_display, 0, "M3: resizeMapViewport never called inside display()")
end)

-- =========================================================================
-- 6. Pinch accumulation threshold, reset between gestures, anchoring, no TAP
-- =========================================================================
test("Playmap pinch accumulates to dp(32), resets between gestures, anchors tile, emits 0 taps", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	config.settings.mobile_map_zoom = nil
	TouchManager:reset()
	local now = 5000
	TouchManager:setClock(function() return now end)

	local map = makeRealMap(150, 150, 50, 50)
	local m = Mouse.new()
	m:setCurrent()
	local playmap_clicks = 0
	m:registerZone(0, 0, mock_win_w, mock_win_h, function(_, _, _, _, _, _, _, ev)
		if ev == "button" then playmap_clicks = playmap_clicks + 1 end
	end, nil, "playmap")

	_G.game = {
		w = mock_win_w, h = mock_win_h, inited = true, dialogs = {},
		mouse = m, key = KeyBindMock.new(),
		player = { x = 60, y = 55, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = map },
	}
	local ui = Mobile.new()
	ui:activate()
	ui:syncMobileZones(m, true)

	local pz = m:getZone("playmap")
	assert_true(pz.pinchable, "playmap zone is pinchable")
	local thresh = util.dp(32)
	local half = math.floor(thresh * 0.6)

	-- Pinch 1: sub-threshold spread -> no zoom
	TouchManager:onTouch(m, 10, 700, 350, 0, 0, 1, false, false, 0, now)
	now = now + 10
	TouchManager:onTouch(m, 11, 900, 350, 0, 0, 1, false, false, 0, now)
	assert_true(TouchManager:isPinching(), "entered PINCH")
	TouchManager:onTouchGesture(m, 2, 800, 350, 0, half)
	assert_near(map.zoom, 1.0, 1e-6, "sub-threshold pinch does not zoom")
	now = now + 20
	TouchManager:onTouch(m, 10, 680, 350, 0, 0, 0, true, false, 0, now)
	TouchManager:onTouch(m, 11, 920, 350, 0, 0, 0, true, false, 0, now)
	assert_false(TouchManager:isPinching(), "exited PINCH after both fingers up")
	assert_eq(playmap_clicks, 0, "0 taps after pinch lift")

	-- Pinch 2: accumulator reset -> another half does NOT cross threshold, second half DOES
	local anchor_x, anchor_y = 1050, 420
	local tx_before, ty_before = map:getMouseTile(anchor_x, anchor_y)
	now = now + 50
	TouchManager:onTouch(m, 12, 950, 420, 0, 0, 1, false, false, 0, now)
	TouchManager:onTouch(m, 13, 1150, 420, 0, 0, 1, false, false, 0, now)
	TouchManager:onTouchGesture(m, 2, anchor_x, anchor_y, 0, -half)
	assert_near(map.zoom, 1.0, 1e-6, "accumulator reset between pinches")
	TouchManager:onTouchGesture(m, 2, anchor_x, anchor_y, 0, -half)
	assert_near(map.zoom, 0.75, 1e-6, "crossing -threshold zooms out to 0.75")
	local tx_after, ty_after = map:getMouseTile(anchor_x, anchor_y)
	assert_eq(tx_after, tx_before, "pinch anchor tx preserved")
	assert_eq(ty_after, ty_before, "pinch anchor ty preserved")
	TouchManager:onTouch(m, 12, 980, 420, 0, 0, 0, true, false, 0, now)
	TouchManager:onTouch(m, 13, 1120, 420, 0, 0, 0, true, false, 0, now)
	assert_eq(playmap_clicks, 0, "still 0 taps after second pinch")
end)

-- =========================================================================
-- 7. Level change restores mobile_zoom; PC mode ignores mobile zoom paths
-- =========================================================================
test("Level change via setupMinimap restores mobile_zoom; PC mode is unaffected", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	config.settings.mobile_map_zoom = nil
	local m1 = makeRealMap(100, 100, 30, 30)
	local m = Mouse.new()
	_G.game = {
		w = mock_win_w, h = mock_win_h, inited = true, dialogs = {},
		mouse = m, key = KeyBindMock.new(),
		player = { x = 40, y = 40, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = m1 },
	}
	local ui = Mobile.new()
	ui:activate()
	ui:stepMapZoom(-1)
	assert_near(m1.zoom, 0.75, 1e-6)

	-- Switch to a brand new level map
	local m2 = makeRealMap(100, 100, 10, 10)
	game.level = { map = m2 }
	ui:setupMinimap(game.level)
	assert_near(m2.zoom, 0.75, 1e-6, "new level inherits mobile_zoom 0.75")
	assert_eq(m2._map.tile_w, 48, "new level C map synced to 48")
	assert_eq(Map.zoom, 1, "Map.zoom still 1")

	-- PC mode: setMapZoom / stepMapZoom / onPlaymapPinch are no-ops and do not touch config.settings
	mock_mobile = false
	config.settings.mobile_ui = false
	config.settings.mobile_map_zoom = nil
	local m3 = makeRealMap(100, 100, 10, 10)
	game.level = { map = m3 }
	assert_false(ui:stepMapZoom(-1), "PC stepMapZoom returns false")
	assert_false(ui:onPlaymapPinch(2, 500, 300, 0, -200), "PC onPlaymapPinch returns false")
	assert_false(ui:syncMapZoom(m3), "PC syncMapZoom returns false")
	assert_eq(m3.zoom, 1, "PC map zoom untouched")
	assert_eq(config.settings.mobile_map_zoom, nil, "PC config.settings.mobile_map_zoom untouched")
end)

-- =========================================================================
-- 8. N102: setMapZoom persists mobile_map_zoom via game:saveSettings & reloads
-- =========================================================================
test("N102: setMapZoom calls game:saveSettings unless no_save and reloads on new Mobile", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	config.settings.mobile_map_zoom = nil
	local saved_files = {}
	local map = makeRealMap(100, 100, 20, 20)
	_G.game = {
		w = mock_win_w, h = mock_win_h, inited = true, dialogs = {},
		mouse = Mouse.new(), key = KeyBindMock.new(),
		player = { x = 30, y = 30, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = map },
		saveSettings = function(_, file, data)
			saved_files[file] = data
		end,
	}
	local ui = Mobile.new()
	ui:setMapZoom(1.25, nil, nil, { no_save = true })
	assert_eq(saved_files["mobile_map_zoom"], nil, "no_save does not call saveSettings")
	assert_eq(config.settings.mobile_map_zoom, nil, "no_save does not mutate config.settings")

	ui:setMapZoom(0.75)
	assert_eq(config.settings.mobile_map_zoom, 0.75, "config.settings updated")
	assert_eq(saved_files["mobile_map_zoom"], "mobile_map_zoom = 0.75\n", "saveSettings called with expected cfg")

	-- Simulate restart: execute saved cfg into fresh config.settings
	local fresh_settings = { screen_zoom = mock_zoom, mobile_ui = true, tome = {} }
	local chunk = assert(loadstring(saved_files["mobile_map_zoom"]))
	setfenv(chunk, fresh_settings)
	chunk()
	config.settings = fresh_settings
	local ui2 = Mobile.new()
	assert_near(ui2.mobile_zoom, 0.75, 1e-6, "reloaded Mobile restores mobile_zoom from saved cfg")

	-- Non-finite saved setting is ignored
	config.settings.mobile_map_zoom = math.huge
	local ui3 = Mobile.new()
	assert_near(ui3.mobile_zoom, 1.0, 1e-6, "infinite saved zoom falls back to 1.0")
	config.settings.mobile_map_zoom = nil
end)

-- =========================================================================
-- 9. N103: reject NaN/+-Inf in setZoom, setZoomAbsolute, setMapZoom, onPlaymapPinch
-- =========================================================================
test("N103: non-finite zoom and anchor values are rejected without polluting mx/my", function()
	mock_mobile = true
	config.settings.mobile_ui = true
	local nan = 0 / 0
	local inf = math.huge
	local m = makeRealMap(100, 100, 25, 30)
	m:setZoomAbsolute(1.0)

	for _, bad in ipairs({ nan, inf, -inf }) do
		m:setZoom(bad)
		assert_near(m.zoom, 1.0, 1e-6, "setZoom rejects non-finite delta")
		m:setZoomAbsolute(bad, 500, 300)
		assert_near(m.zoom, 1.0, 1e-6, "setZoomAbsolute rejects non-finite zoom")
		assert_eq(m.mx, 25, "mx untouched after bad zoom")
		assert_eq(m.my, 30, "my untouched after bad zoom")
	end

	-- Non-finite anchors fall back to nil (do not poison mx/my with NaN/Inf)
	for _, bad_a in ipairs({ { nan, 300 }, { 300, nan }, { inf, 300 }, { 300, -inf } }) do
		m.mx, m.my = 25, 30
		m:setZoomAbsolute(0.75, bad_a[1], bad_a[2])
		assert_true(m.mx == m.mx and math.abs(m.mx) < math.huge, "mx stays finite with bad anchor")
		assert_true(m.my == m.my and math.abs(m.my) < math.huge, "my stays finite with bad anchor")
	end

	-- setZoom with non-finite tmx/tmy stays finite
	m:setZoom(0.25, nan, inf)
	assert_true(m.mx == m.mx and math.abs(m.mx) < math.huge, "mx finite after bad tmx/tmy")

	_G.game = {
		w = mock_win_w, h = mock_win_h, inited = true, dialogs = {},
		mouse = Mouse.new(), key = KeyBindMock.new(),
		player = { x = 40, y = 40, hotkey_page = 1, nb_hotkey_pages = 7 },
		level = { map = m },
	}
	local ui = Mobile.new()
	assert_false(ui:setMapZoom(nan), "setMapZoom rejects NaN")
	assert_false(ui:setMapZoom(inf), "setMapZoom rejects +Inf")
	assert_false(ui:setMapZoom(-inf), "setMapZoom rejects -Inf")
	assert_false(ui:onPlaymapPinch(2, 500, 300, 0, nan), "onPlaymapPinch rejects NaN d_pinch")
	assert_false(ui:onPlaymapPinch(2, 500, 300, 0, inf), "onPlaymapPinch rejects +Inf d_pinch")
	assert_false(ui:onPlaymapPinch(2, 500, 300, 0, -inf), "onPlaymapPinch rejects -Inf d_pinch")

	-- Valid pinch with non-finite cx/cy still works safely without poisoning mx/my
	ui._pinch_accum = 0
	ui:onPlaymapPinch(2, nan, inf, 0, 200)
	assert_true(m.mx == m.mx and math.abs(m.mx) < math.huge, "mx finite after pinch with bad anchor")
	assert_true(m.my == m.my and math.abs(m.my) < math.huge, "my finite after pinch with bad anchor")
end)

-- =========================================================================
-- 10. N104 & N106: getZoomedTileSize unifies C/Lua conversion & displayEffects uniTileSize
-- =========================================================================
test("N104 & N106: getZoomedTileSize eliminates non-integer zoom mismatch and scales displayEffects", function()
	local m = makeRealMap(100, 100, 10, 12)
	-- 64 * 0.7 = 44.8 -> rounds to 45
	m:setZoomAbsolute(0.7)
	local ztw, zth = m:getZoomedTileSize()
	assert_eq(ztw, 45, "64 * 0.7 rounds to 45")
	assert_eq(zth, 45, "64 * 0.7 rounds to 45")
	assert_eq(m._map.tile_w, 45, "C map tile_w matches getZoomedTileSize")
	assert_eq(m._map.tile_h, 45, "C map tile_h matches getZoomedTileSize")

	local sx, sy = m:getTileToScreen(15, 18, false)
	assert_eq(sx, (15 - 10) * 45, "getTileToScreen x uses rounded integer tile size")
	assert_eq(sy, (18 - 12) * 45, "getTileToScreen y uses rounded integer tile size")
	local gx, gy = m:getMouseTile(sx + 1, sy + 1)
	assert_eq(gx, 15, "getMouseTile round-trips with getTileToScreen x")
	assert_eq(gy, 18, "getMouseTile round-trips with getTileToScreen y")

	m._map.scroll_px, m._map.scroll_py = 9, -6
	local ux, uy = m:getScreenUpperCorner()
	assert_eq(ux, -10 * 45 + 9, "getScreenUpperCorner x uses rounded tile size")
	assert_eq(uy, -12 * 45 - 6, "getScreenUpperCorner y uses rounded tile size")

	-- displayEffects passes zoomed integer tile size to uniTileSize
	local uni_w, uni_h
	m.fbo = { use = function() end, toScreen = function() end }
	m.fbo_shader = {
		shad = {
			use = function() end,
			uniTileSize = function(_, w, h) uni_w, uni_h = w, h end,
			uniScrollOffset = function() end,
		},
	}
	m.tilesEffects = { get = function() return { toScreen = function() end } end }
	m.z_effects = {
		[1] = {
			[{
				seen = true, x = 15, y = 18, radius = 1,
				seen_grids = { [15] = { [18] = true } },
				overlay = {
					zdepth = 1, effect_shader = "dummy",
					effect_shader_tex = { cur = 1, cnt = 0, max = 1, [1] = { bind = function() end } },
				},
			}] = true,
		},
	}
	m:displayEffects(1, nil, 1)
	assert_eq(uni_w, 45, "N104: displayEffects uniTileSize w matches getZoomedTileSize")
	assert_eq(uni_h, 45, "N104: displayEffects uniTileSize h matches getZoomedTileSize")

	-- displayParticles uses rounded tile size
	local px_draw, py_draw
	m.z_particles = {
		[1] = {
			[{
				x = 15, y = 18, radius = 1, always_visible = true, zoom = 1,
				ps = {
					isAlive = function() return true end,
					toScreen = function(_, x, y) px_draw, py_draw = x, y end,
				},
			}] = true,
		},
	}
	m._map.scroll_px, m._map.scroll_py = 0, 0
	m:displayParticles(1, 0)
	assert_near(px_draw, (15 - 10 + 0.5) * 45, 1e-6, "displayParticles x uses rounded tile size")
	assert_near(py_draw, (18 - 12 + 0.5) * 45, 1e-6, "displayParticles y uses rounded tile size")
end)

-- =========================================================================
-- 11. N105 / Batch 77: floating narrow screens hide +/- zoom buttons and keep top-right buttons inside safe area
-- =========================================================================
test("N105/B77: floating narrow screens omit zoom buttons and keep top-right cluster inside safe area without overlapping tl_rect or br_rect", function()
	local cases = {
		{ name = "740x520 dp1.875", safe = { x = 0, y = 0, w = 740, h = 520 }, dp = function(v) return math.floor(v * 1.875 + 0.5) end },
		{ name = "640x400 dp1.875", safe = { x = 0, y = 0, w = 640, h = 400 }, dp = function(v) return math.floor(v * 1.875 + 0.5) end },
		{ name = "640x400 dp1.0",   safe = { x = 10, y = 10, w = 640, h = 400 }, dp = function(v) return v end },
	}
	for _, c in ipairs(cases) do
		local L = Mobile.computeLayout(c.safe, { dp = c.dp })
		assert_eq(L.zoom_out_btn, nil, c.name .. " zoom_out omitted on floating HUD")
		assert_eq(L.zoom_in_btn, nil, c.name .. " zoom_in omitted on floating HUD")
		assert_inside(L.tr_rect, c.safe, c.name .. " tr_rect")
		assert_inside(L.menu_btn, c.safe, c.name .. " menu_btn")
		assert_inside(L.bag_btn, c.safe, c.name .. " bag_btn")
		assert_inside(L.skills_btn, c.safe, c.name .. " skills_btn")
		assert_no_overlap(L.tr_rect, L.tl_rect, c.name .. " tr_rect vs tl_rect")
		assert_no_overlap(L.tr_rect, L.br_rect, c.name .. " tr_rect vs br_rect")
		assert_no_overlap(L.bag_btn, L.skills_btn, c.name .. " bag_btn vs skills_btn")
	end
end)

-- =========================================================================
-- 12. Offscreen indicator HUD avoidance
-- =========================================================================
test("Offscreen indicators avoid HUD rects (bl_rect/dpad, tl_rect, tr_rect, br_rect) inside safe_area", function()
	local safe = mock_safe
	local L = Mobile.computeLayout(safe, { dpad_visible = true })
	local avoid = { L.tl_rect, L.tr_rect, L.bl_rect, L.br_rect }
	local map = makeRealMap(200, 200, 50, 50)
	local player = { x = 60, y = 55, reactionToward = function() return -100 end, canSee = function() return true end }
	-- Place enemies in all 4 offscreen corners + lower-left near D-pad
	local entities = {
		{ __is_actor = true, x = 5,   y = 65 },  -- lower-left (would hit dpad / bl_rect)
		{ __is_actor = true, x = 5,   y = 5  },  -- top-left (would hit tl_rect)
		{ __is_actor = true, x = 150, y = 5  },  -- top-right (would hit tr_rect)
		{ __is_actor = true, x = 150, y = 120 }, -- bottom-right (would hit br_rect)
	}
	local inds = Mobile.computeOffscreenIndicators(player, { map = map, entities = entities }, safe, util.dp, avoid)
	assert_eq(#inds, 4, "all 4 offscreen enemies produce indicators")
	for i, ind in ipairs(inds) do
		assert_inside(ind, safe, "ind#" .. i .. " inside safe_area")
		for j, r in ipairs(avoid) do
			assert_no_overlap(ind, r, string.format("ind#%d vs avoid#%d", i, j))
		end
	end
end)

-- =========================================================================
-- 13. N106 residual: Target.lua matches Map:getZoomedTileSize() on non-integer zoom
-- =========================================================================
test("N106: Target.lua display/realDisplay use rounded integer tile size matching Map", function()
	Map:setViewPort(0, 0, 1200, 600, 36, 36, nil, 20, false)
	local m = makeRealMap(60, 60, 5, 6)
	m.tile_w, m.tile_h = 36, 36
	-- 36 * 0.625 = 22.5 -> rounds to 23
	m:setZoomAbsolute(0.625)
	local ztw, zth = m:getZoomedTileSize()
	assert_eq(ztw, 23, "36 * 0.625 rounds to 23")
	assert_eq(zth, 23, "36 * 0.625 rounds to 23")

	_G.game = {
		w = 1200, h = 600,
		level = { map = m },
	}
	local Target = require "engine.Target"
	local uni_w, uni_h, cur_w, cur_h, hl_w, hl_h
	local tgt = setmetatable({
		active = true,
		tile_w = 36, tile_h = 36,
		display_x = 0, display_y = 0,
		target = { x = 8, y = 9 },
		target_type = {},
		cursor_rotate = 0,
		cursor = { toScreen = function(_, _, _, w, h) cur_w, cur_h = w, h end },
		fbo = { use = function() end, toScreen = function() end },
		targetshader = { bind = function() end },
		fbo_shader = {
			shad = {
				use = function() end,
				uniTileSize = function(_, w, h) uni_w, uni_h = w, h end,
				uniScrollOffset = function() end,
			},
		},
		realDisplay = function() end,
	}, { __index = Target })
	tgt:display(0, 0, nil, 0)
	assert_eq(uni_w, 23, "Target uniTileSize w matches Map:getZoomedTileSize()")
	assert_eq(uni_h, 23, "Target uniTileSize h matches Map:getZoomedTileSize()")
	assert_eq(cur_w, 23, "Target cursor w matches Map:getZoomedTileSize()")
	assert_eq(cur_h, 23, "Target cursor h matches Map:getZoomedTileSize()")

	-- Check realDisplay highlight dimensions strictly (no swallowed pcall)
	local hl_x, hl_y
	local tgt2 = setmetatable({
		active = true,
		tile_w = 36, tile_h = 36,
		display_x = 0, display_y = 0,
		target = { x = 8, y = 9 },
		target_type = {
			source_actor = { x = 8, y = 9 },
			type = "hit",
			range = 1,
			display_default_target = function(self, d)
				d.display_highlight(self.sb, 8, 9)
				self.active = false
			end,
		},
		sb = { toScreen = function(_, x, y, w, h) hl_x, hl_y, hl_w, hl_h = x, y, w, h end },
	}, { __index = Target })
	tgt2:realDisplay(0, 0)
	assert_eq(hl_x, (8 - m.mx) * 23, "N111: Target realDisplay x matches 23-px grid")
	assert_eq(hl_y, (9 - m.my) * 23, "N111: Target realDisplay y matches 23-px grid")
	assert_eq(hl_w, 23, "N111: Target realDisplay w matches 23")
	assert_eq(hl_h, 23, "N111: Target realDisplay h matches 23")
	Map:setViewPort(0, 0, mock_win_w, mock_win_h, 64, 64, nil, 22, false)
end)

print(string.format("\nBatch 29c tests: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
