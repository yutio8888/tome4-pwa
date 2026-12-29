-- Unit tests for Batch 36 mobile UX improvements:
--   1. Map tap-to-confirm / direct / disabled guard (Mobile + Game + Minimalist minimap)
--   2. GameMenu mobile-only priority reorder + "菜单"/"Menu" button label
--   3. Left-rail enlarged Buff/Debuff layout, wrapping, and clipping
--   4. Floating 'X' removal + tap-outside dialog dismiss (with opt-outs & zero fallthrough)
--   5. Compact landscape LevelupDialog (6 stats fit in 1 screen, tighter rows, wider c_desc)

local os_exit = os.exit
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	if modname:sub(1, 4) == "mod." then
		local p = "game/modules/tome/" .. modname:sub(5):gsub("%.", "/") .. ".lua"
		local f, err = loadfile(p)
		if f then return f end
	end
end)

local total_pass, total_fail = 0, 0
local scenarios_pass, scenarios_fail = 0, 0

local function assert_true(cond, msg)
	if cond then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error("ASSERT FAIL: " .. tostring(msg or "expected truthy"), 2) end
end
local function assert_false(cond, msg)
	if not cond then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error("ASSERT FAIL: " .. tostring(msg or "expected falsy"), 2) end
end
local function assert_eq(a, b, msg)
	if a == b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT EQ FAIL (%s): got %s, expected %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end
local function assert_le(a, b, msg)
	if a <= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT LE FAIL (%s): got %s > %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end
local function assert_ge(a, b, msg)
	if a >= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT GE FAIL (%s): got %s < %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end

local function run_scenario(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		scenarios_pass = scenarios_pass + 1
		print("PASS: " .. name)
	else
		scenarios_fail = scenarios_fail + 1
		print("FAIL: " .. name .. "\n" .. tostring(err))
	end
end

-- =========================================================================
-- Minimal Engine Mocks
-- =========================================================================
_G._t = function(s) return s end
function string:tformat(...) return self:format(...) end
function string:toTString()
	local s = self
	return setmetatable({ s }, {
		__index = {
			splitLines = function() return { s }, #s * 8 end,
			toString = function() return s end,
		},
		__tostring = function() return s end,
	})
end

_G.config = { settings = { mobile_ui = true, locale = "zh_hans", tome = {}, mobile_hud_layout = "sidebar", mobile_map_tap_mode = "confirm" } }

local mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
local mock_dp_scale = 1.44
local mock_mobile = true
local mock_time = 1000
local drawn_quads = {}
local drawn_texts = {}

_G.core = {
	display = {
		size = function() return 1707, 771 end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getScale = function() return mock_dp_scale end,
		newFont = function(_, sz)
			local h = sz or 16
			local methods = {
				lineSkip = function() return h end,
				size = function(_, s) return #(tostring(s or "")) * math.floor(h * 0.55), h end,
				draw = function(_, s) return { { w = #(tostring(s or "")) * 8, h = h, _tex_w = 64, _tex_h = h, _tex = { toScreenFull = function() end } } } end,
				setStyle = function() end,
				getStyle = function() return "normal" end,
			}
			return setmetatable({}, { __index = methods })
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			drawn_quads[#drawn_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		newSurface = function(w, h)
			return setmetatable({ w = w, h = h, erase = function() end, glTexture = function() return { toScreenFull = function() end }, w, h end }, { __index = {} })
		end,
	},
	game = {
		getTime = function() return mock_time end,
		getFrameTime = function() return mock_time end,
	},
	key = {
		modState = function() return false end,
		setTextInput = function() end,
	},
	mouse = {
		get = function() return 0, 0, 0 end,
		setTouchMouseEvents = function() return true end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
	},
}

_G.fs = { exists = function() return false end }
_G.rng = { range = function(a) return a end, percent = function() return false end }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 }, GOLD = { r = 255, g = 215, b = 0 } }
_G.profile = { auth = nil }

local lpeg_pat = {}
local lpeg_mt
lpeg_mt = {
	__add = function() return setmetatable({}, lpeg_mt) end,
	__sub = function() return setmetatable({}, lpeg_mt) end,
	__mul = function() return setmetatable({}, lpeg_mt) end,
	__pow = function() return setmetatable({}, lpeg_mt) end,
	__div = function() return setmetatable({}, lpeg_mt) end,
	__mod = function() return setmetatable({}, lpeg_mt) end,
	__unm = function() return setmetatable({}, lpeg_mt) end,
	__call = function() return setmetatable({}, lpeg_mt) end,
}
local lpeg_fn = function() return setmetatable({}, lpeg_mt) end
package.loaded["lpeg"] = setmetatable({}, { __index = function() return lpeg_fn end })
_G.lpeg = package.loaded["lpeg"]
require "engine.class"
require "engine.utils"
util.isMobileUI = function() return mock_mobile end
util.isAndroid = function() return mock_mobile end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h, l = mock_safe.x, t = mock_safe.y, r = 0, b = 0 } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.floor(v * mock_dp_scale + 0.5) end
util.sp = function(v) return math.floor(v * mock_dp_scale + 0.5) end

-- Mock Map constants & Minimalist base
local MapMock = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, viewport = { width = 1000, height = 771 } }
package.loaded["engine.Map"] = MapMock
package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.FontPackage"] = { getFont = function() return "/data/font/DroidSans.ttf", 16 end }
package.loaded["engine.HotkeysIconsDisplay"] = {
	new = function(_, x, y, w, h)
		return { x = x, y = y, w = w, h = h, resize = function() end, enableShadow = function() end, display = function() end, onMouse = function() end }
	end,
}
package.loaded["engine.ui.Base"] = {
	ui = "metal",
	ui_conf = {
		metal = {
			frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
			frame_darkness = 0.6, frame_alpha = 1,
			dialog_frame = { b7="", b9="", b1="", b3="", b8="", b4="", b2="", b6="", b5="", ox1=-5, ox2=5, oy1=-5, oy2=5 },
		},
	},
	font = core.display.newFont("default", 16),
	font_h = 16,
	font_bold = core.display.newFont("bold", 16),
	font_bold_h = 16,
	font_mono = core.display.newFont("mono", 14),
	font_mono_h = 14,
	makeFrame = function() return { w = 64, h = 64 } end,
	drawFrame = function() end,
	drawFontLine = function(_, _, text)
		drawn_texts[#drawn_texts + 1] = text
		return { w = #tostring(text) * 8, h = 16, tw = 64, th = 16, t = { toScreenFull = function() end } }
	end,
	getUITexture = function() return { w = 16, h = 16, tw = 16, th = 16, t = { toScreenFull = function() end } } end,
	changeDefault = function() end,
	init = function(self) self.mouse = self.mouse or require("engine.Mouse").new(); self.key = self.key or require("engine.KeyBind").new() end,
}
local MinimalistMock = class.make({})
function MinimalistMock:init()
	self.places = {}
	self.sizes = {}
	self.pbuff = {}
	self.tbuff = {}
end
function MinimalistMock:display() end
function MinimalistMock:activate() end
function MinimalistMock:setupMouse() end
function MinimalistMock:displayHotkeys() end
function MinimalistMock:buffOrientStep(orient, bx, by, scale, x, y, w, h, next)
	x = x + w
	if (x + w) * scale >= 1707 - bx or next then x = 0; y = y + h end
	return x, y
end
function MinimalistMock:handleEffect(player, eff_id, e, p, x, y)
	self._drawn_effects = self._drawn_effects or {}
	self._drawn_effects[#self._drawn_effects + 1] = { id = eff_id, x = x, y = y }
end
function MinimalistMock:displayBuffs(scale, bx, by)
	local x, y = 0, 0
	for i = 1, 12 do
		self:handleEffect(game.player, "EFF_" .. i, {}, { dur = 5 }, x, y, 40, bx, by, i == 1, scale, false)
		x, y = self:buffOrientStep("down", bx, by, scale, x, y, 40, 40)
	end
end
package.loaded["mod.class.uiset.Minimalist"] = MinimalistMock

-- Mock Mouse & KeyBind
local MouseMock = class.make({})
function MouseMock:init() self.areas = {} end
function MouseMock:reset() self.areas = {} end
function MouseMock:allowDownEvent() end
function MouseMock:registerZone(x, y, w, h, fct, mode, name, first)
	local z = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, name = name }
	if first then table.insert(self.areas, 1, z) else self.areas[#self.areas + 1] = z end
	return z
end
function MouseMock:unregisterZone(name)
	for i = #self.areas, 1, -1 do
		if self.areas[i].name == name then table.remove(self.areas, i) end
	end
end
function MouseMock:getZone(name)
	for i = 1, #self.areas do if self.areas[i].name == name then return self.areas[i] end end
	return nil
end
package.loaded["engine.Mouse"] = MouseMock

local KeyBindMock = class.make({})
function KeyBindMock:init() self.virtuals = {}; self.actions = {}; self.commands = {} end
function KeyBindMock:reset() self.virtuals = {}; self.actions = {}; self.commands = {} end
function KeyBindMock:addBind(v, fn) self.virtuals[v] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:triggerVirtual(v)
	if self.virtuals[v] then self.virtuals[v](); return true end
	return false
end
package.loaded["engine.KeyBind"] = KeyBindMock

local Mobile = require "mod.class.uiset.Mobile"

-- =========================================================================
-- 1. Map tap-to-confirm / direct / disabled + fog safety + auto-clear
-- =========================================================================
run_scenario("Map tap-to-confirm: preview, 2nd tap confirm, self-tile, known trap, hidden trap, bounds, modes, auto-clear", function()
	mock_mobile = true
	config.settings.mobile_hud_layout = "sidebar"
	config.settings.mobile_map_tap_mode = "confirm"
	config.settings.mobile_map_tap_mode_migrated_v2 = true

	local ui = Mobile.new()
	local L = ui.layout
	assert_true(L.is_sidebar, "sidebar mode active")
	local mr = L.map_rect

	local player = {
		x = 5, y = 5, life = 100, max_life = 100, level = 1, money = 0, name = "Hero",
		canSee = function(_, a) return not a._invisible end,
		reactionToward = function(_, a) return a._reaction or -100 end,
	}
	local enemy = { x = 7, y = 5, dead = false, _reaction = -100 }
	local hidden_enemy = { x = 8, y = 5, dead = false, _reaction = -100, _invisible = true }
	local known_trap = { knownBy = function() return true end }
	local hidden_trap = { knownBy = function() return false end }

	local grid = {
		["7,5"] = { [MapMock.ACTOR] = enemy },
		["8,5"] = { [MapMock.ACTOR] = hidden_enemy },
		["6,5"] = { [MapMock.TRAP] = known_trap },
		["6,6"] = { [MapMock.TRAP] = hidden_trap },
	}
	local map = setmetatable({
		w = 20, h = 20, tile_w = 64, tile_h = 64, zoom = 1,
		display_x = mr.x, display_y = mr.y, mx = 0, my = 0,
		viewport = { width = mr.w, height = mr.h },
		changed = false,
		seens = function(x, y) return x <= 9 and y <= 9 end,
		remembers = function(x, y) return x <= 9 and y <= 9 end,
		checkEntity = function(_, x, y, what, prop)
			if what == MapMock.TERRAIN and prop == "block_move" and x == 4 and y == 5 then return true end
			return false
		end,
		getMouseTile = function(self, gx, gy)
			return math.floor((gx - self.display_x) / 64), math.floor((gy - self.display_y) / 64)
		end,
		getTileToScreen = function(self, tx, ty)
			return self.display_x + tx * 64, self.display_y + ty * 64
		end,
		getZoomedTileSize = function() return 64, 64 end,
	}, {
		__call = function(_, x, y, what)
			local cell = grid[x .. "," .. y]
			return cell and cell[what] or nil
		end,
	})

	_G.game = {
		w = 1707, h = 771, turn = 10,
		player = player,
		level = { map = map, entities = {} },
		dialogs = {},
		uiset = ui,
	}

	local function tileCenter(tx, ty)
		return mr.x + tx * 64 + 32, mr.y + ty * 64 + 32
	end

	-- 1a. Out of viewport click (in left rail) -> consumed, no preview
	assert_true(ui:handleMobileMapTap(mr.x - 10, mr.y + 50), "click outside map_rect rejected")
	assert_eq(ui._map_tap_preview, nil, "no preview for out-of-viewport click")

	-- 1b. Self tile (5,5) -> consumed, clears preview, never waits
	local x6, y6 = tileCenter(6, 6)
	assert_true(ui:handleMobileMapTap(x6, y6), "first tap on walkable tile previews")
	assert_eq(ui._map_tap_preview.kind, "walk", "hidden trap NOT leaked; classified as walk")
	assert_false(map.changed, "preview does not dirty map.changed")
	local sx, sy = tileCenter(5, 5)
	assert_true(ui:handleMobileMapTap(sx, sy), "self-tile tap consumed")
	assert_eq(ui._map_tap_preview, nil, "self-tile tap clears preview")

	-- 1c. First tap -> preview, second tap same tile -> pass-through (false)
	local x3, y3 = tileCenter(3, 5)
	assert_true(ui:handleMobileMapTap(x3, y3), "1st tap on (3,5) consumed as preview")
	assert_eq(ui._map_tap_preview.x, 3)
	assert_eq(ui._map_tap_preview.y, 5)
	assert_eq(ui._map_tap_preview.kind, "walk")
	assert_false(ui:handleMobileMapTap(x3, y3), "2nd tap on same tile (3,5) passes through")
	assert_eq(ui._map_tap_preview, nil, "preview cleared on confirmation")

	-- 1d. Tap different tile switches preview instead of moving
	local ex, ey = tileCenter(7, 5)
	assert_true(ui:handleMobileMapTap(x3, y3), "1st tap (3,5)")
	assert_true(ui:handleMobileMapTap(ex, ey), "tap different tile (7,5) switches preview")
	assert_eq(ui._map_tap_preview.x, 7)
	assert_eq(ui._map_tap_preview.kind, "hostile", "visible hostile classified as hostile")
	assert_false(ui:handleMobileMapTap(ex, ey), "2nd tap on hostile confirms attack")

	-- 1e. Invisible enemy not leaked
	local hx, hy = tileCenter(8, 5)
	assert_true(ui:handleMobileMapTap(hx, hy), "1st tap on invisible enemy tile")
	assert_eq(ui._map_tap_preview.kind, "walk", "invisible enemy NOT leaked as hostile")

	-- 1f. Known trap: 1st AND 2nd tap both blocked (must use D-pad)
	local tx, ty = tileCenter(6, 5)
	assert_true(ui:handleMobileMapTap(tx, ty), "1st tap on known trap blocked")
	assert_eq(ui._map_tap_preview.kind, "trap", "known trap classified as trap")
	assert_true(ui:handleMobileMapTap(tx, ty), "2nd tap on known trap STILL blocked")
	assert_eq(ui._map_tap_preview.kind, "trap")

	-- 1g. Unexplored tile classified as unknown (no terrain leak)
	local ux, uy = tileCenter(10, 10)
	assert_true(ui:handleMobileMapTap(ux, uy), "1st tap on unexplored")
	assert_eq(ui._map_tap_preview.kind, "unknown")

	-- 1h. Auto-clear on turn change, drag start, pinch, long press
	assert_true(ui:handleMobileMapTap(x3, y3))
	game.turn = 11
	assert_false(ui:_isMapTapPreviewValid(ui._map_tap_preview), "preview invalid after turn advance")
	assert_true(ui:handleMobileMapTap(x3, y3), "stale preview requires fresh confirmation")
	ui:onPlaymapTouchDrag(x3, y3, 10, 0, "start")
	assert_eq(ui._map_tap_preview, nil, "drag start clears preview")
	assert_true(ui:handleMobileMapTap(x3, y3))
	ui:onPlaymapPinch(2, x3, y3, 0, 10)
	assert_eq(ui._map_tap_preview, nil, "pinch clears preview")
	assert_true(ui:handleMobileMapTap(x3, y3))
	ui:onPlaymapLongPress(x3, y3)
	assert_eq(ui._map_tap_preview, nil, "long press clears preview")

	-- 1i. Direct mode passes through immediately; disabled mode always consumes
	config.settings.mobile_map_tap_mode = "direct"
	assert_false(ui:handleMobileMapTap(x3, y3), "direct mode passes through on 1st tap")
	config.settings.mobile_map_tap_mode = "disabled"
	assert_true(ui:handleMobileMapTap(x3, y3), "disabled mode swallows tap")
	assert_eq(ui._map_tap_preview, nil, "disabled mode sets no preview")

	-- 1j. B1 integration: execute REAL Game.lua setupMouse playmap callback with non-empty self.target.target table
	local gf = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local gsrc = gf:read("*a"); gf:close()
	local s_idx = assert(gsrc:find("function _M:setupMouse(reset)", 1, true), "Game.lua setupMouse found")
	local e_idx = assert(gsrc:find("\n--- Left mouse click on the map", s_idx, true), "Game.lua setupMouse end found")
	local chunk_src = "local _M = {}\n" .. gsrc:sub(s_idx, e_idx - 1) .. "\nreturn _M.setupMouse"
	local env = setmetatable({
		Map = { display_x = mr.x, display_y = mr.y, viewport = { width = mr.w, height = mr.h }, OBJECT = MapMock.OBJECT, ACTOR = MapMock.ACTOR },
		Shader = { new = function() return { shad = nil } end },
		core = setmetatable({ shader = { allow = function() return false end } }, { __index = _G.core }),
		config = _G.config,
		util = _G.util,
		package = package,
		_t = _G._t,
	}, { __index = _G })
	local realSetupMouse = assert(setfenv(assert(loadstring(chunk_src, "Game.lua:setupMouse")), env))()

	local playmap_mouse = MouseMock.new()
	playmap_mouse.setCurrent = function() end
	local normal_key = KeyBindMock.new()
	local left_clicks, default_moves = 0, 0
	local synth_active = true
	package.loaded["engine.TouchManager"] = { isSynthesizing = function() return synth_active end }
	local fake_game = {
		w = 1707, h = 771, turn = 20,
		mouse = playmap_mouse,
		key = normal_key,
		normal_key = normal_key,
		targetmode_key = KeyBindMock.new(),
		-- B1: non-empty persistent self.target.target table (as created by Target:init), with active=false
		target = { active = false, target = { x = 5, y = 5, entity = player } },
		tooltip = { locked = false },
		tooltipHide = function() end,
		targetMouse = function() return false end,
		mouseLeftClick = function() left_clicks = left_clicks + 1; return false end,
		mouseMiddleClick = function() return false end,
		zone = { wilderness = false },
		level = { map = map, entities = {} },
		uiset = ui,
		dialogs = {},
		player = setmetatable({
			mouseHandleDefault = function() default_moves = default_moves + 1 end,
		}, { __index = player }),
	}
	_G.game = fake_game
	env.game = fake_game
	realSetupMouse(fake_game, true)
	local playmap_z = playmap_mouse:getZone("playmap")
	assert_true(playmap_z ~= nil, "B1: real Game.setupMouse registered playmap zone")

	-- B1 confirm mode: 1st touch tap previews (blocks mouseLeftClick & mouseHandleDefault), 2nd tap passes through
	config.settings.mobile_map_tap_mode = "confirm"
	ui:clearMapTapPreview()
	playmap_z.fct("left", x3, y3, nil, nil, 0, 0, "button")
	assert_eq(left_clicks, 0, "B1 confirm 1st tap blocks mouseLeftClick despite non-empty self.target.target")
	assert_eq(default_moves, 0, "B1 confirm 1st tap blocks mouseHandleDefault")
	assert_true(ui._map_tap_preview ~= nil and ui._map_tap_preview.x == 3, "B1 confirm 1st tap sets preview")

	playmap_z.fct("left", x3, y3, nil, nil, 0, 0, "button")
	assert_eq(left_clicks, 1, "B1 confirm 2nd tap passes through to mouseLeftClick")
	assert_eq(default_moves, 1, "B1 confirm 2nd tap passes through to mouseHandleDefault")

	-- B1 disabled mode: swallows touch tap completely
	config.settings.mobile_map_tap_mode = "disabled"
	playmap_z.fct("left", x3, y3, nil, nil, 0, 0, "button")
	assert_eq(left_clicks, 1, "B1 disabled mode blocks mouseLeftClick")
	assert_eq(default_moves, 1, "B1 disabled mode blocks mouseHandleDefault")

	-- B1 physical mouse (isSynthesizing == false): bypasses mobile map tap guard
	synth_active = false
	playmap_z.fct("left", x3, y3, nil, nil, 0, 0, "button")
	assert_eq(left_clicks, 2, "B1 physical mouse bypasses mobile map tap guard")
	assert_eq(default_moves, 2, "B1 physical mouse reaches mouseHandleDefault")

	-- B1 active targeting (self.target.active == true): does not intercept
	synth_active = true
	fake_game.target.active = true
	playmap_z.fct("left", x3, y3, nil, nil, 0, 0, "button")
	assert_eq(left_clicks, 3, "B1 target.active == true bypasses normal map tap guard")
	fake_game.target.active = false
	config.settings.mobile_map_tap_mode = "confirm"

	-- N194: Minimalist.lua minimap guard checks TouchManager:isSynthesizing()
	local mf = assert(io.open("game/modules/tome/class/uiset/Minimalist.lua", "r"))
	local msrc = mf:read("*a"); mf:close()
	local p_mm = assert(msrc:find("getMapTapMode", 1, true), "Minimalist.lua guards minimap click")
	local mm_ctx = msrc:sub(p_mm, p_mm + 260)
	assert_true(mm_ctx:find("isSynthesizing", 1, true) ~= nil, "N194: Minimalist.lua minimap guard restricts to TouchManager:isSynthesizing()")
	package.loaded["engine.TouchManager"] = nil
end)

-- =========================================================================
-- 2. GameMenu mobile-only priority reorder + "菜单"/"Menu" button text
-- =========================================================================
run_scenario("GameMenu mobile priority reorder (PC unchanged) & Mobile menu button label", function()
	-- Lightweight Dialog/List mocks for GameMenu
	local orig_dialog = package.loaded["engine.ui.Dialog"]
	local orig_list = package.loaded["engine.ui.List"]
	local DialogStub = class.make({})
	function DialogStub:init(title, w, h)
		self.title, self.w, self.h, self.iw, self.ih, self.iy = title, w, h, w - 10, h - 10, 24
		self.font_h = 16
		self.key = KeyBindMock.new()
	end
	function DialogStub:resize() end
	function DialogStub:loadUI() end
	function DialogStub:setFocus() end
	function DialogStub:setupUI() end
	package.loaded["engine.ui.Dialog"] = DialogStub
	package.loaded["engine.ui.List"] = { new = function(t) return t end }
	package.loaded["engine.dialogs.GameMenu"] = nil
	local GameMenu = require "engine.dialogs.GameMenu"

	local tome_actions = {
		"resume",
		{ "Show Achievements", function() end },
		{ "Show known Lore", function() end },
		{ "Show ingredients", function() end },
		{ "Inventory", function() end },
		{ "Character Sheet", function() end },
		{ "Game Options", function() end },
		"keybinds", "language", "video", "sound", "save", "quit", "exit",
	}

	_G.game = { __mod_info = { short_name = "tome" } }

	-- Mobile order (Batch 53): Resume -> Save -> Main Menu -> Exit -> Mobile Settings -> Options -> Inventory/CharSheet/Lore/Ingredients/Achievements
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local gm = GameMenu.new(tome_actions)
	assert_eq(gm.list[1].name, "Resume", "mobile #1 Resume")
	assert_eq(gm.list[2].name, "Save Game", "mobile #2 Save Game")
	assert_eq(gm.list[3].name, "Main Menu", "mobile #3 Main Menu")
	assert_eq(gm.list[4].name, "Exit Game", "mobile #4 Exit Game")
	assert_eq(gm.list[5].name, "移动端设置", "mobile #5 Mobile Settings")
	local n = #gm.list
	assert_eq(gm.list[n - 4].name, "Inventory", "Inventory moved to bottom")
	assert_eq(gm.list[n - 3].name, "Character Sheet", "Character Sheet moved to bottom")
	assert_eq(gm.list[n - 2].name, "Show known Lore", "Lore moved to bottom")
	assert_eq(gm.list[n - 1].name, "Show ingredients", "Ingredients moved to bottom")
	assert_eq(gm.list[n].name, "Show Achievements", "Achievements moved to bottom")

	-- PC desktop order completely unchanged
	mock_mobile = false
	local gm_pc = GameMenu.new(tome_actions)
	assert_eq(gm_pc.list[1].name, "Resume", "PC #1 Resume")
	assert_eq(gm_pc.list[2].name, "Show Achievements", "PC #2 Show Achievements unchanged")
	assert_eq(gm_pc.list[3].name, "Show known Lore", "PC #3 Show known Lore unchanged")
	assert_eq(gm_pc.list[#gm_pc.list].name, "Exit Game", "PC last item Exit Game unchanged")

	-- Mobile.lua menu button renders "菜单" (zh_hans) and "Menu" (en_US), never "≡"
	mock_mobile = true
	drawn_texts = {}
	local ui = Mobile.new()
	ui._has_glyph_font = true
	_G.game = {
		w = 1707, h = 771, turn = 1, dialogs = {},
		player = { x = 1, y = 1, life = 50, max_life = 50, level = 1, money = 0, name = "A" },
		level = { map = { tile_w = 64, tile_h = 64, zoom = 1 }, entities = {} },
	}
	config.settings.locale = "zh_hans"
	ui:drawMobileOverlay()
	local saw_menu_zh, saw_hamburger = false, false
	for _, t in ipairs(drawn_texts) do
		if t == "菜单" then saw_menu_zh = true end
		if t == "≡" then saw_hamburger = true end
	end
	assert_true(saw_menu_zh, "Menu button renders 菜单 in zh_hans")
	assert_false(saw_hamburger, "Menu button no longer renders ≡")

	package.loaded["engine.ui.Dialog"] = orig_dialog
	package.loaded["engine.ui.List"] = orig_list
	package.loaded["engine.dialogs.GameMenu"] = nil
end)

-- =========================================================================
-- 3. Left-rail Buffs/Debuffs enlarged icons, wrapping, and clipping
-- =========================================================================
run_scenario("Left-rail Buff/Debuff layout: enlarged icons in left rail, non-overlapping, wrapped & clipped", function()
	mock_mobile = true
	config.settings.mobile_hud_layout = "sidebar"
	local ui = Mobile.new()
	local L = ui.layout
	assert_true(L.is_sidebar, "sidebar active")
	assert_true(L.buffs_rect ~= nil, "buffs_rect allocated")
	local br = L.buffs_rect
	assert_ge(br.x, L.left_rail.x, "buffs inside left rail horizontally (left)")
	assert_le(br.x + br.w, L.left_rail.x + L.left_rail.w, "buffs inside left rail horizontally (right)")
	assert_ge(br.y, L.tl_rect.y + L.tl_rect.h, "buffs below player card")
	assert_le(br.y + br.h, L.bl_rect.y, "buffs above D-pad / bl_rect")
	assert_ge(br.icon_px, 24, "buff icon size >= 24px")
	if L.places.gamelog.h > 1 then
		assert_ge(L.places.gamelog.y, br.y + br.h, "combat log below buffs_rect (zero overlap)")
	end

	-- Verify wrapping & row clipping via displayBuffs (temp effects on map_effects_rect)
	ui._drawn_effects = {}
	_G.game = {
		player = {
			tmp = { EFF_A = { dur = 3 }, EFF_B = { dur = 2 } },
			tempeffect_def = { EFF_A = { status = "detrimental" }, EFF_B = { status = "beneficial" } },
		},
		mouse = MouseMock.new(),
	}
	ui:displayBuffs(br.scale, br.x, br.y)
	assert_true(#ui._drawn_effects == 2, "temp effects drawn on map_effects_rect strip")
	local er = L.map_effects_rect
	for _, ef in ipairs(ui._drawn_effects) do
		assert_le((ef.x + 40) * er.scale, er.w + 2, "temp effect x stays within map_effects_rect width")
		assert_le((ef.y + 40) * er.scale, er.max_rows * er.icon_px + 2, "temp effect y stays within map_effects_rect rows")
	end

	-- M8: Sustained talent clipping + stale zone unregistration & mutually exclusive stack
	local buff_mouse = MouseMock.new()
	buff_mouse.updateZone = function() return false end
	local drawn_sustains = {}
	local sustain_talents = {}
	for i = 1, 40 do
		local tid = string.format("T_SUST_%02d", i)
		sustain_talents[tid] = { __update_display = false }
		-- Pre-register stale zones to verify clipped sustains get unregistered
		buff_mouse:registerZone(0, 0, 40, 40, function() end, nil, "pbuff" .. tid)
	end
	local fake_player = {
		changed = false,
		sustain_talents = sustain_talents,
		tmp = {},
		tempeffect_def = {},
		getTalentFromId = function(_, tid)
			return {
				name = tid,
				display_entity = { toScreen = function() drawn_sustains[#drawn_sustains + 1] = tid end },
			}
		end,
		getTalentFullDescription = function() return "desc" end,
	}
	buff_mouse:registerZone(0, 0, 40, 40, function() end, nil, "tbuffEFF_STALE")
	local db_game = { w = 1707, h = 771, player = fake_player, mouse = buff_mouse, tooltipDisplayAtMap = function() end }
	_G.game = db_game
	ui.hotkeys_display_icons = { tiles = {} }
	ui.sizes = { buffs = { orient = "down" } }
	ui.pbuff = {}
	ui.tbuff = { stale = { "EFF_STALE", "tbuffEFF_STALE" } }
	ui.computePadding = function() end
	ui:displayBuffs(br.scale, br.x, br.y)
	assert_true(#drawn_sustains > 0 and #drawn_sustains < 40, "M8: sustained talents clipped to buffs_rect height (" .. #drawn_sustains .. "/40)")
	local active_pbuff_zones = 0
	for i = 1, 40 do
		if buff_mouse:getZone(string.format("pbuffT_SUST_%02d", i)) then active_pbuff_zones = active_pbuff_zones + 1 end
	end
	assert_eq(active_pbuff_zones, #drawn_sustains, "M8: clipped sustained talents have stale pbuff zones unregistered")
	assert_true(buff_mouse:getZone("mobile_buff_overflow_sustain") ~= nil, "M8: overflow +N badge registered for clipped sustains")
	assert_eq(buff_mouse:getZone("tbuffEFF_STALE"), nil, "M8: stale tbuff zone unregistered when no temp effects active")

	-- M8: buffs_rect.h == 0 unregisters all remaining sustain buff zones
	br.h = 0
	ui:displayBuffs(br.scale, br.x, br.y)
	local remaining_zones = 0
	for i = 1, 40 do
		if buff_mouse:getZone(string.format("pbuffT_SUST_%02d", i)) then remaining_zones = remaining_zones + 1 end
	end
	assert_eq(remaining_zones, 0, "M8: buffs_rect.h <= 0 unregisters all pbuff zones")
	assert_eq(buff_mouse:getZone("mobile_buff_overflow_sustain"), nil, "M8: buffs_rect.h <= 0 unregisters sustain overflow zone")

	-- M8: Mutually exclusive vertical layout with party + dynamic player card growth
	local resized_log = {}
	local ui2 = Mobile.new()
	ui2.logdisplay = { resize = function(_, _, _, w, h) resized_log[#resized_log + 1] = { w = w, h = h } end }
	local party_game = {
		w = 1707, h = 771, mouse = MouseMock.new(),
		party = { m_list = { { uid = 1 }, { uid = 2 } } },
		player = {
			name = "Hero", level = 10, life = 100, max_life = 100,
			mana = 50, max_mana = 100, stamina = 50, max_stamina = 100,
			equilibrium = 10, vim = 20, max_vim = 40,
			knowTalent = function() return true end,
		},
	}
	_G.game = party_game
	ui2:resetPlaces()
	ui2:_drawPlayerCard(ui2.layout, party_game.player)
	local L2 = ui2.layout
	assert_ge(L2.party_rect.y, L2.player_card.y + L2.player_card.h, "M8: party sits strictly below dynamic player_card")
	assert_ge(L2.buffs_rect.y, L2.party_rect.y + L2.party_rect.h, "M8: buffs sit strictly below party")
	if ui2.places.gamelog.h > 1 then
		assert_ge(ui2.places.gamelog.y, L2.buffs_rect.y + L2.buffs_rect.h, "M8: gamelog sits strictly below buffs after card growth")
		assert_le(ui2.places.gamelog.y + ui2.places.gamelog.h, L2.bl_rect.y, "M8: gamelog stays above bl_rect after card growth")
	end
	assert_le(L2.buffs_rect.y + L2.buffs_rect.h, L2.bl_rect.y, "M8: buffs stay above bl_rect after card growth")

	-- M8 residual: partyOrientStep wraps within party_rect.w (never invades map_rect)
	local px, py = ui2:partyOrientStep("down", L2.party_rect.x, L2.party_rect.y, L2.pf_scale, L2.party_rect.w / L2.pf_scale - 20, 0, 43, 43)
	assert_eq(px, 0, "M8: partyOrientStep wraps x to 0 at party_rect.w")
	assert_eq(py, 43, "M8: partyOrientStep advances row y by 43")

	-- M8 residual: zero-height / hidden party skips Minimalist.displayParty & unregisters stale party* zones
	local party_draw_called = 0
	local orig_min_dp = MinimalistMock.displayParty
	MinimalistMock.displayParty = function() party_draw_called = party_draw_called + 1 end
	party_game.mouse:registerZone(0, 0, 40, 40, function() end, nil, "party1")
	party_game.mouse:registerZone(0, 0, 40, 40, function() end, nil, "party2")
	L2.party_rect.h = 0
	ui2:displayParty(L2.pf_scale, L2.party_rect.x, L2.party_rect.y)
	assert_eq(party_draw_called, 0, "M8: zero-height party_rect skips Minimalist.displayParty")
	assert_eq(party_game.mouse:getZone("party1"), nil, "M8: zero-height party_rect unregisters party1 zone")
	assert_eq(party_game.mouse:getZone("party2"), nil, "M8: zero-height party_rect unregisters party2 zone")
	MinimalistMock.displayParty = orig_min_dp

	-- M8 residual: cramped left rail leaves pills in the map.
	local orig_bl_y = L2.bl_rect.y
	L2.bl_rect.y = L2.player_card.y + L2.player_card.h + 40
	ui2:_syncLeftRailVerticalLayout(L2, L2.player_card.y + L2.player_card.h)
	local placed = Mobile.layoutContextPills({ { id = "pickup", label = "Pick", action = "PICKUP_FLOOR" } }, L2.pill_bounds)
	assert_true(#placed == 1 and placed[1].x >= L2.left_rail.x + L2.left_rail.w, "M8: cramped left rail places pills in dedicated map_rect (zero left-rail overlap)")
	L2.pill_bounds = { area = { x = 0, y = 0, w = 20, h = 20 } }
	local placed_none = Mobile.layoutContextPills({ { id = "pickup", label = "Pick", action = "PICKUP_FLOOR" } }, L2.pill_bounds)
	assert_eq(#placed_none, 0, "M8: when map has no room, pills are hidden instead of overlapping party/buffs")
	L2.bl_rect.y = orig_bl_y
end)

-- =========================================================================
-- 4. Dialog tap-outside dismiss, no floating 'X', opt-outs & running/resting stop
-- =========================================================================
run_scenario("Dialog mobile: no floating X, tap-outside dismiss consumes event, opt-outs & tap-stop preserved", function()
	mock_mobile = true
	package.loaded["engine.ui.Dialog"] = nil
	-- Minimal widget mocks for yesnoPopup
	package.loaded["engine.ui.Button"] = { new = function(t) return { w = 80, h = 34, text = t.text, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = true } end }
	package.loaded["engine.ui.Textzone"] = { new = function(t) return { w = t.width or 200, h = t.height or 40, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = false } end }
	local Dialog = require "engine.ui.Dialog"

	local unregistered = {}
	_G.game = {
		w = 1707, h = 771, dialogs = {},
		registerDialog = function(self, d) self.dialogs[#self.dialogs + 1] = d end,
		unregisterDialog = function(self, d) unregistered[#unregistered + 1] = d end,
	}

	-- 4a. Normal EXIT dialog: no floating X, synthesized touch tap on dialog_bg dismisses & consumes event
	local tm_synth = true
	package.loaded["engine.TouchManager"] = {
		isSynthesizing = function() return tm_synth end,
		cancelAll = function() end,
	}
	local exited = 0
	local d = Dialog.new("Info", 300, 200)
	d.key:addBind("EXIT", function() exited = exited + 1 end)
	d:generate()
	assert_false(d:hasMobileCloseButton(), "floating X disabled on mobile")
	assert_eq(d:getMobileCloseTopInset(), 0, "top inset is 0")
	assert_eq(d.mouse:getZone("dialog_close"), nil, "no dialog_close zone registered")
	assert_true(d:canMobileTapOutsideClose(), "normal EXIT dialog allows tap-outside dismiss")
	local bg = d.mouse:getZone("dialog_bg")
	assert_true(bg ~= nil, "dialog_bg zone exists")
	local consumed = bg.fct("left", 5, 5, nil, nil, 5, 5, "button")
	assert_true(consumed == true, "dialog_bg consumes tap (zero fallthrough)")
	assert_eq(exited, 1, "dialog_bg synthesized touch tap triggered EXIT")

	-- N195: Physical mouse press inside dialog + release outside on dialog_bg must NOT dismiss
	tm_synth = false
	local body = d.mouse:getZone("dialog_body")
	body.fct("left", d.display_x + 10, d.display_y + 10, nil, nil, 10, 10, "button-down")
	local c_drag_out = bg.fct("left", 5, 5, nil, nil, 5, 5, "button")
	assert_true(c_drag_out == true, "N195: still consumes release event")
	assert_eq(exited, 1, "N195: physical mouse drag from inside dialog to outside does NOT dismiss")

	-- N195: Physical mouse press on dialog_bg -> move into dialog_frame -> release on dialog_bg must NOT dismiss
	bg.fct("left", 5, 5, nil, nil, 5, 5, "button-down")
	d.mouse:getZone("dialog_frame").fct("none", d.display_x, d.display_y, 1, 1, 0, 0, "motion")
	bg.fct("left", 5, 5, nil, nil, 5, 5, "button")
	assert_eq(exited, 1, "N195: physical mouse leaving bg into dialog frame clears _mobile_bg_down")

	-- N195: Physical mouse press on dialog_bg + release on dialog_bg DOES dismiss
	bg.fct("left", 5, 5, nil, nil, 5, 5, "button-down")
	bg.fct("left", 5, 5, nil, nil, 5, 5, "button")
	assert_eq(exited, 2, "N195: physical mouse down+up on dialog_bg dismisses dialog")
	tm_synth = true

	-- 4b. no_exit dialog: NOT dismissed, still consumes click
	local d_no = Dialog.new("Locked", 300, 200)
	local no_exited = 0
	d_no.no_exit = true
	d_no.key:addBind("EXIT", function() no_exited = no_exited + 1 end)
	d_no:generate()
	assert_false(d_no:canMobileTapOutsideClose(), "no_exit blocks tap-outside dismiss")
	assert_true(d_no.mouse:getZone("dialog_bg").fct("left", 5, 5, nil, nil, 5, 5, "button") == true, "still consumes click")
	assert_eq(no_exited, 0, "no_exit dialog not dismissed")

	-- 4c. yesnoPopup: NOT dismissed by tap-outside
	local yn_called = 0
	local yn = Dialog:yesnoPopup("Confirm", "Sure?", function() yn_called = yn_called + 1 end)
	assert_false(yn:canMobileTapOutsideClose(), "yesnoPopup blocks tap-outside dismiss")
	assert_true(yn.mouse:getZone("dialog_bg").fct("left", 5, 5, nil, nil, 5, 5, "button") == true, "yesnoPopup consumes click")
	assert_eq(yn_called, 0, "yesnoPopup callback not triggered by tap-outside")

	-- 4d. Running/resting tap-stop dialog: NOT dismissed by dialog_bg, tap-stop fires
	local stopped = 0
	local d_run = Dialog.new("Running...", 240, 80)
	d_run.key:addBind("EXIT", function() end)
	d_run:setMobileTapStop(function() stopped = stopped + 1 end)
	assert_false(d_run:canMobileTapOutsideClose(), "tap-stop dialog blocks generic tap-outside close")
	local stop_z = d_run.mouse:getZone("dialog_mobile_tap_stop")
	assert_true(stop_z ~= nil, "tap-stop zone registered")
	package.loaded["engine.TouchManager"] = { cancelAll = function() end }
	assert_true(stop_z.fct("left", 10, 10, nil, nil, 10, 10, "button") == true, "tap-stop consumes click")
	assert_eq(stopped, 1, "tap-stop callback invoked")
end)

-- =========================================================================
-- 5. Compact landscape LevelupDialog (6 stats in 1 screen, tight rows, wide desc)
-- =========================================================================
run_scenario("LevelupDialog mobile: compact chrome, 6 stats fit without scrolling, wider desc", function()
	mock_mobile = true
	package.loaded["mod.dialogs.LevelupDialog"] = nil
	package.loaded["engine.ui.Button"] = {
		new = function(t)
			local w = t.width or (math.max(40, #(tostring(t.text or "")) * 7 + 14))
			local h = t.height or 34
			return { w = w, h = h, text = t.text, disabled = false, generate = function() end, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = true }
		end,
	}
	package.loaded["engine.ui.Checkbox"] = { new = function(t) return { w = 90, h = 32, checked = t.default, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = true } end }
	package.loaded["engine.ui.Separator"] = { new = function() return { w = 8, h = 200, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = false } end }
	package.loaded["engine.ui.Empty"] = { new = function(t) return { w = t.width or 0, h = t.height or 0, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = false } end }
	package.loaded["engine.ui.Textzone"] = { new = function(t) return { w = t.width or 200, h = t.height or 24, text = t.text, generate = function() end, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = false } end }
	package.loaded["engine.ui.TextzoneList"] = { new = function(t) return { w = t.width or 200, h = t.height or 200, erase = function() end, switchItem = function() end, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = false } end }
	package.loaded["engine.ui.Dialog"] = require "engine.ui.Dialog"
	package.loaded["engine.Birther"] = { birth_descriptor_def = {} }
	package.loaded["mod.dialogs.elements.TalentTrees"] = {
		new = function(t)
			local icon_s = t.icon_size or 48
			local frame_s = t.frame_size or (icon_s + 2)
			local row_gap = t.row_gap or 12
			local hdr_h = t.header_min_h or 0
			local max_h = 0
			for i = 1, #(t.tree or {}) do
				local tr = t.tree[i]
				local dy = (tr.text_status and math.max(20, hdr_h) or 0) + frame_s + 16 + row_gap
				max_h = max_h + dy
			end
			return {
				w = t.width, h = t.height, icon_size = icon_s, frame_size = frame_s,
				row_gap = row_gap, header_min_h = hdr_h, max_h = max_h,
				tree = t.tree, setFocus = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), can_focus = true,
				redrawAllItems = function() end,
			}
		end,
	}

	local stats_def = {}
	for i = 1, 6 do stats_def[i] = { name = "Stat" .. i, short_name = "ST" .. i, description = "desc" } end
	local actor = {
		name = "Hero", level = 12,
		getName = function(self) return self.name end,
		clone = function(self) return { stats = { 10, 10, 10, 10, 10, 10 }, inc_stats = { 0, 0, 0, 0, 0, 0 }, talents = {}, talents_types = {}, talents_types_mastery = {}, last_learnt_talents = { class = {}, generic = {} } } end,
		stats_def = stats_def,
		stats = { 10, 10, 10, 10, 10, 10 },
		inc_stats = { 0, 0, 0, 0, 0, 0 },
		unused_stats = 3, unused_talents = 2, unused_generics = 1, unused_talents_types = 1, unused_prodigies = 0,
		inscriptions_slots_added = 0,
		talents = {}, talents_types = {}, talents_types_mastery = {}, talents_types_def = {},
		getStat = function(self, id) return self.stats[id] or 10 end,
		isStatMax = function() return false end,
		getTalentFromId = function() return nil end,
	}
	_G.game = {
		w = 1707, h = 771, dialogs = {},
		uiset = { hotkeys_display_icons = {} },
		registerDialog = function() end,
		unregisterDialog = function() end,
	}
	-- Override generateList so we test layout directly with 6 stats + 8 class trees
	local LevelupDialog = require "mod.dialogs.LevelupDialog"
	LevelupDialog.generateList = function(self)
		self.tree_stats = {}
		for i = 1, 6 do
			self.tree_stats[i] = { shown = true, nodes = { { stat = i, name = "S" .. i } } }
		end
		self.ctree, self.gtree = {}, {}
		for i = 1, 8 do
			self.ctree[i] = { shown = true, text_status = { h = 16 }, nodes = { { talent = "T" .. i } } }
			self.gtree[i] = { shown = true, text_status = { h = 16 }, nodes = { { talent = "G" .. i } } }
		end
	end

	local d = LevelupDialog.new(actor)
	assert_true(d.title:find("Hero") and d.title:find("12"), "mobile title identifies actor and level")
	assert_true(d.mobile_layout ~= nil, "mobile_layout recorded")
	local ml = d.mobile_layout
	assert_eq(ml.row_gap, 6, "compact row_gap = 6 (was 16)")
	assert_le(d.c_stat.max_h, ml.body_h, string.format("all 6 stats fit in body_h without scrolling (%d <= %d)", d.c_stat.max_h, ml.body_h))
	assert_ge(ml.desc_w, 400, "c_desc receives generous reclaimed width (" .. tostring(ml.desc_w) .. ")")
	local one_tree_h = math.max(20, ml.hdr_h) + (ml.icon_s + 2) + 16 + ml.row_gap
	local visible_rows = ml.body_h / one_tree_h
	assert_ge(visible_rows, 5.0, string.format("at least 5 talent tree rows visible (got %.2f)", visible_rows))
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
