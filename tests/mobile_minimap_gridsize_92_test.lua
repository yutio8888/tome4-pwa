-- Batch 92 regression tests:
-- Restore minimap grid size after Game:resizeMapViewport() -> map:makeCMap()
-- without resetting Mobile camera tracking, alerts, or other setupMinimap() state.
-- Also verify Classic retains default grid size 4 and ShowMap retains temporary
-- bsize (including across resizeMapViewport) and restores cleanly on unload().

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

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
_G.tstring = function(x) return tostring(x) end
string.tformat = string.format
_G.fs = { exists = function() return false end }
local function mkcolor(r, g, b)
	return { r = r, g = g, b = b, [1] = r, [2] = g, [3] = b }
end
_G.colors = setmetatable({
	WHITE = mkcolor(255, 255, 255),
	BLACK = mkcolor(0, 0, 0),
	RED = mkcolor(255, 0, 0),
	GREEN = mkcolor(0, 255, 0),
	BLUE = mkcolor(0, 0, 255),
	YELLOW = mkcolor(255, 255, 0),
	GOLD = mkcolor(255, 215, 0),
	LIGHT_BLUE = mkcolor(128, 128, 255),
	LIGHT_GREEN = mkcolor(128, 255, 128),
	LIGHT_RED = mkcolor(255, 128, 128),
	hex1alpha = function() return 1, 1, 1, 1 end,
	unpack = function(c) return c.r or c[1] or 255, c.g or c[2] or 255, c.b or c[3] or 255 end,
	simple = function(c) return c end,
}, {
	__index = function() return mkcolor(255, 255, 255) end,
})
_G.engine = {}
_G.config = {
	settings = {
		mobile_ui = true,
		mobile_map_tap_mode = "confirm",
		tome = { scroll_dist = 8 },
	},
}
_G.util = {
	isMobileUI = function() return true end,
	isAndroid = function() return false end,
	isZhHans = function() return false end,
	dp = function(v) return v end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 1280, h = 720 } end,
}

table.clone = function(t)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = v end
	return r
end
table.update = function(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do
		if dst[k] == nil then dst[k] = v end
	end
	return dst
end

local fake_tex = { glTexture = function() return 1, 16, 16 end }
_G.core = {
	display = {
		loadImage = function() return fake_tex end,
		newFont = function()
			return {
				lineSkip = function() return 16 end,
				size = function() return 40, 16 end,
				setStyle = function() end,
			}
		end,
		size = function() return 1280, 720 end,
		getSafeArea = function() return 0, 0, 1280, 720 end,
		drawQuad = function() end,
	},
	game = { getTime = function() return 0 end },
	key = { setCurrent = function() end },
	mouse = { setCurrent = function() end },
}

-- Stub heavy dependencies before loading real production Minimalist, Mobile,
-- Classic, Game, and ShowMap modules.
require "engine.class"

local function stub_class(name, extra)
	local m = extra or {}
	m.__CLASSNAME = name
	m.new = m.new or function(...)
		local o = setmetatable({}, { __index = m })
		if m.init then m.init(o, ...) end
		return o
	end
	package.loaded[name] = m
	return m
end

local MapStub = stub_class("engine.Map", {
	display_x = 0,
	display_y = 0,
	tile_w = 64,
	tile_h = 64,
	viewport = { width = 1280, height = 720, mwidth = 20, mheight = 11 },
	enableFBORenderer = function() end,
})

local BaseUI = stub_class("engine.ui.Base", { ui = "metal" })
local DialogBase = stub_class("engine.ui.Dialog", {
	init = function(self, title, w, h)
		self.title = title
		self.w = w or 400
		self.h = h or 300
		self.iw = self.w - 10
		self.ih = self.h - 30
		self.ix = 5
		self.iy = 25
		self.key = { addBind = function() end, addBinds = function() end }
		self.mouse = { registerZone = function() end }
	end,
	loadUI = function(self, uis) self.uis = uis end,
	setupUI = function(self) end,
	setFocus = function(self) end,
	reclampToSafeArea = function(self) end,
})
stub_class("engine.ui.GenericContainer", {
	init = function(self, t)
		self.w = t and t.w or 100
		self.h = t and t.h or 100
		self.mouse = { registerZone = function() end }
	end,
})
stub_class("engine.ui.Button", {
	init = function(self, t)
		self.text = t and t.text or ""
		self.h = (t and t.height) or 44
		self.w = (t and t.width) or 100
		self.fct = t and t.fct
	end,
})
stub_class("engine.ui.Gestures")
stub_class("engine.Shader", { new = function() return {} end })
stub_class("engine.DebugConsole")
stub_class("engine.HotkeysDisplay")
stub_class("engine.HotkeysIconsDisplay")
stub_class("engine.ActorsSeenDisplay")
stub_class("engine.LogDisplay")
stub_class("engine.LogFlasher")
stub_class("engine.FlyingText")
stub_class("engine.FontPackage", {
	getFont = function() return "font", 14 end,
	get = function() return core.display.newFont() end,
})
stub_class("engine.interface.ActorResource")
stub_class("engine.KeyBind", { new = function() return {} end })
stub_class("engine.Savefile")
stub_class("engine.DamageType")
stub_class("engine.Tiles")
stub_class("engine.Level")
stub_class("engine.Astar")
stub_class("engine.DirectPath")
stub_class("engine.HighScores")
stub_class("engine.Entity")
local GameTurnBased = stub_class("engine.GameTurnBased", {
	bindHook = function() end,
	triggerHook = function() end,
})
local GameMusic = stub_class("engine.interface.GameMusic")
local GameSound = stub_class("engine.interface.GameSound")
local GameTargeting = stub_class("engine.interface.GameTargeting")
_G.engine = {
	GameTurnBased = GameTurnBased,
	interface = {
		GameMusic = GameMusic,
		GameSound = GameSound,
		GameTargeting = GameTargeting,
	},
}
stub_class("engine.TouchManager", { isSynthesizing = function() return false end })

stub_class("mod.class.uiset.UISet", {
	init = function(self) end,
	bindHook = function() end,
	triggerHook = function() end,
})
stub_class("mod.class.uiset.ClassicPlayerDisplay")
stub_class("mod.class.Tooltip")
stub_class("mod.class.interface.TooltipsData")
stub_class("mod.class.Zone")
stub_class("mod.dialogs.Birther")
stub_class("mod.class.NicerTiles")
stub_class("mod.class.GameState")
stub_class("mod.class.Store")
stub_class("mod.class.Trap")
stub_class("mod.class.Grid")
stub_class("mod.class.Actor")
stub_class("mod.class.Party")
stub_class("mod.class.Player")
stub_class("mod.class.NPC")
stub_class("mod.class.BigNews")
stub_class("mod.class.Calendar")
stub_class("mod.dialogs.MapMenu")

-- Load real production modules under test!
local Minimalist = require "mod.class.uiset.Minimalist"
local Mobile = require "mod.class.uiset.Mobile"
local Classic = require "mod.class.uiset.Classic"
local Game = require "mod.class.Game"
local ShowMap = require "mod.dialogs.ShowMap"

-- Production-faithful C Map stub: core.map.newMap() initializes minimap_gridsize = 4
-- (matching src/map.c:1552: map->minimap_gridsize = 4).
local function make_cmap_stub()
	local cmap = {
		minimap_gridsize = 4,
		gridsize_calls = {},
	}
	function cmap:setupMiniMapGridSize(sz)
		self.minimap_gridsize = sz
		self.gridsize_calls[#self.gridsize_calls + 1] = sz
	end
	return cmap
end

local function make_level_and_game(uiset)
	local events = {}
	local cmap_instances = {}
	local map = {
		w = 50,
		h = 50,
		tile_w = 64,
		tile_h = 64,
		zoom = 1.0,
		finished = true,
		viewport = { width = 1280, height = 720, mwidth = 20, mheight = 11 },
		_map = make_cmap_stub(),
	}
	cmap_instances[1] = map._map
	function map:makeCMap()
		events[#events + 1] = "makeCMap"
		-- Recreating the C map resets minimap_gridsize back to 4 (src/map.c:1552)
		self._map = make_cmap_stub()
		cmap_instances[#cmap_instances + 1] = self._map
	end
	function map:redisplay()
		events[#events + 1] = "redisplay:" .. tostring(self._map.minimap_gridsize)
	end
	function map:moveViewSurround()
		events[#events + 1] = "moveViewSurround"
	end

	local level = { map = map }
	local player = {
		x = 10,
		y = 12,
		life = 180,
		updateMainShader = function() events[#events + 1] = "updateMainShader" end,
	}
	local g = setmetatable({
		w = 1280,
		h = 720,
		old_zone_name = "Lake of Nur (2)",
		level = level,
		player = player,
		uiset = uiset,
		dialogs = {},
		minimap_scroll_x = 0,
		minimap_scroll_y = 0,
		createFBOs = function() events[#events + 1] = "createFBOs" end,
	}, { __index = Game })
	_G.game = g
	return g, level, events, cmap_instances
end

-- 1. Minimalist: resizeMapViewport -> makeCMap restores minimap_gridsize = 3 before redisplay
do
	local uiset = setmetatable({}, { __index = Minimalist })
	check(type(uiset.applyMinimapGridSize) == "function",
		"Minimalist exposes applyMinimapGridSize(level)")
	local g, level, events, cmaps = make_level_and_game(uiset)
	uiset:setupMinimap(level)
	check(level.map._map.minimap_gridsize == 3,
		"Minimalist:setupMinimap sets initial minimap_gridsize = 3")

	g:resizeMapViewport(1024, 600, 0, 0)
	check(#cmaps == 2, "resizeMapViewport recreated C map via makeCMap()")
	check(level.map._map.minimap_gridsize == 3,
		"Minimalist: resizeMapViewport restores minimap_gridsize = 3 on new C map")
	check(events[2] == "makeCMap" and events[3] == "redisplay:3",
		"Minimalist: applyMinimapGridSize runs right after makeCMap() and before redisplay()")

	-- Nil-safety guards on applyMinimapGridSize
	uiset:applyMinimapGridSize(nil)
	uiset:applyMinimapGridSize({})
	uiset:applyMinimapGridSize({ map = {} })
	uiset:applyMinimapGridSize({ map = { _map = {} } })
	check(true, "Minimalist:applyMinimapGridSize safely ignores incomplete level/map tables")
end

-- 2. Mobile: inherits applyMinimapGridSize, restores 3 without resetting camera/alert/caches/pinch
do
	local reset_camera_calls = 0
	local reset_pinch_calls = 0
	local sync_zoom_calls = 0
	local uiset = setmetatable({
		_last_pan_level = "sentinel_level",
		_last_pan_player = "sentinel_player",
		_last_observed_life = 99,
		_smart_alert = { kind = "danger", text = "Active alert" },
		_town_stores_cache = { cached = true },
		_worldmap_goto_probe_cache = { cached = true },
		_visible_hostile_cache = { count = 2 },
		_autofight_hostile_cache = { count = 1 },
		_resetCameraTrackingState = function() reset_camera_calls = reset_camera_calls + 1 end,
		resetPinch = function() reset_pinch_calls = reset_pinch_calls + 1 end,
		syncMapZoom = function() sync_zoom_calls = sync_zoom_calls + 1 end,
	}, { __index = Mobile })

	check(uiset.applyMinimapGridSize == Minimalist.applyMinimapGridSize,
		"Mobile inherits Minimalist:applyMinimapGridSize")
	local g, level, events = make_level_and_game(uiset)

	g:resizeMapViewport(1100, 640, 20, 10)
	check(level.map._map.minimap_gridsize == 3,
		"Mobile: resizeMapViewport restores minimap_gridsize = 3 after makeCMap()")
	check(events[2] == "makeCMap" and events[3] == "redisplay:3",
		"Mobile: minimap_gridsize = 3 is active before redisplay()")
	check(reset_camera_calls == 0,
		"Mobile: resizeMapViewport does NOT call _resetCameraTrackingState")
	check(reset_pinch_calls == 0,
		"Mobile: resizeMapViewport does NOT call resetPinch")
	check(uiset._smart_alert and uiset._smart_alert.text == "Active alert",
		"Mobile: resizeMapViewport preserves _smart_alert")
	check(uiset._last_pan_level == "sentinel_level" and uiset._last_pan_player == "sentinel_player",
		"Mobile: resizeMapViewport preserves camera pan tracking references")
	check(uiset._last_observed_life == 99,
		"Mobile: resizeMapViewport preserves _last_observed_life")
	check(uiset._town_stores_cache and uiset._town_stores_cache.cached == true,
		"Mobile: resizeMapViewport preserves _town_stores_cache")
	check(uiset._visible_hostile_cache and uiset._visible_hostile_cache.count == 2,
		"Mobile: resizeMapViewport preserves _visible_hostile_cache")
	check(uiset._autofight_hostile_cache and uiset._autofight_hostile_cache.count == 1,
		"Mobile: resizeMapViewport preserves _autofight_hostile_cache")
	check(sync_zoom_calls == 1,
		"Mobile: resizeMapViewport still invokes syncMapZoom")
end

-- 3. Classic: keeps default minimap_gridsize = 4 after resizeMapViewport() -> makeCMap()
do
	local uiset = setmetatable({}, { __index = Classic })
	check(uiset.applyMinimapGridSize == nil,
		"Classic does not override minimap grid size to 3")
	local g, level, events = make_level_and_game(uiset)
	uiset:setupMinimap(level)
	check(level.map._map.minimap_gridsize == 4,
		"Classic:setupMinimap sets minimap_gridsize = 4")

	g:resizeMapViewport(900, 600, 216, 0)
	check(level.map._map.minimap_gridsize == 4,
		"Classic: resizeMapViewport keeps minimap_gridsize = 4")
	check(events[2] == "makeCMap" and events[3] == "redisplay:4",
		"Classic: redisplay runs with minimap_gridsize = 4")
end

-- 4. ShowMap: retains temporary bsize (even across resizeMapViewport) and restores cleanly on unload
do
	local uiset = setmetatable({
		_resetCameraTrackingState = function() end,
		resetPinch = function() end,
		syncMapZoom = function() end,
	}, { __index = Mobile })
	local g, level = make_level_and_game(uiset)
	uiset:setupMinimap(level)
	check(level.map._map.minimap_gridsize == 3,
		"Pre-ShowMap Mobile minimap_gridsize = 3")

	-- Open real ShowMap dialog
	local dlg = ShowMap.new()
	check(type(dlg.bsize) == "number" and dlg.bsize > 3,
		"ShowMap chooses a larger temporary bsize (" .. tostring(dlg.bsize) .. ")")
	check(level.map._map.minimap_gridsize == dlg.bsize,
		"ShowMap:init applies its temporary bsize to C map")
	check(uiset.no_minimap == true,
		"ShowMap:init hides HUD minimap while open")

	-- Simulate resizeMapViewport() while ShowMap is actively registered
	g.dialogs = { dlg }
	local saved_bsize = dlg.bsize
	g:resizeMapViewport(1200, 700, 0, 0)
	check(level.map._map.minimap_gridsize == saved_bsize,
		"resizeMapViewport preserves open ShowMap temporary bsize (" .. tostring(saved_bsize) .. ")")

	-- Close ShowMap via real unload()
	g.dialogs = {}
	dlg:unload()
	check(level.map._map.minimap_gridsize == 3,
		"ShowMap:unload restores Mobile minimap_gridsize = 3")
	check(uiset.no_minimap == nil,
		"ShowMap:unload restores previous uiset.no_minimap state")

	-- Also verify Classic ShowMap open -> resize -> unload restores 4
	local classic_ui = setmetatable({}, { __index = Classic })
	local cg, clevel = make_level_and_game(classic_ui)
	classic_ui:setupMinimap(clevel)
	_G.util.isMobileUI = function() return false end
	local cdlg = ShowMap.new()
	check(clevel.map._map.minimap_gridsize == cdlg.bsize,
		"Classic ShowMap:init applies temporary bsize")
	cg.dialogs = { cdlg }
	cg:resizeMapViewport(1000, 680, 216, 0)
	check(clevel.map._map.minimap_gridsize == cdlg.bsize,
		"Classic resizeMapViewport preserves open ShowMap temporary bsize")
	cg.dialogs = {}
	cdlg:unload()
	check(clevel.map._map.minimap_gridsize == 4,
		"Classic ShowMap:unload restores minimap_gridsize = 4")
	_G.util.isMobileUI = function() return true end
end

if failed > 0 then
	io.stderr:write(string.format("FAILED: %d failed, %d passed\n", failed, passed))
	os.exit(1)
end
print(string.format("OK: mobile_minimap_gridsize_92_test (%d assertions passed)", passed))
