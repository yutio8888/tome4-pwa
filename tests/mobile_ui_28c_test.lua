-- Pure LuaJIT unit tests for Batch 28c (auto screen_zoom, Dialog × inset, Dropdown, MobileInputBar)
-- Run with: /usr/bin/luajit tests/mobile_ui_28c_test.lua

package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;" .. package.path

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
	end
end

local function assert_near(actual, expected, eps, msg)
	if math.abs(actual - expected) > eps then
		error(string.format("%s: expected %s +- %s, got %s", msg or "assert_near", tostring(expected), tostring(eps), tostring(actual)), 2)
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

-- Mock minimal globals
_G._t = function(s) return s end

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
local text_input_calls = {}
local tick_end_queue = {}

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
			return { { _tex = { toScreenFull = function() end }, w = w, h = h, _tex_w = math.max(1, w), _tex_h = h } }
		end,
	}, font_mt)
end

local function make_tex(w, h)
	return { toScreenFull = function() end }, w or 8, h or 8
end

local surface_mt = { __index = {} }
local function make_surface(w, h)
	w, h = w or 8, h or 8
	return setmetatable({
		alpha = function() end,
		getSize = function() return w, h end,
		glTexture = function() return make_tex(w, h) end,
	}, surface_mt)
end

local mock_time_ms = 1000
local mock_set_text_input_result = true
local real_os_exit = os.exit
_G.config = { settings = { screen_zoom = mock_zoom, mobile_ui = true } }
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
		getModesList = function() return {} end,
		size = function() return mock_win_w, mock_win_h, true, false, mock_raw_w, mock_raw_h end,
		newFont = function(_, size) return make_font(size or 22, math.floor((size or 22) * 0.5)) end,
		loadImage = function() return make_surface(8, 8) end,
		newSurface = function(w, h) return make_surface(w, h) end,
		glTranslate = function() end,
		glScale = function() end,
		redrawingForSavefileScreenshot = function() return false end,
	},
	key = {
		setCurrent = function() end,
		setTextInput = function(enabled, x, y, w, h, itype)
			text_input_calls[#text_input_calls+1] = { enabled = enabled, x = x, y = y, w = w, h = h, input_type = itype }
			if enabled then return mock_set_text_input_result end
			return true
		end,
		modState = function() return false end,
		getClipboard = function() return nil end,
		setClipboard = function() end,
		addKeyHandler = function() end,
		addBind = function() end,
	},
	mouse = {
		setCurrent = function() end,
		get = function() return 0, 0, 0 end,
		touchCapable = function() return mock_mobile end,
	},
}

-- Minimal KeyBind mock matching engine.KeyBind contract used by Dialog/Textbox
local KeyBindMock = {}
KeyBindMock.__index = KeyBindMock
function KeyBindMock.new()
	return setmetatable({ virtuals = {}, actions = {}, commands = {}, ignores = {}, use_unicode = false }, KeyBindMock)
end
function KeyBindMock:reset() self.virtuals, self.actions, self.commands, self.ignores = {}, {}, {}, {} end
function KeyBindMock:setCurrent() end
function KeyBindMock:addBind(name, fn) self.virtuals[name] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:addIgnore(k, v) self.ignores[k] = v end
function KeyBindMock:unicodeInput(v) self.use_unicode = v and true or false end
function KeyBindMock:triggerVirtual(name) if self.virtuals[name] then return self.virtuals[name]() end end
function KeyBindMock:receiveKey(sym, ...) if self.commands[sym] then return self.commands[sym](...) end end
package.loaded["engine.KeyBind"] = KeyBindMock

-- Minimal Mouse mock
local MouseMock = {}
MouseMock.__index = MouseMock
function MouseMock.new() return setmetatable({ zones = {}, allow_down = false }, MouseMock) end
function MouseMock:reset() self.zones = {} end
function MouseMock:setCurrent() end
function MouseMock:allowDownEvent(v) self.allow_down = v end
function MouseMock:unregisterZone(name)
	for i = #self.zones, 1, -1 do
		if self.zones[i].name == name then table.remove(self.zones, i) end
	end
end
function MouseMock:registerZone(x, y, w, h, fct, mode, name)
	local z = { x = x, y = y, w = w, h = h, fct = fct, mode = mode, name = name }
	self.zones[#self.zones+1] = z
	return z
end
function MouseMock:delegate(...) end
package.loaded["engine.Mouse"] = MouseMock

setmetatable(_G.core, { __index = function(t, k) local v = {}; rawset(t, k, v); return v end })
_G.rng = {}
_G.util = {}
_G.engine = {}
_G.fs = {}

-- Minimal Sound stub on Base
dofile("game/engines/default/engine/utils.lua")

local Base = require "engine.ui.Base"
Base.sound = function() end
Base.ui_conf = {
	dark = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
	simple = { frame_ox1 = 0, frame_ox2 = 0, frame_oy1 = 0, frame_oy2 = 0, frame_alpha = 1, frame_darkness = 1 },
}
Base.font = make_font(22, 10)
Base.font_h = 22
Base.font_bold = make_font(24, 11)
Base.font_bold_h = 24
Base.font_mono = make_font(22, 12)
Base.font_mono_w = 12
Base.font_mono_h = 22

-- Minimal Button & Textzone mocks for MobileInputBar
package.loaded["engine.ui.Button"] = {
	new = function(t)
		return { text = t.text, fct = t.fct, w = #(t.text or "") * 10 + 16, h = 36, can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end, display = function() end }
	end,
}
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		return { text = t.text, w = #(t.text or "") * 10 + 8, h = 24, can_focus = false, mouse = MouseMock.new(), key = KeyBindMock.new(), display = function() end }
	end,
}

local Dialog = require "engine.ui.Dialog"
Dialog.font = Base.font
Dialog.font_h = Base.font_h
Dialog.font_bold = Base.font_bold
Dialog.font_bold_h = Base.font_bold_h
Dialog.font_mono = Base.font_mono
Dialog.font_mono_w = Base.font_mono_w

local Textbox = require "engine.ui.Textbox"
Textbox.font = Base.font
Textbox.font_h = Base.font_h
Textbox.font_mono = Base.font_mono
Textbox.font_mono_w = Base.font_mono_w
Textbox.font_mono_h = Base.font_mono_h

local MobileInputBar = require "engine.ui.MobileInputBar"
local Dropdown = require "engine.ui.Dropdown"
local Numberbox = require "engine.ui.Numberbox"
package.loaded["tween"] = { update = function() end }
package.loaded["engine.Shader"] = {}
package.loaded["engine.DebugConsole"] = {}
package.loaded["engine.Module"] = {}
package.loaded["engine.TouchManager"] = { cancelAll = function() end }
package.loaded["engine.Savefile"] = {}
package.loaded["engine.SavefilePipe"] = {}
package.loaded["engine.LogDisplay"] = {}
package.loaded["engine.UserChat"] = {}
local EngineGame = require "engine.Game"
local GetText = require "engine.dialogs.GetText"
local GetQuantity = require "engine.dialogs.GetQuantity"

local function reset_game(use_real_game_stack)
	if MobileInputBar.getActive() then
		MobileInputBar.closeActive("test_reset")
	end
	mock_time_ms = mock_time_ms + 1000
	mock_set_text_input_result = true
	text_input_calls = {}
	tick_end_queue = {}
	if use_real_game_stack then
		_G.game = setmetatable({
			w = mock_win_w,
			h = mock_win_h,
			dialogs = {},
			key = KeyBindMock.new(),
			mouse = MouseMock.new(),
			onTickEnd = function(_, fn) tick_end_queue[#tick_end_queue+1] = fn end,
		}, { __index = EngineGame })
	else
		_G.game = {
			w = mock_win_w,
			h = mock_win_h,
			dialogs = {},
			onTickEnd = function(_, fn) tick_end_queue[#tick_end_queue+1] = fn end,
			registerDialog = function(self, d)
				table.insert(self.dialogs, d)
				self.dialogs[d] = #self.dialogs
				if d.on_register then d:on_register() end
			end,
			unregisterDialog = function(self, d)
				local idx = self.dialogs[d]
				if not idx then return end
				table.remove(self.dialogs, idx)
				self.dialogs[d] = nil
				for i, dd in ipairs(self.dialogs) do self.dialogs[dd] = i end
				if d.cleanup then d:cleanup() end
				if d.unload then d:unload() end
			end,
			hasDialog = function(self, d) return self.dialogs[d] ~= nil end,
		}
	end
end

local function flush_tick_end()
	local q = tick_end_queue
	tick_end_queue = {}
	for i = 1, #q do q[i]() end
end

local function set_mobile(v)
	mock_mobile = v
	config.settings.mobile_ui = v
end

-- === 1. computeMobileZoom Strategy A tests ===
test("computeMobileZoom: Pixel 8a full safe area -> 1.40", function()
	assert_near(util.computeMobileZoom(2400, 1080, 2201, 870, 2.625), 1.40, 1e-6)
end)

test("computeMobileZoom: safe_w/safe_h = 0 falls back to win_w/win_h", function()
	-- 1080 / 616 = 1.753 -> 1.75
	assert_near(util.computeMobileZoom(2400, 1080, 0, 0, 2.625), 1.75, 1e-6)
	assert_near(util.computeMobileZoom(2400, 1080, nil, nil, 2.625), 1.75, 1e-6)
end)

test("computeMobileZoom: zero or nil window returns 1.0", function()
	assert_eq(util.computeMobileZoom(0, 0, 0, 0, 2.625), 1.0)
	assert_eq(util.computeMobileZoom(nil, 1080, 800, 600, 2.0), 1.0)
	assert_eq(util.computeMobileZoom(2400, -10, 800, 600, 2.0), 1.0)
end)

test("computeMobileZoom: clamps to [1.0, 2.75]", function()
	assert_eq(util.computeMobileZoom(800, 480, 760, 440, 2.0), 1.0)
	-- short_dp = 2400/5 = 480 (<600), 2200/616 = 3.57 -> clamped to 2.75
	assert_eq(util.computeMobileZoom(4000, 2400, 3800, 2200, 5.0), 2.75)
end)

test("computeMobileZoom: width-limited foldable", function()
	-- short_dp = 1400/2 = 700 (600..800 -> target_safe_h=720, min_safe_w=960)
	-- safe_w=1200/960=1.25, safe_h=1400/720=1.94 -> 1.25
	assert_near(util.computeMobileZoom(1400, 1400, 1200, 1400, 2.0), 1.25, 1e-6)
end)

-- === 2. Dialog mobile × inset & reclamp tests ===
test("Dialog: no EXIT bind -> no close button, standard iy", function()
	set_mobile(true)
	reset_game()
	local d = Dialog.new("Menu", 300, 200)
	assert_false(d:hasMobileCloseButton(), "should not have close button")
	assert_eq(d:getMobileCloseTopInset(), 0, "top inset should be 0")
	assert_eq(d.iy, 5 + 2 + d.font_bold_h, "standard compact mobile iy")
end)

test("Dialog: EXIT bind -> no floating close button (Batch 36 tap-outside dismiss)", function()
	set_mobile(true)
	reset_game()
	local d = Dialog.new("Game Menu", 200, 200)
	d.key:addBind("EXIT", function() end)
	local child = { w = 180, h = 40, can_focus = false, mouse = MouseMock.new(), key = KeyBindMock.new() }
	d:loadUI{{ left = 0, top = 0, ui = child }}
	d:setupUI(false, true)
	assert_false(d:hasMobileCloseButton(), "floating close button removed on mobile")
	assert_eq(d:getMobileCloseTopInset(), 0, "no close button top inset")
	assert_true(d:canMobileTapOutsideClose(), "eligible EXIT dialog allows tap-outside dismiss")
end)

test("Dialog: EXIT bind added after setupUI -> enables tap-outside dismiss without shifting iy", function()
	set_mobile(true)
	reset_game()
	local d = Dialog.new("Game Menu", 300, 200)
	local child = { w = 280, h = 40, can_focus = false, mouse = MouseMock.new(), key = KeyBindMock.new() }
	d:loadUI{{ left = 0, top = 0, ui = child }}
	d:setupUI(false, true)
	local old_iy = d.iy
	assert_false(d:canMobileTapOutsideClose(), "cannot tap-outside close before EXIT")
	d.key:addBind("EXIT", function() end)
	d:reclampToSafeArea()
	assert_eq(d.iy, old_iy, "iy stays compact without floating close button")
	assert_true(d:canMobileTapOutsideClose(), "tap-outside dismiss enabled after EXIT added")
end)

test("Dialog: no_close_button suppresses close even with EXIT bind", function()
	set_mobile(true)
	reset_game()
	local d = Dialog.new("No Close", 300, 200)
	d.no_close_button = true
	d.key:addBind("EXIT", function() end)
	assert_false(d:hasMobileCloseButton())
end)

test("Dialog: desktop mode has no close button", function()
	set_mobile(false)
	reset_game()
	local d = Dialog.new("Desktop", 300, 200)
	d.key:addBind("EXIT", function() end)
	assert_false(d:hasMobileCloseButton())
	assert_eq(d.iy, 8 + 3 + d.font_bold_h)
end)

-- === 3. Dropdown collapsed height & cy alignment ===
test("Dropdown: mobile collapsed height matches dp(34) and text centers in self.h", function()
	set_mobile(true)
	reset_game()
	local dd = Dropdown.new{ width = 200, list = {{ name = "Normal" }}, nb_items = 1, fct = function() end }
	assert_eq(dd.h, math.max(dd.font_h + 10, math.floor(util.dp(34))))
	-- Verify collapsed display uses self.h, not c_list.fh (which is dp(42))
	local drawn_y = nil
	dd.c_list = {
		sel = 1,
		fh = math.floor(util.dp(42)),
		font_h = dd.font_h,
		list = {{ _tex = { h = 22, w = 60, tw = 60, th = 22, t = { toScreenFull = function() end } } }},
	}
	dd.drawFrame = function() end
	dd.textureToScreen = function(_, _, _, y) drawn_y = y end
	dd:display(10, 100, 0)
	local expected_y = 100 + math.floor((dd.h - 22) / 2)
	assert_eq(drawn_y, expected_y, "dropdown text should center vertically inside collapsed self.h")
end)

-- === 4. MobileInputBar lifecycle ===
test("MobileInputBar: desktop does not open bar or call setTextInput", function()
	set_mobile(false)
	reset_game()
	local tb = Textbox.new{ title = "Name: ", text = "Hero", chars = 16, fct = function() end }
	assert_eq(tb:openMobileInputBar(), nil)
	assert_eq(#text_input_calls, 0)
end)

test("MobileInputBar: on_focus(true) does not auto-open bar", function()
	set_mobile(true)
	reset_game()
	local tb = Textbox.new{ title = "Name: ", text = "Hero", chars = 16, fct = function() end }
	tb:on_focus(true)
	flush_tick_end()
	assert_eq(MobileInputBar.getActive(), nil)
	assert_eq(#text_input_calls, 0)
end)

test("MobileInputBar: open -> edit -> Done commits text and stops IME", function()
	set_mobile(true)
	reset_game()
	local changed_to = nil
	local submitted = nil
	local tb = Textbox.new{
		title = "Name: ",
		text = "Old",
		chars = 16,
		input_type = "name",
		mobile_ime_submit_on_done = true,
		on_change = function(v) changed_to = v end,
		fct = function(v) submitted = v end,
	}
	local bar = tb:openMobileInputBar()
	assert_true(bar ~= nil, "bar should open")
	assert_eq(MobileInputBar.getActive(), bar)
	assert_eq(#game.dialogs, 1)
	assert_eq(#text_input_calls, 1)
	assert_eq(text_input_calls[1].enabled, true)
	assert_eq(text_input_calls[1].input_type, "name")
	-- Recursive open blocked
	assert_eq(bar.c_input:openMobileInputBar(), nil)
	-- Edit & Done
	bar.c_input:setText("NewHero")
	bar:commit()
	assert_eq(tb.text, "NewHero")
	assert_eq(changed_to, "NewHero")
	assert_eq(submitted, "NewHero")
	assert_eq(MobileInputBar.getActive(), nil)
	assert_eq(#game.dialogs, 0)
	assert_eq(text_input_calls[#text_input_calls].enabled, false)
end)

test("MobileInputBar: Cancel leaves source text untouched", function()
	set_mobile(true)
	reset_game()
	local tb = Textbox.new{ title = "Name: ", text = "KeepMe", chars = 16, fct = function() end }
	local bar = tb:openMobileInputBar()
	bar.c_input:setText("DiscardMe")
	bar:cancel()
	assert_eq(tb.text, "KeepMe")
	assert_eq(MobileInputBar.getActive(), nil)
	assert_eq(text_input_calls[#text_input_calls].enabled, false)
end)

test("MobileInputBar: Clear empties input without closing", function()
	set_mobile(true)
	reset_game()
	local tb = Textbox.new{ title = "Name: ", text = "Hello", chars = 16, fct = function() end }
	local bar = tb:openMobileInputBar()
	bar:clearInput()
	assert_eq(bar.c_input.text, "")
	assert_eq(MobileInputBar.getActive(), bar)
	bar:cancel()
	assert_eq(tb.text, "Hello")
end)

test("MobileInputBar: onScreenKeyboardHidden closes bar and calls setTextInput(false)", function()
	set_mobile(true)
	reset_game()
	local tb = Textbox.new{ title = "Password: ", text = "sec", chars = 16, hide = true, fct = function() end }
	local bar = tb:openMobileInputBar()
	assert_eq(text_input_calls[1].input_type, "password")
	bar.c_input:setText("changed")
	MobileInputBar.onScreenKeyboardHidden()
	assert_eq(tb.text, "sec")
	assert_eq(MobileInputBar.getActive(), nil)
	assert_eq(text_input_calls[#text_input_calls].enabled, false)
end)

test("MobileInputBar: stale token closeIfToken does not close newer bar", function()
	set_mobile(true)
	reset_game()
	local tb1 = Textbox.new{ title = "A: ", text = "1", chars = 10, fct = function() end }
	local tb2 = Textbox.new{ title = "B: ", text = "2", chars = 10, fct = function() end }
	local bar1 = tb1:openMobileInputBar()
	local tok1 = bar1._token
	local bar2 = tb2:openMobileInputBar()
	local tok2 = bar2._token
	assert_true(tok2 > tok1, "tokens must strictly increase")
	assert_false(MobileInputBar.closeIfToken(tok1, "stale"), "stale token must not close bar2")
	assert_eq(MobileInputBar.getActive(), bar2)
	assert_true(MobileInputBar.closeIfToken(tok2, "current"), "current token must close bar2")
	assert_eq(MobileInputBar.getActive(), nil)
end)

test("Textbox: delayed onTickEnd focus race respects latest focus state", function()
	set_mobile(true)
	reset_game()
	local tb = Textbox.new{ title = "Race: ", text = "", chars = 10, fct = function() end }
	tb:on_focus(true)
	tb:on_focus(false)
	tb:on_focus(true)
	flush_tick_end()
	assert_eq(tb.key.use_unicode, true, "stale false callback must not clobber newer true")
end)

-- === 5. Batch 28c review regressions (M1-M3, N91-N93) ===
test("M1 (real Game:unregisterDialog): closing source_dlg under input_bar keeps stack consistent", function()
	set_mobile(true)
	reset_game(true)
	local bottom = Dialog.new("Bottom", 300, 200)
	local source_dlg = Dialog.new("Source", 400, 200)
	local tb = Textbox.new{ title = "Name: ", text = "Hero", chars = 16, fct = function() end }
	source_dlg:loadUI{{ left = 0, top = 0, ui = tb }}
	source_dlg:setupUI(false, false)

	game:registerDialog(bottom)
	game:registerDialog(source_dlg)
	local bar = tb:openMobileInputBar()
	assert_eq(#game.dialogs, 3, "stack should be [bottom, source, bar]")
	assert_eq(game.dialogs[1], bottom)
	assert_eq(game.dialogs[2], source_dlg)
	assert_eq(game.dialogs[3], bar)

	-- Close middle source_dlg first: its cleanup closes bar recursively
	game:unregisterDialog(source_dlg)
	assert_eq(#game.dialogs, 1, "only bottom should remain")
	assert_eq(game.dialogs[1], bottom, "bottom must survive")
	assert_eq(game.dialogs[bottom], 1, "bottom index map must be 1")
	assert_eq(bottom.__stack_id, 1, "bottom __stack_id must be 1")
	assert_eq(game.dialogs[source_dlg], nil, "source_dlg must be cleared")
	assert_eq(game.dialogs[bar], nil, "bar must be cleared")
	assert_eq(MobileInputBar.getActive(), nil, "active bar must be nil")
end)

test("M1 (real Game:unregisterDialog): closing source_dlg in [bottom, source, other, bar]", function()
	set_mobile(true)
	reset_game(true)
	local bottom = Dialog.new("Bottom", 300, 200)
	local source_dlg = Dialog.new("Source", 400, 200)
	local other = Dialog.new("Other", 300, 200)
	local tb = Textbox.new{ title = "Name: ", text = "Hero", chars = 16, fct = function() end }
	source_dlg:loadUI{{ left = 0, top = 0, ui = tb }}
	source_dlg:setupUI(false, false)

	game:registerDialog(bottom)
	game:registerDialog(source_dlg)
	game:registerDialog(other)
	local bar = tb:openMobileInputBar()
	assert_eq(#game.dialogs, 4)

	game:unregisterDialog(source_dlg)
	assert_eq(#game.dialogs, 2)
	assert_eq(game.dialogs[1], bottom)
	assert_eq(game.dialogs[2], other)
	assert_eq(game.dialogs[bottom], 1)
	assert_eq(game.dialogs[other], 2)
	assert_eq(other.__stack_id, 2)
	assert_eq(game.dialogs[bar], nil)
end)

test("M2 (real Numberbox): MobileInputBar rejects empty, non-numeric, out-of-range, and disallowed negative", function()
	set_mobile(true)
	reset_game()
	local submitted = nil
	local nb = Numberbox.new{
		title = "Qty: ",
		number = 5,
		min = 1,
		max = 10,
		chars = 8,
		input_type = "number",
		mobile_ime_submit_on_done = true,
		fct = function(v) submitted = v end,
	}
	local bar = nb:openMobileInputBar()
	assert_true(bar ~= nil)

	local bad_values = { "", "   ", "abc", "5x", "3.5", "0", "-1", "11", "999999999999999999999999" }
	for _, bad in ipairs(bad_values) do
		bar.c_input:setText(bad)
		local ok = bar:commit()
		assert_false(ok, "should reject '" .. bad .. "'")
		assert_eq(MobileInputBar.getActive(), bar, "bar must stay open on '" .. bad .. "'")
		assert_true(bar.error_text ~= nil and bar.error_text ~= "", "error_text must be set on '" .. bad .. "'")
		assert_eq(nb.number, 5, "source number must stay 5 on '" .. bad .. "'")
		assert_eq(submitted, nil, "fct must not fire on '" .. bad .. "'")
	end

	-- Editing clears error_text, valid trimmed integer commits cleanly
	bar.c_input:setText("  7  ")
	assert_eq(bar.error_text, nil, "error_text should clear on input change")
	local ok = bar:commit()
	assert_true(ok, "should accept '  7  '")
	assert_eq(MobileInputBar.getActive(), nil)
	assert_eq(nb.number, 7)
	assert_eq(nb.text, "7")
	assert_eq(submitted, 7)
end)

test("M2 (real Numberbox): allows negative integer when min < 0", function()
	set_mobile(true)
	reset_game()
	local submitted = nil
	local nb = Numberbox.new{
		title = "Offset: ",
		number = 0,
		min = -10,
		max = 10,
		chars = 8,
		input_type = "number",
		mobile_ime_submit_on_done = true,
		fct = function(v) submitted = v end,
	}
	local bar = nb:openMobileInputBar()
	bar.c_input:setText("-11")
	assert_false(bar:commit(), "should reject -11 < -10")
	bar.c_input:setText("-3")
	assert_true(bar:commit(), "should accept -3")
	assert_eq(nb.number, -3)
	assert_eq(submitted, -3)
end)

test("M3 (Dialog): reclampToSafeArea preserves force_min_h, force_min_w, and on_resize without shrinking or inflating", function()
	set_mobile(true)
	reset_game()
	local d = Dialog.new("Chat", 300, 100)
	d.force_min_h = 256
	d.force_min_w = 420
	local child = { w = 120, h = 24, can_focus = false, mouse = MouseMock.new(), key = KeyBindMock.new() }
	d:loadUI{{ left = 0, top = 0, ui = child }}
	d:setupUI(false, true, function(w, h)
		return 520, math.max(h, 320)
	end)
	assert_eq(d.w, 520)
	assert_eq(d.h, 320)
	for _ = 1, 3 do
		d:reclampToSafeArea()
		assert_eq(d.w, 520, "width must stay 520")
		assert_eq(d.h, 320, "height must stay 320 without EXIT")
	end

	-- Now bind EXIT after setupUI: grows once for close inset, then stays stable
	d.key:addBind("EXIT", function() end)
	d:reclampToSafeArea()
	local h_with_close = d.h
	assert_true(h_with_close >= 320, "height must not shrink below on_resize")
	for _ = 1, 3 do
		d:reclampToSafeArea()
		assert_eq(d.h, h_with_close, "repeated reclamp must not inflate height")
	end

	-- EXIT bound before setupUI with force_min_h and on_resize
	local d2 = Dialog.new("Chat2", 300, 100)
	d2.force_min_h = 256
	d2.key:addBind("EXIT", function() end)
	d2:loadUI{{ left = 0, top = 0, ui = child }}
	d2:setupUI(false, true, function(w, h)
		return 520, math.max(h, 320)
	end)
	local h2 = d2.h
	assert_true(h2 >= 320)
	for _ = 1, 3 do
		d2:reclampToSafeArea()
		assert_eq(d2.h, h2, "pre-bound EXIT dialog must stay stable across reclamps")
	end
end)

test("N91: delayed onScreenKeyboardHidden after replace does not close new bar; setTextInput(true)=false is reported", function()
	set_mobile(true)
	reset_game()
	local tb1 = Textbox.new{ title = "A: ", text = "1", chars = 10, fct = function() end }
	local tb2 = Textbox.new{ title = "B: ", text = "2", chars = 10, fct = function() end }
	local bar1, ok1 = tb1:openMobileInputBar()
	assert_true(ok1 and bar1.ime_active, "bar1 IME should be active")
	-- Replace within 10ms -> pending_hide_ignores incremented for bar1's stop
	mock_time_ms = mock_time_ms + 10
	local bar2, ok2 = tb2:openMobileInputBar()
	assert_true(ok2 and bar2.ime_active)
	-- Delayed hide arrives 40ms later -> ignored
	mock_time_ms = mock_time_ms + 40
	assert_false(MobileInputBar.onScreenKeyboardHidden(), "stale hide should be ignored")
	assert_eq(MobileInputBar.getActive(), bar2, "bar2 must remain open")
	-- Next genuine hide closes bar2
	mock_time_ms = mock_time_ms + 20
	assert_true(MobileInputBar.onScreenKeyboardHidden(), "genuine hide should close bar2")
	assert_eq(MobileInputBar.getActive(), nil)

	-- setTextInput(true) failure is surfaced via return value and ime_active
	mock_time_ms = mock_time_ms + 500
	mock_set_text_input_result = false
	local bar3, ok3 = tb1:openMobileInputBar()
	assert_true(bar3 ~= nil)
	assert_false(ok3, "second return value must be false when setTextInput fails")
	assert_false(bar3.ime_active, "bar.ime_active must be false")
	bar3:cancel()
end)

test("N92: GetText/GetQuantity auto-open only when still topmost dialog", function()
	set_mobile(true)
	reset_game()
	local gt = GetText.new("Title", "Prompt", 1, 20, function() end)
	local overlay = Dialog.new("Overlay", 300, 200)
	game:registerDialog(gt)
	game:registerDialog(overlay) -- covers gt before onTickEnd fires
	flush_tick_end()
	assert_eq(MobileInputBar.getActive(), nil, "covered GetText must not open IME bar")

	local gq_bounded = GetQuantity.new("Qty", "Count", 2, 10, function() end, 1)
	game:registerDialog(gq_bounded)
	flush_tick_end()
	assert_eq(MobileInputBar.getActive(), nil, "bounded GetQuantity should not auto-open IME bar on register")

	local gq_unbounded = GetQuantity.new("Qty", "Count", 2, nil, function() end, 1)
	game:registerDialog(gq_unbounded)
	flush_tick_end()
	assert_true(MobileInputBar.getActive() ~= nil, "topmost unbounded GetQuantity should open IME bar")
	MobileInputBar.closeActive("test_done")
end)

print(string.format("\nTotal: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
