-- Batch 31a regression tests:
--   - Mobile settings panel persistence, round-trip load, immediate effects, reset popup
--   - mobile_hud_scale (0.88 / 1.0 / 1.12) scaling & zero overlap
--   - mobile_edge_mode (cutout vs safe) in util.getHudSafeArea
--   - mobile_long_press_ms in TouchManager
--   - mobile_list_density (36/42/48 dp) in util.getMobileListDensityDp & List/ListColumns/TreeList
--   - util.haptic (default off, Android-only, Mobile CAST/long-press, LevelupDialog +/-)
--   - zh_hans labels vs en_US (Birther, LevelupDialog, MobileInspectCard, GameOptions, GameMenu)
--   - N148: same-frame targeting info_rect before computeOffscreenIndicators
--   - N149: fail-closed MobileInspectCard.isActorStrictlyVisible (incl. callable table map.seens) & runAction(move/more) with map==nil
--   - PC desktop parity: no Mobile tab in GameOptions, no Mobile Settings in GameMenu

local orig_exit = os.exit
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed, failed = 0, 0
local function assert_eq(a, b, msg)
	if a ~= b then error((msg or "assert_eq") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function assert_true(v, msg)
	if not v then error((msg or "assert_true") .. ": expected truthy, got " .. tostring(v), 2) end
end
local function assert_false(v, msg)
	if v then error((msg or "assert_false") .. ": expected falsy, got " .. tostring(v), 2) end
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

-- Globals & mocks
local mock_translations = {}
_G._t = function(s) return mock_translations[s] or s end
string.tformat = string.format
string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
string.toTString = function(s) return s end
_G.tstring = function(t) return setmetatable(t or {}, { __index = { toString = function() return "" end } }) end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	LIGHT_BLUE = { r = 128, g = 180, b = 255 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

local mock_platform = "Android"
local mock_scale = 2.625
local mock_win_w, mock_win_h = 1714, 771
local mock_safe_ret = { 87, 91, 1571, 620, 87, 91, 56, 60, 87, 0, 1627, 771 }
local vibrate_calls = {}
local now_ms = 1000
local saved_settings = {}
local registered_dialogs = {}
local unregistered_dialogs = {}
local last_yesno = nil

_G.config = { settings = { screen_zoom = 1.40, mobile_ui = true, tome = {} } }
_G.core = {
	game = {
		getPlatform = function() return mock_platform end,
		getTime = function() return now_ms end,
		vibrate = function(kind)
			vibrate_calls[#vibrate_calls + 1] = kind
			return true
		end,
		resetLocale = function() end,
		stdout_write = function() end,
	},
	display = {
		size = function() return mock_win_w, mock_win_h, false, false, mock_win_w * 1.4, mock_win_h * 1.4, mock_win_w * 1.4, mock_win_h * 1.4 end,
		getSafeArea = function() return unpack(mock_safe_ret) end,
		getDisplayScale = function() return mock_scale end,
		drawQuad = function() end,
		newSurface = function(w, h)
			return setmetatable({ w = w or 1, h = h or 1, glTexture = function() return { toScreenFull = function() end }, 1, 1 end, erase = function() end, getSize = function() return w or 1, h or 1 end }, { __index = {} })
		end,
		newFont = function()
			local f = {
				_style = "normal",
				lineSkip = function() return 18 end,
				size = function(_, s) return #tostring(s or "") * 8, 18 end,
				simplesize = function(_, s) return #tostring(s or "") * 8, 18 end,
				getStyle = function(self) return self._style end,
				setStyle = function(self, st) self._style = st end,
				draw = function(_, s) return { { w = #tostring(s or "") * 8, h = 16, _tex_w = 1, _tex_h = 1, _tex = { toScreenFull = function() end } } } end,
			}
			return setmetatable({}, { __index = f })
		end,
		drawStringBlendedNewSurface = function()
			return { glTexture = function() return { toScreenFull = function() end } end, getSize = function() return 40, 18 end }
		end,
	},
	mouse = {
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
	},
	key = {},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
	},
}

_G.util = {}
local lpeg_pat = {}
setmetatable(lpeg_pat, {
	__add = function() return lpeg_pat end,
	__sub = function() return lpeg_pat end,
	__mul = function() return lpeg_pat end,
	__div = function() return lpeg_pat end,
	__pow = function() return lpeg_pat end,
	__unm = function() return lpeg_pat end,
	__mod = function() return lpeg_pat end,
})
package.loaded["lpeg"] = setmetatable({ match = function() return nil end }, { __index = function() return function() return lpeg_pat end end })
_G.lpeg = package.loaded["lpeg"]
_G.fs = { exists = function() return false end, list = function() return {} end, getPathSeparator = function() return "/" end }
_G.rng = {}
_G.engine = { homepath = "/tmp/fake" }
_G.profile = { mod = {}, generic = {} }
require "engine.class"
require "engine.utils"
string.toTString = function(s) return s end
os.exit = orig_exit

-- Minimal stubs for UI widgets & game
local layout_refresh_count = 0
_G.game = {
	w = 1280,
	h = 720,
	__mod_info = { short_name = "tome" },
	uiset = {
		dpad_visible = true,
		applyMobileLayout = function(self, resync)
			layout_refresh_count = layout_refresh_count + 1
			self._last_resync = resync
		end,
		isTabletScreen = function() return false end,
	},
	saveSettings = function(_, name, data)
		saved_settings[name] = data
	end,
	registerDialog = function(_, d)
		registered_dialogs[#registered_dialogs + 1] = d
	end,
	unregisterDialog = function(_, d)
		unregistered_dialogs[#unregistered_dialogs + 1] = d
	end,
	key = { triggerVirtual = function() end },
	targetmode_key = { triggerVirtual = function() end },
	player = { x = 5, y = 5, canSee = function() return true end },
	level = nil,
}

local function make_ui_stub()
	local cls = {}
	cls.__index = cls
	function cls.new(t)
		local o = {}
		for k, v in pairs(t or {}) do o[k] = v end
		o.w = o.w or o.width or 100
		o.h = o.h or o.height or 30
		o.mouse = { registerZone = function() end, unregisterZone = function() end }
		function o:drawItem() end
		function o:generate() end
		function o:redrawAllItems() end
		function o:erase() end
		function o:switchItem() end
		return setmetatable(o, cls)
	end
	return cls
end

local DialogStub = {}
DialogStub.__index = DialogStub
function DialogStub:init(title, w, h)
	self.title = title
	self.w = w or 400
	self.h = h or 300
	self.iw = self.w - 20
	self.ih = self.h - 40
	self.font_h = 16
	self.key = { addBinds = function() end, addBind = function() end }
	self.mouse = { registerZone = function() end, unregisterZone = function() end, reset = function() end }
end
function DialogStub:loadUI(t) self.uis = t end
function DialogStub:setFocus(u) self._focused = u end
function DialogStub:setupUI() self._setup = true end
function DialogStub:replaceUI(old, new)
	for i, u in ipairs(self.uis or {}) do
		if u.ui == old then u.ui = new end
	end
end
function DialogStub:triggerHook() end
function DialogStub:yesnoPopup(title, text, fct)
	last_yesno = { title = title, text = text, fct = fct }
	return last_yesno
end
function DialogStub:listPopup(title, desc, list, pw, ph, fct)
	return { title = title, desc = desc, list = list, fct = fct }
end
function DialogStub:subtleMessage() end
function DialogStub:simplePopup() end
function DialogStub:simpleLongPopup() end

local captured_tabs
local selected_tab
local TabsStub = {}
function TabsStub.new(t)
	captured_tabs = t.tabs
	local obj = { tabs = t.tabs, on_change = t.on_change, h = 30 }
	function obj:select(kind)
		selected_tab = kind
		if self.on_change then self.on_change(kind) end
	end
	if t.tabs and t.tabs[1] then obj:select(t.tabs[1].kind) end
	return obj
end

package.loaded["engine.ui.Dialog"] = DialogStub
package.loaded["engine.ui.Base"] = { drawFrame = function() end, new = make_ui_stub().new }
package.loaded["engine.ui.Tabs"] = TabsStub
package.loaded["engine.ui.Separator"] = make_ui_stub()
package.loaded["engine.ui.Textzone"] = make_ui_stub()
package.loaded["engine.ui.TextzoneList"] = make_ui_stub()
package.loaded["engine.ui.UIContainer"] = make_ui_stub()
package.loaded["engine.ui.Button"] = make_ui_stub()
package.loaded["engine.ui.Checkbox"] = make_ui_stub()
package.loaded["engine.ui.Dropdown"] = make_ui_stub()
package.loaded["engine.ui.Textbox"] = make_ui_stub()
package.loaded["engine.ui.ImageList"] = make_ui_stub()
package.loaded["engine.ui.Empty"] = make_ui_stub()
package.loaded["engine.ui.Slider"] = make_ui_stub()
package.loaded["engine.ui.TreeList"] = make_ui_stub()
package.loaded["engine.ui.List"] = make_ui_stub()
package.loaded["engine.ui.ListColumns"] = make_ui_stub()
package.loaded["engine.dialogs.GetQuantity"] = make_ui_stub()
package.loaded["engine.dialogs.GetQuantitySlider"] = make_ui_stub()
package.loaded["engine.dialogs.VideoOptions"] = make_ui_stub()
package.loaded["engine.dialogs.AudioOptions"] = make_ui_stub()
package.loaded["engine.FontPackage"] = { getFont = function() return "/data/font/DroidSans.ttf", 16 end }
package.loaded["engine.Map"] = { ACTOR = 1, OBJECT = 2, TRAP = 3, TERRAIN = 4 }
package.loaded["engine.HotkeysIconsDisplay"] = make_ui_stub()
package.loaded["engine.DamageType"] = {}
package.loaded["engine.NameGenerator"] = {}
package.loaded["engine.NameGenerator2"] = {}
package.loaded["engine.Savefile"] = {}
package.loaded["engine.Module"] = {}
package.loaded["engine.Tiles"] = {}
package.loaded["engine.Particles"] = {}
package.loaded["engine.CharacterVaultSave"] = {}
package.loaded["engine.Entity"] = {}
package.loaded["engine.Birther"] = { birth_descriptor_def = {}, __index = DialogStub }
package.loaded["mod.dialogs.GraphicMode"] = { tiles_packs = {}, new = make_ui_stub().new }
package.loaded["mod.dialogs.elements.TalentTrees"] = make_ui_stub()
package.loaded["mod.dialogs.elements.StatusBox"] = make_ui_stub()
package.loaded["mod.dialogs.OptionTree"] = make_ui_stub()
package.loaded["mod.class.Object"] = {}
_G.mod = { class = { interface = { TooltipsData = {} } } }
package.loaded["mod.class.uiset.Minimalist"] = { init = function() end }

local orig_dofile = _G.dofile
_G.dofile = function(path)
	if path == "/mod/settings.lua" then return end
	return orig_dofile(path)
end

local function load_cfg_string(src)
	local env = {}
	local fn = assert(loadstring(src, "=cfg"))
	setfenv(fn, env)
	fn()
	return env
end

local function overlaps(a, b)
	if not a or not b then return false end
	return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

-- =========================================================================
-- 1. util.isZhHans, util.haptic, util.getMobileListDensityDp, mobile_edge_mode
-- =========================================================================
test("util helpers: isZhHans, haptic (default off / Android-only), list density, edge mode", function()
	config.settings = { screen_zoom = 1.40, mobile_ui = true, tome = {} }
	assert_false(util.isZhHans(), "nil locale -> false")
	config.settings.locale = "en_US"
	assert_false(util.isZhHans(), "en_US -> false")
	config.settings.locale = "zh_hant"
	assert_false(util.isZhHans(), "zh_hant -> false")
	config.settings.locale = "zh_hans"
	assert_true(util.isZhHans(), "zh_hans -> true")

	-- haptic
	vibrate_calls = {}
	mock_platform = "Android"
	assert_false(util.haptic(1), "haptic default off on Android")
	assert_eq(#vibrate_calls, 0)
	config.settings.mobile_haptics = true
	assert_true(util.haptic(2), "haptic fires on Android when enabled")
	assert_eq(#vibrate_calls, 1)
	assert_eq(vibrate_calls[1], 2)
	mock_platform = "Linux"
	assert_false(util.haptic(1), "haptic never fires on Linux desktop")
	assert_eq(#vibrate_calls, 1)
	mock_platform = "Android"

	-- list density
	config.settings.mobile_list_density = nil
	assert_eq(util.getMobileListDensityDp(), 36, "default density 36dp")
	config.settings.mobile_list_density = "compact"
	assert_eq(util.getMobileListDensityDp(), 32, "compact density 32dp")
	config.settings.mobile_list_density = "comfortable"
	assert_eq(util.getMobileListDensityDp(), 42, "comfortable density 42dp")

	-- edge mode: cutout vs safe
	config.settings.mobile_edge_mode = "cutout"
	local s_cut = util.getHudSafeArea()
	assert_true(s_cut.y < 20, "cutout mode stays near top edge")
	config.settings.mobile_edge_mode = "safe"
	local s_safe = util.getHudSafeArea()
	assert_eq(s_safe.y, 91, "safe mode returns full safe area y=91")
	assert_eq(s_safe.h, 620, "safe mode returns full safe area h=620")
end)

-- =========================================================================
-- 2. TouchManager respects config.settings.mobile_long_press_ms
-- =========================================================================
test("TouchManager: mobile_long_press_ms overrides default 380ms immediately", function()
	local TouchManager = require "engine.TouchManager"
	TouchManager.long_press_ms = 380
	config.settings = { screen_zoom = 1.40, mobile_ui = true }
	assert_eq(TouchManager:getLongPressMs(), 380, "default 380ms")
	config.settings.mobile_long_press_ms = 300
	assert_eq(TouchManager:getLongPressMs(), 300, "300ms setting")
	config.settings.mobile_long_press_ms = 500
	assert_eq(TouchManager:getLongPressMs(), 500, "500ms setting")

	-- Exercise TouchManager:update trigger timing at 300ms
	local fired = 0
	config.settings.mobile_long_press_ms = 300
	TouchManager.fingers = {
		["1:1"] = {
			state = "PENDING_TAP",
			start_t = 1000,
			x = 50, y = 50,
			target = { on_long_press = function() fired = fired + 1 end },
		},
	}
	TouchManager:update(1299)
	assert_eq(fired, 0, "does not fire before 300ms")
	TouchManager:update(1300)
	assert_eq(fired, 1, "fires at 300ms")

	-- Invalid values fall back safely
	config.settings.mobile_long_press_ms = 0/0
	assert_eq(TouchManager:getLongPressMs(), 380, "NaN falls back")
	config.settings.mobile_long_press_ms = 50
	assert_eq(TouchManager:getLongPressMs(), 380, "below 150 falls back")
	TouchManager.fingers = {}
end)

-- =========================================================================
-- 3. GameOptions Mobile tab: 8 items, persistence, reload, reset, PC hidden
-- =========================================================================
test("GameOptions Mobile tab: persistence, round-trip load, reset popup, PC isolation", function()
	local GameOptions = require "mod.dialogs.GameOptions"
	local orig_gen_ui = GameOptions.generateListUi
	GameOptions.generateListUi = function(self) self.list = {} end
	saved_settings = {}
	layout_refresh_count = 0
	config.settings = { screen_zoom = 1.40, mobile_ui = true, locale = "zh_hans", tome = {} }
	mock_platform = "Android"

	-- Open directly to "mobile" tab
	local d = GameOptions.new("mobile")
	assert_eq(selected_tab, "mobile", "initial_tab selects mobile tab")
	assert_eq(d.current_tab, "mobile")
	local mob_tab
	for _, t in ipairs(captured_tabs) do if t.kind == "mobile" then mob_tab = t end end
	assert_true(mob_tab ~= nil, "mobile tab present")
	assert_eq(mob_tab.id, "mobile", "mobile tab id == mobile")
	assert_eq(mob_tab.title, "移动端", "mobile tab zh_hans title")
	assert_eq(#d.list, 23, "23 mobile settings items on Android (incl. persistent minimap, hotbar grid size, hotkey pages, map quality, monster inspect style, HUD layout, map tap move, move control, autofight HP, export log, export saves & import saves)")

	local by_id = {}
	for _, it in ipairs(d.list) do by_id[it.id] = it end

	-- 1. HUD scale: 1.0 -> 1.12 -> 0.88
	assert_eq(by_id.mobile_hud_scale.status(), "标准 (1.0)")
	by_id.mobile_hud_scale.fct(by_id.mobile_hud_scale)
	assert_eq(config.settings.mobile_hud_scale, 1.12)
	assert_eq(by_id.mobile_hud_scale.status(), "偏大 (1.12)")
	by_id.mobile_hud_scale.fct(by_id.mobile_hud_scale)
	assert_eq(config.settings.mobile_hud_scale, 0.88)
	assert_eq(by_id.mobile_hud_scale.status(), "紧凑 (0.88)")
	assert_eq(layout_refresh_count, 2, "HUD scale refreshes layout immediately")

	-- 2. D-pad visible: true -> false
	assert_eq(game.uiset.dpad_visible, true)
	by_id.mobile_dpad_visible.fct(by_id.mobile_dpad_visible)
	assert_eq(config.settings.mobile_dpad_visible, false)
	assert_eq(game.uiset.dpad_visible, false)

	-- 2a. Persistent Minimap toggle & persistence (Batch 77: defaults OFF on phone, toggles ON)
	assert_true(by_id.mobile_show_minimap ~= nil, "Batch 77: mobile_show_minimap setting present")
	assert_eq(by_id.mobile_show_minimap.status(), "关闭", "Batch 77: mobile_show_minimap defaults OFF on phone")
	local size, old = core.display.size, game.uiset.no_minimap
	game.uiset.no_minimap = nil
	for _, short in ipairs({599, 600}) do
		local scale = util.getDisplayScale()
		core.display.size = function() return 1280, 720, false, false, 1800, (1199 - short) * scale, 1800, short * scale end
		assert_eq(by_id.mobile_show_minimap.status(), short == 600 and "开启" or "关闭", "physical short side decides default")
	end
	core.display.size, game.uiset.no_minimap = size, old
	-- R2-N2: Switching HUD Layout while mobile_show_minimap == nil immediately redraws mobile_show_minimap row
	local redrawn_ids = {}
	local orig_draw_item = d.c_list.drawItem
	d.c_list.drawItem = function(self_list, it)
		if it and it.id then redrawn_ids[it.id] = (redrawn_ids[it.id] or 0) + 1 end
		if orig_draw_item then return orig_draw_item(self_list, it) end
	end
	by_id.mobile_hud_layout.fct(by_id.mobile_hud_layout) -- auto -> sidebar
	assert_eq(config.settings.mobile_hud_layout, "sidebar", "R2-N2: HUD layout cycled to sidebar")
	assert_true((redrawn_ids.mobile_show_minimap or 0) >= 1,
		"R2-N2: HUD Layout switch redraws mobile_show_minimap row when auto")
	assert_true((redrawn_ids.mobile_hotbar_layout or 0) >= 1,
		"Batch 78: HUD Layout switch redraws mobile_hotbar_layout row")
	assert_eq(by_id.mobile_show_minimap.status(), "关闭",
		"R2-N2: sidebar default reflects Persistent Minimap OFF immediately")
	-- Cycle back sidebar -> floating -> auto so subsequent round-trip assertions match baseline
	by_id.mobile_hud_layout.fct(by_id.mobile_hud_layout)
	by_id.mobile_hud_layout.fct(by_id.mobile_hud_layout)
	d.c_list.drawItem = orig_draw_item
	-- Batch 78: verify mobile_hotbar_layout & mobile_hotkey_pages options present and cycle cleanly
	assert_true(by_id.mobile_hotbar_layout ~= nil and by_id.mobile_hotkey_pages ~= nil,
		"Batch 78: hotbar grid size & hotkey pages settings present")
	by_id.mobile_hotbar_layout.fct(by_id.mobile_hotbar_layout)
	assert_eq(config.settings.mobile_hotbar_layout, "large", "Batch 78: hotbar_layout cycles standard -> large")
	by_id.mobile_hotkey_pages.fct(by_id.mobile_hotkey_pages)
	assert_eq(config.settings.mobile_hotkey_pages, 8, "Batch 78: hotkey_pages cycles 7 -> 8")
	assert_true(type(saved_settings["mobile_settings"]) == "string"
		and saved_settings["mobile_settings"]:find('mobile_hotbar_layout = "large"', 1, true) ~= nil
		and saved_settings["mobile_settings"]:find("mobile_hotkey_pages = 8", 1, true) ~= nil,
		"Batch 78: hotbar_layout & hotkey_pages persisted in mobile_settings")
	-- Cycle back to defaults so reset assertions remain clean
	config.settings.mobile_hotbar_layout = "standard"
	config.settings.mobile_hotkey_pages = 7
	by_id.mobile_show_minimap.fct(by_id.mobile_show_minimap)
	assert_eq(config.settings.mobile_show_minimap, true, "Batch 77: mobile_show_minimap toggles ON in config")
	assert_eq(game.uiset.no_minimap, false, "Batch 77: mobile_show_minimap syncs game.uiset.no_minimap")
	assert_eq(by_id.mobile_show_minimap.status(), "开启", "Batch 77: mobile_show_minimap status updates to ON")
	assert_true(type(saved_settings["mobile_settings"]) == "string"
		and saved_settings["mobile_settings"]:find("mobile_show_minimap = true", 1, true) ~= nil,
		"Batch 77: mobile_show_minimap serialized in mobile_settings")

	-- 3. Long-press: 380 -> 500 -> 300
	by_id.mobile_long_press_ms.fct(by_id.mobile_long_press_ms)
	assert_eq(config.settings.mobile_long_press_ms, 500)
	assert_eq(require("engine.TouchManager").long_press_ms, 500)

	-- 4. Edge mode: cutout -> safe
	by_id.mobile_edge_mode.fct(by_id.mobile_edge_mode)
	assert_eq(config.settings.mobile_edge_mode, "safe")

	-- 5. List density: standard -> comfortable
	by_id.mobile_list_density.fct(by_id.mobile_list_density)
	assert_eq(config.settings.mobile_list_density, "comfortable")

	-- 6. Haptics: false -> true
	by_id.mobile_haptics.fct(by_id.mobile_haptics)
	assert_eq(config.settings.mobile_haptics, true)

	-- 7. Screen zoom: auto -> 1.20 (M1: pending only; runtime config.settings.screen_zoom stays 1.40)
	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	assert_eq(by_id.screen_zoom.status(), "自动")
	by_id.screen_zoom.fct(by_id.screen_zoom)
	assert_eq(config.settings.screen_zoom, 1.40, "M1: runtime screen_zoom unchanged")
	assert_eq(config.settings.screen_zoom_user_set, nil, "M1: runtime screen_zoom_user_set unchanged")
	assert_eq(config._pending_screen_zoom, 1.20, "M1: pending zoom stored")
	assert_eq(config._pending_screen_zoom_user_set, true, "M1: pending user_set stored")
	assert_eq(by_id.screen_zoom.status(), "1.20")

	local refresh_before = layout_refresh_count
	for _, id in ipairs({"mobile_hud_handedness", "mobile_hud_zra_anchor", "mobile_hud_context_anchor"}) do
		config.settings[id] = "invalid"
		by_id[id].fct(by_id[id])
	end
	assert_eq(layout_refresh_count, refresh_before + 3, "HUD preferences rebuild immediately")
	game.uiset.effective_zra_anchor = "bottom_right"
	assert_eq(by_id.mobile_hud_zra_anchor.status(), "左上 (当前回退: 右下)")
	game.uiset.effective_zra_anchor = nil

	-- Round-trip reload of saved mobile_settings.cfg & screen_zoom.cfg
	local reloaded = load_cfg_string(assert(saved_settings.mobile_settings, "mobile_settings saved"))
	assert_eq(reloaded.mobile_hud_scale, 0.88)
	assert_eq(reloaded.mobile_hud_handedness, "left")
	assert_eq(reloaded.mobile_hud_zra_anchor, "top_left")
	assert_eq(reloaded.mobile_hud_context_anchor, "map_bottom_right")
	assert_eq(reloaded.mobile_dpad_visible, false)
	assert_eq(reloaded.mobile_long_press_ms, 500)
	assert_eq(reloaded.mobile_edge_mode, "safe")
	assert_eq(reloaded.mobile_list_density, "comfortable")
	assert_eq(reloaded.mobile_haptics, true)
	local reloaded_zoom = load_cfg_string(assert(saved_settings.screen_zoom, "screen_zoom saved"))
	assert_true(math.abs(reloaded_zoom.screen_zoom - 1.20) < 0.001)
	assert_eq(reloaded_zoom.screen_zoom_user_set, true)

	-- 8. Reset defaults: cancel first, then confirm
	last_yesno = nil
	by_id.mobile_reset_defaults.fct()
	assert_true(last_yesno ~= nil, "reset opens yesnoPopup")
	last_yesno.fct(false)
	assert_eq(config.settings.mobile_hud_scale, 0.88, "cancel keeps modified settings")
	last_yesno.fct(true)
	assert_eq(config.settings.mobile_hud_handedness, "right")
	assert_eq(config.settings.mobile_hud_zra_anchor, "auto")
	assert_eq(config.settings.mobile_hud_context_anchor, "auto")
	assert_eq(config.settings.mobile_hud_scale, 1.0)
	assert_eq(config.settings.mobile_dpad_visible, nil)
	assert_eq(config.settings.mobile_long_press_ms, 380)
	assert_eq(config.settings.mobile_edge_mode, "cutout")
	assert_eq(config.settings.mobile_list_density, "standard")
	assert_eq(config.settings.mobile_haptics, false)
	assert_eq(config.settings.screen_zoom, 1.40, "M1: reset keeps runtime screen_zoom unchanged")
	assert_eq(config.settings.screen_zoom_user_set, nil, "M1: reset keeps runtime user_set unchanged")
	assert_eq(config._pending_screen_zoom_user_set, false, "M1: pending reset to auto")
	assert_eq(config._pending_screen_zoom, nil, "M1: pending zoom cleared")
	assert_eq(game.uiset.dpad_visible, true, "phone default dpad restored")
	assert_eq(config.settings.mobile_show_minimap, nil, "reset restores automatic minimap")
	assert_eq(by_id.mobile_show_minimap.status(), "关闭", "reset shows phone default")
	local r_zoom = load_cfg_string(saved_settings.screen_zoom)
	assert_eq(r_zoom.screen_zoom_user_set, false)
	assert_eq(r_zoom.screen_zoom, nil, "M1: saved auto screen_zoom.cfg has no residual manual multiplier")

	-- PC desktop: no mobile tab, switchTo("mobile") falls back to "ui"
	mock_platform = "Linux"
	config.settings.mobile_ui = false
	config.settings.tome = { gfx = { tiles = "shockbolt", size = "64x64" }, smooth_move = 3, fonts = { type = "fantasy", size = "normal" }, ui_theme3 = "metal", uiset_mode = "Minimalist", save_zone_levels = false, show_cloak_hoods = true }
	local d_pc = GameOptions.new("mobile")
	local has_mob = false
	for _, t in ipairs(captured_tabs) do if t.kind == "mobile" then has_mob = true end end
	assert_false(has_mob, "PC desktop hides mobile tab")
	assert_eq(d_pc.current_tab, "ui", "PC desktop stays on ui")
	d_pc:switchTo("mobile")
	assert_eq(d_pc.current_tab, "ui", "PC desktop redirects switchTo('mobile') to ui")
	GameOptions.generateListUi = orig_gen_ui
	mock_platform = "Android"
	config.settings.mobile_ui = true
end)

-- =========================================================================
-- 4. GameMenu Mobile Settings shortcut (mobile tome only, PC & boot hidden)
-- =========================================================================
test("GameMenu: Mobile Settings shortcut in tome on mobile, hidden on PC/boot", function()
	local GameMenu = require "engine.dialogs.GameMenu"
	registered_dialogs = {}
	mock_platform = "Android"
	config.settings = { mobile_ui = true, locale = "zh_hans", tome = {} }
	game.__mod_info = { short_name = "tome" }

	local m = GameMenu.new({ "resume", "video", "save" })
	assert_eq(m.list[1].name, "Resume", "zh_hans Resume first")
	assert_eq(m.list[2].name, "Save Game", "zh_hans Save Game prioritized after Resume")
	assert_eq(m.list[3].name, "移动端设置", "zh_hans Mobile Settings after Save")

	config.settings.locale = "en_US"
	local m_en = GameMenu.new({
		"resume", "video", "keybinds", "save",
		{ "Toggle D-Pad", function() end, key = "mobile_dpad" },
		{ "Persistent Minimap: Off", function() end, key = "mobile_minimap" },
		{ "Map Zoom (100%)", function() end, key = "mobile_map_zoom" },
	})
	assert_eq(m_en.list[2].name, "Save Game", "en_US Save Game prioritized after Resume")
	assert_eq(m_en.list[3].name, "Mobile Settings", "en_US Mobile Settings after Save")
	local pos = {}
	for idx, it in ipairs(m_en.list) do
		if it._key then pos[it._key] = idx end
	end
	assert_true(pos.mobile_dpad and pos.mobile_minimap and pos.mobile_map_zoom and pos.video
		and pos.mobile_dpad < pos.mobile_minimap
		and pos.mobile_minimap < pos.mobile_map_zoom
		and pos.mobile_map_zoom < pos.video,
		"R2-N1: real GameMenu.new orders mobile_dpad < mobile_minimap < mobile_map_zoom < video")

	-- Boot module does not auto-insert
	game.__mod_info = { short_name = "boot" }
	local m_boot = GameMenu.new({ "resume", "video" })
	for _, it in ipairs(m_boot.list) do
		assert_true(it.name ~= "Mobile Settings", "boot menu omits Mobile Settings")
	end

	-- PC desktop does not insert (even if explicitly passed)
	game.__mod_info = { short_name = "tome" }
	mock_platform = "Linux"
	config.settings.mobile_ui = false
	local m_pc = GameMenu.new({ "resume", "mobile_settings", "video" })
	for _, it in ipairs(m_pc.list) do
		assert_true(it.name ~= "Mobile Settings", "PC desktop omits Mobile Settings")
	end
	mock_platform = "Android"
	config.settings.mobile_ui = true
end)

-- =========================================================================
-- 5. Mobile.computeLayout hud_scale (0.88 / 1.0 / 1.12) & zero overlap
-- =========================================================================
test("Mobile.computeLayout: hud_scale 0.88/1.0/1.12 scales & has zero corner overlap", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local screens = {
		{ x = 87, y = 4, w = 1620, h = 755 },
		{ x = 0, y = 0, w = 1280, h = 720 },
		{ x = 0, y = 0, w = 1000, h = 500 },
		{ x = 0, y = 0, w = 800, h = 420 },
	}
	for _, s in ipairs(screens) do
		local l_sm = Mobile.computeLayout(s, { no_minimap = false, hud_scale = 0.88, dp = function(v) return v * 1.0 end })
		local l_md = Mobile.computeLayout(s, { no_minimap = false, hud_scale = 1.0, dp = function(v) return v * 1.0 end })
		local l_lg = Mobile.computeLayout(s, { no_minimap = false, hud_scale = 1.12, dp = function(v) return v * 1.0 end })
		assert_eq(l_sm.hud_scale, 0.88)
		assert_eq(l_md.hud_scale, 1.0)
		assert_eq(l_lg.hud_scale, 1.12)
		assert_true(l_sm.dpad.cell <= l_md.dpad.cell and l_md.dpad.cell <= l_lg.dpad.cell, "dpad monotonic")
		assert_true(l_sm.menu_btn.w <= l_md.menu_btn.w and l_md.menu_btn.w <= l_lg.menu_btn.w, "sys btn monotonic")
		assert_true(l_sm.minimap_rect.w >= l_md.minimap_rect.w and l_md.minimap_rect.w >= l_lg.minimap_rect.w, "minimap yields space to larger controls")
		for _, L in ipairs({ l_sm, l_md, l_lg }) do
			assert_false(overlaps(L.tl_rect, L.tr_rect), "tl vs tr no overlap at scale " .. L.hud_scale)
			assert_false(overlaps(L.tl_rect, L.bl_rect), "tl vs bl no overlap at scale " .. L.hud_scale)
			assert_false(overlaps(L.tr_rect, L.br_rect), "tr vs br no overlap at scale " .. L.hud_scale)
			assert_false(overlaps(L.bl_rect, L.br_rect), "bl vs br no overlap at scale " .. L.hud_scale)
		end
	end
	-- Strict growth on spacious screen
	local big = { x = 0, y = 0, w = 1400, h = 720 }
	local a = Mobile.computeLayout(big, { hud_scale = 0.88, dp = function(v) return v end })
	local b = Mobile.computeLayout(big, { hud_scale = 1.12, dp = function(v) return v end })
	assert_true(a.dpad.cell < b.dpad.cell, "dpad strictly grows from 0.88 to 1.12")
	assert_true(a.hotkeys.slot_s < b.hotkeys.slot_s, "hotbar slot strictly grows from 0.88 to 1.12")
end)

-- =========================================================================
-- 6. MobileInspectCard: N149 fail-closed + callable table + zh_hans labels
-- =========================================================================
test("N149: MobileInspectCard fail-closed visibility & runAction(map==nil) + zh_hans labels", function()
	local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"
	local enemy = { x = 10, y = 10, name = "orc", getName = function() return "orc" end }
	local player = { x = 9, y = 10, canSee = function() return true end, reactionToward = function() return -1 end }

	-- Callable table map.seens (matching real engine.Map)
	local seen_tbl = setmetatable({ seen = true }, { __call = function(t, x, y) return t.seen end })
	local real_like_map = setmetatable({ seens = seen_tbl, remembers = function() return false end }, {
		__call = function(_, x, y, l) return (x == 10 and y == 10 and l == 1) and enemy or nil end,
	})
	assert_true(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, real_like_map, player), "callable table map.seens accepted")
	seen_tbl.seen = false
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, real_like_map, player), "callable table map.seens false rejected")
	seen_tbl.seen = true

	-- Fail-closed checks
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, nil, player), "map==nil -> false")
	local no_seens = setmetatable({}, { __call = function() return enemy end })
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, no_seens, player), "map.seens==nil -> false")
	local bad_seens = setmetatable({ seens = {} }, { __call = function() return enemy end })
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, bad_seens, player), "non-callable map.seens -> false")
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, real_like_map, nil), "player==nil -> false")
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, real_like_map, { x = 9, y = 10 }), "player.canSee==nil -> false")

	-- runAction move/more when map == nil aborts & closes without mouseMove
	local moved = false
	game.player = { mouseMove = function() moved = true end }
	game.level = { map = nil }
	local card = setmetatable({ tmx = 10, tmy = 10, _closed = false }, { __index = MobileInspectCard })
	card:runAction({ id = "move" })
	assert_true(card._closed, "move closes card when map==nil")
	assert_false(moved, "move does not call mouseMove when map==nil")

	local card2 = setmetatable({ tmx = 10, tmy = 10, _closed = false }, { __index = MobileInspectCard })
	card2:runAction({ id = "more" })
	assert_true(card2._closed, "more closes card when map==nil")

	-- Labels: zh_hans vs en_US
	local level = { map = real_like_map }
	config.settings.locale = "zh_hans"
	local far_player = { x = 1, y = 1, canSee = function() return true end, reactionToward = function() return -1 end }
	local acts_zh = MobileInspectCard.buildActions(10, 10, far_player, level)
	assert_eq(acts_zh[1].label, "移动/攻击")
	assert_eq(acts_zh[2].label, "查看")
	assert_eq(acts_zh[3].label, "更多...")

	config.settings.locale = "en_US"
	local acts_en = MobileInspectCard.buildActions(10, 10, far_player, level)
	assert_eq(acts_en[1].label, "Move/Attack")
	assert_eq(acts_en[2].label, "Inspect")
	assert_eq(acts_en[3].label, "More...")
end)

-- =========================================================================
-- 7. N148: same-frame targeting info_rect before computeOffscreenIndicators
-- =========================================================================
test("N148: drawMobileOverlay computes current-frame info_rect before computeOffscreenIndicators", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local safe = { x = 0, y = 0, w = 1280, h = 720 }
	local L = Mobile.computeLayout(safe, { dp = function(v) return v end })
	-- Simulate stale top info_rect from previous frame
	L.targeting.info_rect = { x = 400, y = 10, w = 480, h = 30 }

	local reticle_screen_y = 60 -- Batch 76 Fix 4: always pins bottom-center!
	local captured_avoid
	local orig_offscreen = Mobile.computeOffscreenIndicators
	local orig_eval = Mobile.evaluateTarget
	Mobile.evaluateTarget = function() return { x = 10, y = 2, skill_name = "Flame", target_name = "orc", valid = true } end
	Mobile.computeOffscreenIndicators = function(_, _, _, _, avoid_rects)
		captured_avoid = avoid_rects
		return {}
	end

	local ui = setmetatable({
		layout = L,
		_frames = { btn = {}, btn_sel = {}, panel = {} },
		_btn_pressed = {},
		_label_cache = {},
		_label_cache_count = 0,
		_drawPlayerCard = function() end,
		_drawButton = function() end,
		_drawCenteredText = function() end,
		isTargeting = function() return true end,
		canConfirmMobileTarget = function() return true end,
		resetPlaces = function() end,
	}, { __index = Mobile })

	game.player = { x = 5, y = 5 }
	game.level = { map = { getTileToScreen = function() return 640, reticle_screen_y end } }
	game.target = { target = { x = 10, y = 2 } }
	game.target.target_type = {}
	ui:drawMobileOverlay()

	Mobile.computeOffscreenIndicators = orig_offscreen
	Mobile.evaluateTarget = orig_eval

	local seen_info
	for _, rect in ipairs(captured_avoid or {}) do
		if rect == L.targeting.info_rect then seen_info = rect end
	end
	assert_true(seen_info ~= nil, "info_rect passed in avoid_rects")
	assert_eq(seen_info.dock, "bottom", "computeOffscreenIndicators saw same-frame bottom-pinned info_rect")
	assert_eq(seen_info.y, safe.y + safe.h - seen_info.h, "computeOffscreenIndicators saw same-frame bottom-pinned y (y=" .. tostring(seen_info.y) .. ")")
	assert_eq(seen_info.y, L.targeting.info_rect.y, "matches updated L.targeting.info_rect")
end)

-- =========================================================================
-- 8. zh_hans labels in LevelupDialog & Birther (plus haptic on LevelupDialog)
-- =========================================================================
test("LevelupDialog: zh_hans Unlock/Enhance & haptic(0) on success only", function()
	local LevelupDialog = require "mod.dialogs.LevelupDialog"
	local actor = {
		level = 1,
		unused_stats = 1,
		unused_talents_types = 1,
		talents_types_def = { ["spell/fire"] = { min_lev = 1 } },
		__increased_talent_types = {},
		getStat = function() return 10 end,
		isStatMax = function() return false end,
		incStat = function() end,
		knowTalentType = function() return false end,
	}
	local dlg = setmetatable({
		actor = actor,
		actor_dup = { getStat = function() return 10 end, knowTalentType = function() return false end, __increased_talent_types = {} },
		stats_increased = {},
		subtleMessage = function() end,
		updateTooltip = function() end,
	}, { __index = LevelupDialog })

	config.settings.locale = "zh_hans"
	assert_eq(dlg:getMobileSelectionCapabilities({ type = "spell/fire" }).unlock_text, "解锁")
	actor.knowTalentType = function() return true end
	assert_eq(dlg:getMobileSelectionCapabilities({ type = "spell/fire" }).unlock_text, "强化")
	config.settings.locale = "en_US"
	assert_eq(dlg:getMobileSelectionCapabilities({ type = "spell/fire" }).unlock_text, "Enhance")
	actor.knowTalentType = function() return false end
	assert_eq(dlg:getMobileSelectionCapabilities({ type = "spell/fire" }).unlock_text, "Unlock")

	-- Respect _t translation override (tome-chn-mod compatibility)
	config.settings.locale = "zh_hans"
	mock_translations["Unlock"] = "解锁技能树"
	assert_eq(dlg:getMobileSelectionCapabilities({ type = "spell/fire" }).unlock_text, "解锁技能树")
	mock_translations["Unlock"] = nil

	-- Haptic on incStat success vs failure
	mock_platform = "Android"
	config.settings.mobile_haptics = true
	vibrate_calls = {}
	dlg:incStat(1, 1)
	assert_eq(#vibrate_calls, 1, "incStat success triggers haptic(0)")
	assert_eq(vibrate_calls[1], 0)
	dlg:incStat(1, 1) -- now unused_stats == 0 -> fails
	assert_eq(#vibrate_calls, 1, "incStat failure does not trigger haptic")
end)

-- =========================================================================
-- 9. Birther mobile labels (zh_hans vs en_US) via source/mtr verification
-- =========================================================================
test("Birther: mobile button labels switch between zh_hans and en_US", function()
	local f = assert(io.open("game/modules/tome/dialogs/Birther.lua", "r"))
	local src = f:read("*a")
	f:close()
	local pairs_expected = {
		{ 'mtr("Random!", "随机全部")', "Random!" },
		{ 'mtr("Random Name", "随机姓名")', "Random Name" },
		{ 'mtr("1. Basics", "1. 基础")', "1. Basics" },
		{ 'mtr("2. Race & Class", "2. 种族与职业")', "2. Race & Class" },
		{ 'mtr("3. Confirm", "3. 确认")', "3. Confirm" },
		{ 'mtr("< Prev", "上一步")', "< Prev" },
		{ 'mtr("Next >", "下一步")', "Next >" },
	}
	for _, p in ipairs(pairs_expected) do
		assert_true(src:find(p[1], 1, true) ~= nil, "Birther uses " .. p[1])
	end
end)

-- =========================================================================
-- 10. Real List / ListColumns / TreeList density integration check
-- =========================================================================
test("List / ListColumns / TreeList read util.getMobileListDensityDp", function()
	for _, path in ipairs({
		"game/engines/default/engine/ui/List.lua",
		"game/engines/default/engine/ui/ListColumns.lua",
		"game/engines/default/engine/ui/TreeList.lua",
	}) do
		local f = assert(io.open(path, "r"))
		local src = f:read("*a")
		f:close()
		assert_true(src:find("util.getMobileListDensityDp", 1, true) ~= nil, path .. " uses getMobileListDensityDp")
	end
end)

-- =========================================================================
-- 11. M1: pending screen_zoom isolated from runtime util.dp & config.settings
-- =========================================================================
test("M1: pending screen_zoom isolation across full cycle, reopen, Auto, and reset", function()
	local GameOptions = require "mod.dialogs.GameOptions"
	local orig_gen_ui = GameOptions.generateListUi
	GameOptions.generateListUi = function(self) self.list = {} end
	mock_platform = "Android"
	mock_scale = 2.625
	saved_settings = {}
	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	config.settings = { screen_zoom = 1.40, screen_zoom_user_set = false, mobile_ui = true, locale = "en_US", tome = {} }
	local orig_dp40 = util.dp(40)

	local function open_mobile_items()
		local d = GameOptions.new("mobile")
		local by_id = {}
		for _, it in ipairs(d.list) do by_id[it.id] = it end
		return by_id
	end

	local by_id = open_mobile_items()
	assert_eq(by_id.screen_zoom.status(), "Auto")

	-- Cycle through all 7 manual steps + back to Auto
	local expected = { "1.20", "1.30", "1.40", "1.50", "1.60", "1.80", "2.00", "Auto" }
	for _, exp in ipairs(expected) do
		by_id.screen_zoom.fct(by_id.screen_zoom)
		assert_eq(by_id.screen_zoom.status(), exp, "cycle step " .. exp)
		assert_eq(config.settings.screen_zoom, 1.40, "runtime screen_zoom unchanged at " .. exp)
		assert_eq(config.settings.screen_zoom_user_set, false, "runtime user_set unchanged at " .. exp)
		assert_eq(util.dp(40), orig_dp40, "util.dp(40) unchanged at " .. exp)
		assert_eq(config.settings._pending_screen_zoom, nil, "no _pending inside config.settings")
	end
	assert_eq(saved_settings.screen_zoom:find("screen_zoom%s*="), nil, "Auto cfg omits manual screen_zoom")
	local env_auto = load_cfg_string(saved_settings.screen_zoom)
	assert_eq(env_auto.screen_zoom_user_set, false)
	assert_eq(env_auto.screen_zoom, nil)

	-- Pick 1.60, close & reopen GameOptions -> still displays 1.60, runtime untouched
	for _ = 1, 5 do by_id.screen_zoom.fct(by_id.screen_zoom) end
	assert_eq(by_id.screen_zoom.status(), "1.60")
	local by_id2 = open_mobile_items()
	assert_eq(by_id2.screen_zoom.status(), "1.60", "reopened GameOptions displays pending 1.60")
	assert_eq(config.settings.screen_zoom, 1.40)
	assert_eq(util.dp(40), orig_dp40)

	-- Start with manual runtime zoom 1.50 -> Reset defaults -> cfg Auto, runtime still 1.50
	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	config.settings.screen_zoom = 1.50
	config.settings.screen_zoom_user_set = true
	local orig_dp40_15 = util.dp(40)
	local by_id3 = open_mobile_items()
	assert_eq(by_id3.screen_zoom.status(), "1.50")
	last_yesno = nil
	by_id3.mobile_reset_defaults.fct()
	last_yesno.fct(true)
	assert_eq(config.settings.screen_zoom, 1.50, "reset keeps runtime 1.50")
	assert_eq(config.settings.screen_zoom_user_set, true, "reset keeps runtime user_set=true")
	assert_eq(util.dp(40), orig_dp40_15, "reset keeps util.dp(40)")
	assert_eq(saved_settings.screen_zoom:find("screen_zoom%s*="), nil, "reset cfg omits manual screen_zoom")
	assert_eq(open_mobile_items().screen_zoom.status(), "Auto", "reopen after reset shows Auto")

	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	GameOptions.generateListUi = orig_gen_ui
end)

-- =========================================================================
-- 12. M2: ultra-narrow safe areas & hud_scale/dp_scale zero overlap + in-bounds
-- =========================================================================
test("M2: narrow safe areas never overlap bl_rect/br_rect and keep all buttons inside safe", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local safes = {
		{ x = 0, y = 0, w = 360, h = 240 },
		{ x = 10, y = 8, w = 360, h = 240 },
		{ x = 0, y = 0, w = 400, h = 240 },
		{ x = 0, y = 0, w = 640, h = 360 },
		{ x = 0, y = 0, w = 800, h = 420 },
	}
	local function assert_inside(r, safe, label)
		if not r then return end
		assert_true(r.x >= safe.x, label .. " x=" .. r.x .. " < safe.x=" .. safe.x)
		assert_true(r.y >= safe.y, label .. " y=" .. r.y .. " < safe.y=" .. safe.y)
		assert_true(r.x + r.w <= safe.x + safe.w, label .. " right=" .. (r.x + r.w) .. " > " .. (safe.x + safe.w))
		assert_true(r.y + r.h <= safe.y + safe.h, label .. " bottom=" .. (r.y + r.h) .. " > " .. (safe.y + safe.h))
	end
	local function rects_overlap(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end
	for _, s in ipairs(safes) do
		for _, hs in ipairs({ 0.88, 1.0, 1.12 }) do
			for _, ds in ipairs({ 1.0, 1.5, 2.0 }) do
				for _, dv in ipairs({ true, false }) do
					local tag = ("%dx%d hs=%.2f ds=%.1f dv=%s"):format(s.w, s.h, hs, ds, tostring(dv))
					local L = Mobile.computeLayout(s, {
						hud_scale = hs,
						dpad_visible = dv,
						dp = function(v) return v * ds end,
					})
					assert_true(L.bl_rect.x + L.bl_rect.w <= L.br_rect.x,
						tag .. " bl/br overlap: bl_r=" .. (L.bl_rect.x + L.bl_rect.w) .. " br_x=" .. L.br_rect.x)
					assert_false(rects_overlap(L.tr_rect, L.br_rect),
						tag .. " tr/br overlap: tr_b=" .. (L.tr_rect.y + L.tr_rect.h) .. " br_y=" .. L.br_rect.y)
					assert_false(rects_overlap(L.tl_rect, L.bl_rect),
						tag .. " tl/bl overlap: tl_b=" .. (L.tl_rect.y + L.tl_rect.h) .. " bl_y=" .. L.bl_rect.y)
					assert_eq(L.places.hotkeys.x, L.hotkeys.x, tag .. " places.hotkeys.x synced")
					assert_eq(L.places.hotkeys.y, L.hotkeys.y, tag .. " places.hotkeys.y synced")
					assert_eq(L.places.hotkeys.w, L.hotkeys.w, tag .. " places.hotkeys.w synced")
					assert_eq(L.places.hotkeys.h, L.hotkeys.h, tag .. " places.hotkeys.h synced")
					local rects = {
						menu_btn = L.menu_btn, bag_btn = L.bag_btn, skills_btn = L.skills_btn,
						zoom_in_btn = L.zoom_in_btn, zoom_out_btn = L.zoom_out_btn, map_btn = L.map_btn,
						dpad = L.dpad, dpad_toggle = L.dpad_toggle, z_btn = L.z_btn, r_btn = L.r_btn,
						wait_btn = L.wait_btn, prev_btn = L.prev_btn, next_btn = L.next_btn,
						page_label = L.page_label, hotkeys = L.hotkeys,
						t_cancel = L.targeting and L.targeting.cancel_btn,
						t_prev = L.targeting and L.targeting.prev_btn,
						t_next = L.targeting and L.targeting.next_btn,
						t_cast = L.targeting and L.targeting.cast_btn,
					}
					for k, r in pairs(rects) do
						assert_inside(r, s, tag .. " " .. k)
					end
				end
			end
		end
	end
end)

-- =========================================================================
-- 13. N150: GameOptions D-pad status reflects live game.uiset.dpad_visible
-- =========================================================================
test("N150: GameOptions reflects live game.uiset.dpad_visible after HUD Pad toggle", function()
	local GameOptions = require "mod.dialogs.GameOptions"
	local Mobile = require "mod.class.uiset.Mobile"
	local orig_gen_ui = GameOptions.generateListUi
	GameOptions.generateListUi = function(self) self.list = {} end
	mock_platform = "Android"
	config.settings = { screen_zoom = 1.40, mobile_ui = true, mobile_dpad_visible = true, locale = "en_US", tome = {} }
	local uiset = setmetatable({
		dpad_visible = true,
		applyMobileLayout = function() end,
	}, { __index = Mobile })
	game.uiset = uiset

	local function get_dpad_status()
		local d = GameOptions.new("mobile")
		for _, it in ipairs(d.list) do
			if it.id == "mobile_dpad_visible" then return it.status(), it end
		end
	end

	assert_eq(get_dpad_status(), "enabled")
	-- User taps HUD Pad- button (changes live uiset.dpad_visible without changing config.settings)
	uiset:toggleDpad()
	assert_eq(uiset.dpad_visible, false)
	local st, it = get_dpad_status()
	assert_eq(st, "disabled", "N150: GameOptions shows live disabled state after HUD Pad-")
	-- Toggling in GameOptions re-enables both live uiset and persisted setting
	it.fct(it)
	assert_eq(uiset.dpad_visible, true)
	assert_eq(config.settings.mobile_dpad_visible, true)
	assert_eq(get_dpad_status(), "enabled")

	GameOptions.generateListUi = orig_gen_ui
end)

-- =========================================================================
-- 14. N154: VideoOptions and GameOptions share pending screen_zoom on mobile
-- =========================================================================
test("N154: VideoOptions uses pending screen_zoom on mobile and stays direct on PC", function()
	local orig_vo = package.loaded["engine.dialogs.VideoOptions"]
	local orig_slider = package.loaded["engine.dialogs.GetQuantitySlider"]
	local last_slider
	package.loaded["engine.dialogs.GetQuantitySlider"] = {
		new = function(title, prompt, init, min, max, step, cb)
			last_slider = { title = title, init = init, min = min, max = max, step = step, cb = cb }
			return last_slider
		end,
	}
	package.loaded["engine.dialogs.VideoOptions"] = nil
	local VideoOptions = require "engine.dialogs.VideoOptions"
	local GameOptions = require "mod.dialogs.GameOptions"
	local orig_gen_ui = GameOptions.generateListUi
	GameOptions.generateListUi = function(self) self.list = {} end

	local function get_vo_zoom_item()
		local d = VideoOptions.new()
		for _, it in ipairs(d.list) do
			if tostring(it.name):find("Screen Zoom", 1, true) then return it end
		end
		error("Screen Zoom item not found in VideoOptions")
	end
	local function get_go_zoom_item()
		local d = GameOptions.new("mobile")
		for _, it in ipairs(d.list) do
			if it.id == "screen_zoom" then return it end
		end
		error("screen_zoom item not found in GameOptions")
	end

	-- Mobile: starts Auto (screen_zoom_user_set = false), runtime screen_zoom = 1.40
	mock_platform = "Android"
	config.settings = {
		window = { size = "1714x771 Windowed" },
		screen_zoom = 1.40,
		screen_zoom_user_set = false,
		display_fps = 60,
		mobile_ui = true,
		locale = "en_US",
		tome = {},
	}
	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	saved_settings = {}

	local vo_item = get_vo_zoom_item()
	assert_eq(vo_item.status(vo_item), "Auto")

	-- Modify via VideoOptions -> writes pending only, runtime unchanged, GameOptions sees 1.75
	vo_item.fct(vo_item)
	assert_true(last_slider ~= nil)
	assert_eq(last_slider.init, 140)
	last_slider.cb(175)
	assert_eq(config.settings.screen_zoom, 1.40, "N154: mobile runtime screen_zoom unchanged")
	assert_eq(config.settings.screen_zoom_user_set, false, "N154: mobile runtime user_set unchanged")
	assert_eq(config._pending_screen_zoom, 1.75)
	assert_eq(config._pending_screen_zoom_user_set, true)
	assert_eq(vo_item.status(vo_item), "175%")
	assert_eq(get_go_zoom_item().status(), "1.75")
	assert_true(saved_settings.screen_zoom and saved_settings.screen_zoom:find("1.75", 1, true) ~= nil)

	-- Re-opening VideoOptions slider starts at pending 175
	vo_item.fct(vo_item)
	assert_eq(last_slider.init, 175)

	-- Reset to Auto via GameOptions -> VideoOptions reflects Auto
	config._pending_screen_zoom_user_set = false
	config._pending_screen_zoom = nil
	assert_eq(vo_item.status(vo_item), "Auto")

	-- PC desktop: VideoOptions updates config.settings.screen_zoom directly
	mock_platform = "Linux"
	config.settings.mobile_ui = false
	config.settings.screen_zoom = 1.0
	config.settings.screen_zoom_user_set = nil
	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	local pc_item = get_vo_zoom_item()
	pc_item.fct(pc_item)
	last_slider.cb(150)
	assert_eq(config.settings.screen_zoom, 1.50, "N154: PC runtime screen_zoom updated directly")
	assert_eq(config.settings.screen_zoom_user_set, true)
	assert_eq(config._pending_screen_zoom, nil)
	assert_eq(config._pending_screen_zoom_user_set, nil)

	-- Restore stubs
	config._pending_screen_zoom = nil
	config._pending_screen_zoom_user_set = nil
	GameOptions.generateListUi = orig_gen_ui
	package.loaded["engine.dialogs.VideoOptions"] = orig_vo
	package.loaded["engine.dialogs.GetQuantitySlider"] = orig_slider
end)

test("Batch 32b: _getOffscreenIndicators cache hit and invalidation", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local orig_compute = Mobile.computeOffscreenIndicators
	local orig_game = _G.game
	local calls = 0
	local can_see_enemy = true
	local tile_seen = true
	local reaction = -100
	local enemy = { uid = 42, __is_actor = true, x = 20, y = 20, dead = false }
	local current_list = { { id = 1, entity = enemy } }
	Mobile.computeOffscreenIndicators = function()
		calls = calls + 1
		return current_list
	end

	local ui = setmetatable({}, { __index = Mobile })
	local player = {
		x = 5, y = 5,
		reactionToward = function() return reaction end,
		canSee = function() return can_see_enemy end,
	}
	local level = { id = 1, entities = { [42] = enemy } }
	local scroll_x = 0
	local map = {
		mx = 0, my = 0, display_x = 0, display_y = 0, zoom = 1,
		seens = function() return tile_seen end,
		_map = { getScroll = function() return scroll_x, 0 end },
	}
	local avoid = { { x = 0, y = 0, w = 100, h = 50 } }
	local layout = { safe = { x = 0, y = 0, w = 1200, h = 700 } }
	_G.game = { turn = 10 }

	local r1 = ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1000)
	local r2 = ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1050)
	assert_eq(calls, 1, "cache hit within 100ms")
	assert_eq(r1, r2, "returns cached table")

	-- TTL expiry (>= 100ms)
	ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1100)
	assert_eq(calls, 2, "invalidates on TTL >= 100ms")

	-- Player move
	player.x = 6
	ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1110)
	assert_eq(calls, 3, "invalidates on player move")

	-- Level change
	level = { id = 2, entities = { [42] = enemy } }
	ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1120)
	assert_eq(calls, 4, "invalidates on level change")

	-- Map display_x/y and smooth scroll change (N164)
	map.display_x = -16
	ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1130)
	assert_eq(calls, 5, "invalidates on map.display_x change")

	scroll_x = 8
	ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1135)
	assert_eq(calls, 6, "invalidates on smooth scroll change")

	-- Turn advance
	_G.game.turn = 11
	ui:_getOffscreenIndicators(player, level, map, layout, false, avoid, 1140)
	assert_eq(calls, 7, "invalidates on turn advance")

	-- Targeting toggle
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1150)
	assert_eq(calls, 8, "invalidates on targeting toggle")

	-- Avoid rect mutation
	avoid[1].h = 80
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1160)
	assert_eq(calls, 9, "invalidates on avoid_rects mutation")

	-- Same state again hits cache
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1165)
	assert_eq(calls, 9, "cache hit after avoid_rects settled")

	-- N164: cached entity death / loss of visibility / removal / hostility change
	can_see_enemy = false
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1170)
	assert_eq(calls, 10, "invalidates immediately when cached entity becomes unseen")
	can_see_enemy = true

	tile_seen = false
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1172)
	assert_eq(calls, 11, "invalidates immediately when tile leaves FOV")
	tile_seen = true

	reaction = 0
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1174)
	assert_eq(calls, 12, "invalidates immediately when entity is no longer hostile")
	reaction = -100

	enemy.dead = true
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1176)
	assert_eq(calls, 13, "invalidates immediately when cached entity dies")
	enemy.dead = false

	level.entities[42] = nil
	ui:_getOffscreenIndicators(player, level, map, layout, true, avoid, 1178)
	assert_eq(calls, 14, "invalidates immediately when cached entity is removed from level")

	Mobile.computeOffscreenIndicators = orig_compute
	_G.game = orig_game
end)

print(("Batch 31a tests: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
