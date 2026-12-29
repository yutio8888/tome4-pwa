-- Batch 49a unit tests:
-- 1. Textbox.lua UTF-8 codepoint unification (init, backspace, middle IME insert, paste, display cursor_x, hide)
-- 2. Game:onLowMemory() + Mobile:onLowMemory() tiered reclamation without mutating persisted config
-- 3. pre-init.lua __TE4_DISABLE_JIT safe-mode guard
-- 4. Tome Game.lua [DIAG_STAGE] level transition breadcrumbs & getEffectiveMapQuality()

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

local function is_valid_utf8(s)
	local i, n = 1, #s
	while i <= n do
		local b = s:byte(i)
		if b < 0x80 then
			i = i + 1
		elseif b >= 0xC2 and b < 0xE0 then
			if i + 1 > n then return false end
			local b2 = s:byte(i + 1)
			if b2 < 0x80 or b2 > 0xBF then return false end
			i = i + 2
		elseif b >= 0xE0 and b < 0xF0 then
			if i + 2 > n then return false end
			local b2, b3 = s:byte(i + 1), s:byte(i + 2)
			if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
			i = i + 3
		elseif b >= 0xF0 and b <= 0xF4 then
			if i + 3 > n then return false end
			local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
			if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
			i = i + 4
		else
			return false
		end
	end
	return true
end

--------------------------------------------------------------------------------
-- Minimal engine class + module stubs
--------------------------------------------------------------------------------
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path

local function make_class_stub()
	return {
		inherit = function(...)
			local bases = { ... }
			local cls = {}
			cls.__index = cls
			setmetatable(cls, {
				__index = function(_, k)
					for _, b in ipairs(bases) do
						if type(b) == "table" and b[k] ~= nil then return b[k] end
					end
				end,
			})
			function cls.new(...)
				local o = setmetatable({}, cls)
				if o.init then o:init(...) end
				return o
			end
			return cls
		end,
		make = function()
			local cls = {}
			cls.__index = cls
			function cls.new(...)
				local o = setmetatable({}, cls)
				if o.init then o:init(...) end
				return o
			end
			return cls
		end,
	}
end

local saved_loaded = {}
local function stub_module(name, mod)
	if saved_loaded[name] == nil then
		saved_loaded[name] = package.loaded[name] or false
	end
	package.loaded[name] = mod
end

_G.class = require("engine.class")

local last_size_calls = {}
local mock_font = {
	size = function(_, s)
		last_size_calls[#last_size_calls + 1] = s
		-- Count UTF-8 codepoints: ASCII=8px, CJK=16px
		local w = 0
		local i, n = 1, #s
		while i <= n do
			local b = s:byte(i)
			if b < 0x80 then w = w + 8; i = i + 1
			elseif b < 0xE0 then w = w + 12; i = i + 2
			elseif b < 0xF0 then w = w + 16; i = i + 3
			else w = w + 16; i = i + 4
			end
		end
		return w, 16
	end,
	lineSkip = function() return 16 end,
	height = function() return 16 end,
	setStyle = function() end,
	draw = function(_, s) return { { _tex = { toScreenFull = function() end }, w = #s * 8, h = 16, realw = #s * 8, realh = 16 } } end,
}

local BaseStub = {
	init = function(self, t)
		self.font_mono = mock_font
		self.font_mono_w = 8
		self.font_mono_h = 16
		self.font = mock_font
		self.font_h = 16
		self.ui = "metal"
		self.mouse = {
			reset = function() end,
			registerZone = function(m, x, y, w, h, cb)
				m._last_cb = cb
			end,
		}
		self.key = {
			reset = function() end,
			unicodeInput = function() end,
			addBind = function(k, name, fn) k._binds = k._binds or {}; k._binds[name] = fn end,
			addIgnore = function() end,
			addBinds = function(k, b) k._binds = k._binds or {}; for n, fn in pairs(b) do k._binds[n] = fn end end,
			addCommands = function(k, c) k._cmds = c end,
		}
	end,
	getUITexture = function() return { t = { toScreenFull = function() end }, w = 8, h = 8, tw = 8, th = 8 } end,
	makeFrame = function(_, _, _, _, fw, fh) return { w = (fw or 100) + 8, h = (fh or 16) + 8, b4 = { w = 4 }, b6 = { w = 4 }, b2 = { h = 4 }, b8 = { h = 4 } } end,
	drawFrame = function() end,
	textureToScreen = function() end,
	drawFontLine = function(_, _, s) return { _tex = { toScreenFull = function() end }, w = #s * 8, h = 16, realw = #s * 8, realh = 16 } end,
}
local FocusableStub = { init = function() end }
local WithTitleStub = {
	init = function(self, t)
		BaseStub.init(self, t)
		self.title = t.title or ""
		self.title_w = 0
		if self.generate then self:generate() end
	end,
	generateTitle = function() end,
	displayTitle = function() end,
	getUITexture = BaseStub.getUITexture,
	makeFrame = BaseStub.makeFrame,
	drawFrame = BaseStub.drawFrame,
	textureToScreen = BaseStub.textureToScreen,
	drawFontLine = BaseStub.drawFontLine,
}

stub_module("engine.ui.Base", BaseStub)
stub_module("engine.ui.Focusable", FocusableStub)
stub_module("engine.ui.WithTitle", WithTitleStub)

local clipboard_text = ""
_G.core = {
	key = {
		getClipboard = function() return clipboard_text end,
		setTextInput = function() end,
		modState = function() return false end,
	},
	display = {
		drawQuad = function() end,
		glScissor = function() end,
		size = function() return 1280, 720, false, false, 2560, 1440, 2560, 1440 end,
		glMaxTextureSize = function() return 8192 end,
		getModesList = function() return {} end,
	},
	game = {
		getTime = function() return 10000 end,
	},
}
	util = nil
	_G.util = {
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	scroll = function(sel, scroll, max)
		if sel > scroll + max - 1 then scroll = sel - max + 1 end
		if sel < scroll then scroll = sel end
		if scroll < 1 then scroll = 1 end
		return scroll
	end,
	isMobileUI = function() return false end,
}
_G.colors = { WHITE = { r = 255, g = 255, b = 255 } }

--------------------------------------------------------------------------------
-- 1. Textbox UTF-8 tests
--------------------------------------------------------------------------------
local Textbox = require("engine.ui.Textbox")

local tb = Textbox.new{
	title = "Name: ",
	text = "艾尔达",
	chars = 20,
	max_len = 8,
	fct = function() end,
}
check(#tb.tmp == 3, "UTF-8 init splits 3 Chinese chars into 3 codepoints")
check(tb.cursor == 4, "UTF-8 init cursor at codepoint len + 1")
check(tb.text == "艾尔达" and is_valid_utf8(tb.text), "UTF-8 init text intact")

-- Backspace removes 1 whole Chinese character
tb.key._cmds["_BACKSPACE"]()
check(#tb.tmp == 2 and tb.text == "艾尔" and is_valid_utf8(tb.text), "Backspace deletes 1 whole UTF-8 codepoint")
check(tb.cursor == 3, "Backspace decrements cursor by 1 codepoint")

-- Move left and insert in the middle via __TEXTINPUT
tb.key._cmds["_LEFT"]()
check(tb.cursor == 2, "_LEFT moves cursor to 2")
tb.key._cmds["__TEXTINPUT"]("龙")
check(tb.text == "艾龙尔" and #tb.tmp == 3 and tb.cursor == 3, "Middle UTF-8 insert succeeds cleanly")

-- Multi-char IME commit + max_len enforcement
tb.key._cmds["__TEXTINPUT"]("法师A")
check(tb.text == "艾龙法师A尔" and #tb.tmp == 6 and tb.cursor == 6, "Multi-codepoint IME commit inserts all codepoints")

-- Paste via ctrl+v respecting max_len = 8 (only 2 more codepoints fit)
clipboard_text = "测试XYZ"
local paste_fn = nil
for k, fn in pairs(tb.key._cmds) do
	if type(k) == "table" and k[1] == "_v" and k[2] == "ctrl" then
		paste_fn = fn
		break
	end
end
check(type(paste_fn) == "function", "Textbox registers ctrl+v paste command")
paste_fn()
check(#tb.tmp == 8, "UTF-8 paste respects max_len in codepoints")
check(tb.text == "艾龙法师A测试尔" and is_valid_utf8(tb.text), "UTF-8 paste truncates on codepoint boundary")

-- Filter applied per codepoint
local tb_filt = Textbox.new{
	title = "",
	text = "",
	chars = 10,
	max_len = 10,
	filter = function(c) if c == "禁" then return nil end return c end,
	fct = function() end,
}
tb_filt.key._cmds["__TEXTINPUT"]("好禁字")
check(tb_filt.text == "好字" and #tb_filt.tmp == 2, "UTF-8 filter operates per codepoint")

-- display() cursor_x uses codepoint slice, never raw byte :sub()
last_size_calls = {}
tb.focused = true
tb:display(10, 20, 1, 10, 20, 1)
check(#last_size_calls > 0, "display() measured cursor prefix")
for _, s in ipairs(last_size_calls) do
	check(is_valid_utf8(s), "display() never passes split UTF-8 bytes to font_mono:size: " .. tostring(s))
end
-- cursor is at 8, scroll is 1 -> 7 visible codepoints before cursor: "艾龙法师A测试"
check(last_size_calls[1] == "艾龙法师A测试", "display() measures exact codepoint prefix before cursor")

-- hide = true measures '*' repeated by codepoint count
last_size_calls = {}
tb.hide = true
tb:display(10, 20, 1, 10, 20, 1)
check(last_size_calls[1] == "*******", "display() with hide=true measures codepoint count of asterisks")

-- setText(nil) and setText(utf8)
tb:setText(nil)
check(tb.text == "" and #tb.tmp == 0 and tb.cursor == 1, "setText(nil) resets safely")
tb:setText("你好世界")
check(tb.text == "你好世界" and #tb.tmp == 4 and tb.cursor == 5, "setText(utf8) splits codepoints cleanly")

-- M1: Narrow textbox (chars=10, fw=80px, CJK=16px/char) typing & setText with 8 CJK chars (128px > 80px)
local tb_narrow = Textbox.new{
	title = "",
	text = "",
	chars = 10,
	max_len = 20,
	fct = function() end,
}
check(tb_narrow.fw == 80, "M1: narrow textbox fw == 80px")
tb_narrow.key._cmds["__TEXTINPUT"]("一二三四五六七八")
check(tb_narrow.scroll > 1, "M1: typing 8 CJK chars (128px) in 80px box scrolls scroll > 1 (got " .. tostring(tb_narrow.scroll) .. ")")
check(tb_narrow:_measureSliceWidth(tb_narrow.scroll, tb_narrow._visible_end) <= tb_narrow.fw,
	"M1: visible slice pixel width <= fw")
check(tb_narrow:_measureSliceWidth(tb_narrow.scroll, tb_narrow.cursor - 1) <= tb_narrow.fw,
	"M1: cursor_x <= fw after typing 8 CJK chars")

tb_narrow:setText("一二三四五六七八")
check(tb_narrow.scroll > 1, "M1: setText() with 8 CJK chars in 80px box scrolls scroll > 1")
check(tb_narrow:_measureSliceWidth(tb_narrow.scroll, tb_narrow._visible_end) <= tb_narrow.fw,
	"M1: setText() visible slice pixel width <= fw")
check(tb_narrow:_measureSliceWidth(tb_narrow.scroll, tb_narrow.cursor - 1) <= tb_narrow.fw,
	"M1: setText() cursor_x <= fw")

-- N301: Strict UTF-8 rejects overlong, UTF-16 surrogates, >U+10FFFF, isolated continuation
tb_narrow:setText("A\192\175\237\160\128\244\144\128\128\128中B")
check(tb_narrow.text == "A中B" and #tb_narrow.tmp == 3 and is_valid_utf8(tb_narrow.text),
	"N301: strict UTF-8 discards overlong/surrogate/>U+10FFFF/isolated continuation bytes")

--------------------------------------------------------------------------------
-- 2. Game:onLowMemory() + Mobile:onLowMemory() tiered reclamation
--------------------------------------------------------------------------------
-- Load engine/Game.lua onLowMemory in isolation by reading its method via sandbox
local mock_now_ms = 10000
_G.core.game.getTime = function() return mock_now_ms end

stub_module("tween", {})
stub_module("engine.Shader", {})
stub_module("engine.Music", {})
stub_module("engine.Particles", {})
stub_module("engine.Key", { new = function() return {} end })
stub_module("engine.KeyBind", { new = function() return {} end })
stub_module("engine.Mouse", { new = function() return {} end })
stub_module("engine.Savefile", {})
stub_module("engine.Entity", {})
stub_module("engine.Map", {})
stub_module("engine.PlayerProfile", {})
stub_module("engine.Dialog", {})
stub_module("engine.LogDisplay", {})
stub_module("engine.FlyingText", {})
stub_module("engine.Tooltip", {})
stub_module("engine.HotkeysDisplay", {})
stub_module("engine.HotkeysIconsDisplay", {})
stub_module("engine.ActorsSeenDisplay", {})
stub_module("engine.PlayerDisplay", {})
stub_module("engine.GameState", {})
stub_module("engine.Store", {})
stub_module("engine.Zone", {})
stub_module("engine.Object", {})
stub_module("engine.Actor", {})
stub_module("engine.Grid", {})
stub_module("engine.ui.Dialog", {})
stub_module("engine.NameGenerator", {})
stub_module("engine.Object", {})
_G.config = { settings = { tome = { mobile_map_quality = "native" } } }
_G.fs = { getWritePath = function() end, setWritePath = function() end, open = function() end }
_G.engine = { homepath = "/tmp" }

local EngineGame = require("engine.Game")
check(type(EngineGame.onLowMemory) == "function", "engine.Game defines onLowMemory()")

-- Test Mobile.lua clearTextCache / onLowMemory contract directly via source check + mock
local mobile_src = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "r")):read("*a")
check(mobile_src:find("function _M:clearTextCache()", 1, true) ~= nil, "Mobile.lua defines clearTextCache()")
check(mobile_src:find("function _M:onLowMemory()", 1, true) ~= nil, "Mobile.lua defines onLowMemory()")

local tick_end_cbs = {}
local fbo_rebuilds = 0
local last_fbo_opts = nil
local g = setmetatable({
	uiset = {
		_label_cache = { a = 1, b = 2 },
		_label_cache_count = 2,
		_card_text_cache = { hp = { text = "100" } },
		onLowMemory = function(u)
			u._label_cache = {}
			u._label_cache_count = 0
			u._card_text_cache = {}
		end,
	},
	onTickEnd = function(_, cb) tick_end_cbs[#tick_end_cbs + 1] = cb end,
	createFBOs = function(_, opts)
		fbo_rebuilds = fbo_rebuilds + 1
		last_fbo_opts = opts
	end,
}, { __index = EngineGame })

-- Desktop: low_memory reclaims caches but does NOT set _runtime_map_quality_cap
_G.util.isMobileUI = function() return false end
g:onLowMemory()
check(next(g.uiset._label_cache) == nil and g.uiset._label_cache_count == 0, "Desktop onLowMemory clears UI label cache")
g:onLowMemory()
check(g._runtime_map_quality_cap == nil and fbo_rebuilds == 0, "Desktop repeated onLowMemory does not degrade map quality")

-- Mobile: 1st warning reclaims caches only; 2nd warning within 60s degrades native -> balanced
_G.util.isMobileUI = function() return true end
g.uiset._label_cache = { x = 1 }
g.uiset._label_cache_count = 1
mock_now_ms = 20000
g:onLowMemory()
check(next(g.uiset._label_cache) == nil, "Mobile 1st onLowMemory clears caches")
check(g._runtime_map_quality_cap == nil, "Mobile 1st onLowMemory does not degrade quality yet")
check(#tick_end_cbs == 0, "Mobile 1st onLowMemory does not queue FBO rebuild")

mock_now_ms = 35000 -- 15s later (< 60s)
g:onLowMemory()
check(g._runtime_map_quality_cap == "balanced", "Mobile 2nd onLowMemory within 60s degrades native -> balanced")
check(_G.config.settings.tome.mobile_map_quality == "native", "Persisted config.settings.tome.mobile_map_quality is NEVER mutated")
check(#tick_end_cbs == 1, "Mobile tiered degrade queues createFBOs on onTickEnd")
tick_end_cbs[1]()
tick_end_cbs = {}
check(fbo_rebuilds == 1, "Queued onTickEnd callback invokes createFBOs()")
check(type(last_fbo_opts) == "table" and last_fbo_opts.preserve_full_fbo == true,
	"M2: low-memory downgrade passes { preserve_full_fbo = true } to createFBOs()")

-- M2: Verify real tome/class/Game.lua createFBOs({ preserve_full_fbo = true }) reuses existing self.full_fbo
do
	local tome_src = assert(io.open("game/modules/tome/class/Game.lua", "r")):read("*a")
	local fn_start = assert(tome_src:find("function _M:computeMapFBOSize(", 1, true))
	local fn_end = assert(tome_src:find("\nfunction _M:resizeMapViewport(", fn_start, true))
	local snippet = "local _M = {}\n" .. tome_src:sub(fn_start, fn_end - 1) .. "\nreturn _M\n"
	local new_fbo_calls = {}
	local env = setmetatable({
		config = { settings = { tome = { mobile_map_quality = "native" } } },
		core = {
			display = {
				size = function() return 1000, 500, false, false, 2000, 1000, 2000, 1000 end,
				glMaxTextureSize = function() return 8192 end,
				newFBO = function(w, h, s, lw, lh)
					local o = { w = w, h = h, lw = lw, lh = lh }
					new_fbo_calls[#new_fbo_calls + 1] = o
					return o
				end,
			},
			particles = { defineFramebuffer = function() end },
		},
		Map = {
			viewport = { width = 800, height = 400 },
			display_x = 0,
			display_y = 0,
			enableFBORenderer = function() end,
		},
		Shader = {
			new = function(name) return { name = name, shad = true } end,
		},
		print = function() end,
		collectgarbage = function() end,
	}, { __index = _G })
	local mod_tome = assert(setfenv(assert(loadstring(snippet, "tome_createFBOs_m2")), env))()
	local inst = { w = 1000, h = 500, target = { enableFBORenderer = function() end } }
	mod_tome.createFBOs(inst)
	local orig_full_fbo = inst.full_fbo
	check(orig_full_fbo ~= nil and #new_fbo_calls == 3, "M2: initial createFBOs allocates full_fbo + fbo + fbo2 (3 FBOs)")
	new_fbo_calls = {}
	inst._runtime_map_quality_cap = "balanced"
	mod_tome.createFBOs(inst, { preserve_full_fbo = true })
	check(inst.full_fbo == orig_full_fbo, "M2: preserve_full_fbo reuses exact same self.full_fbo instance")
	check(#new_fbo_calls == 2, "M2: preserve_full_fbo only allocates 2 map FBOs (no extra full_fbo)")
	check(inst._map_fbo_phys_w == math.floor(1600 * 0.85 + 0.5), "M2: downgraded map FBO uses balanced 0.85x width")
end

-- Two more warnings within 60s degrade balanced -> performance
mock_now_ms = 40000
g:onLowMemory()
check(g._runtime_map_quality_cap == "balanced", "Single warning after reset does not drop again immediately")
mock_now_ms = 50000
g:onLowMemory()
check(g._runtime_map_quality_cap == "performance", "Next pair of warnings degrades balanced -> performance")
check(_G.config.settings.tome.mobile_map_quality == "native", "Persisted setting still untouched after 2nd drop")

-- Verify tome/class/Game.lua getEffectiveMapQuality & [DIAG_STAGE] breadcrumbs
local tome_game_src = assert(io.open("game/modules/tome/class/Game.lua", "r")):read("*a")
check(tome_game_src:find("function _M:getEffectiveMapQuality()", 1, true) ~= nil,
	"tome/class/Game.lua defines getEffectiveMapQuality()")
check(tome_game_src:find("_runtime_map_quality_cap", 1, true) ~= nil,
	"tome/class/Game.lua honors _runtime_map_quality_cap")
for _, stage in ipairs({
	"[DIAG_STAGE] LEVEL_LEAVE",
	"[DIAG_STAGE] LEVEL_LOAD_BEGIN",
	"[DIAG_STAGE] LEVEL_ENTERED",
	"[DIAG_STAGE] LEVEL_MUSIC_CHANGE",
	"[DIAG_STAGE] LEVEL_FIRST_FRAME",
}) do
	check(tome_game_src:find(stage, 1, true) ~= nil, "tome/class/Game.lua logs " .. stage)
end

--------------------------------------------------------------------------------
-- 3. pre-init.lua __TE4_DISABLE_JIT safe-mode guard
--------------------------------------------------------------------------------
local pre_init_chunk = assert(loadfile("game/loader/pre-init.lua"))

local function run_pre_init_case(disable_flag)
	local events = { on = 0, off = 0, opt = 0 }
	local env = setmetatable({
		__TE4_DISABLE_JIT = disable_flag,
		jit = {
			version = "LuaJIT 2.1.1713484068",
			arch = "arm64",
			on = function() events.on = events.on + 1 end,
			off = function() events.off = events.off + 1 end,
			status = function() return events.on > 0 and events.off == 0 end,
		},
		require = function(name)
			if name == "jit" then return true end
			if name == "ffi" then return { abi = function(k) return k == "gc64" end } end
			if name == "jit.opt" then return { start = function() events.opt = events.opt + 1 end } end
			return {}
		end,
		print = function() end,
		rng = {},
		package = {},
		math = math,
		os = os,
		pcall = pcall,
		type = type,
		error = error,
		collectgarbage = function() end,
		string = string,
		table = table,
		pairs = pairs,
		ipairs = ipairs,
		tonumber = tonumber,
		tostring = tostring,
		next = next,
		select = select,
		unpack = unpack,
		setmetatable = setmetatable,
		getmetatable = getmetatable,
		rawget = rawget,
		rawset = rawset,
		_VERSION = _VERSION,
	}, { __index = _G })
	setfenv(pre_init_chunk, env)
	pre_init_chunk()
	return events
end

local ev_disabled = run_pre_init_case(true)
check(ev_disabled.off == 1 and ev_disabled.on == 0 and ev_disabled.opt == 0,
	"pre-init.lua with __TE4_DISABLE_JIT=true calls jit.off() and never calls jit.on()/jit.opt.start()")

local ev_enabled = run_pre_init_case(nil)
check(ev_enabled.on == 1 and ev_enabled.opt == 1 and ev_enabled.off == 0,
	"pre-init.lua without __TE4_DISABLE_JIT enables JIT normally")

print(string.format("mobile_compat_49a_test: ALL %d CHECKS PASSED", passed))
